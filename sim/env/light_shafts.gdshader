shader_type spatial;
// 水中に差し込む光の筋。筋は太陽の向き (屈折後) に平行な柱なので、カメラからは太陽のほうへ集まる放射状に見える。
// 視線が太陽の軸から r だけ離れて通る柱の明るさは、軸のまわりの方位だけで決まる。面ごとに r を変えて重ねる
// (柱は世界に固定されていて、カメラが動くと奥行きをもってずれる)。面なので手前の船にはきちんと隠れる
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;
#include "res://sim/env/underwater.gdshaderinc"
uniform sampler2D caustic_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float uw_time = 0.0;
uniform float u_layers = 5.0;
uniform float u_reach = 40.0;   // 一番奥の面までの距離 [m]
varying vec3 v_p;
varying float v_r;

void vertex() {
	float k = (VERTEX.z + 0.7) / u_layers;
	float d = u_reach * k * k + 1.5;
	vec3 vp = vec3(VERTEX.x * d / PROJECTION_MATRIX[0][0], VERTEX.y * d / abs(PROJECTION_MATRIX[1][1]), -d);
	v_p = (INV_VIEW_MATRIX * vec4(vp, 1.0)).xyz;
	v_r = 0.6 * d;
	VERTEX = vp;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 dir = normalize(v_p - cam);
	float c = dot(dir, uw_sun);
	vec3 r = dir - uw_sun * c;
	float sn = max(length(r), 1e-3);
	// 視線がこの柱を横切る点
	float d = v_r / sn;
	vec3 p = cam + dir * d;
	vec3 e = cam + r / sn * v_r;
	vec2 q = e.xz - uw_sun.xz / max(uw_sun.y, 0.3) * e.y;
	float a = textureLod(caustic_tex, q / 19.0 + vec2(uw_time * 0.006, uw_time * 0.004), 2.0).r;
	float b = textureLod(caustic_tex, vec2(q.y, -q.x) / 14.0 + vec2(-uw_time * 0.005, uw_time * 0.007), 2.0).r;
	float s = smoothstep(0.1, 0.6, a * b * 2.0);
	float g = 0.3 + 0.7 * max(c, 0.0) * max(c, 0.0);
	vec3 deeper = exp(-uw_kd * clamp(cam.y - p.y, -20.0, 60.0));
	// 水面より上の分は無い。深い所ほど筋はぼけて消える
	float fade = exp(min(p.y, 0.0) / 30.0) * (1.0 - smoothstep(-0.15 * d - 0.5, 0.0, p.y)) * smoothstep(0.05, 0.35, sn);
	// 面が水面で切れる所に横線が見えないよう、手前でなめらかに消す
	fade *= 1.0 - smoothstep(-0.35 * v_r - 0.5, -0.03 * v_r, v_p.y);
	ALBEDO = add_color((uw_side * 2.0 + uw_sun_c * 0.02) * deeper * (s * g * fade * exp(-uw_beam * d) * 3.0 / u_layers));
}
