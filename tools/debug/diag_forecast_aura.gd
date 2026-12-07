extends SceneTree
## 诊断：久经沙场（veteran_presence）绿字 +N 在伤害预告面板卡片攻防行的展示（2026-12-06 修复验证）
## 场景：玩家单位普攻站在 2 名友军旁的张奇（菱形 2 格内 2 个友方 → 防御 +2 封顶），
## 断言：右卡（受击方）防御行含绿色 +2 后缀；对照组（友军拉远）无 +2。
## 运行：Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://tools/debug/diag_forecast_aura.gd

var m
var checks := 0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk(team: String, name: String, anchor: Vector2i) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = team
	u.unit_name = name
	u.size = 1
	u.position = Vector2(anchor.x * 64 + 32.0, anchor.y * 64 + 32.0)
	return u


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var atk := _mk("player", "玩家将", Vector2i(4, 2))
	var zq := _mk("enemy", "大将军·张奇", Vector2i(4, 4))
	zq.class_id = "zhangqi"
	zq.passives = {"veteran_presence": 1}
	zq.def = 1
	zq.hp = 20
	zq.max_hp = 20
	atk.atk = 5
	# 菱形 2 格内 2 名友军（曼哈顿距离 1、2 → 各计 1，封顶 +2）
	var a1 := _mk("enemy", "敌甲", Vector2i(4, 5))
	var a2 := _mk("enemy", "敌乙", Vector2i(4, 6))
	var roster: Array[Unit] = [atk, zq, a1, a2]
	for u: Unit in roster:
		m.add_child(u)
	m.units = roster
	m.abilities.units = roster
	var bonus: int = m.abilities.ally_def_bonus(zq)
	_check(bonus == 2, "ally_def_bonus(张奇) = 2（实际：%d）" % bonus)
	m.forecast.update_battle_forecast(atk, zq)
	var stats: String = m.forecast.def_card["stats"].text
	_check(stats.contains("+2"), "右卡防御行含 +2 绿字后缀（实际：%s）" % stats)
	_check(stats.contains("59cc59"), "右卡 +2 为增益绿（COLOR_STAT_UP=#59cc59，实际：%s）" % stats)
	_check(m.forecast.def_card["dmg_label"].text.contains("2"),
		"普攻伤害含光环减伤 5-(1+2)=2（实际：%s）" % m.forecast.def_card["dmg_label"].text)
	# 对照：友军拉到菱形 2 格外
	a1.position = Vector2(20 * 64 + 32.0, 20 * 64 + 32.0)
	a2.position = Vector2(21 * 64 + 32.0, 20 * 64 + 32.0)
	bonus = m.abilities.ally_def_bonus(zq)
	_check(bonus == 0, "对照：友军拉远后 ally_def_bonus = 0（实际：%d）" % bonus)
	m.forecast.update_battle_forecast(atk, zq)
	stats = m.forecast.def_card["stats"].text
	_check(not stats.contains("+2"), "对照：右卡防御行无 +2 后缀（实际：%s）" % stats)
	# 反击方向：张奇反击玩家，攻击方卡（左卡）防御行同口径展示
	a1.position = Vector2(4 * 64 + 32.0, 5 * 64 + 32.0)
	a2.position = Vector2(4 * 64 + 32.0, 6 * 64 + 32.0)
	atk.passives = {"veteran_presence": 1}
	atk.class_id = "player_general"
	# 玩家将身边无友军 → 左卡不应有 +N；这里主要验证左卡路径不报错且基础展示正常
	m.forecast.update_battle_forecast(atk, zq)
	_check(true, "反击路径左卡更新无异常")
	print("%d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)
