extends SceneTree
## 弓兵 AI 实报复现/验证（2026-11-25"走到敌人面前不攻击"）：
## 合成弓兵（hollow_diamond 射程 2 + 蓄力一击）与玩家单位的各种站位，
## 逐场景打印行动结果（落点/是否出手），用于定位与钉死修复。
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_archer_repro.gd

var m
var checks := 0
var failures := 0
const CS := 64

func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk_bow(anchor: Vector2i) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = "enemy"
	u.unit_name = "弓兵"
	u.size = 1
	u.range = 2
	u.range_pattern = "hollow_diamond"
	u.move = 3
	u.atk = 4
	u.max_hp = 6
	u.hp = 6
	u.max_mp = 2
	u.mp = 2
	u.skills = ["charged_shot"]
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


func _mk_player(name: String, anchor: Vector2i, hp := 10) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = "player"
	u.unit_name = name
	u.size = 1
	u.range = 1
	u.range_pattern = "diamond"
	u.move = 3
	u.atk = 3
	u.max_hp = hp
	u.hp = hp
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var archer := _mk_bow(Vector2i(5, 4))
	var t := _mk_player("目标", Vector2i(5, 8))   # 下方 gap 4
	m.add_child(archer)
	m.add_child(t)
	var roster: Array[Unit] = [archer, t]
	m.units = roster
	m.targeting.units = roster
	m.threat_map.units = roster
	# 场景 1：gap 4（一回合可到射击环）→ 应后退/进至 gap 2 并攻击
	var hp0 := t.hp
	print("== 场景1：gap 4 开局 ==")
	await m._enemy_act(archer)
	var gap1: int = Rules.unit_distance(archer, t)
	print("  行动后 gap=%d 目标hp=%d->%d 弓兵位置=%s" % [gap1, hp0, t.hp, str(m.board.world_to_grid(archer.position))])
	_check(gap1 == 2, "场景1：弓兵落在射击环 gap=2（实际 %d）" % gap1)
	_check(t.hp < hp0, "场景1：目标掉血（出手）")

	# 场景 2：gap 6（够不着射击环，走兜底引导）→ 应停在 gap 3（旧代码也如此）
	var archer2 := _mk_bow(Vector2i(5, 4))
	var t2 := _mk_player("目标2", Vector2i(5, 10))
	m.add_child(archer2)
	m.add_child(t2)
	roster = [archer2, t2]
	m.units = roster
	m.targeting.units = roster
	m.threat_map.units = roster
	print("== 场景2：gap 6 开局（兜底引导） ==")
	await m._enemy_act(archer2)
	var gap2: int = Rules.unit_distance(archer2, t2)
	print("  行动后 gap=%d 位置=%s" % [gap2, str(m.board.world_to_grid(archer2.position))])
	_check(gap2 == 3, "场景2：兜底停在 gap=3（实际 %d）" % gap2)

	# 场景 3：玩家骑脸 gap 1（死角）→ 应退到 gap 2 并攻击
	var archer3 := _mk_bow(Vector2i(5, 4))
	var t3 := _mk_player("骑脸", Vector2i(5, 5))
	m.add_child(archer3)
	m.add_child(t3)
	roster = [archer3, t3]
	m.units = roster
	m.targeting.units = roster
	m.threat_map.units = roster
	var hp3 := t3.hp
	print("== 场景3：被骑脸 gap 1（死角） ==")
	await m._enemy_act(archer3)
	var gap3: int = Rules.unit_distance(archer3, t3)
	print("  行动后 gap=%d 目标hp=%d->%d 位置=%s" % [gap3, hp3, t3.hp, str(m.board.world_to_grid(archer3.position))])
	_check(gap3 == 2, "场景3：退出死角到 gap=2（实际 %d）" % gap3)
	_check(t3.hp < hp3, "场景3：目标掉血（出手）")

	print("")
	if failures == 0:
		print("弓兵复现测试：全绿，%d 项通过" % checks)
	else:
		print("弓兵复现测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
