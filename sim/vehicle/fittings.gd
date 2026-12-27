class_name Fittings
extends Node3D
## 乗り物に足した物: 航海灯・甲板の照明・投光器・エリアライト、係船金物 (ビットなど)、
## 汽笛・機関・スクリュー・舵・スラスター・測距儀・潜望鏡・重心の位置。前のお船シミュレーターでギズモで置けたもの。
## 記録の "fittings" は {kind, pos (モデルの座標 [x,y,z]), quat (モデルから見た回転 [x,y,z,w]), …} の一覧。
## 旗のワイヤー (halyard) は上端 pos と下端 pos2 を持つ。モデルに入っていた旗は kind "mflag" (ModelFlags)。旗は FlagRig が描く。
## 位置をモデルの座標で持つので、大きさや前後を変えてもモデルに付いてくる。
## このノードは、船の上に見える物 (灯火の光の点・電球・金物) を作る。照明は VehicleLights が受け持つ。

## one = 1 つだけ (位置を決めないと自動)、rot = ギズモで回せる軸、sym = 反対の舷にも同じ物、col = 目印の色
const KINDS := {
	"nav_side": {"name": "舷灯 (左 赤・右 緑)", "one": true, "rot": Vector3i.ZERO, "sym": true, "col": Color(0.3, 1.0, 0.5)},
	"nav_mast": {"name": "マスト灯 (白・前向き)", "rot": Vector3i.ZERO, "col": Color(1.0, 0.97, 0.88)},
	"nav_stern": {"name": "船尾灯 (白・後ろ向き)", "one": true, "rot": Vector3i.ZERO, "col": Color(1.0, 0.97, 0.88)},
	"lamp": {"name": "甲板の照明 (電球)", "rot": Vector3i.ZERO, "sym": true, "col": Color(1.0, 0.85, 0.5)},
	"flood": {"name": "投光器 (煙突・船名などを照らす)", "rot": Vector3i.ONE, "sym": true, "col": Color(1.0, 0.75, 0.3)},
	"panel": {"name": "エリアライト (面の明かり)", "rot": Vector3i.ONE, "scale": Vector3i(1, 0, 1), "sym": true, "col": Color(1.0, 0.9, 0.6)},
	"bitt": {"name": "ビット (柱が 2 本)", "rot": Vector3i(0, 1, 0), "scale": Vector3i.ONE, "sym": true, "col": Color(0.6, 0.8, 1.0)},
	"bollard": {"name": "ボラード (柱が 1 本)", "rot": Vector3i(0, 1, 0), "scale": Vector3i.ONE, "sym": true, "col": Color(0.6, 0.8, 1.0)},
	"cleat": {"name": "クリート", "rot": Vector3i(0, 1, 0), "scale": Vector3i.ONE, "sym": true, "col": Color(0.6, 0.8, 1.0)},
	"silo": {"name": "ミサイル発射サイロ (ふた)", "rot": Vector3i.ONE, "scale": Vector3i(1, 0, 0), "sym": true, "col": Color(1.0, 0.5, 0.35)},
	"halyard": {"name": "旗のワイヤー", "rot": Vector3i.ZERO, "scale": Vector3i.ONE, "sym": false, "col": Color(1.0, 0.9, 0.35)},
	"horn": {"name": "汽笛の位置", "one": true, "rot": Vector3i.ZERO, "col": Color(1.0, 0.6, 0.9)},
	"engine": {"name": "機関室の位置 (機関音)", "one": true, "rot": Vector3i.ZERO, "col": Color(1.0, 0.45, 0.3)},
	"prop": {"name": "スクリューの位置", "one": true, "rot": Vector3i.ZERO, "col": Color(0.95, 0.7, 0.3)},
	"rudder": {"name": "舵の位置", "one": true, "rot": Vector3i.ZERO, "col": Color(0.95, 0.7, 0.3)},
	"thr_bow": {"name": "バウスラスターの位置", "one": true, "rot": Vector3i.ZERO, "col": Color(0.4, 0.9, 1.0)},
	"thr_stern": {"name": "スターンスラスターの位置", "one": true, "rot": Vector3i.ZERO, "col": Color(0.4, 0.9, 1.0)},
	"rf": {"name": "測距儀 (照準の目) の位置", "one": true, "rot": Vector3i.ZERO, "col": Color(0.8, 0.7, 1.0)},
	"scope": {"name": "潜望鏡の位置", "one": true, "rot": Vector3i.ZERO, "col": Color(0.8, 0.7, 1.0)},
	"cg": {"name": "重心の位置", "one": true, "rot": Vector3i.ZERO, "col": Color(1.0, 0.85, 0.1)},
}
const MOOR := ["bitt", "bollard", "cleat"]
const LIGHTS := ["lamp", "flood", "panel"]
const SIDE_HALF := 56.25   # 舷灯の見える範囲の半分 [度]


