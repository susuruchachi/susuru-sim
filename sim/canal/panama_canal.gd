class_name PanamaCanal
extends Node3D
## パナマ運河。閘門 (実物の位置・寸法) と、海より高い湖 (ガトゥン湖 26 m、ミラフローレス湖 16.5 m)。
##
## 水面の高さ: 船・波・泡・係留などはみな「水面 = 高さ 0」で作ってあるので、船を持ち上げる代わりに、
## 自船の浮いている水面をいつも y = 0 とし、まわりの世界 (地形・建物・橋など) を datum (その水面の海抜) だけ下げる。
## 閘室の水位が上がる間は datum が少しずつ増え、岸壁が沈んでいくように見える (= 船が上がる)。
## 自船のいない水面は、平らな水の板 (still_water.gdshader) を本来の高さに置く。
##
## 閘門の操作は自動: 近づくと水位を合わせて扉を開け、電気機関車 (新閘門ではタグボート) の代わりの力で船を真ん中に保って引く。
## 閘室に入ったら後ろの扉を閉め、水位を変え、前の扉を開ける。手動でも自動航行でも、閘門の手前まで来れば同じ。
## データ: sim/data/panama_canal.json と panama_pools.png (tools/make_panama_canal.py)

signal message(text: String)

const DATA := "res://sim/data/panama_canal.json"
const POOLS := "res://sim/data/panama_pools.png"
## 地図の中で、閘門の敷地 (陸として扱う)
const SITE := 255
## 航路の水深 [m] (掘割の設計水深 13.7〜15.2 m + 余裕) と、航路とみなす幅の半分 [m]
const CHANNEL_DEPTH := 16.0
const CHANNEL_HALF := 60.0
## 閘壁の天端: 高い側の水面から [m]
const COPING := 1.8
## 引き始める所 (扉から船首まで) [m]
const CAPTURE := 600.0
## 水位を変える時間 (閘室 1 つ) と扉を動かす時間 [s] (実物は約 8 分と 2 分。待ち時間を短くしてある)
static var FILL_TIME := 150.0
static var GATE_TIME := 25.0
## 閘室の前後に残す余裕 [m]
const MARGIN := 6.0

## 運河の近くにいるか (false なら、どの関数も使われない)
static var near := false
## 自船の浮いている水面の海抜 [m]
static var datum := 0.0

static var _d: Dictionary = {}
static var _pools: PackedByteArray = []
static var _pw := 0
static var _ph := 0
static var _tex: Texture2D
static var lanes: Array[Lane] = []
static var _epoch := Vector2(INF, INF)
## 航路の線分を 500 m の升ごとに分けたもの: Vector2i → [a, b, a, b, ...]
static var _seg := {}


class Lane:
	var id := ""
	var site := ""
	var ll: Array = []
	var width := 33.5
	var depth := 12.8
	var lower := 0
	var upper := 1
	var len := 0.0
	var p0 := Vector2.ZERO
	var dir := Vector2.RIGHT
	## 扉の位置 (軸に沿った距離)
	var gs: Array[float] = []
	## 閘室 k の低い水位は lv[k]、高い水位は lv[k + 1]
	var lv: Array[float] = []
	## 今の水位と、扉の開き (0 閉〜1 開)
	var level: Array[float] = []
	var gate: Array[float] = []
	var want_level: Array[float] = []
	var want_gate: Array[bool] = []
	var node: Node3D
	var water: Array[MeshInstance3D] = []
	var leaves: Array = []
	var mules: Array[Node3D] = []

	func st(p: Vector2) -> Vector2:
		var d := p - p0
		return Vector2(d.dot(dir), d.dot(Vector2(-dir.y, dir.x)))

	func hw() -> float:
		return width * 0.5

	func n() -> int:
		return gs.size() - 1

	func chamber(s: float) -> int:
		if s < 0.0 or s > len:
			return -1
		for k in n():
			if s <= gs[k + 1]:
				return k
		return n() - 1

	func min_chamber() -> float:
		var m := INF
		for k in n():
			m = minf(m, gs[k + 1] - gs[k])
		return m

	## この船が入れるか
	func fits(l: float, b: float, t: float) -> bool:
		return b <= width - 0.9 and t <= depth - 0.6 and l <= min_chamber() - 2.0 * MARGIN - 6.0

	func side_level(j: int) -> Vector2:
		## 扉 j の低い側・高い側の水位
		return Vector2(lv[0] if j == 0 else level[j - 1], lv[n()] if j == n() else level[j])


# ---------------------------------------------------------------- データ (static)

static func _load() -> void:
	if not _d.is_empty():
		return
	var j = load(DATA)
	_d = j.data
	_tex = load(POOLS)
	var img := _tex.get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_L8)
	_pw = img.get_width()
	_ph = img.get_height()
	_pools = img.get_data()
	for k in _d.lanes:
		var e: Dictionary = _d.lanes[k]
		var l := Lane.new()
		l.id = k
		l.site = e.site
		l.ll = e.gates
		l.width = e.width
		l.depth = e.depth
		l.lower = int(e.lower)
		l.upper = int(e.upper)
		var lo: float = _d.levels[l.lower]
		var hi: float = _d.levels[l.upper]
		for i in l.ll.size():
			l.lv.append(lerpf(lo, hi, float(i) / (l.ll.size() - 1)))
			l.gate.append(0.0)
			l.want_gate.append(false)
		for i in l.ll.size() - 1:
			l.level.append(l.lv[i])
			l.want_level.append(l.lv[i])
		lanes.append(l)
	_epoch = Vector2(INF, INF)


static func _w2(ll: Array) -> Vector2:
	var p := Geo.to_world(ll[0], ll[1])
	return Vector2(p.x, p.z)


