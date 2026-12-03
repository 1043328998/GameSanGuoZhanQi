class_name AbilityResolver
extends Node
## 天赋结算器（2026-11-07 单源改造：abilities.json 退役，兵种能力统一为天赋；
## 2026-11-08 成长线改造：兵种不再携带天赋引用——角色固有天赋在出厂时并入 unit.talents，
## 2026-11-21 天赋/被动技能分归属：本类统一经 _passive_entries 合并视图取条目（结算层唯一入口））：
##
## 条目来源（定义都在 ability-db/talents.json，kind 字段区分条目归属，载体两个容器）：
##   固有天赋 unit.talents = 角色档案 characters.json 的 talents 字段 + 成长线 growth.json 生效曲线档位
##     （unit_factory.collect_growth 按等级收集）；运行时只增不减，后续功能不可替换/移除
##   被动技能 unit.passives = 后天获得、可增删（装备/技能书等后续功能唯一写入方；当前恒为空字典）
##
## 载体两类（gameplay 字段，取参统一经 AbilityConfig.effective(entry, rank) 投影）：
##   条件/行动类（狙击/冲锋/反骑/再行动/再移动）= gameplay.type 显式分支（下方 match）；
##   触发类（护卫/追击/击退/溅射）= gameplay.effects 效果枚举，表驱动注册表；
##   2026-12-02 职业底层规则移除：classes.json "effects" 挂载点退役，原职业触发效果全量迁入
##   talents.json（guard/guard_xiandeng/followup_strike/raid_knockback/raid_knockback_sunder），
##   经角色档案 characters.json 授予并入 unit.talents——注册表仍是这类逻辑唯一实现处；结算/预估/AI 共用同一入口，禁止另算口径。
##
## 效果 func 一览（规范 = docs/能力配置规范.md）：
##   {"func": "guard",          "radius": 1}        护卫：radius 格内友军被普攻时代为承受（按已算伤害原值转移）
##   {"func": "followup_damage","fixed": 2}         追击：普攻命中后追加 fixed 点固定伤害
##   {"func": "splash_damage", "fixed": 1, "radius": 1}  溅射：命中后对承伤者周围一圈所有单位追加 fixed 点固伤（含敌我）
##   {"func": "knockback",     "distance": 1, "threshold": 4}  击退：承伤者沿攻击方向退 distance 格（threshold>0 要求攻方本行动段移动 ≥ threshold 格；落点非法则无效）
##
## 条件/行动类 type 一览（gameplay.type；取参经 AbilityConfig.effective）：
##   no_move_atk / charge / charge_per_step / anti_cavalry / re_action / bonus_move（见各函数注释）
##   full_hp_skill_dmg {"bonus":n}  谋划/策术：气血 ≥100% 时技能伤害 +n（skill_damage_bonus，calc_skill_damage 调用）
##   debuff_bonus {"per":1,"cap":5}  咒法：攻击/技能时目标每带 1 个减益伤害 +per（上限 cap；attack_bonus 与 skill_damage_bonus 共用）
##   end_action_heal {"radius":1,"scale":0.1}  医师支援：行动结束恢复 radius 格内友方（含自身）scale×上限 的生命（main.action_end_upkeep 调用）
##   evil_genius {"per":1,"cap":10}  邪恶天才：击杀归属/友方死亡堆叠攻击（notify_deaths 计数，attack/skill_damage_bonus 吃堆叠）
##   exotic_arrow {"bonus":3}  异域之箭：目标不在十字直线 → 攻击+bonus；在十字直线 → 触发 cross_only 击退（gameplay.effects）
##   post_skill_heal {"radius":5,"scale":0.5}  医药世家：释放技能后治疗半径内气血比例最低友方 攻击×scale（main._cast_skill 调用）
##   kill_re_action {"cooldown":2}  奇袭：造成击杀后再行动（notify_deaths 置 raid_grant_pending，main._finish_action 授予）
##   swap_position {"radius":2}  异界来者：行动结束可与菱形2格内 1×1 单位换位（main 交互层驱动，has_swap/swap_candidates）
## 特殊（无 type，仅 effects/结构字段）：
##   undaunted 含不畏死：effects 含 guard（护卫）+ death_save_scale（免死恢复比例，init_unit_talent_state 投影到 unit.death_save_scale）
##
## 能力宣告/预告明细（2026-11-21 框架）：
##   触发时点分攻击前/攻击后——攻击前触发的条件天赋（奔袭/蓄势/反骑主动部分等）在普攻正手出手前
##   宣告（金色横幅），攻击后触发的（追击/溅射/击退/千里奔袭回血等）在命中后、效果结算前宣告；
##   伤害预告面板展示命中加成明细（+1 奔袭），判定与结算同走 attack_bonus_entries / skill_bonus_entries，
##   预估=结算零漂移；每次攻击独立判定（moved_cells 实时读取）。

