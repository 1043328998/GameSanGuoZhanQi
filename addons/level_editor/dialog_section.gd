@tool
extends VBoxContainer
## 对话表编辑页（2026-11-28 三期）：data/dialogs.json 可视化编辑，宿主窗 = editor_panel 的
## 「对话表」按钮弹窗。自治模型：自带 doc/dirty/保存/重载（不借面板的关卡 dirty 流——
## 对话表与关卡文档生命周期无关）。行 schema 与运行时同一份（EventRunner.norm_dialog_lines），
## 编辑直改原始行字典（norm 是展示口径，写盘保留原样未知字段，前向兼容）。
##
## 结构：id 行（下拉选对话 + 新建/重命名/复制/删除）→ 行列表（添加/删除/↑/↓）→
## 行参数表单（侧/说话人/头像下拉/显示头像/正文/文本键）→ 保存/重载 + 状态行（红字 = 校验错误）。

const DialogDataModel = preload("res://addons/level_editor/dialog_data.gd")

## 落盘/重载后发出（写盘成功或从盘重载都会让 data/dialogs.json 内容变化）：
## 宿主（editor_panel）据此刷新依赖对话表目录的界面——事件编辑区的对话/特效下拉。
signal table_saved

var _doc: Dictionary = {}
var _dirty := false
var _cur_id := ""
var _line_i := -1
var _updating := false

var _id_opt: OptionButton
var _cast_form: VBoxContainer  # 角色配置（cast）：左/右各 说话人 + 头像下拉（2026-12-01 二期）
var _lines: ItemList
var _form: VBoxContainer
var _status: Label
var _rename_dlg: ConfirmationDialog
var _rename_edit: LineEdit
var _confirm_dlg: ConfirmationDialog


func _ready() -> void:
	_build()


func _build() -> void:
	# id 行
	var id_row := HBoxContainer.new()
	id_row.add_child(_mk_label("对话"))
	_id_opt = OptionButton.new()
	_id_opt.size_flags_horizontal = SIZE_EXPAND_FILL
	_id_opt.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		_select_id(str(_id_opt.get_item_metadata(i))))
	id_row.add_child(_id_opt)
	id_row.add_child(_mk_btn("新建", _on_new_id))
	id_row.add_child(_mk_btn("重命名", _on_rename_pressed))
	id_row.add_child(_mk_btn("复制", _on_duplicate))
	id_row.add_child(_mk_btn("删除", _on_delete_id))
	add_child(id_row)
	# 角色配置（cast：对话级左/右角色，各行只选 side 即可对谈；留空 = 旧单行头像行为）
	_cast_form = VBoxContainer.new()
	add_child(_cast_form)
	# 行列表
	var line_row := HBoxContainer.new()
	line_row.add_child(_mk_label("行"))
	_lines = ItemList.new()
	_lines.custom_minimum_size = Vector2(0, 88)
	_lines.size_flags_horizontal = SIZE_EXPAND_FILL
	_lines.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		_line_i = int(_lines.get_item_metadata(i))
		_rebuild_line_form())
	line_row.add_child(_lines)
	var line_btns := VBoxContainer.new()
	line_btns.add_child(_mk_btn("添加", _on_add_line))
	line_btns.add_child(_mk_btn("删除", _on_del_line))
	line_btns.add_child(_mk_btn("↑", func() -> void: _on_move_line(-1)))
	line_btns.add_child(_mk_btn("↓", func() -> void: _on_move_line(1)))
	line_row.add_child(line_btns)
	add_child(line_row)
	# 行参数表单
	_form = VBoxContainer.new()
	add_child(_form)
	# 保存/重载 + 状态
	var bot := HBoxContainer.new()
	bot.add_child(_mk_btn("保存", _on_save))
	bot.add_child(_mk_btn("重载", _on_reload_pressed))
	_status = Label.new()
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bot.add_child(_status)
	add_child(bot)
	refresh()  # 首次构建即从盘加载（面板弹窗处的 refresh 变成幂等重载，无害）


# ============================================================================
# 数据流
# ============================================================================

## 打开宿主窗时调用：未改动则从盘重载（外部可能手编过 JSON），有改动保留现场
func refresh() -> void:
	if not _dirty:
		_reload()


