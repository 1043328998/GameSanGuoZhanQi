class_name Equipment
extends RefCounted
## 装备数值纯规则（无渲染、无 UI 依赖）：生成时应用一次、战中换装从 equip_base 重算、面板预览同口径。
## 硬纪律：绝不在当前最终值上「减旧加新」——钳制与满血截断会累积漂移；一切以应用装备前的基础值为准。
##
## uid_defs 参数统一为 {uid: 物品定义字典}（由 InventorySystem 组装），本类不读存档、不查 UI。

const STAT_KEYS: Array[String] = [
	"atk", "def", "move", "range", "max_hp", "max_mp", "hp_regen", "mp_regen"
]
const PCT_KEYS: Array[String] = ["atk_pct", "def_pct"]  # 本期无配置，接口预留


## 应用装备前拍基础值快照（生成分支调用一次；此后不被装备改动污染）
static func capture_base(u: Unit) -> Dictionary:
	var base := {}
	for k: String in STAT_KEYS:
		base[k] = int(u.get(k))
	base["skills_base"] = (u.skills as Array).duplicate()
	base["passives_base"] = (u.passives as Dictionary).duplicate()
	return base


## 合并多个 uid 的装备加成：先加算白名单键，再算预留 pct 键（pct 以百分比整数表示，如 10 = +10%）
static func normalize_mods(uids: Array, uid_defs: Dictionary) -> Dictionary:
	var mods := {}
	for k: String in STAT_KEYS:
		mods[k] = 0
	for k: String in PCT_KEYS:
		mods[k] = 0
	for uid: Variant in uids:
		if uid == null:
			continue
		var def: Variant = uid_defs.get(uid, {})
		if typeof(def) != TYPE_DICTIONARY:
			continue
		var effects: Variant = (def as Dictionary).get("effects", {})
		if typeof(effects) != TYPE_DICTIONARY:
			continue
		for k: Variant in (effects as Dictionary):
			var key := str(k)
			if mods.has(key):
				mods[key] += int((effects as Dictionary)[k])
	return mods


## 从基础值 + mods 推导最终属性（纯函数；预览与 apply/reapply 共用）
static func preview(base: Dictionary, mods: Dictionary) -> Dictionary:
	var out := {}
	for k: String in STAT_KEYS:
		var v := int(base.get(k, 0)) + int(mods.get(k, 0))
		if mods.has(k + "_pct"):
			v = int(round(float(v) * (1.0 + float(mods.get(k + "_pct", 0)) / 100.0)))
		out[k] = v
	out["max_hp"] = maxi(1, int(out["max_hp"]))
	out["max_mp"] = maxi(0, int(out["max_mp"]))
	out["move"] = maxi(0, int(out["move"]))
	out["range"] = maxi(1, int(out["range"]))
	return out


## 单位新生成分支调用一次：写属性 + 同步当前 hp/mp 的增量
static func apply(u: Unit, mods: Dictionary) -> void:
	var base := capture_base(u)
	u.equip_base = base  # 快照在此唯一落账：后续换装一律从此处重算，绝不从当前最终值反推
	var stats := preview(base, mods)
	_write_stats(u, stats, int(u.max_hp), int(u.max_mp))


## 战中换装：从 equip_base 重算旧装→新装，不依赖当前最终值
static func reapply(u: Unit, old_uids: Array, new_uids: Array, uid_defs: Dictionary) -> void:
	var base: Dictionary = u.equip_base
	if base.is_empty():
		# 无快照兜底（旧档 / 未带 loadout 生成的单位）：此刻尚未穿上旧装，当前值即基准。
		# 必须写回 u.equip_base——否则下一轮再以"已加成后的当前值"为基准，反复穿脱逐轮叠加。
		base = capture_base(u)
		u.equip_base = base
	var old_mods := normalize_mods(old_uids, uid_defs)
	var new_mods := normalize_mods(new_uids, uid_defs)
	# pct 键的基准是基础值，直接替换而非叠加：从 base 分别推导两套最终值即可
	var old_stats := preview(base, old_mods)
	var stats := preview(base, new_mods)
	_write_stats(u, stats, int(old_stats["max_hp"]), int(old_stats["max_mp"]))


static func _write_stats(u: Unit, stats: Dictionary, old_max_hp: int, old_max_mp: int) -> void:
	u.atk = int(stats["atk"])
	u.def = int(stats["def"])
	u.move = int(stats["move"])
	u.range = int(stats["range"])
	u.hp_regen = int(stats["hp_regen"])
	u.mp_regen = int(stats["mp_regen"])
	u.max_hp = int(stats["max_hp"])
	u.hp = clampi(u.hp + (u.max_hp - old_max_hp), 1, u.max_hp)
	u.max_mp = int(stats["max_mp"])
	u.mp = clampi(u.mp + (u.max_mp - old_max_mp), 0, u.max_mp)


## 装备给技能/被动的接口预留：本期 enable_grants=false 恒返回空，M4 打开开关即生效。
## 返回的 passives/skills 与 unit 同口径（{id: rank} / [id,...]）。
static func collect_grants(uids: Array, uid_defs: Dictionary, enabled: bool) -> Dictionary:
	var out := {"passives": {}, "skills": []}
	if not enabled:
		return out
	for uid: Variant in uids:
		if uid == null:
			continue
		var def: Variant = uid_defs.get(uid, {})
		if typeof(def) != TYPE_DICTIONARY:
			continue
		var grants: Variant = (def as Dictionary).get("grants", {})
		if typeof(grants) != TYPE_DICTIONARY:
			continue
		var ps: Variant = (grants as Dictionary).get("passives", {})
		if typeof(ps) == TYPE_DICTIONARY:
			for pid: Variant in (ps as Dictionary):
				out["passives"][str(pid)] = maxi(1, int((ps as Dictionary)[pid]))
		for sid: Variant in (grants as Dictionary).get("skills", []):
			var id := str(sid)
			if not out["skills"].has(id):
				out["skills"].append(id)
	return out