signal hp_changed(u: Unit)       # 追加伤害后刷新面板（main 接 hud.refresh_panel_if_showing）
signal dead_cleanup(list: Array) # 追加伤害致死统一清理（main 接 _remove_dead）

var board: GridBoard            # 注入：击退落位校验用
var units: Array                # 注入：护卫/溅射的目标扫描
var vfx: BattleVFX              # 注入：能力飘字演出
var main: Main                  # 注入（2026-11-28 到格触发二期）：击退落点即时查经此回 runner
var talent_defs: Dictionary = {} # 注入：ability-db 天赋目录（unit.talents 的 id 都在此解析）
var buff_defs: Dictionary = {}  # 注入：ability-db 状态目录（威压施加碎甲/击退被阻挡施加碎甲用，2026-11-29）

var _registry: Dictionary = {}  # func id -> Callable，_init 装配


## 能力结算统一上下文：所有效果函数只经 ctx 取上下文，禁止散装参数
class AbilityContext:
	extends RefCounted
	var attacker: Unit      # 攻击方
	var target: Unit        # 原目标（点选对象）
	var victim: Unit        # 实际承伤者（护卫代伤后 != target）
	var landed: bool        # 正手是否命中


func _init() -> void:
	_registry = {
		"followup_damage": Callable(self, "_fx_followup_damage"),
		"followup_lowest": Callable(self, "_fx_followup_lowest"),
		"splash_damage": Callable(self, "_fx_splash_damage"),
		"knockback": Callable(self, "_fx_knockback"),
	}
	# 注意：guard 不在注册表——它参与「谁承伤」的判定（guard_for/guard_radius），不是命中后效果


## 单位的触发类效果列表（unit.talents 固有天赋 + unit.passives 被动技能的生效定义 effects 合并，
## 按 rank 取参数；无挂载 = 空数组）。2026-12-02 起唯一来源 = 天赋表（classes.json effects 已退役）
func _effects_of(u: Unit) -> Array:
	if u == null or not is_instance_valid(u):
		return []
	var out: Array = []
	var entries := _passive_entries(u)
	for tid: Variant in entries:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		for eff: Variant in AbilityConfig.effective(tdef, int(entries[tid])).get("effects", []):
			out.append(eff)
	return out


## 单位全部被动生效条目（合并视图）：unit.talents（固有天赋）+ unit.passives（后天被动技能），
## 定义同查 talent_defs（ability-db/talents.json，kind 字段区分条目归属）；同 id 跨容器 rank 取高（升级语义）。
## 结算/预估/AI 统一唯一入口——归属在载体层分开（talents 只增不减 / passives 可增删），效果在结算层合一。
func _passive_entries(u: Unit) -> Dictionary:
	var out := {}
	if u == null or not is_instance_valid(u):
		return out
	for src: Variant in [u.talents, u.passives]:
		for tid: Variant in src:
			var k := str(tid)
			out[k] = maxi(int(out.get(k, 0)), int(src[tid]))
	return out


# ---- 条件/行动类天赋（unit.talents 多条目分支；第二期迁入条件 buff 体系）----

## 单位生效中的条件/行动类天赋列表（出厂时角色固有 + 成长线授予已并入 unit.talents，
## 后天被动技能在 unit.passives；按 rank 取参）；显示类天赋（无 type）不参与本列表——它们只经 collect_talents 走面板展示
func defs_of(u: Unit) -> Array:
	if u == null or not is_instance_valid(u):
		return []
	var out: Array = []
	var entries := _passive_entries(u)
	for tid: Variant in entries:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		if not tdef.is_empty():
			var eff_def := AbilityConfig.effective(tdef, int(entries[tid]))
			if str(eff_def.get("type", "")) != "":
				out.append(eff_def)
	return out


## 单位的第一个生效天赋定义（无则空字典）——单条口径保留给外部调用方；多条场景请用 defs_of
func def_of(u: Unit) -> Dictionary:
	var ds := defs_of(u)
	return ds[0] if not ds.is_empty() else {}


## 主动攻击加成明细（2026-11-21 能力宣告/预告明细共用判定）：逐条判定攻击前触发的条件天赋，
## 返回命中条目 [{name, bonus}]（未命中不进列表）。attack_bonus（求和）与伤害预告（展示）同走本明细，
## 预估=结算零漂移；每次攻击独立判定（moved_cells 按行动段累计：回合开始复位、再行动授予时清零，
## 攻击前不消耗；即每次"移动+攻击"行为单独判定，不继承上一段移动）。
func attack_bonus_entries(attacker: Unit, target: Unit) -> Array:
	var out: Array = []
	for d: Dictionary in defs_of(attacker):
		var bonus := 0
		match str(d.get("type", "")):
			"no_move_atk":
				if attacker.moved_cells == 0:
					bonus += int(d.get("bonus", 0))
			"charge":
				if attacker.moved_cells >= int(d.get("threshold", 0)):
					bonus += int(d.get("bonus", 0))
			"charge_per_step":
				bonus += mini(attacker.moved_cells, int(d.get("cap", 0))) * int(d.get("bonus_per_step", 0))
			"anti_cavalry":
				if _is_cavalry(target, d):
					bonus += int(d.get("cavalry_bonus", 0))
			"debuff_bonus":
				bonus += mini(target.count_debuffs(), int(d.get("cap", 5))) * int(d.get("per", 1))
			"evil_genius":
				bonus += attacker.evil_genius_stacks  # 堆叠即攻击（预估/结算同走本函数）
			"exotic_arrow":
				if not _on_cross_line(attacker, target):  # 目标在十字直线 → 击退（effects 侧），不在 → +bonus
					bonus += int(d.get("bonus", 0))
		if bonus > 0:
			out.append({"name": str(d.get("name", "")), "bonus": bonus})
	return out


