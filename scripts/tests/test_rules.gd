extends SceneTree
## 规则函数黄金测试（架构重构方案 · 阶段 1）
## 把开发维护手册问题台账 #17–#21 的高危案例固化为断言，main.gd 拆分期间每步必跑。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_rules.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var m  # Main 实例（刻意不声明类型，私有函数走动态调用，编译器不查）
var checks := 0
var failures := 0
const CS := 64  # level_01 的 cell_size


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	if packed == null:
		print("FATAL: scenes/main.tscn 加载失败")
		quit(1)
		return
	m = packed.instantiate()
	root.add_child(m)
	await process_frame
	await process_frame  # 等 _ready 的世界构建稳定

	_test_rect_gap()            # 距离族基础（台账 #17 公式本源）
	_test_unit_distance()       # 单位距离（#17/#21 口径）
	_test_cell_unit_distance()  # 格到单位距离
	_test_anchor_unit_distance()  # AI 落点评估口径（泰坦冻结回归）
	_test_aoe_area_cells()      # AOE 面积统一出口（#20）
	_test_aoe_victims()         # 命中判定与去重（#18/#20）
	_test_aoe_unit_targets()    # unit 中心型逐格可点（#19）
	_test_aoe_center_cell()
	_test_aoe_cross_cells()
	_test_attackable()          # 大体型施法者攻击登记（#21）
	_test_range_patterns()      # 射程形状：cross 大十字 / hollow_diamond 镂空 / ring 一圈
	_test_blocked_sets()        # path_blocked / land_blocked 双集语义（#2 友军可穿不可落）

	print("")
	if failures == 0:
		print("规则测试：全绿，%d 项通过" % checks)
	else:
		print("规则测试：%d 项失败 / 共 %d 项" % [failures, checks])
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
## 同步替换 targeting.units（同一 Array 引用被整体替换，模块引用必须跟着换）
func _swap_units(roster: Array[Unit]) -> Array[Unit]:
	var orig: Array[Unit] = m.units
	m.units = roster
	m.targeting.units = roster
	return orig


func _restore_units(orig: Array[Unit]) -> void:
	m.units = orig
	m.targeting.units = orig


# ---------------------------------------------------------------- 距离族

func _test_rect_gap() -> void:
	print("[rect_gap] 两轴对齐矩形间隙")
	_check(Rules.rect_gap(0, 0, 1, 0, 1, 1) == 1, "1×1 上下相邻 = 1")
	_check(Rules.rect_gap(0, 0, 1, 0, 2, 1) == 2, "1×1 隔一格 = 2")
	_check(Rules.rect_gap(0, 0, 1, 1, 1, 1) == 2, "1×1 斜角 = 2")
	_check(Rules.rect_gap(0, 0, 1, 0, 0, 1) == 0, "1×1 同格 = 0")
	_check(Rules.rect_gap(0, 0, 2, 2, 0, 1) == 1, "2×2 右侧贴邻 1×1 = 1（#17）")
	_check(Rules.rect_gap(0, 0, 2, 2, 0, 2) == 1, "2×2 贴邻 2×2 = 1")
	_check(Rules.rect_gap(0, 0, 2, 3, 0, 2) == 2, "2×2 与 2×2 隔一格 = 2")
	_check(Rules.rect_gap(0, 0, 3, 0, 3, 1) == 1, "3×3 下方贴邻 1×1 = 1")
	_check(Rules.rect_gap(0, 0, 3, 3, 3, 3) == 2, "3×3 斜角 3×3 = 2")
	_check(Rules.rect_gap(5, 5, 1, 5, 5, 1) == 0, "同格重复矩形 = 0（防御性）")


