shader_type spatial;
render_mode cull_disabled;
// 画質 (0: 低, 1: 中, 2: 高)。ocean.gd が読み込むときに書き換える。
#define QUALITY 1
// 流氷のある海だけ 1 (ocean.gd の set_ice が書き換える)
#define ICE 0
#if ICE == 1
#include "res://sim/ice/ice_look.gdshaderinc"
#endif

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
// 港・川で波を弱める地図 (Shelter): R = 風浪, G = うねりの倍率。rect = (北西の x, z, 1/幅, 有効なら 1)
uniform sampler2D u_shelter : hint_default_white, filter_linear, repeat_disable;
uniform vec4 u_shelter_rect = vec4(0.0);
// 運河の閘室・湖での弱まり (風浪, うねり)
uniform vec2 u_calm = vec2(1.0);
uniform int u_swell_first = 8;
uniform float u_k_peak = 1.0;
// 波を付ける範囲 (中心からの半分の幅 [m])。外は平らな遠景の板につながる
uniform float u_patch_half = 300.0;
// 広い海面の中心 (船のまわりの細かい海面も、波を弱める範囲を広い海面と同じにする)
uniform vec2 u_main_center = vec2(0.0);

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
// 原点が移った分 (Ocean.geo_rebase)。模様の位置だけに使う
uniform vec2 u_tex_off = vec2(0.0);
uniform vec2 u_tex_off_r = vec2(0.0);   // 同じく、風の向きの軸で測った分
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
// 点ごとの航跡の帯: x = 半幅 [m] (旋回中は船体が掃いた幅), y = 帯の中心から見た船尾の横位置 [m] (進む向きの右が正)
uniform vec4 u_trail_band[TRAIL_MAX];
uniform bool u_trail_live = false;   // 先頭の帯が今の船につながっているか
uniform int u_trail_n = 0;
uniform vec4 u_wake_box = vec4(0.0);   // 航跡のある範囲 (min x, min z, max x, max z)
uniform vec2 u_ship_size = vec2(4.0, 12.0); // 船の幅・長さ [m]
uniform vec4 u_ship_pose = vec4(0.0, 0.0, 0.0, -1.0); // 今の船の x, z と船首の向き x, z
uniform vec2 u_ship_vd = vec2(0.0, -1.0);  // 今の船の進む向き
uniform float u_wake_life = 75.0;   // 航跡の泡が消えきるまでの時間 [s]

// 荒れた海で船首が両舷へ押し出す砕け波 (hull_wash.gd)。塊の高さ [m] を新しい順に (x = 左舷, y = 右舷)
#if QUALITY == 0
const int WASH_MAX = 24;
#elif QUALITY == 1
const int WASH_MAX = 32;
#else
const int WASH_MAX = 48;
#endif
uniform vec2 u_wash[WASH_MAX];
uniform vec4 u_wash_k = vec4(1.0);     // (2 番目の値の古さ [s], 間隔 [s], 広がりの時定数 [s], 喫水 [m])
uniform float u_wash_bow = 6.0;        // 船の中心から船首まで [m]
uniform bool u_wash_on = false;

// 船のまわりの細かい海面 (u_is_near = true) と、広い海面が描かない四角
uniform bool u_is_near = false;
uniform vec4 u_near_rect = vec4(0.0);
uniform float u_coarse_step = 3.0;
// 船体から出る波の源 (喫水線を角度で分けた区間ごと、hull_water_fx.gd が計算)
//   a = (x, z, 盛り上がり[m], 広がり[m]), b = (外向きの水平な向き x, z, 泡, 0)
#if QUALITY == 0
const int SRC_MAX = 16;
#elif QUALITY == 1
const int SRC_MAX = 24;
#else
const int SRC_MAX = 32;
#endif
uniform vec4 u_src_a[SRC_MAX];
uniform vec4 u_src_b[SRC_MAX];
uniform int u_src_n = 0;
uniform vec2 u_flow = vec2(0.0);   // 船の水平速度 [m/s]
uniform float u_near_cell = 0.5;   // 細かい海面の格子の間隔 [m]
uniform float u_spin = 0.0;        // 船の回頭の角速度 (上向き軸まわり) [rad/s]
uniform vec2 u_spin_center = vec2(0.0);   // 回る中心 (重心) の x, z

// スクリューの噴流の沸き立ちと、海底から巻き上がった濁り (prop_wash.gd)
const int JET_MAX = 6;
uniform vec4 u_jet_a[JET_MAX];     // (x, z, 向き x, z)
uniform vec4 u_jet_b[JET_MAX];     // (直径, 長さ, 強さ, 流れた距離)
uniform int u_jet_n = 0;
uniform vec4 u_jet_box = vec4(0.0);
#if QUALITY == 0
const int MUD_MAX = 12;
#elif QUALITY == 1
const int MUD_MAX = 18;
#else
const int MUD_MAX = 24;
#endif
uniform vec4 u_mud[MUD_MAX];       // (x, z, 半径, 濃さ) 新しい順
uniform int u_mud_n = 0;
uniform vec4 u_mud_box = vec4(0.0);

// 噴射・プロペラの風で凹んだ所 (water_blast.gd)
const int DENT_MAX = 5;
uniform vec4 u_dent[DENT_MAX * 3]; // 1 か所につき (x, z, 半径, 深さ), (しぶきの強さ, さざ波の高さ, 波数, 位相), (谷の向き x, z, 長さの半分, 通り過ぎた跡の割合)
uniform int u_dent_n = 0;
#if QUALITY == 0
const int DENT_MARKS = 6;
#elif QUALITY == 1
const int DENT_MARKS = 9;
#else
const int DENT_MARKS = 12;
#endif
uniform vec4 u_dent_mark[DENT_MARKS];  // 通った跡の泡 (x, z, 半径, 濃さ) 新しい順
uniform int u_dent_mark_n = 0;
uniform vec4 u_dent_box = vec4(0.0);

// 目が水中にあるとき: 水面の裏側に見える空の色 (真上と地平線)
uniform bool u_under = false;
uniform vec3 u_air_zenith = vec3(0.3);
uniform vec3 u_air_horizon = vec3(0.5);
#include "res://sim/env/underwater.gdshaderinc"

// 水中から見た水面の裏側。真上から 48.6° までは屈折して空が見え (スネルの窓)、その外は全反射で水の色が映る
vec3 from_below(vec3 d, vec3 n, float foam, float bubble) {
	vec3 refl = water_radiance(reflect(d, n));
	vec3 t = refract(d, n, 1.333);
	vec3 col = refl;
	if (dot(t, t) > 0.0) {
		float ct = clamp(-dot(t, n), 0.0, 1.0);
		float f = 0.02 + 0.98 * pow(1.0 - ct, 5.0);
		vec3 air = mix(u_air_horizon, u_air_zenith, sqrt(clamp(t.y, 0.0, 1.0)));
		float s = max(dot(t, normalize(u_sun_dir)), 0.0);
		air += u_sun_color * (pow(s, 60.0) * 0.6 + pow(s, 900.0) * 12.0);
		col = mix(air, refl, f);
	}
	// 泡は光を散らして通すので、裏からは白く濁って見える
	return mix(col, uw_up * 1.6 + uw_sun_c * 0.1, clamp(foam * 0.8 + bubble * 0.5, 0.0, 0.9));
}

