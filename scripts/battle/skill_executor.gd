class_name SkillExecutor
extends Node
## 技能效果执行器（架构重构 阶段 A 新建）：
## 主动技 = effects 有序效果列表，本文件是效果函数（技能功能枚举）注册表与唯一实现处。
## **列表顺序即时点语义**：首条 = 释放前执行，主效果之后 = 释放后执行（如先蓄力 buff 再伤害）。
## 统一上下文 SkillContext，所有效果函数唯一签名 fx(ctx, params)；伤害/命中/暴击公式与面积口径
## 全部复用 combat_resolver / targeting——预览、结算、AI 必须同走此文件，禁止另算口径。
##
## 阶段 A 已接线（2026-10-29）：main._cast_skill 收敛为薄编排后调用 execute()；
## 面积/中心口径统一走 targeting.gd（范围枚举表 + center_mode_of 换算），本文件不再自算；
## skills.json 旧字段（kind/power/center）已删除；test_rules 等旧调用经 targeting 兼容回退不受影响。
## 阶段 B 已落地（2026-10-29）：apply_buff 经注入的 buff_defs 施加，属性修正层在 unit.eff_*。
## 技能效果 func 一览（枚举单源 = AbilityConfig.SKILL_FUNCS；规范 = docs/能力配置规范.md）：
##   damage      单体伤害（可选 atk_scale/low_ratio+low_scale/buff_if_below+below_ratio/counter）
##   aoe_damage  范围伤害（可选 area/area_size/falloff 逐目标衰减）
##   heal        单体治疗（量化 power / atk_scale，heal_amount_of 统一口径）
##   aoe_heal    范围治疗（面积集内友军，口径与 aoe_damage 同集）
##   apply_buff  施加 buff（to = self / target / aoe_victims；DoT 快照施加者攻击）
##   shield      获得护盾（stat=def 取防御 / per_hit 按命中数翻倍）
##   knockback   技能侧击退（to = aoe_victims / target，沿施法者→目标主导轴）
##   breakthrough 突破突进（沿面向冲刺 + 伤害 + 击退，不可击退则 alt_scale 加成）

signal dead_cleanup(list: Array)  # 效果致死请求统一清理（main 接到 _remove_dead）
signal hp_changed(u: Unit)        # 治疗等非伤害 HP 变化后刷新面板（main 转 hud）

# 合法 target 取值（目标选择需求，数据驱动替换 6 种硬编码 targeting_mode 分支）
# 枚举单源 = AbilityConfig.TARGETS（docs/能力配置规范.md）
const VALID_TARGETS := AbilityConfig.TARGETS

var board: GridBoard            # 注入，当前未用；位移/召唤类效果（阶段 C）需要
var units: Array                # 注入，只读
var targeting: Targeting          # 注入：面积集/命中集唯一口径
var resolver: CombatResolver    # 注入：伤害/命中/暴击公式唯一口径
var vfx: BattleVFX              # 注入：治疗飘字等演出
var buff_defs: Dictionary = {}  # buff id -> 定义（阶段 B，main 加载后注入；apply_buff 效果用）
var abilities: AbilityResolver  # 注入（2026-11-14）：技能致死的天赋通报（奇袭/邪恶天才），击杀归属 = 施法者

var _registry: Dictionary = {}  # func id -> Callable，_init 装配


## 效果执行统一上下文：所有效果函数只经 ctx 取上下文，禁止散装参数
class SkillContext:
	extends RefCounted
	var caster: Unit            # 施法者
	var main_target: Variant    # 主目标：Unit（单体/治疗/unit 中心 AOE）或 Vector2i（落点格）
	var foe_team: String        # 施法者的敌方队伍（aoe 不伤友军的判定基准）
	var skill_def: Dictionary   # 技能定义（target 换算等用）


func _init() -> void:
	_registry = {
		"damage": Callable(self, "_fx_damage"),
		"aoe_damage": Callable(self, "_fx_aoe_damage"),
		"heal": Callable(self, "_fx_heal"),
		"aoe_heal": Callable(self, "_fx_aoe_heal"),
		"apply_buff": Callable(self, "_fx_apply_buff"),
		"shield": Callable(self, "_fx_shield"),
		"knockback": Callable(self, "_fx_knockback"),
		"breakthrough": Callable(self, "_fx_breakthrough"),
	}


