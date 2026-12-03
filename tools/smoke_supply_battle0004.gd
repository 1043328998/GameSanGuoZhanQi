extends SceneTree
## 辎重系统 Battle0004 实关心跳冒烟（2026-11-26，批次①②③④ 端到端验证）：
## 钉死 Battle0004（终局·城池 30×21，首个挂 supply 段的关卡），快速布阵确认后断言：
##  ①  装配：系统实例化 + 配置归一值
##  ②  预备池：全角色池 − 已上阵 5 名（登记/派生；布阵记忆已钉空，见 _run 开头）
##  ③  占点：我方单位站上 (7,10) → 首占 once_bonus + income；敌方站上 contested 不产出；
##      拍板⑤：首占转化为支援点、静态持有（无人仍产/仍蓝）、敌方独占夺取摘除转化点、反攻恢复
##  ④  悬赏：张奇 drop_supply=10 经 _remove_dead 入账
##  ⑤  回合边界：完整敌方回合后 基础+占点 产出入账、occupied/captured_once 状态正确
##  ⑥  增援：supply_place 落子 → 生成（moved=true 当回合不可动）→ 扣费 + 每点配额（拍板③）
##  ⑨  支援点机关（拍板③）：全局放开后每点每回合限 1——已用点从落点集排除、四点全用则拒绝
##      + 拍板④：增援/复阵不受布阵 cap 限制（场上 8 人 > cap 5 断言钉死）
##      + 拍板⑤：(7,10) 首占转化点与常驻支援点同权走配额（角标 4 点、落点/复位全链路）
##  ⑦  全局技能：急救回血 / 净化清减益 / 瘴气范围减益（含辎重不足门控）
##  ⑧  复阵：阵亡入队 → 冷却就绪后按等级快照重建、扣复阵价、出队
##  ⑩  悔棋×辎重（2026-11-29 实报收口）：阵亡入复阵队列后 apply 死亡前快照——单位复活、
##      复阵队列清空、悬赏入账回滚（辎重运行态随快照序列化/还原，三同原则）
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


