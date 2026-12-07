class_name InfoDrawer
extends Node
## 角色信息抽屉·左区（2026-11-03 改版）：身份区——头像大方框（框内左下角兵种/等级角签）
## + 名称/血条/MP条 3 横短槽（血条上方另挂护盾短条+数值小字，无独立槽位）+ 装备×3 可交互槽（图标/占位色块+物品名）。
## 底板归抽屉窗口根统一整合图，本区透明。槽位一律按整合图实测锚定（相对左区容器比例，
## 容器 = 窗口宽 0.0000~0.3291、整高）。血/MP 为简易填充条（无贴图外框，UITheme.make_bar）。
## 窗口开关/单位绑定/白框归属在 CharacterInfoWindow；本类只管左区内容填充（update_info_panel）。
## HUD 语义色 re-export 来源（COLOR_*），调用点零改动。

# 语义色（HUD 门面层 re-export 来源；与棋盘高亮同族）
const COLOR_BUFF := Color(0.35, 0.80, 0.35)
const COLOR_DEBUFF := Color(1.00, 0.45, 0.40)
const COLOR_SKILL := Color(0.85, 0.62, 0.20)
const COLOR_GRAY := Color(0.62, 0.65, 0.62)

# 槽位锚定表（相对左区容器；读自整合图像素 ÷ 有效画面 5412×1556）
const ANCHOR_PORTRAIT := Vector4(0.0714, 0.1060, 0.5655, 0.6877)     # 头像大方框
const ANCHOR_NAME := Vector4(0.5934, 0.1761, 0.9669, 0.2830)         # 短槽①：名称
const ANCHOR_BAR_HP := Vector4(0.5934, 0.3194, 0.9669, 0.4254)       # 短槽②：血条
const ANCHOR_BAR_MP := Vector4(0.5934, 0.4627, 0.9669, 0.5688)       # 短槽③：MP条
const ANCHOR_CLASS_LEVEL := Vector4(0.0920, 0.5750, 0.3210, 0.6650)  # 头像框内左下角签：兵种/Lv
const ANCHOR_EQUIP := [Vector4(0.2863, 0.7166, 0.4379, 0.9254),      # 装备预留槽×3
	Vector4(0.5008, 0.7166, 0.6524, 0.9254), Vector4(0.7153, 0.7166, 0.8669, 0.9254)]

var main: Main
var icon_db: IconDB

var info_panel: Control               # 左区根（透明，锚满 Region 容器）
var info_portrait: TextureRect        # 头像（正式图 → 程序空白兜底）
var info_name: Label                  # 短槽① 名称（队伍色）
var info_class: Label                 # 角签 兵种名
var info_level: Label                 # 角签 Lv.x（灰）
var info_status: Label                # 状态签（橙小字：己方已行动 / 敌方 AI 状态，MP 条下方空区）
var _hp_fill: ColorRect               # 短槽② 血条填充
var _hp_text: Label
var _mp_fill: ColorRect               # 短槽③ MP条填充
var _mp_text: Label
var _shield_row: Control              # 护盾条（短灰白条+上方数值，挂血条上方；shield>0 才显示）
var _shield_fill: ColorRect           # 护盾条填充（比例分母取 max_hp）
var _shield_text: Label               # 护盾数值（血/蓝条同款"当前/最大"格式，居中压条上方）
var _equip_slots: Array[Control] = []  # 装备×3 可交互槽（点击打开背包锁定该角色该槽）
var _equip_icons: Array[TextureRect] = []
var _equip_placeholders: Array[ColorRect] = []  # 图标未落盘时的稳定占位色块（同背包面板口径）
var _equip_names: Array[Label] = []             # 槽位内物品名（图标缺失时仍可辨认，非空白）
var _equip_unit: Unit = null


