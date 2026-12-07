class_name UITheme
extends RefCounted
## 全局 UI 主题（P0：战场UI评审与优化方案 §七 的落点）：
## 字号三级体系 / 语义色 / 面板·按钮·徽章三类 StyleBox 的唯一出口。
## chrome 9-patch 贴图已落地（assets/ui/chrome/ 与 assets/ui/buttons/，
## 由 tools/slice_ui_sheet.py + apply_ui_names.py 从 ui_sheet_master.png 切出）：
## 9-patch 边距一律读 data/ui_atlas.json 的 nine_patch 字段，缺图时回退程序 StyleBoxFlat。
## 贴图加载统一 ×CHROME_TEX_SCALE（用户口径：0.4 倍后使用），采样走线性（apply_chrome）。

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

# ---- 字体角色（2026-12-07 实装三款像素字体，配置在 data/fonts.json）----
## 正文=正格点黑 16 / 标题=秋叶圆体 16 / 数字=缝合像素 12，缺字回退 Noto。
## 字体是全局主题默认，Label/Button 不写 font override 即得正文角色；
## 需要换角色的控件用 UITheme.apply_role_font(node, "title"/"numeric") 一处挂接。
static func role_font(role: String) -> Font:
	return FontRegistry.font_for(role)


static func apply_role_font(control: Control, role: String) -> void:
	FontRegistry.apply(control, role)


## 启动期挂默认主题字体（正文角色）。由 main / start_screen 的 _ready 调用一次。
static func install_fonts() -> void:
	FontRegistry.install_default()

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
const COLOR_TEAM_PLAYER := Color(0.45, 0.65, 1.0)        # 我方（蓝，承袭 info_drawer/forecast/tile_tip 既有色值）
const COLOR_TEAM_ENEMY := Color(1.0, 0.45, 0.4)          # 敌方（红，同上）
const COLOR_STAT_UP := Color(0.35, 0.80, 0.35)           # 属性提升数值（绿，承袭 buff 芯片增益绿框）
const COLOR_STAT_DOWN := Color(1.0, 0.45, 0.40)          # 属性削弱数值（红，承袭 buff 芯片减益红框）

# 圆角规范：面板 10 / 按钮 7 / 徽章 3（原 6/4/2 ×5/3）
const RADIUS_PANEL := 10
const RADIUS_BUTTON := 7
const RADIUS_BADGE := 3

# ---- chrome 贴图（已落地，替换即升级，同路径覆盖）----
const CHROME_ROOT := "res://assets/ui/chrome"
const BUTTONS_ROOT := "res://assets/ui/buttons"
const ATLAS_PATH := "res://data/ui_atlas.json"
## 贴图统一缩放（用户口径：整套图 0.4 倍后使用；边距/槽位等凡引用贴图像素处同口径换算）
const CHROME_TEX_SCALE := 0.4
## 内容边距 = 贴图 9-patch 边距 + 以下 padding（防文字贴边框）
const PAD_PANEL := Vector4(20, 14, 20, 14)    # 左 上 右 下
const PAD_BUTTON := Vector4(26, 10, 26, 10)

static var _chrome_cache: Dictionary = {}   # name -> Texture2D（null = 缺图走程序兜底）
static var _atlas: Dictionary = {}          # ui_atlas.json elements（懒加载一次）
static var _atlas_loaded := false


## chrome 贴图探活 + 0.4× 缩放：先 chrome/ 后 buttons/，存在返回缩放后的 Texture2D，
## 缺失返回 null（同会话缓存）。采样过滤不在此管，由 apply_chrome 挂到节点上。
static func chrome_texture(name: String) -> Texture2D:
	if _chrome_cache.has(name):
		return _chrome_cache[name]
	var tex: Texture2D = null
	for root in [CHROME_ROOT, BUTTONS_ROOT]:
		var path := "%s/%s.png" % [root, name]
		if AssetProbe.asset_exists(path) and ResourceLoader.exists(path):
			var full := ResourceLoader.load(path) as Texture2D
			var img := full.get_image() if full != null else null
			if img != null:
				if img.is_compressed():
					# 压缩格式（如 VRAM 导入）的 Image 不能 resize，先解码再转 RGBA8
					img = img.decompress() if img.has_method("decompress") else img
					img.convert(Image.FORMAT_RGBA8)
				img.resize(maxi(1, int(img.get_width() * CHROME_TEX_SCALE)),
					maxi(1, int(img.get_height() * CHROME_TEX_SCALE)), Image.INTERPOLATE_LANCZOS)
				tex = ImageTexture.create_from_image(img)
			else:
				tex = full
			break
	_chrome_cache[name] = tex
	return tex


