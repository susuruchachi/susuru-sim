shader_type spatial;
// ほかの天体の地面。色 = 天体全体の写真 + 細かい写真のタイル + (近くでは) 砂や小石のむら。大気のある天体では、遠くほどかすむ。
render_mode diffuse_lambert, specular_disabled, ambient_light_disabled, cull_disabled, fog_disabled;

uniform sampler2D map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 map_box;
uniform sampler2D tile : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 tile_box = vec4(0.0, 0.0, 1.0, 1.0);
uniform float tile_on = 0.0;
uniform vec3 tint = vec3(1.0);
uniform float finer = 1.0;            // いちばん細かい段の網が、この 1 枚に何枚並ぶか
uniform float cell = 64.0;            // いちばん細かい段の 1 枚の大きさ [m]
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform vec3 ambient = vec3(0.01);
uniform float flatten = 0.0;          // 月のように、斜めの光でも明るい地面
uniform vec3 fog_col = vec3(0.0);
uniform vec3 sun_mul = vec3(1.0);     // 大気を通った日差しの色
uniform float fog = 0.0;              // 1 m あたりの濃さ (縮める前の長さ)
uniform float shrink = 1.0;           // 縮めて描いている割合

varying float far;

void vertex() {
	far = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz) / shrink;
}

void fragment() {
	vec2 g = map_box.xy + UV * map_box.zw;
	vec3 col = texture(map, g).rgb;
	if (tile_on > 0.0) {
		col = texture(tile, tile_box.xy + clamp(UV, 0.002, 0.998) * tile_box.zw).rgb * tile_on;
	}
	col *= tint;
	// 近くの砂と小石: いちばん細かい段の 1 枚に 1 回と 9 回くり返す
	float near = smoothstep(cell * 60.0, cell * 4.0, far);
	vec3 n = FRONT_FACING ? NORMAL : -NORMAL;      // 継ぎ目を隠す裾の裏側も、表と同じ明るさに
	if (near > 0.0) {
		vec2 q = fract(UV * finer / 64.0) * 64.0;
		vec2 dq = UV * finer;
		float a = textureGrad(grain, q, dFdx(dq), dFdy(dq)).r;
		vec2 dq2 = dq * 9.0;
		vec2 q2 = fract(UV * finer * 9.0 / 64.0) * 64.0;
		float c = textureGrad(grain, q2, dFdx(dq2), dFdy(dq2)).r;
		float s = (a - 0.5) * 0.7 + (c - 0.5) * 0.5 * smoothstep(cell * 6.0, cell * 0.8, far);
		col *= 1.0 + s * 0.7 * near;
		// むらの傾きで、細かい凹凸の影を付ける
		vec3 dp = dFdx(VERTEX);
		vec3 dr = dFdy(VERTEX);
		float hx = dFdx(s);
		float hy = dFdy(s);
		vec3 r1 = cross(dr, n);
		vec3 r2 = cross(n, dp);
		float det = dot(dp, r1);
		vec3 grad = sign(det) * (hx * r1 + hy * r2);
		n = normalize(abs(det) * n - grad * cell * 0.0018 * shrink * near);
	}
	NORMAL = n;
	float f = 1.0 - exp(-far * fog);
	ALBEDO = clamp(col, 0.0, 1.0) * (1.0 - f) * sun_mul;
	ROUGHNESS = 1.0;
	EMISSION = col * ambient * (1.0 - f) + fog_col * f;
}

void light() {
	float d = dot(NORMAL, LIGHT);
	float v = max(dot(NORMAL, VIEW), 0.0);
	float lam = max(d, 0.0);
	// 月の砂は、来た方へ光を返す (Lommel–Seeliger)
	float ls = lam / max(lam + v, 0.05) * 1.6;
	DIFFUSE_LIGHT += mix(lam, ls, flatten) * ATTENUATION * LIGHT_COLOR / PI;
}
