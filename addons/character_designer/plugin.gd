@tool
extends EditorPlugin
## 角色编辑器：编辑 data/characters.json 角色档案（ID/头像/名称/天赋/技能/兵种引用/成长线），
## 核心工作流 = 复制现有角色 → 改名换头像微调 → 保存。
## 设计文档：docs/角色编辑工具设计方案.md
##
## 状态模型（与旧兵种设计师的关键区别）：所有编辑直接作用于内存工作文档 _doc，
## 切换角色不丢任何修改；"保存"是唯一落盘点，_dirty 只跟踪"未写入磁盘"。
## 保存时阻断式校验（id 合规/引用完整/rank 上限/成长线合法），错误列表拒绝写入。
##
## 成长线（2026-11-08 成长线改造）：
##   角色的成长 = growth{lines: [曲线id...], active: 生效线}，曲线本体在 data/growth.json
##   （跨角色共享资源）。lines/active 是角色字段（随 characters.json 保存、参与 dirty 事务）；
##   曲线档位内容经「编辑…」弹窗修改，确认即写 growth.json（共享资源不进角色 dirty 事务）。

const CHARACTERS_PATH := "res://data/characters.json"
const CLASSES_PATH := "res://data/classes.json"
const GROWTH_PATH := "res://data/growth.json"
const SKILLS_PATH := "res://ability-db/skills.json"    # 单源能力仓库（与运行时/能力管理器同一份）
const TALENTS_PATH := "res://ability-db/talents.json"  # 单源能力仓库（顶层数组，条目 params+gameplay 分层）

const TEAM_OPTIONS := [["player", "玩家"], ["enemy", "敌方"]]
const PATTERN_LABELS := {
	"diamond": "菱形", "ring": "周围一圈", "cross": "十字", "hollow_diamond": "镂空菱形",
}
const COLOR_ON := Color(0.85, 0.65, 0.25)
const COLOR_OFF := Color(0.22, 0.24, 0.28)
const COLOR_BG := Color(0.13, 0.14, 0.17)

var _doc: Dictionary = {}       # 工作文档（唯一可变状态）：{schema_version, comment, characters[]}
var _classes: Array = []        # classes.json（只读引用：兵种下拉 + 数值预览）
var _growth_curves: Array = []  # growth.json curves[]（工作副本；档位编辑确认即写盘）
var _skill_names := {}          # 技能 id -> 显示名
var _talent_defs := {}          # 天赋 id -> 定义（含 ranks，rank 上限用）
var _idx := -1                  # 当前选中角色在 _doc.characters 中的下标
var _dirty := false
var _filter := ""               # 列表搜索串（匹配 名称+id）
var _list_map: Array = []       # 列表行 -> _doc.characters 下标（搜索过滤后的映射）
var _focus_talent := ""         # rank 行当前编辑的天赋 id
var _updating := false          # 程序化刷新守卫

var _dock: Control
var _list: ItemList
var _search: LineEdit
var _status: Label
# 身份
var _id_edit: LineEdit
var _name_edit: LineEdit
var _portrait_view: TextureRect
var _portrait_label: Label
var _team_opt: OptionButton
var _sprite_edit: LineEdit
var _notes_edit: LineEdit
# 兵种
var _class_opt: OptionButton
var _level_spin: SpinBox
var _class_stats: Label
# 成长线
var _growth_box: VBoxContainer
var _growth_add_opt: OptionButton
# 技能/天赋
var _skill_flow: HFlowContainer
var _talent_flow: HFlowContainer
var _skill_resolved: Label
var _talent_resolved: Label
var _rank_row: HBoxContainer
var _rank_spin: SpinBox

var _portrait_picker: ConfirmationDialog
var _curve_editor: ConfirmationDialog
var _confirm_dlg: ConfirmationDialog
var _confirm_cb: Callable = Callable()
var _error_dlg: AcceptDialog
var _error_label: Label
var _icon_db := IconDB.new()


func _enter_tree() -> void:
	_load_jsons()
	_build_dock()
	_refresh_list()
	if (_doc["characters"] as Array).size() > 0:
		_select(0)
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)


func _exit_tree() -> void:
	for dlg: Array in [[_portrait_picker], [_curve_editor], [_confirm_dlg], [_error_dlg]]:
		var d: ConfirmationDialog = dlg[0]
		if d != null and is_instance_valid(d):
			d.queue_free()
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null


# ---------------------------------------------------------------- UI 构建

