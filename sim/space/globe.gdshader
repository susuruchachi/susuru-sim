shader_type spatial;
// 宇宙から見た地球。カメラを囲む箱に、視線と球の交点を 1 画素ずつ求めて描く (網を作らないので、どの高さからも丸い)。
// 世界の座標は、カメラの真下の地面が原点の (東, 上, 南)。昼の色は全球の画像に、近い所は衛星写真のタイルを重ねる。
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float h = 400.0;              // カメラの高さ [km]
uniform vec3 e_axis;                  // 東・上・南の向き (地球と一緒に回る座標、Z = 北極)
uniform vec3 u_axis;
uniform vec3 s_axis;
uniform vec3 sun_dir;                 // 世界の座標
uniform vec3 moon_dir;
uniform float sun_e = 3.2;
uniform float moon_e = 0.0;
uniform float gain = 1.0;             // 夜の街明かり
uniform float fade = 1.0;
uniform float px = 0.001;             // 1 画素の角度 [rad]
uniform float cloud_turn = 0.0;
uniform sampler2D day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D clouds : filter_linear_mipmap, repeat_enable;
uniform sampler2D ocean : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray tiles : source_color, filter_linear_mipmap, repeat_disable;
const int N = 6;
uniform vec2 zoom = vec2(0.0);        // 2 段のタイルの、世界 1 周の枚数 (0 = 無し)
uniform float have[72];               // タイルが届いたか (濃さ)
uniform vec4 have_box[2];             // 段ごとの、番号の範囲 (x0, y0, x1, y1)

const float R = 6378.137;
uniform float reach = 0.0;            // 描く所の遠さ [m] (0 = 一番遠く)。地形より手前、船より向こうに置く
varying vec3 dir;

void vertex() {
	dir = VERTEX;
	POSITION = PROJECTION_MATRIX * mat4(mat3(VIEW_MATRIX)) * vec4(VERTEX * (reach > 0.0 ? reach : 1000.0), 1.0);
	if (reach <= 0.0) {
		POSITION.z = POSITION.w * (CLIP_SPACE_FAR + 6e-7);
	}
}

