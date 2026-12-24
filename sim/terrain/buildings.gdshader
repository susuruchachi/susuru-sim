shader_type spatial;
// 建物: 壁に階と窓の格子を描く (画像を使わない)。夜は窓の一部に明かりが灯る。
// UV = 壁: (壁に沿った長さ, 地面からの高さ) [m] / 屋根: 水平の位置 [m]
// UV2 = (建物の高さ [m], 0 = 壁, 0.25 = 縦長の窓の壁, 1 = 平らな屋根, 2 = 勾配屋根)。COLOR.rgb = 壁の色, COLOR.a = 建物ごとの乱数
// CUSTOM0 = (建物の中心 x, z [タイル内 m], PLATEAU にもあるなら 1, 0)
render_mode cull_back, specular_schlick_ggx;
#include "res://sim/terrain/marks.gdshaderinc"

uniform float night = 0.0;
// PLATEAU の本物の建物がある建物 (CUSTOM0.z = 1) は、カメラから plateau_r 以内なら描かない
global uniform vec3 plateau_cam;
global uniform float plateau_r;
// 読み込み済みの PLATEAU の範囲 (1 = あり)。xf = (左上 x, z, 1/一辺, -)
global uniform sampler2D plateau_mask : filter_nearest;
global uniform vec4 plateau_mask_xf;
// 双眼鏡で覗いている帯 (始まり xz, 終わり xz)・半径とそこの読み込み済みの範囲
global uniform vec4 plateau_focus;
global uniform float plateau_focus_r;

float seg_dist(vec2 p, vec4 s) {
	vec2 ab = s.zw - s.xy;
	float k = clamp(dot(p - s.xy, ab) / max(dot(ab, ab), 1.0), 0.0, 1.0);
	return distance(p, s.xy + ab * k);
}
global uniform sampler2D plateau_mask2 : filter_nearest;
global uniform vec4 plateau_mask2_xf;

bool in_mask(sampler2D tex, vec4 xf, vec2 p) {
	vec2 m = (p - xf.xy) * xf.z;
	return m.x > 0.0 && m.y > 0.0 && m.x < 1.0 && m.y < 1.0 && textureLod(tex, m, 0.0).r > 0.5;
}

void vertex() {
	if (CUSTOM0.z > 0.5) {
		vec3 c = (MODEL_MATRIX * vec4(CUSTOM0.x, 0.0, CUSTOM0.y, 1.0)).xyz;
		// PLATEAU 側 (半径 plateau_r まで出る) と少し重ねて、境目で両方消えないように
		if ((distance(c.xz, plateau_cam.xz) <= plateau_r - 30.0 && in_mask(plateau_mask, plateau_mask_xf, c.xz))
				|| (seg_dist(c.xz, plateau_focus) <= plateau_focus_r - 30.0 && in_mask(plateau_mask2, plateau_mask2_xf, c.xz))
				|| mark_at(c.xz) == 2) {
			VERTEX = vec3(0.0);
		}
	}
}

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	float h = UV2.x;
	float seed = COLOR.a;
	vec3 wall = COLOR.rgb;
	if (UV2.y > 1.5) {
		// 勾配屋根: 瓦・スレートの段 (遠くでは平均の色へ)
		float row = UV.y / 0.35;
		float fade = smoothstep(0.25, 0.6, fwidth(row));
		float n = hash(vec2(floor(UV.x / 0.6 + 0.5 * mod(floor(row), 2.0)), floor(row)) + seed * 31.0);
		ALBEDO = wall * mix((0.82 + 0.3 * n) * (0.75 + 0.25 * smoothstep(0.0, 0.25, fract(row))), 0.92, fade);
		ROUGHNESS = 0.85;
		SPECULAR = 0.25;
	} else if (UV2.y > 0.5) {
		// 屋根: 灰色の濃淡と、設備の四角いまだら
		vec2 c = floor(UV / 4.0);
		float n = hash(c + seed * 31.0);
		ALBEDO = mix(vec3(0.20, 0.20, 0.21), vec3(0.32, 0.31, 0.30), fract(seed * 7.3)) * (0.85 + 0.25 * n);
		ROUGHNESS = 0.9;
		SPECULAR = 0.2;
	} else {
		// 建物の種類: 高層 (ガラス張り) / 中層 (窓の帯) / 低層 (家)
		float tall = step(45.0, h) * step(0.35, seed);
		float fh = h > 40.0 ? 3.9 : (h > 12.0 ? 3.2 : 2.9);
		float cw = mix(2.6, 1.8, tall);
		vec2 cell = vec2(UV.x / cw, UV.y / fh);
		vec2 f = fract(cell);
		vec2 id = floor(cell);
		// 窓の大きさ (セルの中の割合)
		vec2 win = mix(vec2(0.55, 0.45), vec2(0.92, 0.82), tall);
		if (h <= 12.0) {
			win = vec2(0.4, 0.4);
		}
		// ヨーロッパの街: 縦長の窓と、明るい窓枠
		float euro = step(0.1, UV2.y) * (1.0 - tall) * step(h, 40.0);
		win = mix(win, vec2(0.42, 0.58), euro);
		float in_win = step(abs(f.x - 0.5) * 2.0, win.x) * step(abs(f.y - 0.55) * 2.0, win.y);
		// 屋上の手すりの高さより上と、低い家の窓の間引き
		in_win *= step(UV.y, h - 0.9) * step(0.6, UV.y);
		if (h <= 12.0) {
			in_win *= step(0.45, hash(id + seed * 13.0));
		}
		// 遠くで格子がちらつかないよう、細かすぎる所は平均の色へ
		vec2 fw = fwidth(cell);
		float far_fade = smoothstep(0.25, 0.6, max(fw.x, fw.y));
		float wfrac = mix(win.x * win.y * (h <= 12.0 ? 0.55 : 1.0), in_win, 1.0 - far_fade);
		// ガラス: 空を映して明るく見える (反射の弱い描き方でも)。斜めから見るほど空の色
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
		vec3 glass = mix(vec3(0.10, 0.12, 0.14), vec3(0.24, 0.30, 0.36), tall);
		glass = mix(glass, vec3(0.42, 0.50, 0.58), fres * 0.6 * (1.0 - night));
		// 1 階は店の大きなガラス
		float ground = step(UV.y, fh) * step(12.0, h) * (1.0 - far_fade);
		wfrac = max(wfrac, ground * step(abs(f.x - 0.5) * 2.0, 0.85) * step(0.15, UV.y / fh));
		float frame = euro * (1.0 - far_fade) * (1.0 - in_win) * step(abs(f.x - 0.5) * 2.0, win.x + 0.12) * step(abs(f.y - 0.55) * 2.0, win.y + 0.10)
				* step(12.0, h) * step(0.6, UV.y) * step(UV.y, h - 0.9);
		ALBEDO = mix(mix(wall, vec3(0.74, 0.72, 0.67), frame * 0.8), glass, wfrac);
		ROUGHNESS = mix(0.85, 0.12, wfrac);
		SPECULAR = mix(0.3, 0.7, wfrac);
		// 夜: 明かりの点いた窓
		float lit_frac = mix(0.2, 0.5, fract(seed * 3.7));
		float lit = step(hash(id + seed * 57.0), lit_frac);
		vec3 lamp = mix(vec3(1.0, 0.78, 0.5), vec3(0.85, 0.92, 1.0), step(0.5, hash(id.yx + seed)));
		float e = mix(lit, lit_frac, far_fade) * wfrac;
		EMISSION = lamp * e * night * 0.7;
	}
}
