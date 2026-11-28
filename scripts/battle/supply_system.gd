class_name SupplySystem
extends Node
## 战场辎重系统（批次① 2026-11-26，方案 = docs/战场辎重系统方案.md）：
## 辎重值单一真相源。批次① = 数值核心（回合产出 / 击杀悬赏 / 复阵冷却队列记账）；
## 增援上阵 / 全局技能 / 占点产出挂接分别在批次②③④。
## 关卡 JSON "supply" 段存在才由 main 实例化，无该段 = 系统不存在、全场行为逐字不变
##（与 objectives v2 同一兼容哲学）。
##
## 设计约束：
##   · 本类不持有 board/units 引用——需要战场状态的结算（占点占据判定等）由 main 算好
##     以参数注入（on_turn_boundary(extra_income)），数据层保持可单测；
##   · 入账统一 add_supply()（cap 钳顶，≤0 忽略），出账统一 try_spend()（不足返回 false 不动账），
##     禁止旁路改 value；
##   · 回合边界 = 完整敌我轮次结束（main 在 game_manager.advance_turn 后调用）：
##     turn_income + extra_income 入账、respawn_queue 冷却 -1、used_* 每回合次数复位
##     （与 raid_cooldown 同哲学）；支援点配额 point_used 同边界复位（拍板③）；
##   · 支援点机关（2026-11-28 拍板③）：deploy_points = 增援/复阵唯一落脚点（棋盘常驻角标），
##     每点每回合限部署 point_per_turn 位（缺省 1，0 = 不限）；落点过滤 can_deploy_at(cell)、
##     成功记账 commit_deploy_at(cell)；
##   · 阵亡通报 on_unit_died(u) 由 main._remove_dead 在守卫通过后转发（该出口是全场死亡唯一
##     汇聚点，动画演出/延迟出列不影响此处时机）：敌方 u.drop_supply>0 → 悬赏入账；
##     我方且 respawn_enabled → 进复阵冷却队列（同角色重复阵亡覆盖冷却，不叠加）。

signal supply_changed(value: int)  # 入账/出账后广播（HUD 读数批次⑤接入）

# ---- 配置（setup 归一后的生效值；只读语义，运行时勿改） ----
var enabled := false
var start := 0                    # 初始辎重值
var cap := 0                      # 上限（0 = 不限）
var turn_income := 0              # 每完整轮次产出
var deploy_points: Array[Vector2i] = []   # 支援点机关格（增援/复阵唯一落脚点，批次②消费；2026-11-28 起带每点配额）
var point_per_turn := 1                   # 每个支援点每回合可部署次数（0 = 不限；拍板③ 缺省 1 = "部署点1回合只能部署1位"）
var reserve_roster: Array[String] = []    # 预备角色池；空 = 由 main 按 deploy.roster/全池推导
var deploy_cost := 0              # 增援基础价（character_cost 可覆盖）
var character_cost := {}          # character_id -> 价（批次②消费）
var respawn_enabled := false
var respawn_cooldown := 0         # 阵亡后冷却轮次数
var respawn_cost := 0             # 复阵价
var points: Array = []            # 占点产出表 [{cell,income,once_bonus}]（批次③消费）
var skills: Array = []            # 全局技能表（批次④消费）
var per_turn_reinforce := 0       # 每回合增援次数上限（0 = 不限）
var per_turn_skill := 0           # 每回合全局技能次数上限（0 = 不限）

# ---- 运行时状态 ----
var value := 0
var used_reinforce := 0           # 本回合已增援次数
var used_skill := 0               # 本回合已用全局技能次数
var occupied := {}                # point_index -> true（我方当前占据，批次③）
var captured_once := {}           # point_index -> true（一次性奖励已发，批次③）
var respawn_queue := {}           # character_id -> 剩余冷却轮次（0 = 可复阵）
var unit_levels := {}             # character_id -> 养成等级快照（拍板①：首阵登记、复阵按此重建）
var deployed_ids: Array[String] = []   # 已上阵角色（防重复上阵，批次②消费）
var point_used: Array[int] = []          # 与 deploy_points 平行：各支援点本回合已部署次数（回合边界复位）


