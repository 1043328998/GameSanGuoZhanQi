extends RefCounted
## 关卡数据模型（关卡配置工具 3A-1）：levels/*.json schema 的唯一读写入口。
## 刻意不用 class_name（addons 内部 preload 引用），不污染游戏侧类缓存；
## 不依赖任何编辑器 API，headless 可测（scripts/tests/test_level_data.gd）。
##
## doc 持有完整关卡字典（原样往返：读入什么字段、写出什么字段，未识别的顶层字段也保留），
## 地形/单位操作只经本类 command 入口（为 3A-3 撤销快照收口）。
## schema（与手册 §5.3 / 运行时代码一致，零变更）：
##   name / grid_width / grid_height / cell_size(恒 64) /
##   terrains { "x,y": "type#h" }（只记非平地；type=plain|forest|obstacle；h=1~4 可缺省）/
##   units [ ... ]（3A-2 起经本类操作）/ ai_profile（阶段 6，可缺省）
##   background（可缺省）：关卡美术底图。两种写法——
##     字符串 "res://..x.png"（旧，整图）；字典 {"path": "...", "region": [x,y,w,h]}：
##     region 为源图像素取景框，取景内容铺满棋盘（可只取原图局部作战场），缺省 = 整图

signal changed  # 任何 command 修改后发出，视图层据此重绘


const DEFAULT_WIDTH := 12
const DEFAULT_HEIGHT := 10
const CELL_SIZE := 64  # 运行时固定 64（编辑器画布显示尺寸另算，不影响导出）
# 尺寸档位上限（批次⑤，对标市面成熟战棋的地图规格）；编辑器改尺寸超大型档时软警告
const SIZE_SMALL_MAX := Vector2i(16, 12)     # 小型：教学/遭遇战
const SIZE_STANDARD_MAX := Vector2i(24, 20)  # 标准：主线常规关
const SIZE_LARGE_MAX := Vector2i(30, 22)     # 大型：上限，超出即警告

var doc := {}

# 校验用棋盘缓存（3A-2）：惰性 new 一个纯数据 GridBoard（不 add_child，无渲染/寻路副作用，
# load_data_only 只灌数据成员），出生校验的"界内 + 可通过"经它调运行时 is_passable 真身；
# 地形/尺寸变动即置脏重建
var _board: GridBoard = null
var _board_dirty := true


## 新建空白关卡
static func create(level_name: String, w: int, h: int) -> RefCounted:
	var d := new()
	d.doc = {
		"name": level_name,
		"grid_width": maxi(1, w),
		"grid_height": maxi(1, h),
		"cell_size": CELL_SIZE,
		"terrains": {},
		"units": [],
		"objectives": default_objectives(),
	}
	return d


## 目标字段缺省值（批次④）：新建与旧关补齐同一出口，与 game_manager.setup_objectives 默认值同口径
static func default_objectives() -> Dictionary:
	return {"victory": "歼灭所有敌人", "defeat": "我方全灭", "turn_limit": 0, "must_survive": []}


## 从文件读入；无文件 / 解析失败 / 非字典返回 null
static func load_from_file(path: String) -> RefCounted:
	if not FileAccess.file_exists(path):
		push_warning("关卡文件不存在: " + path)
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("关卡 JSON 解析失败: " + path)
		return null
	var d := new()
	d.doc = data
	# 缺省补齐（与运行时 _load_level 的读取口径一致）
	d.doc["name"] = str(d.doc.get("name", ""))
	d.doc["grid_width"] = int(d.doc.get("grid_width", DEFAULT_WIDTH))
	d.doc["grid_height"] = int(d.doc.get("grid_height", DEFAULT_HEIGHT))
	d.doc["cell_size"] = int(d.doc.get("cell_size", CELL_SIZE))
	if typeof(d.doc.get("terrains")) != TYPE_DICTIONARY:
		d.doc["terrains"] = {}
	if typeof(d.doc.get("units")) != TYPE_ARRAY:
		d.doc["units"] = []
	# 目标字段补齐（批次④）：旧关无 objectives 段时给缺省（往返写回时即固化，与运行时默认值同口径）
	if typeof(d.doc.get("objectives")) != TYPE_DICTIONARY:
		d.doc["objectives"] = default_objectives()
	# 回合上限类型归一（JSON roundtrip 浮点陷阱 #26：0 读回成 0.0，字典 == 类型敏感）
	var obj: Dictionary = d.doc["objectives"]
	obj["turn_limit"] = maxi(0, int(obj.get("turn_limit", 0)))
	d.doc["objectives"] = obj
	return d


