extends SceneTree
## 数值重构二期·框架技能行为测试（2026-11-20 落地验证）：
## 场景 A：先登——伤害 = 施法者防御+2（定点，不减目标防御）；空路击退 1 格
## 场景 B：先登——击退被阻挡（落点被占）→ 目标停原地且施加【脱力】（Atk-2）
## 场景 C：脱力——携带者造成伤害后自动移除（combat_resolver.strike remove_on 口径）
## 场景 D：列阵——防御+1 生效，且带 knockback_immune 标记不被技能击退（无免疫目标正常被击退）
## 场景 E：斩马——自身菱形1格 AOE 不分敌我（敌+友均受伤）但不含自身
## 场景 F：followup_lowest——剑卫/大内近卫"攻击或技能后"追击自身周围1格 HP 最低敌方 1 点
##
## 运行：
##   Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_framework_skills.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。
##  determinism：命中恒 100% 必中、暴击体系已整体移除（2026-11-20）——strike 无任何随机分支。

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


func _mk_attacker(team: String, name: String, cell: Vector2i, atk := 4, def := 2) -> Unit:
	var u := _mk_unit(team, name, cell)
	u.atk = atk
	u.def = def
	return u


func _mk_board(w := 12, h := 10) -> GridBoard:
	var b := GridBoard.new()
	b.load_data_only(w, h, {})
	root.add_child(b)
	return b


func _load_buff_defs() -> Dictionary:
	var out := {}
	var f := FileAccess.open("res://ability-db/buffs.json", FileAccess.READ)
	if f != null:
		var data: Variant = JSON.parse_string(f.get_as_text())
		if data is Array:
			for b: Variant in data:
				if b is Dictionary and b.has("id"):
					out[str(b["id"])] = b
	return out


## 全链路基件：执行器/结算器/演出/瞄准全部入树（Node 不在树内 get_tree() 为 null，timer/飘字会炸）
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
	ex.targeting = _mk_targeting(board)
	ex.buff_defs = _load_buff_defs()
	return ex


func _mk_vfx(board: GridBoard) -> BattleVFX:
	var v := BattleVFX.new()
	root.add_child(v)
	v.board = board
	return v


func _mk_targeting(board: GridBoard) -> Targeting:
	var t := Targeting.new()
	root.add_child(t)
	t.board = board
	return t


func _fx_def_plus_strike(ex: SkillExecutor, caster: Unit, target: Unit) -> void:
	var ctx := SkillExecutor.SkillContext.new()
	ctx.caster = caster
	ctx.main_target = target
	ctx.foe_team = "enemy"
	ctx.skill_def = {}
	await ex._fx_def_plus_strike(ctx, {"func": "def_plus_strike", "plus": 2, "knock_distance": 1, "blocked_buff": "exhaustion"})


