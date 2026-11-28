extends SceneTree
## 对话表编辑页测试（2026-11-28 三期，方案三期项「对话表编辑页」）：
##   场景① DialogData 纯模型：真源加载 / roundtrip（原子写纪律出口）/ 校验（委托
##          EventRunner.norm_dialog_lines 同源零双实现）/ id 自动编号 / 头像目录
##   运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_dialog_editor.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const DialogData = preload("res://addons/level_editor/dialog_data.gd")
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
	_check(ids.has("dlg_ch1_ambush"), "① 真源含示例对话 dlg_ch1_ambush")
	_check((d.get_lines("dlg_ch1_ambush") as Array).size() == 4, "① 示例对话 4 行")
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
	_check(sec._cur_id == "dlg_ch1_ambush", "⑤ 默认选中首个对话 %s" % sec._cur_id)
	_check(sec._lines.item_count == 4, "⑤ 行列表 4 行")
	_check(sec._status.text.contains("已保存"), "⑤ 状态行初始 = 已保存")
	# refresh 幂等（未 dirty → 重载不丢选择）
	sec.refresh()
	await process_frame
	_check(sec._cur_id == "dlg_ch1_ambush", "⑤ refresh 幂等保持选择")
	sec.queue_free()
	await process_frame
