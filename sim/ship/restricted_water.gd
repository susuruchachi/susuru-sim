class_name RestrictedWater
extends RefCounted
## 浅い水・岸壁の近くで船に働く力 (制限水域の影響)。どれも 1 ステップに数十回の掛け算で済む軽い式。
##
## 1) 操縦の係数 (浅水影響): 水深 h と喫水 T の比で、深い水の微係数に掛ける補正。
##    Ankudinov et al. (1990) の補正行列 (Clarke の線形微係数の比を h/T 1.085〜5 へ広げたもの)。
##    Kim, D.Y. et al. (2017) "A study on the sensitivity analysis of the hydrodynamic derivatives on the
##    maneuverability of KVLCC2 in shallow water", Brodogradnja 68(4) の式 (3)〜(6) の形。
##    付加質量は Li & Wu (1990) の式 (同論文の式 7)。
##    浅くなると横流れ・回頭への船体の抵抗 (Y'v, N'r など) が 2〜4 倍になり、針路は安定するが
##    同じ舵では曲がりにくく、旋回径が大きくなる (舵が効かなくなったように感じる)。
## 2) 直進の抵抗: Lackenby (1963) の速力低下 ΔV/V = 0.1242(A_M/h² - 0.05) + 1 - √tanh(gh/V²)。
##    浅い水での抵抗 R(V) を、深い水で V/(1 - ΔV/V) の速さのときの抵抗とする (Schlichting の考え方)。
## 3) スクワット (船体が沈み込む): ICORELS (PIANC) の式
##    S = 2.4 ∇/L² · Fnh²/√(1 - Fnh²)、Fnh = V/√(gh)。これだけ沈む下向きの力 ρ g A_wp S を加える。
## 4) 岸壁の影響 (bank effect): 岸壁と船体の間で流れが速くなって圧力が下がり、船尾が岸壁へ
##    吸い寄せられ (横力)、船首は岸壁から押し返される (回頭モーメント)。
##    力は ½ρ L T U² に比例し、岸壁との隙間が狭いほど・水深が浅いほど大きい。係数は水槽試験
##    (Vantorre et al. 2003, Lataire et al. 2012) の大きさ (隙間 = 船幅で Y' 0.02〜0.1、作用点は
##    船体中央より 0.2〜0.3 L 後ろ) に合わせた。

const G := 9.81
const RHO := 1025.0

## 浅水の補正の係数 [Y'v, Y'r, N'v, N'r などへ掛ける倍率]。deep (h = INF) ならすべて 1。
## b1_t: B1/T, B1 = Cb·B·(1 + B/L)²
static func shallow_factors(h_over_t: float, b1_t: float, b_t: float, l_t: float, cb: float) -> Dictionary:
	var one := {"gv": 1.0, "gnr": 1.0, "fyv": 1.0, "fyr": 1.0, "fnv": 1.0, "fnr": 1.0,
		"m11": 1.0, "m22": 1.0, "m66": 1.0}
	if not is_finite(h_over_t) or h_over_t >= 6.0:
		return one
	# 式の範囲 h/T > 1.085。浅すぎる所 (ほぼ着底) はその端の値
	var F := maxf(h_over_t, 1.1) - 1.0
	var K0 := 1.0 + 0.0775 / pow(F, 2.0) - 0.011 / pow(F, 3.0) + 0.000068 / pow(F, 5.0)
	var K1 := -0.0643 / F + 0.0724 / pow(F, 2.0) - 0.0113 / pow(F, 3.0) + 0.0000767 / pow(F, 5.0)
	var K2 := 0.0342 / F if b_t <= 4.0 else 0.137 * b_t / F
	var x := b1_t
	var out := {}
	out.gv = K0 + 2.0 / 3.0 * K1 * x + 8.0 / 15.0 * K2 * x * x
	out.gnr = K0 + 8.0 / 15.0 * K1 * x + 40.0 / 105.0 * K2 * x * x
	out.fnv = K0 + K1 * x + K2 * x * x
	out.fyv = 1.5 * out.fnv - 0.5
	out.fyr = K0 + 2.0 / 5.0 * K1 * x + 24.0 / 105.0 * K2 * x * x
	out.fnr = K0 + 0.5 * K1 * x + 1.0 / 3.0 * K2 * x * x
	# 付加質量 (Li & Wu 1990)
	out.m11 = 1.0 + (3.77 + 1.14 * b_t - 0.233 * l_t - 3.43 * cb) / pow(F, 1.30)
	out.m22 = 1.0 + (0.413 + 0.032 * b_t + 0.0129 * b_t * b_t) / pow(F, 0.82)
	out.m66 = 1.0 + (0.413 + 0.0192 * b_t + 0.00554 * b_t * b_t) / pow(F, 0.82)
	# 深い側でわずかに 1 を下回る所・式の外へ出る所は丸める。h/T が 6 で 1 に滑らかにつなぐ
	var blend := smoothstep(4.0, 6.0, h_over_t)
	for k in out:
		var v := clampf(out[k], 1.0, 12.0)
		out[k] = lerpf(v, 1.0, blend)
	return out


