class_name LaneRouter
extends RefCounted
## 自動航行の道順を、実在の航路 (OpenSeaMap の分離通航帯・推薦航路・航路筋・導線) に沿って決める。
## 航路の線を 400 m ごとの点に分けてつなぎ (分離通航帯は線の向きだけ)、近い航路どうしと、出発点・目的地を
## 海の上だけを通る線でつないで、一番短い道を探す (A*)。航路の上は少し短く数えるので、航路が使える所は航路を通る。
## 航路の外を通る線は、まっすぐ行くより長くなるなら使わない (航路が無ければ、まっすぐ向かう)。

const LANE_TYPES: Array[String] = ["separation_lane", "recommended_track", "fairway", "navigation_line"]
const STEP := 400.0
## 航路へ乗る・降りる・乗り換える線の長さの上限 [m]
const LINK := 15000.0
const JOIN := 2500.0
## 出発点・目的地から航路へつなぐ線の数の上限 (近い順に、海の上だけを通るもの)
const MAX_LINKS := 16
## 航路の上・外の距離の重み
const ON_LANE := 0.75
## 航路の外は 1.5 倍に数える (航路があれば少し遠回りでも航路を通る。本物の船も航路に乗る)
const OFF_LANE := 1.5

var terrain: Object
var draft := 5.0

var _pts: PackedVector2Array = []
var _adj: Array = []         # 点ごとの [[行き先, 重み付きの長さ], ...]
var _grid := {}              # Vector2i(1 km) → [点]
var _line: PackedInt32Array = []   # 点ごとの航路の番号


## routes: Seamarks.all_marks()[1]。from → to の道 (世界の x,z の点の列。最後が to)。航路を使わないなら [to]
func plan(routes: Array, from: Vector2, to: Vector2) -> PackedVector2Array:
	_build(routes)
	var n := _pts.size()
	var direct := from.distance_to(to)
	if n == 0:
		return PackedVector2Array([to])
	var S := n
	var T := n + 1
	_pts.append(from)
	_pts.append(to)
	_line.append(-1)
	_line.append(-2)
	_adj.append([])
	_adj.append([])
	var near_s := _near(from, LINK)
	var near_t := _near(to, LINK)
	var cnt := 0
	for i in near_s.slice(0, MAX_LINKS * 2):
		if cnt < MAX_LINKS and _clear(from, _pts[i]):
			_adj[S].append([i, from.distance_to(_pts[i]) * OFF_LANE])
			cnt += 1
	cnt = 0
	for i in near_t.slice(0, MAX_LINKS * 2):
		if cnt < MAX_LINKS and _clear(_pts[i], to):
			_adj[i].append([T, _pts[i].distance_to(to) * OFF_LANE])
			cnt += 1
	# まっすぐ (陸は Autopilot が先読みでよける)
	_adj[S].append([T, direct * OFF_LANE])
	var path := _astar(S, T)
	var out := PackedVector2Array()
	for i in path.slice(1):
		out.append(_pts[i])
	if out.is_empty():
		out.append(to)
	return _simplify(out)


func _build(routes: Array) -> void:
	_pts = PackedVector2Array()
	_adj = []
	_grid = {}
	_line = PackedInt32Array()
	var li := 0
	for r in routes:
		if not (r.type in LANE_TYPES):
			continue
		var pts: PackedVector2Array = r.pts
		if pts.size() < 2 or pts[0].distance_to(pts[-1]) < 1.0:
			continue   # 閉じた線は航路の範囲 (面)
		var one_way: bool = r.type == "separation_lane"
		li += 1
		var prev := -1
		for k in pts.size() - 1:
			var m := maxi(1, ceili(pts[k].distance_to(pts[k + 1]) / STEP))
			for j in m:
				var id := _add(pts[k].lerp(pts[k + 1], float(j) / m), li)
				if prev >= 0:
					_link(prev, id, one_way)
				prev = id
		_link(prev, _add(pts[-1], li), one_way)
	# 近い航路どうしをつなぐ (乗り換え)
	var n := _pts.size()
	for i in n:
		var cnt := 0
		for j in _near(_pts[i], JOIN):
			if _line[j] == _line[i] or _has_edge(i, j):
				continue
			if cnt >= 4:
				break
			if _clear(_pts[i], _pts[j]):
				_adj[i].append([j, _pts[i].distance_to(_pts[j]) * OFF_LANE * 1.02])
				cnt += 1


