class_name Bridges
extends RefCounted
## 橋と高架の道路・鉄道。OpenStreetMap の道 (ベクトルタイルの transportation 層) のうち brunnel = bridge を立体にする。
## 橋の高さはデータに無いので推定する:
## - 陸の上 (高架): 地面 + 6 m × layer
## - 水の上: 岸からの距離 × 7% で上がり、道の種類ごとの上限 (高速道路は船が通れる 50 m) まで
## - 長い水の上 (500 m 超) の高速道路: 斜張橋とみなし、両側に主塔を立てる (横浜ベイブリッジ・鶴見つばさ橋など)

const WIDTH := {motorway = 11.0, trunk = 10.0, primary = 9.0, secondary = 8.0, tertiary = 7.0,
	minor = 6.0, service = 5.0, rail = 5.0, transit = 5.0}
const CLEAR := {motorway = 50.0, trunk = 50.0, primary = 20.0, secondary = 15.0, rail = 25.0, transit = 20.0}
const DECK := 2.2
const ASPHALT := Color(0.19, 0.19, 0.2)
const CONCRETE := Color(0.6, 0.6, 0.58)
const TOWER := Color(0.86, 0.87, 0.88)
const STEP := 15.0


## 地面の高さ: タイルの中は細かい格子 g (G x G)、外は粗い格子 cg (CG x CG, タイルの -1..2 の範囲)
class Ground:
	var g: PackedFloat32Array
	var cg: PackedFloat32Array
	var n: int
	var cn: int

	func at(uv: Vector2) -> float:
		if uv.x >= 0.0 and uv.y >= 0.0 and uv.x <= 1.0 and uv.y <= 1.0:
			return _bil(g, n, uv)
		return _bil(cg, cn, (uv + Vector2.ONE) / 3.0)

	static func _bil(a: PackedFloat32Array, m: int, uv: Vector2) -> float:
		var p := uv.clamp(Vector2.ZERO, Vector2.ONE) * (m - 1)
		var i := mini(int(p.x), m - 2)
		var j := mini(int(p.y), m - 2)
		var f := p - Vector2(i, j)
		return lerpf(lerpf(a[j * m + i], a[j * m + i + 1], f.x), lerpf(a[(j + 1) * m + i], a[(j + 1) * m + i + 1], f.x), f.y)


## 網の配列 (橋が無ければ [])。size = タイルの一辺 [m]
static func build(data: PackedByteArray, size: float, gr: Ground) -> Array:
	var layer := Mvt.read_lines(data, "transportation")
	var ext := float(layer.extent)
	var m := {v = PackedVector3Array(), n = PackedVector3Array(), c = PackedColorArray(), i = PackedInt32Array(), tw = []}
	for f in layer.features:
		var props: Dictionary = f.props
		if props.get("brunnel", "") != "bridge":
			continue
		var cls := str(props.get("class", ""))
		if not WIDTH.has(cls):
			continue
		var lay := maxi(int(props.get("layer", 1)), 1)
		for line in f.lines:
			_bridge(line, ext, size, gr, cls, lay, m)
	if m.v.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = m.v
	arr[Mesh.ARRAY_NORMAL] = m.n
	arr[Mesh.ARRAY_COLOR] = m.c
	arr[Mesh.ARRAY_INDEX] = m.i
	return arr


