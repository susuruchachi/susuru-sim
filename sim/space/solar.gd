class_name Solar
extends RefCounted
## 太陽系: 太陽・惑星・衛星・小惑星・彗星の、大きさ・重さ・自転・軌道・大気・中身。
## - 位置は太陽を原点にした J2000 の赤道座標 [m]。64 bit で計算する (Vector3 は 32 bit なので、天体の間の距離には使わない)
## - 惑星: JPL の平均軌道要素。月: Astronomical Almanac の略算式。ほか: JPL Horizons の 2026-12-27 の接触軌道要素 (そこから離れるほど、ずれる)
## - 宇宙船の動きは、いちばん強く引く天体 (main) を中心にした Orbit で進める。重力の届く範囲 (soi) を出入りすると、中心を替える (switch_to)
## 高さは、天体の半径 r (扁平な惑星は楕円体) から測る。ガスの惑星は 1 気圧の所、太陽は光球が 0。

const AU := 1.495978707e11
const G := 6.6743e-11
const DAY := 86400.0
const EPOCH := 2461401.5          # orbits.json の日 (ユリウス日)
enum Kind { STAR, GAS, ROCK }


class Body:
	var id := ""
	var name := ""
	var kind: int = Kind.ROCK
	var up: Body                  # まわっている相手 (太陽は null)
	var kids: Array[Body] = []
	var r := 1.0                  # 平均半径 [m]
	var gm := 0.0                 # 万有引力定数 × 質量
	var flat := 0.0               # 扁平率
	var soi := INF                # この天体の重力が主になる距離 [m]
	var pole := PackedFloat64Array()   # 天体の座標 → J2000 (3×3、行ごと)
	var w0 := 0.0                 # J2000.0 での自転の角度と、速さ [rad/s]
	var spin := 0.0
	var el := []                  # 軌道要素
	var std := []                 # 惑星の平均軌道要素
	var shape := Vector3.ZERO     # いびつな小天体の半径 [m] (0 = 丸い)
	var neck := 0.0
	var map := ""
	var tint := Color.WHITE
	var gain := 1.0
	var albedo := 0.3
	var hgt := ""
	var rough := 0.02             # 地面の荒さ (起伏の高さ ÷ 幅)
	var craters := 0.0            # くぼ地の量 と、いちばん大きいもの [m]
	var crater_r := 0.0
	var tiles := []               # 細かい写真 [[Trek の名前, 拡張子, 一番細かい段, 明るさ], …]
	var air := {}                 # 大気: p0 [気圧], T, H [m], mol [kg/mol], col 空の色, haze 夕方の色, tau 濃さ, top [m]
	var rows := []                # 中のようす (INSIDE)
	var guess := false            # 模様は想像
	var note := ""
	# 今の位置と速度
	var x := 0.0
	var y := 0.0
	var z := 0.0
	var at := NAN

	func solid() -> bool:
		return kind == Kind.ROCK

	## 大気のいちばん上 [m] (早送り・軌道の下限)
	func top() -> float:
		return float(air.top) if not air.is_empty() else 0.0

	func irregular() -> bool:
		return shape != Vector3.ZERO

	## 軌道に乗るときの、ちょうどよい高さ [m]
	func orbit_h() -> float:
		return maxf(top() * 1.5, clampf(r * 0.15, minf(r * 1.5, 3000.0), 4.0e7))


static var bodies: Array[Body] = []
static var by := {}
## 今、宇宙船の動きの中心にしている天体
static var main: Body
## J2000.0 からの時間 [s] (世界時)
static var t := 0.0
static var _ready := false


static func setup() -> void:
	if _ready:
		return
	_ready = true
	var orb: Dictionary = (load("res://assets/solar/orbits.json") as JSON).data["orbits"]
	for d: Array in TABLE:
		var b := Body.new()
		b.id = d[0]
		b.name = d[1]
		b.kind = d[2]
		b.r = d[4] * 1000.0
		b.gm = d[5] * 1.0e9
		by[b.id] = b
		bodies.append(b)
		if d[3] != "":
			b.up = by[d[3]]
			b.up.kids.append(b)
		var o: Dictionary = d[6]
		for k: String in o:
			if k not in ["pole", "w", "std", "day", "shape"]:
				b.set(k, o[k])
		if o.has("shape"):
			b.shape = (o.shape as Vector3) * 1000.0
		b.std = STANDISH.get(b.id, [])
		b.el = orb.get(b.id, [])
		if b.map == "":
			b.map = b.id
		if o.has("pole"):
			b.pole = _pole(o.pole[0], o.pole[1])
			b.w0 = deg_to_rad(o.w[0])
			b.spin = deg_to_rad(o.w[1]) / DAY
		elif b.id != "earth":
			_lock(b, float(o.get("day", 0.0)))
		b.rows = INSIDE.get(b.id, [])
		if b.rows.is_empty() and b.solid():
			b.rows = _solid_rows(b)
	by.earth.spin = 7.2921159e-5
	by.earth.pole = _pole(0.0, 90.0)
	for b in bodies:
		if b.up:
			var a: float = b.std[0] * AU if not b.std.is_empty() else b.el[1]
			b.soi = maxf(a * (1.0 - (b.el[0] if not b.el.is_empty() else 0.0)) * pow(b.gm / b.up.gm, 0.4), maxf(b.r * 8.0, 30000.0))
	main = by.earth


static func body(id: String) -> Body:
	setup()
	return by[id]


## 地球以外の天体のそばにいるか
static func away() -> bool:
	return main != null and main.id != "earth"


static func jd() -> float:
	return Astro.J2000 + t / DAY


static func set_jd(j: float) -> void:
	setup()
	t = (j - Astro.J2000) * DAY


# ---------------------------------------------------------------- 向き

