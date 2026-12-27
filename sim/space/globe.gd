class_name Globe
extends MeshInstance3D
## 高い所から見下ろした地球 (globe.gdshader)。地形より遠い所と、宇宙から見た地面はこれが描く。
## 真下のまわりは衛星写真のタイル (Sentinel-2 cloudless) を 6 × 6 枚ずつ 2 段の細かさで重ねる。タイルは置き場 (6 × 6) を回して使う。
## 地球の昼・夜・雲・海の画像: Solar System Scope (CC BY 4.0)。

const N := 6
const FROM := 12000.0            # この高さから薄く出始める [m]
const FULL := 22000.0

var sky: SkyTime
## 地球のそばにいない (円盤として SolarView が描く)
var far_off := false
var fetcher: TileFetcher
var mat: ShaderMaterial
var _arr: Texture2DArray
var _have := PackedFloat32Array()
var _at: Array = []              # 置き場ごとの、欲しいタイル (z, x, y)
var _t := 0.0
var _loaded := false
var _zoom := [0, 0]
var _box := [Vector4.ZERO, Vector4.ZERO]


func _ready() -> void:
	var m := BoxMesh.new()
	m.size = Vector3(2, 2, 2)
	mesh = m
	mat = ShaderMaterial.new()
	mat.shader = preload("res://sim/space/globe.gdshader")
	mat.render_priority = -100
	material_override = mat
	extra_cull_margin = 16384.0
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false
	fetcher = TileFetcher.new()
	fetcher.newest_first = true
	fetcher.offline = DisplayServer.get_name() == "headless" or "--no-terrain" in OS.get_cmdline_user_args()
	add_child(fetcher)
	_have.resize(2 * N * N)
	_at.resize(2 * N * N)
	_at.fill(Vector3i(-1, 0, 0))


## alt: カメラの高さ [m]、p: カメラの世界の位置
func update(dt: float, cam: Camera3D, alt: float) -> void:
	visible = alt > FROM and not far_off
	if not visible:
		return
	if not _loaded:
		# 画像は大きいので、初めて高い所へ上がったときに読む
		_loaded = true
		for k in ["day", "night", "clouds", "ocean"]:
			mat.set_shader_parameter(k, load("res://assets/space/earth_%s.jpg" % k))
	global_position = cam.global_position
	var ll := Geo.to_latlon(cam.global_position)
	var la := deg_to_rad(ll.x)
	var lo := deg_to_rad(ll.y)
	mat.set_shader_parameter("e_axis", Vector3(-sin(lo), cos(lo), 0.0))
	mat.set_shader_parameter("u_axis", Vector3(cos(la) * cos(lo), cos(la) * sin(lo), sin(la)))
	mat.set_shader_parameter("s_axis", Vector3(sin(la) * cos(lo), sin(la) * sin(lo), -cos(la)))
	mat.set_shader_parameter("fade", smoothstep(FROM, FULL, alt))
	var px := deg_to_rad(cam.fov) / maxf(cam.get_viewport().get_visible_rect().size.y, 200.0)
	mat.set_shader_parameter("px", px)
	if sky:
		mat.set_shader_parameter("sun_dir", sky.sun_dir)
		mat.set_shader_parameter("moon_dir", sky.moon_dir)
		mat.set_shader_parameter("sun_e", sky.sun_e0)
		mat.set_shader_parameter("moon_e", float(sky.sky_material.get_shader_parameter("moon_e")) * 1.2)
		mat.set_shader_parameter("gain", 1.4 / maxf(sky.exposure, 0.3))
	_t -= dt
	if _t <= 0.0:
		_t = 0.25
		_want(ll, alt, px)
	for i in _have.size():
		if _have[i] > 0.0 and _have[i] < 1.0:
			_have[i] = minf(_have[i] + dt * 2.0, 1.0)
	mat.set_shader_parameter("have", _have)


## 描く直前に、カメラの今の高さへ合わせる (空の大気の層と同じ値を使い、ふちがずれないようにする)。
## space: 地形を描いていない高さ。そこでは一番遠くに描く (手前に描くと、離れて見た船や敵が隠れる)
func place(cam: Camera3D, alt: float, space: bool) -> void:
	if not visible:
		return
	global_position = cam.global_position
	mat.set_shader_parameter("h", alt / 1000.0)
	mat.set_shader_parameter("reach", 0.0 if space else alt * 0.45)      # 箱の角は 1.73 倍遠い


func _want(ll: Vector2, alt: float, px: float) -> void:
	if fetcher.offline:
		return
	# 真下で 1 画素がタイルの 1 画素くらいになる細かさ
	var z := clampi(floori(log(156543.0 * maxf(cos(deg_to_rad(ll.x)), 0.05) / maxf(alt * px, 1.0)) / log(2.0)), 3, 12)
	for l in 2:
		var zz := maxi(z - 2 * l, 2)
		if zz != _zoom[l]:
			_zoom[l] = zz
			for i in N * N:
				_at[l * N * N + i] = Vector3i(-1, 0, 0)
				_have[l * N * N + i] = 0.0
		var n := 1 << zz
		var c := Vector2((ll.y + 180.0) / 360.0 * n, (0.5 - log(tan(PI * 0.25 + deg_to_rad(clampf(ll.x, -84.0, 84.0)) * 0.5)) / TAU) * n)
		var x0 := roundi(c.x) - N / 2
		var y0 := clampi(roundi(c.y) - N / 2, 0, maxi(n - N, 0))
		var w := mini(N, n)
		_box[l] = Vector4(x0, y0, x0 + w - 1, y0 + w - 1)
		for j in w:
			for i in w:
				var x := posmod(x0 + i, n)
				var y := y0 + j
				var k := posmod(x, N) + N * posmod(y, N) + l * N * N
				var key := Vector3i(zz, x, y)
				if _at[k] == key:
					continue
				_at[k] = key
				_have[k] = 0.0
				_fetch(k, key)
	mat.set_shader_parameter("zoom", Vector2(1 << _zoom[0], 1 << _zoom[1]))
	mat.set_shader_parameter("have_box", _box)


func _fetch(k: int, key: Vector3i) -> void:
	var url := Terrain.EOX_URL % [key.x, key.z, key.y]
	var keep := func(): return _at[k] == key and visible
	fetcher.fetch([url], ["i1/%d/%d/%d.jpg" % [key.x, key.y, key.z]], func(body: PackedByteArray, _i: int):
		if body.is_empty() or _at[k] != key:
			return
		fetcher.jobs.run(_decode.bind(body), _put.bind(k, key)), 20.0, keep)


static func _decode(body: PackedByteArray) -> Image:
	var im := Image.new()
	if (im.load_jpg_from_buffer(body) if body.size() > 2 and body[0] == 0xFF else im.load_png_from_buffer(body)) != OK:
		return null
	if im.get_width() != 256 or im.get_height() != 256:
		im.resize(256, 256)
	im.convert(Image.FORMAT_RGB8)
	im.generate_mipmaps()
	return im


func _put(im: Image, k: int, key: Vector3i) -> void:
	if im == null or _at[k] != key:
		return
	if _arr == null:
		var blank: Array[Image] = []
		for i in 2 * N * N:
			blank.append(im)
		_arr = Texture2DArray.new()
		_arr.create_from_images(blank)
		mat.set_shader_parameter("tiles", _arr)
	_arr.update_layer(im, k)
	_have[k] = 0.05
