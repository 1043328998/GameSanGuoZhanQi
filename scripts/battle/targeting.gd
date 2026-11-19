class_name Targeting
extends Node
## 目标/射程/AOE 判定族（架构重构 Step 2.2 从 main.gd 原样迁出，行为零变化）。
## 只读依赖 board 与 units（main 在 _build_world 后注入引用）；不持有交互状态——
## _weak_target_cells 需要的 active_skill/attackable/aoe_landing 由调用方显式传入（保持本模块无状态镜像）。
## 口径唯一真相源在 Rules（距离/占位）与本文件（目标集合/面积集）：预览、结算、预估、AI 必须同走这些函数，
## 禁止另算口径（问题台账 #18–#21 的教训）。

var board: GridBoard
var units: Array

## 四向方向向量（方向技选项/预览/AI 最优向共用）
const DIRS4: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 1)]

## 面积形状注册表（范围枚举表）：area id -> Callable(center: Vector2i) -> Array[Vector2i]，_init 装配。
## 新形状（圆形/直线/扇形…）= 新增一个面积函数 + 在此注册一行，JSON 表即可用——全项目面积口径唯一出口
var _area_registry: Dictionary = {}


func _init() -> void:
	_area_registry = {
		"cross": Callable(self, "aoe_cross_cells"),      # 落点 + 四邻（界内）
		"ring": Callable(self, "aoe_ring_cells"),        # 切比雪夫 ≤ area_size 的方块（"一圈"=1：落点 + 八邻）
		"diamond": Callable(self, "aoe_diamond_cells"),  # 曼哈顿 ≤ area_size 的实心菱形
		"line": Callable(self, "aoe_line_cells"),        # 面向方向直线 area_size 格（不含中心格；面向取自 ctx.caster）
		"line_wide": Callable(self, "aoe_line_wide_cells"),  # 面向方向 5×3 宽直线（长=area_size，宽 3，不含本排）
	}


## 技能 AOE 中心模式统一出口：优先读新 schema 的 params.target（center 语义已并入 target），
## 兼容期回退旧 center 字段（test_rules 等旧调用与本步骤之前的行为依赖此回退，勿删）
const TARGET_TO_CENTER := {
	"self": "self",
	"unit_ally": "unit",
	"unit_enemy_cell": "unit",
	"cell_ground": "cell",
	"cell_empty": "cell",
}


## 中心模式统一出口（见 TARGET_TO_CENTER）
func center_mode_of(def: Dictionary) -> String:
	var params: Dictionary = def.get("params", {})
	if params.has("target"):
		return TARGET_TO_CENTER.get(str(params.get("target", "")), "cell")
	return str(def.get("center", "cell"))


## 是否为面积技：gameplay.effects 含 aoe_damage/aoe_heal，或兼容期旧 kind="aoe"
func is_area_skill(def: Dictionary) -> bool:
	if str(def.get("kind", "")) == "aoe":
		return true
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) == TYPE_DICTIONARY and ["aoe_damage", "aoe_heal"].has(str(eff.get("func", ""))):
			return true
	return false


## 是否方向性自身技：首个带 area 参数的效果形状为 line/line_wide（面积随施法者面向变化），
## 或首条效果 func = dash_strike（突破类贯穿突刺，2026-11-19）——玩家侧需"先选自身四向之一再施法"的交互
func is_directional_skill(def: Dictionary) -> bool:
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		if str(eff.get("func", "")) == "dash_strike":
			return true
		if eff.has("area"):
			return ["line", "line_wide"].has(str(eff.get("area")))
	return false


