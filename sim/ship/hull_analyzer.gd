class_name HullAnalyzer
extends RefCounted
## 読み込んだ 3D モデルの形から、物理で使う船体と、重さ・重心・慣性・復原力・機関の大きさを決める。
##
## 1) 向きと大きさ: glTF は「上 = +Y」、STL は「上 = +Z」が決まり。いちばん長い水平の向きを船の
##    前後とし、船首は水面下の断面が細い方 (船尾は幅のある船尾板や丸い船尾) とみなす。
##    単位は glTF が m。数百 m を超える長さは mm で作られたものとみなす。どれも画面で直せる。
## 2) 物理の船体 (外殻): モデルを前後に並べた 128 の細かい断面 (船首・船尾ほど細かい) で切り、
##    各高さでの左右の外側の幅を測る。そのうち 28 枚 (13 枚はほぼ等間隔、残りは球状船首・船首材・
##    船尾の張り出し・船尾板のように形が急に変わる所) を選んで、閉じた船体を作り直す。こうすると
##    - 穴のあいたモデル、面の向きがばらばらのモデル、船内の部屋や機械もそのまま使える
##    - 100万三角形の細かいモデルでも、物理は 2,000 三角形ほどで軽い
##    - 左右対称にそろえるので、止まっているのにひとりでに回ったりしない
##    断面の中で面がつながっていない所 (球状船首と船首材の間、船尾の張り出しの下の水) は埋めない。
##    船体から離れたスクリュー・舵・軸の覆いなどの小さな部品は船体に入れない。
##    甲板より上 (船室など) は、断面の幅が急に狭くなる高さを甲板とみなして外す。
## 3) 静水力: 排水容積と浮心 (三角形の静水圧の積分)、水線面の 2 次モーメント I_T、
##    BM = I_T / V、GM = KB + BM - KG。
## 4) 重さ: 喫水を決めれば、押しのける水の重さが船の重さ (アルキメデス)。喫水が
##    分からなければ型深さの 55% (小型の作業船・漁船の目安) とする。重さを入れれば喫水を逆算する。
##    モデルの原点が船体の高さの途中にあれば、そこを喫水線として作られたものとみなす。
## 5) 重心の高さ KG: 船体と上部構造を同じ厚さの板とみなしたときの重心 (重さの 6 割) と、
##    船底の機関・バラスト (4 割) の重ね合わせ。GM が小型船の最低限
##    (IMO の漁船基準 0.35 m、または幅の 4%) より小さくなる場合はバラストで下げたとする。
## 6) 慣性: 回転半径の目安 横揺れ 0.40 B、縦揺れ・回頭 0.25 L (ITTC の推奨値の範囲)。
## 7) 機関: 船長で決まる速さ (フルード数 0.35) で、抵抗の 15% 増し (航海の余裕) に
##    釣り合うプロペラ推力を、船体の形から計算した抵抗 (HullResistance) から逆算する。
##    最高速力を指定したら、静かな海でその速さで抵抗と推力が釣り合う大きさにする。
## 8) 風: モデル全体を横と正面から見た水面より上の影の面積と中心 (WindLoad)。

const RULE := 3
const RHO := 1025.0
const G := 9.81
## 形を調べる細かい断面の数と、横の升目の数
const FINE_STATIONS := 128
## 細かい断面を船首・船尾に寄せる強さ (0 = 等間隔)
const END_REFINE := 0.8
const COLS := 48
## 物理の船体に使う断面の数 (そのうち UNIFORM_STATIONS 枚はほぼ等間隔、残りは形が急に変わる所)
const STATIONS := 28
const UNIFORM_STATIONS := 13
const FINE_LEVELS := 200
## 物理の船体の断面の刻み (喫水線より下、上)
const LEVELS_BELOW := 8
## 喫水線より上の段の数は乾舷の高さに合わせて増やす (客船のように乾舷が高い船でも角張らない)
const LEVELS_ABOVE_MIN := 3
const LEVELS_ABOVE_MAX := 10

## 読み込んだモデルの三角形 (モデルの根の座標)
var raw_tris := PackedVector3Array()
## 部品 (メッシュの面のまとまり) ごとの raw_tris の最初の番号 (空なら全体で 1 つ)
var part_starts := PackedInt32Array()
## 帆の部品の番号 (船体の形・重心・風の抵抗に入れない。力は SailRig が計算する)
var sail_parts := {}
var source_format := "gltf"

# ---- 画面から変えられる設定 ----
## 全長 [m] (0 = ファイルの単位のまま。極端な値なら mm/cm とみなす)
var length_overall := 0.0
## 自動で決めた向きのあとに掛ける回転 (画面のボタン)
var extra_rotation := Basis.IDENTITY
## 画面の「前後反転」: 自動で決めた船首の向きを逆にする (向きを回しても船首は形から決め直すので、回転では反転できない)
var flip_bow := false
## 自動で決める規則の版。1 = 前の規則 (船首は端の水面下の細さ、喫水は型深さの 55% だけ)。
## 2 = 船首は端から 2 割入った所の幅、大きな船の喫水は幅からも決める。
## 3 = 左右・上下の向きを、間引かずに全部の三角形で決める (2 までは 40 万枚以上のモデルで、左右交互に並んだ面の
##     片舷だけを数えて、船を横倒しにすることがあった)。
## 保存した船の「前後反転」は保存したときの規則が基準なので、記録の版 (ship.rule) のまま計算する
var rule := RULE
## 前の計算と同じ縮尺のまま計算する (少し傾けただけのとき。length_overall は使わない)
var keep_scale := false
## 潜水艦: 丸い船体の上の細い甲板まで全部を船体とみなし、喫水は予備浮力 12 % ほどになる深さにする
var submarine := false
## 喫水 [m] (0 = 自動)
var draft := 0.0
## 質量 [t] (0 = 喫水から決める)。draft より優先
var mass_t := 0.0
## 重心の高さ KG (竜骨から) [m] (0 = 自動)
var kg := 0.0
## 最高速力 [ノット] (0 = 自動: フルード数 0.35 に 15% の余裕)。
## 入れると、静かな海で全速にしたときにこの速さになる推力を、船体の抵抗から逆算する。
var max_speed_kn := 0.0

# ---- 途中結果 ----
var _auto_basis := Basis.IDENTITY
var _scale := 1.0
var _flip := false


func _init(tris := PackedVector3Array(), fmt := "gltf") -> void:
	raw_tris = tris
	source_format = fmt


static func from_model(model: Node3D) -> HullAnalyzer:
	var fmt: String = model.get_meta("source_format", "gltf")
	var starts := []
	SailRig.restore(model)
	var owners := []
	var an := HullAnalyzer.new(ModelLoader.collect_triangles(model, starts, owners), fmt)
	an.part_starts = PackedInt32Array(starts)
	for i in owners.size():
		if SailRig.is_sail_name(owners[i]):
			an.sail_parts[i] = true
	return an


