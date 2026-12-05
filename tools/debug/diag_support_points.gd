extends SceneTree
## 一次性诊断脚本（不入库）：支援点机关角标视觉验证 + 截图 ×2。
## 用法：D:\game-01\tools_bin\Godot_v4.7.2-stable_win64.exe --path D:\game-01 -s res://tools/diag_support_points.gd
## 出：D:/game-01/_diag_support_a.png（三点全可用：蓝旗）/ _diag_support_b.png（(13,18) 已部署：灰旗+新单位）

const SHOT_A := "D:/game-01/_diag_support_a.png"
const SHOT_B := "D:/game-01/_diag_support_b.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	var m: Main = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	for i: int in range(4):
		await process_frame
	# 视觉诊断不需要开场事件：摘掉 runner，跳过 dlg_ch1_ambush 对话框（否则 busy 拦部署）
	m.event_runner = null
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 辎重补足（开局 5 < 增援价 6）+ 镜头对准支援点区（(13..15,18) 世界坐标 ≈ (928,1184)）
	m.supply.add_supply(100)
	m.camera.position = Vector2(928, 1100)
	m.camera.zoom = Vector2(1.6, 1.6)
	for i: int in range(3):
		await process_frame
	m.get_viewport().get_texture().get_image().save_png(SHOT_A)
	print("截图A（三点可用）→ " + SHOT_A)
	# 部署一人到 (13,18) → 该点转灰
	var rid := ""
	for cid: String in m.supply.reserve_ids:
		if not m.supply.deployed_ids.has(cid):
			rid = cid
			break
	if not m.start_supply_place("reinforce", rid):
		print("!! start_supply_place 失败（busy/门控）")
		quit(1)
		return
	m._do_supply_place(Vector2i(13, 18))
	for i: int in range(3):
		await process_frame
	m.get_viewport().get_texture().get_image().save_png(SHOT_B)
	print("截图B（(13,18) 已部署→灰）→ " + SHOT_B)
	quit(0)
