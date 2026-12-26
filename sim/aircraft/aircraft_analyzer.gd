class_name AircraftAnalyzer
extends RefCounted
## 読み込んだ 3D モデルの形から、飛ばすのに要る数字 (AircraftSpec) を決める。
## 1) 向き: 左右 = 鏡に映した形にいちばん近い軸、上 = ファイル形式の決まり、尾 = 垂直尾翼 (いちばん高い所) のある方
## 2) 真上から見た影を升目にし、胴体の外でつながったかたまりに分ける。いちばん大きいのが主翼、残りの大きいのが
##    水平尾翼 (前にあれば先尾翼)。列ごとの前後の長さから、翼の弦・後退角・上反角を直線で当てはめる
## 3) 真横から見て、胴体の上に立つ板が垂直尾翼 (左右に離れていれば 2 枚)
## 4) 重さは翼の面積から (翼面荷重の目安)、重心は揚力の中心より平均翼弦の 12% 前
## 5) 脚は、いちばん低い所の点から。無ければ胴体の下に付ける (見えない脚)
## 画面で翼幅・重さ・最高速・動力を決めれば、そちらを使う。

const NX := 72
const NZ := 240

var cfg := {}
var model: Node3D
var _tris := PackedVector3Array()
var _fmt := "gltf"
var _props: Array = []      # 三角形のかたまり (モデルの座標)
var _engines: Array = []
var raw_count := 0
## 名前から分かる水上機・飛行艇 (FloatFit.hint) と、車輪の部品があるか
var water := ""
var _wheeled := false
## 最後に決めた置き方 (翼が見つからなくても残る)
var guess := Transform3D.IDENTITY


static func default_cfg() -> Dictionary:
	return {"rotation": Basis.IDENTITY, "span_m": 0.0, "mass_t": 0.0, "vmax_kn": 0.0, "power": "auto", "margin": 0.0, "cg_shift": 0.0}


## モデルの三角形を集める (主スレッドで)
static func from_model(m: Node3D) -> AircraftAnalyzer:
	var a := AircraftAnalyzer.new()
	a.model = m
	a._fmt = String(m.get_meta("source_format", "gltf"))
	var skip := {}
	a.water = FloatFit.hint(m)
	for it: Array in PlaneParts.find_nodes(m):
		var n: Node3D = it[0]
		a._wheeled = a._wheeled or it[1] == "gear"
		if it[1] == "prop" or it[1] == "engine":
			var t := ShipAppendages.rel_xf(n, m) * ModelLoader.collect_triangles(n)
			(a._props if it[1] == "prop" else a._engines).append(t)
		if it[1] == "prop":
			skip[n] = true
	a._gather(m, Transform3D.IDENTITY, skip, true)
	a.raw_count = a._tris.size() / 3
	return a


func _gather(n: Node, xf: Transform3D, skip: Dictionary, root: bool) -> void:
	if skip.has(n):
		return
	var t := xf * (n as Node3D).transform if n is Node3D and not root else xf
	if n is MeshInstance3D and (n as MeshInstance3D).mesh:
		var one := MeshInstance3D.new()
		one.mesh = (n as MeshInstance3D).mesh
		_tris.append_array(t * ModelLoader.collect_triangles(one))
		one.free()
	for c in n.get_children():
		_gather(c, t, skip, false)


static func _bounds(t: PackedVector3Array) -> AABB:
	var lo := t[0]
	var hi := t[0]
	for p in t:
		lo = lo.min(p)
		hi = hi.max(p)
	return AABB(lo, hi - lo)


