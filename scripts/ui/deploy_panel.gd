class_name DeployPanel
extends Control
## 上阵/布阵相位面板（2026-11-19 拖拽改版，取代 2026-11-18 两段式）：
## 角色池拖拽上阵——从角色池把角色拖到战场格子上即完成上阵，战场即时生成预览单位
##（idle 序列帧/贴图 + 血条 + 职业芯片，spawn_deploy_preview 通路，确认后原槽位换真单位）。
## 拖动场上单位 = 换位/交换；拖角色到已占槽 = 替换/交换（被替换者回池，人数不变）；
## 拖回角色池/棋盘外 = 取消上阵；轻点场上单位 = 看详情。
## 无编队系统：上阵状态唯一真相 = 场上摆放表 _assign（槽位下标 -> 角色 id），"带了谁"= 场上摆了谁。
## 可上阵格 = 蓝色铺地（HL_MOVE）+ 锁定角标呼吸/脉冲环闪烁（复用 board.set_attackable_marks，蓝色语义）。
## 快速布阵 = 记忆还原 + 按职业多样性自动选将并直接落位；布阵记忆格式不变（squad = 已摆角色，兼容旧档）。
## 强制上阵（绑定槽）已在场，锁定位不占上限不可动；朝向恒为槽位 dir（用户定调，玩家不可改）。
## busy 期由 main 路由棋盘左键到 on_canvas_press；保存入口在相位内禁用（save_system 守卫）。
## UI 挂 CanvasLayer 层 3（屏幕空间；Main 是 Node2D 世界空间，直接挂会被镜头变换带跑实机不可见）。

signal confirmed(assignments: Array, squad: Array)
# assignments = [{slot: 槽位字典, character: 角色id}]（scene 已过滤为首场）
# squad       = 已摆位角色 id（槽位序；布阵记忆写入用，无编队语义）

var main: Main

var _slots: Array = []        # 自由槽字典（x/y/dir；main 已校验界内）
var _cap := 0                 # 生效上限（cap 0 = 按自由槽位数，main 算好传入）
var _roster: Array = []       # 可选角色 id（roster 空 = 全部，暂定口径）
var _chars: Dictionary = {}   # 角色档案 id -> 档案（名字/职业/等级/头像）
var _bound: Array = []        # 强制上阵角色 id（锁定位，已在场）
var _assign: Dictionary = {}  # 槽位下标 -> 角色 id（唯一上阵状态：场上即编队）
var _memory := {}             # 上次布阵记忆 {squad, assign}（无效字段 start 时已过滤）
var _previews: Dictionary = {}  # rid -> 战场预览 Unit（不进 m.units，teardown 连带回收）
var _selected := ""           # 详情卡展示对象（角色池轻点 / 场上单位轻点）

# ---- 拖拽态（_process 轮询：松键判定不依赖哪个控件吃掉了 release） ----
var _drag_rid := ""           # 拖拽中的角色 id（空 = 无拖拽）
var _drag_slot := -1          # 拖拽来源槽位（-1 = 来自角色池；≥0 = 场上单位换位/取消）
var _drag_ever_on_board := false  # 本次拖拽是否悬停过棋盘（区分"轻点看详情"与"拖出去取消"）

# UI 引用（_build 内创建）
var _layer: CanvasLayer
var _ghost: PanelContainer
var _ghost_tex: TextureRect
var _ghost_name: Label
var _pool_grid: GridContainer
var _quick: Button
var _confirm: Button
var _count: Label
var _hint: Label
var _d_portrait: TextureRect
var _d_name: Label
var _d_sub: Label
var _d_stats: GridContainer
var _d_extra: Label
var _built := false

const _CHIP := 64  # 角色池头像边长（648p 基准，经 SPX 换算）