func _build_dock() -> void:
	var dock := VBoxContainer.new()
	dock.name = "角色编辑器"
	_dock = dock

	var top := HBoxContainer.new()
	dock.add_child(top)
	top.add_child(_mk_label("搜索", 32))
	_search = LineEdit.new()
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.placeholder_text = "按名称 / id 过滤"
	_search.text_changed.connect(func(t: String): _filter = t; _refresh_list())
	top.add_child(_search)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock.add_child(split)

	# 左：列表 + CRUD
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(190, 0)
	split.add_child(left)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_list_selected)
	left.add_child(_list)
	var crud := GridContainer.new()
	crud.columns = 3
	left.add_child(crud)
	var new_btn := Button.new()
	new_btn.text = "新建"
	new_btn.pressed.connect(_on_new)
	crud.add_child(new_btn)
	var dup_btn := Button.new()
	dup_btn.text = "复制"
	dup_btn.pressed.connect(_on_duplicate)
	crud.add_child(dup_btn)
	var del_btn := Button.new()
	del_btn.text = "删除"
	del_btn.pressed.connect(_on_delete)
	crud.add_child(del_btn)

	# 右：表单（滚动）
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(scroll)
	var form := VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(form)

	# ---- 身份 ----
	form.add_child(_mk_label("身份"))
	var id_row := HBoxContainer.new()
	form.add_child(id_row)
	id_row.add_child(_mk_label("ID", 48))
	_id_edit = LineEdit.new()
	_id_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_id_edit.placeholder_text = "字母/数字/下划线"
	_id_edit.text_changed.connect(func(t: String): _edit_field("id", t.strip_edges()))
	id_row.add_child(_id_edit)
	var name_row := HBoxContainer.new()
	form.add_child(name_row)
	name_row.add_child(_mk_label("名称", 48))
	_name_edit = LineEdit.new()
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(func(t: String): _edit_field("name", t))
	name_row.add_child(_name_edit)

	var portrait_row := HBoxContainer.new()
	form.add_child(portrait_row)
	portrait_row.add_child(_mk_label("头像", 48))
	_portrait_view = TextureRect.new()
	_portrait_view.custom_minimum_size = Vector2(32, 32)
	_portrait_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait_row.add_child(_portrait_view)
	_portrait_label = Label.new()
	_portrait_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	portrait_row.add_child(_portrait_label)
	var pick_btn := Button.new()
	pick_btn.text = "选择…"
	pick_btn.pressed.connect(_on_portrait_pick)
	portrait_row.add_child(pick_btn)
	var clear_btn := Button.new()
	clear_btn.text = "清除"
	clear_btn.pressed.connect(_on_portrait_clear)
	portrait_row.add_child(clear_btn)

	var team_row := HBoxContainer.new()
	form.add_child(team_row)
	team_row.add_child(_mk_label("阵营", 48))
	_team_opt = OptionButton.new()
	for t: Array in TEAM_OPTIONS:
		_team_opt.add_item(t[1])
		_team_opt.set_item_metadata(_team_opt.item_count - 1, t[0])
	_team_opt.item_selected.connect(func(_i: int): _edit_field("team_default", _team_opt.get_selected_metadata()))
	team_row.add_child(_team_opt)

	var sprite_row := HBoxContainer.new()
	form.add_child(sprite_row)
	sprite_row.add_child(_mk_label("贴图", 48))
	_sprite_edit = LineEdit.new()
	_sprite_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sprite_edit.placeholder_text = "空 = 按兵种 id（assets/characters）"
	_sprite_edit.text_changed.connect(func(t: String): _edit_field("sprite", t.strip_edges()))
	sprite_row.add_child(_sprite_edit)

	var notes_row := HBoxContainer.new()
	form.add_child(notes_row)
	notes_row.add_child(_mk_label("备注", 48))
	_notes_edit = LineEdit.new()
	_notes_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notes_edit.text_changed.connect(func(t: String): _edit_field("notes", t))
	notes_row.add_child(_notes_edit)

	form.add_child(HSeparator.new())

	# ---- 兵种（只读数值） ----
	form.add_child(_mk_label("兵种（数值由兵种决定，角色不可覆盖）"))
	var class_row := HBoxContainer.new()
	form.add_child(class_row)
	class_row.add_child(_mk_label("兵种", 48))
	_class_opt = OptionButton.new()
	_class_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for cdef: Variant in _classes:
		if (cdef as Dictionary).get("editor_hidden", false):
			continue  # 已屏蔽旧兵种：不进下拉（已有角色的旧兵种引用仍照常解析/预览）
		_class_opt.add_item("%s（%s）" % [str((cdef as Dictionary).get("name", "?")), str((cdef as Dictionary).get("id", ""))])
		_class_opt.set_item_metadata(_class_opt.item_count - 1, str((cdef as Dictionary).get("id", "")))
	_class_opt.item_selected.connect(func(_i: int):
		_edit_field("class", str(_class_opt.get_selected_metadata()))
		_refresh_class_section()
		_refresh_resolved_labels())
	class_row.add_child(_class_opt)
	class_row.add_child(_mk_label("等级", 0))
	_level_spin = SpinBox.new()
	_level_spin.min_value = 1
	_level_spin.max_value = 99
	_level_spin.value_changed.connect(func(v: float):
		_edit_field("level", int(v))
		_refresh_class_section()
		_refresh_resolved_labels())
	class_row.add_child(_level_spin)
	_class_stats = _mk_label("")
	_class_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	form.add_child(_class_stats)

	form.add_child(HSeparator.new())

	# ---- 成长线 ----
	form.add_child(_mk_label("成长线（达到等级授予技能/天赋；曲线为跨角色共享资源）"))
	_growth_box = VBoxContainer.new()
	form.add_child(_growth_box)
	var growth_add_row := HBoxContainer.new()
	form.add_child(growth_add_row)
	_growth_add_opt = OptionButton.new()
	_growth_add_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	growth_add_row.add_child(_growth_add_opt)
	var growth_add_btn := Button.new()
	growth_add_btn.text = "添加线"
	growth_add_btn.pressed.connect(_on_growth_line_add)
	growth_add_row.add_child(growth_add_btn)
	var growth_new_btn := Button.new()
	growth_new_btn.text = "新建线…"
	growth_new_btn.tooltip_text = "在 growth.json 新建空曲线并加入本角色"
	growth_new_btn.pressed.connect(_on_growth_line_new)
	growth_add_row.add_child(growth_new_btn)
	var growth_hint := _mk_label("（编辑曲线会立即写 growth.json，对所有引用该曲线的角色生效）")
	growth_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	growth_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	form.add_child(growth_hint)

	form.add_child(HSeparator.new())

	# ---- 技能 ----
	form.add_child(_mk_label("技能（角色固有；成长线授予的见解析后）"))
	var sk_scroll := ScrollContainer.new()
	sk_scroll.custom_minimum_size = Vector2(0, 110)
	sk_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_child(sk_scroll)
	_skill_flow = HFlowContainer.new()
	_skill_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sk_scroll.add_child(_skill_flow)
	_skill_resolved = _mk_label("")
	_skill_resolved.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	form.add_child(_skill_resolved)

	form.add_child(HSeparator.new())

	# ---- 天赋 ----
	form.add_child(_mk_label("天赋（角色固有；rank 与成长线档位取高合并）"))
	var ta_scroll := ScrollContainer.new()
	ta_scroll.custom_minimum_size = Vector2(0, 110)
	ta_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_child(ta_scroll)
	_talent_flow = HFlowContainer.new()
	_talent_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ta_scroll.add_child(_talent_flow)
	_rank_row = HBoxContainer.new()
	_rank_row.add_child(_mk_label("天赋等级", 60))
	_rank_spin = SpinBox.new()
	_rank_spin.min_value = 1
	_rank_spin.max_value = 1
	_rank_spin.value_changed.connect(func(v: float): _on_rank_changed(int(v)))
	_rank_row.add_child(_rank_spin)
	_rank_row.add_child(_mk_label("（选中已点亮天赋后调整；上限 = ranks 表档数）"))
	form.add_child(_rank_row)
	_talent_resolved = _mk_label("")
	_talent_resolved.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	form.add_child(_talent_resolved)

	# ---- 底栏 ----
	var bar := HBoxContainer.new()
	dock.add_child(bar)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_status)
	var save_btn := Button.new()
	save_btn.text = "保存"
	save_btn.pressed.connect(_on_save)
	bar.add_child(save_btn)
	var reload_btn := Button.new()
	reload_btn.text = "重新载入"
	reload_btn.pressed.connect(_on_reload)
	bar.add_child(reload_btn)
	_update_status()