func _run() -> void:
	# ---------- 场景 A：先登空路——伤害=防御+2=4，击退 1 格 ----------
	var board_a := _mk_board()
	var caster_a := _mk_attacker("player", "先登", Vector2i(3, 5))
	var foe_a := _mk_unit("enemy", "敌", Vector2i(4, 5), 30)
	var ex_a := _mk_executor(board_a, [caster_a, foe_a])
	await _fx_def_plus_strike(ex_a, caster_a, foe_a)
	_check(foe_a.hp == 26, "A：先登伤害 = 防御2+2 = 4（hp 30→%d，不减目标防御）" % foe_a.hp)
	_check(board_a.world_to_grid(foe_a.position) == Vector2i(5, 5), "A：空路击退 1 格 → (5,5)")

	# ---------- 场景 B：先登阻挡——停原地 + 脱力 ----------
	var board_b := _mk_board()
	var caster_b := _mk_attacker("player", "先登", Vector2i(3, 5))
	var foe_b := _mk_unit("enemy", "敌", Vector2i(4, 5), 30)
	var wall_b := _mk_unit("enemy", "墙", Vector2i(5, 5), 999)
	wall_b.max_hp = 999
	var ex_b := _mk_executor(board_b, [caster_b, foe_b, wall_b])
	await _fx_def_plus_strike(ex_b, caster_b, foe_b)
	_check(board_b.world_to_grid(foe_b.position) == Vector2i(4, 5), "B：击退被阻挡 → 停在原地 (4,5)（伤害照算 hp=%d）" % foe_b.hp)
	_check(foe_b.has_buff("exhaustion"), "B：被阻挡 → 施加【脱力】")
	_check(foe_b.eff_atk() == 18, "B：脱力 Atk-2（20→%d）" % foe_b.eff_atk())

	# ---------- 场景 C：脱力——造成伤害后移除 ----------
	var board_c := _mk_board()
	var ex_c := CombatResolver.new()
	root.add_child(ex_c)
	ex_c.board = board_c
	ex_c.vfx = _mk_vfx(board_c)
	var dummy_c := _mk_unit("player", "沙包", Vector2i(7, 5), 999)
	dummy_c.max_hp = 999
	ex_c.strike(foe_b, dummy_c, 3)  # 脱力携带者出手造成伤害 → remove_on deal_damage 口径清除
	_check(not foe_b.has_buff("exhaustion"), "C：脱力携带者造成伤害后移除")

	# ---------- 场景 D：列阵——防御+1 + 击退免疫（无免疫目标正常被击退） ----------
	var board_d := _mk_board()
	var caster_d := _mk_attacker("player", "虎卫", Vector2i(3, 5), 4, 2)
	var foe_d := _mk_unit("enemy", "敌", Vector2i(4, 5), 30)
	var buffs_d := _load_buff_defs()
	caster_d.add_buff(buffs_d["formation"], "测试")
	_check(caster_d.eff_def() == 3, "D：列阵 Def+1（2→%d）" % caster_d.eff_def())
	_check(caster_d.has_buff_flag("knockback_immune"), "D：列阵带 knockback_immune 标记")
	var ex_d := _mk_executor(board_d, [caster_d, foe_d])
	var ctx_d := SkillExecutor.SkillContext.new()
	ctx_d.caster = caster_d
	ctx_d.main_target = foe_d
	ctx_d.foe_team = "player"
	ctx_d.skill_def = {"params": {"target": "unit_enemy"}}
	await ex_d._fx_knockback(ctx_d, {"func": "knockback", "to": "target", "distance": 1})
	_check(board_d.world_to_grid(foe_d.position) == Vector2i(5, 5), "D：无免疫目标正常被击退 → (5,5)")
	# 列阵者作为击退目标：原地不动（免疫生效）
	var pusher := _mk_attacker("enemy", "推", Vector2i(2, 5), 4, 2)
	var ctx_d2 := SkillExecutor.SkillContext.new()
	ctx_d2.caster = pusher
	ctx_d2.main_target = caster_d
	ctx_d2.foe_team = "enemy"
	ctx_d2.skill_def = {"params": {"target": "unit_enemy"}}
	await ex_d._fx_knockback(ctx_d2, {"func": "knockback", "to": "target", "distance": 1})
	_check(board_d.world_to_grid(caster_d.position) == Vector2i(3, 5), "D：列阵目标被击退 → 原地不动（免疫）")

	# ---------- 场景 E：斩马——自身菱形1格 AOE 不分敌我（不含自身） ----------
	var board_e := _mk_board()
	var caster_e := _mk_attacker("player", "剑卫", Vector2i(3, 5), 20, 5)
	var foe_e := _mk_unit("enemy", "敌", Vector2i(4, 5), 30)
	var ally_e := _mk_unit("player", "友", Vector2i(3, 4), 30)
	var away_e := _mk_unit("enemy", "远敌", Vector2i(6, 5), 30)  # 菱形1格外，不应命中
	var ex_e := _mk_executor(board_e, [caster_e, foe_e, ally_e, away_e])
	var ctx_e := SkillExecutor.SkillContext.new()
	ctx_e.caster = caster_e
	ctx_e.main_target = caster_e
	ctx_e.foe_team = "enemy"
	ctx_e.skill_def = {"params": {"target": "self"}}
	await ex_e._fx_aoe_damage(ctx_e, {"func": "aoe_damage", "area": "diamond", "area_size": 1, "atk_scale": 1.0,
		"power": -1.0, "damage_type": "physical", "friendly_fire": true, "except_self": true})
	_check(foe_e.hp == 16, "E：斩马命中敌方（Atk20-1-Def5=14，hp 30→%d）" % foe_e.hp)
	_check(ally_e.hp == 16, "E：斩马不分敌我命中友方（hp 30→%d）" % ally_e.hp)
	_check(caster_e.hp == 30, "E：斩马不含自身（hp=%d）" % caster_e.hp)
	_check(away_e.hp == 30, "E：菱形1格外不受影响（hp=%d）" % away_e.hp)

	# ---------- 场景 F：followup_lowest——行动后追击周围 HP 最低敌方 1 点 ----------
	var board_f := _mk_board()
	var sword_f := _mk_attacker("player", "剑卫", Vector2i(3, 5), 4, 2)
	sword_f.class_id = "sword_warden"
	sword_f.talents = {"followup_strike": 1}  # 2026-12-02 职业 effects 退役：追击 = 天赋条目授予
	var hi_f := _mk_unit("enemy", "高血", Vector2i(4, 5), 30)
	var lo_f := _mk_unit("enemy", "低血", Vector2i(3, 4), 6)
	var out_f := _mk_unit("enemy", "圈外", Vector2i(8, 8), 3)
	var res_f := AbilityResolver.new()
	root.add_child(res_f)
	res_f.board = board_f
	res_f.units = [sword_f, hi_f, lo_f, out_f]
	res_f.vfx = _mk_vfx(board_f)
	res_f.talent_defs = {"followup_strike": {"id": "followup_strike", "name": "追击",
		"params": {"fixed": 1.0, "radius": 1.0},
		"gameplay": {"effects": [{"func": "followup_lowest", "fixed": 1.0, "radius": 1.0}]}}}
	await res_f.on_skill_landed(sword_f, hi_f)
	_check(lo_f.hp == 5, "F：追击圈内 HP 最低敌方（6→%d），非主目标" % lo_f.hp)
	_check(hi_f.hp == 30 and out_f.hp == 3, "F：主目标与圈外敌方不受影响")

	print("")
	if failures == 0:
		print("框架技能行为测试：全绿，%d 项通过" % checks)
	else:
		print("框架技能行为测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
