class_name SupplyPanel
extends Node
## 辎重抽屉（批次② 2026-11-26；批次⑦ 2026-11-28 改版：头像卡片 + 三竖条 + 黑色背景）：
## 预备池（3/5 宽）/ 复阵（1/5）/ 全局技能（1/5）三竖列；卡片 = 头像 + 正下方辎重消耗，
## 已上阵/不可复阵置灰 + 底部遮罩条，复阵冷却 = 头像右上角红底角标（剩余回合数）。
## build() 由 main 在 _init_supply_field_state 里赋值 main 后调用（文本依赖 text_db，须在
## main 赋值后构建，故不用 _init）。
## root 全视口 MOUSE_FILTER_IGNORE；抽屉体 = PanelContainer 纯黑底（用户口径：原背景图难看，
## 换黑底），面板区域 STOP 吃点击不穿透到棋盘；面板外空格仍穿透。卡片/关闭按钮自身 STOP。
## 选中反馈：start_supply_* 成功 → refresh 点亮待决卡片（琥珀描边），取消/完成 → 熄灭并同步池状态。
## 镜头保护：open/close 挂/摘 main 底部遮挡带（OCCLUSION_PX，同布阵底栏口径）。
## 描述：单位/技能卡悬停 tooltip（名称职业备注 / 效果组合 + 目标 + 禁用原因，多行）。
## 行使能 = supply.can_deploy/can_cast（金额/配额/冷却/封禁全部在数据层判定）；点击行进
## main 的 supply_place / supply_skill 目标选择，成功后经 supply_changed 信号回流刷新。
## 终局/敌人回合由 main 入口函数门控（hint 反馈），本面板不重复判。

var main: Main

const PORTRAIT_DESIGN := 36.0   # 头像设计尺寸（648p 口径，经 SPX 换算 = 60px）
const BADGE_DESIGN := 16.0      # 冷却角标直径（设计值，SPX 后 ≈27px）
const COST_FONT := 11.0         # 消耗数字字号（设计值，SPX 后 = 18px）
## 镜头遮挡带（屏幕 px）：抽屉开启时 main 相机南界按"有效视口 = 视口 − 遮挡带"放开，
## 战场底缘单位不被抽屉压住（同 deploy_panel.bar_height_px 预设口径——面板高位锚、
## 布局未结算时实测 size 不可靠）：底缘余量 40 + 抽屉占位 480
const OCCLUSION_PX := 520.0

var root: Control              # 全视口 ignore 层
var box: PanelContainer        # 底部居中抽屉体（纯黑底，STOP 不透传）
var value_label: Label
var quota_label: Label
var _funds_label: Label        # 辎重不足红字（2026-12-05 交互优化拍板②：低于最低价时常驻提示）
var _title_reserve: Label
var _title_respawn: Label
var _title_skill: Label
var _close_button: Button
var reserve_box: HFlowContainer
var respawn_box: HFlowContainer
var skill_box: VBoxContainer

var _char_names := {}        # character_id -> 显示名（懒加载一次）
var _portrait_ids := {}      # character_id -> 头像基名（懒加载一次）


