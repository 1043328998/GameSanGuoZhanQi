extends Node2D
class_name Main
## 主控脚本：加载关卡 JSON、构建棋盘与单位、处理玩家交互、驱动敌人回合 AI
##（2026-10-29 评估后重构：JSON 目录加载 → system/catalog_db.gd；单位生成 → system/unit_factory.gd；
##   薄包装层全部拆除，HUD/预估面板调用点直指 hud.*/forecast.*——main 只留状态机、输入分发、战斗编排）

	# 调试覆盖：非空则跳过战役选关直接用此路径（开发与截图用）；正常值为空字符串（阶段 5a）
const LEVEL_PATH := ""
const LEVEL_SELECT_SCENE := "res://scenes/level_select.tscn"  # 选关界面（星级系统批次的一级界面）
const TEAM_PLAYER := "player"
const TEAM_ENEMY := "enemy"
# 命中/暴击公式常量已随结算链迁入 battle/combat_resolver.gd（Step 2.4，调平衡去那里改）
# MP 回复已改为公式函数 ai.mp_regen_amount()（上限的 10% 缓慢恢复 + 被动加成），不再用固定常量
# 数据目录路径与加载器已迁入 system/catalog_db.gd（2026-10-29）；存档路径与版本号在 system/save_system.gd

var board: GridBoard
var units: Array[Unit] = []
var game_manager: GameManager
var targeting: Targeting
var vfx: BattleVFX
var resolver: CombatResolver
var abilities: AbilityResolver   # 天赋结算器（2026-11-07 单源）：天生引用在 classes.json，定义在 ability-db
var ai: AIController
var saver: SaveSystem
var catalog: CatalogDB
var inventory: InventorySystem = null  # 战役级背包与装备（2026-12-07）：只读 spawn_context 供单位生成；装配在主菜单
var ability_cfg: AbilityConfig   # ability-db 设计层配置（天赋/技能/Buff 通用 params）：本体 system/ability_config.gd
var supply: SupplySystem = null  # 辎重系统（批次①）：关卡 JSON supply 段存在才实例化；null = 本关无辎重
var supply_panel: SupplyPanel = null   # 辎重抽屉（批次②）：开局收尾时随系统一并建，按钮在顶栏
var _deploy_roster: Array = []         # 布阵池快照（辎重预备池派生源，_start_deploy_or_opening 记录）
var _supply_pending: Dictionary = {}   # 待执行辎重动作 {kind: reinforce/respawn/skill, id/idx}
var _supply_drawer_auto := false       # 抽屉自动拉回标记：辎重操作开始时抽屉是开着的才置位，取消时据此拉回（2026-12-05 交互优化拍板）
var _supply_place_cells: Dictionary = {}  # supply_place 合法落点 cell->true（高亮与点击判定同一来源）
var _supply_occupied_income_last := 0   # 上次回合边界占点产出（2026-11-29 辎重表现批次：顶栏读数拆 回合+占领）
var icon_db: IconDB      # 图标解析服务（底部抽屉图标接口）：技能/被动/buff/属性统一出口
var text_db: TextDB      # 系统层文本统一出口（批次⓪）：UI 文案/显示名/胜负条件/tooltip 模板全经此查询
var hd2d: HD2DService    # HD2D 光照装配器（M1）：只读配置 + 给 Sprite 挂法线材质，不碰规则层

var selected: Unit = null        # 当前选中的己方单位
var reachable: Dictionary = {}   # 可移动格集合 Vector2i -> true
var attackable: Dictionary = {}:  # 可攻击目标 Vector2i -> Unit（技能目标选择时复用）
	set(value):
		attackable = value  # setter 内直接赋值，不递归
		_sync_attackable_marks()

# 技能系统（ability-db/skills.json 驱动，2026-11-07 单源；params+gameplay 分层）
var skill_defs: Dictionary = {}    # 技能 id -> 仓库条目
var buff_defs: Dictionary = {}     # buff 目录（ability-db/buffs.json，阶段 B）：id -> 仓库条目
# 职业系统（data/classes.json，Stage 2.2）：id -> 职业定义（base/growth/range_pattern/tier/sprite；effects 2026-12-02 退役归天赋表）
var class_defs: Dictionary = {}
# 天赋目录（ability-db/talents.json，单源）：level_kit 解锁与兵种天生引用共用的 id 空间
var talent_defs: Dictionary = {}
# AI 性格目录（data/ai_profiles.json，阶段 6）：性格 id -> 权重字典；按关卡 "ai_profile" 字段选
var ai_profiles: Dictionary = {}
var ai_profile_id := "standard"  # 当前关卡生效的 AI 性格 id（存档 battle 段记录，读档还原）
var targeting_mode := "attack"     # attack / skill_dmg / skill_heal / skill_any(敌我皆可单体) / skill_aoe(cell) / skill_aoe_self / skill_aoe_self_dir / skill_aoe_unit
var targeting_range := 1           # 当前 TARGETING 指令的射程（无效目标反馈的范围判定用）
var active_skill: Dictionary = {}  # 当前选定待释放的技能定义
var aoe_landing: Dictionary = {}   # aoe 合法落点 Vector2i -> true
var _aoe_landing_hl: Vector2i = GridBoard.HL_ATTACK  # aoe 落点高亮色号：攻击技红 / 召唤预留（cell_empty）绿
# 自身方向技（巨浪类，targeting_mode = skill_aoe_self_dir）的方向选项格：点技能后铺四向相邻格，
# 悬停某向预览该向范围，点方向格即沿该向施法
var _self_dir_options: Array[Vector2i] = []
var executor: SkillExecutor        # 技能效果执行器（阶段 A 接线）：效果注册表 + 结算编排，effects 表驱动
var battle_undo: BattleUndo        # 悔棋系统（2026-11-26，天地劫「逆时溯刻」对标）：行动前快照栈 + 全量重建回滚
var event_runner: EventRunner      # 关卡事件执行器（2026-11-28 一期）：触发挂接 + 单一执行队列（busy 自管）
var dialog_box: DialogBox          # 关卡事件对话框（底部双头像位，行级 side/show_portrait 控制出现/消失）
# 当前 TARGETING 的射程橙区（damage/heal/aoe_unit/attack 模式）；悬停重绘高亮时补回，
# 保证"橙=施法者边缘射程（纯展示）、红=可点合法目标"两层语义在悬停前后都不丢
var _targeting_range_cells: Array[Vector2i] = []
# 当前 TARGETING 的射程外敌人占格（HL_ENEMY_WEAK，纯展示，与可点集天然互斥）；悬停重绘时补回
var _targeting_weak_cells: Array[Vector2i] = []
# 单体目标两段式确认（2026-11-09 交互改版；2026-12-01 镜头全移除）：TARGETING 内 click1 = 锁定目标
# ——出伤害预告；click2 点同一目标 = 确认释放；点其他敌人 = 换锁；
# 右键/Esc/点地面 = 撤锁——预告收起（全程镜头零位移，双击攻击第二击不再落空；仍在 TARGETING，再右键才走原退出）
var _locked_target: Unit = null
# 范围技血条预览的当前展示单位缓存（_aoe_bar_preview 注入 / _aoe_preview_clear 统一清空，
## 出口：离开 TARGETING、施法开始、悬停移出可预览格）
var _aoe_preview_units: Array[Unit] = []

# 敌情可视化（2026-11-01）：threat_map = 计算层（battle/threat_map.gd，口径与 AI 决策同源）；
# threat_zone_on = 顶栏危险区手动开关（玩家回合常驻铺设，敌人回合由 turn_changed 自动接铺）；
# _threat_cells = 当前危险区格缓存（悬停重绘 clear 后补回用，重算走 _update_threat_cells）
var threat_map: ThreatMap
var threat_zone_on := false
var _threat_cells: Array[Vector2i] = []
# 查看敌人子态（IDLE/SELECTED 点敌人）：与 selected 正交的查看层，不改状态机枚举——
# 进入时视觉替换玩家选中高亮，右键 / 再点同一敌人 / 点空地 / 选中己方式退出并恢复；
# 三层数据存实例变量（attack = 移动区外的攻击延伸格），悬停重绘 clear 后按 _paint_enemy_view 补回
var _enemy_view: Unit = null
var _enemy_view_landing: Array[Vector2i] = []
var _enemy_view_attack: Array[Vector2i] = []
var _enemy_view_targets: Array[Vector2i] = []
var _enemy_view_zone: Array[Vector2i] = []   # 区间守卫的守卫区间（琥珀垫底；仅 guard 且区间已设置时非空）
var _guard_view_legend_shown := false        # 守卫区间图例气泡一次性哨兵（2026-11-29）

# 玩家回合交互状态机（火纹式指令流）
# IDLE 空闲 → SELECTED 已选（显示移动范围）→ MOVING 移动补间中
# → MOVING 移动 → TARGETING 选择目标（落位即普攻目标模式，技能/待机由抽屉行动区发起）→ 回 IDLE
# 2026-12-02 操作交互重构（docs/操作交互重构方案.md）：COMMAND 指令菜单态整体拆除
enum State { IDLE, SELECTED, MOVING, TARGETING }
var state: State = State.IDLE
# 右下行动槽模式（2026-12-02 四期）：选中己方未行动单位时结束回合让位给单大按钮——
# SELECTED = 待机 / TARGETING = 取消（与右键第一级同口径）/ 查看敌人 = 留空；
# 忙/悔棋/俯瞰/终局/敌方回合或无选中时保持结束回合。判定见 action_slot_mode()，每帧去重刷新
enum ActionSlot { END_TURN, STANDBY, CANCEL, EMPTY }
var _action_slot_key := ""  # 行动槽去重键（模式+待机使能），输入未变不重复刷 UI
var move_from_cell := Vector2i(-1, -1)  # 移动前的格子备份（右键撤销用）
var _pending_lock_target: Unit = null  # 点敌自动移动攻击的待锁定目标（三期）：_start_move 落位后由 _enter_post_move_attack 消费进伤害预测
var move_from_moved_cells := 0           # 撤销时的已移动格数备份（奔袭/不动增幅能力依赖本行动段累计）
var _move_capture_frame: Variant = null  # 本次 _start_move 拍的「移动」帧引用：右键 _undo_move 原位
# 回退后该帧不再对应任何行动，经 battle_undo.discard_if_top 出列——不出列则反复"移动-右键取消"
# 每轮 +1 个等值帧，悔棋颗粒虚增（2026-12-02 实报修复）；空路径/分支截断未拍帧时恒为 null
var _last_preview_cell := Vector2i(-1, -1)  # 移动路径预览去重：上次悬停格（变化才重绘）
var _last_target_cell := Vector2i(-1, -1)  # 目标/落点预估去重：上次悬停格（变化才重算预估与避让，防闪动）

var busy := false      # 移动补间 / 敌人回合进行中，冻结玩家操作
var _dying_count := 0  # 阵亡演出中的尸体数（death 动画播完前仍占格，main._remove_dead 延迟出列；保存守卫用）
# game_over / winner / turn_no 已收归 GameManager（阶段 3，回合状态唯一真相源），经 game_manager.* 访问
var level_name := ""   # 当前关卡名（存档 battle 段用，读档时从存档还原）
var level_path := ""   # 当前关卡路径（阶段 5a：战役选关结果或 LEVEL_PATH 调试覆盖，存档 battle/progress 段共用）
# 星级挑战（2026-11-27 星级系统批次）：challenge_defs = 本关挑战（关卡 JSON challenges 段经
# ChallengeEval.norm_challenges 归一）；player_fallen = 我方"阵亡且未复活"计数（character_id -> 次数，
# 复阵重建时递减）——"无人阵亡"判定源。随战斗快照序列化（悔棋/读档还原口径与单位一致）
var challenge_defs: Array = []
var player_fallen: Dictionary = {}

# 读取按钮置位、reload_current_scene 后由新实例在 _ready 里读取的读档标志。
# 必须用 static：重载场景会重建 Main 实例，普通实例变量跨场景传递不了。
# 也因为是 static，访问必须写 Main.pending_load（实例内直接写 pending_load 会创建实例遮蔽副本）
static var pending_load := false

# 读档槽位路径（static 同理）：存读档列表化（2026-11-01）后，读取按钮经 SlotsPanel 选定槽位，
# 路径在此传入读档构建分支；为空 = 兼容旧入口（读 savegame.json，仅迁移场景用）
static var pending_load_path := ""

# GM 面板选关注入（调试）：非空则跳过战役自动选关直接用它；
# reload_current_scene 后由新实例在 _ready 里消费并复位（与 pending_load 同套路）
static var pending_level_path := ""

# 调试功能解锁（发布口径默认锁定，2026-12-04）：Ctrl+P 开关——锁定态 GM 面板（P）、俯瞰模式
# （M 键 + 滚轮拉远阈值）、选关界面 GM 跳关全部不可用且不留入口（⚙ 菜单项/帮助文本同步隐藏）；
# static 进程级共享：任一界面解锁后当次运行内全场景生效，重开游戏复位
static var debug_unlocked := false

# 相机控制状态
var camera: Camera2D
var panning := false
var space_panning := false
var space_held := false
var last_mouse := Vector2.ZERO
# 俯瞰模式（战略缩略图，2026-11-14）：滚轮拉过阈值自动进出（迟滞防抖动），M 键直达
const ZOOM_MIN := 0.12             # 缩放下限（0.5 以下整段留给俯瞰视角）
const ZOOM_MAX := 2.5              # 缩放上限（推近）
const OVERVIEW_ENTER_ZOOM := 0.9   # 低于此进入俯瞰渲染（迟滞下沿；0.55 实测进入过晚，抬到 0.9）
const OVERVIEW_EXIT_ZOOM := 1.15   # 高于此退出俯瞰渲染（迟滞上沿；与进入沿留 0.9~1.15 缓冲带）
const OVERVIEW_TOGGLE_ZOOM := 0.35 # M 键进入时的目标缩放（全图缩略图机位）
const ZOOM_FAST_LINE := 1.6        # 深缩放区分界线：低于此滚轮步进放大（0.87→0.80 / 1.15→1.22），
								   # 俯瞰深区一格一格滚太慢（2026-11-15 实机反馈"进入过晚"连带修正）
var _overview := false             # 俯瞰渲染态（单位细节层 → 轻量标记）
var _overview_tween: Tween = null  # 俯瞰进出补间（手动滚轮/拖拽接管时打断）
var _battle_home_zoom := Vector2(ZOOM_MAX, ZOOM_MAX)  # 常规战斗机位缩放（_setup_camera 记录）
var _ov_saved_badges := true       # 进入前地块角标显隐（退出恢复，不覆盖 F8 用户偏好）
var _ov_saved_grid := false        # 进入前格线显隐（退出恢复，不覆盖 F7 用户偏好）
# 镜头边缘保护（2026-11-15）：常规态允许拖出地图边缘一定范围（软边距），离开操作后自动
# 弹回软边界内；任何路径（拖拽/补间/缩放）每帧兜硬限制，绝不允许超过硬边距。边距按屏幕
# 像素计（换算世界距离时随 zoom 缩放），与分辨率无关、手感跨窗口尺寸一致
const CAMERA_EDGE_SOFT_PX := 140.0   # 软边距：超出地图边缘的允许范围，再往外自动弹回
const CAMERA_EDGE_HARD_PX := 360.0   # 硬边距：兜底上限，即使拖拽中也不可逾越
const CAMERA_EDGE_SPRING_T := 0.25   # 弹回补间时长（QUAD/EASE_OUT）
var _edge_tween: Tween = null        # 边缘弹回补间（手动拖拽/缩放接管时打断）
# 左键拖拽平移（2026-11-01，对齐市面产品习惯）：按下先记点，移动超过阈值判为拖拽；
# 未过阈值则松开时走原 _handle_left_click 点选（选择/移动/攻击不受影响）
const LEFT_DRAG_THRESHOLD := 8.0     # 视口像素；低于此位移视为点选而非拖图
var _left_press_pos := Vector2.ZERO  # 左键按下位置（Vector2.ZERO 表示当前无待决左键）
var _left_panning := false           # 本次按下已越过阈值、进入拖拽平移
# 选中避让（2026-11-01）：底部抽屉遮挡区兜底下限（虚拟像素；抽屉定版 360 + 底边距 13，升起时另算）
const DRAWER_BLOCK_H := 267.0  # 兜底下限（原 160 ×5/3，2026-11-01 基准分辨率升级）
var _focus_tween: Tween = null   # 避让平移补间（手动拖拽可随时打断接管）
# 预告落点保持（2026-11-23）：攻击预告/聚焦类补间落点即使在软边距外也不被弹回——落点是
# 演出构图的一部分；用户手动拖拽/缩放/俯瞰切换接管镜头时清除，保护规则随即恢复
var _camera_hold := false
# 底部 UI 遮挡带（2026-11-26 布阵相机方案）：屏幕 px，>0 时（布阵相位 = 底栏高度）所有相机
# 边界的南界改按"地图底缘 ≤ 遮挡带上缘 - 呼吸距"放开，玩家可把底部上阵位完整拖到面板上方；
# 其余时刻恒 0，_camera_edge_limits / _zoom_floor 逐字节同旧口径。遮挡带为 0 时不存在
# "地图外南缘余量"（该余量被遮挡带取代，见 _camera_edge_limits）
const CAMERA_BOTTOM_BREATH_PX := 8.0  # 地图底缘与遮挡带上缘之间的呼吸距
var _bottom_occlusion_px := 0.0

# HUD（顶栏/信息抽屉行动区）与预估面板（Step 2.6 后半迁出 ui/）：
# 部件与文本助手本体在各自文件，main 不再留薄包装，调用点直指 hud.*/forecast.*
var hud: HUD
var _hint_extra := ""      # 顶部提示追加段：已保存时间 / 本关已通关标记 / 读档失败提示

# GM 调试面板（选关重开 + 战场临时加角色）：本体在 ui/gm_panel.gd，P 开关（原 F9 与编辑器快捷键冲突）；
# 发布口径默认锁定：P 键/⚙ 菜单项均不响应（static debug_unlocked，Ctrl+P 解锁）
var gm_panel: GMPanel

# 布阵相位（2026-11-15 视角/布阵批次）：非空 = 布阵进行中（busy 冻结 + 棋盘点击路由到面板）
var deploy_panel: DeployPanel = null

# 存档槽面板（存读档列表化 2026-11-01）：⚙ 菜单「保存/读取」打开，本体在 ui/slots_panel.gd
var slots_panel: SlotsPanel

# 悔棋条（2026-11-27 四期改天地劫式悔棋状态）：进入悔棋态后悬浮战场底部——◀ ▶ 步进 /
# 确认落定 / 取消回到进入帧，本体在 ui/undo_panel.gd（无背景，挂 CanvasLayer 层 3）
var undo_panel: UndoPanel

# 悔棋态（2026-11-27 四期）：进入后战场全屏可视、行动冻结——◀ ▶ 步进实时重建战场，
# 可点单位查看该拍状态（抽屉）；确认 = 落定当前帧退出，取消 = 回到 _undo_entry_row 帧退出
var _undo_mode := false
var _undo_entry_row := -1

# 结束回合确认弹窗（2026-11-26）：点击行动结束时有未行动的我方单位 → 弹窗询问是否仍要结束
var _end_turn_confirm: ConfirmationDialog

# 中局返回选关确认弹窗（2026-11-28）：⚙ 菜单「返回选关」二次确认——误触丢局防护，OK 才换场景
var _back_select_confirm: ConfirmationDialog
var _retry_confirm: ConfirmationDialog      # 「重新挑战」二次确认弹窗（2026-11-29：菜单加重开入口）

# 敌方回合集火目标：Step 2.5 起归 ai/ai_controller.gd 自有（focus_target），main 不再持有

var forecast: ForecastPanel          # 天地劫式战斗预估面板（Step 2.6 后半迁出 ui/forecast_panel.gd）
var tile_tip: TileTip                # 地块信息签（批次①建，11-01 改版）：点空地触发、右侧停靠、再点同格收起


## 场景销毁保险（打击感 2026-12-03）：Engine.time_scale 是全局量，若本场景在顿帧冻结窗口内
## 被销毁（退回关卡选择等），恢复协程随本节点一并作废——此处兜底归 1，不把慢放带出战场
func _exit_tree() -> void:
	Engine.time_scale = 1.0


func _ready() -> void:
	UITheme.install_fonts()  # 全局默认字体=正文像素字体（start_screen 已装则幂等）
	# HUD/预估/GM 面板实例先行（部件本体在各自文件）
	hud = HUD.new()
	hud.main = self
	add_child(hud)
	forecast = ForecastPanel.new()
	forecast.main = self
	add_child(forecast)
	gm_panel = GMPanel.new()
	gm_panel.main = self
	add_child(gm_panel)
	# 存档系统（Step 2.6 前半从本文件迁出）：在 UI 装配**之前**实例化——
	# HUD 保存/读取按钮直连 saver 回调（薄包装 _on_save_pressed 已拆），读档分派也依赖它
	saver = SaveSystem.new()
	saver.main = self
	add_child(saver)
	_setup_camera()
	# 系统层文本服务（批次⓪）：HUD 构建前装载——顶栏/抽屉/指令菜单/预估/地块签/目标卡的
	# 系统文案全部经 text_db 查询（内容层技能/buff 文本仍读各自配置表，不经此类）
	text_db = TextDB.new()
	text_db.load_texts()
	# 图标解析服务（底部抽屉图标接口）：HUD 构建前注入——属性格/技能行/被动与 buff 芯片
	# 全部经 icon_db 解析（正式图→占位图→程序色块三级回退），hud 不探盘
	icon_db = IconDB.new()
	hud.icon_db = icon_db
	# HD2D 光照服务（M1）：与 text_db/icon_db 同位置实例化，建一盏全场共享方向光；
	# 只读配置 + 回退链，关光照时行为与今天逐像素一致。board 在 _build_world 注入引用。
	hd2d = HD2DService.new()
	add_child(hd2d)
	# HUD 与预估面板装配（原 _setup_ui 内联）：targeting/resolver 在 _build_world 后注入 forecast
	hud.build()
	SkillVfx.warm_cache()  # 特效烘焙预热（2026-12-05）：启动后台把映射特效播一遍填缓存，防战斗中首播爆卡
	hud.refresh_hint()  # 开局即显示 IDLE 上下文提示（否则首帧提示条为空，点选后才刷新）
	forecast.build(hud.popup_layer)  # 预估面板进 LAYER_POPUP 浮层（P1：与 HUD 分层，杜绝互压）
	# 地块信息签（批次①建，11-01 改版）：进 POPUP 浮层，点击触发、右侧停靠常驻，不吞棋盘点击
	tile_tip = TileTip.new()
	tile_tip.main = self
	tile_tip.build(hud.popup_layer)
	# 数据目录加载（2026-10-29 迁入 CatalogDB）：技能/职业/AI 性格
	catalog = CatalogDB.new()
	skill_defs = catalog.load_skills()
	buff_defs = catalog.load_buffs()
	class_defs = catalog.load_classes()
	talent_defs = catalog.load_talents()
	ai_profiles = catalog.load_ai_profiles()
	# 战役级背包与装备（2026-12-07）：saver 已就绪，进度真相在 savegame.json；catalog 用于槽位规则的角色职业过滤
	inventory = InventorySystem.new()
	inventory.main = self
	inventory.saver = saver  # 显式注入：战役界面用同一个类、不同 SaveSystem 实例，规则实现只有一份
	inventory.catalog = catalog  # 敌人 loadout 剔除依据（旧档兼容）
	add_child(inventory)
	inventory.load()
	# 角色档案引用硬校验：class/技能/天赋/成长曲线引用悬空或非 enabled = push_error 逐条列出
	for e: String in catalog.validate_character_refs(talent_defs, skill_defs):
		push_error("角色档案引用错误: " + e)
	# ability-db 设计层直查句柄（编辑器插件/Kimi 技能同数据源；validate_all 已在 load_* 内执行）
	ability_cfg = AbilityConfig.new()
	ability_cfg.load_all()
	gm_panel.build()  # 职业/战役目录加载完后装配（职业下拉需要 class_defs）
	# 存档槽面板（存读档列表化 2026-11-01）：⚙ 菜单「保存/读取」入口；text_db/saver 已就绪，
	# 数据层全在 saver（list_slots/save_game/delete_slot），面板本体只管行渲染与确认弹窗
	slots_panel = SlotsPanel.new()
	slots_panel.main = self
	add_child(slots_panel)
	slots_panel.build()
	# 悔棋条（四期 2026-11-27 改天地劫式悔棋状态）：进入后悬浮战场底部（无背景，CanvasLayer 层 3）
	undo_panel = UndoPanel.new()
	undo_panel.main = self
	add_child(undo_panel)
	undo_panel.build()
	# 选关（阶段 5a）：读档场景下关卡由存档 battle.level_path 决定（load_battle_from_save 后填），
	# 正常开局走战役选关；LEVEL_PATH 非空时为调试覆盖，直接跳过选关
	if Main.pending_load:
		level_path = ""
	elif Main.pending_level_path != "":
		# GM 面板选关：调试覆盖战役自动选关，优先级仅次于读档
		level_path = Main.pending_level_path
		Main.pending_level_path = ""
		_hint_extra += text_db.plain("ui.main.hint.gm_level", {"path": level_path.get_file()})
		hud.compose_hint(_hint_extra)
	else:
		var picked: Dictionary = _pick_start_level()
		level_path = picked["path"]
		if picked["all_cleared"]:
			_hint_extra += text_db.plain("ui.main.hint.all_cleared")
		if _hint_extra != "":
			hud.compose_hint(_hint_extra)  # GM 默认关卡标记在 _pick_start_level 内追加，此处一并渲染
	# 读档分派（Stage 2.4）：读取按钮先置 Main.pending_load 再 reload_current_scene，
	# 新实例在这里检测到标志后改从存档构建；读档失败（无文件/版本不符/解析失败）回退正常开局
	var data: Dictionary = {}
	var from_save := false
	if Main.pending_load:
		# 槽位路径（static）非空 = 从指定槽位读；为空 = 兼容旧入口（savegame.json，仅迁移场景用）
		var load_path := Main.pending_load_path
		data = saver.load_battle_from_save(load_path if load_path != "" else SaveSystem.SAVE_PATH)
		Main.pending_load_path = ""  # 消费后复位，防后续重进场景误读
		from_save = not data.is_empty()
		if from_save:
			level_path = str(data.get("level_path", level_path))
		else:
			_hint_extra = text_db.plain("ui.main.hint.load_failed")
			hud.compose_hint(_hint_extra)
			var repick: Dictionary = _pick_start_level()
			level_path = repick["path"]
			if repick["all_cleared"]:
				_hint_extra += text_db.plain("ui.main.hint.all_cleared")
			hud.compose_hint(_hint_extra)  # 同上：读档失败提示与 GM 默认关卡标记一起渲染
	# GM 面板选关下拉与当前关卡同步（build 时 level_path 尚为空，此时才确定）
	gm_panel.sync_level_selection()
	if not from_save:
		var res: Dictionary = catalog.load_level(level_path)
		if res.has("error"):
			hud.show_error(res["error"])
			return
		data = res["data"]
	if data.is_empty():
		return
	var meta: Dictionary = {}  # 读档分支的关卡元数据：在 _build_world 前加载，供底图注入与 objectives 取用
	if from_save:
		# 直建分支标记：_build_world 见标记后逐字段还原单位，不重算职业公式与被动
		data["_from_save"] = true
		level_name = str(data.get("level_name", level_path))
		# 存档 battle 段不含美术底图（背景不随战斗变化）：读档时从关卡 JSON 补进 data，
		# 否则 _build_world → board.setup 拿不到 background，关卡底图丢失（2026-11-01 修复）
		meta = catalog.load_level(level_path)
		data["background"] = meta.get("data", {}).get("background", "")
	else:
		level_name = str(data.get("name", level_path))
	_build_world(data)
	if not from_save:
		# 初始视角（2026-11-15 视角/布阵批次）：仅正常开局应用关卡 camera 配置；
		# 读档重进保持进关默认机位（存档不含镜头状态）。缩放不进配置，走 _fit_zoom_to_viewport
		apply_level_camera(data)
	game_manager = GameManager.new()
	add_child(game_manager)
	game_manager.game_over_signal.connect(_on_game_over)
	game_manager.turn_changed.connect(_on_turn_changed)  # 危险区开关开着时回合切换重算重铺（读档直置不广播，开关默认关，无冲突）
	# 关卡事件系统（2026-11-28 一期，docs/关卡事件系统方案.md）：runner 须在 game_manager 之后创建
	#（触发评估读 turn_no）；事件定义随关卡 JSON——读档时取关卡元数据 meta.data，同 challenges 口径
	dialog_box = DialogBox.new()
	add_child(dialog_box)
	event_runner = EventRunner.new()
	event_runner.main = self
	add_child(event_runner)
	event_runner.setup_events(
		(meta.get("data", data) if from_save else data).get("events", []))
	# 关卡目标（批次④）：正常开局 objectives 随关卡 JSON；读档时 objectives 从上面已加载的关卡元数据取
	#（game_manager 为唯一真相源；HUD 目标卡/开局横幅/回合上限判定全部从这里读）
	if from_save:
		game_manager.setup_objectives(meta.get("data", {}).get("objectives", {}))
	else:
		game_manager.setup_objectives(data.get("objectives", {}))
	# 星级挑战（2026-11-27）：正常开局随关卡 JSON；读档从关卡元数据取（与挑战配置同源，同 objectives 口径）
	challenge_defs = ChallengeEval.norm_challenges(
		(meta.get("data", {}) if from_save else data).get("challenges", []))
	# 辎重系统（批次①）：关卡 JSON supply 段存在才实例化（段存在即默认开启，显式 "enabled": false 关闭）；
	# 读档分支配置从关卡元数据取（存档还原 supply 运行态在批次⑤，此处先按配置重建默认值）
	var supply_defs: Variant = meta.get("data", {}).get("supply") if from_save else data.get("supply")
	if typeof(supply_defs) == TYPE_DICTIONARY and bool((supply_defs as Dictionary).get("enabled", true)):
		supply = SupplySystem.new()
		add_child(supply)
		supply.setup(supply_defs)
		supply.supply_changed.connect(_on_supply_changed)  # 顶栏读数实时跟进
	hud.objectives.setup(level_name)
	Main.pending_load = false  # 读档标志使命完成，复位防止后续重进场景误读档
	if from_save:
		saver.restore_battle_state(data)
		_finish_opening(true)
	else:
		# 强制上阵（绑定槽）先入场；随后有自由槽 → 布阵相位接管，无 → 直接开局收尾
		_spawn_bound_deploy_units(data)
		_start_deploy_or_opening(data)


## 开局收尾（2026-11-15 布阵批次抽出）：目标横幅（仅正常开局）+ 回合标签 + 通关标记提示。
## 正常开局在布阵确认后调用（有自由槽时横幅须等玩家布完再播）；读档立即调用
func _finish_opening(from_save_flag: bool) -> void:
	if not from_save_flag:
		hud.objectives.show_opening_banner()  # 开局目标横幅（读档重进不播）
	hud.refresh_turn_label()
	if supply != null:
		_supply_occupied_income_last = 0  # 新战局占点产出拆分清零（辎重表现批次）
		_init_supply_field_state()  # 辎重：初始上阵登记 + 预备池派生 + UI 揭示（批次②）
	# 关卡事件：level_start 先于基础快照触发——fired 落账进快照（拍板 ⑤），悔棋退到开局帧不重播开局事件；
	# drain 的 busy 自管 + await：开局事件播完（含对话框点击）再拍"开局部署"基准帧；
	# 开局事件若触发判负（如剧本撤退 must_survive 单位），弹窗由 drain 末尾统一 flush——事件完整播完才终局
	if not from_save_flag and event_runner != null:
		event_runner.notify_level_start()
		await event_runner.drain()
	_undo_capture(text_db.plain("ui.undo.base_open"))  # 悔棋基础快照（2026-11-26）：开局/读档后拍"开局部署"基准帧——本局悔棋的终点线
	if not from_save_flag:
		# 通关标记：progress 已含本关则追加"本关已通关"提示（只读，不写入）
		if saver.read_progress().get("cleared_levels", []).has(level_path):
			_hint_extra += text_db.plain("ui.main.hint.cleared")
			hud.compose_hint(_hint_extra)


# ---------------- 辎重系统（批次②④：占领产出 / 增援 / 复阵 / 全局技能） ----------------

## 开局/读档后的辎重场地状态：初始上阵登记（等级快照+已上阵）+ 预备池派生 + UI 揭示
func _init_supply_field_state() -> void:
	var on_field: Array = []
	for u: Unit in units:
		if is_instance_valid(u) and u.team == TEAM_PLAYER and u.character_id != "":
			supply.register_deployed(u.character_id, u.level)
			on_field.append(u.character_id)
	# 预备池派生仅在池为空时进行（正常开局/旧档读档）：读档运行态已随 supply 段还原 reserve_ids
	#（批次⑨）——重派生会把"增援上阵后又阵亡"的角色从预备名单抹掉，覆盖快照口径
	if supply.reserve_ids.is_empty():
		var pool: Array = supply.reserve_roster.duplicate()
		if pool.is_empty():
			pool = _deploy_roster.duplicate()
		if pool.is_empty():
			pool = catalog.load_characters().keys()
		var reserve: Array = []
		for id: Variant in pool:
			var sid := str(id)
			if sid != "" and not on_field.has(sid) and not reserve.has(sid):
				reserve.append(sid)
		supply.set_reserve(reserve)
	hud.top_bar.set_supply_visible(true)
	_refresh_supply_readout()
	_refresh_support_point_marks()  # 支援点机关角标（拍板③）：开局即常驻棋盘
	_refresh_capture_point_marks()  # 占领点三态角标（辎重表现批次）：开局即常驻棋盘
	supply_panel = SupplyPanel.new()
	supply_panel.main = self
	add_child(supply_panel)
	supply_panel.build()


