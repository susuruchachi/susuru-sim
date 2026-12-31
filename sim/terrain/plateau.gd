class_name Plateau
extends Node3D
## 日本の都市の本物の建物 (国土交通省 PLATEAU の 3D Tiles)。写真の貼られた LOD2 の建物を、
## 見ている所の近くは細かく、遠くは粗いタイルで出す (3D Tiles の geometricError による選び方)。
## 中身は b3dm (glTF + Draco 圧縮 + webp の写真)。Draco は Draco (sim/io/draco.gd) で解く。
## PLATEAU のある所では OpenStreetMap の箱の建物を出さない (Buildings が covered() を見る)。
## 高さは各建物の一番低い所を地形の高さに合わせる (PLATEAU は楕円体高、地形は標高のため)。
## 海外の街 (CITY_INDEX_PATH) も同じ仕組みで出す。配布元を 1 行足せば街が増える:
##   n 名前, c 記号, u tileset.json, r 範囲 [西, 南, 東, 北],
##   stop = この geometricError 以下のタイルを一番細かいものとして使う (それより下は写真が大きいだけで重い),
##   geoid = 地形がまだない時に高さから引く値 [m] (省くと日本の 37),
##   hi = 画質「高」(スマホ以外) の時に代わりに使う、もっと細かい tileset.json, hi_r = それを出す半径の上限 [m] (重いので狭く),
##   i3s = Esri の I3S (I3s が読む)。u は …/SceneServer/layers/0
##   中身が .srb の 3D Tiles は、測量の高さから作った建物 (Srb、tools/make_uk_roofs.py)
##   facade = 写真のない建物の壁に窓を描く

const INDEX_PATH := "res://sim/terrain/plateau_index.json"
const CITY_INDEX_PATH := "res://sim/terrain/city_index.json"
const ATTRIBUTION := "建物: 国土交通省 Project PLATEAU (CC BY 4.0)"
## データの組 (区・市) を読む距離 [m]
const SET_RANGE := 9000.0
## 画質ごと: PLATEAU の建物を出す半径 [m] (その外は OSM の単純な箱の建物)、写真の一辺の上限 [px]
## 半径の中は一番細かいタイルだけを使い、建物ごとに PLATEAU と箱を切り替える (シェーダーで)
const NEAR_R: Array[float] = [450.0, 750.0, 1150.0]
## 先に読んでおく余裕 [m] (船が進んでも読み込みが間に合うように)
const LOAD_MARGIN := 350.0
## 双眼鏡で覗いた建物を本物にする距離の上限 [m]
const FOCUS_MAX := 8500.0
const BLDG_H := 300.0
const FOCUS_LEN := 2000.0
## ランドマーク (高い塔・ビル) は遠くても PLATEAU の本物を出す: 距離 [m] と数 (画質 低・中・高)。iPad・スマホは少なめ
const LM_RANGE: Array[float] = [6000.0, 10000.0, 15000.0]
const LM_RANGE_MOBILE: Array[float] = [3000.0, 6000.0, 9000.0]
const LM_N: Array[int] = [4, 8, 12]
const LM_N_MOBILE: Array[int] = [2, 4, 6]
## シェーダーに渡すランドマークの最大数 (plateau_marks の幅)
const MARKS_MAX := 16
const TEX_MAX: Array[int] = [512, 1024, 2048]
## スマホ・タブレットは画面の記憶が少ない (iPad で落ちた) ので写真を小さく
const TEX_MAX_MOBILE: Array[int] = [256, 512, 1024]
## 読み込んでおくタイルの上限 (見えていないものから捨てる)
const MAX_LOADED: Array[int] = [80, 160, 260]
const MAX_LOADED_MOBILE: Array[int] = [50, 90, 140]
## 同時に作る・取るタイルの数
const MAX_BUSY := 2
const MAX_FETCH := 4
## 地球の楕円体 (GRS80 ≒ WGS84)
const A := 6378137.0
const E2 := 0.00669438002290

var buildings: Buildings
var _index: Array = []
## code → {state: 0 取得中 1 済 -1 失敗, base, nodes: Array[Dictionary], covers: Array[Rect2]}
var _sets := {}
## "code/番号" → {state: 0 取得中 1 解いている 2 済 -1 失敗, mi, used}
var _tiles := {}
var _busy := 0
var _jobs := {}
## 読み込み済みの範囲の印 (カメラのまわり MASK_SIZE m 四方)
const MASK_N := 256
const MASK_SIZE := 4000.0
var _mask_img: Image
var _mask_tex: ImageTexture
## 双眼鏡で覗いている所のまわりの印
const MASK2_N := 192
const MASK2_SIZE := 3200.0
var _mask2_img: Image
var _mask2_tex: ImageTexture
## 双眼鏡で覗いている帯 (始まり x, z, 終わり x, z) と半径 (0 = なし)
## 遠くの高い建物の一覧をくれる (main が入れる)
var skyline: Skyline
## いま本物で出すランドマーク [{p, r, h}]
var _marks: Array = []
var _marks_img: Image
var _marks_tex: ImageTexture
var focus := Vector4.ZERO
var focus_r := 0.0
var _job_id := 0
var _timer := 0.0
var _tick := 0
var _covers_ver := 0
var _shared_mat: ShaderMaterial
## 海外の街の写真のない建物 (壁に窓を描く)
var _facade_mat: ShaderMaterial
var _shader: Shader


func _ready() -> void:
	for path in [INDEX_PATH, CITY_INDEX_PATH]:
		var f := FileAccess.open(path, FileAccess.READ)
		if f:
			var j = JSON.parse_string(f.get_as_text())
			if j is Array:
				_index.append_array(j)
	_shader = load("res://sim/terrain/plateau.gdshader")
	_shared_mat = ShaderMaterial.new()
	_shared_mat.shader = _shader
	_facade_mat = _shared_mat.duplicate()
	_facade_mat.set_shader_parameter("facade", true)


## 世界の点 (x, z) が PLATEAU の建物のある所か (OSM の建物を出さないため)
func covered(p: Vector2) -> bool:
	for code in _sets:
		var s: Dictionary = _sets[code]
		if s.state != 1 or not (s.bounds as Rect2).has_point(p):
			continue
		_settle(s)
		for r in s.covers:
			if (r as Rect2).has_point(p):
				return true
	return false


## 範囲 (世界の xz) と重なる PLATEAU の覆い (Buildings が別スレッドで使う写し)
func covers_in(rect: Rect2) -> Array:
	var out: Array = []
	for code in _sets:
		var s: Dictionary = _sets[code]
		if s.state != 1 or not (s.bounds as Rect2).intersects(rect):
			continue
		_settle(s)
		for r in s.covers:
			if (r as Rect2).intersects(rect):
				out.append(r)
	return out


