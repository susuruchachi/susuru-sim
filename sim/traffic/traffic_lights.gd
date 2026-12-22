class_name TrafficLights
## 航海灯 (海上衝突予防法の灯火): マスト灯 (白、前方 225°)、舷灯 (右舷 緑・左舷 赤、各 112.5°)、
## 船尾灯 (白、後方 135°)。漁船 (トロール) は緑の上に白の全周灯。
## 明かり (Light) は使わず、画面上で一定の大きさの光の点として描く (軽い)。見える向きの範囲も実物どおり。
## 全船で 1 つの材質を共用し、Traffic が夜だけ u_on を上げる。

const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled;
uniform float u_on = 0.0;
uniform sampler2D u_depth : hint_depth_texture, filter_nearest;
varying vec4 v_cc;
varying float v_vis;
varying vec4 v_col;
void vertex() {
	// NORMAL = 見える向きの中心 (船の座標)、UV2.x = 見える範囲の半分の角度の cos
	vec3 cam = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	vec3 d = normalize(cam - VERTEX);
	v_vis = smoothstep(UV2.x - 0.03, UV2.x + 0.03, dot(d, NORMAL)) * u_on;
	v_col = COLOR;
	vec4 p = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	v_cc = p;
	float dist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	// 画面の高さに対する割合 (3D の解像度を下げても画面上の大きさは同じ)。遠いほど小さく暗く
	float k = clamp(dist / 9000.0, 0.0, 1.0);
	float px = max(mix(6.0, 2.4, sqrt(k)) * VIEWPORT_SIZE.y / 1080.0, 2.0);
	v_vis *= mix(1.0, 0.6, sqrt(k));
	p.xy += (UV * 2.0 - 1.0) * px * 2.0 / VIEWPORT_SIZE * p.w;
	POSITION = p;
}
void fragment() {
	// 隠れるかどうかは光の中心 1 点で決める (海面で下半分だけ切れて半円に見えないよう)
	vec3 ndc = v_cc.xyz / v_cc.w;
	vec2 cuv = ndc.xy * 0.5 + 0.5;
	float dz = texture(u_depth, cuv).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	float scene_z = dz * 2.0 - 1.0;
#else
	float scene_z = dz;
#endif
	vec4 so = INV_PROJECTION_MATRIX * vec4(ndc.xy, scene_z, 1.0);
	vec4 oo = INV_PROJECTION_MATRIX * vec4(ndc.xy, ndc.z, 1.0);
	float lsd = -so.z / so.w;
	float lod = -oo.z / oo.w;
	if (cuv.x < 0.0 || cuv.x > 1.0 || cuv.y < 0.0 || cuv.y > 1.0 || lsd < lod - max(4.0, lod * 0.01)) discard;
	float r = length(UV * 2.0 - 1.0);
	float a = clamp(1.0 - r, 0.0, 1.0);
	ALBEDO = v_col.rgb * (a * a * 3.0 + smoothstep(0.35, 0.0, r) * 2.0) * v_vis;
}
"""

const WHITE := Color(1.0, 0.95, 0.85)
const RED := Color(1.0, 0.15, 0.1)
const GREEN := Color(0.2, 1.0, 0.45)

static var _mat: ShaderMaterial


static func material() -> ShaderMaterial:
	if _mat == null:
		var sh := Shader.new()
		sh.code = SHADER
		_mat = ShaderMaterial.new()
		_mat.shader = sh
	return _mat


## 夜の明るさ 0〜1
static func set_on(v: float) -> void:
	material().set_shader_parameter("u_on", v)


## 船の基準の寸法 (TrafficBuilder.TYPES の値) から灯火を作る
static func make(L: float, B: float, F: float, type: String) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mast := F + clampf(0.09 * L, 4.0, 22.0)
	var side := 0.5 * B
	var ahead := Vector3(0, 0, -1)
	var cs_mast := cos(deg_to_rad(112.5))
	var sb := Vector3(sin(deg_to_rad(56.25)), 0, -cos(deg_to_rad(56.25)))
	var cs_side := cos(deg_to_rad(56.25))
	if type == "fishing":
		_add(st, Vector3(0, mast + 1.2, -0.25 * L), ahead, -2.0, GREEN)
		_add(st, Vector3(0, mast, -0.25 * L), ahead, -2.0, WHITE)
	else:
		_add(st, Vector3(0, mast, -0.3 * L), ahead, cs_mast, WHITE)
		if L > 50.0:
			_add(st, Vector3(0, mast + 5.0, 0.3 * L), ahead, cs_mast, WHITE)
	var zs := -0.1 * L if L > 50.0 else -0.05 * L
	_add(st, Vector3(side, F + 2.0, zs), sb, cs_side, GREEN)
	_add(st, Vector3(-side, F + 2.0, zs), Vector3(-sb.x, 0, sb.z), cs_side, RED)
	_add(st, Vector3(0, F + 1.0, 0.5 * L), Vector3(0, 0, 1), cos(deg_to_rad(67.5)), WHITE)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 頂点は全部同じ点なので、画面の外と判定されて消えないよう範囲を広げる
	mi.extra_cull_margin = 16.0
	return mi


static func _add(st: SurfaceTool, p: Vector3, facing: Vector3, cs: float, col: Color) -> void:
	for uv in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
		st.set_color(col)
		st.set_normal(facing.normalized())
		st.set_uv(uv)
		st.set_uv2(Vector2(cs, 0))
		st.add_vertex(p)
