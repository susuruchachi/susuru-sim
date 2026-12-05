shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never;
// 甲板に乗り上げた水 (グリーンウォーター)。泡の模様を船尾の向き (+Z) へ流す。
uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

varying vec3 lp;

void vertex() {
	lp = VERTEX;
}

void fragment() {
	float f = texture(foam_tex, vec2(lp.x / 1.6, lp.z / 1.6 - TIME * 1.4)).r;
	float f2 = texture(foam_tex, vec2(lp.x / 0.7 + 0.3, lp.z / 0.7 - TIME * 2.1)).r;
	float foam = smoothstep(0.5, 0.9, f * 0.6 + f2 * 0.5) * 0.8;
	ALBEDO = mix(vec3(0.02, 0.09, 0.11), vec3(0.75, 0.8, 0.82), foam);
	ROUGHNESS = mix(0.08, 0.8, foam);
	SPECULAR = 0.25;
	ALPHA = COLOR.a * mix(0.55, 0.9, foam);
}
