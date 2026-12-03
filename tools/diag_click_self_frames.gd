extends SceneTree
## 一次性诊断（不入库）：复现"反复点击单位使悔棋颗粒变多"——
## 点单位选中 → 再点自己（原地待命快捷入口）→ COMMAND 右键撤销回 SELECTED → 再点自己……
## 期望：时间线不应增长（原地待命未改变战场状态）；
## 实走：每轮 +1 个「移动·名」等值帧。
## 用法：godot --headless --path . -s res://tools/diag_click_self_frames.gd

var m: Main


func _initialize() -> void:
	_run.call_deferred()


func _dump(tag: String) -> void:
	var labels: Array = []
	for h: Dictionary in m.battle_undo.history():
		labels.append("%s[t%s]" % [str(h.get("label", "")), str(h.get("turn", 1))])
	print("TL[%s] pos=%d size=%d : %s" % [tag, m.battle_undo.current_pos(),
		m.battle_undo.history_size(), " | ".join(labels)])


func _player() -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0:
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
	var a := _player()
	if a == null:
		print("no player unit")
		quit(1)
	var cell: Vector2i = m.board.world_to_grid(a.position)
	for round in range(3):
		# 模拟真实点击链：点单位选中（IDLE→SELECTED）。
		# 点击坐标须用画布变换逆运算（与 _handle_left_click 内部一致），否则镜头缩放下格子对不上
		var screen_pos: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(cell)
		m._handle_left_click(screen_pos)
		await process_frame
		print("round %d after click1: state=%d" % [round + 1, int(m.state)])
		# 再点自己 = 原地待命快捷入口（SELECTED 分支 target==selected → _start_move）
		m._handle_left_click(screen_pos)
		for i in 10:
			await process_frame
		print("round %d after click2: state=%d moved_cells=%d busy=%s" % [round + 1, int(m.state), a.moved_cells, str(m.busy)])
		# COMMAND 右键 = _undo_move → 回 SELECTED（原地待命无路径可撤，状态原样回退）
		m._on_right_click()
		for i in 10:
			await process_frame
		_dump("第%d轮点自己+右键后" % (round + 1))
	# ---- 场景D：真实移动 → 右键取消 ×3（每轮 battlefield 复原，时间线不应增长）----
	var d := _player()
	if d != null:
		var dcell: Vector2i = m.board.world_to_grid(d.position)
		for round in range(3):
			var dest := dcell
			for dd in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2), Vector2i(1, 1)]:
				if not m.board.find_path(dcell, dcell + dd, d.size, Rules.path_blocked(d, m.units)).is_empty():
					dest = dcell + dd
					break
			m._handle_left_click(m.get_canvas_transform() * m.board.grid_to_world(dcell))  # 选中
			await process_frame
			m._handle_left_click(m.get_canvas_transform() * m.board.grid_to_world(dest))  # 真实移动
			for i in 10:
				await process_frame
			print("D round %d: state=%d moved=%s" % [round + 1, int(m.state), str(m.board.world_to_grid(d.position) != dcell)])
			m._on_right_click()  # COMMAND 右键 = 撤销移动
			for i in 10:
				await process_frame
			print("D round %d after undo: state=%d back=%s" % [round + 1, int(m.state), str(m.board.world_to_grid(d.position) == dcell)])
			_dump("D第%d轮移动+撤销后" % (round + 1))
	# 最后再待机收尾，看一次完整行动的颗粒
	m._handle_left_click(m.get_canvas_transform() * m.board.grid_to_world(cell))  # SELECTED → COMMAND
	for i in 10:
		await process_frame
	print("待机前: state=%d" % int(m.state))
	m._on_wait_pressed()
	for i in 20:
		await process_frame
	_dump("待机后")
	print("done")
	quit(0)
