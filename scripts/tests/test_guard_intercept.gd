extends SceneTree
## 护卫演出回归测试（P0 援护四拍：宣告→突进→承受→归位）：
## 场景①：近战普攻触发护卫——被保护者毫发无损、代伤数值=预估（预估=结算不破）、
##         演出结束后护卫逻辑坐标/朝向完全归位（反击/击退/溅射读到的都是真实站位）；
## 场景②：代伤致死——跳过归位不报错，死亡清理照常出列。
## 视觉表现（横幅/位移/飘字） headless 不可见，此处只锁逻辑不变量。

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


func _mk(team: String, name: String, anchor: Vector2i, sz: int) -> Unit:
	var u := Unit.new()
	u.cell_size = CS
	u.team = team
	u.unit_name = name
	u.size = sz
	u.position = Vector2(anchor.x * CS + CS / 2.0, anchor.y * CS + CS / 2.0)
	return u


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	# ---- 场景①：近战触发护卫 ----
	var atk := _mk("enemy", "袭击者", Vector2i(4, 4), 1)
	var tgt := _mk("player", "弓手", Vector2i(4, 5), 1)
	var grd := _mk("player", "重盾兵", Vector2i(5, 5), 1)
	grd.class_id = "heavy_guard"  # classes.json：重盾兵带 {"func":"guard","radius":2}
	for u: Unit in [atk, tgt, grd]:
		m.add_child(u)
	var roster: Array[Unit] = [atk, tgt, grd]
	m.units = roster
	m.abilities.units = roster  # guard_for 扫的是 abilities.units（main 注入的引用，替换后同步）
	tgt.hp = 10
	tgt.max_hp = 10
	grd.hp = 46
	grd.max_hp = 46
	_check(Rules.unit_distance(atk, tgt) == 1, "前置：攻击方与目标距离 1（近战）")
	# 纯查询必须 consume=false：默认 true 会消耗承伤次数，导致后续预估/结算都查不到护卫（每回合 1 次）
	_check(m.abilities.guard_for(tgt, false) == grd, "前置：guard_for 选中重盾兵代伤")
	# P2 预估面板护卫预告：悬停目标时中栏补充行标注实际承伤者
	m.forecast.update_battle_forecast(atk, tgt)
	_check(m.forecast.info.visible and m.forecast.info.text.contains("重盾兵"),
		"预估面板：护卫预告显示（\"%s\"）" % [m.forecast.info.text])
	var home_pos := grd.position
	# 2026-11-19 框架裁定：承伤按护卫【自身防御】重算（非原值转移），与结算/预估面板同口径
	var expect_dmg: int = m.resolver.calc_damage(atk, grd)
	await m.resolver.do_attack(atk, tgt)
	_check(tgt.hp == 10, "被保护者毫发无损（%d→%d）" % [10, tgt.hp])
	_check(grd.hp == 46 - expect_dmg, "代伤数值=预估（护卫自身防御重算，46→%d，期望 %d）" % [grd.hp, 46 - expect_dmg])
	_check(grd.position == home_pos, "演出结束逻辑坐标归位（%s）" % [grd.position])
	# 归位后 do_attack 的反击步会把受击方转向攻击者（所有承伤者的一致行为，先于 calc_counter 判定），
	# 故断言"面向攻击者"而非"恢复原朝向"；(5,5)→(4,4) = 主方向 x 负 = LEFT
	_check(grd.facing == Unit.Facing.LEFT, "承伤者收尾面向攻击者（facing=%d）" % [grd.facing])
	# ---- 场景②：代伤致死（跳过归位分支，不得挂死/报错）----
	var atk2 := _mk("enemy", "处刑者", Vector2i(8, 4), 1)
	var tgt2 := _mk("player", "祭司", Vector2i(8, 5), 1)
	var grd2 := _mk("player", "死士", Vector2i(9, 5), 1)
	grd2.class_id = "heavy_guard"
	for u: Unit in [atk2, tgt2, grd2]:
		m.add_child(u)
	var roster2: Array[Unit] = [atk2, tgt2, grd2]
	m.units = roster2
	m.abilities.units = roster2
	grd2.hp = 3
	grd2.max_hp = 3
	# P2 负向：摘掉护卫能力后，预估面板不再显示护卫预告
	grd2.class_id = ""
	m.forecast.update_battle_forecast(atk2, tgt2)
	_check(not m.forecast.info.visible, "预估面板：无护卫时不显示预告")
	grd2.class_id = "heavy_guard"  # 还原，继续致死场景
	await m.resolver.do_attack(atk2, tgt2)  # 能走到这里=协程未挂死
	_check(tgt2.hp == 10, "场景②：被保护者毫发无损")
	if is_instance_valid(grd2):
		_check(grd2.hp == 0, "场景②：护卫代伤致死（hp=%d）" % [grd2.hp])
	else:
		_check(true, "场景②：护卫已出列（queue_free 先于断言）")
	print("")
	if failures == 0:
		print("护卫演出测试：全绿，%d 项通过" % checks)
	else:
		print("护卫演出测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
