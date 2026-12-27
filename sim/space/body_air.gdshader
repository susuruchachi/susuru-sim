shader_type spatial;
// 天体の大気の中・ガスの惑星や太陽の中・岩の天体の中。カメラを囲む箱に、視線に沿って雲を何回か調べて重ねる。
// 上下は高さ、横は 2 つの繰り返す模様を高さでずらしたもの (3 次元の模様を使わないので、古い GPU でも動く)。
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float space_h = 1.0;          // 0 = 空気なし、1 = 空が見える濃さ (空の色の濃さ)
uniform vec3 zenith = vec3(0.0);
uniform vec3 horizon = vec3(0.0);
uniform vec3 sunset = vec3(0.0);
uniform vec3 sun_dir;
uniform float sun_disk = 0.0;         // もやを通した太陽の明るさ
uniform vec3 up_dir = vec3(0, 1, 0);
uniform float dip = 0.0;              // 地平線の下がり (sin)
// 雲の層: 高さは雲の大きさ (scale) を 1 とした、カメラからの差
uniform float top = -1.0;
uniform float bottom = -2.0;
uniform float fill = 0.6;             // 1.4 = 上から見たとき。深い所ほど詰まって、底は見えない
uniform float cover = 0.0;
uniform float dense = 3.0;            // 雲の 1 の長さあたりの濃さ
uniform vec3 cloud = vec3(1.0);       // 照らされた雲の色
uniform vec3 shade = vec3(0.3);       // 影の側の色
uniform vec3 fog_col = vec3(0.5);     // 雲のない所のもや
uniform float fog = 0.2;
uniform vec3 hot = vec3(1.0);        // 光る色
uniform float fade = 1.0;
uniform float glow = 0.0;             // 自分で光る (太陽・深い所)
uniform float veins = 0.0;            // 岩の筋
uniform vec2 at = vec2(0.0);          // カメラの横の位置 (模様の繰り返しの中)
uniform float at_y = 0.0;
uniform float stretch = 1.0;          // 東西に伸びた雲
uniform float flash = 0.0;            // 雷
uniform vec3 flash_dir = vec3(0, -1, 0);
uniform sampler2D noise : filter_linear_mipmap, repeat_enable;
uniform int steps = 14;
uniform float time_s = 0.0;

varying vec3 dir;

void vertex() {
	dir = VERTEX;
	POSITION = PROJECTION_MATRIX * mat4(mat3(VIEW_MATRIX)) * vec4(VERTEX * 1000.0, 1.0);
	POSITION.z = POSITION.w * (CLIP_SPACE_FAR + 6e-7);
}

float field(vec3 q, float lod) {
	q.y += at_y;
	vec2 a = (q.xz * vec2(stretch, 1.0) + at) * 0.125;
	float y = q.y;
	float n = textureLod(noise, a + vec2(y * 0.031, y * 0.047), lod).r;
	n += 0.55 * (textureLod(noise, a * 2.7 + vec2(-y * 0.13, y * 0.09) + time_s * 0.0006, lod + 1.4).r - 0.5);
	n += 0.17 * (textureLod(noise, a * 8.1 + vec2(y * 0.37, -y * 0.29) - time_s * 0.001, lod + 2.0).r - 0.5);
	n += 0.35 * (textureLod(noise, vec2(y * 0.21, a.x * 0.6 + a.y), lod).r - 0.5);
	return (n - 0.5) * 1.7 + 0.5;
}

// 雲の濃さの元: 層の上の方ほど薄くして、もくもくした頭を作る
float body(vec3 q, float lod) {
	return field(q, lod) + clamp((top - q.y) * 0.3, 0.0, fill) - 0.6;
}

void fragment() {
	vec3 d = normalize(dir);
	vec3 rgb = vec3(0.0);
	float a = 0.0;
	if (space_h > 0.0) {
		float e = d.y + dip;
		float k = exp(-max(e, 0.0) * 4.5);
		float c = max(dot(d, sun_dir), 0.0);
		vec3 sky = mix(zenith, horizon, k);
		sky = mix(sky, sunset, pow(c, 6.0) * k * smoothstep(0.35, -0.05, sun_dir.y));
		sky += sunset * (pow(c, 40.0) * 0.6 + sun_disk * pow(c, 1500.0) * 9.0);
		a = clamp(space_h * (0.35 + 0.65 * k) * 1.6, 0.0, 1.0);
		rgb = sky * a;
	}
	if (cover > 0.0 || fog > 0.0) {
		// 視線が層に入る所と出る所
		float t0 = 0.0;
		float t1 = 1e5;
		if (abs(d.y) > 1e-4) {
			float u = top / d.y;
			float v = bottom / d.y;
			t0 = max(min(u, v), 0.0);
			t1 = max(u, v);
		} else if (top < 0.0 || bottom > 0.0) {
			t1 = -1.0;
		}
		if (t1 > t0) {
			float far = min(t1, t0 + 46.0);
			float len = far - t0;
			float jit = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
			vec3 sum = vec3(0.0);
			float T = 1.0;
			float prev = 0.0;
			float n_s = float(steps);
			for (int i = 0; i < steps; i++) {
				float s = (float(i) + jit) / n_s;
				float x = len * s * s;
				float ds = len * (2.0 * s / n_s + 1.0 / (n_s * n_s));
				vec3 q = d * (t0 + x);
				float lod = clamp(log2(1.0 + (t0 + x) * 0.35), 0.0, 5.0);
				float n = body(q, lod);
				float edge = clamp((top - q.y) * 1.6, 0.0, 1.0) * clamp((q.y - bottom) * 1.6, 0.0, 1.0);
				float lo = 0.78 - 0.62 * cover;
				float den = smoothstep(lo, lo + 0.2, n) * edge;
				// 光の来る側の濃さとの差で、明るい面と影の面を分ける
				float n2 = body(q + vec3(sun_dir.x, max(sun_dir.y, 0.25), sun_dir.z) * 0.5, lod);
				float lit = clamp(0.5 + (n - n2) * 2.6 - max(n2 - lo, 0.0) * 0.7, 0.0, 1.0);
				if (fill > 0.7) lit *= exp(-max(top - q.y - 1.0, 0.0) * 0.4);
				vec3 col = mix(shade, cloud, lit);
				col += hot * glow * (0.3 + 2.4 * n * n);
				if (veins > 0.0) col *= 0.25 + 1.5 * pow(abs(fract(n * 4.0) - 0.5) * 2.0, 2.0) * veins;
				if (flash > 0.0) col += vec3(0.75, 0.82, 1.0) * flash * pow(max(dot(d, flash_dir), 0.0), 5.0) * (0.3 + n);
				float od = (den * dense + fog * edge) * ds;
				float al = 1.0 - exp(-od);
				col = mix(fog_col, col, clamp(den * dense / max(den * dense + fog, 1e-4), 0.0, 1.0));
				sum += col * al * T;
				T *= 1.0 - al;
				if (T < 0.01) break;
			}
			// 遠くの残り
			float rest = far < t1 ? 1.0 : 1.0 - exp(-(fog * 1.5 + cover * dense * 0.12) * max(t1 - far, 0.0));
			sum += mix(fog_col, mix(shade, cloud, 0.55) + hot * glow, cover * 0.5) * T * rest;
			T *= 1.0 - rest;
			rgb = sum + rgb * T;
			a = 1.0 - (1.0 - a) * T;
		}
	}
	ALBEDO = rgb * fade;
	ALPHA = a * fade;
}
