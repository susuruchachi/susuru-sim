class_name Mp4Writer
extends RefCounted
## H.264 のコマの並びを、写真 App やギャラリーで見られる MP4 (映像だけ) にまとめる。

const TIMESCALE := 1000  # 時刻は 1/1000 秒きざみ


## Annex B (00 00 01 で区切る) の NAL を切り分ける
static func split_nals(b: PackedByteArray) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var start := -1
	var i := b.find(1)
	while i >= 0:
		if i >= 2 and b[i - 1] == 0 and b[i - 2] == 0:
			if start >= 0:
				out.append(_trim(b.slice(start, i - 2)))
			start = i + 1
		i = b.find(1, i + 1)
	if start >= 0:
		out.append(_trim(b.slice(start)))
	return out


## NAL の後ろに付く 0 (次の区切りの一部) を除く
static func _trim(n: PackedByteArray) -> PackedByteArray:
	var e := n.size()
	while e > 0 and n[e - 1] == 0:
		e -= 1
	return n.slice(0, e)


## Annex B の 1 コマ → {"data": 長さ付きの NAL の並び, "key": bool, "sps": …, "pps": …} (sps と pps は入っているときだけ)
static func to_sample(annexb: PackedByteArray) -> Dictionary:
	var s := {"data": PackedByteArray(), "key": false}
	for n in split_nals(annexb):
		if n.is_empty():
			continue
		match n[0] & 31:
			7: s.sps = n
			8: s.pps = n
			_:
				if n[0] & 31 == 5:
					s.key = true
				s.data.append_array(_u32(n.size()))
				s.data.append_array(n)
	return s


static func avcc(sps: PackedByteArray, pps: PackedByteArray) -> PackedByteArray:
	var b := PackedByteArray([1, sps[1], sps[2], sps[3], 0xFF, 0xE1])
	b.append_array(_u16(sps.size()))
	b.append_array(sps)
	b.append(1)
	b.append_array(_u16(pps.size()))
	b.append_array(pps)
	return b


## samples: [{"data", "key", "ms"}] (時刻の順、最初は key)。config: avcC の中身。
static func build(samples: Array, size: Vector2i, config: PackedByteArray) -> PackedByteArray:
	var n := samples.size()
	if n == 0 or config.is_empty():
		return PackedByteArray()
	var total := 0
	var stts := _u32(0) + _u32(n)
	var sync := PackedByteArray()
	var syncs := 0
	var stsz := _u32(0) + _u32(0) + _u32(n)
	var mdat_len := 0
	for i in n:
		# 最後のコマは、その前と同じ長さだけ出す
		var d: int = samples[i + 1].ms - samples[i].ms if i + 1 < n else (samples[i].ms - samples[i - 1].ms if n > 1 else 50)
		d = maxi(d, 1)
		total += d
		stts.append_array(_u32(1) + _u32(d))
		if samples[i].key:
			sync.append_array(_u32(i + 1))
			syncs += 1
		stsz.append_array(_u32(samples[i].data.size()))
		mdat_len += samples[i].data.size()
	var matrix := _u32(0x10000) + _zeros(12) + _u32(0x10000) + _zeros(12) + _u32(0x40000000)
	var avc1 := _box("avc1", _zeros(6) + _u16(1) + _zeros(16) + _u16(size.x) + _u16(size.y)
		+ _u32(0x480000) + _u32(0x480000) + _u32(0) + _u16(1) + _zeros(32) + _u16(24) + _u16(0xFFFF) + _box("avcC", config))
	var ftyp := _box("ftyp", "isom".to_ascii_buffer() + _u32(0x200) + "isomiso2avc1mp41".to_ascii_buffer())
	var moov := PackedByteArray()
	# 中身の位置 (stco) は moov の長さで決まる。長さは値によらないので 2 回作る
	for pass_i in 2:
		var stbl := _box("stbl", _box("stsd", _u32(0) + _u32(1) + avc1) + _box("stts", stts)
			+ _box("stss", _u32(0) + _u32(syncs) + sync) + _box("stsc", _u32(0) + _u32(1) + _u32(1) + _u32(n) + _u32(1))
			+ _box("stsz", stsz) + _box("stco", _u32(0) + _u32(1) + _u32(ftyp.size() + moov.size() + 8)))
		var minf := _box("minf", _box("vmhd", _u32(1) + _zeros(8))
			+ _box("dinf", _box("dref", _u32(0) + _u32(1) + _box("url ", _u32(1)))) + stbl)
		var mdia := _box("mdia", _box("mdhd", _zeros(12) + _u32(TIMESCALE) + _u32(total) + _u16(0x55C4) + _u16(0))
			+ _box("hdlr", _zeros(8) + "vide".to_ascii_buffer() + _zeros(12) + "video".to_ascii_buffer() + _zeros(1)) + minf)
		var trak := _box("trak", _box("tkhd", _u32(7) + _zeros(8) + _u32(1) + _u32(0) + _u32(total) + _zeros(16)
			+ matrix + _u32(size.x << 16) + _u32(size.y << 16)) + mdia)
		moov = _box("moov", _box("mvhd", _zeros(12) + _u32(TIMESCALE) + _u32(total) + _u32(0x10000) + _u16(0x100) + _zeros(10)
			+ matrix + _zeros(24) + _u32(2)) + trak)
	var out := ftyp + moov
	out.append_array(_u32(mdat_len + 8))
	out.append_array("mdat".to_ascii_buffer())
	for s in samples:
		out.append_array(s.data)
	return out


static func _box(type: String, body: PackedByteArray) -> PackedByteArray:
	return _u32(body.size() + 8) + type.to_ascii_buffer() + body


static func _zeros(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	return b


static func _u32(v: int) -> PackedByteArray:
	return PackedByteArray([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255])


static func _u16(v: int) -> PackedByteArray:
	return PackedByteArray([v >> 8 & 255, v & 255])
