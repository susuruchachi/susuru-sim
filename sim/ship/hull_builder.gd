class_name HullBuilder
extends RefCounted
## 簡単な船体を手続き的に作る (外部モデルがなくても動くように)。
## 座標: 前方 = -Z、右 = +X、上 = +Y。原点は船体中央の喫水線あたり。
## 返す三角形は「外向きの法線」になる巻き順で、閉じた立体になっている
## (閉じていないと浮力の合計が正しくならない)。

## 全長, 幅, 喫水線から船底までの深さ, 乾舷(喫水線から甲板までの高さ)
static func build(length := 12.0, beam := 4.0, depth := 1.8, freeboard := 1.2,
		stations := 24, section_points := 12) -> PackedVector3Array:
	var sections: Array[PackedVector3Array] = []
	for i in stations + 1:
		var s := float(i) / stations  # 0 = 船尾, 1 = 船首
		var z := lerpf(length * 0.5, -length * 0.5, s)
		# 平面形: 中央部は幅いっぱい。船首は有限の入射角で細くなり (丸い船首は造波抵抗が大きい)、
		# 船尾板の幅は少し狭い。
		var hb := beam * 0.5
		if s > 0.5:
			var u := (s - 0.5) / 0.5
			hb *= 1.0 - pow(u, 1.8)
		elif s < 0.25:
			hb *= lerpf(0.85, 1.0, smoothstep(0.0, 0.25, s))
		hb = maxf(hb, 0.001)
		# 側面形: 船首は船底が上がる (船首の反り上がり)。竜骨 (中心線) は船尾まで深いまま。
		var d := depth * (1.0 - 0.35 * pow(s, 4.0))
		# 断面形: 中央部は船底の平らな形。船尾へ行くほど V 字になり (船底の両側が上がる)、
		# 船尾板は中心線の近くだけが水に入る (小型船の一般的な形)。
		var vee := lerpf(3.0, 0.6, smoothstep(0.0, 0.4, s))
		var pts := PackedVector3Array()
		pts.append(Vector3(-hb, freeboard, z))
		for j in section_points + 1:
			var th := PI * float(j) / section_points
			# 半楕円より少し角ばった断面 (pow で船底を平らに、船尾では V 字に)
			var cx := -cos(th)
			var sy := sin(th)
			var sq := pow(sy, vee)
			pts.append(Vector3(hb * signf(cx) * pow(absf(cx), 0.6), -d * sq, z))
		pts.append(Vector3(hb, freeboard, z))
		sections.append(pts)

	var tris := PackedVector3Array()
	var center := Vector3(0.0, (freeboard - depth) * 0.5, 0.0)
	# 側面と船底 (隣の断面同士をつなぐ)
	for i in stations:
		var s0 := sections[i]
		var s1 := sections[i + 1]
		var half := (s0.size() - 1) / 2
		for j in s0.size() - 1:
			# 左右で対角線の向きを鏡に映した形にする (そろえないと、ねじれた四角形の
			# 分け方の違いで左右の浮力がわずかに食い違い、止まっていても船が回り出す)
			if j < half:
				_add_quad(tris, s0[j], s0[j + 1], s1[j + 1], s1[j], center)
			else:
				_add_quad(tris, s0[j + 1], s1[j + 1], s1[j], s0[j], center)
		# 甲板 (左右の甲板の端をつなぐ)
		_add_quad(tris, s0[s0.size() - 1], s0[0], s1[0], s1[s1.size() - 1], center)
	# 船尾板と船首 (断面をふさぐ)
	for idx in [0, stations]:
		var sec := sections[idx]
		var mid := Vector3.ZERO
		for p in sec:
			mid += p
		mid /= sec.size()
		for j in sec.size():
			_add_tri(tris, mid, sec[j], sec[(j + 1) % sec.size()], center)
	return tris


static func _add_quad(t: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, center: Vector3) -> void:
	_add_tri(t, a, b, c, center)
	_add_tri(t, a, c, d, center)


static func _add_tri(t: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, center: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1.0e-12:
		return
	# 船体内部の点から外向きになるよう巻き順をそろえる (船体はほぼ凸なのでこれで足りる)
	var out := (a + b + c) / 3.0 - center
	if n.dot(out) < 0.0:
		t.append(a); t.append(c); t.append(b)
	else:
		t.append(a); t.append(b); t.append(c)


## 三角形の配列から表示用メッシュを作る
static func to_mesh(tris: PackedVector3Array, color: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Godot は時計回りが表なので、外向き(反時計回り)の三角形を反転して渡す
	for i in range(0, tris.size(), 3):
		st.add_vertex(tris[i])
		st.add_vertex(tris[i + 2])
		st.add_vertex(tris[i + 1])
	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.6
	mesh.surface_set_material(0, mat)
	return mesh


## 閉じた三角形メッシュの体積と重心 (発散定理)
static func volume_and_centroid(tris: PackedVector3Array) -> Array:
	var vol := 0.0
	var c := Vector3.ZERO
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var d := tris[i + 2]
		var v := a.dot(b.cross(d)) / 6.0
		vol += v
		c += v * (a + b + d) / 4.0
	if absf(vol) > 1.0e-9:
		c /= vol
	return [vol, c]