## 表校验：返回错误信息列表（空 = 通过）。加载时与 test_skills_schema 测试脚本共用。
## 新 schema：type/effects 在 gameplay，target/range/cooldown/mp_cost 在 params
## （枚举合法性另有 AbilityConfig.validate_all 在加载时统一硬校验）。
## 被动技（type=passive）走 unit._apply_passives，不在注册表范围，直接放行。
func validate_skill(def: Dictionary) -> Array:
	var errs: Array = []
	var gp: Dictionary = def.get("gameplay", {})
	if str(gp.get("type", "active")) != "active":
		return errs
	var sid := str(def.get("id", "?"))
	var params: Dictionary = def.get("params", {})
	if not VALID_TARGETS.has(str(params.get("target", ""))):
		errs.append("%s: 未知 target '%s'" % [sid, params.get("target", "")])
	for eff: Variant in gp.get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			errs.append("%s: effects 含非字典项" % sid)
			continue
		var fid := str(eff.get("func", ""))
		if not _registry.has(fid):
			errs.append("%s: 未注册效果 func '%s'" % [sid, fid])
			continue
		match fid:
			"damage", "aoe_damage", "heal", "aoe_heal":
				# 伤害/治疗量化三选一：power 固定值 / atk_scale 攻击系数 / flat_from_caster 取施法者属性
				if not eff.has("power") and not eff.has("atk_scale") and str(eff.get("flat_from_caster", "")) == "":
					errs.append("%s: %s 缺伤害量化（power / atk_scale / flat_from_caster）" % [sid, fid])
			"apply_buff":
				if not eff.has("buff") or not AbilityConfig.BUFF_TO.has(str(eff.get("to", ""))):
					errs.append("%s: apply_buff 缺参数 buff/to" % sid)
			"knockback":
				if str(eff.get("to", "aoe_victims")) != "aoe_victims" and str(eff.get("to", "")) != "target":
					errs.append("%s: knockback 未知 to '%s'" % [sid, eff.get("to", "")])
	return errs


## buff 表校验：返回错误信息列表（空 = 通过）。加载时与 test_buffs 测试脚本共用
## 新 schema：duration/stack/debuff 在 params，modifiers 在 gameplay
func validate_buff(def: Dictionary) -> Array:
	var errs: Array = []
	var bid := str(def.get("id", "?"))
	var params: Dictionary = def.get("params", {})
	if int(params.get("duration", 0)) < 1:
		errs.append("%s: duration 须 ≥ 1" % bid)
	if not AbilityConfig.STACK_MODES.has(str(params.get("stack", "replace"))):
		errs.append("%s: 未知 stack '%s'" % [bid, params.get("stack", "")])
	for m: Variant in def.get("gameplay", {}).get("modifiers", []):
		if typeof(m) != TYPE_DICTIONARY:
			errs.append("%s: modifiers 含非字典项" % bid)
			continue
		if not AbilityConfig.MOD_STATS.has(str(m.get("stat", ""))):
			errs.append("%s: 未知 modifier stat '%s'" % [bid, m.get("stat", "")])
		if not AbilityConfig.MOD_OPS.has(str(m.get("op", "add"))):
			errs.append("%s: 未知 modifier op '%s'" % [bid, m.get("op", "")])
	return errs


## 技能结算入口（async，fire-and-forget 由 main 包装 busy 冻结）：
## 按 effects 列表顺序逐条执行效果——顺序即释放前/后时点语义；未知 func push_error 并跳过，不中断结算链
func execute(caster: Unit, def: Dictionary, target: Variant) -> void:
	var ctx := SkillContext.new()
	ctx.caster = caster
	ctx.main_target = target
	ctx.foe_team = "enemy" if caster.team == "player" else "player"
	ctx.skill_def = def
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		var fn: Callable = _registry.get(str(eff.get("func", "")), Callable())
		if not fn.is_valid():
			push_error("未知技能效果 func: " + str(eff.get("func", "")))
			continue
		await fn.call(ctx, eff)


