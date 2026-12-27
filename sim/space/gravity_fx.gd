class_name GravityFx
extends Node3D
## 重力場機関の見た目: 三段圧縮 (鋭い炎と 3 つの輪)、重力波共振 (鋭い炎と 3 本の螺旋)、密度境界面の引き波。

const LEN := {"gravity3": 14.0, "gwave": 32.0}   # 口の直径の何倍か
const FR_MAX := 0.45             # 波長の頭打ち (フルード数)。これより速いと、波は船の長さの約 1.3 倍のまま
const REACH := 5.0
const FLAME := preload("res://sim/space/gravity_flame.gdshader")

static var _mesh := {}

var _jets: Array = []
var _wake: MeshInstance3D
var _wmat: ShaderMaterial
var _t := 0.0


func setup(r: GravityShip) -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	for n: Dictionary in r.now().nozzles:
		var j := flame(String(r.gd.type), int(r.gd.twist) * (-1 if n.pos.x < -0.01 else 1))
		add_child(j)
		j.transform = Transform3D(_aim(-(n.dir as Vector3)) * Basis.from_scale(Vector3.ONE * float(n.r) * 2.0), (n.pos as Vector3) - Vector3(0.0, r._cy, r._cg))
		_jets.append(j)
	var L := r.active_length()
	_wmat = ShaderMaterial.new()
	_wmat.shader = preload("res://sim/space/gravity_wake.gdshader")
	_wmat.set_shader_parameter("reach", REACH)
	_wmat.set_shader_parameter("beam", minf(r.rs.hull.size.x * 0.5 / L, 0.3))
	_wake = MeshInstance3D.new()
	_wake.mesh = _sheet()
	_wake.material_override = _wmat
	_wake.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wake.top_level = true
	_wake.scale = Vector3.ONE * L
	add_child(_wake)


## 噴く向き = +Z
static func _aim(d: Vector3) -> Basis:
	return Basis.looking_at(-d, Vector3.UP if absf(d.normalized().y) < 0.95 else Vector3.BACK)


