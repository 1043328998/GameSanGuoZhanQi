class_name DeployPanel
extends Control
## 上阵/布阵相位面板（2026-11-19 拖拽改版，取代 2026-11-18 两段式）：
## 角色池拖拽上阵——从角色池把角色拖到战场格子上即完成上阵，战场即时生成预览单位
##（idle 序列帧/贴图 + 血条 + 职业芯片，spawn_deploy_preview 通路，确认后原槽位换真单位）。
## 拖动场上单位 = 换位/交换；拖角色到已占槽 = 替换/交换（被替换者回池，人数不变）；
## 拖回角色池/棋盘外 = 取消上阵；轻点场上单位 = 看详情。
## 双击（2026-12-05）：单击松手武装 300ms 窗口，窗口内再按同角色 = 双击动作——
## 未上阵角色双击 = 快速落第一个空槽（达上限拒绝并提示，不自动替换）；
## 已上阵角色/场上单位双击 = 下阵。单击看详情语义不变，双击优先于详情。
## 已上阵表现（2026-12-05）：头像压暗 + 头像底部「已上阵」深色角标（替代旧绿底 + ✓ 前缀）。
## 无编队系统：上阵状态唯一真相 = 场上摆放表 _assign（槽位下标 -> 角色 id），"带了谁"= 场上摆了谁。
## 可上阵格 = 蓝色铺地（HL_MOVE）+ 锁定角标呼吸/脉冲环闪烁（复用 board.set_attackable_marks，蓝色语义）。
## 快速布阵 = 记忆还原 + 按职业多样性自动选将并直接落位；布阵记忆格式不变（squad = 已摆角色，兼容旧档）。
## 强制上阵（绑定槽）已在场，锁定位不占上限不可动；朝向恒为槽位 dir（用户定调，玩家不可改）。
## busy 期由 main 路由棋盘左键到 on_canvas_press；保存入口在相位内禁用（save_system 守卫）。
## 确认开战（2026-11-30）：未达上限且角色池还有可上阵角色时先弹二次确认（防手滑少带人），
## 达上限或池已无人可派则直接发出（_on_confirm_pressed → _emit_confirmed）。
## UI 挂 CanvasLayer 层 3（屏幕空间；Main 是 Node2D 世界空间，直接挂会被镜头变换带跑实机不可见）。
## 详情卡（2026-11-28 补全）：技能/天赋/被动逐条「名称 + 描述」滚动列表——
## {param} 按生效定义填充、【/攻击N%/】按上下文实化（已摆位用预览单位，未摆位用职业预览属性）；
## 松键路由 on_canvas_click：点敌人/强制上阵单位 = 详情卡切单位视图（六维 eff 口径 + 天赋/技能，再点收起）。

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
var _view_unit: Unit = null   # 单位视图对象（点敌人/强制上阵单位查看；优先于 _selected）

# ---- 拖拽态（_process 轮询：松键判定不依赖哪个控件吃掉了 release） ----
var _drag_rid := ""           # 拖拽中的角色 id（空 = 无拖拽）
var _drag_slot := -1          # 拖拽来源槽位（-1 = 来自角色池；≥0 = 场上单位换位/取消）
var _drag_ever_on_board := false  # 本次拖拽是否悬停过棋盘（区分"轻点看详情"与"拖出去取消"）

# ---- 双击窗口（单击松手武装，窗口内同角色再按 = 双击动作；双击优先于看详情）----
const DBL_CLICK_MS := 300
var _click_armed_rid := ""        # 单击已松手、待双击确认的角色 id（空 = 窗口未开）
var _click_armed_until := 0       # 双击窗口截止（Time.get_ticks_msec 毫秒）

