// 街明かり (sky_time.gd の set_place が決める)。自然の夜空の何倍明るいかを、天頂と 8 方位の地平線で持つ
uniform float glow_scale = 1.0;
uniform float glow_zenith = 0.0;
uniform vec4 glow_ne = vec4(0.0);   // 北・北東・東・南東
uniform vec4 glow_sw = vec4(0.0);   // 南・南西・西・北西

float city_glow(vec3 dir) {
	float a = fract(atan(dir.x, -dir.z) / 6.2831853 + 1.0) * 8.0;
	int i = int(a) % 8;
	int j = (i + 1) % 8;
	float g0 = i < 4 ? glow_ne[i] : glow_sw[i - 4];
	float g1 = j < 4 ? glow_ne[j] : glow_sw[j - 4];
	float low = 1.0 - clamp(dir.y, 0.0, 1.0);
	return mix(glow_zenith, mix(g0, g1, fract(a)), low * low) * (1.0 + 2.0 * low * low * low);
}

// 画面での明るさ。目は明るさの比を縮めて感じるので、平方根で足す
vec3 city_glow_light(float g) {
	return vec3(0.0140, 0.0120, 0.0100) * glow_scale * sqrt(g);
}
