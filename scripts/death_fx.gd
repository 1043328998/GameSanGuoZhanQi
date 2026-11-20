class_name DeathFx
extends Node2D
## 死亡烟团特效（基于 ronin-effect-03639946c3c8 的烟团消散序列帧）。
## 用法：var fx = DeathFx.create(parent, global_pos)
## 实例化后自动播放，动画播完自动销毁。

const SCENE := preload("res://scenes/death_fx.tscn")

@export var effect_scale := 1.6


## 在 parent 的指定全局位置生成一个死亡特效，返回实例。
static func create(parent: Node, at_global_pos: Vector2, scale_mult := 1.0) -> DeathFx:
	var fx: DeathFx = SCENE.instantiate()
	if scale_mult != 1.0:
		fx.effect_scale *= scale_mult
	parent.add_child(fx)
	fx.global_position = at_global_pos
	return fx


func _ready() -> void:
	var sprite: AnimatedSprite2D = $RoninEffect
	# 资源预设是循环播放且 25fps——死亡特效只播一遍并加速到 1.25 倍（31.25fps）；
	# duplicate 出实例专属帧集再改，不污染共享的 frames.tres 预设
	var sf := sprite.sprite_frames.duplicate()
	sf.set_animation_loop(&"default", false)
	sf.set_animation_speed(&"default", 31.25)
	sprite.sprite_frames = sf
	# 每次死亡加一点随机变化，连续死亡时不显得机械重复
	sprite.scale = Vector2.ONE * effect_scale * randf_range(0.9, 1.15)
	sprite.rotation = randf_range(-0.12, 0.12)
	sprite.flip_h = randi() % 2 == 0
	sprite.play(&"default")
	sprite.animation_finished.connect(queue_free)
