extends SceneTree
## 重影实证：窗口模式渲染两个呼吸相位各截一帧，供逐像素检查。
## 运行：Godot --path . -s res://tools/debug_ghost.gd（不可开 --headless，Dummy 渲染器截图为黑）

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var u1 := Unit.new()
	u1.sprite_id = "imperial_guard"
	u1.position = Vector2(200, 220)
	var u2 := Unit.new()
	u2.sprite_id = "white_strategist"
	u2.position = Vector2(320, 220)
	var u3 := Unit.new()  # 旧帧模式对照组
	u3.sprite_id = "sword_warden"
	u3.position = Vector2(440, 220)
	root.add_child(u1)
	root.add_child(u2)
	root.add_child(u3)
	await create_timer(0.35).timeout
	root.get_texture().get_image().save_png("res://tools/ghost_frame1.png")
	await create_timer(0.25).timeout
	root.get_texture().get_image().save_png("res://tools/ghost_frame2.png")
	print("frames saved")
	quit()