static func v3(a, def := Vector3.ZERO) -> Vector3:
	return Vector3(a[0], a[1], a[2]) if a is Array and a.size() == 3 else def


static func arr(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


## 船の座標での位置と向き (大きさは含まない)。mt = モデルを船の座標に置く変換
static func pose(it: Dictionary, mt: Transform3D) -> Transform3D:
	var q: Variant = it.get("quat")
	var b := Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()) if q is Array and q.size() == 4 else mt.basis.orthonormalized().inverse()
	return Transform3D((mt.basis.orthonormalized() * b).orthonormalized(), mt * v3(it.get("pos")))


static func set_pose(it: Dictionary, xf: Transform3D, mt: Transform3D) -> void:
	it["pos"] = arr(mt.affine_inverse() * xf.origin)
	var q := (mt.basis.orthonormalized().inverse() * xf.basis.orthonormalized()).get_rotation_quaternion()
	it["quat"] = [q.x, q.y, q.z, q.w]


## 反対の舷 (左右を鏡に映した所)
static func mirrored(xf: Transform3D) -> Transform3D:
	var m := Basis.from_scale(Vector3(-1, 1, 1))
	return Transform3D(m * xf.basis * m, xf.origin * Vector3(-1, 1, 1))


## 置く場所の一覧: 左右対称なら 2 か所
static func poses(it: Dictionary, mt: Transform3D) -> Array[Transform3D]:
	var xf := pose(it, mt)
	var out: Array[Transform3D] = [xf]
	if (it.get("sym", false) or it.kind == "nav_side") and absf(xf.origin.x) > 0.02:
		out.append(mirrored(xf))
	return out


static func find(items: Array, kind: String) -> Dictionary:
	for it: Dictionary in items:
		if it.get("kind") == kind:
			return it
	return {}


## 1 つだけの物の、決めた位置 {kind: 船の座標}
static func places(items: Array, mt: Transform3D) -> Dictionary:
	var out := {}
	for it: Dictionary in items:
		if KINDS.get(it.get("kind"), {}).get("one", false):
			out[it.kind] = mt * v3(it.get("pos"))
	return out


