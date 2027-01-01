class_name Terrain
extends Node3D
## 実在の地形。地図タイルを見ている所のまわりだけ読み込み、近くは細かく遠くは粗く描く (四分木の LOD)。
## - 高さ: 日本は地理院の標高タイル (10 m 格子, 海岸線が正確)、ほかは Mapzen Terrarium (AWS Open Data, 世界中・海底つき)
## - 色: 地理院タイル「シームレス空中写真」(日本)、無い所は Sentinel-2 cloudless (EOX)
## 取ったタイルは user://tiles/ に保存する。ネットが無ければ地形は出ない (海だけになる)。

const HEIGHT_URL := "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/%d/%d/%d.png"
## 地理院の標高タイル (日本の陸、10 m 格子)。海は「値なし」
const GSI_DEM_URL := "https://cyberjapandata.gsi.go.jp/xyz/dem_png/%d/%d/%d.png"
const GSI_PHOTO_URL := "https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/%d/%d/%d.jpg"
const EOX_URL := "https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2020_3857/default/g/%d/%d/%d.jpg"
const ATTRIBUTION := "地形: 地理院タイル (標高) / Mapzen Terrarium (SRTM, GEBCO ほか)  写真: 地理院タイル / Sentinel-2 cloudless by EOX (Copernicus 2020)  建物: © OpenStreetMap contributors / OpenFreeMap, 国土交通省 Project PLATEAU, City of Helsinki (CC BY 4.0), Freie und Hansestadt Hamburg LGV (dl-de/by-2-0), NYC OTI, City of Seattle, © Environment Agency (OGL v3.0)  水深: GMRT / EMODnet Bathymetry"

const ROOT_Z := 8
const HEIGHT_MAX_Z := 14
const IMG_MAX_Z := 17
## 画質 (低・中・高) ごと: 一番細かいタイルの段 / 細かくする距離 (タイルの大きさの何倍まで) / 1 枚の網の目の数
const MAX_Z: Array[int] = [15, 16, 16]
const LOD_K: Array[float] = [1.0, 1.4, 2.0]
const GRID_N: Array[int] = [16, 24, 32]
## 覚えておくタイルの数 (超えたら長く使っていないものから捨てる)
const MAX_RES := 360

## 地形を見る範囲 [m] (カメラの far と同じにする)
var view_range := 60000.0
var quality := 1
var camera: Camera3D

var fetcher: TileFetcher
## 高さ・写真のタイルを開いて直す計算 (別スレッド)
var jobs: BgJobs
## 海底の深さ (高さのタイルで海 = 0 m の所を埋める)
var bathy: Bathymetry
var _shader: Shader
var _mesh: ArrayMesh
## "h/z/x/y" / "i/z/x/y" → {state: 0 待ち 1 取得中 2 済 3 無し, tex, img, used}
var _res := {}
## "z/x/y" → MeshInstance3D
var _tiles := {}
var _tick := 0
var _timer := 0.0
var _fight_k := 0.0
var _label: Label
## OpenFreeMap のベクトルタイルの URL ({z}/{x}/{y})。新しい埋立地を水域から足すのに使う (LandMask)
var _of_template := ""
## 埋立地を足すのは、この段から (粗いタイルは水域の形も粗い)
const MASK_MIN_Z := 10


func _ready() -> void:
	_shader = load("res://sim/terrain/terrain.gdshader")
	fetcher = TileFetcher.new()
	fetcher.name = "Fetcher"
	fetcher.offline = DisplayServer.get_name() == "headless" or "--no-terrain" in OS.get_cmdline_user_args()
	add_child(fetcher)
	jobs = BgJobs.new()
	add_child(jobs)
	bathy = Bathymetry.new()
	bathy.name = "Bathymetry"
	add_child(bathy)
	# OpenGL は深さの精度が粗い (24 bit、手前ほど細かい)。Vulkan/Metal (Mobile) は反転 Z の浮動小数で十分細かい
	_fight_k = 4.0 / 16777216.0 if GraphicsQuality.is_compat() else 0.0
	set_quality(quality)
	Buildings.ask_template(fetcher, func(t: String):
		_of_template = t
		for k in _res.keys():
			if _res[k].get("gsi", false) and _res[k].state == 2:
				_fill_reclaimed(k)
			elif k.begins_with("h/") and _res[k].state == 2 and not _res[k].get("enc", false) \
					and int(k.split("/")[1]) >= MASK_MIN_Z:
				# 水域を知る前に来た海外のタイルは取り直す (海岸線を決め直す)
				_res.erase(k))
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_label = Label.new()
	_label.text = ATTRIBUTION
	_label.add_theme_font_size_override("font_size", 10)
	_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_label.offset_right = -4
	_label.offset_bottom = -2
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.visibility_layer |= Screenshot.KEEP_LAYER  # スクショにも出典を残す
	layer.add_child(_label)


