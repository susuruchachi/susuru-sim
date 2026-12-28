class_name GravityFx
extends Node3D
## 重力場機関の見た目: 三段圧縮 (鋭い炎と 3 つの輪)、重力波共振 (鋭い炎と 3 本の螺旋)、密度境界面の引き波。

const GLOW := 28.0               # 炎の表面の明るさ (日差しは真昼で 3 くらい)
const LEN := {"gravity3": 14.0, "gwave": 32.0}   # 口の直径の何倍か
const FR_MAX := 0.34             # 波長の頭打ち (フルード数)。これより速くても、海を行く速い船と同じ波の並びのまま
const REACH := 6.0               # 引き波の長さ (船体の何倍か)。gravity_wake.gdshader と同じ
const PATH_N := 24
const FULL := REACH + 0.2        # 航跡の残っている長さ (船尾から、船体の何倍か) のいちばん長いとき
const SOFT := 1.2                # 残っている長さの端を、これだけかけて薄くする
const CALM := 9.0                # 止まってから、航跡が薄れながら後ろの端から船尾まで消えるまで [秒]
const HULL_CALM := 1.5           # 止まったとき、船体のまわりの波が消えるまで [秒]
const WAVE := preload("res://assets/space/field_wake.res")
const FLAME := preload("res://sim/space/gravity_flame.gdshader")

static var _mesh := {}

var _jets: Array = []
var _back: Array = []            # 逆噴射の口の炎
var _light: FlameLight           # 炎が船体や地面を照らす光
var _wake: MeshInstance3D
var _wmat: ShaderMaterial
var _t := 0.0
var _beam := 0.1
var _run := 0.0
## 船尾が通った点 (新しい順、今の船からの差): [位置, 面の右向き, 強さ, フルード数]
var _path: Array = []
var _left := 0.0                 # 航跡の残っている長さ (船体の何倍か)
var _bow_k := 0.0                # 船体のまわりの波の強さ (止まっても、ぷつりと切れないように追いかける)
var _way := 1.0                  # 1 = 前へ進んだ航跡、-1 = 後ろへ進んだ航跡 (船首の先へ伸びる)


func setup(r: GravityShip) -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var glows := []
	for n: Dictionary in r.now().nozzles + r.now().retros:
		var type := String(n.get("type", r.gd.type))
		if not LEN.has(type):
			continue      # ふつうのロケットの炎は PlaneExtras が描く
		var tw := int(n.get("twist", 0))
		var j := flame(type, tw if tw != 0 else int(r.gd.twist) * (-1 if n.pos.x < -0.01 else 1))
		add_child(j)
		j.transform = Transform3D(_aim(-(n.dir as Vector3)) * Basis.from_scale(Vector3.ONE * float(n.r) * 2.0), (n.pos as Vector3) - Vector3(0.0, r._cy, r._cg))
		(_jets if n in r.now().nozzles else _back).append(j)
	for j: Node3D in _jets + _back:
		var d := j.transform.basis.x.length()
		# 炎は後ろほど急に細くなるので、光は根元の近くに集まっている
		glows.append({"pos": j.position, "dir": j.transform.basis.z.normalized(), "len": LEN.gravity3 * d * 0.4, "r": d * 0.8, "glow": GLOW, "color": tint_of(1.0, String(j.get_meta("type")))[1]})
	if not glows.is_empty():
		_light = FlameLight.new()
		add_child(_light)
		_light.setup(glows, GraphicsQuality.value("lights"))
	var L := r.active_length()
	_wmat = ShaderMaterial.new()
	_wmat.shader = preload("res://sim/space/gravity_wake.gdshader")
	_wmat.render_priority = -1
	_wmat.set_shader_parameter("u_wave", WAVE)
	if r.ocean:
		_wmat.set_shader_parameter("foam_tex", r.ocean.foam_texture())
		_wmat.set_shader_parameter("detail_normal", r.ocean.detail_texture())
	_beam = clampf(r.rs.hull.size.x * 0.62 / L, 0.03, 0.4)     # 翼の分を引いた、おおよその船体の幅
	_wmat.set_shader_parameter("u_len", L)
	_wmat.set_shader_parameter("u_beam", _beam)
	_wake = MeshInstance3D.new()
	_wake.mesh = _sheet()
	_wake.material_override = _wmat
	_wake.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wake.top_level = true
	_wake.custom_aabb = AABB(Vector3.ONE * -L * (REACH + 1.0), Vector3.ONE * 2.0 * L * (REACH + 1.0))
	add_child(_wake)


