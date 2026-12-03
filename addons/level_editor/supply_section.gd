@tool
extends VBoxContainer
## 辎重编辑区（2026-11-29 批次）：关卡 JSON supply 段可视化编辑——
## 启用开关（段落盘，同 deploy 段语义）+ 经济/限制/复阵标量 + 支援点/占领点列表（坐标 SpinBox）
## + 全局技能列表（id/name/cost 可改，effects 结构原样保留手编 JSON）。
##
## 数据流：所有编辑经 LevelData 辎重 API 直写 doc["supply"] → _mark_dirty；
## 结构变更（增删条目）整刷列表；标量/文本编辑只落账不重建（不打断输入焦点）。
## 坐标支持画布拾格（2026-11-29 辎重画布批次）：行内 📍 = 单次移动该点；
## 「＋添加」= 进入放置态连点连续放（再点添加/📍取消）；落点合法性（非障碍等）由运行时部署出口把守。

const LevelData = preload("res://addons/level_editor/level_data.gd")

## 四个基线全局技能模板（与 Battle0004/0005 在役配置同源，方案批次④口径）
const SKILL_TEMPLATES := {
	"field_medic": {"cost": 4, "effects": [{"func": "heal", "power": 12}],
		"id": "field_medic", "name": "战场急救", "target": "unit"},
	"purify": {"cost": 5, "effects": [{"func": "cleanse"}],
		"id": "purify", "name": "净化军令", "target": "unit"},
	"war_banner": {"cost": 6, "effects": [{"buff": "keen_edge", "func": "apply_buff", "turns": 2}],
		"id": "war_banner", "name": "战旗激励", "target": "unit"},
	"miasma": {"cost": 8, "effects": [{"buff": "weaken", "func": "apply_buff", "to": "aoe_foes",
		"turns": 2}], "id": "miasma", "name": "瘴气打击", "radius": 1, "range": 3,
		"target": "cell", "team_filter": "foe"},
}

var _get_doc: Callable = Callable()    # -> Dictionary（关卡 doc，引用共享）
var _get_data: Callable = Callable()   # -> LevelData（辎重 API 宿主；null = 无文档）
var _mark_dirty: Callable = Callable()
var _set_msg: Callable = Callable()

var _updating := false
var _pick: Dictionary = {}  # 拾格态（2026-11-29 辎重画布批次）：
	# {"kind": "dp_add"/"pt_add"} = 放置态连点连续放（按钮/📍再点取消，态保持）
	# {"kind": "dp_move"/"pt_move", "index": i} = 行内 📍，单次移动后退出

# 控件
var _enable_check: CheckBox
var _body: VBoxContainer
var _start_spin: SpinBox
var _cap_spin: SpinBox
var _income_spin: SpinBox
var _cost_spin: SpinBox
var _ppt_spin: SpinBox      # 每点每回合配额
var _pt_reinf_spin: SpinBox  # 每轮增援次数
var _pt_skill_spin: SpinBox  # 每轮技能次数
var _resp_check: CheckBox
var _resp_cost_spin: SpinBox
var _resp_cd_spin: SpinBox
var _dp_head: Label
var _dp_list: VBoxContainer
var _pt_head: Label
var _pt_list: VBoxContainer
var _sk_head: Label
var _sk_list: VBoxContainer
var _tpl_opt: OptionButton


func setup(get_doc: Callable, get_data: Callable, mark_dirty: Callable, set_msg: Callable) -> void:
	_get_doc = get_doc
	_get_data = get_data
	_mark_dirty = mark_dirty
	_set_msg = set_msg
	_build()


# ============================================================================
# 面板侧 API
# ============================================================================

## 进入辎重模式 / 换文档时整刷
func refresh() -> void:
	if not _get_data.is_valid():
		return
	_rebuild()


func _ld() -> RefCounted:
	return _get_data.call() if _get_data.is_valid() else null


# ============================================================================
# 画布拾格（面板转发 canvas.supply_cell_clicked）
# ============================================================================

