class_name Astro
extends RefCounted
## 天文の計算: 太陽・月・惑星の位置と、星の座標から世界の向きへの変換。
## 時刻はユリウス日 (世界時)。星の座標は J2000 の赤道座標 (x = 春分点、y = 赤経 6 時、z = 天の北極)。

const J2000 := 2451545.0
## 黄道の傾き [度]
const OBLIQUITY := 23.4393
## 惑星の軌道 (Standish, JPL "Keplerian elements for approximate positions"、1800〜2050 年で誤差 0.1 度ほど):
## 長半径 [AU]、離心率、傾斜角、平均黄経、近日点黄経、昇交点黄経 [度] と、それぞれの 1 世紀あたりの変化
const EARTH := [1.00000261, 0.01671123, -0.00001531, 100.46457166, 102.93768193, 0.0,
	0.00000562, -0.00004392, -0.01294668, 35999.37244981, 0.32327364, 0.0]
const PLANETS := {
	"水星": [0.38709927, 0.20563593, 7.00497902, 252.25032350, 77.45779628, 48.33076593,
		0.00000037, 0.00001906, -0.00594749, 149472.67411175, 0.16047689, -0.12534081],
	"金星": [0.72333566, 0.00677672, 3.39467605, 181.97909950, 131.60246718, 76.67984255,
		0.00000390, -0.00004107, -0.00078890, 58517.81538729, 0.00268329, -0.27769418],
	"火星": [1.52371034, 0.09339410, 1.84969142, -4.55343205, -23.94362959, 49.55953891,
		0.00001847, 0.00007882, -0.00813131, 19140.30268499, 0.44441088, -0.29257343],
	"木星": [5.20288700, 0.04838624, 1.30439695, 34.39644051, 14.72847983, 100.47390909,
		-0.00011607, -0.00013253, -0.00183714, 3034.74612775, 0.21252668, 0.20469106],
	"土星": [9.53667594, 0.05386179, 2.48599187, 49.95424423, 92.59887831, 113.66242448,
		-0.00125060, -0.00050991, 0.00193609, 1222.49362201, -0.41897216, -0.28867794],
}
## 惑星の色 (B-V 色指数) と、明るさの式の係数: 1 AU から見た等級、位相角 1 度ごとの変化
const PLANET_LOOK := {"水星": [0.97, -0.4, 0.033], "金星": [0.81, -4.4, 0.013], "火星": [1.6, -1.5, 0.016],
	"木星": [0.83, -9.4, 0.005], "土星": [1.04, -8.7, 0.02]}


## その年の day 日目 (1 = 1月1日) の、地方平均太陽時 hour 時のユリウス日
static func julian_day(year: int, day: int, hour: float, lon: float) -> float:
	var t := Time.get_unix_time_from_datetime_dict({year = year, month = 1, day = 1, hour = 0, minute = 0, second = 0})
	return t / 86400.0 + 2440587.5 + day - 1 + (hour - lon / 15.0) / 24.0


static func _rad(deg: float) -> float:
	return deg_to_rad(fposmod(deg, 360.0))


## 黄経・黄緯 [度] → 赤道座標の向き (同じ時代の春分点)
static func ecliptic(lon_deg: float, lat_deg: float) -> Vector3:
	var l := _rad(lon_deg)
	var b := deg_to_rad(lat_deg)
	return _to_equator(Vector3(cos(b) * cos(l), cos(b) * sin(l), sin(b)))


static func _to_equator(v: Vector3) -> Vector3:
	return v.rotated(Vector3(1, 0, 0), deg_to_rad(OBLIQUITY))


## 太陽の平均黄経と、見かけの黄経 [度] (その日の春分点)
static func sun_mean_longitude(jd: float) -> float:
	return 280.46646 + 36000.76983 * (jd - J2000) / 36525.0


static func sun_longitude(jd: float) -> float:
	var g := _rad(357.52911 + 35999.05029 * (jd - J2000) / 36525.0)
	return sun_mean_longitude(jd) + 1.914602 * sin(g) + 0.019993 * sin(2.0 * g) - 0.00569


## 月の黄経・黄緯 [度] (その日の春分点。Astronomical Almanac の略算式、誤差 0.3 度ほど)
static func moon_ecliptic(jd: float) -> Vector2:
	var t := (jd - J2000) / 36525.0
	return Vector2(fposmod(218.32 + 481267.881 * t + 6.29 * sin(_rad(135.0 + 477198.87 * t)) - 1.27 * sin(_rad(259.3 - 413335.36 * t))
			+ 0.66 * sin(_rad(235.7 + 890534.22 * t)) + 0.21 * sin(_rad(269.9 + 954397.74 * t))
			- 0.19 * sin(_rad(357.5 + 35999.05 * t)) - 0.11 * sin(_rad(186.5 + 966404.03 * t)), 360.0),
		5.13 * sin(_rad(93.3 + 483202.02 * t)) + 0.28 * sin(_rad(228.2 + 960400.89 * t))
			- 0.28 * sin(_rad(318.3 + 6003.15 * t)) - 0.17 * sin(_rad(217.6 - 407332.21 * t)))


