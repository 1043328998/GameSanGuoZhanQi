extends SceneTree
## 一次性诊断（不入库）：两条可疑路径逐一实走——
##   D 真实移动（可达格实取）→ COMMAND 右键撤销 ×3：每轮战场复原，时间线应回到原长
##   E 打开悔棋面板 → 取消退出 ×2：面板实物化的「当前状态」帧是否在取消后残留在时间线
## 用法：godot --headless --path . -s res://tools/diag_undo_leak.gd

var m: Main


func _initialize() -> void:
	_run.call_deferred()


func _dump(tag: String) -> void:
	var labels: Array = []
	for h: Dictionary in m.battle_undo.history():
		labels.append("%s[t%s]" % [str(h.get("label", "")), str(h.get("turn", 1))])
	print("TL[%s] pos=%d size=%d : %s" % [tag, m.battle_undo.current_pos(),
		m.battle_undo.history_size(), " | ".join(labels)])


func _pick_mover() -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.team == "player" and u.hp > 0 and not u.moved:
			return u
	return null


func _wait_state(s: int, max_frames := 120) -> void:
	for i in max_frames:
		await process_frame
		if int(m.state) == s and not m.busy:
			return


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
	# ---- 场景D：真实移动（取 reachable 实格）→ 右键取消 ×3 ----
	for round in range(3):
		var d := _pick_mover()
		if d == null:
			print("D round %d: no movable unit, skip" % (round + 1))
			break
		var dcell: Vector2i = m.board.world_to_grid(d.position)
		m._handle_left_click(m.get_canvas_transform() * m.board.grid_to_world(dcell))
		await _wait_state(1)  # SELECTED
		if m.reachable.is_empty():
			print("D round %d: reachable empty, skip unit" % (round + 1))
			m._on_right_click()
			await _wait_state(0)
			continue
		var dest: Vector2i = m.reachable.keys()[0]
		m._handle_left_click(m.get_canvas_transform() * m.board.grid_to_world(dest))
		await _wait_state(3)  # COMMAND
		var moved_away: bool = m.board.world_to_grid(d.position) != dcell
		print("D round %d: state=%d moved_away=%s" % [round + 1, int(m.state), str(moved_away)])
		m._on_right_click()  # COMMAND 右键 = 撤销移动
		await _wait_state(1)  # SELECTED
		var back: bool = m.board.world_to_grid(d.position) == dcell
		print("D round %d after undo: state=%d back=%s" % [round + 1, int(m.state), str(back)])
		m._on_right_click()  # SELECTED 右键 = 取消选中回 IDLE
		await _wait_state(0)
		_dump("D第%d轮后" % (round + 1))
	# ---- 场景E：打开悔棋面板再取消 ×2，看「当前状态」帧残留 ----
	for round in range(2):
		m._enter_undo_mode()
		await process_frame
		_dump("E第%d轮面板打开" % (round + 1))
		m._exit_undo_mode(false)  # 取消退出
		await process_frame
		_dump("E第%d轮取消后" % (round + 1))
	# ---- 场景F：面板内 ◀ 退一步 → ▶ 走回顶 → 确认落定：实物化帧应回收（等价实时）----
	m._enter_undo_mode()
	await process_frame
	m._undo_mode_step(-1)  # ◀ 退一步
	await process_frame
	m._undo_mode_step(1)  # ▶ 走回「当前状态」顶帧
	await process_frame
	_dump("F走回顶后")
	m._exit_undo_mode(true)  # 确认落定
	await process_frame
	_dump("F确认后（期望回收，size=1）")
	# ---- 场景G：面板内 ◀ 退一步 → 确认落定在旧帧：「当前状态」应保留为可 ▶ 走回的未来 ----
	m._enter_undo_mode()
	await process_frame
	m._undo_mode_step(-1)
	await process_frame
	m._exit_undo_mode(true)
	await process_frame
	_dump("G落定旧帧后（期望保留当前状态，size=2）")
	print("done")
	quit(0)
