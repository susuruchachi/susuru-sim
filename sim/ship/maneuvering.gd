class_name ShipManeuvering
extends RefCounted
## 船の操縦運動 (水平面の前後・横・回頭) の力を出す。MMG 標準法にもとづく。
##
## 参考文献
## - Yasukawa, H. & Yoshimura, Y. (2015) "Introduction of MMG standard method for ship
##   maneuvering predictions", J. Marine Science and Technology 20(1), 37-52.
##   (式の形と KVLCC2 の係数)
## - Yoshimura, Y. & Ma, N. (2003) "Manoeuvring prediction of fishing vessels",
##   MARSIM'03 (https://hdl.handle.net/2115/757). 小型船・漁船の微係数推定式 (L/B 2.6〜5.2)。
##   線形微係数はその中で使われている Kijima et al. (1990) の式。
## - Clarke, D. et al. (1983) 横方向付加質量・付加慣性モーメントの推定式。
## - 大きな横流れ・後進・その場回頭は MMG の多項式の範囲外なので、横流れ抵抗
##   (cross-flow drag, 船体を細片に分けて横からの流れの抗力を積分) に滑らかに切り替える。
##
## 座標 (MMG の慣例): x = 前、y = 右舷、z = 下。r = 上から見て時計回り (右回頭) が正。
## u, v, r は船体中央 (midship) での値。力 X, Y [N], モーメント N [N·m] も船体中央まわり。
## 舵角 delta は正 = 右へ曲がる向き。プロペラ回転 n [回/秒] は正 = 前進。

const RHO := 1025.0

# ---- 主要寸法 ----
var L := 12.0          ## 垂線間長 [m]
var B := 4.0           ## 幅 [m]
var d := 1.2           ## 喫水 [m]
var mass := 41000.0    ## 質量 [kg]
var x_G := 0.0         ## 重心の前後位置 (船体中央から前が正) [m]
var I_zG := 0.0        ## 重心まわりの回頭慣性モーメント [kg·m²]

# ---- 付加質量 (無次元: m' = m / (½ρL²d), J' = J / (½ρL⁴d)) ----
var mx_nd := 0.0
var my_nd := 0.0
var jz_nd := 0.0

# ---- 船体の微係数 (Yasukawa の形: v' = v/U, r' = rL/U) ----
var R0 := 0.0          ## 直進抵抗係数 R'0 (resistance があればそちらを使う)
## 直進抵抗を船体の形から計算した表 (摩擦 + 造波)。null なら R'0 を使う。
var resistance: HullResistance
var X_vv := 0.0
var X_vr := 0.0
var X_rr := 0.0
var X_vvvv := 0.0
var Y_v := 0.0
var Y_r := 0.0
var Y_vvv := 0.0
var Y_vvr := 0.0
var Y_vrr := 0.0
var Y_rrr := 0.0
var N_v := 0.0
var N_r := 0.0
var N_vvv := 0.0
var N_vvr := 0.0
var N_vrr := 0.0
var N_rrr := 0.0

# ---- プロペラ ----
var D_p := 1.0         ## 直径 [m]
var n_props := 1       ## スクリューの数 (推力はこの倍。舵への後流は 1 個分で見る)
var t_P := 0.2         ## 推力減少率
var w_P0 := 0.2        ## 直進時の有効伴流率
var x_P := -0.48       ## プロペラ位置 x'P (船長比)
var k0 := 0.2931       ## K_T = k0 + k1 J + k2 J²
var k1 := -0.2753
var k2 := -0.1385
var astern_efficiency := 0.7  ## 後進時の推力 / 前進時 (固定ピッチプロペラ)

