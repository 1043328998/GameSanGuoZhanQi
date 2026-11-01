class_name Unit
extends Area2D
## 单位：纯色块 + HP 标签，属性与关卡 JSON 一一对应
## Stage 2.5 美术接入层：贴图存在时以 Sprite2D 替换色块本体（选中框/HP标签/状态条保留），
## 缺失时回退 ColorRect 色块——任何情况下游戏永远可运行。
## 贴图回退链（assets/characters/，32×32 PNG，每张独立判断）：
##   left  : <id>_left → <id>_side(水平翻转) → <id>_down → <id>.png
##   right : <id>_right → <id>_side(原图)     → <id>_down → <id>.png
##   up    : <id>_up    → <id>_down           → <id>_side → <id>.png
##   down  : <id>_down  → <id>_side                       → <id>.png
## 全链缺失 → 回退色块。朝向只在有方向贴图时有视觉效果，色块回退时不影响任何逻辑。

const COLOR_PLAYER := Color(0.29, 0.56, 0.85)  # 玩家：蓝
const COLOR_ENEMY := Color(0.85, 0.33, 0.29)   # 敌人：红
# P3 敌我识别三层冗余（职业图标芯片 + 血条填充分阵营 + 血条外框分阵营；芯片边框/条底用本体队伍色同族）
const HP_FILL_PLAYER := Color(0.35, 0.85, 0.40)  # 己方血条填充：绿（"绿=血"直觉保留给己方；提亮一档衬暗底）
const HP_FILL_ENEMY := Color(0.92, 0.34, 0.28)   # 敌方血条填充：红（火纹式"填充色=阵营"）
const HP_FRAME_PLAYER := Color(0.10, 0.20, 0.34)  # 己方条底：暗蓝（亮蓝底吃绿填充对比，压暗成"暗底+亮填充"）
const HP_FRAME_ENEMY := Color(0.36, 0.12, 0.10)   # 敌方条底：暗红（同口径；空血段暗底，数字右对齐常驻其上）
# 单位贴图目录与像素基准（四向像素战棋基准 32×32，允许只交侧面一张自动翻转）
const CHAR_DIR := "res://assets/characters/"
const TEX_SIZE := 32

# 四向朝向（像素战棋标准四方向；默认 DOWN 面向玩家）
enum Facing { UP, DOWN, LEFT, RIGHT }

var team := "player"     # player / enemy
var unit_name := "单位"
var hp := 10
var max_hp := 10
var move := 3            # 移动力（每回合最多移动格数）
var atk := 5             # 攻击力
var def := 0             # 防御力
var range := 1           # 攻击距离（到目标 footprint 最近边缘的曼哈顿间隙，单位：格）
var moved := false       # 本回合是否已移动过
var technique := 5       # 技巧（影响暴击率——与目标技巧的差值决定暴击率；高技巧 = 高暴击低被暴击）
var cls_name := ""       # 职业名（class 制单位在属性面板显示，空 = 无职业/手动数值）
var level := 1           # 等级（class 制成长公式用）
# 体型（Stage 2.6 多体型系统）：1=1×1、2=2×2、3=3×3，锚点 = 占用矩形的左上角格。
# 单位 position 语义不变（= 锚点格中心）；**不支持旋转**（轴对齐矩形），非法值钳制到 1~3
var size := 1
var skills: Array = []   # 已装备技能 id 列表（对应 data/skills.json）
var cooldowns: Dictionary = {}  # 技能 id -> 剩余冷却回合数（0 表示可用）
var mp := 0              # 当前法力值
var max_mp := 0          # 法力上限（0 = 无蓝条，不创建 MP 显示）
var mp_regen_bonus := 0  # 被动 mp_regen 累加值（main.gd 回蓝公式用）
var buffs: Array = []    # 进行中的 BattleBuff 实例（阶段 B）：属性修正经 eff_* 读取，不改基础值

var cell_size := 64

# Stage 2.5 美术接入层状态
var facing: int = Facing.DOWN   # 当前朝向（移动/攻击时由 main.gd 更新）
var sprite_id := ""             # 贴图基名 = 职业 class id（如 "mage"），空 = 无贴图走色块回退

# ---- 兵种职业设定 v2：专属能力支撑字段 ----
var class_id := ""          # 职业 id（classes.json 的 id，能力表 abilities.json 的 key；工厂写入）
var talents := {}           # 已解锁天赋 id -> rank（data/talents.json；level_kit 达成档位自动授予，
							# 同天赋跨档取最高 rank = 升级语义；无 ranks 的天赋恒为 1）
var moved_cells := 0        # 本回合已移动格数（冲锋/不动增幅能力用；回合开始复位）
var re_action_used := false # 武术家再行动已用过（每回合1次；回合开始复位）
var re_action_pending := false # 再行动已授予、下一次攻击/技能伤害降低（出手后清除）
var canto := false          # 弓骑兵突击移动态：可继续移动但不可攻击/技能（待机后清除）

