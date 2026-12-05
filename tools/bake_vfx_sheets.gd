## 特效批烘焙工具（2026-12-05）：把 skill_vfx.json 映射的特效烘焙成项目资产，运行时零仿真。
## 产物（assets/vfx/<key>.png|json）：
##   <key>.png       帧图集：上半=color 帧，下半=light 帧（有光层时；网格排布，1px 间隔）
##   <key>.json      元数据：fps(15) / loop / frames / frame 尺寸 / 裁剪后 origin
## 处理：全帧 Baker 渲染 → 透明边裁剪（取全部帧并集包围盒）→ 15fps 重采样。
## 重跑：改特效选择/参数后重跑本脚本即可；新增映射条目自动纳入（damage_number 为 LIVE 自绘，跳过）。
## 用法: godot --headless --path D:\game-01 --script res://tools/bake_vfx_sheets.gd
extends SceneTree

const OUT_DIR := "res://assets/vfx"
const TARGET_FPS := 15.0


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var registry: Script = load("res://addons/pixelfx/fx/registry.gd")
	var baker: Script = load("res://addons/pixelfx/bake/baker.gd")
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/skill_vfx.json"))
	var total_bytes := 0
	for key: String in cfg:
		var e: Dictionary = cfg[key]
		if String(e.get("mode", "")) == "live" or String(e.get("custom", "")) != "":
			continue  # LIVE/自绘条目无烘焙产物
		var id := String(e.get("effect", ""))
		var opts := SkillVfx._entry_opts(e)
		var t0 := Time.get_ticks_msec()
		var baked: Dictionary = baker.bake(registry.load_effect(id), opts)
		var pick := _pick_frames(baked)
		var bbox := _union_bbox(baked, pick)
		var color_atlas := _build_atlas(baked.color, pick, bbox)
		var light_has := _has_light(baked, pick)
		var meta := {
			"fps": TARGET_FPS,
			"loop": bool(baked.loop),
			"frames": pick.size(),
			"w": bbox.size.x, "h": bbox.size.y,
			"origin": [int(baked.origin.x) - bbox.position.x, int(baked.origin.y) - bbox.position.y],
			"light": light_has,
			"source": id,
		}
		if light_has:
			var light_atlas := _build_atlas(baked.light, pick, bbox)
			# 有光层：color 与 light 帧同尺寸同网格，竖向拼接成单张 PNG（上 color 下 light）
			var full := Image.create(maxi(color_atlas.get_width(), light_atlas.get_width()), color_atlas.get_height() + light_atlas.get_height(), false, Image.FORMAT_RGBA8)
			full.blit_rect(color_atlas, Rect2i(0, 0, color_atlas.get_width(), color_atlas.get_height()), Vector2i(0, 0))
			full.blit_rect(light_atlas, Rect2i(0, 0, light_atlas.get_width(), light_atlas.get_height()), Vector2i(0, color_atlas.get_height()))
			total_bytes += _save(full, "%s/%s.png" % [OUT_DIR, key])
		else:
			total_bytes += _save(color_atlas, "%s/%s.png" % [OUT_DIR, key])
		var f := FileAccess.open("%s/%s.json" % [OUT_DIR, key], FileAccess.WRITE)
		f.store_string(JSON.stringify(meta))
		f.close()
		print("BAKED %s <- %s frames=%d %dx%d crop=%s %dms" % [key, id, pick.size(), bbox.size.x, bbox.size.y, bbox, Time.get_ticks_msec() - t0])
	print("ALL DONE total_png=", total_bytes, " bytes -> ", OUT_DIR)
	quit(0)


## 15fps 重采样：均匀取帧（含首末）
func _pick_frames(baked: Dictionary) -> Array:
	var n: int = baked.n
	var want: int = maxi(2, int(round(baked.n / float(baked.fps) * TARGET_FPS)))
	want = mini(want, n)
	var pick: Array = []
	for j in want:
		pick.append(clampi(int(round(j * (n - 1) / float(maxi(want - 1, 1)))), 0, n - 1))
	return pick


## 全部选中帧非透明像素的并集包围盒（color ∪ light）
func _union_bbox(baked: Dictionary, pick: Array) -> Rect2i:
	var minx := 99999
	var miny := 99999
	var maxx := -1
	var maxy := -1
	for fi: int in pick:
		for buf: Variant in [baked.color[fi], baked.light[fi]]:
			if buf == null:
				continue
			var b: Rect2i = _content_bbox(buf)
			if b.size.x <= 0:
				continue
			minx = mini(minx, b.position.x)
			miny = mini(miny, b.position.y)
			maxx = maxi(maxx, b.position.x + b.size.x - 1)
			maxy = maxi(maxy, b.position.y + b.size.y - 1)
	if maxx < 0:
		return Rect2i(0, 0, baked.size.x, baked.size.y)
	return Rect2i(minx, miny, maxx - minx + 1, maxy - miny + 1)


func _content_bbox(img: Image) -> Rect2i:
	var w := img.get_width()
	var h := img.get_height()
	var minx := w
	var miny := h
	var maxx := -1
	var maxy := -1
	for y in h:
		for x in w:
			if (img.get_pixel(x, y).a8) > 4:
				minx = mini(minx, x)
				miny = mini(miny, y)
				maxx = maxi(maxx, x)
				maxy = maxi(maxy, y)
	if maxx < 0:
		return Rect2i(0, 0, 0, 0)
	return Rect2i(minx, miny, maxx - minx + 1, maxy - miny + 1)


## 帧 → 网格图集（1px 间隔防串色）
func _build_atlas(frames: Array, pick: Array, bbox: Rect2i) -> Image:
	var fw: int = bbox.size.x
	var fh: int = bbox.size.y
	var cols := int(ceil(sqrt(pick.size())))
	var rows := int(ceil(pick.size() / float(cols)))
	var atlas := Image.create(cols * (fw + 1) + 1, rows * (fh + 1) + 1, false, Image.FORMAT_RGBA8)
	for k in pick.size():
		var src: Image = frames[pick[k]]
		if src == null:
			continue  # 该帧无光层：留透明
		var dst := Vector2i(1 + (k % cols) * (fw + 1), 1 + int(k / cols) * (fh + 1))
		atlas.blit_rect(src, bbox, dst)
	return atlas


func _has_light(baked: Dictionary, pick: Array) -> bool:
	for fi: int in pick:
		if baked.light[fi] != null:
			return true
	return false


func _save(img: Image, path: String) -> int:
	img.save_png(path)
	return FileAccess.get_file_as_bytes(path).size()
