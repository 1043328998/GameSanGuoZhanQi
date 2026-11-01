@tool
extends VBoxContainer
## 关卡编辑器 dock 面板（3A-1 地形 + 3A-2 单位/改尺寸；2026-10-31 同步更新对齐职业数据重构）：
## 工具栏 / 模式切换 / 笔刷 / 画布 / 单位笔刷面板 / 属性检查器 / 尺寸行 / 状态栏。
## 职业下拉标注新旧体系（class_grades.json 之外的旧档案带「·旧」，新关卡勿选）；
## Lv1 属性预览对齐新数值口径（血/蓝/攻/防/技/移/射，tec 与 technique 通用）。
## 本体不含编辑器 API，可被插件或 headless 测试直接实例化。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const LevelCanvas = preload("res://addons/level_editor/level_canvas.gd")

var data: RefCounted = null  # LevelData
var canvas: Control
var current_path := ""
var dirty := false

# 模式：paint 地形笔刷 / place 单位放置 / select 选择迁移
var editor_mode := "paint"

# 地形笔刷
var brush_type := "forest"  # plain / forest / obstacle（plain#1 = 擦除语义）
var brush_h := 1

# 单位笔刷（place 模式）
var u_team := "player"
var u_class := ""
var u_level := 1
var u_size := 1
var u_skills: Array = []

# 目录（_ready 直读 data/*.json 真源）
var _classes: Array = []
var _skills: Array = []
var _profiles: Array = []
var _grades_ids: Dictionary = {}  # 新体系职业 id 集（class_grades.json；空集 = 文件缺失，不标注旧档案）

# 控件
var _name_edit: LineEdit
var _bg_edit: LineEdit
# 目标字段编辑（批次④）：胜利/失败条件文本 + 回合上限（对应关卡 JSON objectives 段）
var _obj_victory: LineEdit
var _obj_defeat: LineEdit
var _obj_limit: SpinBox
var _bg_dlg: FileDialog
var _mode_opt: OptionButton
var _type_opt: OptionButton
var _h_opt: OptionButton
var _palette: VBoxContainer          # 单位笔刷面板（place 模式可见）
var _bg_tools: HBoxContainer         # 背景取景工具行（bg 模式可见）
var _class_opt: OptionButton
var _class_preview: Label
var _team_opt: OptionButton
var _level_spin: SpinBox
var _size_opt: OptionButton
var _skills_list: ItemList
var _profile_opt: OptionButton
var _inspector: VBoxContainer        # 属性检查器（select 模式有选中时可见）
var _ins_name: LineEdit
var _ins_team: OptionButton
var _ins_class: OptionButton
var _ins_level: SpinBox
var _ins_size: OptionButton
var _ins_x: SpinBox
var _ins_y: SpinBox
var _ins_skills: ItemList
var _msg: Label
var _size_w: SpinBox
var _size_h: SpinBox
var _status: Label
var _open_dlg: FileDialog
var _save_dlg: FileDialog
var _new_dlg: ConfirmationDialog
var _new_name: LineEdit
var _new_w: SpinBox
var _new_h: SpinBox
var _resize_dlg: ConfirmationDialog
var _resize_label: Label


func _ready() -> void:
	custom_minimum_size = Vector2(300, 460)
	_load_catalogs()
	_build_ui()
	if _classes.size() > 0:
		_class_opt.select(0)
		_on_palette_class(0)  # 默认选中第一个职业：预览属性 + 回填默认技
	_new_level()  # 启动即给一块空白画布，打开/新建再换


# ---------------- 目录 ----------------

func _load_catalogs() -> void:
	var c: Variant = LevelData.load_json("res://data/classes.json")
	_classes = c if typeof(c) == TYPE_ARRAY else []
	var s: Variant = LevelData.load_json("res://data/skills.json")
	_skills = s if typeof(s) == TYPE_ARRAY else []
	var p: Variant = LevelData.load_json("res://data/ai_profiles.json")
	_profiles = []
	if typeof(p) == TYPE_DICTIONARY:
		for k: String in p:
			if not str(k).begins_with("_"):
				_profiles.append(str(k))
	_grades_ids = LevelData.load_new_system_class_ids()


## class id -> 定义；无则 {}
func _class_def(cid: String) -> Dictionary:
	for c: Dictionary in _classes:
		if str(c.get("id", "")) == cid:
			return c
	return {}


