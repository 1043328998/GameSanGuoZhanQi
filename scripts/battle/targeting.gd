class_name Targeting
extends Node
## 目标/射程/AOE 判定族（架构重构 Step 2.2 从 main.gd 原样迁出，行为零变化）。
## 只读依赖 board 与 units（main 在 _build_world 后注入引用）；不持有交互状态——
## _weak_target_cells 需要的 active_skill/attackable/aoe_landing 由调用方显式传入（保持本模块无状态镜像）。
## 口径唯一真相源在 Rules（距离/占位）与本文件（目标集合/面积集）：预览、结算、预估、AI 必须同走这些函数，
## 禁止另算口径（问题台账 #18–#21 的教训）。

var board: GridBoard
var units: Array

## 面积形状注册表（范围枚举表）：area id -> Callable(center: Vector2i) -> Array[Vector2i]，_init 装配。
## 新形状（圆形/直线/扇形…）= 新增一个面积函数 + 在此注册一行，JSON 表即可用——全项目面积口径唯一出口
var _area_registry: Dictionary = {}


func _init() -> void:
	_area_registry = {
		"cross": Callable(self, "aoe_cross_cells"),  # 落点 + 四邻（界内）
	}


## 技能 AOE 中心模式统一出口：优先读新 schema 的 target 字段（center 语义已并入 target），
## 兼容期回退旧 center 字段（test_rules 等旧调用与本步骤之前的行为依赖此回退，勿删）
const TARGET_TO_CENTER := {
	"self": "self",
	"unit_enemy_cell": "unit",
	"cell_ground": "cell",
	"cell_empty": "cell",
}


## 中心模式统一出口（见 TARGET_TO_CENTER）
func center_mode_of(def: Dictionary) -> String:
	if def.has("target"):
		return TARGET_TO_CENTER.get(str(def.get("target", "")), "cell")
	return str(def.get("center", "cell"))


## 是否为面积技：effects 含 aoe_damage，或兼容期旧 kind="aoe"
func is_area_skill(def: Dictionary) -> bool:
	if str(def.get("kind", "")) == "aoe":
		return true
	for eff: Variant in def.get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "aoe_damage":
			return true
	return false


## 面积格统一出口：按 def.effects 首个 aoe_damage 的 area 参数查注册表（缺省 cross）。
## 预览/结算/预估/AI 统一走此函数与 aoe_area_cells，禁止另算面积口径
func area_cells_of(def: Dictionary, center: Vector2i) -> Array[Vector2i]:
	var area_id := "cross"
	for eff: Variant in def.get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "aoe_damage" and eff.has("area"):
			area_id = str(eff.get("area"))
			break
	var fn: Callable = _area_registry.get(area_id, Callable(self, "aoe_cross_cells"))
	return fn.call(center)


## 计算单位从"当前位置 + 可达格"出发能攻击到的敌人：Vector2i -> Unit
## rng < 0（缺省）= 用普攻 u.range；传 eff_range 等覆盖值 = 威胁口径（threat_map 的敌人范围/危险区显示，
## 与 AI 机会攻击"普攻 or 可用单体技"的同一威胁距离，显示与 AI 行为一致）
func compute_attackable(u: Unit, reach: Dictionary, rng: int = -1) -> Dictionary:
	var result := {}
	var from_cells := reach.duplicate()
	from_cells[board.world_to_grid(u.position)] = true
	var used_rng: int = u.range if rng < 0 else rng
	var enemy_team := "enemy" if u.team == "player" else "player"
	for cell in from_cells:
		for other: Unit in units:
			if not is_instance_valid(other) or other.team != enemy_team:
				continue
			# 口径与 Rules.unit_distance 一致：施法者在该锚点的 footprint 矩形 → 目标 footprint 矩形的边缘距离
			# （旧版把攻击者锚点当 1×1 算 Rules.cell_unit_distance，大体型施法者距离被高估，贴身大目标点不到）
			var oa := other.anchor_cell()
			if Rules.rect_gap(cell.x, cell.y, u.size, oa.x, oa.y, other.size) <= used_rng:
				# 目标登记全部 footprint 格：点大单位任意一格都算点中（键 -> 单位）
				for f: Vector2i in other.footprint_cells():
					result[f] = other
	return result


## 技能目标查询：caster 射程（单位 footprint 距离，仅当前位置）内的指定队伍单位：Vector2i -> Unit
## 注意：这是"单位边缘距离"口径——普攻/单体伤害技/治疗维持用它（整只单位可点，用户已确认的规则）
## unit 中心型 AOE 不用它，用逐格口径的 aoe_unit_targets_in_range
func skill_targets_in_range(caster: Unit, team: String, rng: int) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != team:
			continue
		if Rules.unit_distance(caster, u) <= rng:
			# 目标登记全部 footprint 格：点大单位任意一格都算点中
			for f: Vector2i in u.footprint_cells():
				result[f] = u
	return result


