class_name Orbit
extends RefCounted
## 天体のまわりの運動。はじめは地球で、ほかの天体へ行くと中心が替わる (Solar)。天体の中心を原点にした回らない座標 (Z = 北極) を 64 bit で持ち、万有引力のもとで進める。
## GDScript の Vector3 は 32 bit で、軌道の速さ (7.8 km/s) に 1 刻みの加速を足すと 1 % 近く丸められて軌道がずれるため、数を 1 つずつ持つ。
## 世界の座標 (x = 東、y = 上、z = 南) との橋渡しもここで行う。地球は半径 Geo.R の球、ほかの天体は Solar の半径と扁平率の楕円体として扱う。

## 中心の天体の値。Solar.use が入れ替える
static var MU := 3.986004418e14
static var R := Geo.R
static var OMEGA := 7.2921159e-5  # 自転 [rad/s]
static var FLAT := 0.0            # 扁平率

var x := R
var y := 0.0
var z := 0.0
var vx := 0.0
var vy := 0.0
var vz := 0.0
var ang := 0.0                   # 地球が回った角度 (経度 = 赤経 - ang)


static func gravity(h: float) -> float:
	return MU / ((R + h) * (R + h))


static func circular(h: float) -> float:
	return sqrt(MU / (R + h))


func copy() -> Orbit:
	var o := Orbit.new()
	o.x = x; o.y = y; o.z = z
	o.vx = vx; o.vy = vy; o.vz = vz
	o.ang = ang
	return o


## 緯度・経度 [度]、高さ [m]、地面に対する速度 (世界の座標) から決める
func set_local(lat: float, lon: float, h: float, v: Vector3) -> void:
	var p := deg_to_rad(lat)
	var a := deg_to_rad(lon) + ang
	var sp := sin(p)
	var r := R * (1.0 - FLAT * sp * sp) + h
	var cp := cos(p)
	var sa := sin(a)
	var ca := cos(a)
	x = r * cp * ca
	y = r * cp * sa
	z = r * sp
	var e := v.x + OMEGA * r * cp
	var u := float(v.y)
	var n := float(-v.z)
	vx = -sa * e + cp * ca * u - sp * ca * n
	vy = ca * e + cp * sa * u - sp * sa * n
	vz = sp * u + cp * n


func radius() -> float:
	return sqrt(x * x + y * y + z * z)


func alt() -> float:
	var r := radius()
	return r - R * (1.0 - FLAT * z * z / (r * r)) if FLAT > 0.0 else r - R


## その位置 (回らない座標) の高さ [m]
static func height_at(px: float, py: float, pz: float) -> float:
	var r := sqrt(px * px + py * py + pz * pz)
	return r - R * (1.0 - FLAT * pz * pz / (r * r))


func lat() -> float:
	return rad_to_deg(asin(clampf(z / radius(), -1.0, 1.0)))


func lon() -> float:
	return wrapf(rad_to_deg(atan2(y, x) - ang), -180.0, 180.0)


## 世界の座標の向き → 回らない座標の向き (列 = 東・上・南)
func frame() -> Basis:
	var r := radius()
	var q := maxf(sqrt(x * x + y * y), 1.0)
	var ca := x / q
	var sa := y / q
	var cp := q / r
	var sp := z / r
	return Basis(Vector3(-sa, ca, 0.0), Vector3(cp * ca, cp * sa, sp), Vector3(sp * ca, sp * sa, -cp))


## 回らない座標での速度を世界の座標の向きで
func inertial_velocity() -> Vector3:
	return frame().inverse() * Vector3(vx, vy, vz)


## 地面に対する速度 (世界の座標)
func ground_velocity() -> Vector3:
	return frame().inverse() * Vector3(vx + OMEGA * y, vy - OMEGA * x, vz)


## もう 1 つの物体の位置 - 自分の位置 (世界の座標)
func offset_to(o: Orbit) -> Vector3:
	return frame().inverse() * Vector3(o.x - x, o.y - y, o.z - z)


func velocity_to(o: Orbit) -> Vector3:
	return frame().inverse() * Vector3(o.vx - vx, o.vy - vy, o.vz - vz)


func push(dv: Vector3) -> void:
	var d := frame() * dv
	vx += d.x
	vy += d.y
	vz += d.z


