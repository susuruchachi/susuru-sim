shader_type spatial;
// 音速の近くの雲の円錐と、衝撃波の輪。膜を斜めに見る所ほど濃い
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled, diffuse_lambert_wrap, shadows_disabled;

uniform float amount = 0.0;

void fragment() {
	float edge = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	float along = sin(clamp(UV.y, 0.0, 1.0) * 3.1416);
	ALBEDO = vec3(0.97);
	ROUGHNESS = 1.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz + vec3(0.0, 0.0, 0.5));
	ALPHA = clamp(amount * along * (0.45 + 0.9 * edge), 0.0, 0.9);
}
