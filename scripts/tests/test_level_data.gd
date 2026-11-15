extends SceneTree
## 关卡数据模型测试（关卡配置工具 3A-1，方案 §3A-3 测试闭环提前到 3A-1 落基线）：
## JSON roundtrip（语义相等）、地形格式口径、未识别字段保留、界外/无变化防御。
##
## 运行：
##   D:\Godot_v4.7.2-stable_win64_console.exe --headless --path D:\game-01 -s res://scripts/tests/test_level_data.gd
## 退出码 0 = 全绿；1 = 有失败（输出里搜 FAIL）。

const LevelData = preload("res://addons/level_editor/level_data.gd")
const EditorPanel = preload("res://addons/level_editor/editor_panel.gd")
const TMP := "res://levels/_tmp_level_data_test.json"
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
	_test_background()
	_test_unknown_field_preserved()
	_test_bounds_and_noop()
	_test_placement_valid()
	_test_unit_commands()
	_test_resize()
	_test_class_catalog_sync()
	_test_objectives()
	_test_size_tiers()
	await _test_board_background()
	await _test_cell_flags()
	await _test_canvas_input_path()  # 协程必须 await：否则 _run 不等它，quit() 先跑，用例停在首个 await 之后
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


## 现有 Map1001 原样往返（与运行时读取口径一致）
func _test_map1001_roundtrip() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/Map1001.json")
	_check(d != null, "Map1001 读入")
	if d == null:
		return
	_check(d.get_level_name() == "Map1001", "关卡名")
	_check(d.get_grid_width() == 36 and d.get_grid_height() == 22, "棋盘尺寸")
	_check(d.doc["terrains"].size() == 469, "terrains 469 项（只记非平地）")
	_check(d.doc["units"].size() == 10, "units 10 个（2026-11 关卡补位后阵容，随 Map1001 迁移同步钉死）")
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


## 背景底图（美术资源）：Map1001 已挂整图底图（字符串格式）；字典/字符串两格式读写、set/clear roundtrip
func _test_background() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/Map1001.json")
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
	var d: RefCounted = LevelData.load_from_file("res://levels/Map1001.json")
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
	_check(not d.placement_valid(Vector2i(13, 13), 2), "2×2 footprint 与枪兵重叠拒绝")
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
		"level": 3, "x": 3, "y": 6, "skills": ["fireball"]})
	_check(idx == 0, "add_unit 返回下标")
	_check(d.get_units()[0]["size"] == 1 and d.get_units()[0]["skills"] == ["fireball"],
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
			and ru["skills"] == ["fireball"], "单位 command roundtrip 语义相等")


## 尺寸调整（3A-2）：裁剪计数 + 越界清除 + 放大无裁剪
func _test_resize() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/Map1001.json")
	var trim: Dictionary = d.resize(8, 8)
	_check(trim == {"terrains": 422, "units": 10},
		"缩到 8×8：裁 422 地形格（x≥8 或 y≥8）、删全部 10 单位（锚点都在 ≥8 区）")
	_check(d.doc["terrains"].size() == 47 and d.get_units().is_empty(), "裁剪后数量正确")
	for key: String in d.doc["terrains"]:
		var parts := key.split(",")
		_check(int(parts[0]) < 8 and int(parts[1]) < 8, "残留地形全在界内: " + key)
	var trim2: Dictionary = d.resize(20, 20)
	_check(trim2 == {"terrains": 0, "units": 0}, "放大无裁剪")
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


## 尺寸档位（批次⑤，对标市面成熟战棋地图规格）：三档上限常量 + 在役关卡档位核查
func _test_size_tiers() -> void:
	_check(LevelData.SIZE_SMALL_MAX == Vector2i(16, 12)
		and LevelData.SIZE_STANDARD_MAX == Vector2i(24, 20)
		and LevelData.SIZE_LARGE_MAX == Vector2i(30, 22), "尺寸三档上限常量（小/标准/大）")
	_check(LevelData.DEFAULT_WIDTH <= LevelData.SIZE_SMALL_MAX.x
		and LevelData.DEFAULT_HEIGHT <= LevelData.SIZE_SMALL_MAX.y, "缺省新建尺寸属小型档")
	# Map1001/Map1002 均为超档历史地图（档位是编辑器软警告口径，不强制在役关）——钉死尺寸防漂移
	var m2: RefCounted = LevelData.load_from_file("res://levels/Map1002.json")
	_check(m2 != null and m2.get_grid_width() == 32 and m2.get_grid_height() == 24,
		"Map1002 为 32×24 超档历史地图（钉死尺寸防漂移）")
	var m1: RefCounted = LevelData.load_from_file("res://levels/Map1001.json")
	_check(m1 != null and m1.get_grid_width() == 36 and m1.get_grid_height() == 22,
		"Map1001 为 36×22 超档历史地图（钉死尺寸防漂移）")
	# 新建立即处于档位语义内（create 只夹下限，档位由编辑器软警告把关）
	var big: RefCounted = LevelData.create("大档关", 30, 22)
	_check(big.get_grid_width() == 30 and big.get_grid_height() == 22, "30×22 大档上限可建")


