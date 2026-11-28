extends SceneTree
## 关卡事件编辑器测试（2026-11-28 二期收尾，方案 §5）：
##   场景① EventData 纯模型：段读写（空段摘除）/ 关卡 ref 收集 / 对话·fx 目录加载 /
##          归一化与校验委托 EventRunner（同源零双实现）
##   场景② LevelData roundtrip：events 段随关卡 JSON 保存/读回语义一致；空段不落盘
##   场景③ 画布 events 模式：左键拾格信号整条 _gui_input 路径（UI 输入路径行为级回归）
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_event_editor.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const LevelCanvas = preload("res://addons/level_editor/level_canvas.gd")
const EventData = preload("res://addons/level_editor/event_data.gd")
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
	_check(EventData.load_dialog_ids().has("dlg_ch1_ambush"), "① 对话表目录含 dlg_ch1_ambush")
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
			"actions": [{"type": "dialog", "dialog": "dlg_ch1_ambush"}]}]}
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
			"actions": [{"type": "dialog", "dialog": "dlg_ch1_ambush"}]},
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