## ui_atlas.json 懒加载（切图工具产出：用途/来源矩形/9-patch 边距）
static func _load_atlas() -> void:
	if _atlas_loaded:
		return
	_atlas_loaded = true
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(ATLAS_PATH))
	if parsed != null and parsed.has("elements"):
		_atlas = parsed["elements"]


## 9-patch 边距 [l, t, r, b]（贴图原始像素）：读 atlas；缺失/固定尺寸件返回 ZERO。
## 注意：这是原图坐标系的值，StyleBox 里使用时要 ×CHROME_TEX_SCALE（见 _chrome_style）。
static func _nine_patch(name: String) -> Vector4:
	_load_atlas()
	var e: Dictionary = _atlas.get(name, {})
	var m = e.get("nine_patch")
	if m == null:
		return Vector4.ZERO
	return Vector4(m[0], m[1], m[2], m[3])


## StyleBoxTexture 包装：texture_margin = atlas 边距 ×0.4（与贴图缩放同口径），
## content_margin = 边距 + pad（pad 为最终屏幕像素，不缩放）
static func _chrome_style(name: String, pad := PAD_PANEL) -> StyleBoxTexture:
	var st := StyleBoxTexture.new()
	st.texture = chrome_texture(name)
	var m := _nine_patch(name) * CHROME_TEX_SCALE
	st.texture_margin_left = m.x
	st.texture_margin_top = m.y
	st.texture_margin_right = m.z
	st.texture_margin_bottom = m.w
	st.content_margin_left = m.x + pad.x
	st.content_margin_top = m.y + pad.y
	st.content_margin_right = m.z + pad.z
	st.content_margin_bottom = m.w + pad.w
	return st


## 通用 chrome 面板：按 atlas 语义名取专属面板样式（背包/角色/装备/商店等），缺图回退浮层面板
static func chrome_panel_style(name: String, pad := PAD_PANEL) -> StyleBox:
	if chrome_texture(name) != null:
		return _chrome_style(name, pad)
	return panel_style()


## 浮层面板样式（文字密集的通用浮层：预估/帮助/存档/目标卡等）：
## 贴图：assets/ui/chrome/equipment_panel.png（不透明木框）；缺图回退程序 StyleBoxFlat。
## 注意：tooltip_panel（半透蓝底+顶标题带）不在此列——只经 tooltip_panel_style() 出口，
## 配合 TitledTip 组件把标题放进带内（见 tile_tip / character_status_panel 用法）。
static func panel_style(bg: Color = COLOR_PANEL_BG, border: Color = COLOR_PANEL_BORDER) -> StyleBox:
	if chrome_texture("equipment_panel") != null:
		return _chrome_style("equipment_panel", PAD_PANEL)
	var st := StyleBoxFlat.new()
	st.bg_color = bg
	st.set_border_width_all(3)
	st.border_color = border
	st.set_corner_radius_all(RADIUS_PANEL)
	# 浮层投影：13px 柔和黑影向下 5px——"这是浮层"的层次提示，全体浮层面板统一
	st.shadow_size = 13
	st.shadow_offset = Vector2(0, 5)
	st.shadow_color = Color(0, 0, 0, 0.40)
	st.content_margin_left = 20
	st.content_margin_right = 20
	st.content_margin_top = 13
	st.content_margin_bottom = 13
	return st


## 通用纯黑底板（2026-12-02 用户口径：行动槽大钮底图 = 通用黑色底图）：
## 程序 StyleBoxFlat，不查 chrome 贴图（equipment_panel 是木框 ≠ 黑底）；圆角/投影与面板族同口径
static func black_panel_style(bg := Color(0.0, 0.0, 0.0, 0.78)) -> StyleBoxFlat:
	var st := StyleBoxFlat.new()
	st.bg_color = bg
	st.set_corner_radius_all(RADIUS_PANEL)
	st.shadow_size = 10
	st.shadow_offset = Vector2(0, 4)
	st.shadow_color = Color(0, 0, 0, 0.35)
	return st


## 指令菜单样式：竖长竹节板（side_menu_panel，用户口径 D13：该件 = 菜单）；
## sub_panel_frame  reserved 给系统/信息窗口（攻略/机制说明，D14）。缺图回退程序 StyleBoxFlat
static func menu_panel_style() -> StyleBox:
	if chrome_texture("side_menu_panel") != null:
		return _chrome_style("side_menu_panel", PAD_PANEL)
	var st := StyleBoxFlat.new()
	st.bg_color = COLOR_MENU_BG
	st.set_corner_radius_all(RADIUS_PANEL)
	st.content_margin_left = 13
	st.content_margin_right = 13
	st.content_margin_top = 10
	st.content_margin_bottom = 10
	return st


