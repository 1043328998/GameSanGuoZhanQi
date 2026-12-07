extends SceneTree
## 背包与装备系统无窗口单测（2026-12-07）：
## ① 规则表全开放 → 三槽任意装备通过；类别/解锁/同类唯一限制反着验一次
## ② grants 开关：关 → 空；开 → 并入技能/被动（接口预留验证）
## ③ InventorySystem starter / uid 唯一 / 装配卸下 / 跨角色自动摘下
## ④ Equipment：生成一次应用 + 换装从 equip_base 重算；无快照单位反复穿脱不叠加
## ⑤ SaveSystem v7→v8 迁移与 progress.inventory 存读 roundtrip（隔离存档 user://test_saves/）
## ⑥ 关卡内不提供背包入口；角色抽屉装备槽只读显示；敌人无默认装备
## ⑦ 战役界面背包装配：选角色/选槽/点物品落盘，进场单位应用一次；启动界面无入口
##
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_inventory_system.gd

## 合规硬约定 5：测试绝不读写玩家真实存档，全部落 user://test_saves/
class IsolatedSaver extends SaveSystem:
	const TEST_PATH := "user://test_saves/savegame.json"

	func _read() -> Dictionary:
		if not FileAccess.file_exists(TEST_PATH):
			return {}
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(TEST_PATH))
		return parsed if parsed is Dictionary else {}

	func read_progress_full() -> Dictionary:
		var prog: Variant = _read().get("progress", {})
		return prog if prog is Dictionary else {}

	func read_progress() -> Dictionary:
		return read_progress_full()

	func read_inventory() -> Dictionary:
		var inv: Variant = read_progress_full().get("inventory", {})
		return inv if inv is Dictionary else {}

	func write_inventory(inventory: Dictionary) -> void:
		var save := _read()
		save["version"] = SAVE_VERSION
		var prog: Dictionary = save.get("progress", {})
		prog["inventory"] = inventory
		save["progress"] = prog
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://test_saves/"))
		var f := FileAccess.open(TEST_PATH, FileAccess.WRITE)
		if f == null:
			push_error("[test] 隔离存档写入失败")
			return
		f.store_string(JSON.stringify(save, "  "))
		f.close()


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


