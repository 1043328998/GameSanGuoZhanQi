@tool
extends VBoxContainer
## 事件编辑区（2026-11-28 关卡事件二期收尾，方案 §5）：
## 关卡 JSON events 段的可视化编辑——事件列表（增删复制）+ 触发器参数 + 动作列表（增删/排序）
## + 按动作类型的参数表单（ref 下拉 = 关卡单位 ActorID / 对话 id 下拉 / fx id 下拉 / 坐标 📍 画布拾格）。
##
## 数据流：所有编辑直接改写 doc["events"] 活数组 → _writeback()（EventData.set_events 空段摘除
## + 面板 _mark_dirty + 校验刷新）。归一化/校验全在 EventData/EventRunner 静态层（运行时同源）。
## 纯代码构建 UI（同 editor_panel 惯例），@tool 热重载守卫 = 判空 + _updating 反馈环切断。

const EventData = preload("res://addons/level_editor/event_data.gd")

const TRIGGER_SPECS := [["level_start", "开局"], ["turn_start", "回合开始"],
	["turn_end", "回合结束"], ["unit_died", "单位阵亡"], ["unit_reached_cell", "抵达格子"]]
const ACTION_SPECS := [["move", "移动"], ["face", "转向"], ["dialog", "对话"],
	["summon", "召唤"], ["fx", "特效"], ["retreat", "撤退"], ["replace", "替换"], ["camera", "镜头"]]
const DIR_SPECS := [["down", "下"], ["up", "上"], ["left", "左"], ["right", "右"]]
const INHERIT_KEYS := [["hp_ratio", "血量比例"], ["mp", "法力"], ["buffs", "增益"],
	["cooldowns", "冷却"], ["action_marks", "行动标记"]]

var _get_doc: Callable = Callable()     # -> Dictionary（关卡 doc，引用共享）
var _mark_dirty: Callable = Callable()
var _set_msg: Callable = Callable()
var _char_ids: Callable = Callable()    # -> Array（角色目录 id 列表，下拉用）
var _class_ids: Callable = Callable()   # -> Array（职业目录 id 列表，下拉用）

var _updating := false
var _ev_i := -1        # 选中事件下标（events 数组）
var _act_i := -1       # 选中动作下标（当前事件 actions）
var _sum_i := -1       # 选中召唤条目下标（当前动作 units）
var _pick: Dictionary = {}  # 待回填拾格：{"pair": [SpinBox, SpinBox]} 或 {"cells": Array(宿主字典键"cells")}

# 控件
var _ev_list: ItemList
var _ev_form: VBoxContainer       # 选中事件的表单容器（id/once/触发器/动作全在里面）
var _act_list: ItemList
var _act_form: VBoxContainer      # 选中动作的参数表单容器
var _trig_box: VBoxContainer      # 触发器参数（按类型重建）
var _err_label: Label


func setup(get_doc: Callable, mark_dirty: Callable, set_msg: Callable,
		char_ids: Callable, class_ids: Callable) -> void:
	_get_doc = get_doc
	_mark_dirty = mark_dirty
	_set_msg = set_msg
	_char_ids = char_ids
	_class_ids = class_ids
	_build()


# ============================================================================
# 面板侧 API
# ============================================================================

func refresh() -> void:
	# 进入事件模式 / 换文档时整刷；空段摘除保持 JSON 干净
	if not _get_doc.is_valid():
		return
	var doc: Dictionary = _get_doc.call()
	if EventData.get_events(doc).is_empty():
		EventData.set_events(doc, [])
	_ev_i = -1
	_act_i = -1
	_sum_i = -1
	_pick.clear()
	_refresh_event_list()
	_rebuild_event_form()
	_refresh_errors()


## 画布 events 模式左键回调（面板转发）。返回 true = 拾格被消费
func apply_cell_pick(c: Vector2i) -> bool:
	if _pick.is_empty():
		return false
	if _pick.has("pair"):
		var pair: Array = _pick["pair"]
		_updating = true
		(pair[0] as SpinBox).value = c.x
		(pair[1] as SpinBox).value = c.y
		_updating = false
		(pair[0] as SpinBox).value_changed.emit(c.x)
	elif _pick.has("cells_owner"):
		var owner: Dictionary = _pick["cells_owner"]
		var key := str(_pick["key"])
		var raw: Variant = owner.get(key, [])
		var cells: Array = raw if typeof(raw) == TYPE_ARRAY else []
		cells.append([c.x, c.y])
		owner[key] = cells
		_writeback()
	_pick.clear()
	if _set_msg.is_valid():
		_set_msg.call("")
	return true


func is_picking() -> bool:
	return not _pick.is_empty()


func cancel_pick() -> void:
	_pick.clear()


# ============================================================================
# 构建
# ============================================================================

