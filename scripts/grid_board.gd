class_name GridBoard
extends Node2D
## 棋盘逻辑（2026-11-01 地块纯逻辑层重构，表现层整体拆除）：
## 地块 = 配置表（data/terrains.json）驱动的纯逻辑属性——
##   pass 通过 / stay 停留 / cross 翻越 / height 高度级（Ⅰ~Ⅳ，高度 ≤ 体型为内置通过规则）
## 表现全部交给关卡美术底图（background 字段）；格子本身只保留：
##   交互高亮层（移动蓝/攻击红等，交互反馈非地块表现）+ CellBadge 信息角标层（高度/特殊地块，可开关）。
## 说明：寻路用带权 Dijkstra（进入格子收消耗，2026-12-05 森林 +1 移动力规则），
## 保证可达格集合与实际路径的单位占位判定一致（astar 已随逻辑化移除）。

# 高度级数（Ⅰ~Ⅳ）
const HEIGHT_COUNT := 4

# 高度级数字（Ⅰ~Ⅳ；展示文本用，角标层用阿拉伯数字绘制保证字体回退可靠）
const HEIGHT_NUMERALS := ["Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ"]

# 格子光标语义色（批次①：天地劫/梦战式棋盘光标——白=悬停，黄=行动选中锚点）
const COLOR_CURSOR := Color(0.95, 0.96, 0.98, 0.90)
const COLOR_ANCHOR := Color(1.00, 0.85, 0.30, 0.95)
const CURSOR_OFF := Vector2i(-1, -1)   # 光标关闭哨兵（界外值）

# 高亮图块在图集中的坐标（图集 3 列 × 4 行，坐标即图集格子位置，绘制与 create_tile 一一对应）
const HL_THREAT := Vector2i(0, 0)      # 暗紫：危险区（全体敌人移动∪攻击威胁并集；手动开关 / 敌人回合自动）
const HL_GUARD := Vector2i(2, 0)       # 琥珀：区间守卫的守卫区间（查看敌人叠加层垫底；与编辑器画布同色系）
const HL_GUARD_FRAME := Vector2i(1, 0) # 琥珀细框：守卫区间叠加层图块（内缩描边 + 极淡底；压蓝/红之上复合显示）
const HL_MOVE := Vector2i(0, 1)        # 半透明蓝：移动范围
const HL_ATTACK := Vector2i(1, 1)      # 半透明红：攻击目标
const HL_HEAL := Vector2i(2, 1)        # 半透明绿：治疗目标 / aoe 落点
const HL_RANGE_ATK := Vector2i(0, 2)   # 饱和橙红：攻击/伤害技范围地砖（两段式选择）
const HL_RANGE_HEAL := Vector2i(1, 2)  # 饱和绿：治疗范围地砖（两段式选择）
const HL_PATH := Vector2i(0, 3)        # 深色底+白点：路径预览 / 落位 footprint 轮廓（Stage 2.6）
const HL_AOE := Vector2i(1, 3)         # 半透明紫：aoe 悬停十字波及预览（不可点，区别于红色合法目标）
const HL_ENEMY_WEAK := Vector2i(2, 3)  # 暗红棕：射程外敌人占格（"有敌人但打不到/不能选"，纯展示）

const COLOR_MOVE := Color(0.30, 0.55, 1.00, 0.40)        # 移动高亮：半透明蓝
const COLOR_ATTACK := Color(1.00, 0.30, 0.30, 0.40)      # 攻击高亮：半透明红
const COLOR_HEAL := Color(0.30, 0.90, 0.40, 0.45)        # 治疗高亮：半透明绿
const COLOR_RANGE_ATK := Color(0.95, 0.42, 0.22, 0.45)   # 攻击范围地砖：饱和橙红
const COLOR_RANGE_HEAL := Color(0.30, 0.85, 0.45, 0.40)  # 治疗范围地砖：饱和绿
const COLOR_AOE := Color(0.72, 0.38, 0.92, 0.45)         # aoe 悬停十字波及预览：半透明紫（不可点）
const COLOR_ENEMY_WEAK := Color(0.55, 0.20, 0.20, 0.35)  # 射程外敌人占格：暗红棕（纯展示，描边同高亮语义色）
const COLOR_THREAT := Color(0.58, 0.24, 0.62, 0.34)      # 危险区：暗紫（移动∪攻击威胁并集；区别于 aoe 亮紫）
const COLOR_GUARD := Color(1.00, 0.75, 0.40, 0.30)         # 守卫区间：琥珀（查看敌人叠加层；与编辑器画布同色系）
const COLOR_HEAL_MARK := Color(0.35, 0.95, 0.45)         # 可点目标锁定角标（治疗模式）：亮绿，同治疗语义

# 高亮程序图集在 TileSet 中的 source id（地块纯逻辑化后图集只剩这一个 source）
const SRC_HIGHLIGHT := 12

# 地块配置表（data/terrains.json）：地貌 id -> {pass, stay, cross, defense_bonus?, badge?}
const TERRAINS_TABLE_PATH := "res://data/terrains.json"
const DEFAULT_TERRAIN := "plain"

# 角标样式：terrains.json "badge" 字段 -> 形状/颜色（未知 key 回退圆点；无 badge 字段不画）
const BADGE_DEFS := {
	"forest": {"color": Color(0.52, 0.70, 0.52), "shape": "shield"},
	"obstacle": {"color": Color(0.42, 0.42, 0.46), "shape": "rock"},
	"cliff": {"color": Color(0.58, 0.48, 0.36), "shape": "cliff"},
}
const BADGE_FALLBACK := {"color": Color(0.60, 0.60, 0.62), "shape": "dot"}
# 高度角标颜色（Ⅱ~Ⅳ，沿用原高度色阶语义：绿→橙→深岩灰）
const BADGE_HEIGHT_COLORS: Array[Color] = [
	Color(0.62, 0.78, 0.47),
	Color(0.78, 0.70, 0.36),
	Color(0.45, 0.44, 0.42),
]

# 地貌配置表静态缓存（GridBoard 自加载：编辑器纯数据模式/测试无 CatalogDB 也可用）
static var _terrain_table: Dictionary = {}
static var _terrain_table_loaded := false


## 加载 data/terrains.json（静态缓存，只载一次；缺文件/解析失败回退空表——查询侧均有默认值兜底）
static func _load_terrain_table() -> void:
	if _terrain_table_loaded:
		return
	_terrain_table_loaded = true
	if not FileAccess.file_exists(TERRAINS_TABLE_PATH):
		push_warning("地块配置表缺失: " + TERRAINS_TABLE_PATH)
		return
	var f := FileAccess.open(TERRAINS_TABLE_PATH, FileAccess.READ)
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("地块配置表解析失败: " + TERRAINS_TABLE_PATH)
		return
	_terrain_table = data


## 地貌 id 的配置条目（未知 id 回退 plain 并告警，保证旧关卡/坏数据不崩）
static func terrain_entry(tid: String) -> Dictionary:
	_load_terrain_table()
	if not _terrain_table.has(tid):
		if tid != DEFAULT_TERRAIN:
			push_warning("未知地貌类型 %s，已按 %s 处理" % [tid, DEFAULT_TERRAIN])
		return _terrain_table.get(DEFAULT_TERRAIN, {})
	return _terrain_table[tid]


var grid_width := 12
var grid_height := 10
var cell_size := 64

var terrains: Dictionary = {}       # Vector2i -> 地貌 id（String，terrains.json key）
var heights: Dictionary = {}        # Vector2i -> int(2~4)，只记录高于Ⅰ级的格
var overrides: Dictionary = {}      # Vector2i -> {pass?, stay?, cross?} 格级属性覆盖（关卡 JSON 对象形式）

var highlight_layer: TileMapLayer   # 范围高亮层（交互反馈；绘制在底图之上）
var guard_layer: TileMapLayer       # 守卫区间叠加层（2026-12-01：琥珀内缩细框，压高亮/格线之上、角标之下，
									# 与移动蓝/攻击红复合显示——同层 set_cell 整格替换会互遮，独立层才叠得上）