# UI 引用（_build 内创建）
var _layer: CanvasLayer
var _ghost: PanelContainer
var _ghost_tex: TextureRect
var _ghost_name: Label
var _pool_grid: HFlowContainer
var _quick: Button
var _confirm: Button
var _undercap_confirm: ConfirmationDialog  # 未达上限开战二次确认（懒建复用，2026-11-30）
var _count: Label
var _hint: Label
var _d_portrait: TextureRect
var _d_name: Label
var _d_sub: Label
var _d_stats: GridContainer
var _d_scroll: ScrollContainer     # 技能/天赋/被动列表滚动区（2026-11-28 详情补全）
var _d_list: VBoxContainer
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
	_click_armed_rid = ""  # 落点产生变更即作废上次单击的双击窗口；看详情分支会重新武装
	var k := _slot_index_at(cell)
	if from >= 0 and k == from:
		_selected = rid  # 原地轻点 = 看详情，摆放不变
		_arm_click(rid)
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
			_arm_click(rid)
	if _selected != "":
		_view_unit = null  # 角色详情与单位视图互斥：选中角色即让位（2026-11-28）
	_refresh_all()


## 棋盘左键按下（main 从 _unhandled_input 路由进来）：按在已摆位单位上 = 开始拖拽该单位。
## 返回 true = 面板已接管（main 不启拖拽平移）；false = 交还 main 走默认平移/点选路径（空地/空槽）
func on_canvas_press(screen_pos: Vector2) -> bool:
	if main == null or main.board == null or _drag_rid != "":
		return false
	var cell := main.board.world_to_grid(main.get_canvas_transform().affine_inverse() * screen_pos)
	var k := _slot_index_at(cell)
	if k >= 0 and _assign.has(k):
		var rid := str(_assign[k])
		if _consume_double_click(rid):  # 窗口内再按场上单位 = 双击下阵
			return true
		return drag_begin(rid)
	return false


## 棋盘左键"点选"出口（2026-11-28：main 松键路由；布阵相位 busy 冻结期 _handle_left_click 进不去，
## 点敌人/强制上阵单位在此查看）：点场上真实单位 = 详情卡切单位视图（再点同一单位收起）。
## 预览单位不进 main.units 拿不到 → false 交还（无操作，等同点空地）
func on_canvas_click(screen_pos: Vector2) -> bool:
	if main == null or main.board == null:
		return false
	var cell := main.board.world_to_grid(main.get_canvas_transform().affine_inverse() * screen_pos)
	if not main.board.is_in_bounds(cell):
		return false
	var u := Rules.unit_at(cell, main.units)
	if u == null or u.hp <= 0:
		return false
	_view_unit = null if _view_unit == u else u
	_selected = ""  # 单位视图优先于角色详情：点角色池/场上单位即恢复角色视图
	main.board.set_cursor_cell(cell)  # 白框 = 点击落点反馈（与战斗期点选同口径）
	_refresh_detail()
	return true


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


# ---------------- 双击（2026-12-05：单击看详情，窗口内再按 = 双击动作） ----------------

## 武装双击窗口：单击松手（原地轻点看详情）时调用；窗口内同角色再次按下由
## _consume_double_click 消费为双击动作。drag_end 落点有变更时窗口作废重开。
func _arm_click(rid: String) -> void:
	_click_armed_rid = rid
	_click_armed_until = Time.get_ticks_msec() + DBL_CLICK_MS


## 消费双击：窗口内且同角色 → 执行动作（已上阵 = 下阵；未上阵 = 快速落第一个空槽），
## 返回 true = 本次按下已被双击接管（调用方不再开拖）。窗口过期/角色不符 → false 走原路径。
func _consume_double_click(rid: String) -> bool:
	if _click_armed_rid != rid or Time.get_ticks_msec() > _click_armed_until:
		return false
	_click_armed_rid = ""
	if _assign.values().has(rid):
		_undeploy_rid(rid)
	else:
		_deploy_rid_first_empty(rid)
	return true


## 双击上阵：未摆位角色落到第一个空槽（等同拖上阵，预览单位照常生成）；
## 达上限拒绝并提示（不自动替换，替换必须显式拖到已占槽），无空槽同理提示
func _deploy_rid_first_empty(rid: String) -> void:
	if _assign.values().has(rid):
		return
	if _assign.size() >= _cap:
		_flash(_t("hint.cap", {"cap": _cap}))
		return
	var k := _first_empty_slot()
	if k < 0:
		_flash(_t("hint.cap", {"cap": _cap}))
		return
	_assign[k] = rid
	_selected = rid  # 双击上阵后顺带展示详情
	_view_unit = null
	_refresh_all()


