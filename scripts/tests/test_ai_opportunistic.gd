extends SceneTree
## 机会攻击回归测试（台账 #24）：
## 泰坦贴身有玩家 A，远处有残血可击杀的玩家 B（评分远高于 A）→
## 旧逻辑：泰坦无视 A、追 B 且多半原地冻结；修复后：本回合够不着 B 时改打够得着的最优者 A。
## 配套约束：B 必须毫发无损（不能隔空打到），A 必须掉血。

var m
var checks := 0
var failures := 0
const CS := 64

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


func _run() -> void:
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	var titan := _mk("enemy", "泰坦", Vector2i(5, 4), 3)
	var a := _mk("player", "狂战士", Vector2i(4, 6), 1)
	var b := _mk("player", "祭司", Vector2i(1, 8), 1)
	# 必须挂进场景树：结算里的 Tween/Timer 只在树内节点上才会推进
	m.add_child(titan)
	m.add_child(a)
	m.add_child(b)
	var roster: Array[Unit] = [titan, a, b]
	m.units = roster
	m.targeting.units = roster
	b.hp = 3  # 可击杀 → ① 评分最高（+100），但距离 6 本回合无论如何够不着
	_check(Rules.unit_distance(titan, a) == 1, "前置：A 贴身（距离 1）")
	_check(Rules.unit_distance(titan, b) > titan.range, "前置：B 在普攻射程外")
	await m._enemy_act(titan)
	_check(a.hp < 10, "机会攻击：贴身目标 A 必须掉血（%d→%d）" % [10, a.hp])
	_check(b.hp == 3, "远处目标 B 毫发无损（不可隔空）")
	print("")
	if failures == 0:
		print("机会攻击测试：全绿，%d 项通过" % checks)
	else:
		print("机会攻击测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