## その日の春分点の赤道座標 → 世界 (+X = 東、+Y = 上、-Z = 北)。hour は地方平均太陽時
static func sky_basis(jd: float, lat_deg: float, hour: float) -> Basis:
	# 地方恒星時 = 太陽の平均赤経 + 太陽の時角
	var lst := _rad(sun_mean_longitude(jd) + 15.0 * (hour - 12.0))
	var f := deg_to_rad(lat_deg)
	var up := Vector3(cos(f) * cos(lst), cos(f) * sin(lst), sin(f))
	var east := Vector3(-sin(lst), cos(lst), 0.0)
	var south := east.cross(up)
	return Basis(east, up, south).transposed()


## J2000 の座標 → その日の春分点の座標 (歳差: 春分点が黄道に沿って 1 年に 50.29 秒角ずつ動く)
static func precession(jd: float) -> Basis:
	var e := Basis(Vector3(1, 0, 0), deg_to_rad(OBLIQUITY))
	return e * Basis(Vector3(0, 0, 1), deg_to_rad(1.39697 * (jd - J2000) / 36525.0)) * e.transposed()


## 太陽のまわりの位置 [AU] (J2000 の黄道座標)
static func _orbit(k: Array, t: float) -> Vector3:
	var a: float = k[0] + k[6] * t
	var e: float = k[1] + k[7] * t
	var inc := deg_to_rad(k[2] + k[8] * t)
	var peri: float = k[4] + k[10] * t
	var node := _rad(k[5] + k[11] * t)
	var m := _rad(k[3] + k[9] * t - peri)
	var w := _rad(peri) - node
	var ea := m + e * sin(m)
	for i in 6:
		ea -= (ea - e * sin(ea) - m) / (1.0 - e * cos(ea))
	var p := Vector3(a * (cos(ea) - e), a * sqrt(1.0 - e * e) * sin(ea), 0.0)
	return p.rotated(Vector3(0, 0, 1), w).rotated(Vector3(1, 0, 0), inc).rotated(Vector3(0, 0, 1), node)


## 惑星: [{name, dir (J2000 赤道座標), mag (等級), bv (色)}]
static func planets(jd: float) -> Array[Dictionary]:
	var t := (jd - J2000) / 36525.0
	var earth := _orbit(EARTH, t)
	var out: Array[Dictionary] = []
	for n: String in PLANETS:
		var p := _orbit(PLANETS[n], t)
		var g := p - earth
		var look: Array = PLANET_LOOK[n]
		var phase := rad_to_deg(p.angle_to(g))
		out.append({name = n, dir = _to_equator(g).normalized(), bv = look[0],
			mag = look[1] + 5.0 * log(p.length() * g.length()) / log(10.0) + look[2] * phase})
	return out


## 地磁気の極 (北) と、そこから測った緯度 [度]
const MAG_POLE := Vector2(80.7, -72.7)


static func magnetic_latitude(lat: float, lon: float) -> float:
	var p := deg_to_rad(MAG_POLE.x)
	var f := deg_to_rad(lat)
	return rad_to_deg(asin(clampf(sin(f) * sin(p) + cos(f) * cos(p) * cos(deg_to_rad(lon - MAG_POLE.y)), -1.0, 1.0)))


## 近い方の地磁気の極へ向かう水平の向き (世界)
static func magnetic_pole_dir(lat: float, lon: float) -> Vector3:
	var p := deg_to_rad(MAG_POLE.x)
	var f := deg_to_rad(lat)
	var d := deg_to_rad(MAG_POLE.y - lon)
	var v := Vector3(cos(p) * sin(d), 0.0, -(cos(f) * sin(p) - sin(f) * cos(p) * cos(d)))
	if v.length() < 1e-4:
		return Vector3(0, 0, -1)
	return v.normalized() * (1.0 if magnetic_latitude(lat, lon) >= 0.0 else -1.0)


## 地磁気の荒れ具合 (Kp 指数 0〜9)。本物の記録ではなく、日ごとに決まる作りもの (静かな日が多く、嵐はまれ)
static func kp_of_day(jd: float) -> float:
	var r := RandomNumberGenerator.new()
	r.seed = hash(int(floorf(jd)))
	return 1.0 + 8.0 * pow(r.randf(), 2.2)
