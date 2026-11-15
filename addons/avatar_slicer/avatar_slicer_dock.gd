@tool
extends VBoxContainer
## Avatar Slicer 主面板：选择头像合集图 -> 检测/指定网格 -> 切割 -> 保存到 res:// 并导入。

# ---------------------------------------------------------------------------
# 内部状态
# ---------------------------------------------------------------------------
var _source_path := ""
var _img: Image = null
var _preview_tex: ImageTexture = null
var _cells: Array[Rect2i] = []  # 每个头像的像素区域（自动检测或均匀模式生成）

var _auto_mode := true

# ---------------------------------------------------------------------------
# 界面控件
# ---------------------------------------------------------------------------
var _src_edit: LineEdit
var _rows: SpinBox
var _cols: SpinBox
var _cell_w: SpinBox
var _cell_h: SpinBox
var _off_x: SpinBox
var _off_y: SpinBox
var _sp_x: SpinBox
var _sp_y: SpinBox
var _inset: SpinBox
var _prefix: LineEdit
var _pattern: OptionButton
var _start_idx: SpinBox
var _out_dir: LineEdit
var _overwrite: CheckBox
var _skip_empty: CheckBox
var _write_import: CheckBox
var _auto_check: CheckBox
var _detect_btn: Button
var _slice_btn: Button
var _preview: Control
var _log_view: RichTextLabel


class Preview extends Control:
	## 预览控件：绘制原图缩放图 + 当前网格划分 + 每格序号。
	## 注意保持无类型（Variant）：宿主脚本无 class_name，
	## 静态类型化后访问 dock._xxx 会在编译期报 “Cannot find member”。
	var dock

	func _ready() -> void:
		custom_minimum_size = Vector2(0, 240)
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if dock == null or dock._preview_tex == null:
			return
		var iw: int = dock._img.get_width()
		var ih: int = dock._img.get_height()
		var s: float = min(size.x / iw, size.y / ih)
		var target := Vector2(iw, ih) * s
		var origin := (size - target) * 0.5
		draw_texture_rect(dock._preview_tex, Rect2(origin, target), false)
		var font := ThemeDB.fallback_font
		for i in dock._cells.size():
			var r: Rect2i = dock._cells[i]
			var rr := Rect2(origin + Vector2(r.position) * s, Vector2(r.size) * s)
			draw_rect(rr, Color(1.0, 0.35, 0.3), false, maxf(1.0, s))
			draw_string(font, rr.position + Vector2(4, 13), str(i + 1),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.85, 0.2))


