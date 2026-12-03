@tool
extends VBoxContainer
## 事件编辑区（2026-11-28 关卡事件二期收尾，方案 §5）：
## 关卡 JSON events 段的可视化编辑——事件列表（增删复制/拖动排序）+ 触发器参数 + 动作列表（增删/排序/拖动）
## + 召唤单位 / move 多单位 / face 多单位条目列表（增删/拖动）+ 按动作类型的参数表单
## （ref 下拉 = 关卡单位 ActorID / 对话 id 下拉 / fx id 下拉 / 坐标 📍 画布拾格）。
##
## 数据流：所有编辑直接改写 doc["events"] 活数组 → _writeback()（EventData.set_events 空段摘除
## + 面板 _mark_dirty + 校验刷新）。归一化/校验全在 EventData/EventRunner 静态层（运行时同源）。
## 纯代码构建 UI（同 editor_panel 惯例），@tool 热重载守卫 = 判空 + _updating 反馈环切断。

const EventData = preload("res://addons/level_editor/event_data.gd")

const TRIGGER_SPECS := [["level_start", "开局"], ["turn_start", "回合开始"],
	["turn_end", "回合结束"], ["unit_died", "单位阵亡"], ["unit_reached_cell", "抵达格子"],
	["unit_damaged", "受到伤害"], ["unit_hp_below", "气血低于%"]]
const ACTION_SPECS := [["move", "移动"], ["face", "转向"], ["dialog", "对话"],
	["summon", "召唤"], ["fx", "特效"], ["retreat", "撤退"], ["replace", "替换"], ["camera", "镜头"],
	["supply_point", "支援点"], ["end_action", "结束行动"], ["reactivate", "重新激活"], ["set_ai", "更改AI"]]
const DIR_SPECS := [["down", "下"], ["up", "上"], ["left", "左"], ["right", "右"]]
const AI_SPECS := [["default", "自由（评分追击）"], ["turret", "炮台（原地攻击）"],
	["hold", "坚守（到点后驻防）"], ["advance", "推进（到点前只移动）"],
	["guard", "区间守卫"], ["alert", "警戒（受击/被接近惊醒）"]]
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
var _mv_i := -1        # 选中移动条目下标（move 动作 units 多单位并行）
var _fc_i := -1        # 选中转向条目下标（face 动作 units 多单位并行）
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
	_mv_i = -1
	_fc_i = -1
	_pick.clear()
	_refresh_event_list()
	_rebuild_event_form()
	_refresh_errors()


## 对话表落盘/重载后由宿主调用：重建当前动作参数表单——对话/特效下拉从盘重读，
## 事件/动作选中态保留（拾格态随表单重建清空，同既有重建口径；
## 2026-11-29 实报修复：原下拉只在表单重建时填一次，对话表新增对话后事件界面
## 下拉迟迟不刷新，可选对话缺新 id）
func refresh_dialog_catalogs() -> void:
	if _act_form == null:  # @tool 热重载守卫：成员重置 null 而旧信号仍可触发
		return
	_rebuild_action_form()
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
	_ev_list.tooltip_text = "单击选中；拖动行可调整事件顺序"
	_ev_list.item_selected.connect(_on_event_selected)
	_enable_drag_reorder(_ev_list, "ev")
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
		var cnt := int(trig.get("count", 0)) \
			if (tt == "unit_died" or tt == "unit_reached_cell" or tt == "unit_damaged") else 0
		var pct := int(trig.get("percent", 0)) if tt == "unit_hp_below" else 0
		var cnt_s := " ×%d" % cnt if cnt >= 2 else ""
		var pct_s := " <%d%%" % pct if pct > 0 else ""
		var grp := str(ev.get("group", ""))
		var grp_s := " ⚔%s" % grp if grp != "" else ""
		_ev_list.add_item("%d: %s [%s%s%s]%s%s" % [i, str(ev.get("id", "evt_%03d" % (i + 1))), tt, cnt_s, pct_s, once, grp_s])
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
# 拖动排序（2026-11-29）：事件 / 动作 / 召唤单位 / move 多单位 列表共用一套 drag_forwarding
# ============================================================================

