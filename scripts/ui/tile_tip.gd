class_name TileTip
extends Node
## 地块信息浮签（关卡表现层批次①）：悬停即显 / 点空地常驻，显示地形名+高度/效果/通过性/单位摘要。
## 定位口径与 main._show_forecast_avoiding 同源（世界→屏幕换算 + 底部抽屉避让 + 视口钳制）；
## TARGETING/COMMAND 态由 main 让位（战斗预估面板与指令菜单优先），本类不判断状态。
## 全部 MOUSE_FILTER_IGNORE：不吞棋盘点击。

var main: Main
var panel: PanelContainer
var _title: Label
var _body: VBoxContainer

var _pinned := false            # 点空地常驻标记（右键/再点别处解除）
var _pinned_cell := Vector2i(-1, -1)
var _last_cell := Vector2i(-1, -1)  # 去重：同格重复悬停不重建内容


func build(parent: CanvasLayer) -> void:
	panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 5)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(root)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", UITheme.FONT_BODY)
	_title.add_theme_color_override("font_color", UITheme.COLOR_TEXT)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_title)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 3)
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_body)
	parent.add_child(panel)


## 悬停显示某格（IDLE/SELECTED 态由 main 调用；同格去重）
func show_cell(cell: Vector2i) -> void:
	if main == null or main.board == null or panel == null:
		return
	if cell == _last_cell and panel.visible:
		return
	_last_cell = cell
	_pinned_cell = cell
	_fill(cell)
	panel.visible = true
	_place(cell)


## 点空地常驻（pin=true 后 hover_hide 不隐藏，直到 unpin/换格）
func pin_cell(cell: Vector2i) -> void:
	_pinned = true
	show_cell(cell)


## 悬停离开：常驻签不动，悬停签隐藏
func hover_hide() -> void:
	_last_cell = Vector2i(-1, -1)
	if _pinned or panel == null:
		return
	panel.visible = false


## 解除常驻（右键取消 / 点选单位 / 选中移动时 main 调用）
func unpin() -> void:
	_pinned = false
	_pinned_cell = Vector2i(-1, -1)
	if panel != null:
		panel.visible = false


## 棋盘重建/读档前清空状态（避免旧签残留）
func reset() -> void:
	unpin()
	_last_cell = Vector2i(-1, -1)


# ---------------- 内部 ----------------

func _fill(cell: Vector2i) -> void:
	var board := main.board
	var t: int = board.get_terrain_at(cell)
	var h := board.get_height_at(cell)
	var disp: Dictionary = GridBoard.TERRAIN_DISPLAY.get(t, {"name": "?", "effect": ""})
	# 标题：地形名 · 高度级（队伍色单位摘要另起行）
	_title.text = "%s · %s级" % [disp["name"], GridBoard.HEIGHT_NUMERALS[clampi(h, 1, 4) - 1]]
	# 正文行重建（内容短，直接清空重建无缓存）
	for child: Node in _body.get_children():
		child.queue_free()
	_add_line(str(disp["effect"]), UITheme.COLOR_TEXT_DIM)
	# 通过性：障碍恒不可通行；否则按高度给体型提示（口径与 grid_board.is_passable 一致）
	if t == GridBoard.Terrain.OBSTACLE:
		_add_line("不可通行", Color(1.0, 0.55, 0.45))
	elif h <= 1:
		_add_line("全体型可通行", UITheme.COLOR_TEXT_DIM)
	else:
		_add_line("限体型通过：单位体型 ≥ %d" % h, UITheme.COLOR_TEXT_DIM)
	# 单位摘要（大单位任一 footprint 格悬停都显示该单位）
	var u: Unit = Rules.unit_at(cell, main.units)
	if u != null:
		var team_color := Color(0.45, 0.65, 1.0) if u.team == Main.TEAM_PLAYER else Color(1.0, 0.45, 0.4)
		_add_line("%s（%s）" % [u.unit_name, "玩家" if u.team == Main.TEAM_PLAYER else "敌人"], team_color)


func _add_line(text: String, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(l)


## 定位：格子上方居中、钳制视口内，底部避让与预估面板同口径（抽屉实测最小高）
func _place(cell: Vector2i) -> void:
	await panel.get_tree().process_frame
	if not is_instance_valid(panel) or not panel.visible:
		return
	var camera := main.camera
	if camera == null:
		return
	var vp := main.get_viewport_rect().size
	var world := main.board.grid_to_world(cell)
	var target_screen := (world - camera.position) * camera.zoom + vp / 2.0
	var pos := target_screen + Vector2(-panel.size.x / 2.0, -panel.size.y - 27.0 * camera.zoom.y)
	# 底部抽屉避让（同 main 避让口径：实测抽屉最小高 + 13px 底边距）
	var drawer_h := 267.0
	if main.hud != null and main.hud.drawer != null and main.hud.drawer.info_panel != null:
		drawer_h = maxf(drawer_h, main.hud.drawer.info_panel.get_combined_minimum_size().y + 13.0)
	pos.y = minf(pos.y, vp.y - drawer_h - panel.size.y)
	# 视口四边钳制
	pos.x = clampf(pos.x, 7, max(7, vp.x - panel.size.x - 7))
	pos.y = clampf(pos.y, 7, max(7, vp.y - panel.size.y - 7))
	panel.position = pos
