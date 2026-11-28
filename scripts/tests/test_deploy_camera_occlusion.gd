extends SceneTree
## 布阵相位相机遮挡带回归测试（2026-11-26 新增）：底部上阵位被底栏遮挡问题的相机层方案。
## 口径与 main.gd 一致：布阵相位 set_bottom_occlusion(底栏高度) 后——
## ① 相机边界南界放开"地图底缘 ≤ 遮挡带上缘 - 呼吸距"，玩家可把底部上阵位拖到面板上方；
## ② 缩放下限按"有效视口 = 视口 - 遮挡带"计算；
## ③ 软边距弹回不再把镜头拉回遮挡带内（南界软/硬同口径）；
## ④ 遮挡带归零后约束逐字节恢复旧口径（战斗零影响）；
## ⑤ _frame_deploy_slots 把槽位包围盒取景进有效视口（含放不下时拉远）。
## 运行：D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_deploy_camera_occlusion.gd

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
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	_check(m.camera != null and m.board != null, "前置：相机与棋盘就绪")
	m._kill_focus_tween()
	m._kill_edge_tween()
	var vp: Vector2 = m.get_viewport_rect().size
	var occ := 300.0  # 模拟底栏高度（屏幕 px）
	var map_h := float(m.board.grid_height) * float(m.board.cell_size)

	# ---- 场景①：遮挡带为 0 → 边界与旧口径一致（手算公式对比） ----
	m.set_bottom_occlusion(0.0)
	var expand_hard: Vector2 = Vector2(m.CAMERA_EDGE_HARD_PX, m.CAMERA_EDGE_HARD_PX) / m.camera.zoom
	var lim0: Array[Vector2] = m._camera_edge_limits(expand_hard)
	var half_y: float = vp.y / (2.0 * m.camera.zoom.y)
	var hi_y_legacy: float = map_h - half_y + expand_hard.y
	_check(is_equal_approx(lim0[1].y, hi_y_legacy),
		"遮挡带 0：南界硬上限 = 旧公式（hi_y=%.1f，旧=%.1f）" % [lim0[1].y, hi_y_legacy])

	# ---- 场景②：遮挡带生效 → 南界按"地图底缘 ≤ 遮挡带上缘 - 呼吸距"放开 ----
	## 注：headless 视口 1920×1920 下旧边距已大于面板高度，"南界比旧值大"不是不变量；
	## 不变量是功能性的：镜头压到新南界时地图底缘完整露出在遮挡带上缘之上
	m.set_bottom_occlusion(occ)
	m._kill_edge_tween()  # set_bottom_occlusion 内部兜底可能启软弹回，清场再测
	var lim_occ: Array[Vector2] = m._camera_edge_limits(expand_hard)
	var hi_y_expect: float = map_h - half_y + (occ + m.CAMERA_BOTTOM_BREATH_PX) / m.camera.zoom.y
	_check(absf(lim_occ[1].y - hi_y_expect) < 0.5,
		"遮挡带生效：南界硬上限 = 遮挡带口径公式（hi_y=%.1f，期望=%.1f）" % [lim_occ[1].y, hi_y_expect])
	# 镜头放到新南界：无操作时不被弹回（南界软/硬同口径），地图底缘在遮挡带上缘之上
	m.camera.position = Vector2(m.camera.position.x, lim_occ[1].y)
	m._kill_edge_tween()
	for i: int in 30:
		await process_frame
	var bottom_screen_y: float = (map_h - m.camera.position.y) * m.camera.zoom.y + vp.y / 2.0
	_check(absf(m.camera.position.y - lim_occ[1].y) < 1.0,
		"新南界停留：无操作时镜头不被软弹回拖走（pos.y=%.1f，上限=%.1f）" % [m.camera.position.y, lim_occ[1].y])
	_check(bottom_screen_y <= vp.y - occ + 0.5,
		"地图底缘屏幕 y=%.1f ≤ 遮挡带上缘 %.1f（完整露出）" % [bottom_screen_y, vp.y - occ])
	# 缩放下限放行：按有效视口算（低于完整视口口径）
	var floor_full := clampf(maxf((vp.x - 2.0 * m.CAMERA_EDGE_HARD_PX - 1.0) / (float(m.board.grid_width) * m.board.cell_size),
		(vp.y - 2.0 * m.CAMERA_EDGE_HARD_PX - 1.0) / map_h), m.ZOOM_MIN, m.ZOOM_MAX)
	_check(m._zoom_floor(false) <= floor_full + 0.0001,
		"缩放下限按有效视口放行（floor=%.4f ≤ 完整视口口径 %.4f）" % [m._zoom_floor(false), floor_full])

	# ---- 场景③：_frame_deploy_slots 把底部槽位取景进有效视口 ----
	var slots: Array = []
	for x: int in range(mini(3, m.board.grid_width)):
		slots.append({"x": x, "y": m.board.grid_height - 1})
	m.camera.position = Vector2(vp.x / 2.0, lim_occ[0].y)  # 先放到北端极端
	m._frame_deploy_slots(slots)
	var framed := false
	for i: int in 300:  # 轮询补间完成（≤0.45s + 帧开销）
		await process_frame
		if m._focus_tween == null or not m._focus_tween.is_valid() or not m._focus_tween.is_running():
			framed = true
			break
	_check(framed, "自动取景补间完成")
	var all_visible := true
	for s: Dictionary in slots:
		var w: Vector2 = m.board.grid_to_world(Vector2i(int(s["x"]), int(s["y"])))
		var sy: float = (w.y - m.camera.position.y) * m.camera.zoom.y + vp.y / 2.0
		if sy < 0.0 or sy > vp.y - occ + 0.5:
			all_visible = false
	_check(all_visible,
		"底部槽位全部落在有效视口内（相机 y=%.1f，zoom=%.3f）" % [m.camera.position.y, m.camera.zoom.y])

	# ---- 场景④：遮挡带归零 → 约束恢复旧口径，越界机位被收回 ----
	m.set_bottom_occlusion(0.0)
	m._kill_edge_tween()  # 同上：清掉设置遮挡带时可能启动的弹回补间
	for i: int in 30:
		await process_frame
	var lim_back: Array[Vector2] = m._camera_edge_limits(expand_hard)
	_check(is_equal_approx(lim_back[1].y, hi_y_legacy),
		"遮挡带归零：南界硬上限恢复旧口径（hi_y=%.1f）" % lim_back[1].y)
	_check(m.camera.position.y <= lim_back[1].y + 0.5,
		"遮挡带归零：越界机位被钳回旧边界内（pos.y=%.1f）" % m.camera.position.y)

	print("")
	if failures == 0:
		print("布阵相机遮挡带测试：全绿，%d 项通过" % checks)
	else:
		print("布阵相机遮挡带测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