## 90°ずつ回しただけの向きか
static func _square(b: Basis) -> bool:
	for c in [b.x, b.y, b.z]:
		if maxf(absf(c.x), maxf(absf(c.y), absf(c.z))) < 0.99999:
			return false
	return true


## 画面で船の座標の向き d だけ回したいときの、新しい extra_rotation。b = 今のモデルの置き方の回転
func turned_rotation(d: Basis, b: Basis) -> Basis:
	var e := extra_rotation.orthonormalized()
	var f := b.orthonormalized() * (e * _auto_basis).inverse()   # 船首の向きの決め直し (前後反転) の分
	return (f.inverse() * d * f * e).orthonormalized()


## 計算する。重い (細かいモデルで数秒) のでスマホでは別スレッドで呼ぶ。
## threaded: 造波抵抗の表を別スレッドで作る (false ならここで作り終える)
func analyze(threaded := true) -> HullSpec:
	var spec := HullSpec.new()
	if raw_tris.size() < 12:
		spec.notes.append("三角形が少なすぎます")
		return null

	# ---- 1) 向き・大きさ ----
	var bmin := raw_tris[0]
	var bmax := raw_tris[0]
	for p in raw_tris:
		bmin = bmin.min(p)
		bmax = bmax.max(p)
	var ext := bmax - bmin
	var conv_up := 2 if source_format == "stl" else 1
	var up := conv_up
	var lon := -1
	# 船は左右対称だが、前後・上下は対称でない。いちばん鏡に映した形に近い向きを左右とする
	var lateral := _symmetric_axis(raw_tris, bmin, ext, rule < 3)
	if lateral >= 0:
		var a := (lateral + 1) % 3
		var b := (lateral + 2) % 3
		var other := b if conv_up == a else a
		if (conv_up == a or conv_up == b) and ext[conv_up] <= ext[other]:
			up = conv_up
		else:
			# 決まりと長さが食い違う (寝かせたモデル、または長さより高いマストの帆船)。
			# 上下の向きでは、面の大部分 (船体) が下の端に寄り、真ん中にはマストくらいしか無い。
			# 前後の向きでは船体が端から端まで続く。真ん中の半分にある面の割合が小さい方を上下とする
			var fa := _central_fraction(raw_tris, bmin, ext, a, rule < 3)
			var fb := _central_fraction(raw_tris, bmin, ext, b, rule < 3)
			up = a if fa < fb else b
		lon = b if up == a else a
	else:
		if ext[up] > 1.5 * maxf(ext[(up + 1) % 3], ext[(up + 2) % 3]):
			# 上下の向きがいちばん長い: 寝かせて作られたモデル。もう一つの決まりを試す
			up = 1 if up == 2 else 2
		var a1 := (up + 1) % 3
		var a2 := (up + 2) % 3
		lon = a1 if ext[a1] >= ext[a2] else a2
	var u := Vector3.ZERO
	u[up] = 1.0
	var l := Vector3.ZERO
	l[lon] = 1.0
	var r := u.cross(l)
	_auto_basis = Basis(r, u, l).transposed()
	# 長さは、画面のボタンで回したあとの前後で測る。回す前の前後で測ると、自動の向きが 90°違っていて
	# 回して直した船では、幅や高さを全長に合わせてしまい、何倍も大きくなる (信濃: 267 m が 1,226 m)
	var turned := AABB(Vector3.ZERO, ext)
	turned = Transform3D(extra_rotation * _auto_basis, Vector3.ZERO) * turned
	var raw_len := maxf(turned.size.z, 1.0e-6)
	if not _square(extra_rotation):
		# 斜めに回したモデルは、箱でなく形そのものの前後の長さで測る
		var row := extra_rotation * _auto_basis
		var dir := Vector3(row.x.z, row.y.z, row.z.z)
		var z0 := INF
		var z1 := -INF
		for p in raw_tris:
			var z := dir.dot(p)
			z0 = minf(z0, z)
			z1 = maxf(z1, z)
		raw_len = maxf(z1 - z0, 1.0e-6)
	if keep_scale:
		pass
	elif length_overall > 0.0:
		_scale = length_overall / raw_len
	else:
		_scale = 1.0
		if raw_len > 600.0:
			_scale = 0.001   # mm
		elif raw_len > 400.0 and source_format == "stl":
			_scale = 0.01
		elif raw_len < 0.5:
			_scale = 100.0   # 模型のような小ささなら cm 扱いではなく 100 倍 (m の模型→実物)
	var basis := extra_rotation * _auto_basis.scaled(Vector3.ONE * _scale)
	var xf := Transform3D(basis, Vector3.ZERO)
	var tris: PackedVector3Array = xf * raw_tris

	bmin = tris[0]
	bmax = tris[0]
	for p in tris:
		bmin = bmin.min(p)
		bmax = bmax.max(p)
	var center := Vector3((bmin.x + bmax.x) * 0.5, 0.0, (bmin.z + bmax.z) * 0.5)
	var Loa := bmax.z - bmin.z
	spec.length_overall = Loa

	# ---- 2) 断面で切る ----
	# 前後に細かく FINE_STATIONS 枚の断面で切り、各断面を (高さ FINE_LEVELS 段 × 横 COLS 列) の升目に分けて、
	# 升目ごとにそこを通る面の左右の端を記録する。升目でつながった面を「かたまり」として分けると、
	#   - 船体から離れて浮いているスクリュー・舵・軸の覆い・救命艇などを船体の幅に入れずにすむ
	#   - 球状船首 (バルバスバウ) と斜めの船首材のあいだ、船尾の張り出しの下などの水の所を埋めずにすむ
	# (前の作り方は断面ごとの一番外側の幅だけを見て、高さ方向のすき間を補っていたので、どちらも船体に入っていた)
	var NF := FINE_STATIONS
	var NL := FINE_LEVELS
	var NX := COLS
	var z0 := bmin.z + 0.002 * Loa
	var z1 := bmax.z - 0.002 * Loa
	# 断面の位置 (モデルの中央から)。船首・船尾の近くを細かく (端で中央の 1/9 の間隔):
	# 球状船首や船尾の張り出しは船の長さの数 % しかない
	var zrel := PackedFloat32Array()
	zrel.resize(NF)
	for i in NF:
		var s := float(i) / (NF - 1)
		zrel[i] = z0 - center.z + (z1 - z0) * (s - END_REFINE * sin(TAU * s) / TAU)
	var y0 := bmin.y
	var dy := (bmax.y - bmin.y) / (NL - 1)
	var x0 := bmin.x - center.x
	var dxc := maxf(bmax.x - bmin.x, 1.0e-6) / NX
	var cmin := PackedFloat32Array()
	var cmax := PackedFloat32Array()
	cmin.resize(NF * NL * NX)
	cmax.resize(NF * NL * NX)
	cmin.fill(1.0e9)
	cmax.fill(-1.0e9)
	# 段の高さちょうど (帯の中心の線) で面が通る左右の端。幅はこちらで測る (帯の端で測ると
	# 傾いた外板の幅を帯の半分だけ大きく見てしまう)
	var lmin := cmin.duplicate()
	var lmax := cmax.duplicate()
	var shell_area := 0.0
	var shell_y := 0.0
	var sail_tri := _sail_tris(tris, bmin, bmax)
	var skip := _appendage_parts(tris, part_starts, center, Loa, bmax.x - bmin.x, sail_tri)
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t] - center
		var b := tris[t + 1] - center
		var c := tris[t + 2] - center
		if not sail_tri.is_empty() and sail_tri[t / 3] == 1:
			continue
		var ar := 0.5 * (b - a).cross(c - a).length()
		shell_area += ar
		shell_y += ar * (a.y + b.y + c.y) / 3.0
		if not skip.is_empty() and skip[t / 3] == 1:
			continue
		var tz0 := minf(a.z, minf(b.z, c.z))
		var tz1 := maxf(a.z, maxf(b.z, c.z))
		var i0 := zrel.bsearch(tz0)
		var i1 := zrel.bsearch(tz1, false) - 1
		for i in range(i0, i1 + 1):
			var zs := zrel[i]
			var pts: Array[Vector2] = []
			_cut(a, b, zs, pts)
			_cut(b, c, zs, pts)
			_cut(c, a, zs, pts)
			if pts.size() < 2:
				continue
			var p := pts[0]
			var q := pts[1]
			if p.y > q.y:
				var tmp := p
				p = q
				q = tmp
			# 升目の高さの座標 (段 lv の中心が lv·dy)
			var py := p.y + center.y - y0
			var qy := q.y + center.y - y0
			var l0 := clampi(int(floor(py / dy + 0.5)), 0, NL - 1)
			var l1 := clampi(int(floor(qy / dy + 0.5)), 0, NL - 1)
			var flat := qy - py < 1.0e-9
			for lv in range(l0, l1 + 1):
				var xa := minf(p.x, q.x)
				var xb := maxf(p.x, q.x)
				if not flat:
					# 線分のうち、この段の帯 [lv - ½, lv + ½]·dy に入る部分
					xa = lerpf(p.x, q.x, (clampf((lv - 0.5) * dy, py, qy) - py) / (qy - py))
					xb = lerpf(p.x, q.x, (clampf((lv + 0.5) * dy, py, qy) - py) / (qy - py))
					if xa > xb:
						var tx := xa
						xa = xb
						xb = tx
				var c0 := clampi(int((xa - x0) / dxc), 0, NX - 1)
				var c1 := clampi(int((xb - x0) / dxc), 0, NX - 1)
				var base := (i * NL + lv) * NX
				var yl := lv * dy
				if flat:
					if absf(py - yl) < 1.0e-6 * dy:
						for col in range(c0, c1 + 1):
							lmin[base + col] = minf(lmin[base + col], maxf(xa, x0 + col * dxc))
							lmax[base + col] = maxf(lmax[base + col], minf(xb, x0 + (col + 1) * dxc))
				elif yl >= py and yl <= qy:
					var xl := lerpf(p.x, q.x, (yl - py) / (qy - py))
					var kl := base + clampi(int((xl - x0) / dxc), 0, NX - 1)
					lmin[kl] = minf(lmin[kl], xl)
					lmax[kl] = maxf(lmax[kl], xl)
				for col in range(c0, c1 + 1):
					var k := base + col
					var lo := maxf(xa, x0 + col * dxc)
					var hi := minf(xb, x0 + (col + 1) * dxc)
					if lo < cmin[k]:
						cmin[k] = lo
					if hi > cmax[k]:
						cmax[k] = hi

	# 断面ごとに、升目でつながった面 (斜めも含む 8 近傍) をかたまりに分ける
	var SN := NL * NX
	var label := PackedInt32Array()
	label.resize(NF * SN)
	label.fill(-1)
	var c_xmin := PackedFloat32Array()
	var c_xmax := PackedFloat32Array()
	var c_lmin := PackedInt32Array()
	var c_lmax := PackedInt32Array()
	var stack := PackedInt32Array()
	for i in NF:
		var sb := i * SN
		for cell in SN:
			var k0 := sb + cell
			if label[k0] >= 0 or cmax[k0] < cmin[k0]:
				continue
			var id := c_xmin.size()
			var exn := 1.0e9
			var exx := -1.0e9
			var lmn := NL
			var lmx := -1
			label[k0] = id
			stack.resize(0)
			stack.append(cell)
			while not stack.is_empty():
				var cc := stack[stack.size() - 1]
				stack.resize(stack.size() - 1)
				var lv := cc / NX
				var col := cc - lv * NX
				exn = minf(exn, cmin[sb + cc])
				exx = maxf(exx, cmax[sb + cc])
				lmn = mini(lmn, lv)
				lmx = maxi(lmx, lv)
				for dl in range(-1, 2):
					var l2 := lv + dl
					if l2 < 0 or l2 >= NL:
						continue
					for dc in range(-1, 2):
						var c2 := col + dc
						if c2 < 0 or c2 >= NX:
							continue
						var k2 := sb + l2 * NX + c2
						if label[k2] < 0 and cmax[k2] >= cmin[k2]:
							label[k2] = id
							stack.append(l2 * NX + c2)
			c_xmin.append(exn)
			c_xmax.append(exx)
			c_lmin.append(lmn)
			c_lmax.append(lmx)
	var n_comp := c_xmin.size()
	# 中心線 (x = 0) にかかるかたまりは船体 (竜骨・船首材・球状船首・舵もここ)
	var on_center := PackedByteArray()
	on_center.resize(n_comp)
	var tol := 0.5 * dxc
	for id in n_comp:
		on_center[id] = 1 if c_xmin[id] <= tol and c_xmax[id] >= -tol else 0

	# 断面ごと・段ごとの半幅 (keep[id] = 1 のかたまりだけで)。すき間は埋めない (水の所)
	var half := PackedFloat32Array()
	half.resize(NF * NL)
	var keel := PackedFloat32Array()
	keel.resize(NF)
	var fill_half := func(keep: PackedByteArray) -> void:
		for i in NF:
			keel[i] = 1.0e9
			for lv in NL:
				var mn := 1.0e9
				var mx := -1.0e9
				var bmn := 1.0e9
				var bmx := -1.0e9
				var base := (i * NL + lv) * NX
				for col in NX:
					var k := base + col
					var id := label[k]
					if id < 0 or keep[id] == 0:
						continue
					mn = minf(mn, lmin[k])
					mx = maxf(mx, lmax[k])
					bmn = minf(bmn, cmin[k])
					bmx = maxf(bmx, cmax[k])
				if mx < mn:
					# 段の線ちょうどを通る面が無い (平らな船底が段と段の間にあるなど): 帯の端で
					mn = bmn
					mx = bmx
				var h := 0.0
				if mx >= mn:
					# 片側しか無い段 (モデルの穴など) は、ある側の幅を使う
					h = 0.5 * (mx - mn) if mn < 0.0 and mx > 0.0 else maxf(absf(mn), absf(mx))
					keel[i] = minf(keel[i], y0 - center.y + lv * dy)
				half[i * NL + lv] = h

	# 甲板の高さ: 断面の幅の合計が、下から見てきた最大の 6 割を下回る高さ
	var find_deck := func() -> int:
		var area_max := 0.0
		var started := false
		for lv in NL:
			var s := 0.0
			for i in NF:
				# 断面の間隔で重みをつける (船首尾の断面は細かいので)
				s += half[i * NL + lv] * (zrel[mini(i + 1, NF - 1)] - zrel[maxi(i - 1, 0)])
			if s > area_max:
				area_max = s
			if s >= 0.5 * area_max and area_max > 0.0:
				started = true
			if started and s < (0.2 if submarine else 0.6) * area_max and lv > 2:
				return lv - 1
		return NL - 1

	# 1 回目: 全部のかたまりで、おおよその甲板・竜骨・喫水線を決める
	var keep := PackedByteArray()
	keep.resize(n_comp)
	keep.fill(1)
	fill_half.call(keep)
	var deck_lv: int = find_deck.call()
	var y_deck := y0 - center.y + deck_lv * dy
	var y_keel := 1.0e9
	for i in NF:
		y_keel = minf(y_keel, keel[i])
	var D := y_deck - y_keel
	var origin_y := -center.y   # モデルの原点の高さ (この座標で)
	var wl0 := y_keel + 0.55 * D
	if draft > 0.0:
		wl0 = y_keel + draft
	elif origin_y > y_keel + 0.2 * D and origin_y < y_keel + 0.8 * D:
		wl0 = origin_y
	# 中心線から離れたかたまりのうち、喫水線をまたがないもの (水の中だけのスクリュー・軸・舵・
	# ビルジキール、水の上だけの救命艇など) は船体ではない。双胴船の片方の船体や、船底でつながって
	# いない左右の外板は喫水線をまたぐので残る
	var lw0 := int(round((wl0 - (y0 - center.y)) / dy))
	var dropped := 0
	for id in n_comp:
		if on_center[id] == 0 and (c_lmin[id] > lw0 or c_lmax[id] < lw0):
			keep[id] = 0
			dropped += 1
	if dropped > 0:
		fill_half.call(keep)
		deck_lv = find_deck.call()
		y_deck = y0 - center.y + deck_lv * dy
		y_keel = 1.0e9
		for i in NF:
			y_keel = minf(y_keel, keel[i])
		D = y_deck - y_keel

	# 船体のある断面 (甲板より下に面がある) の前後の端。間の空の断面は前後から補う
	var i_first := -1
	var i_last := -1
	for i in NF:
		if keel[i] < y_deck:
			if i_first < 0:
				i_first = i
			i_last = i
	if i_first < 0 or i_last - i_first < 2:
		spec.notes.append("船体の形が見つかりません")
		return null
	for i in range(i_first, i_last + 1):
		if keel[i] < y_deck:
			continue
		var j0 := i - 1
		while keel[j0] >= y_deck:
			j0 -= 1
		var j1 := i + 1
		while keel[j1] >= y_deck:
			j1 += 1
		var src := j0 if i - j0 <= j1 - i else j1
		keel[i] = keel[src]
		for lv in NL:
			half[i * NL + lv] = half[src * NL + lv]

	# ---- 船首の向き: 水面下の断面が細い方が船首 ----
	var lower := int((y_keel + 0.35 * D - (y0 - center.y)) / dy)
	var fore := 0.0
	var aft := 0.0
	var span := zrel[i_last] - zrel[i_first]
	for f in [0.08, 0.125, 0.17]:
		var jf := clampi(zrel.bsearch(zrel[i_first] + f * span), i_first, i_last)
		var ja := clampi(zrel.bsearch(zrel[i_last] - f * span), i_first, i_last)
		for lv in range(0, maxi(lower, 1)):
			fore += half[jf * NL + lv]
			aft += half[ja * NL + lv]
	var margin_bow := 1.05
	if rule >= 2:
		# 水面下の端の細さは船尾も細い船 (タイタニックなど) で逆になる。端から長さの 2 割ほど入った所では、
		# 船首側はまだ細くなる途中で、船尾側は上の方まで幅がある (集めた客船・軍艦のほとんどで当たる)
		fore = 0.0
		aft = 0.0
		margin_bow = 1.0
		var la := clampi(int((y_keel + 0.4 * D - (y0 - center.y)) / dy), 0, NL - 1)
		var lb := clampi(int((y_keel + 0.75 * D - (y0 - center.y)) / dy), la, NL - 1)
		for f in [0.18, 0.2, 0.22]:
			var jf := clampi(zrel.bsearch(zrel[i_first] + f * span), i_first, i_last)
			var ja := clampi(zrel.bsearch(zrel[i_last] - f * span), i_first, i_last)
			for lv in range(la, lb + 1):
				fore += half[jf * NL + lv]
				aft += half[ja * NL + lv]
	_flip = (fore > aft * margin_bow) != flip_bow
	if _flip:
		# 前後を入れ替える (上から見て 180° 回す)
		var h2 := half.duplicate()
		var k2 := keel.duplicate()
		for i in NF:
			keel[i] = k2[NF - 1 - i]
			for lv in NL:
				half[i * NL + lv] = h2[(NF - 1 - i) * NL + lv]
		var f0 := i_first
		i_first = NF - 1 - i_last
		i_last = NF - 1 - f0
		basis = Basis(Vector3.UP, PI) * basis
		center = Vector3(-center.x, center.y, -center.z)

	# ---- 3) 喫水 ----
	var zs_of := func(i: int) -> float: return zrel[i]
	var h_at := func(i: int, y: float) -> float:
		var f := (y - (y0 - center.y)) / dy
		var lo := clampi(int(floor(f)), 0, NL - 1)
		var hi := mini(lo + 1, NL - 1)
		return lerpf(half[i * NL + lo], half[i * NL + hi], clampf(f - lo, 0.0, 1.0))

	# ---- 物理の船体に使う断面を選ぶ ----
	# 細かい断面のうち、前後の端と、船の長さに沿ってほぼ等間隔の UNIFORM_STATIONS 枚を必ず使い、
	# 残りは「両隣の断面から直線で補ったときに形が一番ずれる所」から順に足す。
	# 球状船首の先・くびれ、船首材、船尾の張り出し・船尾板のように前後で形が急に変わる所に断面が集まる
	var sel := _select_stations(half, keel, zrel, NL, i_first, i_last, y0 - center.y, dy, y_keel, y_deck, wl0)

	# ステーションごとの断面 (左舷の甲板 → 竜骨 → 右舷の甲板)。高さの刻みは喫水線より下を細かく、
	# 喫水線にちょうど 1 段置く (水線面と排水量が正確になる)。
	var make_sections := func(y_wl: float) -> Array[PackedVector3Array]:
		var out: Array[PackedVector3Array] = []
		# 上の段の間隔を、下の段の平均の間隔の 1.4 倍くらいにそろえる
		var below := maxf(y_wl - y_keel, 1.0e-3)
		var above := maxf(y_deck - y_wl, 0.0)
		var n_above := clampi(int(ceil(above / below * LEVELS_BELOW / 1.4)), LEVELS_ABOVE_MIN, LEVELS_ABOVE_MAX)
		for i in sel:
			var z: float = zs_of.call(i)
			var yk := minf(keel[i], y_deck - 1.0e-3)
			var ys := PackedFloat32Array()
			var split := clampf(y_wl, yk, y_deck)
			for m in range(n_above, 0, -1):
				ys.append(lerpf(split, y_deck, float(m) / n_above))
			for m in range(LEVELS_BELOW, -1, -1):
				ys.append(lerpf(yk, split, pow(float(m) / LEVELS_BELOW, 1.3)))  # 船底の曲がりを細かく
			var side: Array[Vector2] = []
			for m in ys.size():
				var y := ys[m]
				var h: float = h_at.call(i, y)
				if m == ys.size() - 1:
					# 船底の平らな所は、竜骨のすぐ上の幅で表す
					h = h_at.call(i, minf(yk + 0.5 * dy, y_deck))
				side.append(Vector2(h, y))
			var sec := PackedVector3Array()
			for p in side:
				sec.append(Vector3(-p.x, p.y, z))
			sec.append(Vector3(0.0, yk, z))
			for m in range(side.size() - 1, -1, -1):
				sec.append(Vector3(side[m].x, side[m].y, z))
			out.append(sec)
		return out

	# 喫水線の高さ (竜骨から)
	var wl_y := 0.0
	# 大きな客船は船体が高いので、型深さの 55% では深すぎる (タイタニックで 13.8 m、実際は 10.5 m)。
	# 長さ 100 m を超える船では、実際の船に多い 幅の 0.375 倍までにする
	var d_auto := 0.55 * D
	var beam_cap := false
	if rule >= 2 and Loa > 100.0:
		var hb := 0.0
		for i in range(i_first, i_last + 1):
			hb = maxf(hb, h_at.call(i, y_keel + 0.4 * D))
		if hb > 0.0 and 0.75 * hb < d_auto:
			d_auto = 0.75 * hb
			beam_cap = true
	var auto_note := ""
	if mass_t > 0.0:
		var target := mass_t * 1000.0 / RHO
		var lo := y_keel
		var hi := y_deck
		wl_y = y_keel + 0.55 * D
		for pass_ in 2:
			# 断面の刻みが喫水線で変わるので、求めた喫水線で作り直してもう一度
			var tris_tmp := _triangulate(make_sections.call(wl_y))
			lo = y_keel
			hi = y_deck
			for it in 40:
				var mid := 0.5 * (lo + hi)
				if HullHydrodynamics.displaced_volume(tris_tmp, mid) < target:
					lo = mid
				else:
					hi = mid
			wl_y = 0.5 * (lo + hi)
		if hi >= y_deck - 1.0e-3:
			spec.notes.append("重さが大きすぎて甲板まで沈みます")
	elif draft > 0.0:
		wl_y = y_keel + draft
	elif submarine:
		var whole := _triangulate(make_sections.call(y_keel + 0.75 * D))
		var want := 0.88 * HullHydrodynamics.displaced_volume(whole, y_deck)
		var a := y_keel
		var b := y_deck
		for it in 40:
			var mid := 0.5 * (a + b)
			if HullHydrodynamics.displaced_volume(whole, mid) < want:
				a = mid
			else:
				b = mid
		wl_y = a
		auto_note = "喫水: 潜水艦の水上での予備浮力 (12%) になる深さとしました"
	elif origin_y > y_keel + 0.2 * D and origin_y < y_keel + 0.8 * D:
		wl_y = origin_y
		auto_note = "喫水: モデルの原点の高さを喫水線とみなしました"
	else:
		wl_y = y_keel + d_auto
		auto_note = "喫水: 幅の 0.375 倍 (大型船の目安) としました" if beam_cap else "喫水: 型深さの 55% (小型船の目安) としました"
	if auto_note != "":
		spec.notes.append(auto_note)

	# 喫水線を y = 0、水線長の中央を z = 0 にそろえる
	var zf := 1.0e9
	var za := -1.0e9
	var bw := 0.0
	for i in range(i_first, i_last + 1):
		var h: float = h_at.call(i, wl_y)
		if h > 1.0e-4 and keel[i] < wl_y:
			var z: float = zs_of.call(i)
			zf = minf(zf, z)
			za = maxf(za, z)
			bw = maxf(bw, h)
	if zf > za:
		spec.notes.append("水に浸かる所が見つかりません")
		return null
	var zmid := 0.5 * (zf + za)
	var shift := Vector3(0.0, -wl_y, -zmid)
	var sections: Array[PackedVector3Array] = make_sections.call(wl_y)
	for s in sections.size():
		var sec := sections[s]
		for k in sec.size():
			sec[k] += shift
		sections[s] = sec
	var hull := _triangulate(sections)
	spec.tris = hull
	spec.model_transform = Transform3D(basis, -center + shift)
	# 甲板の面の高さの地図 (断面 × 列): 甲板の高さ + 少しまでで、いちばん上にある面。
	# 甲板の無いボート (舷側だけ) では内側が船底の高さになるので、波をかぶった水の膜を宙に浮かせない
	var cap := mini(NL - 1, deck_lv + int(ceil(0.15 * D / dy)))
	var top := PackedFloat32Array()
	top.resize(NF * NX)
	for i in NF:
		for col in NX:
			var yv := -1.0e9
			for lv in range(cap, -1, -1):
				if label[(i * NL + lv) * NX + col] >= 0:
					yv = y0 - center.y + lv * dy + shift.y
					break
			top[i * NX + col] = yv
	var dz := PackedFloat32Array()
	dz.resize(NF)
	for i in NF:
		dz[i] = zrel[i] + shift.z
	spec.deck_top = top
	spec.deck_top_z = dz
	spec.deck_top_x0 = x0 + shift.x
	spec.deck_top_dx = dxc

	# ---- 静水力 ----
	var disp := HullHydrodynamics.displacement(hull, 0.0)
	var V: float = disp[0]
	var Bc: Vector3 = disp[1]
	# 端の断面の外へ、隣の断面との間隔の半分ずつ
	var i_f := zrel.bsearch(zf)
	var i_a := zrel.bsearch(za)
	var Lwl := (za - zf) + 0.5 * (zrel[mini(i_f + 1, NF - 1)] - zrel[i_f]) + 0.5 * (zrel[i_a] - zrel[maxi(i_a - 1, 0)])
	Lwl = minf(Lwl, Loa)
	var Bwl := 2.0 * bw
	var d := -(y_keel - wl_y)
	# 水線面: 各ステーションの半幅 y から A = ∫2y dx, I_T = ∫(2/3) y³ dx (台形則)
	var awp := 0.0
	var it_ := 0.0
	for i in range(i_first, i_last + 1):
		var h: float = h_at.call(i, wl_y) if keel[i] < wl_y else 0.0
		var w := 0.5 * (zrel[mini(i + 1, i_last)] - zrel[maxi(i - 1, i_first)])
		awp += 2.0 * h * w
		it_ += 2.0 / 3.0 * h * h * h * w
	spec.volume = V
	spec.center_of_buoyancy = Bc
	spec.length = Lwl
	spec.beam = Bwl
	spec.draft = d
	spec.depth = D
	spec.freeboard = y_deck - wl_y
	spec.block_coefficient = V / maxf(Lwl * Bwl * d, 1.0e-6)
	spec.waterplane_area = awp
	spec.waterplane_coefficient = awp / maxf(Lwl * Bwl, 1.0e-6)
	spec.bm = it_ / maxf(V, 1.0e-6)
	spec.max_volume = HullHydrodynamics.displaced_volume(hull, y_deck - wl_y - 1.0e-3)
	spec.mass = RHO * V

	# ---- 重心 ----
	var keel_y := y_keel - wl_y   # この座標での竜骨の高さ (負)
	var km := (Bc.y - keel_y) + spec.bm
	var kg_use := kg
	if kg_use <= 0.0:
		var shell_kg := shell_y / maxf(shell_area, 1.0e-9) - center.y - y_keel
		kg_use = 0.6 * shell_kg + 0.4 * 0.3 * D
		# 帆船は、帆に押されても立っていられるように、底にバラストをたくさん積む
		var gm_min := maxf(0.35, (0.04 if sail_tri.is_empty() else 0.11) * Bwl)
		if km - kg_use < gm_min:
			kg_use = km - gm_min
			spec.notes.append("重心: 形からの推定では復原力が足りないので、バラストで GM %.2f m まで下げたとしました" % gm_min)
		kg_use = maxf(kg_use, 0.1 * D)
	spec.kg = kg_use
	spec.gm = km - kg_use
	if spec.gm <= 0.0:
		spec.notes.append("GM が 0 以下: この重心ではひっくり返ります")
	spec.center_of_mass = Vector3(0.0, keel_y + kg_use, Bc.z)

	# ---- 慣性 ----
	var kxx := 0.40 * Bwl
	var kyy := 0.25 * Loa
	var m := spec.mass
	spec.inertia = Vector3(m * kyy * kyy, m * kyy * kyy, m * kxx * kxx)
	if spec.gm > 0.0:
		spec.roll_period = TAU * kxx / sqrt(G * spec.gm)

	# ---- 推進・舵 ----
	spec.propeller_diameter = 0.7 * d
	spec.rudder_area = Lwl * d / 26.0
	spec.rudder_span = 0.8 * d
	var u_design := 0.35 * sqrt(G * Lwl)
	var margin := 1.15
	if max_speed_kn > 0.0:
		u_design = max_speed_kn / 1.943844
		margin = 1.0
	spec.design_speed = u_design
	spec.speed_from_user = max_speed_kn > 0.0
	var res := HullResistance.new()
	# 速さごとの表は別スレッドで作り、ここでは設計速力の 1 点だけ計算する
	res.build(hull, 0.0, Lwl, Bwl, maxf(12.0, 1.8 * u_design), threaded)
	spec.resistance = res
	var r_design := res.friction(u_design) + res.michell(u_design) + res.transom(u_design)
	# 設計速力で 抵抗 × 1.15 (波・風・汚れの余裕, sea margin) = 推力 × (1 - t) となる回転 n を求め、
	# その回転の係留推力を最大推力とする
	size_engine(spec, r_design * margin)

	# ---- 風を受ける面積 (船室・マストなども含めたモデル全体の影) ----
	# 帆の分は SailRig が別に計算するので除く
	var hard := raw_tris
	if not sail_tri.is_empty():
		hard = PackedVector3Array()
		var from := 0
		for p in part_starts.size() + 1:
			var at := part_starts[p] if p < part_starts.size() else raw_tris.size()
			if at > from and sail_tri[from / 3] == 0:
				hard.append_array(raw_tris.slice(from, at))
			from = at
	spec.wind = WindLoad.from_triangles(spec.model_transform * hard, 0.0, 0.0)
	return spec