func build() -> void:
	# UI 必须挂 CanvasLayer（同 deploy_panel 纪律：Main 是 Node2D 世界空间，直接挂会被
	# 镜头变换带跑，实机不可见）；层 1 = HUD 同级，后建者居上，POPUP(2)/DEPLOY(3) 仍在上
	var layer := CanvasLayer.new()
	layer.layer = 1
	main.add_child(layer)
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 面板外穿透：棋盘交互不受影响
	layer.add_child(root)
	# 抽屉体：PanelContainer 纯黑底（用户口径：换掉难看的背景图，先黑底），面板区域点击不穿透
	box = PanelContainer.new()
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.03, 0.03, 0.03, 0.96)
	bg.set_corner_radius_all(UITheme.RADIUS_PANEL)
	bg.content_margin_left = 16
	bg.content_margin_right = 16
	bg.content_margin_top = 12
	bg.content_margin_bottom = 12
	box.add_theme_stylebox_override("panel", bg)
	box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	box.offset_left = -540.0
	box.offset_right = 540.0
	box.offset_top = -520.0
	box.offset_bottom = -40.0
	# PanelContainer 默认 MOUSE_FILTER_STOP：面板区域吃点击，不透穿到棋盘（用户口径）
	root.add_child(box)
	# 内容直排：标题行 / 分隔线 / 三竖列
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", UITheme.SPX(6))
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 背景吃事件，内容不再重复拦截
	box.add_child(vbox)
	# 标题行：读数 + 本回合配额 + 关闭
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UITheme.SPX(16))
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value_label = Label.new()
	value_label.add_theme_font_size_override("font_size", UITheme.SPX(17))
	value_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	value_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(value_label)
	quota_label = Label.new()
	quota_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	quota_label.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	quota_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(quota_label)
	_funds_label = Label.new()
	_funds_label.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	_funds_label.add_theme_color_override("font_color", UITheme.COLOR_STAT_DOWN)  # 红字 = 辎重不足
	_funds_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_funds_label.visible = false  # refresh 按"当前值 < 全场最低可操作价"决定显隐
	head.add_child(_funds_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(spacer)
	_close_button = Button.new()
	_close_button.focus_mode = Control.FOCUS_NONE  # 防空格/回车误触发（棋盘快捷键不受抢）
	_close_button.pressed.connect(close)
	head.add_child(_close_button)
	vbox.add_child(head)
	# 顶部分隔线（黑底上的层次线）
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 2)
	sep.color = UITheme.COLOR_PANEL_BORDER
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(sep)
	# 三竖列 3 : 1 : 1
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", UITheme.SPX(10))
	cols.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(cols)
	var col_r := _col(cols, 3.0)
	reserve_box = _flow(col_r)
	var sep1 := _vsep(cols)
	var col_p := _col(cols, 1.0)
	respawn_box = _flow(col_p)
	var sep2 := _vsep(cols)
	var col_s := _col(cols, 1.0)
	skill_box = VBoxContainer.new()
	skill_box.add_theme_constant_override("separation", UITheme.SPX(8))
	skill_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col_s.add_child(skill_box)
	box.visible = false


func _t(key: String, args := {}) -> String:
	return main.text_db.plain(key, args)


