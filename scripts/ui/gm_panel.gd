class_name GMPanel
extends Node
## GM 调试面板（P 开关，原 F9 与编辑器快捷键冲突）：选关重开 + 战场临时加角色。
## 面板挂独立 CanvasLayer（可交互）；数据全部经 main 引用读写，出生校验复用 Rules.birth_valid，
## 单位生成走 main.gm_spawn_unit（与 _build_world 同一套职业公式/被动/贴图回退链）。
## 临时加入的单位只进内存不进关卡 JSON——重开关卡即还原。

var main: Main
var placing := false          # 点棋盘放置模式：下一次棋盘左键落子，右键取消
var killing := false          # 点棋盘击杀模式：下一次棋盘左键无条件致死该格单位，右键取消

var ui_layer: CanvasLayer
var panel: PanelContainer
var level_option: OptionButton
var class_option: OptionButton
var team_option: OptionButton
var level_spin: SpinBox
var msg_label: Label
var place_button: Button
var kill_button: Button

var _level_paths: Array[String] = []
var _class_ids: Array[String] = []
var switch_button: Button       # 「切换关卡」按钮：标签随下拉选择动态显示目标关卡
const TEAMS: Array[String] = ["player", "enemy"]


func build() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.layer = 5  # 压在 HUD（默认层）之上
	main.add_child(ui_layer)

	panel = PanelContainer.new()
	panel.position = Vector2(20, 267)  # 左列按钮（结束回合/保存/读取）之下
	panel.custom_minimum_size = Vector2(393, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.10, 0.12, 0.10, 0.92)
	style.content_margin_left = 17
	style.content_margin_right = 17
	style.content_margin_top = 13
	style.content_margin_bottom = 13
	panel.add_theme_stylebox_override("panel", style)
	UITheme.apply_chrome(panel)
	panel.visible = false
	ui_layer.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 7)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "GM 面板（P）"
	title.add_theme_font_size_override("font_size", UITheme.SPX(15))
	vbox.add_child(title)

	# ---- 选关 ----
	var sec1 := Label.new()
	sec1.text = "— 选关（重开战场） —"
	sec1.add_theme_font_size_override("font_size", UITheme.SPX(12))
	sec1.add_theme_color_override("font_color", Color(0.7, 0.75, 0.7))
	vbox.add_child(sec1)

	level_option = OptionButton.new()
	_level_paths.assign(main.catalog.load_campaign())  # 无类型 Array → Array[String] 需显式转换
	for p: String in _level_paths:
		level_option.add_item(p.get_file().get_basename())
	# 初始选中推迟到 level_path 确定后由 main 调 sync_level_selection（build 时 level_path 尚为空）
	level_option.item_selected.connect(func(_i):
		_refresh_switch_label())
	vbox.add_child(level_option)

	switch_button = Button.new()
	switch_button.text = "切换关卡"
	switch_button.pressed.connect(_on_switch_level)
	vbox.add_child(switch_button)

	# ---- 战场加角色 ----
	var sec2 := Label.new()
	sec2.text = "— 战场临时加角色 —"
	sec2.add_theme_font_size_override("font_size", UITheme.SPX(12))
	sec2.add_theme_color_override("font_color", Color(0.7, 0.75, 0.7))
	vbox.add_child(sec2)

	class_option = OptionButton.new()
	_class_ids.clear()
	for cid: String in main.class_defs.keys():  # 字典保序 = classes.json 顺序
		_class_ids.append(cid)
		class_option.add_item("%s（%s）" % [str(main.class_defs[cid].get("name", cid)), cid])
	vbox.add_child(class_option)

	team_option = OptionButton.new()
	team_option.add_item("我方 player")
	team_option.add_item("敌方 enemy")
	vbox.add_child(team_option)

	var lv_row := HBoxContainer.new()
	var lv_cap := Label.new()
	lv_cap.text = "等级"
	lv_row.add_child(lv_cap)
	level_spin = SpinBox.new()
	level_spin.min_value = 1
	level_spin.max_value = 20
	level_spin.value = 1
	level_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lv_row.add_child(level_spin)
	vbox.add_child(lv_row)

	place_button = Button.new()
	place_button.text = "点棋盘放置"
	place_button.pressed.connect(_on_place_click)
	vbox.add_child(place_button)

	var auto_button := Button.new()
	auto_button.text = "自动找空位放置"
	auto_button.pressed.connect(_on_place_auto)
	vbox.add_child(auto_button)

	# ---- 击杀调试 ----
	var sec_kill := Label.new()
	sec_kill.text = "— 击杀调试 —"
	sec_kill.add_theme_font_size_override("font_size", UITheme.SPX(12))
	sec_kill.add_theme_color_override("font_color", Color(0.7, 0.75, 0.7))
	vbox.add_child(sec_kill)

	kill_button = Button.new()
	kill_button.text = "点棋盘击杀"
	kill_button.pressed.connect(_on_kill_click)
	vbox.add_child(kill_button)

	# ---- 辎重系统（批次① GM 调试） ----
	var sec3 := Label.new()
	sec3.text = "— 辎重系统 —"
	sec3.add_theme_font_size_override("font_size", UITheme.SPX(12))
	sec3.add_theme_color_override("font_color", Color(0.7, 0.75, 0.7))
	vbox.add_child(sec3)

	var supply_add := Button.new()
	supply_add.text = "辎重 +100"
	supply_add.pressed.connect(_on_supply_add)
	vbox.add_child(supply_add)

	var supply_force := Button.new()
	supply_force.text = "强制开启辎重（默认配置）"
	supply_force.pressed.connect(_on_supply_force)
	vbox.add_child(supply_force)

	msg_label = Label.new()
	msg_label.text = ""
	msg_label.add_theme_font_size_override("font_size", UITheme.SPX(12))
	msg_label.add_theme_color_override("font_color", Color(0.75, 0.9, 0.75))
	msg_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(msg_label)


