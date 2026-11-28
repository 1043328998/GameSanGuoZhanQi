extends SceneTree
## 敌人回合行为回归测试（架构重构期间捕获的遗留 bug 固化）：
## ① 泰坦（3×3，move=2）必须向玩家移动——旧 AI 落点评估把锚点格当 1×1 算距离，
##    大单位身体延伸格的优势被丢弃，导致"永远找不到更近落点"而整局冻结（2026-10-15 修复）
## ② 敌人回合必须有实际攻击发生（玩家目标掉血）——验证结算链在 AI 侧正常
##    （①② 2026-11-05 起为自包含合成场景：清空棋盘障碍 + 合成泰坦/目标，不依赖关卡阵容；
##     level_01~04 已下线，Map1001 无 3×3 单位）
## ③ 障碍迷宫追击（2026-11-01 Map1001 实报）：直线被墙堵死、唯一通路大绕的地形里，
##    旧兜底逻辑用曼哈顿贪心挑"本回合更近"的落点，会判"所有可达格都更远"而原地冻结、
##    永不接敌；修复后改以目标为多源的纯地形 BFS 步数场（bfs_distance_field）选落点，
##    沿真最短路持续逼近——本用例钉死该陷阱地形，断言敌人最终绕路造成伤害
##
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_ai_turn.gd

var m
var checks := 0
var failures := 0
const CS := 64

func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk(team: String, name: String, anchor: Vector2i, sz: int) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = team
	u.unit_name = name
	u.size = sz
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


func _run() -> void:
	# 关卡钉死 Battle0001（Map1001/level02 已下线 2026-11-28）：战役选关依赖本机通关进度
	#（cleared_levels 全通关回第一关），不钉住则环境一换选中别的关（台账 #29）
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	# ---- ①② 自包含合成场景：清空棋盘障碍，造 3×3 泰坦 vs 远处玩家目标 ----
	# （坐标按 Battle0001 的 16×10 棋盘重定基 2026-11-28，原 25,x 系 Map1001 36×22 坐标）
	# 泰坦 (11,2)（footprint x11-13/y2-4，move=2）→ 玩家 (11,7)：移动 2 步贴身（anchor (11,4)，
	# footprint 至 y6）后射程 1 内必有目标——一回合内必须既移动又造成伤害
	m.board.terrains.clear()
	m.board.heights.clear()
	m.board.overrides.clear()
	var titan := _mk("enemy", "泰坦", Vector2i(11, 2), 3)
	titan.move = 2
	titan.range = 1
	titan.atk = 10
	var prey12 := _mk("player", "目标", Vector2i(11, 7), 1)
	prey12.hp = 30
	prey12.max_hp = 30
	for u: Unit in [titan, prey12]:
		m.add_child(u)
	var roster12: Array[Unit] = [titan, prey12]
	m.units = roster12
	m.abilities.units = roster12  # guard_for 等扫注入引用（同 ③ 口径）
	m.game_manager.objectives["must_survive"] = []  # 场景 roster 无「主角」，防误判终局
	await m._run_enemy_turn()
	_check(titan.anchor_cell() != Vector2i(11, 2), "3×3 泰坦必须向玩家移动（冻结 bug 回归）")
	_check(prey12.hp < 30, "敌人回合必须有攻击结算（目标 hp=%d/30）" % prey12.hp)
	# ---- ③ 障碍迷宫追击（Map1001 回归）：绕路地形不得原地冻结，必须沿真最短路逼近并造成伤害 ----
	# 陷阱地形（Map1001 实发区域平移 -4,-7；F=森林 #=障碍 .=平原）：追击者 (5,4) 与目标 (2,5)
	# 直线被墙堵死，唯一通路向东大绕——曼哈顿贪心下所有本回合可达格都比原地"更远"，旧逻辑永冻
	var trap: Array[String] = [
		"F##FFF...F",
		"..........",
		"..#......#",
		"#####.FF.#",
		".####.FF..",
		"....###...",
		"##...##...",
		"##.......F",
		".....##.FF",
		".....##.FF",
	]
	m.board.terrains.clear()
	m.board.heights.clear()
	m.board.overrides.clear()
	for y in trap.size():
		var row: String = trap[y]
		for x in row.length():
			var ch := row.substr(x, 1)
			if ch == "#":
				m.board.terrains[Vector2i(x, y)] = "obstacle"
			elif ch == "F":
				m.board.terrains[Vector2i(x, y)] = "forest"
	var hunter := _mk("enemy", "追击者", Vector2i(5, 4), 1)
	hunter.atk = 10
	var prey := _mk("player", "目标", Vector2i(2, 5), 1)
	prey.hp = 30
	prey.max_hp = 30
	for u: Unit in [hunter, prey]:
		m.add_child(u)
	var roster3: Array[Unit] = [hunter, prey]
	m.units = roster3
	m.abilities.units = roster3  # guard_for 等扫注入引用（同 test_guard_intercept 口径）
	# 场景 roster 不含任何 must_survive 名单单位——不清空则 hunter 首次出手后
	# _check_victory → judge 判「目标单位失踪」直接终局，后续场景（④）的 enemy_act 被
	# game_over 门控空转（2026-11-01 实报：④路人 hp=30 恒红）
	m.game_manager.objectives["must_survive"] = []
	var prey_hp0 := prey.hp
	var acts := 0
	while prey.hp == prey_hp0 and acts < 8 and is_instance_valid(prey) and is_instance_valid(hunter):
		await m.ai.enemy_act(hunter)
		acts += 1
	_check(prey.hp < prey_hp0, "迷宫地形：敌人沿绕路最短路逼近并造成伤害（%d 次行动后 hp=%d）" % [acts, prey.hp])
	# ---- ④ 到点机会攻击（Map1001 实报②）：主目标（残血猎物在迷宫深处）本回合够不着，
	# 敌人沿走廊移动后贴身了满血路人——②.5 只看移动前站位抓不到这种"路过"，
	# 旧逻辑移动后不打任何人；断言：一次行动内路人必须掉血（移动后射程内有目标就必须出手）
	m.board.terrains.clear()
	m.board.heights.clear()
	m.board.overrides.clear()
	for x in 12:
		m.board.terrains[Vector2i(x, 3)] = "obstacle"  # 一宽走廊：y=4 可行走，y3/y5 封墙
		m.board.terrains[Vector2i(x, 5)] = "obstacle"
	var walker := _mk("enemy", "路过者", Vector2i(5, 4), 1)
	walker.atk = 10
	var bystander := _mk("player", "路人", Vector2i(2, 4), 1)
	bystander.hp = 30
	bystander.max_hp = 30
	for u: Unit in [walker, bystander]:
		m.add_child(u)
	var roster4: Array[Unit] = [walker, bystander, hunter, prey]
	m.units = roster4
	m.abilities.units = roster4
	m.game_manager.objectives["must_survive"] = []  # 同③：场景 roster 无「主角」，防误判终局门控
	await m.ai.enemy_act(walker)
	_check(bystander.hp < 30, "到点机会攻击：路过贴身的玩家单位必须被打（路人 hp=%d，路过者停在 %s）" \
		% [bystander.hp, m.board.world_to_grid(walker.position)])
	print("")
	if failures == 0:
		print("AI 回合测试：全绿，%d 项通过" % checks)
	else:
		print("AI 回合测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