## 进入布阵相位：free_slots = 首场自由槽；cap = 生效上限；roster_ids = 角色池（空 = 全部）；
## bound_ids = 强制上阵角色（锁定位）；memory = 上次布阵记忆（无则 {}）
func start(free_slots: Array, cap: int, roster_ids: Array, bound_ids: Array, memory: Dictionary) -> void:
	_slots = free_slots
	_cap = maxi(cap, 0)
	_roster = roster_ids
	_chars = CatalogDB.new().load_characters()
	_bound = bound_ids
	_memory = memory
	_assign = {}
	_selected = ""
	_drag_rid = ""
	_drag_slot = -1
	if not _built:
		_build()
	visible = true
	_apply_memory(_memory)
	_refresh_all()


# ---------------- 拖拽（公开方法：UI 与测试同口径） ----------------

## 开始拖拽角色：已摆位 → 场上换位/取消拖拽（_drag_slot = 原槽）；未摆位 → 角色池上阵拖拽。
## 达上限不拦截拖拽（上限改由 drag_end 落点裁决：空槽拒绝、已占槽替换）；强制角色/不在池子拒绝
func drag_begin(rid: String) -> bool:
	if _bound.has(rid) or not _roster.has(rid):
		return false
	_drag_rid = rid
	_drag_slot = _slot_index_of_rid(rid)
	_drag_ever_on_board = false
	_show_ghost(rid)
	_refresh_marks()  # 替换模式高亮（拖角色池角色且已达上限 → 已占槽标橙红可替换）
	set_process(true)
	return true


## 结束拖拽：cell = 释放时悬停的格子（界外/(-1,-1) = 棋盘外或角色池）。
## 空槽 = 放置/换位（角色池来源达上限拒绝）；已占槽 = 角色池来源替换（被替换者回池）/
## 场上来源交换位置；原槽轻点 = 看详情不动；棋盘外 = 角色池来源→取消（本就未摆）/场上来源→取消上阵
func drag_end(cell: Vector2i) -> void:
	if _drag_rid == "":
		return
	var rid := _drag_rid
	var from := _drag_slot
	_hide_ghost()
	set_process(false)
	_drag_rid = ""
	_drag_slot = -1
	var k := _slot_index_at(cell)
	if from >= 0 and k == from:
		_selected = rid  # 原地轻点 = 看详情，摆放不变
		_flash(_t("hint.drag"))
	elif k >= 0 and not _assign.has(k):
		if from < 0 and _assign.size() >= _cap:
			_flash(_t("hint.cap", {"cap": _cap}))  # 角色池来源放空槽 = 达上限拒绝，摆放不变
		else:
			if from >= 0:
				_assign.erase(from)
			_assign[k] = rid
			_selected = rid
	elif k >= 0:
		if from < 0:
			var old := str(_assign[k])
			_assign[k] = rid  # 角色池来源放已占槽 = 替换（被替换者回池，人数不变）
			_selected = rid
			_flash(_t("hint.replaced", {"name": _char_name(rid), "old": _char_name(old)}))
		else:
			var other := str(_assign[k])
			_assign[k] = rid  # 场上来源放已占槽 = 交换位置（人数不变）
			_assign[from] = other
			_selected = rid
	else:
		if from >= 0:
			_assign.erase(from)  # 拖回角色池/棋盘外 = 取消上阵
			_flash(_t("hint.cancelled", {"name": _char_name(rid)}))
		elif not _drag_ever_on_board:
			_selected = rid  # 角色池轻点 = 看详情
	_refresh_all()


## 棋盘左键按下（main 从 _unhandled_input 路由进来）：按在已摆位单位上 = 开始拖拽该单位。
## 返回 true = 面板已接管（main 不启拖拽平移）；false = 交还 main 走默认平移/点选路径（空地/空槽）
func on_canvas_press(screen_pos: Vector2) -> bool:
	if main == null or main.board == null or _drag_rid != "":
		return false
	var cell := main.board.world_to_grid(main.get_canvas_transform().affine_inverse() * screen_pos)
	var k := _slot_index_at(cell)
	if k >= 0 and _assign.has(k):
		return drag_begin(str(_assign[k]))
	return false


