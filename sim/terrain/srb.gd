class_name Srb
extends RefCounted
## 測量の高さから作った建物 (tools/make_uk_roofs.py の SRB1) を読む。並びは道具の説明にある。
## 屋根も壁も 1 枚ごとに平らな面として陰影を付けるので、三角形ごとに頂点を分ける。

const Q := 0.05


static func is_srb(b: PackedByteArray) -> bool:
	return b.size() > 32 and b.slice(0, 4).get_string_from_ascii() == "SRB1"


## Plateau.parse_tile と同じ形 {lat, lon, prims, images, centers, foot} にする
static func parse(b: PackedByteArray) -> Dictionary:
	var lat := b.decode_double(4)
	var lon := b.decode_double(12)
	var nb := b.decode_u32(20)
	var nv := b.decode_u32(24)
	var nt := b.decode_u32(28)
	var vo := 32 + nb * 8
	var to := vo + nv * 6
	if nt < 1 or b.size() < to + nt * 6:
		return {}
	# 実際の m → 世界の m (メルカトルを原点の緯度の縮尺で縮めた平面)
	var k := Q * Geo.k0() / cos(deg_to_rad(lat))
	var verts := PackedVector3Array()
	verts.resize(nt * 3)
	var norms := PackedVector3Array()
	norms.resize(nt * 3)
	var batch := PackedInt32Array()
	batch.resize(nt * 3)
	var idx := PackedInt32Array()
	idx.resize(nt * 3)
	var centers := PackedVector3Array()
	var foot := PackedVector4Array()
	var o := 0
	var p := PackedVector3Array()
	for f in nb:
		var n := b.decode_u32(32 + f * 8)
		p.resize(n)
		var lo := Vector3(INF, INF, INF)
		var hi := -lo
		for i in n:
			var v := Vector3(b.decode_s16(vo) * k, b.decode_s16(vo + 2) * Q, b.decode_s16(vo + 4) * k)
			vo += 6
			p[i] = v
			lo = lo.min(v)
			hi = hi.max(v)
		centers.append(Vector3((lo.x + hi.x) * 0.5, lo.y, (lo.z + hi.z) * 0.5))
		foot.append(Vector4(lo.x, lo.z, hi.x, hi.z))
		for t in b.decode_u32(36 + f * 8):
			var a := p[b.decode_u16(to)]
			var c := p[b.decode_u16(to + 2)]
			var d := p[b.decode_u16(to + 4)]
			to += 6
			var nm := (c - a).cross(d - a).normalized()
			verts[o] = a
			verts[o + 1] = c
			verts[o + 2] = d
			for i in 3:
				norms[o + i] = nm
				batch[o + i] = f
				idx[o + i] = o + i
			o += 3
	return {lat = lat, lon = lon, images = {}, centers = centers, foot = foot,
		prims = [{verts = verts, norms = norms, uv = PackedFloat32Array(), batch = batch, idx = idx, img = -1}]}
