shader_type spatial;
// 光る面 (emission) から周りの面に届く光を、元の材質の上に足して描く (材質の next_pass)。
// 本物の光をたくさん置くと 1 つごとに描き直しが要って重いので、光る面を最大 64 個の小さな塊 (点) にまとめ、
// その全部からの照度をこの 1 回の描画で足し合わせる。影 (さえぎり) は無い。
//   1 つの塊から: E = P/π · max(n·l, 0) / (d² + s²)   (P: 塊の放射の強さ, s: 塊の広がり。近くで 1 点だけ白く飛ばない)
// 座標は船 (VehicleLights) を基準にするので、船が動いても点を送り直さなくてよい。
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_tex = false;
uniform vec4 albedo_col : source_color = vec4(1.0);
uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset = vec3(0.0);
// 世界 → 船の座標
uniform mat4 to_local;
// xyz: 塊の位置 (船の座標), w: P/π
uniform vec4 pts[64];
// rgb: 色, a: 広がり s
uniform vec4 cols[64];
uniform int n_pts = 0;
// 塊がある範囲 (船の座標、光の届く距離ぶん広げた箱)
uniform vec3 box_min;
uniform vec3 box_max;
uniform float strength = 1.0;
// 影: 読み込み時に焼き付けた、塊ごと 6 方向の距離の画像 (emit_shadow_bake.gdshader)。1 マス tile 画素、横 24 マス
uniform bool has_shadow = false;
uniform sampler2D shadow_atlas : filter_nearest, repeat_disable;
uniform vec2 atlas_tiles = vec2(24.0, 16.0);
uniform float tile_px = 64.0;
uniform float proj_scale = 1.0;
uniform bool pcf = false;
uniform vec3 face_fwd[6];
uniform vec3 face_right[6];
uniform vec3 face_up[6];

// 焼き付けた距離 (far で割った値): 赤 = 32 段の上位 (64 から 6 おきの値), 緑 = 段の中の端数 (16..239)
float decode(vec4 s) {
	return (floor((s.r * 255.0 - 64.0) / 6.0) + clamp((s.g * 255.0 - 16.0) / 223.0, 0.0, 1.0)) / 32.0;
}

// 光の塊 i から点 v (塊 → 点) が見えるか (0 = 影)
float visible(int i, vec3 v, float far) {
	vec3 a = abs(v);
	int f = a.x >= a.y && a.x >= a.z ? (v.x > 0.0 ? 0 : 1) : (a.y >= a.z ? (v.y > 0.0 ? 2 : 3) : (v.z > 0.0 ? 4 : 5));
	float z = dot(v, face_fwd[f]);
	vec2 p = vec2(dot(v, face_right[f]), dot(v, face_up[f])) / z * proj_scale;
	vec2 uv = vec2(0.5 + 0.5 * p.x, 0.5 - 0.5 * p.y);
	float t = float(i * 6 + f);
	vec2 cell = vec2(mod(t, atlas_tiles.x), floor(t / atlas_tiles.x));
	// 比べる距離: 遠いほど手前に寄せる (寄せないと、斜めの面に同心円の縞 (シャドウアクネ) が出る)
	float len = length(v);
	float dn = (len - 0.05 - 0.04 * len) / far - 0.002;
	vec2 lo = vec2(0.5 / tile_px);
	vec2 hi = vec2(1.0 - 0.5 / tile_px);
	if (!pcf) {
		vec4 s = texture(shadow_atlas, (cell + clamp(uv, lo, hi)) / atlas_tiles);
		return step(dn, decode(s));
	}
	// まわり 2x2 画素それぞれで比べ、位置に応じてなめらかに混ぜる (影のふちの階段状のギザギザを消す)
	vec2 tc = clamp(uv, lo, hi) * tile_px - 0.5;
	vec2 fr = fract(tc);
	vec2 b = floor(tc);
	float sv[4];
	for (int k = 0; k < 4; k++) {
		vec2 q = clamp((b + vec2(float(k & 1), float(k >> 1)) + 0.5) / tile_px, lo, hi);
		sv[k] = step(dn, decode(texture(shadow_atlas, (cell + q) / atlas_tiles)));
	}
	return mix(mix(sv[0], sv[1], fr.x), mix(sv[2], sv[3], fr.x), fr.y);
}

varying vec3 lpos;
varying vec3 lnrm;

void vertex() {
	UV = UV * uv1_scale.xy + uv1_offset.xy;
	lpos = (to_local * MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lnrm = (to_local * MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	if (any(lessThan(lpos, box_min)) || any(greaterThan(lpos, box_max))) {
		discard;
	}
	vec3 n = normalize(lnrm) * (FRONT_FACING ? 1.0 : -1.0);
	vec3 e = vec3(0.0);
	for (int i = 0; i < 64; i++) {
		if (i >= n_pts) {
			break;
		}
		vec3 d = pts[i].xyz - lpos;
		float d2 = dot(d, d);
		float s2 = cols[i].a * cols[i].a;
		// 届く距離: 照度が 0.002 まで下がる所。そこで 0 になるようになめらかに
		float r2 = min(pts[i].w / 0.002 + s2, (25.0 + cols[i].a) * (25.0 + cols[i].a));
		if (d2 < r2) {
			float w = 1.0 - d2 / r2;
			float ndl = dot(n, d * inversesqrt(d2 + 1e-6));
			// 面の裏側にある光は届かない (薄い甲板を下の階の光が透けないように)
			if (ndl <= 0.0) {
				continue;
			}
			// 塊の広がりの中では向きによる差を弱める (広い面から来る光は斜めからも届く)。真横に近づくと 0 へ
			float c = mix(ndl, 1.0, s2 / (d2 + s2) * 0.5) * smoothstep(0.0, 0.2, ndl);
			float vis = 1.0;
			if (has_shadow) {
				// 面から少し浮かせて、自分の影で黒くならないように
				vec3 v = lpos + n * (0.05 + 0.03 * sqrt(d2)) - pts[i].xyz;
				vis = visible(i, v, 25.0 + cols[i].a);
			}
			e += cols[i].rgb * (pts[i].w * c / (d2 + s2) * w * w * vis);
		}
	}
	vec4 base = albedo_col;
	if (has_tex) {
		base *= texture(albedo_tex, UV);
	}
	ALBEDO = base.rgb * e * strength;
}
