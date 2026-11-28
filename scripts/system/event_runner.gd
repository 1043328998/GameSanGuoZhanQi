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

const DIALOGS_PATH := "res://data/dialogs.json"
const FX_PATH := "res://data/fx.json"

const TRIGGER_TYPES := ["level_start", "turn_start", "turn_end", "unit_died", "unit_reached_cell"]
const ACTION_TYPES := ["move", "dialog", "face", "summon", "fx", "retreat", "replace", "camera"]
const DIR_VECTORS := {"left": Vector2i(-1, 0), "right": Vector2i(1, 0),
	"up": Vector2i(0, -1), "down": Vector2i(0, 1)}

var main: Main

var _events: Array = []            # 归一化后的事件列表（norm_events 产物）
var _fired: Dictionary = {}        # 已触发事件 id -> true（once 落账；随存档/悔棋快照走）
var _pending: Array = []           # 待执行事件队列（FIFO；同帧多个按声明顺序）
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
## turn_start/turn_end: {"team","turn"}；unit_died: {"ref"}；unit_reached_cell: {"unit"}。
## team 缺省 = 双方；turn 缺省/0 = 每次。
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
			var ref := str(t.get("ref", ""))
			return ref != "" and ref == str(ctx.get("ref", ""))
		"unit_reached_cell":
			var cells: Array = _norm_cells(t.get("cells", []))
			if cells.is_empty():
				return false
			var u: Unit = ctx.get("unit", null)
			if u == null or not is_instance_valid(u):
				return false
			var ref := str(t.get("ref", ""))
			if ref != "" and u.ref_id != ref:
				return false
			var team := str(t.get("team", ""))
			if team != "" and u.team != team:
				return false
			for c: Vector2i in u.footprint_cells():
				if cells.has(c):
					return true
			return false
	return false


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
		elif tt == "unit_died" and str(t.get("ref", "")) == "":
			errs.append("%s: unit_died 必须指定 ref" % tag)
		elif tt == "unit_reached_cell" and _norm_cells(t.get("cells", [])).is_empty():
			errs.append("%s: unit_reached_cell 必须指定非空 cells" % tag)
		var acts: Array = ev.get("actions", [])
		if acts.is_empty():
			errs.append("%s: 动作列表为空" % tag)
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
					if _norm_cells([ad0.get("to", [])]).is_empty():
						errs.append("%s: move 需要 to=[x,y]" % atag)
					elif str(ad0.get("ref", "")) == "":
						errs.append("%s: move 缺 ref" % atag)
					elif not known_refs.is_empty() and not known_refs.has(str(ad0["ref"])):
						errs.append("%s: move ref '%s' 未在关卡单位中定义" % [atag, str(ad0["ref"])])
				"face":
					var ad: Dictionary = a as Dictionary
					if not ad.has("dir") and not ad.has("toward"):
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


# ============================================================================
# 实例层（触发挂接 + 执行队列）
# ============================================================================

## 装载事件定义（关卡 JSON events 段）+ 对话表 + 特效注册表；结构错误启动即告警。
## unit_refs 提供时做引用校验（测试/编辑器）；运行时传空跳过 ref 已知性检查。
func setup_events(raw: Variant, unit_refs: Array = []) -> void:
	_events = norm_events(raw)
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


func restore_fired(ids: Variant) -> void:
	_fired.clear()
	if typeof(ids) == TYPE_ARRAY:
		for id: Variant in ids:
			_fired[str(id)] = true


func is_idle() -> bool:
	return _pending.is_empty()


## ---- 触发入口（挂接点只入队；播出统一走 drain 安全序列点） ----

func notify_level_start() -> void:
	_enqueue_matches("level_start", {})


func notify_turn(team: String, phase: String) -> void:
	if main == null or main.game_manager == null:
		return
	_enqueue_matches("turn_%s" % phase, {"team": team, "turn": main.game_manager.turn_no})


## 单位死亡（_remove_dead 收敛点调用，战斗结算内部——只入队，播出走 _finish_action 的 drain）
func notify_unit_died(u: Unit) -> void:
	if u != null and is_instance_valid(u) and u.ref_id != "":
		_enqueue_matches("unit_died", {"ref": u.ref_id})


## 单位落定（移动出口即时到格检查，方案 §4.8——二期接线，出口含 ai_controller/skill_executor）
func notify_unit_settled(u: Unit) -> void:
	if u != null and is_instance_valid(u):
		_enqueue_matches("unit_reached_cell", {"unit": u})


func _enqueue_matches(type: String, ctx: Dictionary) -> void:
	for ev: Dictionary in _events:
		if not match_trigger(ev, type, ctx):
			continue
		if bool(ev.get("once", true)) and _fired.has(str(ev["id"])):
			continue
		_fired[str(ev["id"])] = true  # once 落账在触发评估时（执行在 drain，存档口径一致）
		_pending.append(ev)


## ---- 执行队列：安全序列点统一调用（busy 自管，挂接点裸 await） ----

