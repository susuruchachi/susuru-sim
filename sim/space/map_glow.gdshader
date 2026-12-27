shader_type spatial;
// 太陽のかがやき
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col : source_color = vec4(1.0, 0.8, 0.45, 1.0);
void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float g = max(1.0 - d, 0.0);
	ALBEDO = mix(col.rgb, vec3(1.0), smoothstep(0.75, 1.0, g));
	ALPHA = col.a * (g * g * 0.35 + 0.65 * pow(g, 6.0));
}
