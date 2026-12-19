class_name Draco
extends RefCounted
## Draco (KHR_draco_mesh_compression) の三角形メッシュを解く。PLATEAU の 3D Tiles が使う形
## (Draco 2.2、Edgebreaker 標準 / 逐次の接続、量子化・法線・整数・そのままの属性、
## 平行四辺形・多重平行四辺形・UV・法線の予測) に対応。仕様: google/draco の docs/spec と C++ 実装。
##
## decode(bytes) → { indices: PackedInt32Array (3 つずつで三角形, 点の番号),
##   num_points: int, attributes: { unique_id: { type, comps, values: PackedFloat32Array / PackedInt32Array } } }
## 失敗したら空の Dictionary。

const PRED_NONE := -2
const PRED_DIFF := 0
const PRED_PARA := 1
const PRED_MULTI := 4
const PRED_TEX := 5
const PRED_NORMAL := 6
const TR_WRAP := 1
const TR_OCT := 3
const DEC_GENERIC := 0
const DEC_INTEGER := 1
const DEC_QUANT := 2
const DEC_NORMALS := 3

# --- 読み取り位置
var b: PackedByteArray
var pos := 0
var bad := false

# --- 接続
var nv := 0          # 頂点の数 (分割記号ぶんを含む)
var nf := 0
var cv := PackedInt32Array()     # 角 → 位置の頂点
var opp := PackedInt32Array()    # 角 → 向かいの角
var vc := PackedInt32Array()     # 頂点 → 角 (左端)
var hole := PackedByteArray()
# 属性ごとの継ぎ目 (attribute data)
var seam_edge: Array = []    # PackedByteArray (角)
var seam_vert: Array = []    # PackedByteArray (位置の頂点)
var acv: Array = []          # PackedInt32Array 角 → 属性の頂点
var aleft: Array = []        # PackedInt32Array 属性の頂点 → 左端の角
var start_face_dec: Array    # [prob_zero, buf, offset, state]
var seam_dec: Array = []
var c2p := PackedInt32Array()  # 角 → 点
var num_points := 0


static func decode(bytes: PackedByteArray) -> Dictionary:
	var d := Draco.new()
	return d._decode(bytes)


func _decode(bytes: PackedByteArray) -> Dictionary:
	b = bytes
	pos = 0
	if b.size() < 11 or b.slice(0, 5).get_string_from_ascii() != "DRACO":
		return {}
	var major := b[5]
	var minor := b[6]
	var enc_type := b[7]
	var method := b[8]
	var flags := b.decode_u16(9)
	pos = 11
	if major != 2 or minor < 2 or enc_type != 1:
		push_warning("Draco: 未対応の版 %d.%d / 種類 %d" % [major, minor, enc_type])
		return {}
	if flags & 0x8000:
		_skip_metadata()
	if method == 1:
		if not _edgebreaker():
			return {}
	elif method == 0:
		if not _sequential_connectivity():
			return {}
	else:
		return {}
	if bad:
		return {}
	var atts := _attributes(method)
	if bad or atts.is_empty():
		return {}
	var idx := PackedInt32Array()
	idx.resize(nf * 3)
	for c in nf * 3:
		idx[c] = c2p[c]
	return {indices = idx, num_points = num_points, attributes = atts}


# ---------------------------------------------------------------- 基本の読み取り
## 壊れた・途中で切れたデータの数をそのまま信じると、巨大な配列を確保して
## 記憶が足りずに落ちる (iPad など)。1 タイルにありえない数なら読むのをやめる
const COUNT_MAX := 4000000


func _sane(n: int) -> bool:
	if n < 0 or n > COUNT_MAX or n > b.size() * 64:
		bad = true
		return false
	return true


func _u8() -> int:
	if pos >= b.size():
		bad = true
		return 0
	pos += 1
	return b[pos - 1]


func _i8() -> int:
	var v := _u8()
	return v - 256 if v >= 128 else v


func _var() -> int:
	var r := 0
	var sh := 0
	while true:
		var x := _u8()
		if bad:
			return 0
		r |= (x & 0x7F) << sh
		if x < 0x80:
			break
		sh += 7
	return r


func _i32() -> int:
	if pos + 4 > b.size():
		bad = true
		return 0
	var v := b.decode_s32(pos)
	pos += 4
	return v


func _f32() -> float:
	if pos + 4 > b.size():
		bad = true
		return 0.0
	var v := b.decode_float(pos)
	pos += 4
	return v


func _skip_metadata() -> void:
	# 使わないので読み飛ばす
	var n := _var()
	for i in n:
		_var()
		_skip_meta_entry()
	_skip_meta_entry()


func _skip_meta_entry() -> void:
	var ne := _var()
	for i in ne:
		pos += _u8()
		pos += _var()
	var ns := _var()
	for i in ns:
		pos += _u8()
		_skip_meta_entry()


# ---------------------------------------------------------------- rANS
## 二値 (rabs) の読み取り器: [prob_zero, buf, offset, state]
func _bit_dec_start() -> Array:
	var p0 := _u8()
	var sz := _var()
	if bad or pos + sz > b.size():
		bad = true
		return [0, PackedByteArray(), 0, 0]
	var buf := b.slice(pos, pos + sz)
	pos += sz
	var st := _rans_init(buf, sz, 4096)
	return [p0, buf, st.x, st.y]


static func _rans_init(buf: PackedByteArray, off: int, l_base: int) -> Vector2i:
	if off < 1:
		return Vector2i(0, l_base)
	var x := buf[off - 1] >> 6
	var o := 0
	var s := 0
	if x == 0:
		o = off - 1
		s = buf[off - 1] & 0x3F
	elif x == 1:
		o = off - 2
		s = (buf[off - 2] | (buf[off - 1] << 8)) & 0x3FFF
	elif x == 2:
		o = off - 3
		s = (buf[off - 3] | (buf[off - 2] << 8) | (buf[off - 1] << 16)) & 0x3FFFFF
	else:
		o = off - 4
		s = (buf[off - 4] | (buf[off - 3] << 8) | (buf[off - 2] << 16) | (buf[off - 1] << 24)) & 0x3FFFFFFF
	return Vector2i(o, s + l_base)


