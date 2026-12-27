class_name BodyShape
extends RefCounted
## 岩の天体の地面の形。高さ = 本物の地形 (探査機のレーザー高度計などの地図) + それより細かい起伏 + クレーター。
## 細かい起伏とクレーターは作り物だが、場所ごとに決まっていて、いつ行っても同じ形になる。
## 別スレッドから呼ぶので、作ったあとは書き換えない。

const N := 32                    # 1 枚の網の目の数

var b: Solar.Body
var w := 0
var h := 0
var dem := PackedFloat32Array()
var noise := FastNoiseLite.new()
var amp := 0.0
var finest := 12                 # いちばん細かい段
var seed_ := 0
var image: Image                 # 全体の写真 (小さくしていないもの)
var ready := false


func _init(body: Solar.Body) -> void:
	b = body
	seed_ = hash(b.id)
	finest = clampi(ceili(log(PI * b.r / maxf(48.0, 0.0)) / log(2.0)), 2, 18)
	if b.r < 20000.0:
		finest = clampi(ceili(log(PI * b.r / 24.0) / log(2.0)), 2, 12)


## ファイルを読む (別スレッドで)
func load_files() -> void:
	image = read_map(b.map)
	var span := PI * b.r / 12.0       # 起伏のいちばん大きなうねり [m]
	if b.hgt != "":
		var im := Image.new()
		if im.load_png_from_buffer(FileAccess.get_file_as_bytes("res://assets/solar/%s.hgt" % b.hgt)) == OK:
			im.convert(Image.FORMAT_RGB8)
			w = im.get_width()
			h = im.get_height()
			var m: Array = (load("res://assets/solar/heights.json") as JSON).data[b.hgt]
			var d := im.get_data()
			dem.resize(w * h)
			for i in w * h:
				dem[i] = (d[i * 3] * 256 + d[i * 3 + 1]) * float(m[0]) + float(m[1])
			span = PI * b.r / h * 2.0
	noise.seed = seed_ & 0xffff
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.frequency = 1.0 / span
	noise.fractal_octaves = clampi(ceili(log(span / 5.0) / log(2.0)), 2, 13)
	noise.fractal_gain = 0.52
	amp = span * b.rough
	ready = true


static func read_map(nm: String) -> Image:
	var im := Image.new()
	if im.load_jpg_from_buffer(FileAccess.get_file_as_bytes("res://assets/solar/%s.map" % nm)) != OK:
		return Image.create(4, 2, false, Image.FORMAT_RGB8)
	im.convert(Image.FORMAT_RGB8)
	im.generate_mipmaps()
	return im


## 滑らかに補った地図の高さ (3 次の補間)
func _dem(u: float, v: float) -> float:
	if w == 0:
		return 0.0
	var x := u * w - 0.5
	var y := clampf(v * h - 0.5, 0.0, h - 1.0)
	var i := floori(x)
	var j := floori(y)
	var f := x - i
	var g := y - j
	var a0 := ((-0.5 * f + 1.0) * f - 0.5) * f
	var a1 := (1.5 * f - 2.5) * f * f + 1.0
	var a2 := ((-1.5 * f + 2.0) * f + 0.5) * f
	var a3 := (0.5 * f - 0.5) * f * f
	var i0 := posmod(i - 1, w)
	var i1 := posmod(i, w)
	var i2 := posmod(i + 1, w)
	var i3 := posmod(i + 2, w)
	var s := 0.0
	for k in 4:
		var c: float
		match k:
			0: c = ((-0.5 * g + 1.0) * g - 0.5) * g
			1: c = (1.5 * g - 2.5) * g * g + 1.0
			2: c = ((-1.5 * g + 2.0) * g + 0.5) * g
			_: c = (0.5 * g - 0.5) * g * g
		var o := clampi(j - 1 + k, 0, h - 1) * w
		s += c * (dem[o + i0] * a0 + dem[o + i1] * a1 + dem[o + i2] * a2 + dem[o + i3] * a3)
	return s


