class_name TrafficShip
extends Node3D
## ほかの船 (AI 船) 1 隻。自船のような細かい水の力の計算はせず (重いので)、
## - 水平の動き: 野本の 1 次の操縦運動モデル T ṙ + r = K δ と、速力の 1 次遅れ。K, T は全長・速力から
##   (旋回径が全長の約 3 倍になる値)
## - 上下・縦揺れ・横揺れ: 船首尾・両舷の海面の高さを、船の大きさに応じてならして追う
## - 航法: 目的地へ向かう自動操舵と、海上衝突予防法に沿った避航 (TrafficAI)
## 位置などは 2D (x, z) で持ち、方位 psi は北 (-Z) = 0、時計回り [rad]。

var type := ""
var type_name := ""
var length := 100.0
var beam := 16.0
var draft := 6.0
var mass := 1.0e6
## 航海速力 [m/s]
var service_speed := 6.0
## レーダーに映る大きさ [m] (NavDisplay が読む)
var radar_radius := 50.0

var pos := Vector2.ZERO
var psi := 0.0
var u := 0.0
var r := 0.0
## 衝突などで押された分の速度 (水の抵抗でだんだん消える)
var drift := Vector2.ZERO
var rudder := 0.0

## 指令: 針路 [rad] と速力 [m/s]
var psi_cmd := 0.0
var u_cmd := 0.0

## 航路: 順に向かう点。最後まで着いたら arrived = true
var route: PackedVector2Array = []
var route_i := 0
var arrived := false
## 漁船: 決まった航路を持たず、近くをうろうろする
var wander := false
## 避航で針路を右へずらしている角度 [rad]
var avoid := 0.0
## 相手の id → [あと何回このまま使うか, 陸で隔てられているか]
var sep := {}
## 狭い水路で、相手のどちら側を通るか (右 = 1、左 = -1、まだ = 0)
var pass_side := 0
## 衝突のあと、機関を止めている残り時間 [秒]
var stopped := 0.0

const MAX_RUDDER := 0.61   # 35°

var _mesh: MeshInstance3D
var _heave := 0.0
var _pitch := 0.0
var _roll := 0.0
var _wave_t := 0.0


func setup(t: String, rng: RandomNumberGenerator) -> void:
	type = t
	var d: Dictionary = TrafficBuilder.TYPES[t]
	type_name = d["name"]
	var s := rng.randf_range(0.85, 1.15)
	length = d["L"] * s
	beam = d["B"] * s
	draft = d["T"] * s
	mass = 1025.0 * d["cb"] * length * beam * draft
	service_speed = d["kn"] * rng.randf_range(0.85, 1.05) * 0.514444
	radar_radius = maxf(0.5 * length, 10.0)
	wander = t == "fishing"
	_mesh = TrafficBuilder.build(t, rng)
	_mesh.scale = Vector3.ONE * s
	add_child(_mesh)
	_mesh.add_child(TrafficLights.make(d["L"], d["B"], d["F"], t))
	add_to_group("radar_target")


func forward() -> Vector2:
	return Vector2(sin(psi), -cos(psi))


func velocity() -> Vector2:
	return forward() * u + drift


## 1 コマ分進める (水平の動き)
func step(dt: float) -> void:
	var U := maxf(absf(u), 1.0)
	var K := 1.1 * U / length
	var T := 2.5 * length / U
	# 自動操舵: 針路のずれに比例、回頭の速さで抑える (PD)
	var err := wrapf(psi_cmd - psi, -PI, PI)
	var want := clampf(1.5 * err - 0.8 * T * r, -MAX_RUDDER, MAX_RUDDER)
	rudder = move_toward(rudder, want, deg_to_rad(2.5) * dt)   # 舵取機 2.5°/秒 (大型船)
	# 舵は船の速さが無いと効かない
	r += (K * rudder * clampf(absf(u) / 2.0, 0.0, 1.0) - r) / T * dt
	var cmd := 0.0 if stopped > 0.0 else u_cmd
	stopped = maxf(stopped - dt, 0.0)
	# 速力の 1 次遅れ (大きい船ほどゆっくり)。旋回中は速力が落ちる
	var tu := 30.0 + 0.6 * length
	u += (cmd * (1.0 - 0.35 * clampf(absf(rudder) / MAX_RUDDER, 0.0, 1.0)) - u) / tu * dt
	psi = wrapf(psi + r * dt, -PI, PI)
	drift *= exp(-dt / 25.0)
	pos += velocity() * dt


## 見た目を置く。ocean があれば波に乗せる (wave_every 回に 1 回だけ海面を測る)
func place(ocean: Ocean, dt: float, sample: bool) -> void:
	if ocean and sample:
		var f := forward() * 0.35 * length
		var s := Vector2(-f.y, f.x).normalized() * 0.4 * beam
		var hb := ocean.height_at(pos.x + f.x, pos.y + f.y)
		var hs := ocean.height_at(pos.x - f.x, pos.y - f.y)
		var hp := ocean.height_at(pos.x - s.x, pos.y - s.y)
		var hr := ocean.height_at(pos.x + s.x, pos.y + s.y)
		_wave_t = 0.25 * (hb + hs + hp + hr)
		_pitch_target = atan2(hb - hs, 0.7 * length)
		_roll_target = atan2(hr - hp, 0.8 * beam)
	# 大きい船ほどゆっくり、小さく揺れる
	var a := 1.0 - exp(-dt / (0.4 + length / 60.0))
	_heave = lerpf(_heave, _wave_t, a)
	_pitch = lerpf(_pitch, _pitch_target, a)
	# 旋回中は外へ傾く (遠心力)
	_roll = lerpf(_roll, _roll_target + clampf(u * r * 0.6, -0.15, 0.15), a)
	position = Vector3(pos.x, _heave, pos.y)
	rotation = Vector3(_pitch, -psi, _roll)


var _pitch_target := 0.0
var _roll_target := 0.0


## 船体を 2D の「カプセル」(中心線の線分 + 半幅) とみなす: [線分の端 a, 端 b, 半径]
func capsule() -> Array:
	var h := forward() * maxf(0.5 * length - 0.5 * beam, 0.0)
	return [pos + h, pos - h, 0.5 * beam]
