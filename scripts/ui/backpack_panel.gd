class_name BackpackPanel
extends Node
## 背包界面（backpack_panel 贴图，经 UITheme.chrome_panel_style 接入）。
## 6 列槽格（slot_studded）+ 悬停 tooltip（tooltip_panel 样式，跟随鼠标）+ 关闭按钮。
## 构建：bag = BackpackPanel.new(); bag.tr = main.text_db; bag.icon_db = main.icon_db
##        bag.build(ui_layer); bag.open(data) / close_panel()。
##
## data 契约：
## {
##   "items": [{"icon_cat": String, "icon_id": String,      # IconDB 类别/id
##              "name": String, "desc": String, "count": int}],
##   "capacity": int                                        # 槽位数，缺省 18
## }

const PANEL_W := 1240
const PANEL_H := 780
const GRID_COLS := 6
const SLOT_DISPLAY := 112

var tr: TextDB
var icon_db: IconDB

var panel: PanelContainer
var _title_label: Label
var _count_label: Label
var _grid: GridContainer
var _tip: TitledTip
var _items: Array = []
var _slot_tex: Texture2D


func build(ui_layer: CanvasLayer) -> void:
	panel = PanelContainer.new()
	# 父节点是 CanvasLayer（非容器）：CENTER 锚 + 显式对称 offset 钉住尺寸与中心，
	# 不用预设推导的 offset（会把面板中心推到父层原点），窗口 resize 后仍居中
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.custom_minimum_size = Vector2(PANEL_W, PANEL_H)
	panel.offset_left = -PANEL_W / 2.0
	panel.offset_right = PANEL_W / 2.0
	panel.offset_top = -PANEL_H / 2.0
	panel.offset_bottom = PANEL_H / 2.0
	panel.add_theme_stylebox_override("panel", UITheme.chrome_panel_style("backpack_panel"))
	UITheme.apply_chrome(panel)
	panel.visible = false
	# 滚轮在背包面板上只归 UI（槽格滚动），不透给镜头缩放（ScrollContainer 滚完不吞事件，
	# 同 deploy_panel 口径，由面板根兜底 accept_event；悬停面板外滚轮缩放不受影响）
	panel.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and (mb.button_index == MOUSE_BUTTON_WHEEL_UP \
				or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			panel.accept_event())

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", UITheme.SPX(10))
	panel.add_child(root)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", UITheme.SPX(16))
	root.add_child(header)
	_title_label = _mk_label(tr.plain("ui.panel.bag.title"), UITheme.FONT_TITLE, Color(0.93, 0.88, 0.78))
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title_label)
	_count_label = _mk_label("", UITheme.FONT_BODY, UITheme.COLOR_TEXT_DIM)
	header.add_child(_count_label)
	var close := Button.new()
	close.text = tr.plain("ui.panel.bag.close")
	close.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	var styles: Dictionary = UITheme.secondary_button_styles()
	for state in ["normal", "hover", "pressed", "disabled"]:
		close.add_theme_stylebox_override(state, styles[state])
	close.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	UITheme.apply_chrome(close)
	UITheme.light_button_font(close)
	UITheme.fit_button_text(close, 14)
	close.pressed.connect(close_panel)
	header.add_child(close)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	_grid = GridContainer.new()
	_grid.columns = GRID_COLS
	_grid.add_theme_constant_override("h_separation", UITheme.SPX(10))
	_grid.add_theme_constant_override("v_separation", UITheme.SPX(10))
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_grid)

	_slot_tex = UITheme.chrome_texture("slot_studded")

	# 悬停 tooltip：tooltip_panel 标题带（TitledTip）——物品名进顶带，描述在带下
	_tip = TitledTip.new()
	_tip.build(UITheme.tooltip_panel_style())
	_tip.root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_tip.root.hide()
	ui_layer.add_child(_tip.root)

	ui_layer.add_child(panel)


func open(data: Dictionary) -> void:
	_items = data.get("items", [])
	var capacity: int = max(_items.size(), data.get("capacity", 18))

	for c in _grid.get_children():
		c.queue_free()
	for i in capacity:
		_grid.add_child(_make_slot(_items[i] if i < _items.size() else {}))

	_count_label.text = tr.plain("ui.panel.bag.count", {"have": _items.size(), "cap": capacity})
	panel.visible = true


func close_panel() -> void:
	panel.visible = false
	_hide_tooltip()


func _make_slot(item: Dictionary) -> Control:
	var wrap := Control.new()
	wrap.custom_minimum_size = Vector2(SLOT_DISPLAY, SLOT_DISPLAY)
	var slot := TextureRect.new()
	slot.set_anchors_preset(Control.PRESET_FULL_RECT)
	slot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	slot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if _slot_tex != null:
		slot.texture = _slot_tex
	wrap.add_child(slot)
	if item.is_empty():
		return wrap

	var icon := TextureRect.new()
	icon.set_anchors_preset(Control.PRESET_CENTER)
	icon.anchor_left = 0.5
	icon.anchor_top = 0.5
	icon.anchor_right = 0.5
	icon.anchor_bottom = 0.5
	icon.offset_left = -SLOT_DISPLAY * 0.32
	icon.offset_top = -SLOT_DISPLAY * 0.32
	icon.offset_right = SLOT_DISPLAY * 0.32
	icon.offset_bottom = SLOT_DISPLAY * 0.32
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var tex := icon_db.get_icon(item.get("icon_cat", ""), item.get("icon_id", ""))
	if tex != null:
		icon.texture = tex
	wrap.add_child(icon)

	var count := int(item.get("count", 1))
	if count > 1:
		var badge := Label.new()
		badge.text = "×%d" % count
		badge.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		badge.add_theme_color_override("font_color", Color(0.95, 0.90, 0.70))
		badge.anchor_left = 1.0
		badge.anchor_top = 1.0
		badge.anchor_right = 1.0
		badge.anchor_bottom = 1.0
		badge.offset_left = -UITheme.SPX(34)
		badge.offset_top = -UITheme.SPX(22)
		wrap.add_child(badge)

	wrap.mouse_entered.connect(func() -> void: _show_tooltip(item))
	wrap.mouse_exited.connect(_hide_tooltip)
	return wrap


func _show_tooltip(item: Dictionary) -> void:
	_tip.set_title(item.get("name", ""))
	_tip.clear_lines()
	_tip.add_line(item.get("desc", ""), UITheme.COLOR_TEXT, UITheme.FONT_BODY)
	_tip.update_size()
	_tip.root.show()


func _hide_tooltip() -> void:
	if _tip != null:
		_tip.root.hide()


func _process(_delta: float) -> void:
	if _tip != null and _tip.root.visible:
		var vp := panel.get_viewport_rect().size
		var pos := panel.get_global_mouse_position() + Vector2(18, 18)
		pos.x = clampf(pos.x, 0.0, maxf(0.0, vp.x - _tip.root.size.x))
		pos.y = clampf(pos.y, 0.0, maxf(0.0, vp.y - _tip.root.size.y))
		_tip.root.position = pos


func _mk_label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l
