extends SceneTree
## 对话表编辑页测试（2026-11-28 三期，方案三期项「对话表编辑页」）：
##   场景① DialogData 纯模型：真源加载 / roundtrip（原子写纪律出口）/ 校验（委托
##          EventRunner.norm_dialog_lines 同源零双实现）/ id 自动编号 / 头像目录
##   场景② DialogSection 面板 UI 实例化（骨架/回填/refresh 幂等）
##   场景③ table_saved 信号契约：落盘/重载即发；事件编辑区下拉经联动即时含新增对话
##   运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_dialog_editor.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const DialogData = preload("res://addons/level_editor/dialog_data.gd")
const EventData = preload("res://addons/level_editor/event_data.gd")
const TMP := "res://data/_tmp_dialog_editor_test.json"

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
	_test_model_load()
	_test_roundtrip()
	_test_validate()
	_test_misc()
	await _test_section_ui()
	await _test_table_saved_refresh()
	print("对话表编辑测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)


## 语义相等（与键序无关）：JSON 解析不保键序，roundtrip 比较按键走
func _sem_eq(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		return false
	if typeof(a) == TYPE_DICTIONARY:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k: Variant in da:
			if not db.has(k) or not _sem_eq(da[k], db[k]):
				return false
		return true
	if typeof(a) == TYPE_ARRAY:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return false
		for i: int in aa.size():
			if not _sem_eq(aa[i], ab[i]):
				return false
		return true
	return a == b


# ============================================================================
# 场景① DialogData 纯模型
# ============================================================================

func _test_model_load() -> void:
	var d: DialogData = DialogData.load_from_file()
	var ids: Array = d.ids()
	_check(ids.has("dlg_0001"), "① 真源含示例对话 dlg_0001")
	# 行数随真源演进（WIP 会话可能增删行），断言非空即可，UI 行数一致性在 ⑤ 钉
	_check((d.get_lines("dlg_0001") as Array).size() >= 1, "① 示例对话非空（行数随真源）")
	_check((d.get_lines("不存在") as Array).is_empty(), "① 未知 id 宽容 = 空数组")
	# 不污染真源：只读加载不改盘
	_check(FileAccess.file_exists(DialogData.PATH), "① 真源路径存在")


func _test_roundtrip() -> void:
	var d: DialogData = DialogData.load_from_file()
	var before: Dictionary = d.doc.duplicate(true)
	# 走 .tmp + rename 原子纪律写临时文件，读回语义比较（JSON 解析键序不保，比较须与序无关）
	_check(d.save_to_file(TMP), "② 原子写出临时文件")
	var back: DialogData = DialogData.load_from_file(TMP)
	_check(_sem_eq(before, back.doc), "② roundtrip 语义一致")
	# 空表也能存取（合法草稿态）
	var empty := DialogData.new()
	_check(empty.save_to_file(TMP), "② 空表可写")
	var back2: DialogData = DialogData.load_from_file(TMP)
	_check(back2.doc.is_empty(), "② 空表读回仍空")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP + ".tmp"))
	_check(not FileAccess.file_exists(TMP), "② 临时文件已清理")


func _test_validate() -> void:
	# 合法表通过（含旁白行/无头像行——norm 口径）
	var ok := {"d1": {"lines": [
		{"side": "left", "speaker": "甲", "text": "你好"},
		{"text": "旁白"},
		{"side": "right", "show_portrait": false, "text": "内心"},
	]}}
	_check(DialogData.validate_table(ok).is_empty(), "③ 合法表通过")
	# 无有效行报错（空 lines / 全非字典行 norm 跳光）
	var bad := {"d2": {"lines": []}, "d3": {"lines": [1, 2]}}
	var errs: Array = DialogData.validate_table(bad)
	_check(errs.size() == 2 and str(errs[0]).contains("d2") and str(errs[1]).contains("d3"),
		"③ 无有效行 ×2 报错")
	# 与运行时归一化同源：非法 side 被 norm 修掉后仍通过（schema 以 EventRunner 为真源）
	var weird := {"d4": {"lines": [{"side": "middle", "text": "x"}]}}
	_check(DialogData.validate_table(weird).is_empty(), "③ 非法 side 由 norm 宽容修正（同源口径）")


func _test_misc() -> void:
	# id 自动编号：空表 dlg_001；占用顺延
	_check(DialogData.suggest_id({}) == "dlg_001", "④ 空表首 id = dlg_001")
	_check(DialogData.suggest_id({"dlg_001": {}}) == "dlg_002", "④ 占用顺延 dlg_002")
	_check(DialogData.suggest_id({"dlg_002": {}}) == "dlg_001", "④ 取首个空洞")
	# 头像目录：数组型（本机有真资源时含示例名）
	var names: Array = DialogData.portrait_names()
	_check(typeof(names) == TYPE_ARRAY, "④ 头像目录返回数组")
	_check(names.is_empty() or names.has("大将军·张奇"), "④ 头像目录含真源资源名（或可空目录）")


