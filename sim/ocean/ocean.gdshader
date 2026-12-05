shader_type spatial;
render_mode cull_disabled;

// ocean.gd の height_at() と同じ式。どちらかを変えたら両方変えること。
const float GRAVITY = 9.81;
uniform vec4 u_waves[8];      // (dir.x, dir.z, k, amp)
uniform float u_phases[8];
uniform int u_count = 0;
uniform float u_time = 0.0;
uniform float u_scale = 1.0;

uniform vec3 deep_color : source_color = vec3(0.01, 0.07, 0.13);
uniform vec3 shallow_color : source_color = vec3(0.05, 0.28, 0.35);

varying vec3 world_pos;
varying vec3 world_n;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = 0.0;
	float dhx = 0.0;
	float dhz = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= u_count) break;
		vec4 w = u_waves[i];
		float omega = sqrt(GRAVITY * w.z);
		float ph = w.z * (w.x * wp.x + w.y * wp.z) - omega * u_time + u_phases[i];
		h += w.w * sin(ph);
		float c = w.w * w.z * cos(ph);
		dhx += c * w.x;
		dhz += c * w.y;
	}
	h *= u_scale;
	VERTEX.y += h;
	world_pos = vec3(wp.x, h, wp.z);
	world_n = normalize(vec3(-dhx * u_scale, 1.0, -dhz * u_scale));
	NORMAL = (inverse(MODEL_MATRIX) * vec4(world_n, 0.0)).xyz;
}

void fragment() {
	vec3 v = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float fres = pow(1.0 - clamp(dot(world_n, v), 0.0, 1.0), 5.0) * 0.95 + 0.02;
	float crest = clamp(world_pos.y * 0.6 + 0.3, 0.0, 1.0);
	ALBEDO = mix(deep_color, shallow_color, crest * 0.6);
	ROUGHNESS = 0.06;
	METALLIC = 0.0;
	SPECULAR = 0.5 + fres * 0.5;
}
