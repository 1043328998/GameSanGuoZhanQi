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
