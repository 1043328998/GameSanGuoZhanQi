extends SceneTree
## 系统层文本服务测试（批次⓪，2026-11-01）：
## 覆盖：加载拍平、纯文本查询、富文本查询（BBCode 保留）、模板替换（含 +d 格式说明符）、
## 缺失回退（key 本体 + 记清单不重复告警）、BBCode 剥离、文件缺失兜底。
## 断言即规格：铁律 #5——测试输入钉死在本测试内部（注入私有表，不依赖外部队列顺序）。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_text_db.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_load_real_file()
	_test_plain_and_rich()
	_test_template()
	_test_missing_fallback()
	_test_strip_bbcode()
	_test_empty_file_fallback()
	print("")
	if failures == 0:
		print("系统层文本测试：全绿，%d 项通过" % checks)
	else:
		print("系统层文本测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


# ---------------------------------------------------------------- 真实文件加载

func _test_load_real_file() -> void:
	var db := TextDB.new()
	var n := db.load_texts()
	_check(n > 40, "加载：texts.json 拍平 %d 条（>40）" % n)
	_check(db.has("drawer.stat.atk.name"), "加载：drawer.stat.atk.name 存在")
	_check(db.has("objective.eliminate_all"), "加载：objective.eliminate_all 存在")
	_check(not db.has("meta.locale"), "加载：meta 段不进查询表")
	_check(not db.has("objective.nope"), "加载：未定义 key 判定缺失")


# ---------------------------------------------------------------- 查询与富文本

func _test_plain_and_rich() -> void:
	var db := TextDB.new()
	db.load_texts()
	_check(db.plain("drawer.stat.atk.name") == "攻击", "纯文本：属性名查询")
	# rich 保留 BBCode（现库内无带 BBCode 的 key——注入私有表直验剥离/保留两条路径）
	db._table["test.bb"] = "[color=red]攻[/color]+3"
	_check(db.rich("test.bb") == "[color=red]攻[/color]+3", "富文本：BBCode 原样保留")
	_check(db.plain("test.bb") == "攻+3", "纯文本：BBCode 剥离")


# ---------------------------------------------------------------- 模板替换

func _test_template() -> void:
	var db := TextDB.new()
	db.load_texts()
	db._table["test.tpl"] = "{name}：基础 {base} → {eff}（修正 {delta:+d}）"
	var out := db.plain("test.tpl", {"name": "攻击", "base": 10, "eff": 13, "delta": 3})
	_check(out == "攻击：基础 10 → 13（修正 +3）", "模板：多参数 + 格式说明符 %+d")
	db._table["test.tpl2"] = "弓骑兵可继续移动 {n} 格"
	_check(db.plain("test.tpl2", {"n": 5}) == "弓骑兵可继续移动 5 格", "模板：单参数")
	db._table["test.tpl3"] = "未知 {what} 保留"
	_check(db.plain("test.tpl3", {}) == "未知 {what} 保留", "模板：未知占位原样保留")
	_check(db.plain("test.tpl") == "{name}：基础 {base} → {eff}（修正 {delta:+d}）",
		"模板：无 args 不调换（原样返回）")


# ---------------------------------------------------------------- 缺失回退

func _test_missing_fallback() -> void:
	var db := TextDB.new()
	db.load_texts()
	_check(db.plain("objective.does_not_exist") == "objective.does_not_exist",
		"回退：缺失 key 返回 key 本体")
	_check(db.missing_keys().has("objective.does_not_exist"), "回退：缺失 key 记入清单")
	db.plain("objective.does_not_exist")  # 二次查询
	_check(db.missing_keys().size() == 1, "回退：同 key 不重复记清单")


# ---------------------------------------------------------------- BBCode 剥离

func _test_strip_bbcode() -> void:
	var db := TextDB.new()
	_check(db.strip_bbcode("[b]击杀！[/b]") == "击杀！", "剥离：成对标签")
	_check(db.strip_bbcode("[color=#ff0000]攻[/color]×1.2") == "攻×1.2", "剥离：带参标签")
	_check(db.strip_bbcode("无标签文本") == "无标签文本", "剥离：无标签原样")


# ---------------------------------------------------------------- 文件缺失兜底

func _test_empty_file_fallback() -> void:
	var db := TextDB.new()
	# 不 load_texts（空表）——查询必须原样返回 key 而不崩
	_check(db.plain("ui.top_bar.hint.idle") == "ui.top_bar.hint.idle", "兜底：空表查询返回 key 本体")
	_check(db.missing_keys().has("ui.top_bar.hint.idle"), "兜底：空表缺失记清单")
