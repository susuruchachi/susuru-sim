class_name PlaneLift
extends RefCounted
## 上へ押すエンジン (垂直離陸用のノズル・ヘリのローター) と、それで浮いているときの姿勢の制御・ホバリング。
## 前のフライトシムと同じ考え方: 桿は姿勢の指示 (放すと水平)、効きは「上向きの推力が重さのどれだけを支えているか」に比例し、
## 速くなると翼の舵へ引き継ぐ (ヘリは最後までローターで操縦する)。引き継ぎは失速速度に合わせる: 翼の小さい重い機体
## (サンダーバード 2 号は失速 165 m/s) では、60 m/s で引き継ぐとどちらの舵も効かない速さができて、傾いて落ちる。
## 重心から外れたノズルの偏りは、姿勢の制御が打ち消しているものとする。

const G := 9.80665
const FADE := 60.0            # ノズルの姿勢の制御が効かなくなる速さの、いちばん低い値 [m/s]
const ETL := 0.18             # ローター: 前へ進むと増える揚力
const GROUND := 0.12          # ローター: 地面すれすれで増える揚力

var lever := 0.0              # 0〜1
var spool := 0.0
## 手でのホバリング: 場所・高さ・向きを保つ。桿で動き、climb (-1〜1) で上下する
var hover := false
var climb := 0.0
var at := Vector3.ZERO
## 自動操縦の指示: 速度 (世界の座標、y = 昇降) と機首の方位 (NAN = そのまま)
var cmd := false
var vel := Vector3.ZERO
var yaw := NAN
## 重さのうち、上向きの推力で支えている割合
var share := 0.0

var _aim_p := 0.0
var _aim_r := 0.0
var _aim_y := 0.0             # 機首を回す速さ [rad/s] (右が正)
var _int := Vector3.ZERO
var _trim := 0.0             # ヘリ: 尾翼に当たる風に負けないよう、機首の角度を合わせ続ける分


## 効いている上向きのエンジンが出せる、いちばん大きな力 [N]
func most(a: Airplane) -> float:
	var s := Airplane.density(a.global_position.y) / Airplane.RHO0
	var t := 0.0
	for e in a.spec.lifts:
		if a.group_on[clampi(e.group, 0, 4)]:
			t += e.thrust * (1.0 if e.kind == AircraftSpec.Power.ROCKET else pow(s, 0.8))
	return t * (rotor_factor(a) if a.spec.heli else 1.0)


## ローターの揚力の変わり方: 進むと増え (転移揚力)、速すぎると後ろへ回る羽根が失速し、地面の近くで増える
static func rotor_factor(a: Airplane) -> float:
	var v := a.airspeed
	var top := maxf(a.spec.vmax, 72.0)
	var f := 1.0 + ETL * smoothstep(5.0, 20.0, v) - 0.35 * smoothstep(top, top * 1.32, v)
	var r := maxf(a.spec.rotor_r, 1.0)
	return f * (1.0 + GROUND * clampf(1.0 - a.agl / r, 0.0, 1.0))


func on() -> bool:
	return cmd or hover


func force(a: Airplane) -> float:
	return most(a) * spool


## 手でのホバリングを始める。地上なら浮き上がり、進んでいれば止まれる所をねらう
func start_hover(a: Airplane) -> void:
	var v := Vector3(a.linear_velocity.x, 0.0, a.linear_velocity.z)
	hover = true
	at = a.global_position + v * (v.length() / 1.6 + 1.5)
	at.y = a.global_position.y + (maxf(5.0, a.spec.length * 0.4) if a.on_ground else a.linear_velocity.y * 0.7)
	yaw = heading(a)
	_int = Vector3.ZERO


static func heading(a: Airplane) -> float:
	var z := a.global_transform.basis.z
	return atan2(-z.x, z.z)


## 点 p で止まるための水平の速度。dec = 減速 [m/s²]
static func toward(a: Airplane, p: Vector3, dec := 0.8, top := 1.0e4) -> Vector3:
	var d := p - a.global_position
	d.y = 0.0
	var x := d.length()
	return d / maxf(x, 0.01) * minf(minf(x * 0.22, sqrt(2.0 * dec * x)), top)