var _body: ColorRect
var _border_segs: Array[ColorRect] = []  # 选中框 = footprint 四边细框（Stage 2.6：大单位沿外轮廓高亮）
var _info_border_segs: Array[ColorRect] = []  # 信息查看白框：与黄框同几何四边细框，独立开关/颜色
var _info_backing: ColorRect       # 信息查看衬底（P1）：footprint 范围深色半透明底，与白框同步显隐
var _selected := false              # 行动选中（黄框）状态——白框优先级判定用
var info_highlighted := false       # 信息查看白框开关（被行动选中时由 _refresh_info_border 压制）
var _pulse_t := 0.0                 # 选中呼吸动画相位（P1：选中框透明度正弦脉动）
var _hp_text: Label           # HP 数字（P2：画进 HP 条内，白字黑描边——头顶大数字标签已删除）
var _hp_inset := 1.0          # HP 条填充内边距（1=常规；大型单位 3，给 2px 金框留位）
var _sprite: Sprite2D        # 贴图渲染层（有贴图时显示、隐藏 _body；无贴图隐藏）
# ---- 序列帧动画层（批次③）：目录约定 assets/characters/<sprite_id>/<action>_<dir>.png 横向条带 ----
# 入场券 = 目录下存在 idle_down.png；动作集 idle/move/attack/cast/hit/death，anim.json 可覆盖 fps/loop
var _anim: AnimatedSprite2D = null    # 动画渲染层（动画模式时取代 _sprite 显示，两者互斥）
var _anim_frames: SpriteFrames = null # 运行时构建的帧集（null = 无动画目录，走静态回退）
var _anim_attempted := false          # 帧集探测只做一次（防每帧探盘）
var _anim_meta: Dictionary = {}       # anim.json 元数据（动作级 fps/loop 覆盖）
var _anim_flip: Dictionary = {}       # 动画名 -> 是否水平翻转（left/right 互为回退时）
var _anim_tex_size := 32              # 帧边长（条带方形帧，首条装载记录）
var _anim_action := "idle"            # 当前动作（face_toward 换向时保持动作只换方向）
var _anim_dead := false               # 阵亡态：death 播完停末帧，拒绝再切动作
var _buff_marks: HBoxContainer  # 常驻 buff 指示行（单位头顶上方；红框减益/绿框增益 + 剩余回合角标）
var icon_db: IconDB         # P3 职业图标解析（main._spawn_unit 注入；测试裸建 Unit 时为 null，走首字兜底）
var _class_chip: PanelContainer  # P3 敌我识别第一层：血条左侧职业图标芯片（边框 = 队伍色；图标缺省职业首字兜底）
var _hp_bar_bg: ColorRect    # HP 条底框/条底（色块内部顶缘；常规单位 = 暗化队伍色，大型单位为 2px 金框）
var _hp_bar_fill: ColorRect  # HP 条填充段（P3 分阵营：绿=己方 / 红=敌方）
var _mp_bar_bg: ColorRect    # MP 条底色（max_mp=0 时不创建）
var _mp_bar_fill: ColorRect  # MP 条蓝色填充段


## 用 JSON 字典初始化属性（必须在加入场景树之前调用）
func setup(data: Dictionary, p_cell_size: int) -> void:
	cell_size = p_cell_size
	team = str(data.get("team", "player"))
	unit_name = str(data.get("name", "单位"))
	hp = int(data.get("hp", 10))
	max_hp = hp
	move = int(data.get("move", 3))
	atk = int(data.get("atk", 5))
	def = int(data.get("def", 0))
	range = int(data.get("range", 1))
	technique = int(data.get("technique", data.get("skill", 5)))  # 旧键名 "skill"（重命名前的手写关卡 JSON）兼容
	# 技能与冷却：冷却统一初始化为 0（可使用）
	skills = []
	for skill_id: Variant in data.get("skills", []):
		skills.append(str(skill_id))
		cooldowns[skill_id] = 0
	# 法力值：JSON 可配 "mp": 10；缺省 0/0 = 无蓝条不显示
	mp = int(data.get("mp", 0))
	max_mp = mp
	# 体型：缺省 1（向后兼容旧关卡/旧存档），非法值钳制 1~3
	size = clampi(int(data.get("size", 1)), 1, 3)


## 锚点格（position 语义 = 锚点格中心；占用矩形从锚点向右下延伸 size 格）
func anchor_cell() -> Vector2i:
	return Vector2i((position / float(cell_size)).floor())


## 占用格集合（轴对齐 size×size 矩形，**不支持旋转**）：
## 锚点为左上角，向右下各延伸 size-1 格。寻路/占位/范围判定全部以此为准
func footprint_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var a := anchor_cell()
	for dy: int in range(size):
		for dx: int in range(size):
			result.append(Vector2i(a.x + dx, a.y + dy))
	return result


func _ready() -> void:
	_build_visuals()


## 视觉中心偏移（Stage 2.6 实测修复）：footprint 从锚点向右下扩展，
## 视觉中心 = 锚点格中心 + (size−1)×cell_size/2 —— 即 footprint 矩形的几何中心。
## position 语义不变（仍是锚点格中心，逻辑层 world_to_grid/寻路/占位全部不动），
## 仅 _build_visuals 里的视觉子节点（色块/选中框/HP标签/状态条组/Sprite2D）加此偏移
func _visual_offset() -> Vector2:
	var half := (size - 1) * cell_size / 2.0
	return Vector2(half, half)


