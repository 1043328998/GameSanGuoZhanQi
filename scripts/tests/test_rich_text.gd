extends SceneTree
## 富文本（RichText.to_bbcode）测试：skill/buff 描述 → BBCode。
## 覆盖：数字默认标红（含 +/-/×/%/小数）、BBCode 标签透传、游离 "[" 转义、无数字原文。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_rich_text.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var red := "[color=#%s]" % RichText.COLOR_NUMBER.to_html(false)

	# 整数标红（含上下文混排）
	_check(RichText.to_bbcode("3 回合内攻击 +3") ==
		"%s3[/color] 回合内攻击 %s+3[/color]" % [red, red], "整数与 +N 标红")
	# 负号数字
	_check(RichText.to_bbcode("防御 -2") == "防御 %s-2[/color]" % red, "-N 标红")
	# 小数与 ×
	_check(RichText.to_bbcode("攻×1.2") == "攻%s×1.2[/color]" % red, "×小数 标红")
	# 百分号（[/color] 含 % 格式占位冲突，期望串改拼接）
	_check(RichText.to_bbcode("暴击 +30%") == "暴击 " + red + "+30%" + "[/color]", "+% 标红")
	# 符号后无数字不染色（"atk+7-防御" 中的 "-防御"）
	var s := RichText.to_bbcode("造成 atk+7-防御 的伤害")
	_check(s == "造成 atk%s+7[/color]-防御 的伤害" % red, "符号后无数字不标红")
	# BBCode 标签原样透传，标签外数字仍标红
	_check(RichText.to_bbcode("[b]持续 2 回合[/b]") ==
		"[b]持续 %s2[/color] 回合[/b]" % red, "标签透传 + 外部数字标红")
	# 作者自定义颜色覆盖默认红
	_check(RichText.to_bbcode("[color=gold]+5[/color]") == "[color=gold]+5[/color]", "作者 color 覆盖默认红")
	# 游离 "[" 转义
	_check(RichText.to_bbcode("HP[测试]") == "HP[lb]测试]", "游离 [ 转义为 [lb]")
	# 无数字：仅透传（转义后相等）
	_check(RichText.to_bbcode("不触发反击") == "不触发反击", "无数字原文不变")
	# 空串
	_check(RichText.to_bbcode("") == "", "空串")

	print("")
	if failures == 0:
		print("富文本测试：全绿，%d 项通过" % checks)
	else:
		print("富文本测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  ok  " + label)
	else:
		failures += 1
		print("  FAIL " + label)
