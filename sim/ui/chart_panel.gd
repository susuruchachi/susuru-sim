class_name ChartPanel
extends Control
## 海図の画面 (全画面)。地理院の淡色地図に OpenSeaMap の航路標識 (ブイ・灯台・航路) を重ね、
## 自船の位置・向き・航跡と、ほかの船 (グループ "radar_target") を描く。北が上。
## PC: ドラッグで移動、ホイールで拡大縮小。スマホ: 1 本指で移動、2 本指のピンチで拡大縮小。M キーで開閉。
## 地図を軽くタップ (クリック) するとその地点を選び、「ここから出発」で船をそこへ移せる。

## 選んだ地点 (世界の点) から出発したい
signal start_requested(p: Vector3)

const BASE_URL := "https://cyberjapandata.gsi.go.jp/xyz/pale/%d/%d/%d.png"
const BASE_URL_WORLD := "https://cyberjapandata.gsi.go.jp/xyz/std/%d/%d/%d.png"
const SEAMARK_URL := "https://tiles.openseamap.org/seamark/%d/%d/%d.png"
const ATTRIBUTION := "地図: 地理院タイル  航路標識: © OpenSeaMap contributors"
const MIN_ZOOM := 5.0
const MAX_ZOOM := 18.0
const MAX_TEX := 300

var get_ship: Callable
## 地図の真ん中 (世界の点) と倍率 (地図タイルの段、小数つき)
var center := Vector3.ZERO
var zoom := 13.0
## true: 船を真ん中に置き続ける (地図を動かすと外れる)
var follow := true

var fetcher: TileFetcher
## "b/z/x/y" / "s/z/x/y" → Texture2D (取得中は null、無ければ false)
var _tex := {}
var _order: Array[String] = []
var _track: PackedVector2Array = []
var _track_t := 0.0
var _touches := {}
var _dragging := false
var _info: Label
var _follow_btn: Button
var _redraw_t := 0.0
## 選んだ地点 (無ければ null)
var _pick = null
var _pick_bar: HBoxContainer
var _press_move := -1.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	fetcher = TileFetcher.new()
	add_child(fetcher)
	var bar := HBoxContainer.new()
	bar.position = Vector2(10, 10)
	bar.add_theme_constant_override("separation", 8)
	add_child(bar)
	var close := _button("閉じる (M)")
	close.pressed.connect(func(): visible = false)
	bar.add_child(close)
	_follow_btn = _button("船を真ん中に")
	_follow_btn.pressed.connect(func():
		follow = true
		queue_redraw())
	bar.add_child(_follow_btn)
	for d in [1.0, -1.0]:
		var zb := _button("＋" if d > 0 else "－")
		zb.custom_minimum_size = Vector2(44, 0)
		zb.pressed.connect(func(): _zoom_at(size * 0.5, d))
		bar.add_child(zb)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 15)
	_info.add_theme_color_override("font_color", Color(0.1, 0.15, 0.25))
	_info.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.9))
	_info.add_theme_constant_override("outline_size", 5)
	_info.position = Vector2(12, 58)
	add_child(_info)
	_pick_bar = HBoxContainer.new()
	_pick_bar.add_theme_constant_override("separation", 10)
	_pick_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_pick_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_pick_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_pick_bar.offset_bottom = -30
	_pick_bar.visible = false
	add_child(_pick_bar)
	var go := _button("ここから出発")
	go.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	go.pressed.connect(func():
		if _pick != null:
			visible = false
			follow = true
			start_requested.emit(_pick)
		_set_pick(null))
	_pick_bar.add_child(go)
	var no := _button("取り消し")
	no.pressed.connect(func(): _set_pick(null))
	_pick_bar.add_child(no)
	var at := Label.new()
	at.text = ATTRIBUTION
	at.add_theme_font_size_override("font_size", 11)
	at.add_theme_color_override("font_color", Color(0.2, 0.2, 0.25))
	at.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	at.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	at.grow_vertical = Control.GROW_DIRECTION_BEGIN
	at.offset_right = -6
	at.offset_bottom = -4
	add_child(at)


