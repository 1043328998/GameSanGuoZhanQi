extends SceneTree
## 星级挑战系统测试（2026-11-27 星级系统批次）：
## ① ChallengeEval.norm_challenges 归一（合法配置 / 非数组 / 缺 id / 未知 type / 同 id 去重）
## ② ChallengeEval.describe 文案（turn_limit 参数代入 / no_death；text_db 真实装载）
## ③ ChallengeEval.evaluate 判定（turn_limit 边界 turn_no == turns 成立 / 超限失败；
##    no_death 以 player_fallen 为准——复活递减回 0 即"无人阵亡"，拍板口径"以终局最终存活为主"）
## ④ campaign unlock 归一与解锁判定（字符串节点恒解锁 / 字典 clear_all 全通关才开 / 局部通关仍锁）
## ⑤ 星级持久化（record 只增不减 / 零新增不动盘 / progress 其余键合并保留）
## 输入全部自造（纪律 #29）；SAVE_PATH 用例全程备份/还原，不污染开发者本机进度。

var checks := 0
var failures := 0
const SAVE_PATH := "user://savegame.json"

var _save_backup: Variant = null  # null=原本无档；否则 = 原文件文本
var _backed_up := false  # 备份完成标记：_finalize 据此决定是否还原（备份前崩溃不动盘）


func _initialize() -> void:
	_run.call_deferred()
	# 看门狗：_run 中途崩溃（脚本错误中断协程）时进程也能退出——退出触发 _finalize 还原存档。
	# 没有这条，崩溃后主循环空转直到外部超时强杀，强杀 finalize 不跑，备份还原彻底失效
	create_timer(60.0).timeout.connect(func(): quit(2))


## 退出兜底还原（MainLoop._finalize，quit 必经）：中途崩溃/断言失败都保证存档还原
func _finalize() -> void:
	if _backed_up:
		_restore_save()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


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


func _run() -> void:
	print("== 星级挑战系统测试 ==")
	_test_norm()
	_test_describe()
	_test_evaluate()
	_test_unlock()
	_test_persistence()
	print("结果: %d 项, %d 失败" % [checks, failures])
	quit(1 if failures > 0 else 0)


# ---------------- ① 归一 ----------------

func _test_norm() -> void:
	var a := ChallengeEval.norm_challenges([
		{"id": "star_turns", "type": "turn_limit", "turns": 2},
		{"id": "star_no_death", "type": "no_death"},
	])
	_check(a.size() == 2, "norm: 两条合法挑战全收")
	_check(a[0].get("turns", 0) == 2 and a[0].get("type", "") == "turn_limit", "norm: turn_limit 参数保留")
	_check(a[1].get("type", "") == "no_death" and not a[1].has("turns"), "norm: no_death 无 turns 键")
	_check(ChallengeEval.norm_challenges("junk").is_empty(), "norm: 非数组回退空")
	_check(ChallengeEval.norm_challenges(null).is_empty(), "norm: null 回退空")
	var dirty := ChallengeEval.norm_challenges([
		{"type": "turn_limit", "turns": 2},  # 缺 id
		{"id": "x", "type": "fly_to_moon"},  # 未知 type
		{"id": "ok", "type": "turn_limit", "turns": -3},  # 非法 turns 钳到 1
		"not-a-dict",
	])
	_check(dirty.size() == 1 and dirty[0]["id"] == "ok" and dirty[0]["turns"] == 1, "norm: 脏条目跳过/钳制")
	var dup := ChallengeEval.norm_challenges([
		{"id": "same", "type": "no_death"},
		{"id": "same", "type": "turn_limit", "turns": 9},
	])
	_check(dup.size() == 1 and dup[0]["type"] == "no_death", "norm: 同 id 去重保先")


# ---------------- ② 文案 ----------------

func _test_describe() -> void:
	var tr := TextDB.new()
	tr.load_texts()
	var ch: Array = ChallengeEval.norm_challenges([
		{"id": "t", "type": "turn_limit", "turns": 2},
		{"id": "n", "type": "no_death"},
	])
	_check(ChallengeEval.describe(ch[0], tr) == "在 2 回合内通关", "describe: turn_limit 参数代入")
	_check(ChallengeEval.describe(ch[1], tr) == "无人阵亡", "describe: no_death 文案")
	_check(ChallengeEval.describe({}, tr) == "", "describe: 空挑战回退空串")


# ---------------- ③ 判定 ----------------

func _test_evaluate() -> void:
	var ch: Array = ChallengeEval.norm_challenges([
		{"id": "t", "type": "turn_limit", "turns": 2},
		{"id": "n", "type": "no_death"},
	])
	# turn_limit 边界：玩家第 2 回合内清场 → turn_no == 2 成立；到第 3 回合失败
	var r1 := ChallengeEval.evaluate(ch, {"turn_no": 2, "player_fallen": {}})
	_check(r1["t"] == true and r1["n"] == true, "evaluate: 2 回合内 + 无阵亡 全达成")
	var r2 := ChallengeEval.evaluate(ch, {"turn_no": 3, "player_fallen": {}})
	_check(r2["t"] == false and r2["n"] == true, "evaluate: 超回合只丢 turn_limit 星")
	# no_death：阵亡未复活 → 丢星；复活递减回 0（拍板口径）→ 拿星
	var r3 := ChallengeEval.evaluate(ch, {"turn_no": 1, "player_fallen": {"chr_a": 1}})
	_check(r3["n"] == false, "evaluate: 有未复活阵亡丢 no_death 星")
	var r4 := ChallengeEval.evaluate(ch, {"turn_no": 1, "player_fallen": {}})
	_check(r4["n"] == true, "evaluate: 复活递减清零（阵亡已抵消）拿星")
	var r5 := ChallengeEval.evaluate(ch, {"turn_no": 1, "player_fallen": "junk"})
	_check(r5["n"] == true, "evaluate: fallen 脏数据按空处理")
	_check(ChallengeEval.evaluate([], {"turn_no": 1, "player_fallen": {}}).is_empty(), "evaluate: 无挑战空结果")