## 拖拽中的逐帧轮询：幽灵跟随鼠标、悬停格白框、松开判定（release 可能被池子控件吃掉，轮询最稳）
func _process(_delta: float) -> void:
	if _drag_rid == "":
		set_process(false)
		return
	var pos := _ghost.get_global_mouse_position()
	_ghost.position = pos - _ghost.size / 2.0
	if main == null or main.board == null:
		return
	var cell := main.board.world_to_grid(main.get_canvas_transform().affine_inverse() * pos)
	if main.board.is_in_bounds(cell):
		_drag_ever_on_board = true
		main.board.set_cursor_cell(cell)
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		drag_end(cell)


# ---------------- 快捷操作 ----------------

## 快速布阵：清空当前摆放，还原上次布阵记忆并按职业多样性自动选将、按槽位序直接落位
func quick_deploy() -> void:
	_assign = {}
	_selected = ""
	_apply_memory(_memory)
	_auto_pick_place()
	if _assign.is_empty():
		_flash(_t("hint.pick"))
	_refresh_all()


## 确认开战（_confirm 回调）：发出 [{slot, character}] + 已摆角色 id（记忆写入用）
func _emit_confirmed() -> void:
	var out: Array = []
	for k: int in _assign:
		out.append({"slot": _slots[k], "character": _assign[k]})
	var squad: Array = []
	for k: int in range(_slots.size()):
		if _assign.has(k):
			squad.append(str(_assign[k]))
	confirmed.emit(out, squad)


# ---------------- 构建 ----------------

func _build() -> void:
	_built = true
	# 根节点铺满视口但不吃事件：棋盘点击经 main._unhandled_input 路由到 on_canvas_press，
	# 只有底部操作条（及其子控件）接收鼠标。
	# UI 必须挂 CanvasLayer（层 3 = 布阵相位独占，HUD 1 < POPUP 2 < DEPLOY 3）：
	# Main 是 Node2D 世界空间、相机有位移缩放，直接挂 Main 的面板会被镜头变换带跑（实机不可见）
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_preset(PRESET_FULL_RECT)
	_layer = CanvasLayer.new()
	_layer.layer = 3
	add_child(_layer)
	var bar := PanelContainer.new()
	bar.set_anchors_preset(PRESET_BOTTOM_WIDE)
	bar.offset_top = -UITheme.SPX(300)
	bar.offset_bottom = 0
	# 用户口径：黑色背景即可
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.97)
	bar.add_theme_stylebox_override("panel", bg)
	# 滚轮在操作条上只归 UI（池子滚动），不透给镜头缩放：
	# ScrollContainer 滚得动/滚不动都不 accept_event（Godot 4 实测事件继续冒泡到 _unhandled_input
	# 触发缩放），由操作条兜底吞掉；悬停棋盘区域的滚轮缩放不受影响
	bar.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and (mb.button_index == MOUSE_BUTTON_WHEEL_UP \
				or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			bar.accept_event())
	_layer.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UITheme.SPX(10))
	bar.add_child(row)
	_build_zone_left(row)
	row.add_child(VSeparator.new())
	_build_zone_mid(row)
	row.add_child(VSeparator.new())
	_build_zone_right(row)
	_build_ghost()


func _build_zone_left(row: HBoxContainer) -> void:
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(UITheme.SPX(210), 0)
	left.size_flags_vertical = SIZE_EXPAND_FILL
	row.add_child(left)
	var title := Label.new()
	title.text = _t("title")
	title.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	left.add_child(title)
	_count = Label.new()
	left.add_child(_count)
	_hint = Label.new()
	_hint.text = _t("hint.drag")  # 常驻操作指引（拖拽口径）
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	_hint.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	_hint.size_flags_vertical = SIZE_EXPAND_FILL
	left.add_child(_hint)
	_quick = Button.new()
	_quick.text = _t("quick")
	_quick.tooltip_text = _t("quick.tip")
	UITheme.light_button_font(_quick)
	_quick.pressed.connect(quick_deploy)
	left.add_child(_quick)
	_confirm = Button.new()
	_confirm.text = _t("confirm")
	_confirm.custom_minimum_size = Vector2(0, UITheme.SPX(44))
	var styles := UITheme.primary_button_styles()
	for st: String in styles:
		_confirm.add_theme_stylebox_override(st, styles[st])
	_confirm.add_theme_color_override("font_color", UITheme.COLOR_PRIMARY_TEXT)
	_confirm.pressed.connect(_emit_confirmed)
	left.add_child(_confirm)