func _mk_label(text: String, min_w := 0) -> Label:
	var l := Label.new()
	l.text = text
	if min_w > 0:
		l.custom_minimum_size.x = min_w
	return l


# ---------------------------------------------------------------- 数据

func _load_jsons() -> void:
	_doc = {"schema_version": 2, "comment": "", "characters": []}
	if FileAccess.file_exists(CHARACTERS_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CHARACTERS_PATH))
		if typeof(parsed) == TYPE_DICTIONARY:
			_doc = parsed
	if typeof(_doc.get("characters")) != TYPE_ARRAY:
		_doc["characters"] = []
	_classes = []
	if FileAccess.file_exists(CLASSES_PATH):
		var cparsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CLASSES_PATH))
		if typeof(cparsed) == TYPE_ARRAY:
			_classes = cparsed
	_growth_curves = []
	if FileAccess.file_exists(GROWTH_PATH):
		var gparsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(GROWTH_PATH))
		if typeof(gparsed) == TYPE_DICTIONARY and typeof(gparsed.get("curves")) == TYPE_ARRAY:
			_growth_curves = gparsed["curves"]
	_skill_names = {}
	if FileAccess.file_exists(SKILLS_PATH):
		var sparsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SKILLS_PATH))
		if typeof(sparsed) == TYPE_ARRAY:
			for sk: Variant in sparsed:
				if typeof(sk) == TYPE_DICTIONARY and sk.has("id"):
					_skill_names[str(sk["id"])] = str(sk.get("name", ""))
	_talent_defs = {}
	if FileAccess.file_exists(TALENTS_PATH):
		var tparsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(TALENTS_PATH))
		if typeof(tparsed) == TYPE_ARRAY:
			for t: Variant in tparsed:
				if typeof(t) == TYPE_DICTIONARY and t.has("id"):
					_talent_defs[str(t["id"])] = t


func _cur() -> Dictionary:
	return (_doc["characters"] as Array)[_idx]


## 角色的 growth 字段（schema v2：{lines, active}）；旧档案缺省时补默认
func _growth(c: Dictionary) -> Dictionary:
	if typeof(c.get("growth")) != TYPE_DICTIONARY:
		c["growth"] = {"lines": [], "active": ""}
	return c["growth"]


func _edit_field(key: String, value: Variant) -> void:
	if _updating or _idx < 0:
		return
	_cur()[key] = value
	_dirty = true
	_update_status()
	if key == "id" or key == "name":
		_sync_list_item_text()
	_refresh_resolved_labels()


