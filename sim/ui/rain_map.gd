class_name RainMap
extends RefCounted
## 海図に重ねる雨雲の絵。船のまわり 240 km 四方を 1 マス 1.2 km で塗る。
## 1 フレームに数行ずつ作り、できあがったら差し替える (古い PC でも引っかからない)。

const N := 200
const HALF := 120000.0
const REFRESH := 15.0
const ROWS := 4
## 雨の強さの下限 [mm/h] と色 (弱い順)
const STEPS := [[0.3, Color(0.55, 0.8, 1.0, 0.5)], [2.0, Color(0.2, 0.5, 1.0, 0.6)], [5.0, Color(0.1, 0.25, 0.95, 0.65)],
	[10.0, Color(0.98, 0.9, 0.15, 0.7)], [20.0, Color(1.0, 0.6, 0.1, 0.75)], [30.0, Color(1.0, 0.2, 0.1, 0.8)], [50.0, Color(0.75, 0.1, 0.7, 0.85)]]

var field: RainField
var texture: ImageTexture
## 絵の真ん中 (世界の x, z)
var center := Vector2.ZERO

var _image: Image
var _row := -1
var _next := Vector2.ZERO
var _wait := 0.0


static func colour(rate: float) -> Color:
	var out := Color(0.55, 0.8, 1.0, 0.0)
	for s in STEPS:
		if rate >= s[0]:
			out = s[1]
	return out


## 少し作り進める。新しい絵ができたら true
func advance(delta: float, at: Vector2) -> bool:
	_wait -= delta
	if _row < 0:
		if _wait > 0.0 and at.distance_to(center) < HALF * 0.3:
			return false
		_row = 0
		_next = at
		_image = Image.create_empty(N, N, false, Image.FORMAT_RGBA8)
	var step := 2.0 * HALF / N
	for i in ROWS:
		var r := field.sample_line(_next + Vector2(-HALF, -HALF + (_row + 0.5) * step), Vector2.RIGHT, step, N)
		for x in N:
			_image.set_pixel(x, _row, colour(r[x]))
		_row += 1
	if _row < N:
		return false
	_row = -1
	_wait = REFRESH
	center = _next
	texture = ImageTexture.create_from_image(_image)
	return true


## 今の絵を捨てて作り直す
func restart() -> void:
	_row = -1
	_wait = 0.0
	texture = null


func geo_rebase(sh: Geo.Shift) -> void:
	center = sh.v2(center)
	_next = sh.v2(_next)