func _build_zone_mid(row: HBoxContainer) -> void:
	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = SIZE_EXPAND_FILL
	mid.size_flags_vertical = SIZE_EXPAND_FILL
	row.add_child(mid)
	var pool_head := HBoxContainer.new()
	var ph := Label.new()
	ph.text = _t("pool.header")
	pool_head.add_child(ph)
	mid.add_child(pool_head)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	mid.add_child(scroll)
	_pool_grid = GridContainer.new()
	_pool_grid.columns = 10  # 固定列数换行（GridContainer 不自动按宽换行），溢出走纵向滚动
	_pool_grid.size_flags_horizontal = SIZE_EXPAND_FILL
	_pool_grid.add_theme_constant_override("h_separation", UITheme.SPX(6))
	_pool_grid.add_theme_constant_override("v_separation", UITheme.SPX(4))
	scroll.add_child(_pool_grid)


func _build_zone_right(row: HBoxContainer) -> void:
	# 详情卡（用户口径：从简——头像 + 名字/职业/等级 + 五维两行网格 + 技能/天赋文本行）
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(UITheme.SPX(300), 0)
	right.size_flags_vertical = SIZE_EXPAND_FILL
	row.add_child(right)
	var top := HBoxContainer.new()
	right.add_child(top)
	_d_portrait = TextureRect.new()
	_d_portrait.custom_minimum_size = Vector2(UITheme.SPX(76), UITheme.SPX(76))
	_d_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_d_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	top.add_child(_d_portrait)
	var name_col := VBoxContainer.new()
	name_col.size_flags_horizontal = SIZE_EXPAND_FILL
	top.add_child(name_col)
	_d_name = Label.new()
	_d_name.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	name_col.add_child(_d_name)
	_d_sub = Label.new()
	_d_sub.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	_d_sub.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	name_col.add_child(_d_sub)
	_d_stats = GridContainer.new()
	_d_stats.columns = 2
	right.add_child(_d_stats)
	_d_extra = Label.new()
	_d_extra.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_extra.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	_d_extra.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	_d_extra.size_flags_vertical = SIZE_EXPAND_FILL
	right.add_child(_d_extra)


## 拖拽幽灵（跟随鼠标的半透明头像卡）：_process 驱动位置，层 3 屏幕空间最上层
func _build_ghost() -> void:
	_ghost = PanelContainer.new()
	_ghost.visible = false
	_ghost.modulate.a = 0.85
	_ghost.add_theme_stylebox_override("panel", UITheme.chip_style(Color(0.16, 0.17, 0.16), UITheme.COLOR_PRIMARY))
	var hb := HBoxContainer.new()
	_ghost.add_child(hb)
	_ghost_tex = TextureRect.new()
	_ghost_tex.custom_minimum_size = Vector2(UITheme.SPX(40), UITheme.SPX(40))
	_ghost_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_ghost_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hb.add_child(_ghost_tex)
	_ghost_name = Label.new()
	_ghost_name.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	hb.add_child(_ghost_name)
	_layer.add_child(_ghost)


func _show_ghost(rid: String) -> void:
	if _ghost == null:
		return
	if main != null and main.icon_db != null:
		var prof: Dictionary = _chars.get(rid, {})
		_ghost_tex.texture = main.icon_db.get_portrait(str(prof.get("portrait", ""))) \
			if str(prof.get("portrait", "")) != "" else main.icon_db.get_portrait(rid)
	_ghost_name.text = _char_name(rid)
	_ghost.visible = true


func _hide_ghost() -> void:
	if _ghost != null:
		_ghost.visible = false


# ---------------- 刷新 ----------------

func _refresh_all() -> void:
	_refresh_pool()
	_refresh_detail()
	_refresh_count()
	_refresh_marks()
	_sync_previews()


