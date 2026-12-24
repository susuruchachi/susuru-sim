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
## 道の種類ごとの桁の厚み [m] (幅の狭い道ほど薄い)。無いものは 1.0
const THICK := {motorway = 2.0, trunk = 1.9, primary = 1.6, secondary = 1.4, tertiary = 1.2, rail = 1.6, transit = 1.5}
## 橋脚の間隔 [m]: 陸の上の高架 / 水の上
const PIER_LAND := 40.0
const PIER_WATER := 65.0
const ASPHALT := Color(0.19, 0.19, 0.2)
const CONCRETE := Color(0.6, 0.6, 0.58)
const TOWER := Color(0.86, 0.87, 0.88)
const STEP := 15.0
## 本物の橋 (PLATEAU) がある所: これより短い重なりは下をくぐる・上をまたぐ別の道とみなす [m]
const REAL_MIN := 45.0
## 本物の橋の端から、推定の高さへ戻していく長さ [m]
const REAL_BLEND := 250.0
## 有名な橋 (地図の名前で見分ける)。span: 中央径間 m、n: 塔の数、t: 0 斜張橋 / 1 吊り橋、
## top: 塔の海面からの高さ、shape: _pylon の形
## at: 塔の本当の位置 [緯度, 経度] (PLATEAU の立体から測った)。PLATEAU の斜張橋にはケーブルが入っていないので、
## 位置の分かる塔には、本物の橋が出ているときもケーブルだけは描く (_real_towers)。one_plane: ケーブルが中央の 1 面だけ
const FAMOUS := {
	"横浜ベイブリッジ": {span = 460.0, n = 2, t = 0, top = 176.0, shape = 0,
		at = [[35.456491, 139.675218], [35.452846, 139.672801]]},
	"鶴見つばさ橋": {span = 510.0, n = 2, t = 0, top = 183.0, shape = 2, one_plane = true,
		at = [[35.470940, 139.696684], [35.473135, 139.701623]]},
	"レインボーブリッジ": {span = 570.0, n = 2, t = 1, top = 127.0, shape = 4,
		at = [[35.635671, 139.765986], [35.637472, 139.760333]]},
	"明石海峡大橋": {span = 1991.0, n = 2, t = 1, top = 298.0, shape = 4},
	"多々羅大橋": {span = 890.0, n = 2, t = 0, top = 220.0, shape = 2},
	"名港中央大橋": {span = 590.0, n = 2, t = 0, top = 195.0, shape = 1},
	# 首都高 6 号向島線・荒川と中川の間。一面吊りの S 字斜張橋、塔 2 本 (65 m / 29 m)、最大支間 220 m
	"かつしかハープ橋": {span = 220.0, n = 2, t = 0, top = 0.0, above = [65.0, 29.0], shape = 3},
	"白鳥大橋": {span = 720.0, n = 2, t = 1, top = 140.0, shape = 4},
}


