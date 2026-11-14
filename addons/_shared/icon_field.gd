@tool
extends HBoxContainer
## 图标/头像资源字段（共享编辑器控件，2026-11-08）：
## 仿 Godot 资源选取器交互的复合字段——预览块 + 可手改文本 + 「文件…」浏览（EditorFileDialog）+
## 「▼」速选（候选目录扫描 + 最近使用，persist EditorSettings）+ 文件系统面板拖入。
## 值仍是字符串（与策划表存量格式完全兼容）：emoji / res:// 完整路径 / _pool/<名> / URL / 空。
##
## 预览块边框 = 校验状态：绿 = 解析出贴图，红 = 路径类值但文件缺失，灰 = emoji/空/URL/裸回退。
## 分类判定走 IconDB.classify_value（与运行时同一份口径，headless 可测）。
##
## 用法：
##   const IconField = preload("res://addons/_shared/icon_field.gd")
##   var f := IconField.new(); f.setup("ability_icon", "talents"); add_child(f)
##   f.value = "🔥" / f.value_changed.connect(...)
## kind：ability_icon（浏览根 assets/icons，写完整 res:// 路径）/ portrait（浏览根 assets/portraits，
##   池内文件写基名、池外写完整路径——characters.json portrait 字段存量口径不变）。

signal value_changed(value: String)

const IconDBCls = preload("res://scripts/system/icon_db.gd")

const COLOR_OK := Color(0.25, 0.68, 0.35)
const COLOR_BAD := Color(0.75, 0.27, 0.24)
const COLOR_NEUTRAL := Color(0.23, 0.25, 0.28)
const RECENT_KEY := "game01/icon_field_recent"
const IMG_EXTS := ["png", "jpg", "jpeg", "svg", "webp"]
const QUICK_SCAN_CAP := 100

var _kind := "ability_icon"
var _category := "talents"
var _root := "res://assets/icons"
var _store_basename := false        # portrait：池内文件存基名

var _value := ""
var _syncing := false

var _preview_box: PanelContainer
var _preview_center: CenterContainer
var _edit: LineEdit
var _dlg: EditorFileDialog
var _menu: PopupMenu
var _icon_db := IconDBCls.new()


func _init() -> void:
	# 预览块
	_preview_box = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.14, 0.17)
	style.set_border_width_all(2)
	style.border_color = COLOR_NEUTRAL
	style.set_corner_radius_all(4)
	_preview_box.add_theme_stylebox_override("panel", style)
	_preview_box.custom_minimum_size = Vector2(44, 44)
	add_child(_preview_box)
	_preview_center = CenterContainer.new()
	_preview_center.custom_minimum_size = Vector2(40, 40)
	_preview_box.add_child(_preview_center)

	# 文本输入（保留手改能力，存量 emoji / 相对值可编）
	_edit = LineEdit.new()
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit.text_changed.connect(_on_edit_changed)
	add_child(_edit)

	# 浏览按钮
	var btn_browse := Button.new()
	btn_browse.text = "📁"
	btn_browse.tooltip_text = "浏览资源…（也可从文件系统面板直接拖图片到本字段）"
	btn_browse.pressed.connect(_on_browse)
	add_child(btn_browse)

	# 速选下拉
	var btn_menu := Button.new()
	btn_menu.text = "▼"
	btn_menu.tooltip_text = "候选目录速选 / 最近使用 / 清除"
	btn_menu.pressed.connect(_on_menu_button)
	add_child(btn_menu)
	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu_pick)
	add_child(_menu)

	# 清除按钮
	var btn_clear := Button.new()
	btn_clear.text = "✕"
	btn_clear.tooltip_text = "清除（留空 = 按 id 回退）"
	btn_clear.pressed.connect(func(): set_value(""))
	add_child(btn_clear)

	# 文件对话框（编辑器专用窗口，随字段挂载）
	_dlg = EditorFileDialog.new()
	_dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	_dlg.access = EditorFileDialog.ACCESS_RESOURCES
	_dlg.filters = ["*.png,*.jpg,*.jpeg,*.svg,*.webp ; 图片文件"]
	_dlg.title = "选择图标/图片"
	_dlg.file_selected.connect(_on_file_picked)
	add_child(_dlg)

	_refresh_preview()


## 声明字段类型：kind = ability_icon | portrait；category = 预览解析用的图标类别（ talents/skills/buffs）
func setup(kind: String, category := "") -> void:
	_kind = kind
	if category != "":
		_category = category
	match kind:
		"portrait":
			_root = "res://assets/portraits"
			_store_basename = true
			_edit.placeholder_text = " portraits/ 内选 = 存基名；外部图片 = 存完整 res:// 路径；留空 = 运行时回退"
		_:
			_root = "res://assets/icons"
			_store_basename = false
			_edit.placeholder_text = "emoji（🔥）、res:// 完整路径、_pool/<名> 或 URL；留空 = 按 id 回退"


## 当前值（字符串，与策划表字段同格式）
var value: String:
	get: return _value
	set(v): set_value(v)


func set_value(v: String) -> void:
	_value = v.strip_edges()
	if not _syncing:
		_syncing = true
		_edit.text = _value
		_syncing = false
	_refresh_preview()


# ---------------------------------------------------------------- 交互

func _on_edit_changed(t: String) -> void:
	if _syncing:
		return
	_value = t.strip_edges()
	_refresh_preview()
	value_changed.emit(_value)


