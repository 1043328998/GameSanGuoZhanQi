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
	_test_level01_roundtrip()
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
	await _test_canvas_input_path()  # 协程必须 await：否则 _run 不等它，quit() 先跑，用例停在首个 await 之后
	# 清理临时文件
	if FileAccess.file_exists(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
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


## 现有 level_01 原样往返（与运行时读取口径一致）
func _test_level01_roundtrip() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	_check(d != null, "level_01 读入")
	if d == null:
		return
	_check(d.get_level_name() == "原型关卡 01", "关卡名")
	_check(d.get_grid_width() == 12 and d.get_grid_height() == 10, "棋盘尺寸")
	_check(d.doc["terrains"].size() == 8, "terrains 8 项（只记非平地）")
	_check(d.doc["units"].size() == 11, "units 11 个")
	_check(d.save_to_file(TMP), "level_01 另存成功")
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.doc == d.doc, "level_01 roundtrip 语义相等")


## 背景底图（美术资源）：level_01 已挂底图；set/clear roundtrip，无图关卡 JSON 不出现该键
func _test_background() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	_check(d != null and d.get_background() == "res://assets/maps/level01_world.png",
		"level_01 底图字段读出")
	var s: RefCounted = LevelData.create("无底图", 4, 4)
	_check(s.get_background() == "" and not s.doc.has("background"), "无底图 = 无键")
	s.set_background("res://assets/maps/level01_world.png")
	_check(s.doc.get("background") == "res://assets/maps/level01_world.png", "set_background 写入")
	s.save_to_file(TMP)
	var r: RefCounted = LevelData.load_from_file(TMP)
	_check(r != null and r.get_background() == "res://assets/maps/level01_world.png", "底图 roundtrip")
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


## 出生校验（3A-2）：与运行时同源——level_01 全部单位反向验证 + 各类非法用例
func _test_placement_valid() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	_check(d != null, "校验：level_01 读入")
	if d == null:
		return
	var units: Array = d.get_units()
	for i: int in units.size():
		var u: Dictionary = units[i]
		var anchor := Vector2i(int(u["x"]), int(u["y"]))
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		_check(d.placement_valid(anchor, usz, i),
			"反向验证：level_01 单位 %d（%s %s）合法" % [i, u.get("team", "?"), u.get("name", "?")])
	# 非法用例：障碍格 / 高度>体型 / 重叠 / 越界（森林高度用例见下方合成关，level_01 的
	# forest#2 两格都在泰坦 footprint 内，无法作独立用例）
	_check(not d.placement_valid(Vector2i(3, 2), 1), "障碍格拒绝")
	_check(not d.placement_valid(Vector2i(8, 0), 3), "泰坦 footprint 与他单位重叠拒绝")
	_check(not d.placement_valid(Vector2i(11, 9), 2), "footprint 伸出右边界拒绝")
	_check(not d.placement_valid(Vector2i(-1, 0), 1), "负坐标拒绝")
	# footprint 任一格反查（与游戏点选口径一致）
	_check(d.unit_index_at(Vector2i(8, 0)) == 10 and d.unit_index_at(Vector2i(10, 2)) == 10
		and d.unit_index_at(Vector2i(9, 1)) == 10, "泰坦 footprint 任一格反查 = 下标 10")
	_check(d.unit_index_at(Vector2i(0, 0)) == -1, "空格反查 = -1")
	# 高度≤体型（合成关，隔离单位占用干扰）
	var s: RefCounted = LevelData.create("高度关", 12, 10)
	s.set_terrain(5, 5, "forest", 2)
	_check(not s.placement_valid(Vector2i(5, 5), 1), "forest#2 上 1×1 拒绝（高度>体型）")
	_check(s.placement_valid(Vector2i(5, 5), 2), "forest#2 上 2×2 通过（高度≤体型）")
	_check(s.placement_valid(Vector2i(5, 5), 3), "forest#2 上 3×3 通过（高度≤体型）")


## 单位 command（3A-2）：增改迁移删 + 缺省补齐 roundtrip
func _test_unit_commands() -> void:
	var d: RefCounted = LevelData.create("单位关", 12, 10)
	var idx: int = d.add_unit({"team": "player", "name": "法师", "class": "mage",
		"level": 3, "x": 3, "y": 6, "skills": ["fireball"]})
	_check(idx == 0, "add_unit 返回下标")
	_check(d.get_units()[0]["size"] == 1 and d.get_units()[0]["skills"] == ["fireball"],
		"size 缺省补 1 / skills 保留")
	var idx2: int = d.add_unit({"team": "enemy", "name": "泰坦", "class": "titan",
		"level": 1, "x": 8, "y": 0, "size": 3})
	_check(d.get_units()[1]["skills"] == [], "skills 缺省补 []")
	_check(d.update_unit(idx, {"level": 5, "name": "大法师"}), "update_unit 成功")
	_check(d.get_units()[0]["level"] == 5 and d.get_units()[0]["name"] == "大法师", "update_unit 生效")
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
		_check(r.get_units().size() == 1 and str(ru["name"]) == "大法师"
			and str(ru["team"]) == "player" and str(ru["class"]) == "mage"
			and int(ru["level"]) == 5 and int(ru["x"]) == 4 and int(ru["y"]) == 6
			and ru["skills"] == ["fireball"], "单位 command roundtrip 语义相等")


