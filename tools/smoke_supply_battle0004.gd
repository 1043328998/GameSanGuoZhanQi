extends SceneTree
## 辎重系统 Battle0004 实关心跳冒烟（2026-11-26，批次①②③④ 端到端验证）：
## 钉死 Battle0004（终局·城池 30×21，首个挂 supply 段的关卡），快速布阵确认后断言：
##  ①  装配：系统实例化 + 配置归一值
##  ②  预备池：全角色池 − 已上阵 5 名（登记/派生；布阵记忆已钉空，见 _run 开头）
##  ③  占点：我方单位站上 (7,10) → 首占 once_bonus + income；敌方站上 contested 不产出
##  ④  悬赏：张奇 drop_supply=10 经 _remove_dead 入账
##  ⑤  回合边界：完整敌方回合后 基础+占点 产出入账、occupied/captured_once 状态正确
##  ⑥  增援：supply_place 落子 → 生成（moved=true 当回合不可动）→ 扣费 + 每点配额（拍板③）
##  ⑨  支援点机关（拍板③）：全局放开后每点每回合限 1——已用点从落点集排除、三点全用则拒绝
##      + 拍板④：增援/复阵不受布阵 cap 限制（场上 7 人 > cap 5 断言钉死）
##  ⑦  全局技能：急救回血 / 净化清减益 / 瘴气范围减益（含辎重不足门控）
##  ⑧  复阵：阵亡入队 → 冷却就绪后按等级快照重建、扣复阵价、出队
## 运行：godot --headless --path D:\game-01 -s res://tools/smoke_supply_battle0004.gd

var checks := 0
var failures := 0
var m: Main


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _player_unit(i := 0) -> Unit:
	var n := 0
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0:
			if n == i:
				return u
			n += 1
	return null