# ============================================================================
# 场景② 面板 UI 实例化（_build 全路径行为级：真源加载 + id/行列表回填）
# ============================================================================

const DialogSection = preload("res://addons/level_editor/dialog_section.gd")


func _test_section_ui() -> void:
	var sec := DialogSection.new()
	root.add_child(sec)
	await process_frame
	await process_frame
	_check(sec.get_child_count() >= 4, "⑤ 面板骨架已构建（id 行/行列表/表单/保存行）")
	_check(sec._id_opt.item_count >= 1, "⑤ id 下拉已回填真源对话")
	_check(sec._cur_id == "dlg_0001", "⑤ 默认选中首个对话 %s" % sec._cur_id)
	# 行数与真源一致（不钉死 4：WIP 会话可能增删行）
	var expect_rows := sec._cur_lines().size()
	_check(sec._lines.item_count == expect_rows, "⑤ 行列表与真源一致（%d 行）" % expect_rows)
	_check(sec._status.text.contains("已保存"), "⑤ 状态行初始 = 已保存")
	# refresh 幂等（未 dirty → 重载不丢选择）
	sec.refresh()
	await process_frame
	_check(sec._cur_id == "dlg_0001", "⑤ refresh 幂等保持选择")
	sec.queue_free()
	await process_frame


# ============================================================================
# 场景③ 落盘信号 → 事件编辑区下拉联动（2026-11-29 实报修复：对话表新增对话后
#          事件界面可选对话迟迟不刷新；此处钉 table_saved 契约 + 下拉重建口径）
# ============================================================================

const EventSection = preload("res://addons/level_editor/event_section.gd")


## 对话动作参数表单里的对话 OptionButton（首行 HBox 的第 2 个子控件）
func _dialog_opt(ev: EventSection) -> OptionButton:
	var row: HBoxContainer = ev._act_form.get_child(0)
	return row.get_child(1)


func _test_table_saved_refresh() -> void:
	# 备份真源（本场景真写 dialogs.json，结束必须还原）
	var backup := FileAccess.get_file_as_string(DialogData.PATH)
	# 事件编辑区：一事件 + 一对话动作（选中 dlg_0001）
	var doc := {"name": "t", "grid_width": 8, "grid_height": 6,
		"events": [{"id": "e1", "trigger": {"type": "level_start"},
			"actions": [{"type": "dialog", "dialog": "dlg_0001"}]}]}
	var ev := EventSection.new()
	ev.setup(func() -> Dictionary: return doc,
		func() -> void: pass,
		func(_t: String) -> void: pass,
		func() -> Array: return [],
		func() -> Array: return [])
	root.add_child(ev)
	await process_frame
	await process_frame
	ev.refresh()
	ev._ev_i = 0
	ev._act_i = 0
	ev._rebuild_event_form()
	var opt := _dialog_opt(ev)
	var before := opt.item_count
	_check(before == EventData.load_dialog_ids().size() + 1,
		"⑥ 事件下拉初始 = 盘目录 + 占位（%d 项）" % before)
	# 面板同款接线：对话表落盘信号 → 事件区重建下拉（连接须在 sec 进树之后，
	# 其 _ready 的首刷 reload 也会发信号，不应计入）
	var sec := DialogSection.new()
	root.add_child(sec)
	await process_frame
	await process_frame
	var sig: Array = [0]  # GDScript 4 lambda 按值捕获局部标量，用数组保持引用计数
	sec.table_saved.connect(func() -> void:
		sig[0] += 1
		ev.refresh_dialog_catalogs())
	sec._on_new_id()  # 新增 dlg_00X（脏，未落盘）
	_check(sig[0] == 0, "⑥ 新建未落盘不发信号（仍脏）")
	_check(sec._save(), "⑥ 保存成功")
	_check(sig[0] == 1, "⑥ 落盘即发 table_saved")
	# 旧 OptionButton 随表单重建已释放：重取。新 id 进清单、动作选中对话保持
	opt = _dialog_opt(ev)
	_check(opt.item_count == before + 1, "⑥ 下拉即时含新增对话（%d → %d）" % [before, opt.item_count])
	var found := false
	for i in opt.item_count:
		if opt.get_item_text(i) == sec._cur_id:
			found = true
	_check(found, "⑥ 新增 id '%s' 在下拉中" % sec._cur_id)
	_check(opt.get_item_text(opt.selected) == "dlg_0001", "⑥ 动作选中对话保持")
	# 重载也发信号（手编 JSON / 外部改动口径）
	sec._reload()
	_check(sig[0] == 2, "⑥ 重载即发 table_saved")
	sec.queue_free()
	ev.queue_free()
	await process_frame
	# 还原真源 + 清理临时文件
	var f := FileAccess.open(DialogData.PATH, FileAccess.WRITE)
	f.store_string(backup)
	f.close()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DialogData.PATH + ".tmp"))
	_check(FileAccess.get_file_as_string(DialogData.PATH) == backup, "⑥ 真源 dialogs.json 已还原")
