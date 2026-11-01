class_name GridBoard
extends Node2D
## 棋盘逻辑：地形+地貌高度数据、BFS 移动范围与寻路（多体型泛化）、TileMap 双层渲染
## 说明：寻路用 BFS（astar 仅作地形障碍查询），保证可达格集合与实际路径的单位占位判定一致
## Stage 2.6：地貌与高度正交（"forest"=Ⅰ级森林，"forest#3"=Ⅲ级森林，高度 Ⅰ~Ⅳ），
## 通过规则：单位可通过某格 ⟺ 界内 ∧ 非 obstacle ∧ 高度 ≤ 体型（1×1 仅Ⅰ、2×2 到Ⅱ、3×3 到Ⅲ）

# 地形枚举（source 分配基准：type*4 + (h-1)）
enum Terrain { PLAIN, OBSTACLE, FOREST }

# JSON 字符串到地形的映射（"#高度" 后缀在 setup 里拆，不进此表）
const TERRAIN_PARSE := {
	"plain": Terrain.PLAIN,
	"obstacle": Terrain.OBSTACLE,
	"forest": Terrain.FOREST,
}

# 地形枚举 -> 贴图基名 / 序列化名（正反向共用）
const TERRAIN_NAMES := {
	Terrain.PLAIN: "plain",
	Terrain.OBSTACLE: "obstacle",
	Terrain.FOREST: "forest",
}

# 地形展示名与效果文案（地块浮签 tile_tip 用）：新增地形时在此登记（唯一维护点）
const TERRAIN_DISPLAY := {
	Terrain.PLAIN: {"name": "平地", "effect": "无特殊效果"},
	Terrain.OBSTACLE: {"name": "岩壁", "effect": "障碍：所有单位不可通行"},
	Terrain.FOREST: {"name": "森林", "effect": "防御 +4（仅 1×1 单位）"},
}
# 高度级数字（Ⅰ~Ⅳ）
const HEIGHT_NUMERALS := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ"]

# 格子光标语义色（批次①：天地劫/梦战式棋盘光标——白=悬停，黄=行动选中锚点）
const COLOR_CURSOR := Color(0.95, 0.96, 0.98, 0.90)
const COLOR_ANCHOR := Color(1.00, 0.85, 0.30, 0.95)
const CURSOR_OFF := Vector2i(-1, -1)   # 光标关闭哨兵（界外值）

# 高度级数（Ⅰ~Ⅳ）
const HEIGHT_COUNT := 4

# 高亮图块在图集中的坐标（图集 3 列 × 4 行，坐标即图集格子位置，绘制与 create_tile 一一对应）
const HL_MOVE := Vector2i(0, 1)        # 半透明蓝：移动范围
const HL_ATTACK := Vector2i(1, 1)      # 半透明红：攻击目标
const HL_HEAL := Vector2i(2, 1)        # 半透明绿：治疗目标 / aoe 落点
const HL_RANGE_ATK := Vector2i(0, 2)   # 饱和橙红：攻击/伤害技范围地砖（两段式选择）
const HL_RANGE_HEAL := Vector2i(1, 2)  # 饱和绿：治疗范围地砖（两段式选择）
const HL_PATH := Vector2i(0, 3)        # 深色底+白点：路径预览 / 落位 footprint 轮廓（Stage 2.6）
const HL_AOE := Vector2i(1, 3)         # 半透明紫：aoe 悬停十字波及预览（不可点，区别于红色合法目标）
const HL_ENEMY_WEAK := Vector2i(2, 3)  # 暗红棕：射程外敌人占格（"有敌人但打不到/不能选"，纯展示）

