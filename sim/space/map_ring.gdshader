shader_type spatial;
// 星図の土星の環 (長さは惑星の半径 = 1)
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D map : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 r = vec2(1.2, 2.3);
varying vec2 at;
void vertex() { at = VERTEX.xy; }
void fragment() {
	float d = length(at);
	if (d < r.x || d > r.y) discard;
	vec4 t = textureLod(map, vec2((d - r.x) / (r.y - r.x), 0.5), 0.0);
	ALBEDO = t.rgb;
	ALPHA = t.a;
}
