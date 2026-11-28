class_name SkillPanel
extends Node
## 角色信息抽屉·右区（2026-11-08 frame 定版）：技能/被动改为 minimap_frame 圆形图标阵——
## frame 整图作单元背景（圆形内区放图标，MP 消耗作名称正上方横贯缎带角标，下铭牌写名称），主动 4 列 × 最多 2 行、
## 被动同款 frame 小一码横排（数据源 = u.passives 被动技能容器，2026-11-21 天赋/被动分归属：
## 天赋=单位固有只读归中区圆环，被动技能=后天获得可增删归本行，定义同库 talents.json 见 _collect_unit_passives）——单元尺寸 2026-11-20 起整体放大 1.3×
## （主动 140/被动 120，右区净宽 587.6 px：4 列主动 584 / 4 个被动 504 恰好容纳；1.5× 实机过大已回调）；
## 效果/描述收进悬停二级信息卡（TitledTip），
## 冷却中图标置灰 + frame 右上角「CDn」角标。Buff 信息栏已迁入中区底槽（CharacterStatusPanel）。
## 底板归抽屉窗口根统一整合图，本区透明；窗口开关/单位绑定在 CharacterInfoWindow。
## 布局 2026-11-21 分区域改造（用户反馈：无主动技能时被动行随之上移超框）：
## 主动/被动拆成两个独立锚点区——主动区顶锚定（高 234）、被动区底锚定（高 97），互不影响；
## 节标题由横向文字简化为竖排条「主动」「被动」（texts.json skill.section.*，CJK 逐字换行成竖排），
## 放在右区左侧留白条带内（RAIL_X/RAIL_W），不占技能阵净宽；调技能显示位置只动 INSET 与各 AREA 偏移。
## 构建：skill = SkillPanel.new(); skill.main = main; skill.icon_db = icon_db
##       skill.build(parent)；skill.open_unit(u) / close_panel()

var main: Main
var icon_db: IconDB

# 右区留白内边距（显示像素；右区木面无槽位，内容离框边距）
# 右边距 30→26：4 列 × 140 + 3×8 = 584 ≤ 587.6（净宽 651.6−38−26）恰好容纳；下边距 22 收纵向预算
const INSET := Vector4(38, 64, 26, 22)   # 左 上 右 下
# 技能单元（minimap_frame 原图 822×662，圆/铭牌相对位置实测自原图像素）
# 2026-11-20 整体放大 1.3×（108→140 / 92→120，字号同步；1.5× 实机过大回调）
const CELL_W := 140                       # frame 显示宽（1080p px）
const CELL_H := 113                       # = CELL_W × 662/822（保持原图比例）
const CELL_GAP := 8                       # 网格间距（1.3× 后 4 列只能容 8 px 缝）
const GRID_COLS := 4                      # 主动技能列数（2 行覆盖最大 8 个，溢出「+N」）
const PASSIVE_W := 120                    # 被动 frame 显示宽（小一码）
const PASSIVE_MAX := 4                    # 被动最多直显个数（4 × 120 + 3×8 = 504 ≤ 587.6），溢出「+N」
const FONT_PLATE := 22                    # 铭牌字号（仅名称；MP 已迁名称正上方角标）
const FONT_PLATE_MIN := 16                # 铭牌自动缩字下限（超长名称兜底）
# 铭牌区下移（原 0.78 起）：圆区底缘(~0.73)与铭牌之间只有 ~5px 缝隙放不下 MP 角标，
# 铭牌压到 frame 底缘 Wood 区，腾出 0.73→0.85 一段给 MP 缎带角标横贯（图标底缘与铭牌之间）
const PLATE_ZONE := Vector2(0.85, 1.0)   # 铭牌文字区（相对单元高；区内垂直居中）
const PLATE_WIDTH := 0.78                 # 铭牌可用宽（相对单元宽，铭牌内沿实测 0.75）
const CIRCLE_C := Vector2(0.5, 0.409)     # 圆形内区圆心（x 相对宽 / y 相对高，实测 411,271÷822,662）
const CIRCLE_R := 0.298                   # 圆形内区半径（相对单元宽）
const CIRCLE_FILL := 0.88                 # 图标直径 = 内径 × CIRCLE_FILL
const FONT_CD := 17                       # CD 角标字号（frame 右上角）
const FONT_MP := 13                       # MP 缎带角标字号（名称正上方，横贯图标底缘）
const ACTIVE_H := CELL_H * 2 + CELL_GAP   # 主动区高（2 行技能阵）
const PASSIVE_H := 97                     # 被动区高（= PASSIVE_W × 662/822 四舍五入，同单元骨架算法）
const RAIL_X := 4                         # 竖排区标题条左缘（放右区左侧留白条带内，不占技能阵宽度）
const RAIL_W := 20                        # 竖排区标题条宽（CJK 逐字换行成一列）
const MP_BADGE_PAD := 4                   # MP 角标纵向内边距（总高 = FONT_MP + 2×PAD）
const COLOR_MP := Color(0.55, 0.72, 1.0)  # MP 亮蓝
const COLOR_NAME := Color(0.96, 0.91, 0.78)
const COLOR_HEAD := Color(0.95, 0.90, 0.70)