## Lackenby (1963) の浅水での速力低下の割合 ΔV/V (0〜0.4)。
## a_m: 中央横断面積 [m²], h: 水深 [m], v: 船の速さ [m/s]
static func lackenby_speed_loss(a_m: float, h: float, v: float) -> float:
	if not is_finite(h) or v < 1.0e-3:
		return 0.0
	var dv := 0.1242 * (a_m / (h * h) - 0.05) + 1.0 - sqrt(tanh(G * h / (v * v)))
	return clampf(dv, 0.0, 0.4)


## スクワット (平均の沈下) [m]。ICORELS: S = 2.4 ∇/L² · Fnh²/√(1-Fnh²)
static func squat(volume: float, L: float, v: float, h: float) -> float:
	if not is_finite(h) or h <= 0.0:
		return 0.0
	var fnh := minf(absf(v) / sqrt(G * h), 0.85)   # 限界速度 (Fnh = 1) の手前で頭打ち
	return 2.4 * volume / (L * L) * fnh * fnh / sqrt(1.0 - fnh * fnh)


## 岸壁の力 [Y, N] (MMG の座標: Y 右舷向きが正、N 右回頭が正、船体中央まわり)。
## side: 岸壁が右舷なら +1, 左舷なら -1。gap: 船側から岸壁までの距離 [m]。
## u: 前進の速さ [m/s]、L, B, T: 寸法、h: 水深 (INF = 深い)、weight: 岸壁と平行な度合いと端の弱まり (0〜1)
static func bank_force(side: float, gap: float, u: float, L: float, B: float, T: float, h: float, weight: float) -> Vector2:
	if weight <= 0.0 or absf(u) < 1.0e-3:
		return Vector2.ZERO
	var g := maxf(gap, 0.25 * B)
	# 離れると弱まり、船長の 2 倍より遠ければ無い
	var fade := 1.0 - smoothstep(0.5 * L, 2.0 * L, g)
	if fade <= 0.0:
		return Vector2.ZERO
	# 浅いほど船底の下を回り込めない水が船側を流れるので強くなる (h/T 1.1 で 4 倍、1.5 で 1.6 倍)
	var zeta := 1.0
	if is_finite(h):
		zeta = minf(1.0 + 0.3 * T / maxf(h - T, 0.075 * T), 4.0)
	var y_nd := 0.03 * zeta * B / g
	var q := 0.5 * RHO * L * T * u * u
	var Y := side * q * y_nd * fade * weight
	# 吸い寄せは船尾寄り (前進中は船体中央より 0.25 L 後ろ) に働く → 船首は岸壁から離れる向きに回る。
	# 後進では前後が入れ替わる。
	var N := -signf(u) * 0.25 * L * Y
	return Vector2(Y, N)