func _test_class_catalog_sync() -> void:
	var ids := LevelData.load_new_system_class_ids()
	_check(ids.size() == 16, "class_grades.json 新体系 16 个职业")
	_check(ids.has("curser") and ids.has("light_infantry"), "新体系含咒刃/轻步兵")
	_check(not ids.has("titan") and not ids.has("behemoth") and not ids.has("golem"),
		"泰坦/巨兽/魔像为保留档案（不在新体系集）")
	var classes: Variant = LevelData.load_json("res://data/classes.json")
	_check(typeof(classes) == TYPE_ARRAY and classes.size() == 19, "classes.json 19 个（16 新 + 3 保留档案）")
	var bad_shape := 0
	var legacy_count := 0
	for c: Variant in classes:
		if typeof(c) != TYPE_DICTIONARY or not c.has("id") or not c.has("name") \
				or typeof(c.get("base")) != TYPE_DICTIONARY:
			bad_shape += 1
		elif not ids.has(str(c["id"])):
			legacy_count += 1
	_check(bad_shape == 0, "职业条目齐备 id/name/base")
	_check(legacy_count == 3, "保留档案恰 3 个：巨兽/魔像/泰坦（class_grades.json 之外标注·旧）")
	# Lv1 预览：新体系 tec 键与保留档案 technique 键同口径；蓝/技随新数值口径入列
	var by_id := {}
	for c: Variant in classes:
		by_id[str(c["id"])] = c
	_check(LevelData.class_stats_text(by_id["light_infantry"]) == "Lv1：血30 蓝20 攻18 防6 技10 移3 射1",
		"新体系 Lv1 预览（tec 键，2026-11-08 数值定义同步）")
	_check(LevelData.class_stats_text(by_id["titan"]) == "Lv1：血45 蓝0 攻11 防3 技4 移2 射1",
		"保留档案 Lv1 预览（technique 键回退）")
	_check(LevelData.class_stats_text({}) == "Lv1：", "空定义预览为空表")


## 运行时棋盘（GridBoard，2026-11-01 地块纯逻辑化重构）：
## Map1001 有整图底图 → 底图节点挂载且 region=全图；地块无贴图渲染（逻辑/表现分离）；
## 查询语义不变：平地可停留、障碍不可通过；flags 接口（配置表 + 格级覆盖）行为正确
func _test_board_background() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/Map1001.json")
	if d == null:
		_check(false, "运行时棋盘：Map1001 读入")
		return
	var board := GridBoard.new()
	root.add_child(board)
	board.setup(d.doc)
	_check(board._bg_sprite != null, "运行时棋盘：底图节点挂载（texture 可加载）")
	_check(board._bg_sprite.region_enabled
		and Rect2i(board._bg_sprite.region_rect) == Rect2i(0, 0, board._bg_sprite.texture.get_width(),
			board._bg_sprite.texture.get_height()),
		"运行时棋盘：整图底图 region = 全图（字符串格式缺省 region，grid_board 始终启用 region）")
	_check(board.get_flags(Vector2i(25, 15))["pass"] == true
		and board.can_stay(Vector2i(25, 15), 1), "运行时棋盘：平地格 flags.pass=true 可停留")
	var obstacle_cell := Vector2i(3, 0)
	if not str(d.doc["terrains"].get("3,0", "")).begins_with("obstacle"):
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
	_check(int(board.get_terrain_prop(Vector2i(1, 1), "defense_bonus", 0)) == 4
		and int(board.get_terrain_prop(Vector2i(0, 0), "defense_bonus", 0)) == 0,
		"flags：defense_bonus 表驱动（森林 4 / 平地 0）")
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
