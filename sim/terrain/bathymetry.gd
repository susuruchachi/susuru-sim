class_name Bathymetry
extends Node
## 海底の深さ。必要な所 (z12 のタイル = 東京湾で約 8 km 四方) だけ取ってくる。
## - ヨーロッパの海 (ブリテン島・アイルランド島など): EMODnet Bathymetry DTM 2022 (約 115 m 格子)
## - ほか (日本近海など): GMRT (コロンビア大学 Lamont。GEBCO + 船のマルチビーム測深, 東京湾で約 50 m 格子)
## どちらも決まった範囲を GeoTIFF (32 bit 浮動小数) で返す。値は標高 [m] (海は負)。

const Z := 12
const GMRT_URL := "https://www.gmrt.org/services/GridServer?minlongitude=%.6f&maxlongitude=%.6f&minlatitude=%.6f&maxlatitude=%.6f&format=geotiff&resolution=max&layer=topo"
const EMOD_URL := "https://ows.emodnet-bathymetry.eu/wcs?service=WCS&version=2.0.1&request=GetCoverage&coverageId=emodnet__mean_2022&format=image/tiff&subset=Lat(%.6f,%.6f)&subset=Long(%.6f,%.6f)"
## 港の中 (浚渫して深さを保っている航路・泊地) の最小水深 [m]。GMRT は港の中では粗い測深を
## なめらかにした値しかなく (東京港で -2〜-8 m, 実際の航路は -12〜-16 m)、大きな船が通る
## 航路で座礁してしまうため。範囲 = 緯度 lat0..lat1, 経度 lon0..lon1
const PORTS: Array[Dictionary] = [
	{name = "東京港", lat0 = 35.565, lat1 = 35.665, lon0 = 139.735, lon1 = 139.875, depth = 12.0},
	{name = "川崎港", lat0 = 35.475, lat1 = 35.545, lon0 = 139.700, lon1 = 139.810, depth = 12.0},
	{name = "横浜港", lat0 = 35.395, lat1 = 35.490, lon0 = 139.615, lon1 = 139.705, depth = 12.0},
	{name = "千葉港", lat0 = 35.540, lat1 = 35.625, lon0 = 139.975, lon1 = 140.125, depth = 12.0},
	{name = "横須賀港", lat0 = 35.270, lat1 = 35.300, lon0 = 139.640, lon1 = 139.690, depth = 10.0},
	{name = "神戸港", lat0 = 34.630, lat1 = 34.705, lon0 = 135.170, lon1 = 135.300, depth = 12.0},
	{name = "大阪港", lat0 = 34.595, lat1 = 34.680, lon0 = 135.370, lon1 = 135.450, depth = 12.0},
	{name = "ベルファスト港", lat0 = 54.600, lat1 = 54.670, lon0 = -5.940, lon1 = -5.840, depth = 10.0},
	{name = "リバプール港", lat0 = 53.380, lat1 = 53.480, lon0 = -3.080, lon1 = -2.950, depth = 12.0},
	{name = "サウサンプトン港", lat0 = 50.840, lat1 = 50.920, lon0 = -1.450, lon1 = -1.330, depth = 12.0},
]
const ATTRIBUTION := "水深: GMRT (Ryan et al. 2009) / EMODnet Bathymetry"

var fetcher: TileFetcher
## "x/y" → {state: 1 取得中 2 済 3 無し, w, h, data, lat0, lat1, lon0, lon1}
var _tiles := {}
## 届いたタイルの数 (自動航行が、道順を決めた後に水深が届いたかを見る)
var got_n := 0
var _last := {}
var _last_x := -1
var _last_y := -1


func _ready() -> void:
	fetcher = TileFetcher.new()
	fetcher.offline = DisplayServer.get_name() == "headless" or "--no-terrain" in OS.get_cmdline_user_args()
	add_child(fetcher)


## 点 p のまわり radius [m] のタイルを取り始める
func prefetch(p: Vector3, radius: float) -> void:
	var a := Geo.tile_at(Z, p - Vector3(radius, 0, radius))
	var b := Geo.tile_at(Z, p + Vector3(radius, 0, radius))
	for y in range(int(a.y), int(b.y) + 1):
		for x in range(floori(a.x), floori(b.x) + 1):
			_request(posmod(x, 1 << Z), y)


