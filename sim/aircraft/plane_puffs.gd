class_name PlanePuffs
extends MultiMeshInstance3D
## 空気に残る煙と雲の粒をためる所。粒は輪のように使い回し、出したときに 1 回だけ書く (動きはシェーダーの中)。

var _n := 0
var _at := 0
var _now := 0.0
var _until := 0.0


func setup(n: int) -> void:
	_n = n
	var q := QuadMesh.new()
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/aircraft/puffs.gdshader")
	m.render_priority = -1       # 炎は煙の上に描く
	q.material = m
	material_override = m
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = q
	multimesh.instance_count = n
	for i in n:
		multimesh.set_instance_transform(i, Transform3D(Basis(Vector3.ZERO, Vector3(0, 0, 0.001), Vector3(-1.0e4, 1, 0)), Vector3.ZERO))
		multimesh.set_instance_color(i, Color(1, 1, 1, 0))
	custom_aabb = AABB(Vector3.ONE * -60000.0, Vector3.ONE * 120000.0)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	top_level = true
	visible = false


## p: 世界の場所、v: 速さ、from・to: 直径 [m]、life: 消えるまで [秒]、drag: 毎秒の速さの落ち方、rise: 浮き上がる速さ
## seg: 粒を引き伸ばす向きと長さ (速いときの、つながった帯)。0 = 丸い粒
func puff(p: Vector3, v: Vector3, from: float, to: float, life: float, col: Color, drag := 1.5, rise := 0.0, age := 0.0, seg := Vector3.ZERO) -> void:
	multimesh.set_instance_transform(_at, Transform3D(Basis(v, Vector3(from, to, life), Vector3(_now - age, drag, rise)), p - position))
	multimesh.set_instance_color(_at, col)
	multimesh.set_instance_custom_data(_at, Color(seg.x, seg.y, seg.z, 0.0))
	_at = (_at + 1) % _n
	_until = maxf(_until, _now + life)


func advance(dt: float) -> void:
	_now += dt
	visible = _now < _until
	if visible:
		(material_override as ShaderMaterial).set_shader_parameter("now", _now)
	elif _now > 600.0:
		_now = 0.0       # 時刻が大きくなりすぎて粗くなる前に戻す
		_until = 0.0
		for i in _n:
			multimesh.set_instance_color(i, Color(1, 1, 1, 0))


func geo_rebase(sh: Geo.Shift) -> void:
	position = sh.v3(position)
