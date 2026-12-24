class_name PlateauBridges
extends Node3D
## 日本の都市の本物の橋と高架 (国土交通省 PLATEAU の橋梁モデル)。写真の貼られた立体を b3dm のまま取って出す。
## どこにどのタイルがあるかは plateau_bridges.json (tools/make_plateau_bridges.py で作る)。
## OSM から推定した橋 (Bridges) のうち、本物がある所の部分には番号が付いていて、
## その番号のタイルを出している間だけシェーダーで消える (読み込み前・遠く・通信できない時は推定の橋が残る)。
## 高さは楕円体高からジオイド高を引いた標高をそのまま使う (地面には合わせない: 桁の高さが本物になる)。

const INDEX_PATH := "res://sim/terrain/plateau_bridges.json"
## 画質 (低・中・高) ごと: 出す距離 [m]。長い橋 (BIG 以上) は BIG_K 倍遠くから
const RANGE: Array[float] = [1200.0, 2000.0, 3500.0]
const BIG := 400.0
const BIG_K := 4.0
const TEX_MAX: Array[int] = [512, 1024, 2048]
const TEX_MAX_MOBILE: Array[int] = [256, 512, 1024]
const MAX_LOADED: Array[int] = [20, 40, 80]
const MAX_LOADED_MOBILE: Array[int] = [12, 20, 40]
const MAX_FETCH := 2
## 1 つのます目 (z14 のタイルの 1/256)
const N := 256
## 番号の印の画像の幅 (タイルの数より大きいこと)
const FLAGS := 1024
const RETRY_MS := 60000

var buildings: Buildings
## 出しているタイルの印 (番号の所が 1)。Buildings の橋の材料が読む
var flags_tex: ImageTexture
var _flags: Image
var _tiles: Array = []
var _rects: Array[Rect2] = []
var _epoch := -1
var _timer := 0.0
var _fetching := 0
var _decoding := false
## ます目の表: "x/y" → [始まり, 数]
var _spans := {}
var _cx := PackedByteArray()
var _cy := PackedByteArray()
var _ci := PackedByteArray()
var _ch := PackedByteArray()


func _init() -> void:
	_flags = Image.create(FLAGS, 1, false, Image.FORMAT_L8)
	flags_tex = ImageTexture.create_from_image(_flags)
	var j = JSON.parse_string(FileAccess.get_file_as_string(INDEX_PATH))
	if not (j is Dictionary):
		return
	for t in j.tiles:
		_tiles.append({url = t.u, r = t.r, g = float(t.g), big = float(t.big), drop = t.drop,
			state = 0, mi = null, data = PackedByteArray(), t0 = 0})
	var n := int(j.n)
	var raw := Marshalls.base64_to_raw(j.cells).decompress(n * 10, FileAccess.COMPRESSION_GZIP)
	if raw.size() != n * 10 or _tiles.size() >= FLAGS:
		_tiles.clear()
		return
	_cx = raw.slice(n * 4, n * 5)
	_cy = raw.slice(n * 5, n * 6)
	_ci = raw.slice(n * 6, n * 8)
	_ch = raw.slice(n * 8)
	var last := -1
	var sp: Array = []
	for i in n:
		var tx := raw.decode_u16(i * 2)
		var ty := raw.decode_u16((n + i) * 2)
		if tx << 16 | ty != last:
			last = tx << 16 | ty
			sp = [i, 0]
			_spans["%d/%d" % [tx, ty]] = sp
		sp[1] += 1


## z14 のタイル x, y の中で本物の橋がある所: ます (行 * N + 列) → Vector2(番号 + 1, 床版の標高 m)
func cells(x: int, y: int) -> Dictionary:
	var out := {}
	var sp = _spans.get("%d/%d" % [x, y])
	if sp == null:
		return out
	for i in range(sp[0], sp[0] + sp[1]):
		out[_cy[i] * N + _cx[i]] = Vector2(_ci.decode_u16(i * 2) + 1, _ch.decode_s16(i * 2) * 0.1)
	return out


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or buildings == null or buildings.camera == null or _tiles.is_empty():
		return
	_timer = 0.5
	if _epoch != Geo.epoch:
		_epoch = Geo.epoch
		_rects.clear()
		for t in _tiles:
			_rects.append(Plateau._rect_ll(t.r[0], t.r[1], t.r[2], t.r[3]))
	var cam := buildings.camera.global_position
	var q := buildings.quality
	var want: Array = []
	for i in _tiles.size():
		var t: Dictionary = _tiles[i]
		var rng := RANGE[q] * (BIG_K if t.big >= BIG else 1.0)
		var d := Vector2(Plateau._rect_dist(_rects[i], Vector2(cam.x, cam.z)), cam.y).length()
		d = minf(d, _focus_dist(_rects[i]))
		if d < rng:
			want.append([d / rng, i])
		elif t.mi and d > rng * 1.15:
			_drop(t)
	want.sort_custom(func(a, b): return a[0] < b[0])
	var cap := (MAX_LOADED_MOBILE if OS.has_feature("mobile") else MAX_LOADED)[q]
	for w in want.slice(cap):
		_drop(_tiles[w[1]])
	for w in want.slice(0, cap):
		_advance(w[1])
	_update_flags()