## 双击下阵：已摆位角色撤出战场（等同拖回棋盘外，预览回收）
func _undeploy_rid(rid: String) -> void:
	var k := _slot_index_of_rid(rid)
	if k < 0:
		return
	_assign.erase(k)
	_selected = ""
	_view_unit = null
	_flash(_t("hint.cancelled", {"name": _char_name(rid)}))
	_refresh_all()


# ---------------- 快捷操作 ----------------

## 快速布阵：清空当前摆放，还原上次布阵记忆并按职业多样性自动选将、按槽位序直接落位
func quick_deploy() -> void:
	_assign = {}
	_selected = ""
	_view_unit = null
	_apply_memory(_memory)
	_auto_pick_place()
	if _assign.is_empty():
		_flash(_t("hint.pick"))
	_refresh_all()


## 确认开战入口（2026-11-30）：未达上限且角色池还有可上阵角色 → 二次确认弹窗（防手滑少带人）；
## 达上限 / 池已无可上阵角色（未满也无人可派）→ 提醒无意义，直接发出
func _on_confirm_pressed() -> void:
	if _assign.size() >= _cap:
		_emit_confirmed()
		return
	var has_bench := false
	for rid: Variant in _roster:
		var rs := str(rid)
		if rs != "" and not _bound.has(rs) and not _assign.values().has(rs):
			has_bench = true
			break
	if not has_bench:
		_emit_confirmed()
		return
	_ensure_undercap_confirm()
	if _undercap_confirm.visible:
		return  # 弹窗已开（连按兜底），不再叠一层
	_undercap_confirm.dialog_text = _t("confirm.undercap", {"cur": _assign.size(), "cap": _cap})
	_undercap_confirm.popup_centered()


## 未达上限确认弹窗（懒建一次复用，口径对齐 main 结束回合确认）：OK = 仍要开战，取消 = 留布阵
func _ensure_undercap_confirm() -> void:
	if _undercap_confirm != null:
		return
	_undercap_confirm = ConfirmationDialog.new()
	_undercap_confirm.title = _t("title")
	_undercap_confirm.ok_button_text = _t("confirm.undercap.ok")
	_undercap_confirm.cancel_button_text = _t("confirm.undercap.cancel")
	_undercap_confirm.confirmed.connect(_emit_confirmed)
	add_child(_undercap_confirm)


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
	_confirm.pressed.connect(_on_confirm_pressed)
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
	# 流式换行（2026-11-28 修复底栏横向溢出）：GridContainer 固定 10 列的最小宽 1360px +
	# 左区 350 + 右区 500 > 1080p 视口 1920 → 右下详情卡被挤出屏幕右侧、内容截断。
	# HFlowContainer 最小宽 = 单芯片，随可用宽自动换列（窗口 aspect=expand 任意宽窄都自适应），
	# 纵向放不下仍走 ScrollContainer 滚动；行首对齐、仅末行不满，视觉仍是网格
	_pool_grid = HFlowContainer.new()
	_pool_grid.size_flags_horizontal = SIZE_EXPAND_FILL
	_pool_grid.add_theme_constant_override("h_separation", UITheme.SPX(6))
	_pool_grid.add_theme_constant_override("v_separation", UITheme.SPX(4))
	scroll.add_child(_pool_grid)


func _build_zone_right(row: HBoxContainer) -> void:
	# 详情卡：头像 + 名字/职业/等级 + 六维两行网格 + 技能/天赋/被动「名称+描述」滚动列表
	#（2026-11-28 补全：描述含 {param} 填充与【/攻击N%/】实化；点敌人时同卡切单位视图）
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
	_d_scroll = ScrollContainer.new()
	_d_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_d_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(_d_scroll)
	_d_list = VBoxContainer.new()
	_d_list.size_flags_horizontal = SIZE_EXPAND_FILL
	_d_list.add_theme_constant_override("separation", UITheme.SPX(4))
	_d_scroll.add_child(_d_list)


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


