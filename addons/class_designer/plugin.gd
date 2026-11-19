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

## 立绘模式（2026-11-19 端口：classes.json sprite_art，运行时 unit.gd 消费）：
## auto = 动画目录优先（assets/characters/<id>/，缺 idle_down.png 走静态回退链）；anim = 仅动画目录；
## static = 强制静态单帧 <id>_down.png（美术补的单帧立绘不被动画目录遮挡）
const ART_MODES := [
	["auto", "自动（动画目录优先）"],
	["anim", "强制动画目录"],
	["static", "强制静态立绘"],
]

## 设计案框架兵种（2026-11-19）：数值由 data/classes.json 按设计案直管，评级换算体系
## （grade_table 旧尺度）不适用于它们——_regen_classes 对这批 id 一律保留 classes.json
## 现有条目，绝不按评级重建，防止误保存覆盖设计数值。
const FRAMEWORK_CLASS_IDS := [
	"sword_warden", "heavy_guard", "lancer", "tactician", "bow_soldier",
	"light_cavalry", "heavy_cavalry", "imperial_guard", "white_strategist",
	"shenji_camp", "yulin_heavy_cavalry",
	"xiandeng_huben", "beidi_huwei", "xiqiang_light_cavalry",  # 2026-11-20 二期：先登虎贲/北地虎卫/西羌轻骑
]

var _table: Dictionary = {}
var _classes: Array = []   # class_grades.json 全量（含屏蔽项；保存时整体写回）
var _vis_map: Array = []   # 列表行 -> _classes 下标（过滤 editor_hidden 后的映射）
var _idx := -1             # _classes 下标（不是列表行号）

var _list: ItemList
var _name_edit: LineEdit
var _stat_opts := {}   # key -> OptionButton
var _stat_vals := {}   # key -> Label（换算结果预览）
var _move_spin: SpinBox
var _range_pattern: OptionButton
var _range_dist: SpinBox
var _art_mode: OptionButton
var _sprite_base: LineEdit
var _art_status: Label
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

	# 立绘端口（2026-11-19）：模式三选一 + 自定义贴图基名（留空 = 兵种 id），
	# 保存写入 class_grades.json（sprite_art/sprite_base）并透传进 classes.json，运行时 unit.gd 消费
	var art_row := HBoxContainer.new()
	right.add_child(art_row)
	art_row.add_child(_mk_label("立绘", 48))
	_art_mode = OptionButton.new()
	for m in ART_MODES:
		_art_mode.add_item(m[1])
	_art_mode.item_selected.connect(func(_i): _dirty = true; _update_art_status())
	art_row.add_child(_art_mode)
	var base_row := HBoxContainer.new()
	right.add_child(base_row)
	base_row.add_child(_mk_label("基名", 48))
	_sprite_base = LineEdit.new()
	_sprite_base.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sprite_base.placeholder_text = "留空 = 兵种 id"
	_sprite_base.tooltip_text = "自定义贴图基名：assets/characters/<基名>_down.png；换基名可让多个兵种共用一套图"
	_sprite_base.text_changed.connect(func(_t): _dirty = true; _update_art_status())
	base_row.add_child(_sprite_base)
	_art_status = _mk_label("", 0)
	_art_status.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_art_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_art_status)

	var hint := _mk_label("技能/天赋/成长不属兵种配置：\n角色表 characters.json 与成长表 growth.json（角色编辑器维护）\n\n设计案框架兵种（剑卫等 11 个）数值由 classes.json 直管：\n此处评级换算不生效，保存不会覆盖它们；带「旧」标的为已屏蔽兵种。\n\n立绘端口：模式与基名保存在本表（sprite_art/sprite_base），\n保存时透传进 classes.json，运行时单位按此装配贴图。")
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
	if not _vis_map.is_empty():
		_select_class(_vis_map[0])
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
	_vis_map.clear()
	for i in _classes.size():
		if (_classes[i] as Dictionary).get("editor_hidden", false):
			continue  # 已屏蔽旧兵种：不进列表（仍在 _classes 里，保存时原样写回）
		_vis_map.append(i)
		_list.add_item(str((_classes[i] as Dictionary)["name"]))