## Lv1 属性一览（直调 level_data 静态口径：血/蓝/攻/防/技/移/射，tec/technique 通用）
func _class_stats_text(cid: String) -> String:
	return LevelData.class_stats_text(_class_def(cid))


func _fill_skills_list(list: ItemList, selected: Array) -> void:
	list.clear()
	for sdef: Dictionary in _skills:
		var sid := str(sdef.get("id", ""))
		if sid.is_empty():
			continue
		list.add_item("%s（%s）" % [sdef.get("name", sid), sid])
		var idx := list.item_count - 1
		list.set_item_metadata(idx, sid)
		if selected.has(sid):
			list.select(idx, false)  # multi-select 追加选中（无 set_item_selected 方法）


func _selected_skills(list: ItemList) -> Array:
	var out: Array = []
	for i: int in list.item_count:
		if list.is_item_selected(i):
			out.append(str(list.get_item_metadata(i)))
	return out


func _fill_profiles(opt: OptionButton, current: String) -> void:
	opt.clear()
	opt.add_item("（无）")
	opt.set_item_metadata(0, "")
	var sel := 0
	for i: int in _profiles.size():
		opt.add_item(_profiles[i])
		opt.set_item_metadata(opt.item_count - 1, _profiles[i])
		if _profiles[i] == current:
			sel = opt.item_count - 1
	opt.select(sel)


# ---------------- UI 装配 ----------------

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


func _mk_team_opt() -> OptionButton:
	var opt := OptionButton.new()
	opt.add_item("玩家")
	opt.set_item_metadata(0, "player")
	opt.add_item("敌人")
	opt.set_item_metadata(1, "enemy")
	return opt


func _mk_class_opt() -> OptionButton:
	var opt := OptionButton.new()
	for c: Dictionary in _classes:
		var cid := str(c.get("id", "?"))
		var label := "%s（%s）" % [c.get("name", "?"), cid]
		# 旧档案标注（classes.json 新旧分层后）：不在 class_grades.json 体系内的
		# 为读档/老关卡兼容保留，新关卡勿选；grades 文件缺失（空集）时不标注
		if not _grades_ids.is_empty() and not _grades_ids.has(cid):
			label += "·旧"
		opt.add_item(label)
		opt.set_item_metadata(opt.item_count - 1, cid)
	return opt


