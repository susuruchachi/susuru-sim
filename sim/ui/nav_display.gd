class_name NavDisplay
extends Control
## 航海計器の丸い画面: レーダー (船首上、回る掃引線と残光) と GPS チャート (北上、航跡)。
## 画面をタップ (クリック) すると距離の目盛り (レンジ) が変わる。PC は [ ] キーでも変わる。
## 映るもの: 岸壁 (Waterway.walls)、グループ "radar_target" の Node3D (ほかの船・陸など。
## radar_radius という変数があれば大きさ [m] に使う)、海面反射 (海況が高いほど近くがざらつく)。
## 描くのは線と点だけなので、古い Intel の内蔵 GPU でも軽い。

enum Mode { RADAR, CHART }

const RANGES_NM: Array[float] = [0.25, 0.5, 0.75, 1.5, 3.0, 6.0, 12.0]
const NM := 1852.0
## 掃引の一回りにかかる時間 [秒] (実物は 2〜3 秒)
const SWEEP_SEC := 2.5
## チャートの緯度経度の原点 (仮の位置: 相模湾の沖)。地形ができたら本物の座標に合わせる
const ORIGIN_LAT := 35.15
const ORIGIN_LON := 139.45
const GREEN := Color(0.35, 1.0, 0.45)
const AMBER := Color(1.0, 0.75, 0.25)

var mode := Mode.RADAR
var ship: Ship
var waterway: Waterway
var sea_level := 2
var range_idx := 2

var _sweep := 0.0
var _clutter: PackedVector2Array = []   # (方位 rad, 距離 m) の組。一回りごとに作り直す
var _track: PackedVector2Array = []     # 航跡 (世界の x, z)
var _track_t := 0.0
var _since_draw := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_make_clutter()


func set_ship(s: Ship) -> void:
	ship = s


func cycle_range(d: int) -> void:
	range_idx = clampi(range_idx + d, 0, RANGES_NM.size() - 1)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT) \
			or (event is InputEventScreenTouch and event.pressed):
		range_idx = (range_idx + 1) % RANGES_NM.size()
		queue_redraw()
		accept_event()


func _make_clutter() -> void:
	_clutter.clear()
	# 波が高いほど多く、遠くまで (船の近くほど濃い)
	var n := sea_level * sea_level * 25
	var reach := 300.0 + 450.0 * sea_level
	for i in n:
		var d := reach * pow(_rng.randf(), 1.8)
		_clutter.append(Vector2(_rng.randf() * TAU, maxf(d, 15.0)))


func _process(delta: float) -> void:
	if ship == null or not is_visible_in_tree():
		return
	var prev := _sweep
	_sweep = fposmod(_sweep + TAU * delta / SWEEP_SEC, TAU)
	if _sweep < prev:
		_make_clutter()
	_track_t += delta
	if _track_t >= 2.0:
		_track_t = 0.0
		var p := ship.global_position
		if _track.is_empty() or _track[_track.size() - 1].distance_to(Vector2(p.x, p.z)) > 3.0:
			_track.append(Vector2(p.x, p.z))
			if _track.size() > 3000:
				_track = _track.slice(500)
	# 描き直しは 1 秒に 30 回まで (スマホ・古い PC で軽く)
	_since_draw += delta
	if _since_draw >= 1.0 / 30.0:
		_since_draw = 0.0
		queue_redraw()


## 船の向き (北 = 0, 時計回り) [rad]
func _heading() -> float:
	var f := -ship.global_basis.z
	return atan2(f.x, -f.z)


## 世界の点 → 画面の点。レーダーは船首上 (rot = 針路)、チャートは北上 (rot = 0)
func _to_screen(w: Vector2, c: Vector2, r: float, range_m: float, rot: float) -> Vector2:
	var p := ship.global_position
	var e := w.x - p.x            # 東
	var n := -(w.y - p.z)         # 北 (-Z = 北)
	var v := Vector2(e, -n).rotated(-rot)
	return c + v * (r / range_m)


