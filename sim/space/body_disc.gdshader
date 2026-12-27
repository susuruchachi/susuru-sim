shader_type spatial;
// 遠くから見た天体。天体の中心を通る面に四角を 1 枚置き、画素ごとに視線と楕円体の交点を求める。
// 長さは天体の半径を 1 として計算するので、何億 km 離れていても、すぐそばでも桁落ちしない。
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform int kind = 2;                  // 0 太陽、1 ガス、2 岩
uniform vec3 to_body = vec3(0, 0, -1); // 天体の向き (世界の座標)
uniform float dist = 10.0;             // 天体の中心までの距離 ÷ 半径
uniform float ext = 1.0;               // 四角の大きさ
uniform float point = 0.0;             // 0 より大きければ、この大きさ [画素] の光の点
uniform float point_e = 1.0;
uniform vec3 point_col = vec3(1.0);
uniform mat3 turn;                     // 世界 → 天体と一緒に回る座標
uniform float squash = 1.0;            // 赤道の半径 ÷ 極の半径
uniform vec3 sun;                      // 太陽の向き (天体と一緒に回る座標)
uniform float sun_e = 3.0;
uniform sampler2D map : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 tint = vec3(1.0);
uniform float flatten = 0.0;
uniform vec3 air_col = vec3(0.0);
uniform vec3 haze_col = vec3(0.0);
uniform float air_h = 0.0;             // 大気の厚さ (1/e になる高さ ÷ 半径)
uniform float air_tau = 0.0;
uniform float px = 0.001;              // 1 画素の角度
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform float fine = 0.0;              // 近づいたときに足す細かい模様
uniform float ring = 0.0;              // 環の影
uniform vec2 ring_r = vec2(1.2, 2.3);
uniform sampler2D ring_map : source_color, filter_linear_mipmap, repeat_disable;
uniform float fade = 1.0;
uniform float time_s = 0.0;

varying vec2 p;
varying flat vec3 ex;
varying flat vec3 ey;

void vertex() {
	vec3 n = normalize(to_body);
	ex = normalize(cross(n, abs(n.y) < 0.95 ? vec3(0, 1, 0) : vec3(1, 0, 0)));
	ey = cross(ex, n);
	p = VERTEX.xy * ext;
	vec3 d = n + (ex * p.x + ey * p.y) / dist;
	vec4 c = PROJECTION_MATRIX * vec4(mat3(VIEW_MATRIX) * d, 1.0);
	if (point > 0.0) {
		c = PROJECTION_MATRIX * vec4(mat3(VIEW_MATRIX) * n, 1.0);
		c.xy += VERTEX.xy * point * 2.0 / VIEWPORT_SIZE * c.w;
		p = VERTEX.xy;
	}
	c.z = c.w * (CLIP_SPACE_FAR + 5e-7);
	POSITION = c;
}

