class_name InventorySystem
extends Node
## 背包与装备状态唯一真相源：战役级持久数据（savegame.json 的 progress.inventory）。
## 分两层：bag = 物品实例（uid）；loadouts = 角色 id -> 长度 3 的 uid 槽位数组。
## 物品实例始终留在 bag 中，装备只是 uid 引用——换装不改背包条目，悔棋只需回滚引用与单位属性。
##
## 所有装配入口必须经 can_equip() → EquipRules.check()，规则表本期全空即三槽全开放；
## 后续部位限制/解锁只改 equip_rules.json + EquipRules.check()，不动 UI/存档结构。

const ITEMS_PATH := "res://data/items.json"
const DEFAULT_SLOT_COUNT := 3  # 仅 rules 未配置时兜底；正式槽位数读 equip_rules.json.global.slot_count

var main: Main
var saver: SaveSystem = null        # 存档出口可注入：战斗内由 main 赋值，战役界面给自己的 SaveSystem（不复制实现）
var catalog: CatalogDB = null       # 角色档案源：用于剔除旧档里误配给敌方角色的 loadout（敌人永不装备）
var item_defs: Dictionary = {}      # id -> 物品定义
var uid_defs: Dictionary = {}       # uid -> 物品定义（每次 bag 变化重建）
var rules: Dictionary = {}
var data: Dictionary = {"next_uid": 1, "bag": [], "loadouts": {}}


func _ready() -> void:
	_load_defs()


func _load_defs() -> void:
	item_defs = {}
	if not FileAccess.file_exists(ITEMS_PATH):
		push_warning("[InventorySystem] 缺少 %s，背包按空处理" % ITEMS_PATH)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ITEMS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("[InventorySystem] %s 解析失败，背包按空处理" % ITEMS_PATH)
		return
	for it: Variant in (parsed as Dictionary).get("items", []):
		if typeof(it) == TYPE_DICTIONARY and (it as Dictionary).has("id"):
			item_defs[str((it as Dictionary)["id"])] = it
	rules = EquipRules.load_rules()


## 从全局进度载入；无档/无 inventory 段 → 用 items.json 的 starter 初始化（不立即落盘，首次变更才写）
func _active_saver() -> SaveSystem:
	if saver != null:
		return saver
	return main.saver if main != null else null


func load() -> void:
	var active := _active_saver()
	if active == null:
		_reset_to_starter()
		return
	var inv: Dictionary = active.read_inventory()
	if inv.is_empty():
		_reset_to_starter()
		return
	data = _normalize(inv)
	_sanitize_enemy_loadouts()
	_rebuild_uid_defs()


func _reset_to_starter() -> void:
	var starter: Dictionary = {}
	var parsed: Variant = null
	if FileAccess.file_exists(ITEMS_PATH):
		parsed = JSON.parse_string(FileAccess.get_file_as_string(ITEMS_PATH))
	if typeof(parsed) == TYPE_DICTIONARY:
		starter = (parsed as Dictionary).get("starter", {})
	var raw := _normalize(starter)
	if raw["bag"].is_empty():
		raw = {"next_uid": 1, "bag": [], "loadouts": {}}
	else:
		var max_uid := 0
		for entry: Variant in raw["bag"]:
			max_uid = maxi(max_uid, int((entry as Dictionary).get("uid", 0)))
		raw["next_uid"] = maxi(int(raw.get("next_uid", 1)), max_uid + 1)
	data = raw
	_sanitize_enemy_loadouts()
	_rebuild_uid_defs()


## 敌人不参与背包装配：旧档/starter 若含敌方角色 id 的 loadout，读取时直接剔除；
## 未注入 catalog 时跳过（纯逻辑单测可不带档案源），由 UnitFactory 阵营门禁兜底。
func _sanitize_enemy_loadouts() -> void:
	if catalog == null:
		return
	var chars: Dictionary = catalog.load_characters()
	for cid: Variant in data["loadouts"].keys():
		var def: Dictionary = chars.get(str(cid), {})
		if str(def.get("team_default", "player")) == "enemy":
			data["loadouts"].erase(cid)


static func _normalize(raw: Dictionary) -> Dictionary:
	var bag: Array = []
	for e: Variant in raw.get("bag", []):
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = e
		if not d.has("uid") or not d.has("id"):
			continue
		bag.append({"uid": int(d["uid"]), "id": str(d["id"]), "count": maxi(1, int(d.get("count", 1)))})
	var loadouts := {}
	var src: Variant = raw.get("loadouts", {})
	if typeof(src) == TYPE_DICTIONARY:
		for cid: Variant in (src as Dictionary):
			var arr: Variant = (src as Dictionary)[cid]
			var slots: Array = []
			for i in range(DEFAULT_SLOT_COUNT):
				slots.append(int(arr[i]) if typeof(arr) == TYPE_ARRAY and i < (arr as Array).size() and arr[i] != null else null)
			loadouts[str(cid)] = slots
	return {"next_uid": maxi(1, int(raw.get("next_uid", 1))), "bag": bag, "loadouts": loadouts}


func _rebuild_uid_defs() -> void:
	uid_defs = {}
	for e: Variant in data.get("bag", []):
		var d: Dictionary = e
		var def: Variant = item_defs.get(str(d.get("id", "")), null)
		if def != null:
			uid_defs[int(d["uid"])] = def


## 落盘（只写 progress.inventory，保留其余 progress 键）
func save() -> void:
	var active := _active_saver()
	if active != null:
		active.write_inventory(data)


func _slot_count() -> int:
	return maxi(1, int((rules.get("global", {}) as Dictionary).get("slot_count", DEFAULT_SLOT_COUNT)))