## 主动攻击加成（普攻与预估/AI 共用；calc_damage 内调用）：
## no_move_atk + charge / charge_per_step + anti_cavalry 对骑兵的主动攻击部分 + debuff_bonus 咒法，逐条求和。
## 明细判定见 attack_bonus_entries——本函数只求和，禁止另写分支（防口径漂移）
func attack_bonus(attacker: Unit, target: Unit) -> int:
	var bonus := 0
	for e: Dictionary in attack_bonus_entries(attacker, target):
		bonus += int(e["bonus"])
	return bonus


## 攻击前能力宣告（2026-11-21 框架）：普攻正手出手前，对每条命中的攻击前天赋发金色横幅。
## 判定 = attack_bonus_entries 同一份明细（宣告的天赋必定已计入本次伤害）；多条同帧错峰上浮。
## combat_resolver.do_attack 正手步调用；vfx 未注入（编辑器/纯逻辑环境）时静默跳过
func announce_pre_attack(attacker: Unit, target: Unit) -> void:
	if vfx == null or not is_instance_valid(attacker):
		return
	var i := 0
	for e: Dictionary in attack_bonus_entries(attacker, target):
		vfx.spawn_skill_banner(attacker.position, str(e["name"]), -i * 22.0)
		i += 1


## 十字直线判定（异域之箭）：双方 anchor 同行或同列
func _on_cross_line(a: Unit, b: Unit) -> bool:
	if a == null or b == null or not is_instance_valid(a) or not is_instance_valid(b):
		return false
	var ac := a.anchor_cell()
	var bc := b.anchor_cell()
	return ac.x == bc.x or ac.y == bc.y


## 技能伤害加成明细（calc_skill_damage 内调用；普攻不吃）：谋划/策术（满血 +bonus）与
## 咒法（目标减益数 ×per，上限 cap）、邪恶天才堆叠——与 attack_bonus_entries 同结构，
## 伤害预告（展示）与 skill_damage_bonus（求和）共用本明细
func skill_bonus_entries(caster: Unit, target: Unit) -> Array:
	var out: Array = []
	for d: Dictionary in defs_of(caster):
		var bonus := 0
		match str(d.get("type", "")):
			"full_hp_skill_dmg":
				if caster.hp >= caster.max_hp:
					bonus += int(d.get("bonus", 0))
			"debuff_bonus":
				bonus += mini(target.count_debuffs(), int(d.get("cap", 5))) * int(d.get("per", 1))
			"evil_genius":
				bonus += caster.evil_genius_stacks  # 与 attack_bonus 同口径：堆叠对普攻与技能等效
		if bonus > 0:
			out.append({"name": str(d.get("name", "")), "bonus": bonus})
	return out


## 技能伤害加成（calc_skill_damage 内调用）——明细判定见 skill_bonus_entries，本函数只求和
func skill_damage_bonus(caster: Unit, target: Unit) -> int:
	var bonus := 0
	for e: Dictionary in skill_bonus_entries(caster, target):
		bonus += int(e["bonus"])
	return bonus


## 行动结束治疗（医师支援天赋）：恢复 radius 切比雪夫范围内友方（含自身）scale×生命上限 的生命。
## 返回 [{unit, amount}]（amount = 实际恢复量，满血 = 0 也记录由调用方决定是否飘字）；main._action_end_upkeep 调用
func action_end_heal(u: Unit) -> Array:
	var out: Array = []
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) != "end_action_heal":
			continue
		var radius := int(d.get("radius", 1))
		var scale := float(d.get("scale", 0.1))
		for other: Unit in units:
			if not is_instance_valid(other) or other.team != u.team or other.hp <= 0 or other.hp >= other.max_hp:
				continue
			var c := other.anchor_cell()
			var uc := u.anchor_cell()
			if maxi(absi(c.x - uc.x), absi(c.y - uc.y)) <= radius:
				var before: int = other.hp
				other.heal(maxi(1, int(round(other.max_hp * scale))))
				out.append({"unit": other, "amount": other.hp - before})
	return out


