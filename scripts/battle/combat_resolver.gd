class_name CombatResolver
extends Node
## 结算链（架构重构 Step 2.4 从 main.gd 迁出，行为零变化）：
## 伤害公式 / 反击判定 / 命中暴击 / 单次击打 / 普攻分步结算编排。
## 依赖注入 board/vfx；与 main 的耦合全部走信号（hp_changed/dead_cleanup/attack_finished），
## 本模块不碰 busy、units 数组与 UI 状态——冻结与收尾由 main 的 _do_attack 包装与信号回调负责。
## 预估面板（main 的 forecast 函数）与本模块共用同一组公式函数，保证"预估即结算"。

signal hp_changed(u: Unit)              # 击打命中掉血后（main 接到 _refresh_panel_if_showing）
signal dead_cleanup(list: Array)        # 需要阵亡清理（main 接到 _remove_dead）
signal attack_finished(attacker: Unit)  # 普攻结算编排收尾（main 接到 _finish_action）
signal guard_perform_started(guard: Unit)  # 护卫演出开场（main 接 focus_camera_on 镜头轻推）

var board: GridBoard
var vfx: BattleVFX
var abilities: AbilityResolver   # 注入（main._build_world）：兵种专属能力加成/护卫/追击的唯一入口

# 命中/暴击公式常量（原 main.gd 常量区，随函数迁入；调平衡只改这里）
# 命中概念对玩家隐藏：无命中博弈，HIT_BASE = 100% 必中。
# 未来闪避效果（技能/地形）统一在 hit_rate() 里对 HIT_BASE 做扣减，勿在 strike 散写判定
const HIT_BASE := 100
const CRIT_BASE := 5
const CRIT_PER_DIFF := 2
const CRIT_MAX := 50
const CRIT_MUL := 1.6


## 伤害公式：max(0, 攻击方atk + 能力加成 - 目标def - 目标所在格地貌防御加成)
## 地貌加成表驱动（data/terrains.json defense_bonus 字段，原森林+4 即其特例）；
## 正向加成仅对 1×1 单位生效（Stage 2.6 大单位免疫地貌正向加成；未来惩罚类效果全员生效）
## 纯减法无保底（兵种职业设定 v2）：atk≤def 时伤害为 0，仅在 攻击F vs 防御S+++ 时打不动
## 能力加成 = abilities.attack_bonus（不动增幅/冲锋/反骑主动部分，预估与结算同走此函数）
## 再行动（武术家）：re_action_pending 时本次伤害减半（出手后由 do_attack 清除标记）
func calc_damage(attacker: Unit, target: Unit) -> int:
	var terrain_def := board.terrain_defense(target) if target.size == 1 else 0
	var bonus := abilities.attack_bonus(attacker, target) if abilities != null else 0
	var dmg := maxi(0, attacker.eff_atk() + bonus - target.eff_def() - terrain_def)
	if attacker.re_action_pending:
		dmg = int(floor(dmg * 0.5))
	return dmg


## 技能伤害公式：max(0, 施法者atk + skill.power - 目标def - 地貌防御加成)
## 普攻与技能共用地貌加成（表驱动）与零保底，技能额外叠 power 作为爆发来源；
## 技能不吃普攻类能力增幅，但吃再行动减半
func calc_skill_damage(caster: Unit, target: Unit, def: Dictionary) -> int:
	var terrain_def := board.terrain_defense(target) if target.size == 1 else 0
	var dmg := maxi(0, caster.eff_atk() + int(def.get("power", 0)) - target.eff_def() - terrain_def)
	if caster.re_action_pending:
		dmg = int(floor(dmg * 0.5))
	return dmg


## 反击判定 + 反击伤害（预估面板与结算共用，保证两处逻辑一致）：
## defender = 受击方（潜在反击者），striker = 攻击方；
## 受击方存活且 striker 处于其攻击距离（footprint 矩形间隙，Stage 2.6）内才反击，返回反击伤害（≥1），否则返回 -1
## 反击不走 attack_bonus（不动增幅/冲锋属主动攻击），只叠 abilities.counter_bonus（枪兵反骑）
func calc_counter(defender: Unit, striker: Unit) -> int:
	if defender.hp <= 0:
		return -1
	if Rules.unit_distance(defender, striker) > defender.range:
		return -1
	var terrain_def := board.terrain_defense(striker) if striker.size == 1 else 0
	var dmg := maxi(0, defender.eff_atk() - striker.eff_def() - terrain_def)
	if abilities != null:
		dmg += abilities.counter_bonus(defender, striker)
	# 0 伤害反击无意义（atk≤def 打不动）：按"不能反击"返回 -1，调用方统一 >=0 判定不触发演出
	return dmg if dmg > 0 else -1


