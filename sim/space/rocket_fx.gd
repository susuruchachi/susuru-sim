class_name RocketFx
extends Node3D
## ロケットの見た目のうち、噴射のほか: 大気圏突入の光る空気、パラシュート。

var _shell: MeshInstance3D
var _mat: ShaderMaterial
var _light: OmniLight3D
var _drogue: MeshInstance3D
var _mains: MeshInstance3D
var _t := 0.0


func _ready() -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://sim/space/plasma.gdshader")
	_shell = MeshInstance3D.new()
	_shell.mesh = _drop()
	_shell.material_override = _mat
	_shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shell.visible = false
	_shell.top_level = true
	add_child(_shell)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.5, 0.25)
	_light.visible = false
	_light.shadow_enabled = false
	_light.top_level = true
	add_child(_light)
	_drogue = _canopy(3.2, 1, 22.0, 0.0)
	_mains = _canopy(12.5, 3, 40.0, 13.0)


## 涙形: 半径 1、風上の丸い殻 (-Z) から後ろ (+Z) へ長さ 6
static func _drop() -> ArrayMesh:
	var secs := []
	for i in 7:
		var a := PI * 0.5 * i / 6.0
		secs.append([-cos(a) * 0.55, maxf(sin(a), 0.01)])
	for i in range(1, 9):
		var x := i / 8.0
		secs.append([6.0 * x, 1.0 - 0.55 * x * x])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	RocketBuilder._tube(st, secs, func(_z, _a): return Color.WHITE, 24)
	st.index()
	st.generate_normals()
	return st.commit()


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


func update(dt: float, r: Rocket) -> void:
	_t = fmod(_t + dt, 100.0)
	var xf := r.get_global_transform_interpolated()
	var k := smoothstep(700.0, 1900.0, r.heat) if not r.wrecked else 0.0
	_shell.visible = k > 0.01
	_light.visible = k > 0.05
	if _shell.visible:
		var v := r.linear_velocity.normalized()
		var s := r.now()
		# 風上から見た大きさ: 胴の横幅と、傾いた長さ
		var L := r.active_length()
		var tilt := absf(xf.basis.z.dot(v))
		var wide := s.r * 1.25
		var tall := maxf(s.r * 1.25, 0.5 * L * sqrt(1.0 - tilt * tilt) * 1.06)
		var up := (xf.basis.z - v * xf.basis.z.dot(v))
		up = up.normalized() if up.length() > 0.05 else (Vector3.UP - v * v.y).normalized()
		var b := Basis.looking_at(v, up)
		var front := s.r * 0.75 if not s.capsule else 1.0
		_shell.global_transform = Transform3D(b * Basis.from_scale(Vector3(wide, tall, maxf(wide, tall * 0.5))), xf.origin + v * front)
		_mat.set_shader_parameter("power", k)
		_mat.set_shader_parameter("t", _t)
		_light.global_position = xf.origin + v * s.r * 2.0
		_light.omni_range = L * 2.0
		_light.light_energy = k * 6.0
	var top := Vector3(0, 0, (r.now().z0 - r._cg))
	_drogue.visible = r.chute == 1
	_mains.visible = r.chute == 2 and not r.landed()
	for c in [_drogue, _mains]:
		if c.visible:
			var o := maxf(r.chute_open, 0.05)
			c.transform = Transform3D(Basis.from_scale(Vector3(o, o, 0.4 + 0.6 * o)), top)
