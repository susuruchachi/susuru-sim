class_name RocketDebris
extends Node3D
## 切り離した段・脱出ロケットなど。ロケットと同じ重力で、噴射も操縦もなく飛び続ける (回転はゆっくり)。離れたら消す。

const LIFE := 240.0
const FAR := 40000.0

var orbit: Orbit
var rocket: Rocket
var _spin := Vector3.ZERO
var _b := Basis.IDENTITY
var _t := 0.0
var _size := 10.0


## parts: 引き取る見た目、mid: その真ん中 (機体の座標)、kick: 後ろへ離れる速さ [m/s]
func start(r: Rocket, o: Orbit, parts: Array[Node3D], mid: Vector3, size: float, kick: float) -> void:
	rocket = r
	orbit = o
	_size = size
	_b = r.global_basis
	var back := _b.z
	# 中心の所から始める (物体どうしの距離は 64 bit の座標の差で出す)
	var f := o.frame() * (_b * mid)
	o.x += f.x
	o.y += f.y
	o.z += f.z
	o.push(back * kick + _b.x * (6.0 if kick < 0.0 else 0.0))
	_spin = _b * Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-0.4, 0.4)).normalized() * minf(0.6 / sqrt(maxf(size, 1.0)), 0.3)
	for c in parts:
		var xf := r.global_transform.affine_inverse() * c.global_transform if c.is_inside_tree() else c.transform
		c.get_parent().remove_child(c)
		add_child(c)
		c.transform = Transform3D(Basis.IDENTITY, -mid) * xf
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	global_transform_later(r, mid)


func global_transform_later(r: Rocket, mid: Vector3) -> void:
	transform = Transform3D(_b, r.global_transform * mid)


func _physics_process(dt: float) -> void:
	if not is_instance_valid(rocket):
		queue_free()
		return
	var t := dt * rocket.warp
	_t += t
	# 落ちてきたら空気で遅れる
	var h := orbit.alt()
	var a := Vector3.ZERO
	if h < 90000.0:
		var v := orbit.ground_velocity()
		var k := 0.5 * Airplane.density(h) * v.length() * 0.012
		a = (-v * k).limit_length(200.0)
	orbit.step(t, a)
	_b = (Basis(_spin.normalized(), _spin.length() * t) * _b).orthonormalized()
	var d: Vector3
	if rocket.high:
		d = rocket.orbit.offset_to(orbit)
	else:
		var p := Geo.to_world(orbit.lat(), orbit.lon())
		p.y = h
		d = p - rocket.global_position
	if _t > LIFE or d.length() > FAR or h < 0.0:
		queue_free()
		return
	global_transform = Transform3D(_b, rocket.global_position + d)
