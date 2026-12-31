class_name Geo
extends RefCounted
## 緯度経度と世界の座標 (m) の変換。地図タイル (Web メルカトル, z/x/y) の番号も扱う。
## 世界の座標: 原点 = ORIGIN、+X = 東、-Z = 北、+Y = 上。
## メルカトルの座標を原点の緯度の縮尺 (cos 緯度) で縮めた平面に置く (原点から 100 km で距離の誤差 1% ほど)。
##
## 浮動原点: 描画と物理の座標は 32 bit なので、原点から離れるほど刻みが粗くなる (1 万 km 先では 1 m。船が震え、
## 横へ少しずつ動く分が丸めで消えて、向きを変えても直進した)。そこで自船が原点から REBASE_DIST 離れるたびに
## 原点を自船の所へ移す (rebase)。原点の緯度経度は 64 bit なので、どこまで行っても細かさは変わらない。
## 世界の座標を覚えているノードは geo_rebase(sh: Geo.Shift) を持ち、main がそれを全部呼んで座標を直させる。

## 原点。はじめは東京湾 (横浜・本牧沖)。船はここから出る
static var origin_lat := 35.40
static var origin_lon := 139.76

## 船を出す場所 (海図や地形の原点)。設定画面の「場所」で選び、user://settings.cfg に保存
const PLACES: Array[Dictionary] = [
	{name = "東京湾 (横浜沖)", lat = 35.40, lon = 139.76},
	{name = "大阪湾 (神戸沖)", lat = 34.60, lon = 135.30},
	{name = "ソレント海峡 (カウズ沖)", lat = 50.765, lon = -1.25},
	{name = "テムズ川河口", lat = 51.52, lon = 1.00},
	{name = "ドーバー海峡", lat = 51.05, lon = 1.45},
	{name = "ダブリン湾", lat = 53.34, lon = -6.12},
	{name = "ベルファスト湾", lat = 54.69, lon = -5.75},
	{name = "リバプール港 (マージー川)", lat = 53.405, lon = -3.005},
	{name = "サウサンプトン港", lat = 50.88, lon = -1.39},
	{name = "クライド湾 (アラン島沖)", lat = 55.62, lon = -5.00},
	{name = "ロンドン (タワーブリッジ)", lat = 51.505, lon = -0.072},
	{name = "ロッテルダム (マース川)", lat = 51.902, lon = 4.46},
	{name = "ヘルシンキ南港", lat = 60.163, lon = 24.965},
	{name = "ハンブルク港 (エルベ川)", lat = 53.5440, lon = 9.9620},
	{name = "ニューヨーク港 (ブルックリン橋の手前)", lat = 40.6990, lon = -74.0060},
	{name = "シアトル (エリオット湾)", lat = 47.6030, lon = -122.3480},
	{name = "ロングビーチ港", lat = 33.735, lon = -118.20},
	{name = "サンディエゴ湾", lat = 32.705, lon = -117.18},
	{name = "パナマ運河 (大西洋側、ガトゥン閘門の手前)", lat = 9.318, lon = -79.9192},
	{name = "パナマ運河 (太平洋側、バルボア沖)", lat = 8.915, lon = -79.543},
	{name = "網走沖 (オホーツク海、冬は流氷)", lat = 44.12, lon = 144.45},
	{name = "タイタニック号の沈んだ海", lat = 41.73, lon = -49.95},
	{name = "イルリサット沖 (グリーンランド、氷山)", lat = 69.20, lon = -51.45},
	{name = "北極海航路 (ヴィリキツキー海峡)", lat = 77.95, lon = 103.0},
	{name = "南極半島 (ジェルラシュ海峡)", lat = -64.55, lon = -62.45},
	{name = "ポーツマス港 (HMS ヴィクトリーの前)", lat = 50.8035, lon = -1.1140},
	{name = "ブリストル港 (SS グレート・ブリテンの前)", lat = 51.4497, lon = -2.6075},
]

const R := 6378137.0
const WORLD := 2.0 * PI * R


## 原点の緯度での縮尺 (メルカトルの m → 世界の m)
static func k0() -> float:
	return cos(deg_to_rad(origin_lat))


static func merc_x(lon: float) -> float:
	return R * deg_to_rad(lon)


static func merc_y(lat: float) -> float:
	return R * log(tan(PI * 0.25 + deg_to_rad(lat) * 0.5))


## 原点を移すまでの距離 [m] (この距離での座標の刻みは 0.5 mm 以下)
const REBASE_DIST := 4000.0
## 速い飛行機では、もっと離れてから移す (音速の何倍もで飛ぶと 4 km ごとでは 1 秒に何度も移すことになり、そのたびに画面が
## つかえる)。30 km 離れても 32 bit の細かさは 2 mm なので見え方は変わらない
const REBASE_MAX := 30000.0
const REBASE_SECONDS := 15.0


## 速さ v [m/s] のときの、原点を移す距離
static func rebase_dist(v: float) -> float:
	return clampf(v * REBASE_SECONDS, REBASE_DIST, REBASE_MAX)


## 原点を移した回数 (別スレッドの計算の途中で原点が移ったかを調べるのに使う)
static var epoch := 0


