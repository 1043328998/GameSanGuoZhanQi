@tool
extends EditorPlugin
## 兵种设计师（2026-11-08 成长线改造后：纯底层规则编辑器）：
## 只编辑 data/class_grades.json 的 名称/五维评级/移动/射程模式，
## 保存时按 data/grade_table.json 换算数值并重建 data/classes.json（运行时视角）。
## 与 tools/gen_classes.py 逻辑一致；常数唯一来源 = grade_table.json。
##
## 定位边界（本插件不涉及任何天赋/技能/成长配置）：
##   技能/天赋归属 = data/characters.json（角色编辑器维护）
##   等级成长曲线 = data/growth.json（角色编辑器维护，角色经 growth 字段引用）
##   天赋图标 = ability-db/talents.json（能力管理器面板维护）
## 兵种表仅保留 effects 触发类职业规则的只读透传（class_grades.json 定义、UI 不编辑）。

const GRADES_PATH := "res://data/class_grades.json"
const TABLE_PATH := "res://data/grade_table.json"
const CLASSES_PATH := "res://data/classes.json"

const STAT_KEYS := ["hp", "mp", "atk", "def", "tec"]
const RANGE_PATTERNS := [
	["diamond", "菱形"],
	["ring", "周围一圈"],
	["cross", "十字"],
	["hollow_diamond", "镂空菱形"],
]

var _table: Dictionary = {}
var _classes: Array = []
var _idx := -1

var _list: ItemList
var _name_edit: LineEdit
var _stat_opts := {}   # key -> OptionButton
var _stat_vals := {}   # key -> Label（换算结果预览）
var _move_spin: SpinBox
var _range_pattern: OptionButton
var _range_dist: SpinBox
var _dirty := false

var _dock: Control


func _enter_tree() -> void:
	_load_jsons()
	var dock := VBoxContainer.new()
	dock.name = "兵种设计师"
	_dock = dock

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock.add_child(split)

	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(110, 0)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_class_selected)
	split.add_child(_list)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(scroll)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(right)

	var name_row := HBoxContainer.new()
	right.add_child(name_row)
	name_row.add_child(_mk_label("名称"))
	_name_edit = LineEdit.new()
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(func(_t): _dirty = true)
	name_row.add_child(_name_edit)

	for k in STAT_KEYS:
		var row := HBoxContainer.new()
		right.add_child(row)
		row.add_child(_mk_label(_table["stats"][k]["label"], 48))
		var opt := OptionButton.new()
		opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for g in _table["grade_order"]:
			opt.add_item(g)
		opt.item_selected.connect(func(_i, key = k): _on_stat_changed(key))
		row.add_child(opt)
		_stat_vals[k] = _mk_label("", 40)
		row.add_child(_stat_vals[k])
		_stat_opts[k] = opt

	var move_row := HBoxContainer.new()
	right.add_child(move_row)
	move_row.add_child(_mk_label("移动", 48))
	_move_spin = SpinBox.new()
	_move_spin.min_value = 1
	_move_spin.max_value = 10
	_move_spin.value_changed.connect(func(_v): _dirty = true)
	move_row.add_child(_move_spin)

	var range_row := HBoxContainer.new()
	right.add_child(range_row)
	range_row.add_child(_mk_label("射程", 48))
	_range_pattern = OptionButton.new()
	for p in RANGE_PATTERNS:
		_range_pattern.add_item(p[1])
	_range_pattern.item_selected.connect(func(_i): _dirty = true)
	range_row.add_child(_range_pattern)
	_range_dist = SpinBox.new()
	_range_dist.min_value = 1
	_range_dist.max_value = 5
	_range_dist.value_changed.connect(func(_v): _dirty = true)
	range_row.add_child(_range_dist)

	var hint := _mk_label("技能/天赋/成长不属兵种配置：\n角色表 characters.json 与成长表 growth.json（角色编辑器维护）")
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(hint)

	var btns := HBoxContainer.new()
	dock.add_child(btns)
	var save_btn := Button.new()
	save_btn.text = "保存并生成 classes.json"
	save_btn.pressed.connect(_on_save)
	btns.add_child(save_btn)
	var reload_btn := Button.new()
	reload_btn.text = "重新载入"
	reload_btn.pressed.connect(_on_reload)
	btns.add_child(reload_btn)

	_refresh_list()
	if _classes.size() > 0:
		_select_class(0)
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, dock)