func toggle() -> void:
	panel.visible = not panel.visible
	if not panel.visible:
		cancel_placing()
		cancel_killing()


## 选中项与当前关卡同步 + 按钮标签刷新（main 在 level_path 确定后调用；
## 同时供下拉选择变化时联动，避免"选的就是当前关却看起来像没反应"）
func sync_level_selection() -> void:
	var cur := _level_paths.find(main.level_path)
	if cur >= 0:
		level_option.select(cur)
	_refresh_switch_label()


## 切换按钮标签 = 明确显示目标关卡；选中当前关时给出"已在当前关卡"反馈
func _refresh_switch_label() -> void:
	if switch_button == null or level_option.selected < 0:
		return
	var target := _level_paths[level_option.selected]
	if target == main.level_path:
		switch_button.text = "已在当前关卡（重开）"
	else:
		switch_button.text = "切换到 %s" % target.get_file().get_basename()


## GM 放置模式的棋盘左键入口（main._handle_left_click 分派进来）：
## 取鼠标所在格落子（界外点击保持放置模式等待）
func place_at_mouse() -> void:
	var cell: Vector2i = main.board.world_to_grid(main.get_global_mouse_position())
	if not main.board.is_in_bounds(cell):
		return
	spawn_at(cell)


## GM 击杀模式的棋盘左键入口（main._handle_left_click 分派进来）：
## 取鼠标所在格上的单位无条件致死（空格/界外点击保持击杀模式等待并提示）
func kill_at_mouse() -> void:
	if not _spawn_guard():
		cancel_killing()
		return
	var cell: Vector2i = main.board.world_to_grid(main.get_global_mouse_position())
	if not main.board.is_in_bounds(cell):
		return
	var u: Unit = Rules.unit_at(cell, main.units)
	if u == null or u.dying:
		_message("(%d,%d) 上没有可击杀的单位" % [cell.x, cell.y])
		return
	var uname := u.unit_name
	if await main.gm_kill_unit_at(cell):
		cancel_killing()
		_message("已击杀 %s @(%d,%d)" % [uname, cell.x, cell.y])


