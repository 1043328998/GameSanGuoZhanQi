extends SceneTree
## 战斗相位角色信息抽屉遮挡 → 相机南界放开回归测试（2026-12-02 新增）：
## 实报"镜头保护太近，抽屉升起遮挡底排单位、无法点击"——抽屉区 MOUSE_FILTER_STOP，
## 底排单位被压住时唯一出路是把镜头继续下移把单位抬到抽屉上方，而旧南界只给
## CAMERA_EDGE_HARD_PX(360px) 地图外余量，100% 尺度抽屉（519.4+13=532px）抬不出来。
## 口径与 main._camera_edge_limits 一致：抽屉升起（window.visible）时南界改按
## "地图底缘 ≤ 抽屉上缘 - 呼吸距"放开（与布阵遮挡带同一公式，遮挡量取
## max(布阵遮挡带, 抽屉生效高 + 13px 底边距)）。
## ① 抽屉关闭 → 南界旧口径（手算公式对比）；
## ② 抽屉升起 → 南界 = 抽屉遮挡口径公式，镜头停在新南界不被软弹回拖走，
##    地图底缘完整露出抽屉上缘之上（底排单位可点击）；
## ③ 抽屉收起 → 南界逐字节恢复旧口径，越界机位被钳回；
## ④ 布阵遮挡带与抽屉同时存在 → 布阵遮挡带优先（max 口径，不叠加）。
## 运行：D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_drawer_camera_occlusion.gd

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
	_check(m.hud != null and m.hud.info_window != null, "前置：信息抽屉已构建")
	m._kill_focus_tween()
	m._kill_edge_tween()
	m.set_bottom_occlusion(0.0)  # 确保战斗口径起点（与布阵遮挡带无关）
	var vp: Vector2 = m.get_viewport_rect().size
	var map_h := float(m.board.grid_height) * float(m.board.cell_size)
	var expand_hard: Vector2 = Vector2(m.CAMERA_EDGE_HARD_PX, m.CAMERA_EDGE_HARD_PX) / m.camera.zoom
	var half_y: float = vp.y / (2.0 * m.camera.zoom.y)
	var hi_y_legacy: float = map_h - half_y + expand_hard.y
	var drawer_h: float = m.hud.info_window.effective_drawer_h() + 13.0  # +13 = 底边距（与避让同口径）

	# ---- 场景①：抽屉关闭 → 南界旧口径 ----
	_check(not m.hud.info_window.window.visible, "前置：抽屉默认收起")
	var lim0: Array[Vector2] = m._camera_edge_limits(expand_hard)
	_check(is_equal_approx(lim0[1].y, hi_y_legacy),
		"抽屉关闭：南界硬上限 = 旧公式（hi_y=%.1f，旧=%.1f）" % [lim0[1].y, hi_y_legacy])

	# ---- 场景②：抽屉升起 → 南界按抽屉遮挡口径放开 ----
	m.hud.info_window.window.visible = true  # 相机层只依赖 visible + effective_drawer_h，直置即可
	var lim_d: Array[Vector2] = m._camera_edge_limits(expand_hard)
	var hi_y_expect: float = map_h - half_y + (drawer_h + m.CAMERA_BOTTOM_BREATH_PX) / m.camera.zoom.y
	_check(absf(lim_d[1].y - hi_y_expect) < 0.5,
		"抽屉升起：南界硬上限 = 抽屉遮挡口径公式（hi_y=%.1f，期望=%.1f）" % [lim_d[1].y, hi_y_expect])
	_check(lim_d[1].y > lim0[1].y,
		"抽屉升起：南界放开（Δ=%.0fpx 屏幕距离 = 抽屉遮挡 - 旧硬边距，抽屉高=%.0f）" %
		[(lim_d[1].y - lim0[1].y) * m.camera.zoom.y, drawer_h])
	# 镜头放到新南界：无操作时不被弹回（南界软/硬同口径），地图底缘在抽屉上缘之上
	m.camera.position = Vector2(float(m.board.grid_width) * m.board.cell_size / 2.0, lim_d[1].y)
	m._kill_edge_tween()
	for i: int in 30:
		await process_frame
	var bottom_screen_y: float = (map_h - m.camera.position.y) * m.camera.zoom.y + vp.y / 2.0
	_check(absf(m.camera.position.y - lim_d[1].y) < 1.0,
		"新南界停留：无操作时镜头不被软弹回拖走（pos.y=%.1f，上限=%.1f）" % [m.camera.position.y, lim_d[1].y])
	_check(bottom_screen_y <= vp.y - drawer_h + 0.5,
		"地图底缘屏幕 y=%.1f ≤ 抽屉上缘 %.1f（底排单位完整露出可点击）" % [bottom_screen_y, vp.y - drawer_h])

	# ---- 场景③：抽屉收起 → 南界恢复旧口径，越界机位被钳回 ----
	m.hud.info_window.window.visible = false
	m._kill_edge_tween()  # 清掉抽屉开关过程中可能启动的弹回补间
	for i: int in 30:
		await process_frame
	var lim_back: Array[Vector2] = m._camera_edge_limits(expand_hard)
	_check(is_equal_approx(lim_back[1].y, hi_y_legacy),
		"抽屉收起：南界硬上限恢复旧口径（hi_y=%.1f）" % lim_back[1].y)
	_check(m.camera.position.y <= lim_back[1].y + 0.5,
		"抽屉收起：越界机位被钳回旧边界内（pos.y=%.1f）" % m.camera.position.y)

	# ---- 场景④：布阵遮挡带与抽屉同时存在 → 遮挡带优先（max 口径，不叠加） ----
	m.set_bottom_occlusion(300.0)
	m.hud.info_window.window.visible = true
	m._kill_edge_tween()
	var lim_both: Array[Vector2] = m._camera_edge_limits(expand_hard)
	var hi_y_occ: float = map_h - half_y + (300.0 + m.CAMERA_BOTTOM_BREATH_PX) / m.camera.zoom.y
	_check(absf(lim_both[1].y - hi_y_occ) < 0.5,
		"遮挡带优先：南界 = 布阵遮挡带口径（hi_y=%.1f，期望=%.1f，未叠加抽屉）" %
		[lim_both[1].y, hi_y_occ])
	m.set_bottom_occlusion(0.0)
	m.hud.info_window.window.visible = false

	print("")
	if failures == 0:
		print("抽屉相机遮挡测试：全绿，%d 项通过" % checks)
	else:
		print("抽屉相机遮挡测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
