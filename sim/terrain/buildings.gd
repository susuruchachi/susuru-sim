class_name Buildings
extends Node3D
## 建物と橋。OpenStreetMap の建物の形と高さ (OpenFreeMap のベクトルタイル, z14) を立体にする。橋は Bridges。
## 見ている所のまわりのタイルだけ。立体を作る計算は別のスレッドで行い、1 タイル = 1 つの網にまとめる (描く回数を減らす)。
## 地面の高さは Terrain から取る (細かい標高が読み込まれるまで待つ)。

const TILEJSON_URL := "https://tiles.openfreemap.org/planet"
const ATTRIBUTION := "建物: © OpenStreetMap contributors / OpenFreeMap"
const Z := 14
## 画質 (低・中・高) ごと: 建物を出す距離 [m]、近くですべて出す距離 (その先は高い建物だけ)
const RANGE: Array[float] = [2500.0, 4500.0, 7000.0]
const NEAR: Array[float] = [1200.0, 2000.0, 3000.0]
## 遠くのタイルで出す建物の高さの下限 [m]
const FAR_MIN_H := 15.0
## 影を描くタイル (タイルの端までの距離 [m])
const SHADOW_D := 400.0
## 地面の高さを測る格子 (タイルの一辺を G-1 等分)
const G := 17
const CG := 33
const PALETTE: Array[Color] = [
	Color(0.62, 0.61, 0.58), Color(0.70, 0.68, 0.63), Color(0.55, 0.54, 0.52), Color(0.74, 0.72, 0.68),
	Color(0.66, 0.60, 0.52), Color(0.58, 0.50, 0.42), Color(0.78, 0.77, 0.74), Color(0.48, 0.47, 0.46),
	Color(0.60, 0.55, 0.50), Color(0.52, 0.42, 0.36),
]

var terrain: Terrain
var camera: Camera3D
var quality := 1
var fetcher: TileFetcher
var material: ShaderMaterial
var bridge_material: ShaderMaterial
var _template := ""
## "x/y" → {state: 0 取得中 1 データあり 2 作成中 3 済, lod: 0 全部 / 1 高い建物だけ, mi, data, want_lod}
var _tiles := {}
var _timer := 0.0
var _busy := 0
## 日本の都市の本物の建物 (PLATEAU)。その範囲では OSM の箱の建物を出さない
var plateau: Plateau
var _covers_ver := -1
## 日本の都市の本物の橋 (PLATEAU)
var real_bridges: PlateauBridges
## 夜の街灯 (近くのタイルの分はここの子、遠くは z12 で StreetLights 自身が作る)
var lights: StreetLights


func _ready() -> void:
	material = ShaderMaterial.new()
	material.shader = load("res://sim/terrain/buildings.gdshader")
	real_bridges = PlateauBridges.new()
	real_bridges.name = "PlateauBridges"
	real_bridges.buildings = self
	add_child(real_bridges)
	bridge_material = ShaderMaterial.new()
	bridge_material.shader = load("res://sim/terrain/bridges.gdshader")
	bridge_material.set_shader_parameter("flags", real_bridges.flags_tex)
	fetcher = TileFetcher.new()
	fetcher.offline = DisplayServer.get_name() == "headless" or "--no-terrain" in OS.get_cmdline_user_args()
	add_child(fetcher)
	plateau = Plateau.new()
	plateau.name = "Plateau"
	plateau.buildings = self
	add_child(plateau)
	lights = StreetLights.new()
	lights.name = "StreetLights"
	lights.buildings = self
	add_child(lights)
	ask_template(fetcher, func(t: String): _template = t)


## OpenStreetMap のタイルの URL の型をもらう。通信に失敗したら、間をあけて何度でもやり直す
## (一度の失敗で、建物・川・海外の海岸線がずっと出ないままにならないように)
static func ask_template(f: TileFetcher, done: Callable, wait := 5.0) -> void:
	if not f.is_inside_tree():
		return
	var day := Time.get_date_string_from_system().replace("-", "")
	f.fetch([TILEJSON_URL], ["of/tilejson-%s.json" % day], func(body: PackedByteArray, _i: int):
		var j = JSON.parse_string(body.get_string_from_utf8()) if body.size() > 0 else null
		if j is Dictionary and j.get("tiles", []).size() > 0:
			done.call(j.tiles[0])
		elif not f.offline and f.is_inside_tree():
			f.get_tree().create_timer(wait).timeout.connect(func():
				if is_instance_valid(f):
					ask_template(f, done, minf(wait * 2.0, 60.0))))


