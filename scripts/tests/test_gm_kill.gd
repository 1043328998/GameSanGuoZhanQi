extends SceneTree
## GM 击杀指令测试（2026-11-29）：main.gm_kill_unit_at 锁行为
## ① 空格拒绝：返回 false，零副作用
## ② 指定格单位无条件致死：hp=0 且 dying/出列——护盾直清不走 take_damage（不畏死也拦不住）
## ③ 选中态不悬空：被击杀的选中单位自动取消选中
## ④ 悔棋快照拍取：history_size +1，末帧标签 = "GM 击杀 · {name}"（误杀可回溯）
## ⑤ 延迟出列：有动画单位 dying 期间仍占格，播完（0.9s+）才 erase
##
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_gm_kill.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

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


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	# 防 must_survive 误判终局（同 test_ai_types 口径）；保留 kill_units 由"替死敌"兜底
	m.game_manager.objectives["must_survive"] = []

	# 找一个离我方够远的合法空格放"替死敌"：保证击杀目标后场上仍有敌人，不触发胜利终局
	var dummy: Unit = null
	for y: int in m.board.grid_height:
		for x: int in m.board.grid_width:
			var c := Vector2i(x, y)
			if Rules.birth_valid(c, 1, m.board, m.units):
				dummy = m.gm_spawn_unit({"x": c.x, "y": c.y, "team": "enemy", "name": "替死敌",
					"hp": 999, "atk": 1, "move": 1, "range": 1})
				break
		if dummy != null:
			break
	_check(dummy != null, "替死敌已就位（保证击杀后不终局）")

	# 目标 = 场上既有的第一个敌人（非替死敌）
	var victim: Unit = null
	for u: Unit in m.units:
		if u.team == "enemy" and u != dummy:
			victim = u
			break
	_check(victim != null, "找到击杀目标")
	if victim == null or dummy == null:
		_finish()
		return

	# ---- ① 空格拒绝 ----
	var empty_cell := Vector2i(-1, -1)
	for y: int in m.board.grid_height:
		for x: int in m.board.grid_width:
			var c := Vector2i(x, y)
			if m.board.is_in_bounds(c) and Rules.unit_at(c, m.units) == null \
					and Rules.birth_valid(c, 1, m.board, m.units):
				empty_cell = c
				break
		if empty_cell.x >= 0:
			break
	if empty_cell.x >= 0:
		var units_before: int = m.units.size()
		var ok_empty: bool = await m.gm_kill_unit_at(empty_cell)
		_check(not ok_empty, "① 空格击杀拒绝（返回 false）")
		_check(m.units.size() == units_before, "① 空格击杀零副作用")
	else:
		_check(false, "① 找不到空格（棋盘过满？）")

	# ---- ②③④ 选中 + 上盾 + 击杀 ----
	victim.shield = 50  # GM 击杀直清护盾不走 take_damage：不畏死/护盾都不构成豁免
	m._select_unit(victim)
	var hist_before: int = m.battle_undo.history_size()
	var vname: String = victim.unit_name
	var vcell: Vector2i = victim.anchor_cell()
	var ok: bool = await m.gm_kill_unit_at(vcell)
	_check(ok, "② 击杀成功返回 true")
	_check(victim.hp == 0, "② 目标 hp=0（shield=50 也未拦住）")
	_check(victim.dying or not m.units.has(victim), "② dying 标记或已出列")
	_check(m.selected == null, "③ 被击杀的选中单位自动取消选中")
	_check(m.battle_undo.history_size() == hist_before + 1, "④ 悔棋时间线 +1 帧")
	var hist: Array = m.battle_undo.history()
	_check(not hist.is_empty() and str(hist[hist.size() - 1]["label"]) == "GM 击杀 · " + vname,
		"④ 末帧标签 = GM 击杀 · %s" % vname)

	# ---- ⑤ 延迟出列：动画单位 dying 期间仍占格，0.9s 播完才 erase ----
	if victim.dying:
		_check(Rules.unit_at(vcell, m.units) == victim, "⑤ dying 期间尸体仍占格")
		await create_timer(1.3).timeout
	_check(not is_instance_valid(victim) or not m.units.has(victim), "⑤ 死亡动画播完已出列")
	_check(Rules.unit_at(vcell, m.units) == null, "⑤ 格子已释放")

	_finish()


func _finish() -> void:
	print("GM 击杀测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)
