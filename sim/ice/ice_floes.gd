class_name IceFloes
extends MeshInstance3D
## 流氷 (氷盤)。遠くは海面のシェーダーが模様として描き、船のまわりだけ同じ形の立体に置き換えて、船に押されて動き、割れるようにする。
## - 模様は 1024 m のくり返しで、風に流される。1 枚ごとの有無は順位と、覆う割合から決まる (present。シェーダーの ice_cell と同じ式)
## - 立体の氷盤は全部を 1 つの網にまとめ、位置と向きだけをシェーダーへ渡す (描画の命令が 1 回で済む)
## - 船に押しのけられた・割られた所は、離れたあとも海面側で「船の通った跡」として残す

const PATTERN := preload("res://assets/ice/floes.json")
const PERIOD := 1024.0
const WRAP := 8            # 区画の番号がくり返す数 (ice_state の行)
const SLOTS := 128
const BUCKET := 64.0
const SHOWN_DIST := 700.0  # 押しのけた氷盤を立体のまま残す距離
const RHO := 900.0

class Floe:
	var key := Vector3i.ZERO    # (区画 x, 区画 z, 番号)
	var pts := PackedVector2Array()
	var pos := Vector2.ZERO
	var rot := 0.0
	var vel := Vector2.ZERO     # 氷野の流れに対する速さ
	var spin := 0.0
	var radius := 1.0           # 中心から一番遠い点
	var eq := 1.0               # 同じ面積の円の半径
	var mass := 1.0
	var y := 0.0
	var tilt := Vector2.ZERO
	var moved := false
	var slot := 0
	var side := 0.0             # 船のどちら側へ押すか (0 = まだ)
	var hit_t := 0.0
	var uv := Vector2.ZERO
	var rnd := 0.0
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var cols := PackedColorArray()

var ocean: Ocean
var terrain: Object
var floes: Array[Floe] = []
## 氷の様子: 覆う割合、厚さ [m]
var cover := 0.0
var thick := 0.0
## 氷野が風に流される速さ [m/s]
var drift := Vector2.ZERO
## 進む先を氷が覆う割合 (ならした値)、今の氷の抵抗 [N]
var ahead := 0.0
var resistance := 0.0
## 前の刻みで一番強く当たった強さ (音に使う)
var bump := 0.0

var _frac := 0.0           # 氷盤のある割合
var _gap := 1.0
var _ox := 0.0             # 模様の座標 = 世界 + この値 (64 bit)
var _oz := 0.0
var _gone := {}            # 立体に置き換えた・砕いた氷盤の key
var _state: Image
var _state_tex: ImageTexture
var _state_dirty := false
var _mesh_dirty := false
var _free: Array[int] = []
var _scan_t := 0.0
var _tick := 0
var _pose := PackedVector4Array()
var _tilt := PackedVector4Array()
var _line: HullLine
var _line_for := 0
var _near: Array[Floe] = []
var _rng := RandomNumberGenerator.new()
var _mat: ShaderMaterial

static var _centers := PackedVector2Array()
static var _polys: Array[PackedVector2Array] = []
static var _rank := PackedFloat32Array()
static var _buckets := {}
static var _rank_tex: ImageTexture


static func _load() -> void:
	if not _polys.is_empty():
		return
	var d: Dictionary = PATTERN.data
	var n: int = d["center"].size()
	var im := Image.create(n, 1, false, Image.FORMAT_R8)
	for i in n:
		var c := Vector2(d["center"][i][0], d["center"][i][1])
		_centers.append(c)
		var a: Array = d["poly"][i]
		var p := PackedVector2Array()
		for k in range(0, a.size(), 2):
			p.append(Vector2(a[k], a[k + 1]))
		_polys.append(p)
		# シェーダーと同じ 8 bit に丸めた値を使う
		var r := roundi(float(d["rank"][i]) * 255.0)
		_rank.append(r / 255.0)
		im.set_pixel(i, 0, Color8(r, 0, 0))
		var w := Vector2(fposmod(c.x, PERIOD), fposmod(c.y, PERIOD))
		var b := Vector2i(int(w.x / BUCKET), int(w.y / BUCKET))
		if not _buckets.has(b):
			_buckets[b] = PackedInt32Array()
		_buckets[b].append(i)
	_rank_tex = ImageTexture.create_from_image(im)


