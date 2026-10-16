class_name AIController
extends Node
## 敌人回合 AI（Step 2.5 从 main.gd 迁出）：评分制战术决策族。
## 注入 main/board/targeting/resolver 引用与 skill_defs 字典；units/game_over 经 main 引用动态读
## （main.units 会被测试与读档整体重赋值，不经注入快照）；施法/普攻回 main._cast_skill/_do_attack（async）。
## 集火目标 focus_target 由本模块自有：回合开始选定、回合结束清空，生命周期 = 一个敌人回合。

# 队伍标记：与 main.gd / 关卡 JSON 同步（字符串字面量，改动需三处同改）
const TEAM_PLAYER := "player"
const TEAM_ENEMY := "enemy"

var main: Main            # 组合根：读 units/game_over，回调 _cast_skill/_do_attack
var board: GridBoard
var targeting: Targeting
var resolver: CombatResolver
var skill_defs: Dictionary = {}  # 技能 id -> 定义字典（main 加载后注入的共享引用）
# AI 性格（阶段 6 外置）：main 按关卡 JSON "ai_profile" 字段（缺省 standard）从 data/ai_profiles.json
# 选出后注入。所有评分常量改经 w() 读取；profile 缺键/整个缺失时 fallback = 阶段 2 反标定值，行为零变化
var profile: Dictionary = {}


## profile 权重读取：缺键回退 fallback（fallback 恒等于阶段 2 硬编码值，保证旧档/缺配行为不变）
func w(key: String, fallback: float) -> float:
	return float(profile.get(key, fallback))

# 回合集火目标：回合开始选定、回合结束清空；全场敌人共享同一集火对象——简化集火（不做仇恨管理）
var focus_target: Unit = null


## 敌人回合主体（main 的 _run_enemy_turn 薄包装调用）：选集火目标 → 停顿 → 逐敌行动
## 回合状态切换/按钮/玩家侧回复等 UI 与状态收尾留在 main（方案约定阶段 3 前仍由 main 发起）
func run_enemy_turn() -> void:
	# 回合集火目标：全场广播给 focus_target，本回合所有敌人共享
	focus_target = pick_focus_target()
	await get_tree().create_timer(0.4).timeout
	for enemy in main.units.duplicate():
		if main.game_manager.game_over:
			return
		if not is_instance_valid(enemy) or enemy.team != TEAM_ENEMY:
			continue
		await enemy_act(enemy)
		if main.game_manager.game_over:
			return
	# 敌人回合结束：清集火目标（生命周期 = 本回合）
	focus_target = null


## 每回合 MP 回复量（Stage 2.2 被动体系，替代固定 +3）：
## = max(1, ceil(max_mp × 0.1)) + 被动 mp_regen 加成；max_mp=0 不回
## 即默认缓慢恢复上限的 10%（至少 1 点）；被动与未来其他途径（装备/地形/Buff）在此累加
func mp_regen_amount(u: Unit) -> int:
	if u.max_mp <= 0:
		return 0
	return maxi(1, int(ceil(u.max_mp * 0.1))) + u.mp_regen_bonus


## 回合集火目标：耐久 = hp + def×2，取全场最低的玩家单位
## 语义：脆皮先死——全体敌人本回合优先攻击同一目标（简化集火，不做仇恨管理）
func pick_focus_target() -> Unit:
	var best: Unit = null
	var best_dur := 1 << 30
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER:
			continue
		var dur := u.hp + u.def * 2
		if dur < best_dur:
			best_dur = dur
			best = u
	return best


## 敌方对某目标的"本回合预计伤害"：普攻与所有可用主动技（冷却 0 且 MP 够）的公式伤害取最大
## 启发式简化：只看武器威力不算站位射程（评分阶段尚未选落点），落点阶段再保证够得着
func enemy_expected_damage(enemy: Unit, target: Unit) -> int:
	var best := resolver.calc_damage(enemy, target)
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) != "active" or str(sdef.get("kind", "")) != "damage":
			continue  # 敌方决策只考虑伤害技（heal/aoe 不纳入，见报告遗留限制）
		if int(enemy.cooldowns.get(sid, 0)) > 0 or enemy.mp < int(sdef.get("mp_cost", 0)):
			continue
		best = maxi(best, resolver.calc_skill_damage(enemy, target, sdef))
	return best


