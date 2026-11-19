extends SceneTree
## 冒烟：激活态呼吸晃动的行为级断言（未行动晃 / 行动结束冻结回正 / 新回合复晃 / 阵亡冻结）
## 运行：Godot --headless --path . --script res://tools/smoke_sway.gd
## 退出码 0 = 四项断言全过；1 = 晃动行为回归（动 unit.gd _process/_update_sway 后必跑）


func _initialize() -> void:
	var u := Unit.new()
	u.sprite_id = "heavy_cavalry"  # 有动画目录的角色（2026-11-19 散图化后 bow_soldier 条带已删，改重骑）
	u.setup({"team": "player", "class": "heavy_cavalry"}, 64)
	root.add_child(u)  # 入树触发 _ready → _build_visuals → refresh_tint → 晃动开表
	var base: Vector2 = u._visual_offset()
	for i: int in range(30):
		await process_frame

	# ① 出生未行动：贴图层应偏离基准（晃动进行中）。
	# 采样窗口内收集所有落点：无头环境帧率不定，两点瞬时对比可能恰好落在同一取整像素上造成假红
	var seen := {}
	for i: int in range(120):
		await process_frame
		seen[u._anim.position] = true
	var swaying := u._sway_active and seen.size() >= 3 and not seen.has(base)

	# ② 行动结束：冻结并精确回正基准
	u.moved = true
	u.refresh_tint()
	var frozen := u._anim.position == base
	for i: int in range(30):
		await process_frame
	frozen = frozen and u._anim.position == base  # 持续冻结不动

	# ③ 新回合复位（moved=false）：晃动重新启动（同 ① 的窗口采样口径，防帧率假红）
	u.moved = false
	u.refresh_tint()
	var seen2 := {}
	for i: int in range(120):
		await process_frame
		seen2[u._anim.position] = true
	var resumed := u._sway_active and seen2.size() >= 3 and not seen2.has(base)

	# ④ 阵亡：death 停末帧，晃动保持冻结（_anim_dead 防复活，真实战场阵亡单位随即移除）
	u.play_action("death")
	for i: int in range(30):
		await process_frame
	var dead_frozen := not u._sway_active and u._anim.position == base

	print("sway: 出生晃动=", swaying, " 行动结束冻结=", frozen,
		" 新回合复晃=", resumed, " 阵亡冻结=", dead_frozen)
	var ok := swaying and frozen and resumed and dead_frozen
	if not ok:
		printerr("FAIL 呼吸晃动行为回归（出生不晃/冻结不回正/复晃失败/阵亡复晃）")
	quit(0 if ok else 1)
