extends SceneTree
## 一次性诊断（不入库）：悔棋态 UI 五期强化对比截图——正常态 vs 悔棋态
## （全屏冷色罩 + 顶部「悔棋中」横幅 + 底部大控件贴图按钮条）。
## 用法：tools_bin/Godot_v4.7.2-stable_win64.exe --path . -s tools/diag_undo_ui.gd（需窗口模式）

const SHOT_NORMAL := "D:/game-01/_diag_undo_normal.png"
const SHOT_UNDO := "D:/game-01/_diag_undo_mode.png"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	# 纪律 #29：清空布阵记忆，站位不随上次运行漂移
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	var m: Main = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
	await create_timer(0.5).timeout
	root.get_viewport().get_texture().get_image().save_png(SHOT_NORMAL)
	# 悔棋态：进入 + 后退一步（位置/帧标签/◀▶ 使能经 refresh_status 刷新）
	m._enter_undo_mode()
	m._undo_mode_step(-1)
	await process_frame
	await create_timer(0.3).timeout
	# 诊断：按钮文字渲染状态
	for b: Button in [m.undo_panel.prev_button, m.undo_panel.next_button,
			m.undo_panel.confirm_button, m.undo_panel.cancel_button]:
		print("BTN text='%s' len=%d size=%s font=%d color=%s clip=%s" % [
			b.text, b.text.length(), str(b.size), b.get_theme_font_size("font_size"),
			str(b.get_theme_color("font_color")), str(b.clip_text)])
	root.get_viewport().get_texture().get_image().save_png(SHOT_UNDO)
	print("saved: ", SHOT_NORMAL, " / ", SHOT_UNDO)
	quit(0)