## 角色池网格：全量重建（规模 34，重建成本可忽略）；已上阵 = 绿底 + ✓ 前缀
func _refresh_pool() -> void:
	if _pool_grid == null:
		return
	for c: Node in _pool_grid.get_children():
		_pool_grid.remove_child(c)
		c.queue_free()
	for rid: String in _roster:
		if _bound.has(rid):
			continue
		_pool_grid.add_child(_make_chip(rid))


## 角色池头像芯片：左键按下 = 开始拖拽（drag_begin 内部区分上阵/换位/上限拒绝）
func _make_chip(rid: String) -> Control:
	var placed := _assign.values().has(rid)
	var chip := PanelContainer.new()
	chip.custom_minimum_size = Vector2(UITheme.SPX(_CHIP + 12), UITheme.SPX(_CHIP + 26))
	var bg := Color(0.13, 0.22, 0.13) if placed else Color(0.16, 0.17, 0.16)
	chip.add_theme_stylebox_override("panel", UITheme.chip_style(bg, Color(0.30, 0.32, 0.30)))
	var vb := VBoxContainer.new()
	chip.add_child(vb)
	var tex := TextureRect.new()
	tex.custom_minimum_size = Vector2(UITheme.SPX(_CHIP - 6), UITheme.SPX(_CHIP - 6))
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if main != null and main.icon_db != null:
		var prof: Dictionary = _chars.get(rid, {})
		tex.texture = main.icon_db.get_portrait(str(prof.get("portrait", ""))) \
			if str(prof.get("portrait", "")) != "" else main.icon_db.get_portrait(rid)
	vb.add_child(tex)
	var nm := Label.new()
	nm.text = ("✓ " if placed else "") + _char_name(rid)
	nm.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	nm.clip_text = true
	vb.add_child(nm)
	chip.tooltip_text = _t("hint.occupied.tip") if placed else _char_name(rid)
	chip.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			drag_begin(rid))
	return chip


func _refresh_detail() -> void:
	var rid := _selected
	for c: Node in _d_stats.get_children():
		_d_stats.remove_child(c)
		c.queue_free()
	if rid == "" or not _chars.has(rid):
		_d_portrait.texture = null
		_d_name.text = ""
		_d_sub.text = ""
		_d_extra.text = _t("hint.empty.detail")
		return
	var prof: Dictionary = _chars[rid]
	_d_name.text = _char_name(rid)
	_d_sub.text = "Lv%d · %s" % [int(prof.get("level", 1)), _class_name(prof)]
	if main != null and main.icon_db != null:
		_d_portrait.texture = main.icon_db.get_portrait(str(prof.get("portrait", ""))) \
			if str(prof.get("portrait", "")) != "" else main.icon_db.get_portrait(rid)
	# 五维预览：职业 base + growth × (Lv-1)，与 unit_factory 出厂公式同口径（不含成长线/被动）
	var stats := _stat_preview(prof)
	# key 已是拍平全名（hp/mp 走 deploy 段，其余复用 drawer 段）→ _flat_t 不再补 deploy. 前缀
	var stat_defs := [["hp", "deploy.stat.hp"], ["mp", "deploy.stat.mp"],
		["atk", "drawer.stat.atk.name"], ["def", "drawer.stat.def.name"],
		["range", "drawer.stat.range.name"], ["move", "drawer.stat.move.name"]]
	for def: Array in stat_defs:
		var lab := Label.new()
		if stats.has(def[0]):
			lab.text = "%s %d" % [_flat_t(def[1]), int(stats[def[0]])]
		else:
			lab.text = _flat_t(def[1]) + " -"
		lab.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		_d_stats.add_child(lab)
	# 技能/天赋文本行（内容层名不经 TextDB，直接读配置）
	var skills: Array[String] = []
	for sid: Variant in prof.get("skills", []):
		skills.append(str(main.skill_defs.get(str(sid), {}).get("name", sid)) if main != null else str(sid))
	var talents: Array[String] = []
	if main != null and main.ability_cfg != null:
		for tid: Variant in prof.get("talents", {}):
			talents.append(str(main.ability_cfg.get_talent(str(tid)).get("name", tid)))
	var lines: Array[String] = []
	if not skills.is_empty():
		lines.append(_t("detail.skills") + "：" + "、".join(skills))
	if not talents.is_empty():
		lines.append(_t("detail.talents") + "：" + "、".join(talents))
	_d_extra.text = "\n".join(lines)