func covers_version() -> int:
	return _covers_ver


func _process(delta: float) -> void:
	if buildings and buildings.camera:
		RenderingServer.global_shader_parameter_set("plateau_cam", buildings.camera.global_position)
	_timer -= delta
	if _timer > 0.0 or buildings == null or buildings.camera == null:
		return
	_timer = 0.4
	_tick += 1
	var cam := buildings.camera.global_position
	var q: int = buildings.quality
	if _tick % 5 == 1:
		_update_sets(cam)
	var shown := {}
	var r: float = NEAR_R[q]
	# 高い所からと、速く通り過ぎる間 (読み込みが追いつかない) は箱の建物だけ
	if cam.y > r * 1.5 or Flight.rush:
		r = 0.0
	RenderingServer.global_shader_parameter_set("plateau_r", r)
	_update_focus()
	for code in _sets:
		var s: Dictionary = _sets[code]
		if s.state != 1 or s.nodes.is_empty() or (r <= 0.0 and focus_r <= 0.0):
			continue
		_settle(s)
		if r > 0.0:
			_visit(code, s, 0, cam, minf(r, s.r_max), shown)
		if focus_r > 0.0:
			# 帯に沿って半径おきに円で拾う
			var fa := Vector2(focus.x, focus.y)
			var fb := Vector2(focus.z, focus.w)
			var n := ceili(fa.distance_to(fb) / focus_r)
			for j in n + 1:
				var c := fa.lerp(fb, float(j) / maxf(n, 1))
				_visit(code, s, 0, Vector3(c.x, 0.0, c.y), focus_r, shown)
	_update_marks(cam, q, shown)
	# 覆いが増えると OSM の建物を作り直すので、少しまとめてから
	if _tick % 8 == 0:
		for s in _sets.values():
			if s.dirty:
				s.dirty = false
				_update_covers(s)
	_update_mask(cam)
	_watchdog()
	_schedule()
	for key in _tiles.keys():
		var t: Dictionary = _tiles[key]
		if t.mi:
			# 余裕の分 (半径の外) は読んでおくだけで描かない
			# 表示の更新は 0.4 秒おきなので、半径より少し外まで描く (建物ごとの判定はシェーダー)
			t.mi.visible = shown.has(key) and float(shown[key]) <= 120.0
			# 影は近くのタイルだけ
			if t.mi.visible:
				t.mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if q > 0 and float(shown[key]) < Buildings.SHADOW_D \
						else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if shown.has(key) or t.get("want", 0) == _tick:
			t.used = _tick
		elif _tick - int(t.used) > 40 and t.state != 1 and not t.fetching:
			if t.mi:
				t.mi.queue_free()
			_tiles.erase(key)
	_limit_loaded(shown, q)


## ランドマーク: 遠くても、その建物のある細かいタイルを読み、その建物だけ描く (シェーダーが plateau_marks で判定)。
## 読み込めたものは印 (w = 1) を付け、Skyline の柱と OSM の箱はそこで消える
func _update_marks(cam: Vector3, q: int, shown: Dictionary) -> void:
	var mobile := OS.has_feature("mobile")
	if skyline and is_instance_valid(skyline) and cam.y < 3000.0:
		_marks = skyline.landmarks(cam, (LM_RANGE_MOBILE if mobile else LM_RANGE)[q], mini((LM_N_MOBILE if mobile else LM_N)[q], MARKS_MAX))
	else:
		_marks = []
	if _marks_img == null:
		_marks_img = Image.create_empty(MARKS_MAX, 1, false, Image.FORMAT_RGBAF)
	_marks_img.fill(Color(0, 0, 0, 0))
	var n := 0
	for mk in _marks:
		var p: Vector2 = mk.p
		if not covered(p):
			continue
		var ms := {}
		var lr := float(mk.r) + 15.0
		for code in _sets:
			var s: Dictionary = _sets[code]
			if s.state == 1 and not s.nodes.is_empty() and (s.bounds as Rect2).grow(lr).has_point(p):
				_settle(s)
				# 近くの建物より後に取る
				_visit(code, s, 0, Vector3(p.x, 0.0, p.y), lr, ms, p.distance_to(Vector2(cam.x, cam.z)) * 0.5)
		for key in ms:
			_tiles[key].used = _tick
		# 本物のタイルが出せるときだけ、柱・箱を消す
		var ready := not ms.is_empty()
		for key in ms:
			shown[key] = minf(float(shown.get(key, INF)), ms[key])
		_marks_img.set_pixel(n, 0, Color(p.x, p.y, lr + 10.0, 1.0 if ready else 0.0))
		n += 1
	if _marks_tex == null:
		_marks_tex = ImageTexture.create_from_image(_marks_img)
		RenderingServer.global_shader_parameter_set("plateau_marks", _marks_tex)
	else:
		_marks_tex.update(_marks_img)
	RenderingServer.global_shader_parameter_set("plateau_marks_n", n)


## 読み込み済みの PLATEAU のタイルの範囲を印の画像に描く。OSM の箱はここだけ消える
## (読み込み前の所で両方とも消えないように)
func _update_mask(cam: Vector3) -> void:
	if _mask_img == null:
		_mask_img = Image.create(MASK_N, MASK_N, false, Image.FORMAT_L8)
		_mask_tex = ImageTexture.create_from_image(_mask_img)
		RenderingServer.global_shader_parameter_set("plateau_mask", _mask_tex)
		_mask2_img = Image.create(MASK2_N, MASK2_N, false, Image.FORMAT_L8)
		_mask2_tex = ImageTexture.create_from_image(_mask2_img)
		RenderingServer.global_shader_parameter_set("plateau_mask2", _mask2_tex)
	_paint_mask(_mask_img, _mask_tex, "plateau_mask_xf", Vector2(cam.x, cam.z), MASK_SIZE)
	if focus_r > 0.0:
		var c := (Vector2(focus.x, focus.y) + Vector2(focus.z, focus.w)) * 0.5
		_paint_mask(_mask2_img, _mask2_tex, "plateau_mask2_xf", c, MASK2_SIZE)


