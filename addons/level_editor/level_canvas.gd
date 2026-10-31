@tool
extends Control
## 关卡画布（3A-1 地形；3A-2 单位/模式）：网格/地形/单位渲染 + 笔刷输入 + 滚轮缩放/中键平移。
## 纯视图：不持有业务状态，经信号向面板请求修改；数据变化后经 refresh() 重绘。
## 三种模式（面板注入 editor_mode）：
##   paint  地形笔刷：左键画/右键擦（paint/erase_requested，拖动连刷）
##   place  单位放置：左键落位（paint_requested 转发，面板路由），悬停 footprint 预览
##   select 选择/迁移：左键点选（footprint 任一格），按住拖动迁移，右键取消选中
## 配色是编辑器示意级（色块 + 高度角标），真实贴图渲染归 3B SubViewport（方案 §3）。

signal paint_requested(x: int, y: int)      # paint 左键 / place 左键（面板按模式路由）
signal erase_requested(x: int, y: int)       # paint 右键擦除
signal hover_changed(cell: Vector2i)         # place 模式悬停移动（面板算合法性后回注）
signal selection_changed(index: int)         # 选中单位变化（-1 = 取消选中）
signal unit_move_requested(index: int, to_cell: Vector2i)  # select 模式拖动释放

const BASE_CELL := 40  # 缩放 1.0 时的格像素（纯显示，导出 cell_size 恒 64）

# 地形示意色（高度越深越暗）；plain#h>1 用浅黄提示"有高度但可走"
const COLOR_OBSTACLE := Color(0.42, 0.42, 0.44)
const COLOR_FOREST := [Color(0.45, 0.62, 0.34), Color(0.38, 0.55, 0.28),
	Color(0.31, 0.48, 0.23), Color(0.25, 0.41, 0.19)]
const COLOR_PLAIN_HIGH := Color(0.85, 0.78, 0.52)
const COLOR_GRID := Color(1, 1, 1, 0.08)
const COLOR_HOVER := Color(1, 1, 1, 0.85)
const COLOR_BG := Color(0.13, 0.14, 0.15)
# 单位示意色：玩家蓝 / 敌红（半透明填充 + 实色边）
const COLOR_PLAYER := Color(0.30, 0.55, 1.00, 0.45)
const COLOR_ENEMY := Color(1.00, 0.35, 0.30, 0.45)
const COLOR_PLAYER_EDGE := Color(0.45, 0.68, 1.00)
const COLOR_ENEMY_EDGE := Color(1.00, 0.50, 0.42)
const COLOR_SELECTED := Color(1.0, 1.0, 1.0, 0.95)
const COLOR_PLACE_OK := Color(0.30, 0.90, 0.40, 0.40)
const COLOR_PLACE_BAD := Color(1.00, 0.25, 0.25, 0.45)
const COLOR_DRAG := Color(1.00, 0.85, 0.30, 0.40)

var data: RefCounted = null  # LevelData（preload 类型，弱声明避免环引用）

# 面板注入的编辑状态
var editor_mode := "paint"          # paint / place / select
var place_size := 1                 # place 模式笔刷体型
var place_valid := true             # 悬停落点合法性（面板算好后回注，绿/红预览）
var selected_unit := -1             # select 模式选中单位下标（-1 = 无）
var drag_target := Vector2i(-1, -1) # select 模式拖动中的目标锚点（x<0 = 未拖动）

var zoom := 1.0
var pan := Vector2(20, 20)
var hover_cell := Vector2i(-1, -1)
var _panning := false
var _last_mouse := Vector2.ZERO
var _painting := 0      # 0 无 / 1 左键 / 2 右键（拖动连刷用）
var _last_brush_cell := Vector2i(-1, -1)  # 连刷去重：上次发信号的格（变化才发）


func _ready() -> void:
	custom_minimum_size = Vector2(280, 280)
	mouse_filter = MOUSE_FILTER_STOP
	clip_contents = true


## 绑定数据模型并重绘
func bind(d: RefCounted) -> void:
	data = d
	selected_unit = -1
	drag_target = Vector2i(-1, -1)
	if data != null and data.has_signal("changed"):
		if not data.changed.is_connected(refresh):
			data.changed.connect(refresh)
	refresh()


