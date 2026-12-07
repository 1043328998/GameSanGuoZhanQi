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
##   knockback   技能侧击退（to = aoe_victims / target，沿施法者→目标主导轴；可选 friendly_fire 不分敌我）
##   breakthrough 突破突进（沿面向冲刺 + 伤害 + 击退，不可击退则 alt_scale 加成）
##   swap        移形换位（与主目标换站位 + 自疗 power；2026-11-19 框架技能）
##   dash_strike 贯穿突刺（沿面向穿越伤害路径所有单位（不分敌我），停最远可停留空格；2026-11-19 框架技能）
## aoe_damage 可选 friendly_fire=true = 命中集扩为面积集内全部单位（含友军/自身，框架"不分敌我"）

signal dead_cleanup(list: Array)  # 效果致死请求统一清理（main 接到 _remove_dead）
signal hp_changed(u: Unit)        # 治疗等非伤害 HP 变化后刷新面板（main 转 hud）

# 合法 target 取值（目标选择需求，数据驱动替换 6 种硬编码 targeting_mode 分支）
# 枚举单源 = AbilityConfig.TARGETS（docs/能力配置规范.md）
const VALID_TARGETS := AbilityConfig.TARGETS

var board: GridBoard            # 注入，当前未用；位移/召唤类效果（阶段 C）需要
var units: Array                # 注入，只读
var main: Main                  # 注入（2026-11-28 到格触发二期）：位移/突进落点即时查经此回 runner
var targeting: Targeting          # 注入：面积集/命中集唯一口径
var resolver: CombatResolver    # 注入：伤害/命中/暴击公式唯一口径
var vfx: BattleVFX              # 注入：治疗飘字等演出
var buff_defs: Dictionary = {}  # buff id -> 定义（阶段 B，main 加载后注入；apply_buff 效果用）
var abilities: AbilityResolver  # 注入（2026-11-14）：技能致死的天赋通报（奇袭/邪恶天才），击杀归属 = 施法者

var _registry: Dictionary = {}  # func id -> Callable，_init 装配
# ---- 死亡清理延迟（2026-11-20 行动轮次优化）：execute() 结算期间不中途清理死者——
# 同一技能的击杀统一在全部 effects（含击退）结算完后一次清理；延迟窗口内尸体仍占格，
# 击退落点（Rules.birth_valid）自动把尸体格当阻挡，杜绝"被击退单位停进尸体格"重合
var _defer_dead := false          # execute() 结算中 = true（延迟发出）
var _pending_dead: Array = []     # 待清理尸体（Unit，去重）
var _pending_killers: Array = []  # 与 _pending_dead 对齐的击杀归属（天赋通报用）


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
		"swap": Callable(self, "_fx_swap"),
		"dash_strike": Callable(self, "_fx_dash_strike"),
		"def_plus_strike": Callable(self, "_fx_def_plus_strike"),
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
			"def_plus_strike":
				if not eff.has("plus"):
					errs.append("%s: def_plus_strike 缺参数 plus（施法者防御加值）" % sid)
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


## 技能特效锚点（2026-12-05）：attach 口径决定挂载点——target=主目标站位；caster=施法者；
## aoe_center=面积中心格（board 换算世界坐标，无单位可挂挂 main 世界层）；both=施法者+主目标各一份
## （移形换位即时类）。查映射表无该技能条目直接静默返回（fire-and-forget，不阻塞结算链）。
func _schedule_skill_fx(ctx: SkillContext) -> void:
	var sid := str(ctx.skill_def.get("id", ""))
	var entry := SkillVfx.entry(sid)
	if entry.is_empty():
		return
	var attach := String(entry.get("attach", "target"))
	var parent: Node2D = ctx.caster
	var anchor: Vector2 = ctx.caster.position
	match attach:
		"caster":
			pass
		"target":
			if ctx.main_target is Unit and is_instance_valid(ctx.main_target):
				parent = ctx.main_target
				anchor = ctx.main_target.position
		"aoe_center":
			if targeting.is_area_skill(ctx.skill_def):
				var center: Vector2i = targeting.aoe_center_cell(ctx.caster, ctx.skill_def, ctx.main_target)
				anchor = board.grid_to_world(center)
			if main != null:
				parent = main
		"both":
			if main != null:
				parent = main
			if ctx.main_target is Unit and is_instance_valid(ctx.main_target):
				anchor = ctx.main_target.position
	SkillVfx.schedule_skill_fx(ctx.caster, sid, parent, anchor, ctx.caster.action_impact_time("cast"))