func _paint_mask(img: Image, tex: ImageTexture, xf_name: String, c: Vector2, size: float) -> void:
	var o := c.snapped(Vector2(250.0, 250.0)) - Vector2(size, size) * 0.5
	var n := img.get_width()
	img.fill(Color.BLACK)
	var k := float(n) / size
	for key in _tiles:
		var t: Dictionary = _tiles[key]
		# 読んだだけでまだ出していないタイルの所は、箱の建物を残す
		if t.state != 2 or t.mi == null or not t.mi.visible:
			continue
		var parts: PackedStringArray = (key as String).split("/")
		var s: Dictionary = _sets.get(parts[0], {})
		if s.is_empty():
			continue
		_settle(s)
		var node: Dictionary = s.nodes[int(parts[1])]
		var rect: Rect2 = node.get("cov", node.rect)
		var a := ((rect.position - o) * k).floor()
		var b := ((rect.end - o) * k).ceil()
		var ri := Rect2i(Vector2i(a), Vector2i(b - a)).intersection(Rect2i(0, 0, n, n))
		if ri.size.x > 0 and ri.size.y > 0:
			img.fill_rect(ri, Color.WHITE)
	tex.update(img)
	RenderingServer.global_shader_parameter_set(xf_name, Vector4(o.x, o.y, 1.0 / size, 0.0))


## 双眼鏡を覗いていたら、視線が最初に陸の物 (地面から BLDG_H まで) に届いた所から
## FOCUS_LEN 先までの帯を「覗いている所」にする (手前の低い埠頭の奥のビルも入るように)
func _update_focus() -> void:
	var cam := buildings.camera
	focus = Vector4.ZERO
	focus_r = 0.0
	if cam.get("binoc") and buildings.terrain:
		var o := cam.global_position
		var dir := -cam.global_basis.z
		var t := 100.0
		while t < FOCUS_MAX:
			var p := o + dir * t
			var h := buildings.terrain.height_at(p)
			# 地球の丸み (地形も海も遠くほど下がる) の分、視線を上げて比べる
			var y := p.y + t * t / 12742000.0
			if y < 0.0 and (is_nan(h) or h <= 0.0):
				break  # 手前の海面を見ている
			if not is_nan(h) and h > 0.0 and y < h + BLDG_H:
				var hd := Vector2(dir.x, dir.z).normalized()
				var t2 := minf(t + FOCUS_LEN, FOCUS_MAX)
				# 半径 = 一番奥で見えている幅の半分 (少し余裕)
				focus_r = clampf(t2 * tan(deg_to_rad(cam.fov) * 0.5) * 1.2, 120.0, 500.0)
				var a := Vector2(p.x, p.z)
				var b := Vector2(o.x, o.z) + hd * t2
				focus = Vector4(a.x, a.y, b.x, b.y)
				break
			t += maxf(25.0, t * 0.02)
	RenderingServer.global_shader_parameter_set("plateau_focus", focus)
	RenderingServer.global_shader_parameter_set("plateau_focus_r", focus_r)


## 読み込んだタイルが多すぎたら、見えていない古いものから捨てる (記憶の上限)
func _limit_loaded(shown: Dictionary, q: int) -> void:
	var cap: int = (MAX_LOADED_MOBILE if OS.has_feature("mobile") else MAX_LOADED)[q]
	var loaded: Array = []
	for key in _tiles:
		var t: Dictionary = _tiles[key]
		if t.mi and not shown.has(key) and t.get("want", 0) != _tick:
			loaded.append(key)
	var extra := 0
	for key in _tiles:
		if _tiles[key].mi:
			extra += 1
	extra -= cap
	if extra <= 0:
		return
	loaded.sort_custom(func(a, b): return int(_tiles[a].used) < int(_tiles[b].used))
	for key in loaded.slice(0, extra):
		_tiles[key].mi.queue_free()
		_tiles.erase(key)


## OS から「メモリが足りない」と言われたら、見えていない建物を今すぐ捨てる
func _notification(what: int) -> void:
	if what == NOTIFICATION_OS_MEMORY_WARNING:
		for key in _tiles.keys():
			var t: Dictionary = _tiles[key]
			if t.mi and not t.mi.visible and t.get("want", 0) != _tick:
				t.mi.queue_free()
				_tiles.erase(key)


# ---------------------------------------------------------------- データの組
func _update_sets(cam: Vector3) -> void:
	var ll := Geo.to_latlon(cam)
	for e in _index:
		var r: Array = e.r
		var code: String = e.c
		var rect := _rect_ll(r[0], r[1], r[2], r[3])
		var d := _rect_dist(rect, Vector2(cam.x, cam.z))
		if d > SET_RANGE:
			var has_mark := false
			for mk in _marks:
				if rect.has_point(mk.p):
					has_mark = true
			if not has_mark:
				continue
		var url: String = e.u
		if e.has("hi"):
			# 画質に合う方だけを持つ (画質を変えたら入れ替える)
			var fine: bool = buildings.quality >= 2 and not OS.has_feature("mobile")
			_drop_set(code if fine else code + "+")
			if fine:
				code += "+"
				url = e.hi
		if _sets.has(code):
			continue
		var s := {state = 0, base = url.get_base_dir(), nodes = [], covers = [], bounds = rect,
			stop = float(e.get("stop", -1.0)), geoid = float(e.get("geoid", 37.0)), facade = bool(e.get("facade", false)),
			r_max = float(e.get("hi_r", INF)) if code.ends_with("+") else INF, i3s = bool(e.get("i3s", false)), dirty = false}
		_sets[code] = s
		if s.i3s:
			_fetch_i3s(s, url + "/nodes/root", -1)
		else:
			_fetch_tileset(code, s, url, -1)
	if ll == Vector2.ZERO:
		return


func _drop_set(code: String) -> void:
	if not _sets.has(code):
		return
	_sets.erase(code)
	for key: String in _tiles.keys():
		if key.get_slice("/", 0) == code:
			if _tiles[key].mi:
				_tiles[key].mi.queue_free()
			_tiles.erase(key)
	_covers_ver += 1


static func _rect_ll(w: float, s: float, e: float, n: float) -> Rect2:
	var a := Geo.to_world(s, w)
	var b := Geo.to_world(n, e)
	return Rect2(Vector2(a.x, b.z), Vector2(b.x - a.x, a.z - b.z))


static func _rect_dist(r: Rect2, p: Vector2) -> float:
	var dx := maxf(maxf(r.position.x - p.x, p.x - r.end.x), 0.0)
	var dy := maxf(maxf(r.position.y - p.y, p.y - r.end.y), 0.0)
	return Vector2(dx, dy).length()


func _cache_name(url: String) -> String:
	var ext := url.get_extension()
	return "plateau/%s.%s" % [url.md5_text(), ext if not ext.is_empty() else "bin"]


## tileset.json を取って節の表に加える。parent >= 0 なら外部タイルセットとしてその子にする
func _fetch_tileset(code: String, s: Dictionary, url: String, parent: int) -> void:
	buildings.fetcher.fetch([url], [_cache_name(url)], func(body: PackedByteArray, _i: int):
		buildings.fetcher.jobs.run(func(): return JSON.parse_string(body.get_string_from_utf8()) if body.size() > 0 else null, func(j):
			_got_tileset(code, s, url, parent, j)))


