shader_type spatial;
// 雨粒。カメラのまわり (BOX m 四方) に置いた細い板を、頂点シェーダーだけで落とす (CPU は何もしない)。
// 各板の 4 頂点は同じ VERTEX (0〜1 の乱数の位置) を持ち、UV が板の角 (x: -1/1, y: 0/1)、COLOR.r が出る順番。
// 箱から出た粒は反対側から入る (fract で折り返す) ので、カメラが動いても雨はいつもまわりにある。
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, world_vertex_coords, fog_disabled;

uniform float u_time = 0.0;
uniform float u_amount = 0.0;          // 0〜1 出す粒の割合
uniform vec3 u_wind = vec3(0.0);       // 風 [m/s] (水平)
uniform vec3 u_color : source_color = vec3(0.6);
uniform float u_box = 36.0;

const float FALL = 7.5;                // 雨粒の落ちる速さ [m/s] (直径 2 mm ほど)

varying float v_a;

void vertex() {
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 vel = vec3(u_wind.x, -FALL, u_wind.z);
	float on = step(COLOR.r, u_amount);
	// 粒ごとの落ちる速さを少しばらつかせる
	vec3 v = vel * (0.85 + 0.3 * VERTEX.y);
	vec3 p = VERTEX * u_box + v * u_time;
	p = cam + (fract((p - cam) / u_box + 0.5) - 0.5) * u_box;
	// 筋の長さ = 1/30 秒に進む距離 (目に残る長さ)。幅はカメラに向ける
	vec3 vd = normalize(v);
	vec3 to_cam = normalize(cam - p);
	vec3 side = normalize(cross(vd, to_cam));
	float len = length(v) / 30.0;
	// 幅は遠いほど広げて 1 画素ほどを保つ (細すぎるとちらつく)
	float d = distance(p, cam);
	p += side * UV.x * max(0.003, 0.0012 * d) + vd * (UV.y * len);
	VERTEX = mix(cam - vec3(0.0, 1000.0, 0.0), p, on);
	// 近すぎる粒・遠い粒は薄く
	v_a = smoothstep(0.6, 2.0, d) * (1.0 - smoothstep(0.3, 0.5, d / u_box));
}

void fragment() {
	ALBEDO = u_color;
	ALPHA = 0.35 * v_a;
}
