extends Node2D
class_name Main
## 主控脚本：加载关卡 JSON、构建棋盘与单位、处理玩家交互、驱动敌人回合 AI

const LEVEL_PATH := "res://levels/level_01.json"
const SKILLS_PATH := "res://data/skills.json"
const TEAM_PLAYER := "player"
const TEAM_ENEMY := "enemy"
# 信息面板迷你条宽度（HP/MP 共用；面板内宽 216，条 110 + 数字"12/12 · 回合+2"约 91px = 207 不溢出）
const INFO_BAR_W := 110
# 命中/暴击公式（Stage 2.2 数值框架，单位均为 %）：
# 命中率 = clamp(HIT_BASE + (攻方技 - 守方速) × HIT_PER_DIFF, HIT_MIN, 100)
# 2025-XX 体感上调：基准 85→95、系数 4→3、下限 25→30（同技同速=95%，更友好）
const HIT_BASE := 95
const HIT_PER_DIFF := 3
const HIT_MIN := 30
# 暴击率 = clamp(CRIT_BASE + (攻方技 - 守方技) × CRIT_PER_DIFF, 0, CRIT_MAX)
const CRIT_BASE := 5
const CRIT_PER_DIFF := 2
const CRIT_MAX := 50
# 暴击伤害 = floor(伤害 × CRIT_MUL)，且至少比原伤害多 1（保底 +1，暴击永不白暴）
const CRIT_MUL := 1.6
# MP 回复已改为公式函数 _mp_regen_amount()（上限的 10% 缓慢恢复 + 被动加成），不再用固定常量
const CLASSES_PATH := "res://data/classes.json"
# 存档路径（Stage 2.4）：user:// 是 Godot 用户数据目录，
# Windows 下解析到 %APPDATA%\Godot\app_userdata\<项目名>\savegame.json（项目名以 project.godot 的 config/name 为准）
const SAVE_PATH := "user://savegame.json"
const SAVE_VERSION := 1  # 存档结构版本号，读档时校验，不匹配则拒绝读取

var board: GridBoard
var units: Array[Unit] = []
var game_manager: GameManager

var selected: Unit = null        # 当前选中的己方单位
var reachable: Dictionary = {}   # 可移动格集合 Vector2i -> true
var attackable: Dictionary = {}  # 可攻击目标 Vector2i -> Unit（技能目标选择时复用）

# 技能系统（data/skills.json 驱动，Stage 2.1）
var skill_defs: Dictionary = {}    # 技能 id -> 定义字典
# 职业系统（data/classes.json，Stage 2.2）：id -> 职业定义（base/growth/default_skills）
var class_defs: Dictionary = {}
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
var game_over := false
var turn_no := 1       # 回合计数：敌人回合结束时 +1（一个完整敌我轮次 = 1 回合）
var winner := ""       # 终局获胜方 team 名（"" = 未分胜负），存档与进度记录用
var level_name := ""   # 当前关卡名（存档 battle 段用，读档时从存档还原）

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

# 简易 UI
const HINT_BASE := "左键：选择/移动/攻击 · 右键：取消 · 中键或空格+左键拖拽：平移 · 滚轮：缩放"
var ui_layer: CanvasLayer
var turn_label: Label
var hint_label: Label
var message_label: Label
var end_turn_button: Button
var save_button: Button    # 保存当前战斗快照（Stage 2.4）
var load_button: Button    # 从存档重开（pending_load + reload_current_scene）
var _hint_extra := ""      # 顶部提示追加段：已保存时间 / 本关已通关标记 / 读档失败提示

# 右侧角色信息面板（紧凑卡片式；容器构建于 _setup_ui，内容填充于 _update_info_panel）
var info_panel: PanelContainer
var info_rows: Array[Control] = []  # 卡片内容行（选中单位后统一显示，空提示隐藏）
var info_name: Label              # 名称（队伍色 18px，扩展占位）
var info_level: Label             # Lv.x（灰 14px）
var info_class: Label             # 职业 · 队伍（灰 14px）
var info_hp_fill: ColorRect       # HP 迷你条填充（绿）
var info_hp_text: Label           # HP 数字（贴条右端）
var info_mp_fill: ColorRect       # MP 迷你条填充（蓝）
var info_mp_text: Label           # MP 数字 + 回蓝提示
var info_stats1: Label            # 属性第一行：攻 / 防 / 技
var info_stats2: Label            # 属性第二行：速 / 移动 / 射程
var info_active_vbox: VBoxContainer  # 主动技能行容器（每主动一行，行 tooltip = desc）
var info_passive_label: Label     # 被动行前缀（"被动" / "被动　无"）
var info_chip_box: HBoxContainer  # 被动芯片盒（每被动一个独立 tooltip 芯片）
var info_status: Label            # 状态：已行动（橙色，仅己方已行动显示）
var info_empty: Label             # 未选中提示
var info_unit: Unit = null      # 面板当前显示的单位

# 敌方回合集火目标（Stage 2.3 评分制 AI）：回合开始选定、回合结束清空；
# 全场敌人共享同一集火对象——简化集火（不做仇恨/换目标的复杂状态机）
var enemy_focus: Unit = null

# 天地劫式战斗预估面板（顶部居中三栏：攻击方 | 伤害结算 | 受击方）
# 整体 mouse_filter=IGNORE，只读不写，不拦截棋盘点击
var forecast_panel: PanelContainer
var fc_atk_card: Dictionary = {}    # 左卡部件（panel/style/name/stats/hp_text/bar/remain/dmg_seg/badge）
var fc_def_card: Dictionary = {}    # 右卡部件
var fc_vs: Label                     # 中栏：VS 标志（仅表达双方交战，不承担伤害数字）
var fc_info: Label                   # 中栏第二行：技能名 / aoe 命中预览等补充文字
var fc_hit: Label                    # 中栏第三行：命中率 %（灰白，heal 隐藏）
var fc_crit: Label                   # 中栏第四行：暴击率 %（橙色，heal 隐藏）

# COMMAND 状态的指令菜单（攻击 / 技能 / 待机；技能子菜单含各技能按钮与"返回"）
# command_panel 不变，内部 command_vbox 按 command / skill 两种模式切换内容
var command_panel: PanelContainer
var command_vbox: VBoxContainer
var attack_button: Button
var skill_button: Button
var wait_button: Button
var back_button: Button              # 技能子菜单底部"返回"


func _ready() -> void:
	_setup_camera()
	_setup_ui()
	_load_skills()
	_load_classes()
	# 读档分派（Stage 2.4）：读取按钮先置 Main.pending_load 再 reload_current_scene，
	# 新实例在这里检测到标志后改从存档构建；读档失败（无文件/版本不符/解析失败）回退正常开局
	var data: Dictionary = {}
	var from_save := false
	if Main.pending_load:
		data = _load_battle_from_save()
		from_save = not data.is_empty()
		if not from_save:
			_hint_extra = " · 存档读取失败，已重新开局"
			_compose_hint()
	if not from_save:
		data = _load_level()
	if data.is_empty():
		return
	if from_save:
		# 直建分支标记：_build_world 见标记后逐字段还原单位，不重算职业公式与被动
		data["_from_save"] = true
		level_name = str(data.get("level_name", LEVEL_PATH))
	else:
		level_name = str(data.get("name", LEVEL_PATH))
	_build_world(data)
	game_manager = GameManager.new()
	add_child(game_manager)
	game_manager.game_over.connect(_on_game_over)
	Main.pending_load = false  # 读档标志使命完成，复位防止后续重进场景误读档
	if from_save:
		_restore_battle_state(data)
	else:
		_refresh_turn_label()
		# 通关标记：progress 已含本关则追加"本关已通关"提示（只读，不写入）
		if _read_progress().get("cleared_levels", []).has(LEVEL_PATH):
			_hint_extra += " · 本关已通关✓"
			_compose_hint()


# ---------------- 场景构建 ----------------

func _build_world(data: Dictionary) -> void:
	board = GridBoard.new()
	board.setup(data)
	add_child(board)
	for udata in data.get("units", []):
		var cell := Vector2i(int(udata.get("x", -1)), int(udata.get("y", -1)))
		# 出生校验（Stage 2.6）：整 footprint 必须界内 + 全格可通过 + 不与已建单位重叠，违例跳过
		var usz := clampi(int(udata.get("size", 1)), 1, 3)
		if not _birth_valid(cell, usz):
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
			u.sprite_id = str(udata.get("sprite_id", ""))  # 贴图基名一并存档还原（读档后朝向贴图不丢）
			u.size = clampi(int(udata.get("size", 1)), 1, 3)  # 体型缺省 1（旧档向后兼容）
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
	if not FileAccess.file_exists(LEVEL_PATH):
		push_error("关卡文件不存在: " + LEVEL_PATH)
		_show_error("关卡文件不存在:\n" + LEVEL_PATH)
		return {}
	var f := FileAccess.open(LEVEL_PATH, FileAccess.READ)
	var text := f.get_as_text()
	var data = JSON.parse_string(text)
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_error("关卡 JSON 解析失败: " + LEVEL_PATH)
		_show_error("关卡 JSON 解析失败，\n请检查 levels/level_01.json 格式")
		return {}
	return data


# ---------------- 存档系统（Stage 2.4） ----------------
# 存档为完全自包含的单文件 JSON：version + saved_at + battle 段 + progress 段。
# battle 段 = 棋盘快照（grid/terrains/level_name/level_path）+ 回合状态 + 全部存活单位最终结算值，
# 读档直建单位、不再重算职业公式与被动，保证存读严格一致；
# progress 段 = 通关标记（玩家胜利时去重写入）。
# user:// 在 Windows 下解析到 %APPDATA%\Godot\app_userdata\<项目名>\savegame.json。

## 顶部提示统一出口：基础操作提示 + 追加段（已保存时间 / 通关标记 / 读档失败提示）
func _compose_hint() -> void:
	hint_label.text = HINT_BASE + _hint_extra


## 回合指示统一出口："当前回合：玩家/敌人 · 第N回合"
func _refresh_turn_label() -> void:
	var who := "玩家"
	if game_manager != null and game_manager.current == GameManager.Turn.ENEMY:
		who = "敌人"
	turn_label.text = "当前回合：%s · 第%d回合" % [who, turn_no]


## 序列化当前战斗状态并写入存档；成功后在顶部提示追加"已保存 HH:MM:SS"
## 仅在玩家回合可操作时可达（保存按钮在 busy / game_over 时禁用）
func _save_game() -> void:
	# 地形序列化走 board.serialize_terrains（Stage 2.6）：union terrains + heights，h>1 输出 "type#h"
	var terrains_serial: Dictionary = board.serialize_terrains()
	var unit_arr: Array = []
	for u: Unit in units:
		if not is_instance_valid(u):
			continue
		var cell := board.world_to_grid(u.position)
		unit_arr.append({
			"team": u.team,
			"name": u.unit_name,
			"class": u.cls_name,
			"sprite_id": u.sprite_id,
			"size": u.size,
			"level": u.level,
			"x": cell.x,
			"y": cell.y,
			"hp": u.hp,
			"max_hp": u.max_hp,
			"mp": u.mp,
			"max_mp": u.max_mp,
			"atk": u.atk,
			"def": u.def,
			"move": u.move,
			"range": u.range,
			"skill": u.skill,
			"speed": u.speed,
			"skills": u.skills.duplicate(),
			"cooldowns": u.cooldowns.duplicate(),
			"moved": u.moved,
			"mp_regen_bonus": u.mp_regen_bonus,
		})
	var cur := "player"
	if game_manager != null:
		if game_manager.current == GameManager.Turn.ENEMY:
			cur = "enemy"
		elif game_manager.current == GameManager.Turn.OVER:
			cur = "over"
	var battle := {
		"grid_width": board.grid_width,
		"grid_height": board.grid_height,
		"cell_size": board.cell_size,
		"terrains": terrains_serial,
		"level_name": level_name,
		"level_path": LEVEL_PATH,
		"turn_no": turn_no,
		"current_turn": cur,
		"game_over": game_over,
		"winner": winner,
		"units": unit_arr,
	}
	var save := {
		"version": SAVE_VERSION,
		"saved_at": Time.get_datetime_string_from_system(),
		"battle": battle,
		"progress": _read_progress(),
	}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_error("存档写入失败: " + SAVE_PATH)
		_hint_extra = " · 存档写入失败"
		_compose_hint()
		return
	f.store_string(JSON.stringify(save, "  "))
	f.close()
	_hint_extra = " · 已保存 " + save["saved_at"].substr(11, 8)
	_compose_hint()


## 保存按钮：busy（移动补间/敌人回合）或 game_over 时禁用，由按钮 disabled 保证，这里再兜底
func _on_save_pressed() -> void:
	if busy or game_over:
		return
	_save_game()


## 读取按钮：无档给提示；有档则置读档标志并重载当前场景，新实例在 _ready 里走读档构建
func _on_load_pressed() -> void:
	if busy:
		return
	if not FileAccess.file_exists(SAVE_PATH):
		_hint_extra = " · 没有存档"
		_compose_hint()
		return
	Main.pending_load = true
	get_tree().reload_current_scene()


