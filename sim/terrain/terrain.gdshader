shader_type spatial;
// 地形タイル 1 枚。高さは Terrarium 形式の PNG (R*256 + G + B/256 - 32768 [m]) か地理院の標高 PNG をそのまま読む。
// 頂点の高さも、画素ごとの面の向き (陰影) もこの画像から出すので、CPU では何も計算しない。
render_mode cull_back, specular_schlick_ggx;

uniform sampler2D height_tex : filter_nearest, repeat_disable;
uniform sampler2D img_tex : source_color, filter_linear_mipmap, repeat_disable;
// 高さ画像の中で使う範囲: (左上の画素 x, y, 幅 [画素])
uniform vec3 h_rect = vec3(0.0, 0.0, 256.0);
// 航空写真の中で使う範囲: (左上 u, v, 幅)
uniform vec3 i_rect = vec3(0.0, 0.0, 1.0);
uniform bool has_img = false;
// 高さ画像が地理院の形式 (x = R*65536 + G*256 + B [0.01 m], 2^23 = 値なし = 海)
uniform bool gsi = false;
// 高さ画像 1 画素の幅 [m]
uniform float texel_m = 100.0;
// タイルの縁から下ろす「すそ」の深さ [m] (となりのタイルとの隙間を隠す)
uniform float skirt = 10.0;
// タイル 1 辺の網の目の数 (Terrain.GRID_N)。頂点の間隔 [画素] = h_rect.z / grid_n
uniform float grid_n = 24.0;
// 深さの精度が粗い描き方 (OpenGL) で、遠くの海岸が海面とちらつかないよう、
// 海面に近い陸は少し上げ、海底は少し下げる。その量 = fight_k / near * 距離^2 (0 なら何もしない)
uniform float fight_k = 0.0;

#include "res://sim/canal/canal_water.gdshaderinc"

varying float v_h;
uniform bool polar = false;   // 南極: 写真の無い所と、写真では海になっている棚氷を、氷の色にする
varying vec2 v_wxz;
// これより浅い海底は描かない (海面の上に置いて画素を捨てる)
const float SHELF = 5.0;

float hdec(ivec2 p) {
	p = clamp(p, ivec2(0), ivec2(255));
	vec3 c = round(texelFetch(height_tex, p, 0).rgb * 255.0);
	if (gsi) {
		float x = c.r * 65536.0 + c.g * 256.0 + c.b;
		// 運河の湖: 2^23 + 水面の高さ [cm] (LandMask)。高さは水面のすぐ下
		if (x > 8388608.0 && x < 12582912.0) {
			return (x - 8388608.0) * 0.01 - 0.5;
		}
		// 海抜 0 m より低い陸 (東京の下町など) も陸として描く
		return x == 8388608.0 ? -0.5 : max((x < 8388608.0 ? x : x - 16777216.0) * 0.01, 0.05);
	}
	return c.r * 256.0 + c.g + c.b / 256.0 - 32768.0;
}

float hbil(vec2 t) {
	t -= 0.5;
	vec2 f = fract(t);
	ivec2 i = ivec2(floor(t));
	return mix(mix(hdec(i), hdec(i + ivec2(1, 0)), f.x),
		mix(hdec(i + ivec2(0, 1)), hdec(i + ivec2(1, 1)), f.x), f.y);
}

// 陸なら 1、海なら 0 (画素 p)
float landi(ivec2 p) {
	if (gsi) {
		vec3 c = round(texelFetch(height_tex, clamp(p, ivec2(0), ivec2(255)), 0).rgb * 255.0);
		float x = c.r * 65536.0 + c.g * 256.0 + c.b;
		return x >= 8388608.0 && x < 12582912.0 ? 0.0 : 1.0;
	}
	return hdec(p) > 0.0 ? 1.0 : 0.0;
}

// 水の画素の水面の海抜 [m] (海・低い川 = 0、高い川・湖 = その高さ)。陸なら -1e9
float wlevel(ivec2 p) {
	if (!gsi) {
		return hdec(p) > 0.0 ? -1e9 : 0.0;
	}
	vec3 c = round(texelFetch(height_tex, clamp(p, ivec2(0), ivec2(255)), 0).rgb * 255.0);
	float x = c.r * 65536.0 + c.g * 256.0 + c.b;
	if (x == 8388608.0) {
		return 0.0;
	}
	return x > 8388608.0 && x < 12582912.0 ? (x - 8388608.0) * 0.01 : -1e9;
}

