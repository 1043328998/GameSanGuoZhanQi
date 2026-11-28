extends SceneTree
## 关卡事件系统测试（2026-11-28 一期，方案 = docs/关卡事件系统方案.md）：
## 锁逻辑不变量（headless 不见演出）：
##   场景① 静态层：norm_events 缺省/清洗、match_trigger 五种触发器、validate_events 错误集、
##          norm_dialog_lines（side/show_portrait 归一）
##   场景② 运行时集成（Battle0001 真实开局）：move/face/fx/retreat 动作执行 + busy 自管；
##          once 落账；unit_died 入队→drain 播出；dialog auto 模式不挂起
##   场景③ 存档/悔棋（拍板 ⑤）：events_fired 进序列化出口；apply 旧快照后 fired 回滚、事件可重触发
##   场景④ 二期：summon（合法出生/占用跳过/出生烟团）/ replace（落点朝向继承/hp_ratio/
##          action_marks/数组保序/inherit []）/ unit_reached_cell（不入格拒绝/落格入队播出）
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_event_runner.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var m
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _run() -> void:
	_test_static_layer()
	await _test_runtime_actions()
	await _test_save_undo_semantics()
	await _test_summon_replace_reach()
	await _test_camera_action()
	print("关卡事件测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)


# ============================================================================
# 场景① 静态层
# ============================================================================

func _test_static_layer() -> void:
	# norm_events：缺省补全 / 非字典跳过 / once 缺省 true / 未知字段保留
	var events: Array = EventRunner.norm_events([
		{"trigger": {"type": "level_start"}, "actions": [{"type": "face", "ref": "a", "dir": "left"}]},
		"bad-item",
		{"id": "evt_x", "once": false, "trigger": {"type": "turn_start", "team": "enemy", "turn": 3},
			"actions": [], "future_field": 1},
	])
	_check(events.size() == 2, "① 非字典项跳过，剩 2 条")
	_check(str(events[0]["id"]) == "evt_001", "① 缺省 id 自动编号 evt_001")
	_check(bool(events[0]["once"]) == true, "① once 缺省 true")
	_check(str(events[1]["id"]) == "evt_x" and bool(events[1]["once"]) == false, "① 显式 id/once 保留")
	_check(int(events[1]["future_field"]) == 1, "① 未知字段保留（前向兼容）")
	_check(EventRunner.norm_events("not-array").is_empty(), "① 非数组输入 = 空")

	# match_trigger：五种触发器
	var ev_turn := {"trigger": {"type": "turn_start", "team": "enemy", "turn": 2}}
	_check(EventRunner.match_trigger(ev_turn, "turn_start", {"team": "enemy", "turn": 2}), "① turn_start 匹配同队同回合")
	_check(not EventRunner.match_trigger(ev_turn, "turn_start", {"team": "player", "turn": 2}), "① turn_start 队伍不符拒绝")
	_check(not EventRunner.match_trigger(ev_turn, "turn_start", {"team": "enemy", "turn": 3}), "① turn_start 回合不符拒绝")
	_check(not EventRunner.match_trigger(ev_turn, "turn_end", {"team": "enemy", "turn": 2}), "① 触发器类型不符拒绝")
	var ev_turn_any := {"trigger": {"type": "turn_end"}}
	_check(EventRunner.match_trigger(ev_turn_any, "turn_end", {"team": "player", "turn": 9}), "① turn 缺省 = 每次")
	_check(EventRunner.match_trigger({"trigger": {"type": "level_start"}}, "level_start", {}), "① level_start 恒匹配")
	_check(EventRunner.match_trigger({"trigger": {"type": "unit_died", "ref": "boss"}},
		"unit_died", {"ref": "boss"}), "① unit_died ref 匹配")
	_check(not EventRunner.match_trigger({"trigger": {"type": "unit_died", "ref": "boss"}},
		"unit_died", {"ref": "other"}), "① unit_died ref 不符拒绝")

	# match_trigger：unit_reached_cell（footprint 任一格命中 / team 过滤 / ref 过滤）
	var fake: Unit = Unit.new()
	fake.cell_size = 64
	fake.position = Vector2(3 * 64 + 32, 4 * 64 + 32)  # 锚点格 (3,4)
	var ev_reach := {"trigger": {"type": "unit_reached_cell", "cells": [[3, 4], [9, 9]]}}
	_check(EventRunner.match_trigger(ev_reach, "unit_reached_cell", {"unit": fake}), "① reached_cell 命中")
	_check(not EventRunner.match_trigger(ev_reach, "unit_reached_cell", {"unit": null}), "① reached_cell 无单位拒绝")
	var ev_reach_team := {"trigger": {"type": "unit_reached_cell", "cells": [[3, 4]], "team": "enemy"}}
	fake.team = "player"
	_check(not EventRunner.match_trigger(ev_reach_team, "unit_reached_cell", {"unit": fake}), "① reached_cell team 过滤")
	fake.queue_free()

	# validate_events：结构错误集
	var errs: Array[String] = EventRunner.validate_events([
		{"id": "a", "trigger": {"type": "nope"}, "actions": [{"type": "move", "ref": "u1", "to": [1, 1]}]},
		{"id": "b", "trigger": {"type": "turn_start"}, "actions": [{"type": "move", "ref": "u1"}]},
		{"id": "c", "trigger": {"type": "unit_died"}, "actions": [{"type": "face", "ref": "u1"}]},
		{"id": "d", "trigger": {"type": "level_start"}, "actions": [{"type": "dialog", "dialog": "missing_dlg"}]},
		{"id": "e", "trigger": {"type": "level_start"}, "actions": [{"type": "retreat", "ref": "ghost"}]},
		{"id": "f", "trigger": {"type": "level_start"}, "actions": []},
	], ["u1"], ["dlg_ok"])
	_check(errs.size() == 7, "① 校验命中 7 处错误（实际 %d）" % errs.size())
	var joined := "; ".join(errs)
	_check(joined.contains("未知触发器"), "① 错误含未知触发器")
	_check(joined.contains("move 需要 to"), "① 错误含 move 缺 to")
	_check(joined.contains("face 需要 dir 或 toward"), "① 错误含 face 缺方向")
	_check(joined.contains("unit_died 必须指定 ref"), "① 错误含 unit_died 缺 ref")
	_check(joined.contains("对话表无此 id"), "① 错误含对话 id 未知")
	_check(joined.contains("未在关卡单位中定义"), "① 错误含 ref 未知（撤退）")
	_check(EventRunner.validate_events([
		{"id": "ok", "trigger": {"type": "turn_start", "team": "player", "turn": 1},
			"actions": [{"type": "dialog", "dialog": "dlg_ok"}, {"type": "retreat", "ref": "u1"}]},
	], ["u1"], ["dlg_ok"]).is_empty(), "① 合法配置零错误")

	# validate_events（二期）：summon / replace 结构校验 + fx 引用图谱
	var errs2: Array[String] = EventRunner.validate_events([
		{"id": "s1", "trigger": {"type": "level_start"}, "actions": [{"type": "summon"}]},
		{"id": "s2", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"class": "x"}]}]},
		{"id": "s3", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"x": 1, "y": 2}]}]},
		{"id": "s4", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [
				{"x": 1, "y": 2, "class": "a", "ref": "dup"},
				{"x": 3, "y": 4, "class": "b", "ref": "dup"}]}]},
		{"id": "s5", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"x": 1, "y": 2, "class": "a", "ref": "sumx"}],
				"fx": "no_such_fx"}]},
		{"id": "s6", "trigger": {"type": "level_start"},
			"actions": [{"type": "summon", "units": [{"x": 1, "y": 2, "class": "a", "ref": "u1"}]}]},
		{"id": "r1", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "with": {"class": "a"}}]},
		{"id": "r2", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "ghost", "with": {"class": "a"}}]},
		{"id": "r3", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "u1"}]},
		{"id": "r4", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "u1", "with": {"level": 3}}]},
		{"id": "r5", "trigger": {"type": "level_start"},
			"actions": [{"type": "replace", "ref": "u1", "with": {"class": "a"},
				"inherit": ["hp_ratio", "nope"]}]},
	], ["u1"], [], ["smoke_ok"])
	_check(errs2.size() == 11, "① summon/replace 校验命中 11 处（实际 %d）" % errs2.size())
	var joined2 := "; ".join(errs2)
	_check(joined2.contains("summon 需要非空 units"), "① 校验含 summon 空列表")
	_check(joined2.contains("缺合法 x/y"), "① 校验含 summon 条目缺坐标")
	_check(joined2.contains("需要 character 或 class"), "① 校验含 summon/replace 条目缺单位来源")
	_check(joined2.contains("与同动作内 ref 'dup' 重名"), "① 校验含 summon 动作内重名")
	_check(joined2.contains("特效表无此 id 'no_such_fx'"), "① 校验含 summon fx 未知")
	_check(joined2.contains("与关卡单位重名"), "① 校验含 summon ref 撞关卡单位")
	_check(joined2.contains("replace 需要 ref"), "① 校验含 replace 缺 ref")
	_check(joined2.contains("替换 ref 'ghost' 未在关卡单位中定义"), "① 校验含 replace ref 未知")
	_check(joined2.contains("replace 需要非空 with"), "① 校验含 replace 缺 with")
	_check(joined2.contains("inherit 未知键 'nope'"), "① 校验含 inherit 未知键")
	_check(EventRunner.validate_events([
		{"id": "ok2", "trigger": {"type": "unit_reached_cell", "cells": [[1, 2]]},
			"actions": [
				{"type": "summon", "units": [{"x": 1, "y": 2, "class": "a", "ref": "newbie"}]},
				{"type": "replace", "ref": "u1", "with": {"class": "b"}},
			]},
	], ["u1"], [], ["death_smoke"]).is_empty(), "① summon/replace 合法配置零错误")

	# norm_dialog_lines：side 清洗 / show_portrait 缺省
	var lines: Array = EventRunner.norm_dialog_lines([
		{"side": "left", "speaker": "甲", "text": "x"},
		{"side": "middle", "speaker": "乙", "text": "y"},
		{"speaker": "旁白", "text": "z"},
	])
	_check(str(lines[0]["side"]) == "left" and bool(lines[0]["show_portrait"]) == true, "① 行 side 合法保留")
	_check(str(lines[1]["side"]) == "", "① 行 side 非法清空")
	_check(str(lines[2]["side"]) == "", "① 无 side = 旁白行")