## 从存档读取 battle 段；无文件 / 版本不符 / 解析失败返回 {}（调用方回退正常开局）
func _load_battle_from_save() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return {}
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("存档解析失败: " + SAVE_PATH)
		return {}
	if int(data.get("version", 0)) != SAVE_VERSION:
		push_warning("存档版本不符（%s ≠ %d），无法读取" % [str(data.get("version")), SAVE_VERSION])
		return {}
	var battle: Dictionary = data.get("battle", {})
	if battle.is_empty():
		push_warning("存档缺少 battle 段: " + SAVE_PATH)
		return {}
	return battle


## 读取 progress 段；无档 / 无 progress 段 / 解析失败一律返回空通关列表（开局与保存共用）
func _read_progress() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return {"cleared_levels": []}
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return {"cleared_levels": []}
	var prog: Dictionary = data.get("progress", {})
	var out: Array = []
	for p: Variant in prog.get("cleared_levels", []):
		var path := str(p)
		if not out.has(path):
			out.append(path)  # 去重，防止重复通关写进重复项
	return {"cleared_levels": out}


## 玩家胜利时把当前关卡写入 progress.cleared_levels（去重保留其余已通关关卡）；
## 无存档文件时新建一个只含 progress 的档（无 battle 段，不可读档，仅作通关标记保存）
func _record_progress() -> void:
	var levels: Array = _read_progress()["cleared_levels"]
	if not levels.has(LEVEL_PATH):
		levels.append(LEVEL_PATH)
	var save: Dictionary = {}
	if FileAccess.file_exists(SAVE_PATH):
		var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
		var data = JSON.parse_string(f.get_as_text())
		if data != null and typeof(data) == TYPE_DICTIONARY:
			save = data  # 保留已有 battle 段（终局前若保存过战斗，进度与战斗共存）
	save["version"] = SAVE_VERSION
	save["progress"] = {"cleared_levels": levels}
	var f2 := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f2 == null:
		push_error("进度写入失败: " + SAVE_PATH)
		return
	f2.store_string(JSON.stringify(save, "  "))
	f2.close()


## 读档后的回合/终局状态恢复：回合计数、回合归属、终局画面；交互清零（_reset_interaction + busy=false）
func _restore_battle_state(data: Dictionary) -> void:
	turn_no = int(data.get("turn_no", 1))
	game_over = bool(data.get("game_over", false))
	winner = str(data.get("winner", ""))
	_refresh_turn_label()
	if game_over:
		# 终局存档：直接复现终局画面与冻结态（终局时保存按钮已禁用，此分支仅供调试直存）
		message_label.text = "玩家胜利！" if winner == TEAM_PLAYER else "敌人胜利！"
		message_label.visible = true
		end_turn_button.disabled = true
		save_button.disabled = true
		game_manager.finish(winner)
		return
	# current_turn 照字段恢复（UI 在敌人回合 busy 时禁保存，正常存档恒为 "player"）；
	# 敌人回合存档恢复意义有限：状态机照置 ENEMY，但 AI 不会重跑，详见手册已知限制
	var cur := str(data.get("current_turn", "player"))
	if cur == "enemy":
		game_manager.start_enemy_turn()
	else:
		game_manager.start_player_turn()
	_reset_interaction()
	busy = false
	# 读档单位按存档时的行动标记恢复可操作状态，按钮可用性随状态机
	end_turn_button.disabled = game_manager.current != GameManager.Turn.PLAYER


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
	if game_over or busy:
		return
	if game_manager == null or game_manager.current != GameManager.Turn.PLAYER:
		return
	var cell := board.world_to_grid(get_global_mouse_position())
	if not board.is_in_bounds(cell):
		# 点在棋盘外等同点空白：按状态取消
		_on_right_click()
		return
	var target := _unit_at(cell)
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
			elif targeting_mode != "skill_aoe" and _cell_unit_distance(cell, selected) <= targeting_range:
				# 射程内但不是合法目标（空格 / 满血友军 / 错阵营单位等；aoe_unit 逐格判定下
				# 射程内敌人格必已可点，不会走到这里）：飘字反馈，保持 TARGETING
				_spawn_invalid_text(board.grid_to_world(cell))
			elif target != null and target.team == TEAM_PLAYER and not target.moved:
				# 射程外改选其他未行动单位
				_select_unit(target)
				_set_state(State.SELECTED)
			elif targeting_mode != "skill_aoe":
				# 射程外点击（敌人/空地，含 aoe_unit 的射程外敌人格）：无效目标飘字反馈，
				# 保持 TARGETING，右键才是退出
				_spawn_invalid_text(board.grid_to_world(cell))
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
		reach = board.get_reachable(board.world_to_grid(u.position), u.move, u.size, _path_blocked(u), _land_blocked(u))
	reachable = reach
	attackable = _compute_attackable(u, reach)
	_last_preview_cell = Vector2i(-1, -1)  # 换选中单位后强制重绘路径预览
	# 蓝区铺"可达锚点的 footprint 并集"（大单位显示与实体一致；1×1 时并集==锚点集，行为等价）
	board.highlight_cells(_move_display_cells(reach, u), GridBoard.HL_MOVE)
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
	var path := board.find_path(board.world_to_grid(u.position), dest, u.size, _path_blocked(u))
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
	attackable = _compute_attackable(selected, {})
	skill_button.disabled = selected.skills.is_empty()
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
	var path := board.find_path(board.world_to_grid(selected.position), move_from_cell, selected.size, _path_blocked(selected))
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
	_targeting_range_cells = _range_cells_for_targets(selected.range, [selected])
	board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	# 射程外敌人占格：暗红棕弱高亮，与可点红/橙射程区区分（语义与时机见 _weak_target_cells）
	_targeting_weak_cells = _weak_target_cells(selected)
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


## 切换指令菜单内容：command = 攻击/技能/待机；skill = 每个技能一个按钮 + 底部"返回"
## 技能按钮按冷却与目标可用性置灰：冷却中显示"冷却N"并禁用；无合法目标也禁用
func _switch_menu_content(mode: String) -> void:
	if command_vbox == null:
		return
	# 清空旧内容：四个常驻按钮仅移除不释放，动态技能按钮释放防泄漏
	for child: Node in command_vbox.get_children():
		command_vbox.remove_child(child)
		if child != attack_button and child != skill_button and child != wait_button and child != back_button:
			child.queue_free()
	if mode == "command":
		command_vbox.add_child(attack_button)
		command_vbox.add_child(skill_button)
		command_vbox.add_child(wait_button)
		return
	# skill 子菜单：按 skill_defs 取名，冷却/MP 状态实时显示，tooltip 展示技能说明
	if selected != null and is_instance_valid(selected):
		for sid: Variant in selected.skills:
			if not skill_defs.has(sid):
				continue
			var def: Dictionary = skill_defs[sid]
			# 被动技能不进子菜单：常驻生效无按钮，展示在属性面板"被动"行
			if str(def.get("type", "active")) == "passive":
				continue
			var cd: int = int(selected.cooldowns.get(sid, 0))
			var cost: int = int(def.get("mp_cost", 0))
			var b := Button.new()
			b.add_theme_font_size_override("font_size", 16)
			# tooltip：悬停显示技能说明（用户查看技能信息的入口）
			b.tooltip_text = str(def.get("desc", ""))
			# 三态：冷却中 > MP不足 > 可使用；前两种 disabled（Godot 禁用按钮自动灰字）
			# 两段式交互：不再因"无合法目标"禁用——进 TARGETING 后点错给"无效目标"反馈
			if cd > 0:
				b.text = "%s　MP%d　冷却%d" % [str(def.get("name", sid)), cost, cd]
				b.disabled = true
			elif selected.mp < cost:
				b.text = "%s　MP%d　MP不足" % [str(def.get("name", sid)), cost]
				b.disabled = true
			else:
				b.text = "%s　MP%d　可使用" % [str(def.get("name", sid)), cost]
				b.disabled = false
			b.pressed.connect(_on_skill_picked.bind(def))
			command_vbox.add_child(b)
	command_vbox.add_child(back_button)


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
		attackable = _skill_targets_in_range(selected, TEAM_ENEMY, rng)
		_targeting_range_cells = _range_cells_for_targets(rng, [selected])
		board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
		board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	elif kind == "heal":
		targeting_mode = "skill_heal"
		attackable = _heal_targets_in_range(selected, rng)
		board.highlight_cells(_range_cells_for_targets(rng, [selected]), GridBoard.HL_RANGE_HEAL)
		board.highlight_cells(attackable.keys(), GridBoard.HL_HEAL)
	elif kind == "aoe":
		var center_mode := str(def.get("center", "cell"))
		if center_mode == "self":
			# 自身中心：无需选格，进 TARGETING 即铺"footprint 各格十字并集"面积预览 + 命中预估；左键任意处确认
			targeting_mode = "skill_aoe_self"
			var own := board.world_to_grid(selected.position)
			board.highlight_cells(_aoe_area_cells(selected, def, own).keys(), GridBoard.HL_ATTACK)
			_update_aoe_forecast(own)
			_show_battle_forecast()
		elif center_mode == "unit":
			# 单位中心（逐格射程判定）：敌方单位每个 footprint 格单独判"施法者边缘距离→该格 ≤ 射程"，
			# 只有射程内的格子可点（大单位可能只有边缘格可点）；十字中心 = 实际点击的那格，不再是目标锚点
			targeting_mode = "skill_aoe_unit"
			attackable = _aoe_unit_targets_in_range(selected, rng)
			_targeting_range_cells = _range_cells_for_targets(rng, [selected])
			board.highlight_cells(_targeting_range_cells, GridBoard.HL_RANGE_ATK)
			board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
		else:
			# 落点中心：维持现有流程——合法落点即范围（绿高亮），悬停落点十字红预览
			targeting_mode = "skill_aoe"
			aoe_landing = _aoe_landing_cells(board.world_to_grid(selected.position), rng, selected.size)
			board.highlight_cells(aoe_landing.keys(), GridBoard.HL_HEAL)
	# 任意 TARGETING 统一铺"射程外敌人占格"暗红棕弱高亮（含 self 模式；与可点集天然互斥，见 _weak_target_cells）
	_targeting_weak_cells = _weak_target_cells(selected)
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
	# 校验（与逐格可点判定同口径）；AI 的 unit 模式传目标单位，按 footprint 边缘距离（_unit_distance，
	# 与 AI 走位判定同口径）。若因敌方寻路失败等边界落在射程外，直接放弃施法——不扣 MP、不进冷却、不卡 busy
	if kind == "aoe":
		if str(def.get("center", "cell")) == "unit" and target is Unit:
			var tu: Unit = target
			if _unit_distance(caster, tu) > int(def.get("range", 1)):
				return
		else:
			var check_center := _aoe_center_cell(caster, def, target)
			if _cell_unit_distance(check_center, caster) > int(def.get("range", 1)):
				return
	# 扣除法力：按钮层已按 MP 禁用，这里是双保险；不足直接放弃施法
	var cost: int = int(def.get("mp_cost", 0))
	if not caster.spend_mp(cost):
		return
	busy = true
	# 施法时面向目标：单体 = 目标单位格；aoe = 中心格（self 中心与自身同格，face_toward 零差值不转向）
	if kind == "aoe":
		caster.face_toward(_aoe_center_cell(caster, def, target))
	else:
		caster.face_toward(board.world_to_grid((target as Unit).position))
	if kind == "damage":
		var dmg_target: Unit = target
		var dmg := _calc_skill_damage(caster, dmg_target, def)
		# 正手独立掷命中/暴击；未命中无伤害且不触发反击（行动与 MP/冷却照常完毕）
		var hit := _strike(caster, dmg_target, dmg, false)
		await get_tree().create_timer(0.5).timeout
		# 反击判定与普攻共用 _calc_counter，规则不变
		if hit and is_instance_valid(dmg_target) and is_instance_valid(caster):
			var cdmg := _calc_counter(dmg_target, caster)
			if cdmg >= 0:
				_strike(dmg_target, caster, cdmg, true)
				await get_tree().create_timer(0.4).timeout
		_remove_dead([dmg_target, caster])
	elif kind == "heal":
		var heal_target: Unit = target
		var power: int = int(def.get("power", 0))
		var before_hp: int = heal_target.hp
		heal_target.heal(power)
		# 飘字显示实际恢复量（满血目标为 +0，与预估面板一致）
		_spawn_heal_text(heal_target.position, heal_target.hp - before_hp)
		_refresh_panel_if_showing(heal_target)
		await get_tree().create_timer(0.5).timeout
		# 注意：满血目标恢复 0，MP 与冷却照扣——这是允许的行为（点选即承诺施法）
	elif kind == "aoe":
		# 中心格按技能 center 字段解析（射程校验/面向用）；命中面积统一走 _aoe_area_cells 并集口径
		var center := _aoe_center_cell(caster, def, target)
		# 命中方 = 施法者的敌方（玩家施法打敌人，敌人施法打玩家）；aoe 不伤友军
		var foe_team := TEAM_ENEMY if caster.team == TEAM_PLAYER else TEAM_PLAYER
		var victims := _aoe_victims(caster, def, center, foe_team)
		# 每个敌人独立掷命中/暴击，未命中的个体不掉血
		for u: Unit in victims:
			var dmg := _calc_skill_damage(caster, u, def)
			_strike(caster, u, dmg, false)
			await get_tree().create_timer(0.25).timeout
		await get_tree().create_timer(0.3).timeout
		# 阵亡统一移除（aoe 不触发反击）
		_remove_dead(_aoe_victims(caster, def, center, foe_team))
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


