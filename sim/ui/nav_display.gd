class_name NavDisplay
extends Control
## 航海計器の丸い画面: レーダー (船首上、回る掃引線と残光) と GPS チャート (北上、航跡)。
## 画面をタップ (クリック) すると距離の目盛り (レンジ) が変わる。PC は [ ] キーでも変わる。
## 映るもの: 岸壁 (Waterway.walls)、グループ "radar_target" の Node3D (ほかの船・陸など。
## radar_radius という変数があれば大きさ [m] に使う)、海面反射 (海況が高いほど近くがざらつく)。
## 描くのは線と点だけなので、古い Intel の内蔵 GPU でも軽い。

## WEATHER = 気象レーダー (雨雲、船首上)、CHART = GPS (線だけ)、ECDIS = 海図 (地図タイル + 航路標識 + 航路)、OVERLAY = 海図にレーダー映像と GPS を重ねる (船首上)
enum Mode { RADAR, CHART, ECDIS, OVERLAY, WEATHER }

const MASK_SHADER := """
shader_type canvas_item;
uniform vec2 u_c;
uniform float u_r = 1e6;
// 気象レーダー: 方位 × 距離の表 (WeatherRadar.texture) を丸く広げて、反射強度を色分けする
uniform bool u_wx = false;
uniform float u_wx_rot = 0.0;
varying vec2 v_p;
void vertex() { v_p = VERTEX; }
void fragment() {
	vec2 d = v_p - u_c;
	if (length(d) > u_r) discard;
	if (u_wx && textureSize(TEXTURE, 0) == ivec2(100, 180)) {
		float turn = fract((atan(d.x, -d.y) + u_wx_rot) / 6.2831853);
		float db = texture(TEXTURE, vec2(length(d) / (u_r - 4.5), turn)).r * 70.0;
		vec3 c = db >= 50.0 ? vec3(0.95, 0.2, 0.95) : db >= 40.0 ? vec3(0.95, 0.12, 0.1)
			: db >= 30.0 ? vec3(0.95, 0.85, 0.1) : vec3(0.05, 0.65, 0.15);
		COLOR = vec4(c, step(20.0, db) * step(length(d), u_r - 4.5));
	}
}
"""
const MAP_INK := Color(0.08, 0.12, 0.25)
const ECHO := Color(1.0, 0.5, 0.0)
const ROUTE := Color(0.85, 0.1, 0.7)

const RANGES_NM: Array[float] = [0.25, 0.5, 0.75, 1.5, 3.0, 6.0, 12.0]
const NM := 1852.0
## 掃引の一回りにかかる時間 [秒] (実物は 2〜3 秒)
const SWEEP_SEC := 2.5
const GREEN := Color(0.35, 1.0, 0.45)
const AMBER := Color(1.0, 0.75, 0.25)

var mode := Mode.RADAR
var ship: Node3D      # 船か飛行機 (info() と linear_velocity を持つもの)
var waterway: Waterway
## 海図表示の地図タイル (ChartPanel の画像を共用) と航路標識
var chart: ChartPanel
var seamarks: Seamarks
var sea_level := 2
var weather: Weather:
	set(v):
		weather = v
		wx.field = v.field
		v.field_changed.connect(func():
			wx.field = weather.field
			wx.refresh())
var wx := WeatherRadar.new()
var _rain_msg := ""
var _rain_msg_t := 0.0
var _corner: Control
var range_idx := 2

var _sweep := 0.0
var _sweeps := 0
## モールス符号 (レーコンの応答)
const MORSE := {"A": ".-", "B": "-...", "C": "-.-.", "D": "-..", "E": ".", "F": "..-.", "G": "--.", "H": "....", "I": "..",
	"J": ".---", "K": "-.-", "L": ".-..", "M": "--", "N": "-.", "O": "---", "P": ".--.", "Q": "--.-", "R": ".-.", "S": "...",
	"T": "-", "U": "..-", "V": "...-", "W": ".--", "X": "-..-", "Y": "-.--", "Z": "--..", "-": "-"}