func set_night(n: float) -> void:
	material.set_shader_parameter("night", n)
	lights.set_night(n)


func _process(delta: float) -> void:
	_sample_step()
	_timer -= delta
	if _timer > 0.0 or camera == null:
		return
	_timer = 0.3
	var cam := camera.global_position
	var rng: float = RANGE[quality]
	# 高い所からは建物は見分けられない (航空写真で十分)
	if cam.y > rng:
		for k in _tiles:
			if _tiles[k].mi:
				_tiles[k].mi.visible = false
		return
	var a := Geo.tile_at(Z, cam - Vector3(rng, 0, rng))
	var b := Geo.tile_at(Z, cam + Vector3(rng, 0, rng))
	var keep := {}
	# PLATEAU の範囲が増えたら OSM の建物を作り直す
	if plateau.covers_version() != _covers_ver:
		_covers_ver = plateau.covers_version()
		for k in _tiles:
			_tiles[k].lod = -1
	var s := Geo.tile_size(Z)
	for y in range(int(a.y), int(b.y) + 1):
		for x in range(int(a.x), int(b.x) + 1):
			var o := Geo.tile_origin(Z, x, y)
			var d := Vector2(maxf(maxf(o.x - cam.x, cam.x - o.x - s), 0.0), maxf(maxf(o.z - cam.z, cam.z - o.z - s), 0.0)).length()
			if d > rng:
				continue
			var key := "%d/%d" % [x, y]
			keep[key] = true
			# 影は近くのタイルだけ (影の届く距離は 60〜200 m。遠くの建物まで影の絵に描くと重い)
			if _tiles.has(key) and _tiles[key].mi:
				_tiles[key].mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality > 0 and d < SHADOW_D \
						else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var lod := 0 if d < NEAR[quality] else 1
			_want(key, x, y, lod)
	for k in _tiles.keys():
		if not keep.has(k) and _tiles[k].state != 2:
			if _tiles[k].mi:
				_tiles[k].mi.queue_free()
			if _tiles[k].lmi:
				_tiles[k].lmi.queue_free()
			_tiles.erase(k)


func _want(key: String, x: int, y: int, lod: int) -> void:
	if not _tiles.has(key):
		if _template.is_empty():
			return
		_tiles[key] = {state = 0, lod = -1, mi = null, lmi = null, data = null}
		var url := _template.replace("{z}", str(Z)).replace("{x}", str(x)).replace("{y}", str(y))
		fetcher.fetch([url], ["of/%d/%d/%d.pbf" % [Z, x, y]], func(body: PackedByteArray, _i: int):
			if not _tiles.has(key):
				return
			_tiles[key].data = body
			_tiles[key].state = 1)
		return
	var t: Dictionary = _tiles[key]
	if t.mi:
		t.mi.visible = true
	if t.lmi:
		t.lmi.visible = true
	if t.state == 2 or t.data == null or t.lod == lod or _busy >= 2:
		return
	if (t.data as PackedByteArray).is_empty():
		return
	# 地面の高さ (細かい標高が読み込まれてから)
	var o := Geo.tile_origin(Z, x, y)
	var s := Geo.tile_size(Z)
	if terrain and not terrain.has_fine_height(o + Vector3(s * 0.5, 0, s * 0.5), 12):
		return
	t.state = 2
	_busy += 1
	var ground := PackedFloat32Array()
	ground.resize(G * G)
	var cg := PackedFloat32Array()
	cg.resize(CG * CG)
	_sampling.append({key = key, x = x, y = y, lod = lod, ground = ground, cg = cg, i = 0})


## 地面の高さを調べている途中のタイル。1 枚に千点以上あるので、1 コマに SAMPLE_US [μs] ずつ
var _sampling: Array[Dictionary] = []
const SAMPLE_US := 1500