func set_quality(q: int) -> void:
	quality = clampi(q, 0, 2)
	_mesh = _make_grid(GRID_N[quality])
	for t in _tiles.values():
		t.mesh = _mesh
		if t.material_override:
			t.material_override.set_shader_parameter("grid_n", float(GRID_N[quality]))


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or camera == null:
		return
	_timer = 0.15
	_tick += 1
	_update(camera.global_position)
	if not Flight.rush:   # 速く飛んでいる間は、通り過ぎるだけの海底を取りに行かない
		bathy.prefetch(camera.global_position, 2500.0)


# ---------------------------------------------------------------- 選ぶ

func _update(cam: Vector3) -> void:
	_k0 = Geo.k0()
	_cam_mx = Geo.merc_x(Geo.origin_lon) + cam.x / _k0
	_cam_my = Geo.merc_y(Geo.origin_lat) - cam.z / _k0
	if _names.size() > 20000:
		_names.clear()
	var desired := {}   # "z/x/y" → 細かくするか (true = 子に分ける)
	var need: Array = []   # [z, 距離, 鍵]
	var a := Geo.tile_at(ROOT_Z, cam - Vector3(view_range, 0, view_range))
	var b := Geo.tile_at(ROOT_Z, cam + Vector3(view_range, 0, view_range))
	var n := 1 << ROOT_Z
	var roots: Array = []
	for y in range(maxi(int(a.y), 0), mini(int(b.y), n - 1) + 1):
		for x in range(floori(a.x), floori(b.x) + 1):
			var xx := posmod(x, n)
			roots.append(Vector3i(xx, y, ROOT_Z))
			_desire(ROOT_Z, xx, y, cam, desired, need)
	# 取るもの: 粗い段から、近い順に
	need.sort_custom(func(p, q): return p[0] < q[0] or (p[0] == q[0] and p[1] < q[1]))
	for e in need:
		# 保存してあるタイルも、一度に全部は開かない
		if fetcher.busy() >= 10 or fetcher.reading() + jobs.pending() >= 24:
			break
		_request(e[2])
	# 描くもの
	var show := {}
	for r in roots:
		var got = _collect(r.z, r.x, r.y, desired)
		if got != null:
			for k in got:
				show[k] = true
	for k in show:
		if not _tiles.has(k):
			_tiles[k] = _make_tile(k)
		_tiles[k].visible = true
	for k in _tiles.keys():
		if not show.has(k):
			_tiles[k].queue_free()
			_tiles.erase(k)
	_evict()


## 選ぶ間のカメラの場所 (メルカトル) と縮尺
var _cam_mx := 0.0
var _cam_my := 0.0
var _k0 := 1.0
## タイル (x, y, z) → ["z/x/y", 高さの鍵, 写真の鍵]。1 回選ぶのに何百枚も見るので、文字列を毎回は作らない
var _names := {}


func _name_of(z: int, x: int, y: int) -> PackedStringArray:
	var v := Vector3i(x, y, z)
	var n = _names.get(v)
	if n == null:
		n = PackedStringArray(["%d/%d/%d" % [z, x, y], _hkey(z, x, y), _ikey(z, x, y)])
		_names[v] = n
	return n


## タイルの範囲とカメラの距離 [m]
func _dist(z: int, x: int, y: int, cam: Vector3) -> float:
	var w := Geo.WORLD / float(1 << z)
	# カメラから見た、タイルの西の端と北の端 (メルカトル)
	var e := Geo._wrap_x(-PI * Geo.R + x * w - _cam_mx)
	var s := _cam_my - (PI * Geo.R - y * w)
	var dx := maxf(maxf(e, -e - w), 0.0) * _k0
	var dz := maxf(maxf(s, -s - w), 0.0) * _k0
	return Vector3(dx, maxf(cam.y, 0.0), dz).length()


func _desire(z: int, x: int, y: int, cam: Vector3, desired: Dictionary, need: Array) -> void:
	var d := _dist(z, x, y, cam)
	if d > view_range:
		return
	var names := _name_of(z, x, y)
	var split := z < MAX_Z[quality] and d < LOD_K[quality] * Geo.WORLD / float(1 << z) * _k0
	desired[names[0]] = split
	for i in [1, 2]:
		var r = _res.get(names[i])
		if r == null or r.state == 0:
			need.append([z, d, names[i]])
		if r != null:
			r.used = _tick
	if split:
		for i in 4:
			_desire(z + 1, x * 2 + (i & 1), y * 2 + (i >> 1), cam, desired, need)


## 描くタイルの一覧 (このタイルの場所を全部埋められなければ null)
func _collect(z: int, x: int, y: int, desired: Dictionary):
	var key := _name_of(z, x, y)[0]
	if not desired.has(key):
		return []   # 範囲の外: 描かなくてよい
	var ready := _ready_tile(z, x, y)
	if desired[key]:
		var all: Array = []
		var ok := true
		for i in 4:
			var c = _collect(z + 1, x * 2 + (i & 1), y * 2 + (i >> 1), desired)
			if c == null:
				ok = false
				break
			all.append_array(c)
		if ok:
			return all
	return [key] if ready else null