func _build() -> void:
	var head := HBoxContainer.new()
	head.add_child(_mk_label("事件 "))
	var add := Button.new()
	add.text = "＋添加"
	add.pressed.connect(_on_add_event)
	head.add_child(add)
	var dup := Button.new()
	dup.text = "复制"
	dup.pressed.connect(_on_dup_event)
	head.add_child(dup)
	var del := Button.new()
	del.text = "删除"
	del.pressed.connect(_on_del_event)
	head.add_child(del)
	add_child(head)

	_ev_list = ItemList.new()
	_ev_list.custom_minimum_size = Vector2(0, 84)
	_ev_list.item_selected.connect(_on_event_selected)
	add_child(_ev_list)

	_err_label = Label.new()
	_err_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.35))
	_err_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_err_label.visible = false
	add_child(_err_label)

	_ev_form = VBoxContainer.new()
	_ev_form.visible = false
	add_child(_ev_form)


func _mk_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _mk_btn(text: String, fn: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(fn)
	return b


func _doc() -> Dictionary:
	return _get_doc.call() if _get_doc.is_valid() else {}


func _evs() -> Array:
	var doc := _doc()
	if typeof(doc.get("events")) != TYPE_ARRAY:
		doc["events"] = []
	return doc["events"]


func _grid_w() -> int:
	return maxi(1, int(_doc().get("grid_width", 24)))


func _grid_h() -> int:
	return maxi(1, int(_doc().get("grid_height", 20)))


# ============================================================================
# 事件列表
# ============================================================================

func _refresh_event_list() -> void:
	_updating = true
	_ev_list.clear()
	var evs := _evs()
	for i in evs.size():
		var ev: Dictionary = evs[i] if typeof(evs[i]) == TYPE_DICTIONARY else {}
		var trig: Dictionary = ev.get("trigger", {}) if typeof(ev.get("trigger")) == TYPE_DICTIONARY else {}
		var tt := str(trig.get("type", "?"))
		var once := "" if bool(ev.get("once", true)) else " ⟳"
		_ev_list.add_item("%d: %s [%s]%s" % [i, str(ev.get("id", "evt_%03d" % (i + 1))), tt, once])
		_ev_list.set_item_metadata(_ev_list.item_count - 1, i)
	var sel_idx := _list_index_by_meta(_ev_list, _ev_i)
	if sel_idx >= 0:
		_ev_list.select(sel_idx)
	else:
		_ev_i = -1
	_updating = false


func _cur_event() -> Dictionary:
	var evs := _evs()
	if _ev_i < 0 or _ev_i >= evs.size() or typeof(evs[_ev_i]) != TYPE_DICTIONARY:
		return {}
	return evs[_ev_i]


func _on_add_event() -> void:
	var used := {}
	for e: Variant in _evs():
		if typeof(e) == TYPE_DICTIONARY:
			used[str(e.get("id", ""))] = true
	var n := _evs().size() + 1
	while used.has("evt_%03d" % n):
		n += 1
	_evs().append({"id": "evt_%03d" % n, "once": true,
		"trigger": {"type": "level_start"}, "actions": [{"type": "dialog", "dialog": ""}]})
	_ev_i = _evs().size() - 1
	_act_i = 0
	_writeback()
	_refresh_event_list()
	_rebuild_event_form()


func _on_dup_event() -> void:
	var src := _cur_event()
	if src.is_empty():
		return
	var copy: Dictionary = src.duplicate(true)
	var base := str(copy.get("id", "evt"))
	var n := 2
	var used := {}
	for e: Variant in _evs():
		if typeof(e) == TYPE_DICTIONARY:
			used[str(e.get("id", ""))] = true
	while used.has("%s_copy%d" % [base, n]):
		n += 1
	copy["id"] = "%s_copy%d" % [base, n]
	_evs().insert(_ev_i + 1, copy)
	_ev_i += 1
	_writeback()
	_refresh_event_list()
	_rebuild_event_form()


func _on_del_event() -> void:
	if _ev_i < 0 or _ev_i >= _evs().size():
		return
	_evs().remove_at(_ev_i)
	_ev_i = mini(_ev_i, _evs().size() - 1)
	_act_i = -1
	_writeback()
	_refresh_event_list()
	_rebuild_event_form()


func _on_event_selected(i: int) -> void:
	if _updating:
		return
	_ev_i = int(_ev_list.get_item_metadata(i))
	_act_i = -1
	_rebuild_event_form()


# ============================================================================
# 事件表单（id / once / 触发器 / 动作列表）
# ============================================================================

func _clear_box(box: Container) -> void:
	for c: Node in box.get_children():
		box.remove_child(c)
		c.queue_free()


func _rebuild_event_form() -> void:
	_clear_box(_ev_form)
	_pick.clear()
	var ev := _cur_event()
	_ev_form.visible = not ev.is_empty()
	if ev.is_empty():
		return
	_updating = true
	# id + once 行
	var row := HBoxContainer.new()
	row.add_child(_mk_label("ID"))
	var id_edit := LineEdit.new()
	id_edit.text = str(ev.get("id", ""))
	id_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	id_edit.text_changed.connect(func(t: String) -> void:
		if _updating:
			return
		ev["id"] = t
		_writeback()
		_refresh_event_list())
	row.add_child(id_edit)
	var once := CheckBox.new()
	once.text = "仅一次"
	once.button_pressed = bool(ev.get("once", true))
	once.toggled.connect(func(on: bool) -> void:
		if _updating:
			return
		ev["once"] = on
		_writeback()
		_refresh_event_list())
	row.add_child(once)
	_ev_form.add_child(row)
	# 触发器类型行
	var trow := HBoxContainer.new()
	trow.add_child(_mk_label("触发"))
	var trig: Dictionary = ev.get("trigger", {})
	var t_opt := OptionButton.new()
	for spec: Array in TRIGGER_SPECS:
		t_opt.add_item(spec[1])
		t_opt.set_item_metadata(t_opt.item_count - 1, spec[0])
	_select_by_metadata(t_opt, str(trig.get("type", "level_start")))
	t_opt.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		_set_trigger_type(ev, str(t_opt.get_item_metadata(i)))
		_writeback()
		_rebuild_event_form()
		_refresh_event_list())
	trow.add_child(t_opt)
	_ev_form.add_child(trow)
	# 触发器参数（按类型重建）
	_trig_box = VBoxContainer.new()
	_ev_form.add_child(_trig_box)
	_rebuild_trigger_params(ev)
	# 动作列表头
	var arow := HBoxContainer.new()
	arow.add_child(_mk_label("动作"))
	var a_opt := OptionButton.new()
	a_opt.add_item("＋添加…")
	for spec: Array in ACTION_SPECS:
		a_opt.add_item(spec[1])
		a_opt.set_item_metadata(a_opt.item_count - 1, spec[0])
	a_opt.item_selected.connect(func(i: int) -> void:
		if _updating or i <= 0:
			return
		_on_add_action(ev, str(a_opt.get_item_metadata(i)))
		_updating = true
		a_opt.select(0)
		_updating = false)
	arow.add_child(a_opt)
	arow.add_child(_mk_btn("删除", func() -> void: _on_del_action(ev)))
	arow.add_child(_mk_btn("↑", func() -> void: _on_move_action(ev, -1)))
	arow.add_child(_mk_btn("↓", func() -> void: _on_move_action(ev, 1)))
	_ev_form.add_child(arow)
	_act_list = ItemList.new()
	_act_list.custom_minimum_size = Vector2(0, 72)
	_act_list.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		_act_i = int(_act_list.get_item_metadata(i))
		_rebuild_action_form())
	_ev_form.add_child(_act_list)
	_refresh_action_list(ev)
	# 动作参数表单
	_act_form = VBoxContainer.new()
	_ev_form.add_child(_act_form)
	_rebuild_action_form()
	_updating = false


