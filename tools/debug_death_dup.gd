extends SceneTree
## 死亡重影实证：复刻 main._remove_dead 流程（has_animation → play death → 0.9s 后释放），
## 中帧截图 + 运行时逐子节点转储，定位"站立残像"到底是哪个节点。
## 运行：Godot --path . -s res://tools/debug_death_dup.gd（不可开 --headless）

func _init() -> void:
	_run.call_deferred()


func _dump_unit(u: Unit, tag: String) -> void:
	print("==== ", tag, " ====")
	print("  _proc_action=", u._proc_action, "  _anim_dead=", u._anim_dead)
	print("  _sprite: visible=", u._sprite.visible, " tex=", u._sprite.texture,
		" pos=", u._sprite.position, " rot=", u._sprite.rotation)
	print("  _anim:  visible=", u._anim.visible, " frames=", u._anim.sprite_frames,
		" anim=", u._anim.animation, " playing=", u._anim.is_playing(), " pos=", u._anim.position)
	print("  _body:  visible=", u._body.visible)
	var i := 0
	for ch in u.get_children():
		var info := ch.get_class()
		if ch is Sprite2D:
			info += " visible=%s tex=%s" % [ch.visible, ch.texture]
		elif ch is AnimatedSprite2D:
			info += " visible=%s frames=%s" % [ch.visible, ch.sprite_frames != null]
		print("  child[", i, "] ", info)
		i += 1


func _run() -> void:
	var u := Unit.new()
	u.sprite_id = "white_strategist"
	u.position = Vector2(320, 220)
	root.add_child(u)
	await create_timer(0.3).timeout
	_dump_unit(u, "死亡前")
	# 复刻 main._remove_dead 的判定与流程
	if u.has_animation():
		u.play_action("death")
	_dump_unit(u, "刚播 death")
	await create_timer(0.4).timeout
	_dump_unit(u, "death 中途 t=0.4")
	root.get_texture().get_image().save_png("res://tools/death_mid.png")
	await create_timer(0.6).timeout
	_dump_unit(u, "death 结束后 t=1.0")
	root.get_texture().get_image().save_png("res://tools/death_end.png")
	print("done")
	quit()
