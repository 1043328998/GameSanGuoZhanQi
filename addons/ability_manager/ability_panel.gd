@tool
extends Control
## 能力管理器主面板：编辑 res://ability-db/ 下的天赋/技能/Buff JSON 仓库。
## 与 Kimi「角色能力管理器」技能（ability_db.py）共用同一份数据与字段规范。

const TYPE_KEYS := ["talent", "skill", "buff"]
const TYPE_FILES := {"talent": "talents.json", "skill": "skills.json", "buff": "buffs.json"}
const TYPE_NAMES := {"talent": "天赋", "skill": "技能", "buff": "Buff"}
const RARITY_VALUES := ["", "普通", "稀有", "史诗", "传说"]
const STATUS_VALUES := ["draft", "enabled", "disabled"]
# 天赋条目归属（2026-11-21 天赋/被动技能分归属）：talent=单位固有不可替换；passive=后天获得可增删。
# 定义同库 talents.json 同一 schema，结算在 ability_resolver._passive_entries 合并视图同口径生效
const KIND_VALUES := ["talent", "passive"]
const KIND_NAMES := {"talent": "天赋（单位固有）", "passive": "被动技能（可习得）"}
const ID_RE := "^[a-zA-Z0-9][a-zA-Z0-9_-]*$"
const IconField = preload("res://addons/_shared/icon_field.gd")
# gameplay 枚举清单（与 AbilityConfig、ability_db.py 三处同步；唯一权威 = docs/能力配置规范.md）
const ENUMS := {
	"ability_type": ["no_move_atk", "charge", "charge_per_step", "anti_cavalry", "re_action", "bonus_move",
		"full_hp_skill_dmg", "debuff_bonus", "end_action_heal"],
	"trigger_func": ["guard", "followup_damage", "splash_damage", "knockback"],
	"skill_func": ["damage", "aoe_damage", "heal", "aoe_heal", "apply_buff", "shield", "knockback", "breakthrough"],
	"passive_kind": ["stat_boost", "mp_regen"],
	"target": ["unit_enemy", "unit_ally", "cell_ground", "unit_enemy_cell", "self", "cell_empty"],
	"stack": ["replace", "refresh", "stack"],
	"buff_to": ["self", "target", "aoe_victims"],
	"area": ["cross", "ring", "diamond", "line", "line_wide"],
}

var _db_dir := ""
var _data := {"talent": [], "skill": [], "buff": []}
var _dirty := false
var _syncing := false
var _cur_type := "talent"
var _cur_item: Dictionary = {}

# UI 引用
var _title: Label
var _tabs: TabBar
var _filter: LineEdit
var _list: ItemList
var _btn_new: Button
var _btn_del: Button
var _btn_save: Button
var _status: Label
var _form_root: VBoxContainer
var _id_edit: LineEdit
var _name_edit: LineEdit
var _category_edit: LineEdit
var _rarity_opt: OptionButton
var _status_opt: OptionButton
var _kind_opt: OptionButton   # 仅天赋页显示：条目归属 天赋/被动技能
var _icon_field: IconField
var _desc_edit: TextEdit
var _tags_edit: LineEdit
var _params_box: VBoxContainer
var _gameplay_edit: TextEdit
var _confirm_del: ConfirmationDialog
var _error_dlg: AcceptDialog


func _ready() -> void:
	_db_dir = ProjectSettings.globalize_path("res://ability-db")
	_build_ui()
	_load_all()
	_refresh_list()


# ---------- UI 构建 ----------

