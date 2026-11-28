class_name ObjectiveHud
extends Node
## 关卡目标展示 v2（2026-11-25 布局重构）：左上目标卡整体下线，拆为三件：
## ① 回合计数：屏幕正上方居中「n/limit」（上限 0 显示「第 N 回合」），敌我回合配色；
## ② 回合开始弹板：中央「我方回合 / 敌方回合」简报（popup 层，淡入 0.2s → 停留 0.6s → 淡出 0.3s）；
## ③ 胜负条件二级窗口：由 TopBar「目标」按钮开关（popup 层，点外部自动关）。
## 开局目标横幅（关卡名 + 胜负条件，3s 淡出）保留不变；数据源仍为 game_manager.objectives
## （本类不持有目标数据，setup 只记关卡名、刷新一律读 game_manager）。

var main: Main

var _counter_l: Label            # ① 正上方回合计数（ui 层）
var _board: PanelContainer       # ② 回合弹板（popup 层）
var _board_label: Label
var _board_tween: Tween
var _suppress_player_board := false  # 开局横幅已播报首回合 → 跳过第一次「我方回合」弹板

var _window: PopupPanel          # ③ 胜负条件二级窗口（popup 层）
var _win_title: Label
var _win_victory: Label
var _win_defeat: Label
var _win_limit: Label
var _win_challenge_header: Label   # 挑战区标题（星级系统批次；无挑战关卡隐藏）
var _win_challenges: VBoxContainer # 挑战行容器（每行 ★ 描述，开关时按 main.challenge_defs 重建）

var _level_name := ""

var _banner: PanelContainer      # 开局目标横幅（原实现保留）
var _banner_title: Label
var _banner_lines: VBoxContainer
var _banner_timer: SceneTreeTimer = null


func build(ui_layer: CanvasLayer, popup_layer: CanvasLayer) -> void:
	_build_counter(ui_layer)
	_build_board(popup_layer)
	_build_window(popup_layer)
	_build_banner(popup_layer)


# ---------------- ① 回合计数（正上方居中） ----------------

func _build_counter(ui_layer: CanvasLayer) -> void:
	# 底衬：name_plate（文字标签专用小暗签）——大花板贴图压进小框会九切片变形，不可用 panel_style
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	panel.offset_left = -70
	panel.offset_right = 70
	panel.offset_top = 13
	panel.offset_bottom = 53
	panel.add_theme_stylebox_override("panel", UITheme.name_plate_style())
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(panel)
	_counter_l = Label.new()
	_counter_l.add_theme_font_size_override("font_size", UITheme.FONT_EMPH)
	_counter_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_counter_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(_counter_l)


# ---------------- ② 回合开始弹板 ----------------

func _build_board(popup_layer: CanvasLayer) -> void:
	_board = PanelContainer.new()
	_board.add_theme_stylebox_override("panel", UITheme.panel_style())
	UITheme.apply_chrome(_board)
	_board.visible = false
	_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_board_label = Label.new()
	_board_label.add_theme_font_size_override("font_size", UITheme.FONT_TITLE)
	_board_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_board_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_board.add_child(_board_label)
	popup_layer.add_child(_board)


## 回合开始弹板：中央简报，我方/敌方配色；连续调用先杀掉旧补间重播（快速切回合不叠板）
func show_turn_board(enemy: bool) -> void:
	if not enemy and _suppress_player_board:
		_suppress_player_board = false  # 只挡一次（开局横幅已播报首回合）
		return
	if _board == null:
		return
	var tr := main.text_db
	_board_label.text = tr.plain("ui.turn_board.enemy") if enemy else tr.plain("ui.turn_board.player")
	_board_label.add_theme_color_override("font_color",
		UITheme.COLOR_TEAM_ENEMY if enemy else UITheme.COLOR_TEAM_PLAYER)
	_board.modulate = Color(1, 1, 1, 0)
	_board.visible = true
	# 等一帧量出实际尺寸后居中（父节点是 CanvasLayer，同开局横幅的手动居中套路）
	await _board.get_tree().process_frame
	if not is_instance_valid(_board):
		return
	var bsize: Vector2 = _board.size
	_board.position = (_board.get_parent_area_size() - bsize) / 2.0
	_board.pivot_offset = bsize / 2.0
	if _board_tween != null and _board_tween.is_valid():
		_board_tween.kill()
	_board_tween = _board.create_tween()
	_board_tween.tween_property(_board, "modulate:a", 1.0, 0.2)
	_board_tween.tween_interval(0.6)
	_board_tween.tween_property(_board, "modulate:a", 0.0, 0.3)
	_board_tween.tween_callback(_hide_board)