var badges_visible := true          # 信息角标层开关（GM/热键切换；截图可关，画面=纯净美术地图）
var grid_lines_visible := true      # 地图格线层开关（F7 切换；与角标独立，纯装饰）
var _badge_node: CellBadge = null   # 信息角标层（高度级 + 特殊地块角标，_build_tileset 挂载）
var _support_node: SupportPointMarks = null  # 支援点机关角标层（2026-11-28 拍板③：辎重部署落脚点常驻标记，_build_tileset 挂载）
var _capture_node: CapturePointMarks = null  # 占领点角标层（2026-11-29 辎重表现批次：辎重产出点三态常驻标记，_build_tileset 挂载）
var _point_structures_node: PointStructures = null  # 辎重点营帐装饰层（2026-11-30：支援点+占领点格常驻营帐贴图，load_from_data 底图后挂载）
var _grid_lines_node: GridLines = null  # 地图格线层（格子边线，_build_tileset 挂载）
var _cursor_node: CellCursor = null # 格子光标层（批次①：点击白框 + 选中黄锚标，_build_tileset 挂载）
var _attack_marks_node: AttackableMarks = null  # 可攻击标记层（2026-11-15：敌方占格锁定角标动画，_build_tileset 挂载）
var _bg_sprite: Sprite2D = null     # 关卡美术底图（background 字段；等比 contain 居中，铺高亮层之下）
var hd2d: HD2DService = null        # HD2D 光照装配器（main.gd 注入，M1 只接底图一处）
var _backdrop_node: MapBackdrop = null  # 地图外空场衬底（2026-11-15：全屏/大视口下地图外不露黑底）


## 根据关卡 JSON 字典初始化棋盘
## terrains 值两种形式（格级覆盖见 _parse_cell_terrain）：
##   字符串 "forest"（=Ⅰ级）或 "forest#3"（Ⅲ级）：# 后 1~4，非法值防御按 Ⅰ 级并告警
##   对象 {"terrain": "forest", "height": 3, "pass": false, "cross": true}：对象内键均可缺省
func setup(data: Dictionary) -> void:
	grid_width = int(data.get("grid_width", 12))
	grid_height = int(data.get("grid_height", 10))
	cell_size = int(data.get("cell_size", 64))

	# 解析地形（越界 key 忽略）：字符串/对象两种形式统一进 _parse_cell_terrain
	for key in data.get("terrains", {}):
		var parts := String(key).split(",")
		if parts.size() != 2:
			continue
		var cell := Vector2i(parts[0].to_int(), parts[1].to_int())
		if not is_in_bounds(cell):
			push_warning("地形坐标越界，已忽略: %s" % key)
			continue
		_parse_cell_terrain(cell, data["terrains"][key])

	_build_tileset()
	# 地图外空场衬底（2026-11-15）：全屏/最大化/拖窗沿后视口可大于地图（缩放有 ZOOM_MAX 上限），
	# 相机软边距也允许拖出地图——地图外区域由本层承接（面板底色同系暗地面），不再露视口黑底
	if _backdrop_node != null:
		_backdrop_node.queue_free()
	_backdrop_node = MapBackdrop.new()
	_backdrop_node.board = self
	_backdrop_node.z_index = -2  # 压关卡美术底图（-1）之下
	add_child(_backdrop_node)
	_setup_background(data.get("background", ""))
	# 辎重点营帐装饰层（2026-11-30 拍板：支援点+占领点两种点都立帐，宽约 1.2 格）：营帐 = 点的实体身份，
	# 状态语义仍由军旗/双环角标表达。z=-1 与关卡底图同层、挂载序在底图之后 → 压底图、让高亮(0)/单位/角标(2)
	_point_structures_node = PointStructures.new()
	_point_structures_node.cell_size = cell_size
	_point_structures_node.z_index = -1
	add_child(_point_structures_node)
	if _badge_node != null:
		_badge_node.queue_redraw()


## 解析单格地形值（字符串 "forest#3" / 对象覆盖两种形式共用；行为见 setup 注释）
func _parse_cell_terrain(cell: Vector2i, raw: Variant) -> void:
	if typeof(raw) == TYPE_DICTIONARY:
		var tid := str(raw.get("terrain", DEFAULT_TERRAIN))
		terrains[cell] = tid
		var oh := clampi(int(raw.get("height", 1)), 1, HEIGHT_COUNT)
		if oh > 1:
			heights[cell] = oh
		var ov := {}
		for k: String in ["pass", "stay", "cross"]:
			if raw.has(k):
				ov[k] = bool(raw[k])
		if not ov.is_empty():
			overrides[cell] = ov
		return
	var raw_s := str(raw)
	var type_str := raw_s
	var h := 1
	var hash_i := raw_s.find("#")
	if hash_i >= 0:
		type_str = raw_s.substr(0, hash_i)
		h = raw_s.substr(hash_i + 1).to_int()
		if h < 1 or h > HEIGHT_COUNT:
			push_warning("地形高度非法（%s），已按 Ⅰ 级处理: %d,%d" % [raw_s, cell.x, cell.y])
			h = 1
	terrains[cell] = type_str
	if h > 1:
		heights[cell] = h


## 编辑器工具用（关卡配置插件 3A-2）：纯数据装载，不构建 TileMap/渲染。
## 只填数据成员，供 is_in_bounds / can_pass / can_stay / get_flags 等纯数据查询——
## 关卡编辑器的出生校验因此与运行时 Rules.birth_valid 走同一行真身代码（杜绝双实现漂移）。
## 用法：不 add_child，仅作数据容器（无 _ready 副作用）。
func load_data_only(w: int, h: int, terrain_serial: Dictionary) -> void:
	grid_width = maxi(1, w)
	grid_height = maxi(1, h)
	terrains = {}
	heights = {}
	overrides = {}
	for key: String in terrain_serial:
		var parts := key.split(",")
		if parts.size() != 2:
			continue
		var cell := Vector2i(parts[0].to_int(), parts[1].to_int())
		if not is_in_bounds(cell):
			continue
		_parse_cell_terrain(cell, terrain_serial[key])


## 格子是否在棋盘范围内
func is_in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_width and cell.y < grid_height


## 世界坐标 -> 格子坐标
func world_to_grid(pos: Vector2) -> Vector2i:
	return Vector2i((pos / cell_size).floor())


## 格子坐标 -> 格子中心的世界坐标
func grid_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * cell_size + cell_size / 2.0, cell.y * cell_size + cell_size / 2.0)


## 查询某格地貌 id（缺省 plain）
func get_terrain_at(cell: Vector2i) -> String:
	return str(terrains.get(cell, DEFAULT_TERRAIN))


## 查询某格地貌高度（Ⅰ~Ⅳ，缺省 Ⅰ）
func get_height_at(cell: Vector2i) -> int:
	return int(heights.get(cell, 1))


## 格子的逻辑属性全集（配置表 + 格级覆盖合并）：
## {terrain: String, pass: bool, stay: bool, cross: bool, height: int}
## pass 通过 / stay 停留 / cross 翻越（翻越预留：仅具备翻越能力的单位可通过，当前无单位具备）/ height 高度级
func get_flags(cell: Vector2i) -> Dictionary:
	var tid := get_terrain_at(cell)
	var entry := terrain_entry(tid)
	var f := {
		"terrain": tid,
		"pass": bool(entry.get("pass", true)),
		"stay": bool(entry.get("stay", true)),
		"cross": bool(entry.get("cross", true)),
		"height": get_height_at(cell),
	}
	if overrides.has(cell):
		for k: String in ["pass", "stay", "cross"]:
			if overrides[cell].has(k):
				f[k] = overrides[cell][k]
	return f


## 查配置表地貌属性（defense_bonus / badge / move_cost / 自定义键）：
## 格 -> 地貌 id -> terrains.json 条目 -> key，缺省返回 default
func get_terrain_prop(cell: Vector2i, key: String, default: Variant = null) -> Variant:
	return terrain_entry(get_terrain_at(cell)).get(key, default)


