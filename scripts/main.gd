extends Node2D
class_name Main
## 主控脚本：加载关卡 JSON、构建棋盘与单位、处理玩家交互、驱动敌人回合 AI

# 调试覆盖：非空则跳过战役选关直接用此路径（开发与截图用）；正常值为空字符串（阶段 5a）
const LEVEL_PATH := ""
const CAMPAIGN_PATH := "res://data/campaign.json"
const SKILLS_PATH := "res://data/skills.json"
const TEAM_PLAYER := "player"
const TEAM_ENEMY := "enemy"
# 命中/暴击公式常量已随结算链迁入 battle/combat_resolver.gd（Step 2.4，调平衡去那里改）
# MP 回复已改为公式函数 ai.mp_regen_amount()（上限的 10% 缓慢恢复 + 被动加成），不再用固定常量
# 信息面板迷你条宽度 INFO_BAR_W 已随 HUD 迁入 ui/hud.gd（Step 2.6 后半）
const CLASSES_PATH := "res://data/classes.json"
const AI_PROFILES_PATH := "res://data/ai_profiles.json"  # AI 性格目录（阶段 6）：关卡 JSON "ai_profile" 字段选性格，缺省 standard
# 存档路径与版本号已随存档系统迁入 system/save_system.gd（Step 2.6 前半）

var board: GridBoard
var units: Array[Unit] = []
var game_manager: GameManager
var targeting: Targeting
var vfx: BattleVFX
var resolver: CombatResolver
var ai: AIController
var saver: SaveSystem

var selected: Unit = null        # 当前选中的己方单位
var reachable: Dictionary = {}   # 可移动格集合 Vector2i -> true
var attackable: Dictionary = {}  # 可攻击目标 Vector2i -> Unit（技能目标选择时复用）

# 技能系统（data/skills.json 驱动，Stage 2.1）
var skill_defs: Dictionary = {}    # 技能 id -> 定义字典
# 职业系统（data/classes.json，Stage 2.2）：id -> 职业定义（base/growth/default_skills）
var class_defs: Dictionary = {}
# AI 性格目录（data/ai_profiles.json，阶段 6）：性格 id -> 权重字典；按关卡 "ai_profile" 字段选
var ai_profiles: Dictionary = {}
var ai_profile_id := "standard"  # 当前关卡生效的 AI 性格 id（存档 battle 段记录，读档还原）
var targeting_mode := "attack"     # attack / skill_dmg / skill_heal / skill_aoe(cell) / skill_aoe_self / skill_aoe_unit
var targeting_range := 1           # 当前 TARGETING 指令的射程（无效目标反馈的范围判定用）
var active_skill: Dictionary = {}  # 当前选定待释放的技能定义
var aoe_landing: Dictionary = {}   # aoe 合法落点 Vector2i -> true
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

var busy := false      # 移动补间 / 敌人回合进行中，冻结玩家操作
# game_over / winner / turn_no 已收归 GameManager（阶段 3，回合状态唯一真相源），经 game_manager.* 访问
var level_name := ""   # 当前关卡名（存档 battle 段用，读档时从存档还原）
var level_path := ""   # 当前关卡路径（阶段 5a：战役选关结果或 LEVEL_PATH 调试覆盖，存档 battle/progress 段共用）

# 读取按钮置位、reload_current_scene 后由新实例在 _ready 里读取的读档标志。
# 必须用 static：重载场景会重建 Main 实例，普通实例变量跨场景传递不了。
# 也因为是 static，访问必须写 Main.pending_load（实例内直接写 pending_load 会创建实例遮蔽副本）
static var pending_load := false

# 相机控制状态
var camera: Camera2D
var panning := false
var space_panning := false
var space_held := false
var last_mouse := Vector2.ZERO

# HUD（顶栏/信息面板/指令菜单）与预估面板已迁出（Step 2.6 后半）：部件经 hud.* / forecast.* 访问
var hud: HUD
var _hint_extra := ""      # 顶部提示追加段：已保存时间 / 本关已通关标记 / 读档失败提示

# 敌方回合集火目标：Step 2.5 起归 ai/ai_controller.gd 自有（focus_target），main 不再持有

var forecast: ForecastPanel          # 天地劫式战斗预估面板（Step 2.6 后半迁出 ui/forecast_panel.gd）


