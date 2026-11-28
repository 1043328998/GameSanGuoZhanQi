extends SceneTree
## 关卡数据模型测试（关卡配置工具 3A-1，方案 §3A-3 测试闭环提前到 3A-1 落基线）：
## JSON roundtrip（语义相等）、地形格式口径、未识别字段保留、界外/无变化防御。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_level_data.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const EditorPanel = preload("res://addons/level_editor/editor_panel.gd")
const TMP := "res://data/levels/_tmp_level_data_test.json"
const TMP_SCENE := "res://assets/scenes/_tmp_level_data_test_scene.json"

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  PASS  " + label)
	else:
		failures += 1
		print("  FAIL  " + label)


func _run() -> void:
	_test_format_parse()
	_test_create_roundtrip()
	_test_map1001_roundtrip()
	_test_scene_resolution()
	_test_split_level_model()
	_test_background()
	_test_unknown_field_preserved()
	_test_bounds_and_noop()
	_test_placement_valid()
	_test_unit_commands()
	_test_resize()
	_test_class_catalog_sync()
	_test_objectives()
	_test_camera()
	_test_deploy()
	_test_size_tiers()
	await _test_unit_facing()  # 敌方朝向入口（2026-11-20 批次）：数据层 + 完整 UI 路径
	await _test_unit_ai()  # 单角色 AI（2026-11-26 AI 类型批次）：数据层 + 完整 UI 路径
	await _test_ai_summary()  # AI 总览（2026-11-27 批次）：行文本/三色口径/标红/摘要计数/点行跳转
	await _test_board_background()
	await _test_cell_flags()
	await _test_canvas_input_path()  # 协程必须 await：否则 _run 不等它，quit() 先跑，用例停在首个 await 之后
	await _test_camera_deploy_canvas_path()  # 视角/布阵（2026-11-15 批次）：画布点击经面板写 LevelData
	# 清理临时文件
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
	if FileAccess.file_exists(TMP_SCENE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_SCENE))
	print("关卡数据测试：%s，%d 项通过" % ["全绿" if failures == 0 else "有失败", checks - failures])
	quit(1 if failures > 0 else 0)


## 地形值格式/解析口径（与手册 §5.3 一致）
func _test_format_parse() -> void:
	_check(LevelData.format_terrain("plain", 1) == "", "plain#1 = 空地不存（擦除语义）")
	_check(LevelData.format_terrain("obstacle", 1) == "obstacle", "obstacle Ⅰ级只写类型名")
	_check(LevelData.format_terrain("forest", 3) == "forest#3", "forest Ⅲ级写 #高度")
	var info: Dictionary = LevelData.parse_terrain_value("forest#2")
	_check(str(info["type"]) == "forest" and int(info["h"]) == 2, "解析 forest#2")
	info = LevelData.parse_terrain_value("obstacle")
	_check(str(info["type"]) == "obstacle" and int(info["h"]) == 1, "解析无后缀 = Ⅰ级")
	info = LevelData.parse_terrain_value("plain#9")
	_check(int(info["h"]) == 4, "越界高度钳到 4")