## 竖列容器：列标题（琥珀）+ 内容容器位；stretch 比例由调用方定（3/1/1）
func _col(parent: Container, ratio: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_stretch_ratio = ratio
	col.add_theme_constant_override("separation", UITheme.SPX(6))
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(col)
	var t := Label.new()
	t.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	t.add_theme_color_override("font_color", UITheme.COLOR_PRIMARY)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.visible = false  # refresh 前无文本，先藏
	col.add_child(t)
	if _title_reserve == null:
		_title_reserve = t
	elif _title_respawn == null:
		_title_respawn = t
	else:
		_title_skill = t
	return col


## 列内横排内容容器（自动换行：预备池人名一排摆不下；复阵列窄，单排会超高）
func _flow(col: VBoxContainer) -> HFlowContainer:
	var row := HFlowContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("h_separation", UITheme.SPX(8))
	row.add_theme_constant_override("v_separation", UITheme.SPX(8))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(row)
	return row


## 竖列分隔线（细 ColorRect，替代背景板的列分界）
func _vsep(parent: Container) -> ColorRect:
	var s := ColorRect.new()
	s.custom_minimum_size = Vector2(2, 0)
	s.color = UITheme.COLOR_PANEL_BORDER
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(s)
	return s


func toggle() -> void:
	if box.visible:
		close()
	else:
		open()


func open() -> void:
	refresh()
	box.visible = true
	# 镜头保护：抽屉压住屏幕底部期间，相机南界/缩放下限按遮挡带放开（同布阵底栏口径）
	if main != null:
		main.set_bottom_occlusion(OCCLUSION_PX)


func close() -> void:
	box.visible = false
	if main != null:
		main.set_bottom_occlusion(0.0)  # 相机约束恢复战斗口径


func is_open() -> bool:
	return box.visible


# ---------------- 增援/复阵拖拽（2026-12-05 交互优化拍板③：按下即进入落点选择，
# 点击与拖拽同一状态机两个出口，镜像 deploy_panel 拖拽管线） ----------------

var _drag_kind := ""           # 拖拽中的辎重动作 kind（reinforce/respawn；空 = 无拖拽）
var _drag_cid := ""            # 拖拽中的角色 id
var _drag_ghost: PanelContainer = null
var _drag_ghost_tex: TextureRect = null
var _drag_ghost_name: Label = null


## 按下卡片：先走 main.start_supply_place 全套门控（回合/忙碌/资金/配额/落点空集），
## 门控未过直接 return（hint 已飘，不产生拖拽）；通过则抽屉已收起、蓝格已铺、军旗已闪烁，
## 起幽灵进入拖拽轮询。轻点（未拖出面板）与拖放共用本入口。
func _drag_begin(kind: String, cid: String) -> void:
	if main == null:
		return
	if not main.start_supply_place(kind, cid):
		return
	_drag_kind = kind
	_drag_cid = cid
	_show_ghost(cid)
	set_process(true)


## 拖拽逐帧轮询（镜像 deploy_panel._process：release 可能被控件吃掉，轮询最稳）：
## 幽灵跟随鼠标、悬停格白框、松开时按落点分派
func _process(_delta: float) -> void:
	if _drag_kind == "" or _drag_ghost == null:
		set_process(false)
		return
	var pos := _drag_ghost.get_global_mouse_position()
	_drag_ghost.position = pos - _drag_ghost.size / 2.0
	var cell := Vector2i(-1, -1)
	if main != null and main.board != null:
		cell = main.board.world_to_grid(main.get_canvas_transform().affine_inverse() * pos)
		if main.board.is_in_bounds(cell):
			main.board.set_cursor_cell(cell)
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_drag_end(cell, pos)


## 松开分派（拍板：①落子成功抽屉保持关闭 ②非法格松开 = 取消并拉回抽屉）。
## 注意判定顺序：面板区域优先——轻点松开时鼠标在（已收起的）面板上方，背后映射到的
## 棋盘格可能是合法支援点，先判格子会把"点卡"误当"落子"。
## 面板区域内松开 = 点选语义（保持落点选择态，继续点棋盘落子，同旧点击流）；
## 合法支援点 = 落子；其余 = 取消（main 按自动拉回标记决定拉回抽屉）
func _drag_end(cell: Vector2i, pos: Vector2) -> void:
	_drag_kind = ""
	_hide_ghost()
	set_process(false)
	if main == null:
		return
	if box != null and box.get_global_rect().has_point(pos):
		pass  # 面板内松开：保持 supply_place 选择态，等同旧"点卡再点格"流程
	elif main._supply_place_cells.has(cell):
		main._do_supply_place(cell)
	else:
		main._cancel_supply_action()


func _show_ghost(cid: String) -> void:
	if _drag_ghost == null:
		_drag_ghost = PanelContainer.new()
		_drag_ghost.visible = false
		_drag_ghost.modulate.a = 0.85
		_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 幽灵不挡棋盘/面板点击
		_drag_ghost.add_theme_stylebox_override("panel",
			UITheme.chip_style(Color(0.16, 0.17, 0.16), UITheme.COLOR_PRIMARY))
		var hb := HBoxContainer.new()
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_drag_ghost.add_child(hb)
		_drag_ghost_tex = TextureRect.new()
		_drag_ghost_tex.custom_minimum_size = Vector2(UITheme.SPX(40), UITheme.SPX(40))
		_drag_ghost_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_drag_ghost_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_drag_ghost_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(_drag_ghost_tex)
		_drag_ghost_name = Label.new()
		_drag_ghost_name.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		_drag_ghost_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(_drag_ghost_name)
		root.add_child(_drag_ghost)
	_drag_ghost_tex.texture = _portrait_tex(cid)
	_drag_ghost_name.text = _name_of(cid)
	_drag_ghost.visible = true


func _hide_ghost() -> void:
	if _drag_ghost != null:
		_drag_ghost.visible = false


## Esc 关抽屉（main 的 Esc→右键先取消 supply 目标选择；非目标选择态才关抽屉）
func _input(event: InputEvent) -> void:
	if not box.visible:
		return
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed and not event.echo:
		if main != null and (main.targeting_mode == "supply_place" or main.targeting_mode == "supply_skill"):
			return  # 让 main 撤目标选择
		close()
		get_viewport().set_input_as_handled()


## 全量重建（数值/配额变化经 main._on_supply_changed / 回合边界 → refresh 调本函数）
func refresh() -> void:
	if main == null or main.supply == null or box == null:
		return
	var s: SupplySystem = main.supply
	_title_reserve.text = _t("ui.supply.sec.reserve")
	_title_respawn.text = _t("ui.supply.sec.respawn")
	_title_skill.text = _t("ui.supply.sec.skill")
	_title_reserve.tooltip_text = _t("ui.supply.sec.reserve.tip")
	_title_respawn.tooltip_text = _t("ui.supply.sec.respawn.tip")
	_title_skill.tooltip_text = _t("ui.supply.sec.skill.tip")
	_title_reserve.visible = true
	_title_respawn.visible = true
	_title_skill.visible = true
	_close_button.text = _t("ui.supply.panel.close")
	value_label.text = _t("ui.supply.panel.value", {"v": s.value, "c": s.cap if s.cap > 0 else "∞"})
	var rq := "∞" if s.per_turn_reinforce == 0 else str(maxi(0, s.per_turn_reinforce - s.used_reinforce))
	var sq := "∞" if s.per_turn_skill == 0 else str(maxi(0, s.per_turn_skill - s.used_skill))
	quota_label.text = _t("ui.supply.panel.quota", {"r": rq, "s": sq})
	# 辎重不足红字（拍板②）：当前辎重 < 全场最低可操作价（预备池未上阵 + 复阵就绪 + 全局技能）时
	# 头部常驻红字；置灰卡同时保留可点击，点击走 main 门控飘"辎重不足"，不再点了没反应
	var min_cost := -1
	for cid: String in s.reserve_ids:
		if not s.deployed_ids.has(cid):
			min_cost = s.cost_of(cid, false) if min_cost < 0 else mini(min_cost, s.cost_of(cid, false))
	for cid: String in s.respawn_queue:
		if int(s.respawn_queue[cid]) <= 0 and not s.respawn_blocked.get(cid, false):
			min_cost = s.cost_of(cid, true) if min_cost < 0 else mini(min_cost, s.cost_of(cid, true))
	for def: Dictionary in s.skills:
		min_cost = int(def.get("cost", 0)) if min_cost < 0 else mini(min_cost, int(def.get("cost", 0)))
	_funds_label.text = _t("ui.supply.err.funds")
	_funds_label.visible = min_cost >= 0 and s.value < min_cost
	_rebuild_reserve(s)
	_rebuild_respawn(s)
	_rebuild_skills(s)


func _clear(row: Container) -> void:
	for c: Node in row.get_children():
		c.queue_free()


func _name_of(character_id: String) -> String:
	if not _char_names.has(character_id):
		var defs: Dictionary = main.catalog.load_characters()
		_char_names[character_id] = str(defs.get(character_id, {}).get("name", character_id))
	return str(_char_names[character_id])


## 头像基名（characters 表 portrait 字段，空则回退 character_id；get_portrait 三级回退）
func _portrait_id(character_id: String) -> String:
	if not _portrait_ids.has(character_id):
		var defs: Dictionary = main.catalog.load_characters()
		_portrait_ids[character_id] = str(defs.get(character_id, {}).get("portrait", ""))
	var pid := str(_portrait_ids[character_id])
	return pid if pid != "" else character_id


func _portrait_tex(character_id: String) -> Texture2D:
	return main.icon_db.get_portrait(_portrait_id(character_id))


var _class_names := {}       # class_id -> 职业名（懒加载一次）


## 职业名（classes 表；缺省回退 id）
func _class_name_of(class_id: String) -> String:
	if not _class_names.has(class_id):
		var defs: Dictionary = main.catalog.load_classes()
		_class_names[class_id] = str(defs.get(class_id, {}).get("name", class_id))
	return str(_class_names[class_id])


## 该角色是否处于"待决落点/目标选择"中（main._supply_pending 为选中反馈唯一真相源）
func _pending_place(kind: String, cid: String) -> bool:
	if main == null:
		return false
	return str(main._supply_pending.get("kind", "")) == kind \
		and str(main._supply_pending.get("id", "")) == cid


func _pending_skill(idx: int) -> bool:
	if main == null:
		return false
	return str(main._supply_pending.get("kind", "")) == "skill" \
		and int(main._supply_pending.get("idx", -1)) == idx


## 单位卡悬停描述：名称（职业）+ 设计备注 + 状态行（禁用原因；多行 tooltip）
func _unit_tip(cid: String, status := "") -> String:
	var defs: Dictionary = main.catalog.load_characters()
	var def: Dictionary = defs.get(cid, {})
	var cls := str(def.get("class", ""))
	var head := _name_of(cid) if cls == "" else "%s（%s）" % [_name_of(cid), _class_name_of(cls)]
	var parts: Array[String] = [head]
	var notes := str(def.get("notes", "")).strip_edges()
	if notes != "":
		parts.append(notes)
	if status != "":
		parts.append(status)
	return "\n".join(parts)


## buff 显示名（main.buff_defs 同源；缺省回退 id）
func _buff_name(bid: String) -> String:
	var def: Dictionary = main.buff_defs.get(bid, {})
	return str(def.get("name", bid))


## 全局技能悬停描述：效果行（由 effects 组合，buff 名走 buff_defs）+ 目标行 + 禁用原因
func _skill_tip(def: Dictionary, status := "") -> String:
	var parts: Array[String] = [str(def.get("name", def.get("id", "?")))]
	for e: Variant in def.get("effects", []):
		var fx := str((e as Dictionary).get("func", ""))
		match fx:
			"heal":
				parts.append(_t("ui.supply.fx.heal", {"n": int((e as Dictionary).get("power", 0))}))
			"cleanse":
				parts.append(_t("ui.supply.fx.cleanse"))
			"apply_buff":
				var bid := str((e as Dictionary).get("buff", ""))
				var turns := int((e as Dictionary).get("turns", 0))
				if str((e as Dictionary).get("to", "target")) == "aoe_foes":
					parts.append(_t("ui.supply.fx.buff_aoe",
						{"r": int(def.get("radius", (e as Dictionary).get("radius", 1))),
						"buff": _buff_name(bid), "t": turns}))
				else:
					parts.append(_t("ui.supply.fx.buff", {"buff": _buff_name(bid), "t": turns}))
			_:
				parts.append(_t("ui.supply.fx.unknown", {"fx": fx}))
	var target := str(def.get("target", ""))
	if target == "unit":
		parts.append(_t("ui.supply.target.unit"))
	elif target == "cell":
		parts.append(_t("ui.supply.target.cell", {"r": int(def.get("range", 3))}))
	if status != "":
		parts.append(status)
	return "\n".join(parts)


## 白底/灰底四态按钮（卡片底座）：满足条件 = 白底、不满足 = 灰底（用户口径：
## 不满足置灰 + 红字、满足白底 + 绿字，状态一眼可辨）；selected = 目标选择中的待决
## 卡片：淡琥珀底 + 加粗琥珀描边 + 外发光（2026-12-05 选中强化拍板⑥：原 2px 描边在黑底上太弱）。
## clickable_grey（2026-12-05 拍板②）：置灰卡仍可点击——disabled 仅作视觉表达，点击走 main
## 门控飘"辎重不足"等提示，解决"灰卡点了没反应"的实报。
func _transparent_button(disabled: bool, tooltip: String, on_press: Callable,
		selected := false, clickable_grey := false) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE  # 防空格/回车误触发卡片
	b.disabled = disabled and not clickable_grey
	b.mouse_filter = Control.MOUSE_FILTER_STOP  # 卡片本体吃点击，不透穿
	if tooltip != "":
		b.tooltip_text = tooltip
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.62, 0.64, 0.62, 1) if disabled else Color(1, 1, 1, 1)  # 不满足灰底 / 满足白底
	if selected:
		st.bg_color = Color(1.0, 0.95, 0.80, 1)  # 淡琥珀底 + 描边 + 外发光，与白底/灰底拉开差距
		st.border_color = UITheme.COLOR_PRIMARY
		st.set_border_width_all(3)
		st.shadow_color = Color(UITheme.COLOR_PRIMARY, 0.55)
		st.shadow_size = UITheme.SPX(6)
	st.set_corner_radius_all(UITheme.SPX(5))
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(0.92, 0.92, 0.92, 1)  # 白底上的悬停反馈：浅灰压暗
	hover.set_corner_radius_all(UITheme.SPX(5))
	b.add_theme_stylebox_override("normal", st)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", st)
	b.add_theme_stylebox_override("disabled", st)
	b.add_theme_stylebox_override("focus", st)
	if on_press.is_valid() and (not disabled or clickable_grey):
		b.pressed.connect(on_press)
	return b