func _mk_size_opt() -> OptionButton:
	var opt := OptionButton.new()
	for s in range(1, 4):
		opt.add_item("%d×%d" % [s, s])
		opt.set_item_metadata(opt.item_count - 1, s)
	return opt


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
	# 背景底图（美术资源）：关卡 JSON 的 background 字段（res:// 图片，可空）。
	# 画布与运行时把它等比铺到格子层之下，便于对照美术逐格编辑地形信息
	var bg_row := HBoxContainer.new()
	bg_row.add_child(_mk_label("背景"))
	_bg_edit = LineEdit.new()
	_bg_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	_bg_edit.placeholder_text = "（无底图）"
	_bg_edit.text_changed.connect(_on_background_changed)
	bg_row.add_child(_bg_edit)
	var bg_pick := Button.new()
	bg_pick.text = "选择…"
	bg_pick.pressed.connect(func() -> void: _bg_dlg.popup_centered())
	bg_row.add_child(bg_pick)
	var bg_clear := Button.new()
	bg_clear.text = "清除"
	bg_clear.pressed.connect(func() -> void:
		_bg_edit.text = ""
		_on_background_changed(""))
	bg_row.add_child(bg_clear)
	add_child(bg_row)
	# 目标字段行（批次④）：objectives 段编辑——胜利条件 / 失败条件 / 回合上限（0 = 不限）
	var obj_row := HBoxContainer.new()
	obj_row.add_child(_mk_label("胜利"))
	_obj_victory = LineEdit.new()
	_obj_victory.size_flags_horizontal = SIZE_EXPAND_FILL
	_obj_victory.text_changed.connect(_on_obj_victory_changed)
	obj_row.add_child(_obj_victory)
	obj_row.add_child(_mk_label("失败"))
	_obj_defeat = LineEdit.new()
	_obj_defeat.size_flags_horizontal = SIZE_EXPAND_FILL
	_obj_defeat.text_changed.connect(_on_obj_defeat_changed)
	obj_row.add_child(_obj_defeat)
	obj_row.add_child(_mk_label("回合上限"))
	_obj_limit = SpinBox.new()
	_obj_limit.min_value = 0
	_obj_limit.max_value = 99
	_obj_limit.tooltip_text = "0 = 不限回合"
	_obj_limit.value_changed.connect(_on_obj_limit_changed)
	obj_row.add_child(_obj_limit)
	add_child(obj_row)
	_bg_dlg = FileDialog.new()
	_bg_dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_bg_dlg.access = FileDialog.ACCESS_RESOURCES
	_bg_dlg.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; 图片资源"])
	_bg_dlg.current_dir = "res://assets/maps"
	_bg_dlg.size = Vector2i(700, 500)
	_bg_dlg.file_selected.connect(func(p: String) -> void:
		_bg_edit.text = p
		_on_background_changed(p))
	add_child(_bg_dlg)
	# 模式 + AI 性格
	var mode_row := HBoxContainer.new()
	mode_row.add_child(_mk_label("模式"))
	_mode_opt = OptionButton.new()
	for spec: Array in [["paint", "地形笔刷"], ["place", "单位放置"], ["select", "选择/迁移"],
			["bg", "背景取景"]]:
		_mode_opt.add_item(spec[1])
		_mode_opt.set_item_metadata(_mode_opt.item_count - 1, spec[0])
	_mode_opt.item_selected.connect(_on_mode_selected)
	mode_row.add_child(_mode_opt)
	mode_row.add_child(_mk_label("AI性格"))
	_profile_opt = OptionButton.new()
	_fill_profiles(_profile_opt, "")
	_profile_opt.item_selected.connect(_on_profile_selected)
	mode_row.add_child(_profile_opt)
	add_child(mode_row)
	# 地形笔刷行
	var brush_row := HBoxContainer.new()
	brush_row.name = "TerrainBrushRow"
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
	var hint := _mk_label("  左键画/右键擦")
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	brush_row.add_child(hint)
	add_child(brush_row)
	# 背景取景工具行（bg 模式可见）：取景框重置/比例适配 + 操作提示
	_bg_tools = HBoxContainer.new()
	_bg_tools.name = "BgToolsRow"
	_bg_tools.add_child(_mk_label("取景"))
	var bg_reset := Button.new()
	bg_reset.text = "重置整图"
	bg_reset.pressed.connect(func() -> void: canvas.reset_bg_region())
	_bg_tools.add_child(bg_reset)
	var bg_fit := Button.new()
	bg_fit.text = "适配棋盘比例"
	bg_fit.pressed.connect(func() -> void: canvas.fit_bg_region_to_grid())
	_bg_tools.add_child(bg_fit)
	var bg_hint := _mk_label("  拖动平移·滚轮缩放·Ctrl+滚轮画布缩放")
	bg_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_bg_tools.add_child(bg_hint)
	_bg_tools.visible = false
	add_child(_bg_tools)
	_build_palette()
	_build_inspector()
	# 画布
	canvas = LevelCanvas.new()
	canvas.size_flags_vertical = SIZE_EXPAND_FILL
	canvas.paint_requested.connect(_on_paint)
	canvas.erase_requested.connect(_on_erase)
	canvas.hover_changed.connect(_on_canvas_hover)
	canvas.selection_changed.connect(_on_selection_changed)
	canvas.unit_move_requested.connect(_on_unit_move)
	canvas.bg_region_changed.connect(_on_bg_region_changed)
	add_child(canvas)
	# 尺寸行
	var size_row := HBoxContainer.new()
	size_row.add_child(_mk_label("尺寸"))
	_size_w = SpinBox.new()
	_size_w.min_value = 4
	_size_w.max_value = 40
	_size_w.value = 12
	size_row.add_child(_size_w)
	size_row.add_child(_mk_label("×"))
	_size_h = SpinBox.new()
	_size_h.min_value = 4
	_size_h.max_value = 40
	_size_h.value = 10
	size_row.add_child(_size_h)
	var apply_size := Button.new()
	apply_size.text = "应用"
	apply_size.pressed.connect(_on_resize_apply)
	size_row.add_child(apply_size)
	add_child(size_row)
	# 消息 + 状态栏
	_msg = Label.new()
	_msg.add_theme_color_override("font_color", Color(1.0, 0.75, 0.4))
	add_child(_msg)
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
	_resize_dlg = ConfirmationDialog.new()
	_resize_dlg.title = "应用尺寸（有裁剪）"
	_resize_label = Label.new()
	_resize_dlg.add_child(_resize_label)
	_resize_dlg.confirmed.connect(_on_resize_confirmed)
	add_child(_resize_dlg)


