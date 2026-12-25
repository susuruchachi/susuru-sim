shader_type spatial;
// 名所 (tools/make_landmarks.py が作った形)。頂点色 rgb = 色 (sRGB)、a = 材質の番号 / 10。
// UV = 窓の升目 (幅, 階)、UV2 = 升目の大きさ [m]。模様は遠くで平均の色へなじませる (ちらつき防止)
render_mode cull_back, specular_schlick_ggx;

uniform float night = 0.0;
// いまの時刻 [時] (時計塔の針)
uniform float hour = 12.0;

varying vec3 lp;
varying vec3 ln;

void vertex() {
	lp = VERTEX;
	ln = NORMAL;
	// 地球の丸み (地形・海面・遠くの街並みと同じ)
	vec2 dc = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz - CAMERA_POSITION_WORLD.xz;
	VERTEX.y -= dot(dc, dc) / (2.0 * 6371000.0);
}

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// 線 (幅 w [m]) の濃さ。x = 線からの距離 [m]、px = 1 画素の大きさ [m]
float line(float x, float w, float px) {
	return clamp((w * 0.5 - abs(x)) / px + 0.5, 0.0, 1.0) * min(1.0, w / px);
}

void fragment() {
	int kind = int(round(COLOR.a * 10.0));
	vec3 col = pow(COLOR.rgb, vec3(2.2));
	vec3 emit = vec3(0.0);
	float rough = 0.85;
	float spec = 0.3;
	float metal = 0.0;
	float px = max(length(dFdx(lp)), length(dFdy(lp))) + 1e-4;
	// 夜の照明で照らされる明るさ
	float flood = 0.28;
	if (kind == 10 || kind == 9 || kind == 5 || kind == 4) {
		// 石: 大きなまだらと、雨だれの汚れ
		float a = abs(ln.x) > abs(ln.z) ? lp.z : lp.x;
		if (abs(ln.y) < 0.6) {
			col *= 0.96 + 0.04 * sin(a * 0.9 + sin(lp.y * 0.35) * 2.0);
		}
		if (kind == 10 && abs(ln.y) < 0.6) {
			// 石積みの目地
			float fade = 1.0 - smoothstep(0.12, 0.45, px);
			float row = lp.y / 0.75;
			float x = a / 1.5 + 0.5 * mod(floor(row), 2.0);
			float j = max(line((fract(row) - 0.5) * 0.75 + 0.375 - 0.75 * step(0.5, fract(row)), 0.06, px),
					line((fract(x) - 0.5) * 1.5 + 0.75 - 1.5 * step(0.5, fract(x)), 0.05, px));
			col *= 1.0 - 0.28 * j * fade;
			col *= mix(1.0, 0.95 + 0.09 * hash(vec2(floor(x), floor(row))), fade);
		}
	}
	if (kind == 5 || kind == 4) {
		// 窓の並ぶ壁
		vec2 f = fract(UV);
		vec2 id = floor(UV);
		vec2 p = (f - vec2(0.5, 0.52)) * UV2;       // 窓の中心から [m]
		bool arch = kind == 4;
		vec2 hw = arch ? vec2(0.29, 0.36) * UV2 : vec2(0.24, 0.31) * UV2;
		hw.x = min(hw.x, arch ? 1.7 : 1.15);
		float dx = abs(p.x) - hw.x;
		float dy = abs(p.y) - hw.y;
		float d = max(dx, dy);
		if (arch) {
			// 上が半円
			float cy = hw.y - hw.x;
			d = p.y > cy ? length(vec2(p.x, p.y - cy)) - hw.x : max(dx, -p.y - hw.y);
		}
		float area = 4.0 * hw.x * hw.y / max(UV2.x * UV2.y, 0.1) * (arch ? 0.9 : 1.0);
		vec2 fw = fwidth(UV);
		float far_fade = smoothstep(0.22, 0.6, max(fw.x, fw.y));
		float win = clamp(0.5 - d / px, 0.0, 1.0);
		float frame = clamp(0.5 - (abs(d - 0.16) - 0.16) / px, 0.0, 1.0);
		// 桟
		float bar = max(line(p.x, 0.12, px), line(p.y - hw.y * 0.25, 0.12, px));
		// 奥まりの影 (上と片側)
		float sh = smoothstep(0.0, 0.5, hw.y - p.y) * 0.6 + 0.4;
		// 階の境の帯と、柱形 (窓と窓の間の縦の線)
		float band = line((f.y - 0.5) * UV2.y + 0.5 * UV2.y * (f.y > 0.5 ? -1.0 : 1.0), 0.3, px);
		float edge = line((0.5 - abs(f.x - 0.5)) * UV2.x - 0.42, 0.12, px);
		vec3 wall = col * (1.0 - 0.18 * band) * (1.0 - 0.16 * edge);
		wall = mix(wall, col * 1.12, frame * (1.0 - win));
		float fres = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
		vec3 glass = mix(vec3(0.035, 0.045, 0.055), vec3(0.20, 0.26, 0.32), fres * (1.0 - night));
		vec3 pane = mix(glass * sh, col * 0.55, bar * 0.8);
		vec3 near_c = mix(wall, pane, win);
		vec3 far_c = mix(col * 0.97, glass, area);
		col = mix(near_c, far_c, far_fade);
		float w = mix(win * (1.0 - bar), area, far_fade);
		rough = mix(0.85, 0.15, w);
		spec = mix(0.3, 0.6, w);
		float lit = mix(step(hash(id + floor(lp.y / 30.0) * 7.0), 0.3), 0.3, far_fade);
		emit += vec3(1.0, 0.8, 0.52) * w * lit * night * 0.7;
	} else if (kind == 6) {
		// ガラスの壁: 細い方立
		vec2 m = min(fract(UV), 1.0 - fract(UV)) * UV2;
		float j = max(line(m.x, 0.24, px), line(m.y, 0.3, px));
		col = mix(col * 0.55, vec3(0.42, 0.45, 0.47), j);
		rough = 0.12;
		spec = 0.8;
		emit += vec3(0.75, 0.88, 1.0) * (1.0 - j) * night * 0.45;
	} else if (kind == 7) {
		// 銀色の三角の板が立体に並ぶ外装 (板ごとに少しずつ違う向き)
		vec2 s = vec2(UV.x + 0.5 * UV.y, UV.y);
		vec2 c = floor(s);
		vec2 f = fract(s);
		float up = step(1.0, f.x + f.y);
		float fade = 1.0 - smoothstep(0.15, 0.6, max(fwidth(UV.x), fwidth(UV.y)));
		float h1 = hash(c + up * 17.3);
		float h2 = hash(c.yx + up * 5.1 + 3.0);
		vec3 t = normalize(cross(NORMAL, vec3(0.0, 1.0, 0.0)) + 1e-4);
		vec3 bt = cross(t, NORMAL);
		NORMAL = normalize(NORMAL + (t * (h1 - 0.5) + bt * (h2 - 0.5)) * 0.55 * fade);
		float e = min(min(f.x, f.y), abs(1.0 - f.x - f.y) * 0.7) * UV2.x;
		col *= mix(0.92, 0.78 + 0.3 * h1, fade) * (1.0 - 0.45 * line(e, 0.1, px));
		rough = 0.38;
		spec = 0.7;
		flood = 0.4;
	} else if (kind == 8) {
		rough = 0.62;
		spec = 0.4;
		flood = 0.85;
	} else if (kind == 3) {
		// 文字盤: UV = 中心からの位置 (-1..1)、数字は無く目盛りだけ
		float r = length(UV);
		float p1 = max(fwidth(UV.x), fwidth(UV.y)) + 1e-4;
		float ang = atan(UV.x, UV.y) / TAU;          // 12 時から時計回り (0..1)
		float k = abs(fract(ang * 12.0 + 0.5) - 0.5) / 12.0 * TAU * r;
		float ink = (1.0 - smoothstep(0.03, 0.03 + p1, k)) * step(0.70, r) * step(r, 0.90);
		ink = max(ink, line(r - 0.94, 0.035, p1));
		float th = hour / 12.0 * TAU;
		float tm = fract(hour) * TAU;
		vec2 dh = vec2(sin(th), cos(th));
		vec2 dm = vec2(sin(tm), cos(tm));
		float ah = dot(UV, dh);
		float am = dot(UV, dm);
		ink = max(ink, (1.0 - smoothstep(0.05, 0.05 + p1, abs(dot(UV, vec2(dh.y, -dh.x))))) * step(-0.1, ah) * step(ah, 0.52));
		ink = max(ink, (1.0 - smoothstep(0.035, 0.035 + p1, abs(dot(UV, vec2(dm.y, -dm.x))))) * step(-0.14, am) * step(am, 0.84));
		col = mix(col, vec3(0.02), ink);
		emit += vec3(1.0, 0.93, 0.75) * (1.0 - ink) * night * 0.9;
	} else if (kind == 2) {
		// 金箔の炎: 夜は灯る
		rough = 0.3;
		metal = 0.6;
		emit += vec3(1.0, 0.72, 0.28) * night * 1.8;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = metal;
	if (kind != 1) {
		emit += col * vec3(1.0, 0.95, 0.85) * flood * night;
	}
	EMISSION = emit;
}
