class_name ChartPanel
extends Control
## 海図の画面 (全画面)。地理院の淡色地図に OpenSeaMap の航路標識 (ブイ・灯台・航路) を重ね、
## 自船の位置・向き・航跡と、ほかの船 (グループ "radar_target") を描く。北が上。
## PC: ドラッグで移動、ホイールで拡大縮小。スマホ: 1 本指で移動、2 本指のピンチで拡大縮小。M キーで開閉。
## ほかの船・飛行機・氷山をタップすると、名前・大きさ・針路・速さ・距離などを出す (ContactInfo)。
## 地図を軽くタップ (クリック) するとその地点を選び、「ここから出発」で船をそこへ移せる。
## 「ここに船を出す」で選んだ地点にほかの船を出し、押した船には、ついて来る・並んで走るなどの指示ができる (ChartShips)。
## 「水深」: 海底の深さ (Bathymetry の格子) を段彩 + 等深線で重ね、選んだ地点・マウスの下の水深を出す。

## 選んだ地点 (世界の点) から出発したい
signal start_requested(p: Vector3)
## 選んだ地点へ自動航行したい
signal autopilot_requested(p: Vector3)
## 岸壁に着ける側: 0 = おまかせ、1 = 右舷付け、-1 = 左舷付け
var berth_side := 0

const BASE_URL := "https://cyberjapandata.gsi.go.jp/xyz/pale/%d/%d/%d.png"
const BASE_URL_WORLD := "https://cyberjapandata.gsi.go.jp/xyz/std/%d/%d/%d.png"
## 日本の外 (地理院タイルが細かい段で無いところ) は Esri World Street Map を使う (キー不要、JPEG、並びは z/y/x)
## (CARTO はキーが要るようになり「API KEY REQUIRED」の絵が返ってきた)
const BASE_URL_OSM := "https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/%d/%d/%d"
const SEAMARK_URL := "https://tiles.openseamap.org/seamark/%d/%d/%d.png"
const ATTRIBUTION := "地図: 地理院タイル  航路標識: © OpenSeaMap contributors, 海しる (海上保安庁)"
const ATTRIBUTION_OSM := "地図: Esri, HERE, Garmin, © OpenStreetMap contributors  航路標識: © OpenSeaMap contributors"
## これより広域の段では、日本も Esri の地図にそろえる (地理院の淡色地図は段 5 から。日本だけ絵柄が違うのも避ける)
const WORLD_MAP_Z := 6
const MAX_ZOOM := 18.0
const BACK := Color(0.80, 0.88, 0.95)   # 地図の無い所の色
const NET_MESH_ZOOM := 6.0              # これより広域では航路網を 1 つの網 (メッシュ) で描く
const MAX_TEX := 300
## 等深線の深さ [m] (この間を同じ色で塗る)
const DEPTH_STEPS: Array[float] = [2.0, 5.0, 10.0, 20.0, 30.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 4000.0]
const BATHY_Z := 12
const DEPTH_MIN_ZOOM := 9.0      # これより広域では水深を描かない (タイルが多すぎる)
const DEPTH_FETCH_MAX := 40      # 1 画面で新しく取りにいく水深タイルの上限

var bathy: Bathymetry
## 航路標識 (名前の表示とタップで選ぶのに使う)
var seamarks: Seamarks
## タップで選んだ標識 (null = なし)
var _sel = null
## タップで選んだほかの船など (null = なし。船が消えると無効になるので型を付けない)
var _boat = null
const BOAT_TAP := 26.0
## これより拡大すると全部の標識の名前を出す
const NAME_ZOOM := 15.0
var show_depth := true
## 雨雲 (Weather の RainField) の重ね描き
var rain: RainField:
	set(v):
		rain = v
		_rain_map.field = v
		_rain_map.restart()
var show_rain := false
var _rain_map := RainMap.new()
var _dtex := {}                  # "x/y" → ImageTexture (false = 描く物なし)
var _dqueue: Array[Vector2i] = []
var _hover = null
## ほかの船・保存した船・自動操船 (船を出す、指示する、追いかける)
var traffic: Traffic
var fleet: SavedFleet
var autopilot: Autopilot
## 船に乗っていて、ついて来させたり追いかけたりできるか
var can_order: Callable
var orders: ChartShips
## 左上に少しの間出す知らせ
var _say := ""
var _say_t := 0.0
var _pick_depth: Label

var get_ship: Callable
## 海図で表せない所にいるとき、代わりに星図を開く (開いたら true)
var divert: Callable
## 地球の近くの宇宙船から、星図を見る
var star_btn: Button
## 自動航行でこれから通る道 (世界の x,z の点の列) を返す
var get_route: Callable
## 地図の真ん中 (世界の点) と倍率 (地図タイルの段、小数つき)
var center := Vector3.ZERO
var zoom := 13.0
## true: 船を真ん中に置き続ける (地図を動かすと外れる)
var follow := true

var fetcher: TileFetcher
## 航路標識 (OpenSeaMap は遅い) は別に取る。地図の順番待ちを邪魔しない
var _sfetcher: TileFetcher
## 最後に描いた画面のタイル範囲 (この段)。もう見ていないタイルは取りに行かない
var _view_z := -1
var _view := Rect2i()
## "b/z/x/y" / "s/z/x/y" → Texture2D (取得中は null、無ければ false)
var _tex := {}
var _net_mesh: ArrayMesh
var _order: Array[String] = []
var _track: PackedVector2Array = []
var _track_t := 0.0
var _touches := {}
var _dragging := false
var _info: Label
var _attr: Label
var _follow_btn: Button
var _redraw_t := 0.0
## 選んだ地点 (無ければ null)
var _pick = null
var _pick_bar: HBoxContainer
var _press_move := -1.0
var _bar: HBoxContainer


