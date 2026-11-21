extends SceneTree
## 能力目录与机制回归测试（2026-11-20 三期重梳：旧兵种/旧技能/旧天赋整体移除后基线）：
## 覆盖：目录全量校验（含 characters.json 引用解析）、unit 机制（eff_move/护盾/DoT/伤害倍率/触发式移除）、
## 保留天赋结算（蓄势/奔袭/反骑/枪林/截杀）、技能伤害公式（atk_scale/flat_from_caster/low_scale）、
## 伤害类型（法术无视防御）、面积形状（ring/diamond/line/line_wide）。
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
	_test_ignore_def_guard()
	_test_passive_merge()
	_test_skill_damage_formula()
	_test_damage_type()
	_test_area_shapes()
	print("")
	if failures == 0:
		print("能力批次测试：全绿，%d 项通过" % checks)
	else:
		print("能力批次测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


## ---- 目录与引用校验（配置错误在此一次性暴露） ----
func _test_catalog_valid() -> void:
	_check(talent_defs.size() == 10 and skill_defs.size() == 13 and buff_defs.size() == 16,
		"目录加载 talents=%d skills=%d buffs=%d（2026-11-21 名将落地：10/13/16）" % [talent_defs.size(), skill_defs.size(), buff_defs.size()])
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
	# 设计.xlsx v6（2026-11-20 三期落实）：兵种绑定——保留兵种全清单；
	# 旧兵种（轻步兵/武术家/长弓兵/弓骑兵/投石车/谋士/咒师/医师/掠骑 + 策士旧四系）已整体移除
	var need_skills := {
		"heavy_guard": ["emergency_supply"],
		"sword_warden": ["horse_cleave"],
		"lancer": ["pierce"],
		"bow_soldier": ["charged_shot"],
		"light_cavalry": [], "heavy_cavalry": [],
		"imperial_guard": ["horse_cleave", "displacement"],
		"white_strategist": ["fire_plan", "supply_pack", "huge_wave", "sinister_scheme"],
		"shenji_camp": ["charged_shot", "arrow_rain"],
		"yulin_heavy_cavalry": ["breakthrough_dash"],
		"xiandeng_huben": ["xian_deng", "emergency_supply"],
		"beidi_huwei": ["pierce", "lie_zhen"],
		"xiqiang_light_cavalry": [],
	}
	var need_talents := {"lancer": ["cavalry_hunter"], "light_cavalry": ["raid_charge"],
		"white_strategist": ["arcane_insight"],
		"beidi_huwei": ["cavalry_hunter", "spear_forest"],
		"xiqiang_light_cavalry": ["raid_charge", "raid_rush", "jie_sha"]}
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
	# 策士仅保留火系（设计表唯一策士）：火计/补给/巨浪 + 无视防御；
	# 谋士五系拆分与策士旧四系（雷/风/土/水）档案随旧技能体系一并移除（2026-11-20 三期）
	var tact_fire: Dictionary = chars.get("chr_tactician_fire", {})
	if tact_fire.is_empty():
		broken.append("缺角色档案 chr_tactician_fire")
	else:
		for sid: String in ["fire_plan", "supply_pack", "huge_wave"]:
			if not (tact_fire.get("skills", []) as Array).has(sid):
				broken.append("chr_tactician_fire 缺 %s" % sid)
		if not (tact_fire.get("talents", {}) as Dictionary).has("arcane_insight"):
			broken.append("chr_tactician_fire 缺无视防御")
	# 新 buff 被新技能引用（致盲 buff 随唯一施加技"盲目"移除，2026-11-20）
	for bid in ["fire_blaze", "slow", "blunt_edge", "keen_edge", "aegis", "enfeeble", "ruse", "inspire",
		"sunder_armor", "maim"]:  # v6：碎甲（箭雨）/断足（斩马）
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


## 天赋 resolver 测试夹具（三期重梳误删恢复：下方 _test_talent_types/_test_death_talents 仍调用）
func _mk_resolver() -> AbilityResolver:
	var r := AbilityResolver.new()
	r.units = []
	r.class_defs = {}
	r.talent_defs = talent_defs
	return r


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
	# 钝刃（攻击-3，攻击后移除）/ 减益计数（致 blind 随暴击体系移除，2026-11-20）
	var blunt: Dictionary = buff_defs["blunt_edge"]
	u.add_buff(blunt, "测试")
	_check(u.eff_atk() == 7, "钝刃：攻击 10−3=7")
	u.remove_buffs_by_flag("remove_on", "attack")
	_check(u.eff_atk() == 10 and not u.has_buff("blunt_edge"), "钝刃：攻击后移除，攻击回 10")
	_check(u.count_debuffs() == 1, "减益计数：钝刃已移除，剩 slow=%d" % u.count_debuffs())


## ---- 保留天赋结算：蓄势 / 奔袭 / 反骑 / 枪林 / 截杀 ----
func _test_talent_types() -> void:
	var r := _mk_resolver()
	# 蓄势（no_move_atk +1）：未移动 +1，移动后失效
	var archer := _mk_unit("player", 18, 6, 30, 3)
	archer.talents = {"steady_shot": 1}
	archer.moved_cells = 0
	var t2 := _mk_unit("enemy", 10, 5, 30, 3)
	_check(r.attack_bonus(archer, t2) == 1, "蓄势：未移动 +1")
	archer.moved_cells = 1
	_check(r.attack_bonus(archer, t2) == 0, "蓄势：移动后失效")
	# 奔袭（charge：本回合移动 ≥4 格，攻击+1）
	var rider := _mk_unit("player", 18, 6, 30, 3)
	rider.talents = {"raid_charge": 1}
	rider.moved_cells = 3
	_check(r.attack_bonus(rider, t2) == 0, "奔袭：移动 3 格未达阈值 +0")
	rider.moved_cells = 4
	_check(r.attack_bonus(rider, t2) == 1, "奔袭：移动 4 格 +1")
	# 反骑（anti_cavalry：对骑兵 +2，对非骑兵 +0）
	var lancer_u := _mk_unit("player", 18, 6, 30, 3)
	lancer_u.talents = {"cavalry_hunter": 1}
	var cav := _mk_unit("enemy", 10, 5, 30, 3)
	cav.class_id = "heavy_cavalry"
	var foot := _mk_unit("enemy", 10, 5, 30, 3)
	foot.class_id = "heavy_guard"
	_check(r.attack_bonus(lancer_u, cav) == 2, "反骑：对重骑 +2")
	_check(r.attack_bonus(lancer_u, foot) == 0, "反骑：对步兵 +0")
	_check(r.counter_bonus(lancer_u, cav) == 2, "反骑反击：对骑兵 +2")
	_check(r.counter_bonus(lancer_u, foot) == 0, "反骑反击：对步兵 +0")
	# 枪林（counter_up：反击 +2，与主动攻击无关）
	var pike := _mk_unit("player", 18, 6, 30, 3)
	pike.talents = {"spear_forest": 1}
	_check(r.counter_bonus(pike, t2) == 2, "枪林：反击 +2")
	_check(r.attack_bonus(pike, t2) == 0, "枪林：主动攻击不加")
	# 截杀（kill_re_action：击杀置标 + 冷却期不重复触发）
	var cao := _mk_unit("player", 19, 5, 30, 5)
	cao.talents = {"jie_sha": 1}
	var victim := _mk_unit("enemy", 10, 5, 30, 3)
	r.units = [cao, victim]
	victim.hp = 0
	r.notify_deaths([victim], cao)
	_check(cao.raid_grant_pending and cao.raid_cooldown == 1, "截杀：击杀置标 cd=1")
	cao.raid_grant_pending = false
	var victim2 := _mk_unit("enemy", 10, 5, 30, 3)
	r.units.append(victim2)
	victim2.hp = 0
	r.notify_deaths([victim2], cao)
	_check(not cao.raid_grant_pending, "截杀：冷却中不再触发")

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
	# 技能加成接线：蓄势（no_move_atk）对普攻生效——calc_damage 经 attack_bonus 汇总
	var abilities := _mk_resolver()
	resolver.abilities = abilities
	var striker := _mk_unit("player", 20, 5, 30, 3)
	striker.talents = {"steady_shot": 1}
	striker.moved_cells = 0
	var victim := _mk_unit("enemy", 10, 4, 30, 3)
	# 普攻 20+1(蓄势) −4 = 17
	_check(resolver.calc_damage(striker, victim) == 17,
		"普攻加成接线：20+蓄势1−4=17")
	striker.moved_cells = 1
	_check(resolver.calc_damage(striker, victim) == 16,
		"普攻加成接线：移动后蓄势失效 20−4=16")


## ---- 伤害类型：法术无视防御与地貌，物理正常结算 ----
func _test_damage_type() -> void:
	var board := GridBoard.new()
	var resolver := CombatResolver.new()
	resolver.board = board
	var caster := _mk_unit("player", 18, 8, 30, 3)
	var target := _mk_unit("enemy", 10, 20, 30, 3)  # 高防御目标
	# 物理（缺省）：18×1 − 20 = 0（保底 0）
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 1, "power": 0}) == 0,
		"物理：攻击18 − 防御20 = 0")
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 1, "power": 0, "damage_type": "physical"}) == 0,
		"物理（显式 physical）：攻击18 − 防御20 = 0")
	# 法术：无视防御，18×1 = 18
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 1, "power": 0, "damage_type": "magical"}) == 18,
		"法术：攻击18（无视防御20）= 18")
	# 法术 + power：火球术 atk+7
	_check(resolver.calc_skill_damage(caster, target, {"power": 7, "damage_type": "magical"}) == 25,
		"法术火球术：18+7（无视防御）= 25")
	# 再行动减半对法术同样生效：18×0.5 = 9
	caster.re_action_pending = true
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 1, "power": 0, "damage_type": "magical"}) == 9,
		"法术再行动减半：18×0.5 = 9")
	caster.re_action_pending = false
	# 目录数据校验：所有伤害效果必须带合法 damage_type；法术类技能必须标 magical
	var catalog := CatalogDB.new()
	var skill_defs := catalog.load_skills()
	var n_bad := 0
	for id: String in skill_defs:
		for eff: Variant in skill_defs[id].get("gameplay", {}).get("effects", []):
			if typeof(eff) == TYPE_DICTIONARY and ["damage", "aoe_damage"].has(str(eff.get("func", ""))):
				if not ["magical", "physical"].has(str(eff.get("damage_type", ""))):
					n_bad += 1
					print("    伤害效果缺 damage_type: " + id)
	_check(n_bad == 0, "目录：全部伤害效果均带合法 damage_type")
	for id: String in ["fire_plan", "huge_wave"]:  # 保留的法术伤害技（三期基线）
		var effs: Array = skill_defs[id].get("gameplay", {}).get("effects", [])
		var dt := ""
		for eff: Variant in effs:
			if typeof(eff) == TYPE_DICTIONARY and ["damage", "aoe_damage"].has(str(eff.get("func", ""))):
				dt = str(eff.get("damage_type", ""))
		_check(dt == "magical", "目录：%s 为法术伤害" % id)
	for id: String in ["arrow_rain", "charged_shot", "pierce", "horse_cleave"]:  # 保留的物理伤害技
		var effs2: Array = skill_defs[id].get("gameplay", {}).get("effects", [])
		var dt2 := ""
		for eff2: Variant in effs2:
			if typeof(eff2) == TYPE_DICTIONARY and ["damage", "aoe_damage"].has(str(eff2.get("func", ""))):
				dt2 = str(eff2.get("damage_type", ""))
		_check(dt2 == "physical", "目录：%s 为物理伤害" % id)
	# damage_type_of 统一入口（面板标签与公式层共用）
	var executor := SkillExecutor.new()
	_check(executor.damage_type_of(skill_defs["fire_plan"]) == "magical", "damage_type_of：火计 = magical")
	_check(executor.damage_type_of(skill_defs["charged_shot"]) == "physical", "damage_type_of：蓄力一击 = physical")
	_check(executor.damage_type_of(skill_defs["emergency_supply"]) == "", "damage_type_of：治疗技能无伤害类型")
	_check(executor.damage_type_of({"gameplay": {"effects": [{"func": "damage", "power": 1}]}}) == "physical",
		"damage_type_of：旧数据缺省 physical")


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


