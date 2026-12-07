class_name TopBar
extends Node
## 顶栏组件（P1：从 hud.gd 拆出）：上下文提示 + 结束回合主按钮 + ⚙ 系统菜单 + 「?」帮助。
## （回合指示 2026-11-08 起整合进 ObjectiveHud 左上角目标卡，不再属于本组件。）
## 全部锚定布局（anchor + offset，不用 position——P1 §4.1 锚点错位修复），窗口任意分辨率/拉伸下不重排错位。
## 上下文提示文案按 main.state 切换；完整操作帮助收进「?」弹层；GM/俯瞰提示属调试段，
## 仅 Ctrl+P 解锁后出现在菜单与帮助内（发布锁定态完全不显示，见 main.debug_unlocked）。
## 文案口径（批次⓪）：本文件全部玩家文本经 main.text_db 查询（key 见 data/texts.json ui.top_bar.*）。

# 行动槽正方形大钮边长（1080p px；用户口径：240 方形大钮、无底图纯文字，层级压过抽屉——hud.LAYER_ACTION）
const ACTION_SIZE := 240

# 上下文提示 key（按 main.state 切换；文案在 texts.json ui.top_bar.hint.*）
const HINT_KEY_IDLE := "ui.top_bar.hint.idle"
const HINT_KEY_SELECTED := "ui.top_bar.hint.selected"
const HINT_KEY_MOVING := "ui.top_bar.hint.moving"
const HELP_KEY := "ui.top_bar.help_text"

var main: Main

var hint_label: Label
var objectives_button: Button  # 「目标」胜负条件二级窗口开关（2026-11-25：原左上目标卡收编至此）
var end_turn_button: Button    # 主按钮（琥珀大色块，右下锚定，Enter 快捷）
var action_button: Button      # 行动槽钮（2026-12-02 四期）：右下正方形大钮，与结束回合角位互斥——选中己方单位 = 待机，
							   # 普攻目标态（含落位后，2026-12-03 修订）= 待机，技能/换位/辎重目标选择中 = 取消，
							   # 查看敌人 = 留空；独占 action_layer（压抽屉）；模式由 main.action_slot_mode 驱动
var menu_button: Button        # ⚙ 系统菜单入口（右上角）
var help_button: Button        # 「?」完整操作帮助弹层入口
var threat_button: Button      # 危险区开关（toggle：全体敌人移动∪攻击威胁并集，仅手动开关控制）
var undo_button: Button        # 悔棋（2026-11-26：单击打开回溯面板——退一步/任选历史步同控件，Ctrl+Z 同出口；使能由 main._refresh_undo_button）
var supply_button: Button      # 辎重（2026-11-26 批次②）：读数「辎重 v（+i）」+ 抽屉开关合一，仅辎重关可见
var system_menu: PopupMenu     # 保存 / 读取 / 重新挑战 / 返回选关（GM 面板项仅调试解锁时追加）
var help_popup: PopupPanel
var help_label: Label          # 帮助正文：基础段 + 调试段（ui.top_bar.help_text_debug，解锁才附加）
var _hint_extra := ""          # 追加段：已保存时间 / 通关标记 / 读档失败提示（compose_hint 存入）