# ---------------------------------------------------------------------------
# 构建界面
# ---------------------------------------------------------------------------
func _ready() -> void:
	name = "AvatarSlicer"
	# 宽度交给外层 ScrollContainer 拉伸，不设最小宽度，避免窄面板出现横向滚动条

	var title := Label.new()
	title.text = "头像切割器"
	title.add_theme_font_size_override("font_size", 16)
	add_child(title)
	add_child(_make_hsep())

	# --- 源图片 ---
	add_child(_section_label("1. 源图片（支持 res:// 或磁盘绝对路径）"))
	_src_edit = LineEdit.new()
	_src_edit.placeholder_text = "res://assets/portraits_sheet.png 或 C:\\...\\sheet.png"
	_src_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_src_edit.text_submitted.connect(_on_source_typed)
	var browse := Button.new()
	browse.text = "浏览…"
	browse.pressed.connect(_on_browse_source)
	var src_row := HBoxContainer.new()
	src_row.add_child(_src_edit)
	src_row.add_child(browse)
	add_child(src_row)

	# --- 网格设置 ---
	add_child(_section_label("2. 网格"))
	_auto_check = CheckBox.new()
	_auto_check.text = "自动检测网格线（适合 AI 生成、间距不均的头像表）"
	_auto_check.button_pressed = true
	_auto_check.toggled.connect(_on_auto_toggled)
	add_child(_auto_check)

	var grid := GridContainer.new()
	grid.columns = 2
	_rows = _spin(grid, "行数", 5, 1, 64)
	_cols = _spin(grid, "列数", 5, 1, 64)
	_off_x = _spin(grid, "偏移 X", 5, 0, 4096)
	_off_y = _spin(grid, "偏移 Y", 5, 0, 4096)
	_cell_w = _spin(grid, "单元宽", 246, 1, 4096)
	_cell_h = _spin(grid, "单元高", 246, 1, 4096)
	_sp_x = _spin(grid, "间距 X", 6, 0, 512)
	_sp_y = _spin(grid, "间距 Y", 6, 0, 512)
	_inset = _spin(grid, "每格内缩（去边框）", 2, 0, 64)
	for sb in [_rows, _cols, _off_x, _off_y, _cell_w, _cell_h, _sp_x, _sp_y]:
		sb.value_changed.connect(_on_uniform_changed)
	add_child(grid)

	_detect_btn = Button.new()
	_detect_btn.text = "重新检测网格线"
	_detect_btn.pressed.connect(_auto_detect)
	add_child(_detect_btn)

	# --- 预览 ---
	add_child(_section_label("3. 预览"))
	_preview = Preview.new()
	_preview.dock = self
	var pframe := PanelContainer.new()
	pframe.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pframe.add_child(_preview)
	add_child(pframe)

	# --- 输出 ---
	add_child(_section_label("4. 输出"))
	var out_grid := GridContainer.new()
	out_grid.columns = 2
	_prefix = LineEdit.new()
	_prefix.text = "avatar"
	_pattern = OptionButton.new()
	_pattern.add_item("序号  avatar_01…")
	_pattern.add_item("行列  avatar_1_1…")
	_start_idx = SpinBox.new()
	_start_idx.min_value = 0
	_start_idx.max_value = 9999
	_start_idx.value = 1
	_out_dir = LineEdit.new()
	_out_dir.text = "res://assets/avatars"
	_out_dir.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form_row(out_grid, "文件名前缀", _prefix)
	_form_row(out_grid, "命名方式", _pattern)
	_form_row(out_grid, "起始序号", _start_idx)
	_form_row(out_grid, "输出目录", _out_dir)
	add_child(out_grid)

	var dir_browse := Button.new()
	dir_browse.text = "选择 res:// 目录…"
	dir_browse.pressed.connect(_on_browse_out_dir)
	add_child(dir_browse)

	_overwrite = CheckBox.new()
	_overwrite.text = "覆盖已存在的文件"
	_overwrite.button_pressed = true
	add_child(_overwrite)

	_skip_empty = CheckBox.new()
	_skip_empty.text = "跳过空白格（整格为背景色的格子）"
	_skip_empty.button_pressed = true
	add_child(_skip_empty)

	_write_import = CheckBox.new()
	_write_import.text = "生成 .import（关闭 mipmap，省显存）"
	_write_import.button_pressed = true
	add_child(_write_import)

	_slice_btn = Button.new()
	_slice_btn.text = "开始切割并导入"
	_slice_btn.custom_minimum_size = Vector2(0, 36)
	var sb_font := _slice_btn.get_theme_font_size("font_size")
	_slice_btn.add_theme_font_size_override("font_size", sb_font + 2)
	_slice_btn.pressed.connect(_slice_all)
	add_child(_slice_btn)

	_log_view = RichTextLabel.new()
	_log_view.custom_minimum_size = Vector2(0, 90)
	_log_view.bbcode_enabled = true
	_log_view.scroll_following = true
	_log_view.selection_enabled = true
	add_child(_log_view)

	_on_auto_toggled(true)
	_log("选择一张头像合集图开始。当前图片为 5x5 时，推荐直接用「自动检测网格线」。")


# ---------------------------------------------------------------------------
# UI 辅助
# ---------------------------------------------------------------------------
func _section_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 13)
	return l


func _make_hsep() -> HSeparator:
	return HSeparator.new()


func _spin(parent: Container, label: String, value: int, mn: int, mx: int) -> SpinBox:
	var l := Label.new()
	l.text = label
	parent.add_child(l)
	var sb := SpinBox.new()
	sb.min_value = mn
	sb.max_value = mx
	sb.value = value
	sb.allow_greater = true
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(sb)
	return sb


func _form_row(parent: Container, label: String, control: Control) -> void:
	var l := Label.new()
	l.text = label
	parent.add_child(l)
	parent.add_child(control)


func _log(msg: String, color: Color = Color(0.85, 0.85, 0.85)) -> void:
	_log_view.append_text("[color=#%s]%s[/color]\n" % [color.to_html(false), msg])


