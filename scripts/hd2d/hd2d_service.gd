class_name HD2DService
extends Node
## HD2D 统一装配器：给一张 Sprite2D 挂法线光照材质，不碰任何游戏规则。
## 由 main.gd 在 _ready() 实例化（与 text_db/icon_db 同位置），全场共享一盏方向光。
## 回退链：关光照 / 关层 / 缺法线图 → 原样返回，Sprite 材质不变，永不破图。
## 依据：《HD2D底层设计.md》§3。

## 光照作用通道：光源只照 light_mask=LD_MASK 的 CanvasItem，避免默认全场照亮
## （POC 只有一张底图没暴露，真实场景单位/HP条/UI 全被照亮过曝——M1 实测修复）
const LD_MASK := 2

var config: HD2DConfig = null
var _light: DirectionalLight2D = null
var _shader: Shader = null
var _atmosphere: AtmosphereLayer = null


func _ready() -> void:
	config = HD2DConfig.new()
	config.load_config()
	_shader = preload("res://scripts/hd2d/normal_lit.gdshader")
	if config.enabled:
		_setup_light()
		_setup_atmosphere()


func _setup_atmosphere() -> void:
	_atmosphere = AtmosphereLayer.new()
	add_child(_atmosphere)
	_atmosphere.setup(config)


func _setup_light() -> void:
	_light = DirectionalLight2D.new()
	_light.name = "HD2D_DirectionalLight"
	_light.rotation_degrees = config.light_direction_degrees
	_light.color = config.light_color
	_light.energy = config.energy()
	_light.shadow_enabled = config.shadow_enabled()   # M1 恒关；M4 接遮挡体后再开 PC
	_light.light_mask = LD_MASK                       # 只照挂了 shader 的层，单位/UI 不受影响
	add_child(_light)


## 给画布项挂光照。target = Sprite2D / AnimatedSprite2D（二者是兄弟类，同为 CanvasItem），
## src_path = 源图 res:// 路径，category ∈ maps/tiles/characters。
## 幂等：已是本 shader 的材质则只换 normal_map 参数（单位切动画条带时零分配）。
## 不新建材质以外任何东西；重复调用会覆盖旧材质（换关重建底图时安全）。
func apply(target: CanvasItem, src_path: String, category: String) -> void:
	if target == null or config == null:
		return
	if not config.enabled or not config.layer_enabled(category):
		return
	var normal_path: String = NormalMap.path_for(src_path)
	if normal_path.is_empty() or not AssetProbe.asset_exists(normal_path):
		return
	var ntex: Texture2D = load(normal_path) as Texture2D
	if ntex == null:
		return
	var mat := target.material as ShaderMaterial
	if mat == null or mat.shader != _shader:
		mat = ShaderMaterial.new()
		mat.shader = _shader
		target.material = mat
	mat.set_shader_parameter("normal_map", ntex)
	mat.set_shader_parameter("strength", config.strength_for(category))
	target.light_mask = LD_MASK   # 进入光源作用通道；不挂 shader 的层保持默认 mask=1 不被照


## 当前是否真正启用（供截图工具/调试查询）
func is_active() -> bool:
	return config != null and config.enabled and _light != null


func get_light() -> DirectionalLight2D:
	return _light


## 后处理层是否启用（供截图工具/调试查询）
func is_postprocess_active() -> bool:
	return _atmosphere != null and _atmosphere.is_active()