## 緯度経度のデータを今の原点の世界座標に直す (原点が動いたときだけ)
static func sync() -> bool:
	_load()
	var o := Vector2(Geo.origin_lat, Geo.origin_lon)
	if o == _epoch:
		return false
	_epoch = o
	for l in lanes:
		l.p0 = _w2(l.ll[0])
		var e := _w2(l.ll[-1])
		l.dir = (e - l.p0).normalized()
		l.len = l.p0.distance_to(e)
		l.gs.clear()
		for g in l.ll:
			l.gs.append((_w2(g) - l.p0).dot(l.dir))
	_seg = {}
	for k in _d.paths:
		var a: Array = _d.paths[k]
		for i in a.size() - 1:
			# 運河の外 (大西洋・太平洋の沖) は航路の扱いをしない
			if a[i][0] > 9.42 or a[i][0] < 8.86:
				continue
			_add_seg(_w2(a[i]), _w2(a[i + 1]))
	return true


static func _add_seg(a: Vector2, b: Vector2) -> void:
	var r := Rect2(a, Vector2.ZERO).expand(b).grow(CHANNEL_HALF)
	for x in range(floori(r.position.x / 500.0), floori(r.end.x / 500.0) + 1):
		for y in range(floori(r.position.y / 500.0), floori(r.end.y / 500.0) + 1):
			var c := Vector2(x + 0.5, y + 0.5) * 500.0
			if Geometry2D.get_closest_point_to_segment(c, a, b).distance_to(c) > 360.0 + CHANNEL_HALF:
				continue
			if not _seg.has(Vector2i(x, y)):
				_seg[Vector2i(x, y)] = PackedVector2Array()
			_seg[Vector2i(x, y)].append(a)
			_seg[Vector2i(x, y)].append(b)


## 運河の航路の上か (閘室の中も)
static func on_channel(q: Vector2) -> bool:
	var s: PackedVector2Array = _seg.get(Vector2i(floori(q.x / 500.0), floori(q.y / 500.0)), PackedVector2Array())
	for i in range(0, s.size(), 2):
		if Geometry2D.get_closest_point_to_segment(q, s[i], s[i + 1]).distance_squared_to(q) < CHANNEL_HALF * CHANNEL_HALF:
			var l := site_lane(q)
			if l != null:
				var st := l.st(q)
				return absf(st.y) <= l.hw() or st.x < 0.0 or st.x > l.len
			return true
	return false


## 点 q が閘門の敷地 (閘室と壁) なら、一番近いレーン
static func site_lane(q: Vector2, end := 3.0) -> Lane:
	var best: Lane = null
	var bt := 90.0
	for l in lanes:
		if q.distance_squared_to(l.p0) > 4.0e6:
			continue
		var st := l.st(q)
		if st.x > -end and st.x < l.len + end and absf(st.y) - l.hw() < bt:
			bt = absf(st.y) - l.hw()
			best = l
	# 2 レーンの扉は前後に数十 m ずれている: となりのレーンの扉の外の水路は敷地ではない
	if best != null and bt > 8.0:
		for l in lanes:
			if l != best and l.site == best.site:
				var st := l.st(q)
				if absf(st.y) < l.hw() + 4.0 and (st.x < 0.0 or st.x > l.len):
					return null
	return best


## 運河の水深 [m]。運河の航路でも閘室でもなければ NAN
static func depth_at(p: Vector3) -> float:
	var q := Vector2(p.x, p.z)
	var l := site_lane(q)
	if l != null:
		return l.depth if absf(l.st(q).y) <= l.hw() else NAN
	return CHANNEL_DEPTH if on_channel(q) else NAN


## 点 p の水面の番号 (地図のまま。0 海、1・2 湖、255 閘門の敷地)
static func pool_at(p: Vector3) -> int:
	var t := Geo.tile_at(int(_d.z), p)
	var x := floori((t.x - float(_d.x0)) * 256.0)
	var y := floori((t.y - float(_d.y0)) * 256.0)
	if x < 0 or y < 0 or x >= _pw or y >= _ph:
		return 0
	return _pools[y * _pw + x]


## 高さタイル z/x/y の画素ごとの水面の番号 (256x256)。運河にかからないタイルは空
static func tile_pools(z: int, x: int, y: int) -> PackedByteArray:
	var out := PackedByteArray()
	var k := pow(2.0, z - 12)
	# およその範囲で先に調べる (データを読むのは運河の近くのタイルだけ)
	if z < 10 or (x + 1) / k < 1136 or x / k > 1145 or (y + 1) / k < 1939 or y / k > 1947:
		return out
	_load()
	out.resize(65536)
	var any := false
	for j in 256:
		var py := floori(((y + (j + 0.5) / 256.0) / k - float(_d.y0)) * 256.0)
		if py < 0 or py >= _ph:
			continue
		for i in 256:
			var px := floori(((x + (i + 0.5) / 256.0) / k - float(_d.x0)) * 256.0)
			if px >= 0 and px < _pw:
				var v := _pools[py * _pw + px]
				if v != 0:
					out[j * 256 + i] = v
					any = true
	return out if any else PackedByteArray()


static func pool_level(id: int) -> float:
	return _d.levels[id] if id >= 0 and id < 3 else 0.0


## 高さの画像 (地理院の形式) に閘門の敷地を作る: 壁の天端の高さに平らにし、扉の外の水路を水にする
static func stamp_sites(img: Image, z: int, x: int, y: int) -> void:
	if z < 12:
		return
	_load()
	# 先に敷地を平らにし、その後で扉の外の水路を水にする (となりのレーンの敷地が水路にかからないように)
	for water in [false, true]:
		for l in lanes:
			_stamp_lane(img, z, x, y, l, water)