## 新建 + 地形操作 + 保存 + 读回，doc 语义相等
func _test_create_roundtrip() -> void:
	var d: RefCounted = LevelData.create("测试关", 12, 10)
	_check(d.get_grid_width() == 12 and d.get_grid_height() == 10, "create 尺寸")
	_check(d.set_terrain(3, 2, "obstacle", 1), "画障碍成功")
	_check(d.set_terrain(4, 4, "forest", 2), "画森林#2成功")
	_check(d.set_terrain(10, 9, "plain", 3), "画plain#3成功")
	_check(not d.set_terrain(3, 2, "obstacle", 1), "重复画同值 = 无变化")
	_check(d.erase_terrain(4, 4), "擦除成功")
	_check(not d.set_terrain(-1, 0, "forest", 1), "界外拒绝")
	_check(not d.set_terrain(12, 0, "forest", 1), "界外拒绝（等于宽度）")
	_check(bool(d.save_to_file(TMP)), "保存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null, "读回成功")
	if r != null:
		_check(r.doc == d.doc, "roundtrip doc 语义相等")
		_check(r.get_terrain(10, 9) == {"type": "plain", "h": 3}, "读回 plain#3")
		_check(str(r.get_terrain(4, 4)["type"]) == "plain", "擦除后恢复平地")


## 现有 Map1001 原样往返（与运行时读取口径一致；分层后关卡 JSON 无内联场景字段，
## 地貌经绑定场景访问器读；roundtrip 比的是 level doc 本体）
func _test_map1001_roundtrip() -> void:
	var d: RefCounted = LevelData.load_from_file("res://data/levels/Map1001.json")
	_check(d != null, "Map1001 读入")
	if d == null:
		return
	_check(d.get_level_name() == "Map1001", "关卡名")
	_check(d.is_split() and (d.get_scene_paths() as Array).size() == 1, "分离格式：scenes 引用 1 项")
	_check(d.get_grid_width() == 36 and d.get_grid_height() == 22, "棋盘尺寸（来自场景）")
	_check(d.get_terrains_dict().size() == 469, "terrains 469 项（只记非平地，来自场景）")
	_check(d.doc["units"].size() == 6, "units 6 个（2026-11-18 起 Map1001 = 在役布阵关；v6 起阵容 6 敌：重盾/弓手/轻骑/剑卫/重骑/火策士）")
	_check(d.save_to_file(TMP), "Map1001 另存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.doc == d.doc, "Map1001 roundtrip 语义相等")


## 场景/关卡分层（2026-11-15）：catalog.load_level 场景引用解析——
## 分体合并（几何/地貌/底图来自场景，units 按 scene 下标过滤）、缺场景文件报错、场景坏 JSON 报错、
## 多场景列表取首场、旧内联格式原样直通（不合并不过滤）
func _test_scene_resolution() -> void:
	# 场景文件：几何 + 地貌 + 底图（关卡层这些字段一律以场景为真相源）
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/scenes"))
	var sf := FileAccess.open(TMP_SCENE, FileAccess.WRITE)
	sf.store_string(JSON.stringify({
		"name": "tmp_scene", "grid_width": 8, "grid_height": 6, "cell_size": 64,
		"background": "res://assets/maps/level01_world.png",
		"terrains": {"1,1": "forest#2"},
	}))
	sf.close()
	# 分体关卡：scenes 有序列表 + 跨场景单位（scene 缺省 = 0 = 首场）
	var lf := FileAccess.open(TMP, FileAccess.WRITE)
	lf.store_string(JSON.stringify({
		"name": "tmp_split_level",
		"scenes": [TMP_SCENE, "res://assets/scenes/not_exists_second.json"],
		"units": [
			{"team": "player", "x": 2, "y": 2, "size": 1},
			{"team": "enemy", "x": 3, "y": 3, "size": 1, "scene": 1},
		],
		"objectives": {"victory": "歼灭所有敌人", "defeat": "我方全灭", "turn_limit": 0, "must_survive": []},
	}))
	lf.close()
	var catalog := CatalogDB.new()
	var res: Dictionary = catalog.load_level(TMP)
	_check(res.has("data") and not res.has("error"), "分体关卡加载成功")
	var d: Dictionary = res.get("data", {})
	_check(int(d.get("grid_width", 0)) == 8 and int(d.get("grid_height", 0)) == 6
		and int(d.get("cell_size", 0)) == 64, "几何字段合并自场景")
	_check(str(d.get("background", "")) == "res://assets/maps/level01_world.png", "底图合并自场景")
	_check(str((d.get("terrains", {}) as Dictionary).get("1,1", "")) == "forest#2", "地貌合并自场景")
	_check((d.get("units", []) as Array).size() == 1
		and str(d["units"][0].get("team", "")) == "player", "units 只保留首场（scene 缺省 0），scene 1 被过滤")
	_check(typeof(d.get("objectives")) == TYPE_DICTIONARY, "objectives 关卡级字段保留")
	# 单位带 scene 显式 0：与缺省同待遇（JSON 浮点坑：0.0 经 int() 归一）
	lf = FileAccess.open(TMP, FileAccess.WRITE)
	lf.store_string(JSON.stringify({"name": "t", "scenes": [TMP_SCENE],
		"units": [{"team": "enemy", "x": 0, "y": 0, "scene": 0.0}]}))
	lf.close()
	res = catalog.load_level(TMP)
	_check((res.get("data", {}).get("units", []) as Array).size() == 1, "scene: 0.0（JSON 浮点）归一为首场")
	# 缺场景文件 / 场景坏 JSON：error 出口（与关卡缺失同口径，不静默放行）
	lf = FileAccess.open(TMP, FileAccess.WRITE)
	lf.store_string(JSON.stringify({"name": "t", "scenes": ["res://assets/scenes/not_exists.json"], "units": []}))
	lf.close()
	res = catalog.load_level(TMP)
	_check(res.has("error") and not res.has("data"), "场景文件缺失 = error 出口")
	sf = FileAccess.open(TMP_SCENE, FileAccess.WRITE)
	sf.store_string("{bad json")
	sf.close()
	lf = FileAccess.open(TMP, FileAccess.WRITE)
	lf.store_string(JSON.stringify({"name": "t", "scenes": [TMP_SCENE], "units": []}))
	lf.close()
	res = catalog.load_level(TMP)
	_check(res.has("error") and not res.has("data"), "场景 JSON 解析失败 = error 出口")
	# 旧内联格式直通：无 scenes 字段 → 不合并、不过滤（含 scene 键的单位也原样保留）
	sf = FileAccess.open(TMP_SCENE, FileAccess.WRITE)
	sf.store_string(JSON.stringify({"name": "s", "grid_width": 99, "terrains": {"0,0": "forest"}}))
	sf.close()
	lf = FileAccess.open(TMP, FileAccess.WRITE)
	lf.store_string(JSON.stringify({"name": "legacy", "grid_width": 12, "grid_height": 10,
		"terrains": {"2,2": "obstacle"}, "units": [{"team": "player", "x": 1, "y": 1, "scene": 1}]}))
	lf.close()
	res = catalog.load_level(TMP)
	d = res.get("data", {})
	_check(int(d.get("grid_width", 0)) == 12 and str((d.get("terrains", {}) as Dictionary).get("2,2", "")) == "obstacle"
		and (d.get("units", []) as Array).size() == 1, "旧内联格式原样直通（不合并不过滤）")


## 分离格式关卡模型（M2）：create_split 伴随场景、单位 scene 下标盖章、
## 跨场景单位互不重叠、convert_to_split 场景键抽出、场景切换/移除下标顺移、
## 关卡保存不内联场景数据（场景经 save_scene_to 单独落盘并登记引用）
func _test_split_level_model() -> void:
	const SCENE_A := "res://assets/scenes/_tmp_split_scene_a.json"
	const SCENE_B := "res://assets/scenes/_tmp_split_scene_b.json"
	const LEVEL := "res://data/levels/_tmp_split_level.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/scenes"))
	for p: String in [SCENE_A, SCENE_B, LEVEL, LEVEL + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	# 两个场景文件（不同地貌，便于验证切换）
	var f := FileAccess.open(SCENE_A, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "sa", "grid_width": 10, "grid_height": 8,
		"cell_size": 64, "terrains": {"1,1": "obstacle"}}))
	f.close()
	f = FileAccess.open(SCENE_B, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "sb", "grid_width": 12, "grid_height": 10,
		"cell_size": 64, "terrains": {"2,2": "forest#2"}}))
	f.close()
	# 分离关卡：scenes 有序列表 + 跨场景单位（scene 缺省 = 0；显式 1）
	f = FileAccess.open(LEVEL, FileAccess.WRITE)
	f.store_string(JSON.stringify({
		"name": "split_lv", "scenes": [SCENE_A, SCENE_B],
		"units": [
			{"character": "chr_light_cavalry", "team": "player", "x": 0, "y": 0, "size": 1},
			{"character": "chr_heavy_guard", "team": "enemy", "x": 5, "y": 5, "size": 1, "scene": 1},
		],
		"objectives": {"victory": "歼灭所有敌人", "defeat": "我方全灭", "turn_limit": 0, "must_survive": []},
	}))
	f.close()
	var d: RefCounted = LevelData.load_from_file(LEVEL)
	_check(d != null and d.is_split(), "分离格式读入（is_split）")
	_check(d.get_grid_width() == 10 and d.get_terrain(1, 1)["type"] == "obstacle",
		"首场绑定：几何/地貌来自场景 A")
	_check(d.get_units().size() == 1 and not d.get_units()[0].has("scene"),
		"首场单位子列表（scene 1 单位不在内；scene 键缺省 = 0 不盖章）")
	# 跨场景单位互不重叠：首场 (5,5) 虽与 scene1 单位坐标重叠，但首场合法
	_check(d.placement_valid(Vector2i(5, 5), 1), "跨场景单位不占本场格子（坐标同位置仍合法）")
	_check(d.unit_index_at(Vector2i(0, 0)) == 0 and d.unit_index_at(Vector2i(5, 5)) == -1,
		"首场单位反查（scene1 单位查不到）")
	# 切换场景：几何/地貌/单位子列表全部跟随
	d.set_scene_index(1)
	_check(d.get_grid_width() == 12 and d.get_terrain(2, 2)["type"] == "forest"
		and int(d.get_terrain(2, 2)["h"]) == 2, "切场景 1：几何/地貌来自场景 B")
	_check(d.get_units().size() == 1 and str(d.get_units()[0].get("character", "")) == "chr_heavy_guard",
		"切场景 1：单位子列表跟随")
	_check(d.unit_index_at(Vector2i(5, 5)) == 0, "切场景 1：单位反查跟随")
	# 新增单位按当前场景盖章
	var new_idx: int = d.add_unit({"character": "chr_bow_soldier", "team": "enemy", "x": 7, "y": 7, "size": 1})
	_check(new_idx == 1 and int(d.get_units()[1].get("scene", -1)) == 1, "add_unit 按当前场景盖章 scene=1")
	# 移除场景 0：其上单位删除，scene 1 单位顺移为 scene 0
	_check(d.remove_scene_at(0), "remove_scene_at(0) 成功")
	_check((d.get_scene_paths() as Array).size() == 1, "scenes 列表剩 1 项")
	_check(int(d.doc["units"][0].get("scene", -1)) == 0
		and str(d.doc["units"][0].get("character", "")) == "chr_heavy_guard",
		"原 scene1 单位顺移为 scene0；首场单位已随场景删除")
	_check(d.get_units().size() == 2, "顺移后新首场单位子列表 = 2")
	# convert_to_split：旧内联关卡的场景键抽出、level doc 不再内联
	var legacy: RefCounted = LevelData.create("内联关", 8, 6)
	legacy.set_terrain(3, 3, "forest", 2)
	legacy.set_background("res://assets/maps/level01_world.png")
	legacy.convert_to_split()
	_check(legacy.is_split() and not legacy.doc.has("terrains") and not legacy.doc.has("background")
		and not legacy.doc.has("grid_width"), "convert_to_split：场景键从 level doc 摘除")
	_check(legacy.get_grid_width() == 8 and str(legacy.get_terrain(3, 3)["type"]) == "forest"
		and legacy.get_background() == "res://assets/maps/level01_world.png",
		"convert_to_split：场景数据经绑定场景仍可读写")
	# save_scene_to：落盘 + 空 scenes 列表自动登记引用
	_check(legacy.save_scene_to(SCENE_B), "save_scene_to 落盘成功")
	_check((legacy.get_scene_paths() as Array) == [SCENE_B], "空 scenes 列表自动登记场景引用")
	# 重建 B 文件（上面被 legacy 场景覆盖）：供 roundtrip 绑定
	f = FileAccess.open(SCENE_B, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "sb", "grid_width": 12, "grid_height": 10,
		"cell_size": 64, "terrains": {"2,2": "forest#2"}}))
	f.close()
	# 关卡保存不含场景键；roundtrip 后仍分离
	_check(legacy.save_to_file(LEVEL), "分离关卡保存成功")
	_check(not FileAccess.get_file_as_string(LEVEL).contains("\"terrains\""),
		"关卡文件不含内联 terrains（场景数据在场景文件）")
	var r: RefCounted = LevelData.load_from_file(LEVEL)
	_check(r != null and r.is_split() and (r.get_scene_paths() as Array).size() == 1,
		"分离关卡 roundtrip：scenes 引用保留")
	# 清理
	for p2: String in [SCENE_A, SCENE_B, LEVEL]:
		if FileAccess.file_exists(p2):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p2))


