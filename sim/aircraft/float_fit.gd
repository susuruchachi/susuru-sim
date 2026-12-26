class_name FloatFit
extends RefCounted
## 自分の 3D モデルを水に浮かべる: 胴体の底の線から艇体を、モデルの下にある細長いかたまりからフロートを決める。
## フロートが無いモデルには、重さに合う大きさのものを左右に 2 本付ける。座標は機体の座標 (原点 = 重心)。

const FLOATS := ["pontoon", "フロート", "浮舟", "浮き舟", "schwimmer"]
const BOATS := ["飛行艇", "大艇", "flying boat", "flyingboat", "flying_boat", "catalina", "us-2", "us-1", "shin meiwa", "shinmeiwa", "sunderland", "h8k", "h6k"]
const NZ := 60


## 名前から: "float" (フロートの部品がある)、"hull" (飛行艇)、"" (分からない)
static func hint(m: Node) -> String:
	var nm := String(m.name).to_lower() + " " + String(m.get_meta("source_name", "")).to_lower()
	for w: String in BOATS:
		if nm.contains(w):
			return "hull"
	for n in [m] + m.find_children("*", "Node3D", true, false):
		if is_float(String(n.name)):
			return "float"
	return ""


static func is_float(name: String) -> bool:
	var s := name.to_lower()
	for w: String in FLOATS:
		if s.contains(w):
			return true
	var i := s.find("float")
	# "floating"・"float32" などは違う
	return i >= 0 and not s.substr(i + 5, 3) == "ing" and not s.substr(i + 5, 1).is_valid_int()


## 胴体の真ん中の、前後の区切りごとのいちばん低い高さ (無い所は INF)。脚などの出っぱりは、まわりの中央値で消す
static func _keel(tris: PackedVector3Array, half: float, z0: float, dz: float) -> PackedFloat32Array:
	var low := PackedFloat32Array()
	low.resize(NZ)
	low.fill(INF)
	for t in range(0, tris.size() - 2, 3):
		for e in 3:
			var p := tris[t + e]
			var q := tris[t + (e + 1) % 3]
			if absf(p.x) > half and absf(q.x) > half:
				continue
			if p.z > q.z:
				var w := p
				p = q
				q = w
			for k in range(maxi(int((p.z - z0) / dz), 0), mini(int((q.z - z0) / dz), NZ - 1) + 1):
				var r := p.lerp(q, clampf((z0 + (k + 0.5) * dz - p.z) / maxf(q.z - p.z, 0.001), 0.0, 1.0))
				if absf(r.x) <= half:
					low[k] = minf(low[k], r.y)
	var out := low.duplicate()
	for k in NZ:
		var l: Array[float] = []
		for j in range(maxi(k - 4, 0), mini(k + 5, NZ)):
			if low[j] < INF:
				l.append(low[j])
		if not l.is_empty():
			l.sort()
			out[k] = l[l.size() / 2]
	return out


static func _span_z(tris: PackedVector3Array) -> Vector2:
	var lo := INF
	var hi := -INF
	for p in tris:
		lo = minf(lo, p.z)
		hi = maxf(hi, p.z)
	return Vector2(lo, hi)


## 胴体を艇体にする
static func hull(s: AircraftSpec, tris: PackedVector3Array) -> Array[AircraftSpec.Floater]:
	var out: Array[AircraftSpec.Floater] = []
	if tris.size() < 3:
		return out
	var e := _span_z(tris)
	var dz := (e.y - e.x) / NZ
	var low := _keel(tris, maxf(0.3 * s.body_width, 0.05), e.x, dz)
	var at := func(z: float) -> float:
		var k := clampi(int((z - e.x) / dz), 0, NZ - 1)
		for d in NZ:
			for q in [k - d, k + d]:
				if q >= 0 and q < NZ and low[q] < INF:
					return low[q]
		return -0.5 * s.body_height
	var f := AircraftSpec.Floater.new()
	var step := clampf(0.035 * s.length, e.x + 0.35 * s.length, e.y - 0.25 * s.length)
	var y: float = at.call(step)
	# 段の少し前後にもっと低い所があれば、そこを竜骨にする
	for k in range(-4, 5):
		y = minf(y, at.call(step + k * 0.02 * s.length))
	f.pos = Vector3(0.0, y, step)
	f.bow = (step - e.x) * 0.95
	f.aft = (e.y - step) * 0.82
	f.beam = 0.95 * s.body_width
	f.depth = 0.75 * s.body_height
	f.rise = clampf(float(at.call(e.x + 0.04 * s.length)) - y, 0.25 * f.beam, 0.8 * f.depth)
	f.step = 0.06 * f.beam
	f.after = clampf(atan((float(at.call(step + 0.9 * f.aft)) - y - f.step) / f.aft), deg_to_rad(6.0), deg_to_rad(11.0))
	f.deadrise = deg_to_rad(22.0)
	f.rudder = true
	f.hull = true
	out.append(f)
	_enough(s, out, 1.8)
	out.append_array(_tips(s, tris, out))
	return out