## 占点持有结算（2026-12-01 拍板⑥：敌我双向即时，取代拍板⑤"停留一个边界才翻转"的时序）：
## 单位 footprint 独占占领点（停留且无敌方同格）的瞬间即翻转持有——
## · 我方到点 → 持有翻 player + 首次转化为支援点（converted_points 追踪，当回合即可部署），
##   首占 once_bonus 即时入账 + 飘字（n = income + once_bonus = 首回合实得，once 全局只发一次）；
##   无人驻守不消失（静态持有语义不变）
## · 敌方到点 → 持有翻 enemy + 转化支援点即时摘除（不再是我方落脚点、不再产 income）；我方反攻独占可翻回
## · 敌我同格（contested）→ 持有状态不动
## 由 _refresh_capture_point_marks 在所有占位格局变化点（行动收尾/增援复阵落子/事件/回合边界/悔棋）自动触发；
## 每回合 income 产出仍在回合边界按持有结算（_supply_occupied_income）
func settle_capture_ownership() -> void:
	if supply == null or supply.points.is_empty():
		return
	var player_cells := {}
	var enemy_cells := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.hp <= 0:
			continue
		for c: Vector2i in u.footprint_cells():
			if u.team == TEAM_PLAYER:
				player_cells[c] = true
			elif u.team == TEAM_ENEMY:
				enemy_cells[c] = true
	var support_dirty := false  # 持有翻转导致部署表变动 → 支援点角标/抽屉需刷新
	for i: int in supply.points.size():
		var cell: Vector2i = supply.points[i]["cell"]
		var player_on: bool = player_cells.has(cell)
		var enemy_on: bool = enemy_cells.has(cell)
		if enemy_on and not player_on:
			# 敌方停留独占 → 夺取（翻敌方持有，转化支援点摘除）
			if supply.enemy_capture_point(i):
				support_dirty = true
			supply.occupied.erase(i)
			continue
		if enemy_on:
			continue  # 敌我同格争夺：持有状态不动（同 contested 旧口径）
		if player_on and supply.capture_point(i):
			support_dirty = true  # 新占/反攻：转化为支援点
		if player_on and not supply.captured_once.has(i):
			supply.add_supply(int(supply.points[i]["once_bonus"]))  # 首占一次性奖励即时入账
			supply.captured_once[i] = true
			# 首占即时反馈：该点首回合实得（income + once_bonus）一次飘清，income 部分仍边界入顶栏拆分
			if board != null:
				vfx.spawn_buff_text(board.grid_to_world(cell),
					text_db.plain("ui.supply.capture_once", {"n": int(supply.points[i]["income"]) \
						+ int(supply.points[i]["once_bonus"])}), false)
		if player_on or supply.owner_of(i) == "player":
			supply.occupied[i] = true
		else:
			supply.occupied.erase(i)
	if support_dirty:
		_refresh_support_point_marks()
		if supply_panel != null:
			supply_panel.refresh()


## 占点产出结算（回合边界）：持有已在 settle_capture_ownership 即时落账，此处只按持有发 income——
## 我方持有（含无人驻守静态保持）每点产 income；敌方 footprint 站上该点（含敌我争夺）当回合不产出
func _supply_occupied_income() -> int:
	if supply == null or supply.points.is_empty():
		return 0
	var enemy_cells := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.hp <= 0:
			continue
		if u.team == TEAM_ENEMY:
			for c: Vector2i in u.footprint_cells():
				enemy_cells[c] = true
	var extra := 0
	for i: int in supply.points.size():
		if enemy_cells.has(supply.points[i]["cell"]):
			continue  # 敌方站上（含争夺）：当回合不产出（持有已随敌方行动即时翻走）
		if supply.owner_of(i) == "player":
			extra += int(supply.points[i]["income"])
	return extra


## 占领点三态角标（2026-11-29 辎重表现批次 + 拍板⑤静态持有 + 拍板⑥即时持有）：优先瞬态占据（敌方站上含争夺=红，
## 我方站上=蓝），无人时按持有方回退——我方持有=蓝（不随人走消失）/ 敌方持有=红 / 中立=灰；
## 开局 / 增援复阵落子 / 每次行动收尾（含事件召唤·撤退）/ 回合边界 四处刷新；
## 入口内联 settle_capture_ownership（拍板⑥）：占位格局一变先落持有账，角标读到的永远是翻转后状态
func _refresh_capture_point_marks() -> void:
	settle_capture_ownership()  # 2026-12-01：行动收尾/部署/事件/边界/悔棋共 10+ 处调用全覆盖，无需逐点挂钩
	if board == null:
		return
	if supply == null or supply.points.is_empty():
		board.set_capture_points([])
		return
	var entries: Array = []
	for i: int in supply.points.size():
		var p: Dictionary = supply.points[i]
		var cell: Vector2i = p["cell"]
		var has_player := false
		var has_foe := false
		for u: Unit in units:
			if not is_instance_valid(u) or u.hp <= 0:
				continue
			if u.footprint_cells().has(cell):
				if u.team == TEAM_ENEMY:
					has_foe = true
				else:
					has_player = true
		var state := "free"
		if has_foe:
			state = "foe"  # 敌方站上（含敌我争夺）：该回合不产出，红
		elif has_player:
			state = "ours"  # 我方站上（含反攻敌方持有中）：蓝
		elif supply.owner_of(i) == "player":
			state = "ours"  # 拍板⑤：我方持有静态保持，无人驻守仍是蓝
		elif supply.owner_of(i) == "enemy":
			state = "foe"  # 敌方持有静态保持，红
		entries.append({"cell": cell, "state": state})
	board.set_capture_points(entries)


func _on_supply_changed(_v: int) -> void:
	_refresh_supply_readout()
	if supply_panel != null:
		supply_panel.refresh()


func _refresh_supply_readout() -> void:
	if supply != null:
		hud.top_bar.refresh_supply(supply.value, supply.turn_income, _supply_occupied_income_last)


## 格子是否带辎重机关（支援点/辎重占领点，2026-11-29 实报修订）：点选该格上的单位时
## 保留地块信息签——机关格的状态行（配额/控制态）与单位查看并存，不再随 unpin 消失
func cell_has_supply_point(cell: Vector2i) -> bool:
	if supply == null:
		return false
	if supply.point_index_at(cell) >= 0:
		return true
	for p: Dictionary in supply.points:
		if Vector2i(p.get("cell", Vector2i(-1, -1))) == cell:
			return true
	return false


## 支援点机关棋盘角标（2026-11-28 拍板③，批次⑤余量收口）：把每点"本回合已用"状态同步给
## 棋盘角标层（可用=蓝 / 已用=暗灰）；部署成功、回合边界复位、开局三处刷新
func _refresh_support_point_marks() -> void:
	if supply == null or board == null:
		return
	var entries: Array = []
	for i: int in supply.deploy_points.size():
		entries.append({"cell": supply.deploy_points[i], "used": int(supply.point_used[i]) > 0})
	board.set_support_points(entries)
	# 落点选择进行中角标重铺（部署成功等）：闪烁集合按仍合法的格子重过滤，已用点即时停闪
	if targeting_mode == "supply_place" and board != null:
		board.set_support_point_pulse(_supply_place_cells.keys())


## 事件新增支援点（event supply_point 动作出口，2026-11-29）：运行时向 deploy_points 追加落脚点，
## point_used 平行数组同步补位（配额口径与 setup 一致），棋盘角标/辎重抽屉即时刷新。
## 关卡无辎重段（supply == null）告警拒绝；重复格/界外格拒绝。返回是否已添加。
func add_support_point(cell: Vector2i) -> bool:
	if supply == null:
		push_warning("add_support_point：本关无辎重段（supply == null），事件支援点动作无效")
		return false
	if board == null:
		return false
	if cell.x < 0 or cell.y < 0 or cell.x >= board.grid_width or cell.y >= board.grid_height:
		push_warning("add_support_point：%s 界外，已拒绝" % str(cell))
		return false
	if supply.deploy_points.has(cell):
		return false  # 幂等：重复触发不叠加
	supply.deploy_points.append(cell)
	supply.point_used.append(0)
	_refresh_support_point_marks()
	if supply_panel != null:
		supply_panel.refresh()
	return true


func toggle_supply_panel() -> void:
	if supply_panel != null:
		supply_panel.toggle()


## 进入增援/复阵落点选择：门控（回合/忙碌/终局/配额/金额）→ 铺合法辎重点（蓝）→ supply_place
func start_supply_place(kind: String, character_id: String) -> bool:
	if game_manager == null or game_manager.game_over:
		return false
	if game_manager.current != GameManager.Turn.PLAYER:
		hud.compose_hint(text_db.plain("ui.supply.err.turn"))
		return false
	if busy or _undo_mode:
		hud.compose_hint(text_db.plain("ui.supply.err.busy"))
		return false
	var is_respawn := kind == "respawn"
	if not supply.can_deploy(character_id, is_respawn):
		if supply.value < supply.cost_of(character_id, is_respawn):
			hud.compose_hint(text_db.plain("ui.supply.err.funds"))
		else:
			hud.compose_hint(text_db.plain("ui.supply.err.quota"))
		return false
	_supply_place_cells = {}
	for c: Vector2i in supply.deploy_points:
		if supply.can_deploy_at(c) and Rules.birth_valid(c, 1, board, units):
			_supply_place_cells[c] = true
	if _supply_place_cells.is_empty():
		# 区分提示：点全被本回合用掉（拍板③ 每点限 1）vs 格被占/非法（err.cell）
		hud.compose_hint(text_db.plain("ui.supply.err.point" if not supply.any_point_available()
			else "ui.supply.err.cell"))
		return false
	_reset_interaction()  # 辎重是指挥层动作：放弃当前选中/菜单态
	targeting_mode = "supply_place"
	_supply_pending = {"kind": kind, "id": character_id}
	# 进入落点选择即收起抽屉（2026-12-05 交互优化拍板）：防遮挡落点；操作开始时抽屉是开着的
	# 才记自动拉回标记，取消时拉回、落子/回合切换不拉（保持关闭）
	if supply_panel != null and supply_panel.is_open():
		supply_panel.close()
		_supply_drawer_auto = true
	board.clear_highlights()
	board.highlight_cells(_supply_place_cells.keys(), GridBoard.HL_MOVE)
	board.set_support_point_pulse(_supply_place_cells.keys())  # 合法支援点军旗闪烁提示（同日拍板④）
	_set_state(State.TARGETING)
	hud.compose_hint(text_db.plain("ui.supply.pick.hint"))
	if supply_panel != null:
		supply_panel.refresh()  # 选中反馈：点亮待决单位卡（批次⑦ 反馈修复）
	return true


## 进入全局技能目标选择：unit = 我方存活单位（绿）；cell = 任一我方单位射程内空格（红）
func start_supply_skill(skill_idx: int) -> bool:
	if game_manager == null or game_manager.game_over:
		return false
	if game_manager.current != GameManager.Turn.PLAYER:
		hud.compose_hint(text_db.plain("ui.supply.err.turn"))
		return false
	if busy or _undo_mode:
		hud.compose_hint(text_db.plain("ui.supply.err.busy"))
		return false
	if not supply.can_cast(skill_idx):
		if skill_idx >= 0 and skill_idx < supply.skills.size() \
				and supply.value < int(supply.skills[skill_idx].get("cost", 0)):
			hud.compose_hint(text_db.plain("ui.supply.err.funds"))
		else:
			hud.compose_hint(text_db.plain("ui.supply.err.quota"))
		return false
	var def: Dictionary = supply.skills[skill_idx]
	_reset_interaction()
	targeting_mode = "supply_skill"
	active_skill = def
	_supply_pending = {"kind": "skill", "idx": skill_idx}
	# 进入技能目标选择即收起抽屉（2026-12-05 交互优化拍板，同 start_supply_place 口径）
	if supply_panel != null and supply_panel.is_open():
		supply_panel.close()
		_supply_drawer_auto = true
	board.clear_highlights()
	if str(def.get("target", "")) == "unit":
		attackable = {}
		for u: Unit in units:
			if is_instance_valid(u) and u.team == TEAM_PLAYER and u.hp > 0:
				attackable[u.anchor_cell()] = u
		board.highlight_cells(attackable.keys(), GridBoard.HL_HEAL)
	else:
		aoe_landing = {}
		var r := int(def.get("range", 3))
		for u: Unit in units:
			if not is_instance_valid(u) or u.team != TEAM_PLAYER or u.hp <= 0:
				continue
			for dx: int in range(-r, r + 1):
				for dy: int in range(-r, r + 1):
					var c: Vector2i = u.anchor_cell() + Vector2i(dx, dy)
					if board.is_in_bounds(c) and str(board.terrains.get(c, "")) != "obstacle":
						aoe_landing[c] = true
		board.highlight_cells(aoe_landing.keys(), GridBoard.HL_ATTACK)
	_set_state(State.TARGETING)
	hud.compose_hint(text_db.plain("ui.supply.skill.pick.hint"))
	if supply_panel != null:
		supply_panel.refresh()  # 选中反馈：点亮待决技能卡（批次⑦ 反馈修复）
	return true


## supply_skill 点击分派：unit 技点单位 / cell 技点落点；非法格飘字反馈保持 TARGETING
func _dispatch_supply_skill_click(cell: Vector2i) -> void:
	if str(active_skill.get("target", "")) == "unit":
		if attackable.has(cell):
			_do_supply_skill(attackable[cell])
		else:
			vfx.spawn_invalid_text(board.grid_to_world(cell))
	elif aoe_landing.has(cell):
		_do_supply_skill(cell)
	else:
		vfx.spawn_invalid_text(board.grid_to_world(cell))


## 结算全局技能（效果在 commit 之前执行；无施法者，不走天赋通报——方案 §4.1）
func _do_supply_skill(target: Variant) -> void:
	var idx := int(_supply_pending.get("idx", -1))
	if not supply.can_cast(idx):
		_cancel_supply_action()
		return
	_undo_capture(text_db.plain("ui.undo.supply_skill", {"name": str(active_skill.get("name", ""))}))  # 悔棋快照（2026-11-27）：辎重技提交前拍（同 _do_supply_place 漏拍病根）
	var def: Dictionary = active_skill
	for e: Variant in def.get("effects", []):
		var fx := str((e as Dictionary).get("func", ""))
		match fx:
			"heal":
				if target is Unit and is_instance_valid(target):
					var amount := int((e as Dictionary).get("power", 0))
					(target as Unit).heal(amount)
					vfx.spawn_heal_text((target as Unit).position, amount)
					vfx.flash_heal(target)  # 治疗完成闪烁：与单位治疗技同一反馈语言
					hud.refresh_panel_if_showing(target)
			"cleanse":
				if target is Unit and is_instance_valid(target):
					_supply_cleanse(target)
			"apply_buff":
				_supply_apply_buff_effect(e, target)
			_:
				push_warning("辎重技能未知效果 func: " + fx)
	if not supply.commit_cast(idx):
		return
	var banner_pos: Vector2 = (target as Unit).position if target is Unit else board.grid_to_world(target)
	vfx.spawn_skill_banner(banner_pos, str(def.get("name", "技能")))
	hud.compose_hint(text_db.plain("ui.supply.done.skill", {"name": str(def.get("name", ""))}))
	_cancel_supply_action(false)  # 拍板：结算成功保持抽屉关闭，不拉回


## 净化：移除目标身上全部减益 buff（极性 = buffs.json category "减益"，无需新增 schema）
func _supply_cleanse(u: Unit) -> void:
	var removed := 0
	for b: BattleBuff in u.buffs.duplicate():
		if str(buff_defs.get(b.id, {}).get("category", "")) == "减益":
			if u.remove_buff(b.id):
				removed += 1
	if removed > 0:
		vfx.spawn_buff_text(u.position, "净化 ×%d" % removed, false)
		hud.refresh_panel_if_showing(u)


## 全局技能的 apply_buff：to=target（我方单体）/ aoe_foes（落点半径内敌方，配置 radius）
func _supply_apply_buff_effect(e: Dictionary, target: Variant) -> void:
	var bid := str(e.get("buff", ""))
	if not buff_defs.has(bid):
		push_warning("辎重技能引用未知 buff: " + bid)
		return
	var turns := int(e.get("turns", 0))
	var victims: Array[Unit] = []
	if str(e.get("to", "target")) == "aoe_foes":
		var center: Vector2i = target if target is Vector2i else (target as Unit).anchor_cell()
		var r := int(active_skill.get("radius", e.get("radius", 1)))
		for u: Unit in units:
			if is_instance_valid(u) and u.team == TEAM_ENEMY and u.hp > 0 \
					and Rules.cell_unit_distance(center, u) <= r:
				victims.append(u)
	elif target is Unit and is_instance_valid(target):
		victims.append(target)
	for v: Unit in victims:
		var bdef: Dictionary = (buff_defs[bid] as Dictionary).duplicate(true)
		if turns > 0 and typeof(bdef.get("params")) == TYPE_DICTIONARY:
			(bdef["params"] as Dictionary)["duration"] = turns  # 技能表 turns 覆盖 buff 默认时长
		v.add_buff(bdef, str(active_skill.get("name", "辎重")))
		vfx.spawn_buff_text(v.position, str(bdef.get("name", bid)), true)
		hud.refresh_panel_if_showing(v)


## 增援/复阵落点结算：先 can_deploy → 生成（出生校验失败不动账）→ commit 记账
func _do_supply_place(cell: Vector2i) -> void:
	var kind := str(_supply_pending.get("kind", ""))
	var id := str(_supply_pending.get("id", ""))
	var is_respawn := kind == "respawn"
	if not supply.can_deploy(id, is_respawn):
		_cancel_supply_action()
		return
	var udata := {"character": id, "team": TEAM_PLAYER,
		"x": cell.x, "y": cell.y, "size": 1, "dir": "up"}
	if is_respawn:
		udata["level"] = int(supply.unit_levels.get(id, 1))  # 拍板①：按阵亡前等级快照重建
	_undo_capture(text_db.plain("ui.undo.supply_respawn" if is_respawn else "ui.undo.supply_place",
		{"name": _supply_char_name(id)}))  # 悔棋快照（2026-11-27）：辎重落子提交前拍——漏拍会导致悔棋弹空后再操作按钮一直灰
	var u := _spawn_unit(udata, false)
	if u == null:
		hud.compose_hint(text_db.plain("ui.supply.err.cell"))
		return  # 出生校验失败：保持 TARGETING 可换格重试
	u.moved = true  # 新上阵当回合不可行动（方案 §1.3）
	u.refresh_tint()
	supply.commit_deploy(id, u.level, is_respawn)
	supply.commit_deploy_at(cell)  # 拍板③：记支援点配额（本回合该点已用）
	_refresh_support_point_marks()
	_refresh_capture_point_marks()  # 辎重表现批次：新单位可能改变占据格局 → 三态角标即时跟进
	if is_respawn and player_fallen.has(id):
		# 星级挑战拍板口径"复活不算阵亡，以终局最终存活为主"：复阵重建即抵消一笔未复活阵亡
		var left := int(player_fallen[id]) - 1
		if left <= 0:
			player_fallen.erase(id)
		else:
			player_fallen[id] = left
	vfx.spawn_buff_text(u.position, u.unit_name, false)
	hud.compose_hint(text_db.plain("ui.supply.done.respawn" if is_respawn else "ui.supply.done.reinforce",
		{"name": u.unit_name}))
	_supply_place_cells = {}
	_cancel_supply_action(false)  # 拍板：落子成功保持抽屉关闭，不拉回


## 辎重动作取消：清高亮与待决状态回 IDLE。
## reopen_drawer（2026-12-05 交互优化拍板）：取消（右键/Esc/拖放到非法格）时若操作开始时抽屉
## 是开着的（_supply_drawer_auto）则重新拉起，回到选卡前状态；结算成功传 false 保持关闭。
func _cancel_supply_action(reopen_drawer := true) -> void:
	_supply_place_cells = {}
	_supply_pending = {}
	active_skill = {}
	attackable = {}
	aoe_landing = {}
	targeting_mode = "attack"
	board.clear_highlights()
	board.set_support_point_pulse([])  # 支援点闪烁随选择态退出停止
	_reset_interaction()
	if reopen_drawer and _supply_drawer_auto and supply_panel != null:
		_supply_drawer_auto = false
		supply_panel.open()  # 取消 = 拉回抽屉（镜头遮挡带由 open 内部同步恢复）
	else:
		_supply_drawer_auto = false
	if supply_panel != null and supply_panel.is_open():
		# 刷新选中高亮熄灭 + 部署/施放成功后的池状态同步（置灰/配额/角标即时回流；
		# 数值变化本身走 supply_changed 信号，这里是状态类字段的兜底出口）
		supply_panel.refresh()


## character_id → 显示名（懒查一次，与 supply_panel._name_of 同口径）：悔棋拍取标签用
func _supply_char_name(character_id: String) -> String:
	var defs: Dictionary = catalog.load_characters()
	return str(defs.get(character_id, {}).get("name", character_id))


## 强制上阵（2026-11-15 布阵批次）：deploy 段绑定槽位的角色直接生成在场上——
## 不占上限、玩家不可换；越界槽位（场景缩过等）跳过并告警，不阻断开局
func _spawn_bound_deploy_units(data: Dictionary) -> void:
	var dd: Variant = data.get("deploy")
	if typeof(dd) != TYPE_DICTIONARY or board == null:
		return
	for s: Variant in (dd as Dictionary).get("slots", []):
		if typeof(s) != TYPE_DICTIONARY or str(s.get("character", "")) == "":
			continue
		var cell := Vector2i(int(s.get("x", -1)), int(s.get("y", -1)))
		if not board.is_in_bounds(cell):
			push_warning("强制上阵槽位越界已跳过: " + str(s))
			continue
		_spawn_unit({"character": str(s["character"]), "team": TEAM_PLAYER,
			"x": cell.x, "y": cell.y, "size": 1,
			"dir": str(s.get("dir", "down"))}, false)


## 布阵相位入口（2026-11-15 批次）：deploy 段有自由槽位 → 布阵面板接管
##（busy 冻结 + 棋盘点击路由到面板 + 保存禁用）；无自由槽/无 deploy 段 → 直接开局收尾
func _start_deploy_or_opening(data: Dictionary) -> void:
	var dd: Variant = data.get("deploy")
	var free: Array = []
	var all_slots: Array = []  # 自由+强制全部槽位：相机自动取景的包围盒来源（2026-11-26 遮挡带方案）
	if typeof(dd) == TYPE_DICTIONARY and board != null:
		for s: Variant in (dd as Dictionary).get("slots", []):
			if typeof(s) != TYPE_DICTIONARY:
				continue
			if not board.is_in_bounds(Vector2i(int(s.get("x", -1)), int(s.get("y", -1)))):
				continue
			all_slots.append(s)
			if str(s.get("character", "")) == "":
				free.append(s)
	if free.is_empty():
		_finish_opening(false)
		return
	var cap := int((dd as Dictionary).get("cap", 0))
	if cap <= 0 or cap > free.size():
		cap = free.size()
	var roster: Array = []
	var rr: Variant = (dd as Dictionary).get("roster", [])
	if typeof(rr) == TYPE_ARRAY:
		for rid: Variant in rr:
			var rs := str(rid)
			if rs != "":
				roster.append(rs)
	if roster.is_empty():
		roster = CatalogDB.new().load_characters().keys()
	_deploy_roster = roster  # 辎重预备池派生用（批次②）：布阵池快照，确认上阵后 配置池 − 已上阵
	# 拥有池过滤（2026-11-21 战役系统一期）：档内 owned_characters 键激活后 = 白名单 ∩ 已拥有；
	# 池未激活（旧档/新档无键）原样放行——现状口径零迁移。强制上阵（bound）不走此过滤（剧情角色必到场）
	roster = SaveSystem.visible_roster(roster, saver.read_owned_characters(), saver.has_owned_pool())
	# 强制上阵名单（锁定位展示）+ 上次布阵记忆（复刷带出，2026-11-18 两段式批次）
	var bound: Array = []
	for s: Variant in (dd as Dictionary).get("slots", []):
		if typeof(s) == TYPE_DICTIONARY and str(s.get("character", "")) != "" \
				and not bound.has(str(s["character"])):
			bound.append(str(s["character"]))
	var memory := saver.read_formation_memory(level_path)
	deploy_panel = DeployPanel.new()
	deploy_panel.main = self
	add_child(deploy_panel)
	deploy_panel.confirmed.connect(_on_deploy_confirmed)
	busy = true  # 冻结棋盘输入 / 结束回合（_on_end_turn_pressed busy 守卫）/ 保存
	hud.set_save_enabled(false)
	deploy_panel.start(free, cap, roster, bound, memory)
	# 相机遮挡带（2026-11-26）：底栏高度记入相机约束 → 底部上阵位可被完整拖到面板上方
	#（南界/缩放下限按"有效视口 = 视口 - 遮挡带"放开）；随后把所有槽位自动取景进有效视口
	set_bottom_occlusion(deploy_panel.bar_height_px())
	_frame_deploy_slots(all_slots)


## 布阵确认（2026-11-15 批次；2026-11-18 两段式批次加 squad 参数）：写布阵记忆 →
## 按分配表生成自由上阵单位（朝向 = 槽位 dir，玩家不可改），收起相位 → 恢复交互 → 开局收尾
func _on_deploy_confirmed(assignments: Array, squad: Array = []) -> void:
	# 先收相位：清预览单位与槽位高亮——预览不占 m.units，但同格生成真单位会视觉重叠
	if deploy_panel != null:
		deploy_panel.teardown()
		deploy_panel = null
	set_bottom_occlusion(0.0)  # 相机约束恢复战斗口径（南界/缩放下限回到旧行为）
	var mem_assign: Dictionary = {}
	for a: Variant in assignments:
		if typeof(a) != TYPE_DICTIONARY:
			continue
		var s: Dictionary = a.get("slot", {})
		var rid := str(a.get("character", ""))
		if rid == "":
			continue
		mem_assign["%d,%d" % [int(s.get("x", -1)), int(s.get("y", -1))]] = rid
		_spawn_unit({"character": rid, "team": TEAM_PLAYER,
			"x": int(s.get("x", -1)), "y": int(s.get("y", -1)), "size": 1,
			"dir": str(s.get("dir", "down"))}, false)
	saver.write_formation_memory(level_path, squad, mem_assign)
	busy = false
	hud.set_save_enabled(true)
	_finish_opening(false)


# ---------------- 场景构建 ----------------

## 正常开局选关：战役自动选关之外叠加两层调试覆盖——
## ① 代码内 LEVEL_PATH 常量（非空恒胜，随提交生效）② GM 面板设置的默认启动关卡
##（存 user://gm_debug.json，重启游戏仍生效；路径失效则警告并忽略）。生效时在顶部提示追加标记
func _pick_start_level() -> Dictionary:
	var override := LEVEL_PATH
	if override == "":
		var gm_default := saver.read_gm_default_level()
		if gm_default != "":
			if FileAccess.file_exists(gm_default):
				override = gm_default
				_hint_extra += text_db.plain("ui.main.hint.gm_default", {"path": gm_default.get_file()})
			else:
				push_warning("GM 默认启动关卡不存在，已忽略: " + gm_default)
	return catalog.pick_level_path(override, saver.read_progress().get("cleared_levels", []))


func _build_world(data: Dictionary) -> void:
	# 打击感状态防御性复位（2026-12-03）：读档/换关重建世界时，若上一局顿帧/震屏/kill cam
	# 进行中（极端时序），不残留全局慢放、镜头偏移、推镜基线与镜头保持——Engine.time_scale 是全局量，
	# 必须归零；_camera_hold 一并解除，软边距弹回恢复
	Engine.time_scale = 1.0
	_hit_stop_active = false
	_hit_stop_pending = 0.0
	_hit_stop_pending_slow = false
	_kill_cam_phase = 0
	_kill_cam_t = 0.0
	_camera_hold = false
	_shake_amp = 0.0
	_shake_time = 0.0
	_shake_duration = 0.0
	board = GridBoard.new()
	board.hd2d = hd2d   # HD2D：底图装配器注入（setup 内 _setup_background 要用）
	board.setup(data)
	add_child(board)
	# 目标/AOE 判定模块（Step 2.2 从本文件迁出）：只读引用 board/units
	targeting = Targeting.new()
	targeting.board = board
	targeting.units = units
	add_child(targeting)
	# 威胁计算层（2026-11-01）：点看敌人范围 / 危险区共用的计算出口；skill_defs 在 _ready 已装载，
	# targeting 先于本层创建（for_unit 复用 compute_attackable 的射程覆盖参数）
	threat_map = ThreatMap.new()
	threat_map.board = board
	threat_map.units = units
	threat_map.targeting = targeting
	threat_map.skill_defs = skill_defs
	add_child(threat_map)
	# 战斗演出层（Step 2.3 从本文件迁出）：飘字/受击白闪，单向调用
	vfx = BattleVFX.new()
	vfx.board = board
	add_child(vfx)
	# 结算链（Step 2.4 从本文件迁出）：公式/击打/普攻编排；UI 与状态收尾全走信号
	resolver = CombatResolver.new()
	resolver.board = board
	resolver.vfx = vfx
	resolver.hp_changed.connect(hud.refresh_panel_if_showing)
	resolver.dead_cleanup.connect(_remove_dead)
	resolver.attack_finished.connect(_finish_action)
	# P1 护卫演出：宣告开场镜头处理——攻击推镜进行中（推镜机械保留，生产点击分派自 2026-12-01 起
	# 不再推入）则改向护卫突进落点（不杀推镜），无推镜（玩家普攻/敌方回合 AI 普攻）则轻推到落点
	# （复用敌方回合跟随镜头的安全区口径，不晃屏）
	resolver.guard_perform_started.connect(_on_guard_perform_started)
	# 打击感（2026-12-03）：单次击打伤害落地 → 顿帧 + 震屏（击杀档强化）；收口在 strike()，
	# 普攻/反击/单体技/AoE 自动全覆盖。顿帧与震屏内部各自合并取最强，多段命中不叠加
	resolver.impact_landed.connect(_on_impact_landed)
	add_child(resolver)
	# 兵种专属能力结算器（兵种职业设定 v2）：注入 resolver——公式层统一从这里取加成/护卫/反击加成
	abilities = AbilityResolver.new()
	abilities.main = self   # 到格触发（2026-11-28 二期）：击退落点即时查经此回 runner
	abilities.board = board
	abilities.units = units
	abilities.vfx = vfx
	abilities.talent_defs = talent_defs
	abilities.buff_defs = buff_defs   # 威压施加碎甲 / 击退被阻挡施加碎甲（2026-11-29）
	abilities.hp_changed.connect(hud.refresh_panel_if_showing)
	abilities.dead_cleanup.connect(_remove_dead)
	add_child(abilities)
	resolver.abilities = abilities
	# 技能效果执行器（阶段 A 接线）：效果注册表（技能功能枚举）与结算编排，表驱动；
	# dead_cleanup/hp_changed 与 resolver 同出口（_remove_dead / hud.refresh_panel_if_showing）
	executor = SkillExecutor.new()
	executor.main = self   # 到格触发（2026-11-28 二期）：位移/突进落点即时查经此回 runner
	executor.board = board
	executor.units = units
	executor.targeting = targeting
	executor.resolver = resolver
	executor.vfx = vfx
	executor.dead_cleanup.connect(_remove_dead)
	executor.hp_changed.connect(hud.refresh_panel_if_showing)
	executor.buff_defs = buff_defs
	executor.abilities = abilities   # 技能致死的天赋通报（奇袭/邪恶天才），击杀归属 = 施法者
	add_child(executor)
	# 技能表 schema 校验：配错表（未知 func/target、缺参数）启动即 push_error，不静默带入运行时
	for sk: Variant in skill_defs.values():
		for err: Variant in executor.validate_skill(sk):
			push_error("技能表校验: " + str(err))
	# buff 表校验：duration/stack/modifiers 非法启动即报错
	for bf: Variant in buff_defs.values():
		for err: Variant in executor.validate_buff(bf):
			push_error("buff 表校验: " + str(err))
	# 敌人回合 AI（Step 2.5 从本文件迁出）：评分制决策族；units/game_over 经 main 引用动态读，
	# 施法/普攻回 main._cast_skill/_do_attack；集火目标 focus_target 由 AI 模块自有
	ai = AIController.new()
	ai.main = self
	ai.board = board
	ai.targeting = targeting
	ai.resolver = resolver
	ai.executor = executor
	ai.skill_defs = skill_defs
	# AI 性格注入（阶段 6）：关卡 JSON 可选 "ai_profile" 字段选性格，缺省/未命中回退 standard；
	# 读档时 battle 段自带此字段（saver 存档写入），保证 aggressive 关卡存读档后性格不变
	ai_profile_id = str(data.get("ai_profile", "standard"))
	if not ai_profiles.has(ai_profile_id):
		push_warning("未知 AI 性格 %s，回退 standard" % ai_profile_id)
		ai_profile_id = "standard"
	ai.profile = ai_profiles.get(ai_profile_id, {})
	add_child(ai)
	# 悔棋系统（2026-11-26）：快照栈与回滚本体；序列化口径与存档共用（save_system.serialize_battle_state），
	# 应用 = 读档直建分支全量重建单位。须先于单位生成存在（_spawn_unit 无依赖，仅为拍取点顺序保险）
	battle_undo = BattleUndo.new()
	battle_undo.main = self
	add_child(battle_undo)
	# 预估面板公式/命中集注入（Step 2.6 后半迁出）：build 在 _setup_ui 早于此，故引用后补
	forecast.targeting = targeting
	forecast.resolver = resolver
	forecast.executor = executor
	for udata: Variant in data.get("units", []):
		_spawn_unit(udata, data.get("_from_save", false))