func _got_tileset(code: String, s: Dictionary, url: String, parent: int, j) -> void:
	if not is_same(_sets.get(code), s):
		return
	if not (j is Dictionary) or not j.has("root"):
		if parent < 0:
			s.state = -1
		else:
			s.nodes[parent].ext = -1
		return
	_settle(s)
	var base := url.get_base_dir()
	var first: int = s.nodes.size()
	_add_node(s, j.root, base, "REPLACE", s.nodes[parent].xf if parent >= 0 else IDENTITY)
	if parent >= 0:
		s.nodes[parent].ch = PackedInt32Array([first])
		s.nodes[parent].ext = 2
	else:
		s.state = 1
	_update_covers(s)


## I3S の節を取る。子があれば子の節を足し、なければ形を持つタイルにする
func _fetch_i3s(s: Dictionary, url: String, parent: int) -> void:
	buildings.fetcher.fetch([url], [_cache_name(url)], func(body: PackedByteArray, _i: int):
		var j = JSON.parse_string(I3s.unzip(body).get_string_from_utf8()) if body.size() > 0 else null
		if not (j is Dictionary) or not j.has("mbs"):
			if parent < 0:
				s.state = -1
			else:
				s.nodes[parent].ext = -1
			return
		_settle(s)
		if parent < 0:
			s.nodes.append(_i3s_node(url, j.mbs))
			parent = 0
			s.state = 1
		var n: Dictionary = s.nodes[parent]
		var kids := PackedInt32Array()
		var kids_j = j.get("children")
		if kids_j is Array:
			for c in kids_j:
				kids.append(s.nodes.size())
				s.nodes.append(_i3s_node(url.get_base_dir().path_join(str(c.id)), c.mbs))
		n.ch = kids
		if kids.is_empty() and j.get("geometryData"):
			n.uri = url + "/geometries/0"
			n.ext = 0
		else:
			n.ext = 2)


static func _i3s_node(url: String, mbs: Array) -> Dictionary:
	return {ge = 0.0, uri = url, ch = PackedInt32Array(), ext = 1, add = false, rect = I3s.rect(mbs), y0 = 0.0, y1 = 0.0,
		xf = IDENTITY, mbs = mbs, cov = Rect2()}


## 3D Tiles の transform (列優先の 4x4)。地球中心の座標は 32 bit では粗いので 64 bit で掛ける
static var IDENTITY := PackedFloat64Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])


static func mul_xf(a: PackedFloat64Array, b: Array) -> PackedFloat64Array:
	var o := PackedFloat64Array()
	o.resize(16)
	for c in 4:
		for r in 4:
			var v := 0.0
			for k in 4:
				v += a[k * 4 + r] * float(b[c * 4 + k])
			o[c * 4 + r] = v
	return o


func _add_node(s: Dictionary, n: Dictionary, base: String, refine: String, xf: PackedFloat64Array) -> int:
	var i: int = s.nodes.size()
	var bv: Dictionary = n.get("boundingVolume", {})
	var node := {ge = float(n.get("geometricError", 0.0)), uri = "", ch = PackedInt32Array(), ext = 0,
		add = String(n.get("refine", refine)).to_upper() == "ADD", rect = Rect2(), y0 = 0.0, y1 = 0.0,
		xf = mul_xf(xf, n.transform) if n.has("transform") else xf}
	if bv.has("region"):
		var r: Array = bv.region
		node.rect = _rect_ll(rad_to_deg(r[0]), rad_to_deg(r[1]), rad_to_deg(r[2]), rad_to_deg(r[3]))
		node.y0 = float(r[4]) - 40.0
		node.y1 = float(r[5])
	var c = n.get("content", null)
	if c is Dictionary:
		var u: String = c.get("uri", c.get("url", ""))
		if not u.is_empty():
			node.uri = u if u.begins_with("http") else base.path_join(u).simplify_path()
			if node.uri.get_extension().to_lower() == "json":
				node.ext = 1
	s.nodes.append(node)
	var kids := PackedInt32Array()
	if not node.uri.is_empty() and node.ext == 0 and node.ge <= s.stop:
		return i
	for ch in n.get("children", []):
		kids.append(_add_node(s, ch, base, "ADD" if node.add else "REPLACE", node.xf))
	s.nodes[i].ch = kids
	return i


## 覆い = 中身を持つ一番細かい節の範囲 (そこに PLATEAU の建物がある)
func _update_covers(s: Dictionary) -> void:
	_settle(s)
	var covers: Array = []
	for n in s.nodes:
		var rect: Rect2 = n.get("cov", n.rect)
		if n.ch.is_empty() and not n.uri.is_empty() and n.ext == 0 and rect.size.x > 0.0:
			covers.append(rect)
	# 外部のタイルセットを読むたびに OSM の建物を作り直さないよう、増えた時だけ
	if covers.size() != s.covers.size():
		_covers_ver += 1
	s.covers = covers


# ---------------------------------------------------------------- タイルの選び方
## 節 i 以下で、半径 r (+ 余裕) にかかる一番細かいタイルを用意し、出せるものを shown に入れる
func _visit(code: String, s: Dictionary, i: int, cam: Vector3, r: float, shown: Dictionary, bias := 0.0) -> void:
	var n: Dictionary = s.nodes[i]
	var rect: Rect2 = n.rect
	var d := _rect_dist(rect, Vector2(cam.x, cam.z))
	if d > r + LOAD_MARGIN and rect.size.x > 0.0:
		return
	# 外部のタイルセット
	if n.ext == 1:
		n.ext = 3
		if s.i3s:
			_fetch_i3s(s, n.uri, i)
		else:
			_fetch_tileset(code, s, n.uri, i)
		return
	if n.ext == 3 or n.ext == -1:
		return
	# 細かい子があれば子へ (REPLACE の粗いタイルは大きな建物しか入っていない)。ADD は自分も
	if (n.ch.is_empty() or n.add) and not n.uri.is_empty() and n.ext == 0:
		var key := "%s/%d" % [code, i]
		if _need(key, n, d + bias):
			# 半径からはみ出した長さ (双眼鏡の所と両方に入るなら短い方)
			shown[key] = minf(float(shown.get(key, INF)), d - r)
	for c in n.ch:
		_visit(code, s, c, cam, r, shown, bias)


## タイルを用意する (取る順番は優先度の小さい順)。出せる状態なら true
func _need(key: String, n: Dictionary, prio: float) -> bool:
	var t: Dictionary = _tiles.get(key, {})
	if t.is_empty():
		t = {state = 0, mi = null, used = _tick, want = _tick, prio = prio, url = n.uri, xf = n.xf, at = n.rect.get_center(), mbs = n.get("mbs", []), fetching = false}
		_tiles[key] = t
	t.want = _tick
	t.prio = prio
	return t.state == 2 or t.state == -1