func build(ui_layer: CanvasLayer, action_layer: CanvasLayer) -> void:
	var tr := main.text_db
	# 上下文提示：左下角锚定（2026-11-25：正上方让位给回合计数，指引条挪到左下）
	hint_label = Label.new()
	hint_label.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	hint_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hint_label.offset_left = 20
	hint_label.offset_right = 660
	hint_label.offset_top = -53
	hint_label.offset_bottom = -13
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(hint_label)

	# 结束回合主按钮：右下锚定（距右/底 16px），与底部抽屉（居中 780 宽）不重叠
	end_turn_button = Button.new()
	end_turn_button.text = tr.plain("ui.top_bar.end_turn")
	end_turn_button.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	UITheme.light_button_font(end_turn_button)
	var btn_styles := UITheme.primary_button_styles()
	end_turn_button.add_theme_stylebox_override("normal", btn_styles["normal"])
	end_turn_button.add_theme_stylebox_override("hover", btn_styles["hover"])
	end_turn_button.add_theme_stylebox_override("pressed", btn_styles["pressed"])
	end_turn_button.add_theme_stylebox_override("disabled", btn_styles["disabled"])
	UITheme.apply_chrome(end_turn_button)
	end_turn_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	end_turn_button.offset_left = -277
	end_turn_button.offset_top = -100
	end_turn_button.offset_right = -27
	end_turn_button.offset_bottom = -27
	end_turn_button.tooltip_text = tr.plain("ui.top_bar.end_turn.tooltip")
	end_turn_button.pressed.connect(main._on_end_turn_pressed)
	ui_layer.add_child(end_turn_button)

	# 行动槽钮（2026-12-02 四期）：右下锚定 240² 正方形大钮（通用纯黑板底 + 文字黑描边，用户口径），
	# 独占 action_layer（层 3 > 抽屉 popup 层 2）——选中单位时结束回合让位给本钮：SELECTED = 待机 /
	# TARGETING = 普攻目标态待机（落位后收工口，2026-12-03）/ 其余目标态取消
	action_button = Button.new()
	action_button.add_theme_font_size_override("font_size", UITheme.SPX(44))
	UITheme.light_button_font(action_button)
	UITheme.apply_chrome(action_button)
	# 底图 = 通用纯黑板（用户口径：黑底 + 文字深色描边；UITheme.black_panel_style 不查木框贴图）；
	# 五态同板，悬停/按下/禁用只走 light_button_font 字色档；outline 给白字黑描边保亮图可读
	var black_bg: StyleBox = UITheme.black_panel_style()
	for state_key: String in ["normal", "hover", "pressed", "disabled", "focus"]:
		action_button.add_theme_stylebox_override(state_key, black_bg)
	action_button.add_theme_constant_override("outline_size", UITheme.SPX(6))
	action_button.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	action_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	action_button.offset_left = -(167 + ACTION_SIZE)
	action_button.offset_top = -(47 + ACTION_SIZE)
	action_button.offset_right = -47
	action_button.offset_bottom = -47
	action_button.visible = false   # refresh_action_slot（main 每帧去重驱动）决定四态
	action_button.pressed.connect(func() -> void:
		if main != null:
			main._on_action_slot_pressed())
	action_layer.add_child(action_button)

	# 悔棋按钮（2026-11-26）：结束回合主按钮左侧同排（右下锚定），Ctrl+Z 快捷键同出口；
	# 使能 = 玩家回合 + 非 busy + 栈非空（main._refresh_undo_button 驱动）
	undo_button = Button.new()
	undo_button.text = tr.plain("ui.top_bar.undo")
	undo_button.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	UITheme.apply_chrome(undo_button)
	undo_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	undo_button.offset_left = -437
	undo_button.offset_top = -100
	undo_button.offset_right = -297
	undo_button.offset_bottom = -27
	undo_button.tooltip_text = tr.plain("ui.top_bar.undo.tooltip")
	undo_button.pressed.connect(main._on_undo_pressed)
	ui_layer.add_child(undo_button)

	# 辎重按钮（批次②）：悔棋左侧同排；可见性由 main 在辎重系统实例化后打开（set_supply_visible）
	supply_button = Button.new()
	supply_button.text = tr.plain("ui.supply.button", {"v": 0, "i": 0})
	supply_button.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	UITheme.apply_chrome(supply_button)
	supply_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	supply_button.offset_left = -617
	supply_button.offset_top = -100
	supply_button.offset_right = -457
	supply_button.offset_bottom = -27
	supply_button.tooltip_text = tr.plain("ui.supply.button.tooltip")
	supply_button.pressed.connect(_on_supply_button_pressed)
	supply_button.visible = false
	ui_layer.add_child(supply_button)

	# 「目标」按钮：胜负条件二级窗口开关，右上排最左（危险区/帮助/系统菜单居右依次排开）
	objectives_button = Button.new()
	objectives_button.text = tr.plain("ui.top_bar.objectives")
	objectives_button.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	objectives_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	objectives_button.offset_left = -361
	objectives_button.offset_top = 13
	objectives_button.offset_right = -277
	objectives_button.offset_bottom = 63
	objectives_button.tooltip_text = tr.plain("ui.top_bar.objectives.tooltip")
	objectives_button.pressed.connect(_on_objectives_button_pressed)
	ui_layer.add_child(objectives_button)

	# 「?」帮助 + ⚙ 系统菜单：右上锚定，相邻排布（帮助在内侧，菜单贴边）
	# 危险区开关：帮助按钮左侧（toggle 态 = 威胁并集常驻显示；敌人回合按钮禁用，不再自动铺）
	threat_button = Button.new()
	threat_button.text = tr.plain("ui.top_bar.threat_zone")
	threat_button.toggle_mode = true
	threat_button.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	threat_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	threat_button.offset_left = -269
	threat_button.offset_top = 13
	threat_button.offset_right = -185
	threat_button.offset_bottom = 63
	threat_button.tooltip_text = tr.plain("ui.top_bar.threat_zone.tooltip")
	threat_button.toggled.connect(main._on_threat_zone_toggled)
	ui_layer.add_child(threat_button)

	help_button = Button.new()
	help_button.text = "?"
	help_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	help_button.offset_left = -173
	help_button.offset_top = 13
	help_button.offset_right = -120
	help_button.offset_bottom = 63
	help_button.tooltip_text = tr.plain("ui.top_bar.help.tooltip")
	help_button.pressed.connect(_on_help_button_pressed)
	ui_layer.add_child(help_button)

	menu_button = Button.new()
	menu_button.text = tr.plain("ui.top_bar.menu")
	menu_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	menu_button.offset_left = -107
	menu_button.offset_top = 13
	menu_button.offset_right = -13
	menu_button.offset_bottom = 63
	menu_button.tooltip_text = tr.plain("ui.top_bar.menu.tooltip")
	menu_button.pressed.connect(_on_menu_button_pressed)
	ui_layer.add_child(menu_button)

	system_menu = PopupMenu.new()
	system_menu.id_pressed.connect(_on_system_menu_id_pressed)
	ui_layer.add_child(system_menu)
	_rebuild_system_menu()  # 初始按 main.debug_unlocked 装配（发布锁定态不含 GM 项）

	# 「?」完整操作帮助弹层（静态长帮助从常驻提示条收编到这里）
	help_popup = PopupPanel.new()
	# 用户口径（2026-12-04）：「?」帮助弹层底图 = 通用黑色底图（弃用木框 equipment_panel）
	var help_bg := UITheme.black_panel_style()
	help_bg.content_margin_left = 20   # 文字密集浮层保留 panel_style 的内容边距口径
	help_bg.content_margin_right = 20
	help_bg.content_margin_top = 13
	help_bg.content_margin_bottom = 13
	help_popup.add_theme_stylebox_override("panel", help_bg)
	help_label = Label.new()
	help_label.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	help_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	help_popup.add_child(help_label)
	ui_layer.add_child(help_popup)
	_refresh_help_text()


