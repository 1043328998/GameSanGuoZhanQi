class_name InfoDrawer
extends Node
## 底部角色信息抽屉组件（P1：从 hud.gd 拆出）：横三段（身份│属性网格│技能/状态），
## 选中升起、点空地收起；无选中时不占屏幕空间。天地劫式信息区与操作区分层。
## P1 新增：左段 48px 头像位（正式图 → 角色 down 帧派生空白资源 → 程序空白兜底）。
## 图标全经 icon_db（正式图 → 占位图 → 程序色块首字），buff 增益绿框/减益红框 + 剩余回合角标。

# 基准分辨率升级（2026-11-01）：648p→1080p，几何常量 ×5/3（原 110/780/150/48）
const INFO_BAR_W := 183
# 底部抽屉几何（固定宽；高为内容近似值——指令菜单钳制避让用，须与实际内容同量级）
const DRAWER_W := 1300
const DRAWER_H := 250
const PORTRAIT_BOX := 80         # 头像位边长（左段顶部）

# 语义色（与棋盘高亮/血条同族；HUD 门面层 re-export）
const COLOR_BUFF := Color(0.35, 0.80, 0.35)    # 增益边框 / 修正上升
const COLOR_DEBUFF := Color(1.00, 0.45, 0.40)  # 减益边框 / 修正下降
const COLOR_SKILL := Color(0.85, 0.62, 0.20)   # 技能系边框（琥珀，承袭原被动芯片）
const COLOR_GRAY := Color(0.62, 0.65, 0.62)

var main: Main
var icon_db: IconDB

# 容器构建于 build，内容填充于 update_info_panel；默认隐藏，选中升起
var info_panel: PanelContainer
var info_name: Label              # 名称（队伍色 18px）
var info_level: Label             # Lv.x（灰 14px）
var info_class: Label             # 职业 · 队伍（灰 14px）
var info_portrait: TextureRect    # 头像位（P1：正式图/派生空白/程序空白三级）
var info_hp_fill: ColorRect       # HP 迷你条填充（绿）
var info_hp_text: Label           # HP 数字（贴条右端）
var info_mp_fill: ColorRect       # MP 迷你条填充（蓝）
var info_mp_text: Label           # MP 数字 + 回蓝提示
var _stat_cells: Dictionary = {}  # stat_id(atk/def/technique/move/range) -> {"chip": PanelContainer, "value": Label}
var info_active_vbox: VBoxContainer  # 主动技能行容器（每主动一行，行首技能图标芯片 + 文本，行 tooltip = desc）
var info_passive_label: Label     # 被动行前缀（"被动" / "被动　无"）
var info_chip_box: HBoxContainer  # 被动芯片盒（每被动一个独立 tooltip 芯片）
var info_buff_row: HBoxContainer  # buff 状态行（前缀"状态" + 芯片盒；无 buff 整行隐藏）
var info_buff_box: HBoxContainer  # buff 芯片盒
var info_ability_row: HBoxContainer  # 兵种天赋行（前缀"天赋" + 芯片盒；无天赋整行隐藏）
var info_ability_box: HBoxContainer  # 天赋芯片盒
var _ability_popup: PanelContainer = null  # 天赋详情弹窗（点击芯片弹出，5 秒自动关闭）
var info_status: Label            # 已行动（橙色，仅己方已行动显示）
var info_unit: Unit = null        # 抽屉当前显示的单位


