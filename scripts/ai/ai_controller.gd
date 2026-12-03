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
var executor: SkillExecutor   # 阶段 A 接线：技能伤害评估统一走 preview_damage（表驱动，与结算同函数）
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
	# 到期降级先行（2026-11-28 实报修复）：统一在敌方回合开始结算一遍，而不是等各单位轮到自己行动
	# 时才降级——否则显示"0回合后解除"的整个玩家阶段里单位仍滞留警戒，且行动序列靠后的单位把降级
	# 拖到敌方回合末尾，观感即"回合数到了却不切换"。降级后本回合立即按 default 行动（主动出击）
	expire_turn_limited()
	# 回合集火目标：全场广播给 focus_target，本回合所有敌人共享
	focus_target = pick_focus_target()
	await get_tree().create_timer(0.4).timeout
	for enemy in main.units.duplicate():
		if main.game_manager.game_over:
			return
		if not is_instance_valid(enemy) or enemy.team != TEAM_ENEMY or enemy.hp <= 0:  # 尸体（阵亡演出中）不行动
			continue
		await main.focus_camera_on(enemy)  # 镜头跟随：行动前平移到该敌人（视野内则不动），看不到行动的问题
		await enemy_act(enemy)
		if main.event_runner != null and not main.event_runner.is_idle():
			# 到格触发（拍板⑦：行动后判定）：纯移动/原地待机的抵达判定已在行动末尾 upkeep 入队，
			# 于此步间安全序列点播出（出手分支由 main._finish_action 的 drain 播完，此处空转不进来）
			await main.event_runner.drain()
		main._refresh_capture_point_marks()  # 2026-12-01 拍板⑥：敌方到点即时夺取/摘除（refresh 内联持有结算）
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
	# 2026-11-20 框架规则（设计.xlsx v6）：固定回蓝——兵种表 mp_regen（策士系 2，其余 1）+ 被动加成
	return u.mp_regen + u.mp_regen_bonus


## 回合集火目标：耐久 = hp + def×2，取全场最低的玩家单位
## 语义：脆皮先死——全体敌人本回合优先攻击同一目标（简化集火，不做仇恨管理）
func pick_focus_target() -> Unit:
	var best: Unit = null
	var best_dur := 1 << 30
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:  # 尸体不参与集火
			continue
		var dur := u.hp + u.eff_def() * 2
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
		if str(sdef.get("gameplay", {}).get("type", "active")) != "active" or str(sdef.get("params", {}).get("target", "")) != "unit_enemy":
			continue  # 敌方决策只考虑单体伤害技（治疗/aoe 不纳入，见报告遗留限制）
		if int(enemy.cooldowns.get(sid, 0)) > 0 or enemy.mp < int(sdef.get("params", {}).get("mp_cost", 0)):
			continue
		best = maxi(best, executor.preview_damage(enemy, target, sdef))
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


## ②.5 共用：本回合移动后是否够得着目标（可达集中存在能命中目标的锚点格）。
## 射程形状感知（cross 打不到斜向 / hollow 贴脸死角都算够不着），与 ④ 落点评分同一 can_hit_unit_at 口径
func _can_reach_after_move(dist_map: Dictionary, enemy: Unit, target: Unit, eff_range: int) -> bool:
	for c: Vector2i in dist_map:
		if targeting.can_hit_unit_at(c, enemy.size, eff_range, enemy.range_pattern, target):
			return true
	return false



## BFS 落点可达表（带步数）走棋盘统一出口 GridBoard.bfs_landing_map（2026-10-29 起本模块不再自带实现）：
## path_blocked = 敌方占位（穿越禁）；land_blocked = 全部单位占位（仅禁落点）；返回 锚点->步数（AI 落点评分用）


## 四邻内玩家单位数（落点"避免被围"惩罚项用）
func adjacent_player_count(cell: Vector2i) -> int:
	var count := 0
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for dir: Vector2i in dirs:
		var u := Rules.unit_at(cell + dir, main.units)
		if u != null and is_instance_valid(u) and u.hp > 0 and u.team == TEAM_PLAYER:
			count += 1
	return count


## 锚点 footprint 是否覆盖任一可夺取辎重点格（拍板⑤ 敌方 AI 占领权重用，与占点判定同 footprint 口径）
func _covers_capture_point(anchor: Vector2i, usz: int, point_cells: Dictionary) -> bool:
	for dy in range(usz):
		for dx in range(usz):
			if point_cells.has(Vector2i(anchor.x + dx, anchor.y + dy)):
				return true
	return false


## 到期降级全场结算（2026-11-28 实报修复）：ai_turns > 0 且全局回合数越过 start+turns → 转 default。
## 由 run_enemy_turn 在回合开始统一调用；enemy_act 内的单点判定保留作兜底（直调入口/多动角色复检）。
## 全局回合计数：不自减紊乱；ai_start_turn 存绝对值，读档不漂移
func expire_turn_limited() -> void:
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_ENEMY or u.hp <= 0:
			continue
		if u.ai_turns > 0 and main.game_manager.turn_no >= u.ai_start_turn + u.ai_turns:
			u.ai_type = "default"