## 保存：先写 .tmp 再原子替换（写坏文件风险对策，见方案 §5）
func save_to_file(path: String) -> bool:
	var text := JSON.stringify(doc, "  ")
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("关卡写入失败: " + path)
		return false
	f.store_string(text)
	f.close()
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		# 原子替换失败（个别文件系统）：退化为直写
		f = FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			push_error("关卡写入失败: " + path)
			return false
		f.store_string(text)
		f.close()
	return true


func get_level_name() -> String:
	return str(doc.get("name", ""))


func set_level_name(v: String) -> void:
	doc["name"] = v
	changed.emit()


func get_grid_width() -> int:
	return int(doc.get("grid_width", DEFAULT_WIDTH))


func get_grid_height() -> int:
	return int(doc.get("grid_height", DEFAULT_HEIGHT))


# ---------------- 背景底图（美术资源） ----------------
## 底图路径（res:// 图片；空串 = 无底图）。兼容两种存储：字符串（旧，整图）/
## 字典 {"path", "region"}（取景框模式）。不写入 create 缺省——无底图时 JSON 不出现该键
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


## 设置/清除底图（空串 = 清除，键从 JSON 移除）。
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


## 地形值解析："forest#2" -> {type="forest", h=2}；无后缀 h=1
static func parse_terrain_value(v: String) -> Dictionary:
	var parts := v.split("#", false)
	var h := 1
	if parts.size() >= 2:
		h = clampi(int(parts[1]), 1, 4)
	return {"type": str(parts[0]), "h": h}


## 地形值格式化（写入 terrains 的口径）：plain#1 = 空地 = 不存（返回 "" 表示删除）；
## h=1 只写类型名（与 level_01 既有写法一致），h>1 写 "type#h"
static func format_terrain(type: String, h: int) -> String:
	if type == "plain" and h <= 1:
		return ""
	return type if h <= 1 else "%s#%d" % [type, h]


## 画/改地形；plain#1 等价于擦除；界外忽略。返回是否发生了变化
func set_terrain(x: int, y: int, type: String, h: int) -> bool:
	if not in_bounds(x, y):
		return false
	var terrains: Dictionary = doc["terrains"]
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
	var raw: Variant = doc["terrains"].get("%d,%d" % [x, y], "")
	if typeof(raw) == TYPE_DICTIONARY:
		return {"type": str(raw.get("terrain", "plain")), "h": clampi(int(raw.get("height", 1)), 1, 4)}
	var v := str(raw)
	return parse_terrain_value(v) if not v.is_empty() else {"type": "plain", "h": 1}


# ---------------- 出生校验（3A-2：与运行时同源） ----------------
## "界内 + 可停留（配置表 pass/stay ∧ 高度≤体型）"调 GridBoard.can_stay 运行时真身；
## "不与已有单位重叠"为 footprint 矩形相交（唯一数学口径）。
## ignore_index：校验/迁移已放置单位自身时跳过它（编辑器拖动、属性微调用）
func placement_valid(anchor: Vector2i, usz: int, ignore_index: int = -1) -> bool:
	if not in_bounds(anchor.x, anchor.y):
		return false
	_ensure_board()
	for dy: int in range(usz):
		for dx: int in range(usz):
			var c := Vector2i(anchor.x + dx, anchor.y + dy)
			if not in_bounds(c.x, c.y) or not _board.can_stay(c, usz):
				return false
	var units: Array = doc["units"]
	for i: int in units.size():
		if i == ignore_index:
			continue
		var u: Dictionary = units[i]
		var other_sz := clampi(int(u.get("size", 1)), 1, 3)
		if _rect_intersect(anchor, usz, Vector2i(int(u.get("x", -99)), int(u.get("y", -99))), other_sz):
			return false
	return true


func _ensure_board() -> void:
	if _board == null:
		_board = GridBoard.new()  # 不 add_child：纯数据容器，无 _ready/渲染副作用
	if _board_dirty:
		_board.load_data_only(get_grid_width(), get_grid_height(), doc["terrains"])
		_board_dirty = false


## footprint 矩形相交（a/b 为左上角锚点 + 边长）——占用判定唯一口径
static func _rect_intersect(a: Vector2i, asz: int, b: Vector2i, bsz: int) -> bool:
	return a.x < b.x + bsz and a.x + asz > b.x and a.y < b.y + bsz and a.y + asz > b.y


# ---------------- 单位 command（3A-2；撤销快照 3A-3 在此收口） ----------------

func get_units() -> Array:
	return doc["units"]


## footprint 任一格反查单位下标（与游戏点选口径一致：身体任一格都算）；无则 -1
func unit_index_at(cell: Vector2i) -> int:
	var units: Array = doc["units"]
	for i: int in units.size():
		var u: Dictionary = units[i]
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		if cell.x >= int(u.get("x", -1)) and cell.x < int(u.get("x", -1)) + usz \
				and cell.y >= int(u.get("y", -1)) and cell.y < int(u.get("y", -1)) + usz:
			return i
	return -1