func _on_browse() -> void:
	_dlg.current_dir = _root
	_dlg.popup_file_dialog()


func _on_file_picked(path: String) -> void:
	set_value(_store_path(path))
	_remember(path)


## 存储格式：portrait 且文件在池内 → 基名；其余 → 完整 res:// 路径
func _store_path(path: String) -> String:
	if _store_basename and path.get_base_dir() == _root:
		return path.get_file().get_basename()
	return path


func _on_menu_button() -> void:
	_rebuild_menu()
	_menu.reset_size()
	_menu.position = (get_screen_position() + Vector2(0, size.y)).round()
	_menu.popup()


func _rebuild_menu() -> void:
	_menu.clear()
	var id := 0
	# 最近使用
	var recent := _recent_list()
	if not recent.is_empty():
		_menu.add_label("最近使用")
		for p in recent:
			_menu.add_item(p, id)
			_menu.set_item_metadata(id, p)
			id += 1
		_menu.add_separator()
	# 候选目录扫描（单层 + 常见子目录两层，封顶）
	_menu.add_label("候选（%s）" % _root)
	var shown := 0
	for p in _scan_dir(_root, 0):
		_menu.add_item(p.trim_prefix(_root.path_join("")), id)
		_menu.set_item_metadata(id, p)
		id += 1
		shown += 1
		if shown >= QUICK_SCAN_CAP:
			break
	_menu.add_separator()
	_menu.add_item("（清除：留空按 id 回退）", id)
	_menu.set_item_metadata(id, "")


func _scan_dir(dir_path: String, depth: int) -> Array[String]:
	var out: Array[String] = []
	var d := DirAccess.open(dir_path)
	if d == null:
		return out
	var files := d.get_files()
	files.sort()
	for f in files:
		if IMG_EXTS.has(f.get_extension().to_lower()):
			out.append(dir_path.path_join(f))
	if depth < 1:
		for sub in d.get_directories():
			out.append_array(_scan_dir(dir_path.path_join(sub), depth + 1))
	return out


func _on_menu_pick(id: int) -> void:
	var p: String = _menu.get_item_metadata(id)
	if p != "" and p.begins_with("res://"):
		_remember(p)
	set_value(_store_path(p) if p != "" else "")


# ---------------------------------------------------------------- 最近使用（EditorSettings 持久化）

func _recent_list() -> Array:
	var es := _editor_settings()
	if es == null or not es.has_setting(RECENT_KEY + "_" + _kind):
		return []
	return Array(es.get_setting(RECENT_KEY + "_" + _kind))


func _remember(path: String) -> void:
	var es := _editor_settings()
	if es == null:
		return
	var list := _recent_list()
	list.erase(path)
	list.push_front(path)
	while list.size() > 10:
		list.pop_back()
	es.set_setting(RECENT_KEY + "_" + _kind, list)


func _editor_settings() -> EditorSettings:
	return EditorInterface.get_editor_settings() if Engine.is_editor_hint() else null


# ---------------------------------------------------------------- 拖放（文件系统面板）

func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if typeof(data) != TYPE_DICTIONARY:
		return false
	if str(data.get("type", "")) != "files":
		return false
	var files: Array = data.get("files", [])
	for f in files:
		if IMG_EXTS.has(str(f).get_extension().to_lower()):
			return true
	return false


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	var files: Array = data.get("files", [])
	for f in files:
		if IMG_EXTS.has(str(f).get_extension().to_lower()):
			var p := str(f)
			set_value(_store_path(p))
			_remember(p)
			return


# ---------------------------------------------------------------- 预览

func _refresh_preview() -> void:
	for c in _preview_center.get_children():
		c.queue_free()
	var style: StyleBoxFlat = _preview_box.get_theme_stylebox("panel") as StyleBoxFlat
	match IconDBCls.classify_value(_value):
		IconDBCls.ValueKind.EMPTY:
			style.border_color = COLOR_NEUTRAL
			_add_caption("（无）")
		IconDBCls.ValueKind.GLYPH:
			style.border_color = COLOR_NEUTRAL
			var lbl := Label.new()
			lbl.text = _value
			lbl.add_theme_font_size_override("font_size", 24)
			_preview_center.add_child(lbl)
		IconDBCls.ValueKind.URL:
			style.border_color = COLOR_NEUTRAL
			_add_caption("URL")
		IconDBCls.ValueKind.RES_PATH, IconDBCls.ValueKind.POOL_PATH, IconDBCls.ValueKind.BARE_ID:
			var full := _value
			if not full.begins_with("res://"):
				# portrait：裸基名解析到 portraits/ 目录；ability_icon：按类别目录（含 _pool/<名>）
				full = _icon_db.portrait_path(_value) if _kind == "portrait" \
					else _icon_db.icon_path(_category, _value)
			var tex: Texture2D = _icon_db.resolve(full)
			if tex != null:
				style.border_color = COLOR_OK
				var tr := TextureRect.new()
				tr.texture = tex
				tr.custom_minimum_size = Vector2(36, 36)
				tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				_preview_center.add_child(tr)
				_preview_box.tooltip_text = full
			else:
				style.border_color = COLOR_BAD
				_add_caption("缺失")
				_preview_box.tooltip_text = "未找到文件：%s" % full


func _add_caption(t: String) -> void:
	var lbl := Label.new()
	lbl.text = t
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.modulate = Color(0.7, 0.72, 0.75)
	_preview_center.add_child(lbl)