## 赤経・赤緯 [度] を北極にした座標 → J2000 (行ごとの 3×3)
static func _pole(ra: float, dec: float) -> PackedFloat64Array:
	var a := deg_to_rad(ra)
	var d := deg_to_rad(dec)
	if dec >= 90.0:
		return PackedFloat64Array([1, 0, 0, 0, 1, 0, 0, 0, 1])
	# X = 赤道が天の赤道と交わる所、Z = 北極、Y = Z × X
	return PackedFloat64Array([-sin(a), -cos(a) * sin(d), cos(a) * cos(d), cos(a), -sin(a) * sin(d), sin(a) * cos(d), 0.0, cos(d), sin(d)])


## いつも同じ面を親に向ける衛星 (day = 0) と、自転の分からない小天体
static func _lock(b: Body, day: float) -> void:
	var inc := deg_to_rad(b.el[2])
	var node := deg_to_rad(b.el[3])
	var n := [sin(inc) * sin(node), -sin(inc) * cos(node), cos(inc)]
	# 北極は、黄道の北の側
	var s := 1.0 if n[1] * -sin(deg_to_rad(Astro.OBLIQUITY)) + n[2] * cos(deg_to_rad(Astro.OBLIQUITY)) >= 0.0 else -1.0
	b.pole = _pole(rad_to_deg(atan2(n[1] * s, n[0] * s)), rad_to_deg(asin(clampf(n[2] * s, -1.0, 1.0))))
	if day != 0.0:
		b.spin = TAU / (day * 3600.0)
		return
	b.spin = deg_to_rad(b.el[6]) * s
	# 経度 0 を、平均の動きで親の向きへ
	var e: Array = b.el.duplicate()
	e[0] = 0.0
	var p := _kepler(e, (EPOCH - Astro.J2000) * DAY)
	var q := from_j2000(b, -p[0], -p[1], -p[2])
	b.w0 = fposmod(atan2(q[1], q[0]) - b.spin * (EPOCH - Astro.J2000) * DAY, TAU)


static func to_j2000(b: Body, x: float, y: float, z: float) -> PackedFloat64Array:
	var m := b.pole
	return PackedFloat64Array([m[0] * x + m[1] * y + m[2] * z, m[3] * x + m[4] * y + m[5] * z, m[6] * x + m[7] * y + m[8] * z])


static func from_j2000(b: Body, x: float, y: float, z: float) -> PackedFloat64Array:
	var m := b.pole
	return PackedFloat64Array([m[0] * x + m[3] * y + m[6] * z, m[1] * x + m[4] * y + m[7] * z, m[2] * x + m[5] * y + m[8] * z])


static func pole_basis(b: Body) -> Basis:
	var m := b.pole
	return Basis(Vector3(m[0], m[3], m[6]), Vector3(m[1], m[4], m[7]), Vector3(m[2], m[5], m[8]))


## 自転の角度 [rad] (天体の座標の X 軸から、経度 0 まで)
static func spin_angle(b: Body, at := t) -> float:
	if b.id == "earth":
		var j := Astro.J2000 + at / DAY
		return deg_to_rad(fposmod(Astro.sun_mean_longitude(j) + 360.0 * fposmod(j - 0.5, 1.0) - 180.0, 360.0))
	return fposmod(b.w0 + b.spin * at, TAU)


# ---------------------------------------------------------------- 位置

static func _kepler(e: Array, at: float) -> PackedFloat64Array:
	return _place(e[1], e[0], deg_to_rad(e[2]), deg_to_rad(e[3]), deg_to_rad(e[4]), deg_to_rad(fposmod(e[5] + e[6] * (at - (EPOCH - Astro.J2000) * DAY), 360.0)))


static func _place(a: float, e: float, inc: float, node: float, w: float, m: float) -> PackedFloat64Array:
	m = wrapf(m, -PI, PI)
	var ea := m + e * sin(m) if e < 0.8 else PI * signf(m + 1.0e-12)
	for i in 30:
		var d := (ea - e * sin(ea) - m) / (1.0 - e * cos(ea))
		ea -= d
		if absf(d) < 1.0e-13:
			break
	var p := a * (cos(ea) - e)
	var q := a * sqrt(1.0 - e * e) * sin(ea)
	var cw := cos(w)
	var sw := sin(w)
	var cn := cos(node)
	var sn := sin(node)
	var ci := cos(inc)
	var si := sin(inc)
	return PackedFloat64Array([(cw * cn - sw * sn * ci) * p + (-sw * cn - cw * sn * ci) * q,
		(cw * sn + sw * cn * ci) * p + (-sw * sn + cw * cn * ci) * q, sw * si * p + cw * si * q])


static func _ecl(p: PackedFloat64Array) -> PackedFloat64Array:
	var c := cos(deg_to_rad(Astro.OBLIQUITY))
	var s := sin(deg_to_rad(Astro.OBLIQUITY))
	return PackedFloat64Array([p[0], c * p[1] - s * p[2], s * p[1] + c * p[2]])


## 親から見た位置 [m] (J2000)
static func local(b: Body, at: float) -> PackedFloat64Array:
	if b.up == null:
		return PackedFloat64Array([0, 0, 0])
	if b.id == "moon":
		return _moon(at)
	if b.std.is_empty():
		return _kepler(b.el, at)
	var k := b.std
	var c := at / DAY / 36525.0
	var peri: float = k[4] + k[10] * c
	var node: float = k[5] + k[11] * c
	return _ecl(_place((k[0] + k[6] * c) * AU, k[1] + k[7] * c, deg_to_rad(k[2] + k[8] * c), deg_to_rad(node), deg_to_rad(peri - node),
		deg_to_rad(fposmod(k[3] + k[9] * c - peri, 360.0))))


static func _s(deg: float) -> float:
	return sin(deg_to_rad(deg))


