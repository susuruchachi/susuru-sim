class_name SpaceDock
extends Node3D
## 宇宙の港と入港。母港は地球を回る 1 点 (Orbit) で、回らない座標に港が並ぶ (SpacePorts)。
## 自動の入港は前の宇宙船シムと同じ考え方: 奥ほど細くなる円錐の中を、残りの距離で止まり切れる速さで進みながら、横のずれを直す。
## 円錐の外では、港の手前の入口へ向かう。奥の側にいるときは、港の横を回る。

signal message(text: String)
signal changed

enum Phase { FREE, STOP, ENTRY, CONE, TUNNEL, DOCKED }
const PHASES := ["", "港に対して止まる", "入口へ", "進入中", "最後の進入", "入港"]
const FAR := 2.0e5             # これより遠い港は描かない
const V_MAX := 120.0
const LAT_MAX := 40.0
const ISS_IN := 2.0e4          # ISS にこれより近づいたら港にする・離れたらやめる
const ISS_OUT := 4.0e4
const INNER := 200.0           # 横のずれの許しが狭い区間 [m]
const FACES := {"px": [Vector3.RIGHT, Vector3.FORWARD, Vector3.UP], "nx": [Vector3.LEFT, Vector3.BACK, Vector3.UP], "py": [Vector3.UP, Vector3.RIGHT, Vector3.FORWARD],
	"ny": [Vector3.DOWN, Vector3.RIGHT, Vector3.BACK], "pz": [Vector3.BACK, Vector3.RIGHT, Vector3.UP], "nz": [Vector3.FORWARD, Vector3.LEFT, Vector3.UP]}

var r: Rocket
var arms: SpaceArms
var iss: Iss                    # 国際宇宙ステーション (港の 1 つ)
var on := false                 # 港が軌道にある
var phase := Phase.FREE
var port := {}
var station := Orbit.new()
var home := Basis.IDENTITY      # 母港の座標 → 回らない座標 (ISS では、軌道と一緒に回る)
var spin := Vector3.ZERO         # その回る速さ (母港の座標) [rad/s]
var goal := Transform3D.IDENTITY # 入港したときの艦 (母港の座標)
var gate := Transform3D.IDENTITY # 港 (母港の座標)
var at := Vector3.ZERO           # 艦の位置と速さ (母港の座標)
var vel := Vector3.ZERO
var grid := HullGrid.new()

var _last := 0.0
var _was := Vector3.ZERO
var _probe := PackedVector3Array()   # 艦の表面の点 (艦の座標)
var _touch := false
var _bump_t := 0.0
var _task := -1
var _view: Node3D
var _guide: MeshInstance3D
var _keep := 60.0                # 港のまわりの、近づかない半径 [m]
var _entry := 350.0


func setup(rocket: Rocket) -> void:
	r = rocket
	process_physics_priority = 10      # 艦が進んだ後
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _exit_tree() -> void:
	_wait()


func _wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func distance() -> float:
	return at.distance_to(goal.origin)


# ---------------------------------------------------------------- 置く

## 艦の座標での、接舷する面 (無ければ艦の重心と船首)
static func face(rs: RocketSpec, cg: Vector3) -> Transform3D:
	var f: Dictionary = rs.dock
	if not FACES.has(f.get("axis", "")):
		return Transform3D.IDENTITY
	var a: Array = FACES[f.axis]
	var n: Vector3 = a[0]
	var p: Vector3 = rs.hull.get_center() + n * (rs.hull.size * 0.5) + a[1] * float(f.get("u", 0.0)) + a[2] * float(f.get("v", 0.0))
	var turn := Basis.IDENTITY
	if n == Vector3.BACK:
		turn = Basis(Vector3.UP, PI)
	elif n != Vector3.FORWARD:
		turn = Basis(Vector3.FORWARD.cross(n).normalized(), PI * 0.5)
	return Transform3D(turn * Basis(a[1], deg_to_rad(float(f.get("tilt_u", 0.0)))) * Basis(a[2], deg_to_rad(float(f.get("tilt_v", 0.0)))), p - cg)