## 海面反射・雨の影 (世界の x, z)。方位の順に並べ、掃引線が通った所から置き直す。INF = 映らない (陸の上など)
var _clutter: PackedVector2Array = []
var _rain: PackedVector2Array = []
## 陸か海かを調べる地形 (height_at を持つもの)
var terrain: Object
var _track: PackedVector2Array = []     # 航跡 (世界の x, z)
var _track_t := 0.0
var _since_draw := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	# 丸い画面の外にはみ出す地図タイルを切る
	var sh := Shader.new()
	sh.code = MASK_SHADER
	material = ShaderMaterial.new()
	material.shader = sh
	_corner = Control.new()
	_corner.set_anchors_preset(Control.PRESET_FULL_RECT)
	_corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_corner.draw.connect(_draw_corners)
	add_child(_corner)


func set_ship(s: Node3D) -> void:
	ship = s


func cycle_range(d: int) -> void:
	if mode == Mode.WEATHER:
		wx.set_range(wx.range_idx + d)
	else:
		range_idx = clampi(range_idx + d, 0, RANGES_NM.size() - 1)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT) \
			or (event is InputEventScreenTouch and event.pressed):
		if mode == Mode.WEATHER:
			wx.set_range((wx.range_idx + 1) % WeatherRadar.RANGES_NM.size())
		else:
			range_idx = (range_idx + 1) % RANGES_NM.size()
		queue_redraw()
		accept_event()


## 掃引線が画面の方位 a0〜a1 を通ったときに、そこの海面反射と雨の影を置き直す
func _sweep_echoes(a0: float, a1: float) -> void:
	if mode != Mode.RADAR and mode != Mode.OVERLAY:
		return
	var o := ship.global_position
	var hdg := _heading()
	# 波が高いほど多く、遠くまで (船の近くほど濃い)
	var n := sea_level * sea_level * 25
	_fit(_clutter, n)
	var reach := 300.0 + 450.0 * sea_level
	for i in range(ceili(a0 / TAU * n), mini(ceili(a1 / TAU * n), n)):
		var a := (i + _rng.randf()) / n * TAU + hdg
		var d := maxf(reach * pow(_rng.randf(), 1.8), 15.0)
		var p := Vector2(o.x + sin(a) * d, o.z - cos(a) * d)
		# 空からは、高さより近い海面は無い (高く飛べば海面反射は映らない)。陸の上も映らない
		_clutter[i] = p if d > o.y and Terrain.wet(terrain, Vector3(p.x, 0.0, p.y)) else Vector2.INF
	# 船舶レーダーにも、雨雲がざらざらの影として映る (強い雨ほど濃い)
	n = 200 if weather else 0
	_fit(_rain, n)
	var range_m := RANGES_NM[range_idx] * NM
	for i in range(ceili(a0 / TAU * n), mini(ceili(a1 / TAU * n), n)):
		var a := (i + _rng.randf()) / n * TAU + hdg
		var d := range_m * sqrt(_rng.randf())
		var p := Vector2(o.x + sin(a) * d, o.z - cos(a) * d)
		_rain[i] = p if _rng.randf() < clampf((RainField.dbz(weather.field.rate_at(p)) - 25.0) / 25.0, 0.0, 0.9) else Vector2.INF


static func _fit(l: PackedVector2Array, n: int) -> void:
	if l.size() != n:
		l.resize(n)
		l.fill(Vector2.INF)


