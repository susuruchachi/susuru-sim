class_name SeaIce
extends RefCounted
## 海の氷がどこに、いつ、どれだけあるか。場所と日付で問い合わせる (航路選びもこれを使う)。
## - 覆う割合 (密接度): NOAA OISST の 1991-2020 年の月ごとの平年値 (0.5° 格子)。月の間は直線でつなぐ
## - 厚さ: 平年値の格子が無いので、緯度 (冬の寒さ)・季節・夏にも残る氷の割合から見積もる
## - 氷山: 生まれる氷河と流れ道 (イルリサット、バフィン湾、ラブラドル海流、南極のまわりなど) ごとの、海域と季節の目安

const DATA := preload("res://assets/ice/sea_ice.json")

## 船の氷への強さ (「乗り物」画面で選ぶ。乗り物の記録に保存)
const CLASSES := {"none": "なし (ふつうの船)", "ia": "耐氷船 (IA)", "pc3": "砕氷船 (PC3)"}
static var own_class := "none"
## 氷を出すか (「天候・海」画面)
const MODES: Array[String] = ["実際の季節と海域", "切", "どこでも: まばら", "どこでも: 密"]
static var mode := 0

const MONTH_MID: Array[float] = [15.5, 45.0, 74.5, 105.0, 135.5, 166.0, 196.5, 227.5, 258.0, 288.5, 319.0, 349.5]
## その冬に凍った氷の育ち具合 (一番厚い時を 1)
const GROW_N: Array[float] = [0.65, 0.8, 0.95, 1.0, 1.0, 0.85, 0.6, 0.45, 0.35, 0.2, 0.35, 0.5]
const GROW_S: Array[float] = [0.45, 0.35, 0.25, 0.35, 0.5, 0.65, 0.8, 0.9, 1.0, 1.0, 0.85, 0.6]

## 氷山の多い所: [緯度, 経度, 緯度の広がり, 経度の広がり, 1000 km² あたりの数, 出る月の始め, 終わり]
const BERGS := [
	[69.2, -51.5, 0.6, 1.5, 40.0, 1, 12], [71.0, -53.5, 0.8, 2.5, 15.0, 1, 12], [75.5, -61.0, 1.2, 5.0, 12.0, 1, 12],
	[72.0, -70.0, 2.5, 4.0, 4.0, 1, 12], [68.0, -62.0, 2.5, 3.0, 3.0, 1, 12], [72.0, -63.0, 5.0, 9.0, 2.0, 1, 12],
	[63.0, -61.0, 3.0, 3.0, 2.0, 1, 12], [58.0, -60.0, 3.0, 2.5, 2.0, 12, 8], [54.0, -54.5, 2.5, 2.5, 2.0, 1, 7],
	[50.5, -52.5, 2.0, 2.5, 1.5, 2, 7], [46.5, -48.5, 2.5, 2.2, 0.8, 3, 7], [42.5, -49.8, 1.2, 1.5, 0.3, 4, 6],
	[59.8, -43.5, 1.2, 3.0, 3.0, 1, 12], [61.5, -49.5, 1.5, 1.5, 2.0, 1, 12], [65.0, -38.5, 2.5, 2.0, 5.0, 1, 12],
	[70.0, -21.0, 2.5, 3.0, 5.0, 1, 12], [76.0, -17.0, 3.0, 4.0, 2.0, 1, 12],
	[78.5, 25.0, 1.5, 6.0, 0.6, 1, 12], [80.5, 57.0, 1.0, 10.0, 1.5, 1, 12], [76.5, 66.0, 1.0, 4.0, 0.6, 1, 12], [79.5, 100.0, 1.0, 6.0, 1.0, 1, 12],
	[-54.5, -36.0, 2.0, 5.0, 2.0, 1, 12], [-64.0, -58.0, 2.0, 6.0, 8.0, 1, 12], [-68.0, 75.0, 1.5, 6.0, 8.0, 1, 12],
]

## POLARIS (IMO MSC.1/Circ.1519) の危険指数の値: 氷の厚さの上限 [m] と、船の強さごとの値。厚いほど危ない
const POLARIS_H: Array[float] = [0.1, 0.15, 0.3, 0.5, 0.7, 1.0, 1.2, 2.0, 2.5, 3.0]
const POLARIS := {
	"none": [1, 0, -1, -2, -3, -4, -5, -6, -7, -8, -8],
	"ia": [2, 2, 2, 1, 0, -1, -2, -3, -4, -5, -5],
	"pc3": [3, 3, 3, 2, 2, 2, 2, 2, 1, 0, -1],
}

static var _bands := []   # [南の端の緯度, 行の数, 12 か月 × 行 × 720 のバイト列]


static func _load() -> void:
	if not _bands.is_empty():
		return
	for k in ["north", "south"]:
		var d: Dictionary = DATA.data[k]
		var rows := int(d["rows"])
		_bands.append([float(d["lat0"]), rows, Marshalls.base64_to_raw(d["z"]).decompress(12 * rows * 720, FileAccess.COMPRESSION_DEFLATE)])