## 启用 ItemList 行拖动排序。kind: "ev" = events 数组；"act" = 当前事件 actions 数组；
## "sum"/"mv" = 当前动作 units 条目数组（召唤 / 多单位并行移动）
func _enable_drag_reorder(list: ItemList, kind: String) -> void:
	list.set_drag_forwarding(
		func(pos: Vector2) -> Variant: return _drag_payload(list, kind, pos),
		func(_pos: Vector2, data: Variant) -> bool:
			return typeof(data) == TYPE_DICTIONARY and str(data.get("kind", "")) == kind,
		func(pos: Vector2, data: Variant) -> void: _drag_drop(list, kind, pos, data))


func _drag_payload(list: ItemList, kind: String, pos: Vector2) -> Variant:
	if _updating:
		return null
	var row := list.get_item_at_position(pos)
	if row < 0:
		return null
	var data := {"kind": kind, "from": int(list.get_item_metadata(row))}
	var preview := Label.new()
	preview.text = "⇕ " + list.get_item_text(row)
	list.set_drag_preview(preview)
	return data


func _drag_drop(list: ItemList, kind: String, pos: Vector2, data: Variant) -> void:
	if typeof(data) != TYPE_DICTIONARY or str(data.get("kind", "")) != kind:
		return
	var from := int(data.get("from", -1))
	var row := list.get_item_at_position(pos)
	if row < 0:
		_apply_reorder(kind, from, -1)  # 拖到空白处 = 末尾
	else:
		_apply_reorder(kind, from, int(list.get_item_metadata(row)))