# ---------------- ④ 解锁 ----------------

func _test_unlock() -> void:
	var catalog := CatalogDB.new()
	# 归一：campaign.json 里 Battle0004 带 unlock（clear_all 前三关），其余缺省 {}
	var model := catalog.load_campaign_model()
	var nodes: Array = (model.get("chapters", []) as Array)[0].get("nodes", [])
	_check(nodes.size() == 4, "unlock: 主线四关全数归一")
	var unlocks: Array = []
	for n: Dictionary in nodes:
		unlocks.append(n.get("unlock", "missing"))
	_check(unlocks[0] is Dictionary and unlocks[1] is Dictionary and unlocks[2] is Dictionary
		and not (unlocks[0] as Dictionary).has("clear_all") and not (unlocks[1] as Dictionary).has("clear_all")
		and not (unlocks[2] as Dictionary).has("clear_all"),
		"unlock: 前三关 unlock 缺省无 clear_all（恒开放）")
	_check(unlocks[3] is Dictionary and (unlocks[3] as Dictionary).has("clear_all"),
		"unlock: Battle0004 带 unlock.clear_all 段")
	# 判定：全通关才开；只通两关仍锁；前三关（unlock {} 缺省）恒开
	var need: Array = (unlocks[3] as Dictionary).get("clear_all", [])
	var paths: Array = []
	for n: Dictionary in nodes:
		paths.append(str(n.get("path", "")))
	_check(CatalogDB.is_node_unlocked(nodes[0], []) and CatalogDB.is_node_unlocked(nodes[1], [])
		and CatalogDB.is_node_unlocked(nodes[2], []), "unlock: 前三关缺省恒开放")
	_check(CatalogDB.is_node_unlocked(nodes[3], []) == false, "unlock: 全未通关 Battle0004 锁定")
	_check(CatalogDB.is_node_unlocked(nodes[3], [paths[0], paths[1]]) == false, "unlock: 只通两关仍锁")
	_check(CatalogDB.is_node_unlocked(nodes[3], paths) == true, "unlock: 前三关全通关开放")
	_check(CatalogDB.is_node_unlocked(nodes[0], []) == true, "unlock: 无 unlock 字段恒开放")
	_check(CatalogDB.is_node_unlocked({"unlock": "junk"}, []) == true, "unlock: 非字典 unlock 恒开放")


# ---------------- ⑤ 持久化 ----------------

func _test_persistence() -> void:
	_backup_save()
	_backed_up = true  # 备份落袋即置位：此后任何崩溃/超时退出都经 _finalize 还原
	var saver := SaveSystem.new()
	var p1 := "user://challenge_test_l1.json"
	var p2 := "user://challenge_test_l2.json"
	# 只增不减：两次记录，第二次含 false 也不清已写入的星
	var newly1: Array = saver.record_challenge_result(p1, {"a": true, "b": false})
	_check(newly1 == ["a"], "persist: 首次只记 true 项")
	var newly2: Array = saver.record_challenge_result(p1, {"a": true, "b": true})
	_check(newly2 == ["b"], "persist: 已达成项不再重复计入新获得")
	var stars := saver.read_challenge_stars()
	_check(stars.has(p1) and (stars[p1] as Dictionary).has("a")
		and (stars[p1] as Dictionary).has("b"), "persist: 星级只增不减两星俱在")
	# 多关隔离 + 零新增不动盘
	var before := FileAccess.get_file_as_string(SAVE_PATH)
	_check(saver.record_challenge_result(p2, {"a": false}).is_empty(), "persist: 全 false 零新增")
	_check(FileAccess.get_file_as_string(SAVE_PATH) == before, "persist: 零新增不写盘")
	saver.record_challenge_result(p2, {"c": true})
	stars = saver.read_challenge_stars()
	_check(stars.has(p1) and stars.has(p2), "persist: 多关星级互不覆盖")
	# progress 合并纪律：预置通关标记与布阵记忆，记录星级后两者必须俱在（同 record_progress 纪律）
	var preset := {
		"version": SaveSystem.SAVE_VERSION,
		"progress": {
			"cleared_levels": ["res://keep_me.json"],
			"formation_memory": {"res://keep_me.json": {"squad": ["chr_x"], "assign": {}}},
		},
	}
	var f0 := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f0.store_string(JSON.stringify(preset, "  "))
	f0.close()
	saver.record_challenge_result(p1, {"d": true})
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	var prog: Dictionary = (data as Dictionary).get("progress", {})
	_check((prog.get("cleared_levels", []) as Array).has("res://keep_me.json"), "persist: 通关标记键保留")
	_check((prog.get("formation_memory", {}) as Dictionary).has("res://keep_me.json"), "persist: 布阵记忆键保留")
	_check((prog.get("challenge_stars", {}) as Dictionary).has(p1), "persist: challenge_stars 落盘")
	# 还原交 _finalize（quit 必经）：中途崩溃也能保底，不在此处提前还原
