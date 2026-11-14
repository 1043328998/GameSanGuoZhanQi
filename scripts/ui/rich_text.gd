class_name RichText
extends RefCounted
## 富文本工具：skill / buff 描述文案 → BBCode，供 TitledTip / TipLayer 的富文本行渲染。
## - 默认把数字标红（含正负号、小数、×、%：如 +7 / -2 / ×1.2 / 30% / 2）——COLOR_NUMBER；
## - 描述中可直接写 BBCode 标签（[b] [i] [color=gold] 等），标签原样透传，
##   作者可用自己的 [color] 覆盖数字的默认红色；
## - 游离的 "["（不构成标签）转义为 [lb]，不会打断排版。

const COLOR_NUMBER := Color(1.0, 0.45, 0.38)   # 数字默认红（近减益红框色系，暗底可读）


## 纯文本/富文本混合文案 → BBCode：标签透传，标签外文本转义后数字标红。
## 作者用 [color=...]...[/color] 包裹的区间内数字不强制标红（作者颜色优先）。
static func to_bbcode(text: String) -> String:
	var num_re := RegEx.new()
	num_re.compile("([+\\-×]?\\d+(?:\\.\\d+)?%?)")
	var tag_re := RegEx.new()
	tag_re.compile("\\[(/)?[a-zA-Z][^\\]]*\\]")
	var out := ""
	var pos := 0
	var custom_color := false   # 作者 [color] 区间：数字不再套默认红
	for m: RegExMatch in tag_re.search_all(text):
		var seg := _escape(text.substr(pos, m.get_start() - pos))
		if not custom_color:
			seg = _paint_numbers(seg, num_re)
		out += seg
		var tag := m.get_string()
		out += tag   # 富文本标签原样透传
		if tag.begins_with("[/color"):
			custom_color = false
		elif tag.begins_with("[color"):
			custom_color = true
		pos = m.get_end()
	var tail := _escape(text.substr(pos))
	if not custom_color:
		tail = _paint_numbers(tail, num_re)
	out += tail
	return out


# 游离 [ 转义（不构成标签的方括号不打断排版）
static func _escape(seg: String) -> String:
	return seg.replace("[", "[lb]")


# 数字标红（RegEx.sub 的 $1 为数字原文）
static func _paint_numbers(seg: String, num_re: RegEx) -> String:
	return num_re.sub(seg, "[color=#%s]$1[/color]" % RichText.COLOR_NUMBER.to_html(false), true)
