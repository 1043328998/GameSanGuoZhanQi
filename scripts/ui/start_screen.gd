class_name StartScreen
extends Control
## 启动主菜单（2026-12-04）：游戏入口主场景——开始 / 读取存档 / 选项三入口。
## - 开始 → 战役界面（scenes/level_select.tscn，玩家状态/解锁照旧按存档重算）
## - 读取存档 → 存档槽选取界面（仅读取模式：8 槽列表，空/损坏槽禁用；确认后走
##   Main.pending_load + 槽位路径进 main.tscn——与战斗内「读取」同一生产读档路径，
##   main._ready 消费标志后从存档重建战场）
## - 背包装配属战役级玩法，入口在战役界面（level_select.gd），本界面只管会话入口，
##   不承载玩法系统（2026-12-08 用户裁定）
## - 选项 → 音量面板（主/音乐/音效三滑杆，GameSettings 持久化 + AudioServer 即时生效）
## LEVEL_PATH 调试覆盖同选关界面口径：非空跳过本界面直进战斗（开发/截图链路不折）。
## Esc：读档/选项界面 → 回主菜单；主菜单 Esc 无动作（防误退游戏）。
## 视觉与选关界面同族：ChinaMap 底图 + 暗罩 + UITheme 面板/按钮样式。

const LEVEL_SELECT_SCENE := "res://scenes/level_select.tscn"
const MAIN_SCENE := "res://scenes/main.tscn"
# 主界面背景图（2026-12-04：用户供图，5504×3072 PNG 12MB → 1920 宽 JPG 347KB，LANCZOS 重采样）
const BG_PATH := "res://assets/ui/start_bg.jpg"

var _tr: TextDB
var _saver: SaveSystem

# 三个互斥视图层（主菜单 / 存档槽选取 / 选项）
var _menu_layer: Control
var _load_layer: Control
var _options_layer: Control

var _load_rows: VBoxContainer
var _load_hint: Label
var _confirm: ConfirmationDialog
var _pending_slot := 0


func _ready() -> void:
	UITheme.install_fonts()  # 全局默认字体=正格点黑，缺字回退 Noto；先于任何 Label 构建
	_tr = TextDB.new()
	_tr.load_texts()
	_saver = SaveSystem.new()
	add_child(_saver)  # Node 成员须挂树（与 level_select 同口径）
	GameSettings.apply()  # 启动即应用音量设置（无音频时也幂等补齐总线）
	# 调试覆盖：LEVEL_PATH 非空直进战斗，与选关界面同口径
	if Main.LEVEL_PATH != "":
		Main.pending_level_path = Main.LEVEL_PATH
		get_tree().change_scene_to_file.call_deferred(MAIN_SCENE)
		return
	_build()


## Esc 返回上一层：选项/读档界面 → 主菜单（主菜单本身不响应，防误退）
func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed and not event.echo:
		if _options_layer != null and _options_layer.visible:
			_show_layer(_menu_layer)
		elif _load_layer != null and _load_layer.visible:
			_show_layer(_menu_layer)


# ---------------- 视图层切换 ----------------

func _show_layer(layer: Control) -> void:
	for l: Control in [_menu_layer, _load_layer, _options_layer]:
		if l != null:
			l.visible = l == layer
	if layer == _load_layer:
		_refresh_load_rows()


# ---------------- 界面构建 ----------------

func _build() -> void:
	# 底色 + 主视觉底图（用户供图压缩版；cover 铺满，任何窗口尺寸不留黑边）
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.04, 0.03)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var map_tex := TextureRect.new()
	map_tex.texture = load(BG_PATH) as Texture2D
	map_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	map_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	map_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	map_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(map_tex)
	# 暗罩：压一点亮度保证菜单文字可读（0.55 → 0.32：原图是主视觉，不能盖死）
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.32)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	# 黑色底框：四边贴边黑条（框住主视觉；anchors=四边 0/1，offsets 即条厚度）
	const FRAME := 24.0
	for a: Array in [
		[0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, FRAME],        # 顶：横贯全宽，高 FRAME
		[0.0, 1.0, 1.0, 1.0, 0.0, -FRAME, 0.0, 0.0],      # 底
		[0.0, 0.0, 0.0, 1.0, 0.0, 0.0, FRAME, 0.0],       # 左
		[1.0, 0.0, 1.0, 1.0, -FRAME, 0.0, 0.0, 0.0],      # 右
	]:
		var bar := ColorRect.new()
		bar.color = Color.BLACK
		bar.anchor_left = a[0]
		bar.anchor_top = a[1]
		bar.anchor_right = a[2]
		bar.anchor_bottom = a[3]
		bar.offset_left = a[4]
		bar.offset_top = a[5]
		bar.offset_right = a[6]
		bar.offset_bottom = a[7]
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(bar)

	_build_menu_layer()
	_build_load_layer()
	_build_options_layer()
	_build_confirm()

	_show_layer(_menu_layer)