func _sample_step() -> void:
	if _sampling.is_empty():
		return
	var q := _sampling[0]
	var o := Geo.tile_origin(Z, q.x, q.y)
	var s := Geo.tile_size(Z)
	var ground: PackedFloat32Array = q.ground
	var cg: PackedFloat32Array = q.cg
	var n: int = q.i
	var t0 := Time.get_ticks_usec()
	while n < G * G + CG * CG and (n % 16 != 0 or Time.get_ticks_usec() - t0 < SAMPLE_US or n == int(q.i)):
		if n < G * G:
			var h := terrain.elev_at(o + Vector3(s * (n % G) / (G - 1), 0, s * (n / G) / (G - 1))) if terrain else 0.0
			ground[n] = 0.0 if is_nan(h) else maxf(h, 0.0)
		else:
			# 橋の高さを決めるための粗い地面 (タイルのまわり 1 枚分ずつ広く)
			var m := n - G * G
			var h := terrain.elev_at(o + Vector3(s * (3.0 * (m % CG) / (CG - 1) - 1.0), 0, s * (3.0 * (m / CG) / (CG - 1) - 1.0))) if terrain else 0.0
			cg[m] = 0.0 if is_nan(h) else h
		n += 1
	q.ground = ground
	q.cg = cg
	q.i = n
	if n >= G * G + CG * CG:
		_sampling.pop_front()
		_start_build(q.key, q.x, q.y, q.lod, ground, cg)


func _start_build(key: String, x: int, y: int, lod: int, ground: PackedFloat32Array, cg: PackedFloat32Array) -> void:
	var t: Dictionary = _tiles[key]
	var o := Geo.tile_origin(Z, x, y)
	var s := Geo.tile_size(Z)
	var gr := Bridges.Ground.new()
	gr.g = ground
	gr.n = G
	gr.cn = CG
	gr.cg = cg
	gr.real = real_bridges.cells(x, y)
	gr.tile = Vector2i(x, y)
	gr.canal = PanamaCanal.bridge_info(Rect2(o.x, o.z, s, s))
	var skip: Array = []
	for r in plateau.covers_in(Rect2(o.x, o.z, s, s)):
		skip.append(Rect2((r as Rect2).position - Vector2(o.x, o.z), (r as Rect2).size))
	# 保存船の外形 (地図では建物) は消す (船はコードで組み立てて置く)
	var drop := MuseumShips.boxes_in(Rect2(o.x, o.z, s, s))
	# 作り込んだ名所の足元の建物も消す
	var clears := Landmarks.clears_in(Rect2(o.x, o.z, s, s))
	var data: PackedByteArray = t.data
	var style := CityStyle.at(o + Vector3(s * 0.5, 0, s * 0.5))
	BgJobs.fire(func():
		var arr := build_arrays(data, s, ground, 0.0 if lod == 0 else FAR_MIN_H, skip, drop, style, clears)
		var br := Bridges.build(data, s, gr)
		var lt := StreetLights.build(data, s, ground, G, lod != 0)
		_done.call_deferred(key, x, y, lod, arr, br, lt))


func _done(key: String, x: int, y: int, lod: int, arr: Array, br: Array, lt: Array = []) -> void:
	_busy -= 1
	if not _tiles.has(key):
		return
	var t: Dictionary = _tiles[key]
	t.state = 1
	t.lod = lod
	if t.mi:
		t.mi.queue_free()
		t.mi = null
	if t.lmi:
		t.lmi.queue_free()
		t.lmi = null
	if not lt.is_empty():
		t.lmi = StreetLights.make_instance(lt, StreetLights.material())
		t.lmi.position = Geo.tile_origin(Z, x, y)
		lights.add_child(t.lmi)
	if arr.is_empty() and br.is_empty():
		return
	var mesh := ArrayMesh.new()
	if not arr.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		mesh.surface_set_material(0, material)
	if not br.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, br, [], {}, Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		mesh.surface_set_material(mesh.get_surface_count() - 1, bridge_material)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Geo.tile_origin(Z, x, y)
	add_child(mi)
	t.mi = mi


