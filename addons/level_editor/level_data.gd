extends RefCounted
## 关卡数据模型（场景/关卡分层 2026-11-15 重构）：关卡 JSON（levels/*.json）的唯一读写入口。
## 关卡层 = 单位（units，带 scene 下标跨场景）+ 胜负条件（objectives）+ AI/机制等，
## 纯"这场仗怎么打"；格子地貌/棋盘几何/美术底图归场景层（scene_data.gd），经 "scenes" 有序列表引用。
##
## 刻意不用 class_name（addons 内部 preload 引用），不污染游戏侧类缓存；
## 不依赖任何编辑器 API，headless 可测（scripts/tests/test_level_data.gd）。
##
## 两种文档形态（is_split() 区分）：
##   分离格式：doc 含 "scenes"（场景路径有序列表），场景数据在场景文件里；
##             scene = 当前绑定场景（set_scene_index 切换），单位坐标相对所属场景格子。
##   旧内联格式（读取兼容）：doc 无 "scenes"，terrains/grid/background 内联——
##             scene 以 from_dict 视图模式包着 level doc 自己（零拷贝，roundtrip 不变）。
## 编辑器一律产出分离格式（convert_to_split + 伴随场景落盘归面板 save 流程管）。
##
## schema（分离格式）：
##   name / scenes [场景路径, ...]（有序：阶段切换按序号驱动，当前战斗 = 第 0 场）/
##   units [{scene?: 0-based 下标（缺省 0）, character?, team, x, y, size, ...}]
##   objectives {victory, defeat, turn_limit, must_survive} / ai_profile（可缺省）/ mechanics（可缺省）
##   camera {cx, cy}（初始视角中心，格子坐标；可缺省 = 运行时默认居中，2026-11-15 视角/布阵批次）
##   deploy {cap, roster, slots}（布阵配置，整段可缺省 = 无布阵阶段；2026-11-15 同批次）：
##     cap = 自由上阵上限（0 = 按自由槽位数）；roster = 自由可选角色池（空数组 = 全部角色）；
##     slots [{scene?, x, y, dir, character?}]——character 绑定 = 强制上阵（占槽不占 cap、玩家不可换），
##     缺省 = 自由槽（布阵阶段由玩家放入，朝向恒为槽位 dir，玩家不可改）

signal changed  # 任何 command 修改后发出，视图层据此重绘

const SceneData = preload("res://addons/level_editor/scene_data.gd")

# 常量经 SceneData 同名常量转发（旧调用点/测试引用 LevelData.DEFAULT_WIDTH 等不断链）
const DEFAULT_WIDTH := SceneData.DEFAULT_WIDTH
const DEFAULT_HEIGHT := SceneData.DEFAULT_HEIGHT
const CELL_SIZE := SceneData.CELL_SIZE
const SIZE_SMALL_MAX := SceneData.SIZE_SMALL_MAX
const SIZE_STANDARD_MAX := SceneData.SIZE_STANDARD_MAX
const SIZE_LARGE_MAX := SceneData.SIZE_LARGE_MAX

var doc := {}

# 当前绑定的场景（SceneData）；旧内联格式 = 包着 doc 自己的视图；分离格式 = scenes[scene_index] 文件
var scene: RefCounted = null
var scene_index := 0      # 当前场景下标（单位按它过滤/盖章）
var scene_path := ""      # 当前场景文件路径（旧内联格式 = 空串）


## 新建空白关卡（旧内联形态，测试与运行兼容用）；编辑器新关一律走 create_split
static func create(level_name: String, w: int, h: int) -> RefCounted:
	var d := new()
	d.doc = {
		"name": level_name,
		"grid_width": maxi(1, w),
		"grid_height": maxi(1, h),
		"cell_size": CELL_SIZE,
		"terrains": {},
		"units": [],
		"objectives": default_objectives(),
	}
	d._bind_inline_scene()
	return d


## 新建分离格式关卡：场景为内存伴随场景（未落盘，scene_path = ""），
## 保存时由面板落盘到 assets/scenes/ 并写入 scenes 引用
static func create_split(level_name: String, w: int, h: int) -> RefCounted:
	var d := new()
	d.doc = {
		"name": level_name,
		"scenes": [],
		"units": [],
		"objectives": default_objectives(),
	}
	d.scene = SceneData.create(level_name, w, h)
	d.scene_index = 0
	d.scene_path = ""
	return d


## 目标字段缺省值（批次④）：新建与旧关补齐同一出口，与 game_manager.setup_objectives 默认值同口径
static func default_objectives() -> Dictionary:
	return {"victory": "歼灭所有敌人", "defeat": "我方全灭", "turn_limit": 0, "must_survive": []}


## 从文件读入；无文件 / 解析失败 / 非字典返回 null
static func load_from_file(path: String) -> RefCounted:
	if not FileAccess.file_exists(path):
		push_warning("关卡文件不存在: " + path)
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	if data == null or typeof(data) != TYPE_DICTIONARY:
		push_warning("关卡 JSON 解析失败: " + path)
		return null
	var d := new()
	d.doc = data
	d.doc["name"] = str(d.doc.get("name", ""))
	if typeof(d.doc.get("units")) != TYPE_ARRAY:
		d.doc["units"] = []
	if typeof(d.doc.get("objectives")) != TYPE_DICTIONARY:
		d.doc["objectives"] = default_objectives()
	# 回合上限类型归一（JSON roundtrip 浮点陷阱 #26：0 读回成 0.0，字典 == 类型敏感）
	var obj: Dictionary = d.doc["objectives"]
	obj["turn_limit"] = maxi(0, int(obj.get("turn_limit", 0)))
	d.doc["objectives"] = obj
	d._normalize_camera()
	d._normalize_deploy()
	d._normalize_supply()
	if d.is_split():
		d.set_scene_index(0)  # 绑定首场；场景文件缺失时 scene 留 null，编辑器红字提示
	else:
		# 旧内联格式补齐（与运行时 _load_level 的读取口径一致）
		d.doc["grid_width"] = int(d.doc.get("grid_width", DEFAULT_WIDTH))
		d.doc["grid_height"] = int(d.doc.get("grid_height", DEFAULT_HEIGHT))
		d.doc["cell_size"] = int(d.doc.get("cell_size", CELL_SIZE))
		if typeof(d.doc.get("terrains")) != TYPE_DICTIONARY:
			d.doc["terrains"] = {}
		d._bind_inline_scene()
	return d


