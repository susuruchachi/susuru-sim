shader_type spatial;
// 水中を漂う細かい粒 (マリンスノー・気泡)。雨 (rain.gdshader) と同じく、カメラのまわりの箱の中で折り返す
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, world_vertex_coords, fog_disabled, shadows_disabled;
#include "res://sim/env/underwater.gdshaderinc"
uniform float uw_time = 0.0;
const float BOX = 14.0;
varying float v_a;

void vertex() {
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 r = VERTEX;
	vec3 p = r * BOX + vec3(0.05, -0.03, 0.03) * uw_time
		+ vec3(sin(uw_time * 0.5 + r.y * 40.0), sin(uw_time * 0.37 + r.z * 40.0), cos(uw_time * 0.43 + r.x * 40.0)) * 0.12;
	p = cam + (fract((p - cam) / BOX + 0.5) - 0.5) * BOX;
	float d = distance(p, cam);
	float size = max(0.004 + 0.008 * r.x * r.x, 0.0016 * d);
	v_a = smoothstep(0.3, 1.2, d) * (1.0 - smoothstep(0.25, 0.5, d / BOX)) * (p.y < -0.2 ? 1.0 : 0.0) * (0.3 + 0.7 * r.z);
	VERTEX = p + (INV_VIEW_MATRIX[0].xyz * UV.x + INV_VIEW_MATRIX[1].xyz * UV.y) * size;
}

void fragment() {
	ALBEDO = out_color(uw_up * 1.5 + uw_sun_c * 0.06);
	ALPHA = 0.6 * v_a * (1.0 - smoothstep(0.3, 1.0, length(UV)));
}