## 单个单位生成（原 _build_world 循环体抽出，关卡构建与 GM 临时加角色共用）：
## 出生校验/职业公式/读档直建/被动叠加本体在 system/unit_factory.gd（2026-10-29 迁出，行为不变）；
## main 只负责挂场景与入列。返回生成的 Unit；出生点非法返回 null（调用方决定跳过或提示）
func _spawn_unit(udata: Dictionary, from_save: bool) -> Unit:
	var equip_context := {}
	if not from_save and inventory != null:
		var cid := str(udata.get("character", ""))
		# 敌人永不装备：显式 team=enemy 直接不取装配上下文（档案默认敌方由 UnitFactory 展开后再兜底）
		if cid != "" and str(udata.get("team", "")) != TEAM_ENEMY:
			equip_context = inventory.spawn_context(cid)
	var u := UnitFactory.spawn(udata, board, units, class_defs, skill_defs, buff_defs, from_save, talent_defs, equip_context)
	if u == null:
		return null
	if not from_save and u.ai_start_turn <= 0:
		# 单角色 AI 生效起点落账（GM 战斗中加人=当前回合；读档由存档绝对值还原，此处不覆盖）。
		# _build_world 期间 game_manager 尚未创建（关卡单位在 add_child(game_manager) 之前出生），该时段恒为第 1 回合
		u.ai_start_turn = maxi(1, game_manager.turn_no) if game_manager != null else 1
	u.icon_db = icon_db  # P3：职业图标芯片解析服务（_ready 建视觉时经此取 skills/<class_id> 图标）
	u.hd2d = hd2d       # HD2D：法线光照装配器（_ready 建视觉时 _apply_hd2d 要用；null 则静默无光照）
	u.death_saved.connect(_on_unit_death_saved)  # 含不畏死触发：飘字 + 面板刷新
	u.damaged.connect(_on_unit_damaged)  # 实际掉血：关卡事件 unit_damaged/unit_hp_below 入队（播出走 drain）
	u.buffs_changed.connect(hud.refresh_panel_if_showing)  # buff 施加/到期/触发消耗 → 抽屉属性着色/buff 栏实时同刷
	if abilities != null:
		abilities.init_unit_talent_state(u)  # 英雄天赋支撑状态（免死比例投影；出生/读档统一入口）
	add_child(u)
	units.append(u)
	if _overview:
		u.set_overview(true)  # 俯瞰中生成（GM 临时加角色/读档）同步缩略渲染
	return u


## 含不畏死触发反馈（unit.death_saved）：免死飘字 + 面板刷新（单位本体只改血，演出全在 main）
func _on_unit_death_saved(u: Unit) -> void:
	if not is_instance_valid(u):
		return
	vfx.spawn_buff_text(u.position, "含不畏死", false)
	vfx.flash_status(u, false)
	hud.refresh_panel_if_showing(u)


## 实际掉血出口（unit.damaged，2026-11-29）：关卡事件 unit_damaged / unit_hp_below 入队
## （只入队；播出统一走安全序列点 drain，不在结算协程内重入对话队列）
func _on_unit_damaged(u: Unit, prev_hp: int) -> void:
	if event_runner == null:
		return
	event_runner.notify_unit_damaged(u, prev_hp)


## GM 面板入口：战场内临时加角色（与关卡构建同一套职业公式/被动/贴图回退链）。
## 只进内存不进关卡 JSON；返回生成的 Unit，出生点非法返回 null。
## 悔棋快照（2026-11-26）：加人成功即拍一帧——悔棋可把 GM 误加的人撤掉（前一拍无此单位）
func gm_spawn_unit(udata: Dictionary) -> Unit:
	var u := _spawn_unit(udata, false)
	if u != null:
		_undo_capture(text_db.plain("ui.undo.gm_spawn", {"name": str(udata.get("name", ""))}))
	return u


## GM 面板入口：直接击杀指定格上的单位（无条件致死——绕过护盾/不畏死/伤害公式；无击杀归属，
## 口径同 DoT 致死：notify_deaths killer=null 只计邪恶天才的友方死亡通报，不触发奇袭）。
## 走统一死亡管线（_remove_dead：辎重通报/player_fallen 计数/死亡动画/unit_died 事件入队），
## 成功即拍悔棋快照——悔棋可把误杀的单位拉回；排队的单位事件此处 drain 播出（GM 击杀在行动流
## 之外，不经 _finish_action 的 drain 出口）。返回是否成功击杀。
func gm_kill_unit_at(cell: Vector2i) -> bool:
	if board == null:
		return false
	var u := Rules.unit_at(cell, units)
	if u == null or u.dying:
		return false
	_undo_capture(text_db.plain("ui.undo.gm_kill", {"name": u.unit_name}))
	if u == selected:
		_deselect()
		hud.hide_info_panel()
	u.shield = 0
	u.hp = 0
	if abilities != null:
		abilities.notify_deaths([u], null)
	_remove_dead([u])
	if event_runner != null and not event_runner.is_idle():
		await event_runner.drain()
	_refresh_capture_point_marks()  # 辎重表现批次：GM 击杀在行动流之外，占位释放须此处即时跟进
	_check_victory()
	return true


## 召唤剑卫（summon_full_mp）已退役：2026-11-29 用户裁定，张奇天赋替换为威压（设计.xlsx v8），
## 原 _try_summon_full_mp / summon_full_mp_def 一并移除（talents.json 的 ally_defense 条目已删）。
## 布阵预览单位（2026-11-18 两段式批次）：按槽位生成视觉预览（idle 序列帧 + 朝向 = 槽位 dir），
## 不进 m.units / battle 链——不参与点选/AI/终局判定；确认开战时 _on_deploy_confirmed 先
## teardown 面板（连带清预览）再生成真实单位，避免同格重叠
func spawn_deploy_preview(udata: Dictionary) -> Unit:
	var u := UnitFactory.spawn(udata, board, units, class_defs, skill_defs, buff_defs, false, talent_defs)
	if u == null:
		return null
	u.icon_db = icon_db
	add_child(u)
	return u


## 读取按钮回调已直连 saver（2026-10-29 薄包装拆除）：
## 保存 → saver.on_save_pressed / 读取 → saver.on_load_pressed / 顶部提示 → hud.compose_hint /
## 回合指示 → hud.refresh_turn_label / 错误展示 → hud.show_error，本体全在 ui/hud.gd 与 system/save_system.gd


# ---------------- 输入与相机 ----------------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					_zoom(1.15)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					_zoom(0.87)
			MOUSE_BUTTON_MIDDLE:
				panning = event.pressed
				last_mouse = event.position
				if event.pressed:
					_kill_focus_tween()  # 手动拖拽接管镜头，避让补间立即让位
					_kill_kill_cam()  # kill cam 同步让位（击杀聚焦不跟手抢镜）
					_kill_edge_tween()
			MOUSE_BUTTON_RIGHT:
				if event.pressed:
					# 右键按当前状态分派：取消选中 / 撤销移动 / 返回菜单
					_on_right_click()
			MOUSE_BUTTON_LEFT:
				# 布阵相位：先问面板"这格是已摆位单位吗"——是则面板接管开拖（不启平移），
				# 否则（空地/空槽）完全走原路径：记录 _left_press_pos，空地拖拽照旧平移地图。
				# 面板接管后的松开由其 _process 轮询判定；中键/空格平移、滚轮缩放不受相位影响
				var deploy_took: bool = deploy_panel != null and event.pressed \
					and deploy_panel.on_canvas_press(event.position)
				if deploy_took:
					pass
				elif event.pressed:
					if space_held:
						# 空格 + 左键拖拽平移
						space_panning = true
						panning = true
						last_mouse = event.position
						_kill_focus_tween()  # 手动拖拽接管镜头，避让补间立即让位
						_kill_edge_tween()
						_camera_hold = false  # 用户手动接管：预告落点保持解除，保护规则恢复
					elif not panning:
						# 不立即点选：先记按下位置，由阈值区分点选与拖拽平移
						_left_press_pos = event.position
						_left_panning = false
				else:
					if space_panning:
						space_panning = false
						panning = false
					elif _left_press_pos != Vector2.ZERO:
						# 未构成拖拽：本次按下按点选处理（选择/移动/攻击/GM 落子）；
						# 但中键等其他来源正在平移时松开左键不触发点选，也不打断对方平移
						var suppress_click := panning and not _left_panning
						var click_pos := _left_press_pos
						_left_press_pos = Vector2.ZERO
						var was_left_pan := _left_panning
						_left_panning = false
						if not was_left_pan and not suppress_click:
							if deploy_panel != null and deploy_panel.on_canvas_click(click_pos):
								pass  # 布阵相位点选出口：点敌人/强制上阵单位查看由面板接管（busy 期 _handle_left_click 进不去）
							else:
								_handle_left_click(click_pos)
						elif was_left_pan and panning:
							panning = false  # 左键拖拽平移结束
	elif event is InputEventMouseMotion:
		if panning:
			camera.position -= (event.position - last_mouse) / camera.zoom
			if _overview:
				_clamp_camera_to_map()  # 俯瞰平移锁地图边界；常规态由 _process 软边距弹回 + 硬限制兜边
			last_mouse = event.position
		elif _left_press_pos != Vector2.ZERO \
				and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0 \
				and event.position.distance_to(_left_press_pos) > LEFT_DRAG_THRESHOLD:
			# 左键按住移动超过阈值：转为拖拽平移，松开不再触发点选
			_left_panning = true
			panning = true
			last_mouse = event.position
			_kill_focus_tween()  # 手动拖拽接管镜头，避让补间立即让位
			_kill_kill_cam()  # kill cam 同步让位（击杀聚焦不跟手抢镜）
			_kill_edge_tween()
			_camera_hold = false  # 用户手动接管：预告落点保持解除，保护规则恢复
		elif _left_press_pos == Vector2.ZERO:
			# 非拖拽平移且无待决左键时处理悬停（TARGETING 状态的战斗预感预览）
			_handle_hover()
	elif _undo_mode:
		# 悔棋态键盘冻结：只认 ◀ ▶（← →）步进与 Esc（= 右键取消出口）；其余快捷键不响应
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode == KEY_LEFT:
				_undo_mode_step(-1)
			elif event.keycode == KEY_RIGHT:
				_undo_mode_step(1)
			elif event.keycode == KEY_ESCAPE:
				_on_right_click()
	elif event is InputEventKey and event.keycode == KEY_P and event.pressed and not event.echo \
		and event.ctrl_pressed:
		_toggle_debug_unlocked()  # Ctrl+P：调试功能开关（发布默认锁定，见 static debug_unlocked）
	elif event is InputEventKey and event.keycode == KEY_P and event.pressed and not event.echo:
		if debug_unlocked:
			gm_panel.toggle()  # 锁定态 P 无响应：GM 面板发布口径不留入口
	elif event is InputEventKey and event.keycode == KEY_Z and event.pressed and not event.echo \
		and event.ctrl_pressed:
		_on_undo_pressed()  # 悔棋快捷键（Ctrl+Z / Ctrl+Shift+Z 同出口）：进入悔棋态
	elif event is InputEventKey and event.keycode == KEY_M and event.pressed and not event.echo:
		if debug_unlocked:
			_toggle_overview()  # 俯瞰模式（战场缩略图）：锁定态 M 无响应（含滚轮阈值门控）
	elif event is InputEventKey and event.keycode == KEY_F8 and event.pressed and not event.echo:
		# 地块信息角标开关：关闭后画面 = 纯净美术地图 + 交互高亮（截图/展示用）
		if board != null:
			board.set_badges_visible(not board.badges_visible)
			hud.compose_hint(text_db.plain("ui.main.hint.badge_toggle",
				{"state": text_db.plain("ui.main.state.on" if board.badges_visible else "ui.main.state.off")}))
	elif event is InputEventKey and event.keycode == KEY_F7 and event.pressed and not event.echo:
		# 地图格线开关：与角标独立，仅控制格子边线显隐（排盘/截图用）
		if board != null:
			board.set_grid_lines_visible(not board.grid_lines_visible)
			hud.compose_hint(text_db.plain("ui.main.hint.grid_toggle",
				{"state": text_db.plain("ui.main.state.on" if board.grid_lines_visible else "ui.main.state.off")}))
	elif event is InputEventKey and event.keycode == KEY_F6 and event.pressed and not event.echo:
		# 信息抽屉尺度循环（100% → 80% → 60%）：即时生效并持久化到 ui_settings.json，重启仍生效
		if hud != null and hud.info_window != null and saver != null:
			var s := hud.info_window.cycle_scale()
			saver.write_ui_settings_value("drawer_scale", s)
			hud.compose_hint(text_db.plain("ui.main.hint.drawer_scale",
				{"pct": int(round(s * 100))}))
	elif event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed and not event.echo:
		# Esc = 右键取消的键盘别名（P1：方案「?」帮助承诺的快捷键；与右键同一分派出口）
		_on_right_click()
	elif event is InputEventKey and (event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER) \
			and event.pressed and not event.echo:
		# 回车 = 按当前可见的行动槽大按钮（2026-12-02 四期；2026-12-03 修订）：选中/落位待机 /
		# 技能等目标选择取消 / 平时结束回合；查看敌人槽位留空时无动作。
		# _on_end_turn_pressed 内 busy/敌方回合守卫照旧
		match action_slot_mode():
			ActionSlot.STANDBY, ActionSlot.CANCEL:
				_on_action_slot_pressed()
			ActionSlot.END_TURN:
				_on_end_turn_pressed()
	elif event is InputEventKey and event.keycode == KEY_SPACE:
		space_held = event.pressed
		if not event.pressed and space_panning:
			space_panning = false
			panning = false


## 以鼠标位置为中心缩放（限制在 ZOOM_MIN ~ ZOOM_MAX 倍；拉过俯瞰阈值自动切战略渲染）
func _zoom(factor: float) -> void:
	if camera == null:
		return
	_kill_focus_tween()  # 缩放改变视口-世界换算，进行中的避让目标失效，直接接管
	_kill_kill_cam()  # kill cam 同步让位（手动缩放接管，击杀聚焦不跟手抢镜）
	_kill_overview_tween()  # 手动滚轮接管，M 键进出补间让位
	_kill_edge_tween()  # 软边界随缩放重算，旧弹回目标失效；越界由 _process 重启弹回
	_camera_hold = false  # 手动缩放接管镜头，预告落点保持解除
	# 深缩放区步进放大：分界（ZOOM_FAST_LINE）以下每格效果 ×1.3 左右（0.87→0.80 / 1.15→1.22），
	# 常规区保持原步进不动（战斗内精调机位手感不受影响）
	if camera.zoom.x < ZOOM_FAST_LINE:
		factor = 0.80 if factor < 1.0 else 1.22
	var before := get_global_mouse_position()
	# 下限用动态口径（铺满地图+软边距 / 俯瞰铺满地图），全局 ZOOM_MIN 只在极端小地图兜底
	var floor_z := _zoom_floor(_overview)
	camera.zoom = (camera.zoom * factor).clamp(Vector2(floor_z, floor_z), Vector2(ZOOM_MAX, ZOOM_MAX))
	var after := get_global_mouse_position()
	camera.position += before - after
	_update_overview_by_zoom(camera.zoom.x)


## 俯瞰阈值判定（迟滞）：zoom 跌破下沿进入、涨破上沿退出，中间缓冲带保持现状防抖动
func _update_overview_by_zoom(z: float) -> void:
	if not debug_unlocked:
		return  # 调试锁定：滚轮拉远不进俯瞰（发布口径），M 键门控见 _unhandled_input
	if not _overview and z < OVERVIEW_ENTER_ZOOM:
		_set_overview(true)
	elif _overview and z > OVERVIEW_EXIT_ZOOM:
		_set_overview(false)


## 俯瞰模式开关（滚轮阈值与 M 键共用的唯一渲染切换口）：
## 进入 = 强制回 IDLE + 收预估/高亮 + 隐藏角标格线（记住 F7/F8 偏好退出恢复）+ 单位全部切轻量标记；
## 退出 = 各层显隐原路恢复。交互禁用不走状态机（状态已回 IDLE，靠 _handle_left_click 顶层拦截）
func _set_overview(on: bool) -> void:
	if _overview == on:
		return
	_overview = on
	if on:
		_ov_saved_badges = board.badges_visible
		_ov_saved_grid = board.grid_lines_visible
		_reset_interaction()  # 选中/目标选择/查看敌人/抽屉/地块签统一清（白框/高亮/危险区一并）
		forecast.hide()
		board.clear_highlights()
		board.set_badges_visible(false)
		board.set_grid_lines_visible(false)
	else:
		board.set_badges_visible(_ov_saved_badges)
		board.set_grid_lines_visible(_ov_saved_grid)
	for u: Unit in units:
		if is_instance_valid(u):
			u.set_overview(on)
	if on:
		hud.compose_hint(text_db.plain("ui.main.hint.overview_on"))
	else:
		hud.refresh_hint()  # 提示条回当前状态上下文（compose 的一次性提示随刷新清除）


## Ctrl+P 调试开关：开启 → 顶栏补回 GM 菜单项与帮助调试段，提示 P/M 可用；
## 关闭 → 收起 GM 面板（toggle 内部一并取消放置/击杀模式）、退出俯瞰（若正开启）并提示。
## 状态在 static Main.debug_unlocked：跨场景共享，选关界面 GM 跳关同一口径
func _toggle_debug_unlocked() -> void:
	debug_unlocked = not debug_unlocked
	if debug_unlocked:
		hud.compose_hint(text_db.plain("ui.debug.hint.on"))
	else:
		if gm_panel != null and gm_panel.panel != null and gm_panel.panel.visible:
			gm_panel.toggle()  # 收起已开的 GM 面板
		if _overview:
			_exit_overview()  # 退出俯瞰渲染并拉回常规机位
		hud.compose_hint(text_db.plain("ui.debug.hint.off"))
	if hud != null and hud.top_bar != null:
		hud.top_bar.set_debug_unlocked(debug_unlocked)


## M 键俯瞰切换：进入 = 切渲染 + 补间到全图缩略机位（镜头归中到地图中心）；
## 退出 = 复用 _exit_overview 拉回常规机位
func _toggle_overview() -> void:
	if camera == null or board == null:
		return
	_camera_hold = false  # M 键进出俯瞰都是用户主动换机位，预告落点保持解除
	if _overview:
		_exit_overview()
		return
	_set_overview(true)
	_kill_overview_tween()
	var center := Vector2(board.grid_width, board.grid_height) * board.cell_size / 2.0
	# 俯瞰目标缩放：全图缩略口径，但不低于"视口铺满地图"的动态下限（窗口很大时 0.35 会露虚空）
	var ov_z := maxf(OVERVIEW_TOGGLE_ZOOM, _zoom_floor(true))
	_overview_tween = create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_overview_tween.tween_method(
		func(z: Vector2) -> void: camera.zoom = z,
		camera.zoom, Vector2(ov_z, ov_z), 0.3)
	_overview_tween.tween_property(camera, "position", center, 0.3)


## 退出俯瞰：补间拉回常规机位缩放（位置不动）；渲染层在补间结束时经 finished 信号恢复，
## 避免小缩放下的细节层闪回
func _exit_overview() -> void:
	if not _overview or camera == null:
		return
	_kill_overview_tween()
	# 回家缩放若低于常规态动态下限（窗口拉大后）抬回，避免补间中途被 _process 硬掐断
	var home_zoom := _battle_home_zoom.max(Vector2(_zoom_floor(false), _zoom_floor(false)))
	_overview_tween = create_tween()
	_overview_tween.tween_method(
		func(z: Vector2) -> void: camera.zoom = z,
		camera.zoom, home_zoom, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_overview_tween.finished.connect(_set_overview.bind(false), CONNECT_ONE_SHOT)


## 俯瞰中点单位：镜头补间到该单位、立即恢复战场渲染（选择意图明确，不等补间结束）
func _exit_overview_to_unit(u: Unit) -> void:
	if camera == null or u == null or not is_instance_valid(u):
		return
	_kill_overview_tween()
	_kill_focus_tween()
	_set_overview(false)
	# 回家缩放若低于常规态动态下限（窗口拉大后）抬回，避免补间中途被 _process 硬掐断
	var home_zoom := _battle_home_zoom.max(Vector2(_zoom_floor(false), _zoom_floor(false)))
	_focus_tween = create_tween().set_parallel().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_focus_tween.tween_property(camera, "zoom", home_zoom, 0.35)
	# 落点钳硬边距（home_zoom 口径）+ 保持：俯瞰点单位也是明确的"看向"意图，落点不被弹回
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / home_zoom, home_zoom)
	_focus_tween.tween_property(camera, "position", u.position.clamp(hard[0], hard[1]), 0.35)
	_camera_hold = true


func _kill_overview_tween() -> void:
	if _overview_tween != null and _overview_tween.is_valid():
		_overview_tween.kill()
	_overview_tween = null


## 设置底部 UI 遮挡带高度（屏幕 px；布阵相位进/出时由 main 调 0/面板高度），
## 立即按新口径重跑一次每帧兜底（缩放兜底下限 + 硬钳制 + 软弹回），机位当场收进新边界
func set_bottom_occlusion(px: float) -> void:
	_bottom_occlusion_px = maxf(px, 0.0)
	if camera != null and board != null:
		_process(0.0)


## 相机边界（世界坐标）：视野半宽 half 决定"不露边"基准（相机中心距地图左/上缘至少 half），
## expand 为向地图外放开的余量（每轴独立，世界单位）——软边距/硬边距共用本口径；
## 视口大于地图的轴直接贴地图中心（余量救不了露边，贴中最好看）。
## 底部遮挡带生效时（occ > 0，布阵相位 = _bottom_occlusion_px；战斗相位 = 角色信息抽屉
## 升起时的生效高度 + 13px 底边距，与 _ensure_unit_visible/forecast 避让同口径）：南界不再给
## "地图外余量"，改按"地图底缘最多抬到遮挡带上缘 - 呼吸距"放开（hi.y 南移遮挡带+呼吸距）——
## 否则底栏会永久压住底部上阵位/底排单位（抽屉区 MOUSE_FILTER_STOP 点不中），且镜头一松手
## 就被软边距弹回遮挡带内（2026-11-26 布阵相机遮挡方案；2026-12-02 战斗相位抽屉同口径放开，
## 对应实报"镜头保护太近，抽屉遮挡导致底排单位无法点击"）
func _camera_edge_limits(expand: Vector2, zoom: Vector2 = Vector2.ZERO) -> Array[Vector2]:
	var z: Vector2 = zoom if zoom != Vector2.ZERO else camera.zoom
	var half := get_viewport_rect().size / (2.0 * z)
	var lo := half - expand
	var hi := Vector2(board.grid_width, board.grid_height) * float(board.cell_size) - half + expand
	var occ := _bottom_occlusion_px
	if occ <= 0.0 and hud != null and hud.info_window != null and hud.info_window.window.visible:
		occ = hud.info_window.effective_drawer_h() + 13.0  # +13 = 抽屉底边距（与避让口径一致）
	if occ > 0.0:
		hi.y = float(board.grid_height) * float(board.cell_size) - half.y \
			+ (occ + CAMERA_BOTTOM_BREATH_PX) / z.y
	if lo.x > hi.x:
		lo.x = board.grid_width * board.cell_size / 2.0
		hi.x = lo.x
	if lo.y > hi.y:
		lo.y = board.grid_height * board.cell_size / 2.0
		hi.y = lo.y
	return [lo, hi]


## 俯瞰下镜头钳制在地图边界内（余量 0：视口边缘贴齐地图边缘）
func _clamp_camera_to_map() -> void:
	if camera == null or board == null:
		return
	var lim := _camera_edge_limits(Vector2.ZERO)
	camera.position = camera.position.clamp(lim[0], lim[1])


# ---------------- 镜头边缘保护（常规态软边距弹回 + 每帧硬限制） ----------------

## 缩放保护（与边缘保护同套边距口径）：按当前地图与窗口视口算缩放下限。
## 俯瞰下限 = 全图缩略：视野最大到"整图贴合窗口"（min 口径：整图都在画面内，允许信箱留边）；
## 常规态下限 = 视野恰好不超过"地图 + 两侧硬边距"。低于下限的后果：① 画面露大虚空；
## ② 视口世界尺寸超过"地图 + 2×边距"时 _camera_edge_limits 该轴坍缩成地图中心，镜头被锁死
## 拖不动（小地图 / 大窗口在常规 zoom 区间即可触发）——本下限正好压在锁轴边界上（留 1px 余量，
## 防止浮点贴边恰好坍缩），且与拖拽允许的越界幅度同口径（硬边距而非软边距：软边距口径会在
## 典型窗口下提前顶死滚轮、进不了俯瞰阈值）
func _zoom_floor(overview: bool) -> float:
	if camera == null or board == null:
		return ZOOM_MIN
	var map_px := Vector2(board.grid_width, board.grid_height) * float(board.cell_size)
	# 有效视口 = 视口 - 底部遮挡带（布阵相位）：下限按有效视口算，玩家才能拉远到
	# "地图+边距恰好贴合遮挡带上方"；遮挡带为 0 时与旧口径完全一致
	var vp := get_viewport_rect().size - Vector2(0.0, _bottom_occlusion_px)
	if overview:
		return clampf(minf(vp.x / map_px.x, vp.y / map_px.y), ZOOM_MIN, ZOOM_MAX)
	return clampf(maxf((vp.x - 2.0 * CAMERA_EDGE_HARD_PX - 1.0) / map_px.x,
		(vp.y - 2.0 * CAMERA_EDGE_HARD_PX - 1.0) / map_px.y), ZOOM_MIN, ZOOM_MAX)


## 每帧兜底：① 缩放低于当前模式的下限直接抬回（窗口被拉大 / 旧存档值 / 补间回拉的
## _battle_home_zoom 低于新下限——低于下限必露虚空且可能锁轴，见 _zoom_floor）；
## ② 硬限制无条件钳死（任何改动路径——拖拽/聚焦推镜/缩放——都不可逾越）；
## ③ 非拖拽且无镜头补间进行中时，越出软边界自动弹回软边界内（松手/滚轮缩放后生效）。
## 俯瞰态由平移事件严格锁边（余量 0 比软边界更紧），位置兜底下此处恒为无操作
func _process(delta: float) -> void:
	if camera == null or board == null:
		return
	_update_camera_shake(delta)  # 震屏逐帧衰减（打击感；真实时间——顿帧期相机照震、短促收掉）
	_update_kill_cam(delta)  # kill cam 相位机（真实时间——顿帧期镜头照常推近/拉回）
	_refresh_action_slot()  # 行动槽四态（结束回合/待机/取消/留空）每帧去重刷新，先于俯瞰 return
	# ① 缩放保护：低于当前模式的动态下限直接抬回（窗口拉大/旧值/补间回拉，见 _zoom_floor）；
	# 抬回可能跨过俯瞰迟滞阈值，渲染态同步切换
	var floor_z := _zoom_floor(_overview)
	if camera.zoom.x < floor_z or camera.zoom.y < floor_z:
		camera.zoom = camera.zoom.max(Vector2(floor_z, floor_z))
		_update_overview_by_zoom(camera.zoom.x)
	if _overview:
		# ② 俯瞰：严格锁边（余量 0，与平移事件同一口径），任何路径（M 键补间/窗口变化/
		# 模式切换残留）都收回地图内；不做软边距弹回（严格钳制已更强）
		_clamp_camera_to_map()
		return
	# ③ 硬限制无条件钳死（任何改动路径——拖拽/聚焦推镜/缩放——都不可逾越）
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / camera.zoom)
	camera.position = camera.position.clamp(hard[0], hard[1])
	if panning or _camera_tween_running() or _camera_hold:
		return
	# ④ 软边距弹回（松手/缩放后生效）：逐轴处理——软区间在某轴坍缩（整轴都在软边距
	# 外，典型是整图已可见）时不弹该轴，不把用户停的机位硬掰回中线
	var soft := _camera_edge_limits(Vector2(CAMERA_EDGE_SOFT_PX, CAMERA_EDGE_SOFT_PX) / camera.zoom)
	var target := camera.position
	if soft[0].x < soft[1].x:
		target.x = clampf(target.x, soft[0].x, soft[1].x)
	if soft[0].y < soft[1].y:
		target.y = clampf(target.y, soft[0].y, soft[1].y)
	if target != camera.position:
		_spring_back_camera_edge(target)


func _camera_tween_running() -> bool:
	return (_focus_tween != null and _focus_tween.is_valid() and _focus_tween.is_running()) \
		or (_overview_tween != null and _overview_tween.is_valid() and _overview_tween.is_running()) \
		or (_edge_tween != null and _edge_tween.is_valid() and _edge_tween.is_running())


## 弹回软边界：镜头从地图外余量区滑回（手动拖拽/缩放随时接管打断）
func _spring_back_camera_edge(target: Vector2) -> void:
	_kill_edge_tween()
	_edge_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_edge_tween.tween_property(camera, "position", target, CAMERA_EDGE_SPRING_T)


func _kill_edge_tween() -> void:
	if _edge_tween != null and _edge_tween.is_valid():
		_edge_tween.kill()
	_edge_tween = null


func _setup_camera() -> void:
	camera = Camera2D.new()
	camera.position = Vector2(12 * 64 / 2.0, 10 * 64 / 2.0)
	add_child(camera)
	camera.make_current()
	# 初始视野约 12×7 格（格 64px）：按实际视口换算缩放，并收在 ZOOM_MIN~ZOOM_MAX 限制内
	camera.zoom = _fit_zoom_to_viewport()
	_battle_home_zoom = camera.zoom  # 常规战斗机位：M 键/拉远返回的目标缩放
	_camera_hold = false  # 新机位重建：预告落点保持不跨局残留
	# 全屏/最大化/拖窗沿时视口尺寸变化：重标定视野缩放，游戏画面跟随窗口（2026-11-15）
	var win := get_window()
	if not win.size_changed.is_connected(_on_viewport_size_changed):
		win.size_changed.connect(_on_viewport_size_changed)


## 按当前视口换算目标视野（约 12×7 格，格 64px），收在 ZOOM_MIN~ZOOM_MAX 内
func _fit_zoom_to_viewport() -> Vector2:
	var vp := get_viewport_rect().size
	return Vector2(vp.x / (12.0 * 64.0), vp.y / (7.0 * 64.0)) \
		.clamp(Vector2(ZOOM_MIN, ZOOM_MIN), Vector2(ZOOM_MAX, ZOOM_MAX))


## 初始视角应用：关卡 camera {cx, cy}（格子坐标）→ 世界像素中心；无配置/非法 = 不动
##（_setup_camera 的默认居中兜底）。坐标越界时交给 _clamp_camera_to_map 收进地图边缘
func apply_level_camera(data: Dictionary) -> void:
	var cam: Variant = data.get("camera")
	if typeof(cam) != TYPE_DICTIONARY or camera == null:
		return
	var cx := int(cam.get("cx", -1))
	var cy := int(cam.get("cy", -1))
	if cx < 0 or cy < 0:
		return
	var cs := int(data.get("cell_size", 64))
	camera.position = Vector2(cx * cs + cs / 2.0, cy * cs + cs / 2.0)
	_clamp_camera_to_map()
	var vp := get_viewport_rect().size
	return Vector2(vp.x / (12.0 * 64.0), vp.y / (7.0 * 64.0)) \
		.clamp(Vector2(ZOOM_MIN, ZOOM_MIN), Vector2(ZOOM_MAX, ZOOM_MAX))