func _ready_tile(z: int, x: int, y: int) -> bool:
	var n := _name_of(z, x, y)
	var h: Dictionary = _res.get(n[1], {})
	var i: Dictionary = _res.get(n[2], {})
	return h.get("state", 0) == 2 and i.get("state", 0) >= 2


func _hkey(z: int, x: int, y: int) -> String:
	var d := maxi(z - HEIGHT_MAX_Z, 0)
	return "h/%d/%d/%d" % [z - d, x >> d, y >> d]


func _ikey(z: int, x: int, y: int) -> String:
	var d := maxi(z - IMG_MAX_Z, 0)
	return "i/%d/%d/%d" % [z - d, x >> d, y >> d]


# ---------------------------------------------------------------- 取る

func _request(rk: String) -> void:
	if _res.has(rk) and _res[rk].state != 0:
		return
	_res[rk] = {state = 1, tex = null, img = null, used = _tick, gsi = false}
	var p := rk.split("/")
	var z := int(p[1])
	var x := int(p[2])
	var y := int(p[3])
	if p[0] == "h":
		# 親のタイルが地理院のものなら、子が無いのは「全部海」だから (Terrarium の粗い海岸線を混ぜない)
		var parent: Dictionary = _res.get("h/%d/%d/%d" % [z - 1, x >> 1, y >> 1], {})
		if parent.get("gsi", false):
			fetcher.fetch([GSI_DEM_URL % [z, x, y]], ["hg/%d/%d/%d.png" % [z, x, y]], _on_height.bind(rk, true))
		elif not ChartPanel._tile_in_japan(z, x, y):
			# 地理院のタイルがあるのは日本だけ。海外では聞かずに (404 を待たずに) すぐ取る
			fetcher.fetch([HEIGHT_URL % [z, x, y]], ["h/%d/%d/%d.png" % [z, x, y]],
				func(body: PackedByteArray, i: int): _on_height(body, 1 if i == 0 else -1, rk, false))
		else:
			fetcher.fetch([GSI_DEM_URL % [z, x, y], HEIGHT_URL % [z, x, y]],
				["hg/%d/%d/%d.png" % [z, x, y], "h/%d/%d/%d.png" % [z, x, y]], _on_height.bind(rk, false))
	else:
		var urls: Array = []
		var caches := []
		if z >= 2 and ChartPanel._tile_in_japan(z, x, y):
			urls.append(GSI_PHOTO_URL % [z, x, y])
			caches.append("i0/%d/%d/%d.jpg" % [z, x, y])
		if z <= 17:
			urls.append(EOX_URL % [z, y, x])
			caches.append("i1/%d/%d/%d.jpg" % [z, x, y])
		fetcher.fetch(urls, caches, _on_img.bind(rk))


func _on_height(body: PackedByteArray, src: int, rk: String, gsi_only: bool) -> void:
	if not _res.has(rk):
		return
	var r: Dictionary = _res[rk]
	if body.is_empty() and gsi_only and src == -1:
		# 地理院の「値なし」(海) だけの画像
		src = 0
	elif body.is_empty():
		r.state = 3
		return
	var enc := src == 0
	var at := _tile_of(rk)
	jobs.run(func():
		var img := Image.new()
		if body.is_empty():
			img = Image.create_empty(256, 256, false, Image.FORMAT_RGB8)
			img.fill(Color8(128, 0, 0))
		elif img.load_png_from_buffer(body) != OK:
			return null
		img.convert(Image.FORMAT_RGB8)
		if enc:
			Airports.flatten(img, at.z, at.x, at.y, true)
		return img,
	func(img):
		if not is_same(_res.get(rk), r):
			return
		if img == null:
			r.state = 3
			return
		r.gsi = enc
		r.enc = enc
		if src == 1 and at.z <= LandMask.BED_Z and LandMask.antarctic(at.z, at.y):
			_ice_surface(rk, img, at)
		elif src == 1:
			_relocate_coast(rk, img)
		else:
			_set_height(rk, img, src))


## 鍵 "h/z/x/y" → (x, y, z)
static func _tile_of(rk: String) -> Vector3i:
	var p := rk.split("/")
	return Vector3i(int(p[2]), int(p[3]), int(p[1]))


## img: 滑走路のまわりを平らにしたもの
func _set_height(rk: String, img: Image, src: int) -> void:
	var r: Dictionary = _res[rk]
	if src == 0:
		MuseumShips.float_free(img, _tile_of(rk))
	r.img = img
	r.tex = ImageTexture.create_from_image(img)
	r.state = 2
	if src == 0:
		_fill_reclaimed(rk)
	if r.get("enc", false):
		_add_breakwaters(rk)