## 医药世家（阿洁）：释放技能后恢复 radius 切比雪夫范围内气血比例最低的友方（含自身）攻击×scale 点生命。
## 返回 {unit, amount}（无天赋或无残血友方 = 空字典）；main._cast_skill 在演出结算后调用
func post_skill_heal(caster: Unit) -> Dictionary:
	for d: Dictionary in defs_of(caster):
		if str(d.get("type", "")) != "post_skill_heal":
			continue
		var radius := int(d.get("radius", 5))
		var scale := float(d.get("scale", 0.5))
		var best: Unit = null
		var best_ratio := 1.0
		for other: Unit in units:
			if not is_instance_valid(other) or other.team != caster.team or other.hp <= 0 or other.hp >= other.max_hp:
				continue
			var c := other.anchor_cell()
			var uc := caster.anchor_cell()
			if maxi(absi(c.x - uc.x), absi(c.y - uc.y)) > radius:
				continue
			var ratio := float(other.hp) / float(maxi(1, other.max_hp))
			if ratio < best_ratio:
				best_ratio = ratio
				best = other
		if best != null:
			var before_hp: int = best.hp
			best.heal(maxi(1, int(round(caster.eff_atk() * scale))))
			return {"unit": best, "amount": best.hp - before_hp}
		return {}
	return {}


## 出厂/读档装配英雄天赋支撑状态：把 death_save_scale（含不畏死）投影到单位字段——
## unit.take_damage 的免死判定只读字段、不回查天赋库；main._spawn_unit 对所有出生单位统一调用
func init_unit_talent_state(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	# 直接扫合并视图全量（含无 type 的触发类天赋——undaunted 无 type，defs_of 不含它）：
	# 固有天赋 + 后天被动技能同一口径（death_save_scale 类结构字段被动技同样可携带）
	var entries := _passive_entries(u)
	for tid: Variant in entries:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		if tdef.is_empty():
			continue
		var d := AbilityConfig.effective(tdef, int(entries[tid]))
		if d.has("death_save_scale"):
			u.death_save_scale = maxf(u.death_save_scale, float(d.get("death_save_scale", 0.0)))


## 含不畏死尚可用（未消耗）：预估面板/血条预览的"确定击杀"判定须排除免死者（预估即结算口径）
func death_save_available(u: Unit) -> bool:
	return u != null and is_instance_valid(u) and u.death_save_scale > 0.0 and not u.death_save_used


## 异界来者（主角）：u 是否携带 swap_position 天赋
func has_swap(u: Unit) -> bool:
	if u == null or not is_instance_valid(u):
		return false
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) == "swap_position":
			return true
	return false


## 异界者换位半径（天赋 params.radius，缺省 2）：候选判定与范围显示共用同一取值（main 铺范围层用）
func swap_radius(u: Unit) -> int:
	if not has_swap(u):
		return 0
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) == "swap_position":
			return int(d.get("radius", 2))
	return 0


## 异界者可换位的候选：菱形 radius 格内（曼哈顿 ≤ radius）、存活、1×1 的其他单位（含敌我）。
## 换位双方互占对方格子，1×1 前提保证落点恒合法；大体型单位不参与（footprint 交换语义未定）
func swap_candidates(u: Unit) -> Array:
	var out: Array = []
	var radius := swap_radius(u)
	if radius <= 0:
		return out
	var uc := u.anchor_cell()
	for other: Unit in units:
		if not is_instance_valid(other) or other == u or other.hp <= 0 or other.size != 1:
			continue
		var oc := other.anchor_cell()
		if absi(oc.x - uc.x) + absi(oc.y - uc.y) <= radius:
			out.append(other)
	return out


## 死亡通报（2026-11-14 英雄天赋）：各处阵亡清理发出前、手头有击杀者上下文时调用——
## 普攻 = attacker / 技能 = caster / 追击溅射 = attacker / DoT = null（无归属击杀）。
## 统一结算：①奇袭——killer 击杀敌方触发再行动（raid_grant_pending，cooldown 回合 1 次，
## 授予在 main._finish_action）；②邪恶天才——全体持有者堆叠：killer 自己击杀敌方 +per，
## 任意友方死亡 +per（每具尸体只计 1 次，_death_counted 防 dead_cleanup 重复列表重复计数）。
func notify_deaths(dead_list: Array, killer: Unit) -> void:
	for dead_v: Variant in dead_list:
		if not (dead_v is Unit):
			continue
		var dead: Unit = dead_v
		if not is_instance_valid(dead) or dead.hp > 0 or dead._death_counted:
			continue
		dead._death_counted = true
		if killer != null and is_instance_valid(killer) and killer.hp > 0 and dead.team != killer.team:
			for d: Dictionary in defs_of(killer):
				if str(d.get("type", "")) == "kill_re_action" and killer.raid_cooldown <= 0:
					killer.raid_cooldown = int(d.get("cooldown", 2))
					killer.raid_grant_pending = true
					break
		for u: Unit in units:
			if not is_instance_valid(u) or u.hp <= 0 or u == dead:
				continue
			for d: Dictionary in defs_of(u):
				if str(d.get("type", "")) != "evil_genius":
					break
				var gains := (dead.team != u.team and u == killer) or (dead.team == u.team)
				if gains:
					u.evil_genius_stacks = mini(u.evil_genius_stacks + int(d.get("per", 1)), int(d.get("cap", 10)))
					if vfx != null:
						vfx.spawn_buff_text(u.position, "攻击+%d" % u.evil_genius_stacks, false)
				break


