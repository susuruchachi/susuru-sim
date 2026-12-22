shader_type spatial;
// 運河で、自船のいない方の水面 (湖・海・となりの閘室)。波の計算はせず、さざ波の模様だけの平らな水
render_mode cull_disabled, specular_schlick_ggx;
#include "res://sim/canal/canal_water.gdshaderinc"

uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec3 water_color : source_color = vec3(0.07, 0.15, 0.13);
// 描く水面の番号 (-1 = 閘室: 切り抜かない)
uniform int pool = -1;
varying vec2 v_p;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_p = w.xz;
	vec2 dc = w.xz - CAMERA_POSITION_WORLD.xz;
	VERTEX.y -= dot(dc, dc) / (2.0 * 6371000.0);
}

void fragment() {
	if (pool >= 0 && (canal_chamber(v_p) || canal_pool(v_p) != pool)) {
		discard;
	}
	vec2 a = texture(detail_normal, v_p / 23.0 + TIME * vec2(0.012, 0.008)).rg * 2.0 - 1.0;
	vec2 b = texture(detail_normal, v_p / 7.0 - TIME * vec2(0.02, 0.013)).rg * 2.0 - 1.0;
	float far = clamp(length(VERTEX) / 1500.0, 0.0, 1.0);
	vec3 n = normalize(vec3((a + b).x * 0.06, 1.0, (a + b).y * 0.06));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = water_color;
	ROUGHNESS = mix(0.08, 0.3, far);
	SPECULAR = 0.5;
}