## 主菜单：标题 + 三入口竖排（开始主按钮强调，读档/选项次按钮）
func _build_menu_layer() -> void:
	_menu_layer = Control.new()
	_menu_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_menu_layer)

	var title := _make_label(_tr.plain("ui.start.title"), UITheme.FONT_TITLE, UITheme.COLOR_TEXT)
	UITheme.apply_role_font(title, "title")  # 标题用秋叶圆体（圆润），正文仍走正格点黑
	# 黑色包边：亮色标题压在主视觉底图上，描边保可读性（粗细随 UITheme.SPX 缩放）
	title.add_theme_color_override("font_outline_color", Color.BLACK)
	title.add_theme_constant_override("outline_size", UITheme.SPX(16))
	# 字体放大 2 倍（FONT_TITLE=40 → 80；只对本标题，不动共享常量），框同步加高保持视觉居中
	title.add_theme_font_size_override("font_size", UITheme.FONT_TITLE * 2)
	title.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title.offset_left = -UITheme.SPX(400)
	title.offset_right = UITheme.SPX(400)
	title.offset_top = UITheme.SPX(110)
	title.offset_bottom = UITheme.SPX(270)
	_menu_layer.add_child(title)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.offset_left = -UITheme.SPX(190)
	box.offset_right = UITheme.SPX(190)
	box.offset_top = -UITheme.SPX(60)
	box.offset_bottom = UITheme.SPX(300)
	box.add_theme_constant_override("separation", UITheme.SPX(22))
	_menu_layer.add_child(box)

	var start_b := _make_menu_button(_tr.plain("ui.start.button.start"), true)
	start_b.pressed.connect(_on_start_pressed)
	box.add_child(start_b)
	var load_b := _make_menu_button(_tr.plain("ui.start.button.load"), false)
	load_b.pressed.connect(func() -> void: _show_layer(_load_layer))
	box.add_child(load_b)
	# 选项入口暂时屏蔽（2026-12-04 用户口径）：按钮不下挂，选项层代码保留待用
	#var opt_b := _make_menu_button(_tr.plain("ui.start.button.options"), false)
	#opt_b.pressed.connect(func() -> void: _show_layer(_options_layer))
	#box.add_child(opt_b)


func _make_menu_button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(UITheme.SPX(380), UITheme.SPX(64))
	b.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var styles: Dictionary = UITheme.primary_button_styles() if primary \
		else UITheme.secondary_button_styles()
	for k: String in styles:
		b.add_theme_stylebox_override(k, styles[k])
	UITheme.light_button_font(b)
	UITheme.fit_button_text(b)
	return b


## 存档槽选取界面：标题 + 8 槽列表（仅读取）+ 返回
func _build_load_layer() -> void:
	_load_layer = Control.new()
	_load_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_load_layer.visible = false
	add_child(_load_layer)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	UITheme.apply_chrome(panel)
	# 高度预算（1080p）：±SPX(290) ≈ 高 967px，任何窗口尺寸不超框；内部滚动区 EXPAND_FILL
	# 吃掉剩余空间——旧版固定 ±SPX(400)（1334px > 视口）+ 滚动区写死 933px = 存档列表整体超框
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -UITheme.SPX(430)
	panel.offset_right = UITheme.SPX(430)
	panel.offset_top = -UITheme.SPX(290)
	panel.offset_bottom = UITheme.SPX(290)
	_load_layer.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)

	var head := _make_label(_tr.plain("ui.start.load.title"), UITheme.FONT_EMPH, UITheme.COLOR_TEXT)
	box.add_child(head)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(UITheme.SPX(800), UITheme.SPX(280))
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_load_rows = VBoxContainer.new()
	_load_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_load_rows.add_theme_constant_override("separation", 6)
	scroll.add_child(_load_rows)

	_load_hint = _make_label("", UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
	box.add_child(_load_hint)

	var back := _make_menu_button(_tr.plain("ui.start.load.back"), false)
	back.custom_minimum_size = Vector2(UITheme.SPX(380), UITheme.SPX(52))
	back.pressed.connect(func() -> void: _show_layer(_menu_layer))
	box.add_child(back)


## 选项界面：主/音乐/音效三滑杆（拖动即时生效并落盘）
func _build_options_layer() -> void:
	_options_layer = Control.new()
	_options_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_options_layer.visible = false
	add_child(_options_layer)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	UITheme.apply_chrome(panel)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -UITheme.SPX(430)
	panel.offset_right = UITheme.SPX(430)
	panel.offset_top = -UITheme.SPX(280)
	panel.offset_bottom = UITheme.SPX(280)
	_options_layer.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	box.add_child(_make_label(_tr.plain("ui.start.options.title"), UITheme.FONT_EMPH, UITheme.COLOR_TEXT))

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UITheme.SPX(16))
	grid.add_theme_constant_override("v_separation", UITheme.SPX(18))
	box.add_child(grid)

	for key: Array in [
		["master", "ui.start.options.master"],
		["bgm", "ui.start.options.bgm"],
		["sfx", "ui.start.options.sfx"],
	]:
		grid.add_child(_make_label(_tr.plain(key[1]), UITheme.FONT_BODY, UITheme.COLOR_TEXT))
		var slider := HSlider.new()
		slider.custom_minimum_size = Vector2(UITheme.SPX(420), 0)
		slider.min_value = 0
		slider.max_value = 100
		slider.step = 1
		slider.value = GameSettings.volume(key[0]) * 100.0
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		grid.add_child(slider)
		var pct := _make_label("", UITheme.FONT_BODY, UITheme.COLOR_TEXT_DIM)
		pct.custom_minimum_size = Vector2(UITheme.SPX(70), 0)
		pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_update_pct(pct, slider.value)
		slider.value_changed.connect(func(v: float) -> void:
			GameSettings.set_volume(key[0], v / 100.0)
			_update_pct(pct, v))
		grid.add_child(pct)

	var close := _make_menu_button(_tr.plain("ui.start.options.close"), false)
	close.custom_minimum_size = Vector2(UITheme.SPX(380), UITheme.SPX(52))
	close.pressed.connect(func() -> void: _show_layer(_menu_layer))
	box.add_child(close)