## 营帐装饰层（2026-11-30）：sprite 子节点反推所在格——与角标注入同一并集口径
func _tent_cells() -> Array:
	var out: Array = []
	if m.board._point_structures_node == null:
		return out
	for sp: Node2D in m.board._point_structures_node.get_children():
		out.append(Vector2i((sp.position / float(m.board.cell_size)).floor()))
	return out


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
	# 辎重表现批次：占领点三态角标开局常驻；Battle0004 (14,10) 有敌驻守 → 开局即红，(7,10) 无人灰
	var cap_entries: Array = m.board._capture_node.entries
	_check(cap_entries.size() == s.points.size() and cap_entries.size() > 0,
		"① 占领点角标开局常驻（%d 点）" % cap_entries.size())
	_check(cap_entries.all(func(e: Dictionary) -> bool:
		return ["free", "ours", "foe"].has(str(e.get("state", "")))),
		"① 角标三态口径合法")
	_check(str(cap_entries[0].get("state", "")) == "free"
		and str(cap_entries[1].get("state", "")) == "foe",
		"① 开局实算：(7,10) 无人灰 / (14,10) 敌守红")
	# 2026-11-30 营帐装饰层：支援 3（13/14/15,18）+ 占领 3（7/14/22,10）全 disjoint → 6 座
	_check(m.board._point_structures_node != null, "① 营帐装饰层已挂载")
	var tents: Array = _tent_cells()
	tents.sort()
	_check(tents == [Vector2i(7, 10), Vector2i(13, 18), Vector2i(14, 10), \
		Vector2i(14, 18), Vector2i(15, 18), Vector2i(22, 10)],
		"① 营帐开局 6 座（支援 3 + 占领 3，并集钉死）")
	# ---- ② 预备池 ----
	var total_chars: int = m.catalog.load_characters().size()
	var deployed_n := 0
	for cid: String in s.deployed_ids:
		if cid != "":
			deployed_n += 1
	_check(deployed_n == 5, "② 初始上阵登记 5 名（cap=5，实际 %d）" % deployed_n)
	_check(s.reserve_ids.size() == total_chars - 5,
		"② 预备池 = 全池 %d − 已上阵 5 = %d（实际 %d）" % [total_chars, total_chars - 5, s.reserve_ids.size()])
	# ---- ③ 占点（2026-12-01 拍板⑥：敌我双向即时——停留即翻转持有，产出仍在边界按持有结算） ----
	var holder := _player_unit(0)
	holder.position = m.board.grid_to_world(Vector2i(7, 10))
	m.settle_capture_ownership()  # 行动收尾本会自动触发（refresh 内联），States 直唤等价
	_check(s.owner_of(0) == "player" and s.deploy_points.size() == 4 \
		and s.deploy_points.has(Vector2i(7, 10)) and s.converted_points.has(Vector2i(7, 10)),
		"③ 首占即转化支援点（deploy_points 3→4，当回合可部署）")
	_check(s.value == 8, "③ 首占 once3 即时入账（5→8，实际 %d）" % s.value)
	_check(s.occupied.has(0) and s.captured_once.has(0), "③ occupied/captured_once 记录")
	_check(m._supply_occupied_income() == 2, "③ 边界产出 = income2（once 已即时入账，不重复）")
	m._refresh_support_point_marks()
	_check(m.board._support_node.entries.size() == 4, "③ 支援点角标含转化点（4 点）")
	# 2026-11-30 营帐装饰层：转化支援点 (7,10) 与占领点同格 → 并集去重，每格恰 1 座、总数仍 6
	var tents3: Array = _tent_cells()
	_check(tents3.size() == 6 and tents3.count(Vector2i(7, 10)) == 1,
		"③ 转化点同格营帐去重（(7,10) 恰 1 座，总数 6）")
	var contested := m._supply_occupied_income()
	_check(contested == 2, "③ 持续占守 = income2（once 不重复，实际 %d）" % contested)
	# 辎重表现批次：三态角标实算——我方站上 ours 蓝 / 敌方同格 foe 红（争夺不产出）/ 撤离回蓝
	m._refresh_capture_point_marks()
	_check(str(m.board._capture_node.entries[0].get("state", "")) == "ours"
		and m.board._capture_node.entries[0].get("cell") == Vector2i(7, 10),
		"③ 占领点角标 = 我方蓝")
	var boss_pre := _enemy_at(Vector2i(14, 1))
	_check(boss_pre != null, "③ 前置：张奇在 (14,1) 可牵引")
	boss_pre.position = m.board.grid_to_world(Vector2i(7, 10))
	m._refresh_capture_point_marks()
	_check(str(m.board._capture_node.entries[0].get("state", "")) == "foe",
		"③ 敌方站上 → 角标红（争夺）")
	_check(m._supply_occupied_income() == 0, "③ 敌方站上 contested 不产出")
	boss_pre.position = m.board.grid_to_world(Vector2i(14, 1))
	m._refresh_capture_point_marks()
	_check(str(m.board._capture_node.entries[0].get("state", "")) == "ours",
		"③ 敌方撤离 → 角标回蓝")
	# 拍板⑤ 静态持有：我方夺取后无人驻守不消失——仍产 income、角标仍蓝
	holder.position = m.board.grid_to_world(Vector2i(6, 10))
	_check(m._supply_occupied_income() == 2, "③ 静态持有：撤离驻守仍产 income2")
	m._refresh_capture_point_marks()
	_check(str(m.board._capture_node.entries[0].get("state", "")) == "ours",
		"③ 静态持有：无人驻守角标仍蓝（不消失）")
	# 拍板⑤ 敌方夺取：独占停留 → 持有翻敌方、转化支援点摘除；我方反攻 → 翻回恢复
	boss_pre.position = m.board.grid_to_world(Vector2i(7, 10))
	m.settle_capture_ownership()  # 拍板⑥：敌方行动收尾即结算（测试直唤等价）
	_check(m._supply_occupied_income() == 0, "③ 敌方独占 → 不产出")
	_check(s.owner_of(0) == "enemy" and s.deploy_points.size() == 3 \
		and not s.deploy_points.has(Vector2i(7, 10)) and not s.converted_points.has(Vector2i(7, 10)),
		"③ 敌方夺取即时：持有翻敌方、转化支援点摘除（4→3）")
	m._refresh_capture_point_marks()
	_check(str(m.board._capture_node.entries[0].get("state", "")) == "foe",
		"③ 敌方持有 → 角标红（静态保持）")
	# 2026-11-30 营帐装饰层：敌方夺取只摘除"转化支援点"身份，(7,10) 占领点身份仍在 → 营帐不动
	var tents3b: Array = _tent_cells()
	_check(tents3b.size() == 6 and tents3b.has(Vector2i(7, 10)),
		"③ 敌方夺取摘除转化点 → 营帐保持 6 座（(7,10) 仍在）")
	boss_pre.position = m.board.grid_to_world(Vector2i(14, 1))
	holder.position = m.board.grid_to_world(Vector2i(7, 10))
	m.settle_capture_ownership()  # 拍板⑥：我方反攻独占即翻回
	_check(m._supply_occupied_income() == 2, "③ 反攻夺回 = income2（once 不重复）")
	_check(s.owner_of(0) == "player" and s.deploy_points.size() == 4 \
		and s.deploy_points.has(Vector2i(7, 10)) and s.converted_points.has(Vector2i(7, 10)),
		"③ 反攻翻回：支援点恢复（3→4）")
	m._refresh_capture_point_marks()
	_check(str(m.board._capture_node.entries[0].get("state", "")) == "ours",
		"③ 夺回 → 角标回蓝")
	# ---- ④ 悬赏 ----
	var boss := _enemy_at(Vector2i(14, 1))
	_check(boss != null and boss.drop_supply == 10, "④ 张奇 drop_supply=10")
	boss.hp = 0
	m._remove_dead([boss])
	_check(s.value == 18, "④ 击杀张奇入账 10（③ once3 已即时入账，当前 %d，期望 18）" % s.value)
	# ---- ⑤ 回合边界（基础 + 占点） ----
	await m._run_enemy_turn()
	if m.game_manager.game_over:
		print("  SKIP  ⑤~⑧：战局已终局，跳过")
	else:
		_check(s.value == 22, "⑤ 回合边界 +2 基础 +2 占点（once3 已在③占领瞬间入账，当前 %d，期望 22）" % s.value)
		_check(s.occupied.has(0), "⑤ 占点状态跨边界保持")
		_check(m._supply_occupied_income_last == 2, "⑤ 占点产出拆分记录 = 2（顶栏 +回合+占领）")
		_check(m.hud.top_bar.supply_button.text.contains("（+2+2）"),
			"⑤ 顶栏读数拆分（实际 %s）" % m.hud.top_bar.supply_button.text)
		await _run_supply_actions()  # ⑩ 段含 await（等阵亡演出出列），须 await 否则协程不执行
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
	_check(s.value == 16 and s.used_reinforce == 1, "⑥ 扣费 6 + 每回合计数（value=%d）" % s.value)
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
	m._cancel_supply_action()  # 不实际部署第二人：⑦ 的资金断言以 value=16 为基线
	# ---- ⑦ 全局技能：急救 → 净化 → 瘴气 ----
	rookie.hp = maxi(1, rookie.hp - 5)
	var hp_before := rookie.hp
	_check(m.start_supply_skill(0), "⑦ 急救进入目标选择")
	m._do_supply_skill(rookie)
	_check(rookie.hp == mini(rookie.max_hp, hp_before + 12), "⑦ 急救回血 power12（%d→%d）" % [hp_before, rookie.hp])
	_check(s.value == 12 and s.used_skill == 1, "⑦ 技能扣费 4（value=%d）" % s.value)
	# 净化：先挂减益（拍板② 每回合技能限 1——配额复位走边界路径，此处直置测效果层）
	s.used_skill = 0
	var weaken_def: Dictionary = m.buff_defs.get("weaken", {})
	rookie.add_buff(weaken_def.duplicate(true), "冒烟")
	_check(rookie.buffs.size() > 0, "⑦ 前置：减益已挂上（%s）" % str(rookie.buffs.size()))
	_check(m.start_supply_skill(1), "⑦ 净化进入目标选择")
	m._do_supply_skill(rookie)
	_check(rookie.buffs.is_empty(), "⑦ 净化清除全部减益")
	_check(s.value == 7, "⑦ 净化扣费 5（value=%d）" % s.value)
	# 瘴气：先验证资金门控，补足后施放；落点动态找"我方单位射程内 + 敌方单位半径 1"的格
	_check(not s.can_cast(3), "⑦ 瘴气资金门控（value 7 < 8）")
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
	_check(s.value == 19, "⑦ 瘴气扣费 8（value=%d）" % s.value)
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
	_check(s.value == 11, "⑧ 复阵扣费 8（value=%d）" % s.value)
	# ---- ⑨ 支援点机关配额（拍板③）+ 拍板⑤ 转化点 ----
	# (13,18) ⑥ 已用、(14,18) ⑧ 复阵已用、(15,18) 空闲、(7,10) ③ 反攻后转化支援点（拍板⑤）
	s.add_supply(20)  # 11 → 31，够三次增援（6×3）
	_check(not s.can_deploy_at(Vector2i(13, 18)) and not s.can_deploy_at(Vector2i(14, 18)) \
		and s.can_deploy_at(Vector2i(15, 18)) and s.can_deploy_at(Vector2i(7, 10)),
		"⑨ 已用点封禁、空闲点可用（数据层，含转化点 (7,10)）")
	m._refresh_support_point_marks()
	var marks: Array = m.board._support_node.entries
	_check(marks.size() == 4 and bool(marks[0].get("used", false)) and bool(marks[1].get("used", false)) \
		and not bool(marks[2].get("used", true)) and not bool(marks[3].get("used", true)),
		"⑨ 角标层注入 4 点（3 常驻 + (7,10) 转化）且已用态正确（蓝/灰）")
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
	# 拍板⑤ 钉死：转化点与常驻点同权走配额——先把驻守 (7,10) 的单位挪开腾空格子
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0 and u.anchor_cell() == Vector2i(7, 10):
			u.position = m.board.grid_to_world(Vector2i(4, 17))
			break
	_check(m.start_supply_place("reinforce", rid3), "⑨ 第三人进落点选择")
	_check(m._supply_place_cells.has(Vector2i(15, 18)) and m._supply_place_cells.has(Vector2i(7, 10)) \
		and not m._supply_place_cells.has(Vector2i(13, 18)) and not m._supply_place_cells.has(Vector2i(14, 18)),
		"⑨ 落点集 = 空闲支援点 (15,18) + 转化点 (7,10)")
	m._do_supply_place(Vector2i(15, 18))
	_check(s.value == 25 and s.can_deploy_at(Vector2i(7, 10)) and not s.can_deploy_at(Vector2i(15, 18)),
		"⑨ 第三人部署后转化点仍空闲（value=%d）" % s.value)
	_check(m.start_supply_place("reinforce", rid4), "⑨ 第四人进落点选择（转化点可用）")
	_check(m._supply_place_cells.has(Vector2i(7, 10)), "⑨ 落点集含转化支援点 (7,10)")
	m._do_supply_place(Vector2i(7, 10))
	_check(s.value == 19 and not s.can_deploy_at(Vector2i(7, 10)) and not s.any_point_available(),
		"⑨ 部署后四点全用（value=%d）" % s.value)
	# 拍板④：增援/复阵不受布阵 cap（=5）限制——场上 8 人 = 初始 5 + ⑥ 增援 + ⑧ 复阵 + ⑨ 增援×2
	var alive := 0
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0:
			alive += 1
	_check(alive == 8, "⑨ 超上限部署在场 %d 人（> cap 5，拍板④ 钉死）" % alive)
	s.on_turn_boundary()  # 边界复位（完整递减路径在单测/⑤覆盖，此处直调测效果层）
	_check(s.can_deploy_at(Vector2i(13, 18)) and s.can_deploy_at(Vector2i(14, 18)) \
		and s.can_deploy_at(Vector2i(15, 18)) and s.can_deploy_at(Vector2i(7, 10)) \
		and s.any_point_available(), "⑨ 回合边界配额复位（含转化点）")
	var rid5 := ""
	for cid: String in s.reserve_ids:
		if not s.deployed_ids.has(cid):
			rid5 = cid
			break
	if rid5 != "":
		_check(m.start_supply_place("reinforce", rid5), "⑨ 复位后第五人可进落点选择")
		m._cancel_supply_action()
	else:
		_check(true, "⑨ 预备池已空，落点选择复查跳过")
	# ---- ⑩ 辎重运行态随悔棋应用回滚（2026-11-29 实报收口：悔棋复活但复阵界面还在 / 辎重值不回滚）----
	for i: int in 120:  # 等同 _await_dying_cleared：apply 守卫要求无阵亡演出在飞
		if m.dying_count() == 0:
			break
		await process_frame
	var vet10: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0 and u.character_id != "":
			vet10 = u
			break
	_check(vet10 != null, "⑩ 前置：存在可阵亡的有名我方单位")
	if vet10 != null:
		var vid10 := vet10.character_id
		var val10: int = s.value
		var snap10: Dictionary = SaveSystem.serialize_battle_state(m)  # 死亡前快照（含 supply 段）
		vet10.hp = 0
		m._remove_dead([vet10])
		_check(s.respawn_queue.has(vid10), "⑩ 阵亡进复阵队列（复阵界面数据源）")
		s.add_supply(6)  # 悬赏入账模拟
		m.battle_undo.apply(snap10)  # 悔棋应用同一出口（= step_back 内部应用）
		var vet10_back: Unit = null
		for u: Unit in m.units:
			if is_instance_valid(u) and u.character_id == vid10 and u.hp > 0:
				vet10_back = u
		_check(vet10_back != null, "⑩ 悔棋应用：阵亡单位复活（实报核心）")
		_check(not s.respawn_queue.has(vid10),
			"⑩ 悔棋应用：复阵队列随快照回滚（复阵界面不再挂已复活单位）")
		_check(s.value == val10, "⑩ 悔棋应用：悬赏入账随快照回滚（value=%d，期望 %d）" % [s.value, val10])