func _process(delta: float) -> void:
	if ship == null or not is_visible_in_tree():
		return
	var prev := _sweep
	_sweep = fposmod(_sweep + TAU * delta / SWEEP_SEC, TAU)
	if _sweep < prev:
		_sweep_echoes(prev, TAU)
		_sweeps += 1
		_sweep_echoes(0.0, _sweep)
	else:
		_sweep_echoes(prev, _sweep)
	if mode == Mode.WEATHER and weather:
		wx.advance(delta, ship.global_position, _heading())
		_rain_msg_t -= delta
		if _rain_msg_t <= 0.0:
			_rain_msg_t = 2.0
			_rain_msg = _rain_text()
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
	var map := mode == Mode.ECDIS or mode == Mode.OVERLAY
	var bg := Color(0.0, 0.07, 0.03, 0.92) if mode == Mode.RADAR else Color(0.01, 0.02, 0.03, 0.95) if mode == Mode.WEATHER else Color(0.80, 0.88, 0.95, 0.95) if map else Color(0.05, 0.08, 0.14, 0.92)
	draw_circle(c, r, bg)
	(material as ShaderMaterial).set_shader_parameter("u_c", c)
	(material as ShaderMaterial).set_shader_parameter("u_r", r + 4.5)
	if ship == null:
		return
	var range_nm := WeatherRadar.RANGES_NM[wx.range_idx] if mode == Mode.WEATHER else RANGES_NM[range_idx]
	var range_m := range_nm * NM
	var col := GREEN if mode == Mode.RADAR else MAP_INK if map else Color(0.6, 0.85, 1.0)
	var hdg := _heading()
	var rot := hdg if mode in [Mode.RADAR, Mode.OVERLAY, Mode.WEATHER] else 0.0
	var fs := maxi(9, int(r * 0.085))
	if map:
		_draw_tiles(c, r, range_m, rot)
		draw_arc(c, r + 2.0, 0.0, TAU, 96, Color(0.12, 0.12, 0.13, 1.0), 4.5)
		_draw_seamarks(c, r, range_m, rot, fs)

	(material as ShaderMaterial).set_shader_parameter("u_wx", mode == Mode.WEATHER)
	if mode == Mode.WEATHER:
		(material as ShaderMaterial).set_shader_parameter("u_wx_rot", rot)
		draw_texture_rect(wx.texture, Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), false)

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
	elif mode == Mode.WEATHER:
		_draw_weather(font, c, r, rot, fs)
	elif mode == Mode.OVERLAY:
		_draw_radar(c, r, range_m, rot, hdg, true)
		_draw_chart(font, c, r, range_m, fs, rot, false)
	else:
		_draw_chart(font, c, r, range_m, fs, 0.0, mode == Mode.CHART)

	# 船首線 (レーダーは真上、チャートは針路の向き)
	var ha := hdg - rot
	draw_line(c, c + Vector2(sin(ha), -cos(ha)) * r, col * Color(1, 1, 1, 0.8), 1.5)
	_corner.queue_redraw()


## 四隅の文字: 左上にレンジ、右上に針路、左下に種類、右下に速力。
## 丸の外なので、丸く切る shader の付いていない子に描く
func _draw_corners() -> void:
	if ship == null:
		return
	var font := get_theme_default_font()
	var r := minf(size.x, size.y) * 0.5 - 4.0
	var c := size * 0.5
	var fs := maxi(9, int(r * 0.085))
	var nm := WeatherRadar.RANGES_NM[wx.range_idx] if mode == Mode.WEATHER else RANGES_NM[range_idx]
	var info: Dictionary = ship.info()
	var w := r * 0.7
	_corner_text(font, Vector2(c.x - r, c.y - r + fs), "%s NM" % _fmt_nm(nm), HORIZONTAL_ALIGNMENT_LEFT, w, fs)
	_corner_text(font, Vector2(c.x + r - w, c.y - r + fs), "HDG %03d" % int(info.heading_deg), HORIZONTAL_ALIGNMENT_RIGHT, w, fs)
	_corner_text(font, Vector2(c.x - r, c.y + r - 2), ["RADAR", "GPS", "CHART", "R+CHART", "WX"][mode], HORIZONTAL_ALIGNMENT_LEFT, w, fs)
	_corner_text(font, Vector2(c.x + r - w, c.y + r - 2), "%.1f kn" % info.get("speed_kn", info.get("gs_kn", 0.0)), HORIZONTAL_ALIGNMENT_RIGHT, w, fs)


func _corner_text(font: Font, p: Vector2, t: String, al: HorizontalAlignment, w: float, fs: int) -> void:
	_corner.draw_string_outline(font, p, t, al, w, fs, 4, Color(0, 0, 0, 0.8))
	_corner.draw_string(font, p, t, al, w, fs, Color(0.85, 1.0, 0.9))


static func _fmt_nm(v: float) -> String:
	return str(v).trim_suffix(".0")


## 掃引線が通ってからの時間で明るさを下げる (残光)
func _glow(bearing_screen: float) -> float:
	var age := fposmod(_sweep - bearing_screen, TAU) / TAU
	return clampf(1.0 - age, 0.0, 1.0)


func _blip(c: Vector2, r: float, p: Vector2, size_px: float, col := GREEN) -> void:
	var v := p - c
	if v.length() > r:
		return
	var b := atan2(v.x, -v.y)
	var g := _glow(b)
	if g <= 0.02:
		return
	draw_circle(p, size_px, Color(col.r, col.g, col.b, 0.25 + 0.75 * g))


