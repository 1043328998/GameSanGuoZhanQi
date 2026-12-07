class_name ForecastPanel
extends Node
## 天地劫式战斗预估面板（Step 2.6 后半从 main.gd 迁出）：顶部居中三栏 攻击方 | 伤害结算 | 受击方。
## 整体 mouse_filter=IGNORE：只读不写，不拦截棋盘点击。
## 构建由 build(ui_layer) 完成（main._setup_ui 调用）；数据更新走 update_* 方法；
## 公式经注入的 resolver，aoe 命中集经注入的 targeting（预览与结算同函数）；队伍标记读 main。

var main: Main
var targeting: Targeting
var resolver: CombatResolver
var executor: SkillExecutor   # 阶段 A 接线：伤害/治疗效果参数统一经 damage_params_of/heal_power_of 取（表驱动）

var panel: PanelContainer
var atk_card: Dictionary = {}    # 左卡部件（panel/style/name/stats/hp_text/bar/remain/dmg_seg/dmg_label/badge/portrait/portrait_fb/strip）
var def_card: Dictionary = {}    # 右卡部件
var vs: Label                     # 中栏：VS 标志（仅表达双方交战，不承担伤害数字）
var info: Label                   # 中栏第二行：技能名 / aoe 命中预览等补充文字
var _fade: Tween = null           # P2 淡入动画：show() 120ms 透明度 0→1（悬停高频触发，先杀旧 tween）
var _at_top := true               # 当前是否顶部定位（place_avoid 在顶部/底部间翻转，避免压住指向目标）

# 面板几何常量（与 build 内的 offsets 同源；避让定位复用，勿与 build 字面量漂移）
const PANEL_HALF_W := 620.0       # 面板半宽（build offset ±620）
const PANEL_TOP := 67.0           # 顶部定位时顶缘下移（避让顶部 hint_label）
const PANEL_H := 293.0            # 面板高（build offset_bottom 360 - 67）
const EDGE_GAP := 27.0            # 与遮挡物之间的呼吸距（同 main._ensure_unit_visible 口径）


## 面板装配（原 main._setup_ui 的预估面板段）：双卡 + 中栏，挂到传入的 ui_layer
func build(ui_layer: CanvasLayer) -> void:
	panel = PanelContainer.new()
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 面板只读，不吃鼠标事件
	panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	# P1 锚点修复：offset 代替 position（窗口 resize 后不重排错位）；下移避让顶部 hint_label
	# P2 卡片加宽（240→264，右侧头像位）：面板半宽 350 → 372
	panel.offset_left = -PANEL_HALF_W
	panel.offset_right = PANEL_HALF_W
	panel.offset_top = PANEL_TOP
	panel.offset_bottom = PANEL_TOP + PANEL_H
	panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	UITheme.apply_chrome(panel)
	var fc_hbox := HBoxContainer.new()
	fc_hbox.add_theme_constant_override("separation", 27)
	fc_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(fc_hbox)

	# 左卡：攻击方；右卡：受击方（由 _build_card 统一构建）
	atk_card = _build_card()
	fc_hbox.add_child(atk_card["panel"])

	# 中栏：第一行 "VS" 标志；第二行 info（aoe 命中预览等补充文字，默认隐藏）
	var fc_mid := VBoxContainer.new()
	fc_mid.custom_minimum_size = Vector2(200, 217)
	fc_mid.alignment = BoxContainer.ALIGNMENT_CENTER
	fc_mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc_hbox.add_child(fc_mid)
	vs = Label.new()
	vs.text = "VS"
	vs.add_theme_font_size_override("font_size", UITheme.SPX(22))
	vs.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	vs.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc_mid.add_child(vs)
	info = Label.new()
	info.add_theme_font_size_override("font_size", UITheme.SPX(16))
	info.add_theme_color_override("font_color", Color(0.92, 0.92, 0.88))
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.visible = false
	fc_mid.add_child(info)

	def_card = _build_card()
	fc_hbox.add_child(def_card["panel"])
	ui_layer.add_child(panel)


