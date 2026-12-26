class_name SeaRoutes
extends RefCounted
## アプリに入れてある航路 (sim/data/sea_routes.json。作り方は tools/make_sea_routes.py)。
##   lanes: 決まった航路 (東京湾の浦賀水道・中ノ瀬航路と、港へ入る道など)。地域を足すときはここに足す
##   net:   世界の航路網 (searoute / Eurostat SeaRoute の marnet。大洋・海峡・運河を結ぶ線)
## 緯度経度で持っていて、使うときに今の原点の世界座標 (x, z) に直す。LaneRouter にそのまま渡せる形で返す。

const PATH := "res://sim/data/sea_routes.json"
## 海しる (海上保安庁) の港則法航路・海交法航路の真ん中の線 (tools/make_msil_routes.py)。港の中の本物の航路
const MSIL_PATH := "res://sim/data/msil_routes.json"
static var _msil = null
## 港の航路の重み (浦賀水道などの 0.75 より高く: 向きの合わない港の航路の端まで寄り道しない)
const PORT_LANE := 0.92
## 世界の航路網の重み: 大洋で陸を避ける目安の線なので、港の航路・ブイの水路 (0.75) より高く、航路の無い海 (1.5) より低く。
## 0.75 だと港の近くまで来る網の線がブイの水路より安く、ブイの外を通っていた (Portsmouth など)
const NET_W := 1.2

static var _data = null
static var _origin := Vector2(INF, INF)
static var _cut_lon := 0.0       # 直したときの原点の経度 (地球の裏側で線を切った所を決める)
static var _lanes: Array = []   # [{type, pts, one_way, builtin, name}]
static var _net: Array = []     # [{pts, box}]


static func _load() -> void:
	if _data == null:
		var j = load(PATH)
		_data = j.data if j is JSON and j.data is Dictionary else {}
		var m = load(MSIL_PATH) if ResourceLoader.exists(MSIL_PATH) else null
		_msil = m.data if m is JSON and m.data is Dictionary else {}
	var o := Vector2(Geo.origin_lat, Geo.origin_lon)
	if o == _origin:
		return
	_origin = o
	_cut_lon = Geo.origin_lon
	_lanes = []
	_net = []
	for l in _data.get("lanes", []):
		# 「〇〇港」への道は標高タイルから引いた目安の線 (実在の推薦航路ではない) なので使わない。
		# 港の中はブイの門 (BuoyChannels) に従い、ブイが無い所は陸・浅瀬をよけて進む (利用者の希望 12-24)
		if "港" in String(l.n):
			continue
		for pts in _conv(l.p):
			_lanes.append({"type": l.t, "pts": pts, "one_way": l.o, "builtin": true, "name": l.n})
	for l in _msil.get("lanes", []):
		for pts in _conv(l.p):
			var b := Rect2(pts[0], Vector2.ZERO)
			for q in pts:
				b = b.expand(q)
			_lanes.append({"type": l.t, "pts": pts, "one_way": l.o, "builtin": true, "name": l.n, "box": b, "w": PORT_LANE})
	for p in _data.get("net", []):
		if _is_net_panama(p):
			continue
		for pts in _conv(p):
			var box := Rect2(pts[0], Vector2.ZERO)
			for q in pts:
				box = box.expand(q)
			_net.append({"pts": pts, "box": box})


## 原点が移った。全部を緯度経度から直すと数十 ms かかるので、近くへ移っただけなら点をずらすだけにする
static func rebase(sh: Geo.Shift) -> void:
	if _origin.x == INF or absf(wrapf(Geo.origin_lon - _cut_lon, -180.0, 180.0)) > 5.0:
		return   # 次に使うときに _load が作り直す
	if Vector2(sh.cx, sh.cz).length() > 50000.0:
		return
	_origin = Vector2(Geo.origin_lat, Geo.origin_lon)
	for l in _lanes:
		l.pts = sh.arr(l.pts)
	for n in _net:
		n.pts = sh.arr(n.pts)
		n.box = sh.rect(n.box)


