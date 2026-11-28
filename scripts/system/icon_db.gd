class_name IconDB
extends RefCounted
## 图标解析服务（底部抽屉图标接口，2026-10-31）：
## 全项目唯一"图标去哪拿"出口——技能/被动/buff/属性四类图标统一经本类解析，显示端禁止自拼路径。
## 三级回退链：assets/icons/<类别>/<id>.png → 生成占位图（make_placeholder_art.py --icons）→ 程序色块兜底（调用方绘制）。
## 存在性判定 = FileAccess.file_exists + ResourceLoader.exists 双探（台账 #14：内存缓存骗存在性）；
## 缓存键 path → Texture2D（null = 已探明缺失，走兜底），懒加载，首次请求才探文件。
##
## 类别目录：talents（天赋，按 talents.json id；_pool/ 为未启用备用池）/ skills（技能/被动共用，按技能 id）
## / buffs（按 buff id）/ stats（固定六枚 atk/def/range/move/hp_regen/mp_regen；technique 已随暴击体系移除 2026-11-20，
## hp_regen/mp_regen 两恢复槽图标 2026-11-28 补齐，占位图由 make_placeholder_art.py 生成，美术可同路径接管）。
## portraits（P1）：单位头像，assets/portraits/<sprite_id>.png 缺省由 characters/<sprite_id>_down.png
## 运行时派生空白资源（压暗 20% + 暗边标识），美术落盘正式图即自动接管——同路径替换，不改代码。

const ICONS_ROOT := "res://assets/icons"
const PORTRAITS_ROOT := "res://assets/portraits"    # 单位头像（P1：缺省由角色 down 帧自动派生，美术落盘即接管）
const CHARACTERS_ROOT := "res://assets/characters"  # 派生源：四向像素图
const CATEGORY_TALENTS := "talents"
const CATEGORY_SKILLS := "skills"
const CATEGORY_BUFFS := "buffs"
const CATEGORY_STATS := "stats"
## 属性图标固定六枚（底部抽屉属性网格用；id 即 stats 目录下的文件名）
const STAT_IDS: Array[String] = ["atk", "def", "range", "move", "hp_regen", "mp_regen"]  # technique 随暴击体系移除（2026-11-20）；两恢复槽 2026-11-28 补齐
# 头像派生参数（空白资源口径：与正式图同尺寸同接口，压暗 + 暗边标识"顶班"状态）
const PORTRAIT_SIZE := 96
const PORTRAIT_DARKEN := 0.80     # 派生头像压暗系数（正式图 1.0，一眼可辨）
const PORTRAIT_BORDER := 2        # 派生头像暗边宽度（px）

var _cache: Dictionary = {}  # path -> Texture2D（null = 已探明缺失，后续直接走兜底）
var _portrait_cache: Dictionary = {}  # id -> 派生头像 Texture2D（null = 源缺失；正式图经 _cache 命中，不重复派生）


## 图标文件路径（纯映射，不探文件）
func icon_path(category: String, id: String) -> String:
	return "%s/%s/%s.png" % [ICONS_ROOT, category, id]


## 解析图标：返回 Texture2D，缺失返回 null（调用方绘制程序色块兜底）。
## 空 id 防御性返回 null；类别不做白名单（目录即约定，未知目录自然落 null 兜底）。
## 值以 res:// 开头 = 完整资源路径（插件 IconField 手动选取产出），直通 resolve 不拼类别目录；
## 含 / 的相对值（如天赋 "_pool/<名>"）按约定拼类别目录（现状行为不变）；其余（emoji/裸 id）自然落 null 由调用方兜底
func get_icon(category: String, id: String) -> Texture2D:
	if id == "":
		return null
	if id.begins_with("res://"):
		return resolve(id)
	return resolve(icon_path(category, id))


## 策划表配置图标解析（2026-11-08）：显示端统一出口——icon 字段值优先（res:// / _pool / 类别目录裸 id），
## 解析不到贴图（emoji 或不存在的路径）再按 fallback_id 回退类别目录文件；仍缺失返回 null（调用方字形/首字兜底）。
## 技能/天赋/buff 各显示端一律经本函数，禁止散装 get_icon(category, 裸 id) 绕过配置值。
func get_configured(category: String, icon_value: String, fallback_id: String) -> Texture2D:
	if icon_value.strip_edges() != "":
		var tex := get_icon(category, icon_value)
		if tex != null:
			return tex
	return get_icon(category, fallback_id)


## 按完整路径解析（核心出口，get_icon 经此调用；测试可直验解析链而 icons/ 目录尚不存在）
func resolve(path: String) -> Texture2D:
	if _cache.has(path):
		return _cache[path]
	var tex: Texture2D = null
	if FileAccess.file_exists(path) and ResourceLoader.exists(path):
		tex = ResourceLoader.load(path) as Texture2D
	_cache[path] = tex  # 缓存结论（含 null），同会话内不重复探盘
	return tex


## 占位底色：id 哈希取色相（照抄 make_placeholder_art.py 的哈希取色，保证同 id 全会话颜色稳定），
## 类别微调明度做类别区分；兜底块在，正式图未到之前各图标颜色锚点不变
func placeholder_color(category: String, id: String) -> Color:
	var h := _hash01(id)
	var s := 0.52
	var v := 0.55
	match category:
		CATEGORY_TALENTS:
			v = 0.60
		CATEGORY_SKILLS:
			v = 0.58
		CATEGORY_BUFFS:
			v = 0.62
		CATEGORY_STATS:
			v = 0.48
	return Color.from_hsv(h, s, v)


