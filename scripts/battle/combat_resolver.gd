class_name CombatResolver
extends Node
## 结算链（架构重构 Step 2.4 从 main.gd 迁出，行为零变化）：
## 伤害公式 / 反击判定 / 必中命中 / 单次击打 / 普攻分步结算编排。
## 依赖注入 board/vfx；与 main 的耦合全部走信号（hp_changed/dead_cleanup/attack_finished），
## 本模块不碰 busy、units 数组与 UI 状态——冻结与收尾由 main 的 _do_attack 包装与信号回调负责。
## 预估面板（main 的 forecast 函数）与本模块共用同一组公式函数，保证"预估即结算"。
## 2026-11-20 设计裁定：暴击体系整体移除（CRIT 常量/暴击率/暴击伤害/暴击飘字），伤害无随机放大

signal hp_changed(u: Unit)              # 击打命中掉血后（main 接到 _refresh_panel_if_showing）
signal dead_cleanup(list: Array)        # 需要阵亡清理（main 接到 _remove_dead）
signal attack_finished(attacker: Unit)  # 普攻结算编排收尾（main 接到 _finish_action）
signal guard_perform_started(guard: Unit, focus_pos: Vector2)  # 护卫演出开场（main 接：攻击推镜改向 focus_pos，无推镜则轻推）
signal impact_landed(target: Unit, is_kill: bool)  # 单次击打伤害落地（打击感 2026-12-03：main 接顿帧+震屏；is_kill=本次击打致死）

var board: GridBoard
var vfx: BattleVFX
var abilities: AbilityResolver   # 注入（main._build_world）：兵种专属能力加成/护卫/追击的唯一入口

# 命中公式常量（原 main.gd 常量区，随函数迁入；调平衡只改这里）
# 命中概念对玩家隐藏：无命中博弈，HIT_BASE = 100% 必中。
# 未来闪避效果（技能/地形）统一在 hit_rate() 里对 HIT_BASE 做扣减，勿在 strike 散写判定
const HIT_BASE := 100


## 伤害公式：max(0, 攻击方atk + 能力加成 - 目标def - 目标所在格地貌防御加成)
## 地貌加成表驱动（data/terrains.json defense_bonus 字段，原森林+4 即其特例）；
## 正向加成仅对 1×1 单位生效（Stage 2.6 大单位免疫地貌正向加成；未来惩罚类效果全员生效）
## 纯减法无保底（兵种职业设定 v2）：atk≤def 时伤害为 0，仅在 攻击F vs 防御S+++ 时打不动
## 能力加成 = abilities.attack_bonus（不动增幅/冲锋/反骑主动部分，预估与结算同走此函数）
## 再行动（武术家）：re_action_pending 时本次伤害减半（出手后由 do_attack 清除标记）
func calc_damage(attacker: Unit, target: Unit) -> int:
	var terrain_def := board.terrain_defense(target) if target.size == 1 else 0
	var bonus := abilities.attack_bonus(attacker, target) if abilities != null else 0
	# 无视防御（策士/谋臣天赋）：目标防御按 0 计，地貌防御照算（设计.xlsx 默认规则页）；
	# 只无视正防御——目标防御为负（碎甲破甲，设计裁定 Def 允许为负、受伤增加）时负值照算增伤
	var target_def := mini(0, target.eff_def()) if (abilities != null and abilities.ignores_def(attacker)) else target.eff_def()
	if abilities != null:
		target_def += abilities.ally_def_bonus(target)  # 协防（张奇）：周围每个友方防御加成，无视防御天赋不吃
	var dmg := maxi(0, attacker.eff_atk() + bonus - target_def - terrain_def)
	if attacker.re_action_pending:
		dmg = int(floor(dmg * 0.5))
	return dmg