func _draw_radar(c: Vector2, r: float, range_m: float, rot: float, _hdg: float, over := false) -> void:
	var k := r / range_m
	var px := maxf(1.2, r * 0.012)
	var ec := ECHO if over else GREEN
	# 海面反射と雨
	var here := Vector2(ship.global_position.x, ship.global_position.z)
	for l: PackedVector2Array in [_clutter, _rain]:
		for e in l:
			if e.distance_squared_to(here) < range_m * range_m:
				_blip(c, r, _to_screen(e, c, r, range_m, rot), px * 0.8, ec)
	# ブイ・灯台 (鉄の塔はよく映る)
	if seamarks:
		var sp := Vector2(ship.global_position.x, ship.global_position.z)
		for m in seamarks.all_marks()[0]:
			if m.kind != "other" and m.pos.distance_to(sp) < range_m:
				var big: float = 6.0 if m.kind == "lighthouse" else 2.5
				if m.get("reflector", false):
					big *= 2.5   # レーダー反射器: 強く大きく映る
				var q := _to_screen(m.pos, c, r, range_m, rot)
				_blip(c, r, q, maxf(px * (2.0 if m.get("reflector", false) else 1.2), big * k), ec)
				if m.get("racon", "") != "" and _sweeps % 2 == 0:
					_racon(c, r, q, m.racon, range_m, px, ec)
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
					_blip(c, r, _to_screen(q, c, r, range_m, rot), px * 1.3, ec)
	# ほかの船・陸など (潜っている間はアンテナが水の中で映らない)
	for nd in get_tree().get_nodes_in_group("radar_target") if not (ship is Ship and ship.sub.under()) else []:
		if nd == ship or not nd is Node3D:
			continue
		var gp: Vector3 = nd.global_position
		var rr: Variant = nd.get("radar_radius")
		var rad: float = rr if rr != null else 20.0
		var p := _to_screen(Vector2(gp.x, gp.z), c, r, range_m, rot)
		_blip(c, r, p, maxf(px * 1.5, rad * k), ec)
	# 掃引線と、その後ろの薄い扇
	var su := Vector2(sin(_sweep), -cos(_sweep))
	for i in 8:
		var a := _sweep - i * 0.05
		draw_line(c, c + Vector2(sin(a), -cos(a)) * r, Color(ec.r, ec.g, ec.b, 0.18 * (1.0 - i / 8.0)), 2.0)
	draw_line(c, c + su * r, Color(ec.r, ec.g, ec.b, 0.9), 1.5)
	draw_circle(c, 2.0, ec)


## 気象レーダーの掃引線・自分の印・雨の見込み・色の凡例 (雨雲そのものは shader が塗る)
func _draw_weather(font: Font, c: Vector2, r: float, rot: float, fs: int) -> void:
	var a := wx.sweep - rot
	draw_line(c, c + Vector2(sin(a), -cos(a)) * r, Color(0.7, 0.9, 1.0, 0.5), 1.5)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -7), c + Vector2(4, 5), c + Vector2(-4, 5)]), Color.WHITE)
	var y := c.y + r * 0.5
	draw_rect(Rect2(c.x - fs * 5.5, y - fs * 1.2, fs * 11.0, fs * 3.2), Color(0, 0, 0, 0.75))
	draw_string(font, Vector2(c.x - r, y), _rain_msg, HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs + 1, Color.WHITE)
	var words := ["弱", "並", "強", "激"]
	var cols := [Color(0.2, 0.85, 0.3), Color(0.95, 0.85, 0.1), Color(1.0, 0.3, 0.25), Color(1.0, 0.4, 1.0)]
	for i in 4:
		var p := Vector2(c.x + (i - 2) * fs * 1.5, y + fs * 1.6)
		draw_string(font, p, words[i], HORIZONTAL_ALIGNMENT_CENTER, fs * 1.5, fs, cols[i])


func _rain_text() -> String:
	var p := ship.global_position
	var v: Vector3 = ship.linear_velocity
	if weather.rate >= 0.5:
		return "雨の中 %.0f mm/h" % maxf(weather.rate, 1.0)
	var m := weather.field.minutes_to_rain(Vector2(p.x, p.z), Vector2(v.x, v.z), maxf(p.y, 0.0))
	return "1 時間は雨なし" if m < 0 else "まもなく雨" if m <= 2 else "雨まで約 %d 分" % m