## 纯评估（公式层，与结算同一组函数）：AI 击杀评估与预估面板共用，禁止另算口径。
## 对所有伤害类效果的 power 求和（与旧 calc_skill_damage 单效果语义等价：列表只有一个伤害效果时结果不变）
func preview_damage(caster: Unit, target: Unit, def: Dictionary) -> int:
	var total := 0
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		if ["damage", "aoe_damage"].has(str(eff.get("func", ""))):
			total += resolver.calc_skill_damage(caster, target, eff)
	return total


## 范围伤害纯评估（2026-11-09 交互改版）：与 _fx_aoe_damage 结算完全同口径——
## 同一 aoe_damage 效果参数 + 同一 falloff 逐目标衰减（衰减顺序 = 命中集遍历顺序），
## 返回与 victims 对齐的伤害数组（无 aoe_damage 效果返回空数组）。
## 悬停血条预览（main._aoe_bar_preview）经此函数取数，预览即结算
func preview_aoe_damage(caster: Unit, victims: Array, def: Dictionary) -> Array:
	var results: Array = []
	var params: Dictionary = {}
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "aoe_damage":
			params = eff
			break
	if params.is_empty():
		return results
	var falloff := float(params.get("falloff", 0.0))
	var first := true
	for u: Unit in victims:
		var dmg := resolver.calc_skill_damage(caster, u, params)
		if not first and falloff > 0.0:
			dmg = int(floor(dmg * (1.0 - falloff)))
		first = false
		results.append(dmg)
	return results


## 首个伤害类效果参数（含 power），无则空字典——AI 评估与预估面板公式层共用（禁止另取 power 字段）
func damage_params_of(def: Dictionary) -> Dictionary:
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and ["damage", "aoe_damage"].has(str(eff.get("func", ""))):
			return eff
	return {}


## 技能伤害类型："magical"（法术，无视防御）/ "physical"（物理，结算防御）/ ""（无伤害效果）
## 取首个伤害类效果的 damage_type（旧数据缺省 physical）；面板标签与公式层共用同一入口
func damage_type_of(def: Dictionary) -> String:
	var params := damage_params_of(def)
	if params.is_empty():
		return ""
	return str(params.get("damage_type", "physical"))


## 首个治疗效果的恢复量，无则 0——预估面板治疗分支与 AI 治疗评估共用
## 量化口径与结算一致：round(攻击 × atk_scale) + power（caster 为空时只能读 power 固定值）
func heal_power_of(def: Dictionary, caster: Unit = null) -> int:
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "heal":
			var amount := int(eff.get("power", 0))
			if caster != null and is_instance_valid(caster):
				amount += int(round(caster.eff_atk() * float(eff.get("atk_scale", 0.0))))
			return amount
	return 0


## 治疗量统一公式：round(攻击 × atk_scale) + power——heal/aoe_heal 结算与 heal_power_of 预估同一口径
static func heal_amount_of(caster: Unit, params: Dictionary) -> int:
	return int(round(caster.eff_atk() * float(params.get("atk_scale", 0.0)))) + int(params.get("power", 0))


## 技能是否含指定效果（func id）
func has_effect(def: Dictionary, fid: String) -> bool:
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == fid:
			return true
	return false


## ---- 效果函数（技能功能枚举实现体；每个函数的参数即表 2 的"参数配置"） ----

## damage：单体伤害（现 kind=damage 平移，行为逐条等价）——
## 命中/暴击独立掷骰 → 伤害 → 停 0.5s → 反击链（counter 参数默认 true；目标够不着 = 无反击）→ 停 0.4s
## 可选参数：buff_if_below + below_ratio —— 命中后目标气血比例 ≤ below_ratio 则施加指定 buff（疑兵之计）
func _fx_damage(ctx: SkillContext, params: Dictionary) -> void:
	var t: Unit = ctx.main_target
	var dmg := resolver.calc_skill_damage(ctx.caster, t, params)
	var hit := resolver.strike(ctx.caster, t, dmg, false)
	await get_tree().create_timer(0.5).timeout
	if bool(params.get("counter", true)) and hit and is_instance_valid(t) and is_instance_valid(ctx.caster):
		var cdmg := resolver.calc_counter(t, ctx.caster)
		if cdmg >= 0:
			resolver.strike(t, ctx.caster, cdmg, true)
			await get_tree().create_timer(0.4).timeout
	_apply_conditional_buff(ctx, t, params)
	if abilities != null:
		abilities.notify_deaths([t, ctx.caster], ctx.caster)  # 天赋死亡通报（技能击杀归属 = 施法者）
	dead_cleanup.emit([t, ctx.caster])


