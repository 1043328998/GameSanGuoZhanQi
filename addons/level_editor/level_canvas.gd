@tool
extends Control
## 关卡画布（3A-1 地形；3A-2 单位/模式）：网格/地形/单位渲染 + 笔刷输入 + 滚轮缩放/中键平移。
## 纯视图：不持有业务状态，经信号向面板请求修改；数据变化后经 refresh() 重绘。
## 六种模式（面板注入 editor_mode）：
##   paint  地形笔刷：左键画/右键擦（paint/erase_requested，拖动连刷）
##   place  单位放置：左键落位（paint_requested 转发，面板路由），右键移除光标下单位
##          （erase_requested 转发，footprint 任一格可中），悬停 footprint 预览
##   select 选择/迁移：左键点选（footprint 任一格），按住拖动迁移，右键取消选中，
##          Delete/Backspace 删除选中单位（delete_selected_requested）
##   bg     背景取景：左键拖动平移取景框、滚轮缩放取景框（bg_region_changed 提交面板）
##   camera 初始视角（关卡页）：左键点击/拖动设中心点（camera_set_requested），右键清除
##   deploy 布阵配置（关卡页）：左键按面板子工具路由（deploy_click_requested），悬停合法性预览
##   events 事件编辑（关卡页，2026-11-28 关卡事件二期）：左键拾格回填面板当前坐标字段
## 配色是编辑器示意级（色块 + 高度角标），真实贴图渲染归 3B SubViewport（方案 §3）。

signal paint_requested(x: int, y: int)      # paint 左键 / place 左键（面板按模式路由）
signal erase_requested(x: int, y: int)       # paint 右键擦除 / place 右键移除光标下单位
signal delete_selected_requested()           # select 模式 Delete/Backspace 删除选中单位
signal hover_changed(cell: Vector2i)         # place/deploy 模式悬停移动（面板算合法性后回注）
signal selection_changed(index: int)         # 选中单位变化（-1 = 取消选中）
signal unit_move_requested(index: int, to_cell: Vector2i)  # select 模式拖动释放
signal bg_region_changed(region: Rect2i)     # bg 模式取景框变更（面板写回数据）
signal camera_set_requested(cell: Vector2i)  # camera 模式：设视角中心格（拖动连发，面板去重）
signal camera_clear_requested()              # camera 模式：清除视角配置（回运行时默认居中）
signal deploy_click_requested(cell: Vector2i)  # deploy 模式左键（面板按子工具路由）
signal event_cell_clicked(cell: Vector2i)      # events 模式左键（面板路由到待回填坐标字段）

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
# 布阵槽位：自由槽绿框 / 绑定槽（强制上阵）青绿实心 + 白边；朝向箭头白色
const COLOR_SLOT_FREE := Color(0.30, 0.90, 0.40, 0.30)
const COLOR_SLOT_BOUND := Color(0.16, 0.72, 0.52, 0.55)
const COLOR_SLOT_EDGE := Color(0.45, 0.95, 0.60)
# 初始视角取景框（按运行时 12×7 格视野比例，仅 camera 模式绘制）
const COLOR_CAMERA_FRAME := Color(1.0, 0.85, 0.30, 0.9)

var data: RefCounted = null  # LevelData（preload 类型，弱声明避免环引用）

# 面板注入的编辑状态
var editor_mode := "paint"          # paint / place / select
var place_size := 1                 # place 模式笔刷体型
## 面板注入的单位显示解析：func(u: Dictionary) -> {name, team}
## 角色引用单位（character 键）的显示名/队伍缺省归面板解析（画布纯视图不持目录）；未注入走原口径
var unit_display: Callable = Callable()
var place_valid := true             # 悬停落点合法性（面板算好后回注，绿/红预览）
var selected_unit := -1             # select 模式选中单位下标（-1 = 无）
var drag_target := Vector2i(-1, -1) # select 模式拖动中的目标锚点（x<0 = 未拖动）