## 上の段を、窓のボタンなどに隠れない高さに置く
func fit_top() -> void:
	_bar.position.y = 10 + UiScale.top
	_info.position.y = 58 + UiScale.top


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	fetcher = TileFetcher.new()
	fetcher.newest_first = true
	fetcher.max_parallel = 8
	add_child(fetcher)
	_sfetcher = TileFetcher.new()
	_sfetcher.newest_first = true
	_sfetcher.max_parallel = 4
	add_child(_sfetcher)
	var bar := HBoxContainer.new()
	bar.position = Vector2(10, 10)
	_bar = bar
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
	var db := _button("水深")
	db.toggle_mode = true
	db.button_pressed = show_depth
	db.toggled.connect(func(on: bool):
		show_depth = on
		queue_redraw())
	bar.add_child(db)
	var rb := _button("雨雲")
	rb.toggle_mode = true
	rb.toggled.connect(func(on: bool):
		show_rain = on
		queue_redraw())
	bar.add_child(rb)
	for d in [1.0, -1.0]:
		var zb := _button("＋" if d > 0 else "－")
		zb.custom_minimum_size = Vector2(44, 0)
		zb.pressed.connect(func(): _zoom_at(size * 0.5, d))
		bar.add_child(zb)
	star_btn = _button("星図")
	star_btn.visible = false
	bar.add_child(star_btn)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 15)
	_info.add_theme_color_override("font_color", Color(0.1, 0.15, 0.25))
	_info.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.9))
	_info.add_theme_constant_override("outline_size", 5)
	_info.position = Vector2(12, 58)
	add_child(_info)
	add_to_group(UiScale.TOP_GROUP)
	fit_top()
	_pick_bar = HBoxContainer.new()
	_pick_bar.add_theme_constant_override("separation", 10)
	_pick_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_pick_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_pick_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_pick_bar.offset_bottom = -30
	_pick_bar.visible = false
	add_child(_pick_bar)
	_pick_depth = Label.new()
	_pick_depth.add_theme_font_size_override("font_size", 18)
	_pick_depth.add_theme_color_override("font_color", Color(0.05, 0.1, 0.3))
	_pick_depth.add_theme_color_override("font_outline_color", Color(1, 1, 1, 0.95))
	_pick_depth.add_theme_constant_override("outline_size", 6)
	_pick_bar.add_child(_pick_depth)
	var go := _button("ここから出発")
	go.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	go.pressed.connect(func():
		if _pick != null:
			visible = false
			follow = true
			start_requested.emit(_pick)
		_set_pick(null))
	_pick_bar.add_child(go)
	# 岸壁に着ける側 (押すたびに おまかせ → 右舷付け → 左舷付け)。埠頭の上をタップすると、その岸壁へ
	var side := _button("着け方: おまかせ")
	side.pressed.connect(func():
		berth_side = 1 if berth_side == 0 else (-1 if berth_side == 1 else 0)
		side.text = "着け方: " + ["左舷付け", "おまかせ", "右舷付け"][berth_side + 1])
	_pick_bar.add_child(side)
	var ap := _button("ここへ自動航行")
	ap.add_theme_color_override("font_color", Color(0.0, 0.85, 0.7))
	ap.pressed.connect(func():
		if _pick != null:
			visible = false
			follow = true
			autopilot_requested.emit(_pick)
		_set_pick(null))
	_pick_bar.add_child(ap)
	if traffic:
		var put := _button("ここに船を出す")
		put.add_theme_color_override("font_color", Color(0.55, 0.8, 1.0))
		put.pressed.connect(func():
			if _pick != null:
				orders.open(_pick))
		_pick_bar.add_child(put)
		orders = ChartShips.new()
		orders.chart = self
		add_child(orders)
	var no := _button("取り消し")
	no.pressed.connect(func(): _set_pick(null))
	_pick_bar.add_child(no)
	var at := Label.new()
	_attr = at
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


## 左上に知らせを出す
func say(t: String, sec := 7.0) -> void:
	_say = t
	_say_t = sec
	queue_redraw()


func toggle() -> void:
	if not visible and divert.is_valid() and divert.call():
		return
	visible = not visible
	if visible:
		follow = true
		queue_redraw()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		toggle()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if seamarks != null:
		seamarks.focus = center if visible and zoom >= 11.0 else null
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
	_fit_center()
	_say_t -= delta
	# 水深の色の画像は 1 フレームに 1 枚だけ作る (PC の CPU が弱いので)
	if not _dqueue.is_empty():
		var k: Vector2i = _dqueue.pop_front()
		_build_depth(k.x, k.y)
		queue_redraw()
	if show_rain and rain != null and s and _rain_map.advance(delta, Vector2(s.global_position.x, s.global_position.z)):
		queue_redraw()
	if _pick != null:
		_pick_depth.text = _depth_str(_pick)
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
	return clampi(int(round(zoom)), 0, int(MAX_ZOOM))


## いちばん広域の倍率: 世界地図 (正方形) がちょうど画面の短い側に収まる
func _min_zoom() -> float:
	return clampf(log(maxf(minf(size.x, size.y), 1.0) / 256.0) / log(2.0), 0.0, MAX_ZOOM)


## 地図の真ん中を世界地図の中に直す: 東西は一周の中へ、南北は地図の端より外が見えないように
func _fit_center() -> void:
	zoom = maxf(zoom, _min_zoom())
	var z := _tz()
	var n := float(1 << z)
	var t := Geo.tile_at(z, center)
	var half := minf(size.y * 0.5 / _px_per_tile(), n * 0.5)
	var y := clampf(t.y, half, n - half)
	if y != t.y or t.x < 0.0 or t.x >= n:
		center = _tile_to_world(z, Vector2(t.x, y))


