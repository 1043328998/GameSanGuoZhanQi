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
var ability_cfg: AbilityConfig   # ability-db 设计层配置（天赋/技能/Buff 通用 params）：本体 system/ability_config.gd
var supply: SupplySystem = null  # 辎重系统（批次①）：关卡 JSON supply 段存在才实例化；null = 本关无辎重
var supply_panel: SupplyPanel = null   # 辎重抽屉（批次②）：开局收尾时随系统一并建，按钮在顶栏
var _deploy_roster: Array = []         # 布阵池快照（辎重预备池派生源，_start_deploy_or_opening 记录）
var _supply_pending: Dictionary = {}   # 待执行辎重动作 {kind: reinforce/respawn/skill, id/idx}
var _supply_place_cells: Dictionary = {}  # supply_place 合法落点 cell->true（高亮与点击判定同一来源）
var icon_db: IconDB      # 图标解析服务（底部抽屉图标接口）：技能/被动/buff/属性统一出口
var text_db: TextDB      # 系统层文本统一出口（批次⓪）：UI 文案/显示名/胜负条件/tooltip 模板全经此查询

var selected: Unit = null        # 当前选中的己方单位
var reachable: Dictionary = {}   # 可移动格集合 Vector2i -> true
var attackable: Dictionary = {}:  # 可攻击目标 Vector2i -> Unit（技能目标选择时复用）
	set(value):
		attackable = value  # setter 内直接赋值，不递归
		_sync_attackable_marks()

# 技能系统（ability-db/skills.json 驱动，2026-11-07 单源；params+gameplay 分层）
var skill_defs: Dictionary = {}    # 技能 id -> 仓库条目
var buff_defs: Dictionary = {}     # buff 目录（ability-db/buffs.json，阶段 B）：id -> 仓库条目
# 职业系统（data/classes.json，Stage 2.2）：id -> 职业定义（base/growth/default_skills/talents/effects）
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
# 单体目标两段式确认（2026-11-09 交互改版）：TARGETING 内 click1 = 锁定目标——出伤害预告 +
# 镜头转向目标；click2 点同一目标 = 确认释放（镜头推近看受击）；点其他敌人 = 换锁；
# 右键/Esc/点地面 = 撤锁——预告收起、镜头回拉施法者（仍在 TARGETING，再右键才走原退出）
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

# 玩家回合交互状态机（火纹式指令流）
# IDLE 空闲 → SELECTED 已选（显示移动范围）→ MOVING 移动补间中
# → COMMAND 指令菜单（攻击/技能/待机）→ TARGETING 选择目标 → 回 IDLE
enum State { IDLE, SELECTED, MOVING, COMMAND, TARGETING }
var state: State = State.IDLE
var move_from_cell := Vector2i(-1, -1)  # 移动前的格子备份（右键撤销用）
var move_from_moved_cells := 0           # 撤销时的已移动格数备份（奔袭/不动增幅能力依赖本行动段累计）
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

# HUD（顶栏/信息面板/指令菜单）与预估面板（Step 2.6 后半迁出 ui/）：
# 部件与文本助手本体在各自文件，main 不再留薄包装，调用点直指 hud.*/forecast.*
var hud: HUD
var _hint_extra := ""      # 顶部提示追加段：已保存时间 / 本关已通关标记 / 读档失败提示

# GM 调试面板（选关重开 + 战场临时加角色）：本体在 ui/gm_panel.gd，P 开关（原 F9 与编辑器快捷键冲突）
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

# 敌方回合集火目标：Step 2.5 起归 ai/ai_controller.gd 自有（focus_target），main 不再持有

var forecast: ForecastPanel          # 天地劫式战斗预估面板（Step 2.6 后半迁出 ui/forecast_panel.gd）
var tile_tip: TileTip                # 地块信息签（批次①建，11-01 改版）：点空地触发、右侧停靠、再点同格收起


func _ready() -> void:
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
	# HUD 与预估面板装配（原 _setup_ui 内联）：targeting/resolver 在 _build_world 后注入 forecast
	hud.build()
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
		_init_supply_field_state()  # 辎重：初始上阵登记 + 预备池派生 + UI 揭示（批次②）
	# 关卡事件：level_start 先于基础快照触发——fired 落账进快照（拍板 ⑤），悔棋退到开局帧不重播开局事件；
	# drain 的 busy 自管 + await：开局事件播完（含对话框点击）再拍"开局部署"基准帧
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
	supply_panel = SupplyPanel.new()
	supply_panel.main = self
	add_child(supply_panel)
	supply_panel.build()


## 占点产出（回合边界，方案 §1.2）：我方 footprint 占据且无敌方同格 = 产 income；
## 首占另发 once_bonus（captured_once 只发一次）；敌方站上（contested）该点不产出
func _supply_occupied_income() -> int:
	if supply.points.is_empty():
		return 0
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
	var extra := 0
	for i: int in supply.points.size():
		var cell: Vector2i = supply.points[i]["cell"]
		if player_cells.has(cell) and not enemy_cells.has(cell):
			extra += int(supply.points[i]["income"])
			if not supply.captured_once.has(i):
				extra += int(supply.points[i]["once_bonus"])
				supply.captured_once[i] = true
			supply.occupied[i] = true
		else:
			supply.occupied.erase(i)
	return extra


func _on_supply_changed(_v: int) -> void:
	_refresh_supply_readout()
	if supply_panel != null:
		supply_panel.refresh()


