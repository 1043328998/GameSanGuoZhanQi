extends SceneTree
## 信息抽屉 frame 定版验收：选技能最多的单位 + 挂 2 个 buff → 截整抽屉
## 运行：Godot --path D:\game-01 --script res://tools/ui_drawer_check.gd（窗口模式，勿 headless）

func _initialize() -> void:
	await change_scene_to_file("res://scenes/main.tscn")
	for i in 10:
		await process_frame
	var main: Main = current_scene

	# 技能最多的单位（策士 10 技能 → 覆盖 5×2 满阵）
	var target: Unit = null
	for u: Unit in main.units:
		if target == null or u.skills.size() > target.skills.size():
			target = u
	print("target=", target.unit_name if target != null else "?", " skills=", target.skills.size() if target != null else 0)

	# 挂 2 个 buff 验证中区底槽信息栏
	var buff_ids: Array = main.buff_defs.keys()
	if target != null and buff_ids.size() > 0:
		target.add_buff(main.buff_defs[buff_ids[0]], "验收")
	if target != null and buff_ids.size() > 1:
		target.add_buff(main.buff_defs[buff_ids[1]], "验收")
	# 给一个技能挂上运行时冷却，验证 CD 角标 + 置灰
	if target != null and not target.skills.is_empty():
		target.cooldowns[target.skills[0]] = 2
	# 前插两个有正式图标的技能，验证圆形裁剪图标
	if target != null:
		target.skills.insert(0, "fire_plan")
		target.skills.insert(1, "emergency_supply")

	if target != null:
		main._select_unit(target)
		main._set_state(Main.State.SELECTED)
	for i in 6:
		await process_frame
	await _shot("v3_drawer.png")

	# 模拟点击技能格 → 钉住二级信息卡（烈火 = 带冷却的第 3 格）
	var cells := main.hud.info_window.skill_panel._active_grid.get_children()
	if cells.size() > 2:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = true
		cells[2].gui_input.emit(ev)
		await process_frame
		await process_frame
		await _shot("v3_click_skill.png")

	# 模拟点击 buff 芯片 → 钉住 buff 信息卡
	var buff_items := main.hud.info_window.char_panel._buff_box.get_children()
	if buff_items.size() > 0:
		var ev2 := InputEventMouseButton.new()
		ev2.button_index = MOUSE_BUTTON_LEFT
		ev2.pressed = true
		buff_items[0].gui_input.emit(ev2)
		await process_frame
		await process_frame
		await _shot("v3_click_buff.png")
	print("done")
	quit()


func _shot(fname: String) -> void:
	root.get_viewport().get_texture().get_image().save_png("docs/ui_review/%s" % fname)
	print("saved ", fname)