func _ready() -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://sim/ice/ice_floe.gdshader")
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-30000, -50, -30000), Vector3(60000, 100, 60000))
	_pose.resize(SLOTS)
	_tilt.resize(SLOTS)
	clear()


func clear() -> void:
	floes.clear()
	_near.clear()
	_gone.clear()
	_free.clear()
	for i in SLOTS:
		_free.append(SLOTS - 1 - i)
	_state = Image.create(1024, WRAP * WRAP, false, Image.FORMAT_R8)
	if _state_tex:
		_state_dirty = true
	_mesh_dirty = true
	ahead = 0.0
	resistance = 0.0


## 覆う割合 c と厚さ h を決める。小さな変化では並びを変えない
func set_ice(c: float, h: float) -> void:
	thick = h
	if absf(c - cover) < 0.015 and (c > 0.0) == (cover > 0.0):
		return
	cover = c
	if c <= 0.0:
		clear()
		ocean.set_ice({}, Vector2.ONE)
		return
	_load()
	# 氷が少ないほど、氷盤の間があく
	_gap = lerpf(3.0, 1.0, smoothstep(0.4, 0.9, c))
	var gaps: Array = PATTERN.data["gaps"]
	var area: Array = PATTERN.data["area"]
	var full: float = area[-1]
	for i in gaps.size() - 1:
		if _gap <= gaps[i + 1]:
			full = lerpf(area[i], area[i + 1], maxf(_gap - gaps[i], 0.0) / (gaps[i + 1] - gaps[i]))
			break
	_frac = minf(c / full, 1.01)
	if _state_tex == null:
		_state_tex = ImageTexture.create_from_image(_state)
	var p := {"ice_pat": preload("res://assets/ice/floes.png"), "ice_rank": _rank_tex, "ice_state": _state_tex, "ice_noise": ocean.foam_texture(),
		"u_ice": Vector4(_frac, _gap, 0.9 * smoothstep(0.3, 1.0, c), c)}
	# 氷の下では風で波が立たず、うねりも弱まる
	ocean.set_ice(p, Vector2(1.0 - 0.92 * smoothstep(0.0, 0.35, c), 1.0 - 0.75 * smoothstep(0.0, 0.7, c)))
	_mat.set_shader_parameter("ice_noise", ocean.foam_texture())


## 区画 (tx, tz) の番号 id の氷盤があるか (シェーダーの ice_cell と同じ式)
func present(tx: int, tz: int, id: int) -> bool:
	return fposmod(_rank[id] + fposmod((posmod(tx, WRAP) * 5 + posmod(tz, WRAP) * 3) * 0.618034, 1.0), 1.0) < _frac


func _mark(key: Vector3i, on: bool) -> void:
	if on:
		_gone[key] = true
	else:
		_gone.erase(key)
	_state.set_pixel(key.z, posmod(key.y, WRAP) * WRAP + posmod(key.x, WRAP), Color(1, 0, 0) if on else Color(0, 0, 0))
	_state_dirty = true


## 氷野を流し、船のまわりの氷盤を出し入れする。ship が null なら遠くの模様だけ
func update(ship: Ship, dt: float) -> void:
	if cover <= 0.0:
		return
	_ox -= drift.x * dt
	_oz -= drift.y * dt
	ocean.set_ice({"u_ice_off": Vector2(fposmod(_ox, PERIOD * WRAP), fposmod(_oz, PERIOD * WRAP))}, ocean._ice_calm)
	_scan_t -= dt
	if _scan_t <= 0.0:
		_scan_t = 0.25
		if ship:
			_scan(ship)
		elif not floes.is_empty():
			for f: Floe in floes.duplicate():
				_remove(f)
	_place(dt)
	if _mesh_dirty:
		_mesh_dirty = false
		_build_mesh()
	if _state_dirty:
		_state_dirty = false
		_state_tex.update(_state)


static func pose2(ship: Node3D) -> Transform2D:
	var f := -ship.global_transform.basis.z
	var d := Vector2(f.x, f.z).normalized()
	# 船の座標 (右, 後ろ) → 世界 (x, z)
	return Transform2D(Vector2(-d.y, d.x), -d, Vector2(ship.global_position.x, ship.global_position.z))


