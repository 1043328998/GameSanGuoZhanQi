extends SceneTree
## 天赋/技能/buff 批次落地测试（2026-11-08，《兵种职业设定_已修订》批次）：
## 覆盖：目录全量校验（含 classes.json 引用解析）、unit 新机制（eff_move/护盾/DoT/伤害倍率/触发式移除）、
## 新天赋 type（谋划/策术/咒法/支援）、技能伤害新量化（atk_scale/flat_from_caster/low_scale）、
## 新面积形状（ring/diamond/line/line_wide）。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_ability_batch.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0
var talent_defs: Dictionary = {}
var skill_defs: Dictionary = {}
var buff_defs: Dictionary = {}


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
	talent_defs = catalog.load_talents()
	skill_defs = catalog.load_skills()
	buff_defs = catalog.load_buffs()
	_test_catalog_valid()
	_test_unit_mechanics()
	_test_talent_types()
	_test_skill_damage_formula()
	_test_area_shapes()
	print("")
	if failures == 0:
		print("能力批次测试：全绿，%d 项通过" % checks)
	else:
		print("能力批次测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


## ---- 目录与引用校验（配置错误在此一次性暴露） ----
func _test_catalog_valid() -> void:
	_check(talent_defs.size() >= 18 and skill_defs.size() >= 47 and buff_defs.size() >= 14,
		"目录加载 talents=%d skills=%d buffs=%d" % [talent_defs.size(), skill_defs.size(), buff_defs.size()])
	var cfg := AbilityConfig.new()
	cfg.load_all()
	var all_errs := cfg.validate_all()
	_check(all_errs["talent"].is_empty() and all_errs["skill"].is_empty() and all_errs["buff"].is_empty(),
		"validate_all 三表全过（errs=%s）" % str(all_errs))
	var executor := SkillExecutor.new()
	var n_err := 0
	for sk: Variant in skill_defs.values():
		for err: Variant in executor.validate_skill(sk):
			n_err += 1
			print("    skill 校验: " + str(err))
	_check(n_err == 0, "skills 全量 validate_skill 通过")
	# characters.json 引用解析：角色技能/天赋全部命中 enabled 条目（2026-11-08 成长线改造后
	# 兵种表不再携带技能/天赋，绑定关系经每职业角色档案 chr_<兵种id> 断言）
	var catalog := CatalogDB.new()
	var chars: Dictionary = catalog.load_characters()
	var broken: Array = []
	var need_skills := {
		"light_infantry": ["break_formation"], "heavy_guard": ["sweep_strike"],
		"sword_warden": ["keen_focus"], "pugilist": ["fire_fist", "chaos_kick", "origin_breath"],
		"lancer": ["piercing_thrust"], "bow_soldier": ["arrow_rain"],
		"long_bowman": ["myriad_arrows", "piercing_sun"], "bow_rider": ["hail_arrows"],
		"catapult": ["fire_stone"],
		"counselor": ["fire_plan", "thunder_spell", "gale_force", "earth_stone", "water_burst", "heal_touch"],
		"tactician": ["raging_fire", "thunder_crash", "hurricane", "stone_reject", "vortex",
			"flame_burst", "thunder_fury", "typhoon", "rock_forest", "huge_wave"],
		"curser": ["enfeeble_cast", "blind_cast", "ruse_cast"],
		"physician": ["heal_touch", "reinforce", "inspire_cast"],
		"light_cavalry": ["sneak_attack"], "raider_cavalry": ["execute"],
		"heavy_cavalry": ["breakthrough_charge"],
	}
	var need_talents := {"bow_soldier": ["steady_aim"], "long_bowman": ["piercing_aim"],
		"counselor": ["counselor_plan"], "tactician": ["tactician_art"],
		"curser": ["curse_weaving"], "physician": ["support_aura"]}
	for cid: String in need_skills:
		var rid := "chr_%s" % cid
		if not chars.has(rid):
			broken.append("缺角色档案 %s" % rid)
			continue
		var prof: Dictionary = chars[rid]
		for sid: Variant in prof.get("skills", []):
			if not skill_defs.has(str(sid)):
				broken.append("%s.skills→%s" % [rid, str(sid)])
		for sid: String in need_skills[cid]:
			if not (prof.get("skills", []) as Array).has(sid):
				broken.append("%s 缺固有技能 %s" % [rid, sid])
		if need_talents.has(cid):
			var tid: String = need_talents[cid][0]
			if not (prof.get("talents", {}) as Dictionary).has(tid):
				broken.append("%s 缺固有天赋 %s" % [rid, tid])
			elif not talent_defs.has(tid):
				broken.append("%s.talents→%s" % [rid, tid])
	# 新 buff 被新技能引用
	for bid in ["fire_blaze", "slow", "blunt_edge", "keen_edge", "aegis", "enfeeble", "blind", "ruse", "inspire"]:
		if not buff_defs.has(bid):
			broken.append("buff 缺失 " + bid)
	_check(broken.is_empty(), "classes.json 引用与绑定完整（broken=%s）" % (",".join(broken) if not broken.is_empty() else "无"))


func _mk_unit(team: String, atk: int, def: int, hp: int, move: int) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = team
	u.atk = atk
	u.def = def
	u.hp = hp
	u.max_hp = hp
	u.move = move
	return u


## ---- unit 新机制：eff_move / 护盾 / DoT / 伤害倍率 / 触发式移除 ----
func _test_unit_mechanics() -> void:
	var slow: Dictionary = buff_defs["slow"]
	var inspire: Dictionary = buff_defs["inspire"]
	var ruse: Dictionary = buff_defs["ruse"]
	var u := _mk_unit("player", 10, 5, 30, 3)
	u.add_buff(slow, "测试")
	_check(u.eff_move() == 2, "迟滞：eff_move 3→2")
	u.add_buff(inspire, "测试")
	_check(u.eff_move() == 3, "迟滞+振奋：3−1+1=3")
	u.add_buff(ruse, "测试")
	_check(u.eff_move() == 0, "疑兵之计：eff_move 封印为 0")
	u.remove_buff("ruse")
	_check(u.eff_move() == 3, "移除疑兵：eff_move 恢复 3")
	# 护盾吸收
	u.shield = 10
	u.take_damage(15)
	_check(u.shield == 0 and u.hp == 25, "护盾 10 吸收 15 伤中的 10，HP -5")
	u.take_damage(3)
	_check(u.hp == 22, "护盾归零后伤害直扣 HP")
	# 护盾封顶 = 气血上限 100%（获得不即满）
	u.add_shield(100)
	_check(u.shield == 30, "护盾封顶：max_hp 30 获得 100 盾只到 30")
	u.add_shield(5)
	_check(u.shield == 30, "顶盾后再加不溢出")
	# DoT 快照与消耗
	var blaze: Dictionary = buff_defs["fire_blaze"]
	var caster := _mk_unit("enemy", 20, 0, 30, 3)
	u.add_buff(blaze, "咒师", caster)
	_check(u.dot_damage() == 4, "火炎快照：攻击20×0.2=4")
	_check(u.has_buff("fire_blaze"), "火炎 buff 在身上")
	u.clear_dot()
	_check(u.dot_damage() == 0 and not u.has_buff("fire_blaze"), "clear_dot 消耗 DoT buff")
	# 伤害倍率与触发式移除
	var enfeeble: Dictionary = buff_defs["enfeeble"]
	u.add_buff(enfeeble, "测试")
	_check(u.damage_dealt_mul() == 0.5, "无力：damage_dealt_mul=0.5")
	u.remove_buffs_by_flag("remove_on", "deal_damage")
	_check(not u.has_buff("enfeeble"), "无力：造成伤害后移除")
	var aegis: Dictionary = buff_defs["aegis"]
	u.add_buff(aegis, "测试")
	_check(u.damage_taken_mul() == 0.5, "罡气：damage_taken_mul=0.5")
	u.remove_buffs_by_flag("remove_on", "take_damage")
	_check(not u.has_buff("aegis"), "罡气：受到伤害后移除")
	# 钝刃（攻击-3，攻击后移除）/ 致盲 / 减益计数
	var blunt: Dictionary = buff_defs["blunt_edge"]
	u.add_buff(blunt, "测试")
	_check(u.eff_atk() == 7, "钝刃：攻击 10−3=7")
	u.remove_buffs_by_flag("remove_on", "attack")
	_check(u.eff_atk() == 10 and not u.has_buff("blunt_edge"), "钝刃：攻击后移除，攻击回 10")
	var blind: Dictionary = buff_defs["blind"]
	u.add_buff(blind, "测试")
	_check(u.buff_flag("no_crit") == true, "致盲：no_crit 标记")
	_check(u.count_debuffs() == 2, "减益计数：钝刃已移除，剩 slow+blind=%d" % u.count_debuffs())


## ---- 新天赋 type：谋划/策术/咒法/支援 ----
func _mk_resolver() -> AbilityResolver:
	var r := AbilityResolver.new()
	r.units = []
	r.class_defs = {}
	r.talent_defs = talent_defs
	return r


func _test_talent_types() -> void:
	var r := _mk_resolver()
	# 咒法：目标减益数 ×1（上限 5）
	var curser := _mk_unit("enemy", 18, 6, 30, 3)
	curser.talents = {"curse_weaving": 1}
	var target := _mk_unit("player", 10, 5, 30, 3)
	_check(r.attack_bonus(curser, target) == 0, "咒法：目标无减益 +0")
	target.add_buff(buff_defs["slow"], "测试")
	target.add_buff(buff_defs["blind"], "测试")
	_check(r.attack_bonus(curser, target) == 2, "咒法：普攻 2 减益 +2")
	_check(r.skill_damage_bonus(curser, target) == 2, "咒法：技能 2 减益 +2")
	# 谋划/策术：满血技能加成
	var counselor := _mk_unit("enemy", 18, 6, 30, 3)
	counselor.talents = {"counselor_plan": 1}
	var dummy := _mk_unit("player", 10, 5, 30, 3)
	_check(r.skill_damage_bonus(counselor, dummy) == 1, "谋划：满血技能 +1")
	counselor.hp = 20
	_check(r.skill_damage_bonus(counselor, dummy) == 0, "谋划：残血不加")
	var tactician := _mk_unit("enemy", 19, 5, 30, 3)
	tactician.talents = {"tactician_art": 1}
	_check(r.skill_damage_bonus(tactician, dummy) == 3, "策术：满血技能 +3")
	# 支援（医师）：行动结束治疗光环
	var physician := _mk_unit("player", 10, 5, 30, 3)
	physician.talents = {"support_aura": 1}
	var ally := _mk_unit("player", 10, 5, 30, 3)
	ally.hp = 20
	var far_ally := _mk_unit("player", 10, 5, 40, 3)
	far_ally.hp = 10
	# anchor_cell 由 position 推导：放到 physician 旁（切比雪夫 ≤1）
	physician.position = Vector2(64 * 5 + 32, 64 * 5 + 32)
	ally.position = Vector2(64 * 6 + 32, 64 * 5 + 32)
	far_ally.position = Vector2(64 * 9 + 32, 64 * 5 + 32)
	r.units = [physician, ally, far_ally]
	var healed: Array = r.action_end_heal(physician)
	var healed_ids := {}
	for h: Dictionary in healed:
		healed_ids[h["unit"]] = h["amount"]
	_check(healed_ids.has(ally) and healed_ids[ally] == 3, "支援：1 格内残血友方回 30×10%=3")
	_check(not healed_ids.has(far_ally), "支援：3 格外友方不受影响")
	# 角色固有天赋（出厂并入 unit.talents）：瞄准
	var archer := _mk_unit("player", 18, 6, 30, 3)
	archer.class_id = "bow_soldier_mock"
	archer.talents = {"steady_aim": 1}
	r.class_defs = {"bow_soldier_mock": {}}
	archer.moved_cells = 0
	var t2 := _mk_unit("enemy", 10, 5, 30, 3)
	_check(r.attack_bonus(archer, t2) == 2, "瞄准（unit.talents）：未移动 +2")
	archer.moved_cells = 1
	_check(r.attack_bonus(archer, t2) == 0, "瞄准：移动后失效")


## ---- 技能伤害新量化：atk_scale / flat_from_caster / low_scale ----
func _test_skill_damage_formula() -> void:
	var board := GridBoard.new()
	var resolver := CombatResolver.new()
	resolver.board = board
	# abilities=null：技能加成跳过（公式层单测）
	var caster := _mk_unit("player", 18, 8, 30, 3)
	var target := _mk_unit("enemy", 10, 6, 30, 3)
	# 破阵：攻击50% → 9−6=3
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 0.5, "power": 0}) == 3, "破阵 50%：9−6=3")
	# 火烈拳：攻击+2 → 20−6=14
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 1, "power": 2}) == 14, "火烈拳：18+2−6=14")
	# 贯日：攻击200% → 36−6=30
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 2, "power": 0}) == 30, "贯日 200%：36−6=30")
	# 席卷：flat_from_caster=def → 8−6=2
	_check(resolver.calc_skill_damage(caster, target, {"flat_from_caster": "def"}) == 2, "席卷：施法者防御 8−6=2")
	# 斩杀：满血 120% → 21.6→22−6=16；残血（≤50%）180% → 32.4→32−6=26
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 1.2, "power": 0, "low_ratio": 0.5, "low_scale": 1.8}) == 16,
		"斩杀满血 120%：round(21.6)=22−6=16")
	target.hp = 12
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 1.2, "power": 0, "low_ratio": 0.5, "low_scale": 1.8}) == 26,
		"斩杀残血 180%：round(32.4)=32−6=26")
	# 致盲：crit_rate 归 0
	var blind_caster := _mk_unit("player", 18, 8, 30, 3)
	blind_caster.technique = 50
	blind_caster.add_buff(buff_defs["blind"], "测试")
	_check(resolver.crit_rate(blind_caster, target) == 0, "致盲：暴击率归 0")
	blind_caster.remove_buff("blind")
	_check(resolver.crit_rate(blind_caster, target) > 0, "移除致盲：暴击率恢复")
	# 技能伤害加成接线（谋划 + 咒法 同局叠加）
	var abilities := _mk_resolver()
	resolver.abilities = abilities
	var mage := _mk_unit("player", 20, 5, 30, 3)
	mage.talents = {"counselor_plan": 1, "curse_weaving": 1}
	var victim := _mk_unit("enemy", 10, 4, 30, 3)
	victim.add_buff(buff_defs["slow"], "测试")
	# 20×0.5 −4 + 谋划1 + 咒法1 = 8
	_check(resolver.calc_skill_damage(mage, victim, {"atk_scale": 0.5, "power": 0}) == 8,
		"技能加成接线：10−4+谋划1+咒法1=8")