func _update_pct(label: Label, v: float) -> void:
	label.text = "%d%%" % int(round(v))


## 读档确认弹窗（懒建一次复用）
func _build_confirm() -> void:
	_confirm = ConfirmationDialog.new()
	_confirm.ok_button_text = _tr.plain("ui.slots.confirm.ok")
	_confirm.cancel_button_text = _tr.plain("ui.slots.confirm.cancel")
	_confirm.confirmed.connect(_on_confirmed)
	add_child(_confirm)


func _make_label(text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


# ---------------- 开始 / 读档动作 ----------------

func _on_start_pressed() -> void:
	# 延迟一帧再换场景：按钮 pressed 事件仍在分派中，立即换场景会在事件尾段
	# 报 "!is_inside_tree()"（与选关/读档各处同因）
	get_tree().change_scene_to_file.call_deferred(LEVEL_SELECT_SCENE)


## 槽位行全量重建（每次打开读档界面现读 list_slots，含旧档自动迁移）
func _refresh_load_rows() -> void:
	for child: Node in _load_rows.get_children():
		child.queue_free()
	_load_hint.text = ""
	var valid_count := 0
	for info: Dictionary in _saver.list_slots():
		if bool(info["valid"]):
			valid_count += 1
		var b := Button.new()
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.text = _row_text(info)
		b.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
		b.disabled = not bool(info["valid"])
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not b.disabled \
			else Control.CURSOR_ARROW
		var slot := int(info["slot"])
		b.pressed.connect(_on_slot_pressed.bind(slot))
		_load_rows.add_child(b)
	if valid_count == 0:
		_load_hint.text = _tr.plain("ui.start.load.empty_hint")


func _row_text(info: Dictionary) -> String:
	var label := _tr.plain("ui.slots.slot.name", {"n": int(info["slot"])})
	if not bool(info["exists"]):
		return label + " — " + _tr.plain("ui.slots.slot.empty")
	if not bool(info["valid"]):
		return label + " — " + _tr.plain("ui.slots.slot.corrupt")
	var time := str(info["saved_at"])
	if time.length() >= 19:
		time = time.substr(5, 14)  # "MM-DD HH:MM:SS"（与 SlotsPanel 同口径）
	return label + " · " + _tr.plain("ui.slots.slot.meta", {
		"level": str(info["level_name"]),
		"turn": int(info["turn_no"]),
		"time": time,
	})


func _on_slot_pressed(slot: int) -> void:
	var info := _slot_info(slot)
	if not bool(info.get("valid", false)):
		_load_hint.text = _tr.plain("ui.slots.hint.no_save")
		return
	_pending_slot = slot
	var time := str(info["saved_at"])
	if time.length() >= 19:
		time = time.substr(5, 14)
	_confirm.dialog_text = _tr.plain("ui.start.load.confirm", {
		"n": slot,
		"meta": _tr.plain("ui.slots.slot.meta", {
			"level": str(info["level_name"]),
			"turn": int(info["turn_no"]),
			"time": time,
		}),
	})
	_confirm.popup_centered()


func _slot_info(slot: int) -> Dictionary:
	for info: Dictionary in _saver.list_slots():
		if int(info["slot"]) == slot:
			return info
	return {}


func _on_confirmed() -> void:
	if _pending_slot <= 0:
		return
	# 生产读档路径（与战斗内 SlotsPanel 同口径）：槽位路径进 static 变量 → 置 pending_load
	# → 进 main.tscn，main._ready 消费标志后从存档重建战场
	Main.pending_load = true
	Main.pending_load_path = SaveSystem.slot_path(_pending_slot)
	Main.pending_level_path = ""
	_pending_slot = 0
	get_tree().change_scene_to_file.call_deferred(MAIN_SCENE)
