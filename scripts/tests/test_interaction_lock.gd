extends SceneTree
## 交互改版回归测试（2026-11-09 两段式确认 + 范围血条预览，设计文档：战斗交互-伤害预览状态机设计文档.md）：
## 场景①单体普攻两段式：click1 锁定（预告出 + 镜头转向目标）→ 点地面撤锁（预告收 + 镜头回拉）→
##         再锁定 → click2 确认（推镜 + 结算，目标掉血、状态回 IDLE）；
## 场景②范围技：_aoe_bar_preview 注入"结算后血条"（失血段 + 确定击杀红×），中央弹窗不弹出，清空后归位。
## 视觉表现（推镜/闪烁）headless 不可见，此处只锁逻辑不变量。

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


func _click_world(world: Vector2) -> void:
	# 屏幕坐标 = 画布变换 × 世界坐标（与 main._handle_left_click 的逆变换对消，精确落格）
	m._handle_left_click(m.get_canvas_transform() * world)


func _run() -> void:
	# 钉死启动关（同 test_ai_turn 口径，Battle0001 无布阵段，deploy 守卫直接跳过），
	# 解除 busy 冻结（本套件用合成单位驱动交互，与关卡阵容无关）
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# ---- 场景①：单体普攻两段式确认 ----
	var atk := _mk("player", "剑客", Vector2i(4, 4), 1)
	var tgt := _mk("enemy", "目标", Vector2i(0, 6), 1)  # 屏幕安全区外：锁定应触发镜头转向
	for u: Unit in [atk, tgt]:
		m.add_child(u)
	var roster: Array[Unit] = [atk, tgt]
	m.units = roster
	m.targeting.units = roster
	atk.hp = 30
	atk.max_hp = 30
	atk.atk = 12
	tgt.hp = 30
	tgt.max_hp = 30  # 高于一次伤害上限：不致死，避免胜负判定触发场景重载挂死测试
	tgt.def = 0
	m.selected = atk
	m.targeting_mode = "attack"
	m.targeting_range = atk.range
	m.attackable = {}
	for f: Vector2i in tgt.footprint_cells():
		m.attackable[f] = tgt
	m._set_state(Main.State.TARGETING)
	var cam_before: Vector2 = m.camera.position
	# click1 = 锁定：预告面板出 + 镜头转向目标
	_click_world(tgt.position)
	for i: int in 40:  # 等镜头补间（0.2~0.45s）滑完再断言
		await process_frame
	_check(m._locked_target == tgt, "click1：目标已锁定")
	_check(m.forecast.panel.visible, "click1：伤害预告面板显示")
	_check(m.camera.position != cam_before, "click1：镜头转向目标（%s → %s）" % [cam_before, m.camera.position])
	# 点地面 = 撤锁：预告收 + 镜头回拉
	var ground := Vector2(2 * CS + CS / 2.0, 2 * CS + CS / 2.0)  # (2,2) 空格
	_click_world(ground)
	# 等回拉 + 边缘弹回两级补间都落定：focus 补间到位后 _process 下一帧才可能起边缘弹回，
	# 两者间有 1 帧间隙——"无补间"需连续确认且隔一段实时（0.35s > 弹回 0.25s），headless 高帧率下
	# 固定帧数等待不可靠（真实时长不足），用实时定时器兜底
	for i: int in 240:
		await process_frame
		if not m._camera_tween_running():
			await create_timer(0.35).timeout  # SceneTree.create_timer（实时兜底，不随 headless 帧率缩水）
			if not m._camera_tween_running():
				break
	_check(m._locked_target == null, "点地面：锁定已撤")
	_check(not m.forecast.panel.visible, "点地面：预告已收起")
	# 落位 = 施法者位置按硬边界钳制：撤锁走 _focus_camera_on_pos(force=true)，生产口径是
	# 硬边距钳制 + _camera_hold（补间结束后软边距弹回不拖走镜头）——"回拉施法者"的语义 =
	# 镜头明确回到施法者身上（仅硬边距兜底，避免角落单位被拽出边界）。
	# 注：2026-11-28 锚点换 Battle0001（16×10）后旧软边距断言暴露口径差异——大地图缩放下
	# 软/硬钳制对中腹单位恰好同落点，小地图才分叉；断言随生产口径改硬边距。
	var hard: Array = m._camera_edge_limits(Vector2(m.CAMERA_EDGE_HARD_PX, m.CAMERA_EDGE_HARD_PX) / m.camera.zoom)
	var expect_cam: Vector2 = atk.position.clamp(hard[0], hard[1])
	_check(m.camera.position == expect_cam, "点地面：镜头回拉施法者并停稳（%s，期望 %s）" % [m.camera.position, expect_cam])
	# 再次 click1 锁定，然后 click2 确认：推镜 + 结算
	_click_world(tgt.position)
	await process_frame
	_check(m._locked_target == tgt, "再点：重新锁定")
	_click_world(tgt.position)  # click2 = 确认
	await process_frame
	_check(m._locked_target != null or m.state == Main.State.IDLE, "click2：进入结算（锁定或已收尾）")
	var dmg_expect: int = m.resolver.calc_damage(atk, tgt)  # 预览=结算同口径
	for i: int in 180:  # 等演出收尾（正手→反击判定→_finish_action）
		await process_frame
		if m.state == Main.State.IDLE and not m.busy:
			break
	_check(tgt.hp == 30 - dmg_expect, "click2：目标掉血=预估（30→%d，期望 %d）" % [tgt.hp, 30 - dmg_expect])
	_check(m.state == Main.State.IDLE, "click2：状态回 IDLE")
	_check(not m.forecast.panel.visible, "click2：预告已收起")
	# ---- 场景②：范围技血条预览 ----
	m.selected = atk
	m.targeting_mode = "skill_aoe"
	m.active_skill = {
		"id": "smoke_aoe", "name": "烟雾弹",
		"params": {"target": "cell_ground", "range": 3, "mp_cost": 0, "cooldown": 1},
		"gameplay": {"type": "active", "effects": [
			{"func": "aoe_damage", "area": "cross", "area_size": 1, "atk_scale": 1.0, "power": 20}]},
	}
	var victim := _mk("enemy", "波及的", Vector2i(6, 4), 1)
	m.add_child(victim)
	var roster2: Array[Unit] = [atk, tgt, victim]
	m.units = roster2
	m.targeting.units = roster2
	victim.hp = 15
	victim.max_hp = 15
	victim.def = 0
	m._aoe_bar_preview(Vector2i(6, 4))  # 悬停落点：十字中心 = 受害者所在格（伤害 = 12×1.0+20 = 32）
	_check(victim._hp_preview_remain == 0, "aoe：预览剩余血量 = max(0, hp−dmg)（15−32→0，实际 %d）" % [victim._hp_preview_remain])
	_check(victim._hp_preview_lethal and victim._hp_preview_kill.visible, "aoe：确定击杀红×外显")
	_check(not m.forecast.panel.visible, "aoe：中央弹窗不弹出")
	m._aoe_preview_clear()
	_check(victim._hp_preview_remain == -1 and not victim._hp_preview_kill.visible,
		"aoe：清空预览后血条归位")
	# 非致死档：预览剩余 > 0 且无红×
	victim.hp = 40
	victim.max_hp = 40
	m._aoe_bar_preview(Vector2i(6, 4))
	_check(victim._hp_preview_remain == 8 and not victim._hp_preview_kill.visible,
		"aoe：非致死预览（40−32=8，无红×）")
	m._aoe_preview_clear()
	print("")
	if failures == 0:
		print("交互改版测试：全绿，%d 项通过" % checks)
	else:
		print("交互改版测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