static func _stamp_lane(img: Image, z: int, x: int, y: int, l: Lane, water: bool) -> void:
	var g: Array[Vector2] = []
	for ll in l.ll:
		g.append((_tile_ll(z, ll) - Vector2(x, y)) * 256.0)
	var mpp := Geo.WORLD / float(1 << z) / 256.0 * cos(deg_to_rad(l.ll[0][0]))
	var d := (g[-1] - g[0]).normalized()
	var length := g[0].distance_to(g[-1]) * mpp
	var gs: Array[float] = []
	for q in g:
		gs.append((q - g[0]).dot(d) * mpp)
	var hw := l.hw()
	# となりのレーンの軸までの距離 (符号つき)。2 本の水路の間も水にする (中央の桟橋は別に描く)
	var mid := 0.0
	var sib := Vector2.ZERO     # となりの閘室のある範囲 (l の軸に沿った距離)
	for o in lanes:
		if o != l and o.site == l.site:
			sib.x = ((_tile_ll(z, o.ll[0]) - Vector2(x, y)) * 256.0 - g[0]).dot(d) * mpp
			sib.y = ((_tile_ll(z, o.ll[-1]) - Vector2(x, y)) * 256.0 - g[0]).dot(d) * mpp
			mid = ((_tile_ll(z, o.ll[0]) - Vector2(x, y)) * 256.0 - g[0]).dot(Vector2(-d.y, d.x)) * mpp
	const FLAT := 45.0
	const BLEND := 60.0
	var r := (hw + FLAT + BLEND) / mpp + 2.0
	var box := Rect2(g[0], Vector2.ZERO).expand(g[-1]).grow(r + 340.0 / mpp)
	var b := box.intersection(Rect2(0, 0, 256, 256))
	if b.size.x <= 0.0 or b.size.y <= 0.0:
		return
	for py in range(int(b.position.y), ceili(b.end.y)):
		for px in range(int(b.position.x), ceili(b.end.x)):
			var v := Vector2(px + 0.5, py + 0.5) - g[0]
			var s := v.dot(d) * mpp
			var tt := v.dot(Vector2(-d.y, d.x)) * mpp
			var t := absf(tt)
			var c := img.get_pixel(px, py)
			var cm := c.r8 * 65536 + c.g8 * 256 + c.b8
			if s < 0.0 or s > length:
				if water and (t < hw + 4.0 or (tt * mid > 0.0 and t < absf(mid) and (s < sib.x or s > sib.y))) \
						and s > -340.0 and s < length + 340.0:
					_put(img, px, py, LandMask.NA + roundi(pool_level(l.lower if s < 0.0 else l.upper) * 100.0))
				continue
			if water or t > hw + FLAT + BLEND:
				continue
			var k := 0
			while k < l.n() - 1 and s > gs[k + 1]:
				k += 1
			var top := l.lv[k + 1] + COPING - 0.8
			var h := top
			if t > hw + FLAT:
				# となりのレーンが平らにした所は触らない
				var old := cm * 0.01 if cm < LandMask.NA else top
				h = lerpf(top, old, (t - hw - FLAT) / BLEND)
			_put(img, px, py, roundi(maxf(h, 0.1) * 100.0))


static func _put(img: Image, x: int, y: int, v: int) -> void:
	img.set_pixel(x, y, Color8((v >> 16) & 255, (v >> 8) & 255, v & 255))


static func _tile_ll(z: int, ll: Array) -> Vector2:
	var w := Geo.WORLD / float(1 << z)
	return Vector2((Geo.merc_x(ll[1]) + PI * Geo.R) / w, (PI * Geo.R - Geo.merc_y(ll[0])) / w)


## 船体の点 p の、閘門の壁・扉・底への当たり。敷地の外なら null、当たっていなければ []、当たりは [向き, めり込み]
static func contact(p: Vector3, com: Vector3) -> Variant:
	var q := Vector2(p.x, p.z)
	var l := site_lane(q, 30.0)
	if l == null:
		return null
	var st := l.st(q)
	var ax := Vector3(l.dir.x, 0.0, l.dir.y)
	var side := Vector3(-l.dir.y, 0.0, l.dir.x)
	if st.x < 0.0 or st.x > l.len:
		# 扉のすぐ外: 閉じた扉だけ
		if absf(st.y) > l.hw() + 6.0:
			return null
	else:
		var over := absf(st.y) - l.hw()
		if over > 0.0 and p.y < l.lv[l.chamber(st.x) + 1] + COPING - datum:
			return [-side * signf(st.y), minf(over, 3.0)]
	var sc := l.st(Vector2(com.x, com.z)).x
	for j in l.gs.size():
		if l.gate[j] < 0.8 and (st.x - l.gs[j]) * (sc - l.gs[j]) < 0.0:
			return [ax * signf(sc - l.gs[j]), minf(absf(st.x - l.gs[j]), 3.0)]
	if p.y < -l.depth:
		return [Vector3.UP, minf(-l.depth - p.y, 3.0)]
	return []


## この船が通れる航路の名前 (LaneRouter に渡す道)。通れなければ空
static func paths_for(l: float, b: float, t: float) -> Array:
	_load()
	var ok := func(id: String) -> bool:
		for x in lanes:
			if x.id == id:
				return b <= x.width - 0.9 and t <= x.depth - 0.6 and l <= _min_len(x) - 2.0 * MARGIN - 6.0
		return false
	if ok.call("gatun_e") and ok.call("mira_e") and ok.call("pm_e"):
		return [["old_s", true], ["old_n", true]]
	if ok.call("agua") and ok.call("cocoli"):
		return [["new", false]]
	return []


static func _min_len(l: Lane) -> float:
	var m := INF
	for i in l.ll.size() - 1:
		var a: Array = l.ll[i]
		var b: Array = l.ll[i + 1]
		m = minf(m, Vector2((a[0] - b[0]) * 110574.0, (a[1] - b[1]) * 111320.0 * cos(deg_to_rad(a[0]))).length())
	return m


## 四角 r (世界の x, z) のまわり 2 km にある航路の線分 [a, b, a, b, ...] (r の角からの位置) と、閘門の敷地 [Transform2D, 大きさの四角]。
## 橋 (Bridges) が、航路の上は船の通れる高さにし、閘門の上の橋 (船が通るときは開く) を描かないために使う
static func bridge_info(r: Rect2) -> Dictionary:
	var seg := PackedVector2Array()
	var lv := PackedFloat32Array()
	var sites: Array = []
	if not near:
		return {"seg": seg, "level": lv, "sites": sites}
	var g := r.grow(2000.0)
	for k in _d.paths:
		var a: Array = _d.paths[k]
		for i in a.size() - 1:
			var p := _w2(a[i])
			var q := _w2(a[i + 1])
			if g.has_point(p) or g.has_point(q):
				seg.append(p - r.position)
				seg.append(q - r.position)
				var m := (p + q) * 0.5
				var id := pool_at(Vector3(m.x, 0.0, m.y))
				lv.append(pool_level(id))
	for l in lanes:
		if g.has_point(l.p0):
			sites.append([l.p0 - r.position, l.dir, l.len, l.hw() + 25.0])
	return {"seg": seg, "level": lv, "sites": sites}


