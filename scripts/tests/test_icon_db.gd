extends SceneTree
## 图标解析服务测试（底部抽屉图标接口）：
## 覆盖：路径映射、真实文件解析、缺失回退 null、缓存同一对象、占位色稳定且区分、首字安全。
## 图标目录可能尚无任何正式图——测试用已存在的 assets/tiles 与 assets/characters 文件验证解析链，
## 不依赖 icons/ 目录内容（生成占位图由 make_placeholder_art.py --icons 产出，属美术管线另验）。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_icon_db.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var db := IconDB.new()
	_test_path_mapping(db)
	_test_resolution(db)
	_test_cache(db)
	_test_placeholder_color(db)
	_test_first_char(db)
	print("")
	if failures == 0:
		print("图标解析测试：全绿，%d 项通过" % checks)
	else:
		print("图标解析测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


# ---------------------------------------------------------------- 路径映射

func _test_path_mapping(db: IconDB) -> void:
	_check(db.icon_path("skills", "fireball") == "res://assets/icons/skills/fireball.png",
		"路径映射：技能图标路径")
	_check(db.icon_path("buffs", "rage") == "res://assets/icons/buffs/rage.png",
		"路径映射：buff 图标路径")
	_check(db.icon_path("stats", "atk") == "res://assets/icons/stats/atk.png",
		"路径映射：属性图标路径")
	_check(db.icon_path("any", "") == "res://assets/icons/any/.png",
		"路径映射：空 id 仍产出合法映射（调用方负责不传空）")


# ---------------------------------------------------------------- 解析与回退

func _test_resolution(db: IconDB) -> void:
	# 已存在文件：直验核心出口 resolve()（icons/ 目录尚未建，不依赖其内容）
	var tex: Texture2D = db.resolve("res://assets/tiles/plain.png")
	_check(tex != null, "解析：已存在的 PNG 返回 Texture2D")
	# get_icon 走同一解析链（icons/skills 目录不存在 → 自然落 null，验证映射+回退一体）
	var missing: Texture2D = db.get_icon("skills", "no_such_skill_xyz")
	_check(missing == null, "回退：缺失图标返回 null（走程序色块兜底）")
	# 空 id 防御
	_check(db.get_icon("skills", "") == null, "防御：空 id 返回 null 不崩溃")


# ---------------------------------------------------------------- 缓存

func _test_cache(db: IconDB) -> void:
	var a: Texture2D = db.resolve("res://assets/tiles/forest.png")
	var b: Texture2D = db.resolve("res://assets/tiles/forest.png")
	_check(a != null and a == b, "缓存：同路径二次请求返回同一对象（不重复加载）")
	var c: Texture2D = db.resolve("res://assets/icons/buffs/no_such_buff_xyz.png")
	var d: Texture2D = db.resolve("res://assets/icons/buffs/no_such_buff_xyz.png")
	_check(c == null and d == null, "缓存：缺失结论同样缓存（null 不重复探盘）")


# ---------------------------------------------------------------- 占位色与首字

func _test_placeholder_color(db: IconDB) -> void:
	var c1: Color = db.placeholder_color("buffs", "rage")
	var c2: Color = db.placeholder_color("buffs", "rage")
	_check(c1 == c2, "占位色：同 id 多次取色稳定")
	var c3: Color = db.placeholder_color("buffs", "focus")
	_check(c1 != c3, "占位色：不同 id 颜色不同（图标辨识锚点）")
	var s1: Color = db.placeholder_color("skills", "rage")
	_check(s1 != c1, "占位色：不同类别明度有区分")
	var c4: Color = db.placeholder_color("buffs", "weaken")
	_check(c4 != c1 and c4 != c3, "占位色：weaken 与 rage/focus 均不同")


func _test_first_char(db: IconDB) -> void:
	_check(db.first_char("狂暴") == "狂", "首字：CJK 取首字")
	_check(db.first_char("fireball") == "f", "首字：ASCII 取首字")
	_check(db.first_char("") == "?", "首字：空串兜底 ?")