## 分离格式判定：doc 含 scenes 数组（含空列表——新建关卡的"分离意图"也算）
func is_split() -> bool:
	return typeof(doc.get("scenes")) == TYPE_ARRAY


## 旧内联格式：场景视图包着 level doc 自己（terrains/grid/background 零拷贝共享）
func _bind_inline_scene() -> void:
	scene = SceneData.from_dict(doc)
	scene_index = 0
	scene_path = ""


## 保存：先写 .tmp 再原子替换。只写关卡自己的 doc（场景文件经 save_scene_to 单独落盘）
func save_to_file(path: String) -> bool:
	var text := JSON.stringify(doc, "  ")
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("关卡写入失败: " + path)
		return false
	f.store_string(text)
	f.close()
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		# 原子替换失败（个别文件系统）：退化为直写
		f = FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			push_error("关卡写入失败: " + path)
			return false
		f.store_string(text)
		f.close()
	return true


# ---------------- 场景层委托（ scene 为 null = 场景文件缺失，一律给安全缺省 ） ----------------

func get_level_name() -> String:
	return str(doc.get("name", ""))


func set_level_name(v: String) -> void:
	doc["name"] = v
	changed.emit()


func get_grid_width() -> int:
	return scene.get_grid_width() if scene != null else DEFAULT_WIDTH


func get_grid_height() -> int:
	return scene.get_grid_height() if scene != null else DEFAULT_HEIGHT


func in_bounds(x: int, y: int) -> bool:
	return scene != null and scene.in_bounds(x, y)


func get_terrain(x: int, y: int) -> Dictionary:
	return scene.get_terrain(x, y) if scene != null else {"type": "plain", "h": 1}


func set_terrain(x: int, y: int, type: String, h: int) -> bool:
	if scene == null:
		return false
	var r: bool = scene.set_terrain(x, y, type, h)
	if r:
		changed.emit()  # 转发：画布只监听 level 的 changed（旧内联视图时 scene 信号到不了画布）
	return r


func erase_terrain(x: int, y: int) -> bool:
	if scene == null:
		return false
	var r: bool = scene.erase_terrain(x, y)
	if r:
		changed.emit()
	return r


func get_terrains_dict() -> Dictionary:
	return scene.get_terrains_dict() if scene != null else {}


func get_background() -> String:
	return scene.get_background() if scene != null else ""


func get_background_region() -> Rect2i:
	return scene.get_background_region() if scene != null else Rect2i()


func set_background(path: String, region: Rect2i = Rect2i()) -> void:
	if scene != null:
		scene.set_background(path, region)
		changed.emit()


## 旧内联格式 → 分离格式：内联场景字段抽进独立场景字典（场景视图改包它），
## level doc 摘除场景键并加空 scenes 列表（由 save_scene_to/面板填引用）。
## 已是分离格式 = 无操作
func convert_to_split() -> void:
	if is_split():
		return
	var sd := {}
	for k: String in ["name", "grid_width", "grid_height", "cell_size", "background", "terrains"]:
		if doc.has(k):
			sd[k] = doc[k]
	scene = SceneData.from_dict(sd)
	for k: String in ["grid_width", "grid_height", "cell_size", "background", "terrains"]:
		doc.erase(k)
	doc["scenes"] = []
	scene_index = 0
	scene_path = ""
	changed.emit()


## 场景落盘并登记引用：写场景文件 → 记 scene_path → scenes 列表为空时填入（面板保存流程用）
func save_scene_to(path: String) -> bool:
	if scene == null:
		push_error("无绑定场景可保存")
		return false
	if not scene.save_to_file(path):
		return false
	scene_path = path
	if is_split() and (doc["scenes"] as Array).is_empty():
		doc["scenes"] = [path]
		changed.emit()
	return true


# ---------------- 场景列表（分离格式；有序 = 阶段顺序） ----------------

func get_scene_paths() -> Array:
	return doc.get("scenes", []) if is_split() else []


## 追加场景引用（面板「添加场景…」）
func add_scene(path: String) -> void:
	if not is_split():
		doc["scenes"] = []
	(doc["scenes"] as Array).append(path)
	changed.emit()


## 移除场景引用：该场景的单位/布阵槽位一并删除，更高下标顺移（面板弹确认后调用）
func remove_scene_at(i: int) -> bool:
	if not is_split() or i < 0 or i >= (doc["scenes"] as Array).size():
		return false
	(doc["scenes"] as Array).remove_at(i)
	var kept: Array = []
	for u: Variant in doc["units"]:
		if typeof(u) != TYPE_DICTIONARY:
			continue
		var us: int = int(u.get("scene", 0))
		if us == i:
			continue  # 随场景删除
		if us > i:
			u["scene"] = us - 1  # 顺移
		kept.append(u)
	doc["units"] = kept
	if deploy_enabled():
		var kept_s: Array = []
		for s: Variant in _deploy().get("slots", []):
			if typeof(s) != TYPE_DICTIONARY:
				continue
			var ss: int = int(s.get("scene", 0))
			if ss == i:
				continue
			if ss > i:
				s["scene"] = ss - 1
			kept_s.append(s)
		_deploy()["slots"] = kept_s
	if scene_index >= (doc["scenes"] as Array).size():
		scene_index = maxi(0, (doc["scenes"] as Array).size() - 1)
	if (doc["scenes"] as Array).is_empty():
		scene = null
		scene_path = ""
	else:
		set_scene_index(mini(scene_index, (doc["scenes"] as Array).size() - 1))
	changed.emit()
	return true


## 切换当前绑定场景（场景页签）：读 scenes[i] 文件；缺失 = scene 置 null（编辑器红字）
func set_scene_index(i: int) -> void:
	if not is_split():
		return
	var paths: Array = doc["scenes"]
	if i < 0 or i >= paths.size():
		return
	scene_index = i
	scene_path = str(paths[i])
	scene = SceneData.load_from_file(scene_path)
	changed.emit()


# ---------------- 初始视角（关卡层：格子坐标中心点；缩放不进配置，进关走运行时默认机位） ----------------

