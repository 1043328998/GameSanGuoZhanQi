extends SceneTree
## GM 默认启动关卡设置读写冒烟测试（无头运行，非游戏本体）：
##   godot --headless --path . --script res://tools/smoke_gm_default.gd
## 写 → 读 回环 + 清除回环，直接调 SaveSystem 的文件 I/O（不经游戏场景）。
## 开始前备份原设置文件，结束后原样还原（不污染开发者本机调试设置）

var _failures := 0
var _backup := ""       # 原 gm_debug.json 文本（空串 = 原本无文件）
var _had_file := false


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  ✓ " + label)
	else:
		_failures += 1
		printerr("  ✗ " + label)


func _initialize() -> void:
	var path := ProjectSettings.globalize_path(SaveSystem.GM_SETTINGS_PATH)
	_had_file = FileAccess.file_exists(SaveSystem.GM_SETTINGS_PATH)
	if _had_file:
		_backup = FileAccess.open(SaveSystem.GM_SETTINGS_PATH, FileAccess.READ).get_as_text()

	var saver := SaveSystem.new()
	saver.write_gm_default_level("res://data/levels/Battle0001.json")
	_check(saver.read_gm_default_level() == "res://data/levels/Battle0001.json", "写入后读回一致")
	# 新实例再读（验证真正落盘，非内存缓存）
	var saver2 := SaveSystem.new()
	_check(saver2.read_gm_default_level() == "res://data/levels/Battle0001.json", "新实例从磁盘读回一致")
	# 清除回环
	saver.write_gm_default_level("")
	_check(saver2.read_gm_default_level() == "", "清除后为空")

	# 还原原设置
	if _had_file:
		var f := FileAccess.open(SaveSystem.GM_SETTINGS_PATH, FileAccess.WRITE)
		f.store_string(_backup)
		f.close()
	else:
		DirAccess.remove_absolute(path)
	_check(FileAccess.file_exists(SaveSystem.GM_SETTINGS_PATH) == _had_file, "测试后原设置已还原")

	print("结果: ", "全部通过" if _failures == 0 else "%d 项失败" % _failures)
	quit(1 if _failures > 0 else 0)