## 段 z のタイルの番号 (小数つき) → 世界の点。東西は原点に近い側の一周に直す
static func _tile_to_world(z: int, t: Vector2) -> Vector3:
	var o := Geo.tile_origin(z, int(floor(t.x)), int(floor(t.y)))
	var s := Geo.tile_size(z)
	var half := 0.5 * s * float(1 << z)
	return Vector3(wrapf(o.x + (t.x - floor(t.x)) * s, -half, half), 0.0, o.z + (t.y - floor(t.y)) * s)


## 画面の点が世界地図の上か (世界全体を出しているときは、地図の外の余白がある)
func _on_map(sp: Vector2) -> bool:
	var z := _tz()
	var n := float(1 << z)
	var d := (sp - size * 0.5) / _px_per_tile()
	var y := Geo.tile_at(z, center).y + d.y
	return absf(d.x) <= n * 0.5 and y >= 0.0 and y <= n


## 画面 1 px の長さ [m] (地図の真ん中の緯度で)
func _m_per_px() -> float:
	return Geo.WORLD / float(1 << _tz()) * cos(deg_to_rad(Geo.to_latlon(center).x)) / _px_per_tile()


## 画面 1 px あたりのタイルの数 (段 tz で)
func _px_per_tile() -> float:
	return 256.0 * pow(2.0, zoom - _tz())


func _to_screen(p: Vector3) -> Vector2:
	var z := _tz()
	var d := Geo.tile_at(z, p) - Geo.tile_at(z, center)
	# 地球を一周する向きのうち近い方 (日付変更線の向こうも続けて描く)
	var half := 0.5 * float(1 << z)
	d.x = wrapf(d.x, -half, half)
	return size * 0.5 + d * _px_per_tile()


## 画面の線 a → b が地球の裏側で折り返しているか (描くと画面を横切ってしまう)
func _wraps(a: Vector2, b: Vector2) -> bool:
	return absf(a.x - b.x) > 0.5 * float(1 << _tz()) * _px_per_tile()


func _to_world(sp: Vector2) -> Vector3:
	var z := _tz()
	return _tile_to_world(z, Geo.tile_at(z, center) + (sp - size * 0.5) / _px_per_tile())


# ---------------------------------------------------------------- 操作

func _gui_input(event: InputEvent) -> void:
	# 軽いタップ / クリック (ほとんど動かさずに離した) = 地点を選ぶ
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press_move = 0.0
		elif _press_move >= 0.0 and _press_move < 8.0:
			_hover = null
			# ほかの船・記号 (ブイ・灯台・港など) の上なら説明を出す。それ以外は地点を選ぶ
			_boat = _boat_at(event.position)
			_sel = _mark_at(event.position) if _boat == null else null
			if _sel != null or _boat != null:
				_set_pick(null)
			elif _on_map(event.position):
				_set_pick(_to_world(event.position))
			_press_move = -1.0
		accept_event()
		return
	if event is InputEventMouseMotion and _touches.is_empty():
		_hover = _to_world(event.position) if _on_map(event.position) else null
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
	_fit_center()
	queue_redraw()


func _zoom_at(sp: Vector2, dz: float) -> void:
	var before := _to_world(sp)
	zoom = clampf(zoom + dz, _min_zoom(), MAX_ZOOM)
	if not follow:
		# 指 (カーソル) の下の点が動かないように
		center += before - _to_world(sp)
	_fit_center()
	queue_redraw()


# ---------------------------------------------------------------- 描く

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACK)
	var z := _tz()
	var ppt := _px_per_tile()
	var c := Geo.tile_at(z, center)
	var n := 1 << z
	var x0 := int(floor(c.x - size.x * 0.5 / ppt))
	var x1 := int(floor(c.x + size.x * 0.5 / ppt))
	var y0 := maxi(int(floor(c.y - size.y * 0.5 / ppt)), 0)
	var y1 := mini(int(floor(c.y + size.y * 0.5 / ppt)), n - 1)
	# 世界の一周分より広い画面では、同じ所を二度描かない (航路や船も真ん中から ±半周の所に 1 つだけ描く)
	var west := c.x - n * 0.5
	var east := c.x + n * 0.5
	x0 = maxi(x0, int(floor(west)))
	x1 = mini(x1, int(ceil(east)) - 1)
	_view_z = z
	_view = Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)
	for layer in ["b", "s"]:
		for ty in range(y0, y1 + 1):
			for tx in range(x0, x1 + 1):
				var r := Rect2(size * 0.5 + (Vector2(tx, ty) - c) * ppt, Vector2(ppt, ppt))
				_draw_tile(layer, z, posmod(tx, n), ty, r,
						clampf(west - tx, 0.0, 1.0), clampf(east - tx, 0.0, 1.0))
		if layer == "b" and show_depth and bathy != null and zoom >= DEPTH_MIN_ZOOM:
			_draw_depth(c, ppt, z)
	_draw_shelves()
	if show_rain:
		_draw_rain()
	_draw_routes()
	_draw_msil_marks()
	_draw_mark_names()
	_draw_track()
	_draw_route()
	_draw_others()
	_draw_ship()
	_draw_boat_info()
	if _pick != null:
		var pp := _to_screen(_pick)
		var pc := Color(0.95, 0.2, 0.6)
		draw_arc(pp, 12.0, 0.0, TAU, 24, pc, 2.5, true)
		draw_line(pp - Vector2(18, 0), pp + Vector2(18, 0), pc, 1.5)
		draw_line(pp - Vector2(0, 18), pp + Vector2(0, 18), pc, 1.5)
	_draw_scale()
	if show_rain:
		_draw_rain_legend()
	var ll := Geo.to_latlon(center)
	_info.text = "%s  %s   縮尺 1:%s" % [_fmt_lat(ll.x), _fmt_lon(ll.y), _fmt_scale()]
	var jp := ll.y > 122.0 and ll.y < 154.0 and ll.x > 20.0 and ll.x < 46.5
	_attr.text = ATTRIBUTION if jp and z >= WORLD_MAP_Z else ATTRIBUTION_OSM
	if show_depth and bathy != null:
		if zoom < DEPTH_MIN_ZOOM:
			_info.text += "\n水深: 拡大すると表示"
		else:
			if _hover != null:
				_info.text += "\nカーソルの所  " + _depth_str(_hover)
			_draw_depth_legend()
	if _say_t > 0.0:
		_info.text += "\n" + _say