## 画布 supply 模式左键回调。返回 true = 拾格被消费
## dp_add/pt_add = 放置态：成功后态保持（连点连续放），失败仅提示换格；
## dp_move/pt_move = 单次移动该点后退出拾格态
func apply_cell_pick(c: Vector2i) -> bool:
	if _pick.is_empty():
		return false
	var ld := _ld()
	if ld == null:
		_pick.clear()
		return false
	match str(_pick.get("kind", "")):
		"dp_add":
			if ld.add_supply_deploy_point(c):
				_mark_dirty.call()
			elif _set_msg.is_valid():
				_set_msg.call("⚠ 该格已有支援点或界外，换一格（再点「＋添加」退出放置）")
			_rebuild_dp_list()
		"pt_add":
			if ld.add_supply_point(c) != null:
				_mark_dirty.call()
			elif _set_msg.is_valid():
				_set_msg.call("⚠ 该格已有占领点或界外，换一格（再点「＋添加」退出放置）")
			_rebuild_pt_list()
		"dp_move":
			var i := int(_pick.get("index", -1))
			_pick.clear()
			if ld.move_supply_deploy_point(i, c):
				_mark_dirty.call()
				if _set_msg.is_valid():
					_set_msg.call("")
			elif _set_msg.is_valid():
				_set_msg.call("⚠ 移动失败：界外或与既有支援点重叠")
			_rebuild_dp_list()
		"pt_move":
			var j := int(_pick.get("index", -1))
			_pick.clear()
			if ld.move_supply_point(j, c):
				_mark_dirty.call()
				if _set_msg.is_valid():
					_set_msg.call("")
			elif _set_msg.is_valid():
				_set_msg.call("⚠ 移动失败：界外或与既有占领点重叠")
			_rebuild_pt_list()
		_:
			_pick.clear()
			return false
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
	head.add_child(_mk_label("辎重 "))
	_enable_check = CheckBox.new()
	_enable_check.text = "启用（写入 supply 段）"
	_enable_check.toggled.connect(_on_enable_toggled)
	head.add_child(_enable_check)
	add_child(head)

	_body = VBoxContainer.new()
	_body.visible = false
	add_child(_body)

	# 经济行
	var econ := HFlowContainer.new()
	_start_spin = _mk_spin(econ, "初始", 0, 999, _on_scalar.bind("start"))
	_cap_spin = _mk_spin(econ, "上限", 0, 999, _on_scalar.bind("cap"))
	_income_spin = _mk_spin(econ, "每轮产出", 0, 99, _on_scalar.bind("turn_income"))
	_cost_spin = _mk_spin(econ, "增援价", 0, 99, _on_scalar.bind("deploy_cost"))
	_body.add_child(econ)

	# 限制行
	var lim := HFlowContainer.new()
	_ppt_spin = _mk_spin(lim, "每点每回合", 0, 99, _on_scalar.bind("point_per_turn"))
	_pt_reinf_spin = _mk_spin(lim, "每轮增援", 0, 99, _on_per_turn.bind("reinforce"))
	_pt_skill_spin = _mk_spin(lim, "每轮技能", 0, 99, _on_per_turn.bind("skill"))
	var lim_hint := _mk_label("（0 = 不限；每点配额接管后全局增援常设 0）")
	lim_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	lim.add_child(lim_hint)
	_body.add_child(lim)

	# 复阵行
	var resp := HFlowContainer.new()
	_resp_check = CheckBox.new()
	_resp_check.text = "复阵"
	_resp_check.toggled.connect(_on_resp_enabled)
	resp.add_child(_resp_check)
	_resp_cost_spin = _mk_spin(resp, "价", 0, 99, _on_resp_int.bind("cost"))
	_resp_cd_spin = _mk_spin(resp, "冷却轮", 0, 99, _on_resp_int.bind("cooldown"))
	_body.add_child(resp)

	# 支援点
	_dp_head = Label.new()
	_body.add_child(_mk_list_head(_dp_head, "＋添加", _on_add_deploy_point))
	_dp_list = VBoxContainer.new()
	_body.add_child(_dp_list)

	# 占领点
	_pt_head = Label.new()
	_body.add_child(_mk_list_head(_pt_head, "＋添加", _on_add_point))
	_pt_list = VBoxContainer.new()
	_body.add_child(_pt_list)

	# 全局技能
	_sk_head = Label.new()
	var sk_head := HBoxContainer.new()
	sk_head.add_child(_sk_head)
	_tpl_opt = OptionButton.new()
	for tid: String in SKILL_TEMPLATES:
		_tpl_opt.add_item(str(SKILL_TEMPLATES[tid].get("name", tid)))
		_tpl_opt.set_item_metadata(_tpl_opt.item_count - 1, tid)
	sk_head.add_child(_tpl_opt)
	var sk_add := Button.new()
	sk_add.text = "＋模板添加"
	sk_add.pressed.connect(_on_add_skill)
	sk_head.add_child(sk_add)
	_body.add_child(sk_head)
	_sk_list = VBoxContainer.new()
	_body.add_child(_sk_list)

	var tail := _mk_label("提示：技能 effects 等复杂字段手编 JSON；坐标只校验界内/去重，障碍格由运行时把守")
	tail.add_theme_color_override("font_color", Color(1, 1, 1, 0.4))
	tail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(tail)


