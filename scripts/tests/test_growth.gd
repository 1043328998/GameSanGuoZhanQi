extends SceneTree
## 成长线（growth.json）测试（2026-11-08 成长线改造，替代 test_level_kit）：
## 数据口径 = growth.json 曲线（跨角色共享）+ characters.json 角色 growth{lines, active} 引用；
## 天赋定义单源 = ability-db/talents.json（params+gameplay 分层），角色固有天赋出厂并入 unit.talents；
## 行为口径 = unit_factory.collect_growth 按等级收集生效线档位（跨档 rank 取高 = 升级语义），
## ability_resolver 多天赋并行结算 + AbilityConfig.effective 按档取参。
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
	_check(talent_defs.size() >= 18, "ability-db 加载 %d 条天赋（含 2026-11-08 批次新增）" % talent_defs.size())
	_check((talent_defs["deadshot"].get("gameplay", {}).get("ranks", []) as Array).size() == 3, "狙击 3 档 ranks 表")
	_check(growth.has("line_bow_soldier") and (growth["line_bow_soldier"].get("tiers", []) as Array).size() == 2,
		"growth.json 弓兵成长线 2 档（自兵种 level_kit 迁移）")
	_check(chars.has("chr_bow_soldier"), "characters.json 每职业角色：chr_bow_soldier 存在")
	_check(chars.size() >= 19, "characters.json 共 %d 条角色档案（19 职业 + 张绣）" % chars.size())
	_check((catalog.validate_character_refs(talent_defs, skill_defs) as Array).is_empty(),
		"characters.json 全部引用可解析（兵种/技能/天赋/成长线）")

	_test_effective_rank()
	_test_collect_growth()
	await _test_spawn_grants()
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
	var d: Dictionary = AbilityConfig.effective(talent_defs["deadshot"], 1)
	_check(int(d.get("bonus", 0)) == 3 and not d.has("ranks"), "狙击 rank1 → bonus 3，ranks 表剥离")
	d = AbilityConfig.effective(talent_defs["deadshot"], 2)
	_check(int(d.get("bonus", 0)) == 5, "狙击 rank2 → bonus 5（数值提升）")
	d = AbilityConfig.effective(talent_defs["deadshot"], 99)
	_check(int(d.get("bonus", 0)) == 8, "rank 超界钳到末档（+8）")
	d = AbilityConfig.effective(talent_defs["savage_charge"], 3)
	_check(int(d.get("bonus", 0)) == 4 and int(d.get("threshold", 0)) == 1, "档位多字段覆盖（bonus+threshold 同改）")
	d = AbilityConfig.effective(talent_defs["bloodlust"], 2)
	var effs: Array = d.get("effects", [])
	_check(effs.size() == 1 and int((effs[0] as Dictionary).get("fixed", 0)) == 2, "触发类档位 effects 整组替换（fixed 1→2）")
	_check((talent_defs["bloodlust"].get("gameplay", {}).get("effects", []) as Array).size() == 1
		and int(((talent_defs["bloodlust"]["gameplay"]["effects"][0]) as Dictionary).get("fixed", 0)) == 1,
		"原条目不被 effective 污染")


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
	# 真实曲线：弓兵线（Lv5 技能 thunder_strike + 天赋 steady_aim；Lv10 steady_aim rank2 + bloodlust）
	var g1: Dictionary = UnitFactory.collect_growth({"lines": ["line_bow_soldier"], "active": "line_bow_soldier"}, 1)
	_check((g1["skills"] as Array).is_empty() and (g1["talents"] as Dictionary).is_empty(),
		"Lv1 未达档位 = 空集")
	var g5: Dictionary = UnitFactory.collect_growth({"lines": ["line_bow_soldier"], "active": "line_bow_soldier"}, 5)
	_check(g5["skills"] == ["thunder_strike"] and (g5["talents"] as Dictionary) == {"steady_aim": 1},
		"Lv5 收第 1 档（技能 + 天赋）")
	var g10: Dictionary = UnitFactory.collect_growth({"lines": ["line_bow_soldier"], "active": "line_bow_soldier"}, 10)
	_check((g10["talents"] as Dictionary) == {"steady_aim": 2, "bloodlust": 1},
		"Lv10 跨档取最高 rank（steady_aim 1→2，新 bloodlust 并入）")
	# 多线单生效：生效线只取 active 那条
	var multi: Dictionary = UnitFactory.collect_growth(
		{"lines": ["line_bow_soldier", "nope"], "active": "line_bow_soldier"}, 10)
	_check((multi["talents"] as Dictionary).has("bloodlust"), "多线时仅 active 线生效")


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

	# chr_bow_soldier Lv5：角色固有 charged_shot + 成长线档位 thunder_strike；天赋 蓄势固有 + 档位瞄准 rank1
	var u5 := UnitFactory.spawn({"team": "enemy", "character": "chr_bow_soldier", "level": 5, "x": 0, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u5 != null, "chr_bow_soldier Lv5 出生合法")
	if u5 != null:
		_check(u5.skills == ["charged_shot", "thunder_strike"], "Lv5 固有 charged_shot + 档位 thunder_strike（保序去重）")
		_check(u5.talents == {"steady_shot": 1, "steady_aim": 1}, "Lv5 自动授予天赋 蓄势固有 + 档位瞄准 rank1")
		_check(u5.cooldowns.has("thunder_strike"), "档位技能冷却初始化（可用）")
		_check(u5.range_pattern == "hollow_diamond", "射程形状装配：弓兵 = hollow_diamond（职业定义）")
		_check(u5.character_id == "chr_bow_soldier", "单位挂角色档案引用（存档还原用）")

	# chr_bow_soldier Lv10：steady_aim 升到 rank2，新获 bloodlust（蓄势固有不受影响）
	var u10 := UnitFactory.spawn({"team": "enemy", "character": "chr_bow_soldier", "level": 10, "x": 1, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u10 != null and u10.talents == {"steady_shot": 1, "steady_aim": 2, "bloodlust": 1},
		"Lv10 天赋升级：固有蓄势 + 档位瞄准 rank2 + 新 bloodlust（跨档取最高 rank）")

	# chr_bow_soldier Lv4：未达档位 → 只有固有技能/天赋（charged_shot + 蓄势）
	var u4 := UnitFactory.spawn({"team": "enemy", "character": "chr_bow_soldier", "level": 4, "x": 2, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u4 != null and u4.skills == ["charged_shot"] and u4.talents == {"steady_shot": 1},
		"Lv4 未达档位：仅角色固有（charged_shot + 蓄势），不授档位天赋")

	# chr_heavy_guard：角色固有技能/天赋（2026-11-20 二期按设计表改口：紧急补给 + guard 天赋，
	# 旧 sweep_strike 已随旧体系下线）
	var hg := UnitFactory.spawn({"team": "enemy", "character": "chr_heavy_guard", "x": 3, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(hg != null and hg.skills == ["emergency_supply"] and hg.talents == {"guard": 1},
		"角色固有层：chr_heavy_guard = emergency_supply + guard（设计表口径）")

	# 关卡覆盖：等级 + 成长线生效线切换（growth_active）+ 队伍缺省映射
	var ov := UnitFactory.spawn({"character": "chr_bow_soldier", "level": 10, "growth_active": "line_bow_soldier",
		"x": 4, "y": 0}, board, units, class_defs, skill_defs, {}, false)
	_check(ov != null and ov.talents == {"steady_shot": 1, "steady_aim": 2, "bloodlust": 1},
		"关卡 growth_active 覆盖生效线（精英变体入口；固有蓄势 + 档位瞄准/血怒并集）")
	_check(ov != null and ov.team == "enemy", "关卡未给 team 时按档案 team_default 映射")

	# 内联 class 直出（兼容路径）：无角色引用 = 无技能天赋
	var um := UnitFactory.spawn({"team": "enemy", "name": "巨兽", "class": "behemoth", "level": 3, "x": 5, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(um != null and um.skills.is_empty() and (um.talents as Dictionary).is_empty(),
		"旧内联 class 单位：无角色引用则无技能天赋（白数值兼容路径）")
	_check(um != null and um.range_pattern == "diamond", "无 range_pattern 字段的旧职业回退 diamond")

	# 读档直建分支：v2 字典原样还原（rank 保留），旧档数组兼容 rank 1
	var us := UnitFactory.spawn({"team": "enemy", "name": "弓兵S", "class": "bow_soldier", "level": 10, "x": 6, "y": 0,
		"hp": 20, "max_hp": 30, "skills": ["thunder_strike"], "talents": {"deadshot": 2, "bloodlust": 1},
		"sprite_id": "bow_soldier", "size": 1},
		board, units, class_defs, skill_defs, {}, true)
	_check(us != null and us.talents == {"deadshot": 2, "bloodlust": 1}, "读档还原 talents（rank 保留）")
	_check(us != null and us.range_pattern == "hollow_diamond",
		"旧档无 range_pattern 字段：读档分支由职业定义兜底还原形状")
	var ul := UnitFactory.spawn({"team": "enemy", "name": "弓兵旧档", "class": "bow_soldier", "level": 5, "x": 7, "y": 0,
		"hp": 20, "max_hp": 30, "skills": ["thunder_strike"], "talents": ["deadshot"],
		"sprite_id": "bow_soldier", "size": 1},
		board, units, class_defs, skill_defs, {}, true)
	_check(ul != null and ul.talents == {"deadshot": 1}, "旧档数组 talents 兼容（= rank 1）")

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


func _test_resolver_multi_defs() -> void:
	print("[resolver 多天赋]")
	var r := _mk_resolver()
	var made: Array[Unit] = []

	# steady_aim rank1（出厂并入 unit.talents 后单份）：未移动 +2
	var bow := _mk_unit("bow_soldier", 5, {"steady_aim": 1}, made)
	bow.moved_cells = 0
	_check(r.attack_bonus(bow, _mk_unit("light_infantry", 1, {}, made)) == 2, "不动增幅 +2（单份口径）")
	bow.moved_cells = 2
	_check(r.attack_bonus(bow, _mk_unit("light_infantry", 1, {}, made)) == 0, "移动后不生效")

	# steady_aim 无 ranks 档表：rank2 投影仍 +2
	var bow2 := _mk_unit("bow_soldier", 10, {"steady_aim": 2}, made)
	bow2.moved_cells = 0
	_check(r.attack_bonus(bow2, _mk_unit("light_infantry", 1, {}, made)) == 2, "steady_aim rank2 → 仍 +2（无档表）")

	# defs_of 单条口径：rank 参数已注入
	var ds: Array = r.defs_of(bow)
	_check(ds.size() == 1 and str(ds[0].get("type", "")) == "no_move_atk"
		and int(ds[1 - 1].get("bonus", 0)) == 2, "defs_of = unit.talents 投影（rank 参数已注入）")

	# light_charge（≥4 +1，2026-11-20 设计表口径）+ savage_charge rank3（≥1 +4）并存各自触发
	var cav := _mk_unit("light_cavalry", 9, {"light_charge": 1, "savage_charge": 3}, made)
	cav.moved_cells = 4
	_check(r.attack_bonus(cav, _mk_unit("light_infantry", 1, {}, made)) == 5, "冲锋并存：light_charge(≥4,+1) + savage rank3(≥1,+4) = 5")
	cav.moved_cells = 2
	_check(r.attack_bonus(cav, _mk_unit("light_infantry", 1, {}, made)) == 4, "移动 2 格仅 savage 生效（rank3 阈值降至 1）")

	# 触发类 effects 合并：重骑兵 knockback（职业 effects 规则，仍在兵种层）+ bloodlust rank2 followup fixed 2
	var hc := _mk_unit("heavy_cavalry", 5, {"bloodlust": 2}, made)
	var effs: Array = r._effects_of(hc)
	var funcs: Array = []
	for e: Variant in effs:
		funcs.append(str((e as Dictionary).get("func", "")))
	_check(funcs == ["knockback", "followup_damage"], "触发类 effects 职业规则+天赋合并（结算/护卫同入口）")
	_check(int((effs[1] as Dictionary).get("fixed", 0)) == 2, "bloodlust rank2 → followup fixed 2（rank 参数进效果表）")

	# 无职业单位：class_id 空 → 无 effects（防御性）
	var noob := Unit.new()
	noob.cell_size = 64
	_check((r._effects_of(noob) as Array).is_empty(), "无职业单位 effects 为空")
	noob.free()

	# 再行动/再移动 any-match：只认 type，多条不叠加数值
	var pug := _mk_unit("pugilist", 5, {"second_act": 1, "bloodlust": 1}, made)
	_check(r.grants_re_action(pug), "re_action 天赋不受其他天赋影响")
	pug.re_action_used = true
	_check(not r.grants_re_action(pug), "再行动每回合 1 次标记生效")
	var br := _mk_unit("bow_rider", 5, {"hit_and_run": 1, "bloodlust": 1}, made)
	br.moved_cells = 2
	_check(r.bonus_move_remaining(br) == 3, "bonus_move 天赋并存时剩余移动力口径不变")

	for u: Unit in made:
		u.free()
	r.free()