# ---------------------------------------------------------------- 航路標識の名前

## 航路 (分離通航帯・推薦航路など) を線で描く。OpenSeaMap の画像は大きく拡大すると航路の線が描かれていない
func _draw_routes() -> void:
	_draw_sea_routes()
	if seamarks == null or zoom < 9.0:
		return
	var col := Color(0.85, 0.1, 0.7)
	var view := Rect2(Vector2.ZERO, size).grow(200.0)
	for rt in seamarks.all_marks()[1]:
		var pts := PackedVector2Array()
		var any := false
		for q: Vector2 in rt.pts:
			var sp := _to_screen(Vector3(q.x, 0.0, q.y))
			pts.append(sp)
			any = any or view.has_point(sp)
		if not any and pts.size() > 1 and not view.intersects(_bounds(pts)):
			continue
		var ty: String = rt.type
		if ty == "separation_zone" and pts.size() >= 3 and Geometry2D.triangulate_polygon(pts).size() > 0:
			draw_colored_polygon(pts, Color(col.r, col.g, col.b, 0.15))
		if ty in ["separation_boundary", "fairway", "navigation_line"]:
			for i in pts.size() - 1:
				draw_dashed_line(pts[i], pts[i + 1], col, 2.0, 10.0)
		else:
			draw_polyline(pts, col * Color(1, 1, 1, 0.8), 3.0 if ty in ["separation_line", "separation_zone"] else 2.0)


## アプリに入れてある航路 (SeaRoutes): 世界の航路網は細い線、決まった航路と港への道は橙の線
func _draw_sea_routes() -> void:
	var view := Rect2(Vector2.ZERO, size).grow(100.0)
	if zoom < NET_MESH_ZOOM:
		_draw_net_mesh()
		return
	for n in SeaRoutes.net():
		var b: Rect2 = n.box
		var a := _to_screen(Vector3(b.position.x, 0.0, b.position.y))
		var c := _to_screen(Vector3(b.end.x, 0.0, b.end.y))
		# c が a の西 = 画面の裏側の折り返しをまたぐ線。箱では見分けられないので描く
		if c.x >= a.x and not view.intersects(Rect2(a, Vector2.ZERO).expand(c)):
			continue
		_poly_world(n.pts, Color(0.2, 0.5, 0.9, 0.55), 1.5)
	if zoom < 8.0:
		return
	for l in SeaRoutes.lanes():
		_poly_world(l.pts, Color(1.0, 0.55, 0.1, 0.85), 2.5)


## 広域の航路網: 3 万点を毎回直すと重い (PC で 0.1 秒) ので、一度だけ作った網をまとめて拡大・移動して描く
func _draw_net_mesh() -> void:
	if _net_mesh == null:
		_net_mesh = SeaRoutes.net_mesh()
	var w := 256.0 * pow(2.0, zoom)   # 世界の一周の幅 [px]
	var o := size * 0.5 - Geo.tile_at(0, center) * w
	# 世界全体を出すと線がこみ合うので、広域ほど薄くする
	var col := Color(0.2, 0.5, 0.9, lerpf(0.55, 0.25, smoothstep(5.0, 2.5, zoom)))
	for i in [-1.0, 0.0, 1.0]:
		draw_mesh(_net_mesh, null, Transform2D(Vector2(w, 0.0), Vector2(0.0, w), o + Vector2(w * i, 0.0)), col)
	# 世界の一周分より外 (地図の無い余白) にはみ出した線を消す
	var side := (size.x - w) * 0.5
	if side > 0.0:
		draw_rect(Rect2(0.0, 0.0, side, size.y), BACK)
		draw_rect(Rect2(size.x - side, 0.0, side, size.y), BACK)


func _poly_world(w: PackedVector2Array, col: Color, width: float, smooth := false) -> void:
	var pts := PackedVector2Array()
	for q in w:
		var sp := _to_screen(Vector3(q.x, 0.0, q.y))
		if not pts.is_empty() and _wraps(pts[-1], sp):
			if pts.size() > 1:
				draw_polyline(pts, col, width, smooth)
			pts = PackedVector2Array()
		pts.append(sp)
	if pts.size() > 1:
		draw_polyline(pts, col, width, smooth)


static func _bounds(pts: PackedVector2Array) -> Rect2:
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	return r


## 画面の点に一番近い標識 (24 px 以内)
func _mark_at(sp: Vector2):
	# 広域では標識の絵を出していない (一帯の標識が全部 24 px に入ってしまい、地点を選べない)
	if seamarks == null or zoom < 9.0:
		return null
	var best = null
	var bd := 24.0
	for m in seamarks.all_marks()[0]:
		var d := _to_screen(Vector3(m.pos.x, 0.0, m.pos.y)).distance_to(sp)
		if d < bd:
			bd = d
			best = m
	return best


