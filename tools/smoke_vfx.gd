## 临时冒烟（2026-12-05）：验证 15 特效接入的关键运行时路径（CPU 烘焙级，headless 无 GPU 依赖）。
## 1) hide_actor（EMPTY_ACTOR）：heal/curse 烘焙帧带应无站位小人
## 2) damage-number 自定义 text："-8" / "+21" 字形渲染
## 3) SkillVfx._spawn 真实节点路径（BAKED kill/hit + LIVE damage-number + hide_actor supply）步进不报错
## 用法: godot --headless --path D:\game-01 --script res://tools/smoke_vfx.gd
extends SceneTree

const OUT := "D:/game-01/_vfx_check"


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var registry: Script = load("res://addons/pixelfx/fx/registry.gd")
	var baker: Script = load("res://addons/pixelfx/bake/baker.gd")
	var empty_actor: Dictionary = SkillVfx.EMPTY_ACTOR

	# ① heal / curse 隐藏小人
	_strip(baker, registry, "holy/heal", "smoke_heal_noactor", {"actor": empty_actor})
	_strip(baker, registry, "shadow/curse", "smoke_curse_noactor", {"actor": empty_actor})

	# ② damage-number 自定义数字
	_strip(baker, registry, "ui/damage-number", "smoke_dmgnum_m8", {"text": "-8"}, [0.15, 0.45, 0.7])
	_strip(baker, registry, "ui/damage-number", "smoke_dmgnum_p21", {"text": "+21"}, [0.15, 0.45, 0.7])

	# ③ _spawn 节点路径步进（BAKED kill / LIVE damage-number / hide_actor supply）
	var layer := Node2D.new()
	root.add_child(layer)
	var ok := 0
	for key: String in ["kill", "hit", "damage_number", "supply_pack", "sinister_scheme"]:
		var fx := SkillVfx._spawn(layer, SkillVfx.entry(key), Vector2(64, 64), {"text": "-8"})
		if fx != null:
			ok += 1
		else:
			push_error("spawn failed: " + key)
	for i in 60:  # ~1s 步进：LIVE 实例逐帧 update/draw，播完自毁
		await process_frame
	print("SMOKE spawned=", ok, " remaining_fx=", layer.get_child_count())
	print("VFX SMOKE DONE")
	quit(0)


func _strip(baker: Script, registry: Script, id: String, name: String, opts: Dictionary, times := []) -> void:
	var baked: Dictionary = baker.bake(registry.load_effect(id), opts)
	var meta: Dictionary = registry.EFFECTS[id]
	if times.is_empty():
		times = [0.1, 0.5, 0.9]
	var frames: Array = []
	for t: float in times:
		var i: int = clampi(int(round(t * baked.fps)), 0, baked.n - 1)
		var img: Image = (baked.combined[i] as Image).duplicate()
		img.resize(img.get_width() * 3, img.get_height() * 3, Image.INTERPOLATE_NEAREST)
		frames.append(img)
	var sheet := Image.create(frames[0].get_width() * frames.size() + 2 * (frames.size() + 1), frames[0].get_height() + 4, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.12, 0.12, 0.14, 1.0))
	for i in frames.size():
		sheet.blit_rect(frames[i], Rect2i(0, 0, frames[i].get_width(), frames[i].get_height()), Vector2i(2 + i * (frames[i].get_width() + 2), 2))
	sheet.save_png("%s/%s.png" % [OUT, name])
