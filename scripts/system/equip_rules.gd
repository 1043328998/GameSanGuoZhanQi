class_name EquipRules
extends RefCounted
## 装备槽限制扩展点（纯规则，无渲染/无 UI 依赖）：所有装配必须经本类 check()。
## 本期 data/equip_rules.json 的 slots 全空、global 开关全关 → 三槽全开放；
## 后续加部位限制/解锁/同类唯一时只加本文件分支 + JSON 配置，不改 UI 契约与存档结构。
##
## 返回值：{"ok": bool, "reason": String}；reason 是 texts.json 的 key（UI 层经 TextDB 查询），
## 不在本文件写死任何界面文案（工程硬约定第 3 条）。

const DEFAULT_RULES_PATH := "res://data/equip_rules.json"


## 载入规则表；文件缺失/解析失败 → 全开放默认（不阻断游戏）
static func load_rules() -> Dictionary:
	var fallback := {
		"version": 1,
		"enable_grants": false,
		"auto_unequip_other": true,
		"global": {"unique_id": false, "max_per_category": {}, "bag_capacity": 18},
		"slots": [
			{"index": 0, "allowed_categories": [], "unlock": null},
			{"index": 1, "allowed_categories": [], "unlock": null},
			{"index": 2, "allowed_categories": [], "unlock": null},
		],
	}
	if not FileAccess.file_exists(DEFAULT_RULES_PATH):
		push_warning("[EquipRules] 缺少 %s，按全开放默认处理" % DEFAULT_RULES_PATH)
		return fallback
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DEFAULT_RULES_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("[EquipRules] %s 解析失败，按全开放默认处理" % DEFAULT_RULES_PATH)
		return fallback
	for key: String in fallback:
		if not (parsed as Dictionary).has(key):
			(parsed as Dictionary)[key] = fallback[key]
	return parsed


## 槽位校验：slot 越界 → 类别限制 → 解锁条件 → 同类唯一 → 每类别数量上限。
## item = 物品定义字典（items.json 条目）；char_class = 角色职业 id（可空）。
static func check(character_id: String, slot: int, item: Dictionary, rules: Dictionary,
		progress: Dictionary, char_class: String, loadout: Array) -> Dictionary:
	var slots: Array = rules.get("slots", [])
	if slot < 0 or slot >= slots.size():
		return _fail("ui.equip.err.rule.slot")
	if item.is_empty():
		return _fail("ui.equip.err.rule.unknown")

	var sr: Dictionary = slots[slot]
	var allowed: Array = sr.get("allowed_categories", [])
	if not allowed.is_empty() and not allowed.has(str(item.get("category", ""))):
		return _fail("ui.equip.err.rule.category")

	var unlock: Variant = sr.get("unlock", null)
	if typeof(unlock) == TYPE_DICTIONARY and not (unlock as Dictionary).is_empty():
		var flag := str((unlock as Dictionary).get("flag", ""))
		var want: Variant = (unlock as Dictionary).get("value", true)
		var flags: Variant = progress.get("flags", {})
		var got: Variant = null
		if typeof(flags) == TYPE_DICTIONARY:
			got = (flags as Dictionary).get(flag, null)
		if got == null or str(got) != str(want):
			return _fail("ui.equip.err.rule.locked")

	var restrictions: Dictionary = item.get("restrictions", {})
	var chars: Array = restrictions.get("characters", [])
	if not chars.is_empty() and not chars.has(character_id):
		return _fail("ui.equip.err.rule.character")
	var classes: Array = restrictions.get("classes", [])
	if not classes.is_empty() and not classes.has(char_class):
		return _fail("ui.equip.err.rule.class")

	var global_rules: Dictionary = rules.get("global", {})
	var item_id := str(item.get("id", ""))
	if bool(global_rules.get("unique_id", false)):
		for s: Variant in loadout:
			if s != null and str(s.get("id", "")) == item_id:
				return _fail("ui.equip.err.rule.unique_id")
	var caps: Dictionary = global_rules.get("max_per_category", {})
	var cat := str(item.get("category", ""))
	if caps.has(cat):
		var used := 0
		for s: Variant in loadout:
			if s != null and str(s.get("category", "")) == cat:
				used += 1
		if used >= maxi(0, int(caps[cat])):
			return _fail("ui.equip.err.rule.category_cap")
	return {"ok": true, "reason": ""}


static func _fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}
