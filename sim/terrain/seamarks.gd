class_name Seamarks
extends Node3D
## 航路標識: ブイ (浮標)、立標 (beacon)、灯台、防波堤灯台などを OpenStreetMap / OpenSeaMap の seamark タグから作る。
## データは Overpass API (z10 のタイルごとに 1 回、user://tiles/sm/ に保存)。
## 形と色は seamark:<種類>:shape / colour / colour_pattern / topmark:shape、光は seamark:light:* (色・灯質・周期・群・灯高・光達距離)。
## 夜の光は Light を使わず、画面上で一定の大きさの光の点 (TrafficLights と同じやり方) を灯質どおりに明滅させる。
## 形は近いもの (ブイ 3 km、灯台 12 km) だけ作り、ブイは波に合わせて上下・傾く。

const Z := 10
const MIRRORS: Array[String] = [
	"https://maps.mail.ru/osm/tools/overpass/api/interpreter?data=",
	"https://overpass-api.de/api/interpreter?data=",
]
const QUERY := "[out:json][timeout:60];(nwr[\"seamark:type\"]({b});nwr[\"man_made\"=\"lighthouse\"]({b}););out center tags;" \
	+ "way[\"seamark:type\"]({b});out tags geom;"
## ↑ 値で絞った way の問い合わせは mail.ru が 504 を返すので、seamark の way を全部取って ROUTE_TYPES で選ぶ
const ROUTE_TYPES: Array[String] = ["separation_line", "separation_boundary", "separation_lane", "separation_zone",
	"separation_crossing", "separation_roundabout", "fairway", "recommended_track", "navigation_line"]
## 航路 (計器の海図に描く線): 分離通航帯の境界・分離線・分離帯、航路 (fairway)、推薦航路、導線
## 形を作る距離 [m]
const NEAR_BUOY := 3000.0
const NEAR_TOWER := 12000.0

## 灯質 (shader の u 値)
enum Ch { F, FL, LFL, Q, VQ, ISO, OC, MO }

var terrain: Terrain
var ocean: Ocean
var camera: Camera3D
## 0 low / 1 mid / 2 high
var quality := 1

## タイル "x/y" → null (取得中) か {lights: MeshInstance3D, marks: Array}
var _tiles := {}
var _retry := {}
var _inflight := false
## 海しるから取るもの [タイル key, 層の番号] (OpenSeaMap のタイルができてから順に 1 つずつ)
var _msil_queue: Array = []
## 海図で見ている所 (Vector3、null = なし)。そのまわりのタイルも取る
var focus = null
## 自動航行の行き先 (Vector3、null = なし)。そのまわりのタイルも取る
var trip = null
## 自動航行の道の途中で読むタイル (段 Z の番号。原点が移っても変わらない)
var trip_tiles: Array[Vector2] = []
var _t_check := 0.0
var _floating: Array = []
static var _light_mat: ShaderMaterial
static var _lamp_mat: ShaderMaterial
static var _beam_mat: ShaderMaterial
## 夜の明るさ (set_on)
static var _night := 0.0
## 灯器の位置 (make_mark の中で各形が決める): (下端, 上端, 半径)
static var _lamp := Vector3.ZERO
## 雨・霧 (光の筋の見え方と霧信号に使う)
var weather: Weather
## 霧信号を鳴らしている標識
var _fog_marks: Array = []
static var _fog_streams := {}
static var _body_mat: StandardMaterial3D
static var _glass_mat: StandardMaterial3D


func _process(delta: float) -> void:
	if camera == null or terrain == null or terrain.fetcher == null:
		return
	_t_check -= delta
	if _t_check <= 0.0:
		_t_check = 1.0
		_check_tiles()
		_update_near()
		_update_haze()
	_bob()
	_update_fog_signals()


## カメラのまわり 3x3 のタイルを取る
func _check_tiles() -> void:
	# Overpass は同時に多く頼むと 504 を返すので 1 つずつ (カメラのいるタイルから)
	if _inflight:
		return
	if not _msil_queue.is_empty():
		_fetch_msil()
		return
	var centers := [Geo.tile_at(Z, camera.global_position)]
	if trip != null:
		centers.append(Geo.tile_at(Z, trip))
	if focus != null:
		centers.append(Geo.tile_at(Z, focus))
	for c: Vector2 in centers:
		if _fetch_around(c):
			return
	# 自動航行の道の途中 (河口から港まで 100 km ほどある川では、行き先のまわりだけだと河口のブイが読まれない)
	for c: Vector2 in trip_tiles:
		if _fetch_tile(c, Vector2i.ZERO):
			return


func _fetch_around(c: Vector2) -> bool:
	for d: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
			Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
		if _fetch_tile(c, d):
			return true
	return false


## c のタイルから d だけ離れたタイルを取り始める。もうある・やり直しを待っているなら false
func _fetch_tile(c: Vector2, d: Vector2i) -> bool:
	var tx := int(c.x) + d.x
	var ty := int(c.y) + d.y
	var key := "%d/%d" % [tx, ty]
	if _tiles.has(key) or _retry.get(key, 0.0) > Time.get_ticks_msec():
		return false
	_tiles[key] = null
	_inflight = true
	_fetch(tx, ty, key)
	return true


func _fetch(tx: int, ty: int, key: String) -> void:
	var n := float(1 << Z)
	var w := tx / n * 360.0 - 180.0
	var e := (tx + 1) / n * 360.0 - 180.0
	var nl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * ty / n))))
	var sl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (ty + 1) / n))))
	var q := QUERY.replace("{b}", "%.5f,%.5f,%.5f,%.5f" % [sl, w, nl, e]).uri_encode()
	var urls := []
	var caches := []
	for i in MIRRORS.size():
		urls.append(MIRRORS[i] + q)
		caches.append("sm3/%d/%d/%d.json" % [Z, tx, ty])
	terrain.fetcher.fetch(urls, caches, func(body: PackedByteArray, _i: int):
		terrain.jobs.run(func(): return JSON.parse_string(body.get_string_from_utf8()) if not body.is_empty() else null, func(data):
			_got_tile(key, tx, ty, data)))


func _got_tile(key: String, tx: int, ty: int, data) -> void:
	_inflight = false
	if not (data is Dictionary) or not data.has("elements"):
		# 混んでいると 200 で HTML のエラーが返ることがある: 保存したものを消して後でやり直す
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://tiles/sm3/%d/%d/%d.json" % [Z, tx, ty]))
		_tiles.erase(key)
		_retry[key] = Time.get_ticks_msec() + 20000
		return
	_build_tile(key, data.elements)