## 弹出指令菜单：跟随单位屏幕坐标，钳制在窗口内；按钮保持 STOP 以区分菜单点击与棋盘点击
## 高度按按钮数量动态计算（主菜单 3 个按钮，技能菜单 = 技能数 + 返回）
func _show_command_menu() -> void:
	if selected == null or command_panel == null:
		return
	var vp := get_viewport_rect().size
	# 世界坐标 -> 屏幕坐标：以相机为中心做缩放平移
	var screen_pos := (selected.position - camera.position) * camera.zoom + vp / 2.0
	var menu_size := Vector2(120, 34 * command_vbox.get_child_count() + 12)
	var pos := screen_pos + Vector2(28, -menu_size.y / 2.0)  # 默认弹在单位右侧
	pos.x = clampf(pos.x, 4.0, maxf(4.0, vp.x - menu_size.x - 4.0))
	pos.y = clampf(pos.y, 4.0, maxf(4.0, vp.y - menu_size.y - 4.0))
	command_panel.position = pos
	command_panel.visible = true


func _hide_command_menu() -> void:
	if command_panel != null:
		command_panel.visible = false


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
			board.highlight_cells(_aoe_area_cells(selected, active_skill, cell).keys(), GridBoard.HL_AOE)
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
			board.highlight_cells(_aoe_area_cells(selected, active_skill, cell).keys(), GridBoard.HL_AOE)
		board.highlight_cells(aoe_landing.keys(), GridBoard.HL_HEAL)
		if aoe_landing.has(cell):
			_update_aoe_forecast(cell)
			_show_battle_forecast()
		else:
			_hide_battle_forecast()
		return
	# 单位目标模式：恢复卡片显示，隐藏 aoe 补充行
	fc_atk_card["panel"].visible = true
	fc_def_card["panel"].visible = true
	fc_info.visible = false
	var skill_arg: Dictionary = {} if targeting_mode == "attack" else active_skill
	if attackable.has(cell):
		_update_battle_forecast(selected, attackable[cell], skill_arg)
		_show_battle_forecast()
	else:
		_hide_battle_forecast()


## 移动范围蓝区格集合：所有可达锚点的 footprint 并集——蓝区 = "身体任何部分可能占到的格"，
## 大单位（size≥2）显示与实体一致，不再只高亮左上角锚点格；1×1 时并集==锚点集，行为完全等价。
## 分工：蓝区（并集）= 身体活动范围展示；HL_PATH 白点轮廓 = 精确落点（路径格 + 目标锚点 footprint），
## 悬停可达格时才出现。点击判定/寻路仍走锚点（reachable 字典不变，只有"铺哪些蓝格"变）
func _move_display_cells(reach: Dictionary, u: Unit) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var seen := {}
	for a: Vector2i in reach:
		for dy in range(u.size):
			for dx in range(u.size):
				var c := Vector2i(a.x + dx, a.y + dy)
				if not seen.has(c):
					seen[c] = true
					result.append(c)
	return result


## 移动路径预览（Stage 2.6）：SELECTED 悬停可达格时，用 HL_PATH（深色底+白点）铺——
## find_path 现算路径 + 目标 anchor 的 footprint 轮廓（1×1 也生效，轮廓=单格）；
## 离开可达格/取消时清空（恢复可达/可攻击高亮）。变化才重绘（_last_preview_cell 去重），棋盘小不做性能优化
func _update_move_preview(cell: Vector2i) -> void:
	if cell == _last_preview_cell:
		return
	_last_preview_cell = cell
	board.clear_highlights()
	# 蓝区同样铺并集（与 _select_unit 同一口径；点击判定仍用 reachable 锚点）
	board.highlight_cells(_move_display_cells(reachable, selected), GridBoard.HL_MOVE)
	board.highlight_cells(attackable.keys(), GridBoard.HL_ATTACK)
	if not reachable.has(cell):
		return
	var path := board.find_path(board.world_to_grid(selected.position), cell, selected.size, _path_blocked(selected))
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
func _update_aoe_forecast(cell: Vector2i) -> void:
	if forecast_panel == null or selected == null:
		return
	var hits := _aoe_victims(selected, active_skill, cell, TEAM_ENEMY)  # 玩家施法，命中敌方
	var max_dmg := 0
	for u: Unit in hits:
		max_dmg = maxi(max_dmg, _calc_skill_damage(selected, u, active_skill))
	fc_atk_card["panel"].visible = false
	fc_def_card["panel"].visible = false
	fc_vs.text = _skill_title(active_skill)
	fc_info.text = "命中 %d 名敌人\n各受到约 %d 点" % [hits.size(), max_dmg]
	fc_info.visible = true
	# 命中/暴击率以十字范围内第一个敌人为准（不同敌人速/技不同，取代表值）
	if hits.is_empty():
		_hide_hit_crit()
	else:
		_show_hit_crit(selected, hits[0])


func _show_battle_forecast() -> void:
	if forecast_panel != null:
		forecast_panel.visible = true


func _hide_battle_forecast() -> void:
	if forecast_panel != null:
		forecast_panel.visible = false


## 战斗预估：更新三栏内容。左卡=攻击方 attacker，右卡=受击方 target
## 伤害与反击判定与结算共用 _calc_damage / _calc_skill_damage / _calc_counter，保证预览与结算一致
## skill 非空时为技能预估：damage 用技能伤害公式，heal 时右卡显示绿色"恢复 X 点"
func _update_battle_forecast(attacker: Unit, target: Unit, skill: Dictionary = {}) -> void:
	if forecast_panel == null or not is_instance_valid(attacker) or not is_instance_valid(target):
		return
	var skill_kind: String = skill.get("kind", "")
	if skill_kind == "heal":
		fc_vs.text = _skill_title(skill)
		_hide_hit_crit()  # 治疗必中，不显示命中/暴击
		_update_forecast_card(fc_atk_card, attacker, 0, "none")
		var amount: int = mini(int(skill.get("power", 0)), target.max_hp - target.hp)
		_update_forecast_card(fc_def_card, target, amount, "heal")
		return
	# 伤害显示期望值（不乘暴击）——暴击在结算飘字阶段才揭晓，火纹传统
	# 正手：左 -> 右，右卡标注受到的伤害
	var dmg := _calc_damage(attacker, target) if skill.is_empty() else _calc_skill_damage(attacker, target, skill)
	fc_vs.text = "VS" if skill.is_empty() else _skill_title(skill)
	_show_hit_crit(attacker, target)
	_update_forecast_card(fc_def_card, target, dmg, "damage")
	# 反击：右 -> 左，左卡标注受到的反击；无反击时伤害为 0，标签显示灰色"无反击"
	var cdmg := _calc_counter(target, attacker)
	if cdmg >= 0:
		_update_forecast_card(fc_atk_card, attacker, cdmg, "counter")
	else:
		_update_forecast_card(fc_atk_card, attacker, 0, "none")


## 预估面板中栏：显示命中率（灰白）与暴击率（橙色）两行
func _show_hit_crit(attacker: Unit, target: Unit) -> void:
	fc_hit.text = "命中 %d%%" % _hit_rate(attacker, target)
	fc_hit.visible = true
	fc_crit.text = "暴击 %d%%" % _crit_rate(attacker, target)
	fc_crit.visible = true


func _hide_hit_crit() -> void:
	fc_hit.visible = false
	fc_crit.visible = false


## 更新单侧卡片：名称（队伍色）、攻防、HP 文字与自绘 HP 条、伤害/恢复标签、击杀标识
## value = 该方本次预计受到的伤害或恢复量；mode 四态：
## "damage" 红色"受到 X 点伤害" / "counter" 橙色"受到 X 点反击" / "heal" 绿色"恢复 X 点" / "none" 灰色"无反击"
## 击杀（damage/counter 致死）时升级金色并追加"击杀！"边框与徽章
func _update_forecast_card(card: Dictionary, u: Unit, value: int, mode: String) -> void:
	var is_heal := mode == "heal"
	var remain_hp := mini(u.max_hp, u.hp + value) if is_heal else maxi(0, u.hp - value)
	var lethal := not is_heal and value > 0 and remain_hp <= 0
	# 名称与队伍色（玩家蓝 / 敌人红），18px
	card["name"].text = u.unit_name
	var team_color := Color(0.45, 0.65, 1.0) if u.team == TEAM_PLAYER else Color(1.0, 0.45, 0.4)
	card["name"].add_theme_color_override("font_color", team_color)
	card["stats"].text = "攻 %d　防 %d" % [u.atk, u.def]
	# HP 文字：击杀时红色大字
	card["hp_text"].text = "HP %d → %d" % [u.hp, remain_hp]
	if lethal:
		card["hp_text"].add_theme_font_size_override("font_size", 20)
		card["hp_text"].add_theme_color_override("font_color", Color(1.0, 0.3, 0.25))
	else:
		card["hp_text"].add_theme_font_size_override("font_size", 15)
		card["hp_text"].add_theme_color_override("font_color", Color(0.92, 0.92, 0.88))
	# HP 条（160x14 自绘）：底色深灰 + 预计剩余绿色段 + 本次扣除橙色段（治疗时不显示扣除段）
	var bar: Control = card["bar"]
	var remain_rect: ColorRect = card["remain"]
	var dmg_rect: ColorRect = card["dmg_seg"]
	var remain_w := 0.0
	var dmg_w := 0.0
	if u.max_hp > 0:
		remain_w = bar.size.x * float(remain_hp) / float(u.max_hp)
		if not is_heal:
			dmg_w = bar.size.x * float(mini(value, u.hp)) / float(u.max_hp)
	remain_rect.position = Vector2.ZERO
	remain_rect.size = Vector2(remain_w, bar.size.y)
	dmg_rect.position = Vector2(remain_w, 0.0)
	dmg_rect.size = Vector2(dmg_w, bar.size.y)
	# 伤害/恢复标签（HP 条下方一行 16px）：四态显示
	var dmg_label: Label = card["dmg_label"]
	if mode == "none":
		# 仅攻击方可能走到这里：无反击
		dmg_label.text = "无反击"
		dmg_label.add_theme_color_override("font_color", Color(0.55, 0.55, 0.55))
	elif is_heal:
		if value <= 0:
			# 满血目标：恢复 0，灰色提示（HP 文字仍显示 "HP 20 → 20"）
			dmg_label.text = "目标HP已满"
			dmg_label.add_theme_color_override("font_color", Color(0.55, 0.55, 0.55))
		else:
			dmg_label.text = "恢复 %d 点" % value
			dmg_label.add_theme_color_override("font_color", Color(0.35, 0.9, 0.45))
	elif lethal:
		dmg_label.text = "受到 %d 点%s · 击杀！" % [value, "反击" if mode == "counter" else "伤害"]
		dmg_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.25))
	elif mode == "counter":
		dmg_label.text = "受到 %d 点反击" % value
		dmg_label.add_theme_color_override("font_color", Color(1.0, 0.75, 0.2))
	else:
		dmg_label.text = "受到 %d 点伤害" % value
		dmg_label.add_theme_color_override("font_color", Color(1.0, 0.3, 0.25))
	# 击杀标识：卡片边框变红 + 右上角金色“击杀！”徽章
	card["style"].border_color = Color(0.9, 0.25, 0.2) if lethal else Color(0.35, 0.35, 0.35)
	card["badge"].visible = lethal


## 计算单位从“当前位置 + 可达格”出发能攻击到的敌人：Vector2i -> Unit
func _compute_attackable(u: Unit, reach: Dictionary) -> Dictionary:
	var result := {}
	var from_cells := reach.duplicate()
	from_cells[board.world_to_grid(u.position)] = true
	var enemy_team := TEAM_ENEMY if u.team == TEAM_PLAYER else TEAM_PLAYER
	for cell in from_cells:
		for other in units:
			if not is_instance_valid(other) or other.team != enemy_team:
				continue
			# 口径与 _unit_distance 一致：施法者在该锚点的 footprint 矩形 → 目标 footprint 矩形的边缘距离
			# （旧版把攻击者锚点当 1×1 算 _cell_unit_distance，大体型施法者距离被高估，贴身大目标点不到）
			var oa := other.anchor_cell()
			if _rect_gap(cell.x, cell.y, u.size, oa.x, oa.y, other.size) <= u.range:
				# 目标登记全部 footprint 格：点大单位任意一格都算点中（键 -> 单位）
				for f: Vector2i in other.footprint_cells():
					result[f] = other
	return result


## 技能目标查询：caster 射程（单位 footprint 距离，仅当前位置）内的指定队伍单位：Vector2i -> Unit
## 注意：这是"单位边缘距离"口径——普攻/单体伤害技/治疗维持用它（整只单位可点，用户已确认的规则）
## unit 中心型 AOE 不用它，用逐格口径的 _aoe_unit_targets_in_range
func _skill_targets_in_range(caster: Unit, team: String, rng: int) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != team:
			continue
		if _unit_distance(caster, u) <= rng:
			# 目标登记全部 footprint 格：点大单位任意一格都算点中
			for f: Vector2i in u.footprint_cells():
				result[f] = u
	return result