func _ready() -> void:
	# HUD 与预估面板（Step 2.6 后半迁出）：_setup_ui 需实例已存在；targeting/resolver 在 _build_world 注入
	hud = HUD.new()
	hud.main = self
	add_child(hud)
	forecast = ForecastPanel.new()
	forecast.main = self
	add_child(forecast)
	_setup_camera()
	_setup_ui()
	_load_skills()
	_load_classes()
	_load_ai_profiles()
	# 存档系统（Step 2.6 前半从本文件迁出）：在 _ready 最早处实例化——
	# 读档分派（下方 load_battle_from_save）与按钮回调都依赖它，无需 board（经 main 引用动态读）
	saver = SaveSystem.new()
	saver.main = self
	add_child(saver)
	# 选关（阶段 5a）：读档场景下关卡由存档 battle.level_path 决定（load_battle_from_save 后填），
	# 正常开局走战役选关；LEVEL_PATH 非空时为调试覆盖，直接跳过选关
	if Main.pending_load:
		level_path = ""
	else:
		level_path = _pick_level_path()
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
			_compose_hint()
			level_path = _pick_level_path()  # 读档失败回退正常开局，仍需选关
	if not from_save:
		data = _load_level()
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
		_refresh_turn_label()
		# 通关标记：progress 已含本关则追加"本关已通关"提示（只读，不写入）
		if saver.read_progress().get("cleared_levels", []).has(level_path):
			_hint_extra += " · 本关已通关✓"
			_compose_hint()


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
	resolver.hp_changed.connect(_refresh_panel_if_showing)
	resolver.dead_cleanup.connect(_remove_dead)
	resolver.attack_finished.connect(_finish_action)
	add_child(resolver)
	# 敌人回合 AI（Step 2.5 从本文件迁出）：评分制决策族；units/game_over 经 main 引用动态读，
	# 施法/普攻回 main._cast_skill/_do_attack；集火目标 focus_target 由 AI 模块自有
	ai = AIController.new()
	ai.main = self
	ai.board = board
	ai.targeting = targeting
	ai.resolver = resolver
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
	for udata in data.get("units", []):
		var cell := Vector2i(int(udata.get("x", -1)), int(udata.get("y", -1)))
		# 出生校验（Stage 2.6）：整 footprint 必须界内 + 全格可通过 + 不与已建单位重叠，违例跳过
		var usz := clampi(int(udata.get("size", 1)), 1, 3)
		if not Rules.birth_valid(cell, usz, board, units):
			push_warning("出生点非法(界内/可通过/无占用)，已跳过: %s" % str(udata))
			continue
		# 职业制：class 合法时按等级公式算属性，JSON 显式写的字段作为覆盖值优先
		var eff: Dictionary = udata.duplicate()
		var u := Unit.new()
		if data.get("_from_save", false):
			# 读档直建分支（Stage 2.4）：存的是最终结算值，setup 建视觉骨架后逐字段覆盖。
			# 不重算职业公式、不叠被动（保存值已含被动加成，再叠会翻倍），
			# 保证"存什么读回什么"严格一致。
			# 注意：setup 会把 max_hp=max(原hp)、max_mp=mp、cooldowns 全置 0、moved 不设，全部必须显式覆盖
			u.setup(udata, board.cell_size)
			u.max_hp = int(udata.get("max_hp", u.hp))
			u.max_mp = int(udata.get("max_mp", u.mp))
			u.hp = int(udata.get("hp", u.max_hp))
			u.mp = int(udata.get("mp", u.max_mp))
			u.atk = int(udata.get("atk", u.atk))
			u.def = int(udata.get("def", u.def))
			u.move = int(udata.get("move", u.move))
			u.range = int(udata.get("range", u.range))
			u.skill = int(udata.get("skill", u.skill))
			u.speed = int(udata.get("speed", u.speed))
			u.level = int(udata.get("level", 1))
			u.cls_name = str(udata.get("class", ""))
			u.sprite_id = str(udata["sprite_id"])  # 贴图基名一并存档还原（读档后朝向贴图不丢；v1 旧档缺省在迁移钩子补 ""，见 save_system.gd）
			u.size = clampi(int(udata["size"]), 1, 3)  # 体型（v1 旧档缺省在迁移钩子补 1）
			u.moved = bool(udata.get("moved", false))
			u.mp_regen_bonus = int(udata.get("mp_regen_bonus", 0))
			u.skills = []
			u.cooldowns = {}
			for sid: Variant in udata.get("skills", []):
				u.skills.append(str(sid))
			for sid: Variant in udata.get("cooldowns", {}):
				u.cooldowns[str(sid)] = int(udata["cooldowns"][sid])
			u.refresh_tint()  # 应用 moved 染色（setup 不处理行动标记）
		elif udata.has("class"):
			var cid := str(udata["class"])
			if class_defs.has(cid):
				var cdef: Dictionary = class_defs[cid]
				var lv := int(udata.get("level", 1))
				var base: Dictionary = cdef.get("base", {})
				var growth: Dictionary = cdef.get("growth", {})
				for key: Variant in base:
					if not eff.has(key):
						eff[key] = int(round(float(base[key]) + float(growth.get(key, 0)) * (lv - 1)))
				if not eff.has("skills") and cdef.has("default_skills"):
					eff["skills"] = cdef["default_skills"]
				u.cls_name = str(cdef.get("name", cid))
				u.level = lv
				u.sprite_id = cid  # 贴图基名 = 职业 id（assets/characters/<cid>_*.png）
			else:
				push_warning("未知职业 %s，退回显式数值: %s" % [cid, str(udata)])
			u.setup(eff, board.cell_size)
			u._apply_passives(skill_defs)  # 被动在职业公式/显式数值之后叠加（先基础值 → 后被动加成）
		else:
			u.setup(eff, board.cell_size)
			u._apply_passives(skill_defs)
		u.position = board.grid_to_world(cell)
		add_child(u)
		units.append(u)


