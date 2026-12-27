shader_type spatial;
// 大気圏突入の光: 機体の形に沿った光る空気の膜と、後ろへ伸びる尾。
// 形は EntryShell の網 (-Z が風上)。UV.x = 機体に沿った割合、UV.y = 後ろへ流れた割合。
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float power = 0.0;
uniform float t = 0.0;
uniform float size = 1.0;
varying vec3 p0;
varying float face;

void vertex() {
	p0 = VERTEX / size;
	// 風に向いている面ほど強く熱せられる
	face = max(-NORMAL.z, 0.0);
	float w = sin(p0.z * 2.0 - t * 40.0 + p0.x * 3.0) * 0.05 * UV.y;
	VERTEX.xy += NORMAL.xy * w * size;
}

void fragment() {
	// 薄い膜を斜めに見るほど厚く見える。輪郭の端はぼかす
	float c = abs(dot(normalize(NORMAL), VIEW));
	float layer = min(0.28 / max(c, 0.05), 1.3) * smoothstep(0.0, 0.3, c);
	float streak = 0.65 + 0.35 * sin(atan(p0.y, p0.x) * 9.0 + sin(p0.z * 0.7 - t * 25.0) * 1.5);
	float hot = smoothstep(0.02, 0.75, face);
	float side = mix(0.55, 0.3, UV.x) * mix(1.0, streak, UV.x);
	float k = power * mix(side * layer, 0.45 + 0.4 * layer, hot) * pow(1.0 - UV.y, 1.6);
	vec3 col = mix(vec3(1.0, 0.36, 0.14), vec3(1.0, 0.74, 0.58), max(hot, 0.35 * (1.0 - UV.x)));
	ALBEDO = 1.0 - exp(-col * k * 1.7);
}