## 展示首字：CJK/ASCII 安全取首个字符（与被动芯片同规则）；空串兜底 "?"
func first_char(display_name: String) -> String:
	if display_name.is_empty():
		return "?"
	return display_name.substr(0, 1)


## 图标字段值分类（2026-11-08，IconField 预览/校验与 headless 测试共用同一份判定，不再各自拼字符串）：
## 策划表 icon 字段是字符串，取值形态：空 / emoji 或任意非 ASCII 文本 / URL / res:// 完整路径 /
## 池内相对路径（天赋 "_pool/<名>"，拼类别目录解析）/ 裸 id（ASCII slug，按类别目录回退解析）
enum ValueKind { EMPTY, GLYPH, URL, RES_PATH, POOL_PATH, BARE_ID }

static func classify_value(raw: String) -> int:
	var t := raw.strip_edges()
	if t == "":
		return ValueKind.EMPTY
	if t.begins_with("http://") or t.begins_with("https://"):
		return ValueKind.URL
	if t.begins_with("res://"):
		return ValueKind.RES_PATH
	if t.contains("/"):
		return ValueKind.POOL_PATH
	for i: int in t.length():
		if t.unicode_at(i) > 127:
			return ValueKind.GLYPH
	return ValueKind.BARE_ID


# ---------------- 单位头像（ArtDB 泛化：portraits 类目，三级回退同图标） ----------------

## 头像文件路径（纯映射，不探文件）
func portrait_path(id: String) -> String:
	return "%s/%s.png" % [PORTRAITS_ROOT, id]


## 单位头像解析：portraits/<id>.png 正式图 → characters/<id>_down.png 运行时派生空白资源 → null。
## 值以 res:// 开头 = 完整资源路径（插件 IconField 手动选取产出），直通 resolve 不拼 portraits 目录。
## 派生 = 顶对齐居中正方形裁剪（保留头部信息）+ 最近邻放大 96 + 压暗 20% + 2px 暗边：
## 与正式图同接口同尺寸，美术把 PNG 丢进 portraits/ 即自动接管（同会话内已派生 id 沿用派生，重开生效）。
## id 传单位 sprite_id（职业 id），无贴图单位返回 null（调用方程序空白兜底）。
func get_portrait(id: String) -> Texture2D:
	if id == "":
		return null
	if id.begins_with("res://"):
		return resolve(id)
	var formal := resolve(portrait_path(id))  # 正式图优先（含存在性结论缓存）
	if formal != null:
		return formal
	if _portrait_cache.has(id):
		return _portrait_cache[id]
	var derived := _derive_portrait(id)
	_portrait_cache[id] = derived  # 缓存结论（含 null = 源缺失）
	return derived


## 从角色 down 帧派生 96×96 空白头像；源缺失或加载失败返回 null
func _derive_portrait(id: String) -> Texture2D:
	var src := "%s/%s_down.png" % [CHARACTERS_ROOT, id]
	if not FileAccess.file_exists(src) or not ResourceLoader.exists(src):
		return null
	var base := load(src) as Texture2D
	if base == null:
		return null
	var img := base.get_image()
	if img == null:
		return null
	# 居中正方形、顶对齐裁剪（像素角色头部在上半部），最近邻放大到 96×96
	var w := img.get_width()
	var h := img.get_height()
	var side := mini(w, h)
	img = img.get_region(Rect2i((w - side) / 2, 0, side, side))
	img.resize(PORTRAIT_SIZE, PORTRAIT_SIZE, Image.INTERPOLATE_NEAREST)
	# 压暗（占位资源视觉纪律：降明度区分正式图）+ 2px 暗边
	for y: int in PORTRAIT_SIZE:
		for x: int in PORTRAIT_SIZE:
			var px := img.get_pixel(x, y)
			if px.a > 0.0:
				img.set_pixel(x, y, px * PORTRAIT_DARKEN)
	var border_col := Color(0.08, 0.09, 0.08)
	for i: int in PORTRAIT_BORDER:
		img.fill_rect(Rect2i(i, i, PORTRAIT_SIZE - 2 * i, 1), border_col)
		img.fill_rect(Rect2i(i, PORTRAIT_SIZE - 1 - i, PORTRAIT_SIZE - 2 * i, 1), border_col)
		img.fill_rect(Rect2i(i, i, 1, PORTRAIT_SIZE - 2 * i), border_col)
		img.fill_rect(Rect2i(PORTRAIT_SIZE - 1 - i, i, 1, PORTRAIT_SIZE - 2 * i), border_col)
	return ImageTexture.create_from_image(img)


## id → [0,1) 稳定哈希（FNV-1a 简版：逐字符加权累加），同会话/跨会话结果一致
func _hash01(id: String) -> float:
	var acc := 0x811c9dc5
	for i: int in id.length():
		acc = int((acc ^ id.unicode_at(i)) * 0x01000193) & 0x7fffffff
	return float(acc % 100000) / 100000.0