static func _moon(at: float) -> PackedFloat64Array:
	var c := at / DAY / 36525.0
	var lo := 218.32 + 481267.881 * c + 6.29 * _s(135.0 + 477198.87 * c) - 1.27 * _s(259.3 - 413335.36 * c) + 0.66 * _s(235.7 + 890534.22 * c) \
		+ 0.21 * _s(269.9 + 954397.74 * c) - 0.19 * _s(357.5 + 35999.05 * c) - 0.11 * _s(186.5 + 966404.03 * c) - 1.39697 * c
	var la := 5.13 * _s(93.3 + 483202.02 * c) + 0.28 * _s(228.2 + 960400.89 * c) - 0.28 * _s(318.3 + 6003.15 * c) - 0.17 * _s(217.6 - 407332.21 * c)
	var px := 0.9508 + 0.0518 * _s(225.0 + 477198.87 * c) + 0.0095 * _s(349.3 - 413335.36 * c) + 0.0078 * _s(325.7 + 890534.22 * c) + 0.0028 * _s(359.9 + 954397.74 * c)
	var r := 6378137.0 / _s(px)
	lo = deg_to_rad(fposmod(lo, 360.0))
	la = deg_to_rad(la)
	return _ecl(PackedFloat64Array([r * cos(la) * cos(lo), r * cos(la) * sin(lo), r * sin(la)]))


## 天体の位置を今の時刻のものにする
static func refresh(b: Body) -> void:
	if b.at == t:
		return
	b.at = t
	var p := local(b, t)
	if b.up:
		refresh(b.up)
		p[0] += b.up.x
		p[1] += b.up.y
		p[2] += b.up.z
	b.x = p[0]
	b.y = p[1]
	b.z = p[2]


## 太陽から見た速度 [m/s]
static func velocity(b: Body) -> PackedFloat64Array:
	var v := PackedFloat64Array([0, 0, 0])
	while b.up:
		var p := local(b, t - 30.0)
		var q := local(b, t + 30.0)
		for i in 3:
			v[i] += (q[i] - p[i]) / 60.0
		b = b.up
	return v


## 宇宙船の位置 (太陽から、J2000)
static func ship(o: Orbit) -> PackedFloat64Array:
	refresh(main)
	var p := to_j2000(main, o.x, o.y, o.z)
	return PackedFloat64Array([p[0] + main.x, p[1] + main.y, p[2] + main.z])


## J2000 の向き → 世界の座標の向き
static func world_from_j2000(o: Orbit) -> Basis:
	return (pole_basis(main) * o.frame()).transposed()


# ---------------------------------------------------------------- 中心の天体を替える

static func use(b: Body) -> void:
	setup()
	main = b
	Orbit.MU = b.gm if b.id != "earth" else 3.986004418e14
	Orbit.R = b.r if b.id != "earth" else Geo.R
	Orbit.OMEGA = b.spin
	Orbit.FLAT = b.flat


## 今いる所で中心にするべき天体
static func dominant(p: PackedFloat64Array) -> Body:
	var best: Body = by.sun
	for b in bodies:
		if b.up == null or b.soi >= best.soi:
			continue
		refresh(b)
		var d := dist(b, p)
		if d < b.soi * (1.02 if b == main else 1.0):
			best = b
	return best


static func dist(b: Body, p: PackedFloat64Array) -> float:
	var x := p[0] - b.x
	var y := p[1] - b.y
	var z := p[2] - b.z
	return sqrt(x * x + y * y + z * z)


## o (今の中心から見た位置・速度) を、b から見たものに直す。前の世界の座標の向き → 新しい世界の座標の向き、を返す
static func switch_to(o: Orbit, b: Body) -> Basis:
	var was := world_from_j2000(o)
	var p := ship(o)
	var v := to_j2000(main, o.vx, o.vy, o.vz)
	var u := velocity(main)
	var w := velocity(b)
	refresh(b)
	use(b)
	var q := from_j2000(b, p[0] - b.x, p[1] - b.y, p[2] - b.z)
	var s := from_j2000(b, v[0] + u[0] - w[0], v[1] + u[1] - w[1], v[2] + u[2] - w[2])
	o.x = q[0]; o.y = q[1]; o.z = q[2]
	o.vx = s[0]; o.vy = s[1]; o.vz = s[2]
	o.ang = spin_angle(b)
	return (world_from_j2000(o) * was.transposed()).orthonormalized()


# ---------------------------------------------------------------- 大気と中身

## 高さ h [m] での中のようす: {T [K], p [気圧], rho, name, col, glow, cover, scale [m], vis [m]}
static func inside(b: Body, h: float) -> Dictionary:
	if b.rows.is_empty():
		return {}
	var a: Array = b.rows[0]
	var c: Array = a
	for r: Array in b.rows:
		c = r
		if h > r[0] * 1000.0:
			break
		a = r
	var k := 0.0 if a == c else clampf((h / 1000.0 - a[0]) / (c[0] - a[0]), 0.0, 1.0)
	var mixl := func(i: int) -> float: return exp(lerpf(log(maxf(a[i], 1.0e-12)), log(maxf(c[i], 1.0e-12)), k))
	return {"T": mixl.call(1), "p": mixl.call(2), "rho": mixl.call(3), "name": a[4], "col": (a[5] as Color).lerp(c[5], k), "glow": lerpf(a[6], c[6], k),
		"cover": lerpf(a[7], c[7], k), "scale": mixl.call(8) * 1000.0, "vis": mixl.call(9) * 1000.0}


static func density(h: float) -> float:
	var b := main
	if not b.air.is_empty() and (h > 0.0 or b.solid()):
		return b.air.p0 * 101325.0 * b.air.mol / (8.314 * b.air.T) * exp(-maxf(h, 0.0) / b.air.H) if h < b.air.top else 0.0
	if h >= 0.0 or b.solid():
		return 0.0
	return inside(b, h).rho


static func sound(_h: float) -> float:
	return sqrt(1.35 * 8.314 * main.air.T / main.air.mol) if not main.air.is_empty() else 300.0


