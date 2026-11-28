class_name UndoPanel
extends Node
## 悔棋条（2026-11-27 四期，天地劫式「悔棋状态」，替代原弹窗列表面板——用户要求撤掉背景面板，
## 战场全屏可视）：顶栏「悔棋」钮 / Ctrl+Z 经 main 守卫后进入悔棋态，本条悬浮战场底部——
## 「◀ 前一步 / ▶ 后一步」步进（main._undo_mode_step：战场实时重建，可点单位查看该拍状态），
## 位置 + 当前帧标签跟随游标；「确认悔棋」落定当前帧退出，「取消」回到进入悔棋态时的帧
## （右键 / Esc 同取消）。**无背景**：用户要求先不要背景面板——根节点 CanvasLayer 层 3
## （屏幕空间纪律同 deploy_panel），控件直接悬浮战场。
## 守卫全在 main（进入/退出/步进/点选分派）与 battle_undo（step_back/step_forward/restore_to）——
## 本条纯展示与按钮出口。

var main: Main

var _layer: CanvasLayer
var title_label: Label     # "悔棋中"
var prev_button: Button    # ◀ 前一步
var next_button: Button    # ▶ 后一步
var pos_label: Label       # 位置 "cur / total"
var frame_label: Label     # 当前帧拍取点标签（第N回合 · 标签）
var confirm_button: Button
var cancel_button: Button


func build() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 3  # 同 deploy_panel：屏幕空间独占层（HUD 1 < POPUP 2 < 3）
	main.add_child(_layer)
	var strip := Control.new()
	strip.anchor_left = 0.0
	strip.anchor_right = 1.0
	strip.anchor_top = 1.0
	strip.anchor_bottom = 1.0
	strip.offset_top = -UITheme.SPX(96)
	strip.offset_bottom = -UITheme.SPX(24)
	_layer.add_child(strip)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	strip.add_child(center)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	center.add_child(bar)

	title_label = Label.new()
	title_label.add_theme_font_size_override("font_size", UITheme.SPX(18))
	title_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	bar.add_child(title_label)
	prev_button = Button.new()
	prev_button.text = main.text_db.plain("ui.undo_panel.action.prev")
	prev_button.tooltip_text = main.text_db.plain("ui.undo_panel.action.prev.tooltip")
	prev_button.pressed.connect(func() -> void: main._undo_mode_step(-1))
	bar.add_child(prev_button)
	next_button = Button.new()
	next_button.text = main.text_db.plain("ui.undo_panel.action.next")
	next_button.tooltip_text = main.text_db.plain("ui.undo_panel.action.next.tooltip")
	next_button.pressed.connect(func() -> void: main._undo_mode_step(1))
	bar.add_child(next_button)
	pos_label = Label.new()
	pos_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	pos_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	bar.add_child(pos_label)
	frame_label = Label.new()
	frame_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	frame_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	bar.add_child(frame_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	confirm_button = Button.new()
	confirm_button.text = main.text_db.plain("ui.undo_panel.action.confirm")
	confirm_button.pressed.connect(func() -> void: main._exit_undo_mode(true))
	bar.add_child(confirm_button)
	cancel_button = Button.new()
	cancel_button.text = main.text_db.plain("ui.undo_panel.action.cancel")
	cancel_button.pressed.connect(func() -> void: main._exit_undo_mode(false))
	bar.add_child(cancel_button)
	_layer.visible = false


func open() -> void:
	title_label.text = main.text_db.plain("ui.undo_panel.title")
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
