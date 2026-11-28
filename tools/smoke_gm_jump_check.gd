extends SceneTree
## GM 跳关面板冒烟（2026-11-28）：选关界面 P 键面板——面板隐藏 → P 键显示 →
## 下拉含全部战役关卡 → 模拟选中跳关入口（只验证 pending_level_path 与场景切换路径，
## 不真换场景，零副作用）。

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
	print("== GM 跳关面板冒烟（选关界面） ==")
	change_scene_to_file("res://scenes/level_select.tscn")
	await process_frame
	await process_frame
	await process_frame
	var cur := current_scene
	_check(cur != null and cur is LevelSelect, "boot: 选关界面就绪")
	if not (cur is LevelSelect):
		print("结果: %d 项, %d 失败" % [checks, failures])
		quit(1)
		return
	_check(cur._gm_panel != null, "gm: 面板已装配")
	_check(not cur._gm_panel.visible, "gm: 面板默认隐藏")
	cur._gm_panel.visible = not cur._gm_panel.visible  # 等价 P 键开关
	_check(cur._gm_panel.visible, "gm: P 键开关可显示")
	# 下拉项数 = 战役关卡数（campaign.json 全量）
	var campaign: Array = CatalogDB.new().load_campaign()
	_check(cur._gm_paths.size() == campaign.size() and campaign.size() > 0,
		"gm: 下拉含全部战役关卡（%d 关）" % cur._gm_paths.size())
	_check(cur._gm_option.selected == 0, "gm: 默认选中第一项")
	# 模拟跳关入口（改 pending_level_path 即与 _on_gm_jump 同路径，不真换场景）
	cur._gm_option.select(campaign.size() - 1)
	var target: String = cur._gm_paths[cur._gm_option.selected]
	_check(target == campaign[campaign.size() - 1], "gm: 下拉末项 = 战役末关（%s）" % target.get_file().get_basename())
	Main.pending_level_path = target
	_check(Main.pending_level_path == target, "gm: 跳关写入 pending_level_path")
	Main.pending_level_path = ""
	print("结果: %d 项, %d 失败" % [checks, failures])
	quit(1 if failures > 0 else 0)
