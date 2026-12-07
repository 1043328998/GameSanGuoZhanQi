extends SceneTree
## HD2D 法线图生成器（纯 Godot Image API，无第三方依赖）。
## 从源图亮度生成切线空间法线图（Sobel 算子）。
##
## 用法（Godot 4.7）：
##   单图：Godot --headless --path D:/game-01 --script res://tools/gen_normal_maps.gd -- <src> <dst> [strength] [max_dim]
##   批量：Godot --headless --path D:/game-01 --script res://tools/gen_normal_maps.gd -- --batch <类别|all> [--force] [--max-dim N]
##   契约自检（供 Python 校验口径一致）：--emit-contract
##
## 批量模式：扫描 assets/<类别>/ 下所有 png/jpg，输出路径由 NormalMap.path_for 唯一推导
##   （三处共用同一纯函数：注入/生成/校验，杜绝口径漂移）。
##   增量：法线图存在且 mtime >= 源图则跳过；--force 强制全量重算。
##   强度：按类别读 hd2d.json 的 strength 配置，不写死。
##   大图降采样到 max_dim（默认 1024，UV 归一化采样精度够用）。

const CONFIG_PATH := "res://data/hd2d.json"
const CATEGORIES := ["maps", "tiles", "characters"]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		_printerr_usage()
		quit(2)
	if args[0] == "--emit-contract":
		_emit_contract()
		quit(0)
		return
	if args[0] == "--batch":
		_run_batch(args)
		quit(0)
		return
	_run_single(args)


func _printerr_usage() -> void:
	printerr("FAIL: 用法 gen_normal_maps.gd -- <src> <dst> [strength] [max_dim]")
	printerr("      gen_normal_maps.gd -- --batch <类别|all> [--force] [--max-dim N]")
	printerr("      gen_normal_maps.gd -- --emit-contract")


# ---------------- 单图模式（保留原行为）----------------

func _run_single(args: Array) -> void:
	if args.size() < 2:
		_printerr_usage()
		quit(2)
	var src: String = args[0]
	var dst: String = args[1]
	var strength: float = 2.0
	if args.size() >= 3:
		strength = float(args[2])
	var max_dim: int = 1024
	if args.size() >= 4:
		max_dim = int(args[3])
	_generate(src, dst, strength, max_dim)
	quit(0)


# ---------------- 批量模式 ----------------

func _run_batch(args: Array) -> void:
	if args.size() < 2 or (not CATEGORIES.has(args[1]) and args[1] != "all"):
		_printerr_usage()
		quit(2)
	var category: String = args[1]
	var force := false
	var max_dim: int = 1024
	var i: int = 2
	while i < args.size():
		match args[i]:
			"--force":
				force = true
			"--max-dim":
				i += 1
				if i < args.size():
					max_dim = int(args[i])
		i += 1

	var strength_map := _load_strengths()
	var cats: Array = CATEGORIES if category == "all" else [category]
	var total: int = 0
	var made: int = 0
	var skipped: int = 0
	for cat: String in cats:
		var src_dir: String = "res://assets/" + cat
		var strength: float = float(strength_map.get(cat, strength_map.get("default", 0.5)))
		for src: String in _scan_images(src_dir):
			total += 1
			var dst: String = NormalMap.path_for(src)
			if dst.is_empty():
				printerr("[BATCH] 跳过（契约推导失败）: ", src)
				continue
			if not force and _is_fresh(src, dst):
				skipped += 1
				continue
			if _generate(src, dst, strength, max_dim):
				made += 1
	print("[BATCH] 类别=%s 扫描=%d 生成=%d 跳过(增量)=%d" % [category, total, made, skipped])


func _scan_images(dir_path: String) -> Array:
	var out := []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var full: String = dir_path.path_join(name)
		if dir.current_is_dir():
			# characters/<class_id>/ 子目录也要扫（序列帧条带）
			out.append_array(_scan_images(full))
		elif name.ends_with(".png") or name.ends_with(".jpg"):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _is_fresh(src: String, dst: String) -> bool:
	var src_file := FileAccess.open(src, FileAccess.READ)
	var dst_file := FileAccess.open(dst, FileAccess.READ)
	if src_file == null or dst_file == null:
		return false
	if src_file.get_length() == 0 or dst_file.get_length() == 0:
		return false
	# mtime：法线图 >= 源图即认为新鲜（正式图换代后源图更新会重算）
	var st: int = int(FileAccess.get_modified_time(src))
	var dt: int = int(FileAccess.get_modified_time(dst))
	return dt >= st


# ---------------- 契约导出（Python 口径一致性自检用）----------------