## 新增单位（spec 需已含 team/name/class/level/x/y 等；调用方先过 placement_valid）。
## 返回新单位下标；size/skills 缺省 1/[]，缺省补齐后写入
func add_unit(spec: Dictionary) -> int:
	var u := spec.duplicate()
	u["size"] = clampi(int(u.get("size", 1)), 1, 3)
	if typeof(u.get("skills")) != TYPE_ARRAY:
		u["skills"] = []
	doc["units"].append(u)
	changed.emit()
	return doc["units"].size() - 1


## 合并修改单位字段（fields 顶层键）；返回是否成功（目标下标非法返回 false）
func update_unit(index: int, fields: Dictionary) -> bool:
	var units: Array = doc["units"]
	if index < 0 or index >= units.size():
		return false
	var u: Dictionary = units[index]
	for k: String in fields:
		u[k] = fields[k]
	changed.emit()
	return true


func remove_unit(index: int) -> bool:
	var units: Array = doc["units"]
	if index < 0 or index >= units.size():
		return false
	units.remove_at(index)
	changed.emit()
	return true


## 迁移单位锚点（调用方先过 placement_valid(new_anchor, size, ignore_index=index)）
func move_unit(index: int, new_anchor: Vector2i) -> bool:
	return update_unit(index, {"x": new_anchor.x, "y": new_anchor.y})


# ---------------- 尺寸调整（3A-2） ----------------
## 改棋盘尺寸：越界地形格清除、越界/footprint 伸出边界的单位删除。
## 返回裁剪统计 {"terrains": n, "units": n}，供面板弹确认前预演
func resize(new_w: int, new_h: int) -> Dictionary:
	doc["grid_width"] = maxi(1, new_w)
	doc["grid_height"] = maxi(1, new_h)
	var trimmed_t := 0
	var terrains: Dictionary = doc["terrains"]
	for key: String in terrains.keys():
		var parts := key.split(",")
		if parts.size() < 2 or not in_bounds(int(parts[0]), int(parts[1])):
			terrains.erase(key)
			trimmed_t += 1
	var trimmed_u := 0
	var units: Array = doc["units"]
	for i: int in range(units.size() - 1, -1, -1):
		var u: Dictionary = units[i]
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		if not in_bounds(int(u.get("x", -1)), int(u.get("y", -1))) \
				or int(u.get("x", -1)) + usz > get_grid_width() \
				or int(u.get("y", -1)) + usz > get_grid_height():
			units.remove_at(i)
			trimmed_u += 1
	_board_dirty = true
	changed.emit()
	return {"terrains": trimmed_t, "units": trimmed_u}


# ---------------- 目录读取（3A-2：笔刷面板用，直读 data/*.json 真源） ----------------
## 读 JSON 文件为 Variant；无文件/解析失败返回 null
static func load_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text())


# ---------------- 职业目录辅助（2026-10-31 同步更新：classes.json 新旧分层 + 新数值口径） ----------------
## 新体系职业 id 集（data/class_grades.json 字母档定义，gen_classes.py 生成 classes.json 前排）；
## classes.json 中不在本集内的为旧档案（读档/老关卡兼容保留，新关卡不应再选）。
## 文件缺失/格式错返回空集——调用方据此降级为不标注（不能误判全部为旧档案）
static func load_new_system_class_ids() -> Dictionary:
	var out := {}
	var g: Variant = load_json("res://data/class_grades.json")
	if typeof(g) == TYPE_DICTIONARY and typeof(g.get("classes")) == TYPE_ARRAY:
		for gc: Variant in g["classes"]:
			if typeof(gc) == TYPE_DICTIONARY and gc.has("id"):
				out[str(gc["id"])] = true
	return out


## Lv1 属性一览文本（base + growth×0 的通用口径：血/蓝/攻/防/技/移/射）。
## 键口径：新体系 base 用 tec=技巧（class_grades 体系），旧档案写 technique，两者都认；
## 旧 base 的 skill 键已随数据重构消失（技能走 default_skills），不再展示
static func class_stats_text(cdef: Dictionary) -> String:
	var base: Dictionary = cdef.get("base", {})
	var parts: Array[String] = []
	for spec: Array in [["hp", "血", ""], ["mp", "蓝", ""], ["atk", "攻", ""], ["def", "防", ""],
			["tec", "技", "technique"], ["move", "移", ""], ["range", "射", ""]]:
		var v: Variant = base.get(spec[0], null)
		if v == null and not spec[2].is_empty():
			v = base.get(spec[2], null)
		if v != null:
			var num := float(v)
			# JSON 读入的数字一律 float（Godot 已知坑）：整数值去小数点显示
			parts.append("%s%s" % [spec[1], str(int(num)) if num == floor(num) else str(num)])
	return "Lv1：" + " ".join(parts)
