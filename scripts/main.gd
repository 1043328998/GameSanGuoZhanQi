extends Node2D
class_name Main
## 主控脚本：加载关卡 JSON、构建棋盘与单位、处理玩家交互、驱动敌人回合 AI
##（2026-10-29 评估后重构：JSON 目录加载 → system/catalog_db.gd；单位生成 → system/unit_factory.gd；
##   薄包装层全部拆除，HUD/预估面板调用点直指 hud.*/forecast.*——main 只留状态机、输入分发、战斗编排）

# 调试覆盖：非空则跳过战役选关直接用此路径（开发与截图用）；正常值为空字符串（阶段 5a）
const LEVEL_PATH := ""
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
var ai: AIController
var saver: SaveSystem
var catalog: CatalogDB
var icon_db: IconDB      # 图标解析服务（底部抽屉图标接口）：技能/被动/buff/属性统一出口

var selected: Unit = null        # 当前选中的己方单位
var reachable: Dictionary = {}   # 可移动格集合 Vector2i -> true
var attackable: Dictionary = {}  # 可攻击目标 Vector2i -> Unit（技能目标选择时复用）

# 技能系统（data/skills.json 驱动，Stage 2.1）
var skill_defs: Dictionary = {}    # 技能 id -> 定义字典
var buff_defs: Dictionary = {}     # buff 目录（data/buffs.json，阶段 B）：id -> 定义字典
# 职业系统（data/classes.json，Stage 2.2）：id -> 职业定义（base/growth/default_skills）
var class_defs: Dictionary = {}
# AI 性格目录（data/ai_profiles.json，阶段 6）：性格 id -> 权重字典；按关卡 "ai_profile" 字段选
var ai_profiles: Dictionary = {}
var ai_profile_id := "standard"  # 当前关卡生效的 AI 性格 id（存档 battle 段记录，读档还原）
var targeting_mode := "attack"     # attack / skill_dmg / skill_heal / skill_aoe(cell) / skill_aoe_self / skill_aoe_unit
var targeting_range := 1           # 当前 TARGETING 指令的射程（无效目标反馈的范围判定用）
var active_skill: Dictionary = {}  # 当前选定待释放的技能定义
var aoe_landing: Dictionary = {}   # aoe 合法落点 Vector2i -> true
var executor: SkillExecutor        # 技能效果执行器（阶段 A 接线）：效果注册表 + 结算编排，effects 表驱动
# 当前 TARGETING 的射程橙区（damage/heal/aoe_unit/attack 模式）；悬停重绘高亮时补回，
# 保证"橙=施法者边缘射程（纯展示）、红=可点合法目标"两层语义在悬停前后都不丢
var _targeting_range_cells: Array[Vector2i] = []
# 当前 TARGETING 的射程外敌人占格（HL_ENEMY_WEAK，纯展示，与可点集天然互斥）；悬停重绘时补回
var _targeting_weak_cells: Array[Vector2i] = []

# 玩家回合交互状态机（火纹式指令流）
# IDLE 空闲 → SELECTED 已选（显示移动范围）→ MOVING 移动补间中
# → COMMAND 指令菜单（攻击/技能/待机）→ TARGETING 选择目标 → 回 IDLE
enum State { IDLE, SELECTED, MOVING, COMMAND, TARGETING }
var state: State = State.IDLE
var move_from_cell := Vector2i(-1, -1)  # 移动前的格子备份（右键撤销用）
var _last_preview_cell := Vector2i(-1, -1)  # 移动路径预览去重：上次悬停格（变化才重绘）
var _legend_selected_shown := false    # 图例气泡一次性标记：进入过 SELECTED（每局一次）
var _legend_targeting_shown := false   # 图例气泡一次性标记：进入过 TARGETING（每局一次）

var busy := false      # 移动补间 / 敌人回合进行中，冻结玩家操作
# game_over / winner / turn_no 已收归 GameManager（阶段 3，回合状态唯一真相源），经 game_manager.* 访问
var level_name := ""   # 当前关卡名（存档 battle 段用，读档时从存档还原）
var level_path := ""   # 当前关卡路径（阶段 5a：战役选关结果或 LEVEL_PATH 调试覆盖，存档 battle/progress 段共用）

# 读取按钮置位、reload_current_scene 后由新实例在 _ready 里读取的读档标志。
# 必须用 static：重载场景会重建 Main 实例，普通实例变量跨场景传递不了。
# 也因为是 static，访问必须写 Main.pending_load（实例内直接写 pending_load 会创建实例遮蔽副本）
static var pending_load := false