## 高さの画像を直す: 写しを別スレッドで f(写し) -> 変えたか で直し、済んだら入れ替える。
## 同じタイルの直しは順番に行う (同時だと片方が消える)。済んだら r.wait を 1 減らす
func _edit_height(rk: String, r: Dictionary, f: Callable) -> void:
	if r.has("edits"):
		r.edits.append(f)
		return
	r.edits = []
	_run_edit(rk, r, f)


func _run_edit(rk: String, r: Dictionary, f: Callable) -> void:
	var img: Image = r.img.duplicate()
	jobs.run(f.bind(img), func(changed):
		r.wait -= 1
		if not is_same(_res.get(rk), r):
			return
		if changed:
			if r.get("gsi", false):
				MuseumShips.float_free(img, _tile_of(rk))
			r.img = img
			r.tex.update(img)
			_hit.clear()
		if r.edits.is_empty():
			r.erase("edits")
		else:
			_run_edit(rk, r, r.edits.pop_front()))


## 細い防波堤 (高さの格子より細い) を VersaTiles の線から陸として足す (z14 のタイルだけ。より細かい段は z14 の高さを使う)
func _add_breakwaters(rk: String) -> void:
	var p := rk.split("/")
	if int(p[1]) != HEIGHT_MAX_Z:
		return
	var r: Dictionary = _res[rk]
	var at := _tile_of(rk)
	r.wait = int(r.get("wait", 0)) + 1
	var url := Shelter.VT_URL.replace("{x}", p[2]).replace("{y}", p[3])
	fetcher.fetch([url], ["vt/14/%s/%s.pbf" % [p[2], p[3]]], func(body: PackedByteArray, _i: int):
		if body.is_empty() or not is_same(_res.get(rk), r):
			r.wait -= 1
			return
		_edit_height(rk, r, func(img: Image) -> bool:
			if not LandMask.apply_breakwaters(img, body):
				return false
			Airports.flatten(img, at.z, at.x, at.y, true)
			return true))


## 南極の段 10 まで: 標高タイルは氷の下の岩盤の高さなので、氷の表面の高さに入れ替えてから使う
## (そのままだと、棚氷は遠くからは海なのに、近づくと平らな陸が現れて船が打ち上げられる)
func _ice_surface(rk: String, img: Image, at: Vector3i) -> void:
	var r: Dictionary = _res[rk]
	if at.z == LandMask.BED_Z:
		# 1 つ細かい段の 4 枚を縮めて使う
		var left := [4]
		for q in 4:
			var c := Vector3i(at.z + 1, at.x * 2 + (q & 1), at.y * 2 + (q >> 1))
			fetcher.fetch([HEIGHT_URL % [c.x, c.y, c.z]], ["h/%d/%d/%d.png" % [c.x, c.y, c.z]], func(body: PackedByteArray, _i: int):
				LandMask.put_quarter(img, body, q)
				left[0] -= 1
				if left[0] == 0 and is_same(_res.get(rk), r):
					_relocate_coast(rk, img))
		return
	var d := at.z - LandMask.COARSE_Z
	var b := Vector3i(LandMask.COARSE_Z, at.x >> d, at.y >> d)
	fetcher.fetch([HEIGHT_URL % [b.x, b.y, b.z]], ["h/%d/%d/%d.png" % [b.x, b.y, b.z]], func(body: PackedByteArray, _i: int):
		jobs.run(func():
			var c := Image.new()
			if not body.is_empty() and c.load_png_from_buffer(body) == OK:
				c.convert(Image.FORMAT_RGB8)
				var m := (1 << d) - 1
				var span := 256.0 / (1 << d)
				LandMask.from_coarse(img, c, Vector2(at.x & m, at.y & m) * span, span)
			return true,
		func(_c):
			if is_same(_res.get(rk), r):
				_relocate_coast(rk, img)))


## 海外 (Terrarium) の細かいタイルは、OpenStreetMap の水域で海岸線を決め直してから使う (LandMask.from_terrarium)。
## 済んだら _set_height。水域が取れなければ Terrarium のまま
func _relocate_coast(rk: String, img: Image) -> void:
	var r: Dictionary = _res[rk]
	var p := rk.split("/")
	var z := int(p[1])
	if _of_template.is_empty() or z < MASK_MIN_Z:
		if z < 10:   # 粗い段は平らにする滑走路がない
			_set_height(rk, img, 1)
			return
		jobs.run(func(): return Airports.flatten(img, z, int(p[2]), int(p[3]), false), func(_c):
			if is_same(_res.get(rk), r):
				_set_height(rk, img, 1))
		return
	var url := _of_template.replace("{z}", p[1]).replace("{x}", p[2]).replace("{y}", p[3])
	fetcher.fetch([url], ["of/%s/%s/%s.pbf" % [p[1], p[2], p[3]]], func(body: PackedByteArray, _i: int):
		if not is_same(_res.get(rk), r):
			return
		var tx := int(p[2])
		var ty := int(p[3])
		var pools := PanamaCanal.tile_pools(z, tx, ty)
		var suez := SuezCanal.tile_mask(z, tx, ty)
		jobs.run(func():
			var ok := LandMask.from_terrarium(img, body, z, pools, suez, LandMask.antarctic(z, ty))
			if pools.is_empty():
				Airports.flatten(img, z, tx, ty, ok)
			return ok,
		func(ok):
			if not is_same(_res.get(rk), r):
				return
			if not pools.is_empty():
				# 運河の設備のデータは主スレッドのもの
				if ok:
					PanamaCanal.stamp_sites(img, z, tx, ty)
				Airports.flatten(img, z, tx, ty, ok)
			r.enc = ok
			_set_height(rk, img, 1)))