## フロート (水上機)。モデルにあればその場所と大きさ、無ければ左右に 2 本
static func pontoons(s: AircraftSpec, tris: PackedVector3Array) -> Array[AircraftSpec.Floater]:
	var out := _found(s, tris)
	if out.is_empty():
		var belly := INF
		for h in s.hull:
			if absf(h.x) < 0.1:
				belly = minf(belly, h.y)
		var disc := INF
		for g in s.engines:
			if s.power_kind == AircraftSpec.Power.PROP:
				disc = minf(disc, g.pos.y - g.prop_r)
		var x := maxf(0.105 * s.span, 0.95 * s.body_width)
		for sx in [1.0, -1.0]:
			var f := AircraftSpec.Floater.new()
			f.bow = 0.37 * s.length
			f.aft = 0.31 * s.length
			f.beam = 0.09 * s.length
			f.depth = 0.9 * f.beam
			f.rudder = true
			f.pos = Vector3(sx * x, 0.0, 0.025 * s.length)
			out.append(f)
		_enough(s, out, 1.9, true)
		for f in out:
			# 胴体の下に隙間、プロペラと水面の間にも隙間をあける
			f.pos.y = minf(belly - 1.15 * f.depth, disc - 0.7 * f.depth - 0.03 * s.span)
			f.rise = 0.55 * f.depth
			f.step = 0.07 * f.beam
	else:
		_enough(s, out, 1.6)
		if out.size() == 1:
			out.append_array(_tips(s, tris, out))
	return out


## 浮力を重さの k 倍以上にする (exact: ちょうど k 倍に)
static func _enough(s: AircraftSpec, fs: Array[AircraftSpec.Floater], k: float, exact := false) -> void:
	for i in 12:
		var r := PlaneFloats.capacity(fs) / maxf(s.mass, 1.0)
		if absf(r / k - 1.0) < 0.01 or r > k and not exact:
			return
		for f in fs:
			f.beam *= sqrt(k / maxf(r, 0.01))
			f.depth *= sqrt(k / maxf(r, 0.01))


## モデルの下の方にある、前後に長い細いかたまり
static func _found(s: AircraftSpec, tris: PackedVector3Array) -> Array[AircraftSpec.Floater]:
	var out: Array[AircraftSpec.Floater] = []
	if tris.size() < 3:
		return out
	var e := _span_z(tris)
	var dz := (e.y - e.x) / NZ
	var nx := 60
	var dx := 0.5 * s.span / nx
	var low := PackedFloat32Array()
	low.resize(nx * NZ)
	low.fill(INF)
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t]
		var b := tris[t + 1]
		var c := tris[t + 2]
		var n := clampi(ceili(maxf(maxf(absf(b.x - a.x), absf(c.x - a.x)) / dx, maxf(absf(b.z - a.z), absf(c.z - a.z)) / dz)), 1, 60)
		for i in n + 1:
			for j in n + 1 - i:
				var p := a + (b - a) * (float(i) / n) + (c - a) * (float(j) / n)
				var k := int(absf(p.x) / dx)
				if k < nx:
					k = k * NZ + clampi(int((p.z - e.x) / dz), 0, NZ - 1)
					low[k] = minf(low[k], p.y)
	var belly := INF
	for h in s.hull:
		if absf(h.x) < 0.1:
			belly = minf(belly, h.y)
	var y0 := INF
	for v in low:
		y0 = minf(y0, v)
	# 真ん中に大きいフロートがあると、胴体の底がフロートの底になっている。主翼の付け根から測り直す
	belly = maxf(belly, minf(s.wing().root.y, 0.0) - 0.6 * s.body_width)
	if belly - y0 < 0.3 * s.body_width:
		return out
	var cut := y0 + 0.6 * (belly - y0)
	var best := -1
	var most := 0
	var cover := PackedInt32Array()
	cover.resize(nx)
	for i in nx:
		for k in NZ:
			if low[i * NZ + k] < cut:
				cover[i] += 1
		if cover[i] > most:
			most = cover[i]
			best = i
	if most < 0.25 * NZ:
		return out
	var i0 := best
	var i1 := best
	while i0 > 0 and cover[i0 - 1] > 0.5 * most:
		i0 -= 1
	while i1 < nx - 1 and cover[i1 + 1] > 0.5 * most:
		i1 += 1
	var za := INF
	var zb := -INF
	var top := -INF
	for k in NZ:
		if low[best * NZ + k] < cut:
			za = minf(za, e.x + k * dz)
			zb = maxf(zb, e.x + (k + 1) * dz)
	var mid := i0 == 0
	var x := 0.0 if mid else (i0 + i1 + 1) * 0.5 * dx
	# 高さ: フロートの範囲の、横を向いた面のいちばん高い点 (支柱より広い所)
	for p in tris:
		if absf(absf(p.x) - x) < 0.6 * (i1 - i0 + 1) * dx and p.z > za and p.z < zb and p.y < belly:
			top = maxf(top, p.y)
	for sx in ([0.0] if mid else [1.0, -1.0]):
		var f := AircraftSpec.Floater.new()
		var step := clampf(0.025 * s.length, za + 0.35 * (zb - za), zb - 0.25 * (zb - za))
		f.beam = (i1 - i0 + 1) * dx * (2.0 if mid else 1.0)
		f.depth = clampf(0.7 * (belly - y0), 0.5 * f.beam, 1.2 * f.beam)
		var y := INF
		for i in range(i0, i1 + 1):
			for k in range(-2, 3):
				y = minf(y, low[i * NZ + clampi(int((step - e.x) / dz) + k, 0, NZ - 1)])
		f.pos = Vector3(sx * x, y if y < cut else y0, step)
		f.bow = step - za
		f.aft = zb - step
		f.rise = 0.55 * f.depth
		f.step = 0.07 * f.beam
		f.rudder = true
		out.append(f)
	return out


