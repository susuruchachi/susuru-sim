shader_type spatial;
// 密度境界面の引き波。海の船の引き波と同じ見え方にする:
// - 波の形: 細い船の理論 (Michell) で求めた高さの表 (field_wake.res)。八の字に広がる波と、後ろに並ぶ横の波
// - 面は船が通った道に沿って曲がる (船首・船尾の今の位置と、船尾が通った点の列)
// - 泡: 船尾の乱れた帯と、船首から斜めに伸びる筋。海 (ocean.gdshader) と同じ泡の模様で途切れさせる
// 長さの単位は船体の長さ (= 1)。s = 船首から後ろへの道のり、y = 横
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, diffuse_burley, specular_schlick_ggx;

const int N = 24;
const float REACH = 6.0;
const vec4 BOX = vec4(-0.1, 6.0, 2.4, 0.0);   // 表の範囲 (s の始まり・終わり、y の終わり)

uniform sampler2D u_wave : filter_linear_mipmap, repeat_disable;
uniform sampler2D foam_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_normal : filter_linear_mipmap, repeat_enable;
uniform vec4 u_path[N];          // 船尾より後ろの道の点 (世界の向きの座標、船からの差), w = そこを通ったときの強さ
uniform vec4 u_side[N];          // その点での面の右向き, w = 速さの段 (フルード数)
uniform vec3 u_bow;
uniform float u_len = 200.0;
uniform float u_height = 4.0;    // 波の高さ [m]
uniform float u_beam = 0.1;      // 幅 (長さに対する割合)
uniform float u_run = 0.0;       // 流れた道のり (泡の模様を水と一緒に流す)
uniform float u_smear = 0.0;     // 1 枚の間に模様が流れすぎて見分けられない度合い
uniform float u_live = 1.0;
uniform vec3 deep_col : source_color = vec3(0.03, 0.17, 0.32);
uniform vec3 glow_col : source_color = vec3(0.20, 0.55, 0.95);
uniform vec3 foam_col : source_color = vec3(1.0, 0.87, 0.33);   // 泡は黄色く光る (密な所ほど明るく)

varying vec2 v_q;                // (y, s)
varying vec2 v_k;                // (強さ, フルード数)
varying vec3 v_back;
varying vec3 v_right;

vec2 to_uv(vec2 q) {
	return vec2((q.y - BOX.x) / (BOX.y - BOX.x), abs(q.x) / BOX.z);
}

// フルード数に合う波を 3 枚の表から混ぜる
vec3 weights(float fr) {
	float a = smoothstep(0.27, 0.33, fr);
	float b = smoothstep(0.21, 0.26, fr);
	return vec3(a, b * (1.0 - a), 1.0 - b);
}

vec4 cubic(vec4 a, vec4 b, vec4 c, vec4 d, float t) {
	return 0.5 * (2.0 * b + (c - a) * t + (2.0 * a - 5.0 * b + 4.0 * c - d) * t * t + (3.0 * b - a - 3.0 * c + d) * t * t * t);
}

vec3 cubic_way(vec3 a, vec3 b, vec3 c, vec3 d, float t) {
	return (c - a) + 2.0 * (2.0 * a - 5.0 * b + 4.0 * c - d) * t + 3.0 * (3.0 * b - a - 3.0 * c + d) * t * t;
}

void vertex() {
	float s = UV2.y;
	float y = UV2.x * (0.22 + 0.36 * max(s, 0.0));
	vec4 c;
	vec4 r;
	vec3 back;
	if (s <= 1.0) {
		vec3 d = u_path[0].xyz - u_bow;
		c = vec4(u_bow + d * s, u_path[0].w);
		r = u_side[0];
		back = d;
	} else {
		float f = min((s - 1.0) / (REACH - 1.0) * float(N - 1), float(N - 1) - 0.001);
		int i = int(f);
		// 船尾では、船体の向きからなめらかに曲がり始める
		vec3 hull = normalize(u_path[0].xyz - u_bow) * length(u_path[1].xyz - u_path[0].xyz);
		vec4 p0 = i > 0 ? u_path[i - 1] : vec4(u_path[1].xyz - 2.0 * hull, u_path[0].w);
		vec4 p3 = u_path[min(i + 2, N - 1)];
		c = cubic(p0, u_path[i], u_path[i + 1], p3, fract(f));
		r = mix(u_side[i], u_side[i + 1], fract(f));
		back = cubic_way(p0.xyz, u_path[i].xyz, u_path[i + 1].xyz, p3.xyz, fract(f));
	}
	back = length(back) > 1e-4 ? normalize(back) : vec3(0.0, 0.0, 1.0);
	r.xyz = normalize(r.xyz);
	vec3 up = normalize(cross(back, r.xyz));
	v_q = vec2(y, s);
	v_k = vec2(clamp(c.w, 0.0, 1.0), r.w);
	v_back = back;
	v_right = r.xyz;
	float h = dot(textureLod(u_wave, to_uv(v_q), 0.0).rgb, weights(v_k.y));
	vec3 p = c.xyz + r.xyz * y * u_len + up * h * v_k.x * u_height;
	VERTEX = p;
	NORMAL = up;
}