func build(section_parent: Control) -> void:
	info_panel = Control.new()
	info_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	section_parent.add_child(info_panel)

	# 头像：贴槽位，keep-aspect 居中（正式图 → 程序空白兜底）
	# 实测贴图超出框饰，锚定矩形四边各内收 10%（整体 80%，仍居中）
	info_portrait = TextureRect.new()
	var pa := ANCHOR_PORTRAIT
	_apply_anchor(info_portrait, Vector4(
		pa.x + (pa.z - pa.x) * 0.05,
		pa.y + (pa.w - pa.y) * 0.05,
		pa.z - (pa.z - pa.x) * 0.05,
		pa.w - (pa.w - pa.y) * 0.05))
	# 高度再下调 10px（上下各收 5px）；头像偏上，整体下移 10px
	info_portrait.offset_top += UITheme.SPX(15)
	info_portrait.offset_bottom += UITheme.SPX(5)
	info_portrait.material = UITheme.make_edge_fade_material()   # 系统层边缘处理：圆角 + 5% 羽化
	info_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	info_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	info_panel.add_child(info_portrait)

	# 短槽① 名称：图内槽做框，纯文字居中（小内缩防压框饰）；状态签已移至 MP 条下方空区
	var name_row := Control.new()
	_apply_anchor(name_row, ANCHOR_NAME)
	info_panel.add_child(name_row)
	info_name = Label.new()
	info_name.set_anchors_preset(Control.PRESET_FULL_RECT)
	info_name.anchor_left = 0.04
	info_name.anchor_right = 0.96
	info_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	info_name.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	info_name.add_theme_color_override("font_color", Color.WHITE)
	name_row.add_child(info_name)

	# 短槽②/③ 简易血/MP条：深底轨道 + 填充 + 数字；槽内小内缩防压框饰
	var hp_row := Control.new()
	_apply_anchor(hp_row, ANCHOR_BAR_HP)
	hp_row.offset_left = UITheme.SPX(8)
	hp_row.offset_top = UITheme.SPX(12)
	hp_row.offset_right = -UITheme.SPX(8)
	hp_row.offset_bottom = -UITheme.SPX(12)
	info_panel.add_child(hp_row)
	var hp_bar := UITheme.make_bar(Color(0.62, 0.14, 0.10))
	_hp_fill = hp_bar["fill"]
	_hp_text = hp_bar["text"]
	hp_row.add_child(hp_bar["panel"])
	var mp_row := Control.new()
	_apply_anchor(mp_row, ANCHOR_BAR_MP)
	mp_row.offset_left = UITheme.SPX(8)
	mp_row.offset_top = UITheme.SPX(12)
	mp_row.offset_right = -UITheme.SPX(8)
	mp_row.offset_bottom = -UITheme.SPX(12)
	info_panel.add_child(mp_row)
	var mp_bar := UITheme.make_bar(Color(0.13, 0.30, 0.58))
	_mp_fill = mp_bar["fill"]
	_mp_text = mp_bar["text"]
	mp_row.add_child(mp_bar["panel"])

	# 状态签（橙小字）：MP 条下方空区（右列 0.569~0.716 一段无槽位）——
	# 己方 = 已行动；敌方 = AI 状态（类型+剩余回合，非默认才显示，2026-11-28 改版）
	var status_row := Control.new()
	_apply_anchor(status_row, Vector4(0.5934, 0.5750, 0.9669, 0.7050))
	info_panel.add_child(status_row)
	info_status = Label.new()
	info_status.set_anchors_preset(Control.PRESET_FULL_RECT)
	info_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	info_status.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	info_status.add_theme_color_override("font_color", Color(1.0, 0.65, 0.25))
	info_status.visible = false
	status_row.add_child(info_status)

	# 护盾条：短灰白条，挂血条上方（槽位图血/MP 两槽之间无独立槽，不新增锚定）——
	# 数值按血/蓝条同款"当前/最大"读法（如 12/30），居中显示在条上方（条薄内嵌不下文字）；
	# 条+数字整体置于血条槽上缘之外，不压血条/血量数字；shield<=0 整行隐藏
	_shield_row = Control.new()
	_shield_row.anchor_left = 0.08
	_shield_row.anchor_top = 0.0
	_shield_row.anchor_right = 0.92
	_shield_row.anchor_bottom = 0.0
	_shield_row.offset_top = -UITheme.SPX(4)
	_shield_row.offset_bottom = 0
	hp_row.add_child(_shield_row)
	var shield_bg := ColorRect.new()
	shield_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	shield_bg.color = Color(0.06, 0.07, 0.07)
	shield_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shield_row.add_child(shield_bg)
	_shield_fill = ColorRect.new()
	_shield_fill.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shield_fill.anchor_right = 0.0
	_shield_fill.offset_left = UITheme.SPX(1)
	_shield_fill.offset_top = UITheme.SPX(1)
	_shield_fill.offset_right = -UITheme.SPX(1)
	_shield_fill.offset_bottom = -UITheme.SPX(1)
	_shield_fill.color = Color(0.80, 0.84, 0.88)
	_shield_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shield_row.add_child(_shield_fill)
	# 数值小字：血/蓝条同款"当前/最大"格式 + FONT_NOTE 字号，居中压在护盾条上方
	_shield_text = Label.new()
	_shield_text.anchor_left = 0.0
	_shield_text.anchor_top = 0.0
	_shield_text.anchor_right = 1.0
	_shield_text.anchor_bottom = 0.0
	_shield_text.offset_top = -26
	_shield_text.offset_bottom = -2
	_shield_text.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	_shield_text.add_theme_color_override("font_color", Color(0.82, 0.86, 0.90))
	_shield_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_shield_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_shield_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shield_row.add_child(_shield_text)
	_shield_row.visible = false

	# 头像框内左下角签：兵种 / Lv.x（程序暗底签，压头像任何底色可读）
	var plate := PanelContainer.new()
	_apply_anchor(plate, ANCHOR_CLASS_LEVEL)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_theme_stylebox_override("panel", UITheme.name_plate_style())
	info_panel.add_child(plate)
	var plate_v := VBoxContainer.new()
	plate_v.set_anchors_preset(Control.PRESET_FULL_RECT)
	plate_v.add_theme_constant_override("separation", 0)
	plate.add_child(plate_v)
	var sp_top := Control.new()
	sp_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	plate_v.add_child(sp_top)
	info_class = _plate_label()
	plate_v.add_child(info_class)
	info_level = _plate_label()
	info_level.add_theme_color_override("font_color", COLOR_GRAY)
	plate_v.add_child(info_level)
	var sp_bottom := Control.new()
	sp_bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	plate_v.add_child(sp_bottom)

	# 装备×3：图内槽框即底图，这里叠可交互控件（图标绑定 + 悬停 tooltip + 点击换装）
	# 图标未落盘时走稳定占位色块 + 物品名（同 BackpackPanel._make_slot 口径），空槽只留底图框饰
	_equip_slots.clear()
	_equip_icons.clear()
	_equip_placeholders.clear()
	_equip_names.clear()
	for i in range(ANCHOR_EQUIP.size()):
		var wrap := Control.new()
		_apply_anchor(wrap, ANCHOR_EQUIP[i])
		wrap.mouse_filter = Control.MOUSE_FILTER_STOP
		var ph := ColorRect.new()
		ph.set_anchors_preset(Control.PRESET_FULL_RECT)
		ph.offset_left = UITheme.SPX(16)
		ph.offset_right = -UITheme.SPX(16)
		ph.offset_top = UITheme.SPX(20)
		ph.offset_bottom = -UITheme.SPX(30)
		ph.modulate.a = 0.55
		ph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ph.visible = false
		wrap.add_child(ph)
		var icon := TextureRect.new()
		icon.set_anchors_preset(Control.PRESET_FULL_RECT)
		icon.offset_left = UITheme.SPX(8)
		icon.offset_right = -UITheme.SPX(8)
		icon.offset_top = UITheme.SPX(8)
		icon.offset_bottom = -UITheme.SPX(8)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wrap.add_child(icon)
		var name_label := Label.new()
		name_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		name_label.offset_top = -UITheme.SPX(30)
		name_label.offset_bottom = -UITheme.SPX(4)
		name_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		name_label.add_theme_color_override("font_color", Color(0.93, 0.90, 0.78))
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.clip_text = true
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		name_label.visible = false
		wrap.add_child(name_label)
		# 关卡内装备槽只读：tooltip 展示当前物品；装配入口只在启动主菜单（用户裁定 2026-12-07）
		info_panel.add_child(wrap)
		_equip_slots.append(wrap)
		_equip_icons.append(icon)
		_equip_placeholders.append(ph)
		_equip_names.append(name_label)


