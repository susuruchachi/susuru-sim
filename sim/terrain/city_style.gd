class_name CityStyle
extends RefCounted
## 地図の箱の建物 (Buildings) を、その地域らしく見せる: 壁の色・屋根の形と色・窓の形。
## 本物の外観のデータがない街でも、国や気候ごとの街並みの雰囲気を出す。地域は緯度経度の大まかな箱で決める。
##   walls = 壁の色 (同じ色を並べると多くなる), roofs = 勾配屋根の色,
##   pitched = 低い四角い建物に勾配屋根を付ける割合, slope = 屋根の勾配 (高さ / 半幅),
##   pitched_h = 勾配屋根にする高さの上限 [m], tall_win = 縦長の窓 (ヨーロッパの街)

const _BRICK := Color(0.45, 0.25, 0.19)
const _BRICK_D := Color(0.36, 0.21, 0.17)
const _BRICK_Y := Color(0.60, 0.49, 0.35)
const _CREAM := Color(0.74, 0.68, 0.55)
const _OCHRE := Color(0.70, 0.54, 0.32)
const _WHITE := Color(0.78, 0.77, 0.74)
const _STONE := Color(0.62, 0.58, 0.50)
const _GREY := Color(0.54, 0.54, 0.53)
const _SAND := Color(0.72, 0.62, 0.47)
const _SLATE := Color(0.20, 0.21, 0.23)
const _SHINGLE := Color(0.26, 0.24, 0.23)
const _TILE := Color(0.50, 0.24, 0.15)
const _TILE_D := Color(0.36, 0.20, 0.15)
const _TILE_O := Color(0.58, 0.32, 0.20)

