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
## 发布口径（2026-12-04）：调试功能默认锁定（static Main.debug_unlocked）——锁定态不建面板、
## P 键不响应；Ctrl+P 解锁（补建面板的惰性出口）时给文字提示，与战斗内同一开关状态。
##
## 进入战斗：弹窗「进入关卡」→ Main.pending_level_path = 路径 → 换场景进 main.tscn
##（main._ready 消费该标志，与 GM 面板选关同入口）；调试覆盖仅 LEVEL_PATH 代码常量——
## 非空时跳过本界面直接开战（开发/截图链路不折）。GM 默认启动关绕路已退役：
## 启动恒进选关（gm_debug.json 残留设置只对"编辑器直跑 main.tscn"的兜底选关生效）。
##
## 背包装配入口（2026-12-08）：战役级玩法放在本界面（左下角，与「主菜单」并排）——
## 选目标角色 + 三槽装配，写 progress.inventory；进关后单位生成时一次性应用。
## 启动菜单只负责会话入口，战斗场景装备槽只读展示，均不提供装配入口。

const MAIN_SCENE := "res://scenes/main.tscn"
const START_SCENE := "res://scenes/start_screen.tscn"  # 返回主菜单（启动界面，2026-12-04）
const MAP_PATH := "res://assets/maps/ChinaMap.jpg"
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

# 背包装配（战役级持久数据）：与战斗共用 InventorySystem 实现，各自注入 saver；面板只读状态、派发输入
var _inventory: InventorySystem
var _backpack: BackpackPanel
var _ui_layer: CanvasLayer
var _bag_hint: Label
var _bag_target := ""
var _bag_slot := -1
var _bag_char_ids: Array[String] = []

# GM 跳关面板（P 开关；_build_gm_panel 装配；发布锁定态不建——Ctrl+P 解锁时惰性补建）
var _gm_panel: PanelContainer
var _gm_option: OptionButton
var _gm_paths: Array[String] = []
var _toast_label: Label = null  # 调试开关文字提示（底部居中浮现 2s 淡出）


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


## 键盘：Ctrl+P = 调试功能开关（与战斗内同一 static 状态，给文字提示）；
## P = GM 跳关面板开关（仅调试解锁后响应；LEVEL_PATH 覆盖/锁定态面板未建，忽略）
func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed and not event.echo:
		if _backpack != null and _backpack.panel != null and _backpack.panel.visible:
			_backpack.close_panel()
			_hide_bag_hint()
		return
	if event is InputEventKey and event.keycode == KEY_P and event.pressed and not event.echo:
		if event.ctrl_pressed:
			_toggle_debug_unlocked()
		elif Main.debug_unlocked and _gm_panel != null:
			_gm_panel.visible = not _gm_panel.visible


## Ctrl+P 调试开关：解锁 = 面板未建时惰性补建（锁定态启动不建）+ 文字提示；
## 锁定 = 收起面板。状态写 static Main.debug_unlocked，进战斗后与 GM 面板/俯瞰同一口径
func _toggle_debug_unlocked() -> void:
	Main.debug_unlocked = not Main.debug_unlocked
	if Main.debug_unlocked:
		if _gm_panel == null:
			_build_gm_panel()  # 保持隐藏，P 键再开关
		_toast(_tr.plain("ui.debug.hint.on"))
	else:
		if _gm_panel != null:
			_gm_panel.visible = false
		_toast(_tr.plain("ui.debug.hint.off"))


## 调试开关文字提示：底部居中浮现，停留 2s 后 0.5s 淡出
func _toast(text: String) -> void:
	if _toast_label == null:
		_toast_label = _make_label("", UITheme.FONT_BODY, UITheme.COLOR_TEXT)
		_toast_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		_toast_label.offset_top = -UITheme.SPX(96)
		_toast_label.offset_bottom = -UITheme.SPX(56)
		_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_toast_label)
	_toast_label.text = text
	_toast_label.visible = true
	_toast_label.modulate.a = 1.0
	var tw := create_tween()
	tw.tween_interval(2.0)
	tw.tween_property(_toast_label, "modulate:a", 0.0, 0.5)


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
	if Main.debug_unlocked:
		_build_gm_panel()  # 调试锁定态不建面板（发布口径），Ctrl+P 解锁时惰性补建
	_build_back_button()
	_build_backpack()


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
			if AssetProbe.asset_exists(p) and ResourceLoader.exists(p):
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


# ---------------- 返回主菜单（2026-12-04 启动界面批次） ----------------

## 左下角小按钮回启动主菜单（与战斗内「返回选关」同因延迟一帧换场景）；
## 位置避位：顶部中央是标题、右上 GM 面板、左上章节名，左下角是唯一空角
func _build_back_button() -> void:
	# 左下角唯一空角：「主菜单 / 背包」并排（背包装配 = 战役级整备，与据点选择同层）
	var row := HBoxContainer.new()
	row.name = "BottomLeftButtons"
	row.add_theme_constant_override("separation", UITheme.SPX(8))
	row.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	row.offset_left = UITheme.SPX(14)
	row.offset_top = -UITheme.SPX(60)
	row.offset_bottom = -UITheme.SPX(14)
	add_child(row)
	var styles := UITheme.secondary_button_styles()
	var b := _bottom_button("BackToMenuButton", _tr.plain("ui.level_select.back_menu"), styles)
	b.pressed.connect(func() -> void:
		get_tree().change_scene_to_file.call_deferred(START_SCENE))
	row.add_child(b)
	var bag_b := _bottom_button("BagButton", _tr.plain("ui.level_select.bag"), styles)
	bag_b.pressed.connect(_on_bag_pressed)
	row.add_child(bag_b)


