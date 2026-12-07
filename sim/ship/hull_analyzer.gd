class_name HullAnalyzer
extends RefCounted
## 読み込んだ 3D モデルの形から、物理で使う船体と、重さ・重心・慣性・復原力・機関の大きさを決める。
##
## 1) 向きと大きさ: glTF は「上 = +Y」、STL は「上 = +Z」が決まり。いちばん長い水平の向きを船の
##    前後とし、船首は水面下の断面が細い方 (船尾は幅のある船尾板や丸い船尾) とみなす。
##    単位は glTF が m。数百 m を超える長さは mm で作られたものとみなす。どれも画面で直せる。
## 2) 物理の船体 (外殻): モデルを前後に並べた 24 の断面 (ステーション) で切り、各高さでの左右の
##    いちばん外側の幅を測って、閉じた船体を作り直す。こうすると
##    - 穴のあいたモデル、面の向きがばらばらのモデル、船内の部屋や機械もそのまま使える
##    - 100万三角形の細かいモデルでも、物理は 1,200 三角形ほどで軽い
##    - 左右対称にそろえるので、止まっているのにひとりでに回ったりしない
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

const RHO := 1025.0
const G := 9.81
const STATIONS := 24
const FINE_LEVELS := 200
## 物理の船体の断面の刻み (喫水線より下、上)
const LEVELS_BELOW := 8
## 喫水線より上の段の数は乾舷の高さに合わせて増やす (客船のように乾舷が高い船でも角張らない)
const LEVELS_ABOVE_MIN := 3
const LEVELS_ABOVE_MAX := 12

## 読み込んだモデルの三角形 (モデルの根の座標)
var raw_tris := PackedVector3Array()
var source_format := "gltf"