## 图标位：TextureRect（圆角羽化）或占位色块 + 首字兜底（同 icon_db 三级回退口径）
func _icon_slot(parent: Control, tex: Texture2D, glyph: String, cat: String, key: String) -> void:
	if tex != null:
		# 纯色头像底板（用户口径：角色单位头像要有纯色背景，头像图带透明边不
		# 能直接贴卡片底色）：整槽铺满，头像 KEEP_ASPECT 居中盖在上面
		var plate := ColorRect.new()
		plate.set_anchors_preset(Control.PRESET_FULL_RECT)
		plate.color = Color(0.74, 0.77, 0.72, 1)
		plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(plate)
		var tr := TextureRect.new()
		tr.set_anchors_preset(Control.PRESET_FULL_RECT)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture = tex
		tr.material = UITheme.make_edge_fade_material()
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(tr)
	else:
		var bg := ColorRect.new()
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.color = main.icon_db.placeholder_color(cat, key)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(bg)
		var gl := Label.new()
		gl.set_anchors_preset(Control.PRESET_FULL_RECT)
		gl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		gl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		gl.text = glyph
		gl.add_theme_font_size_override("font_size", UITheme.SPX(20))
		gl.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
		gl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(gl)


## 头像卡片：透明按钮底 + 头像 + 正下方辎重消耗（琥珀数字）。
## badge = 右上角冷却角标文本（复阵剩余回合）；overlay = 中央置灰遮罩文本（已上阵/不可复阵）；
## grey = 内容压暗（与 disabled 配合出"置灰"态）；side_name 非空 = 技能卡横排版
## （头像在左，技能名 + 消耗在右纵向排列，压低单项高度防超行）。成本/使能一律数据层口径，本函数纯渲染。
## clickable_grey = 置灰但可点（拍板②：点击走 main 门控飘提示）；drag_kind 非空 = 增援/复阵
## 拖拽卡（拍板③：button_down 即进入落点选择并起幽灵，松开在合法支援点 = 落子，面板内松开 =
## 点选语义保持选择态，其他 = 取消拉回抽屉——点击与拖拽同一状态机两个出口）。
func _card(tex: Texture2D, glyph: String, cat: String, key: String, cost: int,
		disabled: bool, tooltip: String, on_press: Callable,
		badge := "", overlay := "", grey := false, side_name := "", selected := false,
		clickable_grey := false, drag_kind := "") -> Button:
	var b := _transparent_button(disabled or overlay != "", tooltip, on_press, selected,
		clickable_grey)
	if drag_kind != "":
		# 拖拽卡改走 button_down（调用方传 Callable() 作 on_press）：按下即进入落点选择
		b.button_down.connect(func(): _drag_begin(drag_kind, key))
	var pw := UITheme.SPX(PORTRAIT_DESIGN)
	var body: Container
	if side_name == "":
		b.custom_minimum_size = Vector2(pw, pw + UITheme.SPX(COST_FONT) + UITheme.SPX(8))
		var v := VBoxContainer.new()
		v.set_anchors_preset(Control.PRESET_FULL_RECT)
		v.add_theme_constant_override("separation", UITheme.SPX(2))
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(v)
		body = v
	else:
		b.custom_minimum_size = Vector2(0, pw)
		var h := HBoxContainer.new()
		h.set_anchors_preset(Control.PRESET_FULL_RECT)
		h.add_theme_constant_override("separation", UITheme.SPX(8))
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(h)
		body = h
	var wrap := Control.new()
	wrap.custom_minimum_size = Vector2(pw, pw)
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(wrap)
	_icon_slot(wrap, tex, glyph, cat, key)
	# 冷却角标：头像右上角红底圆徽，半出头像边缘（按钮不裁剪子控件）
	if badge != "":
		var bs := UITheme.SPX(BADGE_DESIGN)
		var badge_bg := PanelContainer.new()
		badge_bg.anchor_left = 1.0
		badge_bg.anchor_right = 1.0
		badge_bg.anchor_top = 0.0
		badge_bg.anchor_bottom = 0.0
		badge_bg.offset_right = UITheme.SPX(4)
		badge_bg.offset_top = -UITheme.SPX(4)
		badge_bg.offset_left = badge_bg.offset_right - bs
		badge_bg.offset_bottom = badge_bg.offset_top + bs
		badge_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bst := StyleBoxFlat.new()
		bst.bg_color = UITheme.COLOR_TEAM_ENEMY
		bst.set_corner_radius_all(UITheme.SPX(BADGE_DESIGN / 2))
		bst.content_margin_left = 0
		bst.content_margin_right = 0
		bst.content_margin_top = 0
		bst.content_margin_bottom = 0
		badge_bg.add_theme_stylebox_override("panel", bst)
		var bl := Label.new()
		bl.text = badge
		bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		bl.add_theme_font_size_override("font_size", UITheme.SPX(11))
		bl.add_theme_color_override("font_color", Color.WHITE)
		bl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge_bg.add_child(bl)
		wrap.add_child(badge_bg)
	# 置灰遮罩（已上阵 / 不可复阵）：头像底部整条，宽度随头像、不溢出遮挡邻卡
	if overlay != "":
		var ov := Label.new()
		ov.anchor_left = 0.0
		ov.anchor_right = 1.0
		ov.anchor_top = 1.0
		ov.anchor_bottom = 1.0
		ov.offset_top = -UITheme.SPX(16)
		ov.offset_bottom = 0.0
		ov.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ov.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ov.text = overlay
		ov.add_theme_font_size_override("font_size", UITheme.SPX(10))
		ov.add_theme_color_override("font_color", Color.WHITE)
		var ost := StyleBoxFlat.new()
		ost.bg_color = Color(0, 0, 0, 0.62)
		ost.set_corner_radius_all(UITheme.SPX(3))
		ov.add_theme_stylebox_override("normal", ost)
		ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wrap.add_child(ov)
	# 辎重消耗（满足 = 绿、不满足 = 红，白/灰底上都清晰）：竖排卡 = 头像正下方居中；
	# 横排技能卡 = 名上耗下，纵向居中于头像
	var cost_l := Label.new()
	cost_l.text = str(cost)
	cost_l.add_theme_font_size_override("font_size", UITheme.SPX(COST_FONT))
	cost_l.add_theme_color_override("font_color",
		UITheme.COLOR_STAT_DOWN if (grey or disabled) else UITheme.COLOR_STAT_UP)
	cost_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if side_name == "":
		cost_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		body.add_child(cost_l)
	else:
		var nv := VBoxContainer.new()
		nv.add_theme_constant_override("separation", UITheme.SPX(2))
		nv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		nv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		body.add_child(nv)
		var name_l := Label.new()
		name_l.text = side_name
		name_l.add_theme_font_size_override("font_size", UITheme.SPX(13))
		name_l.add_theme_color_override("font_color",
			Color(0.30, 0.30, 0.30) if (grey or disabled) else Color(0.20, 0.20, 0.20))
		name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		nv.add_child(name_l)
		nv.add_child(cost_l)
	if grey:
		body.modulate = Color(0.5, 0.5, 0.5)
	return b