var zoom := 1.0
var pan := Vector2(20, 20)
var hover_cell := Vector2i(-1, -1)
var _bg_tex: Texture2D = null   # 底图纹理缓存（路径变化才重载）
var _bg_tex_path := ""
var _panning := false
var _last_mouse := Vector2.ZERO
var _painting := 0      # 0 无 / 1 左键 / 2 右键（拖动连刷用）
var _last_brush_cell := Vector2i(-1, -1)  # 连刷去重：上次发信号的格（变化才发）
var _bg_dragging := false   # bg 模式左键拖动平移取景框
var _bg_pan_acc := Vector2.ZERO  # 取景框平移浮点累计（避免整数格取整漂移）
var _camera_dragging := false  # camera 模式左键拖动设视角中心（逐格去重发信号）


func _ready() -> void:
	custom_minimum_size = Vector2(280, 280)
	mouse_filter = MOUSE_FILTER_STOP
	clip_contents = true


## 绑定数据模型并重绘
func bind(d: RefCounted) -> void:
	data = d
	selected_unit = -1
	drag_target = Vector2i(-1, -1)
	_bg_dragging = false
	_bg_pan_acc = Vector2.ZERO
	_camera_dragging = false
	if data != null and data.has_signal("changed"):
		if not data.changed.is_connected(refresh):
			data.changed.connect(refresh)
	refresh()


func refresh() -> void:
	queue_redraw()


## 底图纹理惰性加载（路径变化才重载；@tool 下经 ResourceLoader 走 .import 重映射），
## 用于在美术之上对照编辑每个格子的地形信息
func _background_texture() -> Texture2D:
	var path := ""
	if data != null:
		# background 新 Schema 为 {"path","region"} 对象（字符串形态为旧档兼容）：统一经 get_background 取路径，
		# 直 str(dict) 会得到非法路径导致纹理恒 null（bg 模式滚轮/拖动取景框全部失效）
		path = data.get_background()
	if path.is_empty():
		_bg_tex = null
		_bg_tex_path = ""
		return null
	if path == _bg_tex_path:
		return _bg_tex
	_bg_tex_path = path
	_bg_tex = null
	if FileAccess.file_exists(path) and ResourceLoader.exists(path):
		_bg_tex = load(path) as Texture2D
	return _bg_tex