## 进入某格的移动力消耗（data/terrains.json "move_cost" 字段，缺省 1）。
## 标准口径：消耗计在"进入"格子上——落在森林上也收 2 点，连续穿林逐格累加（2026-12-05 森林规则）
func enter_cost(cell: Vector2i) -> int:
	return int(get_terrain_prop(cell, "move_cost", 1))


# ---- Dijkstra 最小堆（_bfs_passable_visited / find_path / bfs_distance_field 共用）----
# 元素为 [消耗:int, 格:Vector2i]（Vector2i 自身不可比，同耗按插入序取，不影响正确性）；
# 惰性删除：更短路径发现后重复入堆，弹出时 d > 当前最优即丢弃。棋盘 ≤40×40，开销可忽略。

static func _heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var i := heap.size() - 1
	while i > 0:
		var p := (i - 1) >> 1   # GDScript 4 的 / 恒返回 float，索引用位运算除 2
		if int(heap[p][0]) <= int(item[0]):
			break
		heap[i] = heap[p]
		i = p
	heap[i] = item


static func _heap_pop(heap: Array) -> Array:
	var top: Array = heap[0]
	var last: Array = heap.pop_back()
	if not heap.is_empty():
		var i := 0
		var n := heap.size()
		while true:
			var l := i * 2 + 1
			var r := l + 1
			var m := -1
			# 下滤基准 = last（不是堆[当前]——子格上移后洞位的值已被覆盖）：
			# 持续把"小于 last 的最小孩子"上移，洞下沉到叶子/双子均 ≥ last 处，last 落洞
			if l < n and int(heap[l][0]) < int(last[0]):
				m = l
			if r < n and int(heap[r][0]) < int(last[0]) \
					and (m < 0 or int(heap[r][0]) < int(heap[m][0])):
				m = r
			if m < 0:
				break
			heap[i] = heap[m]
			i = m
		heap[i] = last
	return top


## 单位所在格的地貌防御加成（data/terrains.json defense_bonus 字段，缺省 0）
## 体型限制（大单位免疫正向加成）由调用方按结算层规则处理，本函数只做"格 -> 表"查询
func terrain_defense(u: Unit) -> int:
	return int(get_terrain_prop(u.anchor_cell(), "defense_bonus", 0))


## 单位能否通过某格（穿越判定）：
## 配置表 pass=true 且 高度 ≤ 体型（内置规则：1×1 仅Ⅰ级、2×2 到Ⅱ、3×3 到Ⅲ，Ⅳ 级天然谁也上不去）；
## pass=false 时仅当格子 cross=true 且单位具备翻越能力（unit_can_cross，预留接口）时可通过。
## 与旧 is_passable 语义完全对齐（旧"非 obstacle ∧ 高度≤体型"= 表中 obstacle pass=false 的特例）
func can_pass(cell: Vector2i, unit_size: int, unit_can_cross := false) -> bool:
	if not is_in_bounds(cell):
		return false
	var f := get_flags(cell)
	if not bool(f["pass"]):
		return bool(f["cross"]) and unit_can_cross
	return int(f["height"]) <= unit_size


## 单位能否在某格停留（落点判定）：先满足通过，再要求配置表 stay=true
func can_stay(cell: Vector2i, unit_size: int, unit_can_cross := false) -> bool:
	return can_pass(cell, unit_size, unit_can_cross) and bool(get_flags(cell)["stay"])


## 序列化 terrains（供存档）：
## 普通格输出 "type"（Ⅰ级）或 "type#h"（Ⅱ级以上）；有格级覆盖的格输出对象形式（roundtrip 无损）
func serialize_terrains() -> Dictionary:
	var result := {}
	var cells := {}
	for c: Vector2i in terrains:
		cells[c] = true
	for c: Vector2i in heights:
		cells[c] = true  # 只设高度未设地貌的格也保留（防御，正常解析不会出現）
	for cell: Vector2i in cells:
		var tid := get_terrain_at(cell)
		var h := get_height_at(cell)
		if overrides.has(cell):
			var obj: Dictionary = {"terrain": tid}
			if h > 1:
				obj["height"] = h
			for k: String in ["pass", "stay", "cross"]:
				if overrides[cell].has(k):
					obj[k] = overrides[cell][k]
			result["%d,%d" % [cell.x, cell.y]] = obj
		else:
			result["%d,%d" % [cell.x, cell.y]] = tid if h <= 1 else "%s#%d" % [tid, h]
	return result


## 支援点机关角标数据注入（2026-11-28 拍板③）：entries = [{"cell": Vector2i, "used": bool}]，
## 由 main._refresh_support_point_marks 在开局/部署成功/回合边界三处调用；空表 = 全清
##（无 supply 段关卡恒空表）。角标是玩法语义（落脚点）而非纯信息，不随 set_badges_visible 隐藏
func set_support_points(entries: Array) -> void:
	if _support_node != null:
		_support_node.set_entries(entries)
	_sync_point_structures()  # 营帐装饰层随角标并集并联刷新（2026-11-30）


## 支援点闪烁注入（2026-12-05 辎重交互优化）：增援/复阵落点选择期间，合法支援点军旗
## 呼吸闪烁提示；退出选择态（取消/落子/回合切换）传空表停止。纯表现层，不进数据。
func set_support_point_pulse(cells: Array) -> void:
	if _support_node != null:
		_support_node.set_pulse(cells)


## 占领点角标数据注入（2026-11-29 辎重表现批次）：entries = [{"cell": Vector2i,
## "state": "free"（无人灰）/"ours"（我方蓝）/"foe"（敌方站上或争夺红）}]，
## 由 main._refresh_capture_point_marks 在开局/行动收尾/回合边界等占位格局变化处调用；空表 = 全清。
## 玩法语义层（同支援点角标口径），不随 set_badges_visible 隐藏
func set_capture_points(entries: Array) -> void:
	if _capture_node != null:
		_capture_node.set_entries(entries)
	_sync_point_structures()  # 营帐装饰层随角标并集并联刷新（2026-11-30）


## 辎重点营帐装饰层同步（2026-11-30）：支援点军旗 + 占领点双环两处角标注入时并联刷新——
## 取两角标层 cell 并集去重（一格同时是支援点+占领点/转化点同格时只立一座营帐）；
## 任一角标层或装饰层未就绪（编辑器纯数据装载不走 _build_tileset）则跳过
func _sync_point_structures() -> void:
	if _point_structures_node == null or _support_node == null or _capture_node == null:
		return
	var cells := {}
	for e: Dictionary in _support_node.entries:
		cells[e.get("cell", Vector2i(-1, -1))] = true
	for e: Dictionary in _capture_node.entries:
		cells[e.get("cell", Vector2i(-1, -1))] = true
	cells.erase(Vector2i(-1, -1))
	_point_structures_node.set_cells(cells.keys())


## 信息角标层开关（GM 面板/热键调用）：关闭后画面 = 纯净美术底图 + 交互高亮
func set_badges_visible(v: bool) -> void:
	badges_visible = v
	if _badge_node != null:
		_badge_node.visible = v


## 地图格线层开关（F7 热键调用）：与角标层独立，仅控制格子边线的显隐
func set_grid_lines_visible(v: bool) -> void:
	grid_lines_visible = v
	if _grid_lines_node != null:
		_grid_lines_node.visible = v


# ---------------- 寻路（BFS） ----------------

## 整 footprint 可进入性（穿越判定）：每个占用格 可通过 ∧ 不在 blocked
func _footprint_enterable(anchor: Vector2i, unit_size: int, blocked: Dictionary, unit_can_cross := false) -> bool:
	for dy: int in range(unit_size):
		for dx: int in range(unit_size):
			var c := Vector2i(anchor.x + dx, anchor.y + dy)
			if not can_pass(c, unit_size, unit_can_cross) or blocked.has(c):
				return false
	return true