func _rebuild_reserve(s: SupplySystem) -> void:
	_clear(reserve_box)
	# 预备池显示口径 = 可部署预备名单 + 已上阵名单（置灰段）：数据层 reserve_ids 只含
	# 未上阵（main 派生口径不变），已上阵单位由面板按 deployed_ids 追加渲染，纯显示层合并
	var any := false
	for cid: String in s.reserve_ids:
		any = true
		var name := _name_of(cid)
		var cost := s.cost_of(cid, false)
		if s.deployed_ids.has(cid):
			# 已上阵：保留显示、置灰、遮罩标注、不可部署
			reserve_box.add_child(_card(_portrait_tex(cid), main.icon_db.first_char(name),
				"portraits", cid, cost, true, _unit_tip(cid, _t("ui.supply.tip.deployed")),
				Callable(), "", _t("ui.supply.item.deployed"), true))
			continue
		var ok := s.can_deploy(cid, false)
		var tip := _unit_tip(cid) if ok else _unit_tip(cid,
			_t("ui.supply.err.funds") if s.value < cost else _t("ui.supply.err.quota"))
		reserve_box.add_child(_card(_portrait_tex(cid), main.icon_db.first_char(name),
			"portraits", cid, cost, not ok, tip, Callable(),
			"", "", false, "", _pending_place("reinforce", cid),
			true, "reinforce"))  # 置灰可点（拍板②）+ 按下即拖拽（拍板③）
	# 已上阵段：追加预备名单之外的在场单位（置灰 + 已上阵遮罩，不可点击）
	for cid: String in s.deployed_ids:
		if s.reserve_ids.has(cid):
			continue  # 上面循环已渲染（防御：正常派生下不会出现）
		any = true
		var name := _name_of(cid)
		reserve_box.add_child(_card(_portrait_tex(cid), main.icon_db.first_char(name),
			"portraits", cid, s.cost_of(cid, false), true,
			_unit_tip(cid, _t("ui.supply.tip.deployed")), Callable(), "",
			_t("ui.supply.item.deployed"), true))
	if not any:
		reserve_box.add_child(_empty_label(_t("ui.supply.empty.reserve")))