func build(ui_layer: CanvasLayer) -> void:
	info_panel = PanelContainer.new()
	# 底部居中锚定（P1 §4.1 锚点修复：offset 不用 position，分辨率变化零重排）
	info_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	info_panel.offset_left = -DRAWER_W / 2.0
	info_panel.offset_right = DRAWER_W / 2.0
	info_panel.offset_top = -DRAWER_H - 13
	info_panel.offset_bottom = -13
	info_panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	info_panel.visible = false  # 默认收起；view_unit_info 升起
	info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 抽屉整体不挡点击
	var root := HBoxContainer.new()
	root.add_theme_constant_override("separation", 17)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_panel.add_child(root)

	# 左段：身份（头像│名称/职业/血蓝条/已行动）
	var identity := HBoxContainer.new()
	identity.custom_minimum_size = Vector2(400, 0)
	identity.add_theme_constant_override("separation", 13)
	identity.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(identity)
	# 头像位（P1）：PanelContainer 底 + TextureRect 图 / 程序空白（首字）
	var portrait_chip := PanelContainer.new()
	portrait_chip.custom_minimum_size = Vector2(PORTRAIT_BOX, PORTRAIT_BOX)
	portrait_chip.add_theme_stylebox_override("panel", UITheme.chip_style(Color(0.10, 0.12, 0.10), Color(0, 0, 0, 0)))
	portrait_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	identity.add_child(portrait_chip)
	info_portrait = TextureRect.new()
	info_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	info_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	info_portrait.set_anchors_preset(Control.PRESET_FULL_RECT)
	info_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait_chip.add_child(info_portrait)
	var id_body := VBoxContainer.new()
	id_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	id_body.add_theme_constant_override("separation", 7)
	id_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	identity.add_child(id_body)
	var name_row := HBoxContainer.new()
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_name = Label.new()
	info_name.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	info_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_row.add_child(info_name)
	info_level = Label.new()
	info_level.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	info_level.add_theme_color_override("font_color", COLOR_GRAY)
	info_level.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_row.add_child(info_level)
	id_body.add_child(name_row)
	info_class = Label.new()
	info_class.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	info_class.add_theme_color_override("font_color", COLOR_GRAY)
	info_class.mouse_filter = Control.MOUSE_FILTER_IGNORE
	id_body.add_child(info_class)
	var hp_row := HBoxContainer.new()
	hp_row.add_theme_constant_override("separation", 10)
	hp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hp_bar := _make_mini_bar(INFO_BAR_W, Color(0.35, 0.80, 0.35))
	info_hp_fill = hp_bar["fill"]
	hp_row.add_child(hp_bar["bg"])
	info_hp_text = Label.new()
	info_hp_text.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	info_hp_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_row.add_child(info_hp_text)
	id_body.add_child(hp_row)
	var mp_row := HBoxContainer.new()
	mp_row.add_theme_constant_override("separation", 10)
	mp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mp_bar := _make_mini_bar(INFO_BAR_W, Color(0.30, 0.55, 1.00))
	info_mp_fill = mp_bar["fill"]
	mp_row.add_child(mp_bar["bg"])
	info_mp_text = Label.new()
	info_mp_text.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	info_mp_text.add_theme_color_override("font_color", COLOR_GRAY)
	info_mp_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mp_row.add_child(info_mp_text)
	id_body.add_child(mp_row)
	info_status = Label.new()
	info_status.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	info_status.add_theme_color_override("font_color", Color(1.0, 0.65, 0.25))
	info_status.visible = false
	info_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	id_body.add_child(info_status)

	root.add_child(_make_vsep())

	# 中段：属性网格 2列×3行（GridContainer 定宽单元格，批次②图文化）：
	# 每格 = 小图标芯片 + 中文标签（等宽）+ 数值（等宽右对齐）三段式；修正值变色 + 悬停 tooltip 保留
	var stats_box := GridContainer.new()
	stats_box.columns = 2
	stats_box.custom_minimum_size = Vector2(320, 0)
	stats_box.add_theme_constant_override("h_separation", 27)
	stats_box.add_theme_constant_override("v_separation", 10)
	stats_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(stats_box)
	for sid: String in ["atk", "def", "technique", "move", "range"]:
		var cell := _make_stat_cell(sid)
		stats_box.add_child(cell["cell"])
		_stat_cells[sid] = cell

	root.add_child(_make_vsep())

	# 右段：主动技能行 / 被动芯片 / buff 状态行（可伸展段）
	var skills_box := VBoxContainer.new()
	skills_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	skills_box.add_theme_constant_override("separation", 5)
	skills_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(skills_box)
	info_active_vbox = VBoxContainer.new()
	info_active_vbox.add_theme_constant_override("separation", 3)
	info_active_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	skills_box.add_child(info_active_vbox)
	var passive_row := HBoxContainer.new()
	passive_row.add_theme_constant_override("separation", 10)
	passive_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_passive_label = Label.new()
	info_passive_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	info_passive_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	passive_row.add_child(info_passive_label)
	info_chip_box = HBoxContainer.new()
	info_chip_box.add_theme_constant_override("separation", 7)
	info_chip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	passive_row.add_child(info_chip_box)
	skills_box.add_child(passive_row)
	info_buff_row = HBoxContainer.new()
	info_buff_row.add_theme_constant_override("separation", 10)
	info_buff_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var buff_prefix := Label.new()
	buff_prefix.text = main.text_db.plain("drawer.prefix.status")
	buff_prefix.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	buff_prefix.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_buff_row.add_child(buff_prefix)
	info_buff_box = HBoxContainer.new()
	info_buff_box.add_theme_constant_override("separation", 7)
	info_buff_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_buff_row.add_child(info_buff_box)
	skills_box.add_child(info_buff_row)
	# 兵种天赋行：前缀"天赋" + 芯片盒（芯片悬停/点击出详情 tooltip）
	info_ability_row = HBoxContainer.new()
	info_ability_row.add_theme_constant_override("separation", 10)
	info_ability_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ability_prefix := Label.new()
	ability_prefix.text = main.text_db.plain("drawer.prefix.talent")
	ability_prefix.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	ability_prefix.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_ability_row.add_child(ability_prefix)
	info_ability_box = HBoxContainer.new()
	info_ability_box.add_theme_constant_override("separation", 7)
	info_ability_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_ability_row.add_child(info_ability_box)
	skills_box.add_child(info_ability_row)

	ui_layer.add_child(info_panel)


