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
## 海図で見ている所 (Vector3、null = なし)。そのまわりのタイルも取る
var focus = null
var _t_check := 0.0
var _floating: Array = []
static var _light_mat: ShaderMaterial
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
	_bob()


## カメラのまわり 3x3 のタイルを取る
func _check_tiles() -> void:
	# Overpass は同時に多く頼むと 504 を返すので 1 つずつ (カメラのいるタイルから)
	if _inflight:
		return
	var centers := [Geo.tile_at(Z, camera.global_position)]
	if focus != null:
		centers.append(Geo.tile_at(Z, focus))
	for c: Vector2 in centers:
		if _fetch_around(c):
			return


func _fetch_around(c: Vector2) -> bool:
	for d: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
			Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
		var tx := int(c.x) + d.x
		var ty := int(c.y) + d.y
		var key := "%d/%d" % [tx, ty]
		if _tiles.has(key):
			continue
		if _retry.get(key, 0.0) > Time.get_ticks_msec():
			continue
		_tiles[key] = null
		_inflight = true
		_fetch(tx, ty, key)
		return true
	return false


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
		_inflight = false
		var data = JSON.parse_string(body.get_string_from_utf8()) if not body.is_empty() else null
		if not (data is Dictionary) or not data.has("elements"):
			# 混んでいると 200 で HTML のエラーが返ることがある: 保存したものを消して後でやり直す
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://tiles/sm3/%d/%d/%d.json" % [Z, tx, ty]))
			_tiles.erase(key)
			_retry[key] = Time.get_ticks_msec() + 20000
			return
		_build_tile(key, data.elements))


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
	_tiles[key] = {lights = lights, marks = marks, routes = routes}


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
	return out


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
	# 光 (seamark:light:* か seamark:light:1:*)
	var lp := "seamark:light:"
	if not t.has(lp + "colour") and t.has(lp + "1:colour"):
		lp = "seamark:light:1:"
	if t.has(lp + "colour") or t.has(lp + "character"):
		var cols := _colours(t.get(lp + "colour", "white"))
		var chs: String = t.get(lp + "character", "Fl")
		var g: String = t.get(lp + "group", "")
		var n := 0
		for s in g.split("+", false):
			n += maxi(s.to_int(), 0)
		var ch := _character(chs)
		if ch == Ch.MO:
			n = 1
		m.light = {
			colours = cols,
			ch = ch,
			alt = chs.begins_with("Al"),
			group = n,
			period = maxf(t.get(lp + "period", "0").to_float(), 0.0),
			height = t.get(lp + "height", "0").to_float(),
			range = t.get(lp + "range", "0").to_float(),
		}
	return m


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
	if c.b > 0.5:
		return Color(0.3, 0.5, 1.0)
	return Color(1.0, 0.95, 0.85)


# ---------------------------------------------------------------- 光

const LIGHT_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float u_on = 0.0;
// CUSTOM0 = (灯質, 群の数, 周期, 位相)、CUSTOM1 = (光達距離 [m], 交互の 2 色目 rgb)
varying vec4 v_col;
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
void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 dc = wp.xz - CAMERA_POSITION_WORLD.xz;
	float d = length(dc);
	wp.y -= dot(dc, dc) / (2.0 * 6371000.0);
	float rng = CUSTOM1.x;
	float fade = 1.0 - smoothstep(rng * 0.8, rng * 1.2, d);
	int ch = int(CUSTOM0.x + 0.5);
	float t = TIME + CUSTOM0.w;
	float l = lit(t, ch, CUSTOM0.y, CUSTOM0.z);
	v_col = COLOR;
	if (CUSTOM1.y >= 0.0) {
		// 交互光: 明滅ごとに色を替える
		float st = ch == 2 ? 3.5 : 1.5;
		float per = max(CUSTOM0.z, 2.0 * st);
		if (mod(floor(mod(t, per) / st), 2.0) > 0.5) v_col.rgb = CUSTOM1.yzw;
	}
	v_col.a = l * fade * u_on;
	vec4 p = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(wp, 1.0));
	float big = clamp(rng / 40000.0, 0.0, 1.0);
	float px = mix(8.0 + 6.0 * big, 2.5 + 2.5 * big, clamp(d / max(rng, 1.0), 0.0, 1.0));
	p.xy += (UV * 2.0 - 1.0) * px * 2.0 / VIEWPORT_SIZE * p.w;
	POSITION = p;
}
void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float a = clamp(1.0 - r, 0.0, 1.0);
	ALBEDO = v_col.rgb * (a * a * 3.0 + smoothstep(0.35, 0.0, r) * 2.0) * v_col.a;
}
"""


static func light_material() -> ShaderMaterial:
	if _light_mat == null:
		var sh := Shader.new()
		sh.code = LIGHT_SHADER
		_light_mat = ShaderMaterial.new()
		_light_mat.shader = sh
	return _light_mat


## 夜の明るさ 0〜1
static func set_on(v: float) -> void:
	light_material().set_shader_parameter("u_on", v)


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
		var L: Dictionary = m.light
		var p := Geo.to_world(m.lat, m.lon)
		var ground := ground_at(p) if m.kind in ["lighthouse", "light"] else 0.0
		if n == 0:
			anchor = p
		p.y = light_height(m, ground)
		var rng: float = L.range * 1852.0 if L.range > 0.0 else (20000.0 if m.kind == "lighthouse" else 5000.0)
		var cols: Array = L.colours if not L.colours.is_empty() else [Color.WHITE]
		var c1 := _light_colour(cols[0])
		var c2 := Color(-1, 0, 0)
		if L.alt and cols.size() > 1:
			c2 = _light_colour(cols[1])
		var phase := fposmod(m.lat * 7919.0 + m.lon * 104729.0, 30.0)
		for uv in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
			st.set_color(c1)
			st.set_uv(uv)
			st.set_custom(0, Color(L.ch, L.group, L.period, phase))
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
	for tile in _tiles.values():
		if tile == null:
			continue
		for m in tile.marks:
			if m.kind == "other":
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
	match m.kind:
		"buoy":
			top = _buoy(st, m, cols)
		"beacon":
			var h := light_height(m) if m.has("light") else 5.0
			_bands(st, 0.35, 0.3, -2.0, h, cols, m.pattern)
			top = h
		_:
			top = _tower(st, m, cols, tower_height(m, ground))
	_topmark(st, m.topmark, m.topmark_colours if not m.topmark_colours.is_empty() else cols, top)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _body_mat
	var root := Node3D.new()
	root.name = m.name if m.name != "" else m.type
	root.add_child(mi)
	return root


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
		for m in t.marks:
			m.pos = sh.v2(m.pos)
			if m.get("node") != null:
				sh.move(m.node)
		for r in t.routes:
			r.pts = sh.arr(r.pts)
	if focus != null:
		focus = sh.v3(focus)
	_t_check = 0.0
