shader_type spatial;
// PLATEAU の建物。CUSTOM0 = 建物の中心 (xz, 網からの相対)。
// 中心がカメラから plateau_r より遠い建物は描かない (そこは OSM の箱の建物が出る)。
render_mode cull_back;

global uniform vec3 plateau_cam;
global uniform float plateau_r;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_tex = false;
uniform vec3 color : source_color = vec3(0.78, 0.77, 0.74);

void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(CUSTOM0.x, 0.0, CUSTOM0.y, 1.0)).xyz;
	if (distance(c.xz, plateau_cam.xz) > plateau_r) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	ALBEDO = has_tex ? texture(tex, UV).rgb : color;
	ROUGHNESS = 0.9;
	SPECULAR = 0.3;
}
