extends SceneTree
## 选关界面测试（2026-11-28 地图据点式改版）：据点构建 / 锁定态 / 二级弹窗端到端验证。
## 干净进度：四个据点（Entrance 按钮）俱在、Battle0004 锁定、前三关开放；
## 点未锁定据点 → 弹窗弹出且「进入关卡」可用；点锁定据点 → 弹窗照出但进入禁用；
## 写入前三关通关标记后重建：Battle0004 解锁。savegame 与 gm_debug 全程备份/还原。

var checks := 0
var failures := 0
const SAVE_PATH := "user://savegame.json"
const GM_PATH := "user://gm_debug.json"
const CH1 := "res://data/levels/Battle0001.json"
const CH2 := "res://data/levels/Battle0002.json"
const CH3 := "res://data/levels/Battle0003.json"
const CH4 := "res://data/levels/Battle0004.json"

var _save_backup: Variant = null
var _gm_backup: Variant = null
var _backed_up := false  # 备份完成标记：_finalize 据此决定是否还原（备份前崩溃不动盘）


func _initialize() -> void:
	_run.call_deferred()
	# 看门狗：_run 中途崩溃（脚本错误中断协程）时进程也能退出——退出触发 _finalize 还原文件。
	# 没有这条，崩溃后主循环空转直到外部超时强杀，强杀 finalize 不跑，备份还原彻底失效
	create_timer(60.0).timeout.connect(func(): quit(2))


## 退出兜底还原（MainLoop._finalize，quit 必经）：中途崩溃/断言失败都保证存档与 GM 设置还原
func _finalize() -> void:
	if not _backed_up:
		return
	_restore(SAVE_PATH, _save_backup)
	_restore(GM_PATH, _gm_backup)


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _backup(path: String) -> Variant:
	if FileAccess.file_exists(path):
		return FileAccess.get_file_as_string(path)
	return null


func _restore(path: String, backup: Variant) -> void:
	if backup == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	else:
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(backup)
		f.close()


func _write_save(cleared: Array) -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"version": 6, "progress": {"cleared_levels": cleared}}, "  "))
	f.close()


func _entrance_buttons(ls: Node) -> Array:
	return ls.get_tree().get_nodes_in_group("level_entrances")


func _locked_count(buttons: Array) -> int:
	var n := 0
	for b: Button in buttons:
		if b.tooltip_text != "":
			n += 1
	return n


func _run() -> void:
	print("== 选关界面测试（地图据点式） ==")
	_save_backup = _backup(SAVE_PATH)
	_gm_backup = _backup(GM_PATH)
	_backed_up = true  # 备份落袋即置位：此后任何崩溃/超时退出都经 _finalize 还原
	# 清场：无通关进度 + 无 GM 默认启动关（防调试覆盖跳过界面构建）
	_write_save([])
	if FileAccess.file_exists(GM_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(GM_PATH))
	# 场景一：干净进度 → 4 据点、1 锁
	var ls := LevelSelect.new()
	root.add_child(ls)
	await process_frame
	await process_frame
	var entrances := _entrance_buttons(ls)
	_check(entrances.size() == 4, "select: 干净进度四个据点俱在")
	var with_sprite := 0
	for b: Button in entrances:
		for t: Node in b.find_children("*", "TextureRect", true, false):
			if (t as TextureRect).texture != null:
				with_sprite += 1
				break
	_check(with_sprite == 4, "select: 四据点立像贴图全解析（map_unit 覆盖生效）")
	# 热区回归：可见子件矩形必须被按钮热区完整覆盖——子件全 IGNORE 透传，子件落点若在
	# 按钮矩形外会穿透到地图（地图也 IGNORE = 什么都没点到），表现就是"点角色没反应"
	var contained := true
	for b: Button in entrances:
		var hot := Rect2(Vector2.ZERO, b.size)
		for c: Node in b.get_children():
			if c is Control and not hot.encloses((c as Control).get_rect()):
				contained = false
	_check(contained, "select: 据点热区完整覆盖立像/名条（点角色必中）")
	_check(_locked_count(entrances) == 1, "select: Battle0004 锁定（唯一锁提示）")
	# 弹窗：未锁定据点 → 信息 + 进入可用
	var popup: PopupPanel = ls.get_node("LevelPopup")
	var enter: Button = popup.find_child("EnterButton", true, false) as Button
	var opened: Button = null
	for b: Button in entrances:
		if b.tooltip_text == "":
			opened = b
			break
	opened.pressed.emit()
	await process_frame
	_check(popup.visible, "popup: 点据点后二级弹窗弹出")
	var has_title := false
	for l: Label in popup.find_children("*", "Label", true, false):
		if l.text == "冲锋":
			has_title = true
	_check(has_title, "popup: 弹窗标题 = 关卡名（冲锋）")
	_check(enter != null and not enter.disabled, "popup: 未锁定关「进入关卡」可用")
	popup.hide()
	await process_frame
	# 锁定据点 → 弹窗照出信息、进入禁用
	var locked_b: Button = null
	for b: Button in entrances:
		if b.tooltip_text != "":
			locked_b = b
			break
	locked_b.pressed.emit()
	await process_frame
	_check(popup.visible, "popup: 锁定据点也弹信息窗")
	_check(enter.disabled, "popup: 锁定关「进入关卡」禁用")
	popup.hide()
	ls.queue_free()
	await process_frame
	# 场景二：前三关全通关 → Battle0004 解锁
	_write_save([CH1, CH2, CH3])
	var ls2 := LevelSelect.new()
	root.add_child(ls2)
	await process_frame
	await process_frame
	var entrances2 := _entrance_buttons(ls2)
	_check(_locked_count(entrances2) == 0, "select: 前三关全通关后 Battle0004 解锁")
	_check(entrances2.size() == 4, "select: 解锁后仍四据点")
	ls2.queue_free()
	await process_frame
	print("结果: %d 项, %d 失败" % [checks, failures])
	quit(1 if failures > 0 else 0)
