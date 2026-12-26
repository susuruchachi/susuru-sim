shader_type spatial;
render_mode cull_disabled, skip_vertex_transform, specular_disabled;
// 風になびく旗。頂点は x = 竿からの割合 (0〜1)、y = 下からの割合 (0〜1)、z = 表裏のずれ [m]。
// 置き方は MODEL_MATRIX の列: x = 旗の流れる向き × 幅、y = ワイヤーの向き × 高さ (FlagRig が毎コマ決める)。
// 法線の z の符号 = その三角形がどちら向きの面か。

uniform sampler2D u_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform vec4 u_color : source_color = vec4(1.0);
uniform float u_phase = 0.0;   // 波の進み (風の速さで進み方が変わるので、足し算した値)
uniform float u_amp = 0.06;    // 波の高さ ÷ 幅
uniform float u_cut = 0.5;

void vertex() {
	mat3 m = mat3(MODEL_MATRIX);
	vec3 n = normalize(cross(m[0], m[1]));
	float wide = length(m[0]);
	float u = VERTEX.x;
	float v = VERTEX.y;
	// 旗ごとに波をずらす。船が動いても飛ばないよう、頂点色の a に入れた値を使う
	float ph = COLOR.a * 40.0;
	float a1 = 7.5 * u - u_phase + ph + 0.9 * v;
	float a2 = 13.0 * u - 1.7 * u_phase + 1.3 * ph - 1.6 * v;
	float grow = u * (1.6 - 0.6 * u);
	float k = u_amp * wide;
	float w = sin(a1) + 0.35 * sin(a2);
	float z = k * grow * w;
	float du = k * ((1.6 - 1.2 * u) * w + grow * (7.5 * cos(a1) + 4.55 * cos(a2)));
	float dv = k * grow * (0.9 * cos(a1) - 0.56 * cos(a2));
	float side = NORMAL.z < 0.0 ? -1.0 : 1.0;
	vec3 nn = normalize(cross(m[0] + n * du, m[1] + n * dv)) * side;
	vec3 off = n * (z + VERTEX.z);
	VERTEX = (MODELVIEW_MATRIX * vec4(u, v, 0.0, 1.0)).xyz + mat3(VIEW_MATRIX) * off;
	NORMAL = normalize(mat3(VIEW_MATRIX) * nn);
}

void fragment() {
	vec4 t = texture(u_tex, UV) * u_color;
	ALBEDO = t.rgb * COLOR.rgb;
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = u_cut;
	ROUGHNESS = 0.95;
	BACKLIGHT = ALBEDO * 0.45;   // 薄い布なので、裏から日が当たると透ける
}
