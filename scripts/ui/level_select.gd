class_name LevelSelect
extends Control
## 选关界面（2026-11-27 星级系统批次一级界面；2026-11-28 地图据点式改版）：
## ChinaMap 全屏底图 + 关卡据点（敌方代表单位立像 + 名条）+ 两级交互——
## 点据点出二级弹窗（关卡信息）→ 弹窗内「进入关卡」进战斗。
##
## 据点数据源：campaign.json 节点（catalog.load_campaign_model）——
## - map_pos：[x, y] 归一化比例坐标（相对地图纹理，catalog.node_map_pos 缺省横向均分）；
## - map_unit：据点代表角色 id（缺省 = 关卡 JSON 第一个敌方单位）；
## - unlock：锁定条件（Battle0004 = 前三关全通关，CatalogDB.is_node_unlocked）。
## 立像贴图解析链（与 unit_factory 同口径）：map_unit/首个敌方 → characters.json →
## class → sprite 覆盖 / 兵种 sprite_base / 兵种 id → assets/characters/<base>_down.png；
## 缺失回退 IconDB portrait（正式图 → down 帧派生）→ 程序色块 + 职业名首字。
##
## GM 跳关（2026-11-28 临时调试工具）：P 键开关（与战斗内 GM 面板同键位），
## 右上角浮动面板——下拉全部战役关卡 + 「直接进入」无视解锁状态跳关（测试锁定关）；
## 走 Main.pending_level_path 与弹窗「进入关卡」同入口，不进存档不改解锁。
##
## 进入战斗：弹窗「进入关卡」→ Main.pending_level_path = 路径 → 换场景进 main.tscn
##（main._ready 消费该标志，与 GM 面板选关同入口）；调试覆盖仅 LEVEL_PATH 代码常量——
## 非空时跳过本界面直接开战（开发/截图链路不折）。GM 默认启动关绕路已退役：
## 启动恒进选关（gm_debug.json 残留设置只对"编辑器直跑 main.tscn"的兜底选关生效）。

const MAIN_SCENE := "res://scenes/main.tscn"
const MAP_PATH := "res://assets/maps/ChinaMap.png"
const CHAR_DIR := "res://assets/characters/"

var _tr: TextDB
var _catalog: CatalogDB
var _saver: SaveSystem
var _icon_db: IconDB
var _class_defs: Dictionary = {}
var _chars: Dictionary = {}
var _info_cache: Dictionary = {}    # 关卡路径 -> {name, challenges, objectives, unit_char}（贴图另按角色缓存）
var _tex_cache: Dictionary = {}     # 角色 id -> Texture2D（null 也缓存，防重复探盘）

# 二级弹窗（据点点击后填充内容；弹窗外点击/Esc 自动关）
var _popup: PopupPanel
var _p_title: Label
var _p_unit: TextureRect
var _p_victory: Label
var _p_defeat: Label
var _p_limit: Label
var _p_challenges: VBoxContainer
var _p_status: Label
var _p_enter: Button

# GM 跳关面板（P 开关；_build_gm_panel 装配）
var _gm_panel: PanelContainer
var _gm_option: OptionButton
var _gm_paths: Array[String] = []


func _ready() -> void:
	_tr = TextDB.new()
	_tr.load_texts()
	_catalog = CatalogDB.new()
	_saver = SaveSystem.new()
	add_child(_saver)  # Node 成员须挂树：场景切换随本界面一并释放（TextDB/CatalogDB/IconDB 为 RefCounted 免挂）
	_icon_db = IconDB.new()
	# 调试覆盖：仅 LEVEL_PATH 代码常量非空即跳过选关界面直接开战（开发/截图用）；
	# GM 默认启动关不再绕过选关（启动恒进本界面，见类头注释）
	if Main.LEVEL_PATH != "":
		_launch.call_deferred(Main.LEVEL_PATH)  # 初始场景装配期不能即时换场景（root busy），延迟一帧
		return
	_build()


## 调试覆盖直进战斗（延迟出口）：pending_level_path 与 GM 面板选关同入口
func _launch(path: String) -> void:
	Main.pending_level_path = path
	get_tree().change_scene_to_file(MAIN_SCENE)


## P 键开关 GM 跳关面板（与战斗内 GM 面板同键位；LEVEL_PATH 覆盖时面板未建，忽略）
func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_P and event.pressed and not event.echo:
		if _gm_panel != null:
			_gm_panel.visible = not _gm_panel.visible


# ---------------- 界面构建 ----------------