static func _bridge(line: PackedVector2Array, ext: float, size: float, gr: Ground, cls: String, lay: int, m: Dictionary) -> void:
	var k := size / ext
	# 細かく区切った点 (世界の m, タイルの角から) と、その地面
	var pts: Array[Vector2] = []
	for i in line.size() - 1:
		var a := line[i] * k
		var b := line[i + 1] * k
		var nseg := maxi(int(ceil(a.distance_to(b) / STEP)), 1)
		for s in nseg:
			pts.append(a.lerp(b, float(s) / nseg))
	pts.append(line[line.size() - 1] * k)
	var n := pts.size()
	if n < 2:
		return
	# タイルの中の部分だけ描く (となりのタイルと重ならない)
	var inside := false
	for p in pts:
		if p.x >= 0 and p.y >= 0 and p.x < size and p.y < size:
			inside = true
	if not inside:
		return
	var s := PackedFloat32Array()
	var gnd := PackedFloat32Array()
	s.resize(n)
	gnd.resize(n)
	for i in n:
		s[i] = 0.0 if i == 0 else s[i - 1] + pts[i].distance_to(pts[i - 1])
		gnd[i] = gr.at(pts[i] / size)
	var total := s[n - 1]
	# 端から先へまっすぐ延ばして岸を探す (橋がタイルの境をまたいでも高さがそろうように)
	var ext0 := _shore(pts[0], (pts[0] - pts[1]).normalized(), size, gr)
	var ext1 := _shore(pts[n - 1], (pts[n - 1] - pts[n - 2]).normalized(), size, gr)
	# 岸 (陸) からの距離
	var dl := PackedFloat32Array()
	dl.resize(n)
	var last := -ext0
	for i in n:
		if gnd[i] > 0.3:
			last = s[i]
		dl[i] = s[i] - last
	last = total + ext1
	for i in range(n - 1, -1, -1):
		if gnd[i] > 0.3:
			last = s[i]
		dl[i] = minf(dl[i], last - s[i])
	var cmax: float = CLEAR.get(cls, 10.0)
	var y := PackedFloat32Array()
	y.resize(n)
	for i in n:
		var g := maxf(gnd[i], 0.0)
		y[i] = maxf(g + 6.0 * lay, minf(cmax, 6.0 * lay + 0.07 * dl[i]))
	var hw: float = WIDTH[cls] * 0.5
	# 床版
	for i in n - 1:
		var a := Vector3(pts[i].x, y[i], pts[i].y)
		var b := Vector3(pts[i + 1].x, y[i + 1], pts[i + 1].y)
		var d := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var side := Vector3(-d.z, 0, d.x) * hw
		var up := Vector3(0, DECK, 0)
		# 少し重ねて、曲がり角のすき間を隠す
		var ov := d * 0.6
		var a0 := a - ov
		var b0 := b + ov
		_quad(m, a0 - side, a0 + side, b0 + side, b0 - side, Vector3.UP, ASPHALT)
		_quad(m, a0 - side - up, b0 - side - up, b0 + side - up, a0 + side - up, Vector3.DOWN, CONCRETE)
		_quad(m, a0 + side, a0 + side - up, b0 + side - up, b0 + side, side.normalized(), CONCRETE)
		_quad(m, a0 - side, b0 - side, b0 - side - up, a0 - side - up, -side.normalized(), CONCRETE)
	# 橋脚 (約 40 m ごと)
	var next := 20.0
	for i in n:
		if s[i] < next:
			continue
		next = s[i] + 40.0
		var g := gnd[i]
		var bottom := g if g > 0.3 else -20.0
		if y[i] - DECK - bottom < 3.0:
			continue
		var p := Vector3(pts[i].x, 0, pts[i].y)
		var j := mini(i + 1, n - 1)
		var d := Vector3(pts[j].x - pts[maxi(i - 1, 0)].x, 0, pts[j].y - pts[maxi(i - 1, 0)].y).normalized()
		_box(m, p, d, minf(hw * 1.2, 7.0), 1.4, bottom, y[i] - DECK, CONCRETE)
	# 主塔: 水の上が長い高速道路
	if cls == "motorway" or cls == "trunk":
		_towers(pts, s, gnd, y, ext0, ext1, hw, m)


