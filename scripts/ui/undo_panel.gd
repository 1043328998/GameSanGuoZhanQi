class_name UndoPanel
extends Node
## 悔棋条（2026-11-27 四期，天地劫式「悔棋状态」，替代原弹窗列表面板——战场全屏可视）：
## 顶栏「悔棋」钮 / Ctrl+Z 经 main 守卫后进入悔棋态，底部悔棋条悬浮战场——
## 「◀ 前一步 / ▶ 后一步」步进（main._undo_mode_step：战场实时重建，可点单位查看该拍状态），
## 位置 + 当前帧标签跟随游标；「确认悔棋」落定当前帧退出，「取消」回到进入悔棋态时的帧
## （右键 / Esc 同取消）。
## 五期视觉强化（2026-12-01，实报"控件太小不可视 + 悔棋态屏幕无表现"）：
## ① 控件全面走 UITheme chrome 四态贴图 + 大字号（原裸默认按钮在 1080p 下过小、
##     无背景直接糊在战场底图上不可辨）；② 底部条补半透明冷色窄底板（战场仍全屏可视，
##     仅托底控件，非用户当年撤掉的中央弹窗大面板）；③ 悔棋态全屏表现——冷色罩加重
##     （0.22→0.28）+ 底条左端内嵌小号琥珀「悔棋中」标题。
## 六期（当日）：顶部「悔棋中」大标题横幅撤销——用户口径"大弹板看着特别 low"，
## 模式标识回归低调：全屏冷色罩 + 底条标题，不新增任何悬浮板件。
## 屏幕空间纪律同 deploy_panel：根节点 CanvasLayer 层 3；冷色罩 IGNORE，
## 战场点选（_undo_view_click）经 main._unhandled_input 不受影响。
## 守卫全在 main（进入/退出/步进/点选分派）与 battle_undo（step_back/step_forward/restore_to）——
## 本条纯展示与按钮出口。

var main: Main

var _layer: CanvasLayer
var _tint: ColorRect          # 全屏冷色罩：悔棋态的"屏幕级"表现（IGNORE，不吃任何事件）
var title_label: Label        # 「悔棋中」：底条左端内嵌小号琥珀标题（六期起，替撤销的顶部横幅）
var prev_button: Button       # ◀ 前一步
var next_button: Button       # ▶ 后一步
var pos_label: Label          # 位置 "cur / total"
var frame_label: Label        # 当前帧拍取点标签（第N回合 · 标签）
var confirm_button: Button    # 确认悔棋（琥珀主按钮）
var cancel_button: Button     # 取消（次级按钮）