## unit 中心型 AOE 逐格目标查询（Vector2i -> Unit）：对每个敌方单位的每个 footprint 格 c，
## 若"施法者 footprint 最近边缘 → c"的格级距离（_cell_unit_distance，格当 1×1 矩形）≤ rng，
## 则 c 是可施法格（十字中心 = c）。同一只单位可能只有部分格可点——大单位远处格在射程外就不进 attackable；
## 悬停预览与结算都以"实际点击的那格"为十字中心（见 _handle_left_click / _aoe_center_cell）
func _aoe_unit_targets_in_range(caster: Unit, rng: int) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.team == caster.team:
			continue
		for f: Vector2i in u.footprint_cells():
			if _cell_unit_distance(f, caster) <= rng:
				result[f] = u
	return result


## 射程外敌人占格集合（HL_ENEMY_WEAK 铺设集）：所有敌方单位 footprint 中
## 不在 attackable / aoe_landing / **本模式打得着的面积集** 内的格——语义"此处有敌人但打不到/不能选"。
## 面积排除（避免"AOE 其实覆盖却被标打不到"）：self = footprint 各格十字并集（固定）；
## cell = 全部合法落点各画十字取并集（入口铺底口径）；unit 模式面积随点击格变化，不额外排除
## （可点格已由 attackable 逐格排除，波及格悬停时紫色预览盖顶）。
## 取舍：友军满血不可治疗的格不铺（heal 模式下手治疗目标已绿色可点，满血友军再铺弱高亮属噪音）；
## 敌人格信息量大（告诉玩家"这个打不到"），所以只铺敌方。退出 TARGETING 走现有 clear 路径统一清除
func _weak_target_cells(caster: Unit) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var area := {}
	if not active_skill.is_empty() and str(active_skill.get("kind", "")) == "aoe":
		var center_mode := str(active_skill.get("center", "cell"))
		if center_mode == "self":
			area = _aoe_area_cells(caster, active_skill, board.world_to_grid(caster.position))
		elif center_mode == "cell":
			for lc: Vector2i in aoe_landing:
				for c: Vector2i in _aoe_cross_cells(lc):
					area[c] = true
	for u: Unit in units:
		if not is_instance_valid(u) or u.team == caster.team:
			continue
		for f: Vector2i in u.footprint_cells():
			if not attackable.has(f) and not aoe_landing.has(f) and not area.has(f):
				result.append(f)
	return result


## 查看单位信息（白框归属管理）：右侧面板切到该单位，白框跟随转移——清除上一个白框、点亮当前单位。
## 点空地不调用本函数，白框保留（与信息面板保留策略一致）；
## 行动选中（黄框）优先：被选中单位的白框由 unit._refresh_info_border 自动让位，取消选中后自动恢复
func _view_unit_info(u: Unit) -> void:
	if u == null or not is_instance_valid(u):
		return
	if info_unit != null and is_instance_valid(info_unit) and info_unit != u:
		info_unit.set_info_highlighted(false)
	_update_info_panel(u)
	u.set_info_highlighted(true)


## 治疗目标查询：射程内所有友方单位（含满血、含自己）都是合法目标
## 满血友军恢复量为 0 但仍可点选（避免"想点却点不到"的困惑），预估面板会提示"目标HP已满"
func _heal_targets_in_range(caster: Unit, rng: int) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER:
			continue
		if _unit_distance(caster, u) <= rng:
			for f: Vector2i in u.footprint_cells():
				result[f] = u
	return result


## aoe 合法落点：界内 + 可通过（非障碍且高度 ≤ 施法者体型）+ 射程内 + 无单位占位，Vector2i -> true
## 射程判定（Stage 2.6 实测修复）：从施法者 footprint **最近边缘格**算（_rect_gap(cell 视为 1×1)），
## 大单位施法者不按锚点格而按边缘——与 _unit_distance / _cell_unit_distance 判定一致
func _aoe_landing_cells(from_cell: Vector2i, rng: int, unit_size: int) -> Dictionary:
	var result := {}
	for y in board.grid_height:
		for x in board.grid_width:
			var c := Vector2i(x, y)
			if _rect_gap(from_cell.x, from_cell.y, unit_size, c.x, c.y, 1) > rng:
				continue
			if not board.is_passable(c, unit_size):
				continue
			if _unit_at(c) != null:
				continue
			result[c] = true
	return result


## 指令射程范围格：以 center 为中心曼哈顿距离 ≤ rng 的所有界内格子（两段式选择的范围底色）
## 棋盘最大 40×40，双层 set_cell 循环开销可接受
func _range_cells(center: Vector2i, rng: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y in board.grid_height:
		for x in board.grid_width:
			var c := Vector2i(x, y)
			if _manhattan(center, c) <= rng:
				result.append(c)
	return result


## 范围地砖（Stage 2.6，实测修复为施法者基准）：把传入单位（通常 = 施法者自己）的每个 footprint 格 f
## 向外铺 manhattan(f, c) ≤ rng 的并集——即"从这只单位最近边缘格出发够得着的所有格"。
## 大单位施法者天然按边缘距离计算；合法目标另用 attackable.keys() 叠红色高亮（两段式）
func _range_cells_for_targets(rng: int, targets: Array) -> Array[Vector2i]:
	var seen := {}
	for t: Variant in targets:
		var u: Unit = t
		if not is_instance_valid(u):
			continue
		for f: Vector2i in u.footprint_cells():
			for y in board.grid_height:
				for x in board.grid_width:
					var c := Vector2i(x, y)
					if not seen.has(c) and _manhattan(f, c) <= rng:
						seen[c] = true
	var result: Array[Vector2i] = []
	for c: Vector2i in seen:
		result.append(c)
	return result


## aoe 十字范围：落点本身 + 四邻（界内），十字可以越过障碍但不越界
func _aoe_cross_cells(center: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = [center]
	for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var c: Vector2i = center + d
		if board.is_in_bounds(c):
			result.append(c)
	return result


## aoe 面积格集合（三种 center 模式统一出口；预览/结算/预估面板/AI 必须同走此函数，禁止另算口径）：
## self = caster footprint 每格各画十字取并集——等价于"footprint 外围曼哈顿距离 ≤1 的所有格"
##      （footprint 是实心矩形：内部格被自己的十字覆盖，外围任一格至少与某占格相邻，
##        距离 ≥2 的格不在任何十字内；故并集 = {c : min_f∈footprint manhattan(c,f) ≤ 1}）
##      大单位右侧/下方的贴身敌人也能覆盖（锚点单十字够不到的问题由此消灭）
## unit = click_cell 单格十字（逐格判定：点击格即中心，语义不变）
## cell = 落点格单格十字（语义不变）。返回 Dictionary（Vector2i -> true）当集合用
func _aoe_area_cells(caster: Unit, def: Dictionary, click_cell: Vector2i) -> Dictionary:
	var result := {}
	if str(def.get("center", "cell")) == "self":
		for f: Vector2i in caster.footprint_cells():
			for c: Vector2i in _aoe_cross_cells(f):
				result[c] = true
	else:
		for c: Vector2i in _aoe_cross_cells(click_cell):
			result[c] = true
	return result


## aoe 命中单位集合：敌方单位 footprint 与 _aoe_area_cells 面积集**相交即命中**（仍按单位去重一次，
## footprint 多格同落面积只中一次）。预览/结算/预估/AI 统一走此函数（#18 教训：展示与结算必须同一口径）
func _aoe_victims(caster: Unit, def: Dictionary, click_cell: Vector2i, team: String) -> Array[Unit]:
	var result: Array[Unit] = []
	var area := _aoe_area_cells(caster, def, click_cell)
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != team:
			continue
		for f: Vector2i in u.footprint_cells():
			if area.has(f):
				result.append(u)
				break  # 已命中，去重后不再看剩余占格
	return result


## aoe 中心格解析：按技能 center 字段把"施法目标"换算成实际中心格
## self = 施法者所在格（target 传 null）；cell = 落点格（target 为 Vector2i）
## unit = 玩家点选时传点击格（Vector2i，点击格即十字中心——逐格判定规则）；
##        AI 决策仍传目标单位（Unit），取锚点格（AI 走位与命中评估都按锚点，保持原口径）
func _aoe_center_cell(caster: Unit, def: Dictionary, target: Variant) -> Vector2i:
	match str(def.get("center", "cell")):
		"self":
			return board.world_to_grid(caster.position)
		"unit":
			if target is Vector2i:
				var c: Vector2i = target
				return c
			var u: Unit = target
			return board.world_to_grid(u.position)
		_:
			return target


## 伤害公式：max(1, 攻击方atk - 目标def - 目标所在格森林防御加成)
## 森林加成仅对 1×1 单位生效（Stage 2.6 大单位免疫地貌正向加成；未来惩罚类效果全员生效）
func _calc_damage(attacker: Unit, target: Unit) -> int:
	var forest_bonus := 2 if (board.get_terrain_at(target.anchor_cell()) == GridBoard.Terrain.FOREST and target.size == 1) else 0
	return maxi(1, attacker.atk - target.def - forest_bonus)


## 技能伤害公式：max(1, 施法者atk + skill.power - 目标def - 森林加成2)
## 普攻与技能共用森林加成与保底 1 点，技能额外叠 power 作为爆发来源
func _calc_skill_damage(caster: Unit, target: Unit, def: Dictionary) -> int:
	var forest_bonus := 2 if (board.get_terrain_at(target.anchor_cell()) == GridBoard.Terrain.FOREST and target.size == 1) else 0
	return maxi(1, caster.atk + int(def.get("power", 0)) - target.def - forest_bonus)


## 反击判定 + 反击伤害（预估面板与结算共用，保证两处逻辑一致）：
## defender = 受击方（潜在反击者），striker = 攻击方；
## 受击方存活且 striker 处于其攻击距离（footprint 矩形间隙，Stage 2.6）内才反击，返回反击伤害（≥1），否则返回 -1
func _calc_counter(defender: Unit, striker: Unit) -> int:
	if defender.hp <= 0:
		return -1
	if _unit_distance(defender, striker) > defender.range:
		return -1
	return _calc_damage(defender, striker)


## 命中率(%) = clamp(HIT_BASE + (攻方技 - 守方速) × HIT_PER_DIFF, HIT_MIN, 100)
func _hit_rate(attacker: Unit, target: Unit) -> int:
	return clampi(HIT_BASE + (attacker.skill - target.speed) * HIT_PER_DIFF, HIT_MIN, 100)


## 暴击率(%) = clamp(CRIT_BASE + (攻方技 - 守方技) × CRIT_PER_DIFF, 0, CRIT_MAX)
func _crit_rate(attacker: Unit, target: Unit) -> int:
	return clampi(CRIT_BASE + (attacker.skill - target.skill) * CRIT_PER_DIFF, 0, CRIT_MAX)


## 暴击伤害 = floor(伤害 × CRIT_MUL)，保底比原伤害 +1
func _crit_damage(dmg: int) -> int:
	return maxi(int(floor(dmg * CRIT_MUL)), dmg + 1)


## 单次攻击判定 + 演出（Stage 2.2）：
## 先掷命中（randi_range(1,100) ≤ 命中率），未命中 -> 灰色"未命中！"飘字、无伤害，返回 false；
## 命中再独立掷暴击，暴击 -> 橙色大号"暴击 -X！"飘字（字号 +4），伤害按 _crit_damage 计算
## is_counter = 是否反击步（决定飘字措辞与偏移）；返回是否命中，供调用方决定是否触发反击
func _strike(attacker: Unit, target: Unit, base_dmg: int, is_counter := false) -> bool:
	if randi_range(1, 100) > _hit_rate(attacker, target):
		_spawn_miss_text(target.position)
		return false
	var dmg := base_dmg
	var is_crit := randi_range(1, 100) <= _crit_rate(attacker, target)
	if is_crit:
		dmg = _crit_damage(base_dmg)
	target.take_damage(dmg)
	_spawn_damage_text(target.position, dmg, is_counter, is_counter, is_crit)
	_flash_hit(target)
	_refresh_panel_if_showing(target)
	return true


## 结算伤害：火纹式分步演出——
## 正手（命中/暴击独立掷骰，未命中无伤害）→ 停 0.5s → 反击（仅正手命中才触发，独立掷骰）→ 停 0.4s → 阵亡清理 → 收尾
## 全程 busy=true 冻结输入；收尾统一走 _finish_action
func _do_attack(attacker: Unit, target: Unit) -> void:
	busy = true
	attacker.face_toward(board.world_to_grid(target.position))  # 攻击时面向目标
	# ---- 正手攻击步 ----
	var dmg := _calc_damage(attacker, target)
	var hit := _strike(attacker, target, dmg, false)
	await get_tree().create_timer(0.5).timeout
	# ---- 反击步：仅正手命中才触发；反击方作为攻方独立掷命中/暴击（判定与预估面板共用 _calc_counter）----
	if hit and is_instance_valid(target) and is_instance_valid(attacker):
		target.face_toward(board.world_to_grid(attacker.position))  # 反击方转向攻击者
		var cdmg := _calc_counter(target, attacker)
		if cdmg >= 0:
			_strike(target, attacker, cdmg, true)  # 攻击方头顶略偏右
			await get_tree().create_timer(0.4).timeout
	# ---- 阵亡处理与收尾 ----
	_remove_dead([target, attacker])
	_finish_action(attacker)


## 若右侧属性面板正在显示该单位，则刷新其 HP/状态
func _refresh_panel_if_showing(u: Unit) -> void:
	if info_unit != null and info_unit == u and is_instance_valid(u):
		_update_info_panel(u)


## 受击反馈：单位本体白色快闪（约 0.15s 往返）
## 注意闪的是 Unit 节点的 modulate，置灰 tint 在子节点 _body 上，两者互不冲突
func _flash_hit(u: Unit) -> void:
	if not is_instance_valid(u):
		return
	var tw := create_tween()
	tw.tween_property(u, "modulate", Color(4.0, 4.0, 4.0), 0.06)
	tw.tween_property(u, "modulate", Color.WHITE, 0.12)


## 伤害飘字：向上飘出并淡出；is_counter=反击（橙色带前缀），offset_right=头顶略偏右
## is_crit=暴击：橙色大号"暴击 -X！"（字号比正常大 4），优先级高于反击措辞
## 正手偏左 / 反击偏右，避免相邻单位的两串数字叠在一起
func _spawn_damage_text(world_pos: Vector2, dmg: int, is_counter := false, offset_right := false, is_crit := false) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 飘字不拦截点击
	if is_crit:
		l.text = "暴击 -%d！" % dmg
		l.add_theme_font_size_override("font_size", 26)
		l.modulate = Color(1.0, 0.62, 0.15)
	elif is_counter:
		l.text = "反击 -%d" % dmg
		l.add_theme_font_size_override("font_size", 22)
		l.modulate = Color(1.0, 0.75, 0.2)
	else:
		l.text = "-%d" % dmg
		l.add_theme_font_size_override("font_size", 22)
		l.modulate = Color(1.0, 0.3, 0.2)
	var x_off := 18.0 if offset_right else -26.0
	l.position = world_pos + Vector2(x_off, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -44), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


## 未命中飘字：灰色"未命中！"，样式与伤害飘字一致（偏左、上飘淡出）
func _spawn_miss_text(world_pos: Vector2) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = "未命中！"
	l.add_theme_font_size_override("font_size", 20)
	l.modulate = Color(0.6, 0.6, 0.6)
	l.position = world_pos + Vector2(-30, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -40), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


## 无效目标反馈：点击格子处弹灰色小飘字"无效目标"，1.2s 上飘淡出，不切换状态
## 触发：attack / skill_dmg / skill_heal 三种模式下，点在射程内非合法目标或射程外的格子
func _spawn_invalid_text(world_pos: Vector2) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 飘字不拦截点击
	l.text = "无效目标"
	l.add_theme_font_size_override("font_size", 14)
	l.modulate = Color(0.6, 0.6, 0.6)
	l.position = world_pos + Vector2(-20, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -30), 1.2)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 1.2)
	tw.tween_callback(l.queue_free)