# GM 面板选关注入（调试）：非空则跳过战役自动选关直接用它；
# reload_current_scene 后由新实例在 _ready 里消费并复位（与 pending_load 同套路）
static var pending_level_path := ""

# 相机控制状态
var camera: Camera2D
var panning := false
var space_panning := false
var space_held := false
var last_mouse := Vector2.ZERO

# HUD（顶栏/信息面板/指令菜单）与预估面板（Step 2.6 后半迁出 ui/）：
# 部件与文本助手本体在各自文件，main 不再留薄包装，调用点直指 hud.*/forecast.*
var hud: HUD
var _hint_extra := ""      # 顶部提示追加段：已保存时间 / 本关已通关标记 / 读档失败提示

# GM 调试面板（选关重开 + 战场临时加角色）：本体在 ui/gm_panel.gd，F9 开关
var gm_panel: GMPanel

# 敌方回合集火目标：Step 2.5 起归 ai/ai_controller.gd 自有（focus_target），main 不再持有

var forecast: ForecastPanel          # 天地劫式战斗预估面板（Step 2.6 后半迁出 ui/forecast_panel.gd）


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
	# 图标解析服务（底部抽屉图标接口）：HUD 构建前注入——属性格/技能行/被动与 buff 芯片
	# 全部经 icon_db 解析（正式图→占位图→程序色块三级回退），hud 不探盘
	icon_db = IconDB.new()
	hud.icon_db = icon_db
	# HUD 与预估面板装配（原 _setup_ui 内联）：targeting/resolver 在 _build_world 后注入 forecast
	hud.build()
	hud.refresh_hint()  # 开局即显示 IDLE 上下文提示（否则首帧提示条为空，点选后才刷新）
	forecast.build(hud.popup_layer)  # 预估面板进 LAYER_POPUP 浮层（P1：与 HUD 分层，杜绝互压）
	# 数据目录加载（2026-10-29 迁入 CatalogDB）：技能/职业/AI 性格
	catalog = CatalogDB.new()
	skill_defs = catalog.load_skills()
	buff_defs = catalog.load_buffs()
	class_defs = catalog.load_classes()
	ai_profiles = catalog.load_ai_profiles()
	gm_panel.build()  # 职业/战役目录加载完后装配（职业下拉需要 class_defs）
	# 选关（阶段 5a）：读档场景下关卡由存档 battle.level_path 决定（load_battle_from_save 后填），
	# 正常开局走战役选关；LEVEL_PATH 非空时为调试覆盖，直接跳过选关
	if Main.pending_load:
		level_path = ""
	elif Main.pending_level_path != "":
		# GM 面板选关：调试覆盖战役自动选关，优先级仅次于读档
		level_path = Main.pending_level_path
		Main.pending_level_path = ""
		_hint_extra += " · GM选关: " + level_path.get_file()
		hud.compose_hint(_hint_extra)
	else:
		var picked: Dictionary = catalog.pick_level_path(LEVEL_PATH, saver.read_progress().get("cleared_levels", []))
		level_path = picked["path"]
		if picked["all_cleared"]:
			_hint_extra += " · 已全部通关"
			hud.compose_hint(_hint_extra)
	# 读档分派（Stage 2.4）：读取按钮先置 Main.pending_load 再 reload_current_scene，
	# 新实例在这里检测到标志后改从存档构建；读档失败（无文件/版本不符/解析失败）回退正常开局
	var data: Dictionary = {}
	var from_save := false
	if Main.pending_load:
		data = saver.load_battle_from_save()
		from_save = not data.is_empty()
		if from_save:
			level_path = str(data.get("level_path", level_path))
		else:
			_hint_extra = " · 存档读取失败，已重新开局"
			hud.compose_hint(_hint_extra)
			var repick: Dictionary = catalog.pick_level_path(LEVEL_PATH, saver.read_progress().get("cleared_levels", []))
			level_path = repick["path"]
			if repick["all_cleared"]:
				_hint_extra += " · 已全部通关"
				hud.compose_hint(_hint_extra)
	if not from_save:
		var res: Dictionary = catalog.load_level(level_path)
		if res.has("error"):
			hud.show_error(res["error"])
			return
		data = res["data"]
	if data.is_empty():
		return
	if from_save:
		# 直建分支标记：_build_world 见标记后逐字段还原单位，不重算职业公式与被动
		data["_from_save"] = true
		level_name = str(data.get("level_name", level_path))
	else:
		level_name = str(data.get("name", level_path))
	_build_world(data)
	game_manager = GameManager.new()
	add_child(game_manager)
	game_manager.game_over_signal.connect(_on_game_over)
	Main.pending_load = false  # 读档标志使命完成，复位防止后续重进场景误读档
	if from_save:
		saver.restore_battle_state(data)
	else:
		hud.refresh_turn_label()
		# 通关标记：progress 已含本关则追加"本关已通关"提示（只读，不写入）
		if saver.read_progress().get("cleared_levels", []).has(level_path):
			_hint_extra += " · 本关已通关✓"
			hud.compose_hint(_hint_extra)


