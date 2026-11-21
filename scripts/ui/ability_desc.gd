class_name AbilityDesc
extends RefCounted
## 技能/buff/天赋描述动态数值格式化（2026-11-08）：
## 数据侧只写语义记号【/表达式/】，展示时按上下文换算成具体整数，与 combat_resolver 同公式同舍入。
##   【/攻击N%/】  = 攻击 × N%（round，同 damage 公式的 round(攻击 × atk_scale)）
##   【/攻击±N/】  = 攻击 ± N
##   【/攻击/】    = 攻击
##   【/防御/】    = 防御
##   【/防御±N/】  = 防御 ± N（先登"防御+2"定点伤害，2026-11-21 设计表富文本标注落地）
## 上下文（调用方决定，见各展示点）：
## - 技能/天赋：查看角色 unit 的 eff_atk / eff_def；
## - DoT buff（火炎等"施加者攻击×N%"）：取 buff 实例施加瞬间的快照值 buff_inst.power
##   （= 施加者攻击 × dot.scale，存读档均已有，不受双方后续属性变化影响）；
## - 都拿不到：保留【/表达式/】原文，不出现空值。
## 替换结果保留【】高亮壳（RichText 会把数字自动标红）。

const TOKEN_RE := "【/([^/【】]+)/】"
const EXPR_ATK_PCT := "^攻击(\\d+(?:\\.\\d+)?)%$"
const EXPR_ATK_ADD := "^攻击([+-]\\d+)$"
const EXPR_DEF_ADD := "^防御([+-]\\d+)$"

static var _token_re: RegEx = null
static var _pct_re: RegEx = null
static var _add_re: RegEx = null
static var _def_add_re: RegEx = null


static func _ensure_regex() -> void:
	if _token_re == null:
		_token_re = RegEx.new()
		_token_re.compile(TOKEN_RE)
		_pct_re = RegEx.new()
		_pct_re.compile(EXPR_ATK_PCT)
		_add_re = RegEx.new()
		_add_re.compile(EXPR_ATK_ADD)
		_def_add_re = RegEx.new()
		_def_add_re.compile(EXPR_DEF_ADD)


## 描述 → 数字实化文本；unit = 查看角色（可空），buff_inst = DoT buff 实例（可空，取快照）
static func format(desc: String, unit: Unit = null, buff_inst: BattleBuff = null) -> String:
	if not desc.contains("【/"):
		return desc
	_ensure_regex()
	var out := ""
	var pos := 0
	for m: RegExMatch in _token_re.search_all(desc):
		out += desc.substr(pos, m.get_start() - pos)
		out += _resolve(m, unit, buff_inst)
		pos = m.get_end()
	out += desc.substr(pos)
	return out


# 单个【/表达式/】→【数字】；解析失败/缺上下文 → 原文保留
static func _resolve(m: RegExMatch, unit: Unit, buff_inst: BattleBuff) -> String:
	var expr := m.get_string(1)
	var v: Variant = _eval(expr, unit, buff_inst)
	if v == null:
		return "【/%s/】" % expr
	return "【%d】" % int(v)


# 表达式求值：返回 null 表示无法解析或缺上下文
static func _eval(expr: String, unit: Unit, buff_inst: BattleBuff) -> Variant:
	# DoT buff：【/攻击N%/】语义 = 施加者攻击×N%，直接取施加瞬间快照（power）
	if buff_inst != null and not buff_inst.def.get("gameplay", {}).get("dot", {}).is_empty():
		if _pct_re.search(expr) != null:
			return buff_inst.power
	if unit == null or not is_instance_valid(unit):
		return null
	var atk := unit.eff_atk()
	var m_pct: RegExMatch = _pct_re.search(expr)
	if m_pct != null:
		return int(round(atk * float(m_pct.get_string(1)) / 100.0))
	var m_add: RegExMatch = _add_re.search(expr)
	if m_add != null:
		return atk + int(m_add.get_string(1))
	var m_def_add: RegExMatch = _def_add_re.search(expr)
	if m_def_add != null:
		return unit.eff_def() + int(m_def_add.get_string(1))
	match expr:
		"攻击":
			return atk
		"防御":
			return unit.eff_def()
	return null
