extends SceneTree
## 无伤害辅助技（恶计挂虚弱类）预估面板回归：
## 纯 buff/debuff 技能（effects 无 damage/aoe_damage/heal）锁定时不得预测伤害——
## 旧实现把空伤害参数喂给 calc_skill_damage，被当普攻公式（atk_scale 缺省 1）误算出伤害。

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


func _mk(team: String, name: String, anchor: Vector2i) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = team
	u.unit_name = name
	u.size = 1
	u.position = Vector2(anchor.x * 64 + 32.0, anchor.y * 64 + 32.0)
	return u


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var caster := _mk("player", "谋士", Vector2i(4, 4))
	var tgt := _mk("enemy", "敌将", Vector2i(4, 6))
	for u: Unit in [caster, tgt]:
		m.add_child(u)
	var roster: Array[Unit] = [caster, tgt]
	m.units = roster
	m.abilities.units = roster
	tgt.hp = 20
	tgt.max_hp = 20
	# 恶计（sinister_scheme）：仅 apply_buff，无任何伤害/治疗效果（数据层单源 skills.json）
	var skill: Dictionary = m.skill_defs.get("sinister_scheme", {})
	_check(not skill.is_empty(), "前置：skill_defs 已装载恶计")
	m.forecast.update_battle_forecast(caster, tgt, skill)
	var dmg_label: Label = m.forecast.def_card["dmg_label"]
	_check(dmg_label.text.contains("无伤害"),
		"辅助技右卡显示\"无伤害\"（实际：%s）" % [dmg_label.text])
	var hp_text: Label = m.forecast.def_card["hp_text"]
	_check(hp_text.text == "HP 20 → 20", "辅助技右卡 HP 不变（实际：%s）" % [hp_text.text])
	_check(not m.forecast.info.visible, "辅助技无护卫预告行")
	_check(m.forecast.get("crit") == null, "暴击显示已随暴击体系整体移除（2026-11-20）")
	# 对照：普攻仍正常预测伤害（守卫回归不破；atk 5 − def 0 = 5，HP 20 → 15）
	m.forecast.update_battle_forecast(caster, tgt)
	_check(m.forecast.def_card["dmg_label"].text.contains("受到 5"),
		"普攻右卡显示伤害 5（实际：%s）" % [m.forecast.def_card["dmg_label"].text])
	_check(m.forecast.def_card["hp_text"].text == "HP 20 → 15",
		"普攻右卡 HP 20 → 15（实际：%s）" % [m.forecast.def_card["hp_text"].text])
	# 回归：先登（def_plus_strike 定点伤害）曾被误判为辅助技显示"无伤害"——
	# 伤害 = 施法者防御 5 + 2 = 7（定点不减目标防御，与 _fx_def_plus_strike 结算同口径）
	caster.def = 5
	var xd: Dictionary = m.skill_defs.get("xian_deng", {})
	_check(not xd.is_empty(), "前置：skill_defs 已装载先登")
	m.forecast.update_battle_forecast(caster, tgt, xd)
	_check(m.forecast.def_card["dmg_label"].text.contains("7"),
		"先登右卡显示伤害 7（实际：%s）" % [m.forecast.def_card["dmg_label"].text])
	_check(m.forecast.def_card["hp_text"].text == "HP 20 → 13",
		"先登右卡 HP 20 → 13（实际：%s）" % [m.forecast.def_card["hp_text"].text])
	_check(m.executor.preview_unit_damage(caster, tgt, xd) == 7,
		"preview_unit_damage(先登) = 5+2 = 7")
	_check(m.executor.preview_unit_damage(caster, tgt,
		m.skill_defs.get("sinister_scheme", {})) == -1, "辅助技 preview_unit_damage = -1（无伤害分支）")
	_check(m.executor.has_direct_damage(xd) and not m.executor.has_direct_damage(
		m.skill_defs.get("sinister_scheme", {})), "has_direct_damage：先登=true / 恶计=false")
	print("%d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)
