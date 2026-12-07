extends SceneTree
## 上阵/布阵相位集成测试（2026-11-19 拖拽改版批次，方案见 docs/上阵与布阵阶段方案.md）：
## 临时关卡（camera + deploy 段：1 绑定槽强制上阵 + 3 自由槽 cap=2）→ 启动 Main 真实通路：
## ① 初始视角中心 = camera 格子坐标换算的世界像素
## ② 绑定槽强制上阵：单位入场、朝向 = 槽位 dir（up）
## ③ 自由槽 → 布阵相位接管：busy 冻结、保存被拒（守卫不写文件）
## ④ 拖拽交互：拖角色到格子 = 上阵（战场即时生成预览单位：序列帧/贴图 + 血条）、达上限拖角色
##    到空槽拒绝、达上限拖角色到已占槽 = 替换（被替换者回池、人数不变）、拖场上单位换位/交换、
##    原地轻点看详情、拖回棋盘外取消上阵
## ④b 详情卡补全（2026-11-28）：点敌人 = 详情卡切单位视图（松键路由 on_canvas_click，再点收起）、
##    角色/单位视图的技能天赋描述【/攻击N%/】实化（预览单位/职业预览属性两口径）
## ④c 已上阵表现（2026-12-05）：头像压暗 + 「已上阵」角标（未上阵无角标）
## ④d 双击（2026-12-05）：单击松手武装 300ms 窗口——双击未上阵角色 = 快速上阵（达上限拒绝并提示）、
##    双击已上阵角色/场上单位 = 下阵；双击动作消费后窗口关闭
## ⑤ 快速布阵（无记忆 → 职业多样性自动选将 + 按槽位序落位）
## ⑥ 确认：单位生成（朝向 = 槽位 dir）、相位收起、busy 恢复；布阵记忆已写入 savegame
## ⑦ 记忆还原：新面板按记忆 start → 场上摆放与确认前一致
## （savegame.json 全程备份/恢复，不污染真实进度）
##
## 运行：D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_deploy_phase.gd

const LEVEL := "res://data/levels/_tmp_deploy_phase_level.json"
const SCENE := "res://assets/scenes/_tmp_deploy_phase_scene.json"

