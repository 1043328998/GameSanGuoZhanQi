extends SceneTree
## 预告镜头优先级回归测试（2026-11-23 新增）：攻击预告/聚焦类补间 vs 地图视角保护。
## 口径与 main.gd 一致：
## ① 聚焦补间目标先钳硬边距——地图边缘目标不再"顶墙"抖动，落点 = 允许的最近机位；
## ② 预告落点保持（_camera_hold）——补间结束后软边距弹回不把镜头从焦点单位拖走；
## ③ 用户手动接管（滚轮缩放/拖拽/俯瞰）清除保持，边缘保护随即恢复。
## 轮询而非定帧数：headless 帧率不封顶，补间按仿真时长推进。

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


func _hard_limits() -> Array[Vector2]:
	return m._camera_edge_limits(Vector2(m.CAMERA_EDGE_HARD_PX, m.CAMERA_EDGE_HARD_PX) / m.camera.zoom)


func _soft_limits() -> Array[Vector2]:
	return m._camera_edge_limits(Vector2(m.CAMERA_EDGE_SOFT_PX, m.CAMERA_EDGE_SOFT_PX) / m.camera.zoom)


func _wait_camera_quiet() -> void:
	for i: int in 240:
		await process_frame
		if not m._camera_tween_running():
			await create_timer(0.35).timeout  # 实时兜底，不随 headless 帧率缩水
			if not m._camera_tween_running():
				break


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	_check(m.camera != null and m.board != null, "前置：相机与棋盘就绪")
	m._kill_focus_tween()
	m._kill_edge_tween()

	# ---- 场景①：角落目标的聚焦补间落点钳硬边距、一次到位 ----
	# 地图左上角世界坐标（必然越出硬边距，原始居中目标会被钳制）
	var corner := Vector2(1.0, 1.0)
	var expect: Vector2 = corner.clamp(_hard_limits()[0], _hard_limits()[1])
	m._focus_camera_on_pos(corner, true)
	await _wait_camera_quiet()
	var hard := _hard_limits()
	_check(m.camera.position == expect,
		"聚焦落点 = 目标钳硬边距（pos=%s，期望 %s）" % [m.camera.position, expect])
	_check(m.camera.position.x >= hard[0].x and m.camera.position.y >= hard[0].y
		and m.camera.position.x <= hard[1].x and m.camera.position.y <= hard[1].y,
		"落点在硬边距内（不被每帧钳死拉扯错位）")

	# ---- 场景②：预告落点保持——软边距弹回不拖走镜头 ----
	_check(m._camera_hold, "聚焦补间后置位保持已生效（_camera_hold）")
	var soft := _soft_limits()
	_check(m.camera.position.x < soft[0].x or m.camera.position.y < soft[0].y,
		"前置：落点在软边界外（旧行为下会被弹回）")
	var held: Vector2 = m.camera.position
	for i: int in 30:
		await process_frame
	_check(m.camera.position == held,
		"保持期间镜头静止（pos=%s，保持位 %s）" % [m.camera.position, held])

	# ---- 场景③：用户滚轮缩放接管后，边缘保护恢复 ----
	m._zoom(1.0)  # 手动缩放路径：清除保持
	_check(not m._camera_hold, "滚轮缩放后落点保持解除（保护规则恢复）")
	m.camera.position = Vector2(soft[0].x - 80.0, soft[0].y - 80.0)  # 软边界外、硬边界内
	_check(m.camera.position.x >= hard[0].x and m.camera.position.y >= hard[0].y,
		"前置：测试位在硬边界内（可停留）")
	await _wait_camera_quiet()
	var after: Vector2 = m.camera.position
	# 逐轴口径（2026-11-26 几何免疫修订）：软区间坍缩轴按设计不弹（_process ④ 守卫），
	# 断言该轴位置保持；未坍缩轴维持"弹回软边界内"断言
	if soft[0].y < soft[1].y:
		_check(after.x >= soft[0].x and after.y >= soft[0].y,
			"保持解除后弹回软边界内（pos=%s，软下限 %s）" % [after, soft[0]])
	else:
		_check(after.x >= soft[0].x and absf(after.y - (soft[0].y - 80.0)) < 1.0,
			"保持解除后弹回（y 轴软区间坍缩按设计不弹、位置保持；pos=%s）" % after)

	# ---- 场景④：确认推镜（变焦）落点同样钳硬边距 ----
	m._camera_push_toward(corner)
	await _wait_camera_quiet()
	var hard_pushed: Array = m._camera_edge_limits(
		Vector2(m.CAMERA_EDGE_HARD_PX, m.CAMERA_EDGE_HARD_PX) / m.camera.zoom, m.camera.zoom)
	var pos: Vector2 = m.camera.position
	_check(pos.x >= hard_pushed[0].x and pos.y >= hard_pushed[0].y
		and pos.x <= hard_pushed[1].x and pos.y <= hard_pushed[1].y,
		"推镜落点在目标缩放的硬边距内（pos=%s，下限 %s）" % [pos, hard_pushed[0]])
	m._camera_push_release()
	await _wait_camera_quiet()

	print("预告镜头优先级测试：%s，%d 项通过" % ["全绿" if failures == 0 else "%d 项失败" % failures, checks])
	quit(0 if failures == 0 else 1)
