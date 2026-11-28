class_name GameManager
extends Node
## 回合状态机与胜负判定（阶段 3 起为回合状态唯一真相源）：
## 玩家回合 <-> 敌人回合，一方全灭时结束；game_over/winner/turn_no 全部收归本类
##（main 与各模块一律经 game_manager.* 读写，不再在 main 持有副本）。

enum Turn { PLAYER, ENEMY, OVER }

var current: Turn = Turn.PLAYER  # 当前回合归属
var turn_no := 1                 # 回合计数：敌人回合结束时 +1（一个完整敌我轮次 = 1 回合）
var winner := ""                 # 终局获胜方 team 名（"" = 未分胜负），存档与进度记录用
# 关卡目标（批次④，关卡 JSON objectives 字段，setup_objectives 注入）：
# victory/defeat = TextDB key（objective.*，批次⓪起；旧档直存中文也由 HUD 原样显示兼容）；
# turn_limit = 回合上限（0 不限，超限判敌胜）；must_survive = 阵亡即败的单位名；
# win/lose = 机器判定条件（objectives v2，2026-11-21）：展示层（victory/defeat 文案键）与判定层分离，
# 缺省 eliminate_all / all_wiped = 旧关卡行为逐字不变；win.type ∈ eliminate_all / kill_units /
# survive_turns / reach_cell（结构化胜负条件见 docs/战役系统设计方案.md §10.1）
var objectives: Dictionary = {"victory": "objective.eliminate_all", "defeat": "objective.all_wiped",
	"turn_limit": 0, "must_survive": [],
	"win": {"type": "eliminate_all"}, "lose": {"type": "all_wiped"}}

## 终局标志（派生量）：状态机进入 OVER 即终局，禁止赋值——终局走 finish()
var game_over: bool:
	get:
		return current == Turn.OVER

signal turn_changed(turn: Turn)
signal game_over_signal(winner: String)


## 进入敌人回合
func start_enemy_turn() -> void:
	if current == Turn.OVER:
		return
	current = Turn.ENEMY
	turn_changed.emit(current)


## 进入玩家回合
func start_player_turn() -> void:
	if current == Turn.OVER:
		return
	current = Turn.PLAYER
	turn_changed.emit(current)


## 一个完整敌我轮次结束：回合计数 +1（main 敌人回合收尾调用）
func advance_turn() -> void:
	turn_no += 1


## 胜负判定：传入当前存活单位列表，返回获胜方 team 名，"" 表示未分胜负
## 规则集 = 基础全灭判定 + 目标扩展（批次④）：must_survive 名单单位全部失踪（阵亡）判敌胜
## + objectives v2 结构化胜利（2026-11-21）：survive_turns 读回合计数（回合边界 advance 后必越过），
## kill_units 查 ref 锚点单位全阵亡，reach_cell 查目标格被指定队伍占据；敌方全灭恒为玩家胜（ universal 兜底）
## 存活口径 = hp>0：阵亡演出中的尸体（死亡动画播完前延迟出列，2026-11-20）不算存活
func judge(units: Array[Unit]) -> String:
	var has_player := false
	var has_enemy := false
	for u in units:
		if not is_instance_valid(u) or u.hp <= 0:
			continue
		if u.team == "player":
			has_player = true
		elif u.team == "enemy":
			has_enemy = true
	if not has_player:
		return "enemy"
	# objectives v2：结构化胜利判定（win.type）
	var w: Dictionary = objectives.get("win", {"type": "eliminate_all"})
	match str(w.get("type", "eliminate_all")):
		"survive_turns":
			if turn_no > int(w.get("turns", 0)):
				return "player"
		"kill_units":
			if _kill_refs_done(units, w.get("unit_refs", [])):
				return "player"
		"reach_cell":
			if _reach_cell_met(units, w):
				return "player"
	if not has_enemy:
		return "player"
	# 护送/主角存活类目标：名单单位阵亡（出列或 hp<=0 演出中）即判负
	for name: Variant in objectives.get("must_survive", []):
		var alive := false
		for u in units:
			if is_instance_valid(u) and u.hp > 0 and u.unit_name == str(name):
				alive = true
				break
		if not alive:
			return "enemy"
	return ""


## kill_units 胜利：unit_refs 锚点单位全部不在存活名单上（阵亡/出列）。空 refs = 配置错，
## 永不触发（setup_objectives 归一时已告警）；锚点单位从未上场视同已阵亡——refs 合法性由
## sync_catalogs 静态校验兜底（unit_refs 必须命中本关 units[].ref）
func _kill_refs_done(units: Array[Unit], refs: Array) -> bool:
	if refs.is_empty():
		return false
	for rid: Variant in refs:
		var found := false
		for u in units:
			if is_instance_valid(u) and u.hp > 0 and u.ref_id == str(rid):
				found = true
				break
		if found:
			return false
	return true


