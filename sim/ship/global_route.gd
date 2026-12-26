class_name GlobalRoute
## 大洋を渡る旅の大まかな道 (緯度経度、球の上の距離)。世界の航路網 (sea_routes.json の net) の線を辺にして最短を探す。
## パナマ・スエズ運河は船の大きさで、北極海や南の海は海氷 (SeaIce) で通れるかを決め、選んだ理由の文も作る。
## 自動航行は FAR より遠い旅でこの道の点を順に目標にして、区間ごとに細かい道 (LaneRouter) を引く
## (世界の平面は原点の経度 ±180° で切れているので、遠回りの道は平面の上では引けない)

const FAR := 1000000.0
const EARTH_R := 6371000.0
## 出発点・目的地から航路網へつなぐ線の重み (網の外)
const OFF_NET := 1.5

enum Pass { NONE, PANAMA, SUEZ, ARCTIC, CAPE, HORN }
const NAMES := ["", "パナマ運河", "スエズ運河", "北極海", "喜望峰回り", "南米の南端 (ドレイク海峡) 回り"]
## パナマ運河 (新しい閘門) に入れる船の大きさ: 長さ・幅・喫水 [m]
const PANAMA_MAX := Vector3(366.0, 51.25, 15.2)

class Result:
	var pts: Array[Vector2] = []   # (lat, lon)
	var km := 0.0
	var via: Array[int] = []        # 通る Pass (順に、重なりなし)
	var reason := ""
	var ok := false

static var _lines: Array = []          # PackedVector2Array (lat, lon)
static var _len := PackedFloat64Array()
static var _tag := PackedInt32Array()
static var _a := PackedInt32Array()    # 線の始点のノード
static var _b := PackedInt32Array()    # 線の終点のノード
static var _adj: Array = []            # ノードごとの [線の番号, ...]
static var _icy := PackedByteArray()   # 線ごと: 高緯度 (氷を調べる) か


static func _load() -> void:
	if not _lines.is_empty():
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string("res://sim/data/sea_routes.json"))
	if not (d is Dictionary):
		return
	var nodes := {}
	for p in d.get("net", []):
		var pts := PackedVector2Array()
		for i in range(0, p.size() - 1, 2):
			pts.append(Vector2(p[i + 1], p[i]))
		if pts.size() < 2:
			continue
		var l := 0.0
		var icy := 0
		var tag := Pass.NONE
		for i in pts.size():
			if i > 0:
				l += dist(pts[i - 1], pts[i])
			var q := pts[i]
			if absf(q.x) > 50.0:
				icy = 1
			if q.x > 8.8 and q.x < 9.5 and q.y > -80.0 and q.y < -79.4:
				tag = Pass.PANAMA
			elif q.x > 29.8 and q.x < 31.4 and q.y > 32.1 and q.y < 32.7:
				tag = Pass.SUEZ
			elif tag == Pass.NONE and q.x > 68.0 and (q.y > 45.0 or q.y < -50.0):
				tag = Pass.ARCTIC
			elif tag == Pass.NONE and q.x < -30.0 and q.y > 10.0 and q.y < 35.0:
				tag = Pass.CAPE
			elif tag == Pass.NONE and q.x < -50.0 and q.y > -80.0 and q.y < -60.0:
				tag = Pass.HORN
		_lines.append(pts)
		_len.append(l)
		_tag.append(tag)
		_icy.append(icy)
		for e in [0, 1]:
			var q: Vector2 = pts[0] if e == 0 else pts[-1]
			var k := Vector2i(roundi(q.x * 1000.0), roundi(wrapf(q.y, -180.0, 180.0) * 1000.0))
			if not nodes.has(k):
				nodes[k] = _adj.size()
				_adj.append([])
			var id: int = nodes[k]
			(_a if e == 0 else _b).append(id)
			_adj[id].append(_lines.size() - 1)


## 球の上の距離 [m] (a, b = (lat, lon))
static func dist(a: Vector2, b: Vector2) -> float:
	var la := deg_to_rad(a.x)
	var lb := deg_to_rad(b.x)
	var dl := deg_to_rad(b.y - a.y)
	var h := sin((lb - la) * 0.5) ** 2 + cos(la) * cos(lb) * sin(dl * 0.5) ** 2
	return 2.0 * EARTH_R * asin(minf(1.0, sqrt(h)))