func _build() -> void:
	_class_defs = _catalog.load_classes()
	_chars = _catalog.load_characters()
	# 底色：地图未铺满处露黑（cover 模式下实际不露，纯兜底）
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.04, 0.03)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	# 中国地图全屏底图（等比 cover；5504×3072 ≈ 16:9，1080p 几乎无裁切）
	var map_tex := TextureRect.new()
	map_tex.texture = load(MAP_PATH) as Texture2D
	map_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	map_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	map_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	map_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(map_tex)
	# 顶部小字标题（不抢地图视觉）
	var title := _make_label(_tr.plain("ui.level_select.title"), UITheme.FONT_EMPH, UITheme.COLOR_TEXT)
	title.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title.offset_left = -UITheme.SPX(200)
	title.offset_right = UITheme.SPX(200)
	title.offset_top = UITheme.SPX(10)
	title.offset_bottom = UITheme.SPX(56)
	add_child(title)
	var subtitle := _make_label(_tr.plain("ui.level_select.subtitle"),
		UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
	subtitle.set_anchors_preset(Control.PRESET_CENTER_TOP)
	subtitle.offset_left = -UITheme.SPX(300)
	subtitle.offset_right = UITheme.SPX(300)
	subtitle.offset_top = UITheme.SPX(52)
	subtitle.offset_bottom = UITheme.SPX(84)
	add_child(subtitle)
	# 据点层：整幅锚定，子节点按 map_pos 比例锚点定位（任何窗口尺寸位置不变）
	var cleared: Array = _saver.read_progress().get("cleared_levels", [])
	var stars_all: Dictionary = _saver.read_challenge_stars()
	var model := _catalog.load_campaign_model()
	for ch: Dictionary in model.get("chapters", []):
		_chapter_label(str(ch.get("name_key", "")))
		var nodes: Array = ch.get("nodes", [])
		var overlay := Control.new()
		overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(overlay)
		for i: int in nodes.size():
			var node: Dictionary = nodes[i]
			var p := CatalogDB.node_map_pos(node, i, nodes.size())
			overlay.add_child(_make_entrance(node, p, cleared, stars_all))
	_build_popup()
	_build_gm_panel()


func _chapter_label(name_key: String) -> void:
	var text := name_key
	if name_key != "" and _tr.has(name_key):
		text = _tr.plain(name_key)
	if text == "":
		return
	var l := _make_label(text, UITheme.FONT_BODY, UITheme.COLOR_PRIMARY)
	l.set_anchors_preset(Control.PRESET_TOP_LEFT)
	l.offset_left = UITheme.SPX(24)
	l.offset_right = UITheme.SPX(324)
	l.offset_top = UITheme.SPX(14)
	l.offset_bottom = UITheme.SPX(52)
	add_child(l)


func _make_label(text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## 据点 = 整卡透明 Button（点击层）+ 单位立像 + 名条（名/星；锁定名条 🔒 前缀 + 全置灰）。
## 定位：四锚同点 = map_pos 比例坐标，offset 把据点盒中心锚在坐标点上（名条悬在点下方）。
func _make_entrance(node: Dictionary, p: Vector2, cleared: Array, stars_all: Dictionary) -> Button:
	var path := str(node.get("path", ""))
	var info := _level_info(path)
	var char_id := str(node.get("map_unit", ""))
	if char_id == "":
		char_id = str(info.get("unit_char", ""))
	var tex := _unit_texture(char_id)
	var unlocked := CatalogDB.is_node_unlocked(node, cleared)
	var is_cleared := cleared.has(path)
	var total: int = (info.get("challenges", []) as Array).size()
	var earned := 0
	if stars_all.has(path):
		earned = (stars_all[path] as Dictionary).size()
	# 点击层（组名收集：同名列兄弟会被引擎改名 Entrance2/@Button@N，命名不可靠）。
	# 热区必须完整覆盖立像/名条并留边——子件一律 IGNORE 透传，点的子件落在按钮矩形
	# 外会穿透到地图（地图也 IGNORE = 什么都没点到），视觉上"点了没反应"
	var e := Button.new()
	e.name = "Entrance"
	e.add_to_group("level_entrances")
	e.flat = true
	e.text = ""
	e.anchor_left = p.x
	e.anchor_right = p.x
	e.anchor_top = p.y
	e.anchor_bottom = p.y
	# 对称盒（中心=地图坐标点）：子件锚 0.5 = 按钮几何中心，只有对称 offset 中心才落在
	# 地图坐标点上；不对称会让立像/锁角标整体偏移并探出热区（点击穿透 = "点了没反应"）
	e.offset_left = -UITheme.SPX(90)
	e.offset_right = UITheme.SPX(90)
	e.offset_top = -UITheme.SPX(112)
	e.offset_bottom = UITheme.SPX(112)
	e.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if not unlocked:
		e.tooltip_text = _tr.plain("ui.level_select.lock_hint")
		e.modulate = Color(0.55, 0.55, 0.55)
	e.pressed.connect(_show_popup.bind(node, unlocked))
	# 单位立像（上 2/3 区）；缺图回退程序色块 + 兵种名首字
	if tex != null:
		var t := TextureRect.new()
		t.texture = tex
		t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		t.anchor_left = 0.5
		t.anchor_right = 0.5
		t.anchor_top = 0.5
		t.anchor_bottom = 0.5
		t.offset_left = -UITheme.SPX(40)
		t.offset_right = UITheme.SPX(40)
		t.offset_top = -UITheme.SPX(100)
		t.offset_bottom = -UITheme.SPX(8)
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		e.add_child(t)
	else:
		var blk := ColorRect.new()
		blk.color = _icon_db.placeholder_color("class", char_id)
		blk.anchor_left = 0.5
		blk.anchor_right = 0.5
		blk.anchor_top = 0.5
		blk.anchor_bottom = 0.5
		blk.offset_left = -UITheme.SPX(28)
		blk.offset_right = UITheme.SPX(28)
		blk.offset_top = -UITheme.SPX(96)
		blk.offset_bottom = -UITheme.SPX(16)
		blk.mouse_filter = Control.MOUSE_FILTER_IGNORE
		e.add_child(blk)
	# 名条（name_plate 小暗签）：✓已通关 前缀 + 关卡名 + ★ earned/total（无挑战不显示星）。
	# 锁定态不藏信息：名/星照常展示但全置灰，🔒 并入名条名字前缀（与名/星同行，视觉权重集中——
	# 旧版锁角标贴在立像右上、与名条分离，扫图时容易被忽略）
	var plate := PanelContainer.new()
	plate.add_theme_stylebox_override("panel", UITheme.name_plate_style())
	plate.anchor_left = 0.5
	plate.anchor_right = 0.5
	plate.anchor_top = 0.5
	plate.anchor_bottom = 0.5
	plate.offset_left = -UITheme.SPX(75)
	plate.offset_right = UITheme.SPX(75)
	plate.offset_top = -UITheme.SPX(4)
	plate.offset_bottom = UITheme.SPX(32)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(box)
	var name_text := str(info.get("name", path.get_file().get_basename()))
	if is_cleared:
		name_text = "✓ " + name_text
	if not unlocked:
		name_text = "🔒 " + name_text
	# 锁定名/星不用 COLOR_DISABLED（0.35 灰 × 据点 0.55 灰化 ≈ 0.19 有效亮度，
	# 贴在 0.10 深色底板上肉眼不可读）——置灰降到 COLOR_TEXT_DIM 档，🔒 + 立像灰化已足表达锁定
	var name_l := _make_label(name_text, UITheme.FONT_NOTE,
		UITheme.COLOR_TEXT if unlocked else UITheme.COLOR_TEXT_DIM)
	box.add_child(name_l)
	if total > 0:
		var star_l := _make_label("★ %d/%d" % [earned, total], UITheme.FONT_NOTE,
			UITheme.COLOR_PRIMARY if unlocked else UITheme.COLOR_TEXT_DIM)
		box.add_child(star_l)
	e.add_child(plate)
	return e


# ---------------- 关卡信息缓存与立像解析 ----------------

## 关卡信息（名称/挑战/胜负目标/首个敌方角色）：按路径缓存，弹窗与据点共用
func _level_info(path: String) -> Dictionary:
	if _info_cache.has(path):
		return _info_cache[path]
	var name := path.get_file().get_basename()
	var challenges: Array = []
	var objectives := {}
	var unit_char := ""
	var res := _catalog.load_level(path)
	if not res.has("error"):
		var data: Dictionary = res.get("data", {})
		name = str(data.get("name", name))
		challenges = ChallengeEval.norm_challenges(data.get("challenges", []))
		var obj: Variant = data.get("objectives", {})
		if obj is Dictionary:
			objectives = obj
		for u: Variant in data.get("units", []):
			if typeof(u) == TYPE_DICTIONARY and str((u as Dictionary).get("team", "")) == "enemy":
				unit_char = str((u as Dictionary).get("character", ""))
				break
	var info := {"name": name, "challenges": challenges, "objectives": objectives,
		"unit_char": unit_char}
	_info_cache[path] = info
	return info


## 角色立像贴图（按角色 id 缓存，null 也缓存）：兵种 down 帧单图 → IconDB portrait
## （正式图 → down 帧派生）→ null（调用方程序色块兜底）
func _unit_texture(char_id: String) -> Texture2D:
	if char_id == "":
		return null
	if _tex_cache.has(char_id):
		return _tex_cache[char_id]
	var tex: Texture2D = null
	if _chars.has(char_id):
		var c: Dictionary = _chars[char_id]
		var base := str(c.get("sprite", ""))
		var cls := str(c.get("class", ""))
		if base == "" and _class_defs.has(cls):
			base = str((_class_defs[cls] as Dictionary).get("sprite_base", ""))
		if base == "":
			base = cls
		if base != "":
			var p := CHAR_DIR + base + "_down.png"
			if FileAccess.file_exists(p) and ResourceLoader.exists(p):
				tex = load(p) as Texture2D
			else:
				tex = _icon_db.get_portrait(base)
	_tex_cache[char_id] = tex
	return tex


# ---------------- 二级弹窗（关卡信息 → 进入关卡） ----------------

func _build_popup() -> void:
	_popup = PopupPanel.new()
	_popup.name = "LevelPopup"
	_popup.add_theme_stylebox_override("panel", UITheme.panel_style())
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_popup.add_child(root)
	_p_title = _make_label("", UITheme.FONT_EMPH, UITheme.COLOR_TEXT)
	root.add_child(_p_title)
	_p_unit = TextureRect.new()
	_p_unit.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_p_unit.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_p_unit.custom_minimum_size = Vector2(UITheme.SPX(110), UITheme.SPX(110))
	_p_unit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_p_unit)
	_p_victory = _popup_line(root)
	_p_defeat = _popup_line(root)
	_p_limit = _popup_line(root)
	# 挑战区：标题（复用 challenge.header）+ 行容器（打开弹窗时按存档实况重建）
	var ch_head := _make_label(_tr.plain("challenge.header"), UITheme.FONT_BODY, UITheme.COLOR_PRIMARY)
	root.add_child(ch_head)
	_p_challenges = VBoxContainer.new()
	_p_challenges.add_theme_constant_override("separation", 4)
	_p_challenges.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_p_challenges)
	_p_status = _popup_line(root)
	var btns := HBoxContainer.new()
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	btns.add_theme_constant_override("separation", 16)
	btns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(btns)
	_p_enter = Button.new()
	_p_enter.name = "EnterButton"
	var estyles := UITheme.primary_button_styles()
	for k: String in estyles:
		_p_enter.add_theme_stylebox_override(k, estyles[k])
	_p_enter.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	btns.add_child(_p_enter)
	var close_b := Button.new()
	close_b.text = _tr.plain("ui.level_select.popup.close")
	var cstyles := UITheme.secondary_button_styles()
	for k: String in cstyles:
		close_b.add_theme_stylebox_override(k, cstyles[k])
	close_b.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	close_b.pressed.connect(_popup.hide)
	btns.add_child(close_b)
	add_child(_popup)


