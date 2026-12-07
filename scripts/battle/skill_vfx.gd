class_name SkillVfx
extends RefCounted
## 战斗特效接入层（2026-12-05 资产化版）：技能/普攻/战斗反馈特效的统一播放口。
## 映射表：data/skill_vfx.json（技能名 → 特效 id / 缩放 / 前导时间 / 挂载与翻转口径）。
##
## 播放路径（三级回退，全自动按可用性选择）：
##   1. 烘焙资产：assets/vfx/<key>.png|json（VfxBakedPlayer，AnimatedSprite 栈，零仿真零预热）
##   2. 自绘特效：custom="pixel_number"（PixelDamageNumber，伤害数字，纯代码无外部依赖）
##   3. 插件回退：addons/pixelfx PixelFx2D（开发期校准用；烘焙资产缺失时兜底）
## 纪律：本层 fire-and-forget，不阻塞战斗协程；插件被移除时烘焙/自绘路径照常工作。
##
## 触敌时刻口径：演出类读 PixelFxAct2D.timing 的 hits[0].t；非演出类帧带目检（tools/probe_vfx_batch.gd）。
## 资产再生成：tools/bake_vfx_sheets.gd（改特效/参数后重跑）。

const CONFIG_PATH := "res://data/skill_vfx.json"
const FX_NODE_PATH := "res://addons/pixelfx/nodes/pixel_fx_2d.gd"
const BAKED_DIR := "res://assets/vfx"

## 空 actor（隐藏库自带站位小人）：mask 零尺寸 + 空像素，shapeOf/recolor 均安全空转。
## 用于 heal/curse 这类把小人画进特效本体的演出（我方单位站位由游戏自己渲染）
const EMPTY_ACTOR := {
	"mask": {"id": "empty", "w": 0, "h": 0, "data": []},
	"pixels": [],
	"x": 0, "y": 0, "k": 1, "w": 0, "h": 0, "head": [0, 0], "chest": [0, 0],
}

static var _config: Dictionary = {}
static var _loaded := false
static var _baked_meta_cache: Dictionary = {}


static func _cfg() -> Dictionary:
	if not _loaded:
		_loaded = true
		if FileAccess.file_exists(CONFIG_PATH):
			_config = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH)) as Dictionary
			if _config == null:
				_config = {}
	return _config


static func entry(key: String) -> Dictionary:
	var e: Dictionary = _cfg().get(key, {})
	return e


## 插件节点脚本；插件不在工程时返回 null（插件回退路径静默跳过）
static func _fx_script() -> Script:
	return load(FX_NODE_PATH) as Script


# ---- 烘焙资产（assets/vfx/<key>.png|json，tools/bake_vfx_sheets.gd 生成）----

## 惰性加载烘焙资产元数据：图集 → SpriteFrames（color 必带，light 可选）。无资产返回空字典。
static func _baked_meta(key: String) -> Dictionary:
	if _baked_meta_cache.has(key):
		return _baked_meta_cache[key]
	var meta: Dictionary = {}
	var jp := "%s/%s.json" % [BAKED_DIR, key]
	var pp := "%s/%s.png" % [BAKED_DIR, key]
	# json 为非导入资源（原样入包，FileAccess 可探）；png 为导入资源，存在性经 AssetProbe 分流
	if FileAccess.file_exists(jp) and AssetProbe.asset_exists(pp):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(jp))
		# 经导入系统加载（导出包内 res:// 无法被 OS 级文件读取，Image.load_from_file 在导出版会失败）
		var src_tex := load(pp) as Texture2D
		var img: Image = src_tex.get_image() if src_tex != null else null
		if parsed is Dictionary and img != null:
			meta = parsed as Dictionary
			var tex := ImageTexture.create_from_image(img)
			var n: int = int(meta["frames"])
			var fw0: int = int(meta["w"])
			var fh0: int = int(meta["h"])
			var fps0 := float(meta["fps"])
			var cols := int(ceil(sqrt(n)))
			var rows := int(ceil(n / float(cols)))
			meta["origin"] = Vector2(float(meta["origin"][0]), float(meta["origin"][1]))
			meta["frames"] = _frames_from_atlas(tex, n, fw0, fh0, fps0, 0)
			if bool(meta.get("light", false)):
				meta["light_frames"] = _frames_from_atlas(tex, n, fw0, fh0, fps0, rows * (fh0 + 1) + 1)
	_baked_meta_cache[key] = meta
	return meta


