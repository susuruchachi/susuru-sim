shader_type spatial;
// 空気に残る煙・雲の粒 (PlanePuffs)。1 粒 = 1 枚の板。動きと膨らみは、出た時刻からここで計算する。
// INSTANCE の行列の中身: 1 列目 = 速さ、2 列目 = (出たての大きさ, 消えるころの大きさ, 寿命)、3 列目 = (出た時刻, 速さの落ち方, 浮き上がる速さ)
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled, diffuse_lambert_wrap, shadows_disabled, skip_vertex_transform;

uniform float now = 0.0;
varying float fade;
varying float seed;

void vertex() {
	vec3 vel = MODEL_MATRIX[0].xyz;
	vec3 q = MODEL_MATRIX[1].xyz;
	vec3 r = MODEL_MATRIX[2].xyz;
	float age = now - r.x;
	float t = age / max(q.z, 0.001);
	float drag = max(r.y, 0.001);
	vec3 p = MODEL_MATRIX[3].xyz + vel * (1.0 - exp(-drag * age)) / drag + vec3(0.0, r.z * age, 0.0);
	float size = mix(q.x, q.y, sqrt(clamp(t, 0.0, 1.0)));
	fade = t < 0.0 || t >= 1.0 ? 0.0 : (1.0 - t) * (1.0 - t) * smoothstep(0.0, 0.04, t + 0.01);
	seed = fract(r.x * 13.37 + float(INSTANCE_ID) * 0.618);
	float a = seed * 6.283 + t * (seed - 0.5) * 1.5;
	mat2 rot = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
	vec3 v = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	// 近くを通る粒が画面を覆わないように
	fade *= smoothstep(size * 0.3, size * 1.2, -v.z);
	v.xy += rot * VERTEX.xy * size * (fade > 0.0 ? 1.0 : 0.0);
	VERTEX = v;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz + vec3(0.0, 0.0, 0.6));
}

float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec2 d = UV * 2.0 - 1.0;
	float r2 = dot(d, d);
	float n = noise(d * 2.2 + seed * 40.0) * 0.65 + noise(d * 5.0 + seed * 90.0) * 0.35;
	float a = clamp(1.0 - r2, 0.0, 1.0);
	a = clamp(a * a * 1.5 * (0.35 + 1.1 * n), 0.0, 1.0);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
	ALPHA = a * COLOR.a * fade;
}
