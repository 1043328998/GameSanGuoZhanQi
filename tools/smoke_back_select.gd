extends SceneTree
## 中局返回选关闭环冒烟（2026-11-28，无头运行，非游戏本体）：
##   godot --headless --path . --script res://tools/smoke_back_select.gd
## ⚙ 系统菜单新增「返回选关」（id 3）→ 二次确认弹窗 → 确认后换场景回选关界面。
## 预写 gm_debug.json 指定默认关卡，测后还原/清理。

var _failures := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		print("  ✓ " + label)
	else:
		_failures += 1
		printerr("  ✗ " + label)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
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
	_check(scene.level_path == "res://data/levels/Battle0001.json", "战斗场景已开局（%s）" % scene.level_path)

	# ① ⚙ 系统菜单存在「返回选关」项（id 3）
	var menu: PopupMenu = scene.hud.top_bar.system_menu
	var found := false
	for i in menu.item_count:
		if menu.get_item_id(i) == 3 and menu.get_item_text(i) == scene.text_db.plain("ui.top_bar.sysmenu.back_select"):
			found = true
	_check(found, "⚙ 菜单含「返回选关」项（id 3）")

	# ② 请求入口弹出确认窗（文案来自 texts.json）
	scene._request_return_to_level_select()
	await process_frame
	var dlg: ConfirmationDialog = scene._back_select_confirm
	_check(dlg != null and dlg.visible, "确认弹窗已弹出")
	_check(dlg != null and dlg.dialog_text == scene.text_db.plain("ui.back_select.confirm.text"),
		"弹窗文案 = texts.json back_select.confirm.text")

	# ③ 重复请求不叠层
	scene._request_return_to_level_select()
	await process_frame
	_check(dlg != null and dlg.visible, "重复请求不叠第二层")

	# ④ 确认 → 返回选关界面
	dlg.confirmed.emit()
	await create_timer(0.5).timeout
	var cur := current_scene
	_check(cur != null and cur.name == "LevelSelect", "确认后已回到选关界面（%s）" % (cur.name if cur != null else "null"))

	# 还原/清理设置文件
	if had:
		var f2 := FileAccess.open(SaveSystem.GM_SETTINGS_PATH, FileAccess.WRITE)
		f2.store_string(backup)
		f2.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveSystem.GM_SETTINGS_PATH))
	print("结果: ", "全部通过" if _failures == 0 else "%d 项失败" % _failures)
	quit(1 if _failures > 0 else 0)
