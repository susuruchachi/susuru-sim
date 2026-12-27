shader_type spatial;
// 土星などの環。惑星の後ろの分は隠し、惑星の影を落とす。長さは惑星の半径 = 1
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D ring_map : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 ring_r = vec2(1.2, 2.3);
uniform vec3 cam;                      // カメラの位置 (天体と一緒に回る座標)
uniform mat3 turn;                     // 天体と一緒に回る座標 → 世界
uniform float squash = 1.0;
uniform vec3 sun;
uniform float sun_e = 3.0;
uniform vec4 col = vec4(1.0);
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;

varying vec3 at;

void vertex() {
	at = vec3(VERTEX.xy, 0.0);
	vec3 d = turn * (at - cam);
	vec4 c = PROJECTION_MATRIX * vec4(mat3(VIEW_MATRIX) * d, 1.0);
	c.z = c.w * (CLIP_SPACE_FAR + 5e-7);
	POSITION = c;
}

bool hit(vec3 o, vec3 d, float most) {
	vec3 s = vec3(1.0, 1.0, squash);
	o *= s;
	d *= s;
	float a = dot(d, d);
	float b = dot(o, d);
	float q = b * b - a * (dot(o, o) - 1.0);
	return q > 0.0 && (-b - sqrt(q)) > 0.0 && (-b - sqrt(q)) < most * a;
}

void fragment() {
	float r = length(at.xy);
	if (r < ring_r.x || r > ring_r.y) discard;
	vec3 d = at - cam;
	if (hit(cam, d, 1.0)) discard;
	vec4 t = texture(ring_map, vec2((r - ring_r.x) / (ring_r.y - ring_r.x), 0.5)) * col;
	float w = fwidth(r);
	// 近づくと、細かな筋
	float g = texture(grain, vec2(r * 90.0, 0.31)).r - 0.5 + 0.6 * (texture(grain, vec2(r * 900.0, 0.7)).r - 0.5) * smoothstep(0.002, 0.0002, w);
	t.a = clamp(t.a * (1.0 + g * 0.8 * smoothstep(0.02, 0.002, w)), 0.0, 1.0);
	float dark = hit(at, sun, 1e4) ? 0.02 : 1.0;
	// 太陽と同じ側から見ると明るく、裏からは透けた光だけ
	float same = sign(cam.z) == sign(sun.z) ? 1.0 : 0.35;
	float slant = 1.0 - exp(-t.a * 2.5 / max(abs(normalize(d).z), 0.05));
	ALBEDO = t.rgb * sun_e * 0.62 * dark * same * (0.5 + 0.5 * min(abs(sun.z) * 4.0, 1.0));
	ALPHA = mix(t.a, slant * step(0.02, t.a), 0.5);
}
