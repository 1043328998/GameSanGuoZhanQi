extends SceneTree
## 辎重系统批次①测试（2026-11-26，方案 = docs/战场辎重系统方案.md §七批次①）：
## ① setup 归一（段存在即默认开启 / 缺省回退 / 非法值钳制 / 非字典 = 关闭）
## ② 数值口（入账 cap 钳顶 / 出账不足不动账 / 零负边界）
## ③ 回合边界（turn_income + extra_income / cap 生效 / 冷却递减钳 0 / 每回合次数复位）
## ④ 阵亡通报（敌方悬赏入账 / 无悬赏不给 / 我方进复阵队列 / 重复阵亡覆盖冷却）
## ⑤ Unit.drop_supply 字段（setup 解析 / 缺省 0 / 负值钳 0）
## 输入全部自造（纪律 #29：测试环境钉死在本测试内），不碰存档/进度。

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


func _mk_sys(defs: Variant) -> SupplySystem:
	var s := SupplySystem.new()
	s.setup(defs)
	return s


func _mk_unit(team: String, character_id: String, drop_supply: int) -> Unit:
	var u := Unit.new()
	u.cell_size = 64
	u.team = team
	u.character_id = character_id
	u.drop_supply = drop_supply
	return u


func _run() -> void:
	# ---------------- ① setup 归一 ----------------
	var s0 := _mk_sys("not a dict")
	_check(not s0.enabled, "setup：非字典 = 关闭（旧关/坏配置零影响）")

	var s1 := _mk_sys({})
	_check(s1.enabled, "setup：空段存在即默认开启")
	_check(s1.value == 0 and s1.turn_income == 0 and s1.cap == 0, "setup：空段全部回退安全零值")
	_check(not s1.respawn_enabled and s1.respawn_cooldown == 0, "setup：respawn 缺省关闭/零冷却")

	var s2 := _mk_sys({"enabled": false, "start": 50})
	_check(not s2.enabled and s2.start == 50, "setup：显式 enabled:false 保留其他字段归一")

	var s3 := _mk_sys({"start": -5, "turn_income": -2, "cap": -1,
		"per_turn": {"reinforce": -3, "skill": 2}})
	_check(s3.start == 0 and s3.turn_income == 0 and s3.cap == 0, "setup：负数 start/turn_income/cap 钳 0")
	_check(s3.per_turn_reinforce == 0 and s3.per_turn_skill == 2, "setup：per_turn 负数钳 0、正值保留")

	var s4 := _mk_sys({"deploy_points": [[2, 8], [3, 8], [2, 8], "bad", [4]], "reserve_roster": ["a", "a", "", 5]})
	_check(s4.deploy_points == [Vector2i(2, 8), Vector2i(3, 8)], "setup：deploy_points 去重 + 非法项剔除")
	_check(s4.reserve_roster == ["a", "5"], "setup：reserve_roster 去空去重转字符串")

	var s5 := _mk_sys({"respawn": "bad", "character_cost": {"c1": 8, "c2": -1, "c3": 0}})
	_check(not s5.respawn_enabled and s5.respawn_cooldown == 0 and s5.respawn_cost == 0,
		"setup：respawn 非字典回退关闭")
	_check(s5.character_cost == {"c1": 8}, "setup：character_cost 只留正价")

	var s6 := _mk_sys({"points": [{"x": 7, "y": 4, "income": 2, "once_bonus": 3},
		{"x": -1, "y": 2}, {"y": 3}, "bad"]})
	_check(s6.points.size() == 1 and s6.points[0]["cell"] == Vector2i(7, 4) \
		and s6.points[0]["income"] == 2 and s6.points[0]["once_bonus"] == 3,
		"setup：points 归一（非法条目剔除、缺省补 0）")

	var s7 := _mk_sys({"start": 5, "skills": "bad", "per_turn": [1, 2]})
	_check(s7.value == 5 and s7.skills.is_empty() and s7.per_turn_reinforce == 0,
		"setup：skills/per_turn 非容器回退空")

	# ---------------- ② 数值口 ----------------
	var s8 := _mk_sys({"start": 5, "cap": 10})
	_check(s8.value == 5, "数值：开局 start 入账")
	_check(s8.add_supply(3) == 3 and s8.value == 8, "数值：正常入账")
	_check(s8.add_supply(100) == 2 and s8.value == 10, "数值：入账 cap 钳顶")
	var s8b := _mk_sys({"start": 0, "cap": 0})
	s8b.add_supply(9999)
	_check(s8b.value == 9999, "数值：cap=0 不限")
	_check(s8.add_supply(0) == 0 and s8.add_supply(-3) == 0 and s8.value == 10, "数值：零/负入账忽略")
	_check(not s8.try_spend(11) and s8.value == 10, "数值：出账不足不动账")
	_check(s8.try_spend(10) and s8.value == 0, "数值：出账精确相等成功")
	_check(s8.try_spend(1) == false, "数值：空账再出账失败")
	var s8c := _mk_sys({"start": 5})
	_check(s8c.try_spend(0), "数值：零价出账恒成功（免费动作预留）")

	# ---------------- ③ 回合边界 ----------------
	var s9 := _mk_sys({"start": 0, "turn_income": 2, "per_turn": {"reinforce": 1, "skill": 1}})
	s9.used_reinforce = 1
	s9.used_skill = 1
	s9.on_turn_boundary(3)
	_check(s9.value == 5, "边界：turn_income + extra_income 合并入账")
	_check(s9.used_reinforce == 0 and s9.used_skill == 0, "边界：每回合次数复位")
	s9.on_turn_boundary()
	_check(s9.value == 7, "边界：extra_income 缺省 0")
	var s9b := _mk_sys({"start": 9, "turn_income": 5, "cap": 10})
	s9b.on_turn_boundary(100)
	_check(s9b.value == 10, "边界：产出受 cap 钳顶")
	var s9c := _mk_sys({"respawn": {"enabled": true, "cooldown": 3}})
	s9c.respawn_queue = {"c1": 2, "c2": 1, "c3": 0}
	s9c.on_turn_boundary()
	_check(int(s9c.respawn_queue["c1"]) == 1 and int(s9c.respawn_queue["c2"]) == 0 \
		and int(s9c.respawn_queue["c3"]) == 0, "边界：冷却递减并钳 0")
	s9c.respawn_queue = {"c1": 5}
	s9c.on_turn_boundary()
	_check(int(s9c.respawn_queue["c1"]) == 4, "边界：多次边界持续递减")

	# ---------------- ④ 阵亡通报 ----------------
	var s10 := _mk_sys({"start": 0})
	s10.on_unit_died(_mk_unit("enemy", "chr_a", 7))
	_check(s10.value == 7, "阵亡：敌方悬赏入账")
	s10.on_unit_died(_mk_unit("enemy", "chr_b", 0))
	_check(s10.value == 7, "阵亡：无悬赏敌人不给")
	s10.on_unit_died(_mk_unit("player", "chr_c", 10))
	_check(s10.value == 7, "阵亡：我方单位无悬赏")

	var s11 := _mk_sys({"respawn": {"enabled": true, "cooldown": 3}})
	s11.on_unit_died(_mk_unit("player", "chr_d", 0))
	_check(int(s11.respawn_queue["chr_d"]) == 3, "阵亡：我方进复阵队列（冷却满值）")
	_check(s11.respawn_remaining("chr_d") == 3, "查询：复阵剩余冷却")
	_check(s11.respawn_remaining("chr_x") == -1, "查询：不在队列 = -1")
	s11.on_unit_died(_mk_unit("player", "chr_d", 0))
	_check(int(s11.respawn_queue["chr_d"]) == 3, "阵亡：重复阵亡覆盖冷却不叠加")
	s11.on_unit_died(_mk_unit("enemy", "chr_e", 0))
	_check(not s11.respawn_queue.has("chr_e"), "阵亡：敌方不进复阵队列")

	var s12 := _mk_sys({"respawn": {"enabled": false, "cooldown": 3}})
	s12.on_unit_died(_mk_unit("player", "chr_f", 0))
	_check(s12.respawn_queue.is_empty() and s12.respawn_remaining("chr_f") == -1, "阵亡：复阵关闭不进队列")

	var s13 := _mk_sys({"start": 0, "cap": 5})
	s13.on_unit_died(_mk_unit("enemy", "chr_g", 10))
	_check(s13.value == 5, "阵亡：悬赏入账受 cap 钳顶")

	var s14 := _mk_sys({"respawn": {"enabled": true, "cooldown": 1}})
	s14.on_unit_died(_mk_unit("player", "", 0))
	_check(s14.respawn_queue.is_empty(), "阵亡：无 character_id 不入队（GM 临时单位等）")

	# ---------------- ⑤ Unit.drop_supply 字段 ----------------
	var u1 := Unit.new()
	u1.setup({"team": "enemy", "name": "t", "drop_supply": 6}, 64)
	_check(u1.drop_supply == 6, "Unit.setup：drop_supply 解析")
	var u2 := Unit.new()
	u2.setup({"team": "enemy", "name": "t"}, 64)
	_check(u2.drop_supply == 0, "Unit.setup：缺省 0（旧关卡兼容）")
	var u3 := Unit.new()
	u3.setup({"team": "enemy", "name": "t", "drop_supply": -4}, 64)
	_check(u3.drop_supply == 0, "Unit.setup：负值钳 0")

	# ---------------- ⑥ 部署记账（批次②） ----------------
	var s20 := _mk_sys({"start": 10, "deploy_cost": 6, "respawn": {"enabled": true, "cooldown": 2, "cost": 8},
		"character_cost": {"chr_vip": 20}, "per_turn": {"reinforce": 1}})
	s20.set_reserve(["chr_a", "chr_a", "", "chr_b"])
	_check(s20.reserve_ids == ["chr_a", "chr_b"], "部署：预备池注入去空去重")
	# 增援分支：池成员/未上阵/金额/配额
	_check(s20.can_deploy("chr_a", false), "部署：预备池成员且金额够可增援")
	_check(not s20.can_deploy("chr_x", false), "部署：非池成员不可增援")
	s20.register_deployed("chr_b", 3)
	_check(not s20.can_deploy("chr_b", false), "部署：已上阵不可重复增援")
	_check(s20.value == 10, "部署：初始登记不扣费")
	_check(int(s20.unit_levels["chr_b"]) == 3, "部署：初始登记记等级快照")
	_check(s20.cost_of("chr_vip", false) == 20 and s20.cost_of("chr_a", false) == 6,
		"部署：价 = character_cost 覆盖 > 基础价")
	var poor := _mk_sys({"start": 3, "deploy_cost": 6})
	poor.set_reserve(["chr_a"])
	_check(not poor.can_deploy("chr_a", false), "部署：金额不足不可增援")
	_check(not poor.commit_deploy("chr_a", 1, false) and poor.value == 3,
		"部署：commit 扣费失败不动账")
	_check(s20.commit_deploy("chr_a", 2, false) and s20.value == 4 and s20.used_reinforce == 1,
		"部署：commit 扣费 + 每回合计数")
	_check("chr_a" in s20.deployed_ids and int(s20.unit_levels["chr_a"]) == 2,
		"部署：commit 登记已上阵 + 等级快照")
	_check(not s20.can_deploy("chr_b", false), "部署：每回合增援限 1（配额门控）")
	# 复阵分支：队列就绪/封禁/价
	var s21 := _mk_sys({"start": 10, "deploy_cost": 6, "respawn": {"enabled": true, "cooldown": 2, "cost": 8}})
	s21.on_unit_died(_mk_unit("player", "chr_d", 0))
	_check(not s21.can_deploy("chr_d", true), "复阵：冷却未就绪不可复阵")
	s21.respawn_queue["chr_d"] = 0
	_check(s21.can_deploy("chr_d", true) and s21.cost_of("chr_d", true) == 8,
		"复阵：冷却就绪可复阵（走复阵价）")
	s21.respawn_blocked["chr_d"] = true
	_check(not s21.can_deploy("chr_d", true) and s21.respawn_ready().is_empty(),
		"复阵：must_survive 封禁不可复阵、不出现在就绪名单")
	s21.respawn_blocked.erase("chr_d")
	_check(s21.respawn_ready() == ["chr_d"], "复阵：就绪名单数据源")
	_check(s21.commit_deploy("chr_d", 5, true) and s21.value == 2 \
		and not s21.respawn_queue.has("chr_d"), "复阵：commit 扣复阵价 + 出队")
	_check(int(s21.unit_levels["chr_d"]) == 5, "复阵：commit 更新等级快照（拍板①）")

	# ---------------- ⑦ 全局技能记账（批次④） ----------------
	var s30 := _mk_sys({"start": 10, "per_turn": {"skill": 1},
		"skills": [{"id": "heal", "cost": 4}, {"id": "miasma", "cost": 12}]})
	_check(s30.can_cast(0), "技能：金额够可施放")
	_check(not s30.can_cast(1), "技能：金额不足不可施放")
	_check(not s30.can_cast(2) and not s30.can_cast(-1), "技能：越界索引不可施放")
	_check(s30.commit_cast(0) and s30.value == 6 and s30.used_skill == 1,
		"技能：commit 扣费 + 每回合计数")
	_check(not s30.can_cast(0), "技能：每回合限 1（配额门控）")
	_check(not s30.commit_cast(1) and s30.value == 6, "技能：commit 扣费失败不动账")
	var s31 := _mk_sys({"start": 10, "skills": [{"id": "free", "cost": 0}]})
	_check(s31.can_cast(0) and s31.commit_cast(0) and s31.value == 10,
		"技能：零价技能扣费恒成功")

	# ---------------- ⑧ 支援点机关配额（拍板③，2026-11-28：部署点 1 回合只能部署 1 位） ----------------
	var s40 := _mk_sys({"start": 30, "deploy_cost": 6, "deploy_points": [[2, 8], [3, 8]]})
	_check(s40.point_per_turn == 1, "支援点：point_per_turn 缺省 1（每点每回合 1 位）")
	_check(s40.point_used.size() == 2 and int(s40.point_used[0]) == 0 and int(s40.point_used[1]) == 0,
		"支援点：point_used 与 deploy_points 平行建零")
	_check(s40.can_deploy_at(Vector2i(2, 8)) and s40.can_deploy_at(Vector2i(3, 8)), "支援点：两点初始可用")
	_check(not s40.can_deploy_at(Vector2i(9, 9)) and s40.point_index_at(Vector2i(9, 9)) == -1,
		"支援点：非支援点格不可用")
	s40.commit_deploy_at(Vector2i(2, 8))
	_check(int(s40.point_used[0]) == 1 and not s40.can_deploy_at(Vector2i(2, 8)),
		"支援点：commit 后该点本回合不可用")
	_check(s40.can_deploy_at(Vector2i(3, 8)) and s40.any_point_available(), "支援点：其他点不受影响")
	s40.commit_deploy_at(Vector2i(9, 9))  # 非表内格静默忽略
	_check(int(s40.point_used[1]) == 0, "支援点：非支援点格 commit 忽略")
	s40.commit_deploy_at(Vector2i(3, 8))
	_check(not s40.any_point_available(), "支援点：全部用完后 any_point_available=false")
	s40.on_turn_boundary()
	_check(int(s40.point_used[0]) == 0 and int(s40.point_used[1]) == 0
		and s40.can_deploy_at(Vector2i(2, 8)) and s40.can_deploy_at(Vector2i(3, 8)),
		"支援点：回合边界配额复位")
	var s41 := _mk_sys({"deploy_points": [[2, 8]], "point_per_turn": 0})
	_check(s41.point_per_turn == 0 and s41.can_deploy_at(Vector2i(2, 8)),
		"支援点：point_per_turn=0 不限（配置显式放开）")
	var s42 := _mk_sys({"deploy_points": [[2, 8]], "point_per_turn": 2})
	s42.commit_deploy_at(Vector2i(2, 8))
	_check(s42.can_deploy_at(Vector2i(2, 8)), "支援点：point_per_turn=2 同点同回合可部署第 2 位")
	s42.commit_deploy_at(Vector2i(2, 8))
	_check(not s42.can_deploy_at(Vector2i(2, 8)), "支援点：用满 2 位后该点才不可用")
	var s43 := _mk_sys({"point_per_turn": -3})
	_check(s43.point_per_turn == 0, "支援点：负数 point_per_turn 钳 0（不限）")

	# ---------------- 汇总 ----------------
	if failures == 0:
		print("辎重系统测试：全绿，%d 项通过" % checks)
	else:
		print("辎重系统测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
