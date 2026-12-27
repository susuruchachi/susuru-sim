shader_type spatial;
// 星図の恒星: 本当の位置 [光年] に置いた点。明るさは、見ている所からの見かけの等級
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 focus;                // 注目点 [光年] (星図の座標)
uniform float scale = 1.0;         // 1 光年の長さ
uniform float size = 1.0;
uniform float most = 4e4;          // 遠すぎる星は、同じ向きのここに描く
varying float a;

void vertex() {
	vec3 p = (VIEW_MATRIX * vec4((VERTEX - focus) * scale, 1.0)).xyz;
	float d = length(p / scale);                       // 光年
	float m = UV2.x + 5.0 * log(max(d, 1e-3) / 32.61564) / 2.302585;
	p *= min(most / max(length(p), 1e-9), 1.0);
	float px = clamp(8.5 - m * 0.9, 3.4, 13.0) * size;
	a = clamp(1.4 - m * 0.11, 0.4, 1.0);
	p.xy += (UV * 2.0 - 1.0) * px * max(-p.z, 0.01) / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	POSITION = PROJECTION_MATRIX * vec4(p, 1.0);
}

void fragment() {
	float g = max(1.0 - length(UV - 0.5) * 2.0, 0.0);
	ALBEDO = mix(COLOR.rgb, vec3(1.0), smoothstep(0.6, 1.0, g));
	ALPHA = a * (g * g * 0.8 + pow(g, 5.0));
}