## 左区内容填充：头像 + 名称/兵种/等级 + 血/MP（抽屉可见性由 CharacterInfoWindow 统一管理）
func update_info_panel(u: Unit) -> void:
	if u == null or not is_instance_valid(u) or info_panel == null:
		return
	# 头像：角色档案 portrait 优先 → 兵种贴图基名 → 单位名（正式图 → 程序空白暗底），经 icon_db 同口径
	var pid := u.portrait
	if pid == "":
		pid = u.sprite_id if u.sprite_id != "" else u.unit_name
	var ptex: Texture2D = icon_db.get_portrait(pid) if icon_db != null else null
	if ptex != null:
		info_portrait.texture = ptex
		info_portrait.modulate = Color.WHITE
	else:
		var img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.10, 0.12, 0.10))
		info_portrait.texture = ImageTexture.create_from_image(img)
		info_portrait.modulate = Color(0.5, 0.5, 0.5)
	var tr := main.text_db
	# 名称（队伍色）
	info_name.text = u.unit_name
	var team_color := UITheme.COLOR_TEAM_PLAYER if u.team == main.TEAM_PLAYER else UITheme.COLOR_TEAM_ENEMY
	info_name.add_theme_color_override("font_color", team_color)
	# 角签：兵种 + Lv.x（无兵种名时回退队伍名）
	var team_name := tr.plain("drawer.team.player") if u.team == main.TEAM_PLAYER else tr.plain("drawer.team.enemy")
	info_class.text = u.cls_name if u.cls_name != "" else team_name
	info_level.text = "Lv.%d" % u.level if u.cls_name != "" else ""
	_fit_plate_text(info_class)
	# 短槽②/③ 血/MP：比例 + 数字；无蓝单位显示"—"
	_hp_fill.anchor_right = clampf(float(u.hp) / max(1, u.max_hp), 0.0, 1.0)
	_hp_text.text = "%d/%d" % [u.hp, u.max_hp]
	if u.max_mp > 0:
		_mp_fill.anchor_right = clampf(float(u.mp) / max(1, u.max_mp), 0.0, 1.0)
		_mp_text.text = "%d/%d" % [u.mp, u.max_mp]  # 2026-11-15：回合恢复信息移入中区"法力恢复"槽，此处只留当前/最大
	else:
		_mp_fill.anchor_right = 0.0
		_mp_text.text = "—"
	# 护盾条：灰白短条挂血条上方（不压血量数字）；数值同血/蓝条"当前/最大"格式压条上方；
	# 比例分母取 max_hp（护盾封顶 = 气血上限 100%）
	if u.shield > 0:
		_shield_row.visible = true
		_shield_fill.anchor_right = clampf(float(u.shield) / max(1, u.max_hp), 0.0, 1.0)
		_shield_text.text = "%d/%d" % [u.shield, u.max_hp]
	else:
		_shield_row.visible = false
	# 状态签（MP 条下方空区，橙小字）：己方 = 已行动；敌方 = AI 状态（类型+剩余回合，非默认才显示，2026-11-28 改版）
	if u.team == main.TEAM_PLAYER:
		info_status.visible = u.moved
		info_status.text = tr.plain("drawer.status.acted")
	else:
		var ai_label := _ai_label(u, tr)
		info_status.visible = ai_label != ""
		info_status.text = ai_label
	_refresh_equip_slots(u, tr)