## ベクトルタイルの建物 → 網の配列 (別スレッドで呼ぶ)。ground = タイルの地面の高さ G x G
## style = 地域ごとの見た目 (CityStyle)。
## skip = PLATEAU の建物がある範囲 (タイルの中の座標 [m])。中心がそこにある建物は印を付け、近くではシェーダーが消す
static func build_arrays(data: PackedByteArray, size: float, ground: PackedFloat32Array, min_h: float, skip: Array = [], drop: Array[Transform2D] = [], style: Dictionary = CityStyle.DEFAULT, clears: Array[Vector3] = []) -> Array:
	var layer := Mvt.read_polygons(data, "building")
	var ext := float(layer.extent)
	var k := size / ext
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var custom := PackedFloat32Array()
	var walls_c: Array = style.walls
	# 壁の UV2.y: 0.25 = 縦長の窓
	var wall_kind := 0.25 if style.tall_win else 0.0
	for f in layer.features:
		var props: Dictionary = f.props
		if props.get("hide_3d", false):
			continue
		var top_h := float(props.get("render_height", 6))
		var bot_h := float(props.get("render_min_height", 0))
		if top_h < min_h or top_h - bot_h < 1.0:
			continue
		var tagcol = props.get("colour", null)
		for poly in f.polys:
			var outer: PackedVector2Array = poly[0]
			# タイルの外にはみ出した分 (隣のタイルと重なる部分) は外周の中心で判定
			var c := Vector2.ZERO
			for p in outer:
				c += p
			c /= outer.size()
			if c.x < 0 or c.y < 0 or c.x >= ext or c.y >= ext:
				continue
			var dropped := Landmarks.cleared(c * k, clears) or MuseumShips.in_boxes(c * k, drop)
			if dropped:
				continue
			var covered := 0.0
			for r in skip:
				if (r as Rect2).has_point(c * k):
					covered = 1.0
					break
			var v_start := verts.size()
			var seed := fmod(absf(sin(c.x * 12.9898 + c.y * 78.233)) * 43758.5453, 1.0)
			var col: Color = walls_c[int(seed * walls_c.size()) % walls_c.size()]
			if tagcol is String:
				col = Color.from_string(tagcol, col).lerp(col, 0.35)
			if top_h > 45.0 and seed > 0.35:
				col = col.lerp(Color(0.45, 0.5, 0.55), 0.5)   # 高層ビルはガラスと金属の灰色寄り
			col.a = seed
			# 地面: 外周の頂点の中で一番低い所 (斜面で浮かないよう少し埋める)
			var gmin := INF
			for p in outer:
				gmin = minf(gmin, _ground(ground, p / ext))
			var base := gmin - 1.0 + bot_h
			var top := gmin + top_h
			var hh := top - base
			# 勾配屋根: 低くてほぼ四角い建物だけ (中庭や複雑な形は平らなまま)
			var rise := 0.0
			var box := {}
			if bot_h <= 0.0 and poly.size() == 1 and top_h <= style.pitched_h and top_h >= 3.0 and fmod(seed * 17.31, 1.0) < style.pitched:
				box = CityStyle.oriented_box(outer)
				if box.fill > 0.85 and box.w * k > 1.5 and box.w * k < 9.0:
					rise = minf(box.w * k * style.slope, top_h * 0.45)
			for ring in poly:
				_walls(ring, k, base, top - rise, hh - rise, col, verts, norms, uvs, uv2s, cols, idx, wall_kind)
			if rise > 0.0:
				var roofs: Array = style.roofs
				var rc: Color = roofs[int(seed * 91.7) % roofs.size()]
				rc.a = seed
				_gable(box, k, top - rise, top, hh, col, rc, wall_kind, verts, norms, uvs, uv2s, cols, idx)
				for v in verts.size() - v_start:
					custom.append_array([c.x * k, c.y * k, covered, 0.0])
				continue
			# 屋根
			var tri := Geometry2D.triangulate_polygon(outer)
			if tri.is_empty():
				for v in verts.size() - v_start:
					custom.append_array([c.x * k, c.y * k, covered, 0.0])
				continue
			var b0 := verts.size()
			for p in outer:
				verts.append(Vector3(p.x * k, top, p.y * k))
				norms.append(Vector3.UP)
				uvs.append(Vector2(p.x * k, p.y * k))
				uv2s.append(Vector2(top_h, 1.0))
				cols.append(col)
			# 外周は y 下向きで時計回り = 上から見て時計回り。Godot の表は時計回り
			for t in tri:
				idx.append(b0 + t)
			for v in verts.size() - v_start:
				custom.append_array([c.x * k, c.y * k, covered, 0.0])
	if verts.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_TEX_UV2] = uv2s
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_CUSTOM0] = custom
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


