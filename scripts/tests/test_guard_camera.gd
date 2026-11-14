extends SceneTree
## 护卫触发 × 攻击推镜回归测试（2026-11-14 修复：宣告信号不再杀死进行中的推镜）：
## 修复前：click2 确认推镜（_camera_push_toward）启动后，护卫宣告信号经 focus_camera_on 进
##         _focus_camera_on_pos 先 _kill_focus_tween()——推镜出生即被杀，"攻击的聚焦镜头没触发"；
## 修复后：推镜进行中 → _camera_push_retarget 改向护卫突进落点，推入基线保留原值。
## 场景①：推镜进行中触发护卫——基线不重建、推镜存活（变焦进行中）、镜头移向突进落点、
##         release 照常还原推入前机位；
## 场景②：无推镜（敌方回合 AI 路径）触发护卫——走安全区轻推，不重建基线、不报错。
## 镜头数值 headless 可读（Camera2D position/zoom 是真实属性），此处锁逻辑不变量。
## 注：异步函数须在同步上下文裸调（GDScript 4.7 规则：协程内裸调协程 = 运行时错误），
##     故发起攻击走 _fire_attack 同步助手，完成信号经 resolver.attack_finished 置位。

var m
var checks := 0
var failures := 0
const CS := 64
var _attack_done := false


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk(team: String, name: String, anchor: Vector2i, sz: int) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = team
	u.unit_name = name
	u.size = sz
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


func _fire_attack(attacker: Unit, target: Unit) -> void:
	_attack_done = false
	m.resolver.attack_finished.connect(func(_a: Unit) -> void: _attack_done = true,
		CONNECT_ONE_SHOT)
	m.resolver.do_attack(attacker, target)  # 同步上下文裸调：协程自行推进到完


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	# ---- 场景①：推镜进行中触发护卫（玩家 click2 确认普攻，护卫代伤）----
	var atk := _mk("enemy", "袭击者", Vector2i(4, 4), 1)
	var tgt := _mk("player", "弓手", Vector2i(4, 5), 1)
	var grd := _mk("player", "重盾兵", Vector2i(5, 5), 1)
	grd.class_id = "heavy_guard"  # classes.json：重盾兵带 {"func":"guard","radius":2}
	for u: Unit in [atk, tgt, grd]:
		m.add_child(u)
	var roster: Array[Unit] = [atk, tgt, grd]
	m.units = roster
	m.abilities.units = roster  # guard_for 扫的是 abilities.units（main 注入的引用，替换后同步）
	tgt.hp = 10
	tgt.max_hp = 10
	grd.hp = 46
	grd.max_hp = 46
	# 模拟 click2 确认推镜（main.gd 点击分派：_camera_push_toward → _do_attack）。
	# 先把缩放调到 1.5：场景默认 zoom=2.5 已是推镜上限，钳位后变焦量为 0 测不出推镜死活
	m.camera.zoom = Vector2(1.5, 1.5)
	m.camera.position = Vector2(384, 320)
	m._camera_push_toward(tgt.position)
	var base_pos: Vector2 = m._push_baseline["pos"]
	var base_zoom: Vector2 = m._push_baseline["zoom"]
	_check(not m._push_baseline.is_empty(), "前置：推镜基线已建立")
	# 同一帧进入攻击编排：护卫判定 → 宣告信号同步发出（修复前此处被杀的就是这个推镜）
	_fire_attack(atk, tgt)
	# 宣告信号处理后等 8 帧（≈0.13s < 0.22s 推镜时长）：retarget 补间应处于进行中
	for i: int in 8:
		await process_frame
	_check(m._push_baseline.get("pos") == base_pos and m._push_baseline.get("zoom") == base_zoom,
		"护卫触发：推镜基线未被重建（release 仍能回推入前机位）")
	_check(m._focus_tween != null and m._focus_tween.is_valid() and m._focus_tween.is_running(),
		"护卫触发：推镜补间存活运行中（未被宣告杀死）")
	_check(m.camera.zoom != base_zoom,
		"护卫触发：推镜未被杀死（变焦进行中 %.3f vs 基线 %.3f）" % [m.camera.zoom.x, base_zoom.x])
	_check(m.camera.position != base_pos,
		"护卫触发：镜头正移向护卫突进落点（%s → %s）" % [base_pos, m.camera.position])
	for i: int in 600:  # 等演出收尾（宣告0.35 + 突进0.18 + 归位0.20 + 停顿0.5/0.4 + 能力收尾）
		await process_frame
		if _attack_done:
			break
	_check(_attack_done, "演出协程未挂死（attack_finished 已发）")
	_check(grd.hp < 46 and tgt.hp == 10, "护卫照常代伤（重盾兵 %d→%d，弓手无伤）" % [46, grd.hp])
	# main._do_attack 收尾链（此处绕过了 main 入口，手动补 release 验证还原）。
	# 轮询而非定帧数：headless 帧率不封顶，补间按仿真时长推进，帧数换算不可靠
	m._camera_push_release()
	var restored := false
	for i: int in 300:
		await process_frame
		if m.camera.position.distance_to(base_pos) < 1.0 and m.camera.zoom.distance_to(base_zoom) < 0.01:
			restored = true
			break
	_check(restored, "release：镜头还原推入前机位（pos=%s zoom=%.3f）" % [m.camera.position, m.camera.zoom.x])
	# ---- 场景②：无推镜触发护卫（敌方回合 AI 路径：follow 镜头 + 直接 do_attack）----
	var atk2 := _mk("enemy", "处刑者", Vector2i(8, 4), 1)
	var tgt2 := _mk("player", "祭司", Vector2i(8, 5), 1)
	var grd2 := _mk("player", "死士", Vector2i(9, 5), 1)
	grd2.class_id = "heavy_guard"
	for u: Unit in [atk2, tgt2, grd2]:
		m.add_child(u)
	var roster2: Array[Unit] = [atk2, tgt2, grd2]
	m.units = roster2
	m.abilities.units = roster2
	grd2.hp = 30
	grd2.max_hp = 30
	_check(m._push_baseline.is_empty(), "场景②前置：无推镜进行中")
	_fire_attack(atk2, tgt2)
	for i: int in 600:
		await process_frame
		if _attack_done:
			break
	_check(_attack_done, "场景②：轻推路径演出未挂死")
	_check(m._push_baseline.is_empty(), "场景②：安全区轻推不重建推镜基线")
	print("")
	if failures == 0:
		print("护卫推镜测试：全绿，%d 项通过" % checks)
	else:
		print("护卫推镜测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