## 查看单位信息（白框归属管理）：底部抽屉升起切到该单位，白框跟随转移——清除上一个白框、点亮当前单位。
## 行动选中（黄框）优先：被选中单位的白框由 unit._refresh_info_border 自动让位，取消选中后自动恢复
func view_unit_info(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	if info_unit != null and is_instance_valid(info_unit) and info_unit != u:
		info_unit.set_info_highlighted(false)
	update_info_panel(u)
	u.set_info_highlighted(true)


## 收起底部抽屉（点空地/取消选中时）：清白框 + 隐藏；白框与抽屉生命周期一致
func hide_info_panel() -> void:
	if info_unit != null and is_instance_valid(info_unit):
		info_unit.set_info_highlighted(false)
	info_unit = null
	info_panel.visible = false
	_free_ability_popup()


## 若底部抽屉正在显示该单位，则刷新其 HP/状态
func refresh_panel_if_showing(u: Unit) -> void:
	if info_unit != null and info_unit == u and is_instance_valid(u):
		update_info_panel(u)


## 更新底部抽屉（全量重建可变内容：主动行/被动芯片/buff 芯片先清空再填充，无缓存无累加）
func update_info_panel(u: Unit) -> void:
	if u == null or not is_instance_valid(u) or info_panel == null:
		return
	info_unit = u
	info_panel.visible = true
	# 头像位（P1）：正式图 → 派生空白资源 → 程序空白（暗底首字，经 icon_db 同口径）
	var pid := u.sprite_id if u.sprite_id != "" else u.unit_name
	var ptex: Texture2D = icon_db.get_portrait(pid) if icon_db != null else null
	if ptex != null:
		info_portrait.texture = ptex
		info_portrait.modulate = Color.WHITE
	else:
		# 程序空白兜底：首字压暗底（与图标芯片同回退链口径）
		var img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.10, 0.12, 0.10))
		info_portrait.texture = ImageTexture.create_from_image(img)
		info_portrait.modulate = Color(0.5, 0.5, 0.5)
	# 名称（队伍色）+ 等级（class 制单位才显示等级）
	info_name.text = u.unit_name
	var team_color := Color(0.45, 0.65, 1.0) if u.team == main.TEAM_PLAYER else Color(1.0, 0.45, 0.4)
	info_name.add_theme_color_override("font_color", team_color)
	info_level.text = "Lv.%d" % u.level if u.cls_name != "" else ""
	# 职业行：class 制单位"职业 · 队伍"，手动数值单位只显示队伍
	var tr := main.text_db
	var team_name := tr.plain("drawer.team.player") if u.team == main.TEAM_PLAYER else tr.plain("drawer.team.enemy")
	info_class.text = "%s · %s" % [u.cls_name, team_name] if u.cls_name != "" else team_name
	# HP 迷你条：填充宽 = 条内宽 × 血量比例，数字贴条右端
	info_hp_fill.size.x = (INFO_BAR_W - 4) * clampf(float(u.hp) / max(1, u.max_hp), 0.0, 1.0)
	info_hp_text.text = "%d/%d" % [u.hp, u.max_hp]
	# MP 行：max_mp=0 的敌人显示"—"且条清空；否则填充 + 数字 + 回蓝提示
	if u.max_mp > 0:
		info_mp_fill.size.x = (INFO_BAR_W - 4) * clampf(float(u.mp) / max(1, u.max_mp), 0.0, 1.0)
		info_mp_text.text = tr.plain("drawer.mp.line",
			{"cur": u.mp, "max": u.max_mp, "regen": main.ai.mp_regen_amount(u)})
	else:
		info_mp_fill.size.x = 0.0
		info_mp_text.text = "—"
	_update_stat_cells(u)
	_update_skill_rows(u)
	_update_passive_chips(u)
	_update_buff_chips(u)
	_update_ability_chips(u)
	# 已行动状态：仅己方且已行动显示（橙色小字）
	info_status.visible = (u.team == main.TEAM_PLAYER and u.moved)
	info_status.text = tr.plain("drawer.status.acted")
	# 抽屉恒定底部居中（锚定于 build），不做上抬避让——2026-10-31 决定：稳定放底部


