class_name GMPanel
extends Node
## GM 调试面板（P 开关，原 F9 与编辑器快捷键冲突）：选关重开 + 战场临时加角色。
## 面板挂独立 CanvasLayer（可交互）；数据全部经 main 引用读写，出生校验复用 Rules.birth_valid，
## 单位生成走 main.gm_spawn_unit（与 _build_world 同一套职业公式/被动/贴图回退链）。
## 临时加入的单位只进内存不进关卡 JSON——重开关卡即还原。

var main: Main
var placing := false          # 点棋盘放置模式：下一次棋盘左键落子，右键取消

var ui_layer: CanvasLayer
var panel: PanelContainer
var level_option: OptionButton
var class_option: OptionButton
var team_option: OptionButton
var level_spin: SpinBox
var msg_label: Label
var place_button: Button

var _level_paths: Array[String] = []
var _class_ids: Array[String] = []
var switch_button: Button       # 「切换关卡」按钮：标签随下拉选择动态显示目标关卡
var default_check: CheckButton  # 「默认启动本关」开关：勾选即持久化，下次开局直接进该关
var _gm_default: String = ""    # 已持久化的默认启动关卡路径（build 时装载，开关状态据此联动）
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
		_refresh_switch_label()
		_refresh_default_check())
	vbox.add_child(level_option)

	switch_button = Button.new()
	switch_button.text = "切换关卡"
	switch_button.pressed.connect(_on_switch_level)
	vbox.add_child(switch_button)

	default_check = CheckButton.new()
	default_check.text = "默认启动本关（重启游戏生效）"
	_gm_default = main.saver.read_gm_default_level()  # build 晚于 saver 装配，可直接读
	default_check.toggled.connect(_on_default_toggled)
	vbox.add_child(default_check)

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


## 选中项与当前关卡同步 + 按钮标签刷新（main 在 level_path 确定后调用；
## 同时供下拉选择变化时联动，避免"选的就是当前关却看起来像没反应"）
func sync_level_selection() -> void:
	var cur := _level_paths.find(main.level_path)
	if cur >= 0:
		level_option.select(cur)
	_refresh_switch_label()
	_refresh_default_check()


## 默认启动开关与下拉联动：选中项 = 已持久化的默认关卡才勾选（set_pressed_no_signal 防递归触写）
func _refresh_default_check() -> void:
	if default_check == null or level_option.selected < 0:
		return
	default_check.set_pressed_no_signal(_level_paths[level_option.selected] == _gm_default)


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


## 退出放置模式（右键取消 / 关面板时调用）
func cancel_placing() -> void:
	placing = false
	if place_button != null:
		place_button.text = "点棋盘放置"


func _message(text: String) -> void:
	msg_label.text = text


func _on_switch_level() -> void:
	if _level_paths.is_empty():
		return
	Main.pending_level_path = _level_paths[level_option.selected]
	get_tree().reload_current_scene()


## 默认启动本关开关：勾选 = 持久化当前下拉所选为启动默认关；取消 = 清除设置。
## 优先级低于代码内 LEVEL_PATH 常量覆盖（该常量非空时恒胜）
func _on_default_toggled(on: bool) -> void:
	if _level_paths.is_empty() or level_option.selected < 0:
		return
	if on:
		_gm_default = _level_paths[level_option.selected]
		main.saver.write_gm_default_level(_gm_default)
		_message("已设为默认启动关: " + _gm_default.get_file().get_basename())
	else:
		_gm_default = ""
		main.saver.write_gm_default_level("")
		_message("已清除默认启动关")


## "点棋盘放置"：进入/退出放置模式，真正落子经 place_at_mouse → spawn_at
func _on_place_click() -> void:
	if not _spawn_guard():
		return
	placing = not placing
	place_button.text = "取消放置" if placing else "点棋盘放置"
	_message("点击棋盘空格放置，右键取消" if placing else "")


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