# ---- 画面から変えられる設定 ----
## 全長 [m] (0 = ファイルの単位のまま。極端な値なら mm/cm とみなす)
var length_overall := 0.0
## 自動で決めた向きのあとに掛ける回転 (画面のボタン)
var extra_rotation := Basis.IDENTITY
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
	return HullAnalyzer.new(ModelLoader.collect_triangles(model), fmt)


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
	var lateral := _symmetric_axis(raw_tris, bmin, ext)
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
			var fa := _central_fraction(raw_tris, bmin, ext, a)
			var fb := _central_fraction(raw_tris, bmin, ext, b)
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
	var raw_len := ext[lon]
	if length_overall > 0.0:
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
	var z0 := bmin.z + 0.002 * Loa
	var z1 := bmax.z - 0.002 * Loa
	var dz := (z1 - z0) / (STATIONS - 1)
	var y0 := bmin.y
	var dy := (bmax.y - bmin.y) / (FINE_LEVELS - 1)
	var NL := FINE_LEVELS
	var xmin := PackedFloat32Array()
	var xmax := PackedFloat32Array()
	xmin.resize(STATIONS * NL)
	xmax.resize(STATIONS * NL)
	xmin.fill(1.0e9)
	xmax.fill(-1.0e9)
	var keel := PackedFloat32Array()
	keel.resize(STATIONS)
	keel.fill(1.0e9)
	var shell_area := 0.0
	var shell_y := 0.0
	for t in range(0, tris.size() - 2, 3):
		var a := tris[t] - center
		var b := tris[t + 1] - center
		var c := tris[t + 2] - center
		var ar := 0.5 * (b - a).cross(c - a).length()
		shell_area += ar
		shell_y += ar * (a.y + b.y + c.y) / 3.0
		var tz0 := minf(a.z, minf(b.z, c.z))
		var tz1 := maxf(a.z, maxf(b.z, c.z))
		var i0 := maxi(int(ceil((tz0 - (z0 - center.z)) / dz)), 0)
		var i1 := mini(int(floor((tz1 - (z0 - center.z)) / dz)), STATIONS - 1)
		for i in range(i0, i1 + 1):
			var zs := z0 - center.z + i * dz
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
			keel[i] = minf(keel[i], p.y)
			var l0 := maxi(int(ceil((p.y + center.y - y0) / dy)), 0)
			var l1 := mini(int(floor((q.y + center.y - y0) / dy)), NL - 1)
			for lv in range(l0, l1 + 1):
				var yl := y0 + lv * dy
				var x := p.x if q.y - p.y < 1.0e-9 else lerpf(p.x, q.x, (yl - p.y) / (q.y - p.y))
				var k := i * NL + lv
				if q.y - p.y < 1.0e-9:
					xmin[k] = minf(xmin[k], minf(p.x, q.x))
					xmax[k] = maxf(xmax[k], maxf(p.x, q.x))
				else:
					xmin[k] = minf(xmin[k], x)
					xmax[k] = maxf(xmax[k], x)

	# 半幅の表 (空きは上下から補う)
	var half := PackedFloat32Array()
	half.resize(STATIONS * NL)
	for i in STATIONS:
		var last := -1
		for lv in NL:
			var k := i * NL + lv
			if xmax[k] >= xmin[k]:
				half[k] = 0.5 * (xmax[k] - xmin[k])
				if last >= 0 and lv - last > 1:
					for m in range(last + 1, lv):
						half[i * NL + m] = lerpf(half[i * NL + last], half[k], float(m - last) / (lv - last))
				last = lv
			else:
				half[k] = -1.0
		for lv in NL:
			if half[i * NL + lv] < 0.0:
				half[i * NL + lv] = 0.0

	# 断面が一つも無いステーション (モデルの切れ目) は前後から補う
	for i in STATIONS:
		if keel[i] > 1.0e8:
			var j0 := i - 1
			while j0 >= 0 and keel[j0] > 1.0e8:
				j0 -= 1
			var j1 := i + 1
			while j1 < STATIONS and keel[j1] > 1.0e8:
				j1 += 1
			if j0 < 0 and j1 >= STATIONS:
				return null
			var src := j0 if j1 >= STATIONS else (j1 if j0 < 0 else (j0 if i - j0 <= j1 - i else j1))
			keel[i] = keel[src]
			for lv in NL:
				half[i * NL + lv] = half[src * NL + lv]

	# ---- 船首の向き: 水面下の断面が細い方が船首 ----
	var y_keel := 1.0e9
	for i in STATIONS:
		y_keel = minf(y_keel, keel[i])
	var y_top := bmax.y - center.y
	# 甲板の高さ: 断面の幅の合計が、下から見てきた最大の 6 割を下回る高さ
	var area_max := 0.0
	var deck_lv := NL - 1
	var started := false
	for lv in NL:
		var s := 0.0
		for i in STATIONS:
			s += half[i * NL + lv]
		if s > area_max:
			area_max = s
		if s >= 0.5 * area_max and area_max > 0.0:
			started = true
		if started and s < 0.6 * area_max and lv > 2:
			deck_lv = lv - 1
			break
	var y_deck := y0 - center.y + deck_lv * dy
	var D := y_deck - y_keel
	var lower := int((y_keel + 0.35 * D - (y0 - center.y)) / dy)
	var fore := 0.0
	var aft := 0.0
	for lv in range(0, maxi(lower, 1)):
		for k in 3:
			fore += half[(2 + k) * NL + lv]
			aft += half[(STATIONS - 3 - k) * NL + lv]
	_flip = fore > aft * 1.05
	if _flip:
		# 前後を入れ替える (上から見て 180° 回す)
		var h2 := half.duplicate()
		var k2 := keel.duplicate()
		for i in STATIONS:
			keel[i] = k2[STATIONS - 1 - i]
			for lv in NL:
				half[i * NL + lv] = h2[(STATIONS - 1 - i) * NL + lv]
		basis = Basis(Vector3.UP, PI) * basis
		center = Vector3(-center.x, center.y, -center.z)

	# ---- 3) 喫水 ----
	var zs_of := func(i: int) -> float: return z0 - (bmin.z + bmax.z) * 0.5 + i * dz
	var h_at := func(i: int, y: float) -> float:
		var f := (y - (y0 - center.y)) / dy
		var lo := clampi(int(floor(f)), 0, NL - 1)
		var hi := mini(lo + 1, NL - 1)
		return lerpf(half[i * NL + lo], half[i * NL + hi], clampf(f - lo, 0.0, 1.0))

	# ステーションごとの断面 (左舷の甲板 → 竜骨 → 右舷の甲板)。高さの刻みは喫水線より下を細かく、
	# 喫水線にちょうど 1 段置く (水線面と排水量が正確になる)。
	var make_sections := func(y_wl: float) -> Array[PackedVector3Array]:
		var out: Array[PackedVector3Array] = []
		# 上の段の間隔を、下の段の平均の間隔の 1.4 倍くらいにそろえる
		var below := maxf(y_wl - y_keel, 1.0e-3)
		var above := maxf(y_deck - y_wl, 0.0)
		var n_above := clampi(int(ceil(above / below * LEVELS_BELOW / 1.4)), LEVELS_ABOVE_MIN, LEVELS_ABOVE_MAX)
		for i in STATIONS:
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
	var origin_y := -center.y   # モデルの原点の高さ (この座標で)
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
	elif origin_y > y_keel + 0.2 * D and origin_y < y_keel + 0.8 * D:
		wl_y = origin_y
		auto_note = "喫水: モデルの原点の高さを喫水線とみなしました"
	else:
		wl_y = y_keel + 0.55 * D
		auto_note = "喫水: 型深さの 55% (小型船の目安) としました"
	if auto_note != "":
		spec.notes.append(auto_note)

	# 喫水線を y = 0、水線長の中央を z = 0 にそろえる
	var zf := 1.0e9
	var za := -1.0e9
	var bw := 0.0
	for i in STATIONS:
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

	# ---- 静水力 ----
	var disp := HullHydrodynamics.displacement(hull, 0.0)
	var V: float = disp[0]
	var Bc: Vector3 = disp[1]
	var Lwl := (za - zf) + dz  # 端のステーションの半分ずつ
	Lwl = minf(Lwl, Loa)
	var Bwl := 2.0 * bw
	var d := -(y_keel - wl_y)
	# 水線面: 各ステーションの半幅 y から A = ∫2y dx, I_T = ∫(2/3) y³ dx (台形則)
	var awp := 0.0
	var it_ := 0.0
	for i in STATIONS:
		var h: float = h_at.call(i, wl_y) if keel[i] < wl_y else 0.0
		var w := dz * (0.5 if i == 0 or i == STATIONS - 1 else 1.0)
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
		var gm_min := maxf(0.35, 0.04 * Bwl)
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
	var mm := ShipManeuvering.new()
	var need := margin * r_design / (1.0 - mm.t_P)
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
	spec.max_thrust = RHO * n_hi * n_hi * pow(Dp, 4.0) * mm.k0

	# ---- 風を受ける面積 (船室・マストなども含めたモデル全体の影) ----
	spec.wind = WindLoad.from_triangles(spec.model_transform * raw_tris, 0.0, 0.0)
	return spec