## unit 中心型 AOE 逐格目标查询（Vector2i -> Unit）：对每个敌方单位的每个 footprint 格 c，
## 若"施法者 footprint 最近边缘 → c"的格级距离（Rules.cell_unit_distance，格当 1×1 矩形）≤ rng，
## 则 c 是可施法格（十字中心 = c）。同一只单位可能只有部分格可点——大单位远处格在射程外就不进 attackable；
## 悬停预览与结算都以"实际点击的那格"为十字中心
func aoe_unit_targets_in_range(caster: Unit, rng: int) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.team == caster.team:
			continue
		for f: Vector2i in u.footprint_cells():
			if Rules.cell_unit_distance(f, caster) <= rng:
				result[f] = u
	return result


## 治疗目标查询：射程内所有友方单位（含满血、含自己）都是合法目标
## 满血友军恢复量为 0 但仍可点选（避免"想点却点不到"的困惑），预估面板会提示"目标HP已满"
func heal_targets_in_range(caster: Unit, rng: int) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != "player":
			continue
		if Rules.unit_distance(caster, u) <= rng:
			for f: Vector2i in u.footprint_cells():
				result[f] = u
	return result


## aoe 合法落点：界内 + 可通过（配置表 pass=true 且高度 ≤ 施法者体型）+ 射程内 + 无单位占位，Vector2i -> true
## 射程判定：从施法者 footprint **最近边缘格**算（Rules.rect_gap(cell 视为 1×1)），
## 大单位施法者不按锚点格而按边缘——与 Rules.unit_distance / Rules.cell_unit_distance 判定一致
func aoe_landing_cells(from_cell: Vector2i, rng: int, unit_size: int) -> Dictionary:
	var result := {}
	for y in board.grid_height:
		for x in board.grid_width:
			var c := Vector2i(x, y)
			if Rules.rect_gap(from_cell.x, from_cell.y, unit_size, c.x, c.y, 1) > rng:
				continue
			if not board.can_pass(c, unit_size):
				continue
			if Rules.unit_at(c, units) != null:
				continue
			result[c] = true
	return result


