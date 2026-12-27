shader_type spatial;
// 球のまわりの光る目盛り: 左の弧 = 出力、右の弧 = 燃料
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float power = 0.0;
uniform float fuel = -1.0;         // < 0: 燃料の減らない機体
uniform vec4 fuel_col : source_color = vec4(0.35, 1.0, 0.5, 1.0);

void fragment() {
	vec2 q = (UV - 0.5) * 2.0;
	float r = length(q);
	float a = degrees(atan(abs(q.x), -q.y));          // 真上 0、真下 180
	float k = (145.0 - a) / 110.0;                    // 弧の下の端 0 → 上の端 1
	if (r < 0.86 || r > 1.0 || k < 0.0 || k > 1.0) discard;
	bool left = q.x < 0.0;
	float v = left ? power : fuel;
	vec3 col = left ? mix(vec3(0.2, 0.85, 1.0), vec3(1.0, 0.7, 0.25), smoothstep(0.75, 1.0, k)) : fuel_col.rgb;
	float seg = step(fract(k * 24.0), 0.72);
	float on = v < 0.0 ? 0.35 : step(floor(k * 24.0) / 24.0 + 0.004, v);
	float edge = smoothstep(0.86, 0.875, r) * (1.0 - smoothstep(0.985, 1.0, r));
	ALBEDO = col * (on > 0.5 ? 1.25 : 0.5);
	ALPHA = edge * seg * mix(0.2, 0.95, on);
}