func update(a: Airplane, dt: float) -> void:
	var heli := a.spec.heli
	if a.wrecked:
		lever = 0.0
		hover = false
		cmd = false
	elif on():
		if not cmd:
			_manual(a)
		_hold(a, dt)
	else:
		_int = Vector3.ZERO
		_aim_p = a.stick.y * deg_to_rad(25.0 if heli else 15.0)
		_aim_r = a.stick.x * deg_to_rad(35.0 if heli else 25.0)
		_aim_y = a.pedal * deg_to_rad(45.0 if heli else 20.0)
		if heli:
			lever = a.throttle
			if a.alt_hold and not a.on_ground:
				if absf(climb) > 0.01:
					a.alt_target = a.global_position.y + a.linear_velocity.y * 0.5
				_support(a, dt, climb * 5.0 if absf(climb) > 0.01 else clampf((a.alt_target - a.global_position.y) * 0.4, -5.0, 5.0))
				a.throttle = lever
		elif not a.on_ground:
			# 飛んでいる間は、翼の側で保っている機首の角度に合わせる
			_aim_p += clampf(a._hold_pitch, -0.2, 0.25) * clampf(a.ias / maxf(a.spec.stall_clean, 1.0), 0.0, 1.0) if absf(a.stick.y) < 0.03 else 0.0
	spool = lerpf(spool, lever, 1.0 - exp(-dt / 0.4))
	if heli:
		a.spool = spool
		var b := a.global_transform.basis
		_trim = 0.0 if a.on_ground else clampf(_trim + (_aim_p - asin(clampf(-b.z.y, -1.0, 1.0))) * 6.0 * dt, -14.0, 14.0)


## 手でのホバリング
func _manual(a: Airplane) -> void:
	var p := a.global_position
	var top := 15.0 if a.spec.heli else 8.0
	var f := Vector3(sin(heading(a)), 0.0, -cos(heading(a)))
	var r := Vector3(-f.z, 0.0, f.x)
	if a.stick.length() > 0.05:
		vel = f * (-a.stick.y * top) + r * (a.stick.x * top * 0.7)
		var go := Vector3(a.linear_velocity.x, 0.0, a.linear_velocity.z)
		go *= go.length() / 1.6 + 2.0
		at.x = p.x + go.x
		at.z = p.z + go.z
	else:
		vel = toward(a, at)
	if absf(climb) > 0.01:
		vel.y = climb * 4.0
		at.y = p.y + a.linear_velocity.y * 0.7
	else:
		vel.y = clampf((at.y - p.y) * 0.5, -3.0, 3.0)
	vel.y = maxf(vel.y, -maxf(a.agl * 0.3, 0.6))
	if absf(a.pedal) > 0.05:
		yaw = heading(a)
	if a.on_ground and climb < 0.0:
		lever = 0.0
		hover = false
		a.message.emit("着地しました。ホバリングを切ります")