static func path_points(id: String) -> PackedVector2Array:
	_load()
	var out := PackedVector2Array()
	for p in _d.paths[id]:
		out.append(_w2(p))
	return out


## 運河を通る道か (a → b の線が運河の両側をまたぐ)
static func crosses(a: Vector2, b: Vector2) -> bool:
	var m := _w2([9.12, -79.72])
	return a.distance_to(b) > 20000.0 and Geometry2D.get_closest_point_to_segment(m, a, b).distance_to(m) < 60000.0


# ---------------------------------------------------------------- 動かす

var ocean: Ocean
var get_ship: Callable
## datum だけ下げる、海抜で置いた物 (地形・建物など)
var roots: Array[Node3D] = []
var traffic: Traffic
## 引いている船のレーン (null = なし) と、向き (+1 = 高い方へ)
var cap: Lane
var dirn := 1
var status := ""
## 自船のいる水面 (0〜2)。閘室の中では -1
var pool := 0

var _ll := Vector2(INF, INF)
var _planes: Array[MeshInstance3D] = []
var _calm := Vector2.ONE
var _warned := false
var _slow := false
var _built := false
var _last_msg := ""


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _exit_tree() -> void:
	near = false
	datum = 0.0


static func _is_near() -> bool:
	return absf(Geo.origin_lat - 9.15) < 0.9 and absf(wrapf(Geo.origin_lon + 79.75, -180.0, 180.0)) < 0.9


func _physics_process(dt: float) -> void:
	var s: Ship = get_ship.call() if get_ship.is_valid() else null
	if s == null:
		if near:
			_leave()
		return
	if not _is_near():
		if near:
			_leave()
		return
	if not near:
		near = true
		_ll = Vector2(INF, INF)
		_epoch = Vector2(INF, INF)
	if sync() or not _built:
		_place()
	step(s, dt)


## 運河から離れた: 全部もとに戻す
func _leave() -> void:
	near = false
	cap = null
	pool = 0
	_set_datum(0.0)
	visible = false
	RenderingServer.global_shader_parameter_set("canal_k", Vector4.ZERO)
	if ocean:
		ocean.set_calm(Vector2.ONE)
	if traffic:
		traffic.paused = false


func step(s: Ship, dt: float) -> void:
	var p3 := s.global_position
	var p := Vector2(p3.x, p3.z)
	var ll := Geo.to_latlon(p3)
	# 海図などで離れた所へ移った: その場所の水面にする
	if ll.distance_to(_ll) > 0.003:
		cap = null
		_warned = false
		_init_pool(p3, p)
	_ll = ll
	_lock_master(s, p, dt)
	for l in lanes:
		_move_lane(l, s, dt)
	_update_datum(p)
	if ocean:
		var want := Vector2(0.03, 0.0) if pool < 0 else (Vector2(0.7, 0.0) if pool > 0 else Vector2.ONE)
		_calm = _calm.move_toward(want, dt / 15.0)
		ocean.set_calm(_calm)
	if traffic:
		traffic.paused = pool != 0 or cap != null
	_push(p)


func _init_pool(p3: Vector3, p: Vector2) -> void:
	var l := site_lane(p)
	if l != null and absf(l.st(p).y) < l.hw() + 5.0:
		pool = -1
		return
	pool = 0
	var id := pool_at(p3)
	if id == SITE:
		# 扉のすぐ外 (地図の升が粗い)
		var best := INF
		for x in lanes:
			var st := x.st(p)
			var e := minf(absf(st.x), absf(st.x - x.len)) + absf(st.y)
			if e < best:
				best = e
				id = x.lower if absf(st.x) < absf(st.x - x.len) else x.upper
	pool = id


## 自船がレーンの中にいればその閘室の水位、外なら水面の高さを datum にする
func _update_datum(p: Vector2) -> void:
	for l in lanes:
		if p.distance_squared_to(l.p0) > 4.0e6:
			continue
		var st := l.st(p)
		var k := l.chamber(st.x)
		if k >= 0 and absf(st.y) < l.hw() + 8.0:
			_set_datum(l.level[k])
			pool = -1
			return
		if pool < 0 and absf(st.y) < l.hw() + 8.0:
			pool = l.lower if st.x < 0.0 else l.upper
	_set_datum(pool_level(maxi(pool, 0)))


func _set_datum(v: float) -> void:
	if v == datum and position.y == -v:
		return
	datum = v
	position.y = -v
	for r in roots:
		if is_instance_valid(r):
			r.position.y = -v


## このレーンの扉と水位を動かす。水位は両側の扉が閉まっているときだけ、扉は両側の水位がそろっているときだけ動く
func _move_lane(l: Lane, s: Ship, dt: float) -> void:
	var st := l.st(Vector2(s.global_position.x, s.global_position.z))
	var a := st.x - s.hull_length * 0.5 - 2.0
	var b := st.x + s.hull_length * 0.5 + 2.0
	var here := absf(st.y) < l.hw() + 10.0
	for j in l.gate.size():
		if l.want_gate[j]:
			var v := l.side_level(j)
			if absf(v.x - v.y) < 0.02:
				l.gate[j] = minf(l.gate[j] + dt / GATE_TIME, 1.0)
		elif not (here and a < l.gs[j] and b > l.gs[j]):
			l.gate[j] = maxf(l.gate[j] - dt / GATE_TIME, 0.0)
	for k in l.n():
		if l.gate[k] > 0.0 or l.gate[k + 1] > 0.0:
			continue
		var d := l.want_level[k] - l.level[k]
		if absf(d) < 0.004:
			l.level[k] = l.want_level[k]
			continue
		var full := absf(l.lv[k + 1] - l.lv[k])
		var r := minf(full / FILL_TIME * 1.25, absf(d) * 0.08 + 0.004)
		l.level[k] = move_toward(l.level[k], l.want_level[k], r * dt)