# 高度色阶表（Stage 2.6，程序色块回退用；外部贴图优先，此表仅兜底）
# h1 = 现行配色；h2 偏暖 +10%；h3 橙棕感；h4 深岩色（具体值见三表）
const COLOR_PLAIN_H: Array[Color] = [
	Color(0.62, 0.78, 0.47),   # Ⅰ 浅绿
	Color(0.70, 0.77, 0.42),   # Ⅱ 暖绿偏黄
	Color(0.78, 0.70, 0.36),   # Ⅲ 橙黄
	Color(0.45, 0.44, 0.42),   # Ⅳ 深岩灰
]
const COLOR_OBSTACLE_H: Array[Color] = [
	Color(0.32, 0.32, 0.35),   # Ⅰ 深灰
	Color(0.38, 0.34, 0.31),   # Ⅱ 暖灰
	Color(0.46, 0.36, 0.29),   # Ⅲ 棕岩
	Color(0.26, 0.25, 0.25),   # Ⅳ 深岩
]
const COLOR_FOREST_H: Array[Color] = [
	Color(0.30, 0.55, 0.32),   # Ⅰ 中绿
	Color(0.37, 0.55, 0.29),   # Ⅱ 暖绿
	Color(0.47, 0.51, 0.26),   # Ⅲ 橄榄橙
	Color(0.24, 0.33, 0.23),   # Ⅳ 暗岩绿
]
const COLOR_MOVE := Color(0.30, 0.55, 1.00, 0.40)        # 移动高亮：半透明蓝
const COLOR_ATTACK := Color(1.00, 0.30, 0.30, 0.40)      # 攻击高亮：半透明红
const COLOR_HEAL := Color(0.30, 0.90, 0.40, 0.45)        # 治疗高亮：半透明绿
const COLOR_RANGE_ATK := Color(0.95, 0.42, 0.22, 0.45)   # 攻击范围地砖：饱和橙红
const COLOR_RANGE_HEAL := Color(0.30, 0.85, 0.45, 0.40)  # 治疗范围地砖：饱和绿
const COLOR_LINE := Color(0.20, 0.25, 0.20, 0.35)        # 网格线
const COLOR_AOE := Color(0.72, 0.38, 0.92, 0.45)         # aoe 悬停十字波及预览：半透明紫（不可点）
const COLOR_ENEMY_WEAK := Color(0.55, 0.20, 0.20, 0.35)  # 射程外敌人占格：暗红棕（纯展示，描边同 COLOR_LINE）

# Stage 2.5/2.6 美术与地貌：地形贴图目录与 TileSet source 分配
# source 0~11 = 3 地貌 × 4 高度（type*4 + (h-1)）：贴图链 <type>_<h>.png → <type>.png → 程序色块（高度色阶）
# source 12 = 高亮程序图集（移动/攻击/治疗/两种范围地砖/路径预览）
const TILES_DIR := "res://assets/tiles/"
const SRC_HIGHLIGHT := 12


## 地形 source_id：type*4 + (h-1)，plain 0~3 / obstacle 4~7 / forest 8~11
func terrain_source_id(t: int, h: int) -> int:
	return int(t) * HEIGHT_COUNT + (clampi(h, 1, HEIGHT_COUNT) - 1)


var grid_width := 12
var grid_height := 10
var cell_size := 64

var terrains: Dictionary = {}       # Vector2i -> Terrain，只记录非平地格子
var heights: Dictionary = {}        # Vector2i -> int(2~4)，只记录高于Ⅰ级的格（Stage 2.6）
var astar := AStarGrid2D.new()      # 寻路网格（仅障碍查询）

var terrain_layer: TileMapLayer     # 地形层
var highlight_layer: TileMapLayer   # 范围高亮层（绘制在地形层之上）
var _scaled_tex_cache := {}         # path@cell_size -> 放大后的 Texture2D（贴图 32→cell_size 缓存）
var _cursor_node: CellCursor = null # 格子光标层（批次①：悬停白框 + 选中黄锚标，_build_tileset 挂载）


