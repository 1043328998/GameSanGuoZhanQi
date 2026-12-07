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
const HP_FRAME_ENEMY := Color(0.36, 0.12, 0.10)   # 敌方条底：暗红（同口径；空血段暗底）
const MP_FILL := Color(0.45, 0.65, 1.00)          # 蓝条填充（P0-4 提亮一档：(0.30,0.55,1.00) 压近黑暗底对比偏弱）
const SHIELD_FILL := Color(0.82, 0.87, 0.93, 0.85)  # 护盾覆盖段（P0-2：血条空血段上的白段，TFT/LOL 式；敌我同色系）
const BAR_PLATE := Color(0.04, 0.05, 0.07, 0.78)  # 条组悬浮衬底（圆角感靠深色低透明压地形，与单位贴图彻底分离）
const BAR_TICK := Color(0.05, 0.08, 0.06)         # 血条分段刻度（P0-3：XCOM/TFT 式 4 段，1px 深色竖线）
# 单位贴图目录与像素基准（四向像素战棋基准 32×32，允许只交侧面一张自动翻转）
const CHAR_DIR := "res://assets/characters/"
const TEX_SIZE := 32

# 四向朝向（像素战棋标准四方向；默认 DOWN 面向玩家）
enum Facing { UP, DOWN, LEFT, RIGHT }

signal death_saved(u: Unit)  # 含不畏死触发：致命伤害被免疫并恢复（main 接飘字/面板刷新）
signal damaged(u: Unit, prev_hp: int)  # 实际掉血出口（2026-11-29 关卡事件：unit_damaged/unit_hp_below 入队）；
# 护盾全额吸收/不畏死拦截不 emit（没掉血）——普攻/技能/AoE/DoT/溅射全经 take_damage 唯一通道
signal buffs_changed(u: Unit)  # buff 施加/移除/衰减/触发式消耗（main 接抽屉同刷：属性着色/buff 栏/角标实时跟进）

var team := "player"     # player / enemy
var unit_name := "单位"
var ref_id := ""         # 关卡内锚点 id（units[]."ref"，2026-11-21 objectives v2）：kill_units 等胜利条件的定位键，
						 # 关卡内唯一（sync_catalogs 校验）；空 = 普通单位不参与锚点判定
var drop_supply := 0     # 击杀悬赏（units[]."drop_supply"，辎重系统批次①）：该单位被击杀时敌方入账辎重值；
						 # 0/缺省 = 无悬赏；仅辎重关有意义，普通关卡恒 0 不影响任何逻辑
var hp := 10
var max_hp := 10
var move := 3            # 移动力（每回合最多移动格数）
var atk := 5             # 攻击力
var def := 0             # 防御力
var range := 1           # 攻击距离（到目标 footprint 最近边缘的曼哈顿间隙，单位：格）
var range_pattern := "diamond"  # 射程形状（Rules.RANGE_PATTERNS；classes.json range_pattern 装配，未知回退 diamond）
var moved := false       # 本回合是否已移动过
# 技巧（technique）属性随暴击体系一并移除（2026-11-20 设计裁定）：设计表无此属性，
# 旧存档的 technique 键读档时自然忽略（save_system 仍写 0 占位，免 bump 版本）
var cls_name := ""       # 职业名（class 制单位在属性面板显示，空 = 无职业/手动数值）
var level := 1           # 等级（class 制成长公式用）
# 体型（Stage 2.6 多体型系统）：1=1×1、2=2×2、3=3×3，锚点 = 占用矩形的左上角格。
# 单位 position 语义不变（= 锚点格中心）；**不支持旋转**（轴对齐矩形），非法值钳制到 1~3
var size := 1
# 视觉档位（与占地 size 解耦）：只放大角色贴图/动画渲染，不改 size×size 占位与格上骨架。
# 兵种职业 classes.json 配 "tier"（small/medium/large，缺省 small）；倍率钳制 1.0~2.0。
# medium=1.2：1.8/1.65/1.3 下羽林重骑等骑兵贴图逐档仍显大（11-26 用户三次实报），再降到 1.2
const TIER_SCALES := {"small": 1.0, "medium": 1.2, "large": 1.5}
var tier := "small"   # 视觉档位名（setup 从职业数据派生，2026-11-26 起随快照/存档序列化——
					  # 悔棋/读档重建须还原 tier_scale，否则骑兵等 medium 单位回退 1.0 贴图缩水）
var tier_scale := 1.0   # 贴图目标边长倍率（每次生成从职业数据派生；重建时由 tier 还原）
var skills: Array = []   # 已装备技能 id 列表（对应 ability-db/skills.json）
var cooldowns: Dictionary = {}  # 技能 id -> 剩余冷却回合数（0 表示可用）
var mp := 0              # 当前法力值
var max_mp := 0          # 法力上限（0 = 无蓝条，不创建 MP 显示）
var mp_regen := 1        # 每回合固定回蓝（2026-11-20 框架规则：兵种表 mp_regen 字段，策士系 2、其余 1；max_mp=0 不回）
var mp_regen_bonus := 0  # 被动 mp_regen 累加值（main.gd 回蓝公式用）
var hp_regen := 0        # 生命恢复（2026-11-28 时点调整）：回合开始时恢复该数值的生命值（与 MP 恢复同时点
						 # 统一结算，main._turn_start_regen；heal 封顶 max_hp，满血也飘 +N 表现）
var buffs: Array = []    # 进行中的 BattleBuff 实例（阶段 B）：属性修正经 eff_* 读取，不改基础值
var shield := 0          # 护盾值（土石/石拒/岩林）：take_damage 先扣护盾再扣 HP；不参与 buff 体系，
					   # 可叠加累计，但封顶 = max_hp 的 100%（add_shield 强制截断，旧档读档亦钳制）

var cell_size := 64

# Stage 2.5 美术接入层状态
var facing: int = Facing.DOWN   # 当前朝向（移动/攻击时由 main.gd 更新）
var sprite_id := ""             # 贴图基名 = 职业 class id（如 "bow_soldier"），空 = 无贴图走色块回退
var sprite_art := "auto"        # 立绘模式（兵种编辑器 classes.json sprite_art 注入；unit_factory 写入）：
								# auto  = 动画目录优先，缺失走静态回退链（原行为）
								# anim  = 仅用动画目录，缺失回退色块（不用静态图）
								# static = 强制静态回退链 <id>_down.png，忽略动画目录（美术单帧立绘接入用）
var portrait := ""              # 角色头像基名（assets/portraits/<名>.png；角色档案 character 引用装配，
								# 空 = 信息抽屉按 sprite_id → 单位名回退，见 info_drawer.update_info_panel）

# ---- 兵种职业设定 v2：专属能力支撑字段 ----
var class_id := ""          # 职业 id（classes.json 的 id，能力表 abilities.json 的 key；工厂写入）
var character_id := ""      # 角色档案 id（characters.json 引用装配；工厂写入，存档一并还原）
var talents := {}           # 固有天赋 id -> rank（ability-db/talents.json kind="talent"；角色档案 + 成长线授予，
							# 同天赋跨档取最高 rank = 升级语义；运行时只增不减，后续功能不可替换/移除）
var passives := {}          # 被动技能 id -> rank（ability-db/talents.json kind="passive"；后天获得、可增删，
							# 定义与天赋同库同 schema；结算与天赋在 ability_resolver 合并视图同口径生效）
# ---- 装备系统（2026-12-07）：背包只存 uid 引用，单位持引用 + 应用前基础值快照 ----
var equipped: Array = []       # 物品实例 uid 数组，长度 0~3；空槽以 null 占位或尾部缺省
var equip_base: Dictionary = {}  # 应用装备前的基础属性（战中换装从此处重算；读档原样还原不重算）
var moved_cells := 0        # 本行动段已移动格数（奔袭/不动增幅/冲锋击退用；回合开始复位，再行动授予时清零——分段判定，不继承上一段）
var re_action_used := false # 武术家再行动已用过（每回合1次；回合开始复位）
var re_action_pending := false # 再行动已授予、下一次攻击/技能伤害降低（出手后清除）
var canto := false          # 弓骑兵突击移动态：可继续移动但不可攻击/技能（待机后清除）
# ---- 英雄天赋支撑字段（2026-11-14 P1；出厂默认值，读档经 save_system/unit_factory 还原）----
var raid_cooldown := 0          # 奇袭剩余冷却回合（回合开始递减；≤0 可再触发）
var raid_grant_pending := false # 奇袭击杀已触发、待 _finish_action 授予再行动
var evil_genius_stacks := 0     # 邪恶天才攻击堆叠（击杀敌方/友方死亡累加，上限见天赋 cap）
var death_save_used := false    # 含不畏死免死已消耗（每场战斗 1 次）
var death_save_scale := 0.0     # 免死恢复比例（0 = 无此能力；出厂由 abilities.init_unit_talent_state 填）
var _death_counted := false     # 死亡已计入邪恶天才/奇袭通报（dead_cleanup 列表含重复项时防重复计数）
# ---- 框架规则支撑字段（2026-11-19 设计.xlsx v6 默认规则页）----
var guard_used := false         # 护卫承伤本回合已用（每回合 1 次；行动结束 upkeep 复位）
var acted := false              # 本行动段是否发动过攻击/技能（威压判定用；upkeep 结算威压后复位）
var overawe_triggers := 0       # 威压（张奇）本回合已触发次数（每回合 max_triggers 次；回合开始复位）
var mp_spent_this_cast := 0     # 本次施法实际消耗的 MP（紧急补给"耗全部 MP 回等量 HP"用，_cast_skill 写入）
var dying := false              # 阵亡演出中（death 播完前）：仍占格不可被选/被命中（main._remove_dead 延迟出列，2026-11-20）
# ---- 单角色 AI（2026-11-26 AI 类型批次）：每单位独立行为类型 + 参数，调度本体在 ai_controller.gd ----
# 关卡 JSON 单位条目可选 "ai": {"type","point","area","turns","radius"}；全部缺省 = default（旧行为零变化）
var ai_type := "default"        # default / hold（坚守原地） / advance（向目标点移动） / turret（炮台） / alert（警戒） / guard（区间守卫）
var ai_point := Vector2i(-1, -1)  # hold/advance 的目标坐标（锚点格）；(-1,-1) = 未设置（炮台/警戒忽略）
var ai_area_a := Vector2i(-1, -1)  # guard 守卫区间的角点 1（锚点格）；(-1,-1) = 未设置（guard 退化为炮台）
var ai_area_b := Vector2i(-1, -1)  # guard 守卫区间的角点 2（对角锚点格）；两点任缺 = 区间未设置
var ai_turns := 0               # 生效回合数（按全局回合计，0 = 永久）；到期自动降级 default
var ai_start_turn := 0          # 生效起始全局回合（出生/读档时落账，main._spawn_unit 写）；到期判定 = turn_no ≥ start + turns
var ai_next := ""               # guard 抵达切换目标：守卫巡逻抵达区间中心后一次性转为该 AI（空 = 不切换，常驻守卫）
# 警戒区 = 自身辐射范围（可达落点 ∪ 攻击覆盖，threat_map.for_unit 同源口径，与画面危险区显示
# 逐格一致）——不设独立半径参数：两套范围标准并存会混淆玩家、且自定义半径无可视化（设计裁定）

