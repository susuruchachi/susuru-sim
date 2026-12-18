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
				var top := deck + lr * 0.14
				var p := Vector3(p2.x, 0, p2.y)
				# 上下線・上下 2 段で道が何本もある橋: 近くに立てた主塔があれば立てない
				var dup := false
				for o in m.tw:
					if (o as Vector3).distance_to(p) < 150.0:
						dup = true
				if dup:
					continue
				m.tw.append(p)
				# 上下線の真ん中に寄せるため、幅を広めに (片側 2 車線 × 2 + 中央)
				hw = maxf(hw, 14.0)
				for sg in [-1.0, 1.0]:
					_box(m, p + side * sg * (hw + 2.5), d, 3.0, 4.0, -20.0, top, TOWER)
				# 上の横梁と、床版の下の横梁
				_box(m, p, side, hw + 4.0, 3.0, top - 5.0, top - 1.0, TOWER)
				_box(m, p, side, hw + 4.0, 3.0, deck - DECK - 3.0, deck - DECK, TOWER)
				# 斜めのケーブル (細い板、片側 6 本ずつ)
				for sg in [-1.0, 1.0]:
					for c in 6:
						var off: float = (c + 1) * lr * 0.045
						var foot: Vector3 = p + d * off * sg
						var head := Vector3(p.x, top - 6.0 - c * 4.0, p.z)
						for sd in [-1.0, 1.0]:
							_cable(m, head + side * sd * (hw + 2.5), Vector3(foot.x, deck, foot.z) + side * sd * hw, TOWER)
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
