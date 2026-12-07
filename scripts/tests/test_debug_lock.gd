extends SceneTree
## 调试功能发布锁定回归测试（2026-12-04）：GM 面板 / 俯瞰模式 / 选关 GM 跳关默认锁定——
## 不可用也不露出（⚙ 菜单项 / 帮助文本 / tooltip），Ctrl+P 解锁后才恢复并给文字提示。
## 口径见 main.gd static debug_unlocked；本测试只覆盖战斗内 main + top_bar 链路
##（选关界面 GM 跳关同 static 状态驱动，门控为 _gm_panel 不建 + P 键不响应，结构对称）。

var m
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
	Main.debug_unlocked = false  # 进程级 static，测试显式归位（发布默认态）
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	_check(m.camera != null and m.board != null, "前置：相机与棋盘就绪")
	var bar = m.hud.top_bar
	# ---- ① 锁定态：俯瞰滚轮阈值门控 + 菜单/帮助/tooltip 不露出 ----
	m._update_overview_by_zoom(0.5)  # 远低于进入沿 0.9
	_check(not m._overview, "① 锁定态滚轮拉远不进俯瞰")
	_check(bar.system_menu.item_count == 4, "① 锁定态 ⚙ 菜单 4 项（无 GM 面板）")
	_check(not bar.help_label.text.contains("GM"), "① 锁定态帮助文本不含 GM 段")
	_check(not bar.help_label.text.contains("俯瞰"), "① 锁定态帮助文本不含俯瞰段")
	_check(not bar.menu_button.tooltip_text.contains("GM"), "① 锁定态菜单 tooltip 不含 GM")
	# ---- ② Ctrl+P 解锁：菜单/帮助露出 + 文字提示 ----
	m._toggle_debug_unlocked()
	_check(Main.debug_unlocked, "② 解锁后 static 状态为开")
	_check(bar.system_menu.item_count == 5, "② 解锁后 ⚙ 菜单 5 项（含 GM 面板）")
	_check(bar.help_label.text.contains("GM 面板"), "② 解锁后帮助含 GM 面板段")
	_check(bar.help_label.text.contains("俯瞰"), "② 解锁后帮助含俯瞰段")
	_check(bar._hint_extra.contains("调试功能已开启"), "② 解锁有文字提示")
	# ---- ③ 解锁态俯瞰滚轮阈值恢复 ----
	m._update_overview_by_zoom(0.5)
	_check(m._overview, "③ 解锁后滚轮拉远进入俯瞰")
	# ---- ④ 再按 Ctrl+P 锁定：俯瞰退出 + 菜单回收 + 关闭提示 ----
	m._toggle_debug_unlocked()
	for i: int in 300:  # _exit_overview 经补间结束信号落渲染态，轮询等待
		if not m._overview:
			break
		await process_frame
	_check(not Main.debug_unlocked, "④ 再按 Ctrl+P 回到锁定")
	_check(not m._overview, "④ 锁定时俯瞰已退出（渲染态复位）")
	_check(bar.system_menu.item_count == 4, "④ 锁定后菜单回收 GM 项")
	_check(bar._hint_extra.contains("调试功能已关闭"), "④ 关闭有文字提示")
	m._update_overview_by_zoom(0.5)
	_check(not m._overview, "④ 锁定后滚轮阈值重新门控")
	print("")
	if failures == 0:
		print("调试锁定测试：全绿，%d 项通过" % checks)
	else:
		print("调试锁定测试：%d 项失败 / 共 %d 项" % [failures, checks])
	quit(0 if failures == 0 else 1)
