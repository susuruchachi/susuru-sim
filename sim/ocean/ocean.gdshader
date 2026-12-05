shader_type spatial;
render_mode cull_disabled;
// 画質 (0: 低, 1: 中, 2: 高)。ocean.gd が読み込むときに書き換える。
#define QUALITY 1

// 波の形は ocean.gd の _eval() と同じ式 (ゲルストナー波)。どちらかを変えたら両方変えること。
//   元の位置 x0 の水の粒子は  x = x0 + chop·Σ a·d·cos θ,  y = Σ a·sin θ,  θ = k·(d·x0) - ω t + φ
//   ω² = g k (深海の分散関係)。chop = 0 なら普通の正弦波、chop > 0 で波頭が尖り谷が平らになる。
const float GRAVITY = 9.81;
const float EARTH_R = 6371000.0;
uniform vec4 u_waves[8];      // (dir.x, dir.z, k, amp)
uniform float u_phases[8];
uniform int u_count = 0;
uniform float u_time = 0.0;
uniform float u_scale = 1.0;
uniform float u_chop = 0.0;
// 波を付ける範囲 (中心からの半分の幅 [m])。外は平らな遠景の板につながる
uniform float u_patch_half = 300.0;

// 光: 太陽へ向かう向きと、海面に届く太陽光の色 (sky_time.gd から)
uniform vec3 u_sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 u_sun_color = vec3(3.0);
// 水の中で散乱して出てくる光の色 (深い外洋の青)、波頭を透かして見える光の色
uniform vec3 scatter_color : source_color = vec3(0.03, 0.16, 0.26);
uniform vec3 sss_color : source_color = vec3(0.05, 0.42, 0.38);

// 細かいさざ波 (風で立つ、波の物理には効かない短い波): 傾きの分散 (Cox & Munk 1954) のうち
// 上の成分波で表しきれない分。近くは法線マップ、遠くは表面の粗さで表す。
uniform float u_ripple_var = 0.02;
uniform vec2 u_wind_dir = vec2(1.0, 0.0);
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

// 白波: 波の面が縮む所 (ヤコビアン J が小さい = 波頭が急で崩れかけ) に出る。
// しきい値は、白波の面積の割合が風速の観測式 (Monahan & O'Muircheartaigh 1980) に合うよう ocean.gd が決める。
uniform float u_foam_j = -1.0;
uniform float u_foam_band = 0.05;

// 船の航跡: 船が通った点 (x, z, 通った時刻, 速さ) を新しい順に
#if QUALITY == 0
const int TRAIL_MAX = 16;
#elif QUALITY == 1
const int TRAIL_MAX = 32;
#else
const int TRAIL_MAX = 48;
#endif
uniform vec4 u_trail[TRAIL_MAX];
uniform int u_trail_n = 0;
uniform vec4 u_wake_box = vec4(0.0);   // 航跡のある範囲 (min x, min z, max x, max z)
uniform vec2 u_ship_size = vec2(4.0, 12.0); // 船の幅・長さ [m]

varying vec2 v_x0;
varying float v_fade;
#if QUALITY == 0
varying vec3 v_n;
varying float v_j;
varying float v_h;
#endif

// 波の和。fp: 1画素の大きさ [m] (細かすぎて画素に収まらない波は弱め、その分を粗さへ回す)
void waves(vec2 x0, float fp, out float h, out vec2 disp, out vec2 grad, out vec3 jac, out float lost_var) {
	h = 0.0;
	disp = vec2(0.0);
	grad = vec2(0.0);
	jac = vec3(0.0); // (∂Dx/∂x, ∂Dz/∂z, ∂Dx/∂z)
	lost_var = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= u_count) break;
		vec4 w = u_waves[i];
		float k = w.z;
		float a = w.w * u_scale;
		float f = 1.0 - smoothstep(0.5, 1.6, k * fp);
		lost_var += (1.0 - f * f) * 0.5 * a * a * k * k;
		a *= f;
		float omega = sqrt(GRAVITY * k);
		float th = k * (w.x * x0.x + w.y * x0.y) - omega * u_time + u_phases[i];
		float s = sin(th);
		float c = cos(th);
		h += a * s;
		disp += u_chop * a * c * w.xy;
		grad += a * k * c * w.xy;
		float q = u_chop * a * k * s;
		jac -= q * vec3(w.x * w.x, w.y * w.y, w.x * w.y);
	}
}

