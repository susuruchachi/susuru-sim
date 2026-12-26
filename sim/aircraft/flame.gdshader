shader_type spatial;
// 噴射炎 (PlaneExtras)。形は炎を包む筒だけで、その中を視線に沿って足し合わせて、中身の詰まった炎に見せる。
// (薄い円錐の板を描くと、見る角度によって真ん中が抜けて、ふちだけが 2 本のトゲに見える)
// 筒: 根元 z = 0、先 z = -1、半径 1.3。炎の半径は根元で 1。
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec3 core : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 halo : source_color = vec3(1.0, 0.64, 0.24);
uniform float power = 1.0;       // 出力 (濃さ)
uniform float beads = 0.0;       // 芯の明るい節 (ショックダイヤモンド) の強さ
uniform float slim = 10.0;       // 長さ / 半径

varying vec3 pos;
varying vec3 cam;

void vertex() {
	pos = VERTEX;
	cam = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
}

void fragment() {
	vec3 d = pos - cam;
	// 視線が筒の中を通る区間 (cam + d * s)
	float a = dot(d.xy, d.xy);
	float b = dot(cam.xy, d.xy);
	float c = dot(cam.xy, cam.xy) - 1.69;
	float q = sqrt(max(b * b - a * c, 0.0));
	float s0 = a > 1e-9 ? (-b - q) / a : -1e9;
	float s1 = a > 1e-9 ? (-b + q) / a : 1e9;
	float dz = abs(d.z) > 1e-7 ? d.z : 1e-7;
	float z0 = (0.0 - cam.z) / dz;
	float z1 = (-1.0 - cam.z) / dz;
	s0 = max(max(s0, min(z0, z1)), 0.0);
	s1 = min(s1, max(z0, z1));
	const int N = 12;
	float h = max(s1 - s0, 0.0) / float(N);
	float len = length(d * vec3(1.0, 1.0, slim)) * h;      // 1 歩の長さ (炎の半径が 1)
	float sum = 0.0;
	float hot = 0.0;
	for (int i = 0; i < N; i++) {
		vec3 p = cam + d * (s0 + h * (float(i) + 0.5));
		float t = clamp(-p.z, 0.0, 1.0);
		float r = 1.0 + 0.25 * smoothstep(0.0, 0.12, t) - 0.95 * t * t;
		float k = clamp(1.0 - dot(p.xy, p.xy) / (r * r), 0.0, 1.0);
		float fall = 1.0 - t;
		float rho = k * k * fall;
		float bead = 1.0 + beads * k * fall * cos(t * slim * 2.2);
		sum += rho * bead;
		hot += rho * bead * k * (0.35 + 0.65 * fall);
	}
	float mass = sum * len * 1.5 * power;
	float heat = hot / max(sum, 1e-5);
	ALPHA = 1.0 - exp(-mass);
	// ふちと先は濃い橙、芯は白く光る
	ALBEDO = mix(halo * vec3(1.5, 1.0, 0.6), core * 2.2, smoothstep(0.15, 0.75, heat * (0.5 + 0.5 * ALPHA)));
}
