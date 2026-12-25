shader_type spatial;
// 砲煙・炎・爆煙の粒。spray.gdshader と同じく、出した時に 1 回だけ値を書き、動きは GPU で計算する。
//   列0 = 初めの速さ, 列1 = (初めの大きさ, 終わりの大きさ, 寿命), 列2 = (出した時刻, 種類, 上る速さ), 列3 = 初めの位置
//   種類: 0 = 白っぽい砲煙, 1 = 炎, 2 = 黒い爆煙
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform float u_time = 0.0;
uniform vec3 u_wind = vec3(0.0);
uniform sampler2D noise_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

varying float v_alpha;
varying float v_kind;
varying float v_age;
varying vec2 v_ofs;

void vertex() {
	vec3 v0 = MODEL_MATRIX[0].xyz;
	vec3 sz = MODEL_MATRIX[1].xyz;
	vec3 q = MODEL_MATRIX[2].xyz;
	float t = u_time - q.x;
	float age = t / max(sz.z, 1e-3);
	bool dead = t < 0.0 || age >= 1.0;
	// 速さはすぐ落ちて風に乗る
	float k = 2.2;
	float e = 1.0 - exp(-k * max(t, 0.0));
	vec3 pos = MODEL_MATRIX[3].xyz + v0 * e / k + u_wind * (t - e / k);
	pos.y += q.z * t;
	float s = dead ? 0.0 : mix(sz.x, sz.y, 1.0 - exp(-3.0 * age));
	v_alpha = (1.0 - age) * min(1.0, 0.3 + age * 20.0);
	v_kind = q.y;
	v_age = age;
	v_ofs = fract(vec2(q.x * 7.13 + v0.x * 0.37, v0.y * 0.7 + v0.z * 0.31));
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	VERTEX = (VIEW_MATRIX * vec4(pos + (right * VERTEX.x + up * VERTEX.y) * s, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
}

void fragment() {
	float r = length(UV - 0.5) * 2.0;
	float pat = texture(noise_tex, UV * 0.3 + v_ofs).r;
	float a = smoothstep(1.0, 0.25, r + 0.55 * (pat - 0.5));
	bool fire = v_kind > 0.5 && v_kind < 1.5;
	ALBEDO = v_kind > 1.5 ? vec3(0.09, 0.085, 0.08) + 0.08 * pat : vec3(0.62, 0.58, 0.52) + 0.15 * pat;
	ROUGHNESS = 1.0;
	BACKLIGHT = ALBEDO * 0.5;
	if (fire) {
		ALBEDO = vec3(0.0);
		BACKLIGHT = vec3(0.0);
		EMISSION = mix(vec3(9.0, 5.5, 2.0), vec3(3.0, 0.7, 0.1), clamp(v_age + r * 0.6, 0.0, 1.0));
	}
	ALPHA = clamp(a, 0.0, 1.0) * v_alpha * (fire ? 1.0 : 0.75);
}