## 今の艦の軌道に母港を置き、艦を港 p の手前 (docked なら港の中) に移す
func place(p: Dictionary, docked: bool) -> void:
	_set_port(p)
	var L := r.rs.hull.size.z
	at = goal.origin if docked else goal.origin + gate.basis * Vector3(L * 0.3 + 15.0, L * 0.1 + 8.0, _entry + maxf(250.0, L))
	vel = Vector3.ZERO
	_was = at
	r.cutoff()
	r.set_warp(1.0)
	r.autopilot = null
	_put(goal.basis)
	r.angular_velocity = Vector3.ZERO
	_hold_attitude()
	phase = Phase.DOCKED if docked else Phase.FREE
	_touch = true
	r.reset_physics_interpolation()
	changed.emit()


func _set_port(p: Dictionary) -> void:
	port = p
	_last = r.elapsed
	spin = Vector3.ZERO
	if at_iss():
		_follow_iss()
	else:
		station = r.orbit.copy()
		home = (r.orbit.frame() * Basis.looking_at(-r.global_basis.z, Vector3.UP)).orthonormalized()
	_make_port()
	on = true
	_entry = maxf(350.0, _keep + r.rs.hull.size.z)


func at_iss() -> bool:
	return port.get("id", "") == "iss" and iss != null


func _follow_iss() -> void:
	station = iss.orbit
	home = iss.frame()
	spin = home.inverse() * Iss.turn_of(station)


## 自分で飛んで ISS に近づいた: 艦はそのままで、ISS を港にする
func near_iss() -> void:
	_set_port(Iss.PORT)
	phase = Phase.FREE
	_measure()
	_was = at
	_touch = true
	message.emit("ISS のそばに来ました。「港」の画面から、自動で入港できます")
	changed.emit()


## 艦の位置と速さを、母港の座標で測る
func _measure() -> void:
	var inv := home.inverse()
	var o := r.orbit
	at = inv * Vector3(o.x - station.x, o.y - station.y, o.z - station.z)
	vel = inv * Vector3(o.vx - station.vx, o.vy - station.vy, o.vz - station.vz) - spin.cross(at)


## 艦の軌道を、母港の座標の at と vel に合わせる
func _put(b: Variant = null) -> void:
	var p := home * at
	var v := home * (vel + spin.cross(at))
	var o := r.orbit
	o.x = station.x + p.x
	o.y = station.y + p.y
	o.z = station.z + p.z
	o.vx = station.vx + v.x
	o.vy = station.vy + v.y
	o.vz = station.vz + v.z
	r._from_orbit()
	if b != null:
		r.global_basis = (to_world() * (b as Basis)).orthonormalized()
		r._hold = r.global_basis


## 母港の座標 → 世界の向き
func to_world() -> Basis:
	return r.orbit.frame().inverse() * home


