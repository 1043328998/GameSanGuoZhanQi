@tool
extends EditorPlugin
## 兵种设计师：编辑 data/class_grades.json（设计师视角：评级/移动力/射程模式），
## 保存时按 data/grade_table.json 换算数值并重建 data/classes.json（运行时视角）。
## 与 tools/gen_classes.py 逻辑一致；常数唯一来源 = grade_table.json。

const GRADES_PATH := "res://data/class_grades.json"
const TABLE_PATH := "res://data/grade_table.json"
const CLASSES_PATH := "res://data/classes.json"
const SKILLS_PATH := "res://data/skills.json"    # level_kit 技能选项目录
const TALENTS_PATH := "res://data/talents.json"  # level_kit 天赋选项目录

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

# 等级成长（level_kit）：dock 只留一览，编辑走专用弹出窗口（kit_editor.gd）
var _kit: Array = []          # 当前选中兵种的档位数组 [{level, skills[], talents[{id,rank}]...]}（工作副本）
var _kit_summary: Label       # 一览行（"Lv5 · Lv10"）
var _kit_editor: ConfirmationDialog # 懒加载的等级成长编辑器窗口
var _skill_names := {}        # 技能 id -> 显示名（编辑器窗口选项目录，打开时加载）
var _talent_defs := {}        # 天赋 id -> 定义（含 ranks；编辑器 rank 上限与预览数值用）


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

	# ---- 等级成长（level_kit）：dock 一览 + 专用编辑窗口（图标芯片/多天赋/rank/实时预览） ----
	right.add_child(_mk_label("等级成长（达到等级自动获得技能/天赋）"))
	_kit_summary = _mk_label("")
	right.add_child(_kit_summary)
	var kit_btn := Button.new()
	kit_btn.text = "编辑等级成长…"
	kit_btn.pressed.connect(_on_kit_edit_open)
	right.add_child(kit_btn)

	var btns := HBoxContainer.new()
	dock.add_child(btns)
	var save_btn := Button.new()
	save_btn.text = "保存并生成 classes.json"
	save_btn.pressed.connect(_on_save)
	btns.add_child(save_btn)
	var reload_btn := Button.new()
	reload_btn.text = "重新载入"
	reload_btn.pressed.connect(func(_b = null): _load_jsons(); _refresh_list())
	btns.add_child(reload_btn)

	_refresh_list()
	if _classes.size() > 0:
		_select_class(0)
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, dock)


func _exit_tree() -> void:
	if _kit_editor != null and is_instance_valid(_kit_editor):
		_kit_editor.queue_free()
		_kit_editor = null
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


## 编辑器选项目录（技能名/天赋定义）：打开编辑窗口时加载并缓存；天赋目录本插件不修改，只读
func _load_kit_catalogs() -> void:
	_skill_names = {}
	if FileAccess.file_exists(SKILLS_PATH):
		for sk: Variant in JSON.parse_string(FileAccess.get_file_as_string(SKILLS_PATH)):
			if typeof(sk) == TYPE_DICTIONARY and sk.has("id"):
				_skill_names[str(sk["id"])] = str(sk.get("name", ""))
	_talent_defs = {}
	if FileAccess.file_exists(TALENTS_PATH):
		var talents: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TALENTS_PATH))
		for tid: Variant in talents:
			if str(tid).begins_with("_"):
				continue
			if typeof(talents[tid]) == TYPE_DICTIONARY:
				_talent_defs[str(tid)] = talents[tid]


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
	_kit = []
	for tier: Variant in c.get("level_kit", []):
		if typeof(tier) == TYPE_DICTIONARY:
			_kit.append(tier.duplicate(true))
	_update_kit_summary()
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


# ---- 等级成长（level_kit）：专用编辑窗口 ----

## dock 一览行：档位等级列表（未配置 = 提示文案）
func _update_kit_summary() -> void:
	if _kit.is_empty():
		_kit_summary.text = "（未配置：单位不随等级获得额外技能/天赋）"
		return
	var lvs: Array = []
	for tier: Dictionary in _kit:
		lvs.append("Lv%d" % int(tier.get("level", 0)))
	lvs.sort()
	_kit_summary.text = "档位：%s" % " · ".join(lvs)


## 打开等级成长编辑器：懒加载窗口 + 挂载编辑器基控 + 装载当前兵种工作副本
func _on_kit_edit_open() -> void:
	if _idx < 0:
		return
	if _skill_names.is_empty() or _talent_defs.is_empty():
		_load_kit_catalogs()
	if _kit_editor == null:
		_kit_editor = preload("res://addons/class_designer/kit_editor.gd").new()
		get_editor_interface().get_base_control().add_child(_kit_editor)
		_kit_editor.kit_edited.connect(_on_kit_editor_confirmed)
	_kit_editor.open_for(_classes[_idx], _table, _skill_names, _talent_defs, _kit)


## 窗口确认：工作副本写回 + 一览刷新 + 标脏（保存仍走 dock 的"保存并生成"）
func _on_kit_editor_confirmed(kit: Array) -> void:
	_kit = kit
	_update_kit_summary()
	_dirty = true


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
	if _kit.is_empty():
		c.erase("level_kit")
	else:
		c["level_kit"] = _kit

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
		base[k] = _convert(g[k], _table["stats"][k])
	base["move"] = g["move"]
	base["range"] = g["range"]["dist"]
	var entry := {
		"id": g["id"],
		"name": g["name"],
		"base": base,
		"growth": {},
		"default_skills": [],
		"range_pattern": g["range"]["pattern"],
	}
	if g.has("effects"):  # 触发类专属能力挂载点（表驱动, 见 ability_resolver；UI 暂不编辑, 原样保留）
		entry["effects"] = g["effects"]
	if g.has("level_kit"):  # 等级成长档位（运行时 unit_factory 按等级收集；本插件"等级成长"区编辑）
		entry["level_kit"] = g["level_kit"]
	return entry