## damage 系可选尾效：buff_if_below —— 目标存活且气血比例 ≤ below_ratio（默认 0.5）时施加指定 buff
func _apply_conditional_buff(ctx: SkillContext, t: Unit, params: Dictionary) -> void:
	var bid := str(params.get("buff_if_below", ""))
	if bid == "" or not is_instance_valid(t) or t.hp <= 0 or t.max_hp <= 0:
		return
	if float(t.hp) / float(t.max_hp) > float(params.get("below_ratio", 0.5)):
		return
	if not buff_defs.has(bid):
		push_error("未知 buff: " + bid + "（技能 " + str(ctx.skill_def.get("id", "?")) + "）")
		return
	var bdef: Dictionary = buff_defs[bid]
	t.add_buff(bdef, ctx.caster.unit_name, ctx.caster)
	vfx.spawn_buff_text(t.position, str(bdef.get("name", bid)), bool(bdef.get("params", {}).get("debuff", false)))
	vfx.flash_status(t, bool(bdef.get("params", {}).get("debuff", false)))
	hp_changed.emit(t)


## aoe_damage：范围伤害（现 kind=aoe 平移，行为逐条等价）——
## 中心格/面积集/命中集走 targeting 统一口径（center_mode_of 换算 + 范围枚举表，footprint 相交即命中、按单位去重）；
## 逐个敌人独立掷命中/暴击，结算与飘字同一帧同步发出，再停 0.3s；不反击、不伤友军
## 可选参数：falloff（0~1）—— 首个目标之后每个目标伤害 ×(1−falloff) 向下取整（突刺：后续敌人 -50%）
func _fx_aoe_damage(ctx: SkillContext, params: Dictionary) -> void:
	var center := targeting.aoe_center_cell(ctx.caster, ctx.skill_def, ctx.main_target)
	var victims := targeting.aoe_victims(ctx.caster, ctx.skill_def, center, ctx.foe_team)
	var falloff := float(params.get("falloff", 0.0))
	# 第一遍只算伤害（含逐个掷命中/暴击），不产生演出
	var results: Array = []
	var first := true
	for u: Unit in victims:
		var dmg := resolver.calc_skill_damage(ctx.caster, u, params)
		if not first and falloff > 0.0:
			dmg = int(floor(dmg * (1.0 - falloff)))
		first = false
		results.append([u, dmg])
	# 第二遍同一帧统一结算 + 飘字（同步弹出）
	for r: Array in results:
		resolver.strike(ctx.caster, r[0], r[1], false)
	await get_tree().create_timer(0.3).timeout
	# 阵亡统一移除（aoe 不触发反击；结算后二次取命中集，与旧 _cast_skill 口径一致）
	var dead: Array = targeting.aoe_victims(ctx.caster, ctx.skill_def, center, ctx.foe_team)
	if abilities != null:
		abilities.notify_deaths(dead, ctx.caster)  # 天赋死亡通报（技能击杀归属 = 施法者）
	dead_cleanup.emit(dead)


## heal：治疗（现 kind=heal 平移，行为逐条等价）——
## 恢复量 = round(攻击 × atk_scale) + power（不超过上限），绿字飘**实际恢复量**（满血目标 +0），0.5s，不触发反击；
## 满血目标照扣 MP/冷却（点选即承诺）由 main 薄编排负责，不在本函数
func _fx_heal(ctx: SkillContext, params: Dictionary) -> void:
	var t: Unit = ctx.main_target
	var before_hp: int = t.hp
	t.heal(heal_amount_of(ctx.caster, params))
	vfx.spawn_heal_text(t.position, t.hp - before_hp)
	hp_changed.emit(t)
	await get_tree().create_timer(0.5).timeout


