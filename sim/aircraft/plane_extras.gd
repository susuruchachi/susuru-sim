class_name PlaneExtras
extends Node3D
## 飛行機の見た目に足すもの (前のフライトシムと同じ数字): ロケットとアフターバーナーの炎、
## 「飛行画面でも仮の形を出す」にした部品 (翼の板・エンジンの筒・脚)。

const ROCKET := {"len": 9.8, "core": Color("fff6e0"), "halo": Color("ffa33c"), "a": 1.0, "beads": 0.35, "light": Color(1.0, 0.72, 0.42), "glow": 14.0}
const BURNER := {"len": 6.6, "core": Color("fff0d0"), "halo": Color("ff7a2a"), "a": 0.6, "beads": 0.5, "light": Color(1.0, 0.56, 0.28), "glow": 7.0}

var _flames: Array = []     # [Motor, 炎の節, 見た目の決まり]
var _light: FlameLight      # 炎が機体や地面を照らす光
var _legs: Array[Node3D] = []
var _t := 0.0
static var _tube: ArrayMesh


## 何か足すものがあるか
static func wanted(s: AircraftSpec) -> bool:
	return not s.proxies.is_empty() or (s.engines + s.lifts).any(func(e): return e.kind == AircraftSpec.Power.ROCKET or e.ab > 0.0 or e.kind < 0 and s.power_kind == AircraftSpec.Power.ROCKET)


## ノズルの半径 [m]。0 = 推力から (実在のエンジンの平均)
static func nozzle(width: float, thrust: float, size: float) -> float:
	return width * 0.5 if width > 0.0 else clampf(0.0008 * sqrt(maxf(thrust, 1.0)), 0.002 * size, 0.012 * size)


func setup(s: AircraftSpec) -> void:
	var size := maxf(maxf(s.length, s.span), 2.0)
	var glows := []
	for e: AircraftSpec.Motor in s.engines + s.lifts:
		var kind := e.kind if e.kind >= 0 else int(s.power_kind)
		var look: Dictionary = ROCKET if kind == AircraftSpec.Power.ROCKET else (BURNER if e.ab > 0.0 else {})
		if look.is_empty():
			continue
		var r := nozzle(e.plume_w, e.thrust, size) * (e.plume_scale if e.plume_w <= 0.0 else 1.0)
		var mi := flame(look, e.pos, e.dir, e.tint)
		mi.set_meta("r", r)
		mi.visible = false
		add_child(mi)
		_flames.append([e, mi, look])
		glows.append({"pos": e.pos, "dir": -e.dir.normalized(), "len": r * float(look.len) * e.plume_len, "r": r, "glow": look.glow, "color": look.light if e.tint.a <= 0.0 else Color(e.tint, 1.0)})
	if not glows.is_empty():
		_light = FlameLight.new()
		add_child(_light)
		_light.setup(glows, GraphicsQuality.value("lights"))
	for p: Dictionary in s.proxies:
		var n := MeshInstance3D.new()
		n.mesh = p.mesh
		var m := StandardMaterial3D.new()
		m.albedo_color = p.color
		m.metallic = 0.3
		m.roughness = 0.5
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		n.material_override = m
		add_child(n)
		if p.leg:
			_legs.append(n)


func update(dt: float, a: Airplane) -> void:
	_t = fmod(_t + dt, 10.0)
	var flick := 1.0 + 0.14 * sin(_t * 17.0 * TAU)
	var power := PackedFloat32Array()
	# 空気が薄くなると、噴流は横にも後ろにも広がり、薄くなる
	var wide := 1.0 + 1.6 * smoothstep(8000.0, 60000.0, a.alt()) if a is Rocket else 1.0
	for f: Array in _flames:
		var e: AircraftSpec.Motor = f[0]
		var out := sqrt(a.lift.spool) if a.lift and e in a.spec.lifts else a.spool
		var k := out if a.group_on[e.group] and not a.wrecked and not a.reverse else 0.0
		if f[2] == BURNER:
			k = clampf((k - 0.9) * 10.0, 0.0, 1.0)
		power.append(k * flick)
		var mi: MeshInstance3D = f[1]
		mi.visible = k > 0.01
		if mi.visible:
			var r: float = mi.get_meta("r")
			burn(mi, f[2], r, e.plume_len, k, e.tint, flick, wide)
	if _light:
		_light.update(power)
	for l in _legs:
		l.visible = a.gear_pos > 0.5


## 炎 1 本の節。dir = 推力の向き (炎は逆へ伸びる)。burn で燃やす
static func flame(look: Dictionary, pos: Vector3, dir: Vector3, tint: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = tube_mesh()
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/aircraft/flame.gdshader")
	m.set_shader_parameter("core", look.core if tint.a <= 0.0 else look.core.lerp(Color(tint, 1.0), 0.45))
	m.set_shader_parameter("halo", look.halo if tint.a <= 0.0 else Color(tint, 1.0))
	m.set_shader_parameter("beads", look.beads)
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var back := -dir.normalized()
	mi.transform = Transform3D(Basis.looking_at(back, Vector3.UP if absf(back.y) < 0.95 else Vector3.RIGHT), pos)
	return mi


## r: ノズルの半径、length: 長さの倍率、k: 出力 0〜1、flick: ゆらぎ、wide: 空気が薄いときの広がり
static func burn(mi: MeshInstance3D, look: Dictionary, r: float, length: float, k: float, tint: Color, flick: float, wide := 1.0) -> void:
	var slim := maxf(float(look.len) * length * k * flick * sqrt(wide), 0.05)
	mi.basis = mi.basis.orthonormalized() * Basis.from_scale(Vector3(r * wide, r * wide, r * slim))
	mi.material_override.set_shader_parameter("power", k * float(look.a) * (tint.a if tint.a > 0.0 else 1.0) / sqrt(wide))
	mi.material_override.set_shader_parameter("slim", slim)


## 炎を包む筒: 半径 1.3 (flame.gdshader と同じ)、根元 z = 0 から -Z へ長さ 1、両端をふさぐ
static func tube_mesh() -> ArrayMesh:
	if _tube == null:
		var c := CylinderMesh.new()
		c.top_radius = 1.32
		c.bottom_radius = 1.32
		c.height = 1.0
		c.radial_segments = 16
		c.rings = 0
		var st := SurfaceTool.new()
		st.append_from(c, 0, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0.0, 0.0, -0.5)))
		_tube = st.commit()
	return _tube