## 图集 → SpriteFrames：网格排布与 tools/bake_vfx_sheets.gd._build_atlas 严格同构
static func _frames_from_atlas(tex: Texture2D, n: int, fw: int, fh: int, fps: float, y_base: int) -> SpriteFrames:
	var cols := int(ceil(sqrt(n)))
	var sf := SpriteFrames.new()  # 自带 "default" 动画，直接复用
	sf.set_animation_speed("default", fps)
	sf.set_animation_loop("default", false)  # one-shot：播完发 animation_finished 自毁
	for k in n:
		var at := AtlasTexture.new()
		at.atlas = tex
		at.region = Rect2(1 + (k % cols) * (fw + 1), y_base + 1 + int(k / cols) * (fh + 1), fw, fh)
		sf.add_frame("default", at)
	return sf


static func _has_baked(key: String) -> bool:
	return AssetProbe.asset_exists("%s/%s.png" % [BAKED_DIR, key])


## 在 parent 的 world_pos 处生成特效实例（按可用性三级回退），返回节点（失败 null）。
## extra_opts 在入树前并入 effect options（如 damage-number 的 text），避免入树后改 options 触发重载。
static func _spawn(parent: Node2D, entry: Dictionary, world_pos: Vector2, extra_opts := {}, key := "") -> Node2D:
	if entry.is_empty() or parent == null:
		return null
	if String(entry.get("custom", "")) == "pixel_number":
		return _spawn_pixel_number(parent, entry, world_pos, String(extra_opts.get("text", "-0")))
	if key != "" and _baked_meta(key) != {}:
		return _spawn_baked(parent, entry, key, world_pos)
	return _spawn_plugin(parent, entry, world_pos, extra_opts)


## 烘焙资产路径：VfxBakedPlayer 播放图集帧（定位/镜像/加速/层深与插件路径同公式）
static func _spawn_baked(parent: Node2D, entry: Dictionary, key: String, world_pos: Vector2) -> Node2D:
	var player := VfxBakedPlayer.new()
	_apply_transform(player, entry, parent, world_pos)
	player.setup(_baked_meta(key))
	return player


## 自绘像素伤害数字（完全脱离插件）
static func _spawn_pixel_number(parent: Node2D, entry: Dictionary, world_pos: Vector2, text: String) -> Node2D:
	var node := PixelDamageNumber.new()
	node.setup(text)
	_apply_transform(node, entry, parent, world_pos)
	return node


## 插件回退路径（开发期校准/资产缺失兜底；插件不在时静默跳过）
static func _spawn_plugin(parent: Node2D, entry: Dictionary, world_pos: Vector2, extra_opts := {}) -> Node2D:
	var node_script := _fx_script()
	if node_script == null:
		return null
	var fx: Node2D = node_script.new()
	fx.effect = String(entry.get("effect", ""))
	fx.free_when_done = true
	var opts: Dictionary = _entry_opts(entry, extra_opts)
	if String(entry.get("mode", "")) == "live":
		fx.set("mode", 1)  # PixelFx2D.Mode.LIVE
	if not opts.is_empty():
		fx.set("options", opts)
	_apply_transform(fx, entry, parent, world_pos)
	fx.speed_scale = float(entry.get("speed_scale", 1.0))
	return fx


## 定位/缩放/层深统一公式（三路径共用）：
## node.position = world + offset×scale（镜像时 offset 随 scale.x 变号，与插件 flip 同语义）
static func _apply_transform(node: Node2D, entry: Dictionary, parent: Node2D, world_pos: Vector2) -> void:
	var s := float(entry.get("scale", 1.0))
	node.scale = Vector2(s, s)
	node.z_index = int(entry.get("z_index", 0))
	parent.add_child(node)
	node.position = parent.to_local(world_pos)
	var off: Variant = entry.get("offset", null)
	if off is Array and off.size() >= 2:
		node.position += Vector2(float(off[0]), float(off[1])) * node.scale.x


## 地面锚定（entry.anchor == "feet"）：特效帧 origin 设计在帧底（触地点），落点用单位脚点
## 而非格中心——只影响显式声明的条目，其余条目走 fallback 原路径（行为零变化）
static func _feet_pos(entry: Dictionary, unit: Unit, fallback: Vector2) -> Vector2:
	if String(entry.get("anchor", "")) == "feet" and is_instance_valid(unit):
		return unit.ground_point()
	return fallback


## 镜像翻转（性能裁定）：不用插件 flip 选项（生成第二份烘焙变体），改为 scale.x 取负——
## 以特效原点（站位列）为轴镜像，锚点世界位置不变、visuals 等价更贴站位；烘焙资产单变体。
static func _set_mirror(node: Node2D, mirrored: bool) -> void:
	node.scale.x = -absf(node.scale.x) if mirrored else absf(node.scale.x)


## 翻转口径：toward=锚点在施法者左侧时翻；facing=施法者面向朝左时翻；attacker_side=攻击者在右侧时翻
static func _resolve_flip(mode: String, caster: Unit, anchor_pos: Vector2, attacker: Unit) -> bool:
	match mode:
		"toward":
			return (anchor_pos - caster.position).x < -1.0
		"facing":
			return caster.facing == Unit.Facing.LEFT
		"attacker_side":
			return attacker != null and is_instance_valid(attacker) and attacker.position.x > anchor_pos.x
	return false