## 点 p の海底の標高 [m] (海は負)。まだ無ければ NAN (取り始める)
func elevation_at(p: Vector3) -> float:
	var t := Geo.tile_at(Z, p)
	var x := posmod(floori(t.x), 1 << Z)
	var y := int(t.y)
	# 船のまわりの点は同じタイルを続けて調べるので、直前のタイルを覚えておく (取れたタイルは捨てない)
	if x != _last_x or y != _last_y:
		var got: Dictionary = _tiles.get("%d/%d" % [x, y], {})
		if got.get("state", 0) != 2:
			if got.is_empty():
				_request(x, y)
			return NAN
		_last = got
		_last_x = x
		_last_y = y
	var r := _last
	var w: int = r.w
	var h: int = r.h
	var lat1: float = r.lat1
	var lat := rad_to_deg(2.0 * atan(exp((Geo.merc_y(Geo.origin_lat) - p.z / Geo.k0()) / Geo.R)) - PI * 0.5)
	var u: float = (t.x - floorf(t.x)) * w - 0.5
	var v: float = (lat1 - lat) / (lat1 - r.lat0) * h - 0.5
	var i := clampi(int(floor(u)), 0, w - 2)
	var j := clampi(int(floor(v)), 0, h - 2)
	var fu := clampf(u - i, 0.0, 1.0)
	var fv := clampf(v - j, 0.0, 1.0)
	var d: PackedFloat32Array = r.data
	var k := j * w + i
	var v0 := d[k]
	var v1 := d[k + 1]
	var v2 := d[k + w]
	var v3 := d[k + w + 1]
	if v0 < 0.0 and v1 < 0.0 and v2 < 0.0 and v3 < 0.0:
		return lerpf(lerpf(v0, v1, fu), lerpf(v2, v3, fu), fv)
	# 陸の格子 (>= 0) は混ぜない。岸壁のそば (陸 +15 m と海 -10 m の間) が浅瀬になって
	# 表示ではまだ余裕のある所で座礁していた。岸の当たりは地理院の陸 (縦の壁) に任せる
	var w0 := (1.0 - fu) * (1.0 - fv) if v0 < 0.0 else 0.0
	var w1 := fu * (1.0 - fv) if v1 < 0.0 else 0.0
	var w2 := (1.0 - fu) * fv if v2 < 0.0 else 0.0
	var w3 := fu * fv if v3 < 0.0 else 0.0
	var wsum := w0 + w1 + w2 + w3
	if wsum > 1e-4:
		return (v0 * w0 + v1 * w1 + v2 * w2 + v3 * w3) / wsum
	return lerpf(lerpf(v0, v1, fu), lerpf(v2, v3, fu), fv)


## z12 のタイル (x, y) の記録 (state 2 なら w, h, data …)。無ければ取り始めて {} を返す
func tile(x: int, y: int, request := true) -> Dictionary:
	var r: Dictionary = _tiles.get("%d/%d" % [x, y], {})
	if r.is_empty() and request:
		_request(x, y)
	return r


func _request(x: int, y: int) -> void:
	var key := "%d/%d" % [x, y]
	if _tiles.has(key):
		return
	var n := float(1 << Z)
	var lon0 := x / n * 360.0 - 180.0
	var lon1 := (x + 1) / n * 360.0 - 180.0
	var lat1 := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * y / n))))
	var lat0 := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (y + 1) / n))))
	_tiles[key] = {state = 1}
	var urls: Array = []
	var caches: Array = []
	# EMODnet の範囲 (ヨーロッパの海) なら先に
	if lon0 > -36.0 and lon1 < 43.0 and lat0 > 15.0 and lat1 < 90.0:
		urls.append(EMOD_URL % [lat0, lat1, lon0, lon1])
		caches.append("bathy/e/%d/%d/%d.tif" % [Z, x, y])
	urls.append(GMRT_URL % [lon0, lon1, lat0, lat1])
	caches.append("bathy/g/%d/%d/%d.tif" % [Z, x, y])
	# 開いて直すのは 1 枚に 0.1 秒ほどかかるので別スレッドで
	fetcher.fetch(urls, caches, func(body: PackedByteArray, _i: int):
		fetcher.jobs.run(_decode.bind(body, lat0, lat1, lon0, lon1), func(r: Dictionary):
			_tiles[key] = r
			got_n += 1))


