extends SceneTree
## 一次性诊断（不入库）：选关界面整屏截图，核对锁定据点名条渲染。
## 用法：tools_bin/Godot_v4.7.2-stable_win64.exe --path . -s tools/diag_select_shot.gd（需窗口模式）

const SHOT := "D:/game-01/_diag_select.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	change_scene_to_file("res://scenes/level_select.tscn")
	for i: int in range(8):
		await process_frame
	await create_timer(0.5).timeout
	var img: Image = root.get_viewport().get_texture().get_image()
	img.save_png(SHOT)
	print("saved: ", SHOT)
	quit(0)