func _class_def(cid: String) -> Dictionary:
	for cdef: Variant in _classes:
		if str((cdef as Dictionary).get("id", "")) == cid:
			return cdef
	return {}


func _curve_def(lid: String) -> Dictionary:
	for cdef: Variant in _growth_curves:
		if str((cdef as Dictionary).get("id", "")) == lid:
			return cdef
	return {}


## 角色在当前等级实际拥有的技能：角色显式 ∪ 生效成长线档位（与 unit_factory.spawn 同口径）
func _resolved_skills(c: Dictionary) -> Array:
	var merged: Array = []
	for sid: Variant in c.get("skills", []):
		if not merged.has(str(sid)):
			merged.append(str(sid))
	var kit: Dictionary = UnitFactory.collect_growth(_growth(c), int(c.get("level", 1)))
	for sid: Variant in kit["skills"]:
		if not merged.has(sid):
			merged.append(sid)
	return merged


## 角色在当前等级实际拥有的天赋：角色固有 ∪ 生效成长线档位，rank 取高（与 unit_factory 同口径）
func _resolved_talents(c: Dictionary) -> Dictionary:
	var out := {}
	var et: Variant = c.get("talents", {})
	if typeof(et) == TYPE_DICTIONARY:
		for tid: Variant in et:
			out[str(tid)] = maxi(1, int(et[tid]))
	var kit: Dictionary = UnitFactory.collect_growth(_growth(c), int(c.get("level", 1)))
	for tid: Variant in kit["talents"]:
		out[str(tid)] = maxi(int(out.get(str(tid), 0)), int(kit["talents"][tid]))
	return out


func _roman(rank: int) -> String:
	const NUM := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ", "Ⅴ", "Ⅵ", "Ⅶ", "Ⅷ", "Ⅸ", "Ⅹ"]
	return NUM[clampi(rank - 1, 0, 9)]


# ---------------------------------------------------------------- 列表

func _refresh_list() -> void:
	_list.clear()
	_list_map = []
	var chars: Array = _doc["characters"]
	var q := _filter.to_lower()
	for i: int in chars.size():
		var c: Dictionary = chars[i]
		var label := "%s  (%s)" % [str(c.get("name", "")), str(c.get("id", ""))]
		if q != "" and label.to_lower().find(q) < 0:
			continue
		_list_map.append(i)
		_list.add_item(label)
	if _idx >= 0:
		for r: int in _list_map.size():
			if int(_list_map[r]) == _idx:
				_list.select(r)
				break


## 编辑名称/id 后同步当前列表行文本（保持光标停留在输入框，不整表重建）
func _sync_list_item_text() -> void:
	if _idx < 0:
		return
	for r: int in _list_map.size():
		if int(_list_map[r]) == _idx:
			var c := _cur()
			_list.set_item_text(r, "%s  (%s)" % [str(c.get("name", "")), str(c.get("id", ""))])
			return


func _on_list_selected(row: int) -> void:
	if row < 0 or row >= _list_map.size():
		return
	_select(int(_list_map[row]))


func _select(i: int) -> void:
	if i < 0 or i >= (_doc["characters"] as Array).size():
		return
	_idx = i
	_focus_talent = ""
	_fill_form()


func _fill_form() -> void:
	_updating = true
	var c := _cur()
	_id_edit.text = str(c.get("id", ""))
	_name_edit.text = str(c.get("name", ""))
	_sprite_edit.text = str(c.get("sprite", ""))
	_notes_edit.text = str(c.get("notes", ""))
	var team := str(c.get("team_default", "player"))
	for i: int in _team_opt.item_count:
		if str(_team_opt.get_item_metadata(i)) == team:
			_team_opt.select(i)
	var cls := str(c.get("class", ""))
	for i: int in _class_opt.item_count:
		if str(_class_opt.get_item_metadata(i)) == cls:
			_class_opt.select(i)
	_level_spin.set_value_no_signal(int(c.get("level", 1)))
	_updating = false
	_update_portrait_view()
	_rebuild_chips()
	_refresh_class_section()
	_refresh_growth_section()
	_refresh_rank_row()
	_refresh_resolved_labels()


# ---------------------------------------------------------------- 身份区

func _update_portrait_view() -> void:
	if _idx < 0:
		return
	var p := str(_cur().get("portrait", ""))
	_portrait_label.text = p if p != "" else "（未配置）"
	# 与运行时同口径（IconDB 三级回退）：正式图 → characters/<id>_down 派生 → null 空槽
	_portrait_view.texture = _icon_db.get_portrait(p) if p != "" else null


func _on_portrait_pick() -> void:
	if _idx < 0:
		return
	if _portrait_picker == null:
		_portrait_picker = preload("res://addons/character_designer/portrait_picker.gd").new()
		get_editor_interface().get_base_control().add_child(_portrait_picker)
		_portrait_picker.portrait_picked.connect(_on_portrait_picked)
	_portrait_picker.open_picker(str(_cur().get("portrait", "")))


func _on_portrait_picked(p: String) -> void:
	if _idx < 0:
		return
	_edit_field("portrait", p)
	_update_portrait_view()


