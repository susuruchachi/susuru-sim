class_name I3s
extends RefCounted
## Esri の I3S (Scene Layer) の建物を読む。米国の市が公開している街の形はこの形式 (緯度経度、写真なし)。
## 節 …/layers/0/nodes/<番号> は JSON で、子の番号と範囲を持つ。粗い節も同じ建物を細かいまま持つので、
## 一番下の節だけを使う。形 …/nodes/<番号>/geometries/0 の並び:
##   u32 頂点数, u32 建物の数, 位置 f32×3 (経度・緯度の差 [度], 高さの差 [m]), 法線 f32×3 (地球中心の向き),
##   uv f32×2, 色 u8×4, 建物の番号 u64, 建物ごとの面の範囲 u32×2 (両端を含む)


## gzip のまま届くことがある (curl で取った時)
static func unzip(b: PackedByteArray) -> PackedByteArray:
	if b.size() > 2 and b[0] == 0x1f and b[1] == 0x8b:
		return b.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	return b


## 節の範囲 (球 [経度, 緯度, 高さ, 半径 m]) を囲む世界の長方形
static func rect(mbs: Array) -> Rect2:
	var c := Geo.to_world(mbs[1], mbs[0])
	var r := float(mbs[3]) * cos(deg_to_rad(Geo.origin_lat)) / cos(deg_to_rad(mbs[1]))
	return Rect2(c.x - r, c.z - r, r * 2.0, r * 2.0)


## Plateau.parse_tile と同じ形 {lat, lon, prims, images, centers, foot} にする
static func parse(data: PackedByteArray, mbs: Array) -> Dictionary:
	data = unzip(data)
	if data.size() < 8:
		return {}
	var nv := data.decode_u32(0)
	var nf := data.decode_u32(4)
	if nv < 3 or nf < 1 or data.size() < 8 + nv * 36 + nf * 16:
		return {}
	var lon := deg_to_rad(mbs[0])
	var lat := deg_to_rad(mbs[1])
	var h0 := float(mbs[2])
	var pos := data.slice(8, 8 + nv * 12).to_float32_array()
	var nr := data.slice(8 + nv * 12, 8 + nv * 24).to_float32_array()
	# 度 → 世界の m (メルカトルを原点の緯度の縮尺で縮めた平面)
	var kx := deg_to_rad(1.0) * Geo.R * Geo.k0()
	var kz := kx / cos(lat)
	var east := Vector3(-sin(lon), cos(lon), 0.0)
	var north := Vector3(-sin(lat) * cos(lon), -sin(lat) * sin(lon), cos(lat))
	var up := Vector3(cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat))
	var verts := PackedVector3Array()
	verts.resize(nv)
	var norms := PackedVector3Array()
	norms.resize(nv)
	for v in nv:
		verts[v] = Vector3(pos[v * 3] * kx, pos[v * 3 + 2] + h0, -pos[v * 3 + 1] * kz)
		var g := Vector3(nr[v * 3], nr[v * 3 + 1], nr[v * 3 + 2])
		norms[v] = Vector3(g.dot(east), g.dot(up), -g.dot(north)).normalized()
	var batch := PackedInt32Array()
	batch.resize(nv)
	var centers := PackedVector3Array()
	centers.resize(nf)
	var foot := PackedVector4Array()
	foot.resize(nf)
	var idx := PackedInt32Array()
	var o := Geo.to_world(mbs[1], mbs[0])
	var ro := 8 + nv * 36 + nf * 8
	for f in nf:
		var a := data.decode_u32(ro + f * 8) * 3
		var b := mini((data.decode_u32(ro + f * 8 + 4) + 1) * 3, nv)
		var sum := Vector3.ZERO
		var lo := Vector3(INF, INF, INF)
		var hi := -lo
		var i0 := idx.size()
		for v in range(a, b):
			batch[v] = f
			sum += verts[v]
			lo = lo.min(verts[v])
			hi = hi.max(verts[v])
			# 下向きの面 (建物の底) は地面の下で見えない
			if v % 3 == 0 and norms[v].y > -0.95 and v + 2 < b:
				idx.append(v)
				idx.append(v + 1)
				idx.append(v + 2)
		var n := maxi(b - a, 1)
		centers[f] = Vector3(sum.x / n, lo.y, sum.z / n)
		foot[f] = Vector4(lo.x, lo.z, hi.x, hi.z)
		# 作り込んだ名所の足元の建物と、保存船は出さない
		var at := Vector2(o.x + centers[f].x, o.z + centers[f].z)
		if Landmarks.covers(at) or MuseumShips.covers(at):
			idx.resize(i0)
	if idx.is_empty():
		return {}
	return {lat = mbs[1], lon = mbs[0], images = {}, centers = centers, foot = foot,
		prims = [{verts = verts, norms = norms, uv = PackedFloat32Array(), batch = batch, idx = idx, img = -1}]}
