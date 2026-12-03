class_name TitledTip
extends RefCounted
## 标题带浮层组件：tooltip_panel 顶部 148px 装饰带用作标题区，正文从带下开始。
## 背景图经 UITheme.tooltip_panel_style() 传入；root 为普通 Panel（非容器），
## 标题/正文用锚点定位，尺寸由 update_size() 按内容最小高计算一次。
## 用法：
##   var tip := TitledTip.new()
##   tip.build(UITheme.tooltip_panel_style())
##   layer.add_child(tip.root)
##   tip.set_title("森林"); tip.clear_lines(); tip.add_line("效果：防御+2", dim); tip.update_size()

const BAND_H := 60.0         # 顶带高（贴图 0.4× 后像素：原 148 × 0.4 ≈ 59，取整 60）
const PAD_L := 18.0          # 左右内容内缩（0.4 口径）
const PAD_R := 18.0
const PAD_BODY_TOP := 6.0    # 带与正文的间隙
const PAD_B := 16.0          # 底内缩（0.4 口径）
const WIDTH := 264.0         # 面板宽（0.4× 原 550 ≈ 220，留内容余量取 264）

var root: Panel
var title_label: Label
var body: VBoxContainer


func build(style_box: StyleBox) -> void:
	root = Panel.new()
	UITheme.apply_chrome(root)
	root.add_theme_stylebox_override("panel", style_box)
	root.custom_minimum_size = Vector2(WIDTH, BAND_H + PAD_BODY_TOP + 60 + PAD_B)

	title_label = Label.new()
	title_label.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	title_label.add_theme_color_override("font_color", Color(0.95, 0.90, 0.70))
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_label.anchor_left = 0.0
	title_label.anchor_top = 0.0
	title_label.anchor_right = 1.0
	title_label.anchor_bottom = 0.0
	title_label.offset_top = BAND_H * 0.30
	title_label.offset_bottom = BAND_H * 0.72
	root.add_child(title_label)

	body = VBoxContainer.new()
	body.anchor_left = 0.0
	body.anchor_top = 0.0
	body.anchor_right = 1.0
	body.anchor_bottom = 1.0
	body.offset_left = PAD_L
	body.offset_top = BAND_H + PAD_BODY_TOP
	body.offset_right = -PAD_R
	body.offset_bottom = -PAD_B
	root.add_child(body)


func set_title(text: String) -> void:
	title_label.text = text


func clear_lines() -> void:
	for c in body.get_children():
		body.remove_child(c)   # 立即移出容器：避免 queue_free 延迟期内新旧行并存撑高最小尺寸
		c.queue_free()


## 正文行（自动换行）；返回行 Label 便于调用方再调
func add_line(text: String, color: Color, size := UITheme.FONT_NOTE) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(l)
	return l


## 富文本正文行（BBCode，自动换行）：skill/buff 描述用——数字标红等样式经 RichText.to_bbcode 预加工；
## fit_content 让高度随内容自适应，update_size() 按 body 最小尺寸重算（与普通行混合排版无差别）
func add_rich_line(bbcode: String, color: Color, size := UITheme.FONT_NOTE) -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rt.add_theme_font_size_override("normal_font_size", size)
	rt.add_theme_color_override("default_color", color)
	rt.text = bbcode
	body.add_child(rt)
	return rt


## 区块分隔线（细横条，占满内容宽）：技能信息卡分区字段表用（2026-12-01）
func add_divider() -> void:
	var line := ColorRect.new()
	line.color = UITheme.COLOR_PANEL_BORDER
	line.custom_minimum_size = Vector2(0, 2)
	line.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_FILL
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(line)


## 小节标题行（区块头，如「技能效果」「施加 Buff」）：字号略大于正文、金色高亮
func add_head(text: String, color := Color(0.95, 0.90, 0.70), size := UITheme.FONT_NOTE + 2) -> Label:
	var l := add_line(text, color, size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## 按内容重算 root 尺寸（两遍式）：
## 第一遍先给标准最小框（宽 = WIDTH），让自动换行行在本帧布局里按正确宽度重排；
## 第二遍（延迟到下一帧）按换行后的实际高度精算。单遍直接读尺寸会拿到宽度 0 下的错误换行高度，
## 且 body.size 与 root.size 互相反馈越算越高。
func update_size() -> void:
	root.size = Vector2(WIDTH, BAND_H + PAD_BODY_TOP + 40.0 + PAD_B)
	_resize_pass2.call_deferred()


func _resize_pass2() -> void:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return
	var content_h := body.get_combined_minimum_size().y
	if body.size.y > content_h:
		content_h = body.size.y
	root.size = Vector2(WIDTH, BAND_H + PAD_BODY_TOP + maxf(content_h, 40.0) + PAD_B)