func _finish() -> void:
	var path := ProjectSettings.globalize_path(IsolatedSaver.TEST_PATH)
	if FileAccess.file_exists(IsolatedSaver.TEST_PATH):
		DirAccess.remove_absolute(path)
	print("[test_inventory_system] %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)


func _run() -> void:
	var rules := EquipRules.load_rules()
	var sword := {"id": "item_iron_sword", "category": "weapon", "restrictions": {}}

	# ① 全开放 + 反向验证
	var ok := EquipRules.check("chr_imperial_guard", 0, sword, rules, {}, "", [])
	_check(bool(ok["ok"]), "规则全开放：任意槽接受任意类别")
	var strict := rules.duplicate(true)
	(strict["slots"][0] as Dictionary)["allowed_categories"] = ["armor"]
	ok = EquipRules.check("chr_imperial_guard", 0, sword, strict, {}, "", [])
	_check(not bool(ok["ok"]) and str(ok["reason"]) == "ui.equip.err.rule.category",
		"反向验证：槽位类别限制拒绝武器")
	var locked := rules.duplicate(true)
	(locked["slots"][1] as Dictionary)["unlock"] = {"flag": "chapter2", "value": true}
	ok = EquipRules.check("chr_imperial_guard", 1, sword, locked, {}, "", [])
	_check(not bool(ok["ok"]), "反向验证：未解锁槽位拒绝装配")
	var unique := rules.duplicate(true)
	(unique["global"] as Dictionary)["unique_id"] = true
	ok = EquipRules.check("chr_imperial_guard", 1, sword, unique, {}, "",
		[{"id": "item_iron_sword", "category": "weapon"}])
	_check(not bool(ok["ok"]), "反向验证：unique_id=true 拒绝同 id 第二件")

	# ② grants 接口预留（本期开关关，验证开后确实能并入）
	var empty_grants := Equipment.collect_grants([1], {1: {"grants": {"skills": ["fire_plan"], "passives": {"guard": 1}}}}, false)
	_check((empty_grants["skills"] as Array).is_empty() and (empty_grants["passives"] as Dictionary).is_empty(),
		"grants 开关关闭时返回空（本期行为）")
	var live_grants := Equipment.collect_grants([1], {1: {"grants": {"skills": ["fire_plan"], "passives": {"guard": 1}}}}, true)
	_check((live_grants["skills"] as Array).has("fire_plan") and (live_grants["passives"] as Dictionary).has("guard"),
		"grants 开关打开时并入技能/被动（接口预留）")

	# ③ InventorySystem：starter + 装配/卸下 + uid 唯一
	var inv := InventorySystem.new()
	root.add_child(inv)
	inv.load()
	_check(inv.get_loadout("chr_imperial_guard").size() == 3, "starter 装配长度恒为 3")
	_check(int(inv.get_loadout("chr_imperial_guard")[0]) == 1, "starter uid 1 已装到大内近卫槽 0")
	_check(inv.uid_owner(1) == "chr_imperial_guard", "uid_owner 反查正确")
	_check(not inv.data["loadouts"].has("chr_sword_warden") and not inv.data["loadouts"].has("chr_bow_soldier"),
		"starter 无敌方角色默认装备")
	_check(not bool(inv.can_equip("chr_white_strategist", 1, -99)["ok"]), "未知 uid 被拒绝")
	var two_swords := [{"id": "item_iron_sword", "category": "weapon"}, {"id": "item_iron_sword", "category": "weapon"}]
	ok = EquipRules.check("chr_imperial_guard", 1, sword, rules, {}, "", two_swords)
	_check(bool(ok["ok"]), "同 id 多件允许（unique_id=false）")
	_check(bool(inv.can_equip("chr_white_strategist", 1, 1)["ok"]), "他人已装备物品在自动摘下开关下可装配")
	_check(inv.equip("chr_white_strategist", 1, 1), "跨角色装配成功")
	_check(inv.uid_owner(1) == "chr_white_strategist" and inv.get_loadout("chr_imperial_guard")[0] == null,
		"跨角色装配后原角色槽位置空（uid 唯一）")
	_check(inv.unequip("chr_white_strategist", 1), "卸下成功")
	_check(inv.uid_owner(1) == "", "卸下后 uid 无归属")

	# ④ 属性：生成一次应用 + 换装从 base 重算
	var u := Unit.new()
	u.atk = 10
	u.def = 5
	u.max_hp = 30
	u.hp = 30
	u.max_mp = 10
	u.mp = 10
	u.move = 3
	u.range = 1
	u.hp_regen = 0
	u.mp_regen = 1
	var uid_defs := {
		1: {"effects": {"atk": 2, "max_hp": 5}},
		3: {"effects": {"atk": 4, "max_hp": 10}},
	}
	Equipment.apply(u, Equipment.normalize_mods([1], uid_defs))
	_check(u.atk == 12 and u.max_hp == 35 and u.hp == 35, "生成应用一次：攻击+2/上限+5/当前血同步")
	Equipment.reapply(u, [1], [3], uid_defs)
	_check(u.atk == 14 and u.max_hp == 40 and u.hp == 40, "换装从 equip_base 重算（非累加）")
	Equipment.reapply(u, [3], [1], uid_defs)
	_check(u.atk == 12 and u.max_hp == 35 and u.hp == 35, "换回旧装数值不漂移")
	u.hp = 10
	Equipment.reapply(u, [1], [3], uid_defs)
	_check(u.hp == 15, "残血换装按上限增量同步（10→15）")

	# ④-b 无快照单位反复穿脱：每次卸下必须回到同一基线，不得逐轮叠加。
	var cycle := Unit.new()
	cycle.atk = 10
	cycle.def = 5
	cycle.max_hp = 30
	cycle.hp = 30
	cycle.max_mp = 10
	cycle.mp = 10
	cycle.move = 3
	cycle.range = 1
	cycle.hp_regen = 0
	cycle.mp_regen = 1
	_check(cycle.equip_base.is_empty(), "循环穿脱前置：初始无 equip_base 快照")
	for round: int in range(3):
		Equipment.reapply(cycle, [], [1], uid_defs)
		_check(cycle.atk == 12 and cycle.max_hp == 35 and cycle.hp == 35,
			"循环穿脱第 %d 轮：穿上后 +2 攻/+5 血（非累加）" % (round + 1))
		Equipment.reapply(cycle, [1], [], uid_defs)
		_check(cycle.atk == 10 and cycle.max_hp == 30 and cycle.hp == 30,
			"循环穿脱第 %d 轮：卸下后回到基线 10 攻/30 血" % (round + 1))
	_check(not cycle.equip_base.is_empty() and int(cycle.equip_base.get("atk", -1)) == 10,
		"首次换装把基线快照写回 equip_base（叠加 bug 护栏）")
	var applied := Unit.new()
	applied.atk = 10
	applied.max_hp = 30
	applied.hp = 30
	Equipment.apply(applied, {"atk": 2, "max_hp": 5})
	_check(int(applied.equip_base.get("atk", -1)) == 10 and applied.atk == 12,
		"apply 落账快照：生成时一次应用且 base 保留未加成值")
	cycle.free()
	applied.free()

	# ④-c 生成门禁：显式 team=enemy 即使上下文带装配也忽略；玩家照常应用
	var probe_board := GridBoard.new()
	root.add_child(probe_board)
	probe_board.setup({"grid_width": 6, "grid_height": 6, "cell_size": 64})
	var probe_ctx := {"uid_defs": uid_defs, "loadout_uids": [1, null, null]}
	var base_udata := {"x": 1, "y": 1, "atk": 10, "def": 2, "max_hp": 30, "hp": 30,
		"max_mp": 10, "mp": 10, "move": 3, "range": 1}
	var enemy_udata := base_udata.duplicate()
	enemy_udata["team"] = "enemy"
	var enemy_spawn := UnitFactory.spawn(enemy_udata, probe_board, [] as Array[Unit], {}, {}, {}, false, {}, probe_ctx)
	_check(enemy_spawn != null and (enemy_spawn.equipped as Array).all(func(s: Variant) -> bool: return s == null),
		"生成门禁：敌方单位忽略传入的装配上下文")
	var player_udata := base_udata.duplicate()
	player_udata["team"] = "player"
	var player_spawn := UnitFactory.spawn(player_udata, probe_board, [] as Array[Unit], {}, {}, {}, false, {}, probe_ctx)
	_check(player_spawn != null and int(player_spawn.equipped[0]) == 1 and player_spawn.atk == 12,
		"生成门禁：玩家单位照常应用装备（+2 攻）")
	if enemy_spawn != null:
		enemy_spawn.free()
	if player_spawn != null:
		player_spawn.free()

	# ⑤ 存档迁移 + 背包 roundtrip（隔离存档）
	var saver := IsolatedSaver.new()
	var save := {"version": 7, "battle": {"units": [{"atk": 9, "def": 2, "skills": [], "passives": {}}]}}
	saver._migrate_v7_to_v8(save)
	var ud: Dictionary = (save["battle"]["units"] as Array)[0]
	_check(int(save["version"]) == 8 and (ud["equipped"] as Array).is_empty(), "v7→v8 迁移：版本抬升 + equipped 空数组")
	_check(int((ud["equip_base"] as Dictionary).get("atk", -1)) == 9, "v7→v8 迁移：base 取当前最终值")
	_check((ud["equip_base"] as Dictionary).has("skills_base"), "v7→v8 迁移：base 含技能基线")
	u.free()
	saver.write_inventory(inv.data)
	var loaded: Dictionary = saver.read_inventory()
	_check(loaded.size() > 0 and int(loaded.get("next_uid", 0)) == int(inv.data.get("next_uid", 0)),
		"progress.inventory 存读 roundtrip 一致（隔离存档）")
	# 旧档里误配的敌方 loadout 读取时剔除（敌人永不装备）
	var stale: Dictionary = inv.data.duplicate(true)
	stale["loadouts"]["chr_sword_warden"] = [1, null, null]
	saver.write_inventory(stale)
	var scrubbed := InventorySystem.new()
	root.add_child(scrubbed)
	scrubbed.saver = saver
	scrubbed.catalog = CatalogDB.new()
	scrubbed.load()
	_check(not scrubbed.data["loadouts"].has("chr_sword_warden"), "旧档敌方 loadout 读取时剔除")
	saver.write_inventory(inv.data)

	# ⑥ 关卡内不提供背包入口；角色抽屉装备槽只读显示
	Main.pending_level_path = "res://data/levels/Battle0001.json"
	var m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	_check(m.board != null and m.inventory != null, "主场景构建成功，仍持只读 inventory")
	_check(not m.has_method("open_inventory") and m.hud.top_bar.get("bag_button") == null,
		"关卡内无背包入口（顶栏按钮与系统菜单 id 5 已移除）")
	var enemy_count := 0
	var enemy_clean := true
	for candidate: Unit in m.units:
		if is_instance_valid(candidate) and candidate.team == m.TEAM_ENEMY and candidate.character_id != "":
			enemy_count += 1
			for uid: Variant in candidate.equipped:
				if uid != null:
					enemy_clean = false
	_check(enemy_count > 0 and enemy_clean, "关卡敌人无默认装备（生成上下文按阵营门禁）")
	var info_unit: Unit = null
	for candidate: Unit in m.units:
		if is_instance_valid(candidate) and candidate.team == m.TEAM_PLAYER \
				and candidate.character_id != "":
			info_unit = candidate
			break
	_check(info_unit != null, "槽位显示：找到可绑定的玩家单位")
	if info_unit != null:
		var cid := info_unit.character_id
		_check(m.inventory.equip(cid, 0, 4), "槽位显示：测试前置装备成功")
		info_unit.equipped = m.inventory.get_loadout(cid).duplicate()
		m.hud.show_character_status(info_unit)
		await process_frame
		var drawer: InfoDrawer = m.hud.info_window.drawer
		_check(drawer._equip_icons[0].texture == null, "槽位显示：items 图标未落盘（走兜底分支）")
		_check(drawer._equip_names[0].visible and drawer._equip_names[0].text == "行军符",
			"槽位显示：物品名标签可见且正确")
		_check(drawer._equip_placeholders[0].visible, "槽位显示：图标缺失时占位色块可见")
		_check(m.inventory.unequip(cid, 0), "槽位显示：测试前置卸下成功")
		info_unit.equipped = m.inventory.get_loadout(cid).duplicate()
		m.hud.refresh_panel_if_showing(info_unit)
		await process_frame
		_check(not drawer._equip_names[0].visible and not drawer._equip_placeholders[0].visible,
			"槽位显示：卸下后恢复空槽（仅底图框饰）")

	# ⑦ 战役界面背包装配：入口 / 目标角色 / 槽位 / 点物品落盘
	var ls = load("res://scenes/level_select.tscn").instantiate()
	root.add_child(ls)
	await process_frame
	await process_frame
	_check(ls._inventory != null and ls._backpack != null, "战役界面：背包系统与面板构建成功")
	_check(ls.get_node_or_null("BottomLeftButtons/BagButton") != null, "战役界面：左下角背包按钮存在")
	ls._inventory.saver = saver
	ls._inventory.load()
	ls._on_bag_pressed()
	_check(ls._backpack.panel.visible, "战役界面：背包按钮打开面板")
	_check(ls._bag_char_ids.size() > 0 and ls._bag_target != "", "战役界面：目标角色下拉已填充")
	_check(not ls._bag_char_ids.has("chr_sword_warden") and not ls._bag_char_ids.has("chr_bow_soldier"),
		"战役界面：目标角色列表不含敌方角色")
	_check(ls._backpack._target_option.visible and ls._backpack._slot_row.visible,
		"战役界面：目标角色与三槽控件可见")
	ls._on_bag_pick({"uid": 4, "name": "行军符"})
	_check(int(ls._inventory.get_loadout(ls._bag_target)[0]) == 4, "战役界面：点物品写入装配槽 0")
	var slot_names: Array = ls._backpack._slot_buttons.map(func(b: Button) -> String: return b.text)
	_check(str(slot_names[0]).contains("行军符"), "战役界面：槽位按钮回显当前装备名")
	ls._on_bag_slot(2)
	await process_frame
	_check(ls._bag_slot == 2, "战役界面：切换槽位后落到槽 2")
	ls._on_bag_pick({"uid": 5, "name": "养气佩"})
	_check(int(ls._inventory.get_loadout(ls._bag_target)[2]) == 5, "战役界面：切换槽位后再装配写入槽 2")

	# 启动界面只保留会话入口：无背包面板与装配方法
	var ss = load("res://scenes/start_screen.tscn").instantiate()
	root.add_child(ss)
	await process_frame
	await process_frame
	_check(not ss.has_method("_on_bag_pressed") and ss.get("_inventory") == null,
		"启动界面：无背包装配实现（会话入口专用）")

	# 进场单位应用一次：主场景 inventory 重读同一隔离存档，spawn_context 给出新装配
	m.inventory.saver = saver
	m.inventory.load()
	var ctx: Dictionary = m.inventory.spawn_context(ls._bag_target)
	var uids: Array = ctx.get("loadout_uids", [])
	_check(int(uids[0]) == 4 and int(uids[2]) == 5, "进场上下文携带战役界面装配（下一场战斗生效）")
	_check(int(ctx.get("uid_defs", {}).get(4, {}).get("effects", {}).get("move", 0)) == 1,
		"进场装备定义随上下文注入（apply 一次）")

	_finish()