## 根据关卡 JSON 字典初始化棋盘
## terrains 值支持 "forest"（=Ⅰ级）或 "forest#3"（Ⅲ级）：# 后 1~4，非法值防御按 Ⅰ 级并告警
func setup(data: Dictionary) -> void:
	grid_width = int(data.get("grid_width", 12))
	grid_height = int(data.get("grid_height", 10))
	cell_size = int(data.get("cell_size", 64))

	# 解析地形（越界 key 忽略）：拆 type + height 两段
	for key in data.get("terrains", {}):
		var parts := String(key).split(",")
		if parts.size() != 2:
			continue
		var cell := Vector2i(parts[0].to_int(), parts[1].to_int())
		if not is_in_bounds(cell):
			push_warning("地形坐标越界，已忽略: %s" % key)
			continue
		var raw := str(data["terrains"][key])
		var type_str := raw
		var h := 1
		var hash_i := raw.find("#")
		if hash_i >= 0:
			type_str = raw.substr(0, hash_i)
			h = raw.substr(hash_i + 1).to_int()
			if h < 1 or h > HEIGHT_COUNT:
				push_warning("地形高度非法（%s），已按 Ⅰ 级处理: %s" % [raw, key])
				h = 1
		terrains[cell] = TERRAIN_PARSE.get(type_str, Terrain.PLAIN)
		if h > 1:
			heights[cell] = h

	_build_astar()
	_build_tileset()
	_render_terrain()


## 编辑器工具用（关卡配置插件 3A-2）：纯数据装载，不构建 TileMap/astar/渲染。
## 只填数据成员，供 is_in_bounds / is_passable / get_height_at 等纯数据查询——
## 关卡编辑器的出生校验因此与运行时 Rules.birth_valid 走同一行真身代码（杜绝双实现漂移）。
## 用法：不 add_child，仅作数据容器（无 _ready 副作用）。
func load_data_only(w: int, h: int, terrain_serial: Dictionary) -> void:
	grid_width = maxi(1, w)
	grid_height = maxi(1, h)
	terrains = {}
	heights = {}
	for key: String in terrain_serial:
		var parts := key.split(",")
		if parts.size() != 2:
			continue
		var cell := Vector2i(parts[0].to_int(), parts[1].to_int())
		if not is_in_bounds(cell):
			continue
		var raw := str(terrain_serial[key])
		var type_str := raw
		var hh := 1
		var hash_i := raw.find("#")
		if hash_i >= 0:
			type_str = raw.substr(0, hash_i)
			hh = clampi(raw.substr(hash_i + 1).to_int(), 1, HEIGHT_COUNT)
		terrains[cell] = TERRAIN_PARSE.get(type_str, Terrain.PLAIN)
		if hh > 1:
			heights[cell] = hh


## 格子是否在棋盘范围内
func is_in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_width and cell.y < grid_height


## 世界坐标 -> 格子坐标
func world_to_grid(pos: Vector2) -> Vector2i:
	return Vector2i((pos / cell_size).floor())


## 格子坐标 -> 格子中心的世界坐标
func grid_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * cell_size + cell_size / 2.0, cell.y * cell_size + cell_size / 2.0)


## 查询某格地形
func get_terrain_at(cell: Vector2i) -> Terrain:
	return terrains.get(cell, Terrain.PLAIN)


## 查询某格地貌高度（Ⅰ~Ⅳ，缺省 Ⅰ）
func get_height_at(cell: Vector2i) -> int:
	return int(heights.get(cell, 1))


## 序列化 terrains（供存档）：key "x,y" -> "type"（Ⅰ级）或 "type#h"（Ⅱ级以上）
func serialize_terrains() -> Dictionary:
	var result := {}
	var cells := {}
	for c: Vector2i in terrains:
		cells[c] = true
	for c: Vector2i in heights:
		cells[c] = true  # 只设高度未设地貌的格也保留（防御，正常解析不会出現）
	for cell: Vector2i in cells:
		var t: int = get_terrain_at(cell)
		var h := get_height_at(cell)
		var base: String = TERRAIN_NAMES.get(t, "plain")
		result["%d,%d" % [cell.x, cell.y]] = base if h <= 1 else "%s#%d" % [base, h]
	return result