func _set_trigger_type(ev: Dictionary, tt: String) -> void:
	match tt:
		"level_start":
			ev["trigger"] = {"type": "level_start"}
		"turn_start", "turn_end":
			ev["trigger"] = {"type": tt, "team": "", "turn": 0}
		"unit_died":
			ev["trigger"] = {"type": "unit_died", "ref": _first_unit_ref()}
		"unit_reached_cell":
			ev["trigger"] = {"type": "unit_reached_cell", "cells": []}


func _first_unit_ref() -> String:
	var refs: Array = EventData.level_unit_refs(_doc())
	return refs[0] if not refs.is_empty() else ""


# ---- 触发器参数 ----

func _rebuild_trigger_params(ev: Dictionary) -> void:
	_clear_box(_trig_box)
	var trig: Dictionary = ev.get("trigger", {})
	match str(trig.get("type", "")):
		"turn_start", "turn_end":
			var row := HBoxContainer.new()
			row.add_child(_mk_label("队伍"))
			row.add_child(_team_filter_opt(trig, _writeback))
			row.add_child(_mk_label("回合"))
			var turn := SpinBox.new()
			turn.min_value = 0
			turn.max_value = 99
			turn.tooltip_text = "0 = 每次"
			turn.value = int(trig.get("turn", 0))
			turn.value_changed.connect(func(v: float) -> void:
				if _updating:
					return
				trig["turn"] = int(v)
				_writeback())
			row.add_child(turn)
			_trig_box.add_child(row)
		"unit_died":
			_trig_box.add_child(_ref_row("单位", trig, "ref"))
		"unit_reached_cell":
			_trig_box.add_child(_cells_row("目标格", trig, "cells"))
			var row := HBoxContainer.new()
			row.add_child(_mk_label("队伍"))
			row.add_child(_team_filter_opt(trig, _writeback))
			_trig_box.add_child(row)
			_trig_box.add_child(_ref_row("指定单位(可空)", trig, "ref"))


## 队伍过滤 OptionButton（"" = 任意）：reached_cell 与 turn_* 共用
func _team_filter_opt(dict: Dictionary, on_change: Callable) -> OptionButton:
	var opt := OptionButton.new()
	for spec: Array in [["", "任意"], ["player", "我方"], ["enemy", "敌方"]]:
		opt.add_item(spec[1])
		opt.set_item_metadata(opt.item_count - 1, spec[0])
	_select_by_metadata(opt, str(dict.get("team", "")))
	opt.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		var v := str(opt.get_item_metadata(i))
		if v == "":
			dict.erase("team")
		else:
			dict["team"] = v
		on_change.call())
	return opt


# ============================================================================
# 动作列表与参数表单
# ============================================================================

