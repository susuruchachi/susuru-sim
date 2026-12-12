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
			float c = max(dot(n, d * inversesqrt(d2 + 1e-6)), 0.0);
			// 塊の広がりの中では向きによる差を弱める (広い面から来る光は斜めからも届く)
			c = mix(c, 1.0, s2 / (d2 + s2) * 0.5);
			e += cols[i].rgb * (pts[i].w * c / (d2 + s2) * w * w);
		}
	}
	vec4 base = albedo_col;
	if (has_tex) {
		base *= texture(albedo_tex, UV);
	}
	ALBEDO = base.rgb * e * strength;
}
