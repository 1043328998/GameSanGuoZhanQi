extends SceneTree
## 一次性诊断：打印镜头视口/缩放/边缘限制与撤锁回拉全过程的逐帧位置

var m

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var atk := Unit.new()
	atk.cell_size = 64
	atk.team = "player"
	atk.unit_name = "剑客"
	atk.size = 1
	atk.position = Vector2(4 * 64 + 32, 4 * 64 + 32)
	var tgt := Unit.new()
	tgt.cell_size = 64
	tgt.team = "enemy"
	tgt.unit_name = "目标"
	tgt.size = 1
	tgt.position = Vector2(0 * 64 + 32, 6 * 64 + 32)
	for u: Unit in [atk, tgt]:
		m.add_child(u)
	var roster: Array[Unit] = [atk, tgt]
	m.units = roster
	m.targeting.units = roster
	atk.hp = 30
	atk.max_hp = 30
	atk.atk = 12
	tgt.hp = 30
	tgt.max_hp = 30
	tgt.def = 0
	m.selected = atk
	m.targeting_mode = "attack"
	m.targeting_range = atk.range
	m.attackable = {}
	for f: Vector2i in tgt.footprint_cells():
		m.attackable[f] = tgt
	m._set_state(Main.State.TARGETING)
	print("vp=", m.get_viewport_rect().size, " zoom=", m.camera.zoom, " pos=", m.camera.position)
	var hard: Array = m._camera_edge_limits(Vector2(m.CAMERA_EDGE_HARD_PX, m.CAMERA_EDGE_HARD_PX) / m.camera.zoom)
	var soft: Array = m._camera_edge_limits(Vector2(m.CAMERA_EDGE_SOFT_PX, m.CAMERA_EDGE_SOFT_PX) / m.camera.zoom)
	print("hard=", hard[0], " .. ", hard[1])
	print("soft=", soft[0], " .. ", soft[1])
	# click1 锁定
	m._handle_left_click(m.get_canvas_transform() * tgt.position)
	for i: int in 40:
		await process_frame
	print("after lock: pos=", m.camera.position)
	# 点地面撤锁
	var ground := Vector2(2 * 64 + 32, 2 * 64 + 32)
	m._handle_left_click(m.get_canvas_transform() * ground)
	for i: int in 40:
		await process_frame
		if i < 8 or i % 8 == 0:
			print("frame ", i, ": pos=", m.camera.position, " focus_running=", m._focus_tween != null and m._focus_tween.is_valid() and m._focus_tween.is_running(), " edge_running=", m._edge_tween != null and m._edge_tween.is_valid() and m._edge_tween.is_running())
	print("expect=", atk.position)
	quit(0)