## 尺寸调整（3A-2）：裁剪计数 + 越界清除 + 放大无裁剪
func _test_resize() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	var trim: Dictionary = d.resize(8, 8)
	_check(trim == {"terrains": 4, "units": 2},
		"缩到 8×8：裁 4 地形格（x≥8）、删 2 单位（泰坦/萨满）")
	_check(d.doc["terrains"].size() == 4 and d.get_units().size() == 9, "裁剪后数量正确")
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


## 尺寸档位（批次⑤，对标市面成熟战棋地图规格）：三档上限常量 + 现役关卡全落在档内
func _test_size_tiers() -> void:
	_check(LevelData.SIZE_SMALL_MAX == Vector2i(16, 12)
		and LevelData.SIZE_STANDARD_MAX == Vector2i(24, 20)
		and LevelData.SIZE_LARGE_MAX == Vector2i(30, 22), "尺寸三档上限常量（小/标准/大）")
	_check(LevelData.DEFAULT_WIDTH <= LevelData.SIZE_SMALL_MAX.x
		and LevelData.DEFAULT_HEIGHT <= LevelData.SIZE_SMALL_MAX.y, "缺省新建尺寸属小型档")
	var over := 0
	for lv in ["level_01", "level_02", "level_03", "level_04"]:
		var d: RefCounted = LevelData.load_from_file("res://levels/%s.json" % lv)
		if d == null:
			continue
		if d.get_grid_width() > LevelData.SIZE_LARGE_MAX.x or d.get_grid_height() > LevelData.SIZE_LARGE_MAX.y:
			over += 1
	_check(over == 0, "现役 4 关尺寸均在大型档上限内")
	# 新建立即处于档位语义内（create 只夹下限，档位由编辑器软警告把关）
	var big: RefCounted = LevelData.create("大档关", 30, 22)
	_check(big.get_grid_width() == 30 and big.get_grid_height() == 22, "30×22 大档上限可建")


func _test_class_catalog_sync() -> void:
	var ids := LevelData.load_new_system_class_ids()
	_check(ids.size() == 16, "class_grades.json 新体系 16 个职业")
	_check(ids.has("curser") and ids.has("light_infantry"), "新体系含咒刃/轻步兵")
	_check(not ids.has("titan") and not ids.has("hero"), "泰坦/主角为旧档案（不在新体系集）")
	var classes: Variant = LevelData.load_json("res://data/classes.json")
	_check(typeof(classes) == TYPE_ARRAY and classes.size() == 30, "classes.json 30 个（16 新 + 14 旧）")
	var bad_shape := 0
	var legacy_count := 0
	for c: Variant in classes:
		if typeof(c) != TYPE_DICTIONARY or not c.has("id") or not c.has("name") \
				or typeof(c.get("base")) != TYPE_DICTIONARY:
			bad_shape += 1
		elif not ids.has(str(c["id"])):
			legacy_count += 1
	_check(bad_shape == 0, "职业条目齐备 id/name/base")
	_check(legacy_count == 14, "旧档案恰 14 个（class_grades.json 之外全标注·旧）")
	# Lv1 预览：新体系 tec 键与旧档案 technique 键同口径；蓝/技随新数值口径入列
	var by_id := {}
	for c: Variant in classes:
		by_id[str(c["id"])] = c
	_check(LevelData.class_stats_text(by_id["light_infantry"]) == "Lv1：血38 蓝8 攻19 防4 技14 移3 射1",
		"新体系 Lv1 预览（tec 键）")
	_check(LevelData.class_stats_text(by_id["titan"]) == "Lv1：血45 蓝0 攻11 防3 技4 移2 射1",
		"旧档案 Lv1 预览（technique 键回退）")
	_check(LevelData.class_stats_text({}) == "Lv1：", "空定义预览为空表")


## 运行时底图渲染（GridBoard）：level_01 有底图 → 底图节点挂载、平地格让位美术、非平地格照常铺贴图
func _test_board_background() -> void:
	var d: RefCounted = LevelData.load_from_file("res://levels/level_01.json")
	if d == null:
		_check(false, "运行时底图：level_01 读入")
		return
	var board := GridBoard.new()
	root.add_child(board)
	board.setup(d.doc)
	_check(board._bg_sprite != null, "运行时底图：底图节点挂载（texture 可加载）")
	_check(board.terrain_layer.get_cell_source_id(Vector2i(0, 0)) == -1, "运行时底图：平地格跳过程序贴图")
	_check(board.terrain_layer.get_cell_source_id(Vector2i(3, 2)) >= 0, "运行时底图：障碍格照常铺贴图")
	_check(board.get_terrain_at(Vector2i(0, 0)) == GridBoard.Terrain.PLAIN
		and board.is_walkable(Vector2i(0, 0)), "运行时底图：跳过渲染不改查询语义（仍平地可走）")
	board.queue_free()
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
	p.u_class = "light_cavalry"
	ev.pressed = true
	ev.position = Vector2(40, 40)  # cell(0,0)
	p.canvas._gui_input(ev)
	_check(p.data.get_units().size() == 1
		and str(p.data.get_units()[0].get("class")) == "light_cavalry",
		"place 模式点击经完整 UI 路径落位轻骑兵")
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
	p.queue_free()
	await process_frame
