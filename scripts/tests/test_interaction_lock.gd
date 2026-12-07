extends SceneTree
## 交互改版回归测试（2026-11-09 两段式确认 + 范围血条预览，设计文档：战斗交互-伤害预览状态机设计文档.md）：
## 场景①单体普攻两段式：click1 锁定（预告出；镜头不动）→ 点地面撤锁（预告收；镜头仍不动）→
##         再锁定 → click2 确认（结算，目标掉血、状态回 IDLE）；
## 场景②范围技：_aoe_bar_preview 注入"结算后血条"（失血段 + 确定击杀红×），中央弹窗不弹出，清空后归位。
## 场景③攻击锁定（伤害预告挂出）/技能锁定中点技能 = 改变策略：中断当前锁定换用目标技能
##         （旧锁与旧预告进场即清，单位落位/移动草稿不动；换技能后首点目标 = 技能 click1 预告，不跳过结算）。
## 镜头口径（2026-12-01 双击攻击）：锁定/撤锁/确认全程零位移——click1 推走镜头会让双击第二击落空，
## 原"锁定转向/撤锁回拉/确认推镜"断言反转为主动断言"镜头保持不动"。视觉表现 headless 不可见，此处只锁逻辑不变量。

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
	var tgt := _mk("enemy", "目标", Vector2i(0, 6), 1)  # 屏幕安全区外：历史上锁定会转向，现口径全程不动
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
	# click1 = 锁定：预告面板出；镜头保持不动（2026-12-01 双击攻击口径——移镜会把双击第二击晃空）
	_click_world(tgt.position)
	for i: int in 40:  # 等满原补间窗口（0.2~0.45s），确认无任何镜头补间被启动
		await process_frame
	_check(m._locked_target == tgt, "click1：目标已锁定")
	_check(m.forecast.panel.visible, "click1：伤害预告面板显示")
	_check(m.camera.position == cam_before, "click1：镜头保持不动（%s）" % m.camera.position)
	# 点地面 = 撤锁：预告收；镜头仍不动（无"回拉"——锁定本就不移镜）
	var ground := Vector2(2 * CS + CS / 2.0, 2 * CS + CS / 2.0)  # (2,2) 空格
	_click_world(ground)
	for i: int in 60:  # 留足原回拉+边缘弹回两级补间的窗口，断言期间无任何补间运行
		await process_frame
	_check(m._locked_target == null, "点地面：锁定已撤")
	_check(not m.forecast.panel.visible, "点地面：预告已收起")
	_check(not m._camera_tween_running(), "点地面：无镜头补间在运行")
	_check(m.camera.position == cam_before, "点地面：镜头仍保持不动（%s）" % m.camera.position)
	# 再次 click1 锁定，然后 click2 确认：直接结算（无推镜）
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
	# ---- 场景③：攻击锁定中点技能 = 中断攻击选中，换用目标技能（2026-12-04 实报修复）----
	# 实报链路：攻击两段式 click1 锁定（预告挂出）→ 点技能 → 旧 _locked_target 与普攻预告残留，
	# 点同一目标跳过技能预告直接结算 / 点空格被"撤锁"分支吃掉。修复 = _start_skill_targeting
	# 进场先 _unlock_target；此处经真实入口 _on_drawer_skill_clicked 驱动（守卫链同生产）
	m._reset_interaction()
	tgt.hp = 30
	tgt.position = Vector2(4 * CS + CS / 2.0, 6 * CS + CS / 2.0)  # 挪进火计射程 2 内
	m.units = roster
	m.targeting.units = roster
	atk.moved = false
	atk.mp = 10
	m.selected = atk
	m.targeting_mode = "attack"
	m.targeting_range = atk.range
	m.active_skill = {}
	m.attackable = {}
	for f: Vector2i in tgt.footprint_cells():
		m.attackable[f] = tgt
	m._set_state(Main.State.TARGETING)
	_click_world(tgt.position)  # click1 = 普攻锁定（预告挂出）
	await process_frame
	_check(m._locked_target == tgt, "③ 前置：普攻锁定")
	_check(m.forecast.panel.visible, "③ 前置：普攻预告显示")
	var atk_pos_before: Vector2 = atk.position
	var fire: Dictionary = m.skill_defs.get("fire_plan", {})
	_check(not fire.is_empty(), "③ 前置：火计定义就位")
	m._on_drawer_skill_clicked(fire)  # 点技能 = 改变策略
	_check(m._locked_target == null, "③ 点技能：攻击锁定已撤")
	_check(not m.forecast.panel.visible, "③ 点技能：普攻预告已收起")
	_check(m.targeting_mode == "skill_dmg" and str(m.active_skill.get("id")) == "fire_plan",
		"③ 点技能：进入目标技能瞄准态")
	_check(m.state == Main.State.TARGETING, "③ 点技能：保持 TARGETING")
	_check(atk.position == atk_pos_before, "③ 点技能：单位不动（换策略 ≠ 取消行动）")
	# 换技能后点同一敌人 = 技能 click1（出技能预告），不是旧锁比对跳过预告直接结算
	_click_world(tgt.position)
	await process_frame
	_check(tgt.hp == 30, "③ 换技能后首点：未结算（无跳过预告直接施法）")
	_check(m._locked_target == tgt and m.forecast.panel.visible, "③ 换技能后首点：技能预告锁定")
	# 技能锁定中点另一技能 = 同样中断旧锁换用目标技能
	var liezhen: Dictionary = m.skill_defs.get("lie_zhen", {})
	_check(not liezhen.is_empty(), "③ 前置：列阵定义就位")
	m._on_drawer_skill_clicked(liezhen)
	_check(m._locked_target == null, "③ 技能锁定中点另一技能：旧锁已撤")
	_check(not m.forecast.panel.visible, "③ 技能锁定中点另一技能：旧预告已收起")
	_check(m.targeting_mode == "skill_aoe_self" and str(m.active_skill.get("id")) == "lie_zhen",
		"③ 技能锁定中点另一技能：换用目标技能")
	print("")
	if failures == 0:
		print("交互改版测试：全绿，%d 项通过" % checks)
	else:
		print("交互改版测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
