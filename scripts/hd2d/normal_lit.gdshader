shader_type canvas_item;
// HD2D 法线光照。Godot 4.x 的 CanvasItemMaterial 无 normal_texture，
// 必须 shader 采样法线图覆盖 NORMAL 才能被 Light2D 照亮。
// 源法线图由 tools/gen_normal_maps.gd 从亮度生成（切线空间）。
// 光照作用范围由 HD2DService 的 light_mask=2 限定；未挂本 shader 的层（单位/UI）
// 保持 light_mask=1，不受方向光影响——真实战场实测确认隔离有效。

uniform sampler2D normal_map : hint_normal, filter_nearest;
uniform float strength : hint_range(0.0, 2.0) = 1.0;

void fragment() {
	vec4 src = texture(TEXTURE, UV);
	if (src.a < 0.001) {
		discard;
	}
	vec3 n = texture(normal_map, UV).rgb * 2.0 - 1.0;
	n.xy *= strength;
	NORMAL = normalize(n);
	// 不写 COLOR：fragment 入口的 COLOR 已由引擎算好 = 纹理采样 × modulate（顶点色）。
	// 旧版 `COLOR = src` 用纯纹理覆盖，吞掉 modulate → 单位置灰/受击白闪/施法蓄光/阵亡淡出全失效。
	// 也不要 `COLOR *= src`（会把纹理乘两次变暗，实测 0.5→0.25）。只改 NORMAL，颜色原样透传。
}