## 构建纯色块、选中框与 HP 标签
## 注意：所有 Control 子节点必须设 MOUSE_FILTER_IGNORE，
## 否则 mouse_filter=STOP 会吃掉点击，导致 _unhandled_input 收不到落在单位上的左键
## Stage 2.6 大单位视觉：色块/贴图/选中框全部随 size 缩放（边长 = cell_size×size − 余量，1×1 与旧值完全一致）；
## 选中框 = footprint 四边细框（外沿外扩 2px），大单位选中时高亮整只外轮廓
func _build_visuals() -> void:
	var vo := _visual_offset()  # 视觉中心偏移：2×2@64 = (32,32)，1×1 = (0,0)
	var s := cell_size * size - 12  # 色块边长：1×1 = cell_size-12（旧值），2×2@64 = 116

	# 选中指示框（P1：3px 队伍色 + 呼吸脉动——玩家蓝青 / 敌人红橙，替代旧统一黄色）
	# 四边细框拼出 footprint 外轮廓，外沿外扩 2px、线宽 3px
	# 半边长 o2 = cell_size×size/2 + 2（1×1@64 = 34，与旧单框 s+8=68 全等，向后兼容）
	var o2 := cell_size * size / 2.0 + 2.0
	var outer := cell_size * size + 4.0
	var segs := [
		[Vector2(-o2, -o2) + vo, Vector2(outer, 3)],     # 上
		[Vector2(-o2, o2 - 3) + vo, Vector2(outer, 3)],  # 下
		[Vector2(-o2, -o2) + vo, Vector2(3, outer)],     # 左
		[Vector2(o2 - 3, -o2) + vo, Vector2(3, outer)],  # 右
	]
	var sel_color := Color(0.50, 0.74, 1.0) if team == "player" else Color(1.0, 0.54, 0.46)
	for seg: Array in segs:
		var r := ColorRect.new()
		r.size = seg[1]
		r.position = seg[0]
		r.color = sel_color
		r.visible = false
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(r)
		_border_segs.append(r)

	# 信息查看衬底（P1）：footprint 全幅深色半透明底，压在单位本体之下、棋盘之上——
	# 白框出现时本格视觉降噪（白框 + 衬底 = 明确的"查看态"），与白框同步显隐
	_info_backing = ColorRect.new()
	_info_backing.size = Vector2(outer, outer)
	_info_backing.position = Vector2(-o2, -o2) + vo
	_info_backing.color = Color(0.05, 0.07, 0.10, 0.30)
	_info_backing.visible = false
	_info_backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_info_backing)

	# 信息查看指示框（白色四边细框）：与黄色行动选中框同一套边（同几何、同线宽），独立开关/颜色。
	# 状态优先级：行动选中（黄）> 信息查看（白）——被选中行动时白框不显示（见 _refresh_info_border）
	for seg: Array in segs:
		var rw := ColorRect.new()
		rw.size = seg[1]
		rw.position = seg[0]
		rw.color = Color(0.93, 0.93, 0.96)
		rw.visible = false
		rw.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(rw)
		_info_border_segs.append(rw)

	# 单位本体色块
	_body = ColorRect.new()
	_body.size = Vector2(s, s)
	_body.position = Vector2(-s / 2.0, -s / 2.0) + vo  # 视觉中心 = footprint 中心
	_body.color = COLOR_PLAYER if team == "player" else COLOR_ENEMY
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_body)

	# P2 状态条组（头顶合并）：HP 数字画进 HP 条内（白字黑描边），整组贴色块内部顶缘。
	# 常规：HP 条高 12（条底 = 暗化队伍色 1px 边），数字 8px 右对齐；大型单位（size≥2）：HP 条高 16 + 2px 金框，数字 10px。
	# 位置约束：组顶 = -s/2 + 3 ≥ -cell_size×size/2 + 3，全部视觉元素仍在 footprint 内。
	# MP 条（4px 高 + 2px 暗边）紧随 HP 条下方（间隙 2px）；max_mp=0 的单位不创建不显示（预留几何不变）。
	# 每组 = 底框 ColorRect + 填充段（内缩 _hp_inset，宽按比例）+ HP 条内数字 Label（最后加，压在填充之上）
	# P3 布局：组左端加职业图标芯片（阵营标识第一层），血条/蓝条右移让位，整组仍水平居中。
	# 芯片高度 = 血条+蓝条总高（顶对齐血条顶、底对齐蓝条底，垂直拉满不留白）；血蓝条间隙 1px 贴紧。
	var is_boss := size >= 2
	var hp_h := 16 if is_boss else 12
	_hp_inset = 3.0 if is_boss else 1.0
	var chip_box := 12  # 职业图标芯片宽度（高度另算 = 组总高；12×19 竖条卡视觉）
	var gap := 2  # 芯片与血条横向间隙
	var bar_gap := 1  # 血条与蓝条纵向间隙（1px 贴紧，仍在两色间留一道暗缝）
	var bar_w := cell_size - 26 - chip_box  # 1×1@64 = 26：组宽 12+2+26 = 40，血条内容"25"级数字仍可读
	var group_y := -s / 2.0 + 3.0  # 组顶贴色块内部顶缘（色块顶 = -s/2）
	var group_h := hp_h + bar_gap + 6  # HP 条 + 间隙 + MP 条几何高 = 芯片拉高目标（max_mp=0 也保持同高）
	var bar_x := -((chip_box + gap + bar_w) / 2.0) + chip_box + gap  # 血条/蓝条左缘（组水平居中）
	# HP 条（上）：大型单位底框用金色当 2px 框（内缩 2 的暗底 + 内缩 3 的填充）
	_hp_bar_bg = ColorRect.new()
	_hp_bar_bg.size = Vector2(bar_w, hp_h)
	_hp_bar_bg.position = Vector2(bar_x, group_y) + vo
	if is_boss:
		_hp_bar_bg.color = Color(1.0, 0.82, 0.25)  # Boss 金框（稀有度优先于队伍色；Boss 恒敌，金框+红填充不冲突）
	else:
		_hp_bar_bg.color = HP_FRAME_PLAYER if team == "player" else HP_FRAME_ENEMY  # P3 第二层：条底 = 暗化队伍色（保阵营色相，暗底衬亮填充）
	_hp_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hp_bar_bg)
	if is_boss:
		var inner := ColorRect.new()  # 金框内的暗底
		inner.position = Vector2(2, 2)
		inner.size = Vector2(bar_w - 4, hp_h - 4)
		inner.color = Color(0.06, 0.06, 0.08)
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hp_bar_bg.add_child(inner)
	_hp_bar_fill = ColorRect.new()
	_hp_bar_fill.position = Vector2(_hp_inset, _hp_inset)
	_hp_bar_fill.color = HP_FILL_PLAYER if team == "player" else HP_FILL_ENEMY  # P3 第三层：填充分阵营（己绿/敌红）
	_hp_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar_bg.add_child(_hp_bar_fill)
	# HP 数字：右对齐贴条右端内侧——填充从左涨、空血段恒在右，数字常驻暗底上，
	# 不遮填充（居中大字+2px 描边曾把 26px 窄条的绿填充遮没；白字 1px 黑描边暗底可读）
	_hp_text = Label.new()
	_hp_text.text = str(hp)
	_hp_text.add_theme_font_size_override("font_size", hp_h - (6 if is_boss else 4))
	_hp_text.add_theme_color_override("font_color", Color(0.95, 0.97, 0.95))
	_hp_text.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.06))
	_hp_text.add_theme_constant_override("outline_size", 2 if is_boss else 1)
	_hp_text.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hp_text.offset_right = -3
	_hp_text.offset_left = -14  # 数字盒右端对齐（窄盒防长数字溢出条外）
	_hp_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hp_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hp_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar_bg.add_child(_hp_text)
	_refresh_hp_bar()
	# P3 第一层识别：职业图标芯片——血条组左端竖条卡（宽 12、高 = 血条+蓝条总高），2px 队伍色边框（玩家蓝 / 敌人红），
	# 芯片内 = 职业图标（icon_db skills/<class_id>，与底部抽屉天赋芯片同一回退链）→ 职业名首字兜底。
	# 信息挂在单位自身状态条组上，不污染棋盘地面（2026-11-01：替代已撤的"脚底队伍色带"，HD2D 观感）。
	_class_chip = PanelContainer.new()
	_class_chip.size = Vector2(chip_box, group_h)  # 宽 12、高 = 血条+蓝条总高（垂直拉满，顶底与两条对齐）
	_class_chip.position = Vector2(bar_x - chip_box - gap, group_y) + vo  # 顶对齐血条顶
	_class_chip.add_theme_stylebox_override("panel",
		UITheme.chip_style(Color(0.10, 0.12, 0.10), COLOR_PLAYER if team == "player" else COLOR_ENEMY))
	_class_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var class_tex: Texture2D = icon_db.get_icon(IconDB.CATEGORY_SKILLS, class_id) if icon_db != null else null
	if class_tex != null:
		var icon_rect := TextureRect.new()
		icon_rect.texture = class_tex
		icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
		icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_class_chip.add_child(icon_rect)
	else:
		# 程序兜底：职业名首字（icon_db 缺席/无职业时取 cls_name 首字，空串 "?"），浅字压深底
		var ch := Label.new()
		ch.text = icon_db.first_char(cls_name) if icon_db != null else (cls_name.substr(0, 1) if cls_name != "" else "?")
		ch.add_theme_font_size_override("font_size", 9)
		ch.add_theme_color_override("font_color", Color(0.92, 0.94, 0.92))
		ch.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ch.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ch.set_anchors_preset(Control.PRESET_FULL_RECT)
		ch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_class_chip.add_child(ch)
	add_child(_class_chip)
	# MP 条（下，与 HP 条间隙 1px 贴紧，高度恒定 6 = 4 填充 + 2 暗边，几何不随 max_mp 变化）
	if max_mp > 0:
		_mp_bar_bg = ColorRect.new()
		_mp_bar_bg.size = Vector2(bar_w, 6)
		_mp_bar_bg.position = Vector2(bar_x, group_y + hp_h + bar_gap) + vo
		_mp_bar_bg.color = Color(0.06, 0.06, 0.08)
		_mp_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_mp_bar_bg)
		_mp_bar_fill = ColorRect.new()
		_mp_bar_fill.position = Vector2(1, 1)
		_mp_bar_fill.color = Color(0.30, 0.55, 1.00)
		_mp_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_mp_bar_bg.add_child(_mp_bar_fill)
		_refresh_mp_bar()

	# 贴图渲染层：压在色块之上、选中框/HP 标签/状态条组之下（后三者照常显示）
	# Sprite2D 默认居中于 position（锚点格中心），大单位需手动移到 footprint 视觉中心
	_sprite = Sprite2D.new()
	_sprite.position = vo
	add_child(_sprite)
	move_child(_sprite, 1)
	# 序列帧动画层（批次③）：与 _sprite 同层互斥——有动画目录时动画层接管显示，无目录时本层恒隐藏
	_anim = AnimatedSprite2D.new()
	_anim.position = vo
	_anim.visible = false
	_anim.animation_finished.connect(_on_anim_finished)
	add_child(_anim)
	move_child(_anim, 1)
	_update_sprite()

	# 常驻 buff 指示行（单位头顶上方，任何选中状态下都可见）：
	# 每 buff 一个 16×16 指示块（暗底 + 红/绿 2px 边框 + 剩余回合数字），整行按内容居中
	_buff_marks = HBoxContainer.new()
	_buff_marks.add_theme_constant_override("separation", 2)
	_buff_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 不拦截棋盘点击
	add_child(_buff_marks)
	refresh_buff_marks()

	refresh_tint()


