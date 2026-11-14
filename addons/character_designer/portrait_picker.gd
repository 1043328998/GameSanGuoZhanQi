@tool
extends ConfirmationDialog
## 头像选择器（角色编辑器）：网格扫描 assets/portraits/，点击选中、OK 生效。
## 返回值（portrait_picked 信号）= characters.json "portrait" 字段口径：<基名>；
## ""（清除按钮）= 不写 portrait 字段，运行时回退 sprite_id → 单位名（info_drawer 同口径）。
## 单选；当前值高亮琥珀边框。目录为空时给出提示（放入 <名>.png 后重开窗口即可）。

signal portrait_picked(portrait: String)

const IconField = preload("res://addons/_shared/icon_field.gd")

const PORTRAITS_DIR := "res://assets/portraits"
const COLOR_ON := Color(0.85, 0.65, 0.25)
const COLOR_OFF := Color(0.22, 0.24, 0.28)
const CELL := 64

var _flow: HFlowContainer
var _cells := {}            # 基名 -> PanelContainer（样式回写高亮）
var _sel := ""
var _empty_hint: Label
var _field: IconField
var _icon_db := IconDB.new()


func _init() -> void:
	title = "选择头像"
	ok_button_text = "使用选中头像"
	cancel_button_text = "取消"
	min_size = Vector2i(620, 520)
	confirmed.connect(_on_confirmed)

	var root := VBoxContainer.new()
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(root)

	var hint := Label.new()
	hint.text = "点击头像选中（琥珀边框）；“清除” = 不配置头像，运行时按兵种贴图 → 单位名回退。"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(hint)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	_flow = HFlowContainer.new()
	_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_flow)

	_empty_hint = Label.new()
	_empty_hint.text = "assets/portraits/ 目录暂无图片——放入 <名>.png 后重新打开本窗口。"
	root.add_child(_empty_hint)

	var manual_lbl := Label.new()
	manual_lbl.text = "或手动指定：池内文件存基名，外部图片存完整 res:// 路径（可直接从文件系统拖入）"
	root.add_child(manual_lbl)
	_field = IconField.new()
	_field.setup("portrait")
	_field.value_changed.connect(_on_field_changed)
	root.add_child(_field)

	var clear_btn := Button.new()
	clear_btn.text = "清除（运行时回退）"
	clear_btn.pressed.connect(func(): _select(""))
	root.add_child(clear_btn)


## 打开并高亮 current（"" = 未配置态，无高亮）
func open_picker(current: String) -> void:
	_sel = current
	_field.set_value(current)
	_rebuild()
	popup_centered()


func _rebuild() -> void:
	for child: Node in _flow.get_children():
		child.queue_free()
	_cells = {}
	var any := false
	var files := DirAccess.get_files_at(PORTRAITS_DIR)
	files.sort()
	for fname: String in files:
		if not fname.ends_with(".png"):
			continue
		any = true
		var base := fname.get_basename()
		var cell := _make_cell(base)
		_flow.add_child(cell)
		_cells[base] = cell
	_empty_hint.visible = not any
	_mark_sel()


func _make_cell(base: String) -> PanelContainer:
	var cell := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.14, 0.17)
	style.set_border_width_all(2)
	style.border_color = COLOR_OFF
	style.set_corner_radius_all(4)
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	cell.add_theme_stylebox_override("panel", style)
	var col := VBoxContainer.new()
	cell.add_child(col)
	var tr := TextureRect.new()
	tr.custom_minimum_size = Vector2(CELL, CELL)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture = _icon_db.get_portrait(base)   # 与运行时同口径（正式图 → characters/<id>_down 派生）
	col.add_child(tr)
	var label := Label.new()
	label.text = base
	col.add_child(label)
	cell.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_select(base))
	return cell


func _select(p: String) -> void:
	_sel = p
	_field.set_value(p)   # 基名 = 池内存储格式；预览经 portrait_path 解析
	_mark_sel()


## 手动路径/拖入/速选 → 选中值（字段已按池内外映射为存储格式）
func _on_field_changed(v: String) -> void:
	_sel = v
	_mark_sel()


func _mark_sel() -> void:
	for base: String in _cells:
		var style: StyleBoxFlat = _cells[base].get_theme_stylebox("panel") as StyleBoxFlat
		if style != null:
			style.border_color = COLOR_ON if base == _sel else COLOR_OFF


func _on_confirmed() -> void:
	portrait_picked.emit(_sel)
