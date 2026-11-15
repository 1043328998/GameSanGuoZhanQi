@tool
extends VBoxContainer
## 关卡编辑器 dock 面板（3A-1 地形 + 3A-2 单位/改尺寸；2026-11-08 单位笔刷改角色档案制）：
## 工具栏 / 模式切换 / 笔刷 / 画布 / 单位笔刷面板 / 属性检查器 / 尺寸行 / 状态栏。
## 单位一律以角色档案（characters.json）为配置源：笔刷选角色 + 队伍/等级/体型覆盖，
## 关卡 JSON 写 {"character": id, ...}，同一 id 可重复放置生成多名同名单位；
## 旧内联 class 单位仍可打开/选中（显示「内联配置」），新放置不再产生。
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
var u_character := ""
var u_level := 1
var u_size := 1
var _updating := false  # 程序化回填守卫（检查器/笔刷刷新时不触发写回）

# 目录（_ready 直读 data/*.json 真源）
var _characters: Array = []
var _char_index: Dictionary = {}  # 角色 id -> 档案
var _classes: Array = []
var _profiles: Array = []

# 控件
var _name_edit: LineEdit
var _bg_edit: LineEdit
# 目标字段编辑（批次④）：胜利/失败条件文本 + 回合上限（对应关卡 JSON objectives 段）
var _obj_victory: LineEdit
var _obj_defeat: LineEdit
var _obj_limit: SpinBox
var _bg_dlg: FileDialog
var _mode_opt: OptionButton
var _profile_opt: OptionButton
var _type_opt: OptionButton
var _h_opt: OptionButton
var _palette: VBoxContainer          # 单位笔刷面板（place 模式可见）
var _bg_tools: HBoxContainer         # 背景取景工具行（bg 模式可见）
var _char_opt: OptionButton          # 角色笔刷下拉
var _char_preview: Label
var _team_opt: OptionButton
var _level_spin: SpinBox
var _size_opt: OptionButton
var _inspector: VBoxContainer        # 属性检查器（select 模式有选中时可见）
var _ins_character: OptionButton
var _ins_team: OptionButton
var _ins_level: SpinBox
var _ins_size: OptionButton
var _ins_x: SpinBox
var _ins_y: SpinBox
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
	if _characters.size() > 0:
		_char_opt.select(0)
		_on_palette_character(0)  # 默认选中第一个角色：预览属性 + 回填默认等级
	_new_level()  # 启动即给一块空白画布，打开/新建再换


# ---------------- 目录 ----------------

func _load_catalogs() -> void:
	_characters = []
	_char_index = {}
	var ch: Variant = LevelData.load_json("res://data/characters.json")
	if typeof(ch) == TYPE_DICTIONARY and typeof(ch.get("characters")) == TYPE_ARRAY:
		_characters = ch["characters"]
		for c: Variant in _characters:
			if typeof(c) == TYPE_DICTIONARY and c.has("id"):
				_char_index[str(c["id"])] = c
	var c: Variant = LevelData.load_json("res://data/classes.json")
	_classes = c if typeof(c) == TYPE_ARRAY else []
	var p: Variant = LevelData.load_json("res://data/ai_profiles.json")
	_profiles = []
	if typeof(p) == TYPE_DICTIONARY:
		for k: String in p:
			if not str(k).begins_with("_"):
				_profiles.append(str(k))


## 角色 id -> 档案；无则 {}
func _char_def(rid: String) -> Dictionary:
	return _char_index.get(rid, {})


## 角色所属兵种定义（数值预览用）；无则 {}
func _character_class_def(rid: String) -> Dictionary:
	var cid := str(_char_def(rid).get("class", ""))
	for c: Dictionary in _classes:
		if str(c.get("id", "")) == cid:
			return c
	return {}


## 角色 Lv1 属性一览（血/蓝/攻/防/技/移/射，tec/technique 通用）
func _character_stats_text(rid: String) -> String:
	return LevelData.class_stats_text(_character_class_def(rid))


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