func _refresh_supply_readout() -> void:
	if supply != null:
		hud.top_bar.refresh_supply(supply.value, supply.turn_income)


## 支援点机关棋盘角标（2026-11-28 拍板③，批次⑤余量收口）：把每点"本回合已用"状态同步给
## 棋盘角标层（可用=蓝 / 已用=暗灰）；部署成功、回合边界复位、开局三处刷新
func _refresh_support_point_marks() -> void:
	if supply == null or board == null:
		return
	var entries: Array = []
	for i: int in supply.deploy_points.size():
		entries.append({"cell": supply.deploy_points[i], "used": int(supply.point_used[i]) > 0})
	board.set_support_points(entries)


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
	board.clear_highlights()
	board.highlight_cells(_supply_place_cells.keys(), GridBoard.HL_MOVE)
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
	_cancel_supply_action()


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
	_cancel_supply_action()


## 辎重动作取消：清高亮与待决状态回 IDLE（抽屉不关，可重选）
func _cancel_supply_action() -> void:
	_supply_place_cells = {}
	_supply_pending = {}
	active_skill = {}
	attackable = {}
	aoe_landing = {}
	targeting_mode = "attack"
	board.clear_highlights()
	_reset_interaction()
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
	board = GridBoard.new()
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
	# P1 护卫演出：宣告开场镜头处理——攻击推镜（click2 确认推入）进行中则改向护卫突进落点（不杀推镜），
	# 无推镜（敌方回合 AI 普攻）则轻推到落点（复用敌方回合跟随镜头的安全区口径，不晃屏）
	resolver.guard_perform_started.connect(_on_guard_perform_started)
	add_child(resolver)
	# 兵种专属能力结算器（兵种职业设定 v2）：注入 resolver——公式层统一从这里取加成/护卫/反击加成
	abilities = AbilityResolver.new()
	abilities.main = self   # 到格触发（2026-11-28 二期）：击退落点即时查经此回 runner
	abilities.board = board
	abilities.units = units
	abilities.vfx = vfx
	abilities.class_defs = class_defs   # 触发类效果挂载点（"effects"）+ 天生天赋引用（"talents"）
	abilities.talent_defs = talent_defs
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
	var u := UnitFactory.spawn(udata, board, units, class_defs, skill_defs, buff_defs, from_save, talent_defs)
	if u == null:
		return null
	if not from_save and u.ai_start_turn <= 0:
		# 单角色 AI 生效起点落账（GM 战斗中加人=当前回合；读档由存档绝对值还原，此处不覆盖）。
		# _build_world 期间 game_manager 尚未创建（关卡单位在 add_child(game_manager) 之前出生），该时段恒为第 1 回合
		u.ai_start_turn = maxi(1, game_manager.turn_no) if game_manager != null else 1
	u.icon_db = icon_db  # P3：职业图标芯片解析服务（_ready 建视觉时经此取 skills/<class_id> 图标）
	u.death_saved.connect(_on_unit_death_saved)  # 含不畏死触发：飘字 + 面板刷新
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


## GM 面板入口：战场内临时加角色（与关卡构建同一套职业公式/被动/贴图回退链）。
## 只进内存不进关卡 JSON；返回生成的 Unit，出生点非法返回 null。
## 悔棋快照（2026-11-26）：加人成功即拍一帧——悔棋可把 GM 误加的人撤掉（前一拍无此单位）
func gm_spawn_unit(udata: Dictionary) -> Unit:
	var u := _spawn_unit(udata, false)
	if u != null:
		_undo_capture(text_db.plain("ui.undo.gm_spawn", {"name": str(udata.get("name", ""))}))
	return u