## 船の長さの方向の座標 q (進む向きが正、入口の扉が 0) で見た、扉・閘室の番号
func _gate(l: Lane, i: int) -> int:
	return i if dirn > 0 else l.n() - i


func _cham(l: Lane, i: int) -> int:
	return i if dirn > 0 else l.n() - 1 - i


func _gq(l: Lane, i: int) -> float:
	return l.gs[i] if dirn > 0 else l.len - l.gs[l.n() - i]


func _say(t: String) -> void:
	status = t
	if t != _last_msg:
		_last_msg = t
		message.emit(t)


## 閘門の操作と、船を引く力
func _lock_master(s: Ship, p: Vector2, dt: float) -> void:
	var L := s.hull_length
	var f3 := -s.global_transform.basis.z
	var fwd := Vector2(f3.x, f3.z).normalized()
	if cap == null:
		_try_capture(s, p, fwd)
		if cap == null:
			for l in lanes:
				for j in l.gate.size():
					l.want_gate[j] = false
			return
	var l := cap
	var st := l.st(p)
	var q := st.x if dirn > 0 else l.len - st.x
	var bow := q + L * 0.5
	var stern := q - L * 0.5
	var n := l.n()
	# 離れる: 出口を抜けた、または入る前に後進・大きくそれた
	if stern > l.len + 30.0:
		_say("%sを出ました" % l.site)
		cap = null
		return
	if bow < 0.0 and (s.throttle_cmd < -0.02 or absf(st.y) > 150.0 or absf(fwd.dot(l.dir)) < 0.6):
		_say("%sに入るのをやめました" % l.site)
		cap = null
		return
	# 船の入っている閘室 (全体が扉の間に入っているもの)
	var inside := -1
	for i in n:
		if stern > _gq(l, i) and bow < _gq(l, i + 1):
			inside = i
	for j in l.want_gate.size():
		l.want_gate[j] = false
	# まだ入っていない閘室は、入るときの水位にしておく
	for i in n:
		if _gq(l, i) > bow - 5.0:
			var c := _cham(l, i)
			l.want_level[c] = l.lv[c] if dirn > 0 else l.lv[c + 1]
	var limit := INF
	if inside >= 0:
		var c := _cham(l, inside)
		var g_in := _gate(l, inside)
		var g_out := _gate(l, inside + 1)
		var goal := l.lv[c + 1] if dirn > 0 else l.lv[c]
		var stop := _gq(l, inside + 1) - L * 0.5 - MARGIN
		limit = stop
		var still := absf(stop - q) < 2.0 and absf(s.linear_velocity.dot(Vector3(l.dir.x, 0, l.dir.y))) < 0.12
		var filled := absf(l.level[c] - goal) < 0.004
		if filled and l.gate[g_in] <= 0.0:
			l.want_gate[g_out] = true
			_say("%s: 水位がそろいました。前の扉を開けています" % l.site if l.gate[g_out] < 1.0 else "%s: 次へ進みます" % l.site)
		elif still or l.gate[g_in] <= 0.0:
			if l.gate[g_in] <= 0.0 and (l.want_level[c] == goal or absf(s.linear_velocity.dot(Vector3(l.dir.x, 0, l.dir.y))) < 0.4):
				l.want_level[c] = goal
				status = "%s: 水位を%sています (海抜 %.1f m → %.1f m)" % [l.site, "上げ" if dirn > 0 else "下げ", l.level[c], goal]
				if not _last_msg.begins_with("水位%d" % c):
					message.emit(status)
					_last_msg = "水位%d" % c
			else:
				_say("%s: 後ろの扉を閉めて止まります" % l.site)
		else:
			# 扉のそばで船尾が残っている間は開けたまま
			l.want_gate[g_in] = stern < _gq(l, inside) + 2.0
			_say("%s: 閘室の中で止まります" % l.site)
		if l.gate[g_out] >= 1.0:
			limit = INF
	else:
		# 扉をまたいでいる (進んでいる途中) か、入口の手前
		for i in n + 1:
			var g := _gate(l, i)
			if stern < _gq(l, i) and bow > _gq(l, i) - (CAPTURE + 200.0 if i == 0 else 0.0):
				l.want_gate[g] = true
		if bow < 0.0:
			_say("%s: 扉が開くのを待っています" % l.site if l.gate[_gate(l, 0)] < 1.0 else "%s: 機関車が引いて入ります" % l.site if l.width < 40.0 else "%s: タグボートが引いて入ります" % l.site)
	# 前の扉まで: 開いていれば次の扉まで進める
	for i in n + 1:
		if _gq(l, i) > bow - 1.0:
			if l.gate[_gate(l, i)] < 1.0:
				limit = minf(limit, _gq(l, i) - L * 0.5 - (30.0 if i == 0 else MARGIN))
				break
			if i < n:
				limit = minf(limit, _gq(l, i + 1) - L * 0.5 - MARGIN)
			break
	_tow(s, l, st, q, limit, fwd, dt)


func _try_capture(s: Ship, p: Vector2, fwd: Vector2) -> void:
	if s.throttle_cmd < -0.02 or s.mooring.moored:
		return
	var best: Lane = null
	var bt := 100.0
	var L := s.hull_length
	for l in lanes:
		if p.distance_squared_to(l.p0) > 9.0e6:
			continue
		var c := fwd.dot(l.dir)
		if absf(c) < 0.8:
			continue
		var st := l.st(p)
		var d := 1 if c > 0.0 else -1
		var q := st.x if d > 0 else l.len - st.x
		if q > l.len or q + L * 0.5 < -CAPTURE or absf(st.y) > bt:
			continue
		# 入口の外にいるときは、その側の水面に浮いていること
		if q < 0.0 and pool != (l.lower if d > 0 else l.upper):
			continue
		bt = absf(st.y)
		best = l
		dirn = d
	if best == null:
		return
	if not best.fits(L, s.hull_beam, s.hull_depth + s.design_waterline):
		if not _warned:
			_warned = true
			message.emit("%sはこの船には小さすぎます (閘室 %.0f × %.1f m、深さ %.1f m)" % [best.site, best.min_chamber(), best.width, best.depth])
		return
	cap = best
	_say("%sに近づきました" % best.site)


