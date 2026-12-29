class_name PlaneCruise
extends RefCounted
## 時間を大きく早送りしている間の飛行機の動き。
## 舵と翼の力を 1 秒に 240 回解く代わりに、機体を 1 つの点とみなして、推力・抵抗・重さ・傾きから速さと向きを進める。
## 上昇角と傾きは自動操縦の指示 (cmd_path・cmd_bank) に少し遅れて付いていく。自動操縦が無ければ、今の向きと高さのまま。

var plane: Airplane
var air := 0.0         # 真対気速度 [m/s]
var yaw := 0.0         # 機首の向き (北 0、東回り)
var path := 0.0        # 上昇角
var bank := 0.0        # 右への傾き
var _lift_k := 0.0     # 迎え角 × 動圧 (速さと高さが変わったときの迎え角を出す)


func begin(p: Airplane) -> void:
	plane = p
	var va := p.linear_velocity - p.wind_at(p.global_position)
	air = va.length()
	yaw = atan2(va.x, -va.z)
	path = asin(clampf(va.y / maxf(air, 1.0), -1.0, 1.0))
	bank = bank_of(p)
	_lift_k = clampf(p.alpha, -0.05, 0.25) * _q()


## 右への傾き [rad]
static func bank_of(p: Airplane) -> float:
	var b := p.global_basis
	return atan2(-b.x.y, b.y.y)


func end() -> void:
	plane = null


func _q() -> float:
	return maxf(0.5 * Airplane.density(plane.global_position.y) * air * air, 1.0)


## h 秒進める
func advance(h: float, piloted: bool) -> void:
	var p := plane
	var sp := p.spec
	path = lerpf(path, p.cmd_path if piloted else 0.0, 1.0 - exp(-h / 3.0))
	bank = lerpf(bank, p.cmd_bank if piloted else 0.0, 1.0 - exp(-h / 1.5))
	p.spool = lerpf(p.spool, p.throttle, 1.0 - exp(-h / 1.8))
	p.flap_pos = move_toward(p.flap_pos, p.flaps, h / 6.0)
	p.gear_pos = move_toward(p.gear_pos, 1.0 if p.gear_down or not sp.retract else 0.0, h / 5.0)
	p.spoiler_pos = move_toward(p.spoiler_pos, 1.0 if p.spoiler else 0.0, h / 3.0)
	var pos := p.global_position
	var g := Airplane.G
	# 速さ: 抵抗は速さの 2 乗なので、刻みが大きくても行き過ぎないよう分ける
	var n := ceili(h / 0.25)
	for i in n:
		var drag := sp.drag_at(air, pos.y) * (1.0 + 0.5 * p.gear_pos + 0.6 * p.flap_pos * p.flap_pos) / maxf(cos(bank), 0.3) \
			+ 0.5 * 0.09 * sp.spoiler_k * p.spoiler_pos * sp.wing_area() * _q()
		air = maxf(air + ((p.max_thrust(air, pos.y) * p.spool - drag) / sp.mass - g * sin(path)) * h / n, 5.0)
	yaw = wrapf(yaw + g * tan(bank) / air * h, -PI, PI)
	var d := Vector3(sin(yaw) * cos(path), sin(path), -cos(yaw) * cos(path))
	var v := d * air + p.wind_at(pos)
	pos += v * h
	var aoa := clampf(_lift_k / _q() / maxf(cos(bank), 0.3), -0.05, 0.25)
	p.global_transform = Transform3D(Basis(Vector3.UP, -yaw) * Basis(Vector3.RIGHT, path + aoa) * Basis(Vector3.BACK, -bank), pos)
	p.linear_velocity = v
	p.angular_velocity = Vector3(0.0, -g * tan(bank) / air, 0.0)
	p.load_factor = 1.0 / maxf(cos(bank), 0.3)
	p._sense(h)