# ---------------- 内部构建 ----------------

## 属性格（批次②图文化）：小图标芯片 + 中文标签（等宽）+ 数值（等宽右对齐）三段式
## 图标走 icon_db 三级回退（占位 = 底色 + 首字；旁有文字后含义自明，正式图标入库即换皮零改动）；
## 修正 tooltip 由 _update_stat_cells 动态改写（挂芯片），数值变色挂数值标签
func _make_stat_cell(stat_id: String) -> Dictionary:
	var tr := main.text_db
	var cn := {"atk": tr.plain("drawer.stat.atk.name"), "def": tr.plain("drawer.stat.def.name"),
		"technique": tr.plain("drawer.stat.technique.name"), "move": tr.plain("drawer.stat.move.name"),
		"range": tr.plain("drawer.stat.range.name")}
	var cell := HBoxContainer.new()
	cell.add_theme_constant_override("separation", 7)
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var chip := _make_icon_chip(IconDB.CATEGORY_STATS, stat_id, cn[stat_id], "", Color(0, 0, 0, 0), "", UITheme.SPX(18))
	cell.add_child(chip)
	var name_l := Label.new()
	name_l.text = cn[stat_id]
	name_l.custom_minimum_size = Vector2(UITheme.SPX(30), 0)
	name_l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	name_l.add_theme_color_override("font_color", COLOR_GRAY)
	name_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(name_l)
	var value := Label.new()
	value.custom_minimum_size = Vector2(UITheme.SPX(18), 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	value.mouse_filter = Control.MOUSE_FILTER_PASS  # 悬停出修正 tooltip，不拦截棋盘点击
	cell.add_child(value)
	return {"cell": cell, "chip": chip, "value": value}


## 通用图标芯片：正式图 → 占位底色+首字；可选语义边框（增益/减益/技能）与角标（buff 剩余回合）
## tooltip 由调用方组装；全部 MOUSE_FILTER_PASS（悬停出 tooltip 不吞棋盘点击）；样式经 UITheme.chip_style
func _make_icon_chip(category: String, id: String, display_name: String, tooltip: String,
		border_color: Color, badge: String, size: int) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.custom_minimum_size = Vector2(size, size)
	var tex: Texture2D = icon_db.get_icon(category, id) if icon_db != null else null
	var bg := Color(0.10, 0.12, 0.10) if tex != null else \
		(icon_db.placeholder_color(category, id) if icon_db != null else Color(0.5, 0.5, 0.5))
	chip.add_theme_stylebox_override("panel", UITheme.chip_style(bg, border_color))
	if tex != null:
		var icon := TextureRect.new()
		icon.texture = tex
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.set_anchors_preset(Control.PRESET_FULL_RECT)
		icon.mouse_filter = Control.MOUSE_FILTER_PASS
		chip.add_child(icon)
	else:
		var ch := Label.new()
		ch.text = icon_db.first_char(display_name) if icon_db != null else "?"
		ch.add_theme_font_size_override("font_size", max(UITheme.SPX(9), size - UITheme.SPX(7)))
		ch.add_theme_color_override("font_color", Color(0.12, 0.09, 0.04))
		ch.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ch.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ch.set_anchors_preset(Control.PRESET_FULL_RECT)
		ch.mouse_filter = Control.MOUSE_FILTER_PASS
		chip.add_child(ch)
	if badge != "":
		var badge_l := Label.new()
		badge_l.text = badge
		badge_l.add_theme_font_size_override("font_size", UITheme.SPX(9))
		badge_l.add_theme_color_override("font_color", Color(1.0, 0.95, 0.75))
		badge_l.set_anchors_preset(Control.PRESET_FULL_RECT)
		badge_l.offset_right = -3  # 满铺芯片，文字右对齐贴右上角内侧（天地劫式回合角标）
		badge_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		badge_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(badge_l)
	chip.tooltip_text = tooltip
	chip.mouse_filter = Control.MOUSE_FILTER_PASS
	return chip


## 兵种天赋芯片：abilities.json 条目（条件/行动类 + 触发类的显示条目）+ classes.json effects（触发类效果枚举）
## 每个天赋一个芯片（琥珀边框，图标走 icon_db 三级回退），tooltip = 名称 + 效果说明（悬停即查看详情）
func _update_ability_chips(u: Unit) -> void:
	_free_ability_popup()  # 芯片重建，旧弹窗一并清理
	for child: Node in info_ability_box.get_children():
		child.queue_free()
	var chips: Array = _collect_abilities(u)
	info_ability_row.visible = not chips.is_empty()
	for c: Dictionary in chips:
		var cname := str(c["name"])
		var cdesc := str(c["desc"])
		var chip := _make_icon_chip(IconDB.CATEGORY_SKILLS, str(c.get("icon", u.class_id)),
			cname, "%s%s\n%s" % [cname, main.text_db.plain("drawer.talent.suffix"), cdesc],
			COLOR_SKILL, "", UITheme.SPX(18))
		# 点击芯片 → 弹出详情（悬停 tooltip 之外的外显入口）
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
		chip.gui_input.connect(_on_ability_chip_input.bind(cname, cdesc, chip))
		info_ability_box.add_child(chip)


## 收集单位的天赋列表：[{name, desc, icon}]——abilities.json 原生条目 → classes.json effects → level_kit 解锁天赋（talents.json）；同名去重
func _collect_abilities(u: Unit) -> Array:
	var out: Array = []
	var seen := {}
	var adef: Dictionary = main.abilities.defs.get(u.class_id, {}) if main.abilities != null else {}
	if not adef.is_empty():
		var aname := str(adef.get("name", ""))
		if aname == "":
			aname = _ability_type_name(str(adef.get("type", "")))
		out.append({"name": aname, "desc": str(adef.get("desc", "")), "icon": u.class_id})
		seen[aname] = true
	var cdef: Dictionary = main.class_defs.get(u.class_id, {})
	for eff: Variant in cdef.get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		var info: Array = _ability_effect_info(str(eff.get("func", "")), eff)
		if info.is_empty() or seen.has(info[0]):
			continue
		seen[info[0]] = true
		out.append({"name": info[0], "desc": info[1], "icon": u.class_id})
	# 等级成长解锁天赋（unit.talents {id: rank} → talents.json）：按 rank 取参，徽标标等级，desc {参数} 注入实际数值
	for tid: Variant in u.talents:
		var raw: Dictionary = main.talent_defs.get(str(tid), {})
		if raw.is_empty():
			continue
		var rank := maxi(1, int(u.talents[tid]))
		var tdef: Dictionary = AbilityResolver.apply_rank(raw, rank)
		if tdef.has("effects"):
			for eff: Variant in tdef.get("effects", []):
				if typeof(eff) != TYPE_DICTIONARY:
					continue
				var info: Array = _ability_effect_info(str(eff.get("func", "")), eff)
				if info.is_empty() or seen.has(info[0]):
					continue
				seen[info[0]] = true
				out.append({"name": info[0], "desc": info[1], "icon": str(tid)})
		else:
			var tname := str(tdef.get("name", ""))
			if tname == "":
				tname = _ability_type_name(str(tdef.get("type", "")))
			if rank >= 2:
				tname += _rank_suffix(rank)
			if seen.has(tname):
				continue
			seen[tname] = true
			out.append({"name": tname, "desc": _fill_desc_params(str(tdef.get("desc", "")), tdef), "icon": str(tid)})
	return out


## 天赋等级徽标：Ⅰ~Ⅹ（rank 1 不显示，芯片存在即代表已解锁）
func _rank_suffix(rank: int) -> String:
	const NUM := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ", "Ⅴ", "Ⅵ", "Ⅶ", "Ⅷ", "Ⅸ", "Ⅹ"]
	return NUM[clampi(rank - 1, 0, 9)]


## desc 参数占位注入：{key} → 生效定义的同名标量值（数组/字典字段跳过）
func _fill_desc_params(desc: String, d: Dictionary) -> String:
	var out := desc
	for k: Variant in d:
		var v: Variant = d[k]
		if typeof(v) == TYPE_STRING or typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			out = out.replace("{%s}" % str(k), str(v))
	return out


## 天赋芯片点击：左键弹出详情浮层（popup_layer，芯片上方居中、钳制视口内，5 秒自动关闭/点弹窗自身关闭）
func _on_ability_chip_input(event: InputEvent, title: String, desc: String, chip: Control) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_show_ability_detail(title, desc, chip)


func _show_ability_detail(title: String, desc: String, chip: Control) -> void:
	_free_ability_popup()
	if main == null or main.hud == null:
		return
	var pop := PanelContainer.new()
	pop.add_theme_stylebox_override("panel", UITheme.panel_style())
	pop.z_index = 100
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 7)
	var title_l := Label.new()
	title_l.text = "%s%s" % [title, main.text_db.plain("drawer.talent.suffix")]
	title_l.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	body.add_child(title_l)
	var desc_l := Label.new()
	desc_l.text = desc
	desc_l.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	desc_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_l.custom_minimum_size = Vector2(367, 0)
	body.add_child(desc_l)
	pop.add_child(body)
	pop.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed:
			_free_ability_popup())
	main.hud.popup_layer.add_child(pop)
	_ability_popup = pop
	# 等一帧取实际尺寸后定位：芯片上方居中，越界则钳回视口
	await pop.get_tree().process_frame
	if not is_instance_valid(pop):
		return
	var vp := main.get_viewport().get_visible_rect().size
	var pos := chip.global_position + Vector2(chip.size.x / 2.0 - pop.size.x / 2.0, -pop.size.y - 13)
	pos.x = clampf(pos.x, 7, max(7, vp.x - pop.size.x - 7))
	pos.y = clampf(pos.y, 7, max(7, vp.y - pop.size.y - 7))
	pop.position = pos
	await pop.get_tree().create_timer(5.0).timeout
	_free_ability_popup()


