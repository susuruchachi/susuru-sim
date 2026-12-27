class_name BodyTerrain
extends Node3D
## ほかの天体の地面。地図を 4 つずつに割っていく網で、近い所ほど細かく作る (形は BodyShape、色は NASA などの写真のタイル)。
## 遠くの天体もそのままの大きさで置くと描ける距離を超えるので、カメラを中心に全体を縮めて描く (見え方は変わらない)。
## 座標は、天体と一緒に回る座標の 64 bit の値と宇宙船の位置との差から毎コマ作る。

const TREK := "https://trek.nasa.gov/tiles/%s/1.0.0/default/default028mm/%d/%d/%d.%s"

var body: Solar.Body
var shape: BodyShape
var fetcher: TileFetcher
var under_h := 0.0               # 最後に調べた、真下の地面の高さ [m]
var _jobs := BgJobs.new()
var _nodes := {}                 # Vector3i(z, x, y) → Chunk
var _busy := {}
var _roots: Array[Vector3i] = []
var _tex := {}                   # Vector3i → [Texture か null, 最後に使った時]
var _map: ImageTexture
var _t := 0.0
var _ax := 0.0                   # カメラの位置 (天体と回る座標)
var _ay := 0.0
var _az := 0.0
var _show: Array[Vector3i] = []
var _shader: Shader = preload("res://sim/space/body_ground.gdshader")
var _rock: ArrayMesh
var _rock_mat: StandardMaterial3D
var _root := Node3D.new()


class Chunk:
	var node: MeshInstance3D
	var mat: ShaderMaterial
	var h: PackedFloat32Array
	var mid: PackedFloat64Array
	var size := 1.0
	var tex := Vector3i(-1, 0, 0)
	var used := 0


func _ready() -> void:
	add_child(_jobs)
	add_child(_root)
	fetcher = TileFetcher.new()
	fetcher.newest_first = true
	fetcher.offline = DisplayServer.get_name() == "headless" or "--no-terrain" in OS.get_cmdline_user_args()
	add_child(fetcher)
	visible = false


static var _grain: ImageTexture


## 砂と小石のむら (つなぎ目なし)
static func grain() -> ImageTexture:
	if _grain == null:
		var f := FastNoiseLite.new()
		f.noise_type = FastNoiseLite.TYPE_SIMPLEX
		f.frequency = 0.03
		f.fractal_octaves = 5
		f.fractal_gain = 0.72
		var im := f.get_seamless_image(256, 256)
		im.generate_mipmaps()
		_grain = ImageTexture.create_from_image(im)
	return _grain


## 描く天体を替える。null = 描かない
func show_body(b: Solar.Body) -> void:
	if b == body:
		return
	body = b
	for k in _nodes:
		_nodes[k].node.queue_free()
	_nodes.clear()
	_busy.clear()
	_tex.clear()
	_show.clear()
	_map = null
	shape = null
	_rock = null
	visible = false
	if b == null:
		return
	var s := BodyShape.new(b)
	shape = s
	_jobs.run(func(): s.load_files(), func(_r):
		if shape == s:
			_map = ImageTexture.create_from_image(s.image)
			s.image = null)
	_roots.clear()
	var z := 2 if b.r > 20000.0 else 1
	for y in 1 << z:
		for x in 2 << z:
			_roots.append(Vector3i(z, x, y))


## すぐに要るとき (置いた直後): 地面の高さが分かるまで待たずに読む
func ensure(b: Solar.Body) -> void:
	show_body(b)
	while not shape.ready:
		OS.delay_msec(2)