func _build_tile(key: String, elements: Array) -> void:
	var marks: Array = []
	var routes: Array = []
	for el in elements:
		if el.has("geometry"):
			var pts := PackedVector2Array()
			for g in el.geometry:
				if g is Dictionary:
					var w := Geo.to_world(g.lat, g.lon)
					pts.append(Vector2(w.x, w.z))
			var rty: String = el.get("tags", {}).get("seamark:type", "")
			if pts.size() >= 2 and rty in ROUTE_TYPES:
				routes.append({type = rty, pts = pts})
			continue
		var m := parse(el)
		if not m.is_empty():
			var w := Geo.to_world(m.lat, m.lon)
			m.pos = Vector2(w.x, w.z)
			marks.append(m)
	var lights := _make_lights(marks)
	if lights != null:
		add_child(lights)
	_tiles[key] = {lights = lights, marks = marks, routes = routes, extra = []}
	var xy := key.split("/")
	var n := float(1 << Z)
	var clon := (xy[0].to_int() + 0.5) / n * 360.0 - 180.0
	var clat := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (xy[1].to_int() + 0.5) / n))))
	if MsilLights.covers(clat, clon):
		for i in MsilLights.LAYERS.size():
			_msil_queue.append([key, i])


## 海しるの層を 1 つ取り、OpenSeaMap に無い標識を足す
func _fetch_msil() -> void:
	var it: Array = _msil_queue.pop_front()
	var key: String = it[0]
	var layer: String = MsilLights.LAYERS[it[1]]
	var xy := key.split("/")
	var tx := xy[0].to_int()
	var ty := xy[1].to_int()
	var n := float(1 << Z)
	var w := tx / n * 360.0 - 180.0
	var e := (tx + 1) / n * 360.0 - 180.0
	var nl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * ty / n))))
	var sl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (ty + 1) / n))))
	var cache := "msil/%d/%d/%d_%s.json" % [Z, tx, ty, layer]
	_inflight = true
	terrain.fetcher.fetch([MsilLights.url(layer, w, sl, e, nl)], [cache], func(body: PackedByteArray, _i: int):
		_inflight = false
		var data = JSON.parse_string(body.get_string_from_utf8()) if not body.is_empty() else null
		if not (data is Dictionary) or not data.has("features"):
			# 鍵が止まった・通信なし: 保存したものを消して、しばらくしてからやり直す
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://tiles/" + cache))
			get_tree().create_timer(60.0).timeout.connect(func(): if _tiles.has(key): _msil_queue.append(it))
			return
		_add_msil(key, data.features, layer))


func _add_msil(key: String, features: Array, layer: String) -> void:
	var tile = _tiles.get(key)
	if tile == null:
		return
	var have: Array = all_marks()[0]
	var add: Array = []
	for f in features:
		if not (f is Dictionary):
			continue
		var m := MsilLights.parse(f, layer)
		if m.is_empty():
			continue
		var w := Geo.to_world(m.lat, m.lon)
		m.pos = Vector2(w.x, w.z)
		var dup := false
		for o in have:
			if o.kind != "other" and o.pos.distance_squared_to(m.pos) < 80.0 * 80.0:
				dup = true
				break
		if not dup:
			add.append(m)
			have.append(m)
	if add.is_empty():
		return
	var lights := _make_lights(add)
	if lights != null:
		add_child(lights)
		tile.extra.append(lights)
	tile.marks.append_array(add)


## 計器用: 読み込んだ全タイルの標識と航路 ([marks, routes])
func all_marks() -> Array:
	var ms: Array = []
	var rs: Array = []
	for t in _tiles.values():
		if t != null:
			ms.append_array(t.marks)
			rs.append_array(t.routes)
	return [ms, rs]


const TYPE_JA := {
	"buoy_lateral": "側面標識 (浮標)", "buoy_cardinal": "方位標識 (浮標)", "buoy_isolated_danger": "孤立障害標識 (浮標)",
	"buoy_safe_water": "安全水域標識 (浮標)", "buoy_special_purpose": "特殊標識 (浮標)", "buoy_installation": "浮標",
	"beacon_lateral": "側面標識 (立標)", "beacon_cardinal": "方位標識 (立標)", "beacon_isolated_danger": "孤立障害標識 (立標)",
	"beacon_safe_water": "安全水域標識 (立標)", "beacon_special_purpose": "特殊標識 (立標)",
	"light_major": "灯台", "light_minor": "灯台 (小)", "light_float": "灯浮標", "light_vessel": "灯船", "landmark": "目標物",
	"mooring": "係留施設", "harbour": "港", "berth": "バース", "anchorage": "錨地", "anchor_berth": "錨泊地",
	"wreck": "沈船", "rock": "岩", "obstruction": "障害物", "small_craft_facility": "小型船の施設", "gate": "水門",
	"bridge": "橋", "cable_submarine": "海底ケーブル", "pipeline_submarine": "海底パイプライン", "pile": "杭",
	"restricted_area": "制限区域", "separation_zone": "分離帯", "separation_line": "分離線", "separation_boundary": "分離通航帯の境界",
	"separation_crossing": "交差水域", "separation_roundabout": "環状通航帯", "recommended_track": "推薦航路", "navigation_line": "導線", "separation_lane": "分離通航帯", "fairway": "航路",
	"harbour_basin": "泊地", "pilot_boarding": "水先人乗船地点", "signal_station_traffic": "信号所", "rescue_station": "救難所",
	"platform": "海上施設", "seaplane_landing_area": "水上機着水区域", "dredged_area": "浚渫区域", "dumping_ground": "投棄区域",
}


## 海図に出す名前 (名前が無ければ種類)
static func label(m: Dictionary) -> String:
	var ty: String = TYPE_JA.get(m.type, m.type.replace("_", " "))
	if m.type == "" and m.kind == "lighthouse":
		ty = "灯台"
	# 名前の字がまだ出せないとき (フォントを取得中・通信なし) は種類を出す
	return m.name if m.name != "" and Glyphs.can_show(m.name) else ty


## 詳しい説明 (種類、灯質など) 「Fl(2) R 8s 20m 13M」
static func describe(m: Dictionary) -> String:
	var ty: String = TYPE_JA.get(m.type, "灯台" if m.kind == "lighthouse" else m.type.replace("_", " "))
	if m.category != "":
		ty += " " + {"port": "左舷", "starboard": "右舷", "north": "北", "south": "南", "east": "東", "west": "西"}.get(m.category, m.category)
	var out := ty
	if m.has("light"):
		var L: Dictionary = m.light
		var ch: String = ["F", "Fl", "LFl", "Q", "VQ", "Iso", "Oc", "Mo"][L.ch]
		if L.alt:
			ch = "Al." + ch
		if L.group > 1:
			ch += "(%d)" % L.group
		var cs := ""
		for c: Color in L.colours:
			var lc := _light_colour(c)
			cs += "R" if lc.g < 0.3 else "G" if lc.r < 0.3 else "Y" if lc.b < 0.3 else "W"
		out += "\n%s %s" % [ch, cs]
		if L.period > 0.0:
			out += " %ss" % str(L.period).trim_suffix(".0")
		if L.height > 0.0:
			out += " %dm" % int(L.height)
		if L.range > 0.0:
			out += " %sM" % str(L.range).trim_suffix(".0")
		if rotating(m):
			out += " (回転灯)"
		for S: Dictionary in m.get("lights", []):
			if S.sector.x < 0.0:
				continue
			var sc := ""
			for c: Color in S.colours:
				var lc := _light_colour(c)
				sc += "R" if lc.g < 0.3 else "G" if lc.r < 0.3 else "Y" if lc.b < 0.3 else "W"
			if S.directional:
				out += "\n指向灯 %s %d°" % [sc, int(round(fposmod(S.sector.x + 3.0, 360.0)))]
			else:
				out += "\n明弧 %s %d°〜%d°" % [sc, int(round(S.sector.x)), int(round(S.sector.y))]
	if m.get("racon", "") != "":
		out += "\nレーコン (%s)" % m.racon
	if m.get("reflector", false):
		out += "\nレーダー反射器"
	if m.has("fog"):
		out += "\n霧信号: %s" % FOG_JA.get(m.fog.cat, m.fog.cat)
		if m.fog.period > 0.0:
			out += " %ss" % str(m.fog.period).trim_suffix(".0")
	if m.get("ais", false):
		out += "\nAIS 航路標識"
	if m.get("msil", false):
		out += "\n" + MsilLights.SOURCE + (" (灯質・色は推定)" if m.has("light") else "")
	return out


