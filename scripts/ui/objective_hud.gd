class_name ObjectiveHud
extends Node
## 关卡目标展示（批次④）：左上目标卡（回合行常显 + 折叠头 / 点击展开详情）+ 开局目标横幅（3s 淡出）。
## 2026-11-08 整合：回合指示（敌/我 · 第N回合，原 top_bar.turn_label）并入本卡首行，
## 整卡移至左上角 (20,20)（旧注释避让的小地图不存在，minimap_frame 仅为图标底板资源）。
## 数据源 = game_manager.objectives（关卡 JSON objectives 字段，game_manager 为唯一真相源）；
## 展示层不持有目标数据，setup 只记关卡名、刷新一律读 game_manager。

var main: Main
var card: PanelContainer
var _turn_l: Label          # 首行常显：当前回合（敌/我 · 第N回合）
var _header_btn: Button
var _detail: VBoxContainer
var _victory_l: Label
var _defeat_l: Label
var _limit_l: Label
var _expanded := false

var _banner: PanelContainer
var _banner_timer: SceneTreeTimer = null


func build(ui_layer: CanvasLayer) -> void:
	_build_card(ui_layer)
	_build_banner(ui_layer)


# ---------------- 目标卡 ----------------

func _build_card(ui_layer: CanvasLayer) -> void:
	card = PanelContainer.new()
	card.set_anchors_preset(Control.PRESET_TOP_LEFT)
	card.offset_left = 20      # 左上角整卡（回合行 + 目标折叠头）
	card.offset_top = 20
	card.offset_right = 0      # 右/底 offset 0：尺寸由内容最小值决定（展开详情自动撑高）
	card.offset_bottom = 0
	card.add_theme_stylebox_override("panel", UITheme.panel_style())
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 3)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(root)
	# 回合行（常显）：当前回合（敌/我 · 第N回合）
	_turn_l = Label.new()
	_turn_l.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	_turn_l.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	_turn_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_turn_l)
	# 折叠头（点击展开/收起详情）
	_header_btn = Button.new()
	_header_btn.flat = true
	_header_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_header_btn.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	_header_btn.pressed.connect(_on_header_pressed)
	root.add_child(_header_btn)
	# 详情区（默认收起）
	_detail = VBoxContainer.new()
	_detail.add_theme_constant_override("separation", 3)
	_detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.visible = false
	root.add_child(_detail)
	_victory_l = _make_line()
	_defeat_l = _make_line()
	_limit_l = _make_line()
	ui_layer.add_child(card)


func _make_line() -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(l)
	return l


## 关卡确定后初始化展示（main 在 game_manager.setup_objectives 后调用）
func setup(level_name_: String) -> void:
	refresh()


## 目标卡与横幅内容统一刷新（回合推进/读档后调用；读 game_manager.objectives 真相源）
## 文案口径批次⓪：victory/defeat 存 TextDB key（objective.*），展示时解析；标签/模板同走 TextDB
func refresh() -> void:
	if main == null or main.game_manager == null or _header_btn == null:
		return
	var tr := main.text_db
	var obj: Dictionary = main.game_manager.objectives
	var victory := _resolve(tr, str(obj.get("victory", "")))
	var defeat := _resolve(tr, str(obj.get("defeat", "")))
	# 首行：当前回合（敌/我 · 第N回合），敌我配色（UITheme 常量，与棋盘/信息面板同族）
	var who := tr.plain("ui.top_bar.turn.player")
	var who_color := UITheme.COLOR_TEAM_PLAYER
	if main.game_manager.current == GameManager.Turn.ENEMY:
		who = tr.plain("ui.top_bar.turn.enemy")
		who_color = UITheme.COLOR_TEAM_ENEMY
	_turn_l.text = tr.plain("ui.top_bar.turn.label", {"who": who, "n": main.game_manager.turn_no})
	_turn_l.add_theme_color_override("font_color", who_color)
	_header_btn.text = tr.plain("objective.card.header", {"victory": victory})
	_victory_l.text = tr.plain("objective.card.victory", {"text": victory})
	_defeat_l.text = tr.plain("objective.card.defeat", {"text": defeat})
	var limit: int = int(obj.get("turn_limit", 0))
	if limit > 0:
		_limit_l.text = tr.plain("objective.card.limit", {"limit": limit})
	else:
		_limit_l.text = tr.plain("objective.card.no_limit")


## 目标文本解析：objective.* key → 文案；非 key（旧档直存中文等）原样显示（兼容读档）
func _resolve(tr: TextDB, value: String) -> String:
	if value.begins_with("objective.") and tr.has(value):
		return tr.plain(value)
	return value


func _on_header_pressed() -> void:
	_expanded = not _expanded
	_detail.visible = _expanded


# ---------------- 开局横幅 ----------------

func _build_banner(ui_layer: CanvasLayer) -> void:
	_banner = PanelContainer.new()
	_banner.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_banner.add_theme_stylebox_override("panel", UITheme.panel_style())
	UITheme.apply_chrome(_banner)
	_banner.visible = false
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.add_child(root)
	_banner_title = Label.new()
	_banner_title.add_theme_font_size_override("font_size", UITheme.FONT_TITLE)
	_banner_title.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	_banner_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_banner_title)
	_banner_lines = VBoxContainer.new()
	_banner_lines.add_theme_constant_override("separation", 5)
	_banner_lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_banner_lines)
	ui_layer.add_child(_banner)


var _banner_title: Label
var _banner_lines: VBoxContainer


## 开局目标横幅（天地劫式）：关卡名 + 胜利/失败条件，3s 淡入停留后淡出；读档重进不播（saver 标记由 main 控制）
func show_opening_banner() -> void:
	if main == null or main.game_manager == null or _banner == null:
		return
	var obj: Dictionary = main.game_manager.objectives
	var tr := main.text_db
	_banner_title.text = main.level_name
	for child: Node in _banner_lines.get_children():
		child.queue_free()
	for text: String in [tr.plain("objective.banner.victory",
			{"text": _resolve(tr, str(obj.get("victory", "")))}),
			tr.plain("objective.banner.defeat",
			{"text": _resolve(tr, str(obj.get("defeat", "")))})]:
		var l := Label.new()
		l.text = text
		l.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
		l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_banner_lines.add_child(l)
	_banner.modulate = Color(1, 1, 1, 0)
	_banner.visible = true
	# 等一帧量出实际尺寸后居中；父节点是 CanvasLayer（非容器），
	# 显式左上角锚 + 手动按父层尺寸居中（PRESET_CENTER 的 offset 公式在此场景会把面板中心推到父层原点）
	await _banner.get_tree().process_frame
	if not is_instance_valid(_banner):
		return
	_banner.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var bsize: Vector2 = _banner.size
	_banner.position = (_banner.get_parent_area_size() - bsize) / 2.0
	_banner.pivot_offset = bsize / 2.0
	var tw := _banner.create_tween()
	tw.tween_property(_banner, "modulate:a", 1.0, 0.25)
	tw.tween_interval(2.2)
	tw.tween_property(_banner, "modulate:a", 0.0, 0.5)
	tw.tween_callback(_hide_banner)


func _hide_banner() -> void:
	if _banner != null and is_instance_valid(_banner):
		_banner.visible = false
