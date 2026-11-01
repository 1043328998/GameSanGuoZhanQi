extends SceneTree
## level_04 冒烟测试（无头运行，非游戏本体）：
##   godot --headless --path . --script res://tools/smoke_level04.gd
## 加载体验关 → 校验单位生成 + 专属能力公式（预估/结算同口径的 ability_resolver 入口）

var _failures := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  ✓ " + label)
	else:
		_failures += 1
		printerr("  ✗ " + label)


func _initialize() -> void:
	Main.pending_level_path = "res://levels/level_04.json"
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await create_timer(1.5).timeout  # 等 _ready/_build_world 完成

	var main = scene
	print("== 关卡构建 ==")
	_check(main.units.size() == 16, "16 个单位生成（实际 %d）" % main.units.size())
	var logic_count := 0
	var display_count := 0
	for k: String in main.abilities.defs:
		if str(main.abilities.defs[k].get("type", "")) == "":
			display_count += 1
		else:
			logic_count += 1
	_check(main.abilities != null and logic_count == 8 and display_count == 4,
		"能力表：逻辑条目 8 条 + 纯显示条目 4 条（实际 %d+%d）" % [logic_count, display_count])

	var by_id := {}
	for u: Unit in main.units:
		by_id[u.class_id] = u

	print("== 能力公式 ==")
	# 弓兵：不动增幅 +3（移动后为 0）
	var bow: Unit = by_id["bow_soldier"]
	_check(main.abilities.attack_bonus(bow, by_id["heavy_guard"]) == 3, "弓兵未移动 攻击加成=+3")
	bow.moved_cells = 2
	_check(main.abilities.attack_bonus(bow, by_id["heavy_guard"]) == 0, "弓兵移动2格后 加成为0")
	bow.moved_cells = 0
	# 长弓兵 +5
	_check(main.abilities.attack_bonus(by_id["long_bowman"], bow) == 5, "长弓兵未移动 攻击加成=+5")
	# 轻骑兵冲锋 ≥3 格 +1；掠袭骑兵每格+1 上限3
	var lc: Unit = by_id["light_cavalry"]
	lc.moved_cells = 3
	_check(main.abilities.attack_bonus(lc, by_id["raider_cavalry"]) == 1, "轻骑兵移动3格 攻击加成=+1")
	lc.moved_cells = 0
	var rc: Unit = by_id["raider_cavalry"]
	rc.moved_cells = 9
	_check(main.abilities.attack_bonus(rc, lc) == 3, "掠袭骑兵移动9格 加成封顶+3")
	rc.moved_cells = 0
	# 重骑兵 ≥4 格 +2
	var hc: Unit = by_id["heavy_cavalry"]
	hc.moved_cells = 4
	_check(main.abilities.attack_bonus(hc, lc) == 2, "重骑兵移动4格 攻击加成=+2")
	hc.moved_cells = 0
	# 枪兵反骑：反击加成对骑兵+3、对步兵+2
	var lan: Unit = by_id["lancer"]
	_check(main.abilities.counter_bonus(lan, lc) == 3, "枪兵反击骑兵 加成=+3")
	_check(main.abilities.counter_bonus(lan, by_id["sword_warden"]) == 2, "枪兵反击步兵 加成=+2")
	# 伤害公式走 resolver：轻骑兵(21)冲3格+1 打 轻步兵(防4) = 18
	lc.moved_cells = 3
	_check(main.resolver.calc_damage(lc, by_id["light_infantry"]) == 18, "冲锋伤害 21+1-4=18")
	lc.moved_cells = 0
	# 纯减法无保底：医师(攻21) 打 重盾兵(防8) = 13；F vs S+++ 场景由换算表保证
	_check(main.resolver.calc_damage(by_id["physician"], by_id["heavy_guard"]) == 13, "医师打重盾兵 21-8=13")

	print("== 护卫 ==")
	# 把轻步兵挪到剑卫旁边 → 剑卫受击由轻步兵代受
	var inf: Unit = by_id["light_infantry"]
	var sw: Unit = by_id["sword_warden"]
	inf.position = main.board.grid_to_world(sw.anchor_cell() + Vector2i(1, 0))
	_check(main.abilities.guard_for(sw) == inf, "轻步兵在旁时 剑卫的代伤者=轻步兵")
	inf.position = main.board.grid_to_world(Vector2i(1, 7))  # 挪回原位
	_check(main.abilities.guard_for(sw) == sw, "轻步兵远离后 无代伤者")

	print("== 弓骑兵/武术家 ==")
	var br: Unit = by_id["bow_rider"]
	_check(main.abilities.bonus_move_remaining(br) == 5, "弓骑兵行动前剩余移动力=5")
	var pug: Unit = by_id["pugilist"]
	_check(main.abilities.grants_re_action(pug), "武术家技能后授予再行动")
	pug.re_action_used = true
	_check(not main.abilities.grants_re_action(pug), "再行动每回合1次")

	print("== 触发类效果（classes.json effects 表驱动） ==")
	_check(main.class_defs["heavy_guard"].get("effects", [{}])[0].get("func") == "guard", "重盾兵 effects 挂载 guard")
	_check(main.class_defs["catapult"].get("effects", [{}])[0].get("func") == "splash_damage", "投石机 effects 挂载 splash_damage")
	# 剑卫追击：命中后对承伤者追加2点固伤
	var hg: Unit = by_id["heavy_guard"]
	var hp0: int = hg.hp
	await main.abilities.on_attack_landed(by_id["sword_warden"], hg, hg, true)
	_check(hg.hp == hp0 - 2, "剑卫追击 追加2点固伤")
	# 投石机溅射：弓骑兵挪到重盾兵旁，主目标命中后被波及1点
	br.position = main.board.grid_to_world(hg.anchor_cell() + Vector2i(1, 0))
	var br_hp0: int = br.hp
	await main.abilities.on_attack_landed(by_id["catapult"], hg, hg, true)
	_check(br.hp == br_hp0 - 1, "投石机溅射 波及相邻单位1点")
	# 重骑兵击退：未达冲锋步数(0<4)不击退；达到(4格)击退1格
	var hc2: Unit = by_id["heavy_cavalry"]
	var pug_cell := pug.anchor_cell()
	hc2.moved_cells = 0
	await main.abilities.on_attack_landed(hc2, pug, pug, true)
	_check(pug.anchor_cell() == pug_cell, "重骑兵未冲锋(0格) 不击退")
	hc2.moved_cells = 4
	await main.abilities.on_attack_landed(hc2, pug, pug, true)
	_check(pug.anchor_cell() == pug_cell + Vector2i(0, 1), "重骑兵冲锋(4格) 击退1格")
	hc2.moved_cells = 0

	print("")
	if _failures == 0:
		print("SMOKE_OK")
	else:
		printerr("SMOKE_FAIL %d" % _failures)
	quit(_failures)
