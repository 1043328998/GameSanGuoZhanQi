extends SceneTree
## 战役系统一期测试（2026-11-21）：
## ① objectives v2 结构化胜负判定（eliminate_all 回归 / kill_units / survive_turns / reach_cell / 容错回退）
## ② campaign v2 章节化模型（v1 扁平兼容 / 展平推进链 / rewards 查询 / 保底回退）
## ③ owned 角色池（键存在性开关 / 布阵池过滤）与奖励发放（character 去重 / 未知类型跳过 / 读-改-合并）
## ④ 存档 v6 迁移（v5 档补 ref 锚点）
## 输入全部自造（纪律 #29：测试环境钉死在本测试内）；SAVE_PATH 用例全程备份/还原，
## 奖励用例执行完立即还原，不污染开发者本机进度。

var checks := 0
var failures := 0
const CS := 64
const SAVE_PATH := "user://savegame.json"
const FX_DIR := "user://campaign_test/"

var _save_backup: Variant = null  # null=原本无档；否则 = 原文件文本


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


func _mk_ref(team: String, name: String, ref_id: String, anchor: Vector2i) -> Unit:
	var u := _mk(team, name, anchor, 1)
	u.ref_id = ref_id
	return u


func _backup_save() -> void:
	_save_backup = null
	if FileAccess.file_exists(SAVE_PATH):
		_save_backup = FileAccess.get_file_as_string(SAVE_PATH)


func _restore_save() -> void:
	if _save_backup == null:
		if FileAccess.file_exists(SAVE_PATH):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	else:
		var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		f.store_string(_save_backup)
		f.close()


func _write_save(dict: Dictionary) -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(dict, "  "))
	f.close()


func _write_fx(name: String, text: String) -> String:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FX_DIR))
	var path := FX_DIR + name
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	return path