## 初始视角中心格；未配置返回 (-1,-1)
func get_camera_cell() -> Vector2i:
	if typeof(doc.get("camera")) != TYPE_DICTIONARY:
		return Vector2i(-1, -1)
	var c: Dictionary = doc["camera"]
	return Vector2i(int(c.get("cx", -1)), int(c.get("cy", -1)))


func has_camera() -> bool:
	return get_camera_cell().x >= 0


func set_camera_cell(cell: Vector2i) -> void:
	doc["camera"] = {"cx": cell.x, "cy": cell.y}
	changed.emit()


func clear_camera() -> void:
	if doc.erase("camera"):
		changed.emit()


## 读入归一：合法字典（cx/cy 可 int 化）保留并去浮点，其余形态丢弃（camera 无非字典的合法形态）
func _normalize_camera() -> void:
	if typeof(doc.get("camera")) != TYPE_DICTIONARY:
		doc.erase("camera")
		return
	var c: Dictionary = doc["camera"]
	var cx := int(c.get("cx", -1))
	var cy := int(c.get("cy", -1))
	if cx < 0 or cy < 0:
		doc.erase("camera")
	else:
		doc["camera"] = {"cx": cx, "cy": cy}


# ---------------- 布阵配置（关卡层 deploy 段；整段可缺省 = 无布阵阶段） ----------------

const DEPLOY_DIRS: Array = ["up", "down", "left", "right"]
const DEFAULT_DEPLOY_DIR := "down"


## 布阵配置是否存在（编辑器「启用」= 建段；「停用」= 整段删除，不落 JSON）
func deploy_enabled() -> bool:
	return typeof(doc.get("deploy")) == TYPE_DICTIONARY


func set_deploy_enabled(v: bool) -> void:
	if v == deploy_enabled():
		return
	if v:
		doc["deploy"] = {"cap": 0, "roster": [], "slots": []}
	else:
		doc.erase("deploy")
	changed.emit()


## deploy 段 ensured 访问（调用方保证 deploy_enabled 已成立）
func _deploy() -> Dictionary:
	return doc["deploy"]


## 自由上阵上限（0 = 按自由槽位数）；恒钳非负
func get_deploy_cap() -> int:
	return maxi(0, int(_deploy().get("cap", 0))) if deploy_enabled() else 0


func set_deploy_cap(n: int) -> void:
	if not deploy_enabled():
		return
	_deploy()["cap"] = maxi(0, n)
	changed.emit()


## 实际生效上限：cap 为 0 或超过自由槽位数时按自由槽位数收
func effective_deploy_cap() -> int:
	var free := get_free_slot_count()
	var cap := get_deploy_cap()
	return mini(cap, free) if cap > 0 else free


## 自由可选角色池（角色 id 列表；空 = 全部角色，暂定口径）
func get_roster() -> Array:
	return (_deploy().get("roster", []) as Array).duplicate() if deploy_enabled() else []


func set_roster(ids: Array) -> void:
	if not deploy_enabled():
		return
	var clean: Array = []
	for e: Variant in ids:
		var s := str(e)
		if s != "" and not clean.has(s):
			clean.append(s)
	_deploy()["roster"] = clean
	changed.emit()


## 读入归一：deploy 非字典丢弃；cap/roster/slots 逐字段归一（与 units 同宽容度，
## 槽位缺 x/y 丢弃、dir 非法回默认、character 空串不写键——roundtrip 语义相等前提）
func _normalize_deploy() -> void:
	if typeof(doc.get("deploy")) != TYPE_DICTIONARY:
		doc.erase("deploy")
		return
	var dep: Dictionary = doc["deploy"]
	dep["cap"] = maxi(0, int(dep.get("cap", 0)))
	var rr: Array = []
	if typeof(dep.get("roster")) == TYPE_ARRAY:
		for e: Variant in dep["roster"]:
			var s := str(e)
			if s != "" and not rr.has(s):
				rr.append(s)
	dep["roster"] = rr
	var ss: Array = []
	if typeof(dep.get("slots")) == TYPE_ARRAY:
		for s: Variant in dep["slots"]:
			if typeof(s) != TYPE_DICTIONARY or not s.has("x") or not s.has("y"):
				continue
			var ns := {"scene": maxi(0, int(s.get("scene", 0))),
				"x": int(s["x"]), "y": int(s["y"])}
			var dir := str(s.get("dir", DEFAULT_DEPLOY_DIR))
			ns["dir"] = dir if DEPLOY_DIRS.has(dir) else DEFAULT_DEPLOY_DIR
			var rid := str(s.get("character", ""))
			if rid != "":
				ns["character"] = rid
			ss.append(ns)
	dep["slots"] = ss
	doc["deploy"] = dep


## 当前场景槽位全量下标表（doc["deploy"]["slots"] 内位置；子列表下标 k ↔ 全局 slot_map[k]）
func _scene_slot_map() -> Array:
	var out: Array = []
	if not deploy_enabled():
		return out
	var slots: Array = _deploy().get("slots", [])
	for i: int in slots.size():
		if typeof(slots[i]) == TYPE_DICTIONARY and int(slots[i].get("scene", 0)) == scene_index:
			out.append(i)
	return out


## 当前场景槽位子列表（共享 dict 引用，编辑即改 doc 内对象）
func get_deploy_slots() -> Array:
	var out: Array = []
	var slots: Array = _deploy().get("slots", []) if deploy_enabled() else []
	for i: int in _scene_slot_map():
		out.append(slots[i])
	return out


## 当前场景自由槽位数（character 未绑定）
func get_free_slot_count() -> int:
	var n := 0
	for s: Dictionary in get_deploy_slots():
		if str(s.get("character", "")) == "":
			n += 1
	return n


## 槽位反查【子列表】下标；无则 -1
func slot_index_at(cell: Vector2i) -> int:
	var slots: Array = _deploy().get("slots", []) if deploy_enabled() else []
	var map: Array = _scene_slot_map()
	for pos: int in map.size():
		if int(slots[map[pos]].get("x", -1)) == cell.x and int(slots[map[pos]].get("y", -1)) == cell.y:
			return pos
	return -1


