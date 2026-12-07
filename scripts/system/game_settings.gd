class_name GameSettings
extends RefCounted
## 全局游戏设置（2026-12-04 启动界面选项批次）：音量三项（主/音乐/音效）持久化到
## user://game_settings.json（与存档/GM/界面设置互不相干，同 save_system 的 settings 纪律）。
## 缺省：master 0.8 / bgm 0.7 / sfx 0.8；读取容错（无档/脏数据逐项回退缺省）。
## 应用口径：确保 AudioServer 总线存在（Master 自带，BGM/SFX 运行时补齐）后写线性音量，
## 0 值顺带静音（linear_to_db(0) = -inf 不如显式 mute 干净）。
## 工程当前尚无音频播放器——设置对后续接入的 AudioStreamPlayer 即时生效（按总线分组即受控），
## 启动界面 _ready 即应用一次，保证任意入口音量一致。

const PATH := "user://game_settings.json"
const BUS_MASTER := "Master"
const BUS_BGM := "BGM"
const BUS_SFX := "SFX"
const DEFAULTS := {"master": 0.8, "bgm": 0.7, "sfx": 0.8}


## 读取设置全文（缺省合并）；无档/解析失败/字段脏逐项回退 DEFAULTS
static func load_settings() -> Dictionary:
	var out: Dictionary = DEFAULTS.duplicate()
	if not FileAccess.file_exists(PATH):
		return out
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return out
	for k: String in DEFAULTS:
		var v: Variant = (data as Dictionary).get(k, DEFAULTS[k])
		if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			out[k] = clampf(float(v), 0.0, 1.0)
	return out


## 整档写入（调用方先 load 改键再回写，保留将来新增的设置项）
static func save_settings(settings: Dictionary) -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		push_error("游戏设置写入失败: " + PATH)
		return
	f.store_string(JSON.stringify(settings, "  "))
	f.close()


## 读取单键音量（0.0~1.0 线性）
static func volume(key: String) -> float:
	return float(load_settings().get(key, DEFAULTS.get(key, 0.8)))


## 改单键音量：读-改-写盘后即时应用（选项面板拖动滑杆实时反馈口径）
static func set_volume(key: String, linear: float) -> void:
	if not DEFAULTS.has(key):
		return
	var settings := load_settings()
	settings[key] = clampf(linear, 0.0, 1.0)
	save_settings(settings)
	apply()


## 应用全部音量到 AudioServer：总线缺失先补（BGM/SFX），再逐总线写音量/静音
static func apply() -> void:
	_ensure_bus(BUS_BGM)
	_ensure_bus(BUS_SFX)
	var settings := load_settings()
	_apply_bus(BUS_MASTER, float(settings["master"]))
	_apply_bus(BUS_BGM, float(settings["bgm"]))
	_apply_bus(BUS_SFX, float(settings["sfx"]))


## 总线不存在则追加到最后（幂等）
static func _ensure_bus(bus: String) -> void:
	if AudioServer.get_bus_index(bus) == -1:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)


## 单总线写音量：0 值显式静音，正值解除静音并按线性值转 dB（下限 0.0001 防 -inf）
static func _apply_bus(bus: String, linear: float) -> void:
	var idx := AudioServer.get_bus_index(bus)
	if idx == -1:
		return
	if linear <= 0.0:
		AudioServer.set_bus_volume_db(idx, linear_to_db(0.0001))
		AudioServer.set_bus_mute(idx, true)
	else:
		AudioServer.set_bus_mute(idx, false)
		AudioServer.set_bus_volume_db(idx, linear_to_db(clampf(linear, 0.0, 1.0)))