## 面积格统一出口：按 gameplay.effects 首个带 area 参数的效果查注册表（缺省 cross）。
## dash_strike（突破，2026-11-19）无 area 参数——面积 = 面向直线 reach 格（等价 line(reach)），
## 与 _fx_dash_strike 穿越路径同口径，预览/结算/预估禁止另算。
## 预览/结算/预估/AI 统一走此函数与 aoe_area_cells，禁止另算面积口径。
## 形状尺寸读效果的 area_size（缺省 1）；line/line_wide 方向取 ctx.caster.facing（无 caster 回退向右），
## dir 参数非零时优先（方向技悬停预览：不转施法者面向即可评估任意方向）
func area_cells_of(def: Dictionary, center: Vector2i, caster: Unit = null, dir: Vector2i = Vector2i.ZERO) -> Array[Vector2i]:
	var area_id := "cross"
	var area_size := 1
	for eff: Variant in def.get("gameplay", {}).get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		if str(eff.get("func", "")) == "dash_strike":
			# 突破：穿越路径 = 面向直线 reach 格（预览形状与 _fx_dash_strike 路径同口径）
			area_id = "line"
			area_size = maxi(1, int(eff.get("reach", 5)))
			break
		if eff.has("area"):
			area_id = str(eff.get("area"))
			area_size = maxi(1, int(eff.get("area_size", 1)))
			break
	var fn: Callable = _area_registry.get(area_id, Callable(self, "aoe_cross_cells"))
	var ctx := {"size": area_size, "caster": caster}
	if dir != Vector2i.ZERO:
		ctx["dir"] = dir
	return fn.call(center, ctx)


## 施法者朝向 → 直线方向向量（line/line_wide 面积用；无 caster 或朝向异常回退向右）
static func facing_dir_of(caster: Unit) -> Vector2i:
	if caster == null or not is_instance_valid(caster):
		return Vector2i(1, 0)
	match caster.facing:
		Unit.Facing.LEFT:
			return Vector2i(-1, 0)
		Unit.Facing.UP:
			return Vector2i(0, -1)
		Unit.Facing.DOWN:
			return Vector2i(0, 1)
		_:
			return Vector2i(1, 0)


## 技能射程形状：def 显式 "range_pattern" 优先，缺省继承施法者兵种形状（弓兵 hollow 技也 hollow，
## 与普攻同形状语义）；diamond 兵种不受影响。经 Rules.norm_range_pattern 规范化
func range_pattern_of_skill(def: Dictionary, caster: Unit) -> String:
	return Rules.norm_range_pattern(str(def.get("range_pattern", caster.range_pattern)))


## pattern 覆盖命中判定：假设攻击者身体在 anchor（usz×usz），pattern 覆盖集与 target footprint
## 任一格相交即 true。diamond 下与旧 rect_gap ≤ rng 完全等价（显示/判定/AI 统一后的同一口径）
func can_hit_unit_at(anchor: Vector2i, usz: int, rng: int, pattern: String, target: Unit) -> bool:
	var cover := Rules.pattern_cover_cells(anchor, usz, rng, pattern, board)
	for f: Vector2i in target.footprint_cells():
		if cover.has(f):
			return true
	return false


## 当前站位的 can_hit_unit_at 便捷版
func can_hit_unit(attacker: Unit, rng: int, pattern: String, target: Unit) -> bool:
	return can_hit_unit_at(attacker.anchor_cell(), attacker.size, rng, pattern, target)


## 计算单位从"当前位置 + 可达格"出发能攻击到的敌人：Vector2i -> Unit
## rng < 0（缺省）= 用普攻 u.range；传 eff_range 等覆盖值 = 威胁口径（threat_map 的敌人范围/危险区显示，
## 与 AI 机会攻击"普攻 or 可用单体技"的同一威胁距离，显示与 AI 行为一致）。
## 形状走 u.range_pattern 覆盖集（diamond = 旧 rect_gap ≤ rng 等价口径，大单位贴身大目标登记行为不变）
func compute_attackable(u: Unit, reach: Dictionary, rng: int = -1) -> Dictionary:
	var result := {}
	var from_cells := reach.duplicate()
	from_cells[board.world_to_grid(u.position)] = true
	var used_rng: int = u.range if rng < 0 else rng
	var enemy_team := "enemy" if u.team == "player" else "player"
	for cell in from_cells:
		var cover := Rules.pattern_cover_cells(cell, u.size, used_rng, u.range_pattern, board)
		for other: Unit in units:
			if not is_instance_valid(other) or other.team != enemy_team or other.hp <= 0:  # 尸体不可被攻击
				continue
			for f: Vector2i in other.footprint_cells():
				if cover.has(f):
					# 目标登记全部 footprint 格：点大单位任意一格都算点中（键 -> 单位）
					for f2: Vector2i in other.footprint_cells():
						result[f2] = other
					break
	return result