func _bottom_button(button_name: String, text: String, styles: Dictionary) -> Button:
	var b := Button.new()
	b.name = button_name
	b.text = text
	b.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	for k: String in styles:
		b.add_theme_stylebox_override(k, styles[k])
	UITheme.light_button_font(b)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b


# ---------------- 背包装配（战役层唯一入口） ----------------

## 规则实现仍只有一份：本界面与战斗各自注入 SaveSystem，不复制 InventorySystem 逻辑
func _build_backpack() -> void:
	_inventory = InventorySystem.new()
	_inventory.saver = _saver
	_inventory.catalog = _catalog
	add_child(_inventory)
	_inventory.load()
	_ui_layer = CanvasLayer.new()
	add_child(_ui_layer)
	_backpack = BackpackPanel.new()
	_backpack.tr = _tr
	_backpack.icon_db = _icon_db
	add_child(_backpack)
	_backpack.build(_ui_layer)
	_bag_hint = _make_label("", UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
	_bag_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_bag_hint.offset_left = -UITheme.SPX(360)
	_bag_hint.offset_right = UITheme.SPX(360)
	_bag_hint.offset_top = -UITheme.SPX(126)
	_bag_hint.offset_bottom = -UITheme.SPX(88)
	_bag_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bag_hint.visible = false
	_ui_layer.add_child(_bag_hint)


func _on_bag_pressed() -> void:
	if _bag_target == "":
		_bag_target = _player_char_ids()[0] if not _player_char_ids().is_empty() else ""
	_bag_slot = -1
	_open_bag()


func _player_char_ids() -> Array[String]:
	var out: Array[String] = []
	for cid: Variant in _chars:
		var id := str(cid)
		var def: Dictionary = _chars[cid]
		if id.begins_with("chr_") and str(def.get("team_default", "enemy")) != "enemy":
			out.append(id)
	return out


func _open_bag() -> void:
	if _backpack == null or _inventory == null:
		return
	var chars: Array = []
	_bag_char_ids = _player_char_ids()
	for id: String in _bag_char_ids:
		chars.append({"id": id, "name": str(_chars.get(id, {}).get("name", id))})
	if _bag_target == "":
		_bag_target = _bag_char_ids[0] if not _bag_char_ids.is_empty() else ""
	var names: Array = []
	for uid: Variant in _inventory.get_loadout(_bag_target):
		names.append(str(_inventory.resolve(uid).get("name", "")))
	var data := _inventory.build_panel_data("all", _bag_target, _bag_slot)
	data["character_name"] = str(_chars.get(_bag_target, {}).get("name", _bag_target))
	data["characters"] = chars
	data["slot_names"] = names
	data["on_pick"] = Callable(self, "_on_bag_pick")
	data["on_target"] = Callable(self, "_on_bag_target")
	data["on_slot"] = Callable(self, "_on_bag_slot")
	_backpack.open(data)
	_show_bag_hint("ui.inventory.level.hint")


func _on_bag_target(cid: String) -> void:
	_bag_target = cid
	_bag_slot = -1
	_open_bag.call_deferred()  # item_selected 信号里重建控件不安全，延迟一帧


func _on_bag_slot(slot: int) -> void:
	_bag_slot = slot
	_open_bag.call_deferred()


## 点物品：写入 progress.inventory；下一场战斗生成单位时一次性应用，关卡内不再重算
func _on_bag_pick(item: Dictionary) -> void:
	if _bag_target == "" or _inventory == null:
		_show_bag_hint("ui.inventory.err.no_target")
		return
	var uid := int(item.get("uid", -1))
	var slot := _bag_slot
	if slot < 0:
		var slots := _inventory.get_loadout(_bag_target)
		for i in range(slots.size()):
			if slots[i] == null:
				slot = i
				break
		if slot < 0:
			slot = 0
	var check := _inventory.can_equip(_bag_target, slot, uid)
	if not bool(check["ok"]):
		_show_bag_hint("ui.inventory.err.equipped", {"reason": _tr.plain(str(check["reason"]))})
		return
	if not _inventory.equip(_bag_target, slot, uid):
		return
	_bag_slot = slot
	_open_bag()
	_show_bag_hint("ui.inventory.hint.equipped", {"name": str(item.get("name", ""))})


func _show_bag_hint(key: String, params := {}) -> void:
	if _bag_hint == null:
		return
	_bag_hint.text = _tr.plain(key, params)
	_bag_hint.visible = true


func _hide_bag_hint() -> void:
	if _bag_hint != null:
		_bag_hint.visible = false
