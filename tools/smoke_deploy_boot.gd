extends SceneTree
## 一次性冒烟：走真实启动通路（不钉 pending_level_path，读 gm_debug.json 默认关）
## → 应进入 Battle0004（在役唯一带布阵段关卡）的 deploy 布阵相位。
## 运行：godot --headless --path D:\game-01 -s res://tools/smoke_deploy_boot.gd
##（2026-11-28 自 Map1001 改钉：Map1001/level02 下线）

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("gm_default = " + SaveSystem.new().read_gm_default_level())
	var m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var ok: bool = m.deploy_panel != null and m.busy and m.deploy_panel.visible \
		and m.level_path == "res://data/levels/Battle0004.json"
	print("SMOKE deploy_boot: %s（level=%s panel=%s visible=%s busy=%s）" % [
		"PASS" if ok else "FAIL", m.level_path, str(m.deploy_panel != null),
		str(m.deploy_panel.visible) if m.deploy_panel != null else "-", str(m.busy)])
	m.queue_free()
	quit(0 if ok else 1)