## 翼の下の補助フロート。モデルに下がっている物があればそこ、無ければ見えないものを、水面に触れる高さに
static func _tips(s: AircraftSpec, tris: PackedVector3Array, main: Array[AircraftSpec.Floater]) -> Array[AircraftSpec.Floater]:
	var w := s.wing()
	var was := s.floats
	s.floats = main
	var rest := PlaneFloats.new(s).rest()
	s.floats = was
	var water := -rest.x
	var L := clampf(0.1 * s.span, 0.8, 4.5)
	var low := INF
	var c := Vector3.ZERO
	var n := 0
	for p in tris:
		if absf(p.x) > 0.35 * w.half:
			low = minf(low, p.y)
	var wy := w.root.y + tan(w.dihedral) * 0.7 * w.half
	if wy - low > 0.05 * s.span and low < water + 0.06 * s.span:
		for p in tris:
			if absf(p.x) > 0.35 * w.half and p.y < low + 0.3 * (wy - low):
				c += Vector3(absf(p.x), p.y, p.z)
				n += 1
	var at := Vector3(0.72 * w.half, water, w.ac_z())
	if n > 0:
		at.x = c.x / n
		at.z = c.z / n
	at.y = minf(low, water + 0.02 * s.span) if n > 0 else water + 0.004 * s.span
	var out: Array[AircraftSpec.Floater] = []
	for sx in [1.0, -1.0]:
		var f := AircraftSpec.Floater.new()
		f.bow = 0.55 * L
		f.aft = 0.45 * L
		f.beam = 0.25 * L
		f.depth = 0.24 * L
		f.rise = 0.5 * f.depth
		f.step = 0.02 * L
		f.small = true
		f.pos = Vector3(sx * at.x, at.y, at.z + 0.05 * L)
		out.append(f)
	return out


## 部品の設定 (PlaneConfig の "float") ⇔ Floater。長さは [m]
static func to_props(f: AircraftSpec.Floater) -> Dictionary:
	var d := {"kind": "hull" if f.hull else ("tip" if f.small else "float"), "rudder": f.rudder}
	for k in ["bow", "aft", "beam", "depth", "rise"]:
		d[k] = snappedf(f.get(k), 0.01)
	d["deadriseDeg"] = snappedf(rad_to_deg(f.deadrise), 0.1)
	d["afterDeg"] = snappedf(rad_to_deg(f.after), 0.1)
	return d


static func from_props(pr: Dictionary, pos: Vector3) -> AircraftSpec.Floater:
	var f := AircraftSpec.Floater.new()
	f.pos = pos
	for k in ["bow", "aft", "beam", "depth"]:
		f.set(k, maxf(PlaneConfig.num(pr.get(k), f.get(k)), 0.1))
	f.rise = clampf(PlaneConfig.num(pr.get("rise"), 0.5 * f.depth), 0.0, f.depth)
	f.step = 0.07 * f.beam
	f.deadrise = deg_to_rad(clampf(PlaneConfig.num(pr.get("deadriseDeg"), 22.0), 3.0, 45.0))
	f.after = deg_to_rad(clampf(PlaneConfig.num(pr.get("afterDeg"), 7.5), 2.0, 15.0))
	var k := String(pr.get("kind", "float"))
	f.hull = k == "hull"
	f.small = k == "tip"
	f.rudder = pr.get("rudder", not f.small) != false
	return f
