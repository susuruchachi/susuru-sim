shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, ambient_light_disabled;
// 稲妻: カメラへ向く帯。芯は白く、まわりに青白いにじみ。遠くても細くなりすぎない (1.5 画素ほど)
// NORMAL = 稲妻に沿う向き、UV.x = 帯の左右 -1..1、COLOR.r = 明るさ
uniform float u_gain = 0.0;
uniform float u_core = 1.6;    // 芯の太さ [m]
varying float side;
varying float bright;

void vertex() {
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec3 t = mat3(MODELVIEW_MATRIX) * NORMAL;
	vec3 s = cross(t, v.xyz);
	float l = length(s);
	s = l > 1e-4 ? s / l : vec3(1.0, 0.0, 0.0);
	float px = 2.0 * -v.z / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	// 帯の幅は芯の 10 倍 (残りはにじみ)
	float core = max(u_core, px * 0.9) * sqrt(COLOR.r);
	v.xyz += s * UV.x * core * 10.0;
	side = UV.x;
	bright = COLOR.r;
	POSITION = PROJECTION_MATRIX * v;
}

void fragment() {
	float a = abs(side) * 10.0;
	float core = 1.0 - smoothstep(0.6, 1.5, a);
	float halo = exp(-a * 0.55) * (1.0 - smoothstep(6.0, 10.0, a));
	ALBEDO = (vec3(6.0, 6.0, 7.0) * core + vec3(0.35, 0.4, 0.9) * halo) * bright * u_gain;
}