## 格子是否可通行（无障碍物且在界内）——aoe 落点等"格级"判定用，不涉及高度
func is_walkable(cell: Vector2i) -> bool:
	return is_in_bounds(cell) and not astar.is_point_solid(cell)


## 体型通过规则（Stage 2.6）：单位可通过某格 ⟺ 界内 ∧ 非 obstacle ∧ 高度 ≤ 体型
## 即 1×1 仅Ⅰ级、2×2 到Ⅱ、3×3 到Ⅲ；向下永远可行（低高度恒 ≤ size）
func is_passable(cell: Vector2i, unit_size: int) -> bool:
	return is_in_bounds(cell) and get_terrain_at(cell) != Terrain.OBSTACLE \
		and get_height_at(cell) <= unit_size


## 整 footprint 可进入性：每个占用格 可通过 ∧ 不在 blocked
func _footprint_enterable(anchor: Vector2i, unit_size: int, blocked: Dictionary) -> bool:
	for dy: int in range(unit_size):
		for dx: int in range(unit_size):
			var c := Vector2i(anchor.x + dx, anchor.y + dy)
			if not is_passable(c, unit_size) or blocked.has(c):
				return false
	return true


## 整 footprint 是否压到 blocked 中任意格（落点校验用）
func _footprint_blocked(anchor: Vector2i, unit_size: int, blocked: Dictionary) -> bool:
	for dy: int in range(unit_size):
		for dx: int in range(unit_size):
			if blocked.has(Vector2i(anchor.x + dx, anchor.y + dy)):
				return true
	return false


## BFS 行走表统一出口（2026-10-29 与 ai_controller.bfs_distances 合并，两处同一实现）：
## 返回 可落点锚点 -> 步数（含起点 = 0）。穿越校验/落点语义与 get_reachable 完全一致：
## 锚点可进入 ⟺ 整个 footprint 格全部"可通过 ∧ 不在 path_blocked"；
## 可落点额外要求整 footprint 不压 land_blocked 中任何格（友军格可穿越、不可停靠）
func bfs_landing_map(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, land_blocked: Dictionary) -> Dictionary:
	var visited := {from: 0}   # BFS 访问标记（含可穿越的友军格，仅用于扩展前沿）
	var dist := {from: 0}      # 结果：仅"可落点"格 -> 步数（调用方遍历这个）
	var frontier: Array[Vector2i] = [from]
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not frontier.is_empty():
		var cur: Vector2i = frontier.pop_front()
		var d: int = visited[cur]
		if d >= move_points:
			continue
		for dir: Vector2i in dirs:
			var nxt: Vector2i = cur + dir
			if visited.has(nxt) or not _footprint_enterable(nxt, unit_size, path_blocked):
				continue
			visited[nxt] = d + 1
			frontier.append(nxt)  # 友军占位格可穿越，照常扩展前沿
			if not _footprint_blocked(nxt, unit_size, land_blocked):
				dist[nxt] = d + 1  # 整 footprint 无占位才记入落点候选
	return dist


## BFS 计算移动范围（Stage 2.6 泛化）：返回可落点的锚点集合 Vector2i -> true（不含起点）
## 口径与 bfs_landing_map 完全一致（本函数即其布尔化包装：值为 true、剔除起点）
## 双占位集语义（main.gd 提供）：path_blocked=敌方占格（穿越禁止）、land_blocked=全部单位占格（仅禁落点）
## → 友军可穿越但不可停靠；selected 自己的占格由调用方排除在两个集合之外
func get_reachable(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, land_blocked: Dictionary) -> Dictionary:
	var result := {}
	for c: Vector2i in bfs_landing_map(from, move_points, unit_size, path_blocked, land_blocked):
		if c != from:
			result[c] = true
	return result


