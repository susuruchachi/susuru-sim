class_name ShipCruise
extends RefCounted
## 時間を早送りしている間の船の動き。
## ふだんの物理 (三角形ごとの浮力、剛体) は 1 秒に 60〜120 回しか進められないので、その間は剛体を止めて、
## 水平面の運動 (前後・横・回頭) だけを大きめの刻みで進める。使う力の式 (MMG・スクリュー・舵・風・浅水) は
## Ship._apply_water_forces と同じ。上下と揺れは、波の面に沿わせる見た目だけ。

## 1 回に進める刻みの数の上限 (小さい速い船は刻みが細かいので、これで倍率が頭打ちになる)
const MAX_STEPS := 60

var ship: Ship
var vel := Vector3.ZERO        # 重心の速度 [m/s]
var rate := 0.0                # 右回頭が正 [rad/s]
var yaw := 0.0
var _rise := 0.0               # 水面からの、いつもの浮き方とのずれ (だんだん 0 へ。潜水艦はそのまま)
var _pitch := 0.0
var _roll := 0.0


func begin(s: Ship) -> void:
	ship = s
	vel = s.linear_velocity
	vel.y = 0.0
	rate = -s.angular_velocity.y
	var e := s.global_basis.get_euler()
	yaw = e.y
	_pitch = e.x
	_roll = e.z
	_rise = s.global_position.y - _level(1.0)[0]
	s.cruising = true
	s.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	s.freeze = true


func end() -> void:
	if ship == null:
		return
	if is_instance_valid(ship):
		ship.cruising = false
		ship.freeze = false
		ship.linear_velocity = vel
		ship.angular_velocity = Vector3(0.0, -rate, 0.0)
	ship = null


## 刻みの長さ: 船が自分の長さの 3% を進む時間
static func step_for(length: float, v: float) -> float:
	return clampf(0.03 * length / maxf(v, 2.0), 0.02, 0.5)


## t 秒進める (位置と速さだけ。剛体へは place で写す)
func advance(t: float) -> void:
	var s := ship
	s._follow_commands(t)
	if s.mooring.moored:
		vel = Vector3.ZERO
		rate = 0.0
		return
	var n := ceili(t / step_for(s.hull_length, vel.length()) - 0.001)
	var h := t / maxi(n, 1)
	var m := s.maneuver
	var com := s.center_of_mass
	var deep := s.sub.on and s.sub.deep
	var pos := s.global_position
	var wnd := Vector3.ZERO
	var bank := Vector2.ZERO
	var side := Vector3.ZERO
	var sail := Vector3.ZERO
	var delta := 0.0 if s.azipod else deg_to_rad(s.max_rudder_deg) * s.rudder
	for i in n:
		var b := Basis(Vector3.UP, yaw)
		var fwd := -b.z
		var right := b.x
		var u := vel.dot(fwd)
		var v_g := vel.dot(right)
		var r := rate
		var v := v_g - m.x_G * r
		var xf := Transform3D(b, pos)
		if i % 4 == 0:
			# ゆっくりしか変わらない力 (水深・風・岸壁・サイドスラスター)
			var env := s._environment_forces(xf, xf * Vector3(0.0, com.y, 0.0), u, v, m)
			wnd = env[0]
			bank = env[1]
			side = s.thrusters.forces(xf, s.ocean, u)
		sail = s._sail_forces(h, fwd, right, u, v, r, 0.0)
		var hull := m.hull_forces(u, v, r)
		if deep and m.resistance:
			hull.x += signf(u) * (m.resistance.total(u) - s.sub.resistance(m.resistance, u))
		var sc := s.screws.forces(m, xf, s.ocean, s.max_rps, u, v, r, delta)
		var xp: float = sc.xp
		var n_screw: float = sc.mx
		var rud: Vector3 = sc.rudder
		s._last_thrust = sc.thrust
		if s.azipod:
			var th := PI * s.rudder
			var y_pod := -xp * sin(th) * minf(m.turn_gain, 2.0)
			xp *= cos(th)
			n_screw *= cos(th)
			rud += Vector3(0.0, y_pod, -s._prop_pos.z * y_pod)
		var X := hull.x + rud.x + xp + wnd.x + sail.x
		var Y := hull.y + rud.y + side.x + wnd.y + bank.x + sail.y
		var N := hull.z + rud.z + n_screw + side.y - m.x_G * Y + wnd.z + bank.y + sail.z
		var mx := m.m_x()
		var my := m.m_y()
		vel += (fwd * ((X + (my - mx) * v_g * r) / (s.mass + mx)) + right * ((Y + (my - mx) * u * r) / (s.mass + my))) * h
		rate += N / (s.inertia.y + m.J_z()) * h
		# 重心が進む。船の原点は重心のまわりを回る
		var c := pos + b * Vector3(com.x, 0.0, com.z) + vel * h
		yaw = wrapf(yaw - rate * h, -PI, PI)
		pos = c - Basis(Vector3.UP, yaw) * Vector3(com.x, 0.0, com.z)
		s._u = u
		s._v = v
		s._r = r
	s._rps = s.screws.mean() * s.max_rps
	if not vel.is_finite() or not pos.is_finite() or not is_finite(rate) or vel.length() > 80.0:
		push_warning("ShipCruise: 計算が壊れたので止めました")
		vel = Vector3.ZERO
		rate = 0.0
		return
	s.global_position = pos
	s.linear_velocity = vel
	s.angular_velocity = Vector3(0.0, -rate, 0.0)


## 船を水面に置く。dt = 実際の時間、k = 波に揺られる度合い (早送りが速いと、揺れが激しくなりすぎるので 0 へ)
func place(dt: float, k: float) -> void:
	var s := ship
	var w := _level(k)
	var a := 1.0 - exp(-dt / 0.4)
	if not s.sub.on:
		_rise *= exp(-dt / 1.5)
	_pitch = lerpf(_pitch, w[1], a)
	var lean := s.sails.heel_for(s.mass, s.spec.gm) if s.sails.on and s.spec else 0.0
	_roll = lerpf(_roll, w[2] - lean, a)
	var p := s.global_position
	var xf := Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, _pitch) * Basis(Vector3.BACK, _roll), Vector3(p.x, w[0] + _rise, p.z))
	s.global_transform = xf
	PhysicsServer3D.body_set_state(s.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	s.linear_velocity = vel
	s.angular_velocity = Vector3(0.0, -rate, 0.0)


## 船の下の水面から [原点の高さ, 縦の傾き, 横の傾き]
func _level(k: float) -> Array:
	var s := ship
	var o := s.ocean
	var p := s.global_position
	var y0 := -s.design_waterline - s._squat
	if s.sub.on and s.sub.under():
		return [y0, 0.0, 0.0]
	if k <= 0.0:
		return [y0, 0.0, 0.0]
	var b := Basis(Vector3.UP, yaw)
	var f := -b.z * (0.35 * s.hull_length)
	var r := b.x * (0.35 * s.hull_beam)
	var hf := o.height_at(p.x + f.x, p.z + f.z)
	var ha := o.height_at(p.x - f.x, p.z - f.z)
	var hr := o.height_at(p.x + r.x, p.z + r.z)
	var hl := o.height_at(p.x - r.x, p.z - r.z)
	return [y0 + (hf + ha + hr + hl) * 0.25 * k, atan((hf - ha) / (0.7 * s.hull_length)) * k,
		clampf(atan((hr - hl) / (0.7 * s.hull_beam)), -0.35, 0.35) * k * 0.6]