# ---------------- 场景构建 ----------------

func _build_world(data: Dictionary) -> void:
	board = GridBoard.new()
	board.setup(data)
	add_child(board)
	# 目标/AOE 判定模块（Step 2.2 从本文件迁出）：只读引用 board/units
	targeting = Targeting.new()
	targeting.board = board
	targeting.units = units
	add_child(targeting)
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
	add_child(resolver)
	# 技能效果执行器（阶段 A 接线）：效果注册表（技能功能枚举）与结算编排，表驱动；
	# dead_cleanup/hp_changed 与 resolver 同出口（_remove_dead / hud.refresh_panel_if_showing）
	executor = SkillExecutor.new()
	executor.board = board
	executor.units = units
	executor.targeting = targeting
	executor.resolver = resolver
	executor.vfx = vfx
	executor.dead_cleanup.connect(_remove_dead)
	executor.hp_changed.connect(hud.refresh_panel_if_showing)
	executor.buff_defs = buff_defs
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
	var u := UnitFactory.spawn(udata, board, units, class_defs, skill_defs, buff_defs, from_save)
	if u == null:
		return null
	add_child(u)
	units.append(u)
	return u


## GM 面板入口：战场内临时加角色（与关卡构建同一套职业公式/被动/贴图回退链）。
## 只进内存不进关卡 JSON；返回生成的 Unit，出生点非法返回 null
func gm_spawn_unit(udata: Dictionary) -> Unit:
	return _spawn_unit(udata, false)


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
			MOUSE_BUTTON_RIGHT:
				if event.pressed:
					# 右键按当前状态分派：取消选中 / 撤销移动 / 返回菜单
					_on_right_click()
			MOUSE_BUTTON_LEFT:
				if event.pressed:
					if space_held:
						# 空格 + 左键拖拽平移
						space_panning = true
						panning = true
						last_mouse = event.position
					elif not panning:
						_handle_left_click()
				else:
					if space_panning:
						space_panning = false
						panning = false
	elif event is InputEventMouseMotion:
		if panning:
			camera.position -= (event.position - last_mouse) / camera.zoom
			last_mouse = event.position
		else:
			# 非拖拽平移时处理悬停（TARGETING 状态的战斗预感预览）
			_handle_hover()
	elif event is InputEventKey and event.keycode == KEY_F9 and event.pressed and not event.echo:
		gm_panel.toggle()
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


## 以鼠标位置为中心缩放（限制在 0.5 ~ 2.5 倍）
func _zoom(factor: float) -> void:
	if camera == null:
		return
	var before := get_global_mouse_position()
	camera.zoom = (camera.zoom * factor).clamp(Vector2(0.5, 0.5), Vector2(2.5, 2.5))
	var after := get_global_mouse_position()
	camera.position += before - after


func _setup_camera() -> void:
	camera = Camera2D.new()
	camera.position = Vector2(12 * 64 / 2.0, 10 * 64 / 2.0)
	add_child(camera)
	camera.make_current()


# ---------------- 玩家交互（火纹式指令流状态机） ----------------

## 统一状态切换入口：所有状态变更必须经过这里
## 负责通用清理：离开 TARGETING 隐藏战斗预估面板、非 COMMAND 隐藏指令菜单
## P1：首次进入 SELECTED / TARGETING 时弹一次性图例气泡（高亮语义提示，3s 自动隐去）
func _set_state(s: State) -> void:
	if state == State.TARGETING and s != State.TARGETING:
		forecast.hide()
	if s != State.COMMAND:
		hud.hide_command_menu()
	state = s
	hud.refresh_hint()  # 提示条上下文文案随状态切换（统一经此出口，调用方不换地方）
	if s == State.SELECTED and not _legend_selected_shown:
		_legend_selected_shown = true
		hud.show_legend("蓝格 = 移动范围 · 红格 = 可攻击目标")
	elif s == State.TARGETING and not _legend_targeting_shown:
		_legend_targeting_shown = true
		hud.show_legend("红格 = 合法目标 · 紫格 = 技能波及 · 右键/Esc 返回")


