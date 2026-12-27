shader_type spatial;
// 星図の床: 黄道面の同心円と放射の線
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 col : source_color = vec4(0.2, 0.6, 1.0, 1.0);
uniform float ring = 1.0;          // 太い輪の間隔
uniform float reach = 40.0;
varying vec2 at;

void vertex() { at = VERTEX.xz; }

float line(float v, float w) {
	float f = abs(fract(v - 0.5) - 0.5) / max(w, 1e-6);
	return (1.0 - smoothstep(0.6, 1.6, f)) * (1.0 - smoothstep(0.15, 0.5, w));
}

void fragment() {
	float r = length(at);
	float a = line(r / ring, fwidth(r / ring)) * 0.4 + line(r / ring * 5.0, fwidth(r / ring * 5.0)) * 0.09;
	float w = atan(at.y, at.x) / 6.2831853 * 12.0;
	float ww = length(fwidth(at)) / max(r, 1e-4) / 6.2831853 * 12.0;
	a += line(w, ww) * 0.13;
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
	a *= 0.5;     // Vulkan / Metal では同じ値が明るく出る
#endif
	float fade = clamp(1.0 - r / reach, 0.0, 1.0);
	ALBEDO = col.rgb;
	ALPHA = (a + 0.018) * fade * fade * col.a;
}