func _free_ability_popup() -> void:
	if _ability_popup != null and is_instance_valid(_ability_popup):
		_ability_popup.queue_free()
	_ability_popup = null


## 条件/行动类能力 type → 显示名（abilities.json 无 name 字段时兜底；文案走 TextDB drawer.talent.type.*）
func _ability_type_name(t: String) -> String:
	var key := "drawer.talent.type." + t
	if t == "charge_per_step":
		key = "drawer.talent.type.charge"  # 与 charge 同显示名
	return main.text_db.plain(key) if main.text_db.has(key) else t


## 触发类效果枚举 → [显示名, 效果说明]（语义与 ability_resolver.gd 注册表一致；未知 func 返回空数组）
## 文案口径批次⓪：名称/描述模板走 TextDB drawer.talent.fx.*（机制说明属系统层，数值参数 args 注入）
func _ability_effect_info(func_id: String, eff: Dictionary) -> Array:
	var tr := main.text_db
	match func_id:
		"guard":
			return [tr.plain("drawer.talent.fx.guard.name"),
				tr.plain("drawer.talent.fx.guard.desc", {"n": int(eff.get("radius", 1))})]
		"followup_damage":
			return [tr.plain("drawer.talent.fx.followup_damage.name"),
				tr.plain("drawer.talent.fx.followup_damage.desc", {"n": int(eff.get("fixed", 0))})]
		"splash_damage":
			return [tr.plain("drawer.talent.fx.splash_damage.name"),
				tr.plain("drawer.talent.fx.splash_damage.desc",
					{"n": int(eff.get("radius", 1)), "m": int(eff.get("fixed", 0))})]
		"knockback":
			return [tr.plain("drawer.talent.fx.knockback.name"),
				tr.plain("drawer.talent.fx.knockback.desc",
					{"threshold": int(eff.get("threshold", 0)), "n": int(eff.get("distance", 1))})]
	return []


