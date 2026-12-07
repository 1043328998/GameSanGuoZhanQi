class_name EventRunner
extends Node
## 关卡事件执行器（2026-11-28 一期，方案 = docs/关卡事件系统方案.md）：
## 剧本/演出事件 = 触发器（回合/死亡/开局/到格）+ 有序动作列表（移动/对话/转向/特效/撤退/
## 召唤/替换）。到格触发 = 移动出口即时查（9 出口，见 main/ai_controller/ability_resolver/skill_executor）。
##
## 两层结构（同 Rules 先例）：
## - 静态层：事件归一化 / 触发匹配 / 校验——编辑器插件（二期事件页签）同源调用，零双实现；
## - 实例层：触发挂接 + 单一执行队列。busy 纪律：_execute 自管 busy（进 busy 前记旧值、
##   执行完还原），任何挂接点一律裸 `await drain()`，输入冻结不动 State 状态机。
##
## 触发→执行两段式：战斗结算内部（unit_died 收敛点）只 notify 入队，播出统一走安全序列点
## （_finish_action 收尾 / 回合边界 / 开局收尾）的 drain()——杜绝结算协程内重入对话队列。
## once 语义在触发评估时落账 fired 集合；fired 集合随存档/悔棋快照同一序列化出口走
## （方案拍板 ⑤：悔棋回滚到事件触发点之前，该事件可正常重新触发）。
##
## 终局时序（2026-11-29）：drain 执行期（draining=true）main._check_victory 一律推迟——
## 事件（含开局剧本）完整播完才判终局、弹胜利/失败弹窗；判定统一在 drain 末尾 flush。
## 终局后全部 notify 入口关闭（弹窗展示期不触发新事件）；_finish_game 幂等（重复判定安全）。
##
## 复数条件（2026-11-29）：unit_died/unit_reached_cell 触发器支持 refs[]（任一命中）+ team 过滤
## + count 数量阈值（累计 N 个匹配个体；去重口径见 _count_reached）；阈值进度 _progress 与
## fired 同一序列化出口（存档/悔棋快照），回滚语义同拍板 ⑤。
##
## 伤害触发（2026-11-29）：unit_damaged（实际掉血，unit.take_damage 唯一出口——护盾全额吸收/
## 不畏死拦截不通知；count = 累计受击次数）+ unit_hp_below（percent 1..100，跌破边沿——掉血前
## >= 阈值且掉血后 < 阈值，无状态纯边沿，回到阈值上再跌破可再触发；存档/悔棋零新增序列化）。
##
## 互斥组（2026-11-29）：事件可挂 "group" 字符串——同组事件在触发评估时互斥，声明顺序中
## 第一个匹配入队者胜出并封组（_groups_consumed），其余同组事件从此不再评估（不入队、
## 不消耗 once/阈值进度）。组状态不单独序列化：restore_fired 按 _events + _fired 反推重建
## （随 events_fired 同一快照出口，悔棋回滚语义同拍板 ⑤）。同帧竞争口径 = 声明顺序靠前者
## 胜出。多组并存天然独立；拆事件法可表达"前半照常后半跳过"（B 后半与 A 同组）。
## 单事件多组 / 数值条件门控（set_var + condition）有设计存档未实装（方案 §8 拍板 ⑦）。
##
## 行动轮次动作（2026-11-29）：end_action（强制行动结束 = moved 置灰）/ reactivate（重新激活 =
## moved 复位）——选择器同口径：ref/refs 名单（任一）× team 过滤（空 = 双方），至少一项。
## 纯状态翻转零结算（不跑 DoT/buff 时钟——非单位自身行动）；随存档/悔棋快照自然回滚。
## set_ai（更改单位 AI，2026-11-29）：同选择器 + ai 子段（与关卡单位 "ai" 段同 schema：
## type/point/area/turns），运行时改写 ai_type 及参数，turns>0 时 start_turn 按当前回合落账。

const DIALOGS_PATH := "res://data/dialogs.json"
const FX_PATH := "res://data/fx.json"

const TRIGGER_TYPES := ["level_start", "turn_start", "turn_end", "unit_died", "unit_reached_cell",
	"unit_damaged", "unit_hp_below"]
const ACTION_TYPES := ["move", "dialog", "face", "summon", "fx", "retreat", "replace", "camera",
	"supply_point", "end_action", "reactivate", "set_ai"]
const AI_TYPES := ["default", "turret", "hold", "advance", "guard", "alert"]  # 与 ai_controller.gd 调度口径同表
const DIR_VECTORS := {"left": Vector2i(-1, 0), "right": Vector2i(1, 0),
	"up": Vector2i(0, -1), "down": Vector2i(0, 1)}
# 远机位聚焦兜底（2026-12-06）：event camera 的 zoom 省略/0 且当前缩放低于"常规战斗机位 × 容差"时，
# 目标缩放自动提到常规战斗机位——俯瞰/深缩状态下目标格已大致在画面中央，居中补间退化为零位移、
# 聚焦演出不可感知（2026-11-29 口径的远机位失效场景）。容差防临界抖动；显式 zoom 恒优先不受兜底影响
const CAMERA_AUTO_ZOOM_TOLERANCE := 0.8

var main: Main

var _events: Array = []            # 归一化后的事件列表（norm_events 产物）
var _fired: Dictionary = {}        # 已触发事件 id -> true（once 落账；随存档/悔棋快照走）
var _progress: Dictionary = {}     # 数量阈值进度（2026-11-29 复数条件）：event id -> {"keys": [去重键], "occ": n}
                                   # keys = 已累计的匹配个体（died=死亡个体/reached=抵达个体，按 ref 去重）；
                                   # occ = team/任意口径死亡计数序号（每次死亡一个新键）。同 fired 随快照走
var _groups_consumed: Dictionary = {}  # 互斥组（2026-11-29）：组名 -> true；restore_fired 按 _events+_fired 反推重建
var _pending: Array = []           # 待执行事件队列（FIFO；同帧多个按声明顺序）
var draining := false              # drain 执行期 = true（main._check_victory 据此推迟终局判定）
var _dialogs: Dictionary = {}      # 对话表 data/dialogs.json（id -> {"lines": [...]}）
var _fx_defs: Dictionary = {}       # 特效注册表 data/fx.json（id -> 定义）
var _cam_baseline: Dictionary = {}  # 事件内首个镜头动作的机位基线（camera restore 回位用，_execute 开头清空）

signal event_finished(id: String)


# ============================================================================
# 静态层（纯逻辑，无 main 依赖；编辑器插件二期同源调用）
# ============================================================================

## 事件归一化：补 id（evt_NNN）/ once 缺省 true / trigger/actions 清洗为非数组回退空。
## 未知字段原样保留（前向兼容：新动作类型旧运行时透传忽略）。
static func norm_events(raw: Variant) -> Array:
	var out: Array = []
	if typeof(raw) != TYPE_ARRAY:
		return out
	var idx := 0
	for item: Variant in raw:
		idx += 1
		if typeof(item) != TYPE_DICTIONARY:
			push_warning("关卡事件 #%d 非字典，已跳过: %s" % [idx, str(item)])
			continue
		var ev: Dictionary = (item as Dictionary).duplicate()
		var trig: Variant = ev.get("trigger", {})
		ev["trigger"] = (trig as Dictionary).duplicate() if typeof(trig) == TYPE_DICTIONARY else {}
		if str(ev.get("id", "")) == "":
			ev["id"] = "evt_%03d" % idx
		ev["once"] = bool(ev.get("once", true))
		var acts: Variant = ev.get("actions", [])
		ev["actions"] = acts if typeof(acts) == TYPE_ARRAY else []
		out.append(ev)
	return out


