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
##
## 分层格式（场景/关卡分离，2026-11-15）：关卡含 "scenes" 字段（场景 JSON 路径有序列表）时，
## 惰性取第 0 场（当前战斗场景），把场景的 grid_width/grid_height/cell_size/background/terrains
## 合并进关卡数据——场景 = 格子地貌/棋盘几何/美术底图唯一真相源，关卡层不做格级覆盖；
## units 只保留 scene 下标缺失或 == 0 的单位（缺省 = 首场，坐标相对所属场景格子）；
## deploy.slots 同口径过滤；camera（初始视角中心）为关卡级字段直通。
## 旧内联格式（无 scenes 字段）原样直通，terrains/background 仍在关卡文件内。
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
	return _resolve_scenes(data, path)


## 场景引用解析（分层关卡格式）：见 load_level 头注释。无 scenes/空列表 = 旧格式直通
func _resolve_scenes(data: Dictionary, level_path: String) -> Dictionary:
	var scenes: Variant = data.get("scenes", [])
	if typeof(scenes) != TYPE_ARRAY or scenes.is_empty():
		return {"data": data}
	var scene_path := str(scenes[0])
	if not FileAccess.file_exists(scene_path):
		push_error("场景文件不存在: " + scene_path + "（关卡 " + level_path + " 引用）")
		return {"error": "场景文件不存在:\n" + scene_path}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(scene_path))
	if parsed == null or typeof(parsed) != TYPE_DICTIONARY:
		push_error("场景 JSON 解析失败: " + scene_path)
		return {"error": "场景 JSON 解析失败，\n请检查 " + scene_path + " 格式"}
	var scene: Dictionary = parsed
	# 场景层字段合并：场景是真相源，直接覆盖（关卡文件里同名字段视为过期数据）
	for field: String in ["grid_width", "grid_height", "cell_size", "background", "terrains"]:
		if scene.has(field):
			data[field] = scene[field]
	# 单位按当前场景过滤（scene 下标缺省 0 = 首场；JSON 读回数字为 float，int() 归一）
	var filtered: Array = []
	for u: Variant in data.get("units", []):
		if typeof(u) == TYPE_DICTIONARY and int(u.get("scene", 0)) == 0:
			filtered.append(u)
	data["units"] = filtered
	# 布阵槽位同口径过滤（camera 为关卡级字段直通，不随场景过滤）
	if typeof(data.get("deploy")) == TYPE_DICTIONARY:
		var dep: Dictionary = data["deploy"]
		if typeof(dep.get("slots")) == TYPE_ARRAY:
			var fslots: Array = []
			for s: Variant in dep["slots"]:
				if typeof(s) == TYPE_DICTIONARY and int(s.get("scene", 0)) == 0:
					fslots.append(s)
			dep["slots"] = fslots
	return {"data": data}


# 战役配置缺失/损坏/空主线时的保底单关（Map1001/level02 已下线 2026-11-28，改钉 Battle0001）
const FALLBACK_LEVELS: Array = ["res://data/levels/Battle0001.json"]


## 读取战役配置并展平为主线关卡路径有序列表（阶段 5a 语义；v2 章节化 2026-11-21 兼容）：
## v1（扁平 levels）与 v2（chapters[].levels）统一经 load_campaign_model 归一后取主线章节节点顺序；
## 外传 extras / 变体 variants 不进自动推进链（外传条件解锁、变体依附主关，选关界面二期挂接）。
## 文件缺失/解析失败/主线为空 = 保底列表（push_error + 行为同 v1 时代）
func load_campaign(path := CAMPAIGN_PATH) -> Array:
	var model := load_campaign_model(path)
	var levels: Array = []
	for ch: Dictionary in model.get("chapters", []):
		for node: Dictionary in ch.get("nodes", []):
			levels.append(str(node.get("path", "")))
	if levels.is_empty():
		push_error("战役配置 levels 为空: " + path)
		return FALLBACK_LEVELS.duplicate()
	return levels


