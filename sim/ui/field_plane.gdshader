shader_type spatial;
// 密度境界面 (艦が浮かぶ見えない水面) の設定用の表示: 薄い水色の面と格子。船体が面を横切る所は、奥行きで水線のように見える
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float cell = 10.0;
uniform float strong = 1.0;
varying vec3 p;

void vertex() {
	p = VERTEX;
}

void fragment() {
	vec2 g = p.xz / cell;
	vec2 w = max(fwidth(g), vec2(1e-5));
	vec2 l = clamp(1.5 - abs(fract(g - 0.5) - 0.5) / w, 0.0, 1.0) * clamp(0.35 / w, 0.0, 1.0);
	ALBEDO = vec3(0.35, 0.8, 1.0);
	ALPHA = mix(0.24, 0.6, max(l.x, l.y)) * strong;
}