## 槽位落点校验（与单位 placement_valid 同口径）：地形可停留 + 不与当前场景单位/槽位重叠
func slot_valid(cell: Vector2i, ignore_index: int = -1) -> bool:
	if scene == null or not scene.terrain_placement_valid(cell, 1):
		return false
	if unit_index_at(cell) >= 0:
		return false
	var sub: Array = get_deploy_slots()  # 子列表下标口径，与 ignore_index / slot_index_at 一致
	for k: int in sub.size():
		if k == ignore_index:
			continue
		if int(sub[k].get("x", -99)) == cell.x and int(sub[k].get("y", -99)) == cell.y:
			return false
	return true


## 左键语义：已有槽位 = 删除；无 = 添加（默认朝向 down，scene 按当前场景盖章）。返回是否有变更
func toggle_deploy_slot(cell: Vector2i) -> bool:
	if not deploy_enabled():
		return false
	var idx := slot_index_at(cell)
	if idx >= 0:
		(_deploy()["slots"] as Array).remove_at(_scene_slot_map()[idx])
		changed.emit()
		return true
	if not slot_valid(cell):
		return false
	(_deploy()["slots"] as Array).append(
		{"scene": scene_index, "x": cell.x, "y": cell.y, "dir": DEFAULT_DEPLOY_DIR})
	changed.emit()
	return true


## 改槽位朝向（index = 子列表下标；dir 限 DEPLOY_DIRS）
func set_slot_dir(index: int, dir: String) -> bool:
	if not deploy_enabled() or not DEPLOY_DIRS.has(dir):
		return false
	var map: Array = _scene_slot_map()
	if index < 0 or index >= map.size():
		return false
	(_deploy()["slots"] as Array)[map[index]]["dir"] = dir
	changed.emit()
	return true


## 绑定/解绑强制上阵角色（rid 空串 = 解绑回自由槽）
func set_slot_character(index: int, rid: String) -> bool:
	if not deploy_enabled():
		return false
	var map: Array = _scene_slot_map()
	if index < 0 or index >= map.size():
		return false
	var s: Dictionary = (_deploy()["slots"] as Array)[map[index]]
	if rid.is_empty():
		s.erase("character")
	else:
		s["character"] = rid
	changed.emit()
	return true


# ---------------- 单位（下标口径 = 当前场景子列表；doc 内全量跨场景，scene 下标盖章） ----------------

## 当前场景单位的全局下标表（doc["units"] 内的位置），子列表下标 k ↔ 全局 map[k]
func _scene_unit_map() -> Array:
	var out: Array = []
	var units: Array = doc["units"]
	for i: int in units.size():
		if typeof(units[i]) == TYPE_DICTIONARY and int(units[i].get("scene", 0)) == scene_index:
			out.append(i)
	return out


## 当前场景的单位子列表（共享 dict 引用，编辑即改 doc 内对象）
func get_units() -> Array:
	var out: Array = []
	var units: Array = doc["units"]
	for i: int in _scene_unit_map():
		out.append(units[i])
	return out


## footprint 任一格反查单位【子列表】下标（与游戏点选口径一致：身体任一格都算）；无则 -1
func unit_index_at(cell: Vector2i) -> int:
	var units: Array = doc["units"]
	var map: Array = _scene_unit_map()
	for k: int in map.size():
		var u: Dictionary = units[map[k]]
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		if cell.x >= int(u.get("x", -1)) and cell.x < int(u.get("x", -1)) + usz \
				and cell.y >= int(u.get("y", -1)) and cell.y < int(u.get("y", -1)) + usz:
			return k
	return -1


## 出生校验（与运行时同源）：地形侧经场景 GridBoard 真身（界内 + 可停留）；
## 重叠只与【当前场景】单位查（跨场景单位不占本场格子）。ignore_index = 子列表下标
func placement_valid(anchor: Vector2i, usz: int, ignore_index: int = -1) -> bool:
	if scene == null or not scene.terrain_placement_valid(anchor, usz):
		return false
	var units: Array = doc["units"]
	var map: Array = _scene_unit_map()
	for k: int in map.size():
		if k == ignore_index:
			continue
		var u: Dictionary = units[map[k]]
		var other_sz := clampi(int(u.get("size", 1)), 1, 3)
		if SceneData._rect_intersect(anchor, usz, Vector2i(int(u.get("x", -99)), int(u.get("y", -99))), other_sz):
			return false
	return true


## 新增单位（spec 由调用方组装：角色引用 {character, team, x, y, size} 或旧内联完整配置；
## 调用方先过 placement_valid）。scene 下标按当前场景盖章（编辑器产出单位恒显式带 scene）。
## 返回【子列表】下标；size 缺省补齐 1。
## 注意：不默认注入 skills 等可选键——空 skills 会经"关卡同名字段覆盖档案"清空角色档案技能
func add_unit(spec: Dictionary) -> int:
	var u := spec.duplicate()
	u["size"] = clampi(int(u.get("size", 1)), 1, 3)
	u["scene"] = scene_index
	doc["units"].append(u)
	changed.emit()
	return _scene_unit_map().size() - 1


## 合并修改单位字段（fields 顶层键；index = 子列表下标）；返回是否成功。
## 值为 null 表示删除该键（检查器把朝向等可选字段重置回缺省时用，保持 JSON 省键惯例）
func update_unit(index: int, fields: Dictionary) -> bool:
	var map: Array = _scene_unit_map()
	if index < 0 or index >= map.size():
		return false
	var u: Dictionary = doc["units"][map[index]]
	for k: String in fields:
		if fields[k] == null:
			u.erase(k)
		else:
			u[k] = fields[k]
	changed.emit()
	return true


## 删除单位（index = 子列表下标）
func remove_unit(index: int) -> bool:
	var map: Array = _scene_unit_map()
	if index < 0 or index >= map.size():
		return false
	doc["units"].remove_at(map[index])
	changed.emit()
	return true


## 迁移单位锚点（调用方先过 placement_valid(new_anchor, size, ignore_index=index)）
func move_unit(index: int, new_anchor: Vector2i) -> bool:
	return update_unit(index, {"x": new_anchor.x, "y": new_anchor.y})