## 召唤剑卫（summon_full_mp，大将军·张奇，设计.xlsx v7）：MP 值满时消耗所有 MP，在自身周围
## 菱形 radius 空格召唤 N 名剑卫（AI 继承召唤者：ai_type/point/turns，start_turn 落账当前回合）。
## 触发点 = 敌/我回合开始统一回蓝后（两处 restore_mp 紧邻调用）——"满蓝"口径 = mp >= max_mp；
## 周围一格空格不足时不消耗 MP、不吞触发（保守裁定：设计未定义拥挤情形，留待下回合再判）。
func _try_summon_full_mp(u: Unit) -> void:
	if u == null or not is_instance_valid(u) or abilities == null:
		return
	if u.max_mp <= 0 or u.mp < u.max_mp:
		return
	var tdef := abilities.summon_full_mp_def(u)
	if tdef.is_empty():
		return
	var gp: Dictionary = tdef.get("gameplay", {})
	var count := maxi(1, int(gp.get("count", 2)))
	var radius := maxi(1, int(gp.get("radius", 1)))
	# 菱形 radius 内逐格出生校验（界内/可通过/无占用），确定性顺序取前 N 个空格
	var home: Vector2i = u.anchor_cell()
	var cells: Array[Vector2i] = []
	for dx in range(-radius, radius + 1):
		for dy in range(-radius, radius + 1):
			if absi(dx) + absi(dy) > radius or (dx == 0 and dy == 0):
				continue
			var c := home + Vector2i(dx, dy)
			if Rules.birth_valid(c, 1, board, units):
				cells.append(c)
	if cells.is_empty():
		return
	u.mp = 0  # 消耗所有 MP（含被动加成段一并清零，与"消耗所有MP"字面一致）
	u._refresh_mp_bar()
	vfx.spawn_buff_text(u.position, "召唤剑卫", false)
	vfx.flash_status(u, false)
	var char_id := str(gp.get("summon_character", ""))
	var cls_id := str(gp.get("summon_class", "sword_warden"))
	for i in mini(count, cells.size()):
		var c: Vector2i = cells[i]
		var udata := {
			"team": u.team,
			"x": c.x,
			"y": c.y,
			"ai": {"type": u.ai_type, "point": [u.ai_point.x, u.ai_point.y], "turns": u.ai_turns},
		}
		if char_id != "":
			udata["character"] = char_id   # 角色档案口径生成：带斩马/立绘/天赋全套
		else:
			udata["class"] = cls_id
		_spawn_unit(udata, false)
	hud.refresh_panel_if_showing(u)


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
	elif event is InputEventKey and event.keycode == KEY_P and event.pressed and not event.echo:
		gm_panel.toggle()
	elif event is InputEventKey and event.keycode == KEY_Z and event.pressed and not event.echo \
		and event.ctrl_pressed:
		_on_undo_pressed()  # 悔棋快捷键（Ctrl+Z / Ctrl+Shift+Z 同出口）：进入悔棋态
	elif event is InputEventKey and event.keycode == KEY_M and event.pressed and not event.echo:
		_toggle_overview()  # 俯瞰模式（战场缩略图）：与滚轮阈值共用 _set_overview 渲染切换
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
		# 结束回合快捷键（主按钮 tooltip 同步标注）；指令菜单/目标选择中不抢按键
		if state != State.COMMAND and state != State.TARGETING:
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
## 底部遮挡带生效时（_bottom_occlusion_px > 0，布阵相位）：南界不再给"地图外余量"，改按
## "地图底缘最多抬到遮挡带上缘 - 呼吸距"放开（hi.y 南移遮挡带+呼吸距）——否则底栏会永久
## 压住底部上阵位，且镜头一松手就被软边距弹回遮挡带内（2026-11-26 布阵相机遮挡方案）
func _camera_edge_limits(expand: Vector2, zoom: Vector2 = Vector2.ZERO) -> Array[Vector2]:
	var z: Vector2 = zoom if zoom != Vector2.ZERO else camera.zoom
	var half := get_viewport_rect().size / (2.0 * z)
	var lo := half - expand
	var hi := Vector2(board.grid_width, board.grid_height) * float(board.cell_size) - half + expand
	if _bottom_occlusion_px > 0.0:
		hi.y = float(board.grid_height) * float(board.cell_size) - half.y \
			+ (_bottom_occlusion_px + CAMERA_BOTTOM_BREATH_PX) / z.y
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
func _process(_delta: float) -> void:
	if camera == null or board == null:
		return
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
## 坐标口径与 command_menu 同一公式（世界→屏幕：单位相对相机的偏移 × 缩放 + 视口半宽）；
## 总抬升 = 压线深度 + 16px 呼吸距，刚好压线时偏移约半格。0.2s QUAD 补间。
## 返回 true = 启动了平移（_enter_command 需等补间完成再弹指令菜单，避免菜单定位落在滑行途中）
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


## 镜头看向指定世界坐标（2026-11-09 交互改版：单体锁定转向 / 范围技释放推镜共用的位置版）：
## 与 focus_camera_on 同一套安全区（margin 160px 内不动）与时长伸缩（0.2~0.45s）口径；
## force = true 时跳过安全区（撤锁回拉：用户显式取消，镜头明确回到施法者，与"指向即预览"的克制规则区分）；
## 返回补间时长（0.0 = 未启动）。调用方决定等待（focus_camera_on）还是 fire-and-forget
func _focus_camera_on_pos(world: Vector2, force := false) -> float:
	if camera == null:
		return 0.0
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


# 确认释放推镜（2026-11-09 交互改版）：click2 确认后镜头推向目标——变焦 1.18× 且目标点屏幕位置
# 保持不动（推近感），演出结束后 _camera_push_release 还原推入前的位置/缩放；手动拖拽/缩放随时
# 接管（_kill_focus_tween），推入被杀死时 release 以当前位置为基准还原，不突变
var _push_baseline: Dictionary = {}