var _body: ColorRect
var _border_segs: Array[ColorRect] = []  # 选中框 = footprint 四边细框（Stage 2.6：大单位沿外轮廓高亮）
var _info_border_segs: Array[ColorRect] = []  # 信息查看白框：与黄框同几何四边细框，独立开关/颜色
var _info_backing: ColorRect       # 信息查看衬底（P1）：footprint 范围深色半透明底，与白框同步显隐
var _selected := false              # 行动选中（黄框）状态——白框优先级判定用
var info_highlighted := false       # 信息查看白框开关（被行动选中时由 _refresh_info_border 压制）
# ---- 技能瞄准态外显（2026-12-03 操作交互重构）：头顶悬浮技能圆图标 + 选中框转琥珀金 ----
# 与抽屉技能格金色描边同一套生命周期（main._sync_casting_indicators 单一出口驱动）：
# 单位在"选择技能释放目标"态时，头顶挂与技能格同图的小圆图标（浮动动画），选中框由队伍色转琥珀金，
# 与常规选中（移动/普攻待命）一眼区分
var _casting := false               # 瞄准态开关
var _cast_badge: PanelContainer     # 头顶悬浮技能徽标（buff 行正上方）：贴图图标 or emoji 字形，琥珀金边
var _cast_icon_base := Vector2.ZERO   # 徽标基准位（buff 行同款几何，不含视觉中心偏移/浮动）
var _cast_bob_t := 0.0              # 徽标浮动相位
var _border_base := Color.WHITE     # 选中框基准色（队伍色，构建期记录；瞄准态切换琥珀金后复位用）
var _pulse_t := 0.0                 # 选中呼吸动画相位（P1：选中框透明度正弦脉动）
# 激活态呼吸晃动（贴图层自带正弦微晃）：未行动单位持续轻晃，行动结束/阵亡立即冻结回正。
# 与选中框脉动共用 _process（_selected or _sway_active 任一即开表）
var _sway_t := 0.0                  # 晃动相位（秒，累计）
var _sway_active := false           # 晃动开关（refresh_tint/play_action(death) 统一驱动）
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
var _anim_tex_sizes: Dictionary = {}  # 动画名 -> 帧边长：混帧尺寸单位（如新 46px 与旧 32px 共存）按各自动画实际边长缩放
var _anim_action := "idle"            # 当前动作（face_toward 换向时保持动作只换方向）
var _anim_dead := false               # 阵亡态：death 播完停末帧，拒绝再切动作
# ---- 程序化动作层运行时状态（帧目录缺失时生效；与帧模式互斥，同一时刻至多一层在演）----
var _proc_action := ""              # 当前程序化动作（"" = 无演出，纯呼吸）
var _proc_t := 0.0                  # 动作已播时长（秒）
var _proc_dir := Vector2.DOWN       # 动作方向轴（单位向量）：attack=面向，hit=远离攻击者
var _proc_rot_mul := 1.0            # 旋转方向系数（hit 按远离方向定倾斜正负，竖向命中=0 不倾斜）
var _proc_off := Vector2.ZERO       # 当前帧位移（世界像素，呼吸晃动在其上叠加）
var _proc_rot := 0.0                # 当前帧旋转（弧度）
var _proc_scale := 1.0              # 当前帧缩放倍率
var _proc_tint := Color.WHITE       # 当前帧明暗/淡出系数（乘在整组压暗之上）
var _base_scale := Vector2.ONE      # 贴图基准缩放（_update_sprite 设定，动作缩放乘其上）
var _anim_base_scale := Vector2.ONE  # 帧动画基准缩放（_apply_anim_scale 设定，动作/形变缩放乘其上）
var _deform_action := ""             # 形变演出中动作（"" = 无；"挤压-释放-归位"通道，帧/程序化双渲染路径通用）
var _deform_t := 0.0                 # 形变已播时长（秒）
var _deform_sq := 1.0                # 当前沿轴挤压倍率（<1 压缩 / >1 拉伸；垂直轴取倒数保体积）
var _deform_dir := Vector2.DOWN      # 形变轴向（attack=面向，hit=受力方向；锁主轴，横/纵自动映射 scale.x/y）
var _deform_segs: Array = []         # 解析后的形变时间段（attack 时长锚定 action_impact_time）
var _buff_marks: HBoxContainer  # 常驻 buff 指示行（单位头顶上方；红框减益/绿框增益 + 剩余回合角标）
var icon_db: IconDB         # P3 职业图标解析（main._spawn_unit 注入；测试裸建 Unit 时为 null，走首字兜底）
var hd2d: HD2DService       # HD2D 光照装配器（main._spawn_unit 注入；测试裸建为 null → 静默无光照回退）
var _class_chip: PanelContainer  # P3 敌我识别第一层：血条左侧职业图标芯片（边框 = 队伍色；图标缺省职业首字兜底）
var _hp_bar_bg: ColorRect    # HP 条底框/条底（悬浮条组内；常规单位 = 暗化队伍色，大型单位为 2px 金框）
var _hp_bar_fill: ColorRect  # HP 条填充段（P3 分阵营：绿=己方 / 红=敌方）
var _mp_bar_bg: ColorRect    # MP 条底色（max_mp=0 时不创建）
var _mp_bar_fill: ColorRect  # MP 条蓝色填充段
var _shield_overlay: ColorRect  # 护盾覆盖段（P0-2：血条空血段上的白段，起点=填充末端；血条子节点随 HP 刷新位移，条组几何不再随护盾伸缩）
var _bar_plate: ColorRect    # 条组悬浮衬底（P0-1：footprint 顶缘上方 2px 的深底，压住地形/贴图保证条可读）
var _bar_group_h := 0.0      # 条组总高（HP 条 + 间隙 + MP 条几何高；buff 指示行定位用）
# ---- 伤害预览层（2026-11-09 交互改版）：范围技选中时头顶血条显示"结算后状态"，取代中央弹窗 ----
# _hp_preview_remain ≥ 0 = 预览态开启（值 = 结算后血量）；失血段半透明红闪烁，治疗段半透明绿，
# 确定击杀血条上方红×。数据由 main._aoe_bar_preview 经与结算同口径的公式计算后注入
var _hp_preview_remain := -1        # 预览态：结算后剩余血量（-1 = 预览关闭）
var _hp_preview_heal := false       # 治疗预览（绿段）/ 伤害预览（红段）
var _hp_preview_lethal := false     # 确定击杀（红×外显）
var _hp_preview_t := 0.0            # 闪烁相位
var _hp_preview_seg: ColorRect      # 结算前后差值段（失血=红闪烁 / 恢复=绿）
var _hp_preview_kill: Label         # 确定击杀红×（血条上方）
# ---- 俯瞰模式（战略缩略图，2026-11-14）：镜头拉高后细节层整体换成轻量标记 ----
var _overview_on := false          # 俯瞰渲染态（main._set_overview 驱动）
var _ov_root: Node2D = null        # 俯瞰标记根（首次进入懒构建，零开销常驻）
var _ov_dot: Polygon2D = null      # 队伍色圆点（半径随 HP 比例：半血 = 半圆）
var _ov_dir: Polygon2D = null      # 朝向三角（顶点指向 facing）


## 用 JSON 字典初始化属性（必须在加入场景树之前调用）
func setup(data: Dictionary, p_cell_size: int) -> void:
	cell_size = p_cell_size
	team = str(data.get("team", "player"))
	unit_name = str(data.get("name", "单位"))
	ref_id = str(data.get("ref", ""))
	drop_supply = maxi(0, int(data.get("drop_supply", 0)))  # 击杀悬赏（辎重系统批次①；旧关卡/旧档无此字段 = 0）
	hp = int(data.get("hp", 10))
	max_hp = hp
	move = int(data.get("move", 3))
	atk = int(data.get("atk", 5))
	def = int(data.get("def", 0))
	range = int(data.get("range", 1))
	range_pattern = Rules.norm_range_pattern(str(data.get("range_pattern", "diamond")))
	# 技能与冷却：冷却统一初始化为 0（可使用）
	skills = []
	for skill_id: Variant in data.get("skills", []):
		skills.append(str(skill_id))
		cooldowns[skill_id] = 0
	# 法力值：JSON 可配 "mp": 10；缺省 0/0 = 无蓝条不显示
	mp = int(data.get("mp", 0))
	max_mp = mp
	# 固定回蓝：兵种表 base.mp_regen（设计.xlsx v6 口径），缺省 1
	mp_regen = int(data.get("mp_regen", 1))
	# 生命恢复：兵种表 base.hp_regen（设计表「HP恢复」，北地虎卫/张奇/胡敌 1/回合），缺省 0 = 不恢复
	hp_regen = int(data.get("hp_regen", 0))
	# 体型：缺省 1（向后兼容旧关卡/旧存档），非法值钳制 1~3
	size = clampi(int(data.get("size", 1)), 1, 3)
	# 视觉档位：缺省 small=1.0（旧职业/旧档无 tier 字段，行为与现状完全一致）
	tier = str(data.get("tier", "small"))
	tier_scale = clampf(float(TIER_SCALES.get(tier, 1.0)), 1.0, 2.0)
	# 头像基名：缺省 ""（角色档案可配；旧关卡/旧档无此字段，信息抽屉走回退链）
	portrait = str(data.get("portrait", ""))


## 锚点格（position 语义 = 锚点格中心；占用矩形从锚点向右下延伸 size 格）
func anchor_cell() -> Vector2i:
	return Vector2i((position / float(cell_size)).floor())


