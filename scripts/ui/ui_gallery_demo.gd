extends Control
## UI 资源画廊：验证 ui_sheet_master 切片的 9-patch 边距与按钮四态。
## 边距一律取自 data/ui_atlas.json（tools/slice_ui_sheet.py + apply_ui_names.py 产出）。
## 运行：编辑器打开 scenes/ui_gallery_demo.tscn 按 F6（或设为主场景 F5）。

const ATLAS_PATH := "res://data/ui_atlas.json"

var elements: Dictionary = {}   # name -> atlas entry
var tooltip: TitledTip


func _ready() -> void:
	_load_atlas()

	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.055, 0.045)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 36)
	margin.add_theme_constant_override("margin_top", 28)
	margin.add_theme_constant_override("margin_right", 36)
	margin.add_theme_constant_override("margin_bottom", 28)
	scroll.add_child(margin)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 28)
	margin.add_child(root)

	root.add_child(_title("UI 资源验证画廊（边距来自 data/ui_atlas.json）", 34))
	var panel_cells := []
	for spec in [
		["portrait_frame", Vector2(320, 320)],
		["character_panel", Vector2(420, 420)],
		["equipment_panel", Vector2(560, 360)],
		["backpack_panel", Vector2(560, 380)],
		["tooltip_panel", Vector2(400, 300)],
		["shop_panel", Vector2(560, 320)],
		["side_menu_panel", Vector2(330, 560)],
		["sub_panel_frame", Vector2(480, 280)],
		["skill_menu_panel", Vector2(520, 300)],
		["dialogue_banner", Vector2(620, 220)],
		["party_item_bar", Vector2(520, 110)],
		["quest_item_bar", Vector2(520, 90)],
	]:
		panel_cells.append(_panel_cell(spec[0], spec[1]))
	root.add_child(_section("面板 · 9-patch 拉伸（角饰应完整不变形）", panel_cells))
	root.add_child(_section("资源条 · 框体 9-patch + 内部填充", _bar_cells()))
	root.add_child(_section("按钮 · 四态（前两枚可交互：悬停/按下/点击）", _button_cells()))
	root.add_child(_section("固定尺寸件 · 原尺寸展示", _native_cells()))

	tooltip = _build_tooltip()
	add_child(tooltip.root)
	tooltip.root.hide()


func _load_atlas() -> void:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(ATLAS_PATH))
	if parsed == null or not parsed.has("elements"):
		push_error("ui_atlas.json 解析失败")
		return
	elements = parsed["elements"]


func _title(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(0.93, 0.88, 0.78))
	return l


func _section(caption: String, cells: Array) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.add_child(_title(caption, 26))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 24)
	for cell in cells:
		grid.add_child(cell)
	box.add_child(grid)
	return box


func _stylebox(name: String) -> StyleBoxTexture:
	var e: Dictionary = elements[name]
	var st := StyleBoxTexture.new()
	st.texture = load("res://" + e["file"]) as Texture2D
	var m: Array = e["nine_patch"]
	if m != null:
		st.texture_margin_left = m[0]
		st.texture_margin_top = m[1]
		st.texture_margin_right = m[2]
		st.texture_margin_bottom = m[3]
		st.content_margin_left = m[0] + 16
		st.content_margin_top = m[1] + 12
		st.content_margin_right = m[2] + 16
		st.content_margin_bottom = m[3] + 12
	return st


func _panel_cell(name: String, min_size: Vector2) -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = min_size
	p.add_theme_stylebox_override("panel", _stylebox(name))
	var l := Label.new()
	l.text = "%s\n原生 %d×%d" % [name, elements[name]["size"][0], elements[name]["size"][1]]
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", Color(0.85, 0.82, 0.72))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_child(l)
	return p


func _bar(frame: String, color: Color, ratio: float, caption: String) -> Control:
	var box := VBoxContainer.new()
	var p := Panel.new()
	p.custom_minimum_size = Vector2(560, 58)
	p.add_theme_stylebox_override("panel", _stylebox(frame))
	var f := ColorRect.new()
	f.color = Color(color, 0.88)
	var m: Array = elements[frame]["nine_patch"]
	f.anchor_right = ratio
	f.offset_left = m[0] + 8
	f.offset_top = m[1] + 6
	f.offset_bottom = -m[3] - 6
	p.add_child(f)
	box.add_child(p)
	var l := Label.new()
	l.text = "%s  %d%%" % [caption, int(ratio * 100)]
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", Color(0.85, 0.82, 0.72))
	box.add_child(l)
	return box


