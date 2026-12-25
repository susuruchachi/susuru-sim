shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, ambient_light_disabled;
// オーロラ: 地磁気の緯度に沿って立つ光の幕。高さ 95〜330 km に本当の大きさ・位置で置き、丸い地球の上から見上げる。
// 緑 (酸素 557.7 nm、100〜150 km)、上の赤 (酸素 630 nm、200 km から上)、下の縁の桃色 (窒素)
// VERTEX = (幕に沿った位置 -1..1, 高さ 0..1, 幕の番号)
uniform float obs_mlat = 1.1;        // 見る人の地磁気緯度 [rad]
uniform float arc_mlat = 1.15;       // 一番赤道側の幕の地磁気緯度 [rad]
uniform vec3 pole_dir = vec3(0.0, 0.0, -1.0);
uniform float strength = 1.0;
uniform float gain = 1.0;
const float R = 6371.0;

varying vec3 p_km;
varying vec3 along;
varying float height_km;
varying float psi_v;
varying float arc_v;
varying float edge;

vec3 curtain(float psi, float k, float h) {
	float t = TIME;
	float s = psi * 57.3;
	float lat = arc_mlat + k * 0.021
		+ 0.0075 * sin(s * 0.31 + k * 2.1 + t * 0.021)
		+ 0.0036 * sin(s * 1.13 - t * 0.047 + k * 4.0)
		+ 0.0011 * sin(s * 4.7 + t * 0.19 + k) + 0.0006 * sin(s * 9.1 - t * 0.31);
	float q = psi + 0.0025 * sin(s * 1.9 + t * 0.06 + k * 3.0) + 0.0009 * sin(s * 6.3 - t * 0.23);
	vec3 u = vec3(cos(lat) * cos(q), cos(lat) * sin(q), sin(lat));
	// 磁場の線は極の側ほど立ち、上へ行くほど赤道側へ少し傾く
	u = normalize(u + vec3(0.000035 * h, 0.0, 0.0));
	return (R + h) * u;
}

void vertex() {
	float a = VERTEX.x;
	float psi = 0.8 * (0.2 * a + 0.8 * a * a * a);
	height_km = 92.0 + 240.0 * VERTEX.y * VERTEX.y;
	vec3 up = vec3(cos(obs_mlat), 0.0, sin(obs_mlat));
	vec3 c = curtain(psi, VERTEX.z, height_km);
	vec3 c1 = curtain(psi + 0.001, VERTEX.z, height_km);
	vec3 north = vec3(-sin(obs_mlat), 0.0, cos(obs_mlat));
	mat3 m = mat3(cross(pole_dir, vec3(0.0, 1.0, 0.0)), vec3(0.0, 1.0, 0.0), pole_dir);
	vec3 g = c - up * R;
	p_km = m * vec3(g.y, dot(g, up), dot(g, north));
	vec3 d = c1 - c;
	along = m * vec3(d.y, dot(d, up), dot(d, north));
	psi_v = psi * 57.3;
	arc_v = VERTEX.z;
	edge = 1.0 - smoothstep(0.75, 1.0, abs(a));
	vec4 p = PROJECTION_MATRIX * vec4(mat3(VIEW_MATRIX) * p_km, 1.0);
	p.z = p.w * 1.5e-7;
	POSITION = p;
}

float h11(float x) {
	return fract(sin(x * 127.1) * 43758.5453);
}

float noise1(float x) {
	float i = floor(x);
	float f = x - i;
	return mix(h11(i), h11(i + 1.0), f * f * (3.0 - 2.0 * f));
}

void fragment() {
	vec3 v = normalize(p_km);
	float t = TIME;
	// 縦の筋: 細かい明暗が幕に沿ってゆっくり流れる
	float x = psi_v + arc_v * 37.0 + 200.0;
	float ray = 0.55 + 0.6 * noise1(x * 2.5 + t * 0.3) * (0.55 + 0.9 * noise1(x * 9.0 - t * 0.5));
	float patch_ = smoothstep(0.15, 0.75, noise1(x * 0.33 - t * 0.02) * 0.65 + noise1(x * 1.1 + t * 0.05) * 0.35);
	float top = mix(22.0, 48.0, noise1(x * 1.7 + t * 0.15));
	float green = smoothstep(94.0, 108.0, height_km) * exp(-max(height_km - 108.0, 0.0) / top);
	float red = smoothstep(150.0, 230.0, height_km) * (1.0 - smoothstep(240.0, 330.0, height_km));
	float pink = smoothstep(92.0, 96.0, height_km) * (1.0 - smoothstep(98.0, 106.0, height_km));
	vec3 c = vec3(0.16, 1.0, 0.42) * green * ray + vec3(1.0, 0.10, 0.16) * red * 0.05 * strength + vec3(1.0, 0.3, 0.7) * pink * ray * 0.35 * strength;
	// 薄い幕なので、斜めに見るほど光る層を長く通って明るい
	vec3 n = normalize(cross(along, vec3(0.0, 1.0, 0.0)));
	float slant = 1.0 / max(abs(dot(n, v)), 0.3);
	float am = 1.0 / (max(v.y, 0.0) + 0.05);
	vec3 ext = exp(-vec3(0.10, 0.16, 0.30) * min(am, 20.0));
	ALBEDO = c * ext * slant * patch_ * edge * strength * gain * smoothstep(0.0, 0.04, v.y) * 0.22;
}