## 单角色 AI 调度器（2026-11-26 AI 类型批次）：每单位独立行为类型，前置两个统一钩子——
## ① 到期降级：ai_turns > 0 且全局回合数越过 start+turns → 自动转 default（判定本体 = expire_turn_limited，
##    敌方回合开始已全场结算；此处单点复检兜底直调入口）
## ② 警戒触发：alert 在自己回合开始时查危险区，有存活玩家单位停留 → 永久转 default，本回合立即按默认行动
## 之后按 ai_type 分派：default 走原评分管线（enemy_act_default），turret/hold/advance/guard 为新增分支
func enemy_act(enemy: Unit) -> void:
	if enemy.ai_turns > 0 and main.game_manager.turn_no >= enemy.ai_start_turn + enemy.ai_turns:
		enemy.ai_type = "default"
	if enemy.ai_type == "alert" and _alert_triggered(enemy):
		enemy.ai_type = "default"  # 永久转化（一次性哨戒 → 参战）
	match enemy.ai_type:
		"turret":
			await enemy_act_turret(enemy)
		"hold":
			await enemy_act_hold(enemy)
		"advance":
			await enemy_act_advance(enemy)
		"guard":
			await enemy_act_guard(enemy)
		"alert":
			main.action_end_upkeep(enemy)  # 未触发：潜伏不动（upkeep 照算：DoT/医师光环）
		_:
			await enemy_act_default(enemy)


## 全场玩家单位中目标评分最高者（enemy_act_default ① 抽出的共用件，turret/hold/advance 复用）
func pick_best_target(enemy: Unit) -> Unit:
	var best_target: Unit = null
	var best_score := -1e9
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:  # 尸体不评分
			continue
		var score: float = enemy_target_score(enemy, u)
		if score > best_score:
			best_score = score
			best_target = u
	return best_target


## 到点机会攻击（enemy_act_default ⑥.5 抽出的共用件，turret/advance 复用）：
## 当前站位射程内（含有效射程技）最优玩家单位，够得着就打，返回是否已出手
func enemy_opportunity_attack(enemy: Unit) -> bool:
	var eff_range: int = main.threat_map.eff_range_of(enemy)
	var alt: Unit = null
	var alt_score := -1e9
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:  # 尸体不作机会攻击目标
			continue
		if not targeting.can_hit_unit(enemy, eff_range, enemy.range_pattern, u):
			continue  # 只考虑当前站位够得着的目标（射程形状口径）
		var s: float = enemy_target_score(enemy, u)
		if s > alt_score:
			alt_score = s
			alt = u
	if alt == null:
		return false
	await enemy_pick_attack(enemy, alt)
	return true


## 炮台（turret）：永不移动，原地攻击或使用技能（含治疗/AOE 判定，均限当前站位 anchor_only）。
## 无出手 → 行动结束 upkeep（与 default 未出手分支同口径）
func enemy_act_turret(enemy: Unit) -> void:
	var anchor := board.world_to_grid(enemy.position)
	if await enemy_try_heal(enemy, anchor):
		return
	var best_target := pick_best_target(enemy)
	if best_target != null:
		if await enemy_try_aoe(enemy, best_target, anchor):
			return
		if await enemy_pick_attack(enemy, best_target):
			return
		if await enemy_opportunity_attack(enemy):
			return
	main.action_end_upkeep(enemy)


## 坚守原地（hold）：未到达 ai_point 前纯移动不主动出手（沿引导场朝目标点推进）；
## 到达后驻防 = 炮台逻辑（不挪窝，原地攻击/技能）。ai_point 未设置 → 退化为炮台（驻守出生位）
func enemy_act_hold(enemy: Unit) -> void:
	if enemy.ai_point.x < 0:
		await enemy_act_turret(enemy)  # 无坐标：驻守当前位置
		return
	if board.world_to_grid(enemy.position) != enemy.ai_point:
		await enemy_move_toward_point(enemy, enemy.ai_point)
		main.action_end_upkeep(enemy)  # 纯移动回合（到位前不出手）：补未出手 upkeep
		return
	await enemy_act_turret(enemy)  # 已到位：驻防


## 向目标点移动（advance）：到达 ai_point 为第一优先（引导场推进，沿途不绕战）；
## 移动后射程内有目标即打（能打就打）；跳过治疗/AOE 分支（移动优先于支援行为）；
## 到达目标点后本分支行为等同默认（继续按同规则攻击）。ai_point 未设置 → 退化为默认
func enemy_act_advance(enemy: Unit) -> void:
	if enemy.ai_point.x < 0:
		await enemy_act_default(enemy)
		return
	if board.world_to_grid(enemy.position) != enemy.ai_point:
		await enemy_move_toward_point(enemy, enemy.ai_point)
		if main.game_manager.game_over:
			return
	var best_target := pick_best_target(enemy)
	if best_target == null:
		main.action_end_upkeep(enemy)
		return
	if await enemy_pick_attack(enemy, best_target):
		return
	if await enemy_opportunity_attack(enemy):
		return
	main.action_end_upkeep(enemy)


