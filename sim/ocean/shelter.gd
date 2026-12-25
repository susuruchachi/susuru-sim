class_name Shelter
extends Node
## 防波堤・岸に囲まれた水 (港の中、川、運河) の波を弱める割合の地図。船のまわり N x N の格子で求める。
##   R: 風浪の割合。風上の水の広がり (吹送距離 F) から、吹送距離の限られた風浪 Hs ∝ √F (JONSWAP) で F_REF に対する比。
##      吹送距離が短いと周期も短い (Tp ∝ F^0.33) ので、Ocean は長い成分ほど大きく弱める (港の中は短く尖った波だけ残る)。
##   G: うねりの割合。うねりの来る向き ±45° から外海が見通せる割合を、ぼかして回折 (防波堤の口から回り込む) を表す。
## 陸は地形 (Terrain.height_at > 0)、防波堤・桟橋は VersaTiles (OpenStreetMap, Shortbread 形式) の pier 層。

const N := 128
## 格子の幅 [m] (全体で 6.4 km)
const CELL := 50.0
## 外海とみなす吹送距離 [m]
const F_REF := 6000.0
## 防波堤 (man_made=breakwater/groyne/pier) のタイル。z14 まで。CORS 可
const VT_URL := "https://tiles.versatiles.org/tiles/osm/14/{x}/{y}"
const VT_Z := 14
## 港の奥でも残るうねりの割合 (嵐のときの長周期の揺れ: 周期の長い波ほど回り込み、岸壁で反射して港の中に溜まる)
const G_MIN := 0.1
## 作り直す間隔 [s] (地形のタイルが届くと陸が増えるので)
const REFRESH := 20.0

var terrain: Terrain
var ocean: Ocean
## 格子の中心にするもの (船)
var target: Node3D

## 最後に作った地図: 北西の角 (x, z) と、R, G (N*N*2)
var origin := Vector2.ZERO
var valid := false
var _rg := PackedFloat32Array()
var _img: Image
var _tex: ImageTexture

## 作っている途中: 0 = 休み, 1 = 陸を読む, 2 = 計算を始める, 3 = 別のスレッドで計算中
var _phase := 0
var _row := 0
var _land := PackedByteArray()
var _b_origin := Vector2.ZERO
var _b_wind := 0.0
var _b_swell := 0.0
var _age := 0.0
## 防波堤: タイル "x/y" → 線 (世界の x, z) の配列。null = 取得中
var _piers := {}
var _pier_dirty := false


func _process(delta: float) -> void:
	if terrain == null or ocean == null or target == null or not is_instance_valid(target):
		return
	_age += delta
	match _phase:
		0:
			if not Flight.rush and _needs_rebuild():
				_start()
		1:
			_read_land()
		2:
			_compute_async()


func _needs_rebuild() -> bool:
	if not valid:
		return true
	var c := origin + Vector2.ONE * (N * CELL * 0.5)
	var p := Vector2(target.global_position.x, target.global_position.z)
	if (p - c).length() > N * CELL * 0.2:
		return true
	if absf(angle_difference(deg_to_rad(_b_wind), deg_to_rad(ocean.wind_dir_deg))) > 0.09 \
			or absf(angle_difference(deg_to_rad(_b_swell), deg_to_rad(ocean.swell_dir_deg))) > 0.09:
		return true
	return _age > REFRESH or (_pier_dirty and _age > 2.0)


func _start() -> void:
	var p := Vector2(target.global_position.x, target.global_position.z)
	_b_origin = (p / CELL).round() * CELL - Vector2.ONE * (N * CELL * 0.5)
	_b_wind = ocean.wind_dir_deg
	_b_swell = ocean.swell_dir_deg
	_age = 0.0
	_pier_dirty = false
	_land.resize(N * N)
	_land.fill(0)
	_row = 0
	_fetch_piers()
	_phase = 1


## 陸の格子を数行ずつ読む (height_at は重いので数フレームに分ける)
func _read_land() -> void:
	var rows := 4
	for j in range(_row, mini(_row + rows, N)):
		for i in N:
			var h := terrain.height_at(Vector3(_b_origin.x + (i + 0.5) * CELL, 0.0, _b_origin.y + (j + 0.5) * CELL))
			if h > 0.0:
				_land[j * N + i] = 1
	_row += rows
	if _row >= N:
		_draw_piers()
		_phase = 2


## 1 フレームに 1 つの向きを計算する
const WIND_SPREAD: Array[float] = [-40.0, -20.0, 0.0, 20.0, 40.0]
const WIND_W: Array[float] = [0.5, 1.0, 1.2, 1.0, 0.5]
const SWELL_SPREAD: Array[float] = [-45.0, -30.0, -15.0, 0.0, 15.0, 30.0, 45.0]