func _build_ui() -> void:
	custom_minimum_size = Vector2(380, 420)
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 4)
	add_child(root)

	var head := HBoxContainer.new()
	root.add_child(head)
	_title = Label.new()
	_title.text = "能力管理器"
	_title.add_theme_font_size_override("font_size", 15)
	head.add_child(_title)

	_tabs = TabBar.new()
	for t in TYPE_KEYS:
		_tabs.add_tab(TYPE_NAMES[t])
	_tabs.current_tab = 0
	_tabs.tab_changed.connect(_on_tab_changed)
	root.add_child(_tabs)

	var toolbar := HBoxContainer.new()
	root.add_child(toolbar)
	_filter = LineEdit.new()
	_filter.placeholder_text = "筛选 id / 名称…"
	_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter.text_changed.connect(_on_filter_changed)
	toolbar.add_child(_filter)
	_btn_new = Button.new()
	_btn_new.text = "＋ 新建"
	_btn_new.pressed.connect(_on_new)
	toolbar.add_child(_btn_new)
	_btn_del = Button.new()
	_btn_del.text = "－ 删除"
	_btn_del.pressed.connect(_on_del)
	toolbar.add_child(_btn_del)
	_btn_save = Button.new()
	_btn_save.text = "💾 保存"
	_btn_save.pressed.connect(_on_save)
	toolbar.add_child(_btn_save)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(split)

	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(170, 0)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_item_selected)
	split.add_child(_list)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(scroll)
	_form_root = VBoxContainer.new()
	_form_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form_root.add_theme_constant_override("separation", 6)
	scroll.add_child(_form_root)

	_id_edit = _add_line("ID", "字母/数字/短横线，如 fireball")
	_name_edit = _add_line("名称", "如 火球术")
	_category_edit = _add_line("分类", "如 攻击 / 防御 / 辅助")

	_rarity_opt = _add_option("稀有度", ["（无）", "普通", "稀有", "史诗", "传说"])
	_status_opt = _add_option("状态", ["草稿", "启用", "禁用"])
	# 条目归属（仅天赋页签显示；技能/Buff 页签隐藏——kind 只挂在天赋条目上）
	_kind_opt = _add_option("条目归属", [KIND_NAMES["talent"], KIND_NAMES["passive"]])

	var icon_row := HBoxContainer.new()
	_form_root.add_child(icon_row)
	var icon_lbl := Label.new()
	icon_lbl.text = "图标"
	icon_lbl.custom_minimum_size = Vector2(52, 0)
	icon_row.add_child(icon_lbl)
	_icon_field = IconField.new()
	_icon_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_icon_field.setup("ability_icon", "talents")
	_icon_field.value_changed.connect(_on_form_changed)
	icon_row.add_child(_icon_field)

	_form_root.add_child(_sep())
	var desc_lbl := Label.new()
	desc_lbl.text = "描述"
	_form_root.add_child(desc_lbl)
	_desc_edit = TextEdit.new()
	_desc_edit.custom_minimum_size = Vector2(0, 64)
	_desc_edit.text_changed.connect(_on_form_changed)
	_form_root.add_child(_desc_edit)

	_tags_edit = _add_line("标签", "逗号分隔，如 法术,远程")

	_form_root.add_child(_sep())
	var param_head := HBoxContainer.new()
	_form_root.add_child(param_head)
	var param_lbl := Label.new()
	param_lbl.text = "参数"
	param_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	param_head.add_child(param_lbl)
	var btn_add_param := Button.new()
	btn_add_param.text = "＋ 添加参数"
	btn_add_param.pressed.connect(_on_add_param)
	param_head.add_child(btn_add_param)
	_params_box = VBoxContainer.new()
	_params_box.add_theme_constant_override("separation", 2)
	_form_root.add_child(_params_box)

	_form_root.add_child(_sep())
	var gp_lbl := Label.new()
	gp_lbl.text = "gameplay（战斗结构 JSON：type/effects/ranks/modifiers）"
	_form_root.add_child(gp_lbl)
	_gameplay_edit = TextEdit.new()
	_gameplay_edit.custom_minimum_size = Vector2(0, 110)
	_gameplay_edit.placeholder_text = "{\n  \"type\": \"no_move_atk\",\n  \"ranks\": [{\"bonus\": 3}]\n}"
	_gameplay_edit.text_changed.connect(_on_gameplay_changed)
	_form_root.add_child(_gameplay_edit)

	_status = Label.new()
	_status.text = ""
	root.add_child(_status)

	_confirm_del = ConfirmationDialog.new()
	_confirm_del.confirmed.connect(_on_del_confirmed)
	add_child(_confirm_del)
	_error_dlg = AcceptDialog.new()
	add_child(_error_dlg)


func _sep() -> HSeparator:
	return HSeparator.new()


func _add_line(label_text: String, placeholder: String) -> LineEdit:
	var row := HBoxContainer.new()
	_form_root.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size = Vector2(52, 0)
	row.add_child(lbl)
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_changed.connect(_on_form_changed)
	row.add_child(edit)
	return edit


func _add_option(label_text: String, items: Array) -> OptionButton:
	var row := HBoxContainer.new()
	_form_root.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size = Vector2(52, 0)
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for s in items:
		opt.add_item(s)
	opt.item_selected.connect(_on_form_changed_int)
	row.add_child(opt)
	return opt


# ---------- 数据读写 ----------

func _load_all() -> void:
	for t in TYPE_KEYS:
		_data[t] = _load_file(t)