# ============================================================================
# 场景② 运行时集成（真实 Main + Battle0001）
# ============================================================================

func _by_ref(ref: String) -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.ref_id == ref:
			return u
	return null


## 指定格上的存活烟团特效计数（死亡单位自带烟团会混入统计，
## 场景②③还有跨段迟到的 queue_free——按格子定位事件 fx 才是精确断言）
func _count_fx_at(cell: Vector2i) -> int:
	var n := 0
	var pos: Vector2 = m.board.grid_to_world(cell)
	for c: Node in m.get_children():
		if c is DeathFx and (c as DeathFx).global_position == pos:
			n += 1
	return n


func _free_reach(u: Unit) -> Vector2i:
	var from: Vector2i = m.board.world_to_grid(u.position)
	var reach: Dictionary = m.board.get_reachable(from, u.eff_move(), u.size,
		Rules.path_blocked(u, m.units), Rules.land_blocked(u, m.units))
	for c: Vector2i in reach:
		if c != from:
			return c
	return from


func _test_runtime_actions() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	_check(m.event_runner != null and m.dialog_box != null, "② runner/对话框已随局创建")
	# 锚定两个 ActorID：敌方演员（移动/转向/死亡）与我方演员（撤退）
	var actor_b: Unit = null
	var actor_c: Unit = null
	for u: Unit in m.units:
		if u.team == "enemy" and actor_b == null:
			actor_b = u
		elif u.team == "player" and actor_c == null:
			actor_c = u
	_check(actor_b != null and actor_c != null, "② 演员单位就位")
	if actor_b == null or actor_c == null:
		return
	actor_b.ref_id = "actor_b"
	actor_c.ref_id = "actor_c"
	var actor_b_home: Vector2i = m.board.world_to_grid(actor_b.position)
	var dest := _free_reach(actor_b)
	_check(dest != actor_b_home, "② 移动目标格可达 %s" % dest)
	var kids_before: int = _count_fx_at(dest)

	# 注入事件集（move+face / fx / retreat / dialog auto）
	m.event_runner.setup_events([
		{"id": "evt_move", "trigger": {"type": "turn_start", "team": "player", "turn": 1},
			"actions": [{"type": "move", "ref": "actor_b", "to": [dest.x, dest.y]},
						{"type": "face", "ref": "actor_b", "dir": "left"}]},
		{"id": "evt_fx", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [dest.x, dest.y]}]},
		{"id": "evt_retreat", "trigger": {"type": "unit_died", "ref": "actor_b"},
			"actions": [{"type": "retreat", "ref": "actor_c"}]},
		{"id": "evt_dialog", "trigger": {"type": "level_start"},
			"actions": [{"type": "dialog", "auto": 0.02, "lines": [
				{"side": "left", "speaker": "测试甲", "text": "第一句"},
				{"speaker": "", "text": "旁白"},
				{"side": "right", "speaker": "测试乙", "show_portrait": false, "text": "第三句"}]}]},
	])
	m.event_runner.restore_fired([])

	# dialog（auto 放映）：notify 只入队 → drain 播完 → 不挂起、busy 还原
	m.event_runner.notify_level_start()
	_check(not m.event_runner.is_idle(), "② dialog 事件已入队")
	_check(not m.dialog_box.visible, "② 未 drain 对话框不弹出")
	await m.event_runner.drain()
	_check(m.event_runner.is_idle(), "② dialog drain 完毕")
	_check(not m.dialog_box.visible, "② dialog 播完自动隐藏")
	_check(not m.busy, "② drain 后 busy 还原 false")
	_check(m.event_runner.fired_list().has("evt_dialog"), "② once 落账 evt_dialog")
	# once：再次 notify 不入队
	m.event_runner.notify_level_start()
	_check(m.event_runner.is_idle(), "② once 事件不重复入队")

	# move + face（turn_start player turn 1，当前 turn_no=1）
	m.event_runner.notify_turn("player", "start")
	await m.event_runner.drain()
	_check(m.board.world_to_grid(actor_b.position) == dest, "② 事件移动到位 %s" % dest)
	_check(actor_b.facing == Unit.Facing.LEFT, "② face dir=left 生效")

	# fx（turn_end player）：death_smoke 场景实例挂到 main
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	_check(_count_fx_at(dest) == kids_before + 1, "② fx 场景实例已生成")
	_check(m.event_runner.fired_list().has("evt_fx"), "② once 落账 evt_fx")

	# unit_died → retreat：actor_b 死亡入队，drain 播出后 actor_c 撤退出列
	var unit_count_before: int = m.units.size()
	actor_b.hp = 0  # 直接进收敛函数的测试口径（生产路径由结算置 0）
	m._remove_dead([actor_b])
	_check(not m.event_runner.is_idle(), "② unit_died 已入队（收敛点 notify）")
	await m.event_runner.drain()
	_check(m.units.size() == unit_count_before - 1, "② retreat：actor_c 已出列")
	_check(_by_ref("actor_c") == null, "② retreat：ActorID 映射随单位失效")
	_check(m.event_runner.fired_list().has("evt_retreat"), "② once 落账 evt_retreat")
	_check(not m.busy, "② 全链 drain 后 busy 还原 false")