func _refresh_count() -> void:
	_count.text = _t("count", {"cur": _assign.size(), "cap": _cap})
	_count.add_theme_color_override("font_color",
		Color(1.0, 0.6, 0.35) if _assign.size() >= _cap and _cap > 0 else Color(1, 1, 1))


## 槽位高亮：空槽 = 蓝铺地 + 蓝色锁定角标呼吸闪烁（可上阵提示，复用 AttackableMarks 动画）；
## 已占槽 = 绿铺地（HL_HEAL）。替换模式（拖拽进行中：来源角色池且已达上限）= 已占槽改标橙红
## （HL_RANGE_ATK）传达"放下即替换"，空槽放下会被上限拒绝故不铺蓝；相位独占高亮层与角标层
func _refresh_marks() -> void:
	if main == null or main.board == null:
		return
	var free_cells: Array = []
	var taken_cells: Array = []
	for k: int in range(_slots.size()):
		var s: Dictionary = _slots[k]
		var c := Vector2i(int(s.get("x", -1)), int(s.get("y", -1)))
		(taken_cells if _assign.has(k) else free_cells).append(c)
	main.board.clear_highlights()
	var replace_mode := _drag_rid != "" and _drag_slot < 0 and _assign.size() >= _cap
	if replace_mode:
		main.board.highlight_cells(taken_cells, GridBoard.HL_RANGE_ATK)
		main.board.set_attackable_marks(taken_cells, Color(1.00, 0.55, 0.25))
	else:
		main.board.highlight_cells(free_cells, GridBoard.HL_MOVE)
		main.board.highlight_cells(taken_cells, GridBoard.HL_HEAL)
		main.board.set_attackable_marks(free_cells, Color(0.35, 0.75, 1.00))


## 战场预览同步：已摆位的角色在槽位生成预览单位（真实贴图/序列帧/血条，朝向 = 槽位 dir），
## 换位时原位复用并挪位/转向；撤回/取消即回收。预览不进 m.units —— 纯视觉，
## 确认开战由 main 先 teardown 再生成真单位
func _sync_previews() -> void:
	if main == null:
		return
	var placed: Array = []
	for k: int in _assign:
		placed.append(str(_assign[k]))
	for rid: String in placed:
		var k := _slot_index_of_rid(rid)
		if k < 0:
			continue
		var s: Dictionary = _slots[k]
		var cell := Vector2i(int(s.get("x", -1)), int(s.get("y", -1)))
		if _previews.has(rid) and is_instance_valid(_previews[rid]):
			var u0: Unit = _previews[rid]
			if u0.anchor_cell() != cell:
				u0.position = main.board.grid_to_world(cell)
				_apply_slot_dir(u0, s)
			continue
		var u: Unit = main.spawn_deploy_preview({"character": rid, "team": "player",
			"x": cell.x, "y": cell.y, "size": 1,
			"dir": str(s.get("dir", "down"))})
		if u != null:
			_previews[rid] = u
	for rid: Variant in _previews.keys():
		if not placed.has(str(rid)):
			var u: Unit = _previews[rid]
			if is_instance_valid(u):
				u.queue_free()
			_previews.erase(rid)


# ---------------- 内部 ----------------

## 布阵记忆入场：只还原 assign（场上即编队——旧档 squad 里未摆位的成员不再带出）；
## 槽位按 "x,y" 键对回下标，角色须在池、非强制、不重复
func _apply_memory(memory: Dictionary) -> void:
	if memory.is_empty():
		return
	var raw_assign: Variant = memory.get("assign", {})
	if typeof(raw_assign) != TYPE_DICTIONARY:
		return
	for k: Variant in raw_assign:
		var idx := _slot_index_at(_cell_from_key(str(k)))
		var rid := str(raw_assign[k])
		if idx >= 0 and _roster.has(rid) and not _bound.has(rid) \
				and not _assign.values().has(rid):
			_assign[idx] = rid


