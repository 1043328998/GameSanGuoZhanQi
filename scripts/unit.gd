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

var _body: ColorRect
var _border_segs: Array[ColorRect] = []  # 选中框 = footprint 四边细框（Stage 2.6：大单位沿外轮廓高亮）
var _info_border_segs: Array[ColorRect] = []  # 信息查看白框：与黄框同几何四边细框，独立开关/颜色
var _selected := false              # 行动选中（黄框）状态——白框优先级判定用
var info_highlighted := false       # 信息查看白框开关（被行动选中时由 _refresh_info_border 压制）
var _label: Label
var _sprite: Sprite2D        # 贴图渲染层（有贴图时显示、隐藏 _body；无贴图隐藏）
var _hp_bar_bg: ColorRect    # HP 条底色（色块上方，与 MP 条一上一下同风格）
var _hp_bar_fill: ColorRect  # HP 条绿色填充段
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

	# 选中指示框（黄色描边）：四边细框拼出 footprint 外轮廓，外沿外扩 2px、线宽 3px
	# 半边长 o2 = cell_size×size/2 + 2（1×1@64 = 34，与旧单框 s+8=68 全等，向后兼容）
	var o2 := cell_size * size / 2.0 + 2.0
	var outer := cell_size * size + 4.0
	var segs := [
		[Vector2(-o2, -o2) + vo, Vector2(outer, 3)],     # 上
		[Vector2(-o2, o2 - 3) + vo, Vector2(outer, 3)],  # 下
		[Vector2(-o2, -o2) + vo, Vector2(3, outer)],     # 左
		[Vector2(o2 - 3, -o2) + vo, Vector2(3, outer)],  # 右
	]
	for seg: Array in segs:
		var r := ColorRect.new()
		r.size = seg[1]
		r.position = seg[0]
		r.color = Color(1.0, 0.95, 0.3)
		r.visible = false
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(r)
		_border_segs.append(r)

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

	# HP 标签，居中显示；字号随 cell_size 缩放：max(12, cell_size/4)（48→12 / 64→16 / 96→24）
	_label = Label.new()
	_label.text = str(hp)
	_label.add_theme_font_size_override("font_size", maxi(12, cell_size / 4))
	_label.size = Vector2(cell_size, cell_size)
	_label.position = Vector2(-cell_size / 2.0, -cell_size / 2.0) + vo  # 标签盒中心 = footprint 中心
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_label)

	# 状态条组：HP 条在上、MP 条在下，贴在一起放在色块内部下方（组底 = 色块底）
	# 尺寸推导（硬约束：全部视觉元素 |y| ≤ cell_size×size/2 - 1，cell_size ∈ [48,96] 均成立）：
	#   色块半高 s/2 = (cell_size×size-12)/2 = cell_size×size/2 - 6，组底贴色块底即 ≤ cell_size×size/2 - 1 ✓ 恒成立
	#   条高 bar_h = max(3, cell_size/13)（48→3 / 64→4 / 96→7）；单条占高 bar_h+2（边框各 1px）
	#   组高 G = 2*(bar_h+2) + 2（间隙 2px）；组顶 = cell_size/2 - 6 - G
	#     cell_size=48: 组顶 6、G=12、组底 18 = 色块底(18)
	#     cell_size=64: 组顶 12、G=14、组底 26 = 色块底(26)
	#     cell_size=96: 组顶 22、G=20、组底 42 = 色块底(42)
	#   选中框 s+8 = cell_size-4，半高 cell_size/2-2 ≤ cell_size/2-1 ✓（不再外扩）
	# 每条 = 深色边框底 Color(0.06,0.06,0.08) + 填充段盖内部（宽按内宽 bar_w-2 比例，不盖边框）
	# 填充色：绿 HP / 蓝 MP；黑边框保证任何地形上都清晰；单位阵亡随节点消失，无需特殊处理
	var bar_h := maxi(3, cell_size / 13)
	var bar_w := cell_size - 24
	var group_h := 2 * (bar_h + 2) + 2
	var group_y := s / 2.0 - group_h  # 组底贴色块底（色块半高 s/2，随 size 缩放）
	# HP 条（上）
	_hp_bar_bg = ColorRect.new()
	_hp_bar_bg.size = Vector2(bar_w, bar_h + 2)
	_hp_bar_bg.position = Vector2(-bar_w / 2.0, group_y) + vo  # 状态条组贴色块底（色块底已随 vo 偏移）
	_hp_bar_bg.color = Color(0.06, 0.06, 0.08)
	_hp_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hp_bar_bg)
	_hp_bar_fill = ColorRect.new()
	_hp_bar_fill.position = Vector2(1, 1)
	_hp_bar_fill.color = Color(0.35, 0.80, 0.35)
	_hp_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar_bg.add_child(_hp_bar_fill)
	_refresh_hp_bar()
	# MP 条（下，与 HP 条间隙 2px）；max_mp=0 的单位不创建不显示
	if max_mp > 0:
		_mp_bar_bg = ColorRect.new()
		_mp_bar_bg.size = Vector2(bar_w, bar_h + 2)
		_mp_bar_bg.position = Vector2(-bar_w / 2.0, group_y + bar_h + 2 + 2) + vo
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
	_update_sprite()

	refresh_tint()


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
func _update_sprite() -> void:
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
func set_selected(value: bool) -> void:
	_selected = value
	for r: ColorRect in _border_segs:
		r.visible = value
	_refresh_info_border()


## 信息查看白框开关：与行动选中黄框互斥展示（优先级见 _refresh_info_border）
func set_info_highlighted(value: bool) -> void:
	info_highlighted = value
	_refresh_info_border()


## 白框显隐统一出口——状态优先级：行动选中（黄框）> 信息查看（白框）。
## 被选中行动时不显示白框；取消行动选中后若 info_highlighted 仍为真则白框自动恢复
func _refresh_info_border() -> void:
	for r: ColorRect in _info_border_segs:
		r.visible = info_highlighted and not _selected


## 本回合已行动则置灰提示（色块与贴图同步置灰）
func refresh_tint() -> void:
	if _body != null:
		_body.modulate = Color(0.55, 0.55, 0.55) if moved else Color.WHITE
	if _sprite != null:
		_sprite.modulate = _body.modulate if _body != null else Color.WHITE


## 受到伤害并刷新 HP 显示与 HP 条
func take_damage(amount: int) -> void:
	hp = maxi(0, hp - amount)
	if _label != null:
		_label.text = str(hp)
	_refresh_hp_bar()


## 受到治疗并刷新 HP 显示与 HP 条（不会超过 max_hp）
func heal(amount: int) -> void:
	hp = mini(max_hp, hp + amount)
	if _label != null:
		_label.text = str(hp)
	_refresh_hp_bar()


## 刷新 HP 绿条填充段宽度（按内宽 = 条宽-2 的比例，填充不盖边框）
func _refresh_hp_bar() -> void:
	if _hp_bar_fill != null and max_hp > 0:
		var inner_w := _hp_bar_bg.size.x - 2.0
		_hp_bar_fill.size = Vector2(inner_w * float(hp) / float(max_hp), _hp_bar_bg.size.y - 2.0)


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


## 移除指定 id 的全部 buff；返回是否移除了实例
func remove_buff(bid: String) -> bool:
	var n := buffs.size()
	for i: int in range(buffs.size() - 1, -1, -1):
		if buffs[i].id == bid:
			buffs.remove_at(i)
	return buffs.size() != n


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
