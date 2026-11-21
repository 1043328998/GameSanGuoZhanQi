class_name SaveSystem
extends Node
## 存档系统（Step 2.6 前半从 main.gd 迁出）：战斗快照序列化 / 读取、通关进度、读档状态恢复。
## 经 main 引用读写全部状态（turn_no/game_over/winner/busy/board/units/game_manager/UI），自身只持
## 存档格式常量与文件 I/O——存档格式变更只改本文件（版本迁移钩子挂 SAVE_VERSION，见阶段 5）。
##
## 2026-11-01 存读档列表化：战斗快照存槽位文件 user://save_slots/slot_N.json（N=1..MAX_SLOTS，
## 结构 = version + saved_at + battle 段，与旧单存档同构）；SAVE_PATH（savegame.json）退化为
## 全局进度容器（只留 progress 段 = 通关标记，旧版兼任战斗存档的 battle 段由 _migrate_legacy_save
## 自动迁移到槽位 1）。battle 段 = 棋盘快照（grid/terrains/level_name/level_path）+ 回合状态 +
## 全部存活单位最终结算值，读档直建单位、不再重算职业公式与被动，保证存读严格一致。
## 面板/按钮接线在 ui/slots_panel.gd；读档分发经 Main.pending_load_path（static）+ 场景重载。
## user:// 在 Windows 下解析到 %APPDATA%\Godot\app_userdata\<项目名>\（项目名以 project.godot 的 config/name 为准）。

const SAVE_PATH := "user://savegame.json"
# 存档槽（2026-11-01 存读档列表化）：战斗快照存 user://save_slots/slot_N.json（N=1..MAX_SLOTS），
# SAVE_PATH 退化为全局进度容器（只留 progress 段；旧版兼任战斗存档，见 _migrate_legacy_save 自动迁移）
const SLOTS_DIR := "user://save_slots/"
const MAX_SLOTS := 8
const GM_SETTINGS_PATH := "user://gm_debug.json"  # GM 调试设置（默认启动关卡等）：独立于存档，不触碰存档版本
const UI_SETTINGS_PATH := "user://ui_settings.json"  # 界面设置（信息抽屉尺度等）：独立于存档与 GM 设置
const SAVE_VERSION := 5  # 存档结构版本号：读档时经迁移钩子逐版本升级，不匹配且不可迁移则拒绝读取
# 版本史：v1 = 初版快照（早期档可能缺 size/sprite_id 等单位字段）；
#         v2 = 战役化（battle.level_path 语义不变，单位字段缺省补全收进迁移钩子）；
#         v3 = 属性重命名：单位 "skill"（技）→ "technique"（技巧），逐单位改键（2026-10-29）；
#         v4 = 移除"速"属性：逐单位删除 "speed" 键（2026-10-29）；
#         v5 = buff 系统（阶段 B）：单位新增 "buffs" 数组 [{buff, remaining, source}]，旧档置空

var main: Main


## 槽位 N 的文件路径（1 起；越界由调用方 clamp 到 1..MAX_SLOTS）
static func slot_path(slot: int) -> String:
	return SLOTS_DIR + "slot_%d.json" % slot


## 序列化当前战斗状态并写入指定槽位；成功后在顶部提示追加"槽位N 已保存 HH:MM:SS"
## 仅在玩家回合可操作时可达（保存按钮在 busy / game_over 时禁用，面板层再兜底）；
## 布阵相位（2026-11-15）期间拒绝保存：单位未全部入场，存出"半场没摆完"的怪档
func save_game(slot := 1) -> void:
	if main != null and main.deploy_panel != null:
		push_warning("布阵阶段未确认，禁止保存")
		return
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
			"character": u.character_id,
			"sprite_id": u.sprite_id,
			"portrait": u.portrait,
			"size": u.size,
			"level": u.level,
			"x": cell.x,
			"y": cell.y,
			"hp": u.hp,
			"max_hp": u.max_hp,
			"shield": u.shield,
			"mp": u.mp,
			"max_mp": u.max_mp,
			"mp_regen": u.mp_regen,
			"atk": u.atk,
			"def": u.def,
			"move": u.move,
			"range": u.range,
			"range_pattern": u.range_pattern,
			"technique": 0,  # 暴击体系已移除，占位写 0 免 bump 存档版本（2026-11-20 读档忽略该键）
			"skills": u.skills.duplicate(),
			"talents": u.talents.duplicate(),
			"passives": u.passives.duplicate(),  # 被动技能（2026-11-21 天赋/被动分归属；旧档无此键读回空字典）
			"cooldowns": u.cooldowns.duplicate(),
			"moved": u.moved,
			"mp_regen_bonus": u.mp_regen_bonus,
			"hp_regen": u.hp_regen,
			"evil_genius_stacks": u.evil_genius_stacks,
			"death_save_used": u.death_save_used,
			"raid_cooldown": u.raid_cooldown,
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
	var slot_n := clampi(slot, 1, MAX_SLOTS)
	_ensure_slots_dir()
	var path := slot_path(slot_n)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("存档写入失败: " + path)
		main._hint_extra = " · 存档写入失败"
		main.hud.compose_hint(main._hint_extra)
		return
	f.store_string(JSON.stringify(save, "  "))
	f.close()
	main._hint_extra = " · 槽位%d 已保存 " % slot_n + save["saved_at"].substr(11, 8)
	main.hud.compose_hint(main._hint_extra)


