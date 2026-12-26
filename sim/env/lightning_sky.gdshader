shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, ambient_light_disabled;
// 稲光で内側から光る雲。空いちばん奥に加算で重ねる半球 (光っている間だけ描く)
uniform vec3 u_dir = vec3(0.0, 1.0, 0.0);
uniform float u_size = 0.5;    // 光る雲の見かけの広さ [rad]
uniform float u_glow = 0.0;    // 光源のまわりの明るさ
uniform float u_wide = 0.0;    // 空全体の明るさ (近い雷だけ)
uniform float u_cloud = 1.0;
uniform float u_seed = 0.0;
uniform bool u_below = false;  // 雲の中や上にいて、下の雲も光る
varying vec3 dir;

void vertex() {
	dir = VERTEX;
	vec4 p = PROJECTION_MATRIX * vec4(mat3(VIEW_MATRIX) * VERTEX * 1000.0, 1.0);
	p.z = p.w * 1.5e-7;
	POSITION = p;
}

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), f.x), f.y);
}

void fragment() {
	vec3 d = normalize(dir);
	if (d.y < -0.01 && !u_below) {
		discard;
	}
	// 雲の底の平らな面に投影したむら
	vec2 q = d.xz / (abs(d.y) + 0.12) * 1.6 + u_seed;
	float c = noise(q) * 0.55 + noise(q * 2.3 + 7.0) * 0.3 + noise(q * 5.1) * 0.15;
	c = mix(smoothstep(0.5, 0.8, c), 0.35 + 0.9 * c, u_cloud);
	float a = acos(clamp(dot(d, u_dir), -1.0, 1.0)) / u_size;
	float g = u_glow * (exp(-a * a * 2.0) + 0.25 * exp(-a)) + 0.16 * u_wide;
	ALBEDO = vec3(0.72, 0.78, 1.0) * g * c * 0.5;
}