## 脚点（footprint 下缘中心）：地面锚定特效（火计/巨浪/补给类，origin 在帧底部的特效）的落点。
## = position + 视觉中心偏移 + footprint 半高；随体型自适应（1×1 与 2×2 均落在脚下地面）
func ground_point() -> Vector2:
	var half := float(size) * cell_size / 2.0
	return position + _visual_offset() + Vector2(0, half)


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
	if _body != null:
		return  # 视觉骨架已建——工厂 restore_facing 会抢先触发 _update_sprite 建 _sprite（见下），
		# _ready 再入树时本函数可能重入；无哨兵则 _sprite 被盲点重建、旧件成孤儿节点残留：
		# 两张同贴图叠绘（待机"重影"、阵亡时孤儿原地站立"图片重复"的元凶，2026-11-19 实证）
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
	_border_base = sel_color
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

	# P0 状态条组（2026-11-08 重构，详见 docs/战场单位状态条组调整方案.md）：
	# 条组沉入自身 footprint 顶缘下方 4px（组底贴自身色块顶缘上方 2px）——2026-11-08 五调（实机反馈）：
	# 宁可微遮自身角色、不越界遮挡上方格子的角色；衬底压地形/贴图保证条在任何底色上可读。
	# 自上而下 = HP 条（含护盾覆盖段 + 分段刻度）→ MP 条；条宽 = cell_size×size − 20（1×1@64 = 44，较旧 22 翻倍）。
	# 常规：HP 条高 7（inset 1）；大型单位（size≥2）：HP 条高 11 + 2px 金框（inset 3）。
	# MP 条（2px 填充 + 2px 暗边）紧随 HP 条下方（间隙 1px）；max_mp=0 的单位不创建不显示（预留几何不变）。
	# 2026-11-08 二调（实机反馈"太厚遮角色"）：血/蓝条压扁 12→8 / 6→4（Boss 16→12），扁条 + 衬底保可读
	# 2026-11-08 三调（实机反馈"整体还是太高"）：再压 8→7 / 4→3（Boss 12→11），条组总高 13→11
	# 2026-11-08 五调（实机反馈"别遮上方角色"）：蓝条回退 3→4；条组由悬浮顶缘上方 2px 改为沉入顶缘下方 4px
	# 血条 4 段刻度（P0-3：XCOM/TFT 式 1px 暗线）——掉血以"格"为单位可感知，无数值也能量化。
	# P3 布局：组左端职业图标芯片（阵营第一层），缩至 10px 不再挤压条宽，整组水平居中。
	var is_boss := size >= 2
	var hp_h := 11 if is_boss else 7
	_hp_inset = 3.0 if is_boss else 1.0
	var chip_box := 10  # 职业图标芯片宽度（P0-1：12→10，高度 = 组总高；横向预算让给血条）
	var gap := 2  # 芯片与血条横向间隙
	var bar_gap := 1  # 血条与蓝条纵向间隙（1px 贴紧，仍在两色间留一道暗缝）
	var bar_w := cell_size * size - 20  # 条宽（1×1@64 = 44 / 2×2@64 = 108，随体型线性放大）
	var group_h := hp_h + bar_gap + 4  # HP 条 + 间隙 + MP 条几何高 = 芯片拉高目标（max_mp=0 也保持同高；MP 条高 4）
	_bar_group_h = group_h
	var group_top := -cell_size * size / 2.0 + 4.0 - group_h  # 组顶：组底 = footprint 顶缘 + 4（沉入自身格子，微遮自身不遮上方）
	var total := chip_box + gap + bar_w  # 条组总宽（1×1 = 56）
	var chip_x := -total / 2.0  # 芯片左缘（组水平居中）
	var bar_x := chip_x + chip_box + gap  # 血条/蓝条左缘
	# 悬浮衬底（P0-1：压地形/贴图，保证条在任何底色上可读；chrome 恒定不参与置灰）
	_bar_plate = ColorRect.new()
	_bar_plate.size = Vector2(total + 6, group_h + 6)
	_bar_plate.position = Vector2(chip_x - 3, group_top - 3) + vo
	_bar_plate.color = BAR_PLATE
	_bar_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_plate.z_index = 1  # 条组统一提至 z=1（贴图/色块 z=0 之上）：被上方单位压住时 UI 仍盖过其角色（2026-11-08 实机反馈）
	add_child(_bar_plate)
	# HP 条（上）：大型单位底框用金色当 2px 框（内缩 2 的暗底 + 内缩 3 的填充）
	_hp_bar_bg = ColorRect.new()
	_hp_bar_bg.size = Vector2(bar_w, hp_h)
	_hp_bar_bg.position = Vector2(bar_x, group_top) + vo
	if is_boss:
		_hp_bar_bg.color = Color(1.0, 0.82, 0.25)  # Boss 金框（稀有度优先于队伍色；Boss 恒敌，金框+红填充不冲突）
	else:
		_hp_bar_bg.color = HP_FRAME_PLAYER if team == "player" else HP_FRAME_ENEMY  # P3 第二层：条底 = 暗化队伍色（保阵营色相，暗底衬亮填充）
	_hp_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar_bg.z_index = 1  # 同条组 z=1（低于棋盘角标 2/光标 3/标记 4，高于一切单位贴图）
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
	# 护盾覆盖段（P0-2：TFT/LOL 式）——血条空血段上的白段，起点 = 填充末端（随 HP 刷新位移），
	# 宽 = shield/max_hp × 内宽、右缘钳在条尾（hp+shield 可超上限，溢出部分不绘制）；无盾即宽 0，条组几何永不伸缩/跳动
	_shield_overlay = ColorRect.new()
	_shield_overlay.color = SHIELD_FILL
	_shield_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar_bg.add_child(_shield_overlay)
	# 伤害预览段（2026-11-09）：结算前后差值段——掉血 = 半透明红（_process 闪烁），
	# 治疗 = 半透明绿；压在填充段之上、分段刻度之下（刻度任何状态下可见）。显隐由预览态驱动
	_hp_preview_seg = ColorRect.new()
	_hp_preview_seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_preview_seg.visible = false
	_hp_bar_bg.add_child(_hp_preview_seg)
	_refresh_hp_bar()  # 同时刷新护盾覆盖段起点与数值浮签
	# 分段刻度 ×3（压整条，置于护盾覆盖段之上——刻度在任何状态下可见；几何恒定，构建期一次到位）
	var tick_inner := bar_w - 2.0 * _hp_inset
	for k: int in range(1, 4):
		var tick := ColorRect.new()
		tick.size = Vector2(1, hp_h - 2.0 * _hp_inset)
		tick.position = Vector2(_hp_inset + tick_inner * k / 4.0, _hp_inset)
		tick.color = BAR_TICK
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hp_bar_bg.add_child(tick)
	# 伤害预览击杀标记（2026-11-09）：确定击杀时血条上方红×，与预览段同步显隐
	_hp_preview_kill = Label.new()
	_hp_preview_kill.text = "×"
	_hp_preview_kill.add_theme_font_size_override("font_size", 28 if is_boss else 20)
	_hp_preview_kill.add_theme_color_override("font_color", Color(0.95, 0.12, 0.10))
	_hp_preview_kill.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_preview_kill.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hp_preview_kill.size = Vector2(30, 28)
	_hp_preview_kill.position = Vector2(-15, group_top - 32) + vo  # 血条组正上方，水平居中于视觉中心
	_hp_preview_kill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_preview_kill.z_index = 2  # 盖过其他单位 z=1 条组，红×不被相邻血条压住
	_hp_preview_kill.visible = false
	add_child(_hp_preview_kill)
	# P3 第一层识别：职业图标芯片——条组左端竖条卡（宽 10、高 = 血条+蓝条总高），2px 队伍色边框（玩家蓝 / 敌人红），
	# 芯片内 = 职业图标（icon_db skills/<class_id>，与底部抽屉天赋芯片同一回退链）→ 职业名首字兜底。
	# 信息挂在单位自身状态条组上，不污染棋盘地面（2026-11-01：替代已撤的"脚底队伍色带"，HD2D 观感）。
	_class_chip = PanelContainer.new()
	_class_chip.size = Vector2(chip_box, group_h)  # 宽 10、高 = 血条+蓝条总高（垂直拉满，顶底与两条对齐）
	_class_chip.position = Vector2(chip_x, group_top) + vo  # 顶对齐血条顶
	_class_chip.add_theme_stylebox_override("panel",
		UITheme.chip_style(Color(0.10, 0.12, 0.10), COLOR_PLAYER if team == "player" else COLOR_ENEMY))
	_class_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_class_chip.z_index = 1  # 同条组 z=1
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
	# MP 条（下，与 HP 条间隙 1px 贴紧，高度恒定 4 = 2 填充 + 2 暗边，几何不随 max_mp 变化；五调回退 3→4）
	if max_mp > 0:
		_mp_bar_bg = ColorRect.new()
		_mp_bar_bg.size = Vector2(bar_w, 4)
		_mp_bar_bg.position = Vector2(bar_x, group_top + hp_h + bar_gap) + vo
		_mp_bar_bg.color = Color(0.06, 0.06, 0.08)
		_mp_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_mp_bar_bg.z_index = 1  # 同条组 z=1
		add_child(_mp_bar_bg)
		_mp_bar_fill = ColorRect.new()
		_mp_bar_fill.position = Vector2(1, 1)
		_mp_bar_fill.color = MP_FILL  # P0-4：提亮一档，暗底上对比更清晰
		_mp_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_mp_bar_bg.add_child(_mp_bar_fill)
		_refresh_mp_bar()
	# 精确数值（HP/盾/蓝）由点击后的信息抽屉承担——战场条组不再做数值浮签（2026-11-08 实机反馈撤销 P1-A：
	# 点击即见角色信息面板，浮签属重复信息）；条组只负责比例 + 刻度 + 护盾覆盖段的态势读数

	# 贴图渲染层：压在色块之上、选中框/HP 标签/状态条组之下（后三者照常显示）
	# Sprite2D 默认居中于 position（锚点格中心），大单位需手动移到 footprint 视觉中心
	# _sprite 判空：可能被 restore_facing → _update_sprite 抢先建过（工厂出生朝向），复用不重建
	if _sprite == null:
		_sprite = Sprite2D.new()
		add_child(_sprite)
		move_child(_sprite, 1)
	_sprite.position = vo
	# 序列帧动画层（批次③）：与 _sprite 同层互斥——有动画目录时动画层接管显示，无目录时本层恒隐藏
	if _anim == null:
		_anim = AnimatedSprite2D.new()
		_anim.visible = false
		_anim.animation_finished.connect(_on_anim_finished)
		add_child(_anim)
		move_child(_anim, 1)
	_anim.position = vo
	_update_sprite()

	# 常驻 buff 指示行（单位头顶上方，任何选中状态下都可见）：
	# 每 buff 一个 16×16 指示块（暗底 + 红/绿 2px 边框 + 剩余回合数字），整行按内容居中
	_buff_marks = HBoxContainer.new()
	_buff_marks.add_theme_constant_override("separation", 2)
	_buff_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 不拦截棋盘点击
	_buff_marks.z_index = 1  # 头顶 UI 同条组 z=1（高于一切单位贴图）
	add_child(_buff_marks)
	refresh_buff_marks()

	# 技能瞄准态悬浮徽标（2026-12-03）：紧贴血条组上方 24×24（2026-12-03 二调：实机反馈原 buff 行
	# 上方位置过高，下移为血条组衬底顶上方 2px、浮动 ±1px 不触血条；有 buff 时 buff 行自动让位到徽标上方，
	# 见 refresh_buff_marks），琥珀金边暗底（与 buff 指示块同语言），
	# 内容 = 技能贴图图标（圆裁剪）或配置 emoji 字形（与抽屉技能格同款回退链）；
	# 显隐/内容 by set_casting_skill，平时零开销隐藏
	_cast_icon_base = Vector2(-12.0, -cell_size * size / 2.0 + 4.0 - _bar_group_h - 3.0 - 2.0 - 24.0)
	_cast_badge = PanelContainer.new()
	_cast_badge.custom_minimum_size = Vector2(24, 24)
	_cast_badge.position = _cast_icon_base + vo
	_cast_badge.add_theme_stylebox_override("panel",
		UITheme.chip_style(Color(0.10, 0.12, 0.10), Color(1.0, 0.78, 0.30)))
	_cast_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cast_badge.z_index = 2  # 盖过 z=1 条组/buff 行
	_cast_badge.visible = false
	add_child(_cast_badge)

	refresh_tint()
	_apply_hd2d()  # HD2D：建完视觉骨架后补挂（覆盖工厂期 restore_facing 抢建的 sprite/anim）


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


## 直接按方向向量设置面向（face_toward 的格点版对 1×1 之外的侧面格有主轴歧义，方向选择用本函数）：
## 巨浪类"选四向施法"在结算前调用，面积函数（targeting 口径）读 facing 即得所选方向
func face_dir(d: Vector2i) -> void:
	match d:
		Vector2i(1, 0):
			facing = Facing.RIGHT
		Vector2i(-1, 0):
			facing = Facing.LEFT
		Vector2i(0, 1):
			facing = Facing.DOWN
		Vector2i(0, -1):
			facing = Facing.UP
		_:
			return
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
				flip = t != null  # 单图兜底：正面图镜像充当左向（否则角色永不左右转向）
		Facing.RIGHT:
			t = _load_dir_tex("_right")
			if t == null:
				t = _load_dir_tex("_side")  # 侧面原图即朝右，不翻转
			if t == null:
				t = _load_dir_tex("_down")  # 单图兜底：正面图原样即右向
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
## 存在性判定经 AssetProbe（编辑器双探防缓存骗存在性；导出版单探重映射，FileAccess 对导入资源恒 false）
func _load_dir_tex(suffix: String) -> Texture2D:
	var path := CHAR_DIR + sprite_id + suffix + ".png"
	if not AssetProbe.asset_exists(path):
		return null
	return load(path) as Texture2D