## 海しる (海上保安庁) から足した標識は OpenSeaMap の画像に無いので、記号をここで描く
func _draw_msil_marks() -> void:
	if seamarks == null or zoom < 11.0:
		return
	var s := clampf((zoom - 10.0) * 2.5, 3.0, 9.0)
	var rect := Rect2(Vector2(-20, -20), size + Vector2(40, 40))
	var ink := Color(0.1, 0.1, 0.1)
	var lit := Color(0.9, 0.1, 0.75, 0.75)
	for m in seamarks.all_marks()[0]:
		if not m.get("msil", false) or m.kind == "other" or (m.get("no_shape", false) and zoom < 15.0):
			continue
		var q := _to_screen(Vector3(m.pos.x, 0.0, m.pos.y))
		if not rect.has_point(q):
			continue
		if m.kind == "lighthouse" or m.kind == "light":
			draw_circle(q, s * 1.1, Color(0.9, 0.1, 0.75, 0.35))
			var pts := PackedVector2Array()
			for i in 10:
				var a := TAU * i / 10.0
				pts.append(q + Vector2(sin(a), -cos(a)) * (s * 1.3 if i % 2 == 0 else s * 0.5))
			draw_colored_polygon(pts, ink)
		elif m.kind == "beacon":
			draw_line(q, q + Vector2(0, -s * 2.2), ink, 1.5)
			draw_circle(q, s * 0.45, ink)
			if m.has("light"):
				draw_circle(q + Vector2(s * 0.6, -s * 1.6), s * 0.6, lit)
		else:
			var dm := PackedVector2Array([q + Vector2(0, -s * 1.4), q + Vector2(s * 0.7, 0), q + Vector2(0, s * 0.4), q + Vector2(-s * 0.7, 0)])
			draw_colored_polygon(dm, Seamarks.chart_colour(m))
			draw_polyline(dm + PackedVector2Array([dm[0]]), ink, 1.0)
			if m.has("light"):
				draw_circle(q + Vector2(s * 0.7, -s * 1.1), s * 0.55, lit)


func _draw_mark_names() -> void:
	if seamarks == null:
		return
	var font := get_theme_default_font()
	var fs := 13
	var rect := Rect2(Vector2(-50, -20), size + Vector2(100, 40))
	if zoom >= NAME_ZOOM:
		for m in seamarks.all_marks()[0]:
			if m == _sel:
				continue
			var q := _to_screen(Vector3(m.pos.x, 0.0, m.pos.y))
			if rect.has_point(q):
				var t := Seamarks.label(m)
				# 記号の下の中央 (OpenSeaMap の画像の灯質の文字は右に出るので重ならないよう)
				var at := q + Vector2(-font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x * 0.5, 22)
				draw_string_outline(font, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(1, 1, 1, 0.9))
				draw_string(font, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.15, 0.1, 0.35))
	if _sel != null:
		var q := _to_screen(Vector3(_sel.pos.x, 0.0, _sel.pos.y))
		var lines := [Seamarks.label(_sel)]
		lines.append_array(Seamarks.describe(_sel).split("\n"))
		if lines.size() > 1 and lines[1] == lines[0]:
			lines.remove_at(1)
		_info_box(q, lines, Color(0.9, 0.1, 0.6))


## 画面の点 q の物を丸で囲み、そばに説明の箱を出す
func _info_box(q: Vector2, lines: Array, ring: Color) -> void:
	var font := get_theme_default_font()
	var fs := 13
	var w := 0.0
	for i in lines.size():
		w = maxf(w, font.get_string_size(lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs + 3 if i == 0 else fs + 1).x)
	var h := lines.size() * (fs + 7) + 8
	var box := Rect2(q + Vector2(14, -h - 6), Vector2(w + 16, h))
	box.position.x = clampf(box.position.x, 4, maxf(size.x - box.size.x - 4, 4))
	box.position.y = clampf(box.position.y, 4, maxf(size.y - box.size.y - 4, 4))
	draw_arc(q, 13.0, 0.0, TAU, 24, ring, 2.5, true)
	draw_rect(box, Color(1, 1, 1, 0.93))
	draw_rect(box, Color(0.3, 0.2, 0.5), false, 1.5)
	for i in lines.size():
		draw_string(font, box.position + Vector2(8, 4 + (i + 1) * (fs + 7) - 4), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs + 3 if i == 0 else fs + 1, Color(0.1, 0.1, 0.2))


# ---------------------------------------------------------------- 水深

func _depth_str(p: Vector3) -> String:
	if bathy == null:
		return ""
	var ll := Geo.to_latlon(p)
	if IceShelf.inside(ll.x, ll.y):
		return "棚氷 (船は入れません)"
	var e := bathy.elevation_at(p)
	if is_nan(e):
		return "水深 取得中"
	if e > -1.0:
		return "水深 — (陸か岸のすぐそば)"
	return "水深 %.0f m" % -e if e < -20.0 else "水深 %.1f m" % -e


static func _band(d: float) -> int:
	var b := 0
	for s in DEPTH_STEPS:
		if d >= s:
			b += 1
	return b


static func _band_color(b: int) -> Color:
	# 浅い = 明るい水色, 深い = 濃い紺 (海図の段彩のように)
	var t := float(b) / float(DEPTH_STEPS.size())
	return Color(0.78, 0.93, 1.0).lerp(Color(0.05, 0.16, 0.45), pow(t, 0.8))


