shader_type canvas_item;
// HD2D M4 氛围罩色层：标准 alpha 混合（不用 SCREEN_TEXTURE / blend_mul，避开 HDR 泛白坑）。
// 输出暖褐色 + 随半径变化的 alpha：中心弱罩色，边缘压暗（暗角）。
// 只作用战场层：HUD(1)/POPUP(2)/ACTION(3) 在更高 CanvasLayer 不受影响。
// Web 分级：由 HD2DConfig.postprocess_enabled() 决定是否创建本层（默认 Web 禁）。

uniform bool enabled = true;
uniform vec3 tint_color : source_color = vec3(0.42, 0.30, 0.16);  // 暖褐色（要叠加的颜色）
uniform float tint_amount : hint_range(0.0, 1.0) = 0.10;          // 中心基础罩色强度（克制）
uniform float vignette_amount : hint_range(0.0, 1.0) = 0.35;      // 边缘额外压暗
uniform float vignette_radius : hint_range(0.1, 2.0) = 1.0;       // 暗角作用范围

void fragment() {
	vec2 centered = UV * 2.0 - 1.0;
	centered.x *= 1.7778;  // 16:9 补偿，让暗角近似圆形
	float r = length(centered) / (vignette_radius * 2.0);
	float edge = smoothstep(0.25, 1.0, r);
	float a = clamp(tint_amount + vignette_amount * edge, 0.0, 1.0);
	if (!enabled) {
		a = 0.0;
	}
	COLOR = vec4(tint_color, a);
}
