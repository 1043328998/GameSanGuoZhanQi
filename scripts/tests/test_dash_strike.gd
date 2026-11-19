extends SceneTree
## 突破（dash_strike）落点 + 预览管线回归测试（2026-11-19 修复验证）：
## 场景 A：路径第 1 格有敌人、其后全空格 → 期望穿越到 reach 最远空格（7,5），不被阻挡
## 场景 B：路径第 3 格有敌人 → 期望停到 reach 最远空格（7,5），穿越中间敌人
## 场景 C：路径 5 格全被敌人占满 → 期望原地不动
## 场景 D：预览管线——area_cells_of(dash_strike) = 面向直线 5 格；preview_aoe_damage 识别 dash_strike
## 场景 E：Rules.unit_at 兼容无类型数组（2026-11-19 Rules 放宽验证）
##
## 运行：
##   Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_dash_strike.gd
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


func _mk_unit(team: String, cell: Vector2i) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = team
	u.atk = 20
	u.def = 5
	u.hp = 30
	u.max_hp = 30
	u.move = 3

	u.position = Vector2(cell.x * 64 + 32, cell.y * 64 + 32)
	return u


func _mk_executor(board: GridBoard, list: Array) -> SkillExecutor:
	var ex := SkillExecutor.new()
	root.add_child(ex)
	ex.board = board
	ex.units = list
	var resolver := CombatResolver.new()
	root.add_child(resolver)
	resolver.board = board
	# vfx 注入 resolver（strike 飘字/闪光出口）：2026-11-20 修复——此前本测试因 technique 解析错误
	# 整体未编译，落点断言从未真正执行；解析修掉后暴露出 vfx/tree 未接线的存量问题
	var vfx := BattleVFX.new()
	root.add_child(vfx)
	vfx.board = board
	resolver.vfx = vfx
	ex.resolver = resolver
	ex.vfx = vfx
	return ex


func _dash(ex: SkillExecutor, caster: Unit, reach: int) -> void:
	var ctx := SkillExecutor.SkillContext.new()
	ctx.caster = caster
	ctx.main_target = Vector2i.ZERO
	ctx.foe_team = "enemy"
	ctx.skill_def = {}
	await ex._fx_dash_strike(ctx, {"func": "dash_strike", "reach": reach, "atk_scale": 1.0, "power": 0})


func _run() -> void:
	# 场景 A：敌人在 (3,5)，caster 在 (2,5) 面向右，reach=5
	var board_a := GridBoard.new()
	board_a.load_data_only(12, 10, {})
	var caster_a := _mk_unit("player", Vector2i(2, 5))
	caster_a.facing = Unit.Facing.RIGHT
	var enemy_a := _mk_unit("enemy", Vector2i(3, 5))
	enemy_a.hp = 999
	enemy_a.max_hp = 999
	var ex_a := _mk_executor(board_a, [caster_a, enemy_a])
	await _dash(ex_a, caster_a, 5)
	var land_a := board_a.world_to_grid(caster_a.position)
	print("场景 A 落点 = " + str(land_a) + "（期望 (7,5)）")
	_check(land_a == Vector2i(7, 5), "A：第1格有敌人 → 穿越到最远空格 (7,5)")
	_check(enemy_a.hp < 999, "A：路径敌人受到穿越伤害 hp=%d" % enemy_a.hp)

	# 场景 B：敌人在 (5,5)（路径第 3 格），其后 (6,5)(7,5) 空格
	var board_b := GridBoard.new()
	board_b.load_data_only(12, 10, {})
	var caster_b := _mk_unit("player", Vector2i(2, 5))
	caster_b.facing = Unit.Facing.RIGHT
	var enemy_b := _mk_unit("enemy", Vector2i(5, 5))
	enemy_b.hp = 999
	enemy_b.max_hp = 999
	var ex_b := _mk_executor(board_b, [caster_b, enemy_b])
	await _dash(ex_b, caster_b, 5)
	var land_b := board_b.world_to_grid(caster_b.position)
	print("场景 B 落点 = " + str(land_b) + "（期望 (7,5)）")
	_check(land_b == Vector2i(7, 5), "B：中间格有敌人 → 穿越到最远空格 (7,5)")
	_check(enemy_b.hp < 999, "B：路径敌人受到穿越伤害 hp=%d" % enemy_b.hp)

	# 场景 C：路径 5 格全被敌人占满 → 原地不动
	var board_c := GridBoard.new()
	board_c.load_data_only(12, 10, {})
	var caster_c := _mk_unit("player", Vector2i(2, 5))
	caster_c.facing = Unit.Facing.RIGHT
	var list_c: Array[Unit] = [caster_c]
	for i in range(5):
		var b := _mk_unit("enemy", Vector2i(3 + i, 5))
		b.hp = 999
		b.max_hp = 999
		list_c.append(b)
	var ex_c := _mk_executor(board_c, list_c)
	await _dash(ex_c, caster_c, 5)
	var land_c := board_c.world_to_grid(caster_c.position)
	print("场景 C 落点 = " + str(land_c) + "（期望 (2,5) 原地）")
	_check(land_c == Vector2i(2, 5), "C：路径全占满 → 原地不动")

	# 场景 D：预览管线——面积出口 + 伤害预览取数
	var board_d := GridBoard.new()
	board_d.load_data_only(12, 10, {})
	var t := Targeting.new()
	t.board = board_d
	var caster_d := _mk_unit("player", Vector2i(2, 5))
	caster_d.facing = Unit.Facing.RIGHT
	var def_d := {"gameplay": {"effects": [{"func": "dash_strike", "reach": 5, "atk_scale": 1.0, "power": -1}]}}
	var area_d := t.area_cells_of(def_d, Vector2i(2, 5), caster_d, Vector2i(1, 0))
	_check(area_d.size() == 5 and area_d.has(Vector2i(7, 5)) and not area_d.has(Vector2i(2, 5)),
		"D：突破面积 = 面向直线 5 格（不含自身）")
	var ex_d := _mk_executor(board_d, [caster_d])
	var foe_d := _mk_unit("enemy", Vector2i(4, 5))
	var dmgs := ex_d.preview_aoe_damage(caster_d, [foe_d], def_d)
	_check(dmgs.size() == 1 and dmgs[0] == 14, "D：preview_aoe_damage 识别 dash_strike（20−5−1=14，实得 %s）" % str(dmgs))

	# 场景 E：Rules.unit_at 兼容无类型数组（字面量，未经 Array[Unit] 转换）
	var plain: Array = [caster_d, foe_d]
	var hit := Rules.unit_at(Vector2i(4, 5), plain)
	_check(hit == foe_d, "E：Rules.unit_at 接受无类型数组（运行时不再中断调用方）")

	print("")
	if failures == 0:
		print("突破落点+预览测试：全绿，%d 项通过" % checks)
	else:
		print("突破落点+预览测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
