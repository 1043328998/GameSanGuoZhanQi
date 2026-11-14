extends SceneTree
## 无头冒烟：AbilityDesc 格式化（无单位上下文路径 + 记号保真）

func _init() -> void:
	var desc_cls: GDScript = load("res://scripts/ui/ability_desc.gd")
	var fails := 0
	# 1. 无上下文：记号原样保留
	var r1: String = desc_cls.format("对目标造成【/攻击50%/】点伤害")
	if r1 != "对目标造成【/攻击50%/】点伤害":
		fails += 1
		print("FAIL case1: ", r1)
	# 2. 无上下文：防御 + 多个记号
	var r2: String = desc_cls.format("造成【/防御/】点伤害，获得【/防御/】点护盾")
	if r2 != "造成【/防御/】点伤害，获得【/防御/】点护盾":
		fails += 1
		print("FAIL case2: ", r2)
	# 3. 不含记号：原文直通
	var r3: String = desc_cls.format("射程2的单体法术，造成 atk+7-防御 的伤害")
	if r3 != "射程2的单体法术，造成 atk+7-防御 的伤害":
		fails += 1
		print("FAIL case3: ", r3)
	# 4. buff 名引用【钝刃】不受影响（非 /…/ 记号不碰）
	var r4: String = desc_cls.format("施加【钝刃】1回合")
	if r4 != "施加【钝刃】1回合":
		fails += 1
		print("FAIL case4: ", r4)
	# 5. 火炎描述（施加者语义，无实例 → 保留）
	var r5: String = desc_cls.format("行动结束时受到施加者【/攻击20%/】点伤害")
	if r5 != "行动结束时受到施加者【/攻击20%/】点伤害":
		fails += 1
		print("FAIL case5: ", r5)
	print("ABILITY_DESC_SMOKE_OK" if fails == 0 else "ABILITY_DESC_SMOKE_FAIL %d" % fails)
	quit(fails)