## 恢复指定朝向（护卫演出归位用）：facing 是公开变量，外部直接赋值不会刷新贴图，
## 统一走此口；阵亡单位（death 停末帧）拒绝切换
func restore_facing(f: int) -> void:
	if _anim_dead:
		return
	facing = clampi(f, Facing.UP, Facing.RIGHT)
	_update_sprite()


## 面向指定格子：按格子差值的主方向更新 facing 并刷新贴图。
## 调用时机：移动每个路径段、攻击/技能施放面向目标（main.gd 接入）；
## 色块回退时无视觉变化，也不影响任何逻辑
func face_toward(cell: Vector2i) -> void:
	var cur := Vector2i((position / float(cell_size)).floor())
	var d := cell - cur
	if d == Vector2i.ZERO:
		return
	if abs(d.x) >= abs(d.y):
		facing = Facing.RIGHT if d.x > 0 else Facing.LEFT
	else:
		facing = Facing.DOWN if d.y > 0 else Facing.UP
	_update_sprite()


## 按当前 facing 走回退链解析贴图，返回 [Texture2D 或 null, 是否水平翻转]
func _facing_texture() -> Array:
	if sprite_id == "":
		return [null, false]
	var t: Texture2D = null
	var flip := false
	match facing:
		Facing.LEFT:
			t = _load_dir_tex("_left")
			if t == null:
				t = _load_dir_tex("_side")
				flip = t != null  # 仅"_side 顶替 _left"时水平翻转；有原生 _left 不翻
			if t == null:
				t = _load_dir_tex("_down")
		Facing.RIGHT:
			t = _load_dir_tex("_right")
			if t == null:
				t = _load_dir_tex("_side")  # 侧面原图即朝右，不翻转
			if t == null:
				t = _load_dir_tex("_down")
		Facing.UP:
			t = _load_dir_tex("_up")
			if t == null:
				t = _load_dir_tex("_down")
			if t == null:
				t = _load_dir_tex("_side")
		Facing.DOWN:
			t = _load_dir_tex("_down")
			if t == null:
				t = _load_dir_tex("_side")
	if t == null:
		t = _load_dir_tex("")  # 全方向缺失 → 整张 <id>.png 兜底
	if t == null:
		return [null, false]
	return [t, flip]