## 单位笔刷面板（place 模式可见）
func _build_palette() -> void:
	_palette = VBoxContainer.new()
	_palette.name = "UnitPalette"
	var row1 := HBoxContainer.new()
	row1.add_child(_mk_label("队伍"))
	_team_opt = _mk_team_opt()
	_team_opt.item_selected.connect(func(i: int) -> void: u_team = str(_team_opt.get_item_metadata(i)))
	row1.add_child(_team_opt)
	row1.add_child(_mk_label("体型"))
	_size_opt = _mk_size_opt()
	_size_opt.item_selected.connect(func(i: int) -> void:
		u_size = int(_size_opt.get_item_metadata(i))
		canvas.place_size = u_size)
	row1.add_child(_size_opt)
	row1.add_child(_mk_label("等级"))
	_level_spin = SpinBox.new()
	_level_spin.min_value = 1
	_level_spin.max_value = 20
	_level_spin.value = 1
	_level_spin.value_changed.connect(func(v: float) -> void: u_level = int(v))
	row1.add_child(_level_spin)
	_palette.add_child(row1)
	var row2 := HBoxContainer.new()
	row2.add_child(_mk_label("职业"))
	_class_opt = _mk_class_opt()
	_class_opt.item_selected.connect(_on_palette_class)
	row2.add_child(_class_opt)
	_palette.add_child(row2)
	_class_preview = Label.new()
	_class_preview.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	_palette.add_child(_class_preview)
	var row3 := HBoxContainer.new()
	row3.add_child(_mk_label("技能"))
	_skills_list = ItemList.new()
	_skills_list.select_mode = ItemList.SELECT_MULTI
	_skills_list.custom_minimum_size = Vector2(0, 72)
	_skills_list.item_selected.connect(func(_i: int) -> void: u_skills = _selected_skills(_skills_list))
	row3.add_child(_skills_list)
	_palette.add_child(row3)
	var hint2 := _mk_label("左键放置（绿=合法 红=非法）")
	hint2.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_palette.add_child(hint2)
	_palette.visible = false
	add_child(_palette)


## 属性检查器（select 模式有选中时可见）
func _build_inspector() -> void:
	_inspector = VBoxContainer.new()
	_inspector.name = "UnitInspector"
	var row1 := HBoxContainer.new()
	row1.add_child(_mk_label("名字"))
	_ins_name = LineEdit.new()
	_ins_name.size_flags_horizontal = SIZE_EXPAND_FILL
	_ins_name.text_changed.connect(func(_t: String) -> void: _apply_inspector())
	row1.add_child(_ins_name)
	row1.add_child(_mk_label("队伍"))
	_ins_team = _mk_team_opt()
	_ins_team.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	row1.add_child(_ins_team)
	_inspector.add_child(row1)
	var row2 := HBoxContainer.new()
	row2.add_child(_mk_label("职业"))
	_ins_class = _mk_class_opt()
	_ins_class.item_selected.connect(_on_inspector_class)
	row2.add_child(_ins_class)
	row2.add_child(_mk_label("等级"))
	_ins_level = SpinBox.new()
	_ins_level.min_value = 1
	_ins_level.max_value = 20
	_ins_level.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	row2.add_child(_ins_level)
	row2.add_child(_mk_label("体型"))
	_ins_size = _mk_size_opt()
	_ins_size.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	row2.add_child(_ins_size)
	_inspector.add_child(row2)
	var row3 := HBoxContainer.new()
	row3.add_child(_mk_label("锚点"))
	_ins_x = SpinBox.new()
	_ins_x.min_value = 0
	_ins_x.max_value = 99
	_ins_x.prefix = "x "
	_ins_x.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	row3.add_child(_ins_x)
	_ins_y = SpinBox.new()
	_ins_y.min_value = 0
	_ins_y.max_value = 99
	_ins_y.prefix = "y "
	_ins_y.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	row3.add_child(_ins_y)
	var del_btn := Button.new()
	del_btn.text = "删除单位"
	del_btn.pressed.connect(_on_delete_selected)
	row3.add_child(del_btn)
	_inspector.add_child(row3)
	var row4 := HBoxContainer.new()
	row4.add_child(_mk_label("技能"))
	_ins_skills = ItemList.new()
	_ins_skills.select_mode = ItemList.SELECT_MULTI
	_ins_skills.custom_minimum_size = Vector2(0, 60)
	_ins_skills.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	row4.add_child(_ins_skills)
	_inspector.add_child(row4)
	_inspector.visible = false
	add_child(_inspector)