# ---- 舵 ----
var A_R := 0.7         ## 舵面積 [m²]
var H_R := 1.1         ## 舵の高さ (スパン) [m]
var t_R := 0.2         ## 舵による抵抗増加
var a_H := 0.1         ## 舵が船体に起こす横力の割合
var x_H_nd := -0.45    ## その作用点 x'H
var x_R_nd := -0.5     ## 舵の位置 x'R
var epsilon := 1.0     ## 舵位置の伴流比 (1-w_R)/(1-w_P)
var kappa := 0.5       ## プロペラ後流の増速の割合
var gamma_R_minus := 0.5  ## 整流係数 (β_R < 0)
var gamma_R_plus := 0.5   ## 整流係数 (β_R > 0)
var l_R_nd := -0.8     ## 整流の有効位置 l'R
var stall_deg := 35.0  ## これより大きい迎角では平板の値へ移る
var f_alpha_given := -1.0  ## 揚力傾斜が実測で分かっている場合 (>0 ならこちらを使う)

# ---- 旋回の大きさの調整 (tune_turn) ----
## 舵の効き [倍]。1 = 船の形から決めたまま。大きいほど小さく回る
var turn_gain := 1.0
var _yaw_damp := 1.0   ## 回頭を止めようとする船体の力 [倍] (= 1/√turn_gain)

# ---- 大きな横流れ・低速用 ----
var crossflow_cd := 0.8   ## 船体断面の横流れ抗力係数 (丸いビルジの船で 0.6〜1.0)

# ---- 浅い水 (RestrictedWater) ----
## 水深 [m] (INF = 深い)。set_water_depth で変える。
var water_depth := INF
var cb := 0.6           ## 方形係数 (浅水の補正に使う)
var _deep := {}         ## 深い水での係数 (補正の元)
var _factors := {}

# ---- 直近の結果 (表示・テスト用) ----
var last_thrust := 0.0     ## プロペラ推力 T [N] (推力減少前)
var last_X_P := 0.0
var last_rudder_normal := 0.0
var last_rudder_inflow := 0.0
var last_Y_H := 0.0
var last_Y_R := 0.0
var last_crossflow_weight := 0.0


func q_nd() -> float:
	return 0.5 * RHO * L * L * d


func m_x() -> float:
	return mx_nd * q_nd()


func m_y() -> float:
	return my_nd * q_nd()


func J_z() -> float:
	return jz_nd * 0.5 * RHO * pow(L, 4.0) * d


func rudder_aspect() -> float:
	return H_R * H_R / A_R


## 舵の揚力傾斜 (藤井の式): f_α = 6.13Λ / (Λ + 2.25)
func f_alpha() -> float:
	if f_alpha_given > 0.0:
		return f_alpha_given
	var lam := rudder_aspect()
	return 6.13 * lam / (lam + 2.25)


func eta() -> float:
	return minf(D_p / H_R, 1.0)


## プロペラの単独推力係数
func kt(j: float) -> float:
	return k0 + k1 * j + k2 * j * j


## 船体中央での u, v, r [m/s, m/s, rad/s]、舵角 [rad]、プロペラ回転 [rps] から
## [X, Y, N] を返す (船体中央まわり)。内訳は last_* に残る。
## 返す力は流体からの力だけで、付加質量による慣性項は含まない (運動方程式側で扱う)。
func forces(u: float, v: float, r: float, delta: float, n: float) -> Vector3:
	var hull := hull_forces(u, v, r)
	var prop := propeller_force(u, v, r, n)
	var rud := rudder_forces(u, v, r, delta, n)
	last_Y_H = hull.y
	last_Y_R = rud.y
	return hull + rud + Vector3(prop, 0.0, 0.0)