func _run() -> void:
	_test_objectives_v2()
	_test_campaign_model()
	_test_owned_pool_and_rewards()
	_test_save_v6_migration()
	_test_editor_campaign_ops()
	print("")
	if failures == 0:
		print("战役系统测试：全绿，%d 项通过" % checks)
	else:
		print("战役系统测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


# ---------------- ① objectives v2 结构化胜负判定 ----------------

func _test_objectives_v2() -> void:
	print("== objectives v2 ==")
	# 缺省 = 现状：无 win/lose 字段时 eliminate_all 行为逐字不变
	var gm := GameManager.new()
	gm.setup_objectives({"victory": "歼灭所有敌人", "defeat": "我方全灭", "turn_limit": 0, "must_survive": []})
	_check((gm.objectives.get("win") as Dictionary).get("type", "") == "eliminate_all", "缺省 win = eliminate_all")
	_check((gm.objectives.get("lose") as Dictionary).get("type", "") == "all_wiped", "缺省 lose = all_wiped")
	var p := _mk("player", "甲", Vector2i(1, 1), 1)
	var e := _mk("enemy", "敌", Vector2i(5, 5), 1)
	_check(gm.judge([p, e]) == "", "eliminate_all：双方存活未分胜负")
	e.hp = 0
	_check(gm.judge([p, e]) == "player", "eliminate_all：敌方全灭 → 玩家胜（现状回归）")
	var p2 := _mk("player", "乙", Vector2i(2, 2), 1)
	var e2 := _mk("enemy", "敌", Vector2i(5, 5), 1)
	p2.hp = 0
	_check(gm.judge([p2, e2]) == "enemy", "我方全灭 → 敌胜（现状回归）")

	# kill_units：锚点单位全阵亡才胜；未全灭不触发；敌方全灭仍是 universal 胜利
	var gm2 := GameManager.new()
	gm2.setup_objectives({"win": {"type": "kill_units", "unit_refs": ["boss1", "boss2"]}})
	var b1 := _mk_ref("enemy", "BossA", "boss1", Vector2i(3, 3))
	var b2 := _mk_ref("enemy", "BossB", "boss2", Vector2i(4, 4))
	var guard := _mk("enemy", "小兵", Vector2i(6, 6), 1)
	var hero := _mk("player", "主角", Vector2i(1, 1), 1)
	_check(gm2.judge([hero, b1, b2, guard]) == "", "kill_units：双 Boss 存活 → 未分胜负")
	b1.hp = 0
	_check(gm2.judge([hero, b1, b2, guard]) == "", "kill_units：一 Boss 阵亡另一存活 → 未分胜负")
	b2.hp = 0
	_check(gm2.judge([hero, b1, b2, guard]) == "player", "kill_units：双 Boss 全阵亡 → 玩家胜（小兵存活不妨碍）")
	# kill_units 空 refs = 配置错，永不触发（不白给胜利）
	var gm2b := GameManager.new()
	gm2b.setup_objectives({"win": {"type": "kill_units", "unit_refs": []}})
	_check(gm2b.judge([hero, guard]) == "", "kill_units：空 refs 永不触发")
	# kill_units 下敌方全灭仍是胜利（universal 兜底）
	var gm2c := GameManager.new()
	gm2c.setup_objectives({"win": {"type": "kill_units", "unit_refs": ["boss1"]}})
	_check(gm2c.judge([hero, guard]) == "player", "kill_units：敌方全灭恒胜（universal 兜底）")

	# survive_turns：回合计数必须"越过" turns（撑过 N 个完整敌我轮次）；未越过不触发
	var gm3 := GameManager.new()
	gm3.setup_objectives({"win": {"type": "survive_turns", "turns": 3}})
	var p3 := _mk("player", "甲", Vector2i(1, 1), 1)
	var e3 := _mk("enemy", "敌", Vector2i(8, 8), 1)
	gm3.turn_no = 3
	_check(gm3.judge([p3, e3]) == "", "survive_turns：turn_no == turns 尚未越过 → 未分胜负")
	gm3.turn_no = 4
	_check(gm3.judge([p3, e3]) == "player", "survive_turns：turn_no > turns → 玩家胜（边界判定）")
	# 玩家全灭优先于 survive 胜利（死人守不了城）
	gm3.turn_no = 4
	p3.hp = 0
	_check(gm3.judge([p3, e3]) == "enemy", "survive_turns：我方全灭仍判负（判负优先）")

	# reach_cell：all=true 需占满全部目标格；all=false 任一即可；非指定队伍不占格
	var gm4 := GameManager.new()
	gm4.setup_objectives({"win": {"type": "reach_cell", "team": "player",
		"cells": [[9, 9], [9, 8]], "all": true}})
	var p4 := _mk("player", "甲", Vector2i(9, 9), 1)
	var e4 := _mk("enemy", "敌", Vector2i(2, 2), 1)
	_check(gm4.judge([p4, e4]) == "", "reach_cell(all)：只占一格 → 未分胜负")
	var p4b := _mk("player", "乙", Vector2i(9, 8), 1)
	_check(gm4.judge([p4, p4b, e4]) == "player", "reach_cell(all)：两目标格均被占据 → 玩家胜")
	var gm4b := GameManager.new()
	gm4b.setup_objectives({"win": {"type": "reach_cell", "cells": [[9, 9], [9, 8]], "all": false}})
	_check(gm4b.judge([p4, e4]) == "player", "reach_cell(any)：任一目标格被占 → 玩家胜（all 缺省 false 分支）")
	# 大体型 footprint 任一格覆盖目标点即算占据
	var gm4c := GameManager.new()
	gm4c.setup_objectives({"win": {"type": "reach_cell", "cells": [[4, 4]], "all": true}})
	var big := _mk("player", "巨兽", Vector2i(3, 3), 2)  # footprint (3,3)(4,3)(3,4)(4,4)
	_check(gm4c.judge([big, e4]) == "player", "reach_cell：大体型 footprint 覆盖目标格算占据")
	# reach_cell 空 cells = 配置错，永不触发
	var gm4d := GameManager.new()
	gm4d.setup_objectives({"win": {"type": "reach_cell", "cells": [], "all": true}})
	_check(gm4d.judge([p4, e4]) == "", "reach_cell：空 cells 永不触发")

	# 未知 win 类型回退 eliminate_all + 告警（不崩、不白给）
	var gm5 := GameManager.new()
	gm5.setup_objectives({"win": {"type": "destroy_all_walls"}})
	_check((gm5.objectives.get("win") as Dictionary).get("type", "") == "eliminate_all",
		"未知 win 类型回退 eliminate_all")
	# must_survive 与结构化 win 共存不冲突（护送范式）
	var gm6 := GameManager.new()
	gm6.setup_objectives({"win": {"type": "reach_cell", "cells": [[9, 9]], "all": true},
		"must_survive": ["军师"]})
	var npc := _mk("player", "军师", Vector2i(5, 5), 1)
	var p6 := _mk("player", "甲", Vector2i(9, 9), 1)
	var e6 := _mk("enemy", "敌", Vector2i(2, 2), 1)
	npc.hp = 0
	_check(gm6.judge([npc, p6, e6]) == "player",
		"结构化 win + must_survive：同刻达成时胜利优先（与 eliminate_all 时代口径一致）")
	gm6.turn_no = 1
	npc.hp = 5
	_check(gm6.judge([npc, p6, e6]) == "player", "结构化 win + must_survive：抵达且军师存活 → 玩家胜")


# ---------------- ② campaign v2 模型与 v1 兼容 ----------------

func _test_campaign_model() -> void:
	print("== campaign 模型 ==")
	var catalog := CatalogDB.new()
	# v1 扁平兼容：读取直通、顺序不变、pick_level_path 行为逐字一致（阶段 5a 回归红线）
	var v1_path := _write_fx("v1.json", JSON.stringify({
		"levels": ["res://data/levels/A.json", "res://data/levels/B.json"]}))
	var model1 := catalog.load_campaign_model(v1_path)
	_check(int(model1.get("version", 0)) == 1, "v1：模型版本 = 1")
	var ch1: Array = model1.get("chapters", [])
	_check(ch1.size() == 1 and str((ch1[0] as Dictionary).get("id", "")) == "main", "v1：单隐式章 id=main")
	var flat1 := catalog.load_campaign(v1_path)
	_check(flat1 == ["res://data/levels/A.json", "res://data/levels/B.json"], "v1：展平顺序直通")
	var pick1 := catalog.pick_level_path("", ["res://data/levels/A.json"], v1_path)
	_check(str(pick1.get("path", "")) == "res://data/levels/B.json" and not bool(pick1.get("all_cleared", true)),
		"v1：选第一个未通关关")
	var pick2 := catalog.pick_level_path("", ["res://data/levels/A.json", "res://data/levels/B.json"], v1_path)
	_check(str(pick2.get("path", "")) == "res://data/levels/A.json" and bool(pick2.get("all_cleared", false)),
		"v1：全通关回第一关 + all_cleared")
	var pick3 := catalog.pick_level_path("res://data/levels/X.json", [], v1_path)
	_check(str(pick3.get("path", "")) == "res://data/levels/X.json" and not bool(pick3.get("all_cleared", true)),
		"v1：debug 覆盖直通")

	# v2 章节化：展平只走主线章节（extras/variants 不进推进链）；rewards 按节点查
	var v2_path := _write_fx("v2.json", JSON.stringify({
		"version": 2,
		"chapters": [
			{"id": "ch1", "name_key": "ui.campaign.ch1.name",
				"levels": ["res://data/levels/A.json",
					{"path": "res://data/levels/B.json", "rewards": {"first_clear": [
						{"type": "character", "id": "chr_new_hero"}, {"type": "item", "id": "it_potion", "n": 2}],
						"repeat": [{"type": "currency", "id": "coin", "n": 30}]}}]},
			{"id": "ch2", "name_key": "ui.campaign.ch2.name", "levels": ["res://data/levels/C.json"]}
		],
		"extras": [{"path": "res://data/levels/S1.json", "unlock": {"all_cleared": ["res://data/levels/A.json"]}}],
		"variants": {"res://data/levels/A.json#raid": {"id": "raid", "name_key": "ui.campaign.a.raid",
			"overrides": {"enemy_stat_mult": {"hp": 1.5}},
			"rewards": {"repeat": [{"type": "character", "id": "chr_raid_bonus"}]}}}
	}))
	var catalog2 := CatalogDB.new()
	var model2 := catalog2.load_campaign_model(v2_path)
	_check(int(model2.get("version", 0)) == 2, "v2：模型版本 = 2")
	_check((model2.get("chapters", []) as Array).size() == 2, "v2：两章")
	_check((model2.get("extras", []) as Array).size() == 1, "v2：一条外传")
	var flat2: Array = catalog2.load_campaign(v2_path)
	_check(flat2 == ["res://data/levels/A.json", "res://data/levels/B.json", "res://data/levels/C.json"],
		"v2：展平 = 主线章节顺序（外传/变体不进推进链）")
	var rb := catalog2.load_rewards("res://data/levels/B.json", v2_path)
	_check((rb.get("first_clear", []) as Array).size() == 2
		and (rb.get("repeat", []) as Array).size() == 1, "v2：章节节点奖励两档齐全")
	var rnone := catalog2.load_rewards("res://data/levels/A.json", v2_path)
	_check((rnone.get("first_clear", []) as Array).is_empty()
		and (rnone.get("repeat", []) as Array).is_empty(), "v2：无奖励节点 = 两档空（非错误）")
	# 变体奖励按 "路径#变体id" 进度键查（拍板 #6：变体独立配置奖励）
	var catalog3 := CatalogDB.new()
	var rv: Dictionary = catalog3.load_rewards("res://data/levels/A.json#raid", v2_path)
	_check((rv.get("repeat", []) as Array).size() == 1
		and str(((rv.get("repeat", []) as Array)[0] as Dictionary).get("id", "")) == "chr_raid_bonus",
		"v2：变体奖励按进度键查询")
	# 保底：坏 JSON → 保底单关模型
	var bad_path := _write_fx("bad.json", "{not json")
	var catalog4 := CatalogDB.new()
	var flat_bad := catalog4.load_campaign(bad_path)
	_check(flat_bad == ["res://data/levels/Battle0001.json"], "坏配置：回退保底单关")
	# 真实 campaign.json 冒烟：当前为 v2，主线非空
	var catalog5 := CatalogDB.new()
	var real_model := catalog5.load_campaign_model()
	_check((real_model.get("chapters", []) as Array).size() >= 1
		and ((real_model.get("chapters", []) as Array)[0] as Dictionary).get("nodes", []).size() >= 1,
		"真实 campaign.json：主线章节非空")


# ---------------- ③ owned 池与奖励发放 ----------------

func _test_owned_pool_and_rewards() -> void:
	print("== owned 池与奖励 ==")
	_backup_save()
	# 无档：池未激活、读取为空
	_restore_save()  # 先确保起点干净（开发者档移走）
	_check(not SaveSystem.new().has_owned_pool(), "无档：池未激活")
	_check(SaveSystem.new().read_owned_characters().is_empty(), "无档：owned 读取为空")
	# visible_roster 纯函数：池未激活 = 白名单原样
	var wl := ["chr_a", "chr_b", "chr_a", ""]
	_check(SaveSystem.visible_roster(wl, ["chr_a"], false) == ["chr_a", "chr_b", "chr_a", ""],
		"池未激活：白名单原样放行（现状口径）")
	var filtered: Array = SaveSystem.visible_roster(wl, ["chr_b"], true)
	_check(filtered == ["chr_b"], "池激活：白名单 ∩ 已拥有（保序去重）")
	_check(SaveSystem.visible_roster(wl, [], true).is_empty(), "池激活：已拥有为空 → 过滤为空（配置错暴露，不兜底）")

	# 奖励发放：fixture 档含 cleared + 布阵记忆 + 已拥有 chr_a，验证读-改-合并不丢键与去重
	_write_save({
		"version": 6, "saved_at": "2026-11-21T12:00:00",
		"progress": {
			"cleared_levels": ["res://data/levels/A.json"],
			"owned_characters": ["chr_a"],
			"formation_memory": {"res://data/levels/A.json": {"squad": ["chr_a"], "assign": {"1,1": "chr_a"}}}
		}
	})
	var saver := SaveSystem.new()
	_check(saver.has_owned_pool(), "档有 owned 键：池激活")
	_check(saver.read_owned_characters() == ["chr_a"], "owned 读取直通（发放前置态）")
	# 发放：first_clear 档 character 新角色入库、已拥有跳过、item 按拍板 #9 跳过；repeat 档同理
	var rewards := {
		"first_clear": [
			{"type": "character", "id": "chr_new_hero"},
			{"type": "item", "id": "it_potion", "n": 2},
			{"type": "character", "id": "chr_a"}],
		"repeat": [{"type": "currency", "id": "coin", "n": 30}]
	}
	var granted: Array = saver.grant_rewards("res://data/levels/B.json", rewards, true)
	_check(granted.size() == 1 and str((granted[0] as Dictionary).get("id", "")) == "chr_new_hero",
		"首通发放：只发 character 新角色（item 按拍板 #9 跳过、已拥有跳过）")
	_check(saver.read_owned_characters() == ["chr_a", "chr_new_hero"], "owned 写入：追加去重后 [chr_a, chr_new_hero]")
	_check(saver.has_owned_pool(), "发放后：池激活")
	var after: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	var prog: Dictionary = (after as Dictionary).get("progress", {})
	_check(((prog.get("cleared_levels", []) as Array) == ["res://data/levels/A.json"]),
		"读-改-合并：cleared_levels 保留")
	_check((prog.get("formation_memory", {}) as Dictionary).has("res://data/levels/A.json"),
		"读-改-合并：布阵记忆保留（整段覆盖前科回归）")
	# 重刷：非首通只走 repeat；repeat 全未知类型 → 发放空、owned 不变
	var granted2: Array = saver.grant_rewards("res://data/levels/B.json", rewards, false)
	_check(granted2.is_empty(), "重刷：repeat 档全未知类型 → 发放为空")
	_check(saver.read_owned_characters() == ["chr_a", "chr_new_hero"], "重刷：owned 不变")
	# 无奖励节点：发放空、不写档
	var granted3: Array = saver.grant_rewards("res://data/levels/Z.json", {"first_clear": [], "repeat": []}, true)
	_check(granted3.is_empty(), "无奖励节点：发放为空")
	_restore_save()


# ---------------- ④ 存档 v6 迁移 ----------------

func _test_save_v6_migration() -> void:
	print("== 存档 v6 迁移 ==")
	# v5 档（无 ref 键）→ 读档迁移补 "ref": ""；其余字段原样
	var fx := _write_fx("slot_v5.json", JSON.stringify({
		"version": 5, "saved_at": "2026-11-20T00:00:00",
		"battle": {
			"grid_width": 10, "grid_height": 10, "cell_size": 64, "terrains": {},
			"level_name": "FX", "level_path": "res://data/levels/A.json",
			"turn_no": 3, "current_turn": "player", "game_over": false, "winner": "",
			"units": [{"team": "player", "name": "甲", "hp": 10, "buffs": []}]
		}
	}))
	var saver := SaveSystem.new()
	var battle: Dictionary = saver.load_battle_from_save(fx)
	_check(not battle.is_empty(), "v5 档可读（迁移链直通）")
	var u: Dictionary = (battle.get("units", []) as Array)[0]
	_check(u.has("ref") and str(u.get("ref", "x")) == "", "v5→v6：单位补 ref = 空串")
	_check((u as Dictionary).get("buffs", null) != null, "v5→v6：既有 buffs 段保留")


# ---------------- ⑤ 编辑器战役登记/奖励（level_data 静态，fixture 路径） ----------------

const LevelData = preload("res://addons/level_editor/level_data.gd")


func _test_editor_campaign_ops() -> void:
	print("== 编辑器战役登记/奖励 ==")
	# v1 fixture 登记：自动升级 v2，原 levels 进隐式章，新关追加末章
	var fx := _write_fx("ec_v1.json", JSON.stringify({
		"levels": ["res://data/levels/A.json"]}))
	_check(LevelData.campaign_register_level("res://data/levels/B.json", fx) == "",
		"登记：v1 升级 v2 + 追加末章成功")
	var raw: Dictionary = LevelData.campaign_read_raw(fx)
	_check(int(raw.get("version", 0)) == 2 and raw.has("chapters") and not raw.has("levels"),
		"登记：v1 → v2 结构升级（levels 键迁 chapters）")
	var ch0: Dictionary = (raw.get("chapters", []) as Array)[0]
	_check((ch0.get("levels", []) as Array) == ["res://data/levels/A.json", "res://data/levels/B.json"],
		"登记：原有关卡保留 + 新关追加末章末尾")
	# 幂等：重复登记返回成功提示且不产生重复项
	_check(LevelData.campaign_register_level("res://data/levels/B.json", fx) == "",
		"登记：幂等（已登记再登记 = 空返回）")
	var raw2: Dictionary = LevelData.campaign_read_raw(fx)
	_check((((raw2.get("chapters", []) as Array)[0] as Dictionary).get("levels", []) as Array).size() == 2,
		"登记：幂等无重复追加")
	# 缺失文件 → 错误信息
	_check(LevelData.campaign_register_level("res://data/levels/X.json", FX_DIR + "not_exist.json") != "",
		"登记：campaign 缺失返回错误信息")
	# 奖励写入：字符串节点升级为对象；character 去重；手改 item 条目保留
	var fx2 := _write_fx("ec_rwd.json", JSON.stringify({
		"version": 2,
		"chapters": [{"id": "ch1", "name_key": "", "levels": ["res://data/levels/A.json"]}],
		"extras": [], "variants": {}}))
	var raw3: Dictionary = LevelData.campaign_read_raw(fx2)
	((raw3["chapters"] as Array)[0] as Dictionary)["levels"] = [{"path": "res://data/levels/A.json",
		"rewards": {"first_clear": [{"type": "item", "id": "it_sword"}]}}]
	var f3 := FileAccess.open(fx2, FileAccess.WRITE)
	f3.store_string(JSON.stringify(raw3, "  "))
	f3.close()
	_check(LevelData.campaign_set_rewards("res://data/levels/A.json",
		["chr_a", "chr_a", "chr_b"], [], fx2) == "", "奖励写入：字符串节点升级 + 去重")
	var rw := LevelData.campaign_node_rewards("res://data/levels/A.json", fx2)
	_check((rw.get("first_clear", []) as Array) == ["chr_a", "chr_b"],
		"奖励回读：character 档去重保序")
	var raw4: Dictionary = LevelData.campaign_read_raw(fx2)
	var node4: Dictionary = ((raw4.get("chapters", []) as Array)[0] as Dictionary).get("levels", [])[0]
	var kept: Array = (((node4.get("rewards", {}) as Dictionary).get("first_clear", [])) as Array)
	_check(kept.size() == 3 and str((kept[0] as Dictionary).get("type", "")) == "item"
		and str((kept[1] as Dictionary).get("id", "")) == "chr_a"
		and str((kept[2] as Dictionary).get("id", "")) == "chr_b",
		"奖励合并：手改 item 条目保留在前，character 去重追加（编辑器只碰 character 类）")
	# 未登记关卡 → 错误
	_check(LevelData.campaign_set_rewards("res://data/levels/ZZZ.json", ["chr_a"], [], fx2) != "",
		"奖励写入：未登记关卡返回错误")
	# 清空 character 档：item 条目按设计保留（编辑器不碰非 character），rewards 键不删
	_check(LevelData.campaign_set_rewards("res://data/levels/A.json", [], [], fx2) == "",
		"奖励清空：character 档清空写入成功")
	var raw5: Dictionary = LevelData.campaign_read_raw(fx2)
	var node5: Dictionary = ((raw5.get("chapters", []) as Array)[0] as Dictionary).get("levels", [])[0]
	_check((node5 as Dictionary).has("rewards")
		and (((node5.get("rewards", {}) as Dictionary).get("first_clear", [])) as Array).size() == 1,
		"奖励清空：item 条目保留（设计口径），仅剩 1 条")
	# 手改移除 item（模拟设计师清 JSON）后再清空 → rewards 键删除（省键惯例）
	((raw5.get("chapters", []) as Array)[0] as Dictionary)["levels"] = ["res://data/levels/A.json"]
	var f5 := FileAccess.open(fx2, FileAccess.WRITE)
	f5.store_string(JSON.stringify(raw5, "  "))
	f5.close()
	_check(LevelData.campaign_set_rewards("res://data/levels/A.json", [], [], fx2) == "",
		"奖励清空：裸节点再清空写入成功")
	var raw6: Dictionary = LevelData.campaign_read_raw(fx2)
	var node6: Variant = ((raw6.get("chapters", []) as Array)[0] as Dictionary).get("levels", [])[0]
	_check(typeof(node6) == TYPE_DICTIONARY and not (node6 as Dictionary).has("rewards"),
		"奖励清空：无非 character 条目时 rewards 键删除")
	_check((LevelData.campaign_node_rewards("res://data/levels/A.json", fx2) as Dictionary).get("first_clear", []) == [],
		"奖励清空：回读两档空")
	# 取消登记：字符串节点移除（保留其余节点），查重口径同步消失
	_check(LevelData.campaign_unregister_level("res://data/levels/B.json", fx) == "",
		"取消登记：移除末章追加关成功")
	var raw7: Dictionary = LevelData.campaign_read_raw(fx)
	_check((((raw7.get("chapters", []) as Array)[0] as Dictionary).get("levels", []) as Array) == ["res://data/levels/A.json"],
		"取消登记：其余关卡保留、目标移除")
	_check(not LevelData._campaign_registered_in(raw7, "res://data/levels/B.json"),
		"取消登记：查重口径已不在登记")
	# 幂等：未登记再取消 = 空返回且文件不动
	_check(LevelData.campaign_unregister_level("res://data/levels/B.json", fx) == "",
		"取消登记：幂等（未登记再取消 = 空返回）")
	_check(LevelData.campaign_unregister_level("res://data/levels/X.json", FX_DIR + "not_exist.json") != "",
		"取消登记：campaign 缺失返回错误信息")
	# 章内字典节点 + extras 节点移除
	var fx3 := _write_fx("ec_unreg.json", JSON.stringify({
		"version": 2,
		"chapters": [{"id": "ch1", "name_key": "", "levels": ["res://data/levels/A.json",
			{"path": "res://data/levels/C.json", "rewards": {"first_clear": [{"type": "character", "id": "chr_c"}]}}]}],
		"extras": [{"path": "res://data/levels/D.json", "unlock": {}}], "variants": {}}))
	_check(LevelData.campaign_unregister_level("res://data/levels/C.json", fx3) == "",
		"取消登记：章内字典节点（带奖励）移除成功")
	_check(LevelData.campaign_unregister_level("res://data/levels/D.json", fx3) == "",
		"取消登记：extras 节点移除成功")
	var raw8: Dictionary = LevelData.campaign_read_raw(fx3)
	_check((((raw8.get("chapters", []) as Array)[0] as Dictionary).get("levels", []) as Array) == ["res://data/levels/A.json"],
		"取消登记：章内仅余未命中关")
	_check((raw8.get("extras", []) as Array).is_empty(),
		"取消登记：extras 清空")
	_check((LevelData.campaign_node_rewards("res://data/levels/C.json", fx3) as Dictionary).get("first_clear", []) == []
		and (LevelData.campaign_node_rewards("res://data/levels/C.json", fx3) as Dictionary).get("repeat", []) == [],
		"取消登记：被移除关的奖励查询返回空（不再命中）")