## 整 footprint 是否压到 blocked 中任意格（落点占位校验用）
func _footprint_blocked(anchor: Vector2i, unit_size: int, blocked: Dictionary) -> bool:
	for dy: int in range(unit_size):
		for dx: int in range(unit_size):
			if blocked.has(Vector2i(anchor.x + dx, anchor.y + dy)):
				return true
	return false


## 整 footprint 可停留性（落点判定）：每个占用格 可停留 ∧ 不在 blocked
func _footprint_stayable(anchor: Vector2i, unit_size: int, blocked: Dictionary, unit_can_cross := false) -> bool:
	for dy: int in range(unit_size):
		for dx: int in range(unit_size):
			var c := Vector2i(anchor.x + dx, anchor.y + dy)
			if not can_stay(c, unit_size, unit_can_cross) or blocked.has(c):
				return false
	return true


## 移动消耗行走表统一出口（2026-10-29 与 ai_controller.bfs_distances 合并，两处同一实现；
## 2026-12-05 起为加权消耗，非步数）：
## 返回 可落点锚点 -> 消耗（含起点 = 0；穿林路径值更高，口径 = 进入格 move_cost 累加）。
## 穿越校验/落点语义与 get_reachable 完全一致：
## 锚点可进入 ⟺ 整个 footprint 格全部"可通过 ∧ 不在 path_blocked"；
## 可落点额外要求整 footprint 可停留且不压 land_blocked 中任何格（友军格可穿越、不可停靠）
func bfs_landing_map(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, land_blocked: Dictionary, unit_can_cross := false) -> Dictionary:
	var visited := _bfs_passable_visited(from, move_points, unit_size, path_blocked, unit_can_cross)
	var dist := {}
	for c: Vector2i in visited:
		if not _footprint_blocked(c, unit_size, land_blocked) \
				and _footprint_stayable(c, unit_size, {}, unit_can_cross):
			dist[c] = visited[c]  # 整 footprint 可停留且无占位才记入落点候选
	return dist


## move 步内"可穿越区域"（含起点 = 0）：整 footprint 可通过 path_blocked 即入集——友军占位格
## 可穿越，故其格在集内但不可停靠（不进 bfs_landing_map 落点集）。选中态蓝区补格用：
## 移动区域内的友军占格补成蓝色，避免红色攻击延伸格铺到友军脚下造成"可攻击友军"的误读
func bfs_passable_map(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, unit_can_cross := false) -> Dictionary:
	return _bfs_passable_visited(from, move_points, unit_size, path_blocked, unit_can_cross)


## Dijkstra 遍历本体（bfs_landing_map / bfs_passable_map 共用同一实现，口径唯一）：
## 返回全部访问格 -> 消耗（含起点 = 0），不施加落点占位约束（落点过滤由调用方按 visited 筛）。
## 2026-12-05 起加权：进入 nxt 收 enter_cost(nxt)（森林 2，其余 1），"经过/落在森林上"均逐格累加
func _bfs_passable_visited(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, unit_can_cross := false) -> Dictionary:
	var visited := {from: 0}   # Dijkstra 最优消耗表（含可穿越的友军格，仅用于扩展前沿）
	var heap: Array = [[0, from]]
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not heap.is_empty():
		var item: Array = _heap_pop(heap)
		var cur: Vector2i = item[1]
		var d: int = item[0]
		if d > int(visited[cur]):
			continue  # 堆内陈旧条目（此后发现过更短路径），丢弃
		if d >= move_points:
			continue
		for dir: Vector2i in dirs:
			var nxt: Vector2i = cur + dir
			if not _footprint_enterable(nxt, unit_size, path_blocked, unit_can_cross):
				continue
			var nd: int = d + enter_cost(nxt)
			if nd > move_points:
				continue  # 超出预算的格不入集（消耗恒正，此后不可能更优）
			if visited.has(nxt) and int(visited[nxt]) <= nd:
				continue
			visited[nxt] = nd
			_heap_push(heap, [nd, nxt])  # 友军占位格可穿越，照常扩展前沿
	return visited


## 计算移动范围：返回可落点的锚点集合 Vector2i -> true（不含起点）
## 口径与 bfs_landing_map 完全一致（本函数即其布尔化包装：值为 true、剔除起点；加权消耗同口径）
## 双占位集语义（main.gd 提供）：path_blocked=敌方占格（穿越禁止）、land_blocked=全部单位占格（仅禁落点）
## → 友军可穿越但不可停靠；selected 自己的占格由调用方排除在两个集合之外
func get_reachable(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, land_blocked: Dictionary, unit_can_cross := false) -> Dictionary:
	var result := {}
	for c: Vector2i in bfs_landing_map(from, move_points, unit_size, path_blocked, land_blocked, unit_can_cross):
		if c != from:
			result[c] = true
	return result


## 多源 Dijkstra 消耗场（2026-11-01 AI 追击寻路用；2026-12-05 起加权，替代原 BFS 步数场）：
## 返回 格 -> 距 sources 任意格的纯地形最短消耗（sources 各格 = 0，四邻扩张；森林等 move_cost≠1 地貌加权）。
## 只看地形可通过性（can_pass，单位体型决定高度规则），**无视单位占位**——
## 用作"向目标逼近"的引导场：与 bfs_landing_map（本回合可达集，含占位约束）配合，
## 在可达集中取场距最小者即为沿真最短路尽量推进，不会被曼哈顿贪心卡死在必经绕路的口袋
## （Map1001 验证：敌人在仅容绕行的障碍迷宫里原地不动、永不接敌的问题）。
## 每回合每敌人一次全图 Dijkstra（≤40×40），成本可忽略。
func bfs_distance_field(sources: Array, unit_size: int, unit_can_cross := false) -> Dictionary:
	var dist := {}
	var heap: Array = []
	for s: Variant in sources:
		var c: Vector2i = s
		if not dist.has(c):
			dist[c] = 0
			heap.append([0, c])
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not heap.is_empty():
		var item: Array = _heap_pop(heap)
		var cur: Vector2i = item[1]
		var d: int = item[0]
		if d > int(dist[cur]):
			continue  # 陈旧条目
		for dir: Vector2i in dirs:
			var nxt: Vector2i = cur + dir
			if not can_pass(nxt, unit_size, unit_can_cross):
				continue
			var nd: int = d + enter_cost(nxt)  # 与移动 Dijkstra 同权值（AI 引导不低估穿林代价）
			if dist.has(nxt) and int(dist[nxt]) <= nd:
				continue
			dist[nxt] = nd
			_heap_push(heap, [nd, nxt])
	return dist


## Dijkstra 寻路：返回从 from 到 to 的锚点序列（不含起点，含终点）；不可达返回空数组
## 每步做整 footprint 穿越校验（可通过 ∧ 不在 path_blocked）；path_blocked 语义同 get_reachable
## 权值与 _bfs_passable_visited 同一 enter_cost 口径，保证"可达格集合"与"实际路径"消耗严格一致
## 方案取舍：不用 AStarGrid2D（单位从未标记进寻路网格，路径会穿过单位）。棋盘最大约 40×40 完全够用。
func find_path(from: Vector2i, to: Vector2i, unit_size: int, path_blocked: Dictionary, unit_can_cross := false) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	# 防御：起点/终点越界、终点整 footprint 不可进入（属性/高度不允许或压敌方占格）时返回空路径
	if not is_in_bounds(from) or not is_in_bounds(to):
		return result
	if not _footprint_enterable(to, unit_size, path_blocked, unit_can_cross):
		return result
	var parent := {from: Vector2i(-1, -1)}  # Vector2i -> 父格，用于回溯路径
	var cost := {from: 0}                    # Vector2i -> 当前最优消耗（Dijkstra 松弛表）
	var heap: Array = [[0, from]]
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not heap.is_empty():
		var item: Array = _heap_pop(heap)
		var cur: Vector2i = item[1]
		var d: int = item[0]
		if cur == to:
			break
		if d > int(cost[cur]):
			continue  # 陈旧条目
		for dir: Vector2i in dirs:
			var nxt: Vector2i = cur + dir
			if not _footprint_enterable(nxt, unit_size, path_blocked, unit_can_cross):
				continue
			var nd: int = d + enter_cost(nxt)
			if cost.has(nxt) and int(cost[nxt]) <= nd:
				continue
			cost[nxt] = nd
			parent[nxt] = cur
			_heap_push(heap, [nd, nxt])
	if not parent.has(to):
		return result  # 终点不可达
	# 回溯父节点链并反转，得到从 from 之后到 to 的路径
	var cur := to
	while cur != from:
		result.push_front(cur)
		cur = parent[cur]
	return result


