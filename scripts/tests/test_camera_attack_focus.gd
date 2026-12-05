extends SceneTree
## 出手时交战对聚焦回归测试（2026-12-05 实报修复：敌方镜头外攻击，顿帧+震屏时画面里没有
## 对应事件——聚焦时刻从"行动前"补到"伤害落地前"，main.focus_camera_on_pair 语义钉死）：
## 场景①：交战对双方都在视野安全区（margin 160px）内 → no-op，镜头零位移（贴身交战不晃屏）；
## 场景②：任一方在屏外 → 启动聚焦补间平移到双方中点（钳硬边距），到位后双方都在视口内，且只平移不变焦；
## 场景③：kill cam 演出中（_kill_cam_phase != 0）→ 让行，不启动补间、镜头零位移；
## 场景④：补间飞行中被手动接管 kill —— 等待出口走定时器，协程不挂死，镜头停在接管位。
## 镜头数值 headless 可读（Camera2D position/zoom 是真实属性），轮询而非定帧数：
## headless 帧率不封顶，补间按仿真时长推进，帧数换算不可靠。
## 注：异步函数须在同步上下文裸调（GDScript 4.7 规则：协程内裸调协程 = 运行时错误），
##     故发起聚焦走 _fire_pair_focus 同步助手。

var m
var checks := 0
var failures := 0
const CS := 64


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


func _fire_pair_focus(a: Unit, b: Unit) -> void:
	m.focus_camera_on_pair(a, b)  # 同步上下文裸调：协程自行推进到完


## 单位的屏幕坐标（与 main._focus_camera_on_pos 同口径换算）
func _screen(u: Unit) -> Vector2:
	var vp: Vector2 = m.get_viewport_rect().size
	return (u.position - m.camera.position) * m.camera.zoom + vp / 2.0


func _in_viewport(u: Unit) -> bool:
	var r: Rect2 = Rect2(Vector2.ZERO, m.get_viewport_rect().size)
	return r.grow(1.0).has_point(_screen(u))


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	_check(m.camera != null and m.board != null, "前置：相机与棋盘就绪")
	m._kill_focus_tween()
	m._kill_edge_tween()
	var home: Vector2 = m.camera.position
	var home_zoom: Vector2 = m.camera.zoom
	# ---- 场景①：交战对双方都在安全区内 → no-op（屏内贴身交战不晃屏）----
	# 摆位按当前缩放换算：±半格世界位移恒在安全区内的屏幕偏移
	var a1 := _mk("enemy", "袭击者", Vector2i(6, 5), 1)
	a1.position = m.camera.position + Vector2(-CS, 0) / m.camera.zoom.x
	var t1 := _mk("player", "弓手", Vector2i(6, 6), 1)
	t1.position = m.camera.position + Vector2(CS, 0) / m.camera.zoom.x
	for u: Unit in [a1, t1]:
		m.add_child(u)
	_fire_pair_focus(a1, t1)
	for i: int in 30:
		await process_frame
	_check(m.camera.position.distance_to(home) < 1.0,
		"场景①：安全区内交战对不晃屏（镜头零位移，pos=%s）" % m.camera.position)
	# ---- 场景②：一方在屏外 → 平移到双方中点，到位后双方进视口、只平移不变焦 ----
	var a2 := _mk("enemy", "游寇", Vector2i(0, 0), 1)
	var t2 := _mk("player", "枪兵", Vector2i(1, 0), 1)
	for u: Unit in [a2, t2]:
		m.add_child(u)
	var before: Vector2 = m.camera.position
	_fire_pair_focus(a2, t2)
	_check(m._focus_tween != null and m._focus_tween.is_valid() and m._focus_tween.is_running(),
		"场景②：屏外交战对启动了聚焦补间")
	var arrived := false
	for i: int in 300:
		await process_frame
		if m._focus_tween == null or not m._focus_tween.is_running():
			arrived = true
			break
	_check(arrived, "场景②：聚焦补间自然走完（等待出口不挂死）")
	_check(m.camera.position.distance_to(before) > 100.0,
		"场景②：镜头确实平移（%s → %s）" % [before, m.camera.position])
	_check(m.camera.zoom.distance_to(home_zoom) < 0.01,
		"场景②：pair 聚焦只平移不变焦（zoom=%.3f）" % m.camera.zoom.x)
	_check(_in_viewport(a2) and _in_viewport(t2),
		"场景②：到位后交战双方都在视口内（a=%s b=%s）" % [_screen(a2), _screen(t2)])
	# ---- 场景③：kill cam 演出中让行（守卫在同步段，同帧置位/复位相位，_process 见不到 1）----
	var a3 := _mk("enemy", "刺客", Vector2i(11, 9), 1)
	var t3 := _mk("player", "谋士", Vector2i(10, 9), 1)
	for u: Unit in [a3, t3]:
		m.add_child(u)
	var cam_now: Vector2 = m.camera.position
	m._kill_cam_phase = 1
	_fire_pair_focus(a3, t3)  # 同步段即在守卫处返回：不产生补间、不抵达 await
	m._kill_cam_phase = 0
	_check(m._focus_tween == null or not m._focus_tween.is_running(),
		"场景③：kill cam 相位内让行，不启动聚焦补间")
	_check(m.camera.position.distance_to(cam_now) < 1.0, "场景③：kill cam 相位内镜头零位移")
	# ---- 场景④：补间飞行中被手动接管 kill —— 等待走定时器，协程不挂死 ----
	_fire_pair_focus(a3, t3)
	_check(m._focus_tween != null and m._focus_tween.is_valid() and m._focus_tween.is_running(),
		"场景④前置：屏外交战对聚焦补间飞行中")
	m._kill_focus_tween()  # 立即接管：模拟滚轮/拖拽 kill 飞行中的聚焦补间
	var killed_at: Vector2 = m.camera.position
	for i: int in 60:
		await process_frame
	# 等待出口是定时器而非 tween.finished：能走到这里即未挂死；镜头停在接管位
	_check(m.camera.position.distance_to(killed_at) < 1.0,
		"场景④：补间被 kill 后镜头停在接管位（协程不挂死，pos=%s）" % m.camera.position)
	# ---- 场景⑤：出手推镜进行中落地击杀 → kill cam 并基线接管（推镜让位，不双写相机）----
	var a5 := _mk("enemy", "屠夫", Vector2i(3, 8), 1)
	m.add_child(a5)
	var base_pos: Vector2 = m.camera.position
	var base_zoom: Vector2 = m.camera.zoom
	m._camera_push_toward(a5.position)  # 同步段建推镜基线（模拟 _do_attack 出手推镜）
	_check(not m._push_baseline.is_empty(), "场景⑤前置：推镜基线已建立")
	m._kill_focus(a5)  # 同步段接管：基线并入 kill cam，推镜清空让位
	_check(m._push_baseline.is_empty(), "场景⑤：推镜基线已被 kill cam 吸收（release 将零操作）")
	_check((m._kill_cam_base["pos"] as Vector2).distance_to(base_pos) < 1.0 \
			and (m._kill_cam_base["zoom"] as Vector2).distance_to(base_zoom) < 0.01,
		"场景⑤：kill cam 基线 = 推入前机位（收尾还原它 = 推镜 release 的效果）")
	_check(m._kill_cam_phase == 1, "场景⑤：kill cam 相位机已启动接管")
	m._kill_cam_phase = 0  # 同步复位（同帧无 _process 经过），不拖相位机进后续场景
	print("")
	if failures == 0:
		print("出手聚焦测试：全绿，%d 项通过" % checks)
	else:
		print("出手聚焦测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