## 技能结算入口（async，fire-and-forget 由 main 包装 busy 冻结）：
## 按 effects 列表顺序逐条执行效果——顺序即释放前/后时点语义；未知 func push_error 并跳过，不中断结算链
func execute(caster: Unit, def: Dictionary, target: Variant) -> void:
	var ctx := SkillContext.new()
	ctx.caster = caster
	ctx.main_target = target
	ctx.foe_team = "enemy" if caster.team == "player" else "player"
	ctx.skill_def = def
	_schedule_skill_fx(ctx)  # 技能特效（2026-12-05）：cast 起手同刻调度，触敌帧对齐技能命中帧
	_defer_dead = true  # 死亡清理延迟到 effects 链收尾：击杀在击退等全部效果之后才结算
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		var fn: Callable = _registry.get(str(eff.get("func", "")), Callable())
		if not fn.is_valid():
			push_error("未知技能效果 func: " + str(eff.get("func", "")))
			continue
		await fn.call(ctx, eff)
	_defer_dead = false
	_flush_dead()


## 死亡清理统一出口（效果函数调用）：defer 期间只累计不发出（execute 末尾 _flush_dead 统一发）；
## 非 defer（测试/单效果直调）立即发出——行为与旧版逐效果即时清理等价
func _request_dead(killer: Unit, list: Array) -> void:
	for u: Unit in list:
		if not is_instance_valid(u) or u.hp > 0 or _pending_dead.has(u):
			continue
		_pending_dead.append(u)
		_pending_killers.append(killer)
	if not _defer_dead:
		_flush_dead()


## defer 期满统一发出：按累计顺序逐条天赋通报（notify_deaths 内部按 _death_counted 去重），
## 再一次性 dead_cleanup——同一技能造成的多处死亡同批出列
func _flush_dead() -> void:
	if _pending_dead.is_empty():
		return
	var list := _pending_dead
	var killers := _pending_killers
	_pending_dead = []
	_pending_killers = []
	if abilities != null:
		for i: int in list.size():
			abilities.notify_deaths([list[i]], killers[i])
	dead_cleanup.emit(list)


## 纯评估（公式层，与结算同一组函数）：AI 击杀评估与预估面板共用，禁止另算口径。
## 对所有伤害类效果的 power 求和（与旧 calc_skill_damage 单效果语义等价：列表只有一个伤害效果时结果不变）
func preview_damage(caster: Unit, target: Unit, def: Dictionary) -> int:
	var total := 0
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		if DAMAGE_EFFECT_FUNCS.has(str(eff.get("func", ""))):
			total += effect_damage(caster, target, eff)
	return total


## 伤害类效果 func 全集（damage/aoe_damage 公式技 + def_plus_strike 定点技 + dash_strike 冲刺技）——
## 预估/AI/面板判定"是否伤害技"统一走本表，新增伤害效果 func 必须登记，否则会被当辅助技漏报
const DAMAGE_EFFECT_FUNCS := ["damage", "aoe_damage", "def_plus_strike", "dash_strike"]


## 单体指向伤害效果判定（damage/def_plus_strike——结算可被护卫承伤的单体技口径；aoe_damage/dash_strike 为范围/路径技，不吃护卫）
func has_direct_damage(def: Dictionary) -> bool:
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and ["damage", "def_plus_strike"].has(str(eff.get("func", ""))):
			return true
	return false