# ---------------------------------------------------------------------------
# 源图片加载
# ---------------------------------------------------------------------------
func _on_browse_source() -> void:
	var dlg := EditorFileDialog.new()
	dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	dlg.access = EditorFileDialog.ACCESS_FILESYSTEM  # 允许选择 Downloads 等项目外路径
	dlg.add_filter("*.png, *.jpg, *.jpeg, *.webp ; 图片文件")
	dlg.file_selected.connect(func(p: String) -> void:
		_src_edit.text = p
		_load_source(p))
	add_child(dlg)
	dlg.popup_centered_ratio(0.7)


func _on_source_typed(p: String) -> void:
	_load_source(p.strip_edges())


func _load_source(p: String) -> void:
	if p.is_empty():
		return
	var abs := p
	if p.begins_with("res://") or p.begins_with("user://"):
		abs = ProjectSettings.globalize_path(p)
	var img := Image.load_from_file(abs)
	if img == null or img.is_empty():
		_log("加载失败：%s" % p, Color(1, 0.4, 0.35))
		return
	_source_path = p
	_img = img
	# 统一转为 RGBA8：保证 blit_rect 源/目标格式一致，且 get_pixel 取值稳定
	if _img.get_format() != Image.FORMAT_RGBA8:
		_img.convert(Image.FORMAT_RGBA8)
	_preview_tex = ImageTexture.create_from_image(_img)
	_log("已加载：%s（%d x %d）" % [p, _img.get_width(), _img.get_height()], Color(0.5, 1, 0.5))
	if _auto_mode:
		_auto_detect()
	else:
		_rebuild_uniform_cells()
	_preview.queue_redraw()


# ---------------------------------------------------------------------------
# 网格计算
# ---------------------------------------------------------------------------
func _on_auto_toggled(pressed: bool) -> void:
	_auto_mode = pressed
	for sb in [_rows, _cols, _off_x, _off_y, _cell_w, _cell_h, _sp_x, _sp_y]:
		sb.editable = not pressed
	_detect_btn.disabled = not pressed
	if pressed and _img != null:
		_auto_detect()
	elif not pressed:
		_rebuild_uniform_cells()
	_preview.queue_redraw()


func _on_uniform_changed(_v: float) -> void:
	if not _auto_mode:
		_rebuild_uniform_cells()
		_preview.queue_redraw()


func _rebuild_uniform_cells() -> void:
	_cells.clear()
	var ox := int(_off_x.value)
	var oy := int(_off_y.value)
	var cw := int(_cell_w.value)
	var ch := int(_cell_h.value)
	var sx := int(_sp_x.value)
	var sy := int(_sp_y.value)
	for r in int(_rows.value):
		for c in int(_cols.value):
			_cells.append(Rect2i(ox + c * (cw + sx), oy + r * (ch + sy), cw, ch))