func refresh() -> void:
	queue_redraw()


func cell_size() -> float:
	return BASE_CELL * zoom


## 视图坐标 -> 格子（界外返回 (-1,-1) 由调用方判）
func point_to_cell(p: Vector2) -> Vector2i:
	var cs := cell_size()
	var c := Vector2i(int((p.x - pan.x) / cs), int((p.y - pan.y) / cs))
	if data == null or not data.in_bounds(c.x, c.y):
		return Vector2i(-1, -1)
	return c


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), COLOR_BG)
	if data == null:
		return
	var cs := cell_size()
	var gw: int = data.get_grid_width()
	var gh: int = data.get_grid_height()
	# 地形
	var terrains: Dictionary = data.doc["terrains"]
	for key: String in terrains:
		var parts := key.split(",")
		if parts.size() < 2:
			continue
		var x := int(parts[0])
		var y := int(parts[1])
		if not data.in_bounds(x, y):
			continue
		var info: Dictionary = data.parse_terrain_value(str(terrains[key]))
		var rect := Rect2(pan + Vector2(x, y) * cs, Vector2(cs, cs))
		match str(info["type"]):
			"obstacle":
				draw_rect(rect, COLOR_OBSTACLE)
			"forest":
				draw_rect(rect, COLOR_FOREST[clampi(int(info["h"]) - 1, 0, 3)])
			"plain":
				draw_rect(rect, COLOR_PLAIN_HIGH)
		# 高度角标（Ⅰ级平地不标）
		if int(info["h"]) > 1:
			var font := ThemeDB.fallback_font
			draw_string(font, rect.position + Vector2(3, 13 * zoom + 3), str(info["h"]),
				HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(9, int(11 * zoom)), Color(1, 1, 1, 0.75))
	# 网格线
	for x in gw + 1:
		var px := pan.x + x * cs
		draw_line(Vector2(px, pan.y), Vector2(px, pan.y + gh * cs), COLOR_GRID)
	for y in gh + 1:
		var py := pan.y + y * cs
		draw_line(Vector2(pan.x, py), Vector2(pan.x + gw * cs, py), COLOR_GRID)
	# 单位（footprint 整矩形 + 名字）
	var units: Array = data.doc.get("units", [])
	var font2 := ThemeDB.fallback_font
	for i: int in units.size():
		var u: Dictionary = units[i]
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		var urect := Rect2(pan + Vector2(int(u.get("x", 0)), int(u.get("y", 0))) * cs,
			Vector2(cs * usz, cs * usz))
		var is_player := str(u.get("team", "")) == "player"
		draw_rect(urect, COLOR_PLAYER if is_player else COLOR_ENEMY)
		var edge: Color = COLOR_PLAYER_EDGE if is_player else COLOR_ENEMY_EDGE
		if i == selected_unit:
			edge = COLOR_SELECTED
		draw_rect(urect, edge, false, maxf(1.5, 2.0 * zoom))
		var uname := str(u.get("name", u.get("class", "?")))
		var fsize := maxi(9, int(mini(cs * 0.34, 14.0 * zoom + 4.0)))
		draw_string(font2, urect.position + Vector2(4, urect.size.y / 2.0 + fsize * 0.35),
			uname, HORIZONTAL_ALIGNMENT_LEFT, urect.size.x - 6, fsize, Color.WHITE)
	# place 模式：悬停 footprint 预览（绿=合法 红=非法）
	if editor_mode == "place" and hover_cell.x >= 0:
		var prect := Rect2(pan + Vector2(hover_cell) * cs, Vector2(cs * place_size, cs * place_size))
		draw_rect(prect, COLOR_PLACE_OK if place_valid else COLOR_PLACE_BAD)
		draw_rect(prect, Color(1, 1, 1, 0.7), false, maxf(1.0, 1.5 * zoom))
	# select 模式：拖动迁移预览
	if editor_mode == "select" and drag_target.x >= 0 and selected_unit >= 0 \
			and selected_unit < units.size():
		var su: Dictionary = units[selected_unit]
		var susz := clampi(int(su.get("size", 1)), 1, 3)
		var drect := Rect2(pan + Vector2(drag_target) * cs, Vector2(cs * susz, cs * susz))
		draw_rect(drect, COLOR_DRAG)
		draw_rect(drect, Color(1, 1, 1, 0.7), false, maxf(1.0, 1.5 * zoom))
	# 悬停格
	if hover_cell.x >= 0:
		draw_rect(Rect2(pan + Vector2(hover_cell) * cs, Vector2(cs, cs)),
			COLOR_HOVER, false, maxf(1.0, 1.5 * zoom))


