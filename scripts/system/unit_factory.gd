class_name UnitFactory
extends RefCounted
## 单位生成（2026-10-29 评估后重构，从 main.gd _spawn_unit 纯搬出，行为逐行不变）：
## 出生校验（界内/可通过/无占用，整 footprint）→ 读档直建 or 职业公式 or 显式数值 → 被动叠加 → 定位。
## 只配置 Unit，不进场景树、不入 units 数组——add_child / 入列由调用方负责
## （关卡构建与 GM 临时加角色共用本函数，出生点非法返回 null，调用方决定跳过或提示）。

## 生成单个单位；出生点非法返回 null（内部 push_warning 并附原始 udata）
## buff_defs：读档分支重建单位身上的 buff 实例用（阶段 B）；正常开局传空字典即可
## 按中文职业名反查兵种 id（class_defs 以 id 键控、值为含 "name" 的字典；供读档/悔棋重建兜底）
static func _class_id_by_name(class_defs: Dictionary, cls_name: String) -> String:
	if cls_name == "":
		return ""
	for cid: Variant in class_defs:
		if str(class_defs[cid].get("name", "")) == cls_name:
			return str(cid)
	return ""


static func spawn(udata: Dictionary, board: GridBoard, units: Array[Unit], class_defs: Dictionary, skill_defs: Dictionary, buff_defs: Dictionary, from_save: bool, talent_defs: Dictionary = {}, equip_context: Dictionary = {}) -> Unit:
	# 角色档案展开（character 引用）：档案字段为默认值，关卡同名字段覆盖（team/x/y/level 等），
	# 档案未知的 id 按关卡内联配置生成并告警——与"未知职业退回显式数值"同策略，不阻断开局
	if udata.has("character"):
		udata = expand_character(udata)
	# 敌人默认不装备：关卡若只写 character 引用（team 由档案 team_default=enemy 映射），
	# 展开后再把装配上下文清空，避免旧档里残留的敌方 loadout 给敌人上属性
	if str(udata.get("team", "")) == "enemy":
		equip_context = {}
	var cell := Vector2i(int(udata.get("x", -1)), int(udata.get("y", -1)))
	# 出生校验（Stage 2.6）：整 footprint 必须界内 + 全格可通过 + 不与已建单位重叠，违例跳过
	var usz := clampi(int(udata.get("size", 1)), 1, 3)
	if not Rules.birth_valid(cell, usz, board, units):
		push_warning("出生点非法(界内/可通过/无占用)，已跳过: %s" % str(udata))
		return null
	# 职业制：class 合法时按等级公式算属性，JSON 显式写的字段作为覆盖值优先
	var eff: Dictionary = udata.duplicate()
	var u := Unit.new()
	if from_save:
		# 读档直建分支（Stage 2.4）：存的是最终结算值，setup 建视觉骨架后逐字段覆盖。
		# 不重算职业公式、不叠被动（保存值已含被动加成，再叠会翻倍），
		# 保证"存什么读回什么"严格一致。
		# 注意：setup 会把 max_hp=max(原hp)、max_mp=mp、cooldowns 全置 0、moved 不设，全部必须显式覆盖
		# 2026-11-26 悔棋实证修复：旧档/旧快照的 "class" 存的是中文职业名（cls_name），而类定义/
		# 能力表全按兵种 id 键控——直接回写会让 class_id/sprite_art/tier 静默失效（悔棋后骑兵
		# 贴图缩回 1.0、static 立绘翻成动画、触发类能力查不到类定义 effects）。新档/新快照显式带
		# class_id/dir/sprite_art/tier；此处对缺键按职业名反查类定义兜底补全（懒拷贝，显式键优先）。
		var sdata: Dictionary = udata
		var scls := str(udata.get("class_id", ""))
		if (scls == "" or not class_defs.has(scls)) or not udata.has("tier") or not udata.has("sprite_art"):
			if scls == "" or not class_defs.has(scls):
				# "class" 值按 id 直查优先（旧测试/GM 写英文 id），查不到再按中文职业名反查（真旧存档口径）
				var raw_cls := str(udata.get("class", ""))
				scls = raw_cls if class_defs.has(raw_cls) else _class_id_by_name(class_defs, raw_cls)
			if scls != "" and class_defs.has(scls):
				if sdata == udata:
					sdata = udata.duplicate()
				sdata["class_id"] = scls
				if not sdata.has("tier"):
					sdata["tier"] = str(class_defs[scls].get("tier", "small"))
				if not sdata.has("sprite_art"):
					sdata["sprite_art"] = str(class_defs[scls].get("sprite_art", "auto"))
		var sdef: Dictionary = class_defs.get(scls, {})
		u.setup(sdata, board.cell_size)
		u.max_hp = int(udata.get("max_hp", u.hp))
		u.max_mp = int(udata.get("max_mp", u.mp))
		u.hp = int(udata.get("hp", u.max_hp))
		u.shield = mini(int(udata.get("shield", 0)), u.max_hp)  # 护盾（旧档无此字段缺省 0；超气血上限 100% 的旧值钳到顶）
		u.mp = int(udata.get("mp", u.max_mp))
		# 固定回蓝还原：旧档无此字段时按职业定义兜底（策士系 2，其余 1）
		var saved_regen := int(udata.get("mp_regen", -1))
		if saved_regen >= 0:
			u.mp_regen = saved_regen
		elif not sdef.is_empty():
			u.mp_regen = int(sdef.get("base", {}).get("mp_regen", 1))
		u.atk = int(udata.get("atk", u.atk))
		u.def = int(udata.get("def", u.def))
		u.move = int(udata.get("move", u.move))
		u.range = int(udata.get("range", u.range))
		# 射程形状：存档显式值 > 职业定义（按 id 或职业名反查）> setup 缺省（旧档无此字段，由职业定义兜底还原）
		var saved_pattern := str(udata.get("range_pattern", ""))
		if saved_pattern == "" and not sdef.is_empty():
			saved_pattern = str(sdef.get("range_pattern", ""))
		if saved_pattern != "":
			u.range_pattern = Rules.norm_range_pattern(saved_pattern)
		u.level = int(udata.get("level", 1))
		u.cls_name = str(udata.get("class", ""))
		u.class_id = str(sdata.get("class_id", udata.get("class", "")))  # 能力表 key 一并还原（显式 class_id > 旧档中文职业名兜底；反骑/触发类能力查找依赖此键）
		u.character_id = str(udata.get("character", ""))  # 角色档案引用还原（v3 起存档写入；旧档为空）
		u.sprite_id = str(udata["sprite_id"])  # 贴图基名一并存档还原（读档后朝向贴图不丢；v1 旧档缺省在迁移钩子补 ""，见 save_system.gd）
		# 立绘模式：存档/快照显式值 > 类定义（按 id 或职业名反查）> 缺省 auto
		u.sprite_art = str(sdata.get("sprite_art", sdef.get("sprite_art", "auto")))
		u.size = clampi(int(udata["size"]), 1, 3)  # 体型（v1 旧档缺省在迁移钩子补 1）
		u.moved = bool(udata.get("moved", false))
		u.mp_regen_bonus = int(udata.get("mp_regen_bonus", 0))
		# 生命恢复还原：存档显式值 > 职业定义兜底（同 mp_regen 口径）——旧档/旧快照无此字段时
		# 直接给 0 会让老单位永远不触发恢复（2026-11-28 实报修复：按职业 base.hp_regen 还原）
		var saved_hpr := int(udata.get("hp_regen", -1))
		if saved_hpr >= 0:
			u.hp_regen = saved_hpr
		elif not sdef.is_empty():
			u.hp_regen = int(sdef.get("base", {}).get("hp_regen", 0))
		# 英雄天赋支撑字段还原（2026-11-14；旧档无这些字段 = 出厂默认值，向后兼容）
		u.evil_genius_stacks = int(udata.get("evil_genius_stacks", 0))
		u.death_save_used = bool(udata.get("death_save_used", false))
		u.raid_cooldown = int(udata.get("raid_cooldown", 0))
		u.skills = []
		u.cooldowns = {}
		u.talents = {}
		for sid: Variant in udata.get("skills", []):
			u.skills.append(str(sid))
		# 天赋还原：v2 存 {id: rank} 字典；旧档数组（[id,...]）兼容为 rank 1
		var tdata: Variant = udata.get("talents", {})
		if typeof(tdata) == TYPE_DICTIONARY:
			for tid: Variant in tdata:
				u.talents[str(tid)] = maxi(1, int(tdata[tid]))
		else:
			for tid: Variant in tdata:
				u.talents[str(tid)] = 1
		# 被动技能还原（2026-11-21 天赋/被动分归属；旧档无 passives 字段 = 空字典，不 bump 存档版本）：
		# 与天赋同一 {id: rank} 字典口径（数组兼容 rank 1 同样受理）
		u.passives = {}
		var pdata: Variant = udata.get("passives", {})
		if typeof(pdata) == TYPE_DICTIONARY:
			for pid: Variant in pdata:
				u.passives[str(pid)] = maxi(1, int(pdata[pid]))
		else:
			for pid: Variant in pdata:
				u.passives[str(pid)] = 1
		# 装备 v8：读档/悔棋只还原引用与基础值快照，绝不重算加成（最终值已在存档里）
		u.equipped = []
		for uid: Variant in udata.get("equipped", []):
			# 空槽以 null 占位（get_loadout 恒长 3），null 不能过 int() 构造器
			u.equipped.append(null if uid == null else int(uid))
		var saved_base: Variant = udata.get("equip_base", {})
		u.equip_base = saved_base.duplicate(true) if typeof(saved_base) == TYPE_DICTIONARY else {}
		for sid: Variant in udata.get("cooldowns", {}):
			u.cooldowns[str(sid)] = int(udata["cooldowns"][sid])
		# buff 还原（阶段 B）：按存档 id 经 buff_defs 重建实例，remaining 取存档值；
		# 未知 buff id（目录已删）跳过——与技能缺失同策略，不阻断读档
		for bd: Variant in udata.get("buffs", []):
			if typeof(bd) != TYPE_DICTIONARY or not buff_defs.has(str(bd.get("buff", ""))):
				continue
			var b := BattleBuff.create(buff_defs[str(bd.get("buff", ""))], str(bd.get("source", "")))
			b.remaining = int(bd.get("remaining", b.remaining))
			b.power = int(bd.get("power", 0))  # DoT 快照值随档保存/还原（旧档无此字段 = 0，DoT 不再触发）
			u.buffs.append(b)
		u.refresh_tint()  # 应用 moved 染色（setup 不处理行动标记）
		u.refresh_shield_bar()  # 读档护盾还原后刷新护盾覆盖段与数值浮签文本（覆盖段起点依赖当前 hp，需显式刷一次）
	elif udata.has("class"):
		var cid := str(udata["class"])
		if class_defs.has(cid):
			var cdef: Dictionary = class_defs[cid]
			var lv := int(udata.get("level", 1))
			var base: Dictionary = cdef.get("base", {})
			var growth: Dictionary = cdef.get("growth", {})
			for key: Variant in base:
				# technique/tec 已随暴击体系移除（2026-11-20）：base 里的旧键跳过，不进入装配
				if str(key) == "tec" or str(key) == "technique":
					continue
				if not eff.has(str(key)):
					eff[str(key)] = int(round(float(base[key]) + float(growth.get(key, 0)) * (lv - 1)))
			# 成长线档位（growth.json 曲线，角色档案 growth.active 指定生效线）
			var kit := collect_growth(eff.get("growth", {}), lv)
			# 技能并集（保序去重）：显式 skills（角色档案/关卡 JSON）> 成长线档位授予
			# ——单位只写 character 引用即自动获得全套配置；显式与档位同 id 不重复装
			var merged: Array = []
			for sid: Variant in eff.get("skills", []):
				if not merged.has(str(sid)):
					merged.append(str(sid))
			for sid: Variant in kit["skills"]:
				if not merged.has(sid):
					merged.append(sid)
			if not merged.is_empty():
				eff["skills"] = merged
			u.cls_name = str(cdef.get("name", cid))
			u.level = lv
			u.class_id = cid  # 能力表 key（abilities.json）
			u.character_id = str(udata.get("character", ""))  # 角色档案引用（空 = 关卡内联配置）
			u.sprite_id = str(udata.get("sprite", ""))  # 贴图基名覆盖（复用旧美术）；空 = 按兵种 id
			if u.sprite_id.is_empty():
				u.sprite_id = str(cdef.get("sprite_base", ""))  # 兵种级自定义基名（兵种编辑器"自定义基名"端口）
			if u.sprite_id.is_empty():
				u.sprite_id = cid
			u.sprite_art = str(cdef.get("sprite_art", "auto"))  # 立绘模式：auto/anim/static（兵种编辑器端口，见 unit.gd）
			# 视觉档位随兵种定义生效（classes.json 根键 tier；2026-11-26 修复——原实现只搬 base 键，
			# tier 从未进 setup，骑兵 medium=1.2 全链静默失效。显式 JSON/档案值优先）
			if not eff.has("tier"):
				eff["tier"] = str(cdef.get("tier", "small"))
			u.setup(eff, board.cell_size)
			# 射程形状取职业定义（class_grades.json → classes.json range_pattern；显式 JSON 可覆盖）
			u.range_pattern = Rules.norm_range_pattern(str(cdef.get("range_pattern", u.range_pattern)))
			# 天赋 = 角色固有（档案/关卡显式 talents）∪ 成长线档位授予，rank 取高（跨档升级语义）；
			# 字典 {id: rank} 或数组 [id,...]（= rank 1，兼容旧写法）两种载体。
			# 2026-11-21 天赋/被动分归属：先并集收集，再按 talent_defs 的 kind 分流——
			# kind="passive"（枪林/千里奔袭/截杀等被动技能）进 u.passives（右区被动行显示、可增删），
			# 其余进 u.talents（中区圆环显示、只增不减）；结算层 ability_resolver._passive_entries 合并视图不受影响。
			# talent_defs 传空（旧测试调用点）时全部归天赋，行为同分归属前，向后兼容。
			var combined := {}
			var inherent: Variant = eff.get("talents", {})
			if typeof(inherent) == TYPE_DICTIONARY:
				for tid: Variant in inherent:
					combined[str(tid)] = maxi(1, int(inherent[tid]))
			elif typeof(inherent) == TYPE_ARRAY:
				for tid: Variant in inherent:
					combined[str(tid)] = 1
			for tid: Variant in kit["talents"]:
				combined[str(tid)] = maxi(int(combined.get(tid, 0)), int(kit["talents"][tid]))
			u.talents = {}
			u.passives = {}
			for tid: Variant in combined:
				var is_passive := str(talent_defs.get(str(tid), {}).get("kind", "talent")) == "passive"
				if is_passive:
					u.passives[str(tid)] = combined[tid]
				else:
					u.talents[str(tid)] = combined[tid]
			u._apply_passives(skill_defs)  # 被动在职业公式/显式数值之后叠加（先基础值 → 后被动加成）
		else:
			push_warning("未知职业 %s，退回显式数值: %s" % [cid, str(udata)])
			u.setup(eff, board.cell_size)
			u._apply_passives(skill_defs)
	else:
		u.setup(eff, board.cell_size)
		u._apply_passives(skill_defs)
	# 装备应用唯一入口（新单位分支）：职业公式 + 被动叠加完成后应用一次；读档分支已在上面 return 式还原
	if not from_save and not equip_context.is_empty():
		var uids: Array = equip_context.get("loadout_uids", [])
		var has_equip := false
		for uid: Variant in uids:
			if uid != null:
				has_equip = true
				break
		if has_equip:
			u.equipped = []
			for uid: Variant in uids:
				u.equipped.append(null if uid == null else int(uid))
			var uid_defs: Dictionary = equip_context.get("uid_defs", {})
			if u.equip_base.is_empty():
				u.equip_base = Equipment.capture_base(u)
			Equipment.apply(u, Equipment.normalize_mods(u.equipped, uid_defs))
			# grants 接口预留：本期 enable_grants=false 恒空，M4 开开关后在此并入即可（不新增结算路径）
			var grants: Dictionary = Equipment.collect_grants(
				u.equipped, uid_defs, bool(equip_context.get("enable_grants", false)))
			for sid: Variant in grants.get("skills", []):
				if not u.skills.has(str(sid)):
					u.skills.append(str(sid))
			for pid: Variant in (grants.get("passives", {}) as Dictionary):
				u.passives[str(pid)] = maxi(int(u.passives.get(str(pid), 0)), int((grants["passives"] as Dictionary)[pid]))
	u.position = board.grid_to_world(cell)
	# 单角色 AI 配置透传（2026-11-26 AI 类型批次）：关卡/存档 "ai" 段统一解析，缺省 = default 零变化；
	# ai_start_turn 存的是绝对全局回合（读档原样还原，过期判定不随存档漂移），
	# 缺省 0 由 main._spawn_unit 在出生瞬间落账为当前 turn_no（GM 战斗中加人同样适用）
	var ai_cfg: Variant = udata.get("ai", {})
	if typeof(ai_cfg) == TYPE_DICTIONARY:
		u.ai_type = str(ai_cfg.get("type", "default"))
		var ai_pt: Variant = ai_cfg.get("point", null)
		if typeof(ai_pt) == TYPE_ARRAY and (ai_pt as Array).size() >= 2:
			u.ai_point = Vector2i(int(ai_pt[0]), int(ai_pt[1]))
		elif typeof(ai_pt) == TYPE_DICTIONARY:
			u.ai_point = Vector2i(int(ai_pt.get("x", -1)), int(ai_pt.get("y", -1)))
		u.ai_turns = maxi(0, int(ai_cfg.get("turns", 0)))
		u.ai_start_turn = int(ai_cfg.get("start_turn", 0))
		u.ai_next = str(ai_cfg.get("next", ""))  # guard 抵达切换目标（2026-11-29；仅 guard 消费，其余类型读入即闲置）
		# 旧档/旧关 ai.radius 键读入即忽略：警戒触发区恒 = 自身危险区（2026-11-26 设计裁定，无独立半径）
		# guard 守卫区间（2026-11-29）：两角点，支持 [[x1,y1],[x2,y2]] / {"x1","y1","x2","y2"} / 平铺 [x1,y1,x2,y2]
		var ai_area: Variant = ai_cfg.get("area", null)
		if typeof(ai_area) == TYPE_ARRAY and (ai_area as Array).size() >= 2 \
				and typeof((ai_area as Array)[0]) == TYPE_ARRAY:
			var a1: Array = (ai_area as Array)[0]
			var a2: Array = (ai_area as Array)[1]
			if a1.size() >= 2 and a2.size() >= 2:
				u.ai_area_a = Vector2i(int(a1[0]), int(a1[1]))
				u.ai_area_b = Vector2i(int(a2[0]), int(a2[1]))
		elif typeof(ai_area) == TYPE_DICTIONARY:
			u.ai_area_a = Vector2i(int((ai_area as Dictionary).get("x1", -1)), int((ai_area as Dictionary).get("y1", -1)))
			u.ai_area_b = Vector2i(int((ai_area as Dictionary).get("x2", -1)), int((ai_area as Dictionary).get("y2", -1)))
		elif typeof(ai_area) == TYPE_ARRAY and (ai_area as Array).size() >= 4:
			var af: Array = ai_area
			u.ai_area_a = Vector2i(int(af[0]), int(af[1]))
			u.ai_area_b = Vector2i(int(af[2]), int(af[3]))
	# 出生朝向（2026-11-15 布阵批次）：关卡/布阵槽位 dir（up/down/left/right）映射四向枚举，
	# 经 restore_facing 刷贴图；缺省/未知 = DOWN（面向玩家，与 Unit 出厂一致）
	match str(udata.get("dir", "")):
		"up":
			u.restore_facing(Unit.Facing.UP)
		"left":
			u.restore_facing(Unit.Facing.LEFT)
		"right":
			u.restore_facing(Unit.Facing.RIGHT)
		"down":
			u.restore_facing(Unit.Facing.DOWN)
	return u


