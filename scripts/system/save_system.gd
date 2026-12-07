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
const SAVE_VERSION := 8  # 存档结构版本号：读档时经迁移钩子逐版本升级，不匹配且不可迁移则拒绝读取
# 版本史：v1 = 初版快照（早期档可能缺 size/sprite_id 等单位字段）；
#         v2 = 战役化（battle.level_path 语义不变，单位字段缺省补全收进迁移钩子）；
#         v3 = 属性重命名：单位 "skill"（技）→ "technique"（技巧），逐单位改键（2026-10-29）；
#         v4 = 移除"速"属性：逐单位删除 "speed" 键（2026-10-29）；
#         v5 = buff 系统（阶段 B）：单位新增 "buffs" 数组 [{buff, remaining, source}]，旧档置空；
#         v6 = objectives v2（2026-11-21）：单位新增 "ref" 关卡锚点（kill_units 胜利条件定位键，旧档置空）；
#         v7 = 辎重运行态（2026-11-29 批次⑨）：battle 段新增 "supply" 段（辎重值/复阵队列/部署登记/
#              占点持有/支援点转化，序列化口径同悔棋快照，三同原则），旧档无该键 = 回 setup 默认；
#         v8 = 装备系统（2026-12-07）：单位新增 "equipped" 引用数组 + "equip_base" 基础值快照，
#              与存档/悔棋共用 serialize_battle_state；旧档补空引用、base 取当前最终值（旧档无装备）

var main: Main


## 槽位 N 的文件路径（1 起；越界由调用方 clamp 到 1..MAX_SLOTS）
static func slot_path(slot: int) -> String:
	return SLOTS_DIR + "slot_%d.json" % slot


## 战斗状态序列化（2026-11-26 悔棋批次抽出，本体在 save_game 内联逻辑原样迁移）：
## 完整 battle 段字典 = 棋盘尺寸/地貌 + 回合状态（turn_no/current_turn/winner/game_over）+
## 全部存活单位最终结算值（含 buffs 快照/冷却/天赋支撑字段/AI 字段）。
## 存档写入（save_game）与悔棋快照（battle_undo.gd）共用本出口——三同原则：能进存档的状态
## 必能被悔棋恢复，无双份序列化口径。注意：内部数组字段为浅层 duplicate，内存快照使用方
## 须对返回值 duplicate(true) 深拷贝（悔棋栈已做），直写 JSON 的存档路径不受影响
## 2026-11-26 增补视觉字段（class_id/dir/sprite_art/tier）：悔棋/读档重建单位时还原朝向与
## 贴图口径——旧档无此四键，工厂按职业名反查类定义兜底，缺省行为与增补前完全一致（免 bump 版本）
static func _facing_to_dir(f: int) -> String:
	match f:
		Unit.Facing.UP:
			return "up"
		Unit.Facing.LEFT:
			return "left"
		Unit.Facing.RIGHT:
			return "right"
		_:  # Facing.DOWN 及一切非法值
			return "down"


static func serialize_battle_state(main: Main) -> Dictionary:
	var terrains_serial: Dictionary = main.board.serialize_terrains()
	var unit_arr: Array = []
	for u: Unit in main.units:
		if not is_instance_valid(u):
			continue
		var cell := main.board.world_to_grid(u.position)
		unit_arr.append({
			"team": u.team,
			"name": u.unit_name,
			"ref": u.ref_id,  # 关卡锚点（objectives v2 kill_units 定位键，2026-11-21；存档 v6 新增）
			"class": u.cls_name,
			"class_id": u.class_id,  # 兵种 id（能力表/类定义查找 key；旧档无此键由工厂按职业名反查兜底，2026-11-26）
			"dir": _facing_to_dir(u.facing),  # 朝向（悔棋/读档重建还原；旧档无 = down，同旧行为）
			"sprite_art": u.sprite_art,  # 立绘模式 static/auto/anim（旧档无 = 按类定义/缺省 auto）
			"tier": u.tier,  # 视觉档位（旧档无 = small，同旧行为）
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
			"equipped": u.equipped.duplicate(),  # 装备实例 uid 引用（v8；悔棋/读档同口径，不重算加成）
			"equip_base": u.equip_base.duplicate(true),  # 应用装备前的基础值（v8；战中换装从此处重算）
			"cooldowns": u.cooldowns.duplicate(),
			"moved": u.moved,
			"mp_regen_bonus": u.mp_regen_bonus,
			"hp_regen": u.hp_regen,
			"evil_genius_stacks": u.evil_genius_stacks,
			"death_save_used": u.death_save_used,
			"raid_cooldown": u.raid_cooldown,
			"ai": {  # 单角色 AI（2026-11-26；旧档无此键读回 default，不 bump 版本；radius 已废弃不写）
				"type": u.ai_type,
				"point": [u.ai_point.x, u.ai_point.y],
				"area": [u.ai_area_a.x, u.ai_area_a.y, u.ai_area_b.x, u.ai_area_b.y],  # guard 守卫区间两角点（2026-11-29；旧档无此键 = 未设置）
				"turns": u.ai_turns,
				"start_turn": u.ai_start_turn,
				"next": u.ai_next,  # guard 抵达切换目标（2026-11-29；旧档无此键读回空串 = 不切换）
			},
			"buffs": _serialize_buffs(u),
		})
	var cur := "player"
	if main.game_manager != null:
		if main.game_manager.current == GameManager.Turn.ENEMY:
			cur = "enemy"
		elif main.game_manager.current == GameManager.Turn.OVER:
			cur = "over"
	return {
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
		"player_fallen": main.player_fallen.duplicate(),  # 我方未复活阵亡计数（星级挑战"无人阵亡"判定源；悔棋/读档随快照还原，2026-11-27）
		"events_fired": main.event_runner.fired_list() if main.event_runner != null else [],  # 已触发事件 id 集合（关卡事件系统 2026-11-28；随悔棋/读档快照还原——悔棋回滚到事件触发点前可重新触发，方案拍板 ⑤）
		"events_progress": main.event_runner.progress_snapshot() if main.event_runner != null else {},  # 数量阈值进度（复数条件 2026-11-29；与 events_fired 同一还原语义）
		"supply": main.supply.serialize() if main.supply != null else {},  # 辎重运行态（批次⑨ 2026-11-29）：悔棋/读档同一出口——单位复活而复阵队列不还原（"悔棋后复阵界面还在"实报）与读档回 setup 默认（原 v7 欠账）一并收口
		"units": unit_arr,
	}