## 当前取景框（源图像素 Rect2i）：数据 region 缺省/非法时回退整图，并钳进图片边界。
## 绘制与 bg 模式输入共用此口径；与运行时 GridBoard._setup_background 的解析一致
func _current_bg_region(tex: Texture2D) -> Rect2i:
	var region := Rect2i()
	if data != null:
		region = data.get_background_region()
	var full := Rect2i(0, 0, tex.get_width(), tex.get_height())
	if region.size.x <= 0 or region.size.y <= 0:
		return full
	region = region.intersection(full)
	if region.size.x <= 0 or region.size.y <= 0:
		return full
	return region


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
	# 美术底图（有则先铺）：取景框内容铺满棋盘（与运行时同一口径），棋盘外留 COLOR_BG 边
	var bg_tex := _background_texture()
	if bg_tex != null:
		draw_texture_rect_region(bg_tex, Rect2(pan, Vector2(gw, gh) * cs),
			Rect2(_current_bg_region(bg_tex)))
	# 地形（有底图时降透明度，美术可透出来对照编辑）
	var terr_alpha := 0.55 if bg_tex != null else 1.0
	var terrains: Dictionary = data.get_terrains_dict()
	for key: String in terrains:
		var parts := key.split(",")
		if parts.size() < 2:
			continue
		var x := int(parts[0])
		var y := int(parts[1])
		if not data.in_bounds(x, y):
			continue
		var info: Dictionary = data.get_terrain(x, y)   # 对象覆盖形式已由 get_terrain 归一（terrain/height）
		var rect := Rect2(pan + Vector2(x, y) * cs, Vector2(cs, cs))
		var terr_col := Color.WHITE
		match str(info["type"]):
			"obstacle":
				terr_col = COLOR_OBSTACLE
			"forest":
				terr_col = COLOR_FOREST[clampi(int(info["h"]) - 1, 0, 3)]
			"plain":
				terr_col = COLOR_PLAIN_HIGH
		terr_col.a *= terr_alpha
		draw_rect(rect, terr_col)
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
	var units: Array = data.get_units()
	var font2 := ThemeDB.fallback_font
	for i: int in units.size():
		var u: Dictionary = units[i]
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		var urect := Rect2(pan + Vector2(int(u.get("x", 0)), int(u.get("y", 0))) * cs,
			Vector2(cs * usz, cs * usz))
		var disp_name := str(u.get("name", u.get("class", "?")))
		var disp_team := str(u.get("team", ""))
		if unit_display.is_valid():
			var disp: Dictionary = unit_display.call(u)
			disp_name = str(disp.get("name", disp_name))
			disp_team = str(disp.get("team", disp_team))
		var is_player := disp_team == "player"
		draw_rect(urect, COLOR_PLAYER if is_player else COLOR_ENEMY)
		var edge: Color = COLOR_PLAYER_EDGE if is_player else COLOR_ENEMY_EDGE
		if i == selected_unit:
			edge = COLOR_SELECTED
		draw_rect(urect, edge, false, maxf(1.5, 2.0 * zoom))
		var fsize := maxi(9, int(mini(cs * 0.34, 14.0 * zoom + 4.0)))
		draw_string(font2, urect.position + Vector2(4, urect.size.y / 2.0 + fsize * 0.35),
			disp_name, HORIZONTAL_ALIGNMENT_LEFT, urect.size.x - 6, fsize, Color.WHITE)
		# 出生朝向箭头：仅显式配置 dir 时画（缺省 down 的老关卡不画，保持画布原样）
		if u.has("dir"):
			_draw_dir_arrow(urect, str(u["dir"]))
	# 布阵槽位（deploy 段存在才画；LevelData duck type，场景页 SceneData 无此 API 走守卫）
	if data != null and data.has_method("deploy_enabled") and data.deploy_enabled():
		for s: Dictionary in data.get_deploy_slots():
			var srect := Rect2(pan + Vector2(int(s.get("x", 0)), int(s.get("y", 0))) * cs,
				Vector2(cs, cs))
			var bound := str(s.get("character", "")) != ""
			if bound:
				draw_rect(srect, COLOR_SLOT_BOUND)
			else:
				draw_rect(srect, COLOR_SLOT_FREE)
			draw_rect(srect, COLOR_SLOT_EDGE, false, maxf(1.5, 2.0 * zoom))
			_draw_dir_arrow(srect, str(s.get("dir", "down")))
			if bound and unit_display.is_valid():
				# 复用面板注入的单位显示解析（画布纯视图不持角色目录）
				var nm: Dictionary = unit_display.call({"character": s["character"], "team": "player"})
				draw_string(font2, srect.position + Vector2(3, srect.size.y * 0.42),
					str(nm.get("name", s["character"])), HORIZONTAL_ALIGNMENT_LEFT, srect.size.x - 4,
					maxi(8, int(10 * zoom)), Color.WHITE)
	# camera 模式：初始视野取景框（运行时默认视野约 12×7 格）+ 中心十字；
	# 未配置视角时框画在棋盘中心并降透明度（与运行时默认居中一致）
	if editor_mode == "camera" and data != null and data.has_method("get_camera_cell"):
		var cam: Vector2i = data.get_camera_cell()
		var configured := cam.x >= 0
		var center_cell := Vector2(cam) if configured else Vector2(gw - 1, gh - 1) / 2.0
		var center := pan + (center_cell + Vector2(0.5, 0.5)) * cs
		var fsize := Vector2(12, 7) * cs
		var frect := Rect2(center - fsize / 2.0, fsize)
		var fcol := COLOR_CAMERA_FRAME if configured else Color(1, 1, 1, 0.35)
		draw_rect(frect, Color(fcol.r, fcol.g, fcol.b, 0.07))
		draw_rect(frect, fcol, false, maxf(1.5, 2.0 * zoom))
		var arm := maxf(5.0, 6.0 * zoom)
		draw_line(center + Vector2(-arm, 0), center + Vector2(arm, 0), fcol, maxf(1.2, 1.8 * zoom))
		draw_line(center + Vector2(0, -arm), center + Vector2(0, arm), fcol, maxf(1.2, 1.8 * zoom))
	# place/deploy/events 模式：悬停 footprint 预览（绿=合法 红=非法；events 恒白框纯定位提示）
	if (editor_mode == "place" or editor_mode == "deploy" or editor_mode == "events") and hover_cell.x >= 0:
		var prect := Rect2(pan + Vector2(hover_cell) * cs, Vector2(cs * place_size, cs * place_size))
		if editor_mode == "events":
			draw_rect(prect, Color(1, 1, 1, 0.25))
			draw_rect(prect, Color(1, 1, 1, 0.8), false, maxf(1.0, 1.5 * zoom))
		else:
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