func _on_portrait_clear() -> void:
	if _idx < 0:
		return
	_edit_field("portrait", "")
	_update_portrait_view()


# ---------------------------------------------------------------- 兵种区

func _refresh_class_section() -> void:
	if _idx < 0:
		return
	var c := _cur()
	var cdef := _class_def(str(c.get("class", "")))
	if cdef.is_empty():
		_class_stats.text = "（未知兵种：%s —— 保存时将被拒绝）" % str(c.get("class", ""))
		return
	var b: Dictionary = cdef.get("base", {})
	var lv := int(c.get("level", 1))
	var pat := PATTERN_LABELS.get(str(cdef.get("range_pattern", "diamond")), "菱形")
	_class_stats.text = "生命 %d · MP %d · 攻击 %d · 防御 %d · 技巧 %d · 移动 %d · 射程 %d（%s）　Lv%d（无成长，各级同值）" % [
		int(b.get("hp", 0)), int(b.get("mp", 0)), int(b.get("atk", 0)),
		int(b.get("def", 0)), int(b.get("technique", 0)),
		int(b.get("move", 0)), int(b.get("range", 0)), pat, lv,
	]


# ---------------------------------------------------------------- 成长线区

func _refresh_growth_section() -> void:
	for child: Node in _growth_box.get_children():
		child.queue_free()
	if _idx < 0:
		return
	var g := _growth(_cur())
	var lines: Array = g.get("lines", [])
	# 每行：生效 radio + 曲线 id + 档位摘要 + 编辑/移除
	for lid: Variant in lines:
		var row := HBoxContainer.new()
		var active_btn := Button.new()
		active_btn.text = "●" if str(lid) == str(g.get("active", "")) else "○"
		active_btn.tooltip_text = "设为生效线（一次只生效一条；转职 = 切换生效线）"
		active_btn.flat = true
		active_btn.pressed.connect(_on_growth_active.bind(str(lid)))
		row.add_child(active_btn)
		var curve := _curve_def(str(lid))
		var summary := Label.new()
		if curve.is_empty():
			summary.text = "%s（growth.json 缺失！保存时将被拒绝）" % str(lid)
			summary.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4))
		else:
			var tiers: Array = curve.get("tiers", [])
			var lvs: Array = []
			for tier: Variant in tiers:
				if typeof(tier) == TYPE_DICTIONARY:
					lvs.append("Lv%d" % int(tier.get("level", 0)))
			lvs.sort()
			summary.text = "%s　档位：%s" % [str(lid), " · ".join(lvs) if not lvs.is_empty() else "（无）"]
		summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(summary)
		var edit_btn := Button.new()
		edit_btn.text = "编辑…"
		edit_btn.pressed.connect(_on_growth_edit.bind(str(lid)))
		row.add_child(edit_btn)
		var del_btn := Button.new()
		del_btn.text = "×"
		del_btn.tooltip_text = "从本角色移除该成长线（曲线本体保留在 growth.json）"
		del_btn.flat = true
		del_btn.pressed.connect(_on_growth_line_remove.bind(str(lid)))
		row.add_child(del_btn)
		_growth_box.add_child(row)
	# 添加下拉：未引用的曲线
	_updating = true
	_growth_add_opt.clear()
	var any := false
	for curve: Variant in _growth_curves:
		var lid := str((curve as Dictionary).get("id", ""))
		if lid != "" and not lines.has(lid):
			_growth_add_opt.add_item(lid)
			_growth_add_opt.set_item_metadata(_growth_add_opt.item_count - 1, lid)
			any = true
	if not any:
		_growth_add_opt.add_item("（无可添加的曲线）")
	_growth_add_opt.select(0)
	_updating = false


func _on_growth_active(lid: String) -> void:
	if _idx < 0:
		return
	var g := _growth(_cur())
	g["active"] = lid
	_cur()["growth"] = g
	_dirty = true
	_update_status()
	_refresh_growth_section()
	_refresh_resolved_labels()


func _on_growth_line_add() -> void:
	if _idx < 0 or _growth_add_opt.item_count == 0:
		return
	var lid := str(_growth_add_opt.get_item_metadata(_growth_add_opt.selected))
	if lid.is_empty() or lid.begins_with("（"):
		return
	var g := _growth(_cur())
	var lines: Array = g.get("lines", [])
	if lines.has(lid):
		return
	lines.append(lid)
	if str(g.get("active", "")) == "":
		g["active"] = lid  # 首条线自动设为生效
	g["lines"] = lines
	_cur()["growth"] = g
	_dirty = true
	_update_status()
	_refresh_growth_section()
	_refresh_resolved_labels()


func _on_growth_line_remove(lid: String) -> void:
	if _idx < 0:
		return
	var g := _growth(_cur())
	var lines: Array = g.get("lines", [])
	lines.erase(lid)
	g["lines"] = lines
	if str(g.get("active", "")) == lid:
		g["active"] = str(lines[0]) if not lines.is_empty() else ""
	_cur()["growth"] = g
	_dirty = true
	_update_status()
	_refresh_growth_section()
	_refresh_resolved_labels()


