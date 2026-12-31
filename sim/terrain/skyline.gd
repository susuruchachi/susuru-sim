class_name Skyline
extends Node3D
## 遠くの街並み: 数十 km 先からでも都市の影が霞んで見えるように、高い建物 (高さ 30 m 以上か 10 階以上) と
## 塔・電波塔・煙突 (50 m 以上) を OpenStreetMap (Overpass API) から z11 のタイル (約 16 km 四方) ごとにまとめて取り、
## 外形の凸包を立てた簡単な柱にする。1 タイル = 1 つの網 (描く回数が少ない)。
## 近く (Buildings が建物を出す範囲) はシェーダーで消し、Buildings / PLATEAU の細かい建物に任せる。
## 遠くで画面の 1 画素より低い建物もシェーダーで消し、細すぎる建物は 1 画素ほどの幅まで太らせる (ちらつき防止)。

const Z := 11
## 画質 (低・中・高) ごとに出す距離 [m]
const RANGE: Array[float] = [25000.0, 45000.0, 60000.0]
const MIRRORS: Array[String] = [
	"https://maps.mail.ru/osm/tools/overpass/api/interpreter?data=",
	"https://overpass-api.de/api/interpreter?data=",
]
const QUERY := "[out:json][timeout:90];(" \
	+ "way[\"building\"][\"height\"](if:number(t[\"height\"])>=30)({b});" \
	+ "way[\"building\"][\"building:levels\"](if:number(t[\"building:levels\"])>=10)({b});" \
	+ "way[\"building:part\"][\"height\"](if:number(t[\"height\"])>=20)({b});" \
	+ "way[\"man_made\"~\"^(tower|mast|chimney|communications_tower)$\"][\"height\"](if:number(t[\"height\"])>=50)({b});" \
	+ "node[\"man_made\"~\"^(tower|mast|chimney|communications_tower)$\"][\"height\"](if:number(t[\"height\"])>=50)({b});" \
	+ ");out tags geom qt;"
const PALETTE: Array[Color] = [
	Color(0.72, 0.71, 0.68), Color(0.80, 0.79, 0.76), Color(0.64, 0.63, 0.61), Color(0.76, 0.73, 0.67),
	Color(0.58, 0.62, 0.66), Color(0.68, 0.72, 0.76), Color(0.84, 0.84, 0.82), Color(0.60, 0.58, 0.55),
]
## 地面の高さを 1 フレームに測る数
const GROUND_PER_FRAME := 300

var terrain: Terrain
var camera: Camera3D
var quality := 1
var material: ShaderMaterial
## タイル "x/y" → {state: 0 取得中 1 解析中 2 地面 3 網を作成中 4 済, mi, items, ground, gi}
var _tiles := {}
var _retry := {}
var _inflight := false
var _timer := 0.0


func _ready() -> void:
	material = ShaderMaterial.new()
	material.shader = load("res://sim/terrain/skyline.gdshader")


func set_night(n: float) -> void:
	material.set_shader_parameter("night", n)


func _process(delta: float) -> void:
	if camera == null or terrain == null or terrain.fetcher == null:
		return
	_ground_step()
	# Buildings が出している範囲 (高い所からは Buildings は出ない)
	var cam := camera.global_position
	var near: float = Buildings.RANGE[quality]
	material.set_shader_parameter("near_r", near if cam.y <= near else 0.0)
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 1.0
	var rng: float = RANGE[quality]
	var a := Geo.tile_at(Z, cam - Vector3(rng, 0, rng))
	var b := Geo.tile_at(Z, cam + Vector3(rng, 0, rng))
	var s := Geo.tile_size(Z)
	var best := ""
	var best_d := INF
	var best_xy := Vector2i.ZERO
	for y in range(int(a.y), int(b.y) + 1):
		for x in range(int(a.x), int(b.x) + 1):
			var key := "%d/%d" % [x, y]
			if _tiles.has(key) or _retry.get(key, 0) > Time.get_ticks_msec():
				continue
			var o := Geo.tile_origin(Z, x, y)
			var d := Vector2(maxf(maxf(o.x - cam.x, cam.x - o.x - s), 0.0), maxf(maxf(o.z - cam.z, cam.z - o.z - s), 0.0)).length()
			if d < rng and d < best_d:
				best_d = d
				best = key
				best_xy = Vector2i(x, y)
	# Overpass は混むので 1 つずつ、近いタイルから
	if not best.is_empty() and not _inflight:
		_fetch(best_xy.x, best_xy.y, best)
	# 遠くなったタイルは捨てる (保存したデータは残る)
	for k in _tiles.keys():
		var t: Dictionary = _tiles[k]
		if t.state == 1 or t.state == 3 or t.state == 0:
			continue
		var p := (k as String).split("/")
		var o := Geo.tile_origin(Z, int(p[0]), int(p[1]))
		var c := Vector2(o.x + s * 0.5 - cam.x, o.z + s * 0.5 - cam.z)
		if c.length() > rng + s:
			if t.mi:
				t.mi.queue_free()
			_tiles.erase(k)


