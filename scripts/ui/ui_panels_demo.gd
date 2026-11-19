extends Control
## 角色属性 / 背包面板示例：正式界面组件的接法演示（F6 运行）。
## 数据来自 data/classes.json + 模拟物品；面板本身与游戏解耦，由游戏侧组装 data 传入。

var _tr: TextDB
var _icon_db: IconDB
var _status: CharacterStatusPanel
var _bag: BackpackPanel


func _ready() -> void:
	_tr = TextDB.new()
	_tr.load_texts()
	_icon_db = IconDB.new()

	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.055, 0.045)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var layer := CanvasLayer.new()
	add_child(layer)

	_status = CharacterStatusPanel.new()
	_status.tr = _tr
	_status.icon_db = _icon_db
	_status.build(layer)

	_bag = BackpackPanel.new()
	_bag.tr = _tr
	_bag.icon_db = _icon_db
	_bag.build(layer)
	_bag.panel.position = Vector2(0, -40)  # 与角色面板错开（两面板不叠放演示）

	var row := HBoxContainer.new()
	row.position = Vector2(40, 36)
	row.add_theme_constant_override("separation", 24)
	add_child(row)

	var open_status := Button.new()
	open_status.text = "打开角色面板"
	var pstyles: Dictionary = UITheme.primary_button_styles()
	for state in ["normal", "hover", "pressed", "disabled"]:
		open_status.add_theme_stylebox_override(state, pstyles[state])
	open_status.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	open_status.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	open_status.pressed.connect(func() -> void:
		_status.open(_sample_character())
		_bag.close_panel())
	row.add_child(open_status)

	var open_bag := Button.new()
	open_bag.text = "打开背包"
	var sstyles: Dictionary = UITheme.secondary_button_styles()
	for state in ["normal", "hover", "pressed", "disabled"]:
		open_bag.add_theme_stylebox_override(state, sstyles[state])
	open_bag.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	open_bag.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	open_bag.pressed.connect(func() -> void:
		_bag.open(_sample_bag())
		_status.close_panel())
	row.add_child(open_bag)

	var hint := Label.new()
	hint.text = "F6 运行 · 背包内悬停物品看 tooltip"
	hint.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	hint.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	row.add_child(hint)

	# 无头冒烟：自动 open 两个面板，让数据填充路径也被执行到
	if DisplayServer.get_name() == "headless":
		_status.open(_sample_character())
		_bag.open(_sample_bag())


## classes.json 取「轻步兵」类组装角色数据（等级/血蓝为演示 mock）
func _sample_character() -> Dictionary:
	var cls := {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://data/classes.json"))
	for c in parsed:
		if c.get("id") == "light_infantry":
			cls = c
			break
	var base: Dictionary = cls.get("base", {})
	var stats := {}
	var key_map := {"atk": "atk", "def": "def", "tec": "technique", "move": "move", "range": "range"}
	for k in key_map:
		stats[key_map[k]] = base.get(k, 0)
	var passives := []
	var skills = JSON.parse_string(FileAccess.get_file_as_string("res://ability-db/skills.json"))
	# 2026-11-08：兵种表不再带 default_skills（技能归角色表）——演示面板用固定示例技能
	for sid in ["break_formation"]:
		var sdef := _find_by_id(skills, sid)
		if not sdef.is_empty():
			passives.append({"id": sid, "name": sdef.get("name", sid), "desc": sdef.get("description", "")})
	# 职业触发规则与中区面板同一口径：走 drawer.talent.fx.<func> 文案，数值参数取 effect 字段
	# （2026-11-19 修复：此前直接传 func id 字符串数组，面板 _render_talent 按 Dictionary 解析报错）
	var talents := []
	for e in cls.get("effects", []):
		var func_id := str(e.get("func", ""))
		if func_id == "":
			continue
		var tkey := "drawer.talent.fx.%s" % func_id
		var tname := _tr.plain(tkey + ".name")
		if tname == tkey + ".name":   # 文案缺失 → 兜底原 func id
			tname = func_id
		# 描述模板占位口径与中区面板 _ability_effect_info 一致（n/m/threshold）
		var params := {}
		match func_id:
			"splash_damage":
				params = {"n": e.get("radius", 1), "m": e.get("fixed", 0)}
			"knockback":
				params = {"threshold": e.get("threshold", 0), "n": e.get("distance", 1)}
			"followup_damage":
				params = {"n": e.get("fixed", 0)}
			_:
				params = {"n": e.get("radius", 1)}
		talents.append({"name": tname, "desc": _tr.plain(tkey + ".desc", params)})
	return {
		"name": cls.get("name", "轻步兵"), "class_name": cls.get("name", ""), "level": 12,
		"sprite_id": "light_infantry",
		"hp": 268, "hp_max": 320, "mp": 45, "mp_max": 60,
		"stats": stats,
		"talents": talents,
		"passives": passives,
		"equip_slots": 6,
	}


func _sample_bag() -> Dictionary:
	return {
		"capacity": 18,
		"items": [
			{"icon_cat": "skills", "icon_id": "fireball", "name": "火焰卷轴", "desc": "造成范围火焰伤害。", "count": 3},
			{"icon_cat": "skills", "icon_id": "heal", "name": "治疗药剂", "desc": "恢复 80 点生命。", "count": 12},
			{"icon_cat": "skills", "icon_id": "power_strike", "name": "战锤", "desc": "攻击 +15。", "count": 1},
			{"icon_cat": "buffs", "icon_id": "rage", "name": "狂战印记", "desc": "三回合内攻击 +30%。", "count": 2},
			{"icon_cat": "buffs", "icon_id": "focus", "name": "专注之石", "desc": "技 +10。", "count": 5},
			{"icon_cat": "skills", "icon_id": "shadow_burst", "name": "暗影结晶", "desc": "material", "count": 7},
		],
	}


func _find_by_id(table, id: String) -> Dictionary:
	if table is Array:
		for e in table:
			if e.get("id") == id:
				return e
	elif table is Dictionary:
		return table.get(id, {})
	return {}