## 贴图按钮四态：缺 normal 视为整套缺图返回空表；缺个别态用 normal 顶替
static func _texture_button_styles(base: String) -> Dictionary:
	if chrome_texture("%s_normal" % base) == null:
		return {}
	var styles := {}
	var base_style := _chrome_style("%s_normal" % base, PAD_BUTTON)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var n := "%s_%s" % [base, state]
		styles[state] = _chrome_style(n, PAD_BUTTON) if chrome_texture(n) != null else base_style
	return styles


## 主按钮（结束回合等强调操作）四态：btn_primary_*；缺图回退程序 StyleBoxFlat 四态
static func primary_button_styles() -> Dictionary:
	var styles := _texture_button_styles("btn_primary")
	if not styles.is_empty():
		return styles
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


## 次按钮（弱化操作）四态：btn_secondary_*；缺图沿用主按钮兜底
static func secondary_button_styles() -> Dictionary:
	var styles := _texture_button_styles("btn_secondary")
	if not styles.is_empty():
		return styles
	return primary_button_styles()


## 贴图按钮文字统一亮色（用户口径 A3）：常态亮白 / 悬停更亮 / 按下微暗 / 禁用灰。
## 字体走全局主题默认（正文角色），调用点零改动。
static func light_button_font(b: Button) -> void:
	b.add_theme_color_override("font_color", Color(0.95, 0.93, 0.88))
	b.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 0.96))
	b.add_theme_color_override("font_pressed_color", Color(0.88, 0.86, 0.80))
	b.add_theme_color_override("font_disabled_color", Color(0.55, 0.57, 0.55))


## 按钮文字超长时逐级缩字号（用户口径 E17）：布局一帧后按实际可用宽测量，
## 缩到 min_font 为止；clip_text 兜底防溢出。挂到 build 里建按钮处即可。
static func fit_button_text(b: Button, min_font := 16) -> void:
	b.clip_text = true
	var fn := func() -> void:
		if not b.is_inside_tree():
			return
		await b.get_tree().process_frame
		if not is_instance_valid(b):
			return
		var size: int = b.get_theme_font_size("font_size")
		var font: Font = b.get_theme_font("font")
		var sb: StyleBox = b.get_theme_stylebox("normal")
		var sb_l := sb.content_margin_left if sb != null else 0.0
		var sb_r := sb.content_margin_right if sb != null else 0.0
		var avail := b.size.x - sb_l - sb_r - 4.0
		while size > min_font and font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > avail:
			size -= 1
		if size != b.get_theme_font_size("font_size"):
			b.add_theme_font_size_override("font_size", size)
	if b.is_inside_tree():
		fn.call()
	else:
		b.tree_entered.connect(fn, CONNECT_ONE_SHOT)


## chrome 采样过滤：木纹铜饰贴图在像素风工程默认最近邻下会锯齿，
## 凡挂了 chrome 样式/贴图的节点调用本函数切线性（子节点继承；棋盘像素图不受影响）。
## Popup/PopupPanel 是 Window 不是 CanvasItem，走 Viewport 级默认过滤。
static func apply_chrome(node: Node) -> void:
	if node is Window:
		node.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR
	elif node is CanvasItem:
		node.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


## tooltip 专用底板：tooltip_panel（半透蓝底 + 顶部标题带）。
## 必须配合 TitledTip 组件使用（标题放进带内、正文从带下开始）；
## 小提示（高度吃不住顶带）请改用 sub_panel_frame 等无顶带件。
static func tooltip_panel_style() -> StyleBox:
	if chrome_texture("tooltip_panel") != null:
		return _chrome_style("tooltip_panel", PAD_PANEL)
	return panel_style()


## 资源条外框（血/蓝/经验，语义名 bar_hp / bar_mp / bar_exp；用户口径 C7：只用于
## 自身单位信息界面，战场单位脚下条另做）：Panel + 本样式，内部填充按 bar_fill_margins 内缩
static func bar_style(frame: String) -> StyleBox:
	if chrome_texture(frame) != null:
		return _chrome_style(frame, Vector4(8, 6, 8, 6))
	return panel_style()


## 资源条内部填充的边距（frame = bar_hp 等）：与 bar_style 配套（0.4 口径）
static func bar_fill_margins(frame: String) -> Vector4:
	var m := _nine_patch(frame) * CHROME_TEX_SCALE
	return Vector4(m.x + 8, m.y + 6, m.z + 8, m.w + 6)


