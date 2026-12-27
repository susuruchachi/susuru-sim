shader_type sky;
// 空: 均質な平行平板の大気での単散乱 (レイリー散乱 + エアロゾルのミー散乱) を、
// 赤・緑・青 (680 / 550 / 440 nm) の3つの波長で解いたもの。
// 太陽光の色 (地表に届く光) も同じ光学的厚さから sky_time.gd が計算するので、空と日差しの色がそろう。
//   視線の向きの空の明るさ L = E0·P̃(θ)·m_v·(e^{-τ m_s} - e^{-τ m_v}) / (m_v - m_s)
//   (τ: 鉛直の光学的厚さ, m_s, m_v: 太陽方向・視線方向のエアマス, P̃: 位相関数を τ で重み付けしたもの)
// 1回散乱だけでは足りない多重散乱の分は、地平線近くの明るさを少し足す近似で補う。

uniform vec3 tau_rayleigh = vec3(0.042, 0.099, 0.244);
uniform vec3 tau_aerosol = vec3(0.085, 0.095, 0.11);
uniform float mie_g = 0.7;
uniform float sky_energy = 1.0;
// 大気の外での太陽の明るさ (光源の強さは大気を通った後の値なので、ここでは別に持つ)
uniform float sun_e0 = 3.0;
uniform vec3 sea_color : source_color = vec3(0.02, 0.05, 0.08);
uniform float sun_disk_cos = 0.99996; // 太陽の視半径 0.27°
// 太陽の向き (夜は光源が月になるので、光源の向きとは別に渡す)
uniform vec3 sun_dir_u = vec3(0.0, 1.0, 0.0);
// 夜: 月 (満月) の向き・月の光の強さ・夜の度合い (0..1)
uniform vec3 moon_dir = vec3(0.0, -1.0, 0.0);
uniform float moon_e = 0.045;
uniform float night = 0.0;
uniform bool moon_lit = true;
// 目が水中にある間は、空の代わりに水の明るさを描く (霧とまわりの光の色もここから決まる)
uniform bool uw_on = false;
#include "res://sim/env/underwater.gdshaderinc"
uniform float overcast = 0.0;      // 雲の量 0〜1
uniform float overcast_e = 0.0;    // 曇り空の水平面の明るさ (晴れの水平面の明るさ × 雲を通る割合)
// 夜空そのものの明るさ (大気光・星の光の合計。sky_time.gd の NIGHT_SKY と同じ)
// 目の高さ [km]。高く昇るほど上に残る空気が減り、空は濃い青から紺、黒へ変わる
uniform float altitude_km = 0.0;
// 画面の空に使う、毎コマ正確な目の高さ [km] (負 = 無し)。altitude_km は映り込みの地図を作り直す時だけ変わるので、
// 速く昇り降りすると、毎コマ描き直す地球 (globe.gdshader) のふちと大気の層がずれて、ぶれて見える
global uniform float eye_km;
uniform float air_height_km = 8.0;   // 空気の濃さが 1/e になる高さ
// 昼でも星が見える高さ (0..1。空気が無くなるほど 1)
uniform float space = 0.0;
// 雲の上から見下ろした雲の海の色 (a: 隠す割合)
uniform vec4 cloud_floor = vec4(0.0);
const vec3 night_sky = vec3(0.005, 0.007, 0.014);

// 天の川 (J2000 の赤道座標の正距円筒図。値は明るさの平方根)。星と惑星は点の網で描く (stars.gdshader)
uniform sampler2D milky_way : filter_linear, repeat_enable;
uniform mat3 sky_basis = mat3(1.0);
uniform float milky_gain = 0.0;
// オーロラの幕 (aurora.gdshader) のまわりのぼんやりした明るさ。海への映り込みと船を照らす光にもなる
uniform vec3 aurora_light = vec3(0.0);
uniform vec3 aurora_dir = vec3(0.0, 1.0, 0.0);
#include "res://sim/env/night_glow.gdshaderinc"

float airmass(float sin_elev) {
	// Kasten & Young (1989)。地平線より下は地平線の値で頭打ち。
	float e = max(degrees(asin(clamp(sin_elev, -1.0, 1.0))), -1.0);
	return 1.0 / (sin(radians(max(e, 0.0))) + 0.50572 * pow(e + 6.07995, -1.6364));
}

// ほかの天体と遠い宇宙 (SolarView が天体を描く): 地球の空気なし。明るさの地図には、近くの天体の照り返しと空の色を入れる
uniform bool deep = false;
uniform vec3 deep_up = vec3(0.0);     // 上からの光
uniform vec3 deep_down = vec3(0.0);   // 下 (deep_dir の向き) からの光
uniform vec3 deep_dir = vec3(0.0, -1.0, 0.0);
uniform float deep_cos = 0.0;         // 下の光が届く広がり
uniform bool discs = false;           // 太陽と月は SolarView が描く

const float EARTH_KM = 6371.0;