func build() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 3  # 同 deploy_panel：屏幕空间独占层（HUD 1 < POPUP 2 < 3）
	main.add_child(_layer)

	# 全屏冷色罩：进入悔棋态时整个屏幕"变冷"，与正常操作态一眼区分；
	# alpha 0.28 经无头截图校过——战场内容（单位/格子）完全可辨，仅色调明显偏移
	_tint = ColorRect.new()
	_tint.color = Color(0.20, 0.35, 0.70, 0.28)
	_tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_tint)

	# 底部悔棋条：半透明冷色窄底板（高 120px）托底控件——战场仍全屏可视，
	# 与用户当年撤掉的"中央弹窗背景面板"不是一回事
	var strip := PanelContainer.new()
	strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	strip.offset_top = -UITheme.SPX(120)
	var strip_bg := StyleBoxFlat.new()
	strip_bg.bg_color = Color(0.05, 0.07, 0.11, 0.75)
	strip_bg.border_color = Color(0.35, 0.55, 0.85, 0.45)
	strip_bg.border_width_top = 2
	strip_bg.content_margin_left = UITheme.SPX(24)
	strip_bg.content_margin_right = UITheme.SPX(24)
	strip_bg.content_margin_top = UITheme.SPX(14)
	strip_bg.content_margin_bottom = UITheme.SPX(14)
	strip.add_theme_stylebox_override("panel", strip_bg)
	_layer.add_child(strip)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	strip.add_child(center)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", UITheme.SPX(14))
	center.add_child(bar)

	# 「悔棋中」标题内嵌底条左端（六期起，替撤销的顶部大横幅）：小号琥珀字，低调
	title_label = Label.new()
	title_label.text = main.text_db.plain("ui.undo_panel.title")
	title_label.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	title_label.add_theme_color_override("font_color", UITheme.COLOR_PRIMARY)
	bar.add_child(title_label)
	prev_button = _make_step_button("ui.undo_panel.action.prev", -1)
	bar.add_child(prev_button)
	next_button = _make_step_button("ui.undo_panel.action.next", 1)
	bar.add_child(next_button)
	pos_label = Label.new()
	pos_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	pos_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	bar.add_child(pos_label)
	frame_label = Label.new()
	frame_label.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	frame_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	bar.add_child(frame_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	confirm_button = Button.new()
	confirm_button.text = main.text_db.plain("ui.undo_panel.action.confirm")
	confirm_button.custom_minimum_size = Vector2(UITheme.SPX(130), UITheme.SPX(56))
	confirm_button.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	var confirm_styles := UITheme.primary_button_styles()
	for st: String in confirm_styles:
		confirm_button.add_theme_stylebox_override(st, confirm_styles[st])
	confirm_button.add_theme_color_override("font_color", UITheme.COLOR_PRIMARY_TEXT)
	UITheme.apply_chrome(confirm_button)
	UITheme.fit_button_text(confirm_button, UITheme.FONT_BODY)
	confirm_button.pressed.connect(func() -> void: main._exit_undo_mode(true))
	bar.add_child(confirm_button)
	cancel_button = Button.new()
	cancel_button.text = main.text_db.plain("ui.undo_panel.action.cancel")
	cancel_button.custom_minimum_size = Vector2(UITheme.SPX(90), UITheme.SPX(56))
	cancel_button.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	UITheme.light_button_font(cancel_button)
	var cancel_styles := UITheme.secondary_button_styles()
	for st: String in cancel_styles:
		cancel_button.add_theme_stylebox_override(st, cancel_styles[st])
	UITheme.apply_chrome(cancel_button)
	UITheme.fit_button_text(cancel_button, UITheme.FONT_NOTE)
	cancel_button.pressed.connect(func() -> void: main._exit_undo_mode(false))
	bar.add_child(cancel_button)

	_layer.visible = false


## ◀ ▶ 步进钮：次级按钮四态贴图 + 亮字 + 大字号，56px 高。
## 宽度必须给足（SPX 120）：fit_button_text 会设 clip_text=true，而 Button 在
## clip_text 下最小宽度不含文字——收缩布局里不给最小宽会被裁到字全看不见
## （2026-12-01 实报：按钮只剩 68px、文字裁空）
func _make_step_button(text_key: String, dir: int) -> Button:
	var b := Button.new()
	b.text = main.text_db.plain(text_key)
	b.tooltip_text = main.text_db.plain("%s.tooltip" % text_key)
	b.custom_minimum_size = Vector2(UITheme.SPX(120), UITheme.SPX(56))
	b.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	UITheme.light_button_font(b)
	var styles := UITheme.secondary_button_styles()
	for st: String in styles:
		b.add_theme_stylebox_override(st, styles[st])
	UITheme.apply_chrome(b)
	UITheme.fit_button_text(b, UITheme.FONT_NOTE)
	b.pressed.connect(func() -> void: main._undo_mode_step(dir))
	return b


func open() -> void:
	_layer.visible = true
	refresh_status()


func close() -> void:
	if _layer != null:
		_layer.visible = false


func is_open() -> bool:
	return _layer != null and _layer.visible


## 步进/进出后刷新：位置、当前帧标签（拍取点 + 回合）、◀ ▶ 使能（跟随游标）
func refresh_status() -> void:
	if main == null or main.battle_undo == null:
		return
	var bu: BattleUndo = main.battle_undo
	var total: int = bu.history_size()
	var pos: int = bu.current_pos()
	pos_label.text = main.text_db.plain("ui.undo_panel.pos",
		{"cur": (total if pos == -1 else pos) + 1, "total": max(total, 1)})
	var hist: Array[Dictionary] = bu.history()
	var label := main.text_db.plain("ui.undo.live")
	var turn := 1
	if pos >= 0 and pos < hist.size():
		label = str(hist[pos].get("label", ""))
		turn = int(hist[pos].get("turn", 1))
	elif main.game_manager != null:
		turn = main.game_manager.turn_no
	if label == "":
		label = main.text_db.plain("ui.undo_panel.unnamed")
	frame_label.text = main.text_db.plain("ui.undo_panel.frame", {"turn": turn, "label": label})
	prev_button.disabled = not bu.can_undo()
	next_button.disabled = not bu.can_redo()
