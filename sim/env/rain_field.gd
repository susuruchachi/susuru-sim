class_name RainField
extends RefCounted
## 雨雲の分布。船のまわり 200 km に雨の塊 (セル) を置き、上空の風で流し、生まれて弱まるまでを進める。
## 気象レーダー・海図の雨雲・自分の所の雨 (Weather) は全部これを見るので、画面に映った雨雲に入ると本当に降る。
## 高さ (雨雲の頂) もあるので、飛行機の高さからの探知にもそのまま使える。
## 使う側が呼ぶのは rate_at / sample_line / minutes_to_rain / motion だけ。実際の (過去の) 天気のデータを
## 使うときは、このクラスを継承してそこを差し替える。

const RADIUS := 200000.0
## 天気の種類ごと (Weather.PRESETS の順): 一面の弱い雨 [mm/h],
## 積乱雲の数, その強さの下限・上限 [mm/h], 広い雨域の数, その強さの下限・上限 [mm/h]
const KINDS := [
	[0.0, 0, 0.0, 0.0, 0, 0.0, 0.0],
	[0.0, 10, 3.0, 20.0, 0, 0.0, 0.0],
	[0.0, 30, 2.0, 15.0, 3, 1.0, 4.0],
	[1.2, 30, 10.0, 40.0, 22, 4.0, 14.0],
	[0.0, 0, 0.0, 0.0, 0, 0.0, 0.0],
	[3.0, 70, 30.0, 100.0, 18, 10.0, 25.0],
	[0.0, 90, 10.0, 80.0, 0, 0.0, 0.0],
	[0.8, 70, 40.0, 110.0, 8, 6.0, 15.0],
]
## 雷雨。発達した積乱雲がいつも近くに 1 つはあるようにする
const THUNDERSTORM := 7
## セルを計算する範囲 (半径の何倍まで)。exp(-2.6²) ≈ 0.1%
const EXTENT := 2.6

class Cell:
	var pos := Vector2.ZERO
	var axis := Vector2.RIGHT
	var ra := 1.0          # 長い方の半径 [m]
	var rb := 1.0
	var peak := 0.0        # 最盛期の強さ [mm/h]
	var top := 8000.0      # 雲の頂 [m]
	var age := 0.0
	var life := 3600.0
	var wide := false
	var w := 0.0           # 天気が変わったときの、なじませ (0〜1)
	var leaving := false
	var now := 0.0         # 今の強さ [mm/h]

var cells: Array[Cell] = []
## 雨雲の動く速さ [m/s] (x = 東, y = 南)
var motion := Vector2.ZERO

var _kind := 0
var _base := 0.0
var _center := Vector2.INF
var _drift := Vector2.ZERO
var _scale := 1.0
var _tick := 0.0
var _noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()


func _init(sd := 0) -> void:
	if sd == 0:
		_rng.randomize()
	else:
		_rng.seed = sd
	_noise.seed = _rng.randi() & 0xffff
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 1.0 / 9000.0
	_noise.fractal_octaves = 3


## 天気の種類を変える。here = 自分の真上から降らせる (天気を手で選んだとき)
func set_kind(kind: int, here := false) -> void:
	if kind != _kind:
		_kind = kind
		_balance(0.0)
	if here and _center.is_finite():
		_place_here()
		if kind == THUNDERSTORM:
			_keep_storm(5000.0, 0.7)


