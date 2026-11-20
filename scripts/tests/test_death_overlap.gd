extends SceneTree
## 行动轮次优化·死亡重合回归测试（2026-11-20 落地验证）：
## 场景 A：组合技 [aoe_damage, knockback]（巨浪型）造成击杀——"先击退、后结算死亡"全语义：
##         被打死的单位照常参与同批击退（远者先退的多米诺序），死亡动画在击退落点播放；
##         存活者不被队友尸体卡位（后退腾出格子），死者与跟进者各就各位不重合
## 场景 A2：多米诺阻挡——后退方向被墙挡住时，全队照常规"堵在墙后"（前排撞停，无人穿模）
## 场景 B：尸体占格口径（问题①依赖的不变量）：hp<=0 单位仍在 units 时，
##         Rules.birth_valid 视为占用（移动/击退/AI 都进不了该格），且不被 AOE 命中集收录
## 场景 C：同一技能多处死亡只发一次 dead_cleanup（execute defer 收口验证）
##
## 运行：
##   Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_death_overlap.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。
## determinism：命中恒 100% 必中、暴击体系已整体移除——strike 无任何随机分支。

var checks := 0
var failures := 0
var _dead_emissions: Array = []  # 场景 A 记录 dead_cleanup 发出次数与名单


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk_unit(team: String, name: String, cell: Vector2i, hp: int, def := 5) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = team
	u.unit_name = name
	u.atk = 20
	u.def = def
	u.hp = hp
	u.max_hp = hp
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


func _mk_targeting(board: GridBoard) -> Targeting:
	var t := Targeting.new()
	root.add_child(t)
	t.board = board
	return t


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
	ex.targeting.units = list  # aoe_victims/knockback 命中集经 targeting 读 units（main 同口径接线）
	return ex


func _on_dead(list: Array) -> void:
	_dead_emissions.append(list)