## 装备槽填充：uid → 背包实例 → IconDB 统一图标出口；空槽保留图内框饰不画额外装饰
func _refresh_equip_slots(u: Unit, tr: TextDB) -> void:
	_equip_unit = u
	for i in range(_equip_slots.size()):
		var icon := _equip_icons[i]
		var wrap := _equip_slots[i]
		var ph := _equip_placeholders[i]
		var name_label := _equip_names[i]
		var uid: Variant = u.equipped[i] if i < u.equipped.size() and u.equipped[i] != null else null
		var item := main.inventory.resolve(uid) if main.inventory != null and uid != null else {}
		if item.is_empty():
			icon.texture = null
			ph.visible = false
			name_label.visible = false
			wrap.tooltip_text = tr.plain("ui.equip.slot.empty")
			continue
		var tex: Texture2D = null
		if icon_db != null:
			tex = icon_db.get_configured("items", str(item.get("icon_id", "")), str(item.get("id", "")))
		icon.texture = tex
		ph.visible = tex == null and icon_db != null
		if ph.visible:
			ph.color = icon_db.placeholder_color("items", str(item.get("id", "")))
		name_label.text = str(item.get("name", ""))
		name_label.visible = true
		wrap.tooltip_text = tr.plain("ui.equip.slot.tip", {
			"name": str(item.get("name", "")), "desc": str(item.get("desc", ""))
		})


