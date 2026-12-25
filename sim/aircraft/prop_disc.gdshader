shader_type spatial;
// 速く回るプロペラの、薄く見える円
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform float amount = 0.0;

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float r = length(q);
	if (r > 1.0 || amount < 0.01) {
		discard;
	}
	ALBEDO = mix(vec3(0.05), vec3(0.5, 0.42, 0.1), smoothstep(0.93, 0.95, r));
	ALPHA = amount * (0.1 + 0.08 * smoothstep(0.93, 0.95, r)) * smoothstep(1.0, 0.985, r) * smoothstep(0.05, 0.2, r);
}