func _reload() -> void:
	var d: DialogData = DialogDataModel.load_from_file()
	_doc = d.doc
	_dirty = false
	_cur_id = ""
	_line_i = -1
	_refresh_ids()
	_rebuild_cast_form()  # 表为空时 _refresh_ids 不会触发 _select_id，需兜底清空
	_refresh_status()
	table_saved.emit()  # 外部可能手编过 JSON：重载 = 盘内容变化，联动刷新宿主侧下拉


func _save() -> bool:
	var errs: Array = DialogDataModel.validate_table(_doc)
	if not errs.is_empty():
		_refresh_status(errs)
		return false
	var d := DialogDataModel.new()
	d.doc = _doc
	if not d.save_to_file():
		_refresh_status(["写入失败（见输出面板）"])
		return false
	_dirty = false
	_refresh_status()
	table_saved.emit()
	return true


func _mark_dirty() -> void:
	_dirty = true
	_refresh_status()


## 状态行：脏标记 + 校验错误（前 3 条 + 计数，红字）
func _refresh_status(errs: Array = []) -> void:
	var parts: Array[String] = []
	parts.append("● 未保存" if _dirty else "已保存")
	var verrs: Array = errs if not errs.is_empty() else DialogDataModel.validate_table(_doc)
	if not verrs.is_empty():
		var tail: Array = verrs.slice(0, 3)
		var s := "；".join(tail) + (" 等 %d 条" % verrs.size() if verrs.size() > 3 else "")
		parts.append(s)
		_status.add_theme_color_override("font_color", Color(0.9, 0.3, 0.25))
	else:
		_status.remove_theme_color_override("font_color")
	_status.text = "　".join(parts)


func _confirm(title: String, body: String, on_ok: Callable) -> void:
	if _confirm_dlg == null:
		_confirm_dlg = ConfirmationDialog.new()
		add_child(_confirm_dlg)
	_confirm_dlg.title = title
	_confirm_dlg.dialog_text = body
	# 复用前清旧连接（ConfirmationDialog.confirmed 可多次 connect）
	for c: Dictionary in _confirm_dlg.confirmed.get_connections():
		_confirm_dlg.confirmed.disconnect(c["callable"])
	_confirm_dlg.confirmed.connect(on_ok, CONNECT_ONE_SHOT)
	_confirm_dlg.popup_centered()


# ============================================================================
# 对话 id 管理
# ============================================================================

func _refresh_ids() -> void:
	_updating = true
	_id_opt.clear()
	var d := DialogDataModel.new()
	d.doc = _doc
	var ids: Array = d.ids()
	for id: String in ids:
		_id_opt.add_item(id)
		_id_opt.set_item_metadata(_id_opt.item_count - 1, id)
	_updating = false
	if _cur_id != "" and _doc.has(_cur_id):
		_select_id(_cur_id)
	elif not ids.is_empty():
		_select_id(ids[0])
	else:
		_cur_id = ""
		_refresh_line_list()


func _select_id(id: String) -> void:
	_cur_id = id
	_line_i = -1
	_updating = true
	for i: int in _id_opt.item_count:
		if str(_id_opt.get_item_metadata(i)) == id:
			_id_opt.select(i)
			break
	_updating = false
	_rebuild_cast_form()
	_refresh_line_list()


func _on_new_id() -> void:
	var id := DialogDataModel.suggest_id(_doc)
	_doc[id] = {"lines": [{"side": "left", "speaker": "", "text": ""}]}
	_mark_dirty()
	_refresh_ids()
	_select_id(id)


func _on_rename_pressed() -> void:
	if _cur_id == "":
		return
	if _rename_dlg == null:
		_rename_dlg = ConfirmationDialog.new()
		_rename_dlg.title = "重命名对话 id"
		_rename_edit = LineEdit.new()
		_rename_edit.custom_minimum_size = Vector2(240, 0)
		_rename_dlg.add_child(_rename_edit)
		add_child(_rename_dlg)
	_rename_edit.text = _cur_id
	_rename_dlg.popup_centered()
	_rename_edit.grab_focus()
	for c: Dictionary in _rename_dlg.confirmed.get_connections():
		_rename_dlg.confirmed.disconnect(c["callable"])
	_rename_dlg.confirmed.connect(_do_rename, CONNECT_ONE_SHOT)


