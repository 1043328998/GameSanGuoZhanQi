class_name IconDB
extends RefCounted
## 图标解析服务（底部抽屉图标接口，2026-10-31）：
## 全项目唯一"图标去哪拿"出口——技能/被动/buff/属性四类图标统一经本类解析，显示端禁止自拼路径。
## 三级回退链：assets/icons/<类别>/<id>.png → 生成占位图（make_placeholder_art.py --icons）→ 程序色块兜底（调用方绘制）。
## 存在性判定 = FileAccess.file_exists + ResourceLoader.exists 双探（台账 #14：内存缓存骗存在性）；
## 缓存键 path → Texture2D（null = 已探明缺失，走兜底），懒加载，首次请求才探文件。
##
## 类别目录：skills（技能/被动共用，按技能 id）/ buffs（按 buff id）/ stats（固定五枚 atk/def/technique/move/range）。

const ICONS_ROOT := "res://assets/icons"
const CATEGORY_SKILLS := "skills"
const CATEGORY_BUFFS := "buffs"
const CATEGORY_STATS := "stats"
## 属性图标固定五枚（底部抽屉属性网格用；id 即 stats 目录下的文件名）
const STAT_IDS: Array[String] = ["atk", "def", "technique", "move", "range"]

var _cache: Dictionary = {}  # path -> Texture2D（null = 已探明缺失，后续直接走兜底）


## 图标文件路径（纯映射，不探文件）
func icon_path(category: String, id: String) -> String:
	return "%s/%s/%s.png" % [ICONS_ROOT, category, id]


## 解析图标：返回 Texture2D，缺失返回 null（调用方绘制程序色块兜底）。
## 空 id 防御性返回 null；类别不做白名单（目录即约定，未知目录自然落 null 兜底）
func get_icon(category: String, id: String) -> Texture2D:
	if id == "":
		return null
	return resolve(icon_path(category, id))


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


## id → [0,1) 稳定哈希（FNV-1a 简版：逐字符加权累加），同会话/跨会话结果一致
func _hash01(id: String) -> float:
	var acc := 0x811c9dc5
	for i: int in id.length():
		acc = int((acc ^ id.unicode_at(i)) * 0x01000193) & 0x7fffffff
	return float(acc % 100000) / 100000.0
