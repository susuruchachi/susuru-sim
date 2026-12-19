shader_type spatial;
// PLATEAU の建物。CUSTOM0 = 建物の中心 (xz, 網からの相対)。
// 中心がカメラから plateau_r より遠い建物は描かない (そこは OSM の箱の建物が出る)。
render_mode cull_back;

global uniform vec3 plateau_cam;
global uniform float plateau_r;
// 双眼鏡で覗いている帯 (始まり xz, 終わり xz) と半径 (0 = なし)。そこは遠くても PLATEAU を出す
global uniform vec4 plateau_focus;
global uniform float plateau_focus_r;

float seg_dist(vec2 p, vec4 s) {
	vec2 ab = s.zw - s.xy;
	float k = clamp(dot(p - s.xy, ab) / max(dot(ab, ab), 1.0), 0.0, 1.0);
	return distance(p, s.xy + ab * k);
}
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_tex = false;
uniform vec3 color : source_color = vec3(0.78, 0.77, 0.74);

void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(CUSTOM0.x, 0.0, CUSTOM0.y, 1.0)).xyz;
	if (distance(c.xz, plateau_cam.xz) > plateau_r && seg_dist(c.xz, plateau_focus) > plateau_focus_r) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	ALBEDO = has_tex ? texture(tex, UV).rgb : color;
	ROUGHNESS = 0.9;
	SPECULAR = 0.3;
}