## 单个伤害类效果的伤害纯评估（预估=结算同口径）：damage/aoe_damage 走 calc_skill_damage 公式；
## def_plus_strike（先登）为定点伤害 eff_def()+plus——不减目标防御、不吃技能加成、不再行动减半（同 _fx_def_plus_strike）
func effect_damage(caster: Unit, target: Unit, eff: Dictionary) -> int:
	if str(eff.get("func", "")) == "def_plus_strike":
		return maxi(0, caster.eff_def() + int(eff.get("plus", 2)))
	return resolver.calc_skill_damage(caster, target, eff)


## 单体指向技伤害纯评估（预估面板右卡用）：逐伤害类效果求和（公式同 preview_damage），
## 无任何伤害类效果返回 -1——调用方据此走"无伤害"辅助技分支（先登 def_plus_strike 曾因此漏报成"无伤害"）
func preview_unit_damage(caster: Unit, target: Unit, def: Dictionary) -> int:
	var total := -1
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		if DAMAGE_EFFECT_FUNCS.has(str(eff.get("func", ""))):
			total = maxi(0, total) + effect_damage(caster, target, eff)
	return total


## 范围伤害纯评估（2026-11-09 交互改版）：与 _fx_aoe_damage 结算完全同口径——
## 同一 aoe_damage 效果参数 + 同一 falloff 逐目标衰减（衰减顺序 = 命中集遍历顺序），
## 返回与 victims 对齐的伤害数组（无 aoe_damage 效果返回空数组）。
## dash_strike（突破）量化参数与 aoe_damage 同构，同走本函数取数（2026-11-19 预览接线）。
## 悬停血条预览（main._aoe_bar_preview）经此函数取数，预览即结算
func preview_aoe_damage(caster: Unit, victims: Array, def: Dictionary) -> Array:
	var results: Array = []
	var params: Dictionary = {}
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and ["aoe_damage", "dash_strike"].has(str(eff.get("func", ""))):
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
			if str(eff.get("flat_from_caster", "")) == "mp_spent":
				# 预估口径：施法前当前 MP = 即将消耗的全部（紧急补给）
				return caster.mp if (caster != null and is_instance_valid(caster)) else 0
			var amount := int(eff.get("power", 0))
			if caster != null and is_instance_valid(caster):
				amount += int(round(caster.eff_atk() * float(eff.get("atk_scale", 0.0))))
			return amount
	return 0


## 治疗量统一公式：round(攻击 × atk_scale) + power——heal/aoe_heal 结算与 heal_power_of 预估同一口径；
## flat_from_caster "mp_spent"（紧急补给）= 本次施法消耗的全部 MP（_cast_skill 先写入 caster.mp_spent_this_cast 再扣蓝）
static func heal_amount_of(caster: Unit, params: Dictionary) -> int:
	if str(params.get("flat_from_caster", "")) == "mp_spent":
		return caster.mp_spent_this_cast
	return int(round(caster.eff_atk() * float(params.get("atk_scale", 0.0)))) + int(params.get("power", 0))


## 技能是否含指定效果（func id）
func has_effect(def: Dictionary, fid: String) -> bool:
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == fid:
			return true
	return false


## ---- 效果函数（技能功能枚举实现体；每个函数的参数即表 2 的"参数配置"） ----

## 打击型技能判定（打击感 2026-12-05）：effects 含伤害类 fx → 施法方吟唱叠 cast_strike 形变档——
## 口径与下方效果函数注册表同源（新增伤害类 fx 必须加入本集合，否则该技施法方无形变）；
## 治疗/护盾/击退/位移/buff/换位等非 HP 伤害 fx 不进入，吟唱保持无形变原状
static func fx_deals_damage(def: Dictionary) -> bool:
	const DAMAGE_FX := ["damage", "aoe_damage", "dash_strike", "def_plus_strike", "breakthrough"]
	for eff: Dictionary in def.get("gameplay", {}).get("effects", []):
		if DAMAGE_FX.has(str(eff.get("func", ""))):
			return true
	return false


## 技能释放时点等待（打击感 2026-12-03）：等施法动画命中帧再结算伤害——吟唱（cast 由
## main._cast_skill 在 execute 前已播）到"释放"的时差补在这里，顿帧/震屏/白闪冻在技能命中瞬间
## （与普攻"先出手后结算"同一口径）。等待期施法者失效返回 false（调用方跳过伤害结算）
func _await_release_timing(caster: Unit) -> bool:
	await get_tree().create_timer(caster.action_impact_time("cast")).timeout
	return is_instance_valid(caster)

