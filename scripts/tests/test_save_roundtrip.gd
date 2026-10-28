extends SceneTree
## 存档 roundtrip 回归测试（台账 #26 的护栏）：
## ① 快照往返：制造有差异的状态 → 保存 → 模拟生产读档路径（pending_load + 重建 Main 实例）
##    → 新实例的单位/回合状态必须与保存时逐字段一致。
##    （2026-10-29 实锤 bug：restore_battle_state 引用 main.end_turn_button（已迁 HUD）导致读档抛错，
##    恰落在唯一没有自动化测试的核心流程——本文件补上后同类漏改会被立即捕获）
## ② v1 旧档迁移：缺 size/sprite_id 的旧格式档经 _migrate_v1_to_v2 补默认值后可读
##
## 注意：本测试会真实读写 user://savegame.json。前置先把玩家真实存档读进内存、结束时原样写回，
## 避免开发者本地存档被测试覆盖。
##
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_save_roundtrip.gd

const SAVE_PATH := "user://savegame.json"

var m
var checks := 0
var failures := 0
var _orig_save_text := ""   # 玩家真实存档内容（"" = 测试前无存档）
var _had_save := false


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _backup_save() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		_had_save = true
		var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
		_orig_save_text = f.get_as_text()
		f.close()


func _restore_save() -> void:
	if _had_save:
		var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		f.store_string(_orig_save_text)
		f.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


func _run() -> void:
	_backup_save()
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.board == null or m.units.is_empty():
		_check(false, "前置：主场景世界构建成功")
		_finish()
		return
	_check(true, "前置：主场景世界构建成功")

	# 制造"有信息量"的状态：掉血 / 置行动标记 / 推进两回合——存档必须原样带过去
	for u: Unit in m.units:
		if is_instance_valid(u):
			u.hp = maxi(1, u.hp - 3)
			u.moved = true
	m.game_manager.advance_turn()
	m.game_manager.advance_turn()
	var expected := _snapshot_state(m)

	m.saver.save_game()
	_check(FileAccess.file_exists(SAVE_PATH), "保存：存档文件已写入")

	# 模拟生产读档路径：Main.pending_load（static）+ 重建实例，
	# 新实例 _ready 检测标志后走"从存档构建世界 → restore_battle_state"全链
	m.queue_free()
	await process_frame
	Main.pending_load = true
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.board == null:
		_check(false, "读档：新实例世界构建成功（pending_load 路径）")
		_finish()
		return
	_check(Main.pending_load == false, "读档：pending_load 已复位")

	# ① 快照往返：逐字段比对（单位字段级 + 回合状态级）
	var actual := _snapshot_state(m)
	_check(actual == expected, "roundtrip：新实例状态与保存时基线逐字段一致")
	if actual != expected:
		print("    基线: %s" % str(expected))
		print("    实际: %s" % str(actual))
	_check(m.game_manager.turn_no == 3, "roundtrip：回合计数随存档还原（=3）")
	_check(m.busy == false, "roundtrip：busy 复位")

	# ② v1 旧档迁移：craft 一个缺 size/sprite_id 的 v1 档，验证迁移钩子补默认值
	var v1 := {"version": 1, "battle": {"level_path": "res://levels/level_01.json", "units": [
		{"team": "player", "name": "旧单位", "x": 1, "y": 1, "hp": 10}]}}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(v1))
	f.close()
	var migrated: Dictionary = m.saver.load_battle_from_save()
	_check(not migrated.is_empty(), "迁移：v1 旧档可读")
	if not migrated.is_empty() and not migrated["units"].is_empty():
		var u0: Dictionary = migrated["units"][0]
		_check(int(u0.get("size", -1)) == 1, "迁移：size 缺省补 1")
		_check(str(u0.get("sprite_id", "X")) == "", "迁移：sprite_id 缺省补空串")

	_finish()


## 可比对的状态快照：单位最终结算值按保存顺序排列 + 回合状态组
func _snapshot_state(target: Object) -> Array:
	var units_state: Array = []
	for u: Unit in target.units:
		if not is_instance_valid(u):
			continue
		var c: Vector2i = target.board.world_to_grid(u.position)
		units_state.append({
			"team": u.team, "name": u.unit_name, "x": c.x, "y": c.y,
			"hp": u.hp, "max_hp": u.max_hp, "mp": u.mp, "max_mp": u.max_mp,
			"atk": u.atk, "def": u.def, "move": u.move, "range": u.range,
			"skill": u.skill, "speed": u.speed, "level": u.level,
			"skills": u.skills.duplicate(), "cooldowns": u.cooldowns.duplicate(),
			"moved": u.moved, "mp_regen_bonus": u.mp_regen_bonus,
		})
	return [units_state, target.game_manager.turn_no, target.game_manager.current,
		target.game_manager.winner, target.game_manager.game_over]


func _finish() -> void:
	m.queue_free()
	_restore_save()
	print("")
	if failures == 0:
		print("存档 roundtrip 测试：全绿，%d 项通过" % checks)
	else:
		print("存档 roundtrip 测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
