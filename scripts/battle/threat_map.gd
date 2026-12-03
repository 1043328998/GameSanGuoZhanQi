class_name ThreatMap
extends Node
## 威胁范围统一出口（2026-11-01，敌情可视化两件套——点看敌人范围 / 危险区——共用的计算层）。
## 口径与 AI 决策完全同源，禁止另算（rules.gd / targeting.gd 同原则）：
## - 移动范围 = GridBoard.bfs_landing_map（与 ai_controller 同一实现，双占位集语义不变；
##   移动力统一走 eff_move() 修正出口，禁裸读 move——迟滞/振奋/疑兵等 buff 必须反映到点看/危险区）
## - 有效射程 eff_range = 普攻 range 与"当前可用的主动单体伤害技"射程取 max
##   （ai_controller enemy_act ②.5 机会攻击的同一条公式，已重构为共用本类 eff_range_of）
## 不含 AOE 技能的落点威胁（AI 的 aoe 评估是独立分支，v1 危险区不做 aoe 口径，见手册）。
## 只读依赖 board/units/targeting/skill_defs（main 在 _build_world 后注入）；不持有交互状态。

var board: GridBoard
var units: Array
var targeting: Targeting
var skill_defs: Dictionary = {}


## 有效威胁射程：普攻 range 与"冷却完毕且 MP 足够的主动单体伤害技"射程取 max。
## 与 ai_controller ②.5 逐字同口径——危险区/敌人范围显示必须与 AI 实际会做的事一致。
func eff_range_of(u: Unit) -> int:
	var eff := u.range
	for sid: Variant in u.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("gameplay", {}).get("type", "active")) == "active" and str(sdef.get("params", {}).get("target", "")) == "unit_enemy" \
				and int(u.cooldowns.get(sid, 0)) <= 0 and u.mp >= int(sdef.get("params", {}).get("mp_cost", 0)):
			eff = maxi(eff, int(sdef.get("params", {}).get("range", 1)))
	return eff


## 单单位威胁集（点看敌人范围用）：
## - landing：可落点锚点 -> 步数（含起点 = 0；bfs_landing_map 原样返回，展示层自行展开 footprint 并集）
## - attack：从每个落点锚点（含起点）按"假设身体在该锚点"的 footprint 边缘距离 ≤ eff_range 的全部格
##   （含自身占格——gap=0 ≤ eff；展示层现扣移动区铺"攻击延伸格"，见 main._enter_enemy_view，与选中态同呈现）
## - targets：从"当前位置 + 全部落点"出发、按 eff_range 判定可攻击的敌人 footprint 格 -> Unit
##   （targeting.compute_attackable 同口径，射程参数传入 eff_range 覆盖普攻 range）
func for_unit(u: Unit) -> Dictionary:
	var eff := eff_range_of(u)
	var landing := board.bfs_landing_map(board.world_to_grid(u.position), u.eff_move(), u.size,
		Rules.path_blocked(u, units), Rules.land_blocked(u, units))
	var attack := {}
	for a: Vector2i in landing:
		# 形状覆盖集（diamond = 旧 rect_gap ≤ eff 等价口径；u.range_pattern 驱动 cross/hollow 等）
		for c: Vector2i in Rules.pattern_cover_cells(a, u.size, eff, u.range_pattern, board):
			attack[c] = true
	var landing_only := landing.duplicate()
	landing_only.erase(board.world_to_grid(u.position))
	var targets: Dictionary = targeting.compute_attackable(u, landing_only, eff)
	return {"eff_range": eff, "landing": landing, "attack": attack, "targets": targets}


## guard 守卫区间格集（查看敌人叠加层用，2026-11-29）：两角点归一化、含端点、越界裁剪——
## 与 ai_controller._ai_zone / 编辑器画布琥珀矩形同一口径；任一角未设置 → 空集（退化炮台无可视化对象）
func guard_zone(u: Unit) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if u.ai_area_a.x < 0 or u.ai_area_a.y < 0 or u.ai_area_b.x < 0 or u.ai_area_b.y < 0:
		return out
	var x1 := clampi(mini(u.ai_area_a.x, u.ai_area_b.x), 0, board.grid_width - 1)
	var y1 := clampi(mini(u.ai_area_a.y, u.ai_area_b.y), 0, board.grid_height - 1)
	var x2 := clampi(maxi(u.ai_area_a.x, u.ai_area_b.x), 0, board.grid_width - 1)
	var y2 := clampi(maxi(u.ai_area_a.y, u.ai_area_b.y), 0, board.grid_height - 1)
	for y in range(y1, y2 + 1):
		for x in range(x1, x2 + 1):
			out.append(Vector2i(x, y))
	return out


## 全体威胁并集（危险区用）：指定队伍每个存活单位跑 for_unit，取并集。
## 返回 {"cells": Array[Vector2i]（landing footprint 并集 ∪ attack 并集）,
##       "sources": Dictionary（危险格 -> 威胁它的单位列表，v1.5 悬停提示用）}
func union_all(team: String) -> Dictionary:
	var cells := {}
	var sources := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != team or u.hp <= 0:  # 尸体（阵亡演出中）不产生威胁
			continue
		var t: Dictionary = for_unit(u)
		for c: Vector2i in t["landing"]:
			for dy in range(u.size):
				for dx in range(u.size):
					_note(cells, sources, Vector2i(c.x + dx, c.y + dy), u)
		for c: Vector2i in t["attack"]:
			_note(cells, sources, c, u)
	var result: Array[Vector2i] = []
	for c: Vector2i in cells:
		result.append(c)
	return {"cells": result, "sources": sources}


## 并集登记：cells 去重收集格子；sources 记录来源单位（同格多敌人不覆盖，追加）
func _note(cells: Dictionary, sources: Dictionary, c: Vector2i, u: Unit) -> void:
	cells[c] = true
	if not sources.has(c):
		sources[c] = []
	(sources[c] as Array).append(u)