## def_plus_strike：先登（2026-11-20 框架技能）——对目标造成【施法者防御 + plus】点伤害（定点伤害，
## 不再减目标防御，同旧席卷口径），并沿施法者→目标主导轴击退 knock_distance 格（逐格后退，停在最后
## 合法格）；击退被阻挡（一格都退不了）时对目标施加 blocked_buff（脱力）1 回合。
## 承伤与反击同 _fx_damage 口径：单体技能可被护卫承伤（伤害为定点值，承伤不改变数值）、承伤后护卫反击、
## 击退作用于原目标站位（承伤不转移击退）、列阵免疫击退
func _fx_def_plus_strike(ctx: SkillContext, params: Dictionary) -> void:
	var t: Unit = ctx.main_target
	if not (t is Unit) or not is_instance_valid(t) or t.hp <= 0:
		return
	var dmg := ctx.caster.eff_def() + int(params.get("plus", 2))
	var victim := t
	var guarded := false
	if dmg > 0 and abilities != null:
		var g: Unit = abilities.guard_for(t)
		if g != t:
			victim = g
			guarded = true
	var hit := false
	if await _await_release_timing(ctx.caster) and is_instance_valid(victim):
		hit = resolver.strike(ctx.caster, victim, dmg, false, guarded)
	await get_tree().create_timer(0.5).timeout
	if hit and is_instance_valid(victim) and is_instance_valid(ctx.caster):
		var cdmg := resolver.calc_counter(victim, ctx.caster)
		if cdmg >= 0:
			await resolver.strike_at_impact(victim, ctx.caster, cdmg, true)  # 反击同普攻命中帧口径
			if abilities != null and is_instance_valid(victim) and is_instance_valid(ctx.caster):
				abilities.apply_counter_knockback(victim, ctx.caster)  # 反击强化（胡敌）：反击后击退施法者
			await get_tree().create_timer(0.4).timeout
	if hit and is_instance_valid(t) and t.hp > 0 and not t.has_buff_flag("knockback_immune"):
		var dist := maxi(1, int(params.get("knock_distance", 1)))
		var from := ctx.caster.anchor_cell()
		var tc := t.anchor_cell()
		var d := tc - from
		var dir := Vector2i(signi(d.x), 0) if absi(d.x) >= absi(d.y) else Vector2i(0, signi(d.y))
		if dir != Vector2i.ZERO:
			var dest := tc
			for i: int in dist:
				var nxt: Vector2i = dest + dir
				if not Rules.birth_valid(nxt, t.size, board, units):
					break
				dest = nxt
			if dest != tc:
				t.position = board.grid_to_world(dest)
				t.face_toward(from)
				vfx.spawn_buff_text(t.position, "击退", true)
				if main != null and main.event_runner != null:
					main.event_runner.notify_unit_settled(t)  # 到格触发（拍板⑦）：只入队，播放在 _finish_action 的 drain
			else:
				# 击退被阻挡：伤害照算、击退中止（默认规则页）——施加脱力
				var bid := str(params.get("blocked_buff", ""))
				if bid != "" and buff_defs.has(bid):
					var bdef: Dictionary = buff_defs[bid]
					t.add_buff(bdef, ctx.caster.unit_name, ctx.caster)
					vfx.spawn_buff_text(t.position, str(bdef.get("name", bid)), true)
					vfx.flash_status(t, true)
					hp_changed.emit(t)
	_request_dead(ctx.caster, [t, victim, ctx.caster])


