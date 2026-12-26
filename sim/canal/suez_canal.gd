class_name SuezCanal
## スエズ運河 (閘門の無い海面の高さの水路)。地図の水域 (OpenFreeMap の層 water) には運河の面が無く中心線だけなので、
## 中心線から HALF の幅を水にする: 高さタイル (LandMask.from_terrarium の canal) と道探し (LaneRouter._blocked)。
## データ sim/data/suez_canal.json (tools/make_suez_canal.py): segs = 本流・新運河・分岐の線分、main = 道に使う中心線 (北 → 南)

const DATA := "res://sim/data/suez_canal.json"
## 水路の半分の幅 [m] (水面の幅は 300 m ほど、深い所は 200 m ほど)
const HALF := 110.0
## 船の大きさの上限 (スエズマックス: 喫水 20.1 m、幅 77.5 m)
const MAX_DRAFT := 20.1
const MAX_BEAM := 77.5
const NEAR := 800000.0
## 運河のおよその範囲 (緯度経度)
const BOX := Rect2(32.2, 29.85, 0.45, 1.55)

static var _segs := PackedFloat64Array()   # lat0, lon0, lat1, lon1, ...
static var _main: Array = []               # [Vector2(lat, lon)]
static var _w_epoch := -1
static var _w_grid := {}                   # 世界の 500 m 升 → 線分 (PackedVector2Array の 2 点ずつ)


static func _load() -> void:
	if not _main.is_empty():
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if not (d is Dictionary):
		return
	for s in d.segs:
		_segs.append_array(PackedFloat64Array([s[0], s[1], s[2], s[3]]))
	for p in d.main:
		_main.append(Vector2(p[0], p[1]))


static func fits(beam: float, draft: float) -> bool:
	return beam <= MAX_BEAM and draft <= MAX_DRAFT


## 世界の点 from → to の旅が運河の近く (NEAR 以内) を通るか
static func near(from: Vector2, to: Vector2) -> bool:
	var c3 := Geo.to_world(30.6, 32.4)
	var c := Vector2(c3.x, c3.z)
	return Geometry2D.get_closest_point_to_segment(c, from, to).distance_to(c) < NEAR


## 中心線 (世界の x,z)
static func path_points() -> PackedVector2Array:
	_load()
	var out := PackedVector2Array()
	for p: Vector2 in _main:
		var w := Geo.to_world(p.x, p.y)
		out.append(Vector2(w.x, w.z))
	return out


## 世界の点 q が運河の水路の中か
static func on_channel(q: Vector2) -> bool:
	_load()
	if _w_epoch != Geo.epoch:
		_w_epoch = Geo.epoch
		_w_grid = {}
		var c := Geo.to_world(30.6, 32.4)
		if Vector2(c.x, c.z).length() > 600000.0:
			return false   # 遠い: 升を作らない (原点が近づいたら作る)
		for i in range(0, _segs.size(), 4):
			var a3 := Geo.to_world(_segs[i], _segs[i + 1])
			var b3 := Geo.to_world(_segs[i + 2], _segs[i + 3])
			var a := Vector2(a3.x, a3.z)
			var b := Vector2(b3.x, b3.z)
			var r := Rect2(a, Vector2.ZERO).expand(b).grow(HALF)
			for gx in range(floori(r.position.x / 500.0), floori(r.end.x / 500.0) + 1):
				for gy in range(floori(r.position.y / 500.0), floori(r.end.y / 500.0) + 1):
					var k := Vector2i(gx, gy)
					var s: PackedVector2Array = _w_grid.get(k, PackedVector2Array())
					s.append(a)
					s.append(b)
					_w_grid[k] = s
	var s: PackedVector2Array = _w_grid.get(Vector2i(floori(q.x / 500.0), floori(q.y / 500.0)), PackedVector2Array())
	for i in range(0, s.size(), 2):
		if Geometry2D.get_closest_point_to_segment(q, s[i], s[i + 1]).distance_squared_to(q) < HALF * HALF:
			return true
	return false


## 高さタイル z/x/y の画素ごとの運河の水 (256x256、1 = 水)。運河にかからないタイルは空
static func tile_mask(z: int, x: int, y: int) -> PackedByteArray:
	var out := PackedByteArray()
	if z < 10:
		return out
	var n := float(1 << z)
	var w := x / n * 360.0 - 180.0
	var e := (x + 1) / n * 360.0 - 180.0
	var nl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * y / n))))
	var sl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (y + 1) / n))))
	if not Rect2(w, sl, e - w, nl - sl).intersects(BOX.grow(0.01)):
		return out
	_load()
	out.resize(65536)
	var any := false
	# 画素の座標 (タイルの中の 0..256) で線分のまわりを塗る
	var px_m := 40075016.0 * cos(deg_to_rad((nl + sl) * 0.5)) / n / 256.0
	var hp := HALF / px_m
	for i in range(0, _segs.size(), 4):
		var a := _px(_segs[i], _segs[i + 1], z, x, y)
		var b := _px(_segs[i + 2], _segs[i + 3], z, x, y)
		var r := Rect2(a, Vector2.ZERO).expand(b).grow(hp + 1.0)
		if r.end.x < 0.0 or r.end.y < 0.0 or r.position.x > 256.0 or r.position.y > 256.0:
			continue
		for py in range(maxi(0, floori(r.position.y)), mini(256, ceili(r.end.y))):
			for qx in range(maxi(0, floori(r.position.x)), mini(256, ceili(r.end.x))):
				var c := Vector2(qx + 0.5, py + 0.5)
				if Geometry2D.get_closest_point_to_segment(c, a, b).distance_squared_to(c) <= hp * hp:
					out[py * 256 + qx] = 1
					any = true
	return out if any else PackedByteArray()


static func _px(lat: float, lon: float, z: int, x: int, y: int) -> Vector2:
	var n := float(1 << z)
	var fx := (lon + 180.0) / 360.0 * n
	var fy := (1.0 - asinh(tan(deg_to_rad(lat))) / PI) / 2.0 * n
	return Vector2((fx - x) * 256.0, (fy - y) * 256.0)