func _cur_action() -> Dictionary:
	var ev := _cur_event()
	var acts: Array = ev.get("actions", [])
	if _act_i < 0 or _act_i >= acts.size() or typeof(acts[_act_i]) != TYPE_DICTIONARY:
		return {}
	return acts[_act_i]


func _refresh_action_list(ev: Dictionary) -> void:
	_updating = true
	_act_list.clear()
	var acts: Array = ev.get("actions", [])
	for j in acts.size():
		var a: Dictionary = acts[j] if typeof(acts[j]) == TYPE_DICTIONARY else {}
		_act_list.add_item("%d: %s %s" % [j, str(a.get("type", "?")), _act_brief(a)])
		_act_list.set_item_metadata(_act_list.item_count - 1, j)
	if _act_i >= 0 and _act_i < acts.size():
		var idx := _list_index_by_meta(_act_list, _act_i)
		if idx >= 0:
			_act_list.select(idx)
	else:
		_act_i = -1
	_updating = false


## ItemList 按下标元数据查行号（-1 = 无）——ItemList 无 has_item_with_metadata，自走一遍
func _list_index_by_meta(list: ItemList, meta: Variant) -> int:
	for i in list.item_count:
		if list.get_item_metadata(i) == meta:
			return i
	return -1


func _act_brief(a: Dictionary) -> String:
	match str(a.get("type", "")):
		"move":
			return "%s→%s" % [str(a.get("ref", "")), str(a.get("to", []))]
		"face":
			return str(a.get("ref", "")) + ("→格" if a.has("toward") else ":" + str(a.get("dir", "")))
		"dialog":
			return str(a.get("dialog", "（内联）"))
		"summon":
			return "×%d" % (a.get("units", []) as Array).size()
		"fx":
			return "%s@%s" % [str(a.get("fx", "")), str(a.get("cell", []))]
		"retreat":
			return str(a.get("ref", ""))
		"replace":
			return "%s→新单位" % str(a.get("ref", ""))
		"camera":
			if bool(a.get("restore", false)):
				return "回位"
			return "%s z%s" % [str(a.get("cell", [])), str(a.get("zoom", 0))]
	return ""


func _on_add_action(ev: Dictionary, atype: String) -> void:
	var acts: Array = ev.get("actions", [])
	var a: Dictionary = {"type": atype}
	match atype:
		"move":
			a["ref"] = _first_unit_ref()
			a["to"] = [0, 0]
		"face":
			a["ref"] = _first_unit_ref()
			a["dir"] = "down"
		"dialog":
			a["dialog"] = ""
		"summon":
			a["units"] = [_default_summon_entry()]
			a["fx"] = "death_smoke"
		"fx":
			a["fx"] = "death_smoke"
			a["cell"] = [0, 0]
		"retreat":
			a["ref"] = _first_unit_ref()
			a["fx"] = ""
		"replace":
			a["ref"] = _first_unit_ref()
			a["with"] = _default_with_entry()
		"camera":
			a["cell"] = [0, 0]
			a["duration"] = 0.5
			a["wait"] = true
	acts.append(a)
	_act_i = acts.size() - 1
	_sum_i = 0
	_writeback()
	_refresh_action_list(ev)
	_rebuild_action_form()


func _default_summon_entry() -> Dictionary:
	var ids: Array = _char_ids.call() if _char_ids.is_valid() else []
	var entry := {"team": "enemy", "x": 0, "y": 0, "ref": ""}
	if not ids.is_empty():
		entry["character"] = ids[0]
	else:
		entry["class"] = ""
	return entry


func _default_with_entry() -> Dictionary:
	var ids: Array = _char_ids.call() if _char_ids.is_valid() else []
	if not ids.is_empty():
		return {"character": ids[0]}
	return {"class": ""}


func _on_del_action(ev: Dictionary) -> void:
	if _act_i < 0 or _act_i >= (ev.get("actions", []) as Array).size():
		return
	(ev["actions"] as Array).remove_at(_act_i)
	_act_i = mini(_act_i, (ev["actions"] as Array).size() - 1)
	_writeback()
	_refresh_action_list(ev)
	_rebuild_action_form()


func _on_move_action(ev: Dictionary, delta: int) -> void:
	var acts: Array = ev.get("actions", [])
	var to := _act_i + delta
	if _act_i < 0 or to < 0 or to >= acts.size():
		return
	var tmp: Variant = acts[_act_i]
	acts[_act_i] = acts[to]
	acts[to] = tmp
	_act_i = to
	_writeback()
	_refresh_action_list(ev)
	_rebuild_action_form()


