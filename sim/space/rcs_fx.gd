class_name RcsFx
extends MultiMeshInstance3D
## 姿勢制御の噴射: 噴射口ごとの短い白い噴流。求められた回転を助ける噴射口だけが噴く。

var _nz: Array = []
var _arm := 1.0


func setup(list: Array, cg: float) -> void:
	_nz.clear()
	var far := 1.0
	for n: Dictionary in list:
		var p: Vector3 = (n.pos as Vector3) - Vector3(0, 0, cg)
		var d: Vector3 = (n.dir as Vector3).normalized()
		var t := p.cross(-d)
		_nz.append([p, d, t, float(n.get("r", 0.15))])
		far = maxf(far, t.length())
	_arm = far
	visible = false
	if _nz.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _cone()
	mm.instance_count = _nz.size()
	multimesh = mm
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.disable_fog = true
	material_override = m


## 噴く向き = +Z、長さ 1 の円錐。先へ行くほど薄い
static func _cone() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring in [0.45, 1.0]:
		for k in 8:
			var a := TAU * k / 8.0
			var b := TAU * (k + 1) / 8.0
			var q := [Vector3(cos(a) * 0.05, sin(a) * 0.05, 0), Vector3(cos(b) * 0.05, sin(b) * 0.05, 0),
				Vector3(cos(b) * 0.28 * ring, sin(b) * 0.28 * ring, 1), Vector3(cos(a) * 0.28 * ring, sin(a) * 0.28 * ring, 1)]
			for i in [0, 1, 2, 0, 2, 3]:
				st.set_color(Color(1, 1, 1, 0.55 if i < 2 else 0.0))
				st.add_vertex(q[i])
	return st.commit()


func update(cmd: Vector3, push := Vector3.ZERO) -> void:
	if _nz.is_empty():
		return
	visible = cmd.length() > 0.05 or push.length() > 0.03
	if not visible:
		return
	for i in _nz.size():
		var n: Array = _nz[i]
		var t: Vector3 = n[2]
		var k := clampf(t.dot(cmd) / (_arm * maxf(cmd.length(), 0.01)), 0.0, 1.0)
		# 横を向いた噴射口は効きが小さいので噴かない
		k = (k if k > 0.35 else 0.0) * minf(cmd.length() * 1.5, 1.0)
		k = maxf(k, clampf(-(n[1] as Vector3).dot(push), 0.0, 1.0))
		var L: float = maxf(float(n[3]) * 24.0 * k * randf_range(0.8, 1.1), 0.001)
		var d: Vector3 = n[1]
		var b := Basis.looking_at(-d, Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT)
		multimesh.set_instance_transform(i, Transform3D(b.scaled_local(Vector3(L, L, L)), n[0]))
		multimesh.set_instance_color(i, Color(0.8, 0.9, 1.0, k))
