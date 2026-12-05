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

float airmass(float sin_elev) {
	// Kasten & Young (1989)。地平線より下は地平線の値で頭打ち。
	float e = max(degrees(asin(clamp(sin_elev, -1.0, 1.0))), -1.0);
	return 1.0 / (sin(radians(max(e, 0.0))) + 0.50572 * pow(e + 6.07995, -1.6364));
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 sd = LIGHT0_ENABLED ? LIGHT0_DIRECTION : vec3(0.0, 1.0, 0.0);
	vec3 e0 = vec3(sun_e0);
	float view_up = max(dir.y, 0.0);
	float mv = airmass(view_up);
	float ms = airmass(sd.y);
	vec3 tau = tau_rayleigh + tau_aerosol;
	float c = dot(dir, sd);
	float pr = 0.0596831 * (1.0 + c * c);                       // 3/(16π)(1+cos²)
	float g2 = mie_g * mie_g;
	float pm = 0.0795775 * (1.0 - g2) / pow(1.0 + g2 - 2.0 * mie_g * c, 1.5); // Henyey–Greenstein
	vec3 p = (tau_rayleigh * pr + tau_aerosol * pm) / tau;
	vec3 diff = vec3(mv - ms);
	vec3 a = exp(-tau * ms);
	vec3 b = exp(-tau * mv);
	vec3 path = mix((a - b) / (diff + 1e-6), tau * a, step(abs(mv - ms), 1e-3));
	vec3 single = e0 * p * mv * path;
	// 多重散乱の近似: 太陽の高さに応じた弱い一様な明るさ (空の青を少し持ち上げる)
	vec3 sun_ground = e0 * exp(-tau * ms) * max(sd.y, 0.0);
	vec3 multi = sun_ground * tau_rayleigh * 0.35 * (1.0 - exp(-tau * mv));
	// π 倍: Godot の拡散反射は 1/π を掛けないので、空もそれに合わせた単位にする
	vec3 col = (single + multi) * 3.14159;
	// 太陽の円盤 (周辺減光つき)。地平線の下では見えない。
	if (LIGHT0_ENABLED && dir.y > -0.01) {
		float d = smoothstep(sun_disk_cos - 0.000015, sun_disk_cos, c);
		col += e0 * exp(-tau * mv) * d * (AT_CUBEMAP_PASS ? 0.0 : 3000.0);
	}
	// 地平線より下: 海。地平線の空を薄く映した暗い色 (反射の取りこぼしを防ぐ)
	if (dir.y < 0.0) {
		vec3 hz = col;
		float t = clamp(-dir.y * 8.0, 0.0, 1.0);
		// 空の映り込み用の地図 (霧の色にも使われる) では地平線の明るさを保つ。遠くの海は空を映して明るいため
		col = AT_CUBEMAP_PASS ? hz * mix(1.0, 0.55, t) : mix(hz, sea_color * (sun_ground.g + 0.05) * 3.0 + hz * 0.08, clamp((-dir.y - 0.004) * 8.0, 0.0, 1.0));
	}
	COLOR = col * sky_energy;
}
