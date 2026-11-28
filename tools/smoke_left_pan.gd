extends SceneTree
## 左键拖拽平移冒烟测试（无头运行）：
##   godot --headless --path . --script res://tools/smoke_left_pan.gd
## 验证 2026-11-01 改动：左键按住移动超过阈值 = 拖拽平移（松开不触发点选）；
## 位移小于阈值 = 点选；中键拖拽仍然可用。
## 注意：headless 窗口 64×64 + 拉伸模式下，合成事件的 position 会被引擎乘以
## (视口/窗口) 倍率换算成视口坐标，所以事件坐标一律用 cam.get_viewport_transform()
## 正向换算（世界→窗口），位移步长按窗口像素换算（1 窗口 px ≈ 30 视口 px）。

const WIN_PER_VP := 1.0 / 30.0   # headless 64px 窗口 / 1920 视口
const NUDGE_WIN := 0.08          # 0.08×3 窗口 px ≈ 7 视口 px < 8px 阈值
const DRAG_WIN := 2.0            # 2 窗口 px ≈ 60 视口 px > 8px 阈值

var _failures := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  ✓ " + label)
	else:
		_failures += 1
		printerr("  ✗ " + label)


func _button(pos: Vector2, idx: int, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = idx
	ev.pressed = pressed
	ev.position = pos
	Input.parse_input_event(ev)
	await process_frame


func _motion(pos: Vector2, button_mask: int = 0) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.button_mask = button_mask
	Input.parse_input_event(ev)
	await process_frame


func _initialize() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await create_timer(1.5).timeout
	var main = scene
	if main.game_manager == null or main.game_manager.current != GameManager.Turn.PLAYER:
		printerr("  ✗ 未进入玩家回合，终止")
		_failures += 1
		quit(1)
		return

	var cam: Camera2D = main.camera
	# 进关时的镜头补间会移动相机变换：先掐断再取坐标，保证换算与点选时刻一致
	main._kill_focus_tween()
	await process_frame
	# 世界→事件坐标：viewport_transform（世界→窗口），与真实运行时事件坐标同口径
	var to_win := func(world: Vector2) -> Vector2:
		return cam.get_viewport_transform() * world

	# 找到一个未行动的己方单位作为点选目标
	var target = null
	for u in main.units:
		if u.team == main.TEAM_PLAYER and not u.moved:
			target = u
			break
	if target == null:
		printerr("  ✗ 找不到可点选的己方单位，终止")
		_failures += 1
		quit(1)
		return
	var unit_win: Vector2 = to_win.call(target.global_position)
	print("目标单位事件坐标: ", unit_win, " 相机初始: ", cam.position)

	# 1) 原地点击（按下即松开，无移动）→ 应选中单位
	await _button(unit_win, MOUSE_BUTTON_LEFT, true)
	await _button(unit_win, MOUSE_BUTTON_LEFT, false)
	_check(main.selected == target, "原地点击选中单位")
	await _button(unit_win, MOUSE_BUTTON_RIGHT, true)   # 右键取消选中
	await _button(unit_win, MOUSE_BUTTON_RIGHT, false)
	_check(main.selected == null, "右键取消选中（基线正常）")

	# 2) 左键按住拖动（远超阈值）→ 应平移视角且松开不触发点选
	var start: Vector2 = cam.position
	var drag_from: Vector2 = to_win.call(cam.get_screen_center_position())
	await _button(drag_from, MOUSE_BUTTON_LEFT, true)
	for i in range(1, 4):
		await _motion(drag_from + Vector2(DRAG_WIN * i, 0), MOUSE_BUTTON_MASK_LEFT)
	await _motion(drag_from + Vector2(DRAG_WIN * 4, 0), MOUSE_BUTTON_MASK_LEFT)
	await _button(drag_from + Vector2(DRAG_WIN * 4, 0), MOUSE_BUTTON_LEFT, false)
	_check(cam.position != start, "左键拖拽移动了相机")
	_check(main.selected == null, "拖拽后未触发点选")

	# 3) 小位移（低于阈值）→ 应按点选处理（拖拽移动过相机，先等一帧再按新变换重取坐标）
	await process_frame
	unit_win = to_win.call(target.global_position)
	await _button(unit_win, MOUSE_BUTTON_LEFT, true)
	for i in range(1, 4):
		await _motion(unit_win + Vector2(NUDGE_WIN * i, 0), MOUSE_BUTTON_MASK_LEFT)
	await _button(unit_win + Vector2(NUDGE_WIN * 3, 0), MOUSE_BUTTON_LEFT, false)
	_check(main.selected == target, "3px 小位移仍判定为点选")

	print("全部通过" if _failures == 0 else "失败 " + str(_failures) + " 项")
	quit(1 if _failures > 0 else 0)