## HD2D 单位法线装配出口（M3）：只给当前可见渲染层挂材质，静态/动画两条路径统一。
## 源图路径从贴图 resource_path 反推（AtlasTexture 取其 atlas），零重复回退链；
## hd2d=null / 关配置 / 缺法线图 → apply 内部静默跳过，永不破图。
func _apply_hd2d() -> void:
	if hd2d == null:
		return
	if _anim != null and _anim.visible and _anim.sprite_frames != null:
		# 动画层：当前帧条带 = AtlasTexture.atlas（切动作时由 _refresh_anim_direction 重调本函数）
		var ft: Texture2D = _anim.sprite_frames.get_frame_texture(_anim.animation, _anim.frame)
		if ft == null:
			return
		var src := ft.resource_path
		if ft is AtlasTexture:
			var at := ft as AtlasTexture
			if at.atlas != null:
				src = at.atlas.resource_path
		if not src.is_empty():
			hd2d.apply(_anim, src, "characters")
		return
	if _sprite != null and _sprite.visible and _sprite.texture != null:
		var src2 := _sprite.texture.resource_path
		if not src2.is_empty():
			hd2d.apply(_sprite, src2, "characters")


## 按回退链解析结果同步 Sprite2D 与色块显隐：有贴图显 Sprite2D 隐 _body，全链缺失回退色块
## 批次③：动画目录存在时 AnimatedSprite2D 动画层整体接管（静态贴图/色块回退链原样保留）
func _update_sprite() -> void:
	# 强制动画目录模式：无动画目录时直接回退色块，不走静态贴图（兵种编辑器 sprite_art=anim）
	if sprite_art == "anim" and _ensure_anim_frames() == null:
		if _sprite != null:
			_sprite.visible = false
		if _anim != null:
			_anim.visible = false
		if _body != null:
			_body.visible = true
		return
	# 动画模式：idle_down.png 是入场券（_ensure_anim_frames 一次性探测构建）
	if sprite_id != "" and _ensure_anim_frames() != null:
		if _anim != null:
			if _sprite != null:
				_sprite.visible = false
			if _body != null:
				_body.visible = false
			# 缩放由 _refresh_anim_direction -> _apply_anim_scale 按动画实际帧边长设定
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
		# 注意：本分支可能在单位入树前被 restore_facing（工厂出生朝向）触发——
		# 此时 _build_visuals 尚未跑，建件后 position 保持默认，入树时由 _build_visuals 统一归位
		_sprite = Sprite2D.new()
		add_child(_sprite)
		move_child(_sprite, 1)
	_sprite.texture = tex
	_sprite.flip_h = resolved[1]
	# 目标边长 = cell_size×size − 10（1×1 = cell_size-10 旧值；2×2@64 = 118），随体型缩放；
	# 拉伸由项目级 nearest 过滤保证像素风（project.godot default_texture_filter=0）
	# 2026-11-19 修复：按贴图实际最长边缩放（旧口径固定除以 32px 帧边长，遇 54~78px 的
	# 大尺寸散图会放大 ~1.7 倍溢格；32×32 旧贴图行为不变）
	var target := float(cell_size * size - 10) * tier_scale  # ×视觉档位（骑兵 medium=1.2）
	var tex_side := float(maxi(tex.get_width(), tex.get_height()))
	var scale_factor := target / tex_side
	_sprite.scale = Vector2(scale_factor, scale_factor)
	_base_scale = _sprite.scale  # 程序化动作缩放乘算基准
	_sprite.visible = true
	if _body != null:
		_body.visible = false
	_refresh_overview_marker()  # 朝向变化同步俯瞰标记（无标记则零操作）
	_apply_hd2d()  # HD2D：静态贴图换向/换源后重挂法线（幂等；缺图静默）


## 俯瞰标记圆点生成（正 n 边形近似圆；懒构建，只建一次）
static func _ov_circle(radius: float, n := 22) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i: int in n:
		var a := TAU * float(i) / float(n)
		pts.append(Vector2(cos(a), sin(a)) * radius)
	return pts


## 俯瞰标记懒构建：暗底盘 + 队伍色圆点（半径随 HP）+ 朝向三角；几何按体型一次到位
func _build_overview_marker() -> void:
	var r := cell_size * size * 0.34  # 1×1@64 ≈ 22px；大体型按 footprint 线性放大
	_ov_root = Node2D.new()
	_ov_root.position = _visual_offset()
	_ov_root.z_index = 1  # 同状态条组层级：盖住地形底图，不盖棋盘角标/光标
	var base := Polygon2D.new()
	base.polygon = _ov_circle(r)
	base.color = Color(0.05, 0.06, 0.08, 0.92)  # 暗轮廓：任何底色上可读
	_ov_root.add_child(base)
	_ov_dot = Polygon2D.new()
	_ov_dot.polygon = _ov_circle(r - 2.5)
	_ov_dot.color = COLOR_PLAYER if team == "player" else COLOR_ENEMY
	_ov_root.add_child(_ov_dot)
	_ov_dir = Polygon2D.new()
	var t := r * 0.62
	_ov_dir.polygon = PackedVector2Array([
		Vector2(-t * 0.62, t * 0.5), Vector2(-t * 0.62, -t * 0.5), Vector2(t * 0.9, 0.0)])
	_ov_dir.color = Color(0.93, 0.94, 0.96, 0.95)
	_ov_root.add_child(_ov_dir)
	add_child(_ov_root)
	_refresh_overview_marker()


## 俯瞰标记刷新：圆点半径 = HP 比例（战略层血量读数）、朝向三角方位、阵亡隐藏。
## 挂载出口：_refresh_hp_bar（掉血/治疗）、_update_sprite（换向）、play_action（阵亡冻结）
func _refresh_overview_marker() -> void:
	if _ov_root == null:
		return
	_ov_root.visible = _overview_on and not _anim_dead
	if _ov_dot != null:
		var f := 1.0 if max_hp <= 0 else clampf(float(hp) / float(max_hp), 0.0, 1.0)
		_ov_dot.scale = Vector2.ONE * maxf(f, 0.12)  # 保底留芯：空血也可见存在
	if _ov_dir != null:
		var dirs: Array[Vector2] = [Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0)]
		var dir: Vector2 = dirs[facing]
		_ov_dir.rotation = dir.angle()
		_ov_dir.position = dir * (_ov_root.get_child(0).polygon[0].length() + 3.0 + _ov_dir.polygon[2].x)


## 俯瞰模式开关（main._set_overview 驱动）：
## 开 = 细节层整体隐藏（本体/贴图/动画/条组/芯片/buff 行/预览/双框），亮轻量标记；
## 关 = 显隐交还各既有刷新出口（_update_sprite/refresh_buff_marks/_refresh_hp_bar/set_selected/
##     _refresh_info_border），不直接拍 visible，避免与回退链/预览态双写打架
func set_overview(on: bool) -> void:
	if _overview_on == on:
		return
	_overview_on = on
	if on and _ov_root == null:
		_build_overview_marker()
	if _ov_root != null:
		_ov_root.visible = on and not _anim_dead
	if on:
		if _body != null:
			_body.visible = false
		if _sprite != null:
			_sprite.visible = false
		if _anim != null:
			_anim.visible = false
		if _bar_plate != null:
			_bar_plate.visible = false
		if _hp_bar_bg != null:
			_hp_bar_bg.visible = false
		if _mp_bar_bg != null:
			_mp_bar_bg.visible = false
		if _class_chip != null:
			_class_chip.visible = false
		if _buff_marks != null:
			_buff_marks.visible = false
		if _cast_badge != null:
			_cast_badge.visible = false  # 瞄准徽标同属细节层：俯瞰隐藏（退出后按 _casting 恢复）
		if _hp_preview_kill != null:
			_hp_preview_kill.visible = false
		for r: ColorRect in _border_segs:
			r.visible = false
		for r: ColorRect in _info_border_segs:
			r.visible = false
		if _info_backing != null:
			_info_backing.visible = false
	else:
		_update_sprite()          # 本体/贴图/动画层显隐交还回退链（含 _body）
		if _bar_plate != null:
			_bar_plate.visible = true
		if _hp_bar_bg != null:
			_hp_bar_bg.visible = true
		if _mp_bar_bg != null:
			_mp_bar_bg.visible = true
		if _class_chip != null:
			_class_chip.visible = true
		refresh_buff_marks()      # buff 行显隐按当前内容重建
		if _cast_badge != null:
			# 瞄准徽标随细节层恢复（俯瞰期间 set_casting_skill 不翻 _casting；无内容的只变色不挂徽标）
			_cast_badge.visible = _casting and _cast_badge.get_child_count() > 0
		_refresh_hp_bar()         # 预览段/护盾/击杀×显隐复位
		set_selected(_selected)   # 选中框复位（_set_state 已保证回 IDLE，此处恒 false，防御性）
		_refresh_info_border()    # 白框/衬底复位


## 选中状态框显隐：四边细框同步开关（大单位 = 整只 footprint 外轮廓高亮）
## 同时刷新白框——行动选中变化时白框让位/恢复（黄框优先级高于白框）
## P1：选中时开启呼吸动画（_pulse_t 归零），取消选中立即停表复位透明度；
## 开表口径统一走 _process_gate（选中 or 晃动 or 伤害预览闪烁）
func set_selected(value: bool) -> void:
	_selected = value
	for r: ColorRect in _border_segs:
		r.visible = value
		r.modulate = Color.WHITE
	if value:
		_pulse_t = 0.0
	_process_gate()
	_refresh_info_border()


## 技能瞄准态外显（2026-12-03）：头顶悬浮技能徽标（与抽屉技能格同图/同字形，浮动动画）
## + 选中框转琥珀金（与抽屉施法选中描边同色；区分于常规队伍色选中框）。
## active = 是否处于瞄准态（选中框变色以此为据，与徽标内容有无解耦）；
## tex/glyph = 技能图标贴图 / emoji 字形配置值（双双缺省 = 只变色不挂徽标）；
## 生命周期由 main._sync_casting_indicators 统一驱动
func set_casting_skill(active: bool, tex: Texture2D = null, glyph := "") -> void:
	_casting = active
	if _cast_badge != null:
		for child: Node in _cast_badge.get_children():
			child.queue_free()
		if tex != null:
			var icon_rect := TextureRect.new()
			icon_rect.texture = tex
			icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
			icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_cast_badge.add_child(icon_rect)
		elif glyph != "":
			# emoji 字形直显（与抽屉占位圆盘/能力管理器同口径：配置值为图形字符时原样上标签）
			var gl := Label.new()
			gl.text = glyph
			gl.add_theme_font_size_override("font_size", 15)
			gl.set_anchors_preset(Control.PRESET_FULL_RECT)
			gl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			gl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			gl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_cast_badge.add_child(gl)
		_cast_badge.visible = active and (tex != null or glyph != "") and not _overview_on
		_cast_bob_t = 0.0
	for r: ColorRect in _border_segs:
		r.color = Color(1.0, 0.78, 0.30) if _casting else _border_base
	refresh_buff_marks()   # 徽标显隐影响 buff 行让位（有无徽标两种栈位），同步重排
	_process_gate()