## 船体の力 [X_H, Y_H, N_H]
func hull_forces(u: float, v: float, r: float) -> Vector3:
	var U2 := u * u + v * v
	var U := sqrt(U2)
	# 速度の向きの目安: 回頭による船首尾の横速度 (rL/2) も含めた速さに対する前進成分
	var Ueff := sqrt(U2 + 0.25 * r * r * L * L)
	if Ueff < 1.0e-6:
		last_crossflow_weight = 0.0
		return Vector3.ZERO
	var c := u / Ueff
	# MMG の多項式は 横流れ角 ~35° まで。60° (や後進・その場回頭) では横流れ抵抗だけ。
	var w := 1.0 - smoothstep(0.5, 0.82, c)
	last_crossflow_weight = w

	var f := Vector3.ZERO
	if w < 1.0 and U > 1.0e-6:
		var vp := v / U
		var rp := clampf(r * L / U, -1.5, 1.5)
		var q := 0.5 * RHO * L * d * U2
		var X := q * (-R0 + X_vv * vp * vp + X_vr * vp * rp + X_rr * rp * rp + X_vvvv * pow(vp, 4.0))
		var Y := q * (Y_v * vp + Y_r * rp + Y_vvv * vp * vp * vp + Y_vvr * vp * vp * rp
			+ Y_vrr * vp * rp * rp + Y_rrr * rp * rp * rp)
		var N := q * L * (N_v * vp + N_vvv * vp * vp * vp + N_vrr * vp * rp * rp
			+ _yaw_damp * (N_r * rp + N_vvr * vp * vp * rp + N_rrr * rp * rp * rp))
		f += (1.0 - w) * Vector3(X, Y, N)
	if w > 0.0:
		f += w * _crossflow(u, v, r)
	if resistance:
		f.x -= signf(u) * resistance.total(_shallow_speed(u))
	elif is_finite(water_depth) and U > 1.0e-6:
		# 抵抗の表が無いとき: 同じ抵抗係数で速さを上げた分 (抵抗 ∝ 速さ²)
		var k := 1.0 / (1.0 - RestrictedWater.lackenby_speed_loss(midship_area(), water_depth, absf(u)))
		f.x -= 0.5 * RHO * L * d * R0 * u * absf(u) * (k * k - 1.0) * (1.0 - w)
	return f


## 中央横断面積 A_M [m²] (中央横断面係数 0.95 とみなす)
func midship_area() -> float:
	return 0.95 * B * d


## 浅い水での抵抗は、深い水でこの速さのときの抵抗 (Lackenby の速力低下)
func _shallow_speed(u: float) -> float:
	if not is_finite(water_depth):
		return u
	return u / (1.0 - RestrictedWater.lackenby_speed_loss(midship_area(), water_depth, absf(u)))


## 水深を変える。船体の微係数と付加質量を深い水の値から補正し直す (水深が 2% 以上変わったときだけ)。
func set_water_depth(h: float) -> void:
	if not is_finite(h) and not is_finite(water_depth):
		return
	if is_finite(h) and is_finite(water_depth) and absf(h - water_depth) < 0.02 * water_depth:
		return
	if _deep.is_empty():
		for k in DEPTH_KEYS:
			_deep[k] = get(k)
	water_depth = h
	var b1 := cb * B * pow(1.0 + B / L, 2.0)
	var f := RestrictedWater.shallow_factors(h / d if is_finite(h) else INF, b1 / d, B / d, L / d, cb)
	_factors = f
	for k in DEPTH_KEYS:
		set(k, _deep[k] * f[DEPTH_KEYS[k]])


## 浅水の補正: 係数の名前 → どの倍率を掛けるか
const DEPTH_KEYS := {
	"Y_v": "gv", "Y_r": "gv", "N_v": "gv", "N_r": "gnr",
	"Y_vvv": "gv", "Y_vvr": "gv", "Y_vrr": "gv", "Y_rrr": "gnr",
	"N_vvv": "gv", "N_vvr": "gv", "N_vrr": "gnr", "N_rrr": "gnr",
	"X_vv": "gv", "X_vr": "gv", "X_rr": "gnr",
	"mx_nd": "m11", "my_nd": "m22", "jz_nd": "m66",
	"crossflow_cd": "gv",
}


## 今の浅水の補正の倍率 (表示・テスト用)。深い水なら空
func shallow_factor(key: String) -> float:
	return _factors.get(key, 1.0)


