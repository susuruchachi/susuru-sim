class_name Trip
extends RefCounted
## 天体の間を飛ぶときの軌道の計算。向きは J2000、天体の中心から見た位置 [m] と速度 [m/s]。
## 数の大きさは 64 bit、向きは Vector3 (32 bit)。惑星の間でも位置のずれは 10 km ほどで、近づくたびに計算し直すので足りる。


## Lambert の問題: r1 から r2 へ、ちょうど T 秒で着く軌道の [出発の速度, 到着の速度]。n と同じ向きに回る。無ければ空
static func lambert(r1: Vector3, r2: Vector3, T: float, mu: float, n: Vector3) -> Array[Vector3]:
	# 半周近く先では 1 + cos がごく小さいので、64 bit で
	var x1: float = r1.x
	var y1: float = r1.y
	var z1: float = r1.z
	var x2: float = r2.x
	var y2: float = r2.y
	var z2: float = r2.z
	var a := sqrt(x1 * x1 + y1 * y1 + z1 * z1)
	var b := sqrt(x2 * x2 + y2 * y2 + z2 * z2)
	var c := clampf((x1 * x2 + y1 * y2 + z1 * z2) / (a * b), -1.0, 1.0)
	var way := 1.0 if r1.cross(r2).dot(n) >= 0.0 else -1.0
	if T <= 0.0 or 1.0 - c < 1.0e-9 or 1.0 + c < 3.0e-7:
		return []
	var A := way * sqrt(a * b * (1.0 + c))
	var lo := -400.0
	var hi := 39.4
	var y := 0.0
	var goal := sqrt(mu) * T
	for i in 60:
		var z := 0.5 * (lo + hi)
		var cs := Orbit._stumpff(z)
		y = a + b + A * (z * cs[1] - 1.0) / sqrt(cs[0])
		if y < 0.0 or pow(y / cs[0], 1.5) * cs[1] + A * sqrt(y) < goal:
			lo = z
		else:
			hi = z
		if hi - lo < 1.0e-11:
			break
	if y <= 0.0 or hi > 39.39 or lo < -399.0:
		return []
	var g := A * sqrt(y / mu)
	return [(r2 - r1 * (1.0 - y / a)) / g, (r2 * (1.0 - y / b) - r1) / g]


## 天体の重力を抜け出したあとの速度が out になる、位置 p での速度
static func leave(p: Vector3, out: Vector3, mu: float) -> Vector3:
	var r := p.length()
	var v := out.length()
	var s := out / v
	var u := p / r
	var d := sqrt(mu / (r * maxf(1.0 + u.dot(s), 1.0e-4)) + v * v * 0.25)
	return s * (d + v * 0.5) + u * (d - v * 0.5)


## 位置 p・速度 v のまま、いちばん近づく距離が rp になるように、横の速さだけを直した速度。way: 横へ進む向き (無ければ今のまま)
static func aim_low(p: Vector3, v: Vector3, rp: float, mu: float, way := Vector3.ZERO) -> Vector3:
	var r := p.length()
	var u := p / r
	var vr := v.dot(u)
	var side := v - u * vr if way == Vector3.ZERO else way - u * way.dot(u)
	if side.length() < 0.01:
		side = u.cross(Vector3(0.1, 0.2, 1.0))
	var h2 := 2.0 * rp * rp * (0.5 * vr * vr - mu / r + mu / rp) / maxf(1.0 - rp * rp / (r * r), 1.0e-6)
	return u * vr + side.normalized() * (sqrt(maxf(h2, 0.0)) / r)


## いちばん近づくまでの時間 [s]。離れていくだけなら負
static func to_peri(o: Orbit) -> float:
	var e := o.elements()
	if is_finite(float(e.period)):
		return e.to_peri
	var ec: float = e.ecc
	var a: float = (Orbit.R + float(e.peri)) / maxf(ec - 1.0, 1.0e-9)
	var f := 2.0 * atanh(clampf(sqrt((ec - 1.0) / (ec + 1.0)) * tan(float(e.nu) * 0.5), -0.9999999, 0.9999999))
	return -(ec * sinh(f) - f) * sqrt(a * a * a / Orbit.MU)


static func pos(b: Solar.Body, t: float) -> Vector3:
	var p := Solar.local(b, t)
	return Vector3(p[0], p[1], p[2])


static func vel(b: Solar.Body, t: float) -> Vector3:
	var p := Solar.local(b, t - 30.0)
	var q := Solar.local(b, t + 30.0)
	return Vector3((q[0] - p[0]) / 60.0, (q[1] - p[1]) / 60.0, (q[2] - p[2]) / 60.0)


static func period(a: float, mu: float) -> float:
	return TAU * sqrt(a * a * a / mu)


## a から b へ、親子・兄弟の間だけを通って行く道
static func route(a: Solar.Body, b: Solar.Body) -> Array:
	var up := []
	var x := a
	while x:
		up.append(x)
		x = x.up
	var down := []
	x = b
	while not x in up:
		down.push_front(x)
		x = x.up
	var out := up.slice(1, up.find(x) + 1)
	if not out.is_empty() and not down.is_empty():
		out.pop_back()      # 兄弟の間は、親に寄らずに直に
	return out + down


## 重力を抜けて速さ v を残す (または、その速さで来て円い軌道に入る) のに要る速さ
static func swing(v: float, r: float, mu: float) -> float:
	return sqrt(v * v + 2.0 * mu / r) - sqrt(mu / r)


static func date(t: float) -> String:
	var d := Time.get_datetime_dict_from_unix_time(int(t + 946728000.0 + 32400.0))
	return "%d年%d月%d日" % [d.year, d.month, d.day]


static func span(t: float) -> String:
	if t < 7200.0:
		return "%d 分" % roundi(t / 60.0)
	if t < 172800.0:
		return "%d 時間" % roundi(t / 3600.0)
	return "%d 日" % roundi(t / 86400.0) if t < 6.3e7 else "%.1f 年" % (t / 3.15576e7)
