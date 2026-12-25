// 水中の見え方で共通の式 (値は sim/env/underwater.gd が入れる)。
// 水の中では、どちらを向いても水に散乱された光が見える。上ほど明るく、下ほど暗い。
uniform vec3 uw_up = vec3(0.0);     // 真上・水平・真下を向いたときの水の明るさ (今の目の深さで)
uniform vec3 uw_side = vec3(0.0);
uniform vec3 uw_down = vec3(0.0);
uniform vec3 uw_sun = vec3(0.0, 1.0, 0.0);   // 水中で太陽 (月) が見える向き (水面で屈折した後)
uniform vec3 uw_sun_c = vec3(0.0);  // 今の目の深さに届く直射光の色
uniform vec3 uw_kd = vec3(0.3, 0.07, 0.05);  // 深さ 1 m ごとに弱まる割合 (赤が一番早く消える)
uniform float uw_beam = 0.05;       // 視線に沿って弱まる割合 [1/m]

vec3 water_radiance(vec3 d) {
	vec3 c = d.y > 0.0 ? mix(uw_side, uw_up, smoothstep(0.0, 1.0, d.y)) : mix(uw_side, uw_down, smoothstep(0.0, 0.9, -d.y));
	// 太陽の側は前方散乱でぼんやり明るい (水平では 0。霧の色 = uw_side とそろえる)
	float g = max(dot(d, uw_sun), 0.0) * smoothstep(0.0, 0.5, d.y);
	return c * (1.0 + 0.9 * g * g * g);
}

// OpenGL (Compatibility) はシェーダーが出した色を sRGB とみなして直すので、先に sRGB にしておく。
// 0 = そのまま (Mobile), それ以外 = OpenGL で、今の露出
uniform float uw_gl = 0.0;
vec3 out_color(vec3 c) {
	c = max(c, vec3(0.0));
	return uw_gl > 0.0 ? mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)) : c;
}

// 光を足して描くときの色。OpenGL では画面の色 (トーンマップと sRGB の後) に足されて、暗い光ほど明るくなりすぎるので、
// 直した後の増え方がほぼ同じになるよう弱める
vec3 add_color(vec3 c) {
	return uw_gl > 0.0 ? out_color(c * min(max(c.r, max(c.g, c.b)) * uw_gl, 1.0)) : c;
}
