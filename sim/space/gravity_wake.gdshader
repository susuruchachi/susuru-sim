shader_type spatial;
// 密度境界面の引き波。船首と船尾から出る波 (ケルビンの波) の山を、深い水の波の式から 1 画素ずつ求める。
// 面の座標: UV2 = (横, 船首から後ろへの距離) [船体の長さ = 1]
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float k0 = 5.0;        // 波の数 g / U² (長さ 1 = 船体)
uniform float bend = 0.0;      // 旋回で跡が曲がる強さ
uniform float beam = 0.1;      // 船の幅の半分
uniform float power = 0.0;
uniform float reach = 5.0;
uniform vec3 tint : source_color = vec3(0.45, 0.7, 1.0);

float crest(float ph) {
	return pow(0.5 + 0.5 * cos(ph), 3.0);
}

// 点 (y, x) に届く、源からの 2 つの波 (広がる波と横の波)
float kelvin(float y, float x) {
	if (x < 0.02) return 0.0;
	float q = x * x - 8.0 * y * y;
	float a = max(abs(y), 0.0005);
	float edge = smoothstep(-0.02, 0.06, q / (x * x));
	if (edge <= 0.0) return 0.0;
	float s = sqrt(max(q, 0.0));
	float t1 = (x + s) / (4.0 * a);
	float t2 = (x - s) / (4.0 * a);
	// 位相 = k0 (x - a t) √(1 + t²)
	float p1 = k0 * (x - a * t1) * sqrt(1.0 + t1 * t1);
	float p2 = k0 * (x - a * t2) * sqrt(1.0 + t2 * t2);
	float cusp = 1.0 + 1.6 * exp(-q / (x * x) * 9.0);
	float d = 1.0 / sqrt(1.0 + 2.0 * x);
	// 細かすぎる波は画素に収まらないので消す
	float fine = 1.0 - smoothstep(1.5, 3.0, fwidth(p1));
	return edge * d * cusp * (crest(p1) * fine * smoothstep(9.0, 2.0, t1) + 0.45 * crest(p2));
}

void fragment() {
	float x = UV2.y;
	float y = UV2.x - bend * x * x;
	float h = kelvin(y - beam * 0.4, x) + kelvin(y + beam * 0.4, x) + 0.7 * kelvin(y, x - 0.95);
	float out_k = (1.0 - smoothstep(0.55 * reach, reach, x)) * smoothstep(-0.05, 0.1, x);
	float gap = smoothstep(beam * 0.7, beam * 1.3, abs(y)) + step(1.0, x);
	ALBEDO = tint * h * out_k * min(gap, 1.0) * power;
}
