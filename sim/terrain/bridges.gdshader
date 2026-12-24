shader_type spatial;
// OSM から推定した橋。CUSTOM0.x = 本物の橋 (PlateauBridges) のタイルの番号 + 1 (無ければ 0)。
// そのタイルを出している間 (flags の番号の所が 1) は描かない。
render_mode cull_back;

uniform sampler2D flags : filter_nearest;

void vertex() {
	int id = int(CUSTOM0.x + 0.5);
	if (id > 0 && texelFetch(flags, ivec2(id, 0), 0).r > 0.5) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.85;
}