## 加载 assets/characters/<sprite_id><suffix>.png；不存在返回 null。
## 存在性判定：FileAccess 查真实文件 + ResourceLoader 查可加载性（含 .import 重映射）。
## 注意 ResourceLoader.exists 对已加载过的路径走缓存会"删了文件仍返回真"，
## 所以必须先用 FileAccess 探真实文件，缺失回退才可靠
func _load_dir_tex(suffix: String) -> Texture2D:
	var path := CHAR_DIR + sprite_id + suffix + ".png"
	if not FileAccess.file_exists(path) or not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


## 按回退链解析结果同步 Sprite2D 与色块显隐：有贴图显 Sprite2D 隐 _body，全链缺失回退色块
## 批次③：动画目录存在时 AnimatedSprite2D 动画层整体接管（静态贴图/色块回退链原样保留）
func _update_sprite() -> void:
	# 动画模式：idle_down.png 是入场券（_ensure_anim_frames 一次性探测构建）
	if sprite_id != "" and _ensure_anim_frames() != null:
		if _anim != null:
			if _sprite != null:
				_sprite.visible = false
			if _body != null:
				_body.visible = false
			var target := float(cell_size * size - 10)
			_anim.scale = Vector2(target / float(_anim_tex_size), target / float(_anim_tex_size))
			_anim.visible = true
			_refresh_anim_direction()
		return
	if _anim != null:
		_anim.visible = false
	var resolved: Array = _facing_texture()
	var tex: Texture2D = resolved[0]
	if tex == null:
		if _sprite != null:
			_sprite.visible = false
		if _body != null:
			_body.visible = true
		return
	if _sprite == null:
		_sprite = Sprite2D.new()
		add_child(_sprite)
		move_child(_sprite, 1)
	_sprite.texture = tex
	_sprite.flip_h = resolved[1]
	# 目标边长 = cell_size×size − 10（1×1 = cell_size-10 旧值；2×2@64 = 118），随体型缩放；
	# 拉伸由项目级 nearest 过滤保证像素风（project.godot default_texture_filter=0）
	var target := float(cell_size * size - 10)
	_sprite.scale = Vector2(target / float(TEX_SIZE), target / float(TEX_SIZE))
	_sprite.visible = true
	if _body != null:
		_body.visible = false


## 选中状态框显隐：四边细框同步开关（大单位 = 整只 footprint 外轮廓高亮）
## 同时刷新白框——行动选中变化时白框让位/恢复（黄框优先级高于白框）
## P1：选中时开启呼吸动画（_process 正弦脉动），取消选中立即停表复位透明度
func set_selected(value: bool) -> void:
	_selected = value
	for r: ColorRect in _border_segs:
		r.visible = value
		r.modulate = Color.WHITE
	if value:
		_pulse_t = 0.0
	set_process(value)
	_refresh_info_border()