# ---------------- 尺寸调整（场景层操作 + 本单位裁剪；单位按当前场景过滤） ----------------
## 改棋盘尺寸：越界地形格清除（场景）、越界/footprint 伸出边界的【当前场景】单位删除，
## 越界【当前场景】布阵槽位一并删除。返回裁剪统计 {"terrains": n, "units": n, "slots": n}，
## 供面板弹确认前预演
func resize(new_w: int, new_h: int) -> Dictionary:
	var trim := {"terrains": 0, "units": 0, "slots": 0}
	if scene != null:
		var t: Dictionary = scene.resize(new_w, new_h)
		trim["terrains"] = int(t.get("terrains", 0))
	var trimmed_u := 0
	var kept: Array = []
	for u: Variant in doc["units"]:
		if typeof(u) != TYPE_DICTIONARY or int(u.get("scene", 0)) != scene_index:
			kept.append(u)  # 别的场景单位不裁
			continue
		var usz := clampi(int(u.get("size", 1)), 1, 3)
		if int(u.get("x", -1)) < 0 or int(u.get("y", -1)) < 0 \
				or int(u.get("x", -1)) + usz > get_grid_width() \
				or int(u.get("y", -1)) + usz > get_grid_height():
			trimmed_u += 1
		else:
			kept.append(u)
	if trimmed_u > 0:
		doc["units"] = kept
	trim["units"] = trimmed_u
	trim["slots"] = _trim_deploy_slots(new_w, new_h)
	changed.emit()  # 画布只监听 level 的 changed：场景侧裁剪/尺寸变化统一在此转发
	return trim


## 越界【当前场景】布阵槽位删除（槽位恒 1×1：锚点越界即裁，与单位 footprint 口径对齐）；
## 返回裁剪数。别的场景槽位不裁
func _trim_deploy_slots(new_w: int, new_h: int) -> int:
	if not deploy_enabled():
		return 0
	var trimmed := 0
	var kept: Array = []
	for s: Variant in _deploy().get("slots", []):
		if typeof(s) != TYPE_DICTIONARY or int(s.get("scene", 0)) != scene_index:
			kept.append(s)
			continue
		if int(s.get("x", -1)) < 0 or int(s.get("y", -1)) < 0 \
				or int(s.get("x", -1)) >= new_w or int(s.get("y", -1)) >= new_h:
			trimmed += 1
		else:
			kept.append(s)
	if trimmed > 0:
		_deploy()["slots"] = kept
	return trimmed


# ---------------- 静态工具（地形格式/目录读取，scene_data 的兼容转发层） ----------------
## 地形值解析："forest#2" -> {type="forest", h=2}；无后缀 h=1
static func parse_terrain_value(v: String) -> Dictionary:
	return SceneData.parse_terrain_value(v)


## 地形值格式化（plain#1 = 空地不存；h=1 只写类型名，h>1 写 "type#h"）
static func format_terrain(type: String, h: int) -> String:
	return SceneData.format_terrain(type, h)


## 读 JSON 文件为 Variant；无文件/解析失败返回 null
static func load_json(path: String) -> Variant:
	return SceneData.load_json(path)


# ---------------- 职业目录辅助（编辑器面板用，直读 data/*.json 真源） ----------------
## 新体系职业 id 集（data/class_grades.json 字母档定义）；文件缺失/格式错返回空集
static func load_new_system_class_ids() -> Dictionary:
	var out := {}
	var g: Variant = load_json("res://data/class_grades.json")
	if typeof(g) == TYPE_DICTIONARY and typeof(g.get("classes")) == TYPE_ARRAY:
		for gc: Variant in g["classes"]:
			if typeof(gc) == TYPE_DICTIONARY and gc.has("id"):
				out[str(gc["id"])] = true
	return out


## Lv1 属性一览文本（base + growth×0 的通用口径：血/蓝/攻/防/移/射）。
## 技巧（tec/technique）已随暴击体系整体移除（2026-11-20）：tec 键出现也跳过，旧档宽容不显示
static func class_stats_text(cdef: Dictionary) -> String:
	var base: Dictionary = cdef.get("base", {})
	var parts: Array[String] = []
	for spec: Array in [["hp", "血"], ["mp", "蓝"], ["atk", "攻"], ["def", "防"],
			["move", "移"], ["range", "射"]]:
		var v: Variant = base.get(spec[0], null)
		if v != null:
			var num := float(v)
			# JSON 读入的数字一律 float（Godot 已知坑）：整数值去小数点显示
			parts.append("%s%s" % [spec[1], str(int(num)) if num == floor(num) else str(num)])
	return "Lv1：" + " ".join(parts)


# ---------------- 战役登记（2026-11-21 编辑器批次）：campaign.json 纯静态读写 ----------------
## 原则与本体一致：不依赖编辑器 API，headless 可测；写档先 .tmp 再原子替换。
## 全部函数接受 path 参数——测试走 user:// fixture，不碰真实 campaign.json（纪律 #29）。

const CAMPAIGN_PATH := "res://data/campaign.json"


## 读 campaign.json 原文；无文件/解析失败返回 {}（调用方按错误处理）
static func campaign_read_raw(path := CAMPAIGN_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = load_json(path)
	if data == null or typeof(data) != TYPE_DICTIONARY:
		return {}
	return data


## 关内唯一锚点查重：level_path 是否已登记（任一主线章 levels / extras 内，
## 字符串或 {path} 对象两种节点形态都算）
static func _campaign_registered_in(raw: Dictionary, level_path: String) -> bool:
	for ch: Variant in raw.get("chapters", []):
		if typeof(ch) != TYPE_DICTIONARY:
			continue
		for e: Variant in (ch as Dictionary).get("levels", []):
			if (typeof(e) == TYPE_STRING and str(e) == level_path) \
					or (typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("path", "")) == level_path):
				return true
	for e: Variant in raw.get("extras", []):
		if typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("path", "")) == level_path:
			return true
	return false


## v1 扁平 → v2 章节化升级（原 levels 进单隐式章 "main"，顺序不变；幂等：已有 chapters 无操作）
static func _campaign_upgrade_v1(raw: Dictionary) -> void:
	if raw.has("chapters"):
		return
	raw["chapters"] = [{"id": "main", "name_key": "", "levels": raw.get("levels", [])}]
	raw.erase("levels")
	raw["version"] = 2