func _fetch(tx: int, ty: int, key: String) -> void:
	var n := float(1 << Z)
	var w := tx / n * 360.0 - 180.0
	var e := (tx + 1) / n * 360.0 - 180.0
	var nl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * ty / n))))
	var sl := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (ty + 1) / n))))
	var q := QUERY.replace("{b}", "%.5f,%.5f,%.5f,%.5f" % [sl, w, nl, e]).uri_encode()
	var urls := []
	var caches := []
	var cache := "sky2/%d/%d/%d.json" % [Z, tx, ty]
	for m in MIRRORS:
		urls.append(m + q)
		caches.append(cache)
	_tiles[key] = {state = 0, mi = null}
	_inflight = true
	terrain.fetcher.fetch(urls, caches, func(body: PackedByteArray, _i: int):
		_inflight = false
		if not _tiles.has(key):
			return
		if body.is_empty():
			_tiles.erase(key)
			_retry[key] = Time.get_ticks_msec() + 60000
			return
		_tiles[key].state = 1
		BgJobs.fire(func():
			# 計算の途中で原点が移ったら、やり直す
			var ep := Geo.epoch
			var items = parse(body, Geo.tile_origin(Z, tx, ty), tx, ty)
			while ep != Geo.epoch:
				ep = Geo.epoch
				items = parse(body, Geo.tile_origin(Z, tx, ty), tx, ty)
			_parsed.call_deferred(key, items, cache)), 100.0)


func _parsed(key: String, items, cache: String) -> void:
	if not _tiles.has(key):
		return
	if items == null:
		# 混んでいると 200 で HTML のエラーが返ることがある: 保存したものを消して後でやり直す
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://tiles/" + cache))
		_tiles.erase(key)
		_retry[key] = Time.get_ticks_msec() + 30000
		return
	var t: Dictionary = _tiles[key]
	# ランドマーク (PLATEAU の本物を遠くでも出す候補): タイル内の中心・半径・高さ
	t.lms = []
	for it in items:
		if it.lm:
			var rad := 0.0
			for q in it.pts:
				rad = maxf(rad, (q as Vector2).distance_to(it.c))
			t.lms.append({c = it.c, r = rad, h = it.h})
	if (items as Array).is_empty():
		t.state = 4
		return
	t.items = items
	t.ground = PackedFloat32Array()
	t.ground.resize((items as Array).size())
	t.gi = 0
	t.state = 2


## 地面の高さ (Terrain は別のスレッドから読めないので、ここで少しずつ)
func _ground_step() -> void:
	var budget := GROUND_PER_FRAME
	for k in _tiles:
		var t: Dictionary = _tiles[k]
		if t.state != 2:
			continue
		var p := (k as String).split("/")
		var o := Geo.tile_origin(Z, int(p[0]), int(p[1]))
		var items: Array = t.items
		while t.gi < items.size() and budget > 0:
			var c: Vector2 = items[t.gi].c
			var h := terrain.elev_at(o + Vector3(c.x, 0.0, c.y))
			t.ground[t.gi] = 0.0 if is_nan(h) else maxf(h, 0.0)
			t.gi += 1
			budget -= 1
		if t.gi >= items.size():
			t.state = 3
			var ground: PackedFloat32Array = t.ground
			BgJobs.fire(func():
				var arr := build_arrays(items, ground)
				_built.call_deferred(k, arr))
		if budget <= 0:
			return


func _built(key: String, arr: Array) -> void:
	if not _tiles.has(key):
		return
	var t: Dictionary = _tiles[key]
	t.state = 4
	t.items = null
	if arr.is_empty():
		return
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	mesh.surface_set_material(0, material)
	# 消す・太らせる・地球の丸みで下げるのはシェーダーなので、見える範囲の判定を広めに
	mesh.custom_aabb = AABB(Vector3(-2000, -3000, -2000), Vector3(Geo.tile_size(Z) + 4000, 4000, Geo.tile_size(Z) + 4000))
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var p := key.split("/")
	mi.position = Geo.tile_origin(Z, int(p[0]), int(p[1]))
	add_child(mi)
	t.mi = mi


