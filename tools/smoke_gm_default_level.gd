extends SceneTree
## GM 默认启动关卡端到端冒烟测试（无头运行，非游戏本体）：
##   godot --headless --path . --script res://tools/smoke_gm_default_level.gd
## 预写 gm_debug.json → 实例化主场景 → 校验开局 level_path = 默认关卡 → 清理设置文件

var _failures := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  ✓ " + label)
	else:
		_failures += 1
		printerr("  ✗ " + label)


func _initialize() -> void:
	# 备份开发者本机已有的 GM 设置（存在则测后还原）
	var had := FileAccess.file_exists(SaveSystem.GM_SETTINGS_PATH)
	var backup := ""
	if had:
		backup = FileAccess.open(SaveSystem.GM_SETTINGS_PATH, FileAccess.READ).get_as_text()
	var f := FileAccess.open(SaveSystem.GM_SETTINGS_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"default_level": "res://data/levels/Battle0001.json"}))
	f.close()

	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	await create_timer(2.0).timeout
	_check(scene.level_path == "res://data/levels/Battle0001.json",
		"开局 level_path = %s（期望 Battle0001）" % scene.level_path)
	_check(scene._hint_extra.contains("gm_default") or scene._hint_extra.contains("GM默认"),
		"顶部提示含默认关卡标记: %s" % scene._hint_extra)

	# 还原/清理设置文件
	if had:
		var f2 := FileAccess.open(SaveSystem.GM_SETTINGS_PATH, FileAccess.WRITE)
		f2.store_string(backup)
		f2.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.GM_SETTINGS_PATH))
	print("结果: ", "全部通过" if _failures == 0 else "%d 项失败" % _failures)
	quit(1 if _failures > 0 else 0)