## buff 效果文本（tooltip 用）：add → 攻+3（负值自带-号）；mul → 攻×1.2；顿号相连
## 属性短称走 TextDB drawer.stat.*.short（buff/技能摘要共用一套）
func _buff_effect_text(bdef: Dictionary) -> String:
	var tr := main.text_db
	var stat_cn := {"atk": tr.plain("drawer.stat.atk.short"), "def": tr.plain("drawer.stat.def.short"),
		"technique": tr.plain("drawer.stat.technique.short")}
	var parts: Array[String] = []
	for m: Variant in bdef.get("modifiers", []):
		if typeof(m) != TYPE_DICTIONARY:
			continue
		var cn: String = stat_cn.get(str(m.get("stat", "")), "?")
		if str(m.get("op", "add")) == "mul":
			parts.append("%s×%.1f" % [cn, float(m.get("value", 1.0))])
		else:
			parts.append("%s%+d" % [cn, int(m.get("value", 0))])
	return "、".join(parts)


## 属性格更新：值 + 修正变色（增益绿/减益红）+ tooltip"基础 X → Y（修正 +N）"
## 仅 atk/def/technique 有修正层；move/range 恒为基础值
func _update_stat_cells(u: Unit) -> void:
	var tr := main.text_db
	var eff: Dictionary = {"atk": u.eff_atk(), "def": u.eff_def(), "technique": u.eff_technique(),
		"move": u.move, "range": u.range}
	var base: Dictionary = {"atk": u.atk, "def": u.def, "technique": u.technique,
		"move": u.move, "range": u.range}
	var cn := {"atk": tr.plain("drawer.stat.atk.name"), "def": tr.plain("drawer.stat.def.name"),
		"technique": tr.plain("drawer.stat.technique.name"), "move": tr.plain("drawer.stat.move.name"),
		"range": tr.plain("drawer.stat.range.name")}
	for sid: String in eff.keys():
		if not _stat_cells.has(sid):
			continue
		var b: int = base[sid]
		var e: int = eff[sid]
		var cell: Dictionary = _stat_cells[sid]
		var value: Label = cell["value"]
		var chip: PanelContainer = cell["chip"]
		value.text = str(e)
		if e == b:
			value.add_theme_color_override("font_color", Color(0.92, 0.94, 0.92))
			chip.tooltip_text = cn[sid]
		else:
			var good := e > b
			value.add_theme_color_override("font_color", COLOR_BUFF if good else COLOR_DEBUFF)
			chip.tooltip_text = tr.plain("drawer.tooltip.stat.modified",
				{"name": cn[sid], "base": b, "eff": e, "delta": e - b})