## 取る・解くを優先度の順に始める
func _schedule() -> void:
	var waiting: Array = []
	var decodable: Array = []
	var fetching := 0
	for key in _tiles:
		var t: Dictionary = _tiles[key]
		if t.state != 0:
			continue
		if t.has("data"):
			# 粗い地形のうちに置くと、細かくなった時に浮く・埋まるので待つ
			if buildings.terrain and not buildings.terrain.has_fine_height(Vector3(t.at.x, 0.0, t.at.y), 12):
				continue
			decodable.append(key)
		elif t.fetching:
			fetching += 1
		elif t.want == _tick:
			waiting.append(key)
	var by_prio := func(a, b): return _tiles[a].prio < _tiles[b].prio
	if fetching < MAX_FETCH and not waiting.is_empty():
		waiting.sort_custom(by_prio)
		for key in waiting.slice(0, MAX_FETCH - fetching):
			_fetch_tile(key)
	if _busy < MAX_BUSY and not decodable.is_empty():
		decodable.sort_custom(by_prio)
		for key in decodable.slice(0, MAX_BUSY - _busy):
			_decode(key)


func _fetch_tile(key: String) -> void:
	var t: Dictionary = _tiles[key]
	t.fetching = true
	var url: String = t.url
	buildings.fetcher.fetch([url], [_cache_name(url)], func(body: PackedByteArray, _i: int):
		t.fetching = false
		if not _tiles.has(key):
			return
		if body.is_empty():
			t.state = -1
			return
		t.data = body, 60.0)


func _decode(key: String) -> void:
	var t: Dictionary = _tiles[key]
	t.state = 1
	_job_id += 1
	var id := _job_id
	_jobs[id] = {key = key, t0 = Time.get_ticks_msec()}
	_busy = _jobs.size()
	t.job = id
	var data: PackedByteArray = t.data
	t.erase("data")
	var xf: PackedFloat64Array = t.xf
	var mbs: Array = t.mbs
	var mobile := OS.has_feature("mobile")
	var tex_max: int = (TEX_MAX_MOBILE if mobile else TEX_MAX)[buildings.quality]
	BgJobs.fire(func():
		var res := parse_tile(data, tex_max, mobile, xf) if mbs.is_empty() else I3s.parse(data, mbs)
		_decoded.call_deferred(key, res, id))


## 終わらない作業 (まれに別スレッドが戻らない) は見切って、もう一度読む
func _watchdog() -> void:
	var now := Time.get_ticks_msec()
	for id in _jobs.keys():
		var j: Dictionary = _jobs[id]
		if now - int(j.t0) < 30000:
			continue
		_jobs.erase(id)
		var t: Dictionary = _tiles.get(j.key, {})
		if not t.is_empty() and t.get("job", -1) == id:
			t.tries = int(t.get("tries", 0)) + 1
			t.state = 0 if t.tries < 3 else -1
	_busy = _jobs.size()


func _job_done(id: int) -> void:
	_jobs.erase(id)
	_busy = _jobs.size()


func _decoded(key: String, res: Dictionary, id: int) -> void:
	if not _jobs.has(id):
		return
	if not _tiles.has(key) or res.is_empty():
		_job_done(id)
		if _tiles.has(key):
			_tiles[key].state = -1
		return
	# 建物ごとの地面の高さ (地形がまだなら楕円体高 - おおよそのジオイド高)
	var anchor := Geo.to_world(res.lat, res.lon)
	var centers: PackedVector3Array = res.centers
	var foot: PackedVector4Array = res.foot
	var terrain := buildings.terrain
	var geoid: float = _sets[key.get_slice("/", 0)].geoid
	var dy := PackedFloat32Array()
	dy.resize(centers.size())
	for b in centers.size():
		var c := centers[b]
		if c.y == INF:
			continue
		# 保存船は MuseumShips が置くので、地図の 3D の船は出さない
		if MuseumShips.covers(Vector2(anchor.x + 0.5 * (foot[b].x + foot[b].z), anchor.z + 0.5 * (foot[b].y + foot[b].w))):
			dy[b] = NAN
			continue
		var g := NAN
		if terrain:
			g = terrain.elev_at(anchor + Vector3(c.x, 0, c.z))
			# 坂の途中の建物が谷側で浮かないよう、外形の角の一番低い地面に合わせる (水の上は除く)
			var fo := foot[b]
			for q: Vector2 in [Vector2(fo.x, fo.y), Vector2(fo.z, fo.y), Vector2(fo.x, fo.w), Vector2(fo.z, fo.w)]:
				var gq := terrain.elev_at(anchor + Vector3(lerpf(c.x, q.x, 0.8), 0, lerpf(c.z, q.y, 0.8)))
				if gq > 0.0 and (is_nan(g) or gq < g):
					g = gq
		if is_nan(g):
			dy[b] = -geoid
		else:
			dy[b] = maxf(g, 0.0) - c.y
	BgJobs.fire(func():
		var arrs := build_meshes(res, dy)
		_built.call_deferred(key, res, arrs, id))


func _built(key: String, res: Dictionary, arrs: Array, id: int) -> void:
	if not _jobs.has(id):
		return
	_job_done(id)
	if not _tiles.has(key):
		return
	var t: Dictionary = _tiles[key]
	t.state = 2
	if arrs.is_empty():
		_schedule()
		return
	var mesh := ArrayMesh.new()
	var texs := {}
	for a in arrs:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a.arr, [], {}, Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		var img: Image = res.images.get(a.img, null)
		var mat: Material = _facade_mat if _sets[key.get_slice("/", 0)].facade else _shared_mat
		if img:
			if not texs.has(a.img):
				# 画面の記憶を節約する圧縮 (使えない環境ではそのまま)。別スレッドで圧縮すると
				# 圧縮が内部で使うスレッドと取り合って止まることがあるので、ここ (主スレッド) で行う
				if img.get_width() >= 256 and not img.is_compressed():
					img.compress(Image.COMPRESS_ETC2 if OS.has_feature("mobile") else Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)
				var m := ShaderMaterial.new()
				m.shader = _shader
				m.set_shader_parameter("tex", ImageTexture.create_from_image(img))
				m.set_shader_parameter("has_tex", true)
				texs[a.img] = m
			mat = texs[a.img]
		mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = Geo.to_world(res.lat, res.lon)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	add_child(mi)
	t.mi = mi
	if not t.mbs.is_empty():
		# I3S の節の範囲は大きな球なので、建物の本当の範囲を覆いにする
		var s: Dictionary = _sets[key.get_slice("/", 0)]
		var bb := mesh.get_aabb()
		_settle(s)
		s.nodes[int(key.get_slice("/", 1))].cov = Rect2(mi.position.x + bb.position.x, mi.position.z + bb.position.z, bb.size.x, bb.size.z)
		s.dirty = true
	_schedule()