## 瞄准徽标是否实际显示（瞄准中 + 有内容 + 非俯瞰）——buff 行避让定位与浮动门控共用口径
func _cast_badge_active() -> bool:
	return _cast_badge != null and _cast_badge.visible


## _process 六职责：① 选中呼吸脉动（选中框透明度 0.72~1.0 正弦，约 1.8s 周期）；
## ② 激活态呼吸晃动（贴图/序列帧层正弦微晃）；③ 程序化动作求值（关键帧曲线推进）；
## ④ 伤害预览段闪烁（半透明红/绿段 alpha 脉动）；⑤ 瞄准态图标浮动（±2px，约 2.1s 周期）；
## ⑥ 挤压-释放形变推进（攻击预蓄/命中拉伸、受击凹势，帧/程序化双渲染路径通用）——六者独立门控
func _process(delta: float) -> void:
	if _sway_active:
		_sway_t += delta
	var layer_applied := false
	if _proc_action != "":
		_proc_t += delta
		_proc_evaluate()  # 内部统一走 _apply_visual_layer（含呼吸晃动叠加）
		layer_applied = true
	if _deform_action != "":
		_deform_t += delta
		# proc 分支本帧已走合成出口时只推进数值（其合成含 _deform_sq，一次出口口径一致，不重复应用）
		_deform_tick(not layer_applied)
	elif not layer_applied and _sway_active:
		_apply_visual_layer()  # 纯呼吸晃动：正弦相位推进后重算合成偏移
	# 伤害预览段闪烁：失血/恢复段以约 1.1s 周期在 0.15~0.85 间脉动（静态缺口感 + 克制噪音的平衡点）
	if _hp_preview_remain >= 0 and _hp_preview_seg != null and _hp_preview_seg.visible:
		_hp_preview_t += delta
		_hp_preview_seg.modulate.a = 0.5 + 0.35 * sin(_hp_preview_t * 5.5)
	# 瞄准态：技能徽标上下微浮动（基准位上方 0~-2px，2026-12-03 二调：±2 下调为 ±1，
	# 峰值不越 buff 行让位间隙、底缘恒不触血条组）
	if _cast_badge_active():
		_cast_bob_t += delta
		_cast_badge.position = _cast_icon_base + _visual_offset() \
			+ Vector2(0, -1.0 - 1.0 * sin(_cast_bob_t * 3.0))
	if not _selected:
		return
	_pulse_t += delta
	var a := 0.72 + 0.28 * sin(_pulse_t * 3.5)
	for r: ColorRect in _border_segs:
		r.modulate.a = a


## 呼吸晃动开关统一出口（refresh_tint 里 moved 变化 / play_action(death) 调用）：
## 激活 = 未行动且未阵亡；冻结时相位清零、贴图层偏移归位（vo = 视觉中心基准），
## _process 仅在"选中 or 晃动"时开表——关闭晃动且未选中时彻底停表零开销
func _update_sway() -> void:
	var active := not moved and not _anim_dead
	if active == _sway_active:
		return
	_sway_active = active
	if not active:
		_sway_t = 0.0
	_apply_visual_layer()  # 冻结/解冻统一走合成出口（动作演出中的位移不丢）
	_process_gate()


## _process 开表统一口径：选中 or 晃动 or 程序化动作 or 伤害预览闪烁 or 瞄准态图标浮动
func _process_gate() -> void:
	set_process(_sway_active or _selected or _proc_action != "" or _deform_action != "" or _hp_preview_remain >= 0 or _casting)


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
		_sprite.modulate = _group_tint()
	if _anim != null:
		_anim.modulate = _group_tint()
	# P2：血蓝条随整组降饱和（护盾覆盖段/刻度是血条子节点，随 _hp_bar_bg 一并降饱和，无需单列）
	if _hp_bar_bg != null:
		_hp_bar_bg.modulate = _body.modulate if _body != null else Color.WHITE
	if _mp_bar_bg != null:
		_mp_bar_bg.modulate = _body.modulate if _body != null else Color.WHITE
	# P3：职业图标芯片随整组降饱和（已行动单位连阵营标识一并变暗，"已行动"整组一致）
	if _class_chip != null:
		_class_chip.modulate = _body.modulate if _body != null else Color.WHITE
	# 呼吸晃动随行动状态联动：moved=true（行动结束置灰）→ 冻结回正；回合开始复位 → 重新晃起
	_update_sway()


## 整组压暗 × 程序化动作明暗系数（受击白闪 / 施法蓄光 / 阵亡淡出乘其上；行动结束置灰不白闪）
func _group_tint() -> Color:
	return (_body.modulate if _body != null else Color.WHITE) * _proc_tint


## 受到伤害并刷新 HP 条、护盾覆盖段与数值浮签
## 护盾先行吸收（罡气等伤害修正已在 combat_resolver.strike 公式层结算，这里只负责扣减）：
## 伤害穿透护盾的差额才扣 HP；护盾扣减不单独飘字（与伤害飘字同帧，避免双重数字噪音）
func take_damage(amount: int) -> void:
	var prev_hp := hp  # damaged 信号边沿评估用（unit_hp_below：掉血前口径）
	# 警戒受击惊醒（2026-11-27 设计裁定）：alert 敌方受任何正伤害即转 default——普攻/技能/AoE/
	# DoT/溅射全经本口；含被护盾全额吸收与致死被不畏死拦截的情形（"被打中了"就惊醒，不看掉没掉血）。
	# 只改 AI 不补行动：玩家回合内无敌方行动窗口，生效于它自己下个回合的 enemy_act 调度
	if amount > 0 and team == "enemy" and ai_type == "alert":
		ai_type = "default"
	# 含不畏死（陈坤仑）：致命伤害免疫一次并恢复到上限的 death_save_scale（每场战斗 1 次）——
	# 在护盾/扣血之前拦截，任何来源（普攻/技能/DoT/溅射）的致死伤害都触发
	if amount > 0 and hp > 0 and amount >= hp and death_save_scale > 0.0 and not death_save_used:
		death_save_used = true
		hp = maxi(1, int(round(max_hp * death_save_scale)))
		_refresh_hp_bar()
		death_saved.emit(self)
		return
	if shield > 0 and amount > 0:
		var absorbed := mini(shield, amount)
		shield -= absorbed
		amount -= absorbed
		refresh_shield_bar()  # 护盾被吸收：覆盖白段同步缩短（宽 0 即无痕，条组几何不动）
	hp = maxi(0, hp - amount)
	_refresh_hp_bar()
	if hp < prev_hp:
		damaged.emit(self, prev_hp)  # 实际掉血才发（护盾全额吸收不发）——关卡事件受伤/跌破阈值触发入口


## 受到治疗并刷新 HP 条（不会超过 max_hp）
func heal(amount: int) -> void:
	hp = mini(max_hp, hp + amount)
	_refresh_hp_bar()


## 刷新 HP 绿条填充段宽度（按内宽 = 条宽 − 2×_hp_inset 的比例；inset 给暗边/金框留位）；
## 同时刷新护盾覆盖段起点（= 填充末端，随 HP 缩短自动左移让位）
func _refresh_hp_bar() -> void:
	if _hp_bar_fill != null and max_hp > 0:
		var inner_w := _hp_bar_bg.size.x - 2.0 * _hp_inset
		_hp_bar_fill.size = Vector2(inner_w * float(hp) / float(max_hp), _hp_bar_bg.size.y - 2.0 * _hp_inset)
	_refresh_shield_overlay()
	_refresh_overview_marker()  # 俯瞰标记圆点随 HP 缩放（无标记则零操作）


## 获得护盾（土石/石拒/岩林经 skill_executor 调用本口，不直接改 shield 字段），刷新护盾覆盖段
## 可叠加累计，但封顶 = max_hp 的 100%（2026-11-08 规则）：超出部分丢弃，覆盖段永不会因叠盾无故顶满
func add_shield(amount: int) -> void:
	shield = clampi(shield + amount, 0, max_hp)
	refresh_shield_bar()


## 刷新护盾覆盖段（P0-2：TFT/LOL 式白段压在血条空血段上，不再独立成条）
func refresh_shield_bar() -> void:
	_refresh_shield_overlay()


## 护盾覆盖段几何（独立小函数：_refresh_hp_bar 与 refresh_shield_bar 共用入口）
## 起点 = 血条填充末端；宽 = shield/max_hp × 内宽，但**右缘钳死在条尾**——
## hp+shield 可超过 max_hp（护盾封顶只看盾值本身），不钳制会溢出血条（2026-11-08 实机反馈修复）；
## 溢出部分不绘制，受击掉血腾出空血段后白段自动延伸补齐，视觉上"盾一直在吸收"无跳变
func _refresh_shield_overlay() -> void:
	if _shield_overlay == null or _hp_bar_bg == null or max_hp <= 0:
		return
	var inner_w := _hp_bar_bg.size.x - 2.0 * _hp_inset
	var inner_h := _hp_bar_bg.size.y - 2.0 * _hp_inset
	var hp_w := inner_w * float(hp) / float(max_hp)
	var room := maxf(0.0, inner_w - hp_w)  # 空血段剩余宽度 = 白段可用上限
	_shield_overlay.position = Vector2(_hp_inset + hp_w, _hp_inset)
	_shield_overlay.size = Vector2(minf(inner_w * clampf(float(shield) / float(max_hp), 0.0, 1.0), room), inner_h)


# ---- 伤害/治疗预览（2026-11-09 交互改版：范围技选中时血条外显"结算后状态"） ----
## 开启预览：remain = 结算后血量（伤害 = max(0, hp−dmg)，治疗 = min(max_hp, hp+amount)）；
## lethal = 确定击杀（红×外显，仅伤害预览有意义）；heal = 治疗预览（绿段，无红×）。
## 预览态填充段改显"结算后"血量，差值段以半透明红（闪烁）/绿表达——数值由调用方按与结算
## 同口径的公式算好传入（main._aoe_bar_preview），本函数只做表现，不算账
func set_hp_preview(remain: int, lethal := false, heal := false) -> void:
	_hp_preview_remain = remain
	_hp_preview_heal = heal
	_hp_preview_lethal = lethal and not heal
	_hp_preview_t = 0.0
	_apply_hp_preview()
	_process_gate()


## 关闭预览：填充段/护盾覆盖段归位真实血量，差值段与红×收起
func clear_hp_preview() -> void:
	if _hp_preview_remain < 0:
		return
	_hp_preview_remain = -1
	_hp_preview_heal = false
	_hp_preview_lethal = false
	_refresh_hp_bar()  # 填充段与护盾覆盖段归位
	if _shield_overlay != null:
		_shield_overlay.visible = true
	if _hp_preview_seg != null:
		_hp_preview_seg.visible = false
		_hp_preview_seg.modulate = Color.WHITE
	if _hp_preview_kill != null:
		_hp_preview_kill.visible = false
	_process_gate()