## 高亮一组格子（atlas 取 HL_*；统一走高亮程序图集 source）
func highlight_cells(cells: Array, atlas: Vector2i) -> void:
	for c in cells:
		highlight_layer.set_cell(c, SRC_HIGHLIGHT, atlas)


## 守卫区间叠加层铺格（HL_GUARD_FRAME 内缩细框图块；独立层压高亮层之上，与蓝/红复合显示）。
## 生命周期由 main 的查看敌人状态管理：进入/重绘前自清自铺，退出时 clear_guard
func highlight_guard_cells(cells: Array) -> void:
	for c in cells:
		guard_layer.set_cell(c, SRC_HIGHLIGHT, HL_GUARD_FRAME)


## 清空守卫区间叠加层（幂等）
func clear_guard() -> void:
	guard_layer.clear()


## 清除全部高亮
func clear_highlights() -> void:
	highlight_layer.clear()


## 可点目标标记层格集同步（2026-11-15）：格集整体替换，空集即隐藏并停动画（零开销）。
## 本层独立于 highlight_layer——悬停重绘 clear_highlights 不影响，无需随悬停补回；
## 格集由 main 在 attackable 变更时传入（伤害/普攻 = 敌方，治疗/换位 = 友军，均应有锁定反馈）；
## col 随模式语义（治疗绿 / 攻击红），角标呼吸与脉冲环共用同一颜色
func set_attackable_marks(cells: Array, col := Color(1.00, 0.34, 0.30)) -> void:
	if _attack_marks_node == null:
		return
	_attack_marks_node.set_cells(cells, col)


# ---------------- 格子光标（批次①：点击白框 / 选中黄锚标 / 点击光圈） ----------------

## 白框停放格（传界外格或 CURSOR_OFF 隐藏；同格重复调用不重绘）。
## 仅由 main 点击出口驱动（悬停不触发），语义 = "最近一次点选的格子/单位"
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


## 构建高亮图集 TileSet（地块纯逻辑化后只剩高亮程序图集一个 source）：
## 高亮 source = 程序生成图集（3 列 × 4 行，atlas 坐标与常量 HL_* 一一对应）
## 同步挂载：高亮层 / 地图格线层 / 信息角标层 / 格子光标层（层间 z：底图 -1 < 高亮 0 < 格线 1 < 角标 2 < 光标 3 < 光圈 4；
## 辎重点营帐装饰层与底图同 -1、load_from_data 内挂载序在底图之后 → 底图之上、高亮之下）
func _build_tileset() -> void:
	# 注意：_draw_tile 直接用图集坐标绘制，与下方 create_tile 一一对应，不用 col 序号换算
	var hl_img := Image.create(cell_size * 3, cell_size * 4, false, Image.FORMAT_RGBA8)
	_draw_tile(hl_img, GridBoard.HL_THREAT, COLOR_THREAT)
	_draw_tile(hl_img, GridBoard.HL_GUARD, COLOR_GUARD)
	_draw_guard_frame_tile(hl_img, GridBoard.HL_GUARD_FRAME, COLOR_GUARD)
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
	# 高亮 source：程序生成图集（3 列 × 4 行，atlas 坐标与常量 HL_* 一一对应）
	var hl_source := TileSetAtlasSource.new()
	hl_source.texture = ImageTexture.create_from_image(hl_img)
	hl_source.texture_region_size = Vector2i(cell_size, cell_size)
	hl_source.create_tile(GridBoard.HL_THREAT)  # 危险区（全体敌人威胁并集）
	hl_source.create_tile(GridBoard.HL_GUARD)  # 守卫区间（查看敌人叠加层）
	hl_source.create_tile(GridBoard.HL_GUARD_FRAME)  # 守卫区间叠加层细框（复合显示）
	hl_source.create_tile(Vector2i(0, 1))  # 移动高亮
	hl_source.create_tile(Vector2i(1, 1))  # 攻击高亮
	hl_source.create_tile(Vector2i(2, 1))  # 治疗高亮 / aoe 落点
	hl_source.create_tile(Vector2i(0, 2))  # 攻击范围地砖
	hl_source.create_tile(Vector2i(1, 2))  # 治疗范围地砖
	hl_source.create_tile(Vector2i(0, 3))  # 路径预览 / 落位轮廓
	hl_source.create_tile(Vector2i(1, 3))  # aoe 悬停十字波及预览（不可点）
	hl_source.create_tile(Vector2i(2, 3))  # 射程外敌人占格（暗红棕弱高亮，纯展示）
	ts.add_source(hl_source, SRC_HIGHLIGHT)

	highlight_layer = TileMapLayer.new()
	highlight_layer.tile_set = ts
	add_child(highlight_layer)

	# 信息角标层（2026-11-01 地块逻辑化）：高度 ≥ Ⅱ 的格画左上角级别角标，
	# 配置表 badge 字段的地貌画右上角符号角标；开关见 set_badges_visible
	_badge_node = CellBadge.new()
	_badge_node.cell_size = cell_size
	_badge_node.board = self
	_badge_node.z_index = 2
	_badge_node.visible = badges_visible
	add_child(_badge_node)

	# 支援点机关角标层（2026-11-28 拍板③）：辎重增援/复阵落脚点的常驻标记（左下角军旗角标），
	# 可用 = 蓝 / 本回合已部署 = 暗灰；数据由 main.set_support_points 经 _refresh_support_point_marks 注入
	_support_node = SupportPointMarks.new()
	_support_node.cell_size = cell_size
	_support_node.z_index = 2
	add_child(_support_node)

	# 占领点角标层（2026-11-29 辎重表现批次）：辎重产出点常驻标记（右下角双环板，与支援点军旗左下错位），
	# 我方控制 = 蓝 / 敌方站上（含争夺）= 红 / 无人 = 灰；数据由 main.set_capture_points 注入
	_capture_node = CapturePointMarks.new()
	_capture_node.cell_size = cell_size
	_capture_node.z_index = 2
	add_child(_capture_node)

	# 地图格线层：整盘格子边线（细半透明深线，纯装饰；开关见 set_grid_lines_visible）
	_grid_lines_node = GridLines.new()
	_grid_lines_node.board = self
	_grid_lines_node.z_index = 1
	_grid_lines_node.visible = grid_lines_visible
	add_child(_grid_lines_node)

	# 守卫区间叠加层（2026-12-01）：琥珀内缩细框压格线层之上（同 z 后挂者居上）、角标层之下；
	# 与 highlight_layer 分离——同层 set_cell 整格替换，蓝/红会顶掉琥珀，独立层才能实现复合显示
	guard_layer = TileMapLayer.new()
	guard_layer.tile_set = ts
	guard_layer.z_index = 1
	add_child(guard_layer)

	# 格子光标层（批次①）：压高亮/角标层之上；CellCursor 内部按 hover/anchor 状态绘制
	_cursor_node = CellCursor.new()
	_cursor_node.cell_size = cell_size
	_cursor_node.z_index = 3
	add_child(_cursor_node)

	# 可攻击标记层（2026-11-15）：敌方占格锁定角标动画，z 与光标层同级（后加入者居上）、压单位实体之上
	_attack_marks_node = AttackableMarks.new()
	_attack_marks_node.cell_size = cell_size
	_attack_marks_node.z_index = 3
	add_child(_attack_marks_node)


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