# ---------------------------------------------------------------- b3dm → 網 (別スレッド)
## b3dm か glb (3D Tiles 1.1) を解く。xf = タイルの transform。{lat, lon: 網の原点 (anchor) の緯度経度, prims: [{pos, nrm, uv, batch, idx, img}], images: {番号: Image},
##  centers: 建物ごとの (中心 x, 一番低い y, 中心 z) (anchor からの相対)}
static func parse_tile(data: PackedByteArray, tex_max: int, mobile: bool, xf := IDENTITY, keep_bottom := false) -> Dictionary:
	data = I3s.unzip(data)
	if data.size() < 28:
		return {}
	if Srb.is_srb(data):
		return Srb.parse(data)
	var magic := data.slice(0, 4).get_string_from_ascii()
	if magic != "b3dm" and magic != "glTF":
		return {}
	# 途中で切れたファイル (通信の途切れ・保存の失敗) は読まない
	if data.decode_u32(8) != data.size():
		return {}
	var ft = {}
	var glb := data
	if magic == "b3dm":
		var ftj := data.decode_u32(12)
		var ftb := data.decode_u32(16)
		var btj := data.decode_u32(20)
		var btb := data.decode_u32(24)
		if ftj > 0:
			ft = JSON.parse_string(data.slice(28, 28 + ftj).get_string_from_utf8())
		glb = data.slice(28 + ftj + ftb + btj + btb)
	if glb.size() < 20 or glb.slice(0, 4).get_string_from_ascii() != "glTF":
		return {}
	var jl := glb.decode_u32(12)
	var gj = JSON.parse_string(glb.slice(20, 20 + jl).get_string_from_utf8())
	if not (gj is Dictionary):
		return {}
	var bin := PackedByteArray()
	var off := 20 + jl
	if off + 8 <= glb.size():
		var bl := glb.decode_u32(off)
		bin = glb.slice(off + 8, off + 8 + bl)
	# 中心 (地球中心の座標)
	var rtcd := [0.0, 0.0, 0.0]
	var ext: Dictionary = gj.get("extensions", {})
	if ext.has("CESIUM_RTC"):
		rtcd = ext.CESIUM_RTC.center
	elif ft is Dictionary and ft.has("RTC_CENTER"):
		rtcd = ft.RTC_CENTER
	var r0 := float(rtcd[0])
	var r1 := float(rtcd[1])
	var r2 := float(rtcd[2])
	var cx := xf[0] * r0 + xf[4] * r1 + xf[8] * r2 + xf[12]
	var cy := xf[1] * r0 + xf[5] * r1 + xf[9] * r2 + xf[13]
	var cz := xf[2] * r0 + xf[6] * r1 + xf[10] * r2 + xf[14]
	# 中心の緯度経度・楕円体高
	var lon := atan2(cy, cx)
	var p := sqrt(cx * cx + cy * cy)
	var lat := atan2(cz, p * (1.0 - E2))
	for it in 5:
		var nn := A / sqrt(1.0 - E2 * sin(lat) * sin(lat))
		lat = atan2(cz + E2 * nn * sin(lat), p)
	var nn2 := A / sqrt(1.0 - E2 * sin(lat) * sin(lat))
	var h0 := p / cos(lat) - nn2
	if p < 1000.0:
		return {}
	var m := cos(deg_to_rad(Geo.origin_lat)) / cos(lat)
	# glTF (y 上) → 3D Tiles (z 上) → 東・北・上 → 世界 (x 東, y 上, -z 北)
	var east := Vector3(-sin(lon), cos(lon), 0.0)
	var north := Vector3(-sin(lat) * cos(lon), -sin(lat) * sin(lon), cos(lat))
	var up := Vector3(cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat))
	# タイルの向き (transform の回転) の分、方位の軸の方を逆に回しておく
	var tb := Basis(Vector3(xf[0], xf[1], xf[2]), Vector3(xf[4], xf[5], xf[6]), Vector3(xf[8], xf[9], xf[10])).transposed()
	east = tb * east
	north = tb * north
	up = tb * up
	var nbatch := int(ft.get("BATCH_LENGTH", 0)) if ft is Dictionary else 0
	# 3D Tiles 1.1: 建物の数は EXT_mesh_features にある
	for mesh in gj.get("meshes", []):
		for pr in mesh.get("primitives", []):
			for fi in pr.get("extensions", {}).get("EXT_mesh_features", {}).get("featureIds", []):
				nbatch = maxi(nbatch, int(fi.get("featureCount", 0)))
	var cmin := PackedVector3Array()
	cmin.resize(maxi(nbatch, 1))
	var csum := PackedVector3Array()
	csum.resize(cmin.size())
	var ccnt := PackedInt32Array()
	ccnt.resize(cmin.size())
	# 建物ごとの外形 (x0, z0, x1, z1)
	var foot := PackedVector4Array()
	foot.resize(cmin.size())
	for b in cmin.size():
		cmin[b] = Vector3(0, INF, 0)
		foot[b] = Vector4(INF, INF, -INF, -INF)
	var prims: Array = []
	var used_imgs := {}
	for inst in _mesh_nodes(gj):
		var mesh: Dictionary = gj.meshes[inst[0]]
		var nx: Transform3D = inst[1]
		var turned := nx != Transform3D.IDENTITY
		for pr in mesh.get("primitives", []):
			if int(pr.get("mode", 4)) != 4:
				continue
			var att := _prim_arrays(gj, bin, pr)
			if att.is_empty():
				continue
			var pos: PackedFloat32Array = att.pos
			var nv := pos.size() / 3
			var verts := PackedVector3Array()
			verts.resize(nv)
			var bid: PackedInt32Array = att.batch
			for v in nv:
				# glTF (x, y, z) → 3D Tiles (x, -z, y)
				var g := Vector3(pos[v * 3], pos[v * 3 + 1], pos[v * 3 + 2])
				if turned:
					g = nx * g
				g = Vector3(g.x, -g.z, g.y)
				var e := g.dot(east)
				var nrt := g.dot(north)
				var u := g.dot(up) + h0
				var w := Vector3(e * m, u, -nrt * m)
				verts[v] = w
				var bi := bid[v] if v < bid.size() else 0
				if bi < 0 or bi >= cmin.size():
					bi = 0
				if w.y < cmin[bi].y:
					cmin[bi].y = w.y
				var fo := foot[bi]
				foot[bi] = Vector4(minf(fo.x, w.x), minf(fo.y, w.z), maxf(fo.z, w.x), maxf(fo.w, w.z))
				csum[bi] += w
				ccnt[bi] += 1
			var norms := PackedVector3Array()
			var nr: PackedFloat32Array = att.nrm
			if nr.size() == nv * 3:
				norms.resize(nv)
				for v in nv:
					var g := Vector3(nr[v * 3], nr[v * 3 + 1], nr[v * 3 + 2])
					if turned:
						g = nx.basis * g
					g = Vector3(g.x, -g.z, g.y)
					norms[v] = Vector3(g.dot(east), g.dot(up), -g.dot(north)).normalized()
			var img_i := -1
			var mi := int(pr.get("material", -1))
			if mi >= 0 and mi < gj.get("materials", []).size():
				var pbr: Dictionary = gj.materials[mi].get("pbrMetallicRoughness", {})
				if pbr.has("baseColorTexture"):
					img_i = _tex_image(gj, int(pbr.baseColorTexture.index))
			if img_i >= 0:
				used_imgs[img_i] = true
			# 写真のない下向きの面 (建物の底) は地面の下で見えない (keep_bottom: 橋の桁の下面は残す)
			var idx: PackedInt32Array = att.idx
			if img_i < 0 and norms.size() == nv and not keep_bottom:
				var keep := PackedInt32Array()
				for t in idx.size() / 3:
					if norms[idx[t * 3]].y > -0.95:
						keep.append_array(idx.slice(t * 3, t * 3 + 3))
				idx = keep
				if idx.is_empty():
					continue
			prims.append({verts = verts, norms = norms, uv = att.uv, batch = bid, idx = idx, img = img_i})
	for b in cmin.size():
		if ccnt[b] > 0:
			var c := csum[b] / float(ccnt[b])
			cmin[b] = Vector3(c.x, cmin[b].y, c.z)
	var images := {}
	for ii in used_imgs:
		var img := _load_image(gj, bin, ii)
		if img == null:
			continue
		var sz := maxi(img.get_width(), img.get_height())
		if sz > tex_max:
			var f := float(tex_max) / float(sz)
			img.resize(maxi(int(img.get_width() * f), 1), maxi(int(img.get_height() * f), 1), Image.INTERPOLATE_BILINEAR)
		if img.get_format() != Image.FORMAT_RGB8 and img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		img.generate_mipmaps()
		images[ii] = img
	return {lat = rad_to_deg(lat), lon = rad_to_deg(lon), prims = prims, images = images, centers = cmin, foot = foot}