## 背景底图（美术资源）：Map1001 已挂整图底图（字符串格式）；字典/字符串两格式读写、set/clear roundtrip
func _test_background() -> void:
	var d: RefCounted = LevelData.load_from_file("res://data/levels/Map1001.json")
	_check(d != null and d.get_background() == "res://assets/maps/level01_world.png",
		"Map1001 底图字段读出")
	_check(d != null and d.get_background_region() == Rect2i(),
		"Map1001 字符串格式底图 = 整图（取景框空 Rect2i）")
	var s: RefCounted = LevelData.create("无底图", 4, 4)
	_check(s.get_background() == "" and not s.doc.has("background"), "无底图 = 无键")
	_check(s.get_background_region() == Rect2i(), "无底图 = 取景框为空 Rect2i")
	s.set_background("res://assets/maps/level01_world.png")
	_check(s.doc.get("background") == "res://assets/maps/level01_world.png", "整图模式写字符串（旧格式兼容）")
	s.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.get_background() == "res://assets/maps/level01_world.png"
		and r.get_background_region() == Rect2i(), "整图 roundtrip，取景框按整图处理")
	# 取景框模式：写字典 {path, region}，roundtrip 保真
	s.set_background("res://assets/maps/level01_world.png", Rect2i(100, 50, 800, 600))
	_check(s.get_background_region() == Rect2i(100, 50, 800, 600), "取景框写入/读出")
	s.save_to_file(TMP)
	r = LevelData.load_from_file(TMP)
	_check(r != null and r.get_background_region() == Rect2i(100, 50, 800, 600), "取景框 roundtrip")
	_check(r != null and typeof(r.doc["background"]) == TYPE_DICTIONARY, "取景模式存字典格式")
	# 旧字符串 JSON 直读兼容（历史关卡）：无 region 键，取景框返回空（= 整图）
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string('{"name": "旧档", "background": "res://assets/maps/level01_world.png"}')
	f.close()
	r = LevelData.load_from_file(TMP)
	_check(r != null and r.get_background() == "res://assets/maps/level01_world.png"
		and r.get_background_region() == Rect2i(), "旧字符串格式直读 = 整图")
	r.set_background("")
	_check(not r.doc.has("background"), "清除 = 键移除")


## 未识别的顶层字段原样保留（战役字段、未来扩展字段不丢）
func _test_unknown_field_preserved() -> void:
	var d: RefCounted = LevelData.create("扩展", 8, 8)
	d.doc["ai_profile"] = "aggressive"
	d.doc["custom_note"] = {"a": 1, "b": [1, 2, 3]}
	d.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	# 注意：JSON.parse 数字一律 float，字典/数组 == 对类型敏感——期望写浮点（Godot 已知坑）
	_check(r != null and str(r.doc.get("ai_profile")) == "aggressive"
		and r.doc.get("custom_note") == {"a": 1.0, "b": [1.0, 2.0, 3.0]}, "扩展字段 roundtrip 保留")


## 缺省补齐：字段残缺的档也能读
func _test_bounds_and_noop() -> void:
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string('{"name": "残档", "grid_width": 6}')
	f.close()
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.get_grid_height() == LevelData.DEFAULT_HEIGHT
		and r.doc["terrains"] == {} and r.doc["units"] == [], "残档缺省补齐（高/terrains/units）")


## 出生校验（3A-2）：与运行时同源——Map1001 全部单位反向验证 + 各类非法用例
func _test_placement_valid() -> void:
	var d: RefCounted = LevelData.load_from_file("res://data/levels/Map1001.json")
	_check(d != null, "校验：Map1001 读入")
	if d == null:
		return
	var units: Array = d.get_units()
	for i: int in units.size():
		var u: Dictionary = units[i]
		var anchor := Vector2i(int(u["x"]), int(u["y"]))
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		_check(d.placement_valid(anchor, usz, i),
			"反向验证：Map1001 单位 %d（%s %s）合法" % [i, u.get("team", "?"), u.get("name", "?")])
	# 非法用例：障碍格 / 与他单位重叠 / 越界（高度>体型用例见下方合成关）
	_check(not d.placement_valid(Vector2i(3, 0), 1), "障碍格拒绝")
	_check(not d.placement_valid(Vector2i(16, 12), 2), "2×2 footprint 与轻骑兵/弓兵重叠拒绝")
	_check(not d.placement_valid(Vector2i(35, 21), 2), "footprint 伸出右边界拒绝")
	_check(not d.placement_valid(Vector2i(-1, 0), 1), "负坐标拒绝")
	# 单位格反查（与游戏点选口径一致；Map1001 全 1×1 阵容）
	_check(d.unit_index_at(Vector2i(15, 11)) == 0, "重盾兵格反查 = 下标 0")
	_check(d.unit_index_at(Vector2i(25, 15)) == -1, "空格反查 = -1")
	# 高度≤体型（合成关，隔离单位占用干扰）
	var s: RefCounted = LevelData.create("高度关", 12, 10)
	s.set_terrain(5, 5, "forest", 2)
	_check(not s.placement_valid(Vector2i(5, 5), 1), "forest#2 上 1×1 拒绝（高度>体型）")
	_check(s.placement_valid(Vector2i(5, 5), 2), "forest#2 上 2×2 通过（高度≤体型）")
	_check(s.placement_valid(Vector2i(5, 5), 3), "forest#2 上 3×3 通过（高度≤体型）")


## 单位 command（3A-2）：增改迁移删 + 缺省补齐 roundtrip
func _test_unit_commands() -> void:
	var d: RefCounted = LevelData.create("单位关", 12, 10)
	var idx: int = d.add_unit({"team": "player", "name": "策士", "class": "tactician",
		"level": 3, "x": 3, "y": 6, "skills": ["fire_plan"]})
	_check(idx == 0, "add_unit 返回下标")
	_check(d.get_units()[0]["size"] == 1 and d.get_units()[0]["skills"] == ["fire_plan"],
		"size 缺省补 1 / skills 保留")
	var idx2: int = d.add_unit({"team": "enemy", "name": "泰坦", "class": "titan",
		"level": 1, "x": 8, "y": 0, "size": 3})
	# 2026-11-08：add_unit 不再默认注入 skills——空 skills 键会经"关卡覆盖档案"清空角色档案技能
	_check(not d.get_units()[1].has("skills"), "skills 缺省不注入（引用档案时不覆盖）")
	_check(d.update_unit(idx, {"level": 5, "name": "大策士"}), "update_unit 成功")
	_check(d.get_units()[0]["level"] == 5 and d.get_units()[0]["name"] == "大策士", "update_unit 生效")
	_check(d.move_unit(idx, Vector2i(4, 6)) and d.get_units()[0]["x"] == 4, "move_unit 生效")
	_check(not d.move_unit(99, Vector2i.ZERO), "非法下标拒绝")
	_check(d.remove_unit(idx2) and d.get_units().size() == 1, "remove_unit 生效")
	d.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	# int/float 坑（台账 #26）：JSON 往返数字变 float，字典 == 类型敏感——逐字段比（标量 == 数值等价）
	if r == null:
		_check(false, "单位 command roundtrip 语义相等")
	else:
		var ru: Dictionary = r.get_units()[0]
		_check(r.get_units().size() == 1 and str(ru["name"]) == "大策士"
			and str(ru["team"]) == "player" and str(ru["class"]) == "tactician"
			and int(ru["level"]) == 5 and int(ru["x"]) == 4 and int(ru["y"]) == 6
			and ru["skills"] == ["fire_plan"], "单位 command roundtrip 语义相等")