func _test_unit_distance() -> void:
	print("[unit_distance] footprint 矩形间隙")
	var a1 := _mk_unit("player", Vector2i(4, 4), 1)
	var b1 := _mk_unit("enemy", Vector2i(4, 5), 1)
	var big := _mk_unit("enemy", Vector2i(5, 4), 2)  # footprint x∈{5,6}，左缘贴 a1
	var gap2 := _mk_unit("enemy", Vector2i(6, 4), 2)  # footprint x∈{6,7}，与 a1 隔一格
	var huge := _mk_unit("enemy", Vector2i(0, 0), 3)
	_check(Rules.unit_distance(a1, b1) == 1, "1×1 贴身相邻 = 1")
	_check(Rules.unit_distance(a1, big) == 1, "1×1 与右侧贴身 2×2 = 1（边缘口径，#17）")
	_check(Rules.unit_distance(a1, gap2) == 2, "1×1 与右侧隔一格 2×2 = 2")
	_check(Rules.unit_distance(big, huge) == Rules.rect_gap(5, 4, 2, 0, 0, 3), "2×2 与 3×3 与 rect_gap 同公式一致")


func _test_cell_unit_distance() -> void:
	print("[cell_unit_distance] 格当 1×1 矩形")
	var big := _mk_unit("enemy", Vector2i(4, 4), 2)
	_check(Rules.cell_unit_distance(Vector2i(3, 4), big) == 1, "格紧贴 2×2 左缘 = 1")
	_check(Rules.cell_unit_distance(Vector2i(4, 4), big) == 0, "格落在 2×2 footprint 内 = 0")
	_check(Rules.cell_unit_distance(Vector2i(6, 5), big) == 1, "格贴 2×2 右缘 = 1")


# ---------------------------------------------------------------- AOE 族

func _test_anchor_unit_distance() -> void:
	print("[anchor_unit_distance] AI 落点评估口径（泰坦冻结回归）")
	var mage := _mk_unit("player", Vector2i(3, 6), 1)
	# 3×3 身体在候选锚点 (6,0)：footprint y0~2，到 (3,6) 边缘距离 dx=3 + dy=4 = 7
	_check(Rules.anchor_unit_distance(Vector2i(6, 0), 3, mage) == 7, "3×3@(6,0) → 1×1@(3,6) = 7（footprint 边缘）")
	# 同格用 1×1 口径（旧 bug）算出来是 9：锚点格被当点，身体延伸的 2 格优势被丢弃
	_check(Rules.cell_unit_distance(Vector2i(6, 0), mage) == 9, "对照：同格 1×1 口径 = 9（旧 bug 高估距离）")
	_check(Rules.anchor_unit_distance(Vector2i(8, 0), 3, mage) == 9, "3×3 原地(8,0) → 法师 = 9（修复前永远找不到更近格）")
	# 1×1 时两口径必须完全等价（无回归承诺）
	var foe := _mk_unit("enemy", Vector2i(5, 5), 2)
	_check(Rules.anchor_unit_distance(Vector2i(2, 2), 1, foe) == Rules.cell_unit_distance(Vector2i(2, 2), foe),
		"1×1 时 anchor 口径 ≡ cell 口径（等价性）")


func _test_aoe_area_cells() -> void:
	print("[aoe_area_cells] 面积统一出口（#20）")
	var small := _mk_unit("player", Vector2i(5, 5), 1)
	var area_single: Dictionary = m.targeting.aoe_area_cells(small, {"center": "self"}, Vector2i(-1, -1))
	_check(area_single.size() == 5, "1×1 自身十字 = 5 格")
	_check(area_single.has(Vector2i(5, 5)) and area_single.has(Vector2i(6, 5)) \
		and area_single.has(Vector2i(4, 5)) and area_single.has(Vector2i(5, 6)) and area_single.has(Vector2i(5, 4)),
		"1×1 自身十字 = 中心+四邻")

	var big := _mk_unit("player", Vector2i(4, 4), 2)
	var area_big: Dictionary = m.targeting.aoe_area_cells(big, {"center": "self"}, Vector2i(-1, -1))
	_check(area_big.size() == 12, "2×2 自身面积 = footprint4 + 边缘环8 = 12 格（#20）")
	_check(not area_big.has(Vector2i(3, 3)), "2×2 斜角格 (3,3) 不在面积内")
	_check(not area_big.has(Vector2i(6, 6)), "2×2 斜角格 (6,6) 不在面积内")
	_check(area_big.has(Vector2i(6, 4)) and area_big.has(Vector2i(4, 6)),
		"2×2 右侧/下方贴邻格在面积内（锚点单十字够不到的问题，#20）")

	var area_cell: Dictionary = m.targeting.aoe_area_cells(small, {"center": "cell"}, Vector2i(7, 7))
	_check(area_cell.size() == 5 and area_cell.has(Vector2i(7, 7)), "cell 模式 = 落点单格十字 5 格")


