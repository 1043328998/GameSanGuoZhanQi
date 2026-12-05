extends SceneTree
## 挤压-释放形变冒烟测试：
##   godot --path . --headless --script res://tools/smoke_deform.gd
## 校验点：
##   1) attack：0.8T 预蓄 0.86 → 命中帧附近窗口内捕获拉伸峰值 ≈1.18 → 归位无残留
##   2) 轴向映射：面向右 → 压缩在 x；面向下 → 压缩在 y（断言 y/x 比值 ≈ sq²，proc 统一缩放不影响比值）
##   3) hit 沿受力轴压扁（0.80）后回弹归位
##   4) 若场上有帧动画单位，在其上重跑 attack 主校验（真实渲染路径）

var failures := 0


func check(label: String, got: float, want: float, tol: float) -> void:
	var ok := absf(got - want) <= tol
	if not ok:
		failures += 1
	print("%s: got=%.3f want=%.3f ±%.2f → %s" % [label, got, want, tol, "PASS" if ok else "FAIL"])


## 攻击主校验（对给定单位跑一轮）：返回是否全部通过
func run_attack_checks(u, facing, tag: String) -> void:
	u.facing = facing
	var impact_t: float = u.action_impact_time("attack")
	u.play_action("attack")
	check("%s 起始恒等" % tag, u._deform_sq, 1.0, 0.02)
	await create_timer(impact_t * 0.8).timeout
	check("%s 预蓄压缩" % tag, u._deform_sq, 0.86, 0.04)
	await create_timer(impact_t * 0.17).timeout  # 到达 ≈0.97T，仍在拉伸段
	# 峰值捕获：从 0.97T 起 0.09s 窗口内逐帧采样取最大（峰值单帧瞬时不做单点断言）
	var peak := 0.0
	for i: int in range(9):
		peak = maxf(peak, u._deform_sq)
		await create_timer(0.01).timeout
	check("%s 命中拉伸峰值" % tag, peak, 1.18, 0.06)
	await create_timer(0.30).timeout
	check("%s 归位 _deform_sq" % tag, u._deform_sq, 1.0, 0.02)
	check("%s 归位 scale 无残留" % tag, u._anim.scale.x / u._anim_base_scale.x, 1.0, 0.02)


func _initialize() -> void:
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await create_timer(1.0).timeout
	var main = scene
	var units: Array = main.units
	if units.is_empty():
		print("无单位，测试中止")
		quit(1)
	var u = units[0]
	var has_frames: bool = u._anim != null and u._anim.sprite_frames != null
	print("测试单位: ", u.name, " 帧动画层=", has_frames, " facing=", u.facing)

	await run_attack_checks(u, u.Facing.RIGHT, "attack横向")

	# 竖向轴映射：压缩落 y 轴——断言 y/x 比值（proc 统一缩放 sc 双轴同乘，比值中自动抵消）
	u.facing = u.Facing.DOWN
	u.play_action("attack")
	await create_timer(u.action_impact_time("attack") * 0.8).timeout
	var sy: float = u._anim.scale.y / u._anim_base_scale.y
	var sx: float = u._anim.scale.x / u._anim_base_scale.x
	check("竖向预蓄 y/x 比值≈sq²", sy / sx, 0.86 * 0.86, 0.06)
	await create_timer(0.6).timeout

	# hit：受力方向沿 -x（攻击者在左侧）
	var v = units[mini(1, units.size() - 1)]
	v.play_action("hit", Vector2(-64, 0))
	await create_timer(0.08).timeout
	check("hit@0.08 沿受力轴压扁", v._deform_sq, 0.80, 0.06)
	check("hit 压缩在x轴", v._anim.scale.x / v._anim_base_scale.x, 0.80, 0.08)
	check("hit 垂直轴鼓出", v._anim.scale.y / v._anim_base_scale.y, 1.20, 0.12)
	await create_timer(0.5).timeout
	check("hit 回弹归位", v._anim.scale.x / v._anim_base_scale.x, 1.0, 0.02)

	# 帧动画单位：spawn 一个序列帧兵种（sprite_art=auto，动画目录存在 → _anim 接管显示），
	# 在其上重跑 attack 主校验——真实渲染路径（proc 不运行，断言最干净）
	var framed: Unit = null
	for y: int in range(2, 12):
		for x: int in range(2, 14):
			framed = main._spawn_unit({"team": "player", "name": "形变测试兵", "x": x, "y": y,
				"size": 1, "level": 1, "hp": 10, "max_hp": 10, "atk": 4, "def": 2, "move": 5,
				"range": 1, "skills": [], "class": "behemoth", "sprite": "light_infantry"}, false)
			if framed != null:
				break
		if framed != null:
			break
	if framed != null:
		var fh: bool = framed._anim != null and framed._anim.sprite_frames != null
		print("帧动画单位: ", framed.name, " 帧动画层=", fh, " impact_t=", framed.action_impact_time("attack"))
		check("帧单位 attack 动画在播", 1.0 if fh and framed._anim.is_playing() else 0.0, 1.0, 0.01)
		await run_attack_checks(framed, framed.Facing.RIGHT, "帧attack")
		# 帧路径 hit：验证 _anim.scale 同步形变（受击凹势落在动画层上）
		framed.play_action("hit", Vector2(0, 64))  # 受力沿竖轴
		await create_timer(0.08).timeout
		check("帧hit 压缩在y轴", framed._anim.scale.y / framed._anim_base_scale.y, 0.80, 0.08)
		await create_timer(0.5).timeout
		check("帧hit 归位", framed._anim.scale.y / framed._anim_base_scale.y, 1.0, 0.02)
	else:
		print("!! 帧动画单位 spawn 失败")
		failures += 1

	# ---- cast_strike：打击型技能施法方形变（cast 动作挂独立档，锚 cast 命中帧）----
	u.facing = u.Facing.RIGHT
	var cast_t: float = u.action_impact_time("cast")
	u.play_action("cast", Vector2.ZERO, "cast_strike")
	check("cast_strike 起始恒等", u._deform_sq, 1.0, 0.02)
	await create_timer(cast_t * 0.8).timeout
	check("cast_strike 吟唱预蓄压缩", u._deform_sq, 0.88, 0.04)
	await create_timer(cast_t * 0.17).timeout
	var cast_peak := 0.0
	for i: int in range(9):
		cast_peak = maxf(cast_peak, u._deform_sq)
		await create_timer(0.01).timeout
	check("cast_strike 释放拉伸峰值", cast_peak, 1.15, 0.06)
	await create_timer(0.30).timeout
	check("cast_strike 归位", u._deform_sq, 1.0, 0.02)
	# 普通 cast（治疗/buff 口径）：零形变
	u.play_action("cast")
	await create_timer(0.05).timeout
	check("普通 cast 无形变", 1.0 if u._deform_action == "" else 0.0, 1.0, 0.01)
	await create_timer(0.6).timeout
	# fx_deals_damage 静态判定：伤害类 fx = true / 非伤害 = false
	var dmg_def := {"gameplay": {"effects": [{"func": "aoe_damage"}, {"func": "apply_buff"}]}}
	var heal_def := {"gameplay": {"effects": [{"func": "aoe_heal"}]}}
	check("fx_deals_damage 混合效果伤害技", 1.0 if SkillExecutor.fx_deals_damage(dmg_def) else 0.0, 1.0, 0.01)
	check("fx_deals_damage 纯治疗技", 1.0 if not SkillExecutor.fx_deals_damage(heal_def) else 0.0, 1.0, 0.01)

	print("全部通过" if failures == 0 else "%d 项失败" % failures)
	quit(0 if failures == 0 else 1)
