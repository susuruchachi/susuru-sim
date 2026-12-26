class_name WaterMap
extends RefCounted
## 自動航行の道順を決めるための水域の地図 (川・運河・湖・海)。
## 地形 (標高タイル) は船の近くしか読み込まれず、読み込まれていない所は「海」とみなすしかないので、
## 遠くの川の奥 (渡良瀬遊水地など) へ行く道が陸を横切ってしまう。そこで出発点と目的地を囲む範囲の
## OpenStreetMap の水域 (OpenFreeMap のベクトルタイル、層 water) を z12 (1 画素 ≒ 30 m) で読み、水か陸かを調べる。
## タイルは地形の埋立地の補正と同じキャッシュ (of/z/x/y.pbf) を使う。

signal ready

const Z := 12
## これより多くのタイルが要る (遠い海の旅) なら使わない (大洋は航路網で行く)
const MAX_TILES := 300
const MAX_TILES_WIDE := 450   # 広げて読み直すとき
## 出発点・目的地を囲む四角をこれだけ広げて読む。川を下って海を回り別の川を上る道 (荒川 → 江戸川) は
## 川口まで 5〜10 km 南へ出るので、3 km では足りず、範囲の外 (分からない所 = 海とみなす) を近道していた。
## タイルが多すぎれば PAD_MIN まで狭める
const PAD := 15000.0
const PAD_MIN := 3000.0

var tiles := {}      # Vector2i → PackedByteArray (256x256, 1 = 水)。空 = 水の無いタイル (陸だけ)
var pending := 0
## 読んだ範囲 (z12 のタイル番号)。この外は分からない
var box_tiles := Rect2i()

## 防波堤・突堤。幅 20〜30 m ほどで、水域の地図 (1 画素 30 m) にも道順の格子にも入らず、道順が横切っていた。
## そこで出発点・目的地のまわりの VersaTiles z14 (地形の防波堤と同じタイル) の線を、線のまま持つ。
## 座標は z14 のタイル番号 (小数つき、原点が移っても変わらない)。WCELL 升ごとに、その升にかかる線分を入れる
const WZ := 14
const WALL_PAD := 4000.0
const WALL_MAX_TILES := 64
const WCELL := 0.125           # z14 のタイルの 1/8 (約 300 m)
const WALL_R := 25.0           # 防波堤 (中心線) にこれより近くは通らない [m]
## 海岸線 (VersaTiles の ocean 層、z14 で細かい) も線のまま持つ。水域の地図の 1 画素 (30 m) より細い埋立地の腕
## (ロングビーチ Pier J の入口など) が抜けていたため。両岸の線があるので、格子 (30 m) の点を見るのに 12 m で足りる
const COAST_R := 12.0
var walls := {}                # Vector2i (升) → PackedVector2Array (2 点ずつ 1 本)
var coast := {}                # 同じ形の海岸線
var wall_box := Rect2()        # 線のある範囲 (z14 のタイル番号)
var _wt := {}                  # 取りに行った z14 のタイル
## 出発点・目的地のまわりの細かい水域 (z14、1 画素 ≒ 8 m)。z12 の水域は簡略化されていて、港の狭い水路が陸になっていた
var fine := {}                 # Vector2i (z14) → PackedByteArray (256x256, 1 = 水)
## 川・運河の中心線 (z12 のタイル番号、小数つき)。川から川への長い道 (荒川の上流 → 海 → 江戸川を上る) は
## 格子で探すと何十万升にもなるので、中心線を航路のようにつないで道順を探す
var rivers: Array[PackedVector2Array] = []
const RIVER_W := 1.0
const RIVER_STEP := 250.0           # 川の線の重み (航路の外 1.5 より安く、航路 0.75 より高い)


## from, to (世界の x,z) を囲む範囲のタイルを取りに行く。取り終えたら ready。範囲が広すぎれば false
## 地図を広げる倍率 (川から川へ海を回る道が範囲の外に出るとき、autopilot が大きくして読み直す)
var pad_scale := 1.0