## 水の上の区間ごとに、長ければ主塔を 2 本 (区間の 23% と 77%、横浜ベイブリッジの比)
static func _towers(pts: Array[Vector2], s: PackedFloat32Array, gnd: PackedFloat32Array, y: PackedFloat32Array,
		ext0: float, ext1: float, hw: float, m: Dictionary) -> void:
	var n := pts.size()
	var i := 0
	while i < n:
		if gnd[i] > 0.3:
			i += 1
			continue
		var j := i
		while j + 1 < n and gnd[j + 1] <= 0.3:
			j += 1
		var r0 := s[i] - (ext0 if i == 0 else 0.0)
		var r1 := s[j] + (ext1 if j == n - 1 else 0.0)
		var lr := r1 - r0
		if lr > 500.0 and lr < 5000.0:
			for f in [0.23, 0.77]:
				var at: float = r0 + lr * f
				if at < s[0] or at > s[n - 1]:
					continue
				var q := 0
				while q + 1 < n and s[q + 1] < at:
					q += 1
				var q1 := mini(q + 1, n - 1)
				var t := 0.0 if q1 == q else (at - s[q]) / (s[q1] - s[q])
				var p2: Vector2 = pts[q].lerp(pts[q1], t)
				var deck := lerpf(y[q], y[q1], t)
				var d := Vector3(pts[q1].x - pts[q].x, 0, pts[q1].y - pts[q].y).normalized()
				var side := Vector3(-d.z, 0, d.x)
				var p := Vector3(p2.x, 0, p2.y)
				# 上下線・上下 2 段で道が何本もある橋: 近くに立てた主塔があれば立てない
				var dup := false
				for o in m.tw:
					if (o as Vector3).distance_to(p) < 150.0:
						dup = true
				if dup:
					continue
				m.tw.append(p)
								# 水の上の長さで決まる乱数: 同じ橋の 2 本の塔 (別タイルでも) は同じ形になる
				var hsh := absi(hash(roundi(lr / 40.0)))
				# 短めの川の橋は多くが桁橋: 一部だけ斜張橋にする
				if lr < 1200.0 and hsh % 10 < 6:
					continue
				# 主塔の床版からの高さ: 実物は中央径間の 0.2〜0.25 倍、最大でも 150 m ほど
				# (ベイブリッジ 中央径間 460 m・海面から 172 m、つばさ橋 510 m・183 m)
				var span := lr * 0.54
				var above := clampf(span * (0.19 + 0.05 * float(hsh % 7) / 6.0), 35.0, 140.0)
				var top := deck + above
				hw = maxf(hw, 14.0)
				var shape := hsh / 10 % 4
				var heads: Array[Vector3] = _pylon(m, p, d, side, hw, deck, top, shape)
				# 斜めのケーブル (細い板、片側 6 本ずつ)
				var reach := minf(span * 0.42, above * 2.6)
				for sg in [-1.0, 1.0]:
					for c in 6:
						var off: float = (c + 1) / 6.0 * reach
						var foot: Vector3 = p + d * off * sg
						var dy := above * (0.08 + 0.05 * c)
						for sd in [-1.0, 1.0]:
							var h: Vector3 = heads[0 if sd < 0.0 else 1] - Vector3(0, dy, 0)
							var ft: Vector3 = Vector3(foot.x, deck, foot.z) + side * sd * (2.0 if shape == 3 else hw)
							_cable(m, h, ft, TOWER)
		i = j + 1


## p から向き dir に陸を探す (最大 2 km)。見つかった距離、無ければ 2000
static func _shore(p: Vector2, dir: Vector2, size: float, gr: Ground) -> float:
	if gr.at(p / size) > 0.3:
		return 0.0
	var dd := 30.0
	while dd < 2000.0:
		if gr.at((p + dir * dd) / size) > 0.3:
			return dd
		dd += 30.0
	return 2000.0


## 4 隅 (どの順でもよい) の四角。表 (Godot は時計回り) が nrm の向きになるように並べ直す
static func _quad(m: Dictionary, a: Vector3, b: Vector3, c: Vector3, d: Vector3, nrm: Vector3, col: Color) -> void:
	if (b - a).cross(c - a).dot(nrm) > 0.0:
		var t := b
		b = d
		d = t
	var v0: int = m.v.size()
	m.v.append_array([a, b, c, d])
	for _k in 4:
		m.n.append(nrm)
		m.c.append(col)
	m.i.append_array([v0, v0 + 1, v0 + 2, v0, v0 + 2, v0 + 3])


