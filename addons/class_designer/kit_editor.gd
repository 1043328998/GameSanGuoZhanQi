@tool
extends ConfirmationDialog
## 等级成长（level_kit）专用编辑窗口（兵种设计师 2026-11-01 改版）：
## dock 面板只留一览，本词条出独立大窗口编辑——左档位列表 / 中图标芯片编辑区 / 右实时预览。
##
## 数据口径（与运行时 unit_factory 严格同源）：
##   档位 = {"level": int, "skills": [技能 id...], "talents": [{"id", "rank"}...]}
##   天赋 rank 升级 = 同天赋跨档取最高 rank；rank 参数取 talents.json 的 ranks 表（见 ability_resolver.apply_rank）。
## 确认（OK）时经 kit_edited 回传编辑后的档位数组（深拷贝），调用方负责写回与标脏；取消不产生任何副作用。

signal kit_edited(kit: Array)

const COLOR_ON := Color(0.85, 0.65, 0.25)    # 选中芯片：琥珀边框（与战场技能芯片同族）
const COLOR_OFF := Color(0.22, 0.24, 0.28)
const COLOR_BG := Color(0.13, 0.14, 0.17)

var _kit: Array = []                 # 工作副本（编辑器内唯一可变状态）
var _class: Dictionary = {}          # class_grades 条目（评级 → 预览换算）
var _table: Dictionary = {}          # grade_table.json
var _skill_names := {}               # 技能 id -> 显示名
var _talent_defs := {}               # 天赋 id -> 定义（ranks 表在此，预览注入实际数值）
var _icon_db := IconDB.new()

var _tier_list: ItemList
var _level_spin: SpinBox
var _skill_flow: HFlowContainer
var _talent_flow: HFlowContainer
var _rank_row: HBoxContainer
var _rank_spin: SpinBox
var _preview: VBoxContainer
var _tier_idx := -1
var _focus_talent := ""              # rank 行当前编辑的天赋 id（点亮的芯片之一）
var _updating := false               # 程序化刷新守卫


func _init() -> void:
	title = "等级成长编辑器"
	ok_button_text = "确定"
	cancel_button_text = "取消"
	min_size = Vector2i(960, 600)
	confirmed.connect(_on_confirmed)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(body)

	# ---- 左：档位列表 ----
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(170, 0)
	body.add_child(left)
	var tier_title := Label.new()
	tier_title.text = "档位（按等级）"
	left.add_child(tier_title)
	_tier_list = ItemList.new()
	_tier_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tier_list.item_selected.connect(_on_tier_selected)
	left.add_child(_tier_list)
	var tier_btns := HBoxContainer.new()
	left.add_child(tier_btns)
	var add_btn := Button.new()
	add_btn.text = "添加"
	add_btn.pressed.connect(_on_tier_add)
	tier_btns.add_child(add_btn)
	var del_btn := Button.new()
	del_btn.text = "删除"
	del_btn.pressed.connect(_on_tier_del)
	tier_btns.add_child(del_btn)

	# ---- 中：档位内容编辑（等级 + 技能芯片 + 天赋芯片 + rank 行） ----
	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.custom_minimum_size = Vector2(340, 0)
	body.add_child(mid)
	var lvl_row := HBoxContainer.new()
	mid.add_child(lvl_row)
	lvl_row.add_child(_mk_label("达成等级 ≥", 76))
	_level_spin = SpinBox.new()
	_level_spin.min_value = 1
	_level_spin.max_value = 99
	_level_spin.value_changed.connect(func(_v): _on_tier_edited())
	lvl_row.add_child(_level_spin)

	mid.add_child(_mk_label("技能（点选切换）"))
	var sk_scroll := ScrollContainer.new()
	sk_scroll.custom_minimum_size = Vector2(0, 120)
	sk_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.add_child(sk_scroll)
	_skill_flow = HFlowContainer.new()
	_skill_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sk_scroll.add_child(_skill_flow)

	mid.add_child(_mk_label("天赋（点选切换；rank 升级 = 跨档提数值）"))
	var ta_scroll := ScrollContainer.new()
	ta_scroll.custom_minimum_size = Vector2(0, 120)
	ta_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.add_child(ta_scroll)
	_talent_flow = HFlowContainer.new()
	_talent_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ta_scroll.add_child(_talent_flow)

	_rank_row = HBoxContainer.new()
	_rank_row.add_child(_mk_label("天赋等级", 76))
	_rank_spin = SpinBox.new()
	_rank_spin.min_value = 1
	_rank_spin.max_value = 1
	_rank_spin.value_changed.connect(func(_v): _on_rank_edited())
	_rank_row.add_child(_rank_spin)
	var rank_hint := Label.new()
	rank_hint.text = "（选中已点亮的天赋后调整；上限 = ranks 表档数）"
	_rank_row.add_child(rank_hint)
	mid.add_child(_rank_row)

	# ---- 右：实时预览 ----
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(300, 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(right)
	right.add_child(_mk_label("预览（单位实际获得）"))
	var pv_scroll := ScrollContainer.new()
	pv_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pv_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(pv_scroll)
	_preview = VBoxContainer.new()
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pv_scroll.add_child(_preview)


# ---------------------------------------------------------------- 打开入口

## 装载数据并打开窗口；kit 为当前兵种的 level_kit 数组（直接深拷贝为工作副本，调用方数据不受影响）
func open_for(class_def: Dictionary, table: Dictionary, skill_names: Dictionary, talent_defs: Dictionary, kit: Array) -> void:
	_class = class_def
	_table = table
	_skill_names = skill_names
	_talent_defs = talent_defs
	_kit = []
	for tier: Variant in kit:
		if typeof(tier) != TYPE_DICTIONARY:
			continue
		_kit.append(_normalize_tier(tier))
	_kit.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int((a as Dictionary)["level"]) < int((b as Dictionary)["level"]))
	_tier_idx = 0 if not _kit.is_empty() else -1
	_focus_talent = ""
	_rebuild_all()
	popup_centered()