## 回到 IDLE：清技能目标状态、取消选中、清除范围高亮（菜单/预览由 _set_state 清理）
func _reset_interaction() -> void:
	targeting_mode = "attack"
	targeting_range = 1
	active_skill = {}
	_targeting_range_cells = []
	_targeting_weak_cells = []
	_last_preview_cell = Vector2i(-1, -1)  # 取消交互时复位路径预览去重标记
	_set_state(State.IDLE)
	_deselect()
	hud.hide_info_panel()  # 底部抽屉随取消选中收起（天地劫式：无选中不占屏幕）


## 右键取消：按当前状态分派
func _on_right_click() -> void:
	if busy:
		return  # 移动/撤销补间或敌人回合进行中，不响应
	if gm_panel != null:
		gm_panel.cancel_placing()  # 右键同时退出 GM 放置模式
	match state:
		State.IDLE:
			pass
		State.SELECTED:
			# 取消选中回 IDLE
			_reset_interaction()
		State.MOVING:
			pass  # 移动补间进行中，不响应
		State.COMMAND:
			# 撤销本次移动：回到移动前格子并恢复选中
			_undo_move()
		State.TARGETING:
			if targeting_mode == "attack":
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
				hud.show_command_menu()


func _handle_left_click() -> void:
	if game_manager == null or game_manager.game_over or busy:
		return
	if game_manager.current != GameManager.Turn.PLAYER:
		return
	# GM 放置模式优先：下一次棋盘左键落子，不走正常选择/移动流程
	if gm_panel != null and gm_panel.placing:
		gm_panel.place_at_mouse()
		return
	var cell := board.world_to_grid(get_global_mouse_position())
	if not board.is_in_bounds(cell):
		# 点在棋盘外等同点空白：按状态取消
		_on_right_click()
		return
	var target := Rules.unit_at(cell, units)
	match state:
		State.IDLE:
			if target != null and target.team == TEAM_PLAYER and not target.moved:
				# 点未行动的己方单位：进入选中
				_select_unit(target)
				_set_state(State.SELECTED)
			elif target != null:
				# 已行动单位或敌人：仅查看信息（白框转移到该单位，底部抽屉升起）
				hud.view_unit_info(target)
			else:
				# 点空地：收起底部抽屉（与"点任意单位升起"对称）
				hud.hide_info_panel()
		State.SELECTED:
			if target == selected:
				# 点自己所在格 = 原地待命，直接弹指令菜单（不播放移动）
				_start_move(selected, cell)
			elif target != null and target.team == TEAM_PLAYER and not target.moved:
				# 改选另一个未行动的己方单位
				_select_unit(target)
			elif target != null:
				# 已行动单位或敌人：仅查看信息（白框转移到该单位），保持当前选中
				hud.view_unit_info(target)
			elif reachable.has(cell):
				# 点蓝格：播放移动，到位后弹指令菜单
				_start_move(selected, cell)
			else:
				# 点空白或其他不可达格：取消选中
				_reset_interaction()
		State.MOVING:
			pass  # busy 已拦截，这里兜底
		State.COMMAND:
			pass  # 指令菜单按钮自行处理点击；棋盘点击忽略
		State.TARGETING:
			# 两段式分派：合法目标 -> 结算；射程内非目标格 -> "无效目标"反馈；射程外同理（不结算）
			# aoe 维持点落点；右键仍是返回上一级的唯一退出
			var hit_enemy := target != null and attackable.has(cell) and target.team == TEAM_ENEMY
			var hit_ally := target != null and attackable.has(cell) and target.team == TEAM_PLAYER
			if targeting_mode == "attack" and hit_enemy:
				_do_attack(selected, target)
			elif targeting_mode == "skill_dmg" and hit_enemy:
				_cast_skill(selected, active_skill, target)
			elif targeting_mode == "skill_heal" and hit_ally:
				_cast_skill(selected, active_skill, target)
			elif targeting_mode == "skill_aoe" and aoe_landing.has(cell):
				_cast_skill(selected, active_skill, cell)
			elif targeting_mode == "skill_aoe_self":
				# 自身中心 aoe：无需选格，左键任意处确认施放
				_cast_skill(selected, active_skill, null)
			elif targeting_mode == "skill_aoe_unit" and hit_enemy:
				# 单位中心 aoe（逐格判定）：点选射程内的敌人格，以实际点击的那格为十字中心结算
				_cast_skill(selected, active_skill, cell)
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
			elif target != null:
				# 落点 aoe 模式下点单位：仅查看信息（白框转移到该单位）
				hud.view_unit_info(target)