func _button(t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 18)
	return b


func toggle() -> void:
	visible = not visible
	if visible:
		follow = true
		queue_redraw()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		toggle()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	var s: Node3D = get_ship.call() if get_ship.is_valid() else null
	if s:
		_track_t -= delta
		if _track_t <= 0.0:
			_track_t = 2.0
			var p := Vector2(s.global_position.x, s.global_position.z)
			if _track.is_empty() or _track[_track.size() - 1].distance_to(p) > 5.0:
				_track.append(p)
				if _track.size() > 6000:
					_track = _track.slice(1000)
		if follow:
			center = s.global_position
	if not visible:
		return
	_redraw_t -= delta
	if _redraw_t <= 0.0:
		_redraw_t = 0.1
		queue_redraw()


func clear_track() -> void:
	_track.clear()


func _set_pick(p) -> void:
	_pick = p
	_pick_bar.visible = p != null
	queue_redraw()


# ---------------------------------------------------------------- 座標

func _tz() -> int:
	return clampi(int(round(zoom)), int(MIN_ZOOM), int(MAX_ZOOM))


## 画面 1 px あたりのタイルの数 (段 tz で)
func _px_per_tile() -> float:
	return 256.0 * pow(2.0, zoom - _tz())


func _to_screen(p: Vector3) -> Vector2:
	var z := _tz()
	return size * 0.5 + (Geo.tile_at(z, p) - Geo.tile_at(z, center)) * _px_per_tile()


func _to_world(sp: Vector2) -> Vector3:
	# 段 tz のタイル番号 → 世界の点 (タイルの角からの直線の補間でよい)
	var z := _tz()
	var t := Geo.tile_at(z, center) + (sp - size * 0.5) / _px_per_tile()
	var o := Geo.tile_origin(z, int(floor(t.x)), int(floor(t.y)))
	var s := Geo.tile_size(z)
	return o + Vector3((t.x - floor(t.x)) * s, 0, (t.y - floor(t.y)) * s)


# ---------------------------------------------------------------- 操作

func _gui_input(event: InputEvent) -> void:
	# 軽いタップ / クリック (ほとんど動かさずに離した) = 地点を選ぶ
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press_move = 0.0
		elif _press_move >= 0.0 and _press_move < 8.0:
			_set_pick(_to_world(event.position))
			_press_move = -1.0
		accept_event()
		return
	if event is InputEventMouseMotion and _press_move >= 0.0:
		_press_move += event.relative.length()
	if event is InputEventScreenTouch and event.pressed and _touches.size() >= 1:
		_press_move = -1.0
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_at(event.position, 0.25)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_at(event.position, -0.25)
		accept_event()
	elif event is InputEventMouseMotion and (event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT)) \
			and _touches.is_empty():
		_pan(event.relative)
		accept_event()
	elif event is InputEventScreenTouch:
		if event.pressed:
			_touches[event.index] = event.position
		else:
			_touches.erase(event.index)
		accept_event()
	elif event is InputEventScreenDrag and _touches.has(event.index):
		if _touches.size() >= 2:
			var other := -1
			for k in _touches:
				if k != event.index:
					other = k
					break
			var o: Vector2 = _touches[other]
			var before := o.distance_to(_touches[event.index])
			var after := o.distance_to(event.position)
			if before > 1.0 and after > 1.0:
				_zoom_at((o + event.position) * 0.5, log(after / before) / log(2.0))
		else:
			_pan(event.relative)
		_touches[event.index] = event.position
		accept_event()


func _pan(rel: Vector2) -> void:
	follow = false
	center = _to_world(size * 0.5 - rel)
	queue_redraw()