## 中心から r の所の重力 ÷ 表面の外と同じ式の重力 (中に入ると、外側の分は引かない)
static func pull(b: Body, r: float) -> float:
	if r >= b.r * (1.0 - b.flat):
		return 1.0
	var x := r / b.r
	# 中ほど重い星ほど、中の方まで強い (x³ = 一様な星)
	var n := 1.4 if b.kind == Kind.GAS else 0.9 if b.kind == Kind.STAR else 2.6
	if b.kind == Kind.STAR:
		return 1.0 - exp(-pow(x / 0.33, 2.2)) if x < 0.9 else 1.0
	return pow(x, n) if x > 0.3 else pow(0.3, n) * pow(x / 0.3, 3.0)


## 岩や氷の天体の中 (殻・マントル・核)
static func _solid_rows(b: Body) -> Array:
	var r := b.r / 1000.0
	var g := b.gm / (b.r * b.r)
	var rho := b.gm / G / (4.18879 * pow(b.r, 3.0))
	var pc := 0.5 * rho * g * b.r / 101325.0 * 1.4
	var icy := rho < 2300.0
	var hot := clampf(r / 6000.0, 0.02, 1.0)
	var T0 := float(b.air.T) if not b.air.is_empty() else 100.0 if icy else 250.0
	var c1 := Color(0.5, 0.62, 0.72) if icy else Color(0.3, 0.26, 0.22)
	var c2 := Color(0.32, 0.45, 0.6) if icy else Color(0.42, 0.2, 0.1)
	var s := clampf(r * 0.002, 0.02, 6.0)
	if r < 150.0:
		return [[0, T0, 0.001, rho, "がれきと岩の中", c1, 0.0, 0.8, s, s], [-r, T0 * 1.05, maxf(pc, 0.01), rho * 1.1, "がれきと岩の中", c1.darkened(0.3), 0.0, 0.8, s, s]]
	var core := lerpf(500.0, 5400.0, hot)
	return [
		[0, T0, 0.01, rho * 0.8, "地殻" if not icy else "氷の殻", c1, 0.0, 0.8, s, s],
		[-r * 0.06, lerpf(T0, 1300.0, hot), pc * 0.08, rho * 0.9, "地殻の底" if not icy else "氷の殻の底", c1.darkened(0.3), 0.02, 0.8, s * 2, s * 2],
		[-r * 0.09, lerpf(270.0, 1600.0, hot), pc * 0.12, rho, "マントル" if not icy else "地下の海・氷のマントル", c2, 0.35 * hot, 0.7, s * 5, s * 6],
		[-r * 0.5, core * 0.6, pc * 0.6, rho * 1.2, "マントル" if not icy else "氷と岩のマントル", c2, 0.8 * hot, 0.6, s * 8, s * 8],
		[-r * 0.56, core * 0.8, pc * 0.7, rho * 1.8, "核", Color(1.0, 0.5, 0.18), 1.6 * hot, 0.5, s * 8, s * 10],
		[-r, core, pc, rho * 2.2, "核", Color(1.0, 0.75, 0.4), 2.6 * hot, 0.4, s * 10, s * 12]]


# ---------------------------------------------------------------- 表

const STANDISH := {
	"mercury": Astro.PLANETS["水星"], "venus": Astro.PLANETS["金星"], "earth": Astro.EARTH, "mars": Astro.PLANETS["火星"],
	"jupiter": Astro.PLANETS["木星"], "saturn": Astro.PLANETS["土星"],
	"uranus": [19.18916464, 0.04725744, 0.77263783, 313.23810451, 170.95427630, 74.01692503, -0.00196176, -0.00004397, -0.00242939, 428.48202785, 0.40805281, 0.04240589],
	"neptune": [30.06992276, 0.00859048, 1.77004347, -55.12002969, 44.96476227, 131.78422574, 0.00026291, 0.00005105, 0.00035372, 218.45945325, -0.32241464, -0.00508664],
	"pluto": [39.48211675, 0.24882730, 17.14001206, 238.92903833, 224.06891629, 110.30393684, -0.00031596, 0.00005170, 0.00004818, 145.20780515, -0.04062942, -0.01183482],
}