func _select_unit(u: Unit) -> void:
	_deselect()
	selected = u
	u.set_selected(true)
	hud.view_unit_info(u)  # 白框跟随信息面板转移（选中单位的白框由黄框优先级压制）
	# 显示移动范围（蓝）+ 从当前位置与可达格可攻击的敌人（红）
	var reach := {}
	if not u.moved:
		reach = board.get_reachable(board.world_to_grid(u.position), u.move, u.size, Rules.path_blocked(u, units), Rules.land_blocked(u, units))
	reachable = reach
	attackable = targeting.compute_attackable(u, reach)
	_last_preview_cell = Vector2i(-1, -1)  # 换选中单位后强制重绘路径预览
	# 蓝区铺"可达锚点的 footprint 并集"（大单位显示与实体一致；1×1 时并集==锚点集，行为等价）
	board.highlight_cells(targeting.move_display_cells(reach, u), GridBoard.HL_MOVE)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)


func _deselect() -> void:
	if selected != null and is_instance_valid(selected):
		selected.set_selected(false)
	selected = null
	reachable = {}
	attackable = {}
	aoe_landing = {}
	if board != null:
		board.clear_highlights()


## 开始移动：记录原位置备份，Tween 播放完毕后进入 COMMAND 弹指令菜单
func _start_move(u: Unit, dest: Vector2i) -> void:
	busy = true
	move_from_cell = board.world_to_grid(u.position)
	_set_state(State.MOVING)
	# 寻路占位 = 敌方 footprint（友军格可穿越，只禁落点）
	var path := board.find_path(board.world_to_grid(u.position), dest, u.size, Rules.path_blocked(u, units))
	if not path.is_empty():
		var tw := create_tween()
		for p in path:
			# 每个路径段按移动方向更新朝向（tween_callback 在段起点触发，贴图存在时有转向视觉效果）
			tw.tween_callback(Callable(u, "face_toward").bind(p))
			tw.tween_property(u, "position", board.grid_to_world(p), 0.12)
		await tw.finished
	busy = false
	_enter_command()


## 进入指令菜单：清移动范围高亮，按新位置计算可攻击目标，决定技能按钮可用性
## 两段式交互：攻击/技能按钮不再因"无合法目标"禁用——进 TARGETING 先看范围区域，点错给反馈
func _enter_command() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	board.clear_highlights()
	# 从新位置（仅当前格）计算可攻击敌人
	attackable = targeting.compute_attackable(selected, {})
	hud.skill_button.disabled = selected.skills.is_empty()
	hud.update_info_panel(selected)
	hud.switch_menu_content("command")
	_set_state(State.COMMAND)
	hud.show_command_menu()


## 撤销本次移动（原型阶段的友好设计，火纹正式规则无撤销；正式版可移除）
## 把单位 Tween 回移动前的格子，占位/寻路依赖的 position 完全还原，重新显示移动范围
func _undo_move() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	hud.hide_command_menu()  # 撤销滑动期间先收起菜单
	busy = true
	# 撤销寻路同样绕开敌方占位（与正向移动同规则）
	var path := board.find_path(board.world_to_grid(selected.position), move_from_cell, selected.size, Rules.path_blocked(selected, units))
	if not path.is_empty():
		var tw := create_tween()
		for p in path:
			# 撤销移动同样逐段更新朝向（与正向移动一致）
			tw.tween_callback(Callable(selected, "face_toward").bind(p))
			tw.tween_property(selected, "position", board.grid_to_world(p), 0.1)
		await tw.finished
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
	_enter_command()


## 指令菜单：攻击按钮 -> 进入普攻目标选择（两段式：先铺射程范围底色，再点目标）
func _on_attack_command_pressed() -> void:
	if state != State.COMMAND or selected == null:
		return
	targeting_mode = "attack"
	targeting_range = selected.range
	active_skill = {}
	board.clear_highlights()
	# 范围区域：以**施法者 footprint 最近边缘格**为基准铺射程地砖（橙红）——
	# 两段式语义：橙 = 从这只单位的任意占用格出发够得着的格，红 = 其中合法目标（用大单位也是边缘距离）
	_targeting_range_cells = targeting.range_cells_for_targets(selected.range, [selected])
	board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	# 射程外敌人占格：暗红棕弱高亮，与可点红/橙射程区区分（语义与时机见 _weak_target_cells）
	_targeting_weak_cells = targeting.weak_target_cells(selected, active_skill, attackable, aoe_landing)
	board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
	_set_state(State.TARGETING)


