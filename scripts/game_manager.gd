class_name GameManager
extends Node
## 回合状态机与胜负判定：玩家回合 <-> 敌人回合，一方全灭时结束

enum Turn { PLAYER, ENEMY, OVER }

var current: Turn = Turn.PLAYER  # 当前回合归属

signal turn_changed(turn: Turn)
signal game_over(winner: String)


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


## 胜负判定：传入当前存活单位列表，返回获胜方 team 名，"" 表示未分胜负
func judge(units: Array) -> String:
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


## 终局：冻结状态机
func finish(winner: String) -> void:
	current = Turn.OVER
	game_over.emit(winner)
