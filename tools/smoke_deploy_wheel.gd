extends SceneTree
## 布阵相位滚轮冒烟：滚轮悬停角色池 = 只滚池子不缩放镜头；悬停棋盘 = 正常缩放。
## 真实窗口几何（headless 脚本默认 64×64 视口会让控件矩形全部落在窗外，必须重置尺寸）。
## 运行：D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://tools/smoke_deploy_wheel.gd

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


func _find_scroll(n: Node) -> ScrollContainer:
	if n is ScrollContainer:
		return n
	for c: Node in n.get_children():
		var r := _find_scroll(c)
		if r != null:
			return r
	return null


func _wheel(pos: Vector2, down: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP
	ev.pressed = true
	ev.position = pos
	root.push_input(ev)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel == null:
		print("  FAIL  未进入布阵相位（level=%s）" % m.level_path)
		quit(1)
		return
	var scroll := _find_scroll(m.deploy_panel)
	if scroll == null:
		print("  FAIL  面板内无角色池 ScrollContainer")
		quit(1)
		return
	var center := scroll.get_global_rect().get_center()
	# 悬停预置（真实游戏里鼠标移动自然建立）
	var motion := InputEventMouseMotion.new()
	motion.position = center
	root.push_input(motion)
	await process_frame
	# ① 池子中部向下滚：池子滚动 + 镜头不缩放
	var z0: Vector2 = m.camera.zoom
	var s0 := scroll.scroll_vertical
	_wheel(center, true)
	await process_frame
	_check(scroll.scroll_vertical > s0, "滚轮悬停池子：池子滚动")
	_check(m.camera.zoom == z0, "滚轮悬停池子：镜头不缩放")
	# ② 滚到底后继续向下滚：池子不动 + 镜头仍不缩放
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await process_frame
	z0 = m.camera.zoom
	_wheel(center, true)
	await process_frame
	_check(m.camera.zoom == z0, "池子滚到底：滚轮被吞，镜头不缩放")
	# ③ 对照：滚轮悬停棋盘区域 = 镜头正常缩放
	var board_pos := Vector2(center.x, scroll.get_global_rect().position.y - 300.0)
	motion.position = board_pos
	root.push_input(motion)
	await process_frame
	z0 = m.camera.zoom
	_wheel(board_pos, true)
	await process_frame
	_check(m.camera.zoom != z0, "滚轮悬停棋盘：镜头正常缩放")
	m.queue_free()
	print("布阵滚轮冒烟：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)