## 单目标评分（enemy_act ① 与机会攻击 ②.5 共用，调平衡只改这里）：
## 期望伤害 + 残血补刀倾向 - 反击成本 - 距离成本 + 可击杀大奖 + 集火加成
func enemy_target_score(enemy: Unit, u: Unit) -> float:
	const SCORE_KILL := 100.0        # 可击杀奖励（本回合预计伤害 ≥ 目标 hp）
	const SCORE_DMG := 1.0           # 每点期望伤害
	const SCORE_WOUNDED := 0.3       # 每点已损生命（残血补刀倾向）
	const SCORE_COUNTER := 0.6       # 每点自身要承受的反击伤害（惩罚）
	const SCORE_DIST := 0.5          # 每点曼哈顿距离（接近成本）
	const SCORE_FOCUS := 30.0        # 目标是本回合集火对象
	var expected: int = enemy_expected_damage(enemy, u)
	var counter: int = resolver.calc_counter(u, enemy)
	var score: float = expected * w("dmg_weight", SCORE_DMG) + float(u.max_hp - u.hp) * w("hp_weight", SCORE_WOUNDED) \
		- float(maxi(0, counter)) * w("counter_weight", SCORE_COUNTER) \
		- float(Rules.unit_distance(enemy, u)) * w("dist_weight", SCORE_DIST)
	if expected >= u.hp:
		score += w("kill_bonus", SCORE_KILL)  # 可击杀：最大优先级项
	if focus_target != null and u == focus_target:
		score += w("focus_bonus", SCORE_FOCUS)
	return score


## 与 get_reachable 同规则的 BFS（带步数）：整 footprint 可通过才前进，落点整体验证
## path_blocked = 敌方占位（穿越禁）；land_blocked = 全部单位占位（仅禁落点）；返回 锚点->步数（AI 落点评分用）
func bfs_distances(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, land_blocked: Dictionary) -> Dictionary:
	var visited := {from: 0}   # BFS 访问标记（含可穿越的友军格，仅用于扩展前沿）
	var dist := {from: 0}      # 结果：仅"可落点"格 -> 步数（AI 落点评分遍历这个）
	var frontier: Array[Vector2i] = [from]
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not frontier.is_empty():
		var cur: Vector2i = frontier.pop_front()
		var d: int = visited[cur]
		if d >= move_points:
			continue
		for dir: Vector2i in dirs:
			var nxt: Vector2i = cur + dir
			if visited.has(nxt) or not board._footprint_enterable(nxt, unit_size, path_blocked):
				continue
			visited[nxt] = d + 1
			frontier.append(nxt)  # 友军占位格可穿越，照常扩展前沿
			if not board._footprint_blocked(nxt, unit_size, land_blocked):
				dist[nxt] = d + 1  # 整 footprint 无占位才记入落点候选
	return dist


## 四邻内玩家单位数（落点"避免被围"惩罚项用）
func adjacent_player_count(cell: Vector2i) -> int:
	var count := 0
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for dir: Vector2i in dirs:
		var u := Rules.unit_at(cell + dir, main.units)
		if u != null and is_instance_valid(u) and u.team == TEAM_PLAYER:
			count += 1
	return count