func _draw_chart(font: Font, c: Vector2, r: float, range_m: float, fs: int, rot := 0.0, grid := true) -> void:
	var p := ship.global_position
	# 緯度経度の格子 (レンジに合う間隔、分単位)
	var ll := Geo.to_latlon(p)
	var lat := ll.x
	var mlon := 111320.0 * cos(deg_to_rad(lat))
	var lon := ll.y
	if not grid:
		_draw_gps(font, c, r, range_m, fs, rot, lat, lon)
		return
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
	_draw_gps(font, c, r, range_m, fs, rot, lat, lon)


## 岸壁・ほかの船・航跡・自船・位置の文字
func _draw_gps(font: Font, c: Vector2, r: float, range_m: float, fs: int, rot: float, lat: float, lon: float) -> void:
	var map := mode == Mode.ECDIS or mode == Mode.OVERLAY
	# 岸壁 (陸の色)
	if waterway and not map:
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
		var q := _to_screen(Vector2(gq.x, gq.z), c, r, range_m, rot)
		if q.distance_to(c) < r:
			draw_circle(q, 3.0, AMBER if not map else Color(0.9, 0.35, 0.0))
	# 航跡
	var pts := PackedVector2Array()
	for t in _track:
		var q := _to_screen(t, c, r, range_m, rot)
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
	var v: Vector3 = ship.linear_velocity
	var vel := Vector2(v.x, v.z).rotated(-rot) * 360.0 * r / range_m
	if vel.length() > r:
		vel = vel.normalized() * r
	draw_line(c, c + vel, AMBER, 1.5)
	var hd := _heading() - rot
	var f := Vector2(sin(hd), -cos(hd))
	var s := Vector2(-f.y, f.x)
	var L := maxf(6.0, r * 0.06)
	draw_colored_polygon(PackedVector2Array([c + f * L, c - f * L * 0.6 + s * L * 0.5, c - f * L * 0.6 - s * L * 0.5]), AMBER)
	# 位置・対地針路・対地速力
	var cog := fposmod(rad_to_deg(atan2(v.x, -v.z)), 360.0)
	var sog := Vector2(v.x, v.z).length() * 1.943844
	var col := Color(0.75, 0.9, 1.0) if not map else MAP_INK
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


# ---------------------------------------------------------------- 海図

## 地図タイル (rot だけ回して描く)
func _draw_tiles(c: Vector2, r: float, range_m: float, rot: float) -> void:
	if chart == null:
		return
	var k := r / range_m
	var z := 18
	while z > 5 and Geo.tile_size(z) * k < 180.0:
		z -= 1
	var ts := Geo.tile_size(z)
	var p := ship.global_position
	var t := Geo.tile_at(z, p)
	var n := 1 << z
	var reach := int(ceil(r * 1.42 / (ts * k))) + 1
	# 航路標識は OpenSeaMap の画像ではなく Seamarks の記号で描く (二重にならないよう地図だけ)
	for layer in ["b"]:
		for dy in range(-reach, reach + 1):
			var ty := int(t.y) + dy
			if ty < 0 or ty >= n:
				continue
			for dx in range(-reach, reach + 1):
				var tx := int(t.x) + dx
				var o := Geo.tile_origin(z, tx, ty)
				var tl := Vector2(o.x - p.x, o.z - p.z) * k
				if (tl + Vector2(ts * k, ts * k) * 0.5).length() > r + ts * k:
					continue
				var tex := chart.tile_tex(layer, z, posmod(tx, n), ty)
				if tex.is_empty():
					continue
				# 回した四角を多角形で描く (draw_set_transform だと丸く切る shader の座標がずれる)
				var t2: Texture2D = tex[0]
				var src: Rect2 = tex[1]
				var tsz := Vector2(t2.get_width(), t2.get_height())
				var e := ts * k
				var pts := PackedVector2Array()
				var uvs := PackedVector2Array()
				for q in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
					pts.append(c + (tl + q * e).rotated(-rot))
					uvs.append((src.position + q * src.size) / tsz)
				draw_polygon(pts, PackedColorArray([Color.WHITE]), uvs, t2)