func _do_rename() -> void:
	var nid := _rename_edit.text.strip_edges()
	if nid == "" or nid == _cur_id or _doc.has(nid):
		_refresh_status(["重命名：id 为空或已存在"])
		return
	_doc[nid] = _doc[_cur_id]
	_doc.erase(_cur_id)
	_mark_dirty()
	_refresh_ids()
	_select_id(nid)


func _on_duplicate() -> void:
	if _cur_id == "":
		return
	var nid := DialogDataModel.suggest_id(_doc)
	_doc[nid] = (_doc[_cur_id] as Dictionary).duplicate(true)
	_mark_dirty()
	_refresh_ids()
	_select_id(nid)


func _on_delete_id() -> void:
	if _cur_id == "":
		return
	_confirm("删除对话", "删除 '%s'？（保存前可从重载恢复）" % _cur_id, _do_delete_id)


func _do_delete_id() -> void:
	_doc.erase(_cur_id)
	_cur_id = ""
	_mark_dirty()
	_refresh_ids()


# ============================================================================
# 角色配置（cast：对话级左/右角色，2026-12-01 二期）
# ============================================================================

## 当前对话某侧的 cast 原始字典（缺省空；只读引用，写走 _set_cast_field）
func _cast_cfg(side: String) -> Dictionary:
	if _cur_id == "" or not _doc.has(_cur_id):
		return {}
	var cfg: Variant = (_doc[_cur_id] as Dictionary).get(side, null)
	return cfg if typeof(cfg) == TYPE_DICTIONARY else {}


## 写 cast 字段：空值删键；整侧配空则删掉该侧顶层键（落盘不留空壳）
func _set_cast_field(side: String, field: String, value: String) -> void:
	if _cur_id == "" or not _doc.has(_cur_id):
		return
	var cfg := (_cast_cfg(side) as Dictionary).duplicate()
	if value == "":
		cfg.erase(field)
	else:
		cfg[field] = value
	var def: Dictionary = _doc[_cur_id]
	if cfg.is_empty():
		def.erase(side)
	else:
		def[side] = cfg
	_mark_dirty()


## 重建角色配置表单：左/右各一行 = 说话人输入框 + 头像下拉（缺失资源标红字提示）。
## _cast_form 为 null 直接返回：编辑器热重载脚本后旧实例不会重跑 _build()，
## 关窗重开（重建页签）即恢复；此处守卫只为不刷错误。
func _rebuild_cast_form() -> void:
	if _cast_form == null:
		return
	_clear_box(_cast_form)
	if _cur_id == "" or not _doc.has(_cur_id):
		return
	var names: Array = DialogDataModel.portrait_names()
	for side: String in ["left", "right"]:
		var row := HBoxContainer.new()
		row.add_child(_mk_label("左角色" if side == "left" else "右角色"))
		var cfg := _cast_cfg(side)
		var spk_edit := LineEdit.new()
		spk_edit.size_flags_horizontal = SIZE_EXPAND_FILL
		spk_edit.placeholder_text = "说话人（可空，留空行级再填）"
		spk_edit.text = str(cfg.get("speaker", ""))
		spk_edit.text_changed.connect(func(t: String) -> void:
			if _updating:
				return
			_set_cast_field(side, "speaker", t))
		row.add_child(spk_edit)
		var por_opt := OptionButton.new()
		por_opt.add_item("头像：无")
		var cur := str(cfg.get("portrait", ""))
		var pool: Array = names.duplicate()
		if cur != "" and not pool.has(cur):
			pool.append(cur + "（缺失）")
		var sel := 0
		for n: String in pool:
			por_opt.add_item(n)
			if n == cur or n == cur + "（缺失）":
				sel = por_opt.item_count - 1
		por_opt.select(sel)
		por_opt.item_selected.connect(func(i: int) -> void:
			if _updating or i <= 0:
				return
			_set_cast_field(side, "portrait",
				por_opt.get_item_text(i).replace("（缺失）", "")))
		row.add_child(por_opt)
		_cast_form.add_child(row)