static func _height(tags: Dictionary) -> float:
	var h := 0.0
	if tags.has("height"):
		h = String(tags.height).to_float()
	if h <= 0.0 and tags.has("building:levels"):
		h = String(tags["building:levels"]).to_float() * 3.4
	return h


## 一目でわかる有名な塔は、OpenStreetMap の形 (四角柱や円錐 1 本だけ) ではなく実寸の形を組み込む。
## rings = 下から [高さ m, 半径 m, 色 (0 = 主色, 1 = 帯の色, 2 = 展望台のガラス)]。同じ高さの 2 つは展望台の床・天井
const FAMOUS: Array[Dictionary] = [
	{name = "東京タワー", lat = 35.65858, lon = 139.74543, sides = 4, bands = 11, clear = 60.0,
		cols = [Color(0.86, 0.30, 0.10), Color(0.90, 0.90, 0.88), Color(0.30, 0.33, 0.36)],
		rings = [[0, 42, 0], [40, 27, 0], [145, 13, 0], [145, 19, 2], [158, 19, 2], [158, 12, 0],
			[248, 6, 0], [248, 8, 2], [254, 8, 2], [254, 5.5, 0], [290, 3, 0], [333, 0.5, 0]]},
	{name = "東京スカイツリー", lat = 35.71006, lon = 139.81070, sides = 12, bands = 0, clear = 60.0,
		cols = [Color(0.82, 0.86, 0.90), Color(0.82, 0.86, 0.90), Color(0.32, 0.37, 0.42)],
		rings = [[0, 37, 0], [120, 29, 0], [250, 24, 0], [335, 21, 0], [335, 26, 2], [356, 26, 2], [356, 20, 0],
			[442, 16, 0], [442, 18, 2], [452, 18, 2], [452, 14, 0], [497, 10, 0], [497, 4.5, 0],
			[600, 3.5, 0], [634, 0.6, 0]]},
]


static func _color(v, fallback: Color) -> Color:
	if v is String and not (v as String).is_empty():
		var c := Color.from_string(v, Color(-1, 0, 0))
		if c.r >= 0.0:
			return c.lerp(fallback, 0.25) * 0.9
	return fallback


## 外周を時計回り (上から見て x 右・z 下で面積が正) にそろえる
static func _cw(pts: PackedVector2Array) -> PackedVector2Array:
	var area := 0.0
	for i in pts.size():
		var p0 := pts[i]
		var p1 := pts[(i + 1) % pts.size()]
		area += p0.x * p1.y - p1.x * p0.y
	if area < 0.0:
		pts.reverse()
	return pts