## 预览态几何：填充段显示结算后血量；差值段 = 真实血量与结算后血量之间的区间
## （起点 = 两者较小者，终点 = 较大者；掉血从左缘闪红，治疗从右缘泛绿）；
## 护盾覆盖段预览态隐藏（受击先扣盾的细粒度不进预览，缺口语义已够）
func _apply_hp_preview() -> void:
	if _hp_preview_remain < 0 or _hp_bar_bg == null or max_hp <= 0:
		return
	var inner_w := _hp_bar_bg.size.x - 2.0 * _hp_inset
	var inner_h := _hp_bar_bg.size.y - 2.0 * _hp_inset
	var shown := clampi(_hp_preview_remain, 0, max_hp)
	var from := minf(float(hp), float(shown))   # 差值段起点
	var to := maxf(float(hp), float(shown))     # 差值段终点
	_hp_bar_fill.size = Vector2(inner_w * float(shown) / float(max_hp), inner_h)
	if _shield_overlay != null:
		_shield_overlay.visible = false
	if _hp_preview_seg != null:
		_hp_preview_seg.position = Vector2(_hp_inset + inner_w * from / float(max_hp), _hp_inset)
		_hp_preview_seg.size = Vector2(inner_w * (to - from) / float(max_hp), inner_h)
		_hp_preview_seg.color = Color(0.55, 0.95, 0.55, 0.85) if _hp_preview_heal \
			else Color(1.0, 0.25, 0.20, 0.85)  # 基准 alpha 由 _process 脉动调制
		_hp_preview_seg.visible = to > from
	if _hp_preview_kill != null:
		_hp_preview_kill.visible = _hp_preview_lethal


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
## stat_boost -> 直接加到对应属性（atk/def；technique 已随暴击体系移除）；mp_regen -> 累加到 mp_regen_bonus
## 调用时机：main.gd _build_world 中"职业公式/显式数值 → setup()"之后统一调用，
## 即顺序为 先基础值（职业/显式覆盖） → 后被动加成，被动永远叠加在最终基础值之上
func _apply_passives(defs: Dictionary) -> void:
	mp_regen_bonus = 0
	for sid: Variant in skills:
		if not defs.has(sid):
			continue
		var sdef: Dictionary = defs[sid]
		if str(sdef.get("gameplay", {}).get("type", "active")) != "passive":
			continue
		for eff: Variant in sdef.get("gameplay", {}).get("effects", []):
			if typeof(eff) != TYPE_DICTIONARY:
				continue
			match str(eff.get("kind", "")):
				"stat_boost":
					match str(eff.get("stat", "")):
						"atk": atk += int(eff.get("value", 0))
						"def": def += int(eff.get("value", 0))
						# "speed" 已随闪避属性移除（命中恒 100%，combat_resolver.hit_rate 注释）；speed 系被动需另做效果
				"mp_regen":
					mp_regen_bonus += int(eff.get("value", 0))
				# 预留：未来新效果 kind 在这里扩展


## ---- 阶段 B：buff 体系（属性修正层） ----
## 红线：战斗公式 / AI 评估 / 面板展示一律经 eff_* 读属性，禁止裸读基础值
## （buff 从不改写基础值，到期无需回减——eff_* 按需计算，天然免疫撤销算错账）

## 施加 buff（def = ability-db 仓库条目：duration/stack/max_stack 在 params，modifiers/debuff 在 gameplay；
## source = 施加者单位名；attacker = 施加者单位引用（DoT 快照其攻击用，可空））：按 stack 规则处理
## replace = 同 id 覆盖（旧实例移除）；refresh = 保留首次实例、剩余回合重置；stack = 并存（达 max_stack 上限忽略）
func add_buff(def: Dictionary, source: String, attacker: Unit = null) -> void:
	var bid := str(def.get("id", ""))
	var params: Dictionary = def.get("params", {})
	match str(params.get("stack", "replace")):
		"refresh":
			for b: BattleBuff in buffs:
				if b.id == bid:
					b.remaining = int(params.get("duration", 1))  # 重置剩余回合；来源保持首次施加者
					b.newborn = true  # 视同本次重新施加：自施刷新同样享受首拍保护
					b.self_applied = attacker != null and attacker == self
					refresh_buff_marks()
					buffs_changed.emit(self)
					return
			buffs.append(_new_buff(def, source, attacker))
		"stack":
			var same := 0
			for b: BattleBuff in buffs:
				if b.id == bid:
					same += 1
			if same >= int(params.get("max_stack", 3)):
				return  # 达叠加上限：忽略本次施加
			buffs.append(_new_buff(def, source, attacker))
		_:  # replace
			remove_buff(bid)
			buffs.append(_new_buff(def, source, attacker))
	refresh_buff_marks()
	buffs_changed.emit(self)


## 构建 buff 实例：DoT 类（gameplay.dot.scale）快照施加者攻击力为固定伤害值（施加后不受双方属性变化影响）
func _new_buff(def: Dictionary, source: String, attacker: Unit) -> BattleBuff:
	var b := BattleBuff.create(def, source)
	b.self_applied = attacker != null and attacker == self  # 自施标记：首个 tick 跳过衰减（见 tick_buffs）
	var dot: Dictionary = def.get("gameplay", {}).get("dot", {})
	if not dot.is_empty() and attacker != null and is_instance_valid(attacker):
		b.power = int(round(attacker.eff_atk() * float(dot.get("scale", 0.0))))
	return b


## 移除指定 id 的全部 buff；返回是否移除了实例
func remove_buff(bid: String) -> bool:
	var n := buffs.size()
	for i: int in range(buffs.size() - 1, -1, -1):
		if buffs[i].id == bid:
			buffs.remove_at(i)
	if buffs.size() != n:
		refresh_buff_marks()
		buffs_changed.emit(self)
		return true
	return false


## 行动结束衰减（main.action_end_upkeep 调用，buff 时钟 = 携带者自己的行动数，
## 2026-11-08 起替代旧的"队伍回合开始统一衰减"）：
## 剩余回合 -1，归零移除；返回是否有 buff 到期（调用方按需刷新展示）。
## 自施保护（2026-11-21 根治）：newborn 实例的首个 tick 只登记不判到期——
## self_applied（施加者==携带者）跳过本次衰减，保证"1 回合"自施增益至少存活到下一个敌方阶段
## （列阵当行动收尾即消失的问题）；敌方施加的减益不受保护，仍精确覆盖"下一次行动"
func tick_buffs() -> bool:
	var expired := false
	for i: int in range(buffs.size() - 1, -1, -1):
		var b: BattleBuff = buffs[i]
		if b.newborn:
			b.newborn = false  # 出生拍登记完毕；保护仅首个 tick 一次
			if b.self_applied:
				continue
		b.remaining -= 1
		if b.remaining <= 0:
			buffs.remove_at(i)
			expired = true
	if expired:
		refresh_buff_marks()
		buffs_changed.emit(self)
	return expired


## 属性修正统一出口：基础值 + buff 的 add 修正（先加） × mul 修正（后乘）
func eff_atk() -> int:
	return _eff_stat(atk, "atk")


func eff_def() -> int:
	return _eff_stat(def, "def")




func _eff_stat(base: int, stat: String) -> int:
	var add := 0
	var mul := 1.0
	for b: BattleBuff in buffs:
		for m: Variant in b.def.get("gameplay", {}).get("modifiers", []):
			if typeof(m) != TYPE_DICTIONARY or str(m.get("stat", "")) != stat:
				continue
			if str(m.get("op", "add")) == "mul":
				mul *= float(m.get("value", 1.0))
			else:
				add += int(m.get("value", 0))
	return int(round((base + add) * mul))


## 移动力修正出口：疑兵之计（gameplay.no_move）封印移动 = 0；否则基础值 + buff 修正（迟滞-1/振奋+1）
## 战斗公式/AI/移动显示统一经本函数，禁止裸读 move（与 eff_atk 同红线）
func eff_move() -> int:
	if buff_flag("no_move") != null:
		return 0
	return _eff_stat(move, "move")


## buff gameplay 标记查询：返回第一个携带该标记的 buff 的标记值（无则 null）。
## 供状态机制读取：no_move（疑兵）/dmg_dealt_mul（无力）/dmg_taken_mul（罡气）/remove_on/dot
## no_crit（致盲）随暴击体系一并移除（2026-11-20），buff_flag 机制保留
func buff_flag(key: String) -> Variant:
	for b: BattleBuff in buffs:
		if b.def.get("gameplay", {}).has(key):
			return b.def["gameplay"][key]
	return null


## 造成/受到伤害倍率（无力/罡气，多条相乘；无则 1.0）——combat_resolver.strike 公式层调用
func damage_dealt_mul() -> float:
	var m := 1.0
	for b: BattleBuff in buffs:
		var v: Variant = b.def.get("gameplay", {}).get("dmg_dealt_mul", null)
		if v != null:
			m *= float(v)
	return m


func damage_taken_mul() -> float:
	var m := 1.0
	for b: BattleBuff in buffs:
		var v: Variant = b.def.get("gameplay", {}).get("dmg_taken_mul", null)
		if v != null:
			m *= float(v)
	return m


## 移除所有 gameplay[key] == value 的 buff（触发式状态：钝刃/锐意 remove_on=attack、
## 无力 remove_on=deal_damage、罡气/疑兵 remove_on=take_damage）；返回是否有移除
func remove_buffs_by_flag(key: String, value: String) -> bool:
	var removed := false
	for i: int in range(buffs.size() - 1, -1, -1):
		if str(buffs[i].def.get("gameplay", {}).get(key, "")) == value:
			buffs.remove_at(i)
			removed = true
	if removed:
		refresh_buff_marks()
		buffs_changed.emit(self)
	return removed


## 是否携带指定 id 的 buff
func has_buff(bid: String) -> bool:
	for b: BattleBuff in buffs:
		if b.id == bid:
			return true
	return false


## 是否携带带指定 gameplay 标记的 buff（2026-11-20 框架：列阵"knockback_immune"击退免疫判定用）；
## "移除"类标记不查本函数——统一走 combat_resolver.strike 的 remove_on 口径（无力/罡气同款）
func has_buff_flag(key: String) -> bool:
	for b: BattleBuff in buffs:
		if b.def.get("gameplay", {}).has(key):
			return true
	return false


## 身上减益类 buff 数量（params.debuff=true；咒法"目标每携带1个负面状态"判定用）
func count_debuffs() -> int:
	var n := 0
	for b: BattleBuff in buffs:
		if bool(b.def.get("params", {}).get("debuff", false)):
			n += 1
	return n


## 行动结束 DoT（火炎）：快照伤害总和；clear_dot 在结算后调用（DoT 触发即消耗，不跨多次行动）
func dot_damage() -> int:
	var total := 0
	for b: BattleBuff in buffs:
		if b.def.get("gameplay", {}).has("dot"):
			total += int(b.power)
	return total


## 移除全部 DoT 类 buff（结算后消耗）
func clear_dot() -> void:
	for i: int in range(buffs.size() - 1, -1, -1):
		if buffs[i].def.get("gameplay", {}).has("dot"):
			buffs.remove_at(i)
	refresh_buff_marks()
	buffs_changed.emit(self)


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
	# 行底贴条组衬底顶上方 4px（条组随五调下沉后 buff 行同步下移，不与衬底/血条重叠）；
	# 衬底顶 = -cell_size×size/2 + 4 − 条组高 − 3，整行水平居中于视觉中心
	var top := -cell_size * size / 2.0 + 4.0 - _bar_group_h - 3.0 - 4.0 - 16.0
	# 瞄准徽标显示时 buff 行让位到徽标上方（徽标顶 = 衬底顶 − 2 − 24，行底再留 3px 间隙
	# 盖过徽标浮动峰值 −2px，两边都不互遮）
	if _cast_badge_active():
		top = -cell_size * size / 2.0 + 4.0 - _bar_group_h - 3.0 - 2.0 - 24.0 - 3.0 - 16.0
	_buff_marks.position = Vector2(-w / 2.0, top) + _visual_offset()
	_buff_marks.visible = n > 0