# ============================================================================
# 行列表与行参数
# ============================================================================

func _refresh_line_list() -> void:
	_updating = true
	_lines.clear()
	var d := DialogDataModel.new()
	d.doc = _doc
	var lines: Array = d.get_lines(_cur_id)
	for j: int in lines.size():
		var a: Dictionary = lines[j] if typeof(lines[j]) == TYPE_DICTIONARY else {}
		_lines.add_item("%d: %s" % [j, _line_brief(a)])
		_lines.set_item_metadata(_lines.item_count - 1, j)
	if _line_i >= 0 and _line_i < lines.size():
		var idx := -1
		for i: int in _lines.item_count:
			if int(_lines.get_item_metadata(i)) == _line_i:
				idx = i
				break
		if idx >= 0:
			_lines.select(idx)
	else:
		_line_i = -1
	_updating = false
	_rebuild_line_form()


## 单行摘要（列表项展示口径：侧 + 说话人 + 正文/文本键前 18 字）
func _line_brief(a: Dictionary) -> String:
	var brief := str(a.get("speaker", ""))
	var body := str(a.get("text", a.get("text_key", "")))
	if body.length() > 18:
		body = body.substr(0, 18) + "…"
	return "[%s] %s %s" % [str(a.get("side", "")), brief, body]


## 只更新行列表里第 j 行的摘要文本——打字时（text_changed）用它刷新预览，
## 不重建表单：重建会把正聚焦的输入框 queue_free 掉，导致每输入一字就丢焦点。
func _update_line_item(j: int) -> void:
	var lines := _cur_lines()
	if j < 0 or j >= lines.size():
		return
	var a: Dictionary = lines[j] if typeof(lines[j]) == TYPE_DICTIONARY else {}
	for i: int in _lines.item_count:
		if int(_lines.get_item_metadata(i)) == j:
			_lines.set_item_text(i, "%d: %s" % [j, _line_brief(a)])
			return


func _cur_lines() -> Array:
	var d := DialogDataModel.new()
	d.doc = _doc
	return d.get_lines(_cur_id)


func _cur_line() -> Dictionary:
	var lines := _cur_lines()
	if _line_i < 0 or _line_i >= lines.size() or typeof(lines[_line_i]) != TYPE_DICTIONARY:
		return {}
	return lines[_line_i]


func _on_add_line() -> void:
	if _cur_id == "":
		return
	var d := DialogDataModel.new()
	d.doc = _doc
	var lines: Array = d.get_lines(_cur_id)
	lines.append({"side": "left", "speaker": "", "text": ""})
	_doc[_cur_id]["lines"] = lines
	_line_i = lines.size() - 1
	_mark_dirty()
	_refresh_line_list()


func _on_del_line() -> void:
	var lines := _cur_lines()
	if _line_i < 0 or _line_i >= lines.size():
		return
	lines.remove_at(_line_i)
	_line_i = mini(_line_i, lines.size() - 1)
	_mark_dirty()
	_refresh_line_list()


func _on_move_line(delta: int) -> void:
	var lines := _cur_lines()
	var to := _line_i + delta
	if _line_i < 0 or to < 0 or to >= lines.size():
		return
	var tmp: Variant = lines[_line_i]
	lines[_line_i] = lines[to]
	lines[to] = tmp
	_line_i = to
	_mark_dirty()
	_refresh_line_list()


