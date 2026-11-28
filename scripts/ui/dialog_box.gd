class_name DialogBox
extends CanvasLayer
## 关卡事件对话框（2026-11-28 一期，方案 §4.2 + 拍板 ④）：
## 底部面板 + 左/右双头像位 + 富文本正文。行级 side 控制头像出现在哪一侧
## （火纹式对谈：说话者居左、对手居右）；无 side = 旁白行（两侧头像均隐藏）；
## show_portrait=false = 有说话者但该行不显示头像（内心独白/转述）。
## 推进：点击 / 空格 / 回车（_unhandled_input 自收，busy 期间 main 输入被守卫、互不抢）；
## auto 模式按秒自动放映（测试与防玩家不点的兜底）。
## 纯表现层：正文已在上层解析（text_key → TextDB），本控件不触数据。

signal advanced  # 玩家推进（点击/按键一次发一次；无人 await 时自然丢弃）

const PORTRAIT_DIR := "res://assets/portraits/"

var _panel: PanelContainer
var _left: TextureRect
var _right: TextureRect
var _name_label: Label
var _text: RichTextLabel
var _portrait_cache: Dictionary = {}
var _tw: Tween


func _ready() -> void:
	layer = 100  # 盖过 HUD（事件演出期 HUD 已随 busy 禁用，仅保证对话框在最上）
	_build_ui()
	visible = false


func _build_ui() -> void:
	_panel = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.07, 0.92)
	style.set_corner_radius_all(10)
	style.set_border_width_all(2)
	style.border_color = Color(0.55, 0.45, 0.25, 0.9)
	_panel.add_theme_stylebox_override("panel", style)
	_panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_panel.offset_left = 240.0
	_panel.offset_right = -240.0
	_panel.offset_top = -230.0
	_panel.offset_bottom = -28.0
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 点击穿透到 _unhandled_input 统一推进
	add_child(_panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	_panel.add_child(row)

	_left = _mk_portrait()
	row.add_child(_left)

	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 8)
	row.add_child(mid)

	_name_label = Label.new()
	_name_label.add_theme_font_size_override("font_size", 22)
	_name_label.add_theme_color_override("font_color", Color(0.95, 0.82, 0.5))
	mid.add_child(_name_label)

	_text = RichTextLabel.new()
	_text.bbcode_enabled = false
	_text.scroll_active = false
	_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text.add_theme_font_size_override("normal_font_size", 22)
	_text.add_theme_color_override("default_color", Color(0.93, 0.93, 0.95))
	mid.add_child(_text)

	_right = _mk_portrait()
	row.add_child(_right)


func _mk_portrait() -> TextureRect:
	var t := TextureRect.new()
	t.custom_minimum_size = Vector2(120, 120)
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.visible = false
	return t


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		_skip_typewriter()
		advanced.emit()
	elif event is InputEventKey and (event as InputEventKey).pressed \
			and not (event as InputEventKey).echo:
		var k := (event as InputEventKey).keycode
		if k == KEY_ENTER or k == KEY_KP_ENTER or k == KEY_SPACE or event.is_action_pressed("ui_accept"):
			_skip_typewriter()
			advanced.emit()


## 逐行放映。lines 已归一化（EventRunner.norm_dialog_lines + text_key 已解析）；
## opts: {"typewriter": bool, "auto": 秒}。返回时对话框已隐藏。
func play(lines: Array, opts := {}) -> void:
	visible = true
	var auto := float(opts.get("auto", 0.0))
	var typewriter := bool(opts.get("typewriter", false))
	for line: Variant in lines:
		if typeof(line) != TYPE_DICTIONARY:
			continue
		_show_line(line as Dictionary, typewriter)
		if auto > 0.0:
			await get_tree().create_timer(auto).timeout
		else:
			await advanced
	visible = false


func _show_line(line: Dictionary, typewriter: bool) -> void:
	var side := str(line.get("side", ""))
	var show_portrait := bool(line.get("show_portrait", true))
	var speaker := str(line.get("speaker", ""))
	_name_label.text = speaker
	_name_label.visible = speaker != ""
	_apply_portrait(_left, side == "left" and show_portrait, str(line.get("portrait", "")))
	_apply_portrait(_right, side == "right" and show_portrait, str(line.get("portrait", "")))
	var body := str(line.get("text", ""))
	_text.text = body
	_tw = null
	if typewriter and body.length() > 0:
		_text.visible_characters = 0
		_tw = create_tween()
		_tw.tween_property(_text, "visible_characters", body.length(),
			clampf(body.length() * 0.03, 0.2, 2.0))
	else:
		_text.visible_characters = -1


## 打字机进行中再按推进：直接放全文本（不吞掉本次推进信号）
func _skip_typewriter() -> void:
	if _tw != null and _tw.is_valid() and _tw.is_running():
		_tw.custom_step(999.0)


func _apply_portrait(rect: TextureRect, show: bool, portrait: String) -> void:
	if not show or portrait == "":
		rect.visible = false
		return
	var tex: Texture2D = _portrait_cache.get(portrait, null)
	if tex == null:
		tex = load(PORTRAIT_DIR + portrait + ".png")
		_portrait_cache[portrait] = tex
	if tex == null:
		rect.visible = false
		return
	rect.texture = tex
	rect.visible = true
