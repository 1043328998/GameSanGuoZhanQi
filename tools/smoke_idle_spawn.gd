extends SceneTree
## 冒烟：复刻单位出生流程，验证 idle 动画是否默认播放（台账 #30 回归）
## 运行：Godot --headless --path . --script res://tools/smoke_idle_spawn.gd
## 退出码 0 = idle 出生即播且帧位推进；1 = 出生未播放（#30 复发）


func _initialize() -> void:
	var u := Unit.new()
	u.sprite_id = "heavy_cavalry"  # 有动画目录的角色（2026-11-19 散图化改造后 bow_soldier 条带已删；
	# 改重骑——其 tier=medium 顺带把新视觉档位路径也纳入冒烟覆盖）
	u.setup({"team": "player", "class": "heavy_cavalry"}, 64)
	root.add_child(u)  # 入树触发 _ready → _build_visuals → _update_sprite
	for i: int in range(20):
		await process_frame
	var ok := u._anim_frames != null and u._anim.visible \
		and u._anim.is_playing() and u._anim.animation == "idle_down"
	var f0: int = u._anim.frame
	for i: int in range(20):
		await process_frame
	ok = ok and u._anim.frame != f0
	print("idle_spawn: is_playing=", u._anim.is_playing(), " anim=", u._anim.animation,
		" frame 推进=", u._anim.frame != f0)
	if not ok:
		printerr("FAIL idle 出生未播放（台账 #30 回归）")
	quit(0 if ok else 1)
