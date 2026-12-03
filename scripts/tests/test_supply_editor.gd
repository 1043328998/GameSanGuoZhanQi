extends SceneTree
## 辎重编辑器测试（2026-11-29 批次 + 辎重画布批次）：
##   场景① LevelData 辎重 API：启用/停用（段落盘）/ 标量与 per_turn/respawn 读写 /
##          支援点增删（界内+去重）/ 占领点增删与字段 / 全局技能增删与字段
##   场景② roundtrip：配置落盘 → 读回归一（坐标 int 化、去重、语义保留）
##   场景③ 画布 supply 模式：左键发 supply_cell_clicked（接辎重区拾格）；界外不发射；不串 events/deploy
##   场景④ LevelData 移动 API（move_supply_*）：成功/占用格拒绝/界外/越下标/原地（自身豁免）
##   场景⑤ 辎重区拾格状态机：＋添加放置态连放 / 行内 📍 单次移动 / 取消 / 重复格拒绝提示
##
## 运行：
##   godot --headless --path D:\game-01 -s res://scripts/tests/test_supply_editor.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const LevelCanvas = preload("res://addons/level_editor/level_canvas.gd")
const SupplySection = preload("res://addons/level_editor/supply_section.gd")
const TMP := "res://data/levels/_tmp_supply_editor_test.json"
const TMP_SCENE := "res://assets/scenes/_tmp_supply_editor_test_scene.json"

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _run() -> void:
	_test_supply_api()
	_test_roundtrip()
	_test_supply_moves()
	await _test_canvas_supply_mode()
	await _test_supply_section_ui()
	print("辎重编辑器测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)


# ============================================================================
# 场景① LevelData 辎重 API
# ============================================================================

func _test_supply_api() -> void:
	var d = LevelData.create_split("_tmp_supply_api", 16, 12)
	_check(not d.supply_enabled(), "① 新建关无 supply 段")

	# 启用 = 写入在役基线
	d.set_supply_enabled(true)
	_check(d.supply_enabled(), "① 启用段落盘")
	var sup: Dictionary = d.doc["supply"]
	_check(int(sup.get("start", 0)) == 5 and int(sup.get("cap", 0)) == 99
		and int(sup.get("turn_income", 0)) == 2 and int(sup.get("deploy_cost", 0)) == 6,
		"① 默认基线 start5/cap99/income2/cost6")
	_check(int((sup.get("per_turn", {}) as Dictionary).get("reinforce", -1)) == 0
		and int((sup.get("per_turn", {}) as Dictionary).get("skill", -1)) == 1,
		"① 默认 per_turn reinforce0/skill1")
	_check(bool((sup.get("respawn", {}) as Dictionary).get("enabled", false)),
		"① 默认复阵开启")

	# 标量 / per_turn / respawn 读写
	d.set_supply_scalar("start", 7)
	d.set_supply_per_turn("skill", 2)
	d.set_supply_respawn_enabled(false)
	d.set_supply_respawn_int("cost", 9)
	_check(d.get_supply_scalar("start") == 7, "① 标量 start 读写")
	_check(d.get_supply_per_turn("skill") == 2, "① per_turn.skill 读写")
	_check(not d.get_supply_respawn_enabled() and d.get_supply_respawn_int("cost") == 9,
		"① 复阵 enabled/cost 读写")
	d.set_supply_scalar("start", -3)
	_check(d.get_supply_scalar("start") == 0, "① 负值钳 0")

	# 支援点：添加 / 去重 / 界外
	_check(d.add_supply_deploy_point(Vector2i(9, 11)), "① 支援点添加")
	_check(not d.add_supply_deploy_point(Vector2i(9, 11)), "① 支援点去重")
	_check(not d.add_supply_deploy_point(Vector2i(99, 0)), "① 支援点界外拒绝")
	_check(d.get_supply_deploy_points().size() == 1, "① 支援点计数 1")
	d.remove_supply_deploy_point_at(0)
	_check(d.get_supply_deploy_points().is_empty(), "① 支援点删除")

	# 占领点：添加 / 去重 / 字段
	var entry: Variant = d.add_supply_point(Vector2i(8, 9))
	_check(entry != null, "① 占领点添加")
	_check(d.add_supply_point(Vector2i(8, 9)) == null, "① 占领点去重")
	d.set_supply_point_int(0, "income", 4)
	d.set_supply_point_int(0, "once_bonus", 6)
	var pts: Array = d.get_supply_points()
	_check(pts.size() == 1 and int((pts[0] as Dictionary).get("income", 0)) == 4
		and int((pts[0] as Dictionary).get("once_bonus", 0)) == 6, "① 占领点字段读写")
	d.remove_supply_point_at(0)
	_check(d.get_supply_points().is_empty(), "① 占领点删除")

	# 全局技能：模板添加 / 字段 / 删除（effects 原样保留）
	var tpl := {"cost": 4, "effects": [{"func": "heal", "power": 12}],
		"id": "field_medic", "name": "战场急救", "target": "unit"}
	d.add_supply_skill(tpl)
	d.set_supply_skill_field(0, "cost", 5)
	d.set_supply_skill_field(0, "name", "急救改")
	var sk: Array = d.get_supply_skills()
	_check(sk.size() == 1 and int((sk[0] as Dictionary).get("cost", 0)) == 5
		and str((sk[0] as Dictionary).get("name", "")) == "急救改", "① 技能字段读写")
	_check(((sk[0] as Dictionary).get("effects", []) as Array).size() == 1, "① 技能 effects 保留")
	d.remove_supply_skill_at(0)
	_check(d.get_supply_skills().is_empty(), "① 技能删除")

	# 停用 = 摘段
	d.set_supply_enabled(false)
	_check(not d.supply_enabled() and not d.doc.has("supply"), "① 停用摘段（JSON 不留 supply 键）")
	_check(d.get_supply_scalar("start", -1) == -1, "① 无段读缺省 fallback")


# ============================================================================
# 场景② roundtrip（落盘 → 读回归一）
# ============================================================================

func _test_roundtrip() -> void:
	var d = LevelData.create_split("_tmp_supply_rt", 16, 12)
	d.set_level_name("辎重测试关")
	d.set_supply_enabled(true)
	d.set_supply_scalar("start", 8)
	d.add_supply_deploy_point(Vector2i(1, 10))
	d.add_supply_deploy_point(Vector2i(9, 11))
	d.add_supply_point(Vector2i(8, 9))
	d.set_supply_point_int(0, "income", 3)
	var tpl := {"cost": 8, "effects": [{"buff": "weaken", "func": "apply_buff",
		"to": "aoe_foes", "turns": 2}], "id": "miasma", "name": "瘴气打击",
		"radius": 1, "range": 3, "target": "cell", "team_filter": "foe"}
	d.add_supply_skill(tpl)
	_check(d.save_to_file(TMP), "② 保存（含 supply 段）")

	var d2 = LevelData.load_from_file(TMP)
	_check(d2 != null and d2.supply_enabled(), "② 读回有 supply 段")
	_check(d2.get_supply_scalar("start") == 8, "② 标量语义保留")
	_check(d2.get_supply_deploy_points().size() == 2, "② 支援点 2 条保留")
	var pts: Array = d2.get_supply_points()
	_check(pts.size() == 1 and int((pts[0] as Dictionary).get("income", 0)) == 3,
		"② 占领点语义保留")
	# 读回归一：坐标 int 化（0.0 浮点陷阱 #26 修复验证）
	var sk: Array = d2.get_supply_skills()
	_check(sk.size() == 1 and str((sk[0] as Dictionary).get("id", "")) == "miasma",
		"② 技能段保留")

	# 手写浮点脏数据 → 读回 int 化
	var f := FileAccess.open(TMP, FileAccess.READ)
	var text := f.get_as_text()
	f.close()
	text = text.replace('"x": 8', '"x": 8.0').replace('"income": 3', '"income": 3.0')
	var fw := FileAccess.open(TMP, FileAccess.WRITE)
	fw.store_string(text)
	fw.close()
	var d3 = LevelData.load_from_file(TMP)
	var pts3: Array = d3.get_supply_points()
	_check(typeof((pts3[0] as Dictionary)["x"]) == TYPE_INT
		and typeof((pts3[0] as Dictionary)["income"]) == TYPE_INT,
		"② 读回归一：坐标/数值 int 化")

	DirAccess.remove_absolute(TMP)
	if FileAccess.file_exists(TMP_SCENE):
		DirAccess.remove_absolute(TMP_SCENE)


# ============================================================================
# 场景③ 画布 supply 模式（左键发 supply_cell_clicked）
# ============================================================================

func _test_canvas_supply_mode() -> void:
	var d = LevelData.create_split("_tmp_supply_canvas", 12, 10)
	d.set_supply_enabled(true)
	d.add_supply_deploy_point(Vector2i(3, 2))
	d.add_supply_point(Vector2i(5, 5))
	var cv: Control = LevelCanvas.new()
	cv.data = d
	cv.editor_mode = "supply"
	root.add_child(cv)
	await process_frame
	await process_frame
	var got_ev: Array = []
	var got_dep: Array = []
	var got_sup: Array = []
	cv.event_cell_clicked.connect(func(c: Vector2i) -> void: got_ev.append(c))
	cv.deploy_click_requested.connect(func(c: Vector2i) -> void: got_dep.append(c))
	cv.supply_cell_clicked.connect(func(c: Vector2i) -> void: got_sup.append(c))
	var pos: Vector2 = cv.pan + Vector2(3 * 40 + 20, 2 * 40 + 20)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = pos
	cv._gui_input(ev)
	_check(got_sup.size() == 1 and got_sup[0] == Vector2i(3, 2),
		"③ supply 模式左键发 supply_cell_clicked")
	_check(got_ev.is_empty() and got_dep.is_empty(),
		"③ supply 模式左键不串 events/deploy 信号")
	var ev2 := InputEventMouseButton.new()
	ev2.button_index = MOUSE_BUTTON_LEFT
	ev2.pressed = true
	ev2.position = Vector2(-50, -50)  # 明确格线外（pan 起点左上之外）
	cv._gui_input(ev2)
	_check(got_sup.size() == 1, "③ 界外点击不发射")
	# 2026-11-30 营帐实体批次：画布营帐格 = 支援∪占领并集去重（与运行时 grid_board 同步口径同源）
	var tent_cells: Array = cv._supply_tent_cells(d.get_supply_deploy_points(), d.get_supply_points())
	tent_cells.sort()
	_check(tent_cells == [Vector2i(3, 2), Vector2i(5, 5)], "③ 画布营帐格 = 支援∪占领并集")
	d.add_supply_deploy_point(Vector2i(5, 5))  # 与占领点 (5,5) 同格（跨类型重叠不拦）
	var tent_cells2: Array = cv._supply_tent_cells(d.get_supply_deploy_points(), d.get_supply_points())
	tent_cells2.sort()
	_check(tent_cells2 == [Vector2i(3, 2), Vector2i(5, 5)], "③ 画布营帐格同格去重（(5,5) 恰 1 座）")
	cv.queue_free()


# ============================================================================
# 场景④ LevelData 移动 API（move_supply_*）
# ============================================================================

func _test_supply_moves() -> void:
	var d = LevelData.create_split("_tmp_supply_moves", 16, 12)
	d.set_supply_enabled(true)
	_check(not d.move_supply_deploy_point(0, Vector2i(1, 1)), "④ 无支援点移动拒绝")
	d.add_supply_deploy_point(Vector2i(2, 10))
	d.add_supply_deploy_point(Vector2i(5, 10))
	_check(d.move_supply_deploy_point(0, Vector2i(3, 9)), "④ 支援点移动成功")
	_check((d.get_supply_deploy_points()[0] as Array) == [3, 9], "④ 支援点新坐标")
	_check(not d.move_supply_deploy_point(0, Vector2i(5, 10)), "④ 支援点移到占用格拒绝")
	_check(not d.move_supply_deploy_point(0, Vector2i(99, 0)), "④ 支援点界外拒绝")
	_check(not d.move_supply_deploy_point(5, Vector2i(1, 1)), "④ 支援点越下标拒绝")
	_check(d.move_supply_deploy_point(0, Vector2i(3, 9)), "④ 支援点原地移动（自身豁免）")

	d.add_supply_point(Vector2i(4, 4))
	d.add_supply_point(Vector2i(6, 6))
	_check(d.move_supply_point(0, Vector2i(5, 5)), "④ 占领点移动成功")
	var p0: Dictionary = d.get_supply_points()[0]
	_check(int(p0.get("x")) == 5 and int(p0.get("y")) == 5, "④ 占领点新坐标")
	_check(int(p0.get("income", 0)) == 2 and int(p0.get("once_bonus", 0)) == 3,
		"④ 占领点移动保留产出/首占字段")
	_check(not d.move_supply_point(0, Vector2i(6, 6)), "④ 占领点移到占用格拒绝")
	_check(not d.move_supply_point(0, Vector2i(-1, 0)), "④ 占领点界外拒绝")


# ============================================================================
# 场景⑤ 辎重区拾格状态机（SupplySection）
# ============================================================================

func _test_supply_section_ui() -> void:
	var d = LevelData.create_split("_tmp_supply_ui", 16, 12)
	d.set_supply_enabled(true)
	var msgs: Array = []
	var dirty := [0]
	var sec := SupplySection.new()
	sec.setup(func() -> Dictionary: return d.doc,
		func() -> RefCounted: return d,
		func() -> void: dirty[0] += 1,
		func(t: String) -> void: msgs.append(t))
	root.add_child(sec)
	await process_frame
	await process_frame
	sec.refresh()

	_check(not sec.is_picking(), "⑤ 初始无拾格态")
	_check(not sec.apply_cell_pick(Vector2i(1, 1)), "⑤ 无拾格态 apply 返回 false")

	# dp_add 放置态：连点连续放；重复格提示不增点
	sec._on_add_deploy_point()
	_check(sec.is_picking(), "⑤ ＋添加进入放置态")
	_check(sec.apply_cell_pick(Vector2i(3, 8)), "⑤ 放置态点击被消费")
	_check(sec.is_picking(), "⑤ 放置态点击后保持")
	_check(d.get_supply_deploy_points().size() == 1
		and (d.get_supply_deploy_points()[0] as Array) == [3, 8], "⑤ 支援点落点写入")
	_check(sec.apply_cell_pick(Vector2i(3, 8)), "⑤ 重复格点击仍被消费（提示换格）")
	_check(d.get_supply_deploy_points().size() == 1, "⑤ 重复格不增点")
	sec.apply_cell_pick(Vector2i(4, 8))
	_check(d.get_supply_deploy_points().size() == 2, "⑤ 放置态连放第二点")
	sec.cancel_pick()
	_check(not sec.is_picking(), "⑤ cancel 退出放置态")
	_check(not sec.apply_cell_pick(Vector2i(9, 9)), "⑤ 退出后 apply 返回 false")

	# dp_move：行内 📍 单次移动（行 children：# / sx / sy / 📍 / ✕）
	(sec._dp_list.get_child(0).get_child(3) as Button).pressed.emit()
	_check(sec.is_picking(), "⑤ 📍 进入移动拾格态")
	_check(sec.apply_cell_pick(Vector2i(6, 9)), "⑤ 移动点击被消费")
	_check(not sec.is_picking(), "⑤ 移动后退出拾格态")
	_check((d.get_supply_deploy_points()[0] as Array) == [6, 9], "⑤ 支援点 #0 移动生效")
	# 移动到既有 #1 格 → 拒绝且坐标不动（rebuild 后需重取行）
	(sec._dp_list.get_child(1).get_child(3) as Button).pressed.emit()
	sec.apply_cell_pick(Vector2i(6, 9))
	_check((d.get_supply_deploy_points()[1] as Array) == [4, 8], "⑤ 移动到占用格被拒绝")

	# pt_add / pt_move（children：# / sx / sy / 产出l / inc / 首占l / once / 📍 / ✕）
	sec._on_add_point()
	sec.apply_cell_pick(Vector2i(8, 4))
	sec.apply_cell_pick(Vector2i(9, 4))
	_check(d.get_supply_points().size() == 2, "⑤ 占领点连放两点")
	_check(dirty[0] > 0, "⑤ 放置/移动均落账 dirty")
	(sec._pt_list.get_child(0).get_child(7) as Button).pressed.emit()
	sec.apply_cell_pick(Vector2i(2, 2))
	var pt0: Dictionary = d.get_supply_points()[0]
	_check(int(pt0.get("x")) == 2 and int(pt0.get("y")) == 2, "⑤ 占领点 #0 移动生效")
	sec.queue_free()
	await process_frame