func _popup_line(parent: Node) -> Label:
	var l := _make_label("", UITheme.FONT_BODY, UITheme.COLOR_TEXT_DIM)
	parent.add_child(l)
	return l


## 据点点击：填充弹窗（名称/立像/胜负条件/挑战实况/状态）并弹出；
## unlocked = 进入按钮使能；锁定关照常展示信息，进入按钮禁用并显示锁定文案
func _show_popup(node: Dictionary, unlocked: bool) -> void:
	var path := str(node.get("path", ""))
	var info := _level_info(path)
	_p_title.text = str(info.get("name", ""))
	var char_id := str(node.get("map_unit", ""))
	if char_id == "":
		char_id = str(info.get("unit_char", ""))
	var tex := _unit_texture(char_id)
	_p_unit.visible = tex != null
	_p_unit.texture = tex
	# 胜负条件（objectives v2 文案口径：objective.* key 经 TextDB 解析，旧档中文原样显示）
	var obj: Dictionary = info.get("objectives", {})
	_p_victory.text = _tr.plain("objective.card.victory", {"text": _resolve(str(obj.get("victory", "")))})
	_p_defeat.text = _tr.plain("objective.card.defeat", {"text": _resolve(str(obj.get("defeat", "")))})
	var limit := int(obj.get("turn_limit", 0))
	_p_limit.text = _tr.plain("objective.card.limit", {"limit": limit}) if limit > 0 \
		else _tr.plain("objective.card.no_limit")
	# 挑战实况（打开时重读存档：刚通关返回本界面也能看到新星）
	for child: Node in _p_challenges.get_children():
		child.queue_free()
	var stars: Dictionary = _saver.read_challenge_stars().get(path, {})
	for ch: Dictionary in (info.get("challenges", []) as Array):
		var desc := ChallengeEval.describe(ch, _tr)
		var done: bool = (stars as Dictionary).has(ch["id"])
		var l := _make_label(
			_tr.plain("challenge.line.done", {"text": desc}) if done \
				else _tr.plain("challenge.line.miss", {"text": desc}),
			UITheme.FONT_BODY,
			UITheme.COLOR_PRIMARY if done else UITheme.COLOR_TEXT_DIM)
		_p_challenges.add_child(l)
	if (info.get("challenges", []) as Array).is_empty():
		var none_l := _make_label(_tr.plain("ui.level_select.stars_none"),
			UITheme.FONT_BODY, UITheme.COLOR_TEXT_DIM)
		_p_challenges.add_child(none_l)
	# 状态行 + 进入按钮
	var is_cleared := (_saver.read_progress().get("cleared_levels", []) as Array).has(path)
	if unlocked:
		_p_status.text = _tr.plain("ui.level_select.cleared" if is_cleared else "ui.level_select.uncleared")
		_p_enter.text = _tr.plain("ui.level_select.popup.enter")
	else:
		_p_status.text = _tr.plain("ui.level_select.locked") + " · " + _tr.plain("ui.level_select.lock_hint")
		_p_enter.text = _tr.plain("ui.level_select.popup.locked_enter")
	_p_enter.disabled = not unlocked
	# 进入按钮绑本关路径：先清后绑（不同据点复用同一弹窗，bind 参数不可改）
	for sc: Dictionary in _p_enter.pressed.get_connections():
		_p_enter.pressed.disconnect(sc["callable"])
	_p_enter.pressed.connect(_on_enter.bind(path))
	_popup.popup_centered()