const S := Kind.STAR
const A := Kind.GAS
const K := Kind.ROCK
## [番号, 名前, 種類, 親, 平均半径 km, GM km³/s², そのほか]
const TABLE := [
	["sun", "太陽", S, "", 695700.0, 1.32712440018e11, {"pole": [286.13, 63.87], "w": [84.176, 14.1844], "flat": 0.0}],
	["mercury", "水星", K, "sun", 2439.7, 22031.9, {"pole": [281.01, 61.41], "w": [329.5988, 6.1385108], "hgt": "mercury", "rough": 0.022, "craters": 1.0, "crater_r": 1500.0, "albedo": 0.14,
		"gain": 0.9, "tiles": [["Mercury/EQ/Mercury_MESSENGER_MDIS_Basemap_BDR_Mosaic_Global_166m", "jpg", 6, 1.0]]}],
	["venus", "金星", K, "sun", 6051.8, 324858.6, {"pole": [272.76, 67.16], "w": [160.2, -1.4813688], "hgt": "venus", "rough": 0.018, "albedo": 0.75, "gain": 0.75,
		"air": {"p0": 92.0, "T": 737.0, "H": 15900.0, "mol": 0.0434, "col": Color(0.95, 0.72, 0.38), "haze": Color(1.0, 0.62, 0.3), "tau": 6.0, "top": 250000.0}}],
	["earth", "地球", K, "sun", 6371.0, 398600.44, {"albedo": 0.37, "air": {"p0": 1.0, "T": 288.0, "H": 8400.0, "mol": 0.029, "col": Color(0.35, 0.58, 1.0), "haze": Color(1.0, 0.55, 0.3), "tau": 0.5, "top": 120000.0}}],
	["moon", "月", K, "earth", 1737.4, 4902.8, {"hgt": "moon", "rough": 0.02, "craters": 1.0, "crater_r": 700.0, "albedo": 0.12, "gain": 1.5,
		"tiles": [["Moon/EQ/LRO_WAC_Mosaic_Global_303ppd_v02", "jpg", 8, 1.0], ["Moon/EQ/Kaguya_TCortho_Mosaic_Global_4096ppd", "png", 12, 0.8]]}],
	["mars", "火星", K, "sun", 3389.5, 42828.4, {"pole": [317.681, 52.887], "w": [176.63, 350.89198226], "flat": 0.0, "hgt": "mars", "rough": 0.02, "craters": 0.35, "crater_r": 500.0, "albedo": 0.17,
		"gain": 1.0, "tiles": [["Mars/EQ/Mars_Viking_MDIM21_ClrMosaic_global_232m", "jpg", 7, 1.0]],
		"air": {"p0": 0.0063, "T": 215.0, "H": 11100.0, "mol": 0.0434, "col": Color(0.86, 0.62, 0.42), "haze": Color(0.5, 0.66, 0.9), "tau": 0.35, "top": 110000.0}}],
	["phobos", "フォボス", K, "mars", 11.08, 0.000711, {"hgt": "phobos", "rough": 0.03, "craters": 1.0, "crater_r": 300.0, "albedo": 0.07, "gain": 0.45, "note": "火星に近づき続けている、じゃがいも形の衛星"}],
	["deimos", "ダイモス", K, "mars", 6.2, 0.0000985, {"shape": Vector3(7.8, 6.0, 5.1), "map": "phobos", "tint": Color(1.0, 0.93, 0.84), "rough": 0.015, "craters": 0.4, "crater_r": 600.0, "albedo": 0.07, "gain": 0.5, "guess": true}],
	["jupiter", "木星", A, "sun", 71492.0, 126686531.9, {"pole": [268.057, 64.495], "w": [284.95, 870.536], "flat": 0.06487, "albedo": 0.52, "gain": 0.68,
		"air": {"p0": 1.0, "T": 165.0, "H": 27000.0, "mol": 0.0022, "col": Color(0.55, 0.68, 0.85), "haze": Color(0.95, 0.7, 0.5), "tau": 0.5, "top": 500000.0}}],
	["amalthea", "アマルテア", K, "jupiter", 83.5, 0.138, {"shape": Vector3(125, 73, 64), "map": "phobos", "tint": Color(1.0, 0.55, 0.4), "rough": 0.03, "craters": 1.0, "crater_r": 9000.0, "albedo": 0.09, "gain": 0.5, "guess": true}],
	["io", "イオ", K, "jupiter", 1821.6, 5959.9, {"rough": 0.02, "albedo": 0.63, "gain": 1.1, "note": "太陽系でいちばん火山の多い天体"}],
	["europa", "エウロパ", K, "jupiter", 1560.8, 3202.7, {"rough": 0.008, "albedo": 0.67, "gain": 1.2, "tint": Color(1.0, 0.97, 0.93), "tiles": [["Europa/EQ/20150218_europa_global_map_20000x10000", "png", 5, 1.0]]}],
	["ganymede", "ガニメデ", K, "jupiter", 2634.1, 9887.8, {"rough": 0.014, "craters": 0.5, "crater_r": 3000.0, "albedo": 0.43, "tiles": [["Ganymede/EQ/Ganymede_Voyager_GalileoSSI_Global_ClrMosaic_1435m", "png", 3, 1.0]]}],
	["callisto", "カリスト", K, "jupiter", 2410.3, 7179.3, {"rough": 0.016, "craters": 1.0, "crater_r": 5000.0, "albedo": 0.17, "gain": 1.3}],
	["saturn", "土星", A, "sun", 60268.0, 37931206.2, {"pole": [40.589, 83.537], "w": [38.9, 810.7939024], "flat": 0.09796, "albedo": 0.47,
		"air": {"p0": 1.0, "T": 134.0, "H": 59500.0, "mol": 0.0021, "col": Color(0.75, 0.75, 0.7), "haze": Color(0.95, 0.8, 0.55), "tau": 0.6, "top": 900000.0}}],
	["mimas", "ミマス", K, "saturn", 198.2, 2.504, {"rough": 0.03, "craters": 1.0, "crater_r": 2500.0, "albedo": 0.96, "gain": 1.25}],
	["enceladus", "エンケラドス", K, "saturn", 252.1, 7.21, {"rough": 0.012, "craters": 0.2, "crater_r": 800.0, "albedo": 1.3, "gain": 1.8, "tiles": [["Enceladus/EQ/Enceladus_Cassini_mosaic_global_110m", "jpg", 5, 1.0]]}],
	["tethys", "テティス", K, "saturn", 531.1, 41.21, {"rough": 0.025, "craters": 1.0, "crater_r": 2500.0, "albedo": 1.2, "gain": 1.5}],
	["dione", "ディオネ", K, "saturn", 561.4, 73.11, {"rough": 0.022, "craters": 0.9, "crater_r": 2500.0, "albedo": 0.99, "gain": 1.5}],
	["rhea", "レア", K, "saturn", 763.8, 153.94, {"rough": 0.022, "craters": 1.0, "crater_r": 3000.0, "albedo": 0.95, "gain": 1.5}],
	["titan", "タイタン", K, "saturn", 2574.7, 8978.1, {"rough": 0.008, "albedo": 0.22, "gain": 1.6,
		"air": {"p0": 1.45, "T": 94.0, "H": 21000.0, "mol": 0.0276, "col": Color(0.9, 0.58, 0.2), "haze": Color(0.95, 0.5, 0.18), "tau": 3.2, "top": 600000.0}}],
	["hyperion", "ヒペリオン", K, "saturn", 135.0, 0.3753, {"shape": Vector3(180, 133, 103), "map": "phobos", "tint": Color(1.0, 0.85, 0.7), "day": 312.0, "rough": 0.05, "craters": 1.0, "crater_r": 14000.0, "albedo": 0.3, "gain": 0.8, "guess": true}],
	["iapetus", "イアペトゥス", K, "saturn", 734.5, 120.5, {"rough": 0.025, "craters": 1.0, "crater_r": 4000.0, "albedo": 0.25, "gain": 1.2}],
	["phoebe", "フェーベ", K, "saturn", 106.5, 0.5532, {"shape": Vector3(109, 108.5, 101.8), "map": "ceres", "day": 9.27, "rough": 0.04, "craters": 1.0, "crater_r": 9000.0, "albedo": 0.08, "gain": 0.45, "guess": true}],
	["uranus", "天王星", A, "sun", 25559.0, 5793951.3, {"pole": [257.311, -15.175], "w": [203.81, -501.1600928], "flat": 0.02293, "albedo": 0.51,
		"air": {"p0": 1.0, "T": 76.0, "H": 27700.0, "mol": 0.0026, "col": Color(0.55, 0.85, 0.9), "haze": Color(0.7, 0.9, 0.9), "tau": 0.8, "top": 500000.0}}],
	["miranda", "ミランダ", K, "uranus", 235.8, 4.4, {"map": "mimas", "tint": Color(1.0, 0.98, 0.95), "rough": 0.045, "craters": 0.7, "crater_r": 5000.0, "albedo": 0.32, "gain": 0.9, "guess": true}],
	["ariel", "アリエル", K, "uranus", 578.9, 83.46, {"map": "dione", "rough": 0.025, "craters": 0.6, "crater_r": 5000.0, "albedo": 0.53, "gain": 1.2, "guess": true}],
	["umbriel", "ウンブリエル", K, "uranus", 584.7, 85.09, {"map": "rhea", "rough": 0.022, "craters": 1.0, "crater_r": 9000.0, "albedo": 0.26, "gain": 0.65, "guess": true}],
	["titania", "チタニア", K, "uranus", 788.9, 226.9, {"map": "tethys", "tint": Color(1.0, 0.94, 0.9), "rough": 0.022, "craters": 0.8, "crater_r": 7000.0, "albedo": 0.35, "gain": 0.95, "guess": true}],
	["oberon", "オベロン", K, "uranus", 761.4, 205.3, {"map": "rhea", "tint": Color(1.0, 0.92, 0.86), "rough": 0.024, "craters": 1.0, "crater_r": 9000.0, "albedo": 0.31, "gain": 0.8, "guess": true}],
	["neptune", "海王星", A, "sun", 24764.0, 6835099.5, {"pole": [299.36, 43.46], "w": [249.978, 541.1397757], "flat": 0.01708, "albedo": 0.41, "gain": 1.3,
		"air": {"p0": 1.0, "T": 72.0, "H": 20000.0, "mol": 0.0026, "col": Color(0.4, 0.62, 1.0), "haze": Color(0.6, 0.8, 1.0), "tau": 0.8, "top": 450000.0}}],
	["proteus", "プロテウス", K, "neptune", 210.0, 2.6, {"shape": Vector3(218, 208, 201), "map": "ceres", "rough": 0.04, "craters": 1.0, "crater_r": 12000.0, "albedo": 0.1, "gain": 0.5, "guess": true}],
	["triton", "トリトン", K, "neptune", 1353.4, 1428.5, {"rough": 0.01, "craters": 0.15, "crater_r": 2000.0, "albedo": 0.76, "gain": 1.1}],
	["pluto", "冥王星", K, "sun", 1188.3, 869.6, {"pole": [132.993, -6.163], "w": [302.695, 56.3625225], "hgt": "pluto", "rough": 0.02, "craters": 0.3, "crater_r": 1500.0, "albedo": 0.55, "gain": 1.2,
		"air": {"p0": 0.00001, "T": 44.0, "H": 50000.0, "mol": 0.028, "col": Color(0.4, 0.6, 1.0), "haze": Color(0.5, 0.65, 1.0), "tau": 0.012, "top": 30000.0}}],
	["charon", "カロン", K, "pluto", 606.0, 105.9, {"hgt": "charon", "rough": 0.025, "craters": 0.5, "crater_r": 2000.0, "albedo": 0.35}],
	["ceres", "ケレス", K, "sun", 469.7, 62.63, {"pole": [291.418, 66.764], "w": [170.65, 952.1532], "hgt": "ceres", "rough": 0.022, "craters": 1.0, "crater_r": 1500.0, "albedo": 0.09, "gain": 0.55,
		"tiles": [["Ceres/EQ/Ceres_Dawn_FC_DLR_global_59ppd_Feb2016", "jpg", 5, 1.0]], "note": "小惑星帯でいちばん大きい準惑星"}],
	["vesta", "ベスタ", K, "sun", 261.4, 17.288, {"pole": [309.031, 42.235], "w": [285.39, 1617.3329428], "hgt": "vesta", "rough": 0.025, "craters": 1.0, "crater_r": 1200.0, "albedo": 0.42, "gain": 1.4,
		"tiles": [["Vesta/EQ/Vesta_Dawn_FC_HAMO_Mosaic_Global_74ppd", "jpg", 5, 1.0]]}],
	["pallas", "パラス", K, "sun", 255.5, 13.63, {"shape": Vector3(284, 266, 224), "map": "ceres", "day": 7.813, "rough": 0.04, "craters": 1.0, "crater_r": 20000.0, "albedo": 0.16, "gain": 0.7, "guess": true}],
	["juno", "ジュノー", K, "sun", 123.0, 1.8, {"shape": Vector3(160, 133, 100), "map": "vesta", "day": 7.21, "rough": 0.05, "craters": 1.0, "crater_r": 14000.0, "albedo": 0.24, "guess": true}],
	["hygiea", "ヒギエア", K, "sun", 217.0, 5.8, {"shape": Vector3(225, 215, 212), "map": "ceres", "day": 13.83, "rough": 0.03, "craters": 1.0, "crater_r": 16000.0, "albedo": 0.07, "gain": 0.4, "guess": true}],
	["eros", "エロス", K, "sun", 8.4, 0.0004463, {"pole": [11.35, 17.22], "w": [326.07, 1639.38864745], "shape": Vector3(17.2, 5.6, 5.6), "map": "phobos", "tint": Color(1.0, 0.82, 0.62), "rough": 0.03, "craters": 0.8, "crater_r": 1800.0, "albedo": 0.25, "gain": 0.9, "guess": true}],
	["itokawa", "イトカワ", K, "sun", 0.165, 2.1e-9, {"pole": [90.53, -66.3], "w": [0.0, 712.143], "shape": Vector3(0.267, 0.147, 0.104), "neck": 0.3, "map": "ryugu", "tint": Color(1.0, 0.9, 0.76), "rough": 0.05, "craters": 0.2, "crater_r": 18.0, "albedo": 0.29, "gain": 1.0, "guess": true, "note": "はやぶさが降りた小惑星"}],
	["ryugu", "リュウグウ", K, "sun", 0.448, 3.0e-8, {"pole": [96.4, -66.4], "w": [0.0, 1132.9], "shape": Vector3(0.502, 0.495, 0.42), "rough": 0.045, "craters": 0.4, "crater_r": 60.0, "albedo": 0.045, "gain": 0.4, "note": "はやぶさ2が降りた小惑星"}],
	["bennu", "ベンヌ", K, "sun", 0.245, 4.89e-9, {"pole": [85.45, -60.36], "w": [140.688, 2011.1457], "shape": Vector3(0.283, 0.271, 0.23), "map": "ryugu", "rough": 0.05, "craters": 0.4, "crater_r": 40.0, "albedo": 0.044, "gain": 0.4, "guess": true}],
	["halley", "ハレー彗星", K, "sun", 5.5, 1.5e-5, {"shape": Vector3(7.6, 4.1, 4.1), "map": "ryugu", "day": 52.8, "rough": 0.05, "craters": 0.4, "crater_r": 800.0, "albedo": 0.04, "gain": 0.35, "guess": true, "note": "次に太陽に近づくのは 2061 年"}],
	["67p", "チュリュモフ・ゲラシメンコ彗星", K, "sun", 1.65, 6.66e-7, {"shape": Vector3(2.5, 1.7, 1.4), "neck": 0.45, "map": "ryugu", "day": 12.4, "rough": 0.06, "craters": 0.4, "crater_r": 200.0, "albedo": 0.06, "gain": 0.45, "guess": true}],
	["haumea", "ハウメア", K, "sun", 780.0, 267.4, {"shape": Vector3(1050, 840, 537), "map": "enceladus", "day": 3.915, "rough": 0.015, "craters": 0.5, "crater_r": 9000.0, "albedo": 0.66, "gain": 1.5, "guess": true}],
	["makemake", "マケマケ", K, "sun", 715.0, 207.0, {"map": "triton", "tint": Color(1.0, 0.82, 0.7), "day": 22.8, "rough": 0.015, "craters": 0.4, "crater_r": 9000.0, "albedo": 0.81, "guess": true}],
	["eris", "エリス", K, "sun", 1163.0, 1108.0, {"map": "europa", "tint": Color(1.0, 1.0, 1.05), "day": 378.9, "rough": 0.012, "craters": 0.4, "crater_r": 9000.0, "albedo": 0.96, "gain": 1.1, "guess": true}],
]