func prepare(fetcher: Object, template: String, from: Vector2, to: Vector2) -> bool:
	if fetcher == null or template == "":
		return false
	var pad := PAD * pad_scale
	var x0 := 0
	var x1 := 0
	var y0 := 0
	var y1 := 0
	while true:
		var bx := Rect2(from, Vector2.ZERO).expand(to).grow(pad)
		var t0 := Geo.tile_at(Z, Vector3(bx.position.x, 0.0, bx.position.y))
		var t1 := Geo.tile_at(Z, Vector3(bx.end.x, 0.0, bx.end.y))
		x0 = floori(minf(t0.x, t1.x))
		x1 = floori(maxf(t0.x, t1.x))
		y0 = floori(minf(t0.y, t1.y))
		y1 = floori(maxf(t0.y, t1.y))
		if (x1 - x0 + 1) * (y1 - y0 + 1) <= (MAX_TILES if pad_scale <= 1.0 else MAX_TILES_WIDE):
			break
		if pad <= PAD_MIN:
			return false
		pad = maxf(pad * 0.5, PAD_MIN)
	box_tiles = Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)
	var want := []
	for x in range(x0, x1 + 1):
		for y in range(y0, y1 + 1):
			if not tiles.has(Vector2i(x, y)):
				want.append(Vector2i(x, y))
	var wwant := []
	for c in [from, to]:
		for t: Vector2i in _wall_tiles(c):
			if not _wt.has(t) and not t in wwant:
				wwant.append(t)
	pending += want.size() + wwant.size()
	if want.is_empty() and wwant.is_empty():
		ready.emit.call_deferred()
	for t: Vector2i in want:
		var url := template.replace("{z}", str(Z)).replace("{x}", str(t.x)).replace("{y}", str(t.y))
		fetcher.fetch([url], ["of/%d/%d/%d.pbf" % [Z, t.x, t.y]], func(body: PackedByteArray, _i: int): _got(t, body))
	for t: Vector2i in wwant:
		_wt[t] = true
		var url := Shelter.VT_URL.replace("{x}", str(t.x)).replace("{y}", str(t.y))
		fetcher.fetch([url], ["vt/%d/%d/%d.pbf" % [WZ, t.x, t.y]], func(body: PackedByteArray, _i: int): _got_walls(t, body))
	return true


## c のまわり WALL_PAD の z14 のタイル
static func _wall_tiles(c: Vector2) -> Array:
	var r := Vector2(WALL_PAD, WALL_PAD)
	var t0 := Geo.tile_at(WZ, Vector3(c.x - r.x, 0.0, c.y - r.y))
	var t1 := Geo.tile_at(WZ, Vector3(c.x + r.x, 0.0, c.y + r.y))
	var out := []
	for x in range(floori(minf(t0.x, t1.x)), floori(maxf(t0.x, t1.x)) + 1):
		for y in range(floori(minf(t0.y, t1.y)), floori(maxf(t0.y, t1.y)) + 1):
			out.append(Vector2i(x, y))
	return out.slice(0, WALL_MAX_TILES)


