class_name HUD
extends Node
## HUD 门面（P1：组件拆分后的组装层）：顶栏 / 指令菜单 / 目标卡拆为 TopBar / CommandMenu /
## ObjectiveHud 自治组件，角色信息三区（InfoDrawer / CharacterStatusPanel / SkillPanel）归
## CharacterInfoWindow 自治——本类只负责装配 + 对外门面：main / save_system 的全部调用点与
## 拆分前一致（hud.* 方法名、end_turn_button / skill_button / message_label / ui_layer 直通变量），
## 换 UI 结构不改玩法代码。
## 分层（P1 §4.2）：ui_layer = LAYER_HUD(1) 放常驻控件；popup_layer = LAYER_POPUP(2) 放浮层
## （预估面板 / 中央信息 / 图例气泡 / 角色信息窗口 / tooltip 层），杜绝互压。
## 角色信息抽屉（2026-11-02 定版，用户口径：逻辑上一个界面、单底板横条）：底板 equipment_panel
## （顶部标题带放单位名）│ 左区 InfoDrawer（头像/职业/血蓝经验）│ 中区 CharacterStatusPanel
## （五维/天赋/Buff 信息栏）│ 右区 SkillPanel（主动/被动 frame 图标阵）——统一由 CharacterInfoWindow 开关/
## 绑定单位/管白框。
## 样式一律经 UITheme 取；图标/头像一律经 icon_db 解析（本文件不探盘、不内联样式）。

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

var ui_layer: CanvasLayer      # LAYER_HUD：顶栏 / 指令菜单 / 目标卡
var popup_layer: CanvasLayer   # LAYER_POPUP：预估面板（main 挂）/ 中央信息 / 图例气泡 / 角色信息窗口 / tooltip 层
var message_label: Label
var back_select_button: Button  # 终局「返回选关」出口（星级系统批次；胜利局隐藏，败局显示）

# 三个自治组件（本体在各自文件）
var top_bar: TopBar
var command_menu: CommandMenu
var objectives: ObjectiveHud   # 批次④：目标卡 + 开局横幅（game_manager.objectives 展示层）

# 角色信息窗口（三区拼合单窗口：左区 drawer / 中区 char_panel / 右区 skill_panel 归其自治）+ 悬停 tooltip 层
var info_window: CharacterInfoWindow
var tip_layer: TipLayer

# 对外直通变量（调用点兼容：main / save_system 直接访问）
var end_turn_button: Button:
	get: return top_bar.end_turn_button
var skill_button: Button:
	get: return command_menu.skill_button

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

	# 悬停 tooltip 层最先创建（command_menu 等 build 期即绑悬停；z_index 置顶不受创建顺序影响）
	tip_layer = TipLayer.new()
	tip_layer.build(popup_layer)

	top_bar = TopBar.new()
	top_bar.main = main
	top_bar.build(ui_layer)

	command_menu = CommandMenu.new()
	command_menu.main = main
	command_menu.icon_db = icon_db
	command_menu.build(ui_layer)

	# 回合计数 + 回合弹板 + 胜负条件窗口 + 开局横幅（批次④ → 2026-11-25 布局重构）：
	# 计数在 ui 层正上方；弹板/窗口/横幅在 popup 层（浮于 HUD 之上，不挡棋盘操作）
	objectives = ObjectiveHud.new()
	objectives.main = main
	objectives.build(ui_layer, popup_layer)

	# 角色信息窗口（左/中/右三区拼合，底板各用各的 UI 资源；开关与白框归本窗口自治）
	info_window = CharacterInfoWindow.new()
	info_window.main = main
	info_window.icon_db = icon_db
	info_window.build(popup_layer)
	# 恢复上次保存的抽屉尺度（ui_settings.json；F6 切换时持久化，无效值回退 100%）
	if main.saver != null:
		var saved_scale := float(main.saver.read_ui_settings().get("drawer_scale", 1.0))
		if saved_scale >= CharacterInfoWindow.SCALE_MIN:
			info_window.apply_scale(saved_scale)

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

	# 终局「返回选关」按钮（星级系统批次）：败局信息条下方常驻出口，胜利局自动返回不显示；
	# 点击经 main.return_to_level_select 换场景（场景切换归 main，HUD 不持场景逻辑）
	back_select_button = Button.new()
	back_select_button.text = main.text_db.plain("ui.main.back_select")
	back_select_button.set_anchors_preset(Control.PRESET_CENTER)
	back_select_button.offset_left = -UITheme.SPX(90)
	back_select_button.offset_top = UITheme.SPX(96)
	back_select_button.offset_right = UITheme.SPX(90)
	back_select_button.offset_bottom = UITheme.SPX(146)
	var back_styles := UITheme.secondary_button_styles()
	for style_key: String in back_styles:
		back_select_button.add_theme_stylebox_override(style_key, back_styles[style_key])
	back_select_button.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	back_select_button.visible = false
	back_select_button.pressed.connect(main.return_to_level_select)
	popup_layer.add_child(back_select_button)

	# 图例气泡（浮层，右下贴底边）：默认隐藏，show_legend 驱动
	_legend_panel = PanelContainer.new()
	_legend_panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_legend_panel.offset_left = -500
	_legend_panel.offset_right = -27
	_legend_panel.offset_top = -UITheme.SPX(56)
	_legend_panel.offset_bottom = -UITheme.SPX(24)
	_legend_panel.add_theme_stylebox_override("panel", UITheme.chrome_panel_style("quest_item_bar"))
	UITheme.apply_chrome(_legend_panel)
	_legend_panel.visible = false
	_legend_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend_label = Label.new()
	_legend_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	_legend_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	_legend_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend_panel.add_child(_legend_label)
	popup_layer.add_child(_legend_panel)