## 登记关卡到战役：追加到末章 levels（幂等——已登记返回提示，不重复追加）；
## v1 文件自动升级 v2；无章节时建默认章 ch1。返回 "" = 成功，否则错误信息（调用方弹提示）
static func campaign_register_level(level_path: String, path := CAMPAIGN_PATH) -> String:
	if level_path == "":
		return "关卡尚未保存（无路径），先保存再登记"
	var raw := campaign_read_raw(path)
	if raw.is_empty():
		return "campaign.json 缺失或损坏，请手工检查 " + path
	_campaign_upgrade_v1(raw)
	if _campaign_registered_in(raw, level_path):
		return ""
	var chapters: Array = raw.get("chapters", [])
	if chapters.is_empty() or typeof(chapters[chapters.size() - 1]) != TYPE_DICTIONARY:
		chapters.append({"id": "ch1", "name_key": "", "levels": []})
		raw["chapters"] = chapters
	(chapters[chapters.size() - 1] as Dictionary)["levels"].append(level_path)
	if not raw.has("extras"):
		raw["extras"] = []
	if not raw.has("variants"):
		raw["variants"] = {}
	return "" if _campaign_write_raw(raw, path) else "campaign.json 写入失败: " + path


## 取消登记：从 chapters[].levels 与 extras 中移除该关节点（字符串或 {path} 对象两种形态都命中；
## 测试关登记试用完即删的入口）。幂等——本就不在登记里返回 ""（目标态即达成，不报错）；
## 章结构保留（空章不自动删，避免误删带 name_key 的章）；variants 键（变体依附主关，
## 手改数据）不在此触碰。返回 "" = 成功，否则错误信息
static func campaign_unregister_level(level_path: String, path := CAMPAIGN_PATH) -> String:
	if level_path == "":
		return "关卡路径为空"
	var raw := campaign_read_raw(path)
	if raw.is_empty():
		return "campaign.json 缺失或损坏，请手工检查 " + path
	_campaign_upgrade_v1(raw)
	var removed := false
	for ch: Variant in raw.get("chapters", []):
		if typeof(ch) != TYPE_DICTIONARY:
			continue
		var levels: Array = (ch as Dictionary).get("levels", [])
		var kept: Array = []
		for e: Variant in levels:
			var p := str(e) if typeof(e) == TYPE_STRING else str((e as Dictionary).get("path", ""))
			if p == level_path:
				removed = true
			else:
				kept.append(e)
		(ch as Dictionary)["levels"] = kept
	var kept_extras: Array = []
	for e: Variant in raw.get("extras", []):
		var hit := typeof(e) == TYPE_DICTIONARY and str((e as Dictionary).get("path", "")) == level_path
		if hit:
			removed = true
		else:
			kept_extras.append(e)
	raw["extras"] = kept_extras
	if not removed:
		return ""  # 幂等：未登记 = 目标态，不写盘
	if not raw.has("variants"):
		raw["variants"] = {}
	return "" if _campaign_write_raw(raw, path) else "campaign.json 写入失败: " + path


## 写 campaign.json（.tmp + 原子替换，与关卡保存同纪律）
static func _campaign_write_raw(raw: Dictionary, path: String) -> bool:
	var text := JSON.stringify(raw, "  ")
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		f = FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return false
		f.store_string(text)
		f.close()
	return true


## 读某关的奖励角色 id（{"first_clear": [...], "repeat": [...]}，仅 character 类；
## 其余类型（item/currency 端口预留）不在此呈现，由设计者手改 campaign.json）
static func campaign_node_rewards(level_path: String, path := CAMPAIGN_PATH) -> Dictionary:
	var out := {"first_clear": [], "repeat": []}
	var raw := campaign_read_raw(path)
	if raw.is_empty():
		return out
	_campaign_upgrade_v1(raw)
	var nodes: Array = []
	for ch: Variant in raw.get("chapters", []):
		if typeof(ch) == TYPE_DICTIONARY:
			nodes += (ch as Dictionary).get("levels", [])
	nodes += raw.get("extras", [])
	for e: Variant in nodes:
		var d: Dictionary = e if typeof(e) == TYPE_DICTIONARY else {"path": str(e)}
		if str(d.get("path", "")) != level_path:
			continue
		var rw: Variant = d.get("rewards", {})
		if typeof(rw) != TYPE_DICTIONARY:
			continue
		for slot: String in ["first_clear", "repeat"]:
			for item: Variant in (rw as Dictionary).get(slot, []):
				if typeof(item) == TYPE_DICTIONARY and str((item as Dictionary).get("type", "")) == "character":
					var id := str((item as Dictionary).get("id", ""))
					if id != "" and not out[slot].has(id):
						out[slot].append(id)
	return out


## 写某关的奖励角色 id（直接写 campaign.json，不经关卡 dirty 流——奖励归战役文件所有）：
## character 类条目整体替换，非 character 条目（item/currency）保留不动；
## 两档清空 = 删 rewards 键（省键惯例）。返回 "" = 成功，否则错误信息
static func campaign_set_rewards(level_path: String, first_ids: Array, repeat_ids: Array, path := CAMPAIGN_PATH) -> String:
	var raw := campaign_read_raw(path)
	if raw.is_empty():
		return "campaign.json 缺失或损坏，请手工检查 " + path
	_campaign_upgrade_v1(raw)
	var found := false
	# 逐容器改写（chapters[].levels 与 extras 内的节点可能从字符串升级为字典）
	for ch: Variant in raw.get("chapters", []):
		if typeof(ch) != TYPE_DICTIONARY:
			continue
		var levels: Array = (ch as Dictionary).get("levels", [])
		for i: int in levels.size():
			levels[i] = _campaign_merge_node_rewards(levels[i], level_path, first_ids, repeat_ids, found)
			if typeof(levels[i]) == TYPE_DICTIONARY and str((levels[i] as Dictionary).get("path", "")) == level_path:
				found = true
	var extras: Array = raw.get("extras", [])
	for i: int in extras.size():
		extras[i] = _campaign_merge_node_rewards(extras[i], level_path, first_ids, repeat_ids, found)
		if typeof(extras[i]) == TYPE_DICTIONARY and str((extras[i] as Dictionary).get("path", "")) == level_path:
			found = true
	if not found:
		return "关卡未登记到战役，请先「登记到战役」"
	if not raw.has("variants"):
		raw["variants"] = {}
	return "" if _campaign_write_raw(raw, path) else "campaign.json 写入失败: " + path