void fragment() {
	if (point > 0.0) {
		float q = dot(p, p);
		ALBEDO = point_col * point_e * max(exp(-4.0 * q) - 0.018, 0.0);
		ALPHA = 0.0;
	} else {
		vec3 s3 = vec3(1.0, 1.0, squash);
		vec3 P = turn * (ex * p.x + ey * p.y) * s3;
		vec3 C = turn * (-normalize(to_body)) * dist * s3;
		vec3 D = normalize(P - C);
		float b = dot(P, D);
		float c = dot(P, P) - 1.0;
		float q = b * b - c;
		vec3 rgb = vec3(0.0);
		float a = clamp(q / max(fwidth(q), 1e-7) + 0.5, 0.0, 1.0);
		if (a > 0.0) {
			float sq = sqrt(max(q, 0.0));
			vec3 N = normalize(P + D * (-b - sq));
			vec3 nn = normalize(N * s3);
			vec3 view = -normalize(D / s3);
			float v = max(dot(nn, view), 0.0);
			float lat = asin(clamp(nn.z, -1.0, 1.0));
			float lon = atan(N.y, N.x);
			vec2 uv = vec2(lon / 6.2831853 + 0.5, 0.5 - lat / 3.14159265);
			float len = max(length(P + D * (-b - sq) - C), 1e-6);
			float km = len * px / max(sqrt(v), 0.12);     // 1 画素の大きさ (半径 = 1)
			float lod = max(log2(km / (6.2831853 / 2048.0)), 0.0);
			if (kind == 0) {
				// 太陽: 周辺減光、粒状斑、黒点のまわりの明るい所
				vec3 m = textureLod(map, uv, lod).rgb;
				float g = 0.0;
				if (km < 0.004) {
					vec2 w = uv * vec2(46.0, 23.0);
					g = (textureLod(grain, w + time_s * 0.004, max(log2(km * 9.0 / 0.0016), 0.0)).r - 0.5) * smoothstep(0.004, 0.0008, km);
					g += (textureLod(grain, w * 7.0 - time_s * 0.01, max(log2(km * 9.0 * 7.0 / 0.0016), 0.0)).r - 0.5) * smoothstep(0.0008, 0.0002, km);
				}
				float limb = 1.0 - 0.62 * (1.0 - v) - 0.15 * (1.0 - v) * (1.0 - v);
				rgb = mix(vec3(1.0, 0.5, 0.16), vec3(1.0, 0.86, 0.62), limb) * (0.5 + 1.3 * dot(m, vec3(0.4, 0.4, 0.2))) * (1.0 + g * 1.1) * limb * tint * 3.2;
			} else {
				vec3 col;
				if (kind == 1) {
					// 緯度ごとの風で流れる縞。近づくと渦と筋を足す
					float wind = sin(lat * 11.0) * 0.6 + sin(lat * 23.0 + 1.0) * 0.4;
					vec2 u2 = uv + vec2(wind * time_s * 1.2e-6, 0.0);
					if (fine > 0.0) {
						vec2 w = vec2(u2.x * 40.0, u2.y * 62.0);
						float l2 = max(log2(km * 40.0 / 6.28 * 256.0), 0.0);
						vec2 e = vec2(textureLod(grain, w, l2).r, textureLod(grain, w.yx + 0.37, l2).r) - 0.5;
						u2 += e * vec2(0.012, 0.0035) * fine;
						float t2 = textureLod(grain, vec2(u2.x * 90.0, u2.y * 330.0) + e * 0.6, l2 + 1.6).r - 0.5;
						col = textureLod(map, u2, lod).rgb * (1.0 + t2 * 0.55 * fine);
					} else {
						col = textureLod(map, u2, lod).rgb;
					}
				} else {
					col = textureLod(map, uv, lod).rgb;
				}
				col *= tint;
				float s = dot(nn, sun);
				float lam = max(s, 0.0);
				float ls = lam / max(lam + v, 0.05) * 1.6;
				float lit = mix(lam, ls, flatten);
				if (air_tau > 0.0) lit = mix(lit, smoothstep(-0.08, 0.5, s) * 0.5 + lam * 0.5, 0.35 * min(air_tau, 1.0));
				if (kind == 1) lit *= mix(1.0, 0.45 + 0.55 * pow(v, 0.55), 0.8);   // ガスの惑星は縁が暗い
				if (ring > 0.0 && sun.z * nn.z < 0.0) {
					// 環の影
					vec3 h = N / s3 + sun * (-N.z / squash / sun.z);
					float rr = length(h.xy);
					lit *= 1.0 - 0.85 * texture(ring_map, vec2((rr - ring_r.x) / (ring_r.y - ring_r.x), 0.5)).a * step(ring_r.x, rr) * step(rr, ring_r.y);
				}
				rgb = col * lit * sun_e;
				if (air_h > 0.0) {
					float mass = 1.0 / (v + 0.1);
					float th = 1.0 - exp(-air_tau * mass * 0.12);
					float day = smoothstep(-0.12, 0.3, s);
					rgb = mix(rgb, mix(haze_col, air_col, smoothstep(-0.05, 0.3, s)) * day * sun_e * 0.55, th);
				}
			}
		}
		float cover = a;
		if (a < 1.0) {
			// 円盤の外: 大気の光の輪、太陽のコロナ
			float rm = sqrt(max(dot(P, P) - b * b, 0.0)) - 1.0;
			vec3 M = normalize(P - D * b);
			vec3 glow = vec3(0.0);
			if (kind == 0) {
				float an = atan(p.y, p.x);
				float ray = 0.75 + 0.5 * texture(grain, vec2(an / 6.2831853 * 2.0, time_s * 0.0004)).r;
				glow = vec3(1.0, 0.8, 0.55) * (0.9 * exp(-rm * 26.0) + 0.16 * ray * exp(-rm * 3.4) + 0.02 / (1.0 + rm * rm * 0.6) * smoothstep(ext, ext * 0.4, length(p)));
				glow += vec3(1.0, 0.25, 0.12) * exp(-rm * 160.0) * 1.2;
			} else if (air_h > 0.0) {
				float s = dot(M, sun);
				float k = (1.0 - exp(-air_tau * 1.4 * exp(-rm / air_h))) * smoothstep(-0.2, 0.25, s);
				glow = mix(haze_col, air_col, smoothstep(-0.1, 0.3, s)) * k * sun_e * 0.55;
				cover = max(cover, k * 0.8);
			}
			if (kind == 0) glow *= sun_e;
			rgb = mix(glow, rgb, a);
		}
		ALBEDO = rgb * fade;
		ALPHA = cover * fade;
	}
}
