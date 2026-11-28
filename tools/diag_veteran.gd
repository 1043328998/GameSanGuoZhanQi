extends SceneTree
## 诊断：久经沙场（veteran_presence）端到端链路核查（真实数据 + 真实工厂）
## 运行：Godot_v4.7.2-stable_win64.exe --headless --path D:\game-01 -s res://tools/diag_veteran.gd
## 结果写入 D:\game-01\_diag_veteran.txt（Windows 非 console 版无 stdout）

var out := ""


func plog(s: String) -> void:
	out += s + "\n"
	print(s)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var catalog := CatalogDB.new()
	var talent_defs := catalog.load_talents()
	var class_defs := catalog.load_classes()
	var skill_defs := catalog.load_skills()

	plog("== talents.json 中 veteran_presence 定义 ==")
	var vdef: Dictionary = talent_defs.get("veteran_presence", {})
	plog("  定义存在: %s" % (not vdef.is_empty()))
	plog("  kind = %s" % str(vdef.get("kind", "?")))
	plog("  gameplay.type = %s" % str(vdef.get("gameplay", {}).get("type", "?")))
	plog("  params = %s" % str(vdef.get("params", {})))
	plog("  status = %s" % str(vdef.get("status", "?")))

	plog("== UnitFactory 展开 chr_zhangqi ==")
	var eff: Dictionary = UnitFactory.expand_character({"character": "chr_zhangqi", "team": "enemy", "x": 5, "y": 5})
	plog("  展开 talents = %s" % str(eff.get("talents", {})))

	var board := GridBoard.new()
	board.load_data_only(12, 10, {})
	root.add_child(board)

	plog("== UnitFactory.spawn 生成张奇 ==")
	var zq := UnitFactory.spawn({"character": "chr_zhangqi", "team": "enemy", "x": 5, "y": 5},
		board, [], class_defs, skill_defs, {}, false, talent_defs)
	plog("  生成: %s" % ("OK" if zq != null else "null"))
	if zq != null:
		plog("  zq.class_id = %s" % zq.class_id)
		plog("  zq.talents = %s" % str(zq.talents))
		plog("  zq.passives = %s" % str(zq.passives))

		# 友军贴脸
		var buddy := UnitFactory.spawn({"class": "sword_warden", "team": "enemy", "x": 6, "y": 5},
			board, [zq], class_defs, skill_defs, {}, false, talent_defs)
		plog("  友军生成: %s" % ("OK" if buddy != null else "null"))

		var r := AbilityResolver.new()
		root.add_child(r)
		r.board = board
		r.units = [zq]   # 先只放张奇，验证真空口径
		r.class_defs = class_defs
		r.talent_defs = talent_defs
		plog("== ally_def_bonus ==")
		plog("  无友军 = %d（期望 0）" % r.ally_def_bonus(zq))
		if buddy != null:
			r.units = [zq, buddy]
			plog("  1 友军贴脸 = %d（期望 1）" % r.ally_def_bonus(zq))
			# 第 2、3 个友军（对角不应计）
			var b2 := UnitFactory.spawn({"class": "sword_warden", "team": "enemy", "x": 5, "y": 4},
				board, [zq, buddy], class_defs, skill_defs, {}, false, talent_defs)
			var b3 := UnitFactory.spawn({"class": "sword_warden", "team": "enemy", "x": 4, "y": 5},
				board, [zq, buddy, b2], class_defs, skill_defs, {}, false, talent_defs)
			r.units = [zq, buddy, b2, b3]
			plog("  3 友军（含2个贴脸邻格） = %d（期望 2，cap 封顶）" % r.ally_def_bonus(zq))

		# 承伤公式
		var cr := CombatResolver.new()
		root.add_child(cr)
		cr.board = board
		cr.abilities = r
		var foe := Unit.new()
		foe.cell_size = 64
		foe.team = "player"
		foe.unit_name = "攻方"
		foe.atk = 20
		foe.hp = 30
		foe.max_hp = 30
		foe.position = Vector2(8 * 64 + 32, 5 * 64 + 32)
		root.add_child(foe)
		r.units = [zq, foe] + (r.units.filter(func(u): return u != zq and u != foe))
		plog("  zq.eff_def() = %d" % zq.eff_def())
		plog("  calc_damage(攻方20, 张奇) = %d（期望 max(0, 20-(def+2))）" % cr.calc_damage(foe, zq))

	# 旧存档还原路径：存档里 talents 只有协防、无 passives 键（v7 之前的老档）
	plog("== 旧存档（无 passives 键）还原 ==")
	var zq_old := UnitFactory.spawn({
			"class_id": "zhangqi", "class": "zhangqi", "team": "enemy", "x": 7, "y": 7,
			"hp": 20, "max_hp": 20, "mp": 4, "max_mp": 4, "atk": 4, "def": 2,
			"move": 4, "range": 1, "level": 1, "sprite_id": "zhangqi", "dir": 3, "size": 1,
			"talents": {"ally_defense": 1}, "skills": ["breakthrough_dash"]},
		board, [], class_defs, skill_defs, {}, true, talent_defs)
	if zq_old != null:
		plog("  zq_old.talents = %s" % str(zq_old.talents))
		plog("  zq_old.passives = %s" % str(zq_old.passives))
		var r2 := AbilityResolver.new()
		root.add_child(r2)
		r2.board = board
		r2.class_defs = class_defs
		r2.talent_defs = talent_defs
		var pal2 := UnitFactory.spawn({"class": "sword_warden", "team": "enemy", "x": 8, "y": 7},
			board, [zq_old], class_defs, skill_defs, {}, false, talent_defs)
		r2.units = [zq_old, pal2] if pal2 != null else [zq_old]
		plog("  旧档张奇 +1 友军贴脸 ally_def_bonus = %d（若 =0 即复现老档不生效）" % r2.ally_def_bonus(zq_old))

	var f := FileAccess.open("res://_diag_veteran.txt", FileAccess.WRITE)
	f.store_string(out)
	f.close()
	quit(0)