## 緯度・経度・1 月 1 日を 1 とした日 → (氷が海面を覆う割合 0〜1, 氷の厚さ [m], 氷山の数 [1000 km² あたり])
static func at(lat: float, lon: float, day: float) -> Vector3:
	var m := _month(day)
	var c := _cover(lat, lon, m)
	return Vector3(c, thickness(lat, lon, day, c), bergs(lat, lon, day))


## 今の月の番号 (0〜11、小数 = 次の月との間)
static func _month(day: float) -> float:
	var d := fposmod(day - MONTH_MID[0], 365.0) + MONTH_MID[0]
	for i in 11:
		if d < MONTH_MID[i + 1]:
			return i + (d - MONTH_MID[i]) / (MONTH_MID[i + 1] - MONTH_MID[i])
	return 11.0 + (d - MONTH_MID[11]) / (365.0 + MONTH_MID[0] - MONTH_MID[11])


static func _mix(a: Array[float], m: float) -> float:
	return lerpf(a[int(m)], a[(int(m) + 1) % 12], m - int(m))


static func cover(lat: float, lon: float, day: float) -> float:
	return _cover(lat, lon, _month(day))


static func _cover(lat: float, lon: float, m: float) -> float:
	if lat > -48.0 and lat < 40.0:
		return 0.0
	# イギリス・アイルランド・オランダのまわりは凍らない (衛星の値は陸のにじみで、テムズ川などに流氷が出ていた)
	if lat > 48.0 and lat < 59.5 and absf(wrapf(lon, -180.0, 180.0) + 3.0) < 8.0:
		return 0.0
	_load()
	var b: Array = _bands[0 if lat > 0.0 else 1]
	var i := int(m)
	return clampf(lerpf(_grid(b, i, lat, lon), _grid(b, (i + 1) % 12, lat, lon), m - i), 0.0, 1.0)


static func _grid(b: Array, month: int, lat: float, lon: float) -> float:
	var rows: int = b[1]
	var y := clampf((lat - b[0]) * 2.0 - 0.5, 0.0, rows - 1.001)
	var x := fposmod(lon, 360.0) * 2.0 - 0.5
	var j := int(y)
	var i := floori(x)
	var fx := x - i
	var fy := y - j
	var d: PackedByteArray = b[2]
	var o := (month * rows + j) * 720
	var i0 := posmod(i, 720)
	var i1 := posmod(i + 1, 720)
	return lerpf(lerpf(d[o + i0], d[o + i1], fx), lerpf(d[o + 720 + i0], d[o + 720 + i1], fx), fy) / 20.0


## 氷の厚さの見積もり [m]。その冬の氷 (低緯度の海で 0.4 m、北極の奥で 1.9 m まで) + 夏を越した氷
static func thickness(lat: float, lon: float, day: float, c := -1.0) -> float:
	var m := _month(day)
	if c < 0.0:
		c = _cover(lat, lon, m)
	if c < 0.01:
		return 0.0
	var h: float
	if lat > 0.0:
		h = lerpf(0.4, 1.9, smoothstep(45.0, 78.0, lat)) * _mix(GROW_N, m) + 1.0 * _cover(lat, lon, 8.0)
	else:
		h = 0.8 * _mix(GROW_S, m) + 1.0 * _cover(lat, lon, 1.0)
	# 氷の縁では薄い
	return maxf(h * (0.5 + 0.5 * c), 0.1)


## 氷山の数 [1000 km² あたり] (長さ 15 m より大きいもの)
static func bergs(lat: float, lon: float, day: float) -> float:
	var n := 0.0
	if lat < -48.0:
		# 南極: 岸のまわりに多く、大西洋の側では南緯 50° あたりまで流れてくる
		var limit := -58.0 + 8.0 * exp(-pow(wrapf(lon + 15.0, -180.0, 180.0) / 45.0, 2.0)) + 3.0 * exp(-pow(wrapf(lon - 80.0, -180.0, 180.0) / 50.0, 2.0))
		n = 6.0 * smoothstep(limit, -67.0, lat)
	elif lat < 40.0:
		return 0.0
	for b in BERGS:
		var y: float = (lat - b[0]) / b[2]
		var x: float = wrapf(lon - b[1], -180.0, 180.0) / b[3]
		var q := x * x + y * y
		if q < 6.0:
			n += b[4] * exp(-q) * _season(day, b[5], b[6])
	return n if n > 0.01 else 0.0


## 出る月の間は 1、外は 0 (前後半月ほどでなめらかに)
static func _season(day: float, from: int, to: int) -> float:
	if to - from == 11:
		return 1.0
	var a := MONTH_MID[from - 1]
	var half := 0.5 * fposmod(MONTH_MID[to - 1] - a, 365.0)
	var d := absf(fposmod(day - a - half + 182.5, 365.0) - 182.5)
	return 1.0 - smoothstep(half - 5.0, half + 25.0, d)


## POLARIS の危険指数。0 以上 = ふつうに航行してよい、-10 まで = 砕氷船だけ速力を落として、それより下 = 入ってはいけない
static func rio(cover_: float, thick: float, cls := own_class) -> float:
	var t: Array = POLARIS.get(cls, POLARIS["none"])
	var i := 0
	while i < POLARIS_H.size() and thick > POLARIS_H[i]:
		i += 1
	return 10.0 * ((1.0 - cover_) * 3.0 + cover_ * t[i])