func _rebuild_line_form() -> void:
	_clear_box(_form)
	var line := _cur_line()
	if line.is_empty():
		return
	_updating = true
	# 侧（无 = 旁白行，两侧头像均隐藏）
	var side_row := HBoxContainer.new()
	side_row.add_child(_mk_label("侧"))
	var side := OptionButton.new()
	for spec: Array in [["", "无（旁白）"], ["left", "左"], ["right", "右"]]:
		side.add_item(spec[1])
		side.set_item_metadata(side.item_count - 1, spec[0])
	var cur_side := str(line.get("side", ""))
	for i: int in side.item_count:
		if str(side.get_item_metadata(i)) == cur_side:
			side.select(i)
	side.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		var v := str(side.get_item_metadata(i))
		if v == "":
			line.erase("side")
		else:
			line["side"] = v
		_mark_dirty()
		_refresh_line_list())
	side_row.add_child(side)
	_form.add_child(side_row)
	# 说话人
	var spk := HBoxContainer.new()
	spk.add_child(_mk_label("说话人"))
	var spk_edit := LineEdit.new()
	spk_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	spk_edit.text = str(line.get("speaker", ""))
	spk_edit.text_changed.connect(func(t: String) -> void:
		if _updating:
			return
		if t == "":
			line.erase("speaker")
		else:
			line["speaker"] = t
		_mark_dirty()
		_update_line_item(_line_i))
	spk.add_child(spk_edit)
	_form.add_child(spk)
	# 头像（自由文本 + 资源名下拉）
	var por := HBoxContainer.new()
	por.add_child(_mk_label("头像"))
	var por_edit := LineEdit.new()
	por_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	por_edit.placeholder_text = "assets/portraits/ 下的资源名（可空）"
	por_edit.text = str(line.get("portrait", ""))
	por_edit.text_changed.connect(func(t: String) -> void:
		if _updating:
			return
		if t == "":
			line.erase("portrait")
		else:
			line["portrait"] = t
		_mark_dirty())
	por.add_child(por_edit)
	var names: Array = DialogDataModel.portrait_names()
	var cur_por := str(line.get("portrait", ""))
	if cur_por != "" and not names.has(cur_por):
		names.append(cur_por + "（缺失）")
	if not names.is_empty():
		var por_opt := OptionButton.new()
		por_opt.add_item("▼")
		for n: String in names:
			por_opt.add_item(n)
		por_opt.item_selected.connect(func(i: int) -> void:
			if _updating or i <= 0:
				return
			_updating = true
			por_edit.text = por_opt.get_item_text(i).replace("（缺失）", "")
			_updating = false
			por_edit.text_changed.emit(por_edit.text)
			por_opt.select(0))
		por.add_child(por_opt)
	_form.add_child(por)
	# 显示头像（默认显示；勾选去掉 = show_portrait:false 内心独白/转述）
	var show := CheckBox.new()
	show.text = "显示头像"
	show.button_pressed = bool(line.get("show_portrait", true))
	show.toggled.connect(func(on: bool) -> void:
		if _updating:
			return
		if on:
			line.erase("show_portrait")
		else:
			line["show_portrait"] = false
		_mark_dirty())
	_form.add_child(show)
	# 正文（多行，自动换行）
	var txt := HBoxContainer.new()
	txt.add_child(_mk_label("正文"))
	var txt_edit := TextEdit.new()
	txt_edit.custom_minimum_size = Vector2(0, 56)
	txt_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	txt_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	txt_edit.text = str(line.get("text", ""))
	txt_edit.text_changed.connect(func() -> void:
		if _updating:
			return
		if txt_edit.text == "":
			line.erase("text")
		else:
			line["text"] = txt_edit.text
		_mark_dirty()
		_update_line_item(_line_i))
	txt.add_child(txt_edit)
	_form.add_child(txt)
	# 文本键（可选：运行时 TextDB 优先于内联 text）
	var key := HBoxContainer.new()
	key.add_child(_mk_label("文本键"))
	var key_edit := LineEdit.new()
	key_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	key_edit.placeholder_text = "（可选）TextDB 键，留空用内联正文"
	key_edit.text = str(line.get("text_key", ""))
	key_edit.text_changed.connect(func(t: String) -> void:
		if _updating:
			return
		if t == "":
			line.erase("text_key")
		else:
			line["text_key"] = t
		_mark_dirty())
	key.add_child(key_edit)
	_form.add_child(key)
	_updating = false


# ============================================================================
# 小件
# ============================================================================

func _on_save() -> void:
	_save()


func _on_reload_pressed() -> void:
	if _dirty:
		_confirm("重载对话表", "有未保存修改，重载将丢弃。确定重载？", _reload)
	else:
		_reload()


func _mk_label(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _mk_btn(t: String, on: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.pressed.connect(on)
	return b


func _clear_box(box: Container) -> void:
	for c: Variant in box.get_children():
		box.remove_child(c)
		(c as Node).queue_free()