## 地理院の標高に無い新しい埋立地 (羽田 D 滑走路など) を OpenStreetMap の水域から足す
func _fill_reclaimed(rk: String) -> void:
	var p := rk.split("/")
	var z := int(p[1])
	if _of_template.is_empty() or z < MASK_MIN_Z or _res[rk].get("masked", false):
		return
	var r: Dictionary = _res[rk]
	r.masked = true
	r.wait = int(r.get("wait", 0)) + 1
	# 「値なし」(海) も低い所 (川になりうる、LandMask.RIVER_MAX_H 未満) も無ければ変える所は無い
	# (R >= 128 は値なしか負の高さ、R = 0 で G < gl は gl × 2.56 m 未満)
	var data: PackedByteArray = r.img.get_data()
	var low := false
	var gl := ceili(LandMask.RIVER_MAX_H * 100.0 / 256.0)
	for i in range(0, data.size(), 3):
		if data[i] >= 128 or (data[i] == 0 and data[i + 1] < gl):
			low = true
			break
	if not low:
		r.wait -= 1
		return
	var url := _of_template.replace("{z}", p[1]).replace("{x}", p[2]).replace("{y}", p[3])
	fetcher.fetch([url], ["of/%s/%s/%s.pbf" % [p[1], p[2], p[3]]], func(body: PackedByteArray, _i: int):
		if body.is_empty() or not is_same(_res.get(rk), r):
			r.wait -= 1
			return
		_edit_height(rk, r, func(img: Image) -> bool:
			if not LandMask.apply(img, body, z):
				return false
			Airports.flatten(img, z, int(p[2]), int(p[3]), true)
			return true))


func _on_img(body: PackedByteArray, _src: int, rk: String) -> void:
	if not _res.has(rk):
		return
	var r: Dictionary = _res[rk]
	if body.is_empty():
		r.state = 3
		return
	jobs.run(func():
		var img := Image.new()
		# 地理院は JPEG、EOX は JPEG か PNG
		var ok := img.load_png_from_buffer(body) if body[0] == 0x89 else img.load_jpg_from_buffer(body)
		if ok != OK:
			return null
		img.convert(Image.FORMAT_RGB8)
		img.generate_mipmaps()
		return img,
	func(img):
		if not is_same(_res.get(rk), r):
			return
		if img == null:
			r.state = 3
			return
		# 写真は数百枚になる。スマホ・タブレットでは画面カード用に圧縮して、メモリを 1/8 にする
		if OS.has_feature("mobile"):
			img.compress(Image.COMPRESS_ETC2, Image.COMPRESS_SOURCE_SRGB)
		r.tex = ImageTexture.create_from_image(img)
		r.state = 2)


func _evict() -> void:
	if _res.size() <= MAX_RES:
		return
	var keys := _res.keys()
	keys.sort_custom(func(p, q): return _res[p].used < _res[q].used)
	for k in keys:
		if _res.size() <= MAX_RES:
			break
		if _res[k].used >= _tick or _res[k].state == 1:
			continue
		_res.erase(k)


# ---------------------------------------------------------------- 描く

func _make_tile(key: String) -> MeshInstance3D:
	var p := key.split("/")
	var z := int(p[0])
	var x := int(p[1])
	var y := int(p[2])
	var s := Geo.tile_size(z)
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(0, -12000, 0), Vector3(1, 21000, 1))
	mi.transform = Transform3D(Basis.from_scale(Vector3(s, 1, s)), Geo.tile_origin(z, x, y))
	var m := ShaderMaterial.new()
	m.shader = _shader
	var hd := maxi(z - HEIGHT_MAX_Z, 0)
	var hr: Dictionary = _res[_hkey(z, x, y)]
	var span := 256.0 / float(1 << hd)
	var mask := (1 << hd) - 1
	m.set_shader_parameter("height_tex", hr.tex)
	m.set_shader_parameter("gsi", hr.get("enc", false))
	m.set_shader_parameter("h_rect", Vector3((x & mask) * span, (y & mask) * span, span))
	m.set_shader_parameter("texel_m", Geo.tile_size(z - hd) / 256.0)
	m.set_shader_parameter("skirt", s * 0.02 + 2.0)
	m.set_shader_parameter("polar", LandMask.antarctic(z, y))
	m.set_shader_parameter("grid_n", float(GRID_N[quality]))
	m.set_shader_parameter("fight_k", _fight_k)
	var ir: Dictionary = _res[_ikey(z, x, y)]
	if ir.state == 2:
		var idd := maxi(z - IMG_MAX_Z, 0)
		var f := 1.0 / float(1 << idd)
		var im := (1 << idd) - 1
		m.set_shader_parameter("img_tex", ir.tex)
		m.set_shader_parameter("i_rect", Vector3((x & im) * f, (y & im) * f, f))
		m.set_shader_parameter("has_img", true)
	mi.material_override = m
	add_child(mi)
	return mi


