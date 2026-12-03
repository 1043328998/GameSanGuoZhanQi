extends SceneTree
## 一次性诊断脚本（不入库）：森林盾形角标视觉验证 + 截图 ×2。
## 用法：D:\game-01\tools_bin\Godot_v4.7.2-stable_win64.exe --path D:\game-01 -s res://tools/diag_forest_badge.gd
## 出：D:/game-01/_diag_forest_zoom.png（森林簇近景）/ _diag_forest_wide.png（中景）

const SHOT_ZOOM := "D:/game-01/_diag_forest_zoom.png"
const SHOT_WIDE := "D:/game-01/_diag_forest_wide.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0003.json"
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	var m: Main = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	for i: int in range(4):
		await process_frame
	# 视觉诊断不需要开场事件：摘掉 runner，跳过对话框（否则 busy 拦部署）
	m.event_runner = null
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 森林簇 (0..2, 3..4)：世界 ≈ (96, 224)（cell 64）
	m.camera.position = Vector2(96, 224)
	m.camera.zoom = Vector2(2.2, 2.2)
	for i: int in range(3):
		await process_frame
	m.get_viewport().get_texture().get_image().save_png(SHOT_ZOOM)
	print("截图A（森林角标近景）→ " + SHOT_ZOOM)
	m.camera.position = Vector2(320, 320)
	m.camera.zoom = Vector2(1.1, 1.1)
	for i: int in range(3):
		await process_frame
	m.get_viewport().get_texture().get_image().save_png(SHOT_WIDE)
	print("截图B（中景）→ " + SHOT_WIDE)
	quit(0)
