class_name BackpackPanel
extends Node
## 背包界面（backpack_panel 贴图，经 UITheme.chrome_panel_style 接入）。
## 6 列槽格（slot_studded）+ 悬停 tooltip（tooltip_panel 样式，跟随鼠标）+ 关闭按钮。
## 构建：bag = BackpackPanel.new(); bag.tr = main.text_db; bag.icon_db = main.icon_db
##        bag.build(ui_layer); bag.open(data) / close_panel()。
##
## data 契约（向后兼容旧纯显示调用）：
## {
##   "items": [{"uid": int, "icon_cat": String, "icon_id": String,
##              "name": String, "desc": String, "count": int,
##              "category": String, "equipped_by": String}],
##   "capacity": int,                                        # 槽位数，缺省 18
##   "character_id": String, "character_name": String,       # assign 模式目标角色
##   "target_slot": int,                                     # -1 = 未指定
##   "readonly": bool,                                       # true = 浏览模式（无装配目标）
##   "characters": [{"id": String, "name": String}],          # 主菜单装配：可选目标角色（下拉）
##   "slot_names": [String, String, String],                  # 三个槽当前物品名（主菜单槽位按钮）
##   "on_pick": Callable,                                    # 点物品回调(item: Dictionary)
##   "on_target": Callable, "on_slot": Callable              # 目标/槽位切换回调（主菜单装配）
## }

const PANEL_W := 1240
const PANEL_H := 780
const GRID_COLS := 6
const SLOT_DISPLAY := 112
const FILTERS: Array[String] = ["all", "weapon", "armor", "trinket"]

var tr: TextDB
var icon_db: IconDB

var panel: PanelContainer
var _title_label: Label
var _count_label: Label
var _target_label: Label
var _grid: GridContainer
var _tip: TitledTip
var _items: Array = []
var _slot_tex: Texture2D
var _filter := "all"
var _character_id := ""
var _character_name := ""
var _target_slot := -1
var _readonly := false
var _on_pick: Callable = Callable()
var _on_target: Callable = Callable()
var _on_slot: Callable = Callable()
var _target_option: OptionButton
var _slot_row: HBoxContainer
var _slot_buttons: Array[Button] = []
var _slot_count := 3
var _slot_styles: Dictionary = {}
var _char_ids: Array[String] = []
var _suppress_cb := false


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
	# 目标角色下拉（仅主菜单装配模式显示）：切换后由宿主重开面板刷新槽位/装配状态
	_target_option = OptionButton.new()
	_target_option.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	_target_option.visible = false
	_target_option.item_selected.connect(_on_target_selected)
	header.add_child(_target_option)
	_target_label = _mk_label("", UITheme.FONT_BODY, UITheme.COLOR_TEXT_DIM)
	header.add_child(_target_label)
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

	# 分类筛选行：本期仅展示过滤，不改背包数据（文案走 TextDB）
	var filter_row := HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", UITheme.SPX(8))
	root.add_child(filter_row)
	for key: String in FILTERS:
		var btn := Button.new()
		btn.text = tr.plain("ui.inventory.filter." + key)
		btn.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		for state in ["normal", "hover", "pressed", "disabled"]:
			btn.add_theme_stylebox_override(state, styles[state])
		btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		UITheme.apply_chrome(btn)
		UITheme.light_button_font(btn)
		btn.pressed.connect(_set_filter.bind(key))
		filter_row.add_child(btn)

	# 槽位选择行（主菜单装配模式显示）：槽位数由 equip_rules.json.global.slot_count 下发
	_slot_styles = styles
	_slot_row = HBoxContainer.new()
	_slot_row.add_theme_constant_override("separation", UITheme.SPX(8))
	_slot_row.visible = false
	root.add_child(_slot_row)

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
	_filter = "all"
	_character_id = str(data.get("character_id", ""))
	_character_name = str(data.get("character_name", ""))
	_target_slot = int(data.get("target_slot", -1))
	_readonly = bool(data.get("readonly", false))
	var cb: Variant = data.get("on_pick", Callable())
	if cb is Callable:
		_on_pick = cb
	else:
		_on_pick = Callable()
	var tcb: Variant = data.get("on_target", Callable())
	_on_target = tcb if tcb is Callable else Callable()
	var scb: Variant = data.get("on_slot", Callable())
	_on_slot = scb if scb is Callable else Callable()
	_setup_targets(data)
	_rebuild_grid()
	panel.visible = true


## 目标角色/槽位控件填充：无角色列表（战斗内遗留调用）时整行隐藏
func _setup_targets(data: Dictionary) -> void:
	_char_ids.clear()
	_target_option.clear()
	var chars: Array = data.get("characters", [])
	var has_chars := not chars.is_empty() and not _readonly
	for entry: Variant in chars:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = entry
		_char_ids.append(str(d.get("id", "")))
		_target_option.add_item(str(d.get("name", str(d.get("id", "")))))
	_target_option.visible = has_chars
	_slot_row.visible = has_chars
	if not has_chars:
		return
	# 槽位数每次 open 按规则表重建：后续改 slot_count 只改 JSON，不动 UI
	for b in _slot_buttons:
		b.queue_free()
	_slot_buttons.clear()
	_slot_count = maxi(1, int(data.get("slot_count", 3)))
	for i in range(_slot_count):
		var sb := Button.new()
		sb.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		for state in ["normal", "hover", "pressed", "disabled"]:
			sb.add_theme_stylebox_override(state, _slot_styles[state])
		sb.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		UITheme.apply_chrome(sb)
		UITheme.light_button_font(sb)
		sb.pressed.connect(_on_slot_pressed.bind(i))
		_slot_row.add_child(sb)
		_slot_buttons.append(sb)
	var idx := _char_ids.find(_character_id)
	_suppress_cb = true
	_target_option.selected = maxi(0, idx)
	_suppress_cb = false
	var names: Array = data.get("slot_names", [])
	for i in range(_slot_buttons.size()):
		var sname := str(names[i]) if i < names.size() and str(names[i]) != "" \
			else tr.plain("ui.equip.slot.empty")
		_slot_buttons[i].text = tr.plain("ui.inventory.slot", {"n": i + 1, "name": sname})
		var style: Dictionary = (UITheme.primary_button_styles() if i == _target_slot \
			else UITheme.secondary_button_styles())
		for state in ["normal", "hover", "pressed", "disabled"]:
			_slot_buttons[i].add_theme_stylebox_override(state, style[state])