## ---- 新面积形状：ring / diamond / line / line_wide ----
func _test_area_shapes() -> void:
	var board := GridBoard.new()
	board.grid_width = 12
	board.grid_height = 10
	var t := Targeting.new()
	t.board = board
	t.units = []
	var center := Vector2i(5, 5)
	var ring := t.area_cells_of({"gameplay": {"effects": [{"func": "aoe_damage", "area": "ring", "area_size": 1}]}}, center)
	_check(ring.size() == 9, "ring1 = 3×3 方块 9 格（一圈）")
	var dia := t.area_cells_of({"gameplay": {"effects": [{"func": "aoe_damage", "area": "diamond", "area_size": 2}]}}, center)
	_check(dia.size() == 13, "diamond2 = 曼哈顿≤2 共 13 格")
	var caster := _mk_unit("player", 10, 5, 30, 3)
	caster.facing = Unit.Facing.RIGHT
	var line := t.area_cells_of({"gameplay": {"effects": [{"func": "aoe_damage", "area": "line", "area_size": 2}]}}, center, caster)
	_check(line.size() == 2 and line.has(Vector2i(6, 5)) and line.has(Vector2i(7, 5)) and not line.has(center),
		"line2 面向右：[(6,5),(7,5)] 不含中心")
	caster.facing = Unit.Facing.DOWN
	var wide_center := Vector2i(5, 3)  # 5 排向下 y=4..8，全部界内
	var wide := t.area_cells_of({"gameplay": {"effects": [{"func": "aoe_damage", "area": "line_wide", "area_size": 5}]}}, wide_center, caster)
	_check(wide.size() == 15 and wide.has(Vector2i(5, 4)) and wide.has(Vector2i(4, 8)) and not wide.has(wide_center),
		"line_wide5 面向下：5 排×3 宽=15 格，不含本排")
	# 缺省 cross 与旧行为一致
	var cross := t.area_cells_of({"gameplay": {"effects": [{"func": "aoe_damage", "area": "cross"}]}}, center)
	_check(cross.size() == 5, "cross 缺省 5 格不变")