## 推镜：镜头移向目标（看到目标受击/特效）
func _camera_push_toward(world: Vector2) -> void:
	if camera == null:
		return
	_kill_focus_tween()
	_push_baseline = {"pos": camera.position, "zoom": camera.zoom}
	var vp := get_viewport_rect().size
	var target_zoom := (camera.zoom * 1.18).clamp(Vector2(ZOOM_MIN, ZOOM_MIN), Vector2(ZOOM_MAX, ZOOM_MAX))
	var screen := (world - camera.position) * camera.zoom + vp / 2.0
	var target_pos := world - (screen - vp / 2.0) / target_zoom  # 锚定目标点：变焦时其屏幕位置不变
	# 推镜落点按目标缩放口径钳硬边距（变焦收紧边界，钳制口径必须同步收紧，否则末帧顶墙）
	var hard := _camera_edge_limits(Vector2(CAMERA_EDGE_HARD_PX, CAMERA_EDGE_HARD_PX) / target_zoom, target_zoom)
	target_pos = target_pos.clamp(hard[0], hard[1])
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(camera, "zoom", target_zoom, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(camera, "position", target_pos, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_focus_tween = tw


## 护卫演出开场镜头（guard_perform_started 信号处理）：
## 攻击推镜进行中（玩家 click2 确认推入，护卫代为承伤）——不杀推镜，改向护卫突进落点（实际承伤/
## 飘字位），推入基线保留原值，演出结束 _camera_push_release 照常回推入前机位；
## 无推镜（敌方回合 AI 普攻走 focus_camera_on 跟随镜头）——轻推到落点，视野安全区内不动（不晃屏）
func _on_guard_perform_started(guard: Unit, focus_pos: Vector2) -> void:
	if camera == null or not is_instance_valid(guard):
		return
	if not _push_baseline.is_empty():
		_camera_push_retarget(focus_pos)
	else:
		_focus_camera_on_pos(focus_pos)


## 推镜改向：推入进行中换目标（护卫触发时实际承伤的是护卫），0.22s 与原推镜同规格；
## 缩放目标按推入基线 zoom 算（不叠加 1.18×²），基线不重建——release 仍还原到推入前机位
func _camera_push_retarget(world: Vector2) -> void:
	if camera == null or _push_baseline.is_empty():
		return
	_kill_focus_tween()
	var vp := get_viewport_rect().size
	var base_zoom: Vector2 = _push_baseline["zoom"]
	var target_zoom := (base_zoom * 1.18).clamp(Vector2(ZOOM_MIN, ZOOM_MIN), Vector2(ZOOM_MAX, ZOOM_MAX))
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


## 推镜还原：回到推入前的位置/缩放（0.3s 缓出）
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


# ---------------- 玩家交互（火纹式指令流状态机） ----------------

## 统一状态切换入口：所有状态变更必须经过这里
## 负责通用清理：离开 TARGETING 隐藏战斗预估面板、撤目标锁定、清范围血条预览；非 COMMAND 隐藏指令菜单
## P1：首次进入 SELECTED / TARGETING 时弹一次性图例气泡（高亮语义提示，3s 自动隐去）
func _set_state(s: State) -> void:
	if state == State.TARGETING and s != State.TARGETING:
		forecast.hide()
		_locked_target = null
		_aoe_preview_clear()
	if s != State.COMMAND:
		hud.hide_command_menu()
	state = s
	hud.refresh_hint()  # 提示条上下文文案随状态切换（统一经此出口，调用方不换地方）
	_refresh_threat_button()  # 危险区开关只在 IDLE/SELECTED 可切（避免与指令流重绘打架）
	_refresh_undo_button()  # 悔棋使能随状态刷新（COMMAND/TARGETING 行动提交前后都会走这里）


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
func _undo_capture(label := "") -> void:
	if battle_undo != null:
		battle_undo.capture(label)


## 悔棋统一入口（顶栏「悔棋」钮 / Ctrl+Z / Ctrl+Shift+Z，同一逻辑同一控件）：进入**悔棋态**——
## 战场全屏可视（无背景面板），◀ ▶ 步进实时重建战场、可点单位查看该拍状态；确认落定 / 取消返回。
## 守卫不过（敌人回合/演出中/终局）或时间线空（无处可退）时出提示。GM 放置模式与悔棋互斥，先退放置
func _on_undo_pressed() -> void:
	if gm_panel != null:
		gm_panel.cancel_placing()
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
	match state:
		State.IDLE:
			if _enemy_view != null:
				# 查看敌人中右键 = 退出查看（IDLE 无选中可恢复，抽屉一并收起）
				_exit_enemy_view()
				hud.hide_info_panel()
		State.SELECTED:
			if _enemy_view != null:
				# 查看敌人中右键 = 仅退出查看，保留当前选中与其高亮
				_exit_enemy_view()
			else:
				# 取消选中回 IDLE
				_reset_interaction()
		State.MOVING:
			pass  # 移动补间进行中，不响应
		State.COMMAND:
			# 撤销本次移动：回到移动前格子并恢复选中
			_undo_move()
		State.TARGETING:
			if targeting_mode == "supply_place" or targeting_mode == "supply_skill":
				# 辎重动作取消：清高亮回 IDLE，抽屉保持打开可重选
				_cancel_supply_action()
			elif targeting_mode == "swap":
				# 异界者换位：右键/取消 = 放弃换位，直接回 IDLE
				_reset_interaction()
			elif _locked_target != null:
				# 两段式确认：锁定中右键/Esc = 先撤锁（预告收起、镜头回拉施法者），
				# 保持 TARGETING 可重选；再右键一次才走原退出（回指令菜单/技能菜单）
				_unlock_target()
			elif targeting_mode == "attack":
				# 普攻目标选择：返回指令菜单
				_back_to_command()
			else:
				# 技能目标选择：不清技能子菜单，直接重开（回到技能列表，状态留 COMMAND）
				board.clear_highlights()
				aoe_landing = {}
				active_skill = {}
				targeting_mode = "attack"
				hud.switch_menu_content("skill")
				_set_state(State.COMMAND)
				if selected != null and is_instance_valid(selected):
					hud.view_unit_info(selected)  # 恢复角色信息抽屉（进入目标选择时收起，见 _start_skill_targeting）
				hud.show_command_menu()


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
					# 再点同一敌人 = 退出查看
					if tile_tip != null:
						tile_tip.unpin()
					if _enemy_view == target:
						_exit_enemy_view()
						hud.hide_info_panel()
					else:
						_enter_enemy_view(target)
				else:
					# 已行动单位：仅查看信息（白框转移到该单位，底部抽屉升起）
					if _enemy_view != null:
						_exit_enemy_view()
					if tile_tip != null:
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
				# 点自己所在格 = 原地待命，直接弹指令菜单（不播放移动）
				if _enemy_view != null:
					_exit_enemy_view()
				if tile_tip != null:
					tile_tip.unpin()
				_start_move(selected, cell)
			elif target != null and target.team == TEAM_PLAYER and not target.moved:
				# 改选另一个未行动的己方单位
				_select_unit(target)
			elif target != null:
				if target.team == TEAM_ENEMY:
					# 点敌人：进入/切换查看敌人范围（保持当前选中，右键/退出后恢复其高亮）
					if tile_tip != null:
						tile_tip.unpin()
					if _enemy_view == target:
						_exit_enemy_view()
					else:
						_enter_enemy_view(target)
				else:
					# 已行动友军：仅查看信息（白框转移到该单位），保持当前选中
					if _enemy_view != null:
						_exit_enemy_view()
					if tile_tip != null:
						tile_tip.unpin()
					hud.view_unit_info(target)
					_ensure_unit_visible(target)  # 同样做抽屉遮挡避让（移动范围高亮保持，镜头只抬自己）
			elif reachable.has(cell):
				# 点蓝格：播放移动，到位后弹指令菜单
				if tile_tip != null:
					tile_tip.unpin()
				_start_move(selected, cell)
			else:
				# 点空白或其他不可达格：取消选中
				_reset_interaction()
		State.MOVING:
			pass  # busy 已拦截，这里兜底
		State.COMMAND:
			pass  # 指令菜单按钮自行处理点击；棋盘点击忽略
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
				# 异界者换位：点候选 = 换位；点其他未行动友军 = 改选；其余 = 无效反馈
				if target != null and attackable.has(cell):
					_do_position_swap(selected, target)
				elif target != null and target.team == TEAM_PLAYER and not target.moved:
					_reset_interaction()
					_select_unit(target)
					_set_state(State.SELECTED)
				else:
					vfx.spawn_invalid_text(board.grid_to_world(cell))
				return  # 换位模式处理完毕，不走下方普攻/技能目标分派
			var hit_enemy := target != null and attackable.has(cell) and target.team == TEAM_ENEMY
			var hit_ally := target != null and attackable.has(cell) and target.team == TEAM_PLAYER
			if (targeting_mode == "attack" and hit_enemy) or (targeting_mode == "skill_dmg" and hit_enemy) \
					or (targeting_mode == "skill_heal" and hit_ally) \
					or (targeting_mode == "skill_any" and (hit_enemy or hit_ally)):
				# 单体目标两段式确认（2026-11-09 改版）：click1 锁定（预告 + 镜头转向），
				# click2 点同一目标 = 确认（推镜 + 释放）；点其他合法目标 = 换锁（预告/镜头平移切换）
				if _locked_target != null and _locked_target == target:
					_camera_push_toward(target.position)  # 确认推镜：镜头移向目标，看受击/特效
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
					# 落点模式下点其他未行动友军：改选该单位（与旧行为一致）
					_select_unit(target)
					_set_state(State.SELECTED)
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
			elif _locked_target != null:
				# 锁定态点地面/空白/射程外 = 撤锁（预告收起、镜头回拉施法者），保持 TARGETING 可重选
				_unlock_target()
			elif targeting_mode != "skill_aoe" and Rules.cell_unit_distance(cell, selected) <= targeting_range:
				# 射程内但不是合法目标（空格 / 满血友军 / 错阵营单位等；aoe_unit 逐格判定下
				# 射程内敌人格必已可点，不会走到这里）：飘字反馈，保持 TARGETING
				vfx.spawn_invalid_text(board.grid_to_world(cell))
			elif target != null and target.team == TEAM_PLAYER and not target.moved:
				# 射程外改选其他未行动单位
				_select_unit(target)
				_set_state(State.SELECTED)
			elif targeting_mode != "skill_aoe":
				# 射程外点击（敌人/空地，含 aoe_unit 的射程外敌人格）：无效目标飘字反馈，
				# 保持 TARGETING，右键才是退出
				vfx.spawn_invalid_text(board.grid_to_world(cell))


func _select_unit(u: Unit) -> void:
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


## 开始移动：记录原位置备份，Tween 播放完毕后进入 COMMAND 弹指令菜单
func _start_move(u: Unit, dest: Vector2i) -> void:
	_undo_capture(text_db.plain("ui.undo.move", {"name": u.unit_name}))  # 悔棋快照（2026-11-26）：移动提交前拍"行动前"帧（须在 busy=true 之前——capture 守卫 busy）
	busy = true
	move_from_cell = board.world_to_grid(u.position)
	move_from_moved_cells = u.moved_cells  # 撤销时回滚奔袭/不动增幅的步数累计
	_clear_enemy_view_state()  # 进入移动即退出查看敌人（COMMAND 层不再补回查看层高亮）
	_set_state(State.MOVING)
	# 寻路占位 = 敌方 footprint（友军格可穿越，只禁落点）
	var path := board.find_path(board.world_to_grid(u.position), dest, u.size, Rules.path_blocked(u, units))
	if not path.is_empty():
		u.moved_cells += path.size()  # 每段一格：本行动段累计移动格数（能力用；再行动授予时已清零）
		u.play_action("move")  # 批次③：序列帧移动动画（无动画层零副作用）
		var tw := create_tween()
		for p in path:
			# 每个路径段按移动方向更新朝向（tween_callback 在段起点触发，贴图存在时有转向视觉效果）
			tw.tween_callback(Callable(u, "face_toward").bind(p))
			tw.tween_property(u, "position", board.grid_to_world(p), 0.12)
		await tw.finished
		u.play_action("idle")  # 批次③：到位回待机
		if event_runner != null:
			# 到格触发（拍板②）：移动出口即时查。notify 只入队（轻量同步），drain 在此安全序列点播出
			# （busy 仍持有，对话框期间输入冻结；播完再走 _enter_command 弹指令菜单）
			event_runner.notify_unit_settled(u)
			await event_runner.drain()
		if u.canto:
			# 弓骑兵突击移动完成后即行动完毕（置灰），防止"取消再移动"刷移动力
			u.moved = true
			u.refresh_tint()
	busy = false
	_enter_command()


## 进入指令菜单：清移动范围高亮，按新位置计算可攻击目标，决定技能按钮可用性
## 两段式交互：攻击/技能按钮不再因"无合法目标"禁用——进 TARGETING 先看范围区域，点错给反馈
func _enter_command() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	board.clear_highlights()
	_paint_threat_zone()  # 危险区垫底贯穿指令流（攻击/技能的目标层盖顶）
	# 从新位置（仅当前格）计算可攻击敌人
	attackable = targeting.compute_attackable(selected, {})
	hud.skill_button.disabled = selected.skills.is_empty()
	hud.update_info_panel(selected)
	hud.switch_menu_content("command")
	var needs_pan := _ensure_unit_visible(selected)  # 移动落点可能走进抽屉遮挡带，到位后补一次避让
	_set_state(State.COMMAND)
	if needs_pan:
		# 等避让补间时长再弹菜单：指令菜单按相机当前位置一次性定位（command_menu.show），
		# 滑行途中弹出会永久错位。用定时器而非 tween.finished——补间可被拖拽/缩放 kill，
		# killed 补间不发 finished，协程会挂死；定时器到点按当前相机位置定位，天然正确
		await get_tree().create_timer(0.21).timeout
		if state != State.COMMAND or selected == null or not is_instance_valid(selected):
			return  # 等待期间被右键撤销/改选，菜单不再弹出
	hud.show_command_menu()


## 撤销本次移动（原型阶段的友好设计，火纹正式规则无撤销；正式版可移除）
## 把单位 Tween 回移动前的格子，占位/寻路依赖的 position 完全还原，重新显示移动范围
func _undo_move() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	if selected.canto:
		return  # 弓骑兵突击移动不可撤销（防刷移动力）
	hud.hide_command_menu()  # 撤销滑动期间先收起菜单
	busy = true
	# 撤销寻路同样绕开敌方占位（与正向移动同规则）
	var path := board.find_path(board.world_to_grid(selected.position), move_from_cell, selected.size, Rules.path_blocked(selected, units))
	if not path.is_empty():
		selected.moved_cells = move_from_moved_cells  # 回滚步数累计
		selected.play_action("move")  # 批次③：撤销移动同样播移动动画
		var tw := create_tween()
		for p in path:
			# 撤销移动同样逐段更新朝向（与正向移动一致）
			tw.tween_callback(Callable(selected, "face_toward").bind(p))
			tw.tween_property(selected, "position", board.grid_to_world(p), 0.1)
		await tw.finished
		selected.play_action("idle")
	busy = false
	# 回到 SELECTED：_select_unit 会按还原后的 position 重新计算移动范围
	_select_unit(selected)
	_set_state(State.SELECTED)


## TARGETING 右键（普攻）：清目标高亮，重新弹出指令菜单
func _back_to_command() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	board.clear_highlights()
	hud.view_unit_info(selected)  # 恢复角色信息抽屉（进入普攻目标选择时收起，见 _on_attack_command_pressed）
	_enter_command()


# ---------------- 单体锁定与范围血条预览（2026-11-09 交互改版） ----------------
## 设计文档：战斗交互-伤害预览状态机设计文档.md
## 单体（普攻/单体技/治疗）：click1 锁定（预告 + 镜头转向），click2 确认（推镜 + 释放），
## 换目标 = 换锁，右键/点地面 = 撤锁回拉镜头；范围技：选中即各单位头顶血条"结算后状态"预览
## （失血段闪烁 / 确定击杀红×），释放时镜头推向范围中心——全部不经过中央弹窗

## 锁定单体目标：出伤害预告（复用预估面板，避让定位不遮目标）+ 镜头转向目标
## 镜头强制居中目标（2026-11-14 用户口径）：锁定即"看向目标"，不沿用视野安全区的克制规则。
## 顺序约束（2026-11-15 修遮挡）：必须先启动镜头补间，再按居中后的落点（vp/2，force=true
## 确定性成立）做避让判定；若用补间前旧机位换算的屏幕位置判定，会把弹窗误翻到底部
## 横带（1080p 下 y 493–786），镜头推完后角色正好被压在屏幕中央的弹窗下
func _lock_target(t: Unit) -> void:
	_locked_target = t
	forecast.update_battle_forecast(selected, t, {} if targeting_mode == "attack" else active_skill)
	_focus_camera_on_pos(t.position, true)
	_show_forecast_avoiding(board.world_to_grid(t.position), t.position, get_viewport_rect().size / 2.0)


## 撤锁：预告收起 + 镜头明确回拉施法者（force：显式取消，与锁定的"转向"成对，可逆）；
## 仍在 TARGETING，可重新选目标；再右键走原退出
func _unlock_target() -> void:
	_locked_target = null
	forecast.hide()
	_last_target_cell = Vector2i(-1, -1)  # 复位去重：重锁同目标时预告重新定位淡入
	if selected != null and is_instance_valid(selected):
		_focus_camera_on_pos(selected.position, true)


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


## 指令菜单：攻击按钮 -> 进入普攻目标选择（两段式：先铺射程范围底色，再点目标）
func _on_attack_command_pressed() -> void:
	if state != State.COMMAND or selected == null:
		return
	if selected.canto:
		hud.compose_hint(text_db.plain("ui.main.hint.assault_no_attack"))
		return
	targeting_mode = "attack"
	targeting_range = selected.range
	active_skill = {}
	board.clear_highlights()
	_paint_threat_zone()  # 危险区垫底（两段式橙/红/暗红棕盖顶）
	# 范围区域：以**施法者 footprint 最近边缘格**为基准、按兵种射程形状铺射程地砖（橙红）——
	# 两段式语义：橙 = 从这只单位的任意占用格出发够得着的格，红 = 其中合法目标（用大单位也是边缘距离）
	_targeting_range_cells = targeting.range_cells_for_targets(selected.range, [selected], selected.range_pattern)
	board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	# 射程外敌人占格：暗红棕弱高亮，与可点红/橙射程区区分（语义与时机见 _weak_target_cells）
	_targeting_weak_cells = targeting.weak_target_cells(selected, active_skill, attackable, aoe_landing)
	board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
	# 与技能同口径（2026-11-14）：进入目标选择显示伤害预告前收起角色信息抽屉，右键返回时恢复
	hud.hide_info_panel()
	_set_state(State.TARGETING)


## 指令菜单：技能按钮 -> 切换到技能子菜单（列出本单位已装备技能与冷却状态）
func _on_skill_menu_pressed() -> void:
	if state != State.COMMAND or selected == null:
		return
	if selected.canto:
		hud.compose_hint(text_db.plain("ui.main.hint.assault_no_skill"))
		return
	hud.switch_menu_content("skill")
	hud.show_command_menu()


## 技能子菜单：返回按钮 -> 回到 攻击/技能/待机 主菜单
func _on_skill_menu_back() -> void:
	if state != State.COMMAND or selected == null:
		return
	board.clear_highlights()
	aoe_landing = {}
	active_skill = {}
	targeting_mode = "attack"
	hud.switch_menu_content("command")
	hud.show_command_menu()


## 技能子菜单：点某个技能 -> 按 target 字段进入对应目标选择（数据驱动分发）
func _on_skill_picked(def: Dictionary) -> void:
	if state != State.COMMAND or selected == null:
		return
	_start_skill_targeting(def)


## 进入技能目标选择（两段式）：先铺射程范围底色，合法目标格再叠目标色，全部进入 TARGETING
## 按 def.target 数据驱动分发（旧 kind 硬编码分支已移除，阶段 A 接线）：
## unit_enemy：范围底色 + 射程内敌人叠红；unit_ally：范围底色 + 未满血友方（含自己）叠绿
## aoe（unit_enemy_cell/cell_ground）：合法落点即范围，悬停落点面积紫预览，不另铺范围底色；
## cell_ground 攻击技落点红色（含敌方占格——可点敌人脚下放 AOE），cell_empty（召唤预留）绿色严格空格
func _start_skill_targeting(def: Dictionary) -> void:
	if selected == null or not is_instance_valid(selected):
		return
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
	hud.hide_command_menu()
	# 选中技能显示伤害预测时收起角色信息抽屉（单体预告/范围血条预览都不再被横条遮挡）；
	# 取消返回技能/指令菜单时恢复（见 _on_right_click 的 TARGETING 出口）
	hud.hide_info_panel()
	_set_state(State.TARGETING)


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
	_undo_capture(text_db.plain("ui.undo.skill", {"name": str(def.get("name", sid))}))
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
	elif target is Unit:
		caster.face_toward(board.world_to_grid((target as Unit).position))
	caster.play_action("cast")  # 批次③：技能宣告（吟唱）动作（无动画层零副作用）
	vfx.spawn_skill_banner(caster.position, str(def.get("name", "技能")))  # 技能名宣告横幅
	# 效果结算：effects 列表顺序即时点（首条 = 释放前，末条 = 释放后）；致死清理与面板刷新走 executor 信号
	await executor.execute(caster, def, target)
	_camera_push_release()  # 确认推镜还原（单体技 click2 推入；范围技未推入则零操作）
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
## 此处触发一次胜负重判——撤退 must_survive 单位即终局。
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
	_undo_capture(text_db.plain("ui.undo.swap"))  # 悔棋快照（2026-11-26）：换位提交前拍（须在 busy=true 之前——capture 守卫 busy）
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
	busy = false  # 先解冻再重置交互：让 _reset_interaction 的按钮刷新读到非 busy 终态
	_reset_interaction()  # 含危险区重铺（换位改变了占位格局）


## 回合开始生命恢复（2026-11-28：时点与 MP 恢复对齐——敌/我回合开始统一结算，满血也飘 +N 绿字
## （每回合恒有表现）；heal 自身封顶 max_hp 不溢出；阵亡单位（hp≤0/尸体未出列）跳过，防"复活"）
func _turn_start_regen(u: Unit) -> void:
	if not is_instance_valid(u) or u.hp <= 0 or u.hp_regen <= 0:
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


## 指令菜单：待机按钮 -> 本回合行动完毕，回 IDLE
func _on_wait_pressed() -> void:
	if state != State.COMMAND or selected == null:
		return
	_undo_capture(text_db.plain("ui.undo.wait", {"name": selected.unit_name}))  # 悔棋快照（2026-11-26）：待机提交前拍
	selected.canto = false                # 弓骑兵突击移动态结束
	selected.re_action_pending = false    # 待机放弃再行动的减伤窗口
	selected.moved = true
	selected.refresh_tint()
	action_end_upkeep(selected)           # 待机也是行动结束：火炎 DoT / 医师支援光环照常结算
	hud.update_info_panel(selected)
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
## final_screen（2026-11-15）：锁定目标时由调用方传入镜头 force 居中后的确定性落点
## （vp/2）；补间启动后 camera.position 仍是旧值，机位换算出来的是旧位置，避让判定失真。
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
## 颜色随 targeting_mode：治疗技 = 亮绿（同治疗高亮语义），其余 = 攻击红；swap 候选含敌我统一用红。
## 标记层独立于 highlight_layer，悬停重绘 clear_highlights 不影响本层，无需随悬停补回
func _sync_attackable_marks() -> void:
	if board == null:
		return
	var cells: Array = []
	for c: Variant in attackable:
		var u: Unit = attackable[c] as Unit
		if u != null and is_instance_valid(u):
			cells.append(c)
	var col := GridBoard.COLOR_HEAL_MARK if targeting_mode == "skill_heal" \
		else Color(1.00, 0.34, 0.30)
	board.set_attackable_marks(cells, col)


## 查看敌人三层高亮补回（盖顶层）：蓝=敌人移动范围（完整）→ 红=攻击范围在移动区外的延伸格 →
## 红=从任一可达落点可攻击到的目标（盖顶，蓝区内的目标因此仍可见）。与玩家选中态同一两色呈现
func _paint_enemy_view() -> void:
	if board == null or _enemy_view == null or not is_instance_valid(_enemy_view):
		return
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
	board.clear_highlights()
	_paint_threat_zone()
	_paint_enemy_view()
	hud.view_unit_info(u)  # 白框转移到该敌人 + 角色信息窗口整体升起（既有"查看"语义不变）
	_ensure_unit_visible(u)  # 抽屉遮挡避让


## 退出查看敌人：清层数据 → 重绘当前交互层（危险区垫底；SELECTED 恢复玩家移动/攻击高亮）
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


## 查看敌人层数据清零（不绘制；重绘责任在调用方——各状态出口语义不同）
func _clear_enemy_view_state() -> void:
	_enemy_view = null
	_enemy_view_landing = []
	_enemy_view_attack = []
	_enemy_view_targets = []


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
	_undo_capture(text_db.plain("ui.undo.attack", {"name": attacker.unit_name}))  # 悔棋快照（2026-11-26）：普攻提交前拍（须在 busy=true 之前；AI 敌人回合被 capture 守卫跳过）
	busy = true
	hud.hide_info_panel()  # 对战演出期间收起底部角色信息抽屉（2026-11-06：抽屉会挡住对战表现区）；收尾 _finish_action 的 _reset_interaction 本就收起，无需恢复
	forecast.hide()  # 演出期间同步收起预伤害面板（离开 TARGETING 的自然隐藏点在 _finish_action 之后，演出全程会悬在画面顶部挡表现）
	_aoe_preview_clear()  # 释放开始清范围血条预览（防御性出口，正常普攻路径无预览）
	await resolver.do_attack(attacker, target)
	_camera_push_release()  # 确认推镜还原（click2 推入看受击，演出结束回到推入前机位）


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


## 结束回合收尾（原按钮回调主体）：关闭指令菜单/选中状态 → 进入敌人回合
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
	# 收起辎重抽屉（用户口径：回合结束自动收起；直接结束与确认弹窗两条路径同出口）
	if supply_panel != null and supply_panel.is_open():
		supply_panel.close()
	# 关闭可能存在的指令菜单/选中状态再进入敌人回合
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
				_try_summon_full_mp(e)  # 召唤剑卫（张奇）：回蓝后判满蓝触发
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
		supply.on_turn_boundary(_supply_occupied_income())  # 辎重回合产出（基础+占点）+ 复阵冷却递减 + 每回合次数复位
		_refresh_support_point_marks()  # 支援点配额随边界复位 → 角标回蓝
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
				_try_summon_full_mp(u)  # 召唤剑卫（张奇）：回蓝后判满蓝触发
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
	busy = false
	battle_undo.capture(text_db.plain("ui.undo.base_turn", {"n": game_manager.turn_no}))  # 新玩家回合基准快照（2026-11-26）：含敌方行动后终态，悔棋退不过本帧
	_refresh_threat_button()  # 敌人回合收尾：恢复危险区开关使能（回合切换时因 busy 被禁用）


## 单个敌人行动薄包装：测试（test_ai_opportunistic）经此入口直调 AI 决策
func _enemy_act(enemy: Unit) -> void:
	await ai.enemy_act(enemy)


# ---------------- 胜负与 UI ----------------

func _check_victory() -> void:
	if game_manager == null:
		return
	var winner := game_manager.judge(units)
	if winner != "":
		_finish_game(winner)


func _finish_game(winner: String) -> void:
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