func _rebuild_action_form() -> void:
	_clear_box(_act_form)
	_pick.clear()
	var a := _cur_action()
	if a.is_empty():
		return
	_updating = true
	match str(a.get("type", "")):
		"move":
			_act_form.add_child(_ref_row("单位", a, "ref"))
			_act_form.add_child(_cell_row("到格", a, "to"))
			_act_form.add_child(_num_row("间隔秒", a, "delay", 0.0, 10.0, 0.05))
		"face":
			_act_form.add_child(_ref_row("单位", a, "ref"))
			_act_form.add_child(_face_dir_row(a))
			if a.has("toward"):
				_act_form.add_child(_cell_row("朝向格", a, "toward"))
		"dialog":
			_act_form.add_child(_dialog_row(a))
			_act_form.add_child(_num_row("自动秒(0关)", a, "auto", 0.0, 60.0, 0.1))
			_act_form.add_child(_bool_row("打字机", a, "typewriter"))
		"summon":
			_act_form.add_child(_summon_box(a))
		"fx":
			_act_form.add_child(_fx_row("特效", a, "fx", true))
			_act_form.add_child(_cell_row("格子", a, "cell"))
			_act_form.add_child(_num_row("缩放", a, "scale", 0.1, 5.0, 0.1))
			_act_form.add_child(_bool_row("等待播完", a, "wait"))
		"retreat":
			_act_form.add_child(_ref_row("单位", a, "ref"))
			_act_form.add_child(_fx_row("特效(空无)", a, "fx", true))
		"replace":
			_act_form.add_child(_ref_row("原单位", a, "ref"))
			_act_form.add_child(_with_row(a))
			_act_form.add_child(_inherit_row(a))
		"camera":
			var cell_row := _cell_row("目标格", a, "cell")
			var zoom_row := _num_row("缩放(0=不变)", a, "zoom", 0.0, 2.5, 0.05)
			var restoring := bool(a.get("restore", false))
			cell_row.visible = not restoring
			zoom_row.visible = not restoring
			_act_form.add_child(cell_row)
			_act_form.add_child(zoom_row)
			_act_form.add_child(_num_row("补间秒", a, "duration", 0.0, 10.0, 0.05))
			_act_form.add_child(_bool_row("等待播完", a, "wait"))
			var restore := _bool_row("回位(还原本事件首次镜头前机位)", a, "restore")
			restore.toggled.connect(func(on: bool) -> void:
				cell_row.visible = not on
				zoom_row.visible = not on)
			_act_form.add_child(restore)
	_updating = false


# ---- 动作参数行件 ----