## 技能伤害公式：max(0, round(攻击 × atk_scale) + power − 目标def − 地貌防御加成)；
## 伤害类型 damage_type："magical"（法术）无视目标防御（正防御）与地貌防御加成，"physical"（物理，缺省）正常结算防御；
## 无视防御（天赋/法术）统一"只无视正防御"口径——目标防御为负（碎甲破甲，Def 允许为负）时负值照算增伤
## 量化三选一（缺省 atk_scale=1、power=0，旧技能 atk+power 语义不变）：
##   atk_scale        攻击系数（【攻击50%】=0.5 / 【攻击200%】=2）
##   power            固定加减值（【攻击+2】/【攻击-3】）
##   flat_from_caster 取施法者属性值（"def" = 以防御值为伤害，【防御】点伤害）
## low_ratio + low_scale：目标气血比例 ≤ low_ratio 时按 low_scale 结算（偷袭/斩杀）
## 技能额外叠 abilities.skill_damage_bonus（谋划/策术满血加成、咒法减益加成——普攻加成不吃）；
## 普攻与技能共用地貌加成（表驱动）与零保底，均吃再行动减半
func calc_skill_damage(caster: Unit, target: Unit, def: Dictionary) -> int:
	# 法术伤害无视防御属性与地貌防御加成；物理伤害（缺省）正常结算
	var is_magical := str(def.get("damage_type", "physical")) == "magical"
	var terrain_def := 0 if is_magical else (board.terrain_defense(target) if target.size == 1 else 0)
	# 法术无视防御与地貌；无视防御天赋（策士/谋臣）仅无视目标防御，地貌照算；
	# 两者统一"只无视正防御"口径：目标防御为负（碎甲破甲）时负值照算增伤（Def 允许为负，受伤增加）
	var target_def := mini(0, target.eff_def()) if (is_magical or (abilities != null and abilities.ignores_def(caster))) else target.eff_def()
	if not is_magical and abilities != null:
		target_def += abilities.ally_def_bonus(target)  # 协防（张奇）：法术伤害不吃防御加成口径
	# flat_from_caster（以施法者属性值为伤害，如席卷【防御】）不含攻击基数：atk_scale 缺省 0；否则缺省 1（旧 atk+power 语义）
	var scale := float(def.get("atk_scale", 0.0 if str(def.get("flat_from_caster", "")) != "" else 1.0))
	if def.has("low_ratio") and target.max_hp > 0 \
			and float(target.hp) / float(target.max_hp) <= float(def.get("low_ratio")):
		scale = float(def.get("low_scale", scale))
	var power := int(def.get("power", 0))
	match str(def.get("flat_from_caster", "")):
		"def":
			power = caster.eff_def()
		"atk":
			power = caster.eff_atk()
		"mp_spent":
			power = caster.mp_spent_this_cast  # 紧急补给：耗全部 MP 回等量 HP（_cast_skill 先写入再扣蓝）
	var dmg := maxi(0, int(round(caster.eff_atk() * scale)) + power - target_def - terrain_def)
	if abilities != null:
		dmg += abilities.skill_damage_bonus(caster, target)
	if caster.re_action_pending:
		dmg = int(floor(dmg * 0.5))
	return dmg


## 反击判定 + 反击伤害（预估面板与结算共用，保证两处逻辑一致）：
## defender = 受击方（潜在反击者），striker = 攻击方；
## 受击方存活且 striker 处于其射程形状覆盖集内才反击（diamond = 旧 footprint 矩形间隙口径等价；
## hollow/cross 按 defender.range_pattern——如镂空弓兵贴脸打不到也反不到），返回反击伤害（≥0），否则返回 -1
## 2026-11-20 框架规则：0 伤害依旧反击（Atk≤Def 时象征性反击 0 点），不再有"打不动就不反"豁免
## 反击不走 attack_bonus（不动增幅/冲锋属主动攻击），只叠 abilities.counter_bonus（枪兵反骑）
func calc_counter(defender: Unit, striker: Unit) -> int:
	if defender.hp <= 0:
		return -1
	var cover := Rules.pattern_cover_cells(defender.anchor_cell(), defender.size, defender.range,
		defender.range_pattern, board)
	var can_reach := false
	for f: Vector2i in striker.footprint_cells():
		if cover.has(f):
			can_reach = true
			break
	if not can_reach:
		return -1
	var terrain_def := board.terrain_defense(striker) if striker.size == 1 else 0
	# 无视防御天赋对反击同样生效（反击也是攻击）；负防御（碎甲破甲）照常增伤，只无视正防御
	var striker_def := mini(0, striker.eff_def()) if (abilities != null and abilities.ignores_def(defender)) else striker.eff_def()
	if abilities != null:
		striker_def += abilities.ally_def_bonus(striker)  # 协防（张奇）：被反击时同样吃防御加成
	var dmg := maxi(0, defender.eff_atk() - striker_def - terrain_def)
	if abilities != null:
		dmg += abilities.counter_bonus(defender, striker)
	return dmg


