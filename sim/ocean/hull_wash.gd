class_name HullWash
extends RefCounted
## 荒れた海で、船首が左右へ押し出す砕け波 (両舷の幅の広い白い引き波)。
##
## 船首が波へ突っ込む・波の山が船首に当たるたびに、水の塊が外へ押し出され、白く砕けながら広がる。
## 塊は水と一緒にその場に残り、船だけが先へ進むので、船から見ると「船首から斜め後ろへ開いていく白い帯」になり、
## 縦揺れのたびに帯の幅と濃さが脈打つ。
##
## ここでは左舷・右舷の塊の高さ H [m] を、船首が通った時刻の順に覚えておくだけ。
## 形は時刻と H から決まる (ocean.gdshader の wash_shape と同じ式):
##   砕け波が外へ走る速さ √(g H) (浅い段波の速さ)、時定数 tau で弱まる → 届く距離 0.9 √(gH) tau (1 - e^(-t/tau))

const GRAVITY := 9.81

var samples := PackedVector2Array()   ## [0] = 今の値、[1..] = dt ごとに残した値 (新しい順)。x = 左舷, y = 右舷 [m]
var dt := 1.0        ## 残す間隔 [s]
var tau := 8.0       ## 外へ走る勢いの時定数 [s]
var draft := 1.0
var bow := 6.0       ## 船の中心から船首の喫水線までの距離 [m]
var last := -1.0e9   ## 最後に値を入れた時刻
var _t1 := -1.0e9    ## samples[1] の時刻


func setup(length: float, draft_m: float, bow_m: float, n: int) -> void:
	draft = maxf(draft_m, 0.1)
	bow = bow_m
	tau = 1.6 * sqrt(maxf(length, 1.0) / GRAVITY)
	dt = clampf(sqrt(length / 240.0), 0.35, 1.0) * sqrt(48.0 / n)
	samples.resize(n)
	clear()


func clear() -> void:
	samples.fill(Vector2.ZERO)
	_t1 = -1.0e9
	last = -1.0e9


## 船首で外へ押し出される塊の高さ [m]。
## hs = その場の有義波高、rise = 船首で水面が静水より上がった高さ、plunge = 船首が水へ突っ込む速さ、speed = 前進の速さ
static func throw_height(hs: float, rise: float, plunge: float, speed: float, length: float, draft_m: float) -> float:
	if speed <= 0.0 or hs <= 0.0:
		return 0.0
	# 外へ押し出す勢いは船首が水を切る速さから。フルード数 0.22 (240 m の客船で 21 kn) で満額
	var fn := clampf(speed / sqrt(GRAVITY * maxf(length, 1.0)) / 0.22, 0.0, 1.3)
	# 静かな海の縦揺れや引き波には足さない (hs が小さいほど効かない)
	var raw := 0.35 * hs + minf(0.7 * maxf(rise, 0.0) + 1.5 * plunge * plunge / (2.0 * GRAVITY), 1.5 * hs)
	raw = maxf(raw * fn * fn - 0.02 * draft_m, 0.0)
	var cap := 0.5 * draft_m
	return cap * tanh(raw / cap)


func push(time: float, port: float, stbd: float) -> void:
	if samples.is_empty():
		return
	if time - last > samples.size() * dt or time < last:
		clear()
	last = time
	if _t1 < -1.0e8:
		_t1 = time
	while time - _t1 >= dt:
		_t1 += dt
		for i in range(samples.size() - 1, 1, -1):
			samples[i] = samples[i - 1]
		samples[1] = samples[0]
	samples[0] = Vector2(port, stbd)


## t 秒前に押し出された塊の高さ (x = 左舷, y = 右舷)
func at(t: float) -> Vector2:
	var a0 := maxf(last - _t1, 0.01)
	if samples.is_empty() or t < 0.0:
		return Vector2.ZERO
	if t < a0:
		return samples[0].lerp(samples[1], t / a0)
	var f := (t - a0) / dt + 1.0
	var i := int(f)
	return samples[i].lerp(samples[i + 1], f - i) if i + 1 < samples.size() else Vector2.ZERO


## 砕け波の先端が、船体の側面から外へ届いている距離 [m]
func reach(h: float, t: float) -> float:
	return 0.9 * sqrt(GRAVITY * maxf(h, 0.0)) * tau * (1.0 - exp(-t / tau))
