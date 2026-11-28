extends SceneTree
## 2026-11-28 冒烟②：经 UnitFactory 完整出厂链路验证 hp_regen 装配 + 恢复结算生效

var class_defs: Dictionary = {}
var skill_defs: Dictionary = {}

func _init() -> void:
	# 数据加载（同 catalog_db 口径：classes.json 列表 → id 键控字典）
	var cf := FileAccess.open("data/classes.json", FileAccess.READ)
	for c: Dictionary in JSON.parse_string(cf.get_as_text()):
		class_defs[c["id"]] = c
	var sf := FileAccess.open("ability-db/skills.json", FileAccess.READ)
	var sraw: Variant = JSON.parse_string(sf.get_as_text())
	if sraw is Dictionary:
		skill_defs = sraw
	elif sraw is Array:
		for s: Dictionary in sraw:
			skill_defs[str(s.get("id", ""))] = s

	var board := GridBoard.new()
	root.add_child(board)
	board.setup({"grid_width": 8, "grid_height": 8, "cell_size": 64})
	var units: Array[Unit] = []

	# ① 三个 HP恢复兵种经角色档案 + 职业公式出厂
	for data: Dictionary in [
		{"character": "chr_beidi_huwei", "x": 0, "y": 0},
		{"character": "chr_zhangqi", "x": 2, "y": 0},
		{"character": "chr_hudi", "x": 4, "y": 0},
	]:
		var u := UnitFactory.spawn(data, board, units, class_defs, skill_defs, {}, false)
		assert(u != null, "出生失败: %s" % data)
		assert(u.hp_regen == 1, "%s hp_regen=%d 应为 1" % [u.unit_name, u.hp_regen])
		print("  %s: hp_regen=%d max_hp=%d" % [u.unit_name, u.hp_regen, u.max_hp])

	# 对照组：无 HP恢复的兵种应为 0
	var ctrl := UnitFactory.spawn({"character": "chr_sword_warden", "x": 6, "y": 0},
		board, units, class_defs, skill_defs, {}, false)
	assert(ctrl != null and ctrl.hp_regen == 0, "对照组 hp_regen 应为 0")

	# ② heal 结算语义：受伤后恢复、封顶 max_hp
	var t: Unit = UnitFactory.spawn({"character": "chr_zhangqi", "x": 0, "y": 2},
		board, units, class_defs, skill_defs, {}, false)
	t.take_damage(5)
	assert(t.hp == t.max_hp - 5, "预置伤害未生效 hp=%d" % t.hp)
	t.heal(t.hp_regen)
	assert(t.hp == t.max_hp - 4, "heal 未恢复 hp=%d" % t.hp)
	t.heal(999)
	assert(t.hp == t.max_hp, "heal 未封顶 hp=%d" % t.hp)

	# ④ 读档回退：旧档无 hp_regen 字段 → 按职业定义兜底（同 mp_regen 口径，2026-11-28 修复）
	var legacy := {"class": "zhangqi", "x": 0, "y": 3, "hp": 15, "max_hp": 20,
		"sprite_id": "zhangqi", "size": 1, "team": "enemy"}  # 刻意不含 hp_regen（模拟旧存档）
	var ul := UnitFactory.spawn(legacy, board, units, class_defs, skill_defs, {}, true)
	assert(ul != null and ul.hp_regen == 1, "旧档回退应为职业定义值 1（实际 %d）" % (ul.hp_regen if ul else -1))
	# 存档显式 0（如自定义削弱）必须尊重，不回填
	var pinned := legacy.duplicate()
	pinned["hp_regen"] = 0
	pinned["y"] = 4
	var up := UnitFactory.spawn(pinned, board, units, class_defs, skill_defs, {}, true)
	assert(up != null and up.hp_regen == 0, "存档显式 0 应尊重（实际 %d）" % (up.hp_regen if up else -1))

	# ⑤ 两恢复槽图标：stats 目录正式图就位（2026-11-28，不再走首字兜底）
	var idb := IconDB.new()
	assert(idb.get_icon(IconDB.CATEGORY_STATS, "hp_regen") != null, "hp_regen 图标缺失")
	assert(idb.get_icon(IconDB.CATEGORY_STATS, "mp_regen") != null, "mp_regen 图标缺失")

	print("SMOKE OK: factory hp_regen=1 wiring + heal settlement + save fallback + regen icons")
	quit(0)