## 命中率(%)：无命中博弈，恒为 HIT_BASE = 100%（必中，无随机）。
## 闪避效果预留口：未来技能/地形要做出闪避时，在此对 HIT_BASE 做扣减——勿改 strike 的判定结构
func hit_rate(_attacker: Unit, _target: Unit) -> int:
	return HIT_BASE


## 单次攻击判定 + 演出（Stage 2.2）：
## 先掷命中（randi_range(1,100) ≤ 命中率；当前恒 100% 必中，闪避效果预留见 hit_rate 注释）
## -> 灰色"未命中！"飘字、无伤害，返回 false；
## 命中结算伤害飘字（暴击体系 2026-11-20 已整体移除，伤害无随机放大）
## 状态修正（公式层统一在此，预估即结算）：
##   无力（攻方 dmg_dealt_mul）——伤害减半类，造成伤害后移除
##   罡气（守方 dmg_taken_mul）——受击减半类，受到伤害后移除
##   触发式移除（remove_on）：攻方 "attack"（钝刃/锐意，攻击后移除）/"deal_damage"（无力/脱力）；
##   守方 "take_damage"（罡气/疑兵之计，受伤后移除）——均由本函数在击打后统一清
## is_counter = 是否反击步（决定飘字措辞与偏移）；guarded = 护卫代伤（蓝白"护卫 -X"飘字 + 盾蓝挡刀闪）；
## 命中后发出 impact_landed(target, is_kill)——顿帧/震屏/击杀白闪定格的打击感信号（2026-12-03），
## 本模块不直接驱动镜头与时间（保持单向发信号的纪律）
## 返回是否命中，供调用方决定是否触发反击
func strike(attacker: Unit, target: Unit, base_dmg: int, is_counter := false, guarded := false) -> bool:
	if randi_range(1, 100) > hit_rate(attacker, target):
		vfx.spawn_miss_text(target.position)
		return false
	var dmg := base_dmg
	# 无力：攻方造成伤害 -50%（类）
	var dealt_mul := attacker.damage_dealt_mul()
	if dealt_mul < 1.0:
		dmg = int(floor(dmg * dealt_mul))
	# 罡气：守方受到的下一次伤害 -50%（类）
	var taken_mul := target.damage_taken_mul()
	if taken_mul < 1.0:
		dmg = maxi(0, int(floor(dmg * taken_mul)))
	target.take_damage(dmg)  # 护盾先行吸收（unit.take_damage 内）
	var is_kill := target.hp <= 0  # 击杀判定：顿帧/震屏/白闪定格三档强化的分档依据（打击感 2026-12-03）
	target.play_action("hit", attacker.position - target.position)  # 批次③：受击演出（程序化模式按远离攻击者方向倾倒）
	SkillVfx.play_hit_fx(vfx, attacker, target)  # 受击火花（2026-12-05）：每次命中即点即播，尾迹甩向攻击者一侧
	if guarded:
		# 护卫代伤飘字保留 Label 版：像素字体无中文，且蓝白"护卫 -X"是代伤辨识度（伤害数字特效仅替换普通红字）
		vfx.spawn_guard_damage_text(target.position, dmg)
		vfx.flash_guard_block(target)
	else:
		# 伤害数字特效（2026-12-05）：ui/damage-number 替换 Label 飘字，options.text=实际伤害（LIVE 模式）
		SkillVfx.spawn_damage_number(vfx, target.position, "-%d" % dmg, is_counter)
		if is_kill:
			vfx.flash_hit_kill(target)  # 击杀：峰值更亮、回落拉长——白亮定格后再倒下
			SkillVfx.play_kill_fx(vfx, target)  # 击杀爆裂（2026-12-05）：与白闪定格/顿帧同拍
		else:
			vfx.flash_hit(target)
	impact_landed.emit(target, is_kill)  # 顿帧+震屏统一上抛 main（普攻/反击/技能全走本函数，自动全覆盖）
	# 触发式状态移除：出手即清"攻击后移除"（锐意/钝刃），命中再清"造成伤害后移除"（无力）、
	# "受到伤害后移除"（罡气/疑兵之计）——先于 hp_changed 发出，面板与 buff 芯片一次刷新即终态
	attacker.remove_buffs_by_flag("remove_on", "attack")
	attacker.remove_buffs_by_flag("remove_on", "deal_damage")
	target.remove_buffs_by_flag("remove_on", "take_damage")
	hp_changed.emit(target)
	return true


