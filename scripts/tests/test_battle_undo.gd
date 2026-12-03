extends SceneTree
## 悔棋系统回归测试（2026-11-26 初版；2026-11-27 三期改时间线+游标模型，方案见 docs/悔棋系统方案.md）：
## 时间线 = 玩家行动提交前的全量战场帧（序列化口径与存档同一出口），悔棋 = 游标移回某拍并
## 全量重建单位（读档直建分支）。本套件锁逻辑不变量（headless 不见演出）：
##   场景① 基础快照：开局即有一帧可退（悔棋的"终点线"），按钮使能；实时态不可前进
##   场景② 移动悔棋：位置 / 步数累计 / 状态机还原，单位是新实例（按名查找）；首退实物化"当前状态"帧
##   场景③ 普攻悔棋：双方 hp / 行动标记还原（行动在历史态发起 = 分支，截断被覆盖的未来）
##   场景④ 击杀悔棋：阵亡出列的单位复活、阵容数还原（hp = 所到帧的行动前值）
##   场景⑤ 待机悔棋：moved 标记还原
##   场景⑤b 行动段合并拍帧（2026-11-29 实报"悔棋刷移动力"）：移动+攻击只拍移动帧，攻击拍帧
##          合并跳过；悔棋一步=整段行动撤销（不存在"移动后攻击前"中间帧——其重建态满移动力可再动）
##   场景⑥ 守卫与回退链：busy 中悔棋被拒绝且时间线不丢；连续 ◀ 到最旧帧后拒绝、时间线保留、按钮禁用
##   场景⑦（并入⑥）连续回退：多行动逐拍回退，直到基础帧；再退被拒
##   场景⑧ 重建视觉字段还原：class_id/sprite_art/tier_scale/朝向随快照还原（贴图不出错），
##          旧档格式（中文职业名、无新四键）按职业名反查类定义兜底
##   场景⑨ 悔棋态（四期，天地劫式）：进入悔棋态（无背景悔棋条）/ 点单位查看该拍状态（不行动）/
##          ◀▶ 步进战场跟随（模式保持、行动冻结）/ 取消回进入帧 / 确认落定 / 分支截断未来
##   场景⑩ 灰按钮回归（2026-11-27 用户实报）：退到最旧帧后按钮灰，发起行动（分支拍帧）立即使能——
##          旧弹出式栈"弹空后永灰"的根因在新模型下结构性消除
##   场景⑪ 新回合灰钮回归（2026-11-29 用户实报）：敌方回合收尾时有尸体在阵亡演出（0.9s 出列定时器
##          在飞）→ capture 守卫（dying_count>0）静默跳过拍帧且不刷新按钮，新回合悔棋钮滞留"演出中
##          禁用"旧态，须先点单位（_set_state 刷新）才恢复。修复 = 收尾 _await_dying_cleared 等尸体出列
##          再拍基准帧 + 出列即刷新按钮（_defer_free_unit 补 _refresh_undo_button）
##   场景⑫ 悔棋×辎重运行态（2026-11-29 用户实报"复活但复阵界面还在"）：supply 段随快照序列化/还原
##          （三同原则）——复阵队列/辎重值与单位同一帧回滚，▶ 前进则死亡态一并复现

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


## 合成单位（不入职业公式，快照/重建走 from_save 直建分支：序列化的字段类内缺省齐全）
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


## 按名找单位（悔棋重建后实例全换，旧引用失效，必须按名重查）
func _find(name: String) -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.unit_name == name:
			return u
	return null


func _cell_of(name: String) -> Vector2i:
	var u := _find(name)
	return m.board.world_to_grid(u.position) if u != null else Vector2i(-99, -99)


## 等 main 回到空闲（行动收尾/回 IDLE/非 busy）
func _wait_idle() -> void:
	for i: int in 300:
		await process_frame
		if m.state == Main.State.IDLE and not m.busy:
			break


## 找出生合法的空格（出生校验与生产 spawn 同口径；合成单位直插 units 不走该校验，
## 但悔棋重建走 _spawn_unit——落点不合法的单位会在重建时被跳过，必须提前保证合法）
func _find_free_cell(m, near: Vector2i) -> Vector2i:
	for r: int in range(0, 40):
		for dy: int in range(-r, r + 1):
			for dx: int in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:  # 只扫环带，近处优先
					continue
				var c := near + Vector2i(dx, dy)
				if m.board.is_in_bounds(c) and Rules.birth_valid(c, 1, m.board, m.units):
					return c
	return near


