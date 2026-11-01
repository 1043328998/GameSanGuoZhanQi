class_name AbilityResolver
extends Node
## 兵种专属能力结算器 v2（第一期改造：触发类能力表驱动化）：
##
## 能力的两个新家：
##   触发类（护卫/追击/击退/溅射）= 效果枚举，挂载点 = classes.json 的 "effects" 字段
##     （与 skills.json 同一套写法：{"func": ..., 参数...}，按 func 查本文件注册表）。
##     注册表是这类特殊逻辑的唯一实现处；结算/预估/AI 共用同一入口，禁止另算口径。
##   条件/行动类（冲锋/不动增幅/反骑/再行动/再移动）= 仍走 abilities.json + 显式分支，
##     第二期迁入「带生效条件的 buff」体系后再下架这里的分支。
##
## 效果 func 一览（classes.json effects 可用值）：
##   {"func": "guard",          "radius": 1}        护卫：radius 格内友军被普攻时代为承受（按已算伤害原值转移）
##   {"func": "followup_damage","fixed": 2}         追击：普攻命中后追加 fixed 点固定伤害
##   {"func": "splash_damage", "fixed": 1, "radius": 1}  溅射：命中后对承伤者周围一圈所有单位追加 fixed 点固伤（含敌我）
##   {"func": "knockback",     "distance": 1, "threshold": 4}  击退：承伤者沿攻击方向退 distance 格（threshold>0 要求攻方本回合移动 ≥ threshold 格；落点非法则无效）

signal hp_changed(u: Unit)       # 追加伤害后刷新面板（main 接 hud.refresh_panel_if_showing）
signal dead_cleanup(list: Array) # 追加伤害致死统一清理（main 接 _remove_dead）

var board: GridBoard            # 注入：击退落位校验用
var units: Array                # 注入：护卫/溅射的目标扫描
var vfx: BattleVFX              # 注入：能力飘字演出
var class_defs: Dictionary = {} # 注入：职业表（classes.json，"effects" 挂载点在此读取）
var defs: Dictionary = {}       # 注入：abilities.json（兵种原生天赋 + 全部能力的描述文本）
var talent_defs: Dictionary = {} # 注入：talents.json（可解锁天赋目录；unit.talents 的 id 在此解析）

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
		"splash_damage": Callable(self, "_fx_splash_damage"),
		"knockback": Callable(self, "_fx_knockback"),
	}
	# 注意：guard 不在注册表——它参与「谁承伤」的判定（guard_for/guard_radius），不是命中后效果


## 职业的触发类效果列表（classes.json effects + 已解锁天赋的 effects 合并，天赋按 rank 取参数；
## 无挂载/无职业 = 空数组）
func _effects_of(u: Unit) -> Array:
	if u == null or not is_instance_valid(u) or u.class_id == "":
		return []
	var cdef: Dictionary = class_defs.get(u.class_id, {})
	var out: Array = cdef.get("effects", []).duplicate()
	for tid: Variant in u.talents:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		for eff: Variant in apply_rank(tdef, int(u.talents[tid])).get("effects", []):
			out.append(eff)
	return out


## 天赋定义按 rank 取生效参数（纯函数，headless 可测）：
## 顶层字段为基底（无 ranks = 恒定 rank 1，原样返回）；档位字段同名覆盖（条件/行动类改数值），
## 档位带 effects 则整组替换（触发类改数值）；rank 超界钳到末档
static func apply_rank(tdef: Dictionary, rank: int) -> Dictionary:
	var ranks: Array = tdef.get("ranks", [])
	if ranks.is_empty():
		return tdef
	var idx := clampi(rank - 1, 0, ranks.size() - 1)
	var out := tdef.duplicate()
	out.erase("ranks")
	for k: Variant in (ranks[idx] as Dictionary):
		out[k] = ranks[idx][k]
	return out


# ---- 条件/行动类能力（abilities.json 原生天赋 + talents.json 解锁天赋的多条目分支；第二期迁入条件 buff 体系）----

## 单位生效中的能力定义列表：兵种原生（abilities.json 按职业 id）在前，已解锁天赋按 rank 取参在后
func defs_of(u: Unit) -> Array:
	if u == null or not is_instance_valid(u):
		return []
	var out: Array = []
	var d: Dictionary = defs.get(u.class_id, {})
	if not d.is_empty():
		out.append(d)
	for tid: Variant in u.talents:
		var tdef: Dictionary = talent_defs.get(str(tid), {})
		if not tdef.is_empty():
			out.append(apply_rank(tdef, int(u.talents[tid])))
	return out


## 单位的能力定义（无则空字典）——单条口径保留给外部调用方；多条场景请用 defs_of
func def_of(u: Unit) -> Dictionary:
	if u == null or not is_instance_valid(u):
		return {}
	return defs.get(u.class_id, {})


