extends SceneTree
## 冒烟：张奇召唤剑卫后久经沙场光环是否生效（真实启动 Battle0004 端到端）
## 运行：Godot_v4.7.2-stable_win64.exe --headless --path D:\game-01 -s res://tools/smoke_veteran_summon.gd
## 结果同时写入 res://_smoke_veteran.txt

var checks := 0
var failures := 0
var m: Main
var out := ""


func plog(s: String) -> void:
	out += s + "\n"
	print(s)


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		plog("  PASS  " + label)
	else:
		failures += 1
		plog("  FAIL  " + label)


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame

	# 找张奇
	var zq: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.character_id == "chr_zhangqi":
			zq = u
			break
	_check(zq != null, "张奇在场（character_id=chr_zhangqi）")
	if zq == null:
		_finish()
		return

	plog("  zq.team=%s talents=%s passives=%s mp=%d/%d pos=%s" % [
		zq.team, str(zq.talents), str(zq.passives), zq.mp, zq.max_mp, str(zq.anchor_cell())])

	var before := m.abilities.ally_def_bonus(zq)
	plog("  召唤前 ally_def_bonus = %d" % before)

	# ---- 显示层：状态面板防御槽应实时反映光环（绿色 +N 后缀，与地形同源合并） ----
	var panel := CharacterStatusPanel.new()
	panel.main = m
	panel.icon_db = m.icon_db
	root.add_child(panel)
	panel.build(root)
	var re := RegEx.new()
	re.compile("\\+(\\d+)")
	var suffix_of := func(u: Unit) -> int:
		panel.open_unit(u)
		var t: String = panel._stat_values["def"].text
		var mm := re.search(t)
		return int(mm.get_string(1)) if mm != null else 0
	var before_suffix: int = suffix_of.call(zq)
	plog("  面板防御槽：召唤前 = 基础%d +%d（地形），文本 = %s" % [
		zq.eff_def(), before_suffix, panel._stat_values["def"].text])

	# 触发召唤（与回合开始回蓝后同一入口）
	zq.mp = zq.max_mp
	m._try_summon_full_mp(zq)
	await process_frame

	var after_suffix: int = suffix_of.call(zq)
	var aura_now := m.abilities.ally_def_bonus(zq)
	plog("  面板防御槽：召唤后 = 基础%d +%d（地形+%d 光环），文本 = %s" % [
		zq.eff_def(), after_suffix, aura_now, panel._stat_values["def"].text])
	_check(after_suffix - before_suffix == aura_now and aura_now == 2,
		"面板防御槽实时显示光环（2+2=4 口径）")

	# 统计张奇菱形1格内的友方（含召唤物）
	var adjacent := 0
	var wardens := 0
	for a: Unit in m.units:
		if not is_instance_valid(a) or a == zq or a.team != zq.team or a.hp <= 0:
			continue
		var d: Vector2i = a.anchor_cell() - zq.anchor_cell()
		if absi(d.x) + absi(d.y) <= 1:
			adjacent += 1
			if a.character_id == "chr_sword_warden" or a.class_id == "sword_warden":
				wardens += 1
	plog("  召唤后张奇邻格友方=%d（剑卫=%d）" % [adjacent, wardens])
	for a: Unit in m.units:
		if is_instance_valid(a) and a != zq and a.character_id == "chr_sword_warden":
			plog("  剑卫 team=%s hp=%d pos=%s" % [a.team, a.hp, str(a.anchor_cell())])

	var after := m.abilities.ally_def_bonus(zq)
	plog("  召唤后 ally_def_bonus = %d（邻格=%d 期望 min(2, 邻格数)）" % [after, adjacent])
	_check(after == mini(2, adjacent), "召唤后光环 = min(2, 邻格友方数)")

	# 承伤口径：造一个玩家攻方打张奇（20 攻），对比召唤前后伤害
	var foe := Unit.new()
	foe.cell_size = m.board.cell_size
	foe.team = "player"
	foe.unit_name = "测试攻方"
	foe.atk = 20
	foe.hp = 30
	foe.max_hp = 30
	foe.class_id = ""
	foe.position = m.board.grid_to_world(zq.anchor_cell() + Vector2i(3, 0))
	m.add_child(foe)
	m.units.append(foe)
	var dmg := m.resolver.calc_damage(foe, zq)
	plog("  calc_damage(攻20, 张奇) = %d（eff_def=%d + 光环=%d → 期望 %d）" % [
		dmg, zq.eff_def(), after, maxi(0, 20 - zq.eff_def() - after)])
	_check(dmg == maxi(0, 20 - zq.eff_def() - after), "承伤公式计入光环")
	m.units.erase(foe)
	foe.queue_free()

	_finish()


func _finish() -> void:
	plog("checks=%d failures=%d" % [checks, failures])
	var f := FileAccess.open("res://_smoke_veteran.txt", FileAccess.WRITE)
	f.store_string(out)
	f.close()
	quit(1 if failures > 0 else 0)
