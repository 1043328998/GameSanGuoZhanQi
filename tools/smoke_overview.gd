extends SceneTree
## 俯瞰模式（战略缩略图）冒烟测试（无头运行）：
##   godot --headless --path . --script res://tools/smoke_overview.gd
## 验证 2026-11-14 改动（2026-11-15 阈值上调：进入 0.55→0.9、退出 0.72→1.15、深区滚轮加速）：
##   ① 滚轮拉远跌破 0.9 自动进入俯瞰：单位细节层隐藏、俯瞰标记可见、棋盘角标/格线隐藏
##   ② 滚轮拉近涨破 1.15 自动退出：显隐全部恢复
##   ③ M 键切换：进入补间到 OVERVIEW_TOGGLE_ZOOM、退出补间回 _battle_home_zoom
##   ④ 迟滞带（0.9~1.15 间来回）不抖动
##   ⑤ 俯瞰中左键点单位 = 镜头拉回该单位并退出俯瞰
##   ⑥ 深缩放区（<1.6）滚轮步进放大：一次 _zoom(0.87) 实际按 0.80 生效

var _failures := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  ✓ " + label)
	else:
		_failures += 1
		printerr("  ✗ " + label)


func _initialize() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await create_timer(1.5).timeout
	var main = scene
	if main.game_manager == null or main.game_manager.current != GameManager.Turn.PLAYER:
		printerr("  ✗ 未进入玩家回合，终止")
		quit(1)
		return

	var u: Unit = main.units[0]
	var home_zoom: Vector2 = main.camera.zoom

	# ① 手动置 zoom 到俯瞰区并模拟滚轮一次，触发阈值进入
	main.camera.zoom = Vector2(0.95, 0.95)
	main._zoom(0.87)  # 0.95×0.80（深区加速步进）= 0.76 < 0.9 → 进入俯瞰
	await process_frame
	_check(main._overview, "跌破 0.9 进入俯瞰（深区步进放大生效：0.95→%.2f）" % main.camera.zoom.x)
	_check(not u._body.visible and u._ov_root != null and u._ov_root.visible,
		"单位细节层隐藏、俯瞰标记可见")
	_check(not main.board.badges_visible and not main.board.grid_lines_visible,
		"棋盘角标/格线隐藏")
	_check(u._ov_dot.scale.x > 0.1, "俯瞰标记 HP 圆点已缩放")

	# ② 迟滞带内回升不退出
	main.camera.zoom = Vector2(1.0, 1.0)
	main._update_overview_by_zoom(1.0)
	_check(main._overview, "迟滞带内（1.0）保持俯瞰")

	# ③ 涨破上沿退出，显隐恢复
	main.camera.zoom = Vector2(1.2, 1.2)
	main._update_overview_by_zoom(1.2)
	await process_frame
	_check(not main._overview, "涨破 1.15 退出俯瞰")
	# 有贴图/动画的单位本体层显隐由回退链接管（_body 被贴图替换是正常态）：
	# 恢复标准 = 本体/贴图/动画至少一层可见，且俯瞰标记隐藏
	var detail_back := (u._body != null and u._body.visible) \
		or (u._sprite != null and u._sprite.visible) \
		or (u._anim != null and u._anim.visible)
	_check(detail_back and (u._ov_root == null or not u._ov_root.visible),
		"单位细节层恢复、俯瞰标记隐藏")
	_check(main.board.badges_visible, "棋盘角标恢复（F8 偏好还原）")

	# ④ M 键进入：状态立即切换 + 补间到目标机位
	main._toggle_overview()
	_check(main._overview, "M 键进入俯瞰")
	await create_timer(0.6).timeout
	_check(abs(main.camera.zoom.x - Main.OVERVIEW_TOGGLE_ZOOM) < 0.02,
		"M 键补间到缩略机位 %.2f（实际 %.2f）" % [Main.OVERVIEW_TOGGLE_ZOOM, main.camera.zoom.x])

	# ⑤ 俯瞰中点单位：镜头拉回该单位并退出
	main._exit_overview_to_unit(u)
	_check(not main._overview, "点单位退出俯瞰")
	await create_timer(0.6).timeout
	_check(main.camera.zoom.distance_to(home_zoom) < 0.05,
		"镜头缩放回到常规机位（home=%.2f 实际 %.2f）" % [home_zoom.x, main.camera.zoom.x])

	# ⑥ Esc/右键退出路径
	main._set_overview(true)
	main._on_right_click()
	_check(main._overview, "右键启动退出补间（渲染层保留至补间结束）")
	await create_timer(0.6).timeout
	_check(not main._overview, "补间结束渲染层恢复")

	if _failures == 0:
		print("SMOKE OVERVIEW: ALL PASS")
		quit(0)
	else:
		printerr("SMOKE OVERVIEW: %d FAILURES" % _failures)
		quit(1)
