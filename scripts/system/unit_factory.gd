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
		for sid: Variant in udata.get("skills", []):
			u.skills.append(str(sid))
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
			if not eff.has("skills") and cdef.has("default_skills"):
				eff["skills"] = cdef["default_skills"]
			u.cls_name = str(cdef.get("name", cid))
			u.level = lv
			u.class_id = cid  # 能力表 key（abilities.json）
			u.sprite_id = str(udata.get("sprite", cid))  # 贴图基名 = 职业 id；关卡 JSON 可 "sprite" 覆盖复用旧美术
		else:
			push_warning("未知职业 %s，退回显式数值: %s" % [cid, str(udata)])
		u.setup(eff, board.cell_size)
		u._apply_passives(skill_defs)  # 被动在职业公式/显式数值之后叠加（先基础值 → 后被动加成）
	else:
		u.setup(eff, board.cell_size)
		u._apply_passives(skill_defs)
	u.position = board.grid_to_world(cell)
	return u