## 面積の分布がいちばん鏡映しに近い軸 (左右の向き)。はっきりしなければ -1
static func _symmetric_axis(tris: PackedVector3Array, bmin: Vector3, ext: Vector3) -> int:
	const N := 12
	var hist := PackedFloat32Array()
	hist.resize(N * N * N)
	var inv := Vector3(N / maxf(ext.x, 1.0e-9), N / maxf(ext.y, 1.0e-9), N / maxf(ext.z, 1.0e-9))
	var step := maxi(1, tris.size() / 3 / 200000) * 3  # 細かいモデルは間引いて数える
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
static func _central_fraction(tris: PackedVector3Array, bmin: Vector3, ext: Vector3, axis: int) -> float:
	var step := maxi(1, tris.size() / 3 / 200000) * 3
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
	# 向きの確認: 左舷の真ん中あたりの面は -X を向くはず
	var probe := (half / 2) * 6
	if out.size() > probe + 2:
		var nrm := (out[probe + 1] - out[probe]).cross(out[probe + 2] - out[probe])
		if nrm.x > 0.0:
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
	out.append(a); out.append(b); out.append(c)


static func _cap(out: PackedVector3Array, sec: PackedVector3Array, dir: float) -> void:
	var mid := Vector3.ZERO
	for p in sec:
		mid += p
	mid /= sec.size()
	for k in sec.size():
		var a := sec[k]
		var b := sec[(k + 1) % sec.size()]
		var nz := (a - mid).cross(b - mid).z
		if absf(nz) < 1.0e-12:
			continue
		if nz * dir > 0.0:
			out.append(mid); out.append(a); out.append(b)
		else:
			out.append(mid); out.append(b); out.append(a)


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
