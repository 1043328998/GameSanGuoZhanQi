extends SceneTree
## 成长线（growth.json）测试（2026-11-20 三期重梳基线）：
## 数据口径 = growth.json 曲线（跨角色共享）+ characters.json 角色 growth{lines, active} 引用；
## 天赋定义单源 = ability-db/talents.json（三期保留 8 条：护卫/反骑/无视防御/蓄势/奔袭/枪林/千里奔袭/截杀），
## 角色固有天赋出厂并入 unit.talents；
## 行为口径 = unit_factory.collect_growth 按等级收集生效线档位（跨档 rank 取高 = 升级语义），
## ability_resolver 多天赋并行结算 + AbilityConfig.effective 按档取参。
## 唯一成长线 line_xiandeng（2026-11-20：原弓兵线全旧内容已删，换先登虎贲主题机制示例线）。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_growth.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0

var class_defs: Dictionary = {}
var skill_defs: Dictionary = {}
var talent_defs: Dictionary = {}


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
	var catalog := CatalogDB.new()
	class_defs = catalog.load_classes()
	skill_defs = catalog.load_skills()
	talent_defs = catalog.load_talents()
	var growth: Dictionary = catalog.load_growth()
	var chars: Dictionary = catalog.load_characters()
	_check(talent_defs.size() == 11, "ability-db 加载 %d 条天赋（2026-11-21 名将落地：10；+1 久经沙场 v7）" % talent_defs.size())
	_check(growth.has("line_xiandeng") and (growth["line_xiandeng"].get("tiers", []) as Array).size() == 3,
		"growth.json 先登虎贲示例线 3 档（弓兵线已随旧技能移除）")
	_check(chars.has("chr_bow_soldier"), "characters.json 每职业角色：chr_bow_soldier 存在")
	_check(chars.size() == 20, "characters.json 共 %d 条角色档案（2026-11-21 名将落地：20）" % chars.size())
	_check((catalog.validate_character_refs(talent_defs, skill_defs) as Array).is_empty(),
		"characters.json 全部引用可解析（兵种/技能/天赋/成长线）")

	_test_effective_rank()
	_test_collect_growth()
	await _test_spawn_grants()
	_test_talent_passive_split()
	_test_resolver_multi_defs()
	print("")
	if failures == 0:
		print("成长线测试：全绿，%d 项通过" % checks)
	else:
		print("成长线测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


# ---------------------------------------------------------------- effective（rank 取参，纯函数）

func _test_effective_rank() -> void:
	print("[effective]")
	var plain := {"params": {"bonus": 2}, "gameplay": {"type": "charge"}}
	var pe := AbilityConfig.effective(plain, 9)
	_check(int(pe.get("bonus", 0)) == 2 and str(pe.get("type", "")) == "charge", "无 ranks = 恒定 rank 1（投影含 params+gameplay）")
	# 合成带档表天赋（三期保留天赋均无 ranks 档表，档表机制用合成定义验证；
	# 档表条目为扁平字段：effective 将选中档的键值直接并入投影）
	var ranked := {"params": {"bonus": 1, "threshold": 4}, "gameplay": {"type": "charge", "ranks": [
		{"bonus": 2, "threshold": 4},
		{"bonus": 5, "threshold": 2},
	]}}
	var d: Dictionary = AbilityConfig.effective(ranked, 1)
	_check(int(d.get("bonus", 0)) == 2 and not d.has("ranks"), "档表 rank1 → bonus 2，ranks 表剥离")
	d = AbilityConfig.effective(ranked, 2)
	_check(int(d.get("bonus", 0)) == 5 and int(d.get("threshold", 0)) == 2, "档表 rank2 → bonus 5（数值提升）")
	d = AbilityConfig.effective(ranked, 99)
	_check(int(d.get("bonus", 0)) == 5, "rank 超界钳到末档（+5）")
	_check(int(ranked["gameplay"]["ranks"][0]["bonus"]) == 2
		and not ranked["params"].has("ranks"), "原条目不被 effective 污染")


# ---------------------------------------------------------------- 档位收集（纯函数）

func _test_collect_growth() -> void:
	print("[collect_growth]")
	var empty: Dictionary = UnitFactory.collect_growth({}, 99)
	_check((empty["skills"] as Array).is_empty() and (empty["talents"] as Dictionary).is_empty(),
		"无 growth = 空集")
	empty = UnitFactory.collect_growth({"lines": [], "active": ""}, 99)
	_check((empty["skills"] as Array).is_empty(), "空 lines = 空集")
	empty = UnitFactory.collect_growth({"lines": ["nope"], "active": "nope"}, 99)
	_check((empty["skills"] as Array).is_empty(), "未知曲线 = 空集（告警不炸）")
	empty = UnitFactory.collect_growth({"lines": ["a", "b"], "active": "b"}, 99)
	_check((empty["skills"] as Array).is_empty(), "active 不在 lines = 空集（告警不炸）")
	# 真实曲线：先登线（Lv3 技能列阵；Lv6 截杀 rank1；Lv10 截杀 rank2）
	var g1: Dictionary = UnitFactory.collect_growth({"lines": ["line_xiandeng"], "active": "line_xiandeng"}, 1)
	_check((g1["skills"] as Array).is_empty() and (g1["talents"] as Dictionary).is_empty(),
		"Lv1 未达档位 = 空集")
	var g3: Dictionary = UnitFactory.collect_growth({"lines": ["line_xiandeng"], "active": "line_xiandeng"}, 3)
	_check(g3["skills"] == ["lie_zhen"] and (g3["talents"] as Dictionary).is_empty(),
		"Lv3 收第 1 档（技能列阵）")
	var g6: Dictionary = UnitFactory.collect_growth({"lines": ["line_xiandeng"], "active": "line_xiandeng"}, 6)
	_check((g6["skills"] as Array) == ["lie_zhen"] and (g6["talents"] as Dictionary) == {"jie_sha": 1},
		"Lv6 收第 2 档（截杀 rank1，技能跨档保留）")
	var g10: Dictionary = UnitFactory.collect_growth({"lines": ["line_xiandeng"], "active": "line_xiandeng"}, 10)
	_check((g10["talents"] as Dictionary) == {"jie_sha": 2},
		"Lv10 跨档取最高 rank（截杀 1→2）")
	# 多线单生效：生效线只取 active 那条
	var multi: Dictionary = UnitFactory.collect_growth(
		{"lines": ["line_xiandeng", "nope"], "active": "line_xiandeng"}, 10)
	_check((multi["talents"] as Dictionary) == {"jie_sha": 2}, "多线时仅 active 线生效")


# ---------------------------------------------------------------- 出厂授予（spawn 集成）

func _mk_board() -> GridBoard:
	var board := GridBoard.new()
	root.add_child(board)
	board.setup({"grid_width": 8, "grid_height": 8, "cell_size": 64})
	return board


func _test_spawn_grants() -> void:
	print("[spawn 自动授予]")
	var board := _mk_board()
	var units: Array[Unit] = []

	# chr_bow_soldier Lv5：设计表弓手无成长线 → 只有固有（charged_shot + 蓄势）
	var u5 := UnitFactory.spawn({"team": "enemy", "character": "chr_bow_soldier", "level": 5, "x": 0, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u5 != null, "chr_bow_soldier Lv5 出生合法")
	if u5 != null:
		_check(u5.skills == ["charged_shot"], "Lv5 固有 charged_shot（成长线已清空，无档位授予）")
		_check(u5.talents == {"steady_shot": 1}, "Lv5 自动授予固有天赋 蓄势")
		_check(u5.cooldowns.has("charged_shot"), "固有技能冷却初始化（可用）")
		_check(u5.range_pattern == "hollow_diamond", "射程形状装配：弓兵 = hollow_diamond（职业定义）")
		_check(u5.character_id == "chr_bow_soldier", "单位挂角色档案引用（存档还原用）")

	# chr_bow_soldier Lv10：同样只有固有（成长线已清空）
	var u10 := UnitFactory.spawn({"team": "enemy", "character": "chr_bow_soldier", "level": 10, "x": 1, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u10 != null and u10.skills == ["charged_shot"] and u10.talents == {"steady_shot": 1},
		"Lv10 无成长线：固有不变（charged_shot + 蓄势）")

	# 关卡覆盖：growth_active 指定生效线（精英变体入口）——弓兵挂先登线 Lv10
	var ov := UnitFactory.spawn({"character": "chr_bow_soldier", "level": 10, "growth_active": "line_xiandeng",
		"x": 2, "y": 0}, board, units, class_defs, skill_defs, {}, false)
	_check(ov != null and ov.skills == ["charged_shot", "lie_zhen"],
		"关卡 growth_active 覆盖生效线：固有 charged_shot + 档位列阵（保序去重）")
	_check(ov != null and ov.talents == {"steady_shot": 1, "jie_sha": 2},
		"档位授予：截杀跨档取最高 rank2，固有蓄势并集")
	_check(ov != null and ov.team == "enemy", "关卡未给 team 时按档案 team_default 映射")

	# chr_heavy_guard：角色固有技能/天赋（2026-11-20 二期按设计表改口：紧急补给 + guard 天赋）
	var hg := UnitFactory.spawn({"team": "enemy", "character": "chr_heavy_guard", "x": 3, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(hg != null and hg.skills == ["emergency_supply"] and hg.talents == {"guard": 1},
		"角色固有层：chr_heavy_guard = emergency_supply + guard（设计表口径）")

	# 内联 class 直出（兼容路径）：无角色引用 = 无技能天赋
	var um := UnitFactory.spawn({"team": "enemy", "name": "巨兽", "class": "behemoth", "level": 3, "x": 4, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(um != null and um.skills.is_empty() and (um.talents as Dictionary).is_empty(),
		"旧内联 class 单位：无角色引用则无技能天赋（白数值兼容路径）")
	_check(um != null and um.range_pattern == "diamond", "无 range_pattern 字段的旧职业回退 diamond")

	# 读档直建分支：v2 字典原样还原（rank 保留），旧档数组兼容 rank 1
	var us := UnitFactory.spawn({"team": "enemy", "name": "弓兵S", "class": "bow_soldier", "level": 10, "x": 5, "y": 0,
		"hp": 20, "max_hp": 30, "skills": ["charged_shot"], "talents": {"steady_shot": 2, "jie_sha": 1},
		"sprite_id": "bow_soldier", "size": 1},
		board, units, class_defs, skill_defs, {}, true)
	_check(us != null and us.talents == {"steady_shot": 2, "jie_sha": 1}, "读档还原 talents（rank 保留）")
	_check(us != null and us.range_pattern == "hollow_diamond",
		"旧档无 range_pattern 字段：读档分支由职业定义兜底还原形状")
	var ul := UnitFactory.spawn({"team": "enemy", "name": "弓兵旧档", "class": "bow_soldier", "level": 5, "x": 6, "y": 0,
		"hp": 20, "max_hp": 30, "skills": ["charged_shot"], "talents": ["steady_shot"],
		"sprite_id": "bow_soldier", "size": 1},
		board, units, class_defs, skill_defs, {}, true)
	_check(ul != null and ul.talents == {"steady_shot": 1}, "旧档数组 talents 兼容（= rank 1）")
	# 被动技能容器还原（2026-11-21 天赋/被动分归属）：字典还原 + 旧档无 passives 键 = 空字典
	var up := UnitFactory.spawn({"team": "enemy", "name": "弓兵P", "class": "bow_soldier", "level": 5, "x": 6, "y": 1,
		"hp": 20, "max_hp": 30, "skills": ["charged_shot"], "talents": {"steady_shot": 1},
		"passives": {"guard": 2, "arcane_insight": 1},
		"sprite_id": "bow_soldier", "size": 1},
		board, units, class_defs, skill_defs, {}, true)
	_check(up != null and up.passives == {"guard": 2, "arcane_insight": 1},
		"读档还原 passives（rank 保留）")
	_check(us != null and (us.passives as Dictionary).is_empty(), "旧档无 passives 键 = 空字典（向后兼容）")

	await process_frame
	for u: Unit in units:
		u.free()
	board.queue_free()


# ---------------------------------------------------------------- 结算器多天赋并行

func _mk_resolver() -> AbilityResolver:
	var r := AbilityResolver.new()
	r.class_defs = class_defs
	r.talent_defs = talent_defs
	return r


## 合成单位：talents 传 {id: rank}（出厂口径：角色固有 ∪ 成长线授予已全部并入）；登记进 made 供尾批释放
func _mk_unit(cid: String, lv: int, talents: Dictionary, made: Array[Unit]) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.class_id = cid
	u.level = lv
	u.talents = talents
	u.move = 5
	made.append(u)
	return u


## 2026-11-21 天赋/被动分归属：出厂按 talent_defs.kind 分流——kind="passive"（枪林/千里奔袭/截杀）
## 进 u.passives（右区被动行显示），其余进 u.talents（中区圆环）；结算层合并视图不受影响；
## talent_defs 传空（旧调用点）时全归 talents，行为同分归属前
func _test_talent_passive_split() -> void:
	print("[天赋/被动分归属]")
	var board := _mk_board()
	var units: Array[Unit] = []
	# 西羌轻骑：设计表 天赋=奔袭，被动=千里奔袭+截杀
	var xq := UnitFactory.spawn({"team": "player", "character": "chr_xiqiang_light_cavalry", "x": 0, "y": 0},
		board, units, class_defs, skill_defs, {}, false, talent_defs)
	_check(xq != null, "chr_xiqiang_light_cavalry 出生合法")
	if xq != null:
		_check(xq.talents == {"raid_charge": 1}, "天赋容器只收 kind=talent（奔袭）")
		_check(xq.passives == {"raid_rush": 1, "jie_sha": 1}, "被动容器收 kind=passive（千里奔袭+截杀）→ 右区被动行有数据")
	# 左将军·胡敌：天赋=反击强化，被动=枪林
	var hd := UnitFactory.spawn({"team": "enemy", "character": "chr_hudi", "x": 1, "y": 0},
		board, units, class_defs, skill_defs, {}, false, talent_defs)
	_check(hd != null and hd.talents == {"counter_strike": 1} and hd.passives == {"spear_forest": 1},
		"chr_hudi：反击强化归天赋，枪林归被动")
	# 兼容口径：不传 talent_defs（旧测试/工具调用点）→ 全部归 talents，不裂解
	var legacy := UnitFactory.spawn({"team": "player", "character": "chr_xiqiang_light_cavalry", "x": 2, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(legacy != null and legacy.talents.size() == 3 and (legacy.passives as Dictionary).is_empty(),
		"talent_defs 缺省：三条全归 talents（向后兼容）")


func _test_resolver_multi_defs() -> void:
	print("[resolver 多天赋]")
	var r := _mk_resolver()
	var made: Array[Unit] = []
	var dummy := _mk_unit("heavy_guard", 1, {}, made)

	# 蓄势 rank1（出厂并入 unit.talents 后单份）：未移动 +1
	var bow := _mk_unit("bow_soldier", 5, {"steady_shot": 1}, made)
	bow.moved_cells = 0
	_check(r.attack_bonus(bow, dummy) == 1, "蓄势不动 +1（单份口径）")
	bow.moved_cells = 2
	_check(r.attack_bonus(bow, dummy) == 0, "移动后不生效")

	# 蓄势无 ranks 档表：rank2 投影仍 +1
	var bow2 := _mk_unit("bow_soldier", 10, {"steady_shot": 2}, made)
	bow2.moved_cells = 0
	_check(r.attack_bonus(bow2, dummy) == 1, "steady_shot rank2 → 仍 +1（无档表）")

	# defs_of 单条口径：rank 参数已注入
	var ds: Array = r.defs_of(bow)
	_check(ds.size() == 1 and str(ds[0].get("type", "")) == "no_move_atk"
		and int(ds[0].get("bonus", 0)) == 1, "defs_of = unit.talents 投影（rank 参数已注入）")

	# 多天赋并存求和：蓄势（未移动 +1）+ 反骑（对骑兵 +2）
	var lancer_u := _mk_unit("lancer", 9, {"steady_shot": 1, "cavalry_hunter": 1}, made)
	lancer_u.moved_cells = 0
	var cav := _mk_unit("heavy_cavalry", 1, {}, made)
	_check(r.attack_bonus(lancer_u, cav) == 3, "并存求和：蓄势(+1) + 反骑(+2) = 3")
	lancer_u.moved_cells = 2
	_check(r.attack_bonus(lancer_u, cav) == 2, "移动后仅反骑生效 +2")

	# 触发类 effects 合并：重骑兵 knockback（职业 effects 规则）+ 合成天赋 followup_damage
	talent_defs["test_followup"] = {"id": "test_followup", "params": {"fixed": 2},
		"gameplay": {"type": "none", "effects": [{"func": "followup_damage", "fixed": 2}]}}
	var hc := _mk_unit("heavy_cavalry", 5, {"test_followup": 1}, made)
	var effs: Array = r._effects_of(hc)
	var funcs: Array = []
	for e: Variant in effs:
		funcs.append(str((e as Dictionary).get("func", "")))
	_check(funcs == ["knockback", "followup_damage"], "触发类 effects 职业规则+天赋合并（结算/护卫同入口）")
	_check(int((effs[1] as Dictionary).get("fixed", 0)) == 2, "合成天赋 followup fixed 2 进效果表")

	# 无职业单位：class_id 空 → 无 effects（防御性）
	var noob := Unit.new()
	noob.cell_size = 64
	_check((r._effects_of(noob) as Array).is_empty(), "无职业单位 effects 为空")
	noob.free()

	for u: Unit in made:
		u.free()
	r.free()
