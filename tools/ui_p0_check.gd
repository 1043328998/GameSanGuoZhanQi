extends SceneTree
## P0 验收补拍：选中态 / 指令菜单（真实 _set_state(SELECTED) 与 _enter_command 链路）

func _initialize() -> void:
	await change_scene_to_file("res://scenes/main.tscn")
	for i in 10:
		await process_frame
	var main: Main = current_scene

	main._select_unit(main.units[0])
	main._set_state(Main.State.SELECTED)
	for i in 3:
		await process_frame
	await _shot("p0_02_selected.png")

	main._enter_command()
	for i in 3:
		await process_frame
	await _shot("p0_03_command.png")
	print("done")
	quit()

func _shot(fname: String) -> void:
	root.get_viewport().get_texture().get_image().save_png("docs/ui_review/%s" % fname)
	print("saved ", fname)