func line_of(ship: Ship) -> HullLine:
	if _line_for != ship.get_instance_id():
		_line_for = ship.get_instance_id()
		_line = HullLine.new(ship.hull_tris, ship.design_waterline, -ship.hull_depth)
	return _line


func _scan(ship: Ship) -> void:
	var line := line_of(ship)
	var xf := pose2(ship)
	var inv := xf.affine_inverse()
	var l := line.z1 - line.z0
	var u := maxf(ship.linear_velocity.length(), 1.0)
	# 立体にする範囲: 横は 30〜60 m、前は少し先まで
	var side := line.beam + clampf(l * 0.35, 30.0, 60.0)
	var front := line.z0 - clampf(l * 0.3, 30.0, 70.0) - 1.0 * u
	var back := line.z1 + 25.0
	for f: Floe in floes.duplicate():
		var p := inv * f.pos
		var out := maxf(absf(p.x) - side, maxf(front - p.y, p.y - back)) - f.radius
		if out > (SHOWN_DIST if f.moved else 20.0):
			_remove(f)
	# 船のまわりの升目から、まだ立体になっていない氷盤を拾う
	var lo := Vector2(INF, INF)
	var hi := -lo
	for q in [Vector2(-side, front), Vector2(side, front), Vector2(-side, back), Vector2(side, back)]:
		var w: Vector2 = xf * q
		lo = lo.min(w)
		hi = hi.max(w)
	var x0 := floori((lo.x + _ox) / BUCKET)
	var z0 := floori((lo.y + _oz) / BUCKET)
	var per := int(PERIOD / BUCKET)
	var want: Array = []
	for bz in range(z0, floori((hi.y + _oz) / BUCKET) + 1):
		for bx in range(x0, floori((hi.x + _ox) / BUCKET) + 1):
			var tx := floori(float(bx) / per)
			var tz := floori(float(bz) / per)
			for id: int in _buckets.get(Vector2i(posmod(bx, per), posmod(bz, per)), PackedInt32Array()):
				var c := _centers[id]
				# 中心がとなりの区画へはみ出している氷盤
				var kx := tx - floori(c.x / PERIOD)
				var kz := tz - floori(c.y / PERIOD)
				var key := Vector3i(kx, kz, id)
				if _gone.has(key) or not present(kx, kz, id):
					continue
				var w := Vector2(kx * PERIOD + c.x - _ox, kz * PERIOD + c.y - _oz)
				var p := inv * w
				if absf(p.x) < side and p.y > front and p.y < back:
					want.append([maxf(absf(p.x) - line.beam, maxf(line.z0 - p.y, p.y - line.z1)), key, w])
	want.sort_custom(func(a, b): return a[0] < b[0])
	for q in want:
		if _free.is_empty() and not _make_room(inv, line):
			break
		_add(q[1], q[2])
	# 船に触れそうなものだけを毎ステップ調べる
	_near.clear()
	for f in floes:
		var p := inv * f.pos
		if absf(p.x) < line.beam + f.radius + 6.0 and p.y > line.z0 - f.radius - 0.4 * u - 5.0 and p.y < line.z1 + f.radius + 5.0:
			_near.append(f)
	# 進む先 (後進なら船尾の先) を氷が覆う割合
	var back_way := ship.linear_velocity.dot(-ship.global_transform.basis.z) < -0.1
	var n := 0
	for i in 5:
		for k in 3:
			var q := xf * Vector2((i - 2) * 0.45 * line.beam, line.z1 + 2.0 + 0.4 * k * line.beam if back_way else line.z0 + (1.5 - k) * 0.5 * line.beam)
			for f in _near:
				if f.pos.distance_squared_to(q) < f.radius * f.radius and Geometry2D.is_point_in_polygon((q - f.pos).rotated(-f.rot), f.pts):
					n += 1
					break
	# 氷盤の間を埋める砕けた氷の分も足す
	var brash := (0.35 if not back_way else 0.15) * smoothstep(0.5, 1.0, cover)
	for i in ship.grounding.strain.size():
		ship.grounding.strain[i] *= 0.996
	ahead = lerpf(ahead, minf(n / 15.0 + brash * (1.0 - n / 15.0), 1.0), 0.15)
	# 遠く離れた跡は忘れる (模様の番号が一周して重なる前に)
	_tick += 1
	if _tick % 20 == 0:
		var me := Vector2i(floori((ship.global_position.x + _ox) / PERIOD), floori((ship.global_position.z + _oz) / PERIOD))
		for k: Vector3i in _gone.keys():
			if maxi(absi(k.x - me.x), absi(k.y - me.y)) > 3:
				_mark(k, false)


