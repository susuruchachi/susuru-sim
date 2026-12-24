// パナマ運河: 場所ごとに水面の高さが違う (海 0 m、ガトゥン湖 26 m、ミラフローレス湖 16.5 m、閘室は上下する)。
// 値は PanamaCanal が入れる。canal_k.x = 0 (運河の外) なら何もしない。
global uniform sampler2D canal_pools : filter_nearest, repeat_disable;
// 世界の (x, z) → 水面の地図の uv: (p - xy) * zw
global uniform vec4 canal_uv;
// x: 1 = 使う、y: 自船のいる水面の番号 (-1 = 閉じた閘室の中)、z: 自船のいる高さ [m] (世界の y = 0 の海抜)
global uniform vec4 canal_k;
// 近い閘門の 2 レーン: a = 低い側の扉の x, z と軸の向き、b = 長さ, 幅の半分, 自船と同じ水面の範囲 (軸に沿った距離)
global uniform vec4 canal_a0;
global uniform vec4 canal_b0;
global uniform vec4 canal_a1;
global uniform vec4 canal_b1;
// x, y: 近い閘門の低い側・高い側の水面の番号
global uniform vec4 canal_l;

vec2 canal_st(vec2 p, vec4 a) {
	vec2 d = p - a.xy;
	return vec2(dot(d, a.zw), dot(d, vec2(-a.w, a.z)));
}

bool canal_in(vec2 st, vec4 b) {
	return abs(st.y) < b.y && st.x >= 0.0 && st.x <= b.x;
}

// 閘室の中か (地形はここを描かない)
bool canal_chamber(vec2 p) {
	return canal_k.x > 0.5 && (canal_in(canal_st(p, canal_a0), canal_b0) || canal_in(canal_st(p, canal_a1), canal_b1));
}

// 点 p の水面の番号 (0 海, 1, 2 湖, 255 どれでもない)。閘門のすぐ外は地図 (約 38 m の升) より正確に分ける
int canal_pool(vec2 p) {
	for (int i = 0; i < 2; i++) {
		vec4 b = i == 0 ? canal_b0 : canal_b1;
		if (b.x <= 0.0) {
			continue;
		}
		vec2 st = canal_st(p, i == 0 ? canal_a0 : canal_a1);
		if (abs(st.y) < 160.0) {
			if (st.x > -90.0 && st.x < 0.0) {
				return int(canal_l.x);
			}
			if (st.x > b.x && st.x < b.x + 90.0) {
				return int(canal_l.y);
			}
		}
	}
	vec2 uv = (p - canal_uv.xy) * canal_uv.zw;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return 0;
	}
	return int(textureLod(canal_pools, uv, 0.0).r * 255.0 + 0.5);
}

// 自船のいる水面 (波のある海面 ocean.gdshader) を描く所か
bool canal_own(vec2 p) {
	if (canal_k.x < 0.5) {
		return true;
	}
	vec2 s0 = canal_st(p, canal_a0);
	if (canal_in(s0, canal_b0)) {
		return s0.x >= canal_b0.z && s0.x <= canal_b0.w;
	}
	vec2 s1 = canal_st(p, canal_a1);
	if (canal_in(s1, canal_b1)) {
		return s1.x >= canal_b1.z && s1.x <= canal_b1.w;
	}
	return canal_pool(p) == int(canal_k.y);
}

// 川の水面 (RiverLevel): 自船が海より高い川にいるとき、世界は river_k.w (その水面の海抜) だけ下がっている。
// 波のある海面は river_mask (自船と同じ高さの水の所) の中だけ描く。xy: 地図の北西の角 (世界の x, z)、z: 1 / 地図の幅 [m]
global uniform sampler2D river_mask : filter_linear, repeat_disable;
global uniform vec4 river_k;

bool river_on() {
	return river_k.w > 0.5 && river_k.z > 0.0;
}

// 自船と同じ高さの水か (river_on のときだけ意味がある)
bool river_own(vec2 p) {
	vec2 uv = (p - river_k.xy) * river_k.z;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return false;
	}
	return textureLod(river_mask, uv, 0.0).r > 0.5;
}