func _exit_tree() -> void:
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null


func _mk_label(text: String, min_w := 0) -> Label:
	var l := Label.new()
	l.text = text
	if min_w > 0:
		l.custom_minimum_size.x = min_w
	return l


# ---- 数据 ----

func _load_jsons() -> void:
	_table = JSON.parse_string(FileAccess.get_file_as_string(TABLE_PATH))
	_classes = JSON.parse_string(FileAccess.get_file_as_string(GRADES_PATH))["classes"]


func _refresh_list() -> void:
	_list.clear()
	for c in _classes:
		_list.add_item(c["name"])


func _select_class(i: int) -> void:
	_idx = i
	var c: Dictionary = _classes[i]
	_name_edit.text = c["name"]
	for k in STAT_KEYS:
		_stat_opts[k].select(_table["grade_order"].find(c[k]))
	_move_spin.set_value_no_signal(c["move"])
	_range_pattern.select(_pattern_index(c["range"]["pattern"]))
	_range_dist.set_value_no_signal(c["range"]["dist"])
	_update_previews()
	_dirty = false


func _on_class_selected(i: int) -> void:
	_select_class(i)


func _on_stat_changed(key: String) -> void:
	_update_previews()
	_dirty = true


func _update_previews() -> void:
	for k in STAT_KEYS:
		var g: String = _table["grade_order"][_stat_opts[k].selected]
		_stat_vals[k].text = str(_convert(g, _table["stats"][k]))


func _pattern_index(pat: String) -> int:
	for i in RANGE_PATTERNS.size():
		if RANGE_PATTERNS[i][0] == pat:
			return i
	return 0


func _convert(grade: String, cfg: Dictionary) -> int:
	var p: float = _table["grade_points"][grade]
	return maxi(int(cfg["min"]), int(round(cfg["base"] + cfg["per_point"] * p)))


func _on_reload(_b = null) -> void:
	_load_jsons()
	_refresh_list()


# ---- 保存 ----

func _on_save() -> void:
	if _idx < 0:
		return
	var c: Dictionary = _classes[_idx]
	c["name"] = _name_edit.text
	for k in STAT_KEYS:
		c[k] = _table["grade_order"][_stat_opts[k].selected]
	c["move"] = int(_move_spin.value)
	c["range"] = {
		"pattern": RANGE_PATTERNS[_range_pattern.selected][0],
		"dist": int(_range_dist.value),
	}

	var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GRADES_PATH))
	var f := FileAccess.open(GRADES_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"comment": old.get("comment", ""), "classes": _classes}, "  ", true))
	f.close()
	_regen_classes()
	_refresh_list()
	_list.select(_idx)
	_dirty = false
	print("[兵种设计师] 已保存 %s 并重建 classes.json" % c["name"])


func _regen_classes() -> void:
	var legacy := []
	if FileAccess.file_exists(CLASSES_PATH):
		legacy = JSON.parse_string(FileAccess.get_file_as_string(CLASSES_PATH))
	var new_ids := {}
	for g in _classes:
		new_ids[g["id"]] = true
	var out := []
	for g in _classes:
		out.append(_to_runtime(g))
	for c in legacy:
		if not new_ids.has(c.get("id")):
			out.append(c)
	var f := FileAccess.open(CLASSES_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(out, " ", false))
	f.close()


func _to_runtime(g: Dictionary) -> Dictionary:
	var base := {}
	for k in STAT_KEYS:
		# tec 是设计师侧键名，运行时 Unit.setup 只认 technique——生成即换算，两处口径一致
		base["technique" if k == "tec" else k] = _convert(g[k], _table["stats"][k])
	base["move"] = g["move"]
	base["range"] = g["range"]["dist"]
	var entry := {
		"id": g["id"],
		"name": g["name"],
		"base": base,
		"growth": {},
		"range_pattern": g["range"]["pattern"],
	}
	if g.has("effects"):  # 触发类职业规则挂载点（表驱动, 见 ability_resolver；UI 不编辑, 原样保留）
		entry["effects"] = g["effects"]
	return entry
