class_name CatalogDB
extends RefCounted
## 数据目录加载（2026-10-29 从 main.gd 纯搬出；2026-11-07 单源改造）：
## 技能/Buff/天赋 = ability-db 仓库（经 AbilityConfig，params+gameplay 分层 schema）；
## 职业/AI 性格/战役/关卡 JSON 仍在 data/ 原样读取。
## 纯 I/O + 解析，不持有游戏状态；解析失败策略：
## 技能 push_error、职业/AI 性格缺文件仅 push_warning、战役回退保底列表、关卡失败返回 error 文本。

const CLASSES_PATH := "res://data/classes.json"
const AI_PROFILES_PATH := "res://data/ai_profiles.json"  # AI 性格目录（阶段 6）
const CAMPAIGN_PATH := "res://data/campaign.json"


## 读取技能目录（ability-db/skills.json，params+gameplay 分层）→ id -> 定义
## 文件缺失/解析失败返回空字典（push_error）
func load_skills() -> Dictionary:
	return _load_ability_db("skill", true)


## 读取 buff 目录（ability-db/buffs.json，params+gameplay 分层）→ id -> 定义
func load_buffs() -> Dictionary:
	return _load_ability_db("buff", true)


## 读取天赋目录（ability-db/talents.json，含可解锁天赋与兵种绑定天赋）→ id -> 定义
## 缺文件/解析失败仅 push_warning：单位只是没有天赋加成，不影响战斗
func load_talents() -> Dictionary:
	return _load_ability_db("talent", false)


## ability-db 统一装载：hard_err=true 用 push_error（技能），否则 push_warning（天赋/buff）
func _load_ability_db(type: String, hard_err: bool) -> Dictionary:
	var cfg := AbilityConfig.new()
	cfg.load_all()
	var table: Dictionary = {"skill": cfg.skills, "buff": cfg.buffs, "talent": cfg.talents}[type]
	var errs: Array = cfg.validate_all()[type]
	for e: String in errs:
		if hard_err:
			push_error("能力配置错误: " + e)
		else:
			push_warning("能力配置错误: " + e)
	return table