## 成长线档位收集（纯函数，headless 可测；2026-11-08 成长线改造：数据源从兵种 level_kit
## 迁到 data/growth.json 曲线，角色档案 growth 字段 {lines, active} 指定生效线）：
## growth_ref = {"lines": [曲线id...], "active": 生效线id}（active 必须是 lines 成员，单线生效）；
## 返回 {"skills": [...], "talents": {id: rank}} ——生效线所有 tier.level ≤ level 的档位并集；
## 无 growth / 空 lines / active 不在 lines / 未知曲线 = 空集（告警后跳过，不阻断开局）；
## 档位先按等级升序（书写乱序结果也确定）；技能保序去重；
## 天赋条目两种写法：字符串 id（= rank 1）或 {"id", "rank"}，同天赋跨档取最高 rank（升级语义）
static func collect_growth(growth_ref: Variant, level: int) -> Dictionary:
	var skills: Array = []
	var talents := {}
	if typeof(growth_ref) != TYPE_DICTIONARY:
		return {"skills": skills, "talents": talents}
	var lines: Array = growth_ref.get("lines", [])
	var active := str(growth_ref.get("active", ""))
	if lines.is_empty() or active.is_empty():
		return {"skills": skills, "talents": talents}
	if not lines.has(active):
		push_warning("[unit_factory] growth.active \"%s\" 不在 lines %s 内，按无成长处理" % [active, str(lines)])
		return {"skills": skills, "talents": talents}
	_load_growth()
	if not _growth_doc.has(active):
		push_warning("[unit_factory] 未知成长曲线 \"%s\"（growth.json 未定义），按无成长处理" % active)
		return {"skills": skills, "talents": talents}
	var tiers: Array = (_growth_doc[active] as Dictionary).get("tiers", []).duplicate()
	tiers.sort_custom(func(a: Variant, b: Variant) -> bool:
		# 非字典档位排序键视为 0（循环体里照样跳过；防御脏数据 cast 报错）
		var al := int(a.get("level", 0)) if typeof(a) == TYPE_DICTIONARY else 0
		var bl := int(b.get("level", 0)) if typeof(b) == TYPE_DICTIONARY else 0
		return al < bl)
	for tier: Variant in tiers:
		if typeof(tier) != TYPE_DICTIONARY or int(tier.get("level", 0)) > level:
			continue
		for sid: Variant in tier.get("skills", []):
			if not skills.has(str(sid)):
				skills.append(str(sid))
		for t: Variant in tier.get("talents", []):
			var tid := ""
			var rank := 1
			if typeof(t) == TYPE_DICTIONARY:
				tid = str(t.get("id", ""))
				rank = maxi(1, int(t.get("rank", 1)))
			else:
				tid = str(t)
			if tid == "":
				continue
			talents[tid] = maxi(int(talents.get(tid, 0)), rank)
	return {"skills": skills, "talents": talents}