## 双眼鏡で覗いている帯に入っていれば 0
func _focus_dist(r: Rect2) -> float:
	var p := buildings.plateau
	if p == null or p.focus_r <= 0.0:
		return INF
	var a := Vector2(p.focus.x, p.focus.y)
	var b := Vector2(p.focus.z, p.focus.w)
	var n := maxi(ceili(a.distance_to(b) / p.focus_r), 1)
	for k in n + 1:
		if Plateau._rect_dist(r, a.lerp(b, float(k) / n)) < p.focus_r:
			return 0.0
	return INF


func _drop(t: Dictionary) -> void:
	if t.mi:
		t.mi.queue_free()
		t.mi = null
		t.state = 0


func _update_flags() -> void:
	var changed := false
	for i in _tiles.size():
		var on := Color.WHITE if _tiles[i].mi else Color.BLACK
		if _flags.get_pixel(i + 1, 0) != on:
			_flags.set_pixel(i + 1, 0, on)
			changed = true
	if changed:
		flags_tex.update(_flags)


## state: 0 まだ 1 取得中 2 取れた 3 解いている 4 済 -1 失敗 (しばらくしてやり直す)
func _advance(i: int) -> void:
	var t: Dictionary = _tiles[i]
	match t.state:
		-1:
			if Time.get_ticks_msec() - int(t.t0) > RETRY_MS:
				t.state = 0
		0:
			if _fetching >= MAX_FETCH:
				return
			t.state = 1
			_fetching += 1
			buildings.fetcher.fetch([t.url], ["plateau/%s.b3dm" % (t.url as String).md5_text()], func(body: PackedByteArray, _n: int):
				_fetching -= 1
				t.data = body
				t.state = 2
				if body.is_empty():
					_fail(t))
		2:
			if _decoding:
				return
			_decoding = true
			t.state = 3
			var data: PackedByteArray = t.data
			t.data = PackedByteArray()
			var mobile := OS.has_feature("mobile")
			var tex_max := (TEX_MAX_MOBILE if mobile else TEX_MAX)[buildings.quality]
			var geoid: float = t.g
			var drop: Array = t.drop
			WorkerThreadPool.add_task(func():
				var res := Plateau.parse_tile(data, tex_max, mobile, Plateau.IDENTITY, true)
				var arrs := [] if res.is_empty() else make_arrays(res, geoid, drop)
				_built.call_deferred(i, res, arrs))


func _fail(t: Dictionary) -> void:
	t.state = -1
	t.t0 = Time.get_ticks_msec()


## 標高に直した網の配列。drop = 使わない橋の番号 (ほかのタイルにある)
static func make_arrays(res: Dictionary, geoid: float, drop: Array) -> Array:
	if not drop.is_empty():
		var skip := {}
		for b in drop:
			skip[int(b)] = true
		for pr in res.prims:
			var idx := PackedInt32Array()
			var src: PackedInt32Array = pr.idx
			for k in range(0, src.size() - 2, 3):
				if not skip.has(pr.batch[src[k]]):
					idx.append_array([src[k], src[k + 1], src[k + 2]])
			pr.idx = idx
	var dy := PackedFloat32Array()
	dy.resize(res.centers.size())
	dy.fill(-geoid)
	return Plateau.build_meshes(res, dy).filter(func(a): return not a.arr[Mesh.ARRAY_INDEX].is_empty())


func _built(i: int, res: Dictionary, arrs: Array) -> void:
	_decoding = false
	var t: Dictionary = _tiles[i]
	if arrs.is_empty():
		_fail(t)
		return
	var mesh := ArrayMesh.new()
	var mats := {}
	for a in arrs:
		a.arr[Mesh.ARRAY_CUSTOM0] = null
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a.arr)
		if not mats.has(a.img):
			mats[a.img] = _material(res.images.get(a.img))
		mesh.surface_set_material(mesh.get_surface_count() - 1, mats[a.img])
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Geo.to_world(res.lat, res.lon)
	add_child(mi)
	t.mi = mi
	t.state = 4
	_update_flags()


func _material(img: Image) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.roughness = 0.9
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if img == null:
		m.albedo_color = Color(0.6, 0.6, 0.58)
		return m
	# 圧縮は主スレッドで (別スレッドだとまれに止まる。Plateau._built と同じ)
	if img.get_width() >= 256 and not img.is_compressed():
		img.compress(Image.COMPRESS_ETC2 if OS.has_feature("mobile") else Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)
	m.albedo_texture = ImageTexture.create_from_image(img)
	return m


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tiles:
		if t.mi:
			sh.tile(t.mi)
	_timer = 0.0
