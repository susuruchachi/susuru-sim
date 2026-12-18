class_name TiffFloat
extends RefCounted
## 圧縮なしの GeoTIFF (1 バンド, 32 bit 浮動小数) を読む。水深の格子用。
## 返り値: {w, h, data: PackedFloat32Array (上の行から)}。読めなければ {}

static func read(buf: PackedByteArray) -> Dictionary:
	if buf.size() < 8:
		return {}
	var be := buf[0] == 0x4D   # "MM" = ビッグエンディアン
	if not be and buf[0] != 0x49:
		return {}
	var ifd := _u32(buf, 4, be)
	var n := _u16(buf, ifd, be)
	var w := 0
	var h := 0
	var bits := 32
	var comp := 1
	var fmt := 3
	var offs: Array = []
	var rows := 0
	for i in n:
		var e := ifd + 2 + i * 12
		var tag := _u16(buf, e, be)
		var typ := _u16(buf, e + 2, be)
		var cnt := _u32(buf, e + 4, be)
		var vals := _values(buf, e + 8, typ, cnt, be)
		match tag:
			256: w = vals[0]
			257: h = vals[0]
			258: bits = vals[0]
			259: comp = vals[0]
			273: offs = vals
			278: rows = vals[0]
			339: fmt = vals[0]
	if w <= 0 or h <= 0 or bits != 32 or comp != 1 or fmt != 3 or offs.is_empty():
		return {}
	if rows <= 0:
		rows = h
	var data := PackedFloat32Array()
	data.resize(w * h)
	var k := 0
	for s in offs.size():
		var o: int = offs[s]
		var nrow := mini(rows, h - s * rows)
		var cnt := nrow * w
		if o + cnt * 4 > buf.size():
			return {}
		if be:
			var tmp := buf.slice(o, o + cnt * 4)
			for j in range(0, tmp.size(), 4):
				var a := tmp[j]
				var b := tmp[j + 1]
				tmp[j] = tmp[j + 3]
				tmp[j + 1] = tmp[j + 2]
				tmp[j + 2] = b
				tmp[j + 3] = a
			var f := tmp.to_float32_array()
			for j in f.size():
				data[k + j] = f[j]
		else:
			var f := buf.slice(o, o + cnt * 4).to_float32_array()
			for j in f.size():
				data[k + j] = f[j]
		k += cnt
	return {w = w, h = h, data = data}


static func _values(buf: PackedByteArray, at: int, typ: int, cnt: int, be: bool) -> Array:
	var sz := 2 if typ == 3 else 4
	var p := at if sz * cnt <= 4 else _u32(buf, at, be)
	var out: Array = []
	for i in cnt:
		out.append(_u16(buf, p + i * 2, be) if typ == 3 else _u32(buf, p + i * 4, be))
	return out


static func _u16(b: PackedByteArray, p: int, be: bool) -> int:
	return (b[p] << 8 | b[p + 1]) if be else (b[p] | b[p + 1] << 8)


static func _u32(b: PackedByteArray, p: int, be: bool) -> int:
	if be:
		return b[p] << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3]
	return b[p] | b[p + 1] << 8 | b[p + 2] << 16 | b[p + 3] << 24