## 横流れ抵抗 (船体を細片に分けて積分) + Munk モーメント。低速・大横流れ・後進用。
func _crossflow(u: float, v: float, r: float) -> Vector3:
	const SEGMENTS := 10
	var dx := L / SEGMENTS
	var Y := 0.0
	var N := 0.0
	for i in SEGMENTS:
		var x := -0.5 * L + (i + 0.5) * dx
		var vl := v + x * r
		var f := -0.5 * RHO * d * crossflow_cd * absf(vl) * vl * dx
		Y += f
		N += x * f
	# Munk モーメント (前進・後進の向きで符号が変わる)。前進時は線形微係数 N'v と一致する。
	N += 0.5 * RHO * L * L * d * N_v * u * v
	# 斜めに進むときの前後方向の抵抗増し (X'vv の延長)
	var U2 := u * u + v * v
	var X := 0.0
	if U2 > 1.0e-8:
		X = 0.5 * RHO * L * d * X_vv * v * v * signf(u)
	return Vector3(X, Y, N)


## プロペラ有効伴流率 w_P
func wake_fraction(u: float, v: float, r: float) -> float:
	var U := sqrt(u * u + v * v)
	if U < 1.0e-6:
		return w_P0
	var beta_p := (-v - x_P * L * r) / U
	return w_P0 * exp(-4.0 * beta_p * beta_p)


## プロペラによる前後力 X_P = (1 - t_P) T
func propeller_force(u: float, v: float, r: float, n: float) -> float:
	last_thrust = 0.0
	last_X_P = 0.0
	if absf(n) < 1.0e-3:
		return 0.0
	var up := (1.0 - wake_fraction(u, v, r)) * u
	var T := 0.0
	if n > 0.0:
		var j := up / (n * D_p)
		T = RHO * n * n * pow(D_p, 4.0) * kt(maxf(j, 0.0)) if j >= 0.0 else RHO * n * n * pow(D_p, 4.0) * k0
	else:
		# 後進: 逆回転。前進側の K_T を流用し、効率を落とす。
		var ja := maxf(-up / (-n * D_p), 0.0)
		T = -astern_efficiency * RHO * n * n * pow(D_p, 4.0) * kt(ja)
	T *= n_props
	last_thrust = T
	last_X_P = (1.0 - t_P) * T
	return last_X_P


## 舵の力 [X_R, Y_R, N_R]
func rudder_forces(u: float, v: float, r: float, delta: float, n: float) -> Vector3:
	var up := (1.0 - wake_fraction(u, v, r)) * u
	var u_R := 0.0
	if n > 0.0:
		# プロペラ後流 (運動量理論) で舵の前後流速が増す
		var upp := maxf(up, 0.0)
		var j := upp / (n * D_p)
		var kt_ := kt(j)
		var wash2 := maxf(upp * upp + 8.0 * kt_ * n * n * D_p * D_p / PI, 0.0)
		var u_wash := upp + kappa * (sqrt(wash2) - upp)
		var e := eta()
		u_R = epsilon * sqrt(e * u_wash * u_wash + (1.0 - e) * upp * upp)
		if up < 0.0:
			u_R += epsilon * up  # 後進中は後ろからの流れが後流を打ち消す (近似)
	else:
		u_R = epsilon * up
	# 横方向: 船体による整流 (γ_R) と回頭による流れ (l_R)
	var beta_R_U := -v - l_R_nd * L * r   # = U·β_R
	var gamma := gamma_R_minus if beta_R_U < 0.0 else gamma_R_plus
	var v_R := gamma * beta_R_U
	var UR2 := u_R * u_R + v_R * v_R
	last_rudder_inflow = sqrt(UR2)
	if UR2 < 1.0e-8:
		last_rudder_normal = 0.0
		return Vector3.ZERO
	var alpha := delta - atan2(v_R, u_R)
	var F_N := 0.5 * RHO * A_R * UR2 * _normal_coef(alpha)
	last_rudder_normal = F_N
	var X := -(1.0 - t_R) * F_N * sin(delta)
	var Y := -(1.0 + a_H) * F_N * cos(delta)
	var N := -(x_R_nd + a_H * x_H_nd) * L * F_N * cos(delta)
	# 小さく回る設定でも、舵の抵抗までは増やさない (回るたびに止まりかけてしまう)
	return Vector3(X * minf(turn_gain, 1.0), Y * turn_gain, N * turn_gain)


func set_turn_gain(k: float) -> void:
	turn_gain = k
	_yaw_damp = 1.0 / sqrt(k)


