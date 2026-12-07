class_name TileTip
extends Node
## 地块信息签（关卡表现层批次①建立，11-01 改版）：点击空地触发、停靠屏幕右侧常驻，
## 显示地形名+高度/效果/通过性/单位摘要。**不再跟随鼠标**（跟随弹签遮挡指针视野，用户实报后改版）。
## - 唤出：IDLE 态点空地格（main 调 pin_cell）；再点同格 = 收起（toggle）
## - 收起：右键取消 / 点选单位 / 进入移动 / 终局（main 各出口调 unpin）
## - 定位：右缘 12px、垂直居中，底部避开抽屉；显示时按内容尺寸算一次，之后不随鼠标/镜头动
## 全部 MOUSE_FILTER_IGNORE：不吞棋盘点击，右侧格子照常可点。

var main: Main
var panel: Panel                  # TitledTip.root（tooltip_panel 底板，标题带作地形名）
var _tip: TitledTip
var _body: VBoxContainer

var _pinned := false
var _pinned_cell := Vector2i(-1, -1)


func build(parent: CanvasLayer) -> void:
	_tip = TitledTip.new()
	_tip.build(UITheme.tooltip_panel_style())
	panel = _tip.root
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body = _tip.body
	_body.add_theme_constant_override("separation", 5)
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(panel)


## 点空地唤出/切换/收起（main IDLE 态点击出口调用）：
## 已常驻同格 → 收起；已常驻他格 → 换内容；未常驻 → 展开。
## toggle=false（点选单位分支用）：不触发同格收起——点同格单位 = 原地刷新内容，签保留
func pin_cell(cell: Vector2i, toggle := true) -> void:
	if main == null or main.board == null or panel == null:
		return
	if toggle and _pinned and cell == _pinned_cell:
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


## 当前是否钉在某格（main 点击同格收起签后用于同步撤掉该格白框）
func is_pinned() -> bool:
	return _pinned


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
	# 标题：地形名 · 高度级（进 tooltip 顶带；队伍色单位摘要另起行）
	_tip.set_title("%s · %s级" % [name, GridBoard.HEIGHT_NUMERALS[clampi(h, 1, 4) - 1]])
	# 正文行重建（内容短，直接清空重建无缓存）
	_tip.clear_lines()
	_add_line(effect, UITheme.COLOR_TEXT_DIM)
	# 移动消耗（2026-12-05 森林规则）：非 1 才显示，数据驱动——其他地貌配 move_cost 自动显示
	var mc := board.enter_cost(cell)
	if mc != 1:
		_add_line(tr.plain("terrain.move_cost", {"cost": mc, "extra": mc - 1}), Color(1.0, 0.75, 0.4))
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
	# 支援点 / 辎重占领点机关信息（2026-11-29 辎重表现批次）：点角标格给对应机关行，
	# 与地形信息同签展示；状态口径与棋盘角标层（main._refresh_*_marks）同源
	_fill_point_lines(cell, tr)
	# 单位摘要（大单位任一 footprint 格都显示该单位）
	var u: Unit = Rules.unit_at(cell, main.units)
	if u != null:
		var team_color := UITheme.COLOR_TEAM_PLAYER if u.team == Main.TEAM_PLAYER else UITheme.COLOR_TEAM_ENEMY
		var team := tr.plain("drawer.team.player") if u.team == Main.TEAM_PLAYER else tr.plain("drawer.team.enemy")
		_add_line(tr.plain("terrain.unit.line", {"name": u.unit_name, "team": team}), team_color)
		# 敌方 AI 类型标签（2026-11-27）：非默认类型才标注，default 不显示免噪音；
		# 设了回合数则附剩余回合计数（全局回合口径，与 ai_controller 到期判定同源）
		var ai_label := _ai_label(u, tr)
		if ai_label != "":
			_add_line(ai_label, Color(1.0, 0.75, 0.4))