func _gui_input(event: InputEvent) -> void:
	# 统一用 event.position（_gui_input 内即为控件本地坐标，与 get_local_mouse_position 同值；
	# 显式取值是为了 headless 测试可直接构造事件驱动整条输入路径）
	var mp: Vector2 = event.position if event is InputEventMouse else get_local_mouse_position()
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					_zoom_at(mp, 1.2)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					_zoom_at(mp, 1.0 / 1.2)
			MOUSE_BUTTON_MIDDLE:
				_panning = event.pressed
				_last_mouse = mp
			MOUSE_BUTTON_LEFT:
				if event.pressed:
					_on_left_press(mp)
				else:
					_on_left_release(mp)
			MOUSE_BUTTON_RIGHT:
				if event.pressed and editor_mode == "select":
					selected_unit = -1
					drag_target = Vector2i(-1, -1)
					selection_changed.emit(-1)
					queue_redraw()
				elif event.pressed:
					_painting = 2
					_last_brush_cell = Vector2i(-1, -1)
					_emit_brush(mp)
				else:
					_painting = 0
	elif event is InputEventMouseMotion:
		if _panning:
			pan += mp - _last_mouse
			_last_mouse = mp
			queue_redraw()
		elif _painting != 0:
			_emit_brush(mp)
		elif editor_mode == "select" and selected_unit >= 0 \
				and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			# 按住左键拖动：更新迁移预览
			var c := point_to_cell(mp)
			if c.x >= 0 and c != drag_target:
				drag_target = c
				queue_redraw()
		else:
			var c2 := point_to_cell(mp)
			if c2 != hover_cell:
				hover_cell = c2
				if editor_mode == "place":
					hover_changed.emit(hover_cell)
				queue_redraw()


func _zoom_at(p: Vector2, factor: float) -> void:
	var old := cell_size()
	zoom = clampf(zoom * factor, 0.25, 3.0)
	# 以鼠标为锚点缩放：保持锚点下的格子不动
	pan = p - (p - pan) * (cell_size() / old)
	queue_redraw()


func _on_left_press(mp: Vector2) -> void:
	if editor_mode == "select":
		var c := point_to_cell(mp)
		if c.x < 0:
			return
		var idx: int = data.unit_index_at(c)
		selected_unit = idx
		drag_target = Vector2i(-1, -1)
		selection_changed.emit(idx)
		queue_redraw()
	else:
		if editor_mode == "place":
			# 单位放置只在按下瞬间落位，拖动不连刷（避免拖出一排单位）；
			# 注意 _painting 恒 0，落位经 _emit_brush 的 place 分支发 paint_requested
			_last_brush_cell = Vector2i(-1, -1)
			_emit_brush(mp)
		else:
			_painting = 1
			_last_brush_cell = Vector2i(-1, -1)
			_emit_brush(mp)


func _on_left_release(_mp: Vector2) -> void:
	if editor_mode == "select":
		if selected_unit >= 0 and drag_target.x >= 0:
			unit_move_requested.emit(selected_unit, drag_target)
		drag_target = Vector2i(-1, -1)
		queue_redraw()
	else:
		_painting = 0


## 连刷去重：只在格子变化时发信号（place 模式防止拖动刷出一排单位）。
## place 模式按下时 _painting=0：左键落位同样经 paint_requested 转发（面板按模式路由），
## 拖动连刷因 motion 只在 _painting!=0 时才进本函数，天然不会刷出一排
func _emit_brush(p: Vector2) -> void:
	var c := point_to_cell(p)
	if c.x < 0 or c == _last_brush_cell:
		return
	_last_brush_cell = c
	if _painting == 1 or (_painting == 0 and editor_mode == "place"):
		paint_requested.emit(c.x, c.y)
	elif _painting == 2:
		erase_requested.emit(c.x, c.y)