## 届いた GeoTIFF → タイルの記録
static func _decode(body: PackedByteArray, lat0: float, lat1: float, lon0: float, lon1: float) -> Dictionary:
	var g := TiffFloat.read(body) if body.size() > 0 else {}
	if g.is_empty():
		return {state = 3}
	var d: PackedFloat32Array = g.data
	var w: int = g.w
	var h: int = g.h
	# GMRT は最後の行 (と列) が範囲外の値なし (NaN) で来ることがある。0 m にすると
	# タイルの境目に浅い筋ができる (海図の等深線に横線が出た) ので切り落とす
	while h > 2 and _row_nan(d, w, h - 1):
		h -= 1
	d.resize(w * h)
	if w > 2 and _col_nan(d, w, h, w - 1):
		var nd := PackedFloat32Array()
		for j in h:
			nd.append_array(d.slice(j * w, j * w + w - 1))
		d = nd
		w -= 1
	g.w = w
	g.h = h
	# 値なし (陸や範囲外) を浅い 0 m に (NaN のまま補間しない)
	for k in d.size():
		if is_nan(d[k]) or d[k] < -12000.0 or d[k] > 9000.0:
			d[k] = 0.0
	_remove_bridges(d, w, h)
	_deepen_ports(d, w, h, lat0, lat1, lon0, lon1)
	return {state = 2, w = g.w, h = g.h, data = d, lat0 = lat0, lat1 = lat1, lon0 = lon0, lon1 = lon1}


## 橋の跡を消す。GMRT の陸は衛星の地表の高さなので、海の上の橋 (レインボーブリッジなど) が
## 細い陸の帯として入っていて、そのまわりの海も浅くならされている (橋の下で座礁した)。
## 両側を海にはさまれた幅 THIN 格子以下の陸を見つけ、それと 2 格子以内を、まわりで一番深い値にする。
## 本物の防波堤などは地理院の陸 (縦の壁) で当たるので、ここで消しても困らない
const THIN := 4
const NEAR := 2
const WIN := 4

static func _remove_bridges(d: PackedFloat32Array, w: int, h: int) -> void:
	var thin := PackedByteArray()
	thin.resize(w * h)
	var any := false
	var dirs := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, -1)]
	for j in h:
		for i in w:
			if d[j * w + i] < 0.0:
				continue
			for dv in dirs:
				if _sea_within(d, w, h, i, j, dv) and _sea_within(d, w, h, i, j, -dv):
					thin[j * w + i] = 1
					any = true
					break
	if not any:
		return
	# 細い陸と、その NEAR 格子以内
	var mark := PackedByteArray()
	mark.resize(w * h)
	for j in h:
		for i in w:
			if thin[j * w + i] == 0:
				continue
			for y in range(maxi(j - NEAR, 0), mini(j + NEAR, h - 1) + 1):
				for x in range(maxi(i - NEAR, 0), mini(i + NEAR, w - 1) + 1):
					mark[y * w + x] = 1
	var out := d.duplicate()
	for j in h:
		for i in w:
			var k := j * w + i
			if mark[k] == 0:
				continue
			var mn := 0.0
			for y in range(maxi(j - WIN, 0), mini(j + WIN, h - 1) + 1):
				for x in range(maxi(i - WIN, 0), mini(i + WIN, w - 1) + 1):
					mn = minf(mn, d[y * w + x])
			if mn < -1.0 and d[k] > mn:
				out[k] = mn
	for k in d.size():
		d[k] = out[k]


## (i, j) から dv の向きに THIN 格子以内に海 (< -1 m) があるか
static func _sea_within(d: PackedFloat32Array, w: int, h: int, i: int, j: int, dv: Vector2i) -> bool:
	for s in range(1, THIN + 1):
		var x := i + dv.x * s
		var y := j + dv.y * s
		if x < 0 or y < 0 or x >= w or y >= h:
			return false
		if d[y * w + x] < -1.0:
			return true
	return false


## 港の範囲の海の格子を、港の最小水深まで深くする (陸の格子はそのまま)
static func _deepen_ports(d: PackedFloat32Array, w: int, h: int, lat0: float, lat1: float, lon0: float, lon1: float) -> void:
	for port in PORTS:
		if port.lat1 < lat0 or port.lat0 > lat1 or port.lon1 < lon0 or port.lon0 > lon1:
			continue
		var dep: float = -port.depth
		for j in h:
			var lat := lat1 - (j + 0.5) / h * (lat1 - lat0)
			if lat < port.lat0 or lat > port.lat1:
				continue
			for i in w:
				var lon := lon0 + (i + 0.5) / w * (lon1 - lon0)
				if lon < port.lon0 or lon > port.lon1:
					continue
				var k := j * w + i
				if d[k] < -1.0 and d[k] > dep:
					d[k] = dep


static func _row_nan(d: PackedFloat32Array, w: int, j: int) -> bool:
	for i in w:
		if not is_nan(d[j * w + i]):
			return false
	return true


static func _col_nan(d: PackedFloat32Array, w: int, h: int, i: int) -> bool:
	for j in h:
		if not is_nan(d[j * w + i]):
			return false
	return true