## 抵抗 × 余裕 (need_resist) を設計速力で押せる回転を求め、その回転の係留推力 (スクリュー全部) を最大推力にする。
## スクリューの直径・数 (spec.propeller_diameter, spec.n_props) を変えたら呼び直す
static func size_engine(spec: HullSpec, need_resist: float) -> void:
	spec.set_meta("need_resist", need_resist)
	var u_design := spec.design_speed
	var mm := ShipManeuvering.new()
	var need := need_resist / (1.0 - mm.t_P) / float(spec.n_props)
	var Dp := spec.propeller_diameter
	var n_lo := 0.1
	var n_hi := 5000.0
	for it in 80:
		var n := 0.5 * (n_lo + n_hi)
		var J := u_design * (1.0 - mm.w_P0) / (n * Dp)
		var T := RHO * n * n * pow(Dp, 4.0) * mm.kt(J)
		if T < need:
			n_lo = n
		else:
			n_hi = n
	spec.max_thrust = RHO * n_hi * n_hi * pow(Dp, 4.0) * mm.k0 * float(spec.n_props)


## 帆の三角形に 1 を立てる (帆が無ければ空)。船の底まであるもの・船の大半を占めるものは、名前だけで帆ではない
func _sail_tris(tris: PackedVector3Array, bmin: Vector3, bmax: Vector3) -> PackedByteArray:
	var out := PackedByteArray()
	for p: int in sail_parts:
		var a := part_starts[p]
		var b := part_starts[p + 1] if p + 1 < part_starts.size() else tris.size()
		if b <= a:
			continue
		var lo := tris[a]
		var hi := lo
		for i in range(a, b):
			lo = lo.min(tris[i])
			hi = hi.max(tris[i])
		if lo.y < lerpf(bmin.y, bmax.y, 0.08) or hi.z - lo.z > 0.6 * (bmax.z - bmin.z):
			continue
		if out.is_empty():
			out.resize(tris.size() / 3)
		for i in range(a / 3, b / 3):
			out[i] = 1
	return out