## 列表头行：标题 Label + 添加按钮
func _mk_list_head(head_label: Label, add_text: String, add_fn: Callable) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(head_label)
	var add := Button.new()
	add.text = add_text
	add.pressed.connect(add_fn)
	row.add_child(add)
	return row


# ============================================================================
# 刷新
# ============================================================================

func _rebuild() -> void:
	var ld := _ld()
	var has: bool = ld != null and bool(ld.supply_enabled())
	_updating = true
	_enable_check.set_pressed_no_signal(has)
	_body.visible = has
	if has:
		_start_spin.set_value_no_signal(ld.get_supply_scalar("start", 5))
		_cap_spin.set_value_no_signal(ld.get_supply_scalar("cap", 99))
		_income_spin.set_value_no_signal(ld.get_supply_scalar("turn_income", 2))
		_cost_spin.set_value_no_signal(ld.get_supply_scalar("deploy_cost", 6))
		_ppt_spin.set_value_no_signal(ld.get_supply_scalar("point_per_turn", 1))
		_pt_reinf_spin.set_value_no_signal(ld.get_supply_per_turn("reinforce"))
		_pt_skill_spin.set_value_no_signal(ld.get_supply_per_turn("skill"))
		_resp_check.set_pressed_no_signal(ld.get_supply_respawn_enabled())
		_resp_cost_spin.set_value_no_signal(ld.get_supply_respawn_int("cost"))
		_resp_cd_spin.set_value_no_signal(ld.get_supply_respawn_int("cooldown"))
	_updating = false
	_rebuild_dp_list()
	_rebuild_pt_list()
	_rebuild_sk_list()


func _rebuild_dp_list() -> void:
	_clear_box(_dp_list)
	var ld := _ld()
	if ld == null or not ld.supply_enabled():
		_dp_head.text = "支援点"
		return
	var pts: Array = ld.get_supply_deploy_points()
	_dp_head.text = "支援点（%d）" % pts.size()
	var gw := maxi(1, ld.get_grid_width())
	var gh := maxi(1, ld.get_grid_height())
	for i: int in pts.size():
		var row := HBoxContainer.new()
		row.add_child(_mk_label("#%d" % i))
		var c: Array = pts[i] if typeof(pts[i]) == TYPE_ARRAY and (pts[i] as Array).size() >= 2 else [0, 0]
		var sx := SpinBox.new()
		sx.min_value = 0
		sx.max_value = gw - 1
		sx.value = int(c[0])
		var sy := SpinBox.new()
		sy.min_value = 0
		sy.max_value = gh - 1
		sy.value = int(c[1])
		var apply := func(_v: float) -> void:
			if _updating:
				return
			pts[i] = [int(sx.value), int(sy.value)]  # 活数组直写
			_mark_dirty.call()
		sx.value_changed.connect(apply)
		sy.value_changed.connect(apply)
		row.add_child(sx)
		row.add_child(sy)
		row.add_child(_pick_btn("dp_move", i, "点击画布移动支援点 #%d" % i))
		var del := Button.new()
		del.text = "✕"
		del.pressed.connect(func() -> void:
			ld.remove_supply_deploy_point_at(i)
			_mark_dirty.call()
			_rebuild_dp_list())
		row.add_child(del)
		_dp_list.add_child(row)