## Overpass の答え → 建物の配列。壊れた答えなら null
## {c: 中心, pts: 外周 (タイル内の x, z [m], 時計回り), h: 屋上の高さ, minh: 下端の高さ, roof_h: とがった屋根の高さ,
##  wall, roof: 色, seed, lm: ランドマーク (PLATEAU を遠くでも出す候補), rings/sides/bands/cols: 有名な塔}
static func parse(body: PackedByteArray, origin: Vector3, tx: int, ty: int):
	var data = JSON.parse_string(body.get_string_from_utf8())
	if not (data is Dictionary) or not data.has("elements"):
		return null
	var out: Array = []
	var parts: Array = []
	var seen := {}
	for el in data.elements:
		var tags: Dictionary = el.get("tags", {})
		var h := _height(tags)
		if h < 20.0 or h > 1000.0:
			continue
		var mm: String = tags.get("man_made", "")
		var is_part := tags.has("building:part")
		var pts := PackedVector2Array()
		if el.has("geometry"):
			for g in el.geometry:
				if g is Dictionary:
					var w := Geo.to_world(g.lat, g.lon) - origin
					pts.append(Vector2(w.x, w.z))
			if pts.size() > 1 and pts[0].is_equal_approx(pts[pts.size() - 1]):
				pts.resize(pts.size() - 1)
			if pts.size() < 3:
				continue
			# 形が複雑すぎるものは凸包を 12 角まで間引く (遠目には十分)。単純な形はそのまま (L 字や段のある形)
			if pts.size() > 24 or Geometry2D.triangulate_polygon(pts).is_empty():
				pts = Geometry2D.convex_hull(pts)
				if pts.size() > 1 and pts[0].is_equal_approx(pts[pts.size() - 1]):
					pts.resize(pts.size() - 1)
				if pts.size() > 12:
					var red := PackedVector2Array()
					for i in 12:
						red.append(pts[int(i * pts.size() / 12.0)])
					pts = red
			if pts.size() < 3:
				continue
		elif el.has("lat"):
			# 点だけの塔: 高さに合わせた四角
			var w := Geo.to_world(el.lat, el.lon) - origin
			var r := clampf(h * 0.04, 3.0, 30.0)
			for v in [Vector2(-r, -r), Vector2(r, -r), Vector2(r, r), Vector2(-r, r)]:
				pts.append(Vector2(w.x, w.z) + v)
		else:
			continue
		pts = _cw(pts)
		var c := Vector2.ZERO
		for p in pts:
			c += p
		c /= pts.size()
		# 同じ建物が建物と塔の両方で入ることがある
		var ck := Vector3i(int(c.x / 5.0), int(c.y / 5.0), int(h))
		if seen.has(ck):
			continue
		seen[ck] = true
		var seed := fmod(absf(sin(c.x * 12.9898 + c.y * 78.233)) * 43758.5453, 1.0)
		var minh := maxf(String(tags.get("min_height", "0")).to_float(), 0.0)
		var shape: String = tags.get("roof:shape", "flat")
		var roof_h := 0.0
		if shape in ["pyramidal", "cone", "dome", "onion", "spire", "hipped"] or mm in ["tower", "mast", "communications_tower", "chimney"]:
			roof_h = String(tags.get("roof:height", "0")).to_float()
			if roof_h <= 0.0:
				roof_h = (h - minh) * (0.75 if mm in ["tower", "mast", "communications_tower"] else 0.25)
			roof_h = clampf(roof_h, 0.0, h - minh)
		var wall := PALETTE[int(seed * PALETTE.size()) % PALETTE.size()]
		if h > 60.0 and seed > 0.4:
			wall = wall.lerp(Color(0.46, 0.54, 0.62), 0.5)   # 高層ビルはガラスの青灰色
		wall = _color(tags.get("building:colour", tags.get("colour", "")), wall)
		var it := {c = c, pts = pts, h = h, minh = minh, roof_h = roof_h, seed = seed,
			wall = wall, roof = _color(tags.get("roof:colour", ""), wall * 0.55),
			lm = h >= 120.0 or (tags.has("wikidata") and h >= 60.0)}
		if is_part:
			parts.append(it)
		else:
			out.append(it)
	# 部分 (building:part) のある建物は外形を出さない (部分が本当の形)
	var grid := {}
	for it in parts:
		var k := Vector2i((it.c as Vector2) / 50.0)
		if not grid.has(k):
			grid[k] = []
		grid[k].append(it.c)
	var kept: Array = []
	for it in out:
		var pts: PackedVector2Array = it.pts
		var lo := pts[0]
		var hi := pts[0]
		for p in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		var has_part := false
		for gy in range(int(floor(lo.y / 50.0)), int(floor(hi.y / 50.0)) + 1):
			for gx in range(int(floor(lo.x / 50.0)), int(floor(hi.x / 50.0)) + 1):
				for pc: Vector2 in grid.get(Vector2i(gx, gy), []):
					if Geometry2D.is_point_in_polygon(pc, pts):
						has_part = true
						break
		if not has_part:
			kept.append(it)
	kept.append_array(parts)
	# 作り込んだ名所 (Landmarks) の所は出さない
	var clears := Landmarks.clears_in(Rect2(origin.x, origin.z, Geo.tile_size(Z), Geo.tile_size(Z)))
	if not clears.is_empty():
		kept = kept.filter(func(it): return not Landmarks.cleared(it.c, clears))
	# 保存船 (MuseumShips) の外形も出さない
	var ships := MuseumShips.boxes_in(Rect2(origin.x, origin.z, Geo.tile_size(Z), Geo.tile_size(Z)))
	if not ships.is_empty():
		kept = kept.filter(func(it): return not MuseumShips.in_boxes(it.c, ships))
	# 有名な塔: 実寸の形に差し替え (まわりの OSM の形は消す)
	var n := float(1 << Z)
	for f in FAMOUS:
		var fx := int(floor((float(f.lon) + 180.0) / 360.0 * n))
		var la := deg_to_rad(float(f.lat))
		var fy := int(floor((1.0 - asinh(tan(la)) / PI) / 2.0 * n))
		if fx != tx or fy != ty:
			continue
		var w := Geo.to_world(f.lat, f.lon) - origin
		var c := Vector2(w.x, w.z)
		kept = kept.filter(func(it): return (it.c as Vector2).distance_to(c) > float(f.clear))
		var rings: Array = f.rings
		kept.append({c = c, pts = PackedVector2Array([c]), h = float(rings[rings.size() - 1][0]), minh = 0.0, roof_h = 0.0,
			seed = 0.5, wall = f.cols[0], roof = f.cols[0], lm = false, name = f.name,
			rings = rings, sides = f.sides, bands = f.bands, cols = f.cols})
	return kept