## 排序落子（纯数据操作，供拖放与测试直调）：把 from 行挪到 to 行原位（-1/越界 = 末尾）。
## 先摘后插：向下拖落到悬停项之下，向上拖落到悬停项之上；同位 / 越界来源为无操作。
func _apply_reorder(kind: String, from: int, to: int) -> void:
	var arr: Array = []
	var sel_key := ""
	match kind:
		"ev":
			arr = _evs()
			sel_key = "_ev_i"
		"act":
			arr = (_cur_event().get("actions", []) as Array)
			sel_key = "_act_i"
		"sum", "mv", "fc":
			arr = (_cur_action().get("units", []) as Array)
			sel_key = "_sum_i" if kind == "sum" else ("_fc_i" if kind == "fc" else "_mv_i")
		_:
			return
	if from < 0 or from >= arr.size():
		return
	if to < 0 or to >= arr.size():
		to = arr.size() - 1
	if to == from:
		return
	var item: Variant = arr[from]
	arr.remove_at(from)
	arr.insert(to, item)
	set(sel_key, to)
	_writeback()
	match kind:
		"ev":
			_refresh_event_list()
		"act":
			_refresh_action_list(_cur_event())
		"sum", "mv", "fc":
			# 条目顺序变了：重建动作参数表单（含条目列表与选中条目编辑器，同增删口径）
			_rebuild_action_form()
			_refresh_action_list(_cur_event())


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
	# 互斥组（2026-11-29）：同组事件互斥——第一个触发的胜出，其余永久不再触发（双向分支）
	_ev_form.add_child(_plain_text_row("互斥组", ev, "group", _refresh_event_list))
	var g_hint := _mk_label("同组事件：声明顺序中第一个触发者胜出，其余永久不再触发（≥2 个事件同组才有意义）")
	g_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	_ev_form.add_child(g_hint)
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
	_act_list.tooltip_text = "单击选中；拖动行可调整动作顺序"
	_enable_drag_reorder(_act_list, "act")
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
			var dfirst := _first_unit_ref()
			ev["trigger"] = {"type": "unit_died",
				"refs": ([dfirst] if dfirst != "" else []), "team": "", "count": 0}
		"unit_reached_cell":
			ev["trigger"] = {"type": "unit_reached_cell", "cells": [], "team": "", "refs": [], "count": 0}
		"unit_damaged":
			var gfirst := _first_unit_ref()
			ev["trigger"] = {"type": "unit_damaged",
				"refs": ([gfirst] if gfirst != "" else []), "team": "", "count": 0}
		"unit_hp_below":
			var hfirst := _first_unit_ref()
			ev["trigger"] = {"type": "unit_hp_below",
				"refs": ([hfirst] if hfirst != "" else []), "team": "", "percent": 50}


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
			_trig_box.add_child(_refs_row("单位(可多个,任一)", trig))
			var drow := HBoxContainer.new()
			drow.add_child(_mk_label("队伍"))
			drow.add_child(_team_filter_opt(trig, _writeback))
			_trig_box.add_child(drow)
			_trig_box.add_child(_num_row("数量(0=每次)", trig, "count", 0, 99, 1))
		"unit_reached_cell":
			_trig_box.add_child(_cells_row("目标格", trig, "cells"))
			var row := HBoxContainer.new()
			row.add_child(_mk_label("队伍"))
			row.add_child(_team_filter_opt(trig, _writeback))
			_trig_box.add_child(row)
			_trig_box.add_child(_refs_row("指定单位(可空,多个=任一)", trig))
			_trig_box.add_child(_num_row("数量(0=每次)", trig, "count", 0, 99, 1))
		"unit_damaged":
			_trig_box.add_child(_refs_row("单位(可多个,任一)", trig))
			var dgrow := HBoxContainer.new()
			dgrow.add_child(_mk_label("队伍"))
			dgrow.add_child(_team_filter_opt(trig, _writeback))
			_trig_box.add_child(dgrow)
			_trig_box.add_child(_num_row("次数(0=每次)", trig, "count", 0, 99, 1))
			var dgh := _mk_label("实际掉血才算（护盾全额吸收/免死拦截不触发）；次数 = 累计受击 N 次")
			dgh.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
			_trig_box.add_child(dgh)
		"unit_hp_below":
			_trig_box.add_child(_refs_row("单位(可多个,任一)", trig))
			var hprow := HBoxContainer.new()
			hprow.add_child(_mk_label("队伍"))
			hprow.add_child(_team_filter_opt(trig, _writeback))
			_trig_box.add_child(hprow)
			_trig_box.add_child(_num_row("气血%(1-100)", trig, "percent", 1, 100, 1))
			var hph := _mk_label("跌破瞬间触发一次：掉血前 ≥ 阈值且掉血后 < 阈值；持续低于期间重复受击不重复触发")
			hph.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
			_trig_box.add_child(hph)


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
			if a.has("units"):
				var mrefs: Array = []
				for e: Variant in (a.get("units") as Array):
					var ed: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {}
					mrefs.append(str(ed.get("ref", "?")))
				return "多单位[%s]" % ",".join(mrefs)
			return "%s→%s" % [str(a.get("ref", "")), str(a.get("to", []))]
		"face":
			if a.has("units"):
				var frefs: Array = []
				for e: Variant in (a.get("units") as Array):
					var ed: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {}
					frefs.append(str(ed.get("ref", "?")))
				return "多单位[%s]" % ",".join(frefs)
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
		"supply_point":
			return str(a.get("cell", []))
		"end_action", "reactivate":
			var refs: Array = a.get("refs", [])
			var parts: Array = []
			if refs.is_empty() and str(a.get("ref", "")) != "":
				parts.append(str(a.get("ref", "")))
			for r: Variant in refs:
				parts.append(str(r))
			var t := str(a.get("team", ""))
			return ("%s·" % ("我方" if t == "player" else "敌方" if t == "enemy" else "双方")) \
				+ (",".join(parts) if not parts.is_empty() else "全体")
		"set_ai":
			var acfg: Variant = a.get("ai", {})
			var ad5: Dictionary = acfg if typeof(acfg) == TYPE_DICTIONARY else {}
			var aname := ""
			for spec: Array in AI_SPECS:
				if spec[0] == str(ad5.get("type", "default")):
					aname = spec[1]
					break
			var arefs: Array = a.get("refs", [])
			var aparts: Array = []
			for r: Variant in arefs:
				aparts.append(str(r))
			if aparts.is_empty() and str(a.get("ref", "")) != "":
				aparts.append(str(a.get("ref", "")))
			var at := str(a.get("team", ""))
			var asel := ("%s·" % ("我方" if at == "player" else "敌方" if at == "enemy" else "双方")) \
				+ (",".join(aparts) if not aparts.is_empty() else "全体")
			var aturns := int(ad5.get("turns", 0))
			return "%s %s%s" % [asel, aname if aname != "" else str(ad5.get("type", "default")),
				" %d回合" % aturns if aturns > 0 else ""]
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
		"supply_point":
			a["cell"] = [0, 0]
		"end_action":
			a["team"] = "enemy"  # 常用口径：剧本冻结敌方行动（可改我方/加 refs 名单）
		"reactivate":
			a["team"] = "player"  # 常用口径：我方再动（可改敌方/加 refs 名单）
		"set_ai":
			a["team"] = "enemy"  # 常用口径：剧本驱动敌方行为切换（可改我方/加 refs 名单）
			a["ai"] = {"type": "alert"}  # 常用口径：设伏——敌人警戒，被接近/受击才参战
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
			if a.has("units"):
				_act_form.add_child(_move_units_box(a))
			else:
				_act_form.add_child(_ref_row("单位", a, "ref"))
				_act_form.add_child(_cell_row("到格", a, "to"))
				_act_form.add_child(_mk_btn("＋多单位并行", func() -> void:
					if _updating:
						return
					a["units"] = [{"ref": str(a.get("ref", "")), "to": a.get("to", [0, 0])}]
					a.erase("ref")
					a.erase("to")
					_mv_i = 0
					_writeback()
					_rebuild_action_form()
					_refresh_action_list(_cur_event())))
			_act_form.add_child(_num_row("间隔秒", a, "delay", 0.0, 10.0, 0.05))
		"face":
			if a.has("units"):
				_act_form.add_child(_face_units_box(a))
			else:
				_act_form.add_child(_ref_row("单位", a, "ref"))
				_act_form.add_child(_face_dir_row(a))
				if a.has("toward"):
					_act_form.add_child(_cell_row("朝向格", a, "toward"))
				_act_form.add_child(_mk_btn("＋多单位并行", func() -> void: _on_face_to_multi(a)))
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
		"supply_point":
			_act_form.add_child(_cell_row("支援格", a, "cell"))
			var sp_hint := _mk_label("运行时向辎重系统追加落脚点（需本关带 supply 段）")
			sp_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
			_act_form.add_child(sp_hint)
		"end_action", "reactivate":
			var trow2 := HBoxContainer.new()
			trow2.add_child(_mk_label("队伍"))
			trow2.add_child(_team_filter_opt(a, _writeback))
			_act_form.add_child(trow2)
			_act_form.add_child(_refs_row("指定单位(可空=按队伍全体)", a))
			var act_hint := _mk_label("结束行动=置灰本回合；重新激活=恢复可行动（纯状态翻转，不结算 DoT/buff）")
			act_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
			_act_form.add_child(act_hint)
		"set_ai":
			var trow3 := HBoxContainer.new()
			trow3.add_child(_mk_label("队伍"))
			trow3.add_child(_team_filter_opt(a, _writeback))
			_act_form.add_child(trow3)
			_act_form.add_child(_refs_row("指定单位(可空=按队伍全体)", a))
			var cfg0: Variant = a.get("ai", {})
			var ai: Dictionary = cfg0 if typeof(cfg0) == TYPE_DICTIONARY else {}
			if not a.has("ai") or typeof(cfg0) != TYPE_DICTIONARY:
				a["ai"] = ai
			# AI 类型行（切换类型重建表单：hold/advance 显目标点，guard 显守卫区间）
			var airow := HBoxContainer.new()
			airow.add_child(_mk_label("AI 类型"))
			var ai_opt := OptionButton.new()
			for spec: Array in AI_SPECS:
				ai_opt.add_item(spec[1])
				ai_opt.set_item_metadata(ai_opt.item_count - 1, spec[0])
			_select_by_metadata(ai_opt, str(ai.get("type", "default")))
			airow.add_child(ai_opt)
			_act_form.add_child(airow)
			var point_row := _cell_row("目标点", ai, "point")
			var area_box := _ai_area_box(ai)
			var turns_row := _num_row("生效回合(0=永久)", ai, "turns", 0, 99, 1)
			ai_opt.item_selected.connect(func(i: int) -> void:
				if _updating:
					return
				ai["type"] = str(ai_opt.get_item_metadata(i))
				_writeback()
				_refresh_action_list(_cur_event())
				_rebuild_action_form())
			_act_form.add_child(point_row)
			_act_form.add_child(area_box)
			_act_form.add_child(turns_row)
			# 抵达后转（2026-11-29，仅 guard 可见）：巡逻抵达区间中心后一次性切换的 AI
			var next_row := HBoxContainer.new()
			next_row.add_child(_mk_label("抵达后转"))
			var next_opt := OptionButton.new()
			next_opt.add_item("无（常驻守卫）")
			next_opt.set_item_metadata(next_opt.item_count - 1, "")
			for spec: Array in AI_SPECS:
				if spec[0] == "guard":
					continue  # 抵达后转 guard = 自环，无意义
				next_opt.add_item(spec[1])
				next_opt.set_item_metadata(next_opt.item_count - 1, spec[0])
			_select_by_metadata(next_opt, str(ai.get("next", "")))
			next_opt.item_selected.connect(func(i: int) -> void:
				if _updating:
					return
				var v := str(next_opt.get_item_metadata(i))
				if v == "":
					ai.erase("next")
				else:
					ai["next"] = v
				_writeback())
			next_row.add_child(next_opt)
			_act_form.add_child(next_row)
			var ai_t := str(ai.get("type", "default"))
			point_row.visible = ai_t == "hold" or ai_t == "advance"
			area_box.visible = ai_t == "guard"
			next_row.visible = ai_t == "guard"
			var ai_hint := _mk_label("坚守/推进 = 行至目标点后行为切换；区间守卫 = 不越出两角点矩形（可配抵达后转 AI）；到期自动恢复自由")
			ai_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
			_act_form.add_child(ai_hint)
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