## 触发匹配（静态纯函数）。ctx 按 type 取键：
## turn_start/turn_end: {"team","turn"}；unit_died: {"ref","team"}；unit_reached_cell: {"unit"}；
## unit_damaged/unit_hp_below: {"unit","ref","team","prev_hp"}（unit_damaged 用 ref/team 过滤；
## unit_hp_below 另按 prev_hp 做跌破边沿判定）。
## team 缺省 = 双方；turn 缺省/0 = 每次。
## unit_died/unit_reached_cell 复数条件（2026-11-29）：refs = 多 ActorID 任一命中（any 语义，
## 单数 ref 自动并入，旧关卡零迁移）；team 过滤可叠加；count = 数量阈值（静态层只管"单次发生
## 是否命中过滤"，阈值累计在实例层 _count_reached——见 _progress 注释）。
static func match_trigger(ev: Dictionary, type: String, ctx: Dictionary) -> bool:
	var t: Dictionary = ev.get("trigger", {})
	if str(t.get("type", "")) != type:
		return false
	match type:
		"level_start":
			return true
		"turn_start", "turn_end":
			var team := str(t.get("team", ""))
			if team != "" and team != str(ctx.get("team", "")):
				return false
			var turn := int(t.get("turn", 0))
			return turn <= 0 or turn == int(ctx.get("turn", 0))
		"unit_died":
			var refs := _trigger_refs(t)
			if not refs.is_empty() and not refs.has(str(ctx.get("ref", ""))):
				return false
			var dteam := str(t.get("team", ""))
			if dteam != "" and dteam != str(ctx.get("team", "")):
				return false
			return true
		"unit_reached_cell":
			var cells: Array = _norm_cells(t.get("cells", []))
			if cells.is_empty():
				return false
			var u: Unit = ctx.get("unit", null)
			if u == null or not is_instance_valid(u):
				return false
			var refs := _trigger_refs(t)
			if not refs.is_empty() and not refs.has(u.ref_id):
				return false
			var rteam := str(t.get("team", ""))
			if rteam != "" and u.team != rteam:
				return false
			for c: Vector2i in u.footprint_cells():
				if cells.has(c):
					return true
			return false
		"unit_damaged":
			# 受到伤害（2026-11-29）：实际掉血才算（护盾全额吸收/不畏死拦截不通知，unit.take_damage
			# 唯一出口）；refs 任一命中 + team 过滤同 unit_died；count = 累计受击次数阈值（occ 口径）
			var dmrefs := _trigger_refs(t)
			if not dmrefs.is_empty() and not dmrefs.has(str(ctx.get("ref", ""))):
				return false
			var dmteam := str(t.get("team", ""))
			if dmteam != "" and dmteam != str(ctx.get("team", "")):
				return false
			return true
		"unit_hp_below":
			# 气血跌破百分比（2026-11-29）：边沿口径——掉血前 >= percent 且掉血后 < percent 才算
			# （跌破瞬间；持续低于期间重复受击不重复触发，回到阈值上再跌破可再触发，once 落账
			# 由事件层管）；percent = 1..100 整数百分比。无状态纯边沿，存档/悔棋零新增序列化
			var hu: Unit = ctx.get("unit", null)
			if hu == null or not is_instance_valid(hu) or hu.max_hp <= 0:
				return false
			var hrefs := _trigger_refs(t)
			if not hrefs.is_empty() and not hrefs.has(hu.ref_id):
				return false
			var hteam := str(t.get("team", ""))
			if hteam != "" and hteam != hu.team:
				return false
			var pct := int(t.get("percent", 0))
			if pct <= 0:
				return false
			var prev_hp := int(ctx.get("prev_hp", hu.hp))
			return float(prev_hp) * 100.0 >= pct * float(hu.max_hp) \
				and float(hu.hp) * 100.0 < pct * float(hu.max_hp)
	return false


## 触发器单位过滤归一化：refs 数组 + 单数 ref 并集（去重保序，空串剔除）
static func _trigger_refs(t: Dictionary) -> Array:
	var out: Array = []
	for r: Variant in t.get("refs", []):
		var s := str(r)
		if s != "" and not out.has(s):
			out.append(s)
	var single := str(t.get("ref", ""))
	if single != "" and not out.has(single):
		out.append(single)
	return out


## 数量阈值归一化：缺省/0/1 = 1（每次匹配即触发，旧行为）；>=2 = 累计阈值
static func _trigger_count(t: Dictionary) -> int:
	return maxi(int(t.get("count", 0)), 1)