func _test_aoe_victims() -> void:
	print("[aoe_victims] 命中判定与按单位去重")
	# 场景：2×2 施法者旋风斩(self)，右侧 2×2 敌人整只被面积覆盖 → 命中且只中一次（#18/#20）
	var caster := _mk_unit("player", Vector2i(4, 4), 2)
	var foe := _mk_unit("enemy", Vector2i(5, 5), 2)
	var orig := _swap_units([caster, foe])
	var victims: Array = m.targeting.aoe_victims(caster, {"center": "self"}, Vector2i(-1, -1), "enemy")
	_check(victims.size() == 1 and victims[0] == foe, "2×2 敌 footprint 多格同落只中一次（去重）")

	var far: Array = m.targeting.aoe_victims(caster, {"center": "self"}, Vector2i(-1, -1), "player")
	_check(not far.has(foe), "队伍过滤：查 player 组不命中敌方单位（施法者自身在面积内属正常）")
	_restore_units(orig)

	# 场景：1×1 施法者 cell 十字，敌人只在斜角 → 不中
	var c2 := _mk_unit("player", Vector2i(2, 2), 1)
	var f2 := _mk_unit("enemy", Vector2i(3, 3), 1)
	orig = _swap_units([c2, f2])
	var v2: Array = m.targeting.aoe_victims(c2, {"center": "cell"}, Vector2i(2, 2), "enemy")
	_check(v2.size() == 0, "斜角敌人不被 cell 十字命中")
	var f3 := _mk_unit("enemy", Vector2i(2, 3), 1)
	m.units.append(f3)
	var v3: Array = m.targeting.aoe_victims(c2, {"center": "cell"}, Vector2i(2, 2), "enemy")
	_check(v3.size() == 1 and v3.has(f3), "十字邻格敌人命中")
	_restore_units(orig)


func _test_aoe_unit_targets() -> void:
	print("[aoe_unit_targets_in_range] unit 中心型逐格判定（#19）")
	# 施法者 1×1@(0,5)，射程 1；敌人 2×2@(0,3)：仅 (0,4) 格在射程内可点，
	# (1,4) 边缘距离 2、(0,3) 距离 2 —— 射程外格不进 attackable
	var caster := _mk_unit("player", Vector2i(0, 5), 1)
	var foe := _mk_unit("enemy", Vector2i(0, 3), 2)
	var orig := _swap_units([caster, foe])
	var targets: Dictionary = m.targeting.aoe_unit_targets_in_range(caster, 1)
	_check(targets.has(Vector2i(0, 4)), "贴身格 (0,4) 可点")
	_check(not targets.has(Vector2i(1, 4)), "边缘距离 2 的 (1,4) 不可点（#19 逐格口径）")
	_check(not targets.has(Vector2i(0, 3)), "边缘距离 2 的 (0,3) 不可点")
	_check(not targets.has(Vector2i(1, 3)), "斜角远格 (1,3) 不可点")
	_restore_units(orig)


func _test_aoe_center_cell() -> void:
	print("[aoe_center_cell] 中心格解析")
	var caster := _mk_unit("player", Vector2i(5, 5), 2)
	_check(m.targeting.aoe_center_cell(caster, {"center": "self"}, null) == Vector2i(5, 5), "self = 施法者锚点格")
	_check(m.targeting.aoe_center_cell(caster, {"center": "cell"}, Vector2i(8, 8)) == Vector2i(8, 8), "cell = 落点格")
	_check(m.targeting.aoe_center_cell(caster, {"center": "unit"}, Vector2i(7, 7)) == Vector2i(7, 7), "unit + 点击格 = 点击格本身（逐格判定）")
	var foe := _mk_unit("enemy", Vector2i(9, 9), 2)
	_check(m.targeting.aoe_center_cell(caster, {"center": "unit"}, foe) == Vector2i(9, 9), "unit + 单位（AI 口径）= 目标锚点格")