## 槽位目录不存在则创建（user:// 首访时无此目录，FileAccess.WRITE 不会自动建目录）
static func _ensure_slots_dir() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SLOTS_DIR))


## 存档槽列表（供 SlotsPanel 渲染）：逐槽读取元数据（时间/关卡/回合/存活数），
## 不解析单位明细——槽文件最大也就几十 KB，整文件 parse 一次足够快。
## 返回 8 项定长数组（与槽位号一一对应），每项：
## {slot, path, exists, valid, saved_at, level_name, turn_no, player_count, enemy_count}
## valid=false = 文件在但 JSON 损坏/无 battle 段（仍可被覆盖保存或删除）
func list_slots() -> Array[Dictionary]:
	_migrate_legacy_save()
	_ensure_slots_dir()
	var out: Array[Dictionary] = []
	for i in range(1, MAX_SLOTS + 1):
		var info := {"slot": i, "path": slot_path(i), "exists": false, "valid": false,
			"saved_at": "", "level_name": "", "turn_no": 0,
			"player_count": 0, "enemy_count": 0}
		if FileAccess.file_exists(info["path"]):
			info["exists"] = true
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(info["path"]))
			if parsed is Dictionary and not (parsed as Dictionary).get("battle", {}).is_empty():
				var battle: Dictionary = (parsed as Dictionary)["battle"]
				info["valid"] = true
				info["saved_at"] = str((parsed as Dictionary).get("saved_at", ""))
				info["level_name"] = str(battle.get("level_name", ""))
				info["turn_no"] = int(battle.get("turn_no", 0))
				for u: Variant in battle.get("units", []):
					if typeof(u) == TYPE_DICTIONARY:
						if str((u as Dictionary).get("team", "")) == "player":
							info["player_count"] += 1
						else:
							info["enemy_count"] += 1
		out.append(info)
	return out


## 旧版单存档自动迁移：savegame.json 若还带 battle 段（旧版战斗存档兼任格式），
## 且槽位 1 空闲 → 整体搬到槽位 1（版本号随文件走，读取时照常过迁移钩子），
## 并剥掉 savegame.json 的 battle 段（progress 保留，读档入口从此只认槽位文件）。
## 幂等：槽位 1 被占用或无 battle 段都是零操作
func _migrate_legacy_save() -> void:
	if FileAccess.file_exists(slot_path(1)) or not FileAccess.file_exists(SAVE_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if not parsed is Dictionary:
		return
	var battle: Dictionary = (parsed as Dictionary).get("battle", {})
	if battle.is_empty():
		return
	_ensure_slots_dir()
	var slot_file := {
		"version": (parsed as Dictionary).get("version", SAVE_VERSION),
		"saved_at": (parsed as Dictionary).get("saved_at", ""),
		"battle": battle,
	}
	var f := FileAccess.open(slot_path(1), FileAccess.WRITE)
	if f == null:
		push_error("旧档迁移写入失败: " + slot_path(1))
		return
	f.store_string(JSON.stringify(slot_file, "  "))
	f.close()
	(parsed as Dictionary).erase("battle")
	var f2 := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f2 == null:
		push_error("旧档迁移回写失败: " + SAVE_PATH)
		return
	f2.store_string(JSON.stringify(parsed, "  "))
	f2.close()


## 删除指定槽位文件；文件不存在返回 false
func delete_slot(slot: int) -> bool:
	var path := slot_path(clampi(slot, 1, MAX_SLOTS))
	if not FileAccess.file_exists(path):
		return false
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) == OK