## aoe_heal：范围治疗——面积口径与 aoe_damage 完全同集（center_mode_of + 面积注册表），
## 治疗落在面积集内的**友军**（caster 同队，含自己；按单位去重），绿字飘实际恢复量
## 治疗量一次算好，所有目标同一帧恢复 + 绿字同步飘出，再停 0.3s
func _fx_aoe_heal(ctx: SkillContext, params: Dictionary) -> void:
	var center := targeting.aoe_center_cell(ctx.caster, ctx.skill_def, ctx.main_target)
	var allies := targeting.aoe_victims(ctx.caster, ctx.skill_def, center, ctx.caster.team)
	var amount := heal_amount_of(ctx.caster, params)
	var healed: Array = []
	for u: Unit in allies:
		if not is_instance_valid(u):
			continue
		var before_hp: int = u.hp
		u.heal(amount)
		healed.append([u, u.hp - before_hp])
	for h: Array in healed:
		vfx.spawn_heal_text(h[0].position, h[1])
		hp_changed.emit(h[0])
	await get_tree().create_timer(0.3).timeout


## shield：获得护盾——护盾值 = power + round(攻击 × atk_scale) + stat 取施法者属性值（"def"=防御，土石/石拒/岩林）
## per_hit=true 时按本技能面积命中敌人数翻倍加成（岩林：每命中 1 个敌人额外触发 1 次）；
## 护盾叠加累计（封顶 = 自身气血上限 100%，add_shield 截断），take_damage 先扣护盾；飘"护盾+N" buff 字
func _fx_shield(ctx: SkillContext, params: Dictionary) -> void:
	var amount := heal_amount_of(ctx.caster, params)  # 同一量化公式：power + 攻击×atk_scale
	match str(params.get("stat", "")):
		"def":
			amount += ctx.caster.eff_def()
		"atk":
			amount += ctx.caster.eff_atk()
	if bool(params.get("per_hit", false)):
		var center := targeting.aoe_center_cell(ctx.caster, ctx.skill_def, ctx.main_target)
		var hits: int = targeting.aoe_victims(ctx.caster, ctx.skill_def, center, ctx.foe_team).size()
		amount *= (1 + hits)
	amount = maxi(0, amount)
	if amount <= 0:
		return
	ctx.caster.add_shield(amount)
	vfx.spawn_buff_text(ctx.caster.position, "护盾+%d" % amount, false)
	vfx.flash_status(ctx.caster, false)
	hp_changed.emit(ctx.caster)
	await get_tree().create_timer(0.3).timeout


## knockback（技能侧）：击退——把目标沿"施法者→目标"主导轴推 distance 格（落点非法则原地不动）；
## to = aoe_victims（默认，按本技能面积命中集全推，巨浪）/ target（只推主目标）
func _fx_knockback(ctx: SkillContext, params: Dictionary) -> void:
	var dist := maxi(1, int(params.get("distance", 1)))
	var targets: Array = []
	if str(params.get("to", "aoe_victims")) == "target":
		if ctx.main_target is Unit:
			targets = [ctx.main_target]
	else:
		var center := targeting.aoe_center_cell(ctx.caster, ctx.skill_def, ctx.main_target)
		targets = targeting.aoe_victims(ctx.caster, ctx.skill_def, center, ctx.foe_team)
	var from := ctx.caster.anchor_cell()
	for t: Unit in targets:
		if not is_instance_valid(t) or t.hp <= 0:
			continue
		var tc := t.anchor_cell()
		var d := tc - from
		var dir := Vector2i(signi(d.x), 0) if absi(d.x) >= absi(d.y) else Vector2i(0, signi(d.y))
		if dir == Vector2i.ZERO:
			continue
		var dest := tc + dir * dist
		if Rules.birth_valid(dest, t.size, board, units):
			t.position = board.grid_to_world(dest)
			t.face_toward(from)
			vfx.spawn_buff_text(t.position, "击退", true)
			await get_tree().create_timer(0.15).timeout