## damage：单体伤害（现 kind=damage 平移，行为逐条等价）——
## 命中/暴击独立掷骰 → 伤害 → 停 0.5s → 反击链（counter 参数默认 true；目标够不着 = 无反击）→ 停 0.4s
## 可选参数：buff_if_below + below_ratio —— 命中后目标气血比例 ≤ below_ratio 则施加指定 buff（疑兵之计）
func _fx_damage(ctx: SkillContext, params: Dictionary) -> void:
	var t: Unit = ctx.main_target
	var dmg := resolver.calc_skill_damage(ctx.caster, t, params)
	# 护卫（2026-11-19 框架裁定）：单体技能可被护卫承伤（范围技能不可），按护卫自身防御重算，
	# 仅在实际伤害 > 0 时触发；承伤后由护卫（若够得着）反击
	var victim := t
	var guarded := false
	if dmg > 0 and abilities != null:
		var g: Unit = abilities.guard_for(t)
		if g != t:
			victim = g
			guarded = true
			dmg = resolver.calc_skill_damage(ctx.caster, victim, params)
	var hit := false
	if await _await_release_timing(ctx.caster) and is_instance_valid(victim):
		hit = resolver.strike(ctx.caster, victim, dmg, false, guarded)  # 释放时点：施法命中帧（见 _await_release_timing）
	await get_tree().create_timer(0.5).timeout
	if bool(params.get("counter", true)) and hit and is_instance_valid(victim) and is_instance_valid(ctx.caster):
		var cdmg := resolver.calc_counter(victim, ctx.caster)
		if cdmg >= 0:
			await resolver.strike_at_impact(victim, ctx.caster, cdmg, true)  # 反击同普攻命中帧口径
			if abilities != null and is_instance_valid(victim) and is_instance_valid(ctx.caster):
				abilities.apply_counter_knockback(victim, ctx.caster)  # 反击强化（胡敌）：反击后击退施法者
			await get_tree().create_timer(0.4).timeout
	if abilities != null and hit:
		await abilities.on_skill_landed(ctx.caster, t)  # 剑卫/大内近卫"使用技能后"追击（followup_lowest）
	_apply_conditional_buff(ctx, t, params)
	_request_dead(ctx.caster, [t, victim, ctx.caster])  # 天赋死亡通报 + 清理（技能击杀归属 = 施法者；execute defer 期累计）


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
	# friendly_fire（2026-11-19 框架"不分敌我"）：命中集扩为面积集内全部单位（含友军与自身），
	# 缺省 false = 只命中敌方（旧行为不变）
	var victims: Array = []
	if bool(params.get("friendly_fire", false)):
		var area := targeting.aoe_area_cells(ctx.caster, ctx.skill_def, center)
		var except_self := bool(params.get("except_self", false))  # 斩马：不分敌我但不含自身
		for u: Unit in units:
			if not is_instance_valid(u) or u.hp <= 0:
				continue
			if except_self and u == ctx.caster:
				continue
			for f: Vector2i in u.footprint_cells():
				if area.has(f):
					victims.append(u)
					break
	else:
		victims = targeting.aoe_victims(ctx.caster, ctx.skill_def, center, ctx.foe_team)
	var falloff := float(params.get("falloff", 0.0))
	# falloff_flat（2026-11-20 对穿）：对越靠后的命中单位每单位固定减伤 N（最低 0），与 falloff 互斥使用
	var falloff_flat := int(params.get("falloff_flat", 0))
	# 第一遍只算伤害（含逐个掷命中/暴击），不产生演出
	var results: Array = []
	var first := true
	for u: Unit in victims:
		var dmg := resolver.calc_skill_damage(ctx.caster, u, params)
		if not first and falloff > 0.0:
			dmg = int(floor(dmg * (1.0 - falloff)))
		if not first and falloff_flat > 0:
			dmg = maxi(0, dmg - falloff_flat)
		first = false
		results.append([u, dmg])
	# 第二遍：等施法命中帧（吟唱到位）后同一帧统一结算 + 飘字（同步弹出）——
	# 顿帧/震屏冻在技能命中瞬间，与普攻先出手后结算同口径（打击感 2026-12-03）
	await _await_release_timing(ctx.caster)
	for r: Array in results:
		resolver.strike(ctx.caster, r[0], r[1], false)
	if abilities != null and not results.is_empty():
		await abilities.on_skill_landed(ctx.caster, ctx.main_target if ctx.main_target is Unit else null)  # 斩马等"使用技能后"追击
	await get_tree().create_timer(0.3).timeout
	# 阵亡统一移除（aoe 不触发反击）；friendly_fire 时友军伤亡同在本列表清理（dead_cleanup 只清 hp<=0）；
	# execute defer 期仅累计——击退等后续效果结算时死者仍占格（落点判定自动绕开尸体格）
	_request_dead(ctx.caster, victims)