## 中のようす。上から順に [高さ km, 温度 K, 気圧, 密度 kg/m³, 名前, 色, 自分で光る強さ, 雲の量, 雲の大きさ km, 見通し km]
## 木星・土星: Galileo の突入機と内部の計算、太陽: 標準太陽模型
const INSIDE := {
	"sun": [
		[20000, 1.0e6, 1e-7, 1e-12, "コロナ", Color(1.0, 0.85, 0.6), 0.05, 0.2, 9000, 60000],
		[2500, 8000, 1e-6, 1e-9, "彩層", Color(1.0, 0.42, 0.25), 0.5, 0.35, 2500, 9000],
		[0, 5772, 0.1, 2e-4, "光球 (太陽の表面)", Color(1.0, 0.76, 0.38), 2.6, 0.75, 900, 1500],
		[-2000, 14000, 50, 0.01, "対流層", Color(1.0, 0.82, 0.5), 3.2, 0.7, 1300, 2500],
		[-190000, 2.0e6, 6e7, 190, "対流層", Color(1.0, 0.9, 0.7), 4.0, 0.6, 9000, 15000],
		[-215000, 2.4e6, 9e7, 230, "放射層", Color(1.0, 0.95, 0.85), 4.6, 0.35, 15000, 26000],
		[-515000, 7.5e6, 3e10, 20000, "放射層", Color(0.95, 0.97, 1.0), 5.2, 0.3, 15000, 26000],
		[-535000, 8.0e6, 4e10, 30000, "核 (水素がヘリウムに変わる所)", Color(0.86, 0.93, 1.0), 6.0, 0.4, 12000, 22000],
		[-695700, 1.57e7, 2.5e11, 150000, "太陽の中心", Color(0.8, 0.9, 1.0), 7.0, 0.4, 12000, 22000]],
	"jupiter": [
		[120, 165, 0.01, 0.0015, "成層圏のもや", Color(0.86, 0.8, 0.72), 0.0, 0.0, 60, 900],
		[34, 125, 0.25, 0.05, "アンモニアの雲の上", Color(0.95, 0.88, 0.78), 0.0, 0.35, 34, 260],
		[4, 155, 0.8, 0.14, "アンモニアの氷の雲", Color(0.96, 0.87, 0.74), 0.0, 0.72, 26, 70],
		[-18, 195, 1.6, 0.22, "雲のすきま", Color(0.84, 0.62, 0.42), 0.0, 0.4, 24, 110],
		[-40, 225, 2.6, 0.3, "硫化水素アンモニウムの雲", Color(0.72, 0.42, 0.24), 0.0, 0.74, 22, 45],
		[-70, 270, 4.8, 0.45, "水の雲と雷", Color(0.42, 0.42, 0.47), 0.0, 0.8, 20, 26],
		[-130, 340, 12, 0.9, "暗い水素の海の上", Color(0.2, 0.13, 0.1), 0.0, 0.5, 30, 40],
		[-900, 1700, 5000, 45, "熱く濃い水素", Color(0.55, 0.16, 0.05), 0.12, 0.4, 90, 130],
		[-6000, 4200, 2.0e5, 350, "液体のような水素", Color(1.0, 0.36, 0.1), 0.5, 0.45, 500, 800],
		[-14000, 6000, 2.0e6, 900, "金属水素の海", Color(1.0, 0.5, 0.22), 1.1, 0.55, 1500, 2200],
		[-55000, 15000, 3.0e7, 4000, "金属水素の海", Color(1.0, 0.72, 0.42), 2.0, 0.5, 2500, 3500],
		[-60000, 18000, 4.0e7, 8000, "ぼんやりした核", Color(1.0, 0.85, 0.65), 2.6, 0.45, 2500, 3500],
		[-71492, 20000, 7.0e7, 20000, "木星の中心", Color(1.0, 0.92, 0.8), 3.0, 0.4, 2500, 3500]],
	"saturn": [
		[250, 140, 0.01, 0.0015, "成層圏のもや", Color(0.92, 0.84, 0.66), 0.0, 0.0, 90, 1200],
		[70, 90, 0.2, 0.06, "アンモニアの雲の上", Color(0.95, 0.87, 0.68), 0.0, 0.3, 50, 400],
		[0, 134, 1.0, 0.19, "アンモニアの氷の雲", Color(0.95, 0.85, 0.62), 0.0, 0.7, 40, 110],
		[-90, 200, 4.0, 0.45, "硫化水素アンモニウムの雲", Color(0.72, 0.52, 0.3), 0.0, 0.72, 35, 70],
		[-200, 290, 11, 0.95, "水の雲と雷", Color(0.42, 0.4, 0.4), 0.0, 0.78, 30, 40],
		[-400, 450, 50, 3, "暗い水素の海の上", Color(0.18, 0.12, 0.09), 0.0, 0.5, 40, 60],
		[-3000, 2000, 8000, 60, "熱く濃い水素", Color(0.55, 0.18, 0.06), 0.15, 0.4, 150, 220],
		[-28000, 6000, 2.0e6, 900, "金属水素の海", Color(1.0, 0.5, 0.22), 1.0, 0.55, 1500, 2200],
		[-45000, 10000, 1.0e7, 2500, "岩と氷の混じる核", Color(1.0, 0.7, 0.4), 1.7, 0.45, 1800, 2600],
		[-60268, 12000, 1.6e7, 6000, "土星の中心", Color(1.0, 0.85, 0.6), 2.2, 0.4, 1800, 2600]],
	"uranus": [
		[150, 60, 0.02, 0.005, "成層圏のもや", Color(0.68, 0.9, 0.93), 0.0, 0.0, 60, 900],
		[20, 60, 0.5, 0.2, "メタンの雲の上", Color(0.72, 0.92, 0.95), 0.0, 0.25, 40, 260],
		[-5, 82, 1.3, 0.42, "メタンの雲", Color(0.8, 0.95, 0.97), 0.0, 0.6, 28, 90],
		[-60, 130, 5, 1.1, "硫化水素の雲", Color(0.36, 0.56, 0.6), 0.0, 0.72, 26, 50],
		[-250, 300, 50, 5, "水の雲", Color(0.12, 0.2, 0.26), 0.0, 0.75, 26, 36],
		[-3500, 2200, 1.0e5, 500, "熱い大気の底", Color(0.4, 0.2, 0.1), 0.15, 0.4, 150, 220],
		[-6000, 2800, 2.0e5, 1300, "熱く濃い氷の海 (水・アンモニア)", Color(0.95, 0.45, 0.2), 0.6, 0.55, 700, 1000],
		[-20000, 5500, 6.0e6, 4000, "岩の核", Color(1.0, 0.6, 0.3), 1.2, 0.5, 900, 1300],
		[-25559, 6000, 8.0e6, 9000, "天王星の中心", Color(1.0, 0.7, 0.4), 1.5, 0.4, 900, 1300]],
	"neptune": [
		[120, 60, 0.02, 0.005, "成層圏のもや", Color(0.42, 0.62, 0.98), 0.0, 0.0, 60, 900],
		[25, 55, 0.4, 0.18, "メタンの雲の上", Color(0.44, 0.66, 1.0), 0.0, 0.3, 45, 280],
		[-5, 80, 1.4, 0.45, "メタンの雲", Color(0.72, 0.86, 1.0), 0.0, 0.62, 30, 90],
		[-60, 130, 5, 1.1, "硫化水素の雲", Color(0.2, 0.34, 0.62), 0.0, 0.72, 26, 50],
		[-250, 300, 50, 5, "水の雲", Color(0.08, 0.13, 0.26), 0.0, 0.75, 26, 36],
		[-3000, 2200, 1.0e5, 500, "熱い大気の底", Color(0.4, 0.2, 0.1), 0.15, 0.4, 150, 220],
		[-5000, 2800, 2.0e5, 1400, "熱く濃い氷の海 (水・アンモニア)", Color(0.95, 0.45, 0.2), 0.6, 0.55, 700, 1000],
		[-17000, 5400, 6.0e6, 4500, "岩の核", Color(1.0, 0.6, 0.3), 1.2, 0.5, 900, 1300],
		[-24764, 5800, 8.0e6, 10000, "海王星の中心", Color(1.0, 0.7, 0.4), 1.5, 0.4, 900, 1300]],
}

## 地面のある天体の雲: [底 m, 頂 m, 色, 量, 大きさ m]
const CLOUDS := {
	"venus": [47000.0, 68000.0, Color(0.97, 0.88, 0.62), 0.92, 14000.0],
	"titan": [18000.0, 42000.0, Color(0.93, 0.68, 0.34), 0.35, 16000.0],
}