## breakthrough：突破（重骑兵）——沿施法者面向直线 reach 格内找第一个敌方目标：
## 冲到其前一格（落点非法则原地不动）→ 造成 攻击×atk_scale 伤害并击退 distance 格；
## 目标无法被击退（落点非法）则伤害按 alt_scale 计算（突破撞墙加成）
func _fx_breakthrough(ctx: SkillContext, params: Dictionary) -> void:
	var reach := maxi(1, int(params.get("reach", 3)))
	var scale := float(params.get("atk_scale", 1.3))
	var alt_scale := float(params.get("alt_scale", 1.8))
	var kb := maxi(1, int(params.get("distance", 1)))
	var from := ctx.caster.anchor_cell()
	var dir := Targeting.facing_dir_of(ctx.caster)
	var target: Unit = null
	var tcell := Vector2i.ZERO
	var found_at := 0
	for i in range(1, reach + 1):
		var c := from + dir * i
		if not board.is_in_bounds(c):
			break
		var u := Rules.unit_at(c, units)
		if u != null and u != ctx.caster:
			if u.team == ctx.foe_team:
				target = u
				tcell = c
				found_at = i
			break  # 任何单位（含友军）挡路即停
	if target == null:
		return
	# 突进：贴到目标前一格（严格说目标前 distance 反向格——突破语义为贴身，取 found_at-1）
	var dest := from + dir * (found_at - 1)
	if dest != from and Rules.birth_valid(dest, ctx.caster.size, board, units):
		ctx.caster.position = board.grid_to_world(dest)
		ctx.caster.face_toward(tcell)
	# 先判击退可行性：不可击退 → 伤害按 alt_scale
	var push_cell := tcell + dir * kb
	var can_push := Rules.birth_valid(push_cell, target.size, board, units)
	var eff_params := {"power": 0, "atk_scale": scale if can_push else alt_scale}
	var dmg := resolver.calc_skill_damage(ctx.caster, target, eff_params)
	resolver.strike(ctx.caster, target, dmg, false)
	await get_tree().create_timer(0.4).timeout
	if can_push and is_instance_valid(target) and target.hp > 0:
		target.position = board.grid_to_world(push_cell)
		target.face_toward(from)
		vfx.spawn_buff_text(target.position, "击退", true)
	if abilities != null:
		abilities.notify_deaths([target, ctx.caster], ctx.caster)  # 天赋死亡通报（技能击杀归属 = 施法者）
	dead_cleanup.emit([target, ctx.caster])


## apply_buff：施加 buff（阶段 B 落地）——对 ctx 指定对象施加，生效即时（eff_* 下次读取即变）：
## buff = buffs.json 条目 id（缺失 push_error 跳过，不中断结算链）；
## to = self（施法者）/ target（主目标，须为单位）/ aoe_victims（按本次 AOE 中心解析命中集，全部施加）
func _fx_apply_buff(ctx: SkillContext, params: Dictionary) -> void:
	var bid := str(params.get("buff", ""))
	if not buff_defs.has(bid):
		push_error("未知 buff: " + bid + "（技能 " + str(ctx.skill_def.get("id", "?")) + "）")
		return
	var bdef: Dictionary = buff_defs[bid]
	var targets: Array = []
	match str(params.get("to", "target")):
		"self":
			targets = [ctx.caster]
		"target":
			if ctx.main_target is Unit:
				targets = [ctx.main_target]
		"aoe_victims":
			var center := targeting.aoe_center_cell(ctx.caster, ctx.skill_def, ctx.main_target)
			targets = targeting.aoe_victims(ctx.caster, ctx.skill_def, center, ctx.foe_team)
		_:
			push_error("apply_buff 未知 to: " + str(params.get("to", "?")))
	for u: Unit in targets:
		if is_instance_valid(u):
			u.add_buff(bdef, ctx.caster.unit_name, ctx.caster)  # 传施加者：DoT 类 buff 快照其攻击
			# 施加反馈：buff 名飘字 + 增益绿闪/减益紫闪；hp_changed 让底部抽屉 buff 芯片即时刷新
			vfx.spawn_buff_text(u.position, str(bdef.get("name", bid)), bool(bdef.get("params", {}).get("debuff", false)))
			vfx.flash_status(u, bool(bdef.get("params", {}).get("debuff", false)))
			hp_changed.emit(u)