## 读取职业 JSON（数组格式，每项含 id/name/base/growth/effects）
## 2026-11-08 成长线改造后兵种为纯底层规则：不再携带 default_skills/talents/level_kit
## （技能/天赋归角色表 characters.json，等级成长归 growth.json）；effects = 触发类职业规则挂载点
## stat(等级L) = round(base + growth × (L-1))；缺文件仅警告（职业制单位退回显式数值）
func load_classes() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(CLASSES_PATH):
		push_warning("职业文件不存在，职业制单位将退回显式数值: " + CLASSES_PATH)
		return result
	var f := FileAccess.open(CLASSES_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_ARRAY:
		push_error("职业 JSON 解析失败: " + CLASSES_PATH)
		return result
	for item: Variant in data:
		if typeof(item) == TYPE_DICTIONARY and item.has("id"):
			result[item["id"]] = item
	return result


const CHARACTERS_PATH := "res://data/characters.json"   # 角色档案（角色编辑器唯一数据源，schema v2）
const GROWTH_PATH := "res://data/growth.json"           # 成长曲线（跨角色共享，角色经 growth 字段引用）


## 读取角色档案 → 角色 id -> 档案字典；缺文件/解析失败仅警告（关卡引用按内联配置生成）
func load_characters() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(CHARACTERS_PATH):
		push_warning("角色档案不存在: " + CHARACTERS_PATH)
		return result
	var data = JSON.parse_string(FileAccess.get_file_as_string(CHARACTERS_PATH))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("角色档案解析失败: " + CHARACTERS_PATH)
		return result
	for item: Variant in (data as Dictionary).get("characters", []):
		if typeof(item) == TYPE_DICTIONARY and item.has("id"):
			result[str(item["id"])] = item
	return result


## 读取成长曲线 → 曲线 id -> 定义；缺文件/解析失败仅警告（按无成长处理）
func load_growth() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(GROWTH_PATH):
		push_warning("成长曲线表不存在: " + GROWTH_PATH)
		return result
	var data = JSON.parse_string(FileAccess.get_file_as_string(GROWTH_PATH))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("成长曲线表解析失败: " + GROWTH_PATH)
		return result
	for item: Variant in (data as Dictionary).get("curves", []):
		if typeof(item) == TYPE_DICTIONARY and item.has("id"):
			result[str(item["id"])] = item
	return result


## 校验角色档案引用全部可解析（加载时硬校验，引用悬空 = 报错不静默）：
## class 必须命中 classes.json；skills/talents 必须命中 ability-db 且天赋 enabled；
## growth.lines 必须命中 growth.json 且 active ∈ lines；曲线档位内引用同样校验
func validate_character_refs(talent_defs: Dictionary, skill_defs: Dictionary) -> Array:
	var errs: Array = []
	var class_defs := load_classes()
	var chars := load_characters()
	var growth := load_growth()
	for rid: String in chars:
		var c: Dictionary = chars[rid]
		var who := "角色[%s]" % rid
		if not class_defs.has(str(c.get("class", ""))):
			errs.append("%s 引用未知兵种 '%s'" % [who, str(c.get("class", ""))])
		for sid: Variant in c.get("skills", []):
			if not skill_defs.has(str(sid)):
				errs.append("%s 引用未知技能 '%s'" % [who, str(sid)])
		for tid: Variant in (c.get("talents", {}) as Dictionary):
			_check_talent_ref(errs, who, str(tid), talent_defs)
		var g: Variant = c.get("growth", {})
		if typeof(g) == TYPE_DICTIONARY:
			var lines: Array = g.get("lines", [])
			var active := str(g.get("active", ""))
			for lid: Variant in lines:
				if not growth.has(str(lid)):
					errs.append("%s 引用未知成长线 '%s'" % [who, str(lid)])
			if active != "" and not lines.has(active):
				errs.append("%s growth.active '%s' 不在 lines %s 内" % [who, active, str(lines)])
			if growth.has(active):
				for tier: Variant in (growth[active] as Dictionary).get("tiers", []):
					if typeof(tier) != TYPE_DICTIONARY:
						continue
					for sid: Variant in tier.get("skills", []):
						if not skill_defs.has(str(sid)):
							errs.append("%s 成长线[%s] 引用未知技能 '%s'" % [who, active, str(sid)])
					for t: Variant in tier.get("talents", []):
						var tid := str(t.get("id", "") if t is Dictionary else t)
						if tid != "":
							_check_talent_ref(errs, "%s 成长线[%s]" % [who, active], tid, talent_defs)
	return errs


func _check_talent_ref(errs: Array, who: String, tid: String, talent_defs: Dictionary) -> void:
	if tid == "":
		errs.append("%s 天赋引用缺少 id" % who)
	elif not talent_defs.has(tid):
		errs.append("%s 引用未知天赋 '%s'" % [who, tid])
	elif str(talent_defs[tid].get("status", "")) != "enabled":
		errs.append("%s 引用天赋 '%s' 非 enabled 状态" % [who, tid])


## 读取 AI 性格目录（阶段 6，对象格式：{ 性格id: {权重键: 数值, ...} }）
## 缺文件/解析失败只 push_warning：ai_controller 的 w() 回退阶段 2 硬编码值，行为不变
func load_ai_profiles() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(AI_PROFILES_PATH):
		push_warning("AI 性格文件不存在，评分回退阶段 2 默认值: " + AI_PROFILES_PATH)
		return result
	var f := FileAccess.open(AI_PROFILES_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("AI 性格 JSON 解析失败: " + AI_PROFILES_PATH)
		return result
	for pid: Variant in data:
		if typeof(data[pid]) == TYPE_DICTIONARY:
			result[str(pid)] = data[pid]
	return result


## 读取关卡 JSON。成功返回 {"data": 关卡字典}；
## 失败返回 {"error": 屏幕提示文本}（同时 push_error 详情），调用方负责展示
func load_level(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_error("关卡文件不存在: " + path)
		return {"error": "关卡文件不存在:\n" + path}
	var f := FileAccess.open(path, FileAccess.READ)
	var text := f.get_as_text()
	var data = JSON.parse_string(text)
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("关卡 JSON 解析失败: " + path)
		return {"error": "关卡 JSON 解析失败，\n请检查 " + path + " 格式"}
	return {"data": data}


## 读取战役配置（阶段 5a）：levels 为关卡路径数组；
## 文件缺失/格式错退化为只含第一关的保底列表
func load_campaign() -> Array:
	if not FileAccess.file_exists(CAMPAIGN_PATH):
		push_error("战役配置不存在: " + CAMPAIGN_PATH)
		return ["res://levels/Map1001.json"]
	var f := FileAccess.open(CAMPAIGN_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("战役配置解析失败: " + CAMPAIGN_PATH)
		return ["res://levels/Map1001.json"]
	var levels: Array = []
	for p: Variant in data.get("levels", []):
		levels.append(str(p))
	if levels.is_empty():
		push_error("战役配置 levels 为空: " + CAMPAIGN_PATH)
		return ["res://levels/Map1001.json"]
	return levels


## 战役选关（阶段 5a）：debug_override 非空为调试覆盖直接用；
## 否则选 cleared 之外的第一关，全部通关则回第一关（all_cleared=true，提示文案由调用方追加）
func pick_level_path(debug_override: String, cleared: Array) -> Dictionary:
	if debug_override != "":
		return {"path": debug_override, "all_cleared": false}
	var levels := load_campaign()
	for p: String in levels:
		if not cleared.has(p):
			return {"path": p, "all_cleared": false}
	return {"path": levels[0], "all_cleared": true}
