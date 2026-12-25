shader_type spatial;
// 飛沫の動きを GPU で計算する。CPU は出した時に 1 回だけ初めの位置・速さ・時刻を書き込む。
// 運動: 重力 + 速さに比例する空気の抵抗 (係数 k) の厳密解
//   v(t) = v0·e^(-kt) - g(1 - e^(-kt))/k ,  p(t) = p0 + v0(1 - e^(-kt))/k - g(t/k - (1 - e^(-kt))/k²)
// インスタンスの値は全部インスタンスの変換行列に入れる (色・カスタムは端末によって精度が低いので):
//   列0 = 初めの速さ, 列1 = (大きさ, 寿命, 水に戻る高さ), 列2.x = 出した時刻, 列3 = 初めの位置
// ノード自体は動かさない (top_level・単位行列) ので MODEL_MATRIX = インスタンスの変換
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

const float GRAVITY = 9.81;
uniform float u_time = 0.0;
uniform vec3 u_tint = vec3(0.94, 0.96, 0.98);

// 0 = 丸いかたまり、大きいほど飛ぶ向きに伸びた細い筋 (スクリューが叩いた水)
uniform float u_streak = 0.0;

uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

varying float v_alpha;
varying vec2 v_ofs;   // かたまりごとに模様の違う所を使う

void vertex() {
	vec3 v0 = MODEL_MATRIX[0].xyz;
	float size = MODEL_MATRIX[1].x;
	float life = MODEL_MATRIX[1].y;
	float floor_y = MODEL_MATRIX[1].z;
	float t = u_time - MODEL_MATRIX[2].x;
	vec3 base = MODEL_MATRIX[3].xyz;
	float k = 0.08 / max(size, 0.05);
	float e = exp(-k * t);
	vec3 pos = base + v0 * (1.0 - e) / k;
	pos.y -= GRAVITY * (t / k - (1.0 - e) / (k * k));
	float vy = v0.y * e - GRAVITY * (1.0 - e) / k;
	float age = t / max(life, 1e-3);
	bool dead = t < 0.0 || age >= 1.0 || (pos.y < floor_y && vy < 0.0);
	// 広がりながら薄くなる (水滴のかたまりはほどけて 1.3 倍くらいまで広がる)
	float s = dead ? 0.0 : size * (0.7 + 0.6 * age);
	v_alpha = 0.9 * (1.0 - age) * min(1.0, age * 8.0);
	v_ofs = fract(vec2(MODEL_MATRIX[2].x * 7.13 + v0.x, v0.y * 3.7 + v0.z));
	// カメラの方を向いた板 (ビルボード)
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	if (u_streak > 0.0) {
		vec3 vel = vec3(v0.x * e, vy, v0.z * e);
		vec3 along = normalize(vel + vec3(0.0, 1e-3, 0.0));
		vec3 across = cross(along, normalize(pos - INV_VIEW_MATRIX[3].xyz));
		right = across / max(length(across), 0.05) / (1.0 + 0.35 * u_streak);
		up = along * (1.0 + u_streak * min(length(vel) / 8.0, 1.0));
	}
	vec3 world = pos + (right * VERTEX.x + up * VERTEX.y) * s;
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
}

void fragment() {
	// 丸くぼけた水滴のかたまり
	float r = length(UV - 0.5) * 2.0;
	float a = r < 0.45 ? mix(0.95, 0.6, r / 0.45) : mix(0.6, 0.0, (r - 0.45) / 0.55);
	// 綿の玉に見えないよう、模様で粒と筋にちぎる (外側ほど細かくほどける)
	float pat = texture(foam_tex, UV * 0.16 + v_ofs).r;
	a *= mix(0.15, 1.1, smoothstep(0.05 + 0.2 * r, 0.3 + 0.2 * r, pat));
	ALBEDO = u_tint;
	ROUGHNESS = 0.6;
	// 水滴は光を通すので、日の当たらない側 (船体の影の側) から見ても暗い点にならない
	BACKLIGHT = u_tint * 0.6;
	ALPHA = clamp(a, 0.0, 1.0) * v_alpha;
}
