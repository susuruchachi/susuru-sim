// 波のレンズで集まった光の網目模様。水面の点へ太陽の向きに戻って模様を読むので、斜めの日差しなら模様も斜めに映る
uniform sampler2D caustic_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float uw_time = 0.0;

float caustics(vec3 p) {
	vec2 q = p.xz - uw_sun.xz / max(uw_sun.y, 0.3) * p.y;
	float a = texture(caustic_tex, q / 9.0 + vec2(uw_time * 0.021, uw_time * 0.013)).r;
	float b = texture(caustic_tex, vec2(q.y, -q.x) / 7.3 + vec2(-uw_time * 0.017, uw_time * 0.024)).r;
	float c = min(a, b);
	// 浅すぎる所 (焦点の手前) と深い所 (光が混ざる) では網目がぼける
	float depth = max(-p.y, 0.0);
	return c * c * 3.0 * smoothstep(0.0, 1.5, depth) * exp(-depth / 25.0);
}
