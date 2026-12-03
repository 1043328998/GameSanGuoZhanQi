extends SceneTree
## 技能瞄准态外显回归测试（2026-12-03 操作交互重构）：
## 单位进入"选择技能释放目标"态时，两端外显同步出现——
## 单位侧：选中框转琥珀金 + 头顶悬浮技能徽标（贴图 or emoji 字形回退）；
## 抽屉侧：匹配技能格金色描边选中态（_casting_sid）+ 其余主动格压暗。
## 场景①进入瞄准 → 两端外显出现；场景②右键返回普攻目标模式 → 两端清除；
## 场景③瞄 A 点 B 换瞄 → 外显同步切换；场景④确认施法 → 施法后外显清除（状态回 IDLE）。
## 视觉表现 headless 不可见，此处只锁状态机/数据不变量（与 test_interaction_lock 同口径）。
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_casting_indicators.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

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


## 两端外显统一断言：aiming = 期望是否处于瞄准态；sid = 期望瞄准技能 id
func _expect_indicators(u: Unit, aiming: bool, sid: String, label: String) -> void:
	_check(u._casting == aiming, label + "：单位瞄准态 = %s" % aiming)
	var amber := Color(1.0, 0.78, 0.30)
	_check(u._border_segs[0].color == (amber if aiming else u._border_base),
		label + "：选中框%s" % ("转琥珀金" if aiming else "回队伍色"))
	_check(u._cast_badge.visible == (aiming and u._cast_badge.get_child_count() > 0),
		label + "：头顶徽标显隐")
	var sp = m.hud.info_window.skill_panel
	_check(sp._casting_sid == sid, label + "：抽屉 _casting_sid = '%s'" % sid)
	var dimmed := 0
	var live_cells := 0
	for cell: Control in sp._active_grid.get_children():
		if not is_instance_valid(cell) or cell.is_queued_for_deletion():
			continue   # open_unit 重建期旧单元本帧即释放，不参与断言
		live_cells += 1
		if cell.modulate.a < 1.0:
			dimmed += 1
	var expect_dimmed: int = (live_cells - 1) if aiming else 0
	_check(dimmed == expect_dimmed, label + "：其余主动格压暗 %d/%d" % [dimmed, expect_dimmed])


func _run() -> void:
	# 钉死启动关（同 test_interaction_lock 口径），解除 busy 冻结
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 合成单位：术士（火计 = 单体敌伤，icon=🔥 走字形回退）+ 高血靶子（防致死触发重载）
	var atk := _mk("player", "术士", Vector2i(4, 4), 1)
	var tgt := _mk("enemy", "靶子", Vector2i(0, 6), 1)
	for u: Unit in [atk, tgt]:
		m.add_child(u)
	var roster: Array[Unit] = [atk, tgt]
	m.units = roster
	m.targeting.units = roster
	atk.hp = 30
	atk.max_hp = 30
	atk.mp = 10
	atk.max_mp = 10
	atk.atk = 12
	atk.skills = ["fire_plan", "lie_zhen"]   # 抽屉技能格数据源（压暗/描边断言需要 ≥2 格）
	tgt.hp = 30
	tgt.max_hp = 30
	tgt.def = 0
	var fire: Dictionary = m.skill_defs.get("fire_plan", {})
	var liezhen: Dictionary = m.skill_defs.get("lie_zhen", {})
	_check(not fire.is_empty() and str(fire.get("id", "")) == "fire_plan", "数据：火计定义就位")
	_check(not liezhen.is_empty() and str(liezhen.get("id", "")) == "lie_zhen", "数据：列阵定义就位")
	m._select_unit(atk)
	m.hud.view_unit_info(atk)   # 升起抽屉（技能格存在才有描边可断言）
	await process_frame

	# ---- 场景①：进入瞄准（火计 = unit_enemy）→ 两端外显出现 ----
	m._start_skill_targeting(fire)
	_check(m.state == Main.State.TARGETING and m.targeting_mode == "skill_dmg",
		"场景①：状态 TARGETING/skill_dmg")
	_expect_indicators(atk, true, "fire_plan", "场景①")

	# ---- 场景②：右键返回普攻目标模式 → 外显清除 ----
	m._on_right_click()
	_check(m.state == Main.State.TARGETING and m.targeting_mode == "attack",
		"场景②：退回普攻目标模式")
	_expect_indicators(atk, false, "", "场景②")

	# ---- 场景③：瞄 A（火计）后点 B（列阵 = self 纯 buff 技）→ 换瞄同步切换 ----
	m._start_skill_targeting(fire)
	m._start_skill_targeting(liezhen)
	_check(m.targeting_mode == "skill_aoe_self", "场景③：列阵瞄准态（skill_aoe_self）")
	_expect_indicators(atk, true, "lie_zhen", "场景③")

	# ---- 场景④：确认施法 → busy 演出后状态回 IDLE、外显清除 ----
	m._cast_skill(atk, liezhen, null)
	for i: int in 60:  # 留足演出窗口（施法动画 + 事件 drain）
		await process_frame
	_check(m.state == Main.State.IDLE, "场景④：施法后回 IDLE")
	_expect_indicators(atk, false, "", "场景④")
	_check(atk.moved, "场景④：施法走行动结束收尾（moved 置位）")

	# ---- 守卫口径：冷却中点击不进入瞄准态（外显不出现）----
	m._select_unit(atk)
	m.hud.view_unit_info(atk)
	await process_frame
	m._on_drawer_skill_clicked(liezhen)   # 列阵已进冷却：守卫拦截
	_check(m.targeting_mode != "skill_aoe_self" or int(atk.cooldowns.get("lie_zhen", 0)) == 0,
		"守卫：冷却中点击不进瞄准态")
	_expect_indicators(atk, false, "", "守卫")

	print(" checks=%d failures=%d" % [checks, failures])
	quit(1 if failures > 0 else 0)