# ============================================================================
# 场景③ 存档/悔棋语义（拍板 ⑤）
# ============================================================================

func _test_save_undo_semantics() -> void:
	# 换用新鲜演员 actor_d（actor_b 在场景②已阵亡演出中，dying 守卫会跳过重杀）：
	# unit_died → fx（可重复观测：main 子节点 +1）
	var actor_d: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "enemy" and u.hp > 0 and not u.dying:
			actor_d = u
			break
	_check(actor_d != null, "③ 新鲜敌方演员就位")
	if actor_d == null:
		return
	actor_d.ref_id = "actor_d"
	m.event_runner.setup_events([
		{"id": "evt_re", "trigger": {"type": "unit_died", "ref": "actor_d"},
			"actions": [{"type": "fx", "fx": "death_smoke", "cell": [0, 0]}]},
	])
	m.event_runner.restore_fired([])
	# 拍事件前快照（口径 = 悔棋/存档同一序列化出口）
	var pre: Dictionary = SaveSystem.serialize_battle_state(m).duplicate(true)
	_check((pre.get("events_fired", []) as Array).is_empty(), "③ 事件前快照 fired 为空")

	# 触发并播出 → fired 落账 + 进序列化
	var kids: int = _count_fx_at(Vector2i(0, 0))
	actor_d.hp = 0  # 直接进收敛函数的测试口径（生产路径由结算置 0）
	m._remove_dead([actor_d])
	await m.event_runner.drain()
	_check(m.event_runner.fired_list().has("evt_re"), "③ 触发后 fired 含 evt_re")
	var post: Dictionary = SaveSystem.serialize_battle_state(m)
	_check((post.get("events_fired", []) as Array).has("evt_re"), "③ events_fired 进序列化出口")
	_check(_count_fx_at(Vector2i(0, 0)) == kids + 1, "③ evt_re 的 fx 已播出（目标格 +1 烟团）")

	# 悔棋 apply 事件前快照 → fired 回滚 → 事件可重新触发（拍板 ⑤ 核心断言）
	m.battle_undo.apply(pre)
	await process_frame
	_check(not m.event_runner.fired_list().has("evt_re"), "③ 应用旧快照后 fired 回滚（evt_re 消失）")
	var actor_d2 := _by_ref("actor_d")
	_check(actor_d2 != null, "③ 快照重建：actor_d 复活且 ActorID 随档保留")
	if actor_d2 == null:
		return
	var kids2: int = _count_fx_at(Vector2i(0, 0))
	actor_d2.hp = 0
	m._remove_dead([actor_d2])
	_check(not m.event_runner.is_idle(), "③ 回滚后事件重新入队")
	await m.event_runner.drain()
	_check(_count_fx_at(Vector2i(0, 0)) == kids2 + 1, "③ 重触发后 fx 再次播出（目标格 +1 烟团）")
	_check(m.event_runner.fired_list().has("evt_re"), "③ 重触发 once 再落账")

	# restore_fired 直读档口径
	m.event_runner.restore_fired(["evt_a", "evt_b"])
	_check(m.event_runner.fired_list().size() == 2, "③ restore_fired 读档还原")
	m.event_runner.restore_fired([])
	_check(m.event_runner.fired_list().is_empty(), "③ restore_fired 清空")


