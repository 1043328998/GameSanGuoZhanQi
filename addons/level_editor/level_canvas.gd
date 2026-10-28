@tool
extends Control
## 关卡画布（3A-1）：网格/地形/悬停格渲染 + 笔刷输入 + 滚轮缩放/中键平移。
## 纯视图：不持有数据，经 paint/erase 信号向面板请求修改；数据变化后经 refresh() 重绘。
## 配色是编辑器示意级（色块 + 高度角标），真实贴图渲染归 3B SubViewport（方案 §3）。

signal paint_requested(x: int, y: int)   # 左键：画当前笔刷地形
signal erase_requested(x: int, y: int)   # 右键：擦除（恢复平地）

const BASE_CELL := 40  # 缩放 1.0 时的格像素（纯显示，导出 cell_size 恒 64）

# 地形示意色（高度越深越暗）；plain#h>1 用浅黄提示"有高度但可走"
const COLOR_OBSTACLE := Color(0.42, 0.42, 0.44)
const COLOR_FOREST := [Color(0.45, 0.62, 0.34), Color(0.38, 0.55, 0.28),
	Color(0.31, 0.48, 0.23), Color(0.25, 0.41, 0.19)]
const COLOR_PLAIN_HIGH := Color(0.85, 0.78, 0.52)
const COLOR_GRID := Color(1, 1, 1, 0.08)
const COLOR_HOVER := Color(1, 1, 1, 0.85)
const COLOR_BG := Color(0.13, 0.14, 0.15)

var data: RefCounted = null  # LevelData（preload 类型，弱声明避免环引用）
var zoom := 1.0
var pan := Vector2(20, 20)
var hover_cell := Vector2i(-1, -1)
var _panning := false
var _last_mouse := Vector2.ZERO
var _painting := 0  # 0 无 / 1 左键画 / 2 右键擦（拖动连刷用）


func _ready() -> void:
	custom_minimum_size = Vector2(280, 280)
	mouse_filter = MOUSE_FILTER_STOP
	clip_contents = true


## 绑定数据模型并重绘
func bind(d: RefCounted) -> void:
	data = d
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
	# 悬停格
	if hover_cell.x >= 0:
		draw_rect(Rect2(pan + Vector2(hover_cell) * cs, Vector2(cs, cs)),
			COLOR_HOVER, false, maxf(1.0, 1.5 * zoom))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					_zoom_at(get_local_mouse_position(), 1.2)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					_zoom_at(get_local_mouse_position(), 1.0 / 1.2)
			MOUSE_BUTTON_MIDDLE:
				_panning = event.pressed
				_last_mouse = get_local_mouse_position()
			MOUSE_BUTTON_LEFT:
				if event.pressed:
					_painting = 1
					_emit_brush(get_local_mouse_position())
				else:
					_painting = 0
			MOUSE_BUTTON_RIGHT:
				if event.pressed:
					_painting = 2
					_emit_brush(get_local_mouse_position())
				else:
					_painting = 0
	elif event is InputEventMouseMotion:
		if _panning:
			pan += get_local_mouse_position() - _last_mouse
			_last_mouse = get_local_mouse_position()
			queue_redraw()
		elif _painting != 0:
			_emit_brush(get_local_mouse_position())
		else:
			var c := point_to_cell(get_local_mouse_position())
			if c != hover_cell:
				hover_cell = c
				queue_redraw()


func _zoom_at(p: Vector2, factor: float) -> void:
	var old := cell_size()
	zoom = clampf(zoom * factor, 0.25, 3.0)
	# 以鼠标为锚点缩放：保持锚点下的格子不动
	pan = p - (p - pan) * (cell_size() / old)
	queue_redraw()


func _emit_brush(p: Vector2) -> void:
	var c := point_to_cell(p)
	if c.x < 0:
		return
	if _painting == 1:
		paint_requested.emit(c.x, c.y)
	elif _painting == 2:
		erase_requested.emit(c.x, c.y)
