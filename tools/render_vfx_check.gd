## 临时目检工具（2026-12-05）：把接入用的两个特效关键帧渲染成 PNG，叠参考框后放大保存到 _vfx_check/。
## 用法: godot --headless --path D:\\game-01 --script res://tools/render_vfx_check.gd
extends SceneTree

const OUT := "D:/game-01/_vfx_check"
const SCALE := 3


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var registry: Script = load("res://addons/pixelfx/fx/registry.gd")
	var baker: Script = load("res://addons/pixelfx/bake/baker.gd")

	# ① 剑光：t=0.06(触敌)/0.18/0.35/0.6 四帧 + 翻转帧；红框=32px 受击者（锚在特效原点=脚底）
	var slash: Script = registry.load_effect("melee/sword-slash")
	var baked: Dictionary = baker.bake(slash, {})
	for t in [0.06, 0.18, 0.35, 0.6]:
		_save_frame(baked, t, "slash_t%03d" % int(t * 100), Vector2i(44, 92), true)
	var flipped: Dictionary = baker.bake(slash, {"flip": true})
	_save_frame(flipped, 0.18, "slash_flip_t018", Vector2i(44, 92), true)

	print("VFX CHECK RENDERED -> ", OUT)
	quit(0)


func _save_frame(baked: Dictionary, t: float, name: String, anchor: Vector2i, victim_box: bool) -> void:
	var i: int = clampi(int(round(t * baked.fps)), 0, baked.n - 1)
	var img: Image = (baked.combined[i] as Image).duplicate()
	# 参考框位置读映射表 offset（与 SkillVfx._spawn 同公式：受害者画布坐标 = 原点 - offset）
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/skill_vfx.json"))
	var off: Array = cfg.attack_basic.get("offset", [0, 0])
	if victim_box:
		_rect(img, anchor.x - 16 - int(off[0]), anchor.y - 32 - int(off[1]), 32, 32, Color(1, 0.2, 0.2, 0.9))
	else:
		_rect(img, anchor.x - 20, anchor.y - 3, 40, 6, Color(1, 0.2, 0.2, 0.9))
	img.resize(img.get_width() * SCALE, img.get_height() * SCALE, Image.INTERPOLATE_NEAREST)
	img.save_png("%s/%s.png" % [OUT, name])


func _rect(img: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	for py in range(maxi(y, 0), mini(y + h, img.get_height())):
		for px in range(maxi(x, 0), mini(x + w, img.get_width())):
			if px == x or px == x + w - 1 or py == y or py == y + h - 1:
				img.set_pixel(px, py, c)
