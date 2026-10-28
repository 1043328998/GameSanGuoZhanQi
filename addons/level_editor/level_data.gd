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

signal changed  # 任何 command 修改后发出，视图层据此重绘


const DEFAULT_WIDTH := 12
const DEFAULT_HEIGHT := 10
const CELL_SIZE := 64  # 运行时固定 64（编辑器画布显示尺寸另算，不影响导出）

var doc := {}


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
	}
	return d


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
	changed.emit()
	return true


## 擦除地形（等同 set_terrain plain#1）
func erase_terrain(x: int, y: int) -> bool:
	return set_terrain(x, y, "plain", 1)


## 查询地形（未记录 = plain#1）
func get_terrain(x: int, y: int) -> Dictionary:
	var v: String = str(doc["terrains"].get("%d,%d" % [x, y], ""))
	return parse_terrain_value(v) if not v.is_empty() else {"type": "plain", "h": 1}