## 单位出生朝向（2026-11-20 批次）：dir 字段随关卡 JSON 往返；
## update_unit 置 null = 删键（检查器重置回缺省 down 时省键，与关卡省键惯例一致）；
## 完整 UI 路径：笔刷带朝向放置 → 检查器改朝向 → 重置回 down 删键
func _test_unit_facing() -> void:
	var d: RefCounted = LevelData.create("朝向关", 12, 10)
	d.add_unit({"team": "enemy", "character": "chr_titan", "x": 2, "y": 2, "dir": "left"})
	_check(str(d.get_units()[0].get("dir")) == "left", "add_unit 保留 dir")
	d.update_unit(0, {"dir": "up"})
	_check(str(d.get_units()[0].get("dir")) == "up", "update_unit 改 dir")
	d.update_unit(0, {"dir": null})
	_check(not d.get_units()[0].has("dir"), "update_unit null = 删键（重置回缺省省存）")
	d.update_unit(0, {"dir": "right"})
	d.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and str(r.get_units()[0].get("dir")) == "right", "dir 随关卡 JSON 往返")
	# 完整 UI 路径：place 模式笔刷带朝向点击落位 → select 选中 → 检查器改/删朝向
	var p = EditorPanel.new()
	root.add_child(p)
	await process_frame
	await process_frame  # _ready 建 UI
	p.canvas.zoom = 1.0
	p.canvas.pan = Vector2(20, 20)
	p.editor_mode = "place"
	p.canvas.editor_mode = "place"
	p.u_character = "chr_titan"
	p.u_dir = "left"
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = Vector2(40, 40)  # cell(0,0)
	p.canvas._gui_input(ev)
	_check(str(p.data.get_units()[0].get("dir")) == "left", "笔刷带朝向放置：单位写入 dir=left")
	# 笔刷缺省 down：落位不写 dir 键
	p.u_dir = "down"
	ev.position = Vector2(120, 40)  # cell(2,0)
	p.canvas._gui_input(ev)
	_check(not p.data.get_units()[1].has("dir"), "笔刷缺省 down：省键不写 dir")
	# select 选中第 1 个单位（朝向 left）：检查器回显
	p.editor_mode = "select"
	p.canvas.editor_mode = "select"
	ev.position = Vector2(40, 40)
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.canvas.selected_unit == 0
		and str(p._ins_dir.get_item_metadata(p._ins_dir.selected)) == "left",
		"select 选中后检查器回显 dir=left")
	# 检查器改朝向 → 写回数据；再重置回 down → 删键
	#（OptionButton.select() 不自带 item_selected 信号，手动补发模拟用户点选）
	p._ins_dir.select(0)  # 上（索引 0）
	p._ins_dir.item_selected.emit(0)
	_check(str(p.data.get_units()[0].get("dir")) == "up", "检查器改朝向写回（上→up）")
	p._ins_dir.select(1)  # 下 = 缺省
	p._ins_dir.item_selected.emit(1)
	_check(not p.data.get_units()[0].has("dir"), "检查器重置回 down：删键省存")
	p.queue_free()
	await process_frame


## 单角色 AI（2026-11-26 AI 类型批次）：
## ① 数据层：add_unit 带 ai 段保留 / update_unit 改 / null = 删键 / 关卡 JSON 往返
## ② 完整 UI 路径：select 选中敌方单位 → 检查器 AI 行回填/显隐 → 改类型写回（省键口径）→ 玩家单位整行隐藏
func _test_unit_ai() -> void:
	# ---- ① 数据层 ----
	var d: RefCounted = LevelData.create("AI关", 12, 10)
	d.add_unit({"team": "enemy", "character": "chr_titan", "x": 2, "y": 2,
		"ai": {"type": "hold", "point": [9, 9], "turns": 3}})
	_check(str(d.get_units()[0]["ai"]["type"]) == "hold", "add_unit 保留 ai 段")
	d.update_unit(0, {"ai": {"type": "turret"}})
	_check(str(d.get_units()[0]["ai"]["type"]) == "turret"
		and not d.get_units()[0]["ai"].has("point"), "update_unit 整体换 ai 段（旧 point 不残留）")
	d.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and str(r.get_units()[0]["ai"]["type"]) == "turret", "ai 段随关卡 JSON 往返")
	d.update_unit(0, {"ai": null})
	_check(not d.get_units()[0].has("ai"), "update_unit null = 删 ai 段（重置回默认省存）")
	# ---- ② 完整 UI 路径 ----
	var p = EditorPanel.new()
	root.add_child(p)
	await process_frame
	await process_frame  # _ready 建 UI
	p.data.add_unit({"team": "enemy", "character": "chr_titan", "x": 2, "y": 2})
	p.data.add_unit({"team": "player", "character": "chr_titan", "x": 5, "y": 2})
	p.canvas.zoom = 1.0
	p.canvas.pan = Vector2(20, 20)
	p.editor_mode = "select"
	p.canvas.editor_mode = "select"
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	# 敌方单位 (2,2)：点选后 AI 行可见并回填缺省（default / 未设置 / 0 / 0）
	ev.position = Vector2(120, 120)
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.canvas.selected_unit == 0, "点选敌方单位")
	_check(p._ins_ai_row.visible
		and str(p._ins_ai_type.get_item_metadata(p._ins_ai_type.selected)) == "default"
		and int(p._ins_ai_x.value) == -1 and int(p._ins_ai_turns.value) == 0,
		"敌方选中：AI 行可见，缺省回填（默认/-1/0）")
	# 改类型 = 坚守（索引 1）→ 写回 type；目标点组显隐跟随类型
	p._ins_ai_type.select(1)
	p._ins_ai_type.item_selected.emit(1)
	var ai: Dictionary = p.data.get_units()[0].get("ai", {})
	_check(str(ai.get("type")) == "hold", "检查器改 AI 类型写回（坚守）")
	_check(p._ins_ai_pt_box.visible, "坚守：目标点组可见")
	# 填目标点 + 回合数 → 写回（emit 已在类型切换时挂好，SpinBox 直接赋值触发 value_changed）
	p._ins_ai_x.value = 9
	p._ins_ai_y.value = 9
	p._ins_ai_turns.value = 3
	ai = p.data.get_units()[0].get("ai", {})
	_check(str(ai.get("point")) == "[9, 9]" and int(ai.get("turns", 0)) == 3,
		"检查器填目标点/回合写回 ai 段")
	# 失焦提交（2026-11-27 实报修复）：SpinBox 只认 Enter，输入后点别处须自动写回不丢
	p._ins_ai_turns.get_line_edit().grab_focus()
	p._ins_ai_turns.get_line_edit().text = "7"
	p._ins_ref.grab_focus()  # 模拟点击别处 → 失焦提交
	await process_frame
	ai = p.data.get_units()[0].get("ai", {})
	_check(int(ai.get("turns", 0)) == 7, "SpinBox 失焦提交：回合数写回不丢")
	p._ins_ai_x.get_line_edit().grab_focus()
	p._ins_ai_x.get_line_edit().text = "8"
	p._ins_ref.grab_focus()
	await process_frame
	ai = p.data.get_units()[0].get("ai", {})
	_check(str(ai.get("point")) == "[8, 9]", "SpinBox 失焦提交：目标点写回不丢")
	# 等级 SpinBox 同口径（2026-11-27 顺批）
	p._ins_level.get_line_edit().grab_focus()
	p._ins_level.get_line_edit().text = "6"
	p._ins_ref.grab_focus()
	await process_frame
	_check(int(p.data.get_units()[0].get("level", 0)) == 6, "等级 SpinBox 失焦提交写回")
	# 切警戒（索引 4）→ point 不再收纳（类型切换即按新类型收集）；目标点组隐藏（无半径参数）
	p._ins_ai_type.select(4)
	p._ins_ai_type.item_selected.emit(4)
	ai = p.data.get_units()[0].get("ai", {})
	_check(str(ai.get("type")) == "alert" and not ai.has("point") and int(ai.get("turns", 0)) == 7,
		"警戒：point 不收纳、turns 保留（失焦提交后的 7）")
	_check(not p._ins_ai_pt_box.visible, "警戒：目标点组隐藏")
	# 切回默认（索引 0）→ 删键省存
	p._ins_ai_type.select(0)
	p._ins_ai_type.item_selected.emit(0)
	_check(not p.data.get_units()[0].has("ai"), "检查器重置回默认：删 ai 段省存")
	# 玩家单位 (5,2)：AI 行整行隐藏
	ev.pressed = true
	ev.position = Vector2(240, 120)
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.canvas.selected_unit == 1 and not p._ins_ai_row.visible, "玩家单位：AI 行隐藏")
	p.queue_free()
	await process_frame