## 治疗飘字：绿色 +X，样式与伤害飘字一致（偏左、上飘淡出）
func _spawn_heal_text(world_pos: Vector2, amount: int) -> void:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = "+%d" % amount
	l.add_theme_font_size_override("font_size", 22)
	l.modulate = Color(0.35, 0.95, 0.45)
	l.position = world_pos + Vector2(-26.0, -cell_size_half())
	add_child(l)
	var tw := create_tween()
	tw.tween_property(l, "position", l.position + Vector2(0, -44), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)


func cell_size_half() -> float:
	return board.cell_size / 2.0 if board != null else 32.0


# ---------------- 敌人回合 AI ----------------

## 结束回合按钮回调：进入敌人回合
func _on_end_turn_pressed() -> void:
	if game_over or busy:
		return
	if game_manager == null or game_manager.current != GameManager.Turn.PLAYER:
		return
	# 关闭可能存在的指令菜单/选中状态再进入敌人回合
	_reset_interaction()
	_run_enemy_turn()


func _run_enemy_turn() -> void:
	busy = true
	game_manager.start_enemy_turn()
	end_turn_button.disabled = true
	save_button.disabled = true   # 敌人回合进行中禁止保存（busy 期快照无意义且会打乱 AI 时序）
	load_button.disabled = true   # 敌人回合进行中禁止读档（重载场景会与正在进行的 AI 协程冲突）
	# 敌方回合开始：冷却推进 1 回合（最低 0）+ 按玩家同款公式回蓝（含被动加成）——与玩家回合完全对称
	for e in units:
		if is_instance_valid(e) and e.team == TEAM_ENEMY:
			for sid: Variant in e.cooldowns:
				e.cooldowns[sid] = maxi(0, int(e.cooldowns[sid]) - 1)
			if e.max_mp > 0:
				e.restore_mp(_mp_regen_amount(e))
	# 回合集火目标：全场广播给 enemy_focus，本回合所有敌人共享（_pick_focus_target 内注释语义）
	enemy_focus = _pick_focus_target()
	await get_tree().create_timer(0.4).timeout
	for enemy in units.duplicate():
		if game_over:
			return
		if not is_instance_valid(enemy) or enemy.team != TEAM_ENEMY:
			continue
		await _enemy_act(enemy)
		if game_over:
			return
	# 敌人回合结束：清集火目标（生命周期 = 本回合），回到玩家回合并重置行动标记
	enemy_focus = null
	game_manager.start_player_turn()
	turn_no += 1  # 一个完整敌我轮次结束，回合计数 +1
	_refresh_turn_label()
	end_turn_button.disabled = false
	save_button.disabled = false
	load_button.disabled = false
	for u in units:
		if is_instance_valid(u) and u.team == TEAM_PLAYER:
			u.moved = false
			u.refresh_tint()
			# 玩家回合开始：所有技能冷却推进 1 回合（最低为 0）
			for sid: Variant in u.cooldowns:
				u.cooldowns[sid] = maxi(0, int(u.cooldowns[sid]) - 1)
			# 法力回复：回合切换处统一回蓝（非单位行动时），封顶 max_mp；max_mp=0 的单位无蓝条跳过
			if u.max_mp > 0:
				u.restore_mp(_mp_regen_amount(u))
			_refresh_panel_if_showing(u)
	busy = false


## 每回合 MP 回复量（Stage 2.2 被动体系，替代固定 +3）：
## = max(1, ceil(max_mp × 0.1)) + 被动 mp_regen 加成；max_mp=0 不回
## 即默认缓慢恢复上限的 10%（至少 1 点）；被动与未来其他途径（装备/地形/Buff）在此累加
func _mp_regen_amount(u: Unit) -> int:
	if u.max_mp <= 0:
		return 0
	return maxi(1, int(ceil(u.max_mp * 0.1))) + u.mp_regen_bonus


## 回合集火目标：耐久 = hp + def×2，取全场最低的玩家单位
## 语义：脆皮先死——全体敌人本回合优先攻击同一目标（简化集火，不做仇恨管理）
func _pick_focus_target() -> Unit:
	var best: Unit = null
	var best_dur := 1 << 30
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER:
			continue
		var dur := u.hp + u.def * 2
		if dur < best_dur:
			best_dur = dur
			best = u
	return best


## 敌方对某目标的"本回合预计伤害"：普攻与所有可用主动技（冷却 0 且 MP 够）的公式伤害取最大
## 启发式简化：只看武器威力不算站位射程（评分阶段尚未选落点），落点阶段再保证够得着
func _enemy_expected_damage(enemy: Unit, target: Unit) -> int:
	var best := _calc_damage(enemy, target)
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) != "active" or str(sdef.get("kind", "")) != "damage":
			continue  # 敌方决策只考虑伤害技（heal/aoe 不纳入，见报告遗留限制）
		if int(enemy.cooldowns.get(sid, 0)) > 0 or enemy.mp < int(sdef.get("mp_cost", 0)):
			continue
		best = maxi(best, _calc_skill_damage(enemy, target, sdef))
	return best


## 与 get_reachable 同规则的 BFS（带步数）：整 footprint 可通过才前进，落点整体验证
## path_blocked = 敌方占位（穿越禁）；land_blocked = 全部单位占位（仅禁落点）；返回 锚点->步数（AI 落点评分用）
func _bfs_distances(from: Vector2i, move_points: int, unit_size: int, path_blocked: Dictionary, land_blocked: Dictionary) -> Dictionary:
	var visited := {from: 0}   # BFS 访问标记（含可穿越的友军格，仅用于扩展前沿）
	var dist := {from: 0}      # 结果：仅"可落点"格 -> 步数（AI 落点评分遍历这个）
	var frontier: Array[Vector2i] = [from]
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not frontier.is_empty():
		var cur: Vector2i = frontier.pop_front()
		var d: int = visited[cur]
		if d >= move_points:
			continue
		for dir: Vector2i in dirs:
			var nxt: Vector2i = cur + dir
			if visited.has(nxt) or not board._footprint_enterable(nxt, unit_size, path_blocked):
				continue
			visited[nxt] = d + 1
			frontier.append(nxt)  # 友军占位格可穿越，照常扩展前沿
			if not board._footprint_blocked(nxt, unit_size, land_blocked):
				dist[nxt] = d + 1  # 整 footprint 无占位才记入落点候选
	return dist


## 四邻内玩家单位数（落点"避免被围"惩罚项用）
func _adjacent_player_count(cell: Vector2i) -> int:
	var count := 0
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for dir: Vector2i in dirs:
		var u := _unit_at(cell + dir)
		if u != null and is_instance_valid(u) and u.team == TEAM_PLAYER:
			count += 1
	return count


## 单个敌人的行动（Stage 2.3 评分制战术 AI，替代旧的"追最近目标"）：
## ① 对每名玩家单位算目标评分（可击杀/伤害/残血/反击成本/距离/集火）取最高分者
## ② 在可达格中按落点评分（够得着/森林/被围/步数）选落点；够不着就沿 BFS 尽量靠近，本回合不攻击
## ③ 到点后再决策：技能点杀 > 射程优势（站远处无反击）> 普攻；技能走 _cast_skill（await，自管 busy）
func _enemy_act(enemy: Unit) -> void:
	# ---- 评分常量（调平衡只改这里） ----
	const SCORE_KILL := 100.0        # 可击杀奖励（本回合预计伤害 ≥ 目标 hp）
	const SCORE_DMG := 1.0           # 每点期望伤害
	const SCORE_WOUNDED := 0.3       # 每点已损生命（残血补刀倾向）
	const SCORE_COUNTER := 0.6       # 每点自身要承受的反击伤害（惩罚）
	const SCORE_DIST := 0.5          # 每点曼哈顿距离（接近成本）
	const SCORE_FOCUS := 30.0        # 目标是本回合集火对象
	const CELL_CAN_HIT := 40.0       # 落点能攻击到目标（硬性前提；打不到的格子只在够不着时用于靠近）
	const CELL_FOREST := 12.0        # 森林格（防御加成 +2）
	const CELL_ADJ_PENALTY := 2.0    # 每个相邻玩家单位（避免被围）
	const CELL_STEP := 0.2           # 每步移动成本（省移动力）
	var enemy_cell := board.world_to_grid(enemy.position)
	# ---- ① 目标评分 ----
	var best_target: Unit = null
	var best_score := -1e9
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != TEAM_PLAYER:
			continue
		var expected := _enemy_expected_damage(enemy, u)
		var counter := _calc_counter(u, enemy)
		var score: float = expected * SCORE_DMG + float(u.max_hp - u.hp) * SCORE_WOUNDED \
			- float(maxi(0, counter)) * SCORE_COUNTER \
			- float(_unit_distance(enemy, u)) * SCORE_DIST
		if expected >= u.hp:
			score += SCORE_KILL  # 可击杀：最大优先级项
		if enemy_focus != null and u == enemy_focus:
			score += SCORE_FOCUS
		if score > best_score:
			best_score = score
			best_target = u
	if best_target == null:
		return
	# ---- ② 治疗判定（最高优先）：有残血友军 → 移动到射程内施放治疗，本回合到此结束 ----
	if await _enemy_try_heal(enemy):
		return
	# ---- ③ AOE 判定：最佳落点能覆盖密集玩家则施放，本回合到此结束 ----
	if await _enemy_try_aoe(enemy, best_target):
		return
	# ---- ④ 落点评分（可达格中够得着目标的格子；有效射程 = 普攻射程与可用伤害技射程取最大） ----
	var eff_range := enemy.range
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) == "active" and str(sdef.get("kind", "")) == "damage" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(sdef.get("mp_cost", 0)):
			eff_range = maxi(eff_range, int(sdef.get("range", 1)))
	var dist_map := _bfs_distances(enemy_cell, enemy.move, enemy.size, _path_blocked(enemy), _land_blocked(enemy))
	var best_cell := enemy_cell
	var best_cell_score := -1e9
	var any_can_hit := false
	for c: Vector2i in dist_map:
		var can_hit := _cell_unit_distance(c, best_target) <= eff_range
		var score: float = -float(dist_map[c]) * CELL_STEP \
			- float(_adjacent_player_count(c)) * CELL_ADJ_PENALTY
		if can_hit:
			score += CELL_CAN_HIT
			any_can_hit = true
		if board.get_terrain_at(c) == GridBoard.Terrain.FOREST:
			score += CELL_FOREST
		if score > best_cell_score:
			best_cell_score = score
			best_cell = c
	# 没有任何可达格够得着目标 → 本回合放弃攻击，沿 BFS 向目标尽量靠近（旧逻辑）
	if not any_can_hit:
		best_cell = enemy_cell
		var best_dist := _unit_distance(enemy, best_target)
		for c: Vector2i in dist_map:
			var d := _cell_unit_distance(c, best_target)
			if d < best_dist:
				best_dist = d
				best_cell = c
	# ---- ⑤ 移动（BFS 寻路 + Tween 平滑移动；玩家单位同样阻挡路径，敌人不能穿过我方） ----
	await _enemy_move_to(enemy, best_cell)
	if game_over or not is_instance_valid(best_target):
		return
	# ---- ⑥ 到点决策：普攻 / 单体伤害技，拆到 _enemy_pick_attack ----
	await _enemy_pick_attack(enemy, best_target)