// 高さ h [km] より上にある空気の鉛直の光学的厚さ (空気の分子は 8 km、霞は 1.5 km 昇るごとに 1/e)
vec3 tau_r_at(float h) {
	return tau_rayleigh * exp(-h / air_height_km);
}

vec3 tau_a_at(float h) {
	return tau_aerosol * exp(-h / 1.5);
}

// 目から向き y (= sin 仰角) へ伸ばした線の、いちばん低い所の高さ [km]。負なら地面に当たる
float lowest(float y, float alt) {
	return y >= 0.0 ? alt : (EARTH_KM + alt) * sqrt(1.0 - y * y) - EARTH_KM;
}

void earth_sky(vec3 EYE, bool cube, vec2 frag, out vec3 result) {
	vec3 dir = EYE;
	float alt = cube || eye_km < 0.0 ? altitude_km : eye_km;
	vec3 sd = normalize(sun_dir_u);
	vec3 e0 = vec3(sun_e0);
	float view_up = max(dir.y, 0.0);
	// 地球は丸いので、水平線は目の高さより下に見える (高さ 10 km で約 3°)
	float cd = EARTH_KM / (EARTH_KM + alt);
	float dip = sqrt(max(1.0 - cd * cd, 0.0));
	bool ground = dir.y < -dip;
	// 映り込みの地図は遠くの霧の色にも使われるので、下向きは地表近くの霞の色にする
	bool haze = ground && cube;
	float h_view = haze ? 0.0 : max(lowest(dir.y, alt), 0.0);
	float h_low = min(h_view, max(lowest(sd.y, alt), 0.0));
	vec3 tau_r = tau_r_at(h_low);
	vec3 tau_a = tau_a_at(h_low);
	vec3 tau = tau_r + tau_a;
	vec3 tau_eye = tau_r_at(alt) + tau_a_at(alt);
	float mv = airmass(haze ? 0.0 : abs(dir.y));
	float ms = airmass(sd.y);
	// 視線に沿った光学的厚さ。水平より下で地面に当たらない線は、いちばん低い所を通って反対側へ抜ける
	vec3 tv = tau_eye * mv;
	if (haze || alt <= 0.0) {
		tv = (tau_rayleigh + tau_aerosol) * airmass(view_up);
	} else if (ground) {
		tv = (tau_rayleigh + tau_aerosol - tau_eye) * mv;
	} else if (dir.y < 0.0) {
		tv = 2.0 * (tau_r_at(h_view) + tau_a_at(h_view)) * airmass(0.0) - tau_eye * mv;
	}
	vec3 ts = tau * ms;
	float c = dot(dir, sd);
	float pr = 0.0596831 * (1.0 + c * c);                       // 3/(16π)(1+cos²)
	float g2 = mie_g * mie_g;
	float pm = 0.0795775 * (1.0 - g2) / pow(1.0 + g2 - 2.0 * mie_g * c, 1.5); // Henyey–Greenstein
	vec3 p = (tau_r * pr + tau_a * pm) / tau;
	vec3 diff = tv - ts;
	vec3 a = exp(-ts);
	vec3 b = exp(-tv);
	vec3 path = mix((a - b) / (diff + 1e-6), a, step(abs(diff), vec3(1e-4)));
	vec3 single = e0 * p * tv * path;
	// 多重散乱の近似: 太陽の高さに応じた弱い一様な明るさ (空の青を少し持ち上げる)
	vec3 sun_ground = e0 * exp(-(tau_rayleigh + tau_aerosol) * ms) * max(sd.y, 0.0);
	vec3 multi = e0 * a * max(sd.y, 0.0) * tau_r * 0.35 * (1.0 - b);
	// π 倍: Godot の拡散反射は 1/π を掛けないので、空もそれに合わせた単位にする
	// 太陽が水平線の下に沈むと、空を照らす光は地球の影に入って薄れる (約 12° 下で航海薄明が終わる)
	float tw = smoothstep(-0.21 - dip, -dip, sd.y);
	vec3 col = (single + multi) * 3.14159 * tw * tw;
	// 太陽の円盤 (周辺減光つき)。地平線の下では見えない。
	if (dir.y > -dip - 0.01 && !discs) {
		float d = smoothstep(sun_disk_cos - 0.000015, sun_disk_cos, c);
		col += e0 * b * d * (cube ? 0.0 : 3000.0) * pow(1.0 - overcast, 3.0);
	}
	// 夜: 夜空の明るさ + 街明かり + 月明かりの散乱 (太陽と同じ式を月の光で) + 天の川 + 月の円盤
	vec3 city = vec3(0.0);
	float dark = max(night, space);
	if (dark > 0.0) {
		float air = tau_eye.b / (tau_rayleigh.b + tau_aerosol.b);
		city = city_glow_light(city_glow(dir)) * air * night;
		vec3 md = normalize(moon_dir);
		float ms2 = airmass(md.y);
		float c2 = dot(dir, md);
		vec3 p2 = (tau_r * 0.0596831 * (1.0 + c2 * c2) + tau_a * 0.0795775 * (1.0 - g2) / pow(1.0 + g2 - 2.0 * mie_g * c2, 1.5)) / tau;
		vec3 a2 = exp(-tau * ms2);
		vec3 diff2 = tv - tau * ms2;
		vec3 path2 = mix((a2 - b) / (diff2 + 1e-6), a2, step(abs(diff2), vec3(1e-4)));
		float mvis = smoothstep(-0.02, 0.03, md.y + dip);
		vec3 ext = b;
		vec3 ncol = night_sky * (1.6 - 0.8 * view_up) * mix(air, 1.0, night * 0.3) + moon_e * p2 * tv * path2 * 3.14159 * mvis + city;
		float ad = max(dot(dir, aurora_dir) * 0.5 + 0.5, 0.0);
		// 映り込みの地図には幕そのものが描かれないので、幕の平均の明るさまで上げる
		ncol += aurora_light * ad * ad * ad * (cube ? 18.0 : 1.0);
		if (milky_gain > 0.0 && dir.y > -dip - 0.01) {
			vec3 q = dir * sky_basis;   // 世界 → 赤道座標 (転置を掛ける)
			float m = texture(milky_way, vec2(atan(q.y, q.x) / 6.2831853, acos(clamp(q.z, -1.0, 1.0)) / 3.14159265)).r;
			ncol += vec3(0.92, 0.95, 1.0) * m * m * milky_gain * ext / (1.0 + city_glow(dir) * air);
		}
		if (!discs && !cube && dir.y > -dip - 0.01) {
			float md_disk = smoothstep(0.99995, 0.99997, c2);
			// 月の満ち欠け: 円盤の各点の月面の向き (見る人の側の半球) と太陽の向きから、光っている所だけ明るく
			vec3 q = (dir - md * c2) / 0.00894;
			vec3 nrm = q - md * sqrt(max(1.0 - dot(q, q), 0.0));
			float lit = moon_lit ? smoothstep(-0.05, 0.1, dot(nrm, sd)) : 0.0;
			ncol += vec3(1.0, 0.96, 0.88) * 40.0 * md_disk * ext * mvis * mix(0.015, 1.0, lit);
		}
		col += ncol * dark;
	}
	// 雲: 灰色の曇り空 (CIE 曇天空: 明るさ ∝ (1 + 2 sinθ)/3、平均して水平面の明るさ overcast_e になる)
	if (overcast > 0.0) {
		vec3 oc = vec3(0.92, 0.95, 1.0) * overcast_e * (1.0 + 2.0 * view_up) / 3.0 * 1.2857 + (night_sky * 0.6 + city * 1.8) * night;
		col = mix(col, oc, overcast);
	}
	// 水平線より下: 海。水平線の空を薄く映した暗い色 (反射の取りこぼしを防ぐ)
	if (ground) {
		vec3 hz = col;
		float dy = -dir.y - dip;
		// 空の映り込み用の地図 (霧の色にも使われる) では地平線の明るさを保つ。遠くの海は空を映して明るいため
		col = cube ? hz * mix(1.0, 0.55, clamp(dy * 8.0, 0.0, 1.0)) : mix(hz, sea_color * (sun_ground.g + 0.05) * 3.0 * b + hz * mix(0.08, 1.0, smoothstep(0.0, 3.0, alt)), clamp((dy - 0.004) * 8.0, 0.0, 1.0));
		col = mix(col, cloud_floor.rgb, cloud_floor.a);
	}
	result = col * sky_energy;
	// 暗い空の明るさの段が縞に見えないよう、1 段ぶん (スマホの描画は 10 bit) の細かいざらつきを混ぜる
	if (dark > 0.0 && !cube) {
		result = max(result + (fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715)))) - 0.5) / 512.0, vec3(0.0));
	}
	// 映り込みとまわりの光の地図 (数コマかけて作り直される) は空のまま残す。水の色にすると、水から出た後も船が青く残る
	if (uw_on && !cube) {
		result = out_color(water_radiance(EYE));
	}
}

void sky() {
	if (deep) {
		vec3 q = EYEDIR * sky_basis;
		float m = texture(milky_way, vec2(atan(q.y, q.x) / 6.2831853, acos(clamp(q.z, -1.0, 1.0)) / 3.14159265)).r;
		vec3 c = vec3(0.92, 0.95, 1.0) * m * m * milky_gain;
		if (AT_CUBEMAP_PASS) {
			c = mix(deep_up, deep_down, smoothstep(deep_cos - 0.25, deep_cos + 0.25, dot(EYEDIR, deep_dir)));
		}
		COLOR = c * sky_energy;
	} else {
		vec3 c;
		earth_sky(EYEDIR, AT_CUBEMAP_PASS, FRAGCOORD.xy, c);
		COLOR = c;
	}
}
