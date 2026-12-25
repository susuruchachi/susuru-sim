shader_type spatial;
// 船体の破孔。Decal は OpenGL 版で使えないので、箱の中に写っている面 (深度) の位置を求め、
// 箱の座標で穴の形を描く。船の模型の面がどんな形でも、その上にぴったり乗る。
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled;

uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec2 half_size = vec2(1.0);   // 穴の前後・上下の半分 [m]
uniform float reach = 2.0;            // 面の向きの厚み [m]
uniform float soot = 0.5;
uniform float seed = 0.0;

varying mat4 view_to_box;

void vertex() {
	view_to_box = inverse(MODELVIEW_MATRIX);
}

float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233)) + seed) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, d) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, d);
#endif
	vec4 v = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	vec3 vp = v.xyz / v.w;
	vec3 p = (view_to_box * vec4(vp, 1.0)).xyz;
	vec3 fn = cross(dFdx(vp), dFdy(vp));
	float up = abs(dot(normalize(fn + vec3(1e-9)), normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz)));
	vec3 face = normalize((MODEL_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
	vec2 q = p.xy / half_size;
	float r = length(q);
	// 箱の外、海面 (舷側の穴なのに上を向いた面) には描かない
	if (abs(p.z) > reach || r > 2.4 || (abs(face.y) < 0.5 && up > 0.93)) {
		discard;
	}
	float a = atan(q.y, q.x);
	vec2 c = vec2(cos(a), sin(a));
	// ぎざぎざの縁
	float edge = 0.72 + 0.4 * noise(c * 2.3 + 7.0) + 0.22 * (noise(c * 9.0) - 0.5);
	float t = r / edge;
	// 中: 暗い船内に、曲がった甲板・肋骨がうっすら
	float deck = smoothstep(0.42, 0.5, abs(fract(p.y / 2.6 + 0.15 * noise(p.xy)) - 0.5));
	float rib = smoothstep(0.44, 0.5, abs(fract(p.x / 1.7) - 0.5));
	vec3 inside = vec3(0.006) + 0.03 * vec3(1.0, 0.85, 0.7) * max(deck, 0.6 * rib) * smoothstep(0.1, 0.9, t);
	// 縁: めくれた鋼板 (光る所と錆)
	float n = noise(p.xy / max(half_size.y, 0.2) * 9.0);
	vec3 rim = mix(vec3(0.16, 0.07, 0.035), vec3(0.42, 0.4, 0.38), n);
	float fade = 1.0 - smoothstep(1.0, 2.1, r + 0.5 * (noise(q * 3.0) - 0.5));
	float in_hole = 1.0 - smoothstep(0.93, 0.97, t);
	float in_rim = 1.0 - smoothstep(1.06, 1.12, t);
	ALBEDO = mix(mix(vec3(0.015), rim, in_rim), inside, in_hole);
	ALPHA = max(max(in_hole, in_rim), soot * fade);
	METALLIC = 0.0;
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
	NORMAL = normalize((VIEW_MATRIX * vec4(face, 0.0)).xyz);
}
