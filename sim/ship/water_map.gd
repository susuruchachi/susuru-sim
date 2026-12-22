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
const PAD := 3000.0

var tiles := {}      # Vector2i → PackedByteArray (256x256, 1 = 水)。空 = 水の無いタイル (陸だけ)
var pending := 0


## from, to (世界の x,z) を囲む範囲のタイルを取りに行く。取り終えたら ready。範囲が広すぎれば false
func prepare(fetcher: Object, template: String, from: Vector2, to: Vector2) -> bool:
	if fetcher == null or template == "":
		return false
	var box := Rect2(from, Vector2.ZERO).expand(to).grow(PAD)
	var t0 := Geo.tile_at(Z, Vector3(box.position.x, 0.0, box.position.y))
	var t1 := Geo.tile_at(Z, Vector3(box.end.x, 0.0, box.end.y))
	var x0 := floori(minf(t0.x, t1.x))
	var x1 := floori(maxf(t0.x, t1.x))
	var y0 := floori(minf(t0.y, t1.y))
	var y1 := floori(maxf(t0.y, t1.y))
	if (x1 - x0 + 1) * (y1 - y0 + 1) > MAX_TILES:
		return false
	var want := []
	for x in range(x0, x1 + 1):
		for y in range(y0, y1 + 1):
			if not tiles.has(Vector2i(x, y)):
				want.append(Vector2i(x, y))
	pending += want.size()
	if want.is_empty():
		ready.emit.call_deferred()
	for t: Vector2i in want:
		var url := template.replace("{z}", str(Z)).replace("{x}", str(t.x)).replace("{y}", str(t.y))
		fetcher.fetch([url], ["of/%d/%d/%d.pbf" % [Z, t.x, t.y]], func(body: PackedByteArray, _i: int): _got(t, body))
	return true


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
			tiles[t] = m
	pending -= 1
	if pending == 0:
		ready.emit()


## 1 = 水、0 = 陸、-1 = 分からない (タイルが無い)
func water_at(q: Vector2) -> int:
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
