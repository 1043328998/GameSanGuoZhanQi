extends SceneTree
## 名将落地验证测试（2026-11-21，设计.xlsx 新增条目）：
## 场景 A：对穿重做——直线2格不分敌我、统一【攻击-1】（无逐目标递减）
## 场景 B：协防（张奇 ally_defense）——菱形1格内每有一个友方 Def+1（对角不计，上限+2），计入承伤公式
## 场景 C：协防 rank 2 → bonus×rank（单友方 +2，cap 封顶）
## 场景 D：反击强化（胡敌 counter_strike）——反击加成与枪林叠加；反击后击退攻击方 1 格
##
## 运行：
##   Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_generals_20261121.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk_unit(team: String, name: String, cell: Vector2i, hp := 30) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = team
	u.unit_name = name
	u.atk = 20
	u.def = 5
	u.hp = hp
	u.max_hp = 30
	u.position = Vector2(cell.x * 64 + 32, cell.y * 64 + 32)
	return u


func _mk_board(w := 12, h := 10) -> GridBoard:
	var b := GridBoard.new()
	b.load_data_only(w, h, {})
	root.add_child(b)
	return b


func _mk_vfx(board: GridBoard) -> BattleVFX:
	var v := BattleVFX.new()
	root.add_child(v)
	v.board = board
	return v


func _mk_resolver(board: GridBoard, list: Array) -> AbilityResolver:
	var r := AbilityResolver.new()
	root.add_child(r)
	r.board = board
	r.units = list
	r.vfx = _mk_vfx(board)
	r.talent_defs = {
		"ally_defense": {
			"id": "ally_defense", "name": "协防",
			"params": {"bonus": 1.0, "cap": 2.0},
			"gameplay": {"type": "ally_defense"},
		},
		"counter_strike": {
			"id": "counter_strike", "name": "反击强化",
			"params": {"bonus": 1.0, "knockback": 1.0},
			"gameplay": {"type": "counter_strike"},
		},
		"spear_forest": {
			"id": "spear_forest", "name": "枪林",
			"params": {"bonus": 2.0},
			"gameplay": {"type": "counter_up"},
		},
	}
	r.class_defs = {}
	return r


func _mk_executor(board: GridBoard, list: Array) -> SkillExecutor:
	var ex := SkillExecutor.new()
	root.add_child(ex)
	ex.board = board
	ex.units = list
	var resolver := CombatResolver.new()
	root.add_child(resolver)
	resolver.board = board
	resolver.vfx = _mk_vfx(board)
	ex.resolver = resolver
	ex.vfx = _mk_vfx(board)
	var t := Targeting.new()
	root.add_child(t)
	t.board = board
	ex.targeting = t
	ex.buff_defs = {}
	return ex


