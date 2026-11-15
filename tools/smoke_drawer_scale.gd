extends SceneTree
## 信息抽屉尺度方案冒烟（2026-11-14）：F6 循环三档 + effective_drawer_h 口径 + ui_settings 存取往返。
## 运行：godot --headless --path . --script res://tools/smoke_drawer_scale.gd

func _initialize() -> void:
	var fail := 0
	# ① 循环三档：100% → 80% → 60% → 100%
	var win := CharacterInfoWindow.new()
	var expected := [0.8, 0.6, 1.0]
	for want in expected:
		var got := win.cycle_scale()
		var ok := absf(got - want) < 0.001
		print("cycle_scale -> %.1f = %s" % [got, "OK" if ok else "FAIL(want %.1f)" % want])
		fail += 0 if ok else 1
	# ② 生效高度 = 定版高 × 尺度（避让口径）
	win.apply_scale(0.6)
	var h_ok := absf(win.effective_drawer_h() - CharacterInfoWindow.DRAWER_H * 0.6) < 0.01
	print("effective_drawer_h(0.6) = %.1f %s" % [win.effective_drawer_h(), "OK" if h_ok else "FAIL"])
	fail += 0 if h_ok else 1
	# ③ 非法值钳制到下限
	win.apply_scale(0.1)
	var c_ok := absf(win.drawer_scale - CharacterInfoWindow.SCALE_MIN) < 0.001
	print("apply_scale(0.1) clamp -> %.1f %s" % [win.drawer_scale, "OK" if c_ok else "FAIL"])
	fail += 0 if c_ok else 1
	win.free()
	# ④ ui_settings 存取往返（写完即清，不污染玩家设置文件）
	var saver := SaveSystem.new()
	saver.write_ui_settings_value("drawer_scale", 0.6)
	var back := float(saver.read_ui_settings().get("drawer_scale", -1.0))
	var s_ok := absf(back - 0.6) < 0.001
	print("ui_settings roundtrip 0.6 = %s" % ("OK" if s_ok else "FAIL(got %s)" % str(back)))
	fail += 0 if s_ok else 1
	saver.write_ui_settings_value("drawer_scale", 1.0)   # 恢复缺省，免留非默认档
	print("SMOKE %s" % ("PASS" if fail == 0 else "FAIL(%d)" % fail))
	quit(0 if fail == 0 else 1)