// 面の向き (ゲルストナー波の接ベクトルの外積) と、面の縮み J
vec3 surface_normal(vec2 grad, vec3 jac, out float j) {
	vec3 tx = vec3(1.0 + jac.x, grad.x, jac.z);
	vec3 tz = vec3(jac.z, grad.y, 1.0 + jac.y);
	j = (1.0 + jac.x) * (1.0 + jac.y) - jac.z * jac.z;
	return normalize(cross(tz, tx));
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 x0 = wp.xz;
	vec2 rel = abs(x0 - MODEL_MATRIX[3].xz);
	// 波を付ける範囲の端で、波を 0 へなめらかに落とす (外の平らな遠景とすき間なくつなぐ)
	v_fade = 1.0 - smoothstep(0.72 * u_patch_half, 0.97 * u_patch_half, max(rel.x, rel.y));
	vec3 p = vec3(x0.x, 0.0, x0.y);
#if QUALITY == 0
	v_n = vec3(0.0, 1.0, 0.0);
	v_j = 1.0;
	v_h = 0.0;
#endif
	if (v_fade > 0.0) {
		float h; vec2 d; vec2 g; vec3 jac; float lv;
		waves(x0, 0.0, h, d, g, jac, lv);
		p += vec3(d.x, h, d.y) * v_fade;
#if QUALITY == 0
		float j;
		v_n = surface_normal(g * v_fade, jac * v_fade, j);
		v_j = j;
		v_h = h * v_fade;
#endif
	}
	// 地球の丸み: カメラから離れるほど海面が下がる (10 km で約 8 m)
	vec2 dc = p.xz - CAMERA_POSITION_WORLD.xz;
	p.y -= dot(dc, dc) / (2.0 * EARTH_R);
	v_x0 = x0;
	VERTEX = p - MODEL_MATRIX[3].xyz;
}

// 航跡の泡と、泡の筋で細かいさざ波が消える「なめらかな帯」
float wake(vec2 p, out float slick) {
	slick = 0.0;
	if (u_trail_n < 2 || p.x < u_wake_box.x || p.y < u_wake_box.y || p.x > u_wake_box.z || p.y > u_wake_box.w) {
		return 0.0;
	}
	float best = 1e9;
	float age = 0.0;
	float spd = 0.0;
	float ahead = 0.0;   // 船の中心より前にある距離 [m] (前は泡が無い)
	for (int i = 0; i < TRAIL_MAX - 1; i++) {
		if (i >= u_trail_n - 1) break;
		vec4 a = u_trail[i];
		vec4 b = u_trail[i + 1];
		vec2 ab = b.xy - a.xy;
		float l2 = max(dot(ab, ab), 1e-4);
		float sr = dot(p - a.xy, ab) / l2;
		float s = clamp(sr, 0.0, 1.0);
		float d = distance(p, a.xy + ab * s);
		if (d < best) {
			best = d;
			age = u_time - mix(a.z, b.z, s);
			spd = mix(a.w, b.w, s);
			ahead = i == 0 ? max(-sr, 0.0) * sqrt(l2) : 0.0;
			if (i == 0 && sr < 0.0) {
				best = abs(dot(p - a.xy, vec2(-ab.y, ab.x))) / sqrt(l2);
			}
		}
	}
	float beam = u_ship_size.x;
	float len = u_ship_size.y;
	float behind = spd * age - ahead;   // 船の中心から後ろへの距離 (前なら負)
	float moving = smoothstep(0.4, 2.0, spd);
	// 船尾の乱流の跡: 船の幅から、ゆっくり (距離の平方根で) 広がる。泡は数十秒残る
	float wt = 0.5 * beam * (1.0 + 0.5 * sqrt(max(behind, 0.0) / beam));
	float turb = (1.0 - smoothstep(0.55 * wt, wt, best)) * exp(-age / 40.0) * moving
		* smoothstep(0.2 * len, 0.5 * len, behind);
	// 船首波の砕けた泡: ケルビン角 19.47° (tan = 0.354) の線に沿って広がる。フルード数が大きいほど強い
	float fn = spd / sqrt(GRAVITY * len);
	float from_bow = behind + 0.5 * len;
	float yk = max(0.5 * beam, from_bow * 0.354) + 0.3;
	float wk = 0.1 * beam + 0.05 * max(behind, 0.0);
	float arm = exp(-pow((best - yk) / wk, 2.0)) * exp(-age / 9.0) * smoothstep(0.12, 0.35, fn) * moving
		* smoothstep(-0.5, 1.0, from_bow);
	slick = (1.0 - smoothstep(wt, 1.8 * wt, best)) * exp(-age / 150.0) * moving * smoothstep(0.0, 0.5 * len, behind);
	return max(turb, 0.85 * arm);
}