# ---------------- 成长曲线（data/growth.json，角色编辑器维护） ----------------
# 成长曲线是跨角色共享资源：tier = {"level", "skills", "talents"}，达到等级自动授予；
# 角色档案 growth.lines 引用候选池、growth.active 指定当前生效线（转职 = 换 active）。

const GROWTH_PATH := "res://data/growth.json"

static var _growth_doc: Dictionary = {}   # 曲线 id -> 定义
static var _growth_loaded := false        # 缓存守卫（空曲线库与"未加载"要区分）


static func _load_growth() -> void:
	if _growth_loaded:
		return
	_growth_loaded = true
	_growth_doc = {}
	if not FileAccess.file_exists(GROWTH_PATH):
		push_warning("[unit_factory] 缺少 %s，成长线引用全部按无成长处理" % GROWTH_PATH)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(GROWTH_PATH))
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("curves")) != TYPE_ARRAY:
		push_warning("[unit_factory] %s 解析失败，成长线引用按无成长处理" % GROWTH_PATH)
		return
	for c: Variant in parsed["curves"]:
		if typeof(c) == TYPE_DICTIONARY and c.has("id"):
			_growth_doc[str(c["id"])] = c


# ---------------- 角色档案（data/characters.json，角色编辑器维护） ----------------
# 关卡单位写 {"character": "<id>", ...} 即引用档案：档案给 name/class/level/skills/talents/
# portrait/sprite/team_default 默认值，关卡同名字段覆盖（摆放位置、临时改阵营/等级等场景）。
# 会话内缓存一次（档案在运行时不变；编辑器改档后重开游戏即生效）。