func _run() -> void:
	# 钉死启动关（同 test_ai_turn 口径，Battle0001 无布阵段，deploy 守卫直接跳过）
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 合成单位追加进战场（保留关卡单位：快照含双方，重建口径同生产）。
	# 落点经出生校验（与 _spawn_unit 重建同口径）；入场即补一帧快照：开局基准帧不含
	# 合成单位，补拍后悔棋链才覆盖它们
	var cell_a := _find_free_cell(m, Vector2i(4, 4))
	var atk := _mk("player", "甲", cell_a)
	m.add_child(atk)
	m.units.append(atk)
	var cell_b := _find_free_cell(m, Vector2i(0, 6))
	var tgt := _mk("enemy", "乙", cell_b)
	m.add_child(tgt)
	m.units.append(tgt)
	m.battle_undo.capture()  # 合成入场帧（时间线 = [开局基准, 合成入场]）
	# 从真实可达集取移动目标（写死坐标可能落在占位/不可达格上）
	var home := cell_a
	var dest := Vector2i(-1, -1)
	var reach: Dictionary = m.board.get_reachable(home, atk.eff_move(), atk.size,
		Rules.path_blocked(atk, m.units), Rules.land_blocked(atk, m.units))
	for c: Vector2i in reach:
		if c != home:
			dest = c
			break
	# ---- 场景①：基础快照与按钮使能 ----
	_check(m.battle_undo != null, "① 悔棋管理器已实例化")
	_check(m.battle_undo.history_size() == 2, "① 基础+入场快照=2")
	_check(m.battle_undo.current_pos() == -1, "① 初始游标=实时态")
	_check(str(m.battle_undo.history()[0].get("label", "")) == "开局部署", "① 基准帧标签=开局部署")
	_check(m.battle_undo.can_undo(), "① 开局可悔")
	_check(not m.battle_undo.can_redo(), "① 实时态不可前进")
	_check(not m.battle_undo.step_forward(), "① 实时态 step_forward 拒绝")
	_check(not m.hud.top_bar.undo_button.disabled, "① 悔棋按钮使能")
	_check(m.text_db.plain("ui.top_bar.undo") == "悔棋", "① 悔棋按钮文案经 TextDB")
	_check(dest != Vector2i(-1, -1), "① 可达目标格存在 %s" % dest)
	# ---- 场景②：移动悔棋（首退实物化"当前状态"帧） ----
	m.selected = atk
	await m._start_move(atk, dest)  # 直驱移动（提交点拍快照）
	await _wait_idle()
	_check(_cell_of("甲") == dest, "② 移动到位 %s" % dest)
	_check(_find("甲").moved_cells > 0, "② 步数累计 >0")
	_check(m.battle_undo.history_size() == 3, "② 行动前快照已入列")
	m._undo_one_step()
	await process_frame
	_check(_cell_of("甲") == home, "② 悔棋：位置还原 %s" % home)
	_check(_find("甲").moved_cells == 0, "② 悔棋：步数累计还原 0")
	_check(_find("甲").moved == false, "② 悔棋：行动标记还原（可再动）")
	_check(m.state == Main.State.IDLE and not m.busy, "② 悔棋：状态机回 IDLE 且非 busy")
	_check(m.battle_undo.history_size() == 4, "② 悔棋：首退实物化当前状态帧（3+1）")
	_check(m.battle_undo.current_pos() == 2, "② 悔棋：游标=移动前帧")
	_check(m.battle_undo.can_undo(), "② 悔棋后仍可悔（游标>0）")
	_check(m.battle_undo.can_redo(), "② 悔棋后可前进（当前状态帧在顶）")
	# ---- 场景③：普攻悔棋（历史态再行动 = 分支截断） ----
	var atk2 := _find("甲")
	var tgt2 := _find("乙")
	var hp0: int = tgt2.hp
	var dmg_expect: int = m.resolver.calc_damage(atk2, tgt2)
	var size_before_3: int = m.battle_undo.history_size()
	await m._do_attack(atk2, tgt2)
	await _wait_idle()
	_check(_find("乙").hp == hp0 - dmg_expect, "③ 普攻结算掉血=%d" % dmg_expect)
	_check(_find("甲").moved == true, "③ 普攻后行动标记=moved")
	_check(m.battle_undo.history_size() == size_before_3 - 1, "③ 历史态行动=分支：覆盖的未来（当前状态帧）被截断")
	m._undo_one_step()
	await process_frame
	_check(_find("乙").hp == hp0, "③ 悔棋：目标 hp 还原")
	_check(_find("甲").moved == false, "③ 悔棋：行动标记还原")
	_check(m.battle_undo.current_pos() == 2, "③ 悔棋：游标回到移动前帧")
	# ---- 场景④：击杀悔棋（单位复活） ----
	atk2 = _find("甲")
	tgt2 = _find("乙")
	tgt2.hp = 1  # 必死
	var units_before: int = m.units.size()
	await m._do_attack(atk2, tgt2)
	await _wait_idle()
	_check(m.units.size() == units_before - 1, "④ 击杀后出列（-1）")
	_check(_find("乙") == null, "④ 阵亡单位已离场")
	# 尸体立即出列（合成单位无动画层）；若有延迟演出则等其落定
	for i: int in 60:
		if m.dying_count() == 0:
			break
		await process_frame
	m._undo_one_step()
	await process_frame
	_check(m.units.size() == units_before, "④ 悔棋：阵容数还原")
	_check(_find("乙") != null and _find("乙").hp == hp0, "④ 悔棋：阵亡单位复活且 hp=所到帧行动前值")
	# ---- 场景⑤：待机悔棋 ----
	# 2026-12-02 交互重构：COMMAND 态已拆，待机守卫放宽为 SELECTED/普攻目标态（can_standby_now）
	var atk3 := _find("甲")
	m.selected = atk3
	m.state = Main.State.TARGETING
	m.targeting_mode = "attack"
	m._on_wait_pressed()  # 待机提交点拍快照
	_check(_find("甲").moved == true, "⑤ 待机后 moved")
	m._undo_one_step()
	await process_frame
	_check(_find("甲").moved == false, "⑤ 悔棋：待机撤销，moved 还原")
	# ---- 场景⑤b：行动段合并拍帧（2026-11-29 用户实报"悔棋到移动阶段移动力全部补全"）----
	# 根因：移动/攻击各拍一帧，"移动后、攻击前"中间帧里单位 moved=false（行动段进度只在交互
	# 状态机），重建回自由态后选中即满移动力可再动。修复 = 本段已移动过（moved_cells>0）的行动
	# 拍帧合并跳过：移动+攻击只拍移动帧，悔棋一步 = 整段行动撤销，直接回到移动前。
	var tgt_b := _find("乙")
	_check(tgt_b != null, "⑤b 乙存活（击杀悔棋后复活口径）")
	m._undo_capture("⑤b翻实时")  # 历史态拍帧 = 翻回实时态（顶帧即行动前，不重复入列）
	# 找出生点：可达集内含乙四邻格（移动后可贴身攻击）
	var cell_enemy: Vector2i = m.board.world_to_grid(tgt_b.position)
	var cell_bing := Vector2i(-1, -1)
	var cell_hit := Vector2i(-1, -1)
	for r: int in range(0, 12):
		if cell_bing != Vector2i(-1, -1):
			break
		for dy: int in range(-r, r + 1):
			for dx: int in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var cand: Vector2i = cell_enemy + Vector2i(dx, dy)
				if not m.board.is_in_bounds(cand) or not Rules.birth_valid(cand, 1, m.board, m.units):
					continue
				var probe := _mk("player", "丙探", cand)
				var reach5: Dictionary = m.board.get_reachable(cand, probe.eff_move(), 1,
					Rules.path_blocked(probe, m.units), Rules.land_blocked(probe, m.units))
				for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					if reach5.has(cell_enemy + d):
						cell_bing = cand
						cell_hit = cell_enemy + d
						break
				if cell_bing != Vector2i(-1, -1):
					break
	_check(cell_bing != Vector2i(-1, -1), "⑤b 存在可贴身攻击的出生点 %s" % cell_bing)
	if cell_bing != Vector2i(-1, -1):
		var bing := _mk("player", "丙", cell_bing)
		m.add_child(bing)
		m.units.append(bing)
		m.battle_undo.capture()  # 丙入场帧
		var size_5b: int = m.battle_undo.history_size()
		m.selected = bing
		await m._start_move(bing, cell_hit)
		await _wait_idle()
		_check(_cell_of("丙") == cell_hit, "⑤b 移动到位 %s" % cell_hit)
		_check(_find("丙").moved_cells > 0, "⑤b 本段已移动（moved_cells>0）")
		_check(m.battle_undo.history_size() == size_5b + 1, "⑤b 移动拍帧入列（行动段首帧）")
		_check(str(m.battle_undo.history()[-1].get("label", "")) == "移动 · 丙",
			"⑤b 顶帧标签=移动 · 丙")
		var hp_5b: int = _find("乙").hp
		await m._do_attack(_find("丙"), _find("乙"))
		await _wait_idle()
		_check(_find("乙").hp < hp_5b, "⑤b 攻击结算掉血")
		_check(m.battle_undo.history_size() == size_5b + 1, "⑤b 行动段合并：攻击不再单独拍帧")
		m._undo_one_step()
		await process_frame
		_check(_cell_of("丙") == cell_bing, "⑤b 悔棋一步=整段撤销：回到移动前位置")
		_check(_find("丙").moved_cells == 0, "⑤b 悔棋：步数累计还原（移动前帧满移动力=合法状态）")
		_check(_find("丙").moved == false, "⑤b 悔棋：单位可重新行动")
		_check(_find("乙").hp == hp_5b, "⑤b 悔棋：攻击伤害一并回滚")
	# ---- 场景⑥：busy 守卫 + 连续回退到最旧帧 ----
	# busy 守卫直测（不动真实补间——headless 无帧率保证，协程时序测试不可靠）：
	# _on_undo_pressed 的 busy 早退 + step_back 的守卫，双重拒绝且时间线不丢
	m.busy = true
	var hist_guard: int = m.battle_undo.history_size()
	var pos_guard: int = m.battle_undo.current_pos()
	m._undo_one_step()  # busy 早退：静默拒绝
	_check(m.battle_undo.history_size() == hist_guard, "⑥ busy 中悔棋入口：时间线不丢")
	_check(not m.battle_undo.restore_previous(), "⑥ busy 中 restore_previous 拒绝")
	_check(m.battle_undo.history_size() == hist_guard and m.battle_undo.current_pos() == pos_guard,
		"⑥ busy 中守卫：时间线与游标不动")
	m.busy = false
	# 连续 ◀ 回退：击杀前 → … → 入场帧（合成单位复位）→ 开局基准（合成单位退场）→ 最旧拒绝
	var size_6: int = m.battle_undo.history_size()
	while m.battle_undo.can_undo() and m.battle_undo.current_pos() > 1:
		m._undo_one_step()
		await process_frame
	_check(m.battle_undo.current_pos() == 1, "⑥ 连续回退：停在入场帧（游标=1）")
	_check(_find("甲") != null and _cell_of("甲") == cell_a, "⑥ 入场帧应用：合成单位归位")
	m._undo_one_step()
	await process_frame
	_check(m.battle_undo.current_pos() == 0, "⑥ 再退：游标=0（开局基准）")
	_check(_find("甲") == null, "⑥ 基础帧应用：合成单位按快照退场")
	_check(m.battle_undo.history_size() == size_6, "⑥ 回退不截断：时间线保留（游标模型）")
	_check(not m.battle_undo.can_undo(), "⑥ 最旧帧不可再悔")
	_check(not m.battle_undo.step_back(), "⑥ 最旧帧 step_back 拒绝")
	_check(m.battle_undo.current_pos() == 0, "⑥ 拒绝后游标不动")
	_check(m.hud.top_bar.undo_button.disabled, "⑥ 最旧帧：悔棋按钮禁用")
	# ---- 场景⑧：重建视觉字段还原（2026-11-26 贴图 bug 回归：快照只存中文职业名，重建后
	# class_id/sprite_art/tier/朝向静默失效——static 立绘翻动画、骑兵贴图缩水、触发类能力断键）----
	# ⑥ 末尾游标=0（身在开局基准帧）：先实物化当前战场，再经一次"行动拍帧"把游标翻回实时态，
	# 之后改动朝向 → step_back 应用含正确朝向的顶帧——锁字段随快照还原
	var cell_cav := _find_free_cell(m, Vector2i(8, 8))
	var cav: Unit = m._spawn_unit({"team": "player", "name": "重骑甲", "class": "yulin_heavy_cavalry",
		"x": cell_cav.x, "y": cell_cav.y, "level": 1}, false)
	_check(cav != null, "⑧ GM 加重骑成功")
	_check(cav.class_id == "yulin_heavy_cavalry", "⑧ 重骑出厂 class_id")
	_check(cav.sprite_art == "static", "⑧ 重骑出厂 sprite_art=static")
	var cell_tac := _find_free_cell(m, Vector2i(10, 10))
	var tac: Unit = m._spawn_unit({"team": "player", "name": "策士乙", "class": "tactician",
		"x": cell_tac.x, "y": cell_tac.y, "level": 1}, false)
	_check(tac != null and tac.sprite_art == "static", "⑧ 策士出厂 sprite_art=static")
	var tier0: float = cav.tier_scale
	_check(tier0 > 1.0, "⑧ 重骑出厂 tier_scale>1（medium 档生效）=%.1f" % tier0)
	cav.restore_facing(Unit.Facing.RIGHT)
	# ⑥ 末尾游标=0（身在历史帧）：materialize_live 只对实时态（_pos=-1）生效，
	# 先拍一帧翻回实时态，再实物化——之后改动朝向 → step_back 应用含正确朝向的顶帧
	m._undo_capture("⑧准备")  # 历史态拍帧=翻回实时态（顶帧即行动前，不重复入列）
	_check(m.battle_undo.current_pos() == -1, "⑧ 拍帧后游标回实时态")
	m.battle_undo.materialize_live()  # 顶帧="当前状态"（含 RIGHT 朝向），游标指向它
	_check(m.battle_undo.current_pos() == m.battle_undo.history_size() - 1, "⑧ 实物化：游标=顶帧")
	m._undo_capture("⑧收尾")  # 再拍一帧翻回实时态（顶帧内容即行动前，不重复入列）
	_check(m.battle_undo.current_pos() == -1, "⑧ 收尾拍帧后游标=实时态")
	cav.restore_facing(Unit.Facing.LEFT)  # 改动 → 实时态偏离顶帧
	m._undo_one_step()
	await process_frame
	var cav2 := _find("重骑甲")
	_check(cav2 != null, "⑧ 悔棋后重骑仍在")
	_check(cav2.class_id == "yulin_heavy_cavalry", "⑧ 悔棋：class_id 还原（触发类能力查找键）")
	_check(cav2.sprite_art == "static", "⑧ 悔棋：sprite_art 还原 static（不翻动画层）")
	_check(cav2.tier_scale == tier0, "⑧ 悔棋：tier_scale 还原（贴图不缩水）")
	_check(cav2.facing == Unit.Facing.RIGHT, "⑧ 悔棋：朝向还原 RIGHT")
	_check(_find("策士乙") != null and _find("策士乙").sprite_art == "static", "⑧ 悔棋：策士 sprite_art 仍 static")
	_check(m.battle_undo.can_redo(), "⑧ 悔棋后可前进回当前状态帧")
	# 旧档兼容：v6 及更早存档格式（无 class_id/dir/sprite_art/tier 四键，"class"=中文职业名）
	# 重建须按职业名反查类定义兜底——锁 name-match 兜底不被未来的"显式键优先"改回归
	var cell_old := _find_free_cell(m, Vector2i(6, 6))
	var old_u: Unit = m._spawn_unit({"team": "player", "name": "旧档兵", "class": "羽林重骑",
		"x": cell_old.x, "y": cell_old.y, "size": 1, "level": 1, "hp": 10, "max_hp": 10,
		"atk": 4, "def": 2, "move": 5, "range": 1, "skills": [], "sprite_id": "yulin_heavy_cavalry",
		"moved": false}, true)
	_check(old_u != null, "⑧ 旧档格式单位重建成功")
	if old_u != null:
		_check(old_u.class_id == "yulin_heavy_cavalry", "⑧ 旧档：职业名反查 class_id")
		_check(old_u.tier_scale == tier0, "⑧ 旧档：tier_scale 按类定义兜底=出厂值")
		_check(old_u.sprite_art == "static", "⑧ 旧档：sprite_art 按类定义兜底 static")
		_check(old_u.facing == Unit.Facing.DOWN, "⑧ 旧档：无 dir 键 = 缺省朝向 down")
	# ---- 场景⑨：时间线导航（三期）——历史标签 / restore_steps / ◀▶ 导航 / 跳帧 / 分支截断 ----
	# 此刻游标停在某历史帧：先拍一帧翻回实时态，再改动 + 拍帧造出两帧可验证的退场语义：
	# 步A 帧无临时兵，步B 帧有——回退应用步A 则临时兵退场
	m._undo_capture("⑧末")  # 历史态拍帧=翻回实时态（顶帧即行动前，不重复入列）
	cav2 = _find("重骑甲")
	cav2.restore_facing(Unit.Facing.DOWN)  # 改动 → 下一拍与顶帧内容不同（避免等值帧）
	m._undo_capture("步A")
	var cell_t := _find_free_cell(m, Vector2i(12, 8))
	var temp_u: Unit = m._spawn_unit({"team": "player", "name": "临时兵", "class": "lancer",
		"x": cell_t.x, "y": cell_t.y, "level": 1}, false)
	_check(temp_u != null, "⑨ 临时兵入场")
	m._undo_capture("步B")
	m._refresh_undo_button()  # 生产路径由行动收尾 _set_state 刷新；测试直拍无行动，手动补一次
	var h0: int = m.battle_undo.history_size()
	var hist: Array[Dictionary] = m.battle_undo.history()
	_check(str(hist[h0 - 2].get("label", "")) == "步A" and str(hist[h0 - 1].get("label", "")) == "步B",
		"⑨ 历史末两帧标签=拍取点标签")
	_check(int(hist[h0 - 1].get("turn", 0)) >= 1, "⑨ 历史帧带回合数")
	_check(not m.hud.top_bar.undo_button.disabled, "⑨ 悔棋按钮使能")
	# restore_steps 边界：非正数/超栈深拒绝且不丢时间线
	_check(not m.battle_undo.restore_steps(0), "⑨ restore_steps(0) 拒绝")
	_check(not m.battle_undo.restore_steps(h0 + 1), "⑨ restore_steps 超栈深拒绝")
	_check(m.battle_undo.history_size() == h0 and m.battle_undo.current_pos() == -1,
		"⑨ 拒绝后时间线与游标不动")
	# restore_steps(2)：实物化 + 游标 -2，应用步A（临时兵入场之前）→ 临时兵退场
	_check(m.battle_undo.restore_steps(2), "⑨ restore_steps(2) 成功")
	_check(_find("临时兵") == null, "⑨ restore_steps(2)：目标拍在入场之前，临时兵退场")
	_check(m.battle_undo.current_pos() == h0 - 2, "⑨ 游标=目标拍")
	_check(m.battle_undo.history_size() == h0 + 1, "⑨ 首退实物化当前状态帧（时间线 +1）")
	_check(m.battle_undo.can_redo(), "⑨ 目标拍之后仍可前进")
	# 悔棋态（四期，天地劫式）：进入 → 无背景悔棋条显示 → 点单位查看该拍状态（不进入选中）→
	# ◀ ▶ 步进战场跟随（模式保持、行动冻结）→ 走回顶帧 → 取消回到进入帧
	m._on_undo_pressed()
	_check(m.undo_panel.is_open(), "⑨ 悔棋入口进入悔棋态（悔棋条显示）")
	_check(m._undo_mode, "⑨ _undo_mode 标志置位")
	await process_frame
	_check(m.undo_panel.pos_label.text != "" and m.undo_panel.frame_label.text != "",
		"⑨ 悔棋条显示位置与当前帧标签")
	_check(m.undo_panel.prev_button.disabled == (not m.battle_undo.can_undo()),
		"⑨ 悔棋条 ◀ 使能=can_undo")
	_check(m.hud.top_bar.undo_button.disabled, "⑨ 悔棋态顶栏悔棋钮禁用（防重入）")
	_check(m.hud.end_turn_button.disabled, "⑨ 悔棋态结束回合禁用")
	# 悔棋态点选查看：点单位 = 信息抽屉视角（白框跟随），不进入选中/指令流
	var view_u := _find("重骑甲")
	m._undo_view_click(m.get_canvas_transform() * view_u.position)
	_check(m._undo_mode and m.state == Main.State.IDLE and m.selected == null,
		"⑨ 悔棋态点单位：只看状态不行动（无选中）")
	var free_cell := _find_free_cell(m, Vector2i(0, 0))
	m._undo_view_click(m.get_canvas_transform() * m.board.grid_to_world(free_cell))
	_check(m._undo_mode, "⑨ 悔棋态点空地：保持悔棋态（仅收起查看）")
	var pos_mid: int = m.battle_undo.current_pos()
	m._undo_mode_step(-1)
	_check(m.undo_panel.is_open() and m._undo_mode, "⑨ ◀ 步进：悔棋态保持（战场实时跟随）")
	_check(m.battle_undo.current_pos() == pos_mid - 1, "⑨ ◀ 步进：游标 -1")
	_check(m.hud.end_turn_button.disabled, "⑨ 步进后行动仍冻结（apply 出口不顶掉冻结）")
	m._undo_mode_step(1)
	_check(m.battle_undo.current_pos() == pos_mid, "⑨ ▶ 步进：游标 +1")
	while m.battle_undo.can_redo():
		m._undo_mode_step(1)
	_check(not m.battle_undo.can_redo(), "⑨ 走到顶帧（当前状态）后不可再前进")
	_check(m.undo_panel.next_button.disabled, "⑨ 顶帧：▶ 置灰")
	m.undo_panel.cancel_button.pressed.emit()
	await process_frame
	_check(not m._undo_mode and not m.undo_panel.is_open(), "⑨ 取消：退出悔棋态")
	_check(m.battle_undo.current_pos() == pos_mid, "⑨ 取消：回到进入悔棋态时的帧")
	_check(not m.hud.end_turn_button.disabled, "⑨ 退出悔棋态：结束回合解冻")
	# 确认落定：模式内步进后确认 = 战场停留在所到帧（其后的历史保留可再走回）
	m._on_undo_pressed()
	m._undo_mode_step(-1)
	m.undo_panel.confirm_button.pressed.emit()
	await process_frame
	_check(not m._undo_mode, "⑨ 确认：退出悔棋态")
	_check(m.battle_undo.current_pos() == pos_mid - 1, "⑨ 确认：战场停留在所到帧")
	_check(m.battle_undo.can_redo(), "⑨ 确认不毁历史：其后帧可再走回")
	# 分支截断：历史态发起新行动 → 覆盖未来（resize 到游标+1，游标回实时态）
	var pos_branch: int = m.battle_undo.current_pos()
	var size_branch: int = m.battle_undo.history_size()
	m._undo_capture("步E")  # 游标 != -1 → 分支
	_check(m.battle_undo.current_pos() == -1, "⑨ 分支拍帧：游标回实时态")
	_check(m.battle_undo.history_size() == pos_branch + 1, "⑨ 分支拍帧：未来被截断（resize 到游标+1）")
	_check(m.battle_undo.history_size() < size_branch, "⑨ 被覆盖的后续帧已丢弃")
	_check(not m.battle_undo.can_redo(), "⑨ 分支后不可前进（未来已重写）")
	# ---- 场景⑩：灰按钮回归（2026-11-27 用户实报）----
	# 退到最旧帧：按钮灰（无处可退）→ 发起行动（拍帧）→ 按钮立即使能。
	# 旧弹出式栈在"弹空"后任何操作都无法恢复使能；游标模型下顶帧常驻，拍帧即恢复
	while m.battle_undo.can_undo():
		m._undo_one_step()
		await process_frame
	_check(not m.battle_undo.can_undo(), "⑩ 连续退到最旧帧")
	_check(m.hud.top_bar.undo_button.disabled, "⑩ 最旧帧：悔棋按钮禁用")
	m._undo_capture("⑩新步")  # 最旧帧拍帧 = 分支：游标回实时态（顶帧即可退）
	_check(m.battle_undo.current_pos() == -1, "⑩ 拍帧后游标回实时态")
	_check(not m.hud.top_bar.undo_button.disabled, "⑩ 拍帧后按钮立即使能（灰按钮修复）")
	# 真实行动路径再验一次：移动提交点拍帧后按钮保持使能
	var live_u: Unit = null
	var live_home := Vector2i(-1, -1)
	var live_dest := Vector2i(-1, -1)
	for x: Unit in m.units:
		if x.team == "player" and not x.moved and x.move > 0:
			live_u = x
			break
	if live_u != null:
		live_home = m.board.world_to_grid(live_u.position)
		var r10: Dictionary = m.board.get_reachable(live_home, live_u.eff_move(), live_u.size,
			Rules.path_blocked(live_u, m.units), Rules.land_blocked(live_u, m.units))
		for c: Vector2i in r10:
			if c != live_home:
				live_dest = c
				break
	if live_u != null and live_dest != Vector2i(-1, -1):
		m.selected = live_u
		await m._start_move(live_u, live_dest)
		await _wait_idle()
		_check(m.battle_undo.history_size() >= 2, "⑩ 真实行动：行动前帧已入列")
		_check(not m.hud.top_bar.undo_button.disabled, "⑩ 真实行动后按钮仍使能")
		# 用户实报回归（11-28）：悔棋态打开后直接取消，再做一次攻击——
		# 攻击收尾曾在 busy=true 时刷新按钮导致禁用残留，此处锁收尾后必须恢复使能
		var seq_name: String = live_u.unit_name
		var seq_cell: Vector2i = m.board.world_to_grid(live_u.position)
		m._on_undo_pressed()
		_check(m._undo_mode, "⑩ 实报序列：进入悔棋态")
		m.undo_panel.cancel_button.pressed.emit()
		await process_frame
		_check(not m._undo_mode, "⑩ 实报序列：取消退出悔棋态")
		var seq_attacker: Unit = null
		for x: Unit in m.units:
			if is_instance_valid(x) and x.team == "player" and x.unit_name == seq_name \
					and m.board.world_to_grid(x.position) == seq_cell:
				seq_attacker = x
				break
		var seq_target: Unit = null
		for e: Unit in m.units:
			if is_instance_valid(e) and e.team == "enemy" and e.hp > 0:
				seq_target = e
				break
		_check(seq_attacker != null, "⑩ 实报序列：取消后攻击单位已重建")
		_check(seq_target != null, "⑩ 实报序列：存在可攻击敌兵")
		if seq_attacker != null and seq_target != null:
			seq_target.atk = 0  # 支线最小化：不反击/不击杀，只验证按钮状态
			await m._do_attack(seq_attacker, seq_target)
			await _wait_idle()
			_check(not m.hud.top_bar.undo_button.disabled,
				"⑩ 实报序列：取消悔棋后攻击收尾，悔棋按钮恢复使能")
	else:
		_check(true, "⑩ 无可用单位跳过真实行动子项")
	# 收尾：再退到最旧帧，按钮同禁（与 ⑥ 口径一致）
	while m.battle_undo.can_undo():
		m._undo_one_step()
		await process_frame
	_check(not m.battle_undo.can_undo(), "⑩ 收尾：最旧帧不可再悔")
	_check(m.hud.top_bar.undo_button.disabled, "⑩ 收尾：悔棋按钮禁用")
	# ---- 场景⑪：新回合灰钮回归（2026-11-29 用户实报）----
	# 实报时序：敌方回合最后一个行动打出击杀 → 0.9s 死亡动画未播完就走到回合收尾 → capture 守卫
	# （dying_count>0）静默跳过拍帧且不刷新按钮 → 新回合悔棋钮滞留"演出中禁用"旧态，须先点单位
	# （_set_state 刷新）才恢复。修复 = 收尾 _await_dying_cleared 等尸体出列再拍基准帧 +
	# _defer_free_unit 出列即刷新按钮。
	# 无头墙钟下敌方回合时长 > 0.9s（补间按真实时间播），端到跑 _run_enemy_turn 时尸体定时器
	# 必然已到期——"定时器在飞"窗口用可控序列钉（⑪a/⑪b-2），端到端（⑪b-3）钉收尾接线全链。
	m._undo_capture("⑪回实时")  # 历史态拍帧 = 分支：游标回实时态（can_undo 成立的前提）
	_check(m.battle_undo.current_pos() == -1, "⑪ 前置：游标回实时态")
	var corpse: Unit = null
	for x: Unit in m.units:
		if is_instance_valid(x) and x.team == "enemy" and x.hp > 0 and x.has_animation():
			corpse = x
			break
	_check(corpse != null, "⑪ 存在可演出阵亡的敌方单位")
	if corpse != null and corpse.has_animation():
		# ⑪a：出列即刷新（Fix A 确定性钉）——演出中交互刷新过一次（守卫置灰），此后零交互
		# 等到尸体出列：旧实现无任何刷新点，按钮永灰到下一次交互；修复后 _defer_free_unit 自刷新
		corpse.hp = 0
		m._remove_dead([corpse])  # 进入 dying 演出：_dying_count=1，0.9s 定时器出列
		_check(m.dying_count() > 0, "⑪a 尸体演出中（dying_count>0）")
		m._refresh_undo_button()  # 模拟演出期间的一次交互刷新（同点选/回合切换出口）
		_check(m.hud.top_bar.undo_button.disabled, "⑪a 演出中按钮灰（守卫口径）")
		while m.dying_count() > 0:  # 纯等待出列：期间刻意零交互（不点单位、不换状态）
			await process_frame
		_check(not m.hud.top_bar.undo_button.disabled,
			"⑪a 尸体出列即恢复可点（_defer_free_unit 刷新，无需先点单位）")
		# ⑪b-2：收尾等待机制（Fix B 组件钉）——真实 0.9s 出列定时器启动即 await：
		# _await_dying_cleared 须 spinning 到计数清零才返回（等价实报"收尾时点尸体未出列"窗口）
		m._dying_count += 1  # 模拟收尾时点仍有尸体演出在飞（计数口径与 _remove_dead 一致）
		_check(m.dying_count() > 0, "⑪b-2 前置：出列定时器在飞")
		m._defer_free_unit(null)  # 纯计数在飞：定时器到点后仅做计数 -1（不挂尸体，等价窗口复现）
		await m._await_dying_cleared()
		_check(m.dying_count() == 0, "⑪b-2 收尾等待：在飞定时器被等到清零")
		# ⑪b-3：回合边界端到端——收尾后基准帧入列 + 按钮使能（接线全链；含 _run_enemy_turn 内
		# 的 await _await_dying_cleared → capture → 显式刷新三个修复点的真实调用序）
		var hist_before_11: int = m.battle_undo.history_size()
		await m._run_enemy_turn()
		await _wait_idle()
		_check(m.dying_count() == 0, "⑪b-3 敌方回合收尾后无残留尸体")
		_check(not m.hud.top_bar.undo_button.disabled, "⑪b-3 新回合悔棋按钮可点")
		_check(m.battle_undo.history_size() > hist_before_11,
			"⑪b-3 新回合基准帧已入列（边界拍帧未被守卫跳过）")
		_check(str(m.battle_undo.history()[m.battle_undo.history_size() - 1].get("label", "")).begins_with("第"),
			"⑪b-3 顶帧=新回合基准（第N回合开始）")
	else:
		_check(true, "⑪ 无动画单位，演出场景跳过（静态分支零延迟出列，无此窗口）")
	# ---- 场景⑫：悔棋 × 辎重运行态（2026-11-29 用户实报：单位死亡进复阵界面，悔棋复活后
	# 复阵界面还在、悬赏/消费也不回滚）——supply 段随快照序列化/还原（三同原则），复阵队列/
	# 辎重值与单位同一帧回滚；▶ 前进则死亡态复现（双向导航口径一致）----
	for i: int in 120:  # 等同 _await_dying_cleared：apply 守卫要求无阵亡演出在飞
		if m.dying_count() == 0:
			break
		await process_frame
	_check(m.supply == null, "⑫ Battle0001 无 supply 段（基线，手动装配辎重）")
	var sup := SupplySystem.new()
	sup.setup({"start": 20, "respawn": {"enabled": true, "cooldown": 2, "cost": 5}})
	m.supply = sup
	m.add_child(sup)
	m._undo_capture("⑫辎重装配")  # 实时态拍帧：辎重运行态自此入快照（含 supply 段）
	var cell_d := _find_free_cell(m, Vector2i(2, 2))
	var ding := _mk("player", "丁", cell_d)
	ding.character_id = "chr_ding"
	m.add_child(ding)
	m.units.append(ding)
	m._undo_capture("⑫丁入场")
	ding.hp = 0
	m._remove_dead([ding])  # 死亡唯一汇聚点：进复阵队列（合成单位无动画层，立即出列）
	_check(sup.respawn_queue.has("chr_ding"), "⑫ 阵亡进复阵队列（复阵界面数据源）")
	sup.add_supply(7)  # 悬赏入账模拟
	sup.try_spend(5)  # 消费模拟（20+7-5=22）
	_check(sup.value == 22, "⑫ 悬赏/消费记账（value=22）")
	_check(m.battle_undo.restore_previous(), "⑫ 悔棋一步应用入场帧")
	await process_frame
	_check(_find("丁") != null and _find("丁").hp > 0, "⑫ 悔棋：阵亡单位复活")
	_check(not sup.respawn_queue.has("chr_ding"),
		"⑫ 悔棋：复阵队列随快照回滚（复阵界面不再挂已复活单位）")
	_check(sup.value == 20, "⑫ 悔棋：悬赏/消费随快照回滚（value=20）")
	while m.battle_undo.can_redo():  # ▶ 走回"当前状态"帧：死亡态复现
		m.battle_undo.step_forward()
	await process_frame
	_check(_find("丁") == null and sup.respawn_queue.has("chr_ding") and sup.value == 22,
		"⑫ ▶ 前进：死亡态/复阵队列/辎重值一并复现")
	print("")
	print("checks=%d failures=%d" % [checks, failures])
	quit(1 if failures > 0 else 0)