## 空きがないとき、一番遠い動いた氷盤を消す
func _make_room(inv: Transform2D, line: HullLine) -> bool:
	var worst: Floe = null
	var far := 40.0 + 0.5 * (line.z1 - line.z0)
	for f in floes:
		var d := (inv * f.pos).length() - f.radius
		if f.moved and d > far:
			far = d
			worst = f
	if worst:
		_remove(worst)
	return worst != null


func _add(key: Vector3i, w: Vector2) -> void:
	if terrain:
		var h: float = terrain.height_at(Vector3(w.x, 0.0, w.y))
		if h > 0.3:
			return
	var pts := _polys[key.z].duplicate()
	if _gap > 1.01:
		var r := 0.0
		for p in pts:
			r += p.length() / pts.size()
		pts = Transform2D(0.0, Vector2.ONE * maxf(1.0 - (_gap - 1.0) / r, 0.3), 0.0, Vector2.ZERO) * pts
	var f := _make(pts, w, 0.0, _centers[key.z])
	if f:
		f.key = key
		f.rnd = fposmod(fposmod(_rank[key.z] + fposmod((posmod(key.x, WRAP) * 5 + posmod(key.y, WRAP) * 3) * 0.618034, 1.0), 1.0) * 7.31 + key.z * 0.137, 1.0)
		_fill(f)
		_mark(key, true)


func _make(pts: PackedVector2Array, w: Vector2, rot: float, uv: Vector2) -> Floe:
	if _free.is_empty() or pts.size() < 3:
		return null
	var a := 0.0
	var c := Vector2.ZERO
	for i in pts.size():
		var p := pts[i]
		var q := pts[(i + 1) % pts.size()]
		var x := p.cross(q)
		a += x
		c += (p + q) * x
	if absf(a) < 8.0:
		return null
	c /= 3.0 * a
	var f := Floe.new()
	for i in pts.size():
		pts[i] -= c
		f.radius = maxf(f.radius, pts[i].length())
	if a < 0.0:
		pts.reverse()
	f.pts = pts
	f.pos = w + c.rotated(rot)
	f.rot = rot
	f.uv = uv + c
	f.eq = sqrt(absf(a) * 0.5 / PI)
	f.mass = RHO * thick * absf(a) * 0.5
	f.slot = _free.pop_back()
	f.y = ocean.height_at(f.pos.x, f.pos.y)
	floes.append(f)
	_near.append(f)
	return f


func _remove(f: Floe) -> void:
	floes.erase(f)
	_near.erase(f)
	_free.append(f.slot)
	_mesh_dirty = true
	# 動いていなければ、海面の模様に戻す
	if f.key != Vector3i.ZERO and not f.moved:
		_mark(f.key, false)


## 水面から出ている高さ [m] (氷の 1 割と、積もった雪)
func freeboard() -> float:
	return 0.12 + 0.13 * thick