## ⚙ 按钮：在按钮下方弹出系统菜单
func _on_menu_button_pressed() -> void:
	var gp := menu_button.get_global_rect()
	system_menu.popup(Rect2i(int(gp.position.x), int(gp.position.y + gp.size.y + 7), 0, 0))


## 系统菜单装配：「GM 面板」项仅调试解锁时追加（发布口径：菜单内不留调试入口）；
## 菜单 tooltip 随态拼接。id 分派不变（save=0/load=1/gm=2/back_select=3/retry=4）；
## 背包不在战斗菜单里——装配统一在启动主菜单完成（2026-12-07 用户裁定）
func _rebuild_system_menu() -> void:
	var tr := main.text_db
	system_menu.clear()
	system_menu.add_item(tr.plain("ui.top_bar.sysmenu.save"), 0)
	system_menu.add_item(tr.plain("ui.top_bar.sysmenu.load"), 1)
	system_menu.add_item(tr.plain("ui.top_bar.sysmenu.retry"), 4)
	system_menu.add_item(tr.plain("ui.top_bar.sysmenu.back_select"), 3)
	if main.debug_unlocked:
		system_menu.add_item(tr.plain("ui.top_bar.sysmenu.gm"), 2)
	menu_button.tooltip_text = tr.plain("ui.top_bar.menu.tooltip") \
		+ (" / " + tr.plain("ui.top_bar.sysmenu.gm") if main.debug_unlocked else "")