func _on_growth_line_new() -> void:
	if _idx < 0:
		return
	# 以角色 id 命名派生唯一曲线 id；新曲线立即写 growth.json（共享资源，不进角色 dirty 事务）
	var base := "line_%s" % str(_cur().get("id", "curve"))
	var lid := base
	var n := 2
	while not _curve_def(lid).is_empty():
		lid = "%s_%d" % [base, n]
		n += 1
	_growth_curves.append({"id": lid, "tiers": []})
	_save_growth_json()
	var g := _growth(_cur())
	var lines: Array = g.get("lines", [])
	lines.append(lid)
	if str(g.get("active", "")) == "":
		g["active"] = lid
	g["lines"] = lines
	_cur()["growth"] = g
	_dirty = true
	_update_status()
	_refresh_growth_section()
	_refresh_resolved_labels()
	# 新建后直接进编辑器配档位
	_on_growth_edit(lid)


func _on_growth_edit(lid: String) -> void:
	var curve := _curve_def(lid)
	if curve.is_empty():
		_show_errors(["成长曲线 %s 在 growth.json 中不存在" % lid])
		return
	if _curve_editor == null:
		_curve_editor = preload("res://addons/character_designer/curve_editor.gd").new()
		get_editor_interface().get_base_control().add_child(_curve_editor)
		_curve_editor.curve_edited.connect(_on_curve_edited)
	_curve_editor.open_for(lid, _skill_names, _talent_defs, curve.get("tiers", []))


## 曲线编辑确认：引用校验（阻断）→ 写 growth.json → 刷新相关视图
func _on_curve_edited(lid: String, tiers: Array) -> void:
	var errors: Array = []
	for tier: Variant in tiers:
		if typeof(tier) != TYPE_DICTIONARY:
			continue
		for sid: Variant in (tier as Dictionary).get("skills", []):
			if not _skill_names.has(str(sid)):
				errors.append("档位 Lv%d 引用未知技能 \"%s\"" % [int((tier as Dictionary).get("level", 0)), str(sid)])
		for t: Variant in (tier as Dictionary).get("talents", []):
			var tid := str(t.get("id", "") if t is Dictionary else t)
			if not _talent_defs.has(tid):
				errors.append("档位 Lv%d 引用未知天赋 \"%s\"" % [int((tier as Dictionary).get("level", 0)), tid])
	if not errors.is_empty():
		_show_errors(["成长曲线 %s 未保存，请先修复：" % lid] + errors)
		return
	var curve := _curve_def(lid)
	if curve.is_empty():
		return
	curve["tiers"] = tiers
	_save_growth_json()
	print("[角色编辑器] 成长曲线 %s 已写入 %s" % [lid, GROWTH_PATH])
	_refresh_growth_section()
	_refresh_resolved_labels()


func _save_growth_json() -> void:
	var f := FileAccess.open(GROWTH_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"schema_version": 1, "curves": _growth_curves}, "  ", true))
	f.close()


# ---------------------------------------------------------------- 技能/天赋芯片

func _make_chip(category: String, icon_id: String, display: String, selected: bool) -> PanelContainer:
	var chip := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_BG
	style.set_border_width_all(2)
	style.border_color = COLOR_ON if selected else COLOR_OFF
	style.set_corner_radius_all(4)
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	chip.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	chip.add_child(row)
	var tex: Texture2D = _icon_db.get_icon(category, icon_id)
	if tex != null:
		var tr := TextureRect.new()
		tr.texture = tex
		tr.custom_minimum_size = Vector2(22, 22)
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(tr)
	var name_l := Label.new()
	name_l.text = display
	row.add_child(name_l)
	return chip


func _rebuild_chips() -> void:
	for child: Node in _skill_flow.get_children():
		child.queue_free()
	for sid: Variant in _skill_names.keys():
		var on := _idx >= 0 and (_cur().get("skills", []) as Array).has(str(sid))
		var chip := _make_chip(IconDB.CATEGORY_SKILLS, str(sid), str(_skill_names[sid]), on)
		chip.gui_input.connect(_on_skill_chip_input.bind(str(sid), chip))
		_skill_flow.add_child(chip)
	for child: Node in _talent_flow.get_children():
		child.queue_free()
	for tid: Variant in _talent_defs.keys():
		var on := _idx >= 0 and (_cur().get("talents", {}) as Dictionary).has(str(tid))
		var tdef: Dictionary = _talent_defs[tid]
		var icon := str(tdef.get("icon", ""))
		var chip := _make_chip(IconDB.CATEGORY_TALENTS, icon if icon != "" else str(tid), str(tdef.get("name", tid)), on)
		chip.gui_input.connect(_on_talent_chip_input.bind(str(tid), chip))
		_talent_flow.add_child(chip)


func _on_skill_chip_input(event: InputEvent, sid: String, chip: PanelContainer) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	if _idx < 0:
		return
	var skills: Array = _cur().get("skills", [])
	if skills.has(sid):
		skills.erase(sid)
	else:
		skills.append(sid)
	_cur()["skills"] = skills
	_swap_chip_style(chip, skills.has(sid))
	_dirty = true
	_update_status()
	_refresh_resolved_labels()