func _make_port() -> void:
	_wait()
	grid = HullGrid.new()
	if _view:
		_view.queue_free()
	_view = Node3D.new()
	add_child(_view)
	gate = SpacePorts.pose(port)
	var cg := Vector3(0, 0, r._cg) + r._cxy
	var f := face(r.rs, cg)
	if at_iss() and not FACES.has(r.rs.dock.get("axis", "")):      # 決めていない船は、船首を付ける
		f = Transform3D(Basis.IDENTITY, r.rs.hull.get_center() + Vector3.FORWARD * r.rs.hull.size.z * 0.5 - cg)
	var turn := gate.basis * f.basis.inverse()
	goal = Transform3D(turn, gate.origin - turn * f.origin)
	var m := SpacePorts.load_model(port)
	var tris := PackedVector3Array()
	if at_iss():
		tris = gate.affine_inverse() * iss.triangles()
	elif m:
		_view.add_child(m)
		tris = DeckMap.triangles(_view, m, {})
	elif port.id == "standard":
		# 接舷面があってもなくても、艦を囲むように建てる
		var into := gate.affine_inverse() * goal
		var box := into * Transform3D(Basis.IDENTITY, -cg) * r.rs.hull
		m = _standard(box)
		_view.add_child(m)
		tris = DeckMap.triangles(_view, m, {})
	_keep = 60.0
	if not tris.is_empty():
		var bb := AABB(tris[0], Vector3.ZERO)
		for t in tris:
			bb = bb.expand(t)
		for i in 8:
			_keep = maxf(_keep, bb.get_endpoint(i).length())
		_keep = minf(_keep + r.rs.hull.size.length() * 0.6, 20000.0)
		_task = WorkerThreadPool.add_task(func(): grid.build(tris), false, "港の升目")
	else:
		_keep += r.rs.hull.size.length() * 0.5
	_probe.clear()
	var vis := r.get_node_or_null("Visual") as Node3D
	if vis:
		var own := DeckMap.triangles(r, vis, {})
		var step := maxi(own.size() / 260, 1)
		for i in range(0, own.size(), step):
			_probe.append(own[i])
	_guide = MeshInstance3D.new()
	_guide.mesh = _lines(r.rs.hull.size)
	_guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var g := StandardMaterial3D.new()
	g.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	g.vertex_color_use_as_albedo = true
	g.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	g.disable_fog = true
	_guide.material_override = g
	_view.add_child(_guide)


## 進入の案内: 入口 (緑)・止まる所 (赤) の枠と、50 m ごとの印
static func _lines(s: Vector3) -> ArrayMesh:
	var v := PackedVector3Array()
	var c := PackedColorArray()
	var line := func(a: Vector3, b: Vector3, col: Color):
		v.append(a)
		v.append(b)
		c.append(col)
		c.append(col)
	var w := s.x * 0.65 + 4.0
	var h := s.y * 0.65 + 4.0
	var D := maxf(40.0, s.z * 0.8)
	for z: Array in [[D, Color(0.3, 1.0, 0.5, 0.9)], [0.0, Color(1.0, 0.35, 0.3, 0.9)]]:
		for k in 4:
			var q := [Vector3(-w, -h, z[0]), Vector3(w, -h, z[0]), Vector3(w, h, z[0]), Vector3(-w, h, z[0])]
			line.call(q[k], q[(k + 1) % 4], z[1])
	for x: float in [-w, w]:
		for y: float in [-h, h]:
			line.call(Vector3(x, y, 0), Vector3(x, y, D), Color(0.6, 0.8, 1.0, 0.3))
	for i in range(1, 41):
		var z := D + i * 50.0
		var e := 1.5 + z * 0.004
		var col := Color(0.4, 0.9, 1.0, 0.7)
		line.call(Vector3(-e, 0, z), Vector3(e, 0, z), col)
		line.call(Vector3(0, -e, z), Vector3(0, e, z), col)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_COLOR] = c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, a)
	return m


