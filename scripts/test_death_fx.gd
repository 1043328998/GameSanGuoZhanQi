extends Node2D
## 死亡特效演示场景：按空格 / 点击 / K 键击杀比蒙巨兽，
## 播放倒地动画后角色消失并触发烟团消散特效，数秒后复活循环演示。
## 环境变量 DEATHFX_AUTO=1 时自动击杀并截图（供命令行验证用）。

const CHAR_DIR := "res://assets/characters/behemoth"

var _character: Node2D
var _anim: AnimatedSprite2D
var _alive := true
var _respawn_timer: SceneTreeTimer = null


func _ready() -> void:
	_build_background()
	_build_character()
	if OS.get_environment("DEATHFX_AUTO") == "1":
		_run_auto_shot()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_accept"):
		_die()
	elif event is InputEventMouseButton and event.pressed:
		_die()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_K:
		_die()


func _die() -> void:
	if not _alive:
		return
	_alive = false
	_anim.play(&"death")
	_anim.animation_finished.connect(_on_death_anim_done, CONNECT_ONE_SHOT)


func _on_death_anim_done() -> void:
	_character.visible = false
	DeathFx.create(self, _character.global_position + Vector2(0, -20))
	if _respawn_timer == null:
		_respawn_timer = get_tree().create_timer(2.5)
		_respawn_timer.timeout.connect(_respawn)


func _respawn() -> void:
	_respawn_timer = null
	_character.visible = true
	_alive = true
	_anim.play(&"idle")


# ---- 场景搭建 ----

func _build_background() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.10, 0.14)
	bg.size = Vector2(1920, 1080)
	add_child(bg)

	var label := Label.new()
	label.text = "空格 / 点击 / K：击杀    演示：倒地 → 烟团消散 → 复活"
	label.position = Vector2(40, 36)
	label.add_theme_font_size_override("font_size", 28)
	add_child(label)

	var ground := ColorRect.new()
	ground.color = Color(0.16, 0.20, 0.16)
	ground.position = Vector2(0, 700)
	ground.size = Vector2(1920, 380)
	add_child(ground)


func _build_character() -> void:
	_character = Node2D.new()
	_character.position = Vector2(960, 640)
	add_child(_character)

	_anim = AnimatedSprite2D.new()
	_anim.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_anim.scale = Vector2.ONE * 4.0
	_anim.sprite_frames = _load_frames()
	_anim.play(&"idle")
	_character.add_child(_anim)


func _load_frames() -> SpriteFrames:
	var frames := SpriteFrames.new()
	frames.add_animation(&"idle")
	frames.add_animation(&"death")
	for anim_name in [&"idle", &"death"]:
		var tex: Texture2D = load("%s/%s_down.png" % [CHAR_DIR, anim_name])
		frames.set_animation_speed(anim_name, 8.0)
		frames.set_animation_loop(anim_name, anim_name == &"idle")
		for i in 4:
			var f := AtlasTexture.new()
			f.atlas = tex
			f.region = Rect2(i * 32, 0, 32, 32)
			frames.add_frame(anim_name, f)
	return frames


# ---- 自动验证：自动击杀并按时间点截图 ----

func _run_auto_shot() -> void:
	await get_tree().create_timer(0.5).timeout
	_die()
	# 截图时间点（相对击杀时刻）：倒地中 / 烟团初起 / 烟团最浓 / 消散尾声
	var offsets := [0.25, 0.7, 0.95, 1.3]
	var prev := 0.0
	for i in offsets.size():
		await get_tree().create_timer(offsets[i] - prev).timeout
		prev = offsets[i]
		var img := get_viewport().get_texture().get_image()
		img.save_png("D:/game-01/death-fx/shot_%d.png" % i)
	await get_tree().create_timer(0.3).timeout
	get_tree().quit()