## 船体ではない小さな部品 (スクリュー・舵・軸と軸の覆い・安定ひれ・救命艇・マストなど) の三角形に 1 を立てる。
## 部品が別のメッシュになっていれば、断面で船体とくっついて見えても外せる。
## 「船の長さの 15% より短く、かつ (中心線をまたがない、または幅が船の 8% より薄い)」部品。
## 球状船首が別の部品でも、中心線をまたいで幅があるので残る。外す部品の面積が全体の 25% を超えるときは
## (船体を細かい部品に分けて作ったモデル) 何も外さない。
## 左右の外側にあって前後に長く背の高い板 (長さの 4%・幅の 25% より大きい) は、何枚かに分けて作った
## 外板なので残す (クイーン・メリー: 外すと喫水のあたりから下しか船体にならなかった)。
static func _appendage_parts(tris: PackedVector3Array, starts: PackedInt32Array, center: Vector3, loa: float, width: float, sails := PackedByteArray()) -> PackedByteArray:
	var out := PackedByteArray()
	if starts.size() < 2:
		return out
	var n := tris.size() / 3
	out.resize(n)
	var total := 0.0
	var removed := 0.0
	for p in starts.size():
		var t0 := starts[p] / 3
		var t1 := (starts[p + 1] if p + 1 < starts.size() else tris.size()) / 3
		if t1 <= t0:
			continue
		if not sails.is_empty() and sails[t0] == 1:
			continue   # 帆は船体の面積にも、外す部品にも数えない
		var lo := tris[t0 * 3] - center
		var hi := lo
		var area := 0.0
		for t in range(t0, t1):
			var a := tris[t * 3] - center
			var b := tris[t * 3 + 1] - center
			var c := tris[t * 3 + 2] - center
			lo = lo.min(a).min(b).min(c)
			hi = hi.max(a).max(b).max(c)
			area += 0.5 * (b - a).cross(c - a).length()
		total += area
		var tol := 0.02 * width
		var straddle := lo.x < -tol and hi.x > tol
		var thin := hi.x - lo.x < 0.08 * width
		var plate := not straddle and hi.z - lo.z > 0.04 * loa and hi.y - lo.y > 0.25 * width \
				and maxf(-lo.x, hi.x) > 0.15 * width
		if hi.z - lo.z < 0.15 * loa and (not straddle or thin) and not plate:
			removed += area
			for t in range(t0, t1):
				out[t] = 1
	if removed > 0.25 * total:
		return PackedByteArray()
	return out