## reach_cell 胜利：team（缺省 player）存活单位的 footprint 占据目标格；all=true 需占满全部
## 目标格（占领/会合），all=false 任一即可（抵达/逃脱）。cells 空 = 配置错，永不触发
func _reach_cell_met(units: Array[Unit], w: Dictionary) -> bool:
	var targets: Array = w.get("cells", [])
	if targets.is_empty():
		return false
	var team := str(w.get("team", "player"))
	var need_all := bool(w.get("all", true))
	var occupied := {}
	for u in units:
		if not is_instance_valid(u) or u.hp <= 0 or u.team != team:
			continue
		for c: Vector2i in u.footprint_cells():
			occupied[c] = true
	var hit := 0
	for t: Variant in targets:
		if t is Vector2i and occupied.has(t):
			hit += 1
	return hit == targets.size() if need_all else hit > 0


## 关卡目标注入（批次④）：main 在关卡数据确定后调用；缺省/缺失字段回退默认值（兼容无 objectives 旧关）。
## objectives v2（2026-11-21）：win/lose 结构化字段读入归一——非字典/未知 type 回退缺省并告警，
## 参数缺失回退安全值（kill_units 空 refs / reach_cell 空 cells 恒不触发，配错不白给胜利）
func setup_objectives(defs: Variant) -> void:
	if typeof(defs) != TYPE_DICTIONARY:
		return
	objectives = {
		"victory": str(defs.get("victory", "objective.eliminate_all")),
		"defeat": str(defs.get("defeat", "objective.all_wiped")),
		"turn_limit": maxi(0, int(defs.get("turn_limit", 0))),
		"must_survive": defs.get("must_survive", []),
	}
	if typeof(objectives["must_survive"]) != TYPE_ARRAY:
		objectives["must_survive"] = []
	objectives["win"] = _norm_win(defs.get("win", {}))
	objectives["lose"] = _norm_lose(defs.get("lose", {}))


## win 条件归一：缺省/非字典 = eliminate_all；未知 type 告警回退；参数按类型清洗
func _norm_win(v: Variant) -> Dictionary:
	if typeof(v) != TYPE_DICTIONARY:
		return {"type": "eliminate_all"}
	var t := str((v as Dictionary).get("type", "eliminate_all"))
	match t:
		"eliminate_all":
			return {"type": "eliminate_all"}
		"kill_units":
			var refs: Array = []
			for r: Variant in (v as Dictionary).get("unit_refs", []):
				var s := str(r)
				if s != "" and not refs.has(s):
					refs.append(s)
			if refs.is_empty():
				push_warning("objectives.win.kill_units 缺少 unit_refs，该胜利条件永不触发")
			return {"type": "kill_units", "unit_refs": refs}
		"survive_turns":
			var turns := maxi(1, int((v as Dictionary).get("turns", 0)))
			return {"type": "survive_turns", "turns": turns}
		"reach_cell":
			var cells: Array = []
			for c: Variant in (v as Dictionary).get("cells", []):
				if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2:
					var cell := Vector2i(int(c[0]), int(c[1]))
					if not cells.has(cell):
						cells.append(cell)
			if cells.is_empty():
				push_warning("objectives.win.reach_cell 缺少 cells，该胜利条件永不触发")
			var team := str((v as Dictionary).get("team", "player"))
			return {"type": "reach_cell", "team": team, "cells": cells,
				"all": bool((v as Dictionary).get("all", true))}
	push_warning("objectives.win 未知类型 '%s'，回退 eliminate_all" % t)
	return {"type": "eliminate_all"}


## lose 条件归一：一期仅 all_wiped（must_survive / turn_limit 走既有字段并入判负管线，语义不变）；
## 未知 type 告警回退 all_wiped
func _norm_lose(v: Variant) -> Dictionary:
	if typeof(v) != TYPE_DICTIONARY:
		return {"type": "all_wiped"}
	var t := str((v as Dictionary).get("type", "all_wiped"))
	if t != "all_wiped":
		push_warning("objectives.lose 未知类型 '%s'，回退 all_wiped" % t)
	return {"type": "all_wiped"}


## 回合上限判定（批次④）：回合计数超过上限 → 敌胜（限时关卡的失败条件）；0 = 不限
func check_turn_limit() -> String:
	var limit: int = int(objectives.get("turn_limit", 0))
	if limit > 0 and turn_no > limit:
		return "enemy"
	return ""


## 终局：冻结状态机并广播
func finish(winner_: String) -> void:
	winner = winner_
	current = Turn.OVER
	game_over_signal.emit(winner)


## 读档一次写全回合状态（阶段 3）：回合计数 / 获胜方 / 回合归属
## over=true 走 finish 广播终局（复现终局冻结态）；否则按 turn 字段直置归属
##（读档不广播 turn_changed——无监听者，UI 由 save_system 直接驱动）
func restore(turn: String, turn_no_: int, winner_: String, over: bool) -> void:
	turn_no = turn_no_
	winner = winner_
	if over:
		finish(winner)
	elif turn == "enemy":
		current = Turn.ENEMY
	else:
		current = Turn.PLAYER