## 单节点奖励合并：path 命中的节点，character 类条目替换为 ids（去重去空），非 character 保留；
## 两档全空 → 删 rewards 键；字符串节点命中时升级为字典。found 仅作类型参考，不短路
static func _campaign_merge_node_rewards(node: Variant, level_path: String,
		first_ids: Array, repeat_ids: Array, _found: bool) -> Variant:
	var d: Dictionary = node if typeof(node) == TYPE_DICTIONARY else {"path": str(node)}
	if str(d.get("path", "")) != level_path:
		return node
	var old: Variant = d.get("rewards", {})
	var old_rewards: Dictionary = old if typeof(old) == TYPE_DICTIONARY else {}
	var merged := {}
	for slot: String in ["first_clear", "repeat"]:
		var ids: Array = first_ids if slot == "first_clear" else repeat_ids
		var kept: Array = []
		for item: Variant in old_rewards.get(slot, []):
			if typeof(item) == TYPE_DICTIONARY and str((item as Dictionary).get("type", "")) != "character":
				kept.append(item)  # item/currency 等端口预留条目，编辑器不碰
		for rid: Variant in ids:
			var s := str(rid)
			if s != "" and not kept.has({"type": "character", "id": s}):
				kept.append({"type": "character", "id": s})
		if not kept.is_empty():
			merged[slot] = kept
	if merged.is_empty():
		d.erase("rewards")
	else:
		d["rewards"] = merged
	return d
# ---------------- 辎重配置（关卡层 supply 段；整段可缺省 = 无辎重系统，2026-11-29 编辑区批次） ----------------
# 读写语义对齐 deploy 段：段落盘 = JSON 有 supply 字典；数值/坐标读写时 int 归一（JSON 浮点陷阱 #26）；
# skills[].effects 等复杂结构原样透传（编辑器只改 id/name/cost，效果表手编 JSON 精修）。

const SUPPLY_SCALAR_KEYS := ["start", "cap", "turn_income", "deploy_cost", "point_per_turn"]


static func default_supply() -> Dictionary:
	## 在役基线（Battle0004/0005 拍板口径）：开局 5/上限 99/每轮 2/增援价 6；
	## 全局放开（每点配额接管）+ 每轮 1 技能 + 每点每回合 1 位；复阵 8/3 轮。
	return {"enabled": true, "start": 5, "cap": 99, "turn_income": 2, "deploy_cost": 6,
		"per_turn": {"reinforce": 0, "skill": 1}, "point_per_turn": 1,
		"deploy_points": [], "points": [], "reserve_roster": [],
		"respawn": {"enabled": true, "cooldown": 3, "cost": 8}, "skills": []}


func supply_enabled() -> bool:
	return typeof(doc.get("supply")) == TYPE_DICTIONARY


func set_supply_enabled(v: bool) -> void:
	if v == supply_enabled():
		return
	if v:
		doc["supply"] = default_supply()
	else:
		doc.erase("supply")


## supply 段 ensured 访问（调用方保证 supply_enabled 已成立）
func _supply() -> Dictionary:
	return doc["supply"]


func get_supply_scalar(key: String, fallback := 0) -> int:
	return maxi(0, int(_supply().get(key, fallback))) if supply_enabled() else fallback


func set_supply_scalar(key: String, v: int) -> void:
	if supply_enabled():
		_supply()[key] = maxi(0, v)


func get_supply_per_turn(key: String) -> int:
	if not supply_enabled():
		return 0
	var pt: Variant = _supply().get("per_turn", {})
	return maxi(0, int((pt as Dictionary).get(key, 0))) if typeof(pt) == TYPE_DICTIONARY else 0


func set_supply_per_turn(key: String, v: int) -> void:
	if not supply_enabled():
		return
	var pt: Dictionary = _supply().get("per_turn", {}) if typeof(_supply().get("per_turn", {})) == TYPE_DICTIONARY else {}
	pt[key] = maxi(0, v)
	_supply()["per_turn"] = pt


func get_supply_respawn_enabled() -> bool:
	if not supply_enabled():
		return false
	var rs: Variant = _supply().get("respawn", {})
	return bool((rs as Dictionary).get("enabled", false)) if typeof(rs) == TYPE_DICTIONARY else false


func set_supply_respawn_enabled(v: bool) -> void:
	if not supply_enabled():
		return
	var rs: Dictionary = _supply().get("respawn", {}) if typeof(_supply().get("respawn", {})) == TYPE_DICTIONARY else {}
	rs["enabled"] = v
	_supply()["respawn"] = rs


func get_supply_respawn_int(key: String) -> int:
	if not supply_enabled():
		return 0
	var rs: Variant = _supply().get("respawn", {})
	return maxi(0, int((rs as Dictionary).get(key, 0))) if typeof(rs) == TYPE_DICTIONARY else 0


func set_supply_respawn_int(key: String, v: int) -> void:
	if not supply_enabled():
		return
	var rs: Dictionary = _supply().get("respawn", {}) if typeof(_supply().get("respawn", {})) == TYPE_DICTIONARY else {}
	rs[key] = maxi(0, v)
	_supply()["respawn"] = rs


func get_supply_deploy_points() -> Array:
	return (_supply().get("deploy_points", []) as Array) if supply_enabled() else []


## 追加支援点（界内 + 去重）；返回是否已添加
func add_supply_deploy_point(cell: Vector2i) -> bool:
	if not supply_enabled() or not in_bounds(cell.x, cell.y):
		return false
	var pts := get_supply_deploy_points()
	for c: Variant in pts:
		if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2 				and int(c[0]) == cell.x and int(c[1]) == cell.y:
			return false
	pts.append([cell.x, cell.y])
	_supply()["deploy_points"] = pts
	return true


func remove_supply_deploy_point_at(i: int) -> void:
	var pts := get_supply_deploy_points()
	if i >= 0 and i < pts.size():
		pts.remove_at(i)


