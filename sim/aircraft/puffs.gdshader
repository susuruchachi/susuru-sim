shader_type spatial;
// 空気に残る煙・雲の粒 (PlanePuffs)。1 粒 = 1 枚の板。動きと膨らみは、出た時刻からここで計算する。
// 引き伸ばした粒 (INSTANCE_CUSTOM.xyz = 向きと長さ) は、端が隣の粒と重なって足して 1 になる帯。どの角度から見ても途切れない。
// INSTANCE の行列の中身: 1 列目 = 速さ、2 列目 = (出たての大きさ, 消えるころの大きさ, 寿命)、3 列目 = (出た時刻, 速さの落ち方, 浮き上がる速さ)
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled, diffuse_lambert_wrap, shadows_disabled, skip_vertex_transform;

uniform float now = 0.0;
uniform bool on_sea = false;    // 海面すれすれの霧: 板が海面に刺さった直線の切り口を見せない
varying float high;             // 海面からの高さ / 太さ
varying float fade;
varying float seed;
varying float half_len;     // 帯の長さの半分 / 太さ。0 = 丸い粒
varying float wide;         // 太さ [m]
varying vec2 at;            // 粒の中の場所 (太さの半分が 1)

void vertex() {
	vec3 vel = MODEL_MATRIX[0].xyz;
	vec3 q = MODEL_MATRIX[1].xyz;
	vec3 r = MODEL_MATRIX[2].xyz;
	float age = now - r.x;
	float t = age / max(q.z, 0.001);
	float drag = max(r.y, 0.001);
	vec3 p = MODEL_MATRIX[3].xyz + vel * (1.0 - exp(-drag * age)) / drag + vec3(0.0, r.z * age, 0.0);
	float size = mix(q.x, q.y, sqrt(clamp(t, 0.0, 1.0)));
	fade = t < 0.0 || t >= 1.0 ? 0.0 : (1.0 - t) * (1.0 - t) * (dot(INSTANCE_CUSTOM.xyz, INSTANCE_CUSTOM.xyz) > 0.0 ? 1.0 : smoothstep(0.0, 0.04, t + 0.01));
	seed = fract(r.x * 13.37 + float(INSTANCE_ID) * 0.618);
	float a = seed * 6.283 + t * (seed - 0.5) * 1.5;
	mat2 rot = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
	vec3 v = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	vec3 seg = (VIEW_MATRIX * vec4(INSTANCE_CUSTOM.xyz, 0.0)).xyz;
	float len = length(seg);
	half_len = len / max(size, 0.001);
	wide = size;
	vec2 c = VERTEX.xy * 2.0;
	at = vec2(c.x * (1.0 + half_len), c.y);
	vec3 off = vec3(rot * VERTEX.xy * size, 0.0);
	if (len > 0.0) {
		// カメラの後ろまで続く帯は、カメラのすぐ前で切る
		vec3 far_end = v - seg * 0.5 * c.x;
		float stop = -size * 0.3;
		v += seg * 0.5 * c.x;
		if (v.z > stop) {
			float cut = far_end.z < stop ? (v.z - stop) / (v.z - far_end.z) : 0.0;
			fade = far_end.z < stop ? fade : 0.0;
			v = mix(v, far_end, cut);
			at.x = c.x * (half_len * (1.0 - 2.0 * cut) + 1.0);
		}
		// 帯の横の向き = 帯にも視線にも直角。真後ろから見て帯が点になるときは、丸い粒と同じに画面を向く
		vec3 eye = normalize(v);
		vec3 side = cross(seg / len, eye);
		float s = length(side);
		side = s > 0.001 ? side / s : vec3(0.0, 1.0, 0.0);
		off = (side * c.y + cross(eye, side) * c.x) * size * 0.5;
		if (dot(cross(eye, side), seg) < 0.0) {
			off = (side * c.y - cross(eye, side) * c.x) * size * 0.5;
		}
	}
	// 近くを通る粒が画面を覆わないように
	if (len == 0.0 && -v.z < size * 0.3) {
		fade = 0.0;
	}
	v = fade > 0.0 ? v + off : vec3(0.0);
	VERTEX = v;
	high = on_sea ? (INV_VIEW_MATRIX * vec4(v, 1.0)).y / max(size, 0.001) : 1.0;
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
	vec2 d = at;
	float r2 = half_len > 0.0 ? d.y * d.y : dot(d, d);
	float ends = half_len > 0.0 ? clamp(min((half_len + 1.0 - abs(d.x)) * 0.5, half_len), 0.0, 1.0) : 1.0;
	float fine = clamp(1.5 - 2.0 * length(fwidth(d)), 0.0, 1.0);      // 遠くで模様がちらつかないように
	float n = noise(d * 2.2 + seed * 40.0) * 0.65 + noise(d * 5.0 + seed * 90.0) * 0.35;
	n = mix(0.5, n, fine);
	float a = clamp(1.0 - r2, 0.0, 1.0);
	a = clamp(a * a * 1.5 * (0.35 + 1.1 * n), 0.0, 1.0);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
	ALPHA = a * smoothstep(-0.05, 0.4, high) * ends * COLOR.a * fade * smoothstep(wide * 0.3, wide * 1.2, -VERTEX.z);
}