## 敌人移动执行：目标格 != 当前格时 BFS 寻路 + Tween 平滑移动 + 节奏停顿；返回是否发生了移动
func _enemy_move_to(enemy: Unit, cell: Vector2i) -> bool:
	var from := board.world_to_grid(enemy.position)
	if cell == from:
		return false
	var path := board.find_path(from, cell, enemy.size, _path_blocked(enemy))
	if path.is_empty():
		return false  # 防御：不可达（正常不会发生，落点均来自同一 BFS 可达集）
	var tw := create_tween()
	for p: Vector2i in path:
		# 敌人移动同样逐段更新朝向（与玩家移动一致）
		tw.tween_callback(Callable(enemy, "face_toward").bind(p))
		tw.tween_property(enemy, "position", board.grid_to_world(p), 0.12)
	await tw.finished
	await get_tree().create_timer(0.15).timeout
	return true


## 敌方治疗判定（最高优先，行动②）：
## 有可用 heal 技（冷却0、MP够）且全场友方（含自己）存在 hp/max_hp ≤ 60% 者 →
## 选血量比最低者，移动到其射程内（站位按 森林/邻敌/步数 打分）施放治疗，返回 true；
## 无残血友军或本回合移动也够不到其射程内 → 返回 false（回退常规流程，不浪费 MP）
func _enemy_try_heal(enemy: Unit) -> bool:
	const HEAL_TRIGGER := 0.6     # 友军血量百分比触发线
	const CELL_FOREST := 12.0     # 治疗站位同样偏好森林（与落点评估同权重）
	const CELL_ADJ_PENALTY := 2.0
	const CELL_STEP := 0.2
	# 可用 heal 技（一般只有一个，取第一个）
	var sdef: Dictionary = {}
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("type", "active")) == "active" and str(cand.get("kind", "")) == "heal" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("mp_cost", 0)):
			sdef = cand
			break
	if sdef.is_empty():
		return false
	# 全场友方（含自己）中血量百分比最低者
	var ally: Unit = null
	var best_ratio := 1.0
	for u: Unit in units:
		if not is_instance_valid(u) or u.team != enemy.team:
			continue
		var ratio := float(u.hp) / maxi(1, u.max_hp)
		if ratio < best_ratio:
			best_ratio = ratio
			ally = u
	if ally == null or best_ratio > HEAL_TRIGGER:
		return false  # 没有残血友军，不施放
	# 可达站位：BFS 格中距友军 ≤ 治疗射程者（格到单位 footprint 距离），按落点风格打分取最佳
	var rng: int = int(sdef.get("range", 1))
	var dist_map := _bfs_distances(board.world_to_grid(enemy.position), enemy.move, enemy.size, _path_blocked(enemy), _land_blocked(enemy))
	var best_cell := Vector2i(-1, -1)
	var best_score := -1e9
	for c: Vector2i in dist_map:
		if _cell_unit_distance(c, ally) > rng:
			continue
		var score: float = -float(dist_map[c]) * CELL_STEP \
			- float(_adjacent_player_count(c)) * CELL_ADJ_PENALTY
		if board.get_terrain_at(c) == GridBoard.Terrain.FOREST:
			score += CELL_FOREST
		if score > best_score:
			best_score = score
			best_cell = c
	if best_cell.x < 0:
		return false  # 本回合移动也够不到治疗射程，放弃治疗走常规流程
	await _enemy_move_to(enemy, best_cell)
	if game_over or not is_instance_valid(ally):
		return true  # 已为治疗目的移动过，本回合不再做别的
	await _cast_skill(enemy, sdef, ally)
	return true


## 敌方 AOE 判定（行动③）：按技能 center 字段分派评估对象——
## cell：遍历全图合法落点（复用玩家侧合法性：可行走、无单位、十字内至少一名玩家）
## self：以每个可达格为"移动后的自身格"评估十字命中（走位即调整站位）
## unit：遍历玩家单位，以各单位格为中心评估十字命中
## 得分 = 总期望伤害 + 15×击杀数；放行阈值（按模式）达标 → 移动（如需）→ 施放，返回 true
func _enemy_try_aoe(enemy: Unit, fallback_target: Unit) -> bool:
	const AOE_KILL_SCORE := 15.0  # 每个击杀的额外分
	# 可用 aoe 技（取第一个）
	var sdef: Dictionary = {}
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("type", "active")) == "active" and str(cand.get("kind", "")) == "aoe" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("mp_cost", 0)):
			sdef = cand
			break
	if sdef.is_empty():
		return false
	var rng: int = int(sdef.get("range", 1))
	var center_mode := str(sdef.get("center", "cell"))
	# 阈值基准：对评分胜出目标（fallback_target）的 max(普攻期望, 最佳单体技伤害)（当前站位估算）
	var single_best := _calc_damage(enemy, fallback_target)
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var cand: Dictionary = skill_defs[sid]
		if str(cand.get("type", "active")) == "active" and str(cand.get("kind", "")) == "damage" \
				and int(enemy.cooldowns.get(sid, 0)) <= 0 and enemy.mp >= int(cand.get("mp_cost", 0)):
			single_best = maxi(single_best, _calc_skill_damage(enemy, fallback_target, cand))
	var dist_map := _bfs_distances(board.world_to_grid(enemy.position), enemy.move, enemy.size, _path_blocked(enemy), _land_blocked(enemy))
	var best_center := Vector2i(-1, -1)
	var best_stage := Vector2i(-1, -1)
	var best_score := -1.0
	var best_hits := 0
	var best_kills := 0
	var best_unit: Unit = null  # unit 模式的施法目标
	if center_mode == "self":
		# 自身中心：评估每个可达格作为移动后的自身格（含原地）；
		# 命中面积 = footprint 各格十字并集（_aoe_area_cells 统一出口，与玩家侧结算同口径）
		for sc: Vector2i in dist_map:
			var victims := _aoe_victims(enemy, sdef, sc, TEAM_PLAYER)
			if victims.is_empty():
				continue
			var st := _enemy_aoe_score(enemy, victims, sdef)
			if st["score"] > best_score:
				best_score = st["score"]
				best_center = sc
				best_stage = sc  # self 模式走到哪中心就在哪
				best_hits = victims.size()
				best_kills = st["kills"]
	elif center_mode == "unit":
		# 单位中心：以每个玩家单位所在格为中心，走位到其射程内施放
		for u: Unit in units:
			if not is_instance_valid(u) or u.team != TEAM_PLAYER:
				continue
			var pc := board.world_to_grid(u.position)
			var victims := _aoe_victims(enemy, sdef, pc, TEAM_PLAYER)
			if victims.is_empty():
				continue
			var stage := _enemy_find_stage(dist_map, pc, rng, u)
			if stage.x < 0:
				continue  # 本回合移动也够不到该单位的射程
			var st := _enemy_aoe_score(enemy, victims, sdef)
			if st["score"] > best_score:
				best_score = st["score"]
				best_center = pc
				best_stage = stage
				best_hits = victims.size()
				best_kills = st["kills"]
				best_unit = u
	else:
		# 落点中心：现有逻辑——全图合法落点
		for y in board.grid_height:
			for x in board.grid_width:
				var c := Vector2i(x, y)
				if not board.is_passable(c, enemy.size) or _unit_at(c) != null:
					continue
				var victims := _aoe_victims(enemy, sdef, c, TEAM_PLAYER)
				if victims.is_empty():
					continue
				var stage := _enemy_find_stage(dist_map, c, rng)
				if stage.x < 0:
					continue  # 本回合移动也覆盖不到这个落点
				var st := _enemy_aoe_score(enemy, victims, sdef)
				if st["score"] > best_score:
					best_score = st["score"]
					best_center = c
					best_stage = stage
					best_hits = victims.size()
					best_kills = st["kills"]
	if best_center.x < 0:
		return false
	# 放行条件（按模式）：self 要求"命中≥2 或有击杀"且总价值不低于单体方案；unit/cell 保持原阈值
	var ok := false
	if center_mode == "self":
		ok = (best_hits >= 2 or best_kills >= 1) and best_score >= float(single_best)
	else:
		ok = best_score >= float(single_best) or best_hits >= 2
	if not ok:
		return false
	await _enemy_move_to(enemy, best_stage)
	if game_over:
		return true
	if center_mode == "unit" and (best_unit == null or not is_instance_valid(best_unit)):
		return true  # 目标已阵亡：走位过但不再施放
	# 施法目标：self 传 null（中心=自己格）、unit 传目标单位、cell 传中心格
	var cast_target: Variant = null
	if center_mode == "unit":
		cast_target = best_unit
	elif center_mode == "cell":
		cast_target = best_center
	await _cast_skill(enemy, sdef, cast_target)
	return true


## aoe 落点得分：总期望伤害 + 15×击杀数（_enemy_try_aoe 三种模式共用）
func _enemy_aoe_score(enemy: Unit, victims: Array, sdef: Dictionary) -> Dictionary:
	const AOE_KILL_SCORE := 15.0
	var total := 0
	var kills := 0
	for v: Unit in victims:
		var vdmg := _calc_skill_damage(enemy, v, sdef)
		total += vdmg
		if vdmg >= v.hp:
			kills += 1
	return {"total": total, "kills": kills, "score": float(total) + float(kills) * AOE_KILL_SCORE}


## aoe 走位站位：可达格中距中心 ≤ 技能射程的最佳格（森林/邻敌/步数打分），无则返回 (-1,-1)
## center_unit 非空时按"格到单位 footprint 距离"判定（unit 中心模式），否则按格到格曼哈顿（cell 落点模式）
func _enemy_find_stage(dist_map: Dictionary, center_cell: Vector2i, rng: int, center_unit: Unit = null) -> Vector2i:
	const CELL_FOREST := 12.0
	const CELL_ADJ_PENALTY := 2.0
	const CELL_STEP := 0.2
	var stage := Vector2i(-1, -1)
	var stage_score := -1e9
	for sc: Vector2i in dist_map:
		var in_range := (_cell_unit_distance(sc, center_unit) <= rng) if center_unit != null else (_manhattan(sc, center_cell) <= rng)
		if not in_range:
			continue
		var s: float = -float(dist_map[sc]) * CELL_STEP \
			- float(_adjacent_player_count(sc)) * CELL_ADJ_PENALTY
		if board.get_terrain_at(sc) == GridBoard.Terrain.FOREST:
			s += CELL_FOREST
		if s > stage_score:
			stage_score = s
			stage = sc
	return stage


## 到点出招决策（行动⑥，普攻 / 单体伤害技）：
## 规则一：技能可击杀而普攻不能 → 用技能；规则二：射程优势（普攻够不着、技能够得着
## 且伤害 ≥ 普攻七成，站远处无反击）→ 用技能；否则普攻（免费）；
## 兜底：普攻够不着但技能够得着 → 用技能。已行动返回 true，什么都没做返回 false
func _enemy_pick_attack(enemy: Unit, target: Unit) -> bool:
	var dist_now := _unit_distance(enemy, target)
	var basic_dmg := _calc_damage(enemy, target)
	var basic_can_hit := dist_now <= enemy.range
	var basic_kill := basic_can_hit and basic_dmg >= target.hp
	var best_skill: Dictionary = {}
	var best_skill_dmg := 0
	for sid: Variant in enemy.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) != "active" or str(sdef.get("kind", "")) != "damage":
			continue
		if int(enemy.cooldowns.get(sid, 0)) > 0 or enemy.mp < int(sdef.get("mp_cost", 0)):
			continue
		if dist_now > int(sdef.get("range", 1)):
			continue
		var sdmg := _calc_skill_damage(enemy, target, sdef)
		if sdmg > best_skill_dmg:
			best_skill_dmg = sdmg
			best_skill = sdef
	if not best_skill.is_empty() and not basic_kill and best_skill_dmg >= target.hp:
		# 规则一：技能可击杀而普攻不能 → 用技能（含"普攻够不着只能技能"的情形）
		await _cast_skill(enemy, best_skill, target)
		return true
	if not best_skill.is_empty() and not basic_can_hit:
		# 规则二：射程优势——普攻够不着、技能够得着（站在目标反击距离外则无反击），且伤害不低于普攻七成
		# 注：本引擎反击只看双方站位（_calc_counter），同一落点上技能与普攻吃不吃反击相同，
		# 所以"普攻会吃反击而技能不会"实际体现为"站远处用远程技白嫖近战"，即本分支
		if best_skill_dmg >= int(ceil(basic_dmg * 0.7)):
			await _cast_skill(enemy, best_skill, target)
			return true
	if basic_can_hit:
		await _do_attack(enemy, target)  # 普攻免费：无击杀/射程优势时默认
		return true
	if not best_skill.is_empty():
		await _cast_skill(enemy, best_skill, target)  # 兜底：普攻够不着但技能够得着
		return true
	return false


