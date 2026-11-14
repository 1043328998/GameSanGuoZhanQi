extends SceneTree
## 能力配置枚举硬校验测试（2026-11-07 单源改造）：
## 验证 AbilityConfig.validate_entry 对清单外枚举/缺参确实报错（不静默跳过），
## 且正式 ability-db 仓库全量校验 0 错误。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_ability_enums.gd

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
	var cfg := AbilityConfig.new()
	cfg.load_all()
	var all := cfg.validate_all()
	_check(all["talent"].is_empty() and all["skill"].is_empty() and all["buff"].is_empty(),
		"正式仓库全量校验 0 错误（天赋 %d / 技能 %d / buff %d 条）"
		% [cfg.talents.size(), cfg.skills.size(), cfg.buffs.size()])

	# 反向用例：清单外枚举必须报错
	var bad_talent := {"id": "x1", "name": "坏天赋", "status": "enabled",
		"params": {}, "gameplay": {"type": "no_such_type"}}
	_check(not AbilityConfig.validate_entry("talent", bad_talent).is_empty(),
		"天赋 type 枚举外 → 报错")
	var bad_fx := {"id": "x2", "name": "坏天赋", "status": "enabled",
		"params": {}, "gameplay": {"effects": [{"func": "follwup_damage", "fixed": 1}]}}
	_check(not AbilityConfig.validate_entry("talent", bad_fx).is_empty(),
		"触发效果 func 拼写错误（follwup_damage）→ 报错")
	var bad_skill := {"id": "x3", "name": "坏技能", "status": "enabled",
		"params": {"target": "unit_enemy"}, "gameplay": {"type": "active",
		"effects": [{"func": "damage"}]}}  # 缺 power
	_check(not AbilityConfig.validate_entry("skill", bad_skill).is_empty(),
		"damage 缺 power → 报错")
	var bad_skill_target := {"id": "x4", "name": "坏技能", "status": "enabled",
		"params": {"target": "enemyyyy"}, "gameplay": {"type": "active", "effects": []}}
	_check(not AbilityConfig.validate_entry("skill", bad_skill_target).is_empty(),
		"target 枚举外 → 报错")
	var bad_buff := {"id": "x5", "name": "坏buff", "status": "enabled",
		"params": {"duration": 0, "stack": "replac"}, "gameplay": {"modifiers": []}}
	var be := AbilityConfig.validate_entry("buff", bad_buff)
	_check(be.size() >= 2, "buff duration<1 且 stack 枚举外 → 各报一条")
	var bad_mod := {"id": "x6", "name": "坏buff", "status": "enabled",
		"params": {"duration": 2, "stack": "replace"},
		"gameplay": {"modifiers": [{"stat": "speed", "op": "add", "value": 1}]}}
	_check(not AbilityConfig.validate_entry("buff", bad_mod).is_empty(),
		"modifier stat 枚举外（speed 未注册）→ 报错")

	# 正向用例：合法条目不误报（含显示类天赋——无 type/effects 但有描述）
	var ok_display := {"id": "guard", "name": "护卫", "status": "enabled",
		"params": {}, "gameplay": {}, "description": "周围友军被普通攻击命中时代为承受伤害"}
	_check(AbilityConfig.validate_entry("talent", ok_display).is_empty(),
		"显示类天赋（name+description，无 type/effects）通过")

	print("")
	if failures == 0:
		print("枚举校验测试：全绿，%d 项通过" % checks)
	else:
		print("枚举校验测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