## 事件校验：结构错误 + 引用图谱（unit_refs 提供时查 ref 已知性；空数组 = 跳过该项）。
## 返回错误描述列表（空 = 通过）。编辑器（二期）与启动自检共用。
static func validate_events(events: Array, unit_refs: Array = [], dialog_ids: Array = [], fx_ids: Array = []) -> Array[String]:
	var errs: Array[String] = []
	var known_refs := {}
	for r: Variant in unit_refs:
		known_refs[str(r)] = true
	var known_dlg := {}
	for d: Variant in dialog_ids:
		known_dlg[str(d)] = true
	var known_fx := {}
	for f: Variant in fx_ids:
		known_fx[str(f)] = true
	for i: int in events.size():
		var ev: Dictionary = events[i]
		var tag := "事件[%d](%s)" % [i, str(ev.get("id", "?"))]
		var t: Dictionary = ev.get("trigger", {})
		var tt := str(t.get("type", ""))
		if not TRIGGER_TYPES.has(tt):
			errs.append("%s: 未知触发器类型 '%s'" % [tag, tt])
		elif (tt == "turn_start" or tt == "turn_end") and int(t.get("turn", 0)) < 0:
			errs.append("%s: 回合数不能为负" % tag)
		elif tt == "unit_reached_cell" and _norm_cells(t.get("cells", [])).is_empty():
			errs.append("%s: unit_reached_cell 必须指定非空 cells" % tag)
		if tt == "unit_died" or tt == "unit_reached_cell" or tt == "unit_damaged" or tt == "unit_hp_below":
			# 复数条件（2026-11-29）：refs 逐条查引用图谱 + team 取值 + count 非负
			#（unit_died 不再强制单 ref——全空过滤 = 任意单位死亡，配 count 即数量阈值；
			# unit_damaged 同口径 + count = 累计受击次数；unit_hp_below 为边沿触发不支持 count）
			if int(t.get("count", 0)) < 0:
				errs.append("%s: 数量阈值 count 不能为负" % tag)
			for r: Variant in _trigger_refs(t):
				if not known_refs.is_empty() and not known_refs.has(str(r)):
					errs.append("%s: 触发器 ref '%s' 未在关卡单位中定义" % [tag, str(r)])
			var fteam := str(t.get("team", ""))
			if fteam != "" and fteam != "player" and fteam != "enemy":
				errs.append("%s: 触发器 team 未知（player/enemy）" % tag)
			if tt == "unit_hp_below":
				if int(t.get("percent", 0)) < 1 or int(t.get("percent", 0)) > 100:
					errs.append("%s: unit_hp_below 需要 percent（1-100 的气血百分比阈值）" % tag)
				if int(t.get("count", 0)) != 0:
					errs.append("%s: unit_hp_below 为边沿触发，不支持 count" % tag)
		var acts: Array = ev.get("actions", [])
		if acts.is_empty():
			errs.append("%s: 动作列表为空" % tag)
		if ev.get("group", null) != null and typeof(ev.get("group")) != TYPE_STRING:
			errs.append("%s: 互斥组 group 必须是字符串" % tag)
		for j: int in acts.size():
			var a: Variant = acts[j]
			if typeof(a) != TYPE_DICTIONARY:
				errs.append("%s 动作[%d]: 非字典" % [tag, j])
				continue
			var at := str((a as Dictionary).get("type", ""))
			var atag := "%s 动作[%d](%s)" % [tag, j, at]
			if not ACTION_TYPES.has(at):
				errs.append("%s: 未知动作类型" % atag)
				continue
			match at:
				"move":
					var ad0: Dictionary = a as Dictionary
					if ad0.has("units"):
						# 多单位并行（2026-11-29）：units 必须是非空数组，逐条目 ref/to 校验
						var mraw: Variant = ad0["units"]
						if typeof(mraw) != TYPE_ARRAY or (mraw as Array).is_empty():
							errs.append("%s: move units 必须是非空数组" % atag)
						else:
							for k: int in (mraw as Array).size():
								var me: Variant = (mraw as Array)[k]
								if typeof(me) != TYPE_DICTIONARY:
									errs.append("%s: move units[%d] 非字典" % [atag, k])
									continue
								var med: Dictionary = me
								if str(med.get("ref", "")) == "":
									errs.append("%s: move units[%d] 缺 ref" % [atag, k])
								elif not known_refs.is_empty() and not known_refs.has(str(med["ref"])):
									errs.append("%s: move units[%d] ref '%s' 未在关卡单位中定义" % [atag, k, str(med["ref"])])
								if _norm_cells([med.get("to", [])]).is_empty():
									errs.append("%s: move units[%d] 需要 to=[x,y]" % [atag, k])
					elif _norm_cells([ad0.get("to", [])]).is_empty():
						errs.append("%s: move 需要 to=[x,y]" % atag)
					elif str(ad0.get("ref", "")) == "":
						errs.append("%s: move 缺 ref" % atag)
					elif not known_refs.is_empty() and not known_refs.has(str(ad0["ref"])):
						errs.append("%s: move ref '%s' 未在关卡单位中定义" % [atag, str(ad0["ref"])])
				"face":
					var ad: Dictionary = a as Dictionary
					if ad.has("units"):
						# 多单位并行（2026-11-29）：units 必须是非空数组，逐条目 ref + dir/toward 校验
						var fraw: Variant = ad["units"]
						if typeof(fraw) != TYPE_ARRAY or (fraw as Array).is_empty():
							errs.append("%s: face units 必须是非空数组" % atag)
						else:
							for k: int in (fraw as Array).size():
								var fe: Variant = (fraw as Array)[k]
								if typeof(fe) != TYPE_DICTIONARY:
									errs.append("%s: face units[%d] 非字典" % [atag, k])
									continue
								var fed: Dictionary = fe
								if str(fed.get("ref", "")) == "":
									errs.append("%s: face units[%d] 缺 ref" % [atag, k])
								elif not known_refs.is_empty() and not known_refs.has(str(fed["ref"])):
									errs.append("%s: face units[%d] ref '%s' 未在关卡单位中定义" % [atag, k, str(fed["ref"])])
								if not fed.has("dir") and not fed.has("toward"):
									errs.append("%s: face units[%d] 需要 dir 或 toward" % [atag, k])
								elif fed.has("dir") and not DIR_VECTORS.has(str(fed["dir"])):
									errs.append("%s: face units[%d] dir 未知（left/right/up/down）" % [atag, k])
					elif not ad.has("dir") and not ad.has("toward"):
						errs.append("%s: face 需要 dir 或 toward" % atag)
					elif ad.has("dir") and not DIR_VECTORS.has(str(ad["dir"])):
						errs.append("%s: face dir 未知（left/right/up/down）" % atag)
				"dialog":
					var ad2: Dictionary = a as Dictionary
					if not ad2.has("dialog") and not ad2.has("lines"):
						errs.append("%s: dialog 需要 dialog id 或 lines" % atag)
					elif ad2.has("dialog") and not known_dlg.is_empty() \
							and not known_dlg.has(str(ad2["dialog"])):
						errs.append("%s: 对话表无此 id '%s'" % [atag, str(ad2["dialog"])])
				"fx":
					var ad3: Dictionary = a as Dictionary
					if str(ad3.get("fx", "")) == "":
						errs.append("%s: fx 需要特效 id" % atag)
					elif _norm_cells([ad3.get("cell", [])]).is_empty():
						errs.append("%s: fx 需要 cell=[x,y]" % atag)
				"summon":
					var su_raw: Variant = (a as Dictionary).get("units", [])
					var su: Array = su_raw if typeof(su_raw) == TYPE_ARRAY else []
					if su.is_empty():
						errs.append("%s: summon 需要非空 units 列表" % atag)
					else:
						var named := {}
						for k2: int in su.size():
							var ent: Variant = su[k2]
							var etag := "%s 条目[%d]" % [atag, k2]
							if typeof(ent) != TYPE_DICTIONARY:
								errs.append("%s: 非字典" % etag)
								continue
							var ed: Dictionary = ent as Dictionary
							if int(ed.get("x", -1)) < 0 or int(ed.get("y", -1)) < 0:
								errs.append("%s: 缺合法 x/y" % etag)
							if not ed.has("character") and not ed.has("class"):
								errs.append("%s: 需要 character 或 class" % etag)
							var sref := str(ed.get("ref", ""))
							if sref != "":
								if named.has(sref):
									errs.append("%s: 与同动作内 ref '%s' 重名" % [etag, sref])
								named[sref] = true
								if not known_refs.is_empty() and known_refs.has(sref):
									errs.append("%s: ref '%s' 与关卡单位重名" % [etag, sref])
					var sfx := str((a as Dictionary).get("fx", ""))  # 缺省 death_smoke 是运行时口径，仅校验显式配置
					if sfx != "" and not known_fx.is_empty() and not known_fx.has(sfx):
						errs.append("%s: 特效表无此 id '%s'" % [atag, sfx])
				"replace":
					var rd: Dictionary = a as Dictionary
					var rref := str(rd.get("ref", ""))
					if rref == "":
						errs.append("%s: replace 需要 ref" % atag)
					elif not known_refs.is_empty() and not known_refs.has(rref):
						errs.append("%s: 替换 ref '%s' 未在关卡单位中定义" % [atag, rref])
					var with_raw2: Variant = rd.get("with", {})
					if typeof(with_raw2) != TYPE_DICTIONARY or (with_raw2 as Dictionary).is_empty():
						errs.append("%s: replace 需要非空 with 新单位条目" % atag)
					elif not (with_raw2 as Dictionary).has("character") \
							and not (with_raw2 as Dictionary).has("class"):
						errs.append("%s: with 需要 character 或 class" % atag)
					for ik: Variant in rd.get("inherit", []):
						if not REPLACE_INHERIT_ALL.has(str(ik)):
							errs.append("%s: inherit 未知键 '%s'" % [atag, str(ik)])
				"retreat":
					var rr := str((a as Dictionary).get("ref", ""))
					if rr == "":
						errs.append("%s: retreat 需要 ref" % atag)
					elif not known_refs.is_empty() and not known_refs.has(rr):
						errs.append("%s: 撤退 ref '%s' 未在关卡单位中定义" % [atag, rr])
				"camera":
					var cd: Dictionary = a as Dictionary
					if not bool(cd.get("restore", false)) \
							and _norm_cells([cd.get("cell", [])]).is_empty():
						errs.append("%s: camera 需要 cell=[x,y]（restore 回位除外）" % atag)
					elif float(cd.get("zoom", 0.0)) < 0.0:
						errs.append("%s: camera zoom 不能为负（0/省略 = 保持缩放）" % atag)
					elif float(cd.get("duration", 0.5)) < 0.0:
						errs.append("%s: camera duration 不能为负" % atag)
				"supply_point":
					var spd: Dictionary = a as Dictionary
					if _norm_cells([spd.get("cell", [])]).is_empty():
						errs.append("%s: supply_point 需要 cell=[x,y]" % atag)
				"end_action", "reactivate":
					# 行动轮次动作（2026-11-29）：选择器 = ref/refs 名单 × team 过滤（AND），
					# 至少一项；名单逐条查引用图谱，team 取值 player/enemy
					var ad4: Dictionary = a as Dictionary
					var sel_refs := _trigger_refs(ad4)
					if sel_refs.is_empty() and str(ad4.get("team", "")) == "":
						errs.append("%s: 需要 ref/refs 或 team 至少一项过滤" % atag)
					for r: Variant in sel_refs:
						if not known_refs.is_empty() and not known_refs.has(str(r)):
							errs.append("%s: ref '%s' 未在关卡单位中定义" % [atag, str(r)])
					var ateam := str(ad4.get("team", ""))
					if ateam != "" and ateam != "player" and ateam != "enemy":
						errs.append("%s: team 未知（player/enemy）" % atag)
				"set_ai":
					# 更改单位 AI（2026-11-29）：选择器同 end_action 口径（ref/refs × team，
					# 至少一项）；ai 子段 = 关卡单位 "ai" 段同 schema（type/point/area/turns）
					var ad5: Dictionary = a as Dictionary
					var ai_refs := _trigger_refs(ad5)
					if ai_refs.is_empty() and str(ad5.get("team", "")) == "":
						errs.append("%s: 需要 ref/refs 或 team 至少一项过滤" % atag)
					for r: Variant in ai_refs:
						if not known_refs.is_empty() and not known_refs.has(str(r)):
							errs.append("%s: ref '%s' 未在关卡单位中定义" % [atag, str(r)])
					var steam := str(ad5.get("team", ""))
					if steam != "" and steam != "player" and steam != "enemy":
						errs.append("%s: team 未知（player/enemy）" % atag)
					var ai_cfg: Variant = ad5.get("ai", {})
					if typeof(ai_cfg) != TYPE_DICTIONARY:
						errs.append("%s: ai 必须是对象" % atag)
					else:
						var aid: Dictionary = ai_cfg
						if not AI_TYPES.has(str(aid.get("type", "default"))):
							errs.append("%s: AI 类型未知（%s）" % [atag, str(aid.get("type", ""))])
						if int(aid.get("turns", 0)) < 0:
							errs.append("%s: 生效回合数 turns 不能为负" % atag)
						if aid.has("point") and _norm_cells([aid.get("point")]).is_empty():
							errs.append("%s: ai.point 需要 [x,y]" % atag)
						if aid.has("area"):
							var raw_area: Variant = aid.get("area")
							var ok_area := false
							if typeof(raw_area) == TYPE_ARRAY and (raw_area as Array).size() >= 2:
								ok_area = _norm_cells([(raw_area as Array)[0]]).size() == 1 \
									and _norm_cells([(raw_area as Array)[1]]).size() == 1
							if not ok_area:
								errs.append("%s: ai.area 需要 [[x1,y1],[x2,y2]] 两个角点" % atag)
	# 互斥组（2026-11-29）：group 类型 + 组成员数统计——单事件组 = 互斥写错（漏写另一分支）
	# （非字符串 group 已被上面的逐项检查报错，这里不再计入成员统计，避免重复报错）
	var group_members := {}
	for ev2: Dictionary in events:
		if typeof(ev2.get("group", null)) != TYPE_STRING:
			continue
		var g2 := str(ev2.get("group", ""))
		if g2 != "":
			group_members[g2] = int(group_members.get(g2, 0)) + 1
	for g3: String in group_members:
		if int(group_members[g3]) < 2:
			errs.append("互斥组 '%s' 只有 1 个事件（互斥需同组至少 2 个事件）" % g3)
	return errs


