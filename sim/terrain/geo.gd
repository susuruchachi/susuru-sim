class_name Geo
extends RefCounted
## 緯度経度と世界の座標 (m) の変換。地図タイル (Web メルカトル, z/x/y) の番号も扱う。
## 世界の座標: 原点 = ORIGIN、+X = 東、-Z = 北、+Y = 上。
## メルカトルの座標を原点の緯度の縮尺 (cos 緯度) で縮めた平面に置く (原点から 100 km で距離の誤差 1% ほど)。

## 原点: 東京湾 (横浜・本牧沖)。船はここから出る
static var origin_lat := 35.40
static var origin_lon := 139.76

const R := 6378137.0
const WORLD := 2.0 * PI * R


## 原点の緯度での縮尺 (メルカトルの m → 世界の m)
static func k0() -> float:
	return cos(deg_to_rad(origin_lat))


static func merc_x(lon: float) -> float:
	return R * deg_to_rad(lon)


static func merc_y(lat: float) -> float:
	return R * log(tan(PI * 0.25 + deg_to_rad(lat) * 0.5))


## 緯度経度 → 世界の点 (高さ 0)
static func to_world(lat: float, lon: float) -> Vector3:
	var k := k0()
	return Vector3((merc_x(lon) - merc_x(origin_lon)) * k, 0.0, -(merc_y(lat) - merc_y(origin_lat)) * k)


## 世界の点 → (緯度, 経度)
static func to_latlon(p: Vector3) -> Vector2:
	var k := k0()
	var mx := merc_x(origin_lon) + p.x / k
	var my := merc_y(origin_lat) - p.z / k
	return Vector2(rad_to_deg(2.0 * atan(exp(my / R)) - PI * 0.5), rad_to_deg(mx / R))


## タイル 1 枚の一辺の長さ (世界の m)
static func tile_size(z: int) -> float:
	return WORLD / float(1 << z) * k0()


## タイルの北西の角 (世界の点)
static func tile_origin(z: int, x: int, y: int) -> Vector3:
	var w := WORLD / float(1 << z)
	var k := k0()
	return Vector3((-PI * R + x * w - merc_x(origin_lon)) * k, 0.0, -(PI * R - y * w - merc_y(origin_lat)) * k)


## 世界の点 (x, z) を含むタイルの番号 (小数つき)
static func tile_at(z: int, p: Vector3) -> Vector2:
	var w := WORLD / float(1 << z)
	var k := k0()
	var mx := merc_x(origin_lon) + p.x / k
	var my := merc_y(origin_lat) - p.z / k
	return Vector2((mx + PI * R) / w, (PI * R - my) / w)
