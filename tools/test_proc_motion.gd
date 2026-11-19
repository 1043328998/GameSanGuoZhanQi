extends SceneTree
## 程序化动作层无头自测（2026-11-19）：驱动真实时间线，断言关键帧数值。
## 运行：Godot --headless --path . -s res://tools/test_proc_motion.gd

var _failures := 0


func _init() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  ", label)
	else:
		_failures += 1
		printerr("FAIL  ", label)


func _mk(sprite: String) -> Unit:
	var u := Unit.new()
	u.sprite_id = sprite
	root.add_child(u)
	return u


func _run() -> void:
	# ---- 攻击：预蓄(反向) → 突进(沿面向) → 卡帧 → 回弹 ----
	var a := _mk("imperial_guard")  # 无帧目录，单图程序化模式
	_check(a._proc_action == "", "初始无动作")
	_check(a.has_animation(), "单图单位 has_animation = true（阵亡延迟释放）")
	a.play_action("attack")
	_check(a._proc_action == "attack", "attack 起播")
	await create_timer(0.05).timeout
	_check(a._proc_off.y < 0.0, "预蓄段：反向回拉（面向 DOWN → y 负）")
	await create_timer(0.16).timeout  # t≈0.21：突进/卡帧段
	_check(a._proc_off.y > 5.0, "突进段：沿面向冲出 >5px")
	_check(a._proc_scale > 1.02, "突进段：缩放 >1.02")
	await create_timer(0.4).timeout  # t≈0.61：已播完（总 0.51s）
	_check(a._proc_action == "", "attack 播完自动归零")
	_check(a._sprite.rotation == 0.0 and a._proc_off == Vector2.ZERO, "attack 末帧干净回正")

	# ---- 受击：白闪 → 远离攻击者倾倒+卡帧 → 回正 ----
	var h := _mk("white_strategist")
	h.play_action("hit", Vector2(1, 0))  # 攻击者在右 → 远离 = 左
	_check(h._proc_action == "hit", "hit 起播")
	await create_timer(0.25).timeout  # 白闪(0.08)+倾倒(0.12) 后进入卡帧
	_check(h._proc_off.x < -3.0, "受击向远离方向位移（x 负）")
	_check(h._sprite.rotation < -0.15, "受击向左倾倒（rotation 负）")
	_check(abs(h._proc_scale - 0.97) < 0.02, "受击压缩放")
	await create_timer(0.5).timeout
	_check(h._proc_action == "", "hit 播完归零")

	# ---- 受击（世界坐标差传入，64px 格距）：归一化后不得飞出 ----
	var hw := _mk("white_strategist")
	hw.play_action("hit", Vector2(64, 0))  # combat_resolver 实传口径：攻击者位置差
	await create_timer(0.25).timeout
	_check(hw._proc_off.x >= -6.0 and hw._proc_off.x <= 0.0, "受击位移按单位向量计（64px 传入不放大）")
	hw.queue_free()

	# ---- 单图左右转向：LEFT 镜像 _down 兜底 ----
	var f := _mk("imperial_guard")
	f.face_dir(Vector2i(-1, 0))
	_check(f._sprite.flip_h, "LEFT：单图兜底水平翻转（角色会左右转向）")
	f.face_dir(Vector2i(1, 0))
	_check(not f._sprite.flip_h, "RIGHT：单图兜底原样不翻转")
	f.queue_free()

	# ---- 受击（竖向）：不倾倒只位移 ----
	var hv := _mk("white_strategist")
	hv.play_action("hit", Vector2(0, -1))
	await create_timer(0.25).timeout
	_check(hv._sprite.rotation == 0.0, "竖向受击不倾倒")
	_check(hv._proc_off.y > 1.0, "竖向受击向上位移（远离下方攻击者）")
	hv.play_action("idle")  # 中断
	_check(hv._proc_action == "", "idle 立即中断演出")

	# ---- 施法：浮起 → 左右晃（世界横向） → 下砸 → 归位 ----
	var c := _mk("white_strategist")
	c.facing = Unit.Facing.UP  # 换向验证：osc 仍应是世界横向
	c.play_action("cast")
	await create_timer(0.42).timeout  # 0.15 起进入 osc 段
	_check(abs(c._proc_off.x) > 0.5, "施法左右晃动中（世界横向）")
	_check(c._proc_off.y < -3.0, "施法保持浮起")
	await create_timer(0.6).timeout
	_check(c._proc_action == "", "cast 播完归零")

	# ---- 阵亡：倾倒 → 淡出 → 贴图隐藏 ----
	var d := _mk("imperial_guard")
	d.play_action("death")
	_check(d._proc_action == "death", "death 起播")
	await create_timer(0.4).timeout
	_check(abs(d._sprite.rotation) > 0.8, "阵亡倾倒中（rot >0.8 rad）")
	await create_timer(0.55).timeout  # t≈0.95 > 总 0.85
	_check(d._proc_action == "", "death 播完归零")
	_check(not d._sprite.visible, "阵亡末帧贴图隐藏")
	d.queue_free()

	# ---- 帧模式回归：有帧目录的单位仍走序列帧（tactician 有 idle_down.png）----
	var t := _mk("tactician")
	t.play_action("attack")
	_check(t._proc_action == "", "帧模式单位不进入程序化层")
	_check(t._anim_action == "attack", "帧模式 attack 正常路由")

	print("---- proc motion test done, failures = ", _failures)
	quit(1 if _failures > 0 else 0)
