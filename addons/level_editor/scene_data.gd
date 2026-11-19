extends RefCounted
## 场景数据模型（场景/关卡分层 2026-11-15）：场景 JSON（assets/scenes/*.json）的唯一读写入口。
## 场景层 = 棋盘几何（grid_width/height/cell_size）+ 格子地貌（terrains）+ 美术底图（background），
## 纯"这块地长什么样"；单位/胜负/机制归关卡层（level_data.gd），经 "scenes" 有序列表引用本层。
##
## 刻意不用 class_name（addons 内部 preload 引用），不污染游戏侧类缓存；
## 不依赖任何编辑器 API，headless 可测。doc 持有完整场景字典（原样往返）；
## from_dict 视图模式包装既有字典（旧关内联场景字段零拷贝升级，见 level_data.convert_to_split）。
##
## schema：
##   name / grid_width / grid_height / cell_size(恒 64) /
##   terrains { "x,y": "type#h" }（只记非平地；h=1~4 可缺省；对象覆盖形式格级 pass/stay/cross 原样保留）/
##   background（可缺省）：字符串 "res://..x.png"（整图）或 {"path","region":[x,y,w,h]}（取景框）

signal changed  # 任何 command 修改后发出，视图层据此重绘

const DEFAULT_WIDTH := 12
const DEFAULT_HEIGHT := 10
const CELL_SIZE := 64  # 运行时固定 64（编辑器画布显示尺寸另算，不影响导出）
# 尺寸档位上限（对标市面成熟战棋的地图规格）；编辑器改尺寸超大型档时软警告
const SIZE_SMALL_MAX := Vector2i(16, 12)     # 小型：教学/遭遇战
const SIZE_STANDARD_MAX := Vector2i(24, 20)  # 标准：主线常规关
const SIZE_LARGE_MAX := Vector2i(30, 22)     # 大型：上限，超出即警告

var doc := {}

# 校验用棋盘缓存：惰性 new 一个纯数据 GridBoard（不 add_child，无渲染/寻路副作用，
# load_data_only 只灌数据成员），出生校验的"界内 + 可通过"经它调运行时 is_passable 真身；
# 地形/尺寸变动即置脏重建
var _board: GridBoard = null
var _board_dirty := true


## 新建空白场景
static func create(scene_name: String, w: int, h: int) -> RefCounted:
	var d := new()
	d.doc = {
		"name": scene_name,
		"grid_width": maxi(1, w),
		"grid_height": maxi(1, h),
		"cell_size": CELL_SIZE,
		"terrains": {},
	}
	return d


## 从文件读入；无文件 / 解析失败 / 非字典返回 null
static func load_from_file(path: String) -> RefCounted:
	if not FileAccess.file_exists(path):
		push_warning("场景文件不存在: " + path)
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("场景 JSON 解析失败: " + path)
		return null
	var d: RefCounted = from_dict(data)
	d.doc["name"] = str(d.doc.get("name", ""))
	return d


## 视图模式：包装既有字典（调用方持有的 dict 直接成为 doc，零拷贝；
## 修改经 command 入口即改原字典——旧关内联场景字段升级用）
static func from_dict(d: Dictionary) -> RefCounted:
	var s := new()
	s.doc = d
	return s


## 保存：先写 .tmp 再原子替换（写坏文件风险对策）；只写场景自己的 doc
func save_to_file(path: String) -> bool:
	var text := JSON.stringify(doc, "  ")
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("场景写入失败: " + path)
		return false
	f.store_string(text)
	f.close()
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		f = FileAccess.open(path, FileAccess.WRITE)  # 原子替换失败（个别文件系统）：退化为直写
		if f == null:
			push_error("场景写入失败: " + path)
			return false
		f.store_string(text)
		f.close()
	return true


func get_scene_name() -> String:
	return str(doc.get("name", ""))


func set_scene_name(v: String) -> void:
	doc["name"] = v
	changed.emit()


func get_grid_width() -> int:
	return int(doc.get("grid_width", DEFAULT_WIDTH))


func get_grid_height() -> int:
	return int(doc.get("grid_height", DEFAULT_HEIGHT))


# ---------------- 背景底图（美术资源） ----------------
## 底图路径（res:// 图片；空串 = 无底图）。兼容两种存储：字符串（旧，整图）/
## 字典 {"path", "region"}（取景框模式）
func get_background() -> String:
	var bg: Variant = doc.get("background", "")
	if typeof(bg) == TYPE_DICTIONARY:
		return str(bg.get("path", ""))
	return str(bg)


## 取景框（源图像素，Rect2i）；无背景或旧字符串写法返回空 Rect2i（调用方按整图处理）。
## 不钳图片边界——数据层不加载纹理，画布/运行时持图后再钳（防御手写 JSON 越界）
func get_background_region() -> Rect2i:
	var bg: Variant = doc.get("background", "")
	if typeof(bg) == TYPE_DICTIONARY:
		var r: Variant = bg.get("region", [])
		if typeof(r) == TYPE_ARRAY and r.size() == 4:
			var rect := Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))
			if rect.size.x > 0 and rect.size.y > 0:
				return rect
	return Rect2i()