## 选中态攻击范围地砖：从"当前位置 + 可达锚点"出发，假设身体置于该锚点，
## footprint 边缘距离 ≤ rng 的全部格（与 threat_map.for_unit 的 attack 同口径；
## rng 缺省 = 普攻 u.range）。
func attack_range_cells(u: Unit, reach: Dictionary, rng: int = -1) -> Array[Vector2i]:
	var used_rng: int = u.range if rng < 0 else rng
	var from_cells := reach.duplicate()
	from_cells[board.world_to_grid(u.position)] = true
	var seen := {}
	for cell in from_cells:
		for c: Vector2i in Rules.pattern_cover_cells(cell, u.size, used_rng, u.range_pattern, board):
			seen[c] = true
	var result: Array[Vector2i] = []
	for c: Vector2i in seen:
		result.append(c)
	return result


## 选中态两色呈现（成熟战棋惯例）：移动范围完整铺蓝，攻击范围只铺"移动够不着、
## 但移动后打得着"的延伸格（本函数 = attack_range_cells 扣除 move_display_cells）。
## 可攻击目标由调用方另用 attackable.keys() 铺红——站在蓝区内的敌人因此仍可见
func attack_range_extension(u: Unit, reach: Dictionary, move_cells: Array) -> Array[Vector2i]:
	var move_set := {}
	for c: Vector2i in move_cells:
		move_set[c] = true
	var out: Array[Vector2i] = []
	for c: Vector2i in attack_range_cells(u, reach):
		if not move_set.has(c):
			out.append(c)
	return out


## 选中态蓝区补格：移动范围区域（move 步内可穿越区，含友军占位格）里的友军占格。
## 友军可穿越但不可停靠 → 这些格不在 move_display_cells（落点并集）里；若不管，红色攻击延伸格
## 会铺到友军脚下，造成"友军可攻击"的误读——补成蓝色（纯展示，落点判定仍走 reachable 不变）。
## 口径 = board.bfs_passable_map（与移动 BFS 同遍历）∩ 友军 footprint（排除自己）；已行动（moved）返回空
func friendly_corridor_cells(u: Unit) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if u.moved:
		return result
	var passable: Dictionary = board.bfs_passable_map(board.world_to_grid(u.position),
		u.eff_move(), u.size, Rules.path_blocked(u, units))
	var seen := {}
	for other: Unit in units:
		if not is_instance_valid(other) or other == u or other.team != u.team:
			continue
		for f: Vector2i in other.footprint_cells():
			if passable.has(f) and not seen.has(f):
				seen[f] = true
				result.append(f)
	return result


## 技能目标查询：caster 射程（单位 footprint 距离，仅当前位置）内的指定队伍单位：Vector2i -> Unit
## 注意：这是"单位边缘距离"口径——普攻/单体伤害技/治疗维持用它（整只单位可点，用户已确认的规则）
## unit 中心型 AOE 不用它，用逐格口径的 aoe_unit_targets_in_range
## pattern 参数缺省 "" = 用 caster.range_pattern（技能经 range_pattern_of_skill 传显式值）
func skill_targets_in_range(caster: Unit, team: String, rng: int, pattern: String = "") -> Dictionary:
	var result := {}
	var cover := Rules.pattern_cover_cells(caster.anchor_cell(), caster.size, rng,
		pattern if pattern != "" else caster.range_pattern, board)
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != team or u.hp <= 0:  # 尸体不可作为技能目标
			continue
		var covered := false
		for f: Vector2i in u.footprint_cells():
			if cover.has(f):
				covered = true
				break
		if covered:
			# 目标登记全部 footprint 格：点大单位任意一格都算点中
			for f: Vector2i in u.footprint_cells():
				result[f] = u
	return result