func _zoom_at(sp: Vector2, dz: float) -> void:
	var before := _to_world(sp)
	zoom = clampf(zoom + dz, MIN_ZOOM, MAX_ZOOM)
	if not follow:
		# 指 (カーソル) の下の点が動かないように
		center += before - _to_world(sp)
	queue_redraw()


# ---------------------------------------------------------------- 描く

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.80, 0.88, 0.95))
	var z := _tz()
	var ppt := _px_per_tile()
	var c := Geo.tile_at(z, center)
	var n := 1 << z
	var x0 := int(floor(c.x - size.x * 0.5 / ppt))
	var x1 := int(floor(c.x + size.x * 0.5 / ppt))
	var y0 := maxi(int(floor(c.y - size.y * 0.5 / ppt)), 0)
	var y1 := mini(int(floor(c.y + size.y * 0.5 / ppt)), n - 1)
	for layer in ["b", "s"]:
		for ty in range(y0, y1 + 1):
			for tx in range(x0, x1 + 1):
				var r := Rect2(size * 0.5 + (Vector2(tx, ty) - c) * ppt, Vector2(ppt, ppt))
				_draw_tile(layer, z, posmod(tx, n), ty, r)
	_draw_track()
	_draw_others()
	_draw_ship()
	if _pick != null:
		var pp := _to_screen(_pick)
		var pc := Color(0.95, 0.2, 0.6)
		draw_arc(pp, 12.0, 0.0, TAU, 24, pc, 2.5, true)
		draw_line(pp - Vector2(18, 0), pp + Vector2(18, 0), pc, 1.5)
		draw_line(pp - Vector2(0, 18), pp + Vector2(0, 18), pc, 1.5)
	_draw_scale()
	var ll := Geo.to_latlon(center)
	_info.text = "%s  %s   縮尺 1:%s" % [_fmt_lat(ll.x), _fmt_lon(ll.y), _fmt_scale()]


func _draw_tile(layer: String, z: int, x: int, y: int, r: Rect2) -> void:
	# 無ければ粗い段の画像の一部で代わりに描く
	for up in range(0, 6 if layer == "b" else 1):
		var zz := z - up
		var key := "%s/%d/%d/%d" % [layer, zz, x >> up, y >> up]
		if up == 0:
			_want(layer, zz, x, y, key)
		var t = _tex.get(key, null)
		if t is Texture2D:
			var f := 256.0 / float(1 << up)
			var src := Rect2(Vector2(x & ((1 << up) - 1), y & ((1 << up) - 1)) * f, Vector2(f, f))
			draw_texture_rect_region(t, r, src)
			return


func _want(layer: String, z: int, x: int, y: int, key: String) -> void:
	if _tex.has(key):
		return
	_tex[key] = null
	_order.append(key)
	if _order.size() > MAX_TEX:
		_tex.erase(_order.pop_front())
	var urls: Array
	if layer == "b":
		urls = [BASE_URL % [z, x, y], BASE_URL_WORLD % [z, x, y]]
	else:
		if z < 9:
			_tex[key] = false   # 航路標識は細かい段だけ
			return
		urls = [SEAMARK_URL % [z, x, y]]
	var caches := []
	for i in urls.size():
		caches.append("chart/%s%d/%d/%d/%d.png" % [layer, i, z, x, y])
	fetcher.fetch(urls, caches, func(body: PackedByteArray, _i: int):
		var img := Image.new()
		if body.size() > 0 and img.load_png_from_buffer(body) == OK:
			_tex[key] = ImageTexture.create_from_image(img)
		else:
			_tex[key] = false
		if visible:
			queue_redraw())


func _draw_track() -> void:
	if _track.size() < 2:
		return
	var pts := PackedVector2Array()
	for p in _track:
		pts.append(_to_screen(Vector3(p.x, 0, p.y)))
	var s: Node3D = get_ship.call() if get_ship.is_valid() else null
	if s:
		pts.append(_to_screen(s.global_position))
	draw_polyline(pts, Color(0.85, 0.2, 0.6, 0.85), 2.0, true)


