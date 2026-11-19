class_name TextDB
extends RefCounted
## 系统层文本统一出口（关卡表现层批次⓪，2026-11-01）：
## data/texts.json 为唯一真相源，本类提供查询/模板/富文本剥离/缺失回退。
## 分层纪律（用户定调）：**只收系统层文本**——界面框架文案、属性/地形显示名、胜负条件、tooltip 模板；
## 技能/buff/天赋的 name/desc 属内容层，永久留在 skills.json/buffs.json/abilities.json 由策划单点维护，不经本类。
## 回退哲学同 icon_db：key 缺失 → 返回 key 本体 + push_warning（每 key 一次）+ 记入缺失清单；
## 文件整体缺失 → 全部查询原样返回 key，游戏不因文本问题崩。
## 富文本：值内可直接写 BBCode；plain() 剥离后用于 Label，rich() 原样返回用于 tooltip/RichTextLabel。
## 模板：{name} 占位按 args 字典替换；{delta:+d} 冒号后接 GDScript % 格式说明符。

const TEXTS_PATH := "res://data/texts.json"

var _table: Dictionary = {}    # "scope.key" -> 原文（加载时拍平）
var _missing: Dictionary = {}  # key -> true（开发期缺失清单，调试面板可 dump）

var _re_template: RegEx = null
var _re_bbcode: RegEx = null


## 加载 texts.json（返回条目数；文件缺失/解析失败 → 空表 + 告警，查询走 key 回退）
func load_texts() -> int:
	_table = {}
	var f := FileAccess.open(TEXTS_PATH, FileAccess.READ)
	if f == null:
		push_warning("TextDB: %s 打不开，全部文本查询将返回 key 本体" % TEXTS_PATH)
		return 0
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("TextDB: %s 解析失败，全部文本查询将返回 key 本体" % TEXTS_PATH)
		return 0
	# 拍平：顶层作用域（meta 除外）字典并入 "scope.key"；非字典值忽略
	for scope: String in parsed:
		if scope == "meta":
			continue
		var body: Variant = parsed[scope]
		if typeof(body) != TYPE_DICTIONARY:
			continue
		for k: String in body:
			_table["%s.%s" % [scope, k]] = str(body[k])
	return _table.size()


## key 是否已定义（sync 校验与防御性判断用）
func has(key: String) -> bool:
	return _table.has(key)


## 缺失 key 清单（调试/GM 用：返回缺失 key 数组）
func missing_keys() -> Array:
	return _missing.keys()


## 原文查询（模板替换后）：缺失 → key 本体 + 告警一次 + 记清单
func raw(key: String, args := {}) -> String:
	if not _table.has(key):
		if not _missing.has(key):
			_missing[key] = true
			push_warning("TextDB: 缺失文本 key → %s" % key)
		return key
	return _render(str(_table[key]), args)


## 纯文本查询：剥 BBCode，用于 Label
func plain(key: String, args := {}) -> String:
	return strip_bbcode(raw(key, args))


## 富文本查询：BBCode 原样保留，用于 tooltip / RichTextLabel
func rich(key: String, args := {}) -> String:
	return raw(key, args)


## BBCode 剥离：凡 [..] 段一律删除（系统文案不出现字面方括号）。
## 循环替换：实测 Godot 4.7 RegEx.sub 的 count=0 只替换首处，传 -1/正数直接运行时报错
func strip_bbcode(text: String) -> String:
	var out := text
	while _bbcode_re().search(out) != null:
		out = _bbcode_re().sub(out, "")
	return out


# ---------------- 内部 ----------------

## 模板渲染：{name} / {name:spec} → args 值；未知占位原样保留并跳过（不跳过会原地死循环）
func _render(tpl: String, args: Dictionary) -> String:
	if args.is_empty() or not tpl.contains("{"):
		return tpl
	var re := _template_re()
	var out := tpl
	var from := 0
	var m := re.search(out, from)
	while m != null:
		var name := m.get_string(1)
		var spec := m.get_string(2)
		if args.has(name):
			var v: Variant = args[name]
			var repl := (("%" + spec) % v) if spec != "" else str(v)
			out = out.substr(0, m.get_start()) + repl + out.substr(m.get_end())
			from = m.get_start()   # 替换后从原位重扫（值内占位也按同表替换）
		else:
			from = m.get_end()   # 未知占位：原样保留，跳过本处继续
		m = re.search(out, from)
	return out


func _template_re() -> RegEx:
	if _re_template == null:
		_re_template = RegEx.new()
		_re_template.compile("\\{(\\w+)(?::([^{}]+))?\\}")
	return _re_template


func _bbcode_re() -> RegEx:
	if _re_bbcode == null:
		_re_bbcode = RegEx.new()
		_re_bbcode.compile("\\[[^\\]]*\\]")
	return _re_bbcode