## unit 中心型 AOE 逐格目标查询（Vector2i -> Unit）：对每个敌方单位的每个 footprint 格 c，
## 若"施法者 footprint 最近边缘 → c"的格级距离（Rules.cell_unit_distance，格当 1×1 矩形）≤ rng，
## 则 c 是可施法格（十字中心 = c）。同一只单位可能只有部分格可点——大单位远处格在射程外就不进 attackable；
## 悬停预览与结算都以"实际点击的那格"为十字中心
func aoe_unit_targets_in_range(caster: Unit, rng: int, pattern: String = "") -> Dictionary:
	var result := {}
	var cover := Rules.pattern_cover_cells(caster.anchor_cell(), caster.size, rng,
		pattern if pattern != "" else caster.range_pattern, board)
	for u: Unit in units:
		if not is_instance_valid(u) or u.team == caster.team or u.hp <= 0:  # 尸体不算 AOE 中心目标
			continue
		for f: Vector2i in u.footprint_cells():
			if cover.has(f):
				result[f] = u
	return result


## 治疗目标查询：射程内所有友方单位（含满血、含自己）都是合法目标
## 满血友军恢复量为 0 但仍可点选（避免"想点却点不到"的困惑），预估面板会提示"目标HP已满"
func heal_targets_in_range(caster: Unit, rng: int, pattern: String = "") -> Dictionary:
	var result := {}
	var cover := Rules.pattern_cover_cells(caster.anchor_cell(), caster.size, rng,
		pattern if pattern != "" else caster.range_pattern, board)
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != "player" or u.hp <= 0:  # 尸体不可被治疗
			continue
		var covered := false
		for f: Vector2i in u.footprint_cells():
			if cover.has(f):
				covered = true
				break
		if covered:
			for f: Vector2i in u.footprint_cells():
				result[f] = u
	return result


## aoe 合法落点：界内 + 可通过（配置表 pass=true 且高度 ≤ 施法者体型）+ 射程内 + 占位过滤，Vector2i -> true
## 射程判定：从施法者 footprint **最近边缘格**算（Rules.rect_gap(cell 视为 1×1)），
## 大单位施法者不按锚点格而按边缘——与 Rules.unit_distance / Rules.cell_unit_distance 判定一致
## 占位过滤（2026-11-08）：敌军占格可选（点敌人所在格放 AOE，如箭雨点敌人脚下），友军占格不可选；
## cell_empty（召唤预留）传 allow_foe_occupied=false 保持"严格空格"。AI 落点评估与玩家同口径
func aoe_landing_cells(from_cell: Vector2i, rng: int, unit_size: int, pattern: String = "diamond", \
		caster_team: String = "", allow_foe_occupied := true) -> Dictionary:
	var result := {}
	var cover := Rules.pattern_cover_cells(from_cell, unit_size, rng, pattern, board)
	for y in board.grid_height:
		for x in board.grid_width:
			var c := Vector2i(x, y)
			if not cover.has(c):
				continue
			if not board.can_pass(c, unit_size):
				continue
			var occ := Rules.unit_at(c, units)
			if occ != null and (not allow_foe_occupied or occ.team == caster_team):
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


## 范围地砖（施法者基准）：pattern 覆盖集并集——即"从这只单位任意占用格出发、沿形状臂够得着的所有格"。
## pattern 缺省 "diamond"（≈ 旧 manhattan ≤ rng 并集，大单位施法者天然按边缘距离计算）；
## 普攻显示传 selected.range_pattern，技能显示传 range_pattern_of_skill。合法目标另用 attackable.keys() 叠红色高亮（两段式）
func range_cells_for_targets(rng: int, targets: Array, pattern: String = "diamond") -> Array[Vector2i]:
	var seen := {}
	for t: Variant in targets:
		var u: Unit = t
		if not is_instance_valid(u):
			continue
		for c: Vector2i in Rules.pattern_cover_cells(u.anchor_cell(), u.size, rng, pattern, board):
			seen[c] = true
	var result: Array[Vector2i] = []
	for c: Vector2i in seen:
		result.append(c)
	return result


