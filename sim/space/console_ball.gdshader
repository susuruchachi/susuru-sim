shader_type spatial;
// 宇宙船の姿勢の球: 真ん中が機首の向き。空の側は青、地面の側は茶、10 度ごとの線
render_mode shadows_disabled, fog_disabled, specular_schlick_ggx;

uniform mat3 look;                 // 球の上の向き → 世界の向き
uniform float dim = 0.0;           // 1 = 地面の無い深い宇宙 (色を落とす)
varying vec3 p;

void vertex() { p = VERTEX; }

float line(float v, float step_, float w) {
	float f = abs(fract(v / step_ - 0.5) - 0.5) * step_;
	return 1.0 - smoothstep(w * 0.5, w * 1.5, f);
}

void fragment() {
	vec3 d = normalize(look * normalize(p));
	float el = degrees(asin(clamp(d.y, -1.0, 1.0)));
	float az = degrees(atan(d.x, -d.z));
	float w = max(fwidth(el), 0.05);
	float wa = w / max(cos(radians(el)), 0.05);
	vec3 up = mix(vec3(0.05, 0.22, 0.5), vec3(0.01, 0.035, 0.12), smoothstep(0.0, 80.0, el));
	vec3 dn = mix(vec3(0.34, 0.19, 0.07), vec3(0.08, 0.04, 0.02), smoothstep(0.0, 80.0, -el));
	vec3 c = mix(dn, up, smoothstep(-w, w, el));
	c = mix(c, vec3(0.03, 0.09, 0.16) * (el > 0.0 ? 1.5 : 0.8), dim * 0.7);
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
	c = c * c * 1.6 + c * 0.12;     // Vulkan / Metal では同じ値が明るく出る
#endif
	float g = line(el, 30.0, w) * 0.8 + line(el, 10.0, w * 0.7) * 0.3;
	if (abs(el) < 80.0) g += line(az, 30.0, wa) * 0.55;
	float hz = 1.0 - smoothstep(w, w * 2.6, abs(el));
	ALBEDO = c;
	ROUGHNESS = 0.42;
	SPECULAR = 0.25;
	METALLIC = 0.1;
	float rim = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0);
	EMISSION = c * 0.55 + vec3(0.45, 0.85, 1.0) * min(g, 1.0) * 0.45 + vec3(1.0) * hz * 0.9 + vec3(0.15, 0.6, 0.9) * rim * 0.7;
}