static var _frame_tex_cache: Dictionary = {}       # w -> frame 缩放缓存（主动/被动两档宽度）
static var _circle_tex_cache: Dictionary = {}    # "path@size" -> 圆形裁剪后的 Texture2D

var panel: Control
var _active_rail: PanelContainer
var _active_grid: GridContainer
var _active_empty: Label
var _passive_rail: PanelContainer
var _passive_box: HBoxContainer
var _passive_empty: Label
var _pinned: Control = null   # 当前钉住二级信息卡的单元（点击二态切换）


func build(parent: Control) -> void:
	panel = Control.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.visible = false
	parent.add_child(panel)

	# 根容器不排版，子控件全部按锚点自理——主动/被动两区由此彻底解耦：
	# 主动区顶锚定、被动区底锚定，无主动技能时被动区不再随之上移超框（2026-11-21 分区域改造）
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.add_child(root)

	# 主动区：顶锚定（高 = 2 行技能阵 234）；无主动时本区只剩留白，被动区位置不受影响
	_active_rail = _mk_rail(main.text_db.plain("drawer.skill.section.active"))
	_active_rail.anchor_top = 0.0
	_active_rail.anchor_bottom = 0.0
	_active_rail.offset_left = RAIL_X
	_active_rail.offset_right = RAIL_X + RAIL_W
	_active_rail.offset_top = INSET.y
	_active_rail.offset_bottom = INSET.y + ACTIVE_H
	root.add_child(_active_rail)

	_active_grid = GridContainer.new()
	_active_grid.columns = GRID_COLS
	_active_grid.add_theme_constant_override("h_separation", CELL_GAP)
	_active_grid.add_theme_constant_override("v_separation", CELL_GAP)
	_active_grid.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_active_grid.offset_left = INSET.x
	_active_grid.offset_top = INSET.y
	_active_grid.offset_right = -INSET.z
	_active_grid.offset_bottom = INSET.y + ACTIVE_H
	root.add_child(_active_grid)

	_active_empty = _mk_label("", UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
	_active_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_active_empty.clip_contents = false
	_active_empty.offset_left = INSET.x
	_active_empty.offset_right = INSET.x + UITheme.SPX(220)
	_active_empty.offset_top = INSET.y
	_active_empty.offset_bottom = INSET.y + ACTIVE_H
	root.add_child(_active_empty)

	# 被动区：底锚定（高 = 1 行被动阵 97），与主动区间距由 DRAWER_H 自然留出
	_passive_rail = _mk_rail(main.text_db.plain("drawer.skill.section.passive"))
	_passive_rail.anchor_top = 1.0
	_passive_rail.anchor_bottom = 1.0
	_passive_rail.offset_left = RAIL_X
	_passive_rail.offset_right = RAIL_X + RAIL_W
	_passive_rail.offset_top = -(INSET.w + PASSIVE_H)
	_passive_rail.offset_bottom = -INSET.w
	root.add_child(_passive_rail)

	_passive_box = HBoxContainer.new()
	_passive_box.add_theme_constant_override("separation", CELL_GAP)
	_passive_box.anchor_top = 1.0
	_passive_box.anchor_bottom = 1.0
	_passive_box.offset_left = INSET.x
	_passive_box.offset_top = -(INSET.w + PASSIVE_H)
	_passive_box.offset_right = -INSET.z
	_passive_box.offset_bottom = -INSET.w
	root.add_child(_passive_box)

	_passive_empty = _mk_label("", UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
	_passive_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_passive_empty.clip_contents = false
	_passive_empty.anchor_top = 1.0
	_passive_empty.anchor_bottom = 1.0
	_passive_empty.offset_left = INSET.x
	_passive_empty.offset_right = INSET.x + UITheme.SPX(220)
	_passive_empty.offset_top = -(INSET.w + PASSIVE_H)
	_passive_empty.offset_bottom = -INSET.w
	root.add_child(_passive_empty)


## 单位技能信息填充（主动 frame 阵 + 被动 frame 行，全量重建不缓存）
func open_unit(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	_pinned = null   # 重建前清钉住态（旧单元即将释放）
	var tr := main.text_db
	# 主动技能：frame 单元阵（图标 + 铭牌名称/MP；冷却置灰 + 右上角 CD 角标）
	for child in _active_grid.get_children():
		child.queue_free()
	var actives: Array = []
	for sid: Variant in u.skills:
		if not main.skill_defs.has(sid):
			continue
		# 被动已不在技能库（2026-11-20 数值重构：skills 58→13 全 active，旧 3 个 passive 技能下线、
		# 被动效果整体迁入 talents.json）——u.skills 一律按主动渲染，被动行走 u.talents（下方被动段）
		actives.append(str(sid))
	var overflow := 0
	if actives.size() > GRID_COLS * 2:
		overflow = actives.size() - GRID_COLS * 2
	var hidden_actives: Array = actives.slice(GRID_COLS * 2) if overflow > 0 else []
	if overflow > 0:
		actives = actives.slice(0, GRID_COLS * 2)
	for sid: Variant in actives:
		_active_grid.add_child(_make_skill_cell(u, str(sid), CELL_W))
	if overflow > 0:
		var hidden_names: Array = []
		for sid: Variant in hidden_actives:
			hidden_names.append(str(main.skill_defs.get(str(sid), {}).get("name", sid)))
		_active_grid.add_child(_make_more_cell(tr.plain("drawer.skill.more", {"n": overflow}),
			CELL_W, tr.plain("drawer.skill.section.active"), hidden_names))
	_active_empty.text = tr.plain("drawer.prefix.active_none") if actives.is_empty() else ""
	_active_empty.visible = actives.is_empty()

	# 被动 = 单位被动技能（u.passives → talent_defs；2026-11-21 天赋/被动分归属：天赋归中区圆环，
	# 本行只收被动技能；同一数据口径：AbilityConfig.effective 生效 + rank 罗马后缀 + {key} 参数填充）
	for child in _passive_box.get_children():
		child.queue_free()
	var passives: Array = _collect_unit_passives(u)
	var p_overflow := 0
	if passives.size() > PASSIVE_MAX:
		p_overflow = passives.size() - PASSIVE_MAX
	var hidden_passives: Array = passives.slice(PASSIVE_MAX) if p_overflow > 0 else []
	if p_overflow > 0:
		passives = passives.slice(0, PASSIVE_MAX)
	for t: Dictionary in passives:
		var tname := str(t.get("name", ""))
		var cell := _make_frame_cell(tname, IconDB.CATEGORY_TALENTS, str(t.get("id", "")),
			PASSIVE_W, 0, 0, str(t.get("icon", "")))
		_bind_cell_interact(cell, tname, [tname,
			{"text": RichText.to_bbcode(str(t.get("desc", ""))), "rich": true}])
		_passive_box.add_child(cell)
	if p_overflow > 0:
		var hidden_pnames: Array = []
		for t: Dictionary in hidden_passives:
			hidden_pnames.append(str(t.get("name", "")))
		var more := _make_more_cell(tr.plain("drawer.skill.more", {"n": p_overflow}), PASSIVE_W,
			tr.plain("drawer.skill.section.passive"), hidden_pnames)
		_passive_box.add_child(more)
	_passive_empty.text = tr.plain("drawer.prefix.passive_none") if passives.is_empty() else ""
	_passive_empty.visible = passives.is_empty()

	panel.visible = true


## 收起（与左区/中区 close_panel 同口径；HUD 隐藏信息栏时统一调用）
func close_panel() -> void:
	if _pinned != null and _tip_layer() != null:
		_tip_layer().hide_tip()
	_pinned = null
	if panel != null:
		panel.visible = false


# ---------------- 技能单元（minimap_frame 背景） ----------------

## 主动技能单元：frame + 圆形图标 + 铭牌（名称 + MP）+ 冷却态；悬停二级信息卡
func _make_skill_cell(u: Unit, sid: String, w: int) -> Control:
	var sdef: Dictionary = main.skill_defs[sid]
	var sname := str(sdef.get("name", sid))
	var mp: int = int(sdef.get("params", {}).get("mp_cost", 0))
	var cd_base: int = int(sdef.get("params", {}).get("cooldown", 0))
	# 角标/置灰只看运行时剩余冷却；基础冷却时长进悬停信息卡
	var cd: int = int(u.cooldowns.get(sid, 0))
	var cell := _make_frame_cell(sname, IconDB.CATEGORY_SKILLS, sid, w, mp, cd,
		str(sdef.get("icon", "")))
	# 悬停二级信息卡：资源行（MP/冷却）+ 伤害类型行（物理/法术）+ 描述（富文本）
	var tr := main.text_db
	var lines: Array = []
	if cd_base > 0:
		lines.append(tr.plain("drawer.skill.tip.resource", {"mp": mp, "cd": cd_base}))
	else:
		lines.append(tr.plain("drawer.skill.tip.resource_mp", {"mp": mp}))
	var dt := main.executor.damage_type_of(sdef) if main.executor != null else ""
	if dt != "":
		lines.append(tr.plain("drawer.skill.tip.dmg_type." + dt))
	lines.append({"text": AbilityDesc.format(str(sdef.get("description", "")), u), "rich": true})
	_bind_cell_interact(cell, sname, lines)
	return cell


## frame 单元骨架：背景图 + 圆形图标（无图圆形占位）+ 铭牌 + CD 角标（cd>0 时）
func _make_frame_cell(display_name: String, category: String, icon_id: String,
		w: int, mp: int, cd: int, icon_value := "") -> Control:
	var h := int(round(w * 662.0 / 822.0))
	var cell := Control.new()
	cell.custom_minimum_size = Vector2(w, h)
	cell.mouse_filter = Control.MOUSE_FILTER_STOP   # 整格接收悬停

	var bg := TextureRect.new()
	bg.texture = _frame_texture(w)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE   # 装饰层不透事件，整格悬停归 cell
	cell.add_child(bg)

	# 圆形图标区（直径按 CIRCLE_FILL 收缩留边；无图 = 圆形暗底 + 首字）
	var d := int(w * CIRCLE_R * 2 * CIRCLE_FILL)
	var icon_tex: Texture2D = icon_db.get_configured(category, icon_value, icon_id) 		if icon_db != null else null
	var cx := w * CIRCLE_C.x - d / 2.0
	var cy := h * CIRCLE_C.y - d / 2.0   # 圆心 y 相对单元高（0.409×h），勿用宽
	if icon_tex != null:
		var icon := TextureRect.new()
		icon.texture = _circle_icon(icon_tex, d)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.position = Vector2(cx, cy)
		icon.size = Vector2(d, d)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if cd > 0:
			icon.modulate = Color(0.42, 0.42, 0.42)   # 冷却置灰（角标见下）
		cell.add_child(icon)
	else:
		var disc := PanelContainer.new()
		disc.custom_minimum_size = Vector2(d, d)
		disc.position = Vector2(cx, cy)
		disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var disc_style := StyleBoxFlat.new()
		# 无图标：占位底色（IconDB 语义色，同旧芯片回退链）+ 首字
		disc_style.bg_color = icon_db.placeholder_color(category, icon_id) \
			if icon_db != null else Color(0.5, 0.5, 0.5)
		disc_style.set_corner_radius_all(d / 2)
		disc.add_theme_stylebox_override("panel", disc_style)
		var glyph := Label.new()
		# emoji 配置值直显（与 IconField 预览/能力管理器同口径）；否则首字兜底
		glyph.text = icon_value if (icon_value != "" 				and IconDB.classify_value(icon_value) == IconDB.ValueKind.GLYPH) 			else (icon_db.first_char(display_name) if icon_db != null else "?")
		glyph.add_theme_font_size_override("font_size", max(12, d - UITheme.SPX(10)))
		glyph.add_theme_color_override("font_color", Color(0.12, 0.09, 0.04))
		glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		glyph.set_anchors_preset(Control.PRESET_FULL_RECT)
		glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		disc.add_child(glyph)
		cell.add_child(disc)

	# 铭牌：仅名称（MP 已迁左下角角标；超宽自动缩字号）
	_plate_label(cell, display_name, w, h)

	# MP 角标：名称正上方横贯居中（图标底缘与铭牌之间；frame 圆区底缘~0.73h、铭牌顶 0.85h，
	# 缎带压图标底缘 ~9px 是刻意的贴边设计，mp>0 时常驻，与右上 CD 角标不对称布局）
	if mp > 0:
		var mbadge := PanelContainer.new()
		mbadge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var mbadge_l := Label.new()
		mbadge_l.text = main.text_db.plain("drawer.skill.mp", {"n": mp})
		mbadge_l.add_theme_font_size_override("font_size", FONT_MP)
		mbadge_l.add_theme_color_override("font_color", COLOR_MP)
		mbadge_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		mbadge_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		mbadge_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mbadge.add_theme_stylebox_override("panel",
			UITheme.chip_style(Color(0.10, 0.20, 0.48), Color(0, 0, 0, 0)))
		mbadge.add_child(mbadge_l)
		mbadge.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		mbadge.offset_left = -UITheme.SPX(22)
		mbadge.offset_right = UITheme.SPX(22)
		mbadge.offset_top = -(h * (1.0 - PLATE_ZONE.x) + 1 + FONT_MP + MP_BADGE_PAD * 2)
		mbadge.offset_bottom = -(h * (1.0 - PLATE_ZONE.x) + 1)
		cell.add_child(mbadge)

	# CD 角标：frame 右上角（冷却时可见）
	if cd > 0:
		var badge := PanelContainer.new()
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var badge_l := Label.new()
		badge_l.text = main.text_db.plain("drawer.skill.cd", {"n": cd})
		badge_l.add_theme_font_size_override("font_size", FONT_CD)
		badge_l.add_theme_color_override("font_color", Color(1.0, 0.88, 0.78))
		badge_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.add_theme_stylebox_override("panel",
			UITheme.chip_style(Color(0.55, 0.15, 0.12), Color(0, 0, 0, 0)))
		badge.add_child(badge_l)
		badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		badge.offset_left = -UITheme.SPX(34)
		badge.offset_top = 5
		badge.offset_right = -5
		badge.offset_bottom = 5 + FONT_CD + 8
		cell.add_child(badge)
	return cell


## 铭牌 Label：名称居中（PLATE_ZONE 内垂直居中）；超 PLATE_WIDTH 自动缩字号至 FONT_PLATE_MIN。
## 用 Label 而非 RichText：RichText 默认裁剪内容，铭牌区高度（约 20% 单元高）小于放大后字号行高，
## 字会被上下切半（「名称显示不全」根因）；Label 不裁剪 + 垂直居中即解决
func _plate_label(cell: Control, name: String, w: int, h: int) -> void:
	var plate := Label.new()
	plate.text = name
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.clip_contents = false
	plate.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plate.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	plate.set_anchors_preset(Control.PRESET_FULL_RECT)
	plate.anchor_left = 0.02
	plate.anchor_right = 0.98
	plate.anchor_top = PLATE_ZONE.x
	plate.anchor_bottom = PLATE_ZONE.y
	plate.add_theme_color_override("font_color", COLOR_NAME)
	var size := FONT_PLATE
	var font: Font = ThemeDB.fallback_font
	var max_w := w * PLATE_WIDTH
	while size > FONT_PLATE_MIN and font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > max_w:
		size -= 1
	plate.add_theme_font_size_override("font_size", size)
	cell.add_child(plate)


## 「+N」溢出单元：占位格（圆形暗底 + 文字），tooltip 列出被收起的条目名（技能/被动通用）
func _make_more_cell(text: String, w: int, tip_title: String, names: Array) -> Control:
	var h := int(round(w * 662.0 / 822.0))
	var cell := Control.new()
	cell.custom_minimum_size = Vector2(w, h)
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	var d := int(w * CIRCLE_R * 2 * CIRCLE_FILL)
	var disc := PanelContainer.new()
	disc.custom_minimum_size = Vector2(d, d)
	disc.position = Vector2(w * CIRCLE_C.x - d / 2.0, h * CIRCLE_C.y - d / 2.0)
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.10, 0.12, 0.10)
	style.set_corner_radius_all(d / 2)
	disc.add_theme_stylebox_override("panel", style)
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	l.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.add_child(l)
	cell.add_child(disc)
	_bind_cell_interact(cell, tip_title, names)
	return cell


# ---------------- 交互：悬停 tooltip + 点击钉住二级信息卡 ----------------

## 单元交互统一入口：悬停出 tooltip（跟随鼠标），点击把信息卡钉在单元附近（再点收起）
func _bind_cell_interact(cell: Control, title: String, lines: Array) -> void:
	cell.set_meta("tip_title", title)
	cell.set_meta("tip_lines", lines)
	TipLayer.bind(_tip_layer(), cell, title, lines)
	cell.gui_input.connect(_on_cell_gui.bind(cell))


func _on_cell_gui(event: InputEvent, cell: Control) -> void:
	if not (event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT):
		return
	var layer := _tip_layer()
	if layer == null:
		return
	cell.accept_event()   # 不透给棋盘/抽屉收起
	if _pinned == cell and layer.is_pin_showing():
		layer.hide_tip()
		_pinned = null
	else:
		layer.show_tip_at(str(cell.get_meta("tip_title")),
			cell.get_meta("tip_lines"), cell.get_global_rect())
		_pinned = cell


# ---------------- 贴图与缓存 ----------------

## frame 整图按单元宽缩放（原图 822×662；按宽度分档缓存，防拉伸变形）
static func _frame_texture(w: int) -> Texture2D:
	if _frame_tex_cache.has(w):
		return _frame_tex_cache[w]
	var tex: Texture2D = null
	var full := ResourceLoader.load("res://assets/ui/chrome/minimap_frame.png") as Texture2D
	if full != null:
		var img := full.get_image()
		img.resize(w, int(round(w * 662.0 / 822.0)), Image.INTERPOLATE_LANCZOS)
		tex = ImageTexture.create_from_image(img)
	_frame_tex_cache[w] = tex
	return tex


## 图标裁圆形（直径 d）并缓存：圆外像素透明；源图线性缩放到 d×d
static func _circle_icon(tex: Texture2D, d: int) -> Texture2D:
	var key := "%s@%d" % [tex.resource_path, d]
	if _circle_tex_cache.has(key):
		return _circle_tex_cache[key]
	var img := tex.get_image()
	img.resize(d, d, Image.INTERPOLATE_LANCZOS)
	var r := d * 0.5
	var c := Vector2(r, r)
	for y in d:
		for x in d:
			if Vector2(x + 0.5, y + 0.5).distance_to(c) > r:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	var out := ImageTexture.create_from_image(img)
	_circle_tex_cache[key] = out
	return out


# ---------------- 内部 ----------------

## tooltip 层（main/hud 缺省时静默降级）
func _tip_layer() -> TipLayer:
	return main.hud.tip_layer if main != null and main.hud != null else null


## 被动行数据收集：u.passives（被动技能 id -> rank）→ talent_defs，rank≥2 加罗马数字后缀（Ⅱ/Ⅲ…），
## 描述 {key} 参数按生效值填充——条目定义/投影口径与中区天赋圆环同一套（AbilityConfig.effective），
## 数据源不同：圆环=固有天赋 u.talents，本行=后天被动技能 u.passives（2026-11-21 天赋/被动分归属）
## 返回 [{id, name, desc, icon}]，icon 取配置值（emoji/res:// 路径原样交给 frame 单元回退链）
func _collect_unit_passives(u: Unit) -> Array:
	var out: Array = []
	for tid: Variant in u.passives:
		var raw: Dictionary = main.talent_defs.get(str(tid), {})
		if raw.is_empty():
			continue
		var rank := maxi(1, int(u.passives[tid]))
		var tdef: Dictionary = AbilityConfig.effective(raw, rank)
		var tname := str(tdef.get("name", ""))
		if tname == "":
			tname = str(tid)
		if rank >= 2:
			tname += CharacterStatusPanel._rank_suffix(rank)
		out.append({"id": str(tid), "name": tname,
			"desc": CharacterStatusPanel._fill_desc_params(str(tdef.get("desc", "")), tdef),
			"icon": str(raw.get("icon", ""))})
	return out


## 竖排节标题条（RAIL_X/RAIL_W 留白条带内）：CJK 逐字换行成一列 + 暗底衬条；尺寸/锚点由调用方自理
func _mk_rail(text: String) -> PanelContainer:
	var rail := PanelContainer.new()
	rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.10, 0.11, 0.10, 0.78)
	st.set_corner_radius_all(UITheme.RADIUS_BADGE)
	rail.add_theme_stylebox_override("panel", st)
	var l := Label.new()
	# CJK 逐字换行成竖排（comment 口径：竖排条「主动」「被动」）
	var vertical: Array = []
	for i in text.length():
		vertical.append(text[i])
	l.text = "\n".join(vertical)
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", COLOR_HEAD)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rail.add_child(l)
	return rail


func _mk_label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l
