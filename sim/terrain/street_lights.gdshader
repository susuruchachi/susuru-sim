shader_type spatial;
// 街灯 (StreetLights)。4 つの角が同じ点にある板を、ここで広げる。
// COLOR.a = 1: 灯りの玉 (カメラに向く板。遠くでも数画素の大きさは保つ)
// COLOR.a = 0: 足元の路面の明るみ (地面に平らな丸。近くだけ)
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform float night = 0.0;
// この距離より近い灯りは描かない (遠くの z12 の街灯で、近くの z14 と重ならないように)
uniform float min_d = 0.0;
uniform float px = 2.6;
uniform float pool_r = 10.0;
uniform float pool_far = 450.0;

varying float v_kind;
varying float v_fade;
varying vec2 v_q;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	float d = distance(wp, cam);
	v_q = UV * 2.0 - 1.0;
	v_kind = COLOR.a;
	if (night < 0.01 || d < min_d) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	} else if (COLOR.a > 0.5) {
		vec4 vp = VIEW_MATRIX * vec4(wp, 1.0);
		// 1 画素の大きさ [m] (この距離で)
		float pix = 2.0 * -vp.z / (VIEWPORT_SIZE.y * PROJECTION_MATRIX[1][1]);
		float s = max(0.45, pix * px);
		vp.xy += v_q * s;
		POSITION = PROJECTION_MATRIX * vp;
		// 遠いほど弱く (霞)。最小の大きさに広げた分だけ明るさを薄めて、遠くの灯りが太らないように
		v_fade = night / (1.0 + d / 5000.0) * clamp(0.45 / s + 0.5, 0.5, 1.0);
	} else if (d > pool_far + pool_r) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	} else {
		wp.xz += v_q * pool_r;
		POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
		v_fade = night * smoothstep(pool_far, pool_far * 0.6, d);
	}
}

void fragment() {
	float r2 = dot(v_q, v_q);
	if (r2 > 1.0) {
		discard;
	}
	float a;
	if (v_kind > 0.5) {
		// 明るい芯と柔らかいにじみ
		a = exp(-r2 * 9.0) * 3.2 + (1.0 - r2) * (1.0 - r2) * 0.45;
	} else {
		a = (1.0 - r2) * (1.0 - r2) * 0.22;
	}
	ALBEDO = COLOR.rgb * a * v_fade;
}
