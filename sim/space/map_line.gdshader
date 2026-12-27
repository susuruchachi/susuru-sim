shader_type spatial;
// 星図の線: 太さが画面でいつも同じ帯。NORMAL = 線の向き、UV.x = 帯のどちら側か、UV.y = 明るさ
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 col : source_color = vec4(1.0);
uniform float px = 1.4;            // 太さ [画素]
uniform float dash = 0.0;          // > 0: 点線の細かさ
varying float side;
varying float glow;
varying float along;

void vertex() {
	vec3 p = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 t = mat3(MODELVIEW_MATRIX) * NORMAL;
	vec3 s = cross(t / max(length(t), 1e-20), normalize(p));
	s /= max(length(s), 1e-4);
	float w = (px + 1.0) * max(-p.z, 0.02) / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	POSITION = PROJECTION_MATRIX * vec4(p + s * UV.x * w, 1.0);
	side = UV.x;
	glow = UV.y;
	along = UV2.x;
}

void fragment() {
	float a = 1.0 - smoothstep(px / (px + 1.0) - 0.35, 1.0, abs(side));
	if (dash > 0.0) a *= step(fract(along * dash), 0.55);
	ALBEDO = col.rgb;
	ALPHA = col.a * a * glow;
}
