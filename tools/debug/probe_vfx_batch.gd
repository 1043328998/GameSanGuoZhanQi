## 临时探针（2026-12-05）：批量校准 15 个待接入特效。
## 1) 打印演出类特效的 PixelFxAct2D.timing（windup / hits(t, freeze) / recovery）
## 2) 每个特效渲染横向帧带（等比缩放到高 160px，间隔 2px），红框 = 32px 受击者（锚在特效原点）
## 用法: godot --headless --path D:\game-01 --script res://tools/probe_vfx_batch.gd
extends SceneTree

const OUT := "D:/game-01/_vfx_check"
const TILE_H := 160

const EFFECTS := {
	"fire_plan": "fire/meteor",
	"huge_wave": "water/wave-crash",
	"pierce": "melee/thrust",
	"horse_cleave": "melee/spin-slash",
	"xian_deng": "melee/heavy-cleave",
	"supply": "holy/heal",
	"arrow_rain": "impacts/ground-slam",
	"charged_shot": "impacts/parry",
	"breakthrough_dash": "impacts/ricochet",
	"displacement": "holy/feather-burst",
	"sinister_scheme": "shadow/curse",
	"tactician_attack": "projectiles/magic-missile",
	"kill": "impacts/crit-hit",
	"hit": "impacts/hit-spark",
	"damage_number": "ui/damage-number",
}


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var act_script: Script = load("res://addons/pixelfx/nodes/pixel_fx_act_2d.gd")
	var registry: Script = load("res://addons/pixelfx/fx/registry.gd")
	var baker: Script = load("res://addons/pixelfx/bake/baker.gd")

	for sid: String in EFFECTS:
		var id: String = EFFECTS[sid]
		var meta: Dictionary = registry.EFFECTS[id]
		# ① 演出时序
		if bool(meta.get("act", false)):
			var t: Variant = act_script.timing(id)
			print("TIMING %s -> %s" % [id, JSON.stringify(t)])
		# ② 帧带：均匀采样 8 帧
		var baked: Dictionary = baker.bake(registry.load_effect(id), {})
		var n: int = baked.n
		var frames: Array = []
		var per_w := 0
		for i in 8:
			var fi: int = clampi(int(round((i / 7.0) * (n - 1))), 0, n - 1)
			var img: Image = (baked.combined[fi] as Image).duplicate()
			_victim_box(img, Vector2i(meta.origin[0], meta.origin[1]))
			var t_s: float = fi / float(baked.fps)
			frames.append({"img": img, "t": t_s})
			per_w = maxi(per_w, img.get_width())
		var scale: float = TILE_H / float(meta.size[1])
		var tw: int = int(round(meta.size[0] * scale))
		var sheet := Image.create((tw + 2) * 8 + 2, TILE_H + 2 + 14, false, Image.FORMAT_RGBA8)
		sheet.fill(Color(0.12, 0.12, 0.14, 1.0))
		for i in 8:
			var f: Dictionary = frames[i]
			var im: Image = f.img
			im.resize(tw, TILE_H, Image.INTERPOLATE_NEAREST)
			sheet.blit_rect(im, Rect2i(0, 0, im.get_width(), im.get_height()), Vector2i(2 + i * (tw + 2), 2))
		sheet.save_png("%s/%s_%s_sheet.png" % [OUT, sid, id.replace("/", "_")])
		print("SHEET %s dur=%.2fs n=%d fps=%d origin=%s size=%s" % [id, meta.duration, n, baked.fps, meta.origin, meta.size])
	print("VFX PROBE DONE -> ", OUT)
	quit(0)


func _victim_box(img: Image, anchor: Vector2i) -> void:
	_rect(img, anchor.x - 16, anchor.y - 32, 32, 32, Color(1, 0.2, 0.2, 0.9))


func _rect(img: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	for py in range(maxi(y, 0), mini(y + h, img.get_height())):
		for px in range(maxi(x, 0), mini(x + w, img.get_width())):
			if px == x or px == x + w - 1 or py == y or py == y + h - 1:
				img.set_pixel(px, py, c)