## 帮助文本装配：基础操作段 + 调试段（M 俯瞰 / P GM 面板，仅解锁时附加）
func _refresh_help_text() -> void:
	if help_label == null:
		return
	var text := main.text_db.plain(HELP_KEY)
	if main.debug_unlocked:
		text += "\n" + main.text_db.plain("ui.top_bar.help_text_debug")
	help_label.text = text


## 调试开关联动（main._toggle_debug_unlocked / Ctrl+P 驱动）：重建菜单与帮助
func set_debug_unlocked(_on: bool) -> void:
	_rebuild_system_menu()
	_refresh_help_text()


## 系统菜单分派：保存 / 读取 / 重新挑战 / 返回选关 / GM 面板（保存与读取打开存档槽面板的对应模式）
func _on_system_menu_id_pressed(id: int) -> void:
	match id:
		0:
			main.slots_panel.open_save()
		1:
			main.slots_panel.open_load()
		4:
			main._request_retry_level()  # 本关重开：二次确认后重载场景回布阵阶段（本菜单只发请求）
		3:
			main._request_return_to_level_select()  # 中局退出：二次确认后换场景（本菜单只发请求）
		2:
			main.gm_panel.toggle()


## 「目标」按钮：开关胜负条件二级窗口（内容在 ObjectiveHud，打开时现取 game_manager 数据）
func _on_objectives_button_pressed() -> void:
	if main != null and main.hud != null and main.hud.objectives != null:
		main.hud.objectives.toggle_window()


## 「?」按钮：切换完整操作帮助弹层
func _on_help_button_pressed() -> void:
	if help_popup.visible:
		help_popup.hide()
	else:
		help_popup.popup_centered()


## 保存项禁用开关（敌人回合 / 终局禁用；save_system 与 main 调用）
func set_save_enabled(on: bool) -> void:
	if system_menu == null:
		return
	system_menu.set_item_disabled(0, not on)


## 危险区开关按钮置位（main 重算使能后同步按压态：只反映手动开关，不随回合变）
func sync_threat_button(on: bool) -> void:
	if threat_button != null and threat_button.button_pressed != on:
		threat_button.set_pressed_no_signal(on)


## 读取项禁用开关（敌人回合禁用，终局允许读档重开）
func set_load_enabled(on: bool) -> void:
	if system_menu == null:
		return
	system_menu.set_item_disabled(1, not on)


## 辎重按钮：可见性（main 在系统实例化后打开）与读数刷新（supply_changed 驱动）
func set_supply_visible(on: bool) -> void:
	if supply_button != null:
		supply_button.visible = on