## ---- 无视防御（arcane_insight）与护卫（guard 效果）（三期基线重写：旧英雄天赋已整体移除） ----
func _test_ignore_def_guard() -> void:
	var board := GridBoard.new()
	var resolver := CombatResolver.new()
	resolver.board = board
	resolver.abilities = _mk_resolver()
	# 无视防御：目标防御按 0 计（物理技同样受益）
	var caster := _mk_unit("player", 18, 8, 30, 3)
	caster.talents = {"arcane_insight": 1}
	var target := _mk_unit("enemy", 10, 6, 30, 3)
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 0.5, "power": 0}) == 9,
		"无视防御：round(18×0.5)=9−0=9（目标防御 6 被无视）")
	caster.talents = {}
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 0.5, "power": 0}) == 3,
		"无天赋对照：9−6=3")
	# 护卫：radius 内友军被普攻/单体技能时 guard_for 命中承伤者（不含自身、每回合 1 次）
	var r := _mk_resolver()
	var guard := _mk_unit("player", 10, 5, 30, 3)
	guard.class_id = "heavy_guard"
	var ward := _mk_unit("player", 10, 5, 30, 3)
	ward.class_id = "sword_warden"
	var foe := _mk_unit("enemy", 10, 5, 30, 3)
	guard.position = Vector2(64 * 5 + 32, 64 * 5 + 32)
	ward.position = Vector2(64 * 6 + 32, 64 * 5 + 32)  # 曼哈顿 1 ≤ 护卫半径
	foe.position = Vector2(64 * 8 + 32, 64 * 5 + 32)
	r.units = [guard, ward, foe]
	r.class_defs = {"heavy_guard": {"effects": [{"func": "guard", "radius": 1.0}]}}
	_check(r._guard_radius(guard) == 1, "护卫半径读取 class effects")
	_check(r.guard_for(ward, false) == guard, "护卫：半径内友方受保护（不消耗承伤次数）")
	_check(r.guard_for(foe, false) == foe, "护卫：敌方不受我方护卫")
	_check(r.guard_for(guard, false) == guard, "护卫：不含自身")


