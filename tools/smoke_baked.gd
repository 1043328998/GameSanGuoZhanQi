## 临时冒烟（2026-12-05）：烘焙资产播放链路验证。
## 1) 烘焙 meta 加载（SpriteFrames 构建、light 层识别） 2) _spawn 走 VfxBakedPlayer 并播完自毁
## 3) PixelDamageNumber 自绘数字步进 4) warm 任务表应为空（资产齐全）
## 用法: godot --headless --path D:\game-01 --script res://tools/smoke_baked.gd
extends SceneTree


func _initialize() -> void:
	# ① meta 加载
	for key: String in ["hit", "kill", "fire_plan", "supply_pack"]:
		var m := SkillVfx._baked_meta(key)
		var sf: SpriteFrames = m.get("frames", null)
		print("META ", key, " frames=", sf.get_frame_count("default") if sf != null else "MISSING", " light=", m.get("light_frames", null) != null)

	# ② 烘焙播放器生命周期（hit 0.53s / kill 0.93s 15fps）
	var layer := Node2D.new()
	root.add_child(layer)
	var spawned: Array = []
	for key: String in ["hit", "kill", "attack_basic"]:
		var fx := SkillVfx._spawn(layer, SkillVfx.entry(key), Vector2(64, 64), {}, key)
		print("SPAWN ", key, " -> ", fx.get_class(), "/", fx.get_script().get_global_name() if fx.get_script() else "?", " children=", fx.get_child_count())
		for c: Node in fx.get_children():  # 回归断言：centered 必须为 false（否则特效整体上移半个帧高）
			if c is AnimatedSprite2D:
				print("  anchor-check centered=", (c as AnimatedSprite2D).centered, " offset=", (c as AnimatedSprite2D).offset)
		spawned.append(fx)
	await create_timer(0.7).timeout  # 中途观测：帧应前进（hit 0.53s 应已自毁，属正常）
	for fx in spawned:  # 不能用强类型循环变量：已自毁实例会报 "invalid previously freed instance"
		if is_instance_valid(fx):
			var spr := (fx as Node2D).get_child(0) as AnimatedSprite2D
			print("  mid-state playing=", spr.is_playing(), " frame=", spr.frame, "/", spr.sprite_frames.get_frame_count("default"))
	await create_timer(0.8).timeout  # headless process_frame 非实时，用真实计时等待播完
	var alive := 0
	for fx in spawned:
		if is_instance_valid(fx):
			alive += 1
	print("AFTER 1.5s alive=", alive, " (expect 0: hit/kill/attack 均已播完自毁)")

	# ③ 自绘伤害数字
	var num := SkillVfx._spawn(layer, SkillVfx.entry("damage_number"), Vector2(64, 64), {"text": "-27"}, "damage_number")
	print("DMGNUM -> ", num.get_script().get_global_name(), " text=", num.text)
	await create_timer(1.3).timeout
	print("DMGNUM alive after 1.3s: ", is_instance_valid(num), " (expect false)")

	# ④ warm 任务表门控（资产齐全 → 空）
	print("WARM JOBS (expect 0): ", SkillVfx._collect_warm_jobs().size())
	print("VFX BAKED SMOKE DONE")
	quit(0)
