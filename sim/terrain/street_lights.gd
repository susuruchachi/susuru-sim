class_name StreetLights
extends Node3D
## 夜の街灯。OpenStreetMap の道 (ベクトルタイルの transportation 層) に沿って一定の間隔で灯りを置く。
## 本物の光源は使わない: 灯りの玉 (いつも数画素は見える板) と、近くでは足元の路面を照らす丸い明るみを
## 足し算で描くだけなので、数万個あっても軽い。
## 近く (建物を出す範囲) は Buildings の z14 タイルごとに作る (build)。その先の遠くはこのノードが
## z12 タイル (主な道だけ) で作り、夜だけ読み込む。

## 道の種類 → [間隔 m, 道の中心からの横のずれ m, 両側に交互なら 1, 色 0 = 白 (LED) / 1 = 橙 (ナトリウム)]
const ROADS := {
	"motorway": [45.0, 9.0, 1, 1], "trunk": [38.0, 8.0, 1, 1], "primary": [32.0, 7.0, 1, 0],
	"secondary": [34.0, 6.0, 1, 0], "tertiary": [38.0, 5.0, 0, 0], "minor": [42.0, 4.0, 0, 0],
	"service": [55.0, 3.0, 0, 0],
}
## 遠く (z14 の遠いタイル・z12) では主な道だけ
const FAR_CLASSES := ["motorway", "trunk", "primary", "secondary"]
const POLE_H := 7.5
const WHITE := Color(1.0, 0.93, 0.82)
const SODIUM := Color(1.0, 0.62, 0.28)
## 画質ごと: 遠くの街灯を出す距離 [m]
const FAR_RANGE: Array[float] = [9000.0, 13000.0, 18000.0]
const FZ := 12

static var _material: ShaderMaterial

var buildings: Buildings
var night := 0.0
## "x/y" → {state: 0 取得中 1 データあり 2 作成中 3 済, data, mi}
var _tiles := {}
var _timer := 0.0
var _busy := 0
var _far_mat: ShaderMaterial


static func material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = load("res://sim/terrain/street_lights.gdshader")
	return _material


