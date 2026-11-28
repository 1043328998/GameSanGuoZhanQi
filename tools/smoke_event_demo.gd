extends SceneTree
## 关卡事件系统 EventDemo001 实关心跳冒烟（2026-11-28 一期，F5 冒烟的 headless 等价）：
## 钉死 EventDemo001（16×10 场景，开局/击杀/次回合 三个事件），快速布阵确认后断言：
##  ①  开局事件（level_start）：双头像对话框播出（模拟点击推进）→ 张奇移动到 (8,3) → 转向 → 尾对话
##  ②  unit_died 事件：直杀张奇（收敛函数口径）→ 特效 + auto 对话播出，once 落账
##  ③  次回合事件（turn_start player turn 2）：弓兵撤退（出列）——经真实敌方回合推进
##  ④  事件期间 busy 冻结、播完还原；对话框不挂起
## 运行：godot --headless --path D:\game-01 -s res://tools/smoke_event_demo.gd
## 退出码 0 = 全绿。

var checks := 0
var failures := 0
var m: Main


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _by_ref(ref: String) -> Unit:
	for u: Unit in m.units:
		if is_instance_valid(u) and u.ref_id == ref:
			return u
	return null


## 等事件队列播完：对话框可见时逐帧模拟点击推进；auto 行由对话框自理
func _wait_events(max_frames := 1200) -> void:
	for i: int in max_frames:
		if m.dialog_box.visible:
			m.dialog_box.advanced.emit()
		await process_frame
		if m.event_runner.is_idle() and not m.busy:
			return


func _count_death_fx() -> int:
	var n := 0
	for c: Node in m.get_children():
		if c is DeathFx:
			n += 1
	return n


func _run() -> void:
	Main.pending_level_path = "res://data/levels/EventDemo001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	_check(m.event_runner != null, "① 装配：runner 随局创建")
	# ---- ① 开局事件：level_start（对话框 → 移动 → 转向 → 尾对话），在 _finish_opening 内 drain ----
	await _wait_events()
	_check(not m.busy, "① 开局事件播完 busy 还原")
	var boss := _by_ref("boss_zhangqi")
	_check(boss != null, "① 张奇在场（ActorID 定位）")
	if boss != null:
		_check(m.board.world_to_grid(boss.position) == Vector2i(8, 3), "① 张奇已移动到 (8,3)")
		_check(boss.facing == Unit.Facing.LEFT, "① 张奇转向 left")
	_check(m.event_runner.fired_list().has("evt_demo_opening"), "① evt_demo_opening once 落账")

	# ---- ② unit_died 事件：直杀张奇（收敛函数口径）→ fx + auto 对话 ----
	# 烟团 0.7s 自毁而 drain 要等 auto 对话（2.4s）——死亡烟团在 _remove_dead 同步落地即数；
	# 事件 fx 的精确格位断言由 test_event_runner 套件负责（auto 0.02 无此窗口问题）
	var fx_n := _count_death_fx()
	boss.hp = 0
	m._remove_dead([boss])
	_check(_count_death_fx() == fx_n + 1, "② 收敛点死亡烟团（%d→%d）" % [fx_n, _count_death_fx()])
	_check(not m.event_runner.is_idle(), "② unit_died 事件入队")
	await m.event_runner.drain()
	_check(m.event_runner.fired_list().has("evt_demo_boss_down"), "② evt_demo_boss_down once 落账（fx+auto 对话已播）")
	_check(not m.busy, "② 播完 busy 还原")

	# ---- ③ 次回合事件（turn_start player turn 2）：弓兵撤退（真实敌方回合推进） ----
	m._do_end_turn()
	await _wait_events(2400)
	_check(m.event_runner.fired_list().has("evt_demo_cleanup"), "③ 次回合事件触发（turn_start player 2）")
	_check(_by_ref("guard_bow") == null, "③ 弓兵已撤退（ActorID 失效）")
	_check(m.units.size() == 2, "③ 撤退出列后剩 2 单位（实际 %d）" % m.units.size())

	print("EventDemo001 冒烟：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)