## set_ai 守卫区间角点编辑（2026-11-29）：两角点 [[x1,y1],[x2,y2]] 写入 ai["area"]，
## 与关卡单位 "ai" 段 area 键同 schema；任一角点变化整体回写（四角点 SpinBox 共享同一 apply）
func _ai_area_box(ai: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	var lb := _mk_label("守卫区间角点")
	lb.tooltip_text = "单位 footprint 完全落在两角点矩形内（含端点）；任一角未配置 = 退化为炮台"
	box.add_child(lb)
	var cells: Array = [[0, 0], [0, 0]]
	var raw: Variant = ai.get("area")
	if typeof(raw) == TYPE_ARRAY and (raw as Array).size() >= 2:
		for i in 2:
			var c: Variant = (raw as Array)[i]
			if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2:
				cells[i] = [int(c[0]), int(c[1])]
	var pairs: Array = []
	for i in 2:
		var row := HBoxContainer.new()
		row.add_child(_mk_label("角点%d" % (i + 1)))
		var sx := SpinBox.new()
		sx.min_value = 0
		sx.max_value = _grid_w() - 1
		sx.value = int(cells[i][0])
		var sy := SpinBox.new()
		sy.min_value = 0
		sy.max_value = _grid_h() - 1
		sy.value = int(cells[i][1])
		row.add_child(sx)
		row.add_child(sy)
		row.add_child(_pick_btn_pair([sx, sy]))
		box.add_child(row)
		pairs.append([sx, sy])
	var apply := func(_v: float) -> void:
		if _updating:
			return
		ai["area"] = [[int((pairs[0][0] as SpinBox).value), int((pairs[0][1] as SpinBox).value)],
			[int((pairs[1][0] as SpinBox).value), int((pairs[1][1] as SpinBox).value)]]
		_writeback()
	for pair: Array in pairs:
		(pair[0] as SpinBox).value_changed.connect(apply)
		(pair[1] as SpinBox).value_changed.connect(apply)
	return box


## 触发器多单位行（2026-11-29 复数条件）：refs[] 逐条目编辑（行内 LineEdit + 关卡单位下拉 + ✕），
## ＋追加空条目；旧单数 ref 自动迁移进 refs（运行时 _trigger_refs 为并集语义，迁移避免残留并集干扰）
func _refs_row(label: String, dict: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	var row := HBoxContainer.new()
	var lb := _mk_label(label)
	lb.tooltip_text = "多个单位任一命中即匹配；配数量阈值 = 累计 N 个不同单位"
	row.add_child(lb)
	row.add_child(_mk_btn("＋", func() -> void:
		var raw: Variant = dict.get("refs", [])
		var refs: Array = raw if typeof(raw) == TYPE_ARRAY else []
		refs.append("")
		dict["refs"] = refs
		_writeback()
		_rebuild_event_form()))
	box.add_child(row)
	var raw2: Variant = dict.get("refs", [])
	var refs2: Array = raw2 if typeof(raw2) == TYPE_ARRAY else []
	if refs2.is_empty() and str(dict.get("ref", "")) != "":
		refs2 = [str(dict.get("ref", ""))]
		dict["refs"] = refs2
		dict.erase("ref")
		_writeback()
	var known: Array = EventData.level_unit_refs(_doc())
	for i: int in refs2.size():
		box.add_child(_ref_entry_row(dict, i, known))
	return box


func _ref_entry_row(dict: Dictionary, idx: int, known: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	var edit := LineEdit.new()
	var raw: Variant = dict.get("refs", [])
	edit.text = str((raw if typeof(raw) == TYPE_ARRAY else [])[idx])
	edit.placeholder_text = "ActorID"
	edit.size_flags_horizontal = SIZE_EXPAND_FILL
	edit.text_changed.connect(func(t: String) -> void:
		if _updating:
			return
		var raw2: Variant = dict.get("refs", [])
		var cur: Array = raw2 if typeof(raw2) == TYPE_ARRAY else []
		if idx >= cur.size():
			return
		if t == "":
			cur.remove_at(idx)
		else:
			cur[idx] = t
		if cur.is_empty():
			dict.erase("refs")
		else:
			dict["refs"] = cur
		_writeback()
		_refresh_event_list())
	row.add_child(edit)
	if not known.is_empty():
		var opt := OptionButton.new()
		opt.add_item("▼")
		for r: Variant in known:
			opt.add_item(str(r))
		opt.item_selected.connect(func(i: int) -> void:
			if _updating or i <= 0:
				return
			_updating = true
			edit.text = str(opt.get_item_text(i))
			_updating = false
			edit.text_changed.emit(edit.text)
			opt.select(0))
		row.add_child(opt)
	row.add_child(_mk_btn("✕", func() -> void:
		var raw3: Variant = dict.get("refs", [])
		var cur2: Array = raw3 if typeof(raw3) == TYPE_ARRAY else []
		if idx < cur2.size():
			cur2.remove_at(idx)
		if cur2.is_empty():
			dict.erase("refs")
		else:
			dict["refs"] = cur2
		_writeback()
		_rebuild_event_form()))
	return row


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
	lst.tooltip_text = "单击选中；拖动行可调整召唤顺序"
	_enable_drag_reorder(lst, "sum")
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


# ---- face 多单位并行（2026-11-29）：units:[{ref,dir|toward},...] 条目列表编辑 ----

## 单单位 → 多单位并行：首个条目继承现有 ref + dir/toward（同 move 的转多口径）
func _on_face_to_multi(a: Dictionary) -> void:
	if _updating:
		return
	var first := {"ref": str(a.get("ref", "")), "dir": str(a.get("dir", "down"))}
	if a.has("toward"):
		first["toward"] = a["toward"]
		first.erase("dir")
	a["units"] = [first]
	a.erase("ref")
	a.erase("dir")
	a.erase("toward")
	_fc_i = 0
	_writeback()
	_rebuild_action_form()
	_refresh_action_list(_cur_event())


## 多单位并行 → 单单位：取首个条目的 ref + dir/toward
func _on_face_to_single(a: Dictionary) -> void:
	if _updating:
		return
	var units: Array = a.get("units", [])
	var first: Dictionary = units[0] if not units.is_empty() and typeof(units[0]) == TYPE_DICTIONARY else {}
	a["ref"] = str(first.get("ref", ""))
	if first.has("toward"):
		a["toward"] = first["toward"]
	else:
		a["dir"] = str(first.get("dir", "down"))
	a.erase("units")
	_fc_i = -1
	_writeback()
	_rebuild_action_form()
	_refresh_action_list(_cur_event())


func _face_units_box(a: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	var row := HBoxContainer.new()
	row.add_child(_mk_label("转向单位(并行)"))
	row.add_child(_mk_btn("＋添加", func() -> void:
		var units: Array = a.get("units", [])
		units.append({"ref": _first_unit_ref(), "dir": "down"})
		a["units"] = units
		_fc_i = units.size() - 1
		_writeback()
		_rebuild_action_form()
		_refresh_action_list(_cur_event())))
	row.add_child(_mk_btn("删除", func() -> void:
		var units: Array = a.get("units", [])
		if _fc_i < 0 or _fc_i >= units.size():
			return
		units.remove_at(_fc_i)
		a["units"] = units
		_fc_i = mini(_fc_i, units.size() - 1)
		_writeback()
		_rebuild_action_form()
		_refresh_action_list(_cur_event())))
	row.add_child(_mk_btn("转单单位", func() -> void: _on_face_to_single(a)))
	box.add_child(row)
	var lst := ItemList.new()
	lst.custom_minimum_size = Vector2(0, 56)
	lst.tooltip_text = "单击选中；拖动行可调整转向顺序"
	_enable_drag_reorder(lst, "fc")
	var units2: Array = a.get("units", [])
	for e: Variant in units2:
		var ed: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {}
		var desc := str(ed.get("dir", "")) if ed.has("dir") else "格%s" % str(ed.get("toward", []))
		lst.add_item("%s :%s" % [str(ed.get("ref", "")), desc])
		lst.set_item_metadata(lst.item_count - 1, units2.find(e))
	box.add_child(lst)
	lst.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		_fc_i = int(lst.get_item_metadata(i))
		_rebuild_face_entry(box, a))
	box.set_meta("list", lst)
	var entry_box := VBoxContainer.new()
	entry_box.name = "EntryBox"
	box.add_child(entry_box)
	_rebuild_face_entry(box, a)
	return box


func _cur_face_entry(a: Dictionary) -> Dictionary:
	var units: Array = a.get("units", [])
	if _fc_i < 0 or _fc_i >= units.size() or typeof(units[_fc_i]) != TYPE_DICTIONARY:
		return {}
	return units[_fc_i]


func _rebuild_face_entry(box: VBoxContainer, a: Dictionary) -> void:
	var entry_box: VBoxContainer = box.get_node("EntryBox") if box.has_node("EntryBox") else null
	if entry_box != null:
		box.remove_child(entry_box)
		entry_box.queue_free()
	entry_box = VBoxContainer.new()
	entry_box.name = "EntryBox"
	box.add_child(entry_box)
	var lst_node: ItemList = box.get_meta("list")
	box.move_child(entry_box, lst_node.get_index() + 1)
	var e := _cur_face_entry(a)
	if e.is_empty():
		return
	_updating = true
	entry_box.add_child(_ref_row("单位", e, "ref"))
	entry_box.add_child(_face_dir_row(e))
	if e.has("toward"):
		entry_box.add_child(_cell_row("朝向格", e, "toward"))
	_updating = false


# ---- move 多单位并行（2026-11-29）：units:[{ref,to},...] 条目列表编辑 ----

func _move_units_box(a: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	var row := HBoxContainer.new()
	row.add_child(_mk_label("移动单位(并行)"))
	row.add_child(_mk_btn("＋添加", func() -> void:
		var units: Array = a.get("units", [])
		units.append({"ref": _first_unit_ref(), "to": [0, 0]})
		a["units"] = units
		_mv_i = units.size() - 1
		_writeback()
		_rebuild_action_form()
		_refresh_action_list(_cur_event())))
	row.add_child(_mk_btn("删除", func() -> void:
		var units: Array = a.get("units", [])
		if _mv_i < 0 or _mv_i >= units.size():
			return
		units.remove_at(_mv_i)
		a["units"] = units
		_mv_i = mini(_mv_i, units.size() - 1)
		_writeback()
		_rebuild_action_form()
		_refresh_action_list(_cur_event())))
	row.add_child(_mk_btn("转单单位", func() -> void:
		var units: Array = a.get("units", [])
		var first: Dictionary = units[0] if not units.is_empty() and typeof(units[0]) == TYPE_DICTIONARY else {}
		a["ref"] = str(first.get("ref", ""))
		a["to"] = first.get("to", [0, 0])
		a.erase("units")
		_mv_i = -1
		_writeback()
		_rebuild_action_form()
		_refresh_action_list(_cur_event())))
	box.add_child(row)
	var lst := ItemList.new()
	lst.custom_minimum_size = Vector2(0, 56)
	lst.tooltip_text = "单击选中；拖动行可调整移动顺序"
	_enable_drag_reorder(lst, "mv")
	var units2: Array = a.get("units", [])
	for e: Variant in units2:
		var ed: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {}
		lst.add_item("%s →%s" % [str(ed.get("ref", "")), str(ed.get("to", []))])
		lst.set_item_metadata(lst.item_count - 1, units2.find(e))
	box.add_child(lst)
	lst.item_selected.connect(func(i: int) -> void:
		if _updating:
			return
		_mv_i = int(lst.get_item_metadata(i))
		_rebuild_move_entry(box, a))
	box.set_meta("list", lst)
	var entry_box := VBoxContainer.new()
	entry_box.name = "EntryBox"
	box.add_child(entry_box)
	_rebuild_move_entry(box, a)
	return box


func _cur_move_entry(a: Dictionary) -> Dictionary:
	var units: Array = a.get("units", [])
	if _mv_i < 0 or _mv_i >= units.size() or typeof(units[_mv_i]) != TYPE_DICTIONARY:
		return {}
	return units[_mv_i]


func _rebuild_move_entry(box: VBoxContainer, a: Dictionary) -> void:
	var entry_box: VBoxContainer = box.get_node("EntryBox") if box.has_node("EntryBox") else null
	if entry_box != null:
		box.remove_child(entry_box)
		entry_box.queue_free()
	entry_box = VBoxContainer.new()
	entry_box.name = "EntryBox"
	box.add_child(entry_box)
	var lst_node: ItemList = box.get_meta("list")
	box.move_child(entry_box, lst_node.get_index() + 1)
	var e := _cur_move_entry(a)
	if e.is_empty():
		return
	_updating = true
	entry_box.add_child(_ref_row("单位", e, "ref"))
	entry_box.add_child(_cell_row("到格", e, "to"))
	_updating = false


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


func _plain_text_row(label: String, dict: Dictionary, key: String, on_change: Callable = Callable()) -> HBoxContainer:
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
		_writeback()
		if on_change.is_valid():
			on_change.call())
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