## 命中帧结算（打击感 2026-12-03）：先播攻击方出手动作、等命中帧再 strike——反击与技能承伤的
## 统一出口（普攻正手走 do_attack 编排，含护卫分支）。等待期单位失效（读档等极端时序）返回 false
func strike_at_impact(striker: Unit, target: Unit, base_dmg: int, is_counter := false, guarded := false) -> bool:
	striker.play_action("attack")
	# 剑光特效（2026-12-05）：反击也是普攻（本函数全部调用点 is_counter=true），同一调度口径
	SkillVfx.schedule_attack_fx(striker, target, striker.action_impact_time("attack"))
	await get_tree().create_timer(striker.action_impact_time("attack")).timeout
	if not is_instance_valid(striker) or not is_instance_valid(target):
		return false
	return strike(striker, target, base_dmg, is_counter, guarded)


## 普攻结算编排：火纹式分步演出——
## 正手（命中/暴击独立掷骰，未命中无伤害；触发护卫时先走四拍援护演出；否则等攻击动画
## 命中帧再 strike——先出手后结算，顿帧冻在命中瞬间）→ 停 0.5s →
## 反击（仅正手命中才触发，先出手后结算同口径）→ 停 0.4s → 能力收尾 → 阵亡清理与收尾发信号回 main
## （本模块不碰 busy/units/UI）
func do_attack(attacker: Unit, target: Unit) -> void:
	attacker.face_toward(board.world_to_grid(target.position))  # 攻击时面向目标
	# ---- 攻击前能力宣告（2026-11-21 框架）：命中的攻击前天赋（奔袭/蓄势等）金色横幅——
	# 判定与 calc_damage 的 attack_bonus 同一份明细，宣告的天赋必定已计入本次伤害（预估=结算）
	if abilities != null:
		abilities.announce_pre_attack(attacker, target)
	# ---- 正手攻击步 ----
	var dmg := calc_damage(attacker, target)
	# 护卫（2026-11-19 框架裁定）：同队护卫在菱形 radius 内且本回合未承伤过时代为承受；
	# 仅在实际伤害 > 0 时触发（0 伤不消耗承伤次数）；承伤按护卫【自身防御】重算（预估=结算同走本段）
	var victim := target
	var guarded := false
	if abilities != null and dmg > 0:
		var g: Unit = abilities.guard_for(target)
		if g != target:
			victim = g
			guarded = true
			dmg = calc_damage(attacker, victim)
	# 攻击动作时机（打击感 2026-12-03 统一口径：先出手后结算，顿帧冻在命中瞬间）——
	# 无护卫：立即出手 → 等命中帧（预蓄→发力走完才结算）；
	# 有护卫：宣告期间攻击方蓄势不播动作，突进同帧出手——突进时长对齐攻击方命中帧，
	# 突进到位即"砍中"承伤者（与无护卫同一结算时点），见 _guard_announce_and_dash
	var guard_home: Array = []
	if guarded:
		guard_home = await _guard_announce_and_dash(attacker, target, victim)
	else:
		attacker.play_action("attack")  # 批次③：普攻动作（无动画层零副作用）
		# 剑光特效（2026-12-05）：出手同刻调度，触敌帧对齐下方 strike() 结算；策士由映射表排除
		SkillVfx.schedule_attack_fx(attacker, victim, attacker.action_impact_time("attack"))
		await get_tree().create_timer(attacker.action_impact_time("attack")).timeout
	if not is_instance_valid(attacker) or not is_instance_valid(victim):
		dead_cleanup.emit([target, victim, attacker])  # 等待期单位失效（读档等极端时序）→ 不做击打直接收尾
		attack_finished.emit(attacker)
		return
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
			await strike_at_impact(victim, attacker, cdmg, true)  # 反击先出手后结算（命中帧口径，同正手）
			if abilities != null and is_instance_valid(victim) and is_instance_valid(attacker):
				abilities.apply_counter_knockback(victim, attacker)  # 反击强化（胡敌）：反击后击退攻击方
			await get_tree().create_timer(0.4).timeout
	# ---- 能力收尾：再行动标记出手即清除；追击/溅射/击退对原目标结算（ability_resolver）----
	if attacker.re_action_pending:
		attacker.re_action_pending = false
	if abilities != null and is_instance_valid(attacker):
		await abilities.on_attack_landed(attacker, target, victim, hit)
	# ---- 阵亡处理与收尾（信号回 main）----
	# 英雄天赋死亡通报（奇袭/邪恶天才）：击杀归属 = attacker（含反击/追击/溅射造成的死亡）
	if abilities != null:
		abilities.notify_deaths([target, victim, attacker], attacker)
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
	# 镜头走信号回 main：推镜进行中改向突进落点（实际承伤/飘字位），无推镜则安全区内轻推（天然克制）。
	# 宣告期间攻击方蓄势不播动作——出手留给突进同帧（打击感 2026-12-03，命中帧与突进到位同步）
	guard_perform_started.emit(guard, intercept)
	vfx.spawn_skill_banner(guard.position, "护卫")
	vfx.flash_guard_rim(guard)
	vfx.spawn_guard_ring(intercept, guard.size)
	guard.play_action("cast")  # 迎击姿态（无 cast 动画时零副作用，静态单位照常）
	await get_tree().create_timer(0.35).timeout
	if not is_instance_valid(guard):
		return []
	# ② 突进：被保护者身前朝攻击者约 45% 距离处（连续位移不占格，近战/远程都成立），面向攻击者。
	# 突进时长对齐攻击方命中帧——突进到位与攻击"砍中"同帧（无护卫正手的同一结算时点口径），
	# 顿帧/震屏/白闪全体系一致；攻击方在突进同帧出手
	var impact_t := clampf(attacker.action_impact_time("attack"), 0.12, 0.30)
	guard.face_toward(board.world_to_grid(attacker.position))  # 先转向再冲刺（face_toward 读当前站位）
	guard.play_action("move")
	attacker.play_action("attack")
	# 剑光特效（2026-12-05）：突进同帧出手同刻调度，突进到位（=砍中承伤护卫）与触敌帧同拍
	SkillVfx.schedule_attack_fx(attacker, guard, impact_t)
	vfx.guard_afterimage(guard, home_pos, intercept)  # 冲刺残影（fire-and-forget，与补间同生同灭）
	vfx.guard_dash(guard, intercept, impact_t)
	await get_tree().create_timer(impact_t).timeout
	if not is_instance_valid(guard):
		return []
	guard.position = intercept  # 硬同步：strike 的飘字/闪光以 position 定位，补间被杀也要落点正确
	return [home_pos, home_facing]


## 护卫演出④：承受伤害（strike 内完成，飘字/盾蓝闪落在突进身位）后归位——
## 回原站位、恢复原朝向、回 idle。代伤致死【也归位】：拖着尸体回本站定再由 dead_cleanup
## 统一播阵亡——否则护卫在受害者身旁 0.45 格处倒地，两图大幅重叠像"图片重复"（2026-11-19 实证反馈）。
## 归位是 position 视觉层硬同步，不占格判定（anchor_cell 全程未变），反击/击退读到的站位口径不变。
func _guard_return(guard: Unit, home_pos: Vector2, home_facing: int) -> void:
	if not is_instance_valid(guard):
		return
	var dying := guard.hp <= 0
	guard.play_action("move")
	vfx.guard_dash(guard, home_pos, 0.20)
	await get_tree().create_timer(0.20).timeout
	if not is_instance_valid(guard):
		return
	guard.position = home_pos  # 硬同步：归位必须确定完成，后续反击/击退才读得到真实站位
	if dying:
		return  # 阵亡者不再恢复朝向/idle：death 播放拒绝一切前置动作切换，交由 dead_cleanup
	guard.restore_facing(home_facing)
	guard.play_action("idle")