## 简易资源条（2026-11-03 左区短槽定版：不用贴图外框，抽屉图刻槽即框）：
## 深底轨道 + ColorRect 填充 + 居中数字。进度由 fill.anchor_right 驱动（0~1）。
## 返回 {"panel", "fill", "text"}；Panel 不做子控件布局，anchor 驱动零干扰。
static func make_bar(color: Color) -> Dictionary:
	var p := Panel.new()
	p.set_anchors_preset(Control.PRESET_FULL_RECT)
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.05, 0.06, 0.05, 0.72)
	track.set_corner_radius_all(RADIUS_BADGE)
	p.add_theme_stylebox_override("panel", track)
	var fill := ColorRect.new()
	fill.set_anchors_preset(Control.PRESET_FULL_RECT)
	fill.color = Color(color, 0.92)
	fill.anchor_right = 0.0
	fill.offset_left = SPX(2)
	fill.offset_top = SPX(2)
	fill.offset_right = -SPX(2)
	fill.offset_bottom = -SPX(2)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(fill)
	var text := Label.new()
	text.add_theme_font_size_override("font_size", FONT_NOTE)
	text.add_theme_color_override("font_color", Color(0.92, 0.94, 0.92))
	text.set_anchors_preset(Control.PRESET_FULL_RECT)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(text)
	return {"panel": p, "fill": fill, "text": text}


## 图标芯片样式：深底衬图 + 可选语义边框（增益绿/减益红/技能琥珀）+ 2px 圆角
static func chip_style(bg: Color, border_color: Color) -> StyleBoxFlat:
	var st := StyleBoxFlat.new()
	st.bg_color = bg
	st.set_corner_radius_all(RADIUS_BADGE)
	if border_color.a > 0.0:
		st.border_color = border_color
		st.set_border_width_all(2)
	return st


# ---- 预留接口：名称/职业/属性名背景签（用户口径：后续会有专属背景 UI 图）----
## 三个工厂当前返回程序暗底签；美术图落盘后在对应工厂里改为 return _chrome_style("<语义名>")，
## 全部调用点（① 底部信息栏 / ② 角色信息界面的名称、职业、属性名标签）零改动。
static func name_plate_style() -> StyleBox:
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.10, 0.11, 0.10, 0.85)
	st.set_corner_radius_all(RADIUS_BADGE)
	st.content_margin_left = 10
	st.content_margin_right = 10
	st.content_margin_top = 2
	st.content_margin_bottom = 2
	return st


static func class_plate_style() -> StyleBox:
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.09, 0.10, 0.09, 0.75)
	st.set_corner_radius_all(RADIUS_BADGE)
	st.content_margin_left = 8
	st.content_margin_right = 8
	st.content_margin_top = 2
	st.content_margin_bottom = 2
	return st


static func stat_plate_style() -> StyleBox:
	return class_plate_style()


## 把标签包进背景签：返回 PanelContainer（水平收缩居中）；标签引用不变，后续改 text 零改动
static func plated(label: Label, style: StyleBox) -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.add_theme_stylebox_override("panel", style)
	p.add_child(label)
	return p


# ---- 贴图边缘处理材质（头像/图标通用）：圆角 + 边缘羽化 ----
## 圆角矩形 SDF + smoothstep 羽化，alpha 渐隐至 0；feather/radius 均为占贴图宽高的比例，
## 任意分辨率/贴图尺寸下视觉粗细一致。同参数共享同一 ShaderMaterial 实例。
const PORTRAIT_FEATHER := 0.60   # 边缘羽化带宽
const PORTRAIT_RADIUS := 0.30    # 圆角半径

const EDGE_FADE_SHADER_CODE := """
shader_type canvas_item;

uniform float feather : hint_range(0.0, 0.5) = 0.30;
uniform float radius : hint_range(0.0, 0.5) = 0.10;

void fragment() {
	vec2 d = abs(UV - vec2(0.5)) - vec2(0.5 - radius);
	float dist = length(max(d, vec2(0.0))) - radius;  // 圆角矩形有符号距离（内负外正）
	float w = max(feather * 0.5, 0.0001);             // smoothstep 半带宽 = feather/2
	COLOR.a *= 1.0 - smoothstep(-w, w, dist);
}
"""

static var _edge_fade_shader: Shader = null
static var _edge_fade_mats: Dictionary = {}   # "feather:radius" -> ShaderMaterial


## 边缘羽化 + 圆角材质：任何 TextureRect 一行 material = UITheme.make_edge_fade_material() 即可复用
static func make_edge_fade_material(feather := PORTRAIT_FEATHER, radius := PORTRAIT_RADIUS) -> ShaderMaterial:
	var key := "%.4f:%.4f" % [feather, radius]
	if _edge_fade_mats.has(key):
		return _edge_fade_mats[key]
	if _edge_fade_shader == null:
		_edge_fade_shader = Shader.new()
		_edge_fade_shader.code = EDGE_FADE_SHADER_CODE
	var m := ShaderMaterial.new()
	m.shader = _edge_fade_shader
	m.set_shader_parameter("feather", feather)
	m.set_shader_parameter("radius", radius)
	_edge_fade_mats[key] = m
	return m