## 高さ [m]。緯度・経度 [度]
func height(lat: float, lon: float) -> float:
	if shape == null or not shape.ready:
		return 0.0
	var u := fposmod(lon + 180.0, 360.0) / 360.0
	var v := clampf((90.0 - lat) / 180.0, 0.0, 0.9999999)
	for z in range(shape.finest, maxi(shape.finest - 4, 0), -1):
		var n := 1 << z
		var c: Chunk = _nodes.get(Vector3i(z, int(u * 2 * n), int(v * n)))
		if c:
			var x := fposmod(u * 2 * n, 1.0) * BodyShape.N
			var y := fposmod(v * n, 1.0) * BodyShape.N
			var i := mini(int(x), BodyShape.N - 1)
			var j := mini(int(y), BodyShape.N - 1)
			var f := x - i
			var g := y - j
			var k := j * (BodyShape.N + 1) + i
			var q := k + BodyShape.N + 1
			# 描いている三角形の上
			if f > g:
				return c.h[k] + (c.h[k + 1] - c.h[k]) * f + (c.h[q + 1] - c.h[k + 1]) * g
			return c.h[k] + (c.h[q] - c.h[k]) * g + (c.h[q + 1] - c.h[q]) * f
	return shape.height(u, v)


## 宇宙船から p (世界の座標) の所の、真下の地面の高さ (世界の座標の y。宇宙船が原点)
func under(o: Orbit, p: Vector3) -> float:
	var d := o.frame() * p
	var x := o.x + float(d.x)
	var y := o.y + float(d.y)
	var z := o.z + float(d.z)
	var r := sqrt(x * x + y * y + z * z)
	under_h = height(rad_to_deg(asin(clampf(z / r, -1.0, 1.0))), rad_to_deg(atan2(y, x) - o.ang))
	return under_h + body.r - r + p.y


## cx, cy, cz: カメラの位置 (天体の中心から、天体と一緒に回る座標 [m])、turn: その座標 → 世界、far: 描ける距離
func update(dt: float, cam: Camera3D, cx: float, cy: float, cz: float, turn: Basis, far: float) -> void:
	if body == null or _map == null:
		return
	_ax = cx
	_ay = cy
	_az = cz
	var d := sqrt(cx * cx + cy * cy + cz * cz)
	var alt := maxf(d - body.r, 1.0)
	# 見える一番遠い所が、描ける距離に収まるように縮める
	var reach := minf(d + body.r, sqrt(maxf(d * d - body.r * body.r * 0.97, 0.0)) + sqrt(2.0 * body.r * maxf(body.r * 0.006, 3000.0)))
	var k := minf(1.0, far * 0.92 / reach)
	k = lerpf(1.0, k, smoothstep(4000.0, 15000.0, alt)) if body.r > 60000.0 else k
	param("shrink", k)
	_root.global_transform = Transform3D(turn.scaled(Vector3.ONE * k), cam.global_position)
	_t -= dt
	if _t <= 0.0:
		_t = 0.12
		_select(d, alt)
	for key in _show:
		var c: Chunk = _nodes[key]
		c.node.position = Vector3(c.mid[0] - cx, c.mid[1] - cy, c.mid[2] - cz)
	visible = not _show.is_empty()


func param(k: String, v: Variant) -> void:
	for key in _show:
		(_nodes[key] as Chunk).mat.set_shader_parameter(k, v)


var _want: Array = []
var _frame := 0


func _select(d: float, alt: float) -> void:
	_frame += 1
	_want.clear()
	var next: Array[Vector3i] = []
	var low := body.r * 0.992
	var hor := acos(clampf(low / d, 0.0, 1.0)) + acos(clampf(low / (low + body.r * 0.012), 0.0, 1.0)) if not body.irregular() else PI
	var detail: float = [1.5, 2.0, 2.7][clampi(GraphicsQuality.value("terrain"), 0, 2)]
	for r in _roots:
		_visit(r, d, hor, detail, next)
	for k in _show:
		if k not in next:
			_nodes[k].node.visible = false
	for k in next:
		_nodes[k].node.visible = true
	_show = next
	_want.sort_custom(func(a, b): return a[0] < b[0])
	var most := 2 if OS.has_feature("mobile") or OS.has_feature("web") else 4
	for w: Array in _want:
		if _busy.size() >= most:
			break
		_build(w[1])
	for k in _show:
		_texture(k)
	if _frame % 20 == 0:
		_clean()