## 映射表条目的 effect options 构建（插件回退路径用；与烘焙产物口径一致）
static func _entry_opts(entry: Dictionary, extra_opts := {}) -> Dictionary:
	var opts: Dictionary = {}
	var extra: Variant = entry.get("options", {})
	if extra is Dictionary:
		opts = (extra as Dictionary).duplicate()
	for k: String in extra_opts:
		opts[k] = extra_opts[k]
	if bool(entry.get("hide_actor", false)):
		opts["actor"] = EMPTY_ACTOR
	return opts


## 普攻特效：攻击方 play_action("attack") 的同一刻调用，特效触敌帧对齐 strike() 结算瞬间。
## impact = 攻击方命中帧时间（unit.action_impact_time("attack")）；lead = 特效时间轴上的触敌时刻。
## 策士（tactician）等 exclude_classes 职业不出剑光，改播映射表 attack_tactician（法弹）；
## 等待期单位失效静默退出。sync 条目（长前导特效）动态加速把触敌时刻压进命中帧窗口。
static func schedule_attack_fx(attacker: Unit, victim: Unit, impact: float) -> void:
	var key := "attack_basic"
	var entry: Dictionary = _cfg().get(key, {})
	if String(attacker.class_id) in Array(entry.get("exclude_classes", [])):
		key = "attack_tactician"  # 策士普攻补位（其他被排除职业无特效）
		entry = _cfg().get(key, {})
	if entry.is_empty():
		return
	if _needs_tree(attacker) == null:
		return
	var lead := float(entry.get("lead", 0.06))
	var delay := maxi(impact - lead, 0.0)
	var speed := float(entry.get("speed_scale", 1.0))
	if bool(entry.get("sync", false)) and impact > 0.05:
		# sync：特效起手即播，按 lead/impact 倍率加速（钳 speed_range），触敌帧仍对齐命中帧
		var sr: Variant = entry.get("speed_range", [1.0, 2.2])
		speed = clampf(lead / impact, float(sr[0]), float(sr[1]))
		delay = maxi(impact - lead / speed, 0.0)
	await attacker.get_tree().create_timer(delay).timeout
	if not (is_instance_valid(attacker) and is_instance_valid(victim)):
		return
	var fx := _spawn(victim, entry, _feet_pos(entry, victim, victim.position), {}, key)
	if fx == null:
		return
	fx.speed_scale = speed
	# 特效按"从左向右"绘制：攻击方向朝左时镜像；纯纵向攻击不翻
	var dir := victim.position - attacker.position
	if absf(dir.x) > 1.0:
		_set_mirror(fx, dir.x < 0)


## 主动技特效（main._cast_skill 播 cast 的同刻由 executor.execute 调用）：
## 特效触敌帧对齐技能命中帧（与 _await_release_timing → strike() 同拍）。
## parent = 世界挂载层（锚点单位或 main）；anchor_pos = 锚点世界坐标（目标站位 / 面积中心 / 施法者）；
## impact = caster.action_impact_time("cast")。instant 条目（heal/swap 即时效果）起手即播不等待。
## attach="both"（移形换位）在施法者与锚点各播一份。fire-and-forget，等待期单位失效静默退出。
static func schedule_skill_fx(caster: Unit, skill_id: String, parent: Node2D, anchor_pos: Vector2, impact: float) -> void:
	var entry: Dictionary = _cfg().get(skill_id, {})
	if entry.is_empty() or parent == null:
		return
	var tree := _needs_tree(caster)
	if tree == null:
		return
	var flip := _resolve_flip(String(entry.get("flip", "")), caster, anchor_pos, null)
	var attach := String(entry.get("attach", ""))
	# 锚点单位：attach=caster 用施法者，attach=target 时 parent 即目标单位；aoe_center 无单位
	var anchor_unit: Unit = caster if attach == "caster" and is_instance_valid(caster) else (parent if attach == "target" and parent is Unit else null)
	if bool(entry.get("instant", false)):
		_spawn(parent, entry, _feet_pos(entry, anchor_unit, anchor_pos), {}, skill_id)
		if attach == "both" and is_instance_valid(caster):
			_spawn(parent, entry, _feet_pos(entry, caster, caster.position), {}, skill_id)
		return
	var lead := float(entry.get("lead", 0.05))
	var delay := maxi(impact - lead, 0.0)
	var speed := float(entry.get("speed_scale", 1.0))
	if bool(entry.get("sync", false)) and impact > 0.05:
		var sr: Variant = entry.get("speed_range", [1.0, 2.2])
		speed = clampf(lead / impact, float(sr[0]), float(sr[1]))
		delay = maxi(impact - lead / speed, 0.0)
	await tree.create_timer(delay).timeout
	if not is_instance_valid(caster):
		return
	var fx := _spawn(parent, entry, _feet_pos(entry, anchor_unit, anchor_pos), {}, skill_id)
	if fx != null:
		fx.speed_scale = speed
		_set_mirror(fx, flip)