## 选中呼吸动画（P1）：选中框透明度 0.72~1.0 正弦脉动（约 1.8s 周期），仅选中时运行
func _process(delta: float) -> void:
	if not _selected:
		return
	_pulse_t += delta
	var a := 0.72 + 0.28 * sin(_pulse_t * 3.5)
	for r: ColorRect in _border_segs:
		r.modulate.a = a


## 信息查看白框开关：与行动选中黄框互斥展示（优先级见 _refresh_info_border）
func set_info_highlighted(value: bool) -> void:
	info_highlighted = value
	_refresh_info_border()


## 白框显隐统一出口——状态优先级：行动选中（黄框）> 信息查看（白框）。
## 被选中行动时不显示白框；取消行动选中后若 info_highlighted 仍为真则白框自动恢复
## 白框与深色衬底同步显隐（P1：白框 + 衬底 = 明确的"查看态"）
func _refresh_info_border() -> void:
	var show := info_highlighted and not _selected
	for r: ColorRect in _info_border_segs:
		r.visible = show
	if _info_backing != null:
		_info_backing.visible = show


## 本回合已行动则置灰提示（色块/贴图/状态条整组同步置灰；P1：降到 0.45 强化"已行动"识别）
func refresh_tint() -> void:
	if _body != null:
		_body.modulate = Color(0.45, 0.45, 0.45) if moved else Color.WHITE
	if _sprite != null:
		_sprite.modulate = _body.modulate if _body != null else Color.WHITE
	if _anim != null:
		_anim.modulate = _body.modulate if _body != null else Color.WHITE
	# P2：血蓝条随整组降饱和（HP 数字是条内子节点，随底框一并处理）
	if _hp_bar_bg != null:
		_hp_bar_bg.modulate = _body.modulate if _body != null else Color.WHITE
	if _mp_bar_bg != null:
		_mp_bar_bg.modulate = _body.modulate if _body != null else Color.WHITE
	# P3：职业图标芯片随整组降饱和（已行动单位连阵营标识一并变暗，"已行动"整组一致）
	if _class_chip != null:
		_class_chip.modulate = _body.modulate if _body != null else Color.WHITE


## 受到伤害并刷新 HP 显示与 HP 条
func take_damage(amount: int) -> void:
	hp = maxi(0, hp - amount)
	if _hp_text != null:
		_hp_text.text = str(hp)
	_refresh_hp_bar()


## 受到治疗并刷新 HP 显示与 HP 条（不会超过 max_hp）
func heal(amount: int) -> void:
	hp = mini(max_hp, hp + amount)
	if _hp_text != null:
		_hp_text.text = str(hp)
	_refresh_hp_bar()


## 刷新 HP 绿条填充段宽度（按内宽 = 条宽 − 2×_hp_inset 的比例；inset 给暗边/金框留位）
func _refresh_hp_bar() -> void:
	if _hp_bar_fill != null and max_hp > 0:
		var inner_w := _hp_bar_bg.size.x - 2.0 * _hp_inset
		_hp_bar_fill.size = Vector2(inner_w * float(hp) / float(max_hp), _hp_bar_bg.size.y - 2.0 * _hp_inset)


## 消耗法力值：不足返回 false 且不扣；成功扣除并刷新蓝条
func spend_mp(amount: int) -> bool:
	if mp < amount:
		return false
	mp -= amount
	_refresh_mp_bar()
	return true


## 恢复法力值（不超过 max_mp）并刷新蓝条
func restore_mp(amount: int) -> void:
	mp = mini(max_mp, mp + amount)
	_refresh_mp_bar()


## 被动技能生效（Stage 2.2 被动体系）：
## stat_boost -> 直接加到对应属性（atk/def/technique）；mp_regen -> 累加到 mp_regen_bonus
## 调用时机：main.gd _build_world 中"职业公式/显式数值 → setup()"之后统一调用，
## 即顺序为 先基础值（职业/显式覆盖） → 后被动加成，被动永远叠加在最终基础值之上
func _apply_passives(defs: Dictionary) -> void:
	mp_regen_bonus = 0
	for sid: Variant in skills:
		if not defs.has(sid):
			continue
		var sdef: Dictionary = defs[sid]
		if str(sdef.get("type", "active")) != "passive":
			continue
		for eff: Variant in sdef.get("effects", []):
			if typeof(eff) != TYPE_DICTIONARY:
				continue
			match str(eff.get("kind", "")):
				"stat_boost":
					match str(eff.get("stat", "")):
						"atk": atk += int(eff.get("value", 0))
						"def": def += int(eff.get("value", 0))
						"technique": technique += int(eff.get("value", 0))
						# "speed" 已随闪避属性移除（命中恒 100%，combat_resolver.hit_rate 注释）；speed 系被动需另做效果
				"mp_regen":
					mp_regen_bonus += int(eff.get("value", 0))
				# 预留：未来新效果 kind 在这里扩展


## ---- 阶段 B：buff 体系（属性修正层） ----
## 红线：战斗公式 / AI 评估 / 面板展示一律经 eff_* 读属性，禁止裸读基础值
## （buff 从不改写基础值，到期无需回减——eff_* 按需计算，天然免疫撤销算错账）

