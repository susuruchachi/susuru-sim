shader_type spatial;
// 重力場機関の炎・輪・螺旋 (前の宇宙船シム 27-engine-plumes.js の見た目)。UV.y = 根元 0 → 先端 1
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 a_col : source_color = vec3(1.0);
uniform vec3 b_col : source_color = vec3(0.72, 0.85, 1.0);
uniform vec3 c_col : source_color = vec3(0.5, 0.69, 1.0);
uniform float power = 1.0;
uniform float fade = 0.63;
uniform float edge = 1.0;
uniform float t = 0.0;

void fragment() {
	float s = clamp(UV.y, 0.0, 1.0);
	vec3 col = s < 0.35 ? mix(a_col, b_col, s / 0.35) : mix(b_col, c_col, (s - 0.35) / 0.65);
	float along = pow(1.0 - s, fade);
	float face = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), edge);
	float flick = 0.94 + 0.06 * (0.5 + 0.5 * sin(t * 37.0 + s * 23.0) * sin(t * 23.0 + UV.x * 40.0));
	ALBEDO = col * along * face * flick * power * 1.3;
}