# ---------------------------------------------------------------- 数据小件

## 档位规范化为对象形态：talents 字符串 id → {"id", "rank": 1}（保存/运行时均兼容两种写法）
func _normalize_tier(tier: Dictionary) -> Dictionary:
	var out := tier.duplicate(true)
	var talents: Array = []
	for t: Variant in tier.get("talents", []):
		if typeof(t) == TYPE_DICTIONARY:
			talents.append({"id": str(t.get("id", "")), "rank": maxi(1, int(t.get("rank", 1)))})
		else:
			talents.append({"id": str(t), "rank": 1})
	out["talents"] = talents
	out["skills"] = tier.get("skills", []).duplicate()
	return out


## 当前档位的天赋条目（无则 null）
func _tier_talent(tier: Dictionary, tid: String) -> Variant:
	for t: Dictionary in tier.get("talents", []):
		if str(t.get("id", "")) == tid:
			return t
	return null


func _mk_label(text: String, min_w := 0) -> Label:
	var l := Label.new()
	l.text = text
	if min_w > 0:
		l.custom_minimum_size.x = min_w
	return l


## 档位一览行文本
func _tier_label(tier: Dictionary) -> String:
	return "Lv%d  技能×%d  天赋×%d" % [
		int(tier.get("level", 0)),
		(tier.get("skills", []) as Array).size(),
		(tier.get("talents", []) as Array).size(),
	]


# ---------------------------------------------------------------- 芯片

## 图标芯片：正式图标 → 占位色块+首字（IconDB 三级回退口径与战场一致）；selected = 琥珀边框
func _make_chip(category: String, id: String, display: String, selected: bool) -> PanelContainer:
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
	var tex: Texture2D = _icon_db.get_icon(category, id)
	if tex != null:
		var tr := TextureRect.new()
		tr.texture = tex
		tr.custom_minimum_size = Vector2(22, 22)
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(tr)
	else:
		var block := PanelContainer.new()
		var bs := StyleBoxFlat.new()
		bs.bg_color = _icon_db.placeholder_color(category, id)
		bs.set_corner_radius_all(3)
		block.add_theme_stylebox_override("panel", bs)
		block.custom_minimum_size = Vector2(22, 22)
		var fc := Label.new()
		fc.text = _icon_db.first_char(display)
		fc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		fc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		fc.set_anchors_preset(Control.PRESET_FULL_RECT)
		block.add_child(fc)
		row.add_child(block)
	var name_l := Label.new()
	name_l.text = display
	row.add_child(name_l)
	return chip


