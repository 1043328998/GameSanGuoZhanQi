class_name EventRunner
extends Node
## 关卡事件执行器（2026-11-28 一期，方案 = docs/关卡事件系统方案.md）：
## 剧本/演出事件 = 触发器（回合/死亡/开局）+ 有序动作列表（移动/对话/转向/特效/撤退，
## 召唤/替换/到格触发为二期）。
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
const ACTION_TYPES := ["move", "dialog", "face", "summon", "fx", "retreat", "replace"]
const DIR_VECTORS := {"left": Vector2i(-1, 0), "right": Vector2i(1, 0),
	"up": Vector2i(0, -1), "down": Vector2i(0, 1)}

var main: Main

var _events: Array = []            # 归一化后的事件列表（norm_events 产物）
var _fired: Dictionary = {}        # 已触发事件 id -> true（once 落账；随存档/悔棋快照走）
var _pending: Array = []           # 待执行事件队列（FIFO；同帧多个按声明顺序）
var _dialogs: Dictionary = {}      # 对话表 data/dialogs.json（id -> {"lines": [...]}）
var _fx_defs: Dictionary = {}       # 特效注册表 data/fx.json（id -> 定义）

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
static func validate_events(events: Array, unit_refs: Array = [], dialog_ids: Array = []) -> Array[String]:
	var errs: Array[String] = []
	var known_refs := {}
	for r: Variant in unit_refs:
		known_refs[str(r)] = true
	var known_dlg := {}
	for d: Variant in dialog_ids:
		known_dlg[str(d)] = true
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
				"retreat":
					var rr := str((a as Dictionary).get("ref", ""))
					if rr == "":
						errs.append("%s: retreat 需要 ref" % atag)
					elif not known_refs.is_empty() and not known_refs.has(rr):
						errs.append("%s: 撤退 ref '%s' 未在关卡单位中定义" % [atag, rr])
				"summon", "replace":
					pass  # 二期动作：结构校验随二期落地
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
	var errs := validate_events(_events, unit_refs, _dialogs.keys())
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
	for a: Variant in ev.get("actions", []):
		if typeof(a) != TYPE_DICTIONARY:
			continue
		await _run_action(a as Dictionary)
		if main.game_manager != null and main.game_manager.game_over:
			break  # 撤退计入判负（拍板 ③）等：终局后剩余动作不再播
	main.busy = prev_busy
	event_finished.emit(str(ev.get("id", "")))


## ---- 动作执行（一期：move/face/dialog/fx/retreat；summon/replace 二期） ----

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
		"summon", "replace":
			push_warning("事件动作 '%s' 为二期内容，已跳过" % str(a.get("type", "")))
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
	var fid := str(a.get("fx", ""))
	var def: Variant = _fx_defs.get(fid, null)
	if def == null or typeof(def) != TYPE_DICTIONARY:
		push_warning("事件 fx 未知特效 id '%s'，跳过" % fid)
		return
	var cells := _norm_cells([a.get("cell", [])])
	if cells.is_empty():
		push_warning("事件 fx 缺合法 cell，跳过")
		return
	var pos: Vector2 = main.board.grid_to_world(cells[0])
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
			node.scale = Vector2.ONE * float(a.get("scale", 1.0))
			if bool(a.get("wait", false)):
				await get_tree().create_timer(float(a.get("duration", 1.0))).timeout
		"proc":
			var fn := str(d.get("proc", ""))
			if main.vfx != null and main.vfx.has_method(fn):
				Callable(main.vfx, fn).call(pos)
			else:
				push_warning("事件 fx 程序化函数不可用 '%s'" % fn)


## 撤退（方案 §4.6：演出性离场，判负口径 = 阵亡，副作用 ≠ 阵亡——本体在 main._retreat_unit）
func _act_retreat(a: Dictionary) -> void:
	var u := _resolve_unit(str(a.get("ref", "")))
	if u == null:
		return
	main._retreat_unit(u, str(a.get("fx", "")))


func _resolve_unit(ref: String) -> Unit:
	if ref == "":
		push_warning("事件动作缺 ref，跳过")
		return null
	for u: Unit in main.units:
		if is_instance_valid(u) and u.ref_id == ref:
			return u
	push_warning("事件动作找不到单位 ref '%s'，跳过" % ref)
	return null
