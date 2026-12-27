shader_type spatial;
// 光線・曳光弾の筒 (beam = 1、ふちほど薄い) と、丸い火花 (beam = 0)
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float beam = 0.0;
uniform float power = 1.0;
uniform vec4 tint : source_color = vec4(1.0);

varying vec4 col;

void vertex() {
	col = COLOR * tint;
}

void fragment() {
	float k;
	if (beam > 0.5) {
		float f = abs(dot(normalize(NORMAL), VIEW));
		k = pow(f, 1.5);
		ALBEDO = mix(col.rgb, vec3(1.0), smoothstep(0.75, 1.0, f) * 0.85) * k * power * col.a;
	} else {
		float d = length(UV * 2.0 - 1.0);
		k = pow(clamp(1.0 - d, 0.0, 1.0), 1.6);
		ALBEDO = mix(col.rgb, vec3(1.0, 0.95, 0.85), k * k * 0.7) * k * 1.6 * col.a * power;
	}
}