## 点 (lat, lon) の海氷で通れないか (SeaIce の設定どおり)
static func iced(q: Vector2, day: float) -> bool:
	var v := Vector3.ZERO
	match SeaIce.mode:
		1:
			return false
		2:
			v = Vector3(0.35, 0.8, 0.0)
		3:
			v = Vector3(0.9, 1.0, 0.0)
		_:
			v = SeaIce.at(q.x, q.y, day)
	return v.x > 0.05 and SeaIce.rio(v.x, v.y) < 0.0


## from → to の道 (lat, lon)。L, B, T = 船の長さ・幅・喫水 [m]、day = 1 月 1 日からの日
static func choose(from: Vector2, to: Vector2, L: float, B: float, T: float, day: float) -> Result:
	_load()
	var blocked := {}
	if L > PANAMA_MAX.x or B > PANAMA_MAX.y or T > PANAMA_MAX.z:
		blocked[Pass.PANAMA] = "大きすぎてパナマ運河の閘門に入れない"
	if not SuezCanal.fits(B, T):
		blocked[Pass.SUEZ] = "幅か喫水がスエズ運河の限度を超える"
	var ice := _iced_lines(day)
	var r := _search(from, to, blocked, ice)
	if not r.ok:
		return r
	var parts: Array[String] = []
	# 通れないもの (大きすぎる運河・海氷の北極海) を通れたら、どれだけ短かったか
	var stops := blocked.keys()
	if not ice.is_empty() and ice.count(1) > 0:
		stops.append(Pass.ARCTIC)
	for p in stops:
		var b1 := blocked.duplicate()
		b1.erase(p)
		var alt := _search(from, to, b1, PackedByteArray() if p == Pass.ARCTIC else ice)
		if alt.ok and p in alt.via and alt.km < r.km * 0.97:
			var why: String = blocked.get(p, "北極海は海氷で通れない (%d 月)" % _month(day))
			parts.append("%s (通れれば %d km 短い)" % [why, roundi(r.km - alt.km)])
	# 選んだ運河・北極海を使わなかったらどれだけ遠いか
	for p in r.via:
		if p in [Pass.PANAMA, Pass.SUEZ, Pass.ARCTIC]:
			var b2 := blocked.duplicate()
			b2[p] = "x"
			var alt := _search(from, to, b2, ice)
			if alt.ok and alt.km > r.km * 1.02:
				var other := ""
				for q in alt.via:
					if not q in r.via:
						other = NAMES[q]
				parts.append("%sを通ると%sより %d km 短い" % [NAMES[p], other if other != "" else "ほかの道", roundi(alt.km - r.km)])
	var names: Array[String] = []
	for p in r.via:
		names.append(NAMES[p])
	r.reason = "大洋の道: %s%d km。%s" % [("、".join(names) + "経由、") if not names.is_empty() else "", roundi(r.km), "。".join(parts)]
	return r


static func _month(day: float) -> int:
	return clampi(int(day / 30.44) + 1, 1, 12)


static func _iced_lines(day: float) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(_lines.size())
	for i in _lines.size():
		if _icy[i] == 0:
			continue
		var pts: PackedVector2Array = _lines[i]
		for k in pts.size():
			if absf(pts[k].x) > 50.0 and iced(pts[k], day):
				out[i] = 1
				break
	return out