## 反击加成（calc_counter 内调用）：反骑单位反击+固定值，对骑兵反击+强化值；枪林（counter_up）
## 无条件反击+固定值——多条求和（2026-11-20 框架：北地虎卫/枪卫被动）
## 反击强化（counter_strike，左将军·胡敌）：反击攻击+固定值，与枪林可叠加（2026-11-21）
func counter_bonus(defender: Unit, striker: Unit) -> int:
	var bonus := 0
	for d: Dictionary in defs_of(defender):
		match str(d.get("type", "")):
			"anti_cavalry":
				bonus += int(d.get("cavalry_bonus" if _is_cavalry(striker, d) else "bonus", 0))
			"counter_up", "counter_strike":
				bonus += int(d.get("bonus", 0))
	return bonus


## 久经沙场防御加成（veteran_presence，大将军·张奇）：2格范围内每有一个其他存活友方防御 +bonus×rank
##（cap 封顶）；被攻击/技能/反击结算统一经此读取（combat_resolver 三处），预估=结算同口径。
## "2格范围"口径 = 菱形2格（曼哈顿距离 ≤ radius，不含自身，v8 修订：原"周围"=菱形1）；大单位以 anchor 判定
## 2026-11-28 v7 修订：同名效果的多条天赋各自独立计数、独立封顶后相加（遍历全部 ally_defense 条目）
## 当前唯一 ally_defense 条目 = 久经沙场（veteran_presence），张奇最高 +2（cap）
func ally_def_bonus(u: Unit) -> int:
	if u == null or not is_instance_valid(u) or u.class_id == "":
		return 0
	var entries := _passive_entries(u)
	var total := 0
	for tid: Variant in entries:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		if tdef.is_empty() or str(tdef.get("gameplay", {}).get("type", "")) != "ally_defense":
			continue
		var rank := maxi(1, int(entries[tid]))
		var radius := maxi(1, int(tdef.get("gameplay", {}).get("radius", 1)))
		var home := u.anchor_cell()
		var allies := 0
		for a: Unit in units:
			if not is_instance_valid(a) or a == u or a.team != u.team or a.hp <= 0:
				continue
			var d: Vector2i = a.anchor_cell() - home
			if absi(d.x) + absi(d.y) <= radius:  # 菱形radius格内的其他存活友方，逐个计数
				allies += 1
		var p: Dictionary = tdef.get("params", {})
		total += mini(int(p.get("cap", 1 << 30)), allies * int(p.get("bonus", 1)) * rank)
	return total


## 威压（overawe，大将军·张奇，2026-11-29 设计.xlsx v8 替换协防召唤）：敌方【行动结束】时若停留在
## 自身十字 radius 格内——该敌方本行动段攻击/施技过 → 施加【碎甲】，未攻击 → MP-mp_drain；
## 每名张奇每回合最多触发 max_triggers 次（unit.overawe_triggers 计数，回合开始复位）。
## 返回可对 actor 触发威压的张奇列表（main.action_end_upkeep 遍历后逐个结算）
func overawe_sources_for(actor: Unit) -> Array:
	var out := []
	if actor == null or not is_instance_valid(actor) or actor.hp <= 0:
		return out
	for z: Unit in units:
		if not is_instance_valid(z) or z == actor or z.team == actor.team or z.hp <= 0:
			continue
		var entries := _passive_entries(z)
		var tdef: Dictionary = {}
		for tid: Variant in entries:
			var cand: Dictionary = talent_defs.get(str(tid), {})
			if not cand.is_empty() and str(cand.get("gameplay", {}).get("type", "")) == "overawe":
				tdef = cand
				break
		if tdef.is_empty():
			continue
		var radius := maxi(1, int(tdef.get("params", {}).get("radius", 3)))
		if z.overawe_triggers >= int(tdef.get("params", {}).get("max_triggers", 2)):
			continue
		# 十字 range：同行或同列、曼哈顿距离 ≤ radius（与 classes.json cross 射程同形状口径）
		var d: Vector2i = actor.anchor_cell() - z.anchor_cell()
		if (d.x == 0 or d.y == 0) and absi(d.x) + absi(d.y) <= radius:
			out.append([z, tdef])
	return out


