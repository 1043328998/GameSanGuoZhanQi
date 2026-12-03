extends SceneTree
## 威胁计算黄金测试（2026-11-01 敌情可视化）： threat_map.gd 是"点看敌人范围 / 危险区"的计算层，
## 口径必须与 AI 决策同源（eff_range = 普攻 ∪ 可用主动单体伤害技；移动 = bfs_landing_map）。
## 本套件把口径固化为断言：有效射程三态（无技/可用/冷却或缺蓝）、for_unit 三层集合、union_all 并集与来源。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_threat.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var m  # Main 实例（刻意不声明类型，私有函数走动态调用，编译器不查）
var checks := 0
var failures := 0
const CS := 64  # 启动关（Battle0001）的 cell_size


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# 钉死启动关卡：本套件断言全部基于 Battle0001 的 16×10 棋盘（CS=64、x=13 列 y0-9 全程无障碍开阔带）。
	#（2026-11-28 自 Map1001 36×22 重定基，原开阔列为 (25,11)-(25,14)）
	# GM 默认启动关卡（gm_debug.json）与战役进度会劫持 main.tscn 的自动选关，不钉住则环境一换全盘皆错
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	var packed: PackedScene = load("res://scenes/main.tscn")
	if packed == null:
		print("FATAL: scenes/main.tscn 加载失败")
		quit(1)
		return
	m = packed.instantiate()
	root.add_child(m)
	await process_frame
	await process_frame  # 等 _ready 的世界构建稳定

	_test_eff_range()     # 有效射程三态：无技/可用/冷却或缺蓝
	_test_for_unit()      # for_unit 三层：landing（含起点）/ attack（落点×射程并集）/ targets
	_test_union_all()     # 危险区并集：双敌人叠加 + 来源登记
	_test_view_smoke()    # 交互冒烟：查看敌人铺层/退出、危险区开关、回合切换重铺语义（真实 board 高亮层断言）
	_test_move_debuff()   # 移动力降低（迟滞类 buff）必须反映到 for_unit 移动层（2026-11-29 实报修复：threat_map 裸读 u.move）

	print("")
	if failures == 0:
		print("威胁测试：全绿，%d 项通过" % checks)
	else:
		print("威胁测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


# ---------------------------------------------------------------- 断言设施

func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


## 合成测试单位：position = 锚点格中心（与 _build_world 语义一致），不加入场景树
func _mk_unit(team: String, anchor: Vector2i, sz: int) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = team
	u.size = sz
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


## 临时替换 main.units 为合成阵容，返回原数组（用后必须 _restore_units 还原）
## 同步替换 targeting.units 与 threat_map.units（同一 Array 引用被整体替换，模块引用必须跟着换）
func _swap_units(roster: Array[Unit]) -> Array[Unit]:
	var orig: Array[Unit] = m.units
	m.units = roster
	m.targeting.units = roster
	m.threat_map.units = roster
	return orig


func _restore_units(orig: Array[Unit]) -> void:
	m.units = orig
	m.targeting.units = orig
	m.threat_map.units = orig


# ---------------------------------------------------------------- 用例

## 有效射程：charged_shot（range=2, mp=2）——可用时 eff=2；冷却中 / MP 不足回退普攻 1
func _test_eff_range() -> void:
	print("[eff_range] 普攻 ∪ 可用主动单体技")
	var u := _mk_unit(TEAM_ENEMY_C, Vector2i(6, 3), 1)
	u.range = 1
	_check(m.threat_map.eff_range_of(u) == 1, "无技能：eff = 普攻 1")
	u.skills = ["charged_shot"]
	u.mp = 10
	_check(m.threat_map.eff_range_of(u) == 2, "charged_shot 可用：eff = max(1, 2) = 2")
	u.cooldowns = {"charged_shot": 2}
	_check(m.threat_map.eff_range_of(u) == 1, "冷却中：eff 回退普攻 1")
	u.cooldowns = {}
	u.mp = 0
	_check(m.threat_map.eff_range_of(u) == 1, "MP 不足：eff 回退普攻 1")


## for_unit：1×1 敌人 move=2 / range=1，站在开阔平原 (13,3)；玩家远在 (13,6)
## 关卡地形：障碍 (3,0) 远离本用例格（Battle0001 的 x=13 开阔列，无需避让地形）
func _test_for_unit() -> void:
	print("[for_unit] 移动 / 攻击射程 / 可攻击目标三层集合")
	var enemy := _mk_unit(TEAM_ENEMY_C, Vector2i(13, 3), 1)
	enemy.move = 2
	enemy.range = 1
	var player := _mk_unit(TEAM_PLAYER_C, Vector2i(13, 6), 1)
	var orig: Array[Unit] = _swap_units([enemy, player])
	var t: Dictionary = m.threat_map.for_unit(enemy)
	var landing: Dictionary = t["landing"]
	var attack: Dictionary = t["attack"]
	var targets: Dictionary = t["targets"]
	_check(int(landing.get(Vector2i(13, 3), -1)) == 0, "landing 含起点 = 0 步")
	_check(int(landing.get(Vector2i(13, 5), -1)) == 2, "landing 含正前方 2 步格 (13,5)")
	_check(not landing.has(Vector2i(13, 0)), "landing 不含 3 步外格 (13,0)（move=2）")
	_check(not landing.has(Vector2i(3, 0)), "障碍格 (3,0) 不在 landing")
	_check(attack.has(Vector2i(10, 3)), "attack 含「移动2+射程1」最远格 (10,3)")
	_check(not attack.has(Vector2i(9, 3)), "attack 不含射程界外格 (9,3)")
	_check(targets.has(Vector2i(13, 6)) and targets[Vector2i(13, 6)] == player,
		"targets：落点 (13,5) 够得着 (13,6)，登记玩家 footprint 格")
	_restore_units(orig)


## union_all：双敌人（move=2/range=1）分居 (13,3) 与 (11,6)，玩家 (13,6)；
## 并集 ⊇ 各单单位 attack；来源表登记每个危险格的威胁者
func _test_union_all() -> void:
	print("[union_all] 危险区并集与来源映射")
	var e1 := _mk_unit(TEAM_ENEMY_C, Vector2i(13, 3), 1)
	e1.move = 2
	e1.range = 1
	var e2 := _mk_unit(TEAM_ENEMY_C, Vector2i(11, 6), 1)
	e2.move = 2
	e2.range = 1
	var player := _mk_unit(TEAM_PLAYER_C, Vector2i(13, 6), 1)
	var orig: Array[Unit] = _swap_units([e1, e2, player])
	var u: Dictionary = m.threat_map.union_all(TEAM_ENEMY_C)
	var cells: Array = u["cells"]
	var sources: Dictionary = u["sources"]
	var t1: Dictionary = m.threat_map.for_unit(e1)
	_check(_covers(cells, (t1["attack"] as Dictionary).keys()), "并集 ⊇ 敌人1 attack")
	var t2: Dictionary = m.threat_map.for_unit(e2)
	_check(_covers(cells, (t2["attack"] as Dictionary).keys()), "并集 ⊇ 敌人2 attack")
	_check(sources.has(Vector2i(13, 6)) and (sources[Vector2i(13, 6)] as Array).has(e1),
		"来源表：玩家格 (13,6) 由敌人1威胁")
	_check(_covers(cells, (t1["landing"] as Dictionary).keys()), "并集 ⊇ 敌人1 landing 锚点")
	_restore_units(orig)


## 交互冒烟：用真实棋盘高亮层验证"查看敌人三层 / 危险区开关 / 回合切换重铺语义"的绘制与清除。
## 走 main 私有出口（动态调用），覆盖 _enter/_exit_enemy_view、_on_threat_zone_toggled、_on_turn_changed
func _test_view_smoke() -> void:
	print("[view_smoke] 查看敌人铺层/退出 · 危险区开关 · 回合切换重铺语义")
	var enemy := _mk_unit(TEAM_ENEMY_C, Vector2i(13, 3), 1)
	enemy.move = 2
	enemy.range = 1
	var player := _mk_unit(TEAM_PLAYER_C, Vector2i(13, 6), 1)
	var orig: Array[Unit] = _swap_units([enemy, player])
	# 查看敌人：移动格与可攻击目标格都上高亮层
	m._enter_enemy_view(enemy)
	var painted: Array = m.board.highlight_layer.get_used_cells()
	_check(painted.has(Vector2i(13, 4)), "查看态：高亮层含敌人移动格 (13,4)")
	_check(painted.has(Vector2i(13, 6)), "查看态：高亮层含其可攻击目标格 (13,6)")
	m._exit_enemy_view()
	painted = m.board.highlight_layer.get_used_cells()
	_check(not painted.has(Vector2i(13, 4)), "退出查看：查看层高亮清除")
	# 区间守卫叠加层（2026-12-01 改版）：守卫区间走独立 guard_layer（琥珀内缩细框），
	# 压蓝/红高亮之上复合显示——不再与蓝红同层互遮
	# （move=0/range=1 钉死：蓝/红两层只盖自身及邻格，区间角格 (3,3) 保持琥珀可断言）
	var guard_u := _mk_unit(TEAM_ENEMY_C, Vector2i(4, 4), 1)
	guard_u.move = 0
	guard_u.range = 1
	guard_u.ai_type = "guard"
	guard_u.ai_area_a = Vector2i(3, 3)
	guard_u.ai_area_b = Vector2i(5, 5)
	var orig2: Array[Unit] = _swap_units([guard_u])
	m._enter_enemy_view(guard_u)
	_check(m.board.guard_layer.get_cell_atlas_coords(Vector2i(3, 3)) == GridBoard.HL_GUARD_FRAME,
		"守卫查看态：区间角格在叠加层用 HL_GUARD_FRAME 细框图块（(3,3) atlas=%s）" % m.board.guard_layer.get_cell_atlas_coords(Vector2i(3, 3)))
	_check(m.board.guard_layer.get_cell_atlas_coords(Vector2i(6, 6)) == Vector2i(-1, -1),
		"守卫查看态：区间外格不上琥珀（(6,6) 在 (3,3)~(5,5) 之外）")
	_check(m.board.highlight_layer.get_cell_atlas_coords(Vector2i(3, 3)) != GridBoard.HL_GUARD_FRAME,
		"守卫查看态：琥珀细框不占高亮层（复合显示分层）")
	m._exit_enemy_view()
	_check(m.board.guard_layer.get_used_cells().is_empty(),
		"守卫查看态：退出查看叠加层清空（无滞留金框）")
	_restore_units(orig2)
	# 危险区开关：铺暗紫威胁格并记录开关态
	m._on_threat_zone_toggled(true)
	painted = m.board.highlight_layer.get_used_cells()
	_check(m.threat_zone_on and painted.has(Vector2i(13, 6)), "危险区开：威胁格铺上且开关态记录")
	_check(m.board.highlight_layer.get_cell_atlas_coords(Vector2i(13, 6)) == GridBoard.HL_THREAT,
		"危险区格使用 HL_THREAT 图块")
	m._on_threat_zone_toggled(false)
	_check(m.board.highlight_layer.get_used_cells().is_empty(), "危险区关：高亮层清空")
	# 回合切换：不自动铺/清（开关关时敌我回合切换高亮层保持空）；开关开着时回合切换重算重铺
	m.game_manager.start_enemy_turn()
	_check(m.board.highlight_layer.get_used_cells().is_empty(), "敌人回合（开关关）：不自动铺危险区")
	m.game_manager.start_player_turn()
	_check(m.board.highlight_layer.get_used_cells().is_empty(), "玩家回合（开关关）：高亮层仍为空")
	m.threat_zone_on = true  # 直置开关态，走 _on_turn_changed 验证开着时的重算重铺
	m._on_turn_changed(GameManager.Turn.ENEMY)
	_check(m.board.highlight_layer.get_used_cells().has(Vector2i(13, 6)), "开关开着：回合切换重算重铺危险区")
	m.threat_zone_on = false  # 兜底复位（断言失败中断时也不留脏开关态）
	_restore_units(orig)


## 移动力降低状态（迟滞：move −1）必须反映到点看/危险区的移动层：
## 基础 move=2 的敌人挂迟滞后 eff_move=1，landing 只到 1 步格；脱buff后恢复 2 步。
## 2026-11-29 实报修复：threat_map.for_unit 原裸读 u.move，点看敌人显示的移动距离吃不到减益
func _test_move_debuff() -> void:
	print("[move_debuff] 迟滞减益反映到 for_unit 移动层")
	var enemy := _mk_unit(TEAM_ENEMY_C, Vector2i(13, 3), 1)
	enemy.move = 2
	enemy.range = 1
	var player := _mk_unit(TEAM_PLAYER_C, Vector2i(13, 6), 1)
	var orig: Array[Unit] = _swap_units([enemy, player])
	var t0: Dictionary = m.threat_map.for_unit(enemy)
	_check((t0["landing"] as Dictionary).has(Vector2i(13, 5)), "无减益：landing 含 2 步格 (13,5)")
	enemy.add_buff(m.buff_defs["slow"], "测试")
	_check(enemy.eff_move() == 1, "迟滞：eff_move 2→1")
	var t1: Dictionary = m.threat_map.for_unit(enemy)
	var landing1: Dictionary = t1["landing"]
	_check(landing1.has(Vector2i(13, 4)), "迟滞：landing 含 1 步格 (13,4)")
	_check(not landing1.has(Vector2i(13, 5)), "迟滞：landing 不含 2 步格 (13,5)（点看移动距离正确收缩）")
	enemy.remove_buff("slow")
	var t2: Dictionary = m.threat_map.for_unit(enemy)
	_check((t2["landing"] as Dictionary).has(Vector2i(13, 5)), "移除迟滞：landing 恢复含 (13,5)")
	_restore_units(orig)


## cells（Array）覆盖 probe（Array）全部元素
func _covers(cells: Array, probe: Array) -> bool:
	for c in probe:
		if not cells.has(c):
			return false
	return true


const TEAM_PLAYER_C := "player"
const TEAM_ENEMY_C := "enemy"