## 速度の指示 (vel) を、機体の傾き・上向きの推力・前へのエンジンにする
func _hold(a: Airplane, dt: float) -> void:
	var sp := a.spec
	var h := heading(a)
	var f := Vector3(sin(h), 0.0, -cos(h))
	var r := Vector3(-f.z, 0.0, f.x)
	var e := vel - a.linear_velocity
	e.y = 0.0
	if a.on_ground:
		_int = Vector3.ZERO
	else:
		# 風に押される分は、少しずつ覚える
		var k := e.limit_length(3.0) * 0.08 * dt
		_int.x = clampf(_int.x + k.x, -2.5, 2.5)
		_int.z = clampf(_int.z + k.z, -2.5, 2.5)
	var acc := (e * 0.9).limit_length(3.5 if sp.heli else 2.5) + Vector3(_int.x, 0.0, _int.z)
	var af := acc.dot(f)
	var side := acc.dot(r)
	if sp.heli:
		_aim_p = clampf(-atan(af / G), -deg_to_rad(25.0), deg_to_rad(20.0))
		_aim_r = clampf(atan(side / G), -0.5, 0.5)
	else:
		# 翼だけで重さを支えてしまうほどは、機首を上げない
		var w := sp.wing()
		var q := 0.5 * Airplane.density(a.global_position.y) * a.airspeed * a.airspeed
		var full := maxf(sp.mass * G / maxf(q * sp.wing_area() * w.slope(), 1.0) + w.alpha0 - w.incidence, 0.0)
		var thr := 0.0
		if not sp.engines.is_empty() and vel.dot(f) > 9.0 and af > -0.5:
			thr = clampf((sp.mass * af + q * sp.cd_body) / maxf(a.max_thrust(maxf(a.airspeed, 1.0), a.global_position.y), 1.0), 0.0, 1.0)
			_aim_p = minf(deg_to_rad(6.0), full * 0.95) * clampf(a.ias / sp.stall_clean, 0.0, 1.0)
		else:
			_aim_p = clampf(-atan(af / G), -deg_to_rad(10.0), minf(deg_to_rad(10.0), full * 0.9))
		a.throttle = move_toward(a.throttle, thr, dt * 0.5)
		a.spoiler = af < -1.0 and a.ias > 0.6 * sp.stall_clean
		var lim := deg_to_rad(lerpf(12.0, 22.0, clampf(a.ias / 40.0, 0.0, 1.0)))
		_aim_r = clampf(atan(side / G), -lim, lim)
	_aim_y = a.pedal * deg_to_rad(40.0) if not cmd else 0.0
	if not is_nan(yaw) and (cmd or absf(a.pedal) <= 0.05):
		_aim_y = clampf(wrapf(yaw - h, -PI, PI) * 0.8, -0.45, 0.45)
	if a.on_ground and vel.y <= 0.0:
		lever = move_toward(lever, 0.0, dt)
	else:
		_support(a, dt, vel.y)
	if sp.heli:
		a.throttle = lever


## 昇降の速さ vs [m/s] になる上向きの推力。翼が支えている分は引く
func _support(a: Airplane, dt: float, vs: float) -> void:
	var e := vs - a.linear_velocity.y
	if not a.on_ground:
		_int.y = clampf(_int.y + clampf(e, -2.0, 2.0) * 0.25 * dt, -2.0, 2.0)
	var need := a.spec.mass * (G + clampf(e, -3.0, 3.0) + _int.y) - a.aero_y
	lever = clampf(need / maxf(most(a) * maxf(a.global_transform.basis.y.y, 0.5), 1.0), 0.0, 1.0)


## 姿勢の制御のモーメント (機体の座標)。f = 今の上向きの推力
func torque(a: Airplane, b: Basis, w: Vector3, f: float) -> Vector3:
	share = f / (a.spec.mass * G)
	var heli := a.spec.heli
	var k := clampf(share * 1.5, 0.0, 1.0) if heli else minf(share, 1.5) * clampf(1.0 - a.ias / maxf(FADE, a.spec.stall_clean * 1.2), 0.0, 1.0)
	if k < 1.0e-3:
		return Vector3.ZERO
	var pitch := asin(clampf(-b.z.y, -1.0, 1.0))
	var bank := atan2(-b.x.y, b.y.y)
	var kp := 5.0 if heli else 2.2
	var kd := 3.5 if heli else 2.6
	return a.spec.inertia * k * Vector3(kp * clampf(_aim_p - pitch, -0.6, 0.6) + _trim - kd * w.x, -3.0 * (_aim_y + w.y), -kp * clampf(_aim_r - bank, -0.6, 0.6) - kd * w.z)


## 浮いて操縦している間の、翼の舵のねらい (機首の角度, 傾き)
func aims() -> Vector2:
	return Vector2(_aim_p, _aim_r)


func reset() -> void:
	lever = 0.0
	spool = 0.0
	hover = false
	cmd = false
	climb = 0.0
	share = 0.0
	_trim = 0.0
	_int = Vector3.ZERO
