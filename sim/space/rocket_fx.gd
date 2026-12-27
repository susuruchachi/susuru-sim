class_name RocketFx
extends Node3D
## ロケットの見た目のうち、噴射のほか: 大気圏突入の光る空気、パラシュート。

var _shell: MeshInstance3D
var _mat: ShaderMaterial
var _light: OmniLight3D
var _drogue: MeshInstance3D
var _mains: MeshInstance3D
var _t := 0.0
var _pts := PackedVector3Array()   # 機体の表面の点 (モデルの座標)
var _shape := -1                   # _pts を作った時の、段と残っている付属品
var _job := []                     # 別スレッドの計算の置き場: [] = なし、[null] = 計算中、[結果]
var _along := Vector3.ZERO         # 今の膜を作った時の進む向き (機体の座標)
var _want := Vector3.ZERO          # 計算中の膜の進む向き
var _nose := Vector3.ZERO


func _ready() -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://sim/space/plasma.gdshader")
	_shell = MeshInstance3D.new()
	_shell.material_override = _mat
	_shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shell.visible = false
	add_child(_shell)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.5, 0.25)
	_light.visible = false
	_light.shadow_enabled = false
	_light.top_level = true
	add_child(_light)
	_drogue = _canopy(3.2, 1, 22.0, 0.0)
	_mains = _canopy(12.5, 3, 40.0, 13.0)


func _canopy(r: float, n: int, rope: float, spread: float) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in n:
		var a := TAU * k / n
		var c := Vector3(cos(a) * spread, sin(a) * spread, -rope)
		var secs := []
		for i in 7:
			var b := PI * 0.5 * i / 6.0 * 0.95
			secs.append([-cos(b) * r * 0.75, maxf(sin(b) * r, 0.05)])
		RocketBuilder._tube(st, secs, func(_z, t): return Color(0.86, 0.32, 0.12) if int(t / TAU * 16.0) % 2 == 0 else Color(0.92, 0.91, 0.88), 32, c)
		for i in 8:
			var q := TAU * i / 8.0
			AircraftBuilder._rod(st, Vector3(0, 0, 0), c + Vector3(cos(q) * r, sin(q) * r, 0), 0.03, Color(0.8, 0.8, 0.78))
	st.index()
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = AircraftBuilder._mat()
	mi.visible = false
	add_child(mi)
	return mi


## 今の機体の三角形のもと (機体の座標)。別スレッドで DeckMap.join に渡す
static func hull(r: Rocket) -> Array:
	var vis := r.get_node_or_null("Visual") as Node3D
	if vis == null:
		return []
	var gone := {}   # 切り離したばかりで、まだ消えていない段
	for n in vis.find_children("*", "Node3D", true, false):
		if n.is_queued_for_deletion():
			gone[n] = true
	return DeckMap.pieces(r, vis, gone)


static func _cg(r: Rocket) -> Vector3:
	return Vector3(0, 0, r._cg) + r._cxy


## 膜を、機体の形と進む向き v (機体の座標) に合わせる。重い計算は別スレッドで行い、できたら差し替える
func _fit(r: Rocket, v: Vector3) -> void:
	if not _job.is_empty():
		if _job[0] == null:
			return
		var d: Dictionary = _job[0]
		_job = []
		_pts = d.pts
		if d.has("arrays"):
			var m := ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, d.arrays)
			_shell.mesh = m
			_along = _want
			_nose = d.nose
			_mat.set_shader_parameter("size", d.size)
	var shape := r.stage * 100 + r._extras_left.size()
	if v.length() < 0.5 or _shape == shape and _along.dot(v) > 0.9997:
		return
	var pts := _pts
	var hold := []
	if _shape != shape:
		pts = PackedVector3Array()
		_shape = shape
		hold = hull(r)
	var cg := Transform3D(Basis.IDENTITY, _cg(r))
	var out := [null]
	_job = out
	_want = v
	BgJobs.fire(func():
		var p := pts if hold.is_empty() else EntryShell.sample(cg * DeckMap.join(hold))
		var d := EntryShell.build(p, v)
		d["pts"] = p
		out[0] = d)


func update(dt: float, r: Rocket) -> void:
	_t = fmod(_t + dt, 100.0)
	var xf := r.get_global_transform_interpolated()
	var k := smoothstep(700.0, 1900.0, r.heat) if not r.wrecked else 0.0
	_shell.visible = k > 0.01
	_light.visible = k > 0.05
	if _shell.visible:
		var v := r.linear_velocity.normalized()
		_fit(r, xf.basis.inverse() * v)
		_mat.set_shader_parameter("power", k)
		_mat.set_shader_parameter("t", _t)
		var L := r.active_length()
		var cg := _cg(r)
		_shell.transform = Transform3D(EntryShell.frame(_along) if _along != Vector3.ZERO else Basis.IDENTITY, -cg)
		_light.global_position = xf * (_nose - cg) + v * r.now().r
		_light.omni_range = L * 2.0
		_light.light_energy = k * 6.0
	var top := Vector3(0, 0, (r.now().z0 - r._cg))
	_drogue.visible = r.chute == 1
	_mains.visible = r.chute == 2 and not r.landed()
	for c in [_drogue, _mains]:
		if c.visible:
			var o := maxf(r.chute_open, 0.05)
			c.transform = Transform3D(Basis.from_scale(Vector3(o, o, 0.4 + 0.6 * o)), top)