# ============================================================================
# 场景④ 二期：summon / replace / unit_reached_cell（2026-11-28）
# ============================================================================

func _find_free_cell() -> Vector2i:
	for y in range(m.board.grid_height):
		for x in range(m.board.grid_width):
			var c := Vector2i(x, y)
			if Rules.birth_valid(c, 1, m.board, m.units):
				return c
	return Vector2i(-1, -1)


func _test_summon_replace_reach() -> void:
	var cell := _find_free_cell()
	_check(cell.x >= 0, "④ 召唤目标空格存在 %s" % cell)
	var actor: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "enemy" and u.hp > 0 and not u.dying:
			actor = u
			break
	_check(actor != null, "④ 敌方演员就位")
	if cell.x < 0 or actor == null:
		return
	actor.ref_id = "actor_s"
	var occupied: Vector2i = actor.anchor_cell()
	var kids: int = _count_fx_at(cell)
	var n_units: int = m.units.size()

	# unit_reached_cell：不在格不入队；落格（位移口径）后入队 → drain 播出
	m.event_runner.setup_events([
		{"id": "evt_reach", "trigger": {"type": "unit_reached_cell", "cells": [[cell.x, cell.y]]},
			"actions": [{"type": "face", "ref": "actor_s", "dir": "up"}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_unit_settled(actor)
	_check(m.event_runner.is_idle(), "④ 未入格不触发")
	actor.position = m.board.grid_to_world(cell)
	m.event_runner.notify_unit_settled(actor)
	_check(not m.event_runner.is_idle(), "④ 到格入队")
	await m.event_runner.drain()
	_check(actor.facing == Unit.Facing.UP, "④ reached_cell 触发 face 动作")
	_check(m.event_runner.fired_list().has("evt_reach"), "④ once 落账 evt_reach")
	actor.position = m.board.grid_to_world(occupied)  # 挪回，腾出召唤格

	# summon：合法条目出生（ActorID 命名 + 出生烟团），占用落点条目跳过不中断队列
	# （setup_events 整表替换，分阶段注入——同触发器的多个事件一次 notify 会全部入队）
	m.event_runner.setup_events([
		{"id": "evt_sum", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "summon", "units": [
				{"class": "sword_warden", "team": "enemy", "x": cell.x, "y": cell.y, "ref": "sum_a"},
				{"class": "sword_warden", "team": "enemy", "x": occupied.x, "y": occupied.y, "ref": "sum_b"}]}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	_check(m.units.size() == n_units + 1, "④ summon 只入列合法条目（+1）")
	var sum_a := _by_ref("sum_a")
	_check(sum_a != null, "④ sum_a 出生且 ref 命名")
	_check(_by_ref("sum_b") == null, "④ sum_b 占用落点跳过")
	_check(_count_fx_at(cell) == kids + 1, "④ 出生烟团（fx 缺省 death_smoke）")

	# replace 缺省全继承：落点/朝向继承原位 + hp 比例 + action_marks + 数组原位保序
	sum_a.hp = maxi(1, sum_a.max_hp * 3 / 10)
	sum_a.moved = true
	var idx_a: int = m.units.find(sum_a)
	var ratio := float(sum_a.hp) / float(sum_a.max_hp)
	m.event_runner.setup_events([
		{"id": "evt_rep", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "replace", "ref": "sum_a",
				"with": {"class": "sword_warden", "ref": "rep_a"}}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	var rep_a := _by_ref("rep_a")
	_check(rep_a != null and _by_ref("sum_a") == null, "④ replace：新 ref 生效旧 ref 失效")
	_check(m.board.world_to_grid(rep_a.position) == cell, "④ replace：落点继承原位")
	_check(m.units.find(rep_a) == idx_a, "④ replace：units 数组原位保序")
	_check(absf(float(rep_a.hp) / float(rep_a.max_hp) - ratio) < 0.05, "④ replace：hp_ratio 比例继承")
	_check(rep_a.moved, "④ replace：action_marks 继承 moved")

	# replace inherit [] = 全新状态（同链二次替换：rep_a → rep_b）
	m.event_runner.setup_events([
		{"id": "evt_rep2", "trigger": {"type": "turn_end", "team": "player"},
			"actions": [{"type": "replace", "ref": "rep_a",
				"with": {"class": "sword_warden", "ref": "rep_b"}, "inherit": []}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_turn("player", "end")
	await m.event_runner.drain()
	var rep_b := _by_ref("rep_b")
	_check(rep_b != null and _by_ref("rep_a") == null, "④ inherit []：二次替换生效")
	_check(rep_b.hp == rep_b.max_hp and not rep_b.moved,
		"④ replace inherit [] = 全新状态")
	_check(not m.busy, "④ 全链 drain 后 busy 还原 false")


# ============================================================================
# 场景⑤ 镜头动作 camera（2026-11-28 对话演出：cell 居中 + zoom + restore 回位）
# 基线口径 = 每事件首次镜头动作前采集（_execute 开头清空），restore 只还原本事件内的镜头移动
# ============================================================================

func _test_camera_action() -> void:
	# 静态校验：camera 分支（cell 必填/zoom 非负/duration 非负，restore 免 cell）
	var verrs: Array = EventRunner.validate_events(
		[{"id": "e1", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera"}]}])
	_check(verrs.size() == 1 and str(verrs[0]).contains("cell"), "⑤ 校验：camera 缺 cell 报错")
	verrs = EventRunner.validate_events(
		[{"id": "e2", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [1, 1], "zoom": -1.0}]}])
	_check(verrs.size() == 1 and str(verrs[0]).contains("zoom"), "⑤ 校验：zoom 负数报错")
	verrs = EventRunner.validate_events(
		[{"id": "e3", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [1, 1], "duration": -0.5}]}])
	_check(verrs.size() == 1 and str(verrs[0]).contains("duration"), "⑤ 校验：duration 负数报错")
	verrs = EventRunner.validate_events(
		[{"id": "e4", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "restore": true}]}])
	_check(verrs.is_empty(), "⑤ 校验：restore 免 cell 通过")
	if m == null or not is_instance_valid(m) or m.camera == null:
		_check(false, "⑤ 复用主场景存在")
		return
	# 地图横向中段两格（远离边缘钳制区，锚定数学可精确断言）
	var c1 := Vector2i(m.board.grid_width / 2 - 2, m.board.grid_height / 2)
	var c2 := Vector2i(m.board.grid_width / 2 + 2, m.board.grid_height / 2)
	var base_pos: Vector2 = m.camera.position
	var zoom0: Vector2 = m.camera.zoom  # 动作启动时缩放（断言公式须用此刻值，drain 后已被补间改写）
	var vp: Vector2 = m.get_viewport_rect().size
	# 轮1：单事件推近 c1（zoom 1.5，wait 等补间播完）
	m.event_runner.setup_events([
		{"id": "evt_cam1", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c1.x, c1.y], "zoom": 1.5, "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(is_equal_approx(m.camera.zoom.x, 1.5), "⑤ camera zoom=1.5 生效")
	# 期望落点 = 锚定目标格 + 硬边距钳制（与执行器同一套公式，含 x 轴坍缩锁中的口径）
	var world1: Vector2 = m.board.grid_to_world(c1)
	var zt := Vector2(1.5, 1.5)
	var scr: Vector2 = (world1 - base_pos) * zoom0 + vp / 2.0
	var exp_pos: Vector2 = world1 - (scr - vp / 2.0) / zt
	var hard: Array = m._camera_edge_limits(
		Vector2(Main.CAMERA_EDGE_HARD_PX, Main.CAMERA_EDGE_HARD_PX) / zt, zt)
	exp_pos = exp_pos.clamp(hard[0], hard[1])
	_check(m.camera.position.distance_to(exp_pos) < 1.0, "⑤ camera c1 落点 = 锚定+钳制口径")
	_check(m.camera.position.distance_to(base_pos) > 1.0, "⑤ camera 机位已离开原位置")
	_check(m.event_runner.fired_list().has("evt_cam1"), "⑤ once 落账 evt_cam1")
	var pos1: Vector2 = m.camera.position
	# 轮2：同事件内 平移 c2（zoom 省略 = 保持）→ restore 回位（基线 = 本事件首个动作前 = pos1）
	m.event_runner.setup_events([
		{"id": "evt_cam2", "trigger": {"type": "level_start"},
			"actions": [{"type": "camera", "cell": [c2.x, c2.y], "duration": 0.02},
						{"type": "camera", "restore": true, "duration": 0.02}]},
	])
	m.event_runner.restore_fired([])
	m.event_runner.notify_level_start()
	await m.event_runner.drain()
	_check(m.camera.position.distance_to(pos1) < 1.0,
		"⑤ restore 回位 = 本事件首次镜头前机位（非跨事件基线）")
	_check(is_equal_approx(m.camera.zoom.x, 1.5), "⑤ restore 不动缩放（基线 zoom 沿用轮1 后值）")
	_check(not m.busy, "⑤ 镜头链 drain 后 busy 还原 false")