## 物理の船体に使う断面を細かい断面 [i_first, i_last] から選ぶ (前から順の番号)。
## 端の 2 枚と、ほぼ等間隔の UNIFORM_STATIONS 枚 (波の力を船の長さに沿って偏りなく受けるため) に、
## 両隣から直線で補ったときの形のずれ (水面下を重く) が一番大きい断面を順に足して STATIONS 枚にする。
static func _select_stations(half: PackedFloat32Array, keel: PackedFloat32Array, zrel: PackedFloat32Array, NL: int, i_first: int, i_last: int,
		ybase: float, dy: float, y_keel: float, y_deck: float, wl: float) -> PackedInt32Array:
	const M := 40
	var n := i_last - i_first + 1
	var prof := PackedFloat32Array()
	prof.resize(n * (M + 1))
	var w := PackedFloat32Array()
	w.resize(M + 1)
	var D := maxf(y_deck - y_keel, 1.0e-6)
	for m in M:
		var y := lerpf(y_keel, y_deck, (m + 0.5) / M)
		# 喫水線より下 (と少し上) の形が浮力・造波・引き波に効く。甲板に近い所 (船楼・船室の段差) は軽く
		w[m] = 1.0 if y <= wl + 0.1 * D else (0.15 if y <= wl + 0.3 * (y_deck - wl) else 0.04)
	w[M] = 1.0
	for j in n:
		var i := i_first + j
		for m in M:
			var y := lerpf(y_keel, y_deck, (m + 0.5) / M)
			var f := (y - ybase) / dy
			var lo := clampi(int(floor(f)), 0, NL - 1)
			var hi := mini(lo + 1, NL - 1)
			prof[j * (M + 1) + m] = lerpf(half[i * NL + lo], half[i * NL + hi], clampf(f - lo, 0.0, 1.0))
		prof[j * (M + 1) + M] = clampf(keel[i], y_keel, y_deck) - y_keel
	var chosen := PackedByteArray()
	chosen.resize(n)
	var count := 0
	for u in UNIFORM_STATIONS:
		var zu := lerpf(zrel[i_first], zrel[i_last], float(u) / (UNIFORM_STATIONS - 1))
		var j := clampi(zrel.bsearch(zu), 0, i_last) - i_first
		if j > 0 and zu - zrel[i_first + j - 1] < zrel[i_first + j] - zu:
			j -= 1
		j = clampi(j, 0, n - 1)
		if chosen[j] == 0:
			chosen[j] = 1
			count += 1
	while count < mini(STATIONS, n):
		var best_j := -1
		var best_e := 0.0
		var a := 0
		for b in range(1, n):
			if chosen[b] == 0:
				continue
			for j in range(a + 1, b):
				var t := (zrel[i_first + j] - zrel[i_first + a]) / (zrel[i_first + b] - zrel[i_first + a])
				var e := 0.0
				for m in M + 1:
					var d := absf(prof[j * (M + 1) + m] - lerpf(prof[a * (M + 1) + m], prof[b * (M + 1) + m], t))
					e = maxf(e, w[m] * d)
				if e > best_e:
					best_e = e
					best_j = j
			a = b
		if best_j < 0 or best_e < 1.0e-4 * D:
			break
		chosen[best_j] = 1
		count += 1
	var out := PackedInt32Array()
	for j in n:
		if chosen[j] == 1:
			out.append(i_first + j)
	return out