func _draw_others() -> void:
	var s: Node3D = get_ship.call() if get_ship.is_valid() else null
	for n in get_tree().get_nodes_in_group("radar_target"):
		if not n is Node3D or n == s:
			continue
		var p := _to_screen(n.global_position)
		if Rect2(Vector2.ZERO, size).grow(20).has_point(p):
			var f: Vector3 = -n.global_basis.z
			_draw_boat(p, atan2(f.x, -f.z), Color(0.25, 0.3, 0.4), 7.0)


func _draw_ship() -> void:
	var s: Node3D = get_ship.call() if get_ship.is_valid() else null
	if s == null:
		return
	var p := _to_screen(s.global_position)
	var f: Vector3 = -s.global_basis.z
	var hdg := atan2(f.x, -f.z)
	# 針路の線 (3 分ぶん) と船首方向
	var v: Vector3 = s.linear_velocity if "linear_velocity" in s else Vector3.ZERO
	var m_per_px := Geo.tile_size(_tz()) / _px_per_tile()
	var vend := p + Vector2(v.x, v.z) * 180.0 / m_per_px
	draw_line(p, vend, Color(1.0, 0.55, 0.1), 2.0, true)
	draw_line(p, p + Vector2(sin(hdg), -cos(hdg)) * 60.0, Color(0.15, 0.4, 0.9), 1.5, true)
	_draw_boat(p, hdg, Color(0.9, 0.1, 0.1), 11.0)


func _draw_boat(p: Vector2, hdg: float, col: Color, r: float) -> void:
	var fwd := Vector2(sin(hdg), -cos(hdg))
	var side := Vector2(-fwd.y, fwd.x)
	var pts := PackedVector2Array([p + fwd * r * 1.4, p + side * r * 0.6 - fwd * r, p - side * r * 0.6 - fwd * r])
	draw_colored_polygon(pts, col)
	pts.append(pts[0])
	draw_polyline(pts, Color(1, 1, 1), 1.5, true)


func _draw_scale() -> void:
	var m_per_px := Geo.tile_size(_tz()) / _px_per_tile()
	# 画面の 1/5 くらいの切りのよい長さ (海里の目盛りも)
	var nm := 1852.0
	var steps := [0.05, 0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0]
	var want := size.x * 0.2 * m_per_px / nm
	var pick: float = steps[0]
	for st in steps:
		if st <= want:
			pick = st
	var w: float = pick * nm / m_per_px
	var o := Vector2(16, size.y - 30)
	draw_rect(Rect2(o - Vector2(4, 22), Vector2(w + 8, 30)), Color(1, 1, 1, 0.7))
	draw_line(o, o + Vector2(w, 0), Color(0.1, 0.1, 0.2), 3.0)
	for i in 3:
		draw_line(o + Vector2(w * i * 0.5, -6), o + Vector2(w * i * 0.5, 0), Color(0.1, 0.1, 0.2), 2.0)
	var f := get_theme_default_font()
	draw_string(f, o + Vector2(0, -8), "%s 海里 (%s)" % [str(pick), _fmt_m(pick * nm)], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.1, 0.2))


func _fmt_m(m: float) -> String:
	return "%d m" % int(m) if m < 1000.0 else "%.1f km" % (m / 1000.0)


func _fmt_scale() -> String:
	# 画面 1 px を 0.25 mm として
	var m_per_px := Geo.tile_size(_tz()) / _px_per_tile()
	var sc := m_per_px / 0.00025
	return str(int(round(sc / 100.0) * 100.0))


static func _fmt_lat(d: float) -> String:
	var a := absf(d)
	return "%s %d°%06.3f'" % ["N" if d >= 0 else "S", int(a), (a - floor(a)) * 60.0]


static func _fmt_lon(d: float) -> String:
	var a := absf(d)
	return "%s %d°%06.3f'" % ["E" if d >= 0 else "W", int(a), (a - floor(a)) * 60.0]
