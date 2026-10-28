extends SceneTree
## 关卡数据模型测试（关卡配置工具 3A-1，方案 §3A-3 测试闭环提前到 3A-1 落基线）：
## JSON roundtrip（语义相等）、地形格式口径、未识别字段保留、界外/无变化防御。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_level_data.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const TMP := "res://levels/_tmp_level_data_test.json"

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


func _run() -> void:
	_test_format_parse()
	_test_create_roundtrip()
	_test_level01_roundtrip()
	_test_unknown_field_preserved()
	_test_bounds_and_noop()
	_test_placement_valid()
	_test_unit_commands()
	_test_resize()
	# 清理临时文件
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	print("关卡数据测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)


## 地形值格式/解析口径（与手册 §5.3 一致）
func _test_format_parse() -> void:
	_check(LevelData.format_terrain("plain", 1) == "", "plain#1 = 空地不存（擦除语义）")
	_check(LevelData.format_terrain("obstacle", 1) == "obstacle", "obstacle Ⅰ级只写类型名")
	_check(LevelData.format_terrain("forest", 3) == "forest#3", "forest Ⅲ级写 #高度")
	var info: Dictionary = LevelData.parse_terrain_value("forest#2")
	_check(str(info["type"]) == "forest" and int(info["h"]) == 2, "解析 forest#2")
	info = LevelData.parse_terrain_value("obstacle")
	_check(str(info["type"]) == "obstacle" and int(info["h"]) == 1, "解析无后缀 = Ⅰ级")
	info = LevelData.parse_terrain_value("plain#9")
	_check(int(info["h"]) == 4, "越界高度钳到 4")


## 新建 + 地形操作 + 保存 + 读回，doc 语义相等
func _test_create_roundtrip() -> void:
	var d: RefCounted = LevelData.create("测试关", 12, 10)
	_check(d.get_grid_width() == 12 and d.get_grid_height() == 10, "create 尺寸")
	_check(d.set_terrain(3, 2, "obstacle", 1), "画障碍成功")
	_check(d.set_terrain(4, 4, "forest", 2), "画森林#2成功")
	_check(d.set_terrain(10, 9, "plain", 3), "画plain#3成功")
	_check(not d.set_terrain(3, 2, "obstacle", 1), "重复画同值 = 无变化")
	_check(d.erase_terrain(4, 4), "擦除成功")
	_check(not d.set_terrain(-1, 0, "forest", 1), "界外拒绝")
	_check(not d.set_terrain(12, 0, "forest", 1), "界外拒绝（等于宽度）")
	_check(bool(d.save_to_file(TMP)), "保存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null, "读回成功")
	if r != null:
		_check(r.doc == d.doc, "roundtrip doc 语义相等")
		_check(r.get_terrain(10, 9) == {"type": "plain", "h": 3}, "读回 plain#3")
		_check(str(r.get_terrain(4, 4)["type"]) == "plain", "擦除后恢复平地")


## 现有 level_01 原样往返（与运行时读取口径一致）
func _test_level01_roundtrip() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	_check(d != null, "level_01 读入")
	if d == null:
		return
	_check(d.get_level_name() == "原型关卡 01", "关卡名")
	_check(d.get_grid_width() == 12 and d.get_grid_height() == 10, "棋盘尺寸")
	_check(d.doc["terrains"].size() == 8, "terrains 8 项（只记非平地）")
	_check(d.doc["units"].size() == 11, "units 11 个")
	_check(d.save_to_file(TMP), "level_01 另存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.doc == d.doc, "level_01 roundtrip 语义相等")


## 未识别的顶层字段原样保留（战役字段、未来扩展字段不丢）
func _test_unknown_field_preserved() -> void:
	var d: RefCounted = LevelData.create("扩展", 8, 8)
	d.doc["ai_profile"] = "aggressive"
	d.doc["custom_note"] = {"a": 1, "b": [1, 2, 3]}
	d.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	# 注意：JSON.parse 数字一律 float，字典/数组 == 对类型敏感——期望写浮点（Godot 已知坑）
	_check(r != null and str(r.doc.get("ai_profile")) == "aggressive"
		and r.doc.get("custom_note") == {"a": 1.0, "b": [1.0, 2.0, 3.0]}, "扩展字段 roundtrip 保留")


## 缺省补齐：字段残缺的档也能读
func _test_bounds_and_noop() -> void:
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string('{"name": "残档", "grid_width": 6}')
	f.close()
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.get_grid_height() == LevelData.DEFAULT_HEIGHT
		and r.doc["terrains"] == {} and r.doc["units"] == [], "残档缺省补齐（高/terrains/units）")


## 出生校验（3A-2）：与运行时同源——level_01 全部单位反向验证 + 各类非法用例
func _test_placement_valid() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	_check(d != null, "校验：level_01 读入")
	if d == null:
		return
	var units: Array = d.get_units()
	for i: int in units.size():
		var u: Dictionary = units[i]
		var anchor := Vector2i(int(u["x"]), int(u["y"]))
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		_check(d.placement_valid(anchor, usz, i),
			"反向验证：level_01 单位 %d（%s %s）合法" % [i, u.get("team", "?"), u.get("name", "?")])
	# 非法用例：障碍格 / 高度>体型 / 重叠 / 越界（森林高度用例见下方合成关，level_01 的
	# forest#2 两格都在泰坦 footprint 内，无法作独立用例）
	_check(not d.placement_valid(Vector2i(3, 2), 1), "障碍格拒绝")
	_check(not d.placement_valid(Vector2i(8, 0), 3), "泰坦 footprint 与他单位重叠拒绝")
	_check(not d.placement_valid(Vector2i(11, 9), 2), "footprint 伸出右边界拒绝")
	_check(not d.placement_valid(Vector2i(-1, 0), 1), "负坐标拒绝")
	# footprint 任一格反查（与游戏点选口径一致）
	_check(d.unit_index_at(Vector2i(8, 0)) == 10 and d.unit_index_at(Vector2i(10, 2)) == 10
		and d.unit_index_at(Vector2i(9, 1)) == 10, "泰坦 footprint 任一格反查 = 下标 10")
	_check(d.unit_index_at(Vector2i(0, 0)) == -1, "空格反查 = -1")
	# 高度≤体型（合成关，隔离单位占用干扰）
	var s: RefCounted = LevelData.create("高度关", 12, 10)
	s.set_terrain(5, 5, "forest", 2)
	_check(not s.placement_valid(Vector2i(5, 5), 1), "forest#2 上 1×1 拒绝（高度>体型）")
	_check(s.placement_valid(Vector2i(5, 5), 2), "forest#2 上 2×2 通过（高度≤体型）")
	_check(s.placement_valid(Vector2i(5, 5), 3), "forest#2 上 3×3 通过（高度≤体型）")


## 单位 command（3A-2）：增改迁移删 + 缺省补齐 roundtrip
func _test_unit_commands() -> void:
	var d: RefCounted = LevelData.create("单位关", 12, 10)
	var idx: int = d.add_unit({"team": "player", "name": "法师", "class": "mage",
		"level": 3, "x": 3, "y": 6, "skills": ["fireball"]})
	_check(idx == 0, "add_unit 返回下标")
	_check(d.get_units()[0]["size"] == 1 and d.get_units()[0]["skills"] == ["fireball"],
		"size 缺省补 1 / skills 保留")
	var idx2: int = d.add_unit({"team": "enemy", "name": "泰坦", "class": "titan",
		"level": 1, "x": 8, "y": 0, "size": 3})
	_check(d.get_units()[1]["skills"] == [], "skills 缺省补 []")
	_check(d.update_unit(idx, {"level": 5, "name": "大法师"}), "update_unit 成功")
	_check(d.get_units()[0]["level"] == 5 and d.get_units()[0]["name"] == "大法师", "update_unit 生效")
	_check(d.move_unit(idx, Vector2i(4, 6)) and d.get_units()[0]["x"] == 4, "move_unit 生效")
	_check(not d.move_unit(99, Vector2i.ZERO), "非法下标拒绝")
	_check(d.remove_unit(idx2) and d.get_units().size() == 1, "remove_unit 生效")
	d.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	# int/float 坑（台账 #26）：JSON 往返数字变 float，字典 == 类型敏感——逐字段比（标量 == 数值等价）
	if r == null:
		_check(false, "单位 command roundtrip 语义相等")
	else:
		var ru: Dictionary = r.get_units()[0]
		_check(r.get_units().size() == 1 and str(ru["name"]) == "大法师"
			and str(ru["team"]) == "player" and str(ru["class"]) == "mage"
			and int(ru["level"]) == 5 and int(ru["x"]) == 4 and int(ru["y"]) == 6
			and ru["skills"] == ["fireball"], "单位 command roundtrip 语义相等")


## 尺寸调整（3A-2）：裁剪计数 + 越界清除 + 放大无裁剪
func _test_resize() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	var trim: Dictionary = d.resize(8, 8)
	_check(trim == {"terrains": 4, "units": 2},
		"缩到 8×8：裁 4 地形格（x≥8）、删 2 单位（泰坦/萨满）")
	_check(d.doc["terrains"].size() == 4 and d.get_units().size() == 9, "裁剪后数量正确")
	for key: String in d.doc["terrains"]:
		var parts := key.split(",")
		_check(int(parts[0]) < 8 and int(parts[1]) < 8, "残留地形全在界内: " + key)
	var trim2: Dictionary = d.resize(20, 20)
	_check(trim2 == {"terrains": 0, "units": 0}, "放大无裁剪")
	_check(d.get_grid_width() == 20 and d.get_grid_height() == 20, "尺寸生效")