## BFS 寻路（Stage 2.6 泛化）：返回从 from 到 to 的锚点序列（不含起点，含终点）；不可达返回空数组
## 每步做整 footprint 校验（可通过 ∧ 不在 path_blocked）；path_blocked 语义同 get_reachable
## 方案取舍：弃用 AStarGrid2D 寻路（astar 只标记了地形障碍，单位从未标记，路径会穿过单位），
## 改用 BFS——棋盘最大约 40×40 完全够用，且与 get_reachable 共用同一套占位/障碍判定，
## 保证"可达格集合"与"实际路径"严格一致。astar 仍保留作地形障碍查询。
func find_path(from: Vector2i, to: Vector2i, unit_size: int, path_blocked: Dictionary) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	# 防御：起点/终点越界、终点整 footprint 不可进入（地形/高度不允许或压敌方占格）时返回空路径
	if not is_in_bounds(from) or not is_in_bounds(to):
		return result
	if not _footprint_enterable(to, unit_size, path_blocked):
		return result
	var parent := {from: Vector2i(-1, -1)}  # Vector2i -> 父格，用于回溯路径
	var frontier: Array[Vector2i] = [from]
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not frontier.is_empty():
		var cur: Vector2i = frontier.pop_front()
		if cur == to:
			break
		for dir: Vector2i in dirs:
			var nxt: Vector2i = cur + dir
			if parent.has(nxt):
				continue
			if not _footprint_enterable(nxt, unit_size, path_blocked):
				continue
			parent[nxt] = cur
			frontier.append(nxt)
	if not parent.has(to):
		return result  # 终点不可达
	# 回溯父节点链并反转，得到从 from 之后到 to 的路径
	var cur := to
	while cur != from:
		result.push_front(cur)
		cur = parent[cur]
	return result


## 高亮一组格子（kind 取 HL_MOVE / HL_ATTACK；统一走 source 3 程序图集）
func highlight_cells(cells: Array, atlas: Vector2i) -> void:
	for c in cells:
		highlight_layer.set_cell(c, SRC_HIGHLIGHT, atlas)


## 清除全部高亮
func clear_highlights() -> void:
	highlight_layer.clear()


# ---------------- 格子光标（批次①：悬停白框 / 选中黄锚标 / 点击光圈） ----------------

## 悬停光标跟随（传界外格或 CURSOR_OFF 隐藏；同格重复调用不重绘）
func set_cursor_cell(cell: Vector2i) -> void:
	if _cursor_node == null:
		return
	var c := cell if is_in_bounds(cell) else CURSOR_OFF
	if _cursor_node.hover == c:
		return
	_cursor_node.hover = c
	_cursor_node.queue_redraw()


## 行动选中锚标（选中单位锚点格的四角黄标；CURSOR_OFF 清除）
func set_anchor_cell(cell: Vector2i) -> void:
	if _cursor_node == null:
		return
	var c := cell if is_in_bounds(cell) else CURSOR_OFF
	if _cursor_node.anchor == c:
		return
	_cursor_node.anchor = c
	_cursor_node.queue_redraw()


## 点击反馈：落点白色双环扩散（0.3s 后自动释放；连点各自独立互不影响）
func play_click_ripple(cell: Vector2i) -> void:
	if _cursor_node == null or not is_in_bounds(cell):
		return
	var rip := ClickRipple.new(cell_size, grid_to_world(cell))
	add_child(rip)
	var tw := create_tween()
	tw.tween_method(rip.set_progress, 0.0, 1.0, 0.3)
	tw.tween_callback(rip.queue_free)


## 构建 AStarGrid2D：范围、四方向、障碍点标记
func _build_astar() -> void:
	astar.region = Rect2i(0, 0, grid_width, grid_height)
	astar.cell_size = Vector2(1, 1)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	astar.update()
	# 障碍物格子在寻路网格中设为 solid，禁止通行
	for cell in terrains:
		if terrains[cell] == Terrain.OBSTACLE:
			astar.set_point_solid(cell, true)


