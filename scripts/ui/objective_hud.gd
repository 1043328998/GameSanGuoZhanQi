class_name ObjectiveHud
extends Node
## 关卡目标展示（批次④）：左上目标卡（折叠一行 / 点击展开详情）+ 开局目标横幅（3s 淡出）。
## 数据源 = game_manager.objectives（关卡 JSON objectives 字段，game_manager 为唯一真相源）；
## 展示层不持有目标数据，setup 只记关卡名、刷新一律读 game_manager。

var main: Main
var card: PanelContainer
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
	card.offset_left = 20
	card.offset_top = 67
	card.offset_right = 500
	card.offset_bottom = 120
	card.add_theme_stylebox_override("panel", UITheme.panel_style())
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 3)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(root)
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
	_header_btn.text = tr.plain("objective.card.header", {"victory": victory})
	_victory_l.text = tr.plain("objective.card.victory", {"text": victory})
	_defeat_l.text = tr.plain("objective.card.defeat", {"text": defeat})
	var limit: int = int(obj.get("turn_limit", 0))
	if limit > 0:
		_limit_l.text = tr.plain("objective.card.limit", {"limit": limit, "n": main.game_manager.turn_no})
	else:
		_limit_l.text = tr.plain("objective.card.no_limit", {"n": main.game_manager.turn_no})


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
	_banner.set_anchors_preset(Control.PRESET_CENTER)
	_banner.add_theme_stylebox_override("panel", UITheme.panel_style())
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
	# 等一帧量出实际尺寸后居中（锚点 CENTER 是面板中心，offset 对称钳制）
	await _banner.get_tree().process_frame
	if not is_instance_valid(_banner):
		return
	_banner.pivot_offset = _banner.size / 2.0
	_banner.set_anchors_preset(Control.PRESET_CENTER)
	_banner.position = -_banner.size / 2.0
	var tw := _banner.create_tween()
	tw.tween_property(_banner, "modulate:a", 1.0, 0.25)
	tw.tween_interval(2.2)
	tw.tween_property(_banner, "modulate:a", 0.0, 0.5)
	tw.tween_callback(_hide_banner)


func _hide_banner() -> void:
	if _banner != null and is_instance_valid(_banner):
		_banner.visible = false