## 縦の箱: 中心 p (水平), 向き d の方へ半分の長さ hl, 横に半分の幅 hd, 高さ y0..y1
## 主塔を形ごとに作る。ケーブルを掛ける左右の頭の位置を返す
## shape 0: H 型 / 1: A 型 / 2: 逆 Y 型 / 3: 一本柱 (中央分離帯に立てる)
static func _pylon(m: Dictionary, p: Vector3, d: Vector3, side: Vector3, hw: float, deck: float, top: float, shape: int) -> Array[Vector3]:
	var leg := hw + 2.5
	var base := -20.0
	var under := deck - DECK
	match shape:
		1:
			var apex := Vector3(p.x, top, p.z)
			for sg in [-1.0, 1.0]:
				var foot: Vector3 = p + side * sg * (leg + 4.0) + Vector3(0, base, 0)
				_beam(m, foot, apex, d, 2.5)
			_box(m, p, side, leg + 4.0, 3.0, under - 3.0, under, TOWER)
			var r: Array[Vector3] = [apex + Vector3(0, -2, 0), apex + Vector3(0, -2, 0)]
			return r
		2:
			var fork := Vector3(p.x, deck + (top - deck) * 0.45, p.z)
			for sg in [-1.0, 1.0]:
				_beam(m, p + side * sg * (leg + 2.0) + Vector3(0, base, 0), fork, d, 2.5)
			_box(m, p, d, 3.0, 3.0, fork.y - 2.0, top, TOWER)
			_box(m, p, side, leg + 3.0, 3.0, under - 3.0, under, TOWER)
			var r: Array[Vector3] = [Vector3(p.x, top - 1.0, p.z), Vector3(p.x, top - 1.0, p.z)]
			return r
		3:
			_box(m, p, d, 3.5, 2.5, base, top, TOWER)
			_box(m, p, side, leg, 3.0, under - 3.0, under, TOWER)
			var r: Array[Vector3] = [Vector3(p.x, top - 1.0, p.z), Vector3(p.x, top - 1.0, p.z)]
			return r
		_:
			for sg in [-1.0, 1.0]:
				_box(m, p + side * sg * leg, d, 3.0, 4.0, base, top, TOWER)
			_box(m, p, side, leg + 1.5, 3.0, top - 5.0, top - 1.0, TOWER)
			_box(m, p, side, leg + 1.5, 3.0, under - 3.0, under, TOWER)
			var r: Array[Vector3] = [p - side * leg + Vector3(0, top, 0), p + side * leg + Vector3(0, top, 0)]
			return r


## a (下) から b (上) への斜めの角柱。d は橋の向き、hs は太さの半分
static func _beam(m: Dictionary, a: Vector3, b: Vector3, d: Vector3, hs: float) -> void:
	var ax := (b - a).normalized()
	var u := d - ax * d.dot(ax)
	u = u.normalized() * hs
	var v := ax.cross(u).normalized() * hs
	var c: Array[Vector3] = [-u - v, u - v, u + v, -u + v]
	for e in 4:
		var c0 := c[e]
		var c1 := c[(e + 1) % 4]
		var nrm := (c0 + c1).normalized()
		_quad(m, a + c0, a + c1, b + c1, b + c0, nrm, TOWER)


static func _box(m: Dictionary, p: Vector3, d: Vector3, hl: float, hd: float, y0: float, y1: float, col: Color) -> void:
	var s := Vector3(-d.z, 0, d.x)
	var c: Array[Vector3] = []
	for k in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		c.append(p + d * hl * k.x + s * hd * k.y)
	var lo := Vector3(0, y0, 0)
	var hi := Vector3(0, y1, 0)
	for e in 4:
		var a := c[e]
		var b := c[(e + 1) % 4]
		var nrm := ((a + b) * 0.5 - p).normalized()
		_quad(m, a + lo, b + lo, b + hi, a + hi, nrm, col)
	_quad(m, c[0] + hi, c[1] + hi, c[2] + hi, c[3] + hi, Vector3.UP, col)


static func _cable(m: Dictionary, a: Vector3, b: Vector3, col: Color) -> void:
	var d := (b - a).normalized()
	var s := d.cross(Vector3.UP).normalized() * 0.25
	var nrm := s.cross(d).normalized()
	_quad(m, a - s, a + s, b + s, b - s, nrm, col)
	_quad(m, a - s, a + s, b + s, b - s, -nrm, col)
