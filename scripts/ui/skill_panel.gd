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
## 2026-12-02 操作交互重构（docs/操作交互重构方案.md）：右区升级为"行动区"——
## 主动技能单元点击 = 直接发起施法（替代旧"钉住信息卡"点击行为，悬停信息卡保留；
## 守卫全在 main._on_drawer_skill_clicked），被动/溢出单元仍走钉住；
## 2026-12-02 四期：待机/取消已迁右下行动槽大按钮（top_bar.action_button），本区不再持有。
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
const COLOR_MP_SHORT := Color(1.0, 0.55, 0.45)  # MP 不足红（与旧指令菜单徽章同口径）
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
var _pinned: Control = null   # 当前钉住二级信息卡的单元（点击二态切换；主动单元改施法后只剩被动/溢出用）
# ---- 施法选中态外显（2026-12-03 操作交互重构）：金色脉冲描边 + 其余主动单元压暗聚焦 ----
# 生命周期由 main._sync_casting_indicators 统一驱动（瞄 A 点 B = 换瞄同步切换；右键返回/施法/取消自动清除）
var _casting_sid := ""        # 当前瞄准中的技能 id（空串 = 无）
var _casting_decor: Panel = null   # 金色描边装饰（挂匹配单元，随单元重建释放）
var _casting_tween: Tween = null   # 描边呼吸脉冲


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
	_apply_casting_decor()   # 全量重建后按 _casting_sid 重放施法选中态（描边/压暗随新单元重挂）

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

## 主动技能单元：frame + 圆形图标 + 铭牌（名称 + MP）+ 冷却态；悬停二级信息卡 + 点击施法
func _make_skill_cell(u: Unit, sid: String, w: int) -> Control:
	var sdef: Dictionary = main.skill_defs[sid]
	var sname := str(sdef.get("name", sid))
	var mp: int = int(sdef.get("params", {}).get("mp_cost", 0))
	var cd: int = int(u.cooldowns.get(sid, 0))   # 角标/置灰只看运行时剩余冷却
	var cell := _make_frame_cell(sname, IconDB.CATEGORY_SKILLS, sid, w, mp, cd,
		str(sdef.get("icon", "")), u.mp < mp)   # MP 不足角标变红（与冷却置灰同口径的不可施法视觉）
	cell.set_meta("sid", sid)   # 施法选中态装饰匹配用（_apply_casting_decor 按元数据找单元）
	_bind_cell_cast(cell, sname, _build_tip_lines(u, sdef), sdef)
	return cell


# ---------------- 二级信息卡内容：分区字段表（2026-12-01 改造） ----------------
## 旧版 = 资源行 + 伤害类型行 + 一整段描述长句（射程/范围/伤害/buff 全混在一起，难读）；
## 新版 = 消耗 / 属性（施法距离·效果范围·伤害目标）/ 技能效果 / Buff 四区独立成块，
## 全部由 skills.json 结构化字段生成（params.range、effects[].area/area_size、apply_buff → buffs.json），
## 数值与 skill_executor 结算同口径（round(攻击×atk_scale)+power），不再依赖 description 长句；
## 口径（2026-12-01 用户定调）：结算防御是默认规则、无视防御归单位天赋——信息卡不显示伤害类型行；
## 「不分敌我」不算范围，独立成「伤害目标」字段；描述原文不展示（无备注行）。

const COLOR_BUFF := Color(0.60, 0.78, 1.0)   # Buff 区高亮蓝（比 MP 亮蓝更浅一档）
## 面积形状中文映射（effects[].area → texts.json drawer.skill.tip.area.*）
const AREA_KEYS := {"diamond": "diamond", "line": "line", "line_wide": "line_wide"}


## 伤害/治疗量化：round(攻击 × atk_scale) + power（与 skill_executor.heal_amount_of 同公式同舍入）
func _tip_amount(eff: Dictionary, u: Unit) -> int:
	var amount := int(eff.get("power", 0))
	var scale := float(eff.get("atk_scale", 0.0))
	if scale != 0.0 and u != null and is_instance_valid(u):
		amount += int(round(u.eff_atk() * scale))
	return amount