## 单个敌人的行动（Stage 2.3 评分制战术 AI，替代旧的"追最近目标"）：
## ① 对每名玩家单位算目标评分（可击杀/伤害/残血/反击成本/距离/集火）取最高分者
## ② 在可达格中按落点评分（够得着/森林/被围/步数）选落点；够不着就沿 BFS 尽量靠近，本回合不攻击
## ③ 到点后再决策：技能点杀 > 射程优势（站远处无反击）> 普攻；技能走 main._cast_skill（await，自管 busy）
func enemy_act(enemy: Unit) -> void:
	# ---- 落点评分常量（目标评分常量在 enemy_target_score 里，两处分开调；阶段 6 起经 w() 读 profile） ----
	const CELL_CAN_HIT := 40.0       # 落点能攻击到目标（硬性前提；打不到的格子只在够不着时用于靠近）
	const CELL_FOREST := 12.0        # 森林格（防御加成 +2）
	const CELL_ADJ_PENALTY := 2.0    # 每个相邻玩家单位（避免被围）
	const CELL_STEP := 0.2           # 每步移动成本（省移动力）
	var can_hit_bonus := w("can_hit_bonus", CELL_CAN_HIT)
	var forest_bonus := w("forest_bonus", CELL_FOREST)
	var adj_penalty := w("adj_penalty", CELL_ADJ_PENALTY)
	var step_cost := w("step_cost", CELL_STEP)
	var enemy_cell := board.world_to_grid(enemy.position)
	# ---- ① 目标评分 ----
	var best_target: Unit = null
	var best_score := -1e9
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER:
			continue
		var score: float = enemy_target_score(enemy, u)
		if score > best_score:
			best_score = score
			best_target = u
	if best_target == null:
		return
	# ---- ② 治疗判定（最高优先）：有残血友军 → 移动到射程内施放治疗，本回合到此结束 ----
	if await enemy_try_heal(enemy):
		return
	# ---- ②.5 机会攻击（台账 #24）：先算有效射程与可达集——
	# 若本回合无论如何移动都够不着 best_target（如远处可击杀残血），而射程内有其他玩家单位，
	# 则改打够得着的最优者；否则会出现"贴身敌人不打、全程追远处残血"的呆滞感（泰坦类慢速大单位尤其明显）。
	# 若 best_target 本回合可达（含移动后），不干预——保留追杀优先级
	var eff_range := enemy.range
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) == "active" and str(sdef.get("kind", "")) == "damage" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(sdef.get("mp_cost", 0)):
			eff_range = maxi(eff_range, int(sdef.get("range", 1)))
	var dist_map := bfs_distances(enemy_cell, enemy.move, enemy.size, Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	var best_reach := eff_range + 1  # best_target 本回合可达的最近边缘距离（> eff_range = 够不着）
	for c: Vector2i in dist_map:
		best_reach = mini(best_reach, Rules.anchor_unit_distance(c, enemy.size, best_target))
	if best_reach > eff_range:
		var alt: Unit = null
		var alt_score := -1e9
		for u: Unit in main.units:
			if not is_instance_valid(u) or u.team != TEAM_PLAYER:
				continue
			if Rules.unit_distance(enemy, u) > eff_range:
				continue  # 只考虑当前站位就够得着的目标
			var s: float = enemy_target_score(enemy, u)
			if s > alt_score:
				alt_score = s
				alt = u
		if alt != null:
			best_target = alt
	# ---- ③ AOE 判定：最佳落点能覆盖密集玩家则施放，本回合到此结束 ----
	if await enemy_try_aoe(enemy, best_target):
		return
	# ---- ④ 落点评分（可达格中够得着目标的格子；有效射程与可达集在 ②.5 已算好） ----
	var best_cell := enemy_cell
	var best_cell_score := -1e9
	var any_can_hit := false
	for c: Vector2i in dist_map:
		var can_hit := Rules.anchor_unit_distance(c, enemy.size, best_target) <= eff_range
		var score: float = -float(dist_map[c]) * step_cost \
			- float(adjacent_player_count(c)) * adj_penalty
		if can_hit:
			score += can_hit_bonus
			any_can_hit = true
		if board.get_terrain_at(c) == GridBoard.Terrain.FOREST:
			score += forest_bonus
		if score > best_cell_score:
			best_cell_score = score
			best_cell = c
	# 没有任何可达格够得着目标 → 本回合放弃攻击，沿 BFS 向目标尽量靠近（旧逻辑）
	if not any_can_hit:
		best_cell = enemy_cell
		var best_dist := Rules.unit_distance(enemy, best_target)
		for c: Vector2i in dist_map:
			var d := Rules.anchor_unit_distance(c, enemy.size, best_target)
			if d < best_dist:
				best_dist = d
				best_cell = c
	# ---- ⑤ 移动（BFS 寻路 + Tween 平滑移动；玩家单位同样阻挡路径，敌人不能穿过我方） ----
	await enemy_move_to(enemy, best_cell)
	if main.game_manager.game_over or not is_instance_valid(best_target):
		return
	# ---- ⑥ 到点决策：普攻 / 单体伤害技，拆到 enemy_pick_attack ----
	await enemy_pick_attack(enemy, best_target)


## 敌人移动执行：目标格 != 当前格时 BFS 寻路 + Tween 平滑移动 + 节奏停顿；返回是否发生了移动
func enemy_move_to(enemy: Unit, cell: Vector2i) -> bool:
	var from := board.world_to_grid(enemy.position)
	if cell == from:
		return false
	var path := board.find_path(from, cell, enemy.size, Rules.path_blocked(enemy, main.units))
	if path.is_empty():
		return false  # 防御：不可达（正常不会发生，落点均来自同一 BFS 可达集）
	var tw := create_tween()
	for p: Vector2i in path:
		# 敌人移动同样逐段更新朝向（与玩家移动一致）
		tw.tween_callback(Callable(enemy, "face_toward").bind(p))
		tw.tween_property(enemy, "position", board.grid_to_world(p), 0.12)
	await tw.finished
	await get_tree().create_timer(0.15).timeout
	return true


## 敌方治疗判定（最高优先，行动②）：
## 有可用 heal 技（冷却0、MP够）且全场友方（含自己）存在 hp/max_hp ≤ 60% 者 →
## 选血量比最低者，移动到其射程内（站位按 森林/邻敌/步数 打分）施放治疗，返回 true；
## 无残血友军或本回合移动也够不到其射程内 → 返回 false（回退常规流程，不浪费 MP）
func enemy_try_heal(enemy: Unit) -> bool:
	const HEAL_TRIGGER := 0.6     # 友军血量百分比触发线
	const CELL_FOREST := 12.0     # 治疗站位同样偏好森林（与落点评估同权重）
	const CELL_ADJ_PENALTY := 2.0
	const CELL_STEP := 0.2
	var heal_trigger := w("heal_urgency", HEAL_TRIGGER)
	var forest_bonus := w("forest_bonus", CELL_FOREST)
	var adj_penalty := w("adj_penalty", CELL_ADJ_PENALTY)
	var step_cost := w("step_cost", CELL_STEP)
	# 可用 heal 技（一般只有一个，取第一个）
	var sdef: Dictionary = {}
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("type", "active")) == "active" and str(cand.get("kind", "")) == "heal" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("mp_cost", 0)):
			sdef = cand
			break
	if sdef.is_empty():
		return false
	# 全场友方（含自己）中血量百分比最低者
	var ally: Unit = null
	var best_ratio := 1.0
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != enemy.team:
			continue
		var ratio := float(u.hp) / maxi(1, u.max_hp)
		if ratio < best_ratio:
			best_ratio = ratio
			ally = u
	if ally == null or best_ratio > heal_trigger:
		return false  # 没有残血友军，不施放
	# 可达站位：BFS 格中距友军 ≤ 治疗射程者（格到单位 footprint 距离），按落点风格打分取最佳
	var rng: int = int(sdef.get("range", 1))
	var dist_map := bfs_distances(board.world_to_grid(enemy.position), enemy.move, enemy.size, Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	var best_cell := Vector2i(-1, -1)
	var best_score := -1e9
	for c: Vector2i in dist_map:
		if Rules.anchor_unit_distance(c, enemy.size, ally) > rng:
			continue
		var score: float = -float(dist_map[c]) * step_cost \
			- float(adjacent_player_count(c)) * adj_penalty
		if board.get_terrain_at(c) == GridBoard.Terrain.FOREST:
			score += forest_bonus
		if score > best_score:
			best_score = score
			best_cell = c
	if best_cell.x < 0:
		return false  # 本回合移动也够不到治疗射程，放弃治疗走常规流程
	await enemy_move_to(enemy, best_cell)
	if main.game_manager.game_over or not is_instance_valid(ally):
		return true  # 已为治疗目的移动过，本回合不再做别的
	await main._cast_skill(enemy, sdef, ally)
	return true


## 敌方 AOE 判定（行动③）：按技能 center 字段分派评估对象——
## cell：遍历全图合法落点（复用玩家侧合法性：可行走、无单位、十字内至少一名玩家）
## self：以每个可达格为"移动后的自身格"评估十字命中（走位即调整站位）
## unit：遍历玩家单位，以各单位格为中心评估十字命中
## 得分 = 总期望伤害 + 15×击杀数；放行阈值（按模式）达标 → 移动（如需）→ 施放，返回 true
func enemy_try_aoe(enemy: Unit, fallback_target: Unit) -> bool:
	# 可用 aoe 技（取第一个）
	var sdef: Dictionary = {}
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("type", "active")) == "active" and str(cand.get("kind", "")) == "aoe" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("mp_cost", 0)):
			sdef = cand
			break
	if sdef.is_empty():
		return false
	var rng: int = int(sdef.get("range", 1))
	var center_mode := str(sdef.get("center", "cell"))
	# 阈值基准：对评分胜出目标（fallback_target）的 max(普攻期望, 最佳单体技伤害)（当前站位估算）
	var single_best := resolver.calc_damage(enemy, fallback_target)
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("type", "active")) == "active" and str(cand.get("kind", "")) == "damage" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("mp_cost", 0)):
			single_best = maxi(single_best, resolver.calc_skill_damage(enemy, fallback_target, cand))
	var dist_map := bfs_distances(board.world_to_grid(enemy.position), enemy.move, enemy.size, Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	var best_center := Vector2i(-1, -1)
	var best_stage := Vector2i(-1, -1)
	var best_score := -1.0
	var best_hits := 0
	var best_kills := 0
	var best_unit: Unit = null  # unit 模式的施法目标
	if center_mode == "self":
		# 自身中心：评估每个可达格作为移动后的自身格（含原地）；
		# 命中面积 = footprint 各格十字并集（targeting.aoe_area_cells 统一出口，与玩家侧结算同口径）
		for sc: Vector2i in dist_map:
			var victims := targeting.aoe_victims(enemy, sdef, sc, TEAM_PLAYER)
			if victims.is_empty():
				continue
			var st := enemy_aoe_score(enemy, victims, sdef)
			if st["score"] > best_score:
				best_score = st["score"]
				best_center = sc
				best_stage = sc  # self 模式走到哪中心就在哪
				best_hits = victims.size()
				best_kills = st["kills"]
	elif center_mode == "unit":
		# 单位中心：以每个玩家单位所在格为中心，走位到其射程内施放
		for u: Unit in main.units:
			if not is_instance_valid(u) or u.team != TEAM_PLAYER:
				continue
			var pc := board.world_to_grid(u.position)
			var victims := targeting.aoe_victims(enemy, sdef, pc, TEAM_PLAYER)
			if victims.is_empty():
				continue
			var stage := enemy_find_stage(dist_map, pc, rng, u)
			if stage.x < 0:
				continue  # 本回合移动也够不到该单位的射程
			var st := enemy_aoe_score(enemy, victims, sdef)
			if st["score"] > best_score:
				best_score = st["score"]
				best_center = pc
				best_stage = stage
				best_hits = victims.size()
				best_kills = st["kills"]
				best_unit = u
	else:
		# 落点中心：现有逻辑——全图合法落点
		for y in board.grid_height:
			for x in board.grid_width:
				var c := Vector2i(x, y)
				if not board.is_passable(c, enemy.size) or Rules.unit_at(c, main.units) != null:
					continue
				var victims := targeting.aoe_victims(enemy, sdef, c, TEAM_PLAYER)
				if victims.is_empty():
					continue
				var stage := enemy_find_stage(dist_map, c, rng)
				if stage.x < 0:
					continue  # 本回合移动也覆盖不到这个落点
				var st := enemy_aoe_score(enemy, victims, sdef)
				if st["score"] > best_score:
					best_score = st["score"]
					best_center = c
					best_stage = stage
					best_hits = victims.size()
					best_kills = st["kills"]
	if best_center.x < 0:
		return false
	# 放行条件（按模式）：self 要求"命中≥2 或有击杀"且总价值不低于单体方案；unit/cell 保持原阈值
	var ok := false
	if center_mode == "self":
		ok = (best_hits >= 2 or best_kills >= 1) and best_score >= float(single_best)
	else:
		ok = best_score >= float(single_best) or best_hits >= 2
	if not ok:
		return false
	await enemy_move_to(enemy, best_stage)
	if main.game_manager.game_over:
		return true
	if center_mode == "unit" and (best_unit == null or not is_instance_valid(best_unit)):
		return true  # 目标已阵亡：走位过但不再施放
	# 施法目标：self 传 null（中心=自己格）、unit 传目标单位、cell 传中心格
	var cast_target: Variant = null
	if center_mode == "unit":
		cast_target = best_unit
	elif center_mode == "cell":
		cast_target = best_center
	await main._cast_skill(enemy, sdef, cast_target)
	return true


## aoe 落点得分：总期望伤害 + 15×击杀数（enemy_try_aoe 三种模式共用）
func enemy_aoe_score(enemy: Unit, victims: Array, sdef: Dictionary) -> Dictionary:
	const AOE_KILL_SCORE := 15.0
	var total := 0
	var kills := 0
	for v: Unit in victims:
		var vdmg := resolver.calc_skill_damage(enemy, v, sdef)
		total += vdmg
		if vdmg >= v.hp:
			kills += 1
	return {"total": total, "kills": kills, "score": float(total) + float(kills) * w("aoe_kill_bonus", AOE_KILL_SCORE)}


## aoe 走位站位：可达格中距中心 ≤ 技能射程的最佳格（森林/邻敌/步数打分），无则返回 (-1,-1)
## center_unit 非空时按"格到单位 footprint 距离"判定（unit 中心模式），否则按格到格曼哈顿（cell 落点模式）
func enemy_find_stage(dist_map: Dictionary, center_cell: Vector2i, rng: int, center_unit: Unit = null) -> Vector2i:
	const CELL_FOREST := 12.0
	const CELL_ADJ_PENALTY := 2.0
	const CELL_STEP := 0.2
	var forest_bonus := w("forest_bonus", CELL_FOREST)
	var adj_penalty := w("adj_penalty", CELL_ADJ_PENALTY)
	var step_cost := w("step_cost", CELL_STEP)
	var stage := Vector2i(-1, -1)
	var stage_score := -1e9
	for sc: Vector2i in dist_map:
		var in_range := (Rules.cell_unit_distance(sc, center_unit) <= rng) if center_unit != null else (Rules.manhattan(sc, center_cell) <= rng)
		if not in_range:
			continue
		var s: float = -float(dist_map[sc]) * step_cost \
			- float(adjacent_player_count(sc)) * adj_penalty
		if board.get_terrain_at(sc) == GridBoard.Terrain.FOREST:
			s += forest_bonus
		if s > stage_score:
			stage_score = s
			stage = sc
	return stage


## 到点出招决策（行动⑥，普攻 / 单体伤害技）：
## 规则一：技能可击杀而普攻不能 → 用技能；规则二：射程优势（普攻够不着、技能够得着
## 且伤害 ≥ 普攻七成，站远处无反击）→ 用技能；否则普攻（免费）；
## 兜底：普攻够不着但技能够得着 → 用技能。已行动返回 true，什么都没做返回 false
func enemy_pick_attack(enemy: Unit, target: Unit) -> bool:
	var dist_now := Rules.unit_distance(enemy, target)
	var basic_dmg := resolver.calc_damage(enemy, target)
	var basic_can_hit := dist_now <= enemy.range
	var basic_kill := basic_can_hit and basic_dmg >= target.hp
	var best_skill: Dictionary = {}
	var best_skill_dmg := 0
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) != "active" or str(sdef.get("kind", "")) != "damage":
			continue
		if int(enemy.cooldowns.get(sid, 0)) > 0 or enemy.mp < int(sdef.get("mp_cost", 0)):
			continue
		if dist_now > int(sdef.get("range", 1)):
			continue
		var sdmg := resolver.calc_skill_damage(enemy, target, sdef)
		if sdmg > best_skill_dmg:
			best_skill_dmg = sdmg
			best_skill = sdef
	if not best_skill.is_empty() and not basic_kill and best_skill_dmg >= target.hp:
		# 规则一：技能可击杀而普攻不能 → 用技能（含"普攻够不着只能技能"的情形）
		await main._cast_skill(enemy, best_skill, target)
		return true
	if not best_skill.is_empty() and not basic_can_hit:
		# 规则二：射程优势——普攻够不着、技能够得着（站在目标反击距离外则无反击），且伤害不低于普攻七成
		# 注：本引擎反击只看双方站位（resolver.calc_counter），同一落点上技能与普攻吃不吃反击相同，
		# 所以"普攻会吃反击而技能不会"实际体现为"站远处用远程技白嫖近战"，即本分支
		if best_skill_dmg >= int(ceil(basic_dmg * w("skill_range_ratio", 0.7))):
			await main._cast_skill(enemy, best_skill, target)
			return true
	if basic_can_hit:
		await main._do_attack(enemy, target)  # 普攻免费：无击杀/射程优势时默认
		return true
	if not best_skill.is_empty():
		await main._cast_skill(enemy, best_skill, target)  # 兜底：普攻够不着但技能够得着
		return true
	return false
