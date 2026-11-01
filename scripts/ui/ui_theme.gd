class_name UITheme
extends RefCounted
## 全局 UI 主题（P0：战场UI评审与优化方案 §七 的落点）：
## 字号三级体系 / 语义色 / 面板·按钮·徽章三类 StyleBox 的唯一出口。
## 全部程序绘制（StyleBoxFlat），后续美术 9-patch 贴图到位后在对应工厂函数里切换 StyleBoxTexture，
## 显示端调用点不用动。HUD/预估面板/GM 面板一律经本类取样式，禁止再散落内联 StyleBoxFlat。

# ---- 基准分辨率升级（2026-11-01）：648p → 1080p，UI 常量统一 ×5/3 ----
## 内联尺寸一律经 SPX()/S() 换算（保留原 648p 数值作参数，换算集中在一处）；
## const 定义处无法调用函数，故命名为预换算字面量，改动时与 SPX 口径保持一致。
const UI_SCALE := 5.0 / 3.0

static func S(v: float) -> float:
	return v * UI_SCALE

static func SPX(v: float) -> int:
	return int(round(v * UI_SCALE))

# ---- 字号体系（原 648p：12 注记 / 14 正文 / 18 强调 / 24 标题 → ×5/3）----
const FONT_NOTE := 20
const FONT_BODY := 23
const FONT_EMPH := 30
const FONT_TITLE := 40

# ---- 语义色（与棋盘高亮/血条同族，不新增色相）----
const COLOR_PANEL_BG := Color(0.05, 0.06, 0.05, 0.93)    # 浮层面板底（方案：rgba(13,16,13,.93)）
const COLOR_MENU_BG := Color(0.08, 0.10, 0.08, 0.92)     # 指令菜单底（较面板略亮区分层级）
const COLOR_PANEL_BORDER := Color(0.30, 0.33, 0.30)      # 面板描边（沿用分隔线色系）
const COLOR_TEXT := Color(0.92, 0.94, 0.92)
const COLOR_TEXT_DIM := Color(0.62, 0.65, 0.62)
const COLOR_PRIMARY := Color(0.85, 0.62, 0.20)           # 主按钮琥珀（承袭技能芯片色）
const COLOR_PRIMARY_HOVER := Color(0.95, 0.72, 0.28)
const COLOR_PRIMARY_TEXT := Color(0.12, 0.09, 0.04)      # 琥珀底上的深字
const COLOR_DISABLED := Color(0.35, 0.37, 0.35)

# 圆角规范：面板 10 / 按钮 7 / 徽章 3（原 6/4/2 ×5/3）
const RADIUS_PANEL := 10
const RADIUS_BUTTON := 7
const RADIUS_BADGE := 3

# P2 贴图替换接入（chrome 钩子）：美术把 9-patch PNG 放进 res://assets/ui/chrome/<name>.png
# 即自动接管对应样式（同路径替换，调用点零改动）；缺图时一律回退程序 StyleBoxFlat。
const CHROME_ROOT := "res://assets/ui/chrome"
# 贴图 9-patch 边距（content margin，按视觉规范：面板 20/13、按钮 30/13，原 12/8、18/8 ×5/3）
const CHROME_MARGIN_PANEL := Vector4(20, 13, 20, 13)   # 左 上 右 下
const CHROME_MARGIN_PRIMARY := Vector4(30, 13, 30, 13)


## chrome 贴图探活：存在返回 Texture2D，缺失返回 null（缓存结论，同会话不重复探盘）
static var _chrome_cache: Dictionary = {}  # name -> Texture2D（null = 缺图走程序兜底）


## 探活 + 加载 assets/ui/chrome/<name>.png（静态版 resolve，供静态工厂函数用）
static func chrome_texture(name: String) -> Texture2D:
	if _chrome_cache.has(name):
		return _chrome_cache[name]
	var path := "%s/%s.png" % [CHROME_ROOT, name]
	var tex: Texture2D = null
	if FileAccess.file_exists(path) and ResourceLoader.exists(path):
		tex = ResourceLoader.load(path) as Texture2D
	_chrome_cache[name] = tex
	return tex


## StyleBoxTexture 包装：9-patch 边距 = content margin（左/上/右/下），无圆角依赖
static func _chrome_style(name: String, margin: Vector4) -> StyleBoxTexture:
	var st := StyleBoxTexture.new()
	st.texture = chrome_texture(name)
	st.texture_margin_left = margin.x
	st.texture_margin_top = margin.y
	st.texture_margin_right = margin.z
	st.texture_margin_bottom = margin.w
	st.content_margin_left = margin.x
	st.content_margin_top = margin.y
	st.content_margin_right = margin.z
	st.content_margin_bottom = margin.w
	return st


