extends SceneTree
## 单角色 AI 类型测试（2026-11-26 AI 类型批次）：调度器 + 六种 ai_type 行为钉死。
## ① 炮台：射程内有目标 → 原地攻击（不挪窝）；射程外 → 原地待机不动
## ② 坚守：未到达 ai_point 前纯移动不主动出手（路人掉血=红）；到达后驻防 = 原地攻击
## ③ 前进：向 ai_point 推进且沿途能打就打（移动 + 攻击一回合内同时发生）
## ④ 警戒：警戒区 = 自身辐射范围（可达落点 ∪ 攻击覆盖，与危险区显示逐格同源）；区外潜伏不动、
##    区内（含当前够不着，只踏进辐射范围）→ 永久转 default 并当回合出手；无独立半径（旧档 radius 键读入忽略）
## ④.5 受击惊醒（2026-11-27 裁定）：alert 受任何正伤害（含 DoT/盾全吸）→ 转 default，只改 AI 不补行动
## ⑤ 到期降级：全局 turn_no 越过 start+turns → 自动转 default（全局回合计数，多动角色口径一致）
## ⑥ 配置透传：关卡 JSON "ai" 段（type/point/turns）经 UnitFactory.spawn 正确装配，
##    start_turn 缺省由 main._spawn_unit 落账为当前全局回合
## ⑦ 区间守卫（2026-11-29）：全程不出指定矩形区间——区间内够得着就打（站位仍不越界）、
##    够不着不回追（区间内朝中心巡逻）、区间未设置退化为炮台；ai.area 两角点配置透传；
##    ⑦b 抵达切换：巡逻目的地 = 区间中心（场距 0）且配置 ai.next → 当回合一次性转该 AI
##    （新 AI 下回合接管；next 消费清空），未配置 = 常驻守卫；ai.next 配置透传（缺省空串）
##
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_ai_types.gd

var m
var checks := 0
var failures := 0
const CS := 64

func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk(team: String, name: String, anchor: Vector2i, sz: int) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = team
	u.unit_name = name
	u.size = sz
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


