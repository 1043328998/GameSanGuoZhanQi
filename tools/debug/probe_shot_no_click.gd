# -*- coding: utf-8 -*-
"""
probe_shot_no_click.gd — shot_runner 的无点击变体（仅截图，不做按钮断言）。

用途：README 配图等"不想要弹窗遮挡"的纯净截图。
用法（由人直接调，诊断一次性脚本，已结案后留在 tools/debug/）：
  godot --path . --position -2400,-2400 --script tools/debug/probe_shot_no_click.gd -- \
      --scene <场景.tscn> --out <输出.png> [--wait <帧数>]
"""
extends SceneTree


func _initialize() -> void:
	var scene_path := ""
	var out_path := ""
	var wait_frames := 10
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--scene":
				i += 1
				scene_path = args[i]
			"--out":
				i += 1
				out_path = args[i]
			"--wait":
				i += 1
				wait_frames = int(args[i])
		i += 1
	if scene_path == "" or out_path == "":
		printerr("FAIL: 缺少 --scene / --out 参数")
		quit(2)

	AudioServer.set_bus_mute(0, true)

	var res: Resource = ResourceLoader.load(scene_path)
	if res == null:
		printerr("FAIL: 场景加载失败 ", scene_path)
		quit(1)
	var node: Node = (res as PackedScene).instantiate()
	root.add_child(node)
	for _f in range(wait_frames):
		await process_frame

	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		printerr("FAIL: 截屏失败（headless 下渲染被禁用，需屏外窗口）")
		quit(1)
	if img.save_png(out_path) != OK:
		printerr("FAIL: 保存 PNG 失败 ", out_path)
		quit(1)
	print("[SHOT] 已保存 ", out_path)
	quit(0)
