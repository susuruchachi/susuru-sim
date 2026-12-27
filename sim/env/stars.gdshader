shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, ambient_light_disabled;
// 星と惑星: 1 つを四角 1 枚で、画面の決まった大きさの点として描く (拡大してもぼけない)。
// VERTEX = 向き (J2000)、UV = 四角の角 (±1)、UV2 = (等級, またたきのずれ。惑星は負 = またたかない)
#include "res://sim/env/night_glow.gdshaderinc"

uniform mat3 sky_basis = mat3(1.0);
uniform vec3 moon_dir = vec3(0.0, -1.0, 0.0);
uniform float moon_wash = 0.0;       // 月明かりで空が自然の何倍明るいか
uniform float twilight_limit = 7.0;  // 薄明の空で見える一番暗い等級
uniform float clarity = 1.0;         // 雲と霧を通って見える割合
uniform float gain = 1.0;
uniform float air = 1.0;             // 目より上に残る空気の割合 (高いほど小さい)
uniform float dip = 0.0;             // 水平線が目の高さより下がる角度の sin
const vec3 tau = vec3(0.127, 0.194, 0.354);

varying vec3 col;

void vertex() {
	vec3 d = normalize(sky_basis * VERTEX);
	float mag = UV2.x;
	// 空の明るさから、肉眼で見える一番暗い等級 (Schaefer の式。暗い海の上で 6.6、都心で 3〜4)
	float r = city_glow(d) * air + moon_wash * (0.7 + 0.6 * pow(max(dot(d, moon_dir), 0.0), 8.0));
	float sqm = 22.0 - 1.0857 * log(1.0 + r);
	float limit = min(7.93 - 2.1715 * log(pow(10.0, 4.316 - sqm * 0.2) + 1.0), twilight_limit);
	float e = degrees(asin(clamp(d.y, 0.0, 1.0)));
	float am = 1.0 / (sin(radians(e)) + 0.50572 * pow(e + 6.07995, -1.6364));
	float seen = mag + 0.2 * (am * air - 1.0);
	float vis = clamp((limit + 0.3 - seen) / 1.5, 0.0, 1.0) * clarity * smoothstep(-0.005, 0.03, d.y + dip);
	vis *= 1.0 - smoothstep(0.99990, 0.99995, dot(d, moon_dir));
	if (vis <= 0.003) {
		POSITION = vec4(0.0, 0.0, -1.0, 1.0);
	} else {
		// またたき: 低い星ほど大きい。惑星は面積があるのでまたたかない
		float tw = UV2.y < 0.0 ? 1.0 : 1.0 + min(0.1 * am, 0.4) * air * sin(TIME * (7.0 + 5.0 * fract(UV2.y * 7.3)) + UV2.y * 40.0) * sin(TIME * 3.1 + UV2.y * 90.0);
		float px = max(VIEWPORT_SIZE.y / 1080.0, 0.8) * (2.0 + 0.75 * max(2.5 - mag, 0.0));
		float light = min(0.75 * pow(10.0, -0.17 * (mag - 3.5)), 3.0);
		col = COLOR.rgb * exp(-tau * (am - 1.0) * air) * light * vis * tw * gain;
		vec4 p = PROJECTION_MATRIX * vec4(mat3(VIEW_MATRIX) * d, 1.0);
		p.xy += UV * px * 2.0 / VIEWPORT_SIZE * p.w;
		p.z = p.w * (CLIP_SPACE_FAR + 4e-7);   // 一番遠く (空のすぐ手前)。船や陸の後ろに隠れる (一番遠い値は、OpenGL では -1)
		POSITION = p;
	}
}

void fragment() {
	float q = dot(UV, UV);
	ALBEDO = col * max(exp(-4.0 * q) - 0.018, 0.0);
}