## 標準の港: 艦の箱 b (港の座標) を左右と下から囲む桟橋と、奥の管制塔
static func _standard(b: AABB) -> Node3D:
	var out := Node3D.new()
	var c := b.get_center()
	var L := b.size.z
	var u := clampf(L * 0.05, 1.5, 14.0)        # 部材の太さ
	var gap := maxf(b.size.x * 0.12, 3.0)
	var x := b.size.x * 0.5 + gap + u * 0.5
	var low := b.position.y - gap - u
	var front := b.position.z - gap - u * 1.5
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.56, 0.59, 0.63)
	steel.metallic = 0.4
	steel.roughness = 0.55
	var dark := steel.duplicate() as StandardMaterial3D
	dark.albedo_color = Color(0.2, 0.22, 0.26)
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(1.0, 0.9, 0.7)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.85, 0.6)
	glow.emission_energy_multiplier = 2.5
	var red := glow.duplicate() as StandardMaterial3D
	red.emission = Color(1.0, 0.15, 0.1)
	var green := glow.duplicate() as StandardMaterial3D
	green.emission = Color(0.2, 1.0, 0.4)
	var parts := {steel: [], dark: [], glow: [], red: [], green: []}
	for s: float in [-1.0, 1.0]:
		parts[steel].append([Vector3(c.x + s * x, c.y - u, c.z), Vector3(u, u, L * 1.1)])          # 桟橋
		parts[dark].append([Vector3(c.x + s * (x + u * 0.8), c.y + u * 0.2, c.z), Vector3(u * 0.6, u * 0.7, L * 1.02)])
		for i in 9:
			parts[glow].append([Vector3(c.x + s * (x - u * 0.52), c.y - u, c.z + L * (i - 4) * 0.12), Vector3(u * 0.06, u * 0.18, L * 0.03)])
		for i in 5:      # 下の肋骨
			var z := c.z + L * (i - 2) * 0.25
			parts[dark].append([Vector3(c.x + s * x, (c.y - u + low) * 0.5, z), Vector3(u * 0.4, absf(c.y - u - low), u * 0.4)])
		parts[red if s < 0.0 else green].append([Vector3(c.x + s * x, c.y, c.z + L * 0.55), Vector3(u * 0.4, u * 0.4, u * 0.2)])
	for i in 5:
		parts[dark].append([Vector3(c.x, low, c.z + L * (i - 2) * 0.25), Vector3(2.0 * x + u, u * 0.5, u * 0.5)])
	parts[steel].append([Vector3(c.x, low, c.z), Vector3(u, u * 0.8, L * 1.1)])
	parts[steel].append([Vector3(c.x, c.y - u, front - u), Vector3(2.0 * x + u * 3.0, b.size.y * 0.6 + u * 2.0, u * 3.0)])      # 奥の建屋
	parts[dark].append([Vector3(c.x + x * 0.6, c.y + b.size.y * 0.5 + u, front - u * 1.4), Vector3(u * 2.2, b.size.y + u * 3.0, u * 1.8)])      # 管制塔
	parts[glow].append([Vector3(c.x + x * 0.6, c.y + b.size.y + u * 1.6, front - u * 0.45), Vector3(u * 1.9, u * 0.5, u * 0.15)])
	for i in 7:
		parts[glow].append([Vector3(c.x + (i - 3) * x * 0.28, c.y - u + b.size.y * 0.2, front + u * 0.52), Vector3(x * 0.12, u * 0.2, u * 0.05)])
	for m: StandardMaterial3D in parts:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for q: Array in parts[m]:
			var bx := BoxMesh.new()
			bx.size = q[1]
			st.append_from(bx, 0, Transform3D(Basis.IDENTITY, q[0]))
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = m
		out.add_child(mi)
	for z: float in [-0.35, 0.35]:
		var o := OmniLight3D.new()
		o.position = Vector3(c.x, b.end.y + maxf(L * 0.12, 6.0), c.z + z * L)
		o.omni_range = L * 0.9
		o.light_energy = 1.2
		o.light_color = Color(1.0, 0.93, 0.8)
		out.add_child(o)
	return out


# ---------------------------------------------------------------- 操縦

func start_auto() -> void:
	if not on or phase == Phase.DOCKED:
		return
	if distance() > 50000.0:
		message.emit("港から遠すぎます（%s）。「港の近くから」でやり直せます" % RocketHud.dist(distance()))
		return
	if arms:
		arms.set_maneuver("off")
	_ready_ship()
	phase = Phase.ENTRY
	message.emit("「%s」へ自動で入港します" % port.name)
	changed.emit()


## 港に対して止まる
func stop() -> void:
	if not on or phase == Phase.DOCKED:
		return
	_ready_ship()
	phase = Phase.STOP
	changed.emit()