## 单个 buff 指示块：暗底 16×16 Panel + 2px 语义色边框（debuff 红 / 增益绿）+ 剩余回合数字
func _make_buff_mark(b: BattleBuff) -> Panel:
	var border := Color(0.95, 0.35, 0.35) if bool(b.def.get("params", {}).get("debuff", false)) else Color(0.40, 0.90, 0.50)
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

# 激活态呼吸晃动参数：纵向只向上抬 0~−2px（呼吸式起伏），横向半频 ±1px 微摆，
# 角速度 0.6×TAU rad/s ≈ 1.7s 周期（2026-11-19 调参：实机反馈 2.5s 过慢不明显，回调至 1.7s——
# 此前"重影"真凶是 _sprite 孤儿节点双份叠绘，已修复，与晃动速度无关）
const SWAY_AMP_Y := 2.0
const SWAY_AMP_X := 1.0
const SWAY_SPEED := TAU * 0.6

# ---------------- 程序化动作层（2026-11-19）：单图 2D 驱动五态+阵亡 ----------------
# 触发条件：无序列帧目录（_ensure_anim_frames 返回 null）→ 静态贴图/色块单位也走本层演出。
# 机制：每个动作 = 关键帧段序列（预蓄 → 发力 → 卡帧 → 回弹），段内按缓动曲线插值；
# 动作空间约定：ox = 沿 _proc_dir 的位移（像素，+ = 该方向），oy = 世界纵向（+ = 下沉），
# rot = 倾斜度（度，乘 _proc_rot_mul 定向），sc = 缩放倍率，tn = 明暗倍率，fade = 段末淡出。
# osc 段特殊：nx 叠加世界横向 ±osc 正弦摆动（施法左右晃，与朝向无关）。
const PROC_PROFILES := {
	"attack": [
		{"dur": 0.09, "ease": "out_quad", "ox": -4.0, "sc": 0.97},
		{"dur": 0.12, "ease": "in_quad", "ox": 10.0, "sc": 1.07, "tn": 1.12},
		{"dur": 0.12, "ease": "linear", "ox": 10.0, "sc": 1.07, "tn": 1.12},
		{"dur": 0.18, "ease": "out_back", "ox": 0.0, "sc": 1.0, "tn": 1.0},
	],
	"hit": [
		{"dur": 0.08, "ease": "out_quad", "tn": 1.6},
		{"dur": 0.12, "ease": "out_cubic", "ox": 5.0, "oy": -2.0, "rot": 14.0, "sc": 0.97, "tn": 1.0},
		{"dur": 0.15, "ease": "linear", "ox": 5.0, "oy": -2.0, "rot": 14.0, "sc": 0.97},
		{"dur": 0.22, "ease": "out_quad", "ox": 0.0, "oy": 0.0, "rot": 0.0, "sc": 1.0},
	],
	"cast": [
		{"dur": 0.15, "ease": "out_quad", "oy": -5.0, "tn": 1.15},
		{"dur": 0.45, "ease": "linear", "oy": -5.0, "osc": 5.0, "cycles": 2.0, "tn": 1.0, "tn_osc": 0.25},
		{"dur": 0.12, "ease": "in_quad", "oy": 2.0, "tn": 1.25},
		{"dur": 0.13, "ease": "out_quad", "oy": 0.0, "tn": 1.0},
	],
	"death": [
		{"dur": 0.35, "ease": "in_quad", "rot": -80.0, "oy": 4.0},
		{"dur": 0.50, "ease": "linear", "rot": -80.0, "oy": 4.0, "fade": true},
	],
}


# 挤压-释放形变档（打击感 2026-12-05：挤压-释放-归位）——与 PROC_PROFILES 正交的第二通道，
# 帧动画单位与程序化/色块单位同样生效（scale 合成在 _apply_visual_layer 统一出口，见 _deform_vector）。
# sq = 沿轴缩放：<1 沿攻击/受力轴压缩、垂直轴鼓出（预蓄/受击凹势）；>1 沿轴拉伸（命中拉伸）；
# 垂直轴取倒数（sq × 1/sq ≈ 1 保体积——读作"形变"而非"变大变小"）；轴向 = _deform_dir 主轴，
# attack 取面向、hit 取受力方向，四向格线自动横/纵映射 scale.x/y，竖向攻击不需要单独调参。
# attack 段可用 "frac"：时长 = frac × action_impact_time("attack")——预蓄+拉伸占满出手全程，
# 拉伸峰值精确落在命中帧（= strike/顿帧定格帧，Engine.time_scale 压缩期间形变时钟同步冻结、
# 定格在最大拉伸）；帧长逐单位不同也能自动对齐。hit 于 strike 同刻起播，绝对秒直读即可。
# cast_strike = 打击型技能的施法方形变档（伤害类 fx 才由 play_action 第三参切入，见 main._cast_skill；
# 锚定 cast 命中帧——与 skill_executor._await_release_timing 释放时点同刻），治疗/buff/位移技不进此档。
const DEFORM_PROFILES := {
	"attack": [
		{"frac": 0.80, "ease": "out_quad", "sq": 0.86},   # 预蓄：弹簧压紧（横向攻击=左右内挤、上下外鼓）
		{"frac": 0.20, "ease": "in_quad", "sq": 1.18},    # 拉伸：峰值=命中帧，反转预蓄轴向
		{"dur": 0.20, "ease": "out_back", "sq": 1.0},     # 归位：out_back 带过冲回弹
	],
	"cast_strike": [
		{"frac": 0.80, "ease": "out_quad", "sq": 0.88},   # 吟唱预蓄：施法方压紧（幅度略小于近战 attack）
		{"frac": 0.20, "ease": "in_quad", "sq": 1.15},    # 释放拉伸：峰值=cast 命中帧（与伤害结算同刻）
		{"dur": 0.20, "ease": "out_back", "sq": 1.0},     # 归位
	],
	"hit": [
		{"dur": 0.07, "ease": "out_quad", "sq": 0.80},    # 命中瞬间沿受力轴压扁（垂直鼓出）
		{"dur": 0.13, "ease": "linear", "sq": 0.80},      # 凹势保持（顿帧期内定格）
		{"dur": 0.20, "ease": "out_back", "sq": 1.0},     # 弹性回弹归位
	],
}


# 动作"命中帧"系数（打击感 2026-12-03）：攻击播到命中帧才结算伤害/顿帧——先出手后结算，
# 顿帧冻住的是命中后的世界（收招/受击/飘字全部定格）。attack 轮廓 = 预蓄 0.09 + 发力 0.12 +
# 卡帧 0.12 + 回弹 0.18，发力段末（前冲最远 + 提亮峰值）= 命中点 ≈ 总时长 ×0.42
const ATTACK_IMPACT_FRAC := 0.42


## 动作"命中帧"时刻（结算编排等待本时长后再 strike）：序列帧 = 动画全长 ×0.45（帧动画命中帧
## 通常落在中前段）；无动画层 = 程序化轮廓总时长 × ATTACK_IMPACT_FRAC；未知动作返回 0.0 不阻塞结算
func action_impact_time(action: String) -> float:
	if _anim != null and _anim_frames != null and _anim_frames.has_animation(action):
		return _anim_frames.get_animation_length(action) * 0.45
	var total := 0.0
	for seg: Dictionary in PROC_PROFILES.get(action, []):
		total += float(seg.get("dur", 0.1))
	return total * ATTACK_IMPACT_FRAC


## 播放动作（公开口，main/AI/结算链调用）：帧目录存在走序列帧（非循环播完自动回 idle，
## death 停末帧且拒绝再切换）；否则走程序化关键帧曲线（单图 2D 驱动，色块单位同样生效）。
## from_dir 可选：受击演出用（攻击者→受击者的世界方向），缺省取自身面向——所有调用点无需判空；
## deform 可选：独立形变档案键（如 cast 挂 "cast_strike"），空串 = 按动作名取档（attack/hit）
func play_action(action: String, from_dir: Vector2 = Vector2.ZERO, deform := "") -> void:
	if _anim == null or _anim_dead:
		return
	if action == "death":
		_anim_dead = true
		_update_sway()  # 阵亡即冻结呼吸晃动（_anim_dead 使 active=false 并回正偏移）
		_refresh_overview_marker()  # 俯瞰标记随阵亡隐藏
	# 挤压-释放形变统一在动作分支前起播（帧/程序化双渲染路径同样生效）；deform 传独立档案键时
	# 按该键取档（如 cast → cast_strike），时间锚仍取动作自身命中帧（cast_strike 锚 cast 命中帧）
	_deform_play(deform if deform != "" else action, from_dir, action)
	if _ensure_anim_frames() != null:
		if not ANIM_ACTIONS.has(action):
			action = "idle"
		_anim_action = action
		_refresh_anim_direction()
		if not _anim.is_playing():
			_anim.play()
		return
	_proc_play(action, from_dir)


## 是否有阵亡演出（main 阵亡清理用：有序列帧或单图贴图 → 播 death 延迟释放；纯色块立即释放）
func has_animation() -> bool:
	if _anim != null and _anim_frames != null and _anim.visible:
		return true
	return _sprite != null and _sprite.visible and _sprite.texture != null


## 面向 → 世界方向单位向量（程序化动作方向轴；默认 DOWN 面向玩家）
func _facing_vec() -> Vector2:
	match facing:
		Facing.UP:
			return Vector2(0, -1)
		Facing.LEFT:
			return Vector2(-1, 0)
		Facing.RIGHT:
			return Vector2(1, 0)
		_:
			return Vector2(0, 1)


## 程序化动作入口：idle/move = 立即中断当前演出回正；death/attack/hit/cast 起关键帧轨迹；
## 未知动作零副作用（与帧模式"无此动画零副作用"口径一致）
func _proc_play(action: String, from_dir: Vector2) -> void:
	if action == "idle" or action == "move":
		if _proc_action != "":
			_proc_stop()
		return
	if not PROC_PROFILES.has(action):
		return
	_proc_action = action
	_proc_t = 0.0
	# 方向轴归一化 + 锁主轴：调用方传世界坐标差（如 64px 格距），必须先压缩成单位向量，
	# 否则位移系数乘的是格距像素（5px 变 320px 飞出屏幕）；斜向取 dominant axis 保持四向口径
	_proc_dir = from_dir if from_dir != Vector2.ZERO else _facing_vec()
	if absf(_proc_dir.x) >= absf(_proc_dir.y):
		_proc_dir = Vector2(sign(_proc_dir.x), 0.0)
	else:
		_proc_dir = Vector2(0.0, sign(_proc_dir.y))
	_proc_rot_mul = 1.0
	if action == "hit":
		_proc_dir = -_proc_dir  # 受击 = 远离攻击者（倾倒/后退方向）
		_proc_rot_mul = sign(_proc_dir.x)  # 横向命中才有倾倒（竖向命中纯位移）
	_process_gate()
	_proc_evaluate()  # 首帧立即落位，不等下一拍 _process