## 窗口尺寸变化（全屏/最大化/拖窗沿）：按新视口重标定缩放，画面跟随窗口。
## 常规态保持"当前缩放 ÷ 机位缩放"的相对比例（用户手动推近/拉远不丢）；
## 俯瞰态重贴全图（M 键全图缩略机位随窗口变化）；Camera2D 锚点即屏幕中心，
## 镜头位置不动则中心世界点天然保持居中，切换瞬间无跳变
func _on_viewport_size_changed() -> void:
	if camera == null:
		return
	if _overview and board != null:
		_kill_overview_tween()
		var map_size := Vector2(board.grid_width, board.grid_height) * float(board.cell_size)
		var vp_now := get_viewport_rect().size - Vector2(0.0, _bottom_occlusion_px)
		var z := minf(vp_now.x / map_size.x, vp_now.y / map_size.y)
		camera.zoom = Vector2(z, z)
		_battle_home_zoom = _fit_zoom_to_viewport()  # 退出俯瞰要拉回的新机位
		return
	var ratio := camera.zoom.x / _battle_home_zoom.x
	_battle_home_zoom = _fit_zoom_to_viewport()
	# 动态缩放下限兜边（铺满地图+硬边距）：下限以下露虚空且可能锁轴，见 _zoom_floor
	var floor_z := _zoom_floor(false)
	_battle_home_zoom = _battle_home_zoom.max(Vector2(floor_z, floor_z))
	camera.zoom = (_battle_home_zoom * ratio) \
		.clamp(Vector2(floor_z, floor_z), Vector2(ZOOM_MAX, ZOOM_MAX))
	_update_overview_by_zoom(camera.zoom.x)  # 重标定后可能跨过俯瞰渲染阈值
	_clamp_camera_to_map()


## 打断避让平移补间（手动拖拽/缩放接管镜头时调用；对已结束的补间 kill 无副作用）
func _kill_focus_tween() -> void:
	if _focus_tween != null:
		_focus_tween.kill()
		_focus_tween = null


## 布阵相位自动取景（2026-11-26 遮挡带方案）：把所有上阵槽位（自由+强制）的包围盒居中进
## "视口 - 底部遮挡带"的有效视口（四周各留 160px 安全区）；包围盒放不进当前视野时并行拉远
## 到能放下的缩放（不低于动态缩放下限）。落点按目标缩放口径钳硬边距（南界已是遮挡带口径，
## 底部槽位因此完整停在面板上方）并做保持——不被软边距弹回拖走；时长口径同 _focus_camera_on_pos
func _frame_deploy_slots(slots: Array) -> void:
	if camera == null or board == null or slots.is_empty():
		return
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for s: Variant in slots:
		if typeof(s) != TYPE_DICTIONARY:
			continue
		var c: Vector2 = board.grid_to_world(Vector2i(int(s.get("x", -1)), int(s.get("y", -1))))
		lo = lo.min(c)
		hi = hi.max(c)
	if lo.x > hi.x:
		return
	var center := (lo + hi) * 0.5
	var vp_eff := get_viewport_rect().size - Vector2(0.0, _bottom_occlusion_px)
	var margin := 160.0
	var need := (hi - lo) + Vector2(margin, margin) * 2.0
	var fit_z := minf(vp_eff.x / maxf(need.x, 1.0), vp_eff.y / maxf(need.y, 1.0))
	var target_zoom := camera.zoom.x
	if fit_z < target_zoom:
		target_zoom = clampf(fit_z, _zoom_floor(false), ZOOM_MAX)
	var hard := _camera_edge_limits(
		Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / target_zoom,
		Vector2(target_zoom, target_zoom))
	var target := center.clamp(hard[0], hard[1])
	var duration := clampf((target - camera.position).length() / 2000.0, 0.2, 0.45)
	_kill_focus_tween()
	_camera_hold = true  # 取景落点保持：补间结束后不被软边距弹回 undo（手动拖拽/缩放解除）
	var tw := create_tween().set_parallel(true) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if target_zoom < camera.zoom.x - 0.001:
		tw.tween_property(camera, "zoom", Vector2(target_zoom, target_zoom), duration)
	tw.tween_property(camera, "position", target, duration)
	_focus_tween = tw


## 选中避让（2026-11-01 评审方案，同日二次修订）：单位"视觉下缘"（不是锚点）压住底部抽屉上缘时，
## 镜头按最小必要距离垂直平移，把单位抬到抽屉上方——不强制居中；抽屉上方可见区域的单位完全不动。
## 两个关键点：
## ① 遮挡判定的对象 = 视觉下缘：Sprite2D 以锚点（格中心）居中，身体+脚下血条组向锚点下方延伸约半格
##    （世界 48px），只判锚点会漏掉"锚点在抽屉上方、下半身已被压"的情形（选中态抽屉已升起时常见）。
## ② 抽屉高度取生效高度：2026-11-02 抽屉定版 DRAWER_H=519.4（CharacterInfoWindow；无缩放口径），
##    2026-11-14 起支持整体尺度方案（F6 切换，100%/80%/60%），升起时按
##    info_window.effective_drawer_h() + 13px 底边距避让，未升起只留 DRAWER_BLOCK_H 兜底下限。
## 坐标口径与抽屉/预估面板同一公式（世界→屏幕：单位相对相机的偏移 × 缩放 + 视口半宽）；
## 总抬升 = 压线深度 + 16px 呼吸距，刚好压线时偏移约半格。0.2s QUAD 补间。
## 返回 true = 启动了平移（调用方据此决定是否等待再定位浮层，避免定位落在滑行途中）
func _ensure_unit_visible(u: Unit) -> bool:
	if camera == null or u == null or not is_instance_valid(u):
		return false
	var vp := get_viewport_rect().size
	var screen_pos := (u.position - camera.position) * camera.zoom + vp / 2.0
	# 抽屉升起时按其生效高度避让（effective_drawer_h 含尺度缩放 + 底边距 13），否则只留兜底下限
	var drawer_h := DRAWER_BLOCK_H
	if hud != null and hud.info_window != null and hud.info_window.window.visible:
		drawer_h = maxf(drawer_h, hud.info_window.effective_drawer_h() + 13.0)
	var block_top := vp.y - drawer_h  # 安全带上缘（屏幕坐标，y 向下）
	# 视觉下缘 = 锚点 + 锚点下方延伸（世界 48px：半格贴图 + 脚下血条组）× zoom；压住上缘才算被遮挡
	var below := 48.0 * camera.zoom.y
	if screen_pos.y + below <= block_top:
		return false  # 整个单位（含下半身）都在抽屉上方，不动镜头
	var delta := (screen_pos.y + below - block_top) + 27.0  # 抬出抽屉 + 呼吸距（原 16px ×5/3）
	var target := camera.position + Vector2(0, delta / camera.zoom.y)
	_kill_focus_tween()
	_camera_hold = true  # 避让落点同属"演出构图"：补间结束后不被软边距弹回 undo
	_focus_tween = create_tween()
	_focus_tween.tween_property(camera, "position", target, 0.2) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	return true


## 敌方回合镜头跟随（2026-11-01）：每个敌人行动前把镜头平移到该敌人（屏幕居中），
## 已在视野安全区内的敌人不动镜头（相邻敌人连动不晃屏）。敌人常在屏幕外，不适用最小避让，直接居中。
## 平移时长按距离伸缩（0.2~0.45s），跨屏长移动不瞬移、近距短平移不拖沓。
## 等待用同长定时器而非 tween.finished：补间可被滚轮/拖拽 kill，killed 补间不发 finished 会挂死协程
func focus_camera_on(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	var duration := _focus_camera_on_pos(u.position)
	if duration > 0.0:
		await get_tree().create_timer(duration + 0.01).timeout


## 出手时交战对聚焦（2026-12-05 实报修复：敌方在镜头外攻击，顿帧+震屏落地时画面里没有对应事件，
## 看起来像屏幕莫名震动——聚焦时刻从"行动前"补到"伤害落地前"）：任一方在视野安全区
## （margin 160px）外即平移到双方世界坐标中点（钳硬边距），双方都在屏内则 no-op（贴身交战不晃屏）。
## 口径与 focus_camera_on 同套：时长按距离伸缩 0.2~0.45s、_camera_hold 落点保持（补间结束软边距
## 弹回不拖走）、定时器而非 tween.finished 等待（补间被滚轮/拖拽 kill 不挂死协程）、kill cam
## 演出中让行不抢镜。只平移不变焦——战斗取景不打断当前缩放口径
func focus_camera_on_pair(a: Unit, b: Unit) -> void:
	if camera == null or _kill_cam_phase != 0:
		return  # kill cam 演出中让行（与 _focus_camera_on_pos 同一守卫口径）
	if a == null or not is_instance_valid(a) or b == null or not is_instance_valid(b):
		return
	var vp := get_viewport_rect().size
	var margin := 160.0  # 视野安全区边距：与 focus_camera_on 同口径
	var rect := Rect2(Vector2(margin, margin), vp - Vector2(margin, margin) * 2.0)
	var sa := (a.position - camera.position) * camera.zoom + vp / 2.0
	var sb := (b.position - camera.position) * camera.zoom + vp / 2.0
	if rect.has_point(sa) and rect.has_point(sb):
		return
	var world_mid := (a.position + b.position) * 0.5
	var screen_mid := (world_mid - camera.position) * camera.zoom + vp / 2.0
	var target := camera.position + (screen_mid - vp / 2.0) / camera.zoom
	# 目标先钳到硬边距内（与 _focus_camera_on_pos 同一口径）：贴地图边缘的交战对居中请求
	# 会让原始落点越界，不钳制则补间全程顶硬限制抖动
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / camera.zoom)
	target = target.clamp(hard[0], hard[1])
	var duration := clampf((target - camera.position).length() / 2000.0, 0.2, 0.45)
	_kill_focus_tween()
	_camera_hold = true  # 聚焦落点保持：补间结束后软边距弹回不拖走镜头（手动拖拽/缩放解除）
	_focus_tween = create_tween()
	_focus_tween.tween_property(camera, "position", target, duration) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await get_tree().create_timer(duration + 0.01).timeout


## 镜头看向指定世界坐标（2026-11-09 交互改版：范围技释放推镜等共用的位置版；
## 单体锁定的"转向目标"已于 2026-12-01 移除——双击攻击口径，锁定/确认全程镜头零位移）：
## 与 focus_camera_on 同一套安全区（margin 160px 内不动）与时长伸缩（0.2~0.45s）口径；
## force = true 时跳过安全区（历史口径：撤锁回拉施法者；2026-12-01 起生产路径不再使用，
## 仅余事件/演出聚焦等显式聚焦入口按需调用）；
## 返回补间时长（0.0 = 未启动）。调用方决定等待（focus_camera_on）还是 fire-and-forget
func _focus_camera_on_pos(world: Vector2, force := false) -> float:
	if camera == null:
		return 0.0
	if _kill_cam_phase != 0:
		return 0.0  # kill cam 演出中：敌方回合跟随/事件聚焦让行，不跟击杀聚焦抢镜头（调用方同 0 时长出口）
	var vp := get_viewport_rect().size
	var screen_pos := (world - camera.position) * camera.zoom + vp / 2.0
	var margin := 160.0  # 视野安全区边距：与 focus_camera_on 同口径
	var rect := Rect2(Vector2(margin, margin), vp - Vector2(margin, margin) * 2.0)
	if not force and rect.has_point(screen_pos):
		return 0.0
	var target := camera.position + (screen_pos - vp / 2.0) / camera.zoom
	# 目标先钳到硬边距内（与 _process ③同一口径）：地图边缘的目标居中请求会让原始落点越界，
	# 不钳制则补间全程顶硬限制抖动、停在钳制位置；钳制后落点 = 允许的最近机位（顶边贴齐）
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / camera.zoom)
	target = target.clamp(hard[0], hard[1])
	var duration := clampf((target - camera.position).length() / 2000.0, 0.2, 0.45)
	_kill_focus_tween()
	_camera_hold = true  # 预告/聚焦落点保持：补间结束后软边距弹回不拖走镜头（见 _process ④）
	_focus_tween = create_tween()
	_focus_tween.tween_property(camera, "position", target, duration) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	return duration


# 确认释放推镜（2026-11-09 交互改版；2026-12-01 起生产点击分派不再调用——click1 锁定/click2 确认
# 全程镜头零位移，双击攻击第二击不再被滑动的目标晃空；机械本体保留，供护卫改向分支与回归测试驱动）：
# 推镜 = 变焦 1.18× 且目标点屏幕位置保持不动（推近感），演出结束后 _camera_push_release 还原推入前的
# 位置/缩放；手动拖拽/缩放随时接管（_kill_focus_tween），推入被杀死时 release 以当前位置为基准还原，不突变
var _push_baseline: Dictionary = {}
# 推镜变焦比/上限（2026-12-03 参数化）：推入与改向共用——缺省 1.18×钳 ZOOM_MAX（原硬编码行为）；
# kill cam 击杀聚焦改走真实时间相位机（_update_kill_cam），不经本机械。release 只还原基线机位，
# 与倍率/上限无关
var _push_zoom_mul := 1.18
var _push_zoom_cap := ZOOM_MAX

# ---------------- 打击感（顿帧 + 震屏 + 击杀聚焦，2026-12-03） ----------------
# 顿帧：命中瞬间 Engine.time_scale 压到 HIT_STOP_SCALE，全局（单位/飘字/补间/结算协程等待）冻结
# 数帧后恢复——受击白闪定格在最高亮度、倾倒动作停在半空，"打到肉里"的重量感主来源。
# 恢复计时器走 ignore_time_scale 真实时间，不受自身冻结影响；多段命中（连击/AoE）取最长不叠加
const HIT_STOP_SCALE := 0.05    # 冻结期时间倍率（≈停滞；留 5% 兜底，避免遗漏的非真实时间计时器完全死锁）
const HIT_STOP_T := 0.06        # 普通命中表观冻结时长（真实秒，约 4 帧@60fps）
# 击杀顿帧两段式（kill cam 批次）：全冻结 0.22s → 0.25× 慢动作尾巴 0.12s——比单一长顿帧更"死"，
# 又以慢速收尾回 1.0，粘滞而不 lag；总表观 0.34s
const HIT_STOP_KILL_T := 0.22       # 击杀档全冻结时长（真实秒）
const HIT_STOP_SLOW_SCALE := 0.25   # 击杀档慢动作尾巴倍率
const HIT_STOP_KILL_SLOW_T := 0.12  # 击杀档慢动作尾巴时长（真实秒）
# 击杀聚焦（kill cam，2026-12-03 四拍批次）：真实时间驱动的小状态机（_update_kill_cam）——
# 相机是观察者不属于世界，顿帧冻结世界时镜头照常推近，"顿帧快速拉近"的体感正来源于此。
# 相位：① 打击剧烈震屏 → ② 顿帧中推入（世界全冻、镜头照走）→ ③ 停顿目送（尸体倒下淡出在镜头里
# 演完）→ ④ 缓慢拉回 + 少量收尾震屏。tween 推镜机械保留给护卫/测试，与本通道互不干扰。
# 变焦独立上限的原因：常规战斗缩放 ≈2.41（"约 12×7 格"视口适配）几乎贴 ZOOM_MAX=2.5——
# 钳在上限内只剩 +3.7% 不可感知（2026-12-03 实报"看着像没推镜"根因）
const KILL_CAM_ZOOM := 1.32      # 击杀变焦比（常规机位下 ≈2.41→3.18，+32% 肉眼 unmistakable）
const KILL_CAM_ZOOM_MAX := 3.3   # 击杀变焦独立上限（高于 ZOOM_MAX）
const KILL_CAM_PUSH_DUR := 0.18  # ② 推入时长（真实秒）
const KILL_CAM_HOLD_T := 0.50    # ③ 停顿（死者画面中心）
const KILL_CAM_BACK_DUR := 0.50  # ④ 缓慢拉回（EASE_IN_OUT；起步瞬间触发收尾震屏）
const KILL_CAM_SHAKE_AMP := 2.5  # 收尾震屏幅度（"句号"级，远轻于打击震屏）
const KILL_CAM_SHAKE_T := 0.15   # 收尾震屏时长
# 震屏：随机方向偏移 × 线性衰减振幅，逐帧写 camera.offset——offset 独立于 position/zoom，
# 与拖拽/推镜/软边距系统零耦合。**真实时间衰减**（delta/time_scale 还原）——顿帧期世界全冻、
# 相机照震且短促收掉：打击震屏不 bleeding 进 kill cam 推镜（2026-12-03 四拍批次修正）
const SHAKE_AMP := 4.0          # 普通命中幅度（世界 px）
const SHAKE_T := 0.15           # 普通命中震屏时长
const SHAKE_KILL_AMP := 10.0    # 击杀打击震屏幅度（四拍之①"剧烈"，全反馈最强一击）
const SHAKE_KILL_T := 0.25      # 击杀打击震屏时长（短促，推入完成前收干净）
var _hit_stop_active := false   # 顿帧进行中（期间新请求只登记 pending 取最长）
var _hit_stop_pending := 0.0    # 冻结期内新来的更长请求，恢复瞬间接续
var _hit_stop_pending_slow := false  # 接续请求是否带慢动作尾巴（任一请求带即带）
# kill cam 状态机（相位：0=空闲 1=推入 2=停顿 3=拉回；步进走真实时间，不受顿帧影响）
var _kill_cam_phase := 0
var _kill_cam_t := 0.0
var _kill_cam_base := {"pos": Vector2.ZERO, "zoom": Vector2.ONE}  # 推入前机位（拉回终点）
var _kill_cam_from := {"pos": Vector2.ZERO, "zoom": Vector2.ONE}  # 本相位起点
var _kill_cam_to := {"pos": Vector2.ZERO, "zoom": Vector2.ONE}    # 本相位终点
var _shake_amp := 0.0           # 当前震屏幅度上限
var _shake_time := 0.0          # 震屏剩余时长（<=0 即停，offset 归零）
var _shake_duration := 0.0      # 本段震屏总时长（衰减比 = 剩余/总时长）