## 击杀特效：strike() is_kill 同帧即点即播（crit-hit 首帧即爆裂），与白闪定格/顿帧同拍
static func play_kill_fx(parent: Node2D, victim: Unit) -> void:
	if not is_instance_valid(victim):
		return
	var e: Dictionary = entry("kill")
	_spawn(parent, e, _feet_pos(e, victim, victim.position), {}, "kill")


## 受击特效：strike() 每次命中即点即播（hit-spark 0.5s 短火花），尾迹甩向攻击者一侧
static func play_hit_fx(parent: Node2D, attacker: Unit, victim: Unit) -> void:
	if not is_instance_valid(victim):
		return
	var e: Dictionary = entry("hit")
	var fx := _spawn(parent, e, _feet_pos(e, victim, victim.position), {}, "hit")
	if fx != null:
		_set_mirror(fx, _resolve_flip(String(e.get("flip", "")), attacker, victim.position, attacker))


## 伤害数字（替换 Label 飘字）：自绘像素数字（PixelDamageNumber），text=实际伤害
## （像素字体含 0-9 与 -+，任意数值可拼）。offset_right = 反击位（与原反击飘字同侧错开）
static func spawn_damage_number(parent: Node2D, world_pos: Vector2, text: String, offset_right := false) -> void:
	var fx := _spawn(parent, entry("damage_number"), world_pos, {"text": text}, "damage_number")
	if fx != null and offset_right:
		fx.position += Vector2(18, 0)


static func _needs_tree(u: Unit) -> SceneTree:
	if u == null or not is_instance_valid(u):
		return null
	return u.get_tree()


# ---- 烘焙预热（仅插件回退路径需要；资产齐全时无任务）----
# 插件 BAKED 首播要全帧仿真烘焙（实测约 31s CPU），战斗中首播 = 爆卡。
# 预热 = 用隐藏节点把"无烘焙资产"的映射条目悄悄播一遍填静态缓存（跨战斗持久）。
# 全量烘焙资产（assets/vfx）就位后本阶段自动空转。

static var _warm_running := false


static func warm_cache() -> void:
	if _warm_running:
		return
	var node_script := _fx_script()
	var tree := Engine.get_main_loop() as SceneTree
	if node_script == null or tree == null or tree.root == null:
		return
	_warm_running = true
	var jobs := _collect_warm_jobs()
	while not jobs.is_empty():
		var job: Array = jobs.pop_front()
		var fx: Node2D = node_script.new()
		fx.effect = String(job[0])
		var opts: Dictionary = job[1]
		if not opts.is_empty():
			fx.set("options", opts)
		fx.visible = false  # 隐藏播放：烘焙摊到逐帧推进，不卡界面
		tree.root.add_child(fx)
		await tree.process_frame  # 等 _ready 起播
		while is_instance_valid(fx) and bool(fx.call("is_playing")):
			await tree.process_frame
		if is_instance_valid(fx):
			fx.queue_free()
	_warm_running = false


## 预热任务表：仅"无烘焙资产"的条目（有资产=零成本播放，无需预热），去重后按频率序
const _WARM_ORDER := [
	"hit", "kill", "attack_basic", "attack_tactician",
	"pierce", "breakthrough_dash", "charged_shot",
	"supply_pack", "emergency_supply", "horse_cleave",
	"sinister_scheme", "xian_deng", "displacement", "huge_wave",
	"arrow_rain", "fire_plan",
]


static func _collect_warm_jobs() -> Array:
	var by_key := {}
	for key: String in _WARM_ORDER:
		if _cfg().has(key):
			by_key[key] = _cfg()[key]
	for key: String in _cfg():
		if not by_key.has(key):
			by_key[key] = _cfg()[key]
	var jobs: Array = []
	var seen := {}
	for key: String in by_key:
		var e: Dictionary = by_key[key]
		if String(e.get("mode", "")) == "live" or String(e.get("custom", "")) != "":
			continue  # LIVE/自绘无烘焙
		if _has_baked(key):
			continue  # 烘焙资产就位：播放零仿真，无需预热
		var id := String(e.get("effect", ""))
		var opts := _entry_opts(e)
		var sig := "%s|%s" % [id, JSON.stringify(opts)]
		if seen.has(sig):
			continue
		seen[sig] = true
		jobs.append([id, opts])
	return jobs