## 四角形 1 枚 (a, b が下、bt, at が上)。out = 外向きの目安。表 (時計回り) が外を向くよう並べる
static func _quad(m: Dictionary, a: Vector3, b: Vector3, bt: Vector3, at: Vector3, out: Vector3, col: Color, h: float, c: Vector2, rad: float) -> void:
	var n := (b - a).cross(bt - a)
	if n.length_squared() < 1e-6:
		n = (bt - a).cross(at - a)
	if n.length_squared() < 1e-8:
		return
	# Godot の表は時計回り: (b-a)x(c-a) が外向きと逆なら表
	var w0: int = m.v.size()
	if n.dot(out) < 0.0:
		m.v.append_array([a, b, bt, at])
	else:
		m.v.append_array([b, a, at, bt])
	n = n.normalized()
	if n.dot(out) < 0.0:
		n = -n
	for _k in 4:
		m.n.append(n)
		m.u.append(Vector2(h, 0.0))
		m.c.append(col)
		m.x.append_array([c.x, c.y, rad, 0.0])
	m.i.append_array([w0, w0 + 1, w0 + 2, w0, w0 + 2, w0 + 3])


static func _tri(m: Dictionary, a: Vector3, b: Vector3, d: Vector3, out: Vector3, col: Color, h: float, c: Vector2, rad: float, roof: float) -> void:
	var n := (b - a).cross(d - a)
	if n.length_squared() < 1e-8:
		return
	var w0: int = m.v.size()
	if n.dot(out) < 0.0:
		m.v.append_array([a, b, d])
	else:
		m.v.append_array([b, a, d])
	n = n.normalized()
	if n.dot(out) < 0.0:
		n = -n
	for _k in 3:
		m.n.append(n)
		m.u.append(Vector2(h, roof))
		m.c.append(col)
		m.x.append_array([c.x, c.y, rad, 0.0])
	m.i.append_array([w0, w0 + 1, w0 + 2])


## 建物の配列 → 網の配列 (別スレッドで呼ぶ)。ground = 建物ごとの地面の高さ
static func build_arrays(items: Array, ground: PackedFloat32Array) -> Array:
	var m := {v = PackedVector3Array(), n = PackedVector3Array(), u = PackedVector2Array(), c = PackedColorArray(),
		x = PackedFloat32Array(), i = PackedInt32Array()}
	for bi in items.size():
		var it: Dictionary = items[bi]
		var c: Vector2 = it.c
		var h: float = it.h
		var g := ground[bi]
		if it.has("rings"):
			_lathe(m, it, g)
			continue
		var pts: PackedVector2Array = it.pts
		var seed: float = it.seed
		var minh: float = it.minh
		var roof_h: float = it.roof_h
		var base := g + minh if minh > 0.0 else g - 3.0
		var top := g + h - roof_h
		var rad := 0.0
		for p in pts:
			rad = maxf(rad, p.distance_to(c))
		var wall: Color = it.wall
		wall.a = seed
		var roofc: Color = it.roof
		roofc.a = seed
		var n := pts.size()
		for i in n:
			var a := pts[i]
			var b := pts[(i + 1) % n]
			var d := b - a
			if d.length() < 0.01:
				continue
			# 時計回りの外周の外側 = 進む向きの左
			var out := Vector3(d.y, 0.0, -d.x)
			_quad(m, Vector3(a.x, base, a.y), Vector3(b.x, base, b.y), Vector3(b.x, top, b.y), Vector3(a.x, top, a.y), out, wall, h, c, rad)
			if roof_h > 0.0:
				_tri(m, Vector3(a.x, top, a.y), Vector3(b.x, top, b.y), Vector3(c.x, g + h, c.y), out + Vector3(0, d.length(), 0), roofc, h, c, rad, 1.0)
		if roof_h <= 0.0:
			var tri := Geometry2D.triangulate_polygon(pts)
			for k in range(0, tri.size(), 3):
				var p0 := pts[tri[k]]
				var p1 := pts[tri[k + 1]]
				var p2 := pts[tri[k + 2]]
				_tri(m, Vector3(p0.x, top, p0.y), Vector3(p1.x, top, p1.y), Vector3(p2.x, top, p2.y), Vector3.UP, roofc, h, c, rad, 1.0)
	if m.v.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = m.v
	arr[Mesh.ARRAY_NORMAL] = m.n
	arr[Mesh.ARRAY_TEX_UV2] = m.u
	arr[Mesh.ARRAY_COLOR] = m.c
	arr[Mesh.ARRAY_CUSTOM0] = m.x
	arr[Mesh.ARRAY_INDEX] = m.i
	return arr


