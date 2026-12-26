shader_type spatial;
render_mode cull_disabled;
// 氷山。割れた面の荒さ、横じまの層、波が削った水ぎわの溝、水の中の青緑
uniform sampler2D ice_noise : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec3 u_size = vec3(1.0);
uniform float u_seed = 0.0;
uniform float u_below = 3.0;   // 水の下は、上の高さの何倍深いか
varying vec3 v_p;
varying vec3 v_wn;

void vertex() {
	if (VERTEX.y < 0.0) VERTEX.y *= u_below;
	v_p = VERTEX * u_size;
	v_wn = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float tri(vec3 p, vec3 w) {
	return texture(ice_noise, p.zy).r * w.x + texture(ice_noise, p.xz).r * w.y + texture(ice_noise, p.xy).r * w.z;
}

void fragment() {
	vec3 vp = v_p;
	vec3 face = normalize(cross(dFdy(vp), dFdx(vp)));
	face = normalize(mat3(MODEL_MATRIX[0].xyz / u_size.x, MODEL_MATRIX[1].xyz / u_size.y, MODEL_MATRIX[2].xyz / u_size.z) * face);
	vec3 sn = normalize(v_wn);
	face = dot(face, sn) < 0.0 ? -face : face;
	vec3 n = normalize(mix(sn, face, 0.4));
	vec3 w = pow(abs(n), vec3(4.0));
	w /= w.x + w.y + w.z;
	float sc = 1.0 / clamp(u_size.x * 0.35, 4.0, 60.0);
	vec3 q = vp * sc + u_seed;
	float a = tri(q, w);
	float b = tri(q * 4.3, w);
	float e = 0.02;
	vec3 g = vec3(tri(q * 2.0 + vec3(e, 0, 0), w), tri(q * 2.0 + vec3(0, e, 0), w), tri(q * 2.0 + vec3(0, 0, e), w)) - tri(q * 2.0, w);
	n = normalize(n - g * 0.9 * (1.0 - 0.6 * w.y));
	float steep = 1.0 - smoothstep(0.35, 0.8, n.y);
	vec3 snow = vec3(0.82, 0.86, 0.90);
	vec3 wall = mix(vec3(0.42, 0.66, 0.80), vec3(0.74, 0.86, 0.92), smoothstep(0.25, 0.7, a));
	// 積もった年ごとの層
	float band = texture(ice_noise, vec2(vp.y * 0.09 + u_seed, a * 0.15)).r;
	wall = mix(wall, vec3(0.24, 0.52, 0.72), 0.6 * smoothstep(0.55, 0.8, band));
	vec3 col = mix(snow, wall, steep * 0.85) * (0.88 + 0.16 * b);
	// 水ぎわ: ぬれて青い帯
	col = mix(vec3(0.22, 0.52, 0.60), col, smoothstep(-0.2, 1.2 + 0.8 * b, vp.y));
	ALBEDO = clamp(col, 0.0, 0.95);
	// 氷の中を通ってきた光で、日かげの面が青く見える
	BACKLIGHT = vec3(0.08, 0.17, 0.24);
	ROUGHNESS = mix(0.8, 0.45, steep);
	SPECULAR = 0.35;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
