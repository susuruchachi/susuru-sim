shader_type spatial;
// 遠くの街並み (Skyline): 高い建物と塔の簡単な柱。霞は Environment の霧がかける。
// UV2 = (建物の高さ [m], 屋根なら 1)。COLOR.rgb = 壁の色, COLOR.a = 建物ごとの乱数
// CUSTOM0 = (建物の中心 x, z [タイル内 m], 中心から一番遠い角までの距離 [m], -)
render_mode cull_back, specular_schlick_ggx;
#include "res://sim/terrain/marks.gdshaderinc"

uniform float night = 0.0;
// この距離より近い建物は Buildings / PLATEAU が描く
uniform float near_r = 0.0;

void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(CUSTOM0.x, 0.0, CUSTOM0.y, 1.0)).xyz;
	float d = distance(c.xz, CAMERA_POSITION_WORLD.xz);
	// 1 画素が見込む角 [rad]
	float px = 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	// PLATEAU の本物が出ているランドマークは消す
	if (d < near_r || UV2.x < d * px || mark_at(c.xz) == 2) {
		VERTEX = vec3(0.0);
	} else {
		// 幅が 1 画素ほどより細いと、ちらついたり消えたりするので太らせる
		float need = d * px * 0.7;
		float r = max(CUSTOM0.z, 1.0);
		if (r < need) {
			VERTEX.xz = CUSTOM0.xy + (VERTEX.xz - CUSTOM0.xy) * (need / r);
		}
		// 地球の丸み (地形・海面と同じ)
		vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		vec2 dc = wp.xz - CAMERA_POSITION_WORLD.xz;
		VERTEX.y -= dot(dc, dc) / (2.0 * 6371000.0);
	}
}

void fragment() {
	float roof = UV2.y;
	ALBEDO = mix(COLOR.rgb, COLOR.rgb * 0.5, roof);
	ROUGHNESS = 0.75;
	SPECULAR = 0.35;
	// 夜: 窓の明かりが集まって、壁がぼんやり光って見える
	float lit = 0.06 + 0.14 * fract(COLOR.a * 7.31);
	EMISSION = vec3(1.0, 0.82, 0.58) * lit * night * (1.0 - roof);
}
