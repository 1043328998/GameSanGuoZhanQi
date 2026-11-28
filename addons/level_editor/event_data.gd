extends RefCounted
## 关卡事件编辑模型（2026-11-28 关卡事件二期收尾，方案 §5）：events 段的纯模型读写 + 校验。
## 刻意不用 class_name（addons 内部 preload 引用，同 level_data.gd 惯例），不依赖任何编辑器 API，
## headless 可测（scripts/tests/test_event_editor.gd）。
##
## 归一化 / 触发匹配 / 结构校验全部委托 EventRunner 静态层（游戏运行时同一实现，零双实现）；
## 本层只补"文档段级"语义：段读写（空段摘除保持 JSON 干净）、关卡单位 ref 收集（引用图谱）、
## 对话表 / 特效表 id 目录加载（data/dialogs.json / data/fx.json）。

const DIALOGS_PATH := "res://data/dialogs.json"
const FX_PATH := "res://data/fx.json"


## 读 events 段（缺省/非数组 = 空数组；宽容口径同 units 段）
static func get_events(doc: Dictionary) -> Array:
	var raw: Variant = doc.get("events", [])
	return raw if typeof(raw) == TYPE_ARRAY else []


## 写 events 段：空表摘段（与 mechanics/supply 等可选段同口径，JSON 不留 "events": []）；
## 非空整体替换。调用方负责 _mark_dirty 与保存落盘。
static func set_events(doc: Dictionary, events: Array) -> void:
	if events.is_empty():
		doc.erase("events")
	else:
		doc["events"] = events


## 关卡单位 ref 收集（units[].ref 去重保序）——校验引用图谱用（ActorID 定义处）
static func level_unit_refs(doc: Dictionary) -> Array:
	var out: Array = []
	for u: Variant in doc.get("units", []):
		if typeof(u) != TYPE_DICTIONARY:
			continue
		var r := str((u as Dictionary).get("ref", ""))
		if r != "" and not out.has(r):
			out.append(r)
	return out


## 对话表 id 目录（对话 id 下拉与校验同一份）
static func load_dialog_ids() -> Array:
	return _load_table_ids(DIALOGS_PATH)


## 特效注册表 id 目录（fx id 下拉与校验同一份）
static func load_fx_ids() -> Array:
	return _load_table_ids(FX_PATH)


static func _load_table_ids(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return (parsed as Dictionary).keys() if typeof(parsed) == TYPE_DICTIONARY else []


## 归一化（委托 EventRunner，编辑器与运行时同一份口径）
static func norm_events(doc: Dictionary) -> Array:
	return EventRunner.norm_events(get_events(doc))


## 校验：结构 + 引用图谱（关卡单位 refs / 对话表 / 特效表），返回错误描述列表（空 = 通过）。
## 与运行时 setup_events 的 validate 调用同参同语义。
static func validate(doc: Dictionary) -> Array[String]:
	return EventRunner.validate_events(norm_events(doc), level_unit_refs(doc),
		load_dialog_ids(), load_fx_ids())