func show() -> void:
	if panel == null or panel.visible:
		return  # 已可见：内容已由 update_* 原地更新，重启淡入只会让面板反复从透明闪入（悬停高频触发）
	# P2 浮层淡入：120ms 透明度 0→1（TRANS_QUAD/EASE_OUT 全 UI 动效统一口径）
	if _fade != null:
		_fade.kill()
	panel.modulate.a = 0.0
	panel.visible = true
	_fade = panel.create_tween()
	_fade.tween_property(panel, "modulate:a", 1.0, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## 避让定位（2026-11-01 修遮挡）：show 前调用。目标屏幕坐标落在顶部面板矩形内时，
## 翻转锚点到屏幕底部中央（bottom_block = 底部抽屉遮挡高度，含其 13px 底边距）；
## 极端小屏上下都压目标时保持默认顶部。target_screen 由调用方按
## (world_pos - camera.position) * camera.zoom + vp/2 换算，margin = 目标半宽（屏幕 px）。
func place_avoid(target_screen: Vector2, vp: Vector2, bottom_block: float, margin: float) -> void:
	if panel == null:
		return
	var target_rect := Rect2(target_screen - Vector2(margin, margin), Vector2(margin * 2.0, margin * 2.0))
	var top_rect := Rect2(Vector2(vp.x * 0.5 - PANEL_HALF_W, PANEL_TOP),
		Vector2(PANEL_HALF_W * 2.0, PANEL_H))
	if not top_rect.intersects(target_rect):
		_place_top()
		return
	var bottom_rect := Rect2(Vector2(vp.x * 0.5 - PANEL_HALF_W,
		vp.y - bottom_block - EDGE_GAP - PANEL_H), Vector2(PANEL_HALF_W * 2.0, PANEL_H))
	if bottom_rect.intersects(target_rect):
		_place_top()  # 上下都压目标（极小窗口）：保持默认顶部
	else:
		_place_bottom(bottom_block)


func _place_top() -> void:
	if _at_top:
		return
	_at_top = true
	panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	panel.offset_left = -PANEL_HALF_W
	panel.offset_right = PANEL_HALF_W
	panel.offset_top = PANEL_TOP
	panel.offset_bottom = PANEL_TOP + PANEL_H


func _place_bottom(bottom_block: float) -> void:
	if not _at_top:
		return
	_at_top = false
	panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	var gap := bottom_block + EDGE_GAP  # 面板底缘距屏幕底边的距离：抽屉遮挡 + 呼吸距
	panel.offset_left = -PANEL_HALF_W
	panel.offset_right = PANEL_HALF_W
	panel.offset_top = -(gap + PANEL_H)
	panel.offset_bottom = -gap


func hide() -> void:
	if panel != null:
		if _fade != null:
			_fade.kill()
			_fade = null
		panel.visible = false


## 单位目标模式悬停进入：恢复左右卡显示，隐藏 aoe 补充行（原 _handle_hover 末尾的部件操作）
func show_cards() -> void:
	atk_card["panel"].visible = true
	def_card["panel"].visible = true
	info.visible = false


## aoe 命中预览：隐藏左右卡，中栏显示技能名与命中统计（X 取命中敌人中的最大伤害）
## 命中集合与结算完全同函数（targeting.aoe_victims），预览即结算；
## dir 非零 = 方向技按该向评估（自身方向技四向悬停预览，不读 caster 当前面向）
func update_aoe_forecast(cell: Vector2i, caster: Unit, skill: Dictionary, dir: Vector2i = Vector2i.ZERO) -> void:
	var hits := targeting.aoe_victims(caster, skill, cell, main.TEAM_ENEMY, dir)  # 玩家施法，命中敌方
	var dp := executor.damage_params_of(skill)  # 伤害参数（含 power）从 effects 表取，与结算同口径
	var max_dmg := 0
	for u: Unit in hits:
		max_dmg = maxi(max_dmg, resolver.calc_skill_damage(caster, u, dp))
	atk_card["panel"].visible = false
	def_card["panel"].visible = false
	atk_card["bonus"].visible = false  # aoe 预览不展示加成明细（2026-11-21）
	vs.text = _skill_title(skill)
	info.text = main.text_db.plain("forecast.aoe.info", {"n": hits.size(), "dmg": max_dmg})
	info.visible = true


## 战斗预估：更新三栏内容。左卡=攻击方 attacker，右卡=受击方 target
## 伤害与反击判定与结算共用 resolver.calc_damage / calc_skill_damage / calc_counter，保证预览与结算一致
## skill 非空时为技能预估：damage 用技能伤害公式，heal 时右卡显示绿色"恢复 X 点"
func update_battle_forecast(attacker: Unit, target: Unit, skill: Dictionary = {}) -> void:
	if not is_instance_valid(attacker) or not is_instance_valid(target):
		return
	if not skill.is_empty() and executor.has_effect(skill, "heal"):
		vs.text = _skill_title(skill)
		_update_card(atk_card, attacker, 0, "none")
		var amount: int = mini(executor.heal_power_of(skill, attacker), target.max_hp - target.hp)
		_update_card(def_card, target, amount, "heal")
		return
	# （辅助技早退分支见下：skill_dmg < 0 时右卡显示"无伤害"，不预测伤害/反击）
	var skill_dmg := -1
	if not skill.is_empty():
		skill_dmg = executor.preview_unit_damage(attacker, target, skill)
		if skill_dmg < 0:
			# 无伤害无治疗的辅助技（如恶计挂虚弱）：伤害/反击一概不预测——否则空参数会被
			# calc_skill_damage 当普攻公式（atk_scale 缺省 1）误算出伤害，与结算不符
			vs.text = _skill_title(skill)
			info.visible = false
			_update_card(atk_card, attacker, 0, "none")
			_update_card(def_card, target, 0, "no_damage")
			return
	# 伤害显示期望值（暴击体系已整体移除 2026-11-20，结算无暴击分支）
	# 正手：左 -> 右，右卡标注受到的伤害
	var dmg := resolver.calc_damage(attacker, target) if skill.is_empty() else skill_dmg
	vs.text = "VS" if skill.is_empty() else _skill_title(skill)
	# P2 护卫预告（2026-11-19 框架裁定）：普攻**与单体技能**将被同队护卫拦截时，中栏蓝白提示实际承伤者；
	# 查询用 guard_for(target, false) 不消耗承伤次数；承伤伤害按护卫自身防御重算后显示在右卡（预估=结算）
	info.visible = false
	var guarded_skill := not skill.is_empty() and executor.has_direct_damage(skill) \
		and not executor.has_effect(skill, "aoe_damage")  # 单体伤害技吃护卫（damage/先登定点），范围技不吃
	var victim := target
	if main.abilities != null and dmg > 0 and (skill.is_empty() or guarded_skill):
		var guard: Unit = main.abilities.guard_for(target, false)
		if guard != target:
			victim = guard
			dmg = resolver.calc_damage(attacker, guard) if skill.is_empty() \
				else executor.preview_unit_damage(attacker, guard, skill)  # 先登定点伤害承伤不改数值
			info.text = main.text_db.plain("forecast.dmg.guarded", {"name": guard.unit_name})
			info.add_theme_color_override("font_color", Color(0.55, 0.75, 1.0))
			info.visible = true
	_update_card(def_card, victim, dmg, "damage")
	# 反击：右 -> 左，左卡标注受到的反击；无反击时伤害为 0，标签显示灰色"无反击"
	var cdmg := resolver.calc_counter(target, attacker)
	if cdmg >= 0:
		_update_card(atk_card, attacker, cdmg, "counter")
	else:
		_update_card(atk_card, attacker, 0, "none")
	# 攻击方加成明细（2026-11-21 能力预告）：满足条件的攻击前天赋/技能加成逐条绿色展示
	_update_bonus_line(attacker, victim, skill)


## 攻击方能力加成明细行（2026-11-21 能力预告）：普攻走 attack_bonus_entries、伤害技走
## skill_bonus_entries——与 calc_damage / calc_skill_damage 完全同一份判定（预估=结算零漂移）；
## 每次攻击独立判定（moved_cells 实时读取，移动后悬停即刷新）；命中至少一条才点亮，无命中隐藏
func _update_bonus_line(u: Unit, victim: Unit, skill: Dictionary) -> void:
	var label: RichTextLabel = atk_card["bonus"]
	var entries: Array = []
	if main.abilities != null:
		entries = main.abilities.attack_bonus_entries(u, victim) if skill.is_empty() \
			else main.abilities.skill_bonus_entries(u, victim)
	if entries.is_empty():
		label.visible = false
		return
	var parts: Array = []
	for e: Dictionary in entries:
		parts.append("[color=#%s]%s[/color]" % [UITheme.COLOR_STAT_UP.to_html(false),
			main.text_db.plain("forecast.bonus.entry", {"n": int(e["bonus"]), "name": str(e["name"])})])
	label.text = " · ".join(parts)
	label.visible = true


## 预估面板中栏：命中率/暴击率概念均已隐藏（必中、无暴击体系，2026-11-20）


## 技能标题：技能名 + MP 消耗标注（预估面板中栏用），如 "火球术 · MP3"；伤害类技能追加物理/法术标签
##（2026-10-29 从 main.gd 迁入：仅预估面板使用）
func _skill_title(def: Dictionary) -> String:
	var title := main.text_db.plain("forecast.skill.title",
		{"name": str(def.get("name", "")), "cost": int(def.get("params", {}).get("mp_cost", 0))})
	var dt := executor.damage_type_of(def) if executor != null else ""
	if dt != "":
		title += " · " + main.text_db.plain("forecast.skill.tag." + dt)
	return title


## 数值 BBCode：生效值高于基础值 = 增益包绿，低于 = 减益包红，持平原样输出（与状态面板同色）
static func _stat_num_bb(eff: int, base: int) -> String:
	if eff > base:
		return "[color=#%s]%d[/color]" % [UITheme.COLOR_STAT_UP.to_html(false), eff]
	if eff < base:
		return "[color=#%s]%d[/color]" % [UITheme.COLOR_STAT_DOWN.to_html(false), eff]
	return str(eff)


## 更新单侧卡片：名称（队伍色）、攻防、HP 文字与自绘 HP 条、伤害/恢复标签、击杀标识
## value = 该方本次预计受到的伤害或恢复量；mode 四态：
## "damage" 红色"受到 X 点伤害" / "counter" 橙色"受到 X 点反击" / "heal" 绿色"恢复 X 点" / "none" 灰色"无反击"
## 击杀（damage/counter 致死）时升级金色并追加"击杀！"边框与徽章
func _update_card(card: Dictionary, u: Unit, value: int, mode: String) -> void:
	var is_heal := mode == "heal"
	card["bonus"].visible = false  # 加成明细由 update_battle_forecast 命中时单独点亮（2026-11-21）
	var remain_hp := mini(u.max_hp, u.hp + value) if is_heal else maxi(0, u.hp - value)
	# 含不畏死未消耗时不显示击杀：实际结算会被免死拦截（预估即结算口径）
	var lethal := not is_heal and value > 0 and remain_hp <= 0 \
		and not (main.abilities != null and main.abilities.death_save_available(u))
	# 名称与队伍色（玩家蓝 / 敌人红），18px
	card["name"].text = u.unit_name
	var team_color := UITheme.COLOR_TEAM_PLAYER if u.team == main.TEAM_PLAYER else UITheme.COLOR_TEAM_ENEMY
	card["name"].add_theme_color_override("font_color", team_color)
	# 右侧大头像位：角色档案 portrait 优先 → 兵种贴图基名 → 单位名（与 InfoDrawer 同口径）
	card["strip"].color = team_color
	var pid := u.portrait
	if pid == "":
		pid = u.sprite_id if u.sprite_id != "" else u.unit_name
	var portrait_tex: Texture2D = main.icon_db.get_portrait(pid) if main.icon_db != null else null
	if portrait_tex != null:
		card["portrait"].texture = portrait_tex
		card["portrait"].visible = true
		card["portrait_fb"].visible = false
	else:
		card["portrait_fb"].text = main.icon_db.first_char(u.unit_name) if main.icon_db != null else "?"
		card["portrait"].visible = false
		card["portrait_fb"].visible = true
	# rich：保留 _stat_num_bb 的着色标签；eff_* 为 buff 修正后值（与结算同口径），偏离基础值变色（提升绿/削弱红）
	# 防御数值附加成绿字 +N：地形（单位所在格 defense_bonus；口径同 combat_resolver：仅 1×1 体型生效）
	# + 久经沙场光环（ally_def_bonus，与结算同口径动态叠加；状态面板 2026-11-29 同修的孪生点，此前此处漏拼）
	var def_txt := _stat_num_bb(u.eff_def(), u.def)
	if u.size == 1 and main.board != null:
		var terrain_def := main.board.terrain_defense(u)
		if terrain_def > 0:
			def_txt += " [color=#%s]+%d[/color]" % [UITheme.COLOR_STAT_UP.to_html(false), terrain_def]
	if main.abilities != null:
		var aura_def := main.abilities.ally_def_bonus(u)
		if aura_def > 0:
			def_txt += " [color=#%s]+%d[/color]" % [UITheme.COLOR_STAT_UP.to_html(false), aura_def]
	card["stats"].text = main.text_db.rich("forecast.stats.line",
		{"atk": _stat_num_bb(u.eff_atk(), u.atk), "def": def_txt})
	# HP 文字：击杀时红色大字
	card["hp_text"].text = "HP %d → %d" % [u.hp, remain_hp]
	if lethal:
		card["hp_text"].add_theme_font_size_override("font_size", UITheme.SPX(20))
		card["hp_text"].add_theme_color_override("font_color", Color(1.0, 0.3, 0.25))
	else:
		card["hp_text"].add_theme_font_size_override("font_size", UITheme.SPX(15))
		card["hp_text"].add_theme_color_override("font_color", Color(0.92, 0.92, 0.88))
	# HP 条（160x14 自绘）：底色深灰 + 预计剩余绿色段 + 本次扣除橙色段（治疗时不显示扣除段）
	var bar: Control = card["bar"]
	var remain_rect: ColorRect = card["remain"]
	var dmg_rect: ColorRect = card["dmg_seg"]
	var remain_w := 0.0
	var dmg_w := 0.0
	if u.max_hp > 0:
		remain_w = bar.size.x * float(remain_hp) / float(u.max_hp)
		if not is_heal:
			dmg_w = bar.size.x * float(mini(value, u.hp)) / float(u.max_hp)
	remain_rect.position = Vector2.ZERO
	remain_rect.size = Vector2(remain_w, bar.size.y)
	dmg_rect.position = Vector2(remain_w, 0.0)
	dmg_rect.size = Vector2(dmg_w, bar.size.y)
	# 伤害/恢复标签（HP 条下方一行 16px）：四态显示
	var dmg_label: Label = card["dmg_label"]
	var tr := main.text_db
	if mode == "none":
		# 仅攻击方可能走到这里：无反击
		dmg_label.text = tr.plain("forecast.dmg.none")
		dmg_label.add_theme_color_override("font_color", Color(0.55, 0.55, 0.55))
	elif mode == "no_damage":
		# 辅助技（纯 buff/debuff）目标卡：不预测伤害，灰色提示（HP 条保持原值）
		dmg_label.text = tr.plain("forecast.dmg.no_dmg")
		dmg_label.add_theme_color_override("font_color", Color(0.55, 0.55, 0.55))
	elif is_heal:
		if value <= 0:
			# 满血目标：恢复 0，灰色提示（HP 文字仍显示 "HP 20 → 20"）
			dmg_label.text = tr.plain("forecast.dmg.full_hp")
			dmg_label.add_theme_color_override("font_color", Color(0.55, 0.55, 0.55))
		else:
			dmg_label.text = tr.plain("forecast.dmg.heal", {"n": value})
			dmg_label.add_theme_color_override("font_color", Color(0.35, 0.9, 0.45))
	elif lethal:
		var kind := tr.plain("forecast.dmg.kind.counter") if mode == "counter" \
			else tr.plain("forecast.dmg.kind.damage")
		dmg_label.text = tr.plain("forecast.dmg.kill", {"n": value, "kind": kind})
		dmg_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.25))
	elif mode == "counter":
		dmg_label.text = tr.plain("forecast.dmg.counter", {"n": value})
		dmg_label.add_theme_color_override("font_color", Color(1.0, 0.75, 0.2))
	else:
		dmg_label.text = tr.plain("forecast.dmg.hit", {"n": value})
		dmg_label.add_theme_color_override("font_color", Color(1.0, 0.3, 0.25))
	# 击杀标识：卡片边框变红 + 右上角金色"击杀！"徽章
	card["style"].border_color = Color(0.9, 0.25, 0.2) if lethal else Color(0.35, 0.35, 0.35)
	card["badge"].visible = lethal