func _rebuild_respawn(s: SupplySystem) -> void:
	_clear(respawn_box)
	if s.respawn_queue.is_empty():
		respawn_box.add_child(_empty_label(_t("ui.supply.empty.respawn")))
		return
	for cid: String in s.respawn_queue:
		var name := _name_of(cid)
		var cost := s.cost_of(cid, true)
		var tex := _portrait_tex(cid)
		if s.respawn_blocked.get(cid, false):
			# 封禁：置灰 + 遮罩，不可复阵
			respawn_box.add_child(_card(tex, main.icon_db.first_char(name), "portraits", cid,
				cost, true, _unit_tip(cid, _t("ui.supply.tip.blocked")),
				Callable(), "", _t("ui.supply.item.norespawn"), true))
			continue
		var remaining := int(s.respawn_queue[cid])
		if remaining > 0:
			# 冷却中：置灰 + 右上角剩余回合角标（拍板：回合数走角标，不做文本行）
			respawn_box.add_child(_card(tex, main.icon_db.first_char(name), "portraits", cid,
				cost, true, _unit_tip(cid, _t("ui.supply.tip.cooldown", {"n": remaining})),
				Callable(), str(remaining), "", true))
		else:
			var ok := s.can_deploy(cid, true)
			var tip := _unit_tip(cid) if ok else _unit_tip(cid,
				_t("ui.supply.err.funds") if s.value < cost else _t("ui.supply.err.quota"))
			respawn_box.add_child(_card(tex, main.icon_db.first_char(name), "portraits", cid,
				cost, not ok, tip, Callable(),
				"", "", false, "", _pending_place("respawn", cid),
				true, "respawn"))  # 置灰可点（拍板②）+ 按下即拖拽（拍板③）