## 向きごとの計算とぼかしは重い (GDScript で数百万回のループ) ので別のスレッドで行い、終わったら反映する
## (前は 1 フレームに 1 向き + 最後のぼかしを 1 フレームでしていて、数百 ms 止まることがあった)
func _compute_async() -> void:
	_phase = 3
	var land := _land.duplicate()
	var wind := _b_wind
	var swell := _b_swell
	WorkerThreadPool.add_task(func():
		var rg := Shelter.compute(land, wind, swell)
		_apply.call_deferred(rg))


static func compute(land: PackedByteArray, wind: float, swell: float) -> PackedFloat32Array:
	var acc_r := PackedFloat32Array()
	var acc_g := PackedFloat32Array()
	acc_r.resize(N * N)
	acc_g.resize(N * N)
	var w_r := 0.0
	var w_g := 0.0
	for di in WIND_SPREAD.size():
		var f := _sweep(land, deg_to_rad(wind + WIND_SPREAD[di]), true)
		var w: float = WIND_W[di]
		for k in N * N:
			acc_r[k] += w * sqrt(f[k] / F_REF)
		w_r += w
	for a: float in SWELL_SPREAD:
		var e := _sweep(land, deg_to_rad(swell + a), false)
		var w := pow(cos(deg_to_rad(a)), 2.0)
		for k in N * N:
			acc_g[k] += w * e[k]
		w_g += w
	var r := PackedFloat32Array()
	var g := PackedFloat32Array()
	r.resize(N * N)
	g.resize(N * N)
	for k in N * N:
		r[k] = acc_r[k] / maxf(w_r, 1e-6)
		g[k] = acc_g[k] / maxf(w_g, 1e-6)
	# 回折: うねりは波長 (100〜250 m) ほど回り込むので広くぼかす。風浪は少しだけ
	# 防波堤の口から入った波は港の奥へ広がりながら弱まる (回折係数 0.1〜0.3 程度): 広くぼかした値の半分を下限にする
	var r_wide := _blur(r, 8)
	var g_wide := _blur(g, 8)
	r = _blur(r, 1)
	g = _blur(g, 3)
	var rg := PackedFloat32Array()
	rg.resize(N * N * 2)
	# 格子の端 8 マスで 1 (外海) へなめらかにつなぐ (格子の外は弱めない)
	for j in N:
		for i in N:
			var k := j * N + i
			var e := clampf(minf(minf(i, j), minf(N - 1 - i, N - 1 - j)) / 8.0, 0.0, 1.0)
			rg[k * 2] = lerpf(1.0, clampf(maxf(r[k], 0.5 * r_wide[k]), 0.0, 1.0), e)
			rg[k * 2 + 1] = lerpf(1.0, clampf(maxf(maxf(g[k], 0.5 * g_wide[k]), G_MIN), 0.0, 1.0), e)
	return rg


## 進む向き ang (ワールドの x, z の角度) の波について、各格子の上流の値を流し込む。
## fetch: 風上の水の長さ [m] (陸で 0 から、F_REF で頭打ち。格子の外 = 外海 = F_REF)
## そうでなければ外海が見通せるか (陸で 0、格子の外で 1。補間で少しずつにじむ)
static func _sweep(land: PackedByteArray, ang: float, fetch: bool) -> PackedFloat32Array:
	var v := PackedFloat32Array()
	v.resize(N * N)
	var d := Vector2(cos(ang), sin(ang))
	var open := F_REF if fetch else 1.0
	var by_col := absf(d.x) >= absf(d.y)
	var major := d.x if by_col else d.y
	var s := 1 if major > 0.0 else -1
	var slope := (d.y if by_col else d.x) / absf(major)
	var step := CELL / absf(major)
	for a in N:
		var ma := a if s > 0 else N - 1 - a
		var up := ma - s
		for b in N:
			var k := b * N + ma if by_col else ma * N + b
			if land[k]:
				v[k] = 0.0
				continue
			var ub := b - slope
			var u: float
			if up < 0 or up >= N or ub < 0.0 or ub > N - 1:
				u = open
			else:
				var b0 := mini(int(ub), N - 2)
				var t := ub - b0
				var k0 := b0 * N + up if by_col else up * N + b0
				var k1 := k0 + (N if by_col else 1)
				u = v[k0] + (v[k1] - v[k0]) * t
			v[k] = minf(u + step, F_REF) if fetch else u
	return v


func _apply(rg: PackedFloat32Array) -> void:
	if not is_inside_tree():
		return
	_rg = rg
	_img = Image.create_from_data(N, N, false, Image.FORMAT_RG8, _to_rg8(rg))
	if _tex == null:
		_tex = ImageTexture.create_from_image(_img)
	else:
		_tex.update(_img)
	origin = _b_origin
	valid = true
	_phase = 0
	ocean.set_shelter(self, _tex, Vector4(origin.x, origin.y, 1.0 / (N * CELL), 1.0))


static func _to_rg8(rg: PackedFloat32Array) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(rg.size())
	for k in rg.size():
		b[k] = int(roundf(rg[k] * 255.0))
	return b