## 地面の高さ: タイルの中は細かい格子 g (G x G)、外は粗い格子 cg (CG x CG, タイルの -1..2 の範囲)
class Ground:
	var g: PackedFloat32Array
	var cg: PackedFloat32Array
	var n: int
	var cn: int
	## パナマ運河の航路と閘門 (PanamaCanal.bridge_info)
	var canal := {}
	## 本物の橋がある所 (PlateauBridges.cells)
	var real := {}
	## z14 のタイルの番号
	var tile := Vector2i.ZERO

	## 緯度経度 → タイルの中の位置 [m]
	func local(lat: float, lon: float, size: float) -> Vector2:
		var k := float(1 << Buildings.Z)
		var a := deg_to_rad(lat)
		return Vector2((lon + 180.0) / 360.0 * k - tile.x, (1.0 - log(tan(a) + 1.0 / cos(a)) / PI) * 0.5 * k - tile.y) * size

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
	var m := {v = PackedVector3Array(), n = PackedVector3Array(), c = PackedColorArray(), k = PackedFloat32Array(), id = 0.0, i = PackedInt32Array(), tw = [], named = [], piers = [], spans = []}
	var names := Mvt.read_lines(data, "transportation_name")
	if names.has("features"):
		var kn := size / float(names.extent)
		for f in names.features:
			var nm := str(f.props.get("name:ja", f.props.get("name", "")))
			for key in FAMOUS:
				if nm.begins_with(key):
					for line in f.lines:
						var pl := PackedVector2Array()
						for q in line:
							pl.append(q * kn)
						m.named.append({spec = FAMOUS[key], pts = pl})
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
	# 橋脚は最後に: 上下線・上下 2 段のどの道で主塔を立てても、主塔の間には立てない
	for pr in m.piers:
		var pp: Vector3 = pr[0]
		var open := false
		for sp in m.spans:
			var a: Vector3 = sp[0]
			var b: Vector3 = sp[1]
			var ab := b - a
			var t := (pp - a).dot(ab) / maxf(ab.length_squared(), 1.0)
			if t > 0.0 and t < 1.0 and (a + ab * t).distance_to(pp) < 70.0:
				open = true
				break
		if not open:
			m.id = pr[5]
			_pier(m, pp, pr[1], pr[2], pr[3], pr[4])
	if m.v.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = m.v
	arr[Mesh.ARRAY_NORMAL] = m.n
	arr[Mesh.ARRAY_COLOR] = m.c
	arr[Mesh.ARRAY_CUSTOM0] = m.k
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
	# 端から先へまっすぐ延ばして岸を探す (橋がタイルの境をまたいでも高さがそろうように)
	var ext0 := _shore(pts[0], (pts[0] - pts[1]).normalized(), size, gr)
	var ext1 := _shore(pts[n - 1], (pts[n - 1] - pts[n - 2]).normalized(), size, gr)
	# 岸 (陸) からの距離: 線に沿ってではなく、まわり 8 方向でいちばん近い陸まで。
	# 場所だけで決まるので、つながった別の線・カーブ・となりのタイルでも高さがそろう
	var cmax: float = CLEAR.get(cls, 10.0)
	var reach := maxf((cmax - 6.0 * lay) / 0.07, 0.0)
	var dl := PackedFloat32Array()
	dl.resize(n)
	for i in n:
		dl[i] = 0.0 if gnd[i] > 0.3 else _shore_any(pts[i], reach, size, gr)
	var y := PackedFloat32Array()
	y.resize(n)
	for i in n:
		var g := maxf(gnd[i], 0.0)
		y[i] = maxf(g + 6.0 * lay, minf(cmax, 6.0 * lay + 0.07 * dl[i]))
	# ふつうの道の橋 (高架の高速道路・幹線道路でなく、層 1): 端は道が地面に続くので、端の地面の高さへ下ろす。
	# (そうしないと端が地面から 6 m 浮いて、空中で切れて見える。土地の高い上流の川で目立つ)
	if lay == 1 and not cls in ["motorway", "trunk"]:
		var g0 := maxf(gnd[0], 0.0)
		var g1 := maxf(gnd[n - 1], 0.0)
		# タイルの縁で切られた端・水の上の端 (市境などで線が分かれている) は本当の端ではないので下ろさない
		var in0 := gnd[0] > 0.3 and pts[0].x > 0.5 and pts[0].y > 0.5 and pts[0].x < size - 0.5 and pts[0].y < size - 0.5
		var in1 := gnd[n - 1] > 0.3 and pts[n - 1].x > 0.5 and pts[n - 1].y > 0.5 and pts[n - 1].x < size - 0.5 and pts[n - 1].y < size - 0.5
		for i in n:
			var e0 := s[i] if in0 else 1e9
			var e1 := s[n - 1] - s[i] if in1 else 1e9
			var ge := g0 + 0.15 * e0 if e0 < e1 else g1 + 0.15 * e1
			y[i] = maxf(minf(y[i], ge + 0.8), maxf(gnd[i], 0.0) + 0.8)
	var id := _real(pts, s, y, size, gr)
	var hw: float = WIDTH[cls] * 0.5
	var thick: float = THICK.get(cls, 1.0)
	# パナマ運河をまたぐ橋: 航路の上は水面から 60 m (大きな船が通れる高さ)、両側へ 5% で下る
	var cd := _canal_dist(pts, gr, hw)
	if cd.size() == 1:
		return   # 閘門の上の橋 (船が通るときは開く) は描かない
	for i in cd.size():
		y[i] = maxf(y[i], cd[i].y + 60.0 + DECK - 0.05 * maxf(cd[i].x - 150.0, 0.0))
	# 床版
	for i in n - 1:
		m.id = id[i] if id[i + 1] > 0.0 else 0.0
		var a := Vector3(pts[i].x, y[i], pts[i].y)
		var b := Vector3(pts[i + 1].x, y[i + 1], pts[i + 1].y)
		var d := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var side := Vector3(-d.z, 0, d.x) * hw
		var up := Vector3(0, thick, 0)
		# 少し重ねて、曲がり角のすき間を隠す
		var ov := d * 0.6
		var a0 := a - ov
		var b0 := b + ov
		_quad(m, a0 - side, a0 + side, b0 + side, b0 - side, Vector3.UP, ASPHALT)
		_quad(m, a0 - side - up, b0 - side - up, b0 + side - up, a0 + side - up, Vector3.DOWN, CONCRETE)
		_quad(m, a0 + side, a0 + side - up, b0 + side - up, b0 + side, side.normalized(), CONCRETE)
		_quad(m, a0 - side, b0 - side, b0 - side - up, a0 - side - up, -side.normalized(), CONCRETE)
	# 主塔: 水の上が長い高速道路
	if cls == "motorway" or cls == "trunk":
		_real_towers(pts, s, y, id, hw, size, gr, m)
		_towers(pts, s, gnd, y, ext0, ext1, hw, m, id)
	# 橋脚
	var next := 20.0
	for i in n:
		if s[i] < next:
			continue
		next = s[i] + (PIER_LAND if gnd[i] > 0.3 else PIER_WATER)
		if cd.size() > 0 and cd[i].x < 100.0:
			continue
		var g := gnd[i]
		var bottom := g if g > 0.3 else -20.0
		if y[i] - thick - bottom < 3.0:
			continue
		var p := Vector3(pts[i].x, 0, pts[i].y)
		var j := mini(i + 1, n - 1)
		var d := Vector3(pts[j].x - pts[maxi(i - 1, 0)].x, 0, pts[j].y - pts[maxi(i - 1, 0)].y).normalized()
		m.piers.append([p, d, hw, bottom, y[i] - thick, id[i]])