func _got_walls(t: Vector2i, body: PackedByteArray) -> void:
	if body.size() > 2 and body[0] == 0x1f and body[1] == 0x8b:
		body = body.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if body.size() > 0:
		var segs := PackedVector2Array()
		var is_bw := func(pr: Dictionary) -> bool: return pr.get("kind", "") in ["breakwater", "groyne"]
		var ll := Mvt.read_lines(body, "pier_lines")
		var k := 1.0 / float(ll.get("extent", 4096))
		for f in ll.get("features", []):
			if is_bw.call(f.props):
				for line: PackedVector2Array in f.lines:
					for i in line.size() - 1:
						segs.append(Vector2(t) + line[i] * k)
						segs.append(Vector2(t) + line[i + 1] * k)
		var pl := Mvt.read_polygons(body, "pier_polygons")
		k = 1.0 / float(pl.get("extent", 4096))
		for f in pl.get("features", []):
			if is_bw.call(f.props):
				for poly: Array in f.polys:
					for ring: PackedVector2Array in poly:
						for i in ring.size():
							segs.append(Vector2(t) + ring[i] * k)
							segs.append(Vector2(t) + ring[(i + 1) % ring.size()] * k)
		add_walls(segs)
		# 海岸線: タイルの外 (隣と重なる余白) の縁をたどる線は捨てる
		var oc := Mvt.read_polygons(body, "ocean")
		var ex := float(oc.get("extent", 4096))
		var cs := PackedVector2Array()
		# 川・運河・池 (water_polygons) と接する所 (河口・運河の口を閉じる海岸線) は壁にしない。
		# 接しているかは、水域の縁の線と重なるかで見る (堤防で隔てた池 = 新海面処分場 などは重ならないので壁のまま)
		var wp := Mvt.read_polygons(body, "water_polygons")
		var wedge := {}   # Vector2i(64 単位の升) → PackedVector2Array (2 点ずつ)
		for f in wp.get("features", []):
			for poly: Array in f.polys:
				for ring: PackedVector2Array in poly:
					for i in ring.size():
						var a := ring[i]
						var b := ring[(i + 1) % ring.size()]
						var lo := (a.min(b) / 64.0).floor()
						var hi := (a.max(b) / 64.0).floor()
						for cx in range(int(lo.x), int(hi.x) + 1):
							for cy in range(int(lo.y), int(hi.y) + 1):
								var arr: PackedVector2Array = wedge.get(Vector2i(cx, cy), PackedVector2Array())
								arr.append(a)
								arr.append(b)
								wedge[Vector2i(cx, cy)] = arr
		for f in oc.get("features", []):
			for poly: Array in f.polys:
				for ring: PackedVector2Array in poly:
					for i in ring.size():
						var a := ring[i]
						var b := ring[(i + 1) % ring.size()]
						if (a.x <= 0.0 and b.x <= 0.0) or (a.x >= ex and b.x >= ex) or (a.y <= 0.0 and b.y <= 0.0) or (a.y >= ex and b.y >= ex):
							continue
						if _on_edge((a + b) * 0.5, wedge):
							continue
						cs.append(Vector2(t) + a / ex)
						cs.append(Vector2(t) + b / ex)
		add_walls(cs, true)
		var fw := LandMask.rasterize(oc, 256, func(_p): return true) if not oc.get("features", []).is_empty() else PackedByteArray()
		if not wp.get("features", []).is_empty():
			var wr := LandMask.rasterize(wp, 256, func(_p): return true)
			if fw.is_empty():
				fw = wr
			else:
				for i in fw.size():
					fw[i] |= wr[i]
		if fw.is_empty():
			fw.resize(65536)
			fw.fill(0)
		fine[t] = fw
	pending -= 1
	if pending == 0:
		ready.emit()


## 点 m (タイルの中の座標) が水域の縁の線から 3 単位 (約 1.5 m) 以内か
static func _on_edge(m: Vector2, wedge: Dictionary) -> bool:
	var arr: PackedVector2Array = wedge.get(Vector2i((m / 64.0).floor()), PackedVector2Array())
	for i in range(0, arr.size() - 1, 2):
		if m.distance_to(Geometry2D.get_closest_point_to_segment(m, arr[i], arr[i + 1])) < 3.0:
			return true
	return false


## 線分 (z14 のタイル番号で 2 点ずつ) を升に入れる
func add_walls(segs: PackedVector2Array, is_coast := false) -> void:
	var into := coast if is_coast else walls
	var g := (COAST_R if is_coast else WALL_R) / Geo.tile_size(WZ) * 2.0
	for i in range(0, segs.size() - 1, 2):
		var a := segs[i]
		var b := segs[i + 1]
		var box := Rect2(a, Vector2.ZERO).expand(b).grow(g)
		wall_box = box if wall_box.size == Vector2.ZERO else wall_box.merge(box)
		for cx in range(floori(box.position.x / WCELL), floori(box.end.x / WCELL) + 1):
			for cy in range(floori(box.position.y / WCELL), floori(box.end.y / WCELL) + 1):
				var c := Vector2i(cx, cy)
				var arr: PackedVector2Array = into.get(c, PackedVector2Array())
				arr.append(a)
				arr.append(b)
				into[c] = arr


