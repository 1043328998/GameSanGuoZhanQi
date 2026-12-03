extends SceneTree
## 操作交互重构回归测试（2026-12-02，方案见 docs/操作交互重构方案.md）：
## 指令菜单（COMMAND 态）拆除后的新链路不变量（headless 不见演出）：
##   ① 移动落位即普攻目标模式：_start_move 收尾 state==TARGETING 且 targeting_mode=="attack"
##   ② 落位后无敌人可打也绝不自动待机（仍 TARGETING，selected.moved==false）
##   ③ 普攻目标态右键 = 撤销移动回 SELECTED（位置还原），不再弹指令菜单
##   ④ 技能目标态右键 = 回普攻目标模式（落位不撤销），可再右键一级撤销移动
##   ⑤ 待机守卫：SELECTED / 普攻目标态可下达（moved=true）；IDLE / 技能目标态不响应
##   ⑥ 抽屉技能点击守卫：冷却 / MP 不足只提示不切状态；合法技能直进目标选择（含选中态站桩施法）
##   ⑦ canto（突击移动）单位落位不进目标模式，直接回 IDLE 置灰
##   ⑧ can_standby_now 口径：查看态（抽屉显示非选中单位）/悔棋态/敌方回合均 false
##   ⑨ 敌人查看非 toggle（三期）：选中态再点同一敌人保持查看，退出只走右键/点空地
##   ⑩ 落位呈现减负 + 可查看（三期）：不铺射程橙区/弱高亮；射程外敌人=查看；
##      查看中点击消费 = 点敌人看/换看、点其余退查看；右键只退查看不撤移动
##   ⑪ 改选先撤草稿 + 情境取消钮（三期）：改选出口统一 _switch_to_unit（有草稿先回行动原点）；
##      context_back_label 随状态切换（取消选中/撤回移动/← 返回）
##   ⑬ 点空格取消单位选择（三期增补）：普攻目标态点非蓝空格 = 撤草稿+取消选中回 IDLE；
##      锁定中先撤锁（分级不回退）；原地待命无草稿直接收选中；
##      锁定中点蓝格只撤锁不改落点（实报：点敌自动攻击原地待命中点相邻格误移动）
##   ⑭ 行动槽（四期；2026-12-03 修订）：选中己方单位 = 待机大钮替换结束回合（STANDBY）；
##      普攻目标态（含移动落位后，锁定窗同）= 待机——落位后按大钮收工、移动保留；
##      技能/换位/辎重目标态 = 取消（CANCEL），查看敌人 = 留空（EMPTY），
##      IDLE/无选中 = 结束回合（END_TURN）；待机使能随单位行动状态翻转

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


## 合成单位（同 test_battle_undo 口径）
func _mk(team: String, name: String, anchor: Vector2i) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = team
	u.unit_name = name
	u.size = 1
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	u.max_hp = 30
	u.hp = 30
	u.atk = 10
	u.def = 0
	return u


func _find(name: String) -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.unit_name == name:
			return u
	return null


func _find_free_cell(near: Vector2i) -> Vector2i:
	for r: int in range(0, 40):
		for dy: int in range(-r, r + 1):
			for dx: int in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var c := near + Vector2i(dx, dy)
				if m.board.is_in_bounds(c) and Rules.birth_valid(c, 1, m.board, m.units):
					return c
	return near


func _wait_idle() -> void:
	for i: int in 300:
		await process_frame
		if m.state == Main.State.IDLE and not m.busy:
			break


