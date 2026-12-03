class_name TipLayer
extends Control
## 全局悬停 tooltip 层（替代原生 tooltip_text）：
## TitledTip 版式——顶部标题带 + 正文行，宽固定、高度随内容自适应，跟随鼠标并钳制视口。
## 挂到 popup_layer（HUD 最先创建，z_index 置顶）；用法：
##   TipLayer.bind(main.hud.tip_layer, control, "标题", ["正文行", {"text": "行", "color": ...}])

var _tip: TitledTip
var _follow := false
var _pin_rect := Rect2()   # 非空 = 固定位置模式（点击触发），tooltip 钉在目标附近不跟随鼠标


func build(parent: Node) -> void:
	parent.add_child(self)   # 挂树（此前遗漏：未挂树时悬停/钉住都不显示）
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 100   # 压过同层弹层（创建顺序不再影响置顶）
	_tip = TitledTip.new()
	_tip.build(UITheme.tooltip_panel_style())
	_tip.root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.root.visible = false
	add_child(_tip.root)


## 绑定 Control 悬停 → 本层 tooltip（layer 为空静默降级，不报错）
## 行元素：String 纯文本，或 {"text": String, "color":?, "size":?, "rich":?}——
## rich=true 时 text 按 BBCode 渲染（可混写标签），数字默认标红由 RichText.to_bbcode 处理；
## {"divider": true} 区块分隔线，{"head": "标题", "color":?} 小节标题（2026-12-01 技能信息卡分区字段表）
static func bind(layer: TipLayer, c: Control, title: String, lines: Array) -> void:
	if layer == null or c == null:
		return
	c.mouse_entered.connect(func() -> void:
		if is_instance_valid(layer):
			layer.show_tip(title, lines))
	c.mouse_exited.connect(func() -> void:
		if is_instance_valid(layer):
			layer.hide_tip())


func show_tip(title: String, lines: Array) -> void:
	_pin_rect = Rect2()   # 悬停优先，清掉钉住状态
	_tip.set_title(title)
	_tip.clear_lines()
	for item in lines:
		if item is Dictionary:
			if bool(item.get("divider", false)):
				_tip.add_divider()
				continue
			if item.has("head"):
				var head_color: Color = item.get("color", Color(0.95, 0.90, 0.70))
				_tip.add_head(str(item["head"]), head_color, int(item.get("size", UITheme.FONT_NOTE + 2)))
				continue
			var color: Color = item.get("color", UITheme.COLOR_TEXT)
			var size := int(item.get("size", UITheme.FONT_NOTE))
			if bool(item.get("rich", false)):
				_tip.add_rich_line(RichText.to_bbcode(str(item.get("text", ""))), color, size)
			else:
				_tip.add_line(str(item.get("text", "")), color, size)
		else:
			_tip.add_line(str(item), UITheme.COLOR_TEXT, UITheme.FONT_NOTE)
	_tip.root.visible = true
	_follow = true
	_place()                       # 先按旧尺寸摆位，下一帧再按实际内容尺寸精算
	_recalc.call_deferred()


## 点击触发的固定位置展示：钉在 target 上方（放不下则下方），不跟随鼠标；
## 与悬停互斥（后触发的覆盖先触发的），hide_tip 或再次点击可关
func show_tip_at(title: String, lines: Array, target: Rect2) -> void:
	show_tip(title, lines)
	_follow = false
	_pin_rect = target


func hide_tip() -> void:
	_follow = false
	_pin_rect = Rect2()
	_tip.root.visible = false


## 固定位置模式且正在显示（点击二态切换用）
func is_pin_showing() -> bool:
	return _tip.root.visible and not _follow


## 内容换行后行高变化，等一帧布局再 update_size（TitledTip 的两遍式高度精算出口）
func _recalc() -> void:
	if not _tip.root.visible:
		return
	_tip.update_size()
	if not _follow and _pin_rect.size != Vector2.ZERO:
		_place_pin()                    # 先按旧尺寸粗摆
		_place_pin.call_deferred()      # 精算高度后再校一次（延迟队列排在 resize 之后）


func _place_pin() -> void:
	var vp := get_viewport_rect().size
	var pos := Vector2(_pin_rect.position.x, _pin_rect.position.y - _tip.root.size.y - 10.0)
	if pos.y < 7.0:
		pos.y = _pin_rect.end.y + 10.0
	# 双保险：无论上方/下方方案，最终都钳进视口（底部放不下时回退到上方贴边）
	pos.x = clampf(pos.x, 7.0, maxf(7.0, vp.x - _tip.root.size.x - 7.0))
	pos.y = clampf(pos.y, 7.0, maxf(7.0, vp.y - _tip.root.size.y - 7.0))
	_tip.root.position = pos


func _place() -> void:
	if not is_inside_tree():
		return
	var vp := get_viewport_rect().size
	var pos := get_global_mouse_position() + Vector2(20, 20)
	pos.x = clampf(pos.x, 7.0, maxf(7.0, vp.x - _tip.root.size.x - 7.0))
	pos.y = clampf(pos.y, 7.0, maxf(7.0, vp.y - _tip.root.size.y - 7.0))
	_tip.root.position = pos


func _process(_delta: float) -> void:
	if _follow and _tip != null and _tip.root.visible:
		_place()
