extends SceneTree
## 临时冒烟测试（2026-11-20 被动行走天赋库改造；2026-11-21 天赋/被动分归属改造数据源改 u.passives）：
## SkillPanel.open_unit 被动行渲染验证。
## 运行：godot --headless --script res://tools/test_passive_row.gd
## 用真实 ability-db/talents.json 驱动，断言被动 frame 单元数量/铭牌/tooltip 数据；
## 分归属口径：本行只收 u.passives（后天被动技能），u.talents（固有天赋）一律不进本行（归中区圆环）。

var _failures := 0


func _assert(cond: bool, msg: String) -> void:
	if cond:
		print("  ok: ", msg)
	else:
		_failures += 1
		printerr("  FAIL: ", msg)


func _initialize() -> void:
	await _run()
	quit(0 if _failures == 0 else 1)


func _run() -> void:
	var main := Main.new()
	var td := TextDB.new()
	td.load_texts()
	main.text_db = td
	# 真实天赋目录（id -> 条目）
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://ability-db/talents.json"))
	for e: Variant in parsed:
		main.talent_defs[e["id"]] = e
	# 空技能目录即可：本测试只验被动行，主动 none 文案路径顺带覆盖
	main.skill_defs = {}

	var u := Unit.new()
	u.skills = []
	u.passives = {"guard": 1, "cavalry_hunter": 2, "arcane_insight": 1}

	var panel := SkillPanel.new()
	panel.main = main
	panel.icon_db = IconDB.new()
	var host := Control.new()
	root.add_child(host)
	panel.build(host)
	panel.open_unit(u)
	# queue_free 的清理在帧末结算：真实运行每帧必跑，headless 测试手动推一帧再计数
	await process_frame
	await process_frame

	# 1) 被动单元数 = 被动技能数（3），溢出/空文案逻辑另测
	_assert(panel._passive_box.get_child_count() == 3,
		"被动单元数 = %d（期望 3）" % panel._passive_box.get_child_count())
	_assert(panel._passive_empty.visible == false, "非空时隐藏「无被动」占位")

	# 2) 铭牌/悬停数据：rank 2 带罗马后缀，desc 已做 {key} 参数填充
	var names_found := []
	for cell: Control in panel._passive_box.get_children():
		names_found.append(str(cell.get_meta("tip_title")))
		print("    cell tip: ", cell.get_meta("tip_title"), " | lines=", cell.get_meta("tip_lines"))
	_assert("guard" in names_found or "护卫" in names_found, "含护卫（guard）")
	_assert(names_found.any(func(n): return "Ⅱ" in n), "rank2 被动带罗马数字后缀: %s" % str(names_found))

	# 2b) 1.3× 尺寸与行宽：被动单元宽 120，4 个直显总宽 ≤ 右区净宽 587.6
	var pcell: Control = panel._passive_box.get_child(0)
	_assert(int(pcell.custom_minimum_size.x) == 120, "被动单元宽 120（实际 %d）" % int(pcell.custom_minimum_size.x))
	_assert(int(pcell.custom_minimum_size.y) == 97, "被动单元高 97（实际 %d）" % int(pcell.custom_minimum_size.y))

	# 3) 空被动单位 → 显示「无被动」
	var u2 := Unit.new()
	u2.skills = []
	u2.passives = {}
	panel.open_unit(u2)
	await process_frame
	await process_frame
	_assert(panel._passive_box.get_child_count() == 0, "空被动 → 0 单元")
	_assert(panel._passive_empty.visible == true, "空被动 → 「无被动」占位可见")
	_assert(panel._active_empty.visible == true, "空技能 → 「无主动」占位可见")

	# 3b) 分归属回归（2026-11-21 用户反馈场景）：只有固有天赋（无视防御）的单位，被动行不得显示天赋
	var u_talent_only := Unit.new()
	u_talent_only.skills = []
	u_talent_only.talents = {"arcane_insight": 1}
	panel.open_unit(u_talent_only)
	await process_frame
	await process_frame
	_assert(panel._passive_box.get_child_count() == 0,
		"仅固有天赋（无视防御）→ 被动行 0 单元（天赋归中区圆环）")
	_assert(panel._passive_empty.visible == true, "仅固有天赋 → 「无被动」占位可见")

	# 4) 溢出：6 个被动 → 4 直显 + 「+2」（1.5× 后 PASSIVE_MAX 5→4）
	var u3 := Unit.new()
	u3.skills = []
	u3.passives = {"guard": 1, "cavalry_hunter": 1, "arcane_insight": 1,
		"spear_forest": 1, "raid_rush": 1, "jie_sha": 1}
	panel.open_unit(u3)
	await process_frame
	await process_frame
	_assert(panel._passive_box.get_child_count() == 5, "溢出 → 4 直显 + 1 溢出格 = %d" % panel._passive_box.get_child_count())
	var last: Control = panel._passive_box.get_child(4)
	_assert(str(last.get_meta("tip_title")) == td.plain("drawer.skill.section.passive"),
		"溢出格 tooltip 标题 = 被动节标题")

	if _failures == 0:
		print("PASSIVE ROW SMOKE: ALL PASS")
	else:
		printerr("PASSIVE ROW SMOKE: %d FAILURES" % _failures)