func drain() -> void:
	while not _pending.is_empty():
		var ev: Dictionary = _pending.pop_front()
		await _execute(ev)


func _execute(ev: Dictionary) -> void:
	var prev_busy := main.busy
	main.busy = true
	_cam_baseline = {}  # 镜头基线按事件重置：跨事件的 restore 不串机位
	for a: Variant in ev.get("actions", []):
		if typeof(a) != TYPE_DICTIONARY:
			continue
		await _run_action(a as Dictionary)
		if main.game_manager != null and main.game_manager.game_over:
			break  # 撤退计入判负（拍板 ③）等：终局后剩余动作不再播
	main.busy = prev_busy
	event_finished.emit(str(ev.get("id", "")))


## ---- 动作执行（一期：move/face/dialog/fx/retreat；二期：summon/replace/到格触发） ----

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
		_:
			push_warning("事件动作未知类型，已跳过: %s" % str(a))


## 脚本移动（方案 §4.3：照抄 _start_move 骨架，去悔棋快照/状态机；路径为空告警跳过）
func _act_move(a: Dictionary) -> void:
	var u := _resolve_unit(str(a.get("ref", "")))
	if u == null:
		return
	var cells := _norm_cells([a.get("to", [])])
	if cells.is_empty():
		push_warning("事件 move 缺合法 to，跳过")
		return
	var dest: Vector2i = cells[0]
	var speed := float(a.get("speed", 0.12))
	var from := main.board.world_to_grid(u.position)
	var path: Array[Vector2i] = main.board.find_path(from, dest, u.size, Rules.path_blocked(u, main.units))
	if path.is_empty():
		push_warning("事件 move 寻路为空（%s -> %s），跳过" % [from, dest])
		return
	u.play_action("move")  # 无动画层零副作用（同 _start_move 口径）
	var tw := create_tween()
	for p: Vector2i in path:
		tw.tween_callback(Callable(u, "face_toward").bind(p))
		tw.tween_property(u, "position", main.board.grid_to_world(p), speed)
	if bool(a.get("wait", true)):
		await tw.finished
		u.play_action("idle")
	else:
		tw.finished.connect(u.play_action.bind("idle"), CONNECT_ONE_SHOT)


func _act_face(a: Dictionary) -> void:
	var u := _resolve_unit(str(a.get("ref", "")))
	if u == null:
		return
	if a.has("dir"):
		var d: Variant = DIR_VECTORS.get(str(a["dir"]), null)
		if d != null:
			u.face_dir(d)
	elif a.has("toward"):
		var cells := _norm_cells([a.get("toward", [])])
		if not cells.is_empty():
			u.face_toward(cells[0])


## 对话（方案 §2.2/§2.3：dialog id 走对话表，inline lines 为草稿模式；text_key 经 TextDB 解析）
func _act_dialog(a: Dictionary) -> void:
	var raw: Variant = a.get("lines", [])
	if a.has("dialog"):
		var def: Variant = _dialogs.get(str(a["dialog"]), null)
		if def == null or typeof(def) != TYPE_DICTIONARY:
			push_warning("事件 dialog 未找到对话表 id '%s'，跳过" % str(a["dialog"]))
			return
		raw = (def as Dictionary).get("lines", [])
	var lines := norm_dialog_lines(raw)
	if lines.is_empty():
		push_warning("事件 dialog 无有效行，跳过")
		return
	for line: Dictionary in lines:  # text_key 解析为正文后交给对话框（UI 不触 TextDB）
		var key := str(line.get("text_key", ""))
		if key != "" and main.text_db != null:
			line["text"] = main.text_db.plain(key)
	if main.dialog_box == null:
		push_warning("事件 dialog：对话框未实例化，跳过")
		return
	await main.dialog_box.play(lines, {"typewriter": bool(a.get("typewriter", false)),
		"auto": float(a.get("auto", 0.0))})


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


## 撤退（方案 §4.6：演出性离场，判负口径 = 阵亡，副作用 ≠ 阵亡——本体在 main._retreat_unit）
func _act_retreat(a: Dictionary) -> void:
	var u := _resolve_unit(str(a.get("ref", "")))
	if u == null:
		return
	main._retreat_unit(u, str(a.get("fx", "")))


## 镜头移动（对话演出用：cell 目标格居中 + 可选 zoom 绝对缩放 + duration 补间秒数（缺省 0.5）；
## restore: true = 回到本事件首次镜头动作前的机位/缩放——speaker A → speaker B → 回位剧本，无基线跳过）。
## 机位口径照抄 main._camera_push_toward：锚定目标点屏幕位置变焦不变 + 目标缩放口径钳硬边距 +
## 落点保持（_camera_hold，弹回不拖走）。busy 期输入冻结，无手动接管竞争；既有聚焦/推镜补间先杀防双补间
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
	var screen := (world - main.camera.position) * main.camera.zoom + vp / 2.0
	var target_pos := world - (screen - vp / 2.0) / target_zoom  # 锚定目标格：变焦时其屏幕位置不变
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
