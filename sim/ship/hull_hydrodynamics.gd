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


func set_mesh_triangles(tris: PackedVector3Array) -> void:
	_verts = tris
	_total_area = 0.0
	for i in range(0, _verts.size(), 3):
		_total_area += 0.5 * (_verts[i + 1] - _verts[i]).cross(_verts[i + 2] - _verts[i]).length()


## 1ステップ分の力を計算して last_force / last_torque に入れる (加えるのは呼び出し側)。
## sway_velocity: 抗力から除く水平速度 (世界座標), yaw_rate: 除く回頭角速度 (鉛直軸まわり)
func compute(body: RigidBody3D, ocean: Ocean, sway_velocity := Vector3.ZERO, yaw_rate := 0.0) -> void:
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