func _load_file(t: String) -> Array:
	var p := _db_dir.path_join(TYPE_FILES[t])
	if not FileAccess.file_exists(p):
		return []
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		push_warning("能力管理器：读取失败 " + p)
		return []
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Array):
		push_warning("能力管理器：%s 顶层不是数组，按空处理" % p)
		return []
	var out: Array = []
	for d in parsed:
		if d is Dictionary:
			out.append(_norm_item(d))
	return out


func _norm_item(d: Dictionary) -> Dictionary:
	var defaults := {"id": "", "name": "", "description": "", "category": "", "rarity": "",
		"icon": "", "params": {}, "tags": [], "status": "draft", "createdAt": "", "updatedAt": ""}
	for k in defaults:
		if not d.has(k):
			d[k] = defaults[k]
	return d


func _save_all() -> void:
	DirAccess.make_dir_recursive_absolute(_db_dir)
	for t in TYPE_KEYS:
		var f := FileAccess.open(_db_dir.path_join(TYPE_FILES[t]), FileAccess.WRITE)
		if f == null:
			push_error("能力管理器：写入失败 " + _db_dir.path_join(TYPE_FILES[t]))
			continue
		f.store_string(JSON.stringify(_data[t], "  ") + "\n")


func _find_item(t: String, iid: String) -> Variant:
	for it in _data[t]:
		if it.get("id") == iid:
			return it
	return null


# ---------- 列表 ----------

func _refresh_list() -> void:
	_syncing = true
	_list.clear()
	var kw := _filter.text.strip_edges().to_lower()
	var sel := -1
	var i := 0
	for it in _data[_cur_type]:
		var id_s: String = it.get("id", "")
		var name_s: String = it.get("name", "")
		var hit: bool = kw == "" or id_s.to_lower().contains(kw) or name_s.to_lower().contains(kw)
		if hit:
			var text := "[%s] %s" % [it.get("id", ""), it.get("name", "")]
			if it.get("status", "") == "draft":
				text += "（草稿）"
			_list.add_item(text)
			_list.set_item_metadata(_list.item_count - 1, it)
			if it == _cur_item:
				sel = _list.item_count - 1
		i += 1
	if sel >= 0:
		_list.select(sel)
	_syncing = false
	_update_title()


func _update_title() -> void:
	_title.text = "能力管理器" + ("　● 未保存" if _dirty else "　（已保存）")
	_form_root.visible = _cur_item != null and _cur_item.size() > 0


# ---------- 表单同步 ----------

func _load_form(it: Dictionary) -> void:
	_syncing = true
	_id_edit.text = it.get("id", "")
	_name_edit.text = it.get("name", "")
	_category_edit.text = it.get("category", "")
	_rarity_opt.select(max(0, RARITY_VALUES.find(it.get("rarity", ""))))
	_status_opt.select(max(0, STATUS_VALUES.find(it.get("status", "draft"))))
	# 条目归属（仅天赋类条目持久化 kind；缺省 talent = 单位固有）
	var kidx := KIND_VALUES.find(str(it.get("kind", "talent")))
	_kind_opt.select(maxi(0, kidx))
	_icon_field.set_value(str(it.get("icon", "")))
	_desc_edit.text = it.get("description", "")
	_tags_edit.text = ", ".join(it.get("tags", []))
	_rebuild_params(it.get("params", {}))
	_gameplay_edit.text = JSON.stringify(it.get("gameplay", {}), "  ")
	_syncing = false


func _rebuild_params(params: Dictionary) -> void:
	for c in _params_box.get_children():
		c.queue_free()
	for k in params:
		_add_param_row(k, _value_to_str(params[k]))


func _add_param_row(k: String, v: String) -> void:
	var row := HBoxContainer.new()
	var ek := LineEdit.new()
	ek.placeholder_text = "参数名"
	ek.text = k
	ek.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ek.text_changed.connect(_on_form_changed)
	row.add_child(ek)
	var ev := LineEdit.new()
	ev.placeholder_text = "值"
	ev.text = v
	ev.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ev.text_changed.connect(_on_form_changed)
	row.add_child(ev)
	var btn := Button.new()
	btn.text = "✕"
	btn.tooltip_text = "删除该参数"
	btn.pressed.connect(_on_remove_param.bind(row))
	row.add_child(btn)
	_params_box.add_child(row)


func _value_to_str(v: Variant) -> String:
	if v is bool:
		return "true" if v else "false"
	return str(v)


func _parse_value(s: String) -> Variant:
	if s == "true":
		return true
	if s == "false":
		return false
	if s.is_valid_int():
		return s.to_int()
	if s.is_valid_float():
		return s.to_float()
	return s


