class_name GameManager
extends Node
## 回合状态机与胜负判定（阶段 3 起为回合状态唯一真相源）：
## 玩家回合 <-> 敌人回合，一方全灭时结束；game_over/winner/turn_no 全部收归本类
##（main 与各模块一律经 game_manager.* 读写，不再在 main 持有副本）。

enum Turn { PLAYER, ENEMY, OVER }

var current: Turn = Turn.PLAYER  # 当前回合归属
var turn_no := 1                 # 回合计数：敌人回合结束时 +1（一个完整敌我轮次 = 1 回合）
var winner := ""                 # 终局获胜方 team 名（"" = 未分胜负），存档与进度记录用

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
func judge(units: Array[Unit]) -> String:
	var has_player := false
	var has_enemy := false
	for u in units:
		if not is_instance_valid(u):
			continue
		if u.team == "player":
			has_player = true
		elif u.team == "enemy":
			has_enemy = true
	if not has_player:
		return "enemy"
	if not has_enemy:
		return "player"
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
