extends SceneTree
## 一次性诊断脚本（不入库）：辎重抽屉卡片状态配色视觉验证 + 截图 ×2。
## 用法：D:\game-01\tools_bin\Godot_v4.7.2-stable_win64.exe --path D:\\game-01 -s res://tools/diag_supply_panel_white.gd
## 出：_diag_supply_ok.png（辎重充足：满足 = 白底绿字）/ _diag_supply_poor.png（辎重 0：不满足 = 灰底红字）

const SHOT_OK := "D:/game-01/_diag_supply_ok.png"
const SHOT_POOR := "D:/game-01/_diag_supply_poor.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	var m: Main = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	for i: int in range(4):
		await process_frame
	m.event_runner = null
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 截图1：辎重充足 → 全部满足（白底绿字）
	m.supply.add_supply(100)
	m.supply_panel.open()
	for i: int in range(3):
		await process_frame
	m.get_viewport().get_texture().get_image().save_png(SHOT_OK)
	print("截图1（满足：白底绿字）→ " + SHOT_OK)
	# 截图2：辎重清零 → 全部不满足（灰底红字）
	m.supply.value = 0
	m.supply_panel.refresh()
	for i: int in range(3):
		await process_frame
	m.get_viewport().get_texture().get_image().save_png(SHOT_POOR)
	print("截图2（不满足：灰底红字）→ " + SHOT_POOR)
	quit(0)
