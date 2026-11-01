class_name TileTip
extends Node
## 地块信息签（关卡表现层批次①建立，11-01 改版）：点击空地触发、停靠屏幕右侧常驻，
## 显示地形名+高度/效果/通过性/单位摘要。**不再跟随鼠标**（跟随弹签遮挡指针视野，用户实报后改版）。
## - 唤出：IDLE 态点空地格（main 调 pin_cell）；再点同格 = 收起（toggle）
## - 收起：右键取消 / 点选单位 / 进入移动 / 终局（main 各出口调 unpin）
## - 定位：右缘 12px、垂直居中，底部避开抽屉；显示时按内容尺寸算一次，之后不随鼠标/镜头动
## 全部 MOUSE_FILTER_IGNORE：不吞棋盘点击，右侧格子照常可点。

var main: Main
var panel: PanelContainer
var _title: Label
var _body: VBoxContainer

var _pinned := false
var _pinned_cell := Vector2i(-1, -1)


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


## 点空地唤出/切换/收起（main IDLE 态点击出口调用）：
## 已常驻同格 → 收起；已常驻他格 → 换内容；未常驻 → 展开
func pin_cell(cell: Vector2i) -> void:
	if main == null or main.board == null or panel == null:
		return
	if _pinned and cell == _pinned_cell:
		unpin()
		return
	_pinned = true
	_pinned_cell = cell
	_fill(cell)
	panel.visible = true
	_dock()


## 收起（右键取消 / 点选单位 / 进入移动 / 终局，main 各出口调用）
func unpin() -> void:
	_pinned = false
	_pinned_cell = Vector2i(-1, -1)
	if panel != null:
		panel.visible = false


## 棋盘重建/读档前清空状态（避免旧签残留）
func reset() -> void:
	unpin()


# ---------------- 内部 ----------------

func _fill(cell: Vector2i) -> void:
	var board := main.board
	var tr := main.text_db
	var f := board.get_flags(cell)
	var tid := str(f["terrain"])
	var h := int(f["height"])
	# 地形显示名/效果文案走 TextDB terrain.*；通过性直接读逻辑属性（口径与 can_pass/can_stay 一致）
	var name := tr.plain("terrain.%s.name" % tid)
	var effect := tr.plain("terrain.%s.effect" % tid)
	# 标题：地形名 · 高度级（队伍色单位摘要另起行）
	_title.text = "%s · %s级" % [name, GridBoard.HEIGHT_NUMERALS[clampi(h, 1, 4) - 1]]
	# 正文行重建（内容短，直接清空重建无缓存）
	for child: Node in _body.get_children():
		child.queue_free()
	_add_line(effect, UITheme.COLOR_TEXT_DIM)
	# 通过性：pass=true 按高度给体型提示；pass=false 看 cross（翻越预留）给分级文案
	if bool(f["pass"]):
		if h <= 1:
			_add_line(tr.plain("terrain.pass.all"), UITheme.COLOR_TEXT_DIM)
		else:
			_add_line(tr.plain("terrain.pass.size_limited", {"size": h}), UITheme.COLOR_TEXT_DIM)
	elif bool(f["cross"]):
		_add_line(tr.plain("terrain.pass.cross_only"), Color(1.0, 0.75, 0.4))
	else:
		_add_line(tr.plain("terrain.pass.blocked"), Color(1.0, 0.55, 0.45))
	# 停留性：pass 但不可停留的格（如未来桥梁/浅滩规则）单独提示
	if not bool(f["stay"]):
		_add_line(tr.plain("terrain.pass.no_stay"), Color(1.0, 0.75, 0.4))
	# 单位摘要（大单位任一 footprint 格都显示该单位）
	var u: Unit = Rules.unit_at(cell, main.units)
	if u != null:
		var team_color := Color(0.45, 0.65, 1.0) if u.team == Main.TEAM_PLAYER else Color(1.0, 0.45, 0.4)
		var team := tr.plain("drawer.team.player") if u.team == Main.TEAM_PLAYER else tr.plain("drawer.team.enemy")
		_add_line(tr.plain("terrain.unit.line", {"name": u.unit_name, "team": team}), team_color)


func _add_line(text: String, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(l)


## 右侧停靠：右缘 12px、垂直居中，底部上限避让抽屉（同预估面板避让口径）；
## 仅在显示时按内容实际尺寸算一次位置，之后不随鼠标/镜头移动
func _dock() -> void:
	await panel.get_tree().process_frame
	if not is_instance_valid(panel) or not panel.visible:
		return
	var vp := main.get_viewport_rect().size
	# 底部抽屉避让（同 main 避让口径：实测抽屉最小高 + 13px 底边距）
	var drawer_h := 267.0
	if main.hud != null and main.hud.drawer != null and main.hud.drawer.info_panel != null:
		drawer_h = maxf(drawer_h, main.hud.drawer.info_panel.get_combined_minimum_size().y + 13.0)
	var y_max := vp.y - drawer_h - panel.size.y
	panel.position = Vector2(vp.x - panel.size.x - 12.0, clampf((vp.y - panel.size.y) / 2.0, 7.0, maxf(7.0, y_max)))