## 網を持つ glTF の節 [[網の番号, 節の姿勢], ...] (ハンブルクは網を真っすぐ置き、節の行列で地球上の向きに回す)
static func _mesh_nodes(gj: Dictionary) -> Array:
	var out: Array = []
	var nodes: Array = gj.get("nodes", [])
	var scenes: Array = gj.get("scenes", [])
	if nodes.is_empty() or scenes.is_empty():
		for i in gj.get("meshes", []).size():
			out.append([i, Transform3D.IDENTITY])
		return out
	var stack: Array = []
	for i in scenes[int(gj.get("scene", 0))].get("nodes", []):
		stack.append([int(i), Transform3D.IDENTITY])
	while not stack.is_empty():
		var e: Array = stack.pop_back()
		var n: Dictionary = nodes[e[0]]
		var t: Transform3D = e[1]
		if n.has("matrix"):
			var m: Array = n.matrix
			t = t * Transform3D(Basis(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]), Vector3(m[8], m[9], m[10])), Vector3(m[12], m[13], m[14]))
		else:
			var tr: Array = n.get("translation", [0, 0, 0])
			var ro: Array = n.get("rotation", [0, 0, 0, 1])
			var sc: Array = n.get("scale", [1, 1, 1])
			t = t * Transform3D(Basis(Quaternion(ro[0], ro[1], ro[2], ro[3])) * Basis.from_scale(Vector3(sc[0], sc[1], sc[2])), Vector3(tr[0], tr[1], tr[2]))
		if n.has("mesh"):
			out.append([int(n.mesh), t])
		for c in n.get("children", []):
			stack.append([int(c), t])
	return out


static func _tex_image(gj: Dictionary, ti: int) -> int:
	var texs: Array = gj.get("textures", [])
	if ti < 0 or ti >= texs.size():
		return -1
	var t: Dictionary = texs[ti]
	var e: Dictionary = t.get("extensions", {})
	for k in ["EXT_texture_webp", "KHR_texture_basisu"]:
		if e.has(k):
			return int(e[k].source)
	return int(t.get("source", -1))


static func _load_image(gj: Dictionary, bin: PackedByteArray, ii: int) -> Image:
	var ims: Array = gj.get("images", [])
	if ii < 0 or ii >= ims.size():
		return null
	var im: Dictionary = ims[ii]
	if not im.has("bufferView"):
		return null
	var bytes := _view(gj, bin, int(im.bufferView))
	var img := Image.new()
	var mime: String = im.get("mimeType", "")
	var err := ERR_FILE_UNRECOGNIZED
	if mime == "image/webp":
		err = img.load_webp_from_buffer(bytes)
	elif mime == "image/png":
		err = img.load_png_from_buffer(bytes)
	elif mime == "image/ktx2":
		err = img.load_ktx_from_buffer(bytes)
		# 縮小とミップマップのため、いったん圧縮を解く
		if err == OK and img.is_compressed():
			err = img.decompress()
	else:
		err = img.load_jpg_from_buffer(bytes)
	return img if err == OK else null


static func _view(gj: Dictionary, bin: PackedByteArray, vi: int) -> PackedByteArray:
	var bv: Dictionary = gj.bufferViews[vi]
	var o := int(bv.get("byteOffset", 0))
	return bin.slice(o, o + int(bv.byteLength))