func _ready_ship() -> void:
	r.cutoff()
	r.autopilot = null
	r.set_warp(minf(r.warp, 4.0))
	r.slide = Vector3.ZERO
	_hold_attitude()


func let_go(say := "") -> void:
	if phase == Phase.FREE:
		return
	phase = Phase.FREE
	r.nudge = Vector3.ZERO
	if r.aim == Rocket.Aim.PILOT:
		r.aim = Rocket.Aim.MANUAL
		r.aim_up = Vector3.ZERO
		r._holding = false
	if say != "":
		message.emit(say)
	changed.emit()


## 出港: ゆっくり後ろへ下がる
func leave_port() -> void:
	if phase != Phase.DOCKED:
		return
	let_go("出港しました。後ろへ下がっています")
	vel = gate.basis.z * minf(sqrt(r.slide_most(Vector3.BACK) * 20.0), 3.0)
	_put()


func _hold_attitude() -> void:
	var w := to_world() * goal.basis
	r.aim = Rocket.Aim.PILOT
	r.aim_dir = -w.z
	r.aim_up = w.y


func _physics_process(_dt: float) -> void:
	if not is_instance_valid(r):
		return
	if iss and iss.near and not (on and phase != Phase.FREE):
		var d := iss.distance()
		if d < ISS_IN and not at_iss() and (not on or distance() > d):
			near_iss()
		elif on and at_iss() and d > ISS_OUT:
			on = false
			port = {}
			changed.emit()
	if not on:
		return
	if not r.high or r.wrecked or Solar.away():      # 港は地球の軌道にある
		on = false
		let_go()
		visible = false
		return
	var t := r.elapsed - _last
	_last = r.elapsed
	if t <= 0.0:
		return
	if at_iss():
		_follow_iss()
	else:
		station.step(t)
	_was = at
	_measure()
	if phase == Phase.DOCKED:
		if r.lit or r.slide.length() > 0.3:
			var pushed := r.lit
			let_go("出港しました")
			if pushed:
				_touch = true
			return
		at = goal.origin
		vel = Vector3.ZERO
		_was = at
		_put(goal.basis)
		r.angular_velocity = Vector3.ZERO
		_hold_attitude()
		return
	_collide(t)
	if phase == Phase.FREE:
		return
	if r.lit or r.retro or r.aim != Rocket.Aim.PILOT or r.autopilot or r.slide.length() > 0.3:
		let_go("自動の入港をやめました")
		return
	if r.warp > 4.0:
		r.set_warp(4.0)
	_hold_attitude()
	_steer()