## 施加 buff（def = buffs.json 条目，source = 施加者单位名）：按 stack 规则处理
## replace = 同 id 覆盖（旧实例移除）；refresh = 保留首次实例、剩余回合重置；stack = 并存（达 max_stack 上限忽略）
func add_buff(def: Dictionary, source: String) -> void:
	var bid := str(def.get("id", ""))
	match str(def.get("stack", "replace")):
		"refresh":
			for b: BattleBuff in buffs:
				if b.id == bid:
					b.remaining = int(def.get("duration", 1))  # 重置剩余回合；来源保持首次施加者
					refresh_buff_marks()
					return
			buffs.append(BattleBuff.create(def, source))
		"stack":
			var same := 0
			for b: BattleBuff in buffs:
				if b.id == bid:
					same += 1
			if same >= int(def.get("max_stack", 3)):
				return  # 达叠加上限：忽略本次施加
			buffs.append(BattleBuff.create(def, source))
		_:  # replace
			remove_buff(bid)
			buffs.append(BattleBuff.create(def, source))
	refresh_buff_marks()


## 移除指定 id 的全部 buff；返回是否移除了实例
func remove_buff(bid: String) -> bool:
	var n := buffs.size()
	for i: int in range(buffs.size() - 1, -1, -1):
		if buffs[i].id == bid:
			buffs.remove_at(i)
	if buffs.size() != n:
		refresh_buff_marks()
		return true
	return false


## 回合边界统一衰减（main 回合循环调用，与冷却 -1 同一处、同一边界定义）：
## 剩余回合 -1，归零移除；返回是否有 buff 到期（调用方按需刷新展示）
func tick_buffs() -> bool:
	var expired := false
	for i: int in range(buffs.size() - 1, -1, -1):
		var b: BattleBuff = buffs[i]
		b.remaining -= 1
		if b.remaining <= 0:
			buffs.remove_at(i)
			expired = true
	if expired:
		refresh_buff_marks()
	return expired


## 属性修正统一出口：基础值 + buff 的 add 修正（先加） × mul 修正（后乘）
func eff_atk() -> int:
	return _eff_stat(atk, "atk")


func eff_def() -> int:
	return _eff_stat(def, "def")


func eff_technique() -> int:
	return _eff_stat(technique, "technique")


func _eff_stat(base: int, stat: String) -> int:
	var add := 0
	var mul := 1.0
	for b: BattleBuff in buffs:
		for m: Variant in b.def.get("modifiers", []):
			if typeof(m) != TYPE_DICTIONARY or str(m.get("stat", "")) != stat:
				continue
			if str(m.get("op", "add")) == "mul":
				mul *= float(m.get("value", 1.0))
			else:
				add += int(m.get("value", 0))
	return int(round((base + add) * mul))


## 刷新脚下 MP 蓝条填充段宽度（按内宽 = 条宽-2 的比例，填充不盖边框）
func _refresh_mp_bar() -> void:
	if _mp_bar_fill != null and max_mp > 0:
		var inner_w := _mp_bar_bg.size.x - 2.0
		_mp_bar_fill.size = Vector2(inner_w * float(mp) / float(max_mp), _mp_bar_bg.size.y - 2.0)


## ---- 常驻 buff 指示行（战场可视化，与底部抽屉 buff 芯片同口径：红框减益 / 绿框增益 + 剩余回合） ----

## 全量重建头顶 buff 指示行；buff 列表变化统一出口（施加/移除/到期衰减/读档重建后均调用）
## 视觉约束：行底 = 色块顶 - 6，整行按指示块数量水平居中于 footprint 视觉中心
func refresh_buff_marks() -> void:
	if _buff_marks == null:
		return
	for child: Node in _buff_marks.get_children():
		child.queue_free()
	for b: BattleBuff in buffs:
		_buff_marks.add_child(_make_buff_mark(b))
	# 行宽纯算术（16×N + 间隙 2×(N-1)）：容器布局在下一帧才排序，不读 child.size
	var n := buffs.size()
	var w := n * 16.0 + maxi(0, n - 1) * 2.0
	# 行底 = 色块顶(-cell_size×size/2 + 6) 上方再抬 6px → 行顶 = -cell_size×size/2 - 16，整行水平居中于视觉中心
	var top := -cell_size * size / 2.0 - 16.0
	_buff_marks.position = Vector2(-w / 2.0, top) + _visual_offset()
	_buff_marks.visible = n > 0


## 单个 buff 指示块：暗底 16×16 Panel + 2px 语义色边框（debuff 红 / 增益绿）+ 剩余回合数字
func _make_buff_mark(b: BattleBuff) -> Panel:
	var border := Color(0.95, 0.35, 0.35) if bool(b.def.get("debuff", false)) else Color(0.40, 0.90, 0.50)
	var p := Panel.new()
	p.custom_minimum_size = Vector2(16, 16)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.08, 0.10, 0.88)
	sb.set_border_width_all(2)
	sb.border_color = border
	p.add_theme_stylebox_override("panel", sb)
	var l := Label.new()
	l.text = str(b.remaining)
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", border)
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return p


# ---------------- 序列帧动画系统（批次③） ----------------
# 目录约定：assets/characters/<sprite_id>/<action>_<dir>.png（横向条带，方形帧）
# 动作集：idle(循环) / move(循环) / attack / cast(技能宣告) / hit / death（非循环，播完回 idle，death 停末帧）
# 可选 anim.json：{"idle": {"fps": 8, "loop": true}, ...} 逐动作覆盖默认值
# 回退链：无 idle_down.png = 无动画目录 → 静态贴图/色块逻辑原样运行（永不破图）

const ANIM_ACTIONS := ["idle", "move", "attack", "cast", "hit", "death"]
const ANIM_FPS_DEFAULT := 8