## 0..1 の正方形の網 (n x n) と、縁から下へ垂らす「すそ」(頂点色 r = 1)
static func _make_grid(n: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for j in n + 1:
		for i in n + 1:
			var u := float(i) / n
			var v := float(j) / n
			verts.append(Vector3(u, 0, v))
			uvs.append(Vector2(u, v))
			cols.append(Color(0, 0, 0))
	for j in n:
		for i in n:
			var a := j * (n + 1) + i
			idx.append_array([a, a + 1, a + n + 1, a + 1, a + n + 2, a + n + 1])
	# すそ: 縁を一周する頂点を複製して下げる
	var ring: Array[int] = []
	for i in n:
		ring.append(i)
	for j in n:
		ring.append(j * (n + 1) + n)
	for i in range(n, 0, -1):
		ring.append(n * (n + 1) + i)
	for j in range(n, 0, -1):
		ring.append(j * (n + 1))
	var base := verts.size()
	for r in ring:
		verts.append(verts[r])
		uvs.append(uvs[r])
		cols.append(Color(1, 0, 0))
	var m := ring.size()
	for k in m:
		var t0 := ring[k]
		var t1 := ring[(k + 1) % m]
		var b0 := base + k
		var b1 := base + (k + 1) % m
		# 外から見えるように両面分
		idx.append_array([t0, t1, b0, t1, b1, b0, t0, b0, t1, t1, b0, b1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh


# ---------------------------------------------------------------- 高さを調べる

## 世界の点 (x, z) の地面の高さ [m] (海底は負)。陸は読み込んだ一番細かい高さのタイル、
## 海は水深の格子 (Bathymetry) から。分からなければ NAN (海で水深がまだ無ければ 0 = 不明)
## パナマ運河では「自船の浮いている水面」から測った高さ (PanamaCanal.datum)。水面のある所は、どの水面でも 0 以下
func height_at(p: Vector3) -> float:
	var h: float
	if PanamaCanal.near:
		var d := PanamaCanal.depth_at(p)
		if not is_nan(d):
			return -d
		h = _land_height_at(p)
		if PanamaCanal.pool_at(p) != 0:
			return h
	else:
		h = _land_height_at(p)
	if not is_nan(h) and h <= 0.0:
		var b := bathy.elevation_at(p)
		# 岸のすぐそば (格子の補間で浅くなる所) は使わず、岸壁・海岸の当たりに任せる
		if not is_nan(b) and b < -1.0:
			return b
	return h


## 海の所で、潮が引くと干上がるほど浅い所 (干潟・砂州) か。水深の格子が -1 m より高い。
## height_at はそこを地形タイルの粗い値 (-1 m 前後 = 深さ不明と同じ) で返すので、道順が干潟を浅瀬と思わず横切っていた。
## 格子の値が無い所 (0 m ちょうど) は分からないので false。岸のそばは陸の格子が混ざるので、呼ぶ側で岸から離れた所だけに使う
func dries_at(p: Vector3) -> bool:
	var b := bathy.elevation_at(p)
	return not is_nan(b) and b > -1.0 and absf(b) > 0.001


## 建物などを置く、海抜の高さ [m] (湖はその水面の高さ)
func elev_at(p: Vector3) -> float:
	if not PanamaCanal.near:
		return height_at(p)
	return _land_height_at(p, true)


## height_at で使う高さのタイル: z14 のタイル → [段, 記録] (無ければ [])。衝突の計算や港の波の地図は同じ
## タイルを 1 フレームに何百回も調べるので、毎回 鍵の文字列を作って探さない。タイルは後から届く・捨てられるので 1 フレームだけ使う
var _hit := {}
var _hit_frame := -1
var _hit_epoch := -1


func _height_tile(k: Vector2i) -> Array:
	for z in range(HEIGHT_MAX_Z, ROOT_Z - 1, -1):
		var d := HEIGHT_MAX_Z - z
		var r: Dictionary = _res.get("h/%d/%d/%d" % [z, posmod(k.x >> d, 1 << z), k.y >> d], {})
		if r.get("state", 0) == 2:
			return [z, r.img, r.get("enc", false)]
	return []


func _land_height_at(p: Vector3, abs_h := false) -> float:
	var dat := PanamaCanal.datum if not abs_h else 0.0
	var t := Geo.tile_at(HEIGHT_MAX_Z, p)
	var k := Vector2i(floori(t.x), int(t.y))
	var frame := Engine.get_process_frames()
	if frame != _hit_frame or Geo.epoch != _hit_epoch:
		_hit_frame = frame
		_hit_epoch = Geo.epoch
		_hit.clear()
	var e = _hit.get(k)
	if e == null:
		e = _height_tile(k)
		_hit[k] = e
	if e.is_empty():
		return NAN
	var z: int = e[0]
	var img: Image = e[1]
	var g: bool = e[2]
	# 粗い段のタイルなら、番号を計算し直す (z14 の番号を割ると 32 bit の丸めで画素がずれる)
	if z != HEIGHT_MAX_Z:
		t = Geo.tile_at(z, p)
	var px := (t - t.floor()) * 256.0 - Vector2(0.5, 0.5)
	var i0 := Vector2i(px.floor())
	var f := px - px.floor()
	var h00 := _hpix(img, i0, g, dat, abs_h)
	var h10 := _hpix(img, i0 + Vector2i(1, 0), g, dat, abs_h)
	var h01 := _hpix(img, i0 + Vector2i(0, 1), g, dat, abs_h)
	var h11 := _hpix(img, i0 + Vector2i(1, 1), g, dat, abs_h)
	var h := lerpf(lerpf(h00, h10, f.x), lerpf(h01, h11, f.x), f.y)
	# 地理院: 海 (値なし) は -0.5 として補間し (描画 terrain.gdshader と同じ海岸線)、海なら 0 m (深さ不明) を返す
	return h if not g or h > 0.0 else 0.0


## 点 p の水面の海抜 [m]: 海・低い川は 0、高い川・湖はその水面の高さ (LandMask が 2^23 + cm にした画素)。陸・分からなければ NAN
func water_level_at(p: Vector3) -> float:
	var t := Geo.tile_at(HEIGHT_MAX_Z, p)
	var k := Vector2i(floori(t.x), int(t.y))
	var frame := Engine.get_process_frames()
	if frame != _hit_frame or Geo.epoch != _hit_epoch:
		_hit_frame = frame
		_hit_epoch = Geo.epoch
		_hit.clear()
	var e = _hit.get(k)
	if e == null:
		e = _height_tile(k)
		_hit[k] = e
	if e.is_empty() or not e[2]:
		return NAN
	var img: Image = e[1]
	if e[0] != HEIGHT_MAX_Z:
		t = Geo.tile_at(e[0], p)
	var c := img.get_pixelv(Vector2i(((t - t.floor()) * 256.0).floor()).clamp(Vector2i.ZERO, Vector2i(255, 255)))
	var x := (c.r8 << 16) | (c.g8 << 8) | c.b8
	if x >= LandMask.NA and x < LandMask.LAKE_END:
		return (x - LandMask.NA) * 0.01
	return NAN


## 点 p が水面 (海・川・湖) か。海面 (y = 0) は陸の下にも続いているので、水しぶきや海面反射を出す前にこれで確かめる。
## 地形がまだ分からない所は水とみなす。t: Terrain か、height_at を持つもの (null = どこも海)
static func wet(t: Object, p: Vector3) -> bool:
	if t == null:
		return true
	if not t is Terrain or PanamaCanal.near:
		var e: float = t.height_at(p)
		return is_nan(e) or e <= 0.0
	if not is_nan(t.water_level_at(p)):
		return true
	var h: float = t.height_at(p)
	if is_nan(h):
		return true
	# 高さ 0 以下でも、海抜 0 m より低い陸 (干拓地など) は水ではない
	return h <= 0.0 and t.coast_at(p).x < 0.5


## 点 p の「陸らしさ」s (0..1, 0.5 が海岸線) とその傾き (世界の x, z 方向、1/m): Vector3(s, ∂s/∂x, ∂s/∂z)。
## 描画 (terrain.gdshader の land_s) と同じく、画素ごとの陸/水を 3 次の B スプラインでならす。高さの補間で海岸線を
## 決めると画素の階段で波打ち、船が岸に引っかかるので、当たり判定 (ShipGrounding) はこちらで岸の壁を作る。
## 高さのタイルが無ければ s = -1
func coast_at(p: Vector3) -> Vector3:
	var t := Geo.tile_at(HEIGHT_MAX_Z, p)
	var k := Vector2i(floori(t.x), int(t.y))
	var frame := Engine.get_process_frames()
	if frame != _hit_frame or Geo.epoch != _hit_epoch:
		_hit_frame = frame
		_hit_epoch = Geo.epoch
		_hit.clear()
	var e = _hit.get(k)
	if e == null:
		e = _height_tile(k)
		_hit[k] = e
	if e.is_empty():
		return Vector3(-1.0, 0.0, 0.0)
	var z: int = e[0]
	var img: Image = e[1]
	var g: bool = e[2]
	if z != HEIGHT_MAX_Z:
		t = Geo.tile_at(z, p)
	var px := (t - t.floor()) * 256.0 - Vector2(0.5, 0.5)
	var i0 := Vector2i(px.floor())
	var f := px - px.floor()
	var wx := _bsw(f.x)
	var wy := _bsw(f.y)
	var dx := _bsd(f.x)
	var dy := _bsd(f.y)
	var sv := 0.0
	var sx := 0.0
	var sy := 0.0
	for j in 4:
		for i in 4:
			var l := _landpix(img, i0 + Vector2i(i - 1, j - 1), g)
			if l == 0.0:
				continue
			sv += wx[i] * wy[j]
			sx += dx[i] * wy[j]
			sy += wx[i] * dy[j]
	var ppm := 256.0 / Geo.tile_size(z)
	return Vector3(sv, sx * ppm, sy * ppm)


static func _bsw(f: float) -> Array[float]:
	var f2 := f * f
	var f3 := f2 * f
	return [(1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0, (3.0 * f3 - 6.0 * f2 + 4.0) / 6.0, (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0) / 6.0, f3 / 6.0]


static func _bsd(f: float) -> Array[float]:
	var f2 := f * f
	return [(-3.0 + 6.0 * f - 3.0 * f2) / 6.0, (9.0 * f2 - 12.0 * f) / 6.0, (-9.0 * f2 + 6.0 * f + 3.0) / 6.0, 3.0 * f2 / 6.0]


## 画素が陸なら 1 (地理院の形式: 値なし = 海、2^23 + 水面の高さ = 運河の湖。terrain.gdshader の landi と同じ)
static func _landpix(img: Image, p: Vector2i, gsi: bool) -> float:
	var c := img.get_pixelv(p.clamp(Vector2i.ZERO, Vector2i(255, 255)))
	var r := roundf(c.r * 255.0)
	var gg := roundf(c.g * 255.0)
	var b := roundf(c.b * 255.0)
	if gsi:
		var x := r * 65536.0 + gg * 256.0 + b
		return 0.0 if x >= 8388608.0 and x < 12582912.0 else 1.0
	return 1.0 if r * 256.0 + gg + b / 256.0 - 32768.0 > 0.0 else 0.0


## 高さ画像の 1 画素 [m]。gsi: 地理院の形式 (x = R*65536 + G*256 + B, 0.01 m 単位, 2^23 = 値なし (海) → -0.5、陸は 0.05 m 以上)
## dat: 高さ 0 とする海抜。abs_h: 運河の湖を水面の海抜で返す (でなければ水 = -0.5)
static func _hpix(img: Image, p: Vector2i, gsi: bool, dat := 0.0, abs_h := false) -> float:
	var c := img.get_pixel(clampi(p.x, 0, 255), clampi(p.y, 0, 255))
	if gsi:
		var x := (c.r8 << 16) | (c.g8 << 8) | c.b8
		# 値なし = 海。値があれば陸: 海抜 0 m 以下の陸 (江東・江戸川の低地) や、0 m と入っている堤防
		# (荒川と中川の間の中堤など) も陸として扱う (描画 terrain.gdshader の hdec と同じ)
		if x >= 8388608 and x < 12582912:
			return (x - 8388608) * 0.01 if abs_h and x > 8388608 else -0.5
		return maxf((x if x < 8388608 else x - 16777216) * 0.01 - dat, 0.05)
	var h := c.r8 * 256.0 + c.g8 + c.b8 / 256.0 - 32768.0
	return maxf(h - dat, 0.05) if dat > 0.0 and h > 0.0 else h


## 点 p の高さが段 min_z 以上の細かさで読み込まれているか
func has_fine_height(p: Vector3, min_z: int) -> bool:
	for z in range(HEIGHT_MAX_Z, min_z - 1, -1):
		var t := Geo.tile_at(z, p)
		var r: Dictionary = _res.get("h/%d/%d/%d" % [z, posmod(floori(t.x), 1 << z), int(t.y)], {})
		if r.get("state", 0) == 2:
			# 埋立地・川・防波堤を直している間は、まだ決まっていない
			return int(r.get("wait", 0)) <= 0
	return false


## 原点が移った: タイルを置き直す
func geo_rebase(_sh: Geo.Shift) -> void:
	for key in _tiles:
		var p := (key as String).split("/")
		var z := int(p[0])
		var s := Geo.tile_size(z)
		var mi: MeshInstance3D = _tiles[key]
		mi.transform = Transform3D(Basis.from_scale(Vector3(s, 1, s)), Geo.tile_origin(z, int(p[1]), int(p[2])))
		mi.material_override.set_shader_parameter("texel_m", Geo.tile_size(mini(z, HEIGHT_MAX_Z)) / 256.0)
	_timer = 0.0