## 最短の道 (Dijkstra)。blocked = 通れない Pass、ice = 線ごとの氷 (1 = 通れない)
static func _search(from: Vector2, to: Vector2, blocked: Dictionary, ice: PackedByteArray) -> Result:
	var r := Result.new()
	var n := _adj.size()
	var ok_line := func(i: int) -> bool:
		return not blocked.has(_tag[i]) and (ice.is_empty() or ice[i] == 0)
	# 出発点・目的地を一番近い線の点へ (線の途中なら、線の両端へ部分の長さでつなぐ)
	var fs := _attach(from, ok_line)
	var ts := _attach(to, ok_line)
	if fs.is_empty() or ts.is_empty():
		return r
	var S := n
	var T := n + 1
	var cost := PackedFloat64Array()
	cost.resize(n + 2)
	cost.fill(INF)
	var prev := PackedInt64Array()   # 来た線 (+1、負 = 出発点からのつなぎ)
	prev.resize(n + 2)
	var from_n := PackedInt32Array()
	from_n.resize(n + 2)
	from_n.fill(-1)
	cost[S] = 0.0
	var heap: Array = [[0.0, S]]
	var t_cost := INF
	var t_via := -1   # 目的地へつないだ ts の番号
	while not heap.is_empty():
		var top: Array = _pop(heap)
		var c: float = top[0]
		var u: int = top[1]
		if c > cost[u] or c >= t_cost:
			continue
		var outs: Array = []   # [v, w, 線 or -1, (つなぎの番号)]
		if u == S:
			for k in fs.size():
				outs.append([fs[k][0], fs[k][1], -1, k])
		else:
			for li in _adj[u]:
				if ok_line.call(li):
					outs.append([_b[li] if _a[li] == u else _a[li], _len[li], li, 0])
			for k in ts.size():
				if ts[k][0] == u and c + ts[k][1] < t_cost:
					t_cost = c + ts[k][1]
					t_via = k
					from_n[T] = u
		for o in outs:
			var v: int = o[0]
			var nc: float = c + o[1]
			if nc < cost[v]:
				cost[v] = nc
				prev[v] = o[2] + 1 if o[2] >= 0 else -1 - o[3]
				from_n[v] = u
				_push(heap, [nc, v])
	if t_via < 0:
		return r
	# 道の点を組み立てる (目的地から戻る)
	var segs: Array = []   # 逆順の PackedVector2Array
	segs.append(PackedVector2Array([to]) + ts[t_via][2])
	var u := from_n[T]
	var via: Array[int] = []
	while u != S:
		var pv := prev[u]
		var w := from_n[u]
		if pv < 0:
			segs.append(_rev(fs[-1 - pv][2]))
			break
		var li := int(pv - 1)
		var pts: PackedVector2Array = _lines[li]
		segs.append(_rev(pts) if _a[li] == w else pts)
		if _tag[li] != Pass.NONE and (via.is_empty() or via[-1] != _tag[li]):
			via.append(_tag[li])
		u = w
	var all := PackedVector2Array([from])
	for i in range(segs.size() - 1, -1, -1):
		all.append_array(_rev(segs[i]))
	for q in all:
		if r.pts.is_empty() or dist(r.pts[-1], q) > 1000.0:
			r.pts.append(q)
	via.reverse()
	r.via = via
	r.km = t_cost / 1000.0
	r.ok = true
	return r


static func _rev(a: PackedVector2Array) -> PackedVector2Array:
	var o := a.duplicate()
	o.reverse()
	return o


## 点 p を線へつなぐ: [[ノード, 長さ, p からノードまでの点 (p 側から)], ...] (近い線 3 本の両端)
static func _attach(p: Vector2, ok_line: Callable) -> Array:
	var best := []   # [距離, 線, 点の番号]
	for i in _lines.size():
		if not ok_line.call(i):
			continue
		var pts: PackedVector2Array = _lines[i]
		var bd := INF
		var bk := -1
		for k in pts.size():
			# 粗い比べ (度) で候補を絞る
			if absf(pts[k].x - p.x) > 25.0:
				continue
			var d := dist(p, pts[k])
			if d < bd:
				bd = d
				bk = k
		if bk >= 0:
			best.append([bd, i, bk])
	best.sort_custom(func(x, y): return x[0] < y[0])
	var out := []
	for c in best.slice(0, 3):
		var li: int = c[1]
		var k: int = c[2]
		var pts: PackedVector2Array = _lines[li]
		var to_a := pts.slice(0, k + 1)
		to_a.reverse()
		var la := 0.0
		for j in to_a.size() - 1:
			la += dist(to_a[j], to_a[j + 1])
		var lb := _len[li] - la
		out.append([_a[li], c[0] * OFF_NET + la, to_a])
		out.append([_b[li], c[0] * OFF_NET + lb, pts.slice(k)])
	return out


static func _push(h: Array, it: Array) -> void:
	h.append(it)
	var i := h.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if h[p][0] <= h[i][0]:
			break
		var t = h[p]
		h[p] = h[i]
		h[i] = t
		i = p


static func _pop(h: Array) -> Array:
	var top: Array = h[0]
	var last: Array = h.pop_back()
	if not h.is_empty():
		h[0] = last
		var i := 0
		while true:
			var l := 2 * i + 1
			var m := i
			if l < h.size() and h[l][0] < h[m][0]:
				m = l
			if l + 1 < h.size() and h[l + 1][0] < h[m][0]:
				m = l + 1
			if m == i:
				break
			var t = h[m]
			h[m] = h[i]
			h[i] = t
			i = m
	return top
