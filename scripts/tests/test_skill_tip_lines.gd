extends SceneTree
## 技能信息卡分区字段表（SkillPanel._build_tip_lines）测试（2026-12-01 信息卡分区改造）：
## 覆盖：消耗区（MP/冷却）/ 施法距离 / 效果范围（diamond）/ 伤害目标
## （friendly_fire→所有单位、默认敌方；恢复目标 self→自身）/
## 技能效果行（伤害量化与结算同公式 round(攻击×atk_scale)+power、治疗、mp_spent、
## 击退、突刺、swap、防御加值 def_plus_strike + blocked_buff）/ Buff 区（名称/属性修正/持续/叠加规则）。
## 口径：不显示伤害类型行（结算防御默认、无视防御归天赋）、无备注行。
## 不依赖场景树（Main 不挂树）。
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_skill_tip_lines.gd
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


## 行数组拍平成可断言的纯文本：divider → "──"，head → "◆头"，
## 文本行剥 BBCode 标签（保留文字内容）
func _flat(lines: Array) -> String:
	var out: Array = []
	for item: Variant in lines:
		if item is Dictionary:
			if bool(item.get("divider", false)):
				out.append("──")
			elif item.has("head"):
				out.append("◆" + str(item["head"]))
			else:
				out.append(TextDB.new().strip_bbcode(str(item.get("text", ""))))
		else:
			out.append(str(item))
	return " ｜ ".join(out)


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


func _mk_panel() -> SkillPanel:
	var main := Main.new()
	var td := TextDB.new()
	td.load_texts()
	main.text_db = td
	main.executor = SkillExecutor.new()
	main.skill_defs = {
		"arrow_rain": {
			"name": "箭雨",
			"description": "选择射程内格子（含敌方所在格），对菱形1格内所有单位造成【/攻击-2/】点伤害并施加【碎甲】1回合（不分敌我）",
			"params": {"mp_cost": 4.0, "cooldown": 2.0, "range": 2.0},
			"gameplay": {"type": "active", "effects": [
				{"func": "aoe_damage", "area": "diamond", "area_size": 1.0,
					"atk_scale": 1.0, "power": -2.0, "damage_type": "physical",
					"friendly_fire": true},
				{"func": "apply_buff", "buff": "sunder_armor", "to": "aoe_victims"},
			]},
		},
		"xian_deng": {
			"name": "先登",
			"description": "对目标造成【/防御+2/】点伤害并击退1格，若被阻挡则施加【脱力】，持续1回合",
			"params": {"mp_cost": 4.0, "cooldown": 0.0, "range": 1.0},
			"gameplay": {"type": "active", "effects": [
				{"func": "def_plus_strike", "plus": 2.0, "knock_distance": 1.0,
					"blocked_buff": "exhaustion"},
			]},
		},
		"emergency_supply": {
			"name": "紧急补给",
			"description": "消耗自身全部 MP，恢复等量 HP",
			"params": {"mp_cost": 0.0, "cooldown": 0.0, "range": 1.0,
				"consume_all_mp": true, "target": "self"},
			"gameplay": {"type": "active", "effects": [
				{"func": "heal", "flat_from_caster": "mp_spent"},
			]},
		},
		"displacement": {
			"name": "移形换位",
			"description": "与任一单位交换位置，自身恢复【4】点生命",
			"params": {"mp_cost": 4.0, "cooldown": 0.0, "range": 2.0},
			"gameplay": {"type": "active", "effects": [
				{"func": "swap", "power": 4.0},
			]},
		},
	}
	main.buff_defs = {
		"sunder_armor": {
			"name": "碎甲",
			"description": "防御-1（Def 允许为负，受到伤害增加）",
			"gameplay": {"modifiers": [{"op": "add", "stat": "def", "value": -1.0}]},
			"params": {"debuff": true, "duration": 1.0, "stack": "replace"},
		},
		"exhaustion": {
			"name": "脱力",
			"description": "攻击-2（造成伤害后移除）",
			"gameplay": {"modifiers": [{"op": "add", "stat": "atk", "value": -2.0}],
				"remove_on": "deal_damage"},
			"params": {"debuff": true, "duration": 1.0, "stack": "refresh"},
		},
	}
	var panel := SkillPanel.new()
	panel.main = main
	return panel