func update(delta: float, center: Vector2, wind: Vector3) -> void:
	_tick += delta
	if _center.is_finite() and _center.distance_to(center) < 50000.0 and _tick < 0.5:
		return
	var dt := _tick
	_tick = 0.0
	# 上空の風は地上より速い。無風でも雨雲はゆっくり東へ流れる
	var want := Vector2(wind.x, wind.z) * 1.4 + Vector2(4.0, 0.0)
	if not _center.is_finite() or _center.distance_to(center) >= 50000.0:
		# 始めたとき・遠くの場所へ移ったとき: 全部置き直す
		_center = center
		motion = want
		_base = KINDS[_kind][0]
		cells.clear()
		_balance(1.0)
		_place_here(1.0)
		if _kind == THUNDERSTORM:
			_keep_storm(5000.0, 1.0)
		return
	_center = center
	motion = motion.lerp(want, 1.0 - exp(-dt / 120.0))
	_drift += motion * dt
	var k := 1.0 - exp(-dt / 60.0)
	_base = lerpf(_base, KINDS[_kind][0], k)
	var keep: Array[Cell] = []
	for c in cells:
		c.pos += motion * dt
		c.age += dt
		c.w = lerpf(c.w, 0.0 if c.leaving else 1.0, k)
		_strength(c)
		if c.age < c.life and c.pos.distance_to(center) < RADIUS * 1.15 and not (c.leaving and c.w < 0.01):
			keep.append(c)
	cells = keep
	_balance(0.0)
	if _kind == THUNDERSTORM:
		_keep_storm(11000.0, 0.2)


## 生まれて強まり、弱まって消える
static func _strength(c: Cell) -> void:
	c.now = c.peak * c.w * sqrt(maxf(sin(PI * clampf(c.age / c.life, 0.0, 1.0)), 0.0))


## 数を天気の種類に合わせる。w = 新しいセルのなじみ具合 (1 = もう降っている)
func _balance(w: float) -> void:
	var K: Array = KINDS[_kind]
	for wide in [false, true]:
		var want: int = K[4] if wide else K[1]
		var lo: float = K[5] if wide else K[2]
		var hi: float = K[6] if wide else K[3]
		var have := 0
		for c in cells:
			if c.wide != wide or c.leaving:
				continue
			have += 1
			if have > want or c.peak > hi * 1.01 or c.peak < lo * 0.99:
				c.leaving = true
				have -= 1
		for i in want - have:
			var a := _rng.randf() * TAU
			var c := _spawn(_center + Vector2(cos(a), sin(a)) * RADIUS * sqrt(_rng.randf()), wide, lo, hi)
			c.w = w
			c.age = c.life * _rng.randf_range(0.0, 0.8) if w > 0.0 else c.life * 0.05
			_strength(c)


func _spawn(p: Vector2, wide: bool, lo: float, hi: float) -> Cell:
	var c := Cell.new()
	c.wide = wide
	c.pos = p
	c.axis = Vector2.from_angle(_rng.randf() * TAU)
	# 強いセルほど少ない
	c.peak = lerpf(lo, hi, pow(_rng.randf(), 2.0))
	c.ra = _rng.randf_range(15000.0, 45000.0) if wide else _rng.randf_range(2000.0, 8000.0)
	c.rb = c.ra * _rng.randf_range(0.45, 0.9)
	# 乱層雲は 6〜8 km、積乱雲は強いほど高い (最大 15 km ほど)
	c.top = _rng.randf_range(5500.0, 8000.0) if wide else 5000.0 + 1000.0 * sqrt(c.peak)
	c.life = _rng.randf_range(7200.0, 14400.0) if wide else _rng.randf_range(1800.0, 5400.0)
	cells.append(c)
	return c


## 雨の天気なら、自分の所に雨域を 1 つ置く
func _place_here(w := 0.0) -> void:
	var K: Array = KINDS[_kind]
	if K[4] == 0 or K[0] <= 0.0:
		return
	for c in cells:
		if c.wide and not c.leaving:
			c.pos = _center
			c.peak = lerpf(K[5], K[6], 0.6)
			c.age = c.life * 0.3
			c.w = maxf(c.w, w)
			_strength(c)
			return


## 14 km 以内に盛んな積乱雲がなければ、いちばん遠いセルを風上 d [m] へ移して発達させる
func _keep_storm(d: float, w: float) -> void:
	var far: Cell = null
	for c in cells:
		if c.wide or c.leaving:
			continue
		var r := c.pos.distance_to(_center)
		if r < 14000.0 and c.age < c.life * 0.85 and c.peak > 55.0:
			return
		if far == null or r > far.pos.distance_to(_center):
			far = c
	if far == null:
		return
	far.pos = _center - motion.normalized().rotated(_rng.randf_range(-0.5, 0.5)) * d
	far.peak = _rng.randf_range(70.0, 100.0)
	far.top = 5000.0 + 1000.0 * sqrt(far.peak)
	far.life = _rng.randf_range(2700.0, 5400.0)
	far.age = far.life * 0.2
	far.w = w
	_strength(far)