const CHARACTERS_PATH := "res://data/characters.json"

static var _char_defs: Dictionary = {}   # id -> 档案字典
static var _char_loaded := false         # 缓存守卫（空档案库与"未加载"要区分）


static func _load_characters() -> void:
	if _char_loaded:
		return
	_char_loaded = true
	_char_defs = {}
	if not FileAccess.file_exists(CHARACTERS_PATH):
		push_warning("[unit_factory] 缺少 %s，character 引用全部按关卡内联配置生成" % CHARACTERS_PATH)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CHARACTERS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("[unit_factory] %s 解析失败，character 引用按关卡内联配置生成" % CHARACTERS_PATH)
		return
	for c: Variant in parsed.get("characters", []):
		if typeof(c) == TYPE_DICTIONARY and c.has("id"):
			_char_defs[str(c["id"])] = c


## 展开 character 引用为完整的单位配置字典（纯函数，不改入参）
static func expand_character(udata: Dictionary) -> Dictionary:
	_load_characters()
	var cid := str(udata["character"])
	if not _char_defs.has(cid):
		push_warning("[unit_factory] 未知角色 %s，按关卡内联配置生成: %s" % [cid, str(udata)])
		return udata
	var eff: Dictionary = (_char_defs[cid] as Dictionary).duplicate()
	for k: Variant in udata:  # 关卡显式字段覆盖档案默认值
		eff[k] = udata[k]
	# 关卡可临时切换生效成长线（精英怪变体入口）：growth_active 覆盖档案 growth.active；
	# 注意同名杂兵共享一份档案，覆盖对同 id 所有副本同时生效；
	# 2026-11-20 三期修复：档案 lines 未引用该线时一并登记（否则 active 不在 lines = 空集，覆盖永不生效）
	var ga := str(eff.get("growth_active", ""))
	if ga != "" and typeof(eff.get("growth")) == TYPE_DICTIONARY:
		var gdict: Dictionary = eff["growth"]
		gdict["active"] = ga
		var glines: Array = gdict.get("lines", [])
		if not glines.has(ga):
			glines.append(ga)
			gdict["lines"] = glines
	eff.erase("growth_active")
	# 阵营缺省映射：team_default 是档案默认值，关卡未显式给 team 时才生效
	if not udata.has("team"):
		eff["team"] = str(eff.get("team_default", "player"))
	# "character" 键保留：spawn 据此给单位挂 character_id（存档还原用）；setup 只认已知键，无误判
	eff.erase("id")          # 档案 id 是角色标识，不是单位字段（防 setup 误读）
	eff.erase("notes")       # 策划备注不进运行时
	eff.erase("team_default")  # 已映射为 team，不残留在单位数据里
	return eff
