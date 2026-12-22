class_name Waterway
extends Node3D
## 水深と岸壁。地形のデータができるまでの仮の「水底と岸壁」。
## - 水深: どこでも同じ深さ (INF = 深い海)。浅ければ水底に当たり判定の板を置く (座礁する)。
## - 岸壁: 水平に見て真っ直ぐな壁 (コンクリートの箱)。船がぶつかる当たり判定つき。
## 船 (Ship) は depth_at() と walls を見て浅水・岸壁の力を計算する。

## 水深 [m] (水面 y = 0 から水底まで)。INF = 深い海
var depth := INF
## 岸壁: {a: Vector2, b: Vector2, n: Vector2} (XZ 平面の端点と、水の側を向いた単位法線)
var walls: Array[Dictionary] = []

## 岸壁の上面の高さ (水面から) と厚さ [m]
const QUAY_TOP := 2.0
const QUAY_THICK := 12.0

var _bottom: StaticBody3D
var _quays: Array[Node3D] = []


## 水深を変える (INF で深い海)
func set_depth(h: float) -> void:
	depth = h
	if _bottom:
		_bottom.queue_free()
		_bottom = null
	if is_finite(h):
		_bottom = StaticBody3D.new()
		_bottom.name = "Seabed"
		var col := CollisionShape3D.new()
		col.shape = WorldBoundaryShape3D.new()
		_bottom.add_child(col)
		_bottom.position = Vector3(0.0, -h, 0.0)
		# 砂の海底: 船底をこする摩擦
		var pm := PhysicsMaterial.new()
		pm.friction = 0.5
		_bottom.physics_material_override = pm
		add_child(_bottom)
	_rebuild_quay_bodies()


## その場所の水深 [m] (今はどこでも同じ)
func depth_at(_pos: Vector3) -> float:
	return depth


## 岸壁をすべて外す
func clear_walls() -> void:
	walls.clear()
	_rebuild_quay_bodies()


## 岸壁を足す。a → b の線が岸壁の面、water_side は水がある側の点 (向きを決めるのに使う)
func add_wall(a: Vector2, b: Vector2, water_side: Vector2) -> void:
	var dir := (b - a).normalized()
	var n := Vector2(-dir.y, dir.x)
	if (water_side - a).dot(n) < 0.0:
		n = -n
	walls.append({"a": a, "b": b, "n": n})
	_rebuild_quay_bodies()


## 船の横に、船と平行な岸壁を置く。side: +1 右舷, -1 左舷。gap: 船側から岸壁までの距離 [m]
func place_wall_beside(ship: Node3D, beam: float, length: float, side: float, gap: float) -> void:
	clear_walls()
	var xf := ship.global_transform
	var fwd := -xf.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP)
	var p := xf.origin + right * side * (0.5 * beam + gap)
	var f2 := Vector2(fwd.x, fwd.z)
	var c := Vector2(p.x, p.z)
	var half := maxf(4.0 * length, 300.0)
	# 船の少し後ろから、前へ長く延ばす
	var a := c - f2 * maxf(1.5 * length, 60.0)
	var b := c + f2 * half * 2.0
	add_wall(a, b, Vector2(xf.origin.x, xf.origin.z))


func _rebuild_quay_bodies() -> void:
	for q in _quays:
		q.queue_free()
	_quays.clear()
	var bottom := depth if is_finite(depth) else 40.0
	for w in walls:
		var a: Vector2 = w.a
		var b: Vector2 = w.b
		var n: Vector2 = w.n
		var span := a.distance_to(b)
		var body := StaticBody3D.new()
		body.name = "Quay"
		var size := Vector3(QUAY_THICK, QUAY_TOP + bottom, span)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		col.shape = box
		body.add_child(col)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = size
		mi.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.42, 0.41, 0.39)
		mat.roughness = 0.95
		mi.material_override = mat
		body.add_child(mi)
		# 防舷材 (黒いゴム) の帯を水面の少し上に
		var fender := MeshInstance3D.new()
		var fm := BoxMesh.new()
		fm.size = Vector3(0.4, 1.0, span)
		fender.mesh = fm
		var fmat := StandardMaterial3D.new()
		fmat.albedo_color = Color(0.08, 0.08, 0.08)
		fender.material_override = fmat
		fender.position = Vector3(-0.5 * QUAY_THICK - 0.2, 0.8 - 0.5 * (QUAY_TOP - bottom), 0.0)
		body.add_child(fender)
		# 箱の x の負の面が岸壁の面 (水の側)、z が岸壁に沿う向き
		var mid := 0.5 * (a + b)
		var face := Vector3(-n.x, 0.0, -n.y)   # 箱の +x = 水と反対側
		var basis := Basis(face, Vector3.UP, face.cross(Vector3.UP))
		var center := Vector3(mid.x, 0.5 * (QUAY_TOP - bottom), mid.y) + face * (0.5 * QUAY_THICK)
		body.transform = Transform3D(basis, center)
		add_child(body)
		_quays.append(body)


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for w in walls:
		w.a = sh.v2(w.a)
		w.b = sh.v2(w.b)
	for q in _quays:
		sh.move(q)
