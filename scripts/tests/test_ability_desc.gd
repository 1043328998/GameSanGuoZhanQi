extends SceneTree
## 技能描述动态数值记号（AbilityDesc.format）测试（2026-11-21 富文本标注落地）：
## 覆盖：【/攻击/】【/攻击±N/】【/攻击N%/】【/防御/】【/防御±N/】（本次新增）、无上下文原文保留、
## buff DoT 快照（【/攻击N%/】取施加瞬间 power）。
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_ability_desc.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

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


func _mk_unit(atk := 20, def := 5) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = "player"
	u.unit_name = "测试"
	u.atk = atk
	u.def = def
	u.hp = 30
	u.max_hp = 30
	u.position = Vector2(32, 32)
	return u


func _run() -> void:
	var u := _mk_unit(20, 5)  # eff_atk=20, eff_def=5
	_check(AbilityDesc.format("造成【/攻击/】点伤害", u) == "造成【20】点伤害", "【/攻击/】→ eff_atk")
	_check(AbilityDesc.format("造成【/攻击-1/】点伤害", u) == "造成【19】点伤害", "【/攻击-1/】→ 19")
	_check(AbilityDesc.format("造成【/攻击+3/】点伤害", u) == "造成【23】点伤害", "【/攻击+3/】→ 23")
	_check(AbilityDesc.format("造成【/攻击50%/】点伤害", u) == "造成【10】点伤害", "【/攻击50%/】→ round(20×0.5)=10")
	_check(AbilityDesc.format("造成【/防御/】点伤害", u) == "造成【5】点伤害", "【/防御/】→ eff_def")
	_check(AbilityDesc.format("造成【/防御+2/】点伤害", u) == "造成【7】点伤害", "【/防御+2/】→ 7（先登定点伤害）")
	_check(AbilityDesc.format("受到【/防御-1/】点伤害", u) == "受到【4】点伤害", "【/防御-1/】→ 4")
	# 多记号同句
	_check(AbilityDesc.format("攻【/攻击/】防【/防御+2/】", u) == "攻【20】防【7】", "同句多记号")
	# 无上下文 → 原文保留（不出现空值）
	_check(AbilityDesc.format("造成【/攻击-1/】点伤害") == "造成【/攻击-1/】点伤害", "无 unit → 原文保留")
	# 无记号 → 原样
	_check(AbilityDesc.format("施加【脱力】1回合", u) == "施加【脱力】1回合", "无记号原文不变")
	# 未知表达式 → 原文保留
	_check(AbilityDesc.format("【/移动力+1/】", u) == "【/移动力+1/】", "未知表达式原文保留")
	# format_with_stats（2026-11-28 布阵详情卡）：无 Unit，用属性字典实化——与 unit 上下文同公式同舍入
	var st := {"atk": 20, "def": 5}
	_check(AbilityDesc.format_with_stats("造成【/攻击-1/】点伤害", st) == "造成【19】点伤害",
		"format_with_stats：【/攻击-1/】→ 19")
	_check(AbilityDesc.format_with_stats("造成【/攻击50%/】点伤害", st) == "造成【10】点伤害",
		"format_with_stats：【/攻击50%/】→ 10")
	_check(AbilityDesc.format_with_stats("造成【/防御+2/】点伤害", st) == "造成【7】点伤害",
		"format_with_stats：【/防御+2/】→ 7")
	_check(AbilityDesc.format_with_stats("攻【/攻击/】防【/防御/】", st) == "攻【20】防【5】",
		"format_with_stats：同句多记号")
	_check(AbilityDesc.format_with_stats("造成【/攻击-1/】点伤害", {}) == "造成【/攻击-1/】点伤害",
		"format_with_stats：缺键 → 原文保留")
	_check(AbilityDesc.format_with_stats("造成【/攻击-1/】点伤害", {"atk": 20}) == "造成【19】点伤害",
		"format_with_stats：只缺 def，atk 表达式仍实化")
	_check(AbilityDesc.format_with_stats("施加【脱力】1回合", st) == "施加【脱力】1回合",
		"format_with_stats：无记号原文不变")

	print("")
	if failures == 0:
		print("AbilityDesc 记号测试：全绿，%d 项通过" % checks)
	else:
		print("AbilityDesc 记号测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
