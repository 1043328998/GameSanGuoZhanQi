# -*- coding: utf-8 -*-
"""
shot_runner.gd — run-game --shot 的 Godot 端执行器（无窗口、静音）

用法（由 tools/run_game.py 调用，不直接手跑）：
  godot --headless --path . --script tools/shot_runner.gd -- --scene <场景> --out <输出.png>

行为：
- 加载场景 → 等若干帧 → 截屏保存；
- 场景里若存在 Button，用模拟输入（InputEventMouseButton）真点一次，
  点不动（pressed 信号未触发）→ 输出 FAIL 并以非 0 退出；
- 无 Button 的场景记为"非交互"，只截图不点按。
截图只证明画出来了，不证明点得动；点得动由按钮断言证明。
"""
extends SceneTree


func _initialize() -> void:
	var scene_path := ""
	var out_path := ""
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--scene":
				i += 1
				scene_path = args[i]
			"--out":
				i += 1
				out_path = args[i]
		i += 1
	if scene_path == "" or out_path == "":
		printerr("FAIL: 缺少 --scene / --out 参数")
		quit(2)

	AudioServer.set_bus_mute(0, true)  # 静音：测试不打扰人

	var res: Resource = ResourceLoader.load(scene_path)
	if res == null:
		printerr("FAIL: 场景加载失败 ", scene_path)
		quit(1)
	var node: Node = (res as PackedScene).instantiate()
	root.add_child(node)
	# 等场景完成首帧渲染（多等几帧覆盖动画/布局稳定）
	for _f in range(6):
		await process_frame

	var buttons: Array[Button] = []
	_collect_buttons(node, buttons)
	var exit_code := 0
	if buttons.is_empty():
		print("[SHOT] 场景中无 Button：非交互画面，仅截图")
	else:
		var btn := buttons[0]
		# 探针必须用引用类型：GDScript lambda 按值捕获局部变量，布尔探针会恒为 false
		var fired := {"pressed": false}
		btn.pressed.connect(func(): fired.pressed = true, CONNECT_ONE_SHOT)
		var center: Vector2 = btn.get_global_rect().get_center()
		# 先注入鼠标移动事件刷新悬停状态（屏外窗口从未收到过 OS 鼠标事件）
		var motion := InputEventMouseMotion.new()
		motion.position = center
		motion.global_position = center
		root.push_input(motion)
		await process_frame
		for pressed in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_LEFT
			ev.position = center
			ev.pressed = pressed
			# Viewport 的鼠标焦点跟踪读 button_mask：手动注入必须补齐，
			# 否则按下/抬起配对不上，按钮永远收不到完整点击
			ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
			root.push_input(ev)
			await process_frame
		if fired.pressed:
			print("[SHOT] 模拟点击成功: ", btn.name)
		else:
			printerr("FAIL: 按钮点不动: ", btn.name, "（", btn.get_global_rect(), "）")
			exit_code = 1
		# 点按后等 UI 响应再截屏
		for _f in range(4):
			await process_frame

	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		printerr("FAIL: 截屏失败")
		quit(1)
	var save_err := img.save_png(out_path)
	if save_err != OK:
		printerr("FAIL: 保存 PNG 失败 ", out_path, " err=", save_err)
		quit(1)
	print("[SHOT] 已保存 ", out_path)
	quit(exit_code)


func _collect_buttons(n: Node, out: Array[Button]) -> void:
	# 只收集实际可见可点的按钮：隐藏层（如读档/选项层）里的按钮点不动是正常行为，
	# 拿它们做断言属于检查自身缺陷（约定不能只写在注释里——这条由可见性过滤兜底）。
	if n is Button and (n as Button).is_visible_in_tree():
		out.append(n)
	for c in n.get_children():
		_collect_buttons(c, out)
