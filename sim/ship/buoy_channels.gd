class_name BuoyChannels
extends RefCounted
## 航路標識 (Seamarks のブイ・立標) から、標識のルールどおりに通る「門」をつないだ道を作る。LaneRouter に渡す。
## - 側面標識: 左舷標識 (category=port) と右舷標識 (starboard) の組の真ん中を通る。
##   OpenStreetMap の category は「水源へ向かうとき、どちら側に見て通るか」なので、色の違う A 方式 (欧州など) と
##   B 方式 (日本・南北アメリカなど) のどちらでも同じに扱える (色ではなく category を使う)
## - 方位標識: その方位の側 (北方位標識なら北) を通る
## - 安全水域標識: その周りを通る
## 門どうしを、水路の向きに沿って近い順につなぐ。港の中の航路筋 (ブイの並んだ所) は自然にここを通る。

const PAIR_MAX := 900.0     # 組にする左右の標識の間の最大 [m]
const PAIR_MIN := 30.0
const LINK_MAX := 3000.0    # つなぐ門どうしの最大 [m]
const CARDINAL_OFF := 150.0 # 方位標識からその方位へずらす [m]
const LATERAL := ["buoy_lateral", "beacon_lateral"]
const CARDINAL := ["buoy_cardinal", "beacon_cardinal"]
const SAFE := ["buoy_safe_water", "beacon_safe_water"]

static var _cache_n := -1
static var _cache_origin := Vector2(INF, INF)
static var _cache: Array = []


## marks: Seamarks.all_marks()[0]。LaneRouter.plan に渡す道 (2 点ずつ) の配列
static func routes(marks: Array) -> Array:
	var o := Vector2(Geo.origin_lat, Geo.origin_lon)
	if marks.size() == _cache_n and o == _cache_origin:
		return _cache
	_cache_n = marks.size()
	_cache_origin = o
	_cache = build(marks)
	return _cache


static func build(marks: Array) -> Array:
	var ports := []
	var stbds := []
	var gates := []     # [位置, 水路の向き (Vector2.ZERO = 分からない)]
	for m in marks:
		var ty: String = m.get("type", "")
		var cat: String = m.get("category", "")
		var w := Geo.to_world(float(m.lat), float(m.lon))
		var p := Vector2(w.x, w.z)
		if ty in LATERAL:
			if cat == "port":
				ports.append(p)
			elif cat == "starboard":
				stbds.append(p)
		elif ty in CARDINAL:
			var off: Vector2 = {"north": Vector2(0, -1), "south": Vector2(0, 1), "east": Vector2(1, 0), "west": Vector2(-1, 0)}.get(cat, Vector2.ZERO)
			if off != Vector2.ZERO:
				gates.append([p + off * CARDINAL_OFF, Vector2.ZERO])
		elif ty in SAFE:
			gates.append([p, Vector2.ZERO])
	# 左右の組: 近い組から順に決める (一つの標識は一つの組だけ)
	var cand := []
	for i in ports.size():
		for j in stbds.size():
			var d: float = ports[i].distance_to(stbds[j])
			if d >= PAIR_MIN and d <= PAIR_MAX:
				cand.append([d, i, j])
	cand.sort_custom(func(a, b): return a[0] < b[0])
	var used_p := {}
	var used_s := {}
	for c in cand:
		if used_p.has(c[1]) or used_s.has(c[2]):
			continue
		used_p[c[1]] = true
		used_s[c[2]] = true
		var P: Vector2 = ports[c[1]]
		var S: Vector2 = stbds[c[2]]
		# 水源へ向かう向き: 左舷標識を左に見る向き (x 東・z 南の平面で、左舷→右舷を右へ 90° 回した向き)
		var v := (S - P).normalized()
		gates.append([(P + S) * 0.5, Vector2(v.y, -v.x)])
	# 門をつなぐ: 向きの分かる門は前と後ろの一番近い門 (水路の向きから 60° 以内)、分からない門は近い 2 つ
	var out := []
	var seen := {}
	for i in gates.size():
		var p: Vector2 = gates[i][0]
		var a: Vector2 = gates[i][1]
		var best := [-1, -1]
		var bd := [LINK_MAX, LINK_MAX]
		for j in gates.size():
			if j == i:
				continue
			var q: Vector2 = gates[j][0]
			var d := p.distance_to(q)
			if d >= LINK_MAX or d < 1.0:
				continue
			var k := 0
			if a != Vector2.ZERO:
				var c := a.dot((q - p) / d)
				if absf(c) < 0.5:
					continue
				k = 0 if c > 0.0 else 1
			elif d >= bd[0]:
				k = 1
			if d < bd[k]:
				if a == Vector2.ZERO and k == 0:
					bd[1] = bd[0]
					best[1] = best[0]
				bd[k] = d
				best[k] = j
		for j in best:
			if j < 0:
				continue
			var key := Vector2i(mini(i, j), maxi(i, j))
			if seen.has(key):
				continue
			seen[key] = true
			out.append({"type": "buoy_channel", "builtin": true, "one_way": false,
				"pts": PackedVector2Array([p, gates[j][0]])})
	return out