var m
var checks := 0
var failures := 0
var _save_backup: Variant = null  # null = 测试前无存档文件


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
	# 临时场景 + 关卡（camera + deploy 段）。
	# 场景取 40×30（大于 headless 视口）：否则地图比屏幕小，镜头钳制恒压回中心，视角坐标无法断言
	var f := FileAccess.open(SCENE, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "deploy_test_scene", "grid_width": 40, "grid_height": 44,
		"cell_size": 64, "terrains": {}}))
	f.close()
	f = FileAccess.open(LEVEL, FileAccess.WRITE)
	f.store_string(JSON.stringify({
		"name": "deploy_test",
		"scenes": [SCENE],
		"camera": {"cx": 18, "cy": 18},
		"deploy": {"cap": 2, "roster": [], "slots": [
			{"x": 2, "y": 2, "dir": "up", "character": "chr_imperial_guard"},
			{"x": 4, "y": 6, "dir": "left"},
			{"x": 5, "y": 6, "dir": "left"},
			{"x": 6, "y": 6, "dir": "left"}]},
		"units": [{"character": "chr_lancer", "team": "enemy", "x": 8, "y": 1, "size": 1}],
		"objectives": {"victory": "歼灭所有敌人", "defeat": "我方全灭", "turn_limit": 0, "must_survive": []},
	}))
	f.close()
	# savegame.json 备份（布阵记忆写入测试会动真实进度容器）；
	# 开局清零：本测试钉「无记忆 → 空场」起点，残留记忆（崩溃中止的历史运行）会污染断言
	if FileAccess.file_exists(SaveSystem.SAVE_PATH):
		_save_backup = FileAccess.get_file_as_string(SaveSystem.SAVE_PATH)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.SAVE_PATH))
	Main.pending_level_path = LEVEL
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	# ① 初始视角：camera (18,18) → 世界像素中心 (18*64+32, 18*64+32)，
	# 位置 = 格子换算 + _clamp_camera_to_map 钳制（钳制是 apply_level_camera 的既定契约）。
	# 第二条断言钉死"期望点落在钳制区间内"——环境视口异常导致轴坍缩时第一条会空过，
	# 此处显式报错而不是 silently pass
	m.camera.zoom = Vector2(1, 1)
	m.apply_level_camera({"camera": {"cx": 18, "cy": 18}, "cell_size": 64})
	var expected_cam := Vector2(18 * 64 + 32, 18 * 64 + 32)
	var lim: Array = m._camera_edge_limits(Vector2.ZERO)
	var clamped_cam: Vector2 = expected_cam.clamp(lim[0], lim[1])
	_check(m.camera.position == clamped_cam,
		"初始视角中心 = camera 格子坐标换算 + 边缘钳制（pos=%s）" % str(m.camera.position))
	_check(clamped_cam == expected_cam, "测试前提：期望点在钳制区间内（断言非空过）")
	# ② 强制上阵：绑定槽 chr_imperial_guard 已入场，朝向 up（Facing.UP = 0）
	var bound := _find_unit("chr_imperial_guard")
	_check(bound != null and bound.team == "player" and bound.anchor_cell() == Vector2i(2, 2),
		"绑定槽强制上阵入场（chr_imperial_guard @ (2,2) player）")
	_check(bound != null and bound.facing == Unit.Facing.UP, "强制上阵朝向 = 槽位 dir up")
	# ③ 布阵相位接管
	_check(m.deploy_panel != null and m.busy, "有自由槽 → 布阵相位接管（busy 冻结）")
	if m.deploy_panel == null:
		_cleanup()
		_finish()
		return
	var dp: DeployPanel = m.deploy_panel
	_check(dp._cap == 2 and dp._slots.size() == 3, "生效上限 = cap 2（≤自由槽 3 取小）")
	_check(dp._bound == ["chr_imperial_guard"], "强制上阵名单传入（锁定位）")
	# 保存守卫：相位内 save_game 直接拒绝（不写文件）
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.slot_path(7)))
	m.saver.save_game(7)
	_check(not FileAccess.file_exists(SaveSystem.slot_path(7)), "布阵相位内保存被拒（守卫不写文件）")
	# ④ 拖拽交互
	var pool_ids: Array = []
	for rid: String in dp._roster:
		if rid != "chr_imperial_guard" and not pool_ids.has(rid):
			pool_ids.append(rid)
	var r0 := str(pool_ids[0])
	var r1 := str(pool_ids[1])
	var r2 := str(pool_ids[2])
	_check(not dp.drag_begin("chr_imperial_guard"), "强制上阵角色 drag_begin 拒绝")
	dp.drag_begin(r0)
	dp.drag_end(Vector2i(4, 6))
	_check(dp._assign == {0: r0}, "拖角色到自由槽 = 上阵")
	_check(dp._previews.has(r0) and is_instance_valid(dp._previews[r0]) \
		and (dp._previews[r0] as Unit).anchor_cell() == Vector2i(4, 6),
		"上阵后战场即时生成预览单位（角色造型落位 (4,6)）")
	_check((dp._previews[r0] as Unit).facing == Unit.Facing.LEFT, "预览单位朝向 = 槽位 dir left")
	dp.drag_begin(r1)
	dp.drag_end(Vector2i(5, 6))
	_check(dp._assign == {0: r0, 1: r1}, "拖第二名角色上阵")
	_check(dp._count.text.contains("2/2"), "计数标签 = 已上阵 2/2")
	# 达上限替换路径（2026-11-21 改版）：上限不拦截拖拽，落点裁决——空槽拒绝、已占槽替换
	_check(dp.drag_begin(r2), "达 cap 后角色池角色仍可拖起（上限不拦截拖拽）")
	dp.drag_end(Vector2i(6, 6))
	_check(dp._assign == {0: r0, 1: r1}, "达 cap 拖角色放空槽 = 上限拒绝，摆放不变")
	dp.drag_begin(r2)
	dp.drag_end(Vector2i(4, 6))
	_check(dp._assign == {0: r2, 1: r1}, "达 cap 拖角色到已占槽 = 替换")
	_check(dp._count.text.contains("2/2"), "替换后人数不变（计数 2/2）")
	_check(not dp._previews.has(r0) and dp._previews.has(r2) \
		and (dp._previews[r2] as Unit).anchor_cell() == Vector2i(4, 6),
		"替换后预览单位换造型（r0 回收，r2 落位 (4,6)）")
	# 相位内左键分流：空地按下 = 走 main 平移路径（拖地图不被屏蔽）；已占槽按下 = 面板接管开拖
	var scr_occupied: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(Vector2i(4, 6))
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = scr_occupied
	m._unhandled_input(press)
	_check(m._left_press_pos == Vector2.ZERO and dp._drag_rid == r2,
		"按在已摆位单位上 = 面板接管开拖（不记录平移起点）")
	dp.drag_end(Vector2i(4, 6))  # 原地松手 = 轻点看详情，摆放不变
	var scr_empty: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(Vector2i(6, 6))
	press.position = scr_empty
	m._unhandled_input(press)
	_check(m._left_press_pos == scr_empty, "按在空地 = 记录平移起点（拖地图可用）")
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = scr_empty + Vector2(Main.LEFT_DRAG_THRESHOLD + 6.0, 0)
	m._unhandled_input(motion)
	_check(m.panning and m._left_panning, "空地按住拖过阈值 = 进入拖拽平移")
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = motion.position
	m._unhandled_input(release)
	_check(not m.panning, "松开左键 = 平移结束")
	# 相位内点敌人查看信息（2026-11-28 详情补全批次）：按下走点选起点记录（面板不接管拖拽），
	# 松键由 main 路由 on_canvas_click → 详情卡切单位视图；再点同一敌人收起
	var enemy: Unit = _find_unit("chr_lancer")
	var scr_enemy: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(Vector2i(8, 1))
	press.position = scr_enemy
	m._unhandled_input(press)
	_check(m._left_press_pos == scr_enemy, "按在敌人上 = 记录点选起点（面板不接管拖拽）")
	release.position = scr_enemy
	m._unhandled_input(release)
	_check(dp._view_unit == enemy and dp._selected == "", "松键点敌人 = 详情卡切单位视图")
	_check(dp._d_name.text == enemy.unit_name and dp._d_sub.text.contains("敌方"),
		"单位视图：名称/敌方签正确（name=%s sub=%s）" % [dp._d_name.text, dp._d_sub.text])
	_check(dp._d_list.get_child_count() > 0, "单位视图：技能/天赋条目列表非空")
	var enemy_desc_filled := false
	for c: Node in dp._d_list.get_children():
		if not (c is Container):
			continue
		for sub: Node in (c as Container).get_children():
			if sub is RichTextLabel and (sub as RichTextLabel).text.contains("【") \
					and not (sub as RichTextLabel).text.contains("【/"):
				enemy_desc_filled = true
	_check(enemy_desc_filled, "单位视图：【/攻击-1/】已按单位实化（对穿描述含【数字】）")
	press.position = scr_enemy
	m._unhandled_input(press)
	release.position = scr_enemy
	m._unhandled_input(release)
	_check(dp._view_unit == null, "再点同一敌人 = 收起单位视图")
	# 角色详情卡补全：技能/天赋逐条「名称+描述」，未摆位用职业预览属性实化【/…/】
	dp._selected = "chr_lancer"
	dp._refresh_detail()
	_check(dp._d_list.get_child_count() > 0, "角色详情卡：技能/天赋条目列表非空")
	var char_desc_filled := false
	for c: Node in dp._d_list.get_children():
		if not (c is Container):
			continue
		for sub: Node in (c as Container).get_children():
			if sub is RichTextLabel and (sub as RichTextLabel).text.contains("【") \
					and not (sub as RichTextLabel).text.contains("【/"):
				char_desc_filled = true
	_check(char_desc_filled, "角色详情卡：【/攻击-1/】已按预览属性实化（无 Unit 上下文口径）")
	dp._selected = ""
	dp._refresh_detail()
	dp.drag_begin(r2)  # 已上阵 → 场上拖拽
	dp.drag_end(Vector2i(6, 6))
	_check(dp._assign == {1: r1, 2: r2}, "拖场上单位到空槽 = 换位")
	_check((dp._previews[r2] as Unit).anchor_cell() == Vector2i(6, 6), "换位后预览单位同步挪位 (6,6)")
	dp.drag_begin(r2)
	dp.drag_end(Vector2i(5, 6))
	_check(dp._assign == {1: r2, 2: r1}, "拖场上单位到已占槽 = 交换位置")
	dp.drag_begin(r1)
	dp.drag_end(Vector2i(6, 6))
	_check(dp._assign == {1: r2, 2: r1} and dp._selected == r1, "原地轻点场上单位 = 看详情，摆放不变")
	dp.drag_begin(r2)
	dp.drag_end(Vector2i(-1, -1))
	_check(dp._assign == {2: r1} and not dp._previews.has(r2), "拖回棋盘外 = 取消上阵（预览回收）")
	dp.drag_begin(r2)
	dp.drag_end(Vector2i(4, 6))
	_check(dp._assign == {0: r2, 2: r1}, "取消后重新拖上阵")
	# ④c 已上阵表现（2026-12-05）：头像压暗 + 「已上阵」角标，未上阵无角标
	var chip_r2 := _chip_for(dp, r2)
	_check(_find_label(chip_r2, dp._t("pool.placed")) != null, "已上阵芯片带「已上阵」角标")
	_check(_chip_tex(chip_r2).modulate.a < 0.9, "已上阵芯片头像压暗")
	_check(_find_label(_chip_for(dp, r0), dp._t("pool.placed")) == null, "未上阵芯片无角标")
	# 点击透传：芯片本体 STOP（吃事件触发 gui_input），全部子控件 IGNORE——
	# 否则落在头像/角标/名字上的左键被子控件吃掉，拖拽/双击像没反应（2026-12-05 实证）
	_check(_chip_clickable(chip_r2) and _chip_clickable(_chip_for(dp, r0)),
		"芯片整片可点（本体 STOP + 子控件全 IGNORE，含已上阵角标条）")
	# ④d 双击（2026-12-05）：单击松手武装 300ms 窗口，窗口内再按同角色 = 双击动作
	# 注意：每次拖拽结束 _refresh_all 都会重建角色池芯片——发射 gui_input 前必须重新取芯片
	# 前置：撤下 r1 腾出空槽（场上剩 r2，cap 2），双击才有落点
	dp.drag_begin(r1)
	dp.drag_end(Vector2i(-1, -1))
	_check(dp._assign == {0: r2}, "前置：撤下 r1 腾出空槽")
	dp.drag_begin(r0)
	dp.drag_end(Vector2i(-1, -1))  # 角色池原地松手 = 看详情 + 武装双击窗口
	_check(dp._selected == r0 and dp._click_armed_rid == r0,
		"角色池单击 = 看详情并武装双击窗口")
	var dbl_press := InputEventMouseButton.new()
	dbl_press.button_index = MOUSE_BUTTON_LEFT
	dbl_press.pressed = true
	_chip_for(dp, r0).gui_input.emit(dbl_press)
	_check(dp._slot_index_of_rid(r0) == 1 and dp._previews.has(r0),
		"双击未上阵角色 = 快速上阵到第一个空槽（预览生成）")
	_check(dp._click_armed_rid == "", "双击动作消费后窗口关闭")
	# 池内双击下阵（已上阵）
	var r0_k := dp._slot_index_of_rid(r0)
	dp.drag_begin(r0)
	dp.drag_end(Vector2i(int(dp._slots[r0_k]["x"]), int(dp._slots[r0_k]["y"])))  # 原地松手 = 看详情 + 武装
	_chip_for(dp, r0).gui_input.emit(dbl_press)
	_check(dp._assign == {0: r2} and not dp._previews.has(r0), "双击已上阵角色 = 下阵（预览回收）")
	# 达上限双击拒绝（拖回 r1 满编 cap 2），不自动替换
	dp.drag_begin(r1)
	dp.drag_end(Vector2i(6, 6))
	_check(dp._assign == {0: r2, 2: r1}, "前置：拖回 r1 满编")
	dp.drag_begin(r0)
	dp.drag_end(Vector2i(-1, -1))
	_chip_for(dp, r0).gui_input.emit(dbl_press)
	_check(not dp._assign.values().has(r0), "达上限双击未上阵角色 = 拒绝不上阵")
	_check(dp._hint.text.contains("上限"), "达上限双击 = 提示已达上限")
	# 场上单位双击下阵（经 main 真实按键路由进面板）
	var scr_r2: Vector2 = m.get_canvas_transform() * m.board.grid_to_world(Vector2i(4, 6))
	var press2 := InputEventMouseButton.new()
	press2.button_index = MOUSE_BUTTON_LEFT
	press2.pressed = true
	press2.position = scr_r2
	m._unhandled_input(press2)  # 按下已占槽 = 面板接管开拖
	_check(dp._drag_rid == r2, "场上单位按下 = 开拖（接管）")
	dp.drag_end(Vector2i(4, 6))  # 原地松手 = 看详情 + 武装
	press2 = InputEventMouseButton.new()
	press2.button_index = MOUSE_BUTTON_LEFT
	press2.pressed = true
	press2.position = scr_r2
	m._unhandled_input(press2)  # 窗口期内再按 = 双击下阵
	_check(not dp._assign.values().has(r2) and not dp._previews.has(r2), "双击场上单位 = 下阵")
	# ⑤ 快速布阵（无记忆 → 自动选将 + 落位）
	dp.quick_deploy()
	_check(dp._assign.size() == 2, "快速布阵：自动选将 2 名并按槽位序落位")
	var all_previewed := true
	for k: int in dp._assign:
		if not dp._previews.has(str(dp._assign[k])):
			all_previewed = false
	_check(all_previewed, "快速布阵：场上单位全部有预览造型")
	# 确认前留档（记忆还原断言用；dp 在确认后被 teardown 释放，先取副本）
	var assign_before: Dictionary = dp._assign.duplicate()
	var placed_before: Array = []
	for k: int in range(dp._slots.size()):
		if assign_before.has(k):
			placed_before.append(str(assign_before[k]))
	var roster_before: Array = dp._roster.duplicate()
	var slots_before: Array = dp._slots.duplicate(true)
	# ⑥ 确认（走真实按钮信号）
	dp._confirm.pressed.emit()
	await process_frame
	_check(m.deploy_panel == null and not m.busy, "确认后相位收起、busy 恢复")
	var mem: Dictionary = m.saver.read_formation_memory(m.level_path)
	_check(mem.get("squad", []) == placed_before, "布阵记忆已写入（squad = 场上已摆角色，槽位序）")
	var mem_ok := true
	for k: Variant in assign_before:
		var s: Dictionary = slots_before[int(k)]
		if str(mem.get("assign", {}).get("%d,%d" % [int(s["x"]), int(s["y"])], "")) != str(assign_before[k]):
			mem_ok = false
	_check(mem_ok, "布阵记忆已写入（assign 格子键对一致）")
	var free_count := 0
	for u: Unit in m.units:
		if u.team == "player" and u.character_id != "chr_imperial_guard":
			free_count += 1
			_check(u.facing == Unit.Facing.LEFT, "自由上阵朝向 = 槽位 dir left（玩家不可改）")
	_check(free_count == 2, "自由上阵单位生成 2 名")
	_check(m.units.size() == 4, "总单位数 = 强制1 + 自由2 + 敌人1")
	# ⑦ 记忆还原：新面板按记忆入场（先撤掉 ⑥ 生成的自由单位，模拟重进关卡的空场——
	# 预览单位出生校验不占已被真单位占据的格子）
	for u: Unit in m.units.duplicate():
		if u.team == "player" and u.character_id != "chr_imperial_guard":
			m.units.erase(u)
			u.queue_free()
	await process_frame
	var dp2 := DeployPanel.new()
	dp2.main = m
	dp2.start(slots_before, 2, roster_before, ["chr_imperial_guard"], mem)
	_check(dp2._assign == assign_before, "记忆还原：场上摆放与确认前一致")
	_check(dp2._previews.size() == assign_before.size(), "记忆还原：预览单位即时再生")
	dp2.teardown()
	_cleanup()
	_finish()