# ---------------- 门面：全部直通/委托，调用点与拆分前一致 ----------------

## 打开角色信息窗口（兼容出口：旧 [角色属性] 按钮 / 外部调用点同名委托）
func show_character_status(u: Unit) -> void:
	if info_window != null and u != null and is_instance_valid(u):
		info_window.open(u)


## 打开角色信息窗口（兼容出口：旧 [技能] 按钮 / 外部调用点同名委托）
func show_skill_panel(u: Unit) -> void:
	if info_window != null and u != null and is_instance_valid(u):
		info_window.open(u)


## 顶部提示追加段统一入口（save_system 与 main 调用）
func compose_hint(extra: String) -> void:
	top_bar.compose_hint(extra)


## 上下文提示统一出口（main._set_state 每次状态切换调用）
func refresh_hint() -> void:
	top_bar.refresh_hint()


## 回合指示统一出口（2026-11-08：回合行已整合进目标卡首行，统一由目标卡刷新）
func refresh_turn_label() -> void:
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


## 终局「返回选关」按钮显隐（星级系统批次）：败局由 main._finish_game 打开；
## 重开/读档场景重载后按钮随新实例重建，默认隐藏
func show_back_select(on: bool) -> void:
	if back_select_button != null:
		back_select_button.visible = on


## 查看单位信息：角色信息窗口整体升起并绑定该单位（白框归属在窗口内统一管理）
func view_unit_info(u: Unit) -> void:
	if info_window != null:
		info_window.open(u)


## 收起角色信息窗口（点空地/取消选中时）：整体收起 + 清白框
func hide_info_panel() -> void:
	if info_window != null:
		info_window.close_window()


## 窗口打开中且正显示该单位 → 三区内容同刷（HP 变化/行动完毕等出口）
func refresh_panel_if_showing(u: Unit) -> void:
	if info_window != null:
		info_window.refresh(u)


## 窗口打开中且正显示该单位 → 三区内容同刷（选中态变化出口，语义同 refresh_panel_if_showing）
func update_info_panel(u: Unit) -> void:
	if info_window != null:
		info_window.refresh(u)


## 切换指令菜单内容：command = 攻击/技能/待机；skill = 每技能一行 + 返回
func switch_menu_content(mode: String) -> void:
	command_menu.switch_content(mode)


## 弹出指令菜单（跟随单位屏幕坐标，钳制窗口内；抽屉升起时底部避让）
func show_command_menu() -> void:
	command_menu.show(info_window != null and info_window.window.visible)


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