## 移动支援点到新格（界内 + 与既有支援点去重，不含自身；跨类型重叠不拦，同 add 口径）
## 2026-11-29 辎重画布批次：📍拾格/画布点选的写出口
func move_supply_deploy_point(i: int, cell: Vector2i) -> bool:
	if not supply_enabled() or not in_bounds(cell.x, cell.y):
		return false
	var pts := get_supply_deploy_points()
	if i < 0 or i >= pts.size():
		return false
	for j: int in pts.size():
		if j == i:
			continue
		var c: Variant = pts[j]
		if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2 \
				and int(c[0]) == cell.x and int(c[1]) == cell.y:
			return false
	pts[i] = [cell.x, cell.y]
	_supply()["deploy_points"] = pts
	return true


## 占领点条目（活引用：条目字典可直接改 x/y/income/once_bonus，改完由编辑区写回）
func get_supply_points() -> Array:
	return (_supply().get("points", []) as Array) if supply_enabled() else []


## 新建占领点（缺省 产出 2 / 首占 3，与在役基线同）；返回新条目（失败 = null）
func add_supply_point(cell: Vector2i) -> Variant:
	if not supply_enabled() or not in_bounds(cell.x, cell.y):
		return null
	for p: Variant in get_supply_points():
		if typeof(p) == TYPE_DICTIONARY and int((p as Dictionary).get("x", -1)) == cell.x 				and int((p as Dictionary).get("y", -1)) == cell.y:
			return null
	var entry := {"x": cell.x, "y": cell.y, "income": 2, "once_bonus": 3}
	var pts := get_supply_points()
	pts.append(entry)
	_supply()["points"] = pts
	return entry


func remove_supply_point_at(i: int) -> void:
	var pts := get_supply_points()
	if i >= 0 and i < pts.size():
		pts.remove_at(i)


## 移动占领点到新格（界内 + 与既有占领点去重，不含自身）
## 2026-11-29 辎重画布批次：📍拾格/画布点选的写出口
func move_supply_point(i: int, cell: Vector2i) -> bool:
	if not supply_enabled() or not in_bounds(cell.x, cell.y):
		return false
	var pts := get_supply_points()
	if i < 0 or i >= pts.size() or typeof(pts[i]) != TYPE_DICTIONARY:
		return false
	for j: int in pts.size():
		if j == i:
			continue
		var p: Variant = pts[j]
		if typeof(p) == TYPE_DICTIONARY and int((p as Dictionary).get("x", -1)) == cell.x \
				and int((p as Dictionary).get("y", -1)) == cell.y:
			return false
	(pts[i] as Dictionary)["x"] = cell.x
	(pts[i] as Dictionary)["y"] = cell.y
	_supply()["points"] = pts
	return true


func set_supply_point_int(i: int, key: String, v: int) -> void:
	var pts := get_supply_points()
	if i >= 0 and i < pts.size() and typeof(pts[i]) == TYPE_DICTIONARY:
		(pts[i] as Dictionary)[key] = maxi(0, v)


## 全局技能（活引用条目；编辑区改 id/name/cost，effects 结构原样保留）
func get_supply_skills() -> Array:
	return (_supply().get("skills", []) as Array) if supply_enabled() else []


func add_supply_skill(tpl: Dictionary) -> void:
	if not supply_enabled():
		return
	var arr := get_supply_skills()
	arr.append(tpl.duplicate(true))
	_supply()["skills"] = arr


func remove_supply_skill_at(i: int) -> void:
	var arr := get_supply_skills()
	if i >= 0 and i < arr.size():
		arr.remove_at(i)


func set_supply_skill_field(i: int, key: String, v: Variant) -> void:
	var arr := get_supply_skills()
	if i < 0 or i >= arr.size() or typeof(arr[i]) != TYPE_DICTIONARY:
		return
	if key == "cost":
		(arr[i] as Dictionary)[key] = maxi(0, int(v))
	else:
		(arr[i] as Dictionary)[key] = str(v)


## 读入归一：supply 非字典丢弃；标量/坐标 int 归一、非法条目剔除、坐标去重；
## 未知键原样保留（与运行时 SupplySystem.setup 同宽容度，不剥 skills[].effects）。
func _normalize_supply() -> void:
	if typeof(doc.get("supply")) != TYPE_DICTIONARY:
		doc.erase("supply")
		return
	var sup: Dictionary = doc["supply"]
	for k: String in SUPPLY_SCALAR_KEYS:
		if sup.has(k):
			sup[k] = maxi(0, int(sup[k]))
	var pt: Variant = sup.get("per_turn", {})
	if typeof(pt) == TYPE_DICTIONARY:
		var p2 := {}
		for k2: String in ["reinforce", "skill"]:
			if (pt as Dictionary).has(k2):
				p2[k2] = maxi(0, int((pt as Dictionary)[k2]))
		sup["per_turn"] = p2
	else:
		sup["per_turn"] = {}
	var rs: Variant = sup.get("respawn", {})
	if typeof(rs) == TYPE_DICTIONARY:
		sup["respawn"] = {"enabled": bool((rs as Dictionary).get("enabled", false)),
			"cooldown": maxi(0, int((rs as Dictionary).get("cooldown", 0))),
			"cost": maxi(0, int((rs as Dictionary).get("cost", 0)))}
	else:
		sup["respawn"] = {"enabled": false, "cooldown": 0, "cost": 0}
	var seen := {}
	var dp: Array = []
	for c: Variant in sup.get("deploy_points", []):
		if typeof(c) == TYPE_ARRAY and (c as Array).size() >= 2:
			var cell := [int(c[0]), int(c[1])]
			var ckey := "%d,%d" % [cell[0], cell[1]]
			if not seen.has(ckey):
				seen[ckey] = true
				dp.append(cell)
	sup["deploy_points"] = dp
	var pts2: Array = []
	for p: Variant in sup.get("points", []):
		if typeof(p) == TYPE_DICTIONARY:
			var d2: Dictionary = p
			if int(d2.get("x", -1)) < 0 or int(d2.get("y", -1)) < 0:
				continue
			d2["x"] = int(d2["x"])
			d2["y"] = int(d2["y"])
			d2["income"] = maxi(0, int(d2.get("income", 0)))
			d2["once_bonus"] = maxi(0, int(d2.get("once_bonus", 0)))
			pts2.append(d2)
	sup["points"] = pts2
	doc["supply"] = sup
