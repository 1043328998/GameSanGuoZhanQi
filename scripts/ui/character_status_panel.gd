class_name CharacterStatusPanel
extends Node
## 角色信息抽屉·中区（2026-11-02 整合图定版）：属性+天赋区，全部槽位按整合图实测锚定
## （相对中区容器，容器 = 窗口宽 0.3433~0.6157、整高）。底板归抽屉窗口根统一整合图，本区透明。
##   6 小横槽（2列×3行）= 攻/射程/生命恢复 与 防/移/法力恢复（2026-11-28：射程槽文本化，
##   「菱形N格/十字N格/弓兵N格」，口径同设计表；生命恢复随 hp_regen 装配实际生效）
##   圆形槽         = 单位天赋图标（多条天赋时点击圆环循环切换）
##   圆右宽槽       = 天赋效果描述（名称+正文）
##   底宽槽         = Buff 信息栏（2026-11-08 右区迁入）：状态前缀 + 增益绿框/减益红框芯片
##                  （图标 + 剩余回合角标 + 名称小字），悬停 tooltip 看效果/来源/描述
## 窗口开关/单位绑定在 CharacterInfoWindow；本类只负责中区内容构建与填充。
## 构建：status = CharacterStatusPanel.new(); status.main = main; status.tr = main.text_db
##        status.icon_db = main.icon_db; status.build(parent)；status.open_unit(u) / open(data) / close_panel()

# 属性图标 id（IconDB.CATEGORY_STATS 目录）→ 中文名（2026-11-15：射程槽下线，
# 新增 生命恢复/法力恢复；两恢复槽图标 2026-11-28 补齐：hp_regen 医疗十字 / mp_regen 水滴）
const STAT_CN := {
	"atk": "攻击", "def": "防御", "range": "射程", "move": "移动",
	"hp_regen": "生命恢复", "mp_regen": "法力恢复",
}
const STAT_IDS: Array[String] = ["atk", "def", "range", "move", "hp_regen", "mp_regen"]

# 槽位锚定表（相对中区容器；读自整合图像素 ÷ 有效画面 5412×1556）
# 6 属性槽：左列 0.0448~0.4570，右列 0.5250~0.9563；三行 0.1285~0.2262 / 0.2596~0.3702 / 0.3933~0.4936
const SLOT_COLS := [Vector2(0.0448, 0.4570), Vector2(0.5250, 0.9563)]
const SLOT_ROWS := [Vector2(0.1285, 0.2262), Vector2(0.2596, 0.3702), Vector2(0.3933, 0.4936)]
# 槽位排布（从左到右、从上到下）：攻/射程｜防/移｜生命恢复/法力恢复（技巧槽随暴击体系移除，换射程槽，2026-11-20）
const SLOT_STATS := [["atk", "range", "hp_regen"], ["def", "move", "mp_regen"]]
const ANCHOR_TALENT_CIRCLE := Vector4(0.0558, 0.5428, 0.2324, 0.7126)   # 天赋圆环
const ANCHOR_TALENT_DESC := Vector4(0.2790, 0.5583, 0.9970, 0.7249)     # 天赋描述宽槽
## 底宽槽（0.7661~0.9280）：2026-11-08 起 = Buff 信息栏（ANCHOR_BARS 锚点沿用本常量）
const ANCHOR_BARS := Vector4(0.0468, 0.7661, 0.9813, 0.9280)
# Buff 栏口径
const BUFF_CHIP := 56                 # 芯片边长（1080p px）
const BUFF_CAPTION_FONT := 14         # 芯片下名称小字
const BUFF_CAPTION_CHARS := 4         # 名称截断长度
const BUFF_MAX_VISIBLE := 6           # 最多直显芯片数，溢出合并「+N」

var main: Main
var tr: TextDB
var icon_db: IconDB

