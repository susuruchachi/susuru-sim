shader_type spatial;
// 煙突の煙。動きは GPU で計算する (CPU は出した時に 1 回だけ初めの値を書く)。飛沫 (spray) と同じ作り。
// 運動: 空気の抵抗で風の速さに近づく (時定数 1/k) + 浮力の上昇 (Briggs の式) + 乱れによる広がり
//   p(t) = p0 + w·t + (v0 - w)(1 - e^(-kt))/k + 上向き Δh(t) + 乱れ
//   Δh = 1.6 F^(1/3) t^(2/3) U^(-1/3)  (Briggs 1969: 浮いて上がる煙の高さ。x = U t を代入した形)
//   広がり σ ≈ 乱れの強さ × 風速 × t (海上の乱れの強さ 10% 前後) + 熱い煙が混ざって太くなる分
// インスタンスの変換行列: 列0 = 初めの速さ, 列1 = (初めの大きさ, 寿命, 太くなる速さ),
//   列2 = (出した時刻, 濃さ, 消える速さ), 列3 = 初めの位置
// カスタム: r = 色 (明るさ), g = F^(1/3), b = 茶色み, a = 乱数の種
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, specular_disabled;

uniform float u_time = 0.0;
uniform vec3 u_wind = vec3(0.0);
uniform int u_octaves = 3;

varying float v_alpha;
varying float v_seed;
varying float v_age;
varying vec3 v_color;
varying vec2 v_rot;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		if (i >= u_octaves) break;
		s += a * vnoise(p);
		p = p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return s;
}

void vertex() {
	vec3 v0 = MODEL_MATRIX[0].xyz;
	float size0 = MODEL_MATRIX[1].x;
	float life = MODEL_MATRIX[1].y;
	float grow = MODEL_MATRIX[1].z;
	float t = u_time - MODEL_MATRIX[2].x;
	float opacity = MODEL_MATRIX[2].y;
	float evap = MODEL_MATRIX[2].z;
	vec3 base = MODEL_MATRIX[3].xyz;
	vec4 cd = INSTANCE_CUSTOM;
	float seed = cd.a;
	float age = t / max(life, 1e-3);
	bool dead = t < 0.0 || age >= 1.0;
	t = max(t, 0.0);

	float U = length(u_wind);
	float k = 0.6;  // 煙のかたまりが風に乗るまでの速さ [1/s]
	float e = exp(-k * t);
	vec3 pos = base + u_wind * t + (v0 - u_wind) * (1.0 - e) / k;
	// 浮力で上がる (風が無いときも、上がり続けないよう 40 秒で止める)
	float tb = min(t, 40.0);
	pos.y += 1.6 * cd.g * pow(tb, 2.0 / 3.0) * pow(max(U, 1.0), -1.0 / 3.0);
	// 乱れ: かたまりごとに違う向きへ散らばり、ゆっくりうねる
	float sigma = (0.1 * U + 0.15) * t;
	vec3 rnd = vec3(hash(vec2(seed, 1.3)), hash(vec2(seed, 7.1)), hash(vec2(seed, 3.7))) * 2.0 - 1.0;
	vec3 wob = vec3(sin(0.37 * t + seed * 40.0), 0.6 * sin(0.29 * t + seed * 23.0), cos(0.41 * t + seed * 31.0));
	pos += (rnd * 0.55 + wob * 0.35) * sigma;

	float s = dead ? 0.0 : size0 + grow * t + 0.5 * sigma;
	// 広がるほど薄くなる (同じ量の煙が大きな体積に散る)。出た直後は少しずつ濃くする
	float dil = size0 / max(s, 1e-3);
	v_alpha = opacity * min(1.0, age * 25.0) * pow(1.0 - age, 1.5) * mix(1.0, dil, 0.6) * exp(-evap * t);
	v_seed = seed;
	v_age = age;
	// 古い煙ほど薄い灰色に (粒が散って空の色を通す)
	v_color = mix(vec3(cd.r) * vec3(1.0, 1.0 - 0.25 * cd.b, 1.0 - 0.5 * cd.b), vec3(0.62), clamp(age * 0.8, 0.0, 0.6) * (1.0 - cd.r));

	// カメラの方を向いた板。かたまりごとに回して、同じ模様が並ばないように
	float ang = seed * 6.2832 + 0.05 * t * (seed > 0.5 ? 1.0 : -1.0);
	v_rot = vec2(cos(ang), sin(ang));
	vec2 q = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * VERTEX.xy;
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	vec3 world = pos + (right * q.x + up * q.y) * s;
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
}

void fragment() {
	vec2 c = UV - 0.5;
	float r = length(c) * 2.0;
	// もくもくした縁: 雑音で丸を崩す
	vec2 np = UV * 2.2 + vec2(v_seed * 17.0, v_seed * 5.0) + vec2(0.0, -0.04 * u_time);
	float n = fbm(np);
	float d = r + (n - 0.5) * 0.9;
	float a = smoothstep(1.0, 0.25, d);
	a *= 0.55 + 0.9 * n;
	// 丸いかたまりとして光を受ける (縁ほど横向きの面)
	vec2 cc = vec2(c.x, -c.y);
	cc = mat2(vec2(v_rot.x, v_rot.y), vec2(-v_rot.y, v_rot.x)) * cc;
	vec3 nrm = normalize(vec3(cc * 1.6 + (vec2(fbm(np + 3.1), fbm(np + 7.7)) - 0.5) * 0.8, 0.6));
	NORMAL = nrm;
	ALBEDO = v_color;
	ROUGHNESS = 1.0;
	// 薄い煙は光を通す (日の向こうの煙が明るく縁取られる)
	BACKLIGHT = v_color * 0.5;
	ALPHA = clamp(a * v_alpha, 0.0, 1.0);
}