func analyze() -> AircraftSpec:
	if _tris.size() < 12:
		return null
	# ---- 1) 向き ----
	var bb := _bounds(_tris)
	var up := 2 if _fmt == "stl" else 1
	var lat := HullAnalyzer._symmetric_axis(_tris, bb.position, bb.size)
	if lat < 0:
		lat = 0 if up != 0 else 1
	if lat == up:
		up = 1 if lat != 1 else 2
	var lon := 3 - lat - up
	var u := Vector3.ZERO
	u[up] = 1.0
	var l := Vector3.ZERO
	l[lon] = 1.0
	var top := 0.0
	var tn := 0
	var y1 := bb.position[up] + bb.size[up] * 0.9
	for p in _tris:
		if p[up] > y1:
			top += p[lon]
			tn += 1
	if tn > 0 and top / tn < bb.get_center()[lon]:
		l = -l   # いちばん高い所 (垂直尾翼) が後ろ (+Z)
	var basis := Basis(u.cross(l), u, l).transposed()
	basis = (cfg.get("rotation", Basis.IDENTITY) as Basis) * basis
	# 部品の設定 (PlaneConfig) があれば、向きと大きさはそちらで決まっている
	var given: bool = cfg.get("placed") is Transform3D
	if given:
		basis = (cfg["placed"] as Transform3D).basis
	var tris: PackedVector3Array = Transform3D(basis, Vector3.ZERO) * _tris
	bb = _bounds(tris)
	# ---- 大きさ ----
	var scale := 1.0
	if given:
		pass
	elif float(cfg.get("span_m", 0.0)) > 0.0:
		scale = float(cfg["span_m"]) / maxf(bb.size.x, 1.0e-6)
	else:
		var m := maxf(bb.size.x, bb.size.z)
		if m > 130.0 or m < 3.0:
			# 実機の大きさ (3〜130 m) に入らない単位: mm・cm・模型
			for k in [0.001, 0.01, 0.0254, 0.1, 10.0, 100.0]:
				if m * k >= 5.0 and m * k <= 90.0:
					scale = k
					break
			if scale == 1.0:
				scale = 12.0 / m
	var c := bb.get_center()
	var xf := Transform3D(Basis.from_scale(Vector3.ONE * scale), -c * scale)
	tris = xf * tris
	var to_body := xf * Transform3D(basis, Vector3.ZERO)
	guess = to_body
	bb = _bounds(tris)
	var s := AircraftSpec.new()
	s.span = bb.size.x
	s.length = bb.size.z
	s.height = bb.size.y
	s.model_transform = to_body
	# ---- 2) 真上から ----
	var hx := 0.5 * s.span
	var dx := hx / NX
	var dz := s.length / NZ
	var z0 := bb.position.z
	var occ := PackedByteArray()
	occ.resize(NX * NZ)
	var ytop := PackedFloat32Array()
	ytop.resize(NX * NZ)
	ytop.fill(-1.0e9)
	var ybot := PackedFloat32Array()
	ybot.resize(NX * NZ)
	ybot.fill(1.0e9)
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t]
		var b := tris[t + 1]
		var d := tris[t + 2]
		var n := clampi(ceili(maxf(maxf(absf(b.x - a.x), absf(d.x - a.x)) / dx, maxf(absf(b.z - a.z), absf(d.z - a.z)) / dz) * 1.3), 1, 400)
		for i in n + 1:
			for j in n + 1 - i:
				var p := a + (b - a) * (float(i) / n) + (d - a) * (float(j) / n)
				var k := mini(int(absf(p.x) / dx), NX - 1) * NZ + clampi(int((p.z - z0) / dz), 0, NZ - 1)
				occ[k] = 1
				ytop[k] = maxf(ytop[k], p.y)
				ybot[k] = minf(ybot[k], p.y)
	# 胴体の幅: 前から後ろまでの各断面で、真ん中からつながっている幅。翼の無い断面の中央値
	var ws: Array[float] = []
	for z in NZ:
		var i := 0
		while i < NX and occ[i * NZ + z] == 1:
			i += 1
		if i > 0 and i * dx < 0.35 * hx:
			ws.append(i * dx)
	ws.sort()
	var bw := ws[int(ws.size() * 0.6)] if not ws.is_empty() else 0.05 * s.length
	s.body_width = 2.0 * bw
	var ic := clampi(int(bw * 1.15 / dx) + 1, 1, NX / 3)
	# かたまりに分ける
	var comp := _components(occ, ic)
	if comp.is_empty():
		return null
	comp.sort_custom(func(a, b): return a.size() > b.size())
	var main := _fit(comp[0], ic, dx, dz, z0, ytop, ybot)
	main.kind = "wing"
	var others: Array[AircraftSpec.Surface] = []
	for k in range(1, comp.size()):
		if comp[k].size() < 0.035 * comp[0].size():
			break
		var f := _fit(comp[k], ic, dx, dz, z0, ytop, ybot)
		if f.half > bw * 1.6:
			others.append(f)
	var jet := _is_jet(main, s)
	s.power_kind = AircraftSpec.Power.JET if jet else AircraftSpec.Power.PROP
	match String(cfg.get("power", "auto")):
		"prop": s.power_kind = AircraftSpec.Power.PROP
		"jet": s.power_kind = AircraftSpec.Power.JET
		"rocket": s.power_kind = AircraftSpec.Power.ROCKET
	jet = s.power_kind != AircraftSpec.Power.PROP
	main.alpha0 = deg_to_rad(-1.5 if jet else -2.5)
	main.cl_max = 1.35 if jet else 1.5
	main.twist = deg_to_rad(2.0)
	s.surfaces.append(main)
	s.flap_cl = 1.25 if jet and s.span > 20.0 else 0.75
	s.notes.append("主翼: 面積 %.1f m²、後退角 %.0f°" % [main.area(), rad_to_deg(atan(main.sweep / maxf(main.half, 0.1)))])
	# 水平尾翼 (いちばん大きいもの)
	for f in others:
		if absf(f.ac_z() - main.ac_z()) < 0.12 * s.length:
			continue
		f.kind = "tail"
		f.cl_max = 1.2
		s.surfaces.append(f)
		s.notes.append("%s: 面積 %.1f m²" % ["水平尾翼" if f.ac_z() > main.ac_z() else "先尾翼 (前の小さい翼)", f.area()])
		break
	if s.tail() == null:
		s.notes.append("水平尾翼が見つからないので、主翼の後ろの縁の舵で機首を上げ下げします")
		s.margin = 0.05
	_fins(tris, s, bb, bw)
	# ---- 4) 重さと重心 ----
	var S := s.wing_area()
	s.mass = float(cfg.get("mass_t", 0.0)) * 1000.0
	if s.mass <= 0.0:
		s.mass = S * (300.0 * pow(S, 0.1) if jet else 20.0 * sqrt(S))
	s.vmax = float(cfg.get("vmax_kn", 0.0)) / 1.943844
	if float(cfg.get("margin", 0.0)) > 0.0:
		s.margin = float(cfg["margin"])
	var cg := Vector3(0.0, 0.0, s.neutral_z() - s.margin * main.mac() + float(cfg.get("cg_shift", 0.0)))
	# 高さ: 胴体の真ん中 (前の方の中央の列の上下の平均) と主翼の間
	var ym := 0.0
	var yn := 0
	var yb := 0.0
	var yt := 0.0
	for z in range(int(NZ * 0.12), int(NZ * 0.7)):
		if occ[z] == 1:
			ym += (ytop[z] + ybot[z]) * 0.5
			yb += ybot[z]
			yt += ytop[z]
			yn += 1
	ym = ym / yn if yn > 0 else 0.0
	yb = yb / yn if yn > 0 else bb.position.y
	yt = yt / yn if yn > 0 else bb.end.y
	s.body_height = clampf(yt - yb, 0.3 * bw, 6.0 * bw)
	cg.y = lerpf(ym, main.root.y, 0.3)
	_gear(tris, s, bb, cg, yb)
	_place_engines(s, to_body, cg, main, bb.end.z)
	s.pilot = Vector3(0.0, yt - 0.18 * s.body_height, bb.position.z + (0.12 if s.span > 24.0 else 0.32) * s.length)
	s.hull = PackedVector3Array([Vector3(0, ym, bb.position.z), Vector3(0, ym, bb.end.z), Vector3(0, yb, cg.z - 0.2 * s.length), Vector3(0, yb, cg.z + 0.12 * s.length),
		Vector3(hx, main.root.y + tan(main.dihedral) * main.half, main.root.z + main.sweep), Vector3(-hx, main.root.y + tan(main.dihedral) * main.half, main.root.z + main.sweep),
		Vector3(0, bb.end.y, bb.end.z - 0.05 * s.length)])
	s.shift(-cg)
	if water != "" and not given:
		var body: PackedVector3Array = Transform3D(Basis.IDENTITY, -cg) * tris
		s.floats = FloatFit.hull(s, body) if water == "hull" else FloatFit.pontoons(s, body)
		s.notes.append("モデルの名前から、%s として水に浮かべます" % ("飛行艇" if water == "hull" else "フロートの付いた水上機"))
		if not _wheeled:
			drop_wheels(s)
	s.inertia = Vector3.ZERO
	s.finish()
	return s