## 曼哈顿距离（格子间距离：落点步数、aoe 格到格射程等仍用它）
func _manhattan(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


## 两轴对齐矩形的间隙（Stage 2.6 单位距离的基础）：
## 每轴 gap = max(0, 间隔格数)，两轴求和。矩形相邻（中间无格）= 1，隔一格 = 2，斜角 = 2
func _rect_gap(ax: int, ay: int, asz: int, bx: int, by: int, bsz: int) -> int:
	var dx := maxi(maxi(bx - (ax + asz - 1), ax - (bx + bsz - 1)), 0)
	var dy := maxi(maxi(by - (ay + asz - 1), ay - (by + bsz - 1)), 0)
	return dx + dy


## 单位间距离（footprint 矩形曼哈顿间隙）：攻击判定 / 反击 / 技能射程 / AI 评分统一用它
## 相邻 = 1、隔一格 = 2、斜角 = 2；大单位贴邻 1×1 单位距离为 1（与 _cell_unit_distance 判定一致）
func _unit_distance(a: Unit, b: Unit) -> int:
	var ac := a.anchor_cell()
	var bc := b.anchor_cell()
	return _rect_gap(ac.x, ac.y, a.size, bc.x, bc.y, b.size)


## 格到单位的距离：cell 视为 1×1 矩形，与 _unit_distance 同一公式
## 用途：落点格能否攻击到目标单位（范围地砖、_compute_attackable、AI 落点评分）
func _cell_unit_distance(cell: Vector2i, u: Unit) -> int:
	var uc := u.anchor_cell()
	return _rect_gap(cell.x, cell.y, 1, uc.x, uc.y, u.size)


## 敌方占位集（穿越禁）：敌方单位 footprint 全部格子；排除 unit 自己
func _path_blocked(unit: Unit) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u == unit:
			continue
		if u.team == unit.team:
			continue
		for c: Vector2i in u.footprint_cells():
			result[c] = true
	return result


## 全部单位占位集（仅禁落点）：敌我所有单位 footprint 全部格子；排除 unit 自己
## 与 _path_blocked 配合实现友军穿越：友军格不在 path_blocked（可穿过），但在 land_blocked（不能落在上面）
func _land_blocked(unit: Unit) -> Dictionary:
	var result := {}
	for u: Unit in units:
		if not is_instance_valid(u) or u == unit:
			continue
		for c: Vector2i in u.footprint_cells():
			result[c] = true
	return result


## 出生校验（Stage 2.6）：anchor 起 size×size 整 footprint 界内 + 全格可通过 + 无占用
func _birth_valid(anchor: Vector2i, usz: int) -> bool:
	if not board.is_in_bounds(anchor):
		return false
	for dy in range(usz):
		for dx in range(usz):
			var c := Vector2i(anchor.x + dx, anchor.y + dy)
			if not board.is_in_bounds(c) or not board.is_passable(c, usz) or _unit_at(c) != null:
				return false
	return true


## 所有单位占用的格子集合（footprint 全格；AI 等仍用它做全图占位参考）
func _occupied_cells(except: Unit) -> Dictionary:
	var result := {}
	for u in units:
		if not is_instance_valid(u) or u == except:
			continue
		for c: Vector2i in u.footprint_cells():
			result[c] = true
	return result


## 查询某格上的单位：footprint 成员查询（大单位占多格，任一格命中即返回该单位）
func _unit_at(cell: Vector2i) -> Unit:
	for u in units:
		if not is_instance_valid(u):
			continue
		for c: Vector2i in u.footprint_cells():
			if c == cell:
				return u
	return null


# ---------------- 胜负与 UI ----------------

func _check_victory() -> void:
	if game_manager == null:
		return
	var winner := game_manager.judge(units)
	if winner != "":
		_finish_game(winner)


func _finish_game(winner: String) -> void:
	game_over = true
	self.winner = winner  # 存档 battle 段记录获胜方
	_reset_interaction()
	game_manager.finish(winner)
	var text := "玩家胜利！" if winner == TEAM_PLAYER else "敌人胜利！"
	message_label.text = text
	message_label.visible = true
	end_turn_button.disabled = true
	save_button.disabled = true   # 终局后禁止保存（战斗已结束，快照无意义）
	load_button.disabled = false  # 终局后允许读档重开（从存档恢复）
	if winner == TEAM_PLAYER:
		_record_progress()  # 通关标记写回存档 progress.cleared_levels（玩家胜利才记录）


func _on_game_over(_winner: String) -> void:
	# 状态机终局信号：此处冻结操作即可，文字在 _finish_game 中显示
	busy = false


## 屏幕中央显示错误信息（关卡加载失败等）
func _show_error(text: String) -> void:
	if message_label == null:
		return
	message_label.text = text
	message_label.modulate = Color(1.0, 0.35, 0.3)
	message_label.visible = true


## 迷你条（复用单位脚下条风格：深色底当 1px 黑边，内部 6px 彩色填充，总高 8）
## 返回 {"bg": ColorRect, "fill": ColorRect}；调用方按数值比例设置 fill.size.x（0 ~ width-2）
func _make_mini_bar(width: int, fill_color: Color) -> Dictionary:
	var bg := ColorRect.new()
	bg.custom_minimum_size = Vector2(width, 8)
	bg.color = Color(0.06, 0.06, 0.08)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := ColorRect.new()
	fill.position = Vector2(1, 1)
	fill.size = Vector2(width - 2, 6)
	fill.color = fill_color
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(fill)
	return {"bg": bg, "fill": fill}


## 信息面板分隔线（暗色横线）
func _make_info_separator() -> HSeparator:
	var sep := HSeparator.new()
	sep.add_theme_color_override("separator", Color(0.30, 0.33, 0.30))
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep


## 更新右侧角色信息面板（紧凑卡片式）：名称/职业/迷你血蓝条/属性两行三列/主动行/被动芯片/已行动状态
## 每次调用全量重建可变内容（主动行标签、被动芯片先清空再填充），无缓存无累加
func _update_info_panel(u: Unit) -> void:
	if u == null or not is_instance_valid(u) or info_panel == null:
		return
	info_unit = u
	# 空提示让位，内容行统一显示
	info_empty.visible = false
	for row: Control in info_rows:
		row.visible = true
	# 名称（队伍色）+ 等级（class 制单位才显示等级）
	info_name.text = u.unit_name
	var team_color := Color(0.45, 0.65, 1.0) if u.team == TEAM_PLAYER else Color(1.0, 0.45, 0.4)
	info_name.add_theme_color_override("font_color", team_color)
	info_level.text = "Lv.%d" % u.level if u.cls_name != "" else ""
	# 职业行：class 制单位"职业 · 队伍"，手动数值单位只显示队伍
	var team_name := "玩家" if u.team == TEAM_PLAYER else "敌人"
	info_class.text = "%s · %s" % [u.cls_name, team_name] if u.cls_name != "" else team_name
	# HP 迷你条：填充宽 = 条内宽 × 血量比例，数字贴条右端
	info_hp_fill.size.x = (INFO_BAR_W - 2) * clampf(float(u.hp) / max(1, u.max_hp), 0.0, 1.0)
	info_hp_text.text = "%d/%d" % [u.hp, u.max_hp]
	# MP 行：max_mp=0 的敌人显示"—"且条清空；否则填充 + 数字 + 回蓝提示
	if u.max_mp > 0:
		info_mp_fill.size.x = (INFO_BAR_W - 2) * clampf(float(u.mp) / max(1, u.max_mp), 0.0, 1.0)
		info_mp_text.text = "%d/%d · 回合+%d" % [u.mp, u.max_mp, _mp_regen_amount(u)]
	else:
		info_mp_fill.size.x = 0.0
		info_mp_text.text = "—"
	# 属性两行三列（14px 紧凑排）
	info_stats1.text = "攻 %d　防 %d　技 %d" % [u.atk, u.def, u.skill]
	info_stats2.text = "速 %d　移动 %d　射程 %d" % [u.speed, u.move, u.range]
	# 主动技能：清空容器后每主动一行（首行带"主动"前缀，后续缩进对齐），行 tooltip = desc
	for child: Node in info_active_vbox.get_children():
		child.queue_free()
	var active_count := 0
	for sid: Variant in u.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) == "passive":
			continue
		var scost: int = int(sdef.get("mp_cost", 0))
		var cd: int = int(u.cooldowns.get(sid, 0))
		var prefix := "主动　" if active_count == 0 else "　　　"
		active_count += 1
		var line := Label.new()
		line.text = "%s%s　MP%d · %s" % [prefix, str(sdef.get("name", sid)), scost,
			"可使用" if cd <= 0 else "冷却%d" % cd]
		line.add_theme_font_size_override("font_size", 13)
		line.tooltip_text = str(sdef.get("desc", ""))
		line.mouse_filter = Control.MOUSE_FILTER_PASS  # 允许悬停出 tooltip，不拦截棋盘点击
		info_active_vbox.add_child(line)
	if active_count == 0:
		var no_active := Label.new()
		no_active.text = "主动　无"
		no_active.add_theme_font_size_override("font_size", 13)
		no_active.mouse_filter = Control.MOUSE_FILTER_IGNORE
		info_active_vbox.add_child(no_active)
	# 被动芯片：清空后每被动一个独立 tooltip 芯片（名称首字 14px，琥珀底）
	for child: Node in info_chip_box.get_children():
		child.queue_free()
	var passive_count := 0
	for sid: Variant in u.skills:
		if not skill_defs.has(sid):
			continue
		var sdef: Dictionary = skill_defs[sid]
		if str(sdef.get("type", "active")) != "passive":
			continue
		passive_count += 1
		var sname := str(sdef.get("name", sid))
		var chip := PanelContainer.new()
		chip.custom_minimum_size = Vector2(18, 18)
		var chip_style := StyleBoxFlat.new()
		chip_style.bg_color = Color(0.85, 0.62, 0.20)  # 琥珀色 = 技能类型色
		chip.add_theme_stylebox_override("panel", chip_style)
		# 每芯片独立 tooltip：名称 / 效果摘要 / desc 三行
		chip.tooltip_text = "%s\n%s\n%s" % [sname, _skill_effect_summary(sdef), str(sdef.get("desc", ""))]
		var chip_char := Label.new()
		chip_char.text = sname.substr(0, 1)  # 技能名首字
		chip_char.add_theme_font_size_override("font_size", 14)
		chip_char.add_theme_color_override("font_color", Color(0.12, 0.09, 0.04))
		chip_char.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		chip_char.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		chip_char.set_anchors_preset(Control.PRESET_FULL_RECT)
		chip_char.mouse_filter = Control.MOUSE_FILTER_PASS
		chip.add_child(chip_char)
		info_chip_box.add_child(chip)
	info_passive_label.text = "被动" if passive_count > 0 else "被动　无"
	# 已行动状态：仅己方且已行动显示（橙色小字）
	info_status.visible = (u.team == TEAM_PLAYER and u.moved)
	info_status.text = "状态：已行动"


## 构建战斗预估面板的单侧卡片（Panel，非容器，子节点手动布局）：
## 名称 18px（队伍色）/ 攻防 14px / "HP x → y" 文字 / 160x14 自绘 HP 条 / 伤害标签 16px / 击杀徽章
## 返回部件字典：panel/style/name/stats/hp_text/bar/remain/dmg_seg/dmg_label/badge
func _build_forecast_card() -> Dictionary:
	var card := Panel.new()
	card.custom_minimum_size = Vector2(240, 130)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.10, 0.12, 0.10, 0.9)
	st.set_border_width_all(2)
	st.border_color = Color(0.35, 0.35, 0.35)
	card.add_theme_stylebox_override("panel", st)

	var name_l := Label.new()
	name_l.position = Vector2(10, 6)
	name_l.add_theme_font_size_override("font_size", 18)
	name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(name_l)

	var stats_l := Label.new()
	stats_l.position = Vector2(10, 34)
	stats_l.add_theme_font_size_override("font_size", 14)
	stats_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(stats_l)

	var hp_text := Label.new()
	hp_text.position = Vector2(10, 56)
	hp_text.add_theme_font_size_override("font_size", 15)
	hp_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(hp_text)

	# HP 条：底色深灰，上面叠 预计剩余（绿）与 本次扣除（橙）两段 ColorRect
	var bar := Control.new()
	bar.position = Vector2(10, 82)
	bar.size = Vector2(160, 14)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(bar)
	var bg := ColorRect.new()
	bg.color = Color(0.16, 0.16, 0.16)
	bg.size = bar.size
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(bg)
	var remain := ColorRect.new()
	remain.color = Color(0.35, 0.78, 0.35)
	remain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(remain)
	var dmg_seg := ColorRect.new()
	dmg_seg.color = Color(0.95, 0.55, 0.15)
	dmg_seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(dmg_seg)

	# 伤害标签：HP 条下方一行 16px（"受到 X 点伤害/反击" / "无反击" / "恢复 X 点" / 击杀金色）
	var dmg_label := Label.new()
	dmg_label.position = Vector2(10, 102)
	dmg_label.add_theme_font_size_override("font_size", 16)
	dmg_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(dmg_label)

	# 击杀徽章：金色大字，默认隐藏，贴卡片右上角
	var badge := Label.new()
	badge.text = "击杀！"
	badge.position = Vector2(168, 2)
	badge.add_theme_font_size_override("font_size", 20)
	badge.add_theme_color_override("font_color", Color(1.0, 0.82, 0.25))
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.visible = false
	card.add_child(badge)

	return {"panel": card, "style": st, "name": name_l, "stats": stats_l,
		"hp_text": hp_text, "bar": bar, "remain": remain, "dmg_seg": dmg_seg,
		"dmg_label": dmg_label, "badge": badge}


