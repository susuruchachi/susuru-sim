shader_type spatial;
// 星図の天体。写真を貼った球を、本当の太陽の向きから照らす (夜の側も、うっすら見える)
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;

uniform sampler2D map : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_map = false;
uniform bool star = false;
uniform vec3 tint = vec3(1.0);
uniform vec4 base : source_color = vec4(0.6, 0.6, 0.6, 1.0);
uniform vec3 sun = vec3(0.0, 0.0, 1.0);
uniform vec4 rim : source_color = vec4(0.3, 0.6, 1.0, 1.0);
varying vec3 p;

void vertex() { p = VERTEX; }

void fragment() {
	vec3 n = normalize(p);
	vec3 c = base.rgb;
	if (has_map) {
		float lod = log2(max(length(fwidth(p)) * 2048.0 / 6.2831853, 1.0)) - 0.6;
		c = textureLod(map, vec2(atan(n.y, n.x) / 6.2831853 + 0.5, 0.5 - asin(clamp(n.z, -1.0, 1.0)) / 3.14159265), max(lod, 0.0)).rgb * tint;
	}
	float face = max(dot(NORMAL, VIEW), 0.0);
	if (star) {
		ALBEDO = c * (0.7 + 0.7 * face);
	} else {
		float lit = max(dot(NORMAL, normalize(mat3(VIEW_MATRIX) * sun)), 0.0);
		ALBEDO = c * (0.15 + 1.15 * lit) + rim.rgb * rim.a * pow(1.0 - face, 3.0) * (0.25 + 0.75 * lit);
	}
}