func _run() -> void:
	# ---------- 场景 A：对穿重做——直线2格不分敌我、统一 Atk-1 ----------
	var board_a := _mk_board()
	var caster_a := _mk_unit("player", "胡敌", Vector2i(3, 5))
	caster_a.facing = Unit.Facing.RIGHT  # 面向 +x（line 面积取面向）
	var foe_a := _mk_unit("enemy", "敌1", Vector2i(4, 5), 30)
	var ally_a := _mk_unit("player", "友", Vector2i(5, 5), 30)
	var away_a := _mk_unit("enemy", "远敌", Vector2i(6, 5), 30)  # 直线2格外（第3格），不应命中
	var ex_a := _mk_executor(board_a, [caster_a, foe_a, ally_a, away_a])
	var ctx_a := SkillExecutor.SkillContext.new()
	ctx_a.caster = caster_a
	ctx_a.main_target = caster_a
	ctx_a.foe_team = "enemy"
	ctx_a.skill_def = {"params": {"target": "self"},
		"gameplay": {"effects": [{"func": "aoe_damage", "area": "line", "area_size": 2}]}}
	await ex_a._fx_aoe_damage(ctx_a, {"func": "aoe_damage", "area": "line", "area_size": 2,
		"atk_scale": 1.0, "power": -1.0, "damage_type": "physical", "friendly_fire": true})
	_check(foe_a.hp == 16, "A：对穿命中首个单位 Atk20-1-Def5=14（hp 30→%d）" % foe_a.hp)
	_check(ally_a.hp == 16, "A：对穿不分敌我，第2格单位同伤 14（旧版递减应为13）（hp 30→%d）" % ally_a.hp)
	_check(caster_a.hp == 30, "A：对穿不含自身（line 面积不含中心格，hp=%d）" % caster_a.hp)
	_check(away_a.hp == 30, "A：直线2格外不受影响（hp=%d）" % away_a.hp)

	# ---------- 场景 B：协防——每个周围友方 +1，上限 +2 ----------
	var board_b := _mk_board()
	var zq_b := _mk_unit("enemy", "张奇", Vector2i(3, 5))
	zq_b.class_id = "zhangqi"
	zq_b.talents = {"ally_defense": 1.0}
	var res_b := _mk_resolver(board_b, [zq_b])
	_check(res_b.ally_def_bonus(zq_b) == 0, "B：菱形1格内无友方 → 协防 +0")
	var buddy_b := _mk_unit("enemy", "友军", Vector2i(4, 5), 30)
	res_b.units = [zq_b, buddy_b]
	_check(res_b.ally_def_bonus(zq_b) == 1, "B：菱形1格内 1 个友方 → 协防 Def+1")
	# 2 个友方（(4,5)+(3,4)）→ +2 封顶；对角 (4,4) 曼哈顿=2 不计数
	var buddy2_b := _mk_unit("enemy", "友军2", Vector2i(3, 4), 30)
	var diag_b := _mk_unit("enemy", "对角友", Vector2i(4, 4), 30)
	res_b.units = [zq_b, buddy_b, buddy2_b, diag_b]
	_check(res_b.ally_def_bonus(zq_b) == 2, "B：菱形1格内 2 个友方 → +2（对角不计，cap 封顶），实际 %d" % res_b.ally_def_bonus(zq_b))
	# 承伤口径：calc_damage 中协防计入防御（敌 Atk20 vs 张奇 Def5+2 → 13）
	var foe_b := _mk_unit("player", "攻方", Vector2i(6, 5), 20)
	var cr_b := CombatResolver.new()
	root.add_child(cr_b)
	cr_b.board = board_b
	cr_b.vfx = _mk_vfx(board_b)
	cr_b.abilities = res_b
	res_b.units = [zq_b, buddy_b, buddy2_b, diag_b, foe_b]
	_check(cr_b.calc_damage(foe_b, zq_b) == 13, "B：协防计入 calc_damage（20-(5+2)=13，实际 %d）" % cr_b.calc_damage(foe_b, zq_b))

	# ---------- 场景 C：协防 rank 2 → 单友方 +2（bonus×rank，cap 封顶） ----------
	var zq_c := _mk_unit("enemy", "张奇", Vector2i(3, 5))
	zq_c.class_id = "zhangqi"
	zq_c.talents = {"ally_defense": 2.0}
	var board_c := _mk_board()
	var res_c := _mk_resolver(board_c, [zq_c])
	_check(res_c.ally_def_bonus(zq_c) == 0, "C：rank 2 但无友方 → 协防 +0")
	var pal_c := _mk_unit("enemy", "友军", Vector2i(4, 5), 30)
	res_c.units = [zq_c, pal_c]
	_check(res_c.ally_def_bonus(zq_c) == 2, "C：rank 2 单友方 Def+2（bonus×rank，cap=2）")

	# ---------- 场景 D：反击强化——加成与枪林叠加 + 反击击退 ----------
	var board_d := _mk_board()
	var hd_d := _mk_unit("enemy", "胡敌", Vector2i(4, 5), 20)
	hd_d.class_id = "hudi"
	hd_d.talents = {"counter_strike": 1.0, "spear_forest": 1.0}
	var atk_d := _mk_unit("player", "攻方", Vector2i(5, 5), 20)
	var res_d := _mk_resolver(board_d, [hd_d, atk_d])
	# 反击加成 = counter_strike(+1) + 枪林(+2) = +3（calc_counter 内口径）
	_check(res_d.counter_bonus(hd_d, atk_d) == 3, "D：反击强化+1 与枪林+2 叠加 = +3（实际 %d）" % res_d.counter_bonus(hd_d, atk_d))
	_check(res_d.counter_knockback_distance(hd_d) == 1, "D：反击击退距离 1 格")
	# 反击击退结算：攻方 (5,5) 被击退至 (6,5)
	res_d.apply_counter_knockback(hd_d, atk_d)
	_check(board_d.world_to_grid(atk_d.position) == Vector2i(6, 5), "D：反击后攻击方击退 1 格 → (6,5)，实际 %s" % board_d.world_to_grid(atk_d.position))
	# 无天赋者不受击退影响
	var plain_d := _mk_unit("enemy", "杂兵", Vector2i(4, 6), 20)
	var atk2_d := _mk_unit("player", "攻方2", Vector2i(5, 6), 20)
	res_d.units = [plain_d, atk2_d]
	res_d.apply_counter_knockback(plain_d, atk2_d)
	_check(board_d.world_to_grid(atk2_d.position) == Vector2i(5, 6), "D：无反击强化天赋 → 不击退")

	print("")
	if failures == 0:
		print("名将落地测试：全绿，%d 项通过" % checks)
	else:
		print("名将落地测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
