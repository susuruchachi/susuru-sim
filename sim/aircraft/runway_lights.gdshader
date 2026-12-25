shader_type spatial;
// 滑走路の灯火 (Airports)。COLOR = 端 1 の側 (dir1 と同じ向きに進むとき) から見た色、INSTANCE_CUSTOM = 反対から見た色
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform float night = 0.0;
uniform vec3 dir1 = vec3(0.0, 0.0, -1.0);
varying vec3 v_c;
varying vec2 v_q;

void vertex() {
	vec3 wp = MODEL_MATRIX[3].xyz;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 to = wp - cam;
	float d = length(to);
	wp.y -= dot(to.xz, to.xz) / (2.0 * 6371000.0);
	v_q = UV * 2.0 - 1.0;
	float side = dot(to / max(d, 0.1), dir1);
	vec3 c = side > 0.0 ? COLOR.rgb : INSTANCE_CUSTOM.rgb;
	// 昼は近くでだけうっすら見える (PAPI・進入灯は昼も点いている)
	float day = 0.35 / (1.0 + d / 2500.0);
	v_c = c * mix(day, 1.0, night);
	vec4 vp = VIEW_MATRIX * vec4(wp, 1.0);
	float pix = 2.0 * -vp.z / (VIEWPORT_SIZE.y * PROJECTION_MATRIX[1][1]);
	float s = max(0.35, pix * mix(1.6, 2.6, night));
	v_c *= clamp(0.35 / s + 0.45, 0.45, 1.0) / (1.0 + d / 12000.0);
	vp.xyz *= 1.0 - clamp(0.002 + d * 2e-6, 0.0, 0.04);
	vp.xy += v_q * s;
	POSITION = PROJECTION_MATRIX * vp;
}

void fragment() {
	float r2 = dot(v_q, v_q);
	if (r2 > 1.0) {
		discard;
	}
	ALBEDO = v_c * (exp(-r2 * 7.0) * 2.8 + (1.0 - r2) * (1.0 - r2) * 0.4);
}