func _bar_cells() -> Array:
	return [
		_bar("bar_hp", Color(0.62, 0.14, 0.10), 0.68, "血条 bar_hp"),
		_bar("bar_mp", Color(0.13, 0.30, 0.58), 0.45, "蓝条 bar_mp"),
		_bar("bar_exp", Color(0.30, 0.52, 0.20), 0.82, "经验 bar_exp"),
	]


func _button(name: String, text: String, interactive: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 22)
	b.add_theme_stylebox_override("normal", _stylebox(name + "_normal"))
	b.add_theme_stylebox_override("hover", _stylebox(name + "_hover"))
	b.add_theme_stylebox_override("pressed", _stylebox(name + "_pressed"))
	b.add_theme_stylebox_override("disabled", _stylebox(name + "_disabled"))
	var empty := StyleBoxEmpty.new()
	b.add_theme_stylebox_override("focus", empty)
	if not interactive:
		b.disabled = true
	return b


func _button_state_cell(style: String, caption: String) -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(300, 80)
	p.add_theme_stylebox_override("panel", _stylebox(style))
	var l := Label.new()
	l.text = caption
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 20)
	l.add_theme_color_override("font_color", Color(0.85, 0.82, 0.72))
	p.add_child(l)
	return p


func _button_cells() -> Array:
	var primary := _button("btn_primary", "主按钮 · 可交互", true)
	var secondary := _button("btn_secondary", "次按钮 · 可交互", true)
	primary.pressed.connect(func() -> void: print("主按钮 clicked"))
	secondary.pressed.connect(func() -> void: print("次按钮 clicked"))
	var tip_btn := Button.new()
	tip_btn.text = "悬停我 · 显示 tooltip"
	tip_btn.add_theme_font_size_override("font_size", 22)
	tip_btn.mouse_entered.connect(func() -> void: tooltip.root.show())
	tip_btn.mouse_exited.connect(func() -> void: tooltip.root.hide())

	var d_primary := _button("btn_primary", "主按钮 · 禁用", false)
	var d_secondary := _button("btn_secondary", "次按钮 · 禁用", false)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	row.add_child(primary)
	row.add_child(secondary)
	row.add_child(d_primary)
	row.add_child(d_secondary)
	row.add_child(tip_btn)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 16)
	var states := [["btn_primary_normal", "主·常态"], ["btn_secondary_normal", "次·常态"],
		["btn_primary_hover", "主·悬停"], ["btn_secondary_hover", "次·悬停"],
		["btn_primary_pressed", "主·按下"], ["btn_secondary_pressed", "次·按下"],
		["btn_primary_disabled", "主·禁用"], ["btn_secondary_disabled", "次·禁用"]]
	for s in states:
		grid.add_child(_button_state_cell(s[0], s[1]))

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	box.add_child(row)
	box.add_child(grid)
	return [box]


func _native_cell(name: String) -> Control:
	var box := VBoxContainer.new()
	var tr := TextureRect.new()
	tr.texture = load("res://" + elements[name]["file"]) as Texture2D
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = Vector2(420, 260)
	box.add_child(tr)
	var l := Label.new()
	l.text = "%s  %d×%d" % [name, elements[name]["size"][0], elements[name]["size"][1]]
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", Color(0.85, 0.82, 0.72))
	box.add_child(l)
	return box


func _native_cells() -> Array:
	var cells := []
	for n in ["minimap_frame", "skill_bar_strip", "inventory_bar_strip",
			"slot_ornate_a", "slot_ornate_b", "slot_studded", "slot_small"]:
		cells.append(_native_cell(n))
	return cells


func _build_tooltip() -> TitledTip:
	var tip := TitledTip.new()
	tip.build(UITheme.tooltip_panel_style())
	tip.set_title("精铁长剑")
	tip.add_line("攻击 +23 · 暴击 +5%", UITheme.COLOR_TEXT, UITheme.FONT_BODY)
	tip.add_line("等级需求：12", UITheme.COLOR_TEXT_DIM)
	tip.add_line("tooltip_panel 顶带 = 标题区（本例为物品名），正文从带下开始。", UITheme.COLOR_TEXT_DIM)
	tip.update_size()
	return tip


func _process(_delta: float) -> void:
	if tooltip != null and tooltip.root.visible:
		var vp := get_viewport_rect().size
		var pos := get_global_mouse_position() + Vector2(20, 20)
		pos.x = clampf(pos.x, 0.0, maxf(0.0, vp.x - tooltip.root.size.x))
		pos.y = clampf(pos.y, 0.0, maxf(0.0, vp.y - tooltip.root.size.y))
		tooltip.root.position = pos