## 退出放置模式（右键取消 / 关面板时调用）
func cancel_placing() -> void:
	placing = false
	if place_button != null:
		place_button.text = "点棋盘放置"


## 退出击杀模式（右键取消 / 关面板时调用）
func cancel_killing() -> void:
	killing = false
	if kill_button != null:
		kill_button.text = "点棋盘击杀"


func _message(text: String) -> void:
	msg_label.text = text


func _on_supply_add() -> void:
	if main.supply == null:
		_message("本关无辎重系统（关卡 JSON 无 supply 段）")
		return
	main.supply.add_supply(100)
	_message("辎重 +100 → 当前 %d" % main.supply.value)


## 强制开启：无 supply 段旧关按默认配置（setup 归一缺省值）临时建系统，体验/调试用；
## 重开战场即还原（配置真相源仍是关卡 JSON）
func _on_supply_force() -> void:
	if main.supply != null:
		_message("辎重系统已开启")
		return
	main.supply = SupplySystem.new()
	main.add_child(main.supply)
	main.supply.setup({})
	_message("已按默认配置强制开启辎重系统（重开战场失效）")


func _on_switch_level() -> void:
	if _level_paths.is_empty():
		return
	Main.pending_level_path = _level_paths[level_option.selected]
	# 延迟一帧再重载：OptionButton 选择事件仍在分派中，立即重载会在事件尾段
	# 报 "!is_inside_tree()"（与读档两处同因）
	get_tree().reload_current_scene.call_deferred()


## "点棋盘放置"：进入/退出放置模式，真正落子经 place_at_mouse → spawn_at
func _on_place_click() -> void:
	if not _spawn_guard():
		return
	placing = not placing
	place_button.text = "取消放置" if placing else "点棋盘放置"
	if placing:
		cancel_killing()
	_message("点击棋盘空格放置，右键取消" if placing else "")


## "点棋盘击杀"：进入/退出击杀模式，真正落刀经 kill_at_mouse → main.gm_kill_unit_at
func _on_kill_click() -> void:
	if not _spawn_guard():
		return
	killing = not killing
	kill_button.text = "取消击杀" if killing else "点棋盘击杀"
	if killing:
		cancel_placing()
		_message("点击棋盘上的单位直接击杀，右键取消")
	else:
		_message("")


## 自动找空位：行优先扫描第一个 1×1 合法出生格
func _on_place_auto() -> void:
	if not _spawn_guard():
		return
	for y: int in main.board.grid_height:
		for x: int in main.board.grid_width:
			var cell := Vector2i(x, y)
			if Rules.birth_valid(cell, 1, main.board, main.units):
				spawn_at(cell)
				return
	_message("没有合法空位")


## 在指定格生成单位（出生校验在 main._spawn_unit 内做，失败返回 null 并提示）
func spawn_at(cell: Vector2i) -> void:
	if not _spawn_guard():
		return
	var cid := _class_ids[class_option.selected]
	var cdef: Dictionary = main.class_defs[cid]
	var udata := {
		"team": TEAMS[team_option.selected],
		"name": str(cdef.get("name", cid)),
		"class": cid,
		"level": int(level_spin.value),
		"x": cell.x,
		"y": cell.y,
	}
	var u := main.gm_spawn_unit(udata)
	if u == null:
		_message("(%d,%d) 出生点非法：界内/可通过/无占用" % [cell.x, cell.y])
		return
	cancel_placing()
	_message("已加入 %s Lv.%d @(%d,%d)" % [u.cls_name, u.level, cell.x, cell.y])


## 终局/未建世界时禁止生成
func _spawn_guard() -> bool:
	if main.board == null:
		_message("战场尚未构建")
		return false
	if main.game_manager != null and main.game_manager.game_over:
		_message("终局后不可加入")
		return false
	return true
