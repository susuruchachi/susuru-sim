class_name HistoryRain
extends RainField
## 過去の天気の記録 (WxFrame) から作る雨雲。
## 記録の格子は数十 km と粗いので、格子の中の濃淡は RainField と同じむらで補い、風で流す。

var a: WxFrame
var b: WxFrame
## a と b の間のどこか (0〜1)
var mix := 0.0

## 世界の x, z → 経度・緯度 (船のまわりだけなので 1 次式で足りる)
var _o := Vector2.ZERO
var _ll := Vector2.ZERO        # 緯度, 経度
var _per := Vector2.ONE        # 1 m あたりの緯度 (z), 経度 (x)


func _init(sd := 0) -> void:
	super(sd)
	# 記録の格子 (28〜78 km) の中を埋める大きさのむら
	_noise.frequency = 1.0 / 24000.0


func set_kind(_kind_i: int, _here := false) -> void:
	pass


func update(delta: float, center: Vector2, wind: Vector3) -> void:
	_center = center
	motion = Vector2(wind.x, wind.z) * 1.4
	_drift += motion * delta
	_fit()


func _fit() -> void:
	_o = _center
	_ll = Geo.to_latlon(Vector3(_o.x, 0.0, _o.y))
	var e := Geo.to_latlon(Vector3(_o.x + 1000.0, 0.0, _o.y + 1000.0))
	_per = Vector2((e.x - _ll.x) / 1000.0, wrapf(e.y - _ll.y, -180.0, 180.0) / 1000.0)


func value(what: int, p: Vector2) -> float:
	if a == null or b == null:
		return 0.0
	var lat := _ll.x + (p.y - _o.y) * _per.x
	var lon := _ll.y + (p.x - _o.x) * _per.y
	return lerpf(a.at(what, lat, lon), b.at(what, lat, lon), mix)


func rate_at(p: Vector2, h := 0.0) -> float:
	# 格子の平均では、ごく弱い雨が広く残る。0.1 mm/h までは降っていないとみなす
	var r := value(WxFrame.RAIN, p) - 0.1
	if r <= 0.0:
		return 0.0
	return r * _by_height(h, 6000.0 + 1500.0 * sqrt(r)) * _mottle(p)


## 格子の中の濃淡: 降らない切れ間と、平均の 3 倍ほどの強い所
func _mottle(p: Vector2) -> float:
	var q := (p - _drift) / _scale
	return clampf(1.0 + 2.6 * _noise.get_noise_2d(q.x, q.y), 0.0, 3.0)


func sample_line(o: Vector2, d: Vector2, step: float, n: int, h0 := 0.0, slope := 0.0, curve := 0.0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var s := (i + 0.5) * step
		out[i] = rate_at(o + d * s, maxf(h0 + slope * s + s * s * curve, 0.0))
	return out


## 記録は 1 時間・数十 km の平均なので、10 mm/h を超える所は雷雲とみなす
func storms(p: Vector2, r: float) -> Array:
	var out := []
	for i in 16:
		var q := p + Vector2.from_angle(TAU * i / 8.0) * minf(r, 24000.0) * (0.25 if i < 8 else 0.8)
		var v := rate_at(q)
		if v > 10.0:
			out.append([q, 5000.0, 12.0 + v])
	return out


func geo_rebase(sh: Geo.Shift) -> void:
	super(sh)
	_fit()
