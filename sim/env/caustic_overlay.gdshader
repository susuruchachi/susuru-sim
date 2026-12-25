shader_type spatial;
// 船体に映る光の網目。水中にいる間だけ、船の材質の上に重ねて描く
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
#include "res://sim/env/underwater.gdshaderinc"
#include "res://sim/env/caustics.gdshaderinc"
varying vec3 v_p;
varying vec3 v_n;

void vertex() {
	v_p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	if (v_p.y > 0.3) {
		discard;
	}
	vec3 n = FRONT_FACING ? v_n : -v_n;
	// 横や下を向いた面にも、水の中で散らばった光で少し映る
	float lit = 0.15 + 0.85 * max(dot(n, uw_sun), 0.0);
	float d = distance(v_p, CAMERA_POSITION_WORLD);
	ALBEDO = add_color(uw_sun_c * caustics(v_p) * lit * 0.5 * exp(-uw_beam * d));
}
