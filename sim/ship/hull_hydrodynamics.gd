class_name HullHydrodynamics
extends RefCounted
## 船体メッシュの三角形ごとに水の力を計算する。
##
## 手法 (Jacques Kerner "Water interaction model for boats in video games" を簡略化):
## 1. 各三角形を水面で切り、水中部分だけ残す
## 2. 静水圧 p = ρ·g·深さ を面に垂直にかける → 浮力 (アルキメデスの原理が自然に出る)
## 3. 面が水を押す向きに動いていれば圧力抵抗
## 4. 面に沿った流れには ITTC-1957 の摩擦抵抗係数で粘性抵抗
## 船体の形がそのまま力の分布になるので、形を変えれば浮き方・揺れ方も変わる。
##
## 水平面の操縦運動 (前進・横流れ・回頭) による力は ShipManeuvering (MMG) と
## HullResistance (直進抵抗) が受け持つ。三角形ごとの抗力では船体の揚力 (横流れで生じる
## 横力と Munk モーメント) が出ず、前進では船首を板とみなした抗力で抵抗が実物の
## 10倍近くになるため、ここでは水平の速度と回頭角速度を除いた相対速度で抗力を計算する
## (二重に数えないため)。上下揺れ・横揺れ・縦揺れの減衰と波による力はここで計算する。

const GRAVITY := 9.81
const WATER_VISCOSITY := 1.19e-6  # 動粘性係数 [m²/s] (15℃の海水)

## 圧力抵抗の係数 (面に正面からぶつかる流れ)
var pressure_drag_coef := 0.9
## 造波(放射)減衰の近似係数 [m/s]。船が揺れると波を作ってエネルギーを失う効果を
## 面の法線方向速度に比例する抵抗で表す (ポテンシャル理論を解く代わりの近似)。
var radiation_damping := 1.0
## 船の長さ [m] (レイノルズ数用)
var length := 10.0

## ローカル座標の三角形 (3頂点ずつ)
var _verts := PackedVector3Array()

# 最後のステップの結果 (表示・テスト用)
var last_buoyancy := Vector3.ZERO
var last_drag := Vector3.ZERO
var last_submerged_area := 0.0
var last_wetted_ratio := 0.0
var last_force := Vector3.ZERO   ## 重心にかかる合力 (世界座標)
var last_torque := Vector3.ZERO  ## 重心まわりのモーメント (世界座標)
var _total_area := 0.0


## 重なる頂点をまとめた頂点の表と、三角形ごとの頂点番号 (水面の高さを頂点ごとに 1 回だけ求める)
var _pv := PackedVector3Array()
var _idx := PackedInt32Array()
# 頂点ごとの作業用 (毎ステップ使い回す)
var _wp := PackedVector3Array()      # 世界座標
var _x0 := PackedVector2Array()      # 真上の水の粒子の元の位置 (次のステップの出発点)
var _x0_valid := PackedByteArray()
var _need := PackedByteArray()
var _vneed := PackedByteArray()
var _known := PackedByteArray()
var _eta := PackedFloat64Array()     # 水面の高さ
var _wv := PackedVector3Array()      # 水の粒子の速度
var _prev_pos := Vector3.INF


func set_mesh_triangles(tris: PackedVector3Array) -> void:
	_verts = tris
	_total_area = 0.0
	for i in range(0, _verts.size(), 3):
		_total_area += 0.5 * (_verts[i + 1] - _verts[i]).cross(_verts[i + 2] - _verts[i]).length()
	var map := {}
	_pv = PackedVector3Array()
	_idx = PackedInt32Array()
	_idx.resize(tris.size())
	for i in tris.size():
		var v := tris[i]
		if not map.has(v):
			map[v] = _pv.size()
			_pv.append(v)
		_idx[i] = map[v]
	var nv := _pv.size()
	_wp.resize(nv)
	_x0.resize(nv)
	_x0_valid.resize(nv)
	_x0_valid.fill(0)
	_need.resize(nv)
	_vneed.resize(nv)
	_known.resize(nv)
	_known.fill(0)
	_eta.resize(nv)
	_wv.resize(nv)
	_prev_pos = Vector3.INF
	_groups = 0
	_step = 0