## 从存档文件读取 battle 段；无文件 / 版本不可迁移 / 解析失败返回 {}（调用方回退正常开局）
## path 缺省 SAVE_PATH：旧版单存档路径仍可读（迁移测试与兼容入口用）；
## 生产读档走槽位文件（main 经 Main.pending_load_path 传入槽位路径）
## 版本迁移（阶段 5b）：match 逐版本升级，今后每次存档结构变更 = 版本号 +1 + 新增一个
## _migrate_vN_to_vN+1，旧档永远可读；未知版本拒绝读取
func load_battle_from_save(path := SAVE_PATH) -> Dictionary:
	if path.is_empty():
		path = SAVE_PATH  # 编程直调未传路径（未走 on_load_pressed）回退旧版单存档路径
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("存档解析失败: " + path)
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
		push_warning("存档缺少 battle 段: " + path)
		return {}
	return battle


## 保存按钮回调（系统菜单直连，槽位版）：busy/game_over/阵亡演出中 时按钮已禁用，这里再兜底——
## 兜底必须给提示：静默跳过会让玩家误以为已存，下次读档才发现存的不是这局
func on_save_pressed(slot := 1) -> void:
	if main.busy or main.dying_count() > 0 or main.game_manager.game_over:
		if main.busy:
			main._hint_extra = " · 行动结算中，稍后再存档"
		elif main.dying_count() > 0:
			main._hint_extra = " · 阵亡演出中，稍后再存档"  # 尸体延迟出列中：快照会把演出中尸体存进战场
		else:
			main._hint_extra = " · 终局后不可存档"
		main.hud.compose_hint(main._hint_extra)
		return
	save_game(slot)


## 读取按钮回调（系统菜单直连，槽位版）：先做一次旧版单存档自动迁移，再校验槽位文件、
## 置读档标志（槽位路径随标志走 static 传递）并重载场景，新实例在 _ready 里走读档构建
func on_load_pressed(slot := 1) -> void:
	if main.busy:
		main._hint_extra = " · 行动结算中，稍后再读取"
		main.hud.compose_hint(main._hint_extra)
		return
	_migrate_legacy_save()
	if not FileAccess.file_exists(slot_path(slot)):
		main._hint_extra = " · 没有存档"
		main.hud.compose_hint(main._hint_extra)
		return
	Main.pending_load = true
	Main.pending_load_path = slot_path(slot)
	main.get_tree().reload_current_scene()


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


## 单位 buff 序列化：id/remaining/source + power（DoT 快照值，读档后不重算——施加者攻击已不可考）
func _serialize_buffs(u: Unit) -> Array:
	var out: Array = []
	for b: BattleBuff in u.buffs:
		out.append({"buff": b.id, "remaining": b.remaining, "source": b.source, "power": b.power})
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


# ---------------- 布阵记忆（2026-11-18 上阵/布阵批次） ----------------
## progress.formation_memory：{关卡路径: {squad: [角色id...], assign: {"x,y": 角色id}}}。
## 复刷体验（对齐天地劫"上次布阵"）：确认开战时写入，重进同关自动带出；随 progress 全槽共享。
## 只存 id 与格子键，不存数值——角色档案/槽位仍是关卡侧真相源，档案改版旧记忆自然失效（id 不在池即丢弃）。

## 读取某关布阵记忆；无档/无记忆/字段脏返回 {}（调用方按无记忆处理）
func read_formation_memory(level_path: String) -> Dictionary:
	if level_path == "" or not FileAccess.file_exists(SAVE_PATH):
		return {}
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return {}
	var mem: Variant = (data as Dictionary).get("progress", {}).get("formation_memory", {})
	if typeof(mem) != TYPE_DICTIONARY:
		return {}
	var entry: Variant = (mem as Dictionary).get(level_path, {})
	if typeof(entry) != TYPE_DICTIONARY:
		return {}
	var squad: Array = []
	for rid: Variant in (entry as Dictionary).get("squad", []):
		if str(rid) != "" and not squad.has(str(rid)):
			squad.append(str(rid))
	var assign: Dictionary = {}
	var raw_assign: Variant = (entry as Dictionary).get("assign", {})
	if typeof(raw_assign) == TYPE_DICTIONARY:
		for k: Variant in raw_assign:
			assign[str(k)] = str(raw_assign[k])
	if squad.is_empty():
		return {}
	return {"squad": squad, "assign": assign}


