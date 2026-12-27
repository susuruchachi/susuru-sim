class_name Silos
extends RefCounted
## ミサイル発射サイロのふた (見た目だけの部品)。開く向きが +Y、横の列が X、縦の列が Z。
## 船は「配置」の kind "silo" {a: ふた 1 枚の幅 [m], nx, ny}、宇宙船は設定の silos {p, d: 開く向き, r: 幅の半分, nx, ny, roll [°]}

const MAX_SIDE := 16
const STEP := 1.16           # ふたの間かく (幅の何倍か)
const HUE := Color(0.42, 0.45, 0.48)

static var _made := {}


## 開く向きを、左右 (0 = 船首、+ = 右) と上下 (90 = 真上) の角 [°] から
static func aim(yaw: float, pitch: float) -> Basis:
	return Basis(Vector3.UP, -deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(pitch - 90.0))


## 向き d の [左右, 上下] の角 [°]。真上と真下では左右は 0
static func angles(d: Vector3) -> Vector2:
	d = d.normalized()
	return Vector2(rad_to_deg(atan2(d.x, -d.z)) if absf(d.y) < 0.99999 else 0.0, rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))


static func side(n: Variant) -> int:
	return clampi(int(n), 1, MAX_SIDE)


## 宇宙船の設定 1 つ分の置き方
static func pose(n: Dictionary) -> Transform3D:
	var a := angles(RocketBuilder.vec(n.get("d"), Vector3.UP))
	return Transform3D(aim(a.x, a.y) * Basis(Vector3.UP, deg_to_rad(float(n.get("roll", 0.0)))), RocketBuilder.vec(n.get("p")))


## 置き方 b のときの roll [°]
static func roll_of(b: Basis) -> float:
	var a := angles(b.y)
	var q := aim(a.x, a.y).inverse() * b
	return rad_to_deg(atan2(-q.x.z, q.x.x))


## ふた nx × ny 枚と、その下の枠
static func mesh(nx: int, ny: int, w: float) -> ArrayMesh:
	var key := "%d %d %.3f" % [nx, ny, w]
	if _made.has(key):
		return _made[key]
	if _made.size() > 64:
		_made.clear()
	var frame := SurfaceTool.new()
	frame.begin(Mesh.PRIMITIVE_TRIANGLES)
	Fittings._box(frame, Vector3((nx * STEP + 0.12) * w, 0.12 * w, (ny * STEP + 0.12) * w), Vector3.ZERO)
	var lids := SurfaceTool.new()
	lids.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in nx:
		for j in ny:
			var o := Vector3(i - (nx - 1) * 0.5, 0.0, j - (ny - 1) * 0.5) * STEP * w
			Fittings._box(lids, Vector3(w, 0.1 * w, w), o + Vector3(0, 0.09 * w, 0))
			Fittings._box(lids, Vector3(0.7 * w, 0.05 * w, 0.7 * w), o + Vector3(0, 0.15 * w, 0))
			Fittings._box(frame, Vector3(0.5 * w, 0.08 * w, 0.1 * w), o + Vector3(0, 0.14 * w, 0.53 * w))   # ちょうつがい
	var m := frame.commit()
	lids.commit(m)
	_made[key] = m
	return m


static func node(xf: Transform3D, nx: int, ny: int, w: float, c := HUE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh(nx, ny, w)
	mi.transform = xf
	for i in 2:
		var m := StandardMaterial3D.new()
		m.albedo_color = c.darkened(0.45) if i == 0 else c
		m.roughness = 0.6
		mi.set_surface_override_material(i, m)
	mi.visibility_range_end = maxf(w * maxi(nx, ny) * 400.0, 500.0)
	return mi


## 宇宙船に置いたサイロ全部 (モデルの座標)
static func build(list: Array) -> Node3D:
	var root := Node3D.new()
	for n: Dictionary in list:
		root.add_child(node(pose(n), side(n.get("nx", 1)), side(n.get("ny", 1)), maxf(float(n.get("r", 0.5)) * 2.0, 0.02)))
	return root
