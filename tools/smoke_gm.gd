extends SceneTree
## GM 下拉真实环境复现（必须非 --headless 运行，弹真窗口约4秒）：
##   godot --path . --script res://tools/smoke_gm.gd

func _motion(pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	Input.parse_input_event(ev)
	await process_frame


func _click(pos: Vector2) -> void:
	for p in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = p
		ev.position = pos
		Input.parse_input_event(ev)
		await process_frame


func _initialize() -> void:
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await create_timer(1.5).timeout
	var main = scene
	print("视口: ", root.size)
	# 初始同步校验：下拉选中项应等于当前关卡索引，按钮标签应提示「已在当前关卡」
	var opt0: OptionButton = main.gm_panel.level_option
	var expected: int = main.gm_panel._level_paths.find(main.level_path)
	print("初始选中校验: 当前关索引=", expected, " 下拉 selected=", opt0.selected,
		" 按钮标签=", main.gm_panel.switch_button.text,
		"（", "通过" if opt0.selected == expected else "不通过", "）")
	main.gm_panel.toggle()
	await process_frame

	var opt: OptionButton = main.gm_panel.level_option
	var r: Rect2 = opt.get_global_rect()
	print("下拉矩形: ", r, " 项: ", opt.item_count)

	await _motion(r.get_center())
	var h := root.gui_get_hovered_control()
	print("悬停命中: ", h.get_class() if h else "null", h == opt)

	await _click(r.get_center())
	await create_timer(0.3).timeout
	var popup: PopupMenu = opt.get_popup()
	print("点击后弹层可见: ", popup.visible, " 位置: ", popup.position, " 大小: ", popup.size)

	if popup.visible:
		var item_pos := Vector2(popup.position.x + 40, popup.position.y + 45.0)  # 第二项（行高约28px，内边距约10px）
		await _click(item_pos)
		await create_timer(0.2).timeout
		print("选第二项后 selected: ", opt.selected, "（期望 1）")
	quit(0)