## クレーターを除いた高さ [m]。u, v: 地図の上の割合 (左上が 180° W, 北極)
func base(u: float, v: float) -> float:
	var la := (0.5 - v) * PI
	var lo := (u - 0.5) * TAU
	var cl := cos(la)
	var dx := cl * cos(lo)
	var dy := cl * sin(lo)
	var dz := sin(la)
	var r := b.r
	var e := 0.0
	if b.shape != Vector3.ZERO:
		var s := b.shape
		e = 1.0 / sqrt(dx * dx / (s.x * s.x) + dy * dy / (s.y * s.y) + dz * dz / (s.z * s.z))
		if b.neck > 0.0:
			var q := (e * dx + 0.12 * s.x) / (0.3 * s.x)
			e *= 1.0 - b.neck * exp(-q * q) * (0.6 + 0.4 * dz)
		e -= r
	return e + _dem(u, v) + noise.get_noise_3d(dx * r, dy * r, dz * r) * amp


static func _rand(a: int) -> float:
	a = (a ^ (a >> 15)) * 0x2c1b3c6d & 0xffffffff
	a = (a ^ (a >> 12)) * 0x297a2d39 & 0xffffffff
	return float((a ^ (a >> 15)) & 0xffffff) / 16777216.0


## 範囲 (u0, v0) から (u1, v1) にかかるクレーター: [u, v, 半径 m, 深さ m, u 1 あたりの m] を大きい順に
func craters(u0: float, v0: float, u1: float, v1: float, fine: float) -> Array:
	var out := []
	if b.craters <= 0.0:
		return out
	var side := PI * b.r
	var z := maxi(ceili(log(side * 0.2 / b.crater_r) / log(2.0)), 1)
	while z < 20:
		var s := side / (1 << z)
		if s * 0.2 < fine:
			break
		var n := 1 << z
		for ty in range(maxi(floori(v0 * n - 0.4), 0), mini(floori(v1 * n + 0.4), n - 1) + 1):
			var cl := maxf(cos((0.5 - (ty + 0.5) / n) * PI), 0.02)
			var m := 0.4 / cl
			for tx in range(floori(u0 * 2 * n - m), floori(u1 * 2 * n + m) + 1):
				var key := hash(Vector4i(z, posmod(tx, 2 * n), ty, seed_))
				for k in 2:
					var q := (key + k * 7919) & 0xffffffff
					if _rand(q) > b.craters * cl:
						continue
					var rr := _rand(q + 1)
					var rad := s * (0.06 + 0.14 * rr * rr)
					if rad > b.crater_r:
						continue
					var cu := (tx + _rand(q + 2)) / (2.0 * n)
					var cv := (ty + _rand(q + 3)) / n
					var per_u := TAU * b.r * maxf(cos((0.5 - cv) * PI), 0.02)
					if cu + rad * 2.0 / per_u < u0 or cu - rad * 2.0 / per_u > u1 or cv + rad * 2.0 / side < v0 or cv - rad * 2.0 / side > v1:
						continue
					# 古いものほど浅い
					var fresh := _rand(q + 4)
					out.append([cu, cv, rad, rad * (0.06 + 0.3 * fresh * fresh * fresh), per_u])
		z += 1
	return out


## くぼ地の形。t = 中心からの距離 ÷ 半径
static func bowl(t: float) -> float:
	if t >= 2.0:
		return 0.0
	if t < 1.0:
		return t * t * 1.22 - 1.0
	var q := 2.0 - t
	return 0.22 * q * q * q


## 1 点の高さ [m] (網がまだ無い所)
func height(u: float, v: float) -> float:
	var y := base(u, v)
	var side := PI * b.r
	for c: Array in craters(u, v, u, v, 1.5):
		var a: float = (u - c[0]) * c[4]
		var d: float = (v - c[1]) * side
		y += bowl(sqrt(a * a + d * d) / c[2]) * c[3]
	return y