## 噴射が海面に当たって、水を押しのける。並んだ口は 1 本にまとめる
func _blow(r: GravityShip) -> void:
	if r.ocean == null or not r.lit or r.wrecked or r.high or not (r.over_water or r.dive):
		return
	var l: Array = _back if r.retro else _jets
	if l.is_empty() or r.jet < 200.0:
		return
	var c := Vector3.ZERO
	var d := Vector3.ZERO
	var a := 0.0
	for j: Node3D in l:
		var q := pow(j.transform.basis.x.length() * 0.5, 2.0)
		c += j.position * q
		d += j.transform.basis.z.normalized() * q
		a += q
	if d.length() < 0.1 * a:
		return
	var xf := r.global_transform
	r.ocean.blast.push("%d/g" % get_instance_id(), xf * (c / a), (xf.basis * d).normalized(), r.jet, sqrt(a), r.linear_velocity,
		func(p: Vector3): return r._surface(p)[1] == 1)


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
	# 輪の間隔は後ろほど広く、出力が高いほど広がる
	var tint := tint_of(k, type)
	var a: Color = tint[0]
	var b: Color = tint[1]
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


## 炎の色 [芯, まわり]。三段圧縮は、出力が低いと黄色、高いと青白
static func tint_of(k: float, type: String) -> Array:
	if type == "gwave":
		return [Color.WHITE, Color(0.72, 0.85, 1.0)]
	var q := clampf((k - 0.15) / 0.7, 0.0, 1.0)
	return [Color("ffd860").lerp(Color("d8ecff"), q), Color("ffb030").lerp(Color("8fbcff"), q)]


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


