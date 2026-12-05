## 临时冒烟（2026-12-05）：验证 warm_cache 预热链路——任务去重、隐藏节点播完、缓存可复用。
## 用法: godot --headless --path D:\game-01 --script res://tools/smoke_warm.gd
extends SceneTree


func _initialize() -> void:
	SkillVfx.warm_cache()
	var t0 := Time.get_ticks_msec()
	var guard := 0
	while SkillVfx._warm_running and guard < 20000:
		await process_frame
		guard += 1
	var wall := Time.get_ticks_msec() - t0
	print("WARM done wall=", wall, "ms frames=", guard)
	# 预热后再 spawn 应零烘焙（直接成功）
	var layer := Node2D.new()
	root.add_child(layer)
	var ok := 0
	for key: String in ["kill", "hit", "fire_plan", "supply_pack"]:
		if SkillVfx._spawn(layer, SkillVfx.entry(key), Vector2(64, 64)) != null:
			ok += 1
	print("POST-WARM SPAWN ok=", ok)
	quit(0)
