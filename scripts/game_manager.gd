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
# turn_limit = 回合上限（0 不限，超限判敌胜）；must_survive = 阵亡即败的单位名
var objectives: Dictionary = {"victory": "objective.eliminate_all", "defeat": "objective.all_wiped",
	"turn_limit": 0, "must_survive": []}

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


## 关卡目标注入（批次④）：main 在关卡数据确定后调用；缺省/缺失字段回退默认值（兼容无 objectives 旧关）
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