func _center(k: Vector3i) -> PackedFloat64Array:
	var n := 1 << k.x
	return shape.point((k.y + 0.5) / (2.0 * n), (k.z + 0.5) / n, 0.0)


## k を描けるなら next に足して true
func _visit(k: Vector3i, d: float, hor: float, detail: float, next: Array[Vector3i]) -> bool:
	var n := 1 << k.x
	var side := PI * body.r / n
	var c: Chunk = _nodes.get(k)
	var m := c.mid if c else _center(k)
	var half := c.size if c else side * 0.8
	var x := m[0] - _ax
	var y := m[1] - _ay
	var z := m[2] - _az
	var near := sqrt(x * x + y * y + z * z)
	if hor < PI:
		var dot := (m[0] * _ax + m[1] * _ay + m[2] * _az) / (d * sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]))
		if acos(clampf(dot, -1.0, 1.0)) > hor + half / body.r * 1.1:
			return true      # 地平線の向こう: 描かなくてよい
	if c:
		c.used = _frame
	else:
		_want.append([near / side, k])
	near = maxf(near - half * 0.7, 0.0)
	if k.x < shape.finest and near < side * detail:
		var got: Array[Vector3i] = []
		var ok := true
		for i in 4:
			if not _visit(Vector3i(k.x + 1, k.y * 2 + (i & 1), k.z * 2 + (i >> 1)), d, hor, detail, got):
				ok = false
		if ok or c == null:
			next.append_array(got)
			return ok
	if c == null:
		return false
	next.append(k)
	return true


func _build(k: Vector3i) -> void:
	if _busy.has(k):
		return
	_busy[k] = true
	var s := shape
	_jobs.run(func(): return s.chunk(k.x, k.y, k.z), func(r):
		if s != shape or r == null:
			return
		_busy.erase(k)
		_made(k, r))


func _made(k: Vector3i, r: Array) -> void:
	var c := Chunk.new()
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, r[0])
	c.node = MeshInstance3D.new()
	c.node.mesh = m
	c.h = r[1]
	c.mid = r[2]
	c.size = r[3]
	c.used = _frame
	c.mat = ShaderMaterial.new()
	c.mat.shader = _shader
	var n := 1 << k.x
	c.mat.set_shader_parameter("map", _map)
	c.mat.set_shader_parameter("grain", grain())
	c.mat.set_shader_parameter("map_box", Vector4(k.y / (2.0 * n), float(k.z) / n, 1.0 / (2.0 * n), 1.0 / n))
	c.mat.set_shader_parameter("tint", Vector3(body.tint.r, body.tint.g, body.tint.b) * body.gain)
	c.mat.set_shader_parameter("finer", float(1 << maxi(shape.finest - k.x, 0)))
	c.mat.set_shader_parameter("cell", PI * body.r / (1 << shape.finest))
	c.node.material_override = c.mat
	c.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	c.node.visible = false
	c.node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_root.add_child(c.node)
	if not r[4].is_empty():
		_stones(c.node, r[4])
	_nodes[k] = c


func _stones(to: Node3D, list: Array[Transform3D]) -> void:
	if _rock == null:
		_rock = _rock_mesh()
		_rock_mat = StandardMaterial3D.new()
		_rock_mat.albedo_color = _average() * 0.9
		_rock_mat.roughness = 1.0
		_rock_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _rock
	mm.instance_count = list.size()
	for i in list.size():
		mm.set_instance_transform(i, list[i])
	var n := MultiMeshInstance3D.new()
	n.multimesh = mm
	n.material_override = _rock_mat
	n.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	to.add_child(n)


func _average() -> Color:
	var im := _map.get_image()
	im.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
	var c := im.get_pixel(0, 0).srgb_to_linear()
	return Color(c.r * body.tint.r, c.g * body.tint.g, c.b * body.tint.b) * body.gain