const FOG_JA := {"horn": "ホーン", "diaphone": "ダイアフォン", "siren": "サイレン", "whistle": "ホイッスル", "bell": "鐘", "gong": "ゴング", "explosive": "爆発音", "reed": "リード"}
## 霧信号の種類 → 音 (ShipSounds.HORN_TYPES)
const FOG_SOUND := {"horn": "tyfon", "diaphone": "diaphone", "siren": "siren", "whistle": "electric", "reed": "nautophone", "bell": "bell", "gong": "gong"}


## 回転するレンズの灯台 (閃光は光の束が回って来たときに見える)。小さな灯台・灯浮標は LED の明滅
static func rotating(m: Dictionary) -> bool:
	if m.kind != "lighthouse" or not m.has("light"):
		return false
	var L: Dictionary = m.light
	return L.period > 0.0 and (L.ch == Ch.FL or L.ch == Ch.LFL)


## 計器の点の色 (体の最初の色、無ければ光の色)
static func chart_colour(m: Dictionary) -> Color:
	var cols: Array = m.colours if not m.colours.is_empty() else _default_colours(m)
	if m.kind == "lighthouse" or (m.kind == "light" and m.has("light")):
		return Color(0.9, 0.1, 0.75)
	return cols[0]


## OSM の要素 1 つを標識の記録にする (標識でなければ空)
static func parse(el: Dictionary) -> Dictionary:
	var t: Dictionary = el.get("tags", {})
	var lat: float
	var lon: float
	if el.has("lat"):
		lat = el.lat
		lon = el.lon
	elif el.has("center"):
		lat = el.center.lat
		lon = el.center.lon
	else:
		return {}
	var st: String = t.get("seamark:type", "")
	var kind := ""
	if st.begins_with("buoy_"):
		kind = "buoy"
	elif st.begins_with("beacon_"):
		kind = "beacon"
	elif st == "light_major" or st == "landmark" or t.get("man_made", "") == "lighthouse":
		kind = "lighthouse"
	elif st == "light_float" or st == "light_vessel":
		kind = "buoy"
	elif st.begins_with("light_"):
		kind = "light"
	if kind == "":
		# 港・係留所・錨地・沈船など: 形は作らず、海図で名前を出すだけ
		if st == "":
			return {}
		kind = "other"
	var m := {kind = kind, type = st, lat = lat, lon = lon}
	m.shape = t.get("seamark:%s:shape" % st, "")
	m.colours = _colours(t.get("seamark:%s:colour" % st, t.get("seamark:landmark:colour", t.get("building:colour", ""))))
	m.pattern = t.get("seamark:%s:colour_pattern" % st, "")
	m.category = t.get("seamark:%s:category" % st, "")
	m.topmark = t.get("seamark:topmark:shape", "")
	m.topmark_colours = _colours(t.get("seamark:topmark:colour", ""))
	# 現地の文字 (ハングルやアラビア文字など) だけなら、読める日本語名・英語名を先に使う
	m.name = Glyphs.pick([t.get("seamark:name", ""), t.get("name:ja", ""), t.get("name", ""), t.get("seamark:name:en", ""),
		t.get("name:en", ""), t.get("int_name", "")])
	m.height = float(t.get("height", "0").to_float())
	# 光: seamark:light:* と seamark:light:N:* (N = 1..)。明弧・分弧 (sector_start / sector_end) や
	# 指向灯 (orientation) があれば、灯ごとに見える方位を持たせる。m.light は最初の灯 (計器などはこれを使う)
	var lights: Array = []
	for lp: String in ["seamark:light:"] + Array(range(1, 13)).map(func(i): return "seamark:light:%d:" % i):
		if not (t.has(lp + "colour") or t.has(lp + "character")):
			continue
		var L := _parse_light(t, lp)
		if not L.is_empty():
			lights.append(L)
	if not lights.is_empty():
		m.light = lights[0]
		if lights.size() > 1 or lights[0].sector.x >= 0.0:
			m.lights = lights
	# 多機能の標識 (タグにあるものだけ): レーコン、レーダー反射器、霧信号、AIS
	if t.get("seamark:radar_transponder:category", "") in ["racon", "ramark", "leading"]:
		m.racon = t.get("seamark:radar_transponder:group", "").strip_edges().to_upper()
		if m.racon == "":
			m.racon = "-"
	if t.get("seamark:radar_reflector", "") == "yes":
		m.reflector = true
	if t.has("seamark:fog_signal:category") or t.get("seamark:fog_signal", "") == "yes":
		var fg: String = t.get("seamark:fog_signal:group", "1")
		var fn := 0
		for x in fg.split("+", false):
			fn += maxi(x.to_int(), 0)
		m.fog = {cat = t.get("seamark:fog_signal:category", "horn"), period = t.get("seamark:fog_signal:period", "0").to_float(),
			group = clampi(fn if fn > 0 else 1, 1, 5)}
	if "ais" in t.get("seamark:radio_station:category", "") or t.has("seamark:radio_station:mmsi"):
		m.ais = true
	return m


## 灯 1 つ (lp = "seamark:light:" か "seamark:light:N:")。sector = 見える方位 (海側から灯を見た真方位、度、時計回りに start → end)、
## 無ければ (-1, -1) = 全周
static func _parse_light(t: Dictionary, lp: String) -> Dictionary:
	var cols := _colours(t.get(lp + "colour", "white"))
	var chs: String = t.get(lp + "character", "Fl")
	var g: String = t.get(lp + "group", "")
	var n := 0
	for x in g.split("+", false):
		n += maxi(x.to_int(), 0)
	var ch := _character(chs)
	if ch == Ch.MO:
		n = 1
	var sector := Vector2(-1, -1)
	if t.has(lp + "sector_start") and t.has(lp + "sector_end"):
		var a: float = t[lp + "sector_start"].to_float()
		var b: float = t[lp + "sector_end"].to_float()
		if not is_equal_approx(fposmod(b - a, 360.0), 0.0):
			sector = Vector2(fposmod(a, 360.0), fposmod(b, 360.0))
	elif t.has(lp + "orientation"):
		# 指向灯: 向きの前後 3° (タグに幅が無いので推定)
		var o: float = t[lp + "orientation"].to_float()
		sector = Vector2(fposmod(o - 3.0, 360.0), fposmod(o + 3.0, 360.0))
	return {
		colours = cols,
		ch = ch,
		alt = chs.begins_with("Al"),
		group = n,
		period = maxf(t.get(lp + "period", "0").to_float(), 0.0),
		height = t.get(lp + "height", "0").to_float(),
		range = t.get(lp + "range", "0").to_float(),
		sector = sector,
		directional = not t.has(lp + "sector_start") and t.has(lp + "orientation"),
	}