## 威压单次结算（main.action_end_upkeep 对 overawe_sources_for 的每个来源调用）：
## 攻击/施技过 → 施加【碎甲】（buff id 取天赋 gameplay.buff）；未攻击 → MP 扣减（下限 0）。
## 返回 true = 已触发（调用方无需再计数）；同步无副作用外溢，预估面板不经此处（行动后触发类）
func apply_overawe(source: Unit, actor: Unit, tdef: Dictionary) -> bool:
	if source == null or actor == null or not is_instance_valid(source) or not is_instance_valid(actor) or actor.hp <= 0:
		return false
	var p: Dictionary = tdef.get("params", {})
	source.overawe_triggers += 1
	vfx.spawn_buff_text(source.position, "威压", true)
	if actor.acted:
		var bid := str(tdef.get("gameplay", {}).get("buff", ""))
		if bid != "" and buff_defs.has(bid):
			actor.add_buff(buff_defs[bid], "威压")
			vfx.spawn_buff_text(actor.position, str(buff_defs[bid].get("name", bid)), true)
	else:
		var drain := mini(int(p.get("mp_drain", 2)), actor.mp)  # 扣到 0 为止，不欠费
		if drain > 0:
			actor.mp -= drain
			vfx.spawn_damage_text(actor.position, drain)
	hp_changed.emit(actor)  # 面板刷新（main 接线 hud.refresh_panel_if_showing）
	return true


## 反击击退距离（counter_strike）：反击命中后将攻击方击退 N 格（0 = 无该天赋）
func counter_knockback_distance(u: Unit) -> int:
	if u == null or not is_instance_valid(u):
		return 0
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) == "counter_strike":
			return int(d.get("knockback", 0))
	return 0


## 反击步收尾（combat_resolver / skill_executor 共用）：反击命中后把攻击方击退——
## 方向 = 远离反击者；复用 _fx_knockback 结算（列阵免疫/阻挡规则一致），攻击方被反击致死则不击退
func apply_counter_knockback(defender: Unit, striker: Unit) -> void:
	var dist := counter_knockback_distance(defender)
	if dist <= 0 or striker == null or not is_instance_valid(striker) or striker.hp <= 0:
		return
	var ctx := AbilityContext.new()
	ctx.attacker = defender
	ctx.target = striker
	ctx.victim = striker
	ctx.landed = true
	_fx_knockback(ctx, {"distance": dist})


func _is_cavalry(u: Unit, d: Dictionary) -> bool:
	return u != null and is_instance_valid(u) and (d.get("cavalry_ids", []) as Array).has(u.class_id)


## 武术家再行动判定：技能后可再动（每回合1次，标记由 main 回合流程复位）
func grants_re_action(u: Unit) -> bool:
	if u.re_action_used:
		return false
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) == "re_action":
			return true
	return false


## 弓骑兵再移动剩余移动力（行动后调用；≤0 表示无再移动；经 eff_move，吃迟滞/疑兵封印）
func bonus_move_remaining(u: Unit) -> int:
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) == "bonus_move":
			return maxi(0, u.eff_move() - u.moved_cells)
	return 0


# ---- 触发类能力（classes.json effects 表驱动；注册表实现体在文件底部）----

## 护卫判定（2026-11-19 框架裁定）：victim 受【普攻或单体技能】伤害时，找同队最近的带 guard 效果者
## 代替承受（不含自身；anchor 曼哈顿距离 ≤ radius；每回合 1 次——guard_used 已在行动结束复位）。
## 返回代伤者（无则返回 victim 本身）。
## 注意：伤害由调用方按代伤者【自身防御】重算（设计.xlsx 默认规则页"承伤结算"裁定），
## 范围技能（巨浪/箭雨/突破）不调用本函数 = 不可承伤（"能否挡技能"裁定）。
func guard_for(victim: Unit, consume := true) -> Unit:
	var best: Unit = null
	var best_dist := 1 << 30
	for u: Unit in units:
		if not is_instance_valid(u) or u == victim or u.team != victim.team or u.hp <= 0:
			continue
		if u.guard_used:  # 每回合 1 次
			continue
		var radius := _guard_radius(u)
		if radius <= 0:
			continue
		var dist := (u.anchor_cell() - victim.anchor_cell()).length()
		if dist <= float(radius) and dist < best_dist:
			best_dist = dist
			best = u
	if best != null and consume:
		mark_guard_used(best)
	return best if best != null else victim


## 消耗一次护卫承伤机会（guard_for 命中时由本函数登记，保证"每回合 1 次"不漏不错）
func mark_guard_used(guard: Unit) -> void:
	if is_instance_valid(guard):
		guard.guard_used = true


## 无视防御（设计.xlsx 框架天赋 arcane_insight/无视防御）：攻击与技能结算时目标防御按 0 计
## （地貌防御照算）；calc_damage / calc_skill_damage / calc_counter 三处统一经此判定，预估=结算
func ignores_def(u: Unit) -> bool:
	if u == null or not is_instance_valid(u):
		return false
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) == "ignore_def":
			return true
	return false


## 单位的效果护卫半径（无 guard 效果 = 0；多条取最大）
func _guard_radius(u: Unit) -> int:
	var r := 0
	for eff: Variant in _effects_of(u):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "guard":
			r = maxi(r, int(eff.get("radius", 1)))
	return r


