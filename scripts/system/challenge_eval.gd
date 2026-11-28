class_name ChallengeEval
extends RefCounted
## 星级挑战评估器（2026-11-27 星级系统批次）：关卡 JSON challenges 段 → 归一 → 终局评估。
## 纯静态函数集（无状态、无 I/O），配 catalog_db/objectives 同款归一风格：
## 配置脏/未知类型告警回退，评估上下文由 main 在终局时注入。
##
## 挑战类型（一期）：
## - turn_limit {turns}：终局回合计数 ≤ turns（拍板口径：玩家第 N 回合内清场时 turn_no == N，判定成立）；
## - no_death：终局时我方无"阵亡且未复活"单位——拍板口径"以终局最终存活为主"：复阵重生不算阵亡，
##   因此不数死亡事件，改数 player_fallen（character_id -> 未复活阵亡计数，复活时递减）终局是否为空。
##
## 展示文案走 TextDB challenge.* 键（批次⓪ 分层纪律：挑战文案属界面框架层）。

const TYPE_TURN_LIMIT := "turn_limit"
const TYPE_NO_DEATH := "no_death"


## 归一关卡 challenges 段：非数组/空 = []；逐项清洗——非字典跳过、缺 id 跳过（告警）、
## 未知 type 跳过（告警）、参数钳制安全值。返回 [{id, type, turns?}]，保序去重（同 id 后者跳过）。
static func norm_challenges(defs: Variant) -> Array:
	var out: Array = []
	if typeof(defs) != TYPE_ARRAY:
		return out
	for e: Variant in defs:
		if typeof(e) != TYPE_DICTIONARY:
			push_warning("challenges 含非字典条目，已跳过: " + str(e))
			continue
		var d: Dictionary = e
		var id := str(d.get("id", ""))
		if id == "":
			push_warning("challenges 条目缺少 id，已跳过: " + str(d))
			continue
		var t := str(d.get("type", ""))
		var ch: Dictionary = {}
		match t:
			TYPE_TURN_LIMIT:
				ch = {"id": id, "type": t, "turns": maxi(1, int(d.get("turns", 0)))}
			TYPE_NO_DEATH:
				ch = {"id": id, "type": t}
			_:
				push_warning("challenges 未知类型 '%s'（%s），已跳过" % [t, id])
				continue
		var dup := false
		for o: Dictionary in out:
			if str(o.get("id", "")) == id:
				dup = true
				break
		if not dup:
			out.append(ch)
	return out


## 挑战展示文案：turn_limit → "在 N 回合内通关"；no_death → "无人阵亡"。
## tr 缺省空 = 返回结构化占位（测试/无文本环境用），正常路径一律传 text_db。
static func describe(ch: Dictionary, tr: TextDB = null) -> String:
	match str(ch.get("type", "")):
		TYPE_TURN_LIMIT:
			if tr != null:
				return tr.plain("challenge.turn_limit", {"turns": int(ch.get("turns", 0))})
			return "turn_limit:%d" % int(ch.get("turns", 0))
		TYPE_NO_DEATH:
			if tr != null:
				return tr.plain("challenge.no_death")
			return "no_death"
	return str(ch.get("id", ""))


## 终局评估：challenges = norm_challenges 产物；ctx = {"turn_no": int, "player_fallen": Dictionary}。
## 返回 {challenge_id: bool}，仅评传入挑战，缺字段按最安全口径（turn_no 大数 / fallen 空）评估。
static func evaluate(challenges: Array, ctx: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var turn_no := int(ctx.get("turn_no", 999999))
	var fallen: Variant = ctx.get("player_fallen", {})
	if typeof(fallen) != TYPE_DICTIONARY:
		fallen = {}
	for ch: Dictionary in challenges:
		var id := str(ch.get("id", ""))
		if id == "":
			continue
		match str(ch.get("type", "")):
			TYPE_TURN_LIMIT:
				out[id] = turn_no <= int(ch.get("turns", 0))
			TYPE_NO_DEATH:
				out[id] = _fallen_empty(fallen)
	return out


## 我方"阵亡且未复活"是否为空：player_fallen 全部计数 ≤ 0 视为无人阵亡（复活拍板口径）。
static func _fallen_empty(fallen: Dictionary) -> bool:
	for k: Variant in fallen:
		if int(fallen[k]) > 0:
			return false
	return true
