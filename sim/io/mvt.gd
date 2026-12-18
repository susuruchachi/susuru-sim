class_name Mvt
extends RefCounted
## Mapbox Vector Tile (.pbf) の読み取り。必要な層の多角形だけを取り出す (protobuf を手で読む)。

## 層 layer_name の多角形を返す: [{props: Dictionary, polys: Array[Array[PackedVector2Array]]}] と extent
## polys の 1 つ = [外周, 穴, 穴, ...]。座標はタイルの中の 0..extent (y は下向き)
static func read_polygons(buf: PackedByteArray, layer_name: String) -> Dictionary:
	return _read(buf, layer_name, 3)


## 層 layer_name の線を返す: {features: [{props, lines: Array[PackedVector2Array]}], extent}
static func read_lines(buf: PackedByteArray, layer_name: String) -> Dictionary:
	return _read(buf, layer_name, 2)


static func _read(buf: PackedByteArray, layer_name: String, want: int) -> Dictionary:
	var pos := 0
	var n := buf.size()
	while pos < n:
		var key := _varint(buf, pos)
		pos = key[1]
		var field: int = key[0] >> 3
		var wt: int = key[0] & 7
		if field == 3 and wt == 2:
			var ln := _varint(buf, pos)
			pos = ln[1]
			var res := _read_layer(buf, pos, pos + ln[0], layer_name, want)
			if not res.is_empty():
				return res
			pos += ln[0]
		else:
			pos = _skip(buf, pos, wt)
	return {features = [], extent = 4096}


static func _read_layer(buf: PackedByteArray, start: int, end: int, layer_name: String, want: int) -> Dictionary:
	var pos := start
	var name := ""
	var keys: Array[String] = []
	var values: Array = []
	var feats: Array = []   # [tags, geometry] (生のまま、名前が合ってから読む)
	var extent := 4096
	while pos < end:
		var key := _varint(buf, pos)
		pos = key[1]
		var field: int = key[0] >> 3
		var wt: int = key[0] & 7
		if wt == 2:
			var ln := _varint(buf, pos)
			pos = ln[1]
			var e: int = pos + ln[0]
			match field:
				1:
					name = buf.slice(pos, e).get_string_from_utf8()
					if name != layer_name:
						return {}
				2: feats.append(_read_feature(buf, pos, e))
				3: keys.append(buf.slice(pos, e).get_string_from_utf8())
				4: values.append(_read_value(buf, pos, e))
			pos = e
		elif field == 5 and wt == 0:
			var v := _varint(buf, pos)
			extent = v[0]
			pos = v[1]
		else:
			pos = _skip(buf, pos, wt)
	if name != layer_name:
		return {}
	var out: Array = []
	for f in feats:
		if f[2] != want:
			continue
		var props := {}
		var tags: PackedInt64Array = f[0]
		for i in range(0, tags.size() - 1, 2):
			if tags[i] < keys.size() and tags[i + 1] < values.size():
				props[keys[tags[i]]] = values[tags[i + 1]]
		if want == 3:
			out.append({props = props, polys = _decode_polygons(f[1])})
		else:
			out.append({props = props, lines = _decode_lines(f[1])})
	return {features = out, extent = extent}


static func _read_feature(buf: PackedByteArray, start: int, end: int) -> Array:
	var pos := start
	var tags := PackedInt64Array()
	var geom := PackedInt64Array()
	var type := 0
	while pos < end:
		var key := _varint(buf, pos)
		pos = key[1]
		var field: int = key[0] >> 3
		var wt: int = key[0] & 7
		if wt == 2 and (field == 2 or field == 4):
			var ln := _varint(buf, pos)
			pos = ln[1]
			var e: int = pos + ln[0]
			var arr := tags if field == 2 else geom
			while pos < e:
				var v := _varint(buf, pos)
				arr.append(v[0])
				pos = v[1]
		elif field == 3 and wt == 0:
			var v := _varint(buf, pos)
			type = v[0]
			pos = v[1]
		else:
			pos = _skip(buf, pos, wt)
	return [tags, geom, type]


static func _read_value(buf: PackedByteArray, start: int, end: int) -> Variant:
	var pos := start
	var val: Variant = null
	while pos < end:
		var key := _varint(buf, pos)
		pos = key[1]
		var field: int = key[0] >> 3
		var wt: int = key[0] & 7
		match wt:
			2:
				var ln := _varint(buf, pos)
				pos = ln[1]
				val = buf.slice(pos, pos + ln[0]).get_string_from_utf8()
				pos += ln[0]
			5:
				val = buf.decode_float(pos)
				pos += 4
			1:
				val = buf.decode_double(pos)
				pos += 8
			0:
				var v := _varint(buf, pos)
				pos = v[1]
				if field == 6:
					val = (v[0] >> 1) ^ -(v[0] & 1)
				elif field == 7:
					val = v[0] != 0
				else:
					val = v[0]
			_:
				return val
	return val


## 図形の命令列 → 多角形の一覧 (外周の向きで新しい多角形を始める)
static func _decode_polygons(g: PackedInt64Array) -> Array:
	var polys: Array = []
	var ring := PackedVector2Array()
	var x := 0
	var y := 0
	var i := 0
	while i < g.size():
		var cmd: int = g[i] & 7
		var count: int = g[i] >> 3
		i += 1
		if cmd == 1 or cmd == 2:
			for k in count:
				if i + 1 >= g.size():
					break
				x += (g[i] >> 1) ^ -(g[i] & 1)
				y += (g[i + 1] >> 1) ^ -(g[i + 1] & 1)
				i += 2
				if cmd == 1:
					ring = PackedVector2Array()
				ring.append(Vector2(x, y))
		elif cmd == 7:
			if ring.size() >= 3:
				var a := _area(ring)
				if a > 0.0:
					polys.append([ring])   # 外周 (y 下向きで時計回り)
				elif a < 0.0 and not polys.is_empty():
					polys[polys.size() - 1].append(ring)   # 穴
			ring = PackedVector2Array()
	return polys


static func _decode_lines(g: PackedInt64Array) -> Array:
	var lines: Array = []
	var line := PackedVector2Array()
	var x := 0
	var y := 0
	var i := 0
	while i < g.size():
		var cmd: int = g[i] & 7
		var count: int = g[i] >> 3
		i += 1
		if cmd == 1 or cmd == 2:
			for k in count:
				if i + 1 >= g.size():
					break
				x += (g[i] >> 1) ^ -(g[i] & 1)
				y += (g[i + 1] >> 1) ^ -(g[i + 1] & 1)
				i += 2
				if cmd == 1:
					if line.size() >= 2:
						lines.append(line)
					line = PackedVector2Array()
				line.append(Vector2(x, y))
	if line.size() >= 2:
		lines.append(line)
	return lines


static func _area(r: PackedVector2Array) -> float:
	var s := 0.0
	for k in r.size():
		var p := r[k]
		var q := r[(k + 1) % r.size()]
		s += p.x * q.y - q.x * p.y
	return s * 0.5


static func _varint(buf: PackedByteArray, pos: int) -> Array:
	var v := 0
	var shift := 0
	while pos < buf.size():
		var b := buf[pos]
		pos += 1
		v |= (b & 0x7F) << shift
		if b < 0x80:
			break
		shift += 7
	return [v, pos]


static func _skip(buf: PackedByteArray, pos: int, wt: int) -> int:
	match wt:
		0: return _varint(buf, pos)[1]
		1: return pos + 8
		2:
			var ln := _varint(buf, pos)
			return ln[1] + ln[0]
		5: return pos + 4
	return buf.size()
