class_name TrafficDamage
extends RefCounted
## ほかの船の損傷と浸水。自船 (ShipFlooding) と同じ破孔の式を、箱の形の船・8 区画で計算する軽いもの。
## 船は波に乗せて置いているだけなので、沈下・トリム・横傾斜を静水の釣り合いから出して見た目に足す。

const N := 8

var water := PackedFloat32Array()   ## 区画ごとの水 [m³] (0 = 船首)
var holes: Array[Dictionary] = []   ## {i, z, y (喫水線から), area, r}
var sinkage := 0.0                  ## 沈んだ深さ [m]
var trim := 0.0                     ## 縦の傾き [rad] (正 = 船首上がり)
var heel := 0.0                     ## 横の傾き [rad] (正 = 左へ)
var sinking := false                ## 浮いていられなくなった
var gone := false                   ## 見えない深さまで沈んだ

var _s: TrafficShip
var _side := 0.0                    ## 穴の側へ寄った水 (−1 = 左舷 〜 1 = 右舷)
var _speed := 0.0


func _init(s: TrafficShip) -> void:
	_s = s
	water.resize(N)
	water.fill(0.0)


func water_total() -> float:
	var t := 0.0
	for w in water:
		t += w
	return t


## p: 船の座標 (y = 0 が喫水線、前 = -Z)
func breach(p: Vector3, area: float, half: Vector2) -> void:
	var dz := _s.length / N
	var i0 := clampi(floori((p.z - half.x) / dz + 0.5 * N), 0, N - 1)
	var i1 := clampi(floori((p.z + half.x) / dz + 0.5 * N), 0, N - 1)
	for i in range(i0, i1 + 1):
		_add_hole(i, (i + 0.5 - 0.5 * N) * dz, maxf(p.y, -_s.draft), area / (i1 - i0 + 1), maxf(half.y, 0.05))
	if p.y < _s.freeboard:
		_side = clampf(_side + 0.5 * p.x / (0.5 * _s.beam), -1.0, 1.0)


## 同じ区画のほぼ同じ高さ (30 cm 以内) の穴は 1 つにまとめる。機銃を浴び続けても計算が増えない
func _add_hole(i: int, z: float, y: float, area: float, r: float) -> void:
	for h in holes:
		if h.i == i and absf(float(h.y) - y) < 0.3 and maxf(h.r, r) < 2.0 * minf(h.r, r):
			var a: float = h.area + area
			h.y = (float(h.y) * float(h.area) + y * area) / a
			h.r = (float(h.r) * float(h.area) + r * area) / a
			h.area = a
			return
	holes.append({"i": i, "z": z, "y": y, "area": area, "r": r})


func step(dt: float) -> void:
	var L := _s.length
	var B := _s.beam
	var T := _s.draft
	var F := _s.freeboard
	var dz := L / N
	var plan := 0.85 * dz * B
	var cap := plan * (T + F)
	for h in holes:
		# 穴の深さ = 喫水線からの深さ + その場所の沈み
		var eta: float = sinkage + trim * float(h.z)
		var inside: float = -T + water[h.i] / plan
		var q := ShipFlooding.orifice(eta, inside, h.y, h.r, h.area) * dt
		water[h.i] = clampf(water[h.i] + clampf(q, -water[h.i], 0.5 * plan * maxf(eta - inside, 0.0)), 0.0, cap)
	var total := 0.0
	var moment := 0.0
	for i in N:
		var z := (i + 0.5 - 0.5 * N) * dz
		# 甲板が水につかった区画はハッチから浸水し、隣の区画の水は隔壁の上を越えてくる
		var over := sinkage + trim * z - F
		if over > 0.0:
			water[i] = minf(water[i] + ShipFlooding.CD * 0.004 * dz * B * sqrt(19.6 * over) * dt, cap)
		if i > 0:
			var a := water[i - 1] / plan - T
			var b := water[i] / plan - T
			var top := 0.6 * T
			if maxf(a, b) > minf(top, F):
				var q := clampf(ShipFlooding.orifice(a, b, minf(top, F), 0.5, 0.04 * B) * dt, -0.25 * absf(a - b) * plan, 0.25 * absf(a - b) * plan)
				water[i - 1] -= q
				water[i] += q
		total += water[i]
		moment += water[i] * z
	var disp := _s.mass / 1025.0
	var k := 1.0 - exp(-dt / 6.0)
	if not sinking and total > 0.85 * L * B * F:
		sinking = true
	# 水線面 0.85 LB の箱: 沈下 = 水 / 水線面積、トリム = 水のモーメント / 水線面の縦の 2 次モーメント
	var want_t := clampf(moment / (0.055 * L * L * L * B), -0.6, 0.6)
	var want_h := -clampf(_side * 0.1 * total / (disp * 0.06), -0.5, 0.5)
	heel += (want_h - heel) * k
	if sinking:
		# 沈み始めたら、低い方の端から傾きを増しながら落ちていく
		_speed = move_toward(_speed, 3.0, 0.04 * dt)
		sinkage += _speed * dt
		var dir := signf(want_t) if absf(want_t) > 0.002 else 1.0
		trim = move_toward(trim, dir * 0.7, 0.008 * dt)
		if sinkage > 0.8 * L + 30.0:
			gone = true
	else:
		sinkage += (total / (0.85 * L * B) - sinkage) * k
		trim += (want_t - trim) * k