## 合成场景归位：清地形 + roster 重挂 + 防 must_survive 误判终局（同 test_ai_turn 口径）
func _scene(roster: Array[Unit]) -> void:
	m.board.terrains.clear()
	m.board.heights.clear()
	m.board.overrides.clear()
	m.units = roster
	m.abilities.units = roster
	m.game_manager.objectives["must_survive"] = []


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	# ---- ① 炮台：不移动 ----
	# 射程内：必须原地攻击（炮塔 (10,4) 射程 2，靶 (10,6) 恰在射程边）
	var turret := _mk("enemy", "炮塔", Vector2i(10, 4), 1)
	turret.range = 2
	turret.atk = 10
	var target := _mk("player", "靶", Vector2i(10, 6), 1)
	target.hp = 30
	target.max_hp = 30
	for u: Unit in [turret, target]:
		m.add_child(u)
	_scene([turret, target])
	turret.ai_type = "turret"
	await m.ai.enemy_act(turret)
	_check(turret.anchor_cell() == Vector2i(10, 4), "炮台：原地攻击，站位不变（%s）" % turret.anchor_cell())
	_check(target.hp < 30, "炮台：射程内目标掉血（hp=%d/30）" % target.hp)
	# 射程外：原地待机，不动不打
	var far_target := _mk("player", "远靶", Vector2i(10, 9), 1)
	far_target.hp = 30
	far_target.max_hp = 30
	m.add_child(far_target)
	_scene([turret, far_target])
	await m.ai.enemy_act(turret)
	_check(turret.anchor_cell() == Vector2i(10, 4), "炮台：射程外原地待机（%s）" % turret.anchor_cell())
	_check(far_target.hp == 30, "炮台：射程外不出手（远靶 hp=%d/30）" % far_target.hp)
	# ---- ② 坚守：到位前纯移动不打人，到位后驻防 ----
	# 守军 (5,4) 目标点 (12,4)，路人 (7,4) 挡在进军路上——坚守不得出手，只绕路推进
	var holder := _mk("enemy", "守军", Vector2i(5, 4), 1)
	holder.move = 3
	holder.range = 1
	holder.atk = 10
	holder.ai_type = "hold"
	holder.ai_point = Vector2i(12, 4)
	var passerby := _mk("player", "路人", Vector2i(7, 4), 1)
	passerby.hp = 30
	passerby.max_hp = 30
	for u: Unit in [holder, passerby]:
		m.add_child(u)
	_scene([holder, passerby])
	await m.ai.enemy_act(holder)
	_check(passerby.hp == 30, "坚守：到位前不主动出手（路人 hp=%d/30）" % passerby.hp)
	_check(holder.anchor_cell() != Vector2i(5, 4) and holder.anchor_cell().x > 5,
		"坚守：向目标点推进（停在 %s，目标 (12,4)）" % holder.anchor_cell())
	# 已到位：驻防 = 炮台逻辑，原地攻击不挪窝
	holder.position = m.board.grid_to_world(Vector2i(12, 4))
	var raider := _mk("player", "来犯", Vector2i(13, 4), 1)
	raider.hp = 30
	raider.max_hp = 30
	m.add_child(raider)
	_scene([holder, raider])
	await m.ai.enemy_act(holder)
	_check(holder.anchor_cell() == Vector2i(12, 4), "坚守：到位驻防不挪窝（%s）" % holder.anchor_cell())
	_check(raider.hp < 30, "坚守：到位后原地反击（来犯 hp=%d/30）" % raider.hp)
	# ---- ③ 前进：推进 + 沿途攻击一回合内同时发生 ----
	# 进军 (5,4) 目标点 (14,4)，玩家 (9,4) 在沿途——移动后射程内必须既推进又出手
	var marcher := _mk("enemy", "进军", Vector2i(5, 4), 1)
	marcher.move = 3
	marcher.range = 1
	marcher.atk = 10
	marcher.ai_type = "advance"
	marcher.ai_point = Vector2i(14, 4)
	var blocker := _mk("player", "沿途敌", Vector2i(9, 4), 1)
	blocker.hp = 30
	blocker.max_hp = 30
	for u: Unit in [marcher, blocker]:
		m.add_child(u)
	_scene([marcher, blocker])
	await m.ai.enemy_act(marcher)
	_check(marcher.anchor_cell().x > 5, "前进：向目标点推进（停在 %s，目标 (14,4)）" % marcher.anchor_cell())
	_check(blocker.hp < 30, "前进：沿途能打就打（沿途敌 hp=%d/30）" % blocker.hp)
	# ---- ④ 警戒：警戒区 = 自身辐射范围（可达落点 ∪ 攻击覆盖，与危险区显示逐格同源） ----
	# 哨兵 (15,3) 射程 2 / 移动力 3：辐射边缘 = 距离 5（移动 3 + 射程 2）
	#（2026-11-28 自 Map1001 36×22 重定基到 Battle0001 16×10：列 x=15 全程开阔，y≤9）
	# 4a 距离 6（辐射区外）：潜伏不动、类型不变
	var sentry := _mk("enemy", "哨兵", Vector2i(15, 3), 1)
	sentry.range = 2
	sentry.atk = 10
	sentry.ai_type = "alert"
	var wanderer := _mk("player", "徘徊者", Vector2i(15, 9), 1)  # 距离 6 > 5
	wanderer.hp = 30
	wanderer.max_hp = 30
	for u: Unit in [sentry, wanderer]:
		m.add_child(u)
	_scene([sentry, wanderer])
	await m.ai.enemy_act(sentry)
	_check(sentry.ai_type == "alert", "警戒：辐射区外（距离 6 > 移动3+射程2）潜伏（类型仍 alert）")
	_check(sentry.anchor_cell() == Vector2i(15, 3), "警戒：潜伏不移动（%s）" % sentry.anchor_cell())
	# 4b 距离 4（当前够不着：4 > 射程 2，但在辐射区内）：照样触发——辐射区 ≠ 当前够得着
	wanderer.position = m.board.grid_to_world(Vector2i(15, 7))
	_scene([sentry, wanderer])
	await m.ai.enemy_act(sentry)
	_check(sentry.ai_type == "default", "警戒：辐射区内但当前够不着（距离 4）也触发")
	# 4c 距离 2（射程内）：触发并当回合出手（换新哨兵——前一个已永久转化）
	var sentry2 := _mk("enemy", "哨兵乙", Vector2i(15, 3), 1)
	sentry2.range = 2
	sentry2.atk = 10
	sentry2.ai_type = "alert"
	var wanderer2 := _mk("player", "徘徊者乙", Vector2i(15, 5), 1)  # 距离 2，恰在射程边
	wanderer2.hp = 30
	wanderer2.max_hp = 30
	for u: Unit in [sentry2, wanderer2]:
		m.add_child(u)
	_scene([sentry2, wanderer2])
	await m.ai.enemy_act(sentry2)
	_check(sentry2.ai_type == "default", "警戒：敌入射程 → 永久转 default")
	_check(wanderer2.hp < 30, "警戒：触发当回合即出手（徘徊者乙 hp=%d/30）" % wanderer2.hp)
	# 4d 受击惊醒（2026-11-27 设计裁定）：任何正伤害（普攻/技能/AoE/DoT/溅射全经 unit.take_damage）
	# 即转 default；只改 AI 不补行动（玩家回合内无敌方行动窗口），生效于它自己下个回合
	var sentry3 := _mk("enemy", "哨兵丙", Vector2i(10, 8), 1)
	sentry3.range = 2
	sentry3.ai_type = "alert"
	sentry3.hp = 30
	sentry3.max_hp = 30
	m.add_child(sentry3)
	_scene([sentry3, wanderer2])
	sentry3.take_damage(1)  # 模拟远程擦到（DoT/AoE/普攻同口）
	_check(sentry3.ai_type == "default", "警戒：受击惊醒（直接伤害转 default）")
	_check(sentry3.anchor_cell() == Vector2i(10, 8), "警戒：受击只改 AI 不行动（站位不变）")
	# 护盾全额吸收也算被打中：照样惊醒
	var sentry4 := _mk("enemy", "哨兵丁", Vector2i(12, 8), 1)
	sentry4.range = 2
	sentry4.ai_type = "alert"
	sentry4.hp = 30
	sentry4.max_hp = 30
	sentry4.shield = 5
	m.add_child(sentry4)
	_scene([sentry4, wanderer2])
	sentry4.take_damage(3)  # 全额被盾吸收、HP 未掉
	_check(sentry4.ai_type == "default" and sentry4.hp == 30, "警戒：盾全吸也算受击（hp 未掉仍惊醒）")
	# 玩家侧不受此规则影响（AI 是敌方概念）
	var hero := _mk("player", "我方哨兵", Vector2i(14, 8), 1)
	hero.ai_type = "alert"
	hero.hp = 30
	hero.max_hp = 30
	m.add_child(hero)
	_scene([sentry4, hero])
	hero.take_damage(3)
	_check(hero.ai_type == "alert", "受击惊醒只作用敌方（玩家侧不变）")
	# ---- ⑤ 到期降级：全局回合计数 ----
	# 限时炮台 start=1 turns=2：turn_no=2 未到期（仍炮台），turn_no=3 越过 → 转 default
	var limited := _mk("enemy", "限时炮台", Vector2i(10, 8), 1)
	limited.range = 1
	limited.atk = 10
	limited.ai_type = "turret"
	limited.ai_turns = 2
	limited.ai_start_turn = 1
	var away := _mk("player", "远处目标", Vector2i(14, 8), 1)  # 射程外：降级后 default 会移动逼近
	away.hp = 30
	away.max_hp = 30
	for u: Unit in [limited, away]:
		m.add_child(u)
	_scene([limited, away])
	m.game_manager.turn_no = 2
	await m.ai.enemy_act(limited)
	_check(limited.ai_type == "turret", "到期：turn_no=2 < start+turns=3，仍炮台")
	m.game_manager.turn_no = 3
	await m.ai.enemy_act(limited)
	_check(limited.ai_type == "default", "到期：turn_no=3 ≥ start+turns=3，自动转 default")
	_check(limited.anchor_cell() != Vector2i(10, 8), "到期：default 接管后正常行动（炮台本不移动，停在 %s）" % limited.anchor_cell())
	# ---- ⑤.5 回合开始统一降级（2026-11-28 实报修复）：expire_turn_limited 在敌方回合开始全场结算，
	# 不等各单位轮到自己行动（旧实现把降级拖到该单位行动时机，显示"0回合后解除"的整轮仍滞留警戒）----
	var sentry_t := _mk("enemy", "限时哨戒", Vector2i(11, 8), 1)
	sentry_t.ai_type = "alert"
	sentry_t.ai_turns = 2
	sentry_t.ai_start_turn = 1
	m.add_child(sentry_t)
	m.units.append(sentry_t)
	var saved_turn: int = m.game_manager.turn_no
	m.game_manager.turn_no = 3  # 快进到到期轮
	m.ai.expire_turn_limited()
	_check(sentry_t.ai_type == "default", "统一降级：敌方回合开始结算即转 default（alert 不等自己行动）")
	m.game_manager.turn_no = saved_turn
	# ---- ⑥ 配置透传：关卡 JSON "ai" 段 → UnitFactory 装配 ----
	# radius 已废弃：旧关残留的 radius 键读入即忽略（警戒区恒 = 自身危险区）
	var gm_u: Unit = m.gm_spawn_unit({"x": 1, "y": 1, "team": "enemy", "name": "GM守军", "hp": 10,
		"atk": 5, "move": 3, "range": 1,
		"ai": {"type": "hold", "point": [9, 9], "turns": 4, "radius": 2}})
	_check(gm_u != null and gm_u.ai_type == "hold" and gm_u.ai_point == Vector2i(9, 9) \
		and gm_u.ai_turns == 4, "配置透传：ai 段字段正确装配")
	_check(gm_u != null and gm_u.ai_start_turn == m.game_manager.turn_no,
		"配置透传：start_turn 缺省落账为当前全局回合（%d）" % (gm_u.ai_start_turn if gm_u != null else -1))
	# ---- ⑦ 区间守卫：全程不出指定矩形区间（2026-11-29） ----
	# 7a 区间内目标：够得着就打，站位仍不越界
	var keeper := _mk("enemy", "守区", Vector2i(2, 2), 1)
	keeper.move = 3
	keeper.range = 1
	keeper.atk = 10
	keeper.ai_type = "guard"
	keeper.ai_area_a = Vector2i(2, 2)
	keeper.ai_area_b = Vector2i(6, 6)
	var intruder := _mk("player", "闯入者", Vector2i(4, 4), 1)  # 区间 (2,2)~(6,6) 内
	intruder.hp = 30
	intruder.max_hp = 30
	for u: Unit in [keeper, intruder]:
		m.add_child(u)
	_scene([keeper, intruder])
	await m.ai.enemy_act(keeper)
	_check(intruder.hp < 30, "守卫：区间内目标被攻击（闯入者 hp=%d/30）" % intruder.hp)
	_check(keeper.anchor_cell().x >= 2 and keeper.anchor_cell().x <= 6 \
		and keeper.anchor_cell().y >= 2 and keeper.anchor_cell().y <= 6,
		"守卫：出手后站位不越界（停在 %s，区间 (2,2)~(6,6)）" % keeper.anchor_cell())
	# 7b 区间外目标：不回追——只在区间内巡逻（朝中心），目标不掉血
	var outsider := _mk("player", "区外人", Vector2i(14, 2), 1)  # 区间外远处
	outsider.hp = 30
	outsider.max_hp = 30
	m.add_child(outsider)
	_scene([keeper, outsider])
	await m.ai.enemy_act(keeper)
	_check(outsider.hp == 30, "守卫：区间外目标不追猎（区外人 hp=%d/30）" % outsider.hp)
	_check(keeper.anchor_cell().x >= 2 and keeper.anchor_cell().x <= 6 \
		and keeper.anchor_cell().y >= 2 and keeper.anchor_cell().y <= 6,
		"守卫：巡逻也不越界（停在 %s）" % keeper.anchor_cell())
	# 7c 退化：区间未设置（任一角缺省）→ 炮台（驻守出生位，原地攻击/待机）
	var nozone := _mk("enemy", "无区守卫", Vector2i(10, 8), 1)
	nozone.range = 1
	nozone.atk = 10
	nozone.ai_type = "guard"  # ai_area_a/b 出厂 (-1,-1) = 未设置
	var near := _mk("player", "近靶", Vector2i(11, 8), 1)
	near.hp = 30
	near.max_hp = 30
	for u: Unit in [nozone, near]:
		m.add_child(u)
	_scene([nozone, near])
	await m.ai.enemy_act(nozone)
	_check(nozone.anchor_cell() == Vector2i(10, 8) and near.hp < 30,
		"守卫：无区间退化为炮台（原地 %s 攻击，近靶 hp=%d/30）" % [nozone.anchor_cell(), near.hp])
	# 7d 配置透传：ai.area 两种载体（两点数组 / 平铺四元数组）正确装配
	var gm_g1: Unit = m.gm_spawn_unit({"x": 1, "y": 2, "team": "enemy", "name": "GM区间守", "hp": 10,
		"atk": 5, "move": 3, "range": 1,
		"ai": {"type": "guard", "area": [[3, 3], [7, 7]]}})
	_check(gm_g1 != null and gm_g1.ai_type == "guard" and gm_g1.ai_area_a == Vector2i(3, 3) \
		and gm_g1.ai_area_b == Vector2i(7, 7), "守卫透传：area 两点数组装配（%s~%s）" % [
		gm_g1.ai_area_a if gm_g1 != null else Vector2i(-9, -9), gm_g1.ai_area_b if gm_g1 != null else Vector2i(-9, -9)])
	var gm_g2: Unit = m.gm_spawn_unit({"x": 1, "y": 3, "team": "enemy", "name": "GM区间守乙", "hp": 10,
		"atk": 5, "move": 3, "range": 1,
		"ai": {"type": "guard", "area": [1, 1, 5, 5]}})
	_check(gm_g2 != null and gm_g2.ai_area_a == Vector2i(1, 1) and gm_g2.ai_area_b == Vector2i(5, 5),
		"守卫透传：area 平铺四元数组装配")
	# 7e 抵达切换（2026-11-29）：ai_next 配置后巡逻抵达区间中心 → 当回合落账转 AI，一次性消费
	var march_keeper := _mk("enemy", "抵达守卫", Vector2i(4, 4), 1)  # 区间 (2,2)~(6,6) 中心 = (4,4)
	march_keeper.move = 3
	march_keeper.range = 1
	march_keeper.atk = 10
	march_keeper.ai_type = "guard"
	march_keeper.ai_area_a = Vector2i(2, 2)
	march_keeper.ai_area_b = Vector2i(6, 6)
	march_keeper.ai_next = "turret"
	m.add_child(march_keeper)
	_scene([march_keeper])  # 场上无玩家单位 → 无目标 → 巡逻：已站中心 = 场距 0 → 抵达切换
	await m.ai.enemy_act(march_keeper)
	_check(march_keeper.ai_type == "turret" and march_keeper.ai_next == "",
		"守卫：抵达中心一次性转 AI（type=%s next='%s'）" % [march_keeper.ai_type, march_keeper.ai_next])
	# 7e-2 常驻守卫：无 ai_next，抵达中心也不切换（行为同旧，原地待机）
	var stay_keeper := _mk("enemy", "常驻守卫", Vector2i(4, 4), 1)
	stay_keeper.move = 3
	stay_keeper.range = 1
	stay_keeper.atk = 10
	stay_keeper.ai_type = "guard"
	stay_keeper.ai_area_a = Vector2i(2, 2)
	stay_keeper.ai_area_b = Vector2i(6, 6)
	m.add_child(stay_keeper)
	_scene([stay_keeper])
	await m.ai.enemy_act(stay_keeper)
	_check(stay_keeper.ai_type == "guard" and stay_keeper.anchor_cell() == Vector2i(4, 4),
		"守卫：未配置 next 常驻不切换（type=%s 停 %s）" % [stay_keeper.ai_type, stay_keeper.anchor_cell()])
	# 7f 配置透传：ai.next 经 UnitFactory 装配；缺省 = 空串（常驻守卫）
	var gm_g3: Unit = m.gm_spawn_unit({"x": 1, "y": 4, "team": "enemy", "name": "GM抵达守", "hp": 10,
		"atk": 5, "move": 3, "range": 1,
		"ai": {"type": "guard", "area": [1, 1, 5, 5], "next": "default"}})
	_check(gm_g3 != null and gm_g3.ai_next == "default",
		"守卫透传：next 装配（next='%s'）" % (gm_g3.ai_next if gm_g3 != null else "?"))
	_check(gm_g2 != null and gm_g2.ai_next == "", "守卫透传：next 缺省 = 空串（常驻守卫）")
	# 7g 区外进发（2026-11-30）：出生在区间外且一步进不去 → 逐回合朝最近区间格推进，
	# 进区后正常守卫逻辑接管；进发途中不追猎/不出手
	var far_keeper := _mk("enemy", "区外守卫", Vector2i(10, 4), 1)
	far_keeper.move = 2
	far_keeper.range = 1
	far_keeper.atk = 10
	far_keeper.ai_type = "guard"
	far_keeper.ai_area_a = Vector2i(2, 2)
	far_keeper.ai_area_b = Vector2i(6, 6)  # 最近区间格 (6,4)，距离 4 > move 2
	var passer := _mk("player", "路人乙", Vector2i(10, 6), 1)  # 区外远处，考验"不追猎不出手"
	passer.hp = 30
	passer.max_hp = 30
	for u: Unit in [far_keeper, passer]:
		m.add_child(u)
	_scene([far_keeper, passer])
	await m.ai.enemy_act(far_keeper)
	_check(far_keeper.anchor_cell() == Vector2i(8, 4) and passer.hp == 30,
		"守卫：区外朝最近区间格进发（停 %s，路人 hp=%d/30 未被打）" % [far_keeper.anchor_cell(), passer.hp])
	await m.ai.enemy_act(far_keeper)
	_check(far_keeper.anchor_cell().x >= 2 and far_keeper.anchor_cell().x <= 6 \
		and far_keeper.anchor_cell().y >= 2 and far_keeper.anchor_cell().y <= 6,
		"守卫：进发两回合后进区（停 %s）" % far_keeper.anchor_cell())
	_check(passer.hp == 30 and far_keeper.ai_type == "guard",
		"守卫：进区接管正常逻辑（路人 hp=%d/30，type=%s）" % [passer.hp, far_keeper.ai_type])
	print("")
	if failures == 0:
		print("单角色 AI 类型测试：全绿，%d 项通过" % checks)
	else:
		print("单角色 AI 类型测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