## 引导式网格线检测：已知行数/列数，在每条“理论分隔线”附近
## （带宽 ±30%）搜索背景色占比最高的列/行作为实际分隔线。
## AI 生成的头像表间距不均匀、分隔带内常有装饰线，
## 纯阈值分组容易漏线/断线，按带内取局部最大值更稳。
func _auto_detect() -> void:
	_cells.clear()
	if _img == null:
		_log("请先加载源图片。", Color(1, 0.6, 0.3))
		return
	var img := _img  # 加载时已统一为 RGBA8
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var bg_pixel := img.get_pixel(2, 2)
	var bg_r := int(bg_pixel.r * 255.0)
	var bg_g := int(bg_pixel.g * 255.0)
	var bg_b := int(bg_pixel.b * 255.0)

	var col_bg := PackedFloat32Array()
	col_bg.resize(w)
	var row_bg := PackedFloat32Array()
	row_bg.resize(h)
	var step := 2  # 仅垂直方向隔点采样提速；剖面轴必须逐像素，1px 宽的网格线会整体落在奇/偶一侧
	# 第一遍：列剖面（遍历所有列，避免漏掉奇数列上的 1px 分隔线）
	for x in range(w):
		var hits := 0
		var xo := x * 4
		for y in range(0, h, step):
			var o := y * w * 4 + xo
			var d := (absi(int(data[o]) - bg_r)
				+ absi(int(data[o + 1]) - bg_g)
				+ absi(int(data[o + 2]) - bg_b))
			if d < 24:
				hits += 1
		col_bg[x] = float(hits) / float(h / step + 1)
	# 第二遍：行剖面
	for y in range(h):
		var hits := 0
		var yo := y * w * 4
		for x in range(0, w, step):
			var o := yo + x * 4
			var d := (absi(int(data[o]) - bg_r)
				+ absi(int(data[o + 1]) - bg_g)
				+ absi(int(data[o + 2]) - bg_b))
			if d < 24:
				hits += 1
		row_bg[y] = float(hits) / float(w / step + 1)

	# 每条理论分隔线位置 = k * 总长 / 数量，在 ±30% 带内取背景占比最高的列/行
	var v_seps := _guided_separators(col_bg, w, int(_cols.value))
	var h_seps := _guided_separators(row_bg, h, int(_rows.value))

	# 每格再向内缩 1px，去掉分隔线残留；用户可在“每格内缩”上追加
	var x_bounds: Array[int] = [0]
	for s in v_seps:
		x_bounds.append(mini(s + 1, w))
	x_bounds.append(w)
	var y_bounds: Array[int] = [0]
	for s in h_seps:
		y_bounds.append(mini(s + 1, h))
	y_bounds.append(h)

	for r in int(_rows.value):
		for c in int(_cols.value):
			var x0: int = x_bounds[c]
			var x1: int = x_bounds[c + 1]
			var y0: int = y_bounds[r]
			var y1: int = y_bounds[r + 1]
			if x1 - x0 > 2 and y1 - y0 > 2:
				_cells.append(Rect2i(x0 + 1, y0 + 1, x1 - x0 - 2, y1 - y0 - 2))

	_preview.queue_redraw()
	var expect := int(_rows.value) * int(_cols.value)
	if _cells.size() == expect:
		_log("检测完成：%d 个格子（%d 行 x %d 列）。" % [_cells.size(), _rows.value, _cols.value], Color(0.5, 1, 0.5))
	else:
		var msg := ("检测完成：%d 个格子，与 %d 行 x %d 列 = %d 不一致，"
			+ "请检查预览或改用「均匀模式」微调。") % [_cells.size(), _rows.value, _cols.value, expect]
		_log(msg, Color(1, 0.7, 0.3))


## 在每条理论分隔线 ±30% 带宽内，返回背景占比最高的采样列/行索引。
func _guided_separators(profile: PackedFloat32Array, length: int, count: int) -> Array[int]:
	var seps: Array[int] = []
	var band := float(length) / count
	for k in range(1, count):
		var center := int(k * band)
		var lo := maxi(0, int(center - band * 0.30))
		var hi := mini(length - 1, int(center + band * 0.30))
		var best := lo
		for i in range(lo, hi + 1):
			if profile[i] > profile[best]:
				best = i
		seps.append(best)
	return seps


# ---------------------------------------------------------------------------
# 输出目录选择
# ---------------------------------------------------------------------------
func _on_browse_out_dir() -> void:
	var dlg := EditorFileDialog.new()
	dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_DIR
	dlg.access = EditorFileDialog.ACCESS_RESOURCES
	dlg.dir_selected.connect(func(p: String) -> void:
		_out_dir.text = p)
	add_child(dlg)
	dlg.popup_centered_ratio(0.7)


# ---------------------------------------------------------------------------
# 切割
# ---------------------------------------------------------------------------
func _slice_all() -> void:
	if _img == null:
		_log("请先加载源图片。", Color(1, 0.4, 0.35))
		return
	if _cells.is_empty():
		_log("没有可切割的格子，请先检测网格。", Color(1, 0.4, 0.35))
		return
	var out_dir: String = _out_dir.text.strip_edges()
	if not out_dir.begins_with("res://"):
		_log("输出目录必须是项目内的 res:// 路径，否则无法导入。", Color(1, 0.4, 0.35))
		return
	var abs_dir := ProjectSettings.globalize_path(out_dir)
	if DirAccess.make_dir_recursive_absolute(abs_dir) != OK:
		_log("无法创建输出目录：%s" % out_dir, Color(1, 0.4, 0.35))
		return

	var inset := int(_inset.value)
	var saved := 0
	var skipped := 0
	for i in _cells.size():
		var r: Rect2i = _cells[i]
		r = Rect2i(r.position + Vector2i(inset, inset), r.size - Vector2i(inset * 2, inset * 2))
		r = r.intersection(Rect2i(0, 0, _img.get_width(), _img.get_height()))  # Godot 4 的 Image 没有 get_rect()
		if r.size.x < 4 or r.size.y < 4:
			_log("第 %d 格尺寸过小，已跳过。" % [i + 1], Color(1, 0.7, 0.3))
			skipped += 1
			continue
		if _skip_empty.button_pressed and _is_empty_cell(r):
			skipped += 1
			continue
		var cell := Image.create(r.size.x, r.size.y, false, Image.FORMAT_RGBA8)
		cell.blit_rect(_img, r, Vector2i.ZERO)
		var fname := _make_name(i) + ".png"
		var res_path: String = out_dir.path_join(fname)
		if not _overwrite.button_pressed and FileAccess.file_exists(res_path):
			skipped += 1
			continue
		var err := cell.save_png(abs_dir.path_join(fname))
		if err != OK:
			_log("保存失败（%s）：%s" % [error_string(err), fname], Color(1, 0.4, 0.35))
			skipped += 1
			continue
		if _write_import.button_pressed:
			_write_import_file(res_path)
		saved += 1

	EditorInterface.get_resource_filesystem().scan()
	_log(("完成：保存 %d 张，跳过 %d 张。已触发资源库扫描，导入完成后即可在 %s 使用。")
		% [saved, skipped, out_dir], Color(0.5, 1, 0.5))