## 南極の棚氷: 地図では海の色だが、船は入れない。白い氷の色で塗り、縁に線を引く
func _draw_shelves() -> void:
	var z := _tz()
	var n := float(1 << z)
	var ppt := _px_per_tile()
	var c := Geo.tile_at(z, center)
	if c.y + size.y * 0.5 / ppt < 0.7096 * n:
		return
	var font := get_theme_default_font()
	var names := {}
	for e in IceShelf.list():
		IceShelf.shape(e)
		var d: Vector2 = e.at * n - c
		d.x = wrapf(d.x, -0.5 * n, 0.5 * n)
		var p := size * 0.5 + d * ppt
		var half: Vector2 = e.half * n * ppt
		if not Rect2(Vector2.ZERO, size).intersects(Rect2(p - half, half * 2.0)):
			continue
		draw_set_transform(p, 0.0, Vector2.ONE * n * ppt)
		draw_mesh(e.mesh, null, Transform2D.IDENTITY, Color(0.86, 0.88, 0.93))
		draw_mesh(e.line, null, Transform2D.IDENTITY, Color(0.35, 0.42, 0.6))
		draw_set_transform(Vector2.ZERO)
		if half.x > 70.0 and half.y > 14.0 and not names.has(e.name):
			names[e.name] = [p, half, e]
	for k: String in names:
		var t := k + " (船は入れない)"
		var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		# 画面からはみ出す大きな棚氷では、見えている部分の真ん中に近い棚氷の上に
		var vis := Rect2(names[k][0] - names[k][1], names[k][1] * 2.0).intersection(Rect2(Vector2.ZERO, size))
		var best := Vector2.INF
		var far := INF
		for i in 49:
			var q := vis.position + vis.size * Vector2(i % 7 + 1, floori(i / 7.0) + 1) / 8.0
			var far_q := q.distance_squared_to(vis.get_center())
			if far_q < far and [-0.5, 0.0, 0.5].all(func(f: float) -> bool:
					var o: Vector2 = names[k][2].at + (q + Vector2(f * w, 0.0) - names[k][0]) / (n * ppt)
					return IceShelf.inside(rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * o.y)))), o.x * 360.0 - 180.0)):
				best = q
				far = far_q
		if best == Vector2.INF:
			continue
		draw_string(font, best + Vector2(-0.5 * w, 5.0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.25, 0.32, 0.5))


func _draw_depth(c: Vector2, ppt: float, z: int) -> void:
	var f := pow(2.0, z - BATHY_Z)   # 水深タイル 1 枚 = 地図のタイル f 枚分
	var s := ppt * f
	var b0 := ((c - size * 0.5 / ppt) / f).floor()
	var b1 := ((c + size * 0.5 / ppt) / f).floor()
	var n := 1 << BATHY_Z
	var allow_fetch := (b1.x - b0.x + 1) * (b1.y - b0.y + 1) <= DEPTH_FETCH_MAX
	for by in range(maxi(int(b0.y), 0), mini(int(b1.y), n - 1) + 1):
		for bx in range(int(b0.x), int(b1.x) + 1):
			var x := posmod(bx, n)
			var key := "%d/%d" % [x, by]
			var t = _dtex.get(key, null)
			if t == null:
				var r := bathy.tile(x, by, allow_fetch)
				var st: int = r.get("state", 0)
				if st == 2:
					_dtex[key] = false
					_dqueue.append(Vector2i(x, by))
				elif st == 3:
					_dtex[key] = false
				continue
			if t is Texture2D:
				draw_texture_rect(t, Rect2(size * 0.5 + (Vector2(bx, by) * f - c) * ppt, Vector2(s, s)), false)


## 水深タイルを段彩 + 等深線の画像にする (格子を 2 倍に滑らかに広げてから)
func _build_depth(x: int, y: int) -> void:
	var r := bathy.tile(x, y, false)
	if r.get("state", 0) != 2:
		return
	var w: int = r.w
	var h: int = r.h
	var src := Image.create_from_data(w, h, false, Image.FORMAT_RF, (r.data as PackedFloat32Array).to_byte_array())
	var W := w * 2
	var H := h * 2
	src.resize(W, H, Image.INTERPOLATE_BILINEAR)
	var d := src.get_data().to_float32_array()
	var bands := PackedByteArray()
	bands.resize(W * H)
	var any := false
	for i in W * H:
		var dep := -d[i]
		if dep < 1.0:
			bands[i] = 255
		else:
			bands[i] = _band(dep)
			any = true
	if not any:
		return
	var cols: Array[Color] = []
	for b in DEPTH_STEPS.size() + 1:
		cols.append(_band_color(b))
	var line := Color(0.1, 0.25, 0.55, 0.85)
	var px := PackedByteArray()
	px.resize(W * H * 4)
	for j in H:
		for i in W:
			var k := j * W + i
			var b := bands[k]
			if b == 255:
				continue
			var col: Color = cols[b]
			col.a = 0.6
			# 右か下の隣と段が違えば等深線
			if (i + 1 < W and bands[k + 1] != b and bands[k + 1] != 255) or (j + 1 < H and bands[k + W] != b and bands[k + W] != 255):
				col = line
			px[k * 4] = int(col.r * 255.0)
			px[k * 4 + 1] = int(col.g * 255.0)
			px[k * 4 + 2] = int(col.b * 255.0)
			px[k * 4 + 3] = int(col.a * 255.0)
	_dtex["%d/%d" % [x, y]] = ImageTexture.create_from_image(Image.create_from_data(W, H, false, Image.FORMAT_RGBA8, px))


func _draw_depth_legend() -> void:
	var font := get_theme_default_font()
	var p := Vector2(12, size.y - 64 - 18 * (DEPTH_STEPS.size() + 1))
	draw_rect(Rect2(p - Vector2(4, 18), Vector2(96, 18 * (DEPTH_STEPS.size() + 2) + 4)), Color(1, 1, 1, 0.75))
	draw_string(font, p, "水深 [m]", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.15, 0.3))
	for b in DEPTH_STEPS.size() + 1:
		var q := p + Vector2(0, 18 * (b + 1))
		var col := _band_color(b)
		col.a = 0.8
		draw_rect(Rect2(q + Vector2(0, -12), Vector2(22, 14)), col)
		var lo := 1.0 if b == 0 else DEPTH_STEPS[b - 1]
		var t := ("%.0f - %.0f" % [lo, DEPTH_STEPS[b]]) if b < DEPTH_STEPS.size() else ("%.0f -" % lo)
		draw_string(font, q + Vector2(28, 0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.1, 0.15, 0.3))


