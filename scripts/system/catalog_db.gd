class_name CatalogDB
extends RefCounted
## 数据目录加载（2026-10-29 评估后重构，从 main.gd 纯搬出，行为零变化）：
## 技能/职业/AI 性格/战役/关卡 JSON 的读取与解析 + 战役选关。
## 纯 I/O + 解析，不持有游戏状态；解析失败策略与迁移前完全一致：
## 技能 push_error、职业/AI 性格缺文件仅 push_warning、战役回退保底列表、关卡失败返回 error 文本。

const SKILLS_PATH := "res://data/skills.json"
const BUFFS_PATH := "res://data/buffs.json"  # buff 目录（阶段 B）
const CLASSES_PATH := "res://data/classes.json"
const ABILITIES_PATH := "res://data/abilities.json"  # 兵种专属能力目录（兵种职业设定 v2）
const TALENTS_PATH := "res://data/talents.json"  # 可解锁天赋目录（等级成长 level_kit 引用）
const AI_PROFILES_PATH := "res://data/ai_profiles.json"  # AI 性格目录（阶段 6）
const CAMPAIGN_PATH := "res://data/campaign.json"


## 读取技能 JSON（数组格式；主动技含 id/name/target/range/cooldown/mp_cost/effects，被动技含 effects）
## 解析为 id -> 定义 字典；失败返回空字典（push_error）
func load_skills() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(SKILLS_PATH):
		push_error("技能文件不存在: " + SKILLS_PATH)
		return result
	var f := FileAccess.open(SKILLS_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_ARRAY:
		push_error("技能 JSON 解析失败: " + SKILLS_PATH)
		return result
	for item: Variant in data:
		if typeof(item) == TYPE_DICTIONARY and item.has("id"):
			result[item["id"]] = item
	return result


## 读取 buff JSON（数组格式，每项含 id/name/duration/stack/modifiers）
## 解析为 id -> 定义 字典；失败返回空字典（push_error，与 load_skills 同策略）
func load_buffs() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(BUFFS_PATH):
		push_error("buff 文件不存在: " + BUFFS_PATH)
		return result
	var f := FileAccess.open(BUFFS_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_ARRAY:
		push_error("buff JSON 解析失败: " + BUFFS_PATH)
		return result
	for item: Variant in data:
		if typeof(item) == TYPE_DICTIONARY and item.has("id"):
			result[item["id"]] = item
	return result


## 读取职业 JSON（数组格式，每项含 id/name/base/growth/default_skills）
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


## 读取兵种专属能力目录（兵种职业设定 v2；对象格式 { class_id: 能力定义 }）
## 缺文件/解析失败仅 push_warning：单位只是没有能力加成，不影响战斗
func load_abilities() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(ABILITIES_PATH):
		push_warning("能力文件不存在，兵种专属能力不生效: " + ABILITIES_PATH)
		return result
	var f := FileAccess.open(ABILITIES_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("能力 JSON 解析失败: " + ABILITIES_PATH)
		return result
	for cid: Variant in data:
		# "_" 前缀 = 元信息键（如 "_comment" 表说明），跳过不进能力目录
		if str(cid).begins_with("_"):
			continue
		if typeof(data[cid]) == TYPE_DICTIONARY:
			result[str(cid)] = data[cid]
	return result


## 读取可解锁天赋目录（对象格式 { talent_id: 定义 }， "_" 前缀 = 元信息键跳过；
## 条目载体两种：type = 条件/行动类走 ability_resolver 分支，effects = 触发类走表驱动注册表）
## 缺文件/解析失败仅 push_warning：单位只是没有解锁天赋加成，不影响战斗
func load_talents() -> Dictionary:
	var result := {}
	if not FileAccess.file_exists(TALENTS_PATH):
		push_warning("天赋文件不存在，等级成长天赋不生效: " + TALENTS_PATH)
		return result
	var f := FileAccess.open(TALENTS_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("天赋 JSON 解析失败: " + TALENTS_PATH)
		return result
	for tid: Variant in data:
		if str(tid).begins_with("_"):
			continue
		if typeof(data[tid]) == TYPE_DICTIONARY:
			result[str(tid)] = data[tid]
	return result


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
		return ["res://levels/level_01.json"]
	var f := FileAccess.open(CAMPAIGN_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("战役配置解析失败: " + CAMPAIGN_PATH)
		return ["res://levels/level_01.json"]
	var levels: Array = []
	for p: Variant in data.get("levels", []):
		levels.append(str(p))
	if levels.is_empty():
		push_error("战役配置 levels 为空: " + CAMPAIGN_PATH)
		return ["res://levels/level_01.json"]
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