## ---- 天赋/被动技能分归属（2026-11-21）：unit.talents（固有）/ unit.passives（后天）经
## _passive_entries 合并视图为结算唯一入口——归属在载体层分开，效果在结算层合一 ----
func _test_passive_merge() -> void:
	var board := GridBoard.new()
	var resolver := CombatResolver.new()
	resolver.board = board
	resolver.abilities = _mk_resolver()
	# 1) 被动技能挂 unit.passives 同样生效（无视防御走合并视图，预估=结算同口径）
	var caster := _mk_unit("player", 18, 8, 30, 3)
	caster.passives = {"arcane_insight": 1}
	var target := _mk_unit("enemy", 10, 6, 30, 3)
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 0.5, "power": 0}) == 9,
		"passives 容器：无视防御生效（round(18×0.5)=9−0=9）")
	caster.passives = {}
	_check(resolver.calc_skill_damage(caster, target, {"atk_scale": 0.5, "power": 0}) == 3,
		"清空 passives 对照：9−6=3")
	# 2) 跨容器同 id rank 取高（升级语义）：合成带 ranks 档位的天赋探针，双向覆盖
	var r := _mk_resolver()
	r.talent_defs = talent_defs.duplicate()
	r.talent_defs["merge_probe"] = {"id": "merge_probe", "name": "合并探针", "params": {"bonus": 1.0},
		"gameplay": {"type": "no_move_atk", "ranks": [{"bonus": 1.0}, {"bonus": 2.0}]}}
	var u := _mk_unit("player", 10, 5, 30, 3)
	u.class_id = "bow_soldier"
	u.talents = {"merge_probe": 1}
	u.passives = {"merge_probe": 2}
	var ds := r.defs_of(u)
	_check(ds.size() == 1 and int(ds[0].get("bonus", 0)) == 2,
		"合并视图同 id rank 取高（talents1 + passives2 → 按 2 取参）")
	u.talents = {"merge_probe": 2}
	u.passives = {"merge_probe": 1}
	ds = r.defs_of(u)
	_check(ds.size() == 1 and int(ds[0].get("bonus", 0)) == 2,
		"反向同样取高（talents2 + passives1 → 仍按 2 取参）")
	# 3) 触发类 effects 合并：passives 里的触发效果进 _effects_of（合成探针；guard 天赋本体 gameplay 为空，
	#    其承伤规则挂在 classes.json effects，不适合做本用例载体）
	r.talent_defs["fx_probe"] = {"id": "fx_probe", "name": "触发探针", "params": {},
		"gameplay": {"effects": [{"func": "guard", "radius": 2.0}]}}
	var g := _mk_unit("player", 10, 5, 30, 3)
	g.class_id = "heavy_guard"
	g.passives = {"fx_probe": 1}
	var fx_hit := false
	for eff: Variant in r._effects_of(g):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "guard" and int(eff.get("radius", 0)) == 2:
			fx_hit = true
	_check(fx_hit, "passives 触发类 effects 进 _effects_of（fx_probe guard r2）")