static func _rock_mesh() -> ArrayMesh:
	var s := SphereMesh.new()
	s.radial_segments = 7
	s.rings = 4
	var a := s.get_mesh_arrays()
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var f := FastNoiseLite.new()
	f.frequency = 1.3
	for i in v.size():
		v[i] = v[i] * 2.0 * (1.0 + 0.7 * f.get_noise_3dv(v[i].snapped(Vector3.ONE * 0.001)))
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_TANGENT] = null
	var st := SurfaceTool.new()
	st.create_from_arrays(a)
	st.set_smooth_group(-1)
	st.deindex()
	st.generate_normals()
	return st.commit()


# ---------------------------------------------------------------- 写真のタイル

## k の網に貼る写真: いちばん細かい段まで。届くまでは粗いもの
func _texture(k: Vector3i) -> void:
	if body.tiles.is_empty():
		return
	var c: Chunk = _nodes[k]
	var z: int = mini(k.x, body.tiles[-1][2])
	var first := true
	while z >= 2:
		var up := k.x - z
		var q := Vector3i(z, k.y >> up, k.z >> up)
		var e: Array = _tex.get(q, [])
		if e.is_empty():
			if first:
				_ask(q)
				e = _tex.get(q, [])
		if not e.is_empty():
			e[1] = _frame
			if e[0] != null:
				if c.tex != q:
					c.tex = q
					var s := 1.0 / (1 << up)
					c.mat.set_shader_parameter("tile", e[0])
					c.mat.set_shader_parameter("tile_box", Vector4((k.y & ((1 << up) - 1)) * s, (k.z & ((1 << up) - 1)) * s, s, s))
					c.mat.set_shader_parameter("tile_on", _layer(z)[3])
				return
			first = first and e[2]      # 取れなかったものは、1 つ粗い段を頼む
		z -= 1


func _layer(z: int) -> Array:
	for l: Array in body.tiles:
		if z <= l[2]:
			return l
	return body.tiles[-1]


func _ask(q: Vector3i) -> void:
	if fetcher.offline or fetcher.busy() > 40:
		return
	var l := _layer(q.x)
	_tex[q] = [null, _frame, false]
	var b := body
	fetcher.fetch([TREK % [l[0], q.x, q.z, q.y, l[1]]], ["sol/%s/%d/%d/%d.%s" % [b.id, q.x, q.y, q.z, l[1]]], func(data: PackedByteArray, _i: int):
		if b != body or not _tex.has(q):
			return
		if data.is_empty():
			_tex[q][2] = true
			return
		fetcher.jobs.run(_decode.bind(data), func(im: Image):
			if b != body or not _tex.has(q):
				return
			if im == null:
				_tex[q][2] = true
				return
			_tex[q][0] = ImageTexture.create_from_image(im)), 25.0, func(): return b == body, func(): _tex.erase(q))


static func _decode(data: PackedByteArray) -> Image:
	var im := Image.new()
	if (im.load_jpg_from_buffer(data) if data.size() > 2 and data[0] == 0xFF else im.load_png_from_buffer(data)) != OK:
		return null
	im.convert(Image.FORMAT_RGBA8)
	# 写真の無い所 (真っ黒か透明) ばかりのタイルは使わない
	var tiny := im.duplicate() as Image
	tiny.resize(8, 8, Image.INTERPOLATE_BILINEAR)
	var none := 0
	for i in 64:
		var c := tiny.get_pixel(i % 8, i / 8)
		if c.a < 0.5 or c.r + c.g + c.b < 0.03:
			none += 1
	if none > 6:
		return null
	im.convert(Image.FORMAT_RGB8)
	im.generate_mipmaps()
	return im


func _clean() -> void:
	for k in _nodes.keys():
		if _frame - _nodes[k].used > 60:
			_nodes[k].node.queue_free()
			_nodes.erase(k)
	var most := 90 if OS.has_feature("mobile") or OS.has_feature("web") else 180
	if _tex.size() > most:
		for k in _tex.keys():
			if _frame - _tex[k][1] > 40:
				_tex.erase(k)
