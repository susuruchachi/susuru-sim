class_name SubBuilder
extends RefCounted
## 内蔵の潜水艦のモデル (第二次大戦の中型潜水艦くらい: 全長 67 m、幅 6.2 m、喫水 4.7 m)。
## 読み込んだモデルと同じ道 (HullAnalyzer・部品の名前) で船にするので、部品には決まりどおりの名前を付ける。
## 座標: 前 = -Z、水面 = 0

const L := 67.0
const B := 6.2
const DRAFT := 4.7


static func _mat(c: Color, rough := 0.7, metal := 0.1) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func build() -> Node3D:
	var root := Node3D.new()
	root.name = "内蔵の潜水艦"
	var grey := _mat(Color(0.36, 0.40, 0.42))
	var dark := _mat(Color(0.13, 0.14, 0.15))
	var wood := _mat(Color(0.20, 0.18, 0.15), 0.9, 0.0)
	var brass := _mat(Color(0.55, 0.42, 0.2), 0.35, 0.8)
	_hull(root, grey, dark, wood)

	# 司令塔と、後ろの機銃台
	_prism(root, "司令塔", 1.15, 3.4, 1.0, 4.4, Vector3(0, 0, -1.5), grey)
	_prism(root, "司令塔の波よけ", 1.35, 3.0, 4.2, 5.1, Vector3(0, 0, -1.9), grey)
	_prism(root, "機銃台", 1.7, 2.2, 3.3, 3.5, Vector3(0, 0, 3.2), grey)
	for i in 9:
		var a := lerpf(-0.45 * PI, 0.45 * PI, i / 8.0)
		_rod(root, "手すり", Vector3(1.7 * sin(a), 3.5, 3.2 + 2.2 * cos(a)), Vector3(1.7 * sin(a), 4.5, 3.2 + 2.2 * cos(a)), 0.03, grey)
	_rod(root, "機銃の台", Vector3(0, 3.5, 3.6), Vector3(0, 4.5, 3.6), 0.12, dark)
	_rod(root, "機銃の筒", Vector3(0, 4.6, 4.2), Vector3(0, 5.0, 1.9), 0.05, dark)
	_rod(root, "甲板の台", Vector3(0, 1.1, -9.0), Vector3(0, 2.0, -9.0), 0.4, grey)
	_rod(root, "甲板の筒", Vector3(0, 2.2, -8.0), Vector3(0, 2.5, -12.6), 0.09, dark)
	# 潜望鏡 (下げた位置。上げると伸びる) と吸気塔
	_rod(root, "潜望鏡", Vector3(0, 0.5, -1.2), Vector3(0, 5.4, -1.2), 0.09, dark)
	_rod(root, "無線の柱", Vector3(0.6, 3.0, 0.4), Vector3(0.6, 6.2, 0.4), 0.04, dark)
	# 張り線
	_rod(root, "張り線", Vector3(0, 4.9, -4.6), Vector3(0, 1.5, -31.0), 0.02, dark)
	_rod(root, "張り線", Vector3(0, 4.4, 5.2), Vector3(0, 1.0, 30.0), 0.02, dark)

	# 発射管: 艦首に 4 本、艦尾に 1 本 (口のふた)
	var n := 1
	for p: Vector2 in [Vector2(-0.75, -1.6), Vector2(0.75, -1.6), Vector2(-0.75, -2.7), Vector2(0.75, -2.7)]:
		_rod(root, "%d番魚雷発射管" % n, Vector3(p.x, p.y, -26.0), Vector3(p.x * 0.8, p.y, -31.3 - 0.4 * p.y), 0.28, dark)
		n += 1
	_rod(root, "5番魚雷発射管", Vector3(0, -1.2, 25.5), Vector3(0, -1.2, 31.2), 0.28, dark)

	# 潜舵・横舵・縦の舵 2 枚・スクリュー 2 つ
	for s: float in [-1.0, 1.0]:
		var side := "左" if s < 0.0 else "右"
		_box(root, "潜舵_" + side, Vector3(2.0, 0.12, 1.5), Vector3(1.75 * s, -2.4, -26.2), grey)
		_box(root, "横舵_" + side, Vector3(2.3, 0.14, 1.6), Vector3(1.65 * s, -2.7, 30.2), grey)
		_box(root, "舵_" + side, Vector3(0.14, 2.1, 1.5), Vector3(1.35 * s, -2.75, 31.9), grey)
		_rod(root, "軸_" + side, Vector3(1.35 * s, -2.7, 21.0), Vector3(1.35 * s, -2.75, 28.9), 0.12, dark)
		_propeller(root, "スクリュー_" + side, 0.75, Vector3(1.35 * s, -2.75, 29.0), brass, s)
	return root


