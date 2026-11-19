extends SceneTree
## 存档 roundtrip 回归测试（台账 #26 的护栏）：
## ① 快照往返：制造有差异的状态 → 保存 → 模拟生产读档路径（pending_load + 重建 Main 实例）
##    → 新实例的单位/回合状态必须与保存时逐字段一致。
##    （2026-10-29 实锤 bug：restore_battle_state 引用 main.end_turn_button（已迁 HUD）导致读档抛错，
##    恰落在唯一没有自动化测试的核心流程——本文件补上后同类漏改会被立即捕获）
##    状态制造含 buff（阶段 B）：双方各挂一个 buff，读档必须经 buff_defs 原样重建（id/remaining/source），
##    快照比对含 buff 签名——buffs 字段丢失/重建错位会被立即捕获
## ② v1 旧档迁移：缺 size/sprite_id 的旧格式档经 _migrate_v1_to_v2 补默认值后可读
## ③ v2 旧档迁移：单位 "skill"（技）键经 _migrate_v2_to_v3 重命名为 "technique"（技巧）
## ④ v3 旧档迁移：单位 "speed"（速）键经 _migrate_v3_to_v4 移除
## ⑤ v4 旧档迁移：单位无 "buffs" 字段的旧档经 _migrate_v4_to_v5 补空数组（阶段 B）
##
## 注意：本测试会真实读写 user://savegame.json 与 user://save_slots/ 槽位文件。
## 前置把玩家真实存档（进度文件 + 全部槽位）读进内存、结束时原样写回，
## 避免开发者本地存档被测试覆盖。
##
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_save_roundtrip.gd

const SAVE_PATH := "user://savegame.json"

var m
var checks := 0
var failures := 0
var _orig_save_text := ""      # 玩家真实进度文件内容（"" = 测试前无文件）
var _had_save := false
var _orig_slots := {}          # 玩家真实槽位文件 文件名 → 文本（测试前槽位目录可能不存在）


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
	# 槽位目录与文件（存读档列表化后，战斗快照写 user://save_slots/slot_N.json）
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR)):
		for name: String in DirAccess.get_files_at(SaveSystem.SLOTS_DIR):
			_orig_slots[name] = FileAccess.get_file_as_string(SaveSystem.SLOTS_DIR + name)


func _restore_save() -> void:
	if _had_save:
		var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		f.store_string(_orig_save_text)
		f.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	# 槽位恢复：备份过的原样写回；测试新建的多余文件删除（含清空残留的目录）
	var cur := DirAccess.get_files_at(SaveSystem.SLOTS_DIR) if \
		DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR)) \
		else PackedStringArray()
	for name: String in cur:
		if _orig_slots.has(name):
			var f2 := FileAccess.open(SaveSystem.SLOTS_DIR + name, FileAccess.WRITE)
			f2.store_string(_orig_slots[name])
			f2.close()
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.SLOTS_DIR + name))
	for name: String in _orig_slots.keys():  # 备份有而目录里已没有的（理论上不存在）也补回
		if not cur.has(name):
			var f3 := FileAccess.open(SaveSystem.SLOTS_DIR + name, FileAccess.WRITE)
			f3.store_string(_orig_slots[name])
			f3.close()