func _rebuild_pt_list() -> void:
	_clear_box(_pt_list)
	var ld := _ld()
	if ld == null or not ld.supply_enabled():
		_pt_head.text = "占领点"
		return
	var pts: Array = ld.get_supply_points()
	_pt_head.text = "占领点（%d）" % pts.size()
	var gw := maxi(1, ld.get_grid_width())
	var gh := maxi(1, ld.get_grid_height())
	for i: int in pts.size():
		if typeof(pts[i]) != TYPE_DICTIONARY:
			continue
		var row := HBoxContainer.new()
		row.add_child(_mk_label("#%d" % i))
		var d: Dictionary = pts[i]
		var sx := SpinBox.new()
		sx.min_value = 0
		sx.max_value = gw - 1
		sx.value = int(d.get("x", 0))
		var sy := SpinBox.new()
		sy.min_value = 0
		sy.max_value = gh - 1
		sy.value = int(d.get("y", 0))
		var apply_xy := func(_v: float) -> void:
			if _updating:
				return
			ld.set_supply_point_int(i, "x", int(sx.value))
			ld.set_supply_point_int(i, "y", int(sy.value))
			_mark_dirty.call()
		sx.value_changed.connect(apply_xy)
		sy.value_changed.connect(apply_xy)
		row.add_child(sx)
		row.add_child(sy)
		var inc := _mini_spin(0, 99, int(d.get("income", 0)),
			func(v: float) -> void:
				if not _updating:
					ld.set_supply_point_int(i, "income", int(v))
					_mark_dirty.call())
		row.add_child(_mk_label("产出"))
		row.add_child(inc)
		var once := _mini_spin(0, 99, int(d.get("once_bonus", 0)),
			func(v: float) -> void:
				if not _updating:
					ld.set_supply_point_int(i, "once_bonus", int(v))
					_mark_dirty.call())
		row.add_child(_mk_label("首占"))
		row.add_child(once)
		row.add_child(_pick_btn("pt_move", i, "点击画布移动占领点 #%d" % i))
		var del := Button.new()
		del.text = "✕"
		del.pressed.connect(func() -> void:
			ld.remove_supply_point_at(i)
			_mark_dirty.call()
			_rebuild_pt_list())
		row.add_child(del)
		_pt_list.add_child(row)


func _rebuild_sk_list() -> void:
	_clear_box(_sk_list)
	var ld := _ld()
	if ld == null or not ld.supply_enabled():
		_sk_head.text = "全局技能"
		return
	var arr: Array = ld.get_supply_skills()
	_sk_head.text = "全局技能（%d）" % arr.size()
	for i: int in arr.size():
		if typeof(arr[i]) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = arr[i]
		var row := HBoxContainer.new()
		row.add_child(_mk_label("#%d" % i))
		var id_edit := LineEdit.new()
		id_edit.text = str(d.get("id", ""))
		id_edit.custom_minimum_size = Vector2(92, 0)
		id_edit.text_changed.connect(func(t: String) -> void:
			if not _updating:
				ld.set_supply_skill_field(i, "id", t)
				_mark_dirty.call())
		row.add_child(id_edit)
		var name_edit := LineEdit.new()
		name_edit.text = str(d.get("name", ""))
		name_edit.custom_minimum_size = Vector2(96, 0)
		name_edit.text_changed.connect(func(t: String) -> void:
			if not _updating:
				ld.set_supply_skill_field(i, "name", t)
				_mark_dirty.call())
		row.add_child(name_edit)
		var cost := _mini_spin(0, 99, int(d.get("cost", 0)),
			func(v: float) -> void:
				if not _updating:
					ld.set_supply_skill_field(i, "cost", int(v))
					_mark_dirty.call())
		row.add_child(cost)
		var del := Button.new()
		del.text = "✕"
		del.pressed.connect(func() -> void:
			ld.remove_supply_skill_at(i)
			_mark_dirty.call()
			_rebuild_sk_list())
		row.add_child(del)
		_sk_list.add_child(row)
		# effects 摘要只读（复杂结构手编 JSON）
		var fx := _mk_label("　└ %s" % _effects_brief(d.get("effects", [])))
		fx.add_theme_color_override("font_color", Color(1, 1, 1, 0.4))
		_sk_list.add_child(fx)


