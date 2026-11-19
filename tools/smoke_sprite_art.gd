extends SceneTree
## 冒烟：兵种编辑器立绘端口（classes.json sprite_art）运行时装配
## 覆盖：①已交付静态立绘的 10 个兵种全部 static 模式 → 忽略动画目录、静态单帧上战场
##      ②动画目录在（剑卫/策士/重骑/重盾）也被 static 跳过；无目录兵种照常
##      ③未配置 sprite_art 的兵种（如巨兽，2026-11-20 原武术家已移除）→ auto，行为不变
## 运行：Godot --headless --path . --script res://tools/smoke_sprite_art.gd
## 退出码 0 = 全部通过

const CLASSES_PATH := "res://data/classes.json"
## 2026-11-19 交付静态立绘的 10 兵种（美术资源批次，assets/characters/<id>_down.png）
const STATIC_CLASSES := [
	"sword_warden", "tactician", "lancer", "bow_soldier", "light_cavalry",
	"heavy_guard", "heavy_cavalry", "imperial_guard", "white_strategist",
	"yulin_heavy_cavalry", "shenji_camp",
]


func _initialize() -> void:
	var class_defs := {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CLASSES_PATH))
	for c in parsed:
		class_defs[str((c as Dictionary)["id"])] = c
	var board := GridBoard.new()
	board.cell_size = 64
	var units: Array[Unit] = []
	var fails := []
	var idx := 0
	for cid in STATIC_CLASSES:
		var u := UnitFactory.spawn({"class": cid, "x": (idx % 6) * 2, "y": (idx / 6) * 2, "team": "player"},
			board, units, class_defs, {}, {}, false)
		idx += 1
		if u == null:
			fails.append("%s 出生失败" % cid)
			continue
		if u.sprite_art != "static":
			fails.append("%s sprite_art=%s（期望 static）" % [cid, u.sprite_art])
		root.add_child(u)
		for i: int in range(3):
			await process_frame
		if u._ensure_anim_frames() != null:
			fails.append("%s static 模式仍建了动画帧集" % cid)
		if u._sprite == null or not u._sprite.visible or u._sprite.texture == null:
			fails.append("%s static 模式静态贴图未显示" % cid)
		u.queue_free()
	# 未配置兵种保持 auto
	var u0 := UnitFactory.spawn({"class": "behemoth", "x": 0, "y": 4, "team": "player"},
		board, units, class_defs, {}, {}, false)
	if u0 == null:
		fails.append("behemoth 出生失败")
	elif u0.sprite_art != "auto":
		fails.append("behemoth sprite_art=%s（期望 auto）" % u0.sprite_art)
	if fails.is_empty():
		print("sprite_art 装配冒烟：%d 兵种全部通过" % STATIC_CLASSES.size())
		quit(0)
	else:
		for f in fails:
			print("FAIL: " + f)
		quit(1)