## 「标签：灰　值：金/蓝」字段行（rich，数字随作者颜色不再强制标红）
func _tip_field(label: String, value: String, value_color: Color) -> Dictionary:
	return {"text": "[color=#%s]%s[/color]　[color=#%s]%s[/color]" %
		[UITheme.COLOR_TEXT_DIM.to_html(false), label,
		value_color.to_html(false), value], "rich": true}


## Buff 条目行：施加对象（灰）+ 名称（蓝）+ 属性修正/持续/叠加规则（rich 数字自动标红）
## buff 定义缺项时静默降级（名称退 id、效果退描述），不出现空值
func _tip_buff_line(tr: TextDB, buff_id: String, to_key: String) -> Dictionary:
	var bdef: Dictionary = main.buff_defs.get(buff_id, {})
	var bname := str(bdef.get("name", buff_id))
	var bparams: Dictionary = bdef.get("params", {})
	var parts: Array = []
	var mods: Array = bdef.get("gameplay", {}).get("modifiers", [])
	if not mods.is_empty():
		var segs: Array = []
		for m: Dictionary in mods:
			var stat := tr.plain("drawer.skill.tip.stat." + str(m.get("stat", "")))
			segs.append("%s %+d" % [stat, int(m.get("value", 0))])
		parts.append(" · ".join(segs))
	else:
		var desc := str(bdef.get("description", ""))
		if desc != "":
			parts.append(desc)
	if bparams.has("duration"):
		parts.append(tr.plain("drawer.skill.tip.buff.turns", {"n": int(bparams["duration"])}))
	match str(bparams.get("stack", "")):
		"refresh":
			parts.append(tr.plain("drawer.skill.tip.buff.stack.refresh"))
		"replace":
			parts.append(tr.plain("drawer.skill.tip.buff.stack.replace"))
	if bparams.has("max_stack"):
		parts.append(tr.plain("drawer.skill.tip.buff.stack.max",
			{"n": int(bparams["max_stack"])}))
	var to := tr.plain("drawer.skill.tip.buff.to." + to_key)
	return {"text": "[color=#%s]%s[/color] [color=#%s]【%s】[/color] %s" %
		[UITheme.COLOR_TEXT_DIM.to_html(false), to,
		COLOR_BUFF.to_html(false), bname, "，".join(parts)], "rich": true}


