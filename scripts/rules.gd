class_name Rules
extends RefCounted
## 纯规则函数库（架构重构 Step 2.1 从 main.gd 原样迁出，行为零变化）：
## 距离 / 占位 / 单位查询。全部静态、不持有状态——units / board 由调用方显式传入。
## 这里是一切"格子几何"的唯一真相源：攻击判定 / 技能射程 / AOE / AI / 寻路占位统一调用，
## 禁止在别处重造同规则实现（问题台账 #17–#21 的教训）。
##
## 口径备忘（与开发维护手册 §3.4 一致）：
## - 相邻 = 1、隔一格 = 2、斜角 = 2；大单位按 footprint 最近边缘计距
## - path_blocked = 敌方 footprint（穿越禁止，友军可穿）；land_blocked = 全部单位 footprint（仅禁落点）


## 曼哈顿距离（格子间：落点步数、aoe 格到格射程用；单位间距离勿用它，用 unit_distance）
static func manhattan(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


## 两轴对齐矩形的间隙：每轴 gap = max(0, 间隔格数)，两轴求和。
## 矩形相邻（中间无格）= 1，隔一格 = 2，斜角 = 2
static func rect_gap(ax: int, ay: int, asz: int, bx: int, by: int, bsz: int) -> int:
	var dx := maxi(maxi(bx - (ax + asz - 1), ax - (bx + bsz - 1)), 0)
	var dy := maxi(maxi(by - (ay + asz - 1), ay - (by + bsz - 1)), 0)
	return dx + dy


## 单位间距离（footprint 矩形曼哈顿间隙）：攻击判定 / 反击 / 技能射程 / AI 评分统一用它
static func unit_distance(a: Unit, b: Unit) -> int:
	var ac := a.anchor_cell()
	var bc := b.anchor_cell()
	return rect_gap(ac.x, ac.y, a.size, bc.x, bc.y, b.size)


## 格到单位的距离：cell 视为 1×1 矩形，与 unit_distance 同一公式
## 用途：落点格能否攻击到目标单位（范围地砖、compute_attackable、AI 落点评分）
static func cell_unit_distance(cell: Vector2i, u: Unit) -> int:
	var uc := u.anchor_cell()
	return rect_gap(cell.x, cell.y, 1, uc.x, uc.y, u.size)


## "单位若站在候选锚点格 cell（size×size 身体）时，到目标单位的 footprint 边缘距离"——AI 落点评估专用。
## 与 _compute_attackable 的 rect_gap(cell, u.size, ...) 完全同口径（台账 #21 原则：施法/移动侧距离按 footprint 边缘）；
## 区别：cell_unit_distance 把 cell 当 1×1（格级判定用），本函数把 cell 当 size×size 身体（落点评估用）。
## 1×1 时两函数完全等价。修泰坦冻结 bug 的关键：大单位锚点格比身体边缘远 (size−1)/轴，
## 用 1×1 口径会让大单位永远找不到"更近"的落点而原地冻结
static func anchor_unit_distance(cell: Vector2i, unit_size: int, u: Unit) -> int:
	var uc := u.anchor_cell()
	return rect_gap(cell.x, cell.y, unit_size, uc.x, uc.y, u.size)


## 敌方占位集（穿越禁）：敌方单位 footprint 全部格子；排除 unit 自己
static func path_blocked(unit: Unit, units: Array[Unit]) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u == unit:
			continue
		if u.team == unit.team:
			continue
		for c: Vector2i in u.footprint_cells():
			result[c] = true
	return result


## 全部单位占位集（仅禁落点）：敌我所有单位 footprint 全部格子；排除 unit 自己
## 与 path_blocked 配合实现友军穿越：友军格不在 path_blocked（可穿过），但在 land_blocked（不能落在上面）
static func land_blocked(unit: Unit, units: Array[Unit]) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u == unit:
			continue
		for c: Vector2i in u.footprint_cells():
			result[c] = true
	return result


## 所有单位占用的格子集合（footprint 全格；AI 等仍用它做全图占位参考）
static func occupied_cells(except: Unit, units: Array[Unit]) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u == except:
			continue
		for c: Vector2i in u.footprint_cells():
			result[c] = true
	return result


## 查询某格上的单位：footprint 成员查询（大单位占多格，任一格命中即返回该单位）
static func unit_at(cell: Vector2i, units: Array[Unit]) -> Unit:
	for u: Unit in units:
		if not is_instance_valid(u):
			continue
		for c: Vector2i in u.footprint_cells():
			if c == cell:
				return u
	return null


## 出生校验：anchor 起 size×size 整 footprint 界内 + 全格可通过 + 无占用
static func birth_valid(anchor: Vector2i, usz: int, board: GridBoard, units: Array[Unit]) -> bool:
	if not board.is_in_bounds(anchor):
		return false
	for dy in range(usz):
		for dx in range(usz):
			var c := Vector2i(anchor.x + dx, anchor.y + dy)
			if not board.is_in_bounds(c) or not board.is_passable(c, usz) or unit_at(c, units) != null:
				return false
	return true
