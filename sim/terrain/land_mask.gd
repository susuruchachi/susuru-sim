class_name LandMask
extends RefCounted
## 地理院の標高タイルに無い新しい埋立地 (羽田の D 滑走路、東京国際クルーズターミナルなど) を足す。
## 標高タイルは古い測量なので、その後に海を埋めた所は「値なし」(= 海) になっている。
## OpenStreetMap の水域 (OpenFreeMap のベクトルタイル、層 water) で海でない所と、桟橋 (層 transportation の pier。
## クルーズターミナルのような杭の上の岸壁) を陸にする。
## また、川・湖・運河 (水域のうち海でないもの) で低い所 (RIVER_MAX_H 未満) は標高タイルでは陸 (水面の高さ) なので、
## 「値なし」(= 海) にして船が入れるようにする。

## 足した陸の高さ [m] (埋立地は海面から数 m)。terrain.gdshader はこの値 (401 = 4.01 m) で足した所を見分ける
const FILL_H := 4.01
const NA := 8388608
## これより小さい桟橋は足さない [m²] (ヨットハーバーの浮き桟橋などは陸にしない)
const PIER_MIN_AREA := 3000.0
## これより低い川・湖を水にする [m] (どの高さの川・湖も水。上流ほど水面が高い)
const RIVER_MAX_H := 6000.0
## 水面がこれより低い川・湖 (潮の入る下流) は海 (値なし) にする。高い所は 2^23 + 水面の高さ [cm] (LAKE)
const SEA_H := 2.0
## 水面の高さは、まわり LEVEL_R 画素の水の画素の高さの平均 (標高タイルの川の中は中洲・橋などででこぼこ)
const LEVEL_R := 6
## 2^23 + 水面の高さ [cm] の画素 (湖・川)。これ未満
const LAKE_END := 12582912
## 海にする水域の種類 (OpenMapTiles の water 層の class)
const RIVER_CLASSES := ["river", "lake", "dock", "canal"]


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
	var hs := PackedFloat32Array()
	hs.resize(65536)
	var src := img.get_data()
	for i in 65536:
		var v := src[i * 3] * 65536 + src[i * 3 + 1] * 256 + src[i * 3 + 2]
		hs[i] = -1.0 if v >= NA else v * 0.01
	var low: PackedByteArray = rivers(wl, hs, Mvt.read_lines(pbf, "waterway"))[1]
	var lv := _levels(low, hs)
	var na := Color8(128, 0, 0)
	var fill := Color8(0, (int(round(FILL_H * 100.0)) >> 8) & 255, int(round(FILL_H * 100.0)) & 255)
	var changed := false
	for y in 256:
		for x in 256:
			var c := img.get_pixel(x, y)
			var v := c.r8 * 65536 + c.g8 * 256 + c.b8
			if v != NA:
				# 低い川・湖は海にする (負の高さ = 2^24 から引いた値も低い所)
				if low[y * 256 + x] and pier[y * 256 + x] == 0 and v != int(round(FILL_H * 100.0)):
					var l := lv[y * 256 + x]
					if l < SEA_H:
						img.set_pixel(x, y, na)
					else:
						var e := NA + mini(roundi(l * 100.0), LAKE_END - NA - 1)
						img.set_pixel(x, y, Color8((e >> 16) & 255, (e >> 8) & 255, e & 255))
					changed = true
				continue
			if pier[y * 256 + x] == 0 and (water[y * 256 + x] or (x > 0 and water[y * 256 + x - 1]) or (x < 255 and water[y * 256 + x + 1]) \
					or (y > 0 and water[(y - 1) * 256 + x]) or (y < 255 and water[(y + 1) * 256 + x])):
				continue
			img.set_pixel(x, y, fill)
			changed = true
	return changed