## p のまわり r [m] の、雷の起きそうな発達した雲: [位置, 半径 [m], 雨の強さ [mm/h]] の並び
func storms(p: Vector2, r: float) -> Array:
	var out := []
	for c in cells:
		if not c.wide and c.now > 20.0 and c.pos.distance_to(p) < r:
			out.append([c.pos, c.rb, c.now])
	return out


## 雨の濃淡のむら (雲といっしょに流れる)
func _mottle(p: Vector2) -> float:
	var q := (p - _drift) / _scale
	return clampf(1.0 + 1.5 * _noise.get_noise_2d(q.x, q.y), 0.15, 1.9)


## 高さ h での残り (頂に近いほど弱く、頂より上は 0)
static func _by_height(h: float, top: float) -> float:
	return clampf((top - h) / (top * 0.4), 0.0, 1.0)


## 世界の点 (x, z)、高さ h [m] の雨の強さ [mm/h]
func rate_at(p: Vector2, h := 0.0) -> float:
	var s := _base * _by_height(h, 6000.0)
	for c in cells:
		var d := p - c.pos
		var e := c.ra * EXTENT
		if absf(d.x) > e or absf(d.y) > e or c.now <= 0.0:
			continue
		var u := d.dot(c.axis) / c.ra
		var v := d.cross(c.axis) / c.rb
		s += c.now * exp(-u * u - v * v) * _by_height(h, c.top)
	return s * _mottle(p) if s > 0.0 else 0.0


## o から d (単位ベクトル) の向きに step [m] おきに n 点の雨の強さ [mm/h]。
## 高さは h0 + slope·s + s²·curve (レーダーの電波の通り道)
func sample_line(o: Vector2, d: Vector2, step: float, n: int, h0 := 0.0, slope := 0.0, curve := 0.0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	if _base > 0.0:
		for i in n:
			var s := (i + 0.5) * step
			out[i] = _base * _by_height(maxf(h0 + slope * s + s * s * curve, 0.0), 6000.0)
	for c in cells:
		if c.now <= 0.0:
			continue
		var rel := c.pos - o
		var along := rel.dot(d)
		var off := absf(rel.cross(d))
		var e := c.ra * EXTENT
		if off >= e:
			continue
		var half := sqrt(e * e - off * off)
		var i0 := maxi(int((along - half) / step), 0)
		var i1 := mini(int((along + half) / step), n - 1)
		for i in range(i0, i1 + 1):
			var s := (i + 0.5) * step
			var q := d * s - rel
			var u := q.dot(c.axis) / c.ra
			var v := q.cross(c.axis) / c.rb
			out[i] += c.now * exp(-u * u - v * v) * _by_height(maxf(h0 + slope * s + s * s * curve, 0.0), c.top)
	for i in n:
		if out[i] > 0.05:
			out[i] *= _mottle(o + d * ((i + 0.5) * step))
	return out


## このまま進むと何分後に雨に入るか。0 = もう降っている、-1 = 1 時間以内には降らない
func minutes_to_rain(p: Vector2, vel: Vector2, h := 0.0) -> int:
	for m in range(0, 61, 2):
		if rate_at(p + (vel - motion) * (m * 60.0), h) >= 0.5:
			return m
	return -1


func geo_rebase(sh: Geo.Shift) -> void:
	for c in cells:
		c.pos = sh.v2(c.pos)
	_drift = sh.v2(_drift)
	_scale *= sh.s
	if _center.is_finite():
		_center = sh.v2(_center)


## 雨の強さ [mm/h] → レーダー反射強度 [dBZ] (Marshall–Palmer: Z = 200 R^1.6)
static func dbz(rate: float) -> float:
	return 23.01 + 16.0 * log(maxf(rate, 0.001)) / log(10.0)
