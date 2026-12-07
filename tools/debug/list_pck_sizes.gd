# 一次性诊断：挂载导出的 exe（内嵌 pck），逐文件输出路径与包内大小
# 运行: Godot_v4.7.2-stable_win64_console.exe --headless --path <空项目> --script list_pck_sizes.gd -- <exe路径>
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
	var args := OS.get_cmdline_user_args()
	var ok := ProjectSettings.load_resource_pack(args[0])
	if not ok:
		printerr("[FAIL] 挂载失败")
		quit(1)
		return
	var files: Array = []
	_walk("res://", files)
	_walk("res://.godot", files)  # 显式走进隐藏目录（导入产物 .ctex/.stex 在这）
	for f in files:
		var fa := FileAccess.open(f, FileAccess.READ)
		var sz := fa.get_length() if fa != null else -1
		print(f, "\t", sz)
	quit(0)