static func _character(s: String) -> int:
	s = s.replace("Al.", "").replace("Al", "").strip_edges()
	if s.begins_with("LFl"):
		return Ch.LFL
	if s.begins_with("VQ") or s.begins_with("UQ"):
		return Ch.VQ
	if s.begins_with("Q") or s.begins_with("IQ"):
		return Ch.Q
	if s.begins_with("Fl"):
		return Ch.FL
	if s.begins_with("Iso"):
		return Ch.ISO
	if s.begins_with("Oc"):
		return Ch.OC
	if s.begins_with("Mo"):
		return Ch.MO
	if s.begins_with("F"):
		return Ch.F
	return Ch.FL


static func _colours(s: String) -> Array:
	var out: Array = []
	for c in s.split(";", false):
		out.append(_colour(c.strip_edges()))
	return out


static func _colour(c: String) -> Color:
	match c:
		"red": return Color(0.75, 0.08, 0.06)
		"green": return Color(0.05, 0.45, 0.15)
		"yellow", "amber", "orange": return Color(0.9, 0.7, 0.05)
		"black": return Color(0.04, 0.04, 0.04)
		"blue": return Color(0.05, 0.15, 0.6)
		"grey", "gray": return Color(0.45, 0.45, 0.45)
		"brown": return Color(0.35, 0.22, 0.1)
	return Color(0.9, 0.9, 0.88)


static func _light_colour(c: Color) -> Color:
	# 体の色 (_colour) から光の色へ
	if c.r > 0.6 and c.g < 0.2:
		return Color(1.0, 0.15, 0.1)
	if c.g > 0.3 and c.r < 0.2:
		return Color(0.2, 1.0, 0.45)
	if c.r > 0.8 and c.g > 0.6 and c.b < 0.2:
		return Color(1.0, 0.8, 0.2)
	if c.b > 0.5 and c.r < 0.3:   # 白 (0.9, 0.9, 0.88) を青にしないよう
		return Color(0.3, 0.5, 1.0)
	return Color(1.0, 0.95, 0.85)


# ---------------------------------------------------------------- 光

## 明滅の計算 (光の点・灯器で共通)。灯質 chx >= 16 は回転灯: 光の束が自分の方を向いたときに光る
const FLASH_GLSL := """
float lit(float t, int ch, float n, float P) {
	if (ch == 0) return 1.0;
	if (ch == 5) return step(mod(t, max(P, 1.0)), 0.5 * max(P, 1.0));
	float on = 0.5; float st = 1.5;
	if (ch == 2) { on = 2.0; st = 3.5; }
	else if (ch == 3) { on = 0.35; st = 1.0; }
	else if (ch == 4) { on = 0.2; st = 0.5; }
	else if (ch == 6) { on = 1.0; st = 2.0; }
	else if (ch == 7) { on = 1.5; st = 2.5; }
	float nn = max(n, 1.0);
	float per = max(P, nn * st + (ch == 3 || ch == 4 ? 0.0 : 1.0));
	if (n < 0.5 && (ch == 3 || ch == 4)) per = st;
	float tt = mod(t, per);
	float k = floor(tt / st);
	float f = (k < nn && mod(tt, st) < on) ? 1.0 : 0.0;
	return ch == 6 ? 1.0 - f : f;
}
// (明るさ, 2 色目を使うか)。phi = 灯から見た自分の方位 (北 0、時計回り)
vec2 light_state(float t, float chx, float n, float P, bool alt, float phi) {
	int ch = int(chx + 0.5);
	if (ch >= 16) {
		ch -= 16;
		float on = ch == 2 ? 2.0 : clamp(P * 0.05, 0.3, 1.0);
		float st = ch == 2 ? 3.5 : 1.5;
		float nn = max(n, 1.0);
		if (alt && nn < 2.0) { nn = 2.0; st = P * 0.5; }
		float th = 6.2831853 * t / P;
		float d = 6.2831853 * st / P;
		float w = 3.14159265 * on / P;
		float best = 0.0;
		float idx = 0.0;
		for (int k = 0; k < 8; k++) {
			if (float(k) >= nn) break;
			float df = abs(mod(th - float(k) * d - phi + 3.14159265, 6.2831853) - 3.14159265);
			float b = smoothstep(w * 1.5, w * 0.2, df);
			if (b > best) { best = b; idx = float(k); }
		}
		return vec2(max(best, 0.03), alt ? mod(idx, 2.0) : 0.0);
	}
	float second = 0.0;
	if (alt) {
		float st = ch == 2 ? 3.5 : 1.5;
		float per = max(P, 2.0 * st);
		second = mod(floor(mod(t, per) / st), 2.0);
	}
	return vec2(lit(t, ch, n, P), second);
}
"""