vec4 bspline(float f) {
	float f2 = f * f;
	float f3 = f2 * f;
	return vec4(1.0 - 3.0 * f + 3.0 * f2 - f3, 3.0 * f3 - 6.0 * f2 + 4.0, -3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0, f3) / 6.0;
}

// 陸らしさ 0..1 (0.5 が海岸線)。陸/海を 3 次の B スプラインでならすので、海岸線が画素の階段にならず滑らかな曲線になる。
// まわり 2x2 がみな同じなら答えは決まる (B スプラインの内側 2x2 の重みは 25/36 以上) ので、海岸のそばだけ 4x4 を読む
float land_s(vec2 t) {
	t -= 0.5;
	ivec2 i = ivec2(floor(t));
	vec2 f = fract(t);
	float s4 = landi(i) + landi(i + ivec2(1, 0)) + landi(i + ivec2(0, 1)) + landi(i + ivec2(1, 1));
	if (s4 == 0.0 || s4 == 4.0) {
		return s4 * 0.25;
	}
	vec4 wx = bspline(f.x);
	vec4 wy = bspline(f.y);
	float s = 0.0;
	for (int y = 0; y < 4; y++) {
		vec4 r = vec4(landi(i + ivec2(-1, y - 1)), landi(i + ivec2(0, y - 1)), landi(i + ivec2(1, y - 1)), landi(i + ivec2(2, y - 1)));
		s += wy[y] * dot(wx, r);
	}
	return s;
}

void vertex() {
	vec2 tp = h_rect.xy + UV * h_rect.z;
	float h = hbil(tp);
	// 海岸: 網の目は高さ画像より粗い (頂点の間 8〜16 画素) ので、岸の画素で切り抜いた地面の縁が、
	// 隣の水の頂点との間の斜めの面の途中 (水面より高い所) になり、縁の下にすき間が見える。
	// 頂点のまわり 1 目の中に水があれば、その頂点を水面のすぐ上まで下げて、縁が水面に着くようにする
	float v_hw = 1e9;
	if (h > 0.0) {
		float st = h_rect.z / grid_n;
		float hw = 1e9;
		// 8 方向に 1 目先まで 8 歩ずつ調べる (1 目の円の上だけだと、網の目より細い川 (上流など) を見落とし、
		// 川の上に地面がかぶって船や航跡が隠れる)
		for (int k = 0; k < 8; k++) {
			float a = float(k) * 0.785398;
			vec2 dk = vec2(cos(a), sin(a)) * st * 0.125;
			for (int j = 1; j <= 8; j++) {
				ivec2 q = ivec2(floor(tp + dk * float(j)));
				if (landi(q) < 0.5) {
					hw = min(hw, hdec(q));
				}
			}
		}
		v_hw = hw;
	}
	v_h = h;
	// 海岸のあたり (海底の深さが無く 0 m になっている海も含む) は海面より少し上に置き、
	// 海の画素は fragment() で捨てる。海岸線は網の目ではなく高さ画像の画素の細かさで決まる
	float off = 0.3;
	if (fight_k > 0.0 && PROJECTION_MATRIX[3][3] < 0.5) {
		// 深さの精度が粗い描き方 (OpenGL) で、遠くの海岸が海面とちらつかないよう、距離の 2 乗で離す
		float n = PROJECTION_MATRIX[3][2] / (PROJECTION_MATRIX[2][2] - 1.0);
		vec3 wp = (MODEL_MATRIX * vec4(VERTEX.x, 0.0, VERTEX.z, 1.0)).xyz;
		float d = length(wp - INV_VIEW_MATRIX[3].xyz);
		off = max(off, min(fight_k / max(n, 0.01) * d * d, 1500.0));
	}
	if (v_hw < 1e8) {
		// 水面 + 離す量 + 0.4 m まで (縁の下のすき間を残さない。波の山は岸の低い帯に少しかかる)
		h = min(h, max(v_hw, 0.0) + off + 0.4);
		v_h = h;
	}
	float y = h > -SHELF ? max(h, off) : min(h, -off);
	if (canal_k.z > 0.0) {
		// 自船が海より高い水面にいる (運河): 離すのはその水面に近い陸だけ
		float r = h - canal_k.z;
		y = canal_k.z + (r > -1.0 ? max(r, off) : r);
	}
	if (COLOR.r > 0.5) {
		y -= skirt;
	}
	// 地球の丸み: 海面 (ocean.gdshader) と同じく、カメラから離れるほど下げる
	vec3 wq = (MODEL_MATRIX * vec4(VERTEX.x, 0.0, VERTEX.z, 1.0)).xyz;
	v_wxz = wq.xz;
	vec2 dc = wq.xz - CAMERA_POSITION_WORLD.xz;
	y -= dot(dc, dc) / (2.0 * 6371000.0);
	VERTEX.y = y;
}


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