func _enemy_at(cell: Vector2i) -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "enemy" and u.hp > 0 and u.anchor_cell() == cell:
			return u
	return null


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	# 纪律 #29（钉死测试输入）：清空本关布阵记忆再进关。记忆写在共享进度（user://），
	# 上次运行确认布阵时会回写 quick_deploy 结果——不清则第二次运行起读回旧记忆，
	# 上阵数/站位随运行次数漂移（2026-11-28 实报：② 期望 4 实际 5、⑦ 找不到敌落点）
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	# ---- ① 装配 ----
	_check(m.supply != null, "① supply 段存在 → 系统实例化")
	if m.supply == null:
		quit(1)
		return
	var s: SupplySystem = m.supply
	_check(s.value == 5 and s.turn_income == 2 and s.deploy_points.size() == 3
		and s.respawn_enabled and s.skills.size() == 4, "① 配置归一（start5/income2/点3/复阵/技4）")
	# 布阵相位：快速布阵 + 确认开战
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	_check(m.supply_panel != null, "① 辎重抽屉已建")
	_check(m.hud.top_bar.supply_button.visible, "① 顶栏辎重按钮已揭示")
	# ---- ② 预备池 ----
	var total_chars: int = m.catalog.load_characters().size()
	var deployed_n := 0
	for cid: String in s.deployed_ids:
		if cid != "":
			deployed_n += 1
	_check(deployed_n == 5, "② 初始上阵登记 5 名（cap=5，实际 %d）" % deployed_n)
	_check(s.reserve_ids.size() == total_chars - 5,
		"② 预备池 = 全池 %d − 已上阵 5 = %d（实际 %d）" % [total_chars, total_chars - 5, s.reserve_ids.size()])
	# ---- ③ 占点 ----
	var holder := _player_unit(0)
	holder.position = m.board.grid_to_world(Vector2i(7, 10))
	var inc := m._supply_occupied_income()
	_check(inc == 5, "③ 首占 (7,10) = income2 + once3（实际 %d）" % inc)
	_check(s.occupied.has(0) and s.captured_once.has(0), "③ occupied/captured_once 记录")
	var contested := m._supply_occupied_income()
	_check(contested == 2, "③ 持续占守 = income2（once 不重复，实际 %d）" % contested)
	# ---- ④ 悬赏 ----
	var boss := _enemy_at(Vector2i(14, 1))
	_check(boss != null and boss.drop_supply == 10, "④ 张奇 drop_supply=10")
	boss.hp = 0
	m._remove_dead([boss])
	_check(s.value == 15, "④ 击杀张奇入账 10（当前 %d，期望 15）" % s.value)
	# ---- ⑤ 回合边界（基础 + 占点） ----
	await m._run_enemy_turn()
	if m.game_manager.game_over:
		print("  SKIP  ⑤~⑧：战局已终局，跳过")
	else:
		_check(s.value == 19, "⑤ 回合边界 +2 基础 +2 占点（当前 %d，期望 19）" % s.value)
		_check(s.occupied.has(0), "⑤ 占点状态跨边界保持")
		_run_supply_actions()
	print("")
	if failures == 0:
		print("辎重 Battle0004 冒烟：全绿，%d 项通过" % checks)
	else:
		print("辎重 Battle0004 冒烟：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


func _run_supply_actions() -> void:
	var s: SupplySystem = m.supply
	# ---- ⑥ 增援 ----
	var rid := ""
	for cid: String in s.reserve_ids:
		if not s.deployed_ids.has(cid):
			rid = cid
			break
	_check(rid != "" and s.can_deploy(rid, false), "⑥ 预备池成员可增援")
	_check(m.start_supply_place("reinforce", rid), "⑥ start_supply_place 进入落点选择")
	_check(m.targeting_mode == "supply_place" and m._supply_place_cells.has(Vector2i(13, 18)),
		"⑥ 辎重点 (13,18) 在合法落点集")
	m._do_supply_place(Vector2i(13, 18))
	var rookie: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.character_id == rid:
			rookie = u
	_check(rookie != null and rookie.moved, "⑥ 增援生成且当回合不可动（moved=true）")
	_check(s.value == 13 and s.used_reinforce == 1, "⑥ 扣费 6 + 每回合计数（value=%d）" % s.value)
	var rid2 := ""
	for cid: String in s.reserve_ids:
		if not s.deployed_ids.has(cid) and cid != rid:
			rid2 = cid
			break
	# 拍板③（Battle0004 全局 per_turn.reinforce=0）：第二人不受全局限制，但 (13,18) 已被每点配额封掉
	_check(m.start_supply_place("reinforce", rid2), "⑥ 全局放开后第二人可再进落点选择")
	_check(not m._supply_place_cells.has(Vector2i(13, 18)),
		"⑥ 已部署支援点 (13,18) 被每点配额排除（部署点1回合只能部署1位）")
	_check(m._supply_place_cells.has(Vector2i(14, 18)) and m._supply_place_cells.has(Vector2i(15, 18)),
		"⑥ 其余支援点 (14,18)/(15,18) 仍可用")
	m._cancel_supply_action()  # 不实际部署第二人：⑦ 的资金断言以 value=13 为基线
	# ---- ⑦ 全局技能：急救 → 净化 → 瘴气 ----
	rookie.hp = maxi(1, rookie.hp - 5)
	var hp_before := rookie.hp
	_check(m.start_supply_skill(0), "⑦ 急救进入目标选择")
	m._do_supply_skill(rookie)
	_check(rookie.hp == mini(rookie.max_hp, hp_before + 12), "⑦ 急救回血 power12（%d→%d）" % [hp_before, rookie.hp])
	_check(s.value == 9 and s.used_skill == 1, "⑦ 技能扣费 4（value=%d）" % s.value)
	# 净化：先挂减益（拍板② 每回合技能限 1——配额复位走边界路径，此处直置测效果层）
	s.used_skill = 0
	var weaken_def: Dictionary = m.buff_defs.get("weaken", {})
	rookie.add_buff(weaken_def.duplicate(true), "冒烟")
	_check(rookie.buffs.size() > 0, "⑦ 前置：减益已挂上（%s）" % str(rookie.buffs.size()))
	_check(m.start_supply_skill(1), "⑦ 净化进入目标选择")
	m._do_supply_skill(rookie)
	_check(rookie.buffs.is_empty(), "⑦ 净化清除全部减益")
	_check(s.value == 4, "⑦ 净化扣费 5（value=%d）" % s.value)
	# 瘴气：先验证资金门控，补足后施放；落点动态找"我方单位射程内 + 敌方单位半径 1"的格
	_check(not s.can_cast(3), "⑦ 瘴气资金门控（value 4 < 8）")
	s.add_supply(20)
	s.used_skill = 0
	# 纪律 #29：钉死落点——rookie 挪到 (5,16)；敌人在 ⑤ 敌方回合后位置是动态的，
	# 同样钉死：拉一个 1×1 敌人站到 (5,15)（rookie 身旁，恒在 range 3 方形落点集内）。
	# aoe_landing = 我方单位锚点 range 方形内非障碍格（main.start_supply_skill），与布阵站位解耦
	rookie.position = m.board.grid_to_world(Vector2i(5, 16))
	var bow: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "enemy" and u.hp > 0 and u.size == 1:
			bow = u
			break
	_check(bow != null, "⑦ 前置：场上有 1×1 敌人可牵引")
	bow.position = m.board.grid_to_world(Vector2i(5, 15))
	_check(m.start_supply_skill(3), "⑦ 瘴气进入落点选择")
	var cast_cell := Vector2i(-1, -1)
	for c: Vector2i in m.aoe_landing:
		if m.board.world_to_grid(bow.position) == c:
			cast_cell = c
			break
	_check(cast_cell == Vector2i(5, 15), "⑦ 前置：牵引敌在 rookie 射程内落点集（%s）" % str(cast_cell))
	m._do_supply_skill(cast_cell)
	var debuffed := false
	for b: BattleBuff in bow.buffs:
		if b.id == "weaken":
			debuffed = true
	_check(debuffed, "⑦ 瘴气半径 1 命中 (5,15) 牵引敌（weaken）")
	_check(s.value == 16, "⑦ 瘴气扣费 8（value=%d）" % s.value)
	# ---- ⑧ 复阵 ----
	var vet := _player_unit(1)
	var vet_id := vet.character_id
	var vet_level := vet.level
	vet.hp = 0
	m._remove_dead([vet])
	_check(s.respawn_queue.has(vet_id) and int(s.respawn_queue[vet_id]) == 3, "⑧ 阵亡入复阵队列（冷却 3）")
	s.respawn_queue[vet_id] = 0  # 冷却就绪（递减路径在单测覆盖）
	s.used_reinforce = 0  # ⑥ 已用掉本回合增援配额；复位路径在⑤边界覆盖，此处直置测复阵效果层
	_check(s.can_deploy(vet_id, true), "⑧ 冷却就绪可复阵")
	_check(m.start_supply_place("respawn", vet_id), "⑧ start_supply_place(respawn) 进入落点选择")
	m._do_supply_place(Vector2i(14, 18))
	var revived: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.character_id == vet_id and u.hp > 0:
			revived = u
	_check(revived != null and revived.level == vet_level, "⑧ 复阵按等级快照重建（Lv.%d=Lv.%d）" % [revived.level if revived else -1, vet_level])
	_check(not s.respawn_queue.has(vet_id), "⑧ 复阵出队")
	_check(s.value == 8, "⑧ 复阵扣费 8（value=%d）" % s.value)
	# ---- ⑨ 支援点机关配额（拍板③）：(13,18) ⑥ 已用、(14,18) ⑧ 复阵已用、(15,18) 空闲 ----
	s.add_supply(20)  # 8 → 28，够两次增援（6×2）
	_check(not s.can_deploy_at(Vector2i(13, 18)) and not s.can_deploy_at(Vector2i(14, 18)) \
		and s.can_deploy_at(Vector2i(15, 18)), "⑨ 已用点封禁、空闲点可用（数据层）")
	m._refresh_support_point_marks()
	var marks: Array = m.board._support_node.entries
	_check(marks.size() == 3 and bool(marks[0].get("used", false)) and bool(marks[1].get("used", false)) \
		and not bool(marks[2].get("used", true)), "⑨ 角标层注入 3 点且已用态正确（蓝/灰）")
	var rid3 := ""
	var rid4 := ""
	for cid: String in s.reserve_ids:
		if not s.deployed_ids.has(cid) and cid != rid and cid != rid2:
			if rid3 == "":
				rid3 = cid
			elif rid4 == "":
				rid4 = cid
				break
	_check(rid3 != "" and rid4 != "" and s.can_deploy(rid3, false), "⑨ 预备池还有可增援成员")
	_check(m.start_supply_place("reinforce", rid3), "⑨ 第三人进落点选择")
	_check(m._supply_place_cells.has(Vector2i(15, 18)) \
		and not m._supply_place_cells.has(Vector2i(13, 18)) and not m._supply_place_cells.has(Vector2i(14, 18)),
		"⑨ 落点集只剩空闲支援点 (15,18)")
	m._do_supply_place(Vector2i(15, 18))
	_check(s.value == 22 and not s.any_point_available(), "⑨ 部署后三点全用（value=%d）" % s.value)
	# 拍板④：增援/复阵不受布阵 cap（=5）限制——场上 7 人 = 初始 5 + ⑥ 增援 + ⑧ 复阵 + ⑨ 增援
	var alive := 0
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0:
			alive += 1
	_check(alive == 7, "⑨ 超上阵上限部署在场 %d 人（> cap 5，拍板④ 钉死）" % alive)
	_check(not m.start_supply_place("reinforce", rid4), "⑨ 支援点全用 → 拒绝进落点选择")
	s.on_turn_boundary()  # 边界复位（完整递减路径在单测/⑤覆盖，此处直调测效果层）
	_check(s.can_deploy_at(Vector2i(13, 18)) and s.can_deploy_at(Vector2i(14, 18)) \
		and s.can_deploy_at(Vector2i(15, 18)) and s.any_point_available(), "⑨ 回合边界配额复位")
	_check(m.start_supply_place("reinforce", rid4), "⑨ 复位后第四人可进落点选择")
	m._cancel_supply_action()