## 槽位朝向箭头：格中心向 dir 指向（白色，示意级）
func _draw_dir_arrow(rect: Rect2, dir: String) -> void:
	var v := Vector2.DOWN
	match dir:
		"up":
			v = Vector2.UP
		"left":
			v = Vector2.LEFT
		"right":
			v = Vector2.RIGHT
	var c := rect.get_center()
	var tip := c + v * rect.size.x * 0.34
	var tail := c - v * rect.size.x * 0.26
	var col := Color(1, 1, 1, 0.9)
	var w := maxf(1.2, 1.6 * zoom)
	draw_line(tail, tip, col, w)
	var side := v.orthogonal() * rect.size.x * 0.11
	var back := v * rect.size.x * 0.13
	draw_line(tip, tip - back + side, col, w)
	draw_line(tip, tip - back - side, col, w)


func _gui_input(event: InputEvent) -> void:
	# 统一用 event.position（_gui_input 内即为控件本地坐标，与 get_local_mouse_position 同值；
	# 显式取值是为了 headless 测试可直接构造事件驱动整条输入路径）
	var mp: Vector2 = event.position if event is InputEventMouse else get_local_mouse_position()
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					# bg 模式滚轮缩放取景框；Ctrl+滚轮仍是画布缩放（面板提示此约定）
					if editor_mode == "bg" and not event.ctrl_pressed:
						_zoom_bg_region(mp, 1.2)
					else:
						_zoom_at(mp, 1.2)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					if editor_mode == "bg" and not event.ctrl_pressed:
						_zoom_bg_region(mp, 1.0 / 1.2)
					else:
						_zoom_at(mp, 1.0 / 1.2)
			MOUSE_BUTTON_MIDDLE:
				_panning = event.pressed
				_last_mouse = mp
			MOUSE_BUTTON_LEFT:
				if event.pressed:
					if editor_mode == "bg":
						_start_bg_drag(mp)
					elif editor_mode == "camera":
						_camera_dragging = true
						_emit_camera_set(mp)
					elif editor_mode == "events":
						var ec := point_to_cell(mp)
						if ec.x >= 0:
							event_cell_clicked.emit(ec)
						accept_event()
					else:
						_on_left_press(mp)
				else:
					if editor_mode == "bg":
						_bg_dragging = false
					elif editor_mode == "camera":
						_camera_dragging = false
					else:
						_on_left_release(mp)
			MOUSE_BUTTON_RIGHT:
				if event.pressed and editor_mode == "select":
					selected_unit = -1
					drag_target = Vector2i(-1, -1)
					selection_changed.emit(-1)
					queue_redraw()
				elif event.pressed and editor_mode == "camera":
					camera_clear_requested.emit()
					accept_event()
				elif event.pressed and editor_mode == "deploy":
					pass  # 槽位删除走左键 toggle（子工具「槽位」），右键无操作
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
		elif _bg_dragging and editor_mode == "bg":
			_pan_bg_region(mp)
		elif _camera_dragging and editor_mode == "camera":
			_emit_camera_set(mp)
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
				if editor_mode == "place" or editor_mode == "deploy":
					hover_changed.emit(hover_cell)
				queue_redraw()
	elif event is InputEventKey:
		# select 模式快捷键删除：Delete / Backspace（与检查器「删除单位」按钮同一出口）
		if editor_mode == "select" and selected_unit >= 0 and event.pressed \
				and not event.echo \
				and (event.keycode == KEY_DELETE or event.keycode == KEY_BACKSPACE):
			delete_selected_requested.emit()
			accept_event()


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
	elif editor_mode == "deploy":
		# 单次点击（不连刷）：面板按子工具（槽位/朝向/绑定）路由
		var dc := point_to_cell(mp)
		if dc.x >= 0:
			deploy_click_requested.emit(dc)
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