## 角色池网格：全量重建（规模 34，重建成本可忽略）；已上阵 = 头像压暗 + 「已上阵」角标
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


## 角色池头像芯片：左键按下 = 开始拖拽（drag_begin 内部区分上阵/换位/上限拒绝）；
## 已摆位 = 头像压暗 + 底部「已上阵」深色角标（2026-12-05 改版，替代旧绿底 + ✓ 前缀）；
## 双击（单击松手后的 300ms 窗口内再按本芯片）= 快速上阵/下阵，优先于拖拽
func _make_chip(rid: String) -> Control:
	var placed := _assign.values().has(rid)
	var chip := PanelContainer.new()
	chip.custom_minimum_size = Vector2(UITheme.SPX(_CHIP + 12), UITheme.SPX(_CHIP + 26))
	chip.add_theme_stylebox_override("panel", UITheme.chip_style(Color(0.16, 0.17, 0.16),
		Color(0.30, 0.32, 0.30)))
	var vb := VBoxContainer.new()
	chip.add_child(vb)
	# 头像 + 角标共用一个固定尺寸容器：角标锚定在头像底部横带（不遮脸主体）
	# 芯片内全部子控件必须 MOUSE_FILTER_IGNORE——默认 STOP 会吃掉点击，
	# chip.gui_input（拖拽/双击唯一入口）收不到落在头像/角标/名字上的左键（2026-12-05 实证修复）
	var tex_wrap := Control.new()
	tex_wrap.custom_minimum_size = Vector2(UITheme.SPX(_CHIP - 6), UITheme.SPX(_CHIP - 6))
	tex_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(tex_wrap)
	var tex := TextureRect.new()
	tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if main != null and main.icon_db != null:
		var prof: Dictionary = _chars.get(rid, {})
		tex.texture = main.icon_db.get_portrait(str(prof.get("portrait", ""))) \
			if str(prof.get("portrait", "")) != "" else main.icon_db.get_portrait(rid)
	tex_wrap.add_child(tex)
	var nm := Label.new()
	nm.text = _char_name(rid)
	nm.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	nm.clip_text = true
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(nm)
	if placed:
		tex.modulate = Color(1, 1, 1, 0.35)  # 头像压暗 = 已上阵的主信号
		nm.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
		var banner := PanelContainer.new()
		banner.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		banner.offset_top = -UITheme.SPX(20)
		banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bbg := StyleBoxFlat.new()
		bbg.bg_color = Color(0, 0, 0, 0.55)
		banner.add_theme_stylebox_override("panel", bbg)
		var bl := Label.new()
		bl.text = _t("pool.placed")
		bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bl.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		bl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		banner.add_child(bl)
		tex_wrap.add_child(banner)
	chip.tooltip_text = _t("hint.occupied.tip") if placed else _char_name(rid)
	chip.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			if _consume_double_click(rid):  # 双击窗口内再按 = 快速上阵/下阵
				return
			drag_begin(rid))
	return chip


