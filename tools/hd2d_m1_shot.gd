extends SceneTree
## M1 验收截图：直接进 Battle0001 战场，离屏渲染存图。
## 避免 UI 按钮驱动（项目硬约定：驱动走接口/脚本，不靠按键截图）。
## 用法：
##   Godot --path D:/game-01 --position -2400,-2400 \
##     --script res://tools/hd2d_m1_shot.gd -- --out <路径.png>
##
## 开/关光照由 data/hd2d.json 的 enabled 决定；本脚本只读不写配置。
## 输出额外打印 HD2DService 状态，便于确认装配是否生效。

var _out: String = ""


func _initialize() -> void:
	AudioServer.set_bus_mute(0, true)
	var args := OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		if args[i] == "--out" and i + 1 < args.size():
			_out = args[i + 1]
			i += 2
		else:
			i += 1
	if _out == "":
		printerr("[M1-SHOT] FAIL: 缺少 --out")
		quit(2)

	# 预置关卡：切场景前写静态变量，main.gd _ready 会消费（与 test_action_flow 同套路）
	var main_script: Script = load("res://scripts/main.gd")
	main_script.set("pending_level_path", "res://data/levels/Battle0001.json")

	var packed: PackedScene = load("res://scenes/main.tscn")
	if packed == null:
		printerr("[M1-SHOT] FAIL: main.tscn 加载失败")
		quit(1)
	var inst: Node = packed.instantiate()
	root.add_child(inst)

	# 等若干帧让 main _ready → _build_world → 底图装配 + 渲染稳定
	for _f: int in range(24):
		await process_frame

	# 探查装配状态（只读）
	var hd2d = inst.get("hd2d")
	if hd2d != null and hd2d.has_method("is_active"):
		print("[M1-SHOT] HD2D active=", hd2d.call("is_active"))
		var board = inst.get("board")
		if board != null:
			var bg = board.get("_bg_sprite")
			if bg != null and bg is Sprite2D:
				print("[M1-SHOT] bg material=", (bg as Sprite2D).material)
	else:
		printerr("[M1-SHOT] WARN: hd2d 服务未找到")

	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		printerr("[M1-SHOT] FAIL: 截屏失败")
		quit(1)
	var err: int = img.save_png(ProjectSettings.globalize_path(_out))
	if err != OK:
		printerr("[M1-SHOT] FAIL: 保存 PNG 失败 ", _out, " err=", err)
		quit(1)
	print("[M1-SHOT] 已保存 ", _out, " (", img.get_width(), "x", img.get_height(), ")")
	quit(0)