## AI 总览（2026-11-27 批次）：敌方单位全列（玩家不列入）/ 三色口径（默认灰·已配琥珀·错误红）/
## 缺目标点与目标点不可停留标红 / 折叠按钮摘要计数 / 点行跳「选择」模式选中该单位
func _test_ai_summary() -> void:
	var p = EditorPanel.new()
	root.add_child(p)
	await process_frame
	await process_frame  # _ready 建 UI
	# 折叠态缺省收起；关卡页常驻可见
	_check(p._ai_sum_toggle.visible and not p._ai_sum_list.visible, "总览：按钮常驻、列表缺省收起")
	# 铺 5 敌方 + 1 玩家：默认 / 坚守带点 / 坚守缺点 / 前进点落障碍 / 炮台带回合
	p.data.add_unit({"team": "enemy", "character": "chr_titan", "x": 0, "y": 0})
	p.data.add_unit({"team": "enemy", "character": "chr_titan", "x": 2, "y": 0,
		"ai": {"type": "hold", "point": [5, 5]}})
	p.data.add_unit({"team": "enemy", "character": "chr_titan", "x": 4, "y": 0,
		"ai": {"type": "hold"}})
	p.data.add_unit({"team": "enemy", "character": "chr_titan", "x": 6, "y": 0,
		"ai": {"type": "advance", "point": [9, 0]}})
	p.data.set_terrain(9, 0, "obstacle", 1)  # 前进目标点落障碍 → 不可停留标红
	p.data.add_unit({"team": "enemy", "character": "chr_titan", "x": 8, "y": 2,
		"ai": {"type": "turret", "turns": 3}})
	p.data.add_unit({"team": "player", "character": "chr_titan", "x": 10, "y": 0})
	p._ai_sum_open = true
	p._refresh_ai_summary()
	_check(p._ai_sum_list.visible, "总览：展开后列表可见")
	_check(p._ai_sum_list.item_count == 5, "敌方 5 个全列（玩家单位不列入）")
	var texts: Array = []
	var colors: Array = []
	for i: int in p._ai_sum_list.item_count:
		texts.append(p._ai_sum_list.get_item_text(i))
		colors.append(p._ai_sum_list.get_item_custom_fg_color(i))
	_check(not (texts[0] as String).contains("　") and (texts[0] as String).contains("(0,0)"),
		"行0 默认：无 AI 明细")
	_check((texts[1] as String).contains("坚守原地 → (5,5)"), "行1 坚守：目标点明细")
	_check((texts[2] as String).contains("坚守原地 · ⚠缺目标点"), "行2 坚守缺点：缺目标点警示")
	_check((texts[3] as String).contains("向目标点移动 → (9,0) · ⚠不可停留"),
		"行3 前进点落障碍：不可停留警示")
	_check((texts[4] as String).contains("炮台 · 3回合"), "行4 炮台：回合数明细")
	_check(colors[0] == Color(1, 1, 1, 0.45), "行0 灰（默认）")
	_check(colors[1] == Color(1.0, 0.75, 0.4) and colors[4] == Color(1.0, 0.75, 0.4),
		"行1/行4 琥珀（已配置）")
	_check(colors[2] == Color(1.0, 0.45, 0.4) and colors[3] == Color(1.0, 0.45, 0.4),
		"行2/行3 红（配置有误）")
	_check(p._ai_sum_toggle.text == "AI 总览（敌方 5 · 已配 4 · ⚠2）", "按钮摘要计数（敌方/已配/警示）")
	# 行下标 = 子列表下标，供点行跳转
	_check(int(p._ai_sum_list.get_item_metadata(1)) == 1, "行内挂载子列表下标")
	# 点行 → 切「选择」模式并选中该单位（检查器直达）
	p._on_ai_sum_selected(1)
	_check(p.editor_mode == "select" and p.canvas.selected_unit == 1 and p._inspector.visible,
		"点行跳转：切选择模式并选中该单位")
	# 场景页：整条隐藏
	p.doc_type = "scene"
	p._apply_doc_type_ui()
	_check(not p._ai_sum_row.visible, "场景页：总览整条隐藏")
	p.queue_free()
	await process_frame


## 尺寸调整（3A-2）：裁剪计数 + 越界清除 + 放大无裁剪
func _test_resize() -> void:
	var d: RefCounted = LevelData.load_from_file("res://data/levels/Map1001.json")
	var trim: Dictionary = d.resize(8, 8)
	_check(trim == {"terrains": 422, "units": 6, "slots": 6},
		"缩到 8×8：裁 422 地形格（x≥8 或 y≥8）、删全部 6 敌（锚点都在 ≥8 区）、6 布阵槽一并裁")
	_check(d.get_terrains_dict().size() == 47 and d.get_units().is_empty(), "裁剪后数量正确")
	for key: String in d.get_terrains_dict():
		var parts := key.split(",")
		_check(int(parts[0]) < 8 and int(parts[1]) < 8, "残留地形全在界内: " + key)
	var trim2: Dictionary = d.resize(20, 20)
	_check(trim2 == {"terrains": 0, "units": 0, "slots": 0}, "放大无裁剪")
	_check(d.get_grid_width() == 20 and d.get_grid_height() == 20, "尺寸生效")


## 职业目录同步（2026-10-31 classes.json 新旧分层后）：新体系 id 集 / 旧档案识别 / Lv1 预览口径
## 目标字段（批次④）：缺省补齐 / roundtrip / 旧关（无 objectives 段）读入补齐 / 非法类型替换缺省
func _test_objectives() -> void:
	# 新建自带缺省
	var d: RefCounted = LevelData.create("目标测试关", 12, 10)
	var obj: Dictionary = d.doc.get("objectives", {})
	_check(str(obj.get("victory")) == "歼灭所有敌人" and int(obj.get("turn_limit", -1)) == 0,
		"create 自带 objectives 缺省")
	# 编辑写入 + roundtrip
	obj["victory"] = "击杀 Boss"
	obj["defeat"] = "主角阵亡"
	obj["turn_limit"] = 12
	obj["must_survive"] = ["主角"]
	_check(bool(d.save_to_file(TMP)), "目标段保存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	var robj: Dictionary = r.doc.get("objectives", {})
	_check(str(robj.get("victory")) == "击杀 Boss" and int(robj.get("turn_limit")) == 12
		and (robj.get("must_survive") as Array) == ["主角"], "objectives roundtrip 保留")
	# game_manager 判定口径（同一真相源）：must_survive 阵亡即败 / 回合上限超限判敌胜
	var gm := GameManager.new()
	gm.setup_objectives(robj)
	var hero := Unit.new()
	hero.unit_name = "主角"
	hero.team = "player"
	var ally := Unit.new()
	ally.unit_name = "护卫"
	ally.team = "player"
	var foe := Unit.new()
	foe.unit_name = "敌人"
	foe.team = "enemy"
	_check(gm.judge([hero, ally, foe]) == "", "must_survive 在场 = 未分胜负")
	_check(gm.judge([ally, foe]) == "enemy", "must_survive 阵亡判负")
	_check(gm.check_turn_limit() == "", "第 1 回合未超限")
	gm.turn_no = 13
	_check(gm.check_turn_limit() == "enemy", "超过回合上限判敌胜")
	gm.turn_no = 12
	_check(gm.check_turn_limit() == "", "等于回合上限仍可战")
	gm.free()
	hero.free()
	ally.free()
	foe.free()
	# 旧关无 objectives 段：读入补齐缺省（4 个现役关已带字段，用临时裸文档验证补齐路径）
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string("{\"name\":\"裸关\",\"grid_width\":8,\"grid_height\":8,\"cell_size\":64,\"terrains\":{},\"units\":[]}")
	f.close()
	var bare: RefCounted = LevelData.load_from_file(TMP)
	_check(bare != null and typeof(bare.doc.get("objectives")) == TYPE_DICTIONARY
		and int(bare.doc["objectives"].get("turn_limit", -1)) == 0, "旧关读入补齐 objectives 缺省")


## 初始视角（2026-11-15 视角/布阵批次）：格子坐标中心点，缺省 = 运行时默认居中，
## roundtrip 语义相等；非法形态（非字典 / 负坐标）读入丢弃
func _test_camera() -> void:
	var d: RefCounted = LevelData.create_split("cam_test", 12, 10)
	_check(not d.has_camera(), "新建关无 camera（= 默认居中）")
	d.set_camera_cell(Vector2i(6, 5))
	_check(d.get_camera_cell() == Vector2i(6, 5), "set/get camera 格子坐标")
	_check(bool(d.save_to_file(TMP)), "camera 保存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.get_camera_cell() == Vector2i(6, 5), "camera roundtrip 读回")
	_check(r != null and r.doc == d.doc, "camera roundtrip doc 语义相等")
	r.clear_camera()
	_check(not r.has_camera(), "clear_camera 删除字段")
	_check(bool(r.save_to_file(TMP)) , "清除后保存")
	r = LevelData.load_from_file(TMP)
	_check(r != null and not r.has_camera(), "读回无 camera")
	var f := FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "t", "camera": {"cx": -1, "cy": 3}}))
	f.close()
	r = LevelData.load_from_file(TMP)
	_check(r != null and not r.has_camera(), "负坐标 camera 读入丢弃")
	f = FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "t", "camera": "6,5"}))
	f.close()
	r = LevelData.load_from_file(TMP)
	_check(r != null and not r.has_camera(), "非字典 camera 读入丢弃")


