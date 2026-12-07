# 导出版完整性验证：把导出的 pck 挂到空项目上，逐项验证游戏引用的资源可解析
# 运行: Godot_v4.7.2-stable_win64.exe --headless --path <空项目目录> --script res://verify_export_pck.gd -- <pck路径> <游戏项目根>
# 原理：导出包内导入资源只有 .import 重映射、无源文件；ResourceLoader.exists 即导出版存在性口径
extends SceneTree

var _fail := 0
var _total := 0

func _check(kind: String, path: String, ok: bool) -> void:
	_total += 1
	if not ok:
		_fail += 1
		printerr("[FAIL] ", kind, " 不可解析: ", path)

func _walk_files(dir_path: String, exts: Array, out: Array) -> void:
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
			_walk_files(p, exts, out)
		else:
			for e in exts:
				if name.to_lower().ends_with(e):
					out.append(p)
					break
	d.list_dir_end()

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var pck: String = args[0]
	var game_root: String = args[1] if args.size() > 1 else "D:/game-01"
	var ok := ProjectSettings.load_resource_pack(pck)
	print("[VERIFY] 挂载 ", pck, " -> ", ok)
	if not ok:
		printerr("[FAIL] pck 挂载失败")
		quit(1)
		return

	# 1. 全部源贴图/字体（源文件不进包，须经 .import 重映射解析）
	var srcs: Array = []
	_walk_files(game_root.path_join("assets"), [".png", ".jpg", ".jpeg", ".webp", ".svg", ".ttf", ".otf"], srcs)
	for p in srcs:
		var rel: String = "res://" + p.trim_prefix(game_root).replace("\\", "/").trim_prefix("/")
		_check("贴图/字体", rel, ResourceLoader.exists(rel))
	print("[VERIFY] 贴图/字体源 ", srcs.size(), " 个")

	# 2. 数据 JSON 原样入包，FileAccess 可直读（双口径都验）
	var jsons: Array = []
	_walk_files(game_root.path_join("data"), [".json"], jsons)
	_walk_files(game_root.path_join("ability-db"), [".json"], jsons)
	for p in jsons:
		var rel: String = "res://" + p.trim_prefix(game_root).replace("\\", "/").trim_prefix("/")
		_check("数据JSON", rel, FileAccess.file_exists(rel))
	print("[VERIFY] 数据 JSON ", jsons.size(), " 个")

	# 3. 关键贴图抽样真实加载（头像/UI/图标/角色/立绘各一）
	for probe in ["res://assets/avatars/avatar_01.png", "res://assets/ui/ui_sheet_master.png",
			"res://assets/icons/talents/cavalry_hunter.png", "res://assets/portraits/Character_01.png",
			"res://assets/characters/sword_warden_down.png", "res://icon.svg"]:
		var tex: Variant = load(probe)
		_check("抽样加载", probe, tex != null)

	print("[VERIFY] 共 ", _total, " 项，失败 ", _fail, " 项")
	quit(1 if _fail > 0 else 0)
