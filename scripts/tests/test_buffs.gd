extends SceneTree
## buff 系统测试（架构重构方案 · 阶段 B）
## 覆盖：eff_* 修正计算（add/mul 混合）、到期撤销、三种叠加规则、衰减边界、目录校验。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_buffs.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0
var buff_defs: Dictionary = {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# 目录加载与校验（与 main 启动同一入口同一口径）
	var catalog := CatalogDB.new()
	buff_defs = catalog.load_buffs()
	_check(buff_defs.size() >= 5, "buffs.json 加载 %d 条（≥5，含本批新增）" % buff_defs.size())
	var executor := SkillExecutor.new()
	for bf: Variant in buff_defs.values():
		for err: Variant in executor.validate_buff(bf):
			_check(false, "目录校验: " + str(err))
	_check(failures == 0, "目录 %d 条全部通过 validate_buff" % buff_defs.size())
	_check(int(buff_defs["armor_break"].get("params", {}).get("duration", 0)) == 1 and bool(buff_defs["armor_break"].get("params", {}).get("debuff", false)), "破甲：duration 1 的战前减益")
	_check(int(buff_defs["wither"].get("params", {}).get("duration", 0)) == 1 and str(buff_defs["wither"].get("params", {}).get("stack", "")) == "refresh", "虚弱：duration 1 的 refresh 减益（设计.xlsx v6 口径）")
	var wm: Array = buff_defs["wither"].get("gameplay", {}).get("modifiers", [])
	_check(wm.size() == 1 and str(wm[0].get("stat", "")) == "atk" and int(wm[0].get("value", 0)) == -2, "虚弱：atk -2（11-29 裁定，防描述/数值漂移回归）")

	_test_eff_calc()
	_test_stack_rules()
	_test_expiry()
	_test_self_applied_grace()
	print("")
	if failures == 0:
		print("buff 测试：全绿，%d 项通过" % checks)
	else:
		print("buff 测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _mk_unit() -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = "player"
	u.atk = 5
	u.def = 2
	return u


# ---------------------------------------------------------------- 修正计算

func _test_eff_calc() -> void:
	print("[eff_*] 属性修正计算")
	var u := _mk_unit()
	_check(u.eff_atk() == 5 and u.eff_def() == 2, "无 buff 时 eff 恒等于基础值")
	u.add_buff(buff_defs["rage"], "测试员")
	_check(u.eff_atk() == 8, "rage（atk+3）→ eff_atk 8")
	_check(u.atk == 5, "基础值 atk 不被改写（到期无需回减）")
	u.add_buff({"id": "double", "params": {"duration": 2, "stack": "stack"}, "gameplay": {"modifiers": [{"stat": "atk", "op": "mul", "value": 2.0}]}}, "测试员")
	_check(u.eff_atk() == 16, "add 先加后乘 mul：(5+3)×2 = 16")
	u.add_buff({"id": "shatter", "params": {"duration": 2, "stack": "stack"}, "gameplay": {"modifiers": [{"stat": "def", "op": "add", "value": -2}]}}, "测试员")
	_check(u.eff_def() == 0, "负值修正 def 2-2 = 0")
	u.remove_buff("double")
	u.remove_buff("shatter")
	_check(u.eff_atk() == 8, "移除 mul 后回到 8（add 修正仍在）")


# ---------------------------------------------------------------- 叠加规则

func _test_stack_rules() -> void:
	print("[stack] replace / refresh / stack")
	var u := _mk_unit()
	u.add_buff(buff_defs["rage"], "甲")
	u.add_buff(buff_defs["rage"], "乙")
	_check(u.buffs.size() == 1 and u.buffs[0].source == "乙", "replace：同 id 覆盖为单个新实例")
	var r: BattleBuff = u.buffs[0]
	r.remaining = 1
	u.add_buff(buff_defs["weaken"], "丙")  # weaken = refresh
	u.add_buff(buff_defs["weaken"], "丁")
	_check(u.buffs.size() == 2 and r.remaining == 1, "refresh：不同 id 并存，互不影响")
	u.add_buff({"id": "triple", "params": {"duration": 9, "stack": "stack", "max_stack": 2}, "gameplay": {"modifiers": []}}, "戊")
	u.add_buff({"id": "triple", "params": {"duration": 9, "stack": "stack", "max_stack": 2}, "gameplay": {"modifiers": []}}, "己")
	u.add_buff({"id": "triple", "params": {"duration": 9, "stack": "stack", "max_stack": 2}, "gameplay": {"modifiers": []}}, "庚")
	var triple := 0
	for b: BattleBuff in u.buffs:
		if b.id == "triple":
			triple += 1
	_check(triple == 2, "stack：达 max_stack=2 上限后忽略新施加")


# ---------------------------------------------------------------- 到期撤销

func _test_expiry() -> void:
	print("[tick_buffs] 衰减与到期")
	var u := _mk_unit()
	u.add_buff(buff_defs["rage"], "测试员")   # duration 3
	u.add_buff(buff_defs["weaken"], "测试员")  # duration 2
	_check(not u.tick_buffs() and u.buffs.size() == 2, "第 1 次衰减：3→2、2→1，均未到期")
	u.tick_buffs()
	_check(u.buffs.size() == 1, "第 2 次衰减：weaken 到期移除，rage 2→1 保留")
	_check(u.eff_atk() == 8 and u.eff_def() == 2, "rage 仍生效（atk 8）、weaken 已撤销（def 回 2）")
	u.tick_buffs()
	_check(u.buffs.is_empty() and u.eff_atk() == 5, "第 3 次衰减：rage 到期，eff_atk 回基础值 5")


# ------------------------------------------------- 自施保护（2026-11-21 根治）

func _test_self_applied_grace() -> void:
	print("[tick_buffs] 自施 buff 首拍保护（列阵根治）")
	var u := _mk_unit()
	var foe := _mk_unit()
	foe.team = "enemy"
	# 自施 duration 1（列阵口径）：首个 tick（= 施法行动收尾）跳过，活到下一个敌方阶段
	u.add_buff(buff_defs["formation"], u.unit_name, u)
	_check(u.buffs.size() == 1 and u.buffs[0].remaining == 1, "自施加：formation 在场 remaining 1")
	u.tick_buffs()
	_check(u.buffs.size() == 1 and u.buffs[0].remaining == 1, "第 1 次衰减：自施首拍跳过（remaining 仍为 1）")
	u.tick_buffs()
	_check(u.buffs.is_empty(), "第 2 次衰减：formation 到期（覆盖到下一次行动收尾）")
	# 敌方施加的 duration 1 减益：不受保护，仍精确覆盖"下一次行动"（11-08 口径不变）
	u.add_buff(buff_defs["armor_break"], foe.unit_name, foe)
	u.tick_buffs()
	_check(u.buffs.is_empty(), "敌方施加减益：首个 tick 即到期（保护不误伤减益语义）")
	# 自施 refresh：刷新视同重新施加，同样享受首拍保护
	u.add_buff(buff_defs["formation"], u.unit_name, u)
	u.tick_buffs()
	u.add_buff(buff_defs["formation"], u.unit_name, u)  # 自施刷新
	u.tick_buffs()
	_check(u.buffs.size() == 1 and u.buffs[0].remaining == 1, "自施 refresh：首拍保护重新生效（remaining 1）")
	u.tick_buffs()
	_check(u.buffs.is_empty(), "refresh 后第 2 拍：到期移除")