## 航路 (分離通航帯・推薦航路) とブイ・灯台の記号
func _draw_seamarks(c: Vector2, r: float, range_m: float, rot: float, fs: int) -> void:
	if seamarks == null:
		return
	var all := seamarks.all_marks()
	var sp := Vector2(ship.global_position.x, ship.global_position.z)
	for rt in all[1]:
		var pts := PackedVector2Array()
		for q in rt.pts:
			pts.append(_to_screen(q, c, r, range_m, rot))
		var ty: String = rt.type
		if ty == "separation_zone" and pts.size() >= 3:
			var col := Color(ROUTE.r, ROUTE.g, ROUTE.b, 0.18)
			if Geometry2D.triangulate_polygon(pts).size() > 0:
				draw_colored_polygon(pts, col)
		var w := 2.0 if ty in ["separation_line", "separation_zone"] else 1.5
		if ty in ["separation_boundary", "fairway", "navigation_line"]:
			for i in pts.size() - 1:
				draw_dashed_line(pts[i], pts[i + 1], ROUTE, w, 6.0)
		else:
			draw_polyline(pts, ROUTE * Color(1, 1, 1, 0.85), w)
	var s := maxf(3.0, r * 0.028)
	var font := get_theme_default_font()
	for m in all[0]:
		if m.kind == "other":
			continue
		var d: float = m.pos.distance_to(sp)
		if d > range_m * 1.45:
			continue
		var q := _to_screen(m.pos, c, r, range_m, rot)
		var col := Seamarks.chart_colour(m)
		if m.kind == "lighthouse":
			draw_circle(q, s * 1.1, Color(0.9, 0.1, 0.75, 0.35))
			_star(q, s * 1.3, Color(0.1, 0.1, 0.1))
		elif m.kind == "light" or m.kind == "beacon":
			draw_line(q, q + Vector2(0, -s * 2.2), Color(0.1, 0.1, 0.1), 1.5)
			draw_circle(q, s * 0.45, Color(0.1, 0.1, 0.1))
			if m.has("light"):
				draw_circle(q + Vector2(s * 0.6, -s * 1.6), s * 0.6, Color(0.9, 0.1, 0.75, 0.7))
		else:
			var dm := PackedVector2Array([q + Vector2(0, -s * 1.4), q + Vector2(s * 0.7, 0), q + Vector2(0, s * 0.4), q + Vector2(-s * 0.7, 0)])
			draw_colored_polygon(dm, col)
			draw_polyline(dm + PackedVector2Array([dm[0]]), Color(0.1, 0.1, 0.1), 1.0)
			if m.has("light"):
				draw_circle(q + Vector2(s * 0.7, -s * 1.1), s * 0.55, Color(0.9, 0.1, 0.75, 0.7))
		if m.get("ais", false):
			# AIS 航路標識: ひし形の枠
			var a := s * 1.9
			draw_polyline(PackedVector2Array([q + Vector2(0, -a), q + Vector2(a, 0), q + Vector2(0, a), q + Vector2(-a, 0), q + Vector2(0, -a)]), ROUTE, 1.5)
		if m.get("racon", "") != "":
			draw_arc(q, s * 2.3, 0.0, TAU, 20, ROUTE, 1.2)
		if range_idx <= 2 and q.distance_to(c) < r * 0.9:
			draw_string(font, q + Vector2(s * 1.2, s * 0.4), Seamarks.label(m), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fs - 3), MAP_INK)


func _star(q: Vector2, s: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a := TAU * i / 10.0
		var rr := s if i % 2 == 0 else s * 0.4
		pts.append(q + Vector2(sin(a), -cos(a)) * rr)
	draw_colored_polygon(pts, col)


func clear_track() -> void:
	_track.clear()


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	_track = sh.arr(_track)
	_clutter = sh.arr(_clutter)
	_rain = sh.arr(_rain)


## レーコン: 標識の向こう側へ、モールス符号の線 (長点・短点) を放射状に描く (一回りおきに応答)
func _racon(c: Vector2, r: float, q: Vector2, code: String, range_m: float, px: float, col: Color) -> void:
	var v := q - c
	if v.length() > r or v.length() < 1.0:
		return
	var g := _glow(atan2(v.x, -v.y))
	if g <= 0.02:
		return
	var u := v.normalized()
	var unit := clampf(r * 0.025, 2.5, 8.0)
	var at := v.length() + px * 3.0
	var morse := ""
	for ch in code:
		morse += MORSE.get(ch, "") + " "
	var cl := Color(col.r, col.g, col.b, 0.3 + 0.7 * g)
	for sym in morse:
		var l := unit * (3.0 if sym == "-" else 1.0)
		if sym == " ":
			at += unit * 2.0
			continue
		if at + l > r:
			break
		draw_line(c + u * at, c + u * (at + l), cl, maxf(px * 1.6, 2.5))
		at += l + unit