func _fill(f: Floe) -> void:
	var top := freeboard() * (0.8 + 0.5 * f.rnd)
	var bot := -0.9 * thick
	var n := f.pts.size()
	var tag := Vector2(f.slot, f.rnd)
	f.verts = PackedVector3Array()
	f.norms = PackedVector3Array()
	f.uvs = PackedVector2Array()
	f.cols = PackedColorArray()
	var inner := Color(minf(f.eq, 38.0) / 40.0, 0, 0)
	for i in n:
		var a := f.pts[i]
		var b := f.pts[(i + 1) % n]
		var va := Vector3(a.x, top, a.y)
		var vb := Vector3(b.x, top, b.y)
		f.verts.append_array([Vector3(0, top, 0), va, vb])
		f.norms.append_array([Vector3.UP, Vector3.UP, Vector3.UP])
		f.uvs.append_array([f.uv, f.uv + a, f.uv + b])
		f.cols.append_array([inner, Color.BLACK, Color.BLACK])
		var e := b - a
		var s := Vector3(e.y, 0.0, -e.x).normalized()
		var la := Vector3(a.x, bot, a.y)
		var lb := Vector3(b.x, bot, b.y)
		f.verts.append_array([va, la, vb, vb, la, lb])
		f.norms.append_array([s, s, s, s, s, s])
		f.uvs.append_array([f.uv + a, f.uv + a, f.uv + b, f.uv + b, f.uv + a, f.uv + b])
		f.cols.append_array([Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK])
	f.uv2.resize(f.verts.size())
	f.uv2.fill(tag)
	_mesh_dirty = true


func _build_mesh() -> void:
	if floes.is_empty():
		mesh = null
		return
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var u := PackedVector2Array()
	var t := PackedVector2Array()
	var c := PackedColorArray()
	for f in floes:
		v.append_array(f.verts)
		n.append_array(f.norms)
		u.append_array(f.uvs)
		t.append_array(f.uv2)
		c.append_array(f.cols)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_NORMAL] = n
	a[Mesh.ARRAY_TEX_UV] = u
	a[Mesh.ARRAY_TEX_UV2] = t
	a[Mesh.ARRAY_COLOR] = c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh = m


## 流れ・波に乗せて、シェーダーへ位置を渡す
func _place(dt: float) -> void:
	if floes.is_empty():
		return
	var i := 0
	var turn := Engine.get_process_frames() % 6
	var k := 1.0 - exp(-dt * 3.0)
	for f in floes:
		f.pos += drift * dt
		if i % 6 == turn:
			var r := 0.6 * f.eq
			var h := ocean.height_at(f.pos.x, f.pos.y)
			f.y = lerpf(f.y, h, 0.6)
			f.tilt = f.tilt.lerp(Vector2(ocean.height_at(f.pos.x + r, f.pos.y) - h, ocean.height_at(f.pos.x, f.pos.y + r) - h) / r, k)
		# (傾きの分だけ持ち上げて、波が氷の面を突き抜けないようにする)
		# 重なった氷盤どうしがちらつかないよう、番号ごとに少しだけ高さを変える
		_pose[f.slot] = Vector4(f.pos.x, f.pos.y, f.rot, f.y + 0.0012 * f.slot + minf(0.6 * f.tilt.length() * f.eq, 0.5))
		_tilt[f.slot] = Vector4(f.tilt.x, f.tilt.y, 0.0, 0.0)
		i += 1
	_mat.set_shader_parameter("u_pose", _pose)
	_mat.set_shader_parameter("u_tilt", _tilt)


# ------------------------------------------------------------------ 船との当たり

