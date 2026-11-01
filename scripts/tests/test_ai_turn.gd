extends SceneTree
## 敌人回合行为回归测试（架构重构期间捕获的遗留 bug 固化）：
## ① 泰坦（3×3，move=2）必须向玩家移动——旧 AI 落点评估把锚点格当 1×1 算距离，
##    大单位身体延伸格的优势被丢弃，导致"永远找不到更近落点"而整局冻结（2026-10-15 修复）
## ② 敌人回合必须有实际攻击发生（法师掉血）——验证结算链在 AI 侧正常
##
## 运行：godot --headless --path D:\game-01 -s res://scripts/tests/test_ai_turn.gd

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
	# 关卡钉死 level_01：战役选关依赖本机通关进度（cleared_levels 全通关回第一关、
	# 新关入役后直接选新关），前置"泰坦在 (8,0)"只成立于 level_01——
	# campaign 加 level_04 后本测试曾选中 level_04 导致 4 项前置全红（2026-11-01 实报）
	Main.pending_level_path = "res://levels/level_01.json"
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var titan_start := Vector2i(-1, -1)
	var mage_hp_before := -1
	for u: Unit in m.units:
		if not is_instance_valid(u):
			continue
		if u.unit_name == "泰坦":
			titan_start = u.anchor_cell()
		elif u.unit_name == "法师":
			mage_hp_before = u.hp
	_check(titan_start == Vector2i(8, 0), "前置：泰坦出生在 (8,0)（关卡未改动）")
	_check(mage_hp_before > 0, "前置：法师在场且满血")
	# 无命中博弈：攻击必中掉血，"法师掉血"断言天然确定（暴击只增伤，不影响掉血成立）
	await m._run_enemy_turn()
	var titan_moved := false
	var mage_hp_after := -1
	for u: Unit in m.units:
		if not is_instance_valid(u):
			continue
		if u.unit_name == "泰坦":
			titan_moved = u.anchor_cell() != titan_start
		elif u.unit_name == "法师":
			mage_hp_after = u.hp
	_check(titan_moved, "3×3 泰坦必须向玩家移动（冻结 bug 回归）")
	_check(mage_hp_after >= 0 and mage_hp_after < mage_hp_before, "敌人回合必须有攻击结算（法师掉血）")
	print("")
	if failures == 0:
		print("AI 回合测试：全绿，%d 项通过" % checks)
	else:
		print("AI 回合测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