## 面積の分布がいちばん鏡映しに近い軸 (左右の向き)。はっきりしなければ -1
static func _symmetric_axis(tris: PackedVector3Array, bmin: Vector3, ext: Vector3, thinned := false) -> int:
	const N := 12
	var hist := PackedFloat32Array()
	hist.resize(N * N * N)
	var inv := Vector3(N / maxf(ext.x, 1.0e-9), N / maxf(ext.y, 1.0e-9), N / maxf(ext.z, 1.0e-9))
	# 一定の間隔で間引くと、左右交互に並んだ面の片舷だけを数えてしまう。間引くのは前の規則で保存した船だけ
	var step := maxi(1, tris.size() / 3 / 200000) * 3 if thinned else 3
	for t in range(0, tris.size() - 2, step):
		var a := tris[t]
		var b := tris[t + 1]
		var c := tris[t + 2]
		var ar := (b - a).cross(c - a).length()
		var q := ((a + b + c) / 3.0 - bmin) * inv
		var i := clampi(int(q.x), 0, N - 1)
		var j := clampi(int(q.y), 0, N - 1)
		var k := clampi(int(q.z), 0, N - 1)
		hist[(i * N + j) * N + k] += ar
	var total := 0.0
	for v in hist:
		total += v
	if total <= 0.0:
		return -1
	var asym := [0.0, 0.0, 0.0]
	for i in N:
		for j in N:
			for k in N:
				var v := hist[(i * N + j) * N + k]
				asym[0] += absf(v - hist[((N - 1 - i) * N + j) * N + k])
				asym[1] += absf(v - hist[(i * N + (N - 1 - j)) * N + k])
				asym[2] += absf(v - hist[(i * N + j) * N + (N - 1 - k)])
	var best := 0
	for ax in 3:
		if asym[ax] < asym[best]:
			best = ax
	var second := 1.0e30
	for ax in 3:
		if ax != best:
			second = minf(second, asym[ax])
	return best if asym[best] < 0.6 * second else -1