func _find_unit(rid: String) -> Unit:
	for u: Unit in m.units:
		if u.character_id == rid:
			return u
	return null


## 角色池芯片查找：芯片按 _roster 顺序（跳过强制）重建，按下标对应
func _chip_for(dp: DeployPanel, rid: String) -> Control:
	var idx := 0
	for r: Variant in dp._roster:
		if dp._bound.has(str(r)):
			continue
		if str(r) == rid:
			return dp._pool_grid.get_child(idx)
		idx += 1
	return null


## 深度查找首个文本匹配的 Label（「已上阵」角标断言用）
func _find_label(node: Node, text: String) -> Label:
	if node is Label and (node as Label).text == text:
		return node as Label
	for c: Node in node.get_children():
		var found := _find_label(c, text)
		if found != null:
			return found
	return null


## 芯片头像 TextureRect：PanelContainer → VBox → tex_wrap → tex
func _chip_tex(chip: Control) -> TextureRect:
	return (chip.get_child(0) as VBoxContainer).get_child(0).get_child(0) as TextureRect


## 芯片整片可点断言：本体 STOP（吃事件触发 gui_input）+ 所有子孙 IGNORE（不偷点击）
func _chip_clickable(chip: Control) -> bool:
	if chip == null or chip.mouse_filter != Control.MOUSE_FILTER_STOP:
		return false
	return _all_descendants_ignore(chip)


func _all_descendants_ignore(node: Node) -> bool:
	for c: Node in node.get_children():
		if c is Control and (c as Control).mouse_filter == Control.MOUSE_FILTER_STOP:
			return false  # STOP 子控件会吃掉点击：父级 chip.gui_input 收不到
		if not _all_descendants_ignore(c):
			return false
	return true


func _cleanup() -> void:
	m.queue_free()
	await process_frame
	for p: String in [LEVEL, SCENE]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	if FileAccess.file_exists(SaveSystem.slot_path(7)):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.slot_path(7)))
	# 恢复 savegame.json 原状
	if _save_backup != null:
		var f := FileAccess.open(SaveSystem.SAVE_PATH, FileAccess.WRITE)
		f.store_string(_save_backup)
		f.close()
	elif FileAccess.file_exists(SaveSystem.SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.SAVE_PATH))


func _finish() -> void:
	print("上阵/布阵相位测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)