var panel: Control                # 中区根（透明，锚满 Region 容器）
var _stat_values: Dictionary = {} # stat_id -> Label
var _talent_chip: PanelContainer  # 天赋圆环内图标芯片（点击循环切换）
var _talent_icon: TextureRect
var _talent_glyph: Label          # 无图时的首字占位
var _talent_name: Label
var _talent_desc: RichTextLabel   # 富文本（数字标红 / 可写 BBCode，经 RichText.to_bbcode 预加工）
var _talents: Array = []          # 当前单位天赋集 [{name, desc, icon}]
var _talent_idx := 0
# Buff 信息栏（底宽槽）：前缀 + 芯片列 + 空态文案
var _buff_prefix: Label
var _buff_box: HBoxContainer
var _buff_empty: Label
var _pinned_tip: Control = null   # 当前钉住 tooltip 的芯片（点击二态切换）


func build(parent: Node) -> void:
	panel = Control.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.visible = false
	parent.add_child(panel)

	# 6 属性槽：图标芯片 + 名称/数值（行内 HBox，槽内小内缩防压框饰）
	for col in 2:
		for row in 3:
			var stat_id: String = SLOT_STATS[col][row]
			if stat_id == "":
				continue   # 兼容占位：当前 6 槽全排满，留空分支备用
			var slot := Control.new()
			_apply_anchor(slot, Vector4(SLOT_COLS[col].x, SLOT_ROWS[row].x,
				SLOT_COLS[col].y, SLOT_ROWS[row].y))
			panel.add_child(slot)
			var row_box := HBoxContainer.new()
			row_box.set_anchors_preset(Control.PRESET_FULL_RECT)
			row_box.anchor_left = 0.03
			row_box.anchor_right = 0.97
			row_box.anchor_top = 0.06
			row_box.anchor_bottom = 0.94
			row_box.add_theme_constant_override("separation", UITheme.SPX(6))
			slot.add_child(row_box)
			var chip := PanelContainer.new()
			chip.custom_minimum_size = Vector2(UITheme.SPX(20), UITheme.SPX(20))
			chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			chip.add_theme_stylebox_override("panel", UITheme.chip_style(Color(0.10, 0.12, 0.10), Color(0, 0, 0, 0)))
			# 图标：stats 目录正式图（六枚已齐，2026-11-28）；缺失时回退中文首字占位
			var tex := icon_db.get_icon(IconDB.CATEGORY_STATS, stat_id)
			if tex != null:
				var icon := TextureRect.new()
				icon.set_anchors_preset(Control.PRESET_FULL_RECT)
				icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				icon.texture = tex
				chip.add_child(icon)
			else:
				var glyph := Label.new()
				glyph.set_anchors_preset(Control.PRESET_FULL_RECT)
				glyph.text = STAT_CN[stat_id].substr(0, 1)
				glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				glyph.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
				glyph.add_theme_color_override("font_color", Color(0.85, 0.88, 0.85))
				chip.add_child(glyph)
			row_box.add_child(chip)
			var texts := VBoxContainer.new()
			texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			texts.add_theme_constant_override("separation", 0)
			row_box.add_child(texts)
			var cn := _mk_label(STAT_CN[stat_id], UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
			texts.add_child(cn)
			# 数值用富文本：防御槽要叠加地形加成绿字后缀（+N），buff 修正着色经 BBCode
			var val := RichTextLabel.new()
			val.bbcode_enabled = true
			val.scroll_active = false
			val.autowrap_mode = TextServer.AUTOWRAP_OFF
			val.fit_content = true
			val.mouse_filter = Control.MOUSE_FILTER_IGNORE
			val.add_theme_font_size_override("normal_font_size", UITheme.FONT_BODY)
			val.add_theme_color_override("default_color", UITheme.COLOR_TEXT)
			val.text = "-"
			_stat_values[stat_id] = val
			texts.add_child(val)

	# 天赋圆环：图标芯片（点击循环切换多条天赋）
	var circle := Control.new()
	_apply_anchor(circle, ANCHOR_TALENT_CIRCLE)
	circle.mouse_filter = Control.MOUSE_FILTER_STOP   # 接收点击
	circle.gui_input.connect(_on_talent_cycle)
	panel.add_child(circle)
	_talent_chip = PanelContainer.new()
	_talent_chip.set_anchors_preset(Control.PRESET_FULL_RECT)
	_talent_chip.anchor_left = 0.07
	_talent_chip.anchor_right = 0.93
	_talent_chip.anchor_top = 0.07
	_talent_chip.anchor_bottom = 0.93
	# 芯片底透明（2026-11-21）：图标已挂圆形 SDF 遮罩，四角透明处若垫深色底会呈"黑方块"——
	# 圆环槽内只留图标本体，透出的部分显示抽屉面板底
	_talent_chip.add_theme_stylebox_override("panel", UITheme.chip_style(Color(0, 0, 0, 0), Color(0, 0, 0, 0)))
	circle.add_child(_talent_chip)
	_talent_icon = TextureRect.new()
	_talent_icon.set_anchors_preset(Control.PRESET_FULL_RECT)
	_talent_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_talent_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	# 圆形遮挡（2026-11-21）：图标为满幅方形像素图，圆环槽内四角超框——
	# 复用头像同款圆角 SDF 材质，radius=0.5 即内切正圆，窄羽化保像素边缘利落
	_talent_icon.material = UITheme.make_edge_fade_material(0.10, 0.5)
	_talent_chip.add_child(_talent_icon)
	_talent_glyph = Label.new()
	_talent_glyph.set_anchors_preset(Control.PRESET_FULL_RECT)
	_talent_glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_talent_glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_talent_glyph.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	_talent_glyph.add_theme_color_override("font_color", Color(0.12, 0.09, 0.04))
	_talent_chip.add_child(_talent_glyph)

	# 天赋描述宽槽：名称 + 正文（自动换行）
	var desc_box := Control.new()
	_apply_anchor(desc_box, ANCHOR_TALENT_DESC)
	panel.add_child(desc_box)
	var desc_v := VBoxContainer.new()
	desc_v.set_anchors_preset(Control.PRESET_FULL_RECT)
	desc_v.anchor_left = 0.02
	desc_v.anchor_right = 0.98
	desc_v.anchor_top = 0.04
	desc_v.anchor_bottom = 0.96
	desc_v.add_theme_constant_override("separation", 2)
	desc_box.add_child(desc_v)
	_talent_name = _mk_label("", UITheme.FONT_BODY, Color(0.95, 0.90, 0.70))
	desc_v.add_child(_talent_name)
	_talent_desc = RichTextLabel.new()
	_talent_desc.bbcode_enabled = true
	_talent_desc.scroll_active = false
	_talent_desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_talent_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_talent_desc.add_theme_font_size_override("normal_font_size", UITheme.FONT_NOTE)
	_talent_desc.add_theme_color_override("default_color", UITheme.COLOR_TEXT)
	_talent_desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_talent_desc.clip_contents = true   # 描述超长时只裁切槽内，不越框绘制（保底）
	desc_v.add_child(_talent_desc)

	# 中区下方底宽槽（ANCHOR_BARS）：Buff 信息栏（2026-11-08，右区迁入）
	var buff_slot := Control.new()
	_apply_anchor(buff_slot, ANCHOR_BARS)
	panel.add_child(buff_slot)
	var buff_row := HBoxContainer.new()
	buff_row.set_anchors_preset(Control.PRESET_FULL_RECT)
	buff_row.anchor_left = 0.01
	buff_row.anchor_right = 0.99
	buff_row.anchor_top = 0.04
	buff_row.anchor_bottom = 0.96
	buff_row.add_theme_constant_override("separation", UITheme.SPX(8))
	buff_slot.add_child(buff_row)
	_buff_prefix = _mk_label(tr.plain("drawer.prefix.status"), UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
	buff_row.add_child(_buff_prefix)
	_buff_box = HBoxContainer.new()
	_buff_box.add_theme_constant_override("separation", UITheme.SPX(8))
	buff_row.add_child(_buff_box)
	_buff_empty = _mk_label(tr.plain("drawer.buff.empty"), UITheme.FONT_NOTE, UITheme.COLOR_TEXT_DIM)
	_buff_empty.set_anchors_preset(Control.PRESET_FULL_RECT)
	_buff_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_buff_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	buff_slot.add_child(_buff_empty)


## 数据字典填充（演示/外部组装用；字段缺省容错；身份字段在左区展示，此处忽略）
func open(data: Dictionary) -> void:
	var stats: Dictionary = data.get("stats", {})
	# 射程槽文本化（2026-11-28 设计表口径）：数字 + 形状 → 「菱形N格/十字N格/弓兵N格」
	var range_txt := _range_text(str(data.get("range_pattern", "diamond")), int(stats.get("range", 1)))
	for stat_id in STAT_IDS:
		_stat_values[stat_id].text = range_txt if stat_id == "range" else str(stats.get(stat_id, "-"))
		# 演示数据无基础值对照，一律默认色（变色走 open_unit 的 eff/base 对照）
		_stat_values[stat_id].add_theme_color_override("default_color", UITheme.COLOR_TEXT)
	_talents = data.get("talents", [])
	_talent_idx = 0
	_render_talent()
	_render_buffs(null)
	panel.visible = true


## 单位直接打开（游戏主入口）：生效值取 eff_*（与旧抽屉口径一致；身份行在左区）
## 法力恢复 = 回蓝公式（max_mp×10% 缓慢恢复 + 被动加成），无蓝单位（max_mp=0）显示 0
## 防御槽附加地形加成绿字 +N：terrains.json defense_bonus（单位所在格），口径同 combat_resolver（仅 1×1 体型生效）
func open_unit(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	var mp_regen := 0
	if u.max_mp > 0 and main != null and main.ai != null:
		mp_regen = main.ai.mp_regen_amount(u)
	var stats := {"atk": u.eff_atk(), "def": u.eff_def(), "range": u.range,
		"move": u.eff_move(), "hp_regen": u.hp_regen, "mp_regen": mp_regen}
	# 基础值对照：生效值（eff）偏离基础值 = 处于增益/减益，数值变色（提升绿/削弱红），持平恢复默认色
	var bases := {"atk": u.atk, "def": u.def, "range": u.range,
		"move": u.move, "hp_regen": u.hp_regen, "mp_regen": mp_regen}
	# 地形防御加成：单位所在格 defense_bonus；与结算同口径仅 1×1 体型享受（2×2/3×3 结算恒为 0）
	var terrain_def := 0
	if u.size == 1 and main != null and main.board != null:
		terrain_def = main.board.terrain_defense(u)
	# 久经沙场光环（ally_defense）：菱形1格内友方提供的动态防御，结算时才叠加（combat_resolver 三处），
	# 与地形同属"不进单位属性"的 situational 加成——面板按同口径绿色 +N 后缀实时显示（2026-11-29 实报修复：
	# 张奇召唤剑卫后防御槽仍显示基础值，玩家误以为天赋未生效）
	var aura_def := 0
	if main != null and main.abilities != null:
		aura_def = main.abilities.ally_def_bonus(u)
	for stat_id in STAT_IDS:
		var eff := int(stats[stat_id])
		var base := int(bases[stat_id])
		if stat_id == "def":
			_stat_values[stat_id].text = _def_value_bb(eff, base, terrain_def + aura_def)
		elif stat_id == "range":
			# 射程槽文本化：数字 + range_pattern → 「菱形N格/十字N格/弓兵N格」（设计表口径）
			_stat_values[stat_id].text = _range_text(u.range_pattern, u.range)
			_stat_values[stat_id].add_theme_color_override("default_color", _stat_delta_color(eff, base))
		else:
			_stat_values[stat_id].text = str(eff)
			_stat_values[stat_id].add_theme_color_override("default_color", _stat_delta_color(eff, base))
	_talents = collect_talents(main, u)
	_talent_idx = 0
	_render_talent()
	_render_buffs(u)
	panel.visible = true


func close_panel() -> void:
	if _pinned_tip != null and _tip_layer() != null:
		_tip_layer().hide_tip()
	_pinned_tip = null
	panel.visible = false


## 射程文本化（设计表口径，2026-11-28 属性面板射程槽数字 → 文本）：数字 + range_pattern →
## diamond=菱形N格 / cross=十字N格 / hollow_diamond=弓兵N格（菱形N镂空内圈，弓兵兵种）/ ring=环形N格；
## 未知/空形状回退菱形（Rules.norm_range_pattern 同口径）
static func _range_text(pattern: String, rng: int) -> String:
	match Rules.norm_range_pattern(pattern):
		"cross":
			return "十字%d格" % rng
		"hollow_diamond":
			return "弓兵%d格" % rng
		"ring":
			return "环形%d格" % rng
	return "菱形%d格" % rng


## 属性数值颜色：生效值高于基础值 = 增益（绿），低于 = 减益（红），持平 = 默认正文色
static func _stat_delta_color(eff: int, base: int) -> Color:
	if eff > base:
		return UITheme.COLOR_STAT_UP
	if eff < base:
		return UITheme.COLOR_STAT_DOWN
	return UITheme.COLOR_TEXT


## 防御槽数值富文本：eff 数值按 buff 修正着色（同 _stat_delta_color），地形/天赋光环等 situational
## 加成以绿色 +N 后缀另显（均不进单位属性，故只做后缀不并入数字；suffix ≤ 0 时不显示）
static func _def_value_bb(eff: int, base: int, situational_def: int) -> String:
	var num := str(eff)
	if eff > base:
		num = "[color=#%s]%d[/color]" % [UITheme.COLOR_STAT_UP.to_html(false), eff]
	elif eff < base:
		num = "[color=#%s]%d[/color]" % [UITheme.COLOR_STAT_DOWN.to_html(false), eff]
	if situational_def > 0:
		num += " [color=#%s]+%d[/color]" % [UITheme.COLOR_STAT_UP.to_html(false), situational_def]
	return num


# ---------------- 天赋（圆环 + 描述槽；多条天赋点击圆环循环） ----------------

## 点击圆环：多条天赋时循环切换，描述同步更新（单条/无天赋不响应）
func _on_talent_cycle(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _talents.size() > 1:
			_talent_idx = (_talent_idx + 1) % _talents.size()
			_render_talent()


## 渲染当前天赋：图标（无图首字占位）+ 名称 + 描述
func _render_talent() -> void:
	if _talents.is_empty():
		_talent_icon.texture = null
		_talent_glyph.text = "—"
		_talent_name.text = ""
		_talent_desc.text = ""
		return
	var raw: Variant = _talents[_talent_idx]
	# 容错：open() 是演示/外部组装入口，可能传入裸字符串（如 classes.json 的 func id），收敛为字典条目
	var t: Dictionary = raw if raw is Dictionary else {"name": str(raw)}
	var tname := str(t.get("name", ""))
	_talent_name.text = tname
	_talent_desc.text = RichText.to_bbcode(str(t.get("desc", "")))
	# 超框治理：先复位正文字号，再延迟一帧按实际槽高逐级缩字（容长描述如护卫 30 字）
	_talent_desc.add_theme_font_size_override("normal_font_size", UITheme.FONT_NOTE)
	_fit_talent_desc.call_deferred()
	var tex: Texture2D = icon_db.get_icon(str(t.get("cat", IconDB.CATEGORY_TALENTS)), str(t.get("icon", ""))) \
		if icon_db != null else null
	if tex != null:
		_talent_icon.texture = tex
		_talent_glyph.text = ""
	else:
		_talent_icon.texture = null
		# emoji 配置值直显（与 IconField 预览/能力管理器同口径）；否则首字兜底
		var ticon := str(t.get("icon", ""))
		_talent_glyph.text = ticon if (ticon != "" 				and IconDB.classify_value(ticon) == IconDB.ValueKind.GLYPH) 			else (icon_db.first_char(tname) if icon_db != null else "?")


## 描述正文自适应缩字：内容高于槽内可用高时，正文字号 FONT_NOTE 逐级 -2 直至放下（下限 -8）；
## RichTextLabel 关闭滚动，缩字失败仍有 clip_contents 保底不越框。槽尚未布局（size=0）时次帧重试。
var _fit_desc_retries := 0

func _fit_talent_desc() -> void:
	if not is_instance_valid(_talent_desc):
		return
	var avail := _talent_desc.size.y
	if avail <= 0.0:
		if _fit_desc_retries < 3:
			_fit_desc_retries += 1
			_fit_talent_desc.call_deferred()
		return
	_fit_desc_retries = 0
	var fs: int = UITheme.FONT_NOTE
	while fs > UITheme.FONT_NOTE - 8 and _talent_desc.get_content_height() > avail:
		fs -= 2
		_talent_desc.add_theme_font_size_override("normal_font_size", fs)


## 收集单位天赋：[{name, desc}]——unit.talents（出厂已含角色固有 + 成长线授予）+ classes.json effects（职业触发规则）
## 表现层优先级：单位天赋永远排最前（默认首条即显示天赋本名）；职业触发规则殿后；同名去重
static func collect_talents(m: Main, u: Unit) -> Array:
	var out: Array = []
	var class_out: Array = []
	var seen := {}
	# 职业触发类规则（classes.json effects，底层规则挂载点，不在角色层）
	var cdef: Dictionary = m.class_defs.get(u.class_id, {})
	for eff: Variant in cdef.get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		var info: Array = _ability_effect_info(m, str(eff.get("func", "")), eff)
		if info.is_empty() or seen.has(info[0]):
			continue
		seen[info[0]] = true
		class_out.append({"name": info[0], "desc": info[1], "icon": _configured_icon(eff as Dictionary, u.class_id),
			"cat": IconDB.CATEGORY_SKILLS})
	for tid: Variant in u.talents:
		var raw: Dictionary = m.talent_defs.get(str(tid), {})
		if raw.is_empty():
			continue
		var rank := maxi(1, int(u.talents[tid]))
		var tdef: Dictionary = AbilityConfig.effective(raw, rank)
		# 表现层以天赋条目为最高优先级：effects 只是逻辑层挂载点，不在面板展开为通用条目
		# （否则天赋本名/描述/图标被吞：含不畏死曾被同名职业护卫去重消失，异域之箭曾显示成通用击退）
		var tname := str(tdef.get("name", ""))
		if tname == "":
			tname = _ability_type_name(m, str(tdef.get("type", "")))
		if rank >= 2:
			tname += _rank_suffix(rank)
		if seen.has(tname):
			continue
		seen[tname] = true
		out.append({"name": tname, "desc": _fill_desc_params(str(tdef.get("desc", "")), tdef), "icon": _configured_icon(raw, str(tid)),
			"cat": IconDB.CATEGORY_TALENTS})
	return out + class_out


## 图标 id 回退：策划表 "icon" 字段非空优先（天赋支持 "_pool/<名>" 直指备用池），缺省 fallback 约定
static func _configured_icon(def: Dictionary, fallback: String) -> String:
	var icon := str(def.get("icon", ""))
	return icon if icon != "" else fallback


static func _rank_suffix(rank: int) -> String:
	const NUM := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ", "Ⅴ", "Ⅵ", "Ⅶ", "Ⅷ", "Ⅸ", "Ⅹ"]
	return NUM[clampi(rank - 1, 0, 9)]


static func _fill_desc_params(desc: String, d: Dictionary) -> String:
	var out := desc
	for k: Variant in d:
		var v: Variant = d[k]
		if typeof(v) == TYPE_STRING or typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			# 整数化显示：JSON 读入的 3.0 渲染为 "3" 而非 "3.0"
			var sv := str(v)
			if typeof(v) == TYPE_FLOAT and float(v) == floor(float(v)):
				sv = str(int(v))
			out = out.replace("{%s}" % str(k), sv)
			if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
				# 百分比约定：{key×100} → 数值×100 取整（含不畏死 heal_scale/医药世家 scale 描述用）
				out = out.replace("{%s×100}" % str(k), str(int(round(float(v) * 100))))
	return out


static func _ability_type_name(m: Main, t: String) -> String:
	var key := "drawer.talent.type." + t
	if t == "charge_per_step":
		key = "drawer.talent.type.charge"
	return m.text_db.plain(key) if m.text_db.has(key) else t


static func _ability_effect_info(m: Main, func_id: String, eff: Dictionary) -> Array:
	var tr2 := m.text_db
	match func_id:
		"guard":
			return [tr2.plain("drawer.talent.fx.guard.name"),
				tr2.plain("drawer.talent.fx.guard.desc", {"n": int(eff.get("radius", 1))})]
		"followup_damage":
			return [tr2.plain("drawer.talent.fx.followup_damage.name"),
				tr2.plain("drawer.talent.fx.followup_damage.desc", {"n": int(eff.get("fixed", 0))})]
		"followup_lowest":
			return [tr2.plain("drawer.talent.fx.followup_lowest.name"),
				tr2.plain("drawer.talent.fx.followup_lowest.desc",
					{"n": int(eff.get("radius", 1)), "m": int(eff.get("fixed", 0))})]
		"splash_damage":
			return [tr2.plain("drawer.talent.fx.splash_damage.name"),
				tr2.plain("drawer.talent.fx.splash_damage.desc",
					{"n": int(eff.get("radius", 1)), "m": int(eff.get("fixed", 0))})]
		"knockback":
			return [tr2.plain("drawer.talent.fx.knockback.name"),
				tr2.plain("drawer.talent.fx.knockback.desc",
					{"threshold": int(eff.get("threshold", 0)), "n": int(eff.get("distance", 1))})]
	return []


# ---------------- Buff 信息栏（底宽槽；2026-11-08 自右区迁入） ----------------

## 渲染单位 buff 芯片列（全量重建）：增益绿框/减益红框 + 剩余回合角标 + 名称小字；
## 超出 BUFF_MAX_VISIBLE 合并「+N」芯片（tooltip 列出全部）；无 buff 显示空态文案
func _render_buffs(u: Unit) -> void:
	_pinned_tip = null   # 重建前清钉住态（旧单元即将释放）
	for child in _buff_box.get_children():
		child.queue_free()
	var buffs: Array = u.buffs if u != null and is_instance_valid(u) else []
	_buff_prefix.visible = not buffs.is_empty()
	_buff_empty.visible = buffs.is_empty()
	if buffs.is_empty():
		return
	var shown: Array = buffs.slice(0, BUFF_MAX_VISIBLE)
	for b: BattleBuff in shown:
		_buff_box.add_child(_make_buff_item(b, u))
	if buffs.size() > BUFF_MAX_VISIBLE:
		var more := _make_icon_chip("", "", tr.plain("drawer.skill.more", {"n": buffs.size() - BUFF_MAX_VISIBLE}),
			Color(0.5, 0.5, 0.52), "", BUFF_CHIP)
		var lines: Array = []
		for b: BattleBuff in buffs:
			lines.append("%s（%s）" % [str(b.def.get("name", b.id)), _buff_effect_text(b.def)])
		var more_item := _make_item_wrap(more)
		_bind_buff_interact(more_item, tr.plain("drawer.prefix.status"), lines)
		_buff_box.add_child(more_item)


## 单个 buff = 芯片 + 下方名称小字（截断 BUFF_CAPTION_CHARS 字）；悬停/点击均可出二级信息
## u = buff 携带者（描述【/…/】取自身属性时做上下文；DoT 取施加者快照用 buff 实例本身）
func _make_buff_item(b: BattleBuff, u: Unit) -> Control:
	var bname := str(b.def.get("name", b.id))
	var border := Color(1.0, 0.45, 0.40) if bool(b.def.get("params", {}).get("debuff", false)) \
		else Color(0.35, 0.80, 0.35)
	var lines: Array = [_buff_effect_text(b.def),
		tr.plain("drawer.buff.tooltip", {"name": bname, "effects": _buff_effect_text(b.def),
			"n": b.remaining, "src": b.source})]
	if str(b.def.get("description", "")) != "":
		lines.append({"text": AbilityDesc.format(str(b.def["description"]), u, b), "rich": true})
	var chip := _make_icon_chip(IconDB.CATEGORY_BUFFS, b.id, bname, border, str(b.remaining), BUFF_CHIP,
		str(b.def.get("icon", "")))
	var item := _make_item_wrap(chip, bname)
	_bind_buff_interact(item, bname, lines)
	return item


## 芯片 + 名称小字的竖排包装（芯片正方形、caption 截断，整体高 = BUFF_CHIP + 小字行）
## 整件作为悬停/点击单元：芯片与小字 IGNORE，事件归本件
func _make_item_wrap(chip: Control, caption := "") -> Control:
	var item := VBoxContainer.new()
	item.add_theme_constant_override("separation", 2)
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_child(chip)
	if caption != "":
		var cap := _mk_label(caption.substr(0, BUFF_CAPTION_CHARS) + ("…" if caption.length() > BUFF_CAPTION_CHARS else ""),
			BUFF_CAPTION_FONT, UITheme.COLOR_TEXT_DIM)
		cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item.add_child(cap)
	return item


## buff 单元交互：悬停出 tooltip（跟随鼠标），点击钉在单元附近（再点收起）
func _bind_buff_interact(item: Control, title: String, lines: Array) -> void:
	item.set_meta("tip_title", title)
	item.set_meta("tip_lines", lines)
	TipLayer.bind(_tip_layer(), item, title, lines)
	item.gui_input.connect(_on_buff_gui.bind(item))


func _on_buff_gui(event: InputEvent, item: Control) -> void:
	if not (event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT):
		return
	var layer := _tip_layer()
	if layer == null:
		return
	item.accept_event()
	if _pinned_tip == item and layer.is_pin_showing():
		layer.hide_tip()
		_pinned_tip = null
	else:
		layer.show_tip_at(str(item.get_meta("tip_title")),
			item.get_meta("tip_lines"), item.get_global_rect())
		_pinned_tip = item


## tooltip 层（main/hud 缺省时静默降级，与 SkillPanel 同口径）
func _tip_layer() -> TipLayer:
	return main.hud.tip_layer if main != null and main.hud != null else null


## 图标芯片：正式图 → 占位底色+首字；语义边框（增益/减益）+ 可选角标（剩余回合，右下）
func _make_icon_chip(category: String, id: String, display_name: String,
		border_color: Color, badge: String, size: int, icon_value := "") -> PanelContainer:
	var chip := PanelContainer.new()
	chip.custom_minimum_size = Vector2(size, size)
	var tex: Texture2D = icon_db.get_configured(category, icon_value, id) 		if icon_db != null and category != "" else null
	var bg := Color(0.10, 0.12, 0.10) if tex != null else \
		(icon_db.placeholder_color(category, id) if icon_db != null else Color(0.5, 0.5, 0.5))
	chip.add_theme_stylebox_override("panel", UITheme.chip_style(bg, border_color))
	if tex != null:
		var icon := TextureRect.new()
		icon.texture = tex
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.set_anchors_preset(Control.PRESET_FULL_RECT)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE   # 装饰不透事件，悬停归芯片
		chip.add_child(icon)
	else:
		var ch := Label.new()
		# emoji 配置值直显（与 IconField 预览/能力管理器同口径）；否则首字兜底
		ch.text = icon_value if (icon_value != "" 				and IconDB.classify_value(icon_value) == IconDB.ValueKind.GLYPH) 			else (icon_db.first_char(display_name) if icon_db != null else "?")
		ch.add_theme_font_size_override("font_size", max(12, size - UITheme.SPX(7)))
		ch.add_theme_color_override("font_color", Color(0.12, 0.09, 0.04))
		ch.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ch.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ch.set_anchors_preset(Control.PRESET_FULL_RECT)
		ch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(ch)
	if badge != "":
		var badge_l := Label.new()
		badge_l.text = badge
		badge_l.add_theme_font_size_override("font_size", UITheme.SPX(9))
		badge_l.add_theme_color_override("font_color", Color(1.0, 0.95, 0.75))
		badge_l.set_anchors_preset(Control.PRESET_FULL_RECT)
		badge_l.offset_left = 3
		badge_l.offset_top = 3
		badge_l.offset_right = -3
		badge_l.offset_bottom = -3
		badge_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		badge_l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		badge_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(badge_l)
	return chip


## buff 效果文本：add → 攻+3；mul → 攻×1.2；顿号相连（stat 短称走 TextDB）
func _buff_effect_text(bdef: Dictionary) -> String:
	var stat_cn := {"atk": tr.plain("drawer.stat.atk.short"), "def": tr.plain("drawer.stat.def.short"),
		"range": tr.plain("drawer.stat.range.short")}
	var parts: Array[String] = []
	for m: Variant in bdef.get("gameplay", {}).get("modifiers", []):
		if typeof(m) != TYPE_DICTIONARY:
			continue
		var cn: String = stat_cn.get(str(m.get("stat", "")), "?")
		if str(m.get("op", "add")) == "mul":
			parts.append("%s×%.1f" % [cn, float(m.get("value", 1.0))])
		else:
			parts.append("%s%+d" % [cn, int(m.get("value", 0))])
	return "、".join(parts)


# ---------------- 内部构建 ----------------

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


func _mk_label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l