## 軸の真ん中の半分 (25〜75%) にある面積の割合
static func _central_fraction(tris: PackedVector3Array, bmin: Vector3, ext: Vector3, axis: int, thinned := false) -> float:
	var step := maxi(1, tris.size() / 3 / 200000) * 3 if thinned else 3
	var inside := 0.0
	var total := 0.0
	for t in range(0, tris.size() - 2, step):
		var a := tris[t]
		var b := tris[t + 1]
		var c := tris[t + 2]
		var ar := (b - a).cross(c - a).length()
		var q := (((a + b + c) / 3.0)[axis] - bmin[axis]) / maxf(ext[axis], 1.0e-9)
		total += ar
		if q > 0.25 and q < 0.75:
			inside += ar
	return inside / maxf(total, 1.0e-12)


## 三角形と平面 z = zs の交わり (x, y)
static func _cut(p: Vector3, q: Vector3, zs: float, out: Array[Vector2]) -> void:
	var dp := p.z - zs
	var dq := q.z - zs
	if (dp < 0.0) == (dq < 0.0):
		return
	var t := dp / (dp - dq)
	out.append(Vector2(lerpf(p.x, q.x, t), lerpf(p.y, q.y, t)))


## 断面の並びから閉じた船体 (外向き) を作る。sections[0] が船首側。
## 左右で対角線を鏡に映した形にする (HullBuilder と同じ理由)。
static func _triangulate(sections: Array[PackedVector3Array]) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := sections[0].size()
	var half := (n - 1) / 2
	for i in sections.size() - 1:
		var A := sections[i + 1]  # 後ろ側
		var B := sections[i]      # 前側
		for k in n:
			var k1 := (k + 1) % n
			if k < half or k == n - 1:
				_tri(out, A[k], A[k1], B[k1])
				_tri(out, A[k], B[k1], B[k])
			else:
				_tri(out, A[k], A[k1], B[k])
				_tri(out, A[k1], B[k1], B[k])
	# 向きの確認: 舷側の面は外 (左舷は -X、右舷は +X) を向くはず
	var outward := 0.0
	for t in range(0, out.size(), 3):
		var cx := out[t].x + out[t + 1].x + out[t + 2].x
		outward += signf(cx) * (out[t + 1] - out[t]).cross(out[t + 2] - out[t]).x
	if outward < 0.0:
		for t in range(0, out.size(), 3):
			var tmp := out[t + 1]
			out[t + 1] = out[t + 2]
			out[t + 2] = tmp
	# 船首と船尾の面
	_cap(out, sections[0], -1.0)
	_cap(out, sections[sections.size() - 1], 1.0)
	return out


