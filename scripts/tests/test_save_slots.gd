extends SceneTree
## 存档槽（存读档列表化 2026-11-01）回归测试：
## ① 保存到指定槽位 → list_slots 元数据正确（关卡名/回合数/敌我存活数）
## ② 槽位 roundtrip：保存 → 改状态 → 经 pending_load_path 生产路径重建 → 状态逐字段还原
## ③ 覆盖保存：同槽再存，元数据跟随最新
## ④ 删除槽位：文件移除、列表标记空
## ⑤ 旧版单存档自动迁移：savegame.json 的 battle 段搬进槽位 1，progress 保留、battle 剥离
## ⑥ 损坏槽位：JSON 非法 → valid=false，读取返回 {}
##
## 注意：真实读写 user://savegame.json 与 user://save_slots/，前置备份、结束原样写回（同 test_save_roundtrip）。
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_save_slots.gd

const SAVE_PATH := "user://savegame.json"

var m
var checks := 0
var failures := 0
var _orig_save_text := ""
var _had_save := false
var _orig_slots := {}


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _backup_all() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		_had_save = true
		_orig_save_text = FileAccess.get_file_as_string(SAVE_PATH)
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR)):
		for name: String in DirAccess.get_files_at(SaveSystem.SLOTS_DIR):
			_orig_slots[name] = FileAccess.get_file_as_string(SaveSystem.SLOTS_DIR + name)


func _restore_all() -> void:
	if _had_save:
		var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		f.store_string(_orig_save_text)
		f.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	var cur := DirAccess.get_files_at(SaveSystem.SLOTS_DIR) \
		if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR)) \
		else PackedStringArray()
	for name: String in cur:
		if _orig_slots.has(name):
			var f2 := FileAccess.open(SaveSystem.SLOTS_DIR + name, FileAccess.WRITE)
			f2.store_string(_orig_slots[name])
			f2.close()
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR + name))
	for name: String in _orig_slots.keys():
		if not cur.has(name):
			var f3 := FileAccess.open(SaveSystem.SLOTS_DIR + name, FileAccess.WRITE)
			f3.store_string(_orig_slots[name])
			f3.close()


func _wipe_all() -> void:
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR)):
		for name: String in DirAccess.get_files_at(SaveSystem.SLOTS_DIR):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR + name))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