func _run() -> void:
	_backup_save()
	# 钉死启动关（同 test_ai_turn 口径）：GM 默认关可能指向布阵关，相位 busy 会拒存致全红
	Main.pending_level_path = "res://data/levels/Map1001.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.board == null or m.units.is_empty():
		_check(false, "前置：主场景世界构建成功")
		_finish()
		return
	_check(true, "前置：主场景世界构建成功")
	# 启动关是布阵关（Map1001 在役带 deploy 段）：快速布阵并确认开战，解除 busy 冻结
	# （本套件测的是战斗中存读档；存档点在确认之后，不碰布阵相位守卫）
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
		_check(m.deploy_panel == null and not m.busy, "前置：布阵相位已确认开战")

	# 制造"有信息量"的状态：掉血 / 置行动标记 / buff 覆盖 / 推进两回合——存档必须原样带过去
	for u: Unit in m.units:
		if is_instance_valid(u):
			u.hp = maxi(1, u.hp - 3)
			u.moved = true
	# buff 覆盖（阶段 B）：双方各挂一个 buff（每队首个单位）——读档必须经 buff_defs 按 id/remaining/source 原样重建
	var buffed_player := false
	var buffed_enemy := false
	for u: Unit in m.units:
		if not is_instance_valid(u):
			continue
		if not buffed_player and u.team == "player" and m.buff_defs.has("rage"):
			u.add_buff(m.buff_defs["rage"], "测试员")
			buffed_player = true
		elif not buffed_enemy and u.team == "enemy" and m.buff_defs.has("weaken"):
			u.add_buff(m.buff_defs["weaken"], "测试员")
			buffed_enemy = true
		if buffed_player and buffed_enemy:
			break
	m.game_manager.advance_turn()
	m.game_manager.advance_turn()
	var expected := _snapshot_state(m)

	m.saver.save_game(1)
	_check(FileAccess.file_exists(SaveSystem.slot_path(1)), "保存：槽位1 存档文件已写入")

	# 模拟生产读档路径：Main.pending_load + pending_load_path（槽位路径，static）+ 重建实例，
	# 新实例 _ready 检测标志后走"从存档构建世界 → restore_battle_state"全链
	m.queue_free()
	await process_frame
	Main.pending_load = true
	Main.pending_load_path = SaveSystem.slot_path(1)
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.board == null:
		_check(false, "读档：新实例世界构建成功（pending_load 路径）")
		_finish()
		return
	_check(Main.pending_load == false, "读档：pending_load 已复位")
	_check(Main.pending_load_path == "", "读档：pending_load_path 已复位")

	# ① 快照往返：逐字段比对（单位字段级 + 回合状态级）
	var actual := _snapshot_state(m)
	_check(actual == expected, "roundtrip：新实例状态与保存时基线逐字段一致")
	if actual != expected:
		print("    基线: %s" % str(expected))
		print("    实际: %s" % str(actual))
	_check(m.game_manager.turn_no == 3, "roundtrip：回合计数随存档还原（=3）")
	_check(m.busy == false, "roundtrip：busy 复位")
	# buff 重建显式断言（快照比对之外的定点检查，失败时定位更快）
	var found_rage := false
	for u: Unit in m.units:
		if not is_instance_valid(u):
			continue
		for b: BattleBuff in u.buffs:
			if b.id == "rage":
				found_rage = true
				_check(b.remaining == 3 and b.source == "测试员",
					"roundtrip：rage buff 经读档重建（remaining=3 / source=测试员）")
	_check(found_rage, "roundtrip：读档后存在 rage buff 实例")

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

	# ③ v2 旧档迁移：单位 "skill"（技）键重命名为 "technique"（技巧）（链式：v1 档也会经 v2→v3 走到这里）
	var v2 := {"version": 2, "battle": {"level_path": "res://levels/level_01.json", "units": [
		{"team": "player", "name": "旧单位", "x": 1, "y": 1, "hp": 10, "skill": 8}]}}
	f = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(v2))
	f.close()
	var migrated2: Dictionary = m.saver.load_battle_from_save()
	_check(not migrated2.is_empty(), "迁移：v2 旧档可读")
	if not migrated2.is_empty() and not migrated2["units"].is_empty():
		var u1: Dictionary = migrated2["units"][0]
		_check(int(u1.get("technique", -1)) == 8, "迁移：skill → technique 改键")
		_check(not u1.has("skill"), "迁移：旧键 skill 已移除")

	# ④ v3 旧档迁移：单位 "speed"（速）键被移除（链式：v1/v2 档也会经 v3→v4 走到这里）
	var v3 := {"version": 3, "battle": {"level_path": "res://levels/level_01.json", "units": [
		{"team": "player", "name": "旧单位", "x": 1, "y": 1, "hp": 10, "speed": 9}]}}
	f = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(v3))
	f.close()
	var migrated3: Dictionary = m.saver.load_battle_from_save()
	_check(not migrated3.is_empty(), "迁移：v3 旧档可读")
	if not migrated3.is_empty() and not migrated3["units"].is_empty():
		var u2: Dictionary = migrated3["units"][0]
		_check(not u2.has("speed"), "迁移：旧键 speed 已移除")

	# ⑤ v4 旧档迁移：单位无 "buffs" 字段的旧档经 _migrate_v4_to_v5 补空数组（阶段 B）
	var v4 := {"version": 4, "battle": {"level_path": "res://levels/level_01.json", "units": [
		{"team": "player", "name": "旧单位", "x": 1, "y": 1, "hp": 10}]}}
	f = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(v4))
	f.close()
	var migrated4: Dictionary = m.saver.load_battle_from_save()
	_check(not migrated4.is_empty(), "迁移：v4 旧档可读")
	if not migrated4.is_empty() and not migrated4["units"].is_empty():
		var u3: Dictionary = migrated4["units"][0]
		_check(u3.get("buffs", null) is Array and (u3["buffs"] as Array).is_empty(),
			"迁移：v4 旧档单位补空 buffs 数组")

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
			"technique": u.technique, "level": u.level,
			"skills": u.skills.duplicate(), "cooldowns": u.cooldowns.duplicate(),
			"moved": u.moved, "mp_regen_bonus": u.mp_regen_bonus,
			"buffs": _buffs_sig(u),
		})
	return [units_state, target.game_manager.turn_no, target.game_manager.current,
		target.game_manager.winner, target.game_manager.game_over]


## buff 签名序列化（roundtrip 比对用）：id/remaining/source 三元组字典序排序，顺序无关、人读友好
func _buffs_sig(u: Unit) -> Array:
	var sig: Array = []
	for b: BattleBuff in u.buffs:
		sig.append("%s:%d:%s" % [b.id, b.remaining, b.source])
	sig.sort()
	return sig


func _finish() -> void:
	m.queue_free()
	_restore_save()
	print("")
	if failures == 0:
		print("存档 roundtrip 测试：全绿，%d 项通过" % checks)
	else:
		print("存档 roundtrip 测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