func _on_talent_chip_input(event: InputEvent, sid: String, chip: PanelContainer) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	if _idx < 0:
		return
	var tals: Dictionary = _cur().get("talents", {})
	if tals.has(sid):
		tals.erase(sid)
		if _focus_talent == sid:
			_focus_talent = ""
	else:
		tals[sid] = 1
		_focus_talent = sid
	_cur()["talents"] = tals
	_swap_chip_style(chip, tals.has(sid))
	_dirty = true
	_update_status()
	_refresh_rank_row()
	_refresh_resolved_labels()


func _swap_chip_style(chip: PanelContainer, on: bool) -> void:
	var style: StyleBoxFlat = chip.get_theme_stylebox("panel") as StyleBoxFlat
	if style != null:
		style.border_color = COLOR_ON if on else COLOR_OFF


## rank 行：跟随焦点天赋；上限 = ranks 表档数（无 ranks 恒 1，行禁用）
func _refresh_rank_row() -> void:
	var entry: Variant = null
	if _idx >= 0 and _focus_talent != "":
		entry = (_cur().get("talents", {}) as Dictionary).get(_focus_talent)
	var editable := entry != null
	_rank_row.visible = editable
	if not editable:
		return
	var tdef: Dictionary = _talent_defs.get(_focus_talent, {})
	var ranks: Array = tdef.get("gameplay", {}).get("ranks", [])
	_updating = true
	_rank_spin.max_value = maxi(1, ranks.size())
	_rank_spin.set_value_no_signal(maxi(1, int(entry)))
	_updating = false


func _on_rank_changed(v: int) -> void:
	if _updating or _idx < 0 or _focus_talent == "":
		return
	var tals: Dictionary = _cur().get("talents", {})
	if not tals.has(_focus_talent):
		return
	tals[_focus_talent] = maxi(1, v)
	_cur()["talents"] = tals
	_dirty = true
	_update_status()
	_refresh_resolved_labels()


func _refresh_resolved_labels() -> void:
	if _idx < 0:
		return
	var c := _cur()
	var sparts: Array = []
	for sid: Variant in _resolved_skills(c):
		sparts.append(str(_skill_names.get(str(sid), "%s（缺失!）" % str(sid))))
	_skill_resolved.text = "解析后：%s" % ("、".join(sparts) if not sparts.is_empty() else "（无技能）")
	var tparts: Array = []
	var rt := _resolved_talents(c)
	for tid: Variant in rt:
		if not _talent_defs.has(str(tid)):
			tparts.append("%s（缺失!）" % str(tid))
			continue
		var rank := int(rt[tid])
		tparts.append(str(_talent_defs[str(tid)].get("name", tid)) + (_roman(rank) if rank >= 2 else ""))
	_talent_resolved.text = "解析后：%s" % ("、".join(tparts) if not tparts.is_empty() else "（无天赋）")


# ---------------------------------------------------------------- CRUD