func _test_aoe_cross_cells() -> void:
	print("[aoe_cross_cells] 十字范围")
	var mid: Array = m.targeting.aoe_cross_cells(Vector2i(5, 5))
	_check(mid.size() == 5, "中央十字 = 5 格")
	var corner: Array = m.targeting.aoe_cross_cells(Vector2i(0, 0))
	_check(corner.size() == 3, "角落十字越界裁剪 = 3 格")


# ---------------------------------------------------------------- 攻击登记

func _test_attackable() -> void:
	print("[compute_attackable] 大体型施法者攻击登记（#21）")
	# 2×2 施法者射程 1，贴身 2×2 敌人（边缘距离 1）→ 全部 footprint 格可点；
	# 旧实现把施法者锚点当 1×1 会算成距离 3 而漏登
	var caster := _mk_unit("player", Vector2i(4, 4), 2)
	caster.range = 1
	var foe := _mk_unit("enemy", Vector2i(6, 4), 2)
	var orig := _swap_units([caster, foe])
	var atk: Dictionary = m.targeting.compute_attackable(caster, {})
	_check(atk.has(Vector2i(6, 4)) and atk.has(Vector2i(7, 4)) and atk.has(Vector2i(6, 5)) and atk.has(Vector2i(7, 5)),
		"2×2 施法者射程内贴身 2×2 目标：整只 footprint 登记（#21）")
	_restore_units(orig)

	# 对照：1×1 施法者射程 1，与 2×2 目标隔一格（边缘距离 2）→ 打不到
	var c1 := _mk_unit("player", Vector2i(4, 4), 1)
	c1.range = 1
	var f2 := _mk_unit("enemy", Vector2i(6, 4), 2)
	orig = _swap_units([c1, f2])
	var atk2: Dictionary = m.targeting.compute_attackable(c1, {})
	_check(atk2.is_empty(), "1×1 射程 1 打不到边缘距离 2 的 2×2 目标")
	_restore_units(orig)


# ---------------------------------------------------------------- 射程形状