const vec3 ICE = vec3(0.8, 0.86, 0.94);

void fragment() {
	if (in_dry(v_wxz) || canal_chamber(v_wxz)) {
		discard;   // 乾ドックの穴 (ドックの網が見える)
	}
	vec2 tp = h_rect.xy + UV * h_rect.z;
	// 水の画素: 自船と同じ高さの水 (海、または自船のいる川) は捨てて波のある海面を見せる。
	// ほかの高さの川・湖は、その水面の高さの平らな水として描く
	bool still = false;
	if (v_h > -SHELF - 20.0 && land_s(tp) < 0.5) {
		ivec2 i0 = ivec2(floor(tp - 0.5));
		float wl = max(max(wlevel(i0), wlevel(i0 + ivec2(1, 0))), max(wlevel(i0 + ivec2(0, 1)), wlevel(i0 + ivec2(1, 1))));
		if (wl < -1e8 || (abs(wl - river_k.w) < 1.5 && (!river_on() || river_own(v_wxz)))) {
			discard;   // 海 (海面が見える)
		}
		still = true;
	}
	float hx = (hbil(tp + vec2(1.0, 0.0)) - hbil(tp - vec2(1.0, 0.0))) / (2.0 * texel_m);
	float hz = (hbil(tp + vec2(0.0, 1.0)) - hbil(tp - vec2(0.0, 1.0))) / (2.0 * texel_m);
	vec3 nw = normalize(vec3(-hx, 1.0, -hz));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	vec3 col;
	if (has_img) {
		col = texture(img_tex, i_rect.xy + UV * i_rect.z).rgb;
		if (gsi) {
			// 標高タイルに無く足した埋立地 (LandMask, 4.01 m)。写真が古く海のまま (青みがかる) なら舗装の色にする
			vec3 c = round(texelFetch(height_tex, clamp(ivec2(floor(tp)), ivec2(0), ivec2(255)), 0).rgb * 255.0);
			if (c.r * 65536.0 + c.g * 256.0 + c.b == 401.0) {
				col = mix(col, vec3(0.55, 0.55, 0.53), smoothstep(0.0, 0.04, col.b - col.r));
			}
		}
		// 空中写真は上空の霞と撮影時の明るさを含む。地面の反射率 (0.05〜0.25) に近づけ、霞で失われた彩りを少し戻す
		float l = dot(col, vec3(0.2126, 0.7152, 0.0722));
		vec3 raw = col;
		col = max(mix(vec3(l), col, 1.25), vec3(0.0)) * 0.55;
		if (polar) {
			col = mix(col, ICE, smoothstep(0.02, 0.1, raw.b - raw.r) * (1.0 - smoothstep(0.35, 0.6, l)));
		}
	} else if (polar) {
		col = ICE;
	} else {
		// 写真が無いところ: 高さと傾きで塗る (海底・砂浜・草地・岩・雪)
		float slope = 1.0 - nw.y;
		col = mix(vec3(0.06, 0.09, 0.05), vec3(0.13, 0.12, 0.09), smoothstep(300.0, 1500.0, v_h));
		col = mix(col, vec3(0.16, 0.14, 0.11), smoothstep(0.15, 0.4, slope));
		col = mix(col, vec3(0.3, 0.28, 0.22), 1.0 - smoothstep(0.0, 4.0, v_h));
		col = mix(col, vec3(0.7, 0.72, 0.75), smoothstep(2600.0, 3200.0, v_h) * (1.0 - smoothstep(0.3, 0.6, slope)));
		col = mix(col, vec3(0.1, 0.12, 0.12), 1.0 - smoothstep(-6.0, -1.0, v_h));
	}
	ALBEDO = col;
	ROUGHNESS = 0.92;
	SPECULAR = 0.25;
	if (still) {
		ALBEDO = vec3(0.025, 0.06, 0.075);
		ROUGHNESS = 0.12;
		SPECULAR = 0.5;
		NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	}
}
