// 流氷の見た目。海面 (ocean.gdshader) が描く遠くの氷盤と、船のまわりの立体の氷盤 (ice_floe.gdshader) で同じ色にする。
// 模様は 1024 m のくり返し (tools/make_ice_floes.py)。1 枚ごとの有無は順位 (ice_rank) と区画の番号から決める (IceFloes.present と同じ式)
uniform sampler2D ice_pat : filter_linear, repeat_enable;
uniform sampler2D ice_rank : filter_nearest, repeat_disable;
uniform sampler2D ice_state : filter_nearest, repeat_disable;   // 1 = ここには描かない (立体で描いている・船が砕いた)
uniform sampler2D ice_noise : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 u_ice_off = vec2(0.0);
uniform vec4 u_ice = vec4(0.0);      // (氷盤のある割合, すき間 [m], 砕けた氷の量, 覆う割合)

// (氷盤の濃さ 0〜1, 縁からの距離 [m], 氷盤ごとの乱数, 船が通った跡なら 1)
vec4 ice_cell(vec2 q, float fp) {
	vec2 uv = q / 1024.0;
	float d = texture(ice_pat, uv).r * 31.875;
	vec2 gb = texelFetch(ice_pat, ivec2(fract(uv) * 1023.999), 0).gb;
	int hi = int(gb.y * 255.0 + 0.5);
	int id = int(gb.x * 255.0 + 0.5) + 256 * (hi % 4);
	// 区画の境をまたぐ氷盤は、種のある方の区画のものとして数える
	int nb = hi / 4;
	vec2 tl = mod(floor(uv) + vec2(float(nb / 3 - 1), float(nb % 3 - 1)) + 8.0, 8.0);
	float rnd = fract(texelFetch(ice_rank, ivec2(id, 0), 0).r + fract((tl.x * 5.0 + tl.y * 3.0) * 0.618034));
	float gone = texelFetch(ice_state, ivec2(id, int(tl.y * 8.0 + tl.x + 0.5)), 0).r;
	float w = max(0.12, fp * 0.6);
	float m = rnd < u_ice.x && gone < 0.5 ? smoothstep(u_ice.y - w, u_ice.y + w, d) : 0.0;
	return vec4(m, d - u_ice.y, fract(rnd * 7.31 + float(id) * 0.137), gone);
}

// 氷の面の色と傾き。q = 模様の座標、e = 縁からの距離
vec3 ice_surface(vec2 q, float e, float rnd, float fp, out vec2 slope) {
	float n1 = texture(ice_noise, q / 61.0 + rnd).r;
	float n2 = texture(ice_noise, q / 13.0 + rnd * 3.0).r;
	float fine = 1.0 - smoothstep(0.3, 2.5, fp);
	// 雪の吹きだまりと、押し合ってできた盛り上がり (縁に沿う)
	vec2 h = vec2(texture(ice_noise, (q + vec2(1.5, 0.0)) / 29.0 + rnd * 3.0).r, texture(ice_noise, (q + vec2(0.0, 1.5)) / 29.0 + rnd * 3.0).r) - texture(ice_noise, q / 29.0 + rnd * 3.0).r;
	slope = h * 0.2 * fine;
	vec3 snow = mix(vec3(0.80, 0.84, 0.88), vec3(0.90, 0.92, 0.94), smoothstep(0.25, 0.7, n1)) * (0.93 + 0.07 * rnd);
	// 雪の薄い所は青みのある氷
	snow = mix(snow, vec3(0.58, 0.72, 0.80), 0.55 * smoothstep(0.55, 0.85, 1.0 - n1) * smoothstep(0.35, 0.65, n2));
	// 波をかぶる縁は、ぬれて青い
	return mix(vec3(0.50, 0.68, 0.76), snow, smoothstep(0.0, 0.9, e + 0.5 * (n2 - 0.4)) * fine + 1.0 - fine);
}

// すき間に浮く、砕けた小さな氷のかけら (0〜1)
float ice_brash(vec2 q, float amount, float fp) {
	float a = texture(ice_noise, q / 9.0).r * 0.6 + texture(ice_noise, q / 3.1 + 0.4).r * 0.5;
	return mix(smoothstep(1.02 - amount * 0.75, 1.10 - amount * 0.75, a + 0.22), amount * 0.6, smoothstep(0.4, 3.0, fp));
}