## 守卫区间叠加层图块（HL_GUARD_FRAME）：内缩细金框 + 极淡琥珀底。
## 与 _draw_tile 的整格粗框不同——框向内缩、线更细、底近透明：压在蓝/红高亮之上时
## 框内颜色仍透出（复合显示），金框只承担"守卫区间边界"语义，不与移动/攻击信息抢视觉
func _draw_guard_frame_tile(img: Image, at: Vector2i, color: Color) -> void:
	var ox := at.x * cell_size
	var oy := at.y * cell_size
	# 极淡底（约 8%）：区间未重叠处仍能读出范围，重叠处不遮挡蓝/红色相
	img.fill_rect(Rect2i(ox, oy, cell_size, cell_size), Color(color.r, color.g, color.b, 0.08))
	var border := Color(color.r, color.g, color.b, 0.95)
	var inset := maxi(2, int(cell_size * 0.16))   # 内缩量：框与格缘留白，视觉上"做小"
	var line_w := maxi(2, cell_size / 24)         # 细框线宽（原整格框为 cell_size/20 且贴边）
	var fx := ox + inset
	var fy := oy + inset
	var fs := cell_size - inset * 2
	img.fill_rect(Rect2i(fx, fy, fs, line_w), border)
	img.fill_rect(Rect2i(fx, fy + fs - line_w, fs, line_w), border)
	img.fill_rect(Rect2i(fx, fy, line_w, fs), border)
	img.fill_rect(Rect2i(fx + fs - line_w, fy, line_w, fs), border)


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


## 关卡美术底图（background 字段，可缺省；兼容字符串整图 / {"path","region":[x,y,w,h]} 取景框）：
## 取景内容铺满棋盘矩形（region 缺省 = 整图），z 压高亮层之下；
## 地块表现 100% 由本图承担（地块格自身无任何贴图渲染，逻辑/表现分离，见文件头）
## 比例与棋盘不一致时拉伸变形（取景由编辑器/策划负责配平，见手册 §5.3）
func _setup_background(raw: Variant) -> void:
	if _bg_sprite != null:
		_bg_sprite.queue_free()
		_bg_sprite = null
	var path := ""
	var region := Rect2i()
	if typeof(raw) == TYPE_DICTIONARY:
		path = str(raw.get("path", ""))
		var r: Variant = raw.get("region", [])
		if typeof(r) == TYPE_ARRAY and r.size() == 4:
			region = Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))
	else:
		path = str(raw)
	if path.is_empty():
		return
	if not AssetProbe.asset_exists(path):
		push_warning("关卡底图缺失，已忽略: " + path)
		return
	var tex: Texture2D = load(path)
	if tex == null:
		push_warning("关卡底图加载失败: " + path)
		return
	region = region.intersection(Rect2i(0, 0, tex.get_width(), tex.get_height()))
	if region.size.x <= 0 or region.size.y <= 0:
		region = Rect2i(0, 0, tex.get_width(), tex.get_height())
	_bg_sprite = Sprite2D.new()
	_bg_sprite.texture = tex
	_bg_sprite.centered = false
	_bg_sprite.region_enabled = true
	_bg_sprite.region_rect = region
	_bg_sprite.position = Vector2.ZERO
	_bg_sprite.scale = Vector2(grid_width * cell_size, grid_height * cell_size) / Vector2(region.size)
	_bg_sprite.z_index = -1
	add_child(_bg_sprite)
	# HD2D 光照（M1）：底图挂法线材质，缺法线图/关光照时装配器静默跳过，画面与今天一致
	if hd2d != null:
		hd2d.apply(_bg_sprite, path, "maps")


# ---------------- 地图格线内部类 ----------------

## 地图格线层：沿棋盘范围画整排格子边线（细线 + 低透明度深灰，压在美术底图/高亮层之上，
## 角标/光标层之下）。纯 _draw 绘制（Node2D），数据（棋盘尺寸/格子大小）全查 board；
## 显隐由 board.grid_lines_visible / set_grid_lines_visible 控制（F7 切换）
class GridLines:
	extends Node2D

	var board: GridBoard = null

	# 格线颜色/线宽：低透明度深灰细线，底图之上可辨但不抢戏
	const COLOR := Color(0.08, 0.08, 0.10, 0.22)
	const WIDTH := 1.0

	func _draw() -> void:
		if board == null:
			return
		var w := board.grid_width * board.cell_size
		var h := board.grid_height * board.cell_size
		for x: int in range(board.grid_width + 1):
			var px := x * board.cell_size
			draw_line(Vector2(px, 0), Vector2(px, h), COLOR, WIDTH)
		for y: int in range(board.grid_height + 1):
			var py := y * board.cell_size
			draw_line(Vector2(0, py), Vector2(w, py), COLOR, WIDTH)


# ---------------- 地图外空场衬底内部类 ----------------

## 地图外空场衬底：棋盘矩形四向外扩大幅延伸的压暗中国地图，承接相机拖出地图（软/硬边距）
## 与全屏大视口下可见的地图外区域。贴图铺在关卡底图之下——棋盘内由关卡美术底图遮盖，
## 棋盘外露出本图；上方再叠半透明黑色统一压暗，保证外圈不抢战场主体。纯 _draw 绘制。
class MapBackdrop:
	extends Node2D

	var board: GridBoard = null
	var texture: Texture2D = null

	const TEXTURE_PATH := "res://assets/maps/ChinaMap.jpg"  # 中国地图外圈底图
	const EXTEND := 4096.0                     # 地图外延伸（世界 px），覆盖一切合法机位/窗口尺寸
	const COLOR := Color(0.05, 0.06, 0.05)    # 贴图缺失/边缘兜底暗色（面板底同色系）
	const DIM := Color(0.0, 0.0, 0.0, 0.68)   # 压暗罩：保留地图轮廓与地貌，降低视觉优先级

	func _init() -> void:
		if ResourceLoader.exists(TEXTURE_PATH):
			texture = load(TEXTURE_PATH)

	func _draw() -> void:
		if board == null:
			return
		var map_size := Vector2(board.grid_width, board.grid_height) * float(board.cell_size)
		var rect := Rect2(Vector2(-EXTEND, -EXTEND), \
			map_size + Vector2(EXTEND, EXTEND) * 2.0)
		draw_rect(rect, COLOR, true)
		if texture != null:
			var src := Rect2(0.0, 0.0, float(texture.get_width()), float(texture.get_height()))
			# 等比 cover：以棋盘区域为中心裁出与外圈矩形同比例的一块，避免整张中国地图被拉伸变形
			var target_aspect := rect.size.x / rect.size.y
			var source_aspect := src.size.x / src.size.y
			if source_aspect > target_aspect:
				var crop_w := src.size.y * target_aspect
				src.position.x += (src.size.x - crop_w) * 0.5
				src.size.x = crop_w
			else:
				var crop_h := src.size.x / target_aspect
				src.position.y += (src.size.y - crop_h) * 0.5
				src.size.y = crop_h
			draw_texture_rect_region(texture, rect, src)
			draw_rect(rect, DIM, true)


# ---------------- 信息角标内部类（2026-11-01 地块逻辑化：格子唯一外显） ----------------