## 物理の刻みごと: 氷の抵抗と、氷盤を押しのける・割る力を船に加える
func apply(ship: Ship, dt: float) -> void:
	bump = 0.0
	resistance = 0.0
	if cover <= 0.0 or ship.flooding.sunk or (ship.sub.on and ship.sub.depth > ship.hull_freeboard + thick):
		return
	var line := line_of(ship)
	_drag(ship, line, dt)
	var xf := pose2(ship)
	var inv := xf.affine_inverse()
	var vs := Vector2(ship.linear_velocity.x, ship.linear_velocity.z) - drift
	var yaw := -ship.angular_velocity.y      # (x, z) の平面での正の回り (x → z)
	var broken: Array = []
	for f in _near:
		f.hit_t -= dt
		var to := inv * f.pos
		var hit := _touch(f, inv * Transform2D(f.rot, f.pos), to, line)
		if hit.is_empty():
			continue
		var pc: Vector2 = xf * (hit[0] as Vector2)       # 当たった点
		var n: Vector2 = xf.basis_xform(hit[1])          # 船から外への向き
		var pen: float = hit[2]
		f.moved = true
		var rs := pc - xf.origin
		var rf := pc - f.pos
		var i_f := 0.5 * f.mass * f.eq * f.eq
		var rel := vs + yaw * Vector2(-rs.y, rs.x) - f.vel - f.spin * Vector2(-rf.y, rf.x)
		var vn := rel.dot(n)
		if vn > 0.0:
			var cs := rs.cross(n)
			var cf := rf.cross(n)
			var j := vn / (1.0 / ship.mass + cs * cs / ship.inertia.y + 1.0 / f.mass + cf * cf / i_f)
			f.vel += n * j / f.mass
			f.spin += cf * j / i_f
			var imp := -n * j
			ship.apply_impulse(Vector3(imp.x, 0.0, imp.y), Vector3(rs.x, 0.0, rs.y))
			vs = vs + imp / ship.mass
			if f.hit_t <= 0.0 and vn > 0.3:
				f.hit_t = 1.0
				_strike(ship, pc, 0.5 * j * vn, vn)
			# 船首が大きな氷盤の真ん中へ食い込んだ・横へ逃がしきれない: 曲がって割れる (厚いほど勢いが要る)
			if f.eq > 5.0 and (hit[3] or pen > 0.8) and 0.5 * j * vn > 400.0 * thick * thick * f.eq:
				broken.append([f, pc])
		f.pos += n * minf(pen * 0.25, 2.0 * dt + 0.02)
		f.spin = clampf(f.spin, -0.5, 0.5)
	for b in broken:
		_split(b[0], b[1], -xf.y)
	_move(dt)


## 抵抗。止まる向きにだけ働き、力の上限は止めるのに要る分まで
func _drag(ship: Ship, line: HullLine, dt: float) -> void:
	var fwd := -ship.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var u := ship.linear_velocity.dot(fwd)
	var t := ship.hull_depth + ship.design_waterline
	resistance = IceResistance.total(u, thick, ahead, line.z1 - line.z0, 2.0 * line.beam, t, line.entrance, SeaIce.own_class)
	if resistance <= 0.0:
		return
	var m := ship.mass
	var f := minf(resistance, m * absf(u) / dt * 0.5) * clampf(absf(u) / 0.05, 0.0, 1.0)
	ship.apply_central_force(-fwd * signf(u) * f)
	# 割れた水路の壁にはさまれて、回りにくく、横へ流れにくい
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var v := ship.linear_velocity.dot(right)
	var pack := smoothstep(0.6, 1.0, cover)
	ship.apply_central_force(-right * m * v * 0.3 * pack)
	ship.apply_torque(Vector3(0.0, -ship.angular_velocity.y * ship.inertia.y * 0.25 * pack, 0.0))


## 氷盤 (rel: 氷盤 → 船の座標) が船体に食い込んでいれば [点, 船から外への向き, 深さ, 船首が中に入ったか] (船の座標)
func _touch(f: Floe, rel: Transform2D, to: Vector2, line: HullLine) -> Array:
	var stem := Vector2(0.0, line.z0)
	if to.distance_squared_to(stem) < f.radius * f.radius and Geometry2D.is_point_in_polygon(rel.affine_inverse() * stem, f.pts):
		if f.side == 0.0:
			f.side = 1.0 if to.x >= 0.0 else -1.0
		return [stem, Vector2(0.25 * f.side, -1.0).normalized(), 0.5, true]
	var best := 0.0
	var at := Vector2.ZERO
	if f.side == 0.0:
		f.side = 1.0 if to.x >= 0.0 else -1.0
	for p in rel * f.pts:
		if p.y <= line.z0 or p.y >= line.z1:
			continue
		var b := line.at(p.y)
		if absf(p.x) >= b:
			continue
		var pen := b - p.x * f.side
		if pen > best:
			best = pen
			at = p
	if best <= 0.0:
		f.side = 0.0 if to.y < line.z0 or to.y > line.z1 else f.side
		return []
	var n := line.normal(at.y, f.side)
	return [at, n, best * absf(n.x), false]