## u0, u1: タイルの東西のうち描く範囲 (0〜1)
func _draw_tile(layer: String, z: int, x: int, y: int, r: Rect2, u0 := 0.0, u1 := 1.0) -> void:
	var t := tile_tex(layer, z, x, y)
	if t.is_empty() or u1 <= u0:
		return
	var src: Rect2 = t[1]
	draw_texture_rect_region(t[0], Rect2(r.position.x + r.size.x * u0, r.position.y, r.size.x * (u1 - u0), r.size.y),
		Rect2(src.position.x + src.size.x * u0, src.position.y, src.size.x * (u1 - u0), src.size.y))


## タイルの画像 [Texture2D, 使う範囲] (無ければ取りに行き、粗い段の画像の一部で代わりにする。何も無ければ [])。
## layer "b" = 地図、"s" = OpenSeaMap の航路標識。計器 (NavDisplay) の海図表示でも使う
func tile_tex(layer: String, z: int, x: int, y: int) -> Array:
	for up in range(0, mini(6, z + 1) if layer == "b" else 1):
		var zz := z - up
		var key := "%s/%d/%d/%d" % [layer, zz, x >> up, y >> up]
		if up == 0:
			_want(layer, zz, x, y, key)
			# 3 段粗い 1 枚 (64 枚分の広さ) を先に取って、細かいのが来るまでの空白を埋める
			if layer == "b" and z >= 3:
				_want(layer, z - 3, x >> 3, y >> 3, "%s/%d/%d/%d" % [layer, z - 3, x >> 3, y >> 3])
		var t = _tex.get(key, null)
		if t is Texture2D:
			var f := 256.0 / float(1 << up)
			return [t, Rect2(Vector2(x & ((1 << up) - 1), y & ((1 << up) - 1)) * f, Vector2(f, f))]
	return []


func _want(layer: String, z: int, x: int, y: int, key: String) -> void:
	if _tex.has(key):
		return
	_tex[key] = null
	_order.append(key)
	if _order.size() > MAX_TEX:
		_tex.erase(_order.pop_front())
	var urls: Array
	if layer == "b":
		if z >= WORLD_MAP_Z and _tile_in_japan(z, x, y):
			urls = [BASE_URL % [z, x, y], BASE_URL_WORLD % [z, x, y], BASE_URL_OSM % [z, y, x]]
		else:
			urls = [BASE_URL_OSM % [z, y, x]]
	else:
		if z < 9:
			_tex[key] = false   # 航路標識は細かい段だけ
			return
		urls = [SEAMARK_URL % [z, x, y]]
	var caches := []
	for i in urls.size():
		# Esri は地理院と別の場所に保存 (番号が同じでも混ざらない。bo は昔の CARTO で使わない)
		var sub: String = "be" if urls[i] == BASE_URL_OSM % [z, y, x] else "%s%d" % [layer, i]
		caches.append("chart/%s/%d/%d/%d.png" % [sub, z, x, y])
	var f := fetcher if layer == "b" else _sfetcher
	f.fetch(urls, caches, func(body: PackedByteArray, _i: int):
		var img := Image.new()
		if body.size() > 0 and (img.load_png_from_buffer(body) == OK or img.load_jpg_from_buffer(body) == OK):
			_tex[key] = ImageTexture.create_from_image(img)
		else:
			_tex[key] = false
		if visible:
			queue_redraw(),
		20.0, _still_wanted.bind(z, x, y), func():
			# 捨てたら、また見たときに頼み直せるように忘れる
			if _tex.get(key, 0) == null:
				_tex.erase(key)
				_order.erase(key))


## 今の画面 (とその 1 枚外側) に入っている段・場所のタイルか。海図を閉じている間 (計器の表示) は全部取る
func _still_wanted(z: int, x: int, y: int) -> bool:
	if not visible or _view_z < 0:
		return true
	var d := _view_z - z
	if d < 0 or d > 3:
		return false
	var n := 1 << z
	var r := Rect2i(_view.position.x >> d, _view.position.y >> d, (_view.size.x >> d) + 2, (_view.size.y >> d) + 2).grow(1)
	return r.has_point(Vector2i(x, y)) or r.has_point(Vector2i(x + n, y)) or r.has_point(Vector2i(x - n, y))


## 地理院タイル (淡色・標準の細かい段) があるのは日本のまわりだけ。外では 404 になって何も出なかった
static func _tile_in_japan(z: int, x: int, y: int) -> bool:
	var n := float(1 << z)
	var lon := (x + 0.5) / n * 360.0 - 180.0
	var lat := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (y + 0.5) / n))))
	return lon > 122.0 and lon < 154.0 and lat > 20.0 and lat < 46.5


func _draw_rain() -> void:
	if _rain_map.texture == null:
		return
	var h := Vector2(RainMap.HALF, RainMap.HALF)
	var a := _rain_map.center - h
	var b := _rain_map.center + h
	var p := _to_screen(Vector3(a.x, 0.0, a.y))
	var q := _to_screen(Vector3(b.x, 0.0, b.y))
	if q.x < p.x:
		return   # 画面の裏側の折り返しの上
	draw_texture_rect(_rain_map.texture, Rect2(p, q - p), false)
	# データのある範囲
	draw_rect(Rect2(p, q - p), Color(0.2, 0.3, 0.5, 0.5), false, 1.5)