## 航路網のパナマ運河の線は粗く陸を通るので使わない (PanamaCanal の道を使う)
static func _is_net_panama(p: Array) -> bool:
	return p.size() > 6 and absf(p[0] + 80.0) < 0.001 and absf(p[1] - 9.75) < 0.001 and absf(p[2] + 79.901) < 0.001


## 世界の航路網を 1 つにまとめた線のメッシュ (海図の広域用)。座標は世界地図の一辺を 1 とした位置 (段 0 のタイルの番号) なので、
## 原点が移っても作り直さなくてよい。日付変更線をまたぐ線は 0〜1 の外へはみ出す
static func net_mesh() -> ArrayMesh:
	_load()
	var v := PackedVector2Array()
	for p in _data.get("net", []):
		if _is_net_panama(p):
			continue
		var last := Vector2.ZERO
		for i in range(0, p.size() - 1, 2):
			var q := Vector2(Geo.merc_x(p[i]) / Geo.WORLD + 0.5, 0.5 - Geo.merc_y(p[i + 1]) / Geo.WORLD)
			if i > 0:
				q.x = last.x + wrapf(q.x - last.x, -0.5, 0.5)
				v.append(last)
				v.append(q)
			last = q
	var m := ArrayMesh.new()
	if v.is_empty():
		return m
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	m.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arr)
	return m


## [lon, lat, ...] → 世界の (x, z) の線。経度は原点の ±180° に直し、その境目をまたぐ所で線を切る
static func _conv(a: Array) -> Array:
	var out := []
	var cur := PackedVector2Array()
	var prev := NAN
	for i in range(0, a.size() - 1, 2):
		var lon := wrapf(float(a[i]), Geo.origin_lon - 180.0, Geo.origin_lon + 180.0)
		if not is_nan(prev) and absf(lon - prev) > 180.0:
			if cur.size() >= 2:
				out.append(cur)
			cur = PackedVector2Array()
		prev = lon
		var w := Geo.to_world(float(a[i + 1]), lon)
		cur.append(Vector2(w.x, w.z))
	if cur.size() >= 2:
		out.append(cur)
	return out


## 決まった航路 (全部)
static func lanes() -> Array:
	_load()
	return _lanes


## 世界の航路網の線 [{pts, box}]
static func net() -> Array:
	_load()
	return _net


## from → to の道順を探すのに使う航路 (LaneRouter.plan に渡す形)。航路網は二つの点の周りだけ
## canal: パナマ運河で使う道 (PanamaCanal.paths_for)
static func routes_for(from: Vector2, to: Vector2, canal: Array = []) -> Array:
	_load()
	var d := from.distance_to(to)
	var box := Rect2(from, Vector2.ZERO).expand(to).grow(maxf(200000.0, d * 0.4))
	var out := []
	var pbox := Rect2(from, Vector2.ZERO).expand(to).grow(maxf(20000.0, d * 0.2))
	for l in _lanes:
		# 港の航路 (海しる) は道のまわりのものだけ (日本中の港の線を全部つなぐと道探しが重い)
		if not l.has("box") or pbox.intersects(l.box):
			out.append(l)
	for c in canal:
		var pts := PanamaCanal.path_points(c[0])
		var b := Rect2(pts[0], Vector2.ZERO)
		for q in pts:
			b = b.expand(q)
		if box.intersects(b):
			out.append({"type": "canal", "pts": pts, "one_way": c[1], "builtin": true, "net": true, "step": 400.0})
	# スエズ運河の中心線 (航路網の線は粗く陸にかかる)
	if SuezCanal.near(from, to):
		var sp := SuezCanal.path_points()
		var sb := Rect2(sp[0], Vector2.ZERO)
		for q in sp:
			sb = sb.expand(q)
		if box.intersects(sb):
			out.append({"type": "canal", "pts": sp, "one_way": false, "builtin": true, "net": true, "step": 400.0})
	# 遠いほど粗く分ける (A* の点を増やしすぎない)
	var step := clampf(d / 60.0, 5000.0, 50000.0)
	for n in _net:
		if box.intersects(n.box):
			out.append({"type": "net", "pts": n.pts, "one_way": false, "builtin": true, "net": true, "step": step, "w": NET_W})
	return out