func _setup_ui() -> void:
	ui_layer = CanvasLayer.new()
	add_child(ui_layer)

	# 顶部操作提示（相当于标题栏附近）；MOUSE_FILTER_IGNORE 避免吃掉棋盘点击
	hint_label = Label.new()
	hint_label.text = HINT_BASE
	hint_label.add_theme_font_size_override("font_size", 14)
	hint_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	hint_label.position = Vector2(-330, 8)
	hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(hint_label)

	# 当前回合指示（带回合计数，初始第 1 回合，构建完成后 _ready 会再刷新一次）
	turn_label = Label.new()
	turn_label.text = "当前回合：玩家 · 第1回合"
	turn_label.add_theme_font_size_override("font_size", 16)
	turn_label.position = Vector2(12, 36)
	turn_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(turn_label)

	# 结束回合按钮（真按钮，保持 STOP 以接收点击）
	end_turn_button = Button.new()
	end_turn_button.text = "结束回合"
	end_turn_button.position = Vector2(12, 64)
	end_turn_button.pressed.connect(_on_end_turn_pressed)
	ui_layer.add_child(end_turn_button)

	# 存档按钮（Stage 2.4）：保存当前战斗快照 / 从存档重开；busy（敌人回合）与终局期间禁用
	save_button = Button.new()
	save_button.text = "保存"
	save_button.position = Vector2(12, 94)
	save_button.pressed.connect(_on_save_pressed)
	ui_layer.add_child(save_button)

	load_button = Button.new()
	load_button.text = "读取"
	load_button.position = Vector2(12, 122)
	load_button.pressed.connect(_on_load_pressed)
	ui_layer.add_child(load_button)

	# 屏幕中央信息（胜利/失败/错误）
	message_label = Label.new()
	message_label.add_theme_font_size_override("font_size", 40)
	message_label.set_anchors_preset(Control.PRESET_CENTER)
	message_label.position = Vector2(-140, -40)
	message_label.visible = false
	message_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(message_label)

	# 右侧角色信息面板（紧凑卡片式，参考天地劫角色信息界面）
	# VBox 容器重排：标题 / 名称+等级 / 职业·队伍 / 迷你血蓝条 / 属性两行三列 / 主动行 / 被动芯片 / 已行动状态
	# 布局控件全部 MOUSE_FILTER_IGNORE（不挡棋盘点击）；仅 tooltip 控件用 PASS（悬停提示且不吞点击）
	# 左缘 x=920：预估面板右缘约 916，错开 4px 不重叠
	info_panel = PanelContainer.new()
	info_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	info_panel.position = Vector2(-232, 8)
	info_panel.custom_minimum_size = Vector2(236, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.10, 0.08, 0.78)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	info_panel.add_theme_stylebox_override("panel", style)
	info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 卡片整体不挡点击
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_panel.add_child(vbox)
	var title := Label.new()
	title.text = "角色信息"
	title.add_theme_font_size_override("font_size", 15)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(title)
	# 名称行：名称（队伍色 18px，扩展占位）+ 等级（灰 14px 右对齐）
	var name_row := HBoxContainer.new()
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_name = Label.new()
	info_name.add_theme_font_size_override("font_size", 18)
	info_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_row.add_child(info_name)
	info_level = Label.new()
	info_level.add_theme_font_size_override("font_size", 14)
	info_level.add_theme_color_override("font_color", Color(0.62, 0.65, 0.62))
	info_level.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_row.add_child(info_level)
	vbox.add_child(name_row)
	info_rows.append(name_row)
	# 职业 · 队伍（灰 14px）
	info_class = Label.new()
	info_class.add_theme_font_size_override("font_size", 14)
	info_class.add_theme_color_override("font_color", Color(0.62, 0.65, 0.62))
	info_class.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(info_class)
	info_rows.append(info_class)
	# HP 行：迷你条（绿）+ 数字贴条右端
	var hp_row := HBoxContainer.new()
	hp_row.add_theme_constant_override("separation", 6)
	hp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hp_bar := _make_mini_bar(INFO_BAR_W, Color(0.35, 0.80, 0.35))
	info_hp_fill = hp_bar["fill"]
	hp_row.add_child(hp_bar["bg"])
	info_hp_text = Label.new()
	info_hp_text.add_theme_font_size_override("font_size", 12)
	info_hp_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_row.add_child(info_hp_text)
	vbox.add_child(hp_row)
	info_rows.append(hp_row)
	# MP 行：迷你条（蓝）+ 数字与回蓝提示；敌人（max_mp=0）由填充逻辑显示"—"
	var mp_row := HBoxContainer.new()
	mp_row.add_theme_constant_override("separation", 6)
	mp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mp_bar := _make_mini_bar(INFO_BAR_W, Color(0.30, 0.55, 1.00))
	info_mp_fill = mp_bar["fill"]
	mp_row.add_child(mp_bar["bg"])
	info_mp_text = Label.new()
	info_mp_text.add_theme_font_size_override("font_size", 12)
	info_mp_text.add_theme_color_override("font_color", Color(0.62, 0.65, 0.62))
	info_mp_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mp_row.add_child(info_mp_text)
	vbox.add_child(mp_row)
	info_rows.append(mp_row)
	# 分隔线 + 属性两行三列
	vbox.add_child(_make_info_separator())
	info_rows.append(vbox.get_child(vbox.get_child_count() - 1))
	info_stats1 = Label.new()
	info_stats1.add_theme_font_size_override("font_size", 14)
	info_stats1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(info_stats1)
	info_rows.append(info_stats1)
	info_stats2 = Label.new()
	info_stats2.add_theme_font_size_override("font_size", 14)
	info_stats2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(info_stats2)
	info_rows.append(info_stats2)
	vbox.add_child(_make_info_separator())
	info_rows.append(vbox.get_child(vbox.get_child_count() - 1))
	# 主动技能行容器（_update_info_panel 动态填充，每主动一行）
	info_active_vbox = VBoxContainer.new()
	info_active_vbox.add_theme_constant_override("separation", 2)
	info_active_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(info_active_vbox)
	info_rows.append(info_active_vbox)
	# 被动行：前缀标签 + 芯片盒（芯片间距 4px）
	var passive_row := HBoxContainer.new()
	passive_row.add_theme_constant_override("separation", 6)
	passive_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_passive_label = Label.new()
	info_passive_label.add_theme_font_size_override("font_size", 13)
	info_passive_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	passive_row.add_child(info_passive_label)
	info_chip_box = HBoxContainer.new()
	info_chip_box.add_theme_constant_override("separation", 4)
	info_chip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	passive_row.add_child(info_chip_box)
	vbox.add_child(passive_row)
	info_rows.append(passive_row)
	# 已行动状态（橙色小字，默认隐藏）
	info_status = Label.new()
	info_status.add_theme_font_size_override("font_size", 13)
	info_status.add_theme_color_override("font_color", Color(1.0, 0.65, 0.25))
	info_status.visible = false
	info_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(info_status)
	info_rows.append(info_status)
	# 未选中提示（默认只显示它）
	info_empty = Label.new()
	info_empty.text = "点击任意单位查看属性"
	info_empty.add_theme_font_size_override("font_size", 13)
	info_empty.add_theme_color_override("font_color", Color(0.62, 0.65, 0.62))
	info_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(info_empty)
	# 初始：内容行全部隐藏，只留空提示
	for row: Control in info_rows:
		row.visible = false
	ui_layer.add_child(info_panel)

	# 战斗预估面板（天地劫式，顶部居中三栏：攻击方 | 伤害结算 | 受击方）
	# 整体 mouse_filter=IGNORE：只读不写，不拦截 _unhandled_input 的棋盘点击
	forecast_panel = PanelContainer.new()
	forecast_panel.visible = false
	forecast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 面板只读，不吃鼠标事件
	forecast_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	forecast_panel.position = Vector2(-340, 36)  # 下移避让顶部 hint_label（y8~28 区间）
	var fc_style := StyleBoxFlat.new()
	fc_style.bg_color = Color(0.05, 0.06, 0.05, 0.85)
	fc_style.content_margin_left = 14
	fc_style.content_margin_right = 14
	fc_style.content_margin_top = 10
	fc_style.content_margin_bottom = 10
	forecast_panel.add_theme_stylebox_override("panel", fc_style)
	var fc_hbox := HBoxContainer.new()
	fc_hbox.add_theme_constant_override("separation", 16)
	fc_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	forecast_panel.add_child(fc_hbox)

	# 左卡：攻击方；右卡：受击方（由 _build_forecast_card 统一构建）
	fc_atk_card = _build_forecast_card()
	fc_hbox.add_child(fc_atk_card["panel"])

	# 中栏：第一行 "VS" 标志（22px 灰白）；第二行 fc_info（16px，aoe 命中预览等补充文字，默认隐藏）
	var fc_mid := VBoxContainer.new()
	fc_mid.custom_minimum_size = Vector2(120, 130)
	fc_mid.alignment = BoxContainer.ALIGNMENT_CENTER
	fc_mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc_hbox.add_child(fc_mid)
	fc_vs = Label.new()
	fc_vs.text = "VS"
	fc_vs.add_theme_font_size_override("font_size", 22)
	fc_vs.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	fc_vs.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fc_vs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc_mid.add_child(fc_vs)
	fc_info = Label.new()
	fc_info.add_theme_font_size_override("font_size", 16)
	fc_info.add_theme_color_override("font_color", Color(0.92, 0.92, 0.88))
	fc_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fc_info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc_info.visible = false
	fc_mid.add_child(fc_info)
	# 命中率（灰白 14px）/ 暴击率（橙 14px）：伤害类预估显示，治疗隐藏
	fc_hit = Label.new()
	fc_hit.add_theme_font_size_override("font_size", 14)
	fc_hit.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	fc_hit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fc_hit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc_hit.visible = false
	fc_mid.add_child(fc_hit)
	fc_crit = Label.new()
	fc_crit.add_theme_font_size_override("font_size", 14)
	fc_crit.add_theme_color_override("font_color", Color(1.0, 0.62, 0.15))
	fc_crit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fc_crit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fc_crit.visible = false
	fc_mid.add_child(fc_crit)

	fc_def_card = _build_forecast_card()
	fc_hbox.add_child(fc_def_card["panel"])
	ui_layer.add_child(forecast_panel)

	# COMMAND 状态指令菜单：攻击 / 技能 / 待机；与技能子菜单共用面板，内容动态切换
	# 按钮保持 STOP（点菜单与点棋盘天然区分）
	command_panel = PanelContainer.new()
	command_panel.visible = false
	command_panel.custom_minimum_size = Vector2(120, 0)
	var menu_style := StyleBoxFlat.new()
	menu_style.bg_color = Color(0.08, 0.10, 0.08, 0.85)
	menu_style.content_margin_left = 8
	menu_style.content_margin_right = 8
	menu_style.content_margin_top = 6
	menu_style.content_margin_bottom = 6
	command_panel.add_theme_stylebox_override("panel", menu_style)
	var menu_vbox := VBoxContainer.new()
	command_vbox = menu_vbox
	command_panel.add_child(menu_vbox)
	# 四个常驻按钮：先建好不在树中，由 _switch_menu_content 按模式挂到 command_vbox
	attack_button = Button.new()
	attack_button.text = "攻击"
	attack_button.add_theme_font_size_override("font_size", 16)
	attack_button.pressed.connect(_on_attack_command_pressed)
	skill_button = Button.new()
	skill_button.text = "技能"
	skill_button.add_theme_font_size_override("font_size", 16)
	skill_button.pressed.connect(_on_skill_menu_pressed)
	wait_button = Button.new()
	wait_button.text = "待机"
	wait_button.add_theme_font_size_override("font_size", 16)
	wait_button.pressed.connect(_on_wait_pressed)
	back_button = Button.new()
	back_button.text = "返回"
	back_button.add_theme_font_size_override("font_size", 16)
	back_button.pressed.connect(_on_skill_menu_back)
	ui_layer.add_child(command_panel)
