shader_type spatial;
// 海底 (砂地)。形は水深の格子から underwater.gd が作る。水中にいる間だけ描く
render_mode specular_disabled;
#include "res://sim/env/underwater.gdshaderinc"
#include "res://sim/env/caustics.gdshaderinc"
uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
varying vec3 v_p;

void vertex() {
	v_p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 q = v_p.xz;
	float big = texture(foam_tex, q / 61.0).r;
	float mid = texture(foam_tex, q / 11.0 + 0.3).r;
	float fine = texture(foam_tex, q / 1.7).r;
	// 波の往復で砂にできる、うねった筋 (砂紋)。遠くでは消す
	float near = 1.0 - smoothstep(4.0, 22.0, distance(v_p, CAMERA_POSITION_WORLD));
	float w = (q.x * 0.9 + q.y * 0.4) * 9.0 + big * 14.0 + mid * 5.0;
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	n = normalize(n + vec3(0.9, 0.0, 0.4) * (cos(w) * 0.22 * near) + vec3(mid - 0.5, 0.0, big - 0.5) * 0.35);
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec3 sand = mix(vec3(0.24, 0.21, 0.16), vec3(0.12, 0.11, 0.085), smoothstep(0.35, 0.75, big * 0.6 + mid * 0.4));
	sand *= 0.8 + 0.4 * fine;
	// 光は目の深さまで届いた分なので、海底までの残りの水で弱める
	vec3 t = exp(-uw_kd * clamp(CAMERA_POSITION_WORLD.y - v_p.y, -30.0, 200.0));
	ALBEDO = out_color(sand * min(t, vec3(1.5)));
	EMISSION = out_color(sand * t * uw_sun_c * caustics(v_p) * 0.9);
	ROUGHNESS = 1.0;
	// 遠くは、その向きに見える水の明るさへ溶け込ませる (海底の網の端が見えない)
	vec3 dir = v_p - CAMERA_POSITION_WORLD;
	float d = length(dir);
	FOG = vec4(water_radiance(dir / d), 1.0 - exp(-uw_beam * d));
}