## 直進 (回転 n) で釣り合う速さ [m/s]
func steady_speed(n: float) -> float:
	var lo := 0.0
	var hi := n * D_p * 2.0
	for i in 30:
		var mid := 0.5 * (lo + hi)
		if forces(mid, 0.0, 0.0, 0.0, n).x > 0.0:
			lo = mid
		else:
			hi = mid
	return maxf(lo, 0.1)


## 直進から舵いっぱいで 180° 回ったときの横のずれ (旋回径) を L の倍数で返す。
## gear: 舵を切る速さ [rad/s]。回りきれなければ 99
func turning_diameter(u0: float, n: float, max_rudder: float, gear: float) -> float:
	var st := PackedFloat64Array([u0, 0.0, 0.0, 0.0, 0.0, 0.0])
	var dt := 0.1 * L / u0
	var delta := 0.0
	for i in 800:
		delta = move_toward(delta, max_rudder, gear * dt)
		var y0 := st[4]
		var psi0 := st[5]
		st = step_3dof(st, delta, n, dt)
		if not is_finite(st[5]):
			break
		if st[5] >= PI:
			return lerpf(y0, st[4], (PI - psi0) / (st[5] - psi0)) / L
	return 99.0


## 旋回径が L の target 倍になるように舵の効きを決める (target <= 0 なら船の形から決めたまま)。
## 水深は一時的に深い水にして計算する (浅い所で大きく回るのはそのまま残る)。
## 返り値は [決めたあとの旋回径, 自動のときの旋回径] (L の倍数)。届かない値は一番近い所になる。
func tune_turn(target: float, n: float, max_rudder: float, gear: float) -> Vector2:
	var h := water_depth
	set_water_depth(INF)
	set_turn_gain(1.0)
	var u0 := steady_speed(n)
	var auto := turning_diameter(u0, n, max_rudder, gear)
	var got := auto
	if target > 0.0:
		var lo := log(MIN_TURN_GAIN)
		var hi := log(MAX_TURN_GAIN)
		for i in 10:
			var mid := 0.5 * (lo + hi)
			set_turn_gain(exp(mid))
			got = turning_diameter(u0, n, max_rudder, gear)
			if absf(got - target) < 0.01 * target:
				break
			if got > target:
				lo = mid
			else:
				hi = mid
	set_water_depth(h)
	return Vector2(got, auto)


const MIN_TURN_GAIN := 0.05
const MAX_TURN_GAIN := 6.0


## 舵の直圧力係数 C_N(α)。失速角までは MMG の f_α sin α、その先は平板 (1.2 sin α) へ。
func _normal_coef(alpha: float) -> float:
	var s := sin(alpha)
	var a := asin(minf(absf(s), 1.0))  # 0〜90°
	var st := deg_to_rad(stall_deg)
	var lift := f_alpha() * sin(a)
	var plate := 1.2 * sin(a)
	var t := smoothstep(st, st + deg_to_rad(10.0), a)
	return signf(s) * lerpf(lift, maxf(plate, 0.0), t)


## 3自由度 (前後・横・回頭) の運動方程式を1ステップ進める (テスト・予測用)。
## state = [u, v, r, x0, y0, psi] (x0 北, y0 東, psi 方位)。重心のずれ x_G も含む。
func step_3dof(state: PackedFloat64Array, delta: float, n: float, dt: float) -> PackedFloat64Array:
	# 4次のルンゲ・クッタ
	var k1_ := _deriv(state, delta, n)
	var k2_ := _deriv(_add(state, k1_, dt * 0.5), delta, n)
	var k3_ := _deriv(_add(state, k2_, dt * 0.5), delta, n)
	var k4_ := _deriv(_add(state, k3_, dt), delta, n)
	var out := PackedFloat64Array()
	out.resize(state.size())
	for i in state.size():
		out[i] = state[i] + dt / 6.0 * (k1_[i] + 2.0 * k2_[i] + 2.0 * k3_[i] + k4_[i])
	return out