func _draw() -> void:
	var font := get_theme_default_font()
	var sz := size
	var r := minf(sz.x, sz.y) * 0.5 - 4.0
	var c := sz * 0.5
	# 枠と画面
	draw_circle(c, r + 4.0, Color(0.12, 0.12, 0.13, 0.92))
	var bg := Color(0.0, 0.07, 0.03, 0.92) if mode == Mode.RADAR else Color(0.05, 0.08, 0.14, 0.92)
	draw_circle(c, r, bg)
	if ship == null:
		return
	var range_m := RANGES_NM[range_idx] * NM
	var col := GREEN if mode == Mode.RADAR else Color(0.6, 0.85, 1.0)
	var hdg := _heading()
	var rot := hdg if mode == Mode.RADAR else 0.0
	var fs := maxi(9, int(r * 0.085))

	# 距離の輪 (4 本)
	for k in range(1, 5):
		draw_arc(c, r * k / 4.0, 0.0, TAU, 48, col * Color(1, 1, 1, 0.22), 1.0)
	# 方位の目盛り (10 度ごと、30 度ごとに数字)
	for d in range(0, 360, 10):
		var a := deg_to_rad(d) - rot
		var u := Vector2(sin(a), -cos(a))
		var l := 0.06 if d % 30 == 0 else 0.03
		draw_line(c + u * r * (1.0 - l), c + u * r, col * Color(1, 1, 1, 0.6), 1.0)
		if d % 30 == 0:
			var t := "%03d" % d
			draw_string(font, c + u * r * 0.86 - Vector2(fs * 0.9, -fs * 0.35), t, HORIZONTAL_ALIGNMENT_CENTER, fs * 1.8, fs - 1, col * Color(1, 1, 1, 0.55))

	if mode == Mode.RADAR:
		_draw_radar(c, r, range_m, rot, hdg)
	else:
		_draw_chart(font, c, r, range_m, fs)

	# 船首線 (レーダーは真上、チャートは針路の向き)
	var ha := hdg - rot
	draw_line(c, c + Vector2(sin(ha), -cos(ha)) * r, col * Color(1, 1, 1, 0.8), 1.5)
	# 文字: 左上にレンジ、右上に針路・速力
	var info := ship.info()
	draw_string(font, Vector2(c.x - r, c.y - r + fs), "%s NM" % _fmt_nm(RANGES_NM[range_idx]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	draw_string(font, Vector2(c.x + r - fs * 6, c.y - r + fs), "HDG %03d" % int(info.heading_deg), HORIZONTAL_ALIGNMENT_RIGHT, fs * 6, fs, col)
	draw_string(font, Vector2(c.x - r, c.y + r - 2), "RADAR" if mode == Mode.RADAR else "GPS", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col * Color(1, 1, 1, 0.7))
	draw_string(font, Vector2(c.x + r - fs * 6, c.y + r - 2), "%.1f kn" % info.speed_kn, HORIZONTAL_ALIGNMENT_RIGHT, fs * 6, fs, col)


static func _fmt_nm(v: float) -> String:
	return str(v).trim_suffix(".0")


## 掃引線が通ってからの時間で明るさを下げる (残光)
func _glow(bearing_screen: float) -> float:
	var age := fposmod(_sweep - bearing_screen, TAU) / TAU
	return clampf(1.0 - age, 0.0, 1.0)


func _blip(c: Vector2, r: float, p: Vector2, size_px: float) -> void:
	var v := p - c
	if v.length() > r:
		return
	var b := atan2(v.x, -v.y)
	var g := _glow(b)
	if g <= 0.02:
		return
	draw_circle(p, size_px, Color(GREEN.r, GREEN.g, GREEN.b, 0.25 + 0.75 * g))


func _draw_radar(c: Vector2, r: float, range_m: float, rot: float, _hdg: float) -> void:
	var k := r / range_m
	var px := maxf(1.2, r * 0.012)
	# 海面反射 (船からの距離・方位なので船首上でそのまま)
	for e in _clutter:
		if e.y > range_m:
			continue
		var p := c + Vector2(sin(e.x), -cos(e.x)) * e.y * k
		_blip(c, r, p, px * 0.8)
	# 岸壁: 線に沿って点を打つ
	if waterway:
		var step := maxf(range_m / 120.0, 4.0)
		var sp := Vector2(ship.global_position.x, ship.global_position.z)
		for w in waterway.walls:
			var a: Vector2 = w.a
			var b: Vector2 = w.b
			var n := int(a.distance_to(b) / step)
			for i in n + 1:
				var q := a.lerp(b, float(i) / maxf(n, 1))
				if q.distance_to(sp) < range_m:
					_blip(c, r, _to_screen(q, c, r, range_m, rot), px * 1.3)
	# ほかの船・陸など
	for nd in get_tree().get_nodes_in_group("radar_target"):
		if nd == ship or not nd is Node3D:
			continue
		var gp: Vector3 = nd.global_position
		var rr: Variant = nd.get("radar_radius")
		var rad: float = rr if rr != null else 20.0
		var p := _to_screen(Vector2(gp.x, gp.z), c, r, range_m, rot)
		_blip(c, r, p, maxf(px * 1.5, rad * k))
	# 掃引線と、その後ろの薄い扇
	var su := Vector2(sin(_sweep), -cos(_sweep))
	for i in 8:
		var a := _sweep - i * 0.05
		draw_line(c, c + Vector2(sin(a), -cos(a)) * r, Color(GREEN.r, GREEN.g, GREEN.b, 0.18 * (1.0 - i / 8.0)), 2.0)
	draw_line(c, c + su * r, Color(GREEN.r, GREEN.g, GREEN.b, 0.9), 1.5)
	draw_circle(c, 2.0, GREEN)


func _draw_chart(font: Font, c: Vector2, r: float, range_m: float, fs: int) -> void:
	var p := ship.global_position
	# 緯度経度の格子 (レンジに合う間隔、分単位)
	var lat := ORIGIN_LAT - p.z / 111320.0
	var mlon := 111320.0 * cos(deg_to_rad(lat))
	var lon := ORIGIN_LON + p.x / mlon
	var grid_min: float = [0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0][range_idx]
	var g := grid_min / 60.0
	var gc := Color(0.6, 0.85, 1.0, 0.18)
	var span := range_m * 1.5
	var la0 := floorf((lat - span / 111320.0) / g) * g
	var la := la0
	while la < lat + span / 111320.0:
		var y := c.y - (la - lat) * 111320.0 * r / range_m
		var h := sqrt(maxf(r * r - (y - c.y) * (y - c.y), 0.0))
		if h > 0.0:
			draw_line(Vector2(c.x - h, y), Vector2(c.x + h, y), gc, 1.0)
		la += g
	var lo := floorf((lon - span / mlon) / g) * g
	while lo < lon + span / mlon:
		var x := c.x + (lo - lon) * mlon * r / range_m
		var h := sqrt(maxf(r * r - (x - c.x) * (x - c.x), 0.0))
		if h > 0.0:
			draw_line(Vector2(x, c.y - h), Vector2(x, c.y + h), gc, 1.0)
		lo += g
	# 岸壁 (陸の色)
	if waterway:
		for w in waterway.walls:
			var a := _to_screen(w.a, c, r, range_m, 0.0)
			var b := _to_screen(w.b, c, r, range_m, 0.0)
			var cl := _clip(a, b, c, r)
			if cl.size() == 2:
				draw_line(cl[0], cl[1], Color(0.85, 0.75, 0.45), 3.0)
	# ほかの船など
	for nd in get_tree().get_nodes_in_group("radar_target"):
		if nd == ship or not nd is Node3D:
			continue
		var gq: Vector3 = nd.global_position
		var q := _to_screen(Vector2(gq.x, gq.z), c, r, range_m, 0.0)
		if q.distance_to(c) < r:
			draw_circle(q, 3.0, AMBER)
	# 航跡
	var pts := PackedVector2Array()
	for t in _track:
		var q := _to_screen(t, c, r, range_m, 0.0)
		if q.distance_to(c) < r:
			pts.append(q)
		elif pts.size() >= 2:
			draw_polyline(pts, Color(1.0, 0.4, 0.8, 0.8), 1.5)
			pts.clear()
		else:
			pts.clear()
	pts.append(c)
	if pts.size() >= 2:
		draw_polyline(pts, Color(1.0, 0.4, 0.8, 0.8), 1.5)
	# 自船 (針路の向きの三角) と 6 分後の位置 (対地速力のベクトル)
	var v := ship.linear_velocity
	var vel := Vector2(v.x, v.z) * 360.0 * r / range_m
	if vel.length() > r:
		vel = vel.normalized() * r
	draw_line(c, c + vel, AMBER, 1.5)
	var hd := _heading()
	var f := Vector2(sin(hd), -cos(hd))
	var s := Vector2(-f.y, f.x)
	var L := maxf(6.0, r * 0.06)
	draw_colored_polygon(PackedVector2Array([c + f * L, c - f * L * 0.6 + s * L * 0.5, c - f * L * 0.6 - s * L * 0.5]), AMBER)
	# 位置・対地針路・対地速力
	var cog := fposmod(rad_to_deg(atan2(v.x, -v.z)), 360.0)
	var sog := Vector2(v.x, v.z).length() * 1.943844
	var col := Color(0.75, 0.9, 1.0)
	var y0 := c.y + r * 0.42
	draw_string(font, Vector2(c.x - r, y0), _dm(lat, "N", "S"), HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs, col)
	draw_string(font, Vector2(c.x - r, y0 + fs + 1), _dm(lon, "E", "W"), HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs, col)
	draw_string(font, Vector2(c.x - r, y0 + 2 * (fs + 1)), "COG %03d  SOG %.1f" % [int(cog), sog], HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs, col)


## 度 → 「35°09.000'N」
static func _dm(deg: float, pos: String, neg: String) -> String:
	var a := absf(deg)
	var d := int(a)
	return "%d°%06.3f'%s" % [d, (a - d) * 60.0, pos if deg >= 0.0 else neg]


## 線分を円の中に切り詰める
static func _clip(a: Vector2, b: Vector2, c: Vector2, r: float) -> PackedVector2Array:
	var d := b - a
	var f := a - c
	var A := d.dot(d)
	if A < 1e-6:
		return PackedVector2Array()
	var B := 2.0 * f.dot(d)
	var C := f.dot(f) - r * r
	var disc := B * B - 4.0 * A * C
	if disc <= 0.0:
		return PackedVector2Array()
	var sq := sqrt(disc)
	var t0 := clampf((-B - sq) / (2.0 * A), 0.0, 1.0)
	var t1 := clampf((-B + sq) / (2.0 * A), 0.0, 1.0)
	if t1 - t0 < 1e-4:
		return PackedVector2Array()
	return PackedVector2Array([a + d * t0, a + d * t1])
