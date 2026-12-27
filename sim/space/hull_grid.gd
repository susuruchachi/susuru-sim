class_name HullGrid
extends RefCounted
## 船体が占めている所を、粗い升目で覚えたもの (艦の座標)。砲の射線が自分の船体に当たらないか・敵の弾がどこに当たったかを調べる。

const CELLS := 100.0       # いちばん長い辺の升の数

var lo := Vector3.ZERO
var cell := 1.0
var n := Vector3i.ZERO
var full := PackedByteArray()
var box := AABB()


## 別のスレッドで作る
func build(tris: PackedVector3Array, cells := CELLS) -> void:
	if tris.is_empty():
		return
	var bb := AABB(tris[0], Vector3.ZERO)
	for p in tris:
		bb = bb.expand(p)
	cell = maxf(bb.size[bb.size.max_axis_index()] / cells, 0.05)
	box = bb.grow(cell)
	lo = box.position
	n = Vector3i((box.size / cell).ceil()) + Vector3i.ONE
	var out := PackedByteArray()
	out.resize(n.x * n.y * n.z)
	for i in range(0, tris.size() - 2, 3):
		var a := (tris[i] - lo) / cell
		var u := (tris[i + 1] - lo) / cell - a
		var v := (tris[i + 2] - lo) / cell - a
		var k := clampi(ceili(maxf(u.length(), v.length()) * 1.3), 1, 150)
		for s in k + 1:
			for t in k + 1 - s:
				var q := Vector3i(a + u * (float(s) / k) + v * (float(t) / k))
				out[(q.z * n.y + q.y) * n.x + q.x] = 1
	full = out


func ready() -> bool:
	return not full.is_empty()


func has(p: Vector3) -> bool:
	var q := Vector3i(((p - lo) / cell).floor())
	return q.x >= 0 and q.y >= 0 and q.z >= 0 and q.x < n.x and q.y < n.y and q.z < n.z and full[(q.z * n.y + q.y) * n.x + q.x] == 1


## 線分 a→b が最初に船体に当たる点。当たらなければ INF
func hit(a: Vector3, b: Vector3) -> Vector3:
	if not ready():
		return Vector3.INF
	var p := a
	if not box.has_point(a):
		var e = box.intersects_segment(a, b)
		if e == null:
			return Vector3.INF
		p = e
	var d := (b - p).normalized() * cell * 0.7
	var left := p.distance_to(b)
	while left >= 0.0 and box.grow(0.01).has_point(p):
		if has(p):
			return p
		p += d
		left -= cell * 0.7
	return Vector3.INF


## 砲口 p から d の向きに撃つと、自分の船体に当たるか
func blocked(p: Vector3, d: Vector3) -> bool:
	return hit(p + d * cell * 2.0, p + d * (box.size.length() + cell)) != Vector3.INF