func _on_enter(path: String) -> void:
	Main.pending_level_path = path
	# 延迟一帧再换场景：按钮 pressed 事件仍在分派中，立即换场景会在事件尾段
	# 报 "!is_inside_tree()"（与读档两处同因）
	get_tree().change_scene_to_file.call_deferred(MAIN_SCENE)


## 目标文本解析：objective.* key → TextDB 文案；非 key（直存中文等）原样显示（同 objective_hud 口径）
func _resolve(value: String) -> String:
	if value.begins_with("objective.") and _tr.has(value):
		return _tr.plain(value)
	return value


# ---------------- GM 跳关面板（P 开关，临时调试工具） ----------------

## 右上角浮动面板：下拉全部战役关卡（campaign.json 顺序）+ 直接进入——
## 无视解锁状态（测试锁定关），走 pending_level_path 与正常进入同入口
func _build_gm_panel() -> void:
	_gm_panel = PanelContainer.new()
	_gm_panel.name = "GMJumpPanel"
	_gm_panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	_gm_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_gm_panel.offset_left = -UITheme.SPX(300)
	_gm_panel.offset_right = -UITheme.SPX(14)
	_gm_panel.offset_top = UITheme.SPX(14)
	_gm_panel.offset_bottom = UITheme.SPX(140)
	_gm_panel.visible = false
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_gm_panel.add_child(vbox)
	var title := _make_label("GM 跳关（P）· 无视解锁", UITheme.FONT_BODY, UITheme.COLOR_PRIMARY)
	vbox.add_child(title)
	_gm_option = OptionButton.new()
	_gm_paths.assign(_catalog.load_campaign())  # 无类型 Array → Array[String] 需显式转换
	for p: String in _gm_paths:
		_gm_option.add_item(p.get_file().get_basename())
	vbox.add_child(_gm_option)
	var jump := Button.new()
	jump.name = "GMJumpButton"
	jump.text = "直接进入选中关卡"
	var styles := UITheme.primary_button_styles()
	for k: String in styles:
		jump.add_theme_stylebox_override(k, styles[k])
	jump.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	jump.pressed.connect(_on_gm_jump)
	vbox.add_child(jump)
	add_child(_gm_panel)


func _on_gm_jump() -> void:
	if _gm_paths.is_empty() or _gm_option.selected < 0:
		return
	Main.pending_level_path = _gm_paths[_gm_option.selected]
	# 延迟一帧再换场景：按钮 pressed 事件仍在分派中，立即换场景会在事件尾段
	# 报 "!is_inside_tree()"（与读档两处同因）
	get_tree().change_scene_to_file.call_deferred(MAIN_SCENE)