## camera 模式：点击/拖动设视角中心（逐格去重；界外不发出）
func _emit_camera_set(mp: Vector2) -> void:
	var c := point_to_cell(mp)
	if c.x >= 0:
		camera_set_requested.emit(c)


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


# ---------------- 背景取景（bg 模式） ----------------
## 取景框内容铺满棋盘矩形；以下操作全在"源图像素"空间对取景框做平移/缩放，
## 改的是"取哪块"，不是图片本身——图片永不裁剪、压缩

func _start_bg_drag(mp: Vector2) -> void:
	var tex := _background_texture()
	if tex == null:
		return
	_bg_dragging = true
	_bg_pan_acc = Vector2(_current_bg_region(tex).position)
	_last_mouse = mp


## 拖动平移取景框：画布位移按"棋盘→源图"比例换算（浮点累计，慢拖不丢精度）
func _pan_bg_region(mp: Vector2) -> void:
	var tex := _background_texture()
	if tex == null or data == null:
		return
	var board_px := Vector2(data.get_grid_width(), data.get_grid_height()) * cell_size()
	var region := _current_bg_region(tex)
	var delta := (mp - _last_mouse) * Vector2(region.size) / board_px
	_last_mouse = mp
	_bg_pan_acc -= delta
	_bg_pan_acc = _bg_pan_acc.clamp(Vector2.ZERO,
		Vector2(tex.get_width(), tex.get_height()) - Vector2(region.size))
	bg_region_changed.emit(Rect2i(Vector2i(_bg_pan_acc.round()), region.size))


## 滚轮缩放取景框（以光标下的源图像素为锚点，向光标处放大/缩小）
func _zoom_bg_region(mp: Vector2, factor: float) -> void:
	var tex := _background_texture()
	if tex == null or data == null:
		return
	var board_px := Vector2(data.get_grid_width(), data.get_grid_height()) * cell_size()
	var region := _current_bg_region(tex)
	var old_size := Vector2(region.size)
	var anchor := Vector2(region.position) + (mp - pan) * old_size / board_px
	var new_size := (old_size / factor).clamp(Vector2(16, 16),
		Vector2(tex.get_width(), tex.get_height()))
	var new_pos := (anchor - (anchor - Vector2(region.position)) * (new_size / old_size)) \
		.clamp(Vector2.ZERO, Vector2(tex.get_width(), tex.get_height()) - new_size)
	bg_region_changed.emit(Rect2i(Vector2i(new_pos.round()), Vector2i(new_size.round())))


## 重置取景框 = 整图（与旧字符串写法等价的显示效果：铺满棋盘，比例不符时拉伸变形）
func reset_bg_region() -> void:
	var tex := _background_texture()
	if tex == null:
		return
	bg_region_changed.emit(Rect2i(0, 0, tex.get_width(), tex.get_height()))


## 按棋盘宽高比适配取景框：保持中心，优先保宽改高；宽顶满仍不够再保高改宽。
## 适配后铺满棋盘无拉伸变形（与面板的比例警告配套）
func fit_bg_region_to_grid() -> void:
	var tex := _background_texture()
	if tex == null or data == null:
		return
	var region := _current_bg_region(tex)
	var ar: float = data.get_grid_width() / float(data.get_grid_height())
	var img := Vector2i(tex.get_width(), tex.get_height())
	var new_size := Vector2i(region.size.x, maxi(1, roundi(region.size.x / ar)))
	if new_size.y > img.y:
		new_size = Vector2i(maxi(1, roundi(img.y * ar)), img.y)
	var new_pos := region.position + (region.size - new_size) / 2
	new_pos = new_pos.clamp(Vector2i.ZERO, img - new_size)
	bg_region_changed.emit(Rect2i(new_pos, new_size))