## 主动技能行：清空后每主动一行（行首技能图标芯片 + 文本，首行带"主动"前缀），行 tooltip = desc
func _update_skill_rows(u: Unit) -> void:
	var tr := main.text_db
	for child: Node in info_active_vbox.get_children():
		child.queue_free()
	var active_count := 0
	for sid: Variant in u.skills:
		if not main.skill_defs.has(sid):
			continue
		var sdef: Dictionary = main.skill_defs[sid]
		if str(sdef.get("type", "active")) == "passive":
			continue
		var scost: int = int(sdef.get("mp_cost", 0))
		var cd: int = int(u.cooldowns.get(sid, 0))
		var prefix := tr.plain("drawer.prefix.active") if active_count == 0 else tr.plain("drawer.prefix.active_cont")
		active_count += 1
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 7)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var chip := _make_icon_chip(IconDB.CATEGORY_SKILLS, str(sid), str(sdef.get("name", sid)),
			str(sdef.get("desc", "")), COLOR_SKILL, "", UITheme.SPX(16))
		row.add_child(chip)
		var line := Label.new()
		var state := tr.plain("drawer.skill.ready") if cd <= 0 else tr.plain("drawer.skill.cooldown", {"n": cd})
		line.text = tr.plain("drawer.skill.line",
			{"prefix": prefix, "name": str(sdef.get("name", sid)), "cost": scost, "state": state})
		line.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		line.tooltip_text = str(sdef.get("desc", ""))
		line.mouse_filter = Control.MOUSE_FILTER_PASS  # 允许悬停出 tooltip，不拦截棋盘点击
		row.add_child(line)
		info_active_vbox.add_child(row)
	if active_count == 0:
		var no_active := Label.new()
		no_active.text = tr.plain("drawer.prefix.active_none")
		no_active.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		no_active.mouse_filter = Control.MOUSE_FILTER_IGNORE
		info_active_vbox.add_child(no_active)