## aoe 十字范围：落点本身 + 四邻（界内），十字可以越过障碍但不越界
func aoe_cross_cells(center: Vector2i, _ctx: Dictionary = {}) -> Array[Vector2i]:
	var result: Array[Vector2i] = [center]
	for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var c: Vector2i = center + d
		if board.is_in_bounds(c):
			result.append(c)
	return result


## aoe 方块（ring）：切比雪夫距离 ≤ size 的全部格（size=1 即"周围一圈"含中心；界内）
func aoe_ring_cells(center: Vector2i, ctx: Dictionary = {}) -> Array[Vector2i]:
	var n: int = int(ctx.get("size", 1))
	var result: Array[Vector2i] = []
	for dy in range(-n, n + 1):
		for dx in range(-n, n + 1):
			var c := center + Vector2i(dx, dy)
			if board.is_in_bounds(c):
				result.append(c)
	return result


## aoe 实心菱形（diamond）：曼哈顿距离 ≤ size（界内）
func aoe_diamond_cells(center: Vector2i, ctx: Dictionary = {}) -> Array[Vector2i]:
	var n: int = int(ctx.get("size", 1))
	var result: Array[Vector2i] = []
	for dy in range(-n, n + 1):
		for dx in range(-n, n + 1):
			if absi(dx) + absi(dy) > n:
				continue
			var c := center + Vector2i(dx, dy)
			if board.is_in_bounds(c):
				result.append(c)
	return result


## aoe 直线（line）：沿施法者面向（ctx.caster.facing，无则向右；ctx.dir 非零时优先——方向技预览）的 size 格，不含中心格；界内截断
func aoe_line_cells(center: Vector2i, ctx: Dictionary = {}) -> Array[Vector2i]:
	var n: int = int(ctx.get("size", 1))
	var dir: Vector2i = ctx.get("dir", facing_dir_of(ctx.get("caster")))
	var result: Array[Vector2i] = []
	for i in range(1, n + 1):
		var c := center + dir * i
		if not board.is_in_bounds(c):
			break
		result.append(c)
	return result


## aoe 宽直线（line_wide）：沿面向 length=size、垂直宽 3（±1）的矩形带，不含本排（从面前第 1 格起）；界内截断
## 方向口径同 aoe_line_cells（ctx.dir 非零优先）
func aoe_line_wide_cells(center: Vector2i, ctx: Dictionary = {}) -> Array[Vector2i]:
	var n: int = int(ctx.get("size", 1))
	var dir: Vector2i = ctx.get("dir", facing_dir_of(ctx.get("caster")))
	var perp := Vector2i(-dir.y, dir.x)
	var result: Array[Vector2i] = []
	for i in range(1, n + 1):
		var row_ok := false
		for w in range(-1, 2):
			var c := center + dir * i + perp * w
			if board.is_in_bounds(c):
				result.append(c)
				row_ok = true
		if not row_ok:
			break
	return result


## aoe 面积格集合（三种 center 模式统一出口；预览/结算/预估面板/AI 必须同走此函数，禁止另算口径）：
## self = caster footprint 每格各画面积形状取并集——等价于"footprint 外围曼哈顿距离 ≤1 的所有格"
##      （大单位右侧/下方的贴身敌人也能覆盖，锚点单十字够不到的问题由此消灭）
## unit = click_cell 单格面积形状（逐格判定：点击格即中心，语义不变）
## cell = 落点格单格面积形状（语义不变）。面积形状由 area_cells_of 注册表查表（范围枚举表）。
## dir 非零时沿该向画形（方向技四向预览，不依赖 caster.facing）；返回 Dictionary（Vector2i -> true）当集合用
func aoe_area_cells(caster: Unit, def: Dictionary, click_cell: Vector2i, dir: Vector2i = Vector2i.ZERO) -> Dictionary:
	var result := {}
	if center_mode_of(def) == "self":
		for f: Vector2i in caster.footprint_cells():
			for c: Vector2i in area_cells_of(def, f, caster, dir):
				result[c] = true
	else:
		for c: Vector2i in area_cells_of(def, click_cell, caster, dir):
			result[c] = true
	return result