func _test_range_patterns() -> void:
	print("[range_pattern] 射程形状（十字 2 格 / 镂空菱形 2 格 / 周围一圈）")
	# 偏移集：形状语义本源
	var cross2: Array = Rules.range_shape_offsets("cross", 2)
	_check(cross2.size() == 9, "cross 2 = 中心 + 四臂×2 = 9 格（大十字）")
	_check(cross2.has(Vector2i(2, 0)) and cross2.has(Vector2i(0, -2)) and cross2.has(Vector2i(0, 0)),
		"cross 2 含臂端两格与中心")
	_check(not cross2.has(Vector2i(1, 1)) and not cross2.has(Vector2i(1, -1)),
		"cross 2 不含斜角格（旧菱形口径的误覆盖格）")
	var hollow2: Array = Rules.range_shape_offsets("hollow_diamond", 2)
	_check(hollow2.size() == 8, "hollow_diamond 2 = 曼哈顿外环 8 格")
	_check(not hollow2.has(Vector2i(1, 0)) and not hollow2.has(Vector2i(0, 0)) and not hollow2.has(Vector2i(0, -1)),
		"hollow_diamond 2 镂空相邻格与自身格（贴脸打不到）")
	_check(hollow2.has(Vector2i(1, 1)) and hollow2.has(Vector2i(2, 0)),
		"hollow_diamond 2 保留外环（斜角与臂端）")
	var ring1: Array = Rules.range_shape_offsets("ring", 1)
	_check(ring1.size() == 8, "ring 1 = 周围一圈 8 格（含斜角）")
	_check(Rules.norm_range_pattern("bogus") == "diamond" and Rules.norm_range_pattern("") == "diamond",
		"未知/空形状回退 diamond（脏数据防御）")

	# 判定口径：compute_attackable 走覆盖集（十字不再打出斜角）
	var shooter := _mk_unit("player", Vector2i(5, 5), 1)
	shooter.range = 2
	shooter.range_pattern = "cross"
	var arm := _mk_unit("enemy", Vector2i(7, 5), 1)    # 臂上，距离 2
	var diag := _mk_unit("enemy", Vector2i(6, 6), 1)   # 斜角，距离 2（菱形旧口径可达）
	var orig := _swap_units([shooter, arm, diag])
	var atk: Dictionary = m.targeting.compute_attackable(shooter, {})
	_check(atk.has(Vector2i(7, 5)), "cross 2：臂上敌人可打")
	_check(not atk.has(Vector2i(6, 6)), "cross 2：斜角敌人打不到（修复点）")
	_restore_units(orig)

	# 判定口径：镂空菱形相邻格必须镂空
	var bow := _mk_unit("player", Vector2i(5, 5), 1)
	bow.range = 2
	bow.range_pattern = "hollow_diamond"
	var near := _mk_unit("enemy", Vector2i(5, 6), 1)   # 相邻 1 格
	var far := _mk_unit("enemy", Vector2i(5, 7), 1)    # 外环 2 格
	orig = _swap_units([bow, near, far])
	var atk2: Dictionary = m.targeting.compute_attackable(bow, {})
	_check(not atk2.has(Vector2i(5, 6)), "hollow 2：相邻格被镂空，贴脸打不到（修复点）")
	_check(atk2.has(Vector2i(5, 7)), "hollow 2：外环距离 2 可打")
	_restore_units(orig)

	# 显示口径与判定同集（范围地砖 = 覆盖集）
	var display: Array = m.targeting.range_cells_for_targets(2, [shooter], "cross")
	_check(display.size() == 9 and display.has(Vector2i(7, 5)) and not display.has(Vector2i(6, 6)),
		"cross 2 范围地砖 = 大十字 9 格（显示 = 判定同口径）")
	var display2: Array = m.targeting.range_cells_for_targets(2, [bow], "hollow_diamond")
	_check(display2.size() == 8 and not display2.has(Vector2i(5, 6)),
		"hollow 2 范围地砖 = 镂空外环 8 格（相邻格不铺）")

	# diamond 等价性回归：2×2 覆盖集 ≡ rect_gap 边缘距离口径（#21 行为零变化承诺）
	var big := _mk_unit("player", Vector2i(4, 4), 2)
	big.range = 1
	big.range_pattern = "diamond"
	var side := _mk_unit("enemy", Vector2i(6, 4), 2)
	orig = _swap_units([big, side])
	var atk3: Dictionary = m.targeting.compute_attackable(big, {})
	_check(atk3.has(Vector2i(6, 4)) and atk3.has(Vector2i(7, 5)),
		"diamond：2×2 覆盖集 ≡ rect_gap 口径（#21 回归）")
	_restore_units(orig)


# ---------------------------------------------------------------- 占位双集

func _test_blocked_sets() -> void:
	print("[path_blocked / land_blocked] 双集语义（#2 友军可穿不可落）")
	var me := _mk_unit("player", Vector2i(0, 0), 1)
	var ally := _mk_unit("player", Vector2i(1, 0), 1)
	var foe1 := _mk_unit("enemy", Vector2i(5, 5), 1)
	var foe2 := _mk_unit("enemy", Vector2i(7, 7), 2)
	var orig := _swap_units([me, ally, foe1, foe2])

	var path: Dictionary = Rules.path_blocked(me, m.units)
	_check(path.has(Vector2i(5, 5)) and not path.has(Vector2i(1, 0)),
		"path_blocked = 仅敌方 footprint（友军格不在内 → 可穿越）")
	_check(not path.has(Vector2i(0, 0)), "path_blocked 排除自己")
	_check(path.has(Vector2i(8, 8)), "2×2 敌方 footprint 全格进 path_blocked（右下格 8,8）")

	var land: Dictionary = Rules.land_blocked(me, m.units)
	_check(land.has(Vector2i(1, 0)), "land_blocked 含友军格（不可落点）")
	_check(land.has(Vector2i(5, 5)) and land.has(Vector2i(7, 7)) and land.has(Vector2i(8, 8)),
		"land_blocked = 全部单位 footprint")
	_check(not land.has(Vector2i(0, 0)), "land_blocked 排除自己")
	_restore_units(orig)