## 构建 TileSet（Stage 2.5/2.6 结构）：
## source 0~11 = 3 地貌 × 4 高度（type*4 + (h-1)），贴图链：
##   assets/tiles/<type>_<h>.png（如 forest_3.png）→ <type>.png → 程序色块（按高度色阶表着色）
##   逐 source 独立判断可混合；source 12 = 高亮程序图集（移动/攻击/治疗/范围地砖/路径预览）
## 贴图 32×32 在 _add_terrain_source 里最近邻放大到 cell_size，region = tile_size = cell_size
## （像素 nearest 过滤由 project.godot 的 default_texture_filter=0 全局保证）
func _build_tileset() -> void:
	# 注意：_draw_tile 直接用图集坐标绘制，与下方 create_tile 一一对应，不用 col 序号换算
	var hl_img := Image.create(cell_size * 3, cell_size * 4, false, Image.FORMAT_RGBA8)
	_draw_tile(hl_img, Vector2i(0, 1), COLOR_MOVE)
	_draw_tile(hl_img, Vector2i(1, 1), COLOR_ATTACK)
	_draw_tile(hl_img, Vector2i(2, 1), COLOR_HEAL)
	_draw_tile(hl_img, Vector2i(0, 2), COLOR_RANGE_ATK)
	_draw_tile(hl_img, Vector2i(1, 2), COLOR_RANGE_HEAL)
	_draw_path_tile(hl_img, GridBoard.HL_PATH)
	_draw_tile(hl_img, Vector2i(1, 3), COLOR_AOE)
	_draw_tile(hl_img, Vector2i(2, 3), COLOR_ENEMY_WEAK)

	var ts := TileSet.new()
	ts.tile_size = Vector2i(cell_size, cell_size)
	var tex_cache := {}  # path -> Texture2D/null，同一张底图在多高度间复用
	for t: int in [Terrain.PLAIN, Terrain.OBSTACLE, Terrain.FOREST]:
		for h: int in range(1, HEIGHT_COUNT + 1):
			_add_terrain_source(ts, terrain_source_id(t, h), TERRAIN_NAMES[t], t, h, tex_cache)

	# 高亮 source：程序生成图集（3 列 × 4 行，atlas 坐标与常量 HL_* 一一对应）
	var hl_source := TileSetAtlasSource.new()
	hl_source.texture = ImageTexture.create_from_image(hl_img)
	hl_source.texture_region_size = Vector2i(cell_size, cell_size)
	hl_source.create_tile(Vector2i(0, 1))  # 移动高亮
	hl_source.create_tile(Vector2i(1, 1))  # 攻击高亮
	hl_source.create_tile(Vector2i(2, 1))  # 治疗高亮 / aoe 落点
	hl_source.create_tile(Vector2i(0, 2))  # 攻击范围地砖
	hl_source.create_tile(Vector2i(1, 2))  # 治疗范围地砖
	hl_source.create_tile(Vector2i(0, 3))  # 路径预览 / 落位轮廓
	hl_source.create_tile(Vector2i(1, 3))  # aoe 悬停十字波及预览（不可点）
	hl_source.create_tile(Vector2i(2, 3))  # 射程外敌人占格（暗红棕弱高亮，纯展示）
	ts.add_source(hl_source, SRC_HIGHLIGHT)

	terrain_layer = TileMapLayer.new()
	terrain_layer.tile_set = ts
	add_child(terrain_layer)

	highlight_layer = TileMapLayer.new()
	highlight_layer.tile_set = ts
	add_child(highlight_layer)

	# 格子光标层（批次①）：压地形/高亮层之上；CellCursor 内部按 hover/anchor 状态绘制
	_cursor_node = CellCursor.new()
	_cursor_node.cell_size = cell_size
	_cursor_node.z_index = 3
	add_child(_cursor_node)