# ---------------- 数据操作（command 入口，撤销快照 3A-3 在此收口） ----------------

func _bind_level(d: RefCounted, path: String) -> void:
	data = d
	current_path = path
	dirty = false
	canvas.bind(data)
	_name_edit.text = data.get_level_name()
	_bg_edit.text = data.get_background()
	_size_w.value = data.get_grid_width()
	_size_h.value = data.get_grid_height()
	_fill_profiles(_profile_opt, str(data.doc.get("ai_profile", "")))
	# 目标字段回填（批次④）：objectives 段必已补齐，逐字段灌入编辑控件
	var obj: Dictionary = data.doc.get("objectives", LevelData.default_objectives())
	_obj_victory.text = str(obj.get("victory", ""))
	_obj_defeat.text = str(obj.get("defeat", ""))
	_obj_limit.value = int(obj.get("turn_limit", 0))
	_on_selection_changed(-1)
	_update_status()


func _new_level() -> void:
	_bind_level(LevelData.create("新关卡", LevelData.DEFAULT_WIDTH, LevelData.DEFAULT_HEIGHT), "")


func _mark_dirty() -> void:
	dirty = true
	_update_status()


func _set_msg(text: String) -> void:
	_msg.text = text


func _update_status() -> void:
	if data == null:
		_status.text = "（无关卡）"
		return
	_status.text = "%s%s  ·  %d×%d  ·  单位 %d" % [
		current_path if current_path != "" else "（未保存）",
		" ●" if dirty else "",
		data.get_grid_width(), data.get_grid_height(),
		data.get_units().size()]


# ---------------- 模式与笔刷 ----------------

func _on_mode_selected(i: int) -> void:
	editor_mode = str(_mode_opt.get_item_metadata(i))
	canvas.editor_mode = editor_mode
	canvas.place_size = u_size
	_palette.visible = editor_mode == "place"
	_bg_tools.visible = editor_mode == "bg"
	if editor_mode == "bg":
		if data != null and data.get_background().is_empty():
			_set_msg("⚠ 先在「背景」行选择图片，再取景")
		else:
			_set_msg("")
	if editor_mode != "select":
		_on_selection_changed(-1)
	else:
		_inspector.visible = canvas.selected_unit >= 0
	# 地形笔刷行仅在 paint 模式有意义，但保留可见不强制隐藏（切回即用）


func _on_palette_class(i: int) -> void:
	u_class = str(_class_opt.get_item_metadata(i))
	_class_preview.text = _class_stats_text(u_class)
	# 换职业清空技能并回填职业默认技（技能属职业体系，避免脏组合）
	u_skills = []
	var c := _class_def(u_class)
	if c.has("default_skills"):
		u_skills = (c["default_skills"] as Array).duplicate()
	_fill_skills_list(_skills_list, u_skills)


func _on_profile_selected(i: int) -> void:
	if data == null:
		return
	var pid := str(_profile_opt.get_item_metadata(i))
	if pid.is_empty():
		data.doc.erase("ai_profile")
	else:
		data.doc["ai_profile"] = pid
	_mark_dirty()


# ---------------- 画布回调 ----------------

func _on_paint(x: int, y: int) -> void:
	if data == null:
		return
	if editor_mode == "place":
		_try_place_unit(Vector2i(x, y))
	elif data.set_terrain(x, y, brush_type, brush_h):
		_mark_dirty()


func _on_erase(x: int, y: int) -> void:
	if data != null and editor_mode == "paint" and data.erase_terrain(x, y):
		_mark_dirty()