## 对话行归一化（对话表与 inline 草稿同 schema，docs/关卡事件系统方案.md §2.3）
static func norm_dialog_lines(raw: Variant) -> Array:
	var out: Array = []
	if typeof(raw) != TYPE_ARRAY:
		return out
	for item: Variant in raw:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var line: Dictionary = (item as Dictionary).duplicate()
		var side := str(line.get("side", ""))
		if side != "left" and side != "right":
			side = ""
		line["side"] = side
		line["show_portrait"] = bool(line.get("show_portrait", true))
		out.append(line)
	return out


## 对话级角色配置归一化（2026-12-01 cast 方案）：{"left": {"speaker","portrait"},
## "right": {...}}。宽容回退：缺字段/非法值按无 cast 处理（空条目丢弃，双头像常显逻辑
## 只在归一化结果非空时启用，旧表零 cast = 旧行为）；与 norm_dialog_lines 同源零双实现。
static func norm_dialog_cast(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if typeof(raw) != TYPE_DICTIONARY:
		return out
	for side: String in ["left", "right"]:
		var cfg: Variant = (raw as Dictionary).get(side, null)
		if typeof(cfg) != TYPE_DICTIONARY:
			continue
		var speaker := str((cfg as Dictionary).get("speaker", ""))
		var portrait := str((cfg as Dictionary).get("portrait", ""))
		if speaker == "" and portrait == "":
			continue
		var entry: Dictionary = {}
		if speaker != "":
			entry["speaker"] = speaker
		if portrait != "":
			entry["portrait"] = portrait
		out[side] = entry
	return out


## 单元格列表归一化：[[x,y],...] -> [Vector2i,...]（非法项跳过、去重）
static func _norm_cells(raw: Variant) -> Array:
	var out: Array = []
	if typeof(raw) != TYPE_ARRAY:
		return out
	for item: Variant in raw:
		if typeof(item) == TYPE_ARRAY and (item as Array).size() >= 2:
			var c := Vector2i(int(item[0]), int(item[1]))
			if not out.has(c):
				out.append(c)
	return out


## move 动作单位条目归一化（2026-11-29 多单位扩展）：含 `units` 键 = 多单位并行口径
## （返回其中字典条目，顺序保序）；否则回退一期单单位 ref+to（旧关卡零迁移）
static func _move_entries(a: Dictionary) -> Array:
	if a.has("units"):
		var raw: Array = a["units"] if typeof(a["units"]) == TYPE_ARRAY else []
		var out: Array = []
		for item: Variant in raw:
			if typeof(item) == TYPE_DICTIONARY:
				out.append(item)
		return out
	return [{"ref": str(a.get("ref", "")), "to": a.get("to", [])}]


# ============================================================================
# 实例层（触发挂接 + 执行队列）
# ============================================================================

## 装载事件定义（关卡 JSON events 段）+ 对话表 + 特效注册表；结构错误启动即告警。
## unit_refs 提供时做引用校验（测试/编辑器）；运行时传空跳过 ref 已知性检查。
func setup_events(raw: Variant, unit_refs: Array = []) -> void:
	_events = norm_events(raw)
	_groups_consumed.clear()  # 互斥组：装载新事件表即清（组状态由随后的 restore_fired 反推重建）
	_dialogs = _load_json_table(DIALOGS_PATH)
	_fx_defs = _load_json_table(FX_PATH)
	var errs := validate_events(_events, unit_refs, _dialogs.keys(), _fx_defs.keys())
	for e: String in errs:
		push_warning("关卡事件配置: " + e)


func _load_json_table(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return (parsed as Dictionary).duplicate() if typeof(parsed) == TYPE_DICTIONARY else {}


func fired_list() -> Array:
	return _fired.keys()


## 数量阈值进度随档出口（与 events_fired 同一序列化通道；shape = {"events": {id: {"keys","occ"}}}）
func progress_snapshot() -> Dictionary:
	return {"events": _progress.duplicate(true)}


## 读档/悔棋快照还原：宽容清洗（非字典项跳过，缺键补缺省）
func restore_progress(raw: Variant) -> void:
	_progress.clear()
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var evs: Variant = (raw as Dictionary).get("events", {})
	if typeof(evs) != TYPE_DICTIONARY:
		return
	for k: Variant in (evs as Dictionary):
		var e: Variant = (evs as Dictionary)[k]
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var kr: Variant = (e as Dictionary).get("keys", [])
		_progress[str(k)] = {"keys": kr if typeof(kr) == TYPE_ARRAY else [],
			"occ": int((e as Dictionary).get("occ", 0))}


func restore_fired(ids: Variant) -> void:
	_fired.clear()
	if typeof(ids) == TYPE_ARRAY:
		for id: Variant in ids:
			_fired[str(id)] = true
	_rebuild_groups()


## 互斥组状态反推（2026-11-29）：已落账事件里凡带 group 的，其组视为已消耗。
## 不单独序列化——随 events_fired 同一出口还原（读档 save_system / 悔棋 battle_undo 均在
## setup_events 之后调用本函数，重建时机全覆盖）；存档格式零新增，旧档零迁移。
func _rebuild_groups() -> void:
	_groups_consumed.clear()
	for ev: Dictionary in _events:
		var g := str(ev.get("group", ""))
		if g != "" and _fired.has(str(ev.get("id", ""))):
			_groups_consumed[g] = true


func is_idle() -> bool:
	return _pending.is_empty()


## ---- 触发入口（挂接点只入队；播出统一走 drain 安全序列点） ----

## 终局守卫：game_over 后（胜利/失败弹窗展示期）一切触发入口关闭，不再入队新事件
func _ended() -> bool:
	return main == null or main.game_manager == null or main.game_manager.game_over


func notify_level_start() -> void:
	if _ended():
		return
	_enqueue_matches("level_start", {})


func notify_turn(team: String, phase: String) -> void:
	if _ended():
		return
	if main.game_manager == null:
		return
	_enqueue_matches("turn_%s" % phase, {"team": team, "turn": main.game_manager.turn_no})


## 单位死亡（_remove_dead 收敛点调用，战斗结算内部——只入队，播出走 _finish_action 的 drain）。
## 复数条件（2026-11-29）：不再要求 ref_id 非空——team/任意口径的阈值触发需要看到无名单位
func notify_unit_died(u: Unit) -> void:
	if _ended():
		return
	if u != null and is_instance_valid(u):
		_enqueue_matches("unit_died", {"ref": u.ref_id, "team": u.team})


## 单位受到伤害（2026-11-29，unit.take_damage 实际掉血出口——护盾全额吸收/不畏死拦截不通知；
## 普攻/技能/AoE/DoT/溅射全经此口）。同时驱动 unit_hp_below 跌破评估（prev_hp 随 ctx 传入，
## 无状态纯边沿——持续低于期间重复受击不重复触发，回到阈值上再跌破可再触发）。
## 只入队，播出走安全序列点 drain
func notify_unit_damaged(u: Unit, prev_hp: int) -> void:
	if _ended():
		return
	if u != null and is_instance_valid(u):
		var ctx := {"unit": u, "ref": u.ref_id, "team": u.team, "prev_hp": prev_hp}
		_enqueue_matches("unit_damaged", ctx)
		_enqueue_matches("unit_hp_below", ctx)


## 单位行动结束到格判定入队（拍板⑦，2026-11-29 由"移动出口即时查"改为"行动后判定"）：
## 普攻/技能收尾、玩家待机、AI 纯移动收尾统一在 main.action_end_upkeep 末尾调用本函数
## （突击移动例外：行动完毕即 _start_move canto 分支直调）；击退/换位/突进等行动内位移出口
## 仍即时入队——两类播出同在行动后的 drain（_finish_action / 待机 / AI 步间安全序列点）
func notify_unit_settled(u: Unit) -> void:
	if _ended():
		return
	if u != null and is_instance_valid(u):
		_enqueue_matches("unit_reached_cell", {"unit": u})


func _enqueue_matches(type: String, ctx: Dictionary) -> void:
	for ev: Dictionary in _events:
		if not match_trigger(ev, type, ctx):
			continue
		var grp := str(ev.get("group", ""))
		if grp != "" and _groups_consumed.has(grp):
			continue  # 互斥组（2026-11-29）：已被同组先行事件封组——永久不再评估（不消耗 once/阈值进度）
		if bool(ev.get("once", true)) and _fired.has(str(ev["id"])):
			continue
		if not _count_reached(ev, type, ctx):
			continue
		_fired[str(ev["id"])] = true  # once 落账在触发评估时（执行在 drain，存档口径一致）
		if grp != "":
			_groups_consumed[grp] = true  # 胜出落账即封组：同组其余事件从此作废
		_pending.append(ev)


## 数量阈值评估（2026-11-29 复数条件）：count<=1 = 每次匹配即触发（旧行为，零状态）；
## count>=2 = 累计 count 个匹配个体才触发——refs/单位口径按个体去重（同一单位重复发生不计：
## 复活再死、反复进出格都不增量），team/任意死亡口径每次死亡计一次（occ 序号键）。
## once=true：达标即触发落账（fired 阻断再评估）；once=false：每达标一次进度清零、
## 再累计下一轮（每 N 个个体触发一次）。进度随存档/悔棋快照走（progress_snapshot/restore_progress）。
func _count_reached(ev: Dictionary, type: String, ctx: Dictionary) -> bool:
	var t: Dictionary = ev.get("trigger", {})
	var need := _trigger_count(t)
	if need <= 1:
		return true
	var id := str(ev.get("id", ""))
	var ent: Dictionary = _progress.get(id, {"keys": [], "occ": 0})
	var keys: Array = ent.get("keys", [])
	var key := _progress_key(t, type, ctx, ent)
	if key == "" or keys.has(key):
		return false  # 无法定位个体 / 同一个体重复发生——不算新进度
	keys.append(key)
	if keys.size() < need:
		_progress[id] = {"keys": keys, "occ": int(ent.get("occ", 0))}
		return false
	_progress[id] = {"keys": [], "occ": int(ent.get("occ", 0))}  # 达标：once 落账阻断复评；once=false 清零重计
	return true


## 进度去重键：死亡口径 refs 非空 = 死者 ref（个体去重）；refs 空（team/任意）= occ 序号
## （每次死亡新键，复活再死 = 新次数）；受伤口径（unit_damaged）恒 occ 序号（挨 N 下 = N 次
## 发生，个体去重无意义）；抵达口径 = 抵达单位 ref_id（无名单位用实例 id——
## 读档后同单位再抵达会换键，ref 无名召唤物跨档重复计入的边角，忽略不计）
func _progress_key(t: Dictionary, type: String, ctx: Dictionary, ent: Dictionary) -> String:
	if (type == "unit_died" and _trigger_refs(t).is_empty()) or type == "unit_damaged":
		var occ := int(ent.get("occ", 0)) + 1
		ent["occ"] = occ
		return "occ%d" % occ
	var u: Unit = ctx.get("unit", null)
	if u != null and is_instance_valid(u):
		return u.ref_id if u.ref_id != "" else "uid%d" % u.get_instance_id()
	return str(ctx.get("ref", ""))


## ---- 执行队列：安全序列点统一调用（busy 自管，挂接点裸 await） ----

func drain() -> void:
	if draining:
		return  # 重入防护（2026-11-29 拍板⑦接线新增出口后暴露）：双 drain 并发会双播事件；
		# 后入队事件由在途 drain 的 while 循环下一轮带出（循环条件每次重新查 _pending）
	draining = true
	while not _pending.is_empty():
		var ev: Dictionary = _pending.pop_front()
		await _execute(ev)
	draining = false
	# 终局时序（2026-11-29）：事件全部播完的安全序列点统一 flush 终局判定——开局/剧本事件
	# 完整早于胜利弹窗（draining 期间 main._check_victory 一律推迟，见 main）；_finish_game
	# 幂等，与挂接点后续判定先后到达不重复终局
	if main != null:
		main._check_victory()


func _execute(ev: Dictionary) -> void:
	var prev_busy := main.busy
	main.busy = true
	_cam_baseline = {}  # 镜头基线按事件重置：跨事件的 restore 不串机位
	for a: Variant in ev.get("actions", []):
		if typeof(a) != TYPE_DICTIONARY:
			continue
		await _run_action(a as Dictionary)
		if main.game_manager != null and main.game_manager.game_over:
			break  # 安全网：终局后剩余动作不再播。正常路径终局判定已推迟到 drain 末尾
			# （draining 期 _check_victory 空转），此处仅在终局由其他途径先于 drain 落账时命中
	main.busy = prev_busy
	event_finished.emit(str(ev.get("id", "")))


## ---- 动作执行（一期：move/face/dialog/fx/retreat；二期：summon/replace/到格触发；
##      2026-11-29：camera/supply_point/end_action/reactivate） ----

const REPLACE_INHERIT_ALL := ["hp_ratio", "mp", "buffs", "cooldowns", "action_marks"]
const FACING_TO_DIR := {Unit.Facing.UP: "up", Unit.Facing.DOWN: "down",
	Unit.Facing.LEFT: "left", Unit.Facing.RIGHT: "right"}

func _run_action(a: Dictionary) -> void:
	var delay := float(a.get("delay", 0.0))
	if delay > 0.0:
		await get_tree().create_timer(delay).timeout
	match str(a.get("type", "")):
		"move":
			await _act_move(a)
		"face":
			_act_face(a)
		"dialog":
			await _act_dialog(a)
		"fx":
			await _act_fx(a)
		"retreat":
			_act_retreat(a)
		"summon":
			_act_summon(a)
		"replace":
			_act_replace(a)
		"camera":
			await _act_camera(a)
		"supply_point":
			_act_supply_point(a)
		"end_action":
			_act_end_action(a)
		"reactivate":
			_act_reactivate(a)
		"set_ai":
			_act_set_ai(a)
		_:
			push_warning("事件动作未知类型，已跳过: %s" % str(a))


## 脚本移动（方案 §4.3：照抄 _start_move 骨架，去悔棋快照/状态机；路径为空告警跳过）。
## 2026-11-29 多单位并行扩展：units:[{ref,to},...] 全体同帧起步（各自独立 tween），
## 寻路在起步前统一快照（互不知晓他人移动中的 footprint 变化）；单单位 ref+to 旧口径零迁移。
func _act_move(a: Dictionary) -> void:
	var entries := _move_entries(a)
	if entries.is_empty():
		push_warning("事件 move 无有效单位条目，跳过")
		return
	var speed := float(a.get("speed", 0.12))
	var jobs: Array = []  # [{unit, tween}]——寻路与 tween 构建全部完成后才开始播，天然并行
	for e: Dictionary in entries:
		var u := _resolve_unit(str(e.get("ref", "")))
		if u == null:
			continue
		var cells := _norm_cells([e.get("to", [])])
		if cells.is_empty():
			push_warning("事件 move 缺合法 to，跳过（%s）" % str(e.get("ref", "")))
			continue
		var dest: Vector2i = cells[0]
		var from := main.board.world_to_grid(u.position)
		var path: Array[Vector2i] = main.board.find_path(from, dest, u.size, Rules.path_blocked(u, main.units))
		if path.is_empty():
			push_warning("事件 move 寻路为空（%s -> %s），跳过" % [from, dest])
			continue
		u.play_action("move")  # 无动画层零副作用（同 _start_move 口径）
		var tw := create_tween()
		for p: Vector2i in path:
			tw.tween_callback(Callable(u, "face_toward").bind(p))
			tw.tween_property(u, "position", main.board.grid_to_world(p), speed)
		jobs.append({"unit": u, "tween": tw})
	if jobs.is_empty():
		return
	if bool(a.get("wait", true)):
		# 逐条 await（tween 并行播出中）：已播完的不可再 await finished（信号已发会挂死），is_running 守卫
		for j: Dictionary in jobs:
			var tw: Tween = j["tween"]
			if tw.is_running():
				await tw.finished
		for j: Dictionary in jobs:
			(j["unit"] as Unit).play_action("idle")
		main._refresh_capture_point_marks()  # 辎重表现批次：事件移动改变占位格局 → 占领三态角标即时跟进
	else:
		for j: Dictionary in jobs:
			var tw: Tween = j["tween"]
			tw.finished.connect((j["unit"] as Unit).play_action.bind("idle"), CONNECT_ONE_SHOT)
			tw.finished.connect(Callable(main, "_refresh_capture_point_marks"), CONNECT_ONE_SHOT)


## 2026-11-29 多单位并行扩展：units:[{ref,dir|toward},...] 逐条目独立转向；
## 单单位 ref+dir/toward 旧口径零迁移（单/多共用 _face_one）。
func _act_face(a: Dictionary) -> void:
	if a.has("units"):
		var raw: Array = a["units"] if typeof(a["units"]) == TYPE_ARRAY else []
		for e: Variant in raw:
			if typeof(e) == TYPE_DICTIONARY:
				_face_one(e as Dictionary)
		return
	_face_one(a)


func _face_one(d: Dictionary) -> void:
	var u := _resolve_unit(str(d.get("ref", "")))
	if u == null:
		return
	if d.has("dir"):
		var dv: Variant = DIR_VECTORS.get(str(d["dir"]), null)
		if dv != null:
			u.face_dir(dv)
	elif d.has("toward"):
		var cells := _norm_cells([d.get("toward", [])])
		if not cells.is_empty():
			u.face_toward(cells[0])


## 对话（方案 §2.2/§2.3：dialog id 走对话表，inline lines 为草稿模式；text_key 经 TextDB 解析；
## 2026-12-01 cast：对话级左/右角色配置归一化后随 opts 下发，行级 speaker 缺省回填）
func _act_dialog(a: Dictionary) -> void:
	var raw: Variant = a.get("lines", [])
	var cast_raw: Variant = a.get("cast", null)  # inline 草稿模式也可带 cast
	if a.has("dialog"):
		var def: Variant = _dialogs.get(str(a["dialog"]), null)
		if def == null or typeof(def) != TYPE_DICTIONARY:
			push_warning("事件 dialog 未找到对话表 id '%s'，跳过" % str(a["dialog"]))
			return
		raw = (def as Dictionary).get("lines", [])
		cast_raw = (def as Dictionary).get("cast", null)
	var cast := norm_dialog_cast(cast_raw)
	var lines := norm_dialog_lines(raw)
	if lines.is_empty():
		push_warning("事件 dialog 无有效行，跳过")
		return
	for line: Dictionary in lines:  # text_key 解析为正文后交给对话框（UI 不触 TextDB）
		var key := str(line.get("text_key", ""))
		if key != "" and main.text_db != null:
			line["text"] = main.text_db.plain(key)
		var side := str(line.get("side", ""))
		if str(line.get("speaker", "")) == "" and cast.has(side):
			line["speaker"] = str(cast[side].get("speaker", ""))  # 行级缺省回填 cast 名
	if main.dialog_box == null:
		push_warning("事件 dialog：对话框未实例化，跳过")
		return
	await main.dialog_box.play(lines, {"typewriter": bool(a.get("typewriter", false)),
		"auto": float(a.get("auto", 0.0)), "cast": cast})


## 特效（方案 §4.5：fx.json 注册表；kind=scene 实例化场景，kind=proc 调 BattleVFX 程序化函数）
func _act_fx(a: Dictionary) -> void:
	var cells := _norm_cells([a.get("cell", [])])
	if cells.is_empty():
		push_warning("事件 fx 缺合法 cell，跳过")
		return
	await _play_fx(str(a.get("fx", "")), cells[0], float(a.get("scale", 1.0)),
		bool(a.get("wait", false)), float(a.get("duration", 1.0)))


## 特效播放公共口（_act_fx 与 summon 出生烟团共用；未知 id/坏场景告警跳过，不中断队列）
func _play_fx(fx_id: String, cell: Vector2i, scale := 1.0, wait := false, duration := 1.0) -> void:
	var def: Variant = _fx_defs.get(fx_id, null)
	if def == null or typeof(def) != TYPE_DICTIONARY:
		push_warning("事件 fx 未知特效 id '%s'，跳过" % fx_id)
		return
	var pos: Vector2 = main.board.grid_to_world(cell)
	var d: Dictionary = def as Dictionary
	match str(d.get("kind", "scene")):
		"scene":
			var scene: PackedScene = load(str(d.get("scene", "")))
			if scene == null:
				push_warning("事件 fx 场景加载失败 '%s'" % str(d.get("scene", "")))
				return
			var node: Node2D = scene.instantiate()
			main.add_child(node)
			node.global_position = pos
			node.scale = Vector2.ONE * scale
			if wait:
				await get_tree().create_timer(duration).timeout
		"proc":
			var fn := str(d.get("proc", ""))
			if main.vfx != null and main.vfx.has_method(fn):
				Callable(main.vfx, fn).call(pos)
			else:
				push_warning("事件 fx 程序化函数不可用 '%s'" % fn)


## 召唤（方案 §4.4：units[] 条目 = 开局 units[] schema 子集，_spawn_unit/UnitFactory.spawn 原样消费；
## 出生校验复用（界内/可通过/无占用），非法落点跳过该条目不中断队列；fx 缺省 death_smoke 出生烟团，"" 关闭）
func _act_summon(a: Dictionary) -> void:
	var raw: Variant = a.get("units", [])
	var entries: Array = raw if typeof(raw) == TYPE_ARRAY else []
	if entries.is_empty():
		push_warning("事件 summon units 为空，跳过")
		return
	var spawned: Array[Unit] = []
	for item: Variant in entries:
		if typeof(item) != TYPE_DICTIONARY:
			push_warning("事件 summon 条目非字典，跳过: %s" % str(item))
			continue
		var udata: Dictionary = (item as Dictionary).duplicate()
		var ref := str(udata.get("ref", ""))
		if ref != "" and _find_unit(ref) != null:
			push_warning("事件 summon ref '%s' 与场上单位重名，跳过该条目" % ref)
			continue
		var u: Unit = main._spawn_unit(udata, false)
		if u == null:
			push_warning("事件 summon 出生点非法，跳过该条目: %s" % str(udata))
			continue
		spawned.append(u)
	var fx_id := str(a.get("fx", "death_smoke"))
	if fx_id != "":
		for su: Unit in spawned:
			_play_fx(fx_id, su.anchor_cell())
	if not spawned.is_empty():
		main._refresh_capture_point_marks()  # 辎重表现批次：召唤改变占位格局 → 占领三态角标即时跟进


## 替换（方案 §4.7：with 建新单位（落点/朝向/阵营缺省继承原位，显式给则覆盖）→ inherit 拷贝状态 →
## units 数组原位换引用保序 → 旧单位出列。出生占位：先摘旧单位再 spawn（同格出生校验），失败还原摘除）
func _act_replace(a: Dictionary) -> void:
	var old := _resolve_unit(str(a.get("ref", "")))
	if old == null:
		return
	var with_raw: Variant = a.get("with", {})
	if typeof(with_raw) != TYPE_DICTIONARY or (with_raw as Dictionary).is_empty():
		push_warning("事件 replace 缺 with 新单位条目，跳过")
		return
	var idx := main.units.find(old)
	if idx < 0:
		push_warning("事件 replace：ref 单位不在 main.units，跳过")
		return
	var udata: Dictionary = (with_raw as Dictionary).duplicate()
	var anchor := old.anchor_cell()
	if not udata.has("x"):
		udata["x"] = anchor.x
	if not udata.has("y"):
		udata["y"] = anchor.y
	if not udata.has("dir"):
		udata["dir"] = str(FACING_TO_DIR.get(old.facing, "down"))
	if not udata.has("team"):
		udata["team"] = old.team
	main.units.erase(old)  # 释放同格占位（出生校验），spawn 成功后原位插回保序
	var new_u := main._spawn_unit(udata, false)
	if new_u == null:
		main.units.insert(idx, old)  # 出生非法：还原摘除，事件继续
		push_warning("事件 replace 新单位出生非法，已还原旧单位，跳过")
		return
	main.units.erase(new_u)
	main.units.insert(idx, new_u)
	_inherit_state(old, new_u, a.get("inherit", REPLACE_INHERIT_ALL))
	old.queue_free()
	if main.threat_zone_on:
		main._update_threat_cells()  # 单位面板变了威胁区重铺（同 _retreat_unit 口径）
	main._refresh_capture_point_marks()  # 辎重表现批次：替换改变占位格局 → 占领三态角标即时跟进


## 替换状态继承（方案 §4.7 inherit 五键；缺省全继承，[] = 全新状态；buff 定义失效的自动清）
func _inherit_state(old: Unit, new_u: Unit, raw_inherit: Variant) -> void:
	var keys: Array = REPLACE_INHERIT_ALL if typeof(raw_inherit) != TYPE_ARRAY else raw_inherit
	for k: Variant in keys:
		match str(k):
			"hp_ratio":  # 比例继承：换职业后血量体验连续（clamp 1..新上限——替换不落死单位）
				var ratio := float(old.hp) / float(maxi(1, old.max_hp))
				new_u.hp = clampi(int(round(ratio * new_u.max_hp)), 1, new_u.max_hp)
				new_u._refresh_hp_bar()
			"mp":
				new_u.mp = clampi(old.mp, 0, new_u.max_mp)
				new_u._refresh_mp_bar()
			"buffs":
				var kept: Array = []
				for b: Variant in old.buffs:
					var bid := str(b.get("id", "")) if typeof(b) == TYPE_DICTIONARY else str(b.id)
					if main.buff_defs.has(bid):
						kept.append(b)  # 旧单位随后出列，实例直接迁移（BattleBuff 无单位回指）
				new_u.buffs = kept
				new_u.refresh_buff_marks()
				new_u.buffs_changed.emit(new_u)
			"cooldowns":
				new_u.cooldowns = old.cooldowns.duplicate()
			"action_marks":  # moved/moved_cells/突击移动态/奇袭待授予（方案 §4.7 口径）
				new_u.moved = old.moved
				new_u.moved_cells = old.moved_cells
				new_u.canto = old.canto
				new_u.raid_grant_pending = old.raid_grant_pending
				new_u.refresh_tint()


## 行动轮次动作单位选择（end_action/reactivate 共用）：ref/refs 名单（空 = 不限个体）×
## team 过滤（空 = 双方，AND 口径）；只命中场上存活单位（hp<=0 的尸体/演出中单位跳过）。
## 全不命中时调用方告警跳过（配置写错 vs 目标已死无法区分，统一提示）。
func _select_action_units(a: Dictionary) -> Array[Unit]:
	var refs := _trigger_refs(a)
	var team := str(a.get("team", ""))
	var out: Array[Unit] = []
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.hp <= 0:
			continue
		if not refs.is_empty() and not refs.has(u.ref_id):
			continue
		if team != "" and u.team != team:
			continue
		out.append(u)
	return out


## 强制行动轮次结束（2026-11-29）：moved 置灰 = 本回合已行动（待机同口径：canto 突击移动态
## 与 re_action_pending 再行动减伤窗口一并收掉）；不结算 DoT/buff 时钟——事件侧零结算
## （行动结束结算属于单位自身行动路径，演出性强冻结不触发）；面板跟随刷新
func _act_end_action(a: Dictionary) -> void:
	var targets := _select_action_units(a)
	if targets.is_empty():
		push_warning("事件 end_action 无命中单位（检查 ref/refs/team 过滤），跳过")
		return
	for u: Unit in targets:
		u.moved = true
		u.canto = false
		u.re_action_pending = false
		u.refresh_tint()
		if main.hud != null:
			main.hud.refresh_panel_if_showing(u)


## 重新激活（2026-11-29）：moved 复位 = 可再次行动（奇袭再行动授予同口径：moved_cells 清零
## 开新移动段）；canto 也复位——全量激活可正常攻击/技能（而非只剩突击移动）；不动
## re_action_used（武术家"每回合 1 次"口径保留，激活不白送再行动次数）
func _act_reactivate(a: Dictionary) -> void:
	var targets := _select_action_units(a)
	if targets.is_empty():
		push_warning("事件 reactivate 无命中单位（检查 ref/refs/team 过滤），跳过")
		return
	for u: Unit in targets:
		u.moved = false
		u.moved_cells = 0
		u.canto = false
		u.refresh_tint()
		if main.hud != null:
			main.hud.refresh_panel_if_showing(u)


## 更改单位 AI（2026-11-29）：选择器同 end_action（ref/refs × team，AND）；
## ai 子段与关卡单位 "ai" 段同 schema——type（缺省 default）、point（hold/advance 目标锚点格，
## 缺省/省略 = 不改动现值）、area（guard 守卫区间两角点）、turns（生效回合数，0 = 永久；
## >0 时 start_turn 按当前全局回合一并落账——到期降级判定口径与 _spawn_unit 出生落账一致）、
## next（guard 抵达区间中心后一次性转成的 AI，空串/省略 = 清除切换目标）。
## 纯状态翻转零结算；AI 字段本就在单位序列化出口（存档/悔棋快照）里，随快照自然回滚。
func _act_set_ai(a: Dictionary) -> void:
	var targets := _select_action_units(a)
	if targets.is_empty():
		push_warning("事件 set_ai 无命中单位（检查 ref/refs/team 过滤），跳过")
		return
	var cfg: Variant = a.get("ai", {})
	var ai: Dictionary = cfg if typeof(cfg) == TYPE_DICTIONARY else {}
	var ai_type := str(ai.get("type", "default"))
	var cells_point := _norm_cells([ai.get("point")]) if ai.has("point") else []
	var cells_area: Array = []
	if ai.has("area"):
		var raw_area: Variant = ai.get("area")
		if typeof(raw_area) == TYPE_ARRAY and (raw_area as Array).size() >= 2:
			cells_area = _norm_cells([(raw_area as Array)[0], (raw_area as Array)[1]])
	var turns := maxi(0, int(ai.get("turns", 0)))
	var cur_turn := main.game_manager.turn_no if main.game_manager != null else 1
	for u: Unit in targets:
		u.ai_type = ai_type
		if not cells_point.is_empty():
			u.ai_point = cells_point[0]
		if cells_area.size() >= 2:
			u.ai_area_a = cells_area[0]
			u.ai_area_b = cells_area[1]
		u.ai_turns = turns
		u.ai_start_turn = cur_turn if turns > 0 else 0  # 永久口径清起点（原倒计时失效）
		if ai.has("next"):
			u.ai_next = str(ai.get("next", ""))


## 新增支援点（2026-11-29：事件运行时向辎重系统追加落脚点——本体在 main.add_support_point，
## 去重/界外/无辎重段守卫同口；关卡无 supply 段时告警跳过，不中断动作队列）
func _act_supply_point(a: Dictionary) -> void:
	var cells := _norm_cells([a.get("cell", [])])
	if cells.is_empty():
		push_warning("事件 supply_point 缺合法 cell，跳过")
		return
	main.add_support_point(cells[0])


## 撤退（方案 §4.6：演出性离场，判负口径 = 阵亡，副作用 ≠ 阵亡——本体在 main._retreat_unit）
func _act_retreat(a: Dictionary) -> void:
	var u := _resolve_unit(str(a.get("ref", "")))
	if u == null:
		return
	main._retreat_unit(u, str(a.get("fx", "")))
	main._refresh_capture_point_marks()  # 辎重表现批次：撤退释放占位 → 占领三态角标即时跟进


## 镜头移动（对话演出用：cell 目标格居中 + 可选 zoom 绝对缩放 + duration 补间秒数（缺省 0.5）；
## restore: true = 回到本事件首次镜头动作前的机位/缩放——speaker A → speaker B → 回位剧本，无基线跳过）。
## 机位口径 = 目标格屏幕居中（world - vp/2/target_zoom；2026-11-29 修：旧版照抄 _camera_push_toward 锚定，
## zoom 省略时 target_zoom == 当前缩放 ⇒ 公式退化为 target_pos == 机位，补间零位移镜头不动——Battle0005 实测踩中）。
## 远机位自动拉近（2026-12-06 实报修复）：zoom 省略/0 且当前缩放 < 常规战斗机位 × CAMERA_AUTO_ZOOM_TOLERANCE
## 时，目标缩放提到常规战斗机位（_event_focus_zoom，与动态缩放下限取大——不低于下限，否则 _process 每帧
## 兜底把补间成果抬回去；M 键回 home 机位同口径），与平移同一补间完成；restore 走既有基线还原远机位，
## 不污染玩家机位。显式 zoom 恒优先、不受兜底影响（关卡剧本写的缩放就是构图意图）
## 目标缩放口径钳硬边距 + 落点保持（_camera_hold，弹回不拖走）。busy 期输入冻结，无手动接管竞争；
## 既有聚焦/推镜补间先杀防双补间
func _act_camera(a: Dictionary) -> void:
	if main.camera == null or main.board == null:
		push_warning("事件 camera：镜头/棋盘不可用，跳过")
		return
	var duration := maxf(float(a.get("duration", 0.5)), 0.0)
	var wait := bool(a.get("wait", true))
	if bool(a.get("restore", false)):
		if _cam_baseline.is_empty():
			push_warning("事件 camera restore：本事件无镜头基线，跳过")
			return
		var tw := create_tween()
		tw.set_parallel(true)
		tw.tween_property(main.camera, "position", _cam_baseline["pos"], duration) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(main.camera, "zoom", _cam_baseline["zoom"], duration) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		if wait:
			await tw.finished
		return
	if _cam_baseline.is_empty():  # 每事件首次镜头动作采集基线（跨事件不串）
		_cam_baseline = {"pos": main.camera.position, "zoom": main.camera.zoom}
	var cells := _norm_cells([a.get("cell", [])])
	if cells.is_empty():
		push_warning("事件 camera 缺合法 cell，跳过")
		return
	var world: Vector2 = main.board.grid_to_world(cells[0])
	var vp := main.get_viewport_rect().size
	var target_zoom: Vector2 = main.camera.zoom
	var zv := float(a.get("zoom", 0.0))
	if zv > 0.0:
		var zc := clampf(zv, Main.ZOOM_MIN, Main.ZOOM_MAX)
		target_zoom = Vector2(zc, zc)
	else:
		# 远机位聚焦兜底（2026-12-06）：zoom 省略/0 且低于 home × 容差 → 目标缩放提到 home
		var home_z := _event_focus_zoom()
		if main.camera.zoom.x < home_z * CAMERA_AUTO_ZOOM_TOLERANCE:
			target_zoom = Vector2(clampf(home_z, Main.ZOOM_MIN, Main.ZOOM_MAX),
				clampf(home_z, Main.ZOOM_MIN, Main.ZOOM_MAX))
	var target_pos := world - vp / 2.0 / target_zoom  # 目标格屏幕居中（变焦与否同式）
	var hard: Array = main._camera_edge_limits(
		Vector2(Main.CAMERA_EDGE_HARD_PX, Main.CAMERA_EDGE_HARD_PX) / target_zoom, target_zoom)
	target_pos = target_pos.clamp(hard[0], hard[1])
	main._kill_focus_tween()  # 杀掉进行中的聚焦/推镜补间（预告落点保持等），防双补间打架
	main._camera_hold = true
	var tw2 := create_tween()
	tw2.set_parallel(true)
	tw2.tween_property(main.camera, "position", target_pos, duration) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if not target_zoom.is_equal_approx(main.camera.zoom):
		tw2.tween_property(main.camera, "zoom", target_zoom, duration) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if wait:
		await tw2.finished


## event 聚焦目标缩放（2026-12-06 远机位兜底用）：常规战斗机位（_battle_home_zoom）与动态缩放下限
## 取大——聚焦落点不得低于下限，否则 _process 每帧兜底（缩放低于下限直接抬回）会把补间成果顶回去；
## 与 main M 键回 home 机位同口径
func _event_focus_zoom() -> float:
	return maxf(main._battle_home_zoom.x, main._zoom_floor(false))


func _resolve_unit(ref: String) -> Unit:
	if ref == "":
		push_warning("事件动作缺 ref，跳过")
		return null
	var u := _find_unit(ref)
	if u == null:
		push_warning("事件动作找不到单位 ref '%s'，跳过" % ref)
	return u


## 安静查找（summon 重名检查等"存在性判断"用——_resolve_unit 缺参会告警，不适合当纯查询）
func _find_unit(ref: String) -> Unit:
	if ref == "":
		return null
	for u: Unit in main.units:
		if is_instance_valid(u) and u.ref_id == ref:
			return u
	return null