## 車輪を外す (水面だけから飛ぶ)
static func drop_wheels(s: AircraftSpec) -> void:
	s.wheels.clear()
	s.retract = false
	s.tail_dragger = false


## 升目のつながったかたまり (胴体の外、列 ic から)
static func _components(occ: PackedByteArray, ic: int) -> Array:
	var seen := occ.duplicate()
	var out := []
	for i in range(ic, NX):
		for z in NZ:
			if seen[i * NZ + z] != 1:
				continue
			var cells := PackedInt32Array([i * NZ + z])
			seen[i * NZ + z] = 2
			var q := 0
			while q < cells.size():
				var k := cells[q]
				q += 1
				var x := k / NZ
				var zz := k % NZ
				for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
					var x2: int = x + d[0]
					var z2: int = zz + d[1]
					if x2 < ic or x2 >= NX or z2 < 0 or z2 >= NZ:
						continue
					var k2 := x2 * NZ + z2
					if seen[k2] == 1:
						seen[k2] = 2
						cells.append(k2)
			out.append(cells)
	return out


## かたまりに、付け根 (機体の真ん中) と先の弦・後退・上反角を直線で当てはめる
static func _fit(cells: PackedInt32Array, ic: int, dx: float, dz: float, z0: float, ytop: PackedFloat32Array, ybot: PackedFloat32Array) -> AircraftSpec.Surface:
	var zlo := {}
	var zhi := {}
	var ys := {}
	var n := {}
	var tip := 0
	for k in cells:
		var x := k / NZ
		var z := k % NZ
		zlo[x] = mini(zlo.get(x, 9999), z)
		zhi[x] = maxi(zhi.get(x, -1), z)
		ys[x] = ys.get(x, 0.0) + (ytop[k] + ybot[k]) * 0.5
		n[x] = n.get(x, 0) + 1
		tip = maxi(tip, x)
	# 列ごとの弦。エンジンやミサイルで前後に飛び出した所を除くため、直線から大きく外れた列を捨てて 2 回当てる
	var xs := []
	for x: int in zlo:
		if x < tip or tip - ic < 4:
			xs.append(x)
	var use := xs.duplicate()
	var chord := Vector2.ZERO
	for it in 3:
		chord = _line(use, func(x): return Vector2((x + 0.5) * dx, (zhi[x] - zlo[x] + 1) * dz))
		var keep := []
		for x: int in use:
			var want := chord.x + chord.y * (x + 0.5) * dx
			if (zhi[x] - zlo[x] + 1) * dz < want * 1.25 + dz:
				keep.append(x)
		if keep.size() >= 3:
			use = keep
	var quarter := _line(use, func(x): return Vector2((x + 0.5) * dx, z0 + (zlo[x] + 0.25 * (zhi[x] - zlo[x] + 1)) * dz))
	var yl := _line(use, func(x): return Vector2((x + 0.5) * dx, ys[x] / n[x]))
	var s := AircraftSpec.Surface.new()
	s.half = (tip + 1) * dx
	var side := chord.x + chord.y * ic * dx
	s.c0 = clampf(chord.x, 0.5 * side, 1.5 * side)
	s.c1 = maxf(chord.x + chord.y * s.half, 0.08 * s.c0)
	s.root = Vector3(0.0, yl.x, quarter.x)
	s.sweep = quarter.y * s.half
	s.dihedral = clampf(atan(yl.y), deg_to_rad(-12.0), deg_to_rad(12.0))
	return s