## 普攻命中后能力入口（do_attack 反击步之后调用）：
## 先按触发时点做【攻击后能力宣告】（天赋名金色横幅，2026-11-21 框架），
## 再逐条结算攻击方 effects 里的触发类效果（追击/溅射/击退）；致死与面板刷新走本文件信号
func on_attack_landed(attacker: Unit, target: Unit, victim: Unit, landed: bool) -> void:
	if not landed or not is_instance_valid(victim) or victim.hp <= 0:
		return
	_announce_post_attack(attacker, target)
	for eff: Variant in _effects_of(attacker):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		var fn: Callable = _registry.get(str(eff.get("func", "")), Callable())
		if not fn.is_valid():
			continue
		var ctx := AbilityContext.new()
		ctx.attacker = attacker
		ctx.target = target
		ctx.victim = victim
		ctx.landed = landed
		await fn.call(ctx, eff)
	# 千里奔袭（2026-11-20 框架，charge_heal）：主动攻击命中后，本行动段移动 ≥ threshold 恢复 heal 点 HP
	for d: Dictionary in defs_of(attacker):
		if str(d.get("type", "")) == "charge_heal":
			if attacker.moved_cells >= int(d.get("threshold", 0)):
				if vfx != null:
					vfx.spawn_skill_banner(attacker.position, str(d.get("name", "")))  # 攻击后宣告
				var before_hp: int = attacker.hp
				attacker.heal(int(d.get("heal", 0)))
				vfx.spawn_heal_text(attacker.position, attacker.hp - before_hp)
				hp_changed.emit(attacker)


## 攻击后能力宣告（2026-11-21 框架）：普攻命中后、触发类效果结算前，对攻方【天赋来源】且
## 将触发的触发类效果逐条发金色横幅（天赋名）。预检口径：knockback 的 threshold（本回合移动格数）
## 与 cross_only（与目标十字直线）用与 _fx_knockback 相同的表达式；落点合法性/列阵免疫等棋盘子判定
## 不预检（宣告允许轻微超前于结算）。无角色层名字的挂载不宣告（原 classes.json 职业 effects 已退役）
func _announce_post_attack(attacker: Unit, target: Unit) -> void:
	if vfx == null or not is_instance_valid(attacker):
		return
	var names: Array = []
	var entries := _passive_entries(attacker)
	for tid: Variant in entries:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		if tdef.is_empty():
			continue
		var hit := false
		for eff: Variant in AbilityConfig.effective(tdef, int(entries[tid])).get("effects", []):
			if typeof(eff) != TYPE_DICTIONARY:
				continue
			var fn_id := str(eff.get("func", ""))
			if not _registry.has(fn_id):
				continue
			if fn_id == "knockback":
				var threshold := int(eff.get("threshold", 0))
				if threshold > 0 and attacker.moved_cells < threshold:
					continue  # 冲锋击退：移动格数未达阈值 = 不触发（与 _fx_knockback 同表达式）
				if bool(eff.get("cross_only", false)) and not _on_cross_line(attacker, target):
					continue  # 异域之箭：目标在十字直线才击退
			hit = true
		if hit:
			names.append(str(tdef.get("name", tid)))
	var i := 0
	for n: String in names:
		vfx.spawn_skill_banner(attacker.position, n, -i * 22.0)
		i += 1


## 技能结算后能力宣告（2026-11-21 框架）：技能命中后、追击结算前宣告天赋名（斩马式类）
func _announce_post_skill(caster: Unit) -> void:
	if vfx == null or not is_instance_valid(caster):
		return
	var entries := _passive_entries(caster)
	for tid: Variant in entries:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		if tdef.is_empty():
			continue
		for eff: Variant in AbilityConfig.effective(tdef, int(entries[tid])).get("effects", []):
			if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "followup_lowest":
				vfx.spawn_skill_banner(caster.position, str(tdef.get("name", tid)))
				break


## 技能结算后能力入口（skill_executor 伤害类效果收尾调用，2026-11-20 框架）：
## 只触发 followup_lowest（剑卫/大内近卫"主动攻击【或使用技能】后"追击）——
## 溅射/击退类已由技能自身 effects 表达，不经此处，防双触发
func on_skill_landed(caster: Unit, main_target: Unit) -> void:
	if not is_instance_valid(caster):
		return
	_announce_post_skill(caster)
	for eff: Variant in _effects_of(caster):
		if typeof(eff) != TYPE_DICTIONARY or str(eff.get("func", "")) != "followup_lowest":
			continue
		var fn: Callable = _registry.get("followup_lowest", Callable())
		var ctx := AbilityContext.new()
		ctx.attacker = caster
		ctx.target = main_target if main_target is Unit else null
		ctx.victim = ctx.target
		ctx.landed = true
		await fn.call(ctx, eff)


## ---- 效果函数（触发类能力实现体；每个函数的参数即 effects 表里的字段） ----