## 区间守卫（guard，2026-11-29）：全程不离开指定矩形单元格区间——
## ① 可达落点集（BFS）过滤为"footprint 完全落在区间内"的锚点格（含自身占格）；
## ①b 过滤后为空（单位在区间外且一步进不去）→ 朝最近区间格进发一回合直至进区，不回追不出手；
## ② 区间内（移动后）够得着的玩家单位 → 区间内按落点评分（够得着/地貌/邻敌/步数）选点移动并出手；
##    够不着任何目标 → 不回追：区间内朝区间中心巡逻一步（受限可达集内取场距最小者，
##    同 enemy_move_toward_point 思路；中心不可达/已在最优则原地待机）；
## ③b 抵达切换（2026-11-29）：本回合巡逻目的地场距 = 0（即区间中心格）且配置了 ai_next
##    → 落位后一次性转为该 AI，本回合收尾（新 AI 下回合接管，不当回合二次行动）；ai_next 消费清空
## 区间未设置（任一角点缺省）→ 退化为炮台（驻守出生位，与 hold 无点退化同口径）
func enemy_act_guard(enemy: Unit) -> void:
	var zone := _ai_zone(enemy)
	if zone.size == Vector2i.ZERO:
		await enemy_act_turret(enemy)
		return
	var enemy_cell := board.world_to_grid(enemy.position)
	var dist_map := board.bfs_landing_map(enemy_cell, enemy.eff_move(), enemy.size,
		Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	# ① 区间过滤：footprint 完全落在区间内才保留（守卫 = 格子都不越界，不只是锚点）
	for c: Vector2i in dist_map.keys():
		if not _footprint_in_zone(c, enemy.size, zone):
			dist_map.erase(c)
	if dist_map.is_empty():
		# ---- ①b 区外进发（2026-11-30）：过滤后为空 = 本回合一步都迈不进区间（出生/被位移在
		# 区间外且距离超一回合移动力）→ 不原地傻站：朝最近的区间格推进一回合（引导场移动件与
		# patrol 同思路，不回追敌人、不出手——进区前的唯一任务就是进区；区间整体被地形封闭时
		# 同样尽量靠近，同 enemy_move_toward_point 曼哈顿兜底口径）。进入区间内后正常守卫逻辑接管
		await enemy_move_toward_point(enemy, _nearest_zone_cell(enemy_cell, zone))
		main.action_end_upkeep(enemy)  # 纯移动回合：补未出手 upkeep
		return
	# ---- ② 目标：区间内移动后够得着的玩家单位中取评分最高者（够不着的直接跳过，不回追） ----
	const CELL_CAN_HIT := 40.0
	const CELL_FOREST := 12.0
	const CELL_ADJ_PENALTY := 2.0
	const CELL_STEP := 0.2
	var can_hit_bonus := w("can_hit_bonus", CELL_CAN_HIT)
	var forest_bonus := w("forest_bonus", CELL_FOREST)
	var adj_penalty := w("adj_penalty", CELL_ADJ_PENALTY)
	var step_cost := w("step_cost", CELL_STEP)
	var eff_range: int = main.threat_map.eff_range_of(enemy)
	var guard_target: Unit = null
	var guard_score := -1e9
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:  # 尸体不评分
			continue
		var reachable := false
		for c: Vector2i in dist_map:
			if targeting.can_hit_unit_at(c, enemy.size, eff_range, enemy.range_pattern, u):
				reachable = true
				break
		if not reachable:
			continue  # 区间内无论如何够不着：守卫不越界追猎
		var s: float = enemy_target_score(enemy, u)
		if s > guard_score:
			guard_score = s
			guard_target = u
	if guard_target == null:
		# ---- ③ 巡逻：朝区间中心推进一个回合（不回追区外目标） ----
		var center := zone.position + zone.size / 2  # 区间几何中心格（偶数边长取上半侧，确定性）
		var field := board.bfs_distance_field([center], enemy.size)
		var best_cell := enemy_cell if dist_map.has(enemy_cell) else (dist_map.keys()[0] as Vector2i)
		var best_field: int = int(field.get(best_cell, 1 << 30))
		for c: Vector2i in dist_map:
			var fd: int = int(field.get(c, 1 << 30))
			if fd < best_field or (fd == best_field and dist_map[c] < dist_map.get(best_cell, 1 << 30)):
				best_field = fd
				best_cell = c
		# ③b 抵达切换：本回合目的地即区间中心（场距 0）且配置了 ai_next = 巡逻抵达——
		# 落位后一次性转 ai_next（新 AI 下回合接管：本回合已耗移动段，不当回合二次行动）；
		# ai_next 消费清空防自环；中心不可达（场距哨兵）/未配置 → 常驻守卫，行为同旧
		var arriving := enemy.ai_next != "" and best_field == 0
		await enemy_move_to(enemy, best_cell)
		if arriving and is_instance_valid(enemy):
			enemy.ai_type = enemy.ai_next
			enemy.ai_next = ""
		main.action_end_upkeep(enemy)  # 纯移动/原地待机回合：补未出手 upkeep
		return
	# ---- ② 落点评分（区间内够得着 guard_target 的格子；口径同 default 落点段） ----
	var best_cell := enemy_cell
	var best_cell_score := -1e9
	for c: Vector2i in dist_map:
		var score: float = -float(dist_map[c]) * step_cost \
			- float(adjacent_player_count(c)) * adj_penalty
		if targeting.can_hit_unit_at(c, enemy.size, eff_range, enemy.range_pattern, guard_target):
			score += can_hit_bonus
		if board.get_terrain_prop(c, "defense_bonus", 0) != 0:
			score += forest_bonus
		if score > best_cell_score:
			best_cell_score = score
			best_cell = c
	await enemy_move_to(enemy, best_cell)
	if main.game_manager.game_over or not is_instance_valid(guard_target):
		return
	if await enemy_pick_attack(enemy, guard_target):
		return
	if await enemy_opportunity_attack(enemy):
		return
	main.action_end_upkeep(enemy)


## guard 守卫区间归一化：ai_area_a/b 两个角点 → Rect2i（含端点）；
## 任一角未设置 → 空 Rect（size = ZERO，调用方退化炮台）
func _ai_zone(enemy: Unit) -> Rect2i:
	if enemy.ai_area_a.x < 0 or enemy.ai_area_a.y < 0 or enemy.ai_area_b.x < 0 or enemy.ai_area_b.y < 0:
		return Rect2i()
	var x1 := mini(enemy.ai_area_a.x, enemy.ai_area_b.x)
	var y1 := mini(enemy.ai_area_a.y, enemy.ai_area_b.y)
	var x2 := maxi(enemy.ai_area_a.x, enemy.ai_area_b.x)
	var y2 := maxi(enemy.ai_area_a.y, enemy.ai_area_b.y)
	return Rect2i(x1, y1, x2 - x1 + 1, y2 - y1 + 1)


## anchor 的 footprint（size×size 向右下延伸）是否完全落在区间内（guard 区间过滤口径）
func _footprint_in_zone(anchor: Vector2i, usz: int, zone: Rect2i) -> bool:
	for dy in range(usz):
		for dx in range(usz):
			if not zone.has_point(Vector2i(anchor.x + dx, anchor.y + dy)):
				return false
	return true


## 区间外进发目标格（2026-11-30）：anchor  clamp 到区间矩形 = 曼哈顿距离最近的区间格
## （矩形外点钳制即最近点，轴对齐无歧义；确定性）。区外守卫逐回合朝它推进直至进区
func _nearest_zone_cell(anchor: Vector2i, zone: Rect2i) -> Vector2i:
	var last := zone.position + zone.size - Vector2i.ONE  # 含端点矩形右下角
	return Vector2i(clampi(anchor.x, zone.position.x, last.x),
		clampi(anchor.y, zone.position.y, last.y))


## 朝目标锚点推进一个回合（hold/advance 共用移动件）：
## 引导场 = 以 goal 为种子的纯地形 BFS 步数场（无视占位，与 default"够不着目标"推进同思路），
## 在可达集中取场距最小者（同场距取步数少者——含起点 0 步，已在最优则不动）；
## 引导场不可达（目标点被封闭地形围住等）回退曼哈顿贪心向 goal 尽量靠近。返回是否发生了移动
func enemy_move_toward_point(enemy: Unit, goal: Vector2i) -> bool:
	var enemy_cell := board.world_to_grid(enemy.position)
	var dist_map := board.bfs_landing_map(enemy_cell, enemy.eff_move(), enemy.size,
		Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	var field := board.bfs_distance_field([goal], enemy.size)
	var best_cell := enemy_cell
	var best_field: int = int(field.get(enemy_cell, 1 << 30))
	for c: Vector2i in dist_map:
		var fd: int = int(field.get(c, 1 << 30))
		if fd < best_field or (fd == best_field and dist_map[c] < dist_map.get(best_cell, 1 << 30)):
			best_field = fd
			best_cell = c
	if best_field >= 1 << 30:
		# 引导场不可达：回退曼哈顿贪心（向 goal 尽量靠近，同距取步数少者）
		best_cell = enemy_cell
		var best_dist := absi(enemy_cell.x - goal.x) + absi(enemy_cell.y - goal.y)
		for c: Vector2i in dist_map:
			var d := absi(c.x - goal.x) + absi(c.y - goal.y)
			if d < best_dist or (d == best_dist and dist_map[c] < dist_map.get(best_cell, 1 << 30)):
				best_dist = d
				best_cell = c
	return await enemy_move_to(enemy, best_cell)


## 警戒判定（alert，自己回合开始时调用一次）：警戒区内是否有存活玩家单位"停留"。
## 警戒区 = 该单位的辐射范围 = 可达落点 footprint ∪ 攻击覆盖（threat_map.for_unit 逐字同口径，
## 与画面危险区显示完全同源——玩家所见即判定）。语义：踏进这个单位"所能顾及"的范围即惊醒它，
## 不要求它当下够得着（2026-11-27 设计裁定）；无独立半径参数（旧半径口径 2026-11-26 已废止）。
## 与危险区显示同边界：不含 AOE 落点威胁，尸体不触发
func _alert_triggered(enemy: Unit) -> bool:
	var t: Dictionary = main.threat_map.for_unit(enemy)  # {"landing": 锚点->步数, "attack": 覆盖格集}
	var zone := {}
	for a: Vector2i in t["landing"]:
		for dy in range(enemy.size):
			for dx in range(enemy.size):
				zone[Vector2i(a.x + dx, a.y + dy)] = true  # 可达落点 footprint（含自身占格 = 起点）
	for c: Vector2i in t["attack"]:
		zone[c] = true
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:
			continue
		for c: Vector2i in u.footprint_cells():
			if zone.has(c):
				return true
	return false


## 单个敌人的行动（Stage 2.3 评分制战术 AI，替代旧的"追最近目标"；2026-11-26 起为 default 分支本体，
## 由 enemy_act 调度器按 ai_type 分派进入）：
## ① 对每名玩家单位算目标评分（可击杀/伤害/残血/反击成本/距离/集火）取最高分者
## ② 在可达格中按落点评分（够得着/森林/被围/步数）选落点；够不着就沿 BFS 尽量靠近，本回合不攻击
## ③ 到点后再决策：技能点杀 > 射程优势（站远处无反击）> 普攻；技能走 main._cast_skill（await，自管 busy）
func enemy_act_default(enemy: Unit) -> void:
	# ---- 落点评分常量（目标评分常量在 enemy_target_score 里，两处分开调；阶段 6 起经 w() 读 profile） ----
	const CELL_CAN_HIT := 40.0       # 落点能攻击到目标（硬性前提；打不到的格子只在够不着时用于靠近）
	const CELL_FOREST := 12.0        # 森林格（防御加成 +2）
	const CELL_ADJ_PENALTY := 2.0    # 每个相邻玩家单位（避免被围）
	const CELL_STEP := 0.2           # 每步移动成本（省移动力）
	const CELL_POINT := 15.0         # 落点为可夺取辎重点（拍板⑤：敌方 AI 占领权重，可经 profile point_weight 调）
	var can_hit_bonus := w("can_hit_bonus", CELL_CAN_HIT)
	var forest_bonus := w("forest_bonus", CELL_FOREST)
	var adj_penalty := w("adj_penalty", CELL_ADJ_PENALTY)
	var step_cost := w("step_cost", CELL_STEP)
	var point_bonus := w("point_weight", CELL_POINT)
	var enemy_cell := board.world_to_grid(enemy.position)
	# 可夺取辎重点格集（中立/我方持有；敌方已持有 = 夺取无收益不再计入）——落点覆盖即加分
	var point_cells := {}
	if point_bonus != 0.0 and main.supply != null:
		for pi: int in main.supply.points.size():
			if main.supply.owner_of(pi) != "enemy":
				point_cells[main.supply.points[pi]["cell"]] = true
	# ---- ① 目标评分（共用件 pick_best_target） ----
	var best_target := pick_best_target(enemy)
	if best_target == null:
		return
	# ---- ② 治疗判定（最高优先）：有残血友军 → 移动到射程内施放治疗，本回合到此结束 ----
	if await enemy_try_heal(enemy):
		return
	# ---- ②.5 机会攻击（台账 #24）：先算有效射程与可达集——
	# 若本回合无论如何移动都够不着 best_target（如远处可击杀残血），而【本回合移动后】能命中其他
	# 玩家单位，则改打够得着的最优者；否则会出现"贴身敌人不打、全程追远处残血"的呆滞感。
	# 口径 2026-11-29 修订（北地虎卫实报）：替代目标由"当前站位射程内"放宽为"本回合移动后可命中"
	# （_can_reach_after_move 逐可达格判定，射程形状感知）——侧向掠过的近身目标不再被全程无视：
	# 全局评分仍决定"够得着的人里先打谁"，但"本回合打得到谁"优先于"全场谁的评分最高"。
	# 若 best_target 本回合可达（含移动后），不干预——保留追杀优先级
	var eff_range: int = main.threat_map.eff_range_of(enemy)  # 公式本体在 battle/threat_map.gd（与危险区显示同源）
	var dist_map := board.bfs_landing_map(enemy_cell, enemy.eff_move(), enemy.size, Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	if not _can_reach_after_move(dist_map, enemy, best_target, eff_range):
		var alt: Unit = null
		var alt_score := -1e9
		for u: Unit in main.units:
			if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:  # 尸体不作机会攻击目标
				continue
			if u == best_target:
				continue  # 主目标已判定本回合不可达，无需再评自己
			if not _can_reach_after_move(dist_map, enemy, u, eff_range):
				continue  # 只考虑本回合移动后（含原地）够得着的目标，与 ④ 落点判定同一口径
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
		var can_hit := targeting.can_hit_unit_at(c, enemy.size, eff_range, enemy.range_pattern, best_target)
		var score: float = -float(dist_map[c]) * step_cost \
			- float(adjacent_player_count(c)) * adj_penalty
		if can_hit:
			score += can_hit_bonus
			any_can_hit = true
		# 防御地貌偏好（表驱动：terrains.json defense_bonus，原"森林偏好"语义泛化）
		if board.get_terrain_prop(c, "defense_bonus", 0) != 0:
			score += forest_bonus
		# 拍板⑤：落点覆盖可夺取辎重点 → 占领权重加分（站在点上边界即翻持有/转化，顺路夺点）
		if point_bonus != 0.0 and not point_cells.is_empty() and _covers_capture_point(c, enemy.size, point_cells):
			score += point_bonus
		if score > best_cell_score:
			best_cell_score = score
			best_cell = c
	# 没有任何可达格够得着目标 → 本回合放弃攻击，沿**真最短路**向目标尽量推进。
	# 引导场种子 = "能命中目标的锚点集"（目标 footprint ⊖ 我方 footprint ⊖ 射程形状偏移的
	# 闵可夫斯基差，与 can_hit_unit_at 完全同一口径），做多源纯地形 BFS 步数场（无视占位，引导场），
	# 在可达集中取场距最小者（同场距取步数少者）。
	# 种子**不能**是目标 footprint 本身（2026-11-25 弓兵实报修复）：最小射程形状（弓兵
	# hollow_diamond 射程 2，曼哈顿距离 0/1 是射击死角）下旧引导场把"离目标越近"当唯一方向——
	# 射击环够不着的回合会越过环直接贴到目标脸上（死角），到点 ⑥ can_hit=false 不出手，
	# 出现"弓兵走到敌人面前不攻击"；贴身目标在场距上反而最优，敌人再一围就永远卡死在死角。
	# 场距是全局最短步数，绕路也能持续逼近（Map1001 实测优于曼哈顿贪心）。
	# 场不可达（目标被封闭地形围住等极端）时回退旧曼哈顿逻辑；最小射程形状（hollow/ring）的
	# 兜底改按"与有效射程环的偏差"逼近，不再把贴脸死角当最优。
	if not any_can_hit:
		best_cell = enemy_cell
		var firing_seeds: Array[Vector2i] = []
		var pattern_offsets := Rules.range_shape_offsets(enemy.range_pattern, eff_range)
		for g: Vector2i in best_target.footprint_cells():
			for dy in range(enemy.size):
				for dx in range(enemy.size):
					for o: Vector2i in pattern_offsets:
						var seed: Vector2i = g - Vector2i(dx, dy) - o
						if board.is_in_bounds(seed):
							firing_seeds.append(seed)
		var field := board.bfs_distance_field(firing_seeds, enemy.size)
		var best_field := 1 << 30
		for c: Vector2i in dist_map:
			var fd: int = int(field.get(c, 1 << 30))
			if fd < best_field:
				best_field = fd
				best_cell = c
			elif fd == best_field and fd < 1 << 30:
				# 同场距择优：优先覆盖可夺取辎重点的落点（顺路夺点），再按步数少者
				var c_pt := point_bonus != 0.0 and not point_cells.is_empty() \
					and _covers_capture_point(c, enemy.size, point_cells)
				var b_pt := _covers_capture_point(best_cell, enemy.size, point_cells)
				if (c_pt and not b_pt) or (c_pt == b_pt and dist_map[c] < dist_map.get(best_cell, 1 << 30)):
					best_cell = c
		if best_field >= 1 << 30:
			best_cell = enemy_cell
			if ["hollow_diamond", "ring"].has(Rules.norm_range_pattern(enemy.range_pattern)):
				# 最小射程形状兜底：逼近有效射程环（|边缘距 − 有效射程|最小，同值取步数少者）
				var best_gap := absi(Rules.unit_distance(enemy, best_target) - eff_range)
				for c: Vector2i in dist_map:
					var m := absi(Rules.anchor_unit_distance(c, enemy.size, best_target) - eff_range)
					if m < best_gap or (m == best_gap and dist_map[c] < dist_map.get(best_cell, 1 << 30)):
						best_gap = m
						best_cell = c
			else:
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
	var picked: bool = await enemy_pick_attack(enemy, best_target)
	if picked:
		return
	# ---- ⑥.5 到点机会攻击（2026-11-01 Map1001 实报②，共用件 enemy_opportunity_attack）：主目标本回合
	# 够不着、移动后贴身了其他玩家单位时，改打当前射程内最优者——②.5 只看移动前站位，敌人沿绕路
	# 最短路贴近路过的玩家单位会被全程无视（"路过不打、站桩才打"的呆滞感）；此分支按移动后站位补一刀
	if await enemy_opportunity_attack(enemy):
		return
	# 纯移动/无可出手（本回合到此）：行动结束结算（火炎 DoT / 医师支援光环）——
	# 出手路径在 main._finish_action 已结算，这里只补未出手分支
	main.action_end_upkeep(enemy)


## 敌人移动执行：目标格 != 当前格时 BFS 寻路 + Tween 平滑移动 + 节奏停顿；返回是否发生了移动
func enemy_move_to(enemy: Unit, cell: Vector2i) -> bool:
	var from := board.world_to_grid(enemy.position)
	if cell == from:
		return false
	var path := board.find_path(from, cell, enemy.size, Rules.path_blocked(enemy, main.units))
	if path.is_empty():
		return false  # 防御：不可达（正常不会发生，落点均来自同一 BFS 可达集）
	enemy.moved_cells += path.size()  # 本行动段累计移动格数（奔袭/不动增幅能力用，与玩家移动同口径；敌方无再行动，段=回合）
	enemy.play_action("move")  # 批次③：序列帧移动动画（无动画层零副作用）
	var tw := create_tween()
	for p: Vector2i in path:
		# 敌人移动同样逐段更新朝向（与玩家移动一致）
		tw.tween_callback(Callable(enemy, "face_toward").bind(p))
		tw.tween_property(enemy, "position", board.grid_to_world(p), 0.12)
	await tw.finished
	enemy.play_action("idle")  # 批次③：到位回待机
	# 到格触发（拍板⑦：行动后判定）不再此处即时查——AI 移动后还可能出手（出手走 _finish_action
	# 的 drain 播出），纯移动/原地待机的抵达判定由行动末尾 action_end_upkeep 入队、
	# run_enemy_turn 步间 drain 播出
	await get_tree().create_timer(0.15).timeout
	return true


## 敌方治疗判定（最高优先，行动②）：
## 有可用 heal 技（冷却0、MP够）且全场友方（含自己）存在 hp/max_hp ≤ 60% 者 →
## 选血量比最低者，移动到其射程内（站位按 森林/邻敌/步数 打分）施放治疗，返回 true；
## 无残血友军或本回合移动也够不到其射程内 → 返回 false（回退常规流程，不浪费 MP）
## anchor（2026-11-26 AI 类型批次）：非空 = 禁止移动（炮台/驻防），评估只限当前站位格，走不到则不施放
func enemy_try_heal(enemy: Unit, anchor: Variant = null) -> bool:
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
		if str(cand.get("gameplay", {}).get("type", "active")) == "active" and str(cand.get("params", {}).get("target", "")) == "unit_ally" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("params", {}).get("mp_cost", 0)):
			sdef = cand
			break
	if sdef.is_empty():
		return false
	# 全场友方（含自己）中血量百分比最低者
	var ally: Unit = null
	var best_ratio := 1.0
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.team != enemy.team or u.hp <= 0:  # 尸体不算残血友军
			continue
		var ratio := float(u.hp) / maxi(1, u.max_hp)
		if ratio < best_ratio:
			best_ratio = ratio
			ally = u
	if ally == null or best_ratio > heal_trigger:
		return false  # 没有残血友军，不施放
	# 可达站位：BFS 格中距友军 ≤ 治疗射程者（格到单位 footprint 距离），按落点风格打分取最佳；
	# anchor 非空（炮台/驻防）只评当前站位一格
	var rng: int = int(sdef.get("params", {}).get("range", 1))
	var dist_map: Dictionary = ({anchor: 0}) if anchor != null \
		else board.bfs_landing_map(board.world_to_grid(enemy.position), enemy.eff_move(), enemy.size,
			Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	var best_cell := Vector2i(-1, -1)
	var best_score := -1e9
	for c: Vector2i in dist_map:
		if not targeting.can_hit_unit_at(c, enemy.size, rng, enemy.range_pattern, ally):
			continue
		var score: float = -float(dist_map[c]) * step_cost \
			- float(adjacent_player_count(c)) * adj_penalty
		# 防御地貌偏好（表驱动：terrains.json defense_bonus，原"森林偏好"语义泛化）
		if board.get_terrain_prop(c, "defense_bonus", 0) != 0:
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


## 敌方 AOE 判定（行动③）：按技能 target 字段换算的中心模式分派评估对象（targeting.center_mode_of 统一口径）——
## cell：遍历全图合法落点（复用玩家侧合法性：可行走、无单位、十字内至少一名玩家）
## self：以每个可达格为"移动后的自身格"评估十字命中（走位即调整站位）
## unit：遍历玩家单位，以各单位格为中心评估十字命中
## 得分 = 总期望伤害 + 15×击杀数；放行阈值（按模式）达标 → 移动（如需）→ 施放，返回 true
## anchor（2026-11-26 AI 类型批次）：非空 = 禁止移动（炮台/驻防），评估只限当前站位格
func enemy_try_aoe(enemy: Unit, fallback_target: Unit, anchor: Variant = null) -> bool:
	# 可用 aoe 技（取第一个）
	var sdef: Dictionary = {}
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("gameplay", {}).get("type", "active")) == "active" and targeting.is_area_skill(cand) \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("params", {}).get("mp_cost", 0)):
			sdef = cand
			break
	if sdef.is_empty():
		return false
	var rng: int = int(sdef.get("params", {}).get("range", 1))
	var center_mode := targeting.center_mode_of(sdef)
	# 阈值基准：对评分胜出目标（fallback_target）的 max(普攻期望, 最佳单体技伤害)（当前站位估算）
	var single_best := resolver.calc_damage(enemy, fallback_target)
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("gameplay", {}).get("type", "active")) == "active" and str(cand.get("params", {}).get("target", "")) == "unit_enemy" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("params", {}).get("mp_cost", 0)):
			single_best = maxi(single_best, executor.preview_damage(enemy, fallback_target, cand))
	# anchor 非空（炮台/驻防）只评当前站位一格（走位件 enemy_find_stage 自然只回原地，enemy_move_to 同格不动）
	var dist_map: Dictionary = ({anchor: 0}) if anchor != null \
		else board.bfs_landing_map(board.world_to_grid(enemy.position), enemy.eff_move(), enemy.size,
			Rules.path_blocked(enemy, main.units), Rules.land_blocked(enemy, main.units))
	var best_center := Vector2i(-1, -1)
	var best_stage := Vector2i(-1, -1)
	var best_score := -1.0
	var best_hits := 0
	var best_kills := 0
	var best_unit: Unit = null  # unit 模式的施法目标
	var best_dir := Vector2i.ZERO  # 方向性自身技（巨浪类）评估胜出的施法方向（四向取命中最多的一向）
	if center_mode == "self":
		# 自身中心：评估每个可达格作为移动后的自身格（含原地）；
		# 命中面积按"假设锚点在 sc"预计算（aoe_self_area_at——aoe_area_cells 的 self 分支读当前站位，
		# 直接调用会把所有候选格都评估成当前位置），与移动到 sc 后的实际结算同口径。
		# 方向性自身技：面积随面向变化，评估集 = 四向并集（任一方向够得着的都算潜力），
		# 胜出站位同时记下命中最多的方向（施法前转向该向，与玩家侧"选向施法"同口径）
		var directional := targeting.is_directional_skill(sdef)
		for sc: Vector2i in dist_map:
			var area := {}
			var sc_dir := Vector2i.ZERO
			if directional:
				var dir_best := -1
				for d: Vector2i in Targeting.DIRS4:
					var da := targeting.aoe_self_area_at(sc, enemy.size, sdef, d)
					for c: Vector2i in da:
						area[c] = true
					var dv := targeting.aoe_victims_of_area(da, TEAM_PLAYER)
					if dv.size() > dir_best:
						dir_best = dv.size()
						sc_dir = d
			else:
				area = targeting.aoe_self_area_at(sc, enemy.size, sdef)
			var victims := targeting.aoe_victims_of_area(area, TEAM_PLAYER)
			if victims.is_empty():
				continue
			var st := enemy_aoe_score(enemy, victims, sdef)
			if st["score"] > best_score:
				best_score = st["score"]
				best_center = sc
				best_stage = sc  # self 模式走到哪中心就在哪
				best_hits = victims.size()
				best_kills = st["kills"]
				best_dir = sc_dir
	elif center_mode == "unit":
		# 单位中心：以每个玩家单位所在格为中心，走位到其射程内施放
		for u: Unit in main.units:
			if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:  # 尸体不作 AOE 中心
				continue
			var pc := board.world_to_grid(u.position)
			var victims := targeting.aoe_victims(enemy, sdef, pc, TEAM_PLAYER)
			if victims.is_empty():
				continue
			var stage := enemy_find_stage(dist_map, pc, rng, enemy.size, targeting.range_pattern_of_skill(sdef, enemy), u)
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
		# 落点中心：现有逻辑——全图合法落点；占位规则与玩家侧 aoe_landing_cells 同口径（2026-11-08）：
		# 玩家占格可选（点玩家脚下放 AOE），友军占格不可选
		for y in board.grid_height:
			for x in board.grid_width:
				var c := Vector2i(x, y)
				if not board.can_pass(c, enemy.size):
					continue
				var occ := Rules.unit_at(c, main.units)
				if occ != null and occ.team == enemy.team:
					continue
				var victims := targeting.aoe_victims(enemy, sdef, c, TEAM_PLAYER)
				if victims.is_empty():
					continue
				var stage := enemy_find_stage(dist_map, c, rng, enemy.size, targeting.range_pattern_of_skill(sdef, enemy))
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
	# 方向性自身技（巨浪类）：施法前转向评估胜出的方向——面积/击退按 caster.facing 结算，
	# 与玩家侧"选四向施法"同一口径（不转向则可能沿旧面向打空）
	if center_mode == "self" and targeting.is_directional_skill(sdef) and best_dir != Vector2i.ZERO:
		enemy.face_dir(best_dir)
	await main._cast_skill(enemy, sdef, cast_target)
	return true


