class_name SaveSystem
extends Node
## 存档系统（Step 2.6 前半从 main.gd 迁出）：战斗快照序列化 / 读取、通关进度、读档状态恢复、存读按钮回调。
## 经 main 引用读写全部状态（turn_no/game_over/winner/busy/board/units/game_manager/UI），自身只持
## 存档格式常量与文件 I/O——存档格式变更只改本文件（版本迁移钩子挂 SAVE_VERSION，见阶段 5）。
##
## 存档为完全自包含的单文件 JSON：version + saved_at + battle 段 + progress 段。
## battle 段 = 棋盘快照（grid/terrains/level_name/level_path）+ 回合状态 + 全部存活单位最终结算值，
## 读档直建单位、不再重算职业公式与被动，保证存读严格一致；
## progress 段 = 通关标记（玩家胜利时去重写入）。
## user:// 在 Windows 下解析到 %APPDATA%\Godot\app_userdata\<项目名>\savegame.json（项目名以 project.godot 的 config/name 为准）。

const SAVE_PATH := "user://savegame.json"
const SAVE_VERSION := 5  # 存档结构版本号：读档时经迁移钩子逐版本升级，不匹配且不可迁移则拒绝读取
# 版本史：v1 = 初版快照（早期档可能缺 size/sprite_id 等单位字段）；
#         v2 = 战役化（battle.level_path 语义不变，单位字段缺省补全收进迁移钩子）；
#         v3 = 属性重命名：单位 "skill"（技）→ "technique"（技巧），逐单位改键（2026-10-29）；
#         v4 = 移除"速"属性：逐单位删除 "speed" 键（2026-10-29）；
#         v5 = buff 系统（阶段 B）：单位新增 "buffs" 数组 [{buff, remaining, source}]，旧档置空

var main: Main


## 序列化当前战斗状态并写入存档；成功后在顶部提示追加"已保存 HH:MM:SS"
## 仅在玩家回合可操作时可达（保存按钮在 busy / game_over 时禁用）
func save_game() -> void:
	# 地形序列化走 board.serialize_terrains（Stage 2.6）：union terrains + heights，h>1 输出 "type#h"
	var terrains_serial: Dictionary = main.board.serialize_terrains()
	var unit_arr: Array = []
	for u: Unit in main.units:
		if not is_instance_valid(u):
			continue
		var cell := main.board.world_to_grid(u.position)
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
			"technique": u.technique,
			"skills": u.skills.duplicate(),
			"cooldowns": u.cooldowns.duplicate(),
			"moved": u.moved,
			"mp_regen_bonus": u.mp_regen_bonus,
			"buffs": _serialize_buffs(u),
		})
	var cur := "player"
	if main.game_manager != null:
		if main.game_manager.current == GameManager.Turn.ENEMY:
			cur = "enemy"
		elif main.game_manager.current == GameManager.Turn.OVER:
			cur = "over"
	var battle := {
		"grid_width": main.board.grid_width,
		"grid_height": main.board.grid_height,
		"cell_size": main.board.cell_size,
		"terrains": terrains_serial,
		"level_name": main.level_name,
		"level_path": main.level_path,
		"ai_profile": main.ai_profile_id,
		"turn_no": main.game_manager.turn_no,
		"current_turn": cur,
		"game_over": main.game_manager.game_over,
		"winner": main.game_manager.winner,
		"units": unit_arr,
	}
	var save := {
		"version": SAVE_VERSION,
		"saved_at": Time.get_datetime_string_from_system(),
		"battle": battle,
		"progress": read_progress(),
	}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_error("存档写入失败: " + SAVE_PATH)
		main._hint_extra = " · 存档写入失败"
		main.hud.compose_hint(main._hint_extra)
		return
	f.store_string(JSON.stringify(save, "  "))
	f.close()
	main._hint_extra = " · 已保存 " + save["saved_at"].substr(11, 8)
	main.hud.compose_hint(main._hint_extra)


## 保存按钮回调：busy（移动补间/敌人回合）或 game_over 时禁用，由按钮 disabled 保证，这里再兜底
func on_save_pressed() -> void:
	if main.busy or main.game_manager.game_over:
		return
	save_game()


## 读取按钮回调：无档给提示；有档则置读档标志并重载当前场景，新实例在 _ready 里走读档构建
func on_load_pressed() -> void:
	if main.busy:
		return
	if not FileAccess.file_exists(SAVE_PATH):
		main._hint_extra = " · 没有存档"
		main.hud.compose_hint(main._hint_extra)
		return
	Main.pending_load = true
	main.get_tree().reload_current_scene()