func _apply_form_to_item() -> void:
	if _syncing or _cur_item == null or _cur_item.is_empty():
		return
	_cur_item["id"] = _id_edit.text.strip_edges()
	_cur_item["name"] = _name_edit.text.strip_edges()
	_cur_item["category"] = _category_edit.text.strip_edges()
	_cur_item["rarity"] = RARITY_VALUES[_rarity_opt.selected]
	_cur_item["status"] = STATUS_VALUES[_status_opt.selected]
	if _cur_type == "talent":
		_cur_item["kind"] = KIND_VALUES[_kind_opt.selected]  # 天赋/被动技能归属（不写入技能/Buff 条目）
	_cur_item["icon"] = _icon_field.value
	_cur_item["description"] = _desc_edit.text
	var tags: Array = []
	for s in _tags_edit.text.split(","):
		var one := s.strip_edges()
		if one != "" and not tags.has(one):
			tags.append(one)
	_cur_item["tags"] = tags
	var params := {}
	for row in _params_box.get_children():
		if not is_instance_valid(row):
			continue
		var ek: LineEdit = row.get_child(0)
		var ev: LineEdit = row.get_child(1)
		var key := ek.text.strip_edges()
		if key != "":
			params[key] = _parse_value(ev.text.strip_edges())
	_cur_item["params"] = params
	_cur_item["updatedAt"] = Time.get_datetime_string_from_system()


func _mark_dirty() -> void:
	_dirty = true
	_update_title()


# ---------- 校验 ----------

func _validate() -> Array:
	var errs: Array = []
	var re := RegEx.new()
	re.compile(ID_RE)
	for t in TYPE_KEYS:
		var seen := {}
		for it in _data[t]:
			var label := "%s[%s]" % [TYPE_NAMES[t], it.get("id", "?")]
			var iid: String = it.get("id", "")
			if iid == "":
				errs.append(label + " 缺少 id")
			elif re.search(iid) == null:
				errs.append(label + " id 不合规（字母/数字/短横线）")
			elif seen.has(iid):
				errs.append(label + " id 重复")
			seen[iid] = true
			if it.get("name", "") == "":
				errs.append(label + " 缺少名称")
	return errs


# ---------- 事件 ----------

func _on_tab_changed(tab: int) -> void:
	if not _try_commit_gameplay("切换页签"):
		_tabs.set_block_signals(true)
		_tabs.current_tab = TYPE_KEYS.find(_cur_type)
		_tabs.set_block_signals(false)
		return
	_cur_type = TYPE_KEYS[tab]
	_cur_item = {}
	_icon_field.setup("ability_icon", TYPE_FILES[_cur_type].get_basename())  # talents/skills/buffs 预览类别
	_kind_opt.get_parent().visible = (_cur_type == "talent")  # 条目归属仅天赋页签
	_refresh_list()
	_load_form({})


func _on_filter_changed(_text: String) -> void:
	_refresh_list()


func _on_item_selected(index: int) -> void:
	if _syncing:
		return
	if not _try_commit_gameplay("切换条目"):
		_syncing = true
		_list.deselect_all()
		if _cur_item != null and not _cur_item.is_empty():
			for i in _list.item_count:
				if _list.get_item_metadata(i) == _cur_item:
					_list.select(i)
		_syncing = false
		return
	_cur_item = _list.get_item_metadata(index)
	_load_form(_cur_item)
	_update_title()


func _on_form_changed(_arg: Variant = null) -> void:
	if _syncing:
		return
	_apply_form_to_item()
	_mark_dirty()


func _on_form_changed_int(_idx: int) -> void:
	_on_form_changed()


func _on_gameplay_changed() -> void:
	if _syncing:
		return
	_mark_dirty()


## 解析 gameplay 编辑区 JSON 并做枚举硬校验；返回错误列表（空 = 通过）。
## 通过时把结果写入当前条目；调用方（保存/切换/新建/切页）负责遇错阻断。
func _commit_gameplay() -> Array:
	if _cur_item == null or _cur_item.is_empty():
		return []
	var text := _gameplay_edit.text.strip_edges()
	var parsed: Variant = JSON.parse_string(text) if text != "" else {}
	if parsed == null or not (parsed is Dictionary):
		return ["gameplay 不是合法 JSON 对象，请检查语法（" + text.left(40) + "…）"]
	var errs: Array = _validate_gameplay_enums(parsed)
	if errs.is_empty():
		_cur_item["gameplay"] = parsed
		_cur_item["updatedAt"] = Time.get_datetime_string_from_system()
	return errs