## 地図の 1 枚 (z, x, y) の網。[頂点の配列, 高さ, 中心 (64 bit), 大きさの球の半径, 石の置き場]
func chunk(z: int, tx: int, ty: int) -> Array:
	var n := 1 << z
	var side := PI * b.r
	var du := 1.0 / (2.0 * n) / N
	var dv := 1.0 / n / N
	var u0 := tx / (2.0 * n)
	var v0 := float(ty) / n
	var W := N + 3
	var hs := PackedFloat64Array()
	hs.resize(W * W)
	for j in W:
		for i in W:
			hs[j * W + i] = base(u0 + (i - 1) * du, v0 + (j - 1) * dv)
	var cell := side / n / N
	for c: Array in craters(u0 - du, v0 - dv, u0 + du * (N + 1), v0 + dv * (N + 1), cell * 1.6):
		var ru: float = c[2] * 2.0 / c[4]
		var rv: float = c[2] * 2.0 / side
		var j1 := mini(ceili((c[1] + rv - v0) / dv) + 1, W - 1)
		var i1 := mini(ceili((c[0] + ru - u0) / du) + 1, W - 1)
		for j in range(maxi(floori((c[1] - rv - v0) / dv) + 1, 0), j1 + 1):
			var d: float = (v0 + (j - 1) * dv - c[1]) * side
			for i in range(maxi(floori((c[0] - ru - u0) / du) + 1, 0), i1 + 1):
				var a: float = (u0 + (i - 1) * du - c[0]) * c[4]
				hs[j * W + i] += bowl(sqrt(a * a + d * d) / c[2]) * c[3]
	# 位置: 天体の座標 (Z = 北極) で、中心との差
	var um := u0 + du * N * 0.5
	var vm := v0 + dv * N * 0.5
	var mid := point(um, vm, hs[(N / 2 + 1) * W + N / 2 + 1])
	var pos := PackedVector3Array()
	pos.resize(W * W)
	var far := 0.0
	for j in W:
		var la := clampf((0.5 - v0 - (j - 1) * dv), -0.5, 0.5) * PI
		var cl := cos(la)
		var sl := sin(la)
		for i in W:
			var lo := (u0 + (i - 1) * du - 0.5) * TAU
			var r := b.r + hs[j * W + i]
			var p := Vector3(r * cl * cos(lo) - mid[0], r * cl * sin(lo) - mid[1], r * sl - mid[2])
			pos[j * W + i] = p
			far = maxf(far, p.length_squared())
	var up := Vector3(mid[0], mid[1], mid[2]).normalized()
	var V := N + 1
	var vert := PackedVector3Array()
	var nor := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var hh := PackedFloat32Array()
	hh.resize(V * V)
	for j in V:
		for i in V:
			var k := (j + 1) * W + i + 1
			vert.append(pos[k])
			var q := (pos[k + 1] - pos[k - 1]).cross(pos[k - W] - pos[k + W])
			nor.append(q.normalized() if q.length_squared() > 0.0 else up)
			uv.append(Vector2(float(i) / N, float(j) / N))
			hh[j * V + i] = hs[k]
	for j in N:
		for i in N:
			var a := j * V + i
			idx.append_array(PackedInt32Array([a, a + 1, a + V + 1, a, a + V + 1, a + V]))
	# 隣の粗い網とのすき間を隠す、縁のスカート
	var deep := cell * 1.5
	var ring := PackedInt32Array()
	for i in N:
		ring.append(i)
	for j in N:
		ring.append(j * V + N)
	for i in N:
		ring.append(N * V + N - i)
	for j in N:
		ring.append((N - j) * V)
	var s0 := vert.size()
	for k in ring:
		vert.append(vert[k] - up * deep)
		nor.append(nor[k])
		uv.append(uv[k])
	for i in ring.size():
		var j := (i + 1) % ring.size()
		idx.append_array(PackedInt32Array([ring[i], s0 + i, s0 + j, ring[i], s0 + j, ring[j]]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vert
	arr[Mesh.ARRAY_NORMAL] = nor
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	# 足もとの石
	var rocks: Array[Transform3D] = []
	if side / n < 260.0 and z >= finest - 1:
		var key := hash(Vector4i(z, tx, ty, seed_ + 5))
		var many := 46 if z == finest else 14
		for i in many:
			var a := _rand(key + i * 5)
			var c := _rand(key + i * 5 + 1)
			var e := _rand(key + i * 5 + 2)
			var s := side / n * lerpf(0.0016, 0.012, e * e * e * e * e)
			var i0 := int(a * N)
			var j0 := int(c * N)
			var at := vert[j0 * V + i0].lerp(vert[(j0 + 1) * V + i0 + 1], a * N - i0)
			var ax := Vector3(_rand(key + i * 5 + 3) - 0.5, _rand(key + i * 5 + 4) - 0.5, e - 0.5).normalized()
			rocks.append(Transform3D(Basis(ax, a * 40.0) * Basis.from_scale(Vector3(s, s * (0.6 + 0.3 * c), s * (0.7 + 0.4 * a))), at))
	return [arr, hh, mid, sqrt(far), rocks]


func point(u: float, v: float, y: float) -> PackedFloat64Array:
	var la := (0.5 - v) * PI
	var lo := (u - 0.5) * TAU
	var r := b.r + y
	return PackedFloat64Array([r * cos(la) * cos(lo), r * cos(la) * sin(lo), r * sin(la)])