## 上から順に、最初に入った箱 [西, 南, 東, 北] を使う
static var REGIONS: Array[Dictionary] = [
	{name = "日本", box = [[129.3, 30.0, 146.5, 46.0], [122.5, 24.0, 131.5, 31.5]], style = {
		walls = Buildings.PALETTE, roofs = [_SLATE, _SLATE, _SHINGLE, Color(0.24, 0.27, 0.32), _TILE_D],
		pitched = 0.75, slope = 0.5, pitched_h = 9.0, tall_win = false}},
	{name = "北欧", box = [[4.0, 57.0, 32.0, 72.0], [8.0, 54.8, 16.0, 57.0]], style = {
		walls = [_CREAM, _OCHRE, _WHITE, _STONE, _BRICK, _CREAM, Color(0.50, 0.17, 0.13), Color(0.66, 0.52, 0.42)],
		roofs = [_SLATE, _SHINGLE, _TILE_D, _TILE], pitched = 0.9, slope = 0.75, pitched_h = 22.0, tall_win = true}},
	{name = "イギリス・アイルランド", box = [[-11.0, 49.8, 1.9, 61.0]], style = {
		walls = [_BRICK, _BRICK, _BRICK_D, _BRICK_Y, _BRICK_Y, _CREAM, _WHITE, _STONE],
		roofs = [_SLATE, _SLATE, _SHINGLE, _TILE_D], pitched = 0.95, slope = 0.8, pitched_h = 16.0, tall_win = true}},
	{name = "オランダ・ベルギー・北ドイツ", box = [[1.9, 50.6, 15.0, 57.0]], style = {
		walls = [_BRICK, _BRICK, _BRICK_D, _BRICK_Y, _CREAM, _WHITE, _GREY],
		roofs = [_TILE, _TILE_D, _SLATE, _SHINGLE], pitched = 0.9, slope = 0.95, pitched_h = 18.0, tall_win = true}},
	{name = "地中海", box = [[-10.0, 36.0, 28.0, 44.6]], style = {
		walls = [_WHITE, _CREAM, _CREAM, _OCHRE, _SAND, Color(0.72, 0.50, 0.38)],
		roofs = [_TILE_O, _TILE, _TILE_O], pitched = 0.6, slope = 0.4, pitched_h = 18.0, tall_win = true}},
	{name = "中央・東ヨーロッパ", box = [[-5.5, 44.6, 60.0, 57.0], [28.0, 41.0, 60.0, 57.0]], style = {
		walls = [_CREAM, _WHITE, _STONE, _OCHRE, _GREY, _CREAM, Color(0.64, 0.50, 0.44)],
		roofs = [_TILE, _TILE_D, _SLATE, _TILE_O], pitched = 0.85, slope = 0.85, pitched_h = 20.0, tall_win = true}},
	{name = "中東・北アフリカ", box = [[-18.0, 12.0, 62.0, 41.0]], style = {
		walls = [_SAND, _SAND, _WHITE, _CREAM, Color(0.66, 0.55, 0.42), _STONE],
		roofs = [_TILE_O], pitched = 0.0, slope = 0.4, pitched_h = 0.0, tall_win = false}},
	{name = "北米", box = [[-170.0, 30.0, -50.0, 75.0], [-83.5, 24.3, -79.0, 30.0], [-160.5, 18.5, -154.5, 22.5]], style = {
		walls = [_WHITE, _CREAM, _GREY, _BRICK, _BRICK_D, _SAND, Color(0.50, 0.56, 0.60), Color(0.56, 0.60, 0.52)],
		roofs = [_SHINGLE, _SLATE, Color(0.33, 0.29, 0.26), _SHINGLE], pitched = 0.85, slope = 0.55, pitched_h = 9.5, tall_win = false}},
	{name = "中南米", box = [[-120.0, -56.0, -30.0, 30.0]], style = {
		walls = [_WHITE, _CREAM, _OCHRE, Color(0.70, 0.42, 0.34), Color(0.46, 0.60, 0.62), Color(0.72, 0.62, 0.34), _GREY],
		roofs = [_TILE_O, _TILE, _GREY], pitched = 0.4, slope = 0.35, pitched_h = 9.0, tall_win = false}},
	{name = "南・東南アジア", box = [[62.0, -11.0, 130.0, 24.5]], style = {
		walls = [_WHITE, _GREY, _CREAM, _STONE, Color(0.66, 0.60, 0.56), Color(0.58, 0.64, 0.62), Color(0.74, 0.60, 0.50)],
		roofs = [_TILE_O, _TILE_D, _GREY], pitched = 0.35, slope = 0.45, pitched_h = 9.0, tall_win = false}},
	{name = "中国・韓国", box = [[73.0, 24.5, 130.0, 54.0]], style = {
		walls = [_WHITE, _CREAM, _GREY, _STONE, Color(0.68, 0.56, 0.48), Color(0.62, 0.60, 0.56)],
		roofs = [_SLATE, _TILE_D], pitched = 0.3, slope = 0.5, pitched_h = 9.0, tall_win = false}},
	{name = "オーストラリア・ニュージーランド", box = [[110.0, -48.0, 180.0, -10.0]], style = {
		walls = [_BRICK, _CREAM, _WHITE, _BRICK_Y, _GREY, _SAND],
		roofs = [_TILE, _SHINGLE, _GREY, _TILE_O], pitched = 0.85, slope = 0.5, pitched_h = 9.5, tall_win = false}},
]
static var DEFAULT := {walls = Buildings.PALETTE, roofs = [_SHINGLE], pitched = 0.0, slope = 0.5, pitched_h = 0.0, tall_win = false}


static func region_at(lat: float, lon: float) -> Dictionary:
	for r in REGIONS:
		for b in r.box:
			if lon >= b[0] and lon <= b[2] and lat >= b[1] and lat <= b[3]:
				return r
	return {name = "", style = DEFAULT}


static func at(p: Vector3) -> Dictionary:
	var ll := Geo.to_latlon(p)
	return region_at(ll.x, ll.y).style


## 外周 (単位はそのまま) を囲む、一番長い辺に沿った長方形。
## {c: 中心, u: 長い向き, l: 長さの半分, w: 幅の半分, fill: 外周の面積 / 長方形の面積}
static func oriented_box(ring: PackedVector2Array) -> Dictionary:
	var n := ring.size()
	var u := Vector2.RIGHT
	var best := 0.0
	var area := 0.0
	for i in n:
		var a := ring[i]
		var b := ring[(i + 1) % n]
		area += a.cross(b)
		if a.distance_squared_to(b) > best:
			best = a.distance_squared_to(b)
			u = (b - a).normalized()
	var v := u.orthogonal()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in ring:
		var q := Vector2(p.dot(u), p.dot(v))
		lo = lo.min(q)
		hi = hi.max(q)
	var s := hi - lo
	var m := (lo + hi) * 0.5
	var c := u * m.x + v * m.y
	if s.y > s.x:
		u = v
		s = Vector2(s.y, s.x)
	return {c = c, u = u, l = s.x * 0.5, w = s.y * 0.5, fill = absf(area) * 0.5 / maxf(s.x * s.y, 0.001)}
