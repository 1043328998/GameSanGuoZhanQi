class_name TopBar
extends Node
## 顶栏组件（P1：从 hud.gd 拆出）：回合指示 + 上下文提示 + 结束回合主按钮 + ⚙ 系统菜单 + 「?」帮助。
## 全部锚定布局（anchor + offset，不用 position——P1 §4.1 锚点错位修复），窗口任意分辨率/拉伸下不重排错位。
## 上下文提示文案按 main.state 切换；完整操作帮助收进「?」弹层；GM 提示只在帮助弹层内（不对玩家常显）。
## 文案口径（批次⓪）：本文件全部玩家文本经 main.text_db 查询（key 见 data/texts.json ui.top_bar.*）。

# 上下文提示 key（按 main.state 切换；文案在 texts.json ui.top_bar.hint.*）
const HINT_KEY_IDLE := "ui.top_bar.hint.idle"
const HINT_KEY_SELECTED := "ui.top_bar.hint.selected"
const HINT_KEY_MOVING := "ui.top_bar.hint.moving"
const HINT_KEY_COMMAND := "ui.top_bar.hint.command"
const HELP_KEY := "ui.top_bar.help_text"

var main: Main

var hint_label: Label
var turn_label: Label
var end_turn_button: Button    # 主按钮（琥珀大色块，右下锚定，Enter 快捷）
var menu_button: Button        # ⚙ 系统菜单入口（右上角）
var help_button: Button        # 「?」完整操作帮助弹层入口
var threat_button: Button      # 危险区开关（toggle：全体敌人移动∪攻击威胁并集，仅手动开关控制）
var system_menu: PopupMenu     # 保存 / 读取 / GM 面板
var help_popup: PopupPanel
var _hint_extra := ""          # 追加段：已保存时间 / 通关标记 / 读档失败提示（compose_hint 存入）


func build(ui_layer: CanvasLayer) -> void:
	var tr := main.text_db
	# 当前回合指示：左上锚定（offset 相对左上角锚点，分辨率变化零重排）
	turn_label = Label.new()
	turn_label.text = tr.plain("ui.top_bar.turn.label",
		{"who": tr.plain("ui.top_bar.turn.player"), "n": 1})
	turn_label.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	turn_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	turn_label.offset_left = 20
	turn_label.offset_top = 20
	turn_label.offset_right = 567
	turn_label.offset_bottom = 60
	turn_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(turn_label)

	# 顶部上下文提示：顶部居中锚定（左右 offset 对称，中心永不对偏）
	hint_label = Label.new()
	hint_label.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	hint_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	hint_label.offset_left = -633
	hint_label.offset_right = 633
	hint_label.offset_top = 13
	hint_label.offset_bottom = 53
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(hint_label)

	# 结束回合主按钮：右下锚定（距右/底 16px），与底部抽屉（居中 780 宽）不重叠
	end_turn_button = Button.new()
	end_turn_button.text = tr.plain("ui.top_bar.end_turn")
	end_turn_button.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	end_turn_button.add_theme_color_override("font_color", UITheme.COLOR_PRIMARY_TEXT)
	end_turn_button.add_theme_color_override("font_disabled_color", Color(0.85, 0.87, 0.85))
	var btn_styles := UITheme.primary_button_styles()
	end_turn_button.add_theme_stylebox_override("normal", btn_styles["normal"])
	end_turn_button.add_theme_stylebox_override("hover", btn_styles["hover"])
	end_turn_button.add_theme_stylebox_override("pressed", btn_styles["pressed"])
	end_turn_button.add_theme_stylebox_override("disabled", btn_styles["disabled"])
	end_turn_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	end_turn_button.offset_left = -277
	end_turn_button.offset_top = -100
	end_turn_button.offset_right = -27
	end_turn_button.offset_bottom = -27
	end_turn_button.tooltip_text = tr.plain("ui.top_bar.end_turn.tooltip")
	end_turn_button.pressed.connect(main._on_end_turn_pressed)
	ui_layer.add_child(end_turn_button)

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
	system_menu.add_item(tr.plain("ui.top_bar.sysmenu.save"), 0)
	system_menu.add_item(tr.plain("ui.top_bar.sysmenu.load"), 1)
	system_menu.add_item(tr.plain("ui.top_bar.sysmenu.gm"), 2)
	system_menu.id_pressed.connect(_on_system_menu_id_pressed)
	ui_layer.add_child(system_menu)

	# 「?」完整操作帮助弹层（静态长帮助从常驻提示条收编到这里）
	help_popup = PopupPanel.new()
	help_popup.add_theme_stylebox_override("panel", UITheme.panel_style())
	var help_label := Label.new()
	help_label.text = tr.plain(HELP_KEY)
	help_label.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	help_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	help_popup.add_child(help_label)
	ui_layer.add_child(help_popup)


## ⚙ 按钮：在按钮下方弹出系统菜单
func _on_menu_button_pressed() -> void:
	var gp := menu_button.get_global_rect()
	system_menu.popup(Rect2i(int(gp.position.x), int(gp.position.y + gp.size.y + 7), 0, 0))


## 系统菜单分派：保存 / 读取 / GM 面板（保存与读取打开存档槽面板的对应模式）
func _on_system_menu_id_pressed(id: int) -> void:
	match id:
		0:
			main.slots_panel.open_save()
		1:
			main.slots_panel.open_load()
		2:
			main.gm_panel.toggle()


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
		Main.State.COMMAND:
			ctx = tr.plain(HINT_KEY_COMMAND)
		Main.State.TARGETING:
			ctx = tr.plain("ui.top_bar.hint.targeting.attack") if main.targeting_mode == "attack" \
				else tr.plain("ui.top_bar.hint.targeting.skill")
	hint_label.text = ctx + _hint_extra


## 回合指示统一出口："当前回合：玩家/敌人 · 第N回合"
func refresh_turn_label() -> void:
	var tr := main.text_db
	var who := tr.plain("ui.top_bar.turn.player")
	if main.game_manager != null and main.game_manager.current == GameManager.Turn.ENEMY:
		who = tr.plain("ui.top_bar.turn.enemy")
	turn_label.text = tr.plain("ui.top_bar.turn.label", {"who": who, "n": main.game_manager.turn_no})
