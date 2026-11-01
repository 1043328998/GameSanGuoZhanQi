class_name HUD
extends Node
## HUD 门面（P1：组件拆分后的组装层）：顶栏 / 底部信息抽屉 / 指令菜单拆为 TopBar / InfoDrawer /
## CommandMenu 三个自治组件，本类只负责装配 + 对外门面——main / save_system 的全部调用点与
## 拆分前一致（hud.* 方法名、end_turn_button / skill_button / message_label / ui_layer 直通变量），
## 换 UI 结构不改玩法代码。
## 分层（P1 §4.2）：ui_layer = LAYER_HUD(1) 放常驻控件；popup_layer = LAYER_POPUP(2) 放浮层
## （预估面板 / 中央信息 / 图例气泡），杜绝浮层与常驻控件互压。
## 样式一律经 UITheme 取；图标/头像一律经 icon_db 解析（本文件不探盘、不内联样式）。

const INFO_BAR_W := InfoDrawer.INFO_BAR_W
const DRAWER_W := InfoDrawer.DRAWER_W      # re-export：指令菜单底部避让钳制用
const DRAWER_H := InfoDrawer.DRAWER_H

# 语义色 re-export（GM 面板等外部取用保持来源唯一）
const COLOR_BUFF := InfoDrawer.COLOR_BUFF
const COLOR_DEBUFF := InfoDrawer.COLOR_DEBUFF
const COLOR_SKILL := InfoDrawer.COLOR_SKILL
const COLOR_GRAY := InfoDrawer.COLOR_GRAY

# CanvasLayer 分层（P1）：棋盘 0 < HUD 1 < POPUP 2
const LAYER_HUD := 1
const LAYER_POPUP := 2

var main: Main
var icon_db: IconDB  # main 在 build() 前注入；图标/头像解析唯一出口

var ui_layer: CanvasLayer      # LAYER_HUD：顶栏 / 抽屉 / 指令菜单
var popup_layer: CanvasLayer   # LAYER_POPUP：预估面板（main 挂）/ 中央信息 / 图例气泡
var message_label: Label

# 三个自治组件（本体在各自文件）
var top_bar: TopBar
var drawer: InfoDrawer
var command_menu: CommandMenu
var objectives: ObjectiveHud   # 批次④：目标卡 + 开局横幅（game_manager.objectives 展示层）

# 对外直通变量（调用点兼容：main / save_system 直接访问）
var end_turn_button: Button:
	get: return top_bar.end_turn_button
var skill_button: Button:
	get: return command_menu.skill_button
var info_panel: PanelContainer:
	get: return drawer.info_panel

# 图例气泡（P1：首次进入 SELECTED / TARGETING 时一次性提示高亮语义，3s 自动隐去）
var _legend_panel: PanelContainer
var _legend_label: Label
var _legend_timer: SceneTreeTimer


func build() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.layer = LAYER_HUD
	main.add_child(ui_layer)
	popup_layer = CanvasLayer.new()
	popup_layer.layer = LAYER_POPUP
	main.add_child(popup_layer)

	top_bar = TopBar.new()
	top_bar.main = main
	top_bar.build(ui_layer)

	drawer = InfoDrawer.new()
	drawer.main = main
	drawer.icon_db = icon_db
	drawer.build(ui_layer)

	command_menu = CommandMenu.new()
	command_menu.main = main
	command_menu.icon_db = icon_db
	command_menu.build(ui_layer)

	# 关卡目标卡 + 开局横幅（批次④）：HUD 层，目标数据读 game_manager.objectives
	objectives = ObjectiveHud.new()
	objectives.main = main
	objectives.build(ui_layer)

	# 屏幕中央信息（胜利/失败/错误）：浮层，压过一切 HUD 元素
	message_label = Label.new()
	message_label.add_theme_font_size_override("font_size", UITheme.SPX(40))
	message_label.set_anchors_preset(Control.PRESET_CENTER)
	message_label.offset_left = -233
	message_label.offset_top = -67
	message_label.offset_right = 367
	message_label.offset_bottom = 67
	message_label.visible = false
	message_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	popup_layer.add_child(message_label)

	# 图例气泡（浮层，右下贴抽屉上方）：默认隐藏，show_legend 驱动
	_legend_panel = PanelContainer.new()
	_legend_panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_legend_panel.offset_left = -500
	_legend_panel.offset_right = -27
	_legend_panel.offset_top = -DRAWER_H - UITheme.SPX(44)
	_legend_panel.offset_bottom = -DRAWER_H - UITheme.SPX(12)
	_legend_panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	_legend_panel.visible = false
	_legend_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend_label = Label.new()
	_legend_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	_legend_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	_legend_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend_panel.add_child(_legend_label)
	popup_layer.add_child(_legend_panel)


# ---------------- 门面：全部直通/委托，调用点与拆分前一致 ----------------

## 顶部提示追加段统一入口（save_system 与 main 调用）
func compose_hint(extra: String) -> void:
	top_bar.compose_hint(extra)


## 上下文提示统一出口（main._set_state 每次状态切换调用）
func refresh_hint() -> void:
	top_bar.refresh_hint()


## 回合指示统一出口（目标卡回合行同步刷新）
func refresh_turn_label() -> void:
	top_bar.refresh_turn_label()
	if objectives != null:
		objectives.refresh()


## 保存项禁用开关（敌人回合 / 终局禁用）
func set_save_enabled(on: bool) -> void:
	top_bar.set_save_enabled(on)


## 读取项禁用开关
func set_load_enabled(on: bool) -> void:
	top_bar.set_load_enabled(on)


## 屏幕中央显示错误信息（关卡加载失败等）
func show_error(text: String) -> void:
	if message_label == null:
		return
	message_label.text = text
	message_label.modulate = Color(1.0, 0.35, 0.3)
	message_label.visible = true


## 查看单位信息（白框归属管理）
func view_unit_info(u: Unit) -> void:
	drawer.view_unit_info(u)


## 收起底部抽屉（点空地/取消选中时）
func hide_info_panel() -> void:
	drawer.hide_info_panel()


## 若底部抽屉正在显示该单位，则刷新其 HP/状态
func refresh_panel_if_showing(u: Unit) -> void:
	drawer.refresh_panel_if_showing(u)


## 更新底部抽屉（全量重建可变内容）
func update_info_panel(u: Unit) -> void:
	drawer.update_info_panel(u)


## 切换指令菜单内容：command = 攻击/技能/待机；skill = 每技能一行 + 返回
func switch_menu_content(mode: String) -> void:
	command_menu.switch_content(mode)


## 弹出指令菜单（跟随单位屏幕坐标，钳制窗口内；抽屉升起时底部避让）
func show_command_menu() -> void:
	command_menu.show(drawer.info_panel.visible)


func hide_command_menu() -> void:
	command_menu.hide()


# ---------------- 图例气泡（P1：高亮语义一次性提示） ----------------

## 显示图例气泡 3 秒后自动隐去；连续调用只保留最后一次（状态切换快速翻页不叠泡）
func show_legend(text: String) -> void:
	if _legend_panel == null:
		return
	_legend_label.text = text
	_legend_panel.visible = true
	if _legend_timer != null:
		_legend_timer.timeout.disconnect(_on_legend_timeout)
	_legend_timer = main.get_tree().create_timer(3.0)
	_legend_timer.timeout.connect(_on_legend_timeout)


func _on_legend_timeout() -> void:
	if _legend_panel != null:
		_legend_panel.visible = false