func _refresh_detail() -> void:
	for c: Node in _d_stats.get_children():
		_d_stats.remove_child(c)
		c.queue_free()
	if _d_list != null:
		for c: Node in _d_list.get_children():
			_d_list.remove_child(c)
			c.queue_free()
	# 单位视图（点敌人/强制上阵单位查看）优先；单位已释放（兜底）回落角色详情
	if _view_unit != null and not is_instance_valid(_view_unit):
		_view_unit = null
	if _view_unit != null:
		_fill_unit_detail(_view_unit)
		return
	var rid := _selected
	if rid == "" or not _chars.has(rid):
		_d_portrait.texture = null
		_d_name.text = ""
		_d_sub.text = ""
		_d_name.remove_theme_color_override("font_color")
		_add_hint(_t("hint.empty.detail"))
		return
	var prof: Dictionary = _chars[rid]
	_d_name.text = _char_name(rid)
	_d_name.remove_theme_color_override("font_color")
	_d_sub.text = "Lv%d · %s" % [int(prof.get("level", 1)), _class_name(prof)]
	if main != null and main.icon_db != null:
		_d_portrait.texture = main.icon_db.get_portrait(str(prof.get("portrait", ""))) \
			if str(prof.get("portrait", "")) != "" else main.icon_db.get_portrait(rid)
	# 六维预览：职业 base + growth × (Lv-1)，与 unit_factory 出厂公式同口径（不含成长线/被动）
	var stats := _stat_preview(prof)
	# key 已是拍平全名（hp/mp 走 deploy 段，其余复用 drawer 段）→ _flat_t 不再补 deploy. 前缀
	var stat_defs := [["hp", "deploy.stat.hp"], ["mp", "deploy.stat.mp"],
		["atk", "drawer.stat.atk.name"], ["def", "drawer.stat.def.name"],
		["range", "drawer.stat.range.name"], ["move", "drawer.stat.move.name"]]
	var rows: Array = []
	for def: Array in stat_defs:
		var val := str(int(stats[def[0]])) if stats.has(def[0]) else "-"
		if def[0] == "range" and stats.has("range"):
			# 射程文本化（2026-11-28，与属性面板同口径）：数字 + 职业射程形状 → 「菱形N格/十字N格/弓兵N格」
			var cdef_rng: Dictionary = main.class_defs.get(str(prof.get("class", "")), {})
			val = CharacterStatusPanel._range_text(str(cdef_rng.get("range_pattern", "diamond")),
				int(stats["range"]))
		rows.append([def[1], val, def[0]])
	_fill_stat_rows(rows)
	_fill_char_abilities(rid, prof, stats)


## 六维网格填充：rows = [[拍平文本键, 显示值, 属性id], ...]（unit 视图预格式化 "12/12"，角色视图纯整数）
## 2026-12-01：属性行悬停 tooltip 复用 drawer.stat.<id>.desc（与中区属性面板同批文案键，
## TextDB 缺键守卫——无 desc 的行不出提示）
func _fill_stat_rows(rows: Array) -> void:
	for row: Array in rows:
		var lab := Label.new()
		lab.text = "%s %s" % [_flat_t(str(row[0])), str(row[1])]
		lab.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
		_d_stats.add_child(lab)
		var desc_key := "drawer.stat.%s.desc" % str(row[2])
		if main != null and main.text_db != null and main.text_db.has(desc_key):
			TipLayer.bind(_tip_layer(), lab, _flat_t(str(row[0])), [_flat_t(desc_key)])


## 悬停 tooltip 层（main/hud 缺省时静默降级，与 CharacterStatusPanel/SkillPanel 同口径）
func _tip_layer() -> TipLayer:
	return main.hud.tip_layer if main != null and main.hud != null else null


