# 用 Godot 自身挂载导出的 pck，验证资源完整性
# 运行: Godot_v4.7.2-stable_win64.exe --headless --script tools/list_pck.gd -- "D:/game-01-web-export/index.pck"
extends SceneTree

func _walk(dir_path: String, out: Array) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	while true:
		var name := d.get_next()
		if name == "":
			break
		if name.begins_with("."):
			continue
		var p := dir_path.path_join(name)
		if d.current_is_dir():
			_walk(p, out)
		else:
			out.append(p)
	d.list_dir_end()

func _initialize() -> void:
	var pck: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "D:/game-01-web-export/index.pck"
	var ok := ProjectSettings.load_resource_pack(pck)
	print("挂载pck: ", ok, " -> ", pck)
	var files: Array = []
	_walk("res://", files)
	print("pck内文件总数: ", files.size())
	var ctex := 0
	var png_src := 0
	var samples: Array = []
	for f in files:
		if f.ends_with(".ctex"):
			ctex += 1
			if samples.size() < 5:
				samples.append(f)
		elif f.begins_with("res://assets/") and f.ends_with(".png"):
			png_src += 1
	print("导入贴图ctex数: ", ctex, "  源png数: ", png_src)
	print("ctex抽样: ", samples)
	# 关键测试：以游戏代码的方式加载几张实际贴图
	for probe in ["res://assets/avatars/avatar_01.png", "res://assets/ui/ui_sheet_master.png", "res://icon.svg"]:
		var exists := ResourceLoader.exists(probe)
		print("ResourceLoader.exists(", probe, ") = ", exists)
		if exists:
			var tex: Resource = load(probe)
			print("  -> load成功: ", tex != null, "  尺寸: ", tex.get("width") if tex and tex.get("width") else "?")
	quit()