## 引き波を描く格子。UV2 = (横 -1〜1, 船首から後ろへの道のり [船体の長さ])。船に近いほど細かい
static func _sheet() -> ArrayMesh:
	if _mesh.has("sheet"):
		return _mesh["sheet"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ni := 150
	var nj := 56
	for i in ni + 1:
		var t := float(i) / ni
		var s := -0.08 + (REACH + 0.07) * (0.55 * t + 0.45 * t * t)
		for j in nj + 1:
			var u := 2.0 * j / nj - 1.0
			st.set_normal(Vector3.UP)
			st.set_uv2(Vector2(u, s))
			st.add_vertex(Vector3(u, 0.0, s))
	for i in ni:
		for j in nj:
			var a := i * (nj + 1) + j
			for q in [a, a + 1, a + nj + 1, a + 1, a + nj + 2, a + nj + 1]:
				st.add_index(q)
	_mesh["sheet"] = st.commit()
	return _mesh["sheet"]


func update(dt: float, r: GravityShip) -> void:
	_t = fmod(_t + dt, 1000.0)
	var k := r.out_k if r.lit and not r.wrecked else 0.0
	for j in _jets:
		play(j, k * float(not r.retro), _t)
	for j in _back:
		play(j, k * float(r.retro), _t)
	if _light:
		var power := PackedFloat32Array()
		power.resize(_jets.size() + _back.size())
		for i in power.size():
			var on := r.retro == (i >= _jets.size())
			power[i] = (0.35 + 0.65 * k) * smoothstep(0.0, 0.05, k) * (1.0 + 0.06 * sin(_t * 23.0 + i)) if on and k > 0.01 else 0.0
		_light.update(power)
		_light.tint(tint_of(k, String((_jets + _back)[0].get_meta("type")))[1])
	_blow(r)
	var L := r.active_length()
	var u := r.ship_v if r.inner else -r.global_basis.z.dot(r.rel_velocity())
	# 前後の向きを変えたときは、今の航跡が消えてから、反対側に新しく引く
	if _path.is_empty() and u * _way < 0.0:
		_way = -_way
	u *= _way
	var fr := maxf(u, 0.0) / sqrt(9.81 * L)
	var k_now := smoothstep(0.08, 0.3, fr) * float(r.lit and not r.wrecked)
	_trail(dt, r, u, L, k_now, minf(fr, FR_MAX))
	_wake.visible = not _path.is_empty() and not (r.splashed or r.on_water or r.dive)


## 船尾の通った道を残し、面の形をシェーダーへ渡す。u = 航跡を引く向きの速さ (戻っているときはマイナス)。
## 後ろへ進んでいるときは、船首と船尾を入れ替えて考える
func _trail(dt: float, r: GravityShip, u: float, L: float, k: float, fr: float) -> void:
	var xf := r.get_global_transform_interpolated()
	var b := r.field_basis
	var v := -xf.basis.z * u * _way if r.inner else r.rel_velocity()
	# 上昇・下降は境界面ごと動くので、引いた航跡も一緒に上下する。横滑りも、面が折れない角度までにする
	var fwd := -xf.basis.z
	var sx := (b.x - fwd * b.x.dot(fwd)).normalized()
	var vf := v.dot(fwd)
	v = fwd * vf + sx * clampf(v.dot(sx), -0.3 * absf(vf), 0.3 * absf(vf))
	var go := v * dt
	var up := xf.basis.y * r.boundary()
	var aft := xf.basis.z * _way
	var side := b.x * _way
	var stern := up + aft * L * 0.5
	var bow := up - aft * L * 0.5
	# 止まったら、残っている航跡を全体に薄くする (また走り出しても、薄れた所は戻らない)
	var calm := (1.0 - k) * dt / CALM
	for p in _path:
		p[0] -= go
		p[2] = maxf(p[2] - calm, 0.0)
	_bow_k = maxf(k, _bow_k - dt / HULL_CALM) if u > -1.0 else k
	# 進んだぶん長くなり、遅いとき・止まったときは後ろの端から消えていく。戻るときは早めに消す
	_left = clampf(_left + minf(u * dt / L, FULL) - FULL / CALM * (1.0 - k) * (2.5 if u < -1.0 else 1.0) * dt, 0.0, FULL)
	if u < 0.0:
		# 自分の航跡の上へ戻る: 船尾が通り過ぎた点を外す (残すと、面が折り畳まれる)
		while not _path.is_empty() and ((_path[0][0] as Vector3) - stern).dot(aft) < 0.05 * L:
			_path.pop_front()
	var gap := L * (REACH - 1.0) / (PATH_N - 1)
	if k > 0.01 or not _path.is_empty() and u > 0.0:
		if _path.is_empty() or (stern - (_path[0][0] as Vector3)).length() > gap * 0.7:
			# 1 枚の間に何点分も進んだときは、間をまっすぐ埋める
			var from: Vector3 = _path[0][0] if not _path.is_empty() else stern
			var n := clampi(floori((stern - from).length() / gap), 1, PATH_N)
			if n == PATH_N:
				_path.clear()
				from = stern - v.normalized() * gap * n
			for i in n:
				_path.push_front([from.lerp(stern, (i + 1.0) / n), side, k, fr])
			if _path.size() > PATH_N * 2:
				_path.resize(PATH_N * 2)
	# 船尾から道のりで等しい間隔に取り直す
	var pts := PackedVector4Array()
	var sds := PackedVector4Array()
	var at := stern
	var last := [stern, side, _bow_k, fr]
	pts.append(Vector4(at.x, at.y, at.z, _bow_k))
	sds.append(Vector4(side.x, side.y, side.z, fr))
	var done := 0.0
	var alive := _bow_k
	for p in _path:
		var seg := ((p[0] as Vector3) - (last[0] as Vector3)).length()
		while pts.size() < PATH_N and seg > 0.001 and done + seg >= gap * pts.size():
			var t := clampf((gap * pts.size() - done) / seg, 0.0, 1.0)
			var q: Vector3 = (last[0] as Vector3).lerp(p[0], t)
			var sd: Vector3 = (last[1] as Vector3).lerp(p[1], t)
			var kk := lerpf(last[2], p[2], t)
			alive = maxf(alive, kk)
			pts.append(Vector4(q.x, q.y, q.z, kk))
			sds.append(Vector4(sd.x, sd.y, sd.z, lerpf(last[3], p[3], t)))
		done += seg
		last = p
	# 道がまだ短いときは、まっすぐ後ろへ延ばして薄く消す
	var back := aft if pts.size() < 2 else Vector3(pts[-1].x - pts[-2].x, pts[-1].y - pts[-2].y, pts[-1].z - pts[-2].z).normalized()
	while pts.size() < PATH_N:
		var e := pts[-1]
		pts.append(Vector4(e.x + back.x * gap, e.y + back.y * gap, e.z + back.z * gap, 0.0))
		sds.append(sds[-1])
	for i in PATH_N:
		pts[i].w *= 1.0 - smoothstep(_left - SOFT, _left, gap * i / L)
	if alive < 0.01 or _left <= 0.0 and k < 0.01:
		_path.clear()
		_left = 0.0
		return
	_run = fposmod(_run + clampf(u / L, -1.5, 1.5) * dt, 1000.0)     # 速すぎると模様が見えないので頭打ち
	_wake.global_transform = Transform3D(Basis.IDENTITY, xf.origin)
	_wmat.set_shader_parameter("u_path", pts)
	_wmat.set_shader_parameter("u_side", sds)
	_wmat.set_shader_parameter("u_bow", bow)
	_wmat.set_shader_parameter("u_height", 0.032 * L * clampf(_beam / 0.12, 0.5, 1.8))
	_wmat.set_shader_parameter("u_run", _run)
	_wmat.set_shader_parameter("u_smear", smoothstep(0.03, 0.2, minf(absf(u) / L, 1.5) * dt))