## 配置归一（objectives.setup_objectives 同风格）：非字典/缺省回退安全值，非法值钳制并告警。
## 段存在即默认开启（"enabled" 缺省 true）；显式 "enabled": false 才关闭。
func setup(defs: Variant) -> void:
	if typeof(defs) != TYPE_DICTIONARY:
		enabled = false
		_reset_runtime()
		return
	var d: Dictionary = defs
	enabled = bool(d.get("enabled", true))
	start = maxi(0, int(d.get("start", 0)))
	cap = maxi(0, int(d.get("cap", 0)))
	turn_income = maxi(0, int(d.get("turn_income", 0)))
	deploy_points = _norm_cells(d.get("deploy_points", []))
	point_per_turn = maxi(0, int(d.get("point_per_turn", 1)))  # 拍板③：缺省 1（每点每回合 1 位），0 = 不限
	reserve_roster = _norm_str_array(d.get("reserve_roster", []))
	deploy_cost = maxi(0, int(d.get("deploy_cost", 0)))
	character_cost = {}
	var cc: Variant = d.get("character_cost", {})
	if typeof(cc) == TYPE_DICTIONARY:
		for cid: Variant in cc:
			var cst := int(cc[cid])
			if cst > 0:
				character_cost[str(cid)] = cst
	var rs: Variant = d.get("respawn", {})
	if typeof(rs) == TYPE_DICTIONARY:
		respawn_enabled = bool((rs as Dictionary).get("enabled", false))
		respawn_cooldown = maxi(0, int((rs as Dictionary).get("cooldown", 0)))
		respawn_cost = maxi(0, int((rs as Dictionary).get("cost", 0)))
	else:
		respawn_enabled = false
		respawn_cooldown = 0
		respawn_cost = 0
	points = _norm_points(d.get("points", []))
	skills = d.get("skills", []) if d.get("skills", []) is Array else []
	var pt: Variant = d.get("per_turn", {})
	if typeof(pt) == TYPE_DICTIONARY:
		per_turn_reinforce = maxi(0, int((pt as Dictionary).get("reinforce", 0)))
		per_turn_skill = maxi(0, int((pt as Dictionary).get("skill", 0)))
	else:
		per_turn_reinforce = 0
		per_turn_skill = 0
	_reset_runtime()


## 运行时状态复位（正常开局 / GM 强制开启用；读档还原走 restore 批次⑤）
func _reset_runtime() -> void:
	value = start
	used_reinforce = 0
	used_skill = 0
	occupied = {}
	captured_once = {}
	respawn_queue = {}
	unit_levels = {}
	deployed_ids = []
	reserve_ids = []
	respawn_blocked = {}
	point_used = []
	for i: int in deploy_points.size():
		point_used.append(0)


# ---------------- 数值口 ----------------

## 入账：cap 钳顶（cap=0 不限），n≤0 忽略；返回实际入账额
func add_supply(n: int) -> int:
	if n <= 0:
		return 0
	var before := value
	value += n
	if cap > 0:
		value = mini(value, cap)
	supply_changed.emit(value)
	return value - before


## 出账：不足返回 false 且不动账；成功扣减并广播
func try_spend(n: int) -> bool:
	if n <= 0:
		return true
	if value < n:
		return false
	value -= n
	supply_changed.emit(value)
	return true


# ---------------- 事件口 ----------------

## 回合边界（完整敌我轮次结束）：基础产出 + 占点额外产出（main 算好注入，批次③）入账、
## 复阵冷却 -1（钳 0）、每回合次数复位
func on_turn_boundary(extra_income := 0) -> void:
	add_supply(turn_income + maxi(0, extra_income))
	for cid: String in respawn_queue:
		respawn_queue[cid] = maxi(0, int(respawn_queue[cid]) - 1)
	used_reinforce = 0
	used_skill = 0
	for i: int in point_used.size():
		point_used[i] = 0  # 支援点配额随完整轮次边界复位（拍板③）


## 阵亡通报（main._remove_dead 守卫通过后转发，全场死亡唯一汇聚点）：
## 敌方带 drop_supply → 悬赏入账；我方且复阵开启 → 进冷却队列（重复阵亡覆盖）
func on_unit_died(u: Unit) -> void:
	if not is_instance_valid(u):
		return
	if u.team == "enemy":
		if u.drop_supply > 0:
			add_supply(u.drop_supply)
	elif u.team == "player" and respawn_enabled and u.character_id != "":
		respawn_queue[u.character_id] = respawn_cooldown


# ---------------- 查询口 ----------------

## 角色复阵剩余冷却（-1 = 不在队列 / 复阵未开启）
func respawn_remaining(character_id: String) -> int:
	if not respawn_enabled or not respawn_queue.has(character_id):
		return -1
	return int(respawn_queue[character_id])


# ---------------- 归一辅助 ----------------

func _norm_cells(v: Variant) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if v is Array:
		for c: Variant in v:
			if c is Array and (c as Array).size() >= 2:
				var cell := Vector2i(int(c[0]), int(c[1]))
				if not out.has(cell):
					out.append(cell)
	return out


func _norm_str_array(v: Variant) -> Array[String]:
	var out: Array[String] = []
	if v is Array:
		for s: Variant in v:
			var t := str(s)
			if t != "" and not out.has(t):
				out.append(t)
	return out


