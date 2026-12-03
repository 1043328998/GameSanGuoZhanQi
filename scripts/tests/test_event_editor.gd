extends SceneTree
## 关卡事件编辑器测试（2026-11-28 二期收尾，方案 §5）：
##   场景① EventData 纯模型：段读写（空段摘除）/ 关卡 ref 收集 / 对话·fx 目录加载 /
##          归一化与校验委托 EventRunner（同源零双实现）
##   场景② LevelData roundtrip：events 段随关卡 JSON 保存/读回语义一致；空段不落盘
##   场景③ 画布 events 模式：左键拾格信号整条 _gui_input 路径（UI 输入路径行为级回归）
##   场景④ 事件/动作列表拖动排序：_apply_reorder 纯数据语义（下拖落悬停项之下、
##          上拖落悬停项之上、拖空白 = 末尾、同位无操作、选中跟随新位）
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_event_editor.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const LevelCanvas = preload("res://addons/level_editor/level_canvas.gd")
const EventData = preload("res://addons/level_editor/event_data.gd")
const EventSection = preload("res://addons/level_editor/event_section.gd")
const TMP := "res://data/levels/_tmp_event_editor_test.json"
const TMP_SCENE := "res://assets/scenes/_tmp_event_editor_test_scene.json"

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _run() -> void:
	_test_event_data_model()
	_test_level_roundtrip()
	_test_event_drag_reorder()
	_test_set_ai_editor()
	await _test_canvas_events_mode()
	print("事件编辑器测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)


# ============================================================================
# 场景① EventData 纯模型
# ============================================================================

func _test_event_data_model() -> void:
	# 段读写：缺省/非数组宽容；空段摘除
	var doc := {"name": "t"}
	_check(EventData.get_events(doc).is_empty(), "① 缺省段 = 空数组")
	doc["events"] = "not-array"
	_check(EventData.get_events(doc).is_empty(), "① 非数组段宽容 = 空数组")
	EventData.set_events(doc, [{"id": "a"}])
	_check((doc.get("events") as Array).size() == 1, "① 写段")
	EventData.set_events(doc, [])
	_check(not doc.has("events"), "① 空段摘除（JSON 不留 events:[]）")

	# 关卡单位 ref 收集（去重保序、空跳过）
	var doc2 := {"units": [{"ref": "boss"}, {"ref": "guard"}, {"ref": "boss"}, {}, {"ref": ""}]}
	var refs: Array = EventData.level_unit_refs(doc2)
	_check(refs.size() == 2 and refs[0] == "boss" and refs[1] == "guard",
		"① 关卡 ref 收集去重保序")

	# 目录加载（与下拉/校验同一份）
	_check(EventData.load_dialog_ids().has("dlg_0001"), "① 对话表目录含 dlg_0001")
	_check(EventData.load_fx_ids().has("death_smoke"), "① 特效表目录含 death_smoke")

	# 归一化委托 EventRunner（缺 id 自动编号）
	var doc3 := {"events": [{"trigger": {"type": "level_start"}, "actions": [{"type": "face", "ref": "a", "dir": "left"}]}]}
	var norm: Array = EventData.norm_events(doc3)
	_check(norm.size() == 1 and str(norm[0].get("id", "")) == "evt_001", "① 归一化委托 runner（自动编号）")

	# 校验：结构错误 + 引用图谱（summon ref 撞关卡单位 / 对话 id 缺失 / 合法零错误）
	var bad := {"units": [{"ref": "boss"}],
		"events": [
			{"id": "e1", "trigger": {"type": "nope"}, "actions": [{"type": "move", "ref": "boss", "to": [1, 1]}]},
			{"id": "e2", "trigger": {"type": "level_start"},
				"actions": [{"type": "summon", "units": [{"x": 1, "y": 2, "class": "a", "ref": "boss"}]}]},
			{"id": "e3", "trigger": {"type": "level_start"}, "actions": [{"type": "dialog", "dialog": "missing_x"}]},
		]}
	var errs: Array[String] = EventData.validate(bad)
	var joined := "; ".join(errs)
	_check(errs.size() == 3, "① 校验命中 3 处（实际 %d）" % errs.size())
	_check(joined.contains("未知触发器"), "① 校验含未知触发器")
	_check(joined.contains("与关卡单位重名"), "① 校验含 summon ref 撞关卡单位")
	_check(joined.contains("对话表无此 id"), "① 校验含对话 id 缺失")
	var good := {"units": [{"ref": "boss"}],
		"events": [{"id": "ok", "trigger": {"type": "unit_died", "ref": "boss"},
			"actions": [{"type": "dialog", "dialog": "dlg_0001"}]}]}
	_check(EventData.validate(good).is_empty(), "① 合法配置零错误")


# ============================================================================
# 场景② LevelData roundtrip（events 段随关卡 JSON 走同一保存出口）
# ============================================================================

func _test_level_roundtrip() -> void:
	var d = LevelData.create_split("_tmp_event_editor_test", 16, 12)
	d.set_level_name("事件测试关")
	d.add_unit({"character": "chr_test", "team": "enemy", "x": 3, "y": 3, "ref": "boss", "scene": 0})
	EventData.set_events(d.doc, [
		{"id": "evt_001", "once": true, "trigger": {"type": "level_start"},
			"actions": [{"type": "dialog", "dialog": "dlg_0001"}]},
		{"id": "evt_002", "once": false, "trigger": {"type": "unit_reached_cell", "cells": [[5, 5]]},
			"actions": [{"type": "summon", "units": [{"class": "sword_warden", "team": "enemy", "x": 5, "y": 5, "ref": "rein"}]}]},
	])
	_check(d.save_to_file(TMP), "② 保存（含 events 段）")
	var d2 = LevelData.load_from_file(TMP)
	_check(d2 != null, "② 读回")
	var evs: Array = EventData.get_events(d2.doc)
	_check(evs.size() == 2, "② events 段读回 2 条")
	_check(str(evs[1].get("id", "")) == "evt_002"
		and ((evs[1].get("trigger", {}) as Dictionary).get("cells", []) as Array).size() == 1,
		"② 事件内容语义一致（触发器 cells 保留）")
	# 归一化口径：读回后校验不引入新错误（summon ref "rein" 不在关卡单位 = 合法——只撞名才报错）
	_check(EventRunner.norm_events(evs).size() == 2, "② 读回段可直接归一化")

	# 空段不落盘：摘除后保存，JSON 文本无 events 键
	EventData.set_events(d2.doc, [])
	_check(d2.save_to_file(TMP), "② 摘除后保存")
	var text := FileAccess.get_file_as_string(TMP)
	_check(not text.contains("\"events\""), "② 空段不落盘（JSON 无 events 键）")

	DirAccess.remove_absolute(TMP)
	if FileAccess.file_exists(TMP_SCENE):
		DirAccess.remove_absolute(TMP_SCENE)


# ============================================================================
# 场景④ 事件/动作列表拖动排序（2026-11-29，_apply_reorder 纯数据语义）
# ============================================================================

func _test_event_drag_reorder() -> void:
	var doc := {"events": [
		{"id": "e1", "trigger": {"type": "level_start"},
			"actions": [{"type": "dialog", "dialog": "dlg_0001"}, {"type": "fx", "fx": "death_smoke"}]},
		{"id": "e2", "trigger": {"type": "turn_start"}, "actions": [{"type": "face", "dir": "up"}]},
		{"id": "e3", "trigger": {"type": "turn_end"}, "actions": []},
	]}
	var sec: VBoxContainer = EventSection.new()
	sec.setup(func() -> Dictionary: return doc,
		func() -> void: pass,
		func(_m: String) -> void: pass,
		func() -> Array: return [],
		func() -> Array: return [])
	sec._ev_i = 0
	# 下拖：e1 落到悬停项 e3 之下 = [e2, e3, e1]
	sec._apply_reorder("ev", 0, 2)
	var evs: Array = doc["events"]
	_check(evs.size() == 3 and str(evs[0].get("id", "")) == "e2"
		and str(evs[1].get("id", "")) == "e3" and str(evs[2].get("id", "")) == "e1",
		"④ 事件下拖 0→2 = [e2,e3,e1]")
	_check(sec._ev_i == 2, "④ 事件拖动后选中跟随新位")
	# 上拖：e1 回到顶
	sec._apply_reorder("ev", 2, 0)
	_check(str(doc["events"][0].get("id", "")) == "e1"
		and str(doc["events"][1].get("id", "")) == "e2", "④ 事件上拖 2→0 归位")
	# 拖到空白（-1）= 末尾
	sec._apply_reorder("ev", 0, -1)
	_check(str(doc["events"][2].get("id", "")) == "e1", "④ 事件拖空白 = 末尾")
	# 同位 / 越界来源 = 无操作
	var before: Array = (doc["events"] as Array).map(func(e: Variant) -> String:
		return str((e as Dictionary).get("id", "")))
	sec._apply_reorder("ev", 1, 1)
	sec._apply_reorder("ev", 99, 0)
	var after: Array = (doc["events"] as Array).map(func(e: Variant) -> String:
		return str((e as Dictionary).get("id", "")))
	_check(before == after, "④ 同位/越界拖动无操作")
	# 动作列表：e1 现位于末尾（下标 2），选它排动作
	sec._ev_i = 2
	sec._rebuild_event_form()
	sec._act_i = 0
	sec._apply_reorder("act", 0, 1)
	var acts: Array = (doc["events"][2] as Dictionary).get("actions", [])
	_check(acts.size() == 2 and str(acts[0].get("type", "")) == "fx"
		and str(acts[1].get("type", "")) == "dialog", "④ 动作 0→1 交换")
	_check(sec._act_i == 1, "④ 动作拖动后选中跟随新位")
	# 召唤 / move 多单位条目：e4 挂 summon（3 条），e5 挂 move 多单位（3 条）
	(doc["events"] as Array).append({"id": "e4", "trigger": {"type": "level_start"},
		"actions": [{"type": "summon", "units": [
			{"ref": "u1", "x": 1, "y": 1}, {"ref": "u2", "x": 2, "y": 2}, {"ref": "u3", "x": 3, "y": 3}]}]})
	(doc["events"] as Array).append({"id": "e5", "trigger": {"type": "level_start"},
		"actions": [{"type": "move", "units": [
			{"ref": "m1", "to": [0, 0]}, {"ref": "m2", "to": [1, 1]}, {"ref": "m3", "to": [2, 2]}]}]})
	sec._ev_i = 3
	sec._rebuild_event_form()
	sec._act_i = 0
	sec._apply_reorder("sum", 0, 2)
	var sunits: Array = (((doc["events"] as Array)[3] as Dictionary).get("actions", []) as Array)[0].get("units", [])
	_check(sunits.size() == 3 and str(sunits[0].get("ref", "")) == "u2"
		and str(sunits[1].get("ref", "")) == "u3" and str(sunits[2].get("ref", "")) == "u1",
		"④ 召唤条目下拖 0→2 = [u2,u3,u1]")
	_check(sec._sum_i == 2, "④ 召唤条目拖动后选中跟随新位")
	sec._ev_i = 4
	sec._rebuild_event_form()
	sec._act_i = 0
	sec._apply_reorder("mv", 2, 0)
	var munits: Array = (((doc["events"] as Array)[4] as Dictionary).get("actions", []) as Array)[0].get("units", [])
	_check(munits.size() == 3 and str(munits[0].get("ref", "")) == "m3"
		and str(munits[1].get("ref", "")) == "m1", "④ move 条目上拖 2→0")
	_check(sec._mv_i == 0, "④ move 条目拖动后选中跟随新位")
	# face 多单位条目：e6 挂 face units（3 条，dir/toward 混排）
	(doc["events"] as Array).append({"id": "e6", "trigger": {"type": "level_start"},
		"actions": [{"type": "face", "units": [
			{"ref": "f1", "dir": "left"}, {"ref": "f2", "toward": [3, 3]}, {"ref": "f3", "dir": "up"}]}]})
	sec._ev_i = 5
	sec._rebuild_event_form()
	sec._act_i = 0
	sec._apply_reorder("fc", 0, 2)
	var funits: Array = (((doc["events"] as Array)[5] as Dictionary).get("actions", []) as Array)[0].get("units", [])
	_check(funits.size() == 3 and str(funits[0].get("ref", "")) == "f2"
		and str(funits[1].get("ref", "")) == "f3" and str(funits[2].get("ref", "")) == "f1",
		"④ face 条目下拖 0→2 = [f2,f3,f1]")
	_check(sec._fc_i == 2, "④ face 条目拖动后选中跟随新位")
	sec.queue_free()


# ============================================================================
# 场景⑤ set_ai 动作（2026-11-29）：添加缺省口径 + 动作列表摘要
# （表单控件行为与运行时校验同源——归一化/校验均委托 EventRunner 静态层，不在此重复）
# ============================================================================

func _test_set_ai_editor() -> void:
	var doc := {"events": [{"id": "e1", "trigger": {"type": "level_start"}, "actions": []}]}
	var sec: VBoxContainer = EventSection.new()
	sec.setup(func() -> Dictionary: return doc,
		func() -> void: pass,
		func(_m: String) -> void: pass,
		func() -> Array: return [],
		func() -> Array: return [])
	sec._ev_i = 0
	sec._on_add_action(doc["events"][0], "set_ai")
	var acts: Array = (doc["events"][0] as Dictionary).get("actions", [])
	_check(acts.size() == 1 and str(acts[0].get("type", "")) == "set_ai"
		and str(acts[0].get("team", "")) == "enemy"
		and str((acts[0].get("ai", {}) as Dictionary).get("type", "")) == "alert",
		"⑤ set_ai 添加缺省（敌方全体 → 警戒）")
	var brief: String = sec._act_brief(acts[0])
	_check(brief.contains("警戒") and brief.contains("敌方"),
		"⑤ set_ai 摘要含 AI 类型名与队伍（实际：%s）" % brief)
	(acts[0]["ai"] as Dictionary)["turns"] = 3
	_check(sec._act_brief(acts[0]).contains("3回合"), "⑤ set_ai 摘要含生效回合数")
	# 校验同源：编辑器侧 validate 对 set_ai 合法/非法配置与运行时同一口径
	var bad := {"units": [{"ref": "u1"}],
		"events": [{"id": "b1", "trigger": {"type": "level_start"},
			"actions": [{"type": "set_ai", "team": "enemy", "ai": {"type": "nope"}}]}]}
	var berrs: Array[String] = EventData.validate(bad)
	_check(berrs.size() == 1 and str(berrs[0]).contains("AI 类型未知"),
		"⑤ set_ai 非法 AI 类型编辑器校验命中")
	sec.queue_free()


# ============================================================================
# 场景③ 画布 events 模式（UI 输入路径行为级回归，同台账 #28 口径）
# ============================================================================

func _test_canvas_events_mode() -> void:
	var d = LevelData.create_split("_tmp_event_canvas", 12, 10)
	var cv: Control = LevelCanvas.new()
	cv.data = d
	cv.editor_mode = "events"
	root.add_child(cv)
	await process_frame
	await process_frame
	var got: Array = []
	cv.event_cell_clicked.connect(func(c: Vector2i) -> void: got.append(c))
	# 左键按下单元格 (3,2)：pos = pan + cell*cs + 半格（cs = 40×zoom 1.0）
	var pos: Vector2 = cv.pan + Vector2(3 * 40 + 20, 2 * 40 + 20)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = pos
	cv._gui_input(ev)
	_check(got.size() == 1 and got[0] == Vector2i(3, 2), "③ events 左键拾格信号 (3,2)")
	# 界外点击不发信号
	got.clear()
	var ev2 := InputEventMouseButton.new()
	ev2.button_index = MOUSE_BUTTON_LEFT
	ev2.pressed = true
	ev2.position = Vector2(-500, -500)
	cv._gui_input(ev2)
	_check(got.is_empty(), "③ 界外点击静默")
	cv.queue_free()