## 播放动作（公开口，main/AI/结算链调用）：非循环动作播完自动回 idle，death 停末帧且拒绝再切换；
## 无动画层（静态贴图/色块回退）时零副作用——所有调用点无需判空
func play_action(action: String) -> void:
	if _anim == null or _anim_dead:
		return
	if _ensure_anim_frames() == null:
		return
	if not ANIM_ACTIONS.has(action):
		action = "idle"
	_anim_action = action
	if action == "death":
		_anim_dead = true
	_refresh_anim_direction()
	if not _anim.is_playing():
		_anim.play()


## 是否处于序列帧动画模式（main 阵亡清理用：动画层播 death 延迟释放，静态回退立即释放）
func has_animation() -> bool:
	return _anim != null and _anim_frames != null and _anim.visible


## 非循环动作播完统一回 idle（death 停末帧不动）
func _on_anim_finished() -> void:
	if _anim_dead:
		return
	if _anim_action != "idle":
		_anim_action = "idle"
		_refresh_anim_direction()


## 一次性探测并构建帧集：入场券 = 目录下 idle_down.png 存在；构建失败置 null 走静态回退
func _ensure_anim_frames() -> SpriteFrames:
	if _anim_frames != null:
		return _anim_frames
	if _anim_attempted:
		return null
	_anim_attempted = true
	if sprite_id == "":
		return null
	var dir := CHAR_DIR + sprite_id + "/"
	if _load_anim_tex(dir + "idle_down.png") == null:
		return null
	# anim.json 元数据（可选，逐动作 fps/loop 覆盖）
	var meta_path := dir + "anim.json"
	if FileAccess.file_exists(meta_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
		if typeof(parsed) == TYPE_DICTIONARY:
			_anim_meta = parsed
	var frames := SpriteFrames.new()
	frames.remove_animation("default")  # 空置默认动画，全部动画名自建
	var any := false
	for action: String in ANIM_ACTIONS:
		if _load_action_anims(frames, dir, action):
			any = true
	if not any:
		return null
	_anim_frames = frames
	if _anim != null:
		_anim.sprite_frames = frames  # 帧集必须挂上 AnimatedSprite2D，否则 play() 报"无此动画"
	return frames


## 为某动作装载四向动画：方向回退链与静态贴图同哲学（left→right(flip)→down，up→down，right→left(flip)→down）
func _load_action_anims(frames: SpriteFrames, dir_path: String, action: String) -> bool:
	var any := false
	var chains := {
		"down": ["down"],
		"up": ["up", "down"],
		"right": ["right", "left"],
		"left": ["left", "right"],
	}
	for d: String in ["down", "up", "left", "right"]:
		var tex: Texture2D = null
		var flip := false
		for cand: String in chains[d]:
			tex = _load_anim_tex(dir_path + action + "_" + cand + ".png")
			if tex != null:
				flip = cand != d  # 互为镜像回退时翻转（left 用 right 的条带翻转等）
				break
		if tex == null:
			continue
		_add_anim(frames, action + "_" + d, tex, flip)
		any = true
	return any


## 把一条横向条带加进帧集：方形帧（帧边长 = 条带高度），帧数 = 宽/高；anim.json 按动作给 fps/loop
func _add_anim(frames: SpriteFrames, name: String, tex: Texture2D, flip: bool) -> void:
	var img := tex.get_image()
	var fw := img.get_height()
	if fw <= 0 or img.get_width() % fw != 0:
		fw = img.get_width()
	_anim_tex_size = fw
	var count := maxi(1, img.get_width() / fw)
	frames.add_animation(name)
	var action := name.get_slice("_", 0)
	var meta: Dictionary = _anim_meta.get(action, {})
	if typeof(meta) != TYPE_DICTIONARY:
		meta = {}
	frames.set_animation_speed(name, float(meta.get("fps", ANIM_FPS_DEFAULT)))
	frames.set_animation_loop(name, bool(meta.get("loop", action == "idle" or action == "move")))
	for i: int in range(count):
		var at := AtlasTexture.new()
		at.atlas = tex
		at.region = Rect2(i * fw, 0, fw, fw)
		frames.add_frame(name, at)
	_anim_flip[name] = flip


## 换向同步：按当前动作 + 朝向解析动画名（带回退），保持帧位不重头播（移动中转向不跳帧）
func _refresh_anim_direction() -> void:
	if _anim == null or _anim_frames == null:
		return
	var suffix := "down"
	match facing:
		Facing.UP: suffix = "up"
		Facing.LEFT: suffix = "left"
		Facing.RIGHT: suffix = "right"
	var name := _anim_action + "_" + suffix
	if not _anim_frames.has_animation(name):
		name = _anim_action + "_down"
	if not _anim_frames.has_animation(name):
		return
	_anim.flip_h = bool(_anim_flip.get(name, false))
	if _anim.animation == name:
		# animation 名相同 ≠ 正在播放：sprite_frames 赋值会把 animation 切到首条动画但不启动播放
		# （出生帧即此态——不补这句 idle 永远静态，要等到首次 play_action 的兜底 play 才动）；
		# _anim_dead 除外：death 停末帧是设计行为，不重启
		if not _anim.is_playing() and not _anim_dead:
			_anim.play()
		return
	var f := _anim.frame
	_anim.play(name)
	_anim.frame = mini(f, _anim_frames.get_frame_count(name) - 1)


## 加载动画条带（同静态链探针：FileAccess 探真实文件 + ResourceLoader 验可加载，防缓存假阳性）
func _load_anim_tex(path: String) -> Texture2D:
	if not FileAccess.file_exists(path) or not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D