## 战役模型归一（v2 章节化，2026-11-21）：
## {version, chapters: [{id, name_key, nodes: [{path, rewards}]}],
##  extras: [{path, unlock, rewards}], variants: {进度键: {id, name_key, overrides, rewards}}}
## 节点元素兼容字符串（裸路径）/对象（{path, rewards}）两种写法——v1 字符串数组读取直通；
## v1 扁平 levels = 单隐式章（id="main"）；解析失败/无 chapters = 保底单关模型。
## rewards 归一 = {"first_clear": [...], "repeat": [...]}（缺省/脏数据 = 两档空数组）；
## 节点 path 为空 = 配置错，告警并跳过（不进推进链）。
func load_campaign_model(path := CAMPAIGN_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_error("战役配置不存在: " + path)
		return _fallback_campaign_model()
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("战役配置解析失败: " + path)
		return _fallback_campaign_model()
	var d: Dictionary = data
	if not d.has("chapters"):
		# v1 扁平格式（无 chapters，无论有没有 version 字段）
		return _norm_campaign_v1(d)
	return _norm_campaign_v2(d)


## 保底模型：单隐式章 + 保底关（与 load_campaign 的错误回退同口径）
func _fallback_campaign_model() -> Dictionary:
	return {"version": 1, "chapters": [{"id": "main", "name_key": "",
		"nodes": [{"path": str(FALLBACK_LEVELS[0]), "rewards": _norm_rewards({})}]}],
		"extras": [], "variants": {}}


## v1 扁平 levels → 模型：单隐式章，顺序不变
func _norm_campaign_v1(d: Dictionary) -> Dictionary:
	var nodes: Array = []
	for e: Variant in d.get("levels", []):
		var node := _norm_campaign_node(e)
		if str(node.get("path", "")) != "":
			nodes.append(node)
		else:
			push_warning("campaign v1 levels 含空路径条目，已跳过: " + str(e))
	return {"version": 1, "chapters": [{"id": "main", "name_key": "", "nodes": nodes}],
		"extras": [], "variants": {}}


## v2 章节化 → 模型：chapters（主线，有序=推进链）/ extras（外传，条件解锁）/ variants（挑战变体）
func _norm_campaign_v2(d: Dictionary) -> Dictionary:
	var chapters: Array = []
	for ch: Variant in d.get("chapters", []):
		if typeof(ch) != TYPE_DICTIONARY:
			push_warning("campaign chapters 含非字典条目，已跳过: " + str(ch))
			continue
		var nodes: Array = []
		for e: Variant in (ch as Dictionary).get("levels", []):
			var node := _norm_campaign_node(e)
			if str(node.get("path", "")) != "":
				# 主线节点解锁条件（2026-11-27 星级系统选关界面）：字典条目可带 unlock 段，
				# 缺省 {} = 恒开放（Battle0001~0003 天然全开）；字符串裸路径同缺省
				if typeof(e) == TYPE_DICTIONARY:
					node["unlock"] = (e as Dictionary).get("unlock", {})
					# 地图据点坐标（2026-11-28 地图式选关改版）：map_pos = [x, y] 归一化比例
					# 坐标（相对地图纹理，钳 0~1）；map_unit = 据点代表角色 id（缺省取关卡首个敌方）
					var mp: Variant = (e as Dictionary).get("map_pos", null)
					if mp is Array and (mp as Array).size() >= 2:
						node["map_pos"] = Vector2(clampf(float(mp[0]), 0.0, 1.0),
							clampf(float(mp[1]), 0.0, 1.0))
					var mu := str((e as Dictionary).get("map_unit", ""))
					if mu != "":
						node["map_unit"] = mu
				nodes.append(node)
			else:
				push_warning("campaign 章节 %s 含空路径节点，已跳过: %s" % [str((ch as Dictionary).get("id", "?")), str(e)])
		chapters.append({"id": str((ch as Dictionary).get("id", "ch%d" % (chapters.size() + 1))),
			"name_key": str((ch as Dictionary).get("name_key", "")),
			"nodes": nodes})
	var extras: Array = []
	for e: Variant in d.get("extras", []):
		if typeof(e) != TYPE_DICTIONARY:
			push_warning("campaign extras 含非字典条目，已跳过: " + str(e))
			continue
		var node := _norm_campaign_node(e)
		if str(node.get("path", "")) == "":
			push_warning("campaign extras 含空路径节点，已跳过: " + str(e))
			continue
		node["unlock"] = (e as Dictionary).get("unlock", {})
		extras.append(node)
	var variants := {}
	var raw_variants: Variant = d.get("variants", {})
	if typeof(raw_variants) == TYPE_DICTIONARY:
		for key: Variant in (raw_variants as Dictionary):
			var vv: Variant = (raw_variants as Dictionary)[key]
			if typeof(vv) != TYPE_DICTIONARY:
				push_warning("campaign variants[%s] 非字典，已跳过" % str(key))
				continue
			variants[str(key)] = {
				"id": str((vv as Dictionary).get("id", "")),
				"name_key": str((vv as Dictionary).get("name_key", "")),
				"overrides": (vv as Dictionary).get("overrides", {}),
				"rewards": _norm_rewards((vv as Dictionary).get("rewards", {})),
			}
	return {"version": 2, "chapters": chapters, "extras": extras, "variants": variants}


## 战役节点归一：字符串 = 裸路径；字典 = {path, rewards}；其余 = 空路径（调用方跳过）
func _norm_campaign_node(v: Variant) -> Dictionary:
	if typeof(v) == TYPE_STRING:
		return {"path": str(v), "rewards": _norm_rewards({})}
	if typeof(v) == TYPE_DICTIONARY:
		return {"path": str((v as Dictionary).get("path", "")),
			"rewards": _norm_rewards((v as Dictionary).get("rewards", {}))}
	return {"path": "", "rewards": _norm_rewards({})}


## 关卡节点是否解锁（2026-11-27 选关界面）：unlock.clear_all 列出的关卡全部通关才开放；
## 无 unlock / 非字典 / clear_all 非数组 = 恒开放（主线前三关缺省全开口径）。
## cleared = progress.cleared_levels（关卡路径数组）。
static func is_node_unlocked(node: Dictionary, cleared: Array) -> bool:
	var u: Variant = node.get("unlock", {})
	if typeof(u) != TYPE_DICTIONARY:
		return true
	var need: Variant = (u as Dictionary).get("clear_all", [])
	if typeof(need) != TYPE_ARRAY:
		return true
	for p: Variant in (need as Array):
		if not cleared.has(str(p)):
			return false
	return true


## 节点地图坐标（2026-11-28 地图式选关改版）：map_pos = 归一化比例坐标（相对地图纹理）；
## 缺省按节点序横向均分（0.15~0.85 带，纵向居中）——旧配置（无 map_pos）不炸。
static func node_map_pos(node: Dictionary, index: int, count: int) -> Vector2:
	var p: Variant = node.get("map_pos", null)
	if p is Vector2:
		return p
	var x := 0.5 if count <= 1 else 0.15 + 0.7 * float(index) / float(count - 1)
	return Vector2(x, 0.5)


## 奖励定义归一：{"first_clear": [...], "repeat": [...]}；条目清洗为 {type, id, n}（type/id 强制字符串）
func _norm_rewards(v: Variant) -> Dictionary:
	var out := {"first_clear": [], "repeat": []}
	if typeof(v) != TYPE_DICTIONARY:
		return out
	for slot: String in ["first_clear", "repeat"]:
		var raw: Variant = (v as Dictionary).get(slot, [])
		if typeof(raw) != TYPE_ARRAY:
			continue
		for item: Variant in (raw as Array):
			if typeof(item) != TYPE_DICTIONARY:
				push_warning("rewards.%s 含非字典条目，已跳过: %s" % [slot, str(item)])
				continue
			var id := str((item as Dictionary).get("id", ""))
			var type := str((item as Dictionary).get("type", ""))
			if type == "" or id == "":
				push_warning("rewards.%s 条目缺 type/id，已跳过: %s" % [slot, str(item)])
				continue
			out[slot].append({"type": type, "id": id,
				"n": maxi(1, int((item as Dictionary).get("n", 1)))})
	return out


## 查战役节点奖励（2026-11-21）：进度键 = 关卡路径，变体 = "路径#变体id"；
## 主线章节 → 外传 → 变体依次查，返回归一 rewards（查不到 = 两档空数组，大部分节点无奖励）。
## 每局胜利结算只调一次，直读文件不加缓存（CatalogDB 无状态纪律）；
## path 缺省真实战役配置；测试可传 fixture 路径（纪律 #29：输入钉死）
func load_rewards(progress_key: String, path := CAMPAIGN_PATH) -> Dictionary:
	var model := load_campaign_model(path)
	for ch: Dictionary in model.get("chapters", []):
		for node: Dictionary in ch.get("nodes", []):
			if str(node.get("path", "")) == progress_key:
				return node.get("rewards", _norm_rewards({}))
	for node: Dictionary in model.get("extras", []):
		if str(node.get("path", "")) == progress_key:
			return node.get("rewards", _norm_rewards({}))
	var variants: Dictionary = model.get("variants", {})
	if variants.has(progress_key):
		return (variants[progress_key] as Dictionary).get("rewards", _norm_rewards({}))
	return _norm_rewards({})


## 战役选关（阶段 5a）：debug_override 非空为调试覆盖直接用；
## 否则选 cleared 之外的第一关，全部通关则回第一关（all_cleared=true，提示文案由调用方追加）。
## path 缺省真实战役配置；测试可传 fixture 路径（纪律 #29：输入钉死）
func pick_level_path(debug_override: String, cleared: Array, path := CAMPAIGN_PATH) -> Dictionary:
	if debug_override != "":
		return {"path": debug_override, "all_cleared": false}
	var levels := load_campaign(path)
	for p: String in levels:
		if not cleared.has(p):
			return {"path": p, "all_cleared": false}
	return {"path": levels[0], "all_cleared": true}