## 读取关卡 JSON，解析失败时 push_error 并在屏幕显示错误文字
func _load_level() -> Dictionary:
	if not FileAccess.file_exists(level_path):
		push_error("关卡文件不存在: " + level_path)
		_show_error("关卡文件不存在:\n" + level_path)
		return {}
	var f := FileAccess.open(level_path, FileAccess.READ)
	var text := f.get_as_text()
	var data = JSON.parse_string(text)
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("关卡 JSON 解析失败: " + level_path)
		_show_error("关卡 JSON 解析失败，\n请检查 " + level_path + " 格式")
		return {}
	return data


## 读取战役配置（阶段 5a）：levels 为关卡路径数组；文件缺失/格式错退化为只含第一关的保底列表
func _load_campaign() -> Array:
	if not FileAccess.file_exists(CAMPAIGN_PATH):
		push_error("战役配置不存在: " + CAMPAIGN_PATH)
		return ["res://levels/level_01.json"]
	var f := FileAccess.open(CAMPAIGN_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("战役配置解析失败: " + CAMPAIGN_PATH)
		return ["res://levels/level_01.json"]
	var levels: Array = []
	for p: Variant in data.get("levels", []):
		levels.append(str(p))
	if levels.is_empty():
		push_error("战役配置 levels 为空: " + CAMPAIGN_PATH)
		return ["res://levels/level_01.json"]
	return levels


## 战役选关（阶段 5a）：LEVEL_PATH 非空为调试覆盖直接用；否则选 cleared_levels 之外的第一关，
## 全部通关则回第一关并在顶部提示"已全部通关"
func _pick_level_path() -> String:
	if LEVEL_PATH != "":
		return LEVEL_PATH
	var levels := _load_campaign()
	var cleared: Array = saver.read_progress().get("cleared_levels", [])
	for p: String in levels:
		if not cleared.has(p):
			return p
	_hint_extra += " · 已全部通关"
	return levels[0]


# ---------------- 存档系统 ----------------
# Step 2.6 前半已迁出至 system/save_system.gd（存档格式常量 SAVE_PATH/SAVE_VERSION 随文件迁入）；
# main 只留按钮回调薄包装，序列化/进度/读档恢复全在 saver。

## 顶部提示统一出口（薄包装）：本体在 ui/hud.gd
func _compose_hint() -> void:
	hud.compose_hint(_hint_extra)


## 回合指示统一出口（薄包装）：本体在 ui/hud.gd
func _refresh_turn_label() -> void:
	hud.refresh_turn_label()


## 保存按钮：busy（移动补间/敌人回合）或 game_over 时禁用，由按钮 disabled 保证，这里再兜底
func _on_save_pressed() -> void:
	saver.on_save_pressed()


## 读取按钮：无档给提示；有档则置读档标志并重载当前场景，新实例在 _ready 里走读档构建
func _on_load_pressed() -> void:
	saver.on_load_pressed()


## 读取技能 JSON（数组格式，每项含 id/name/kind/target_team/range/power/cooldown）
## 解析为 id -> 定义 字典，供指令菜单 / 目标选择 / 结算 / 预估面板共用
func _load_skills() -> void:
	skill_defs = {}
	if not FileAccess.file_exists(SKILLS_PATH):
		push_error("技能文件不存在: " + SKILLS_PATH)
		return
	var f := FileAccess.open(SKILLS_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_ARRAY:
		push_error("技能 JSON 解析失败: " + SKILLS_PATH)
		return
	for item: Variant in data:
		if typeof(item) == TYPE_DICTIONARY and item.has("id"):
			skill_defs[item["id"]] = item


## 读取职业 JSON（数组格式，每项含 id/name/base/growth/default_skills）
## stat(等级L) = round(base + growth × (L-1))；move/range 的 growth 通常为 0
func _load_classes() -> void:
	class_defs = {}
	if not FileAccess.file_exists(CLASSES_PATH):
		push_warning("职业文件不存在，职业制单位将退回显式数值: " + CLASSES_PATH)
		return
	var f := FileAccess.open(CLASSES_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_ARRAY:
		push_error("职业 JSON 解析失败: " + CLASSES_PATH)
		return
	for item: Variant in data:
		if typeof(item) == TYPE_DICTIONARY and item.has("id"):
			class_defs[item["id"]] = item


## 读取 AI 性格目录（阶段 6，对象格式：{ 性格id: {权重键: 数值, ...} }）
## 缺文件/解析失败只 push_warning：ai_controller 的 w() 回退阶段 2 硬编码值，行为不变
func _load_ai_profiles() -> void:
	ai_profiles = {}
	if not FileAccess.file_exists(AI_PROFILES_PATH):
		push_warning("AI 性格文件不存在，评分回退阶段 2 默认值: " + AI_PROFILES_PATH)
		return
	var f := FileAccess.open(AI_PROFILES_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("AI 性格 JSON 解析失败: " + AI_PROFILES_PATH)
		return
	for pid: Variant in data:
		if typeof(data[pid]) == TYPE_DICTIONARY:
			ai_profiles[str(pid)] = data[pid]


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
func _set_state(s: State) -> void:
	if state == State.TARGETING and s != State.TARGETING:
		_hide_battle_forecast()
	if s != State.COMMAND:
		_hide_command_menu()
	state = s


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


## 右键取消：按当前状态分派
func _on_right_click() -> void:
	if busy:
		return  # 移动/撤销补间或敌人回合进行中，不响应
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
				_switch_menu_content("skill")
				_set_state(State.COMMAND)
				_show_command_menu()


func _handle_left_click() -> void:
	if game_manager.game_over or busy:
		return
	if game_manager == null or game_manager.current != GameManager.Turn.PLAYER:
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
				# 已行动单位或敌人：仅查看信息（白框转移到该单位）
				_view_unit_info(target)
		State.SELECTED:
			if target == selected:
				# 点自己所在格 = 原地待命，直接弹指令菜单（不播放移动）
				_start_move(selected, cell)
			elif target != null and target.team == TEAM_PLAYER and not target.moved:
				# 改选另一个未行动的己方单位
				_select_unit(target)
			elif target != null:
				# 已行动单位或敌人：仅查看信息（白框转移到该单位），保持当前选中
				_view_unit_info(target)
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
				_view_unit_info(target)


func _select_unit(u: Unit) -> void:
	_deselect()
	selected = u
	u.set_selected(true)
	_view_unit_info(u)  # 白框跟随信息面板转移（选中单位的白框由黄框优先级压制）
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
	_update_info_panel(selected)
	_switch_menu_content("command")
	_set_state(State.COMMAND)
	_show_command_menu()


## 撤销本次移动（原型阶段的友好设计，火纹正式规则无撤销；正式版可移除）
## 把单位 Tween 回移动前的格子，占位/寻路依赖的 position 完全还原，重新显示移动范围
func _undo_move() -> void:
	if selected == null or not is_instance_valid(selected):
		_reset_interaction()
		return
	_hide_command_menu()  # 撤销滑动期间先收起菜单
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
	_switch_menu_content("skill")
	_show_command_menu()


## 技能子菜单：返回按钮 -> 回到 攻击/技能/待机 主菜单
func _on_skill_menu_back() -> void:
	if state != State.COMMAND or selected == null:
		return
	board.clear_highlights()
	aoe_landing = {}
	active_skill = {}
	targeting_mode = "attack"
	_switch_menu_content("command")
	_show_command_menu()


## 切换指令菜单内容（薄包装）：command = 攻击/技能/待机；skill = 每个技能一个按钮 + 底部"返回"
## 技能按钮按冷却与 MP 状态置灰，本体在 ui/hud.gd
func _switch_menu_content(mode: String) -> void:
	hud.switch_menu_content(mode)


## 技能子菜单：点某个技能 -> 按 kind 进入对应目标选择
func _on_skill_picked(def: Dictionary) -> void:
	if state != State.COMMAND or selected == null:
		return
	_start_skill_targeting(def)


## 进入技能目标选择（两段式）：先铺射程范围底色，合法目标格再叠目标色，全部进入 TARGETING
## damage：范围底色 + 射程内敌人叠红；heal：范围底色 + 未满血友方（含自己）叠绿
## aoe：维持现状——合法落点即范围（绿高亮），悬停落点十字红预览，不另铺范围底色（视觉更干净）
func _start_skill_targeting(def: Dictionary) -> void:
	if selected == null or not is_instance_valid(selected):
		return
	active_skill = def
	targeting_mode = "attack"
	var kind: String = def.get("kind", "")
	var rng: int = int(def.get("range", 1))
	targeting_range = rng
	board.clear_highlights()
	if kind == "damage":
		targeting_mode = "skill_dmg"
		attackable = targeting.skill_targets_in_range(selected, TEAM_ENEMY, rng)
		_targeting_range_cells = targeting.range_cells_for_targets(rng, [selected])
		board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
		board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	elif kind == "heal":
		targeting_mode = "skill_heal"
		attackable = targeting.heal_targets_in_range(selected, rng)
		board.highlight_cells(targeting.range_cells_for_targets(rng, [selected]), GridBoard.HL_RANGE_HEAL)
		board.highlight_cells(attackable.keys(), GridBoard.HL_HEAL)
	elif kind == "aoe":
		var center_mode := str(def.get("center", "cell"))
		if center_mode == "self":
			# 自身中心：无需选格，进 TARGETING 即铺"footprint 各格十字并集"面积预览 + 命中预估；左键任意处确认
			targeting_mode = "skill_aoe_self"
			var own := board.world_to_grid(selected.position)
			board.highlight_cells(targeting.aoe_area_cells(selected, def, own).keys(), GridBoard.HL_ATTACK)
			_update_aoe_forecast(own)
			_show_battle_forecast()
		elif center_mode == "unit":
			# 单位中心（逐格射程判定）：敌方单位每个 footprint 格单独判"施法者边缘距离→该格 ≤ 射程"，
			# 只有射程内的格子可点（大单位可能只有边缘格可点）；十字中心 = 实际点击的那格，不再是目标锚点
			targeting_mode = "skill_aoe_unit"
			attackable = targeting.aoe_unit_targets_in_range(selected, rng)
			_targeting_range_cells = targeting.range_cells_for_targets(rng, [selected])
			board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
			board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		else:
			# 落点中心：维持现有流程——合法落点即范围（绿高亮），悬停落点十字红预览
			targeting_mode = "skill_aoe"
			aoe_landing = targeting.aoe_landing_cells(board.world_to_grid(selected.position), rng, selected.size)
			board.highlight_cells(aoe_landing.keys(), GridBoard.HL_HEAL)
	# 任意 TARGETING 统一铺"射程外敌人占格"暗红棕弱高亮（含 self 模式；与可点集天然互斥，见 _weak_target_cells）
	_targeting_weak_cells = targeting.weak_target_cells(selected, active_skill, attackable, aoe_landing)
	board.highlight_cells(_targeting_weak_cells, GridBoard.HL_ENEMY_WEAK)
	_hide_command_menu()
	_set_state(State.TARGETING)


## 技能结算：按 kind 分三种演出节奏，全程 busy=true 冻结输入（无重入，fire-and-forget 调用即可）
## damage：与 _do_attack 同节奏（正手 → 0.5s → 反击判定 → 0.4s），反击规则完全不变——
##   远程技能打近战敌人时敌人够不着 = 无反击，这正是射程策略的价值
## heal：绿字飘字 + 0.5s；aoe：十字内每个敌人依次掉血飘字（0.25s 间隔）再停 0.3s，两者均不触发反击
func _cast_skill(caster: Unit, def: Dictionary, target: Variant) -> void:
	var kind: String = def.get("kind", "")
	var sid: String = str(def.get("id", ""))
	# aoe 射程防御校验：self 中心恒成立；cell 落点与 unit 点击格按"格到施法者 footprint 最近边缘距离"
	# 校验（与逐格可点判定同口径）；AI 的 unit 模式传目标单位，按 footprint 边缘距离（Rules.unit_distance，
	# 与 AI 走位判定同口径）。若因敌方寻路失败等边界落在射程外，直接放弃施法——不扣 MP、不进冷却、不卡 busy
	if kind == "aoe":
		if str(def.get("center", "cell")) == "unit" and target is Unit:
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
	# 施法时面向目标：单体 = 目标单位格；aoe = 中心格（self 中心与自身同格，face_toward 零差值不转向）
	if kind == "aoe":
		caster.face_toward(targeting.aoe_center_cell(caster, def, target))
	else:
		caster.face_toward(board.world_to_grid((target as Unit).position))
	if kind == "damage":
		var dmg_target: Unit = target
		var dmg := resolver.calc_skill_damage(caster, dmg_target, def)
		# 正手独立掷命中/暴击；未命中无伤害且不触发反击（行动与 MP/冷却照常完毕）
		var hit := resolver.strike(caster, dmg_target, dmg, false)
		await get_tree().create_timer(0.5).timeout
		# 反击判定与普攻共用 _calc_counter，规则不变
		if hit and is_instance_valid(dmg_target) and is_instance_valid(caster):
			var cdmg := resolver.calc_counter(dmg_target, caster)
			if cdmg >= 0:
				resolver.strike(dmg_target, caster, cdmg, true)
				await get_tree().create_timer(0.4).timeout
		_remove_dead([dmg_target, caster])
	elif kind == "heal":
		var heal_target: Unit = target
		var power: int = int(def.get("power", 0))
		var before_hp: int = heal_target.hp
		heal_target.heal(power)
		# 飘字显示实际恢复量（满血目标为 +0，与预估面板一致）
		vfx.spawn_heal_text(heal_target.position, heal_target.hp - before_hp)
		_refresh_panel_if_showing(heal_target)
		await get_tree().create_timer(0.5).timeout
		# 注意：满血目标恢复 0，MP 与冷却照扣——这是允许的行为（点选即承诺施法）
	elif kind == "aoe":
		# 中心格按技能 center 字段解析（射程校验/面向用）；命中面积统一走 _aoe_area_cells 并集口径
		var center := targeting.aoe_center_cell(caster, def, target)
		# 命中方 = 施法者的敌方（玩家施法打敌人，敌人施法打玩家）；aoe 不伤友军
		var foe_team := TEAM_ENEMY if caster.team == TEAM_PLAYER else TEAM_PLAYER
		var victims := targeting.aoe_victims(caster, def, center, foe_team)
		# 每个敌人独立掷命中/暴击，未命中的个体不掉血
		for u: Unit in victims:
			var dmg := resolver.calc_skill_damage(caster, u, def)
			resolver.strike(caster, u, dmg, false)
			await get_tree().create_timer(0.25).timeout
		await get_tree().create_timer(0.3).timeout
		# 阵亡统一移除（aoe 不触发反击）
		_remove_dead(targeting.aoe_victims(caster, def, center, foe_team))
	# 冷却从释放当回合开始计
	if is_instance_valid(caster):
		caster.cooldowns[sid] = int(def.get("cooldown", 1))
	_finish_action(caster)


## 阵亡清理：列表中 hp<=0 的单位延迟移除，移除前刷新面板（显示 HP 0）
func _remove_dead(list: Array) -> void:
	for u: Unit in list:
		if is_instance_valid(u) and u.hp <= 0:
			_refresh_panel_if_showing(u)
			units.erase(u)
			u.queue_free()


## 行动完毕收尾（普攻与技能共用，避免两处漂移）：
## moved=true + 置灰 → 清 attackable/aoe_landing → 清高亮 → 回 IDLE → 复位 busy → 胜负判定
func _finish_action(u: Unit) -> void:
	if is_instance_valid(u):
		u.moved = true
		u.refresh_tint()
		_refresh_panel_if_showing(u)  # 面板状态更新为"已行动"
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
	_update_info_panel(selected)
	_reset_interaction()


## 弹出指令菜单（薄包装）：跟随单位屏幕坐标与窗口钳制本体在 ui/hud.gd
func _show_command_menu() -> void:
	hud.show_command_menu()


func _hide_command_menu() -> void:
	hud.hide_command_menu()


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
			_update_aoe_forecast(cell)
			_show_battle_forecast()
		else:
			_hide_battle_forecast()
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
			_update_aoe_forecast(cell)
			_show_battle_forecast()
		else:
			_hide_battle_forecast()
		return
	# 单位目标模式：恢复卡片显示，隐藏 aoe 补充行
	forecast.show_cards()
	var skill_arg: Dictionary = {} if targeting_mode == "attack" else active_skill
	if attackable.has(cell):
		_update_battle_forecast(selected, attackable[cell], skill_arg)
		_show_battle_forecast()
	else:
		_hide_battle_forecast()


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


## 技能标题：技能名 + MP 消耗标注（预估面板中栏用），如 "火球术 · MP3"
func _skill_title(def: Dictionary) -> String:
	return "%s · MP%d" % [str(def.get("name", "")), int(def.get("mp_cost", 0))]


## 被动效果摘要：从 effects 数组自动生成内联文本（属性面板"被动"行用）
## stat_boost -> 攻/防/技/速+N（stat 中文映射）；mp_regen -> 回蓝+N
## 多个 effect 顿号相连；未知 kind 显示 "?"（防御性处理，不崩溃不空白）
func _skill_effect_summary(sdef: Dictionary) -> String:
	var stat_cn := {"atk": "攻", "def": "防", "skill": "技", "speed": "速"}
	var parts: Array[String] = []
	for eff: Variant in sdef.get("effects", []):
		if typeof(eff) != TYPE_DICTIONARY:
			continue
		match str(eff.get("kind", "")):
			"stat_boost":
				var cn: String = stat_cn.get(str(eff.get("stat", "")), "?")
				parts.append("%s+%d" % [cn, int(eff.get("value", 0))])
			"mp_regen":
				parts.append("回蓝+%d" % int(eff.get("value", 0)))
			_:
				parts.append("?")
	return "、".join(parts)


## aoe 命中预览：隐藏左右卡，中栏显示技能名与命中统计（X 取命中敌人中的最大伤害）
## 命中集合与结算完全同函数（_aoe_victims），预览即结算
## aoe 命中预览（薄包装）：本体在 ui/forecast_panel.gd——命中集合与结算完全同函数，预览即结算
func _update_aoe_forecast(cell: Vector2i) -> void:
	if selected == null:
		return
	forecast.update_aoe_forecast(cell, selected, active_skill)


func _show_battle_forecast() -> void:
	forecast.show()


func _hide_battle_forecast() -> void:
	forecast.hide()


## 战斗预估（薄包装）：更新三栏内容，本体在 ui/forecast_panel.gd
## 伤害与反击判定与结算共用 resolver，保证预览与结算一致
func _update_battle_forecast(attacker: Unit, target: Unit, skill: Dictionary = {}) -> void:
	forecast.update_battle_forecast(attacker, target, skill)


## 查看单位信息（薄包装）：白框归属管理与面板切换本体在 ui/hud.gd
func _view_unit_info(u: Unit) -> void:
	hud.view_unit_info(u)


## 结算伤害（main 侧入口，薄包装）：冻结输入 → 交给 CombatResolver 分步演出（正手→反击→收尾信号）
## 编排本体在 battle/combat_resolver.gd；阵亡清理/面板刷新/行动收尾由信号回调 main 现有函数
func _do_attack(attacker: Unit, target: Unit) -> void:
	busy = true
	await resolver.do_attack(attacker, target)


## 若右侧属性面板正在显示该单位，则刷新其 HP/状态（薄包装）：本体在 ui/hud.gd
func _refresh_panel_if_showing(u: Unit) -> void:
	hud.refresh_panel_if_showing(u)


# ---------------- 敌人回合 AI ----------------

## 结束回合按钮回调：进入敌人回合
func _on_end_turn_pressed() -> void:
	if game_manager.game_over or busy:
		return
	if game_manager == null or game_manager.current != GameManager.Turn.PLAYER:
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
	hud.save_button.disabled = true   # 敌人回合进行中禁止保存（busy 期快照无意义且会打乱 AI 时序）
	hud.load_button.disabled = true   # 敌人回合进行中禁止读档（重载场景会与正在进行的 AI 协程冲突）
	# 敌方回合开始：冷却推进 1 回合（最低 0）+ 按玩家同款公式回蓝（含被动加成）——与玩家回合完全对称
	for e in units:
		if is_instance_valid(e) and e.team == TEAM_ENEMY:
			for sid: Variant in e.cooldowns:
				e.cooldowns[sid] = maxi(0, int(e.cooldowns[sid]) - 1)
			if e.max_mp > 0:
				e.restore_mp(ai.mp_regen_amount(e))
	await ai.run_enemy_turn()
	if game_manager.game_over:
		return
	# 敌人回合结束：回到玩家回合并重置行动标记
	game_manager.start_player_turn()
	game_manager.advance_turn()  # 一个完整敌我轮次结束，回合计数 +1
	_refresh_turn_label()
	hud.end_turn_button.disabled = false
	hud.save_button.disabled = false
	hud.load_button.disabled = false
	for u in units:
		if is_instance_valid(u) and u.team == TEAM_PLAYER:
			u.moved = false
			u.refresh_tint()
			# 玩家回合开始：所有技能冷却推进 1 回合（最低为 0）
			for sid: Variant in u.cooldowns:
				u.cooldowns[sid] = maxi(0, int(u.cooldowns[sid]) - 1)
			# 法力回复：回合切换处统一回蓝（非单位行动时），封顶 max_mp；max_mp=0 的单位无蓝条跳过
			if u.max_mp > 0:
				u.restore_mp(ai.mp_regen_amount(u))
			_refresh_panel_if_showing(u)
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
	hud.save_button.disabled = true   # 终局后禁止保存（战斗已结束，快照无意义）
	hud.load_button.disabled = false  # 终局后允许读档重开（从存档恢复）
	if winner == TEAM_PLAYER:
		saver.record_progress()  # 通关标记写回存档 progress.cleared_levels（玩家胜利才记录）
		# 战役推进（阶段 5a）：延时后重载场景，新实例的选关逻辑自动选中下一未通关关；
		# 已是最后一关则回第一关并提示"已全部通关"（_pick_level_path 兜底）
		hud.message_label.text = text + "\n即将进入下一关…"
		await get_tree().create_timer(2.0).timeout
		if is_inside_tree():
			get_tree().reload_current_scene()


func _on_game_over(_winner: String) -> void:
	# 状态机终局信号：此处冻结操作即可，文字在 _finish_game 中显示
	busy = false


## 屏幕中央显示错误信息（薄包装）：本体在 ui/hud.gd
func _show_error(text: String) -> void:
	hud.show_error(text)


## 更新右侧角色信息面板（薄包装）：本体在 ui/hud.gd——每次调用全量重建可变内容，无缓存无累加
func _update_info_panel(u: Unit) -> void:
	hud.update_info_panel(u)


## UI 装配薄包装（Step 2.6 后半迁出）：HUD 本体在 ui/hud.gd，预估面板在 ui/forecast_panel.gd
func _setup_ui() -> void:
	hud.build()
	forecast.build(hud.ui_layer)