## 布阵配置（2026-11-15 同批次）：启用 = 建段/停用 = 整段删；槽位增删（地形/单位/互斥校验）、
## 朝向限定四向、绑定/解绑强制上阵角色、cap（0 = 按自由槽位）与 roster 去重、
## resize 越界裁剪、旧档缺省、roundtrip 语义相等、catalog slots 按场景过滤 + camera 直通
func _test_deploy() -> void:
	var d: RefCounted = LevelData.create_split("deploy_test", 12, 10)
	_check(not d.deploy_enabled() and d.get_free_slot_count() == 0 and d.effective_deploy_cap() == 0,
		"新建关无 deploy 段，槽位/上限安全缺省")
	d.set_deploy_enabled(true)
	_check(d.deploy_enabled() and d.get_deploy_cap() == 0, "启用 = 建段（cap 0 = 按自由槽位数）")
	# 槽位增删（toggle 语义：有则删、无则加）
	_check(d.toggle_deploy_slot(Vector2i(2, 8)), "添加自由槽位 (2,8)")
	_check(d.toggle_deploy_slot(Vector2i(3, 8)), "添加自由槽位 (3,8)")
	_check(d.get_deploy_slots().size() == 2, "槽位 2 个")
	_check(d.slot_index_at(Vector2i(2, 8)) == 0, "槽位反查下标")
	_check(str(d.get_deploy_slots()[0].get("dir", "")) == "down", "新槽默认朝向 down")
	_check(d.toggle_deploy_slot(Vector2i(2, 8)) and d.get_deploy_slots().size() == 1,
		"再点已有槽位 = 删除")
	_check(d.toggle_deploy_slot(Vector2i(2, 8)) and d.get_deploy_slots().size() == 2, "重新添加 (2,8)")
	_check(d.slot_index_at(Vector2i(2, 8)) == 1, "重添加槽位 append 在尾（(3,8) 前移下标 0、(2,8) 在 1）")
	# 朝向：合法四向 / 非法拒绝
	_check(d.set_slot_dir(0, "up") and str(d.get_deploy_slots()[0]["dir"]) == "up", "改朝向 up")
	_check(not d.set_slot_dir(0, "diag"), "非法朝向拒绝")
	_check(not d.set_slot_dir(9, "up"), "越界槽位下标拒绝")
	# 落点校验：地形不可停留 / 与单位重叠 / 与已有槽位重叠
	d.set_terrain(5, 5, "obstacle", 4)
	_check(not d.toggle_deploy_slot(Vector2i(5, 5)), "障碍Ⅳ级地形拒绝落槽")
	var uidx: int = d.add_unit({"character": "chr_lancer", "team": "enemy", "x": 4, "y": 4, "size": 1})
	_check(not d.slot_valid(Vector2i(4, 4)), "单位占位拒绝落槽")
	_check(not d.slot_valid(Vector2i(2, 8)), "已有槽位占位：同格再落槽拒绝")
	_check(d.remove_unit(uidx), "清理校验用单位（保持 doc 干净进 roundtrip）")
	# 绑定强制上阵：占槽不占 cap，可解绑
	_check(d.set_slot_character(0, "Hero1001"), "绑定 Hero1001 为强制上阵")
	_check(str(d.get_deploy_slots()[0].get("character", "")) == "Hero1001", "绑定写入 character 键")
	_check(d.get_free_slot_count() == 1, "绑定槽不计入自由槽位")
	_check(d.effective_deploy_cap() == 1, "cap 0 = 按自由槽位数（1）")
	d.set_deploy_cap(5)
	_check(d.effective_deploy_cap() == 1, "cap 超过自由槽位数时按槽位收")
	d.set_slot_character(0, "")
	_check(d.get_free_slot_count() == 2 and not d.get_deploy_slots()[0].has("character"),
		"解绑回自由槽（character 键不留空串）")
	# roster 去重
	d.set_roster(["Hero1001", "chr_lancer", "Hero1001", ""])
	_check((d.get_roster() as Array) == ["Hero1001", "chr_lancer"], "roster 去重且丢空串")
	# roundtrip（doc 语义相等：槽位 scene 盖章 int 化、cap/roster 归一）
	_check(bool(d.save_to_file(TMP)), "deploy 保存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.doc == d.doc, "deploy roundtrip doc 语义相等")
	_check(r != null and r.get_deploy_slots().size() == 2 and r.deploy_enabled(), "槽位读回 2 个")
	# resize 越界裁剪槽位（(3,8) x=3 越界 3 宽，(2,8) 保留）
	var trim: Dictionary = d.resize(3, 9)
	_check(int(trim.get("slots", -1)) == 1 and d.get_deploy_slots().size() == 1
		and int(d.get_deploy_slots()[0].get("x", -1)) == 2, "resize 越界槽位裁剪（(3,8) 裁、(2,8) 留）")
	# 停用 = 整段删除
	d.set_deploy_enabled(false)
	_check(not d.deploy_enabled() and not d.doc.has("deploy"), "停用 = 整段删（不落 JSON）")
	# 在役布阵关：Map1001 带 deploy 段（2026-11-18 起为在役布阵关：6 自由槽；v6 起 cap 4 = 4 玩家专属单位）
	var m: RefCounted = LevelData.load_from_file("res://data/levels/Map1001.json")
	_check(m != null and m.deploy_enabled() and m.get_free_slot_count() == 6
		and m.effective_deploy_cap() == 4, "Map1001 带布阵段（6 自由槽，cap 4）")
	# catalog：camera 直通 + deploy.slots 按场景过滤（scene 1 槽位不进首场）
	var f := FileAccess.open(TMP_SCENE, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "s", "grid_width": 12, "grid_height": 10,
		"cell_size": 64, "terrains": {}}))
	f.close()
	f = FileAccess.open(TMP, FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "t", "scenes": [TMP_SCENE],
		"camera": {"cx": 6, "cy": 5},
		"deploy": {"cap": 0, "roster": [], "slots": [
			{"x": 1, "y": 1, "dir": "up"},
			{"x": 2, "y": 2, "dir": "left", "scene": 1}]}}))
	f.close()
	var catalog := CatalogDB.new()
	var res: Dictionary = catalog.load_level(TMP)
	var cd: Dictionary = res.get("data", {})
	_check(int((cd.get("camera", {}) as Dictionary).get("cx", -1)) == 6, "catalog camera 关卡级直通")
	var cslots: Array = (cd.get("deploy", {}) as Dictionary).get("slots", [])
	_check(cslots.size() == 1 and str(cslots[0].get("dir", "")) == "up", "catalog slots 只留首场（scene 1 过滤）")


## 尺寸档位（批次⑤，对标市面成熟战棋地图规格）：三档上限常量 + 在役关卡档位核查
func _test_size_tiers() -> void:
	_check(LevelData.SIZE_SMALL_MAX == Vector2i(16, 12)
		and LevelData.SIZE_STANDARD_MAX == Vector2i(24, 20)
		and LevelData.SIZE_LARGE_MAX == Vector2i(30, 22), "尺寸三档上限常量（小/标准/大）")
	_check(LevelData.DEFAULT_WIDTH <= LevelData.SIZE_SMALL_MAX.x
		and LevelData.DEFAULT_HEIGHT <= LevelData.SIZE_SMALL_MAX.y, "缺省新建尺寸属小型档")
	# Map1001/Map1002 均为超档历史地图（档位是编辑器软警告口径，不强制在役关）——钉死尺寸防漂移
	var m2: RefCounted = LevelData.load_from_file("res://data/levels/level02.json")
	_check(m2 != null and m2.get_grid_width() == 32 and m2.get_grid_height() == 24,
		"Map1002 为 32×24 超档历史地图（钉死尺寸防漂移）")
	var m1: RefCounted = LevelData.load_from_file("res://data/levels/Map1001.json")
	_check(m1 != null and m1.get_grid_width() == 36 and m1.get_grid_height() == 22,
		"Map1001 为 36×22 超档历史地图（钉死尺寸防漂移）")
	# 新建立即处于档位语义内（create 只夹下限，档位由编辑器软警告把关）
	var big: RefCounted = LevelData.create("大档关", 30, 22)
	_check(big.get_grid_width() == 30 and big.get_grid_height() == 22, "30×22 大档上限可建")