## aoe 命中单位集合：敌方单位 footprint 与 aoe_area_cells 面积集**相交即命中**（仍按单位去重一次，
## footprint 多格同落面积只中一次）。预览/结算/预估/AI 统一走此函数（#18 教训：展示与结算必须同一口径）
func aoe_victims(caster: Unit, def: Dictionary, click_cell: Vector2i, team: String, dir: Vector2i = Vector2i.ZERO) -> Array[Unit]:
	return aoe_victims_of_area(aoe_area_cells(caster, def, click_cell, dir), team)


## self 中心模式按"假设锚点在 anchor"预计算面积集（AI 走位评估专用）：
## aoe_area_cells 的 self 分支读施法者**当前** footprint、忽略传入格——玩家侧悬停/结算时施法者就在原地，
## 口径正确；但 AI 评估"移动到候选格 sc 后放 self-AOE"时必须按 sc 构造 footprint 面积，
## 否则所有候选格评估的都是当前站位（命中数与选位全错）。dir 非零时沿该向画形（方向技四向评估）
func aoe_self_area_at(anchor: Vector2i, unit_size: int, def: Dictionary, dir: Vector2i = Vector2i.ZERO) -> Dictionary:
	var result := {}
	for dy in range(unit_size):
		for dx in range(unit_size):
			for c: Vector2i in area_cells_of(def, Vector2i(anchor.x + dx, anchor.y + dy), null, dir):
				result[c] = true
	return result


## aoe 命中单位集合（面积集显式传入版）：aoe_victims 的底层；AI 走位评估配合 aoe_self_area_at 使用，
## 命中口径（footprint 相交、按单位去重）与结算完全同一函数
func aoe_victims_of_area(area: Dictionary, team: String) -> Array[Unit]:
	var result: Array[Unit] = []
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != team or u.hp <= 0:  # 尸体（阵亡演出中）不算命中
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
## area_override 非空时直接作为"本模式打得着的面积集"参与排除（方向技 = 四向并集，由调用方预计算）
func weak_target_cells(caster: Unit, skill_def: Dictionary, attackable_set: Dictionary, landing_set: Dictionary, \
		area_override: Dictionary = {}) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var area := {}
	if not area_override.is_empty():
		area = area_override
	elif not skill_def.is_empty() and is_area_skill(skill_def):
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


## 自身方向技的方向选项格：footprint 四向相邻格（界内、去重、不含自身占格）。
## 玩家侧点技能后的第一步选择集（巨浪类：点其中一个方向格 = 选该向施法）
func self_dir_option_cells(caster: Unit) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var seen := {}
	var occ := {}
	for f: Vector2i in caster.footprint_cells():
		occ[f] = true
	for f: Vector2i in caster.footprint_cells():
		for d: Vector2i in DIRS4:
			var c: Vector2i = f + d
			if occ.has(c) or seen.has(c) or not board.is_in_bounds(c):
				continue
			seen[c] = true
			result.append(c)
	return result


## 方向选项格 → 方向向量（dir_vec）：不属于任何选项格返回 Vector2i.ZERO。
## 悬停预览与点击判定共用，保证"显示的向"与"结算的向"同源
func dir_vec_for_option_cell(caster: Unit, cell: Vector2i) -> Vector2i:
	for f: Vector2i in caster.footprint_cells():
		for d: Vector2i in DIRS4:
			if f + d == cell:
				return d
	return Vector2i.ZERO