## 1ステップ分の力を計算して last_force / last_torque に入れる (加えるのは呼び出し側)。
## sway_velocity: 抗力から除く水平速度 (世界座標), yaw_rate: 除く回頭角速度 (鉛直軸まわり)
##
## 速くするための工夫 (力の式は compute_reference と同じ):
## - 水面の高さと水の粒子の速度は、三角形の角ではなく重複をまとめた頂点ごとに 1 回だけ求める
## - 波の最も高い所より上にある三角形 (甲板・上の舷側) は水面を求めずに飛ばす
## - 水の粒子の元の位置 (ゲルストナー波の逆算) は前のステップの答えから始め、反復 1 回で済ませる
## - 小さい三角形の中では水の粒子の速度は直線的に変わるとみなし、頂点の値を内挿する
##
## groups > 1 (ブラウザ版など計算の遅いとき): 三角形を groups 組に交互に分け、1 回の呼び出しでは
## group 番目の組だけ計算し直す。合力は各組の最新の値の和。どの三角形も groups ステップに 1 回
## 計算されるが、重さは毎ステップ均等になる (全部を数ステップに 1 回まとめて計算すると、
## そのコマだけ重くなってカクつく)。
func compute(body: RigidBody3D, ocean: Ocean, sway_velocity := Vector3.ZERO, yaw_rate := 0.0,
		group := 0, groups := 1) -> void:
	if groups != _groups:
		_groups = groups
		_gsum.resize(groups)
		for g in groups:
			_gsum[g] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, 0.0]
		# 組は船の前後方向の区切り (船首・中央・船尾…)。隣り合う三角形は頂点を共有するので、
		# 同じ組にまとめると水面を求める頂点も組ごとにほぼ分かれる
		var order := []
		for t in range(0, _idx.size(), 3):
			order.append([_pv[_idx[t]].z + _pv[_idx[t + 1]].z + _pv[_idx[t + 2]].z, t])
		order.sort_custom(func(x, y): return x[0] < y[0])
		_gtris.resize(groups)
		for g in groups:
			var lst := PackedInt32Array()
			for k in range(order.size() * g / groups, order.size() * (g + 1) / groups):
				lst.append(order[k][1])
			_gtris[g] = lst
		# 初めは全部の組を計算する
		for g in groups:
			_compute_group(body, ocean, sway_velocity, yaw_rate, g, groups)
	else:
		_compute_group(body, ocean, sway_velocity, yaw_rate, group % groups, groups)
	var f := Vector3.ZERO
	var t := Vector3.ZERO
	var b := Vector3.ZERO
	var d := Vector3.ZERO
	var a := 0.0
	for e in _gsum:
		f += e[0]
		t += e[1]
		b += e[2]
		d += e[3]
		a += e[4]
	last_force = f
	last_torque = t
	last_buoyancy = b
	last_drag = d
	last_submerged_area = a
	last_wetted_ratio = a / maxf(_total_area, 1.0e-6)


## 水面をまたいでいない (深く潜っている)。船体まわりの波の見た目が古い水面を使わないように
func set_dry() -> void:
	_known.fill(0)
	_groups = 0   # 水面に戻ったら全部の組を計算し直す
	last_wetted_ratio = 1.0


var _groups := 0
var _gsum: Array = []
var _gtris: Array[PackedInt32Array] = []
var _step := 0
var _prev_xf := Transform3D()