## 序列化当前战斗状态并写入指定槽位；成功后在顶部提示追加"槽位N 已保存 HH:MM:SS"
## 仅在玩家回合可操作时可达（保存按钮在 busy / game_over 时禁用，面板层再兜底）；
## 布阵相位（2026-11-15）期间拒绝保存：单位未全部入场，存出"半场没摆完"的怪档
func save_game(slot := 1) -> void:
	if main != null and main.deploy_panel != null:
		push_warning("布阵阶段未确认，禁止保存")
		return
	var battle: Dictionary = serialize_battle_state(main)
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
			_migrate_v5_to_v6(data)
			_migrate_v6_to_v7(data)
			_migrate_v7_to_v8(data)
		2:
			_migrate_v2_to_v3(data)
			_migrate_v3_to_v4(data)
			_migrate_v4_to_v5(data)
			_migrate_v5_to_v6(data)
			_migrate_v6_to_v7(data)
			_migrate_v7_to_v8(data)
		3:
			_migrate_v3_to_v4(data)
			_migrate_v4_to_v5(data)
			_migrate_v5_to_v6(data)
			_migrate_v6_to_v7(data)
			_migrate_v7_to_v8(data)
		4:
			_migrate_v4_to_v5(data)
			_migrate_v5_to_v6(data)
			_migrate_v6_to_v7(data)
			_migrate_v7_to_v8(data)
		5:
			_migrate_v5_to_v6(data)
			_migrate_v6_to_v7(data)
			_migrate_v7_to_v8(data)
		6:
			_migrate_v6_to_v7(data)
			_migrate_v7_to_v8(data)
		7:
			_migrate_v7_to_v8(data)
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
	# 延迟一帧再重载：按钮点击事件仍在分派中，立即重载会拆掉整棵树，
	# 事件尾段进入 _unhandled_input 阶段时视口已不在树内，引擎报 !is_inside_tree()
	main.get_tree().reload_current_scene.call_deferred()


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


## v5 → v6 迁移（2026-11-21，objectives v2）：单位新增 "ref" 关卡锚点（旧档无锚点概念，置空）
func _migrate_v5_to_v6(save: Dictionary) -> void:
	var battle: Dictionary = save.get("battle", {})
	for u: Variant in battle.get("units", []):
		if typeof(u) != TYPE_DICTIONARY:
			continue
		(u as Dictionary)["ref"] = ""
	save["version"] = 6


## v6 → v7 迁移（2026-11-29，辎重批次⑨）：battle 段新增 "supply" 运行态段。旧档无辎重概念，
## 无需逐字段迁移——restore 对缺键回退 setup 缺省（与增补前行为一致），仅抬版本号
func _migrate_v6_to_v7(save: Dictionary) -> void:
	save["version"] = 7


