class_name NightSky
extends Node3D
## 本物の星空: 肉眼で見える約 9100 個の星 (Yale Bright Star Catalogue) と 5 つの惑星、オーロラの幕。
## 空のシェーダーではなく点の網で描く (1 回の描画で済み、空の映り込みの地図を毎コマ作り直さなくてよい)。
## 向き・見え方の値は SkyTime が渡す。天の川と街明かりの空は sky.gdshader。

const LIGHT_MAP := preload("res://assets/sky/city_light.png")
const CATALOG := preload("res://assets/sky/stars.json")
const ARCS := 4
const COLUMNS := 280
const ROWS := 7

## false: 惑星は SolarView が描く
var planets_on := true
var star_material := ShaderMaterial.new()
var aurora_material := ShaderMaterial.new()
var _stars: MeshInstance3D
var _planets: MeshInstance3D
var _aurora: MeshInstance3D
var _planet_day := -1.0e9
static var _light_image: Image


func _ready() -> void:
	star_material.shader = preload("res://sim/env/stars.gdshader")
	star_material.render_priority = -100   # 煙や雨より先に描く
	aurora_material.shader = preload("res://sim/env/aurora.gdshader")
	aurora_material.render_priority = -99
	_stars = _instance(_catalog_mesh(), star_material)
	_planets = _instance(null, star_material)
	_aurora = _instance(null, aurora_material)
	_aurora.visible = false


func _instance(m: Mesh, mat: Material) -> MeshInstance3D:
	var i := MeshInstance3D.new()
	i.mesh = m
	i.material_override = mat
	i.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 位置はシェーダーが決めるので、いつも描く
	i.custom_aabb = AABB(Vector3.ONE * -1.0e6, Vector3.ONE * 2.0e6)
	add_child(i)
	return i


static func star_count() -> int:
	return _catalog().size() / 8


static func _catalog() -> PackedByteArray:
	return Marshalls.base64_to_raw(CATALOG.data.stars)


static func _catalog_mesh() -> ArrayMesh:
	var b := _catalog()
	var list: Array[Dictionary] = []
	for i in b.size() / 8:
		var o := i * 8
		list.append({dir = Vector3(b.decode_s16(o), b.decode_s16(o + 2), b.decode_s16(o + 4)).normalized(),
			mag = b[o + 6] / 25.0 - 2.0, bv = b[o + 7] / 85.0 - 0.5, tw = fmod(i * 0.618034, 1.0) + 0.001})
	return _points(list)


static func _points(list: Array[Dictionary]) -> ArrayMesh:
	var v := PackedVector3Array()
	var c := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	const CORNERS: Array[Vector2] = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for s in list:
		var n := v.size()
		var col := star_color(s.bv)
		for k in CORNERS:
			v.append(s.dir)
			c.append(col)
			uv.append(k)
			uv2.append(Vector2(s.mag, s.get("tw", -1.0)))
		idx.append_array(PackedInt32Array([n, n + 1, n + 2, n, n + 2, n + 3]))
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_COLOR] = c
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_TEX_UV2] = uv2
	a[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


## 星の色: B-V 色指数 → 表面温度 (Ballesteros 2012) → 黒体の色の近似。明るさは等級で決めるので最大を 1 にそろえる
static func star_color(bv: float) -> Color:
	var t := 4600.0 * (1.0 / (0.92 * bv + 1.7) + 1.0 / (0.92 * bv + 0.62)) / 100.0
	var r := 1.0 if t <= 66.0 else 1.2929 * pow(t - 60.0, -0.1332)
	var g := 0.3901 * log(t) - 0.6318 if t <= 66.0 else 1.1299 * pow(t - 60.0, -0.0755)
	var b := 1.0 if t >= 66.0 else 0.5432 * log(maxf(t - 10.0, 1.0)) - 1.1963
	return Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(b, 0.0, 1.0)).srgb_to_linear()


func update_planets(jd: float) -> void:
	if absf(jd - _planet_day) < 0.2:
		return
	_planet_day = jd
	_planets.mesh = _points(Astro.planets(jd))


func show_aurora(on: bool) -> void:
	if on and _aurora.mesh == null:
		_aurora.mesh = _aurora_mesh()
	_aurora.visible = on


func show_stars(on: bool) -> void:
	_stars.visible = on
	_planets.visible = on and planets_on


static func _aurora_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	for k in ARCS:
		for i in COLUMNS + 1:
			for j in ROWS:
				var n := v.size()
				v.append(Vector3(2.0 * i / COLUMNS - 1.0, float(j) / (ROWS - 1), k))
				if i < COLUMNS and j < ROWS - 1:
					idx.append_array(PackedInt32Array([n, n + 1, n + ROWS, n + 1, n + ROWS + 1, n + ROWS]))
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


## 街明かり: その場所の夜空が自然の何倍明るいか。[天頂, 北・北東・…・北西 の地平線 (8 個)]
## 衛星から見た街の明かり (約 11 km 格子) を、距離の 2.5 乗で弱まるとして 180 km 先まで足す (Walker の法則)
static func city_glow(lat: float, lon: float) -> PackedFloat32Array:
	if _light_image == null:
		_light_image = LIGHT_MAP.get_image()
		if _light_image.is_compressed():
			_light_image.decompress()
	var out := PackedFloat32Array()
	out.resize(9)
	var w := _light_image.get_width()
	var h := _light_image.get_height()
	var cl := maxf(cos(deg_to_rad(lat)), 0.05)
	var y0 := (90.0 - lat) * 10.0
	var x0 := (lon + 180.0) * 10.0
	var nx := mini(ceili(16.0 / cl), 120)
	for y in range(maxi(int(y0) - 16, 0), mini(int(y0) + 17, h)):
		for xi in range(int(x0) - nx, int(x0) + nx + 1):
			var l := _light_image.get_pixel(posmod(xi, w), y).r
			if l <= 0.0:
				continue
			var e := (xi + 0.5 - x0) * 11.1 * cl
			var n := (y0 - y - 0.5) * 11.1
			var d2 := e * e + n * n
			if d2 > 180.0 * 180.0:
				continue
			var q := 2600.0 * pow(l, 2.5) * cl * pow(d2 + 150.0, -1.25)
			out[0] += q
			# 近くの明かりは全方位に、遠くの明かりはその方角に
			var spread := 150.0 / (d2 + 150.0)
			var a := fposmod(atan2(e, n) / TAU, 1.0) * 8.0
			var k := int(a) % 8
			var f := a - floorf(a)
			for s in 8:
				out[1 + s] += q * spread
			out[1 + k] += q * (1.0 - spread) * 8.0 * (1.0 - f)
			out[1 + (k + 1) % 8] += q * (1.0 - spread) * 8.0 * f
	return out