## 主动攻击加成（普攻与预估/AI 共用；calc_damage 内调用）：
## no_move_atk + charge / charge_per_step + anti_cavalry 对骑兵的主动攻击部分，逐条求和
func attack_bonus(attacker: Unit, target: Unit) -> int:
	var bonus := 0
	for d: Dictionary in defs_of(attacker):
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
	return bonus


## 反击加成（calc_counter 内调用）：反骑单位反击+固定值，对骑兵反击+强化值，多条求和
func counter_bonus(defender: Unit, striker: Unit) -> int:
	var bonus := 0
	for d: Dictionary in defs_of(defender):
		if str(d.get("type", "")) != "anti_cavalry":
			continue
		bonus += int(d.get("cavalry_bonus" if _is_cavalry(striker, d) else "bonus", 0))
	return bonus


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


## 弓骑兵再移动剩余移动力（行动后调用；≤0 表示无再移动）
func bonus_move_remaining(u: Unit) -> int:
	for d: Dictionary in defs_of(u):
		if str(d.get("type", "")) == "bonus_move":
			return maxi(0, u.move - u.moved_cells)
	return 0


# ---- 触发类能力（classes.json effects 表驱动；注册表实现体在文件底部）----

## 护卫判定：victim 受击时，找同队最近的带 guard 效果者代替承受（不含自身；anchor 曼哈顿距离 ≤ radius）
## 返回代伤者（无则返回 victim 本身）——伤害数值不变（已对原目标算好），保证预估=结算
func guard_for(victim: Unit) -> Unit:
	var best: Unit = null
	var best_dist := 1 << 30
	for u: Unit in units:
		if not is_instance_valid(u) or u == victim or u.team != victim.team or u.hp <= 0:
			continue
		var radius := _guard_radius(u)
		if radius <= 0:
			continue
		var dist := (u.anchor_cell() - victim.anchor_cell()).length()
		if dist <= float(radius) and dist < best_dist:
			best_dist = dist
			best = u
	return best if best != null else victim


## 单位的效果护卫半径（无 guard 效果 = 0；多条取最大）
func _guard_radius(u: Unit) -> int:
	var r := 0
	for eff: Variant in _effects_of(u):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "guard":
			r = maxi(r, int(eff.get("radius", 1)))
	return r


## 普攻命中后能力入口（do_attack 反击步之后调用）：
## 逐条结算攻击方 effects 里的触发类效果（追击/溅射/击退）；致死与面板刷新走本文件信号
func on_attack_landed(attacker: Unit, target: Unit, victim: Unit, landed: bool) -> void:
	if not landed or not is_instance_valid(victim) or victim.hp <= 0:
		return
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


## ---- 效果函数（触发类能力实现体；每个函数的参数即 effects 表里的字段） ----

## followup_damage：追击——对实际承伤者追加 fixed 点固定伤害（无视防御，不可暴击）
func _fx_followup_damage(ctx: AbilityContext, params: Dictionary) -> void:
	var t: Unit = ctx.victim
	if not is_instance_valid(t) or t.hp <= 0:
		return
	var fixed := int(params.get("fixed", 0))
	if fixed <= 0:
		return
	vfx.spawn_damage_text(t.position, fixed, false, false, false)
	t.take_damage(fixed)
	flash_and_emit(t)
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
	for u: Unit in victims:
		vfx.spawn_damage_text(u.position, fixed, false, false, false)
		u.take_damage(fixed)
		flash_and_emit(u)
		await get_tree().create_timer(0.2).timeout
	if not victims.is_empty():
		dead_cleanup.emit(victims)


## knockback：击退——承伤者沿攻击方向（主导轴）退 distance 格；
## threshold > 0 时要求攻方本回合移动 ≥ threshold 格（冲锋击退）；落点不合法（界外/不可通过/被占用）则原地不动
func _fx_knockback(ctx: AbilityContext, params: Dictionary) -> void:
	var t: Unit = ctx.victim
	if not is_instance_valid(t) or t.hp <= 0:
		return
	var dist := int(params.get("distance", 1))
	var threshold := int(params.get("threshold", 0))
	if threshold > 0 and ctx.attacker.moved_cells < threshold:
		return
	var from := ctx.attacker.anchor_cell()
	var tc := t.anchor_cell()
	var d := tc - from
	var dir := Vector2i(signi(d.x), 0) if abs(d.x) >= abs(d.y) else Vector2i(0, signi(d.y))
	if dir == Vector2i.ZERO:
		return
	var dest := tc + dir * dist
	if Rules.birth_valid(dest, t.size, board, units):
		t.position = board.grid_to_world(dest)
		t.face_toward(from)
		vfx.spawn_buff_text(t.position, "击退", true)


## 统一反馈：受击白闪 + 面板刷新
func flash_and_emit(u: Unit) -> void:
	vfx.flash_hit(u)
	hp_changed.emit(u)