## 命中率(%)：无命中博弈，恒为 HIT_BASE = 100%（必中，无随机）。
## 闪避效果预留口：未来技能/地形要做出闪避时，在此对 HIT_BASE 做扣减——勿改 strike 的判定结构
func hit_rate(_attacker: Unit, _target: Unit) -> int:
	return HIT_BASE


## 暴击率(%) = clamp(CRIT_BASE + (攻方技巧 - 守方技巧) × CRIT_PER_DIFF, 0, CRIT_MAX)
func crit_rate(attacker: Unit, target: Unit) -> int:
	return clampi(CRIT_BASE + (attacker.eff_technique() - target.eff_technique()) * CRIT_PER_DIFF, 0, CRIT_MAX)


## 暴击伤害 = floor(伤害 × CRIT_MUL)，保底比原伤害 +1
func crit_damage(dmg: int) -> int:
	return maxi(int(floor(dmg * CRIT_MUL)), dmg + 1)


## 单次攻击判定 + 演出（Stage 2.2）：
## 先掷命中（randi_range(1,100) ≤ 命中率；当前恒 100% 必中，闪避效果预留见 hit_rate 注释）
## -> 灰色"未命中！"飘字、无伤害，返回 false；
## 命中再独立掷暴击，暴击 -> 橙色大号"暴击 -X！"飘字（字号 +4），伤害按 crit_damage 计算
## is_counter = 是否反击步（决定飘字措辞与偏移）；guarded = 护卫代伤（蓝白"护卫 -X"飘字 + 盾蓝挡刀闪）；
## 返回是否命中，供调用方决定是否触发反击
func strike(attacker: Unit, target: Unit, base_dmg: int, is_counter := false, guarded := false) -> bool:
	if randi_range(1, 100) > hit_rate(attacker, target):
		vfx.spawn_miss_text(target.position)
		return false
	var dmg := base_dmg
	var is_crit := randi_range(1, 100) <= crit_rate(attacker, target)
	if is_crit:
		dmg = crit_damage(base_dmg)
	target.take_damage(dmg)
	target.play_action("hit")  # 批次③：受击动画（无动画层零副作用）
	if guarded:
		vfx.spawn_guard_damage_text(target.position, dmg, is_crit)
		vfx.flash_guard_block(target)
	else:
		vfx.spawn_damage_text(target.position, dmg, is_counter, is_counter, is_crit)
		vfx.flash_hit(target)
	hp_changed.emit(target)
	return true


## 普攻结算编排：火纹式分步演出——
## 正手（命中/暴击独立掷骰，未命中无伤害；触发护卫时先走四拍援护演出）→ 停 0.5s →
## 反击（仅正手命中才触发，独立掷骰）→ 停 0.4s → 能力收尾 → 阵亡清理与收尾发信号回 main
## （本模块不碰 busy/units/UI）
func do_attack(attacker: Unit, target: Unit) -> void:
	attacker.face_toward(board.world_to_grid(target.position))  # 攻击时面向目标
	attacker.play_action("attack")  # 批次③：普攻动作（无动画层零副作用）
	# ---- 正手攻击步 ----
	var dmg := calc_damage(attacker, target)
	# 护卫（轻步兵/重盾兵）：同队护卫在旁时代为承受；伤害数值不变（已对原目标算好），预估=结算
	var victim := abilities.guard_for(target) if abilities != null else target
	var guarded := victim != target
	# 护卫演出①②（宣告→突进）：命中判定前完成，承伤飘字落在突进后的身位上
	var guard_home: Array = []
	if guarded:
		guard_home = await _guard_announce_and_dash(attacker, target, victim)
	var hit := strike(attacker, victim, dmg, false, guarded)
	# 护卫演出④（归位）：必须在反击/能力收尾前完成——逻辑坐标零变化，
	# calc_counter 距离判定 / 击退落点 / 溅射范围读到的都是护卫真实站位，预估=结算口径零漂移
	if not guard_home.is_empty():
		await _guard_return(victim, guard_home[0], guard_home[1])
	await get_tree().create_timer(0.5).timeout
	# ---- 反击步：仅正手命中才触发；反击方作为攻方独立掷命中/暴击（判定与预估面板共用 calc_counter）----
	if hit and is_instance_valid(victim) and is_instance_valid(attacker) and victim.hp > 0:
		victim.face_toward(board.world_to_grid(attacker.position))  # 反击方转向攻击者
		var cdmg := calc_counter(victim, attacker)
		if cdmg >= 0:
			strike(victim, attacker, cdmg, true)  # 攻击方头顶略偏右
			await get_tree().create_timer(0.4).timeout
	# ---- 能力收尾：再行动标记出手即清除；追击/溅射/击退对原目标结算（ability_resolver）----
	if attacker.re_action_pending:
		attacker.re_action_pending = false
	if abilities != null and is_instance_valid(attacker):
		await abilities.on_attack_landed(attacker, target, victim, hit)
	# ---- 阵亡处理与收尾（信号回 main）----
	dead_cleanup.emit([target, victim, attacker])
	attack_finished.emit(attacker)