float hash(vec2 p) {
	vec3 q = fract(vec3(mod(p, 1024.0).xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

vec4 tile_color(int level, vec2 m, float km) {
	float z = level == 0 ? zoom.x : zoom.y;
	if (z < 1.0) return vec4(0.0);
	vec2 t = m * z;
	vec2 i = floor(t);
	vec4 bx = have_box[level];
	// 横は 1 周でつながる
	float dx = i.x - bx.x;
	dx -= z * floor(dx / z);
	if (dx > bx.z - bx.x || i.y < bx.y || i.y > bx.w) return vec4(0.0);
	int c = int(mod(i.x, float(N))) + N * int(mod(i.y, float(N))) + level * N * N;
	float k = have[c];
	if (k <= 0.0) return vec4(0.0);
	float lod = clamp(log2(km / (40075.0 / z / 256.0)), 0.0, 6.0);
	vec2 uv = clamp(t - i, 0.5 / 256.0, 1.0 - 0.5 / 256.0);
	// 外側の端は、下の段へなめらかに
	vec2 e = min(vec2(dx + uv.x, t.y - bx.y), vec2(bx.z - bx.x + 1.0 - dx - uv.x, bx.w + 1.0 - t.y));
	return vec4(textureLod(tiles, vec3(uv, float(c)), lod).rgb, k * smoothstep(0.0, 0.6, min(e.x, e.y)));
}

void fragment() {
	vec3 d = normalize(dir);
	float b = (R + h) * d.y;
	float q = R * R - (R + h) * (R + h) * (d.x * d.x + d.z * d.z);   // 遠くからでも桁落ちしない形
	if (q < 0.0 || d.y > 0.0) discard;
	float sq = sqrt(q);
	float t = h * (2.0 * R + h) / (sq - b);       // 差が桁落ちしない形
	vec3 n = normalize(vec3(d.x * t, R + h + d.y * t, d.z * t));
	vec3 g = n.x * e_axis + n.y * u_axis + n.z * s_axis;
	float lon = atan(g.y, g.x);
	float lat = asin(clamp(g.z, -1.0, 1.0));
	vec2 uv = vec2(lon / 6.2831853 + 0.5, 0.5 - lat / 3.14159265);
	float cosv = max(-dot(d, n), 0.0);
	float km = t * px / max(sqrt(cosv), 0.15);     // 1 画素の大きさ
	float lod = max(log2(km / (40075.0 / 4096.0)), 0.0);
	vec3 col = textureLod(day, uv, lod).rgb;
	float sea = textureLod(ocean, uv, max(lod - 2.0, 0.0)).r;
	// 全球の画像の海は明るすぎる。衛星写真のタイルと、宇宙から見た暗い青に寄せる
	col *= mix(vec3(0.7, 0.68, 0.62), vec3(0.3, 0.26, 0.24), sea);
	vec2 merc = vec2(uv.x, 0.5 - log(tan(0.785398 + clamp(lat, -1.48, 1.48) * 0.5)) / 6.2831853);
	vec4 far = tile_color(1, merc, km);
	col = mix(col, far.rgb, far.a);
	vec4 near = tile_color(0, merc, km);
	col = mix(col, near.rgb, near.a);
	float s = dot(n, sun_dir);
	float lit = smoothstep(-0.06, 0.12, s) * max(s, 0.03);
	float air = 1.0 / max(s + 0.12, 0.08);
	vec3 sun_c = exp(-vec3(0.045, 0.1, 0.23) * max(air - 1.0, 0.0)) * sun_e * 0.9;
	// 雲: 粗い画像に細かいむらを掛ける。影は太陽の側へずらして引く
	vec2 cuv = uv + vec2(cloud_turn, 0.0);
	float detail = 0.5 * noise(uv * vec2(3600.0, 1800.0)) + 0.3 * noise(uv * vec2(9200.0, 4600.0)) + 0.2 * noise(uv * vec2(21000.0, 10500.0));
	float fine = smoothstep(60.0, 10.0, km);
	float cl = textureLod(clouds, cuv, max(lod - 1.0, 0.0)).r;
	float c = clamp(cl * mix(1.0, 0.45 + 1.1 * detail, fine), 0.0, 1.0);
	c = smoothstep(0.08, 0.95, c) * smoothstep(12.0, 60.0, h);
	vec3 rgb = col * lit * sun_c * (1.0 - 0.35 * c);
	// 海の太陽の照り返し
	vec3 hv = normalize(sun_dir - d);
	float spec = pow(max(dot(n, hv), 0.0), 260.0) * 0.35 + pow(max(dot(n, hv), 0.0), 40.0) * 0.07;
	rgb += sea * spec * sun_c * smoothstep(0.0, 0.1, s) * (1.0 - c);
	rgb = mix(rgb, vec3(0.8) * lit * sun_c, c * 0.92);
	// 夜: 街明かりと月明かり
	float dark = 1.0 - smoothstep(-0.12, 0.04, s);
	vec3 city = textureLod(night, uv, max(lod - 1.0, 0.0)).rgb;
	city = max(city - vec3(0.03, 0.03, 0.05), vec3(0.0));
	rgb += city * city * vec3(1.6, 1.25, 0.8) * gain * dark * (1.0 - 0.7 * c);
	rgb += mix(col, vec3(0.8), c * 0.9) * max(dot(n, moon_dir), 0.0) * moon_e * vec3(0.62, 0.74, 1.0);
	// 空気の層の青いかすみ: 斜めに見るほど厚い
	float mass = 1.0 / (cosv + 0.04);
	float up = 1.0 - exp(-h / 9.0);
	vec3 through = exp(-vec3(0.022, 0.052, 0.125) * mass * up);
	float day_side = smoothstep(-0.12, 0.25, s);
	vec3 glow = mix(vec3(0.9, 0.42, 0.2), vec3(0.32, 0.56, 1.0), smoothstep(-0.05, 0.22, s)) * day_side * sun_e * 0.3;
	rgb = rgb * through + glow * (1.0 - through);
	ALBEDO = rgb;
	ALPHA = fade;
}