## 重建芯片网格（技能/天赋目录全量 × 当前档位的点亮状态）
func _rebuild_chips() -> void:
	for child: Node in _skill_flow.get_children():
		child.queue_free()
	for sid: Variant in _skill_names.keys():
		var on := false
		if _tier_idx >= 0:
			on = (_kit[_tier_idx].get("skills", []) as Array).has(str(sid))
		var chip := _make_chip(IconDB.CATEGORY_SKILLS, str(sid), str(_skill_names[sid]), on)
		chip.gui_input.connect(_on_skill_chip_input.bind(str(sid), chip))
		_skill_flow.add_child(chip)
	for child: Node in _talent_flow.get_children():
		child.queue_free()
	for tid: Variant in _talent_defs.keys():
		var on := false
		if _tier_idx >= 0:
			on = _tier_talent(_kit[_tier_idx], str(tid)) != null
		var name := str(_talent_defs[tid].get("name", tid))
		var chip := _make_chip(IconDB.CATEGORY_SKILLS, str(tid), name, on)
		chip.gui_input.connect(_on_talent_chip_input.bind(str(tid), chip))
		_talent_flow.add_child(chip)
	_refresh_rank_row()


# ---------------------------------------------------------------- 交互

func _on_tier_selected(i: int) -> void:
	if _updating:
		return
	_tier_idx = i
	_refresh_tier_editor()


func _on_tier_add() -> void:
	var lv := 5
	if not _kit.is_empty():
		lv = int(_kit[_kit.size() - 1]["level"]) + 5
	_kit.append({"level": lv, "skills": [], "talents": []})
	_tier_idx = _kit.size() - 1
	_focus_talent = ""
	_rebuild_all()


func _on_tier_del() -> void:
	if _tier_idx < 0 or _tier_idx >= _kit.size():
		return
	_kit.remove_at(_tier_idx)
	_rebuild_all()


## 档位内任何编辑（等级/点亮态/rank）后统一走这里：刷新列表行 + rank 行 + 预览
func _on_tier_edited() -> void:
	if _updating or _tier_idx < 0 or _tier_idx >= _kit.size():
		return
	_kit[_tier_idx]["level"] = int(_level_spin.value)
	_updating = true
	_tier_list.set_item_text(_tier_idx, _tier_label(_kit[_tier_idx]))
	_updating = false
	_rebuild_preview()


func _on_skill_chip_input(event: InputEvent, sid: String, chip: PanelContainer) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	if _tier_idx < 0:
		return
	var tier: Dictionary = _kit[_tier_idx]
	var skills: Array = tier["skills"]
	if skills.has(sid):
		skills.erase(sid)
	else:
		skills.append(sid)
	_swap_chip_style(chip, skills.has(sid))
	_on_tier_edited()


func _on_talent_chip_input(event: InputEvent, tid: String, chip: PanelContainer) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	if _tier_idx < 0:
		return
	var tier: Dictionary = _kit[_tier_idx]
	var entry: Variant = _tier_talent(tier, tid)
	if entry != null:
		(tier["talents"] as Array).erase(entry)
		if _focus_talent == tid:
			_focus_talent = ""
	else:
		(tier["talents"] as Array).append({"id": tid, "rank": 1})
		_focus_talent = tid   # 新点亮的天赋顺手进入 rank 编辑
	_swap_chip_style(chip, entry == null)
	_on_tier_edited()
	_refresh_rank_row()


func _swap_chip_style(chip: PanelContainer, on: bool) -> void:
	var style: StyleBoxFlat = chip.get_theme_stylebox("panel") as StyleBoxFlat
	if style != null:
		style.border_color = COLOR_ON if on else COLOR_OFF


## rank 行：跟随焦点天赋（点亮的 talent 芯片）；上限 = ranks 表档数（无 ranks 恒 1，行禁用）
func _refresh_rank_row() -> void:
	var entry: Variant = null
	if _tier_idx >= 0 and _focus_talent != "":
		entry = _tier_talent(_kit[_tier_idx], _focus_talent)
	var editable := entry != null
	_rank_row.visible = editable
	if not editable:
		return
	var tdef: Dictionary = _talent_defs.get(_focus_talent, {})
	var ranks: Array = tdef.get("ranks", [])
	_updating = true
	_rank_spin.max_value = maxi(1, ranks.size())
	_rank_spin.value = int((entry as Dictionary).get("rank", 1))
	_updating = false


func _on_rank_edited() -> void:
	if _updating or _tier_idx < 0 or _focus_talent == "":
		return
	var entry: Variant = _tier_talent(_kit[_tier_idx], _focus_talent)
	if entry == null:
		return
	(entry as Dictionary)["rank"] = int(_rank_spin.value)
	_rebuild_preview()