## 被动芯片：清空后每被动一个独立 tooltip 芯片（技能类目，琥珀边框，图标/首字经 icon_db）
func _update_passive_chips(u: Unit) -> void:
	for child: Node in info_chip_box.get_children():
		child.queue_free()
	var passive_count := 0
	for sid: Variant in u.skills:
		if not main.skill_defs.has(sid):
			continue
		var sdef: Dictionary = main.skill_defs[sid]
		if str(sdef.get("type", "active")) != "passive":
			continue
		passive_count += 1
		var sname := str(sdef.get("name", sid))
		# 每芯片独立 tooltip：名称 / 效果摘要 / desc 三行
		var chip := _make_icon_chip(IconDB.CATEGORY_SKILLS, str(sid), sname,
			"%s\n%s\n%s" % [sname, _skill_effect_summary(sdef), str(sdef.get("desc", ""))],
			COLOR_SKILL, "", UITheme.SPX(18))
		info_chip_box.add_child(chip)
	info_passive_label.text = main.text_db.plain("drawer.prefix.passive") if passive_count > 0 \
		else main.text_db.plain("drawer.prefix.passive_none")


## buff 状态行：清空后每 buff 一个芯片（增益绿框/减益红框 + 剩余回合角标）；无 buff 整行隐藏
func _update_buff_chips(u: Unit) -> void:
	for child: Node in info_buff_box.get_children():
		child.queue_free()
	info_buff_row.visible = not u.buffs.is_empty()
	for b: BattleBuff in u.buffs:
		var bname := str(b.def.get("name", b.id))
		var border := COLOR_DEBUFF if bool(b.def.get("debuff", false)) else COLOR_BUFF
		var tooltip := main.text_db.plain("drawer.buff.tooltip",
			{"name": bname, "effects": _buff_effect_text(b.def), "n": b.remaining, "src": b.source})
		if str(b.def.get("desc", "")) != "":
			tooltip += "\n" + str(b.def["desc"])
		info_buff_box.add_child(_make_icon_chip(IconDB.CATEGORY_BUFFS, b.id, bname, tooltip,
			border, str(b.remaining), UITheme.SPX(22)))


## 被动效果摘要：从 effects 数组自动生成内联文本（被动芯片 tooltip 用）
## stat_boost -> 攻/防/技巧+N（stat 短称走 TextDB）；mp_regen -> 回蓝+N；未知 kind 显示 "?"
func _skill_effect_summary(sdef: Dictionary) -> String:
	var tr := main.text_db
	var stat_cn := {"atk": tr.plain("drawer.stat.atk.short"), "def": tr.plain("drawer.stat.def.short"),
		"technique": tr.plain("drawer.stat.technique.short")}
	var parts: Array[String] = []
	for eff: Variant in sdef.get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		match str(eff.get("kind", "")):
			"stat_boost":
				var cn: String = stat_cn.get(str(eff.get("stat", "")), "?")
				parts.append("%s+%d" % [cn, int(eff.get("value", 0))])
			"mp_regen":
				parts.append(tr.plain("drawer.skill.summary.mp_regen", {"n": int(eff.get("value", 0))}))
			_:
				parts.append(tr.plain("drawer.skill.summary.unknown"))
	return "、".join(parts)


# ---------------- 小控件工厂 ----------------

## 迷你条（复用单位脚下条风格：深色底当 2px 黑边，内部 10px 彩色填充，总高 13）
func _make_mini_bar(width: int, fill_color: Color) -> Dictionary:
	var bg := ColorRect.new()
	bg.custom_minimum_size = Vector2(width, 13)
	bg.color = Color(0.06, 0.06, 0.08)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := ColorRect.new()
	fill.position = Vector2(2, 2)
	fill.size = Vector2(width - 4, 10)
	fill.color = fill_color
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(fill)
	return {"bg": bg, "fill": fill}


## 段间竖分隔线（暗色竖线）
func _make_vsep() -> VSeparator:
	var sep := VSeparator.new()
	sep.add_theme_color_override("separator", Color(0.30, 0.33, 0.30))
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep
