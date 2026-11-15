class_name CommandMenu
extends Node
## 指令菜单组件（P1：从 hud.gd 拆出 + 行重构）：攻击/技能/待机主菜单，技能子菜单每技能一行。
## 行结构（方案 §二.3）：[技能图标] 技能名 …… [右侧状态徽章]——"可使用"是零信息噪音，可用时不显示；
## 冷却 = 灰底角标「冷却N」，MP 不足 = 红字徽章；「← 返回」弱化样式并与技能组隔 8px。
## 键盘导航：菜单按钮 FOCUS_ALL，弹出时焦点落在首项，↑↓ 移动 + Enter/Space 确认（焦点邻居自动几何寻址）；
## Enter 快捷键分派在 main（COMMAND 状态不抢 end_turn，天然让位给菜单确认）。
## 弹出位置跟随单位屏幕坐标并钳制在窗口内；抽屉升起时底部预留生效高度（含尺度缩放）避让。

var main: Main
var icon_db: IconDB

var command_panel: PanelContainer
var command_vbox: VBoxContainer
var attack_button: Button
var skill_button: Button
var wait_button: Button
var back_button: Button              # 技能子菜单底部"返回"（弱化样式）
var _skill_buttons: Array[Button] = []  # 动态技能按钮（切内容时释放防泄漏）


func build(ui_layer: CanvasLayer) -> void:
	command_panel = PanelContainer.new()
	command_panel.visible = false
	command_panel.custom_minimum_size = Vector2(UITheme.SPX(140), 0)
	command_panel.add_theme_stylebox_override("panel", UITheme.menu_panel_style())
	UITheme.apply_chrome(command_panel)
	var menu_vbox := VBoxContainer.new()
	menu_vbox.add_theme_constant_override("separation", 3)
	command_vbox = menu_vbox
	command_panel.add_child(menu_vbox)
	# 四个常驻按钮：先建好不在树中，由 switch_content 按模式挂到 command_vbox
	# （文案口径批次⓪：系统文本经 main.text_db；技能名仍读技能表 name，内容层不经 TextDB）
	var tr := main.text_db
	attack_button = _make_command_button(tr.plain("command.attack"), main._on_attack_command_pressed)
	skill_button = _make_command_button(tr.plain("command.skill"), main._on_skill_menu_pressed)
	wait_button = _make_command_button(tr.plain("command.wait"), main._on_wait_pressed)
	back_button = _make_command_button(tr.plain("command.back"), main._on_skill_menu_back)
	# 返回弱化：灰字 + 与技能组隔开的顶部 margin（挂树时由 switch_content 再补 separation）
	back_button.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	back_button.add_theme_color_override("font_hover_color", UITheme.COLOR_TEXT)
	ui_layer.add_child(command_panel)


## 主菜单按钮统一工厂：主题字号 + 键盘焦点参与（FOCUS_ALL：↑↓+Enter 导航）
func _make_command_button(text: String, on_pressed: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	b.focus_mode = Control.FOCUS_ALL
	b.pressed.connect(on_pressed)
	UITheme.apply_chrome(b)
	UITheme.fit_button_text(b)
	return b


## 弹出指令菜单：跟随单位屏幕坐标，钳制在窗口内；按钮保持 STOP 以区分菜单点击与棋盘点击
## 高度按按钮数量动态计算（主菜单 3 个按钮，技能菜单 = 技能数 + 返回）；
## 底部避让：抽屉升起时菜单下缘不得压到抽屉（信息区与操作区分层；
## 抽屉高取 info_window.effective_drawer_h() 含尺度缩放口径）
## 弹出后焦点落在首项（键盘导航入口）；隐藏自动释放焦点
func show(drawer_visible: bool) -> void:
	if main.selected == null or command_panel == null:
		return
	var vp := main.get_viewport_rect().size
	# 世界坐标 -> 屏幕坐标：以相机为中心做缩放平移
	var screen_pos := (main.selected.position - main.camera.position) * main.camera.zoom + vp / 2.0
	var menu_size := Vector2(UITheme.SPX(140), UITheme.SPX(36) * command_vbox.get_child_count() + UITheme.SPX(12))
	var pos := screen_pos + Vector2(UITheme.SPX(30), -menu_size.y / 2.0)  # 默认弹在单位右侧
	pos.x = clampf(pos.x, 7.0, maxf(7.0, vp.x - menu_size.x - 7.0))
	# 抽屉升起时底部预留抽屉生效高 + 边距，否则只留边距
	var bottom_reserve := 7.0
	if drawer_visible and main.hud != null and main.hud.info_window != null:
		bottom_reserve = main.hud.info_window.effective_drawer_h() + 7.0
	pos.y = clampf(pos.y, 7.0, maxf(7.0, vp.y - menu_size.y - bottom_reserve))
	command_panel.position = pos
	command_panel.visible = true
	# 焦点落在首项（grab_focus 需等一帧布局后才有矩形；call_deferred 即可）
	var first: Button = _first_focusable()
	if first != null:
		first.call_deferred("grab_focus")


func hide() -> void:
	if command_panel != null:
		command_panel.visible = false


## 键盘导航辅助：当前内容的首个可聚焦按钮（无则 null）
func _first_focusable() -> Button:
	for child: Node in command_vbox.get_children():
		if child is Button and not child.disabled:
			return child
	return null


## 切换指令菜单内容：command = 攻击/技能/待机；skill = 每个技能一个按钮 + 底部"返回"
## 技能行三态：冷却中 > MP不足 > 可用（可用无徽章，不 disabled；两段式交互，点错给"无效目标"反馈）
func switch_content(mode: String) -> void:
	if command_vbox == null:
		return
	# 清空旧内容：四个常驻按钮仅移除不释放，动态技能按钮释放防泄漏
	for child: Node in command_vbox.get_children():
		command_vbox.remove_child(child)
		if child != attack_button and child != skill_button and child != wait_button and child != back_button:
			child.queue_free()
	_skill_buttons.clear()
	if mode == "command":
		command_vbox.add_child(attack_button)
		command_vbox.add_child(skill_button)
		command_vbox.add_child(wait_button)
		return
	# skill 子菜单：图标 + 技能名 + 右侧状态徽章；tooltip 展示技能说明
	if main.selected != null and is_instance_valid(main.selected):
		for sid: Variant in main.selected.skills:
			if not main.skill_defs.has(sid):
				continue
			var def: Dictionary = main.skill_defs[sid]
			# 被动技能不进子菜单：常驻生效无按钮，展示在属性面板"被动"行
			if str(def.get("type", "active")) == "passive":
				continue
			command_vbox.add_child(_make_skill_row(str(sid), def))
	# 返回与技能组隔开 6px（弱化样式的视觉分组；占位控件不挡点击）
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 10)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	command_vbox.add_child(spacer)
	command_vbox.add_child(back_button)


## 技能子菜单行：图标 + 名称左对齐，右侧状态徽章（冷却/MP不足；可用无徽章）
## 按钮本体承载点击与键盘焦点，徽章是右对齐 Label 子节点（不吃事件）
func _make_skill_row(sid: String, def: Dictionary) -> Button:
	var cd: int = int(main.selected.cooldowns.get(sid, 0))
	var cost: int = int(def.get("params", {}).get("mp_cost", 0))
	var b := Button.new()
	b.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	b.focus_mode = Control.FOCUS_ALL
	b.text = "　" + str(def.get("name", sid))  # 前置空格给图标留位（icon 在文字左侧）
	# 技能图标（icon_db 三级回退：正式图 → 占位图 → 无图标纯文字）
	var icon_val := str(def.get("icon", ""))
	var tex: Texture2D = icon_db.get_configured(IconDB.CATEGORY_SKILLS, icon_val, sid) 		if icon_db != null else null
	if tex != null:
		b.icon = tex
		b.expand_icon = true
	elif icon_val != "" and IconDB.classify_value(icon_val) == IconDB.ValueKind.GLYPH:
		b.text = icon_val + " " + str(def.get("name", sid))   # emoji 配置值直显（按钮无贴图位）
	TipLayer.bind(main.hud.tip_layer, b, str(def.get("name", sid)),
		[{"text": AbilityDesc.format(str(def.get("description", "")), main.selected), "rich": true}])
	# 三态徽章：冷却 > MP不足 > 可用（无徽章、不 disabled）
	var badge := Label.new()
	badge.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	badge.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	badge.offset_left = -120
	badge.offset_right = -10
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if cd > 0:
		badge.text = main.text_db.plain("command.cooldown", {"n": cd})
		badge.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
		b.disabled = true
	elif main.selected.mp < cost:
		badge.text = main.text_db.plain("command.mp_short", {"cost": cost})
		badge.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
		b.disabled = true
	b.add_child(badge)
	b.pressed.connect(main._on_skill_picked.bind(def))
	_skill_buttons.append(b)
	return b
