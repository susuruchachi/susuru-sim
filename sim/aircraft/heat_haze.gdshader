shader_type spatial;
// ジェットの噴流の陽炎: 後ろの景色をゆらす
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;

uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_linear;
uniform float power = 0.0;

void fragment() {
	float face = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float a = smoothstep(0.1, 0.7, face) * (1.0 - UV.y) * power;
	float t = TIME * 9.0;
	vec2 w = vec2(sin(UV.y * 60.0 - t * 2.0 + UV.x * 25.0), sin(UV.y * 43.0 - t * 1.6 + UV.x * 40.0));
	float near = clamp(12.0 / max(-VERTEX.z, 1.0), 0.05, 1.0);
	ALBEDO = textureLod(screen, SCREEN_UV + w * 0.006 * a * near, 0.0).rgb;
	ALPHA = clamp(a * 2.0, 0.0, 1.0);
}