static func _mat(fade: float, edge: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FLAME
	m.set_shader_parameter("fade", fade)
	m.set_shader_parameter("edge", edge)
	return m


## 口 1 つの炎 (口の直径 = 1、噴く向き = +Z)。play(節, 出力 0〜1, 時間) で動かす
static func flame(type: String, twist := 1) -> Node3D:
	var n := Node3D.new()
	n.set_meta("type", type)
	n.set_meta("twist", twist)
	_add(n, "cone", _cone(), _mat(0.63, 1.0))
	if type == "gwave":
		var h := Node3D.new()
		h.name = "helix"
		n.add_child(h)
		for i in 3:
			_add(h, "line%d" % i, _helix(i, twist), _mat(0.55, 0.4))
	else:
		for i in 3:
			_add(n, "ring%d" % i, _ring(), _mat(0.7, 0.4))
	return n


static func _add(to: Node3D, nm: String, m: Mesh, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = m
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	to.add_child(mi)


static func play(n: Node3D, k: float, t: float) -> void:
	n.visible = k > 0.01
	if not n.visible:
		return
	var type := String(n.get_meta("type"))
	var cone: MeshInstance3D = n.get_node("cone")
	var L: float = LEN.gravity3 * (0.45 + 0.55 * k)
	cone.scale = Vector3(1, 1, L)
	_power(cone, 1.1 * (0.35 + 0.65 * k), t)
	if type == "gwave":
		var h: Node3D = n.get_node("helix")
		h.scale.z = 0.4 + 0.6 * k
		h.rotation.z = fmod(-int(n.get_meta("twist")) * t * (1.5 + 3.0 * k), TAU)
		for c in h.get_children():
			_power(c, 1.5 * (0.3 + 0.7 * k), t)
		return
	# 出力が低いと黄色、高いと青白。輪の間隔は後ろほど広く、出力が高いほど広がる
	var q := clampf((k - 0.15) / 0.7, 0.0, 1.0)
	var a := Color("ffd860").lerp(Color("d8ecff"), q)
	var b := Color("ffb030").lerp(Color("8fbcff"), q)
	var s := L * (0.07 + 0.09 * k)
	var z := L * 0.35
	for i in 3:
		var r: MeshInstance3D = n.get_node("ring%d" % i)
		z += s * [0.5, 1.6, 2.4][i]
		r.position.z = z
		r.scale = Vector3.ONE * (0.95 - i * 0.12)
		_power(r, (1.5 - i * 0.35) * (0.3 + 0.7 * k), t)
		_tint(r, a, b)
	_tint(cone, a, b)


static func _power(m: MeshInstance3D, power: float, t: float) -> void:
	m.material_override.set_shader_parameter("power", power)
	m.material_override.set_shader_parameter("t", t)


static func _tint(m: MeshInstance3D, a: Color, b: Color) -> void:
	m.material_override.set_shader_parameter("a_col", a)
	m.material_override.set_shader_parameter("b_col", b)
	m.material_override.set_shader_parameter("c_col", b)


# ---------------------------------------------------------------- 形

## 断面の並び f(i, j) → [位置, 法線, uv] を網にする
static func _grid(key: String, ni: int, nj: int, f: Callable) -> ArrayMesh:
	if _mesh.has(key):
		return _mesh[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in ni + 1:
		for j in nj + 1:
			var v: Array = f.call(float(i) / ni, float(j) / nj)
			st.set_normal(v[1])
			st.set_uv(v[2])
			st.add_vertex(v[0])
	for i in ni:
		for j in nj:
			var a := i * (nj + 1) + j
			for q in [a, a + 1, a + nj + 1, a + 1, a + nj + 2, a + nj + 1]:
				st.add_index(q)
	_mesh[key] = st.commit()
	return _mesh[key]


## 後ろほど細く、円錐より鋭く尖る
static func _cone() -> ArrayMesh:
	return _grid("cone", 32, 32, func(u: float, v: float):
		var c := Vector3(cos(v * TAU), sin(v * TAU), 0.0)
		return [c * maxf(0.5 * pow(1.0 - u, 2.2), 0.0005) + Vector3(0, 0, u), c, Vector2(v, u)])


static func _ring() -> ArrayMesh:
	return _grid("ring", 40, 8, func(u: float, v: float):
		var c := Vector3(cos(u * TAU), sin(u * TAU), 0.0)
		var n := c * cos(v * TAU) + Vector3(0, 0, sin(v * TAU))
		return [c * 0.5 + n * 0.045, n, Vector2(u, 0.15)])


static func _helix(i: int, twist: int) -> ArrayMesh:
	return _grid("helix%d_%d" % [i, twist], 320, 6, func(u: float, v: float):
		var a := i * TAU / 3.0 + u * 10.0 * twist * TAU
		var r := 0.47 * (1.0 - 0.55 * u)
		var c := Vector3(cos(a), sin(a), 0.0)
		var t := (Vector3(-sin(a), cos(a), 0.0) * r * 10.0 * twist * TAU + Vector3(0, 0, LEN.gwave)).normalized()
		var n := c * cos(v * TAU) + t.cross(c) * sin(v * TAU)
		return [c * r + Vector3(0, 0, u * LEN.gwave) + n * 0.04, n, Vector2(v, u)])


## 引き波を描く面 (船体の長さ = 1、船首の下が原点、+Z が後ろ)
static func _sheet() -> ArrayMesh:
	if _mesh.has("sheet"):
		return _mesh["sheet"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in [Vector2(-1, 0), Vector2(1, 0), Vector2(1, 1), Vector2(-1, 0), Vector2(1, 1), Vector2(-1, 1)]:
		var q := Vector2(p.x * REACH * 0.55, -0.1 + p.y * (REACH + 0.1))
		st.set_normal(Vector3.UP)
		st.set_uv2(q)
		st.add_vertex(Vector3(q.x, 0.0, q.y))
	_mesh["sheet"] = st.commit()
	return _mesh["sheet"]


func update(dt: float, r: GravityShip) -> void:
	_t = fmod(_t + dt, 1000.0)
	var k := r.out_k if r.lit and not r.wrecked else 0.0
	for j in _jets:
		play(j, k, _t)
	var L := r.active_length()
	var u := r.ship_v if r.inner else -r.global_basis.z.dot(r.rel_velocity())
	var p := smoothstep(1.0, 12.0, u) * float(r.lit and not r.wrecked)
	_wake.visible = p > 0.01 and not (r.splashed or r.on_water)
	if _wake.visible:
		var xf := r.get_global_transform_interpolated()
		var b := r.field_basis
		_wake.global_transform = Transform3D(b * Basis.from_scale(Vector3.ONE * L), xf.origin + xf.basis.y * r.boundary() - b.z * L * 0.5)
		_wmat.set_shader_parameter("k0", L * maxf(9.81 / maxf(u * u, 1.0), 1.0 / (FR_MAX * FR_MAX * L)))
		_wmat.set_shader_parameter("bend", clampf(-0.5 * r.angular_velocity.dot(b.y) * L / maxf(u, 20.0), -0.12, 0.12))
		_wmat.set_shader_parameter("power", 0.55 * p)