## 南極 (Terrarium の段 5〜10 は氷の下の岩盤の高さ、段 4 と段 11 からは氷の表面の高さ) の、段 z の画像 img を、
## 段 COARSE_Z の画像 coarse から広げた表面の高さに書き換える (遠くの粗い段)。at = 画像の左上の、coarse の中の画素、span = 画素の数
static func from_coarse(img: Image, coarse: Image, at: Vector2, span: float) -> void:
	var c := coarse.get_data()
	var hs := PackedFloat32Array()
	hs.resize(65536)
	for i in 65536:
		hs[i] = c[i * 3] * 256.0 + c[i * 3 + 1] + c[i * 3 + 2] / 256.0 - 32768.0
	var out := PackedByteArray()
	out.resize(65536 * 3)
	for y in 256:
		var fy := clampf(at.y + (y + 0.5) / 256.0 * span - 0.5, 0.0, 254.999)
		var iy := int(fy)
		for x in 256:
			var fx := clampf(at.x + (x + 0.5) / 256.0 * span - 0.5, 0.0, 254.999)
			var ix := int(fx)
			var j := iy * 256 + ix
			var h := lerpf(lerpf(hs[j], hs[j + 1], fx - ix), lerpf(hs[j + 256], hs[j + 257], fx - ix), fy - iy)
			var v := clampi(roundi((h + 32768.0) * 256.0), 0, 16777215)
			var o := (y * 256 + x) * 3
			out[o] = v >> 16
			out[o + 1] = (v >> 8) & 255
			out[o + 2] = v & 255
	img.set_data(256, 256, false, Image.FORMAT_RGB8, out)


const COARSE_Z := 4
## 棚氷・氷河なのに標高タイルが 0 m 以下 (欠けている) の所の高さ [m]
const ICE_H := 30.0


## 1 つ細かい段の高さの画像 png を縦横半分にして (画素を 1 つおきに)、img の q 番目 (0 左上, 1 右上, 2 左下, 3 右下) の場所に入れる
static func put_quarter(img: Image, png: PackedByteArray, q: int) -> void:
	var sub := Image.new()
	if png.is_empty() or sub.load_png_from_buffer(png) != OK:
		return
	sub.convert(Image.FORMAT_RGB8)
	sub.resize(128, 128, Image.INTERPOLATE_NEAREST)
	img.blit_rect(sub, Rect2i(0, 0, 128, 128), Vector2i(q & 1, q >> 1) * 128)


## Terrarium の南極で、岩盤の高さが入っているいちばん細かい段
const BED_Z := 10


## タイルの全部が南緯 60 度より南か
static func antarctic(z: int, y: int) -> bool:
	return y >= 0.7096 * (1 << z)


