class_name Iceberg
extends MeshInstance3D
## 氷山 1 つ。形は「中心から見た向き → 表面までの距離」の表 (Shape) で持ち、見た目の網と船との当たりの両方に使う。
## 高さの 7〜9 割は水面の下にあり、水の下の方が横にも張り出す。

const ROWS := 33      # 仰角 -90°〜90° を 5.625° ごと
const COLS := 48
const STEP := 5.625
const KINDS := {"tabular": "卓状氷山", "dome": "丸い氷山", "pinnacle": "とがった氷山", "wedge": "くさび形の氷山"}

class Shape:
	var kind := ""
	var r := PackedFloat32Array()     # ROWS × COLS
	var volume := 1.0                 # 大きさ (1, 1, 1) での体積
	var mesh: ArrayMesh
	var rough: ArrayMesh              # 小さい氷山用の、目の粗い網

static var shapes: Array[Shape] = []

## レーダーに映る大きさ [m]
var radar_radius := 10.0
var kind := ""
var shape: Shape
var pos := Vector2.ZERO
var vel := Vector2.ZERO
var length := 30.0
var height := 10.0
var draft := 30.0
var mass := 1.0
var small := false       # 船で押しのけられる大きさ
var hit_t := 0.0
var key := Vector3i.ZERO
var _phase := 0.0


## 形を一度だけ作る
static func build_shapes() -> void:
	if not shapes.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	for k in ["tabular", "tabular", "tabular", "dome", "dome", "pinnacle", "pinnacle", "pinnacle", "wedge", "wedge"]:
		rng.seed = 100 + shapes.size()
		shapes.append(_make_shape(k, rng))


static func _make_shape(k: String, rng: RandomNumberGenerator) -> Shape:
	var s := Shape.new()
	s.kind = k
	s.r.resize(ROWS * COLS)
	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = 1.0
	noise.fractal_octaves = 3
	# 峰: とがった氷山は 2〜3 本
	var peaks: Array = []
	for i in rng.randi_range(2, 3):
		peaks.append([rng.randf() * TAU, rng.randf_range(0.15, 0.5), rng.randf_range(0.6, 1.0)])
	for row in ROWS:
		var e := deg_to_rad(-90.0 + STEP * row)
		for col in COLS:
			var th := TAU * col / COLS
			var d := Vector3(cos(e) * cos(th), sin(e), cos(e) * sin(th))
			var p := 9.0 if k == "tabular" else (2.4 if k == "dome" else 2.0)
			if e < 0.0:
				p = 3.0 if k != "tabular" else 5.0
			var c := absf(cos(e))
			var y := absf(sin(e))
			var top := 1.0
			if e > 0.0 and k == "pinnacle":
				top = 0.35
				for q in peaks:
					var v: Vector2 = Vector2(d.x, d.z) - Vector2(cos(q[0]), sin(q[0])) * float(q[1])
					top = maxf(top, q[2] * exp(-v.length_squared() * 7.0) + 0.3)
			elif e > 0.0 and k == "wedge":
				top = clampf(0.55 + 0.5 * d.x + 0.12 * d.z, 0.18, 1.0)
			var n3 := noise.get_noise_3dv(d * 8.0)
			var r := pow(pow(c, p) + pow(y / top, p), -1.0 / p)
			var n := noise.get_noise_3dv(d * 1.1)
			var n2 := noise.get_noise_3dv(d * 3.3 + Vector3.ONE * 5.0)
			r *= 1.0 + n * 0.45 * (c if k == "tabular" else 1.0) + n2 * (0.08 if k == "tabular" else 0.22) + n3 * (0.03 if k == "tabular" else 0.10)
			if e < 0.0:
				r *= 1.0 + 0.12 * c
			s.r[row * COLS + col] = maxf(r, 0.15)
	# 極では向きによらず 1 つの値
	for row in [0, ROWS - 1]:
		var m := 0.0
		for col in COLS:
			m += s.r[row * COLS + col] / COLS
		for col in COLS:
			s.r[row * COLS + col] = m
	s.mesh = _make_mesh(s, 1)
	s.rough = _make_mesh(s, 3)
	return s