func get_loadout(character_id: String) -> Array:
	var slots: Variant = data["loadouts"].get(character_id, null)
	if typeof(slots) != TYPE_ARRAY:
		var empty: Array = []
		for i in range(_slot_count()):
			empty.append(null)
		return empty
	var out: Array = []
	for i in range(_slot_count()):
		out.append((slots as Array)[i] if i < (slots as Array).size() else null)
	return out


## 生成单位时的上下文：uid->定义 + 该角色三个 uid + grants 开关
func spawn_context(character_id: String) -> Dictionary:
	return {
		"uid_defs": uid_defs.duplicate(),
		"loadout_uids": get_loadout(character_id),
		"enable_grants": bool(rules.get("enable_grants", false)),
	}


func resolve(uid: Variant) -> Dictionary:
	if uid == null:
		return {}
	var instance: Dictionary = {}
	for e: Variant in data.get("bag", []):
		if int((e as Dictionary).get("uid", -1)) == int(uid):
			instance = e
			break
	if instance.is_empty():
		return {}
	var def: Dictionary = item_defs.get(str(instance.get("id", "")), {})
	return {
		"uid": int(instance["uid"]),
		"id": str(instance.get("id", "")),
		"count": int(instance.get("count", 1)),
		"name": str(def.get("name", str(instance.get("id", "")))),
		"desc": str(def.get("desc", "")),
		"category": str(def.get("category", "")),
		"icon_cat": "items",
		"icon_id": str(def.get("icon", "")),
		"equipped_by": uid_owner(int(uid)),
		"effects": def.get("effects", {}),
	}


func uid_owner(uid: int) -> String:
	for cid: Variant in data["loadouts"]:
		var slots: Array = data["loadouts"][cid]
		for s: Variant in slots:
			if s != null and int(s) == uid:
				return str(cid)
	return ""


## 统一校验口：失败返回 {ok:false, reason:"ui.equip.err.*"}，UI 经 TextDB 显示
func can_equip(character_id: String, slot: int, uid: Variant) -> Dictionary:
	if uid == null or not uid_defs.has(int(uid)):
		return EquipRules._fail("ui.equip.err.rule.unknown")
	var owner := uid_owner(int(uid))
	if owner != "" and owner != character_id and not bool(rules.get("auto_unequip_other", true)):
		return EquipRules._fail("ui.equip.err.rule.owner")
	var loadout: Array = []
	for s: Variant in get_loadout(character_id):
		if s == null:
			loadout.append(null)
		else:
			loadout.append(uid_defs.get(int(s), {}))
	var char_class := ""
	if main != null and main.catalog != null:
		var chars: Dictionary = main.catalog.load_characters()
		char_class = str(chars.get(character_id, {}).get("class", ""))
	var progress: Dictionary = {}
	var active := _active_saver()
	if active != null and active.has_method("read_progress_full"):
		progress = active.read_progress_full()
	return EquipRules.check(character_id, slot, uid_defs[int(uid)], rules, progress, char_class, loadout)


func equip(character_id: String, slot: int, uid: Variant) -> bool:
	var check := can_equip(character_id, slot, uid)
	if not bool(check["ok"]):
		return false
	var u := int(uid)
	var owner := uid_owner(u)
	if owner != "" and owner != character_id:
		_set_slot(owner, _slot_of(owner, u), null)
	var slots := get_loadout(character_id)
	slots[slot] = u
	data["loadouts"][character_id] = slots
	save()
	return true


func unequip(character_id: String, slot: int) -> bool:
	var slots := get_loadout(character_id)
	if slot < 0 or slot >= slots.size() or slots[slot] == null:
		return false
	slots[slot] = null
	data["loadouts"][character_id] = slots
	save()
	return true


func _set_slot(character_id: String, slot: int, uid: Variant) -> void:
	if slot < 0:
		return
	var slots := get_loadout(character_id)
	slots[slot] = uid
	data["loadouts"][character_id] = slots


func _slot_of(character_id: String, uid: int) -> int:
	var slots := get_loadout(character_id)
	for i in range(slots.size()):
		if slots[i] != null and int(slots[i]) == uid:
			return i
	return -1


## 背包面板数据；filter = all/weapon/armor/trinket
func build_panel_data(filter := "all", character_id := "", target_slot := -1) -> Dictionary:
	var items: Array = []
	for e: Variant in data.get("bag", []):
		var inst: Dictionary = e
		var item := resolve(int(inst.get("uid", -1)))
		if item.is_empty():
			continue
		if filter != "all" and str(item.get("category", "")) != filter:
			continue
		items.append(item)
	return {
		"items": items,
		"capacity": maxi(items.size(), int(rules.get("global", {}).get("bag_capacity", 18))),
		"character_id": character_id,
		"target_slot": target_slot,
		"slot_count": _slot_count(),
	}


## 通关奖励入库：可堆叠物合并，否则分配新 uid
func add_item(id: String, count := 1) -> int:
	if not item_defs.has(id) or count <= 0:
		return -1
	var limit := maxi(1, int(item_defs[id].get("stack_limit", 1)))
	for e: Variant in data.get("bag", []):
		var inst: Dictionary = e
		if str(inst.get("id", "")) == id and int(inst.get("count", 1)) < limit:
			var add := mini(count, limit - int(inst["count"]))
			inst["count"] = int(inst["count"]) + add
			save()
			return int(inst["uid"])
	var uid := int(data.get("next_uid", 1))
	data["next_uid"] = uid + count
	for i in range(count):
		var left := mini(limit, count - i)
		data["bag"].append({"uid": uid + i, "id": id, "count": left})
	_rebuild_uid_defs()
	save()
	return uid