## 辎重按钮读数刷新（supply_changed 驱动）；occupied = 上次边界占点产出（2026-11-29 辎重表现批次）：
## >0 时读数拆为「+回合+占领」双段、tooltip 给出产出拆分与三态角标图例；0 = 无占点，保持原单段口径
func refresh_supply(value: int, income: int, occupied := 0) -> void:
	if supply_button != null and main != null:
		if occupied > 0:
			supply_button.text = main.text_db.plain("ui.supply.button.split",
				{"v": value, "i": income, "o": occupied})
			supply_button.tooltip_text = main.text_db.plain("ui.supply.button.tooltip.parts",
				{"i": income, "o": occupied})
		else:
			supply_button.text = main.text_db.plain("ui.supply.button", {"v": value, "i": income})
			supply_button.tooltip_text = main.text_db.plain("ui.supply.button.tooltip")


func _on_supply_button_pressed() -> void:
	if main != null:
		main.toggle_supply_panel()


## 顶部提示追加段统一入口：只存追加段，渲染走 refresh_hint
func compose_hint(extra: String) -> void:
	_hint_extra = extra
	refresh_hint()


## 上下文提示统一出口：按 main.state 取文案 + 追加段拼接
func refresh_hint() -> void:
	if hint_label == null or main == null:
		return
	var tr := main.text_db
	var ctx := tr.plain(HINT_KEY_IDLE)
	match main.state:
		Main.State.IDLE:
			ctx = tr.plain(HINT_KEY_IDLE)
		Main.State.SELECTED:
			ctx = tr.plain(HINT_KEY_SELECTED)
		Main.State.MOVING:
			ctx = tr.plain(HINT_KEY_MOVING)
		Main.State.TARGETING:
			if main.targeting_mode == "attack":
				ctx = tr.plain("ui.top_bar.hint.targeting.attack")
			elif main.targeting_mode == "skill_aoe_self":
				# 自身技（列阵/紧急补给等非面积 buff/治疗，2026-12-02）：专属文案明确"还需一次
				# 点击完成释放"，否则玩家不知道游戏正在等第二击（棋盘引导同链见 main self 分支）
				ctx = tr.plain("ui.top_bar.hint.targeting.skill_self",
					{"name": str(main.active_skill.get("name", ""))})
			else:
				ctx = tr.plain("ui.top_bar.hint.targeting.skill")
	hint_label.text = ctx + _hint_extra


# ---------------- 行动槽（2026-12-02 四期：右下主槽位单大按钮） ----------------

## 行动槽四态刷新：END_TURN = 结束回合原位显示；STANDBY = 待机大钮（选中与普攻目标态/落位后，
## 2026-12-03 同槽——使能 = main.can_standby_now，main 侧已并入模式键，传入即终态）；
## CANCEL = 取消大钮（技能/换位/辎重目标态，动作与右键第一级同口径，见 main 契约）；
## EMPTY（查看敌人）= 两钮全隐，槽位留空。底图 = 通用纯黑板（UITheme.black_panel_style），
## 文字黑描边；悬停/按下/禁用反馈走 light_button_font 字色档
func refresh_action_slot(mode: int, standby_enabled := false) -> void:
	if action_button == null or end_turn_button == null or main == null:
		return
	end_turn_button.visible = (mode == Main.ActionSlot.END_TURN)
	action_button.visible = mode == Main.ActionSlot.STANDBY or mode == Main.ActionSlot.CANCEL
	if not action_button.visible:
		return
	var tr := main.text_db
	if mode == Main.ActionSlot.STANDBY:
		action_button.text = tr.plain("command.wait")
		action_button.tooltip_text = tr.plain("ui.top_bar.action.standby.tooltip")
		action_button.disabled = not standby_enabled
	else:
		action_button.text = tr.plain("command.cancel_target")
		action_button.tooltip_text = tr.plain("ui.top_bar.action.cancel.tooltip")
		action_button.disabled = false


## 回合指示（2026-11-08 起）：已整合进 ObjectiveHud 左上角目标卡首行，
## 本组件不再持有回合标签；此出口保留为兼容空实现（调用点 main/save_system 不变）。