## 关键帧求值：定位当前段 → 段内缓动插值 → 写 _proc_* → 合成应用；播完收尾
## （death 末帧隐藏贴图层，其余动作归零回正——末段曲线精确落在终值，无跳变）
func _proc_evaluate() -> void:
	var prof: Array = PROC_PROFILES.get(_proc_action, [])
	if prof.is_empty():
		_proc_stop()
		return
	var total := 0.0
	for seg: Dictionary in prof:
		total += float(seg.get("dur", 0.1))
	if _proc_t >= total:
		if _proc_action == "death":
			if _sprite != null:
				_sprite.visible = false
			if _anim != null:
				_anim.visible = false
		_proc_stop()
		return
	var ox := 0.0
	var oy := 0.0
	var rot := 0.0
	var sc := 1.0
	var tn := 1.0
	var alpha := 1.0
	var acc := 0.0
	for seg: Dictionary in prof:
		var d := maxf(0.01, float(seg.get("dur", 0.1)))
		if _proc_t > acc + d:
			# 已过段：目标值变成下一段起点
			ox = float(seg.get("ox", ox))
			oy = float(seg.get("oy", oy))
			rot = float(seg.get("rot", rot))
			sc = float(seg.get("sc", sc))
			tn = float(seg.get("tn", tn))
			alpha = 0.0 if seg.get("fade", false) else 1.0
			acc += d
			continue
		var k := clampf((_proc_t - acc) / d, 0.0, 1.0)
		var e := _proc_ease(str(seg.get("ease", "out_quad")), k)
		var nx := lerpf(ox, float(seg.get("ox", ox)), e)
		var ny := lerpf(oy, float(seg.get("oy", oy)), e)
		var nrot := lerpf(rot, float(seg.get("rot", rot)), e)
		var nsc := lerpf(sc, float(seg.get("sc", sc)), e)
		var ntn := lerpf(tn, float(seg.get("tn", tn)), e)
		var nalpha := lerpf(alpha, 0.0 if seg.get("fade", false) else 1.0, e)
		_proc_off = _proc_dir * nx + Vector2(0, ny)
		if seg.has("osc"):
			# 施法左右晃：世界横向正弦（与朝向无关），明暗同拍脉冲
			var ph := TAU * float(seg.get("cycles", 2.0)) * k
			_proc_off.x += float(seg["osc"]) * sin(ph)
			ntn += float(seg.get("tn_osc", 0.0)) * sin(ph)
		_proc_rot = deg_to_rad(nrot * _proc_rot_mul)
		_proc_scale = nsc
		_proc_tint = Color(ntn, ntn, ntn, nalpha)
		_apply_visual_layer()
		return


## 演出结束：状态归零 + 合成应用一次（_process_gate 随之关表，零开销）
func _proc_stop() -> void:
	_proc_action = ""
	_proc_off = Vector2.ZERO
	_proc_rot = 0.0
	_proc_scale = 1.0
	_proc_tint = Color.WHITE
	_apply_visual_layer()
	_process_gate()


## 缓动曲线表：linear / in_quad / out_quad / in_cubic / out_cubic / out_back（回弹过冲）/ in_out_sine
func _proc_ease(kind: String, k: float) -> float:
	match kind:
		"linear":
			return k
		"in_quad":
			return k * k
		"in_cubic":
			return k * k * k
		"out_cubic":
			return 1.0 - pow(1.0 - k, 3.0)
		"out_back":
			var p := k - 1.0
			return 1.0 + 2.70158 * p * p * p + 1.70158 * p * p
		"in_out_sine":
			return -(cos(PI * k) - 1.0) / 2.0
		_:
			return 1.0 - (1.0 - k) * (1.0 - k)  # out_quad 默认


## 起播挤压-释放形变（play_action 统一入口调用；DEFORM_PROFILES 无此档零副作用，death/idle/move 不进入）：
## profile = 形变档案键（可与动作名不同，如动作 cast 挂档 cast_strike）；anchor_action = 时间锚动作——
## frac 段时长按 anchor_action 的命中帧解析（cast_strike 锚 cast → 拉伸峰值与 _await_release_timing
## 释放同刻）。轴向取 from_dir（缺省=自身面向）并锁主轴（与 _proc_play 同口径）
func _deform_play(profile: String, from_dir: Vector2, anchor_action: String) -> void:
	if not DEFORM_PROFILES.has(profile):
		return
	var dir := from_dir
	if dir == Vector2.ZERO:
		dir = _facing_vec()
	if absf(dir.x) >= absf(dir.y):
		_deform_dir = Vector2(signf(dir.x), 0.0)
	else:
		_deform_dir = Vector2(0.0, signf(dir.y))
	var anchor := action_impact_time(anchor_action)
	_deform_segs = []
	for seg: Dictionary in DEFORM_PROFILES[profile]:
		var d := float(seg.get("dur", 0.0))
		if seg.has("frac"):
			d = anchor * float(seg["frac"])
		_deform_segs.append({"dur": maxf(0.01, d), "ease": str(seg.get("ease", "out_quad")), "sq": float(seg.get("sq", 1.0))})
	_deform_action = profile
	_deform_t = 0.0
	_process_gate()
	_deform_tick(true)  # 首帧立即落位，不等下一拍 _process


## 形变求值：与 _proc_evaluate 同关键帧口径（段内缓动插值、过段目标值变下段起点）；播完归位归零。
## do_apply = 本帧是否走 _apply_visual_layer 合成出口（proc 动作同帧活跃时由其统一出口，这里只推进数值）
func _deform_tick(do_apply: bool) -> void:
	var total := 0.0
	for seg: Dictionary in _deform_segs:
		total += float(seg["dur"])
	if _deform_t >= total:
		_deform_stop()
		return
	var sq := 1.0
	var acc := 0.0
	for seg: Dictionary in _deform_segs:
		var d: float = seg["dur"]
		if _deform_t > acc + d:
			sq = float(seg["sq"])
			acc += d
			continue
		var k := clampf((_deform_t - acc) / d, 0.0, 1.0)
		sq = lerpf(sq, float(seg["sq"]), _proc_ease(str(seg["ease"]), k))
		break
	_deform_sq = sq
	if do_apply:
		_apply_visual_layer()


## 形变归位：倍率归零 + 合成应用一次 + 关表（与 _proc_stop 同哲学；末段曲线精确落 1.0，无跳变）
func _deform_stop() -> void:
	_deform_action = ""
	_deform_t = 0.0
	_deform_segs = []
	_deform_sq = 1.0
	_apply_visual_layer()
	_process_gate()


## 沿轴挤压倍率 → scale 向量：垂直轴取倒数（保体积），轴向横/纵映射 scale.x/y（1.0 恒等短路，
## 平时零开销且不重写节点 scale——帧动画基准缩放等既有状态不被触碰）
func _deform_vector() -> Vector2:
	if _deform_sq == 1.0:
		return Vector2.ONE
	var cross := 1.0 / _deform_sq
	if absf(_deform_dir.x) >= absf(_deform_dir.y):
		return Vector2(_deform_sq, cross)
	return Vector2(cross, _deform_sq)


## 视觉层合成出口：位移 = 动作偏移 + 呼吸晃动（仅激活时），旋转/缩放/明暗只落贴图与动画层；
## 每次状态变化（呼吸相位、动作求值、冻结/解冻、置灰）都经此处统一应用，杜绝多写口漂移
func _apply_visual_layer() -> void:
	var off := _proc_off
	if _sway_active:
		# 纵向 0~−AMP 起伏（只向上抬、不向下沉，呼吸式），横向半频 ±AMP 微摆
		off += Vector2(SWAY_AMP_X * sin(_sway_t * SWAY_SPEED * 0.5),
			-SWAY_AMP_Y * (0.5 + 0.5 * sin(_sway_t * SWAY_SPEED)))
	# 像素对齐：呼吸/动作的小数偏移取整（nearest 过滤下放大小数位移 = 边缘 texel 抖动"重影"）；
	# 视觉偏移本身即整数（(size-1)*cell/2），取整后整体仍落在整像素上
	var base := (_visual_offset() + off).round()
	var dv := _deform_vector()
	if _anim != null:
		_anim.position = base
		_anim.modulate = _group_tint()
		# 帧动画单位同步吃挤压形变（乘 _anim_base_scale 保混帧尺寸兼容的基准缩放；无形变时恒等）
		_anim.scale = _anim_base_scale * _proc_scale * dv
	if _sprite != null:
		_sprite.position = base
		_sprite.rotation = _proc_rot
		_sprite.scale = _base_scale * _proc_scale * dv
		_sprite.modulate = _group_tint()


## 非循环动作播完统一回 idle（death 停末帧不动）
func _on_anim_finished() -> void:
	if _anim_dead:
		return
	if _anim_action != "idle":
		_anim_action = "idle"
		_refresh_anim_direction()


## 一次性探测并构建帧集：入场券 = 目录下 idle_down.png 存在；构建失败置 null 走静态回退
## 缓存命中分支同样补挂 sprite_frames：帧集可能在未入树时（工厂 restore_facing → _update_sprite）
## 已构建——彼时 _anim 尚不存在没挂上，不补挂 AnimatedSprite2D 空帧集播放报错且单位隐形
func _ensure_anim_frames() -> SpriteFrames:
	if _anim_frames != null:
		if _anim != null and _anim.sprite_frames != _anim_frames:
			_anim.sprite_frames = _anim_frames
		return _anim_frames
	if _anim_attempted:
		return null
	_anim_attempted = true
	if sprite_id == "":
		return null
	if sprite_art == "static":
		return null  # 兵种编辑器强制静态立绘：整层跳过动画目录探测（<id>_down.png 单帧上战场）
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
	_anim_tex_sizes[name] = fw   # 逐动画记录，切动画时按各自边长重算缩放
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
	_refresh_overview_marker()  # 动画模式换向出口同样同步俯瞰标记（无标记则零操作）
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
	_apply_anim_scale(name)
	if _anim.animation == name:
		# animation 名相同 ≠ 正在播放：sprite_frames 赋值会把 animation 切到首条动画但不启动播放
		# （出生帧即此态——不补这句 idle 永远静态，要等到首次 play_action 的兜底 play 才动）；
		# _anim_dead 除外：death 停末帧是设计行为，不重启
		if not _anim.is_playing() and not _anim_dead:
			_anim.play()
	else:
		var f := _anim.frame
		_anim.play(name)
		_anim.frame = mini(f, _anim_frames.get_frame_count(name) - 1)
	_apply_hd2d()  # HD2D：切条带后重挂对应法线图（幂等；缺图静默）


## 混帧尺寸单位兼容：按所播动画的实际帧边长缩放到 (cell_size*size-10)×tier_scale，
## 与新/旧美术条带像素尺寸无关（旧 32px 攻击帧与新 46px 移动帧共存时各有正确大小）；
## 目标边长与 _update_sprite 同口径（含视觉档位），两个渲染入口切换时大小不跳变
func _apply_anim_scale(anim_name: String) -> void:
	var fw := int(_anim_tex_sizes.get(anim_name, _anim_tex_size))
	if fw <= 0:
		return
	var target := float(cell_size * size - 10) * tier_scale
	_anim_base_scale = Vector2(target / float(fw), target / float(fw))
	_anim.scale = _anim_base_scale * _proc_scale * _deform_vector()


## 加载动画条带（同静态链：存在性经 AssetProbe，编辑器防缓存假阳性 / 导出版探重映射）
func _load_anim_tex(path: String) -> Texture2D:
	if not AssetProbe.asset_exists(path):
		return null
	return load(path) as Texture2D
