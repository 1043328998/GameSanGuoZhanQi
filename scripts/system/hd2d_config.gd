class_name HD2DConfig
extends RefCounted
## HD2D 渲染配置唯一加载入口（单源 = res://data/hd2d.json）。
## 沿用 TextDB 回退哲学：文件缺失 / JSON 坏值 / 字段类型错 → 逐项回退安全默认，
## 游戏不因配置问题崩。安全默认 = enabled=false（保持无光照的原始画面）。
## 平台分级：Web 保留光照、禁阴影、禁后处理（用户 2026-12-07 拍板）。

const CONFIG_PATH := "res://data/hd2d.json"

var enabled := false
var is_web := false

var light_direction_degrees := -35.0
var light_color := Color(1.0, 0.94, 0.84)
var energy_pc := 1.4
var energy_web := 1.0

var strength_default := 0.5
var _strength_by_category := {}
var _layers := {}
var web_fallback := "keep_light_no_shadow"
var shadow_enabled_pc := false   # M4 接遮挡体后再开；Web 恒关
var density_contract := {}

# M4 后处理（保守默认：关闭）
var pp_enabled := false
var pp_web_enabled := false      # Web 默认禁后处理（用户 2026-12-07 裁定）
var pp_tint_color := Color(0.42, 0.30, 0.16)
var pp_tint_amount := 0.12
var pp_vignette_amount := 0.28
var pp_vignette_radius := 0.85

var _loaded := false


func load_config() -> void:
	is_web = OS.has_feature("web")
	_loaded = true
	if not FileAccess.file_exists(CONFIG_PATH):
		push_warning("HD2D 配置不存在，使用安全默认（关闭光照）: " + CONFIG_PATH)
		_reset_to_defaults()
		return
	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if f == null:
		push_warning("HD2D 配置无法打开，使用安全默认")
		_reset_to_defaults()
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed == null or typeof(parsed) != TYPE_DICTIONARY:
		push_warning("HD2D 配置解析失败，使用安全默认")
		_reset_to_defaults()
		return
	var d: Dictionary = parsed
	enabled = _as_bool(d.get("enabled", false), false)

	var light: Dictionary = _as_dict(d.get("light", {}))
	light_direction_degrees = _as_float(light.get("direction_degrees", -35.0), -35.0)
	light_color = _as_color(light.get("color", [1.0, 0.94, 0.84]), Color(1.0, 0.94, 0.84))
	energy_pc = _as_float(light.get("energy_pc", 1.4), 1.4)
	energy_web = _as_float(light.get("energy_web", 1.0), 1.0)

	var strength: Dictionary = _as_dict(d.get("strength", {}))
	strength_default = _as_float(strength.get("default", 0.5), 0.5)
	_strength_by_category = strength.duplicate(true)

	var layers: Dictionary = _as_dict(d.get("layers", {}))
	_layers = layers.duplicate(true)

	web_fallback = str(d.get("web_fallback", "keep_light_no_shadow"))
	var shadow: Dictionary = _as_dict(d.get("shadow", {}))
	shadow_enabled_pc = _as_bool(shadow.get("enabled_pc", false), false)

	density_contract = _as_dict(d.get("density_contract", {}))

	var pp: Dictionary = _as_dict(d.get("postprocess", {}))
	pp_enabled = _as_bool(pp.get("enabled", false), false)
	pp_web_enabled = _as_bool(pp.get("web_enabled", false), false)
	pp_tint_color = _as_color(pp.get("tint_color", [0.42, 0.30, 0.16]), Color(0.42, 0.30, 0.16))
	pp_tint_amount = _as_float(pp.get("tint_amount", 0.12), 0.12)
	pp_vignette_amount = _as_float(pp.get("vignette_amount", 0.28), 0.28)
	pp_vignette_radius = _as_float(pp.get("vignette_radius", 0.85), 0.85)


func _reset_to_defaults() -> void:
	enabled = false
	light_direction_degrees = -35.0
	light_color = Color(1.0, 0.94, 0.84)
	energy_pc = 1.4
	energy_web = 1.0
	strength_default = 0.5
	_strength_by_category = {}
	_layers = {}
	web_fallback = "keep_light_no_shadow"
	shadow_enabled_pc = false
	density_contract = {}
	pp_enabled = false
	pp_web_enabled = false
	pp_tint_color = Color(0.42, 0.30, 0.16)
	pp_tint_amount = 0.12
	pp_vignette_amount = 0.28
	pp_vignette_radius = 0.85


## 后处理是否启用：Web 需 pp_web_enabled 显式开启（默认禁）；PC 看 pp_enabled
func postprocess_enabled() -> bool:
	if not enabled:
		return false
	return pp_web_enabled if is_web else pp_enabled

## 当前平台实际使用的光源能量
func energy() -> float:
	return energy_web if is_web else energy_pc


## 阴影开关：M1 恒关（无遮挡体），M4 开 PC；Web 永远禁
func shadow_enabled() -> bool:
	if is_web:
		return false
	return shadow_enabled_pc


## 该层是否启用（缺省 false = 保守不挂）
func layer_enabled(category: String) -> bool:
	return _as_bool(_layers.get(category, false), false)


## 该层法线强度（缺项回退 default）
func strength_for(category: String) -> float:
	return _as_float(_strength_by_category.get(category, strength_default), strength_default)


func is_loaded() -> bool:
	return _loaded


# ---- 容错解析：坏值逐项回退，绝不抛错 ----

static func _as_bool(v: Variant, fallback: bool) -> bool:
	if typeof(v) == TYPE_BOOL:
		return v
	return fallback


static func _as_float(v: Variant, fallback: float) -> float:
	match typeof(v):
		TYPE_FLOAT, TYPE_INT:
			return float(v)
		TYPE_STRING:
			var f := str(v).to_float()
			return f if not is_nan(f) else fallback
	return fallback


static func _as_dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}


static func _as_color(v: Variant, fallback: Color) -> Color:
	if typeof(v) != TYPE_ARRAY or (v as Array).size() < 3:
		return fallback
	var a: Array = v
	var c := Color(
		_as_float(a[0], fallback.r),
		_as_float(a[1], fallback.g),
		_as_float(a[2], fallback.b),
		1.0
	)
	return c