## 雨の強さの色 [mm/h] と、雨雲の動き
func _draw_rain_legend() -> void:
	var font := get_theme_default_font()
	var o := Vector2(size.x - 72.0, 70.0 + UiScale.top)
	var n := RainMap.STEPS.size()
	draw_rect(Rect2(o - Vector2(14, 22), Vector2(80, n * 20 + 74)), Color(1, 1, 1, 0.8))
	draw_string(font, o - Vector2(8, 6), "雨 mm/h", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.15, 0.25))
	for i in n:
		var s: Array = RainMap.STEPS[n - 1 - i]
		var p := o + Vector2(0, i * 20)
		var col: Color = s[1]
		draw_rect(Rect2(p, Vector2(20, 18)), Color(col.r, col.g, col.b))
		draw_string(font, p + Vector2(26, 14), String.num(s[0], 1).trim_suffix(".0"), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.15, 0.25))
	var y := o + Vector2(26, n * 20 + 26)
	var u := rain.motion.normalized() * 14.0
	var ink := Color(0.1, 0.15, 0.4)
	draw_line(y - u, y + u, ink, 2.5, true)
	for k in [2.5, -2.5]:
		draw_line(y + u, y + u + u.rotated(k) * 0.6, ink, 2.5, true)
	draw_string(font, o + Vector2(-8, n * 20 + 48), "%.0f km/h" % (rain.motion.length() * 3.6), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)


func _draw_track() -> void:
	if _track.size() < 2:
		return
	var w := _track.duplicate()
	var s: Node3D = get_ship.call() if get_ship.is_valid() else null
	if s:
		w.append(Vector2(s.global_position.x, s.global_position.z))
	_poly_world(w, Color(0.85, 0.2, 0.6, 0.85), 2.0, true)


## 自動航行の道 (水色の点線と変針点)
func _draw_route() -> void:
	if not get_route.is_valid():
		return
	var r: PackedVector2Array = get_route.call()
	if r.size() < 2:
		return
	var pts := PackedVector2Array()
	for p in r:
		pts.append(_to_screen(Vector3(p.x, 0, p.y)))
	for i in pts.size() - 1:
		if _wraps(pts[i], pts[i + 1]):
			continue
		draw_dashed_line(pts[i], pts[i + 1], Color(0.0, 0.75, 0.7), 3.0, 10.0, true)
	for i in range(1, pts.size()):
		draw_circle(pts[i], 5.0 if i < pts.size() - 1 else 8.0, Color(0.0, 0.6, 0.55))


## 自分以外の、海図に出す物
func _others() -> Array:
	var s: Node3D = get_ship.call() if get_ship.is_valid() else null
	return get_tree().get_nodes_in_group("radar_target").filter(func(n): return n is Node3D and n != s and not n.is_queued_for_deletion())


## 画面の点にいちばん近いほかの船など (指で押せるよう BOAT_TAP px 以内)
func _boat_at(sp: Vector2):
	var best = null
	var bd := BOAT_TAP
	for n in _others():
		var d := _to_screen(n.global_position).distance_to(sp)
		if d < bd:
			bd = d
			best = n
	return best


## 選んだ船の説明と、6 分後までに進む線
func _draw_boat_info() -> void:
	if not is_instance_valid(_boat) or not _boat in _others():
		_boat = null
		return
	var q := _to_screen(_boat.global_position)
	if not Rect2(Vector2.ZERO, size).grow(20).has_point(q):
		return
	var v := ContactInfo.velocity(_boat)
	draw_line(q, q + Vector2(v.x, v.z) * 360.0 / _m_per_px(), Color(0.1, 0.45, 0.35), 2.0, true)
	_info_box(q, ContactInfo.sea(_boat, get_ship.call() if get_ship.is_valid() else null), Color(0.1, 0.6, 0.45))


func _draw_others() -> void:
	for n in _others():
		var p := _to_screen(n.global_position)
		if Rect2(Vector2.ZERO, size).grow(20).has_point(p):
			if n is Iceberg:
				# 氷山: 水色の三角
				draw_colored_polygon(PackedVector2Array([p + Vector2(0, -7), p + Vector2(6, 5), p + Vector2(-6, 5)]), Color(0.1, 0.6, 0.85))
				continue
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
	var m_per_px := _m_per_px()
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
	var m_per_px := _m_per_px()
	# 画面の 1/5 くらいの切りのよい長さ (海里の目盛りも)
	var nm := 1852.0
	var steps := [0.05, 0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0]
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
	draw_string(f, o + Vector2(0, -8), "%s 海里 (%s)" % [String.num(pick, 2).trim_suffix(".0"), _fmt_m(pick * nm)], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.1, 0.2))


func _fmt_m(m: float) -> String:
	return "%d m" % int(m) if m < 1000.0 else ("%.1f km" if m < 100000.0 else "%.0f km") % (m / 1000.0)


func _fmt_scale() -> String:
	# 画面 1 px を 0.25 mm として
	var m_per_px := _m_per_px()
	var sc := m_per_px / 0.00025
	return str(int(round(sc / 100.0) * 100.0))


static func _fmt_lat(d: float) -> String:
	var a := absf(d)
	return "%s %d°%06.3f'" % ["N" if d >= 0 else "S", int(a), (a - floor(a)) * 60.0]


static func _fmt_lon(d: float) -> String:
	var a := absf(d)
	return "%s %d°%06.3f'" % ["E" if d >= 0 else "W", int(a), (a - floor(a)) * 60.0]


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	center = sh.v3(center)
	_rain_map.geo_rebase(sh)
	_track = sh.arr(_track)
	if _pick != null:
		_pick = sh.v3(_pick)
	if _hover != null:
		_hover = sh.v3(_hover)