## 浮层面板样式：抽屉/预估面板/GM 面板通用（深色底 + 细描边 + 6px 圆角 + 投影）
## P2：优先 assets/ui/chrome/panel.png（9-patch），缺图回退程序 StyleBoxFlat
static func panel_style(bg: Color = COLOR_PANEL_BG, border: Color = COLOR_PANEL_BORDER) -> StyleBox:
	var tex := chrome_texture("panel")
	if tex != null:
		return _chrome_style("panel", CHROME_MARGIN_PANEL)
	var st := StyleBoxFlat.new()
	st.bg_color = bg
	st.set_border_width_all(3)
	st.border_color = border
	st.set_corner_radius_all(RADIUS_PANEL)
	# P2 浮层投影：13px 柔和黑影向下 5px——"这是浮层"的层次提示，全体浮层面板统一
	st.shadow_size = 13
	st.shadow_offset = Vector2(0, 5)
	st.shadow_color = Color(0, 0, 0, 0.40)
	st.content_margin_left = 20
	st.content_margin_right = 20
	st.content_margin_top = 13
	st.content_margin_bottom = 13
	return st


## 指令菜单样式：比浮层略亮的深色底（旧 command_panel 视觉收编）
## P2：assets/ui/chrome/menu_panel.png 落盘即接管（缺图回退程序 StyleBoxFlat）
static func menu_panel_style() -> StyleBox:
	if chrome_texture("menu_panel") != null:
		return _chrome_style("menu_panel", CHROME_MARGIN_PANEL)
	var st := StyleBoxFlat.new()
	st.bg_color = COLOR_MENU_BG
	st.set_corner_radius_all(RADIUS_PANEL)
	st.content_margin_left = 13
	st.content_margin_right = 13
	st.content_margin_top = 10
	st.content_margin_bottom = 10
	return st


## 主按钮（结束回合）四态样式：大色块琥珀，悬停提亮，禁用灰
## P2：assets/ui/chrome/primary_button{,_hover,_pressed,_disabled}.png 落盘即接管对应态（缺哪个态用 normal 贴图顶替）
static func primary_button_styles() -> Dictionary:
	if chrome_texture("primary_button") != null:
		var base := _chrome_style("primary_button", CHROME_MARGIN_PRIMARY)
		var hover := base
		if chrome_texture("primary_button_hover") != null:
			hover = _chrome_style("primary_button_hover", CHROME_MARGIN_PRIMARY)
		var pressed := base
		if chrome_texture("primary_button_pressed") != null:
			pressed = _chrome_style("primary_button_pressed", CHROME_MARGIN_PRIMARY)
		var disabled_tex := base
		if chrome_texture("primary_button_disabled") != null:
			disabled_tex = _chrome_style("primary_button_disabled", CHROME_MARGIN_PRIMARY)
		return {"normal": base, "hover": hover, "pressed": pressed, "disabled": disabled_tex}
	var normal := StyleBoxFlat.new()
	normal.bg_color = COLOR_PRIMARY
	normal.set_corner_radius_all(RADIUS_BUTTON)
	normal.content_margin_left = 30
	normal.content_margin_right = 30
	normal.content_margin_top = 13
	normal.content_margin_bottom = 13
	var hover := StyleBoxFlat.new()
	hover.bg_color = COLOR_PRIMARY_HOVER
	hover.set_corner_radius_all(RADIUS_BUTTON)
	hover.content_margin_left = 30
	hover.content_margin_right = 30
	hover.content_margin_top = 13
	hover.content_margin_bottom = 13
	var pressed := StyleBoxFlat.new()
	pressed.bg_color = COLOR_PRIMARY * 0.85
	pressed.set_corner_radius_all(RADIUS_BUTTON)
	pressed.content_margin_left = 30
	pressed.content_margin_right = 30
	pressed.content_margin_top = 13
	pressed.content_margin_bottom = 13
	var disabled := StyleBoxFlat.new()
	disabled.bg_color = COLOR_DISABLED
	disabled.set_corner_radius_all(RADIUS_BUTTON)
	disabled.content_margin_left = 30
	disabled.content_margin_right = 30
	disabled.content_margin_top = 13
	disabled.content_margin_bottom = 13
	return {"normal": normal, "hover": hover, "pressed": pressed, "disabled": disabled}


## 图标芯片样式：深底衬图 + 可选语义边框（增益绿/减益红/技能琥珀）+ 2px 圆角
static func chip_style(bg: Color, border_color: Color) -> StyleBoxFlat:
	var st := StyleBoxFlat.new()
	st.bg_color = bg
	st.set_corner_radius_all(RADIUS_BADGE)
	if border_color.a > 0.0:
		st.border_color = border_color
		st.set_border_width_all(2)
	return st