## heal：治疗（现 kind=heal 平移，行为逐条等价）——
## 恢复量 = round(攻击 × atk_scale) + power（不超过上限），绿字飘**实际恢复量**（满血目标 +0），0.5s，不触发反击；
## 满血目标照扣 MP/冷却（点选即承诺）由 main 薄编排负责，不在本函数
func _fx_heal(ctx: SkillContext, params: Dictionary) -> void:
	# self 目标的单体治疗技（紧急补给）走 skill_aoe_self 通道，main_target 传入 null——此时治疗施法者自身
	var t: Unit = ctx.main_target if ctx.main_target is Unit and is_instance_valid(ctx.main_target) else ctx.caster
	var before_hp: int = t.hp
	t.heal(heal_amount_of(ctx.caster, params))
	vfx.spawn_heal_text(t.position, t.hp - before_hp)
	vfx.flash_heal(t)  # 治疗完成闪烁：明确"治疗落在谁身上"（满血 +0 也有完成反馈）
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
		vfx.flash_heal(h[0])  # 治疗完成闪烁：面积治疗逐目标同帧确认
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


## knockback（技能侧）：击退——把目标沿"施法者→目标"主导轴推 distance 格（逐格后退，停在最后合法格）；
## to = aoe_victims（默认，按本技能面积命中集全推，巨浪）/ target（只推主目标）；
## friendly_fire=true（配合同技能 aoe_damage 的"不分敌我"）时命中集扩为面积集内全部单位（含友军），
## except_self=true 时含友军但不含施法者自身
## 同批击退"同时结算"语义（2026-11-20 行动轮次优化裁定）：
##   1. 本次结算被打死的单位（hp<=0、待 execute 收尾统一清理）**照常参与击退**——先击退、后结算死亡，
##      死亡动画在击退落点播放；只跳过 dying 尸体（更早的击杀，正在播死亡动画，原地不动）；
##   2. 全部目标按"离施法者远者优先"依次后退（多米诺序）：后排先退腾出格子，前排再跟进——
##      无人被队友原位卡死；若后排被墙挡住不动，前排撞到它照常规逐格后退停下；
##   3. 落点判定排除被退者自身 footprint（Rules.birth_valid 无自排除口径，大单位 otherwise 一格都退不了）
func _fx_knockback(ctx: SkillContext, params: Dictionary) -> void:
	var dist := maxi(1, int(params.get("distance", 1)))
	# 目标集 = 面积命中口径但不滤 hp<=0（死者照退）；只排 dying 尸体
	var targets: Array = []
	if str(params.get("to", "aoe_victims")) == "target":
		if ctx.main_target is Unit:
			targets = [ctx.main_target]
	else:
		# friendly_fire（同 aoe_damage 口径，框架"不分敌我"）：命中集扩为面积集内全部单位（含友军），
		# 缺省 false = 只推敌方；except_self=true 时不含施法者自身
		var friendly_fire := bool(params.get("friendly_fire", false))
		var except_self := bool(params.get("except_self", false))
		var center := targeting.aoe_center_cell(ctx.caster, ctx.skill_def, ctx.main_target)
		var area := targeting.aoe_area_cells(ctx.caster, ctx.skill_def, center)
		for u: Unit in units:
			if not is_instance_valid(u) or u.dying:
				continue
			if friendly_fire:
				if except_self and u == ctx.caster:
					continue
			elif u.team != ctx.foe_team:
				continue
			for f: Vector2i in u.footprint_cells():
				if area.has(f):
					targets.append(u)
					break
	var from := ctx.caster.anchor_cell()
	targets.sort_custom(func(a: Unit, b: Unit) -> bool:  # 远者先退（多米诺序）
		return Rules.unit_distance(ctx.caster, a) > Rules.unit_distance(ctx.caster, b))
	for t: Unit in targets:
		if not is_instance_valid(t) or t.dying:
			continue
		if t.has_buff_flag("knockback_immune"):  # 列阵（2026-11-20 框架）：无法被击退
			continue
		var tc := t.anchor_cell()
		var d := tc - from
		var dir := Vector2i(signi(d.x), 0) if absi(d.x) >= absi(d.y) else Vector2i(0, signi(d.y))
		if dir == Vector2i.ZERO:
			continue
		# 占位集排除自身（含多格 footprint）：落点判定只看"别人"占没占
		var occupied := {}
		for o: Unit in units:
			if not is_instance_valid(o) or o == t:
				continue
			for f: Vector2i in o.footprint_cells():
				occupied[f] = true
		var dest := tc
		for i: int in dist:
			var nxt: Vector2i = dest + dir
			var ok := board.is_in_bounds(nxt)
			if ok:
				for dy in range(t.size):
					for dx in range(t.size):
						var c: Vector2i = Vector2i(nxt.x + dx, nxt.y + dy)
						if not board.is_in_bounds(c) or not board.can_stay(c, t.size) or occupied.has(c):
							ok = false
							break
					if not ok:
						break
			if not ok:
				break
			dest = nxt
		if dest != tc:
			t.position = board.grid_to_world(dest)
			# 被击退不转向（框架裁定）：面向保持击退前原状——既面向施法者也不强制，
			# 斜向/竖向击退时 face_toward 的 dominant-axis 会让受害者"看向逃命方向"，观感错误
			vfx.spawn_buff_text(t.position, "击退", true)
			if main != null and main.event_runner != null:
				main.event_runner.notify_unit_settled(t)  # 到格触发（拍板⑦）：只入队，播放在 _finish_action 的 drain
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
		if u != null and u != ctx.caster and u.hp > 0:  # 尸体（阵亡演出中）不当突破目标，但照常识挡路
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
		if main != null and main.event_runner != null:
			main.event_runner.notify_unit_settled(ctx.caster)  # 到格触发（拍板⑦）：突进落点，只入队
	# 先判击退可行性：不可击退 → 伤害按 alt_scale
	var push_cell := tcell + dir * kb
	var can_push := Rules.birth_valid(push_cell, target.size, board, units)
	var eff_params := {"power": 0, "atk_scale": scale if can_push else alt_scale}
	var dmg := resolver.calc_skill_damage(ctx.caster, target, eff_params)
	if await _await_release_timing(ctx.caster) and is_instance_valid(target):
		resolver.strike(ctx.caster, target, dmg, false)  # 释放时点：施法命中帧（冲击与吟唱到位同拍）
	await get_tree().create_timer(0.4).timeout
	if can_push and is_instance_valid(target) and target.hp > 0:
		target.position = board.grid_to_world(push_cell)
		# 同 _fx_knockback：被击退不转向，面向保持原状
		vfx.spawn_buff_text(target.position, "击退", true)
		if main != null and main.event_runner != null:
			main.event_runner.notify_unit_settled(target)  # 到格触发（拍板⑦）：突破击退落点，只入队
	_request_dead(ctx.caster, [target, ctx.caster])  # 天赋死亡通报 + 清理（execute defer 期累计）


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