func _norm_points(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for p: Variant in v:
			if typeof(p) != TYPE_DICTIONARY:
				continue
			var d: Dictionary = p
			var cell := Vector2i(int(d.get("x", -1)), int(d.get("y", -1)))
			if cell.x < 0 or cell.y < 0:
				push_warning("supply.points 条目缺 x/y，已跳过: %s" % str(d))
				continue
			out.append({"cell": cell,
				"income": maxi(0, int(d.get("income", 0))),
				"once_bonus": maxi(0, int(d.get("once_bonus", 0)))})
	return out


# ==================== 批次②④：部署 / 技能执行记账（2026-11-26） ====================
## 口径：spawn 由 main 走 _spawn_unit 完成（出生校验失败不动账）；本类只管
## "能不能"（查询）与 "记上账"（commit）——先 can_deploy → main 生成 → commit_deploy。

var reserve_ids: Array[String] = []    # 预备角色池（main 派生：配置池 − 已上阵，布阵确认后注入）
var respawn_blocked := {}              # character_id -> true（must_survive 阵亡，不可复阵，main 登记）


## main 注入预备池（保留配置顺序去重）
func set_reserve(ids: Array) -> void:
	reserve_ids = _norm_str_array(ids)


## 部署价格：复阵走 respawn 价，均可被 character_cost 覆盖
func cost_of(character_id: String, is_respawn: bool) -> int:
	if character_cost.has(character_id):
		return int(character_cost[character_id])
	return respawn_cost if is_respawn else deploy_cost


## 能否部署（不含回合/忙碌门控——那是 main 交互层的）：
## 增援 = 预备池成员且未上阵；复阵 = 队列就绪（冷却 0）且未被封禁；金额与每回合配额两者共用
func can_deploy(character_id: String, is_respawn: bool) -> bool:
	if is_respawn:
		if not respawn_enabled or respawn_remaining(character_id) != 0:
			return false
		if respawn_blocked.get(character_id, false):
			return false
	else:
		if not reserve_ids.has(character_id) or deployed_ids.has(character_id):
			return false
	if value < cost_of(character_id, is_respawn):
		return false
	if per_turn_reinforce > 0 and used_reinforce >= per_turn_reinforce:
		return false
	return true


## 部署成功记账：扣费 + 每回合计数 + 已上阵登记 + 等级快照（拍板①）
func commit_deploy(character_id: String, level: int, is_respawn: bool) -> bool:
	if not try_spend(cost_of(character_id, is_respawn)):
		return false
	used_reinforce += 1
	if not deployed_ids.has(character_id):
		deployed_ids.append(character_id)
	unit_levels[character_id] = maxi(1, level)
	if is_respawn:
		respawn_queue.erase(character_id)
	return true


## 支援点下标（不在表中 = -1）
func point_index_at(cell: Vector2i) -> int:
	return deploy_points.find(cell)


## 该支援点本回合是否还可部署（拍板③：每点每回合限 point_per_turn 位；不含空格/忙碌门控——那是 main 交互层的）
func can_deploy_at(cell: Vector2i) -> bool:
	var idx := point_index_at(cell)
	if idx < 0:
		return false
	if point_per_turn > 0 and int(point_used[idx]) >= point_per_turn:
		return false
	return true


## 部署成功后记点配额（main 在 spawn + commit_deploy 成功后调用；格不在表中静默忽略）
func commit_deploy_at(cell: Vector2i) -> void:
	var idx := point_index_at(cell)
	if idx >= 0:
		point_used[idx] = int(point_used[idx]) + 1


## 是否还有本回合未用的支援点（main 空集提示区分"点全用掉"与"格被占/非法"）
func any_point_available() -> bool:
	for i: int in deploy_points.size():
		if can_deploy_at(deploy_points[i]):
			return true
	return false


## 复阵队列就绪名单（面板"复阵"栏数据源）
func respawn_ready() -> Array[String]:
	var out: Array[String] = []
	for cid: String in respawn_queue:
		if int(respawn_queue[cid]) == 0 and not respawn_blocked.get(cid, false):
			out.append(cid)
	return out


## 初始上阵登记（不扣费不计配额）：初始布阵/强制上阵的等级快照与已上阵标记（main 开局/读档时遍历我方单位调用）
func register_deployed(character_id: String, level: int) -> void:
	if character_id == "":
		return
	if not deployed_ids.has(character_id):
		deployed_ids.append(character_id)
	unit_levels[character_id] = maxi(1, level)


## 全局技能：能否施放（金额 + 每回合技能配额）
func can_cast(skill_idx: int) -> bool:
	if skill_idx < 0 or skill_idx >= skills.size():
		return false
	if value < int((skills[skill_idx] as Dictionary).get("cost", 0)):
		return false
	if per_turn_skill > 0 and used_skill >= per_turn_skill:
		return false
	return true


## 全局技能施放成功记账（效果结算由 main 先完成）
func commit_cast(skill_idx: int) -> bool:
	if skill_idx < 0 or skill_idx >= skills.size():
		return false
	if not try_spend(int((skills[skill_idx] as Dictionary).get("cost", 0))):
		return false
	used_skill += 1
	return true