## 护卫演出①②：宣告 → 突进（天地劫式"援护"前两拍）。
## 宣告 = 金句横幅「✦ 护卫 ✦」+ 蓝白描边闪，有动画层时播 cast 作迎击姿态（无动画层零副作用）；
## 突进 = 冲到被保护者身前朝攻击者约 45% 距离处（连续位移不占格判定，近战/远程、任意夹角都成立），
## 面向攻击者，途中播 move 动画。
## 返回归位数据 [home_pos, home_facing]；宣告/突进期间单位失效（读档等极端情况）返回空数组，
## 调用方据此跳过归位。时序等待全部走 create_timer（被杀补间不挂死），到点硬同步 position。
func _guard_announce_and_dash(attacker: Unit, target: Unit, guard: Unit) -> Array:
	var home_pos := guard.position
	var home_facing := guard.facing
	var intercept := target.position + (attacker.position - target.position) * 0.45
	# ① 宣告：金句横幅 + 蓝白描边闪 + 落点警示圈（落点提前算好，警示圈与突进目标同一点），
	# 镜头轻推走信号回 main（视野安全区内不动，天然克制）
	guard_perform_started.emit(guard)
	vfx.spawn_skill_banner(guard.position, "护卫")
	vfx.flash_guard_rim(guard)
	vfx.spawn_guard_ring(intercept, guard.size)
	guard.play_action("cast")  # 迎击姿态（无 cast 动画时零副作用，静态单位照常）
	await get_tree().create_timer(0.35).timeout
	if not is_instance_valid(guard):
		return []
	# ② 突进：被保护者身前朝攻击者约 45% 距离处（连续位移不占格，近战/远程都成立），面向攻击者
	guard.face_toward(board.world_to_grid(attacker.position))  # 先转向再冲刺（face_toward 读当前站位）
	guard.play_action("move")
	vfx.guard_afterimage(guard, home_pos, intercept)  # 冲刺残影（fire-and-forget，与补间同生同灭）
	vfx.guard_dash(guard, intercept, 0.18)
	await get_tree().create_timer(0.18).timeout
	if not is_instance_valid(guard):
		return []
	guard.position = intercept  # 硬同步：strike 的飘字/闪光以 position 定位，补间被杀也要落点正确
	return [home_pos, home_facing]


## 护卫演出④：承受伤害（strike 内完成，飘字/盾蓝闪落在突进身位）后归位——
## 回原站位、恢复原朝向、回 idle。代伤致死则跳过归位：死亡动画就地播放，dead_cleanup 统一清理。
func _guard_return(guard: Unit, home_pos: Vector2, home_facing: int) -> void:
	if not is_instance_valid(guard) or guard.hp <= 0:
		return
	guard.play_action("move")
	vfx.guard_dash(guard, home_pos, 0.20)
	await get_tree().create_timer(0.20).timeout
	if not is_instance_valid(guard) or guard.hp <= 0:
		return
	guard.position = home_pos  # 硬同步：归位必须确定完成，后续反击/击退才读得到真实站位
	guard.restore_facing(home_facing)
	guard.play_action("idle")