## 船を真ん中に保ち、limit (船の中心の q) で止まるように引く
func _tow(s: Ship, l: Lane, st: Vector2, q: float, limit: float, fwd: Vector2, _dt: float) -> void:
	var ax := l.dir * dirn
	var sd := Vector2(-l.dir.y, l.dir.x)
	var v := Vector2(s.linear_velocity.x, s.linear_velocity.z)
	var out := maxf(-(q + s.hull_length * 0.5), 0.0)
	var vmax := lerpf(2.0, 3.5, clampf(out / 400.0, 0.0, 1.0))
	var vd := clampf((limit - q) * 0.04, -0.5, vmax) if is_finite(limit) else vmax
	var a := clampf((vd - v.dot(ax)) * 0.8, -0.15, 0.15)
	# 入口の遠くではゆるく、閘室の中ではしっかり
	var k := lerpf(0.05, 0.008, clampf(out / 300.0, 0.0, 1.0))
	var at := clampf(-k * st.y - 1.6 * sqrt(k) * v.dot(sd), -0.12, 0.12)
	var f := (ax * a + sd * at) * s.mass
	s.apply_central_force(Vector3(f.x, 0.0, f.y))
	var err := fwd.angle_to(ax)            # 正 = 右回り (x, z の平面で x → z)
	var wr := -s.angular_velocity.y
	# 小さな船は水から受ける回す力が (慣性に比べて) 大きいので、その分しっかり向きを保つ
	var small := clampf(100.0 / s.hull_length, 1.0, 10.0)
	var kr := k * 1.5 * small
	var aa := clampf(kr * err - 1.6 * sqrt(kr) * wr, -0.02 * small, 0.02 * small)
	s.apply_torque(Vector3(0.0, -aa * s.inertia.y, 0.0))
	s.sleeping = false


## 閘門の手前 (約 2 km) の狭い水路では、低速で舵の効かない大きな船をタグボートが針路 brg [度] へ押して回す
func assist(s: Ship, brg: float) -> void:
	if not near or cap != null or s.hull_length < 60.0:
		return
	var p := Vector2(s.global_position.x, s.global_position.z)
	# 狭い掘割では、とても大きな船には実物でもタグボートが付き添う
	var cut := pool == 1 and s.hull_length > 200.0 and not _open_lake()
	for l in lanes:
		var st := l.st(p)
		if not cut and (minf(absf(st.x), absf(st.x - l.len)) > 2200.0 or absf(st.y) > 500.0):
			continue
		var f3 := -s.global_transform.basis.z
		var err := Vector2(f3.x, f3.z).angle_to(Vector2(sin(deg_to_rad(brg)), -cos(deg_to_rad(brg))))
		var aa := clampf(0.0006 * err + 0.04 * s.angular_velocity.y, -0.0004, 0.0004)
		s.apply_torque(Vector3(0.0, -aa * s.inertia.y, 0.0))
		return


## ガトゥン湖の広い所か (掘割や閘門の近くでない)
static func _open_lake() -> bool:
	return Geo.origin_lat > 9.125 and Geo.origin_lat < 9.25


## 自動航行の速さの上限 (テレグラフの段)。閘門の手前は微速、運河の中は半速
func speed_cap(s: Ship) -> int:
	if not near:
		return 9
	var p := Vector2(s.global_position.x, s.global_position.z)
	var f3 := -s.global_transform.basis.z
	var fwd := Vector2(f3.x, f3.z)
	var c := 9
	# 湖の広い所は制限なし、掘割と海側の水路は半速
	if (pool > 0 and not _open_lake()) or (pool == 0 and on_channel(p)):
		# 掘割の制限速力 (約 10 ノット) を超えたら微速に落とす
		var kn := s.speed_knots()
		var top := 8.5 if s.hull_length > 250.0 else 10.0
		_slow = kn > top or (_slow and kn > top - 2.0)
		c = 1 if _slow else 2
	for l in lanes:
		var st := l.st(p)
		var up := fwd.dot(l.dir) > 0.0
		var e := -st.x if up else st.x - l.len
		if e > 0.0 and e < maxf(1500.0, s.hull_length * 5.0) + CAPTURE and absf(st.y) < 250.0 and pool == (l.lower if up else l.upper):
			c = 1
	return c


# ---------------------------------------------------------------- 描く

func geo_rebase(_sh: Geo.Shift) -> void:
	if near and sync():
		_place()
		_push(Vector2.ZERO)


## 近い閘門の 2 レーンと、水面の地図を海・地形のシェーダーへ渡す
func _push(p: Vector2) -> void:
	var by: Array[Lane] = lanes.duplicate()
	var dist := func(l: Lane) -> float:
		return absf(l.st(p).x - l.len * 0.5) + absf(l.st(p).y)
	by.sort_custom(func(a, b): return dist.call(a) < dist.call(b))
	var pair: Array[Lane] = [by[0]]
	for l in by.slice(1):
		if l.site == by[0].site:
			pair.append(l)
			break
	var RS := RenderingServer
	RS.global_shader_parameter_set("canal_k", Vector4(1.0, pool, datum, 0.0))
	RS.global_shader_parameter_set("canal_l", Vector4(by[0].lower, by[0].upper, 0.0, 0.0))
	for i in 2:
		var a := Vector4.ZERO
		var b := Vector4.ZERO
		if i < pair.size():
			var l := pair[i]
			var kr := own_range(l, p)
			a = Vector4(l.p0.x, l.p0.y, l.dir.x, l.dir.y)
			b = Vector4(l.len, l.hw(), kr.x, kr.y)
		RS.global_shader_parameter_set("canal_a%d" % i, a)
		RS.global_shader_parameter_set("canal_b%d" % i, b)
	for l in lanes:
		var kr := own_range(l, p)
		var show := l in pair
		l.node.visible = p.distance_squared_to(l.p0) < 6.4e7
		for k in l.n():
			var m := (l.gs[k] + l.gs[k + 1]) * 0.5
			l.water[k].visible = show and not (m > kr.x and m < kr.y)
			l.water[k].position.y = l.level[k]
		_pose_gates(l)
		_pose_mules(l, p)
	for i in _planes.size():
		_planes[i].visible = i != pool
		_planes[i].position = Vector3(roundf(p.x / 500.0) * 500.0, pool_level(i), roundf(p.y / 500.0) * 500.0)


