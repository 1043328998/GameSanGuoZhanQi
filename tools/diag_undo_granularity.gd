extends SceneTree
## 一次性诊断（不入库）：悔棋粒度实走复核——真实交互出口驱动（_start_move/_do_attack/_on_wait_pressed），
## 打印时间线帧标签，核对"移动+行动"是否只产生一帧（行动段合并口径）：
##   A 移动+攻击 → 期望时间线只有「移动·名」一帧，无「攻击·名」
##   B 移动+待机 → 同上，无「待机·名」
##   C 原地攻击（不移动）→ 期望新增「攻击·名」帧（未移动的行动照常拍）
## 用法：godot --headless --path . -s res://tools/diag_undo_granularity.gd

var m: Main


func _initialize() -> void:
	_run.call_deferred()


func _dump(tag: String) -> void:
	var labels: Array = []
	for h: Dictionary in m.battle_undo.history():
		labels.append("%s[t%s]" % [str(h.get("label", "")), str(h.get("turn", 1))])
	print("TL[%s] pos=%d : %s" % [tag, m.battle_undo.current_pos(), " | ".join(labels)])


func _player(i := 0) -> Unit:
	var n := 0
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0:
			if n == i:
				return u
			n += 1
	return null


func _enemy_near(pos: Vector2i) -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "enemy" and u.hp > 0:
			return u
	return null


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	await create_timer(0.3).timeout
	_dump("开局")
	# ---- 场景A：移动 + 攻击 ----
	var a := _player(0)
	var e := _enemy_near(Vector2i.ZERO)
	if a != null and e != null:
		var from: Vector2i = m.board.world_to_grid(a.position)
		var dest := from
		for d in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(1, 1)]:
			if not m.board.find_path(from, from + d, a.size, Rules.path_blocked(a, m.units)).is_empty():
				dest = from + d
				break
		e.position = m.board.grid_to_world(dest + Vector2i(0, 1))  # 贴邻 = 近战射程内
		m._select_unit(a)
		await m._start_move(a, dest)
		print("A: state=", int(m.state), " moved_cells=", a.moved_cells)
		await m._do_attack(a, e)
		for i in 20:
			await process_frame
		print("A: 存活=", is_instance_valid(a) and a.hp > 0)
		_dump("移动+攻击后")
	# ---- 场景B：移动 + 待机 ----
	var b := _player(1)
	if b != null:
		var bfrom: Vector2i = m.board.world_to_grid(b.position)
		var bdest := bfrom
		for d2 in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
			if not m.board.find_path(bfrom, bfrom + d2, b.size, Rules.path_blocked(b, m.units)).is_empty():
				bdest = bfrom + d2
				break
		m._select_unit(b)
		await m._start_move(b, bdest)
		print("B: state=", int(m.state), " moved_cells=", b.moved_cells)
		m._on_wait_pressed()
		for i in 30:
			await process_frame
		_dump("移动+待机后")
	# ---- 场景C：原地攻击（不移动）→ 应拍「攻击·名」帧 ----
	var c := _player(2)
	var e2 := _enemy_near(Vector2i.ZERO)
	if c != null and e2 != null and is_instance_valid(e2) and e2.hp > 0:
		c.position = m.board.grid_to_world(m.board.world_to_grid(e2.position) + Vector2i(0, 1))
		m._select_unit(c)
		await m._do_attack(c, e2)
		for i in 20:
			await process_frame
		_dump("原地攻击后")
	print("done")
	quit(0)
