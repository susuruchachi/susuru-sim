shader_type spatial;
// PLATEAU の建物。CUSTOM0 = (建物の中心 x, z, 建物の一番低い所の y) (網からの相対)。
// 中心がカメラから plateau_r より遠い建物は描かない (そこは OSM の箱の建物が出る)。
// 夜 (town_night) は壁に階と窓の格子を想定して、窓の一部に明かりを灯す。
render_mode cull_back;
#include "res://sim/terrain/marks.gdshaderinc"

global uniform vec3 plateau_cam;
global uniform float plateau_r;
global uniform float town_night;
// 双眼鏡で覗いている帯 (始まり xz, 終わり xz) と半径 (0 = なし)。そこは遠くても PLATEAU を出す
global uniform vec4 plateau_focus;
global uniform float plateau_focus_r;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_tex = false;
// 写真のない建物の壁に、昼も階と窓の格子を描く
uniform bool facade = false;
uniform vec3 color : source_color = vec3(0.78, 0.77, 0.74);

varying vec3 v_wpos;
varying float v_base;
varying float v_seed;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float seg_dist(vec2 p, vec4 s) {
	vec2 ab = s.zw - s.xy;
	float k = clamp(dot(p - s.xy, ab) / max(dot(ab, ab), 1.0), 0.0, 1.0);
	return distance(p, s.xy + ab * k);
}

void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(CUSTOM0.x, CUSTOM0.z, CUSTOM0.y, 1.0)).xyz;
	if (distance(c.xz, plateau_cam.xz) > plateau_r && seg_dist(c.xz, plateau_focus) > plateau_focus_r && mark_at(c.xz) == 0) {
		VERTEX = vec3(0.0);
	}
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// 地球の丸み (遠くのランドマークが浮かないよう、地形と同じだけ下げる)
	vec2 dc = v_wpos.xz - CAMERA_POSITION_WORLD.xz;
	VERTEX.y -= dot(dc, dc) / (2.0 * 6371000.0);
	v_base = c.y;
	// 網からの相対で決める (世界の座標だと、原点が移るたびに壁の色や明かりが変わる)
	v_seed = hash(floor(CUSTOM0.xy * 0.5) * 0.01);
}

void fragment() {
	vec3 alb = has_tex ? texture(tex, UV).rgb : color;
	ALBEDO = alb;
	ROUGHNESS = 0.9;
	SPECULAR = 0.3;
	if (facade) {
		// 建物ごとに壁の色を変える (白・クリーム・黄土・灰・煉瓦)
		float k = fract(v_seed * 13.7);
		alb = k < 0.3 ? vec3(0.62, 0.59, 0.53) : (k < 0.55 ? vec3(0.60, 0.50, 0.34) : (k < 0.75 ? vec3(0.42, 0.42, 0.41) : vec3(0.40, 0.23, 0.17)));
		ALBEDO = alb;
	}
	if (town_night > 0.01 || facade) {
		vec3 nw = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
		float h = v_wpos.y - v_base;
		if (facade && nw.y > 0.5) {
			ALBEDO = mix(vec3(0.17, 0.17, 0.18), vec3(0.28, 0.26, 0.25), fract(v_seed * 7.3));
		}
		if (abs(nw.y) < 0.5 && h > 0.7) {
			// 壁に沿った長さと高さ → 階 (3.4 m) と窓 (2.4 m おき) の格子
			vec2 t = normalize(vec2(-nw.z, nw.x) + 1e-5);
			float fh = mix(3.1, 3.8, fract(v_seed * 5.1));
			float cw = mix(1.9, 2.8, fract(v_seed * 9.7));
			vec2 cell = vec2(dot(v_wpos.xz, t) / cw, h / fh);
			vec2 f = fract(cell);
			vec2 id = floor(cell);
			vec2 win = mix(vec2(0.5, 0.45), vec2(0.85, 0.75), step(0.6, fract(v_seed * 2.3)));
			float in_win = step(abs(f.x - 0.5) * 2.0, win.x) * step(abs(f.y - 0.55) * 2.0, win.y);
			// 遠くで格子がちらつかないよう、細かすぎる所は平均へ
			vec2 fw = fwidth(cell);
			float far_fade = smoothstep(0.25, 0.6, max(fw.x, fw.y));
			float wfrac = mix(win.x * win.y, in_win, 1.0 - far_fade);
			float lit_frac = mix(0.18, 0.5, fract(v_seed * 3.7));
			float lit = step(hash(id + v_seed * 57.0), lit_frac);
			vec3 lamp = mix(vec3(1.0, 0.78, 0.5), vec3(0.85, 0.92, 1.0), step(0.5, hash(id.yx + v_seed)));
			float e = mix(lit, lit_frac, far_fade) * wfrac;
			// 写真の壁は暗い所 (ガラス) ほど窓らしい
			if (has_tex) {
				e *= mix(0.5, 1.2, smoothstep(0.55, 0.15, dot(alb, vec3(0.3, 0.59, 0.11))));
			}
			ALBEDO = mix(alb, facade ? vec3(0.12, 0.15, 0.18) : alb * 0.4, wfrac * (facade ? 1.0 : town_night));
			EMISSION = lamp * e * town_night * 0.7;
		}
	}
}