# ---------------------------------------------------------------- 仮の形 (PlaneConfig から)

const TINT := {"wing": Color("b8c4d0"), "control_surface": Color("8fa3b5"), "engine": Color("6d7680"), "landing_gear": Color("c9ced4"), "float": Color("c4c9ce")}


static func tube(st: SurfaceTool, a: Vector3, b: Vector3, r: float) -> void:
	var d := (b - a).normalized()
	var x := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
	var y := d.cross(x)
	for i in 12:
		var p := (x * cos(TAU * i / 12.0) + y * sin(TAU * i / 12.0)) * r
		var q := (x * cos(TAU * (i + 1) / 12.0) + y * sin(TAU * (i + 1) / 12.0)) * r
		for v in [a + p, b + p, b + q, a + p, b + q, a + q, a, a + q, a + p, b, b + p, b + q]:
			st.add_vertex(v)


## 厚みのある板
static func slab(st: SurfaceTool, q: Array, th: float) -> void:
	var n: Vector3 = (q[1] - q[0]).cross(q[3] - q[0]).normalized() * th * 0.5
	var u := q.map(func(v): return v + n)
	var l := q.map(func(v): return v - n)
	for f in [u, l, [u[0], u[1], l[1], l[0]], [u[1], u[2], l[2], l[1]], [u[2], u[3], l[3], l[2]], [u[3], u[0], l[0], l[3]]]:
		for i in [0, 1, 2, 0, 2, 3]:
			st.add_vertex(f[i])


## 「仮の形を出す」部品の形 (重心を原点にした機体の座標)
static func proxies(c: Dictionary, mb: Basis, fix: Basis, cg: Vector3, size: float) -> Array:
	var out := []
	for p: Dictionary in c.get("parts", []):
		var pr := PlaneConfig.props(p)
		if pr.get("proxyInFlight", false) != true:
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var at := mb * PlaneConfig.v3(p.get("position")) - cg
		match String(p.get("type")):
			"wing":
				var w := PlaneConfig._corners(p, mb)
				for k: String in w:
					w[k] -= cg
				var th: float = 0.08 * (w.rootTrailing - w.rootLeading).length()
				if w.has("kinkLeading") and w.has("kinkTrailing"):
					slab(st, [w.rootLeading, w.kinkLeading, w.kinkTrailing, w.rootTrailing], th)
					slab(st, [w.kinkLeading, w.tipLeading, w.tipTrailing, w.kinkTrailing], th)
				else:
					slab(st, [w.rootLeading, w.tipLeading, w.tipTrailing, w.rootTrailing], th)
			"control_surface":
				var q := PlaneConfig.control_quad(c, p, mb)
				if q.is_empty():
					continue
				slab(st, q.map(func(v): return v - cg), 0.1 * (q[3] - q[0]).length())
			"engine":
				var d: Vector3 = fix * PlaneConfig.part_rotation(p) * ({"y": Vector3.UP, "x": Vector3.RIGHT}.get(pr.get("spinAxis", "z"), Vector3.FORWARD) as Vector3)
				var r := nozzle(PlaneConfig.num(pr.get("plumeWidth")), PlaneConfig.num(pr.get("thrustKgf")) * PlaneConfig.KGF, size)
				tube(st, at, at + d * r * 5.0, r)
			"landing_gear":
				var tip: Vector3 = Transform3D(mb, Vector3.ZERO) * PlaneConfig.part_xf(p) * PlaneConfig.gear_tip(pr) - cg
				var r := maxf(0.008 * size, 0.05)
				tube(st, at, tip, r * 0.5)
				tube(st, tip + Vector3(-r * 0.6, r, 0), tip + Vector3(r * 0.6, r, 0), r * 1.6)
			"float":
				var f := FloatFit.from_props(pr, at)
				PlaneFloats.draw(st, f, TINT.float, TINT.float)
				if not f.hull:
					# 支柱: 胴体か翼まで
					for k in [-0.3, 0.3]:
						var o := at + Vector3(0.0, 0.8 * f.depth, k * (f.bow + f.aft) * 0.5)
						tube(st, o, Vector3(at.x if f.small else at.x * 0.25, maxf(o.y + 0.3, 0.0 if not f.small else f.pos.y + 0.09 * size), o.z), maxf(0.003 * size, 0.03))
			_:
				continue
		st.generate_normals()
		out.append({"mesh": st.commit(), "color": TINT[p.type], "leg": p.type == "landing_gear"})
	return out