func _add(a: PackedFloat64Array, b: PackedFloat64Array, h: float) -> PackedFloat64Array:
	var o := a.duplicate()
	for i in o.size():
		o[i] += b[i] * h
	return o


func _deriv(s: PackedFloat64Array, delta: float, n: float) -> PackedFloat64Array:
	var u := s[0]
	var v := s[1]
	var r := s[2]
	var psi := s[5]
	var f := forces(u, v, r, delta, n)
	var m := mass
	var mx := m_x()
	var my := m_y()
	var Iz := I_zG + x_G * x_G * m + J_z()
	# (m+mx)u̇ - (m+my)vr - x_G m r² = X
	# (m+my)v̇ + (m+mx)ur + x_G m ṙ = Y
	# Iz ṙ + x_G m (v̇ + ur) = N
	var du := (f.x + (m + my) * v * r + x_G * m * r * r) / (m + mx)
	var a := m + my
	var bb := x_G * m
	var rhs1 := f.y - (m + mx) * u * r
	var rhs2 := f.z - x_G * m * u * r
	var det := a * Iz - bb * bb
	var dv := (rhs1 * Iz - bb * rhs2) / det
	var dr := (a * rhs2 - bb * rhs1) / det
	var o := PackedFloat64Array([du, dv, dr,
		u * cos(psi) - v * sin(psi), u * sin(psi) + v * cos(psi), r])
	return o


# ======================================================================
# 係数の用意
# ======================================================================

## 主要寸法から小型船・漁船の推定式で係数を作る (Yoshimura ら MARSIM 2003)。
## cb: 方形係数, trim: 船尾トリム [m]。推定式のデータ範囲 (L/B 2.6〜5.2, d/B 0.37〜0.46,
## Cb 0.57〜0.66) から外れる値は範囲の端に寄せて使う。
static func estimate_small_vessel(p_L: float, p_B: float, p_d: float, cb: float, p_mass: float,
		trim := 0.0) -> ShipManeuvering:
	var s := ShipManeuvering.new()
	s.L = p_L
	s.B = p_B
	s.d = p_d
	s.mass = p_mass
	s.cb = cb
	var m_nd := p_mass / (0.5 * RHO * p_L * p_L * p_d)
	var lb := clampf(p_L / p_B, 2.6, 5.2)
	var db := clampf(p_d / p_B, 0.37, 0.46)
	var cbc := clampf(cb, 0.57, 0.66)
	var cblb := cbc / lb
	var tau := clampf(trim / p_d, 0.0, 1.1)
	var k := 2.0 * p_d / p_L

	# 付加質量: 前後は質量の5% 程度 (元良)、横と回頭は Clarke の式
	s.mx_nd = 0.05 * m_nd
	var tl := p_d / p_L
	var bl := p_B / p_L
	var bt := p_B / p_d
	# Clarke: m_y/(½ρL³) = π(T/L)²[1 + 0.16 Cb B/T - 5.1 (B/L)²]
	var my3 := PI * tl * tl * maxf(1.0 + 0.16 * cb * bt - 5.1 * bl * bl, 0.3)
	s.my_nd = my3 * p_L / p_d  # ½ρL³ 基準 → ½ρL²d 基準
	# Clarke: J_z/(½ρL⁵) = π(T/L)²[1/12 + 0.017 Cb B/T - 0.33 B/L]
	var jz5 := PI * tl * tl * maxf(1.0 / 12.0 + 0.017 * cb * bt - 0.33 * bl, 0.004)
	s.jz_nd = jz5 * p_L / p_d

	# 線形微係数 (Kijima, β 形式) とトリム補正 (式 10, 11)
	var Yb := (0.5 * PI * k + 1.4 * cblb) * (1.0 + 0.6 * tau * tau)
	var Yr_mx := 0.5 * cblb * (0.4 + 1.8 * tau) if tau > 0.0 else 0.5 * cblb
	var Nb := k * (1.0 - 0.9 * tau)
	var Nr := -0.54 * k + k * k
	# 非線形微係数 (式 12〜14)
	var Xbb := -0.35 + 0.8 * db
	var Xbr_my := -(-0.46 + 2.5 * db) * m_nd  # β r' の項 (X'βr - m'y)。符号は表2の実測に合わせて負
	var Xrr := 0.03 - 0.09 * tau
	var Xbbbb := 2.7 - 6.0 * db
	var Ybbb := 1.2
	var Ybbr := -0.5 + 1.4 * tau
	var Ybrr := 0.34 + 0.26 * tau
	var Yrrr := -0.04 + 0.055 * tau
	var Nbbb := 0.3
	var Nbbr := -0.33 - 0.3 * tau
	var Nbrr := 0.01 + 0.02 * tau
	var Nrrr := -0.02 * tau

	# β 形式 (β ≈ -v', 付加質量込み) → Yasukawa 形式へ変換
	s.X_vv = Xbb
	s.X_vr = -Xbr_my - s.my_nd
	s.X_rr = Xrr
	s.X_vvvv = Xbbbb
	s.Y_v = -Yb
	s.Y_r = Yr_mx + s.mx_nd
	s.Y_vvv = -Ybbb
	s.Y_vvr = Ybbr
	s.Y_vrr = -Ybrr
	s.Y_rrr = Yrrr
	s.N_v = -Nb
	s.N_r = Nr
	s.N_vvv = -Nbbb
	s.N_vvr = Nbbr
	s.N_vrr = -Nbrr
	s.N_rrr = Nrrr

	# 船体・プロペラ・舵の干渉係数 (式 15, 16)
	s.t_R = 1.0 - (0.9 - 0.3 * cblb)
	s.a_H = 2.0 * cblb * cblb
	s.x_H_nd = -0.45
	s.l_R_nd = -(1.2 - 1.7 * cblb)
	var g := 0.21 + 1.6 * cblb
	s.gamma_R_minus = g
	s.gamma_R_plus = g
	s.epsilon = 0.7 + 1.9 * cblb
	s.kappa = (0.55 - 0.8 * cblb) / s.epsilon
	return s