## 表から網を作る。step = 何行・何列おきに点を取るか
static func _make_mesh(s: Shape, step: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var vol := 0.0
	var rows := range(0, ROWS, step)
	if rows[-1] != ROWS - 1:
		rows.append(ROWS - 1)
	for i in rows.size() - 1:
		var row: int = rows[i]
		var up: int = rows[i + 1]
		for col in range(0, COLS, step):
			var a := _pt(s, row, col)
			var b := _pt(s, row, col + step)
			var c := _pt(s, up, col + step)
			var d := _pt(s, up, col)
			vol += (a.dot(b.cross(c)) + a.dot(c.cross(d))) / 6.0
			for v in [a, b, c, a, c, d]:
				st.add_vertex(v)
	s.volume = absf(vol)
	st.index()
	st.generate_normals()
	return st.commit()


static func _pt(s: Shape, row: int, col: int) -> Vector3:
	var e := deg_to_rad(-90.0 + STEP * row)
	var th := TAU * col / COLS
	return Vector3(cos(e) * cos(th), sin(e), cos(e) * sin(th)) * s.r[row * COLS + col % COLS]


func setup(i: int, l: float, h: float, d: float, at: Vector2, heading: float, wide: float) -> void:
	shape = shapes[i]
	kind = shape.kind
	mesh = shape.mesh if l > 40.0 else shape.rough
	length = l
	height = h
	draft = d
	pos = at
	small = l < 25.0
	scale = Vector3(0.5 * l, h, 0.5 * l * wide)
	# 水面の下は深いので、描く網も下半分だけ縦に伸ばせるよう、当たりと同じ「上は高さ・下は喫水」で測る
	rotation.y = heading
	mass = 900.0 * shape.volume * 0.5 * (h + d) * 0.25 * l * l * wide
	radar_radius = 0.5 * l
	_phase = heading * 7.0
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/ice/iceberg.gdshader")
	m.set_shader_parameter("ice_noise", noise_tex())
	m.set_shader_parameter("u_size", Vector3(0.5 * l, h, 0.5 * l * wide))
	m.set_shader_parameter("u_below", d / h)
	m.set_shader_parameter("u_seed", fposmod(at.x * 0.37 + at.y * 0.11, 10.0))
	material_override = m
	custom_aabb = AABB(Vector3(-1.8, -1.8 * d / h, -1.8), Vector3(3.6, 1.8 * d / h + 1.8, 3.6))
	place(0.0)


static var _noise: NoiseTexture2D
static func noise_tex() -> Texture2D:
	if _noise == null:
		_noise = NoiseTexture2D.new()
		_noise.width = 256
		_noise.height = 256
		_noise.seamless = true
		_noise.generate_mipmaps = true
		var n := FastNoiseLite.new()
		n.frequency = 0.02
		n.fractal_octaves = 4
		_noise.noise = n
	return _noise


func place(t: float) -> void:
	# 大きいほどゆっくり、わずかに上下する
	var a := clampf(6.0 / length, 0.0, 0.3) if small else 0.0
	position = Vector3(pos.x, a * sin(t * 0.9 + _phase), pos.y)


## 世界の点 p での [外向きの向き, めり込み [m]]。中になければ []
func contact(p: Vector3) -> Array:
	var q := (p - global_position).rotated(Vector3.UP, -rotation.y)
	var s := Vector3(scale.x, height if q.y > 0.0 else draft, scale.z)
	var u := q / s
	var l := u.length()
	if l > 1.9:
		return []
	if l < 1e-4:
		return [Vector3.RIGHT, 1.0]
	var r := reach(u / l)
	if l >= r:
		return []
	# 押し返す向き: 面のおよその傾き (広がりの比で直した中心からの向き)。上下より横へ
	var n := Vector3(u.x / s.x, 0.4 * u.y / s.y, u.z / s.z)
	n = n.normalized() if n.length_squared() > 1e-12 else Vector3.RIGHT
	return [n.rotated(Vector3.UP, rotation.y), (r - l) * q.length() / l * maxf(absf(n.dot(q.normalized())), 0.3)]


## 向き d (大きさ 1 に直した座標) での表面までの距離
func reach(d: Vector3) -> float:
	var y := (rad_to_deg(asin(clampf(d.y, -1.0, 1.0))) + 90.0) / STEP
	var x := fposmod(atan2(d.z, d.x) / TAU, 1.0) * COLS
	var j := clampi(int(y), 0, ROWS - 2)
	var i := int(x) % COLS
	var k := (i + 1) % COLS
	var fx := x - floorf(x)
	var t := shape.r
	return lerpf(lerpf(t[j * COLS + i], t[j * COLS + k], fx), lerpf(t[(j + 1) * COLS + i], t[(j + 1) * COLS + k], fx), y - j)