func _ref_row(label: String, dict: Dictionary, key: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(_mk_label(label))
	var edit := LineEdit.new()
	edit.text = str(dict.get(key, ""))
	edit.placeholder_text = "ActorID"
	edit.size_flags_horizontal = SIZE_EXPAND_FILL
	edit.text_changed.connect(func(t: String) -> void:
		if _updating:
			return
		if t == "":
			dict.erase(key)
		else:
			dict[key] = t
		_writeback()
		_refresh_action_list(_cur_event())
		_refresh_event_list())
	row.add_child(edit)
	var known: Array = EventData.level_unit_refs(_doc())
	var cur := str(dict.get(key, ""))
	if cur != "" and not known.has(cur):
		known.append(cur + "（未定义）")
	if not known.is_empty():
		var opt := OptionButton.new()
		opt.add_item("▼")
		for r: String in known:
			opt.add_item(r)
		opt.item_selected.connect(func(i: int) -> void:
			if _updating or i <= 0:
				return
			_updating = true
			edit.text = str(opt.get_item_text(i)).replace("（未定义）", "")
			_updating = false
			edit.text_changed.emit(edit.text)
			opt.select(0))
		row.add_child(opt)
	return row


func _cell_row(label: String, dict: Dictionary, key: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(_mk_label(label))
	var raw: Variant = dict.get(key, [0, 0])
	var cell: Array = raw if typeof(raw) == TYPE_ARRAY and (raw as Array).size() >= 2 else [0, 0]
	var sx := SpinBox.new()
	sx.min_value = 0
	sx.max_value = _grid_w() - 1
	sx.value = int(cell[0])
	var sy := SpinBox.new()
	sy.min_value = 0
	sy.max_value = _grid_h() - 1
	sy.value = int(cell[1])
	var apply := func(_v: float) -> void:
		if _updating:
			return
		dict[key] = [int(sx.value), int(sy.value)]
		_writeback()
		_refresh_action_list(_cur_event())
	sx.value_changed.connect(apply)
	sy.value_changed.connect(apply)
	row.add_child(sx)
	row.add_child(sy)
	row.add_child(_pick_btn_pair([sx, sy]))
	return row


func _pick_btn_pair(pair: Array) -> Button:
	var b := Button.new()
	b.text = "📍"
	b.tooltip_text = "在画布上点击格子回填"
	b.toggle_mode = true
	b.toggled.connect(func(on: bool) -> void:
		if _updating:
			return
		if on:
			_pick = {"pair": pair}
			if _set_msg.is_valid():
				_set_msg.call("📍 拾格中：在画布上点击目标格（再点📍取消）")
		else:
			_pick.clear()
			if _set_msg.is_valid():
				_set_msg.call(""))
	return b


func _pick_btn_cells(owner: Dictionary, key: String) -> Button:
	var b := Button.new()
	b.text = "📍"
	b.tooltip_text = "在画布上点击追加格子"
	b.toggle_mode = true
	b.toggled.connect(func(on: bool) -> void:
		if _updating:
			return
		if on:
			_pick = {"cells_owner": owner, "key": key}
			if _set_msg.is_valid():
				_set_msg.call("📍 拾格中：点击画布追加格子（再点📍取消）")
		else:
			_pick.clear()
			if _set_msg.is_valid():
				_set_msg.call(""))
	return b


func _cells_row(label: String, dict: Dictionary, key: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	var row := HBoxContainer.new()
	row.add_child(_mk_label(label))
	row.add_child(_pick_btn_cells(dict, key))
	row.add_child(_mk_btn("＋", func() -> void:
		var raw: Variant = dict.get(key, [])
		var cells: Array = raw if typeof(raw) == TYPE_ARRAY else []
		cells.append([0, 0])
		dict[key] = cells
		_writeback()
		_rebuild_event_form()))
	var del := _mk_btn("移除选中", func() -> void:
		var lst: ItemList = box.get_meta("list")
		var sel: PackedInt32Array = lst.get_selected_items()
		if sel.is_empty():
			return
		var raw2: Variant = dict.get(key, [])
		var cells2: Array = raw2 if typeof(raw2) == TYPE_ARRAY else []
		cells2.remove_at(sel[0])
		dict[key] = cells2
		_writeback()
		_rebuild_event_form())
	row.add_child(del)
	box.add_child(row)
	var lst := ItemList.new()
	lst.custom_minimum_size = Vector2(0, 56)
	var raw3: Variant = dict.get(key, [])
	var cells3: Array = raw3 if typeof(raw3) == TYPE_ARRAY else []
	for c: Variant in cells3:
		if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2:
			lst.add_item("(%d, %d)" % [int(c[0]), int(c[1])])
	box.add_child(lst)
	box.set_meta("list", lst)
	return box


func _num_row(label: String, dict: Dictionary, key: String, lo: float, hi: float, step: float) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(_mk_label(label))
	var sp := SpinBox.new()
	sp.min_value = lo
	sp.max_value = hi
	sp.step = step
	sp.value = float(dict.get(key, 0.0))
	sp.value_changed.connect(func(v: float) -> void:
		if _updating:
			return
		if is_zero_approx(v):
			dict.erase(key)
		else:
			dict[key] = v
		_writeback())
	row.add_child(sp)
	return row


func _bool_row(label: String, dict: Dictionary, key: String) -> CheckBox:
	var cb := CheckBox.new()
	cb.text = label
	cb.button_pressed = bool(dict.get(key, false))
	cb.toggled.connect(func(on: bool) -> void:
		if _updating:
			return
		if on:
			dict[key] = true
		else:
			dict.erase(key)
		_writeback())
	return cb


func _face_dir_row(a: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(_mk_label("方向"))
	var opt := OptionButton.new()
	for spec: Array in DIR_SPECS:
		opt.add_item(spec[1])
		opt.set_item_metadata(opt.item_count - 1, spec[0])
	opt.add_item("朝向格子…")
	opt.set_item_metadata(opt.item_count - 1, "@toward")
	var cur := "@toward" if a.has("toward") else str(a.get("dir", "down"))
	_select_by_metadata(opt, cur)
	opt.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		var v := str(opt.get_item_metadata(i))
		if v == "@toward":
			a.erase("dir")
			a["toward"] = [0, 0]
		else:
			a.erase("toward")
			a["dir"] = v
		_writeback()
		_rebuild_action_form())
	row.add_child(opt)
	return row


func _dialog_row(a: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(_mk_label("对话"))
	var opt := OptionButton.new()
	opt.add_item("（选择对话表 id）")
	var ids: Array = EventData.load_dialog_ids()
	for d: String in ids:
		opt.add_item(d)
	var cur := str(a.get("dialog", ""))
	if cur != "" and not ids.has(cur):
		opt.add_item(cur + "（缺失）")
		opt.set_item_metadata(opt.item_count - 1, cur)
	_select_by_text(opt, cur if ids.has(cur) else cur + "（缺失）")
	opt.item_selected.connect(func(i: int) -> void:
		if _updating or i <= 0:
			return
		var v := str(opt.get_item_text(i)).replace("（缺失）", "")
		a["dialog"] = v
		if a.has("lines"):
			a.erase("lines")  # 对话表 id 优先，内联草稿由手编
		_writeback()
		_refresh_action_list(_cur_event()))
	row.add_child(opt)
	return row


func _fx_row(label: String, dict: Dictionary, key: String, with_none: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(_mk_label(label))
	var opt := OptionButton.new()
	if with_none:
		opt.add_item("（无）")
	var ids: Array = EventData.load_fx_ids()
	for f: String in ids:
		opt.add_item(f)
	var cur := str(dict.get(key, ""))
	if cur != "" and not ids.has(cur):
		opt.add_item(cur + "（缺失）")
	if with_none and cur == "":
		opt.select(0)
	else:
		_select_by_text(opt, cur if ids.has(cur) else cur + "（缺失）")
	opt.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		var txt := str(opt.get_item_text(i))
		var v := "" if (with_none and txt == "（无）") else txt.replace("（缺失）", "")
		if v == "":
			dict.erase(key)
		else:
			dict[key] = v
		_writeback())
	row.add_child(opt)
	return row


# ---- 召唤子编辑 ----

func _summon_box(a: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	var row := HBoxContainer.new()
	row.add_child(_mk_label("召唤单位"))
	row.add_child(_mk_btn("＋添加", func() -> void:
		var units: Array = a.get("units", [])
		units.append(_default_summon_entry())
		a["units"] = units
		_sum_i = units.size() - 1
		_writeback()
		_rebuild_action_form()
		_refresh_action_list(_cur_event())))
	row.add_child(_mk_btn("删除", func() -> void:
		var units: Array = a.get("units", [])
		if _sum_i < 0 or _sum_i >= units.size():
			return
		units.remove_at(_sum_i)
		_sum_i = mini(_sum_i, units.size() - 1)
		_writeback()
		_rebuild_action_form()
		_refresh_action_list(_cur_event())))
	box.add_child(row)
	var lst := ItemList.new()
	lst.custom_minimum_size = Vector2(0, 56)
	var units2: Array = a.get("units", [])
	for e: Variant in units2:
		var ed: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {}
		var src := str(ed.get("character", ed.get("class", "?")))
		lst.add_item("%s @(%s,%s)" % [src, str(ed.get("x", 0)), str(ed.get("y", 0))])
		lst.set_item_metadata(lst.item_count - 1, units2.find(e))
	box.add_child(lst)
	lst.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		_sum_i = int(lst.get_item_metadata(i))
		_rebuild_summon_entry(box, a))
	box.set_meta("list", lst)
	var entry_box := VBoxContainer.new()
	box.add_child(entry_box)
	_rebuild_summon_entry(box, a)
	box.add_child(_fx_row("出生特效(空无)", a, "fx", true))
	return box


func _cur_summon_entry(a: Dictionary) -> Dictionary:
	var units: Array = a.get("units", [])
	if _sum_i < 0 or _sum_i >= units.size() or typeof(units[_sum_i]) != TYPE_DICTIONARY:
		return {}
	return units[_sum_i]


func _rebuild_summon_entry(box: VBoxContainer, a: Dictionary) -> void:
	var entry_box: VBoxContainer = box.get_node("EntryBox") if box.has_node("EntryBox") else null
	if entry_box != null:
		box.remove_child(entry_box)
		entry_box.queue_free()
	entry_box = VBoxContainer.new()
	entry_box.name = "EntryBox"
	box.add_child(entry_box)
	# 定位：单位列表之后、出生特效行之前（列表节点经 meta 取，热重载后可重建）
	var lst_node: ItemList = box.get_meta("list")
	box.move_child(entry_box, lst_node.get_index() + 1)
	var e := _cur_summon_entry(a)
	if e.is_empty():
		return
	_updating = true
	# 来源行：character / class 二选一
	var srow := HBoxContainer.new()
	srow.add_child(_mk_label("来源"))
	var s_opt := OptionButton.new()
	s_opt.add_item("角色")
	s_opt.set_item_metadata(0, "character")
	s_opt.add_item("职业")
	s_opt.set_item_metadata(1, "class")
	var use_char := e.has("character")
	s_opt.select(0 if use_char else 1)
	var id_edit := LineEdit.new()
	id_edit.text = str(e.get("character" if use_char else "class", ""))
	id_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	var id_opt := OptionButton.new()
	id_opt.add_item("▼")
	var catalog: Array = (_char_ids.call() if use_char else _class_ids.call()) \
		if (_char_ids.is_valid() and _class_ids.is_valid()) else []
	for cid: String in catalog:
		id_opt.add_item(cid)
	srow.add_child(s_opt)
	srow.add_child(id_edit)
	srow.add_child(id_opt)
	entry_box.add_child(srow)
	var apply_source := func() -> void:
		if _updating:
			return
		var src := "character" if s_opt.selected == 0 else "class"
		var other := "class" if src == "character" else "character"
		e.erase(other)
		e[src] = id_edit.text
		_writeback()
		_refresh_action_list(_cur_event())
	s_opt.item_selected.connect(func(_i: int) -> void:
		if _updating:
			return
		_rebuild_summon_entry(box, a))
	id_edit.text_changed.connect(func(_t: String) -> void: apply_source.call())
	id_opt.item_selected.connect(func(i: int) -> void:
		if _updating or i <= 0:
			return
		_updating = true
		id_edit.text = id_opt.get_item_text(i)
		_updating = false
		apply_source.call()
		id_opt.select(0))
	# 队伍 + 落点 + ref
	var trow := HBoxContainer.new()
	trow.add_child(_mk_label("队伍"))
	var team := OptionButton.new()
	for spec: Array in [["player", "我方"], ["enemy", "敌方"]]:
		team.add_item(spec[1])
		team.set_item_metadata(team.item_count - 1, spec[0])
	_select_by_metadata(team, str(e.get("team", "enemy")))
	team.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		e["team"] = str(team.get_item_metadata(i))
		_writeback())
	trow.add_child(team)
	entry_box.add_child(trow)
	var crow := HBoxContainer.new()
	crow.add_child(_mk_label("落点"))
	var sx := SpinBox.new()
	sx.min_value = 0
	sx.max_value = _grid_w() - 1
	sx.value = int(e.get("x", 0))
	var sy := SpinBox.new()
	sy.min_value = 0
	sy.max_value = _grid_h() - 1
	sy.value = int(e.get("y", 0))
	var apply_xy := func(_v: float) -> void:
		if _updating:
			return
		e["x"] = int(sx.value)
		e["y"] = int(sy.value)
		_writeback()
		_refresh_action_list(_cur_event())
	sx.value_changed.connect(apply_xy)
	sy.value_changed.connect(apply_xy)
	crow.add_child(sx)
	crow.add_child(sy)
	crow.add_child(_pick_btn_pair([sx, sy]))
	entry_box.add_child(crow)
	entry_box.add_child(_plain_text_row("命名ref", e, "ref"))
	_updating = false


func _with_row(a: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	var w: Dictionary = a.get("with", {})
	var row := HBoxContainer.new()
	row.add_child(_mk_label("新单位"))
	var s_opt := OptionButton.new()
	s_opt.add_item("角色")
	s_opt.set_item_metadata(0, "character")
	s_opt.add_item("职业")
	s_opt.set_item_metadata(1, "class")
	var use_char := w.has("character")
	s_opt.select(0 if use_char else 1)
	var id_edit := LineEdit.new()
	id_edit.text = str(w.get("character" if use_char else "class", ""))
	id_edit.size_flags_horizontal = SIZE_EXPAND_FILL
	var id_opt := OptionButton.new()
	id_opt.add_item("▼")
	var catalog: Array = (_char_ids.call() if use_char else _class_ids.call()) \
		if (_char_ids.is_valid() and _class_ids.is_valid()) else []
	for cid: String in catalog:
		id_opt.add_item(cid)
	row.add_child(s_opt)
	row.add_child(id_edit)
	row.add_child(id_opt)
	box.add_child(row)
	var apply := func() -> void:
		if _updating:
			return
		var src := "character" if s_opt.selected == 0 else "class"
		var other := "class" if src == "character" else "character"
		w.erase(other)
		w[src] = id_edit.text
		a["with"] = w
		_writeback()
	s_opt.item_selected.connect(func(_i: int) -> void:
		if _updating:
			return
		_rebuild_action_form())
	id_edit.text_changed.connect(func(_t: String) -> void: apply.call())
	id_opt.item_selected.connect(func(i: int) -> void:
		if _updating or i <= 0:
			return
		_updating = true
		id_edit.text = id_opt.get_item_text(i)
		_updating = false
		apply.call()
		id_opt.select(0))
	return box


func _inherit_row(a: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_child(_mk_label("继承状态（全选 = 缺省全继承）"))
	var raw: Variant = a.get("inherit", INHERIT_KEYS.map(func(k: Array) -> String: return k[0]))
	var chosen: Array = raw if typeof(raw) == TYPE_ARRAY else []
	var grid := GridContainer.new()
	grid.columns = 2
	for spec: Array in INHERIT_KEYS:
		var cb := CheckBox.new()
		cb.text = spec[1]
		cb.set_meta("key", spec[0])
		cb.button_pressed = chosen.has(spec[0])
		cb.toggled.connect(func(_on: bool) -> void:
			if _updating:
				return
			var picked: Array = []
			for c: Node in grid.get_children():
				if c is CheckBox and (c as CheckBox).button_pressed:
					picked.append(str(c.get_meta("key")))
			var all := picked.size() == INHERIT_KEYS.size()
			if all:
				a.erase("inherit")
			else:
				a["inherit"] = picked
			_writeback())
		grid.add_child(cb)
	box.add_child(grid)
	return box


func _plain_text_row(label: String, dict: Dictionary, key: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(_mk_label(label))
	var edit := LineEdit.new()
	edit.text = str(dict.get(key, ""))
	edit.size_flags_horizontal = SIZE_EXPAND_FILL
	edit.text_changed.connect(func(t: String) -> void:
		if _updating:
			return
		if t == "":
			dict.erase(key)
		else:
			dict[key] = t
		_writeback())
	row.add_child(edit)
	return row


# ============================================================================
# 公共小件
# ============================================================================

func _select_by_metadata(opt: OptionButton, meta: String) -> void:
	for i in opt.item_count:
		if str(opt.get_item_metadata(i)) == meta:
			opt.select(i)
			return
	opt.select(0)


func _select_by_text(opt: OptionButton, text: String) -> void:
	for i in opt.item_count:
		if opt.get_item_text(i) == text:
			opt.select(i)
			return
	opt.select(0)


func _writeback() -> void:
	var doc := _doc()
	EventData.set_events(doc, EventData.get_events(doc))
	if _mark_dirty.is_valid():
		_mark_dirty.call()
	_refresh_errors()


func _refresh_errors() -> void:
	var errs: Array[String] = EventData.validate(_doc())
	if errs.is_empty():
		_err_label.visible = false
		_err_label.text = ""
	else:
		_err_label.visible = true
		var shown := errs.slice(0, 4)
		_err_label.text = "⚠ %d 处配置问题：%s%s" % [errs.size(), "；".join(shown),
			"…" if errs.size() > 4 else ""]