## 信息卡行构建主入口：sdef = 技能仓库条目，u = 查看角色（提供攻击/防御实化上下文）
func _build_tip_lines(u: Unit, sdef: Dictionary) -> Array:
	var tr: TextDB = main.text_db
	var lines: Array = []
	var params: Dictionary = sdef.get("params", {})
	var effects: Array = sdef.get("gameplay", {}).get("effects", [])
	# ① 消耗区：MP + 冷却（基础冷却时长在此展示；角标只标运行时剩余）
	var mp := int(params.get("mp_cost", 0))
	var cd_base := int(params.get("cooldown", 0))
	var res := tr.plain("drawer.skill.tip.resource_mp", {"mp": mp})
	if cd_base > 0:
		res = tr.plain("drawer.skill.tip.resource", {"mp": mp, "cd": cd_base})
	lines.append({"text": "[color=#%s]%s[/color]" % [COLOR_MP.to_html(false), res], "rich": true})
	lines.append({"divider": true})

	# ② 属性区：施法距离 / 效果范围 / 伤害目标（结算防御是默认规则，不再显示伤害类型行）
	lines.append(_tip_field(tr.plain("drawer.skill.tip.range"),
		tr.plain("drawer.skill.tip.cell", {"n": int(params.get("range", 0))}), COLOR_HEAD))
	for eff: Dictionary in effects:
		if str(eff.get("area", "")) != "":
			var area_key := str(eff.get("area"))
			var n := int(eff.get("area_size", 0))
			var area := tr.plain("drawer.skill.tip.area." + AREA_KEYS.get(area_key, ""),
				{"n": n}) if AREA_KEYS.has(area_key) else area_key
			lines.append(_tip_field(tr.plain("drawer.skill.tip.area"), area, COLOR_HEAD))
			break   # 只取首个带面积的效果（现网技能至多一个）
	# 伤害目标：不分敌我 → 所有单位；伤害类 → 敌方；治疗类 → 自身/友方
	var ff := false
	var has_dmg := false
	var has_heal := false
	for eff: Dictionary in effects:
		var f := str(eff.get("func", ""))
		if bool(eff.get("friendly_fire", false)) or f == "dash_strike":
			ff = true   # dash_strike 沿途所有单位（与结算口径一致，不分敌我）
		if f in ["damage", "aoe_damage", "dash_strike", "def_plus_strike"]:
			has_dmg = true
		if f == "heal":
			has_heal = true
	if ff:
		lines.append(_tip_field(tr.plain("drawer.skill.tip.target"),
			tr.plain("drawer.skill.tip.target.all"), Color(1.0, 0.62, 0.50)))
	elif has_dmg:
		lines.append(_tip_field(tr.plain("drawer.skill.tip.target"),
			tr.plain("drawer.skill.tip.target.enemy"), COLOR_HEAD))
	elif has_heal:
		var heal_to := tr.plain("drawer.skill.tip.target.ally")
		if str(params.get("target", "")) == "self":
			heal_to = tr.plain("drawer.skill.tip.target.self")
		lines.append(_tip_field(tr.plain("drawer.skill.tip.heal_target"), heal_to, COLOR_HEAD))

	# ③ 技能效果区 + ④ Buff 区：逐条结构化生成，未覆盖的效果函数回退到备注原文
	lines.append({"divider": true})
	lines.append({"head": tr.plain("drawer.skill.tip.head.effect")})
	var buff_rows: Array = []
	for eff: Dictionary in effects:
		var f := str(eff.get("func", ""))
		match f:
			"damage", "aoe_damage":
				lines.append({"text": tr.plain("drawer.skill.tip.effect.dmg",
					{"v": _tip_amount(eff, u)}), "rich": true})
			"dash_strike":
				lines.append({"text": tr.plain("drawer.skill.tip.effect.dash",
					{"n": int(eff.get("reach", 0)), "v": _tip_amount(eff, u)}), "rich": true})
			"heal":
				if str(eff.get("flat_from_caster", "")) == "mp_spent":
					lines.append({"text": tr.plain("drawer.skill.tip.effect.heal_mp"),
						"rich": true})
				else:
					lines.append({"text": tr.plain("drawer.skill.tip.effect.heal",
						{"v": _tip_amount(eff, u)}), "rich": true})
			"swap":
				var swap_txt := tr.plain("drawer.skill.tip.effect.swap")
				if int(eff.get("power", 0)) != 0:
					swap_txt += "，" + tr.plain("drawer.skill.tip.effect.heal",
						{"v": int(eff.get("power", 0))})
				lines.append({"text": swap_txt, "rich": true})
			"knockback":
				lines.append({"text": tr.plain("drawer.skill.tip.effect.knockback",
					{"n": int(eff.get("distance", 0))}), "rich": true})
			"def_plus_strike":
				var dps := 0
				if u != null and is_instance_valid(u):
					dps = u.eff_def()
				dps += int(eff.get("plus", 0))
				lines.append({"text": tr.plain("drawer.skill.tip.effect.def_strike",
					{"n": dps}), "rich": true})
				if eff.has("blocked_buff"):
					buff_rows.append(_tip_buff_line(tr, str(eff["blocked_buff"]), "blocked"))
			"apply_buff":
				buff_rows.append(_tip_buff_line(tr, str(eff.get("buff", "")),
					str(eff.get("to", "target"))))
			_:
				pass   # 未覆盖的效果函数：此类技能暂少，出现时再补结构化行
	if not buff_rows.is_empty():
		lines.append({"head": tr.plain("drawer.skill.tip.head.buff"), "color": COLOR_BUFF})
		lines.append_array(buff_rows)
	return lines


## frame 单元骨架：背景图 + 圆形图标（无图圆形占位）+ 铭牌 + CD 角标（cd>0 时）；
## mp_short = MP 不足（角标变红，2026-12-02 交互重构的不可施法视觉）
func _make_frame_cell(display_name: String, category: String, icon_id: String,
		w: int, mp: int, cd: int, icon_value := "", mp_short := false) -> Control:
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
		mbadge_l.add_theme_color_override("font_color", COLOR_MP_SHORT if mp_short else COLOR_MP)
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