## (半径 rad マスの箱で) ぼかす。2 回かけて三角形に近い形にする
static func _blur(src: PackedFloat32Array, rad: int) -> PackedFloat32Array:
	var a := src
	for pass_i in 2:
		var h := PackedFloat32Array()
		h.resize(N * N)
		for j in N:
			for i in N:
				var s := 0.0
				var c := 0
				for o in range(-rad, rad + 1):
					var x := i + o
					if x >= 0 and x < N:
						s += a[j * N + x]
						c += 1
				h[j * N + i] = s / c
		var o2 := PackedFloat32Array()
		o2.resize(N * N)
		for j in N:
			for i in N:
				var s := 0.0
				var c := 0
				for o in range(-rad, rad + 1):
					var y := j + o
					if y >= 0 and y < N:
						s += h[y * N + i]
						c += 1
				o2[j * N + i] = s / c
		a = o2
	return a


## 点 (x, z) の (R, G)。地図の外は (1, 1)
func at(x: float, z: float) -> Vector2:
	if not valid:
		return Vector2.ONE
	var fx := (x - origin.x) / CELL - 0.5
	var fz := (z - origin.y) / CELL - 0.5
	if fx < 0.0 or fz < 0.0 or fx >= N - 1 or fz >= N - 1:
		return Vector2.ONE
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var k := (j * N + i) * 2
	var k2 := k + N * 2
	return Vector2(
		lerpf(lerpf(_rg[k], _rg[k + 2], tx), lerpf(_rg[k2], _rg[k2 + 2], tx), tz),
		lerpf(lerpf(_rg[k + 1], _rg[k + 3], tx), lerpf(_rg[k2 + 1], _rg[k2 + 3], tx), tz))


## 格子にかかる z14 のタイルの防波堤を取る (取ったものは覚えておく)
func _fetch_piers() -> void:
	if terrain.fetcher == null:
		return
	var a := Geo.tile_at(VT_Z, Vector3(_b_origin.x, 0.0, _b_origin.y))
	var b := Geo.tile_at(VT_Z, Vector3(_b_origin.x + N * CELL, 0.0, _b_origin.y + N * CELL))
	for ty in range(int(a.y), int(b.y) + 1):
		for tx in range(int(a.x), int(b.x) + 1):
			var key := "%d/%d" % [tx, ty]
			if _piers.has(key):
				continue
			_piers[key] = null
			var url := VT_URL.replace("{x}", str(tx)).replace("{y}", str(ty))
			terrain.fetcher.fetch([url], ["vt/%d/%d/%d.pbf" % [VT_Z, tx, ty]], func(body: PackedByteArray, _i: int):
				_piers[key] = _read_piers(body, tx, ty)
				_pier_dirty = true)


func _read_piers(body: PackedByteArray, tx: int, ty: int) -> Array:
	var out: Array = []
	if body.is_empty():
		return out
	if body.size() > 2 and body[0] == 0x1f and body[1] == 0x8b:
		body = body.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var o := Geo.tile_origin(VT_Z, tx, ty)
	var sz := Geo.tile_size(VT_Z)
	var pl := Mvt.read_polygons(body, "pier_polygons")
	if not pl.features.is_empty():
		var k := sz / float(pl.extent)
		for f in pl.features:
			for poly in f.polys:
				for ring: PackedVector2Array in poly:
					var w := PackedVector2Array()
					for q in ring:
						w.append(Vector2(o.x, o.z) + q * k)
					if w.size() > 1:
						w.append(w[0])
					out.append(w)
	var ll := Mvt.read_lines(body, "pier_lines")
	if not ll.features.is_empty():
		var k := sz / float(ll.extent)
		for f in ll.features:
			for line: PackedVector2Array in f.lines:
				var w := PackedVector2Array()
				for q in line:
					w.append(Vector2(o.x, o.z) + q * k)
				out.append(w)
	return out


## 防波堤の線が通るマスを陸にする (細い防波堤もすき間なく塞ぐよう、半マスごとに印を付ける)
func _draw_piers() -> void:
	for lines in _piers.values():
		if lines == null:
			continue
		for w: PackedVector2Array in lines:
			for i in w.size() - 1:
				var a := (w[i] - _b_origin) / CELL
				var b := (w[i + 1] - _b_origin) / CELL
				var n := int(ceil(a.distance_to(b) * 2.0)) + 1
				for s in n + 1:
					var p := a.lerp(b, float(s) / n)
					var x := int(floor(p.x))
					var y := int(floor(p.y))
					if x >= 0 and y >= 0 and x < N and y < N:
						_land[y * N + x] = 1


## 原点が移った (計算中の格子の位置 _b_origin も直す)
func geo_rebase(sh: Geo.Shift) -> void:
	origin = sh.v2(origin)
	_b_origin = sh.v2(_b_origin)
	for lines in _piers.values():
		if lines != null:
			for i in lines.size():
				lines[i] = sh.arr(lines[i])
	if valid:
		ocean.set_shelter(self, _tex, Vector4(origin.x, origin.y, 1.0 / (N * CELL), 1.0))
