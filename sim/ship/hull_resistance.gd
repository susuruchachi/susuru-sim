class_name HullResistance
extends RefCounted
## 直進するときの船の抵抗 R(U) を船体の形から求める (起動時に一度だけ表にする)。
##
## R = 摩擦抵抗 (1+k)·½ρSU²·C_F + 造波抵抗 R_W + 船尾板の抵抗 R_TR
## - C_F: ITTC-1957 の摩擦抵抗係数 0.075 / (log10 Re - 2)²
## - 1+k: 形状影響係数 (肥えた小型船の目安 1.2)
## - R_W: Michell (1898) の薄い船の理論。船体表面を中心面へ投影した「わき出し」の分布から、
##   船が作る波 (ケルビン波) が運び去るエネルギーを積分する:
##     R_W = (4ρk₀²U²/π) ∫₀^∞ cosh²t |Σ s_i exp(λ²k₀ζ_i) exp(iλk₀ξ_i)|² dt,
##     λ = cosh t, k₀ = g/U², s_i = -n_ξ·A (三角形の前後方向の法線成分 × 面積)
##   (Wehausen & Laitone 1960; Tuck 1989 の形)。幅の広い船では大きめに出るとされる。
##   水に入った船尾板の後ろは死水で埋まるので、船尾板の吸い込みは後ろへ L/4 の長さに
##   散らして扱う (急に終わる面のままだと低速でも大きな波が出る計算になる)。
## - R_TR: 水に入った船尾板の後ろの圧力低下 (Holtrop & Mennen 1982):
##   ½ρU²A_T·0.2(1 - 0.2F_nT), F_nT = U/√(2gA_T/(B + B·C_WP))。F_nT ≥ 5 で船尾板は乾く。
## どれも三角形メッシュだけから計算するので、読み込んだ船体モデルにもそのまま使える。

const G := 9.81
const RHO := 1025.0
const NU := 1.19e-6

var form_factor := 1.2
## 船尾板の後ろにできる死水域を「仮想の後半部」とみなす長さ [m] (build で決める)
var virtual_run := 6.0
## 水に入っている船尾板の面積 [m²] (両舷)
var transom_area := 0.0
var beam := 4.0
var waterplane_area := 0.0
var length := 12.0
var wetted_area := 0.0
## 表: 速さ [m/s] と造波抵抗 [N]
var speeds := PackedFloat32Array()
var wave_resistance := PackedFloat32Array()

# Michell 積分用のわき出し (前後位置 ξ, 深さ ζ<0, 強さ s)
var _xi := PackedFloat32Array()
var _zeta := PackedFloat32Array()
var _s := PackedFloat32Array()
var _dxi := PackedFloat32Array()    # 三角形の前後の広がり
var _dzeta := PackedFloat32Array()  # 三角形の上下の広がり


## 計算が終わって表が使えるか (造波抵抗の表は別スレッドで作る。それまでは造波抵抗 0。
## 起動直後は止まっているので、低速では造波抵抗はもともとほとんど無い)
signal ready_changed
var is_ready := false
var _task := -1


## tris: ローカル座標の閉じた三角形 (前 = -Z, 右 = +X, 上 = +Y), waterline_y: 喫水線の高さ
## threaded = true なら造波抵抗の表を別スレッドで作る (スマホで起動が遅くならないように)
func build(tris: PackedVector3Array, waterline_y: float, p_length: float, p_beam: float,
		max_speed := 12.0, threaded := true) -> void:
	length = p_length
	beam = p_beam
	virtual_run = 0.25 * p_length
	_collect_sources(tris, waterline_y)
	is_ready = false
	if threaded:
		_task = WorkerThreadPool.add_task(_make_table.bind(max_speed, true), false, "Michell 造波抵抗")
	else:
		_make_table(max_speed, false)


func _make_table(max_speed: float, deferred: bool) -> void:
	var sp := PackedFloat32Array([0.0])
	var wr := PackedFloat32Array([0.0])
	# 低速は波がほとんど出ないので粗く、フルード数 0.2〜0.6 あたりを細かく
	var u := 0.25
	while u <= max_speed + 1.0e-3:
		sp.append(u)
		wr.append(michell(u))
		u += 0.25 if u < 6.0 else 0.5
	if deferred:
		_finish.call_deferred(sp, wr)
	else:
		_finish(sp, wr)


func _finish(sp: PackedFloat32Array, wr: PackedFloat32Array) -> void:
	speeds = sp
	wave_resistance = wr
	is_ready = true
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	ready_changed.emit()


## 表を作り始めたか (作り終えたか)
func started() -> bool:
	return is_ready or _task >= 0


## 全抵抗 [N] (前進の速さ U [m/s] に対して)
func total(U: float) -> float:
	var a := absf(U)
	if a < 1.0e-4:
		return 0.0
	return friction(a) + wave(a) + transom(a)


func transom(U: float) -> float:
	if transom_area <= 0.0:
		return 0.0
	var cwp := waterplane_area / (length * beam)
	var fnt := U / sqrt(2.0 * G * transom_area / (beam + beam * cwp))
	if fnt >= 5.0:
		return 0.0
	return 0.5 * RHO * U * U * transom_area * 0.2 * (1.0 - 0.2 * fnt)


func friction(U: float) -> float:
	var re := maxf(U * length / NU, 1.0e5)
	var lg := log(re) / log(10.0)
	var cf := 0.075 / ((lg - 2.0) * (lg - 2.0))
	return form_factor * 0.5 * RHO * wetted_area * U * U * cf