## 指令射程范围格：以 center 为中心曼哈顿距离 ≤ rng 的所有界内格子（两段式选择的范围底色）
func range_cells(center: Vector2i, rng: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y in board.grid_height:
		for x in board.grid_width:
			var c := Vector2i(x, y)
			if Rules.manhattan(center, c) <= rng:
				result.append(c)
	return result


## 范围地砖（施法者基准）：把传入单位（通常 = 施法者自己）的每个 footprint 格 f
## 向外铺 manhattan(f, c) ≤ rng 的并集——即"从这只单位最近边缘格出发够得着的所有格"。
## 大单位施法者天然按边缘距离计算；合法目标另用 attackable.keys() 叠红色高亮（两段式）
func range_cells_for_targets(rng: int, targets: Array) -> Array[Vector2i]:
	var seen := {}
	for t: Variant in targets:
		var u: Unit = t
		if not is_instance_valid(u):
			continue
		for f: Vector2i in u.footprint_cells():
			for y in board.grid_height:
				for x in board.grid_width:
					var c := Vector2i(x, y)
					if not seen.has(c) and Rules.manhattan(f, c) <= rng:
						seen[c] = true
	var result: Array[Vector2i] = []
	for c: Vector2i in seen:
		result.append(c)
	return result


## aoe 十字范围：落点本身 + 四邻（界内），十字可以越过障碍但不越界
func aoe_cross_cells(center: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = [center]
	for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var c: Vector2i = center + d
		if board.is_in_bounds(c):
			result.append(c)
	return result


## aoe 面积格集合（三种 center 模式统一出口；预览/结算/预估面板/AI 必须同走此函数，禁止另算口径）：
## self = caster footprint 每格各画面积形状取并集——等价于"footprint 外围曼哈顿距离 ≤1 的所有格"
##      （大单位右侧/下方的贴身敌人也能覆盖，锚点单十字够不到的问题由此消灭）
## unit = click_cell 单格面积形状（逐格判定：点击格即中心，语义不变）
## cell = 落点格单格面积形状（语义不变）。面积形状由 area_cells_of 注册表查表（范围枚举表）。
## 返回 Dictionary（Vector2i -> true）当集合用
func aoe_area_cells(caster: Unit, def: Dictionary, click_cell: Vector2i) -> Dictionary:
	var result := {}
	if center_mode_of(def) == "self":
		for f: Vector2i in caster.footprint_cells():
			for c: Vector2i in area_cells_of(def, f):
				result[c] = true
	else:
		for c: Vector2i in area_cells_of(def, click_cell):
			result[c] = true
	return result


## aoe 命中单位集合：敌方单位 footprint 与 aoe_area_cells 面积集**相交即命中**（仍按单位去重一次，
## footprint 多格同落面积只中一次）。预览/结算/预估/AI 统一走此函数（#18 教训：展示与结算必须同一口径）
func aoe_victims(caster: Unit, def: Dictionary, click_cell: Vector2i, team: String) -> Array[Unit]:
	return aoe_victims_of_area(aoe_area_cells(caster, def, click_cell), team)


## self 中心模式按"假设锚点在 anchor"预计算面积集（AI 走位评估专用）：
## aoe_area_cells 的 self 分支读施法者**当前** footprint、忽略传入格——玩家侧悬停/结算时施法者就在原地，
## 口径正确；但 AI 评估"移动到候选格 sc 后放 self-AOE"时必须按 sc 构造 footprint 面积，
## 否则所有候选格评估的都是当前站位（命中数与选位全错）
func aoe_self_area_at(anchor: Vector2i, unit_size: int, def: Dictionary) -> Dictionary:
	var result := {}
	for dy in range(unit_size):
		for dx in range(unit_size):
			for c: Vector2i in area_cells_of(def, Vector2i(anchor.x + dx, anchor.y + dy)):
				result[c] = true
	return result


## aoe 命中单位集合（面积集显式传入版）：aoe_victims 的底层；AI 走位评估配合 aoe_self_area_at 使用，
## 命中口径（footprint 相交、按单位去重）与结算完全同一函数
func aoe_victims_of_area(area: Dictionary, team: String) -> Array[Unit]:
	var result: Array[Unit] = []
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != team:
			continue
		for f: Vector2i in u.footprint_cells():
			if area.has(f):
				result.append(u)
				break  # 已命中，去重后不再看剩余占格
	return result


## aoe 中心格解析：按技能 center 字段把"施法目标"换算成实际中心格
## self = 施法者所在格（target 传 null）；cell = 落点格（target 为 Vector2i）
## unit = 玩家点选时传点击格（Vector2i，点击格即十字中心——逐格判定规则）；
##        AI 决策仍传目标单位（Unit），取锚点格（AI 走位与命中评估都按锚点，保持原口径）
func aoe_center_cell(caster: Unit, def: Dictionary, target: Variant) -> Vector2i:
	match center_mode_of(def):
		"self":
			return board.world_to_grid(caster.position)
		"unit":
			if target is Vector2i:
				var c: Vector2i = target
				return c
			var u: Unit = target
			return board.world_to_grid(u.position)
		_:
			return target


## 射程外敌人占格集合（HL_ENEMY_WEAK 铺设集）：所有敌方单位 footprint 中
## 不在 attackable / aoe_landing / **本模式打得着的面积集** 内的格——语义"此处有敌人但打不到/不能选"。
## 面积排除（避免"AOE 其实覆盖却被标打不到"）：self = footprint 各格十字并集（固定）；
## cell = 全部合法落点各画十字取并集（入口铺底口径）；unit 模式面积随点击格变化，不额外排除
## （可点格已由 attackable 逐格排除，波及格悬停时紫色预览盖顶）。
## 取舍：友军满血不可治疗的格不铺（heal 模式下手治疗目标已绿色可点，满血友军再铺弱高亮属噪音）；
## 敌人格信息量大（告诉玩家"这个打不到"），所以只铺敌方。退出 TARGETING 走现有 clear 路径统一清除
## 参数说明：skill_def=当前技能定义、attackable_set=当前可点集、landing_set=当前 aoe 落点集（均为 main 的实时状态，显式传入保持本模块无状态镜像）
func weak_target_cells(caster: Unit, skill_def: Dictionary, attackable_set: Dictionary, landing_set: Dictionary) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var area := {}
	if not skill_def.is_empty() and is_area_skill(skill_def):
		var center_mode := center_mode_of(skill_def)
		if center_mode == "self":
			area = aoe_area_cells(caster, skill_def, board.world_to_grid(caster.position))
		elif center_mode == "cell":
			for lc: Vector2i in landing_set:
				for c: Vector2i in area_cells_of(skill_def, lc):
					area[c] = true
	for u: Unit in units:
		if not is_instance_valid(u) or u.team == caster.team:
			continue
		for f: Vector2i in u.footprint_cells():
			if not attackable_set.has(f) and not landing_set.has(f) and not area.has(f):
				result.append(f)
	return result


## 移动范围蓝区格集合：所有可达锚点的 footprint 并集——蓝区 = "身体任何部分可能占到的格"，
## 大单位（size≥2）显示与实体一致，不再只高亮左上角锚点格；1×1 时并集==锚点集，行为完全等价。
## 分工：蓝区（并集）= 身体活动范围展示；HL_PATH 白点轮廓 = 精确落点（路径格 + 目标锚点 footprint），
## 悬停可达格时才出现。点击判定/寻路仍走锚点（reachable 字典不变，只有"铺哪些蓝格"变）
func move_display_cells(reach: Dictionary, u: Unit) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var seen := {}
	for a: Vector2i in reach:
		for dy in range(u.size):
			for dx in range(u.size):
				var c := Vector2i(a.x + dx, a.y + dy)
				if not seen.has(c):
					seen[c] = true
					result.append(c)
	return result
