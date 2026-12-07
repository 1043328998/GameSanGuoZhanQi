class_name VfxBakedPlayer
extends Node2D
## 烘焙特效播放器（2026-12-05）：播放 assets/vfx/<key>.png|json 的烘焙帧集（AnimatedSprite 栈），
## 运行时零仿真。上层 SkillVfx 负责定位/镜像/加速/销毁，本节点只管把帧跑完。
## 结构：本体 Node2D = 定位锚（scale 镜像 / offset / z_index 都挂这），
## 子节点 color 精灵 + 可选 light 精灵（ADD 混合，复刻插件 additive_light 的辉光提亮）。

var speed_scale := 1.0:
	set(v):
		speed_scale = v
		for c: Node in get_children():
			if c is AnimatedSprite2D:
				(c as AnimatedSprite2D).speed_scale = v

var _loop := false


## 装配：meta = SkillVfx._baked_meta(key) 的产物（frames/light_frames/origin/loop）
func setup(meta: Dictionary) -> void:
	_loop = bool(meta.get("loop", false))
	var origin: Vector2 = meta["origin"]
	var color := _make_sprite(meta["frames"], origin)
	add_child(color)
	var light_frames: Variant = meta.get("light_frames", null)
	if light_frames != null:
		var light := _make_sprite(light_frames, origin)
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		light.material = mat
		add_child(light)
	if not _loop:
		color.animation_finished.connect(queue_free)


func _make_sprite(frames: SpriteFrames, origin: Vector2) -> AnimatedSprite2D:
	var spr := AnimatedSprite2D.new()
	spr.sprite_frames = frames
	spr.animation = &"default"
	spr.centered = false  # 关键：与插件 Sprite2D(centered=false) 同口径，offset 相对帧左上角
	spr.offset = -origin  # 帧内 origin 点（受击点/脚部）钉在节点原点
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	spr.speed_scale = speed_scale
	spr.play()
	return spr