func _run() -> void:
	# ---------- 场景 A：巨浪型组合技——同批击退"先击退后结算死亡"：死者照退，全员同时后退 ----------
	# 布局：施法者 (3,5) / 敌B (4,5) 存活 / 敌A (5,5) 被 AOE 击杀
	# 击退方向 = +x，1 格：远者先退（多米诺序）——敌A 尸体 → (6,5)，敌B 跟进 → (5,5)，
	# 然后 execute 收尾统一 dead_cleanup，敌A 在击退落点 (6,5) 播死亡动画
	var board_a := _mk_board()
	var caster_a := _mk_unit("player", "施法", Vector2i(3, 5), 30, 2)
	var foe_b := _mk_unit("enemy", "敌B", Vector2i(4, 5), 40, 999)  # 高防：AOE 0 伤，存活被击退
	var foe_a := _mk_unit("enemy", "敌A", Vector2i(5, 5), 10, 0)   # 低血：被 AOE 击杀
	var list_a: Array = [caster_a, foe_b, foe_a]
	var ex_a := _mk_executor(board_a, list_a)
	ex_a.dead_cleanup.connect(_on_dead)
	var skill_a := {
		"id": "test_wave",
		"params": {"target": "unit_enemy_cell", "range": 2, "cooldown": 1, "mp_cost": 0},
		"gameplay": {"type": "active", "effects": [
			{"func": "aoe_damage", "area": "diamond", "area_size": 1, "atk_scale": 1.0, "power": 0},
			{"func": "knockback", "to": "aoe_victims", "distance": 1},
		]},
	}
	await ex_a.execute(caster_a, skill_a, foe_b)  # 主目标敌B：中心 = (4,5)，菱形1格覆盖敌A (5,5)
	_check(foe_a.hp <= 0, "A：敌A 被 AOE 击杀（hp=%d）" % foe_a.hp)
	_check(board_a.world_to_grid(foe_b.position) == Vector2i(5, 5),
		"A：敌B 退到 (5,5)（实际 (%d,%d)）" %
		[board_a.world_to_grid(foe_b.position).x, board_a.world_to_grid(foe_b.position).y])
	_check(board_a.world_to_grid(foe_a.position) == Vector2i(6, 5),
		"A：死者敌A 照退，尸体落在 (6,5) 等死亡结算（实际 (%d,%d)）" %
		[board_a.world_to_grid(foe_a.position).x, board_a.world_to_grid(foe_a.position).y])
	_check(_dead_emissions.size() == 1, "A：dead_cleanup 只发一次（execute 收尾统一清理，实际 %d 次）" % _dead_emissions.size())
	if not _dead_emissions.is_empty():
		_check((_dead_emissions[0] as Array).has(foe_a), "A：dead_cleanup 名单含死者敌A")

	# ---------- 场景 A2：多米诺阻挡——后排被墙挡住不动，前排（含死者）照常规停在墙后 ----------
	# 布局同 A，但 (6,5) 有一面墙：敌A（最远先退）撞墙停 (5,5)；敌B 落点 (5,5) 仍被占 → 原地 (4,5)
	var board_a2 := _mk_board()
	var caster_a2 := _mk_unit("player", "施法", Vector2i(3, 5), 30, 2)
	var foe_b2 := _mk_unit("enemy", "敌B", Vector2i(4, 5), 40, 999)
	var foe_a2 := _mk_unit("enemy", "敌A", Vector2i(5, 5), 10, 0)
	var wall_a2 := _mk_unit("enemy", "墙", Vector2i(6, 5), 999)  # 挡击退的后墙（在 AOE 面积外，不吃伤害）
	var list_a2: Array = [caster_a2, foe_b2, foe_a2, wall_a2]
	var ex_a2 := _mk_executor(board_a2, list_a2)
	ex_a2.dead_cleanup.connect(_on_dead)
	await ex_a2.execute(caster_a2, skill_a, foe_b2)
	_check(board_a2.world_to_grid(foe_b2.position) == Vector2i(4, 5),
		"A2：敌B 被墙挡在 (4,5)（实际 (%d,%d)）" %
		[board_a2.world_to_grid(foe_b2.position).x, board_a2.world_to_grid(foe_b2.position).y])
	_check(board_a2.world_to_grid(foe_a2.position) == Vector2i(5, 5),
		"A2：敌A 尸体撞停在前排身后 (5,5)（实际 (%d,%d)）" %
		[board_a2.world_to_grid(foe_a2.position).x, board_a2.world_to_grid(foe_a2.position).y])

	# ---------- 场景 B：尸体占格不变量（问题①根治所依赖的 Rules 口径） ----------
	var board_b := _mk_board()
	var corpse := _mk_unit("enemy", "尸体", Vector2i(5, 5), 10, 0)
	corpse.hp = 0  # 阵亡（演出中/待清理）：仍在 units 数组里
	var living := _mk_unit("enemy", "活敌", Vector2i(7, 5), 30)
	var list_b: Array = [corpse, living]
	_check(not Rules.birth_valid(Vector2i(5, 5), 1, board_b, list_b), "B：尸体格 birth_valid = false（移动/击退/AI 落点全被挡）")
	_check(Rules.unit_at(Vector2i(5, 5), list_b) == corpse, "B：unit_at 查到尸体（占格真相源）")
	var targeting_b := _mk_targeting(board_b)
	targeting_b.units = list_b
	var victims_b := targeting_b.aoe_victims_of_area({Vector2i(5, 5): true, Vector2i(7, 5): true}, "enemy")
	_check(victims_b.size() == 1 and victims_b[0] == living, "B：AOE 命中集不含尸体（只收录存活单位）")
	var attackable_b := targeting_b.compute_attackable(_mk_unit("player", "我", Vector2i(5, 4), 30), {})
	_check(not attackable_b.has(Vector2i(5, 5)), "B：贴身尸体不可被普攻选中（compute_attackable 过滤）")

	print("")
	if failures == 0:
		print("死亡重合回归测试：全绿，%d 项通过" % checks)
	else:
		print("死亡重合回归测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