## 係船索を取れる金物の頭 (船の座標)
static func moor_points(items: Array, mt: Transform3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for it: Dictionary in items:
		if it.get("kind") in MOOR:
			for xf in poses(it, mt):
				out.append(xf.origin + Vector3(0, 0.4 * float(it.get("size", 1.0)), 0))
	return out


## 照明の一覧 (VehicleLights に渡す。船の座標): {kind, xf, color, w, …}
static func lights(items: Array, mt: Transform3D) -> Array:
	var out := []
	for it: Dictionary in items:
		if it.get("kind") in LIGHTS:
			for xf in poses(it, mt):
				out.append({"kind": it.kind, "xf": xf, "w": float(it.get("w", 60.0)), "color": color(it),
					"a": float(it.get("a", 1.0)), "b": float(it.get("b", 1.0)), "angle": float(it.get("angle", 50.0))})
	return out


static func silo(it: Dictionary, xf: Transform3D) -> MeshInstance3D:
	return Silos.node(xf, Silos.side(it.get("nx", 1)), Silos.side(it.get("ny", 1)), maxf(float(it.get("a", 0.7)), 0.05), color(it))


static func color(it: Dictionary) -> Color:
	if it.get("kind") == "silo":
		return Color.from_string(String(it.get("color", "")), Silos.HUE)
	return Color.from_string(String(it.get("color", "")), Color(1.0, 0.86, 0.66) if it.get("kind") in LIGHTS else Color(0.11, 0.11, 0.12))


## 置いた物の形を作る
func build(items: Array, mt: Transform3D) -> void:
	for c in get_children():
		c.queue_free()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 0
	var ahead := Vector3(0, 0, -1)
	for it: Dictionary in items:
		var k := String(it.get("kind", ""))
		if not KINDS.has(k):
			continue
		for xf in poses(it, mt):
			var p := xf.origin
			match k:
				"nav_side":
					var s := 1.0 if p.x > 0.0 else -1.0
					var a := deg_to_rad(SIDE_HALF)
					TrafficLights._add(st, p, Vector3(s * sin(a), 0, -cos(a)), cos(a), TrafficLights.GREEN if s > 0.0 else TrafficLights.RED)
				"nav_mast":
					TrafficLights._add(st, p, ahead, cos(deg_to_rad(112.5)), TrafficLights.WHITE)
				"nav_stern":
					TrafficLights._add(st, p, -ahead, cos(deg_to_rad(67.5)), TrafficLights.WHITE)
				"lamp":
					TrafficLights._add(st, p, Vector3.UP, -2.0, color(it) * 0.8)
				"flood":
					TrafficLights._add(st, p, -xf.basis.z, cos(deg_to_rad(float(it.get("angle", 50.0)))), color(it) * 0.8)
				"bitt", "bollard", "cleat":
					add_child(moor_mesh(k, xf, float(it.get("size", 1.0)), color(it)))
					continue
				"silo":
					add_child(silo(it, xf))
					continue
				_:
					continue
			n += 1
			if k != "flood":
				add_child(_bulb(p, color(it) if k == "lamp" else Color(0.8, 0.8, 0.8)))
	if n > 0:
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = TrafficLights.material()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 16.0
		add_child(mi)


static func _bulb(p: Vector3, c: Color) -> MeshInstance3D:
	var s := SphereMesh.new()
	s.radius = 0.08
	s.height = 0.16
	s.radial_segments = 8
	s.rings = 4
	var mi := _part(s, p, c)
	mi.visibility_range_end = 150.0
	return mi


static func _part(m: Mesh, p: Vector3, c: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.position = p
	var mat := StandardMaterial3D.new()
	mat.albedo_color = c
	mat.roughness = 0.6
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static var _moor := {}


## 係船金物の形 (実寸 [m]。原点は甲板の上、+x が柱の並ぶ向き)
static func moor_mesh(kind: String, xf: Transform3D, size: float, c: Color) -> MeshInstance3D:
	if not _moor.has(kind):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		match kind:
			"bitt":
				_box(st, Vector3(1.6, 0.08, 0.55), Vector3(0, 0.04, 0))
				for x in [-0.45, 0.45]:
					_cyl(st, 0.17, 0.19, 0.62, Vector3(x, 0.39, 0))
					_cyl(st, 0.23, 0.2, 0.07, Vector3(x, 0.72, 0))
			"bollard":
				_box(st, Vector3(0.62, 0.06, 0.62), Vector3(0, 0.03, 0))
				_cyl(st, 0.2, 0.22, 0.46, Vector3(0, 0.29, 0))
				_cyl(st, 0.29, 0.2, 0.12, Vector3(0, 0.57, 0))
			_:
				_box(st, Vector3(0.42, 0.05, 0.2), Vector3(0, 0.025, 0))
				for x in [-0.13, 0.13]:
					_box(st, Vector3(0.1, 0.17, 0.13), Vector3(x, 0.13, 0))
				_cyl(st, 0.055, 0.055, 0.9, Vector3(0, 0.24, 0), Basis(Vector3.BACK, PI / 2.0))
		_moor[kind] = st.commit()
	var mi := _part(_moor[kind], Vector3.ZERO, c)
	mi.transform = Transform3D(xf.basis.scaled(Vector3.ONE * size), xf.origin)
	mi.visibility_range_end = 500.0
	return mi


static func _box(st: SurfaceTool, s: Vector3, p: Vector3) -> void:
	var m := BoxMesh.new()
	m.size = s
	st.append_from(m, 0, Transform3D(Basis.IDENTITY, p))


static func _cyl(st: SurfaceTool, top: float, bottom: float, h: float, p: Vector3, b := Basis.IDENTITY) -> void:
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = h
	m.radial_segments = 14
	m.rings = 1
	st.append_from(m, 0, Transform3D(b, p))