static func _tri(out: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3) -> void:
	if (b - a).cross(c - a).length_squared() < 1.0e-14:
		return
	# 幅 0 にくびれた所どうしをつなぐ面は中心面の上に左右 2 枚重なるだけ (体積は打ち消し合う)。
	# 残すと船首材の前などに厚さ 0 のひれができて、喫水線・濡れ面積・波の出どころを狂わせる
	if absf(a.x) < 1.0e-5 and absf(b.x) < 1.0e-5 and absf(c.x) < 1.0e-5:
		return
	out.append(a); out.append(b); out.append(c)


static func _cap(out: PackedVector3Array, sec: PackedVector3Array, dir: float) -> void:
	# 断面は 左舷 (甲板→竜骨) → 竜骨 → 右舷 (竜骨→甲板)。同じ高さの左舷と右舷の点を結んだ帯で張る
	# (中心から扇で張ると、幅 0 にくびれた所 = 球状船首と船首材の間の水 にまで面ができてしまう)
	var n := sec.size()
	var half := (n - 1) / 2
	for m in half:
		var a := sec[m]
		var b := sec[m + 1]
		var c := sec[n - 2 - m]
		var d := sec[n - 1 - m]
		_cap_tri(out, a, b, c, dir)
		if m < half - 1:
			_cap_tri(out, a, c, d, dir)
	# 甲板の縁どうし (最初と最後の点) は同じ高さなので面は要らない


static func _cap_tri(out: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, dir: float) -> void:
	var nz := (b - a).cross(c - a).z
	if absf(nz) < 1.0e-12:
		return
	if nz * dir > 0.0:
		out.append(a); out.append(b); out.append(c)
	else:
		out.append(a); out.append(c); out.append(b)


## 喫水線の輪 (表示用): 各ステーションの y = 0 での半幅を結ぶ線
static func waterline_points(spec: HullSpec) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var t := spec.tris
	var port: Array[Vector3] = []
	for i in range(0, t.size(), 3):
		for e in 3:
			var p := t[i + e]
			var q := t[i + (e + 1) % 3]
			if (p.y < 0.0) != (q.y < 0.0):
				var x := lerpf(p.x, q.x, p.y / (p.y - q.y))
				var z := lerpf(p.z, q.z, p.y / (p.y - q.y))
				if x > 1.0e-4:
					port.append(Vector3(x, 0.0, z))
	port.sort_custom(func(a, b): return a.z < b.z)
	for p in port:
		pts.append(p)
	for k in range(port.size() - 1, -1, -1):
		pts.append(Vector3(-port[k].x, 0.0, port[k].z))
	if not pts.is_empty():
		pts.append(pts[0])
	return pts