## 表から造波抵抗を補間。表より速いときは U² で延ばす (高速の排水量型船の近似)。
func wave(U: float) -> float:
	var n := speeds.size()
	if n < 2:
		return 0.0
	if U >= speeds[n - 1]:
		return wave_resistance[n - 1] * pow(U / speeds[n - 1], 2.0)
	var i := speeds.bsearch(U) - 1
	i = clampi(i, 0, n - 2)
	var t := (U - speeds[i]) / (speeds[i + 1] - speeds[i])
	return lerpf(wave_resistance[i], wave_resistance[i + 1], t)


## Michell 積分 (薄い船の造波抵抗) [N]
func michell(U: float) -> float:
	var k0 := G / (U * U)
	var n := _s.size()
	if n == 0:
		return 0.0
	# 最も浅いわき出しでも exp(2λ²k₀ζ) が十分小さくなる所まで t を積分する
	var zmin := 1.0e9
	var zmax := 0.0
	for i in n:
		zmin = minf(zmin, -_zeta[i])
		zmax = maxf(zmax, -_zeta[i])
	# 喫水線のすぐ下の小さな三角形 (船首尾の細かい断面) のために積分を延ばしすぎない。
	# そこまで短い波は三角形の広がりで平均されて消える
	zmin = maxf(zmin, maxf(0.02, 0.03 * zmax))
	var lam_max := sqrt(maxf(1.0, 9.0 / (k0 * zmin)))
	var t_max := minf(log(lam_max + sqrt(lam_max * lam_max - 1.0)), 7.0)
	# 波数 λk₀ と船長の積で振動するので、1周期に数点入るように刻む
	var steps := clampi(int(t_max * 60.0 + lam_max * k0 * length * 0.6), 120, 900)
	var dt := t_max / steps
	var sum := 0.0
	for j in steps + 1:
		var t := j * dt
		var lam := cosh(t)
		var kx := lam * k0
		var kz := lam * lam * k0
		var P := 0.0
		var Q := 0.0
		for i in n:
			# 三角形の広がりで平均する (点で置くと短い波が偽って強く出るため)
			var hz := 0.5 * kz * _dzeta[i]
			var hx := 0.5 * kx * _dxi[i]
			var ez := exp(kz * _zeta[i])
			if hz > 1.0e-4:
				# exp(kz ζ) の [ζ-Δ/2, ζ+Δ/2] での平均
				ez = (exp(kz * _zeta[i] + hz) - exp(kz * _zeta[i] - hz)) / (2.0 * hz)
			var avg_x := sin(hx) / hx if hx > 1.0e-4 else 1.0
			var e := _s[i] * ez * avg_x
			var ph := kx * _xi[i]
			P += e * cos(ph)
			Q += e * sin(ph)
		var f := lam * lam * (P * P + Q * Q)
		var wgt := 0.5 if j == 0 or j == steps else 1.0
		sum += wgt * f * dt
	return 4.0 * RHO * k0 * k0 * U * U / PI * sum


func _collect_sources(tris: PackedVector3Array, wl: float) -> void:
	_xi = PackedFloat32Array()
	_zeta = PackedFloat32Array()
	_s = PackedFloat32Array()
	_dxi = PackedFloat32Array()
	_dzeta = PackedFloat32Array()
	wetted_area = 0.0
	transom_area = 0.0
	waterplane_area = 0.0
	var poly: Array[Vector3] = []
	var hs: Array[float] = []
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		poly.clear()
		hs.clear()
		HullHydrodynamics._clip_edge(a, a.y - wl, b, b.y - wl, poly, hs)
		HullHydrodynamics._clip_edge(b, b.y - wl, c, c.y - wl, poly, hs)
		HullHydrodynamics._clip_edge(c, c.y - wl, a, a.y - wl, poly, hs)
		for j in range(1, poly.size() - 1):
			var p0 := poly[0]
			var p1 := poly[j]
			var p2 := poly[j + 1]
			var cr := (p1 - p0).cross(p2 - p0)
			var area := 0.5 * cr.length()
			if area < 1.0e-9:
				continue
			wetted_area += area
			waterplane_area += maxf(-cr.y * 0.5, 0.0)  # 下向きの面の水平投影 = 水線面積
			var cen := (p0 + p1 + p2) / 3.0
			# 右舷側 (x > 0) の面だけを中心面への投影として使う (左右対称)
			if cen.x <= 1.0e-6:
				continue
			var nrm := cr / (2.0 * area)
			# 前後方向 ξ = -z。s = -n_ξ A = n_z A
			var s := nrm.z * area
			if absf(s) < 1.0e-9:
				continue
			var dz := maxf(maxf(p0.y, p1.y), p2.y) - minf(minf(p0.y, p1.y), p2.y)
			# 平均をとる範囲が水面より上に出ないように
			var zc := minf(cen.y - wl, -0.5 * dz - 1.0e-3)
			if nrm.z > 0.9:
				# 船尾板 (後ろ向きの平らな面)。急に終わる面の後ろは実際には死水 (渦) で埋まるので、
				# 吸い込みを船尾板の後ろへ virtual_run の長さで滑らかに散らす (仮想の後半部)。
				transom_area += 2.0 * area
				const NSEG := 8
				for k in NSEG:
					_xi.append(-cen.z - (k + 0.5) / NSEG * virtual_run)
					_zeta.append(zc)
					_s.append(s / NSEG)
					_dxi.append(virtual_run / NSEG)
					_dzeta.append(dz)
				continue
			_xi.append(-cen.z)
			_zeta.append(zc)
			_s.append(s)
			_dxi.append(maxf(maxf(p0.z, p1.z), p2.z) - minf(minf(p0.z, p1.z), p2.z))
			_dzeta.append(dz)