## dt 秒進める。a: 重力のほかの加速度 (世界の座標、この間は回らない座標で一定)。4 次のルンゲ・クッタ
func step(dt: float, a := Vector3.ZERO, longest := INF) -> void:
	var f := frame() * a
	var ax := float(f.x)
	var ay := float(f.y)
	var az := float(f.z)
	var d2 := maxf(x * x + y * y + z * z, 1.0)
	var gm := MU
	if d2 < R * R and Solar.main:
		gm *= Solar.pull(Solar.main, sqrt(d2))      # 天体の中では、外側の分は引かない
	# 1 周の 600 分の 1 より細かく
	var n := clampi(ceili(dt / minf(longest, maxf(0.01 * sqrt(d2 * sqrt(d2) / gm), 0.02))), 1, 2000)
	var h := dt / n
	for i in n:
		var k := -gm / pow(x * x + y * y + z * z, 1.5)
		var a1 := k * x + ax
		var b1 := k * y + ay
		var c1 := k * z + az
		var x2 := x + 0.5 * h * vx
		var y2 := y + 0.5 * h * vy
		var z2 := z + 0.5 * h * vz
		var p2 := vx + 0.5 * h * a1
		var q2 := vy + 0.5 * h * b1
		var r2 := vz + 0.5 * h * c1
		k = -gm / pow(x2 * x2 + y2 * y2 + z2 * z2, 1.5)
		var a2 := k * x2 + ax
		var b2 := k * y2 + ay
		var c2 := k * z2 + az
		var x3 := x + 0.5 * h * p2
		var y3 := y + 0.5 * h * q2
		var z3 := z + 0.5 * h * r2
		var p3 := vx + 0.5 * h * a2
		var q3 := vy + 0.5 * h * b2
		var r3 := vz + 0.5 * h * c2
		k = -gm / pow(x3 * x3 + y3 * y3 + z3 * z3, 1.5)
		var a3 := k * x3 + ax
		var b3 := k * y3 + ay
		var c3 := k * z3 + az
		var x4 := x + h * p3
		var y4 := y + h * q3
		var z4 := z + h * r3
		var p4 := vx + h * a3
		var q4 := vy + h * b3
		var r4 := vz + h * c3
		k = -gm / pow(x4 * x4 + y4 * y4 + z4 * z4, 1.5)
		x += h / 6.0 * (vx + 2.0 * p2 + 2.0 * p3 + p4)
		y += h / 6.0 * (vy + 2.0 * q2 + 2.0 * q3 + q4)
		z += h / 6.0 * (vz + 2.0 * r2 + 2.0 * r3 + r4)
		vx += h / 6.0 * (a1 + 2.0 * a2 + 2.0 * a3 + k * x4 + ax)
		vy += h / 6.0 * (b1 + 2.0 * b2 + 2.0 * b3 + k * y4 + ay)
		vz += h / 6.0 * (c1 + 2.0 * c2 + 2.0 * c3 + k * z4 + az)
	ang += OMEGA * dt


## 重力だけで dt 秒進める。長い時間は、刻まずに Kepler の式で一度に求める (天体の中は通らないとき)
func coast(dt: float) -> void:
	var r0 := radius()
	if dt < 60.0 * 0.01 * sqrt(r0 * r0 * r0 / MU) or r0 < R:
		step(dt)
		return
	var v2 := vx * vx + vy * vy + vz * vz
	var rv := x * vx + y * vy + z * vz
	var h2 := r0 * r0 * v2 - rv * rv
	if h2 / MU / (1.0 + sqrt(maxf(1.0 + (v2 - 2.0 * MU / r0) * h2 / (MU * MU), 0.0))) < R:
		step(dt)
		return
	var k := sqrt(MU)
	var al := 2.0 / r0 - v2 / MU
	var t := fmod(dt, TAU / (k * pow(al, 1.5))) if al > 0.0 else dt
	var s0 := rv / k
	# 範囲で挟んだ Newton 法
	var lo := 0.0
	var hi := TAU / sqrt(al) if al > 0.0 else k * t / r0
	var f := func(q: float) -> PackedFloat64Array:
		var c := _stumpff(al * q * q)
		return PackedFloat64Array([s0 * q * q * c[0] + (1.0 - al * r0) * q * q * q * c[1] + r0 * q - k * t,
			s0 * q * (1.0 - al * q * q * c[1]) + (1.0 - al * r0) * q * q * c[0] + r0, c[0], c[1]])
	if al <= 0.0:
		hi = maxf(hi, 1.0)
		for i in 60:
			if f.call(hi)[0] > 0.0:
				break
			lo = hi
			hi *= 1.6
	var q := 0.5 * (lo + hi)
	var o: PackedFloat64Array
	for i in 80:
		o = f.call(q)
		if o[0] > 0.0:
			hi = q
		else:
			lo = q
		var n := q - o[0] / o[1]
		if n <= lo or n >= hi:
			n = 0.5 * (lo + hi)
		if absf(n - q) < 1.0e-13 * hi:
			break
		q = n
	o = f.call(q)
	var a := 1.0 - q * q / r0 * o[2]
	var b := t - q * q * q / k * o[3]
	var r1 := o[1]
	var c := k / (r1 * r0) * (al * q * q * q * o[3] - q)
	var d := 1.0 - q * q / r1 * o[2]
	var p := [x, y, z]
	x = a * p[0] + b * vx
	y = a * p[1] + b * vy
	z = a * p[2] + b * vz
	vx = c * p[0] + d * vx
	vy = c * p[1] + d * vy
	vz = c * p[2] + d * vz
	ang += OMEGA * dt