## 角色技能/天赋/被动详情列表：逐条「名称 + 描述」——描述 = 仓库原文 → {param} 按生效定义填充
##（与中区 collect_talents 同口径）→ 【/攻击N%/】实化：已摆位用预览单位（含被动加成），
## 未摆位退职业预览属性字典；天赋/被动分归属与 unit_factory 同口径（talent_defs kind 分流）
func _fill_char_abilities(rid: String, prof: Dictionary, stats: Dictionary) -> void:
	if main == null:
		return
	var u: Unit = null
	if _previews.has(rid) and is_instance_valid(_previews[rid]):
		u = _previews[rid]
	# 主动技能
	var skill_ids: Array = []
	for sid: Variant in prof.get("skills", []):
		skill_ids.append(str(sid))
	if not skill_ids.is_empty():
		_add_section(_t("detail.skills"))
		for sid: String in skill_ids:
			var sdef: Dictionary = main.skill_defs.get(sid, {})
			var sname := str(sdef.get("name", sid))
			var mp: int = int(sdef.get("params", {}).get("mp_cost", 0))
			if mp > 0:
				sname += " · " + _t("detail.mp", {"mp": mp})
			var desc := str(sdef.get("description", ""))
			desc = AbilityDesc.format(desc, u) if u != null else AbilityDesc.format_with_stats(desc, stats)
			_add_entry(sname, desc, InfoDrawer.COLOR_SKILL)
	# 天赋（kind="talent"）与被动（kind="passive"）分节
	var tids: Array = []
	for tid: Variant in prof.get("talents", {}):
		tids.append(str(tid))
	var talent_ids: Array = []
	var passive_ids: Array = []
	for tid: String in tids:
		if str(main.talent_defs.get(tid, {}).get("kind", "talent")) == "passive":
			passive_ids.append(tid)
		else:
			talent_ids.append(tid)
	if not talent_ids.is_empty():
		_add_section(_t("detail.talents"))
		for tid: String in talent_ids:
			_add_talent_entry(tid, maxi(1, int(prof["talents"][tid])), u, stats)
	if not passive_ids.is_empty():
		_add_section(_t("detail.passives"))
		for tid: String in passive_ids:
			_add_talent_entry(tid, maxi(1, int(prof["talents"][tid])), u, stats)


## 单位视图（点敌人/强制上阵单位查看，2026-11-28）：名字（队伍色）+ Lv/职业/阵营签 +
## 六维（战斗中 eff 实时口径，血蓝给当前/最大）+ 天赋（复用中区 collect_talents：rank 后缀 +
## {param} 填充 + 职业触发规则殿后）+ 被动 + 主动技能（AbilityDesc 用本单位实化）
func _fill_unit_detail(u: Unit) -> void:
	_d_portrait.texture = _unit_portrait(u)
	_d_name.text = u.unit_name
	var is_enemy := main != null and u.team != main.TEAM_PLAYER
	_d_name.add_theme_color_override("font_color", UITheme.COLOR_TEAM_ENEMY if is_enemy \
		else UITheme.COLOR_TEAM_PLAYER)
	var team_label := _t("detail.team.enemy") if is_enemy else _t("detail.team.ally")
	_d_sub.text = "Lv%d · %s · %s" % [u.level, u.cls_name, team_label]
	var mp_text := "%d/%d" % [u.mp, u.max_mp] if u.max_mp > 0 else "-"
	_fill_stat_rows([
		["deploy.stat.hp", "%d/%d" % [u.hp, u.max_hp], "hp"],
		["deploy.stat.mp", mp_text, "mp"],
		["drawer.stat.atk.name", str(u.eff_atk()), "atk"],
		["drawer.stat.def.name", str(u.eff_def()), "def"],
		["drawer.stat.range.name", CharacterStatusPanel._range_text(u.range_pattern, u.range), "range"],
		["drawer.stat.move.name", str(u.move), "move"],
	])
	if main == null:
		return
	if not u.skills.is_empty():
		_add_section(_t("detail.skills"))
		for sid: Variant in u.skills:
			var sdef: Dictionary = main.skill_defs.get(str(sid), {})
			var sname := str(sdef.get("name", str(sid)))
			var mp: int = int(sdef.get("params", {}).get("mp_cost", 0))
			if mp > 0:
				sname += " · " + _t("detail.mp", {"mp": mp})
			_add_entry(sname, AbilityDesc.format(str(sdef.get("description", "")), u), InfoDrawer.COLOR_SKILL)
	var talents: Array = CharacterStatusPanel.collect_talents(main, u)
	if not talents.is_empty():
		_add_section(_t("detail.talents"))
		for t: Dictionary in talents:
			_add_entry(str(t.get("name", "")),
				AbilityDesc.format(str(t.get("desc", "")), u), InfoDrawer.COLOR_BUFF)
	if not u.passives.is_empty():
		_add_section(_t("detail.passives"))
		for tid: Variant in u.passives:
			_add_talent_entry(str(tid), maxi(1, int(u.passives[tid])), u, {})