func _rebuild_skills(s: SupplySystem) -> void:
	_clear(skill_box)
	for i: int in s.skills.size():
		var def: Dictionary = s.skills[i]
		var name := str(def.get("name", def.get("id", "?")))
		var cost := int(def.get("cost", 0))
		var ok := s.can_cast(i)
		var tip := _skill_tip(def) if ok else _skill_tip(def,
			_t("ui.supply.err.funds") if s.value < cost else _t("ui.supply.err.quota"))
		# 图标：配置 icon 字段优先（res:// / 池路径 / 裸 id），回退 skills/<id>.png，
		# 仍缺走占位色块 + 首字（与角色状态面板/能力管理器同口径）
		var sid := str(def.get("id", ""))
		var tex := main.icon_db.get_configured(IconDB.CATEGORY_SKILLS,
			str(def.get("icon", "")), sid)
		# 横排技能卡：图标在左、名上耗下（压低单项高度，避免列底撞底栏按钮）；
		# 技能保持纯点击（拍板③ 只覆盖增援/复阵），置灰可点走门控飘提示（拍板②）
		skill_box.add_child(_card(tex, main.icon_db.first_char(name),
			IconDB.CATEGORY_SKILLS, sid if sid != "" else name, cost,
			not ok, tip, func(): main.start_supply_skill(i),
			"", "", false, name, _pending_skill(i), true))


func _empty_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
