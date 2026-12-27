class_name BarrelCut
extends RefCounted
## 折れた砲身: 根元から cut より先の三角形を切り落としたメッシュに替える。restore で元に戻す。

const META := "whole_barrel"


## node の下のメッシュを、点 root から向き dir (ship の座標) へ cut [m] の所で切る。ship の座標 → 世界は to_world
static func cut(node: Node3D, to_world: Transform3D, root: Vector3, dir: Vector3, at: float) -> void:
	for mi: MeshInstance3D in _meshes(node):
		if mi.mesh == null or mi.skin != null:
			continue
		if not mi.has_meta(META):
			mi.set_meta(META, mi.mesh)
		var inv := mi.global_transform.affine_inverse() * to_world
		var o := inv * (root + dir * at)
		var n := (mi.global_transform.basis.transposed() * (to_world.basis * dir)).normalized()
		mi.mesh = clip(mi.mesh, o, n)


static func restore(node: Node3D) -> void:
	for mi: MeshInstance3D in _meshes(node):
		if mi.has_meta(META):
			mi.mesh = mi.get_meta(META)
			mi.remove_meta(META)


static func _meshes(node: Node3D) -> Array:
	var out := node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		out.append(node)
	return out


## 面 (点 o、向き n) の先を落とす。切り口は少しぎざぎざにする
static func clip(mesh: Mesh, o: Vector3, n: Vector3) -> ArrayMesh:
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var a := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var nn = a[Mesh.ARRAY_NORMAL]
		var uv = a[Mesh.ARRAY_TEX_UV]
		var ix = a[Mesh.ARRAY_INDEX]
		var idx: PackedInt32Array = ix if ix != null and not (ix as PackedInt32Array).is_empty() else PackedInt32Array(range(v.size()))
		var size := mesh.get_aabb().size.length()
		var pv := PackedVector3Array()
		var pn := PackedVector3Array()
		var pu := PackedVector2Array()
		for i in range(0, idx.size() - 2, 3):
			var poly := []
			for k in 3:
				var p := idx[i + k]
				var q := idx[i + (k + 1) % 3]
				var x := v[p] - o
				var y := v[q] - o
				var dp := x.dot(n) - size * 0.012 * sin(x.x * 31.0 / size + x.y * 57.0 / size + x.z * 43.0 / size)
				var dq := y.dot(n) - size * 0.012 * sin(y.x * 31.0 / size + y.y * 57.0 / size + y.z * 43.0 / size)
				if dp <= 0.0:
					poly.append([p, p, 0.0])
				if dp <= 0.0 != (dq <= 0.0):
					poly.append([p, q, dp / (dp - dq)])
			for k in range(1, poly.size() - 1):
				for e: Array in [poly[0], poly[k], poly[k + 1]]:
					pv.append(v[e[0]].lerp(v[e[1]], e[2]))
					if nn != null:
						pn.append((nn[e[0]] as Vector3).lerp(nn[e[1]], e[2]).normalized())
					if uv != null:
						pu.append((uv[e[0]] as Vector2).lerp(uv[e[1]], e[2]))
		if pv.is_empty():
			continue
		var b := []
		b.resize(Mesh.ARRAY_MAX)
		b[Mesh.ARRAY_VERTEX] = pv
		if nn != null:
			b[Mesh.ARRAY_NORMAL] = pn
		if uv != null:
			b[Mesh.ARRAY_TEX_UV] = pu
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, b)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
	return out
