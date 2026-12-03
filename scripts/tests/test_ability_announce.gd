extends SceneTree
## 能力宣告/能力预告回归测试（2026-11-21 框架）：
## ① 攻击前加成明细：奔袭（攻击前移动≥4 攻击+1）/蓄势（未移动 +1）/反骑兵——每次攻击独立判定，
##    明细（attack_bonus_entries）与求和（attack_bonus）同一份口径，calc_damage 实测差额 = 明细值；
##    反击加成（枪林 counter_up）不混入主动攻击明细；
## ② 伤害预告面板：满足条件时攻击方卡片点亮加成明细行（"+1 奔袭"），不满足时隐藏；
## ③ 结算演出不挂死：正手前的攻击前宣告 + 命中后的攻击后宣告（千里奔袭回血生效/未达阈值不回血）。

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


func _mk(team: String, name: String, anchor: Vector2i) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = team
	u.unit_name = name
	u.size = 1
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


func _names(entries: Array) -> Array:
	var out: Array = []
	for e: Dictionary in entries:
		out.append(str(e["name"]))
	return out


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var atk := _mk("player", "骑士", Vector2i(4, 4))
	var tgt := _mk("enemy", "步兵", Vector2i(4, 5))
	for u: Unit in [atk, tgt]:
		m.add_child(u)
	var roster: Array[Unit] = [atk, tgt]
	m.units = roster
	m.abilities.units = roster  # abilities.units 是 main 注入的引用，替换后同步（同 test_guard_intercept）
	atk.talents = {"raid_charge": 1, "steady_shot": 1, "cavalry_hunter": 1, "spear_forest": 1}
	atk.atk = 10
	atk.max_hp = 30
	atk.hp = 20
	tgt.def = 2
	tgt.hp = 20
	tgt.max_hp = 20
	# ---- ① 攻击前加成明细：每次攻击独立判定 ----
	atk.moved_cells = 4  # 奔袭 threshold=4
	var e4: Array = m.abilities.attack_bonus_entries(atk, tgt)
	_check(_names(e4) == ["奔袭"], "移动4格：明细仅奔袭（实际 %s）" % [_names(e4)])
	_check(m.abilities.attack_bonus(atk, tgt) == 1, "移动4格：attack_bonus=1")
	atk.moved_cells = 2
	var e2: Array = m.abilities.attack_bonus_entries(atk, tgt)
	_check(e2.is_empty(), "移动2格：明细为空（奔袭不触发）")
	_check(m.abilities.attack_bonus(atk, tgt) == 0, "移动2格：attack_bonus=0")
	atk.moved_cells = 0
	var e0: Array = m.abilities.attack_bonus_entries(atk, tgt)
	_check(_names(e0) == ["蓄势"], "移动0格：明细仅蓄势（实际 %s）" % [_names(e0)])
	# 反骑兵：目标为骑兵才命中；枪林（counter_up）不混进主动攻击明细
	atk.moved_cells = 2
	tgt.class_id = "light_cavalry"
	var ec: Array = m.abilities.attack_bonus_entries(atk, tgt)
	_check(_names(ec) == ["反骑兵"] and int(ec[0]["bonus"]) == 2, "目标骑兵：明细仅反骑兵+2（实际 %s）" % [_names(ec)])
	tgt.class_id = ""
	_check(not _names(m.abilities.attack_bonus_entries(atk, tgt)).has("枪林"), "枪林（反击加成）不混入主动攻击明细")
	# 明细 = 结算差额：calc_damage 走 attack_bonus（同一份明细求和）
	atk.moved_cells = 4
	var d4: int = m.resolver.calc_damage(atk, tgt)
	atk.moved_cells = 2
	var d2: int = m.resolver.calc_damage(atk, tgt)
	_check(d4 - d2 == 1, "预估差额=奔袭加成（%d - %d = 1）" % [d4, d2])
	# ---- ② 伤害预告面板：满足条件点亮加成明细行 ----
	atk.moved_cells = 4
	m.forecast.update_battle_forecast(atk, tgt)
	var bonus: RichTextLabel = m.forecast.atk_card["bonus"]
	_check(bonus.visible and bonus.text.contains("奔袭") and bonus.text.contains("+1"),
		"预告：移动4格显示\"+1 奔袭\"（实际 %s）" % [bonus.text])
	atk.moved_cells = 2
	m.forecast.update_battle_forecast(atk, tgt)
	_check(not bonus.visible, "预告：移动2格明细行隐藏")
	atk.moved_cells = 0
	m.forecast.update_battle_forecast(atk, tgt)
	_check(bonus.visible and bonus.text.contains("蓄势"), "预告：移动0格显示\"+1 蓄势\"（实际 %s）" % [bonus.text])
	# ---- ③ 结算演出：攻击前/后宣告不挂死 + 千里奔袭按阈值回血 ----
	var atk2 := _mk("player", "游骑", Vector2i(6, 4))
	var tgt2 := _mk("enemy", "卫戍", Vector2i(6, 5))
	atk2.talents = {"raid_rush": 1}  # 千里奔袭：移动≥4 命中后回血 4（用户调参后口径）
	atk2.atk = 10
	atk2.max_hp = 30
	atk2.hp = 20
	tgt2.def = 2
	tgt2.atk = 0  # 关闭反击干扰：0 伤害照常反击（2026-11-20 规则），回血断言读数干净
	tgt2.hp = 20
	tgt2.max_hp = 20
	for u: Unit in [atk2, tgt2]:
		m.add_child(u)
	var roster2: Array[Unit] = [atk2, tgt2]
	m.units = roster2
	m.abilities.units = roster2
	atk2.moved_cells = 4
	var expect_dmg: int = m.resolver.calc_damage(atk2, tgt2)
	await m.resolver.do_attack(atk2, tgt2)  # 能走到这里=正手前宣告/命中后宣告协程未挂死
	_check(tgt2.hp == 20 - expect_dmg, "普攻伤害=预估（20→%d，期望 %d）" % [tgt2.hp, 20 - expect_dmg])
	_check(atk2.hp == 24, "千里奔袭命中后回血 4（20→%d）" % [atk2.hp])
	var atk3 := _mk("player", "游骑二", Vector2i(8, 4))
	var tgt3 := _mk("enemy", "卫戍二", Vector2i(8, 5))
	atk3.talents = {"raid_rush": 1}
	atk3.atk = 10
	atk3.max_hp = 30
	atk3.hp = 20
	tgt3.def = 2
	tgt3.atk = 0  # 关闭反击干扰
	tgt3.hp = 20
	tgt3.max_hp = 20
	for u: Unit in [atk3, tgt3]:
		m.add_child(u)
	var roster3: Array[Unit] = [atk3, tgt3]
	m.units = roster3
	m.abilities.units = roster3
	atk3.moved_cells = 2  # 未达阈值 4
	await m.resolver.do_attack(atk3, tgt3)
	_check(atk3.hp == 20, "移动2格未达阈值：千里奔袭不回血（hp=%d）" % [atk3.hp])
	print("")
	if failures == 0:
		print("能力宣告测试：全绿，%d 项通过" % checks)
	else:
		print("能力宣告测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
