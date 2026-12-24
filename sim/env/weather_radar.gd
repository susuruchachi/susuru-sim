class_name WeatherRadar
extends RefCounted
## 気象レーダー (X バンド)。空中線が回るのに合わせて、その向きの電波の道に沿った雨の強さを調べ、
## 方位 × 距離の表 (画像) に書き込む。強い雨の向こうは電波が弱って映りにくい (実物と同じ)。
## 船は全周、飛行機は前方だけを往復 (sector_deg) し、空中線を上下に傾けて (tilt_deg) 高さごとの雨雲を見る。

const RAYS := 180
const GATES := 100
## 画像の値 1.0 にあたる反射強度 [dBZ]
const FULL_DBZ := 70.0
const NM := 1852.0
const RANGES_NM: Array[float] = [5.0, 10.0, 20.0, 40.0, 80.0]
const SWEEP_SEC := 4.0
## 電波は空気でわずかに下へ曲がるので、地球の半径を 4/3 倍とみなす
const EARTH_43 := 8495000.0

var field: RainField
var range_idx := 2
## 前方だけを見る角度の片側 [度]。180 = 全周
var sector_deg := 180.0
## 空中線の傾き [度] (上が正)
var tilt_deg := 0.0
var texture: ImageTexture
## 空中線の向き (北 = 0, 時計回り) [rad]
var sweep := 0.0

var _image := Image.create_empty(GATES, RAYS, false, Image.FORMAT_R8)
var _t := 0.0
var _last := -1
var _fill := RAYS      # 距離を変えた直後など、一度に描き足す残りの本数


func _init() -> void:
	texture = ImageTexture.create_from_image(_image)


func range_m() -> float:
	return RANGES_NM[range_idx] * NM


func set_range(i: int) -> void:
	range_idx = clampi(i, 0, RANGES_NM.size() - 1)
	refresh()


func refresh() -> void:
	_image.fill(Color.BLACK)
	_fill = RAYS


## delta 秒だけ回す。pos = 世界の空中線の位置、heading = 機首・船首の向き [rad]
func advance(delta: float, pos: Vector3, heading: float) -> void:
	if field == null:
		return
	var before := _last
	_t += delta
	var full := sector_deg >= 180.0
	if full:
		sweep = fposmod(_t * TAU / SWEEP_SEC, TAU)
	else:
		var half := deg_to_rad(sector_deg)
		sweep = fposmod(heading + half * (pingpong(_t * TAU / SWEEP_SEC, 2.0 * half) / half - 1.0), TAU)
	var row := int(sweep / TAU * RAYS) % RAYS
	if row != _last:
		# 前のフレームから進んだ分の方位を全部埋める
		var n := 1
		var dir := 1
		if _last >= 0:
			n = posmod(row - _last, RAYS)
			if n > RAYS / 2:
				n = RAYS - n
				dir = -1
		for i in mini(n, 30):
			scan_ray(posmod(row - dir * i, RAYS), pos)
		_last = row
	for i in mini(_fill, 20):
		_fill -= 1
		var off := absf(angle_difference(heading, (_fill + 0.5) * TAU / RAYS))
		if full or off <= deg_to_rad(sector_deg):
			scan_ray(_fill, pos)
	if before != _last or _fill > 0:
		texture.update(_image)


## 1 方位ぶんを調べて画像の 1 行に書く
func scan_ray(row: int, pos: Vector3) -> void:
	var a := (row + 0.5) * TAU / RAYS
	var step := range_m() / GATES
	var r := field.sample_line(Vector2(pos.x, pos.z), Vector2(sin(a), -cos(a)), step, GATES,
		maxf(pos.y, 0.0), tan(deg_to_rad(tilt_deg)), 0.5 / EARTH_43)
	var loss := 0.0
	for i in GATES:
		var db := RainField.dbz(r[i]) - loss if r[i] > 0.05 else 0.0
		_image.set_pixel(i, row, Color(clampf(db / FULL_DBZ, 0.0, 1.0), 0, 0))
		# 雨による減衰 (X バンド・往復): 2 × 0.01 R^1.21 [dB/km]
		if r[i] > 0.05:
			loss += 0.02 * pow(r[i], 1.21) * step * 0.001


## 画像に入っている反射強度 [dBZ]
func dbz_at(row: int, gate: int) -> float:
	return _image.get_pixel(gate, row).r * FULL_DBZ