const LIGHT_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled;
uniform float u_on = 0.0;
uniform sampler2D u_depth : hint_depth_texture, filter_nearest;
// CUSTOM0 = (灯質, 群の数, 周期, 位相)、CUSTOM1 = (光達距離 [m], 交互の 2 色目 rgb)
varying vec4 v_col;
varying vec4 v_cc;
#FLASH
void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 tc = CAMERA_POSITION_WORLD - wp;
	float phi = atan(-tc.x, tc.z) + 3.14159265;
	// 自分の灯器の形に隠れないよう、少しカメラの方へ出す
	wp += normalize(tc) * min(3.0, length(tc) * 0.5);
	vec2 dc = wp.xz - CAMERA_POSITION_WORLD.xz;
	float d = length(dc);
	wp.y -= dot(dc, dc) / (2.0 * 6371000.0);
	float rng = CUSTOM1.x;
	float k = clamp(d / max(rng, 1.0), 0.0, 1.0);
	float fade = 1.0 - smoothstep(rng * 0.8, rng * 1.2, d);
	// 明弧: 自分から灯を見た方位 (phi + 180°) が start → end (時計回り) の外なら見えない (境目は 0.5° でぼかす)
	if (UV2.x >= 0.0) {
		float brg = mod(phi + 3.14159265, 6.2831853);
		float w = mod(UV2.y - UV2.x, 6.2831853);
		float a = mod(brg - UV2.x, 6.2831853);
		float e = 0.0087;
		float inside = a <= w ? min(smoothstep(0.0, e, a), smoothstep(0.0, e, w - a)) : 0.0;
		fade *= inside;
	}
	float t = TIME + CUSTOM0.w;
	vec2 ls = light_state(t, CUSTOM0.x, CUSTOM0.y, CUSTOM0.z, CUSTOM1.y >= 0.0, phi);
	v_col = COLOR;
	if (ls.y > 0.5) v_col.rgb = CUSTOM1.yzw;
	// 遠いほど暗く (光達距離の端で 5 割)
	v_col.a = ls.x * fade * u_on * mix(1.0, 0.5, sqrt(k));
	vec4 p = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
	v_cc = p;
	// 大きさは画面の高さに対する割合で決める (3D の解像度を下げた iPad などでも画面上の大きさは同じ)。遠いほど小さい点
	float big = clamp(rng / 40000.0, 0.0, 1.0);
	float px = mix(6.5, 2.4, sqrt(k)) * (1.0 + 0.4 * big) * VIEWPORT_SIZE.y / 1080.0;
	px = max(px, 2.0);
	p.xy += (UV * 2.0 - 1.0) * px * 2.0 / VIEWPORT_SIZE * p.w;
	POSITION = p;
}
void fragment() {
	// 隠れるかどうかは光の中心 1 点で決める (海面や建物で下半分だけ切れて半円に見えないよう)
	vec3 ndc = v_cc.xyz / v_cc.w;
	vec2 uv = ndc.xy * 0.5 + 0.5;
	float own_z = ndc.z;
	float dz = texture(u_depth, uv).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	float scene_z = dz * 2.0 - 1.0;
#else
	float scene_z = dz;
#endif
	vec4 so = INV_PROJECTION_MATRIX * vec4(ndc.xy, scene_z, 1.0);
	vec4 oo = INV_PROJECTION_MATRIX * vec4(ndc.xy, own_z, 1.0);
	float ls = -so.z / so.w;
	float lo = -oo.z / oo.w;
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 || ls < lo - max(4.0, lo * 0.01)) discard;
	float r = length(UV * 2.0 - 1.0);
	float a = clamp(1.0 - r, 0.0, 1.0);
	ALBEDO = v_col.rgb * (a * a * 3.0 + smoothstep(0.35, 0.0, r) * 2.0) * v_col.a;
}
"""

## 灯器 (レンズ・LED) の形そのものを光らせる。双眼鏡で拡大しても光っている所が見える
const LAMP_SHADER := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
uniform float u_on = 0.0;
varying vec4 v_p;
varying vec4 v_c2;
varying vec3 v_col;
#FLASH
void vertex() {
	v_p = CUSTOM0;
	v_c2 = CUSTOM1;
	v_col = COLOR.rgb;
}
void fragment() {
	vec3 tc = CAMERA_POSITION_WORLD - NODE_POSITION_WORLD;
	float phi = atan(-tc.x, tc.z) + 3.14159265;
	vec2 ls = light_state(TIME + v_p.w, v_p.x, v_p.y, v_p.z, v_c2.x > 0.5, phi);
	vec3 c = ls.y > 0.5 ? v_c2.yzw : v_col;
	// 昼は暗いガラス、夜は灯の色 (消えている間も少し色が残る)
	vec3 glass = vec3(0.10, 0.13, 0.15) + c * 0.08;
	float rim = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	ALBEDO = mix(glass, c * (0.35 + 3.5 * ls.x) + rim * c * 0.3, u_on);
}
"""