## 支援点/辎重占领点行：军旗角标格 = 增援/复阵落脚点（配额 + 本回合状态），
## 双环角标格 = 辎重产出点（产出 + 首占奖励 + 当前控制态）；占用判定与
## main._refresh_capture_point_marks 同 footprint 口径（敌我同格 = foe，该回合不产出）
func _fill_point_lines(cell: Vector2i, tr: TextDB) -> void:
	var supply: SupplySystem = main.supply
	if supply == null:
		return
	# 支援点（军旗角标，格左下）
	var pi := supply.point_index_at(cell)
	if pi >= 0:
		_add_line(tr.plain("point.support.line"), Color(1.0, 0.75, 0.4))
		if supply.point_per_turn > 0:
			_add_line(tr.plain("point.support.quota", {"n": supply.point_per_turn}), UITheme.COLOR_TEXT_DIM)
			if int(supply.point_used[pi]) >= supply.point_per_turn:
				_add_line(tr.plain("point.support.used"), Color(1.0, 0.55, 0.45))
			else:
				_add_line(tr.plain("point.support.avail"), UITheme.COLOR_TEAM_PLAYER)
		else:
			_add_line(tr.plain("point.support.quota_unlimited"), UITheme.COLOR_TEXT_DIM)
	# 辎重占领点（双环角标，格右下）
	for i: int in supply.points.size():
		var p: Dictionary = supply.points[i]
		if Vector2i(p.get("cell", Vector2i(-1, -1))) != cell:
			continue
		_add_line(tr.plain("point.capture.line", {"n": int(p["income"])}), Color(1.0, 0.75, 0.4))
		if int(p.get("once_bonus", 0)) > 0 and not supply.captured_once.has(i):
			_add_line(tr.plain("point.capture.once", {"n": int(p["once_bonus"])}), UITheme.COLOR_TEXT_DIM)
		match _capture_state(cell):
			"ours":
				_add_line(tr.plain("point.capture.state.ours"), UITheme.COLOR_TEAM_PLAYER)
			"foe":
				_add_line(tr.plain("point.capture.state.foe"), UITheme.COLOR_TEAM_ENEMY)
			_:
				_add_line(tr.plain("point.capture.state.free"), UITheme.COLOR_TEXT_DIM)


## 占领点当前控制态实算：大单位任一 footprint 格站上即算占据；敌我同格 = foe（红，不产出）
func _capture_state(cell: Vector2i) -> String:
	var has_player := false
	var has_foe := false
	for u: Unit in main.units:
		if not is_instance_valid(u) or u.hp <= 0:
			continue
		if u.footprint_cells().has(cell):
			if u.team == Main.TEAM_ENEMY:
				has_foe = true
			else:
				has_player = true
	if has_foe:
		return "foe"
	if has_player:
		return "ours"
	return "free"


## 敌方单位 AI 状态签：玩家单位 / default / 未知类型 → 空串不显示；
## 有回合数 → "坚守原地（2）"；无回合数 → "炮台"（2026-11-28 与信息抽屉同口径简化）
func _ai_label(u: Unit, tr: TextDB) -> String:
	if u.team == Main.TEAM_PLAYER:
		return ""
	var key := "ai.type.%s" % u.ai_type
	if u.ai_type == "" or u.ai_type == "default" or not tr.has(key):
		return ""
	var tname := tr.plain(key)
	if u.ai_turns > 0 and main.game_manager != null:
		var remain: int = maxi(0, u.ai_start_turn + u.ai_turns - main.game_manager.turn_no)
		return tr.plain("ai.line_turns", {"type": tname, "n": remain})
	return tr.plain("ai.line", {"type": tname})


func _add_line(text: String, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UITheme.FONT_NOTE)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(l)


## 右侧停靠：右缘 12px、垂直居中，底部上限避让抽屉（抽屉升起时按生效高度含尺度 + 13px 底边距）；
## 仅在显示时按内容实际尺寸算一次位置，之后不随鼠标/镜头移动
func _dock() -> void:
	await panel.get_tree().process_frame
	if not is_instance_valid(panel) or not panel.visible:
		return
	_tip.update_size()  # 布局一帧后按实际行高定尺寸（自动换行行高才算得准）
	var vp := main.get_viewport_rect().size
	var drawer_h := 7.0  # 底部边距；抽屉升起时按生效高度（含尺度缩放）避让
	if main.hud != null and main.hud.info_window != null and main.hud.info_window.window.visible:
		drawer_h = maxf(drawer_h, main.hud.info_window.effective_drawer_h() + 13.0)
	var y_max := vp.y - drawer_h - panel.size.y
	panel.position = Vector2(vp.x - panel.size.x - 12.0, clampf((vp.y - panel.size.y) / 2.0, 7.0, maxf(7.0, y_max)))
