class_name WxCodec
extends RefCounted
## 過去の天気のデータ (Zarr の Blosc + LZ4、HDF5 のチャンク) を、必要な所だけ読むための復号。
## どれも状態を持たないので、別スレッドで呼べる。


## Blosc の頭 (16 バイト + ブロックの始まりの表) を読む。{block, n, total, starts} または空
static func blosc_head(b: PackedByteArray) -> Dictionary:
	if b.size() < 20 or b[2] & 0x02 or not (b[2] & 0x01) or (b[2] >> 5) != 1 or b[3] != 4:
		return {}   # LZ4 + バイト並べ替え + 4 バイト型だけに対応
	var total := b.decode_u32(4)
	var block := b.decode_u32(8)
	var n := ceili(float(total) / block)
	if b.size() < 16 + n * 4:
		return {}
	var starts := PackedInt64Array()
	for i in n:
		starts.append(b.decode_u32(16 + i * 4))
	starts.append(b.decode_u32(12))
	return {block = block, n = n, total = total, starts = starts}


## 1 ブロックを float32 に戻す。size = 戻した後のバイト数、split = 4 本の流れに分かれているか (最後の半端なブロックは 1 本)。
## 下 1 バイト (値の 1/30000 より細かい所) は捨てて、そのぶん速くする
static func blosc_block(b: PackedByteArray, size: int, split: bool) -> PackedFloat32Array:
	var parts := 4 if split else 1
	var each := size / parts
	var planes: Array[PackedByteArray] = []
	var at := 0
	for p in parts:
		if at + 4 > b.size():
			return PackedFloat32Array()
		var n := b.decode_s32(at)
		at += 4
		if n <= 0 or at + n > b.size():
			return PackedFloat32Array()
		if split and p == 0:
			planes.append(PackedByteArray())
		elif n == each:
			planes.append(b.slice(at, at + n))
		else:
			var q := lz4(b, at, at + n, each)
			if q.is_empty():
				return PackedFloat32Array()
			planes.append(q)
		at += n
	var m := size / 4
	if not split:
		var all := planes[0]
		planes.clear()
		for p in 4:
			planes.append(all.slice(p * m, (p + 1) * m))
	var out := PackedByteArray()
	out.resize(size)
	var p1 := planes[1]
	var p2 := planes[2]
	var p3 := planes[3]
	for i in m:
		out[i * 4 + 1] = p1[i]
		out[i * 4 + 2] = p2[i]
		out[i * 4 + 3] = p3[i]
	return out.to_float32_array()


## LZ4 (ブロック形式)。壊れていれば空
static func lz4(b: PackedByteArray, from: int, to: int, size: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(size)
	var i := from
	var o := 0
	while i < to:
		var token := b[i]
		i += 1
		var n := token >> 4
		if n == 15:
			while i < to:
				var x := b[i]
				i += 1
				n += x
				if x != 255:
					break
		if i + n > to or o + n > size:
			return PackedByteArray()
		for k in n:
			out[o + k] = b[i + k]
		i += n
		o += n
		if i >= to:
			break
		if i + 2 > to:
			return PackedByteArray()
		var back := b[i] | (b[i + 1] << 8)
		i += 2
		n = token & 15
		if n == 15:
			while i < to:
				var x := b[i]
				i += 1
				n += x
				if x != 255:
					break
		n += 4
		if back == 0 or back > o or o + n > size:
			return PackedByteArray()
		for k in n:
			out[o + k] = out[o + k - back]
		o += n
	return out if o == size else PackedByteArray()


## HDF5 ファイルの頭から、[時刻, 32, 64] に区切った float32 の表の {root: 索引 (B-tree) の位置, nt: 1 区切りの時刻の数} を探す
static func hdf_layout(b: PackedByteArray) -> Dictionary:
	# 区切りの形の記録: 版 3, 種類 2 (区切り), 次元 4, 索引の位置 (8 バイト), 各次元の大きさ (4 バイトずつ), 要素 4 バイト
	var i := b.find(3)
	while i >= 0 and i + 27 <= b.size():
		if b[i + 1] == 2 and b[i + 2] == 4 and b.decode_u32(i + 15) == 32 and b.decode_u32(i + 19) == 64 and b.decode_u32(i + 23) == 4:
			return {root = b.decode_u64(i + 3), nt = b.decode_u32(i + 11)}
		i = b.find(3, i + 1)
	return {}


## 索引の節 1 つから、want (時刻・緯度・経度の番号) の区切りを含む子を探す。
## {level, addr, size}。level 0 なら addr / size が中身そのもの。無ければ空
static func hdf_node(b: PackedByteArray, want: Vector3i) -> Dictionary:
	if b.size() < 24 or b.slice(0, 4).get_string_from_ascii() != "TREE" or b[4] != 1:
		return {}
	var level := b[5]
	var n := b.decode_u16(6)
	var hit := {}
	for i in n:
		var k := 24 + i * 48
		if k + 48 > b.size():
			return {}
		var o := Vector3i(b.decode_u64(k + 8), b.decode_u64(k + 16), b.decode_u64(k + 24))
		# キーは時刻 → 緯度 → 経度の順に並んでいる
		if o.x > want.x or (o.x == want.x and (o.y > want.y or (o.y == want.y and o.z > want.z))):
			break
		hit = {level = level, addr = b.decode_u64(k + 40), size = b.decode_u32(k), at = o}
	if level == 0 and not hit.is_empty() and hit.at != want:
		return {}
	return hit