## v7 → v8 迁移（2026-12-07 装备系统）：单位新增 equipped/equip_base。
## 旧档无装备概念：引用置空；base 取当前最终值（等价于「未装备时的值」，旧档无装备加成）。
func _migrate_v7_to_v8(save: Dictionary) -> void:
	var battle: Dictionary = save.get("battle", {})
	for u: Variant in battle.get("units", []):
		if typeof(u) != TYPE_DICTIONARY:
			continue
		var ud: Dictionary = u
		ud["equipped"] = []
		var base := {}
		for key: String in ["atk", "def", "move", "range", "max_hp", "max_mp", "hp_regen", "mp_regen"]:
			base[key] = int(ud.get(key, 0))
		base["skills_base"] = (ud.get("skills", []) as Array).duplicate()
		base["passives_base"] = (ud.get("passives", {}) as Dictionary).duplicate()
		ud["equip_base"] = base
	save["version"] = 8


## 单位 buff 序列化：id/remaining/source + power（DoT 快照值，读档后不重算——施加者攻击已不可考）
static func _serialize_buffs(u: Unit) -> Array:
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


## 读取完整 progress 段（保留所有键）：装备规则解锁旗标/背包持久数据用；无档/脏档返回 {}
func read_progress_full() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return {}
	var prog: Variant = (data as Dictionary).get("progress", {})
	return prog if typeof(prog) == TYPE_DICTIONARY else {}


## 读取战役级背包（progress.inventory）；无档/无键返回 {}（由 InventorySystem 用 starter 初始化）
func read_inventory() -> Dictionary:
	var inv: Variant = read_progress_full().get("inventory", {})
	return inv if typeof(inv) == TYPE_DICTIONARY else {}


## 写入战役级背包（只替换 progress.inventory，保留其余 progress 键；与 record_progress 同纪律）
func write_inventory(inventory: Dictionary) -> void:
	var save: Dictionary = {}
	if FileAccess.file_exists(SAVE_PATH):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
		if data != null and typeof(data) == TYPE_DICTIONARY:
			save = data
	save["version"] = SAVE_VERSION
	var prog: Dictionary = save.get("progress", {})
	if typeof(prog) != TYPE_DICTIONARY:
		prog = {}
	prog["inventory"] = inventory
	save["progress"] = prog
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_error("背包写入失败: " + SAVE_PATH)
		return
	f.store_string(JSON.stringify(save, "  "))
	f.close()


# ---------------- 星级挑战（2026-11-27 星级系统批次） ----------------
## progress.challenge_stars：{关卡路径: {挑战id: true}}——按挑战 id 记录（非只存数量），
## 今后加挑战不冲旧成绩；星级只增不减（record 只写 true，永不清除）。
## 旧档无此键 = 全 0 星；读-改-合并写不动其余 progress 键，免 bump 存档版本。

## 读取全部星级记录；无档/无键/脏数据返回 {}（选关界面/胜利结算共用出口）
func read_challenge_stars() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return {}
	var raw: Variant = ((data as Dictionary).get("progress", {}) as Dictionary).get("challenge_stars", {})
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var out: Dictionary = {}
	for path: Variant in (raw as Dictionary):
		var entry: Variant = (raw as Dictionary)[path]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var ids: Dictionary = {}
		for cid: Variant in (entry as Dictionary):
			if str(cid) != "" and bool((entry as Dictionary)[cid]):
				ids[str(cid)] = true
		if not ids.is_empty():
			out[str(path)] = ids
	return out


## 记录单关挑战评估结果：results = {挑战id: bool}（ChallengeEval.evaluate 产物），仅把"本次新达成"
## 的 true 合并进档；返回本次新获得的挑战 id 列表（胜利结算"新达成"展示用）。星级只增不减，
## 重打已达成挑战不丢星；零新增不动盘（避免为纯失败评估制造无意义写档）
func record_challenge_result(level_path: String, results: Dictionary) -> Array:
	var newly: Array = []
	if level_path == "":
		return newly
	var stars := read_challenge_stars()
	var entry: Dictionary = stars.get(level_path, {})
	for cid: Variant in results:
		if bool(results[cid]) and not entry.has(str(cid)):
			entry[str(cid)] = true
			newly.append(str(cid))
	if newly.is_empty():
		return newly
	stars[level_path] = entry
	var save: Dictionary = {}
	if FileAccess.file_exists(SAVE_PATH):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
		if data != null and typeof(data) == TYPE_DICTIONARY:
			save = data  # 保留 battle 段与 progress 其余键（同 record_progress 纪律）
	save["version"] = SAVE_VERSION
	var prog: Dictionary = save.get("progress", {})
	if typeof(prog) != TYPE_DICTIONARY:
		prog = {}
	prog["challenge_stars"] = stars
	save["progress"] = prog
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_error("星级写入失败: " + SAVE_PATH)
		return newly
	f.store_string(JSON.stringify(save, "  "))
	f.close()
	return newly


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