## 本物の橋がある所の点に番号を付け (無い所は 0)、高さ y を本物の床版に合わせる。
## 本物の橋の先に続く部分は、推定の高さへなだらかに戻す
static func _real(pts: Array[Vector2], s: PackedFloat32Array, y: PackedFloat32Array, size: float, gr: Ground) -> PackedFloat32Array:
	var n := pts.size()
	var id := PackedFloat32Array()
	id.resize(n)
	if gr.real.is_empty():
		return id
	var top := PackedFloat32Array()
	top.resize(n)
	for i in n:
		# タイルの外へはみ出した点 (となりと重なる部分) は、端のます目と同じとみなす
		var c := Vector2i((pts[i] / size * PlateauBridges.N).floor()).clampi(0, PlateauBridges.N - 1)
		var v: Vector2 = gr.real.get(c.y * PlateauBridges.N + c.x, Vector2.ZERO)
		id[i] = v.x
		top[i] = v.y
	# 短い重なり (両側とも本物が無い) は別の道
	var i0 := 0
	while i0 < n:
		var i1 := i0
		while i1 + 1 < n and (id[i1 + 1] > 0.0) == (id[i0] > 0.0):
			i1 += 1
		if id[i0] > 0.0 and i0 > 0 and i1 < n - 1 and s[i1] - s[i0] < REAL_MIN:
			for i in range(i0, i1 + 1):
				id[i] = 0.0
		i0 = i1 + 1
	# ます目の高さには吊り橋のケーブルやアーチの上の面も混じる: 坂が 6% を超える出っ張りを削る
	for i in range(1, n):
		if id[i] > 0.0 and id[i - 1] > 0.0:
			top[i] = minf(top[i], top[i - 1] + 0.06 * (s[i] - s[i - 1]))
	for i in range(n - 2, -1, -1):
		if id[i] > 0.0 and id[i + 1] > 0.0:
			top[i] = minf(top[i], top[i + 1] + 0.06 * (s[i + 1] - s[i]))
	# 高さのずれを、本物の端から両側へ REAL_BLEND かけて減らす
	var off := PackedFloat32Array()
	off.resize(n)
	var dist := PackedFloat32Array()
	dist.resize(n)
	dist.fill(INF)
	for order in [range(n), range(n - 1, -1, -1)]:
		var last := -1
		for i in order:
			if id[i] > 0.0:
				last = i
			elif last >= 0 and absf(s[i] - s[last]) < dist[i]:
				dist[i] = absf(s[i] - s[last])
				off[i] = top[last] - y[last]
	for i in n:
		if id[i] == 0.0:
			y[i] += off[i] * maxf(1.0 - dist[i] / REAL_BLEND, 0.0)
	for i in n:
		if id[i] > 0.0:
			y[i] = top[i]
	return id