func _select_class(i: int) -> void:
	_idx = i
	var c: Dictionary = _classes[i]
	_name_edit.text = c["name"]
	for k in STAT_KEYS:
		_stat_opts[k].select(_table["grade_order"].find(c[k]))
	_move_spin.set_value_no_signal(c["move"])
	_range_pattern.select(_pattern_index(c["range"]["pattern"]))
	_range_dist.set_value_no_signal(c["range"]["dist"])
	# 立绘端口载入：class_grades 条目优先；老档未写时回退 classes.json 现有值（框架兵种透传链）
	var legacy := _legacy_class_entry(str(c["id"]))
	var art := str(c.get("sprite_art", legacy.get("sprite_art", "auto")))
	var mode_i := 0
	for m in ART_MODES.size():
		if ART_MODES[m][0] == art:
			mode_i = m
	_art_mode.select(mode_i)
	_sprite_base.text = str(c.get("sprite_base", legacy.get("sprite_base", "")))
	_update_art_status()
	_update_previews()
	_dirty = false


## classes.json 现有条目查询（只读；用于立绘端口回退显示与透传注入）
func _legacy_class_entry(gid: String) -> Dictionary:
	if not FileAccess.file_exists(CLASSES_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CLASSES_PATH))
	if typeof(parsed) != TYPE_ARRAY:
		return {}
	for e in parsed:
		if typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("id", "")) == gid:
			return e
	return {}


## 立绘端口状态行：按当前模式/基名探测实际会解析到的资源，给设计师即时反馈
func _update_art_status() -> void:
	if _idx < 0:
		_art_status.text = ""
		return
	var gid := str((_classes[_idx] as Dictionary).get("id", ""))
	var base := _sprite_base.text.strip_edges()
	if base.is_empty():
		base = gid
	var art: String = ART_MODES[_art_mode.selected][0]
	var parts := []
	if art != "static":
		var anim_ok := FileAccess.file_exists("res://assets/characters/%s/idle_down.png" % base)
		parts.append("动画目录：%s" % ("有（优先显示）" if anim_ok else "无"))
	if art != "anim":
		var st_ok := FileAccess.file_exists("res://assets/characters/%s_down.png" % base)
		parts.append("静态立绘：%s" % ("有" if st_ok else "缺失"))
	_art_status.text = "基名 %s → %s" % [base, "；".join(parts)]


func _on_class_selected(row: int) -> void:
	if row >= 0 and row < _vis_map.size():
		_select_class(_vis_map[row])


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
	# 立绘端口写回：static/anim 显式记录，auto 与空基名清键（保持表干净）
	var art: String = ART_MODES[_art_mode.selected][0]
	if art == "auto":
		c.erase("sprite_art")
	else:
		c["sprite_art"] = art
	var base := _sprite_base.text.strip_edges()
	if base.is_empty():
		c.erase("sprite_base")
	else:
		c["sprite_base"] = base

	var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GRADES_PATH))
	var f := FileAccess.open(GRADES_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"comment": old.get("comment", ""), "classes": _classes}, "  ", true))
	f.close()
	_regen_classes()
	_refresh_list()
	var row := _vis_map.find(_idx)
	if row >= 0:
		_list.select(row)
	_dirty = false
	print("[兵种设计师] 已保存 %s 并重建 classes.json" % c["name"])


func _regen_classes() -> void:
	var legacy := []
	if FileAccess.file_exists(CLASSES_PATH):
		legacy = JSON.parse_string(FileAccess.get_file_as_string(CLASSES_PATH))
	var legacy_by_id := {}
	for c in legacy:
		legacy_by_id[(c as Dictionary).get("id", "")] = c
	var new_ids := {}
	for g in _classes:
		new_ids[g["id"]] = true
	var out := []
	for g in _classes:
		var gid := str(g["id"])
		if FRAMEWORK_CLASS_IDS.has(gid) and legacy_by_id.has(gid):
			# 设计案框架兵种：保留 classes.json 现有条目（数值按设计案直管），不按评级重建；
			# 立绘端口字段以本表为准注入（透传条目是 classes.json 的深引用，须复制后再改）
			var entry: Dictionary = (legacy_by_id[gid] as Dictionary).duplicate()
			if g.has("sprite_art"):
				entry["sprite_art"] = g["sprite_art"]
			elif entry.has("sprite_art"):
				entry.erase("sprite_art")
			if g.has("sprite_base"):
				entry["sprite_base"] = g["sprite_base"]
			elif entry.has("sprite_base"):
				entry.erase("sprite_base")
			out.append(entry)
			continue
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
	if g.get("editor_hidden", false):  # 编辑器屏蔽标记透传（运行时 CatalogDB 不读、无副作用）
		entry["editor_hidden"] = true
	if g.has("sprite_art"):  # 立绘端口透传（runtime unit.gd sprite_art 消费）
		entry["sprite_art"] = g["sprite_art"]
	if g.has("sprite_base"):  # 自定义贴图基名透传（空 = 兵种 id，不写键）
		entry["sprite_base"] = g["sprite_base"]
	return entry