# ---------------------------------------------------------------- 刷新

func _rebuild_all() -> void:
	_updating = true
	_tier_list.clear()
	for tier: Dictionary in _kit:
		_tier_list.add_item(_tier_label(tier))
	if _tier_idx >= _kit.size():
		_tier_idx = _kit.size() - 1
	if _tier_idx >= 0:
		_tier_list.select(_tier_idx)
	_updating = false
	_refresh_tier_editor()


func _refresh_tier_editor() -> void:
	_updating = true
	if _tier_idx >= 0:
		_level_spin.value = int(_kit[_tier_idx].get("level", 1))
	else:
		_level_spin.value = 1
	_updating = false
	_rebuild_chips()
	_rebuild_preview()


# ---------------------------------------------------------------- 预览

## 天赋生效定义（apply_rank 同口径，本地复刻避免编辑器依赖战场脚本）：
## 顶层字段为基底，ranks[rank-1] 同名覆盖；档位带 effects 整组替换
func _apply_rank(tdef: Dictionary, rank: int) -> Dictionary:
	var ranks: Array = tdef.get("ranks", [])
	if ranks.is_empty():
		return tdef
	var idx := clampi(rank - 1, 0, ranks.size() - 1)
	var out := tdef.duplicate()
	out.erase("ranks")
	for k: Variant in (ranks[idx] as Dictionary):
		out[k] = ranks[idx][k]
	return out


## desc {参数} 注入（与 info_drawer 同口径：标量字段替换占位）
func _fill_params(desc: String, d: Dictionary) -> String:
	var out := desc
	for k: Variant in d:
		var v: Variant = d[k]
		if typeof(v) == TYPE_STRING or typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			out = out.replace("{%s}" % str(k), str(v))
	return out


func _roman(rank: int) -> String:
	const NUM := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ", "Ⅴ", "Ⅵ", "Ⅶ", "Ⅷ", "Ⅸ", "Ⅹ"]
	return NUM[clampi(rank - 1, 0, 9)]


## 评级 → 数值（与 plugin.gd/_convert 同公式）
func _convert(grade: String, cfg: Dictionary) -> int:
	var p: float = _table["grade_points"][grade]
	return maxi(int(cfg["min"]), int(round(cfg["base"] + cfg["per_point"] * p)))


func _rebuild_preview() -> void:
	for child: Node in _preview.get_children():
		child.queue_free()
	if _class.is_empty():
		return
	# Lv1 基准属性（评级换算；v2 兵种 growth 为空，升级不加成——晋升体系未定）
	var base := "Lv1 基准："
	for k in ["hp", "mp", "atk", "def", "tec"]:
		base += "%s%d " % [str(_table["stats"][k]["label"]), _convert(str(_class[k]), _table["stats"][k])]
	base += "移%d 射%d" % [int(_class["move"]), int(_class["range"]["dist"])]
	var base_l := Label.new()
	base_l.text = base
	base_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview.add_child(base_l)
	if _kit.is_empty():
		var empty := Label.new()
		empty.text = "（未配置档位：单位任何等级都不获得额外技能/天赋）"
		_preview.add_child(empty)
		return
	# 逐档列出该级新增（累计口径：等级达到即拥有本档与之前所有档）
	for tier: Dictionary in _kit:
		var lv := int(tier.get("level", 0))
		var parts: Array = []
		for sid: Variant in tier.get("skills", []):
			parts.append("技能 %s" % str(_skill_names.get(str(sid), sid)))
		for t: Dictionary in tier.get("talents", []):
			var tid := str(t.get("id", ""))
			var raw: Dictionary = _talent_defs.get(tid, {})
			if raw.is_empty():
				parts.append("天赋 %s（目录缺失！）" % tid)
				continue
			var rank := maxi(1, int(t.get("rank", 1)))
			var eff := _apply_rank(raw, rank)
			var tname := str(eff.get("name", tid)) + (_roman(rank) if rank >= 2 else "")
			parts.append("天赋 %s（%s）" % [tname, _fill_params(str(eff.get("desc", "")), eff)])
		var line := Label.new()
		line.text = "Lv%d 达成 → %s" % [lv, "、".join(parts)] if not parts.is_empty() else "Lv%d 达成 →（空档）" % lv
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preview.add_child(line)


# ---------------------------------------------------------------- 确认

func _on_confirmed() -> void:
	kit_edited.emit(_kit.duplicate(true))
