shader_type spatial;
// 大気圏突入の光: 風上の面の前にできる、光る空気の殻と後ろへ伸びる尾 (形は涙形の網、-Z が風上)。
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float power = 0.0;
uniform float t = 0.0;
varying float back;
varying vec3 p0;

void vertex() {
	back = clamp(VERTEX.z / 6.0, 0.0, 1.0);
	p0 = VERTEX;
	float w = sin(VERTEX.z * 5.0 - t * 40.0 + VERTEX.x * 3.0) * 0.06 * back;
	VERTEX.xy *= 1.0 + w;
}

void fragment() {
	float rim = 1.0 - abs(dot(normalize(NORMAL), VIEW));
	float streak = 0.6 + 0.4 * sin(atan(p0.y, p0.x) * 9.0 + sin(p0.z * 2.0 - t * 25.0) * 1.5);
	float k = power * mix(0.35 + 0.65 * rim * rim, streak * rim, smoothstep(0.0, 0.3, back)) * pow(1.0 - back, 1.6);
	ALBEDO = mix(vec3(1.0, 0.72, 0.55), vec3(1.0, 0.28, 0.1), smoothstep(0.0, 0.35, back)) * k * 1.6;
}