varying vec2 v_x0;
varying float v_fade;
varying vec2 v_pxz;   // 動いた後の水平位置
varying float v_nb;   // 船のまわりの波を効かせる割合 (細かい海面の端で 0)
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
	vec2 sh = vec2(1.0);
	if (u_shelter_rect.w > 0.5) {
		vec2 uv = (x0 - u_shelter_rect.xy) * u_shelter_rect.z;
		if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
			sh = textureLod(u_shelter, uv, 0.0).rg;
		}
	}
	sh *= u_calm;
	for (int i = 0; i < 8; i++) {
		if (i >= u_count) break;
		vec4 w = u_waves[i];
		float k = w.z;
		float a = w.w * u_scale;
		// 港・川: 風浪は吹送距離が短く長い成分ほど弱い (Ocean._set_mult と同じ式)、うねりは回り込んだ分だけ
		a *= i >= u_swell_first ? sh.y : min(1.0, sh.x * sqrt(k / u_k_peak));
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

// 広い海面の端で波を 0 へ落とす割合 (1 = そのまま)
float patch_fade(vec2 x0) {
	vec2 rel = abs(x0 - u_main_center);
	return 1.0 - smoothstep(0.72 * u_patch_half, 0.97 * u_patch_half, max(rel.x, rel.y));
}

bool in_box(vec2 p, vec4 b) {
	return p.x > b.x && p.y > b.y && p.x < b.z && p.y < b.w;
}

// 谷の真ん中の線から p への差 (丸い穴なら中心から)。t = 線に沿った位置
vec2 dent_from(vec2 p, vec4 a, vec4 c, out float t) {
	vec2 d = p - a.xy;
	t = clamp(dot(d, c.xy), -c.z, c.z);
	return d - c.xy * t;
}

// 谷に沿った深さの変わり方。water_blast.gd の along() と同じ式
float dent_along(float t, float b, vec4 c) {
	if (c.z < 0.01) return 1.0;
	float u = t / c.z * 0.5 + 0.5;
	float k = mix(mix(1.0, 0.3, smoothstep(0.1, 1.0, u)), smoothstep(-0.15, 0.3, u) * mix(1.0, -0.3, smoothstep(0.35, 0.95, u)), c.w);
	return mix(1.0, k, clamp(c.z / b, 0.0, 1.0));
}

// 噴射で凹んだ水面の高さ [m]: 真ん中の穴、押しのけられて盛り上がった縁、外へ走る輪の波。
// cell = 格子の間隔 (格子に収まらない細かい輪は描かない)
float dent_height(vec2 p, float cell) {
	float h = 0.0;
	for (int i = 0; i < DENT_MAX; i++) {
		if (i >= u_dent_n) break;
		vec4 a = u_dent[i * 3];
		vec4 b = u_dent[i * 3 + 1];
		vec4 c = u_dent[i * 3 + 2];
		float t;
		vec2 d = dent_from(p, a, c, t);
		float r = length(d);
		if (r > a.z * 7.0 + 3.0) continue;
		// 縁は丸くなく、いつも崩れて揺れている
		float th = r > 1e-3 ? atan(dot(d, vec2(-c.y, c.x)), dot(d, c.xy)) : 0.0;
		float s = t / a.z;
		float q = r / a.z;
		float ql = q * (1.0 + smoothstep(0.3, 1.2, q) * (0.07 * sin(3.0 * th + s * 1.9 + u_time * 2.1) + 0.05 * sin(7.0 * th + s * 4.3 - u_time * 3.3) + 0.03 * sin(13.0 * th + s * 7.9 + u_time * 4.7)));
		float lip = (ql - 1.65) / 0.45;
		h += a.w * dent_along(t, a.z, c) * (0.24 * exp(-lip * lip) - exp(-ql * ql));
		float fit = smoothstep(2.0, 4.0, 6.2832 / (b.z * max(cell, 1e-3)));
		h += b.y * fit * smoothstep(0.9, 1.7, q) * exp(-max(q - 1.7, 0.0) * 0.7) * (1.0 - smoothstep(5.0, 7.0, q))
			* cos(b.z * r - b.w + 0.5 * sin(5.0 * th + s + u_time));
	}
	return h;
}

// 噴射で砕けた水の泡。x = 今吹いている所 (外へ走る筋)、y = 通った跡。ruffle = 風で毛羽立つ割合
vec2 dent_foam(vec2 p, vec2 pt, float fp, out float ruffle) {
	ruffle = 0.0;
	float now = 0.0;
	for (int i = 0; i < DENT_MAX; i++) {
		if (i >= u_dent_n) break;
		vec4 a = u_dent[i * 3];
		float k = u_dent[i * 3 + 1].x;
		vec4 c = u_dent[i * 3 + 2];
		float t;
		vec2 d = dent_from(p, a, c, t);
		float q = length(d) / a.z;
		if (q > 7.0) continue;
		float th = atan(dot(d, vec2(-c.y, c.x)), dot(d, c.xy)) / 6.2832;
		// 谷の壁の筋は、外へ行くほど下流へ流される
		float s = 0.0;
		if (c.z > 0.01) {
			s = t / a.z - 0.9 * q * min(c.z / a.z, 1.0);
			th = -abs(th);     // 左右の壁で同じ向きに (下流へ) 流す
		}
		// 角度の継ぎ目で模様が切れないよう、画像の細かさは自分で決める
		float lod = clamp(log2(max(fp / a.z * 40.0, 1.0)), 0.0, 6.0);
		float n1 = textureLod(foam_tex, vec2(th * 3.0 + s * 0.23, q * 0.10 - u_time * 0.22), lod).r;
		float n2 = textureLod(foam_tex, vec2(th * 7.0 + s * 0.51 + 0.3, q * 0.22 - u_time * 0.37), lod).r;
		float n = n1 * 0.55 + n2 * 0.45;
		float reach = 1.8 + 3.2 * k;
		float cover = sqrt(k) * (mix(0.22, 0.0, clamp(c.z / a.z, 0.0, 1.0)) + 0.78 * smoothstep(0.5, 1.4, q)) * (1.0 - smoothstep(0.35 * reach, 1.25 * reach, q));
		now = max(now, smoothstep(0.62 - 0.6 * cover, 0.95 - 0.6 * cover, n) * smoothstep(0.0, 0.12, cover));
		ruffle = max(ruffle, smoothstep(0.0, 0.05, k) * (1.0 - smoothstep(3.0, 6.5, q)));
	}
	float old = 0.0;
	float n0 = texture(foam_tex, pt / 19.0 + 0.21).r;
	for (int i = 0; i < DENT_MARKS; i++) {
		if (i >= u_dent_mark_n) break;
		vec4 a = u_dent_mark[i];
		float m = a.w * (1.0 - smoothstep(0.35, 1.3, distance(p, a.xy) / a.z + 0.8 * (0.35 - n0)));
		if (i + 1 < u_dent_mark_n && i + 1 < DENT_MARKS) {
			vec4 b = u_dent_mark[i + 1];
			vec2 ab = b.xy - a.xy;
			float s = clamp(dot(p - a.xy, ab) / max(dot(ab, ab), 1e-3), 0.0, 1.0);
			m = max(m, min(a.w, b.w) * (1.0 - smoothstep(0.35, 1.3, distance(p, a.xy + ab * s) / mix(a.z, b.z, s) + 0.8 * (0.35 - n0))));
		}
		old = max(old, m);
	}
	return vec2(now, old);
}

// 元の位置 x0 の水面の点 (広い海面の格子の点と同じ計算。端で波を弱めるのも同じ)
vec3 surf(vec2 x0) {
	float h; vec2 d; vec2 g; vec3 jac; float lv;
	waves(x0, 0.0, h, d, g, jac, lv);
	vec3 p = vec3(x0.x, 0.0, x0.y) + vec3(d.x, h, d.y) * patch_fade(x0);
	if (u_dent_n > 0 && in_box(p.xz, u_dent_box)) {
		p.y += dent_height(p.xz, u_coarse_step) * patch_fade(x0);
	}
	return p;
}

// 船体が押しのけた水の盛り上がり (へこみ) を、喫水線の区間ごとのなめらかな山の和で表す。
// 船が進むと山は後ろへ引き伸ばされ、船首から斜め後ろへ流れる波になる。
// 戻り値: x = 高さ [m], yz = 傾き (∂/∂x, ∂/∂z), w = 泡。disp = 船首の波の頂の外への傾き出し [m]
vec4 hullfx(vec2 p, out vec2 disp) {
	disp = vec2(0.0);
	float sw = 0.0;
	float h = 0.0;
	vec2 g = vec2(0.0);
	float f = 0.0;
	for (int i = 0; i < SRC_MAX; i++) {
		if (i >= u_src_n) break;
		vec4 a = u_src_a[i];
		vec4 b = u_src_b[i];
		// 源の所で船体が水に対して動く速さ (船の速さ + 回頭の分)。旋回中の船尾は外へ滑るので、
		// 船尾の泡は船尾の通り道に沿って伸びる (船の中心の速さで伸ばすと、船尾から真後ろへ別の筋ができる)
		vec2 rc = a.xy - u_spin_center;
		vec2 lv = u_flow + u_spin * vec2(rc.y, -rc.x);
		float spd = length(lv);
		vec2 fd = spd > 0.05 ? lv / spd : vec2(0.0);
		// 山は船体に沿って a.w、船体から外へ b.w の広がりを持つ楕円
		float ell = a.w;
		float elln = b.w;
		vec2 n = b.xy;
		vec2 t = vec2(-n.y, n.x);
		// 山の中心は船体から外へ少しずらす (前へはずらさない: 船首の山が船首より前へ出ないように)
		vec2 ofs = n * (0.15 * elln);
		ofs -= fd * max(dot(ofs, fd), 0.0);
		vec2 r = p - (a.xy + ofs);
		// 後ろ側は、速いほど長く伸びる (伸ばすのは船の長さの半分ほどまで)。
		// 前を向いた所 (船首) の山は、船首波としてケルビン角 (tan = 0.354) で斜め外へ広がる
		// 前を向いた所 (船首) の山は船体の線 (後ろ向きの接線) に沿って伸ばす。ケルビン角で外へ開くと、
		// 細い船首では船体から離れて浮いて見えた。船首より後ろの斜めの波は航跡 (wake) の側で描く
		vec2 tb = dot(t, fd) >= 0.0 ? t : -t;
		// 丸い・太い船首では船首の区間の接線が流れに対して大きく開き、山がそのまま斜め外へ船の長さの
		// 半分ほど伸びて、高いギザギザの壁になっていた。伸ばす向きは流れから 17° (tan 0.3) までに抑える
		vec2 fp = vec2(-fd.y, fd.x);
		float tc = max(dot(tb, fd), 1e-3);
		tb = normalize(fd + fp * clamp(dot(tb, fp) / tc, -0.3, 0.3));
		float fw = smoothstep(0.05, 0.3, dot(n, fd));
		vec2 sd = spd > 0.05 ? normalize(mix(fd, tb, fw) + n * (0.06 * fw)) : vec2(0.0);
		float al = dot(r, sd);
		vec2 rr = r;
		if (al < 0.0) {
			float st = (1.0 - 1.0 / (1.0 + 0.6 * spd)) * min(1.0, 0.5 * u_ship_size.y / max(-al, 1.0));
			rr = r - sd * al * st;
		} else if (spd > 0.05) {
			// 前側は短く: 船首の前で水が盛り上がり始めるのは、波長 (2πU²/g) のごく一部の所から
			float lf = 0.5 + 0.15 * spd * spd / 9.81;
			float c = max(1.0, max(ell, elln) / lf);
			rr = r + sd * al * (c - 1.0);
		}
		float rn = dot(rr, n);
		float rt = dot(rr, t);
		// 船首の波は、船体から薄くめくれ上がる皮のように: 外への幅を狭くし、断面を丸い山ではなく
		// 頂の尖った形 (exp(-|x|)) にする。頂は外へ少し傾き出す (vertex で横にずらす)
		// 船首の波は後ろへ伸びた先ほど低く、なだらかに (源から船の長さの 0.12 倍ほどで弱まる)。
		// 頂の尖りは海面の格子より細くしない (細いと格子の三角がのこぎり歯のように見えた)
		float back = max(-al, 0.0);
		float decay = mix(1.0, exp(-back / max(0.12 * u_ship_size.y, 1.0)), fw);
		float en = max(elln * mix(1.0, 0.65, fw) * (1.0 + fw * back / max(0.1 * u_ship_size.y, 1.0)), 1.6 * u_near_cell);
		float g1 = exp(-rn * rn / (en * en));
		// 高い山ほど裾を広く (外側の面の傾きがおよそ 60° を超える水の壁にしない)
		float ec = max(0.5 * en, 0.45 * max(a.z, 0.0));
		float g2 = exp(-abs(rn) / ec);
		float wn = mix(g1, g2, fw);
		float dwn = mix(-2.0 * rn / (en * en) * g1, -sign(rn) / ec * g2, fw);
		float et = exp(-rt * rt / (ell * ell));
		float w = wn * et * decay;
		h += a.z * w;
		g += a.z * decay * (n * dwn * et + t * wn * (-2.0 * rt / (ell * ell)) * et);
		// 船首の山は頂だけでなく外側の面も、崩れ落ちる水で白い
		// (後ろへ伸びた先では山ほど幅を広げない。広げると船の幅の半分ほどが一面の白になる)
		float ef = max(1.1 * elln + 0.09 * back, u_near_cell);
		f += b.z * max(w, 0.8 * fw * exp(-rn * rn / (ef * ef)) * et * decay);
		// (傾き出しの傾きが大きいと海面の格子が折り返して裏が見えるので、頂の尖りの幅で抑える)
		disp += n * (fw * min(0.5 * max(a.z, 0.0), 0.15 * ec) * w);
		sw += w;
	}
	float nrm = 1.0 / max(1.0, sw);
	disp *= nrm;
	return vec4(h * nrm, g * nrm, min(f * nrm, 1.0));
}

// t 秒前に船首が押し出した塊の高さ [m]
vec2 wash_at(float t) {
	if (t <= 0.0) return vec2(0.0);
	float f = t < u_wash_k.x ? t / u_wash_k.x : 1.0 + (t - u_wash_k.x) / u_wash_k.y;
	int i = int(f);
	if (i >= WASH_MAX - 1) return vec2(0.0);
	return mix(u_wash[i], u_wash[i + 1], f - float(i)) * (1.0 - smoothstep(0.7, 1.0, f / float(WASH_MAX - 1)));
}

// 塊の境目は進む向きに直角なまっすぐな帯にせず、外ほど後ろへ流し、でこぼこに崩す (ずらす時間 [s])
float wash_skew(float y, float spd, float pn) {
	return (pn - 0.3) * 0.7 * u_wash_k.z - 0.45 * max(y - 0.5 * u_ship_size.x, 0.0) / max(spd, 1.0);
}

// 砕け波の形。t = 船首が通ってからの時間 [s], s = 船首からの距離 [m], y = 航跡の中心からの距離 [m],
// pn = 先端のでこぼこ (0〜1), cell = 描ける細かさ [m]。戻り値 x = 高さ [m], y = 泡が覆う割合
vec2 wash_shape(float t, float s, float y, float h, float pn, float cell) {
	if (h < 0.01) return vec2(0.0);
	float tau = u_wash_k.z;
	float hb = 1.0 - min(s / (0.3 * u_ship_size.y), 1.0);
	hb = 0.5 * u_ship_size.x * (1.0 - hb * hb);
	float reach = 0.9 * sqrt(GRAVITY * h) * tau * (1.0 - exp(-t / tau));
	float d = y - hb - reach * (0.62 + 1.1 * pn);
	// 先端は外側が急で、内側は長い坂。先端のすぐ内側は少しへこむ
	float wo = max(0.8 * h, 1.2 * cell);
	float wi = max(2.6 * h, 2.0 * cell);
	float w = d > 0.0 ? wo : wi;
	float up = exp(-d * d / (w * w));
	float hollow = exp(-pow((d + 2.6 * wi) / (1.6 * wi), 2.0));
	float grow = smoothstep(0.0, 0.25 * tau, t);
	float ht = h * grow * exp(-t / (1.3 * tau)) * (1.0 * up - 0.2 * hollow);
	// 泡は大きな塊ほど濃く、長く残る。先端がいちばん白く、内側は網目にほどけていく
	float amount = smoothstep(0.02, 0.15, h / u_wash_k.w) * exp(-t / (1.4 * tau + 4.0 * h));
	float inside = 1.0 - smoothstep(-0.8 * wo, 0.9 * wo, d);
	float front = exp(-max(-d, 0.0) / (3.0 * wi)) * exp(-t / (1.5 * tau));
	return vec2(ht, amount * inside * mix(0.8, 1.0, front) * smoothstep(0.0, 0.1 * tau, t));
}

// 先端のでこぼこ: 大きなうねりと細かいちぎれ。水に張りついた模様なので船と一緒には動かない
float wash_ragged(vec2 p) {
	float sz = max(u_ship_size.x, 3.0);
	vec2 q = p + u_tex_off;
	return textureLod(foam_tex, q / (sz * 9.0) + 0.17, 3.0).r * 0.6 + textureLod(foam_tex, q / (sz * 3.1) + 0.4, 2.0).r * 0.4;
}

// 頂点用: いちばん近い航跡の区間から砕け波の高さを出す (船のまわりの細かい海面だけなので、新しい点だけ見る)
float wash_height(vec2 p) {
	if (!u_wash_on || !u_trail_live || u_trail_n < 2 || !in_box(p, u_wake_box)) return 0.0;
	float best = 1e9;
	float t = 0.0;
	float s = 0.0;
	float lat = 0.0;
	float bw = 0.0;
	float sp = 1.0;
	for (int i = 0; i < 12; i++) {
		if (i >= u_trail_n - 1 || u_trail_band[i].w > 0.5) break;
		vec4 a = u_trail[i];
		vec4 b = u_trail[i + 1];
		vec2 ab = b.xy - a.xy;
		float l2 = max(dot(ab, ab), 1e-4);
		vec2 dir = l2 > 1e-2 ? ab / sqrt(l2) : -u_ship_vd;
		float k = clamp(dot(p - a.xy, ab) / l2, 0.0, 1.0);
		float fwd = i == 0 ? max(-dot(p - a.xy, dir), 0.0) : 0.0;
		float d = fwd > 0.0 ? abs(dot(p - a.xy, vec2(dir.y, -dir.x))) : distance(p, a.xy + ab * k);
		if (d < best) {
			best = d;
			float spd = max(mix(a.w, b.w, k), 0.5);
			sp = spd;
			s = mix(u_trail_band[i].z, u_trail_band[i + 1].z, k) + u_wash_bow - fwd;
			t = u_time - mix(a.z, b.z, k) + (u_wash_bow - fwd) / spd;
			lat = dot(p - a.xy, vec2(dir.y, -dir.x));
			bw = mix(u_trail_band[i].x, u_trail_band[i + 1].x, k) - 0.5 * u_ship_size.x;
		}
	}
	if (t <= 0.0) return 0.0;
	float pn = wash_ragged(p);
	vec2 hh = wash_at(max(t + wash_skew(best - bw, sp, pn), 0.01));
	return wash_shape(t, s, best - bw, lat > 0.0 ? hh.y : hh.x, pn, u_near_cell).x;
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 x0 = wp.xz;
	// 波を付ける範囲の端で、波を 0 へなめらかに落とす (外の平らな遠景とすき間なくつなぐ)
	v_fade = patch_fade(x0);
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
	// (細かい海面は、波を付ける範囲の外にはみ出していても凹ませる。端は下で広い海面の形に合わせる)
	if (u_dent_n > 0 && (u_is_near || v_fade > 0.0) && in_box(p.xz, u_dent_box)) {
		p.y += dent_height(p.xz, u_is_near ? u_near_cell : u_coarse_step) * (u_is_near ? 1.0 : v_fade);
	}
	v_nb = 0.0;
	if (u_is_near) {
		// 端から粗い格子 2 つ分の幅で、広い海面の格子 (四隅の点の間を直線で結んだ形) へなめらかに合わせる
		vec2 lo = x0 - u_near_rect.xy;
		vec2 hi = u_near_rect.zw - x0;
		float ed = min(min(lo.x, lo.y), min(hi.x, hi.y));
		float b = smoothstep(0.0, 2.0 * u_coarse_step, ed);
		if (b < 1.0) {
			float st = u_coarse_step;
			vec2 c0 = floor(x0 / st + 1e-4) * st;
			vec2 f = clamp((x0 - c0) / st, 0.0, 1.0);
			vec3 cs = mix(mix(surf(c0), surf(c0 + vec2(st, 0.0)), f.x),
				mix(surf(c0 + vec2(0.0, st)), surf(c0 + vec2(st, st)), f.x), f.y);
			p = mix(cs, p, b);
		}
		vec2 hd;
		p.y += (hullfx(p.xz, hd).x + wash_height(p.xz)) * b;
		p.xz += hd * b;
		v_nb = b;
	}
	v_pxz = p.xz;
	// 地球の丸み: カメラから離れるほど海面が下がる (10 km で約 8 m)
	vec2 dc = p.xz - CAMERA_POSITION_WORLD.xz;
	p.y -= dot(dc, dc) / (2.0 * EARTH_R);
	v_x0 = x0;
	VERTEX = p - MODEL_MATRIX[3].xyz;
}

// 航跡の帯 1 本ぶん (航跡の点の列のうち、p にいちばん近い区間ひとつ) の泡と、なめらかな帯の強さ
float wake_pass(vec2 p, float best, float age, float spd, float ahead, float lat, vec3 band, bool live, float over, out float sl) {
	float beam = u_ship_size.x;
	float len = u_ship_size.y;
	float behind = spd * age - ahead;   // 泡や波が広がった度合い: その場所を通ってから船が進むはずの距離
	// 帯の新しい端 (船の中心) から帯に沿って測った距離。船が急に止まっても増えないので、
	// 「船尾より後ろだけ」の判定はこちらで行う (時刻から測ると、止まった船の前まで泡や波が出た)
	float path = band.z - ahead;
	// 古くなるにつれてなめらかに 0 へ (点を捨てる前に必ず消えきる)
	float moving = smoothstep(0.4, 2.0, spd) * (1.0 - smoothstep(0.45 * u_wake_life, 0.95 * u_wake_life, age));
	// 船尾の乱流の跡: 船体が掃いた幅 (直進なら船の幅) から、ゆっくり (距離の平方根で) 広がる。泡は数十秒残る。
	// 旋回中の太い帯のうち、プロペラと舵の乱れが通った船尾側がいちばん濃く、船首側 (船体が横に
	// 押しのけた水) は少し薄い
	// 乱流の航跡の幅は船の後ろの距離の 1/4〜1/5 乗くらいで広がる (遠方では x^(1/5): 船の航跡の
	// 観測・理論。平方根で広げると数 L 後ろで実物より 1.5 倍ほど太かった)
	// 船体のすぐ後ろでは、帯の始まりを今の船体の線 (斜航中は斜め) に合わせる。
	// 帯の点の時刻から測ると、始まりが進む向きに直角な切り口になり、船体の角度に沿わず途切れて見えた。
	// 帯の横位置 lat で船体が掃く範囲 (幅 ± 船幅/2) のうち、いちばん後ろの船体の点から後ろへ測る
	vec2 rel = p - u_ship_pose.xy;
	vec2 vside = vec2(-u_ship_vd.y, u_ship_vd.x);
	float r_al = dot(rel, u_ship_vd);
	float r_lat = dot(rel, vside);
	float hk = dot(u_ship_pose.zw, vside);
	hk = abs(hk) < 1e-3 ? (hk < 0.0 ? -1e-3 : 1e-3) : hk;
	float ha = dot(u_ship_pose.zw, u_ship_vd);
	float hw = 0.5 * beam * max(abs(ha), 0.3);
	float s1 = clamp((r_lat - hw) / hk, -0.5 * len, 0.5 * len);
	float s2 = clamp((r_lat + hw) / hk, -0.5 * len, 0.5 * len);
	float behind_hull = min(s1 * ha, s2 * ha) - r_al;
	// 切れた帯 (衝突や停止で終わった帯) は、終わったときの船尾の所から後ろだけ。今の船の向きには合わせない。
	// 端は四角い切り口にならないよう丸め、時間とともにぼかす
	float start = live ? max(smoothstep(0.0, 0.15 * len, behind_hull), smoothstep(1.0 * len, 1.5 * len, path))
		: smoothstep(0.5 * len, (0.65 + 0.35 * min(age / 8.0, 1.0)) * len, path - 0.6 * best * best / max(band.x, 1.0));
	float spread = 0.3 * beam * (pow(max(behind / beam, 1.0), 0.25) - 1.0);
	float wt = band.x + spread;
	float near_stern = 1.0 - smoothstep(0.5 * beam + spread, beam + 2.0 * spread, abs(lat - band.y));
	float turb = (1.0 - smoothstep(wt - 0.45 * (0.5 * beam + spread), wt, best)) * exp(-age / 40.0) * moving
		* start * mix(0.3, 1.0, max(near_stern, smoothstep(0.5 * len, 2.0 * len, behind)));
	// 船首波の砕けた泡: ケルビン角 19.47° (tan = 0.354) の線に沿って広がる。フルード数が大きいほど強い
	float fn = spd / sqrt(GRAVITY * len);
	// 船体の横の泡は船体の形から (hullfx)。ここでは船尾より後ろだけ
	float from_bow = behind + 0.5 * len;
	float yk = from_bow * 0.354 + 0.3;
	float wk = 0.05 * beam + 0.02 * max(behind, 0.0);
	// (帯が船の幅より太いときは、帯の縁から測る)
	float arm = exp(-pow((best - (band.x - 0.5 * beam) - yk) / wk, 2.0)) * exp(-age / 9.0) * smoothstep(0.12, 0.35, fn) * moving
		* smoothstep(0.3 * len, 0.7 * len, path) * exp(-pow(over / (0.25 * len), 2.0));
	sl = (1.0 - smoothstep(wt, 1.8 * wt, best)) * exp(-age / 150.0) * moving * start;
	return max(turb, 0.85 * arm);
}

// 航跡の帯 1 本ぶんの砕け波。ws = (泡の割合, 高さ, 傾き x, z)。泡の濃いほうを残す
void wash_pass(vec2 p, float best, float age, float spd, float ahead, float lat, vec3 band, float over, vec2 dir, float fp, inout vec4 ws) {
	if (!u_wash_on || spd < 0.5) return;
	float lead = (u_wash_bow - ahead) / spd;
	float t = age + lead;
	if (t <= 0.0) return;
	float s = band.z + u_wash_bow - ahead;
	float y = best - (band.x - 0.5 * u_ship_size.x);
	float pn = wash_ragged(p);
	float th = max(t + wash_skew(y, spd, pn), 0.01);
	pn += 0.22 * (texture(foam_tex, (p + u_tex_off) / (0.55 * max(u_ship_size.x, 3.0))).r - 0.3);
	vec2 hh = wash_at(th);
	float h = lat > 0.0 ? hh.y : hh.x;
	if (h < 0.01) return;
	float cell = max(0.5, fp);
	vec2 c = wash_shape(t, s, y, h, pn, cell);
	c.y *= exp(-pow(over / (0.25 * u_ship_size.y), 2.0));
	if (c.y <= ws.x) return;
	// 傾き: 横は形の差分、前後は時間の差分 (帯が斜めなので効く)
	float e = max(0.5, 0.25 * h);
	float gy = (wash_shape(t, s, y + e, h, pn, cell).x - c.x) / e;
	vec2 h2 = wash_at(th + e / spd);
	float gs = (wash_shape(t + e / spd, s + e, y, lat > 0.0 ? h2.y : h2.x, pn, cell).x - c.x) / e;
	vec2 g = vec2(dir.y, -dir.x) * sign(lat) * gy + dir * gs;
	ws = vec4(c.y, c.x, g);
}

// 航跡の泡と、泡の筋で細かいさざ波が消える「なめらかな帯」
// 旋回で自分の航跡を横切ると、p の近くを航跡が 2 回以上通る。いちばん近い区間ひとつだけで決めると、
// 新しい帯と古い帯の真ん中で年齢・幅・向きがいきなり入れ替わり、帯がまっすぐ切れて見えた。
// 点の列に沿って距離が極小になる区間 (= 航跡が p のそばを通るたび) ごとに強さを出し、いちばん強いものを使う
float wake(vec2 p, float fp, out float slick, out vec2 wdir, out vec4 ws) {
	ws = vec4(0.0);
	slick = 0.0;
	wdir = vec2(1.0, 0.0);
	if (u_trail_n < 2 || p.x < u_wake_box.x || p.y < u_wake_box.y || p.x > u_wake_box.z || p.y > u_wake_box.w) {
		return 0.0;
	}
	float res = 0.0;
	float prev_d = 1e9;
	bool pend = false;
	float best = 1e9;
	float age = 0.0;
	float spd = 0.0;
	float ahead = 0.0;   // 船の中心より前にある距離 [m] (前は泡が無い)
	float lat = 0.0;     // 帯の中心からの横位置 (進む向きの右が正)
	vec3 band = vec3(0.5 * u_ship_size.x, 0.0, 0.0);
	bool live = u_trail_live;
	float over = 0.0;    // 帯の古い端よりさらに後ろへ外れた距離 (端を回り込む輪を描かないため)
	vec2 cdir = vec2(1.0, 0.0);
	for (int i = 0; i < TRAIL_MAX - 1; i++) {
		if (i >= u_trail_n - 1) break;
		if (u_trail_band[i].w > 0.5) {
			// 帯の切れ目: ここまでの極小を数え、次の帯は初めから探す
			if (pend) {
				float sl;
				float w = wake_pass(p, best, age, spd, ahead, lat, band, live, over, sl);
				wash_pass(p, best, age, spd, ahead, lat, band, over, cdir, fp, ws);
				if (w > res) { res = w; wdir = cdir; }
				slick = max(slick, sl);
			}
			pend = false;
			prev_d = 1e9;
			live = false;
			continue;
		}
		vec4 a = u_trail[i];
		vec4 b = u_trail[i + 1];
		vec2 ab = b.xy - a.xy;
		float l2 = max(dot(ab, ab), 1e-4);
		// 点を残した直後は区間の長さがほぼ 0 なので、今の船の進む向きを使う
		vec2 dir = l2 > 1e-2 ? ab / sqrt(l2) : -u_ship_vd;
		float sr = dot(p - a.xy, ab) / l2;
		float s = clamp(sr, 0.0, 1.0);
		float d = distance(p, a.xy + ab * s);
		float fwd = i == 0 && live ? max(-dot(p - a.xy, dir), 0.0) : 0.0;
		if (fwd > 0.0) {
			d = abs(dot(p - a.xy, vec2(dir.y, -dir.x)));
		}
		// 距離が増えはじめたら、ひとつ前までの極小を 1 本の帯として数える
		if (pend && d > prev_d + 1e-3) {
			float sl;
			float w = wake_pass(p, best, age, spd, ahead, lat, band, live, over, sl);
			wash_pass(p, best, age, spd, ahead, lat, band, over, cdir, fp, ws);
			if (w > res) { res = w; wdir = cdir; }
			slick = max(slick, sl);
			pend = false;
		}
		if (!pend && d < prev_d) {
			pend = true;
			best = 1e9;
		}
		if (pend && d <= best) {
			best = d;
			age = u_time - mix(a.z, b.z, s);
			spd = mix(a.w, b.w, s);
			ahead = fwd;
			over = u_trail_band[i + 1].w > 0.5 ? max(sr - 1.0, 0.0) * sqrt(l2) : 0.0;
			cdir = dir;
			// ab は新しい点から古い点 (後ろ) へ向くので、進む向きの右は (ab.y, -ab.x)
			lat = dot(p - a.xy, vec2(dir.y, -dir.x));
			band = mix(u_trail_band[i].xyz, u_trail_band[i + 1].xyz, s);
		}
		prev_d = d;
	}
	if (pend) {
		float sl;
		float w = wake_pass(p, best, age, spd, ahead, lat, band, live, over, sl);
		wash_pass(p, best, age, spd, ahead, lat, band, over, cdir, fp, ws);
		if (w > res) { res = w; wdir = cdir; }
		slick = max(slick, sl);
	}
	return res;
}

// 噴流の沸き立ち: スクリューから向きに沿って広がる円すいの中で、流れに乗って動く泡
float prop_jets(vec2 p) {
	float f = 0.0;
	for (int i = 0; i < JET_MAX; i++) {
		if (i >= u_jet_n) break;
		vec4 a = u_jet_a[i];
		vec4 b = u_jet_b[i];
		vec2 r = p - a.xy;
		float x = dot(r, a.zw);
		float y = dot(r, vec2(-a.w, a.z));
		// 湧き出しのむら。模様は噴流と一緒に流れる
		float sc = max(b.x, 0.5);
		float n1 = texture(foam_tex, vec2(x - b.w, y) / (sc * 5.0)).r;
		float n2 = texture(foam_tex, vec2(x - b.w * 0.6, y) / (sc * 2.1) + 0.37).r;
		float w = b.x * 0.75 + 0.17 * max(x, 0.0);
		float side = 1.0 - smoothstep(0.35, 1.15, abs(y) / w + 0.7 * (0.35 - n1));
		float along = smoothstep(-0.8 * b.x, 0.6 * b.x, x) * (1.0 - smoothstep(0.35, 1.2, x / b.y + 0.5 * (0.3 - n2)));
		f = max(f, b.z * side * along * (0.55 + 0.9 * smoothstep(0.12, 0.45, n1 * 0.5 + n2 * 0.5)));
	}
	return min(f, 1.0);
}

// 濁りの濃さ: 点ごとの丸い広がりと、点の間をつなぐ帯の重なり。
// 帯の濃さを点の間で補間すると、濁り始め・終わりが進む向きに直角な、まっすぐな切り口に見えるので、
// 帯は両端の薄いほうの濃さにし、濃さの変わり目はいつも点を中心とした丸い縁にする
float mud_at(vec2 p, vec2 pt) {
	float sz = max(u_ship_size.x, 3.0);
	// 大きなむらで縁をくずし、煙のように入り組ませる
	float n0 = texture(foam_tex, pt / (sz * 11.0) + 0.13).r;
	float n1 = texture(foam_tex, pt / (sz * 4.0)).r;
	float ragged = 0.6 * (0.3 - n0) + 0.25 * (0.3 - n1);
	float m = 0.0;
	for (int i = 0; i < MUD_MAX; i++) {
		if (i >= u_mud_n) break;
		vec4 a = u_mud[i];
		float d = distance(p, a.xy) / max(a.z, 0.1) + ragged;
		m = max(m, a.w * (1.0 - smoothstep(0.0, 1.35, d)));
		if (i + 1 >= u_mud_n || i + 1 >= MUD_MAX) break;
		vec4 b = u_mud[i + 1];
		vec2 ab = b.xy - a.xy;
		float s = clamp(dot(p - a.xy, ab) / max(dot(ab, ab), 1e-3), 0.0, 1.0);
		d = distance(p, a.xy + ab * s) / max(mix(a.z, b.z, s), 0.1) + ragged;
		m = max(m, min(a.w, b.w) * (1.0 - smoothstep(0.0, 1.35, d)));
	}
	float n2 = texture(foam_tex, pt / (sz * 1.3) + vec2(u_time * 0.004, 0.2)).r;
	return clamp(m * (0.75 + 0.6 * n1 + 0.25 * n2), 0.0, 1.0);
}


#include "res://sim/canal/canal_water.gdshaderinc"

// 水を抜いた乾ドックの中 (MuseumShips が設定): a = 中心 x, z と長さの向き、 b = 長さ・幅の半分
global uniform vec4 dry_a0;
global uniform vec4 dry_b0;
global uniform vec4 dry_a1;
global uniform vec4 dry_b1;
bool in_dry_box(vec2 p, vec4 a, vec4 b) {
	vec2 d = p - a.xy;
	return b.x > 0.0 && abs(dot(d, a.zw)) < b.x && abs(dot(d, vec2(-a.w, a.z))) < b.y;
}
bool in_dry(vec2 p) {
	return in_dry_box(p, dry_a0, dry_b0) || in_dry_box(p, dry_a1, dry_b1);
}

void fragment() {
	vec2 x0 = v_x0;
	if (in_dry(x0) || !canal_own(v_pxz) || (river_on() && !river_own(v_pxz))) {
		discard;
	}
	// 広い海面は、船のまわりの細かい海面がある四角の中を描かない
	if (!u_is_near && u_near_rect.z > u_near_rect.x && x0.x > u_near_rect.x && x0.y > u_near_rect.y
			&& x0.x < u_near_rect.z && x0.y < u_near_rect.w) {
		discard;
	}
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

	// 船体のまわりの波 (向きと泡)
	float hull_foam = 0.0;
	if (u_is_near && v_nb > 0.0) {
		vec2 hd;
		vec4 fx = hullfx(v_pxz, hd);
		n = normalize(n + vec3(-fx.y, 0.0, -fx.z) * v_nb);
		h += fx.x * v_nb;
		// 泡は細かい海面の四角の端より手前でなめらかに消す (四角い縁が見えないように)
		vec2 elo = v_pxz - u_near_rect.xy;
		vec2 ehi = u_near_rect.zw - v_pxz;
		float ed = min(min(elo.x, elo.y), min(ehi.x, ehi.y));
		hull_foam = fx.w * v_nb * smoothstep(0.0, 0.25 * (u_near_rect.z - u_near_rect.x) * 0.5, ed);
	}

	bool dent = u_dent_n + u_dent_mark_n > 0 && in_box(v_pxz, u_dent_box);
	if (dent && u_dent_n > 0) {
		float e = max(0.06, fp);
		float dk = u_is_near ? mix(v_fade, 1.0, v_nb) : v_fade;
		float d0 = dent_height(v_pxz, fp);
		vec2 dg = vec2(dent_height(v_pxz + vec2(e, 0.0), fp) - d0, dent_height(v_pxz + vec2(0.0, e), fp) - d0) / e;
		n = normalize(n + vec3(-dg.x, 0.0, -dg.y) * n.y * dk);
		h += d0 * dk;
	}

	float slick;
	vec2 wdir;
	vec4 ws;
	float wk_trail = wake(v_pxz, fp, slick, wdir, ws);
	float wk = max(wk_trail, hull_foam);

	// 荒れた海の砕け波の傾き。泡の中は湧き立つ水でさらにでこぼこ
	if (ws.x > 0.002) {
		vec2 g = ws.zw * (u_is_near ? 1.0 : 0.6);
#if QUALITY >= 1
		vec2 tq = (v_pxz + u_tex_off) / 9.0;
		float t0 = texture(foam_tex, tq).r;
		g += vec2(texture(foam_tex, tq + vec2(0.03, 0.0)).r - t0, texture(foam_tex, tq + vec2(0.0, 0.03)).r - t0)
			* 5.0 * ws.x * (1.0 - smoothstep(0.5, 3.0, fp));
#endif
		n = normalize(n + vec3(-g.x, 0.0, -g.y) * n.y);
		h += ws.y;
	}

	// 模様 (画像) の位置。原点が移っても模様が飛ばないよう、移った分を足す
	vec2 xt = x0 + u_tex_off;
	// さざ波 (2 枚の法線マップを、風の向きにずらしてゆっくり流す)
	vec2 wd = u_wind_dir;
	vec2 wp = vec2(-wd.y, wd.x);
	vec2 xr = vec2(dot(x0, wd), dot(x0, wp)) + u_tex_off_r;
	vec2 uv1 = xr / 6.0 + vec2(u_time * 0.035, 0.0);
	vec2 uv2 = vec2(xr.y, -xr.x) / 2.3 + vec2(u_time * 0.05, u_time * 0.02);
	vec2 s1 = texture(detail_normal, uv1).xy * 2.0 - 1.0;
	vec2 slope = s1.x * wd + s1.y * wp;
#if QUALITY >= 1
	vec2 s2 = texture(detail_normal, uv2).xy * 2.0 - 1.0;
	slope = slope * 0.7 + (s2.y * wd - s2.x * wp) * 0.55;
#endif
#if QUALITY >= 2
	vec2 s3 = texture(detail_normal, xt / 17.0 + vec2(u_time * 0.02, -u_time * 0.012)).xy * 2.0 - 1.0;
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
	float pat = texture(foam_tex, xt / 7.0 + vec2(u_time * 0.01, 0.0)).r;
	float pat2 = texture(foam_tex, xt / 23.0 - vec2(0.0, u_time * 0.006)).r;
	// 崩れている波頭 (濃い泡) と、その後に残る薄い泡
	float cap = smoothstep(u_foam_j + u_foam_band * 0.4, u_foam_j - u_foam_band, j);
	float rest = smoothstep(u_foam_j + u_foam_band * 2.5, u_foam_j, j);
	// 白波は風下へ流れる筋になる: 風の向きに長く伸ばした模様を重ねる
	float streak = texture(foam_tex, vec2(xr.x / 18.0, xr.y / 4.5) + vec2(u_time * 0.008, 0.0)).r;
	float lace = pat * 0.45 + pat2 * 0.3 + streak * 0.45;
	// 波頭のいちばん崩れた所でも、模様の明るい所だけが泡になる (一面の白い板にならない)
	float foam = smoothstep(0.1, 0.7, cap * 1.3 - (1.0 - lace) * 2.2) * 0.85
		+ rest * 0.22 * smoothstep(0.62, 0.95, lace);
	// 遠くでは白波の模様は見分けられず、平均の明るさになる
	foam = mix(foam, cap * 0.3, smoothstep(0.3, 3.0, fp));

	// 航跡と船体のまわりの泡。大きな船の航跡は幅が数十 m あり、泡は船の幅ほどの大きな塊・
	// 航跡に沿って伸びる筋・数 m の細かいレースが重なって見える。模様の大きさは船の幅に合わせ、
	// 「泡が覆う割合 wk」をしきい値にして模様を切り抜く (wk が大きい船尾のすぐ後ろは一面の白、
	// 古くなるとまだらに途切れる)。遠くで細かい模様が画素に収まらなくなっても、大きな模様は残る。
	float bubble = 0.0;
	if (wk > 0.002) {
		float bw = max(u_ship_size.x, 4.0);
		vec2 wn = vec2(-wdir.y, wdir.x);
		vec2 q = vec2(dot(x0, wdir), dot(x0, wn));
		// 大きさ: 船幅の 3 倍、船幅ほど、航跡に沿った筋 (長さ 2.5 倍・幅 0.3 倍)
		float m1 = texture(foam_tex, xt / (bw * 3.0) + vec2(0.37, 0.11)).r;
		float m2 = texture(foam_tex, q / (bw * 0.9) + vec2(0.0, u_time * 0.004)).r;
		float m3 = texture(foam_tex, vec2(q.x / (bw * 2.5), q.y / (bw * 0.3)) + vec2(0.61, 0.0)).r;
		float big = m1 * 0.35 + m2 * 0.35 + m3 * 0.3;
		// 細かいレース (数 m)。画素より細かくなるほど平均値 0.5 へ
		float lace_fine = texture(foam_tex, xt / 2.6 + vec2(0.0, u_time * 0.02)).r;
		float fine = mix(lace_fine * 0.6 + lace * 0.4, 0.5, smoothstep(0.3, 2.5, fp));
		float wpat = big * 0.7 + fine * 0.3;
		// 模様の境目のぼかし: 画素が大きいほど広く (遠くではちらつかず、平均の濃さになる)
		float soft = 0.06 + clamp(fp / (bw * 0.25), 0.0, 0.35);
		float cover = clamp(wk * 0.8, 0.0, 0.8);
		float th = 1.0 - cover;
		float wake_foam = smoothstep(th - soft, th + soft, wpat) * (0.55 + 0.35 * cover) * smoothstep(0.0, 0.25, wk);
		// 泡の下と、泡が消えた後に残る気泡の白濁 (明るい青緑)。これも大きな模様でむらにする
		bubble = clamp(max(wk_trail, hull_foam) * (0.5 + 1.0 * big), 0.0, 1.0);
		foam = max(foam, wake_foam + wk * 0.04);
	}
	// 荒れた海の両舷の砕け波: 濃い所は一面の白、薄れるにつれて白い網目がほどけ、間に気泡で濁った青緑が透ける。
	// foam_tex はマスの縁ほど暗い (0) ので、暗い所を泡にすると網目になる
	float aer = 0.0;
	float dull = 0.0;   // 泡の厚みのむら (薄い所は青みがかって暗い)
	if (ws.x > 0.002) {
		float sz = clamp(u_ship_size.x / 28.0, 0.35, 1.3);
		// 水のかき混ぜで歪み、航跡に沿って引き伸ばされた網目 (丸い穴の並びに見えないように)
		vec2 bend = vec2(texture(foam_tex, xt / (31.0 * sz)).r, texture(foam_tex, xt / (27.0 * sz) + 0.5).r) - 0.3;
		vec2 xs = xt - wdir * dot(xt, wdir) * 0.45;
		float n1 = texture(foam_tex, xs / (15.0 * sz) + bend * 0.2).r;
		float n2 = texture(foam_tex, xs / (5.5 * sz) + bend * 0.3 + 0.31).r;
		float n3 = texture(foam_tex, xt / (48.0 * sz) + bend * 0.45 + 0.63).r;
		// 大きなむら: 塊と塊の間は薄い
		// 縁は細かくちぎれて、しぶきの粒のように散る
		float rim = smoothstep(0.0, 0.35, ws.x);
		float c = clamp(ws.x * mix(1.0 - 1.6 * n2, 1.0, rim) * (1.2 - 0.9 * smoothstep(0.2, 0.6, n3) * (1.0 - ws.x)), 0.0, 1.0);
		float th = c * 0.72;
		float soft = 0.05 + 0.12 * c;
		float net = max(1.0 - smoothstep(th - soft, th + soft, n1), 0.8 * (1.0 - smoothstep(th * 0.8 - soft, th * 0.8 + soft, n2)));
		net = mix(net, c, smoothstep(1.0, 6.0, fp / sz));
		float wf = net * smoothstep(0.0, 0.2, c) * (0.45 + 0.5 * c);
		wf = max(wf, smoothstep(0.62, 0.95, c) * 0.94);
		foam = max(foam, wf);
		float n4 = texture(foam_tex, xt / (1.9 * sz) + bend * 0.4).r;
		dull = clamp(0.3 + 0.35 * n1 + 0.9 * mix(n4, 0.3, smoothstep(0.3, 1.5, fp)) + 0.6 * n3 - 0.6 * c, 0.0, 0.85) * smoothstep(0.0, 0.3, ws.x) * (1.0 - 0.5 * smoothstep(0.6, 1.0, c));
		aer = smoothstep(0.0, 0.7, c);
	}
	// スクリューの噴流: 泡の筋と、その下の白濁
	if (u_jet_n > 0 && in_box(v_pxz, u_jet_box)) {
		float jt = prop_jets(v_pxz);
		float jl = mix(texture(foam_tex, xt / max(0.55 * u_jet_b[0].x, 0.5)).r, 0.3, smoothstep(0.3, 2.5, fp));
		foam = max(foam, smoothstep(0.75 - 0.75 * jt, 1.2 - 0.65 * jt, jl + 0.25 * jt) * 0.9 * smoothstep(0.0, 0.2, jt));
		bubble = max(bubble, jt);
	}
	if (dent) {
		float ruffle;
		vec2 df = dent_foam(v_pxz, xt, fp, ruffle);
		// 跡の泡は、消えかけるほどまだらに
		float dl = mix(texture(foam_tex, xt / 3.1).r * 0.6 + pat * 0.4, 0.35, smoothstep(0.3, 2.5, fp));
		foam = max(foam, max(df.x * 0.92, smoothstep(0.7 - 0.6 * df.y, 1.05 - 0.6 * df.y, dl + 0.15 * df.y) * 0.85 * smoothstep(0.0, 0.15, df.y)));
		bubble = max(bubble, max(df.x, df.y * df.y));
		rough_var += 0.012 * ruffle;
	}
	float mud = u_mud_n > 1 && in_box(v_pxz, u_mud_box) ? mud_at(v_pxz, xt) : 0.0;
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

	vec3 water = scatter_color + vec3(0.02, 0.10, 0.09) * bubble;
	water = mix(water, mix(vec3(0.07, 0.26, 0.29), vec3(0.24, 0.50, 0.50), aer), 0.8 * aer);
	water = mix(water, vec3(0.22, 0.18, 0.10), 0.36 * mud);
	ALBEDO = mix(water, mix(vec3(0.82, 0.86, 0.88), vec3(0.40, 0.58, 0.61), dull), foam);
	EMISSION = sss * (1.0 - foam) * (1.0 - mud);
	ROUGHNESS = mix(clamp(rough, 0.05, 0.75), 0.85, foam);
	// 水の垂直反射率は 2% (F0 = 0.08 × SPECULAR)
	SPECULAR = mix(0.25, 0.4, foam);
	METALLIC = 0.0;
	float ice_m = 0.0;
#if ICE == 1
	{
		vec2 iq = v_pxz + u_ice_off;
		vec4 ic = ice_cell(iq, fp);
		// すき間の砕けた氷。船が通った跡にも浮いている
		float br = ice_brash(iq, max(u_ice.z, 0.55 * ic.w), fp) * 0.9;
		// 遠くでは 1 枚ずつは見分けられず、覆う割合の白さになる
		float far = smoothstep(4.0, 30.0, sqrt(length(dFdx(iq)) * length(dFdy(iq))));
		float fl = mix(ic.x, u_ice.w, far);
		vec2 isl;
		vec3 icol = ice_surface(iq, mix(ic.y, 5.0, far), ic.z, fp, isl);
		// 水面のすぐ下に張り出した縁が、青緑に透けて見える
		ALBEDO = mix(ALBEDO, vec3(0.10, 0.36, 0.40), 0.5 * ic.x * (1.0 - far));
		vec3 bcol = vec3(0.70, 0.80, 0.85);
		ice_m = max(fl, br);
		ALBEDO = mix(mix(ALBEDO, bcol, br), icol, fl);
		EMISSION *= 1.0 - ice_m;
		ROUGHNESS = mix(ROUGHNESS, 0.85, ice_m);
		SPECULAR = mix(SPECULAR, 0.3, ice_m);
		n = normalize(mix(n, normalize(vec3(n.x * 0.3 - isl.x, 1.0, n.z * 0.3 - isl.y)), ice_m));
	}
#endif
	if (u_under && !FRONT_FACING) {
		ALBEDO = vec3(0.0);
		EMISSION = out_color(from_below(-v, n, foam, bubble) * mix(vec3(1.0), vec3(0.42, 0.33, 0.2), 0.7 * mud) * (1.0 - 0.9 * ice_m));
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