## 断面を前後につなぐ。耐圧殻 + 上の細い甲板 (外の覆い)
static func _hull(root: Node3D, grey: Material, dark: Material, wood: Material) -> void:
	const N := 44
	const M := 24
	var secs: Array[PackedVector3Array] = []
	for i in N + 1:
		var s := float(i) / N          # 0 = 船首
		var z := lerpf(-0.5 * L, 0.5 * L, s)
		var fore := 1.0 - pow(maxf(0.0, 1.0 - s / 0.38), 2.2)
		var aft := 1.0 - pow(maxf(0.0, (s - 0.58) / 0.42), 2.0)
		var hb := maxf(0.5 * B * fore * aft, 0.04)
		var deck := 1.05 + 0.75 * pow(maxf(0.0, 1.0 - s / 0.35), 2.0) - 0.25 * pow(maxf(0.0, (s - 0.7) / 0.3), 2.0)
		# 船首は竜骨から反り上がり、船尾は水面の近くまで細くなる
		var keel := -DRAFT * (1.0 - pow(maxf(0.0, 1.0 - s / 0.10), 2.0) * 0.75) * (1.0 - 0.62 * pow(maxf(0.0, (s - 0.72) / 0.28), 1.6))
		var hd := minf(1.35 * minf(1.0, 2.0 * fore) * minf(1.0, 1.6 * aft), hb * 0.95)
		var sec := PackedVector3Array()
		for j in M + 1:
			var t := float(j) / M      # 0 = 竜骨、1 = 甲板のふち (右舷)
			var p: Vector2
			if t < 0.75:
				var a := t / 0.75 * PI * 0.80
				var cy := 0.5 * (keel + 0.55)
				var ry := 0.5 * (0.55 - keel)
				p = Vector2(hb * sin(a), cy - ry * cos(a))
			else:
				var a1 := PI * 0.80
				var p0 := Vector2(hb * sin(a1), 0.5 * (keel + 0.55) - 0.5 * (0.55 - keel) * cos(a1))
				p = p0.lerp(Vector2(hd, deck), (t - 0.75) / 0.25)
			sec.append(Vector3(p.x, p.y, z))
		secs.append(sec)
	var up := SurfaceTool.new()
	var lo := SurfaceTool.new()
	var dk := SurfaceTool.new()
	for st: SurfaceTool in [up, lo, dk]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
	dk.set_smooth_group(-1)
	for i in N:
		for j in M:
			var a := secs[i][j]
			var b := secs[i + 1][j]
			var c := secs[i + 1][j + 1]
			var d := secs[i][j + 1]
			var st := lo if maxf(a.y, c.y) < 0.35 else up
			_quad(st, a, b, c, d)
			_quad(st, _mx(d), _mx(c), _mx(b), _mx(a))
		_quad(dk, secs[i][M], secs[i + 1][M], _mx(secs[i + 1][M]), _mx(secs[i][M]))
	for e: int in [0, N]:
		for j in M:
			var a := secs[e][j]
			var b := secs[e][j + 1]
			_quad(up, a, b, _mx(b), _mx(a)) if e == 0 else _quad(up, _mx(a), _mx(b), b, a)
	for it: Array in [[up, "船体の上", grey], [lo, "船体の下", dark], [dk, "甲板", wood]]:
		var st: SurfaceTool = it[0]
		st.index()
		st.generate_normals()
		_add(root, it[1], st.commit(), it[2])


static func _mx(p: Vector3) -> Vector3:
	return Vector3(-p.x, p.y, p.z)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for p: Vector3 in [a, c, b, a, d, c]:
		st.add_vertex(p)


static func _add(root: Node3D, nm: String, mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.material_override = mat
	root.add_child(mi, true)
	return mi


static func _box(root: Node3D, nm: String, size: Vector3, pos: Vector3, mat: Material) -> void:
	var bm := BoxMesh.new()
	bm.size = size
	_add(root, nm, bm, mat).position = pos


static func _rod(root: Node3D, nm: String, a: Vector3, b: Vector3, r: float, mat: Material) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = a.distance_to(b)
	cm.radial_segments = 12
	cm.rings = 1
	var y := (b - a).normalized()
	var x := y.cross(Vector3.RIGHT if absf(y.x) < 0.9 else Vector3.UP).normalized()
	_add(root, nm, cm, mat).transform = Transform3D(Basis(x, y, x.cross(y)), 0.5 * (a + b))


## 上から見て楕円の柱 (司令塔)
static func _prism(root: Node3D, nm: String, rx: float, rz: float, y0: float, y1: float, c: Vector3, mat: Material) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = 1.0
	cm.bottom_radius = 1.0
	cm.height = y1 - y0
	cm.radial_segments = 28
	cm.rings = 1
	var mi := _add(root, nm, cm, mat)
	mi.position = c + Vector3(0, 0.5 * (y0 + y1), 0)
	mi.scale = Vector3(rx, 1.0, rz)


static func _propeller(root: Node3D, nm: String, r: float, pos: Vector3, mat: Material, hand: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b in 3:
		var rot := Basis(Vector3.BACK, TAU * b / 3.0)
		for i in 6:
			var f0 := lerpf(0.15, 1.0, i / 6.0)
			var f1 := lerpf(0.15, 1.0, (i + 1) / 6.0)
			var q: Array[Vector3] = []
			for f: float in [f0, f1]:
				var w := 0.34 * r * sqrt(maxf(1.0 - pow(2.0 * f - 1.05, 2.0), 0.02))
				var pitch := atan2(0.8, PI * f)
				for s: float in [-1.0, 1.0]:
					q.append(rot * Vector3(s * w * cos(pitch), f * r, s * w * sin(pitch) * hand))
			_quad(st, q[0], q[1], q[3], q[2])
	st.generate_normals()
	_add(root, nm, st.commit(), mat).position = pos


## 船にするための寸法・重さ (HullAnalyzer)
static func analyze(model: Node3D) -> HullSpec:
	var s: HullSpec
	for flip: bool in [false, true]:
		var a := HullAnalyzer.from_model(model)
		a.submarine = true
		a.draft = DRAFT
		a.max_speed_kn = 17.7
		a.flip_bow = flip
		s = a.analyze()
		# 前後は形から推定するので、船首が前 (-Z) のままになった方を使う
		if s == null or s.model_transform.basis.z.z > 0.0:
			break
	if s:
		ShipAppendages.measure(model, s)
	return s