## ぶつかって船が受けるエネルギー e [J] のうち、氷がつぶれて受ける分を除いて船体へ
func _strike(ship: Ship, p: Vector2, e: float, vn: float) -> void:
	bump = maxf(bump, clampf(vn / 3.0, 0.1, 1.0) * clampf(log(maxf(e, 1.0)) / 16.0, 0.0, 1.0))
	# 薄い氷は、船体をへこませる前に曲がって割れる
	e = minf(e, 5.0e6 * thick * thick) * float({"none": 0.25, "ia": 0.04, "pc3": 0.005}.get(SeaIce.own_class, 0.25))
	# 1 回では破れなくても、同じ所に続けて当たるとたまっていく (座礁でこすった傷みと同じ入れ物。1 分ほどで薄れる)
	var g := ship.grounding
	if g.points.is_empty():
		return
	if g.strain.size() != g.points.size():
		g.strain.resize(g.points.size())
		g.strain.fill(0.0)
	var i := Icebergs._nearest(g.points, ship.to_local(Vector3(p.x, ship.global_position.y + ship.design_waterline, p.y)))
	g.strain[i] += e
	if g.worst < 0 or g.strain[i] > g.strain[g.worst]:
		g.worst = i


## 氷盤を、点 at を通る線で 2 つに割る。小さなかけらは砕けた氷として消える
func _split(f: Floe, at: Vector2, dir: Vector2) -> void:
	if not floes.has(f):
		return
	var q := (at - f.pos).rotated(-f.rot)
	var d := dir.rotated(-f.rot + _rng.randf_range(-0.35, 0.35))
	# 線がかすめるだけにならないよう、中心の方へ寄せる
	q = q.lerp(Vector2.ZERO, 0.3)
	var nrm := Vector2(-d.y, d.x)
	var rows := [f.pts, f.pos, f.rot, f.vel, f.uv, f.rnd]
	if f.key == Vector3i.ZERO:
		f.moved = true
	_remove(f)
	for s in [1.0, -1.0]:
		var part := _half(rows[0], q, nrm * s)
		var a := _make(part, rows[1], rows[2], rows[4])
		if a == null:
			continue
		if a.eq < 3.5:
			_remove_piece(a)
			continue
		a.rnd = rows[5]
		a.moved = true
		a.side = 0.0
		a.vel = rows[3] + (nrm * s).rotated(rows[2]) * 0.25
		a.spin = _rng.randf_range(-0.03, 0.03)
		_fill(a)


func _remove_piece(a: Floe) -> void:
	a.moved = true
	_remove(a)


## 形のうち (p - q)·n >= 0 の側
static func _half(pts: PackedVector2Array, q: Vector2, n: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in pts.size():
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		var da := (a - q).dot(n)
		var db := (b - q).dot(n)
		if da >= 0.0:
			out.append(a)
		if (da >= 0.0) != (db >= 0.0):
			out.append(a.lerp(b, da / (da - db)))
	return out


## 押された氷盤を動かし、氷盤どうしを押し合わせる
func _move(dt: float) -> void:
	_tick2 = (_tick2 + 1) % 4
	for f in floes:
		if not f.moved or (f.vel == Vector2.ZERO and f.spin == 0.0):
			continue
		f.pos += f.vel * dt
		f.rot += f.spin * dt
		# 水の抵抗。小さいものほど早く止まる
		var k := exp(-dt * (0.12 + 0.25 * f.vel.length()) * 12.0 / (4.0 + f.eq))
		f.vel *= k
		f.spin *= k
		if f.vel.length_squared() < 1e-4 and absf(f.spin) < 1e-3:
			f.vel = Vector2.ZERO
			f.spin = 0.0
	if _tick2 != 0:
		return
	for a in _near:
		if not a.moved or a.vel.length_squared() < 0.0025:
			continue
		for b in floes:
			if b == a:
				continue
			var d := b.pos - a.pos
			var r := 0.92 * (a.eq + b.eq)
			var l2 := d.length_squared()
			if l2 >= r * r or l2 < 1e-3:
				continue
			var n := d / sqrt(l2)
			var vn := (a.vel - b.vel).dot(n)
			if vn <= 0.0:
				continue
			var j := vn / (1.0 / a.mass + 1.0 / b.mass)
			a.vel -= n * j / a.mass
			b.vel += n * j / b.mass
			b.moved = true

var _tick2 := 0


func geo_rebase(sh: Geo.Shift) -> void:
	_ox += sh.cx
	_oz += sh.cz
	for f in floes:
		f.pos = sh.v2(f.pos)