## 给 TileSet 加一个（地貌,高度）source：
## 贴图链 <type>_<h>.png → <type>.png → 程序色块（高度色阶）；美术基准 32×32，
## 运行时最近邻放大到 cell_size×cell_size（Stage 2.6 实测修复：引擎按 region 原始像素绘制、不做拉伸，
## region 与 tile_size 不一致时地砖只画 32px 留出网格空隙——故 region 统一 cell_size，贴图载入时放大）
func _add_terrain_source(ts: TileSet, src_id: int, name: String, t: int, h: int, cache: Dictionary) -> void:
	var tex: Texture2D = _load_tile_tex(TILES_DIR + name + "_" + str(h) + ".png", cache)
	if tex == null:
		tex = _load_tile_tex(TILES_DIR + name + ".png", cache)
	if tex == null:
		var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
		img.fill(_terrain_color(t, h))
		tex = ImageTexture.create_from_image(img)
	tex = _scale_to_cell(tex)  # 32 → cell_size 最近邻放大（region 与 tile_size 对齐，消除格间空隙）
	var source := TileSetAtlasSource.new()
	source.texture = tex
	source.texture_region_size = Vector2i(cell_size, cell_size)
	source.create_tile(Vector2i(0, 0))
	ts.add_source(source, src_id)


## 把 32×32 贴图最近邻放大到 cell_size×cell_size（缓存按路径+尺寸键）
func _scale_to_cell(tex: Texture2D) -> Texture2D:
	var key := "%s@%d" % [tex.resource_path, cell_size]
	if _scaled_tex_cache.has(key):
		return _scaled_tex_cache[key]
	var img := tex.get_image()
	img.resize(cell_size, cell_size, Image.INTERPOLATE_NEAREST)
	var out := ImageTexture.create_from_image(img)
	_scaled_tex_cache[key] = out
	return out


## 地形贴图加载（带缓存）：FileAccess 探真实文件 + ResourceLoader 查可加载性（含 .import 重映射），
## 不存在返回 null（ResourceLoader.exists 对已加载路径走缓存，单独用会误判，见手册台账 #14）
func _load_tile_tex(path: String, cache: Dictionary) -> Texture2D:
	if cache.has(path):
		return cache[path]
	var tex: Texture2D = null
	if FileAccess.file_exists(path) and ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	cache[path] = tex
	return tex


## 高度色阶取色（h ∈ 1~4，程序色块回退用）
func _terrain_color(t: int, h: int) -> Color:
	var idx := clampi(h, 1, HEIGHT_COUNT) - 1
	match t:
		Terrain.OBSTACLE:
			return COLOR_OBSTACLE_H[idx]
		Terrain.FOREST:
			return COLOR_FOREST_H[idx]
		_:
			return COLOR_PLAIN_H[idx]


## 在图集指定坐标格绘制「描边 + 淡填充」高亮块（at 为图集格子坐标，与 create_tile 一一对应）
## P1 高亮改版：填充 alpha 降到 45%（地形/棋子透过淡填充仍可辨），语义色 3px 粗描边提饱和——
## 格子语义靠颜色认（蓝=移动 红=攻击 绿=治疗 橙=射程 紫=波及），不再用统一暗线网格
func _draw_tile(img: Image, at: Vector2i, color: Color) -> void:
	var ox := at.x * cell_size
	var oy := at.y * cell_size
	var fill := Color(color.r, color.g, color.b, color.a * 0.45)
	img.fill_rect(Rect2i(ox, oy, cell_size, cell_size), fill)
	var border := Color(color.r, color.g, color.b, minf(1.0, color.a * 1.8 + 0.15))
	var line_w := maxi(3, cell_size / 20)
	img.fill_rect(Rect2i(ox, oy, cell_size, line_w), border)
	img.fill_rect(Rect2i(ox, oy + cell_size - line_w, cell_size, line_w), border)
	img.fill_rect(Rect2i(ox, oy, line_w, cell_size), border)
	img.fill_rect(Rect2i(ox + cell_size - line_w, oy, line_w, cell_size), border)


## 路径预览图块（atlas 第 3 行）：深色半透明底 + 白色圆点，铺在 BFS 路径格与落位 footprint 轮廓上
func _draw_path_tile(img: Image, at: Vector2i) -> void:
	var ox := at.x * cell_size
	var oy := at.y * cell_size
	img.fill_rect(Rect2i(ox, oy, cell_size, cell_size), Color(0.08, 0.09, 0.12, 0.55))
	var c := cell_size / 2
	var r := maxi(3, cell_size / 10)
	for y: int in range(-r, r + 1):
		for x: int in range(-r, r + 1):
			if x * x + y * y <= r * r:
				img.set_pixel(ox + c + x, oy + c + y, Color(1.0, 1.0, 1.0, 0.9))


