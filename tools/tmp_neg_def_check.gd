extends SceneTree

# 临时复现脚本：负防御目标的技能伤害验证（物理/法术、普攻对照）
# 运行：Godot --headless -s tools/tmp_neg_def_check.gd

class StubBoard extends GridBoard:
	func terrain_defense(_u: Unit) -> int:
		return 0


var failures := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk(atk: int, def: int) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = "player"
	u.atk = atk
	u.def = def
	u.max_hp = 100
	u.hp = 100
	return u


func _initialize() -> void:
	var resolver := preload("res://scripts/battle/combat_resolver.gd").new()
	resolver.board = StubBoard.new()
	var caster := _mk(20, 5)
	var target := _mk(10, 4)
	target.team = "enemy"

	var phys := {"func": "damage", "atk_scale": 1.0, "power": 0, "damage_type": "physical"}
	var mag := {"func": "damage", "atk_scale": 1.0, "power": 0, "damage_type": "magical"}

	var base_phys := resolver.calc_skill_damage(caster, target, phys)
	_check(base_phys == 16, "物理技能 基准（atk20-def4）= %d，期望 16" % base_phys)
	var base_mag := resolver.calc_skill_damage(caster, target, mag)
	_check(base_mag == 20, "法术技能 基准（无视防御）= %d，期望 20" % base_mag)

	# 目标防御 -4：eff_def = 0
	target.add_buff({"id": "w1", "params": {"duration": 9, "stack": "stack"}, "gameplay": {"modifiers": [{"stat": "def", "op": "add", "value": -2.0}]}}, "测试")
	target.add_buff({"id": "w2", "params": {"duration": 9, "stack": "stack"}, "gameplay": {"modifiers": [{"stat": "def", "op": "add", "value": -2.0}]}}, "测试")
	_check(target.eff_def() == 0, "目标 eff_def = %d，期望 0" % target.eff_def())
	var d0 := resolver.calc_skill_damage(caster, target, phys)
	_check(d0 == 20, "物理技能 打 0 防 = %d，期望 20（比基准多 4）" % d0)

	# 继续叠到负防御：eff_def = -3
	target.add_buff({"id": "w3", "params": {"duration": 9, "stack": "stack"}, "gameplay": {"modifiers": [{"stat": "def", "op": "add", "value": -3.0}]}}, "测试")
	_check(target.eff_def() == -3, "目标 eff_def = %d，期望 -3" % target.eff_def())
	var dneg := resolver.calc_skill_damage(caster, target, phys)
	_check(dneg == 23, "物理技能 打 -3 防 = %d，期望 23（应比 0 防多 3）" % dneg)
	var dneg_mag := resolver.calc_skill_damage(caster, target, mag)
	_check(dneg_mag == 20, "法术技能 打 -3 防 = %d，期望 20（法术无视防御，不变）" % dneg_mag)

	# 普攻对照
	var base_atk := resolver.calc_damage(caster, target)
	_check(base_atk == 23, "普攻 打 -3 防 = %d，期望 23" % base_atk)

	print("负防御复现检查：%s" % ("全部通过" if failures == 0 else "%d 项失败" % failures))
	quit(0 if failures == 0 else 1)