func _on_canvas_hover(cell: Vector2i) -> void:
	if data == null or cell.x < 0:
		return
	canvas.place_size = u_size
	canvas.place_valid = data.placement_valid(cell, u_size)


func _on_selection_changed(index: int) -> void:
	_inspector.visible = index >= 0
	if index < 0 or data == null or index >= data.get_units().size():
		return
	var u: Dictionary = data.get_units()[index]
	_ins_name.text = str(u.get("name", ""))
	_select_metadata(_ins_team, str(u.get("team", "player")))
	_select_metadata(_ins_class, str(u.get("class", "")))
	_ins_level.value = int(u.get("level", 1))
	_select_metadata(_ins_size, clampi(int(u.get("size", 1)), 1, 3))
	_ins_x.value = int(u.get("x", 0))
	_ins_y.value = int(u.get("y", 0))
	_fill_skills_list(_ins_skills, u.get("skills", []))
	_set_msg("")


func _select_metadata(opt: OptionButton, meta: Variant) -> void:
	for i: int in opt.item_count:
		if opt.get_item_metadata(i) == meta:
			opt.select(i)
			return


## 属性检查器提交：锚点/体型变更先过出生校验，非法则回退并提示
func _apply_inspector() -> void:
	var idx: int = canvas.selected_unit
	if data == null or idx < 0 or idx >= data.get_units().size():
		return
	var anchor := Vector2i(int(_ins_x.value), int(_ins_y.value))
	var sz := clampi(int(_ins_size.get_item_metadata(_ins_size.selected)), 1, 3)
	if not data.placement_valid(anchor, sz, idx):
		_set_msg("⚠ 该锚点/体型非法（越界/地形/重叠），已回退")
		_on_selection_changed(idx)  # 从数据回刷控件
		return
	data.update_unit(idx, {
		"name": _ins_name.text,
		"team": _ins_team.get_item_metadata(_ins_team.selected),
		"class": _ins_class.get_item_metadata(_ins_class.selected),
		"level": int(_ins_level.value),
		"size": sz,
		"x": anchor.x,
		"y": anchor.y,
		"skills": _selected_skills(_ins_skills),
	})
	_mark_dirty()
	_update_status()


func _on_inspector_class(_i: int) -> void:
	# 换职业清空技能并回填默认技（同笔刷面板规则）
	_apply_inspector()
	var idx: int = canvas.selected_unit
	if data != null and idx >= 0 and idx < data.get_units().size():
		var cid := str(_ins_class.get_item_metadata(_ins_class.selected))
		var c := _class_def(cid)
		var defaults: Array = c.get("default_skills", [])
		data.update_unit(idx, {"skills": defaults.duplicate()})
		_fill_skills_list(_ins_skills, defaults)
		_mark_dirty()


func _on_delete_selected() -> void:
	var idx: int = canvas.selected_unit
	if data != null and data.remove_unit(idx):
		canvas.selected_unit = -1
		_on_selection_changed(-1)
		_mark_dirty()
		_update_status()


func _try_place_unit(cell: Vector2i) -> void:
	if u_class.is_empty():
		_set_msg("⚠ 先选职业")
		return
	if not data.placement_valid(cell, u_size):
		_set_msg("⚠ 落点非法（越界/地形不可通过/与已有单位重叠）")
		return
	var c := _class_def(u_class)
	var uname := str(c.get("name", u_class))
	data.add_unit({
		"team": u_team,
		"name": uname,
		"class": u_class,
		"level": u_level,
		"x": cell.x,
		"y": cell.y,
		"size": u_size,
		"skills": u_skills.duplicate(),
	})
	_set_msg("")
	_mark_dirty()
	_update_status()


func _on_unit_move(index: int, to_cell: Vector2i) -> void:
	if data == null or index < 0 or index >= data.get_units().size():
		return
	var u: Dictionary = data.get_units()[index]
	var sz := clampi(int(u.get("size", 1)), 1, 3)
	if not data.placement_valid(to_cell, sz, index):
		_set_msg("⚠ 迁移目标非法，已回退")
		return
	data.move_unit(index, to_cell)
	_set_msg("")
	_mark_dirty()


# ---------------- 尺寸调整 ----------------