## 设置/清除底图（空串 = 清除，键移除）。
## region 非空时存字典取景模式（铺满棋盘）；空 Rect2i 时存字符串（整图，旧格式）
func set_background(path: String, region: Rect2i = Rect2i()) -> void:
	if path.is_empty():
		if not doc.has("background"):
			return
		doc.erase("background")
	elif region.size.x > 0 and region.size.y > 0:
		var dict_form := {"path": path, "region": [
			region.position.x, region.position.y, region.size.x, region.size.y]}
		# 注意：String == Dictionary 在 Godot 4 是运行时非法操作数，先判类型再比
		if typeof(doc.get("background")) == TYPE_DICTIONARY and doc["background"] == dict_form:
			return
		doc["background"] = dict_form
	else:
		if str(doc.get("background", "")) == path:
			return
		doc["background"] = path
	changed.emit()


func in_bounds(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < get_grid_width() and y < get_grid_height()


# ---------------- 地形（格子信息：哪里是森林哪里是平地） ----------------
## 地形值解析："forest#2" -> {type="forest", h=2}；无后缀 h=1
static func parse_terrain_value(v: String) -> Dictionary:
	var parts := v.split("#", false)
	var h := 1
	if parts.size() >= 2:
		h = clampi(int(parts[1]), 1, 4)
	return {"type": str(parts[0]), "h": h}


## 地形值格式化（写入 terrains 的口径）：plain#1 = 空地 = 不存（返回 "" 表示删除）；
## h=1 只写类型名，h>1 写 "type#h"
static func format_terrain(type: String, h: int) -> String:
	if type == "plain" and h <= 1:
		return ""
	return type if h <= 1 else "%s#%d" % [type, h]


## 画/改地形；plain#1 等价于擦除；界外忽略。返回是否发生了变化
func set_terrain(x: int, y: int, type: String, h: int) -> bool:
	if not in_bounds(x, y):
		return false
	var terrains: Dictionary = doc.get("terrains", {})
	var key := "%d,%d" % [x, y]
	var formatted := format_terrain(type, h)
	if formatted.is_empty():
		if not terrains.has(key):
			return false
		terrains.erase(key)
	elif str(terrains.get(key, "")) == formatted:
		return false
	else:
		terrains[key] = formatted
	_board_dirty = true
	changed.emit()
	return true


## 擦除地形（等同 set_terrain plain#1）
func erase_terrain(x: int, y: int) -> bool:
	return set_terrain(x, y, "plain", 1)


## 查询地形（未记录 = plain#1；对象覆盖形式取 terrain/height 两键展示，覆盖标志由运行时解析）
func get_terrain(x: int, y: int) -> Dictionary:
	var terrains: Dictionary = doc.get("terrains", {})
	var raw: Variant = terrains.get("%d,%d" % [x, y], "")
	if typeof(raw) == TYPE_DICTIONARY:
		return {"type": str(raw.get("terrain", "plain")), "h": clampi(int(raw.get("height", 1)), 1, 4)}
	var v := str(raw)
	return parse_terrain_value(v) if not v.is_empty() else {"type": "plain", "h": 1}


## 地形字典原始访问（画布渲染迭代用；对象覆盖形式原样在其中）
func get_terrains_dict() -> Dictionary:
	return doc.get("terrains", {})


# ---------------- 单位存根（duck type 对齐 LevelData 接口；场景不持单位） ----------------
func get_units() -> Array:
	return []


func unit_index_at(_cell: Vector2i) -> int:
	return -1


# ---------------- 出生校验的地形侧（"界内 + 可停留"，与运行时同源） ----------------
## footprint 每格调 GridBoard.can_stay 运行时真身（配置表 pass/stay ∧ 高度≤体型）。
## 单位重叠归关卡层管（单位在关卡 doc 里，场景不感知）
func terrain_placement_valid(anchor: Vector2i, usz: int) -> bool:
	if not in_bounds(anchor.x, anchor.y):
		return false
	_ensure_board()
	for dy: int in range(usz):
		for dx: int in range(usz):
			var c := Vector2i(anchor.x + dx, anchor.y + dy)
			if not in_bounds(c.x, c.y) or not _board.can_stay(c, usz):
				return false
	return true


func _ensure_board() -> void:
	if _board == null:
		_board = GridBoard.new()  # 不 add_child：纯数据容器，无 _ready/渲染副作用
	if _board_dirty:
		_board.load_data_only(get_grid_width(), get_grid_height(), doc.get("terrains", {}))
		_board_dirty = false


## footprint 矩形相交（a/b 为左上角锚点 + 边长）——占用判定唯一口径（关卡层单位校验用）
static func _rect_intersect(a: Vector2i, asz: int, b: Vector2i, bsz: int) -> bool:
	return a.x < b.x + bsz and a.x + asz > b.x and a.y < b.y + bsz and a.y + asz > b.y


# ---------------- 尺寸调整 ----------------
## 改棋盘尺寸：越界地形格清除。返回裁剪统计 {"terrains": n}，供面板弹确认前预演
func resize(new_w: int, new_h: int) -> Dictionary:
	doc["grid_width"] = maxi(1, new_w)
	doc["grid_height"] = maxi(1, new_h)
	var trimmed_t := 0
	var terrains: Dictionary = doc.get("terrains", {})
	for key: String in terrains.keys():
		var parts := key.split(",")
		if parts.size() < 2 or not in_bounds(int(parts[0]), int(parts[1])):
			terrains.erase(key)
			trimmed_t += 1
	_board_dirty = true
	changed.emit()
	return {"terrains": trimmed_t}


# ---------------- 目录读取（直读 data/*.json 真源） ----------------
## 读 JSON 文件为 Variant；无文件/解析失败返回 null
static func load_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text())