## 等状态机抵达指定态（_undo_move 等协程收尾是异步的，单帧不够）
func _wait_state(s: int) -> void:
	for i: int in 300:
		await process_frame
		if m.state == s and not m.busy:
			break


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 甲（玩家）与乙（敌人）相邻出生：乙放在甲的右侧邻格
	var cell_a := _find_free_cell(Vector2i(4, 4))
	var atk := _mk("player", "甲", cell_a)
	m.add_child(atk)
	m.units.append(atk)
	var cell_b := _find_free_cell(cell_a + Vector2i(2, 0))
	var tgt := _mk("enemy", "乙", cell_b)
	m.add_child(tgt)
	m.units.append(tgt)
	await process_frame

	# ---- ① 移动落位即普攻目标模式 ----
	m._select_unit(atk)
	m._set_state(Main.State.SELECTED)
	_check(m.state == Main.State.SELECTED, "① 选中进入 SELECTED")
	# 目标格 = 乙左侧邻格（移动后贴身可打）
	var dest := cell_b + Vector2i(-1, 0)
	_check(m.board.is_in_bounds(dest), "① 目标格在界内")
	await m._start_move(atk, dest)
	_check(m.state == Main.State.TARGETING, "① 落位即 TARGETING（无指令菜单态）")
	_check(m.targeting_mode == "attack", "① 落位即普攻目标模式")
	_check(m.attackable.size() > 0, "① 可攻击集按新位置重算（贴身含乙）")
	# ---- ② 无敌人可打也不自动待机：换一块远离乙的落位 ----
	m._reset_interaction()
	m._select_unit(atk)
	m._set_state(Main.State.SELECTED)
	# 选一格远离乙的移动
	var far_dest := cell_a + Vector2i(-2, 0)
	if not m.board.is_in_bounds(far_dest) or not Rules.birth_valid(far_dest, 1, m.board, m.units):
		far_dest = cell_a + Vector2i(0, 2)
		if not m.board.is_in_bounds(far_dest) or not Rules.birth_valid(far_dest, 1, m.board, m.units):
			far_dest = _find_free_cell(cell_a + Vector2i(0, 3))
	await m._start_move(atk, far_dest)
	_check(m.state == Main.State.TARGETING, "② 落位后无敌人可打：仍 TARGETING")
	_check(not atk.moved, "② 绝不自动待机（moved=false）")
	# ---- ③ 普攻目标态右键 = 撤销移动（回到本次移动前的格子 = ①落位处） ----
	m._on_right_click()
	await _wait_state(Main.State.SELECTED)
	_check(m.state == Main.State.SELECTED, "③ 普攻目标态右键回 SELECTED")
	_check(m.board.world_to_grid(atk.position) == dest, "③ 位置还原（撤销移动回移动前格子）")
	# ---- ⑤ 待机从 SELECTED 可下达 / IDLE 不响应 ----
	_check(m.can_standby_now(), "⑤ SELECTED 态待机可用")
	m._on_wait_pressed()
	await process_frame
	_check(atk.moved, "⑤ 待机生效（moved=true）")
	m._reset_interaction()
	m._on_wait_pressed()
	_check(m.state == Main.State.IDLE, "⑤ IDLE 态待机不响应（守卫拦截）")
	# ---- ⑦ canto 落位不进目标模式 ----
	var atk2 := _find("甲")
	atk2.moved = false
	atk2.canto = true
	m._select_unit(atk2)
	m._set_state(Main.State.SELECTED)
	m._enter_post_move_attack()
	_check(m.state == Main.State.IDLE, "⑦ canto 单位不进目标模式（直接收工回 IDLE）")
	_check(m.selected == null, "⑦ canto 收工后无选中")
	atk2.canto = false
	# ---- ⑨ 技能目标态右键 = 回普攻目标模式（落位不撤） ----
	m._select_unit(atk2)
	m._set_state(Main.State.SELECTED)
	var skill_pos := atk2.position
	m.targeting_mode = "skill_dmg"
	m.active_skill = {"id": "s_x", "params": {"target": "unit_enemy", "range": 1}}
	m._set_state(Main.State.TARGETING)
	m._on_right_click()
	for i: int in 300:  # _back_to_attack_targeting 同步路径，等一帧即可达
		await process_frame
		if m.targeting_mode == "attack":
			break
	_check(m.state == Main.State.TARGETING and m.targeting_mode == "attack",
		"⑨ 技能目标右键回普攻目标模式")
	_check(atk2.position == skill_pos, "⑨ 回退不落位撤销（位置不变）")
	m._on_right_click()  # 再右键一级 = 撤销移动（原地待命路径为空，立即回 SELECTED）
	await _wait_state(Main.State.SELECTED)
	_check(m.state == Main.State.SELECTED, "⑨ 普攻目标态再右键回 SELECTED")
	# ---- ⑥ 抽屉技能点击守卫 ----
	m.active_skill = {}
	m.targeting_mode = "attack"
	# 冷却中：给提示不切状态
	atk2.cooldowns["s_cd"] = 2
	m._on_drawer_skill_clicked({"id": "s_cd", "params": {"mp_cost": 0, "target": "self"}})
	_check(m.state == Main.State.SELECTED, "⑥ 冷却中点击技能：状态不变（提示拦截）")
	atk2.cooldowns.clear()
	# MP 不足：给提示不切状态
	atk2.mp = 0
	m._on_drawer_skill_clicked({"id": "s_mp", "params": {"mp_cost": 5, "target": "self"}})
	_check(m.state == Main.State.SELECTED, "⑥ MP 不足点击技能：状态不变（提示拦截）")
	# 合法（self 非面积 buff 技）：直进目标选择，无需先移动（站桩施法）
	m._on_drawer_skill_clicked({"id": "s_ok", "params": {"mp_cost": 0, "target": "self"}})
	_check(m.state == Main.State.TARGETING and m.targeting_mode == "skill_aoe_self",
		"⑥ 合法技能直进目标选择（选中态站桩施法）")
	# ---- ⑧ 待机/施法在特殊态不可用 ----
	_check(not m.can_standby_now(), "⑧ 技能目标选择中待机不可用")
	_check(m.action_slot_mode() == Main.ActionSlot.CANCEL, "⑧ 技能目标态行动槽 = 取消")
	m.targeting_mode = "swap"
	m._on_drawer_skill_clicked({"id": "s_ok", "params": {"mp_cost": 0, "target": "self"}})
	_check(m.targeting_mode == "swap", "⑧ 换位模式不被技能点击劫持")
	# ---- ⑩ 蓝格改落点（2026-12-02 二期）：目标模式下点 reachable 内其他格 = 重寻址 ----
	m._reset_interaction()
	var atk3 := _find("甲")
	m._select_unit(atk3)
	m._set_state(Main.State.SELECTED)
	await m._start_move(atk3, dest)   # 首段移动（同 ① 落点）
	_check(m.state == Main.State.TARGETING and m.targeting_mode == "attack",
		"⑩ 前置：首段移动落位进普攻目标模式")
	# 另选一个原点可达的可停靠格（排除当前落点与友军通道展示格）
	var alt := Vector2i(-99, -99)
	for c: Variant in m.reachable:
		var cc: Vector2i = c
		if cc != dest and Rules.birth_valid(cc, 1, m.board, m.units) \
				and m.board.find_path(dest, cc, 1, Rules.path_blocked(atk3, m.units)).size() > 0:
			alt = cc
			break
	_check(alt != Vector2i(-99, -99), "⑩ 前置：存在可重寻址的目标格")
	var hist_before: int = m.battle_undo.history_size()
	var origin: Vector2i = m.move_from_cell
	var base: int = m.move_from_moved_cells   # 行动段基点（奔袭等能力的段累计基准）
	var expected: int = base + m.board.find_path(origin, alt, 1, Rules.path_blocked(atk3, m.units)).size()
	# 走 _handle_left_click 全链路（世界坐标 → 画布坐标换算与运行时一致）
	var canvas_pos: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(alt)
	m._handle_left_click(canvas_pos)
	await _wait_state(Main.State.TARGETING)
	_check(m.board.world_to_grid(atk3.position) == alt, "⑩ 点蓝格改落点：单位直走新落点（不回原点）")
	_check(m.state == Main.State.TARGETING and m.targeting_mode == "attack",
		"⑩ 重寻址后回到普攻目标模式")
	_check(m.battle_undo.history_size() == hist_before,
		"⑩ 重寻址不拍悔棋帧（粒度不随改落点虚增）")
	_check(atk3.moved_cells == expected,
		"⑩ 步数按原点直达口径（非累计，防来回刷奔袭）")
	# 连续第二次重寻址：计数仍按原点直达，不叠加
	var alt2 := Vector2i(-99, -99)
	for c: Variant in m.reachable:
		var cc: Vector2i = c
		if cc != alt and cc != dest and Rules.birth_valid(cc, 1, m.board, m.units) \
				and m.board.find_path(alt, cc, 1, Rules.path_blocked(atk3, m.units)).size() > 0:
			alt2 = cc
			break
	if alt2 != Vector2i(-99, -99):
		var canvas_pos2: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(alt2)
		m._handle_left_click(canvas_pos2)
		await _wait_state(Main.State.TARGETING)
		var expected2: int = base + m.board.find_path(origin, alt2, 1, Rules.path_blocked(atk3, m.units)).size()
		_check(atk3.moved_cells == expected2, "⑩ 二次重寻址计数仍按原点直达（不叠加）")
		_check(m.battle_undo.history_size() == hist_before, "⑩ 二次重寻址仍不拍帧")
	# 技能目标态点蓝格 ≠ 重寻址（右键回普攻模式后再改的歧义防护）
	m.targeting_mode = "skill_dmg"
	m.active_skill = {"id": "s_x", "params": {"target": "unit_enemy", "range": 1}}
	var pos_skill := atk3.position
	m._handle_left_click(canvas_pos)
	await process_frame
	_check(atk3.position == pos_skill and m.targeting_mode == "skill_dmg",
		"⑩ 技能目标态点蓝格不改落点（防施法/走位歧义）")
	# ---- ⑪ 三期：查看保持 / 落位呈现减负 / 落位查看 / 改选撤草稿 / 情境钮标签 ----
	m._reset_interaction()
	var atk4 := _find("甲")
	# 丙 = 远处敌人（落位查看对象）；丁 = 远处未行动友军（改选对象，须落在行动可达集之外，
	# 否则点击会被"蓝格改落点"分支先消费）
	var cell_c := _find_free_cell(cell_a + Vector2i(6, 6))
	var far_enemy := _mk("enemy", "丙", cell_c)
	m.add_child(far_enemy)
	m.units.append(far_enemy)
	var cell_d := _find_free_cell(cell_a + Vector2i(0, -6))
	if maxi(absi(cell_d.x - cell_a.x), absi(cell_d.y - cell_a.y)) <= 4:
		cell_d = _find_free_cell(cell_a + Vector2i(8, 0))
	var ally := _mk("player", "丁", cell_d)
	m.add_child(ally)
	m.units.append(ally)
	await process_frame
	# (a) 问题1：选中态反复点同一敌人 = 保持查看（不再 toggle 切回我方）。
	# 查看对象用辐射集外的丙（点辐射集内的敌人 = 自动移动攻击，见 ⑫b）
	m._select_unit(atk4)
	m._set_state(Main.State.SELECTED)
	_check(not m.attackable.values().has(far_enemy), "⑪a 前置：丙在辐射集外（点击=查看而非攻击）")
	var canvas_enemy: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(cell_c)
	m._handle_left_click(canvas_enemy)
	await process_frame
	_check(m._enemy_view == far_enemy, "⑪a 选中态点（辐射集外）敌人进入查看")
	m._handle_left_click(canvas_enemy)  # 再点同一敌人（旧行为 = 退出查看切回我方）
	await process_frame
	_check(m._enemy_view == far_enemy and m.state == Main.State.SELECTED,
		"⑪a 再点同一敌人保持查看（不 toggle 弹回）")
	m._on_right_click()
	await process_frame
	_check(m._enemy_view == null and m.state == Main.State.SELECTED,
		"⑪a 右键退查看保持选中（抽屉切回选中单位）")
	# (b) 问题4+3：落位呈现减负（无射程橙区/弱高亮）+ 情境钮标签随状态切换
	m._reset_interaction()
	m._select_unit(atk4)
	m._set_state(Main.State.SELECTED)
	_check(m.context_back_label() == m.text_db.plain("command.deselect"),
		"⑪b SELECTED 情境钮标签 = 取消选中")
	await m._start_move(atk4, dest)
	_check(m._targeting_range_cells.is_empty() and m._targeting_weak_cells.is_empty(),
		"⑪b 落位不铺射程橙区/弱高亮（呈现减负）")
	_check(m.attackable.size() > 0, "⑪b 可攻击红盖顶保留")
	_check(m.context_back_label() == m.text_db.plain("command.undo_move"),
		"⑪b 落位有草稿情境钮标签 = 撤回移动")
	# (c) 问题4：落位后点射程外敌人 = 查看；查看中右键只退查看不撤移动
	var canvas_far: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(cell_c)
	m._handle_left_click(canvas_far)
	await process_frame
	_check(m._enemy_view == far_enemy and m.state == Main.State.TARGETING,
		"⑪c 落位后点射程外敌人 = 查看（原无效飘字口子打开）")
	_check(m.board.world_to_grid(atk4.position) == dest, "⑪c 查看不改落点（位置不变）")
	m._on_right_click()
	await process_frame
	_check(m._enemy_view == null and m.state == Main.State.TARGETING
		and m.board.world_to_grid(atk4.position) == dest,
		"⑪c 查看中右键只退查看、不撤移动")
	# (d) 问题2：落位后改选其他友军 = 先撤回移动回行动原点再切选
	var origin4: Vector2i = m.move_from_cell
	var canvas_ally: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(cell_d)
	m._handle_left_click(canvas_ally)
	await _wait_state(Main.State.SELECTED)
	_check(m.selected == ally, "⑪d 改选后选中丁")
	_check(m.board.world_to_grid(atk4.position) == origin4, "⑪d 旧单位已撤回行动原点（草稿废弃）")
	_check(m.move_from_cell == Vector2i(-1, -1), "⑪d 草稿哨兵已清（防泄漏到下一段）")
	_check(not atk4.moved, "⑪d 旧单位未行动（非沉默提交）")
	# (e) 技能目标态情境钮 = 返回；IDLE 无标签
	m.targeting_mode = "skill_dmg"
	m.active_skill = {"id": "s_x", "params": {"target": "unit_enemy", "range": 1}}
	m._set_state(Main.State.TARGETING)
	_check(m.context_back_label() == m.text_db.plain("command.back"),
		"⑪e 技能目标态情境钮标签 = ← 返回")
	m._reset_interaction()
	_check(m.context_back_label() == "", "⑪e IDLE 无情境钮标签")
	# (f) 原地待命（无走出移动）无撤回标签；右键空转回 SELECTED（哨兵守卫）
	m._select_unit(atk4)
	m._set_state(Main.State.SELECTED)
	await m._start_move(atk4, m.board.world_to_grid(atk4.position))  # 点自己 = 原地待命
	_check(m.state == Main.State.TARGETING and m.context_back_label() == "",
		"⑪f 原地待命无草稿：无撤回标签")
	m._on_right_click()
	await _wait_state(Main.State.SELECTED)
	_check(m.state == Main.State.SELECTED, "⑪f 原地待命后右键回 SELECTED（哨兵守卫空转不炸）")
	# ---- ⑫ 三期增补：改选撤草稿瞬移 / 点敌自动移动攻击 ----
	# (a) 改选撤草稿 = 瞬移：同拍完成（不播走回去补间），不阻塞下一单位操作
	m._reset_interaction()
	var atk5 := _find("甲")
	atk5.moved = false
	m._select_unit(atk5)
	m._set_state(Main.State.SELECTED)
	var pos_before: Vector2i = m.board.world_to_grid(atk5.position)
	await m._start_move(atk5, dest)
	_check(m.state == Main.State.TARGETING, "⑫a 前置：落位进普攻目标态")
	var canvas_ally2: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(cell_d)
	m._handle_left_click(canvas_ally2)  # 改选丁：撤草稿应同拍瞬移完成
	_check(m.state == Main.State.SELECTED and m.selected == ally
		and m.board.world_to_grid(atk5.position) == pos_before,
		"⑫a 改选撤草稿瞬移（同拍完成零等待）")
	# (b) 选中态点辐射集内敌人 = 自动移动到合适落位 + 直达伤害预测
	m._select_unit(atk5)
	m._set_state(Main.State.SELECTED)
	_check(m.attackable.values().has(tgt), "⑫b 前置：乙在选中辐射集内")
	var canvas_tgt: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(cell_b)
	m._handle_left_click(canvas_tgt)
	await _wait_state(Main.State.TARGETING)
	_check(m._locked_target == tgt, "⑫b 点敌自动移动后直达伤害预测（锁定窗）")
	_check(Rules.cell_unit_distance(m.board.world_to_grid(atk5.position), tgt) <= atk5.range,
		"⑫b 自动落位在射程内")
	_check(m.board.world_to_grid(atk5.position) != pos_before, "⑫b 自动移动到合适落位")
	var hp_before: int = tgt.hp
	m._handle_left_click(canvas_tgt)  # 再点一次 = 确认攻击
	await _wait_idle()
	_check(tgt.hp < hp_before, "⑫b 再点确认攻击（伤害结算）")
	# (c) 落位后点"并集内但当前够不着"的敌人 = 自动重寻址走近打 + 直达伤害预测
	var atk6 := _find("甲")
	atk6.moved = false
	m._reset_interaction()
	m._select_unit(atk6)
	m._set_state(Main.State.SELECTED)
	await m._start_move(atk6, far_dest)   # 远离乙的首段移动（far_dest = ② 的远落点）
	_check(not m.attackable.values().has(tgt), "⑫c 前置：落位后乙不在当前可攻击集")
	_check(m._can_auto_attack(tgt), "⑫c 前置：乙仍在辐射并集内")
	m._handle_left_click(canvas_tgt)
	await _wait_state(Main.State.TARGETING)
	_check(m._locked_target == tgt, "⑫c 并集敌人点击 = 自动重寻址 + 直达伤害预测")
	_check(Rules.cell_unit_distance(m.board.world_to_grid(atk6.position), tgt) <= atk6.range,
		"⑫c 重寻址落位在射程内")
	# ---- ⑬ 点空格取消单位选择（2026-12-02 实报）----
	# (a) 落位后有草稿：点空地 = 撤回移动回行动原点 + 取消选中回 IDLE，悔棋移动帧出列
	m._reset_interaction()
	var atk7 := _find("甲")
	atk7.moved = false
	m._select_unit(atk7)
	m._set_state(Main.State.SELECTED)
	var origin7: Vector2i = m.board.world_to_grid(atk7.position)
	var dest13: Vector2i = dest
	if dest13 == origin7:
		dest13 = _find_free_cell(cell_a + Vector2i(3, 3))
	var hist13: int = m.battle_undo.history_size()  # 移动前基线（取消后帧应出列，回到此值）
	await m._start_move(atk7, dest13)
	_check(m.state == Main.State.TARGETING and m._action_has_draft_move(),
		"⑬a 前置：落位有走出草稿")
	_check(m.battle_undo.history_size() == hist13 + 1, "⑬a 前置：首段移动已拍悔棋帧")
	var empty_cell := _find_free_cell(cell_a + Vector2i(10, 10))
	_check(m.board.is_in_bounds(empty_cell) and not m.reachable.has(empty_cell),
		"⑬a 前置：目标为空地且不在可达集内")
	var canvas_empty: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(empty_cell)
	m._handle_left_click(canvas_empty)
	await _wait_idle()
	_check(m.state == Main.State.IDLE and m.selected == null,
		"⑬a 点空格取消选中回 IDLE")
	_check(m.board.world_to_grid(atk7.position) == origin7,
		"⑬a 草稿已撤回行动原点")
	_check(m.move_from_cell == Vector2i(-1, -1), "⑬a 草稿哨兵已清")
	_check(not atk7.moved, "⑬a 单位未行动（非沉默提交）")
	_check(m.battle_undo.history_size() == hist13, "⑬a 移动帧随取消出列（不留痕）")
	# (b) 原地待命（无走出草稿）：点空地 = 直接取消选中（无撤回环节）
	m._select_unit(atk7)
	m._set_state(Main.State.SELECTED)
	await m._start_move(atk7, m.board.world_to_grid(atk7.position))  # 点自己 = 原地待命
	_check(m.state == Main.State.TARGETING and not m._action_has_draft_move(),
		"⑬b 前置：原地待命无草稿")
	m._handle_left_click(canvas_empty)
	await _wait_idle()
	_check(m.state == Main.State.IDLE and m.selected == null,
		"⑬b 无草稿点空格直接取消选中")
	# (c) 锁定中点空格 = 只撤锁，不取消行动（右键分级第一级不回退）
	if m.board.world_to_grid(atk7.position) == dest:
		m._select_unit(atk7)
		m._set_state(Main.State.SELECTED)
		await m._start_move(atk7, far_dest)  # 先挪开，保证去 dest 是本段首段移动
	m._select_unit(atk7)
	m._set_state(Main.State.SELECTED)
	await m._start_move(atk7, dest)
	_check(m.attackable.values().has(tgt), "⑬c 前置：落位可攻击乙")
	var canvas_tgt13: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(cell_b)
	m._handle_left_click(canvas_tgt13)  # click1 = 锁定乙
	_check(m._locked_target == tgt, "⑬c 前置：锁定乙")
	m._handle_left_click(canvas_empty)
	await process_frame
	_check(m._locked_target == null and m.state == Main.State.TARGETING
		and m.board.world_to_grid(atk7.position) == dest,
		"⑬c 锁定中点空格只撤锁（不取消行动、不动落点）")
	# (d) 锁定中点蓝格 = 只撤锁，不改落点（2026-12-02 实报修订）：锁定（伤害预告挂出）中
	# 点可达格，意图不可能是"静默把单位搬走"——实报链路：选中我方→点敌自动攻击原地待命
	# （当前格即可打）→点相邻格单位误移动，与"查看敌人中点可达格误移动"旧 bug 同症
	var alt13 := Vector2i(-99, -99)
	for c: Variant in m.reachable:
		var cc: Vector2i = c
		if cc != dest and Rules.birth_valid(cc, 1, m.board, m.units) \
				and m.board.find_path(dest, cc, 1, Rules.path_blocked(atk7, m.units)).size() > 0:
			alt13 = cc
			break
	if alt13 != Vector2i(-99, -99):
		m._handle_left_click(canvas_tgt13)  # click1 = 重新锁定乙
		_check(m._locked_target == tgt, "⑬d 前置：锁定乙（伤害预告挂出）")
		var canvas_alt13: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(alt13)
		m._handle_left_click(canvas_alt13)  # 锁定中点蓝格：旧行为 = 重寻址误移动
		await process_frame
		_check(m._locked_target == null and m.state == Main.State.TARGETING,
			"⑬d 锁定中点蓝格只撤锁（保持目标模式）")
		_check(m.board.world_to_grid(atk7.position) == dest,
			"⑬d 锁定中点蓝格单位不动（不误改落点）")
	# ---- ⑭ 四期：行动槽单大按钮（待机/取消/留空/结束回合四态互斥）----
	m._reset_interaction()
	var atk8 := _find("甲")
	atk8.moved = false
	_check(m.action_slot_mode() == Main.ActionSlot.END_TURN, "⑭ IDLE 无选中 = 结束回合")
	m._refresh_action_slot()
	_check(m.hud.top_bar.end_turn_button.visible
		and not m.hud.top_bar.action_button.visible, "⑭ IDLE 槽位显示结束回合")
	m._select_unit(atk8)
	m._set_state(Main.State.SELECTED)
	_check(m.action_slot_mode() == Main.ActionSlot.STANDBY, "⑭ SELECTED 己方未行动 = 待机")
	m._refresh_action_slot()
	_check(m.hud.top_bar.action_button.visible and not m.hud.top_bar.end_turn_button.visible,
		"⑭ 待机大钮替换结束回合（同槽位互斥）")
	_check(m.hud.top_bar.action_button.text == m.text_db.plain("command.wait"),
		"⑭ 待机钮文案 = command.wait")
	# 已行动单位：待机钮可见但禁用（使能随守卫翻转）
	atk8.moved = true
	m._refresh_action_slot()
	_check(m.hud.top_bar.action_button.visible and m.hud.top_bar.action_button.disabled,
		"⑭ 已行动单位待机钮禁用")
	atk8.moved = false
	await m._start_move(atk8, dest)
	_check(m.action_slot_mode() == Main.ActionSlot.STANDBY, "⑭ 普攻目标态（落位） = 待机")
	m._refresh_action_slot()
	_check(m.hud.top_bar.action_button.text == m.text_db.plain("command.wait"),
		"⑭ 落位后钮文案 = command.wait")
	m._on_action_slot_pressed()  # 待机 = 收工：移动保留（不回撤），moved=true 后回 IDLE
	await _wait_state(Main.State.IDLE)
	_check(atk8.moved, "⑭ 落位后待机生效（moved=true，落位不回撤）")
	_check(m.board.world_to_grid(atk8.position) == dest,
		"⑭ 待机收工后单位仍在落位格")
	_check(m.action_slot_mode() == Main.ActionSlot.END_TURN,
		"⑭ 待机收工后 = 结束回合")
	# 查看敌人 = 槽位留空（两钮全隐）
	atk8.moved = false
	m._select_unit(atk8)
	m._set_state(Main.State.SELECTED)
	m._enter_enemy_view(far_enemy)
	_check(m.action_slot_mode() == Main.ActionSlot.EMPTY, "⑭ 查看敌人 = 留空")
	m._refresh_action_slot()
	_check(not m.hud.top_bar.end_turn_button.visible
		and not m.hud.top_bar.action_button.visible, "⑭ 查看敌人槽位两钮全隐")
	m._reset_interaction()
	print("")
	print("操作交互重构测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks])
	quit(1 if failures > 0 else 0)
