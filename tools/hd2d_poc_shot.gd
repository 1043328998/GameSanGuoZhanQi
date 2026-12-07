extends SceneTree
## HD2D 光照 POC：用 Battle0001 真实底图渲染「关光照 / 开光照」对比图。
## 独立 SceneTree 脚本，不触碰 main.gd / 规则层。
## 走项目既有离屏渲染方式（屏外窗口 + 静音），用法：
##   Godot --path D:/game-01 --position -2400,-2400 \
##     --script res://tools/hd2d_poc_shot.gd -- --mode off --out <路径.png>
##   Godot ... -- --mode on --out <路径.png>

var _mode: String = "off"
var _out: String = ""
var _strength: float = 1.0


func _initialize() -> void:
	AudioServer.set_bus_mute(0, true)
	var args := OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		match args[i]:
			"--mode":
				i += 1
				_mode = args[i]
			"--out":
				i += 1
				_out = args[i]
			"--strength":
				i += 1
				_strength = float(args[i])
		i += 1
	if _out == "":
		printerr("FAIL: 缺少 --out")
		quit(2)

	# 与 Battle0001 同一张底图（Map0003.jpg），铺满视口
	var tex: Texture2D = load("res://assets/maps/Map0003.jpg")
	if tex == null:
		printerr("FAIL: 底图加载失败")
		quit(1)
	var sprite := Sprite2D.new()
	sprite.texture = tex
	sprite.centered = false
	sprite.position = Vector2.ZERO
	var vp_size: Vector2 = Vector2(1920, 1080)
	sprite.scale = vp_size / Vector2(tex.get_width(), tex.get_height())
	root.add_child(sprite)

	if _mode == "on":
		var ntex: Texture2D = load("res://assets/normals/maps/Map0003_normal.png")
		var mat := ShaderMaterial.new()
		mat.shader = load("res://scripts/hd2d/normal_lit.gdshader")
		mat.set_shader_parameter("normal_map", ntex)
		mat.set_shader_parameter("strength", _strength)
		sprite.material = mat

		# 方向光：模拟上午斜射侧光
		var light := DirectionalLight2D.new()
		light.color = Color(1.0, 0.94, 0.84)
		light.energy = 1.4
		light.rotation_degrees = -35.0
		root.add_child(light)
		print("[POC] 模式=开（法线图 + DirectionalLight2D 侧光, strength=", _strength, "）")
	else:
		print("[POC] 模式=关（原始贴图，无光照）")

	# 等首帧渲染稳定（屏外窗口首帧可能空）
	for _f: int in range(8):
		await process_frame

	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		printerr("FAIL: 截屏失败")
		quit(1)
	var err: int = img.save_png(ProjectSettings.globalize_path(_out))
	if err != OK:
		printerr("FAIL: 保存 PNG 失败 ", _out, " err=", err)
		quit(1)
	print("[POC] 已保存 ", _out, " (", img.get_width(), "x", img.get_height(), ")")
	quit(0)
