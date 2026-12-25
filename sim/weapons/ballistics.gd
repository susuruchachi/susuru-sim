class_name Ballistics
extends RefCounted
## 砲弾の弾道: 重力と、速さ・高さで変わる空気の抵抗。
##   a = -g - k(M)·e^(-h/8500)·|v|·v ,  k = ρ0·Cd·A/(2m)
## 弾の重さは口径の 3 乗に比例 (実物の徹甲弾は m/d³ = 11〜15 t/m³)。抵抗係数 Cd は音速の前後で大きくなる。
## 射表 (仰角 → 射程・飛ぶ時間・落ちる角度) を口径と初速ごとに 1 回だけ作り、狙うときはそれを引く。
## 射程は 46 cm・初速 780 m/s・仰角 45° で約 42 km (大和の主砲の公表値) に合う。

const G := 9.81
const DT := 0.1
## 代表的な砲 [口径 mm, 初速 m/s, 弾の重さ kg, 装填 秒, 旋回 度/秒, 俯仰 度/秒, 炸薬の割合, 弾の形 (抵抗の倍率)]
const GUNS := [
	[25.0, 900.0, 0.25, 0.3, 40.0, 40.0, 0.04, 1.3],
	[40.0, 880.0, 0.9, 0.5, 35.0, 30.0, 0.07, 1.2],
	[76.0, 830.0, 6.0, 4.0, 25.0, 20.0, 0.08, 1.7],
	[127.0, 800.0, 25.0, 5.0, 12.0, 12.0, 0.08, 1.7],
	[155.0, 900.0, 55.9, 10.0, 6.0, 10.0, 0.04, 1.42],
	[203.0, 835.0, 125.9, 15.0, 4.0, 12.0, 0.025, 1.38],
	[283.0, 850.0, 300.0, 20.0, 5.0, 8.0, 0.025, 1.2],
	[356.0, 775.0, 673.0, 30.0, 4.0, 5.0, 0.017, 1.2],
	[410.0, 780.0, 1020.0, 24.0, 3.0, 5.0, 0.015, 1.18],
	[460.0, 780.0, 1460.0, 35.0, 2.0, 8.0, 0.023, 1.09],
]
const CALIBERS := [25, 40, 76, 100, 120, 127, 140, 152, 155, 203, 254, 283, 305, 356, 381, 406, 410, 460]

static var _tables := {}


static func nearest_caliber(mm: float) -> float:
	var best := 127.0
	for c in CALIBERS:
		if absf(log(float(c) / maxf(mm, 1.0))) < absf(log(best / maxf(mm, 1.0))):
			best = c
	return best


## 口径 [mm] に合う砲の値 (表の間は補間)
static func gun(cal: float) -> Dictionary:
	var a: Array = GUNS[0]
	var b: Array = GUNS[-1]
	var f := 0.0
	if cal >= b[0]:
		a = b
	for i in GUNS.size() - 1:
		if cal >= GUNS[i][0] and cal < GUNS[i + 1][0]:
			a = GUNS[i]
			b = GUNS[i + 1]
			f = (cal - a[0]) / (b[0] - a[0])
	var r := func(k: int) -> float: return lerpf(a[k], b[k], f)
	var mpd: float = lerpf(a[2] / pow(a[0], 3.0), b[2] / pow(b[0], 3.0), f)
	return {"v0": r.call(1), "mass": mpd * pow(cal, 3.0), "reload": r.call(3), "traverse": r.call(4), "elevate": r.call(5), "he": r.call(6), "form": r.call(7)}


static func drag_k(cal: float) -> float:
	var g := gun(cal)
	var d := cal * 0.001
	return 1.225 * PI * 0.25 * d * d / (2.0 * float(g.mass)) * float(g.form)


## 抵抗係数 (尖った砲弾): 音速より下 0.13、音速の少し上で 0.32、速くなるほど下がる
static func cd(speed: float) -> float:
	var m := speed / 330.0
	if m < 0.85:
		return 0.13
	if m < 1.15:
		return lerpf(0.13, 0.32, (m - 0.85) / 0.3)
	return maxf(0.32 - 0.075 * (m - 1.15), 0.2)


static func accel(v: Vector3, h: float, k: float) -> Vector3:
	var s := v.length()
	return Vector3(0.0, -G, 0.0) - v * (k * cd(s) * exp(-maxf(h, 0.0) / 8500.0) * s)


## 1 刻み (中点法)。[位置, 速度]
static func step(p: Vector3, v: Vector3, k: float, dt: float) -> Array:
	var a1 := accel(v, p.y, k)
	var vm := v + a1 * (0.5 * dt)
	var a2 := accel(vm, p.y + v.y * 0.5 * dt, k)
	return [p + vm * dt, v + a2 * dt]


## 射表: {elev, range, time, fall (落角), vel (着速)} の PackedFloat32Array。仰角 0.5° ごとに最大 max_deg まで
static func table(cal: float, v0: float, max_deg := 45.0) -> Dictionary:
	var key := "%.0f:%.0f:%.0f" % [cal, v0, max_deg]
	if _tables.has(key):
		return _tables[key]
	var k := drag_k(cal)
	var t := {"elev": PackedFloat32Array(), "range": PackedFloat32Array(), "time": PackedFloat32Array(), "fall": PackedFloat32Array(), "vel": PackedFloat32Array()}
	var e := 0.0
	while e <= max_deg + 0.01:
		var p := Vector3.ZERO
		var v := Vector3(cos(deg_to_rad(e)), sin(deg_to_rad(e)), 0.0) * v0
		var time := 0.0
		while e > 0.0 and time < 200.0:
			var n := step(p, v, k, DT)
			if (n[0] as Vector3).y < 0.0:
				var f := p.y / (p.y - (n[0] as Vector3).y)
				p = p.lerp(n[0], f)
				time += DT * f
				break
			p = n[0]
			v = n[1]
			time += DT
		if t.range.size() > 0 and p.x <= t.range[-1]:
			break  # 一番遠くまで届く仰角を過ぎた
		t.elev.append(deg_to_rad(e))
		t.range.append(p.x)
		t.time.append(time)
		t.fall.append(atan2(-v.y, v.x))
		t.vel.append(v.length())
		e += 0.5 if e < 6.0 else 1.5
	_tables[key] = t
	return t


static func max_range(tb: Dictionary) -> float:
	return tb.range[-1]


## 距離 r [m] を撃つ仰角と飛ぶ時間 [仰角, 時間]。dy = 目標の高さ - 砲の高さ。届かなければ x = NAN
static func solve(tb: Dictionary, r: float, dy: float) -> Vector2:
	var rg: PackedFloat32Array = tb.range
	if r > rg[-1]:
		return Vector2(NAN, NAN)
	var i := clampi(rg.bsearch(r) - 1, 0, rg.size() - 2)
	var f := (r - rg[i]) / maxf(rg[i + 1] - rg[i], 1.0e-3)
	# 目標と高さが違う分は、弾道全体を傾ける (弾道は砲を中心に回しても形がほとんど変わらない)
	return Vector2(lerpf(tb.elev[i], tb.elev[i + 1], f) + atan2(dy, r), lerpf(tb.time[i], tb.time[i + 1], f))