## 海外の Terrarium の高さ画像 img (256x256, RGB8) を、OpenStreetMap の水域で海岸線を決め直して地理院の形式に書き換える。
## Terrarium は SRTM などの約 30 m 格子で、海岸線が粗く、浅瀬・港の水路が 0 m 以上 (= 陸) になっていることがある。
## 水域 (海と、低い川・湖・運河・ドック。池やプールは陸のまま) の画素は「値なし」(= 海、深さは Bathymetry)、それ以外は陸 (0 m 以下なら FILL_H)。
## pbf が空 (取れなかった) なら何もしない。書き換えたら true
## pools: パナマ運河のそばなら、画素ごとの水面の番号 (PanamaCanal.tile_pools)。湖の画素は NA + 水面の高さ [cm] にする
## polar: 南極。高さの欠けた氷を ICE_H にする
## canal: SuezCanal.tile_mask (1 = 運河の水。地図の水域に運河の面が無いので中心線から描いたもの)
static func from_terrarium(img: Image, pbf: PackedByteArray, z: int, pools := PackedByteArray(), canal := PackedByteArray(), polar := false) -> bool:
	if pbf.is_empty():
		return false
	var wl := Mvt.read_polygons(pbf, "water")
	var sea := PackedByteArray()
	var river := PackedByteArray()
	var low := PackedByteArray()
	var lvt := PackedFloat32Array()   # 川・湖の水面の高さ (海は 0)
	if wl.features.is_empty():
		sea.resize(65536)
		sea.fill(0)
		river = sea
		low = sea
	else:
		sea = rasterize(wl, 256, func(p): return p.get("brunnel", "") != "tunnel" and p.get("class", "") == "ocean")
		var hs := PackedFloat32Array()
		hs.resize(65536)
		var d := img.get_data()
		for i in 65536:
			hs[i] = d[i * 3] * 256.0 + d[i * 3 + 1] + d[i * 3 + 2] / 256.0 - 32768.0
		var rl := rivers(wl, hs, Mvt.read_lines(pbf, "waterway"))
		river = rl[0]
		low = rl[1]
		var inland := low.duplicate()
		for i in 65536:
			if sea[i]:
				inland[i] = 0
		lvt = _levels(inland, hs)
	var pier := PackedByteArray()
	var tl := Mvt.read_polygons(pbf, "transportation")
	if tl.features.is_empty():
		pier.resize(65536)
		pier.fill(0)
	else:
		var unit := Geo.tile_size(z) / float(tl.extent)
		pier = rasterize(tl, 256, func(p): return p.get("class", "") == "pier", PIER_MIN_AREA / (unit * unit))
	var ice := PackedByteArray()
	if polar:
		var lc := Mvt.read_polygons(pbf, "landcover")
		if not lc.features.is_empty():
			ice = rasterize(lc, 256, func(p): return p.get("class", "") == "ice")
	var src := img.get_data()
	var out := PackedByteArray()
	out.resize(src.size())
	var fill := int(round(FILL_H * 100.0))
	# 湖の水面の地図 (約 38 m の升) は岸で粗い。升の外 (0) の岸の地面は SRTM のままで湖面より低いことがあり、
	# 湖面の下に沈んだ地面 (水の写った写真) が升の形の階段になって見えていた。約 60 m 以内に湖の升があれば、その湖の扱い
	# (水なら湖面、陸なら湖面 + 0.6 m 以上) にする
	var near_lake := PackedByteArray()
	if not pools.is_empty():
		near_lake = _spread_lakes(pools, ceili(60.0 / (Geo.tile_size(z) / 256.0)))
	for i in 65536:
		var h := src[i * 3] * 256.0 + src[i * 3 + 1] + src[i * 3 + 2] / 256.0 - 32768.0
		var v: int
		var pool := pools[i] if not pools.is_empty() else 0
		if pool == 0 and not near_lake.is_empty():
			pool = near_lake[i]
		if pool == 1 or pool == 2:
			var lv := PanamaCanal.pool_level(pool)
			v = int(round((lv if river[i] else maxf(h, lv + 0.6)) * 100.0)) + (NA if river[i] else 0)
		elif pool == 255:
			v = int(round(maxf(h, 1.0) * 100.0))
		elif not canal.is_empty() and canal[i] != 0:
			v = NA
		elif pier[i] == 0 and (sea[i] or low[i]):
			# 高い川・湖は NA + 水面の高さ [cm]
			v = NA if sea[i] or lvt.is_empty() or lvt[i] < SEA_H else NA + mini(roundi(lvt[i] * 100.0), LAKE_END - NA - 1)
		elif h <= 0.0:
			v = fill if ice.is_empty() or ice[i] == 0 else int(ICE_H * 100.0)
		else:
			v = int(round(h * 100.0))
		out[i * 3] = (v >> 16) & 255
		out[i * 3 + 1] = (v >> 8) & 255
		out[i * 3 + 2] = v & 255
	img.set_data(256, 256, false, Image.FORMAT_RGB8, out)
	return true


## 防波堤・突堤 (VersaTiles z14 の pier_lines / pier_polygons、kind = breakwater / groyne) を、
## 地理院の形式の高さ画像 img (z14 のタイル 1 枚、256x256) の海 (値なし) に FILL_H の陸として描く。
## 標高の格子 (5〜8 m) より細い防波堤は高さタイルにも OpenStreetMap の海にも無いので、線を 2 画素の幅で塗る
## (海岸線の B スプラインで 1 画素の線は途切れる)。変えたら true
static func apply_breakwaters(img: Image, pbf: PackedByteArray) -> bool:
	if pbf.is_empty():
		return false
	if pbf.size() > 2 and pbf[0] == 0x1f and pbf[1] == 0x8b:
		pbf = pbf.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var is_bw := func(p): return p.get("kind", "") in ["breakwater", "groyne"]
	var mark := PackedByteArray()
	mark.resize(65536)
	mark.fill(0)
	var pl := Mvt.read_polygons(pbf, "pier_polygons")
	if not pl.features.is_empty():
		var r := rasterize(pl, 256, is_bw)
		for i in 65536:
			mark[i] |= r[i]
	var ll := Mvt.read_lines(pbf, "pier_lines")
	if not ll.features.is_empty():
		var k := 256.0 / float(ll.extent)
		for f in ll.features:
			if not is_bw.call(f.props):
				continue
			for line: PackedVector2Array in f.lines:
				for i in line.size() - 1:
					var a := line[i] * k
					var b := line[i + 1] * k
					var n := int(ceil(a.distance_to(b) * 2.0)) + 1
					for st in n + 1:
						var q := a.lerp(b, float(st) / n)
						for o in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(-0.5, 0.5), Vector2(0.5, 0.5)]:
							var x := int(floor(q.x + o.x))
							var y := int(floor(q.y + o.y))
							if x >= 0 and y >= 0 and x < 256 and y < 256:
								mark[y * 256 + x] = 1
	var data := img.get_data()
	var fill := int(round(FILL_H * 100.0))
	var changed := false
	for i in 65536:
		if mark[i] == 0 or data[i * 3] != 128 or data[i * 3 + 1] != 0 or data[i * 3 + 2] != 0:
			continue
		data[i * 3] = 0
		data[i * 3 + 1] = (fill >> 8) & 255
		data[i * 3 + 2] = fill & 255
		changed = true
	if changed:
		img.set_data(256, 256, false, Image.FORMAT_RGB8, data)
	return changed