## 有名な塔: 輪の並びを回して立てる (帯の色は高さで交互に)
static func _lathe(m: Dictionary, it: Dictionary, g: float) -> void:
	var c: Vector2 = it.c
	var h: float = it.h
	var sides: int = it.sides
	var bands: int = it.bands
	var cols: Array = it.cols
	var rings: Array = it.rings
	# 帯の境目にも輪を足す
	var rs: Array = []
	for k in rings.size():
		rs.append(rings[k])
		if bands > 0 and k + 1 < rings.size():
			var y0: float = rings[k][0]
			var y1: float = rings[k + 1][0]
			for bk in range(1, bands):
				var yb := h * bk / bands
				if yb > y0 + 0.1 and yb < y1 - 0.1:
					var f := (yb - y0) / (y1 - y0)
					rs.append([yb, lerpf(rings[k][1], rings[k + 1][1], f), rings[k][2]])
	var rad := float(rs[0][1])
	var rot := PI / sides   # 四角い塔は辺が東西南北を向く
	for k in rs.size() - 1:
		var y0: float = rs[k][0]
		var r0: float = rs[k][1]
		var y1: float = rs[k + 1][0]
		var r1: float = rs[k + 1][1]
		var ci: int = rs[k][2]
		var col: Color = cols[ci]
		if ci == 0 and bands > 0 and int(floor((y0 + y1) * 0.5 / h * bands)) % 2 == 1:
			col = cols[1]
		col.a = 0.5
		# 断面の外向き (r, y) = (dy, -dr)
		var pr := Vector2(y1 - y0, -(r1 - r0))
		for s in sides:
			var a0 := rot + TAU * s / sides
			var a1 := rot + TAU * (s + 1) / sides
			var d0 := Vector2(cos(a0), sin(a0))
			var d1 := Vector2(cos(a1), sin(a1))
			var dm := (d0 + d1).normalized()
			var out := Vector3(dm.x * pr.x, pr.y, dm.y * pr.x)
			var p0 := c + d0 * r0
			var p1 := c + d1 * r0
			var q0 := c + d0 * r1
			var q1 := c + d1 * r1
			_quad(m, Vector3(p0.x, g + y0, p0.y), Vector3(p1.x, g + y0, p1.y), Vector3(q1.x, g + y1, q1.y), Vector3(q0.x, g + y1, q0.y), out, col, h, c, rad)


## ランドマークのうち、カメラから max_d 以内で見かけの大きい (高さ / 距離) 順に n 個。{p: 世界の x, z, r: 半径, h: 高さ}
func landmarks(cam: Vector3, max_d: float, n: int) -> Array:
	var out: Array = []
	var c2 := Vector2(cam.x, cam.z)
	for k in _tiles:
		var t: Dictionary = _tiles[k]
		if not t.has("lms"):
			continue
		var kp := (k as String).split("/")
		var o := Geo.tile_origin(Z, int(kp[0]), int(kp[1]))
		for lm in t.lms:
			var p := Vector2(o.x, o.z) + (lm.c as Vector2)
			var d := p.distance_to(c2)
			if d < max_d:
				out.append({p = p, r = lm.r, h = lm.h, s = lm.h / maxf(d, 200.0)})
	out.sort_custom(func(a, b): return a.s > b.s)
	return out.slice(0, n)


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tiles.values():
		if t.mi:
			sh.tile(t.mi)