func _compute_group(body: RigidBody3D, ocean: Ocean, sway_velocity: Vector3, yaw_rate: float,
		group: int, groups: int) -> void:
	var rho := ocean.water_density
	var xf := body.global_transform
	var com := xf * body.center_of_mass
	var v_lin := body.linear_velocity
	var w := body.angular_velocity
	var yaw := Vector3(0.0, yaw_rate, 0.0)
	var nv := _pv.size()

	var speed := v_lin.length()
	var re := maxf(speed * length / WATER_VISCOSITY, 1.0e4)
	var log_re := log(re) / log(10.0)
	var cf := 0.075 / pow(log_re - 2.0, 2.0)

	# 頂点を世界座標へ。波の最も高い所より下にある頂点を含む三角形だけ水面を求める
	var top := ocean.max_height() + 1.0e-3
	# 出発点: 前のステップの元の位置 + その頂点が動いた分 (大きく飛んだら最初から)
	# (同じステップで複数の組を計算するときは頂点は一度だけ動かす)
	var jumped := (xf.origin - _prev_pos).length_squared() > 1.0
	if not xf.is_equal_approx(_prev_xf) or _step == 0:
		_step += 1
		_prev_xf = xf
		_prev_pos = xf.origin
		if jumped:
			_x0_valid.fill(0)
			_known.fill(0)
		for i in nv:
			var q := xf * _pv[i]
			if not jumped:
				_x0[i] += Vector2(q.x - _wp[i].x, q.z - _wp[i].z)
			_wp[i] = q
			# しばらく求めていない頂点は出発点が古いので最初から
			if _x0_valid[i] > 0:
				_x0_valid[i] = 0 if _x0_valid[i] > 2 * groups + 2 else _x0_valid[i] + 1
	_need.fill(0)
	var any := false
	var tris: PackedInt32Array = _gtris[group]
	for i in tris:
		var ia := _idx[i]
		var ib := _idx[i + 1]
		var ic := _idx[i + 2]
		if _wp[ia].y < top or _wp[ib].y < top or _wp[ic].y < top:
			_need[ia] = 1
			_need[ib] = 1
			_need[ic] = 1
			any = true
	# _known: 水面の高さを (この組か、ほかの組の最近のステップで) 求めてある頂点。船体まわりの波の見た目が使う
	for i in tris:
		_known[_idx[i]] = _need[_idx[i]]
		_known[_idx[i + 1]] = _need[_idx[i + 1]]
		_known[_idx[i + 2]] = _need[_idx[i + 2]]
	if any:
		ocean.sample_heights(_wp, _need, _x0, _x0_valid, _eta)
		# 求めた頂点は、次のステップの出発点に使える (値は求めてからのステップ数 + 1)
		for i in nv:
			if _need[i] == 1:
				_x0_valid[i] = 1
		# 水の速度は、水に入っている三角形の頂点だけ
		_vneed.fill(0)
		for i in tris:
			var ia := _idx[i]
			var ib := _idx[i + 1]
			var ic := _idx[i + 2]
			if _need[ia] == 0:
				continue
			if _wp[ia].y < _eta[ia] or _wp[ib].y < _eta[ib] or _wp[ic].y < _eta[ic]:
				_vneed[ia] = 1
				_vneed[ib] = 1
				_vneed[ic] = 1
		ocean.sample_velocities(_wp, _vneed, _x0, _eta, _wv)

	var total_force := Vector3.ZERO
	var total_torque := Vector3.ZERO
	var buoy := Vector3.ZERO
	var drag := Vector3.ZERO
	var wet_area := 0.0

	var poly: Array[Vector3] = []
	var hs: Array[float] = []
	var vw: Array[Vector3] = []
	if any:
		for i in tris:
			var ia := _idx[i]
			var ib := _idx[i + 1]
			var ic := _idx[i + 2]
			if _need[ia] == 0:
				continue
			var a := _wp[ia]
			var b := _wp[ib]
			var c := _wp[ic]
			var ha := a.y - _eta[ia]
			var hb := b.y - _eta[ib]
			var hc := c.y - _eta[ic]
			if ha >= 0.0 and hb >= 0.0 and hc >= 0.0:
				continue
			poly.clear()
			hs.clear()
			vw.clear()
			if ha < 0.0 and hb < 0.0 and hc < 0.0:
				poly.append_array([a, b, c])
				hs.append_array([ha, hb, hc])
				vw.append_array([_wv[ia], _wv[ib], _wv[ic]])
			else:
				# 水面で切る (Sutherland–Hodgman、h < 0 が水中)。水の速度も同じ割合で内挿する
				_clip_edge_v(a, ha, _wv[ia], b, hb, _wv[ib], poly, hs, vw)
				_clip_edge_v(b, hb, _wv[ib], c, hc, _wv[ic], poly, hs, vw)
				_clip_edge_v(c, hc, _wv[ic], a, ha, _wv[ia], poly, hs, vw)
				if poly.size() < 3:
					continue
			for j in range(1, poly.size() - 1):
				var p0 := poly[0]
				var p1 := poly[j]
				var p2 := poly[j + 1]
				var cr := (p1 - p0).cross(p2 - p0)
				var area := 0.5 * cr.length()
				if area < 1.0e-8:
					continue
				var n := cr / (2.0 * area)  # 外向き法線
				var centroid := (p0 + p1 + p2) / 3.0
				var d0 := maxf(-hs[0], 0.0)
				var d1 := maxf(-hs[j], 0.0)
				var d2 := maxf(-hs[j + 1], 0.0)
				var dsum := d0 + d1 + d2
				var depth := dsum / 3.0

				# 静水圧 (外向き法線の逆向きに押される)
				var f_b := -rho * GRAVITY * depth * area * n

				# 面の速度 (水の粒子の速度との相対)
				var r := centroid - com
				var v := v_lin + w.cross(r) - (vw[0] + vw[j] + vw[j + 1]) / 3.0 - sway_velocity - yaw.cross(r)
				var vn := v.dot(n)
				var f_d := -rho * radiation_damping * area * vn * n
				if vn > 0.0:
					f_d += -0.5 * rho * pressure_drag_coef * area * vn * vn * n
				var vt := v - vn * n
				f_d += -0.5 * rho * cf * area * vt.length() * vt

				# 圧力の中心 (compute_reference の説明を参照)
				var r_cp := r
				if dsum > 1.0e-9:
					r_cp = (dsum * (p0 + p1 + p2) + d0 * p0 + d1 * p1 + d2 * p2) / (4.0 * dsum) - com
				var f := f_b + f_d
				total_force += f
				total_torque += r_cp.cross(f_b) + r.cross(f_d)
				buoy += f_b
				drag += f_d
				wet_area += area

	_gsum[group] = [total_force, total_torque, buoy, drag, wet_area]


