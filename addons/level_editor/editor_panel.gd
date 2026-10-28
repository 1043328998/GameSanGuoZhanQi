@tool
extends VBoxContainer
## 关卡编辑器 dock 面板（3A-1）：工具栏（新建/打开/保存）+ 笔刷控制 + 画布 + 状态栏。
## 本体不含编辑器 API，可被插件或 headless 测试直接实例化。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const LevelCanvas = preload("res://addons/level_editor/level_canvas.gd")

var data: RefCounted = null  # LevelData
var canvas: Control
var current_path := ""
var dirty := false

# 笔刷状态
var brush_type := "forest"  # plain / forest / obstacle（plain#1 = 擦除语义）
var brush_h := 1

# 控件
var _name_edit: LineEdit
var _type_opt: OptionButton
var _h_opt: OptionButton
var _status: Label
var _open_dlg: FileDialog
var _save_dlg: FileDialog
var _new_dlg: ConfirmationDialog
var _new_name: LineEdit
var _new_w: SpinBox
var _new_h: SpinBox


func _ready() -> void:
	custom_minimum_size = Vector2(300, 400)
	_build_ui()
	_new_level()  # 启动即给一块空白画布，打开/新建再换


# ---------------- UI 装配 ----------------

func _build_ui() -> void:
	# 工具栏
	var bar := HBoxContainer.new()
	for spec: Array in [["新建", _on_new], ["打开…", _on_open], ["保存", _on_save], ["另存为…", _on_save_as]]:
		var b := Button.new()
		b.text = spec[0]
		b.pressed.connect(spec[1])
		bar.add_child(b)
	add_child(bar)
	# 关卡名
	var name_row := HBoxContainer.new()
	name_row.add_child(_mk_label("名称"))
	_name_edit = LineEdit.new()
	_name_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(_on_name_changed)
	name_row.add_child(_name_edit)
	add_child(name_row)
	# 笔刷
	var brush_row := HBoxContainer.new()
	brush_row.add_child(_mk_label("笔刷"))
	_type_opt = OptionButton.new()
	for spec: Array in [["forest", "森林"], ["obstacle", "障碍"], ["plain", "平地"]]:
		_type_opt.add_item(spec[1])
		_type_opt.set_item_metadata(_type_opt.item_count - 1, spec[0])
	_type_opt.selected = 0
	_type_opt.item_selected.connect(func(i: int) -> void: brush_type = str(_type_opt.get_item_metadata(i)))
	brush_row.add_child(_type_opt)
	brush_row.add_child(_mk_label("高度"))
	_h_opt = OptionButton.new()
	var roman := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ"]
	for h in range(1, 5):
		_h_opt.add_item(roman[h - 1])
		_h_opt.set_item_metadata(_h_opt.item_count - 1, h)
	_h_opt.selected = 0
	_h_opt.item_selected.connect(func(i: int) -> void: brush_h = int(_h_opt.get_item_metadata(i)))
	brush_row.add_child(_h_opt)
	var hint := _mk_label("  左键画/右键擦 · 滚轮缩放 · 中键平移")
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	brush_row.add_child(hint)
	add_child(brush_row)
	# 画布
	canvas = LevelCanvas.new()
	canvas.size_flags_vertical = SIZE_EXPAND_FILL
	canvas.paint_requested.connect(_on_paint)
	canvas.erase_requested.connect(_on_erase)
	add_child(canvas)
	# 状态栏
	_status = Label.new()
	_status.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	add_child(_status)
	# 对话框
	_open_dlg = _mk_file_dlg(FileDialog.FILE_MODE_OPEN_FILE, _on_open_path)
	_save_dlg = _mk_file_dlg(FileDialog.FILE_MODE_SAVE_FILE, _on_save_path)
	_new_dlg = ConfirmationDialog.new()
	_new_dlg.title = "新建关卡"
	var form := VBoxContainer.new()
	_new_name = LineEdit.new()
	_new_name.text = "新关卡"
	_new_name.placeholder_text = "关卡名"
	form.add_child(_new_name)
	_new_w = SpinBox.new()
	_new_w.min_value = 4
	_new_w.max_value = 40
	_new_w.value = 12
	_new_w.prefix = "宽 "
	form.add_child(_new_w)
	_new_h = SpinBox.new()
	_new_h.min_value = 4
	_new_h.max_value = 40
	_new_h.value = 10
	_new_h.prefix = "高 "
	form.add_child(_new_h)
	_new_dlg.add_child(form)
	_new_dlg.confirmed.connect(_on_new_confirmed)
	add_child(_new_dlg)


func _mk_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _mk_file_dlg(mode: FileDialog.FileMode, on_path: Callable) -> FileDialog:
	var d := FileDialog.new()
	d.file_mode = mode
	d.access = FileDialog.ACCESS_RESOURCES
	d.filters = PackedStringArray(["*.json ; 关卡 JSON"])
	d.current_dir = "res://levels"
	d.size = Vector2i(700, 500)
	d.file_selected.connect(on_path)
	add_child(d)
	return d


# ---------------- 数据操作（command 入口，撤销快照 3A-3 在此收口） ----------------

func _bind_level(d: RefCounted, path: String) -> void:
	data = d
	current_path = path
	dirty = false
	canvas.bind(data)
	_name_edit.text = data.get_level_name()
	_update_status()


func _new_level() -> void:
	_bind_level(LevelData.create("新关卡", LevelData.DEFAULT_WIDTH, LevelData.DEFAULT_HEIGHT), "")


func _mark_dirty() -> void:
	dirty = true
	_update_status()


func _update_status() -> void:
	if data == null:
		_status.text = "（无关卡）"
		return
	_status.text = "%s%s  ·  %d×%d" % [
		current_path if current_path != "" else "（未保存）",
		" ●" if dirty else "",
		data.get_grid_width(), data.get_grid_height()]


# ---------------- 回调 ----------------

func _on_new() -> void:
	_new_dlg.popup_centered()


func _on_new_confirmed() -> void:
	_bind_level(LevelData.create(_new_name.text, int(_new_w.value), int(_new_h.value)), "")


func _on_open() -> void:
	_open_dlg.popup_centered()


func _on_open_path(path: String) -> void:
	var d: RefCounted = LevelData.load_from_file(path)
	if d != null:
		_bind_level(d, path)


func _on_save() -> void:
	if current_path == "":
		_on_save_as()
	else:
		_do_save(current_path)


func _on_save_as() -> void:
	_save_dlg.popup_centered()


func _on_save_path(path: String) -> void:
	_do_save(path)


func _do_save(path: String) -> void:
	if data == null:
		return
	if data.save_to_file(path):
		current_path = path
		dirty = false
		_update_status()


func _on_name_changed(text: String) -> void:
	if data != null:
		data.set_level_name(text)
		_mark_dirty()


func _on_paint(x: int, y: int) -> void:
	if data != null and data.set_terrain(x, y, brush_type, brush_h):
		_mark_dirty()


func _on_erase(x: int, y: int) -> void:
	if data != null and data.erase_terrain(x, y):
		_mark_dirty()