static func _stumpff(q: float) -> PackedFloat64Array:
	if absf(q) < 1.0e-3:
		return PackedFloat64Array([0.5 - q / 24.0 + q * q / 720.0, 1.0 / 6.0 - q / 120.0 + q * q / 5040.0])
	var s := sqrt(absf(q))
	if q > 0.0:
		return PackedFloat64Array([(1.0 - cos(s)) / q, (s - sin(s)) / (s * q)])
	return PackedFloat64Array([(1.0 - cosh(s)) / q, (s - sinh(s)) / (s * q)])


## 軌道の形: 遠地点・近地点の高さ [m]、離心率、傾き [度]、周期 [s] (離れていく軌道は INF)、遠地点・近地点までの時間 [s]
func elements() -> Dictionary:
	var r := radius()
	var v2 := vx * vx + vy * vy + vz * vz
	var rv := x * vx + y * vy + z * vz
	var hx := y * vz - z * vy
	var hy := z * vx - x * vz
	var hz := x * vy - y * vx
	var h2 := hx * hx + hy * hy + hz * hz
	var en := 0.5 * v2 - MU / r
	var e := sqrt(maxf(1.0 + 2.0 * en * h2 / (MU * MU), 0.0))
	var out := {"ecc": e, "inc": rad_to_deg(acos(clampf(hz / maxf(sqrt(h2), 1.0), -1.0, 1.0))), "peri": h2 / MU / (1.0 + e) - R,
		"apo": INF, "period": INF, "to_apo": INF, "to_peri": INF, "speed": sqrt(v2), "nu": 0.0}
	var cn := clampf((h2 / (MU * r) - 1.0) / maxf(e, 1.0e-9), -1.0, 1.0)
	var nu := acos(cn) * (1.0 if rv >= 0.0 else -1.0)
	out.nu = nu
	if e < 1.0 and en < 0.0:
		var a := -MU / (2.0 * en)
		var n := sqrt(MU / (a * a * a))
		out.apo = a * (1.0 + e) - R
		out.period = TAU / n
		var ea := 2.0 * atan2(sqrt(1.0 - e) * sin(nu * 0.5), sqrt(1.0 + e) * cos(nu * 0.5))
		var m := fposmod(ea - e * sin(ea), TAU)
		out.to_peri = (TAU - m) / n
		out.to_apo = fposmod(PI - m, TAU) / n
	return out


## この座標の向きが、前の状態 (緯度・赤経 [rad]) から回った角度 (世界の座標の回転ベクトル)
static func turned(lat0: float, az0: float, lat1: float, az1: float) -> Vector3:
	var d := wrapf(az1 - az0, -PI, PI)
	return Vector3(-(lat1 - lat0), d * sin(lat0), -d * cos(lat0))


## 2 点の間の、地球の表面に沿った距離 [m]
static func surface_dist(a: Vector2, b: Vector2) -> float:
	var p := deg_to_rad(a.x)
	var q := deg_to_rad(b.x)
	var s := pow(sin((q - p) * 0.5), 2.0) + cos(p) * cos(q) * pow(sin(deg_to_rad(b.y - a.y) * 0.5), 2.0)
	return 2.0 * R * asin(minf(sqrt(s), 1.0))