func _on_target_selected(idx: int) -> void:
	if _suppress_cb or idx < 0 or idx >= _char_ids.size() or _on_target.is_null():
		return
	_on_target.call(_char_ids[idx])


func _on_slot_pressed(slot: int) -> void:
	if not _on_slot.is_null():
		_on_slot.call(slot)


func _set_filter(key: String) -> void:
	_filter = key
	_rebuild_grid()


func _rebuild_grid() -> void:
	var shown: Array = []
	for item: Variant in _items:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		if _filter != "all" and str((item as Dictionary).get("category", "")) != _filter:
			continue
		shown.append(item)
	var capacity: int = max(shown.size(), int((_items as Array).size()))
	for c in _grid.get_children():
		c.queue_free()
	for i in capacity:
		_grid.add_child(_make_slot(shown[i] if i < shown.size() else {}))
	_count_label.text = tr.plain("ui.panel.bag.count", {"have": shown.size(), "cap": capacity})
	if _readonly:
		_target_label.text = tr.plain("ui.inventory.readonly")
	elif _character_name != "":
		_target_label.text = tr.plain("ui.inventory.target", {"name": _character_name})
	else:
		_target_label.text = ""


func close_panel() -> void:
	panel.visible = false
	_hide_tooltip()


func _make_slot(item: Dictionary) -> Control:
	var wrap := Control.new()
	wrap.custom_minimum_size = Vector2(SLOT_DISPLAY, SLOT_DISPLAY)
	wrap.mouse_filter = Control.MOUSE_FILTER_STOP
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
	var tex := icon_db.get_icon(str(item.get("icon_cat", "")), str(item.get("icon_id", "")))
	if tex != null:
		icon.texture = tex
	else:
		# 正式图标未落盘时给稳定占位色块（IconDB.placeholder_color 同哈希口径），避免槽格看起来全空
		var ph := ColorRect.new()
		ph.set_anchors_preset(Control.PRESET_CENTER)
		ph.anchor_left = 0.5
		ph.anchor_top = 0.5
		ph.anchor_right = 0.5
		ph.anchor_bottom = 0.5
		ph.offset_left = -SLOT_DISPLAY * 0.32
		ph.offset_top = -SLOT_DISPLAY * 0.32
		ph.offset_right = SLOT_DISPLAY * 0.32
		ph.offset_bottom = SLOT_DISPLAY * 0.32
		ph.color = icon_db.placeholder_color("items", str(item.get("id", "")))
		ph.modulate.a = 0.55
		ph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wrap.add_child(ph)
	wrap.add_child(icon)
	# 槽格内名称：图标缺失时也能辨认物品（tooltip 仍给完整描述）
	var caption := Label.new()
	caption.text = str(item.get("name", ""))
	caption.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	caption.add_theme_color_override("font_color", Color(0.93, 0.90, 0.78))
	caption.set_anchors_preset(Control.PRESET_TOP_WIDE)
	caption.offset_top = UITheme.SPX(4)
	caption.offset_bottom = UITheme.SPX(30)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(caption)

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

	if str(item.get("equipped_by", "")) != "":
		var mark := Label.new()
		mark.text = tr.plain("ui.inventory.badge.equipped")
		mark.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		mark.add_theme_color_override("font_color", Color(0.72, 0.88, 0.98))
		mark.anchor_left = 0.0
		mark.anchor_top = 1.0
		mark.anchor_right = 0.0
		mark.anchor_bottom = 1.0
		mark.offset_left = UITheme.SPX(4)
		mark.offset_top = -UITheme.SPX(20)
		wrap.add_child(mark)

	wrap.mouse_entered.connect(func() -> void: _show_tooltip(item))
	wrap.mouse_exited.connect(_hide_tooltip)
	wrap.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			wrap.accept_event()
			if _on_pick.is_valid():
				_on_pick.call(item))
	return wrap


func _show_tooltip(item: Dictionary) -> void:
	_tip.set_title(str(item.get("name", "")))
	_tip.clear_lines()
	_tip.add_line(str(item.get("desc", "")), UITheme.COLOR_TEXT, UITheme.FONT_BODY)
	var owner := str(item.get("equipped_by", ""))
	if owner != "":
		_tip.add_line(tr.plain("ui.inventory.tip.equipped", {"name": owner}),
			UITheme.COLOR_TEXT_DIM, UITheme.FONT_NOTE)
	_tip.update_size()
	_tip.root.show()


func _hide_tooltip() -> void:
	if _tip != null:
		_tip.root.hide()


func _process(_delta: float) -> void:
	if _tip != null and _tip.root.visible and panel != null:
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