## 指令菜单：技能按钮 -> 切换到技能子菜单（列出本单位已装备技能与冷却状态）
func _on_skill_menu_pressed() -> void:
	if state != State.COMMAND or selected == null:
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
## aoe（self/unit_enemy_cell/cell_ground）：维持现状——合法落点即范围（绿高亮），悬停落点十字红预览，不另铺范围底色
func _start_skill_targeting(def: Dictionary) -> void:
	if selected == null or not is_instance_valid(selected):
		return
	active_skill = def
	targeting_mode = "attack"
	var target_kind: String = str(def.get("target", ""))
	var rng: int = int(def.get("range", 1))
	targeting_range = rng
	board.clear_highlights()
	match target_kind:
		"unit_enemy":
			targeting_mode = "skill_dmg"
			attackable = targeting.skill_targets_in_range(selected, TEAM_ENEMY, rng)
			_targeting_range_cells = targeting.range_cells_for_targets(rng, [selected])
			board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
			board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		"unit_ally":
			targeting_mode = "skill_heal"
			attackable = targeting.heal_targets_in_range(selected, rng)
			board.highlight_cells(targeting.range_cells_for_targets(rng, [selected]), GridBoard.HL_RANGE_HEAL)
			board.highlight_cells(attackable.keys(), GridBoard.HL_HEAL)
		"self":
			# 自身中心：无需选格，进 TARGETING 即铺"footprint 各格面积并集"面积预览 + 命中预估；左键任意处确认
			targeting_mode = "skill_aoe_self"
			var own := board.world_to_grid(selected.position)
			board.highlight_cells(targeting.aoe_area_cells(selected, def, own).keys(), GridBoard.HL_ATTACK)
			forecast.update_aoe_forecast(own, selected, active_skill)
			forecast.show()
		"unit_enemy_cell":
			# 单位中心（逐格射程判定）：敌方单位每个 footprint 格单独判"施法者边缘距离→该格 ≤ 射程"，
			# 只有射程内的格子可点（大单位可能只有边缘格可点）；面积中心 = 实际点击的那格，不再是目标锚点
			targeting_mode = "skill_aoe_unit"
			attackable = targeting.aoe_unit_targets_in_range(selected, rng)
			_targeting_range_cells = targeting.range_cells_for_targets(rng, [selected])
			board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
			board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		"cell_ground", "cell_empty":
			# 落点中心：合法落点即范围（绿高亮），悬停落点面积红预览；cell_empty 为阶段 C 召唤预留，同走合法落点集
			targeting_mode = "skill_aoe"
			aoe_landing = targeting.aoe_landing_cells(board.world_to_grid(selected.position), rng, selected.size)
			board.highlight_cells(aoe_landing.keys(), GridBoard.HL_HEAL)
		_:
			push_error("未知技能 target: " + target_kind + "（技能 " + str(def.get("id", "?")) + "）")
	# 任意 TARGETING 统一铺"射程外敌人占格"暗红棕弱高亮（含 self 模式；与可点集天然互斥，见 _weak_target_cells）
	_targeting_weak_cells = targeting.weak_target_cells(selected, active_skill, attackable, aoe_landing)
	board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
	hud.hide_command_menu()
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
		if targeting.center_mode_of(def) == "unit" and target is Unit:
			var tu: Unit = target
			if Rules.unit_distance(caster, tu) > int(def.get("range", 1)):
				return
		else:
			var check_center := targeting.aoe_center_cell(caster, def, target)
			if Rules.cell_unit_distance(check_center, caster) > int(def.get("range", 1)):
				return
	# 扣除法力：按钮层已按 MP 禁用，这里是双保险；不足直接放弃施法
	var cost: int = int(def.get("mp_cost", 0))
	if not caster.spend_mp(cost):
		return
	busy = true
	# 施法时面向目标：aoe = 中心格（self 中心与自身同格，face_toward 零差值不转向）；其余 = 目标单位格
	if targeting.is_area_skill(def):
		caster.face_toward(targeting.aoe_center_cell(caster, def, target))
	else:
		caster.face_toward(board.world_to_grid((target as Unit).position))
	# 效果结算：effects 列表顺序即时点（首条 = 释放前，末条 = 释放后）；致死清理与面板刷新走 executor 信号
	await executor.execute(caster, def, target)
	# 冷却从释放当回合开始计
	if is_instance_valid(caster):
		caster.cooldowns[sid] = int(def.get("cooldown", 1))
	_finish_action(caster)


## 阵亡清理：列表中 hp<=0 的单位延迟移除，移除前刷新面板（显示 HP 0）
func _remove_dead(list: Array) -> void:
	for u: Unit in list:
		if is_instance_valid(u) and u.hp <= 0:
			hud.refresh_panel_if_showing(u)
			units.erase(u)
			u.queue_free()