## タイルの街灯の網 (無ければ [])。ground = Buildings と同じ地面の格子 g x g。far = 主な道だけ
static func build(data: PackedByteArray, size: float, ground: PackedFloat32Array, g: int, far: bool) -> Array:
	var layer := Mvt.read_lines(data, "transportation")
	if not layer.has("features"):
		return []
	var k := size / float(layer.extent)
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	var corners: Array[Vector2] = [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
	for f in layer.features:
		var props: Dictionary = f.props
		var cls := str(props.get("class", ""))
		if not ROADS.has(cls) or (far and not cls in FAR_CLASSES):
			continue
		var br := str(props.get("brunnel", ""))
		if br == "tunnel" or br == "bridge":
			continue
		var spec: Array = ROADS[cls]
		var step: float = spec[0] * (1.6 if far else 1.0)
		var off: float = spec[1]
		var c: Color = SODIUM if spec[3] == 1 else WHITE
		for line in f.lines:
			var carry := step * 0.5
			var side := 1.0
			for i in line.size() - 1:
				var a: Vector2 = line[i] * k
				var b: Vector2 = line[i + 1] * k
				var L := a.distance_to(b)
				if L < 0.01:
					continue
				var dir := (b - a) / L
				var nrm := Vector2(-dir.y, dir.x)
				var t := carry
				while t < L:
					var p := a + dir * t + nrm * off * side
					if spec[2] == 1:
						side = -side
					t += step
					if p.x < 0.0 or p.y < 0.0 or p.x >= size or p.y >= size:
						continue
					var h := _ground(ground, g, p / size)
					var base := v.size()
					# 灯り (COLOR.a = 1) と足元の明るみ (0)。4 つの角は同じ点、広げるのはシェーダー
					for kind in 2:
						var q := Vector3(p.x, h + (POLE_H if kind == 0 else 0.4), p.y)
						for cn in corners:
							v.append(q)
							uv.append(cn)
							col.append(Color(c.r, c.g, c.b, 1.0 - kind))
						var s := base + kind * 4
						idx.append_array([s, s + 1, s + 2, s, s + 2, s + 3])
				carry = t - L
	if v.is_empty():
		return []
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


static func _ground(gr: PackedFloat32Array, g: int, uv: Vector2) -> float:
	var p := uv.clamp(Vector2.ZERO, Vector2.ONE) * (g - 1)
	var i := mini(int(p.x), g - 2)
	var j := mini(int(p.y), g - 2)
	var f := p - Vector2(i, j)
	var h0 := lerpf(gr[j * g + i], gr[j * g + i + 1], f.x)
	var h1 := lerpf(gr[(j + 1) * g + i], gr[(j + 1) * g + i + 1], f.x)
	return lerpf(h0, h1, f.y)


## 網の配列 → 影を落とさない MeshInstance3D
static func make_instance(arr: Array, mat: Material) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = mesh.get_aabb().grow(20.0)
	return mi


func _ready() -> void:
	_far_mat = material().duplicate()


func set_night(n: float) -> void:
	night = n
	material().set_shader_parameter("night", n)
	_far_mat.set_shader_parameter("night", n)
	visible = n > 0.01


# ---------------------------------------------------------------- 遠くの街灯 (z12)
func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or buildings == null or buildings.camera == null or buildings._template.is_empty():
		return
	_timer = 0.5
	if night <= 0.01:
		return
	var cam := buildings.camera.global_position
	var near: float = Buildings.RANGE[buildings.quality]
	var rng: float = FAR_RANGE[buildings.quality]
	# 建物の範囲の内側は z14 の街灯が出る。高い所からはもっと広く (それでも見える範囲だけ)
	_far_mat.set_shader_parameter("min_d", near if cam.y < near else 0.0)
	rng = maxf(rng, minf(cam.y * 3.0, 40000.0))
	var a := Geo.tile_at(FZ, cam - Vector3(rng, 0, rng))
	var b := Geo.tile_at(FZ, cam + Vector3(rng, 0, rng))
	var s := Geo.tile_size(FZ)
	var keep := {}
	for y in range(int(a.y), int(b.y) + 1):
		for x in range(int(a.x), int(b.x) + 1):
			var o := Geo.tile_origin(FZ, x, y)
			var d := Vector2(maxf(maxf(o.x - cam.x, cam.x - o.x - s), 0.0), maxf(maxf(o.z - cam.z, cam.z - o.z - s), 0.0)).length()
			if d > rng:
				continue
			var key := "%d/%d" % [x, y]
			keep[key] = true
			_want(key, x, y)
	for kk in _tiles.keys():
		if not keep.has(kk) and _tiles[kk].state != 2:
			if _tiles[kk].mi:
				_tiles[kk].mi.queue_free()
			_tiles.erase(kk)


func _want(key: String, x: int, y: int) -> void:
	if not _tiles.has(key):
		_tiles[key] = {state = 0, data = null, mi = null}
		var url := buildings._template.replace("{z}", str(FZ)).replace("{x}", str(x)).replace("{y}", str(y))
		buildings.fetcher.fetch([url], ["of/%d/%d/%d.pbf" % [FZ, x, y]], func(body: PackedByteArray, _i: int):
			if _tiles.has(key):
				_tiles[key].data = body
				_tiles[key].state = 1)
		return
	var t: Dictionary = _tiles[key]
	if t.state != 1 or _busy >= 1 or (t.data as PackedByteArray).is_empty():
		return
	var o := Geo.tile_origin(FZ, x, y)
	var s := Geo.tile_size(FZ)
	var g := Buildings.G
	var ground := PackedFloat32Array()
	ground.resize(g * g)
	for j in g:
		for i in g:
			var h := buildings.terrain.height_at(o + Vector3(s * i / (g - 1), 0, s * j / (g - 1))) if buildings.terrain else 0.0
			ground[j * g + i] = 0.0 if is_nan(h) else maxf(h, 0.0)
	t.state = 2
	_busy += 1
	var data: PackedByteArray = t.data
	WorkerThreadPool.add_task(func():
		var arr := build(data, s, ground, g, true)
		_built.call_deferred(key, x, y, arr))


func _built(key: String, x: int, y: int, arr: Array) -> void:
	_busy -= 1
	if not _tiles.has(key):
		return
	var t: Dictionary = _tiles[key]
	t.state = 3
	t.data = null
	if arr.is_empty():
		return
	var mi := make_instance(arr, _far_mat)
	mi.position = Geo.tile_origin(FZ, x, y)
	add_child(mi)
	t.mi = mi


## 原点が移った (近くの街灯は Buildings が直す)
func geo_rebase(sh: Geo.Shift) -> void:
	for t in _tiles.values():
		if t.mi:
			sh.tile(t.mi)