func _find_index_by_id(id: String) -> int:
	var chars: Array = _doc["characters"]
	for i: int in chars.size():
		if str((chars[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


func _on_new() -> void:
	var chars: Array = _doc["characters"]
	var n := 1
	var nid := "char_%03d" % n
	while _find_index_by_id(nid) >= 0:
		n += 1
		nid = "char_%03d" % n
	# 新建角色默认兵种 = 第一个未屏蔽兵种（旧兵种已屏蔽，不 Defaults 到它们）
	var default_class := ""
	for cdef: Variant in _classes:
		if not (cdef as Dictionary).get("editor_hidden", false):
			default_class = str((cdef as Dictionary).get("id", ""))
			break
	chars.append({
		"id": nid, "name": "新角色", "portrait": "", "team_default": "player",
		"class": default_class,
		"level": 1, "growth": {"lines": [], "active": ""},
		"skills": [], "talents": {}, "sprite": "", "notes": "",
	})
	_dirty = true
	_refresh_list()
	_select(chars.size() - 1)
	_update_status()
	_name_edit.grab_focus()
	_name_edit.select_all()


func _on_duplicate() -> void:
	if _idx < 0:
		return
	var copy: Dictionary = _cur().duplicate(true)
	var base_id := str(copy.get("id", "char"))
	var nid := base_id + "_copy"
	var k := 2
	while _find_index_by_id(nid) >= 0:
		nid = "%s_copy%d" % [base_id, k]
		k += 1
	copy["id"] = nid
	copy["name"] = str(copy.get("name", "")) + "副本"
	(_doc["characters"] as Array).append(copy)
	_dirty = true
	_refresh_list()
	_select((_doc["characters"] as Array).size() - 1)
	_update_status()
	_name_edit.grab_focus()
	_name_edit.select_all()


func _on_delete() -> void:
	if _idx < 0:
		return
	var c := _cur()
	_confirm("删除角色 %s（%s）？此操作在保存后生效。" % [str(c.get("name", "")), str(c.get("id", ""))], _do_delete)


func _do_delete() -> void:
	if _idx < 0:
		return
	(_doc["characters"] as Array).remove_at(_idx)
	var size := (_doc["characters"] as Array).size()
	_idx = mini(_idx, size - 1)
	_dirty = true
	_refresh_list()
	if size > 0:
		_select(_idx)
	_update_status()


# ---------------------------------------------------------------- 保存 / 重载

func _on_save() -> void:
	var errors := _validate()
	if not errors.is_empty():
		_show_errors(errors)
		return
	var f := FileAccess.open(CHARACTERS_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(_doc, "  ", true))
	f.close()
	_dirty = false
	_update_status()
	print("[角色编辑器] 已保存 %d 个角色 -> %s" % [(_doc["characters"] as Array).size(), CHARACTERS_PATH])


func _on_reload() -> void:
	if _dirty:
		_confirm("放弃未保存的更改并重新载入 %s？" % CHARACTERS_PATH, _do_reload)
	else:
		_do_reload()


func _do_reload() -> void:
	_load_jsons()
	_idx = -1
	_focus_talent = ""
	_refresh_list()
	if (_doc["characters"] as Array).size() > 0:
		_select(0)
	_dirty = false
	_update_status()


## 保存前阻断式校验：errors 非空即拒绝写入；warnings 只告警不阻断
func _validate() -> Array:
	var errors: Array = []
	var warnings: Array = []
	var re := RegEx.new()
	re.compile("^[a-zA-Z0-9_]+$")
	var seen := {}
	var class_ids := {}
	for cdef: Variant in _classes:
		class_ids[str((cdef as Dictionary).get("id", ""))] = true
	for c: Variant in _doc["characters"]:
		if typeof(c) != TYPE_DICTIONARY:
			continue
		var who := str((c as Dictionary).get("name", (c as Dictionary).get("id", "?")))
		var cid := str((c as Dictionary).get("id", ""))
		if cid == "":
			errors.append("%s：id 为空" % who)
		elif re.search(cid) == null:
			errors.append("%s：id \"%s\" 不合规（字母/数字/下划线）" % [who, cid])
		elif seen.has(cid):
			errors.append("id \"%s\" 重复（%s 与 %s）" % [cid, seen[cid], who])
		else:
			seen[cid] = who
		if str((c as Dictionary).get("name", "")) == "":
			errors.append("%s：名称为空" % cid)
		var cls := str((c as Dictionary).get("class", ""))
		if cls == "" or not class_ids.has(cls):
			errors.append("%s：未知兵种 \"%s\"" % [who, cls])
		for sid: Variant in (c as Dictionary).get("skills", []):
			if not _skill_names.has(str(sid)):
				errors.append("%s：未知技能 \"%s\"" % [who, sid])
		var et: Variant = (c as Dictionary).get("talents", {})
		if typeof(et) == TYPE_DICTIONARY:
			for tid: Variant in et:
				var tname := str(tid)
				if not _talent_defs.has(tname):
					errors.append("%s：未知天赋 \"%s\"" % [who, tname])
				else:
					var ranks: Array = (_talent_defs[tname] as Dictionary).get("gameplay", {}).get("ranks", [])
					if not ranks.is_empty() and int(et[tid]) > ranks.size():
						errors.append("%s：天赋 \"%s\" rank %d 超上限（共 %d 档）" % [who, tname, int(et[tid]), ranks.size()])
		# 成长线：lines 必须命中 growth.json，active 必须是 lines 成员
		var g: Variant = (c as Dictionary).get("growth", {})
		if typeof(g) == TYPE_DICTIONARY:
			var lines: Array = g.get("lines", [])
			var active := str(g.get("active", ""))
			for lid: Variant in lines:
				if _curve_def(str(lid)).is_empty():
					errors.append("%s：未知成长线 \"%s\"" % [who, str(lid)])
			if active != "" and not lines.has(active):
				errors.append("%s：growth.active \"%s\" 不在 lines %s 内" % [who, active, str(lines)])
		var p := str((c as Dictionary).get("portrait", ""))
		if p != "" and not FileAccess.file_exists("res://assets/portraits/%s.png" % p):
			warnings.append("%s：头像 portraits/%s.png 不存在（运行时回退兵种贴图）" % [who, p])
	for w: String in warnings:
		push_warning("[角色编辑器] " + w)
	return errors


# ---------------------------------------------------------------- 对话框

func _confirm(text: String, cb: Callable) -> void:
	if _confirm_dlg == null:
		_confirm_dlg = ConfirmationDialog.new()
		get_editor_interface().get_base_control().add_child(_confirm_dlg)
		_confirm_dlg.confirmed.connect(func():
			if _confirm_cb.is_valid():
				_confirm_cb.call())
	_confirm_cb = cb
	_confirm_dlg.dialog_text = text
	_confirm_dlg.popup_centered()


func _show_errors(errors: Array) -> void:
	if _error_dlg == null:
		_error_dlg = AcceptDialog.new()
		_error_dlg.title = "保存被拒绝"
		get_editor_interface().get_base_control().add_child(_error_dlg)
		_error_label = Label.new()
		_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_error_label.custom_minimum_size = Vector2(420, 0)
		_error_dlg.add_child(_error_label)
	_error_label.text = "请先修复以下问题：\n\n" + "\n".join(errors)
	_error_dlg.popup_centered()


# ---------------------------------------------------------------- 状态

func _update_status() -> void:
	_status.text = "● 有未保存更改" if _dirty else "已保存"
	_status.add_theme_color_override("font_color",
		Color(1.0, 0.62, 0.30) if _dirty else Color(0.55, 0.90, 0.55))
