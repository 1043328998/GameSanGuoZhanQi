class_name UnitFactory
extends RefCounted
## 单位生成（2026-10-29 评估后重构，从 main.gd _spawn_unit 纯搬出，行为逐行不变）：
## 出生校验（界内/可通过/无占用，整 footprint）→ 读档直建 or 职业公式 or 显式数值 → 被动叠加 → 定位。
## 只配置 Unit，不进场景树、不入 units 数组——add_child / 入列由调用方负责
## （关卡构建与 GM 临时加角色共用本函数，出生点非法返回 null，调用方决定跳过或提示）。

## 生成单个单位；出生点非法返回 null（内部 push_warning 并附原始 udata）
## buff_defs：读档分支重建单位身上的 buff 实例用（阶段 B）；正常开局传空字典即可
static func spawn(udata: Dictionary, board: GridBoard, units: Array[Unit], class_defs: Dictionary, skill_defs: Dictionary, buff_defs: Dictionary, from_save: bool) -> Unit:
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
		u.setup(udata, board.cell_size)
		u.max_hp = int(udata.get("max_hp", u.hp))
		u.max_mp = int(udata.get("max_mp", u.mp))
		u.hp = int(udata.get("hp", u.max_hp))
		u.mp = int(udata.get("mp", u.max_mp))
		u.atk = int(udata.get("atk", u.atk))
		u.def = int(udata.get("def", u.def))
		u.move = int(udata.get("move", u.move))
		u.range = int(udata.get("range", u.range))
		u.technique = int(udata.get("technique", u.technique))
		u.level = int(udata.get("level", 1))
		u.cls_name = str(udata.get("class", ""))
		u.class_id = str(udata.get("class", ""))  # 能力表 key 一并还原（旧档无 class 则为空，能力不生效）
		u.sprite_id = str(udata["sprite_id"])  # 贴图基名一并存档还原（读档后朝向贴图不丢；v1 旧档缺省在迁移钩子补 ""，见 save_system.gd）
		u.size = clampi(int(udata["size"]), 1, 3)  # 体型（v1 旧档缺省在迁移钩子补 1）
		u.moved = bool(udata.get("moved", false))
		u.mp_regen_bonus = int(udata.get("mp_regen_bonus", 0))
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
		for sid: Variant in udata.get("cooldowns", {}):
			u.cooldowns[str(sid)] = int(udata["cooldowns"][sid])
		# buff 还原（阶段 B）：按存档 id 经 buff_defs 重建实例，remaining 取存档值；
		# 未知 buff id（目录已删）跳过——与技能缺失同策略，不阻断读档
		for bd: Variant in udata.get("buffs", []):
			if typeof(bd) != TYPE_DICTIONARY or not buff_defs.has(str(bd.get("buff", ""))):
				continue
			var b := BattleBuff.create(buff_defs[str(bd.get("buff", ""))], str(bd.get("source", "")))
			b.remaining = int(bd.get("remaining", b.remaining))
			u.buffs.append(b)
		u.refresh_tint()  # 应用 moved 染色（setup 不处理行动标记）
	elif udata.has("class"):
		var cid := str(udata["class"])
		if class_defs.has(cid):
			var cdef: Dictionary = class_defs[cid]
			var lv := int(udata.get("level", 1))
			var base: Dictionary = cdef.get("base", {})
			var growth: Dictionary = cdef.get("growth", {})
			for key: Variant in base:
				if not eff.has(key):
					eff[key] = int(round(float(base[key]) + float(growth.get(key, 0)) * (lv - 1)))
			var kit := collect_level_kit(cdef, lv)
			# 技能并集（保序去重）：关卡显式 skills > default_skills > level_kit 档位
			# ——敌人只写 class+level 即自动获得全套默认配置；显式与档位同 id 不重复装
			var merged: Array = []
			for sid: Variant in eff.get("skills", []):
				if not merged.has(str(sid)):
					merged.append(str(sid))
			for sid: Variant in cdef.get("default_skills", []):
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
			u.sprite_id = str(udata.get("sprite", cid))  # 贴图基名 = 职业 id；关卡 JSON 可 "sprite" 覆盖复用旧美术
			u.setup(eff, board.cell_size)
			u.talents = kit["talents"]  # 达成档位自动解锁天赋（存 id，结算/面板经 talents.json 解析）
			u._apply_passives(skill_defs)  # 被动在职业公式/显式数值之后叠加（先基础值 → 后被动加成）
		else:
			push_warning("未知职业 %s，退回显式数值: %s" % [cid, str(udata)])
			u.setup(eff, board.cell_size)
			u._apply_passives(skill_defs)
	else:
		u.setup(eff, board.cell_size)
		u._apply_passives(skill_defs)
	u.position = board.grid_to_world(cell)
	return u


## 等级成长档位收集（纯函数，headless 可测）：
## cdef = classes.json 职业定义（可选 "level_kit" 字段，设计师在 class_grades.json 维护、生成时原样带入）；
## 返回 {"skills": [...], "talents": {id: rank}} ——所有 tier.level ≤ level 的档位并集；
## 档位先按等级升序（书写乱序结果也确定）；技能保序去重；
## 天赋条目两种写法：字符串 id（= rank 1）或 {"id", "rank"}，同天赋跨档取最高 rank（升级语义）
static func collect_level_kit(cdef: Dictionary, level: int) -> Dictionary:
	var skills: Array = []
	var talents := {}
	var tiers: Array = (cdef.get("level_kit", []) as Array).duplicate()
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