static func _clip_edge_v(p: Vector3, hp: float, vp: Vector3, q: Vector3, hq: float, vq: Vector3,
		out: Array[Vector3], out_h: Array[float], out_v: Array[Vector3]) -> void:
	var p_in := hp < 0.0
	var q_in := hq < 0.0
	if p_in:
		out.append(p)
		out_h.append(hp)
		out_v.append(vp)
	if p_in != q_in:
		var t := hp / (hp - hq)
		out.append(p.lerp(q, t))
		out_h.append(0.0)
		out_v.append(vp.lerp(vq, t))


## compute と同じ力を、点ごとに Ocean.height_at / water_velocity_at を呼んで素直に計算する
## (遅い。compute の検算用)。
func compute_reference(body: RigidBody3D, ocean: Ocean, sway_velocity := Vector3.ZERO, yaw_rate := 0.0) -> void:
	var rho := ocean.water_density
	var xf := body.global_transform
	var com := body.global_transform * body.center_of_mass
	var v_lin := body.linear_velocity
	var w := body.angular_velocity
	var yaw := Vector3(0.0, yaw_rate, 0.0)

	var speed := v_lin.length()
	var re := maxf(speed * length / WATER_VISCOSITY, 1.0e4)
	var log_re := log(re) / log(10.0)
	var cf := 0.075 / pow(log_re - 2.0, 2.0)

	var total_force := Vector3.ZERO
	var total_torque := Vector3.ZERO
	var buoy := Vector3.ZERO
	var drag := Vector3.ZERO
	var wet_area := 0.0

	var poly: Array[Vector3] = []
	var hs: Array[float] = []
	for i in range(0, _verts.size(), 3):
		var a := xf * _verts[i]
		var b := xf * _verts[i + 1]
		var c := xf * _verts[i + 2]
		var ha := ocean.signed_height(a)
		var hb := ocean.signed_height(b)
		var hc := ocean.signed_height(c)
		if ha >= 0.0 and hb >= 0.0 and hc >= 0.0:
			continue
		# 水面で切る (Sutherland–Hodgman、h < 0 が水中)
		poly.clear()
		hs.clear()
		_clip_edge(a, ha, b, hb, poly, hs)
		_clip_edge(b, hb, c, hc, poly, hs)
		_clip_edge(c, hc, a, ha, poly, hs)
		if poly.size() < 3:
			continue
		for j in range(1, poly.size() - 1):
			var p0 := poly[0]
			var p1 := poly[j]
			var p2 := poly[j + 1]
			var cr := (p1 - p0).cross(p2 - p0)
			var area := 0.5 * cr.length()
			if area < 1.0e-8:
				continue
			var n := cr / (2.0 * area)  # 外向き法線
			var centroid := (p0 + p1 + p2) / 3.0
			var depth := -(hs[0] + hs[j] + hs[j + 1]) / 3.0
			depth = maxf(depth, 0.0)

			# 静水圧 (外向き法線の逆向きに押される)
			var f_b := -rho * GRAVITY * depth * area * n

			# 面の速度 (水の粒子の速度との相対)
			var r := centroid - com
			var v := v_lin + w.cross(r) - ocean.water_velocity_at(centroid) - sway_velocity - yaw.cross(r)
			var vn := v.dot(n)
			var f_d := -rho * radiation_damping * area * vn * n
			if vn > 0.0:
				f_d += -0.5 * rho * pressure_drag_coef * area * vn * vn * n
			var vt := v - vn * n
			f_d += -0.5 * rho * cf * area * vt.length() * vt

			# 静水圧は深さとともに直線的に増えるので、圧力の中心は図心より深い所にある。
			# ∫p·x dA = A/12·[Σp·Σx + Σp_i·x_i] から圧力中心を求める (図心で近似すると
			# 三角形の分け方次第で左右がわずかに食い違い、静水中で船が回り出す)。
			var d0 := maxf(-hs[0], 0.0)
			var d1 := maxf(-hs[j], 0.0)
			var d2 := maxf(-hs[j + 1], 0.0)
			var dsum := d0 + d1 + d2
			var r_cp := r
			if dsum > 1.0e-9:
				r_cp = (dsum * (p0 + p1 + p2) + d0 * p0 + d1 * p1 + d2 * p2) / (4.0 * dsum) - com
			var f := f_b + f_d
			total_force += f
			total_torque += r_cp.cross(f_b) + r.cross(f_d)
			buoy += f_b
			drag += f_d
			wet_area += area

	last_force = total_force
	last_torque = total_torque
	last_buoyancy = buoy
	last_drag = drag
	last_submerged_area = wet_area
	last_wetted_ratio = wet_area / maxf(_total_area, 1.0e-6)