## 行动完毕收尾（普攻与技能共用，避免两处漂移）：
## moved=true + 置灰 → 清 attackable/aoe_landing → 清高亮 → 回 IDLE → 复位 busy → 胜负判定
func _finish_action(u: Unit) -> void:
	if is_instance_valid(u):
		u.moved = true
		u.refresh_tint()
		hud.refresh_panel_if_showing(u)  # 面板状态更新为"已行动"
	attackable = {}
	aoe_landing = {}
	if board != null:
		board.clear_highlights()
	_reset_interaction()
	busy = false
	_check_victory()


## 指令菜单：待机按钮 -> 本回合行动完毕，回 IDLE
func _on_wait_pressed() -> void:
	if state != State.COMMAND or selected == null:
		return
	selected.moved = true
	selected.refresh_tint()
	hud.update_info_panel(selected)
	_reset_interaction()


## TARGETING 状态悬停：按 targeting_mode 分派预估预览
## 普攻/伤害/治疗：悬停高亮目标时显示双方预估卡片；aoe：悬停落点时重绘高亮（可点色盖顶 + 十字紫波及预览）并显示命中预览
## SELECTED 状态悬停：移动路径预览（见 _update_move_preview，Stage 2.6）
func _handle_hover() -> void:
	if state == State.SELECTED and selected != null:
		# 移动路径预览：悬停可达格时用 HL_PATH 铺出现算路径 + 落位 footprint 轮廓（1×1 也生效）
		_update_move_preview(board.world_to_grid(get_global_mouse_position()))
		return
	if state != State.TARGETING or selected == null:
		return
	var cell := board.world_to_grid(get_global_mouse_position())
	if targeting_mode == "skill_aoe_self":
		return  # 自身中心：预览静态（自身十字+命中预估已铺好），不随悬停变化
	if targeting_mode == "skill_aoe_unit":
		# 单位中心：悬停某格时以该格为十字中心预览命中格 + 命中统计（扫过大单位各格时预览跟着动）。
		# 分层铺序：橙射程区 → 暗红棕射程外敌格 → 紫十字 → 红可点集盖顶（红集恒等于可点集；
		# 紫只在"不可点的波及格"可见，与可点红互不混淆）
		board.clear_highlights()
		board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
		board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
		if attackable.has(cell):
			# 紫色预览 = _aoe_area_cells 面积集（unit 模式=点击格单十字），与结算同一函数
			board.highlight_cells(targeting.aoe_area_cells(selected, active_skill, cell).keys(), GridBoard.HL_AOE)
		board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		if attackable.has(cell):
			forecast.update_aoe_forecast(cell, selected, active_skill)
			forecast.show()
		else:
			forecast.hide()
		return
	if targeting_mode == "skill_aoe":
		# 落点中心：绿 landing 恒等于可点集；悬停落点的十字波及用紫色预览（绿盖顶同理），WEAK 垫底
		board.clear_highlights()
		board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
		if aoe_landing.has(cell):
			# 紫色预览 = _aoe_area_cells 面积集（cell 模式=落点单十字），与结算同一函数
			board.highlight_cells(targeting.aoe_area_cells(selected, active_skill, cell).keys(), GridBoard.HL_AOE)
		board.highlight_cells(aoe_landing.keys(), GridBoard.HL_HEAL)
		if aoe_landing.has(cell):
			forecast.update_aoe_forecast(cell, selected, active_skill)
			forecast.show()
		else:
			forecast.hide()
		return
	# 单位目标模式：恢复卡片显示，隐藏 aoe 补充行
	forecast.show_cards()
	var skill_arg: Dictionary = {} if targeting_mode == "attack" else active_skill
	if attackable.has(cell):
		forecast.update_battle_forecast(selected, attackable[cell], skill_arg)
		forecast.show()
	else:
		forecast.hide()


## 移动路径预览（Stage 2.6）：SELECTED 悬停可达格时，用 HL_PATH（深色底+白点）铺——
## find_path 现算路径 + 目标 anchor 的 footprint 轮廓（1×1 也生效，轮廓=单格）；
## 离开可达格/取消时清空（恢复可达/可攻击高亮）。变化才重绘（_last_preview_cell 去重），棋盘小不做性能优化
func _update_move_preview(cell: Vector2i) -> void:
	if cell == _last_preview_cell:
		return
	_last_preview_cell = cell
	board.clear_highlights()
	# 蓝区同样铺并集（与 _select_unit 同一口径；点击判定仍用 reachable 锚点）
	board.highlight_cells(targeting.move_display_cells(reachable, selected), GridBoard.HL_MOVE)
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