## 回る灯台の光の筋 (湿った空気・雨・霧で光が散って見える)。円すいの網を TIME で回す
const BEAM_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float u_haze = 0.0;
varying float v_along;
void vertex() {
	float th = 6.2831853 * (TIME + UV2.y) / UV2.x;
	float c = cos(th);
	float s = sin(th);
	VERTEX.xz = vec2(VERTEX.x * c - VERTEX.z * s, VERTEX.x * s + VERTEX.z * c);
	NORMAL.xz = vec2(NORMAL.x * c - NORMAL.z * s, NORMAL.x * s + NORMAL.z * c);
	v_along = UV.x;
}
void fragment() {
	float e = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float f = (1.0 - v_along) * (1.0 - v_along);
	ALBEDO = COLOR.rgb * u_haze * e * e * e * f * 0.3;
}
"""



static func light_material() -> ShaderMaterial:
	if _light_mat == null:
		_light_mat = _shader_mat(LIGHT_SHADER)
	return _light_mat


static func _shader_mat(code: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code.replace("#FLASH", FLASH_GLSL)
	var mt := ShaderMaterial.new()
	mt.shader = sh
	return mt


static func lamp_material() -> ShaderMaterial:
	if _lamp_mat == null:
		_lamp_mat = _shader_mat(LAMP_SHADER)
		_lamp_mat.set_shader_parameter("u_on", _night)
	return _lamp_mat


static func beam_material() -> ShaderMaterial:
	if _beam_mat == null:
		_beam_mat = _shader_mat(BEAM_SHADER)
	return _beam_mat


## 夜の明るさ 0〜1
static func set_on(v: float) -> void:
	_night = v
	light_material().set_shader_parameter("u_on", v)
	lamp_material().set_shader_parameter("u_on", v)


## 光の筋の濃さ: 夜だけ。晴れでも湿った空気で少し、雨・霧ほど濃い
func _update_haze() -> void:
	var wet := 0.12
	if weather != null:
		wet = clampf(0.12 + 0.9 * weather.rain + 0.9 * (1.0 - clampf(weather.visibility / 25000.0, 0.0, 1.0)), 0.0, 1.0)
	beam_material().set_shader_parameter("u_haze", _night * wet)


## 灯の頂点データ: CUSTOM0 = (灯質 (+16 で回転灯), 群, 周期, 位相)、CUSTOM1 = (交互の 2 色目があれば 1 / 光達距離, rgb)
static func flash_params(m: Dictionary, L: Dictionary = {}) -> Array:
	if L.is_empty():
		L = m.light
	var cols: Array = L.colours if not L.colours.is_empty() else [Color.WHITE]
	var c1 := _light_colour(cols[0])
	var c2 := Color(-1, 0, 0)
	if L.alt and cols.size() > 1:
		c2 = _light_colour(cols[1])
	var phase := fposmod(m.lat * 7919.0 + m.lon * 104729.0, 30.0)
	return [c1, c2, Color(L.ch + (16 if rotating(m) else 0), L.group, L.period, phase)]


## 光の高さ (平均海面から) [m]
static func light_height(m: Dictionary, ground := 0.0) -> float:
	var h: float = m.light.height if m.has("light") else 0.0
	match m.kind:
		"buoy":
			return 4.0 if m.shape in ["pillar", "spar", ""] else 2.0
		"beacon":
			return h if h > 2.0 else 6.0
		"lighthouse":
			return h if h > ground + 4.0 else ground + tower_height(m, ground)
	return h if h > ground + 2.0 else ground + tower_height(m, ground)


## 塔の高さ (地面から) [m]
static func tower_height(m: Dictionary, ground: float) -> float:
	if m.height > 1.0:
		return m.height
	var h: float = m.light.height if m.has("light") else 0.0
	if m.kind == "lighthouse":
		return clampf(h - ground, 8.0, 40.0) if h > 0.0 else 15.0
	return clampf(h - ground, 4.0, 20.0) if h > 0.0 else 8.0


func _make_lights(marks: Array) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	st.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)
	var n := 0
	var anchor := Vector3.ZERO   # 網の原点 (32 bit の刻みを細かく保つよう、最初の灯火の所に置く)
	for m in marks:
		if not m.has("light") or m.kind == "other":
			continue
		var p := Geo.to_world(m.lat, m.lon)
		var ground := ground_at(p) if m.kind in ["lighthouse", "light"] else 0.0
		if n == 0:
			anchor = p
		p.y = light_height(m, ground)
		for L: Dictionary in m.get("lights", [m.light]):
			var rng: float = L.range * 1852.0 if L.range > 0.0 else (20000.0 if m.kind == "lighthouse" else 5000.0)
			var fp := flash_params(m, L)
			var c1: Color = fp[0]
			var c2: Color = fp[1]
			# UV2 = 見える方位 (海側から灯を見た方位 [rad] start → end)。全周は (-1, -1)
			var sec: Vector2 = L.get("sector", Vector2(-1, -1))
			if sec.x >= 0.0:
				sec = Vector2(deg_to_rad(sec.x), deg_to_rad(sec.y))
			for uv in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
				st.set_color(c1)
				st.set_uv(uv)
				st.set_uv2(sec)
				st.set_custom(0, fp[2])
				st.set_custom(1, Color(rng, c2.r, c2.g, c2.b))
				st.add_vertex(p - anchor)
		n += 1
	if n == 0:
		return null
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.position = anchor
	mi.material_override = light_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16.0
	return mi


# ---------------------------------------------------------------- 形

## 塔の立つ地面の高さ: 岬の先の灯台は 10 m の標高の格子では崖の下の値になりやすいので、まわり 25 m の一番高い所
func ground_at(p: Vector3) -> float:
	var g := terrain.elev_at(p)
	for i in 8:
		var a := TAU * i / 8.0
		g = maxf(g, terrain.elev_at(p + Vector3(cos(a), 0.0, sin(a)) * 25.0))
	return maxf(g, 0.0)


func _update_near() -> void:
	var cam := camera.global_position
	var scale: float = [0.6, 1.0, 1.4][clampi(quality, 0, 2)]
	_floating.clear()
	var fogs: Array = []
	for tile in _tiles.values():
		if tile == null:
			continue
		for m in tile.marks:
			if m.kind == "other" or m.get("no_shape", false):
				continue
			var p := Geo.to_world(m.lat, m.lon)
			var near: float = (NEAR_BUOY if m.kind == "buoy" or m.kind == "beacon" else NEAR_TOWER) * scale
			var d := Vector2(p.x - cam.x, p.z - cam.z).length()
			var node: Node3D = m.get("node")
			var ground := 0.0
			if d < near and (m.kind == "lighthouse" or m.kind == "light"):
				ground = ground_at(p)
				if ground < 0.5:
					ground = 3.0   # 海の上 (防波堤の先): 堤の天端
				# 地形のタイルが後から届いて地面の高さが変わったら作り直す
				if node != null and absf(ground - m.get("ground", 0.0)) > 1.0:
					node.queue_free()
					node = null
			if d < near and node == null:
				m.ground = ground
				node = make_mark(m, ground)
				node.position = Vector3(p.x, ground if m.kind != "buoy" else 0.0, p.z)
				if m.kind == "beacon":
					node.position.y = 0.0
				add_child(node)
				m.node = node
			elif d > near * 1.2 and node != null:
				node.queue_free()
				m.node = null
				node = null
			if node != null and m.kind == "buoy" and d < 1500.0:
				_floating.append(node)
			if node != null and m.has("fog") and d < 4000.0:
				fogs.append(m)
	# 遠くなった霧信号の音を止める
	for m in _fog_marks:
		if not m in fogs and m.get("fog_player") != null:
			if is_instance_valid(m.fog_player):
				m.fog_player.queue_free()
			m.fog_player = null
	_fog_marks = fogs


## 霧信号: 視程が 2 km より悪いと、タグの周期・回数どおりに鳴らす (ホーン類は 2 秒鳴らして 2 秒休む)
func _update_fog_signals() -> void:
	if _fog_marks.is_empty():
		return
	var foggy := weather != null and weather.sound_on and weather.visibility < 2000.0
	var now := Time.get_ticks_msec() / 1000.0
	for m in _fog_marks:
		var node: Node3D = m.get("node")
		if node == null or not is_instance_valid(node):
			continue
		var p: AudioStreamPlayer3D = m.get("fog_player")
		if not foggy:
			if p != null and is_instance_valid(p):
				p.volume_db = -80.0
			continue
		var kind: String = FOG_SOUND.get(m.fog.cat, "tyfon")
		var strike: bool = ShipSounds.HORN_TYPES[kind].get("strike", false)
		if p == null or not is_instance_valid(p):
			p = AudioStreamPlayer3D.new()
			p.stream = _fog_stream(kind)
			p.bus = "Horn" if AudioServer.get_bus_index("Horn") >= 0 else "Master"
			p.unit_size = 120.0
			p.max_distance = 5000.0
			p.position = Vector3(0, _lamp_y(m), 0)
			p.pitch_scale = 1.0 if strike else ShipSounds.midi_hz(ShipSounds.horn_notes(kind)[0]) / ShipSounds.HORN_BASE
			p.volume_db = -80.0
			node.add_child(p)
			m.fog_player = p
			m.fog_was = false
		var n: int = m.fog.group
		var per: float = m.fog.period if m.fog.period > 0.0 else 30.0
		per = maxf(per, n * 4.0)
		var t := fposmod(now + fposmod(m.lat * 977.0 + m.lon * 331.0, per), per)
		var on := t < n * 4.0 and fposmod(t, 4.0) < 2.0
		if strike:
			if on and not m.fog_was:
				p.volume_db = 0.0
				p.play()
		else:
			p.volume_db = 0.0 if on else -80.0
			if not p.playing:
				p.play()
		m.fog_was = on


static func _fog_stream(kind: String) -> AudioStream:
	if not _fog_streams.has(kind):
		var strike: bool = ShipSounds.HORN_TYPES[kind].get("strike", false)
		_fog_streams[kind] = ShipSounds.strike(kind, ShipSounds.horn_notes(kind)[0]) if strike else ShipSounds.horn_loop(kind)
	return _fog_streams[kind]


static func _lamp_y(m: Dictionary) -> float:
	return 3.0 if m.kind == "buoy" else 6.0


## ブイを波に乗せる
func _bob() -> void:
	if ocean == null:
		return
	for n: Node3D in _floating:
		if not is_instance_valid(n):
			continue
		var x := n.position.x
		var z := n.position.z
		var w := ocean.height_at(x, z)
		var h := w
		if PanamaCanal.near:
			# 湖のブイは湖の水面に
			var id := PanamaCanal.pool_at(Vector3(x, 0.0, z))
			h += PanamaCanal.pool_level(id if id < 3 else 0)
		var hx := ocean.height_at(x + 1.5, z) - w
		var hz := ocean.height_at(x, z + 1.5) - w
		n.position.y = h
		n.rotation = Vector3(atan(hz / 1.5) * 0.7, 0.0, -atan(hx / 1.5) * 0.7)


static func _mats() -> void:
	if _body_mat == null:
		_body_mat = StandardMaterial3D.new()
		_body_mat.vertex_color_use_as_albedo = true
		_body_mat.roughness = 0.65
		_glass_mat = StandardMaterial3D.new()
		_glass_mat.albedo_color = Color(0.15, 0.2, 0.22)
		_glass_mat.metallic = 0.6
		_glass_mat.roughness = 0.15


## 標識 1 つの形 (原点 = 水面か地面)
static func make_mark(m: Dictionary, ground := 0.0) -> Node3D:
	_mats()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cols: Array = m.colours if not m.colours.is_empty() else _default_colours(m)
	var top := 0.0
	_lamp = Vector3.ZERO
	match m.kind:
		"buoy":
			top = _buoy(st, m, cols)
		"beacon":
			var h := light_height(m) if m.has("light") else 5.0
			_bands(st, 0.35, 0.3, -2.0, h, cols, m.pattern)
			top = h
		_:
			var th := tower_height(m, ground)
			top = _tower(st, m, cols, th)
			# 台座: 塔の根元から水面の下まで。地面の高さは周りの一番高い所で、描いた地形 (網の目で岸がならされる) とは
			# 少しずれるので、根元が宙に浮いて見えないよう下まで伸ばす (防波堤の先の灯台の基礎のコンクリート)
			var rb := (clampf(th * 0.12, 1.2, 5.0) if m.kind == "lighthouse" else clampf(th * 0.1, 0.6, 1.5)) * 1.3
			_bands(st, rb, rb, -(ground + 2.0), 0.05, [Color(0.55, 0.54, 0.5)], "")
	if m.has("light") and _lamp == Vector3.ZERO:
		# 頂に小さな灯器を載せ、トップマークはその上に
		_lamp = Vector3(top, top + 0.45, 0.22)
		top += 0.5
	_topmark(st, m.topmark, m.topmark_colours if not m.topmark_colours.is_empty() else cols, top)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _body_mat
	var root := Node3D.new()
	root.name = m.name if m.name != "" else m.type
	root.add_child(mi)
	if m.has("light"):
		root.add_child(_make_lamp(m, _lamp))
		if rotating(m):
			root.add_child(_make_beams(m, _lamp))
	return root


## 灯器: 灯室のガラスの所を覆う円柱 (頂点に明滅の値)
static func _make_lamp(m: Dictionary, lp: Vector3) -> MeshInstance3D:
	var fp := flash_params(m)
	var c2: Color = fp[1]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	st.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)
	var seg := 12
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		var p00 := Vector3(cos(a0) * lp.z, lp.x, sin(a0) * lp.z)
		var p01 := Vector3(cos(a1) * lp.z, lp.x, sin(a1) * lp.z)
		var p10 := Vector3(cos(a0) * lp.z, lp.y, sin(a0) * lp.z)
		var p11 := Vector3(cos(a1) * lp.z, lp.y, sin(a1) * lp.z)
		for v in [p00, p11, p10, p00, p01, p11]:
			st.set_color(fp[0])
			st.set_custom(0, fp[2])
			st.set_custom(1, Color(1.0 if c2.r >= 0.0 else 0.0, c2.r, c2.g, c2.b))
			st.set_normal(Vector3(v.x, 0.0, v.z).normalized())
			st.add_vertex(v)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = lamp_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## 光の筋: パネルごとに細い円すい。向きは光の点 (light_state) と同じ式で回る
static func _make_beams(m: Dictionary, lp: Vector3) -> MeshInstance3D:
	var L: Dictionary = m.light
	var fp := flash_params(m)
	var P: float = L.period
	var st_t := 3.5 if L.ch == Ch.LFL else 1.5
	var nn := maxi(L.group, 1)
	if L.alt and nn < 2:
		nn = 2
		st_t = P * 0.5
	var d := TAU * st_t / P
	var len := 1600.0
	var spread := 0.05
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 8
	var y := (lp.x + lp.y) * 0.5
	for k in mini(nn, 8):
		var col: Color = fp[0]
		if L.alt and k % 2 == 1 and fp[1].r >= 0.0:
			col = fp[1]
		var b := Basis(Vector3.UP, -(-k * d))   # 北 (-Z) から時計回りに -k*d
		for i in seg:
			var a0 := TAU * i / seg
			var a1 := TAU * (i + 1) / seg
			var r0 := lp.z
			var r1 := len * spread
			var q := [Vector3(cos(a0) * r0, sin(a0) * r0, 0.0), Vector3(cos(a1) * r0, sin(a1) * r0, 0.0),
				Vector3(cos(a0) * r1, sin(a0) * r1, -len), Vector3(cos(a1) * r1, sin(a1) * r1, -len)]
			var uvx := [0.0, 0.0, 1.0, 1.0]
			for idx in [0, 3, 2, 0, 1, 3]:
				var v: Vector3 = q[idx]
				var ang := a0 if idx == 0 or idx == 2 else a1
				st.set_color(col)
				st.set_uv(Vector2(uvx[idx], 0.0))
				st.set_uv2(Vector2(P, fp[2].a))
				st.set_normal(b * Vector3(cos(ang), sin(ang), 0.0))
				st.add_vertex(b * v + Vector3(0, y, 0))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = beam_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = len
	return mi


static func _default_colours(m: Dictionary) -> Array:
	match m.category:
		"port": return [_colour("red" if m.get("iala_a", false) else "green")]
		"starboard": return [_colour("green" if m.get("iala_a", false) else "red")]
		"north": return [_colour("black"), _colour("yellow")]
		"south": return [_colour("yellow"), _colour("black")]
		"east": return [_colour("black"), _colour("yellow"), _colour("black")]
		"west": return [_colour("yellow"), _colour("black"), _colour("yellow")]
	if m.kind == "light" and m.has("light") and not m.light.colours.is_empty():
		var c: Color = m.light.colours[0]
		return [c] if c.r < 0.8 or c.g < 0.8 else [_colour("white")]
	if m.kind == "lighthouse":
		return [_colour("white")]
	return [_colour("yellow")]


## ブイの体。返り値 = 上端の高さ
static func _buoy(st: SurfaceTool, m: Dictionary, cols: Array) -> float:
	match m.shape:
		"can", "barrel":
			_bands(st, 0.9, 0.9, -0.8, 1.6, cols, m.pattern)
			return 1.6
		"conical":
			_bands(st, 1.0, 0.05, -0.6, 2.2, cols, m.pattern)
			return 2.2
		"spherical":
			_sphere(st, Vector3(0, 0.6, 0), 1.0, cols[0])
			return 1.6
		"spar":
			_bands(st, 0.25, 0.2, -3.0, 4.0, cols, m.pattern)
			return 4.0
	# 灯浮標 (pillar): 浮体 + やぐら + 灯器
	_bands(st, 1.4, 1.4, -1.0, 0.8, [cols[0]], "")
	_bands(st, 0.55, 0.3, 0.8, 3.7, cols, m.pattern)
	_bands(st, 0.18, 0.18, 3.7, 4.2, [_colour("black")], "")
	_lamp = Vector3(3.72, 4.18, 0.19)
	return 4.3


## 灯台の塔。返り値 = 上端の高さ
static func _tower(st: SurfaceTool, m: Dictionary, cols: Array, h: float) -> float:
	var big: bool = m.kind == "lighthouse"
	var r0 := clampf(h * 0.12, 1.2, 5.0) if big else clampf(h * 0.1, 0.6, 1.5)
	var r1 := r0 * (0.7 if big else 0.85)
	var lan := clampf(h * 0.12, 1.2, 3.5) if big else 0.8
	var body := h - lan
	var pat: String = m.pattern if m.pattern != "" or cols.size() < 2 else "horizontal"
	_bands(st, r0, r1, -1.0, body, cols, pat)
	# 展望台 (ギャラリー)
	_bands(st, r1 * 1.35, r1 * 1.35, body, body + 0.25, [_colour("grey")], "")
	# 灯室: 細い柱と黒い屋根 (ガラスの代わりに暗い色)
	_bands(st, r1 * 0.85, r1 * 0.85, body + 0.25, h - 0.3, [Color(0.12, 0.16, 0.18)], "")
	_lamp = Vector3(body + 0.3, h - 0.35, r1 * 0.86)
	_bands(st, r1 * 0.95, 0.1, h - 0.3, h + lan * 0.35, [_colour("red") if big else _colour("black")], "")
	return h + lan * 0.35


## 上部標識 (トップマーク)
static func _topmark(st: SurfaceTool, shape: String, cols: Array, y: float) -> void:
	if shape == "":
		return
	var c: Color = cols[0]
	var s := 0.45
	y += 0.25
	match shape:
		"cone, point up":
			_cone(st, y, y + 2 * s, s, true, c)
		"cone, point down":
			_cone(st, y, y + 2 * s, s, false, c)
		"cylinder", "can":
			_bands(st, s, s, y, y + 2 * s, [c], "")
		"sphere":
			_sphere(st, Vector3(0, y + s, 0), s, c)
		"2 spheres":
			_sphere(st, Vector3(0, y + s, 0), s * 0.8, c)
			_sphere(st, Vector3(0, y + 3.2 * s, 0), s * 0.8, c)
		"2 cones up":
			_cone(st, y, y + 1.6 * s, s, true, c)
			_cone(st, y + 2 * s, y + 3.6 * s, s, true, c)
		"2 cones down":
			_cone(st, y, y + 1.6 * s, s, false, c)
			_cone(st, y + 2 * s, y + 3.6 * s, s, false, c)
		"2 cones base together":   # 東方位
			_cone(st, y, y + 1.6 * s, s, false, c)
			_cone(st, y + 1.6 * s, y + 3.2 * s, s, true, c)
		"2 cones point together":   # 西方位
			_cone(st, y, y + 1.6 * s, s, true, c)
			_cone(st, y + 1.6 * s, y + 3.2 * s, s, false, c)
		"x-shape", "cross":
			_box(st, Vector3(0, y + s, 0), Vector3(2 * s, 0.15, 0.15), PI / 4, c)
			_box(st, Vector3(0, y + s, 0), Vector3(2 * s, 0.15, 0.15), -PI / 4, c)


## 縞模様の円すい台 (pattern = horizontal: 横縞, vertical: 縦縞)
static func _bands(st: SurfaceTool, r0: float, r1: float, y0: float, y1: float, cols: Array, pattern: String) -> void:
	var seg := 16
	var nb := cols.size() if pattern == "horizontal" or pattern == "" else 1
	if pattern == "horizontal" and cols.size() == 2 and y1 - y0 > 6.0:
		nb = maxi(2, int((y1 - y0) / 4.0))   # 灯台の紅白の帯
	for b in nb:
		var ya := lerpf(y0, y1, float(b) / nb)
		var yb := lerpf(y0, y1, float(b + 1) / nb)
		var ra := lerpf(r0, r1, float(b) / nb)
		var rb := lerpf(r0, r1, float(b + 1) / nb)
		for i in seg:
			var a0 := TAU * i / seg
			var a1 := TAU * (i + 1) / seg
			var c: Color = cols[b % cols.size()]
			if pattern == "vertical" and cols.size() > 1:
				c = cols[(i * cols.size() * 2 / seg) % cols.size()]
			var p00 := Vector3(cos(a0) * ra, ya, sin(a0) * ra)
			var p01 := Vector3(cos(a1) * ra, ya, sin(a1) * ra)
			var p10 := Vector3(cos(a0) * rb, yb, sin(a0) * rb)
			var p11 := Vector3(cos(a1) * rb, yb, sin(a1) * rb)
			_tri(st, p00, p11, p10, c)
			_tri(st, p00, p01, p11, c)
	# 上のふた
	var top: Color = cols[(nb - 1) % cols.size()]
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		_tri(st, Vector3(0, y1, 0), Vector3(cos(a0) * r1, y1, sin(a0) * r1), Vector3(cos(a1) * r1, y1, sin(a1) * r1), top)


static func _cone(st: SurfaceTool, y0: float, y1: float, r: float, up: bool, c: Color) -> void:
	if up:
		_bands(st, r, 0.01, y0, y1, [c], "")
	else:
		_bands(st, 0.01, r, y0, y1, [c], "")


static func _sphere(st: SurfaceTool, ctr: Vector3, r: float, c: Color) -> void:
	var nu := 12
	var nv := 8
	for j in nv:
		var v0 := PI * j / nv
		var v1 := PI * (j + 1) / nv
		for i in nu:
			var u0 := TAU * i / nu
			var u1 := TAU * (i + 1) / nu
			var a := ctr + r * Vector3(sin(v0) * cos(u0), cos(v0), sin(v0) * sin(u0))
			var b := ctr + r * Vector3(sin(v0) * cos(u1), cos(v0), sin(v0) * sin(u1))
			var d := ctr + r * Vector3(sin(v1) * cos(u0), cos(v1), sin(v1) * sin(u0))
			var e := ctr + r * Vector3(sin(v1) * cos(u1), cos(v1), sin(v1) * sin(u1))
			_tri(st, a, e, b, c)
			_tri(st, a, d, e, c)


static func _box(st: SurfaceTool, ctr: Vector3, size: Vector3, roll: float, c: Color) -> void:
	var b := Basis(Vector3(0, 0, 1), roll)
	var h := size * 0.5
	var f := [[Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)], [Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(1, 0, 0)],
		[Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)]]
	for ax in f:
		for sgn in [1.0, -1.0]:
			var n: Vector3 = ax[0] * sgn
			var u: Vector3 = ax[1]
			var v: Vector3 = ax[2] * sgn
			var q := []
			for k in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				q.append(ctr + b * ((n + u * k.x + v * k.y) * h))
			_tri(st, q[0], q[2], q[1], c)
			_tri(st, q[0], q[3], q[2], c)


## Godot の表 = 時計回り (外から見て)
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	st.set_color(col)
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tiles.values():
		if t == null:
			continue
		if t.lights != null:
			sh.tile(t.lights)
		for x in t.extra:
			sh.tile(x)
		for m in t.marks:
			m.pos = sh.v2(m.pos)
			if m.get("node") != null:
				sh.move(m.node)
		for r in t.routes:
			r.pts = sh.arr(r.pts)
	if focus != null:
		focus = sh.v3(focus)
	_t_check = 0.0