func _effects_brief(raw: Variant) -> String:
	if typeof(raw) != TYPE_ARRAY or (raw as Array).is_empty():
		return "（无效果）"
	var parts: Array[String] = []
	for e: Variant in raw:
		if typeof(e) == TYPE_DICTIONARY:
			parts.append(str((e as Dictionary).get("func", "?")))
	return " + ".join(parts)


# ============================================================================
# 事件处理
# ============================================================================

func _on_enable_toggled(on: bool) -> void:
	if _updating:
		return
	var ld := _ld()
	if ld == null:
		return
	ld.set_supply_enabled(on)
	if _set_msg.is_valid():
		_set_msg.call("已写入默认辎重基线（开局5/上限99/每轮2），按需调整" if on else "辎重段已删除")
	_mark_dirty.call()
	_rebuild()


func _on_scalar(_v: float, key: String) -> void:
	if _updating:
		return
	var ld := _ld()
	if ld == null:
		return
	ld.set_supply_scalar(key, int(_v))
	_mark_dirty.call()


func _on_per_turn(v: float, key: String) -> void:
	if _updating:
		return
	var ld := _ld()
	if ld == null:
		return
	ld.set_supply_per_turn(key, int(v))
	_mark_dirty.call()


func _on_resp_enabled(on: bool) -> void:
	if _updating:
		return
	var ld := _ld()
	if ld == null:
		return
	ld.set_supply_respawn_enabled(on)
	_mark_dirty.call()


func _on_resp_int(v: float, key: String) -> void:
	if _updating:
		return
	var ld := _ld()
	if ld == null:
		return
	ld.set_supply_respawn_int(key, int(v))
	_mark_dirty.call()


func _on_add_deploy_point() -> void:
	if _ld() == null:
		return
	# 2026-11-29 辎重画布批次：＋添加 = 进入放置态，点画布落点（连点连续放），再点本按钮取消
	if str(_pick.get("kind", "")) == "dp_add":
		_pick.clear()
		_set_pick_msg("")
	else:
		_pick = {"kind": "dp_add"}
		_set_pick_msg("📍 放置支援点：点击画布落点（连点连续放；再点「＋添加」退出）")


func _on_add_point() -> void:
	if _ld() == null:
		return
	if str(_pick.get("kind", "")) == "pt_add":
		_pick.clear()
		_set_pick_msg("")
	else:
		_pick = {"kind": "pt_add"}
		_set_pick_msg("📍 放置占领点：点击画布落点（连点连续放；再点「＋添加」退出）")


func _on_add_skill() -> void:
	var ld := _ld()
	if ld == null or _tpl_opt == null or _tpl_opt.selected < 0:
		return
	var tid := str(_tpl_opt.get_item_metadata(_tpl_opt.selected))
	if SKILL_TEMPLATES.has(tid):
		ld.add_supply_skill(SKILL_TEMPLATES[tid])
		_mark_dirty.call()
		_rebuild_sk_list()


# ============================================================================
# 小件
# ============================================================================

func _mk_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


## 行内 📍 拾格按钮：点击进拾格态（再点同按钮取消；切换行/类型时旧态被新态覆盖）
func _pick_btn(kind: String, index: int, hint: String) -> Button:
	var b := Button.new()
	b.text = "📍"
	b.tooltip_text = hint
	b.pressed.connect(func() -> void:
		if str(_pick.get("kind", "")) == kind and int(_pick.get("index", -2)) == index:
			_pick.clear()
			_set_pick_msg("")
		else:
			_pick = {"kind": kind, "index": index}
			_set_pick_msg("📍 拾格中：%s（再点📍取消）" % hint))
	return b


func _set_pick_msg(text: String) -> void:
	if _set_msg.is_valid():
		_set_msg.call(text)


func _mk_spin(parent: Control, label: String, minv: int, maxv: int, fn: Callable) -> SpinBox:
	parent.add_child(_mk_label(label))
	var s := _mini_spin(minv, maxv, 0, fn)
	parent.add_child(s)
	return s


func _mini_spin(minv: int, maxv: int, val: int, fn: Callable) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = minv
	s.max_value = maxv
	s.value = val
	s.value_changed.connect(fn)
	return s


func _clear_box(box: Container) -> void:
	for c: Node in box.get_children():
		c.queue_free()