func _test_class_catalog_sync() -> void:
	var ids := LevelData.load_new_system_class_ids()
	_check(ids.size() == 7, "class_grades.json 新体系 7 个职业（三期移除 9 旧兵种后）")
	_check(ids.has("heavy_guard") and ids.has("sword_warden"), "新体系含重盾/剑卫")
	_check(not ids.has("titan") and not ids.has("behemoth") and not ids.has("golem"),
		"泰坦/巨兽/魔像为保留档案（不在新体系集）")
	var classes: Variant = LevelData.load_json("res://data/classes.json")
	_check(typeof(classes) == TYPE_ARRAY and classes.size() == 19, "classes.json 19 个（7 评级档 + 4 玩家专属 + 3 v6 通用 + 3 大体型保留档案 + 2 名将 2026-11-21）")
	var bad_shape := 0
	for c: Variant in classes:
		if typeof(c) != TYPE_DICTIONARY or not c.has("id") or not c.has("name") 				or typeof(c.get("base")) != TYPE_DICTIONARY:
			bad_shape += 1
		if typeof(c) == TYPE_DICTIONARY and (c.get("base", {}) as Dictionary).has("technique"):
			bad_shape += 1
	_check(bad_shape == 0, "职业条目齐备 id/name/base，且 base 无 technique 残留（暴击体系已移除）")
	var outside: Array = []
	for c: Variant in classes:
		if typeof(c) == TYPE_DICTIONARY and c.has("id") and not ids.has(str(c["id"])):
			outside.append(str(c["id"]))
	outside.sort()
	_check(outside == ["behemoth", "beidi_huwei", "golem", "hudi", "imperial_guard", "shenji_camp", "titan",
			"white_strategist", "xiandeng_huben", "xiqiang_light_cavalry", "yulin_heavy_cavalry", "zhangqi"],
		"class_grades.json 之外恰 12 个：4 玩家专属 + 3 v6 通用 + 3 大体型保留档案 + 2 名将（未评级，2026-11-21）")
	# Lv1 预览：血/蓝/攻/防/移/射（技巧列随暴击体系移除，2026-11-20）
	var by_id := {}
	for c: Variant in classes:
		by_id[str(c["id"])] = c
	_check(LevelData.class_stats_text(by_id["heavy_guard"]) == "Lv1：血8 蓝4 攻3 防2 移3 射1",
		"评级档 Lv1 预览（重盾，v6 数值口径）")
	_check(LevelData.class_stats_text(by_id["titan"]) == "Lv1：血18 蓝0 攻6 防2 移2 射1",
		"大体型 Lv1 预览（泰坦，2026-11-20 重定值暂定）")
	_check(LevelData.class_stats_text({}) == "Lv1：", "空定义预览为空表")

func _test_board_background() -> void:
	var res: Dictionary = CatalogDB.new().load_level("res://data/levels/Map1001.json")
	var d: Dictionary = res.get("data", {})
	if d.is_empty():
		_check(false, "运行时棋盘：Map1001 读入（含场景合并）")
		return
	var board := GridBoard.new()
	root.add_child(board)
	board.setup(d)
	_check(board._bg_sprite != null, "运行时棋盘：底图节点挂载（texture 可加载）")
	_check(board._bg_sprite.region_enabled
		and Rect2i(board._bg_sprite.region_rect) == Rect2i(0, 0, board._bg_sprite.texture.get_width(),
			board._bg_sprite.texture.get_height()),
		"运行时棋盘：整图底图 region = 全图（字符串格式缺省 region，grid_board 始终启用 region）")
	_check(board.get_flags(Vector2i(25, 15))["pass"] == true
		and board.can_stay(Vector2i(25, 15), 1), "运行时棋盘：平地格 flags.pass=true 可停留")
	var obstacle_cell := Vector2i(3, 0)
	if not str(d.get("terrains", {}).get("3,0", "")).begins_with("obstacle"):
		obstacle_cell = Vector2i(0, 0)  # 防御：找不到障碍格时用左上角（Map1001 边界必为障碍）
	_check(board.can_pass(obstacle_cell, 1) == false
		and board.get_flags(obstacle_cell)["pass"] == false, "运行时棋盘：障碍格 flags.pass=false 不可通过")
	board.queue_free()
	await process_frame


## 地块 flags 逻辑层（data/terrains.json 配置表驱动 + 关卡 JSON 对象覆盖形式）：
## 字符串形式/对象形式解析、can_pass 高度≤体型内置规则、cross 翻越预留、serialize roundtrip
func _test_cell_flags() -> void:
	var board := GridBoard.new()
	root.add_child(board)
	var data := {
		"grid_width": 8, "grid_height": 6, "cell_size": 64,
		"terrains": {
			"1,1": "forest#2",
			"2,1": "cliff",
			"3,1": {"terrain": "forest", "height": 3, "pass": false, "cross": true},
			"4,1": {"terrain": "obstacle", "pass": true},
		},
	}
	board.setup(data)
	# 字符串形式 + 高度内置规则：forest#2 → 1×1 不可通过（高度>体型），2×2 可通过
	_check(board.get_terrain_at(Vector2i(1, 1)) == "forest" and board.get_height_at(Vector2i(1, 1)) == 2,
		"flags：forest#2 解析为森林 Ⅱ级")
	_check(not board.can_pass(Vector2i(1, 1), 1) and board.can_pass(Vector2i(1, 1), 2),
		"flags：高度 ≤ 体型内置规则（1×1 上不去 Ⅱ级森林，2×2 可以）")
	# 配置表 cliff：pass=false/cross=true（翻越预留：无翻越能力单位仍不可过）
	_check(not board.can_pass(Vector2i(2, 1), 3),
		"flags：cliff 普通单位不可通过")
	_check(board.can_pass(Vector2i(2, 1), 3, true), "flags：cliff 具备翻越能力单位可通过（预留接口生效）")
	_check(not board.can_stay(Vector2i(2, 1), 3, true), "flags：cliff 不可停留")
	# 对象覆盖形式：覆盖 pass/cross，height 与表无关（forest 表 height 语义不受影响）
	var f: Dictionary = board.get_flags(Vector2i(3, 1))
	_check(f["terrain"] == "forest" and f["height"] == 3
		and f["pass"] == false and f["cross"] == true, "flags：对象形式格级覆盖解析")
	_check(board.can_pass(Vector2i(3, 1), 3, true) and not board.can_pass(Vector2i(3, 1), 3),
		"flags：格级覆盖改变通过性")
	# 覆盖 pass=true 的 obstacle：可通过但 stay 仍 false（表中 stay=false 未被覆盖）
	_check(board.can_pass(Vector2i(4, 1), 1) and not board.can_stay(Vector2i(4, 1), 1),
		"flags：覆盖 pass 后仍需表内 stay（不可停留）")
	# 表驱动属性：forest 防御加成、未知地貌回退 plain
	_check(int(board.get_terrain_prop(Vector2i(1, 1), "defense_bonus", 0)) == 1
		and int(board.get_terrain_prop(Vector2i(0, 0), "defense_bonus", 0)) == 0,
		"flags：defense_bonus 表驱动（森林 1 / 平地 0）")
	board.terrains[Vector2i(5, 1)] = "volcano"
	_check(bool(board.get_flags(Vector2i(5, 1))["pass"]), "flags：未知地貌回退 plain 默认可通过")
	# 序列化 roundtrip：字符串形式原样、对象覆盖形式无损
	var serial: Dictionary = board.serialize_terrains()
	_check(str(serial["1,1"]) == "forest#2", "flags：序列化字符串形式 roundtrip")
	_check(typeof(serial["3,1"]) == TYPE_DICTIONARY
		and serial["3,1"].get("cross") == true and serial["3,1"].get("height") == 3,
		"flags：序列化对象覆盖形式无损")
	var board2 := GridBoard.new()
	root.add_child(board2)
	board2.load_data_only(8, 6, serial)
	_check(bool(board2.get_flags(Vector2i(3, 1))["cross"]) and board2.get_height_at(Vector2i(3, 1)) == 3,
		"flags：load_data_only 回灌后覆盖与高度保留")
	board.queue_free()
	board2.queue_free()
	await process_frame