# ---------------- 拥有角色池与战役奖励（2026-11-21 战役系统一期） ----------------
## progress.owned_characters：玩家已拥有角色 id 列表（通关奖励 character 类型写入，去重）。
## 键存在性即开关：旧档/新档无此键 = 池未激活，布阵池退回"全部角色"现状口径（零迁移）；
## 键一旦写入（首个角色奖励）即生效，布阵池 = 关卡白名单 ∩ 已拥有。

## owned_characters 键是否在档（池激活开关；不读内容）
func has_owned_pool() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return false
	return ((data as Dictionary).get("progress", {}) as Dictionary).has("owned_characters")


## 读取已拥有角色 id（去重保序）；无档/无键/脏数据返回 []
func read_owned_characters() -> Array:
	if not FileAccess.file_exists(SAVE_PATH):
		return []
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return []
	var raw: Variant = ((data as Dictionary).get("progress", {}) as Dictionary).get("owned_characters", [])
	if typeof(raw) != TYPE_ARRAY:
		return []
	var out: Array = []
	for rid: Variant in (raw as Array):
		var s := str(rid)
		if s != "" and not out.has(s):
			out.append(s)
	return out


## 布阵池过滤（纯函数，静态可测）：池未激活 = 白名单原样（现状）；池激活 = 白名单 ∩ 已拥有
## （保序去重）。白名单为空（= 全部角色）由调用方先展开再过滤；过滤结果为空不兜底——
## 配置错应暴露（sync_catalogs 校验 reward/白名单角色），静默回退会架空奖励门控
static func visible_roster(whitelist: Array, owned: Array, pool_active: bool) -> Array:
	if not pool_active:
		return whitelist.duplicate()
	var out: Array = []
	for rid: Variant in whitelist:
		var s := str(rid)
		if s != "" and owned.has(s) and not out.has(s):
			out.append(s)
	return out


## 战役奖励发放（胜利回调，2026-11-21）：first_clear 为首通一次性档，repeat 为每次通关档；
## 只实现 character 类型（写入 owned_characters，已拥有跳过 = 去重）；item/currency 等未知类型
## 按拍板 #9 记 warning 跳过、不阻塞通关。整档读-改-合并写（保留 cleared_levels/布阵记忆等
## 全部既有 progress 键——record_progress 整段覆盖前科同纪律）。返回实际发放列表供结算展示
func grant_rewards(progress_key: String, rewards: Dictionary, first_clear: bool) -> Array:
	var granted: Array = []
	var pending: Array = []
	if first_clear:
		pending += rewards.get("first_clear", [])
	pending += rewards.get("repeat", [])
	if pending.is_empty():
		return granted
	var owned := read_owned_characters()
	for item: Variant in pending:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		match str((item as Dictionary).get("type", "")):
			"character":
				var rid := str((item as Dictionary).get("id", ""))
				if rid != "" and not owned.has(rid):
					owned.append(rid)
					granted.append({"type": "character", "id": rid})
			_:
				# 拍板 #9：道具/货币端口预留（schema 先行），结算跳过不卡通关
				push_warning("奖励类型 '%s' 未实现，已跳过（%s）" % [str((item as Dictionary).get("type", "")), progress_key])
	var save: Dictionary = {}
	if FileAccess.file_exists(SAVE_PATH):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
		if data != null and typeof(data) == TYPE_DICTIONARY:
			save = data
	save["version"] = SAVE_VERSION
	var prog: Dictionary = save.get("progress", {})
	if typeof(prog) != TYPE_DICTIONARY:
		prog = {}
	prog["owned_characters"] = owned
	save["progress"] = prog
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_error("奖励写入失败: " + SAVE_PATH)
		return granted
	f.store_string(JSON.stringify(save, "  "))
	f.close()
	return granted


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
	# 星级挑战未复活阵亡计数随档还原（2026-11-27；旧档无该键 = 空，与开局口径一致）
	var fallen: Variant = data.get("player_fallen", {})
	main.player_fallen = (fallen as Dictionary).duplicate() if typeof(fallen) == TYPE_DICTIONARY else {}
	# 关卡事件已触发集合随档还原（2026-11-28；旧档无该键 = 空集合，once 事件按未触发重新评估）
	if main.event_runner != null:
		main.event_runner.restore_fired(data.get("events_fired", []))
		main.event_runner.restore_progress(data.get("events_progress", {}))  # 复数条件阈值进度（2026-11-29；旧档无该键 = 从零累计，已 once 事件由 fired 阻断）
	# 辎重运行态随档还原（批次⑨ 2026-11-29）：读档不再回 setup 默认（原 v7 欠账）——辎重值/
	# 复阵队列/部署登记/占点持有/支援点转化全量回灌；旧档无 supply 段 = setup 缺省（与增补前一致）
	if main.supply != null:
		main.supply.restore(data.get("supply", {}))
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