## レーン l の中で、自船の浮いている水面とつながっている範囲 [m] (無ければ空の範囲)。扉が少しでも開いていればつながっている
func own_range(l: Lane, p: Vector2) -> Vector2:
	var st := l.st(p)
	var k := l.chamber(st.x)
	var lo := 0
	var hi := 0     # 閘室 lo .. hi - 1
	if k >= 0 and absf(st.y) < l.hw() + 8.0:
		lo = k
		hi = k + 1
	elif pool == l.lower and pool >= 0:
		pass
	elif pool == l.upper:
		lo = l.n()
		hi = l.n()
	else:
		return Vector2(1.0, -1.0)
	while lo > 0 and l.gate[lo] > 0.0:
		lo -= 1
	while hi < l.n() and l.gate[hi] > 0.0:
		hi += 1
	if lo == hi:
		return Vector2(1.0, -1.0)
	return Vector2(l.gs[lo] - 0.01, l.gs[hi] + 0.01)


func _place() -> void:
	visible = true
	if not _built:
		_built = true
		for l in lanes:
			_build_lane(l)
		var sh := load("res://sim/canal/still_water.gdshader")
		for i in 3:
			var mi := MeshInstance3D.new()
			var pm := PlaneMesh.new()
			pm.size = Vector2(1.6e5, 1.6e5) if i == 0 else Vector2(8.0e4, 8.0e4)
			pm.subdivide_width = 79
			pm.subdivide_depth = 79
			mi.mesh = pm
			mi.material_override = _water_mat(sh, i)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.extra_cull_margin = 500.0
			add_child(mi)
			_planes.append(mi)
	for l in lanes:
		var z := Vector2(-l.dir.y, l.dir.x)
		l.node.transform = Transform3D(Basis(Vector3(l.dir.x, 0, l.dir.y), Vector3.UP, Vector3(z.x, 0, z.y)), Vector3(l.p0.x, 0.0, l.p0.y))
	var o := Geo.tile_origin(int(_d.z), int(_d.x0), int(_d.y0))
	var s := Geo.tile_size(int(_d.z)) / 256.0
	RenderingServer.global_shader_parameter_set("canal_pools", _tex)
	RenderingServer.global_shader_parameter_set("canal_uv", Vector4(o.x, o.z, 1.0 / (s * _pw), 1.0 / (s * _ph)))


func _water_mat(sh: Shader, id: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("pool", id)
	if ocean:
		m.set_shader_parameter("detail_normal", ocean.detail_normal())
	return m


const CONCRETE := Color(0.5, 0.48, 0.44)
const DARK := Color(0.16, 0.17, 0.18)


static func _box(st: SurfaceTool, lo: Vector3, hi: Vector3, col: Color) -> void:
	var c := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z),
		Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	for f in [[0, 1, 2, 3, Vector3(0, 0, -1)], [5, 4, 7, 6, Vector3(0, 0, 1)], [4, 0, 3, 7, Vector3(-1, 0, 0)],
			[1, 5, 6, 2, Vector3(1, 0, 0)], [3, 2, 6, 7, Vector3(0, 1, 0)], [4, 5, 1, 0, Vector3(0, -1, 0)]]:
		for i in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.set_normal(f[4])
			st.add_vertex(c[f[i]])