## 预演裁剪：返回将要清除的越界地形数与删除的单位数（不改动数据）
func _dry_run_trim(w: int, h: int) -> Dictionary:
	var t := 0
	for key: String in data.doc["terrains"]:
		var parts := key.split(",")
		if parts.size() < 2 or int(parts[0]) < 0 or int(parts[1]) < 0 \
				or int(parts[0]) >= w or int(parts[1]) >= h:
			t += 1
	var u := 0
	for ud: Dictionary in data.get_units():
		var usz := clampi(int(ud.get("size", 1)), 1, 3)
		if int(ud.get("x", -1)) < 0 or int(ud.get("y", -1)) < 0 \
				or int(ud.get("x", -1)) + usz > w or int(ud.get("y", -1)) + usz > h:
			u += 1
	return {"terrains": t, "units": u}


var _pending_resize := Vector2i.ZERO


func _on_resize_apply() -> void:
	if data == null:
		return
	var w := int(_size_w.value)
	var h := int(_size_h.value)
	if w == data.get_grid_width() and h == data.get_grid_height():
		return
	# 批次⑤：超大型档（30×22）软警告——不阻断，仅提醒对标规格
	if w > LevelData.SIZE_LARGE_MAX.x or h > LevelData.SIZE_LARGE_MAX.y:
		push_warning("地图尺寸 %d×%d 超过大型档上限 %d×%d，请确认是否有意为之" % [w, h, LevelData.SIZE_LARGE_MAX.x, LevelData.SIZE_LARGE_MAX.y])
	var trim := _dry_run_trim(w, h)
	if trim["terrains"] > 0 or trim["units"] > 0:
		_pending_resize = Vector2i(w, h)
		_resize_label.text = "将清除 %d 个越界地形格、删除 %d 个越界/伸出边界的单位，确定？" % [trim["terrains"], trim["units"]]
		_resize_dlg.popup_centered()
	else:
		_do_resize(w, h)


func _on_resize_confirmed() -> void:
	_do_resize(_pending_resize.x, _pending_resize.y)


func _do_resize(w: int, h: int) -> void:
	var trim: Dictionary = data.resize(w, h)
	canvas.selected_unit = -1
	_on_selection_changed(-1)
	_mark_dirty()
	_update_status()
	if trim["units"] > 0:
		_set_msg("已裁剪：%d 地形格、%d 单位" % [trim["terrains"], trim["units"]])


# ---------------- 文件回调 ----------------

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


## 背景底图路径变更（手输或文件对话框）：空串 = 清除；画布经 changed 信号自动重绘
func _on_background_changed(text: String) -> void:
	if data != null:
		data.set_background(text.strip_edges())
		_mark_dirty()


## 取景框变更（bg 模式拖动/滚轮/工具按钮，画布信号）：写回数据并提示比例失配
func _on_bg_region_changed(region: Rect2i) -> void:
	if data == null:
		return
	data.set_background(data.get_background(), region)
	_mark_dirty()
	_update_status()
	if data == null or data.get_grid_height() <= 0:
		return
	var grid_ar: float = data.get_grid_width() / float(data.get_grid_height())
	var reg_ar := region.size.x / float(region.size.y)
	if absf(reg_ar - grid_ar) / grid_ar > 0.02:
		_set_msg("⚠ 取景 %.0f×%.0f 比例 %0.2f ≠ 棋盘 %0.2f，铺满会拉伸（可点「适配棋盘比例」）" % [
			region.size.x, region.size.y, reg_ar, grid_ar])
	else:
		_set_msg("")


# ---------------- 目标字段（批次④）：objectives 段编辑回调 ----------------

func _objectives() -> Dictionary:
	# data.doc["objectives"] 在 load_from_file/create 必已补齐（level_data 缺省出口）
	if typeof(data.doc.get("objectives")) != TYPE_DICTIONARY:
		data.doc["objectives"] = LevelData.default_objectives()
	return data.doc["objectives"]


func _on_obj_victory_changed(text: String) -> void:
	if data != null:
		_objectives()["victory"] = text
		_mark_dirty()


func _on_obj_defeat_changed(text: String) -> void:
	if data != null:
		_objectives()["defeat"] = text
		_mark_dirty()


func _on_obj_limit_changed(v: float) -> void:
	if data != null:
		_objectives()["turn_limit"] = int(v)
		_mark_dirty()