## 世界の点 q が防波堤から r [m] 以内か
## k: 離れる距離の倍率 (細い水門・水路を抜ける道を探すときは小さく)
func wall_near(q: Vector2, k := 1.0) -> bool:
	if wall_box.size == Vector2.ZERO:
		return false
	var t := Geo.tile_at(WZ, Vector3(q.x, 0.0, q.y))
	if not wall_box.has_point(t):
		return false
	var c := Vector2i(floori(t.x / WCELL), floori(t.y / WCELL))
	var ts := Geo.tile_size(WZ)
	for pair in [[walls, WALL_R * k / ts], [coast, COAST_R * k / ts]]:
		var arr: PackedVector2Array = pair[0].get(c, PackedVector2Array())
		for i in range(0, arr.size() - 1, 2):
			if t.distance_to(Geometry2D.get_closest_point_to_segment(t, arr[i], arr[i + 1])) < pair[1]:
				return true
	return false


## 世界の線分 a → b が防波堤を横切るか
func wall_cross(a: Vector2, b: Vector2) -> bool:
	if wall_box.size == Vector2.ZERO:
		return false
	var ta := Geo.tile_at(WZ, Vector3(a.x, 0.0, a.y))
	var tb := Geo.tile_at(WZ, Vector3(b.x, 0.0, b.y))
	if not Rect2(ta, Vector2.ZERO).expand(tb).intersects(wall_box, true):
		return false
	# 短い線分 (道探しの升の間): 囲む四角の升だけ見る (辞書を作らない)
	var c0 := Vector2i(floori(minf(ta.x, tb.x) / WCELL), floori(minf(ta.y, tb.y) / WCELL))
	var c1 := Vector2i(floori(maxf(ta.x, tb.x) / WCELL), floori(maxf(ta.y, tb.y) / WCELL))
	if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) <= 4:
		for cx in range(c0.x, c1.x + 1):
			for cy in range(c0.y, c1.y + 1):
				var cc := Vector2i(cx, cy)
				for d: Dictionary in [walls, coast]:
					var arr: PackedVector2Array = d.get(cc, PackedVector2Array())
					for j in range(0, arr.size() - 1, 2):
						if Geometry2D.segment_intersects_segment(ta, tb, arr[j], arr[j + 1]) != null:
							return true
		return false
	var n := clampi(ceili(ta.distance_to(tb) / (WCELL * 0.5)), 1, 4000)
	var seen := {}
	for i in n + 1:
		var q := ta.lerp(tb, float(i) / n)
		var c := Vector2i(floori(q.x / WCELL), floori(q.y / WCELL))
		if seen.has(c):
			continue
		seen[c] = true
		for d: Dictionary in [walls, coast]:
			var arr: PackedVector2Array = d.get(c, PackedVector2Array())
			for j in range(0, arr.size() - 1, 2):
				if Geometry2D.segment_intersects_segment(ta, tb, arr[j], arr[j + 1]) != null:
					return true
	return false


func _got(t: Vector2i, body: PackedByteArray) -> void:
	if body.size() > 0:
		var wl := Mvt.read_polygons(body, "water")
		if wl.features.is_empty():
			tiles[t] = PackedByteArray()
		else:
			var m := LandMask.rasterize(wl, 256, func(p): return p.get("brunnel", "") != "tunnel")
			# 細い川・運河は z12 (1 画素 ≒ 30 m) では画素の中心にかからず途切れるので、縁の通る画素も水にし、
			# 川の中心線 (層 waterway の river・canal) もなぞる
			var hs := PackedFloat32Array()
			hs.resize(65536)
			var rv: PackedByteArray = LandMask.rivers(wl, hs)[0]
			for i in 65536:
				if rv[i]:
					m[i] = 1
			var ww := Mvt.read_lines(body, "waterway")
			if not ww.features.is_empty():
				var k := 256.0 / float(ww.extent)
				for f in ww.features:
					if f.props.get("class", "") in ["river", "canal"] and f.props.get("brunnel", "") != "tunnel":
						for line: PackedVector2Array in f.lines:
							LandMask._mark_edges(m, line, k, false)
							var tl := PackedVector2Array()
							for v in line:
								tl.append(Vector2(t) + v / float(ww.extent))
							rivers.append(tl)
			tiles[t] = m
	pending -= 1
	if pending == 0:
		ready.emit()