## KVLCC2 模型 (L = 7 m, 縮尺 1/45.7) の係数。Yasukawa & Yoshimura (2015) の表。
## 模型試験 (自由航走) の 35° 旋回: 縦距 3.11 L, 旋回径 3.08 L
## (Kim et al. 2021, Int. J. Naval Archit. Ocean Eng. 13, 466-477, 表8 EFD)。
static func kvlcc2_model() -> ShipManeuvering:
	var s := ShipManeuvering.new()
	s.L = 7.0
	s.B = 1.27
	s.d = 0.46
	s.mass = 3.27 * RHO
	s.cb = 0.810
	s.x_G = 0.25
	s.I_zG = s.mass * pow(0.25 * s.L, 2.0)
	s.mx_nd = 0.022
	s.my_nd = 0.223
	s.jz_nd = 0.011
	s.R0 = 0.022
	s.X_vv = -0.040
	s.X_vr = 0.002
	s.X_rr = 0.011
	s.X_vvvv = 0.771
	s.Y_v = -0.315
	s.Y_r = 0.083
	s.Y_vvv = -1.607
	s.Y_vvr = 0.379
	s.Y_vrr = -0.391
	s.Y_rrr = 0.008
	s.N_v = -0.137
	s.N_r = -0.049
	s.N_vvv = -0.030
	s.N_vvr = -0.294
	s.N_vrr = 0.055
	s.N_rrr = -0.013
	s.D_p = 0.216
	s.t_P = 0.220
	s.w_P0 = 0.40
	s.x_P = -0.650
	s.k0 = 0.2931
	s.k1 = -0.2753
	s.k2 = -0.1385
	s.A_R = 0.0539
	s.H_R = 0.345
	s.f_alpha_given = 2.747
	s.t_R = 0.387
	s.a_H = 0.312
	s.x_H_nd = -0.464
	s.x_R_nd = -0.5
	s.epsilon = 1.09
	s.kappa = 0.50
	s.gamma_R_minus = 0.395
	s.gamma_R_plus = 0.640
	s.l_R_nd = -0.710
	return s
