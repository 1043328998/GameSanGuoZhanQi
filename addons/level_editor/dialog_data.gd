@tool
class_name DialogData
extends RefCounted
## 对话表模型（2026-11-28 三期·对话表编辑页；2026-12-01 cast 二期）：data/dialogs.json =
## {对话 id: {"cast": {"left": {"speaker","portrait"}, "right": {...}}, "lines": [...]}}。
## cast 缺省/为空 = 旧单行头像行为；归一化委托 EventRunner.norm_dialog_cast（同源零双实现）。
## 行 schema 与运行时同一份：归一化委托 EventRunner.norm_dialog_lines（同源零双实现，
## 方案 §2.3）；写盘沿用 .tmp + rename 原子替换纪律（level_data.save_to_file 同口径）。

const PATH := "res://data/dialogs.json"

var doc: Dictionary = {}  # 对话 id -> {"lines": [行字典, ...]}（原始保留，展示时才归一化）


static func load_from_file(path := PATH) -> DialogData:
	var d := DialogData.new()
	if not FileAccess.file_exists(path):
		return d
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		return d
	for k: Variant in (parsed as Dictionary):
		var v: Variant = (parsed as Dictionary)[k]
		d.doc[str(k)] = v if typeof(v) == TYPE_DICTIONARY else {"lines": []}
	return d


func save_to_file(path := PATH) -> bool:
	var text := JSON.stringify(doc, "  ")
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("对话表写入失败: " + path)
		return false
	f.store_string(text)
	f.close()
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		f = FileAccess.open(path, FileAccess.WRITE)  # 原子替换失败（个别文件系统）：退化为直写
		if f == null:
			push_error("对话表写入失败: " + path)
			return false
		f.store_string(text)
		f.close()
	return true


## 对话 id 列表（排序后，UI 稳定序）
func ids() -> Array:
	var out: Array = doc.keys()
	out.sort()
	return out


## 指定对话的原始 lines 数组（缺省/非数组宽容回退空）
func get_lines(id: String) -> Array:
	var def: Variant = doc.get(id, null)
	if typeof(def) != TYPE_DICTIONARY:
		return []
	var raw: Variant = (def as Dictionary).get("lines", [])
	return raw if typeof(raw) == TYPE_ARRAY else []


## 对话表校验：结构错误（非字典行由 norm 跳过，跳光 = 无有效行报错）。空表 = 通过（合法草稿态）
static func validate_table(d: Dictionary) -> Array[String]:
	var errs: Array[String] = []
	for k: Variant in d:
		var id := str(k)
		var def: Variant = (d as Dictionary)[k]
		var lines: Array = EventRunner.norm_dialog_lines(
			(def as Dictionary).get("lines", []) if typeof(def) == TYPE_DICTIONARY else [])
		if lines.is_empty():
			errs.append("对话 '%s' 无有效行" % id)
	return errs


## 新对话 id 自动编号（dlg_%03d，取首个空洞/顺延），重名防御
static func suggest_id(d: Dictionary) -> String:
	var n := 1
	while d.has("dlg_%03d" % n):
		n += 1
	return "dlg_%03d" % n


## 头像资源名目录（res://assets/portraits/ 下 .png 去扩展名；供编辑下拉，行值仍自由文本）
static func portrait_names() -> Array:
	var out: Array = []
	var dir := DirAccess.open("res://assets/portraits/")
	if dir == null:
		return out
	for f: String in dir.get_files():
		if f.get_extension() == "png":
			out.append(f.get_basename())
	out.sort()
	return out