## 川・運河の中心線を、LaneRouter に渡す航路の形で (世界の x,z)
func river_routes() -> Array:
	if _rr_epoch == Geo.epoch and _rr_n == rivers.size():
		return _rr
	var out := []
	for tl in rivers:
		# 点は RIVER_STEP おきに間引く (地図の線は数 m おきに点があり、つなぐ点が十数万にもなった)
		var pts := PackedVector2Array([_tile_world(tl[0])])
		for i in range(1, tl.size() - 1):
			var q := _tile_world(tl[i])
			if pts[-1].distance_to(q) >= RIVER_STEP:
				pts.append(q)
		var e := _tile_world(tl[-1])
		if pts.size() > 1 and pts[-1].distance_to(e) < RIVER_STEP * 0.5:
			pts[-1] = e
		else:
			pts.append(e)
		# 陸の上の点 (水域の地図に無い山の小川など) で線を切る。1 点だけの陸 (橋・水門) はつなげたまま
		var run := PackedVector2Array()
		var dry := 0
		for k in pts.size():
			if water_at(pts[k]) == 0:
				dry += 1
				if dry >= 2:
					if run.size() > 1 and water_at(run[-1]) == 0:
						run.remove_at(run.size() - 1)
					if run.size() > 1:
						out.append({"type": "river", "builtin": true, "pts": run, "w": RIVER_W, "step": 300.0})
					run = PackedVector2Array()
					continue
			else:
				dry = 0
			run.append(pts[k])
		if run.size() > 1 and water_at(run[-1]) == 0:
			run.remove_at(run.size() - 1)
		if run.size() > 1:
			out.append({"type": "river", "builtin": true, "pts": run, "w": RIVER_W, "step": 300.0})
	_rr = out
	_rr_epoch = Geo.epoch
	_rr_n = rivers.size()
	return out

var _rr := []
var _rr_epoch := -1
var _rr_n := -1


## z12 のタイル番号 (小数つき) → 世界の x,z
static func _tile_world(v: Vector2) -> Vector2:
	var c := v.floor()
	var o := Geo.tile_origin(Z, int(c.x), int(c.y))
	var ts := Geo.tile_size(Z)
	return Vector2(o.x + (v.x - c.x) * ts, o.z + (v.y - c.y) * ts)


## q が読んだ範囲の外か (道を探す格子は、範囲の外を陸とみなして範囲の中だけを通る)
func outside(q: Vector2) -> bool:
	var t := Geo.tile_at(Z, Vector3(q.x, 0.0, q.y))
	return box_tiles.size != Vector2i.ZERO and not box_tiles.has_point(Vector2i(floori(t.x), floori(t.y)))


## 1 = 水、0 = 陸、-1 = 分からない (タイルが無い)
func water_at(q: Vector2) -> int:
	if not fine.is_empty():
		var tf := Geo.tile_at(WZ, Vector3(q.x, 0.0, q.y))
		var f = fine.get(Vector2i(floori(tf.x), floori(tf.y)))
		if f != null:
			return f[clampi(int((tf.y - floori(tf.y)) * 256.0), 0, 255) * 256 + clampi(int((tf.x - floori(tf.x)) * 256.0), 0, 255)]
	var t := Geo.tile_at(Z, Vector3(q.x, 0.0, q.y))
	var key := Vector2i(floori(t.x), floori(t.y))
	var a = tiles.get(key)
	if a == null:
		return -1
	if a.is_empty():
		return 0
	var px := clampi(int((t.x - key.x) * 256.0), 0, 255)
	var py := clampi(int((t.y - key.y) * 256.0), 0, 255)
	return a[py * 256 + px]