func _hide_board() -> void:
	if _board != null and is_instance_valid(_board):
		_board.visible = false


# ---------------- ③ 胜负条件二级窗口 ----------------

func _build_window(popup_layer: CanvasLayer) -> void:
	_window = PopupPanel.new()
	_window.add_theme_stylebox_override("panel", UITheme.panel_style())
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	_window.add_child(root)
	_win_title = Label.new()
	_win_title.add_theme_font_size_override("font_size", UITheme.FONT_TITLE)
	_win_title.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	_win_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_win_title)
	var lines := VBoxContainer.new()
	lines.add_theme_constant_override("separation", 5)
	root.add_child(lines)
	_win_victory = _make_win_line(lines)
	_win_defeat = _make_win_line(lines)
	_win_limit = _make_win_line(lines)
	# 挑战星级区（2026-11-27 星级系统）：胜负条件之下，开关窗口时按 main.challenge_defs 重建；
	# 无挑战关卡整体隐藏（标题 + 行容器同开关）
	_win_challenge_header = Label.new()
	_win_challenge_header.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	_win_challenge_header.add_theme_color_override("font_color", UITheme.COLOR_PRIMARY)
	root.add_child(_win_challenge_header)
	_win_challenges = VBoxContainer.new()
	_win_challenges.add_theme_constant_override("separation", 5)
	root.add_child(_win_challenges)
	popup_layer.add_child(_window)


func _make_win_line(parent: Node) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
	parent.add_child(l)
	return l


## 「目标」按钮开关：打开时从 game_manager 真相源现取文案（窗口内容永不过期）
func toggle_window() -> void:
	if _window == null:
		return
	if _window.visible:
		_window.hide()
		return
	var tr := main.text_db
	var obj: Dictionary = main.game_manager.objectives
	_win_title.text = _level_name
	_win_victory.text = tr.plain("objective.banner.victory",
		{"text": _resolve(tr, str(obj.get("victory", "")))})
	_win_defeat.text = tr.plain("objective.banner.defeat",
		{"text": _resolve(tr, str(obj.get("defeat", "")))})
	var limit: int = int(obj.get("turn_limit", 0))
	if limit > 0:
		_win_limit.text = tr.plain("objective.card.limit", {"limit": limit})
	else:
		_win_limit.text = tr.plain("objective.card.no_limit")
	# 挑战星级区（星级系统批次）：本关有挑战才显示，每行「★ 描述」（金星色，与胜利结算同款 ★/☆ 语义）
	var has_challenges := not main.challenge_defs.is_empty()
	_win_challenge_header.visible = has_challenges
	_win_challenges.visible = has_challenges
	if has_challenges:
		_win_challenge_header.text = tr.plain("challenge.header")
		for child: Node in _win_challenges.get_children():
			child.queue_free()
		for ch: Dictionary in main.challenge_defs:
			var l := Label.new()
			l.text = tr.plain("challenge.line.done", {"text": ChallengeEval.describe(ch, tr)})
			l.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
			l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
			_win_challenges.add_child(l)
	_window.popup_centered()


# ---------------- 对外出口（调用点与旧版一致） ----------------

## 关卡确定后初始化展示（main 在 game_manager.setup_objectives 后调用）
func setup(level_name_: String) -> void:
	_level_name = level_name_
	refresh()


