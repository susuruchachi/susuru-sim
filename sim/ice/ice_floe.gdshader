shader_type spatial;
// 船のまわりの、押されて動く氷盤 (IceFloes が 1 つの網にまとめて作る)。位置と向きは氷盤の番号 UV2.x で引く
render_mode cull_disabled;
#include "res://sim/ice/ice_look.gdshaderinc"
const int SLOTS = 128;
uniform vec4 u_pose[SLOTS];   // (x, z, 向き, 水面の高さ)
uniform vec4 u_tilt[SLOTS];   // (x への傾き, z への傾き, 0, 0)

varying vec2 v_q;
varying float v_rnd;
varying float v_y;
varying float v_e;

void vertex() {
	int i = int(UV2.x + 0.5);
	vec4 a = u_pose[i];
	float c = cos(a.z);
	float s = sin(a.z);
	vec2 p = vec2(c * VERTEX.x - s * VERTEX.z, s * VERTEX.x + c * VERTEX.z);
	v_y = VERTEX.y;
	v_e = COLOR.r * 40.0;
	VERTEX = vec3(a.x + p.x, a.w + VERTEX.y + dot(p, u_tilt[i].xy), a.y + p.y);
	NORMAL = vec3(c * NORMAL.x - s * NORMAL.z, NORMAL.y, s * NORMAL.x + c * NORMAL.z);
	v_q = UV;
	v_rnd = UV2.y;
}

void fragment() {
	float fp = max(length(fwidth(v_q)), 1e-3);
	vec2 sl;
	vec3 col = ice_surface(v_q, v_e, v_rnd, fp, sl);
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (!FRONT_FACING) n = -n;
	if (n.y > 0.5) {
		n = normalize(vec3(n.x - sl.x, n.y, n.z - sl.y));
	} else {
		// 割れた側面: 上は雪の白、水ぎわは青緑
		col = mix(vec3(0.25, 0.52, 0.58), vec3(0.66, 0.80, 0.85), smoothstep(-0.05, 0.35, v_y));
	}
	ALBEDO = col;
	ROUGHNESS = 0.85;
	SPECULAR = 0.3;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