## 推镜：镜头移向目标（看到目标受击/特效）。zoom_mul 缺省 1.18、zoom_cap 缺省 ZOOM_MAX、
## dur 缺省 0.22（原硬编码值；2026-12-03 参数化）。生产驱动方（2026-12-05 起）= 普攻出手聚焦
## （_do_attack 推交战中点，敌我同口径；点击分派仍不推入——双击锁定/确认全程镜头零位移）；
## 护卫演出改向与测试机械亦走本函数。击杀聚焦走 kill cam 相位机 _update_kill_cam（真实时间，
## 不经本 tween；推镜进行中击杀由 _kill_focus 并基线接管）。倍率与上限记入
## _push_zoom_mul/_push_zoom_cap 供改向复用（release 只还原基线机位，与倍率/上限无关）
func _camera_push_toward(world: Vector2, zoom_mul := 1.18, zoom_cap := ZOOM_MAX, dur := 0.22) -> void:
	if camera == null:
		return
	_kill_focus_tween()
	_push_baseline = {"pos": camera.position, "zoom": camera.zoom}
	_push_zoom_mul = zoom_mul
	_push_zoom_cap = zoom_cap
	var vp := get_viewport_rect().size
	var hi := Vector2(zoom_cap, zoom_cap)
	var target_zoom := (camera.zoom * zoom_mul).clamp(Vector2(ZOOM_MIN, ZOOM_MIN), hi)
	var screen := (world - camera.position) * camera.zoom + vp / 2.0
	var target_pos := world - (screen - vp / 2.0) / target_zoom  # 锚定目标点：变焦时其屏幕位置不变
	# 推镜落点按目标缩放口径钳硬边距（变焦收紧边界，钳制口径必须同步收紧，否则末帧顶墙）
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / target_zoom, target_zoom)
	target_pos = target_pos.clamp(hard[0], hard[1])
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(camera, "zoom", target_zoom, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(camera, "position", target_pos, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_focus_tween = tw


## 护卫演出开场镜头（guard_perform_started 信号处理）：
## 攻击推镜进行中（生产点击分派自 2026-12-01 起不再推入，此分支由保留的推镜机械/测试驱动）——不杀
## 推镜，改向护卫突进落点（实际承伤/飘字位），推入基线保留原值，演出结束 _camera_push_release 照常
## 回推入前机位；无推镜（玩家普攻/敌方回合 AI 普攻走 focus_camera_on 跟随镜头）——轻推到落点，视野安全区内不动（不晃屏）
func _on_guard_perform_started(guard: Unit, focus_pos: Vector2) -> void:
	if camera == null or not is_instance_valid(guard):
		return
	if not _push_baseline.is_empty():
		_camera_push_retarget(focus_pos)
	else:
		_focus_camera_on_pos(focus_pos)


## 推镜改向：推入进行中换目标（护卫触发时实际承伤的是护卫 / 连锁击杀改向新死者），
## 0.22s 与原推镜同规格；缩放目标按推入基线 zoom × _push_zoom_mul 算（不叠加两次变焦），
## 基线不重建——release 仍还原到推入前机位
func _camera_push_retarget(world: Vector2) -> void:
	if camera == null or _push_baseline.is_empty():
		return
	_kill_focus_tween()
	var vp := get_viewport_rect().size
	var base_zoom: Vector2 = _push_baseline["zoom"]
	var hi := Vector2(_push_zoom_cap, _push_zoom_cap)
	var target_zoom := (base_zoom * _push_zoom_mul).clamp(Vector2(ZOOM_MIN, ZOOM_MIN), hi)
	var screen := (world - camera.position) * camera.zoom + vp / 2.0
	var target_pos := world - (screen - vp / 2.0) / target_zoom  # 锚定目标点：变焦时其屏幕位置不变
	# 同 _camera_push_toward：落点按目标缩放口径钳硬边距
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / target_zoom, target_zoom)
	target_pos = target_pos.clamp(hard[0], hard[1])
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(camera, "zoom", target_zoom, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(camera, "position", target_pos, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_focus_tween = tw


## 推镜还原：回到推入前的位置/缩放（0.3s 缓出）。手动拖拽/缩放随时接管（_kill_focus_tween），
## 推入 tween 被杀时 release 以当前位置为基准平滑拉回，不突变。
## kill cam（击杀聚焦）不经过本函数——它自管生命周期（_update_kill_cam 相位机），互不干扰
func _camera_push_release() -> void:
	if camera == null or _push_baseline.is_empty():
		return
	var home_pos: Vector2 = _push_baseline["pos"]
	var home_zoom: Vector2 = _push_baseline["zoom"]
	_push_baseline = {}
	_kill_focus_tween()
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(camera, "position", home_pos, 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(camera, "zoom", home_zoom, 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_focus_tween = tw


# ---------------- 打击感（顿帧 + 震屏，2026-12-03） ----------------

## 结算链 impact_landed 接线：单次击打伤害落地 → 顿帧 + 震屏（击杀档强化 + 推镜聚焦死者）。
## 分档：击杀档（全冻结→慢动作尾巴 + 猛震屏 + kill cam 推近）vs 普通档；反击命中同样触发。
## 顿帧/震屏各自内部合并取最强，连击/AoE 多段命中同帧到达不叠加
func _on_impact_landed(target: Unit, is_kill: bool) -> void:
	if is_kill:
		_hit_stop(HIT_STOP_KILL_T, true)  # 两段式：全冻结 + 慢动作尾巴
		_camera_shake(SHAKE_KILL_AMP, SHAKE_KILL_T)
		_kill_focus(target)
	else:
		_hit_stop(HIT_STOP_T)
		_camera_shake(SHAKE_AMP, SHAKE_T)


## 顿帧：把全局时间压到 HIT_STOP_SCALE，duration 为"表观冻结时长"（真实秒）。
## slow_tail=true（击杀档）：全冻结结束后接 0.25× 慢动作尾巴再回 1.0——粘滞收尾。
## 进行中再发起：登记 _hit_stop_pending 取最长（slow 标记任一请求带即带），恢复瞬间接续。
## 恢复计时器 ignore_time_scale=true，走真实时间，不受自身冻结/慢放影响
func _hit_stop(duration: float, slow_tail := false) -> void:
	Engine.time_scale = HIT_STOP_SCALE
	if _hit_stop_active:
		if duration > _hit_stop_pending:
			_hit_stop_pending = duration
		_hit_stop_pending_slow = _hit_stop_pending_slow or slow_tail
		return
	_hit_stop_active = true
	_hit_stop_pending = 0.0
	_hit_stop_pending_slow = false
	_hit_stop_restore(duration, slow_tail)


## 顿帧恢复协程：真实时间到点 → 有接续请求则接力（回全冻结），否则慢尾巴（击杀档）→
## 慢尾巴到点/期间都可能来新请求，收尾前再查一次 pending。
## 协程随节点存活自动作废，场景重建（_build_world 防御性复位）与 _exit_tree 双保险不残留冻结
func _hit_stop_restore(duration: float, slow_tail: bool) -> void:
	await get_tree().create_timer(duration, true, false, true).timeout
	if _hit_stop_pending > 0.0:
		_hit_stop_restore(_hit_stop_pending, _hit_stop_pending_slow)
		_hit_stop_pending = 0.0
		_hit_stop_pending_slow = false
		return
	if slow_tail:
		Engine.time_scale = HIT_STOP_SLOW_SCALE
		await get_tree().create_timer(HIT_STOP_KILL_SLOW_T, true, false, true).timeout
		if _hit_stop_pending > 0.0:  # 慢尾巴期间来的新冻结：回全冻结接续
			Engine.time_scale = HIT_STOP_SCALE
			_hit_stop_restore(_hit_stop_pending, _hit_stop_pending_slow)
			_hit_stop_pending = 0.0
			_hit_stop_pending_slow = false
			return
	Engine.time_scale = 1.0
	_hit_stop_active = false


## 击杀聚焦（kill cam）启动/改向：推入相位指向正阵亡单位（真实时间 0.18s，顿帧期间照走）。
## 同帧多处击杀（AoE）：冻结期内（_hit_stop_active）的后续击杀不抢镜——仅延长顿帧，避免镜头
## 在几具尸体间甩；连锁击杀（追击/反击，顿帧已结束）重算落点重推（基线不变，仍还原最初机位）；
## tween 推镜进行中（护卫演出/测试机械）时不抢镜
func _kill_focus(target: Unit) -> void:
	if camera == null or not is_instance_valid(target):
		return
	var adopted := false
	if not _push_baseline.is_empty():
		# 出手推镜进行中落地击杀（2026-12-05 普攻推镜回归生产）：推镜并入 kill cam——基线取推入前
		# 机位（kill cam 收尾还原它 = 推镜 release 的效果），推镜本体让位清空，避免推镜 tween 与
		# 相位机双写相机；连锁击杀（phase != 0）基线保持首杀 adopted 值，不重设
		_kill_cam_base = {"pos": _push_baseline["pos"], "zoom": _push_baseline["zoom"]}
		_push_baseline = {}
		_kill_focus_tween()
		adopted = true
	if _kill_cam_phase != 0:
		if _hit_stop_active:
			return  # 同帧 AoE 多杀：只首杀抢镜
		_kill_cam_from = {"pos": camera.position, "zoom": camera.zoom}
		_kill_cam_to = _kill_cam_anchor(target.position)
		_kill_cam_phase = 1
		_kill_cam_t = 0.0
		return
	_kill_focus_tween()
	_camera_hold = true  # kill cam 期间软边距弹回不拖走镜头（结束/接管时解除，见 _update/_kill）
	if not adopted:
		_kill_cam_base = {"pos": camera.position, "zoom": camera.zoom}
	_kill_cam_from = {"pos": camera.position, "zoom": camera.zoom}
	_kill_cam_to = _kill_cam_anchor(target.position)
	_kill_cam_phase = 1
	_kill_cam_t = 0.0


## kill cam 落点解算：变焦 KILL_CAM_ZOOM（钳独立上限，乘基线机位 zoom——连锁击杀改向时
## 维持与首杀同一变焦档位，不从已推近的当前 zoom 再叠乘）+ 锚定目标点屏幕位置不变 +
## 按目标缩放口径钳硬边距（与 _camera_push_toward 同一套几何）
func _kill_cam_anchor(world: Vector2) -> Dictionary:
	var vp := get_viewport_rect().size
	var hi := Vector2(KILL_CAM_ZOOM_MAX, KILL_CAM_ZOOM_MAX)
	var target_zoom := ((_kill_cam_base["zoom"] as Vector2) * KILL_CAM_ZOOM) \
		.clamp(Vector2(ZOOM_MIN, ZOOM_MIN), hi)
	var screen := (world - camera.position) * camera.zoom + vp / 2.0
	var target_pos := world - (screen - vp / 2.0) / target_zoom
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / target_zoom, target_zoom)
	return {"pos": target_pos.clamp(hard[0], hard[1]), "zoom": target_zoom}


## kill cam 相位机逐帧推进（真实时间步进——顿帧冻结世界时镜头照常运动）：
## 推入（EASE_OUT 急停到死者脸上）→ 停顿（死亡动画演完）→ 缓慢拉回（EASE_IN_OUT，起步瞬间
## 收尾震屏）→ 精确归位基线、解除保持。用户接管（_kill_kill_cam）后本机空闲，不再写相机
func _update_kill_cam(delta: float) -> void:
	if camera == null or _kill_cam_phase == 0:
		return
	var ud := delta / maxf(Engine.time_scale, 0.01)  # 还原真实帧时长（time_scale 地板 0.05，不会除零）
	_kill_cam_t += ud
	match _kill_cam_phase:
		1:  # 推入
			var k := clampf(_kill_cam_t / KILL_CAM_PUSH_DUR, 0.0, 1.0)
			var e := 1.0 - (1.0 - k) * (1.0 - k)  # TRANS_QUAD EASE_OUT
			camera.position = (_kill_cam_from["pos"] as Vector2).lerp(_kill_cam_to["pos"], e)
			camera.zoom = (_kill_cam_from["zoom"] as Vector2).lerp(_kill_cam_to["zoom"], e)
			if _kill_cam_t >= KILL_CAM_PUSH_DUR:
				_kill_cam_phase = 2
				_kill_cam_t = 0.0
		2:  # 停顿：尸体倒下淡出全程在镜头里
			if _kill_cam_t >= KILL_CAM_HOLD_T:
				_kill_cam_from = {"pos": camera.position, "zoom": camera.zoom}
				_kill_cam_to = _kill_cam_base
				_kill_cam_phase = 3
				_kill_cam_t = 0.0
				_camera_shake(KILL_CAM_SHAKE_AMP, KILL_CAM_SHAKE_T)  # 收尾震屏："句号"
		3:  # 缓慢拉回（smoothstep 缓动：起步停手都柔，"缓慢"的体感来源）
			var k3 := clampf(_kill_cam_t / KILL_CAM_BACK_DUR, 0.0, 1.0)
			var e3 := k3 * k3 * (3.0 - 2.0 * k3)
			camera.position = (_kill_cam_from["pos"] as Vector2).lerp(_kill_cam_to["pos"], e3)
			camera.zoom = (_kill_cam_from["zoom"] as Vector2).lerp(_kill_cam_to["zoom"], e3)
			if _kill_cam_t >= KILL_CAM_BACK_DUR:
				camera.position = _kill_cam_base["pos"]
				camera.zoom = _kill_cam_base["zoom"]
				_kill_cam_phase = 0
				_camera_hold = false


## 用户手动接管（拖拽/滚轮）：kill cam 立即让位——相位清空、保持解除，相机停在当前位置不硬拽
func _kill_kill_cam() -> void:
	if _kill_cam_phase == 0:
		return
	_kill_cam_phase = 0
	_kill_cam_t = 0.0
	_camera_hold = false


## 发起一次震屏（单向发出不管）：幅度 px / 时长 s。
## 进行中再发起取"更强者"（幅度/时长各自 max，不叠加不重置）；走 camera.offset 不碰 position/zoom
func _camera_shake(amp: float, duration: float) -> void:
	if camera == null:
		return
	if _shake_time > 0.0:
		_shake_amp = maxf(_shake_amp, amp)
		_shake_duration = maxf(_shake_duration, duration)
		_shake_time = maxf(_shake_time, duration)
		return
	_shake_amp = amp
	_shake_duration = duration
	_shake_time = duration


## 震屏逐帧推进：随机方向单位向量 × 线性衰减振幅（剩余/总时长），写 camera.offset；
## **真实时间衰减**（delta/time_scale 还原）——顿帧期世界全冻、相机照震且按表观时长短促收掉：
## 打击震屏在 kill cam 推入完成前收干净，不 bleeding 进推镜/停顿（2026-12-03 四拍批次）；
## 结束归零（含被外部清状态的每一帧兜底），用户接管不跳变不漂移
func _update_camera_shake(delta: float) -> void:
	if camera == null:
		return
	if _shake_time <= 0.0 or _shake_duration <= 0.0:
		if camera.offset != Vector2.ZERO:
			camera.offset = Vector2.ZERO
		return
	var ud := delta / maxf(Engine.time_scale, 0.01)  # 还原真实帧时长（time_scale 地板 0.05，不会除零）
	_shake_time = maxf(0.0, _shake_time - ud)
	var k := _shake_time / _shake_duration
	camera.offset = Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * _shake_amp * k


# ---------------- 玩家交互（火纹式指令流状态机） ----------------

## 统一状态切换入口：所有状态变更必须经过这里
## 负责通用清理：离开 TARGETING 隐藏战斗预估面板、撤目标锁定、清范围血条预览
## P1：首次进入 SELECTED / TARGETING 时弹一次性图例气泡（高亮语义提示，3s 自动隐去）
## 2026-12-02 四期：行动槽（待机/取消大钮）改由 _process 每帧去重驱动，不再挂本出口
## 技能目标模式集合（瞄准态外显判定用）：进入这些模式 = 单位正处于"选择技能释放目标"态
const SKILL_TARGET_MODES: Array[String] = ["skill_dmg", "skill_any", "skill_heal", "skill_aoe",
	"skill_aoe_unit", "skill_aoe_self", "skill_aoe_self_dir"]


func _set_state(s: State) -> void:
	if state == State.TARGETING and s != State.TARGETING:
		forecast.hide()
		_locked_target = null
		_aoe_preview_clear()
	state = s
	if hud != null:
		hud.refresh_hint()  # 提示条上下文文案随状态切换（统一经此出口，调用方不换地方）
	_refresh_threat_button()  # 危险区开关只在 IDLE/SELECTED 可切（避免与指令流重绘打架）
	_refresh_undo_button()  # 悔棋使能随状态刷新（TARGETING 行动提交前后都会走这里）
	_sync_casting_indicators()  # 瞄准态外显随状态迁移同步（离开 TARGETING 自动清除）


## 技能瞄准态外显同步（2026-12-03 操作交互重构）：两端一套生命周期，本函数为唯一驱动口——
## 单位侧 = 头顶悬浮技能圆图标 + 选中框转琥珀金（Unit.set_casting_skill）；
## 抽屉侧 = 匹配技能格金色脉冲描边 + 其余主动格压暗（SkillPanel.set_casting_skill）。
## 瞄 A 点 B = 换瞄（两端同步切换）；右键返回/施法成功/待机/取消选中全部自动清除
##（状态迁移必经 _set_state；targeting_mode 原地变更的两处——_start_skill_targeting/
## _back_to_attack_targeting——末尾显式补调，见各调用点注释）
func _sync_casting_indicators() -> void:
	var aiming := state == State.TARGETING and SKILL_TARGET_MODES.has(targeting_mode)
	var tex: Texture2D = null
	var glyph := ""
	if aiming:
		var sid := str(active_skill.get("id", ""))
		var icon_value := str(active_skill.get("icon", ""))
		var raw: Texture2D = icon_db.get_configured(IconDB.CATEGORY_SKILLS,
			icon_value, sid) if icon_db != null else null
		if raw != null:
			tex = SkillPanel._circle_icon(raw, 24)   # 圆裁剪复用抽屉同款算法，与技能格图标同图呼应
		elif icon_db != null and IconDB.classify_value(icon_value) == IconDB.ValueKind.GLYPH:
			glyph = icon_value   # emoji 配置值直显（与抽屉占位圆盘同口径），徽标走字形回退
	if selected != null and is_instance_valid(selected):
		selected.set_casting_skill(aiming, tex, glyph)
	if hud != null and hud.info_window != null and hud.info_window.skill_panel != null:
		hud.info_window.skill_panel.set_casting_skill(str(active_skill.get("id", "")) if aiming else "")


## 危险区开关按钮使能：玩家回合 + 非 busy + IDLE/SELECTED（COMMAND/TARGETING 有自己的分层重绘，
## 期间切换会破坏两层语义；敌人回合禁用按钮——危险区不再随回合自动铺开，无双源竞争）
func _refresh_threat_button() -> void:
	if hud == null or hud.top_bar == null or hud.top_bar.threat_button == null:
		return
	var ok := game_manager != null and not game_manager.game_over \
		and game_manager.current == GameManager.Turn.PLAYER and not busy \
		and (state == State.IDLE or state == State.SELECTED) and not _undo_mode
	hud.top_bar.threat_button.disabled = not ok


# ---------------- 悔棋（2026-11-26，对标天地劫「逆时溯刻」，方案见 docs/悔棋系统方案.md） ----------------

## 悔棋快照拍取统一出口：守卫全在 battle_undo.capture（仅玩家回合可操作窗口生效）；
## 拍取点 = 各行动提交前 + 开局/读档/每玩家回合开始（基准帧）。
## label = 拍取点标签（回溯面板行文案，如"移动 · 甲"；空标签显示为"（基准）"由面板兜底）
func _undo_capture(label := "") -> Variant:
	if battle_undo != null:
		return battle_undo.capture(label)
	return null


## 悔棋行动段合并拍帧出口（2026-11-29 修"悔棋刷移动力"）：移动后接攻击/技能/待机/换位时跳过
## 行动拍帧（移动帧即"该行动之前"），未移动的行动照常拍帧。seg_moved_cells = 行动单位本段
## 已走格数（unit.moved_cells，回合开始/再行动清零——>0 即本段已移动过）
func _undo_capture_merged(label: String, seg_moved_cells: int) -> void:
	if battle_undo != null:
		battle_undo.capture_merged(label, seg_moved_cells)


# ---------------- 背包与装备（2026-12-07，方案见 docs/背包与装备系统方案.md） ----------------
## 战斗场景只做「读」：inventory 提供 spawn_context() 给单位生成时一次性应用装备。
## 装配/卸下统一在启动主菜单（StartScreen）完成，关卡内不提供背包面板——用户裁定 2026-12-07。


## 悔棋统一入口（顶栏「悔棋」钮 / Ctrl+Z / Ctrl+Shift+Z，同一逻辑同一控件）：进入**悔棋态**——
## 战场全屏可视（无背景面板），◀ ▶ 步进实时重建战场、可点单位查看该拍状态；确认落定 / 取消返回。
## 守卫不过（敌人回合/演出中/终局）或时间线空（无处可退）时出提示。GM 放置模式与悔棋互斥，先退放置
func _on_undo_pressed() -> void:
	if gm_panel != null:
		gm_panel.cancel_placing()
		gm_panel.cancel_killing()
	if busy or _overview or _undo_mode:
		return
	if battle_undo == null or game_manager == null:
		return
	if game_manager.game_over or game_manager.current != GameManager.Turn.PLAYER:
		return
	if not battle_undo.can_undo():
		hud.compose_hint(text_db.plain("ui.main.hint.undo_none"))
		return
	_enter_undo_mode()


## 悔棋态行动冻结/解冻（结束回合/存读使能/危险区开关/顶栏悔棋钮）——步进后须重新冻结：
## apply 内部把结束回合/存读使能当作通用出口刷新（读档语义），会顶掉悔棋态的冻结
func _undo_mode_freeze(on: bool) -> void:
	hud.end_turn_button.disabled = on
	hud.set_save_enabled(not on)
	hud.set_load_enabled(not on)
	_refresh_threat_button()  # 危险区开关悔棋态禁用（_refresh_threat_button 带 _undo_mode 条件）
	_refresh_undo_button()    # 顶栏悔棋钮悔棋态禁用（防重入）


## 进入悔棋态（2026-11-27 四期，天地劫式）：实时态先 materialize_live() 把进入时的战场实物化为
## 顶帧"当前状态"（= 取消的回退目标），历史态直接以所在帧为取消目标（不实物化、不截断历史）；
## 冻结行动交互，显底条
func _enter_undo_mode() -> void:
	if battle_undo.current_pos() == -1:
		battle_undo.materialize_live()
		_undo_entry_row = battle_undo.history_size() - 1
	else:
		_undo_entry_row = battle_undo.current_pos()
	_undo_mode = true
	_reset_interaction()
	_undo_mode_freeze(true)
	undo_panel.open()
	hud.compose_hint(text_db.plain("ui.main.hint.undo_mode"))


## 退出悔棋态：confirm = 战场停留在当前预览帧（完成悔棋，其后的历史保留可再走回）；
## 取消 = restore_to(_undo_entry_row) 回到进入悔棋态时的帧。解冻被冻结的按钮/存读
func _exit_undo_mode(confirm: bool) -> void:
	if not _undo_mode:
		return
	if not confirm:
		battle_undo.restore_to(_undo_entry_row)  # apply 内已刷回合标签等出口
	# 回收实物化「当前状态」帧：取消回进入帧 / 落定帧恰是实时态等价帧时出列——否则它永久烙进
	# 时间线（列表多一个常驻状态，且 pos 卡非 -1 令其后首次行动拍帧被跳过）；落在真实历史帧时
	# dematerialize_if_live 拒动，「当前状态」作为可 ▶ 走回的"未来"保留（设计语义不变）
	battle_undo.dematerialize_if_live()
	_reset_interaction()
	_undo_mode = false
	undo_panel.close()
	_undo_mode_freeze(false)
	hud.compose_hint(text_db.plain("ui.main.hint.undo_done" if confirm else "ui.main.hint.undo_cancel"))


## 悔棋态步进（◀ ▶ 与 ← → 同出口）：战场实时重建到目标帧——先收信息抽屉（重建后单位是新实例，
## 旧引用失效），步进后重新冻结（apply 会刷结束回合/存读使能）并刷新悔棋条位置/标签/使能。
## 不消耗悔棋次数（uses_left 只在后退结算处递减）
func _undo_mode_step(dir: int) -> void:
	if not _undo_mode or battle_undo == null:
		return
	hud.hide_info_panel()
	if dir < 0:
		battle_undo.step_back()
	else:
		battle_undo.step_forward()
	_undo_mode_freeze(true)
	undo_panel.refresh_status()


## 悔棋态点选（只看状态不行动）：点单位升起信息抽屉（白框跟随 + 镜头避让），点空地收起
func _undo_view_click(at_pos: Vector2) -> void:
	var cell := board.world_to_grid(get_canvas_transform().affine_inverse() * at_pos)
	if not board.is_in_bounds(cell):
		return
	board.set_cursor_cell(cell)
	var target := Rules.unit_at(cell, units)
	if target != null and target.hp <= 0:
		target = null  # 阵亡演出中的尸体：视同空格
	if target != null:
		hud.view_unit_info(target)
		_ensure_unit_visible(target)
	else:
		hud.hide_info_panel()
		board.set_cursor_cell(GridBoard.CURSOR_OFF)


## 单步悔棋（快捷直退，不经悔棋态）：回到上一次行动提交之前（step_back + 提示）——测试在用
func _undo_one_step() -> bool:
	if battle_undo == null:
		return false
	if not battle_undo.restore_previous():
		hud.compose_hint(text_db.plain("ui.main.hint.undo_none"))
		return false
	hud.compose_hint(text_db.plain("ui.main.hint.undo_done"))
	return true


## 悔棋按钮使能：玩家回合 + 非 busy + 非终局 + 无阵亡演出 + 有可退帧 + 非悔棋态
## （刷新链：_set_state / _on_turn_changed / capture 拍帧后 / 悔棋应用后 / 悔棋态进出）
func _refresh_undo_button() -> void:
	if hud == null or hud.top_bar == null or hud.top_bar.undo_button == null:
		return
	var ok := game_manager != null and not game_manager.game_over \
		and game_manager.current == GameManager.Turn.PLAYER and not busy \
		and dying_count() == 0 and battle_undo != null and battle_undo.can_undo() \
		and not _undo_mode
	hud.top_bar.undo_button.disabled = not ok


## 回到 IDLE：清技能目标状态、取消选中、清除范围高亮（菜单/预览由 _set_state 清理）
func _reset_interaction() -> void:
	targeting_mode = "attack"
	targeting_range = 1
	active_skill = {}
	_targeting_range_cells = []
	_targeting_weak_cells = []
	_self_dir_options = []
	_aoe_landing_hl = GridBoard.HL_ATTACK
	_last_preview_cell = Vector2i(-1, -1)  # 取消交互时复位路径预览去重标记
	move_from_cell = Vector2i(-1, -1)  # 行动段边界（三期）：提交/取消/回合结束统一出口清哨兵，防上一段草稿泄漏到下一段
	_pending_lock_target = null  # 行动段边界：未消费的自动攻击锁定随交互重置作废（canto 收口等）
	_clear_enemy_view_state()
	_set_state(State.IDLE)
	_deselect()
	hud.hide_info_panel()  # 底部抽屉随取消选中收起（天地劫式：无选中不占屏幕）
	board.set_cursor_cell(GridBoard.CURSOR_OFF)  # 白框随取消收起（白框生命周期 = 本次点击→取消交互）
	if tile_tip != null:
		tile_tip.unpin()  # 地块信息签随取消收起
	_paint_threat_zone()  # 危险区是常驻模式层：其余高亮全清后垫底重铺（开关关着则零操作）


## 右键取消：按当前状态分派
func _on_right_click() -> void:
	if busy:
		return  # 移动/撤销补间或敌人回合进行中，不响应
	if _undo_mode:
		_exit_undo_mode(false)  # 悔棋态右键/Esc = 取消（回到进入悔棋态时的战场）
		return
	if _overview:
		_exit_overview()  # 俯瞰中右键/Esc = 拉回常规机位（交互态已清，无其他可取消）
		return
	if gm_panel != null:
		gm_panel.cancel_placing()  # 右键同时退出 GM 放置模式
		gm_panel.cancel_killing()  # 右键同时退出 GM 击杀模式
	match state:
		State.IDLE:
			if _enemy_view != null:
				# 查看敌人中右键 = 退出查看（IDLE 无选中可恢复，抽屉一并收起）
				_exit_enemy_view()
				hud.hide_info_panel()
		State.SELECTED:
			if _enemy_view != null:
				# 查看敌人中右键 = 仅退出查看，保留当前选中与其高亮；抽屉切回选中单位（否则滞留敌方信息）
				_exit_enemy_view()
				hud.view_unit_info(selected)
			else:
				# 取消选中回 IDLE
				_reset_interaction()
		State.MOVING:
			pass  # 移动补间进行中，不响应
		State.TARGETING:
			if _enemy_view != null:
				# 查看敌人中右键 = 先退查看（恢复落位呈现），不触发撤回移动——
				# 查看层优先消费，与 SELECTED 态同语义（2026-12-02 三期）
				_exit_enemy_view()
				return
			if targeting_mode == "supply_place" or targeting_mode == "supply_skill":
				# 辎重动作取消：清高亮回 IDLE，抽屉保持打开可重选
				_cancel_supply_action()
			elif targeting_mode == "swap":
				# 异界者换位：右键/取消 = 放弃换位，直接回 IDLE
				_reset_interaction()
			elif _locked_target != null:
				# 两段式确认：锁定中右键/Esc = 先撤锁（预告收起；镜头不动——锁定本就不移镜，
				# 2026-12-01 双击攻击口径），保持 TARGETING 可重选；再右键一次才走原退出
				_unlock_target()
			elif targeting_mode == "attack":
				# 普攻目标选择右键 = 撤销本次移动：回到移动前格子并恢复选中（2026-12-02 四期：
				# "不攻击" = 行动槽「取消」退回选中后再「待机」，或落位换点改打别人，不走回退）
				_undo_move()
			else:
				# 技能目标选择右键 = 返回普攻目标模式（落位不撤销，抽屉保持升起）；
				# 想反悔移动须在普攻目标模式再右键一级
				_back_to_attack_targeting()


func _handle_left_click(at_pos: Vector2) -> void:
	# 布阵相位期间左键由 _unhandled_input 直接路由到 DeployPanel（按下 on_canvas_press / 松键 on_canvas_click），
	# 不进本函数；busy 守卫兜底（相位本身 busy=true）
	if game_manager == null or game_manager.game_over or busy:
		return
	if game_manager.current != GameManager.Turn.PLAYER:
		return
	# 悔棋态：只看状态不行动——点单位查看该拍信息抽屉，点空地收起
	if _undo_mode:
		_undo_view_click(at_pos)
		return
	# GM 击杀模式优先：下一次棋盘左键无条件致死该格单位，不走正常选择/移动流程
	if gm_panel != null and gm_panel.killing:
		gm_panel.kill_at_mouse()
		return
	# GM 放置模式优先：下一次棋盘左键落子，不走正常选择/移动流程
	if gm_panel != null and gm_panel.placing:
		gm_panel.place_at_mouse()
		return
	# 俯瞰模式：战场交互冻结；点单位 = 镜头拉回该单位（退出俯瞰），点空地忽略（平移用拖拽）
	if _overview:
		var ov_cell := board.world_to_grid(get_canvas_transform().affine_inverse() * at_pos)
		var ov_target := Rules.unit_at(ov_cell, units)
		if ov_target != null and ov_target.hp <= 0:
			ov_target = null  # 阵亡演出中的尸体：视同空格
		if ov_target != null:
			_exit_overview_to_unit(ov_target)
		return
	# 用按下锚点而非实时鼠标位置：点选落在按下处，按住后微小漂移不误触
	var cell := board.world_to_grid(get_canvas_transform().affine_inverse() * at_pos)
	if not board.is_in_bounds(cell):
		# 点在棋盘外等同点空白：按状态取消
		_on_right_click()
		return
	board.play_click_ripple(cell)  # 批次①：任何棋盘内点击先播落点光圈（有手感）
	board.set_cursor_cell(cell)  # 白框 = 点击落点反馈：仅随点击停放/转移，不再跟随鼠标悬停（11-01 改版）
	var target := Rules.unit_at(cell, units)
	if target != null and target.hp <= 0:
		target = null  # 阵亡演出中的尸体：点选视同空格（尸体仍占格，移动/击退落点不会落到该格）
	match state:
		State.IDLE:
			if target != null and target.team == TEAM_PLAYER and not target.moved:
				# 点未行动的己方单位：进入选中
				if tile_tip != null:
					tile_tip.unpin()
				_select_unit(target)
				_set_state(State.SELECTED)
			elif target != null:
				if target.team == TEAM_ENEMY:
					# 点敌人：进入/切换"查看敌人范围"（蓝=移动 红=攻击范围延伸格与可攻击目标，白框+抽屉照旧）；
					# 2026-12-02 三期：再点同一敌人 = 保持查看（无操作）——退出只走右键/点空地，
					# 不再 toggle 弹回（旧行为再点同一敌人 = 退出查看并收起抽屉，反复点会敌我信息乱跳）
					if tile_tip != null:
						if cell_has_supply_point(cell):
							tile_tip.pin_cell(cell, false)  # 机关格：信息签保留（含占领点控制态），与敌人范围查看并存
						else:
							tile_tip.unpin()
					if _enemy_view != target:
						_enter_enemy_view(target)
				else:
					# 已行动单位：仅查看信息（白框转移到该单位，底部抽屉升起）
					if _enemy_view != null:
						_exit_enemy_view()
					if tile_tip != null:
						if cell_has_supply_point(cell):
							tile_tip.pin_cell(cell, false)  # 机关格：信息签保留，与单位信息抽屉并存
						else:
							tile_tip.unpin()
					hud.view_unit_info(target)
					_ensure_unit_visible(target)  # 被抽屉遮住的单位点击后镜头抬出，否则看不见自己选了谁
			else:
				# 点空地：右侧地块信息签展开/切换/再点收起（与"点任意单位升起抽屉"对称：点格给格子的反应）
				if _enemy_view != null:
					_exit_enemy_view()  # 查看敌人中点空地 = 退出查看
				if tile_tip != null:
					tile_tip.pin_cell(cell)
					if not tile_tip.is_pinned():
						board.set_cursor_cell(GridBoard.CURSOR_OFF)  # 同格再点收起签：白框同步撤掉（点击反馈随交互对象消失）
				hud.hide_info_panel()
		State.SELECTED:
			if target == selected:
				if _enemy_view != null:
					# 查看敌人中点回当前选中单位 = 退出查看、恢复其选中高亮（_exit_enemy_view 已重绘），
					# 不触发"点自己 = 原地待命"——此时意图是收回查看，不是下令；
					# 抽屉内容一并从敌人切回选中单位（否则滞留敌方信息）
					_exit_enemy_view()
					if tile_tip != null:
						tile_tip.unpin()
					hud.view_unit_info(selected)
					return
				# 点自己所在格 = 原地待命（不播放移动），落位即进普攻目标模式
				if tile_tip != null:
					tile_tip.unpin()
				_start_move(selected, cell)
			elif target != null and target.team == TEAM_PLAYER and not target.moved:
				# 改选另一个未行动的己方单位
				_select_unit(target)
			elif target != null:
				if target.team == TEAM_ENEMY:
					# 点敌人：进入/切换查看敌人范围（保持当前选中，右键/点空地退出后恢复其高亮）；
					# 2026-12-02 三期：再点同一敌人 = 保持查看（无操作）——退出只走右键/点空地，
					# 不再 toggle 弹回我方（旧行为再点同一敌人 = 抽屉切回选中单位，"切回我方"实报根源）
					if tile_tip != null:
						if cell_has_supply_point(cell):
							tile_tip.pin_cell(cell, false)  # 机关格：信息签保留（含占领点控制态），与敌人范围查看并存
						else:
							tile_tip.unpin()
					if _enemy_view == target:
						pass  # 正在查看该敌人：保持（无操作）
					elif _can_auto_attack(target):
						# 2026-12-02 三期"点敌自动移动攻击"：左键敌人 = 默认攻击意图——自动移动到
						# 最优落位（少走优先，_best_attack_cell_for）+ 直接进伤害预测（_pending_lock_target
						# 由 _enter_post_move_attack 消费锁定），再点一次确认攻击
						if _enemy_view != null:
							_exit_enemy_view()
						var atk_dest := _best_attack_cell_for(target)
						if atk_dest != Vector2i(-1, -1):
							_pending_lock_target = target
							_start_move(selected, atk_dest)
						else:
							_enter_enemy_view(target)  # 辐射集内但无停靠候选（理论不可达）：退回查看
					elif _enemy_view != target:
						_enter_enemy_view(target)  # 辐射集外 = 查看（查看口子不丢；再点同一敌人保持）
				else:
					# 已行动友军：仅查看信息（白框转移到该单位），保持当前选中
					if _enemy_view != null:
						_exit_enemy_view()
					if tile_tip != null:
						if cell_has_supply_point(cell):
							tile_tip.pin_cell(cell, false)  # 机关格：信息签保留，与单位信息抽屉并存
						else:
							tile_tip.unpin()
					hud.view_unit_info(target)
					_ensure_unit_visible(target)  # 同样做抽屉遮挡避让（移动范围高亮保持，镜头只抬自己）
			elif _enemy_view != null:
				# 查看敌人中点空格 = 退出查看（与 IDLE 同语义）：此时棋盘铺的是敌方范围层，
				# 玩家看不到己方蓝区，可达格绝不能当移动指令结算——只收查看、恢复选中高亮与抽屉
				_exit_enemy_view()
				if tile_tip != null:
					tile_tip.unpin()
				hud.view_unit_info(selected)
			elif reachable.has(cell):
				# 点蓝格：播放移动，到位后进普攻目标模式（落位即目标）
				if tile_tip != null:
					tile_tip.unpin()
				_start_move(selected, cell)
			else:
				# 点空白或其他不可达格：取消选中
				_reset_interaction()
		State.MOVING:
			pass  # busy 已拦截，这里兜底
		State.TARGETING:
			# 辎重动作分派（supply_place / supply_skill）：独立模式提前返回，不吃普攻/技能目标逻辑
			if targeting_mode == "supply_place":
				if _supply_place_cells.has(cell):
					_do_supply_place(cell)
				else:
					vfx.spawn_invalid_text(board.grid_to_world(cell))
				return
			if targeting_mode == "supply_skill":
				_dispatch_supply_skill_click(cell)
				return
			# 两段式分派：合法目标 -> 结算；射程内非目标格 -> "无效目标"反馈；射程外同理（不结算）
			# aoe 维持点落点；右键仍是返回上一级的唯一退出
			if targeting_mode == "swap":
				# 异界者换位：点候选 = 换位；点其他未行动友军 = 改选（本段草稿先撤回，三期）；
				# 其余 = 无效反馈
				if target != null and attackable.has(cell):
					_do_position_swap(selected, target)
				elif target != null and target.team == TEAM_PLAYER and not target.moved:
					_reset_interaction()
					_switch_to_unit(target)
				else:
					vfx.spawn_invalid_text(board.grid_to_world(cell))
				return  # 换位模式处理完毕，不走下方普攻/技能目标分派
			# 查看敌人层优先消费（2026-12-02 三期）：普攻目标态查看中——点可攻击敌人 = 退查看
			#（本次点击只回目标层，下一击才进两段式）；点其他敌人 = 换看/保持；点其余 = 退查看
			# 恢复落位呈现（本次点击不执行走位）。与 SELECTED 态查看语义同构，右键同效
			if targeting_mode == "attack" and _enemy_view != null:
				if target != null and target.team == TEAM_ENEMY:
					if attackable.has(cell):
						_exit_enemy_view()
					elif _enemy_view != target:
						_enter_enemy_view(target)
					# 再点正查看的同一敌人 = 保持查看（无操作）
				else:
					_exit_enemy_view()
				return
			# 蓝格改落点（2026-12-02 二期；2026-12-02 实报修订：锁定态下关闭）：普攻目标模式下
			# reachable（行动原点可达集）保持可点——单位从当前位置直走新落点，不撤原点不弹确认。
			# 仅 attack 模式开放：技能目标态下蓝格与技能射程橙区会重叠，点同格出现"施法还是走位"
			# 的歧义——改落点须先右键回普攻模式（回退链已有）。敌人格不在可达集内，分支与攻击判定互斥。
			# 锁定（_locked_target != null，伤害预告已出）时本分支不消费：预告挂出中点蓝格的意图
			# 不可能是"静默把单位搬走"（实报：选中我方→点敌自动攻击原地待命→点相邻格单位误移动，
			# 与"查看敌人中点可达格误移动"旧 bug 同症）——落到尾部分派按"锁定态点非目标 = 撤锁"处理，
			# 不执行走位；要改落点须先右键/点空格撤锁或取消（回退链已有）
			if targeting_mode == "attack" and _locked_target == null and reachable.has(cell) \
					and cell != board.world_to_grid(selected.position):
				if tile_tip != null:
					tile_tip.unpin()
				_start_move(selected, cell, true)  # readdressing：段内重寻址（不拍帧/不挪行动原点）
				return
			var hit_enemy := target != null and attackable.has(cell) and target.team == TEAM_ENEMY
			var hit_ally := target != null and attackable.has(cell) and target.team == TEAM_PLAYER
			if (targeting_mode == "attack" and hit_enemy) or (targeting_mode == "skill_dmg" and hit_enemy) \
					or (targeting_mode == "skill_heal" and hit_ally) \
					or (targeting_mode == "skill_any" and (hit_enemy or hit_ally)):
				# 单体目标两段式确认（2026-11-09 改版；2026-12-01 镜头全移除）：click1 锁定（预告），
				# click2 点同一目标 = 确认释放；点其他合法目标 = 换锁（预告切换）。
				# 锁定/确认均不移动镜头——click1 推走镜头会让双击确认的第二击落空（目标滑出光标下）
				if _locked_target != null and _locked_target == target:
					if targeting_mode == "attack":
						_do_attack(selected, target)
					else:
						_cast_skill(selected, active_skill, target)
				else:
					_lock_target(target)
			elif targeting_mode == "skill_aoe":
				if aoe_landing.has(cell):
					_cast_skill(selected, active_skill, cell)
				elif target != null and target.team == TEAM_PLAYER and not target.moved:
					# 落点模式下点其他未行动友军：改选该单位（本段草稿先撤回，三期）
					_switch_to_unit(target)
				elif target != null:
					# 落点 aoe 模式下点非落点单位：仅查看信息（白框转移到该单位）
					hud.view_unit_info(target)
					_ensure_unit_visible(target)  # 同上：仅查看也做抽屉遮挡避让
			elif targeting_mode == "skill_aoe_self_dir":
				# 自身方向技（巨浪类）：点四向选项格 = 选该向施放（施法时按点击格定向）；
				# 点其他格无效反馈，保持 TARGETING，右键返回技能菜单
				if targeting.dir_vec_for_option_cell(selected, cell) != Vector2i.ZERO:
					_cast_skill(selected, active_skill, cell)
				else:
					vfx.spawn_invalid_text(board.grid_to_world(cell))
			elif targeting_mode == "skill_aoe_self":
				# 自身中心 aoe：无需选格，左键任意处确认施放
				_cast_skill(selected, active_skill, null)
			elif targeting_mode == "skill_aoe_unit" and (hit_enemy or hit_ally):
				# 单位中心 aoe（逐格判定）：点选射程内的目标格（敌方伤害技 / 友军中心治疗技），
				# 以实际点击的那格为面积中心结算
				_cast_skill(selected, active_skill, cell)
			elif targeting_mode == "attack":
				# ---- 普攻目标态尾部分派（2026-12-02 三期：落位呈现 = 选中呈现）----
				if _locked_target != null:
					# 锁定态点非可攻击目标 = 撤锁（预告收起；镜头不动），保持 TARGETING 可重选
					_unlock_target()
				elif target != null and target.team == TEAM_ENEMY:
					if _can_auto_attack(target):
						# 并集内但当前格够不着（辐射红盖顶的敌人）= 自动重寻址走近打（少走优先，
						# 步数仍按原点直达计）+ 直达伤害预测（_pending_lock_target 锁定）
						var atk_dest := _best_attack_cell_for(target)
						if atk_dest != Vector2i(-1, -1) and atk_dest != board.world_to_grid(selected.position):
							_pending_lock_target = target
							_start_move(selected, atk_dest, true)  # readdressing：段内重寻址
						else:
							_enter_enemy_view(target)  # 理论不可达：退回查看
					else:
						_enter_enemy_view(target)  # 并集外 = 查看（原"无效目标"飘字挡住查看的口子打开）
				elif target != null and target.team == TEAM_PLAYER:
					if target != selected:
						if not target.moved:
							_switch_to_unit(target)  # 改选：本段有走出移动先撤回草稿（三期）
						else:
							hud.view_unit_info(target)  # 已行动友军 = 仅查看信息
							_ensure_unit_visible(target)
					# 点自己所在格 = 无操作（落位呈现即选中呈现，无逃逸口；回退走右键/情境钮）
				else:
					# 点空格 = 取消本行动 + 取消选中（2026-12-02 ⑬）：与 SELECTED 态点空地取消选中
					# 同直觉——本段有走出的移动草稿先撤回（走回行动原点，与右键「撤回移动」同补间
					# 反馈），随后取消选中回 IDLE（右键分级殊途同归，一步直达）。蓝格走位 / 锁定撤锁 /
					# 查看退查看均已在上方分支优先消费，走到这里的是纯空地
					await _cancel_action()
			elif _locked_target != null:
				# 锁定态点地面/空白/射程外 = 撤锁（预告收起；镜头不动），保持 TARGETING 可重选
				_unlock_target()
			elif targeting_mode != "skill_aoe" and Rules.cell_unit_distance(cell, selected) <= targeting_range:
				# 射程内但不是合法目标（空格 / 满血友军 / 错阵营单位等；aoe_unit 逐格判定下
				# 射程内敌人格必已可点，不会走到这里）：飘字反馈，保持 TARGETING
				vfx.spawn_invalid_text(board.grid_to_world(cell))
			elif target != null and target.team == TEAM_PLAYER and not target.moved:
				# 射程外改选其他未行动单位（本段草稿先撤回，三期统一 _switch_to_unit）
				_switch_to_unit(target)
			elif targeting_mode != "skill_aoe":
				# 射程外点击（敌人/空地，含 aoe_unit 的射程外敌人格）：无效目标飘字反馈，
				# 保持 TARGETING，右键才是退出
				vfx.spawn_invalid_text(board.grid_to_world(cell))


func _select_unit(u: Unit) -> void:
	# 操作单位时收起辎重抽屉（2026-12-05 交互优化拍板①）：抽屉不挡底缘单位与移动区；
	# 这里清自动拉回标记——选单位不是辎重操作流，后续辎重取消不应替玩家把抽屉拉起来
	if supply_panel != null and supply_panel.is_open():
		supply_panel.close()
	_supply_drawer_auto = false
	_deselect()
	selected = u
	u.set_selected(true)
	board.set_anchor_cell(board.world_to_grid(u.position))  # 批次①：选中单位锚点格四角黄标
	hud.view_unit_info(u)  # 角色信息窗口整体升起；白框已由点击出口停放到该单位格（与黄锚标同格共存）
	# 显示移动范围（蓝，完整）+ 攻击范围红格（只铺移动区之外的延伸格）+ 可攻击敌人（红，盖顶）
	var reach := {}
	if not u.moved:
		reach = board.get_reachable(board.world_to_grid(u.position), u.eff_move(), u.size, Rules.path_blocked(u, units), Rules.land_blocked(u, units))
	reachable = reach
	attackable = targeting.compute_attackable(u, reach)
	_last_preview_cell = Vector2i(-1, -1)  # 换选中单位后强制重绘路径预览
	_paint_threat_zone()  # 危险区垫底（蓝/红盖顶，语义分层不变）
	# 蓝区铺"可达锚点的 footprint 并集"（大单位显示与实体一致；1×1 时并集==锚点集，行为等价）
	# + 移动区域内友军占格补蓝：友军可穿越但不可停靠，原不在落点并集里，不补会被红攻击延伸格
	# 铺成"可攻击友军"的误读
	var move_cells := targeting.move_display_cells(reach, u)
	move_cells += targeting.friendly_corridor_cells(u)
	board.highlight_cells(move_cells, GridBoard.HL_MOVE)
	# 红区 = 攻击范围在移动区之外的延伸格（成熟战棋两色呈现：移动区保持全蓝，友军格已被蓝集扣除）；
	# 可攻击目标 footprint 整只铺红盖顶——站在蓝区内的敌人因此仍可见
	board.highlight_cells(targeting.attack_range_extension(u, reach, move_cells), GridBoard.HL_ATTACK)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	_ensure_unit_visible(u)  # 选中避让：单位在抽屉遮挡带时镜头最小平移抬出（已可见不动）


func _deselect() -> void:
	if selected != null and is_instance_valid(selected):
		selected.set_selected(false)
	selected = null
	reachable = {}
	attackable = {}
	aoe_landing = {}
	_clear_enemy_view_state()  # 选中态切换/取消同时退出查看敌人（白框与层数据一并归位）
	if board != null:
		board.clear_highlights()
		board.set_anchor_cell(GridBoard.CURSOR_OFF)  # 批次①：选中黄锚标随取消收起


## 开始移动：记录原位置备份，Tween 播放完毕后进入普攻目标模式（落位即目标，2026-12-02）
## 2026-12-02 二期"蓝格改落点"：readdressing = 行动段内的重寻址（目标模式下点蓝格），由调用方
## 显式传入——首段移动（SELECTED 态发起）才拍帧/记 move_from（撤销移动回的是行动原点）；
## 重寻址跳过拍帧、move_from 不动，步数累计按"原点直达新落点"重算（防相邻格来回刷奔袭/不动增幅
## ——右键撤销的口径是回滚计数，重寻址不回滚，必须在计数上堵同一个漏洞）。
## 段起点不用 moved_cells==0 推断：重置交互后重选同单位等边角里计数未回零，调用方语义更可靠
func _start_move(u: Unit, dest: Vector2i, readdressing := false) -> void:
	# 先算路径再拍帧（2026-12-02 实报修复）：原地待命（点自己，path 为空）不改战场任何状态，
	# 拍「移动」帧只会留下与上一帧完全等值的 no-op 帧——反复"点自己+右键撤销"可线性刷出任意
	# 多条「移动」帧，悔棋颗粒虚增；行动段合并口径下该帧本就应与后续待机/攻击帧合一，空路径跳过即正确粒度
	var path := board.find_path(board.world_to_grid(u.position), dest, u.size, Rules.path_blocked(u, units))
	if not readdressing:
		# 首段移动（SELECTED 态发起，含原地待命）：拍「移动」帧 + 记行动原点——
		# 移动帧 = "该行动之前"，撤销移动回的仍是行动原点，悔棋颗粒不随重寻址虚增
		move_from_cell = board.world_to_grid(u.position)
		move_from_moved_cells = u.moved_cells  # 撤销时回滚奔袭/不动增幅的步数累计
		if not path.is_empty():
			_move_capture_frame = _undo_capture(text_db.plain("ui.undo.move", {"name": u.unit_name}))  # 悔棋快照（2026-11-26）：移动提交前拍"行动前"帧（须在 busy=true 之前——capture 守卫 busy）；持帧引用供右键撤销出列（见 _move_capture_frame 注释）
		else:
			_move_capture_frame = null  # 原地待命未拍帧：引用清空，防误删历史里同标签的旧帧
	else:
		_move_capture_frame = null  # 重寻址不拍帧：引用清空（首段帧已由非重寻址分支持引用）
	busy = true
	_clear_enemy_view_state()  # 进入移动即退出查看敌人（目标选择层不再补回查看层高亮）
	_set_state(State.MOVING)
	# 寻路占位 = 敌方 footprint（友军格可穿越，只禁落点）
	if not path.is_empty():
		# 步数累计 = 行动原点直达本落点的路径长（重寻址时从当前位置走过去，计数按原点口径——
		# 移动预算一次性分配，改落点是重规划路线而非叠加行走；原路走回（原点直达为空）按实际
		# 行走兜底，只少不多，相邻格来回刷奔袭/不动增幅无空间（实报口径同右键撤销回滚计数）
		var origin_path := board.find_path(move_from_cell, dest, u.size, Rules.path_blocked(u, units))
		u.moved_cells = move_from_moved_cells \
			+ (origin_path.size() if not origin_path.is_empty() else path.size())
		u.play_action("move")  # 批次③：序列帧移动动画（无动画层零副作用）
		var tw := create_tween()
		for p in path:
			# 每个路径段按移动方向更新朝向（tween_callback 在段起点触发，贴图存在时有转向视觉效果）
			tw.tween_callback(Callable(u, "face_toward").bind(p))
			tw.tween_property(u, "position", board.grid_to_world(p), 0.12)
		await tw.finished
		u.play_action("idle")  # 批次③：到位回待机
		if u.canto:
			# 弓骑兵突击移动完成后即行动完毕（置灰），防止"取消再移动"刷移动力
			u.moved = true
			u.refresh_tint()
			if event_runner != null:
				# 到格触发（拍板⑦：行动后判定）：突击移动 = 本行动段完毕（不再攻击/技能/待机），
				# 此处即行动完成时点。notify 只入队，drain 在此安全序列点播出（busy 仍持有，输入冻结）
				event_runner.notify_unit_settled(u)
				await event_runner.drain()
			_refresh_capture_point_marks()  # 2026-12-01 拍板⑥：突击移动即行动完毕，补持有即时结算
	busy = false
	_enter_post_move_attack()


## 落位呈现统一铺层（2026-12-02 三期）：蓝区（行动原点可达集，改落点保活）+ 红色攻击延伸格
## （选中时同口径保留——辐射预览：移动全程可见"从蓝区哪些格能打到哪些敌人"）+ 可攻击红盖顶
## （并集 = reachable 辐射"点它 = 自动走过来打"的敌人，当前格可打 ⊆ 并集）。并集与当前的
## 锁定角标一并补（角标语义 = 可点：当前 = 直接打，并集 = 自动走近打）。_enter_post_move_attack
## 与 _exit_enemy_view（TARGETING 恢复）共用，口径只有这一份
func _paint_post_move_layers() -> void:
	if selected == null or not is_instance_valid(selected):
		return
	if not reachable.is_empty():
		var move_cells := targeting.move_display_cells(reachable, selected) \
			+ targeting.friendly_corridor_cells(selected)
		board.highlight_cells(move_cells, GridBoard.HL_MOVE)
		board.highlight_cells(targeting.attack_range_extension(selected, reachable, move_cells),
			GridBoard.HL_ATTACK)
	var union := targeting.compute_attackable(selected, reachable)
	board.highlight_cells(union.keys(), GridBoard.HL_ATTACK)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	var mark_cells: Array = []
	var seen := {}
	for c: Variant in union:
		if not seen.has(c):
			seen[c] = true
			mark_cells.append(c)
	for c: Variant in attackable:
		if not seen.has(c):
			seen[c] = true
			mark_cells.append(c)
	board.set_attackable_marks(mark_cells, Color(1.00, 0.34, 0.30))


## 左键敌人的默认意图判定（2026-12-02 三期"点敌自动移动攻击"）：目标在"可达区 ∪ 当前格"的
## 攻击辐射并集内且非 canto（突击移动段不可攻击）→ 自动移动到最优落位 + 直接进伤害预测；
## 并集外退回查看敌人（查看口子不丢）。并集口径 = targeting.compute_attackable(selected, reachable)
##（与红盖顶/角标同一来源，三同原则）
func _can_auto_attack(target: Unit) -> bool:
	if selected == null or not is_instance_valid(selected) or selected.canto:
		return false
	var union := targeting.compute_attackable(selected, reachable)
	for c: Variant in union:
		if union[c] == target:
			return true
	return false


## 点敌自动攻击的最优落位（2026-12-02 三期）：候选 = reachable（行动原点可达集，含当前格）中
## 能攻击到 target 的格——判定与 compute_attackable 同口径（pattern_cover_cells ∩ 目标 footprint）。
## 选取 = 少走优先（从当前位置路径长升序：已贴身不挪窝、射程单位自然停在射程边）→ 同路长
## 取离敌人最近 → 同距取先遍历者（BFS 序确定）。无候选返回哨兵（调用方退回查看）
func _best_attack_cell_for(target: Unit) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_walk := 2147483647
	var best_dist := 2147483647
	var cur := board.world_to_grid(selected.position)
	var candidates := reachable.duplicate()
	candidates[cur] = true
	for c: Variant in candidates:
		var cell: Vector2i = c
		var cover := Rules.pattern_cover_cells(cell, selected.size, selected.range, \
			selected.range_pattern, board)
		var can_hit := false
		for f: Vector2i in target.footprint_cells():
			if cover.has(f):
				can_hit = true
				break
		if not can_hit:
			continue
		var walk := board.find_path(cur, cell, selected.size, \
			Rules.path_blocked(selected, units)).size()
		var dist := Rules.cell_unit_distance(cell, target)
		if walk < best_walk or (walk == best_walk and dist < best_dist):
			best = cell
			best_walk = walk
			best_dist = dist
	return best


## 移动落位后进入普攻目标模式（2026-12-02 交互重构，替代原 COMMAND 指令菜单）：
## 蓝区（移动范围，基于行动原点）保活——目标模式下点蓝格 = 改落点（预算内重寻址，见
## _start_move 首段/重寻址口径）；呈现 = 蓝区 + 红色攻击延伸格（选中时辐射预览保留）+
## 可攻击并集红盖顶（三期，_paint_post_move_layers 统一铺层）——射程橙区/弱高亮不铺；
## 抽屉保持升起（待机钮/技能图标/情境取消钮的行动区在抽屉右区）；
## 点当前可攻击敌人两段式确认；点并集内敌人 = 自动重寻址走近打（_pending_lock_target 锁定）；
## 点并集外敌人 = 查看；右键/情境钮 = 撤销移动
func _enter_post_move_attack() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	if selected.canto:
		# 弓骑兵突击移动 = 本行动段完毕（置灰在移动出口已完成）：不可攻击/技能，直接收工
		_reset_interaction()
		return
	board.clear_highlights()
	_paint_threat_zone()  # 危险区垫底贯穿目标选择（普攻/技能的目标层盖顶）
	attackable = targeting.compute_attackable(selected, {})  # 从新位置（仅当前格）计算可攻击敌人
	targeting_mode = "attack"
	targeting_range = selected.range
	active_skill = {}
	# 2026-12-02 三期：呈现减负（射程橙区/弱高亮不铺）+ 红色攻击延伸格保留（选中时辐射预览，
	# 落位全程可见"从蓝区哪些格能打到谁"）——铺层统一走 _paint_post_move_layers（退出查看的
	# 恢复同口径）；状态机仍 TARGETING/attack 内部承载，右键分级/待机守卫口径不变
	_targeting_range_cells = []
	_targeting_weak_cells = []
	_paint_post_move_layers()
	hud.refresh_panel_if_showing(selected)
	_ensure_unit_visible(selected)  # 移动落点可能走进抽屉遮挡带，到位后补一次避让
	# 点敌自动移动攻击的收尾（三期）：移动到位直接进伤害预测（锁定窗），再点同一目标确认攻击
	if _pending_lock_target != null and is_instance_valid(_pending_lock_target) \
			and attackable.values().has(_pending_lock_target):
		var pending := _pending_lock_target
		_pending_lock_target = null
		_lock_target(pending)
	else:
		_pending_lock_target = null
	_set_state(State.TARGETING)


## 撤销本次移动（原型阶段的友好设计，火纹正式规则无撤销；正式版可移除）
## 把单位 Tween 回移动前的格子，占位/寻路依赖的 position 完全还原，重新显示移动范围
func _undo_move(instant := false) -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	if selected.canto:
		return  # 弓骑兵突击移动不可撤销（防刷移动力）
	if move_from_cell == Vector2i(-1, -1):
		# 无草稿移动（原地待命/哨兵已清）：无可回退，仅回选中呈现（2026-12-02 三期收口，
		# 防 find_path 收到界外哨兵格；右键与情境钮同口径）
		_select_unit(selected)
		_set_state(State.SELECTED)
		return
	busy = true
	# 撤销寻路同样绕开敌方占位（与正向移动同规则）
	var path := board.find_path(board.world_to_grid(selected.position), move_from_cell, selected.size, Rules.path_blocked(selected, units))
	if not path.is_empty():
		selected.moved_cells = move_from_moved_cells  # 回滚步数累计
		if instant:
			# 改选撤草稿 = 瞬移（2026-12-02 三期）：心思已下一个单位，走回去补间是纯等待——
			# position 同口径还原（含朝向），只省动画；右键手动的"撤回移动"仍播动画（主动取消有反馈价值）
			for p: Vector2i in path:
				selected.face_toward(p)
			selected.position = board.grid_to_world(move_from_cell)
			selected.play_action("idle")
		else:
			selected.play_action("move")  # 批次③：撤销移动同样播移动动画
			var tw := create_tween()
			for p in path:
				# 撤销移动同样逐段更新朝向（与正向移动一致）
				tw.tween_callback(Callable(selected, "face_toward").bind(p))
				tw.tween_property(selected, "position", board.grid_to_world(p), 0.1)
			await tw.finished
			selected.play_action("idle")
		# 单位已原位回退：本段"行动前"帧不再对应任何行动，出列防"移动-右键取消"刷悔棋颗粒
		# （2026-12-02 实报修复）。discard_if_top 自带顶帧+实时态双重校验，误删不可能发生；
		# 回退路径为空（单位未能返回）时帧保留——移动仍是既成事实，悔棋保护不丢
		if battle_undo != null:
			battle_undo.discard_if_top(_move_capture_frame)
		move_from_cell = Vector2i(-1, -1)  # 草稿已回退：清哨兵（三期），改选守卫不再对本段误判
	_move_capture_frame = null  # 引用恒清：下一拍 _start_move 会重置；滞留引用不出列（canto 早退等）
	busy = false
	# 回到 SELECTED：_select_unit 会按还原后的 position 重新计算移动范围
	_select_unit(selected)
	_set_state(State.SELECTED)


## 本行动段是否有"走出的移动草稿"（2026-12-02 三期）：move_from_cell 非哨兵（行动段内有首段移动）
## 且当前位置已离开行动原点。不用 moved_cells==0 推断（二期实报口径）：重置/复选等边角里计数未回零，
## 位置与行动原点的比较是地面真相；原地待命（空路径）位置==原点，天然不构成草稿
func _action_has_draft_move() -> bool:
	return selected != null and is_instance_valid(selected) \
		and move_from_cell != Vector2i(-1, -1) \
		and board.world_to_grid(selected.position) != move_from_cell


## 改选其他未行动友军的统一出口（2026-12-02 三期）：本段有走出的移动草稿时先撤回移动回行动原点
##（移动只是草案，注意力转移 = 草稿废弃——旧行为是沉默提交：单位停在半路、moved_cells 已计、
## 悔棋帧已拍且从此失去撤回出口），再切选新单位；无草稿直接切选。普攻目标态/技能目标态射程外/
## 落点 aoe/换位各改选分支统一走本函数。fire-and-forget 调用（协程自驱收尾，同 _start_move 口径）
func _switch_to_unit(target: Unit) -> void:
	if selected != null and is_instance_valid(selected) and _action_has_draft_move():
		await _undo_move(true)  # 瞬移回行动原点（心思已下一个单位，不播走回去补间）+ SELECTED
	_select_unit(target)
	_set_state(State.SELECTED)


## 取消本行动 + 取消选中（2026-12-02 ⑬"点空格取消单位选择"）：本段有走出的移动草稿先撤回
##（走回行动原点，与右键「撤回移动」同补间反馈）+ 回 SELECTED，随后取消选中回 IDLE——
## 无草稿（原地待命/哨兵已清）直接收选中。与右键分级（撤回移动 → 再右键取消选中）殊途同归，
## 一步直达；fire-and-forget 调用（协程自驱收尾，同 _start_move 口径）
func _cancel_action() -> void:
	if _action_has_draft_move():
		await _undo_move()
	_reset_interaction()


## 技能目标选择右键：清技能目标状态，返回普攻目标模式（2026-12-02 交互重构，替代"回技能菜单"）
## 按当前位置重铺普攻射程层——从选中态（未移动）或落位后进入的技能选择回退都成立，落位不撤销；
## 想撤销移动须在普攻目标模式再右键一级（_undo_move）
func _back_to_attack_targeting() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	board.clear_highlights()
	aoe_landing = {}
	active_skill = {}
	_enter_post_move_attack()
	_sync_casting_indicators()   # 右键返回普攻目标模式：瞄准态外显清除（_enter_post_move_attack 不迁状态）


# ---------------- 单体锁定与范围血条预览（2026-11-09 交互改版） ----------------
## 设计文档：战斗交互-伤害预览状态机设计文档.md
## 单体（普攻/单体技/治疗）：click1 锁定（预告），click2 确认（释放），
## 换目标 = 换锁，右键/点地面 = 撤锁；范围技：选中即各单位头顶血条"结算后状态"预览
## （失血段闪烁 / 确定击杀红×），释放时镜头推向范围中心——全部不经过中央弹窗。
## 2026-12-01 双击攻击口径：锁定/撤锁/确认全程镜头零位移（原 click1 转向 + click2 推镜已移除——
## 镜头滑动会把目标晃出光标，双击第二击落空；范围技释放推镜不在双击路径上，保留）

## 锁定单体目标：出伤害预告（复用预估面板，避让定位不遮目标）。
## 预告避让按目标"当前屏幕实位"定位（不传 final_screen 锚定时函数内自算）——锁定不再移动镜头，
## 若沿用"镜头将居中目标"的 vp/2 锚定，弹窗会按错误落点翻边
func _lock_target(t: Unit) -> void:
	_locked_target = t
	forecast.update_battle_forecast(selected, t, {} if targeting_mode == "attack" else active_skill)
	_show_forecast_avoiding(board.world_to_grid(t.position), t.position)


## 撤锁：预告收起。镜头不回拉——锁定本就不移镜（2026-12-01 双击攻击口径），无"复位"可言；
## 仍在 TARGETING，可重新选目标；再右键走原退出
func _unlock_target() -> void:
	_locked_target = null
	forecast.hide()
	_last_target_cell = Vector2i(-1, -1)  # 复位去重：重锁同目标时预告重新定位淡入


## 范围技血条预览：对面积集内每个命中单位注入"结算后血条"（targeting.aoe_victims 命中集
## 与 executor.preview_aoe_damage 伤害 = 结算同口径；治疗走 heal_amount_of 同口径）。
## dir 非零 = 方向技按该向评估。先清旧缓存再注入，悬停移动时实时刷新
func _aoe_bar_preview(center: Vector2i, dir: Vector2i = Vector2i.ZERO) -> void:
	_aoe_preview_clear()
	if selected == null or not is_instance_valid(selected):
		return
	var heal_mode := executor.has_effect(active_skill, "aoe_heal")
	# dash_strike（突破）/ friendly_fire 不分敌我：命中集 = 面积集内全部单位（含友军，不含自身）——
	# 与 _fx_dash_strike / _fx_aoe_damage(friendly_fire) 结算同口径；其余面积技按敌/友队过滤
	var all_teams := executor.has_effect(active_skill, "dash_strike")
	if not all_teams:
		for eff: Variant in active_skill.get("gameplay", {}).get("effects", []):
			if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "aoe_damage" \
					and bool(eff.get("friendly_fire", false)):
				all_teams = true
				break
	var victims: Array = []
	if all_teams:
		var area := targeting.aoe_area_cells(selected, active_skill, center, dir)
		for u: Unit in units:
			if not is_instance_valid(u) or u == selected or u.hp <= 0:  # 尸体不进悬停预览
				continue
			for f: Vector2i in u.footprint_cells():
				if area.has(f):
					victims.append(u)
					break
	else:
		var victim_team := selected.team if heal_mode \
			else (TEAM_ENEMY if selected.team == TEAM_PLAYER else TEAM_PLAYER)
		victims = targeting.aoe_victims(selected, active_skill, center, victim_team, dir)
	if heal_mode:
		var amount := 0
		for eff: Variant in active_skill.get("gameplay", {}).get("effects", []):
			if typeof(eff) == TYPE_DICTIONARY and str(eff.get("func", "")) == "aoe_heal":
				amount = SkillExecutor.heal_amount_of(selected, eff)
				break
		for u: Unit in victims:
			if not is_instance_valid(u):
				continue
			u.set_hp_preview(mini(u.max_hp, u.hp + amount), false, true)
			_aoe_preview_units.append(u)
	else:
		var dmgs := executor.preview_aoe_damage(selected, victims, active_skill)
		for i: int in victims.size():
			var u: Unit = victims[i]
			if not is_instance_valid(u):
				continue
			var dmg: int = dmgs[i] if i < dmgs.size() else 0
			var remain := maxi(0, u.hp - dmg)
			# 确定击杀红×：含不畏死未消耗时不显示（实际结算会被免死拦截，预估即结算）
			var lethal := dmg > 0 and remain <= 0 and not (abilities != null and abilities.death_save_available(u))
			u.set_hp_preview(remain, lethal)
			_aoe_preview_units.append(u)


## 清空范围技血条预览（统一出口：离开 TARGETING / 施法开始 / 悬停移出可预览格）
func _aoe_preview_clear() -> void:
	for u: Unit in _aoe_preview_units:
		if is_instance_valid(u):
			u.clear_hp_preview()
	_aoe_preview_units = []


## 抽屉技能图标点击 -> 直接进该技能目标选择（2026-12-02 交互重构，替代"技能→列表→选"二级菜单）
## 选中态（站桩施法）与落位后的普攻目标态均可发起；技能目标选择中点其他技能 = 换技能重进；
## 攻击锁定（伤害预告挂出）/技能锁定中点技能 = 改变策略，中断当前锁定换用目标技能
##（旧锁清理在 _start_skill_targeting 进场口，本函数不再单独处理）；
## 冷却/MP 不足只给提示不切状态（两段式口径：进 TARGETING 先看范围，点错给反馈）
func _on_drawer_skill_clicked(def: Dictionary) -> void:
	if busy or _undo_mode or _overview or selected == null or not is_instance_valid(selected):
		return
	if state != State.SELECTED and state != State.TARGETING:
		return
	if state == State.TARGETING and (targeting_mode == "swap" \
			or targeting_mode == "supply_place" or targeting_mode == "supply_skill"):
		return  # 特殊目标模式（换位/辎重）不被技能点击劫持，右键先退出
	if selected.team != TEAM_PLAYER or selected.moved:
		return  # 查看态（抽屉显示非选中单位）：不可施法
	if selected.canto:
		hud.compose_hint(text_db.plain("ui.main.hint.assault_no_skill"))
		return
	var sid := str(def.get("id", ""))
	var cd: int = int(selected.cooldowns.get(sid, 0))
	if cd > 0:
		hud.compose_hint(text_db.plain("command.cooldown", {"n": cd}))
		return
	var cost: int = int(def.get("params", {}).get("mp_cost", 0))
	if selected.mp < cost:
		hud.compose_hint(text_db.plain("command.mp_short", {"cost": cost}))
		return
	_start_skill_targeting(def)


## 待机钮使能统一出口（行动槽刷新用）：玩家回合 + 非 busy + 非悔棋态/俯瞰 +
## 选中己方未行动单位 + 态为 SELECTED 或普攻目标态（技能目标选择中须先右键退回；
## 2026-12-03 起普攻目标态（含落位后/锁定窗）行动槽即显示「待机」，本守卫同时服务按钮使能与
## _on_wait_pressed 复验）
func can_standby_now() -> bool:
	if busy or _undo_mode or _overview or game_manager == null or game_manager.game_over \
			or game_manager.current != GameManager.Turn.PLAYER:
		return false
	if selected == null or not is_instance_valid(selected) \
			or selected.team != TEAM_PLAYER or selected.moved:
		return false
	if state == State.SELECTED:
		return true
	return state == State.TARGETING and targeting_mode == "attack"


## 抽屉情境取消钮标签（2026-12-02 三期，空串 = 不显示）：与右键分级回退第一级严格同口径——
## SELECTED = 「取消选中」（无草稿移动，右键同效）；普攻目标态有走出草稿 = 「撤回移动」；
## 技能/换位/辎重目标态 = 「← 返回」。查看敌人/忙/悔棋/俯瞰/敌方回合一律不显示
##（查看层的退出走右键；四期起本标签无 UI 消费者，保留作右键分级口径的文档与测试锚）。
## 动作侧 = _on_right_click（标签即契约）
func context_back_label() -> String:
	if busy or _undo_mode or _overview or game_manager == null or game_manager.game_over \
			or game_manager.current != GameManager.Turn.PLAYER:
		return ""
	if selected == null or not is_instance_valid(selected) or selected.team != TEAM_PLAYER:
		return ""
	if _enemy_view != null:
		return ""  # 查看敌人中：退出查看走右键，情境钮不与查看层抢语义
	match state:
		State.SELECTED:
			return text_db.plain("command.deselect")
		State.TARGETING:
			match targeting_mode:
				"attack":
					if _action_has_draft_move():
						return text_db.plain("command.undo_move")
					return ""  # 原地待命（无走出移动）：无级可退，右键仍是 _undo_move 空转回选中
				_:
					return text_db.plain("command.back")
	return ""


# ---------------- 行动槽（2026-12-02 四期：右下主槽位单大按钮，选中单位时替换结束回合） ----------------

## 行动槽模式判定：选中己方未行动单位 → SELECTED = STANDBY；TARGETING 按 targeting_mode 分派——
## 普攻目标态（含移动落位后，2026-12-03 修订）= STANDBY（不选攻击/技能时的明文收工出口，锁定窗同，
## 按待机 = 放弃本次攻击直接收工）；技能/换位/辎重各目标模式 = CANCEL（动作与右键第一级同口径，
## 逐模式分派在 _on_right_click）；查看敌人 = EMPTY（槽位留空，两钮全隐）；忙/悔棋/俯瞰/终局/
## 敌方回合/无选中/选中非己方 = END_TURN（结束回合原样显示，禁用逻辑既有出口不动）
func action_slot_mode() -> int:
	if game_manager == null or game_manager.game_over \
		or game_manager.current != GameManager.Turn.PLAYER:
		return ActionSlot.END_TURN
	if busy or _undo_mode or _overview:
		return ActionSlot.END_TURN
	if _enemy_view != null:
		return ActionSlot.EMPTY
	if selected == null or not is_instance_valid(selected) or selected.team != TEAM_PLAYER:
		return ActionSlot.END_TURN
	match state:
		State.SELECTED:
			return ActionSlot.STANDBY
		State.TARGETING:
			if targeting_mode == "attack":
				return ActionSlot.STANDBY
			return ActionSlot.CANCEL
	return ActionSlot.END_TURN


## 行动槽按钮点击分派：待机 = 收工（SELECTED 与普攻目标态皆可达，can_standby_now 守卫在
## _on_wait_pressed 内复验；落位后按待机 = 放弃攻击原地收工，移动保留）；
## 取消 = 右键第一级（撤锁定 → 技能目标返回普攻选择 / 取消辎重 / 放弃换位，逐级同口径；
## 2026-12-03 起普攻目标态不再给取消——撤销移动只保留在右键）；
## Enter 快捷键同走本出口（与可见大按钮一致）
func _on_action_slot_pressed() -> void:
	match action_slot_mode():
		ActionSlot.STANDBY:
			_on_wait_pressed()
		ActionSlot.CANCEL:
			_on_right_click()


## 行动槽每帧刷新（_process 调用，键去重）：键 = 模式 + 待机使能——模式翻转（含查看敌人
## 进出：STANDBY/CANCEL ↔ EMPTY）与待机使能变化才实际刷 UI，其余帧零开销
func _refresh_action_slot() -> void:
	if hud == null or hud.top_bar == null:
		return
	var mode := action_slot_mode()
	var standby_ok := mode == ActionSlot.STANDBY and can_standby_now()
	var key := "%d|%s" % [mode, standby_ok]
	if key == _action_slot_key:
		return
	_action_slot_key = key
	hud.refresh_action_slot(mode, standby_ok)


## 进入技能目标选择（两段式）：先铺射程范围底色，合法目标格再叠目标色，全部进入 TARGETING
## 按 def.target 数据驱动分发（旧 kind 硬编码分支已移除，阶段 A 接线）：
## unit_enemy：范围底色 + 射程内敌人叠红；unit_ally：范围底色 + 未满血友方（含自己）叠绿
## aoe（unit_enemy_cell/cell_ground）：合法落点即范围，悬停落点面积紫预览，不另铺范围底色；
## cell_ground 攻击技落点红色（含敌方占格——可点敌人脚下放 AOE），cell_empty（召唤预留）绿色严格空格
func _start_skill_targeting(def: Dictionary) -> void:
	if selected == null or not is_instance_valid(selected):
		return
	# 2026-12-04 实报修复：攻击锁定（伤害预告挂出）/旧技能锁定中点技能 = 改变策略——进场前先撤旧锁
	#（预告收起 + 锁定清空 + 重定位去重复位）。本函数是"进入技能瞄准"的唯一业务入口，清理放这里
	# 普攻→技能、技能 A→技能 B 两条路径一次覆盖；_set_state 的 TARGETING 清理分支对"原地变更
	# targeting_mode"不生效，旧锁若不清会污染两段式判定（点同一目标 = 跳过预告直接结算）。
	# 无锁时 _unlock_target 为空操作；单位落位/移动草稿不动——换策略 ≠ 取消行动
	_unlock_target()
	active_skill = def
	targeting_mode = "attack"
	_self_dir_options = []
	var target_kind: String = str(def.get("params", {}).get("target", ""))
	var rng: int = int(def.get("params", {}).get("range", 1))
	targeting_range = rng
	board.clear_highlights()
	attackable = {}   # 清旧可点集/落点集：self/heal 等分支不重建集合，沿用 _select_unit 的普攻集会把
	aoe_landing = {}  # 敌人格漏进弱高亮与点击判定（2026-11-21 修复：列阵选目标时敌人被高亮）
	_paint_threat_zone()  # 危险区垫底（技能目标层盖顶）
	var paint_weak := false  # "射程外敌人弱高亮"仅对以敌人为目标的技能有意义，各分支按需置真
	match target_kind:
		"unit_enemy":
			targeting_mode = "skill_dmg"
			paint_weak = true
			attackable = targeting.skill_targets_in_range(selected, TEAM_ENEMY, rng, targeting.range_pattern_of_skill(def, selected))
			_targeting_range_cells = targeting.range_cells_for_targets(rng, [selected], targeting.range_pattern_of_skill(def, selected))
			board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
			board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		"unit_any":
			# 敌我皆可的单体目标（移形换位）：射程内敌方+友方（含自己之外的单位）全部可点
			targeting_mode = "skill_any"
			var any_targets := targeting.skill_targets_in_range(selected, TEAM_ENEMY, rng, targeting.range_pattern_of_skill(def, selected))
			var ally_targets: Dictionary = targeting.heal_targets_in_range(selected, rng, targeting.range_pattern_of_skill(def, selected))
			for c: Variant in ally_targets:
				if not any_targets.has(c):
					any_targets[c] = ally_targets[c]
			any_targets.erase(board.world_to_grid(selected.position))  # 不与自身换位（无意义）
			attackable = any_targets
			paint_weak = true
			_targeting_range_cells = targeting.range_cells_for_targets(rng, [selected], targeting.range_pattern_of_skill(def, selected))
			board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
			board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		"unit_ally":
			if targeting.is_area_skill(def):
				# 友军中心 AOE（援军式治疗/增幅）：点选射程内友军，以该友军为中心铺面积
				targeting_mode = "skill_aoe_unit"
				attackable = targeting.heal_targets_in_range(selected, rng, targeting.range_pattern_of_skill(def, selected))
				board.highlight_cells(targeting.range_cells_for_targets(rng, [selected], targeting.range_pattern_of_skill(def, selected)), GridBoard.HL_RANGE_HEAL)
				board.highlight_cells(attackable.keys(), GridBoard.HL_HEAL)
			else:
				targeting_mode = "skill_heal"
				attackable = targeting.heal_targets_in_range(selected, rng, targeting.range_pattern_of_skill(def, selected))
				board.highlight_cells(targeting.range_cells_for_targets(rng, [selected], targeting.range_pattern_of_skill(def, selected)), GridBoard.HL_RANGE_HEAL)
				board.highlight_cells(attackable.keys(), GridBoard.HL_HEAL)
		"self":
			# 方向性自身技（巨浪/混元脚/突刺，line/line_wide）：两步式——先选自身四向之一（红选项格），
			# 悬停某向即预览该向范围，点方向格即转向施放（_cast_skill 按点击格定向）。
			# 非方向自身面积技（旋风斩等）：进 TARGETING 即铺"footprint 各格面积并集"预览 + 命中预估，左键任意处确认；
			# 非面积自身技（锐意/源罡气等纯 buff 技）不铺面积、不预估，左键任意处直接施放
			var own := board.world_to_grid(selected.position)
			if targeting.is_directional_skill(def):  # line/line_wide 面积技 + dash_strike 突破类（2026-11-19）
				targeting_mode = "skill_aoe_self_dir"
				paint_weak = true  # 方向技仍以敌人为生效对象：保留"任何方向都打不到"的弱高亮反馈
				_self_dir_options = targeting.self_dir_option_cells(selected)
				board.highlight_cells(_self_dir_options, GridBoard.HL_ATTACK)
			else:
				targeting_mode = "skill_aoe_self"
				if targeting.is_area_skill(def):
					paint_weak = true  # 自身面积伤害技（旋风斩）：面积打不到的敌人仍给弱高亮反馈
					board.highlight_cells(targeting.aoe_area_cells(selected, def, own).keys(), GridBoard.HL_ATTACK)
					_aoe_bar_preview(own)  # 血条预览取代中央弹窗（2026-11-09 改版），静态不随悬停变化
				else:
					# 纯自身技（列阵/紧急补给等非面积 buff/治疗，2026-12-02 交互引导补齐）：此前进入
					# TARGETING 后棋盘零引导，玩家不知道还需第二次点击。铺自身 footprint 绿高亮 +
					# 注入 attackable（整包赋值走 setter → 同步可点标记层 = 锁定角标/脉冲环，
					# 与补给选人同一"这格能点"语言，颜色口径见 _sync_attackable_marks）；提示条专属
					# 文案见 top_bar.refresh_hint 的 skill_aoe_self 分支 + texts.json 新键。
					# 清理零新增：右键回普攻/_finish_action/_deselect 均已有清高亮 + 重 attackable 链
					var own_marks := {}
					for c: Vector2i in selected.footprint_cells():
						own_marks[c] = selected
					attackable = own_marks
					board.highlight_cells(own_marks.keys(), GridBoard.HL_HEAL)
		"unit_enemy_cell":
			# 单位中心（逐格射程判定）：敌方单位每个 footprint 格单独判"施法者边缘距离→该格 ≤ 射程"，
			# 只有射程内的格子可点（大单位可能只有边缘格可点）；面积中心 = 实际点击的那格，不再是目标锚点
			targeting_mode = "skill_aoe_unit"
			attackable = targeting.aoe_unit_targets_in_range(selected, rng, targeting.range_pattern_of_skill(def, selected))
			paint_weak = true
			_targeting_range_cells = targeting.range_cells_for_targets(rng, [selected], targeting.range_pattern_of_skill(def, selected))
			board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
			board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		"cell_ground":
			# 落点中心（攻击技）：合法落点即范围（红高亮，含敌方占格——点敌人脚下放 AOE），悬停落点面积紫预览
			targeting_mode = "skill_aoe"
			paint_weak = true
			_aoe_landing_hl = GridBoard.HL_ATTACK
			aoe_landing = targeting.aoe_landing_cells(board.world_to_grid(selected.position), rng, selected.size, \
				targeting.range_pattern_of_skill(def, selected), selected.team)
			board.highlight_cells(aoe_landing.keys(), _aoe_landing_hl)
		"cell_empty":
			# 落点中心（阶段 C 召唤预留）：严格空格（任何单位占格都不可点），绿色高亮
			targeting_mode = "skill_aoe"
			_aoe_landing_hl = GridBoard.HL_HEAL
			aoe_landing = targeting.aoe_landing_cells(board.world_to_grid(selected.position), rng, selected.size, \
				targeting.range_pattern_of_skill(def, selected), "", false)
			board.highlight_cells(aoe_landing.keys(), _aoe_landing_hl)
		_:
			push_error("未知技能 target: " + target_kind + "（技能 " + str(def.get("id", "?")) + "）")
	# "射程外敌人占格"暗红棕弱高亮：语义 = "想打但够不着的敌人"，只在与敌人交互的技能上有意义
	# （单体/落点 AOE/自身方向技/自身面积伤害技）；自身纯 buff（列阵）、治疗/增幅、召唤等
	# 选取与生效对象均非敌人的技能不铺——修复列阵选目标时敌人被高亮的问题（2026-11-21）
	if paint_weak:
		# 方向技的面积排除集 = 四向并集（任一向够得着的敌人都不算"打不到"），由调用方预计算传入
		var weak_area := {}
		if targeting_mode == "skill_aoe_self_dir":
			var own_cell := board.world_to_grid(selected.position)
			for d: Vector2i in Targeting.DIRS4:
				for c: Vector2i in targeting.aoe_area_cells(selected, active_skill, own_cell, d):
					weak_area[c] = true
		_targeting_weak_cells = targeting.weak_target_cells(selected, active_skill, attackable, aoe_landing, weak_area)
		board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
	else:
		_targeting_weak_cells = []
	# 2026-12-02 交互重构：抽屉保持升起——它是行动区（待机钮/技能换选都在右区），
	# 单体预告与范围血条预览由 forecast 避让抽屉定位（_show_forecast_avoiding）不遮挡
	_set_state(State.TARGETING)
	_sync_casting_indicators()   # targeting_mode 原地变更（skill_*）不经 _set_state 语义迁移，显式补调


## 技能结算（阶段 A 接线后 = 薄编排）：资源与状态边界在此，效果执行全部委托 executor：
## AOE 射程防御校验 → 扣 MP → busy 冻结 → 面向目标 → executor.execute() 按 effects 顺序逐条结算
## → 计冷却 → _finish_action 收尾。演出节奏与反击规则由 executor 效果函数保持（与接线前逐条一致）：
## damage 与普攻同节奏（正手 → 0.5s → 反击判定 → 0.4s），远程打近战敌人够不着 = 无反击；
## heal 绿字 + 0.5s；aoe 逐个敌人 0.25s 间隔再停 0.3s——两者均不触发反击，满血目标照扣 MP/冷却（点选即承诺）
func _cast_skill(caster: Unit, def: Dictionary, target: Variant) -> void:
	var sid: String = str(def.get("id", ""))
	# aoe 射程防御校验：self 中心恒成立；cell 落点与 unit 点击格按"格到施法者 footprint 最近边缘距离"
	# 校验（与逐格可点判定同口径）；AI 的 unit 模式传目标单位，按 footprint 边缘距离（Rules.unit_distance，
	# 与 AI 走位判定同口径）。若因敌方寻路失败等边界落在射程外，直接放弃施法——不扣 MP、不进冷却、不卡 busy
	if targeting.is_area_skill(def):
		var mode: String = targeting.center_mode_of(def)
		if mode == "self":
			pass  # 自身中心：无需选格，恒合法（镂空形状不含自身格，不做覆盖校验）
		elif mode == "unit" and target is Unit:
			var tu: Unit = target
			if not targeting.can_hit_unit(caster, int(def.get("params", {}).get("range", 1)), targeting.range_pattern_of_skill(def, caster), tu):
				return
		elif mode == "cell":
			var check_center: Vector2i = target
			var cover := Rules.pattern_cover_cells(caster.anchor_cell(), caster.size,
				int(def.get("params", {}).get("range", 1)), targeting.range_pattern_of_skill(def, caster), board)
			if not cover.has(check_center):
				return
	# 扣除法力：按钮层已按 MP 禁用，这里是双保险；不足直接放弃施法
	# consume_all_mp（紧急补给）：耗全部当前 MP 回等量 HP——先记录消耗额（结算/预估经 caster.mp_spent_this_cast 读取）再扣
	var consume_all := bool(def.get("params", {}).get("consume_all_mp", false))
	var cost: int = caster.mp if consume_all else int(def.get("params", {}).get("mp_cost", 0))
	caster.mp_spent_this_cast = cost
	if not caster.spend_mp(cost):
		caster.mp_spent_this_cast = 0
		return
	# 悔棋快照（2026-11-26）：MP 扣减成功后、busy 前拍——施法失败（未扣）不拍，杜绝"伪行动"快照
	# （2026-11-29 行动段合并：本段已移动过则跳过——移动帧即"该行动之前"，防中间帧重建刷移动力）
	_undo_capture_merged(text_db.plain("ui.undo.skill", {"name": str(def.get("name", sid))}), caster.moved_cells)
	caster.acted = true  # 威压判定用：本行动段已施技（放弃施法的早退口在此之前，不置标记；upkeep 结算后复位）
	busy = true
	hud.hide_info_panel()  # 技能演出同普攻（2026-11-06）：演出期间收起底部角色信息抽屉，不挡对战表现区
	forecast.hide()  # 同步收起预伤害面板（与普攻同理由：演出全程面板仍悬在顶部，挡技能表现）
	_aoe_preview_clear()  # 释放开始清范围血条预览（预览态填充段让位给真实结算）
	# 施法时面向目标：aoe = 中心格（self 中心与自身同格，face_toward 零差值不转向）；
	# 方向性自身技（巨浪类）target 为所选方向格——按方向向量直接定向（面积函数读 caster.facing，
	# 击退等效果同向）；自身非面积技（锐意/源罡气等 buff 技，target=null）面向不变
	if targeting.is_area_skill(def):
		if targeting.center_mode_of(def) == "self" and targeting.is_directional_skill(def) and target is Vector2i:
			caster.face_dir(targeting.dir_vec_for_option_cell(caster, target))
		else:
			caster.face_toward(targeting.aoe_center_cell(caster, def, target))
		# 释放推镜（2026-11-09 改版）：范围技镜头移向范围中心（fire-and-forget，与演出并行；
		# self 中心 = 施法者自身，安全区内自然不动）
		_focus_camera_on_pos(board.grid_to_world(targeting.aoe_center_cell(caster, def, target)))
	elif targeting.is_directional_skill(def) and target is Vector2i:
		caster.face_dir(targeting.dir_vec_for_option_cell(caster, target))  # dash_strike 突破类按选项格定向
		if caster.team == TEAM_ENEMY:
			# 突进类落点在屏外时镜头先对过去（口径同普攻出手聚焦；屏内 no-op）
			var dash_d := _focus_camera_on_pos(board.grid_to_world(target))
			if dash_d > 0.0:
				await get_tree().create_timer(dash_d + 0.01).timeout
	elif target is Unit:
		caster.face_toward(board.world_to_grid((target as Unit).position))
		if caster.team == TEAM_ENEMY:
			await focus_camera_on_pair(caster, target)  # 单体技出手聚焦（AoE 分支上方已聚焦范围中心）
	# 批次③：技能宣告（吟唱）动作（无动画层零副作用）；打击型技能（伤害类 fx，见 SkillExecutor
	# .fx_deals_damage）施法方叠加 cast_strike 挤压-释放形变（2026-12-05：预蓄压缩→释放帧拉伸→
	# 归位，锚定 cast 命中帧 = 伤害结算帧）——治疗/buff/位移技传空串，维持 cast 无形变原状
	caster.play_action("cast", Vector2.ZERO, "cast_strike" if SkillExecutor.fx_deals_damage(def) else "")
	vfx.spawn_skill_banner(caster.position, str(def.get("name", "技能")))  # 技能名宣告横幅
	# 效果结算：effects 列表顺序即时点（首条 = 释放前，末条 = 释放后）；致死清理与面板刷新走 executor 信号
	await executor.execute(caster, def, target)
	_camera_push_release()  # 推镜还原（2026-12-01 起确认不再推镜，基线恒空则零操作；机械保留）
	# 医药世家（阿洁）：释放技能后治疗半径内气血比例最低友方（含治疗技本身也触发——"释放技能后"）
	if abilities != null and is_instance_valid(caster) and caster.hp > 0:
		var post_heal: Dictionary = abilities.post_skill_heal(caster)
		if not post_heal.is_empty() and post_heal["amount"] > 0:
			vfx.spawn_heal_text(post_heal["unit"].position, post_heal["amount"])
			hud.refresh_panel_if_showing(post_heal["unit"])
	# 冷却从释放当回合开始计
	if is_instance_valid(caster):
		caster.cooldowns[sid] = int(def.get("params", {}).get("cooldown", 1))
	# 武术家再行动：用技能后本回合可再次行动（伤害-50%，每回合1次）
	# 授予在 _finish_action 之前：收尾会把 moved 置 true，再行动单位随后复位可重新点选
	var re_action := abilities != null and is_instance_valid(caster) and abilities.grants_re_action(caster)
	if re_action:
		caster.re_action_used = true
		caster.re_action_pending = true
		caster.moved_cells = 0  # 分段判定（与奇袭再行动同口径）：新行动段重新累计移动格数
	_finish_action(caster)
	if re_action and is_instance_valid(caster):
		caster.moved = false
		caster.refresh_tint()
		hud.compose_hint(text_db.plain("ui.main.hint.re_action"))


## 阵亡清理：列表中 hp<=0 单位移除出列。有动画层先播 death、延迟出列（演出看得完）——
## 延迟期间尸体仍留在 units 占格：死亡动画播完前，任何单位（移动/击退/AI）都进不了该格，
## 播完才 erase + queue_free，杜绝"尸体还在倒地、下一个单位已站上同格"的重合；
## 静态回退（色块/静态贴图）无演出，立即释放。dying 标记防多路 dead_cleanup 信号重复进队列
func _remove_dead(list: Array) -> void:
	for u: Unit in list:
		if not is_instance_valid(u) or u.hp > 0 or u.dying:
			continue
		if supply != null:
			supply.on_unit_died(u)  # 辎重通报（批次①）：敌方悬赏入账 / 我方进复阵冷却队列——死亡唯一汇聚点，守卫后单次触发
			if u.team == TEAM_PLAYER and game_manager != null \
					and (game_manager.objectives.get("must_survive", []) as Array).has(u.unit_name):
				supply.respawn_blocked[u.character_id] = true  # 目标名单单位阵亡即败：禁复阵（方案 §1.4）
		if u.team == TEAM_PLAYER and u.character_id != "":
			# 星级挑战"无人阵亡"未复活计数（2026-11-27）：复阵重建时递减（_do_supply_place），
			# 悔棋随快照还原（serialize_battle_state 同出口）；取 character_id 为键——复阵按 id 重建天然对齐
			player_fallen[u.character_id] = int(player_fallen.get(u.character_id, 0)) + 1
		hud.refresh_panel_if_showing(u)
		if _enemy_view == u:
			_clear_enemy_view_state()  # 查看中的敌人阵亡：查看层数据随尸体出列
		if event_runner != null:
			event_runner.notify_unit_died(u)  # 关卡事件 unit_died 入队（只入队；播出走 _finish_action 的 drain，不在结算协程内重入）
		if u.has_animation():
			u.dying = true
			_dying_count += 1
			u.play_action("death")
			_spawn_death_fx(u)  # 死亡动画一开始就绽放烟团（覆盖倒地过程），不等出列
			_defer_free_unit(u)
		else:
			u.dying = true  # 同帧多路 dead_cleanup 信号防重复：静态分支立即释放，dying 挡二次进队列
			units.erase(u)
			_spawn_death_fx(u)  # 静态单位（色块/无动画）无倒地演出：出列瞬间直接烟团消散
			u.queue_free()
	if threat_zone_on:
		_update_threat_cells()  # 危险区数据来源变化（阵亡）：重算缓存，可见重绘随行动收尾/回合切换的自然出口完成


## 延迟释放（批次③）：death 动画播完再出列 + queue_free；场景可能已重载，is_instance_valid 兜底
func _defer_free_unit(u: Unit) -> void:
	await get_tree().create_timer(0.9).timeout
	if is_instance_valid(u):
		units.erase(u)
		u.queue_free()
	_dying_count = maxi(0, _dying_count - 1)
	_refresh_undo_button()  # 尸体出列 = 悔棋钮守卫条件（dying_count==0）的变化点：刷新一次（2026-11-29 修
	# "新回合悔棋灰钮需先点单位"——旧实现出列后无任何刷新，按钮滞留"演出中禁用"旧态，下一次交互才恢复）


## 等待阵亡演出全部出列（回合边界基准帧拍摄前置）：快照会把演出中尸体原样存进战场
## （同 save_system 守卫口径，基准帧/存档共一条序列化出口），尸体未出列时拍的帧会把尸体永久重建。
## busy 由调用方持有：等待窗口内输入冻结，玩家行动不会插队到基准帧之前拍帧
func _await_dying_cleared() -> void:
	var frames := 0
	while dying_count() > 0 and frames < 180:  # 3s 兜底防计数泄漏死等（正常 0.9s 出列）
		await get_tree().process_frame
		frames += 1


## 死亡烟团特效（ronin-effect 烟团消散序列帧，加法混合黑底不遮挡场景）：
## z=2 盖过单位贴图与血条（0/1）、低于棋盘角标/光标/标记（2~4）；尺寸按体型分档
func _spawn_death_fx(u: Unit) -> void:
	var fx := DeathFx.create(self, u.global_position, 0.75 if u.size < 2 else 1.15)  # 大型单位（size≥2，即 Boss 档）放大
	fx.z_index = 2


## 阵亡演出中的尸体数（>0 = 有尸体占格待出列）——保存按钮守卫用（dying 尸体不入档）
func dying_count() -> int:
	return _dying_count


## 事件撤退（2026-11-28 关卡事件系统，方案 §4.6 + 拍板 ③）：
## 演出性离场 ≠ 阵亡——与 _remove_dead 的差异清单（逐项评审对照点）：
##   不通报：辎重入账 / player_fallen 星挑战阵亡计数 / 死亡类天赋通报（奇袭·邪恶天才）/ 复阵冷却
##   无 dying 演出延迟：立即出列释放格子（可选 fx_id 烟团）
## 判负口径 = 阵亡（拍板 ③）：出列后 judge 的 must_survive / kill_units 按"失踪"自然生效，
## 此处触发一次胜负重判——撤退 must_survive 单位即终局（事件播出中自动推迟到 drain 末尾
## 统一判定：事件完整播完才弹终局弹窗，2026-11-29）。
func _retreat_unit(u: Unit, fx_id := "") -> void:
	if not is_instance_valid(u):
		return
	if u == selected:
		_deselect()
	if _enemy_view == u:
		_clear_enemy_view_state()
	if fx_id != "":
		var fx := DeathFx.create(self, u.global_position, 0.75 if u.size < 2 else 1.15)
		fx.z_index = 2
	units.erase(u)
	u.queue_free()
	if threat_zone_on:
		_update_threat_cells()
	_check_victory()


## 行动完毕收尾（普攻与技能共用，避免两处漂移）：
## moved=true + 置灰 → 清 attackable/aoe_landing → 清高亮 → 复位 busy → 回 IDLE → 胜负判定
## 注意：busy 必须先复位再 _reset_interaction()——后者会刷新悔棋/危险区按钮，
## 顺序反了会把"演出中禁用"残留到行动结束后（悔棋取消后再攻击按钮永灰的实报根因）
## 弓骑兵：行动后若仍有剩余移动力 → 进入突击移动态（moved 复位 + canto 标记，可移动但不可攻击/技能）
func _finish_action(u: Unit) -> void:
	if is_instance_valid(u):
		if u.hp > 0:
			action_end_upkeep(u)  # 行动结束结算（DoT/治疗光环）先于置灰，同步执行读到终态
		u.moved = true
		u.refresh_tint()
		hud.refresh_panel_if_showing(u)  # 面板状态更新为"已行动"
		if u.hp > 0 and u.raid_grant_pending:
			# 奇袭（曹德）：造成击杀后再行动（cooldown 回合 1 次，冷却在回合开始递减）
			u.raid_grant_pending = false
			u.moved = false
			u.moved_cells = 0  # 分段判定（2026-11-27 口径调整）：再行动开启新移动段，奔袭/不动增幅/冲锋击退重新累计，不继承上一段
			u.refresh_tint()
			hud.compose_hint("奇袭：造成击杀，可再次行动")
	if abilities != null and is_instance_valid(u) and u.hp > 0 and u.team == TEAM_PLAYER \
			and abilities.bonus_move_remaining(u) > 0:
		u.moved = false
		u.canto = true
		u.refresh_tint()
		hud.compose_hint(text_db.plain("ui.main.hint.bonus_move",
			{"n": abilities.bonus_move_remaining(u)}))
	attackable = {}
	aoe_landing = {}
	if board != null:
		board.clear_highlights()
	# 关卡事件：unit_died 等在结算内部入队的触发于此播出（busy 仍持有，播完再复位——
	# 对话框开着期间输入保持冻结；drain 自管 busy，此处还原 false 即终态）
	if event_runner != null:
		await event_runner.drain()
	_refresh_capture_point_marks()  # 辎重表现批次：行动/事件（召唤·撤退）改变占位格局 → 三态角标即时跟进
	busy = false
	_reset_interaction()
	_check_victory()
	if game_manager != null and not game_manager.game_over:
		_offer_position_swap(u)  # 异界来者（主角）：行动结束免费换位提示（无候选 = 零操作）


## 异界来者（主角）：行动结束后若有可换位候选，进入换位目标选择——免费、可选、右键取消；
## 仅玩家单位提示（AI 单位不触发）；候选 = 菱形2格内 1×1 存活单位（ability_resolver.swap_candidates）
func _offer_position_swap(u: Unit) -> void:
	if abilities == null or not is_instance_valid(u) or u.hp <= 0 or u.team != TEAM_PLAYER:
		return
	if state != State.IDLE:  # 收尾正常回 IDLE；交互被占用（异常流程）时不抢
		return
	var cands: Array = abilities.swap_candidates(u)
	if cands.is_empty():
		return
	selected = u
	u.set_selected(true)
	attackable = {}
	for c: Unit in cands:
		attackable[c.anchor_cell()] = c
	targeting_mode = "swap"  # 先置模式再同步：标记层按模式选色（swap = 红，候选含敌我统一红）
	_sync_attackable_marks()  # 下标写入不走 setter，显式同步（候选可点单位均显示锁定角标）
	# 范围显示与候选判定同口径（swap_radius）：橙 = 菱形可达范围（纯展示），红 = 可换位目标盖顶
	var radius := abilities.swap_radius(u)
	targeting_range = radius
	_targeting_range_cells = targeting.range_cells(u.anchor_cell(), radius)
	active_skill = {}
	board.clear_highlights()
	_paint_threat_zone()
	board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)  # 橙 = 换位菱形范围
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)  # 红 = 可换位目标
	hud.compose_hint("异界来者：点击范围内单位交换位置 · 右键取消")
	_set_state(State.TARGETING)


## 异界者换位执行：双方互占对方格子（候选限 1×1，落点恒合法），面向各朝对方来向
func _do_position_swap(a: Unit, b: Unit) -> void:
	if not is_instance_valid(a) or not is_instance_valid(b) or b.hp <= 0:
		_reset_interaction()
		return
	_undo_capture_merged(text_db.plain("ui.undo.swap"), a.moved_cells)  # 悔棋快照（2026-11-26）：换位提交前拍（须在 busy=true 之前——capture 守卫 busy）；2026-11-29 行动段合并：换位者本段已移动过则跳过（同攻击刷移动力漏洞）
	busy = true
	var a_cell := board.world_to_grid(a.position)
	var b_cell := board.world_to_grid(b.position)
	vfx.spawn_skill_banner(a.position, "异界来者")
	a.position = board.grid_to_world(b_cell)
	b.position = board.grid_to_world(a_cell)
	a.face_toward(a_cell)
	b.face_toward(b_cell)
	hud.refresh_panel_if_showing(a)
	hud.refresh_panel_if_showing(b)
	await get_tree().create_timer(0.3).timeout
	_refresh_capture_point_marks()  # 2026-12-01 拍板⑥：换位改占位 → 持有即时结算跟进（含刷新前的落账）
	busy = false  # 先解冻再重置交互：让 _reset_interaction 的按钮刷新读到非 busy 终态
	_reset_interaction()  # 含危险区重铺（换位改变了占位格局）


## 回合开始生命恢复（2026-11-28：时点与 MP 恢复对齐——敌/我回合开始统一结算，满血也飘 +N 绿字
## （每回合恒有表现）；heal 自身封顶 max_hp 不溢出；阵亡单位（hp≤0/尸体未出列）跳过，防"复活"）
## 2026-11-29 起兼任"回合开始复位"：acted（威压判定）与 overawe_triggers（威压每回合 2 次）在此清零——
## 放在 hp_regen 早退之前，无生命恢复的单位同样复位
func _turn_start_regen(u: Unit) -> void:
	if not is_instance_valid(u) or u.hp <= 0:
		return
	u.acted = false
	u.overawe_triggers = 0
	if u.hp_regen <= 0:
		return
	u.heal(u.hp_regen)
	vfx.spawn_heal_text(u.position, u.hp_regen)
	hud.refresh_panel_if_showing(u)


## 行动结束结算（同步，无 await；玩家与 AI 共用——普攻/技能收尾 _finish_action、
## 玩家待机、AI 纯移动收尾都会走到）：
## ① 火炎 DoT：dot_damage 快照伤害结算并消耗 DoT buff（触发即移除，不跨多次行动）
## ② buff 衰减：tick_buffs 剩余回合 -1（2026-11-08 起 buff 时钟 = 携带者自己的行动数，
##    替代旧的"队伍回合开始统一衰减"——1 回合减益精确覆盖"下一次行动"，未被行动消耗的增益不再随回合空转浪费；
##    2026-11-21 起自施 buff 首拍保护：携带者自施的 buff 跳过本次衰减，"1 回合"自施增益活到下一个敌方阶段）
## ③ 医师支援天赋：恢复周围友方（ability_resolver.action_end_heal）
## ④ 威压（张奇，2026-11-29 v8）：行动结束停留在其十字3格内的敌方——本行动段攻击/施技过 →【碎甲】，
##    未攻击 → MP-2（每张奇每回合最多 2 次）；全部结算后复位 acted（待机/纯移动 = 未攻击，照样被扣 MP）
## ⑤ 到格触发判定（拍板⑦，2026-11-29）：行动完成后入队 unit_reached_cell 匹配——
##    "抵达目标格"以整个行动结束为时点（攻击/技能/待机/AI 纯移动收尾后），不再移动一落点即触发
##（生命恢复 2026-11-28 起迁「回合开始」统一结算，与 MP 恢复同时点，见 _turn_start_regen——
##  满血也飘 +N 表现；行动结束此处不再重复回血）
func action_end_upkeep(u: Unit) -> void:
	if not is_instance_valid(u) or u.hp <= 0:
		return
	var dot := u.dot_damage()
	if dot > 0:
		vfx.spawn_damage_text(u.position, dot)
		u.take_damage(dot)
		u.clear_dot()
		vfx.flash_hit(u)
		hud.refresh_panel_if_showing(u)
		if u.hp <= 0:
			if abilities != null:
				abilities.notify_deaths([u], null)  # DoT 致死无归属：只计邪恶天才友方死亡，不触发奇袭
			_remove_dead([u])
			return  # 阵亡：不再衰减/触发恢复/治疗光环
	u.guard_used = false  # 护卫承伤每回合 1 次：行动结束复位，下一轮敌方阶段可再承伤（框架默认规则页）
	u.tick_buffs()  # 行动结束 = buff 时钟走 1 拍
	if abilities != null:
		for h: Dictionary in abilities.action_end_heal(u):
			var healed: Unit = h["unit"]
			if is_instance_valid(healed) and h["amount"] > 0:
				vfx.spawn_heal_text(healed.position, h["amount"])
				hud.refresh_panel_if_showing(healed)
		for src_pair: Array in abilities.overawe_sources_for(u):
			abilities.apply_overawe(src_pair[0], u, src_pair[1])
	u.acted = false  # 威压已结算（含未攻击被扣 MP 的情形），行动段标记复位
	if event_runner != null and u.hp > 0:
		# 到格触发（拍板⑦，2026-11-29 由"移动出口即时查"改为"行动后判定"）：单位完成一个行动
		# （普攻/技能收尾、待机、AI 纯移动收尾都汇聚于此）后才判定抵达目标格——只入队，
		# 播出走各行动出口的 drain（_finish_action / 待机 / AI 步间）；移动中不再即时触发
		event_runner.notify_unit_settled(u)


## 行动槽「待机」钮 -> 本回合行动完毕，回 IDLE（2026-12-02 四期：待机入口移至右下大按钮，
## 守卫不变：SELECTED 下达；技能目标选择中先「取消」退回选中再待机）
func _on_wait_pressed() -> void:
	if not can_standby_now():
		return
	_undo_capture_merged(text_db.plain("ui.undo.wait", {"name": selected.unit_name}), selected.moved_cells)  # 悔棋快照（2026-11-26）：待机提交前拍；2026-11-29 行动段合并：本段已移动过则跳过（否则悔回"移动后待机前"满移动力复活）
	selected.canto = false                # 弓骑兵突击移动态结束
	selected.re_action_pending = false    # 待机放弃再行动的减伤窗口
	selected.moved = true
	selected.refresh_tint()
	action_end_upkeep(selected)           # 待机也是行动结束：火炎 DoT / 医师支援光环照常结算（内含到格判定入队）
	hud.update_info_panel(selected)
	if event_runner != null:
		await event_runner.drain()        # 到格触发等行动结束事件于此播出（drain 自管 busy；终局判定在 drain 末尾统一 flush）
	_refresh_capture_point_marks()  # 2026-12-01 拍板⑥：待机收尾补持有即时结算（攻击/技能走 _finish_action 已含）
	_reset_interaction()


## TARGETING 状态悬停：按 targeting_mode 分派预估预览
## 普攻/伤害/治疗：悬停高亮目标时显示双方预估卡片；aoe：悬停落点时重绘高亮（可点色盖顶 + 十字紫波及预览）并显示命中预览
## SELECTED 状态悬停：移动路径预览（见 _update_move_preview，Stage 2.6）
## 格子白框不进悬停链（11-01 改版）：仅点击停放/转移，见 _handle_left_click；地块信息签同为点击触发
func _handle_hover() -> void:
	if board == null:
		return
	if _overview:
		return  # 俯瞰下交互冻结：不弹路径预览/悬停预估（点选拦截在 _handle_left_click 顶层）
	if busy:
		return  # 演出/补间进行中（2026-11-06）：悬停预览全暂停——状态仍停在 TARGETING，不拦截会把已收起的预伤害面板/路径预览重新弹出，挡住对战表现
	var cell := board.world_to_grid(get_global_mouse_position())
	_cursor_on_game_over()  # 终局兜底清理（常显层归零）
	if state == State.SELECTED and selected != null:
		# 移动路径预览：悬停可达格时用 HL_PATH 铺出现算路径 + 落位 footprint 轮廓（1×1 也生效）
		_update_move_preview(cell)
		return
	if state != State.TARGETING or selected == null:
		return
	if targeting_mode == "skill_aoe_self":
		return  # 自身中心：预览静态（自身十字已铺，血条预览在进 TARGETING 时注入），不随悬停变化
	if targeting_mode == "skill_aoe_self_dir":
		# 自身方向技（巨浪类）：悬停某方向选项格 → 沿该向预览范围（紫，与结算同函数）+ 命中单位血条预览；
		# 红选项格恒铺（可点集），非选项格清预览。分层铺序：暗红棕 WEAK 垫底 → 紫预览 → 红选项盖顶
		board.clear_highlights()
		_paint_threat_zone()
		board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
		var dv := targeting.dir_vec_for_option_cell(selected, cell)
		if dv != Vector2i.ZERO:
			var own := board.world_to_grid(selected.position)
			board.highlight_cells(targeting.aoe_area_cells(selected, active_skill, own, dv).keys(), GridBoard.HL_AOE)
			_aoe_bar_preview(own, dv)  # 血条预览取代中央弹窗（2026-11-09 改版）
		else:
			_aoe_preview_clear()
		board.highlight_cells(_self_dir_options, GridBoard.HL_ATTACK)
		return
	if targeting_mode == "skill_aoe_unit":
		# 单位中心：悬停某格时以该格为十字中心预览命中格 + 命中单位血条预览（扫过大单位各格时预览跟着动）。
		# 分层铺序：橙射程区 → 暗红棕射程外敌格 → 紫十字 → 红可点集盖顶（红集恒等于可点集；
		# 紫只在"不可点的波及格"可见，与可点红互不混淆）；危险区恒垫底
		board.clear_highlights()
		_paint_threat_zone()
		board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
		board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
		if attackable.has(cell):
			# 紫色预览 = _aoe_area_cells 面积集（unit 模式=点击格单十字），与结算同一函数
			board.highlight_cells(targeting.aoe_area_cells(selected, active_skill, cell).keys(), GridBoard.HL_AOE)
		board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		if attackable.has(cell):
			_aoe_bar_preview(cell)  # 血条预览取代中央弹窗（2026-11-09 改版）
		else:
			_aoe_preview_clear()
		return
	if targeting_mode == "skill_aoe":
		# 落点中心：landing（红=攻击技 / 绿=召唤预留）恒等于可点集；悬停落点的面积波及用紫色预览（可点色盖顶同理），WEAK 垫底，危险区恒垫底
		board.clear_highlights()
		_paint_threat_zone()
		board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
		if aoe_landing.has(cell):
			# 紫色预览 = _aoe_area_cells 面积集（cell 模式=落点单十字），与结算同一函数
			board.highlight_cells(targeting.aoe_area_cells(selected, active_skill, cell).keys(), GridBoard.HL_AOE)
		board.highlight_cells(aoe_landing.keys(), _aoe_landing_hl)
		if aoe_landing.has(cell):
			_aoe_bar_preview(cell)  # 血条预览取代中央弹窗（2026-11-09 改版）
		else:
			_aoe_preview_clear()
		return
	# 单位目标模式（2026-11-09 改版）：悬停不再弹预告——click1 锁定目标才出（见 _lock_target）；
	# 锁定后悬停其他格不动作：预告与镜头保持稳定，click2 点同一目标确认释放
	return


## 终局兜底：棋盘白框与地块信息签归零（悬停链每帧调用；对局进行中零操作——
## 白框现由点击出口停放/转移，见 _handle_left_click）
func _cursor_on_game_over() -> void:
	if game_manager == null or game_manager.game_over:
		board.set_cursor_cell(GridBoard.CURSOR_OFF)
		if tile_tip != null:
			tile_tip.unpin()


## 预估面板统一出口（2026-11-01 修闪动+遮挡）：去重 + 避让定位 + 幂等淡入。
## 调用方先完成内容更新（update_*）再进本函数；同一悬停格且面板已可见时直接跳过
## （鼠标在目标 footprint 内微动不再重播 120ms 淡入——这是原"闪动"的根源）。
## final_screen（2026-11-15 引入；2026-12-01 起无生产调用方传入）：历史口径为锁定目标时由调用方
## 传入镜头 force 居中后的确定性落点（vp/2）——补间启动后 camera.position 仍是旧值，机位换算出来的是
## 旧位置，避让判定失真；现锁定不再移镜，锁定路径按当前机位换算（即不传该参数，走下方默认公式）。
## 未传入时维持原行为，按当前机位换算（与 main._ensure_unit_visible 同公式）；
## 避让上下沿与底部抽屉同口径。
func _show_forecast_avoiding(cell: Vector2i, target_world: Vector2, final_screen := Vector2.INF) -> void:
	if camera == null:
		forecast.show()
		return
	if cell == _last_target_cell and forecast.panel != null and forecast.panel.visible:
		return
	_last_target_cell = cell
	var vp := get_viewport_rect().size
	var target_screen := final_screen if final_screen != Vector2.INF \
		else (target_world - camera.position) * camera.zoom + vp / 2.0
	# 底部避让：兜底下限；抽屉升起时按其生效高度（含尺度缩放）避让（+ 底边距 13）
	var drawer_h := DRAWER_BLOCK_H
	if hud != null and hud.info_window != null and hud.info_window.window.visible:
		drawer_h = maxf(drawer_h, hud.info_window.effective_drawer_h() + 13.0)
	forecast.place_avoid(target_screen, vp, drawer_h, 56.0 * camera.zoom.y)
	forecast.show()


## 移动路径预览（Stage 2.6）：SELECTED 悬停可达格时，用 HL_PATH（深色底+白点）铺——
## find_path 现算路径 + 目标 anchor 的 footprint 轮廓（1×1 也生效，轮廓=单格）；
## 离开可达格/取消时清空（恢复可达/可攻击高亮）。变化才重绘（_last_preview_cell 去重），棋盘小不做性能优化
func _update_move_preview(cell: Vector2i) -> void:
	if cell == _last_preview_cell:
		return
	_last_preview_cell = cell
	board.clear_highlights()
	_paint_threat_zone()
	if _enemy_view != null:
		# 查看敌人中：玩家路径预览挂起（视觉替换原则），只维持查看层三层高亮
		_paint_enemy_view()
		return
	# 蓝区同样铺并集 + 友军走廊补格（与 _select_unit 同一口径；点击判定仍用 reachable 锚点）；红攻击延伸区一并补回
	var move_cells := targeting.move_display_cells(reachable, selected)
	move_cells += targeting.friendly_corridor_cells(selected)
	board.highlight_cells(move_cells, GridBoard.HL_MOVE)
	board.highlight_cells(targeting.attack_range_extension(selected, reachable, move_cells), GridBoard.HL_ATTACK)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	if not reachable.has(cell):
		return
	var path := board.find_path(board.world_to_grid(selected.position), cell, selected.size, Rules.path_blocked(selected, units))
	board.highlight_cells(path, GridBoard.HL_PATH)
	var outline: Array[Vector2i] = []  # 落位 footprint 轮廓（size×size 全格）
	for dy in range(selected.size):
		for dx in range(selected.size):
			outline.append(Vector2i(cell.x + dx, cell.y + dy))
	board.highlight_cells(outline, GridBoard.HL_PATH)


# ---------------- 敌情可视化（2026-11-01）：查看敌人范围 + 危险区 ----------------
## 计算层全在 battle/threat_map.gd（口径与 AI 决策同源）；本段只管交互状态与绘制分层。

## 危险区当前是否应可见：仅由手动开关决定（2026-11-01 起敌人回合不再自动显示）
func _threat_display_active() -> bool:
	return threat_zone_on


## 危险区格缓存重算（不绘制）：全部存活敌人 移动∪攻击 威胁并集。
## 调用时机：开关打开 / 敌我回合开始 / 敌人阵亡且开关开着
func _update_threat_cells() -> void:
	_threat_cells = []
	if threat_map == null:
		return
	_threat_cells = threat_map.union_all(TEAM_ENEMY).get("cells", [])


## 危险区垫底重铺（幂等；当前不显示或格缓存空则零操作）。所有 clear_highlights 后的重绘出口
## 都要带它，保证"暗紫 = 全体敌人威胁并集"在悬停/状态切换前后不丢（与 _targeting_range_cells
## 补回同一模式）；单位目标层（蓝/红/橙）盖顶其上，语义分层不变
func _paint_threat_zone() -> void:
	if board == null or not _threat_display_active() or _threat_cells.is_empty():
		return
	board.highlight_cells(_threat_cells, GridBoard.HL_THREAT)


## 可点目标标记层同步（attackable setter 驱动，2026-11-15）：attackable 全量送 board 画锁定角标——
## 伤害/普攻模式存敌方、治疗/换位模式存友军，均应有"可点"动感反馈；不再按 team 过滤。
## 颜色随 targeting_mode：治疗技 / 纯自身技（skill_aoe_self，列阵/紧急补给选人引导，2026-12-02）
## = 亮绿（同治疗高亮语义），其余 = 攻击红；swap 候选含敌我统一用红。
## 标记层独立于 highlight_layer，悬停重绘 clear_highlights 不影响本层，无需随悬停补回
func _sync_attackable_marks() -> void:
	if board == null:
		return
	var cells: Array = []
	for c: Variant in attackable:
		var u: Unit = attackable[c] as Unit
		if u != null and is_instance_valid(u):
			cells.append(c)
	var col := GridBoard.COLOR_HEAL_MARK if targeting_mode == "skill_heal" or targeting_mode == "skill_aoe_self" \
		else Color(1.00, 0.34, 0.30)
	board.set_attackable_marks(cells, col)


## 查看敌人三层高亮补回（盖顶层）：蓝=敌人移动范围（完整）→ 红=攻击范围在移动区外的延伸格 →
## 红=从任一可达落点可攻击到的目标（盖顶，蓝区内的目标因此仍可见）。与玩家选中态同一两色呈现；
## 区间守卫的守卫区间改走独立叠加层（guard_layer）复合显示：琥珀内缩细框压在蓝/红之上，
## 不再与蓝红同层互遮（2026-12-01 修"金框被移动/攻击范围遮挡"——同层 set_cell 整格替换所致）
func _paint_enemy_view() -> void:
	if board == null or _enemy_view == null or not is_instance_valid(_enemy_view):
		return
	board.clear_guard()  # 自铺前清空：幂等重铺（悬停重绘/危险区开关）无残留
	board.highlight_guard_cells(_enemy_view_zone)
	board.highlight_cells(_enemy_view_landing, GridBoard.HL_MOVE)
	board.highlight_cells(_enemy_view_attack, GridBoard.HL_ATTACK)
	board.highlight_cells(_enemy_view_targets, GridBoard.HL_ATTACK)


## 进入查看敌人：算三层数据 → 危险区垫底 + 查看层盖顶（视觉替换玩家选中高亮；selected 不动，
## 右键/退出后恢复）→ 白框/抽屉/镜头避让走既有 view_unit_info 链。首次进入弹一次性图例气泡
func _enter_enemy_view(u: Unit) -> void:
	var t: Dictionary = threat_map.for_unit(u)
	_enemy_view = u
	# 蓝区 = 可达锚点的 footprint 并集（与玩家移动蓝区同口径，大单位显示与实体一致）
	_enemy_view_landing = targeting.move_display_cells(t["landing"], u)
	# 红区 = 攻击范围在移动区之外的延伸格（与玩家选中态同一两色呈现，口径仍 = eff_range 威胁）；
	# 落点格被 attack 覆盖的旧分层（先蓝后橙）改为扣集，蓝区完整可见
	var landing_set := {}
	for c: Vector2i in _enemy_view_landing:
		landing_set[c] = true
	var attack_ext: Array[Vector2i] = []
	for c: Vector2i in (t["attack"] as Dictionary).keys():
		if not landing_set.has(c):
			attack_ext.append(c)
	_enemy_view_attack = attack_ext
	_enemy_view_targets = _to_cell_array((t["targets"] as Dictionary).keys())
	# 琥珀区 = 守卫区间（仅 guard 且两角点已设置；与编辑器画布/AI 判定同口径，退化炮台无可视化对象）
	_enemy_view_zone = []
	if u.ai_type == "guard":
		_enemy_view_zone = threat_map.guard_zone(u)
	if not _enemy_view_zone.is_empty() and not _guard_view_legend_shown:
		_guard_view_legend_shown = true  # 一次性图例：守卫区间语义只在首次查看守卫时弹
		if hud != null:
			hud.show_legend("琥珀 = 守卫区间（不越出此矩形）｜蓝 = 移动范围｜红 = 攻击/目标")
	board.clear_highlights()
	_paint_threat_zone()
	_paint_enemy_view()
	hud.view_unit_info(u)  # 白框转移到该敌人 + 角色信息窗口整体升起（既有"查看"语义不变）
	_ensure_unit_visible(u)  # 抽屉遮挡避让


## 退出查看敌人：清层数据 → 重绘当前交互层（危险区垫底；SELECTED 恢复玩家移动/攻击高亮；
## 2026-12-02 三期：TARGETING/attack 恢复落位呈现 = 蓝区（行动原点可达集）+ 可攻击红盖顶）
func _exit_enemy_view() -> void:
	_clear_enemy_view_state()
	board.clear_highlights()
	_paint_threat_zone()
	if state == State.SELECTED and selected != null and is_instance_valid(selected):
		var move_cells := targeting.move_display_cells(reachable, selected)
		move_cells += targeting.friendly_corridor_cells(selected)
		board.highlight_cells(move_cells, GridBoard.HL_MOVE)
		board.highlight_cells(targeting.attack_range_extension(selected, reachable, move_cells), GridBoard.HL_ATTACK)
		board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	elif state == State.TARGETING and selected != null and is_instance_valid(selected) \
			and targeting_mode == "attack":
		_paint_post_move_layers()  # 落位呈现恢复（蓝区+红色延伸+可攻击盖顶/角标，同 _enter_post_move_attack 口径）


## 查看敌人层数据清零（重绘责任在调用方——各状态出口语义不同）；
## 守卫区间叠加层随数据一并清（琥珀细框生命周期 = 查看态；各非 _exit 出口如选中切换/敌人阵亡
## 直接调本函数，这里清一次即全覆盖，退出查看的金框不会滞留）
func _clear_enemy_view_state() -> void:
	_enemy_view = null
	_enemy_view_landing = []
	_enemy_view_attack = []
	_enemy_view_targets = []
	_enemy_view_zone = []
	if board != null:
		board.clear_guard()


## 裸 Array → Array[Vector2i]（Dictionary.keys() 返回无类型 Array，直赋类型化数组运行时报错）
func _to_cell_array(cells: Array) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c: Vector2i in cells:
		out.append(c)
	return out


## 顶栏危险区开关（toggle 按钮回调；按钮使能钳制在玩家回合 IDLE/SELECTED）。
## 打开 = 重算缓存并立即按当前状态全量重绘；关闭 = 清层后恢复当前交互层高亮
func _on_threat_zone_toggled(on: bool) -> void:
	threat_zone_on = on
	if board == null:
		return
	if on:
		_update_threat_cells()
	board.clear_highlights()
	_paint_threat_zone()
	if state == State.SELECTED and selected != null and is_instance_valid(selected):
		var move_cells := targeting.move_display_cells(reachable, selected)
		move_cells += targeting.friendly_corridor_cells(selected)
		board.highlight_cells(move_cells, GridBoard.HL_MOVE)
		board.highlight_cells(targeting.attack_range_extension(selected, reachable, move_cells), GridBoard.HL_ATTACK)
		board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	_paint_enemy_view()


## 回合切换（挂 game_manager.turn_changed）：
## 危险区完全由手动开关控制——回合切换不再自动铺开/清除（2026-11-01 按玩家要求移除"敌人回合自动显示"）；
## 开关开着时回合切换仅做威胁格重算 + 重绘（敌人已移动，快照必须刷新），开关关则零操作
func _on_turn_changed(turn: GameManager.Turn) -> void:
	_refresh_threat_button()
	_refresh_undo_button()  # 悔棋使能随回合切换刷新（2026-11-27 修灰按钮：原注释声称同链实际漏刷——敌我回合边界后按钮滞留旧态）
	if hud != null and hud.top_bar != null:
		hud.top_bar.sync_threat_button(threat_zone_on)
	if board == null or threat_map == null:
		return
	if threat_zone_on and (turn == GameManager.Turn.ENEMY or turn == GameManager.Turn.PLAYER):
		_update_threat_cells()
		board.clear_highlights()
		_paint_threat_zone()


## 结算伤害（main 侧入口）：冻结输入 → 交给 CombatResolver 分步演出（正手→反击→收尾信号）
## 编排本体在 battle/combat_resolver.gd；阵亡清理/面板刷新/行动收尾由信号回调 main 现有函数
func _do_attack(attacker: Unit, target: Unit) -> void:
	attacker.acted = true  # 威压判定用：本行动段已发动攻击（upkeep 结算威压后复位）
	_undo_capture_merged(text_db.plain("ui.undo.attack", {"name": attacker.unit_name}), attacker.moved_cells)  # 悔棋快照（2026-11-26）：普攻提交前拍（须在 busy=true 之前；AI 敌人回合被 capture 守卫跳过）；2026-11-29 行动段合并：本段已移动过则跳过——移动帧即"该行动之前"，防"移动后攻击前"中间帧重建出可再移动的单位（实报：悔棋到移动阶段移动力全额补全）
	busy = true
	hud.hide_info_panel()  # 对战演出期间收起底部角色信息抽屉（2026-11-06：抽屉会挡住对战表现区）；收尾 _finish_action 的 _reset_interaction 本就收起，无需恢复
	forecast.hide()  # 演出期间同步收起预伤害面板（离开 TARGETING 的自然隐藏点在 _finish_action 之后，演出全程会悬在画面顶部挡表现）
	_aoe_preview_clear()  # 释放开始清范围血条预览（防御性出口，正常普攻路径无预览）
	await focus_camera_on_pair(attacker, target)  # 出手聚焦：屏外交战对先平移到位（屏内 no-op）——敌方镜头外攻击不再"白震"
	# 推镜聚焦交战中点（2026-12-05 起敌我同口径——我方攻击也有可见聚焦）：与攻击演出并行，
	# 命中落地时推镜正好到位；落点由收尾 release 还原推入前机位，击杀档由 kill cam 并基线接管
	_camera_push_toward((attacker.position + target.position) * 0.5)
	await resolver.do_attack(attacker, target)
	_camera_push_release()  # 推镜还原回推入前机位（0.3s；击杀档 release 零操作——基线已被 kill cam 吸收）


# ---------------- 敌人回合 AI ----------------

## 结束回合按钮回调（2026-11-26：有未行动单位时改走确认弹窗）：
## 玩家回合 + 非 busy 前提下，统计存活且未行动的我方单位——非零则弹 ConfirmationDialog 询问
## （Enter 快捷键与按钮同出口，弹窗 exclusive 独占输入，Esc/取消即留在玩家回合）；
## 全部已行动或确认"仍要结束"才真正收尾进入敌人回合
func _on_end_turn_pressed() -> void:
	if game_manager == null or game_manager.game_over or busy:
		return
	if game_manager.current != GameManager.Turn.PLAYER:
		return
	if _undo_mode:
		return  # 悔棋态行动冻结：结束回合禁用（按钮已置灰，快捷键守卫兜底）
	var idle := 0
	for u in units:
		if is_instance_valid(u) and u.team == TEAM_PLAYER and u.hp > 0 and not u.moved:
			idle += 1
	if idle > 0:
		_ensure_end_turn_confirm()
		if _end_turn_confirm.visible:
			return  # 弹窗已开（Enter 连按兜底），不再叠一层
		_end_turn_confirm.dialog_text = text_db.plain("ui.end_turn.confirm.text", {"n": idle})
		_end_turn_confirm.popup_centered()
		return
	_do_end_turn()


## 结束回合确认弹窗（懒建一次，复用）：OK = 仍要结束，取消/关闭 = 留在玩家回合
func _ensure_end_turn_confirm() -> void:
	if _end_turn_confirm != null:
		return
	_end_turn_confirm = ConfirmationDialog.new()
	_end_turn_confirm.title = text_db.plain("ui.top_bar.end_turn")
	_end_turn_confirm.ok_button_text = text_db.plain("ui.end_turn.confirm.ok")
	_end_turn_confirm.cancel_button_text = text_db.plain("ui.end_turn.confirm.cancel")
	_end_turn_confirm.confirmed.connect(_do_end_turn)
	add_child(_end_turn_confirm)


## 结束回合收尾（原按钮回调主体）：重置选中/目标状态 → 进入敌人回合
func _do_end_turn() -> void:
	if game_manager == null or game_manager.game_over or busy:
		return
	if game_manager.current != GameManager.Turn.PLAYER:
		return
	# 关卡事件：玩家回合结束触发器（先于敌人回合；撤退计入判负等动作可在此终局，
	# drain busy 自管，终局则不进入敌人回合）
	if event_runner != null:
		event_runner.notify_turn("player", "end")
		await event_runner.drain()
		if game_manager.game_over:
			return
	# 收起辎重抽屉（用户口径：回合结束自动收起；直接结束与确认弹窗两条路径同出口）；
	# 同时清自动拉回标记：回合切换不属辎重取消流，下个回合不该替玩家拉起抽屉
	if supply_panel != null and supply_panel.is_open():
		supply_panel.close()
	_supply_drawer_auto = false
	# 关闭可能存在的选中/目标状态再进入敌人回合
	_reset_interaction()
	_run_enemy_turn()


## 敌人回合编排薄包装（Step 2.5 决策主体迁出至 ai/ai_controller.gd）：
## 前置（回合切换/按钮禁用/敌方冷却回蓝）与收尾（玩家侧回复/回合计数/按钮恢复）留在 main；
## AI 决策 await ai.run_enemy_turn()；终局时直接返回（与旧逻辑一致：冻结在 busy，按钮保持禁用）
func _run_enemy_turn() -> void:
	busy = true
	if _overview:
		_exit_overview()  # 敌人回合要看 AI 行动演出：俯瞰渲染立即换回（补间与 AI 并行，不阻塞）
	game_manager.start_enemy_turn()
	hud.refresh_turn_label()      # 回合计数切敌方配色（旧实现漏刷，敌方回合显示滞留玩家态）
	hud.objectives.show_turn_board(true)   # 回合弹板：敌方回合
	hud.end_turn_button.disabled = true
	hud.set_save_enabled(false)   # 敌人回合进行中禁止保存（busy 期快照无意义且会打乱 AI 时序）
	hud.set_load_enabled(false)   # 敌人回合进行中禁止读档（重载场景会与正在进行的 AI 协程冲突）
	# 进入敌方回合：解除我方"行动结束置暗"——我方单位本回合不再行动，置暗失去意义；
	# 且置暗会把血条组压到 0.45，拖累敌方回合内伤害预告血条等表现（预览段是血条子节点，随父级变暗）
	for u in units:
		if is_instance_valid(u) and u.team == TEAM_PLAYER and u.moved:
			u.moved = false
			u.refresh_tint()
	# 敌方回合开始：冷却推进 1 回合（最低 0）+ buff 衰减（与冷却同边界）+ 按玩家同款公式回蓝（含被动加成）——与玩家回合完全对称
	for e in units:
		if is_instance_valid(e) and e.team == TEAM_ENEMY:
			e.moved_cells = 0            # 敌方回合开始：能力支撑标记复位（冲锋步数/再行动/突击移动）
			e.re_action_used = false
			e.re_action_pending = false
			e.canto = false
			if e.raid_cooldown > 0:      # 奇袭冷却推进（每回合开始递减）
				e.raid_cooldown -= 1
			for sid: Variant in e.cooldowns:
				e.cooldowns[sid] = maxi(0, int(e.cooldowns[sid]) - 1)
			# buff 衰减已迁到各单位"行动结束"（main.action_end_upkeep，2026-11-08）——
			# buff 时钟 = 携带者行动数；此处只推进冷却与回蓝
			if e.max_mp > 0:
				e.restore_mp(ai.mp_regen_amount(e))
			_turn_start_regen(e)  # 生命恢复：与回蓝同时点（回合开始统一结算，2026-11-28）
	# 关卡事件：敌方回合开始触发器（busy 已由本函数持有，drain 自管还原）
	if event_runner != null:
		event_runner.notify_turn("enemy", "start")
		await event_runner.drain()
		if game_manager.game_over:
			return
	await ai.run_enemy_turn()
	if game_manager.game_over:
		return
	# 关卡事件：敌方回合结束触发器（turn_no 尚未 +1，语义 = 第 N 个敌回合收尾）
	if event_runner != null:
		event_runner.notify_turn("enemy", "end")
		await event_runner.drain()
		if game_manager.game_over:
			busy = false
			return
	# 敌人回合结束：回到玩家回合并重置行动标记
	game_manager.start_player_turn()
	game_manager.advance_turn()  # 一个完整敌我轮次结束，回合计数 +1
	if supply != null:
		var occ_income := _supply_occupied_income()
		_supply_occupied_income_last = occ_income  # 顶栏拆分：回合产出 + 占领产出（辎重表现批次）
		supply.on_turn_boundary(occ_income)  # 辎重回合产出（基础+占点）+ 复阵冷却递减 + 每回合次数复位
		_refresh_support_point_marks()  # 支援点配额随边界复位 → 角标回蓝
		_refresh_capture_point_marks()  # 占领三态随边界实算刷新（敌方阶段站上/离开点）
		if supply_panel != null:
			supply_panel.refresh()  # 配额/冷却复位后刷新抽屉（产出为 0 时无 supply_changed 信号）
	hud.refresh_turn_label()
	hud.objectives.show_turn_board(false)  # 回合弹板：我方回合（开局横幅已播的首回合自动跳过）
	# 批次④：回合上限判定（限时关卡失败条件）——超限即终局，不再回到玩家回合
	var limit_winner := game_manager.check_turn_limit()
	if limit_winner != "":
		busy = false
		_finish_game(limit_winner)
		return
	# objectives v2（2026-11-21）：回合边界同时过 judge——survive_turns 类胜利在回合计数越过后
	# 于此触发（judge 内读 turn_no）；消除类胜负在此之前已由战斗内判定终局，此处空转无开销
	_check_victory()
	if game_manager.game_over:
		busy = false
		return
	hud.end_turn_button.disabled = false
	hud.set_save_enabled(true)
	hud.set_load_enabled(true)
	for u in units:
		if is_instance_valid(u) and u.team == TEAM_PLAYER:
			u.moved = false
			u.moved_cells = 0            # 玩家回合开始：能力支撑标记复位（冲锋步数/再行动/突击移动）
			u.re_action_used = false
			u.re_action_pending = false
			u.canto = false
			if u.raid_cooldown > 0:      # 奇袭冷却推进（每回合开始递减）
				u.raid_cooldown -= 1
			u.refresh_tint()
			# 玩家回合开始：所有技能冷却推进 1 回合（最低为 0）。
			# buff 衰减已于 2026-11-08 迁移到行动结束结算（action_end_upkeep 的 tick_buffs），此处不再统一衰减。
			for sid: Variant in u.cooldowns:
				u.cooldowns[sid] = maxi(0, int(u.cooldowns[sid]) - 1)
			# 法力回复：回合切换处统一回蓝（非单位行动时），封顶 max_mp；max_mp=0 的单位无蓝条跳过
			if u.max_mp > 0:
				u.restore_mp(ai.mp_regen_amount(u))
			_turn_start_regen(u)  # 生命恢复：与回蓝同时点（回合开始统一结算，2026-11-28）
			hud.refresh_panel_if_showing(u)
	# 敌方单位解除置暗兜底：当前 AI 出手走 main._finish_action 会置灰（moved=true）——
	# 回到玩家回合时必须复位，否则进入新回合敌方单位仍滞留置暗；此循环即该复位点
	for e in units:
		if is_instance_valid(e) and e.team == TEAM_ENEMY and e.moved:
			e.moved = false
			e.refresh_tint()
	# 关卡事件：玩家回合开始触发器（turn_no 已在 advance_turn 后 = 新回合数；
	# busy 仍持有，drain 播完事件再复位——新回合基准帧自然含事件后状态）
	if event_runner != null:
		event_runner.notify_turn("player", "start")
		await event_runner.drain()
	await _await_dying_cleared()  # 阵亡演出出列后再拍基准帧（busy 仍持有：等待窗口输入冻结，行动不会插队拍帧；
	# 2026-11-29 修实报"新回合悔棋灰钮"：末行动击杀的 0.9s 死亡动画未播完时 capture 守卫跳过拍帧且不刷新按钮）
	busy = false
	battle_undo.capture(text_db.plain("ui.undo.base_turn", {"n": game_manager.turn_no}))  # 新玩家回合基准快照（2026-11-26）：含敌方行动后终态，悔棋退不过本帧
	_refresh_undo_button()  # 显式刷新兜底：capture 守卫不过（拍帧被跳过）时按钮也不滞留旧态
	_refresh_threat_button()  # 敌人回合收尾：恢复危险区开关使能（回合切换时因 busy 被禁用）


## 单个敌人行动薄包装：测试（test_ai_opportunistic）经此入口直调 AI 决策
func _enemy_act(enemy: Unit) -> void:
	await ai.enemy_act(enemy)


# ---------------- 胜负与 UI ----------------

func _check_victory() -> void:
	if game_manager == null:
		return
	if event_runner != null and event_runner.draining:
		return  # 事件播出中：终局判定推迟到 drain 末尾统一 flush（2026-11-29）——
		# 开局/剧本事件（含撤退计入判负，拍板 ③）完整播完才弹胜利/失败弹窗
	var winner := game_manager.judge(units)
	if winner != "":
		_finish_game(winner)


func _finish_game(winner: String) -> void:
	if game_manager == null or game_manager.game_over:
		return  # 幂等守卫（2026-11-29）：drain 末尾 flush 与挂接点判定可能同帧先后到达，重复终局只认第一次
	_reset_interaction()
	game_manager.finish(winner)  # winner 收归 GameManager（阶段 3），存档 battle 段从 game_manager 读
	var text := text_db.plain("ui.main.victory.player") if winner == TEAM_PLAYER \
		else text_db.plain("ui.main.victory.enemy")
	hud.message_label.text = text
	hud.message_label.visible = true
	hud.end_turn_button.disabled = true
	hud.set_save_enabled(false)   # 终局后禁止保存（战斗已结束，快照无意义）
	hud.set_load_enabled(true)    # 终局后允许读档重开（从存档恢复）
	if winner == TEAM_PLAYER:
		# 战役奖励（2026-11-21）：首通判定必须先于 record_progress（写入后即非首通）
		var first_clear: bool = not (saver.read_progress().get("cleared_levels", []) as Array).has(level_path)
		saver.record_progress()  # 通关标记写回存档 progress.cleared_levels（玩家胜利才记录）
		var granted: Array = saver.grant_rewards(level_path, catalog.load_rewards(level_path), first_clear)
		if not granted.is_empty():
			text = text + "\n" + text_db.plain("ui.main.victory.rewards", {"items": _format_grants(granted)})
		# 星级挑战结算（2026-11-27 星级系统）：终局评估 → 只增不减写入 → 逐项 ★/☆ 展示 + 新达成汇总
		if not challenge_defs.is_empty():
			var results := ChallengeEval.evaluate(challenge_defs,
				{"turn_no": game_manager.turn_no, "player_fallen": player_fallen})
			var newly: Array = saver.record_challenge_result(level_path, results)
			var star_texts: Array[String] = []
			var new_texts: Array[String] = []
			for ch: Dictionary in challenge_defs:
				var desc := ChallengeEval.describe(ch, text_db)
				if bool(results.get(ch["id"], false)):
					star_texts.append(text_db.plain("challenge.line.done", {"text": desc}))
				else:
					star_texts.append(text_db.plain("challenge.line.miss", {"text": desc}))
				if newly.has(ch["id"]):
					new_texts.append(desc)
			text += "\n" + "\n".join(star_texts)
			if not new_texts.is_empty():
				text += "\n" + text_db.plain("ui.main.victory.star_new", {"items": "、".join(new_texts)})
		# 星级系统批次：胜利后延时返回选关界面（玩家能看刚获得的星级亮起）；
		# 若玩家改点读档重开，本场景重载、本协程随旧实例释放作废（is_inside_tree + pending_load 双兜底）
		hud.message_label.text = text_db.plain("ui.main.victory.back_select", {"text": text})
		await get_tree().create_timer(2.0).timeout
		if is_inside_tree() and game_manager.game_over and not Main.pending_load:
			get_tree().change_scene_to_file(LEVEL_SELECT_SCENE)
	else:
		# 败局：终局冻结 + 读档重开之外给返回选关出口（否则败局死胡同，只能读档）
		hud.show_back_select(true)


## 返回选关界面（终局「返回选关」按钮 / 调试直调）：static 选关/读档标志全部复位，
## 选关界面按存档重算通关与星级（change_scene 后重新 _ready，天然刷新）
func return_to_level_select() -> void:
	Main.pending_load = false
	Main.pending_load_path = ""
	Main.pending_level_path = ""
	# 延迟一帧再换场景：本函数由按钮 pressed/弹窗 confirmed 触发，事件仍在分派中，
	# 立即换场景会拆掉整棵树，事件尾段进入 _unhandled_input 阶段时视口已不在树内，
	# 引擎报 "Condition '!is_inside_tree()' is true"（与读档两处同因同修）
	get_tree().change_scene_to_file.call_deferred(LEVEL_SELECT_SCENE)


## ⚙ 菜单「返回选关」请求入口（2026-11-28：中局退出唯一出口，补终局之外无返回路径的缺口）：
## 二次确认防误触丢局（未保存进度不可恢复），弹窗已开时重复触发只聚焦不叠层；
## 终局后本菜单项仍可点（与败局「返回选关」按钮同出口，重复换场景无害）
func _request_return_to_level_select() -> void:
	_ensure_back_select_confirm()
	if _back_select_confirm.visible:
		return
	_back_select_confirm.popup_centered()


## 返回选关确认弹窗（懒建一次，复用）：OK = 放弃战斗回选关，取消/关闭 = 留在战场
func _ensure_back_select_confirm() -> void:
	if _back_select_confirm != null:
		return
	_back_select_confirm = ConfirmationDialog.new()
	_back_select_confirm.title = text_db.plain("ui.main.back_select")
	_back_select_confirm.dialog_text = text_db.plain("ui.back_select.confirm.text")
	_back_select_confirm.ok_button_text = text_db.plain("ui.back_select.confirm.ok")
	_back_select_confirm.cancel_button_text = text_db.plain("ui.back_select.confirm.cancel")
	_back_select_confirm.confirmed.connect(return_to_level_select)
	add_child(_back_select_confirm)


## 菜单「重新挑战」请求入口（2026-11-29）：本关从头重开（重新进入布阵阶段），
## 不再读档/退回选关；二次确认防误触丢局（未保存进度不可恢复），弹窗已开时重复触发只聚焦不叠层
func _request_retry_level() -> void:
	if busy:
		_hint_extra = " · 行动结算中，稍后再重新挑战"
		hud.compose_hint(_hint_extra)
		return
	_ensure_retry_confirm()
	if _retry_confirm.visible:
		return
	_retry_confirm.popup_centered()


## 「重新挑战」确认弹窗（懒建一次，复用）：OK = 本关重开（布阵阶段重来），取消/关闭 = 留在战场
func _ensure_retry_confirm() -> void:
	if _retry_confirm != null:
		return
	_retry_confirm = ConfirmationDialog.new()
	_retry_confirm.title = text_db.plain("ui.top_bar.sysmenu.retry")
	_retry_confirm.dialog_text = text_db.plain("ui.retry.confirm.text")
	_retry_confirm.ok_button_text = text_db.plain("ui.retry.confirm.ok")
	_retry_confirm.cancel_button_text = text_db.plain("ui.retry.confirm.cancel")
	_retry_confirm.confirmed.connect(retry_current_level)
	add_child(_retry_confirm)


## 本关重开：当前关卡路径经 static 标志传给重载后的新实例（与选关/GM 选关同入口），
## 新实例 _ready 消费 pending_level_path 后从布阵阶段正常开局；读档标志全部复位防误读档。
## 延迟一帧再重载：与返回选关同因（按钮 pressed 事件分派中立即重载会拆树报 !is_inside_tree()）
func retry_current_level() -> void:
	Main.pending_load = false
	Main.pending_load_path = ""
	Main.pending_level_path = level_path
	get_tree().reload_current_scene.call_deferred()


## 战役奖励展示文本（2026-11-21）：granted = grant_rewards 实际发放列表 [{type, id}]；
## character 类型经角色档案解析显示名（缺名回退 id），其余类型按 id 直出（端口预留期的兜底展示）
func _format_grants(granted: Array) -> String:
	var chars := catalog.load_characters()
	var parts: Array[String] = []
	for g: Variant in granted:
		if typeof(g) != TYPE_DICTIONARY:
			continue
		var id := str((g as Dictionary).get("id", ""))
		if str((g as Dictionary).get("type", "")) == "character" and chars.has(id):
			parts.append(str((chars[id] as Dictionary).get("name", id)))
		else:
			parts.append(id)
	return "、".join(parts)


func _on_game_over(_winner: String) -> void:
	# 状态机终局信号：此处冻结操作即可，文字在 _finish_game 中显示
	busy = false
	_refresh_threat_button()  # 终局禁用危险区开关（game_over 使能条件不满足）
	_refresh_undo_button()    # 终局同步禁用悔棋（finish 前交互清零可能按未终局口径刷过）
