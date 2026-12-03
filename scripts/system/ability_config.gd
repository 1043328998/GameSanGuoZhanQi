class_name AbilityConfig
extends RefCounted
## 能力配置唯一加载入口（单源 = res://ability-db/）：天赋/技能/Buff 的读取、
## 枚举清单、生效定义投影（rank 取参）与配置校验。编辑器面板、Kimi 插件与本类共用同一份数据；
## 规范文档 = docs/能力配置规范.md（枚举清单的唯一权威文本）。
## 纯 I/O + 解析 + 纯函数，不持有游戏状态；缺文件仅 push_warning——
## 调用方拿不到条目按「未配置」处理，不中断游戏。
## 字段分层：params = 扁平标量（策划表单常调），gameplay = 战斗结构（effects/ranks/modifiers），
## 结算一律经 effective() 取「rank 生效定义」，禁止散装读参。

const DB_DIR := "res://ability-db"
const TYPE_FILES := {"talent": "talents.json", "skill": "skills.json", "buff": "buffs.json"}

# ---- 枚举清单（增删 = 注册表实现 + 规范文档 + 本清单三处同步；配置错名加载即报错）----
const ABILITY_TYPES := ["no_move_atk", "charge", "charge_per_step", "anti_cavalry", "re_action", "bonus_move",
	"full_hp_skill_dmg", "debuff_bonus", "end_action_heal",
	"evil_genius", "exotic_arrow", "post_skill_heal", "kill_re_action", "swap_position", "ignore_def",
	"counter_up", "charge_heal", "ally_defense", "counter_strike", "overawe"]  # summon_full_mp 2026-11-29 随协防召唤退役移除
const TRIGGER_FUNCS := ["guard", "followup_damage", "followup_lowest", "splash_damage", "knockback"]
const SKILL_FUNCS := ["damage", "aoe_damage", "heal", "aoe_heal", "apply_buff", "shield", "knockback", "breakthrough",
	"swap", "dash_strike", "def_plus_strike"]
const PASSIVE_KINDS := ["stat_boost", "mp_regen"]
const TARGETS := ["unit_enemy", "unit_ally", "unit_any", "cell_ground", "unit_enemy_cell", "self", "cell_empty"]
const AREAS := ["cross", "ring", "diamond", "line", "line_wide"]
const STACK_MODES := ["replace", "refresh", "stack"]
const MOD_STATS := ["atk", "def", "move"]  # technique 已随暴击体系移除（2026-11-20）
const MOD_OPS := ["add", "mul"]
const BUFF_TO := ["self", "target", "aoe_victims"]
const STATUS_SET := ["draft", "enabled", "disabled"]

var talents := {}   # 天赋 id -> 仓库条目（params + gameplay 分层）
var skills := {}    # 技能 id -> 仓库条目
var buffs := {}     # buff id -> 仓库条目


## 装载全部三类配置；enabled_only=true 时只收 status="enabled" 的条目（跳过草稿/禁用）
func load_all(enabled_only := false) -> void:
	talents = _load_type("talent", enabled_only)
	skills = _load_type("skill", enabled_only)
	buffs = _load_type("buff", enabled_only)