static func _clip_edge(p: Vector3, hp: float, q: Vector3, hq: float,
		out: Array[Vector3], out_h: Array[float]) -> void:
	var p_in := hp < 0.0
	var q_in := hq < 0.0
	if p_in:
		out.append(p)
		out_h.append(hp)
	if p_in != q_in:
		var t := hp / (hp - hq)
		out.append(p.lerp(q, t))
		out_h.append(0.0)


## 平らな水面 (y = waterline_y) のときに押しのける水の体積 [m³]。ローカル座標で計算。
static func displaced_volume(tris: PackedVector3Array, waterline_y := 0.0) -> float:
	return displacement(tris, waterline_y)[0]


## [体積, 浮心(押しのけた水の重心)] を返す
static func displacement(tris: PackedVector3Array, waterline_y := 0.0) -> Array:
	var vol := 0.0
	var moment := Vector3.ZERO
	var poly: Array[Vector3] = []
	var hs: Array[float] = []
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		poly.clear()
		hs.clear()
		_clip_edge(a, a.y - waterline_y, b, b.y - waterline_y, poly, hs)
		_clip_edge(b, b.y - waterline_y, c, c.y - waterline_y, poly, hs)
		_clip_edge(c, c.y - waterline_y, a, a.y - waterline_y, poly, hs)
		for j in range(1, poly.size() - 1):
			var cr := (poly[j] - poly[0]).cross(poly[j + 1] - poly[0])
			var depth := -(hs[0] + hs[j] + hs[j + 1]) / 3.0
			# 静水圧の上向き成分の合計 / (ρg) = 体積
			var dv := depth * (-0.5 * cr.y)
			vol += dv
			var cen := (poly[0] + poly[j] + poly[j + 1]) / 3.0
			# 鉛直の柱 (面→水面) の重心で近似
			moment += dv * Vector3(cen.x, (cen.y + waterline_y) * 0.5, cen.z)
	return [vol, moment / vol if absf(vol) > 1.0e-9 else Vector3.ZERO]