## aoe 落点得分：总期望伤害 + 15×击杀数（enemy_try_aoe 三种模式共用）
func enemy_aoe_score(enemy: Unit, victims: Array, sdef: Dictionary) -> Dictionary:
	const AOE_KILL_SCORE := 15.0
	var total := 0
	var kills := 0
	for v: Unit in victims:
		var vdmg := executor.preview_damage(enemy, v, sdef)
		total += vdmg
		if vdmg >= v.hp:
			kills += 1
	return {"total": total, "kills": kills, "score": float(total) + float(kills) * w("aoe_kill_bonus", AOE_KILL_SCORE)}


## aoe 走位站位：可达格中距中心 ≤ 技能射程的最佳格（森林/邻敌/步数打分），无则返回 (-1,-1)
## center_unit 非空时按"覆盖集 ∩ 单位 footprint"判定（unit 中心模式），否则按覆盖集含中心格（cell 落点模式）；
## pattern 由调用方传 range_pattern_of_skill(sdef, enemy)（技能显式形状优先，缺省继承兵种形状）
func enemy_find_stage(dist_map: Dictionary, center_cell: Vector2i, rng: int, usz: int, pattern: String, center_unit: Unit = null) -> Vector2i:
	const CELL_FOREST := 12.0
	const CELL_ADJ_PENALTY := 2.0
	const CELL_STEP := 0.2
	var forest_bonus := w("forest_bonus", CELL_FOREST)
	var adj_penalty := w("adj_penalty", CELL_ADJ_PENALTY)
	var step_cost := w("step_cost", CELL_STEP)
	var stage := Vector2i(-1, -1)
	var stage_score := -1e9
	for sc: Vector2i in dist_map:
		var in_range: bool
		if center_unit != null:
			in_range = targeting.can_hit_unit_at(sc, usz, rng, pattern, center_unit)
		else:
			in_range = Rules.pattern_cover_cells(sc, usz, rng, pattern, board).has(center_cell)
		if not in_range:
			continue
		var s: float = -float(dist_map[sc]) * step_cost \
			- float(adjacent_player_count(sc)) * adj_penalty
		if board.get_terrain_prop(sc, "defense_bonus", 0) != 0:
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
	var basic_dmg := resolver.calc_damage(enemy, target)
	# 够得着判定统一走射程形状覆盖集（diamond = 旧距离口径；镂空/十字兵种按 range_pattern）
	var basic_can_hit := targeting.can_hit_unit(enemy, enemy.range, enemy.range_pattern, target)
	var basic_kill := basic_can_hit and basic_dmg >= target.hp
	var best_skill: Dictionary = {}
	var best_skill_dmg := 0
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("gameplay", {}).get("type", "active")) != "active" or str(sdef.get("params", {}).get("target", "")) != "unit_enemy":
			continue
		if int(enemy.cooldowns.get(sid, 0)) > 0 or enemy.mp < int(sdef.get("params", {}).get("mp_cost", 0)):
			continue
		if not targeting.can_hit_unit(enemy, int(sdef.get("params", {}).get("range", 1)),
				targeting.range_pattern_of_skill(sdef, enemy), target):
			continue
		var sdmg := executor.preview_damage(enemy, target, sdef)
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
