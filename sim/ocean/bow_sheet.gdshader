shader_type spatial;
// 船首の水の膜 (bow_sheet.gd)。根元は厚い水、上の縁と後ろへ行くほど裂けて白いしぶきになる。
//   UV  = (船首材から後ろへ流れた距離 [m], 膜に沿った高さ [m])
//   UV2 = (落ちるまでの時間の割合 0..1, 初めの速さの割合 0..1)
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float u_travel = 0.0;   // 船が進んだ距離 [m] (模様を水と一緒に後ろへ流す)
uniform float u_size = 2.0;     // 膜の高さ [m]

void fragment() {
	float along = UV.x - u_travel;
	float s = u_size;
	// 流れに沿って伸びた筋と、細かい粒
	float a = texture(foam_tex, vec2(along / (s * 7.0), UV.y / (s * 1.6) - UV2.x * 0.5)).r;
	float b = texture(foam_tex, vec2(along / (s * 2.2) + 0.37, UV.y / (s * 0.8) + UV2.x * 0.3)).r;
	float c = texture(foam_tex, vec2(along / (s * 0.7), UV.y / (s * 0.35))).r;
	float pat = a * 0.4 + b * 0.35 + c * 0.25;
	// 水の量: 上の縁と、時間がたった所ほど少ない
	float age = UV2.x;
	float cover = (1.0 - 0.75 * smoothstep(0.45, 1.0, UV2.y)) * (1.0 - smoothstep(0.35, 1.0, age));
	// (foam_tex の明るさは中央値 0.27)
	float th = 0.52 - 0.42 * cover;
	float al = smoothstep(th - 0.07, th + 0.09, pat);
	al *= smoothstep(1.0, 0.8, age) * smoothstep(1.0, 0.86, UV2.y);
	// 船首材のすぐ後ろは、まだ砕けていない透けた水
	float white = clamp(0.3 + 1.5 * age + 0.5 * UV2.y + 2.5 * (pat - 0.28), 0.0, 1.0);
	ALBEDO = mix(vec3(0.16, 0.36, 0.40), vec3(0.90, 0.93, 0.95), white);
	// 厚い所と薄い所の明暗 (一面の白い板に見えないように)
	ALBEDO *= mix(0.62, 1.0, smoothstep(0.12, 0.42, b * 0.6 + c * 0.4));
	ALPHA = al * mix(0.6, 0.93, white);
	ROUGHNESS = 0.6;
	SPECULAR = 0.3;
	// 薄い膜は光を通すので、日の当たらない側も明るい
	BACKLIGHT = vec3(0.5);
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz + 0.6 * VIEW);
}