## 天赋/被动条目（角色与单位视图共用）：rank 生效定义（AbilityConfig.effective）→ 名称 + rank 罗马后缀
## → {param} 填充 → 【/…/】实化（u 优先，stats 兜底；都与中区面板同口径）
func _add_talent_entry(tid: String, rank: int, u: Unit, stats: Dictionary) -> void:
	var tname := tid
	var desc := ""
	if main != null and main.ability_cfg != null:
		var raw := main.ability_cfg.get_talent(tid)
		if not raw.is_empty():
			var eff := AbilityConfig.effective(raw, rank)
			tname = str(eff.get("name", tid))
			if rank >= 2:
				tname += _rank_suffix(rank)
			desc = _fill_params(str(eff.get("desc", "")), eff)
			desc = AbilityDesc.format(desc, u) if u != null else AbilityDesc.format_with_stats(desc, stats)
	_add_entry(tname, desc, InfoDrawer.COLOR_BUFF)


## 列表节标题（技能/天赋/被动分节）
func _add_section(title: String) -> void:
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	_d_list.add_child(l)


## 列表占位提示（无选中对象）
func _add_hint(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	_d_list.add_child(l)


## 列表条目：名称行（语义色）+ 描述富文本行（数字标红，fit_content 随内容自适应——TitledTip 同口径）
func _add_entry(ename: String, desc: String, color: Color) -> void:
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = SIZE_EXPAND_FILL
	var nm := Label.new()
	nm.text = ename
	nm.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	nm.add_theme_color_override("font_color", color)
	vb.add_child(nm)
	if desc != "":
		var rt := RichTextLabel.new()
		rt.bbcode_enabled = true
		rt.fit_content = true
		rt.scroll_active = false
		rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rt.add_theme_font_size_override("normal_font_size", UITheme.FONT_NOTE)
		rt.add_theme_color_override("default_color", UITheme.COLOR_TEXT_DIM)
		rt.text = RichText.to_bbcode(desc)
		vb.add_child(rt)
	_d_list.add_child(vb)


## 单位头像（InfoDrawer.update_info_panel 同口径：角色 portrait → 兵种贴图基名 → 单位名）
func _unit_portrait(u: Unit) -> Texture2D:
	if main == null or main.icon_db == null:
		return null
	var pid := u.portrait
	if pid == "":
		pid = u.sprite_id if u.sprite_id != "" else u.unit_name
	return main.icon_db.get_portrait(pid)


## {param} 占位填充（CharacterStatusPanel._fill_desc_params 同口径：{key}/{key×100} 整数化）
func _fill_params(desc: String, d: Dictionary) -> String:
	var out := desc
	for k: Variant in d:
		var v: Variant = d[k]
		if typeof(v) == TYPE_STRING or typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			var sv := str(v)
			if typeof(v) == TYPE_FLOAT and float(v) == floor(float(v)):
				sv = str(int(v))
			out = out.replace("{%s}" % str(k), sv)
			if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
				out = out.replace("{%s×100}" % str(k), str(int(round(float(v) * 100))))
	return out


## 天赋 rank 罗马后缀（CharacterStatusPanel._rank_suffix 同口径）
func _rank_suffix(rank: int) -> String:
	const NUM := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ", "Ⅴ", "Ⅵ", "Ⅶ", "Ⅷ", "Ⅸ", "Ⅹ"]
	return NUM[clampi(rank - 1, 0, 9)]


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


## 底栏高度（屏幕 px）：main 布阵相位相机遮挡带取这个值。
## 取预设口径 SPX(300) 而非实测 size：本函数在面板可见后的同一帧被调用，布局尚未结算 size 不可靠
func bar_height_px() -> float:
	return float(UITheme.SPX(300))


## 相位结束（main 确认后调用）：回收战场预览、清高亮/角标/光标、移除面板
func teardown() -> void:
	if _tip_layer() != null:
		_tip_layer().hide_tip()   # 收面板时清属性行悬停提示，防残留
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
