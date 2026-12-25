class_name RiverLevel
extends Node
## 川の水面の高さ。上流ほど水面が高い (標高タイルの川の画素に LandMask が水面の高さを入れてある)。
## 船・波・泡などはみな「水面 = 高さ 0」で作ってあるので、パナマ運河と同じく世界 (地形・建物など) を
## 自船の下の水面の海抜 (datum) だけ下げる (PanamaCanal._set_datum)。
## 波のある海面 (ocean.gdshader) は、自船と同じ高さの水の所 (river_mask) の中だけ描き、ほかの川・湖・海は
## 地形 (terrain.gdshader) が本来の高さの平らな水として描く。

## 水面の高さが変わる速さの上限 [m/s] (堰のような段もゆっくり上り下りする)
const RATE := 0.4
## これより離れて移った (海図で別の場所へ) ならすぐ合わせる [m]
const JUMP := 20.0
## 波のある海面を描く地図: 一辺 MASK_N 画素、1 画素 MASK_PX [m]。中心から MASK_MOVE 離れたら作り直す
const MASK_N := 192
const MASK_PX := 16.0
const MASK_MOVE := 600.0
## 自船の水面とこれだけ違う水は「別の水面」 [m]
const SAME := 1.5

var terrain: Terrain
var canal: PanamaCanal
var get_ship: Callable
## 自船の下の水面の海抜 [m]
var datum := 0.0

var _t := 0.0
var _mc := Vector2(INF, INF)
var _md := -1.0
var _tex: ImageTexture
var _last := Vector2(INF, INF)
var _snap := true   # 次に分かった水面へすぐ合わせる (出発・海図で移った直後)


func _physics_process(dt: float) -> void:
	if PanamaCanal.near or terrain == null or canal == null:
		return
	var s: Ship = get_ship.call() if get_ship.is_valid() else null
	if s == null:
		# 船が眠っている (飛行機で遠くにいる): 海抜 0 m に戻し、起きたらその場所の水面へすぐ合わせる
		_snap = true
		if datum != 0.0:
			_apply(0.0)
			_drop_mask()
		return
	var p3 := s.global_position
	var p := Vector2(p3.x, p3.z)
	_t -= dt
	if p.distance_to(_last) > 2000.0:
		_snap = true
	_last = p
	if _t <= 0.0 or _snap:
		_t = 0.25
		var lv := level_near(p3)
		if not is_nan(lv):
			_apply(lv if _snap or absf(lv - datum) > JUMP else move_toward(datum, lv, RATE * 0.25))
			_snap = false
	if datum > 0.5 and (p.distance_to(_mc) > MASK_MOVE or absf(datum - _md) > 0.5):
		_build_mask(p)
	elif datum <= 0.5 and _md >= 0.0:
		_drop_mask()


func _drop_mask() -> void:
	_md = -1.0
	_mc = Vector2(INF, INF)
	RenderingServer.global_shader_parameter_set("river_k", Vector4.ZERO)


## p のまわり (船の長さほど) の水面の高さ (真ん中の値)。水が無ければ NAN
func level_near(p: Vector3) -> float:
	var v: Array[float] = []
	for o: Vector2 in [Vector2.ZERO, Vector2(30, 0), Vector2(-30, 0), Vector2(0, 30), Vector2(0, -30), Vector2(60, 0), Vector2(-60, 0), Vector2(0, 60), Vector2(0, -60)]:
		var l := terrain.water_level_at(p + Vector3(o.x, 0.0, o.y))
		if not is_nan(l):
			v.append(l)
	if v.is_empty():
		return NAN
	v.sort()
	return v[v.size() / 2]


func _apply(d: float) -> void:
	if d == datum and canal.position.y == -d:
		return
	datum = d
	canal._set_datum(d)
	RenderingServer.global_shader_parameter_set("canal_k", Vector4(0.0, 0.0, d, 0.0))


## 自船と同じ高さの水の地図 (波のある海面を描く所)。岸の少し外まで広げる (岸は水面より高いので海面は隠れる)
func _build_mask(c: Vector2) -> void:
	_mc = c
	_md = datum
	var half := MASK_N * MASK_PX * 0.5
	var org := c - Vector2(half, half)
	var m := PackedByteArray()
	m.resize(MASK_N * MASK_N)
	for y in MASK_N:
		for x in MASK_N:
			var q := org + (Vector2(x, y) + Vector2(0.5, 0.5)) * MASK_PX
			var l := terrain.water_level_at(Vector3(q.x, 0.0, q.y))
			if not is_nan(l) and absf(l - datum) < SAME:
				m[y * MASK_N + x] = 255
	var out := m.duplicate()
	for y in MASK_N:
		for x in MASK_N:
			if m[y * MASK_N + x] == 0:
				continue
			for oy in range(maxi(y - 2, 0), mini(y + 3, MASK_N)):
				for ox in range(maxi(x - 2, 0), mini(x + 3, MASK_N)):
					out[oy * MASK_N + ox] = 255
	var img := Image.create_from_data(MASK_N, MASK_N, false, Image.FORMAT_L8, out)
	if _tex == null:
		_tex = ImageTexture.create_from_image(img)
		RenderingServer.global_shader_parameter_set("river_mask", _tex)
	else:
		_tex.update(img)
	RenderingServer.global_shader_parameter_set("river_k", Vector4(org.x, org.y, 1.0 / (MASK_N * MASK_PX), datum))


func geo_rebase(sh: Geo.Shift) -> void:
	_mc = Vector2(INF, INF)
	_last = sh.v2(_last) if _last.x < INF else _last
