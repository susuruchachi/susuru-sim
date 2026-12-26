class_name IceResistance
extends RefCounted
## 氷の中を進む抵抗 [N]。Lindqvist (1989) の平らな氷の式: 船首で押しつぶす・曲げて割る・沈めて船体の下をこする。
## 割れて散らばった氷 (密接度が低い) では、割る分は要らず、押しのけてこする分だけが覆う割合に応じて効く。

const RHO_ICE := 900.0
const D_RHO := 125.0
const G := 9.81
const SIGMA := 5.0e5     # 曲げ強さ [Pa]
const YOUNG := 2.0e9
const MU := 0.1          # 氷と船体の摩擦
## 船首の傾き [rad] (水平からの角度)。砕氷船は寝ていて、氷に乗り上げて割る
const STEM := {"none": 0.96, "ia": 0.7, "pc3": 0.42}


## v: 速さ [m/s]、h: 氷の厚さ [m]、cover: 進む先を氷が覆う割合、alpha: 水線の開き (片側) [rad]
static func total(v: float, h: float, cover: float, l: float, b: float, t: float, alpha: float, cls: String) -> float:
	if h <= 0.01 or cover <= 0.01:
		return 0.0
	var phi: float = STEM.get(cls, STEM["none"])
	var psi := atan(tan(phi) / sin(alpha))
	var cp := cos(psi)
	var rc := 0.5 * SIGMA * h * h * (tan(phi) + MU * cos(phi) / cp) / maxf(1.0 - MU * sin(phi) / cp, 0.2)
	var rb := 27.0 / 64.0 * SIGMA * b * pow(h, 1.5) / sqrt(YOUNG / (12.0 * (1.0 - 0.09) * G * 1025.0)) \
		* (tan(psi) + MU * cos(phi) / (sin(alpha) * cp)) * (1.0 + 1.0 / cp)
	var under := maxf(0.7 * l - t / tan(phi) - b / (4.0 * tan(alpha)), 0.0) + t * cos(phi) * cp * sqrt(1.0 / pow(sin(phi), 2.0) + 1.0 / pow(tan(alpha), 2.0))
	var rs := D_RHO * G * h * b * (t * (b + t) / (b + 2.0 * t) + MU * under)
	v = absf(v)
	return smoothstep(0.6, 0.92, cover) * (rc + rb) * (1.0 + 1.4 * v / sqrt(G * h)) \
		+ cover * smoothstep(0.1, 0.9, cover) * rs * (1.0 + 9.4 * v / sqrt(G * l))
