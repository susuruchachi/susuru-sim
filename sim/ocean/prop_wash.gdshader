shader_type spatial;
// スクリューの泡と、海底から巻き上がった泥の、水中で見えるかたまり (prop_wash.gd)。目が水中にある間だけ描く。
// 動きは GPU で計算する: CPU は出した時に 1 回だけ書く (spray.gdshader と同じやり方)。
//   噴流は進むほど遅くなる: 位置 = p0 + v0 (1 - e^(-kt)) / k
//   列0 = 初めの速さ, 列1 = (大きさ, 寿命, 水面の高さ), 列2 = (出した時刻, k, 浮き上がる速さ。負 = 泥), 列3 = 初めの位置
render_mode unshaded, skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://sim/env/underwater.gdshaderinc"

uniform float u_time = 0.0;
uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

varying float v_alpha;
varying vec2 v_ofs;
varying vec3 v_p;
varying float v_mud;
varying float v_age;

void vertex() {
	vec3 v0 = MODEL_MATRIX[0].xyz;
	float size = MODEL_MATRIX[1].x;
	float life = max(MODEL_MATRIX[1].y, 1e-3);
	float t = u_time - MODEL_MATRIX[2].x;
	float k = max(MODEL_MATRIX[2].y, 1e-3);
	float rise = MODEL_MATRIX[2].z;
	v_mud = rise < 0.0 ? 1.0 : 0.0;
	float age = t / life;
	float s = t < 0.0 || age >= 1.0 ? 0.0 : size * (v_mud > 0.5 ? 0.6 + 2.4 * sqrt(max(age, 0.0)) : 0.5 + 2.0 * sqrt(max(age, 0.0)));
	vec3 p = MODEL_MATRIX[3].xyz + v0 * (1.0 - exp(-k * t)) / k;
	p.y += max(rise, 0.0) * t;
	// 水面より上には出ない (泡は水面の下にたまって広がる)
	p.y = min(p.y, MODEL_MATRIX[1].z - 0.3 * s);
	v_p = p;
	v_age = age;
	float d = distance(p, INV_VIEW_MATRIX[3].xyz);
	// 目のすぐ前のかたまりは消す (画面いっぱいの板にならないように)
	v_alpha = (1.0 - age) * min(1.0, t * (v_mud > 0.5 ? 0.7 : 20.0)) * smoothstep(0.5 * s, 2.5 * s + 0.2, d);
	v_ofs = fract(vec2(MODEL_MATRIX[2].x * 7.13 + v0.x, v0.y * 3.7 + v0.z));
	vec3 w = p + (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y) * s;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
}

void fragment() {
	// 丸い玉に見えないよう、模様で輪郭を崩す
	float big = texture(foam_tex, UV * 0.17 + v_ofs.yx).r;
	float r = length(UV - 0.5) * 2.0;
	float body = (1.0 - smoothstep(0.0, 1.0, r + 1.1 * (0.32 - big))) * (1.0 - smoothstep(0.8, 1.0, r));
	// 上から届く光は、目との深さの差の分だけ変わる
	vec3 t = exp(-uw_kd * clamp(CAMERA_POSITION_WORLD.y - v_p.y, -30.0, 100.0));
	vec3 light = (uw_up * 2.2 + uw_sun_c * 0.22) * min(t, vec3(2.0));
	float shade = 0.75 + 0.5 * (0.5 - UV.y);   // 上の側が明るい
	float a;
	vec3 c;
	if (v_mud > 0.5) {
		float pat = texture(foam_tex, UV * 0.22 + v_ofs).r;
		a = body * (0.6 + 0.8 * pat) * 0.75;
		// 泥は青い光を吸うので、水中の青い光の下でも茶色く暗い
		c = vec3(0.42, 0.27, 0.11) * dot(light, vec3(0.2, 0.4, 0.4)) * shade;
	} else {
		// 細かい泡の粒と、粒が重なった白い濁り。古くなるほど粒がまばらになる
		float fine = texture(foam_tex, UV * 1.9 + v_ofs).r;
		a = body * (0.3 + 0.6 * smoothstep(0.2 + 0.25 * v_age, 0.55 + 0.2 * v_age, fine)) * 0.6;
		c = light * shade;
	}
	ALBEDO = out_color(c);
	ALPHA = clamp(a * v_alpha, 0.0, 1.0);
	vec3 dir = v_p - CAMERA_POSITION_WORLD;
	float d = length(dir);
	FOG = vec4(water_radiance(dir / d), 1.0 - exp(-uw_beam * d));
}
