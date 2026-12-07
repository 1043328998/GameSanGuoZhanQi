extends SceneTree
## 镜头缩放保护回归测试（2026-11-15）：缩放下限必须随地图尺寸/窗口视口动态兜底。
## 修复前缺口（本测试在旧代码上 FAIL，用作问题实证）：
##  ① 缩放下限是全局常量 ZOOM_MIN(0.12)：缩得太小时视口世界尺寸远超地图，四周大片虚空；
##  ② M 键俯瞰固定 0.35：整图贴合窗口只需 ~0.85，缩略图外一圈虚空；
##  ③ 低缩放下软边距区间在短轴上坍缩成一点，旧的全轴弹回会把镜头硬掰回中线。
## 修复口径（main._zoom_floor / _process）：
##  俯瞰下限 = min 口径"整图贴合窗口"（全图可见，允许信箱留边）；
##  常规态下限 = max 口径"视野恰好不超过地图 + 两侧硬边距"（压锁轴边界，1px 余量防浮点贴边）；
##  滚轮(_zoom)、M 键(_toggle_overview)、窗口变化(_on_viewport_size_changed)、每帧(_process) 统一执行；
##  弹回逐轴：软区间坍缩的轴不弹。
## 不变量（贯穿所有场景）：镜头 zoom 永不低于"当前模式"的动态下限。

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


## 缩放 z 下视口四侧露出的虚空宽度（世界像素，负值取 0）
func _void_ring(z: float) -> Vector2:
	var vp: Vector2 = m.get_viewport_rect().size
	var view: Vector2 = vp / z
	var map_px: Vector2 = Vector2(m.board.grid_width, m.board.grid_height) * float(m.board.cell_size)
	return (view - map_px) / 2.0


## 与 main._zoom_floor 同口径的动态缩放下限（独立复算，防实现漂移）
func _floor(overview: bool) -> float:
	var vp: Vector2 = m.get_viewport_rect().size
	var map_px: Vector2 = Vector2(m.board.grid_width, m.board.grid_height) * float(m.board.cell_size)
	if overview:
		return clampf(minf(vp.x / map_px.x, vp.y / map_px.y), 0.12, 2.5)
	return clampf(maxf((vp.x - 2.0 * m.CAMERA_EDGE_HARD_PX - 1.0) / map_px.x,
		(vp.y - 2.0 * m.CAMERA_EDGE_HARD_PX - 1.0) / map_px.y), 0.12, 2.5)


## 等待 _edge_tween 弹回补间结束（轮询，headless 帧率不封顶）。
## 调用时镜头位置刚被改写、_process 还没跑，先等一帧让弹回补间创建
func _await_edge_tween() -> void:
	await process_frame
	for i: int in 300:
		if m._edge_tween == null or not m._edge_tween.is_valid() \
				or not m._edge_tween.is_running():
			return
		await process_frame


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	_check(m.camera != null and m.board != null, "前置：相机与棋盘就绪")
	Main.debug_unlocked = true  # 本套件验证俯瞰渲染/下限全链路：先解锁调试（发布锁定不影响直接调用的内部口）
	var floor_battle: float = _floor(false)
	var floor_ov: float = _floor(true)
	print("  INFO  地图=%s 视口=%s | 动态下限: 常规=%.3f 俯瞰=%.3f" \
		% [Vector2(m.board.grid_width, m.board.grid_height) * 64.0,
			m.get_viewport_rect().size, floor_battle, floor_ov])
	var v_min: Vector2 = _void_ring(0.12)   # 旧代码缩放下限
	var v_ov: Vector2 = _void_ring(0.35)    # 旧代码 M 键俯瞰
	print("  INFO  旧口径虚空(世界px/侧): 缩到0.12 → 横%.0f 纵%.0f；M键0.35 → 横%.0f 纵%.0f" \
		% [v_min.x, v_min.y, v_ov.x, v_ov.y])
	# ---- ① 低于下限直接置 zoom → 每帧抬回当前模式下限 ----
	m._kill_overview_tween()
	m._kill_focus_tween()
	m._kill_edge_tween()
	if m._overview:
		m._set_overview(false)
	m.camera.zoom = Vector2(0.30, 0.30)
	for i: int in 3:
		await process_frame
	_check(m.camera.zoom.x >= m._zoom_floor(m._overview) - 0.001,
		"① 缩放兜底：zoom %.3f ≥ 当前模式(%s)下限 %.3f" \
			% [m.camera.zoom.x, "俯瞰" if m._overview else "常规", m._zoom_floor(m._overview)])
	# ---- ② 逐轴弹回：x 越界弹回、y 在软区间内保持不动（y 区间窄但非坍缩） ----
	m._kill_edge_tween()
	m._set_overview(false)          # zoom 1.2 > 退出沿，常规态稳定
	m.camera.zoom = Vector2(1.2, 1.2)
	await process_frame             # 让 _process 用新 zoom 重算边界
	var soft: Array[Vector2] = m._camera_edge_limits(Vector2(140, 140) / m.camera.zoom)
	m.camera.position = Vector2(0.0, (soft[0].y + soft[1].y) / 2.0)  # x 出界、y 居中于软区间
	_check(m.camera.position.x < soft[0].x, "② 前置：x 在软区间外（%.0f < %.0f）" \
		% [m.camera.position.x, soft[0].x])
	await _await_edge_tween()  # 必须 await：裸调协程会在首个 await 处挂起、调用方继续
	_check(absf(m.camera.position.x - soft[0].x) < 1.5,
		"② 弹回：x 被拉回软边界（%.1f → %.1f）" % [0.0, m.camera.position.x])
	_check(absf(m.camera.position.y - (soft[0].y + soft[1].y) / 2.0) < 0.01,
		"② 逐轴：y 未被掰动（保持 %.1f）" % m.camera.position.y)
	# ---- ③ M 键进入俯瞰：目标 zoom = max(0.35, 俯瞰下限)，整图可见 ----
	m._kill_edge_tween()
	m.camera.zoom = Vector2(2.0, 2.0)
	m._toggle_overview()
	var ov_target: float = maxf(0.35, m._zoom_floor(true))
	for i: int in 300:
		if m._overview_tween == null or not m._overview_tween.is_valid() \
				or not m._overview_tween.is_running():
			break
		await process_frame
	_check(m._overview and absf(m.camera.zoom.x - ov_target) < 0.01,
		"③ M 键俯瞰：zoom=%.3f 目标=%.3f（整图贴合，不留虚空圈）" % [m.camera.zoom.x, ov_target])
	m._kill_overview_tween()
	m._set_overview(false)
	# ---- ④ 滚轮一路下滚：停在当前模式动态下限（不顶到全局 0.12 露虚空） ----
	m.camera.zoom = Vector2(2.0, 2.0)
	for i: int in 60:
		m._zoom(0.87)
		if i % 4 == 0:
			await process_frame
	for i: int in 5:
		await process_frame
	_check(m.camera.zoom.x >= m._zoom_floor(m._overview) - 0.001,
		"④ 滚轮下滚：停在 %s 下限（%.3f ≥ %.3f）" \
			% ["俯瞰" if m._overview else "常规", m.camera.zoom.x, m._zoom_floor(m._overview)])
	print("")
	if failures == 0:
		print("镜头缩放保护测试：全绿，%d 项通过" % checks)
	else:
		print("镜头缩放保护测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