## 1 つの primitive の値 (Draco でもそのままでも)。{pos, nrm, uv, batch, idx}
static func _prim_arrays(gj: Dictionary, bin: PackedByteArray, pr: Dictionary) -> Dictionary:
	var ex: Dictionary = pr.get("extensions", {})
	var out := {pos = PackedFloat32Array(), nrm = PackedFloat32Array(), uv = PackedFloat32Array(), batch = PackedInt32Array(), idx = PackedInt32Array()}
	if ex.has("KHR_draco_mesh_compression"):
		var dc: Dictionary = ex.KHR_draco_mesh_compression
		var r := Draco.decode(_view(gj, bin, int(dc.bufferView)))
		if r.is_empty():
			return {}
		var am: Dictionary = dc.attributes
		var atts: Dictionary = r.attributes
		for name in am:
			var uid := int(am[name])
			if not atts.has(uid):
				continue
			var v = atts[uid].values
			match name:
				"POSITION":
					out.pos = v if v is PackedFloat32Array else PackedFloat32Array(v)
				"NORMAL":
					out.nrm = v if v is PackedFloat32Array else PackedFloat32Array(v)
				"TEXCOORD_0":
					out.uv = v if v is PackedFloat32Array else PackedFloat32Array(v)
				"_BATCHID", "_FEATURE_ID_0":
					out.batch = v if v is PackedInt32Array else PackedInt32Array(Array(v))
		out.idx = r.indices
	else:
		var a: Dictionary = pr.get("attributes", {})
		if not a.has("POSITION"):
			return {}
		out.pos = _acc_f(gj, bin, int(a.POSITION))
		if a.has("NORMAL"):
			out.nrm = _acc_f(gj, bin, int(a.NORMAL))
		if a.has("TEXCOORD_0"):
			out.uv = _acc_f(gj, bin, int(a.TEXCOORD_0))
		for k in ["_BATCHID", "_FEATURE_ID_0"]:
			if a.has(k):
				var f := _acc_f(gj, bin, int(a[k]))
				var bi := PackedInt32Array()
				bi.resize(f.size())
				for i in f.size():
					bi[i] = int(f[i])
				out.batch = bi
		if pr.has("indices"):
			var f := _acc_f(gj, bin, int(pr.indices))
			var ix := PackedInt32Array()
			ix.resize(f.size())
			for i in f.size():
				ix[i] = int(f[i])
			out.idx = ix
		else:
			var ix := PackedInt32Array()
			for i in out.pos.size() / 3:
				ix.append(i)
			out.idx = ix
	if out.pos.is_empty() or out.idx.is_empty():
		return {}
	return out


## glTF の accessor を float の列で読む
static func _acc_f(gj: Dictionary, bin: PackedByteArray, ai: int) -> PackedFloat32Array:
	var acc: Dictionary = gj.accessors[ai]
	var out := PackedFloat32Array()
	if not acc.has("bufferView"):
		return out
	var bv: Dictionary = gj.bufferViews[int(acc.bufferView)]
	var nc: int = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}.get(acc.type, 1)
	var ct := int(acc.componentType)
	var cs: int = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}.get(ct, 4)
	var o := int(bv.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
	var stride := int(bv.get("byteStride", nc * cs))
	var n := int(acc.count)
	out.resize(n * nc)
	for i in n:
		for c in nc:
			var q := o + i * stride + c * cs
			var v := 0.0
			match ct:
				5126:
					v = bin.decode_float(q)
				5125:
					v = bin.decode_u32(q)
				5123:
					v = bin.decode_u16(q)
				5122:
					v = bin.decode_s16(q)
				5121:
					v = bin[q]
				5120:
					v = bin.decode_s8(q)
			out[i * nc + c] = v
	return out


## 地面に合わせて網の配列を作る (別スレッド)。dy = 建物ごとの上下のずれ
## dy = 建物ごとに上げる高さ [m] (NAN = 出さない)
static func build_meshes(res: Dictionary, dy: PackedFloat32Array) -> Array:
	var out: Array = []
	var centers: PackedVector3Array = res.centers
	var gone := {}
	for b in dy.size():
		if is_nan(dy[b]):
			gone[b] = true
			dy[b] = 0.0
	for pr in res.prims:
		var verts: PackedVector3Array = pr.verts
		var bid: PackedInt32Array = pr.batch
		for v in verts.size():
			var bi := bid[v] if v < bid.size() else 0
			if bi >= 0 and bi < dy.size():
				verts[v].y += dy[bi]
			else:
				verts[v].y += dy[0] if dy.size() > 0 else 0.0
		# glTF は反時計回りが表、Godot は時計回りが表
		var src: PackedInt32Array = pr.idx
		var idx := PackedInt32Array()
		idx.resize(src.size())
		for t in src.size() / 3:
			idx[t * 3] = src[t * 3]
			idx[t * 3 + 1] = src[t * 3 + 2]
			idx[t * 3 + 2] = src[t * 3 + 1]
		if not gone.is_empty():
			var kept := PackedInt32Array()
			for t in idx.size() / 3:
				var v := idx[t * 3]
				if not gone.has(bid[v] if v < bid.size() else 0):
					kept.append_array(idx.slice(t * 3, t * 3 + 3))
			if kept.is_empty():
				continue
			idx = kept
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		var norms: PackedVector3Array = pr.norms
		if norms.size() == verts.size():
			arr[Mesh.ARRAY_NORMAL] = norms
		var uv: PackedFloat32Array = pr.uv
		if pr.img >= 0 and uv.size() == verts.size() * 2:
			var uvs := PackedVector2Array()
			uvs.resize(verts.size())
			for v in verts.size():
				uvs[v] = Vector2(uv[v * 2], uv[v * 2 + 1])
			arr[Mesh.ARRAY_TEX_UV] = uvs
		# 建物の中心 (シェーダーが建物ごとに出す・出さないを決める)
		var cc := PackedFloat32Array()
		# (中心 x, 中心 z, 建物の一番低い所の y: 夜の窓の階の高さに使う)
		cc.resize(verts.size() * 3)
		for v in verts.size():
			var bi := bid[v] if v < bid.size() else 0
			var c := centers[bi] if bi >= 0 and bi < centers.size() else verts[v]
			cc[v * 3] = c.x
			cc[v * 3 + 1] = c.z
			cc[v * 3 + 2] = c.y + (dy[bi] if bi >= 0 and bi < dy.size() else 0.0)
		arr[Mesh.ARRAY_CUSTOM0] = cc
		arr[Mesh.ARRAY_INDEX] = idx
		out.append({arr = arr, img = pr.img if uv.size() == verts.size() * 2 else -1})
	return out


## 原点が移った: 網と、データの組・節の範囲 (世界の xz) を直す
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tiles.values():
		t.at = sh.rect(Rect2(t.at, Vector2.ZERO)).position
		if t.mi:
			sh.tile(t.mi)
	for s in _sets.values():
		s.bounds = sh.rect(s.bounds)
		# 節は 1 組に何千もあるので、次に使うときにまとめて直す (_settle)
		if s.has("moved"):
			(s.moved as Geo.Shift).then(sh)
		else:
			s.moved = sh.copy()
	_timer = 0.0   # 印の画像の位置もすぐに直す


## 原点が移った分を、組の節の範囲に反映する (使う前に呼ぶ)
func _settle(s: Dictionary) -> void:
	if not s.has("moved"):
		return
	var sh: Geo.Shift = s.moved
	s.erase("moved")
	for n in s.nodes:
		n.rect = sh.rect(n.rect)
		if n.has("cov"):
			n.cov = sh.rect(n.cov)
	for i in s.covers.size():
		s.covers[i] = sh.rect(s.covers[i])