## gameplay 枚举校验（清单与 AbilityConfig/ability_db.py 同步；错名 = 错误不静默）
func _validate_gameplay_enums(gp: Dictionary) -> Array:
	var errs: Array = []
	var label := "[%s] " % _cur_item.get("id", "?")
	match _cur_type:
		"talent":
			var t := str(gp.get("type", ""))
			if t != "" and not ENUMS["ability_type"].has(t):
				errs.append(label + "未知天赋 type '" + t + "'")
			for eff: Variant in gp.get("effects", []):
				if eff is Dictionary and not ENUMS["trigger_func"].has(str(eff.get("func", ""))):
					errs.append(label + "未知触发效果 func '" + str(eff.get("func", "")) + "'")
		"skill":
			var st := str(gp.get("type", "active"))
			for eff: Variant in gp.get("effects", []):
				if not (eff is Dictionary):
					errs.append(label + "effects 含非字典项")
					continue
				if st == "passive":
					if not ENUMS["passive_kind"].has(str(eff.get("kind", ""))):
						errs.append(label + "未知被动 kind '" + str(eff.get("kind", "")) + "'")
				elif not ENUMS["skill_func"].has(str(eff.get("func", ""))):
					errs.append(label + "未注册技能效果 func '" + str(eff.get("func", "")) + "'")
				elif ["damage", "aoe_damage", "heal"].has(str(eff.get("func", ""))) and not eff.has("power"):
					errs.append(label + str(eff.get("func", "")) + " 缺参数 power")
				elif str(eff.get("func", "")) == "apply_buff" and not ENUMS["buff_to"].has(str(eff.get("to", ""))):
					errs.append(label + "apply_buff 的 to 必须是 " + ", ".join(ENUMS["buff_to"]))
		"buff":
			for m: Variant in gp.get("modifiers", []):
				if m is Dictionary and not ["atk", "def", "technique"].has(str(m.get("stat", ""))):
					errs.append(label + "未知 modifier stat '" + str(m.get("stat", "")) + "'")
	return errs


## 切换/新建/切页前调用：gameplay 有语法或枚举错误时弹窗并阻断操作
func _try_commit_gameplay(action: String) -> bool:
	var errs := _commit_gameplay()
	if errs.is_empty():
		return true
	_error_dlg.dialog_text = action + "被阻止，请先修复 gameplay：\n" + "\n".join(errs)
	_error_dlg.popup_centered()
	return false


func _on_add_param() -> void:
	_add_param_row("", "")
	_on_form_changed()


func _on_remove_param(row: HBoxContainer) -> void:
	_params_box.remove_child(row)
	row.queue_free()
	_on_form_changed()


func _on_new() -> void:
	if not _try_commit_gameplay("新建条目"):
		return
	var base := "new-entry"
	var iid := base
	var n := 2
	while _find_item(_cur_type, iid) != null:
		iid = "%s-%d" % [base, n]
		n += 1
	var it := _norm_item({"id": iid, "name": "新" + TYPE_NAMES[_cur_type]})
	if _cur_type == "talent":
		it["kind"] = "talent"   # 新建天赋条目缺省归属 = 单位固有
	it["createdAt"] = Time.get_datetime_string_from_system()
	it["updatedAt"] = it["createdAt"]
	_data[_cur_type].append(it)
	_cur_item = it
	_filter.text = ""
	_refresh_list()
	for i in _list.item_count:
		if _list.get_item_metadata(i) == it:
			_list.select(i)
	_load_form(it)
	_mark_dirty()
	_id_edit.grab_focus()
	_id_edit.select_all()


func _on_del() -> void:
	if _cur_item == null or _cur_item.is_empty():
		return
	_confirm_del.dialog_text = "确定删除 %s「%s」？（保存后不可恢复）" % [TYPE_NAMES[_cur_type], _cur_item.get("name", _cur_item.get("id", ""))]
	_confirm_del.popup_centered()


func _on_del_confirmed() -> void:
	_data[_cur_type].erase(_cur_item)
	_cur_item = {}
	_refresh_list()
	_load_form({})
	_mark_dirty()


func _on_save() -> void:
	_apply_form_to_item()
	var gp_errs := _commit_gameplay()
	var errs := _validate()
	errs = gp_errs + errs
	if errs.size() > 0:
		_error_dlg.dialog_text = "保存失败，请先修复：\n" + "\n".join(errs)
		_error_dlg.popup_centered()
		return
	_save_all()
	_dirty = false
	_refresh_list()
	_status.text = "已保存 %s（%s）" % [Time.get_time_string_from_system(), _db_dir]
	_update_title()
