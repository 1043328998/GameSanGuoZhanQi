class_name AtmosphereLayer
extends CanvasLayer
## HD2D M4 后处理层：全屏色调分级 + 暗角 + 克制辉光。
## 放在 layer=0（战场层），HUD(1)/POPUP(2)/ACTION(3) 在更高层不受影响。
## 由 HD2DService 管理生命周期；Web 分级由 HD2DConfig.postprocess_enabled() 决定。
## 关闭时 ColorRect.visible=false → 画面与无后处理逐像素一致（回退纪律）。

var _rect: ColorRect = null
var _mat: ShaderMaterial = null
var _shader: Shader = preload("res://scripts/hd2d/atmosphere.gdshader")
var _config: HD2DConfig = null


func setup(cfg: HD2DConfig) -> void:
	_config = cfg
	layer = 0
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.z_index = 100  # 战场层内最高，确保采样时战场已绘制完
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	_rect.material = _mat
	add_child(_rect)
	apply_config()


func apply_config() -> void:
	if _config == null or _rect == null:
		return
	var on: bool = _config.postprocess_enabled()
	_rect.visible = on
	if not on:
		return
	_mat.set_shader_parameter("enabled", true)
	_mat.set_shader_parameter("tint_color", _config.pp_tint_color)
	_mat.set_shader_parameter("tint_amount", _config.pp_tint_amount)
	_mat.set_shader_parameter("vignette_amount", _config.pp_vignette_amount)
	_mat.set_shader_parameter("vignette_radius", _config.pp_vignette_radius)


func is_active() -> bool:
	return _rect != null and _rect.visible