## 把全部地形渲染到地形层（平地缺省铺浅绿；source = 地貌×高度组合 id，atlas 恒 (0,0)）
func _render_terrain() -> void:
	for y in grid_height:
		for x in grid_width:
			var cell := Vector2i(x, y)
			var src := terrain_source_id(int(get_terrain_at(cell)), get_height_at(cell))
			terrain_layer.set_cell(cell, src, Vector2i(0, 0))


# ---------------- 格子光标内部类（批次①） ----------------

## 常驻光标绘制层：白色悬停框（整格描边 + 四角斜标）+ 黄色四角锚标（行动选中单位锚点）
## 纯 _draw 绘制（Node2D），不进 TileSet；hover/anchor 为格子坐标，CURSOR_OFF = 隐藏
class CellCursor:
	extends Node2D

	var cell_size := 64
	var hover := Vector2i(-1, -1)
	var anchor := Vector2i(-1, -1)


	func _draw() -> void:
		if anchor.x >= 0:
			_draw_corner_ticks(anchor, GridBoard.COLOR_ANCHOR, 14, 4, 1)
		if hover.x >= 0 and hover != anchor:
			_draw_hover_box(hover)


	## 悬停框：内缩 3px 的 2px 白描边 + 四角加粗斜标（梦战式 cursor 角标感）
	func _draw_hover_box(cell: Vector2i) -> void:
		var o := Vector2(cell * cell_size)
		var inset := 3.0
		var w := 2.0
		var r := Rect2(o + Vector2(inset, inset), Vector2(cell_size - inset * 2, cell_size - inset * 2))
		draw_rect(r, GridBoard.COLOR_CURSOR, false, w)
		_draw_corner_ticks(cell, GridBoard.COLOR_CURSOR, 10, 3, 1)


	## 四角 L 形斜标：tick=臂长，th=线宽，inset=距格缘内缩
	func _draw_corner_ticks(cell: Vector2i, color: Color, tick: float, th: float, inset: float) -> void:
		var o := Vector2(cell * cell_size)
		var x0 := o.x + inset
		var y0 := o.y + inset
		var x1 := o.x + cell_size - inset
		var y1 := o.y + cell_size - inset
		draw_rect(Rect2(x0, y0, tick, th), color)              # 左上：横
		draw_rect(Rect2(x0, y0, th, tick), color)              # 左上：竖
		draw_rect(Rect2(x1 - tick, y0, tick, th), color)        # 右上：横
		draw_rect(Rect2(x1 - th, y0, th, tick), color)          # 右上：竖
		draw_rect(Rect2(x0, y1 - th, tick, th), color)          # 左下：横
		draw_rect(Rect2(x0, y1 - tick, th, tick), color)        # 左下：竖
		draw_rect(Rect2(x1 - tick, y1 - th, tick, th), color)    # 右下：横
		draw_rect(Rect2(x1 - th, y1 - tick, th, tick), color)    # 右下：竖


## 点击光圈：落点白色双环扩散，set_progress(0→1) 驱动，0.3s 播完由调用方 queue_free
class ClickRipple:
	extends Node2D

	var _cs: int
	var _center: Vector2
	var _t := 0.0

	func _init(cs: int, center: Vector2) -> void:
		_cs = cs
		_center = center
		z_index = 4  # 压光标层之上

	func set_progress(t: float) -> void:
		_t = t
		queue_redraw()

	func _draw() -> void:
		var r := lerpf(6.0, _cs * 0.72, _t)
		var a := lerpf(0.85, 0.0, _t)
		draw_arc(_center, r, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, a), 3.0)
		draw_arc(_center, r * 0.58, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, a * 0.5), 2.0)
