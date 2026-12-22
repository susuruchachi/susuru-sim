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
	+ "way[\"man_made\"~\"^(tower|mast|chimney)$\"][\"height\"](if:number(t[\"height\"])>=50)({b});" \
	+ "node[\"man_made\"~\"^(tower|mast|chimney)$\"][\"height\"](if:number(t[\"height\"])>=50)({b});" \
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
	var cache := "sky/%d/%d/%d.json" % [Z, tx, ty]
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
		WorkerThreadPool.add_task(func():
			# 計算の途中で原点が移ったら、やり直す
			var ep := Geo.epoch
			var items = parse(body, Geo.tile_origin(Z, tx, ty))
			while ep != Geo.epoch:
				ep = Geo.epoch
				items = parse(body, Geo.tile_origin(Z, tx, ty))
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
			var h := terrain.height_at(o + Vector3(c.x, 0.0, c.y))
			t.ground[t.gi] = 0.0 if is_nan(h) else maxf(h, 0.0)
			t.gi += 1
			budget -= 1
		if t.gi >= items.size():
			t.state = 3
			var ground: PackedFloat32Array = t.ground
			WorkerThreadPool.add_task(func():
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


## Overpass の答え → 建物の配列 {c: 中心, pts: 凸包 (タイル内の x, z [m]), h, taper, seed}。壊れた答えなら null
static func parse(body: PackedByteArray, origin: Vector3):
	var data = JSON.parse_string(body.get_string_from_utf8())
	if not (data is Dictionary) or not data.has("elements"):
		return null
	var out: Array = []
	var seen := {}
	for el in data.elements:
		var tags: Dictionary = el.get("tags", {})
		var h := _height(tags)
		if h < 25.0 or h > 1000.0:
			continue
		var mm: String = tags.get("man_made", "")
		var pts := PackedVector2Array()
		if el.has("geometry"):
			for g in el.geometry:
				if g is Dictionary:
					var w := Geo.to_world(g.lat, g.lon) - origin
					pts.append(Vector2(w.x, w.z))
			if pts.size() < 3:
				continue
			pts = Geometry2D.convex_hull(pts)
			if pts.size() > 1 and pts[0].is_equal_approx(pts[pts.size() - 1]):
				pts.resize(pts.size() - 1)
			# 8 角まで間引く (遠目には十分)
			if pts.size() > 8:
				var red := PackedVector2Array()
				for i in 8:
					red.append(pts[int(i * pts.size() / 8.0)])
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
		var c := Vector2.ZERO
		for p in pts:
			c += p
		c /= pts.size()
		# 同じ建物が建物と塔の両方で入ることがある
		var ck := Vector2i(c / 5.0)
		if seen.has(ck):
			continue
		seen[ck] = true
		var taper := 1.0
		if mm == "tower" or mm == "mast":
			taper = 0.25
		elif mm == "chimney":
			taper = 0.6
		var seed := fmod(absf(sin(c.x * 12.9898 + c.y * 78.233)) * 43758.5453, 1.0)
		out.append({c = c, pts = pts, h = h, taper = taper, seed = seed})
	return out


## 建物の配列 → 網の配列 (別スレッドで呼ぶ)。ground = 建物ごとの地面の高さ
static func build_arrays(items: Array, ground: PackedFloat32Array) -> Array:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uv2s := PackedVector2Array()
	var cols := PackedColorArray()
	var custom := PackedFloat32Array()
	var idx := PackedInt32Array()
	for bi in items.size():
		var it: Dictionary = items[bi]
		var pts: PackedVector2Array = it.pts
		var c: Vector2 = it.c
		var h: float = it.h
		var seed: float = it.seed
		var base := ground[bi] - 3.0
		var top := ground[bi] + h
		var rad := 0.0
		for p in pts:
			rad = maxf(rad, p.distance_to(c))
		var col: Color = PALETTE[int(seed * PALETTE.size()) % PALETTE.size()]
		if h > 60.0 and seed > 0.4:
			col = col.lerp(Color(0.46, 0.54, 0.62), 0.5)   # 高層ビルはガラスの青灰色
		col.a = seed
		var tp := PackedVector2Array()
		for p in pts:
			tp.append(c + (p - c) * it.taper)
		# 凸包の向き: 上から見て (x 右, z 下) 時計回りなら外積が正
		var area := 0.0
		for i in pts.size():
			var p0 := pts[i]
			var p1 := pts[(i + 1) % pts.size()]
			area += p0.x * p1.y - p1.x * p0.y
		var cw := area > 0.0
		var v0 := verts.size()
		var n := pts.size()
		for i in n:
			var j := (i + 1) % n
			var a := pts[i] if cw else pts[n - 1 - i]
			var b := pts[j] if cw else pts[n - 1 - j]
			var at := tp[i] if cw else tp[n - 1 - i]
			var bt := tp[j] if cw else tp[n - 1 - j]
			var d := b - a
			if d.length() < 0.01:
				continue
			var nn := Vector3(d.y, 0.0, -d.x).normalized()
			var w0 := verts.size()
			verts.append_array([Vector3(a.x, base, a.y), Vector3(b.x, base, b.y), Vector3(bt.x, top, bt.y), Vector3(at.x, top, at.y)])
			for _k in 4:
				norms.append(nn)
				uv2s.append(Vector2(h, 0.0))
				cols.append(col)
			idx.append_array([w0, w0 + 1, w0 + 2, w0, w0 + 2, w0 + 3])
		# 屋根 (凸なので扇形)
		var r0 := verts.size()
		for i in n:
			var p := tp[i] if cw else tp[n - 1 - i]
			verts.append(Vector3(p.x, top, p.y))
			norms.append(Vector3.UP)
			uv2s.append(Vector2(h, 1.0))
			cols.append(col)
		for i in range(1, n - 1):
			idx.append_array([r0, r0 + i, r0 + i + 1])
		for _k in verts.size() - v0:
			custom.append_array([c.x, c.y, rad, 0.0])
	if verts.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV2] = uv2s
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_CUSTOM0] = custom
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tiles.values():
		if t.mi:
			sh.tile(t.mi)