## 最小二乗の直線 y = a + b x → (a, b)
static func _line(xs: Array, f: Callable) -> Vector2:
	var n := 0.0
	var sx := 0.0
	var sy := 0.0
	var sxx := 0.0
	var sxy := 0.0
	for x in xs:
		var p: Vector2 = f.call(x)
		n += 1.0
		sx += p.x
		sy += p.y
		sxx += p.x * p.x
		sxy += p.x * p.y
	var d := n * sxx - sx * sx
	if n < 2.0 or absf(d) < 1.0e-9:
		return Vector2(sy / maxf(n, 1.0), 0.0)
	var b := (n * sxy - sx * sy) / d
	return Vector2((sy - b * sx) / n, b)


## 垂直尾翼: 後ろ半分で、横を向いた面のうち胴体より上にあるもの
func _fins(tris: PackedVector3Array, s: AircraftSpec, bb: AABB, bw: float) -> void:
	var z_mid := bb.end.z - 0.4 * s.length
	var ref := bb.position.y
	# 前半分の胴体の上の高さ
	var tops: Array[float] = []
	var bins := PackedFloat32Array()
	bins.resize(40)
	bins.fill(-1.0e9)
	# 点がまばらな胴体 (長い筒) でも測れるよう、三角形の辺に沿って見る
	var kz := 40.0 / s.length
	for t in range(0, tris.size() - 2, 3):
		for e in 3:
			var p := tris[t + e]
			var q := tris[t + (e + 1) % 3]
			if p.z > q.z:
				var w := p
				p = q
				q = w
			if absf(p.x) > bw or absf(q.x) > bw or p.z > z_mid:
				continue
			var k0 := maxi(int((p.z - bb.position.z) * kz), 0)
			var k1 := mini(int((minf(q.z, z_mid) - bb.position.z) * kz), 39)
			for k in range(k0, k1 + 1):
				var u := clampf(((k + 0.5) / kz + bb.position.z - p.z) / maxf(q.z - p.z, 0.001), 0.0, 1.0)
				bins[k] = maxf(bins[k], lerpf(p.y, q.y, u))
	for v in bins:
		if v > -1.0e8:
			tops.append(v)
	tops.sort()
	ref = tops[int(tops.size() * 0.8)] if not tops.is_empty() else bb.get_center().y
	var y1 := bb.end.y
	var h := y1 - ref
	var lo := [INF, INF]
	var hi := [-INF, -INF]
	var sx := 0.0
	var sn := 0
	if h > 0.05 * s.length:
		for t in range(0, tris.size() - 2, 3):
			var a := tris[t]
			var b := tris[t + 1]
			var c := tris[t + 2]
			if maxf(a.y, maxf(b.y, c.y)) < ref + 0.1 * h or maxf(a.z, maxf(b.z, c.z)) < z_mid:
				continue
			for e in 2:
				var y := ref + (0.2 if e == 0 else 0.85) * h
				for q in [[a, b], [b, c], [c, a]]:
					var p: Vector3 = q[0]
					var r: Vector3 = q[1]
					if (p.y - y) * (r.y - y) <= 0.0 and p.y != r.y:
						var x := p.lerp(r, (y - p.y) / (r.y - p.y))
						if x.z > z_mid:
							lo[e] = minf(lo[e], x.z)
							hi[e] = maxf(hi[e], x.z)
							if e == 0:
								sx += absf(x.x)
								sn += 1
	var f := AircraftSpec.Surface.new()
	f.kind = "fin"
	f.cl_max = 1.2
	if lo[0] < INF and lo[1] < INF and hi[0] - lo[0] > 0.02 * s.length:
		var ca: float = hi[0] - lo[0]
		var cb: float = maxf(hi[1] - lo[1], 0.15 * ca)
		var qa: float = lo[0] + 0.25 * ca
		var qb: float = lo[1] + 0.25 * cb
		f.half = h
		f.c0 = maxf(ca + (ca - cb) * 0.2 / 0.65, 0.5 * ca)
		f.c1 = maxf(cb - (ca - cb) * 0.15 / 0.65, 0.1 * ca)
		f.sweep = (qb - qa) / 0.65
		f.root = Vector3(0.0, ref, qa - f.sweep * 0.2)
		var off := sx / maxf(sn, 1)
		if off > 0.35 * bw and off > 0.03 * s.span:
			var g := AircraftSpec.Surface.new()
			for k in ["kind", "cl_max", "half", "c0", "c1", "sweep", "root"]:
				g.set(k, f.get(k))
			f.root.x = off
			g.root.x = -off
			s.surfaces.append(g)
			s.notes.append("垂直尾翼 2 枚")
	else:
		var S := s.wing_area()
		f.half = sqrt(0.1 * S * 1.4)
		f.c0 = 0.1 * S / f.half * 1.3
		f.c1 = 0.1 * S / f.half * 0.7
		f.root = Vector3(0.0, ref, bb.end.z - f.c0)
		s.notes.append("垂直尾翼が見つからないので、あるものとして飛ばします")
	s.surfaces.append(f)