## 地块信息角标层：高度 ≥ Ⅱ 的格左上角画"级别角标"（色三角 + 数字），
## 配置表带 badge 字段的地貌（forest/obstacle/cliff…）右上角画"符号角标"（程序图形，样式见 BADGE_DEFS）。
## 纯 _draw 绘制（Node2D），不进 TileSet；数据全查 board（逻辑层），样式全查配置表（角标可开关）
class CellBadge:
	extends Node2D

	var cell_size := 64
	var board: GridBoard = null

	func _draw() -> void:
		if board == null:
			return
		for y: int in board.grid_height:
			for x: int in board.grid_width:
				var cell := Vector2i(x, y)
				var h := board.get_height_at(cell)
				if h >= 2:
					_draw_height_badge(cell, h)
				var badge_key: Variant = board.get_terrain_prop(cell, "badge", null)
				if badge_key != null and str(badge_key) != "":
					_draw_symbol_badge(cell, str(badge_key))

	## 高度角标（左上角）：直角三角底 + 数字（Ⅱ~Ⅳ 配色见 BADGE_HEIGHT_COLORS，语义沿用高度色阶）
	func _draw_height_badge(cell: Vector2i, h: int) -> void:
		var o := Vector2(cell * cell_size)
		var leg := cell_size * 0.30
		var col: Color = BADGE_HEIGHT_COLORS[clampi(h - 2, 0, BADGE_HEIGHT_COLORS.size() - 1)]
		draw_colored_polygon(PackedVector2Array([
			o, o + Vector2(leg, 0), o + Vector2(0, leg),
		]), Color(col, 0.85))
		var font := ThemeDB.fallback_font
		var fs := maxi(10, int(cell_size * 0.22))
		draw_string(font, o + Vector2(1, leg - 2), str(h), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.12, 0.12, 0.12, 0.9))

	## 符号角标（右上角）：badge key -> BADGE_DEFS 形状（shield 盾 / rock 方块 / cliff 菱形 / 回退圆点）
	## 森林用盾形（战棋通用"防御"语义），柔和灰绿 + 细暗描边：可辨但不抢眼（2026-12-01 改版）
	func _draw_symbol_badge(cell: Vector2i, key: String) -> void:
		var def: Dictionary = BADGE_DEFS.get(key, BADGE_FALLBACK)
		var col: Color = def.get("color", Color.WHITE)
		var o := Vector2(cell * cell_size)
		var s := cell_size * 0.15   # 符号半尺寸
		var cx := o.x + cell_size - s - 3.0
		var cy := o.y + s + 3.0
		var c := Vector2(cx, cy)
		match str(def.get("shape", "dot")):
			"shield":
				# 盾：上矩形 + 下尖底的经典盾形（两侧近垂直，尖底收敛短促）；细暗描边与绿色底图分离
				var pts := PackedVector2Array([
					c + Vector2(-s * 0.68, -s * 0.80), c + Vector2(s * 0.68, -s * 0.80),
					c + Vector2(s * 0.68, s * 0.10), c + Vector2(0, s * 0.72), c + Vector2(-s * 0.68, s * 0.10),
				])
				draw_colored_polygon(pts, Color(col, 0.88))
				draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[4], pts[0]]),
					Color(0.10, 0.18, 0.11, 0.70), maxf(1.0, cell_size * 0.018))
			"tree":
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(0, -s), c + Vector2(s, s), c + Vector2(-s, s),
				]), Color(col, 0.9))
			"rock":
				draw_rect(Rect2(c - Vector2(s, s), Vector2(s * 2, s * 2)), Color(col, 0.9))
			"cliff":
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(0, -s), c + Vector2(s, 0), c + Vector2(0, s), c + Vector2(-s, 0),
				]), Color(col, 0.9))
			_:
				draw_circle(c, s, Color(col, 0.9))


# ---------------- 支援点机关角标内部类（2026-11-28 拍板③） ----------------

## 支援点机关角标层：辎重增援/复阵的唯一落脚点标记——每格左下角画「军旗角标」
## （深色底板 + 语义色描边 + 旗杆三角旗），可用 = 蓝（同移动高亮色号）、本回合已部署 = 暗灰。
## 纯 _draw 绘制（Node2D），不进 TileSet；数据由 main 注入（set_support_points），
## 选中态蓝高亮（HL_MOVE 铺地）与本角标同色系同源，落点语义一致
class SupportPointMarks:
	extends Node2D

	var cell_size := 64
	var entries: Array = []   # [{"cell": Vector2i, "used": bool}]
	var _pulse := {}          # cell -> true：进入增援/复阵落点选择时闪烁提示（2026-12-05 交互优化）
	var _pulse_t := 0.0

	const COLOR_OK := Color(0.30, 0.55, 1.00)    # 可用：移动高亮同色系蓝
	const COLOR_USED := Color(0.40, 0.40, 0.44)  # 本回合已部署：暗灰
	const PLATE_BG := Color(0.09, 0.11, 0.15, 0.72)  # 深色底板（压底图、衬亮色描边）

	func set_entries(v: Array) -> void:
		entries = v
		queue_redraw()

	## 闪烁集合（空 = 停）：落点选择期间合法支援点军旗呼吸发光，进出选择态各调一次
	func set_pulse(cells: Array) -> void:
		_pulse = {}
		for c: Variant in cells:
			_pulse[c] = true
		set_process(not _pulse.is_empty())
		queue_redraw()

	func _process(delta: float) -> void:
		_pulse_t += delta
		queue_redraw()

	func _draw() -> void:
		for e: Dictionary in entries:
			var cell: Vector2i = e.get("cell", Vector2i(-1, -1))
			if cell.x < 0 or cell.y < 0:
				continue
			var used := bool(e.get("used", false))
			var col: Color = COLOR_USED if used else COLOR_OK
			# 闪烁格：明度呼吸（2 秒一个周期，0.55~1.0），只作用于该点军旗，不打断常驻角标
			if _pulse.has(cell):
				var breathe := 0.55 + 0.45 * (0.5 + 0.5 * sin(_pulse_t * TAU / 1.0))
				col = Color(minf(1.0, col.r * (1.0 + breathe)), minf(1.0, col.g * (1.0 + breathe)),
					minf(1.0, col.b * (1.0 + breathe)))
			var o := Vector2(cell * cell_size)
			var s := cell_size * 0.30                 # 角标板边长（左下角，与高度/地貌角标错位）
			var inset := 3.0
			var plate := Rect2(o + Vector2(inset, cell_size - s - inset), Vector2(s, s))
			draw_rect(plate, PLATE_BG, true)
			draw_rect(plate, Color(col, 0.90), false, maxf(1.0, cell_size * 0.022))
			# 军旗：旗杆 + 右指三角旗（居中于板，读作"可投放落脚点"）
			var cx := plate.get_center().x
			var top := plate.position.y + s * 0.16
			var bottom := plate.position.y + s * 0.84
			var lw := maxf(1.5, cell_size * 0.024)
			draw_line(Vector2(cx, top), Vector2(cx, bottom), Color(col, 0.95), lw)
			var fw := s * 0.36
			var fh := s * 0.28
			draw_colored_polygon(PackedVector2Array([
				Vector2(cx, top),
				Vector2(cx + fw, top + fh * 0.5),
				Vector2(cx, top + fh),
			]), Color(col, 0.95))


# ---------------- 占领点角标内部类（2026-11-29 辎重表现批次） ----------------

## 占领点角标层：辎重产出点的常驻标记——每格右下角「双环板」（深色底板 + 语义色双环），
## 与支援点军旗（左下）错位共存。状态三态：无人 = 灰 / 我方控制 = 蓝（支援点同色系）/
## 敌方站上（含敌我争夺——该回合不产出口径）= 红。纯 _draw 绘制（Node2D），不进 TileSet；
## 数据由 main 注入（set_capture_points），同 SupportPointMarks 常驻口径（不随 badges 开关隐藏）
class CapturePointMarks:
	extends Node2D

	var cell_size := 64
	var entries: Array = []   # [{"cell": Vector2i, "state": "free"/"ours"/"foe"}]

	const COLOR_FREE := Color(0.72, 0.72, 0.76)   # 无人：淡灰
	const COLOR_OURS := Color(0.30, 0.55, 1.00)   # 我方控制：移动高亮同色系蓝
	const COLOR_FOE := Color(1.00, 0.40, 0.32)    # 敌方站上/争夺：敌红
	const PLATE_BG := Color(0.09, 0.11, 0.15, 0.72)

	func set_entries(v: Array) -> void:
		entries = v
		queue_redraw()

	func _state_col(state: String) -> Color:
		match state:
			"ours":
				return COLOR_OURS
			"foe":
				return COLOR_FOE
			_:
				return COLOR_FREE

	func _draw() -> void:
		for e: Dictionary in entries:
			var cell: Vector2i = e.get("cell", Vector2i(-1, -1))
			if cell.x < 0 or cell.y < 0:
				continue
			var col := _state_col(str(e.get("state", "free")))
			var o := Vector2(cell * cell_size)
			var s := cell_size * 0.30                 # 角标板边长（右下角，与高度/地貌角标错位）
			var inset := 3.0
			var plate := Rect2(o + Vector2(cell_size - s - inset, cell_size - s - inset), Vector2(s, s))
			draw_rect(plate, PLATE_BG, true)
			var c := plate.get_center()
			draw_arc(c, s * 0.40, 0.0, TAU, 24, Color(col, 0.95), maxf(1.2, cell_size * 0.024))
			draw_arc(c, s * 0.20, 0.0, TAU, 24, Color(col, 0.50), maxf(1.0, cell_size * 0.016))