## 原点の移動: 前の世界の点 → 新しい世界の点。新 = (前 - c) × s (s: 緯度が変わった分の縮尺)
class Shift:
	var cx := 0.0
	var cz := 0.0
	var s := 1.0

	func copy() -> Shift:
		var o := Shift.new()
		o.cx = cx
		o.cz = cz
		o.s = s
		return o

	## このあとに b の移動もしたのと同じにする: ((p - c)·s - c')·s' = (p - (c + c'/s))·s·s'
	func then(b: Shift) -> void:
		cx += b.cx / s
		cz += b.cz / s
		s *= b.s

	func v3(p: Vector3) -> Vector3:
		return Vector3((p.x - cx) * s, p.y, (p.z - cz) * s)

	func v2(p: Vector2) -> Vector2:
		return Vector2((p.x - cx) * s, (p.y - cz) * s)

	func arr(a: PackedVector2Array) -> PackedVector2Array:
		return Transform2D(Vector2(s, 0.0), Vector2(0.0, s), Vector2(-cx * s, -cz * s)) * a

	func rect(r: Rect2) -> Rect2:
		return Rect2(v2(r.position), r.size * s)

	## 動かない物・船など (大きさはそのまま)
	func move(n: Node3D) -> void:
		n.position = v3(n.position)

	## 地図のタイルから作った網 (水平の大きさも縮尺に合わせる)
	func tile(n: Node3D) -> void:
		n.position = v3(n.position)
		n.scale *= Vector3(s, 1.0, s)

	## 粒子 (世界の座標で置いた MultiMesh)
	func particles(mm: MultiMesh, stride: int) -> void:
		var b := mm.buffer
		if b.size() != mm.instance_count * stride:
			return
		for i in range(0, b.size(), stride):
			b[i + 3] = (b[i + 3] - cx) * s
			b[i + 11] = (b[i + 11] - cz) * s
		mm.buffer = b


## 世界の点 p を新しい原点にする
static func rebase(p: Vector3) -> Shift:
	var sh := Shift.new()
	sh.cx = p.x
	sh.cz = p.z
	var k := k0()
	var mx := merc_x(origin_lon) + sh.cx / k
	var my := merc_y(origin_lat) - sh.cz / k
	origin_lat = rad_to_deg(2.0 * atan(exp(my / R)) - PI * 0.5)
	origin_lon = wrapf(rad_to_deg(mx / R), -180.0, 180.0)
	sh.s = k0() / k
	epoch += 1
	return sh


## メルカトルの x の差を、原点に近い側の一周 (±半周) に直す (日付変更線の向こうもつながる)
static func _wrap_x(dx: float) -> float:
	return wrapf(dx, -0.5 * WORLD, 0.5 * WORLD)


## 緯度経度 → 世界の点 (高さ 0)
static func to_world(lat: float, lon: float) -> Vector3:
	var k := k0()
	return Vector3(_wrap_x(merc_x(lon) - merc_x(origin_lon)) * k, 0.0, -(merc_y(lat) - merc_y(origin_lat)) * k)


## 世界の点 → (緯度, 経度)
static func to_latlon(p: Vector3) -> Vector2:
	var k := k0()
	var mx := merc_x(origin_lon) + p.x / k
	var my := merc_y(origin_lat) - p.z / k
	return Vector2(rad_to_deg(2.0 * atan(exp(my / R)) - PI * 0.5), wrapf(rad_to_deg(mx / R), -180.0, 180.0))


## タイル 1 枚の一辺の長さ (世界の m)
static func tile_size(z: int) -> float:
	return WORLD / float(1 << z) * k0()


## タイルの北西の角 (世界の点)
static func tile_origin(z: int, x: int, y: int) -> Vector3:
	var w := WORLD / float(1 << z)
	var k := k0()
	return Vector3(_wrap_x(-PI * R + x * w - merc_x(origin_lon)) * k, 0.0, -(PI * R - y * w - merc_y(origin_lat)) * k)


## 世界の点 (x, z) を含むタイルの番号 (小数つき)
static func tile_at(z: int, p: Vector3) -> Vector2:
	var w := WORLD / float(1 << z)
	var k := k0()
	var mx := merc_x(origin_lon) + p.x / k
	var my := merc_y(origin_lat) - p.z / k
	return Vector2((mx + PI * R) / w, (PI * R - my) / w)


## 保存した場所を原点にする (起動のはじめに 1 回)
static func load_place() -> int:
	var cfg := ConfigFile.new()
	var i := 0
	if cfg.load("user://settings.cfg") == OK:
		i = clampi(int(cfg.get_value("world", "place", 0)), 0, PLACES.size() - 1)
	origin_lat = PLACES[i].lat
	origin_lon = PLACES[i].lon
	# 前回閉じる直前の場所 (同じ「場所」を選んでいるときだけ) から始める
	last = {}
	var lc := ConfigFile.new()
	if lc.load(LAST_PATH) == OK and int(lc.get_value("last", "place", -1)) == i:
		var lat: float = lc.get_value("last", "lat", NAN)
		var lon: float = lc.get_value("last", "lon", NAN)
		if is_finite(lat) and is_finite(lon) and absf(lat) < 85.0:
			origin_lat = lat
			origin_lon = lon
			for k in lc.get_section_keys("last"):
				last[k] = lc.get_value("last", k)
	return i


## 前回閉じる直前の状態 (load_place が読む)。空なら「場所」の初めの位置から
static var last := {}
const LAST_PATH := "user://last_position.cfg"


## いまの位置などを覚えておく (落とされても戻れるよう、ときどき呼ぶ)
static func save_last(place: int, v: Dictionary) -> void:
	var lc := ConfigFile.new()
	lc.set_value("last", "place", place)
	for k in v:
		lc.set_value("last", k, v[k])
	lc.save(LAST_PATH)


static func clear_last() -> void:
	DirAccess.remove_absolute(LAST_PATH)
	FlightMemory.clear()


static func save_place(i: int) -> void:
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("world", "place", i)
	cfg.save("user://settings.cfg")
	clear_last()   # 場所を選び直したら、その場所の初めの位置から