## プロペラの部品があればプロペラ機。無ければ、後退翼・翼面積の割に大きいものはジェット
func _is_jet(w: AircraftSpec.Surface, s: AircraftSpec) -> bool:
	if not _props.is_empty():
		return false
	var nm := String(model.name if is_instance_valid(model) else "").to_lower()
	if nm.contains("jet") or nm.contains("ジェット") or nm.contains("boeing") or nm.contains("airbus"):
		return true
	return w.sweep / maxf(w.half, 0.1) > 0.3 or s.length > 26.0


func _gear(tris: PackedVector3Array, s: AircraftSpec, bb: AABB, cg: Vector3, belly: float) -> void:
	var L := s.length
	var lo := bb.position.y
	# 前 (機首)・主 (重心のまわり)・後ろの、いちばん低い点
	var low := [INF, INF, INF]
	var zone := func(z: float) -> int:
		return 0 if z < cg.z - 0.16 * L else (1 if z < cg.z + 0.2 * L else 2)
	for p in tris:
		var k: int = zone.call(p.z)
		low[k] = minf(low[k], p.y)
	var has: bool = low[1] < belly - 0.12 * s.body_height
	s.retract = s.wing_loading() > 95.0 or s.power_kind != AircraftSpec.Power.PROP
	var mz := 0.0
	var mx := 0.0
	var mn := 0
	if has:
		for p in tris:
			if zone.call(p.z) == 1 and p.y < low[1] + 0.03 * s.height:
				mz += p.z
				mx += absf(p.x)
				mn += 1
	var main := Vector3(clampf(mx / maxi(mn, 1), 0.06 * s.span, 0.3 * s.span), low[1], mz / maxi(mn, 1))
	if not has:
		main = Vector3(0.1 * s.span, minf(belly, lo) - 0.05 * L, cg.z + 0.06 * L)
		s.notes.append("脚が見つからないので、胴体の下に見えない脚を付けます")
	s.tail_dragger = has and low[0] > low[1] + 0.12 * s.height
	var third: Vector3
	if s.tail_dragger:
		main.z = minf(main.z, cg.z - 0.05 * L)
		var tz := cg.z + 0.45 * L
		var ty := INF
		for p in tris:
			if p.z > cg.z + 0.3 * L and p.y < ty:
				ty = p.y
				tz = p.z
		third = Vector3(0.0, ty, tz)
		s.notes.append("尾輪式の脚")
	else:
		main.z = clampf(main.z, cg.z + 0.03 * L, cg.z + 0.16 * L)
		var nz := 0.0
		var nn := 0
		if has:
			for p in tris:
				if p.z < cg.z - 0.16 * L and p.y < low[0] + 0.03 * s.height:
					nz += p.z
					nn += 1
		third = Vector3(0.0, main.y if not has else low[0], nz / nn if nn > 0 else cg.z - 0.33 * L)
	s.gear_sink = clampf(0.012 * L, 0.06, 0.35)
	var ft := clampf(absf(main.z - cg.z) / absf(main.z - third.z), 0.06, 0.4)
	for k in 3:
		var w := AircraftSpec.Wheel.new()
		if k == 2:
			w.pos = third
			w.share = ft
			w.steer = true
			w.brake = false
		else:
			w.pos = Vector3(main.x * (1.0 if k == 0 else -1.0), main.y, main.z)
			w.share = (1.0 - ft) * 0.5
		# 見た目の車輪が地面に着くよう、沈む分だけ下げる
		w.pos.y -= s.gear_sink
		s.wheels.append(w)


