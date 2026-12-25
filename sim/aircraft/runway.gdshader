shader_type spatial;
// 滑走路の路面 (Airports)。UV = 滑走路の座標 [m] (x: 真ん中から右、y: 端 1 から)。白線は式で描く。
render_mode cull_disabled;

uniform vec2 size = vec2(45.0, 2500.0);
// 着陸の始まり (末端) のずれ [m] (端 1, 端 2)
uniform vec2 displaced = vec2(0.0);
uniform float paved = 1.0;
uniform float night = 0.0;

varying vec2 v_m;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), f.x), f.y);
}

void vertex() {
	v_m = UV;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec2 dc = wp.xz - cam.xz;
	wp.y -= dot(dc, dc) / (2.0 * 6371000.0);
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	vec3 v = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	// 視線に沿ってカメラの方へ寄せる。画面の位置は変わらず、粗い地面の網に隠れたりちらついたりしない
	float d = length(v);
	v *= 1.0 - clamp(0.0015 + d * 1.5e-6, 0.0, 0.03);
	VERTEX = v;
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
	VERTEX = (inverse(MODELVIEW_MATRIX) * vec4(v, 1.0)).xyz;
}

// 幅 w の線 (中心 c)。aa: 1 画素の幅
float bar(float x, float c, float w, float aa) {
	return clamp((w * 0.5 - abs(x - c)) / max(aa, 0.001) + 0.5, 0.0, 1.0) * min(1.0, w / max(aa, 0.001));
}

float ends(float t, float ax, float w, vec2 aa) {
	// 端の側から見た模様: 末端の縞、接地帯の標識、狙う所の標識
	float hw = w * 0.5;
	float m = 0.0;
	float n = floor(clamp(w / 3.6, 4.0, 16.0) * 0.5);
	float pitch = (hw - 1.5) / n;
	float stripe = 0.0;
	if (ax < hw - 1.0) {
		float u = fract(ax / pitch) * pitch;
		stripe = bar(u, pitch * 0.55, pitch * 0.5, aa.x);
	}
	m = max(m, stripe * bar(t, 21.0, 30.0, aa.y));
	float aim = bar(ax, hw * 0.45, hw * 0.28, aa.x);
	m = max(m, aim * bar(t, 330.0, 50.0, aa.y));
	float tz = bar(ax, hw * 0.45, hw * 0.12, aa.x);
	m = max(m, tz * (bar(t, 161.0, 22.0, aa.y) + bar(t, 461.0, 22.0, aa.y) + bar(t, 611.0, 22.0, aa.y)));
	return m;
}

void fragment() {
	vec2 aa = max(fwidth(v_m), vec2(0.002));
	float hw = size.x * 0.5;
	float ax = abs(v_m.x);
	float t = v_m.y;
	float n1 = noise(v_m * vec2(0.35, 0.05));
	float n2 = noise(v_m * vec2(3.0, 3.0)) * clamp(1.0 - aa.x * 3.0, 0.0, 1.0);
	vec3 col;
	if (paved > 0.5) {
		col = vec3(0.115, 0.116, 0.12) * (0.85 + 0.25 * n1 + 0.18 * n2);
		// 接地帯のタイヤの跡
		float e = min(t - displaced.x, size.y - displaced.y - t);
		col *= 1.0 - 0.45 * smoothstep(90.0, 260.0, e) * smoothstep(900.0, 450.0, e) * smoothstep(hw * 0.5, 2.0, ax) * (0.6 + 0.4 * n1);
		float t1 = t - displaced.x;
		float t2 = size.y - displaced.y - t;
		float mk = 0.0;
		if (t1 > 0.0 && t2 > 0.0) {
			float len = size.y - displaced.x - displaced.y;
			if (len > 900.0) {
				mk = max(ends(t1, ax, size.x, aa), ends(t2, ax, size.x, aa));
			}
			if (t1 > 75.0 && t2 > 75.0) {
				mk = max(mk, bar(v_m.x, 0.0, 0.9, aa.x) * bar(mod(t1, 50.0), 18.0, 30.0, aa.y));
			}
		} else {
			// 末端の手前: 矢の代わりに中心線だけ
			mk = bar(v_m.x, 0.0, 0.9, aa.x) * step(mod(t, 30.0), 18.0) * 0.8;
		}
		mk = max(mk, bar(ax, hw - 1.0, 0.9, aa.x));
		col = mix(col, vec3(0.62, 0.62, 0.6), mk * (0.82 + 0.18 * n2));
	} else {
		col = mix(vec3(0.13, 0.12, 0.07), vec3(0.09, 0.12, 0.045), n1) * (0.8 + 0.4 * n2);
	}
	// 夜は滑走路灯の明かりが縁の路面を薄く照らす
	EMISSION = vec3(1.0, 0.9, 0.7) * col * night * 0.25 * smoothstep(hw - 8.0, hw, ax) * paved;
	ALBEDO = col;
	ROUGHNESS = 0.92;
	SPECULAR = 0.25;
}
