extends SceneTree
## 诊断：张奇「威压」天赋描述超框实测（2026-12-01 天赋/被动分流版式）
## 运行：Godot_v4.7.2-stable_win64.exe --headless --path D:\game-01 -s res://tools/diag_talent_overflow.gd
## 结果写入 res://_diag_talent_overflow.txt；不改任何代码，只量尺寸

var m: Main
var out := ""


func plog(s: String) -> void:
	out += s + "\n"
	print(s)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Main.pending_level_path = "res://data/levels/Battle0004.json"
	SaveSystem.new().write_formation_memory(Main.pending_level_path, [], {})
	m = load("res://scenes/main.tscn").instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame

	var zq: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.character_id == "chr_zhangqi":
			zq = u
			break
	if zq == null:
		plog("张奇不在场，诊断终止")
		_finish()
		return

	# 真实中区容器尺寸（character_info_window：窗口 1800×519.4，中区宽 0.3433~0.6157、整高）
	var region := Control.new()
	region.custom_minimum_size = Vector2((0.6157 - 0.3433) * 1800.0, 519.4)
	region.size = region.custom_minimum_size
	root.add_child(region)

	var panel := CharacterStatusPanel.new()
	panel.main = m
	panel.icon_db = m.icon_db
	panel.tr = m.text_db
	panel.build(region)
	panel.open_unit(zq)
	await process_frame
	await process_frame
	await process_frame

	plog("region.size = %s" % str(region.size))
	plog("talents 集：" )
	var talents: Array = CharacterStatusPanel.collect_talents(m, zq)
	for i in talents.size():
		var t: Dictionary = talents[i]
		plog("  [%d] kind=%s name=%s desc(%d字)=%s" % [
			i, str(t.get("kind", "?")), str(t.get("name", "")),
			str(t.get("desc", "")).length(), str(t.get("desc", ""))])

	# 当前渲染条目（idx 0 应为威压）
	plog("当前 _talent_idx=%d _talent_is_talent=%s" % [panel._talent_idx, str(panel._talent_is_talent)])
	plog("desc_box 槽尺寸 = %s（锚 0.2790~0.9970 × 0.5428~0.7600）" % str(panel._talent_desc_box.size))
	plog("_talent_desc 实给尺寸 = %s" % str(panel._talent_desc.size))
	plog("_talent_desc 字号 = %d" % panel._talent_desc.get_theme_font_size("normal_font_size"))
	plog("_talent_desc.scroll_active = %s" % str(panel._talent_desc.scroll_active))
	var ch: float = panel._talent_desc.get_content_height()
	plog("内容高 get_content_height() = %.1f px" % ch)
	plog("槽内可用高 = %.1f px" % panel._talent_desc.size.y)
	plog("差值 = %+.1f px（>0 即超高，靠滚动/裁切兜底）" % (panel._talent_desc.size.y - ch))
	if panel._talent_desc.size.y > 0:
		var line_h: float = ch / maxi(1, panel._talent_desc.get_line_count())
		plog("行数 = %d，估算行高 ≈ %.1f px" % [panel._talent_desc.get_line_count(), line_h])
		plog("超出 ≈ %.1f 行" % ((ch - panel._talent_desc.size.y) / line_h))

	# 被动条目（久经沙场）对照
	panel._on_talent_cycle(null)  # 不响应（需鼠标事件），直接手动切
	panel._talent_idx = 1
	panel._render_talent()
	await process_frame
	await process_frame
	plog("--- 切到条目 [1]：_talent_is_talent=%s name=%s" % [str(panel._talent_is_talent), panel._talent_name.text + panel._talent_name_under.text])
	plog("desc_box 槽尺寸 = %s" % str(panel._talent_desc_box.size))
	plog("_talent_desc 实给尺寸 = %s，内容高 = %.1f，scroll_active = %s" % [
		str(panel._talent_desc.size), panel._talent_desc.get_content_height(),
		str(panel._talent_desc.scroll_active)])

	_finish()


func _finish() -> void:
	var f := FileAccess.open("res://_diag_talent_overflow.txt", FileAccess.WRITE)
	f.store_string(out)
	f.close()
	quit(0)
