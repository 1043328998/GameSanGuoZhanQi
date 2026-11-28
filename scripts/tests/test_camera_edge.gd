extends SceneTree
## 镜头边缘保护回归测试（2026-11-15 新增）：软边距弹回 + 每帧硬限制。
## 口径与 main.gd 一致：允许拖出地图边缘 CAMERA_EDGE_SOFT_PX（屏幕像素，随 zoom 换算世界距离），
## 无操作（非拖拽、无镜头补间）时自动弹回软边界内；CAMERA_EDGE_HARD_PX 为每帧无条件钳死的兜底。
## 场景①：镜头甩到远超硬边距 → 硬限制兜死，绝不越过；
## 场景②：镜头停在软/硬之间 → 非拖拽态自动弹回软边界内（软区间坍缩轴按设计不弹，断言该轴保持）；
## 场景③：拖拽进行中越出软边界 → 不弹回（松手才弹），位置保持（硬限制内）。
## 镜头数值 headless 可读（Camera2D position/zoom 是真实属性），轮询而非定帧数：
## headless 帧率不封顶，补间按仿真时长推进，帧数换算不可靠。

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


## 与 main._process 同口径的边界（世界坐标）：expand 屏幕像素 → 世界距离
func _limits(expand_px: float) -> Array[Vector2]:
	var expand: Vector2 = Vector2(expand_px, expand_px) / m.camera.zoom
	return m._camera_edge_limits(expand)


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	_check(m.camera != null and m.board != null, "前置：相机与棋盘就绪")
	# 聚焦/边缘补间一律清场，模拟"无操作"基准态
	m._kill_focus_tween()
	m._kill_edge_tween()
	# ---- 场景①：远超硬边距 → 每帧兜死 ----
	var hard := _limits(m.CAMERA_EDGE_HARD_PX)
	m.camera.position = Vector2(-99999, -99999)
	for i: int in 3:
		await process_frame
	_check(m.camera.position.x >= hard[0].x and m.camera.position.y >= hard[0].y,
		"硬限制：左/上越界被兜死（pos=%s，下限=%s）" % [m.camera.position, hard[0]])
	m.camera.position = Vector2(99999, 99999)
	for i: int in 3:
		await process_frame
	_check(m.camera.position.x <= hard[1].x and m.camera.position.y <= hard[1].y,
		"硬限制：右/下越界被兜死（pos=%s，上限=%s）" % [m.camera.position, hard[1]])
	# ---- 场景②：软/硬之间 → 自动弹回软边界内 ----
	## 逐轴口径（2026-11-26 几何免疫修订）：软区间在某轴坍缩（视口世界尺寸 ≥ 地图该轴 + 2×软边距，
	## 典型小地图/大方口）时 _process ④ 按设计不弹该轴——断言对应改为"该轴位置保持不动"，
	## 与守卫行为一致，不再依赖具体窗口/地图几何
	m._kill_edge_tween()  # 场景①终点在软界外时会留下运行中的弹回补间，不杀则场景②的 set 被补间覆盖
	var soft := _limits(m.CAMERA_EDGE_SOFT_PX)
	var x_springs: bool = soft[0].x < soft[1].x
	var y_springs: bool = soft[0].y < soft[1].y
	m.camera.position = Vector2(soft[0].x - 50.0, soft[0].y - 50.0)  # 软边界外、硬边界内
	var set_x: float = m.camera.position.x
	var set_y: float = m.camera.position.y
	_check(m.camera.position.x >= hard[0].x and m.camera.position.y >= hard[0].y,
		"前置：测试位在硬边界内（可停留）")
	var sprung := false
	for i: int in 300:  # 轮询弹回完成（0.25s 补间 + 帧开销）
		await process_frame
		var ok_x: bool = m.camera.position.x >= soft[0].x if x_springs \
			else absf(m.camera.position.x - set_x) < 1.0
		var ok_y: bool = m.camera.position.y >= soft[0].y if y_springs \
			else absf(m.camera.position.y - set_y) < 1.0
		if ok_x and ok_y:
			sprung = true
			break
	_check(sprung, "弹回：越出软边界后自动回到软边界内（pos=%s，弹回轴 x=%s y=%s）" %
		[m.camera.position, x_springs, y_springs])
	# ---- 场景③：拖拽中不弹回，松手才弹 ----
	m._kill_edge_tween()  # 场景②弹回补间可能仍在收尾，杀干净再进场景③（headless 时序不确定）
	m.camera.position = Vector2(soft[0].x - 50.0, soft[0].y - 50.0)
	m.panning = true
	for i: int in 30:
		await process_frame
	var held: bool = m.camera.position.x < soft[0].x
	_check(held and (m._edge_tween == null or not m._edge_tween.is_running()),
		"拖拽中：越界保持原位、不启动弹回（pos=%s）" % m.camera.position)
	m.panning = false
	var release_y: float = m.camera.position.y
	sprung = false
	for i: int in 300:
		await process_frame
		var ok_x2: bool = m.camera.position.x >= soft[0].x if x_springs \
			else absf(m.camera.position.x - set_x) < 1.0
		var ok_y2: bool = m.camera.position.y >= soft[0].y if y_springs \
			else absf(m.camera.position.y - release_y) < 1.0
		if ok_x2 and ok_y2:
			sprung = true
			break
	_check(sprung, "松手后：弹回软边界内（pos=%s）" % m.camera.position)
	print("")
	if failures == 0:
		print("镜头边缘保护测试：全绿，%d 项通过" % checks)
	else:
		print("镜头边缘保护测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