static func _bit_read(d: Array) -> bool:
	var p: int = 256 - d[0]
	var s: int = d[3]
	if s < 4096 and d[2] > 0:
		d[2] -= 1
		s = s * 256 + d[1][d[2]]
	var q := s >> 8
	var rem := s & 255
	var xn := q * p
	var v := rem < p
	if v:
		d[3] = xn + rem
	else:
		d[3] = s - xn - p
	return v


## 記号の列 (DecodeSymbols)
func _symbols(n: int, comps: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if n == 0:
		return out
	var scheme := _u8()
	if scheme == 0:
		return _tagged(n, comps)
	elif scheme == 1:
		return _raw(n)
	bad = true
	return out


func _sym_table(num: int, prec: int) -> Array:
	var probs := PackedInt32Array()
	if not _sane(num):
		return []
	probs.resize(num)
	var i := 0
	while i < num:
		var pd := _u8()
		var tok := pd & 3
		if tok == 3:
			var off := pd >> 2
			if i + off >= num:
				bad = true
				return []
			for j in off + 1:
				probs[i + j] = 0
			i += off + 1
		else:
			var p := pd >> 2
			for j in tok:
				p |= _u8() << (8 * (j + 1) - 2)
			probs[i] = p
			i += 1
	var cum := PackedInt32Array()
	cum.resize(num)
	var lut := PackedInt32Array()
	lut.resize(prec)
	var c := 0
	for k in num:
		cum[k] = c
		var e := mini(c + probs[k], prec)
		for j in range(c, e):
			lut[j] = k
		c += probs[k]
	if c != prec:
		bad = true
	return [probs, cum, lut]


func _rans_read(st: Array, l_base: int, prec: int, tab: Array) -> int:
	var buf: PackedByteArray = st[0]
	while st[2] < l_base and st[1] > 0:
		st[1] -= 1
		st[2] = st[2] * 256 + buf[st[1]]
	var s: int = st[2]
	var q := s / prec
	var rem := s % prec
	var sym: int = tab[2][rem]
	st[2] = q * tab[0][sym] + rem - tab[1][sym]
	return sym


func _rans_start(l_base: int) -> Array:
	var sz := _var()
	if bad or pos + sz > b.size():
		bad = true
		return []
	var buf := b.slice(pos, pos + sz)
	pos += sz
	var st := _rans_init(buf, sz, l_base)
	return [buf, st.x, st.y]


func _tagged(n: int, comps: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var num := _var()
	var tab := _sym_table(num, 4096)
	if bad:
		return out
	var st := _rans_start(16384)
	if bad:
		return out
	out.resize(n)
	# 値のビットは rANS の後ろに続く (下位ビットから)
	var bitpos := pos * 8
	var i := 0
	while i < n:
		var sz := _rans_read(st, 16384, 4096, tab)
		for j in comps:
			var v := 0
			for k in sz:
				var bp := bitpos + k
				if (bp >> 3) < b.size():
					v |= ((b[bp >> 3] >> (bp & 7)) & 1) << k
			bitpos += sz
			if i + j < n:
				out[i + j] = v
		i += comps
	pos = (bitpos + 7) >> 3
	return out


func _raw(n: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var max_bits := _u8()
	var pb := clampi((3 * max_bits) / 2, 12, 20)
	var prec := 1 << pb
	var num := _var()
	var tab := _sym_table(num, prec)
	if bad:
		return out
	var st := _rans_start(prec * 4)
	if bad:
		return out
	out.resize(n)
	for i in n:
		out[i] = _rans_read(st, prec * 4, prec, tab)
	return out


# ---------------------------------------------------------------- 角の表
static func _next(c: int) -> int:
	if c < 0:
		return c
	return c - 2 if c % 3 == 2 else c + 1


static func _prev(c: int) -> int:
	if c < 0:
		return c
	return c + 2 if c % 3 == 0 else c - 1


func _opp(c: int) -> int:
	return -1 if c < 0 else opp[c]


func _set_opp(c: int, o: int) -> void:
	opp[c] = o
	opp[o] = c


func _map(c: int, v: int) -> void:
	cv[c] = v
	if v >= 0:
		vc[v] = c


func _swing_left(c: int) -> int:
	return _next(_opp(_next(c)))


func _swing_right(c: int) -> int:
	return _prev(_opp(_prev(c)))


# 属性の継ぎ目で切った向かい
func _aopp(a: int, c: int) -> int:
	if c < 0 or seam_edge[a][c]:
		return -1
	return opp[c]


func _aswing_left(a: int, c: int) -> int:
	return _next(_aopp(a, _next(c)))


# ---------------------------------------------------------------- Edgebreaker
func _edgebreaker() -> bool:
	var trav := _u8()
	var n_enc_v := _var()
	nf = _var()
	var n_attr_data := _u8()
	var n_sym := _var()
	var n_split := _var()
	if bad or trav != 0:
		if trav == 2:
			push_warning("Draco: valence Edgebreaker は未対応")
		return false
	nv = n_enc_v + n_split
	if not _sane(nf) or not _sane(nv) or not _sane(n_sym):
		return false
	cv.resize(nf * 3)
	cv.fill(-1)
	opp.resize(nf * 3)
	opp.fill(-1)
	vc.resize(nv)
	vc.fill(-1)
	hole.resize(nv)
	hole.fill(1)
	# 分割の出来事
	var n_ts := _var()
	var src_sym := PackedInt32Array()
	var split_sym := PackedInt32Array()
	var src_edge := PackedInt32Array()
	var last := 0
	for i in n_ts:
		var s := _var() + last
		var dlt := _var()
		src_sym.append(s)
		split_sym.append(s - dlt)
		last = s
	if n_ts > 0:
		var bp := pos * 8
		for i in n_ts:
			src_edge.append((b[bp >> 3] >> (bp & 7)) & 1)
			bp += 1
		pos = (bp + 7) >> 3
	if bad:
		return false
	# 記号の列 (ビット)
	var sym_size := _var()
	var sym_bit := pos * 8
	pos += sym_size
	start_face_dec = _bit_dec_start()
	seam_dec.clear()
	for i in n_attr_data:
		seam_dec.append(_bit_dec_start())
	if bad or pos > b.size():
		return false
	# 接続を組み立てる
	var stack := PackedInt32Array()
	var split_ids := PackedInt32Array()      # 復号側の記号番号
	var split_corners := PackedInt32Array()
	var last_v := -1
	var ts_n := src_sym.size()
	for i in n_sym:
		var sym := (b[sym_bit >> 3] >> (sym_bit & 7)) & 1
		sym_bit += 1
		if sym != 0:
			var suf := 0
			for k in 2:
				suf |= ((b[sym_bit >> 3] >> (sym_bit & 7)) & 1) << k
				sym_bit += 1
			sym |= suf << 1
		var nc := 3 * i
		var check := false
		var vert := 0
		var nxt := 0
		var prv := 0
		match sym:
			0:  # C
				if stack.is_empty():
					return false
				var ca := stack[-1]
				var cb := _prev(ca)
				while opp[cb] >= 0:
					cb = _prev(opp[cb])
				_set_opp(ca, nc + 1)
				_set_opp(cb, nc + 2)
				stack[-1] = nc
				vert = cv[_next(ca)]
				nxt = cv[_next(cb)]
				prv = cv[_prev(ca)]
				hole[vert] = 0
				_map(nc, vert)
				_map(nc + 1, nxt)
				_map(nc + 2, prv)
			1:  # S
				if stack.is_empty():
					return false
				var cb := stack[-1]
				stack.remove_at(stack.size() - 1)
				for k in split_ids.size():
					if split_ids[k] == i:
						stack.append(split_corners[k])
				if stack.is_empty():
					return false
				var ca := stack[-1]
				_set_opp(ca, nc + 2)
				_set_opp(cb, nc + 1)
				stack[-1] = nc
				vert = cv[_prev(ca)]
				nxt = cv[_next(ca)]
				prv = cv[_prev(cb)]
				_map(nc, vert)
				_map(nc + 1, nxt)
				_map(nc + 2, prv)
				var vn := cv[_next(cb)]
				# vn を vert にまとめる
				for k in nf * 3:
					if cv[k] == vn:
						cv[k] = vert
				var oc := _opp(nc + 1)
				if oc >= 0:
					var cn := _next(oc)
					var guard := 0
					while cn >= 0 and guard < nf * 3:
						_map(cn, vert)
						cn = _swing_left(cn)
						guard += 1
				if vn >= 0 and vn < nv:
					vc[vn] = -1
			3:  # L
				if stack.is_empty():
					return false
				var ca := stack[-1]
				_set_opp(nc + 1, ca)
				stack[-1] = nc
				check = true
				vert = cv[_next(ca)]
				last_v += 1
				nxt = last_v
				prv = cv[_prev(ca)]
				_map(nc + 2, prv)
				_map(nc, vert)
				_map(nc + 1, nxt)
			5:  # R
				if stack.is_empty():
					return false
				var ca := stack[-1]
				_set_opp(nc + 2, ca)
				stack[-1] = nc
				check = true
				vert = cv[_prev(ca)]
				nxt = cv[_next(ca)]
				last_v += 1
				prv = last_v
				_map(nc + 2, prv)
				_map(nc, vert)
				_map(nc + 1, nxt)
			7:  # E
				stack.append(nc)
				check = true
				vert = last_v + 1
				nxt = vert + 1
				prv = nxt + 1
				last_v = prv
				if prv >= nv:
					return false
				_map(nc, vert)
				_map(nc + 1, nxt)
				_map(nc + 2, prv)
			_:
				return false
		if check:
			var enc_id := n_sym - i - 1
			while ts_n > 0 and src_sym[ts_n - 1] == enc_id:
				ts_n -= 1
				var top := stack[-1]
				var nac := _next(top) if src_edge[ts_n] == 1 else _prev(top)
				split_ids.append(n_sym - split_sym[ts_n] - 1)
				split_corners.append(nac)
	# 内側の面 (始まりの面)
	var f := n_sym
	while not stack.is_empty():
		var ca := stack[-1]
		stack.remove_at(stack.size() - 1)
		if _bit_read(start_face_dec):
			if f >= nf:
				return false
			var cb := _prev(ca)
			while opp[cb] >= 0:
				cb = _prev(opp[cb])
			var cc := _next(ca)
			while opp[cc] >= 0:
				cc = _next(opp[cc])
			var nc := f * 3
			_set_opp(nc, ca)
			_set_opp(nc + 1, cb)
			_set_opp(nc + 2, cc)
			var na := cv[_next(ca)]
			var nb := cv[_next(cb)]
			var ncc := cv[_next(cc)]
			_map(nc, nb)
			_map(nc + 1, ncc)
			_map(nc + 2, na)
			hole[nb] = 0
			hole[ncc] = 0
			hole[na] = 0
			f += 1
	nf = f
	cv.resize(nf * 3)
	opp.resize(nf * 3)
	# 属性の継ぎ目 (面の順に、向かいの面が後なら 1 ビット)
	seam_edge.clear()
	seam_vert.clear()
	for a in n_attr_data:
		var se := PackedByteArray()
		se.resize(nf * 3)
		var sv := PackedByteArray()
		sv.resize(nv)
		seam_edge.append(se)
		seam_vert.append(sv)
	for fc in nf:
		for k in 3:
			var c := fc * 3 + k
			var oc := opp[c]
			if oc < 0:
				for a in n_attr_data:
					_add_seam(a, c)
				continue
			if oc / 3 < fc:
				continue
			for a in n_attr_data:
				if _bit_read(seam_dec[a]):
					_add_seam(a, c)
	# 穴の縁の頂点は左端の角へ
	for v in nv:
		if hole[v]:
			_update_vertex_corner(v)
	# 属性ごとの頂点を作り直す
	acv.clear()
	aleft.clear()
	for a in n_attr_data:
		_recompute_vertices(a)
	_assign_points()
	return true


func _add_seam(a: int, c: int) -> void:
	var se: PackedByteArray = seam_edge[a]
	var sv: PackedByteArray = seam_vert[a]
	se[c] = 1
	sv[cv[_next(c)]] = 1
	sv[cv[_prev(c)]] = 1
	var oc := opp[c]
	if oc >= 0:
		se[oc] = 1
		sv[cv[_next(oc)]] = 1
		sv[cv[_prev(oc)]] = 1


func _update_vertex_corner(v: int) -> void:
	var first := vc[v]
	if first < 0:
		return
	var act := _swing_left(first)
	var c := first
	while act >= 0 and act != first:
		c = act
		act = _swing_left(act)
	if act != first:
		vc[v] = c


func _recompute_vertices(a: int) -> void:
	var m := PackedInt32Array()
	m.resize(nf * 3)
	m.fill(-1)
	var left := PackedInt32Array()
	var sv: PackedByteArray = seam_vert[a]
	var se: PackedByteArray = seam_edge[a]
	var n := 0
	for v in nv:
		var c := vc[v]
		if c < 0:
			continue
		var fid := n
		n += 1
		var first := c
		if sv[v]:
			var act := _aswing_left(a, first)
			var guard := 0
			while act >= 0 and guard < 1000:
				first = act
				act = _aswing_left(a, act)
				guard += 1
		m[first] = fid
		left.append(first)
		var act := _swing_right(first)
		while act >= 0 and act != first:
			if se[_next(act)]:
				fid = n
				n += 1
				left.append(act)
			m[act] = fid
			act = _swing_right(act)
	acv.append(m)
	aleft.append(left)


func _assign_points() -> void:
	c2p.resize(nf * 3)
	c2p.fill(-1)
	num_points = 0
	var na := acv.size()
	if na == 0:
		# 点 = 位置の頂点 (番号を詰める)
		var remap := PackedInt32Array()
		remap.resize(nv)
		remap.fill(-1)
		for c in nf * 3:
			var v := cv[c]
			if remap[v] < 0:
				remap[v] = num_points
				num_points += 1
			c2p[c] = remap[v]
		return
	for v in nv:
		var c := vc[v]
		if c < 0:
			continue
		var dedup := c
		if not hole[v]:
			for a in na:
				if not seam_vert[a][cv[c]]:
					continue
				var m: PackedInt32Array = acv[a]
				var vid := m[c]
				var act := _swing_right(c)
				var found := false
				while act != c and act >= 0:
					if m[act] != vid:
						dedup = act
						found = true
						break
					act = _swing_right(act)
				if found:
					break
		c = dedup
		c2p[c] = num_points
		num_points += 1
		var pc := c
		c = _swing_right(c)
		while c >= 0 and c != dedup:
			var s := false
			for a in na:
				if acv[a][c] != acv[a][pc]:
					s = true
					break
			if s:
				c2p[c] = num_points
				num_points += 1
			else:
				c2p[c] = c2p[pc]
			pc = c
			c = _swing_right(c)


# ---------------------------------------------------------------- 逐次の接続
func _sequential_connectivity() -> bool:
	nf = _var()
	var npts := _var()
	var meth := _u8()
	if not _sane(nf) or not _sane(npts):
		return false
	c2p.resize(nf * 3)
	if meth == 0:
		var s := _symbols(nf * 3, 1)
		var lastv := 0
		for i in nf * 3:
			var e := s[i]
			var dif := e >> 1
			if e & 1:
				dif = -dif
			lastv += dif
			c2p[i] = lastv
	else:
		for i in nf * 3:
			if npts < 256:
				c2p[i] = _u8()
			elif npts < 65536:
				c2p[i] = b.decode_u16(pos)
				pos += 2
			elif npts < (1 << 21):
				c2p[i] = _var()
			else:
				c2p[i] = _i32()
	num_points = npts
	return not bad


# ---------------------------------------------------------------- 属性
func _attributes(method: int) -> Dictionary:
	var n_dec := _u8()
	var dec_data := PackedInt32Array()
	var dec_type := PackedInt32Array()
	var dec_trav := PackedInt32Array()
	if method == 1:
		for i in n_dec:
			dec_data.append(_i8())
			dec_type.append(_u8())
			dec_trav.append(_u8())
	var decs: Array = []
	for i in n_dec:
		var na := _var()
		var atts: Array = []
		for j in na:
			atts.append({type = _u8(), dt = _u8(), comps = _u8(), norm = _u8(), uid = _var()})
		for j in na:
			atts[j].dec = _u8()
		decs.append(atts)
	if bad:
		return {}
	var out := {}
	var pos_vals := PackedInt32Array()     # 位置の量子化した整数 (UV・法線の予測に使う)
	var pos_map := PackedInt32Array()      # 点 → 位置の値の番号
	for i in n_dec:
		# 値の並び (どの角の頂点をどの順に符号化したか)
		var seq: Array
		if method == 1:
			if dec_trav[i] != 0:
				push_warning("Draco: 予測次数の巡回は未対応")
				return {}
			seq = _traverse(dec_data[i] if dec_type[i] == 1 else -1)
		else:
			seq = _seq_sequential()
		var e2c: PackedInt32Array = seq[0]     # 値の番号 → 角
		var v2e: PackedInt32Array = seq[1]     # (属性の) 頂点 → 値の番号
		var a_cv: PackedInt32Array = seq[2]    # 角 → (属性の) 頂点
		var a_idx: int = seq[3]                # 継ぎ目の番号 (-1 = 位置の表)
		var nval := e2c.size()
		# 点 → 値の番号
		var pmap := PackedInt32Array()
		pmap.resize(num_points)
		if method == 1:
			for c in nf * 3:
				pmap[c2p[c]] = v2e[a_cv[c]]
		else:
			for p in num_points:
				pmap[p] = p
		var atts: Array = decs[i]
		var ctx := {e2c = e2c, v2e = v2e, a_cv = a_cv, a_idx = a_idx, pos_vals = pos_vals, pos_map = pos_map}
		var port: Array = []
		for j in atts.size():
			port.append(_portable(atts[j], nval, ctx))
			if bad:
				return {}
		for j in atts.size():
			var at: Dictionary = atts[j]
			var res := {type = at.type, comps = at.comps, map = pmap}
			if port[j] is PackedFloat32Array:
				res.values = port[j]
				out[at.uid] = res
				continue
			var pv: PackedInt32Array = port[j]
			if at.dec == DEC_QUANT:
				var mins := PackedFloat32Array()
				for k in at.comps:
					mins.append(_f32())
				var rng := _f32()
				var qb := _u8()
				var delta := rng / float((1 << qb) - 1)
				var vals := PackedFloat32Array()
				vals.resize(pv.size())
				for k in pv.size():
					vals[k] = float(pv[k]) * delta + mins[k % at.comps]
				res.values = vals
				if at.type == 0 and pos_vals.is_empty():
					pos_vals = pv
					pos_map = pmap
			elif at.dec == DEC_NORMALS:
				var qb := _u8()
				var maxv := ((1 << qb) - 1) - 1
				var sc := 1.0 / float(maxv)
				var vals := PackedFloat32Array()
				vals.resize(nval * 3)
				for k in nval:
					var nrm := _oct_to_vec(float(pv[k * 2]) * sc, float(pv[k * 2 + 1]) * sc)
					vals[k * 3] = nrm.x
					vals[k * 3 + 1] = nrm.y
					vals[k * 3 + 2] = nrm.z
				res.values = vals
				res.comps = 3
			else:
				res.values = pv
				if at.dec == DEC_INTEGER and at.type == 0 and pos_vals.is_empty():
					pos_vals = pv
					pos_map = pmap
			out[at.uid] = res
			if bad:
				return {}
	# 点ごとの値に並べ直す
	for uid in out:
		var r: Dictionary = out[uid]
		var m: PackedInt32Array = r.map
		var comps: int = r.comps
		if r.values is PackedFloat32Array:
			var src: PackedFloat32Array = r.values
			var dst := PackedFloat32Array()
			dst.resize(num_points * comps)
			for p in num_points:
				var e := m[p] * comps
				for k in comps:
					dst[p * comps + k] = src[e + k]
			r.values = dst
		else:
			var src: PackedInt32Array = r.values
			var dst := PackedInt32Array()
			dst.resize(num_points * comps)
			for p in num_points:
				var e := m[p] * comps
				for k in comps:
					dst[p * comps + k] = src[e + k]
			r.values = dst
		r.erase("map")
	return out


func _seq_sequential() -> Array:
	var e2c := PackedInt32Array()
	e2c.resize(num_points)
	for i in num_points:
		e2c[i] = i
	return [e2c, e2c, PackedInt32Array(), -1]


## 深さ優先の巡回で値の順を決める。a = 継ぎ目の番号 (-1 = 位置の角の表)
func _traverse(a: int) -> Array:
	var m: PackedInt32Array = cv if a < 0 else acv[a]
	var nverts := nv
	if a >= 0:
		nverts = (aleft[a] as PackedInt32Array).size()
	var e2c := PackedInt32Array()
	var v2e := PackedInt32Array()
	v2e.resize(maxi(nverts, nv))
	v2e.fill(-1)
	var vvis := PackedByteArray()
	vvis.resize(maxi(nverts, nv))
	var fvis := PackedByteArray()
	fvis.resize(nf)
	var stack := PackedInt32Array()
	for f in nf:
		var c0 := f * 3
		if fvis[f]:
			continue
		stack.clear()
		stack.append(c0)
		var nvx := m[_next(c0)]
		var pvx := m[_prev(c0)]
		if not vvis[nvx]:
			vvis[nvx] = 1
			v2e[nvx] = e2c.size()
			e2c.append(_next(c0))
		if not vvis[pvx]:
			vvis[pvx] = 1
			v2e[pvx] = e2c.size()
			e2c.append(_prev(c0))
		while not stack.is_empty():
			var c := stack[-1]
			if c < 0 or fvis[c / 3]:
				stack.remove_at(stack.size() - 1)
				continue
			while true:
				fvis[c / 3] = 1
				var vx := m[c]
				if not vvis[vx]:
					var onb := _on_boundary(a, vx)
					vvis[vx] = 1
					v2e[vx] = e2c.size()
					e2c.append(c)
					if not onb:
						c = _right(a, c)
						continue
				var rc := _right(a, c)
				var lc := _left(a, c)
				var rv := rc < 0 or fvis[rc / 3]
				var lv := lc < 0 or fvis[lc / 3]
				if rv:
					if lv:
						stack.remove_at(stack.size() - 1)
						break
					c = lc
				else:
					if lv:
						c = rc
					else:
						stack[-1] = lc
						stack.append(rc)
						break
	return [e2c, v2e, m, a]


func _right(a: int, c: int) -> int:
	if c < 0:
		return -1
	return _opp(_next(c)) if a < 0 else _aopp(a, _next(c))


func _left(a: int, c: int) -> int:
	if c < 0:
		return -1
	return _opp(_prev(c)) if a < 0 else _aopp(a, _prev(c))


func _on_boundary(a: int, v: int) -> bool:
	if a < 0:
		var c := vc[v]
		return c < 0 or _swing_left(c) < 0
	var left: PackedInt32Array = aleft[a]
	var c := left[v]
	return c < 0 or _aswing_left(a, c) < 0


# ---------------------------------------------------------------- 値 (予測を戻すところまで)
func _portable(at: Dictionary, nval: int, ctx: Dictionary) -> Variant:
	var comps: int = at.comps
	if at.dec == DEC_GENERIC:
		# そのままの値 (浮動小数点はそのまま)
		if at.dt == 9:
			if pos + nval * comps * 4 > b.size():
				bad = true
				return PackedFloat32Array()
			var fv := b.slice(pos, pos + nval * comps * 4).to_float32_array()
			pos += nval * comps * 4
			return fv
		var out := PackedInt32Array()
		out.resize(nval * comps)
		for i in nval * comps:
			out[i] = _read_dt(at.dt)
		return out
	var pred := _i8()
	var tr := -1
	if pred != PRED_NONE:
		tr = _i8()
	var nc := 2 if at.dec == DEC_NORMALS else comps
	var n := nval * nc
	var compressed := _u8()
	var vals := PackedInt32Array()
	if compressed > 0:
		vals = _symbols(n, nc)
	else:
		var nb := _u8()
		vals.resize(n)
		for i in n:
			var v := 0
			for k in nb:
				v |= _u8() << (8 * k)
			if nb == 4 and v >= 0x80000000:
				v -= 0x100000000
			vals[i] = v
	if bad:
		return vals
	var positive := pred != PRED_NONE and tr == TR_OCT
	if n > 0 and not positive:
		for i in n:
			var v := vals[i]
			vals[i] = (v >> 1) if (v & 1) == 0 else -(v >> 1) - 1
	if pred == PRED_NONE:
		return vals
	var p := {pred = pred, tr = tr, nc = nc}
	# 予測のデータ
	if pred == PRED_MULTI:
		var crease: Array = []
		for i in 4:
			var nflags := _var()
			var fl := PackedByteArray()
			if nflags > 0:
				var d := _bit_dec_start()
				fl.resize(nflags)
				for j in nflags:
					fl[j] = 1 if _bit_read(d) else 0
			crease.append(fl)
		p.crease = crease
	elif pred == PRED_TEX:
		var no := _i32()
		var d := _bit_dec_start()
		var ori := PackedByteArray()
		ori.resize(maxi(no, 0))
		var lo := true
		for i in no:
			if not _bit_read(d):
				lo = not lo
			ori[i] = 1 if lo else 0
		p.ori = ori
	if pred == PRED_NORMAL:
		_transform_data(p)
		var d := _bit_dec_start()
		var flip := PackedByteArray()
		flip.resize(nval)
		for i in nval:
			flip[i] = 1 if _bit_read(d) else 0
		p.flip = flip
	else:
		_transform_data(p)
	if bad:
		return vals
	return _original(vals, nval, p, ctx)


func _read_dt(dt: int) -> int:
	match dt:
		1:
			return _i8()
		2, 11:
			return _u8()
		3:
			var v := b.decode_s16(pos)
			pos += 2
			return v
		4:
			var v := b.decode_u16(pos)
			pos += 2
			return v
	return _i32()


func _transform_data(p: Dictionary) -> void:
	if p.tr == TR_WRAP:
		p.min = _i32()
		p.max = _i32()
	elif p.tr == TR_OCT:
		var mq := _i32()
		_i32()
		var qb := 0
		var x := mq
		while x != 0:
			qb += 1
			x >>= 1
		p.maxq = (1 << qb) - 1
		p.center = ((1 << qb) - 2) / 2


## 予測 + 補正 → 元の値 (out の dst 位置へ)
func _apply(p: Dictionary, pred: PackedInt32Array, out: PackedInt32Array, dst: int) -> void:
	if p.tr == TR_WRAP:
		var mn: int = p.min
		var mx: int = p.max
		var dif := 1 + mx - mn
		for k in pred.size():
			var pv := clampi(pred[k], mn, mx)
			var o := pv + out[dst + k]
			if o > mx:
				o -= dif
			elif o < mn:
				o += dif
			out[dst + k] = o
	elif p.tr == TR_OCT:
		var r := _oct_orig(pred[0], pred[1], out[dst], out[dst + 1], p.center, p.maxq)
		out[dst] = r.x
		out[dst + 1] = r.y
	else:
		for k in pred.size():
			out[dst + k] += pred[k]


func _original(vals: PackedInt32Array, nval: int, p: Dictionary, ctx: Dictionary) -> PackedInt32Array:
	var nc: int = p.nc
	var e2c: PackedInt32Array = ctx.e2c
	var v2e: PackedInt32Array = ctx.v2e
	var m: PackedInt32Array = ctx.a_cv
	var a: int = ctx.a_idx
	var out := vals
	var pred := PackedInt32Array()
	pred.resize(nc)
	match p.pred:
		PRED_DIFF:
			if nval > 0:
				_apply(p, pred, out, 0)
			for i in range(1, nval):
				for k in nc:
					pred[k] = out[(i - 1) * nc + k]
				_apply(p, pred, out, i * nc)
		PRED_PARA:
			if nval > 0:
				_apply(p, pred, out, 0)
			for i in range(1, nval):
				var c := e2c[i]
				if not _para(i, c, out, nc, pred, m, v2e, a):
					for k in nc:
						pred[k] = out[(i - 1) * nc + k]
				_apply(p, pred, out, i * nc)
		PRED_MULTI:
			var crease: Array = p.crease
			var cpos := PackedInt32Array([0, 0, 0, 0])
			var preds: Array = []
			for k in 4:
				var pk := PackedInt32Array()
				pk.resize(nc)
				preds.append(pk)
			if nval > 0:
				_apply(p, pred, out, 0)
			for i in range(1, nval):
				var start := e2c[i]
				var c := start
				var np := 0
				var first := true
				while c >= 0:
					if _para(i, c, out, nc, preds[np], m, v2e, a):
						np += 1
						if np == 4:
							break
					if first:
						c = _aswing_left_d(a, c)
					else:
						c = _aswing_right_d(a, c)
					if c == start:
						break
					if c < 0 and first:
						first = false
						c = _aswing_right_d(a, start)
				var used := 0
				pred.fill(0)
				if np > 0:
					var ctxi := np - 1
					var fl: PackedByteArray = crease[ctxi]
					for j in np:
						var cr := false
						if cpos[ctxi] < fl.size():
							cr = fl[cpos[ctxi]] != 0
						cpos[ctxi] += 1
						if not cr:
							used += 1
							var pj: PackedInt32Array = preds[j]
							for k in nc:
								pred[k] += pj[k]
				if used == 0:
					for k in nc:
						pred[k] = out[(i - 1) * nc + k]
				else:
					for k in nc:
						pred[k] = _idiv(pred[k], used)
				_apply(p, pred, out, i * nc)
		PRED_TEX:
			var ori: PackedByteArray = p.ori
			var oi := ori.size()
			for i in nval:
				var c := e2c[i]
				var nx := v2e[m[_next(c)]]
				var pr := v2e[m[_prev(c)]]
				var done := false
				if pr < i and nx < i:
					var nu := Vector2i(out[nx * 2], out[nx * 2 + 1])
					var pu := Vector2i(out[pr * 2], out[pr * 2 + 1])
					if nu == pu:
						pred[0] = pu.x
						pred[1] = pu.y
						done = true
					else:
						var tp := _pos_of(i, ctx)
						var np3 := _pos_of(nx, ctx)
						var pp3 := _pos_of(pr, ctx)
						var pn := pp3 - np3
						var pn2: int = pn[0] * pn[0] + pn[1] * pn[1] + pn[2] * pn[2]
						if pn2 != 0:
							var cn := tp - np3
							var cdp: int = pn[0] * cn[0] + pn[1] * cn[1] + pn[2] * cn[2]
							var puv := pu - nu
							var xu: int = nu.x * pn2 + puv.x * cdp
							var xv: int = nu.y * pn2 + puv.y * cdp
							var xp := [np3[0] + _idiv(cdp * pn[0], pn2), np3[1] + _idiv(cdp * pn[1], pn2), np3[2] + _idiv(cdp * pn[2], pn2)]
							var d0: int = tp[0] - xp[0]
							var d1: int = tp[1] - xp[1]
							var d2: int = tp[2] - xp[2]
							var cx2: int = d0 * d0 + d1 * d1 + d2 * d2
							var ns := _isqrt(cx2 * pn2)
							var cu: int = puv.y * ns
							var cvv: int = -puv.x * ns
							if oi <= 0:
								bad = true
								return out
							oi -= 1
							if ori[oi]:
								pred[0] = _idiv(xu + cu, pn2)
								pred[1] = _idiv(xv + cvv, pn2)
							else:
								pred[0] = _idiv(xu - cu, pn2)
								pred[1] = _idiv(xv - cvv, pn2)
							done = true
				if not done:
					var off := -1
					if pr < i:
						off = pr * 2
					if nx < i:
						off = nx * 2
					elif i > 0:
						off = (i - 1) * 2
					if off < 0:
						pred[0] = 0
						pred[1] = 0
					else:
						pred[0] = out[off]
						pred[1] = out[off + 1]
				_apply(p, pred, out, i * 2)
		PRED_NORMAL:
			var flip: PackedByteArray = p.flip
			var center: int = p.center
			var maxv: int = p.maxq - 1
			for i in nval:
				var c := e2c[i]
				var n3 := _geo_normal(c, ctx)
				# 正規化 (L1 で center に)
				var s: int = absi(n3[0]) + absi(n3[1]) + absi(n3[2])
				if s == 0:
					n3 = [center, 0, 0]
				else:
					n3[0] = _idiv(n3[0] * center, s)
					n3[1] = _idiv(n3[1] * center, s)
					var r: int = center - absi(n3[0]) - absi(n3[1])
					n3[2] = r if n3[2] >= 0 else -r
				if flip[i]:
					n3 = [-n3[0], -n3[1], -n3[2]]
				var st := _vec_to_oct(n3, center, maxv)
				pred[0] = st.x
				pred[1] = st.y
				_apply(p, pred, out, i * 2)
		_:
			bad = true
	return out


static func _idiv(x: int, y: int) -> int:
	# C++ と同じ 0 へ向けた切り捨て
	var q := absi(x) / absi(y)
	return q if (x >= 0) == (y >= 0) else -q


static func _isqrt(n: int) -> int:
	if n <= 0:
		return 0
	var act := n
	var r := 1
	while act >= 2:
		r *= 2
		act /= 4
	while true:
		r = (r + n / r) / 2
		if r * r <= n:
			break
	return r


func _aswing_left_d(a: int, c: int) -> int:
	return _swing_left(c) if a < 0 else _aswing_left(a, c)


func _aswing_right_d(a: int, c: int) -> int:
	if a < 0:
		return _swing_right(c)
	return _prev(_aopp(a, _prev(c)))


func _para(i: int, c: int, data: PackedInt32Array, nc: int, outp: PackedInt32Array,
		m: PackedInt32Array, v2e: PackedInt32Array, a: int) -> bool:
	var oc := _opp(c) if a < 0 else _aopp(a, c)
	if oc < 0:
		return false
	var vo := v2e[m[oc]]
	var vn := v2e[m[_next(oc)]]
	var vp := v2e[m[_prev(oc)]]
	if vo < i and vn < i and vp < i:
		for k in nc:
			outp[k] = data[vn * nc + k] + data[vp * nc + k] - data[vo * nc + k]
		return true
	return false


func _pos_of(entry: int, ctx: Dictionary) -> Vector3i:
	var e2c: PackedInt32Array = ctx.e2c
	var pv: PackedInt32Array = ctx.pos_vals
	var pm: PackedInt32Array = ctx.pos_map
	var mi := pm[c2p[e2c[entry]]] * 3
	return Vector3i(pv[mi], pv[mi + 1], pv[mi + 2])


func _pos_corner(c: int, ctx: Dictionary) -> Vector3i:
	var v2e: PackedInt32Array = ctx.v2e
	var m: PackedInt32Array = ctx.a_cv
	return _pos_of(v2e[m[c]], ctx)


func _geo_normal(c0: int, ctx: Dictionary) -> Array:
	var a: int = ctx.a_idx
	var pc := _pos_corner(c0, ctx)
	var nx := 0
	var ny := 0
	var nz := 0
	var c := c0
	var left_tr := true
	var guard := 0
	while c >= 0 and guard < 1000:
		guard += 1
		var dn := _pos_corner(_next(c), ctx) - pc
		var dp := _pos_corner(_prev(c), ctx) - pc
		nx += dn.y * dp.z - dn.z * dp.y
		ny += dn.z * dp.x - dn.x * dp.z
		nz += dn.x * dp.y - dn.y * dp.x
		if left_tr:
			c = _aswing_left_d(a, c)
			if c < 0:
				c = _aswing_right_d(a, c0)
				left_tr = false
			elif c == c0:
				c = -1
		else:
			c = _aswing_right_d(a, c)
	var s: int = absi(nx) + absi(ny) + absi(nz)
	var ub := 1 << 29
	if s > ub:
		var q := s / ub
		nx = _idiv(nx, q)
		ny = _idiv(ny, q)
		nz = _idiv(nz, q)
	return [nx, ny, nz]


static func _vec_to_oct(v: Array, center: int, maxv: int) -> Vector2i:
	var s := 0
	var t := 0
	if v[0] >= 0:
		s = v[1] + center
		t = v[2] + center
	else:
		s = absi(v[2]) if v[1] < 0 else maxv - absi(v[2])
		t = absi(v[1]) if v[2] < 0 else maxv - absi(v[1])
	# 縁の向きをそろえる
	if (s == 0 and t == 0) or (s == 0 and t == maxv) or (s == maxv and t == 0):
		s = maxv
		t = maxv
	elif s == 0 and t > center:
		t = center - (t - center)
	elif s == maxv and t < center:
		t = center + (center - t)
	elif t == maxv and s < center:
		s = center + (center - s)
	elif t == 0 and s > center:
		s = center - (s - center)
	return Vector2i(s, t)


static func _invert_diamond(p: Vector2i, center: int) -> Vector2i:
	var ss := 0
	var st := 0
	if p.x >= 0 and p.y >= 0:
		ss = 1
		st = 1
	elif p.x <= 0 and p.y <= 0:
		ss = -1
		st = -1
	else:
		ss = 1 if p.x > 0 else -1
		st = 1 if p.y > 0 else -1
	var cs := ss * center
	var ct := st * center
	var s := 2 * p.x - cs
	var t := 2 * p.y - ct
	if ss * st >= 0:
		var tmp := s
		s = -t
		t = -tmp
	else:
		var tmp := s
		s = t
		t = tmp
	return Vector2i(_idiv(s + cs, 2), _idiv(t + ct, 2))


static func _rot(p: Vector2i, n: int) -> Vector2i:
	match n:
		1:
			return Vector2i(p.y, -p.x)
		2:
			return Vector2i(-p.x, -p.y)
		3:
			return Vector2i(-p.y, p.x)
	return p


static func _mod_max(x: int, center: int, maxq: int) -> int:
	if x > center:
		return x - maxq
	if x < -center:
		return x + maxq
	return x


static func _oct_orig(ps: int, pt: int, cs: int, ct: int, center: int, maxq: int) -> Vector2i:
	var pred := Vector2i(ps - center, pt - center)
	var in_diamond := absi(pred.x) + absi(pred.y) <= center
	if not in_diamond:
		pred = _invert_diamond(pred, center)
	var bottom_left := (pred.x == 0 and pred.y == 0) or (pred.x < 0 and pred.y <= 0)
	var rc := 0
	if pred.x == 0:
		if pred.y == 0:
			rc = 0
		elif pred.y > 0:
			rc = 3
		else:
			rc = 1
	elif pred.x > 0:
		rc = 2 if pred.y >= 0 else 1
	else:
		rc = 0 if pred.y <= 0 else 3
	if not bottom_left:
		pred = _rot(pred, rc)
	var o := Vector2i(_mod_max(pred.x + cs, center, maxq), _mod_max(pred.y + ct, center, maxq))
	if not bottom_left:
		o = _rot(o, (4 - rc) % 4)
	if not in_diamond:
		o = _invert_diamond(o, center)
	return o + Vector2i(center, center)


static func _oct_to_vec(in_s: float, in_t: float) -> Vector3:
	var s := in_s
	var t := in_t
	var spt := s + t
	var smt := s - t
	var xs := 1.0
	if not (spt >= 0.5 and spt <= 1.5 and smt >= -0.5 and smt <= 0.5):
		xs = -1.0
		if spt <= 0.5:
			s = 0.5 - in_t
			t = 0.5 - in_s
		elif spt >= 1.5:
			s = 1.5 - in_t
			t = 1.5 - in_s
		elif smt <= -0.5:
			s = in_t - 0.5
			t = in_s + 0.5
		else:
			s = in_t + 0.5
			t = in_s - 0.5
		spt = s + t
		smt = s - t
	var y := 2.0 * s - 1.0
	var z := 2.0 * t - 1.0
	var x := minf(minf(2.0 * spt - 1.0, 3.0 - 2.0 * spt), minf(2.0 * smt + 1.0, 1.0 - 2.0 * smt)) * xs
	var v := Vector3(x, y, z)
	var l2 := v.length_squared()
	if l2 < 1e-6:
		return Vector3.ZERO
	return v / sqrt(l2)