func _mk_character_opt() -> OptionButton:
	var opt := OptionButton.new()
	for c: Dictionary in _characters:
		var rid := str(c.get("id", "?"))
		opt.add_item("%s（%s）" % [c.get("name", "?"), rid])
		opt.set_item_metadata(opt.item_count - 1, rid)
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
	_type_opt.item_selected.connect(func(i: int) -> void:
		if _type_opt != null and i >= 0 and i < _type_opt.item_count:
			brush_type = str(_type_opt.get_item_metadata(i)))
	brush_row.add_child(_type_opt)
	brush_row.add_child(_mk_label("高度"))
	_h_opt = OptionButton.new()
	var roman := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ"]
	for h in range(1, 5):
		_h_opt.add_item(roman[h - 1])
		_h_opt.set_item_metadata(_h_opt.item_count - 1, h)
	_h_opt.selected = 0
	_h_opt.item_selected.connect(func(i: int) -> void:
		if _h_opt != null and i >= 0 and i < _h_opt.item_count:
			brush_h = int(_h_opt.get_item_metadata(i)))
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
	canvas.delete_selected_requested.connect(_on_delete_selected)
	canvas.bg_region_changed.connect(_on_bg_region_changed)
	# 角色引用单位的显示名归面板解析（画布纯视图不持目录）
	canvas.unit_display = func(u: Dictionary) -> Dictionary:
		var rid := str(u.get("character", ""))
		if rid != "" and _char_index.has(rid):
			var prof: Dictionary = _char_index[rid]
			return {"name": str(prof.get("name", rid)),
				"team": str(u.get("team", prof.get("team_default", "player")))}
		return {"name": str(u.get("name", u.get("class", "?"))), "team": str(u.get("team", "player"))}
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
	_team_opt.item_selected.connect(func(i: int) -> void:
		if _team_opt != null and i >= 0 and i < _team_opt.item_count:
			u_team = str(_team_opt.get_item_metadata(i)))
	row1.add_child(_team_opt)
	row1.add_child(_mk_label("体型"))
	_size_opt = _mk_size_opt()
	_size_opt.item_selected.connect(func(i: int) -> void:
		if _size_opt != null and i >= 0 and i < _size_opt.item_count:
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
	row2.add_child(_mk_label("角色"))
	_char_opt = _mk_character_opt()
	_char_opt.item_selected.connect(_on_palette_character)
	row2.add_child(_char_opt)
	_palette.add_child(row2)
	_char_preview = Label.new()
	_char_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_char_preview.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	_palette.add_child(_char_preview)
	var hint2 := _mk_label("左键放置（绿=合法 红=非法）· 右键移除光标下单位；同一角色可重复放置")
	hint2.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	hint2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_palette.add_child(hint2)
	_palette.visible = false
	add_child(_palette)


## 属性检查器（select 模式有选中时可见）
func _build_inspector() -> void:
	_inspector = VBoxContainer.new()
	_inspector.name = "UnitInspector"
	var row1 := HBoxContainer.new()
	row1.add_child(_mk_label("角色"))
	_ins_character = _mk_character_opt()
	_ins_character.item_selected.connect(_on_inspector_character)
	row1.add_child(_ins_character)
	row1.add_child(_mk_label("队伍"))
	_ins_team = _mk_team_opt()
	_ins_team.item_selected.connect(func(_i: int) -> void: _apply_inspector())
	row1.add_child(_ins_team)
	_inspector.add_child(row1)
	var row2 := HBoxContainer.new()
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
	row2.add_child(_mk_label("锚点"))
	_ins_x = SpinBox.new()
	_ins_x.min_value = 0
	_ins_x.max_value = 99
	_ins_x.prefix = "x "
	_ins_x.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	row2.add_child(_ins_x)
	_ins_y = SpinBox.new()
	_ins_y.min_value = 0
	_ins_y.max_value = 99
	_ins_y.prefix = "y "
	_ins_y.value_changed.connect(func(_v: float) -> void: _apply_inspector())
	row2.add_child(_ins_y)
	var del_btn := Button.new()
	del_btn.text = "删除单位"
	del_btn.tooltip_text = "或选中后按 Delete / Backspace"
	del_btn.pressed.connect(_on_delete_selected)
	row2.add_child(del_btn)
	_inspector.add_child(row2)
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
	if _mode_opt == null or i < 0 or i >= _mode_opt.item_count:
		return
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


func _on_palette_character(i: int) -> void:
	# 判空 + 越界保护：@tool 脚本热重载会把成员变量重置为 null，
	# 但旧 OptionButton 节点的信号连接仍在，点击下拉会带着空 _char_opt 进入此处
	if _char_opt == null or i < 0 or i >= _char_opt.item_count:
		return
	u_character = str(_char_opt.get_item_metadata(i))
	var prof := _char_def(u_character)
	# 默认等级跟随档案（与档案相同则不写入关卡 JSON，改档案即全关生效）
	_updating = true
	_level_spin.set_value_no_signal(int(prof.get("level", 1)))
	_updating = false
	u_level = int(prof.get("level", 1))
	var cls := _character_class_def(u_character)
	var cname := str(prof.get("name", u_character))
	_char_preview.text = "%s　%s" % [cname, LevelData.class_stats_text(cls)] if not cls.is_empty() \
		else "%s　（兵种 %s 缺失！）" % [cname, str(prof.get("class", ""))]



func _on_profile_selected(i: int) -> void:
	if data == null or _profile_opt == null or i < 0 or i >= _profile_opt.item_count:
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
	if data == null:
		return
	if editor_mode == "paint":
		if data.erase_terrain(x, y):
			_mark_dirty()
	elif editor_mode == "place":
		# 右键移除光标下单位（footprint 任一格可中，与点选口径一致）；空格无操作
		_remove_unit_at(Vector2i(x, y))


## 移除指定格上的单位（place 右键 / 检查器「删除单位」按钮共用出口；
## select 模式 Delete/Backspace 经 _on_delete_selected 转到此处）
func _remove_unit_at(cell: Vector2i) -> void:
	var idx: int = data.unit_index_at(cell)
	if idx < 0:
		return
	if data.remove_unit(idx):
		canvas.selected_unit = -1
		canvas.drag_target = Vector2i(-1, -1)
		_on_selection_changed(-1)
		_mark_dirty()
		_update_status()


func _on_canvas_hover(cell: Vector2i) -> void:
	if data == null or cell.x < 0:
		return
	canvas.place_size = u_size
	canvas.place_valid = data.placement_valid(cell, u_size)


func _on_selection_changed(index: int) -> void:
	if _inspector == null:  # @tool 热重载后旧画布信号仍可能触发，控件已重置为 null
		return
	_inspector.visible = index >= 0
	if index < 0 or data == null or index >= data.get_units().size():
		return
	var u: Dictionary = data.get_units()[index]
	_updating = true
	var rid := str(u.get("character", ""))
	if rid != "" and _char_index.has(rid):
		_select_metadata(_ins_character, rid)
	else:
		_ins_character.select(-1)
	_ins_team.select(0 if str(u.get("team", "player")) == "player" else 1)
	var prof := _char_def(rid)
	_ins_level.value = int(u.get("level", prof.get("level", 1)))
	_select_metadata(_ins_size, clampi(int(u.get("size", 1)), 1, 3))
	_ins_x.value = int(u.get("x", 0))
	_ins_y.value = int(u.get("y", 0))
	_updating = false
	_set_msg("")


func _select_metadata(opt: OptionButton, meta: Variant) -> void:
	for i: int in opt.item_count:
		if opt.get_item_metadata(i) == meta:
			opt.select(i)
			return


## 属性检查器提交：锚点/体型变更先过出生校验，非法则回退并提示
func _apply_inspector() -> void:
	if _updating:
		return
	# 控件空值守卫：@tool 热重载后旧检查器信号仍可触发，此时成员变量已重置为 null
	if _ins_x == null or _ins_y == null or _ins_size == null \
			or _ins_team == null or _ins_character == null or _ins_level == null:
		return
	var idx: int = canvas.selected_unit
	if data == null or idx < 0 or idx >= data.get_units().size():
		return
	var anchor := Vector2i(int(_ins_x.value), int(_ins_y.value))
	var sz := clampi(int(_ins_size.get_item_metadata(_ins_size.selected)), 1, 3)
	if not data.placement_valid(anchor, sz, idx):
		_set_msg("⚠ 该锚点/体型非法（越界/地形/重叠），已回退")
		_on_selection_changed(idx)  # 从数据回刷控件
		return
	var rid := ""
	if _ins_character.selected >= 0:
		rid = str(_ins_character.get_item_metadata(_ins_character.selected))
	var fields := {
		"team": _ins_team.get_item_metadata(_ins_team.selected),
		"level": int(_ins_level.value),
		"size": sz,
		"x": anchor.x,
		"y": anchor.y,
	}
	if rid != "":
		fields["character"] = rid
	data.update_unit(idx, fields)
	_mark_dirty()
	_update_status()


## 检查器换角色：写回引用并把等级重置为新档案默认（旧内联字段保留无害，运行时引用优先）
func _on_inspector_character(_i: int) -> void:
	_apply_inspector()


func _on_delete_selected() -> void:
	# 检查器「删除单位」按钮与 select 模式 Delete/Backspace 快捷键同一出口
	if data == null or canvas.selected_unit < 0 \
			or canvas.selected_unit >= data.get_units().size():
		return
	var u: Dictionary = data.get_units()[canvas.selected_unit]
	_remove_unit_at(Vector2i(int(u.get("x", 0)), int(u.get("y", 0))))


func _try_place_unit(cell: Vector2i) -> void:
	if u_character.is_empty():
		_set_msg("⚠ 先选角色")
		return
	if not data.placement_valid(cell, u_size):
		_set_msg("⚠ 落点非法（越界/地形不可通过/与已有单位重叠）")
		return
	var prof := _char_def(u_character)
	var spec := {
		"character": u_character,
		"team": u_team,
		"x": cell.x,
		"y": cell.y,
		"size": u_size,
	}
	# 等级与档案默认不同才写入覆盖（同省键，改档案即全关生效）
	if u_level != int(prof.get("level", 1)):
		spec["level"] = u_level
	data.add_unit(spec)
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