func _emit_contract() -> void:
	# 输出一组源图 → 法线图映射向量（JSON），供 Python 校验其 normal_path_for 实现一致
	var samples := [
		"res://assets/maps/Map0003.jpg",
		"res://assets/maps/City0001.jpg",
		"res://assets/tiles/plain_2.png",
		"res://assets/tiles/forest.png",
		"res://assets/characters/sword_warden_down.png",
		"res://assets/characters/sword_warden/idle_down.png",
		"res://assets/characters/lancer/attack_right.png",
		"res://assets/normals/maps/Map0003_normal.png",  # 已是法线图应原样
	]
	var pairs := []
	for s in samples:
		pairs.append({"src": s, "normal": NormalMap.path_for(s)})
	print("[CONTRACT] " + JSON.stringify(pairs))


# ---------------- 核心生成 ----------------

func _load_strengths() -> Dictionary:
	var out := {"default": 0.5, "maps": 0.5, "tiles": 0.5, "characters": 0.35}
	if not FileAccess.file_exists(CONFIG_PATH):
		return out
	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if f == null:
		return out
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed == null or typeof(parsed) != TYPE_DICTIONARY:
		return out
	var s: Variant = (parsed as Dictionary).get("strength", {})
	if typeof(s) != TYPE_DICTIONARY:
		return out
	for k: Variant in (s as Dictionary):
		out[str(k)] = float(s[k])
	return out


func _generate(src: String, dst: String, strength: float, max_dim: int) -> bool:
	var img := Image.new()
	var load_err: int = img.load(ProjectSettings.globalize_path(src))
	if load_err != OK or img.is_empty():
		printerr("[NORMAL] FAIL 源图加载失败 ", src, " err=", load_err)
		return false
	# 降采样：GDScript 逐像素 Sobel 在 400 万像素上会超时；法线图按 UV 归一化采样，
	# 1024 宽精度足够（正式管线可上 shader 或 Pillow 后取消此限制）
	var longest: int = maxi(img.get_width(), img.get_height())
	if longest > max_dim:
		var scale: float = float(max_dim) / float(longest)
		img.resize(int(float(img.get_width()) * scale), int(float(img.get_height()) * scale), Image.INTERPOLATE_BILINEAR)

	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var w: int = img.get_width()
	var h: int = img.get_height()
	var pix: PackedByteArray = img.get_data()

	# 亮度数组（Rec.709 近似）——像素画大块平色，Sobel 只在边缘产生法线扰动
	var lum := PackedFloat32Array()
	lum.resize(w * h)
	for idx: int in range(w * h):
		var o: int = idx * 4
		var r: float = float(pix[o]) / 255.0
		var g: float = float(pix[o + 1]) / 255.0
		var b: float = float(pix[o + 2]) / 255.0
		lum[idx] = 0.2126 * r + 0.7152 * g + 0.0722 * b

	# 输出直接写字节缓冲（set_pixel 逐像素调用 400 万次会超时）
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var outp: PackedByteArray = out.get_data()
	for y: int in range(h):
		for x: int in range(w):
			var l: float = _lum_at(lum, w, h, x - 1, y - 1)
			var c: float = _lum_at(lum, w, h, x, y - 1)
			var r: float = _lum_at(lum, w, h, x + 1, y - 1)
			var d: float = _lum_at(lum, w, h, x - 1, y)
			var f: float = _lum_at(lum, w, h, x + 1, y)
			var n: float = _lum_at(lum, w, h, x - 1, y + 1)
			var e: float = _lum_at(lum, w, h, x, y + 1)
			var g: float = _lum_at(lum, w, h, x + 1, y + 1)
			var dx: float = (r + 2.0 * f + g) - (l + 2.0 * d + n)
			var dy: float = (n + 2.0 * e + g) - (l + 2.0 * c + r)
			var nx: float = -dx * strength
			var ny: float = -dy * strength
			var nz: float = 1.0
			var len: float = sqrt(nx * nx + ny * ny + nz * nz)
			if len > 0.0:
				nx /= len
				ny /= len
				nz /= len
			var o: int = (y * w + x) * 4
			outp[o] = int(clampf((nx + 1.0) * 0.5, 0.0, 1.0) * 255.0)
			outp[o + 1] = int(clampf((ny + 1.0) * 0.5, 0.0, 1.0) * 255.0)
			outp[o + 2] = int(clampf((nz + 1.0) * 0.5, 0.0, 1.0) * 255.0)
			outp[o + 3] = 255
	out.set_data(w, h, false, Image.FORMAT_RGBA8, outp)

	# 确保输出目录存在
	var dst_abs: String = ProjectSettings.globalize_path(dst)
	DirAccess.make_dir_recursive_absolute(dst_abs.get_base_dir())
	var err: int = out.save_png(dst_abs)
	if err != OK:
		printerr("[NORMAL] FAIL 保存法线图失败 ", dst, " err=", err)
		return false
	print("[NORMAL] 已生成 %s (%dx%d, strength=%s)" % [dst, w, h, strength])
	return true


func _lum_at(a: PackedFloat32Array, w: int, h: int, x: int, y: int) -> float:
	if x < 0 or x >= w or y < 0 or y >= h:
		return 0.5
	return a[y * w + x]