## followup_damage：追击——对实际承伤者追加 fixed 点固定伤害（无视防御，不可暴击）
func _fx_followup_damage(ctx: AbilityContext, params: Dictionary) -> void:
	var t: Unit = ctx.victim
	if not is_instance_valid(t) or t.hp <= 0:
		return
	var fixed := int(params.get("fixed", 0))
	if fixed <= 0:
		return
	vfx.spawn_damage_text(t.position, fixed)
	t.take_damage(fixed)
	flash_and_emit(t)
	await get_tree().create_timer(0.3).timeout


## followup_lowest：追击（斩马式，2026-11-20 框架）——行动方【自身周围 Chebyshev ≤ radius 内
## HP 最低的敌方】追加 fixed 点固定伤害（无视防御，不可暴击；目标与主目标可以不是同一单位）
func _fx_followup_lowest(ctx: AbilityContext, params: Dictionary) -> void:
	var fixed := int(params.get("fixed", 0))
	var radius := int(params.get("radius", 1))
	if fixed <= 0:
		return
	var ac := ctx.attacker.anchor_cell()
	var best: Unit = null
	for u: Unit in units:
		if not is_instance_valid(u) or u.team == ctx.attacker.team or u.hp <= 0:
			continue
		var c := u.anchor_cell()
		if maxi(absi(c.x - ac.x), absi(c.y - ac.y)) <= radius:
			if best == null or u.hp < best.hp:
				best = u
	if best == null:
		return
	vfx.spawn_damage_text(best.position, fixed)
	best.take_damage(fixed)
	flash_and_emit(best)
	await get_tree().create_timer(0.3).timeout


## splash_damage：溅射——承伤者周围 Chebyshev ≤ radius 的所有其他单位（含敌我，不含承伤者）追加 fixed 固伤
func _fx_splash_damage(ctx: AbilityContext, params: Dictionary) -> void:
	var fixed := int(params.get("fixed", 1))
	var radius := int(params.get("radius", 1))
	var tc := ctx.victim.anchor_cell()
	var victims: Array = []
	for u: Unit in units:
		if not is_instance_valid(u) or u == ctx.victim or u.hp <= 0:
			continue
		var c := u.anchor_cell()
		if maxi(abs(c.x - tc.x), abs(c.y - tc.y)) <= radius:
			victims.append(u)
	# 所有溅射目标同一帧受击 + 飘字（同步弹出）
	for u: Unit in victims:
		vfx.spawn_damage_text(u.position, fixed)
		u.take_damage(fixed)
		flash_and_emit(u)
	if not victims.is_empty():
		dead_cleanup.emit(victims)


## knockback：击退——承伤者沿攻击方向（主导轴）退 distance 格；
## threshold > 0 时要求攻方本回合移动 ≥ threshold 格（冲锋击退）；
## 2026-11-20 框架规则"击退被阻挡"：逐格后退，停在最后一个合法格（伤害已在击退前结算，照算），一格都退不了才原地不动
## 2026-11-19 框架裁定"承伤与击退"：击退作用于【原目标】站位（承伤只转移伤害，不转移击退）
func _fx_knockback(ctx: AbilityContext, params: Dictionary) -> void:
	var t: Unit = ctx.target
	if not is_instance_valid(t) or t.hp <= 0:
		return
	# cross_only（异域之箭）：仅当承伤者与攻方在同一行/列（十字直线）时击退，否则不生效
	if bool(params.get("cross_only", false)) and not _on_cross_line(ctx.attacker, t):
		return
	var dist := int(params.get("distance", 1))
	var threshold := int(params.get("threshold", 0))
	if threshold > 0 and ctx.attacker.moved_cells < threshold:
		return
	# 列阵（2026-11-20 框架 buff "knockback_immune"）：无法被击退
	if t.has_buff_flag("knockback_immune"):
		return
	var from := ctx.attacker.anchor_cell()
	var tc := t.anchor_cell()
	var d := tc - from
	var dir := Vector2i(signi(d.x), 0) if abs(d.x) >= abs(d.y) else Vector2i(0, signi(d.y))
	if dir == Vector2i.ZERO:
		return
	# 逐格试探：每格合法才前进，遇到非法格即停（最后一格合法为止）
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
	elif str(params.get("blocked_buff", "")) != "" and buff_defs.has(str(params.get("blocked_buff", ""))):
		# 2026-11-29 设计 v8：击退被阻挡（一格都退不了）时施加 blocked_buff——羽林重骑【碎甲】
		#（同先登"被阻挡施加脱力"口径；部分受阻仍退了几格的不算"被阻挡"）
		var bdef: Dictionary = buff_defs[str(params.get("blocked_buff", ""))]
		t.add_buff(bdef, str(bdef.get("name", "blocked_buff")))
		vfx.spawn_buff_text(t.position, str(bdef.get("name", "")), true)
		hp_changed.emit(t)


## 统一反馈：受击白闪 + 面板刷新
func flash_and_emit(u: Unit) -> void:
	vfx.flash_hit(u)
	hp_changed.emit(u)