## 结算伤害（main 侧入口）：冻结输入 → 交给 CombatResolver 分步演出（正手→反击→收尾信号）
## 编排本体在 battle/combat_resolver.gd；阵亡清理/面板刷新/行动收尾由信号回调 main 现有函数
func _do_attack(attacker: Unit, target: Unit) -> void:
	busy = true
	await resolver.do_attack(attacker, target)


# ---------------- 敌人回合 AI ----------------

## 结束回合按钮回调：进入敌人回合
func _on_end_turn_pressed() -> void:
	if game_manager == null or game_manager.game_over or busy:
		return
	if game_manager.current != GameManager.Turn.PLAYER:
		return
	# 关闭可能存在的指令菜单/选中状态再进入敌人回合
	_reset_interaction()
	_run_enemy_turn()


## 敌人回合编排薄包装（Step 2.5 决策主体迁出至 ai/ai_controller.gd）：
## 前置（回合切换/按钮禁用/敌方冷却回蓝）与收尾（玩家侧回复/回合计数/按钮恢复）留在 main；
## AI 决策 await ai.run_enemy_turn()；终局时直接返回（与旧逻辑一致：冻结在 busy，按钮保持禁用）
func _run_enemy_turn() -> void:
	busy = true
	game_manager.start_enemy_turn()
	hud.end_turn_button.disabled = true
	hud.set_save_enabled(false)   # 敌人回合进行中禁止保存（busy 期快照无意义且会打乱 AI 时序）
	hud.set_load_enabled(false)   # 敌人回合进行中禁止读档（重载场景会与正在进行的 AI 协程冲突）
	# 敌方回合开始：冷却推进 1 回合（最低 0）+ buff 衰减（与冷却同边界）+ 按玩家同款公式回蓝（含被动加成）——与玩家回合完全对称
	for e in units:
		if is_instance_valid(e) and e.team == TEAM_ENEMY:
			for sid: Variant in e.cooldowns:
				e.cooldowns[sid] = maxi(0, int(e.cooldowns[sid]) - 1)
			e.tick_buffs()
			if e.max_mp > 0:
				e.restore_mp(ai.mp_regen_amount(e))
	await ai.run_enemy_turn()
	if game_manager.game_over:
		return
	# 敌人回合结束：回到玩家回合并重置行动标记
	game_manager.start_player_turn()
	game_manager.advance_turn()  # 一个完整敌我轮次结束，回合计数 +1
	hud.refresh_turn_label()
	hud.end_turn_button.disabled = false
	hud.set_save_enabled(true)
	hud.set_load_enabled(true)
	for u in units:
		if is_instance_valid(u) and u.team == TEAM_PLAYER:
			u.moved = false
			u.refresh_tint()
			# 玩家回合开始：所有技能冷却推进 1 回合（最低为 0）+ buff 衰减（与冷却同一边界定义）
			for sid: Variant in u.cooldowns:
				u.cooldowns[sid] = maxi(0, int(u.cooldowns[sid]) - 1)
			u.tick_buffs()
			# 法力回复：回合切换处统一回蓝（非单位行动时），封顶 max_mp；max_mp=0 的单位无蓝条跳过
			if u.max_mp > 0:
				u.restore_mp(ai.mp_regen_amount(u))
			hud.refresh_panel_if_showing(u)
	busy = false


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
	var text := "玩家胜利！" if winner == TEAM_PLAYER else "敌人胜利！"
	hud.message_label.text = text
	hud.message_label.visible = true
	hud.end_turn_button.disabled = true
	hud.set_save_enabled(false)   # 终局后禁止保存（战斗已结束，快照无意义）
	hud.set_load_enabled(true)    # 终局后允许读档重开（从存档恢复）
	if winner == TEAM_PLAYER:
		saver.record_progress()  # 通关标记写回存档 progress.cleared_levels（玩家胜利才记录）
		# 战役推进（阶段 5a）：延时后重载场景，新实例的选关逻辑自动选中下一未通关关；
		# 已是最后一关则回第一关并提示"已全部通关"（pick_level_path 兜底）
		hud.message_label.text = text + "\n即将进入下一关…"
		await get_tree().create_timer(2.0).timeout
		if is_inside_tree():
			get_tree().reload_current_scene()


func _on_game_over(_winner: String) -> void:
	# 状态机终局信号：此处冻结操作即可，文字在 _finish_game 中显示
	busy = false