func _steer() -> void:
	var b := goal.basis
	var a := minf(r.slide_most(Vector3.RIGHT), minf(r.slide_most(Vector3.UP), minf(r.slide_most(Vector3.FORWARD), r.slide_most(Vector3.BACK))))
	var want := Vector3.ZERO
	var axis := -gate.basis.z
	var to := goal.origin - at
	var s := to.dot(axis)
	var side := to - axis * s
	var lat := side.length()
	var reach := func(d: float) -> float: return minf(sqrt(2.0 * a * 0.5 * d), d * 0.5)
	if phase != Phase.STOP:
		var ok := 0.5 + 0.015 * minf(maxf(s, 0.0), INNER) + 0.35 * maxf(s - INNER, 0.0)
		if s > -0.5 and lat < ok * (2.5 if phase >= Phase.CONE else 1.0) or to.length() < 1.0:
			phase = Phase.TUNNEL if s < INNER else Phase.CONE
			var k := clampf(1.5 - lat / ok, 0.0, 1.0)
			want = axis * signf(s) * minf(reach.call(absf(s)), V_MAX) * k
			if lat > 1.0e-4:
				want += side / lat * minf(reach.call(lat), LAT_MAX)
		else:
			phase = Phase.ENTRY
			var e := goal.origin - axis * _entry
			var go := e - at
			# まっすぐ行くと港に近づきすぎるときは、横へ出てから
			var u := go.normalized()
			var near := to.dot(u)
			if near > 0.0 and near < go.length() and (to - u * near).length() < _keep:
				var out := -side / lat if lat > 1.0 else gate.basis.x
				go = goal.origin + out * _keep * 1.25 + (axis * maxf(-s, 0.0) if lat < _keep else Vector3.ZERO) - at
				if go.length() < _keep * 0.15:
					go = goal.origin + out * _keep * 1.25 - axis * _entry - at
			want = go.normalized() * minf(reach.call(go.length()), V_MAX)
		var turn := (b.inverse() * (to_world().inverse() * r.global_basis)).get_rotation_quaternion()
		var tilt := absf(wrapf(turn.get_angle(), -PI, PI))
		if tilt > 0.1 and phase == Phase.TUNNEL:
			want -= axis * want.dot(axis)      # 向きがそろうまで、奥へは進まない
		if to.length() < 0.25 and vel.length() < 0.25 and tilt < 0.01:
			phase = Phase.DOCKED
			r.nudge = Vector3.ZERO
			at = goal.origin
			vel = Vector3.ZERO
			_put(goal.basis)
			message.emit("「%s」に入港しました" % port.name)
			changed.emit()
			return
	elif vel.length() < 0.005:
		let_go("港に対して止まりました")
		return
	r.nudge = to_world() * ((want - vel) / 0.6)


## 港の壁にぶつかったら、少し戻して跳ね返す
func _collide(t: float) -> void:
	_bump_t -= t
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		_wait()
	if not grid.ready() or _probe.is_empty():
		return
	var to := goal.origin - at
	if at.distance_to(gate.origin) > _keep + r.rs.hull.size.length():
		_touch = false
		return
	# 入港のいちばん最後は、升目の粗さで引っかかるので見ない
	if phase == Phase.TUNNEL or to.length() < 6.0 + 0.05 * r.rs.hull.size.z:
		return
	var x := gate.affine_inverse() * Transform3D(to_world().inverse() * r.global_basis, at)
	var hit := false
	for p in _probe:
		if grid.has(x * p):
			hit = true
			break
	if hit and not _touch:
		var v := vel.length()
		at = _was - (at - _was) * 2.0
		vel = -vel * 0.25
		r.angular_velocity *= 0.3
		_put()
		if _bump_t <= 0.0 and v > 0.3:
			message.emit("港にぶつかりました（毎秒 %.1f m）" % v)
			_bump_t = 3.0
		if phase != Phase.FREE:
			let_go("ぶつかったので、自動の入港をやめました")
		return
	if not hit:
		_touch = false


# ---------------------------------------------------------------- 見た目

func _process(_dt: float) -> void:
	if not on or _view == null or not is_instance_valid(r):
		visible = false
		return
	visible = r.in_space and at.distance_to(gate.origin) < FAR
	if not visible:
		return
	var p := _was.lerp(at, Engine.get_physics_interpolation_fraction()) if _was.distance_to(at) < 100.0 else at
	var w := to_world()
	global_transform = Transform3D(Basis.IDENTITY, r.global_position)
	_view.transform = Transform3D((w * gate.basis).orthonormalized(), w * (gate.origin - p))
	_guide.visible = phase != Phase.DOCKED


## 計器の文
func text() -> String:
	if not on:
		return ""
	if phase == Phase.DOCKED:
		return "「%s」に入港中" % port.name
	var to := goal.origin - at
	var axis := -gate.basis.z
	var s := to.dot(axis)
	return "%s  あと %s\n横のずれ %.1f m  近づく速さ 毎秒 %.2f m%s" % [port.name, RocketHud.dist(to.length()), (to - axis * s).length(), vel.dot(to.normalized()) if to.length() > 0.01 else 0.0,
		"\n" + PHASES[phase] if phase != Phase.FREE else ""]