void fragment() {
	vec3 w = weights(v_k.y);
	vec2 uv = to_uv(v_q);
	vec2 e = vec2(1.0 / 640.0, 1.0 / 256.0);
	float h = dot(texture(u_wave, uv).rgb, w);
	float hs = dot(texture(u_wave, uv + vec2(e.x, 0.0)).rgb - texture(u_wave, uv - vec2(e.x, 0.0)).rgb, w) / (2.0 * e.x * (BOX.y - BOX.x));
	float hy = dot(texture(u_wave, uv + vec2(0.0, e.y)).rgb - texture(u_wave, abs(uv - vec2(0.0, e.y))).rgb, w) / (2.0 * e.y * BOX.z) * sign(v_q.x);
	float amp = v_k.x * u_height / u_len;
	vec2 g = vec2(hs, hy) * amp * 1.4;

	float s = v_q.y;
	float y = abs(v_q.x);
	// 後ろほど低くなる分を、明るさの計算では少し補う
	float hh = clamp(h * sqrt(1.0 + 1.6 * max(s, 0.0)), -1.0, 1.3);
	// 乱れた所だけに面が現れる: 八の字の少し外まで、後ろへ行くほど薄く
	float edge = 0.06 + 0.33 * max(s, 0.0);
	float wedge = 1.0 - smoothstep(edge * 0.8, edge * 1.12 + 0.03, y);
	float env = wedge * smoothstep(-0.06, 0.05, s) * (1.0 - smoothstep(0.45 * REACH, 0.98 * REACH, s)) * v_k.x;

	// 細かいさざ波 (水と一緒に流れる)
	vec2 m = vec2(v_q.x, s - u_run) * u_len;
	float fp = max(length(dFdx(m)), length(dFdy(m)));
	float vis = (1.0 - smoothstep(0.02, 0.3, fp / (0.1 * u_len))) * (1.0 - u_smear);
	vec2 r1 = texture(detail_normal, m / (0.10 * u_len)).xy * 2.0 - 1.0;
	vec2 r2 = texture(detail_normal, m.yx / (0.037 * u_len) + 0.3).xy * 2.0 - 1.0;
	g += (r1.yx + r2) * 0.9 * vis * env;

	// 船尾の乱れた帯と、船首波の砕けた筋 (海の航跡と同じ広がり方)
	float x = max(s - 0.93, 0.0);
	float bw = 0.5 * u_beam;
	float wt = bw * (0.8 + 0.6 * (pow(max(x / u_beam, 1.0), 0.25) - 1.0)) + 0.02 * x;
	// 帯の縁は、まっすぐに切れないように模様でゆらす
	float rag = y + (texture(foam_tex, m / (u_beam * u_len * 1.7) + 0.6).r - 0.4) * 0.5 * wt;
	float turb = (1.0 - smoothstep(0.5 * wt, 1.05 * wt, rag)) * smoothstep(0.0, 0.1, x) * exp(-x / 2.6);
	float arm = exp(-pow((y - 0.33 * s - 0.4 * bw) / (0.06 * bw * 4.0 + 0.022 * s), 2.0)) * exp(-s / 1.5) * smoothstep(0.05, 0.2, s) * smoothstep(0.15, 0.3, v_k.y);
	float crest = smoothstep(0.35, 0.95, hh) * exp(-s / 3.0);
	float wk = max(max(turb, 0.8 * arm), 0.85 * crest) * v_k.x;
	float ft = u_beam * u_len;
	float t1 = texture(foam_tex, m / (ft * 2.6)).r;
	float t2 = texture(foam_tex, vec2(m.x / (ft * 0.3), m.y / (ft * 2.2)) + 0.31).r;
	float t3 = texture(foam_tex, m / (ft * 0.33) + 0.17).r;
	float pat = mix(t1 * 0.4 + t2 * 0.3 + mix(t3, 0.4, smoothstep(0.05, 0.4, fp / ft)) * 0.3, 0.42, u_smear);
	float th = 1.0 - 0.8 * wk;
	float soft = 0.07 + clamp(fp / (ft * 0.3), 0.0, 0.3) + 0.3 * u_smear;
	float foam = smoothstep(th - soft, th + soft, pat + 0.12) * (0.5 + 0.45 * wk) * smoothstep(0.0, 0.2, wk);

	vec3 up = normalize(cross(v_back, v_right));
	vec3 n = normalize(up - normalize(v_back) * g.x - normalize(v_right) * g.y);
	vec3 v = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	if (dot(n, v) < 0.0) {
		n = -n;
	}
	float fres = 0.03 + 0.97 * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 4.0);
	// 高い所ほど光が透けて明るい
	float thin = smoothstep(-0.25, 0.9, hh);
	float steep = clamp(abs(hh) * 1.3 + length(g) * 2.0, 0.0, 1.0);
	ALBEDO = mix(mix(deep_col, glow_col * 0.5, 0.5 * thin * steep + 0.5 * turb), foam_col * 0.6, foam);
	EMISSION = glow_col * (0.05 + 0.5 * thin * thin * (0.6 + 4.0 * clamp(r1.x + r2.y, 0.0, 0.2) * vis) + 0.45 * fres + 0.25 * turb) * (1.0 - foam) * env + mix(foam_col, vec3(1.0, 0.80, 0.22), foam * foam * 0.6) * foam * (0.6 + 0.8 * foam);
	ROUGHNESS = mix(0.16, 0.85, foam);
	SPECULAR = 0.4;
	METALLIC = 0.0;
	ALPHA = clamp(max(env * (0.36 + 0.34 * steep + 0.3 * fres * wedge), foam * smoothstep(0.0, 0.12, env)), 0.0, 0.95) * u_live;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
