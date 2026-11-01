extends SceneTree
## 兵种等级成长（level_kit）测试（v2：天赋 rank 体系）：
## 数据口径 = class_grades.json(设计师) -> classes.json(运行时) 的 level_kit 字段；
## 行为口径 = unit_factory 按等级自动并技能/授天赋（talents 为 {id: rank}，跨档取最高 rank = 升级语义），
## ability_resolver 多天赋并行结算 + apply_rank 按档取参（原生 abilities.json + 解锁 talents.json）。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_level_kit.gd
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
	_check(talent_defs.size() == 3, "talents.json 加载 3 条")
	_check((talent_defs["deadshot"].get("ranks", []) as Array).size() == 3, "狙击 3 档 ranks 表")
	_check(class_defs["bow_soldier"].get("level_kit", []).size() == 2, "classes.json 弓兵带 2 档 level_kit（gen 带入）")

	_test_apply_rank()
	_test_collect_level_kit()
	await _test_spawn_grants()
	_test_resolver_multi_defs()
	print("")
	if failures == 0:
		print("等级成长测试：全绿，%d 项通过" % checks)
	else:
		print("等级成长测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


# ---------------------------------------------------------------- apply_rank（纯函数）

func _test_apply_rank() -> void:
	print("[apply_rank]")
	var plain := {"type": "charge", "bonus": 2}
	_check(AbilityResolver.apply_rank(plain, 9) == plain, "无 ranks = 恒定 rank 1（原样返回）")
	var d: Dictionary = AbilityResolver.apply_rank(talent_defs["deadshot"], 1)
	_check(int(d.get("bonus", 0)) == 3 and not d.has("ranks"), "狙击 rank1 → bonus 3，ranks 表剥离")
	d = AbilityResolver.apply_rank(talent_defs["deadshot"], 2)
	_check(int(d.get("bonus", 0)) == 5, "狙击 rank2 → bonus 5（数值提升）")
	d = AbilityResolver.apply_rank(talent_defs["deadshot"], 99)
	_check(int(d.get("bonus", 0)) == 8, "rank 超界钳到末档（+8）")
	d = AbilityResolver.apply_rank(talent_defs["savage_charge"], 3)
	_check(int(d.get("bonus", 0)) == 4 and int(d.get("threshold", 0)) == 1, "档位多字段覆盖（bonus+threshold 同改）")
	d = AbilityResolver.apply_rank(talent_defs["bloodlust"], 2)
	var effs: Array = d.get("effects", [])
	_check(effs.size() == 1 and int((effs[0] as Dictionary).get("fixed", 0)) == 2, "触发类档位 effects 整组替换（fixed 1→2）")
	_check(talent_defs["bloodlust"].get("effects", []).size() == 1
		and int((talent_defs["bloodlust"]["effects"][0] as Dictionary).get("fixed", 0)) == 1, "原定义不被 apply_rank 污染")


# ---------------------------------------------------------------- 档位收集（纯函数）

func _test_collect_level_kit() -> void:
	print("[collect_level_kit]")
	var empty: Dictionary = UnitFactory.collect_level_kit({}, 99)
	_check((empty["skills"] as Array).is_empty() and (empty["talents"] as Dictionary).is_empty(),
		"无 level_kit = 空集")
	var cdef := {
		"level_kit": [
			{"level": 5, "skills": ["a"], "talents": [{"id": "x", "rank": 1}, "legacy_str"]},
			{"level": 10, "skills": ["a", "b"], "talents": [{"id": "x", "rank": 3}, {"id": "y", "rank": 1}]},
			{"level": 1, "skills": ["c"], "talents": []},
		],
	}
	var got: Dictionary = UnitFactory.collect_level_kit(cdef, 1)
	_check(got["skills"] == ["c"], "Lv1 只收 level≤1 档位")
	got = UnitFactory.collect_level_kit(cdef, 5)
	_check(got["skills"] == ["c", "a"] and (got["talents"] as Dictionary) == {"x": 1, "legacy_str": 1},
		"Lv5 累计前两档（乱序也生效）；字符串天赋 = rank 1")
	got = UnitFactory.collect_level_kit(cdef, 99)
	_check(got["skills"] == ["c", "a", "b"], "高等级全收，技能跨档去重保序")
	_check((got["talents"] as Dictionary) == {"x": 3, "legacy_str": 1, "y": 1},
		"同天赋跨档取最高 rank（升级语义），新天赋并入")
	got = UnitFactory.collect_level_kit({"level_kit": ["坏档", {"level": 2, "skills": ["a"], "talents": []}]}, 5)
	_check(got["skills"] == ["a"], "非字典档位跳过不炸")
	got = UnitFactory.collect_level_kit({"level_kit": [{"level": 3, "skills": [], "talents": [{"rank": 2}]}]}, 9)
	_check((got["talents"] as Dictionary).is_empty(), "缺 id 的天赋条目丢弃")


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

	# 弓兵 Lv5：档位 1——技能 thunder_strike + 天赋 deadshot rank1（关卡只写 class+level）
	var u5 := UnitFactory.spawn({"team": "enemy", "name": "弓兵5", "class": "bow_soldier", "level": 5, "x": 0, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u5 != null, "Lv5 弓兵出生合法")
	if u5 != null:
		_check(u5.skills == ["thunder_strike"], "Lv5 自动获得档位技能 thunder_strike")
		_check(u5.talents == {"deadshot": 1}, "Lv5 自动解锁天赋 deadshot rank1")
		_check(u5.cooldowns.has("thunder_strike"), "档位技能冷却初始化（可用）")

	# 弓兵 Lv10：档位 1+2——deadshot 升到 rank2，新获 bloodlust（默认 rank1 省略也 = 1）
	var u10 := UnitFactory.spawn({"team": "enemy", "name": "弓兵10", "class": "bow_soldier", "level": 10, "x": 1, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u10 != null and u10.talents == {"deadshot": 2, "bloodlust": 1},
		"Lv10 天赋升级：deadshot rank2 + 新 bloodlust（跨档取最高 rank）")

	# 弓兵 Lv4：未达档位 → 无技能无天赋
	var u4 := UnitFactory.spawn({"team": "enemy", "name": "弓兵4", "class": "bow_soldier", "level": 4, "x": 2, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(u4 != null and u4.skills.is_empty() and (u4.talents as Dictionary).is_empty(), "Lv4 未达档位不授予")

	# 显式 skills 与档位并集去重：curse（显式）+ thunder_strike（档位）
	var ue := UnitFactory.spawn({"team": "enemy", "name": "弓兵E", "class": "bow_soldier", "level": 5, "x": 3, "y": 0,
		"skills": ["curse", "thunder_strike"]},
		board, units, class_defs, skill_defs, {}, false)
	_check(ue != null and ue.skills == ["curse", "thunder_strike"], "显式与档位并集保序去重")

	# 无 level_kit 的旧档案职业（法师）：行为与改造前一致
	var um := UnitFactory.spawn({"team": "enemy", "name": "法师", "class": "mage", "level": 3, "x": 4, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	_check(um != null and um.skills == ["fireball"] and (um.talents as Dictionary).is_empty(),
		"旧档案 default_skills 口径不变")

	# 读档直建分支：v2 字典原样还原（rank 保留），旧档数组兼容 rank 1
	var us := UnitFactory.spawn({"team": "enemy", "name": "弓兵S", "class": "bow_soldier", "level": 10, "x": 5, "y": 0,
		"hp": 20, "max_hp": 30, "skills": ["thunder_strike"], "talents": {"deadshot": 2, "bloodlust": 1},
		"sprite_id": "bow_soldier", "size": 1},
		board, units, class_defs, skill_defs, {}, true)
	_check(us != null and us.talents == {"deadshot": 2, "bloodlust": 1}, "读档还原 talents（rank 保留）")
	var ul := UnitFactory.spawn({"team": "enemy", "name": "弓兵旧档", "class": "bow_soldier", "level": 5, "x": 6, "y": 0,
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
	r.defs = CatalogDB.new().load_abilities()
	r.talent_defs = talent_defs
	return r


## 合成单位：talents 传 {id: rank}；返回前登记进 made 供尾批释放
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

	# 弓兵（原生 no_move_atk+3）+ deadshot rank1（+3）：未移动合计 +6
	var bow := _mk_unit("bow_soldier", 5, {"deadshot": 1}, made)
	bow.moved_cells = 0
	_check(r.attack_bonus(bow, _mk_unit("bandit", 1, {}, made)) == 6, "不动增幅原生+解锁求和（3+3=6）")
	bow.moved_cells = 2
	_check(r.attack_bonus(bow, _mk_unit("bandit", 1, {}, made)) == 0, "移动后两项都不生效")

	# deadshot rank2 → +5：天赋升级数值提升（3+5=8）
	var bow2 := _mk_unit("bow_soldier", 10, {"deadshot": 2}, made)
	bow2.moved_cells = 0
	_check(r.attack_bonus(bow2, _mk_unit("bandit", 1, {}, made)) == 8, "deadshot rank2 → +5（升级数值提升）")

	# defs_of 顺序：原生在前，解锁按 rank 取参在后
	var ds: Array = r.defs_of(bow)
	_check(ds.size() == 2 and str(ds[0].get("type", "")) == "no_move_atk"
		and int(ds[1].get("bonus", 0)) == 3, "defs_of = 原生天赋 + 解锁天赋（rank 参数已注入）")

	# 解锁 savage_charge rank3（移动≥1 +4）：与原生 charge（≥3 +1）并存各自按条件触发
	var cav := _mk_unit("light_cavalry", 9, {"savage_charge": 3}, made)
	cav.moved_cells = 3
	_check(r.attack_bonus(cav, _mk_unit("bandit", 1, {}, made)) == 5, "charge 原生(≥3,+1) + savage rank3(≥1,+4) = 5")
	cav.moved_cells = 2
	_check(r.attack_bonus(cav, _mk_unit("bandit", 1, {}, made)) == 4, "移动 2 格仅 savage 生效（rank3 阈值降至 1）")

	# 触发类 effects 合并 + rank 取参：重骑兵 knockback（原生）+ bloodlust rank2 followup fixed 2
	var hc := _mk_unit("heavy_cavalry", 5, {"bloodlust": 2}, made)
	var effs: Array = r._effects_of(hc)
	var funcs: Array = []
	for e: Variant in effs:
		funcs.append(str((e as Dictionary).get("func", "")))
	_check(funcs == ["knockback", "followup_damage"], "触发类 effects 原生+解锁合并（结算/护卫同入口）")
	_check(int((effs[1] as Dictionary).get("fixed", 0)) == 2, "bloodlust rank2 → followup fixed 2（rank 参数进效果表）")

	# 无职业单位：class_id 空 → 无 effects（防御性）
	var noob := Unit.new()
	noob.cell_size = 64
	_check((r._effects_of(noob) as Array).is_empty(), "无职业单位 effects 为空")
	noob.free()

	# 再行动/再移动 any-match：只认 type，多条不叠加数值
	var pug := _mk_unit("pugilist", 5, {"bloodlust": 1}, made)
	_check(r.grants_re_action(pug), "re_action 原生天赋不受其他解锁天赋影响")
	pug.re_action_used = true
	_check(not r.grants_re_action(pug), "再行动每回合 1 次标记生效")
	var br := _mk_unit("bow_rider", 5, {"bloodlust": 1}, made)
	br.moved_cells = 2
	_check(r.bonus_move_remaining(br) == 3, "bonus_move 解锁并存时剩余移动力口径不变")

	for u: Unit in made:
		u.free()
	r.free()