func _place_engines(s: AircraftSpec, to_body: Transform3D, cg: Vector3, w: AircraftSpec.Surface, tail: float) -> void:
	var src := _props if s.power_kind == AircraftSpec.Power.PROP else _engines
	var pts := []
	for t: PackedVector3Array in src:
		if t.size() < 3:
			continue
		var b := _bounds(to_body * t)
		var c := b.get_center()
		if absf(c.x) < 0.01 * s.span:
			c.x = 0.0
		var r := 0.5 * maxf(b.size.x, b.size.y)
		var dup := false
		for q in pts:   # 同じ所の部品 (羽根とスピナーなど) は 1 つ
			if (q[0] as Vector3).distance_to(c) < maxf(r, q[1]):
				q[1] = maxf(q[1], r)
				q[2] = maxf(q[2], b.end.z)
				dup = true
		if not dup:
			pts.append([c, r, b.end.z])
	# 左右でつり合わない見つかり方 (片側だけ名前がある など) は使わない
	var bal := 0.0
	for q in pts:
		bal += q[0].x
	if pts.is_empty() or pts.size() > 12 or absf(bal) > 0.05 * s.span * pts.size():
		pts.clear()
		if s.power_kind == AircraftSpec.Power.PROP:
			pts.append([Vector3(0.0, cg.y, cg.z - 0.4 * s.length), clampf(0.11 * s.span, 0.7, 1.9)])
		elif s.power_kind == AircraftSpec.Power.ROCKET:   # ロケットの噴射口は胴体のいちばん後ろ
			pts.append([Vector3(0.0, cg.y, tail), 0.5])
		elif s.span > 16.0:
			for x in [-1.0, 1.0]:
				pts.append([Vector3(x * 0.3 * w.half, cg.y - 0.02 * s.length, w.root.z), 0.5])
		else:
			pts.append([Vector3(0.0, cg.y, cg.z + 0.3 * s.length), 0.5])
	for q in pts:
		var e := AircraftSpec.Motor.new()
		e.pos = q[0]
		if q.size() > 2 and s.power_kind != AircraftSpec.Power.PROP:
			e.pos.z = q[2]   # 炎はここから出る。前後にずらしても力のつり合いは変わらない
		e.prop_r = q[1]
		s.engines.append(e)