func _run() -> void:
	_backup_all()
	_wipe_all()  # 清场：槽位全部删除 + savegame.json 移除（结束 _restore_all 原样写回）
	# 钉死启动关（同 test_ai_turn 口径）：GM 默认关可能指向布阵关，相位 busy 会拒存致全红
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.board == null or m.units.is_empty():
		_check(false, "前置：主场景世界构建成功")
		_finish()
		return
	_check(true, "前置：主场景世界构建成功")
	# 启动关若无布阵段（Battle0001 无 deploy）则守卫跳过；有则快速布阵确认开战，解除 busy 冻结
	# （本套件测的是战斗中存读档；存档点在确认之后，不碰布阵相位守卫）
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
		_check(m.deploy_panel == null and not m.busy, "前置：布阵相位已确认开战")

	# ① 保存到槽位 3 → 元数据
	m.saver.save_game(3)
	var slots: Array[Dictionary] = m.saver.list_slots()
	_check(bool(slots[2]["exists"]) and bool(slots[2]["valid"]), "列表：槽位3 已写入且有效")
	_check(str(slots[2]["level_name"]) == m.level_name, "列表：槽位3 关卡名与当前一致")
	_check(int(slots[2]["turn_no"]) == m.game_manager.turn_no, "列表：槽位3 回合计数与当前一致")
	_check(int(slots[2]["player_count"]) > 0 and int(slots[2]["enemy_count"]) > 0,
		"列表：槽位3 敌我存活数统计正确")
	_check(not bool(slots[0]["exists"]) and not bool(slots[7]["exists"]),
		"列表：未使用的槽位 1/8 标记为空")

	# ② 槽位 roundtrip：改状态 → 存槽位 1 → 生产读档路径重建 → 逐字段还原
	for u: Unit in m.units:
		if is_instance_valid(u):
			u.hp = maxi(1, u.hp - 2)
			u.moved = true
	m.game_manager.advance_turn()
	m.game_manager.advance_turn()
	var expected := _snapshot_state(m)
	m.saver.save_game(1)
	m.queue_free()
	await process_frame
	Main.pending_load = true
	Main.pending_load_path = SaveSystem.slot_path(1)
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.board == null:
		_check(false, "roundtrip：新实例世界构建成功")
		_finish()
		return
	_check(Main.pending_load == false and Main.pending_load_path == "",
		"roundtrip：pending_load / pending_load_path 均已复位")
	_check(_snapshot_state(m) == expected, "roundtrip：槽位1 读档后状态逐字段一致")
	_check(m.game_manager.turn_no == 3, "roundtrip：回合计数随存档还原（=3）")

	# ③ 覆盖保存：同槽再存，元数据跟随最新
	m.game_manager.advance_turn()
	var turn_now: int = m.game_manager.turn_no
	m.saver.save_game(3)
	slots = m.saver.list_slots()
	_check(int(slots[2]["turn_no"]) == turn_now, "覆盖：槽位3 元数据已更新为最新回合")

	# ④ 删除槽位
	_check(m.saver.delete_slot(3), "删除：槽位3 删除返回成功")
	slots = m.saver.list_slots()
	_check(not bool(slots[2]["exists"]) and not bool(slots[2]["valid"]),
		"删除：槽位3 列表标记为空")
	_check(not m.saver.delete_slot(3), "删除：再次删除返回失败（文件已不存在）")

	# ⑤ 旧版单存档自动迁移：craft 带 battle+progress 的旧 savegame.json（槽位1已占用→不动；
	#    先删槽位1模拟"老玩家首次打开列表"）
	m.saver.delete_slot(1)
	var legacy := {
		"version": 5,
		"saved_at": "2026-10-31 20:00:00",
		"battle": {"level_name": "旧关卡", "level_path": "res://levels/level_01.json",
			"turn_no": 7, "current_turn": "player", "game_over": false, "winner": "",
			"units": [
				{"team": "player", "name": "老兵", "x": 1, "y": 1, "hp": 10},
				{"team": "enemy", "name": "老怪", "x": 5, "y": 5, "hp": 8}]},
		"progress": {"cleared_levels": ["res://levels/level_01.json"]},
	}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(legacy))
	f.close()
	slots = m.saver.list_slots()
	_check(bool(slots[0]["exists"]) and bool(slots[0]["valid"]), "迁移：旧档 battle 已进槽位1")
	_check(str(slots[0]["level_name"]) == "旧关卡" and int(slots[0]["turn_no"]) == 7,
		"迁移：槽位1 元数据与原 battle 一致（旧关卡/第7回合）")
	var after: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	_check(not after.has("battle"), "迁移：savegame.json 的 battle 段已剥离")
	_check((after.get("progress", {}) as Dictionary).get("cleared_levels", []).has("res://levels/level_01.json"),
		"迁移：progress（通关标记）保留")
	_check(m.saver.read_progress().get("cleared_levels", []).has("res://levels/level_01.json"),
		"迁移：read_progress 照常读到通关标记")
	# 迁移可读性：槽位1 经 load_battle_from_save 走通（版本钩子照常生效）
	var migrated_battle: Dictionary = m.saver.load_battle_from_save(SaveSystem.slot_path(1))
	_check(str(migrated_battle.get("level_name", "")) == "旧关卡", "迁移：槽位1 经读档入口可读")

	# ⑥ 损坏槽位：非法 JSON → valid=false，读取返回 {}
	var bad := FileAccess.open(SaveSystem.slot_path(5), FileAccess.WRITE)
	bad.store_string("not json{{{")
	bad.close()
	slots = m.saver.list_slots()
	_check(bool(slots[4]["exists"]) and not bool(slots[4]["valid"]),
		"损坏：槽位5 标记为存在但无效")
	_check(m.saver.load_battle_from_save(SaveSystem.slot_path(5)).is_empty(),
		"损坏：槽位5 读取返回空字典")
	m.saver.delete_slot(5)

	_finish()


## 可比对的状态快照（与 test_save_roundtrip 同口径简化版）：单位最终结算值 + 回合状态
func _snapshot_state(target: Object) -> Array:
	var units_state: Array = []
	for u: Unit in target.units:
		if not is_instance_valid(u):
			continue
		var c: Vector2i = target.board.world_to_grid(u.position)
		units_state.append({
			"team": u.team, "name": u.unit_name, "x": c.x, "y": c.y,
			"hp": u.hp, "moved": u.moved,
		})
	return [units_state, target.game_manager.turn_no, target.game_manager.current]


func _finish() -> void:
	m.queue_free()
	_restore_all()
	print("")
	if failures == 0:
		print("存档槽测试：全绿，%d 项通过" % checks)
	else:
		print("存档槽测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