void fragment() {
	vec2 x0 = v_x0;
	float fp = max(length(fwidth(x0)), 1e-3);
	float h;
	vec3 n;
	float j;
	float lost_var;
#if QUALITY == 0
	n = normalize(v_n);
	j = v_j;
	h = v_h;
	lost_var = 0.0;
#else
	{
		vec2 d; vec2 g; vec3 jac;
		waves(x0, fp, h, d, g, jac, lost_var);
		n = surface_normal(g, jac, j);
		h *= v_fade;
	}
#endif

	// 航跡
	float slick;
	float wk = wake(x0, slick);

	// さざ波 (2 枚の法線マップを、風の向きにずらしてゆっくり流す)
	vec2 wd = u_wind_dir;
	vec2 wp = vec2(-wd.y, wd.x);
	vec2 uv1 = vec2(dot(x0, wd), dot(x0, wp)) / 6.0 + vec2(u_time * 0.035, 0.0);
	vec2 uv2 = vec2(dot(x0, wp), -dot(x0, wd)) / 2.3 + vec2(u_time * 0.05, u_time * 0.02);
	vec2 s1 = texture(detail_normal, uv1).xy * 2.0 - 1.0;
	vec2 slope = s1.x * wd + s1.y * wp;
#if QUALITY >= 1
	vec2 s2 = texture(detail_normal, uv2).xy * 2.0 - 1.0;
	slope = slope * 0.7 + (s2.y * wd - s2.x * wp) * 0.55;
#endif
#if QUALITY >= 2
	vec2 s3 = texture(detail_normal, x0 / 17.0 + vec2(u_time * 0.02, -u_time * 0.012)).xy * 2.0 - 1.0;
	slope += s3 * 0.5;
#endif
	// さざ波の傾きの分散のうち 4 割 (数十 cm〜数 m の波) を法線マップで、残り (もっと細かい波) を粗さで表す。
	// 法線マップの傾きの標準偏差は約 0.05 (ocean.gd の bump_strength = 3 で計測)
	float calm = 1.0 - 0.85 * slick;
	float rs = sqrt(u_ripple_var * 0.4) / 0.05 * calm;
	// 画素より細かいさざ波は見えないので、その分も粗さへ
	float vis = 1.0 - smoothstep(0.03, 0.4, fp);
	slope *= rs * vis;
	float rough_var = u_ripple_var * calm * (0.6 + 0.4 * (1.0 - vis * vis)) + lost_var + 0.0006;
	n = normalize(n + vec3(-slope.x, 0.0, -slope.y) * n.y);

	// 白波 (波頭の崩れ) と航跡の泡。泡は模様で途切れ途切れにする
	float pat = texture(foam_tex, x0 / 7.0 + vec2(u_time * 0.01, 0.0)).r;
	float pat2 = texture(foam_tex, x0 / 23.0 - vec2(0.0, u_time * 0.006)).r;
	// 崩れている波頭 (濃い泡) と、その後に残る薄い泡
	float cap = smoothstep(u_foam_j + u_foam_band * 0.4, u_foam_j - u_foam_band, j);
	float rest = smoothstep(u_foam_j + u_foam_band * 2.5, u_foam_j, j);
	float lace = pat * 0.65 + pat2 * 0.55;
	float foam = smoothstep(0.0, 0.6, cap * 1.5 - (1.0 - lace) * 1.3) * 0.9 + rest * 0.3 * smoothstep(0.55, 0.9, lace);
	// 航跡の泡は細かく途切れ、泡の下の水は気泡で明るい青緑になる
	float lace_fine = texture(foam_tex, x0 / 2.6 + vec2(0.0, u_time * 0.02)).r;
	float wake_foam = smoothstep(0.0, 0.5, wk * 1.3 - (1.0 - lace_fine * 0.6 - lace * 0.5) * 1.5) * 0.75;
	foam = max(foam, wake_foam);
	// 遠くでは泡の模様は見分けられず、平均の明るさになる
	foam = mix(foam, max(cap * 0.4, wk * 0.5), smoothstep(0.3, 3.0, fp));
	foam = clamp(foam, 0.0, 1.0);

	if (!FRONT_FACING) {
		n = -n;
	}
	vec3 v = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);

	// 波頭を透かして来る光 (太陽の側を見たとき、高い所ほど明るい青緑)
	vec3 sun = normalize(u_sun_dir);
	float toward_sun = pow(clamp(dot(-v, normalize(vec3(sun.x, -0.25, sun.z))), 0.0, 1.0), 3.0);
	float crest = clamp(h * 0.5 + 0.4, 0.0, 1.5);
	float fres = 0.02 + 0.98 * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 5.0);
	vec3 sss = sss_color * u_sun_color * (toward_sun * crest * 0.06 + 0.004 * max(sun.y, 0.0)) * (1.0 - fres);

	// 傾きの分散 m² → GGX の粗さ (α ≈ m, Godot の roughness = √α)
	float rough = sqrt(sqrt(rough_var));

	vec3 water = scatter_color + vec3(0.0, 0.035, 0.035) * wk;
	ALBEDO = mix(water, vec3(0.82, 0.86, 0.88), foam);
	EMISSION = sss * (1.0 - foam);
	ROUGHNESS = mix(clamp(rough, 0.05, 0.75), 0.85, foam);
	// 水の垂直反射率は 2% (F0 = 0.08 × SPECULAR)
	SPECULAR = mix(0.25, 0.4, foam);
	METALLIC = 0.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