func _load_type(type: String, enabled_only: bool) -> Dictionary:
	var path: String = DB_DIR.path_join(TYPE_FILES[type])
	var result := {}
	if not FileAccess.file_exists(path):
		push_warning("能力配置不存在: " + path)
		return result
	var f := FileAccess.open(path, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_ARRAY:
		push_warning("能力配置解析失败: " + path)
		return result
	for item: Variant in data:
		if typeof(item) != TYPE_DICTIONARY or not item.has("id"):
			continue
		if enabled_only and item.get("status", "") != "enabled":
			continue
		result[str(item["id"])] = item
	return result


## 通用查询：type ∈ talent/skill/buff，找不到返回空字典
func get_entry(type: String, id: String) -> Dictionary:
	return _table(type).get(id, {})


func has(type: String, id: String) -> bool:
	return _table(type).has(id)


## 通用参数读取：params 键缺失返回 default（默认 null）
func get_param(type: String, id: String, key: String, default: Variant = null) -> Variant:
	var d := get_entry(type, id)
	return (d.get("params", {}) as Dictionary).get(key, default)


func get_talent(id: String) -> Dictionary:
	return talents.get(id, {})


func get_skill(id: String) -> Dictionary:
	return skills.get(id, {})


func get_buff(id: String) -> Dictionary:
	return buffs.get(id, {})


func _table(type: String) -> Dictionary:
	match type:
		"talent":
			return talents
		"buff":
			return buffs
		_:
			return skills


# ---- 生效定义投影与校验 ----

## 天赋 rank 生效定义：params(标量基底) ← gameplay(type/effects/结构字段) ← ranks[rank-1] 档位覆盖
## （档位标量覆盖同名、档位 effects 整组替换、rank 超界钳末档；无 ranks = 恒定 rank 1）。
## 纯函数不污染仓库条目；结算/预估/AI/面板统一经此取参，禁止散装读 params/gameplay。
## 返回值含 name/desc（面板展示用），不含 ranks 表本身。
static func effective(entry: Dictionary, rank := 1) -> Dictionary:
	var out := {}
	for k: Variant in entry.get("params", {}):
		out[k] = entry["params"][k]
	var gp: Dictionary = entry.get("gameplay", {})
	for k: Variant in gp:
		if k != "ranks":
			out[k] = gp[k]
	var ranks: Array = gp.get("ranks", [])
	if not ranks.is_empty():
		var idx := clampi(rank - 1, 0, ranks.size() - 1)
		for k: Variant in (ranks[idx] as Dictionary):
			out[k] = ranks[idx][k]
	out["name"] = entry.get("name", "")
	out["desc"] = entry.get("description", "")
	return out


## 单条配置校验：返回错误信息列表（空 = 通过）。枚举错名在此硬报错（规范 §6）。
static func validate_entry(type: String, e: Dictionary) -> Array:
	var errs: Array = []
	var label := "%s[%s]" % [type, e.get("id", "?")]
	if str(e.get("name", "")) == "":
		errs.append(label + " 缺少 name")
	var st := str(e.get("status", "draft"))
	if not STATUS_SET.has(st):
		errs.append(label + " status 非法: " + st)
	if not (e.get("params", {}) is Dictionary):
		errs.append(label + " params 必须是对象")
	if not (e.get("tags", []) is Array):
		errs.append(label + " tags 必须是数组")
	var gp: Dictionary = e.get("gameplay", {})
	if not (gp is Dictionary):
		return errs + [label + " gameplay 必须是对象"]
	match type:
		"talent":
			var t := str(gp.get("type", ""))
			if t != "" and not ABILITY_TYPES.has(t):
				errs.append(label + " 未知天赋 type '" + t + "'")
			for eff: Variant in gp.get("effects", []):
				if typeof(eff) == TYPE_DICTIONARY and not TRIGGER_FUNCS.has(str(eff.get("func", ""))):
					errs.append(label + " 未知触发效果 func '" + str(eff.get("func", "")) + "'")
			if t == "" and gp.get("effects", []).is_empty() and str(e.get("description", "")) == "":
				errs.append(label + " 天赋既无 type 也无 effects 也无描述（空条目）")
		"skill":
			var stype := str(gp.get("type", "active"))
			if stype == "active":
				if not TARGETS.has(str(e.get("params", {}).get("target", ""))):
					errs.append(label + " 未知 target '" + str(e.get("params", {}).get("target", "")) + "'")
			for eff: Variant in gp.get("effects", []):
				if typeof(eff) != TYPE_DICTIONARY:
					errs.append(label + " effects 含非字典项")
					continue
				var fid := str(eff.get("func", ""))
				if stype == "passive":
					if not PASSIVE_KINDS.has(str(eff.get("kind", ""))):
						errs.append(label + " 未知被动 kind '" + str(eff.get("kind", "")) + "'")
				elif not SKILL_FUNCS.has(fid):
					errs.append(label + " 未注册技能效果 func '" + fid + "'")
				elif ["damage", "aoe_damage", "heal", "aoe_heal"].has(fid) \
						and not eff.has("power") and not eff.has("atk_scale") \
						and str(eff.get("flat_from_caster", "")) == "":
					# 伤害/治疗量化三选一：power 固定值 / atk_scale 攻击系数 / flat_from_caster 取施法者属性值
					errs.append(label + " " + fid + " 缺伤害量化（power / atk_scale / flat_from_caster 至少其一）")
				elif fid == "apply_buff":
					if not eff.has("buff") or not BUFF_TO.has(str(eff.get("to", ""))):
						errs.append(label + " apply_buff 缺参数 buff/to（to ∈ " + ", ".join(BUFF_TO) + "）")
		"buff":
			var p: Dictionary = e.get("params", {})
			if int(p.get("duration", 0)) < 1:
				errs.append(label + " duration 须 ≥ 1")
			if not STACK_MODES.has(str(p.get("stack", "replace"))):
				errs.append(label + " 未知 stack '" + str(p.get("stack", "")) + "'")
			for m: Variant in gp.get("modifiers", []):
				if typeof(m) != TYPE_DICTIONARY:
					errs.append(label + " modifiers 含非字典项")
					continue
				if not MOD_STATS.has(str(m.get("stat", ""))):
					errs.append(label + " 未知 modifier stat '" + str(m.get("stat", "")) + "'")
				if not MOD_OPS.has(str(m.get("op", "add"))):
					errs.append(label + " 未知 modifier op '" + str(m.get("op", "")) + "'")
	return errs


## 全量校验：返回 {talent|skill|buff: [错误…]}（空数组 = 该类通过）。
## 加载时调用——有错 push_error 逐条列出（不静默跳过），但仍返回已加载数据供调试。
func validate_all() -> Dictionary:
	var out := {"talent": [], "skill": [], "buff": []}
	for t in TYPE_FILES:
		for id: String in _table(t):
			out[t] += validate_entry(t, _table(t)[id])
	return out