## 写入某关布阵记忆（保留其余关卡与其余 progress 键）
func write_formation_memory(level_path: String, squad: Array, assign: Dictionary) -> void:
	if level_path == "":
		return
	var save: Dictionary = {}
	if FileAccess.file_exists(SAVE_PATH):
		var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
		var data = JSON.parse_string(f.get_as_text())
		if data != null and typeof(data) == TYPE_DICTIONARY:
			save = data
	var prog: Dictionary = save.get("progress", {})
	if typeof(prog) != TYPE_DICTIONARY:
		prog = {}
	var mem: Variant = prog.get("formation_memory", {})
	if typeof(mem) != TYPE_DICTIONARY:
		mem = {}
	var clean_squad: Array = []
	for rid: Variant in squad:
		if str(rid) != "" and not clean_squad.has(str(rid)):
			clean_squad.append(str(rid))
	var clean_assign: Dictionary = {}
	for k: Variant in assign:
		clean_assign[str(k)] = str(assign[k])
	(mem as Dictionary)[level_path] = {"squad": clean_squad, "assign": clean_assign}
	prog["formation_memory"] = mem
	save["version"] = SAVE_VERSION
	save["progress"] = prog
	var f2 := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f2 == null:
		push_error("布阵记忆写入失败: " + SAVE_PATH)
		return
	f2.store_string(JSON.stringify(save, "  "))
	f2.close()


## 读取 GM 调试设置全文；无文件/解析失败返回空字典（调用方按缺省处理）
func read_gm_settings() -> Dictionary:
	if not FileAccess.file_exists(GM_SETTINGS_PATH):
		return {}
	var f := FileAccess.open(GM_SETTINGS_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("GM 设置解析失败: " + GM_SETTINGS_PATH)
		return {}
	return data


## 读取 GM 默认启动关卡路径；未设置返回 ""
func read_gm_default_level() -> String:
	return str(read_gm_settings().get("default_level", ""))


## 写入/清除 GM 默认启动关卡：path 为空 = 清除设置，其余键保留
func write_gm_default_level(path: String) -> void:
	var settings := read_gm_settings()
	if path == "":
		settings.erase("default_level")
	else:
		settings["default_level"] = path
	var f := FileAccess.open(GM_SETTINGS_PATH, FileAccess.WRITE)
	if f == null:
		push_error("GM 设置写入失败: " + GM_SETTINGS_PATH)
		return
	f.store_string(JSON.stringify(settings, "  "))
	f.close()


# ---------------- 界面设置（ui_settings.json；与存档/GM 设置互不相干） ----------------

## 读取界面设置全文；无文件/解析失败返回空字典（调用方按缺省处理）
func read_ui_settings() -> Dictionary:
	if not FileAccess.file_exists(UI_SETTINGS_PATH):
		return {}
	var f := FileAccess.open(UI_SETTINGS_PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("界面设置解析失败: " + UI_SETTINGS_PATH)
		return {}
	return data


## 写入界面设置单个键（保留其余键）
func write_ui_settings_value(key: String, value: Variant) -> void:
	var settings := read_ui_settings()
	settings[key] = value
	var f := FileAccess.open(UI_SETTINGS_PATH, FileAccess.WRITE)
	if f == null:
		push_error("界面设置写入失败: " + UI_SETTINGS_PATH)
		return
	f.store_string(JSON.stringify(settings, "  "))
	f.close()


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
	# 保留 progress 其余键（布阵记忆等）：旧写法整段覆盖会清掉 formation_memory
	var prog: Dictionary = save.get("progress", {})
	if typeof(prog) != TYPE_DICTIONARY:
		prog = {}
	prog["cleared_levels"] = levels
	save["progress"] = prog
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
		# 胜负文案与 main._finish_game 同走 text_db（同一 key，杜绝两条文案路径漂移）
		var key := "ui.main.victory.player" if main.game_manager.winner == main.TEAM_PLAYER \
			else "ui.main.victory.enemy"
		main.hud.message_label.text = main.text_db.plain(key)
		main.hud.message_label.visible = true
		main.hud.end_turn_button.disabled = true
		main.hud.set_save_enabled(false)
		return
	# current_turn 照字段恢复（UI 在敌人回合 busy 时禁保存，正常存档恒为 "player"）；
	# 敌人回合存档恢复意义有限：状态机照置 ENEMY，但 AI 不会重跑，详见手册已知限制
	main._reset_interaction()
	main.busy = false
	# 读档单位按存档时的行动标记恢复可操作状态，按钮可用性随状态机
	main.hud.end_turn_button.disabled = main.game_manager.current != GameManager.Turn.PLAYER