# ---------------- 辎重点营帐装饰层内部类（2026-11-30 拍板：两种点都立帐） ----------------

## 辎重点营帐装饰层：支援点机关 + 辎重占领点格的常驻实体贴图（营帐），纯贴图 Sprite2D 子节点
## （非 _draw 绘制），数据由 board._sync_point_structures 从军旗/双环两角标层并集去重注入。
## 层 z=-1（与关卡底图同 z，挂载序在底图之后）：压底图、让高亮层(0)/单位贴图/角标层(2)——
## 单位站上点时恒压在帐前（士兵立于帐口）。营帐本体永远中立米色不变色：状态语义
## （可用/已用、三态色）全由既有角标层表达，本层只回答"这格是座营地"
class PointStructures:
	extends Node2D

	const TEXTURE_PATH := "res://assets/tiles/营帐.png"  # 营帐贴图（94×70，已裁透明边）
	const WIDTH_CELLS := 1.2   # 拍板尺寸：显示宽约 1.2 格（cell_size=64 → ≈77px，邻格不挤占）

	var cell_size := 64
	var cells: Array = []      # [Vector2i]（并集去重后）
	var _texture: Texture2D = null

	func _init() -> void:
		if ResourceLoader.exists(TEXTURE_PATH):
			_texture = load(TEXTURE_PATH)
		else:
			push_warning("辎重点营帐贴图缺失: " + TEXTURE_PATH)

	func set_cells(v: Array) -> void:
		# 集合相同则跳过重建（四处角标刷新挂点每回合多次注入，避免无谓重建）；
		# 顺序无关比较——字典键序随注入路径变化
		if v.size() == cells.size():
			var have := {}
			for c: Vector2i in cells:
				have[c] = true
			var same := true
			for c: Vector2i in v:
				if not have.has(c):
					same = false
					break
			if same:
				return
		cells = v
		_rebuild()

	func _rebuild() -> void:
		# 立即 free（非 queue_free）：重建后同帧读子节点（测试/同步路径）不见旧 sprite 残留
		for c: Node in get_children():
			c.free()
		if _texture == null:
			return
		var scale := (cell_size * WIDTH_CELLS) / float(_texture.get_width())
		var half_h := _texture.get_height() * scale * 0.5
		for cell: Vector2i in cells:
			if cell.x < 0 or cell.y < 0:
				continue
			var sp := Sprite2D.new()
			sp.texture = _texture
			sp.scale = Vector2(scale, scale)
			# 锚点：格子底部中心（帐篷落地，高约 0.9 格不遮上方格单位主体；底缘留 1px 贴格线）
			sp.position = Vector2(cell) * float(cell_size) \
				+ Vector2(cell_size * 0.5, float(cell_size) - half_h - 1.0)
			add_child(sp)


# ---------------- 格子光标内部类（批次①） ----------------

## 常驻光标绘制层：白色点击框（整格描边 + 四角斜标）+ 黄色四角锚标（行动选中单位锚点）
## 纯 _draw 绘制（Node2D），不进 TileSet；hover/anchor 为格子坐标，CURSOR_OFF = 隐藏
## 白框语义 = "点击落点反馈"（11-01 改版）：不再跟随鼠标悬停，仅由 main 点击出口停放/撤掉；
## 点选单位时白框与该格黄锚标同格共存（白框传达"点选了哪格"，黄标传达"行动锚点"）
class CellCursor:
	extends Node2D

	var cell_size := 64
	var hover := Vector2i(-1, -1)
	var anchor := Vector2i(-1, -1)


	func _draw() -> void:
		if anchor.x >= 0:
			_draw_corner_ticks(anchor, GridBoard.COLOR_ANCHOR, 14, 4, 1)
		if hover.x >= 0:
			_draw_hover_box(hover)


	## 点击框：内缩 3px 的 2px 白描边 + 四角加粗斜标（梦战式 cursor 角标感）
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


# ---------------- 可攻击标记内部类（2026-11-15） ----------------

## 可点目标标记层：可点单位占格的"锁定"动感反馈——四角角标（呼吸内缩）+ 每周期一圈扩散
## 脉冲环（radar lock-on 感）。叠在静态铺地（HL_ATTACK 红 / HL_HEAL 绿）之上，专门传达"这格能点"。
## 颜色随模式语义（攻击红 / 治疗绿，main 侧 COLOR_HEAL_MARK 等传入），呼吸明暗与脉冲环共用。
## 纯 _draw 绘制（Node2D），不进 TileSet；格集由 main 在 attackable 变更时 set_attackable_marks 同步，
## 空集即隐藏并停 _process（零开销）；悬停重绘 clear_highlights 与本层无关，无需补回
class AttackableMarks:
	extends Node2D

	var cell_size := 64
	var cells: Array = []
	var color := Color(1.00, 0.34, 0.30)  # 当前轮角标颜色（攻击红缺省；治疗模式由 main 传亮绿）

	const PERIOD := 1.2                  # 呼吸周期（秒）

	var _time := 0.0

	func _ready() -> void:
		visible = false
		set_process(false)

	## 格集 + 颜色整体替换（main 每轮 attackable 变更驱动；空集隐藏停动画）
	func set_cells(list: Array, col := Color(1.00, 0.34, 0.30)) -> void:
		cells = list
		color = col
		visible = not cells.is_empty()
		set_process(visible)
		queue_redraw()

	func _process(delta: float) -> void:
		_time += delta
		queue_redraw()

	func _draw() -> void:
		if cells.is_empty():
			return
		var phase := fmod(_time, PERIOD) / PERIOD    # 0→1 循环
		var breathe := 0.5 - 0.5 * cos(phase * TAU)  # 0→1→0 平滑呼吸
		var col := Color(color, lerpf(0.55, 1.0, breathe))
		var th := maxf(2.0, cell_size * 0.05)
		var tick := cell_size * 0.24
		var inset := lerpf(2.0, 6.0, breathe)
		for cell: Vector2i in cells:
			var o := Vector2(cell * cell_size)
			_draw_brackets(o, tick, th, inset, col)
			# 扩散脉冲环：每周期从格心外扩一圈后隐没
			var c := o + Vector2(cell_size, cell_size) * 0.5
			var ring_r := lerpf(cell_size * 0.16, cell_size * 0.46, phase)
			var ring_a := (1.0 - phase) * 0.5
			draw_arc(c, ring_r, 0.0, TAU, 40, Color(color, ring_a), 2.0)

	## 四角 L 形角标（target-lock 感；几何同 CellCursor._draw_corner_ticks，内缩幅度联动呼吸）
	func _draw_brackets(o: Vector2, tick: float, th: float, inset: float, col: Color) -> void:
		var x0 := o.x + inset
		var y0 := o.y + inset
		var x1 := o.x + cell_size - inset
		var y1 := o.y + cell_size - inset
		draw_rect(Rect2(x0, y0, tick, th), col)              # 左上：横
		draw_rect(Rect2(x0, y0, th, tick), col)              # 左上：竖
		draw_rect(Rect2(x1 - tick, y0, tick, th), col)        # 右上：横
		draw_rect(Rect2(x1 - th, y0, th, tick), col)          # 右上：竖
		draw_rect(Rect2(x0, y1 - th, tick, th), col)          # 左下：横
		draw_rect(Rect2(x0, y1 - tick, th, tick), col)        # 左下：竖
		draw_rect(Rect2(x1 - tick, y1 - th, tick, th), col)    # 右下：横
		draw_rect(Rect2(x1 - th, y1 - tick, th, tick), col)    # 右下：竖