static func _walls(ring: PackedVector2Array, k: float, base: float, top: float, hh: float, col: Color,
		verts: PackedVector3Array, norms: PackedVector3Array, uvs: PackedVector2Array,
		uv2s: PackedVector2Array, cols: PackedColorArray, idx: PackedInt32Array, kind := 0.0) -> void:
	var along := 0.0
	var n := ring.size()
	for i in n:
		var a := ring[i] * k
		var b := ring[(i + 1) % n] * k
		var d := b - a
		var l := d.length()
		if l < 0.05:
			continue
		# 外周 (時計回り, y 下向き) の外側 = 進む向きの左 = (d.y, -d.x)
		var nn := Vector3(d.y, 0, -d.x) / l
		var v0 := verts.size()
		verts.append_array([Vector3(a.x, base, a.y), Vector3(b.x, base, b.y), Vector3(b.x, top, b.y), Vector3(a.x, top, a.y)])
		for _j in 4:
			norms.append(nn)
			uv2s.append(Vector2(hh, kind))
			cols.append(col)
		uvs.append_array([Vector2(along, 0), Vector2(along + l, 0), Vector2(along + l, hh), Vector2(along, hh)])
		along += l
		idx.append_array([v0, v0 + 1, v0 + 2, v0, v0 + 2, v0 + 3])


## 切妻屋根: 長方形 box の長い向きに棟を通す。軒は外へ少し出し、妻側の三角は壁の色で塞ぐ
static func _gable(box: Dictionary, k: float, eave: float, ridge: float, hh: float, col: Color, roof: Color, kind: float,
		verts: PackedVector3Array, norms: PackedVector3Array, uvs: PackedVector2Array,
		uv2s: PackedVector2Array, cols: PackedColorArray, idx: PackedInt32Array) -> void:
	const OVER := 0.35
	var c: Vector2 = box.c * k
	var u: Vector2 = box.u
	var v := Vector2(-u.y, u.x)
	var l: float = box.l * k
	var w: float = box.w * k
	var rise := ridge - eave
	var drop := rise * OVER / w
	var run := Vector2(w + OVER, rise + drop).length()
	for side in [1.0, -1.0]:
		var sd: Vector2 = v * side
		var a := c - u * (l + OVER) + sd * (w + OVER)
		var b := c + u * (l + OVER) + sd * (w + OVER)
		var ra := c - u * (l + OVER)
		var rb := c + u * (l + OVER)
		var nn := Vector3(sd.x * rise, w, sd.y * rise).normalized()
		var v0 := verts.size()
		verts.append_array([Vector3(a.x, eave - drop, a.y), Vector3(b.x, eave - drop, b.y), Vector3(rb.x, ridge, rb.y), Vector3(ra.x, ridge, ra.y)])
		uvs.append_array([Vector2(0, 0), Vector2(l * 2.0, 0), Vector2(l * 2.0, run), Vector2(0, run)])
		for _j in 4:
			norms.append(nn)
			uv2s.append(Vector2(hh, 2.0))
			cols.append(roof)
		# v = u を 90° 回した向きなので、反対側は順番を逆にして表を外に向ける
		if side > 0.0:
			idx.append_array([v0, v0 + 2, v0 + 1, v0, v0 + 3, v0 + 2])
		else:
			idx.append_array([v0, v0 + 1, v0 + 2, v0, v0 + 2, v0 + 3])
	for e in [1.0, -1.0]:
		var ed: Vector2 = u * e
		var m := c + ed * l
		var p := m + v * w
		var q := m - v * w
		var v0 := verts.size()
		verts.append_array([Vector3(p.x, eave, p.y), Vector3(q.x, eave, q.y), Vector3(m.x, ridge, m.y)])
		# 窓は描かない (UV の高さを壁の上の端に置く)
		uvs.append_array([Vector2(0, hh), Vector2(w * 2.0, hh), Vector2(w, hh)])
		for _j in 3:
			norms.append(Vector3(ed.x, 0, ed.y))
			uv2s.append(Vector2(hh, kind))
			cols.append(col)
		idx.append_array([v0, v0 + 1, v0 + 2] if e < 0.0 else [v0, v0 + 2, v0 + 1])


static func _ground(g: PackedFloat32Array, uv: Vector2) -> float:
	var p := uv.clamp(Vector2.ZERO, Vector2.ONE) * (G - 1)
	var i := mini(int(p.x), G - 2)
	var j := mini(int(p.y), G - 2)
	var f := p - Vector2(i, j)
	var h0 := lerpf(g[j * G + i], g[j * G + i + 1], f.x)
	var h1 := lerpf(g[(j + 1) * G + i], g[(j + 1) * G + i + 1], f.x)
	return lerpf(h0, h1, f.y)


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tiles.values():
		if t.mi:
			sh.tile(t.mi)
		if t.lmi:
			sh.tile(t.lmi)