func _add(p: Vector2, line := 0) -> int:
	_pts.append(p)
	_line.append(line)
	_adj.append([])
	var id := _pts.size() - 1
	var c := Vector2i(floori(p.x / 1000.0), floori(p.y / 1000.0))
	if not _grid.has(c):
		_grid[c] = []
	_grid[c].append(id)
	return id


func _link(a: int, b: int, one_way: bool) -> void:
	var d := _pts[a].distance_to(_pts[b]) * ON_LANE
	_adj[a].append([b, d])
	if not one_way:
		_adj[b].append([a, d])


func _has_edge(a: int, b: int) -> bool:
	for e in _adj[a]:
		if e[0] == b:
			return true
	return false


func _near(p: Vector2, r: float) -> Array:
	var out := []
	var c0 := Vector2i(floori((p.x - r) / 1000.0), floori((p.y - r) / 1000.0))
	var c1 := Vector2i(floori((p.x + r) / 1000.0), floori((p.y + r) / 1000.0))
	for x in range(c0.x, c1.x + 1):
		for y in range(c0.y, c1.y + 1):
			for i in _grid.get(Vector2i(x, y), []):
				if _pts[i].distance_to(p) <= r:
					out.append(i)
	out.sort_custom(func(a, b): return _pts[a].distance_squared_to(p) < _pts[b].distance_squared_to(p))
	return out


## a から b まで陸・浅瀬にかからないか (150 m ごと、多くて 40 点。高さの分からない所は海とみなす)
func _clear(a: Vector2, b: Vector2) -> bool:
	if terrain == null:
		return true
	var n := clampi(ceili(a.distance_to(b) / 150.0), 1, 40)
	for i in range(1, n):
		var q := a.lerp(b, float(i) / n)
		var h: float = terrain.height_at(Vector3(q.x, 0.0, q.y))
		if is_nan(h):
			continue
		if h > 0.0 or (h <= -1.0 and -h < draft * 1.2 + 1.0):
			return false
	return true


func _astar(s: int, t: int) -> Array:
	var goal := _pts[t]
	var g := {s: 0.0}
	var came := {}
	var open := [[_pts[s].distance_to(goal) * ON_LANE, s]]
	var done := {}
	while not open.is_empty():
		var cur: int = _pop(open)[1]
		if cur == t:
			break
		if done.has(cur):
			continue
		done[cur] = true
		for e in _adj[cur]:
			var nb: int = e[0]
			var ng: float = g[cur] + e[1]
			if ng < g.get(nb, INF):
				g[nb] = ng
				came[nb] = cur
				_push(open, [ng + _pts[nb].distance_to(goal) * ON_LANE, nb])
	if not came.has(t):
		return [s, t]
	var path := [t]
	while path[0] != s:
		path.push_front(came[path[0]])
	return path


## 二分ヒープ (値の小さい順)
static func _push(h: Array, e: Array) -> void:
	h.append(e)
	var i := h.size() - 1
	while i > 0:
		var p := (i - 1) / 2
		if h[p][0] <= h[i][0]:
			break
		var tmp = h[p]
		h[p] = h[i]
		h[i] = tmp
		i = p


static func _pop(h: Array) -> Array:
	var top: Array = h[0]
	var last: Array = h.pop_back()
	if h.is_empty():
		return top
	h[0] = last
	var i := 0
	while true:
		var l := 2 * i + 1
		var r := l + 1
		var m := i
		if l < h.size() and h[l][0] < h[m][0]:
			m = l
		if r < h.size() and h[r][0] < h[m][0]:
			m = r
		if m == i:
			break
		var tmp = h[m]
		h[m] = h[i]
		h[i] = tmp
		i = m
	return top


## ほぼ一直線に並ぶ点を間引く
static func _simplify(p: PackedVector2Array) -> PackedVector2Array:
	if p.size() < 3:
		return p
	var out := PackedVector2Array([p[0]])
	for i in range(1, p.size() - 1):
		var a := out[-1]
		var d1 := (p[i] - a).normalized()
		var d2 := (p[i + 1] - p[i]).normalized()
		if d1.dot(d2) < 0.995 or a.distance_to(p[i]) > 3000.0:
			out.append(p[i])
	out.append(p[-1])
	return out