static func _mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.9
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _mesh(st: SurfaceTool, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = m
	return mi


## 1 レーンの壁・扉・機関車・閘室の水 (軸 = +x、海抜の高さで作る)
func _build_lane(l: Lane) -> void:
	l.node = Node3D.new()
	l.node.name = "Lock_" + l.id
	add_child(l.node)
	var mat := _mat()
	var old := l.width < 40.0
	var hw := l.hw()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# となりのレーンとの間の壁 (中央の桟橋を外へ延ばす側)
	var mid := 0.0
	for o in lanes:
		if o != l and o.site == l.site:
			mid = l.st(o.p0).y * 0.5
	for k in l.n():
		var top := l.lv[k + 1] + COPING
		var bot := l.lv[k] - l.depth
		for sg in [-1.0, 1.0]:
			var a: float = sg * hw
			var b: float = sg * (hw + 6.0)
			_box(st, Vector3(l.gs[k], bot, minf(a, b)), Vector3(l.gs[k + 1], top, maxf(a, b)), CONCRETE)
			# 水際の汚れた帯と、機関車のレール
			_box(st, Vector3(l.gs[k], bot, minf(a, a - sg * 0.05)), Vector3(l.gs[k + 1], l.lv[k + 1] + 0.3, maxf(a, a - sg * 0.05)), Color(0.24, 0.25, 0.2))
			if old:
				for r in [2.2, 3.8]:
					var c: float = sg * (hw + r)
					_box(st, Vector3(l.gs[k], top, c - 0.1), Vector3(l.gs[k + 1], top + 0.12, c + 0.1), DARK)
		# 一段上の敷居
		_box(st, Vector3(l.gs[k] - 1.0, bot - 2.0, -hw), Vector3(l.gs[k] + 1.0, bot, hw), CONCRETE)
	if mid != 0.0 and l.id.ends_with("_w"):
		var w := maxf(absf(mid) - hw - 1.0, 2.0)
		for e in [[-330.0, 0.0, l.lv[0]], [l.len, l.len + 330.0, l.lv[l.n()]]]:
			_box(st, Vector3(e[0], e[2] - 14.0, mid - w), Vector3(e[1], e[2] + COPING, mid + w), CONCRETE)
		# 中央の壁の操作室 (白い壁に赤い屋根)
		var h := l.lv[l.n()] + COPING
		var x0 := l.gs[l.n() - 1] - 30.0
		if l.n() == 1:
			x0 = l.len * 0.5
		var hh := l.lv[l.chamber(x0) + 1] + COPING
		_box(st, Vector3(x0 - 12, hh, mid - 4.5), Vector3(x0 + 12, hh + 9.0, mid + 4.5), Color(0.8, 0.79, 0.74))
		_box(st, Vector3(x0 - 13.5, hh + 9.0, mid - 6), Vector3(x0 + 13.5, hh + 10.2, mid + 6), Color(0.45, 0.17, 0.1))
		_box(st, Vector3(x0 - 9, hh + 10.2, mid - 3), Vector3(x0 + 9, hh + 11.6, mid + 3), Color(0.45, 0.17, 0.1))
	l.node.add_child(_mesh(st, mat))
	# 閘室の水
	var ws := load("res://sim/canal/still_water.gdshader")
	for k in l.n():
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(l.gs[k + 1] - l.gs[k], l.width)
		mi.mesh = pm
		mi.material_override = _water_mat(ws, -1)
		mi.position = Vector3((l.gs[k] + l.gs[k + 1]) * 0.5, l.level[k], 0.0)
		l.node.add_child(mi)
		l.water.append(mi)
	# 扉: 旧閘門は両開き (閉じると高い側へ少しとがる)、新閘門は横へ引く 1 枚
	for j in l.gs.size():
		var top := l.lv[mini(j, l.n() - 1) + 1] + COPING - 0.4
		var bot := l.lv[maxi(j - 1, 0)] - l.depth
		var pair: Array[Node3D] = []
		for sg in ([-1.0, 1.0] if old else [1.0]):
			var g := SurfaceTool.new()
			g.begin(Mesh.PRIMITIVE_TRIANGLES)
			if old:
				var w := hw / cos(deg_to_rad(18.0))
				_box(g, Vector3(-1.0, bot, 0.0), Vector3(1.0, top, w), Color(0.2, 0.22, 0.23))
				_box(g, Vector3(-0.6, top, 0.0), Vector3(0.6, top + 0.15, w), Color(0.55, 0.55, 0.5))
				for y in range(int(bot) + 2, int(top), 3):
					_box(g, Vector3(-1.15, y, 0.0), Vector3(1.15, y + 0.35, w), Color(0.13, 0.14, 0.15))
			else:
				_box(g, Vector3(-4.5, bot, -hw), Vector3(4.5, top, hw + 2.0), Color(0.36, 0.38, 0.4))
				_box(g, Vector3(-4.6, top - 1.0, -hw), Vector3(4.6, top, hw + 2.0), Color(0.75, 0.62, 0.2))
			var n := _mesh(g, mat)
			n.position = Vector3(l.gs[j], 0.0, sg * hw if old else 0.0)
			n.set_meta("sg", sg)
			l.node.add_child(n)
			pair.append(n)
		l.leaves.append(pair)
	# 電気機関車 (旧閘門、船の前後の左右に 4 両)
	if old:
		for i in 4:
			var g := SurfaceTool.new()
			g.begin(Mesh.PRIMITIVE_TRIANGLES)
			_box(g, Vector3(-4.8, 0.5, -1.3), Vector3(4.8, 1.8, 1.3), Color(0.62, 0.64, 0.66))
			for e in [-3.4, 3.4]:
				_box(g, Vector3(e - 1.3, 1.8, -1.25), Vector3(e + 1.3, 3.4, 1.25), Color(0.7, 0.72, 0.74))
				_box(g, Vector3(e - 1.32, 2.4, -1.27), Vector3(e + 1.32, 3.0, 1.27), Color(0.08, 0.1, 0.12))
			_box(g, Vector3(-1.0, 1.8, -1.0), Vector3(1.0, 2.6, 1.0), Color(0.75, 0.6, 0.15))
			var n := _mesh(g, mat)
			n.visible = false
			l.node.add_child(n)
			l.mules.append(n)


func _pose_gates(l: Lane) -> void:
	for j in l.leaves.size():
		var o := smoothstep(0.0, 1.0, l.gate[j])
		for n: Node3D in l.leaves[j]:
			if l.width < 40.0:
				var sg: float = n.get_meta("sg")
				# 根元 (壁) から、閉じると中央へ (高い側へ 18° とがる)、開くと壁のくぼみへ
				var a := lerpf(18.0, 90.0, o)
				var inn := -sg
				n.position.z = sg * (hwall(l) + o * 1.3)
				n.rotation.y = 0.0
				var z := Vector3(sin(deg_to_rad(a)), 0.0, inn * cos(deg_to_rad(a)))
				n.basis = Basis(Vector3.UP.cross(z), Vector3.UP, z)
			else:
				n.position.z = o * (l.width + 3.0)


static func hwall(l: Lane) -> float:
	return l.hw()


func _pose_mules(l: Lane, p: Vector2) -> void:
	if l.mules.is_empty():
		return
	var s: Ship = get_ship.call()
	var on := l == cap and s != null
	var st := l.st(p)
	for i in 4:
		var m := l.mules[i]
		var x := st.x + (0.36 if i < 2 else -0.36) * (s.hull_length if s else 100.0)
		m.visible = on and st.x > -(s.hull_length if s else 0.0) * 0.5 - 60.0
		if not m.visible:
			continue
		x = clampf(x, 8.0, l.len - 8.0)
		# 閘室の段は坂で上がる
		var k := l.chamber(x)
		var y := l.lv[k + 1]
		if k + 1 < l.n():
			y = lerpf(y, l.lv[k + 2], smoothstep(l.gs[k + 1] - 25.0, l.gs[k + 1], x))
		m.position = Vector3(x, y + COPING, (1.0 if i % 2 == 0 else -1.0) * (l.hw() + 3.0))