# ---------------- 内部构建 ----------------

## 敌方单位 AI 类型签（与 tile_tip._ai_label 同口径）：玩家/default/未知类型 → 空串；
## 有回合数附剩余全局回合（与 ai_controller 到期判定同源：start+turns-turn_no）
func _ai_label(u: Unit, tr: TextDB) -> String:
	var key := "ai.type.%s" % u.ai_type
	if u.ai_type == "" or u.ai_type == "default" or not tr.has(key):
		return ""
	var tname := tr.plain(key)
	if u.ai_turns > 0 and main.game_manager != null:
		var remain: int = maxi(0, u.ai_start_turn + u.ai_turns - main.game_manager.turn_no)
		return tr.plain("ai.line_turns", {"type": tname, "n": remain})
	return tr.plain("ai.line", {"type": tname})


## 角签文字行：居中 20px 亮字 + clip 兜底（缩字号由 _fit_plate_text 负责）
func _plate_label() -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.clip_text = true
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", Color(0.92, 0.94, 0.92))
	return l


## 角签兵种名缩字（E17 同口径）：布局一帧后按实际宽测量，缩到 min_size 为止
func _fit_plate_text(l: Label, min_size := 14) -> void:
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	var fn := func() -> void:
		if not l.is_inside_tree():
			return
		await l.get_tree().process_frame
		if not is_instance_valid(l):
			return
		var size: int = l.get_theme_font_size("font_size")
		var font: Font = l.get_theme_font("font")
		while size > min_size and font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > l.size.x:
			size -= 1
		if size != l.get_theme_font_size("font_size"):
			l.add_theme_font_size_override("font_size", size)
	if l.is_inside_tree():
		fn.call()
	else:
		l.tree_entered.connect(fn, CONNECT_ONE_SHOT)


## 统一锚定工具：Vector4(l, t, r, b) → 四锚点（值均为相对父容器的比例）
static func _apply_anchor(c: Control, a: Vector4) -> void:
	c.anchor_left = a.x
	c.anchor_top = a.y
	c.anchor_right = a.z
	c.anchor_bottom = a.w
	c.offset_left = 0.0
	c.offset_top = 0.0
	c.offset_right = 0.0
	c.offset_bottom = 0.0
