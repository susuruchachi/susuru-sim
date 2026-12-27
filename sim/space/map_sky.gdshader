shader_type spatial;
// 星図の背景: うっすらとした天の川
render_mode unshaded, cull_front, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D map : filter_linear, repeat_enable;
uniform mat3 back;                 // 星図の座標 → J2000
varying vec3 d;
void vertex() { d = back * VERTEX; }
void fragment() {
	vec3 n = normalize(d);
	float m = textureLod(map, vec2(atan(n.y, n.x) / 6.2831853, 0.5 - asin(clamp(n.z, -1.0, 1.0)) / 3.14159265), 0.0).r;
	float k = 1.0;
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
	k = 0.4;     // Vulkan / Metal では同じ値が明るく出る
#endif
	ALBEDO = k * (vec3(0.0012, 0.003, 0.007) + vec3(0.05, 0.075, 0.14) * m * m);
}