## 水にする画素 (low) の水面の高さ: まわり LEVEL_R 画素の水の画素の高さの平均 (積分画像で)
static func _levels(low: PackedByteArray, hs: PackedFloat32Array) -> PackedFloat32Array:
	var sm := PackedFloat64Array()
	var cn := PackedInt32Array()
	sm.resize(257 * 257)
	cn.resize(257 * 257)
	for y in 256:
		var rs := 0.0
		var rc := 0
		for x in 256:
			var i := y * 256 + x
			if low[i] and hs[i] >= 0.0:
				rs += hs[i]
				rc += 1
			var j := (y + 1) * 257 + x + 1
			sm[j] = sm[j - 257] + rs
			cn[j] = cn[j - 257] + rc
	var out := PackedFloat32Array()
	out.resize(65536)
	for y in 256:
		var y0 := maxi(y - LEVEL_R, 0)
		var y1 := mini(y + LEVEL_R + 1, 256)
		for x in 256:
			var i := y * 256 + x
			if not low[i]:
				continue
			var x0 := maxi(x - LEVEL_R, 0)
			var x1 := mini(x + LEVEL_R + 1, 256)
			var c := cn[y1 * 257 + x1] - cn[y0 * 257 + x1] - cn[y1 * 257 + x0] + cn[y0 * 257 + x0]
			if c > 0:
				out[i] = (sm[y1 * 257 + x1] - sm[y0 * 257 + x1] - sm[y1 * 257 + x0] + sm[y0 * 257 + x0]) / c
	return out