## 橋の各点の [航路までの距離, その水面の海抜]。運河をまたがない橋は空、閘門の上の橋は 1 個だけ
static func _canal_dist(pts: Array[Vector2], gr: Ground, _hw: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if gr.canal.is_empty() or gr.canal.seg.is_empty():
		return out
	for st in gr.canal.sites:
		for p in pts:
			var d: Vector2 = p - st[0]
			var s: float = d.dot(st[1])
			if s > -60.0 and s < st[2] + 60.0 and absf(d.dot(Vector2(-st[1].y, st[1].x))) < st[3]:
				return PackedVector2Array([Vector2.ZERO])
	var seg: PackedVector2Array = gr.canal.seg
	var n := pts.size()
	# 線を両側へ 1.5 km 延ばして、航路の線と交わるか
	var line := PackedVector2Array([pts[0] + (pts[0] - pts[1]).normalized() * 1500.0])
	line.append_array(PackedVector2Array(pts))
	line.append(pts[n - 1] + (pts[n - 1] - pts[n - 2]).normalized() * 1500.0)
	var hit := false
	for i in line.size() - 1:
		for j in range(0, seg.size(), 2):
			if Geometry2D.segment_intersects_segment(line[i], line[i + 1], seg[j], seg[j + 1]) != null:
				hit = true
	if not hit:
		return out
	for p in pts:
		var b := Vector2(INF, 0.0)
		for j in range(0, seg.size(), 2):
			var d := Geometry2D.get_closest_point_to_segment(p, seg[j], seg[j + 1]).distance_to(p)
			if d < b.x:
				b = Vector2(d, gr.canal.level[j / 2])
		out.append(b)
	return out


## 水の上の区間ごとに、長ければ主塔を 2 本 (区間の 23% と 77%、横浜ベイブリッジの比)
static func _towers(pts: Array[Vector2], s: PackedFloat32Array, gnd: PackedFloat32Array, y: PackedFloat32Array,
		ext0: float, ext1: float, hw: float, m: Dictionary, id: PackedFloat32Array) -> void:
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
		i = j + 1
		if lr < 80.0 or lr > 5000.0:
			continue
		# 有名な橋か (区間の真ん中が名前付きの線に近い)
		var mid := _point_at(pts, s, clampf(r0 + lr * 0.5, s[0], s[n - 1]))
		var spec := {}
		for nl in m.named:
			if _near_line(mid, nl.pts, 120.0):
				spec = nl.spec
		if spec.has("at") or (spec.is_empty() and lr < 450.0):
			continue
		# 水の上の長さで決まる乱数: 同じ橋の 2 本の塔 (別タイルでも) は同じ形になる
		var hsh := absi(hash(roundi(lr / 40.0)))
		var fr: Array = [0.23, 0.77]
		var shape := hsh / 10 % 4
		var kind := 0
		if spec.is_empty():
			# 名前の分からない橋はほとんどが桁橋。主塔は有名な橋 (FAMOUS) だけに立てる
			# (川の高架やカーブした道に、ありもしない斜張橋が立っていた)
			continue
		else:
			# 水上区間の真ん中に、本物の中央径間で塔を立てる
			var hs: float = spec.span * 0.5 / lr
			fr = [0.5] if spec.n == 1 else [0.5 - hs, 0.5 + hs]
			shape = spec.shape
			kind = spec.t
		var span: float = spec.span if not spec.is_empty() else lr * 0.54
		var a0: float = r0 + lr * fr[0]
		var a1: float = r0 + lr * fr[fr.size() - 1]
		# 主塔の間 (世界の位置) を覚えておき、その下には橋脚を立てない
		var e0 := (a0 + 8.0) if fr.size() > 1 else (a0 - span * 0.6)
		var e1 := (a1 - 8.0) if fr.size() > 1 else (a0 + span * 0.6)
		var w0 := _point_ext(pts, s, e0)
		var w1 := _point_ext(pts, s, e1)
		m.spans.append([Vector3(w0.x, 0, w0.y), Vector3(w1.x, 0, w1.y)])
		var tops: Array[Vector3] = []
		for f in fr:
			var at: float = r0 + lr * f
			if at < s[0] or at > s[n - 1]:
				continue
			var q := _index_at(s, at)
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
			m.id = maxf(id[q], id[q1])
			# 主塔の床版からの高さ: 実物は中央径間の 0.2〜0.25 倍、最大でも 150 m ほど
			# (ベイブリッジ 中央径間 460 m・海面から 172 m、つばさ橋 510 m・183 m)
			var top: float = spec.top if not spec.is_empty() else deck + clampf(span * (0.19 + 0.05 * float(hsh % 7) / 6.0), 35.0, 140.0)
			# 塔ごとに床版からの高さが決まっている橋 (かつしかハープ橋: 65 m と 29 m)
			if spec.has("above"):
				top = deck + float(spec.above[fr.find(f)])
			var above := top - deck
			hw = maxf(hw, 14.0)
			var heads: Array[Vector3] = _pylon(m, p, d, side, hw, deck, top, shape)
			if kind == 1:
				# 吊り橋: 主ケーブルとハンガー
				var sgn := 1.0 if f < 0.5 else -1.0
				for sd in 2:
					var h: Vector3 = heads[sd]
					var off := h - p - Vector3(0, top, 0)
					# 中央径間 (放物線) と側径間 (アンカーまでまっすぐ)
					var prev := h
					var dip := above - 8.0
					for c in range(1, 9):
						var u := float(c) / 16.0
						var sx := span * u
						var cy := top - dip * (1.0 - pow(1.0 - 2.0 * u, 2.0))
						var pt := p + d * sx * sgn + off + Vector3(0, cy, 0)
						_cable(m, prev, pt, TOWER)
						_cable(m, pt, Vector3(pt.x, deck, pt.z), TOWER)
						prev = pt
					var anc: Vector3 = p - d * sgn * minf(lr * fr[0], span * 0.4) + off + Vector3(0, deck, 0)
					_cable(m, h, anc, TOWER)
				continue
			# 斜めのケーブル (細い板、片側 6 本ずつ)
			var reach := minf(span * 0.42, above * 2.6)
			for sg in [-1.0, 1.0]:
				for c in 6:
					var off2: float = (c + 1) / 6.0 * reach
					# 足は道の線の上 (カーブした橋でもケーブルが床版に届く)
					var fa: float = at + off2 * sg
					var f2 := _point_ext(pts, s, fa)
					var f3 := _point_ext(pts, s, fa + 5.0)
					var fd := Vector3(f3.x - f2.x, 0, f3.y - f2.y).normalized()
					var fside := Vector3(-fd.z, 0, fd.x)
					var fq := _index_at(s, clampf(fa, s[0], s[n - 1]))
					var fy := y[fq]
					var dy := above * (0.08 + 0.05 * c)
					for sd in [-1.0, 1.0]:
						var h2: Vector3 = heads[0 if sd < 0.0 else 1] - Vector3(0, dy, 0)
						var ft: Vector3 = Vector3(f2.x, fy, f2.y) + fside * sd * (2.0 if shape == 3 else hw)
						_cable(m, h2, ft, TOWER)


## 位置の分かっている斜張橋の塔とケーブル。塔は本物の橋が出ていれば消え、ケーブルは残る
static func _real_towers(pts: Array[Vector2], s: PackedFloat32Array, y: PackedFloat32Array, id: PackedFloat32Array,
		hw: float, size: float, gr: Ground, m: Dictionary) -> void:
	for spec in FAMOUS.values():
		if not spec.has("at"):
			continue
		var ps: Array = spec.at.map(func(a): return gr.local(a[0], a[1], size))
		for j in ps.size():
			var c: Vector2 = ps[j]
			# となりのタイルと二重に立てない
			if c.x < 0.0 or c.y < 0.0 or c.x >= size or c.y >= size:
				continue
			var best := 40.0
			var at := -1.0
			var q := 0
			for i in pts.size() - 1:
				var o := Geometry2D.get_closest_point_to_segment(c, pts[i], pts[i + 1])
				if o.distance_to(c) < best:
					best = o.distance_to(c)
					at = s[i] + o.distance_to(pts[i])
					q = i
			var p := Vector3(c.x, 0, c.y)
			if at < 0.0 or m.tw.any(func(o): return (o as Vector3).distance_to(p) < 150.0):
				continue
			m.tw.append(p)
			var other: Vector2 = ps[1 - j]
			m.spans.append([p, Vector3(other.x, 0, other.y)])
			var dv := (other - c).normalized()
			var d := Vector3(dv.x, 0, dv.y)
			var side := Vector3(-d.z, 0, d.x)
			var deck := y[q]
			var top: float = spec.top
			var w := maxf(hw, 14.0)
			m.id = id[q]
			var heads := _pylon(m, p, d, side, w, deck, top, spec.shape)
			if spec.t == 1:
				# 吊り橋: 本物の橋にケーブルも入っているので、塔と一緒に消える
				for sd in 2:
					var h := heads[sd]
					var off := h - p - Vector3(0, top, 0)
					var prev := h
					for n in range(1, 9):
						var u := n / 16.0
						var pt: Vector3 = p + d * (spec.span * u) + off + Vector3(0, top - (top - deck - 8.0) * (1.0 - pow(1.0 - 2.0 * u, 2.0)), 0)
						_cable(m, prev, pt, TOWER, 0.45)
						_cable(m, pt, Vector3(pt.x, deck, pt.z), TOWER)
						prev = pt
					_cable(m, h, p - d * (float(spec.span) * 0.2) + off + Vector3(0, deck, 0), TOWER, 0.45)
				continue
			# ケーブル: 本物の橋には無いので番号を付けない (いつも描く)
			m.id = 0.0
			var reach: float = spec.span * 0.46
			for sg in [-1.0, 1.0]:
				for n in 10:
					var x := (n + 1.5) / 10.5 * reach
					var foot: Vector3 = p + d * x * sg
					# 床版の高さ: 道の線の同じ所
					var dir := 1.0 if (pts[q + 1] - pts[q]).dot(dv) > 0.0 else -1.0
					foot.y = y[_index_at(s, clampf(at + x * sg * dir, s[0], s[s.size() - 1]))]
					for sd in 2:
						var h: Vector3 = heads[sd] - Vector3(0, (top - deck) * 0.45 * (1.0 - n / 9.0) + 3.0, 0)
						_cable(m, h, foot + side * (1.0 if spec.has("one_plane") else w) * (sd * 2 - 1), TOWER, 0.45)


## 線の上の距離 at の点。線の外は端の向きにまっすぐ延ばす
static func _point_ext(pts: Array[Vector2], s: PackedFloat32Array, at: float) -> Vector2:
	var n := pts.size()
	if at < 0.0:
		return pts[0] + (pts[0] - pts[1]).normalized() * -at
	if at > s[n - 1]:
		return pts[n - 1] + (pts[n - 1] - pts[n - 2]).normalized() * (at - s[n - 1])
	return _point_at(pts, s, at)


static func _index_at(s: PackedFloat32Array, at: float) -> int:
	var q := 0
	while q + 1 < s.size() and s[q + 1] < at:
		q += 1
	return q


static func _point_at(pts: Array[Vector2], s: PackedFloat32Array, at: float) -> Vector2:
	var q := _index_at(s, at)
	var q1 := mini(q + 1, pts.size() - 1)
	var t := 0.0 if q1 == q else clampf((at - s[q]) / (s[q1] - s[q]), 0.0, 1.0)
	return pts[q].lerp(pts[q1], t)


static func _near_line(p: Vector2, pl: PackedVector2Array, r: float) -> bool:
	for k in pl.size() - 1:
		if Geometry2D.get_closest_point_to_segment(p, pl[k], pl[k + 1]).distance_to(p) < r:
			return true
	return pl.size() == 1 and pl[0].distance_to(p) < r


## p から 8 方向に陸を探し、いちばん近い距離 (最大 r)
static func _shore_any(p: Vector2, r: float, size: float, gr: Ground) -> float:
	var best := r
	for k in 8:
		var dir := Vector2.from_angle(k * TAU / 8.0)
		var dd := 20.0
		while dd < best:
			if gr.at((p + dir * dd) / size) > 0.3:
				best = dd
				break
			dd += 20.0
	return best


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
		m.k.append(m.id)
	m.i.append_array([v0, v0 + 1, v0 + 2, v0, v0 + 2, v0 + 3])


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


## T 型の橋脚: 橋の向き d に薄く (太さ 1.8〜3 m)、横に桁の幅の半分ほどの柱と、桁を受ける梁
static func _pier(m: Dictionary, p: Vector3, d: Vector3, hw: float, bottom: float, top: float) -> void:
	var t := clampf(0.8 + (top - maxf(bottom, 0.0)) * 0.015, 0.9, 1.5)
	var cap := minf(1.6, (top - bottom) * 0.3)
	_box(m, p, d, t, maxf(hw * 0.4, 1.0), bottom, top - cap, CONCRETE)
	_box(m, p, d, t, hw * 0.85, top - cap, top, CONCRETE)
	# 梁の下の面 (船から見上げると見える)
	var side := Vector3(-d.z, 0, d.x) * hw * 0.85
	var c := p + Vector3(0, top - cap, 0)
	_quad(m, c - d * t - side, c + d * t - side, c + d * t + side, c - d * t + side, Vector3.DOWN, CONCRETE)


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


static func _cable(m: Dictionary, a: Vector3, b: Vector3, col: Color, hw := 0.25) -> void:
	var d := (b - a).normalized()
	var s := d.cross(Vector3.UP).normalized() * hw
	var nrm := s.cross(d).normalized()
	_quad(m, a - s, a + s, b + s, b - s, nrm, col)
	_quad(m, a - s, a + s, b + s, b - s, -nrm, col)