## 从存档读取 battle 段；无文件 / 版本不可迁移 / 解析失败返回 {}（调用方回退正常开局）
## 版本迁移（阶段 5b）：match 逐版本升级，今后每次存档结构变更 = 版本号 +1 + 新增一个
## _migrate_vN_to_vN+1，旧档永远可读；未知版本拒绝读取
func load_battle_from_save() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return {}
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("存档解析失败: " + SAVE_PATH)
		return {}
	match int(data.get("version", 0)):
		1:
			_migrate_v1_to_v2(data)
			_migrate_v2_to_v3(data)
			_migrate_v3_to_v4(data)
			_migrate_v4_to_v5(data)
		2:
			_migrate_v2_to_v3(data)
			_migrate_v3_to_v4(data)
			_migrate_v4_to_v5(data)
		3:
			_migrate_v3_to_v4(data)
			_migrate_v4_to_v5(data)
		4:
			_migrate_v4_to_v5(data)
		SAVE_VERSION:
			pass
		_:
			push_warning("存档版本不符（%s ≠ %d），无法读取" % [str(data.get("version")), SAVE_VERSION])
			return {}
	var battle: Dictionary = data.get("battle", {})
	if battle.is_empty():
		push_warning("存档缺少 battle 段: " + SAVE_PATH)
		return {}
	return battle


## v1 → v2 迁移（阶段 5b）：旧档缺省字段在此显式补默认值，单位读档代码不再散落兼容分支。
## 当前清单：size 缺省 1（旧档无体型概念）、sprite_id 缺省 ""（旧档无贴图基名，读档后色块回退）
func _migrate_v1_to_v2(save: Dictionary) -> void:
	var battle: Dictionary = save.get("battle", {})
	for u: Variant in battle.get("units", []):
		if typeof(u) != TYPE_DICTIONARY:
			continue
		var ud: Dictionary = u
		ud["size"] = clampi(int(ud.get("size", 1)), 1, 3)
		ud["sprite_id"] = str(ud.get("sprite_id", ""))
	save["version"] = 2


## v2 → v3 迁移（2026-10-29）：属性重命名 技(skill) → 技巧(technique)，逐单位改键；无该字段的单位跳过
func _migrate_v2_to_v3(save: Dictionary) -> void:
	var battle: Dictionary = save.get("battle", {})
	for u: Variant in battle.get("units", []):
		if typeof(u) != TYPE_DICTIONARY:
			continue
		var ud: Dictionary = u
		if not ud.has("technique") and ud.has("skill"):
			ud["technique"] = ud["skill"]
			ud.erase("skill")
	save["version"] = 3


## v3 → v4 迁移（2026-10-29）：移除"速"属性（无命中博弈后失效），逐单位删除 "speed" 键
func _migrate_v3_to_v4(save: Dictionary) -> void:
	var battle: Dictionary = save.get("battle", {})
	for u: Variant in battle.get("units", []):
		if typeof(u) != TYPE_DICTIONARY:
			continue
		(u as Dictionary).erase("speed")
	save["version"] = 4


## v4 → v5 迁移（2026-10-29，阶段 B）：单位新增 "buffs" 数组（旧档无 buff 概念，置空）
func _migrate_v4_to_v5(save: Dictionary) -> void:
	var battle: Dictionary = save.get("battle", {})
	for u: Variant in battle.get("units", []):
		if typeof(u) != TYPE_DICTIONARY:
			continue
		(u as Dictionary)["buffs"] = []
	save["version"] = 5


## 单位 buff 序列化：只存 id/remaining/source，修正数值读档后经 buff_defs 现查
func _serialize_buffs(u: Unit) -> Array:
	var out: Array = []
	for b: BattleBuff in u.buffs:
		out.append({"buff": b.id, "remaining": b.remaining, "source": b.source})
	return out


## 读取 progress 段；无档 / 无 progress 段 / 解析失败一律返回空通关列表（开局与保存共用）
func read_progress() -> Dictionary:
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
func record_progress() -> void:
	var levels: Array = read_progress()["cleared_levels"]
	if not levels.has(main.level_path):
		levels.append(main.level_path)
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


## 读档后的回合/终局状态恢复：回合状态经 GameManager.restore 一次写全（阶段 3）；
## 终局画面复现、交互清零（_reset_interaction + busy=false）仍在此
func restore_battle_state(data: Dictionary) -> void:
	main.game_manager.restore(str(data.get("current_turn", "player")),
		int(data.get("turn_no", 1)), str(data.get("winner", "")),
		bool(data.get("game_over", false)))
	main.hud.refresh_turn_label()
	if main.game_manager.game_over:
		# 终局存档：直接复现终局画面与冻结态（终局时保存按钮已禁用，此分支仅供调试直存）
		main.hud.message_label.text = "玩家胜利！" if main.game_manager.winner == main.TEAM_PLAYER else "敌人胜利！"
		main.hud.message_label.visible = true
		main.hud.end_turn_button.disabled = true
		main.hud.save_button.disabled = true
		return
	# current_turn 照字段恢复（UI 在敌人回合 busy 时禁保存，正常存档恒为 "player"）；
	# 敌人回合存档恢复意义有限：状态机照置 ENEMY，但 AI 不会重跑，详见手册已知限制
	main._reset_interaction()
	main.busy = false
	# 读档单位按存档时的行动标记恢复可操作状态，按钮可用性随状态机
	main.hud.end_turn_button.disabled = main.game_manager.current != GameManager.Turn.PLAYER