func _make_name(i: int) -> String:
	var prefix := _prefix.text.strip_edges()
	if prefix.is_empty():
		prefix = "avatar"
	if _pattern.selected == 0:
		return "%s_%02d" % [prefix, int(_start_idx.value) + i]
	var cols: int = maxi(1, int(_cols.value))
	var row: int = i / cols + 1
	var col: int = i % cols + 1
	return "%s_%d_%d" % [prefix, row, col]


## 采样判断该格是否整格为背景色（空白格）。
func _is_empty_cell(r: Rect2i) -> bool:
	var corner := _img.get_pixel(0, 0)
	var cr := int(corner.r * 255.0)
	var cg := int(corner.g * 255.0)
	var cb := int(corner.b * 255.0)
	for y in range(r.position.y, r.end.y, 4):
		for x in range(r.position.x, r.end.x, 4):
			var p := _img.get_pixel(x, y)
			if (absi(int(p.r * 255.0) - cr)
				+ absi(int(p.g * 255.0) - cg)
				+ absi(int(p.b * 255.0) - cb) >= 24):
				return false
	return true


## 手写 Godot 4 的 .import 文件：
##   1. dest 文件名后缀 = md5(res:// 源路径)，与编辑器自身规则一致，可提前声明；
##   2. 若声明的 .ctex 尚不存在，编辑器扫描时会按本文件参数补齐导入；
##   3. 低像素/像素风头像建议关 mipmap（显存占用降为 1/3），
##      滤波在 Godot 4 已移至项目设置 rendering/textures/canvas_textures/default_texture_filter，
##      或按 CanvasItem 单独设置 texture_filter。
func _write_import_file(src_res_path: String) -> void:
	var path_md5 := src_res_path.md5_text()
	var base := src_res_path.get_file()
	var ctex := "res://.godot/imported/%s-%s.ctex" % [base, path_md5]

	var cfg := ConfigFile.new()
	cfg.set_value("remap", "importer", "texture")
	cfg.set_value("remap", "type", "CompressedTexture2D")
	cfg.set_value("remap", "path", ctex)
	cfg.set_value("remap", "metadata", {"vram_texture": false})
	cfg.set_value("deps", "source_file", src_res_path)
	cfg.set_value("deps", "dest_files", PackedStringArray([ctex]))
	var params := {
		"compress/mode": 0,
		"compress/high_quality": false,
		"compress/lossy_quality": 0.7,
		"compress/hdr_compression": 1,
		"compress/normal_map": 0,
		"compress/channel_pack": 0,
		"mipmaps/generate": false,
		"mipmaps/limit": -1,
		"roughness/mode": 0,
		"roughness/src_normal": "",
		"process/fix_alpha_border": true,
		"process/premult_alpha": false,
		"process/normal_map_invert_y": false,
		"process/hdr_as_srgb": false,
		"process/hdr_clamp_exposure": false,
		"process/size_limit": 0,
		"detect_3d/compress_to": 1,
	}
	for k in params:
		cfg.set_value("params", k, params[k])
	var import_path := src_res_path + ".import"
	cfg.save(ProjectSettings.globalize_path(import_path))
