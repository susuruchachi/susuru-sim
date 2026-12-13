shader_type spatial;
// 光る面の影の焼き付け用: カメラ (光の塊の位置) からの距離を、far で割って赤 (上位 32 段) と緑 (段の中の端数) で書く。
// 書かれる値がちょうど enc になるようにする (下の OUTPUT_IS_SRGB)。
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled, depth_draw_opaque;

uniform vec3 eye;
uniform float far = 25.0;
// 光のすぐそば (電球の笠や取り付け部品) はさえぎりとみなさない
uniform float ignore = 0.3;
// 色の値の読み戻しの較正用: 横 256 画素に 0..255 を書く
uniform bool calib = false;
varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void fragment() {
	if (calib) {
		float v = floor(UV.x * 256.0) / 255.0;
		ALBEDO = OUTPUT_IS_SRGB ? vec3(v) : to_linear(vec3(v));
	} else {
	float dist = length(wpos - CAMERA_POSITION_WORLD);
	if (dist < ignore) {
		discard;
	}
	// 上位: 32 段を 64 から 6 おきの値 (67, 73, …, 253) で書く。下位: 段の中の端数を 16..239 で書く。
	// iPad などの Mobile 描画は暗い色 (小さな値) の読み戻しが大きくずれ、光の近く (距離が小さい所) に黒い輪が出たので、
	// 暗い値は使わず、段の間も広く空けて、少しずれても読み誤らないようにする
	float d = clamp(dist / far, 0.0, 0.99999) * 32.0;
	float hi = (64.0 + floor(d) * 6.0 + 3.0) / 255.0;
	float lo = (16.0 + fract(d) * 223.0) / 255.0;
	// Compatibility (OpenGL) は書いた値がそのまま残る。Forward+ / Mobile は最後に sRGB へ変換されるので逆を掛ける
	ALBEDO = OUTPUT_IS_SRGB ? vec3(hi, lo, 0.0) : to_linear(vec3(hi, lo, 0.0));
	}
}