## 画布输入路径（台账 #28：3A-2 起 place 模式点击被 _painting 门控吞掉，放置从未生效——
## 数据层测试直调 command 绕过 _gui_input，故 66 项全绿仍漏；此处走完整 UI 事件路径回归）
func _test_canvas_input_path() -> void:
	var p = EditorPanel.new()
	root.add_child(p)
	await process_frame
	await process_frame  # _ready 建 UI + 选默认职业
	p.canvas.zoom = 1.0
	p.canvas.pan = Vector2(20, 20)  # 格 40px：cell(c) 中心 = 20 + (c+0.5)*40
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	# place 模式：左键点击落位（修复点：_painting=0 时经 place 分支发 paint_requested）
	p.editor_mode = "place"
	p.canvas.editor_mode = "place"
	p.u_character = "chr_light_cavalry"  # 2026-11-08 起笔刷按角色档案放置
	ev.pressed = true
	ev.position = Vector2(40, 40)  # cell(0,0)
	p.canvas._gui_input(ev)
	_check(p.data.get_units().size() == 1
		and str(p.data.get_units()[0].get("character")) == "chr_light_cavalry",
		"place 模式点击经完整 UI 路径落位轻骑兵（角色引用）")
	# 同格再点：与已放单位重叠，校验拒绝，不会叠出第二个
	p.canvas._gui_input(ev)
	_check(p.data.get_units().size() == 1, "place 同格重叠点击被拒绝（不连刷不叠放）")
	# paint 模式：左键画地形（_painting=1 旧路径不回退）
	p.editor_mode = "paint"
	p.canvas.editor_mode = "paint"
	ev.position = Vector2(240, 240)  # cell(5,5)
	p.canvas._gui_input(ev)
	_check(str(p.data.get_terrain(5, 5)["type"]) == "forest", "paint 模式点击画森林（旧路径不回退）")
	ev.pressed = false
	p.canvas._gui_input(ev)  # 松开复位 _painting
	# select 模式：点选 footprint 反查（选中刚放的轻骑兵）
	p.editor_mode = "select"
	p.canvas.editor_mode = "select"
	ev.pressed = true
	ev.position = Vector2(40, 40)
	p.canvas._gui_input(ev)
	_check(p.canvas.selected_unit == 0, "select 模式点击选中已放单位")
	ev.pressed = false
	p.canvas._gui_input(ev)
	# place 模式：右键移除光标下单位（与地形"右键擦"同一手势，footprint 任一格可中）
	p.editor_mode = "place"
	p.canvas.editor_mode = "place"
	var evr := InputEventMouseButton.new()
	evr.button_index = MOUSE_BUTTON_RIGHT
	evr.pressed = true
	evr.position = Vector2(40, 40)  # 轻骑兵锚点 cell(0,0)
	p.canvas._gui_input(evr)
	_check(p.data.get_units().is_empty(), "place 模式右键移除光标下单位")
	evr.pressed = false
	p.canvas._gui_input(evr)  # 松开复位 _painting
	# 空格右键无操作
	evr.pressed = true
	p.canvas._gui_input(evr)
	evr.pressed = false
	p.canvas._gui_input(evr)
	_check(p.data.get_units().is_empty(), "place 模式右键空格无副作用")
	# 2×2 单位：右键其 footprint 非锚点格也能移除（与点选口径一致）
	p.u_size = 2
	p.canvas.place_size = 2
	ev.pressed = true
	ev.position = Vector2(120, 40)  # cell(2,0)，2×2 footprint 覆盖 (2,0)-(3,1)
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.data.get_units().size() == 1 and int(p.data.get_units()[0].get("size")) == 2,
		"place 模式放置 2×2 单位")
	evr.pressed = true
	evr.position = Vector2(160, 40)  # cell(3,0)：footprint 非锚点格
	p.canvas._gui_input(evr)
	_check(p.data.get_units().is_empty(), "place 模式右键 footprint 非锚点格移除")
	evr.pressed = false
	p.canvas._gui_input(evr)
	# 再放一个 1×1，供 select 模式 Delete 键用例
	p.u_size = 1
	p.canvas.place_size = 1
	ev.pressed = true
	ev.position = Vector2(40, 40)  # cell(0,0)
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.data.get_units().size() == 1, "重置 1×1 单位供 Delete 用例")
	# select 模式：Delete 键删除选中单位（画布快捷键 → 面板共用出口）
	p.editor_mode = "select"
	p.canvas.editor_mode = "select"
	ev.pressed = true
	ev.position = Vector2(40, 40)
	p.canvas._gui_input(ev)
	_check(p.canvas.selected_unit == 0, "select 模式点选待删单位")
	ev.pressed = false
	p.canvas._gui_input(ev)
	var evk := InputEventKey.new()
	evk.keycode = KEY_DELETE
	evk.pressed = true
	p.canvas._gui_input(evk)
	_check(p.data.get_units().is_empty(), "select 模式 Delete 键删除选中单位")
	p.canvas._gui_input(evk)  # 无选中时按键无副作用
	_check(p.data.get_units().is_empty() and p.canvas.selected_unit == -1,
		"无选中时 Delete 无副作用且选中态复位")
	# bg 模式：滚轮缩放取景框、拖动平移取景框（画布完整 UI 路径 → 信号 → 数据）
	p.editor_mode = "bg"
	p.canvas.editor_mode = "bg"
	p.data.set_background("res://assets/maps/level01_world.png", Rect2i(100, 100, 1000, 800))
	var region0: Rect2i = p.data.get_background_region()
	var evw := InputEventMouseButton.new()
	evw.button_index = MOUSE_BUTTON_WHEEL_UP
	evw.pressed = true
	evw.position = Vector2(60, 60)
	p.canvas._gui_input(evw)
	_check(p.data.get_background_region().size.x < region0.size.x, "bg 模式滚轮缩小取景框")
	var region1: Rect2i = p.data.get_background_region()
	var evd := InputEventMouseButton.new()
	evd.button_index = MOUSE_BUTTON_LEFT
	evd.pressed = true
	evd.position = Vector2(60, 60)
	p.canvas._gui_input(evd)
	var evm := InputEventMouseMotion.new()
	evm.position = Vector2(90, 60)  # 向右拖 30px：抓地图语义，取景框左移取右侧内容
	p.canvas._gui_input(evm)
	evd.pressed = false
	p.canvas._gui_input(evd)
	_check(p.data.get_background_region().position.x < region1.position.x,
		"bg 模式拖动平移取景框（grab 语义）")
	p.queue_free()
	await process_frame


## 视角/布阵（2026-11-15 批次）画布 → 面板 → LevelData 完整 UI 路径：
## camera 左键设中心/右键清除；deploy 三子工具（画槽位 toggle / 定朝向 / 绑角色）点击路由
func _test_camera_deploy_canvas_path() -> void:
	var p = EditorPanel.new()
	root.add_child(p)
	await process_frame
	await process_frame  # _ready 建 UI
	p.canvas.zoom = 1.0
	p.canvas.pan = Vector2(20, 20)  # 格 40px：cell(c) 中心 = 20 + (c+0.5)*40
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	# camera 模式：左键设视角中心（cell(7,7) 中心 = 320,320）
	p.editor_mode = "camera"
	p.canvas.editor_mode = "camera"
	ev.pressed = true
	ev.position = Vector2(320, 320)
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.data.has_camera() and p.data.get_camera_cell() == Vector2i(7, 7),
		"camera 模式左键设视角中心 (7,7)")
	# camera 模式：右键清除
	var evr := InputEventMouseButton.new()
	evr.button_index = MOUSE_BUTTON_RIGHT
	evr.pressed = true
	evr.position = Vector2(320, 320)
	p.canvas._gui_input(evr)
	evr.pressed = false
	p.canvas._gui_input(evr)
	_check(not p.data.has_camera(), "camera 模式右键清除视角配置")
	# deploy 模式：勾选「启用布阵」（UI toggled → 建段）
	p.editor_mode = "deploy"
	p.canvas.editor_mode = "deploy"
	p._deploy_enable.button_pressed = true
	_check(p.data.deploy_enabled(), "勾选启用布阵 = 建 deploy 段（UI 路径）")
	# 子工具「画槽位」：点击添加，再点删除
	ev.pressed = true
	ev.position = Vector2(320, 320)
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.data.get_deploy_slots().size() == 1, "deploy 画槽位点击添加 (7,7)")
	ev.pressed = true
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(p.data.get_deploy_slots().is_empty(), "deploy 画槽位再点删除")
	ev.pressed = true
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	# 子工具「定朝向」：左键点击槽位 = 改朝向
	p.deploy_tool = "dir"
	p.deploy_dir = "left"
	ev.pressed = true
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(str(p.data.get_deploy_slots()[0].get("dir", "")) == "left", "deploy 定朝向点击槽位改 left")
	# 子工具「绑角色」：绑定强制上阵 / 选「自由」解绑
	p.deploy_tool = "bind"
	p.deploy_char = "Hero1001"
	ev.pressed = true
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(str(p.data.get_deploy_slots()[0].get("character", "")) == "Hero1001",
		"deploy 绑角色点击槽位绑定 Hero1001")
	p.deploy_char = ""
	ev.pressed = true
	p.canvas._gui_input(ev)
	ev.pressed = false
	p.canvas._gui_input(ev)
	_check(not p.data.get_deploy_slots()[0].has("character"), "deploy 绑「自由」点击槽位解绑")
	p.queue_free()
	await process_frame