## 川・湖・運河 (RIVER_CLASSES) を 256x256 に塗り、[川の画素, 海面の高さの水にする画素] を返す。hs: 画素の高さ [m] (海は負)。
## 高さは画素ごとでなく多角形 (タイルで切られた一切れ) ごとに見る: 一切れの 1/4 以上が RIVER_MAX_H より低ければ全部を水にする。
## 標高データは川の中にも高い画素 (SRTM の木・橋・古い地形。パナマ運河の 2016 年の新しい水路は 2000 年の地形では山) を含み、
## 画素ごとに見ると水路が途切れ途切れになる。
## 細い川 (平均の幅が 2 画素未満) は縁が通る画素も塗る (画素の中心で判定すると、点線のように切れる)
static func rivers(layer: Dictionary, hs: PackedFloat32Array, lines := {}) -> Array:
	var river := PackedByteArray()
	river.resize(65536)
	river.fill(0)
	var low := river.duplicate()
	var k := 256.0 / float(layer.extent)
	for f in layer.features:
		var pr: Dictionary = f.props
		if pr.get("brunnel", "") == "tunnel" or not pr.get("class", "") in RIVER_CLASSES or int(pr.get("intermittent", 0)) != 0:
			continue
		for poly in f.polys:
			var one := {features = [{props = pr, polys = [poly]}], extent = layer.extent}
			var m := rasterize(one, 256, func(_p): return true)
			# 平均の幅 = 2·面積 / 周の長さ [画素]
			var area := absf(Mvt._area(poly[0])) * k * k
			var per := 0.0
			var ring: PackedVector2Array = poly[0]
			for i in ring.size():
				per += ring[i].distance_to(ring[(i + 1) % ring.size()]) * k
			if per > 0.0 and 2.0 * area / per < 2.0:
				for r: PackedVector2Array in poly:
					_mark_edges(m, r, k)
			# 外周の外接四角の中だけ調べる (GDScript は 1 画素ごとが重い)
			var lo := Vector2(1e9, 1e9)
			var hi := Vector2(-1e9, -1e9)
			for q in ring:
				lo = lo.min(q * k)
				hi = hi.max(q * k)
			var x0 := clampi(int(lo.x) - 1, 0, 255)
			var x1 := clampi(int(hi.x) + 1, 0, 255)
			var y0 := clampi(int(lo.y) - 1, 0, 255)
			var y1 := clampi(int(hi.y) + 1, 0, 255)
			var n := 0
			var n_low := 0
			for y in range(y0, y1 + 1):
				for x in range(x0, x1 + 1):
					var i := y * 256 + x
					if m[i]:
						n += 1
						if hs[i] < RIVER_MAX_H:
							n_low += 1
			var all_low := n > 0 and n_low * 4 >= n
			for y in range(y0, y1 + 1):
				for x in range(x0, x1 + 1):
					var i := y * 256 + x
					if m[i]:
						river[i] = 1
						if all_low or hs[i] < RIVER_MAX_H:
							low[i] = 1
	# 橋・水門: OpenStreetMap の川の面は橋や水門の所で切れていることがある (地図によっては水門は陸)。
	# 川の中心線 (層 waterway の river・canal) は続いているので、川の面の近く (4 画素) を通る所を幅 3 画素の水にしてつなぐ
	if not lines.is_empty() and not lines.features.is_empty():
		var kl := 256.0 / float(lines.extent)
		var lm := PackedByteArray()
		lm.resize(65536)
		lm.fill(0)
		for f in lines.features:
			var pr: Dictionary = f.props
			if pr.get("brunnel", "") == "tunnel" or not pr.get("class", "") in ["river", "canal"]:
				continue
			for line: PackedVector2Array in f.lines:
				_mark_edges(lm, line, kl, false)
		for y in 256:
			for x in 256:
				var i := y * 256 + x
				if lm[i] == 0 or hs[i] >= RIVER_MAX_H:
					continue
				var near := false
				for oy in range(maxi(y - 4, 0), mini(y + 5, 256)):
					for ox in range(maxi(x - 4, 0), mini(x + 5, 256)):
						if river[oy * 256 + ox] and lm[oy * 256 + ox] == 0:
							near = true
							break
					if near:
						break
				if not near:
					continue
				for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var q: Vector2i = Vector2i(x, y) + o
					if q.x >= 0 and q.y >= 0 and q.x < 256 and q.y < 256 and hs[q.y * 256 + q.x] < RIVER_MAX_H:
						river[q.y * 256 + q.x] = 1
						low[q.y * 256 + q.x] = 1
	return [river, low]


## 湖の番号 (1, 2) を、番号の無い (0) 画素へ r 画素まで広げた地図 (0 = 近くに湖なし)
static func _spread_lakes(pools: PackedByteArray, r: int) -> PackedByteArray:
	var a := PackedByteArray()
	a.resize(65536)
	for i in 65536:
		a[i] = pools[i] if pools[i] == 1 or pools[i] == 2 else 0
	for it in r:
		var b := a.duplicate()
		var any := false
		for y in 256:
			for x in 256:
				var i := y * 256 + x
				if a[i] != 0 or pools[i] != 0:
					continue
				var v := 0
				if x > 0 and a[i - 1] != 0:
					v = a[i - 1]
				elif x < 255 and a[i + 1] != 0:
					v = a[i + 1]
				elif y > 0 and a[i - 256] != 0:
					v = a[i - 256]
				elif y < 255 and a[i + 256] != 0:
					v = a[i + 256]
				if v != 0:
					b[i] = v
					any = true
		a = b
		if not any:
			break
	return a


## 輪 ring (層の座標) の辺が通る画素をすべて 1 にする (4 方向につながるよう 1/4 画素ずつ進む)
static func _mark_edges(m: PackedByteArray, ring: PackedVector2Array, k: float, closed := true) -> void:
	var c := ring.size()
	for i in (c if closed else c - 1):
		var a := ring[i] * k
		var b := ring[(i + 1) % c] * k
		var steps := int(ceil(a.distance_to(b) * 4.0)) + 1
		for s in steps + 1:
			var p := a.lerp(b, float(s) / steps)
			var x := int(floor(p.x))
			var y := int(floor(p.y))
			if x >= 0 and y >= 0 and x < 256 and y < 256:
				m[y * 256 + x] = 1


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