## 单侧卡片构建：Panel 440x217 + 左缘队伍色竖条 + 名称/攻防/HP 文字 + 自绘 HP 条 + 伤害标签
## + 右侧 120×120 角色头像（正式图/派生图 + 灰底首字兜底，2026-11-14 加大定版）+ 击杀徽章
func _build_card() -> Dictionary:
	var card := Panel.new()
	card.custom_minimum_size = Vector2(440, 217)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.10, 0.12, 0.10, 0.9)
	st.set_border_width_all(3)
	st.border_color = Color(0.35, 0.35, 0.35)
	card.add_theme_stylebox_override("panel", st)

	# P2 队伍色左缘竖条（通高，颜色随单位队伍更新）——卡片归属一眼可辨
	var strip := ColorRect.new()
	strip.position = Vector2.ZERO
	strip.size = Vector2(7, 217)
	strip.color = Color(0.5, 0.5, 0.5)
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(strip)

	var name_l := Label.new()
	name_l.position = Vector2(17, 10)
	name_l.add_theme_font_size_override("font_size", UITheme.SPX(18))
	name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(name_l)

	var stats_l := RichTextLabel.new()
	stats_l.bbcode_enabled = true   # 攻/防数值按 buff 修正着色（见 _stat_num_bb）
	stats_l.scroll_active = false
	stats_l.position = Vector2(17, 64)   # 下移给能力加成明细行让位（2026-11-21）
	stats_l.size = Vector2(270, UITheme.SPX(22))
	stats_l.add_theme_font_size_override("normal_font_size", UITheme.SPX(14))
	stats_l.add_theme_color_override("default_color", UITheme.COLOR_TEXT)
	stats_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(stats_l)

	# 能力加成明细行（2026-11-21 能力预告）：攻击方满足条件的天赋/技能加成，绿色 "+1 奔袭 · +2 反骑兵"；
	# 无命中加成时隐藏（保持固定排版，不挤压 HP 行）
	var bonus_l := RichTextLabel.new()
	bonus_l.bbcode_enabled = true
	bonus_l.scroll_active = false
	bonus_l.position = Vector2(17, 42)
	bonus_l.size = Vector2(270, UITheme.SPX(18))
	bonus_l.add_theme_font_size_override("normal_font_size", UITheme.SPX(12))
	bonus_l.add_theme_color_override("default_color", UITheme.COLOR_TEXT)
	bonus_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bonus_l.visible = false
	card.add_child(bonus_l)

	var hp_text := Label.new()
	hp_text.position = Vector2(17, 105)  # 随 stats 下移（原 93，2026-11-21）
	hp_text.add_theme_font_size_override("font_size", UITheme.SPX(15))
	hp_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(hp_text)

	# HP 条：底色深灰，上面叠 预计剩余（绿）与 本次扣除（橙）两段 ColorRect
	var bar := Control.new()
	bar.position = Vector2(17, 137)
	bar.size = Vector2(267, 23)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(bar)
	var bg := ColorRect.new()
	bg.color = Color(0.16, 0.16, 0.16)
	bg.size = bar.size
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(bg)
	var remain := ColorRect.new()
	remain.color = Color(0.35, 0.78, 0.35)
	remain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(remain)
	var dmg_seg := ColorRect.new()
	dmg_seg.color = Color(0.95, 0.55, 0.15)
	dmg_seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(dmg_seg)

	# 伤害标签：HP 条下方一行（"受到 X 点伤害/反击" / "无反击" / "恢复 X 点" / 击杀金色）
	var dmg_label := Label.new()
	dmg_label.position = Vector2(17, 170)
	dmg_label.add_theme_font_size_override("font_size", UITheme.SPX(16))
	dmg_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(dmg_label)

	# 头像位（右侧大图，2026-11-14 用户口径：弹板两侧显示角色头像）：120×120 垂直居中——
	# TextureRect 正式/派生图 + 灰底首字兜底 Label 同位垫底
	var portrait_fb := Label.new()
	portrait_fb.position = Vector2(300, 48)
	portrait_fb.size = Vector2(120, 120)
	portrait_fb.add_theme_font_size_override("font_size", UITheme.SPX(36))
	portrait_fb.add_theme_color_override("font_color", Color(0.75, 0.78, 0.75))
	portrait_fb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	portrait_fb.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	portrait_fb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fb_bg := ColorRect.new()  # 兜底灰底（压在文字下）
	fb_bg.position = Vector2.ZERO
	fb_bg.size = Vector2(120, 120)
	fb_bg.color = Color(0.16, 0.18, 0.16)
	fb_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait_fb.add_child(fb_bg)
	portrait_fb.move_child(fb_bg, 0)
	card.add_child(portrait_fb)
	var portrait := TextureRect.new()
	portrait.position = Vector2(300, 48)
	portrait.size = Vector2(120, 120)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.visible = false
	card.add_child(portrait)

	# 击杀徽章：金色大字，默认隐藏，右上区（避让头像位：左移 + 缩一号）
	var badge := Label.new()
	badge.text = main.text_db.plain("forecast.badge.kill")
	badge.position = Vector2(247, 7)
	badge.add_theme_font_size_override("font_size", UITheme.SPX(18))
	badge.add_theme_color_override("font_color", Color(1.0, 0.82, 0.25))
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.visible = false
	card.add_child(badge)

	return {"panel": card, "style": st, "name": name_l, "stats": stats_l,
		"hp_text": hp_text, "bar": bar, "remain": remain, "dmg_seg": dmg_seg,
		"dmg_label": dmg_label, "badge": badge, "bonus": bonus_l,
		"portrait": portrait, "portrait_fb": portrait_fb, "strip": strip}