func _run() -> void:
	var panel := _mk_panel()
	var u := _mk_unit(20, 5)   # eff_atk=20, eff_def=5

	# ── 箭雨：全分区（消耗/距离/范围/类型/效果/Buff/备注）──
	var t: String = _flat(panel._build_tip_lines(u, panel.main.skill_defs["arrow_rain"]))
	print("  [箭雨] " + t)
	_check(t.contains("MP 消耗：4　　冷却：2"), "箭雨：消耗区 MP+冷却")
	_check(t.contains("施法距离"), "箭雨：施法距离字段")
	_check(t.contains("2 格"), "箭雨：距离值")
	_check(t.contains("菱形 1 格"), "箭雨：效果范围 diamond")
	_check(!t.contains("不分敌我") or t.contains("伤害目标"), "箭雨：不分敌我不挂在范围行")
	_check(t.contains("伤害目标"), "箭雨：伤害目标字段")
	_check(!t.contains("不分敌我"), "箭雨：面板不出现「不分敌我」字样（默认规则不展示）")
	_check(t.contains("伤害目标"), "箭雨：伤害目标字段")
	_check(t.contains("所有单位"), "箭雨：friendly_fire → 所有单位")
	_check(!t.contains("物理伤害"), "箭雨：无伤害类型行（结算防御是默认规则）")
	_check(t.contains("◆技能效果"), "箭雨：效果区小节头")
	_check(t.contains("造成 18 点伤害"), "箭雨：伤害量化 round(20×1)+(-2)=18")
	_check(t.contains("◆施加 Buff"), "箭雨：Buff 区小节头")
	_check(t.contains("【碎甲】"), "箭雨：Buff 名称")
	_check(t.contains("命中目标获得"), "箭雨：施加对象 aoe_victims")
	_check(t.contains("防御 -1"), "箭雨：Buff 属性修正")
	_check(t.contains("持续 1 回合"), "箭雨：Buff 持续")
	_check(t.contains("重复施加覆盖"), "箭雨：Buff 叠加规则 replace")
	_check(!t.contains("备注"), "箭雨：无备注行")

	# ── 先登：防御加值 + 击退 + blocked_buff ──
	t = _flat(panel._build_tip_lines(u, panel.main.skill_defs["xian_deng"]))
	print("  [先登] " + t)
	_check(t.contains("造成等同于自身防御 +7 的伤害"), "先登：eff_def(5)+plus(2)=7")
	_check(t.contains("被阻挡的目标获得"), "先登：blocked_buff 施加对象")
	_check(t.contains("【脱力】"), "先登：脱力 buff")
	_check(t.contains("攻击 -2"), "先登：脱力修正")
	_check(t.contains("重复施加刷新持续时间"), "先登：refresh 规则")
	_check(t.contains("伤害目标"), "先登：伤害目标字段")
	_check(t.contains("敌方"), "先登：无 friendly_fire → 敌方")

	# ── 紧急补给：mp_spent 治疗 + 无冷却 ──
	t = _flat(panel._build_tip_lines(u, panel.main.skill_defs["emergency_supply"]))
	print("  [紧急补给] " + t)
	_check(t.contains("MP 消耗：0"), "紧急补给：无冷却时只显示 MP")
	_check(!t.contains("冷却"), "紧急补给：不渲染冷却字段")
	_check(t.contains("恢复等同于消耗 MP 的生命"), "紧急补给：mp_spent 文案")
	_check(t.contains("恢复目标"), "紧急补给：恢复目标字段")
	_check(t.contains("自身"), "紧急补给：target=self → 自身")

	# ── 移形换位：swap + 自疗 ──
	t = _flat(panel._build_tip_lines(u, panel.main.skill_defs["displacement"]))
	print("  [移形换位] " + t)
	_check(t.contains("与目标交换位置"), "移形换位：swap 行")
	_check(t.contains("恢复 4 点生命"), "移形换位：power 自疗")

	print("")
	if failures == 0:
		print("技能信息卡分区字段表测试：全绿，%d 项通过" % checks)
	else:
		print("技能信息卡分区字段表测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