## swap（移形换位，2026-11-19 框架技能）：与主目标（敌方/友方任一，target=unit_any）交换站位，
## 并恢复自身 power 点 HP（设计"恢复2点"，power=2）；双方须为 1×1（大体型站位交换语义未定，越界 push_error 跳过）；
## 换位无伤害、不触发反击、不触发承伤
func _fx_swap(ctx: SkillContext, params: Dictionary) -> void:
	var t: Unit = ctx.main_target
	if not (t is Unit) or not is_instance_valid(t) or t.hp <= 0:
		return
	if ctx.caster.size != 1 or t.size != 1:
		push_error("swap：仅支持 1×1 单位换位（%s ↔ %s）" % [ctx.caster.unit_name, t.unit_name])
		return
	var a := ctx.caster.position
	ctx.caster.position = t.position
	t.position = a
	ctx.caster.face_toward(board.world_to_grid(ctx.caster.position))  # face_toward 同格零转向，安全
	t.face_toward(board.world_to_grid(t.position))
	if main != null and main.event_runner != null:
		# 到格触发（拍板⑦）：换位双方落点，只入队，播放在 _finish_action 的 drain
		main.event_runner.notify_unit_settled(ctx.caster)
		main.event_runner.notify_unit_settled(t)
	var heal := int(params.get("power", 0))
	if heal > 0:
		var before_hp: int = ctx.caster.hp
		ctx.caster.heal(heal)
		vfx.spawn_heal_text(ctx.caster.position, ctx.caster.hp - before_hp)
	vfx.spawn_buff_text(ctx.caster.position, "换位", false)
	vfx.spawn_buff_text(t.position, "换位", true)
	hp_changed.emit(ctx.caster)
	await get_tree().create_timer(0.3).timeout