## 回合计数 / 窗口内容统一刷新（回合推进/读档后调用；读 game_manager.objectives 真相源）
## 文案口径批次⓪：victory/defeat 存 TextDB key（objective.*），展示时解析；标签/模板同走 TextDB
func refresh() -> void:
	if main == null or main.game_manager == null or _counter_l == null:
		return
	var tr := main.text_db
	var limit: int = int(main.game_manager.objectives.get("turn_limit", 0))
	if limit > 0:
		_counter_l.text = tr.plain("ui.turn.counter",
			{"n": main.game_manager.turn_no, "limit": limit})
	else:
		_counter_l.text = tr.plain("ui.turn.counter_no_limit", {"n": main.game_manager.turn_no})
	var who_color := UITheme.COLOR_TEAM_PLAYER
	if main.game_manager.current == GameManager.Turn.ENEMY:
		who_color = UITheme.COLOR_TEAM_ENEMY
	_counter_l.add_theme_color_override("font_color", who_color)


## 目标文本解析：objective.* key → 文案；非 key（旧档直存中文等）原样显示（兼容读档）
func _resolve(tr: TextDB, value: String) -> String:
	if value.begins_with("objective.") and tr.has(value):
		return tr.plain(value)
	return value


# ---------------- 开局目标横幅（原实现保留） ----------------

func _build_banner(popup_layer: CanvasLayer) -> void:
	_banner = PanelContainer.new()
	_banner.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_banner.add_theme_stylebox_override("panel", UITheme.panel_style())
	UITheme.apply_chrome(_banner)
	_banner.visible = false
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.add_child(root)
	_banner_title = Label.new()
	_banner_title.add_theme_font_size_override("font_size", UITheme.FONT_TITLE)
	_banner_title.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	_banner_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_banner_title)
	_banner_lines = VBoxContainer.new()
	_banner_lines.add_theme_constant_override("separation", 5)
	_banner_lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_banner_lines)
	popup_layer.add_child(_banner)


## 开局目标横幅（天地劫式）：关卡名 + 胜利/失败条件，3s 淡入停留后淡出；读档重进不播（saver 标记由 main 控制）。
## 横幅已播报首回合信息 → 置抑制位，跳过紧接着的第一次「我方回合」弹板（两板不叠播）
func show_opening_banner() -> void:
	if main == null or main.game_manager == null or _banner == null:
		return
	_suppress_player_board = true
	var obj: Dictionary = main.game_manager.objectives
	var tr := main.text_db
	_banner_title.text = _level_name
	for child: Node in _banner_lines.get_children():
		child.queue_free()
	for text: String in [tr.plain("objective.banner.victory",
			{"text": _resolve(tr, str(obj.get("victory", "")))}),
			tr.plain("objective.banner.defeat",
			{"text": _resolve(tr, str(obj.get("defeat", "")))})]:
		var l := Label.new()
		l.text = text
		l.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
		l.add_theme_color_override("font_color", UITheme.COLOR_TEXT_DIM)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_banner_lines.add_child(l)
	_banner.modulate = Color(1, 1, 1, 0)
	_banner.visible = true
	# 等一帧量出实际尺寸后居中；父节点是 CanvasLayer（非容器），
	# 显式左上角锚 + 手动按父层尺寸居中（PRESET_CENTER 的 offset 公式在此场景会把面板中心推到父层原点）
	await _banner.get_tree().process_frame
	if not is_instance_valid(_banner):
		return
	_banner.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var bsize: Vector2 = _banner.size
	_banner.position = (_banner.get_parent_area_size() - bsize) / 2.0
	_banner.pivot_offset = bsize / 2.0
	var tw := _banner.create_tween()
	tw.tween_property(_banner, "modulate:a", 1.0, 0.25)
	tw.tween_interval(2.2)
	tw.tween_property(_banner, "modulate:a", 0.0, 0.5)
	tw.tween_callback(_hide_banner)


func _hide_banner() -> void:
	if _banner != null and is_instance_valid(_banner):
		_banner.visible = false