## 自动选将补满并直接落位（职业多样性轮转，只取未上阵者，按槽位序填空槽）
func _auto_pick_place() -> void:
	var by_class: Dictionary = {}
	for rid: String in _roster:
		if _bound.has(rid) or _assign.values().has(rid):
			continue
		var cid := str(_chars.get(rid, {}).get("class", ""))
		if not by_class.has(cid):
			by_class[cid] = []
		(by_class[cid] as Array).append(rid)
	var guard := 0
	while _assign.size() < _cap and guard < 1000:
		guard += 1
		var progressed := false
		for cid: String in by_class:
			if _assign.size() >= _cap:
				break
			if (by_class[cid] as Array).is_empty():
				continue
			var rid := str((by_class[cid] as Array).pop_front())
			var k := _first_empty_slot()
			if k >= 0:
				_assign[k] = rid
			progressed = true
		if not progressed:
			break


func _first_empty_slot() -> int:
	for k: int in range(_slots.size()):
		if not _assign.has(k):
			return k
	return -1


func _slot_index_at(cell: Vector2i) -> int:
	for k: int in range(_slots.size()):
		var s: Dictionary = _slots[k]
		if int(s.get("x", -1)) == cell.x and int(s.get("y", -1)) == cell.y:
			return k
	return -1


func _slot_index_of_rid(rid: String) -> int:
	for k: int in _assign:
		if str(_assign[k]) == rid:
			return k
	return -1


func _cell_from_key(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


## 预览单位挪位后朝向 = 槽位 dir（与 unit_factory 出生朝向同映射）
func _apply_slot_dir(u: Unit, s: Dictionary) -> void:
	match str(s.get("dir", "")):
		"up":
			u.restore_facing(Unit.Facing.UP)
		"left":
			u.restore_facing(Unit.Facing.LEFT)
		"right":
			u.restore_facing(Unit.Facing.RIGHT)
		_:
			u.restore_facing(Unit.Facing.DOWN)


## 属性预览：职业 base + growth × (Lv-1)（unit_factory 出厂公式同口径；成长线/被动不计）
func _stat_preview(prof: Dictionary) -> Dictionary:
	var out := {}
	if main == null:
		return out
	var cid := str(prof.get("class", ""))
	if not main.class_defs.has(cid):
		return out
	var cdef: Dictionary = main.class_defs[cid]
	var lv := int(prof.get("level", 1))
	var base: Dictionary = cdef.get("base", {})
	var growth: Dictionary = cdef.get("growth", {})
	for key: Variant in base:
		# tec/technique 已随暴击体系移除（2026-11-20）：旧键跳过
		if str(key) == "tec" or str(key) == "technique":
			continue
		out[str(key)] = int(round(float(base[key]) + float(growth.get(key, 0)) * (lv - 1)))
	return out


func _char_name(rid: String) -> String:
	return str(_chars.get(rid, {}).get("name", rid))


func _class_name(prof: Dictionary) -> String:
	if main == null or not prof.has("class"):
		return ""
	return str(main.class_defs.get(str(prof["class"]), {}).get("name", ""))


func _t(key: String, args := {}) -> String:
	if main != null and main.text_db != null:
		return main.text_db.plain("deploy." + key, args)
	return key


## 全 key 文本查询（不补 deploy. 前缀：跨段复用 key 已是拍平全名，见 _refresh_detail 五维标签）
func _flat_t(key: String) -> String:
	if main != null and main.text_db != null:
		return main.text_db.plain(key)
	return key


func _flash(msg: String) -> void:
	_hint.text = msg


## 相位结束（main 确认后调用）：回收战场预览、清高亮/角标/光标、移除面板
func teardown() -> void:
	_drag_rid = ""
	set_process(false)
	for rid: Variant in _previews:
		var u: Unit = _previews[rid]
		if is_instance_valid(u):
			u.queue_free()
	_previews = {}
	if main != null and main.board != null:
		main.board.clear_highlights()
		main.board.set_attackable_marks([])
		main.board.set_cursor_cell(GridBoard.CURSOR_OFF)
	queue_free()
