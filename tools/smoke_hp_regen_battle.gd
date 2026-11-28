extends SceneTree
## 2026-11-28 HP 恢复端到端冒烟（v2：时点=回合开始，与 MP 恢复同时点；满血也飘表现）：
## 真实启动 Battle0004（张奇 hp_regen 装配 + _turn_start_regen 结算 + action_end_upkeep 不再回血）
## 运行：godot --headless --path D:\game-01 -s res://tools/smoke_hp_regen_battle.gd

var checks := 0
var failures := 0
var m: Main


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	# 快速布阵 + 确认开战（与玩家真实路径一致）
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame

	# ① 敌方张奇：出厂 hp_regen 装配
	var boss: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.character_id == "chr_zhangqi" and u.hp > 0:
			boss = u
	_check(boss != null, "① 战场存在张奇")
	if boss != null:
		_check(boss.hp_regen == 1, "① 张奇 hp_regen=1（实际 %d）" % boss.hp_regen)
		# ② 回合开始结算：受伤 5 → _turn_start_regen → 回血 1
		boss.take_damage(5)
		var hp_hurt := boss.hp
		m._turn_start_regen(boss)
		_check(boss.hp == hp_hurt + 1, "② 回合开始恢复 1（%d→%d）" % [hp_hurt, boss.hp])
		# ③ 满血：不溢出，仍出表现（heal 封顶；满血也走结算）
		boss.hp = boss.max_hp
		m._turn_start_regen(boss)
		_check(boss.hp == boss.max_hp, "③ 满血结算不溢出（hp=%d）" % boss.hp)
		# ④ 回归：行动结束 upkeep 不再回血
		boss.take_damage(4)
		var hp_before_upkeep := boss.hp
		m.action_end_upkeep(boss)
		_check(boss.hp == hp_before_upkeep, "④ 行动结束 upkeep 不再回血（%d 保持）" % boss.hp)
		m._turn_start_regen(boss)
		_check(boss.hp == hp_before_upkeep + 1, "④ 随后回合开始补回 1（%d→%d）" % [hp_before_upkeep, boss.hp])

	# ⑤ 我方北地虎卫（玩家专属 HP恢复）
	var tiger: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.character_id == "chr_beidi_huwei" and u.hp > 0:
			tiger = u
	if tiger != null:
		_check(tiger.hp_regen == 1, "⑤ 北地虎卫 hp_regen=1（实际 %d）" % tiger.hp_regen)
		tiger.take_damage(3)
		var th := tiger.hp
		m._turn_start_regen(tiger)
		_check(tiger.hp == th + 1, "⑤ 北地虎卫回合开始恢复 1（%d→%d）" % [th, tiger.hp])
	else:
		_check(false, "⑤ 部署池含北地虎卫（未找到，需确认上阵名单）")

	print("")
	if failures == 0:
		print("HP 恢复回合开始冒烟：全绿，%d 项通过" % checks)
	else:
		print("HP 恢复回合开始冒烟：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
