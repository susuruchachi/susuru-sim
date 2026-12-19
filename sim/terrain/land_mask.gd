class_name LandMask
extends RefCounted
## 地理院の標高タイルに無い新しい埋立地 (羽田の D 滑走路、東京国際クルーズターミナルなど) を足す。
## 標高タイルは古い測量なので、その後に海を埋めた所は「値なし」(= 海) になっている。
## OpenStreetMap の水域 (OpenFreeMap のベクトルタイル、層 water) で海でない所と、桟橋 (層 transportation の pier。
## クルーズターミナルのような杭の上の岸壁) を陸にする。

## 足した陸の高さ [m] (埋立地は海面から数 m)。terrain.gdshader はこの値 (401 = 4.01 m) で足した所を見分ける
const FILL_H := 4.01
const NA := 8388608
## これより小さい桟橋は足さない [m²] (ヨットハーバーの浮き桟橋などは陸にしない)
const PIER_MIN_AREA := 3000.0


## 地理院の高さ画像 img (256x256, RGB8) の「値なし」のうち、水域 (pbf の water 層) でない画素を FILL_H にする。
## 水域の縁は 1 画素広げる (海岸線のわずかなずれで岸に細い陸ができないように)。z はタイルの段。変えたら true
static func apply(img: Image, pbf: PackedByteArray, z: int) -> bool:
	var wl := Mvt.read_polygons(pbf, "water")
	if wl.features.is_empty():
		return false
	var water := rasterize(wl, 256, func(p): return p.get("brunnel", "") != "tunnel")
	var tl := Mvt.read_polygons(pbf, "transportation")
	var unit := Geo.tile_size(z) / float(tl.extent)
	var pier := rasterize(tl, 256, func(p): return p.get("class", "") == "pier", PIER_MIN_AREA / (unit * unit))
	var fill := Color8(0, (int(round(FILL_H * 100.0)) >> 8) & 255, int(round(FILL_H * 100.0)) & 255)
	var changed := false
	for y in 256:
		for x in 256:
			var c := img.get_pixel(x, y)
			if c.r8 * 65536 + c.g8 * 256 + c.b8 != NA:
				continue
			if pier[y * 256 + x] == 0 and (water[y * 256 + x] or (x > 0 and water[y * 256 + x - 1]) or (x < 255 and water[y * 256 + x + 1]) \
					or (y > 0 and water[(y - 1) * 256 + x]) or (y < 255 and water[(y + 1) * 256 + x])):
				continue
			img.set_pixel(x, y, fill)
			changed = true
	return changed


## 層 (Mvt.read_polygons の結果) のうち keep(props) が真の多角形を n x n の格子に塗る (画素の中心で判定、巻き数が 0 でなければ 1)
## min_area: これより面積の小さい多角形 (外周の面積、層の座標の単位) は塗らない
static func rasterize(layer: Dictionary, n: int, keep: Callable, min_area := 0.0) -> PackedByteArray:
	var out := PackedByteArray()
	var k := float(n) / float(layer.extent)
	# 行ごとに、辺が横切る x と向き
	var rows: Array = []
	rows.resize(n)
	for f in layer.features:
		if not keep.call(f.props):
			continue
		for poly in f.polys:
			if min_area > 0.0 and absf(Mvt._area(poly[0])) < min_area:
				continue
			for ring: PackedVector2Array in poly:
				var m := ring.size()
				for i in m:
					var a := ring[i] * k
					var b := ring[(i + 1) % m] * k
					if a.y == b.y:
						continue
					var dir := 1 if b.y > a.y else -1
					var y0 := maxi(ceili(minf(a.y, b.y) - 0.5), 0)
					var y1 := mini(ceili(maxf(a.y, b.y) - 0.5) - 1, n - 1)
					for y in range(y0, y1 + 1):
						var py := y + 0.5
						var x := a.x + (py - a.y) * (b.x - a.x) / (b.y - a.y)
						if rows[y] == null:
							rows[y] = []
						rows[y].append(Vector2(x, dir))
	out.resize(n * n)
	out.fill(0)
	for y in n:
		var r = rows[y]
		if r == null:
			continue
		r.sort_custom(func(p, q): return p.x < q.x)
		# 巻き数が 0 でない区間を塗る
		var w := 0
		for j in r.size() - 1:
			w += int(r[j].y)
			if w == 0:
				continue
			var x0 := maxi(ceili(r[j].x - 0.5), 0)
			var x1 := mini(ceili(r[j + 1].x - 0.5) - 1, n - 1)
			for x in range(x0, x1 + 1):
				out[y * n + x] = 1
	return out