# ---------------- 施法选中态外显（2026-12-03 操作交互重构） ----------------

## 施法选中态同步入口：main._sync_casting_indicators 在技能目标态进出时调用——
## 匹配单元叠金色脉冲描边，其余主动单元压暗聚焦；sid 空串 = 清除（全部复位）。
## open_unit 全量重建后装饰由 _apply_casting_decor 重放（单元重建不丢瞄准态）
func set_casting_skill(sid: String) -> void:
	_casting_sid = sid
	_apply_casting_decor()


## 装饰重放/清除统一出口：先杀旧脉冲、释放旧描边（可能挂在已重建释放的旧单元上，判存活），
## 再按 _casting_sid 遍历主动格：匹配 = 金描边 + 常亮；其余 = 压暗（仅在瞄准中压暗，常态复位 1.0）
func _apply_casting_decor() -> void:
	if _casting_tween != null:
		_casting_tween.kill()
	_casting_tween = null
	if _casting_decor != null and is_instance_valid(_casting_decor):
		_casting_decor.queue_free()
	_casting_decor = null
	if _active_grid == null:
		return
	for cell: Control in _active_grid.get_children():
		if not is_instance_valid(cell) or cell.is_queued_for_deletion():
			continue   # open_unit 重建期旧单元尚未出帧释放：跳过，防描边挂到将死单元/压暗计数虚高
		var is_casting := _casting_sid != "" and str(cell.get_meta("sid", "")) == _casting_sid
		cell.modulate.a = 1.0 if is_casting else (0.55 if _casting_sid != "" else 1.0)
		if is_casting:
			_casting_decor = _mk_casting_border(cell)


## 施法选中态金色描边：Panel 全幅覆盖 + 透明底 3px 琥珀金边框（与单位瞄准框同色呼应），
## create_tween 呼吸脉冲（alpha 0.55↔1.0，约 1.4s 周期）；装饰层不透事件，整格悬停/点击归单元
func _mk_casting_border(cell: Control) -> Panel:
	var p := Panel.new()
	p.set_anchors_preset(Control.PRESET_FULL_RECT)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.set_border_width_all(3)
	sb.border_color = Color(1.0, 0.78, 0.30, 0.95)
	sb.set_corner_radius_all(8)
	p.add_theme_stylebox_override("panel", sb)
	cell.add_child(p)
	_casting_tween = cell.create_tween().set_loops()
	_casting_tween.tween_method(func(a: float) -> void: sb.border_color.a = a,
		0.55, 1.0, 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_casting_tween.tween_method(func(a: float) -> void: sb.border_color.a = a,
		1.0, 0.55, 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return p


# ---------------- 交互：悬停 tooltip + 点击钉住二级信息卡 ----------------

## 单元交互统一入口：悬停出 tooltip（跟随鼠标），点击把信息卡钉在单元附近（再点收起）
func _bind_cell_interact(cell: Control, title: String, lines: Array) -> void:
	cell.set_meta("tip_title", title)
	cell.set_meta("tip_lines", lines)
	TipLayer.bind(_tip_layer(), cell, title, lines)
	cell.gui_input.connect(_on_cell_gui.bind(cell))


## 主动技能单元交互（2026-12-02 交互重构）：悬停出二级信息卡（与被动同），点击 = 发起施法——
## 守卫（状态/冷却/MP/canto）全在 main._on_drawer_skill_clicked，此处只透传技能定义
func _bind_cell_cast(cell: Control, title: String, lines: Array, def: Dictionary) -> void:
	TipLayer.bind(_tip_layer(), cell, title, lines)
	cell.gui_input.connect(func(event: InputEvent) -> void:
		if not (event is InputEventMouseButton and event.pressed \
				and event.button_index == MOUSE_BUTTON_LEFT):
			return
		cell.accept_event()   # 不透给棋盘/抽屉收起
		if main != null:
			main._on_drawer_skill_clicked(def))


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
