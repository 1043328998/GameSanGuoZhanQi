class_name FontRegistry
extends RefCounted
## 字体注册表（UI 字体的唯一出口）：按语义角色取字体，缺字自动回退 Noto Sans SC。
##
## 配置：data/fonts.json —— roles.<role>.file / antialiasing / subpixel_positioning。
## 像素字体一律 antialiasing=none + subpixel_positioning=disabled，保证点阵锐利；
## 回退链末尾挂 Noto，避免生僻字/符号在上述 16px 点阵字体里缺字变成方框。
##
## 读取失败（配置文件坏 / TTF 缺失）不崩：静默回退到 Noto，再回退引擎默认字体。
## 所有 Font 实例按路径缓存，避免每处 Label 重复 load 造成显存浪费。

const CONFIG_PATH := "res://data/fonts.json"
const FALLBACK_PATH := "res://assets/fonts/subset/NotoSansSC-Regular.ttf"

static var _config: Dictionary = {}
static var _loaded := false
static var _cache: Dictionary = {}          # path -> Font（null 表示加载失败，不重复尝试）
static var _fallback_cache: Dictionary = {} # "aa|sub" -> Font（带 Noto 回退的兜底字体）

static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(CONFIG_PATH):
		push_warning("[FontRegistry] 缺配置 %s，全部字体走 Noto 回退" % CONFIG_PATH)
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH))
	if parsed is Dictionary:
		_config = parsed
	else:
		push_warning("[FontRegistry] 配置不是对象：%s" % CONFIG_PATH)


## 语义角色 → 字体路径。未知角色回退配置里的 fallback 路径。
static func path_for(role: String) -> String:
	_ensure_loaded()
	var roles: Dictionary = _config.get("roles", {})
	var entry = roles.get(role)
	if entry is Dictionary:
		var p: String = String(entry.get("file", ""))
		if not p.is_empty():
			return p
	return String(_config.get("fallback", FALLBACK_PATH))


static func _enum_aa(name: String) -> int:
	if name == "none":
		return TextServer.FONT_ANTIALIASING_NONE
	if name == "lcd":
		return TextServer.FONT_ANTIALIASING_LCD
	return TextServer.FONT_ANTIALIASING_GRAY


static func _enum_sub(name: String) -> int:
	if name == "auto":
		return TextServer.SUBPIXEL_POSITIONING_AUTO
	if name == "one_half":
		return TextServer.SUBPIXEL_POSITIONING_ONE_HALF
	if name == "one_quarter":
		return TextServer.SUBPIXEL_POSITIONING_ONE_QUARTER
	return TextServer.SUBPIXEL_POSITIONING_DISABLED


## 构造/取缓存 FontFile：设置抗锯齿与子像素，并挂 Noto 作回退链。
static func _build(path: String, aa: int, sub: int) -> Font:
	if _cache.has(path):
		return _cache[path]
	var font: Font = null
	if ResourceLoader.exists(path):
		var loaded = ResourceLoader.load(path)
		if loaded is Font:
			font = loaded
	if font == null:
		_cache[path] = null
		return null
	# 运行时属性设在共享的 FontFile 上（Godot 4 允许），不落盘、不改 .import。
	if font is FontFile:
		font.antialiasing = aa
		font.subpixel_positioning = sub
		font.hinting = TextServer.HINTING_NONE
		font.allow_system_fallback = false
		var fb := _plain_font(FALLBACK_PATH)
		if fb != null:
			font.fallbacks = [fb]
	_cache[path] = font
	return font


## 不挂回退链的裸字体（用于回退链本身，避免自引用）。
static func _plain_font(path: String) -> Font:
	if _cache.has(path):
		return _cache[path]
	var font: Font = null
	if ResourceLoader.exists(path):
		var loaded = ResourceLoader.load(path)
		if loaded is Font:
			font = loaded
	if font is FontFile:
		font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
		font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
		font.hinting = TextServer.HINTING_NORMAL
		font.allow_system_fallback = true
	_cache[path] = font
	return font


## 按语义角色取字体：body / title / numeric。
static func font_for(role: String) -> Font:
	_ensure_loaded()
	var roles: Dictionary = _config.get("roles", {})
	var entry = roles.get(role)
	if entry is Dictionary:
		var path: String = String(entry.get("file", ""))
		var aa := _enum_aa(String(entry.get("antialiasing", "gray")))
		var sub := _enum_sub(String(entry.get("subpixel_positioning", "auto")))
		var f := _build(path, aa, sub)
		if f != null:
			return f
	# 角色缺失 / 加载失败 → Noto
	var fb := _plain_font(FALLBACK_PATH)
	if fb != null:
		return fb
	return ThemeDB.get_default_theme().default_font


## 把字体挂到 Label/Button 等 Control 上；字号仍由调用方按 UITheme 体系指定。
static func apply(control: Control, role: String) -> void:
	control.add_theme_font_override("font", font_for(role))


## 默认主题字体（正文角色）。主题级挂接一次，全局文本统一走像素字体。
static func install_default() -> void:
	_ensure_loaded()
	var install: Dictionary = _config.get("install", {})
	var role := String(install.get("default_role", "body"))
	var f := font_for(role)
	if f != null:
		ThemeDB.get_default_theme().default_font = f


## 供 --check 用的配置体检：返回问题描述数组（空 = 健康）。
static func validate() -> Array[String]:
	_ensure_loaded()
	var issues: Array[String] = []
	var roles: Dictionary = _config.get("roles", {})
	if roles.is_empty():
		issues.append("fonts.json: roles 为空")
	for role in roles:
		var entry = roles[role]
		if not (entry is Dictionary):
			issues.append("fonts.json: 角色 %s 不是对象" % role)
			continue
		var path := String(entry.get("file", ""))
		if path.is_empty() or not ResourceLoader.exists(path):
			issues.append("字体角色 %s: 文件不存在 %s" % [role, path])
	if not ResourceLoader.exists(FALLBACK_PATH):
		issues.append("回退字体不存在 %s" % FALLBACK_PATH)
	return issues
