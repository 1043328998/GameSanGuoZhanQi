extends SceneTree
## 一次性诊断（不入库）：真实窗口复现张奇抽屉「威压」天赋描述超框，截图 + 量测
## 用法：D:\Godot_v4.7.2-stable_win64.exe --path D:\game-01 -s res://tools/diag_talent_shot.gd
## 出：D:/game-01/_diag_talent_shot.png + D:/game-01/_diag_talent_shot.txt（窗口模式渲染，非 --headless）

const SHOT := "D:/game-01/_diag_talent_shot.png"
const TXT := "D:/game-01/_diag_talent_shot.txt"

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
	for i: int in range(6):
		await process_frame
	if m.deploy_panel != null:
		m.deploy_panel.quick_deploy()
		m.deploy_panel._confirm.pressed.emit()
		await process_frame
		await process_frame

	var zq: Unit = null
	for u: Unit in m.units:
		if is_instance_valid(u) and u.character_id == "chr_zhangqi":
			zq = u
			break
	if zq == null:
		plog("张奇不在场")
		_finish()
		return

	m.hud.info_window.open(zq)
	await process_frame
	await process_frame
	await process_frame

	var panel: CharacterStatusPanel = m.hud.info_window.char_panel
	plog("drawer_scale = %.2f" % m.hud.info_window.drawer_scale)
	plog("viewport = %s" % str(m.get_viewport().size))
	plog("window.size = %s" % str(m.hud.info_window.window.size))
	var names: Array = []
	for e: Variant in panel._talents:
		names.append(str((e as Dictionary).get("name", e)))
	plog("中区条目 = %s" % str(names))
	plog("desc_box.size = %s" % str(panel._talent_desc_box.size))
	plog("_talent_desc.size = %s" % str(panel._talent_desc.size))
	plog("内容高 = %.1f，行数 = %d，字号 = %d，scroll_active = %s" % [
		panel._talent_desc.get_content_height(), panel._talent_desc.get_line_count(),
		panel._talent_desc.get_theme_font_size("normal_font_size"),
		str(panel._talent_desc.scroll_active)])
	plog("垂直滚动条 value=%.0f max=%.0f page=%.0f 可见=%s" % [
		panel._talent_desc.get_v_scroll_bar().value, panel._talent_desc.get_v_scroll_bar().max_value,
		panel._talent_desc.get_v_scroll_bar().page, str(panel._talent_desc.get_v_scroll_bar().visible)])

	await process_frame
	var img: Image = m.get_viewport().get_texture().get_image()
	img.save_png(SHOT)
	plog("截图①（张奇·威压，单位天赋）已存 " + SHOT)

	# 第二张：职业效果条目（剑卫 followup_lowest）——验证中区所有条目同一版式
	var sw: Unit = null
	for u2: Unit in m.units:
		if is_instance_valid(u2) and u2.character_id == "chr_sword_warden":
			sw = u2
			break
	if sw != null:
		m.hud.info_window.open(sw)
		await process_frame
		await process_frame
		await process_frame
		var names2: Array = []
		for e2: Variant in panel._talents:
			names2.append(str((e2 as Dictionary).get("name", e2)))
		plog("剑卫中区条目 = %s" % str(names2))
		plog("剑卫 scroll_active = %s，字号 = %d" % [
			str(panel._talent_desc.scroll_active),
			panel._talent_desc.get_theme_font_size("normal_font_size")])
		await process_frame
		var img2: Image = m.get_viewport().get_texture().get_image()
		img2.save_png("D:/game-01/_diag_talent_shot_2.png")
		plog("截图②（剑卫·职业效果条目）已存")
	else:
		plog("剑卫不在场，跳过截图②")
	_finish()


func _finish() -> void:
	var f := FileAccess.open(TXT, FileAccess.WRITE)
	f.store_string(out)
	f.close()
	quit(0)