## dash_strike（突破，2026-11-19 框架技能）：沿面向突刺 reach 格——路径上每一格的**所有单位**
## （不分敌我，含友军，不含自身）受到 攻击×atk_scale + power 伤害（结算防御，不反击）；
## 施法者穿越到路径上**最远的可停留空格**：占用格只被穿越不停留——落点从 reach 格起由远及近回退，
## 第一个"无占用且 birth_valid（界内/可停留/无占用）"的格即落点；全程无空格则原地不动；
## 无击退（与兵种/技能侧 knockback 效果独立，可叠加配置）。
## 预览口径同走 targeting.area_cells_of（dash_strike → line(reach)）+ preview_aoe_damage，禁止另算
func _fx_dash_strike(ctx: SkillContext, params: Dictionary) -> void:
	var reach := maxi(1, int(params.get("reach", 5)))
	var from := ctx.caster.anchor_cell()
	var dir := Targeting.facing_dir_of(ctx.caster)
	var path: Array = []       # 穿越格（空格与有单位格都可能在内）
	var cur := from
	for i in range(reach):
		var c: Vector2i = cur + dir
		if not board.is_in_bounds(c):
			break
		path.append(c)
		cur = c
	# 落点 = 路径最远可停留空格（2026-11-19 修复"首格有敌即阻挡"：占用格只穿越、由远及近取最远合法格；
	# 旧实现仅认"最后一个空格"，birth_valid 失败即整段不移动，表现为被首个敌人原地阻挡）
	var land_cell := from
	for i in range(path.size() - 1, -1, -1):
		var c: Vector2i = path[i]
		if Rules.birth_valid(c, ctx.caster.size, board, units):
			land_cell = c
			break
	if land_cell != from:
		ctx.caster.position = board.grid_to_world(land_cell)
		ctx.caster.face_toward(land_cell + dir)  # 面向突刺方向
		if main != null and main.event_runner != null:
			main.event_runner.notify_unit_settled(ctx.caster)  # 到格触发（拍板⑦）：突刺停点，只入队
	var results: Array = []
	var seen := {}
	for p: Vector2i in path:
		var u := Rules.unit_at(p, units)
		if u == null or u == ctx.caster or u.hp <= 0 or seen.has(u):  # 尸体不结算伤害（仍占格，落点回退已绕开）
			continue
		seen[u] = true  # 大体型跨多格只结算一次
		var dmg := resolver.calc_skill_damage(ctx.caster, u, params)
		results.append([u, dmg])
	# 命中帧后统一结算（与 aoe_damage 同口径：施法吟唱到位 → 同一帧全部 strike → 顿帧/震屏）
	await _await_release_timing(ctx.caster)
	for r: Array in results:
		if is_instance_valid(r[0]):
			resolver.strike(ctx.caster, r[0], r[1], false)
	await get_tree().create_timer(0.3).timeout
	var victims: Array = []
	for r: Array in results:
		if is_instance_valid(r[0]):
			victims.append(r[0])
	_request_dead(ctx.caster, victims)  # 天赋死亡通报 + 清理（execute defer 期累计）
