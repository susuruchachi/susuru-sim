class_name Rocket
extends Airplane
## ロケット・宇宙船。飛行機 (Airplane) と同じ所 (Flight・カメラ・炎・音) から使えるように、物理だけを入れ替えたもの。
## - 推力: 真空と海面の推力の間を気圧で変える。燃料は推力 ÷ (比推力 × g) で減り、軽くなるほど加速が増す
## - 段の切り離し: 使い切った段を捨て、次の段に点火する。捨てた段は RocketDebris がそれぞれ飛び続ける
## - 高さ 20 km より上は、地球の中心を原点にした 64 bit の座標 (Orbit) で進める。重力は距離の 2 乗で弱まり、地球の丸みと自転も入る
## - 高さ 50 km より上 (in_space) では世界の原点をいつもロケットに置く。地上の物は SpaceWorld が隠して休ませる
## - 姿勢: エンジンの首振りと姿勢制御の噴射で、ねらいの向きへ回す。大気の中では気流の力とモーメントも受ける

enum Aim { MANUAL, PROGRADE, RETROGRADE, UP, DOWN, NORMAL, ANTINORMAL, PILOT }
const AIM_NAMES := ["手動", "進む向き", "逆向き", "真上", "真下", "軌道の北", "軌道の南", "自動"]
const HIGH_ON := 20000.0
const HIGH_OFF := 18000.0
const SPACE_ON := 50000.0
const SPACE_OFF := 45000.0
const WARPS: Array[float] = [1.0, 2.0, 4.0, 10.0, 50.0, 100.0, 1000.0, 10000.0, 100000.0]
const SPLASH_SPEED := 16.0       # 海に落ちても壊れない、降りる速さ [m/s]
const LEG_SPEED := 7.0           # 足で受け止められる、降りる速さ [m/s]

signal staged(name: String)
signal space_changed(on: bool)
## 重力の中心にする天体が替わった。turn: 前の世界の座標の向き → 新しい向き
signal body_changed(turn: Basis)

var rs: RocketSpec
var orbit := Orbit.new()
var high := false
var in_space := false
var stage := 0
var prop := 0.0                  # 今の段の残り [kg]
var lit := false
var retro := false
var clamped := false             # 発射台につかまれている
var auto_stage := true
var aim: int = Aim.MANUAL
var aim_dir := Vector3.UP        # PILOT: 機首を向ける向き (世界の座標)
var aim_up := Vector3.ZERO       # ZERO でなければ、機体の上もこの向きへ
var autopilot: RocketPilot
var warp := 1.0
var met := -1.0                  # 発射からの時間 [s] (-1 = まだ)
var stage_t := 0.0
var elapsed := 0.0               # 進めた時間の合計 (空の時計に使う)
var height_now := 0.0
var q_dyn := 0.0
var heat := 0.0                  # 表面の温度 [℃]
var accel_g := 0.0               # 推力と空気の力だけの加速度 [G]
var chute := 0                   # 0 無し 1 減速用 2 主
var chute_open := 0.0
var splashed := false
var landed_t := 0.0
var hydro := CraftHydro.new()     # 海から受ける力
var _trim := 0.0                  # 海の上: 燃料を前後に動かして出す、機首を上げる力 (-1〜1)
var standing := false              # 海から打ち上げるために、機体を立てている (その間は噴射しない)
var _dry_t := 9.0                 # 水から離れてからの時間 [s]
var _wfx: CraftWaterFx
var rcs_cmd := Vector3.ZERO      # 姿勢制御の噴射の強さ (機体の座標のモーメント、-1〜1)
var pad := {}                    # 発射台 {lat, lon, r, y}
var debris: Array = []
## ほかの天体の地面 (BodyTerrain)。岩の天体に降りるときに使う
var ground: BodyTerrain
## 地面を通り抜けて、岩の天体の中へも入る
var ghost := false
var _rest := []                  # 降りて止まっている所 [緯度, 経度, 高さ]
var slide := Vector3.ZERO          # 姿勢スラスターでの平行移動の操作 (機体の座標、-1〜1)
var nudge := Vector3.ZERO          # 自動の入港・操艦が求める加速度 (世界の座標)
var slid := Vector3.ZERO           # 実際に出している加速度 (機体の座標、噴射の見た目)
var pushed := Vector3.ZERO         # 重力のほかの力で変わった速さの合計 (世界の座標)。同じ軌道を回る物から見た動き
var health := 1.0                # 機関の働き (演習で傷むと下がる)

var _mass := 1.0
var _cg := 0.0                   # 節の原点にしている重心 (モデルの座標の z)
var _cxy := Vector3.ZERO         # 同じく x と y (重心を決めてある機体だけ)
var _push := Vector3.ZERO        # 主エンジンの推力の中心の、重心からのずれ (エンジンの出力差では消せない分)
var _hold := Basis.IDENTITY
var _holding := false
var _ignite_at := -1.0
var _part_at := -1.0
var _extras_left: Array = []
var _was_ground := false
var _coast_auto := false


func _init(s: AircraftSpec = null) -> void:
	Solar.setup()
	super(s)
	if s == null:
		return
	rs = s.rocket
	_extras_left = rs.extras.duplicate()
	prop = rs.stages[0].prop


func _ready() -> void:
	super()
	compress.resize(0)


func set_visual(n: Node3D) -> void:
	add_child(n)
	n.name = "Visual"
	if not rs.silos.is_empty():
		var s := Silos.build(rs.silos)
		s.name = "Silos"
		add_child(s)
	_recenter(true)


func alt() -> float:
	return height_now


static func density(h: float) -> float:
	return Solar.density(h) if Solar.away() else Airplane.density(h)


static func sound(h: float) -> float:
	return Solar.sound(h) if Solar.away() else Airplane.sound(h)


func wind_at(p: Vector3) -> Vector3:
	return Vector3.ZERO if Solar.away() else super(p)


## 地面のある天体の、大気や地面のそば (高さ [m] まで) か
func over_ground(h: float) -> bool:
	return Solar.away() and Solar.main.solid() and not ghost and height_now < h


func now() -> RocketSpec.Stage:
	return rs.stages[stage]


func next_stage() -> RocketSpec.Stage:
	return rs.stages[stage + 1] if stage + 1 < rs.stages.size() else null


func mass() -> float:
	var m := rs.mass_above(stage + 1) + now().dry + prop
	for e in _extras_left:
		m += e.mass
	return m


## 今の段と、その上に載っている物の重心 (モデルの座標の z)
func cg_z() -> float:
	if rs.cog.size() == 3:
		return rs.cog[2]
	var m := 0.0
	var s := 0.0
	for i in range(stage, rs.stages.size()):
		var t := rs.stages[i]
		var k := t.dry + (prop if i == stage else t.prop)
		m += k
		s += k * 0.5 * (t.z0 + t.z1)
	return s / maxf(m, 1.0)


func active_length() -> float:
	return now().z1 - rs.nose if stage == 0 else now().z1 - rs.stages[-1].z0


## 重心を原点に取り直し、今の段のエンジン・炎を作り直す
func _recenter(first := false) -> void:
	var z := cg_z()
	var d := z - _cg
	_cg = z
	var vis := get_node_or_null("Visual") as Node3D
	if first and rs.cog.size() == 3:
		_cxy = Vector3(rs.cog[0], rs.cog[1], 0.0)
	if vis:
		vis.position.z -= d
		if first:
			vis.position -= _cxy
	var silos := get_node_or_null("Silos") as Node3D
	if silos:
		silos.position = -_cxy - Vector3(0, 0, z)
	if not first:
		global_position += global_basis.z * d
	var s := now()
	spec.engines.clear()
	for n: Dictionary in s.nozzles:
		spec.engines.append(_motor(n, s.thrust * float(n.get("share", 1.0 / s.nozzles.size())), s.plume, int(n.get("group", 1)), s.tint))
	for n: Dictionary in s.retros:
		spec.engines.append(_motor(n, s.retro / s.retros.size(), 1.6, 4, Color(0, 0, 0, 0)))
	_push = _off_axis()
	group_on = [true, true, true, true, false]
	spec.length = active_length()
	for c in [extras, fx]:
		if c:
			c.queue_free()
	extras = null
	if not spec.engines.is_empty():
		extras = PlaneExtras.new()
		add_child(extras)
		extras.setup(spec)
	fx = PlaneFx.new()
	add_child(fx)
	fx.setup(self, GraphicsQuality.value("spray"))
	var jets := get_node_or_null("Rcs") as RcsFx
	if jets:
		jets.free()
	jets = RcsFx.new()
	jets.name = "Rcs"
	add_child(jets)
	jets.setup(s.rcs, _cg)
	jets.position = -_cxy
	_mass = mass()
	reset_physics_interpolation()


func _motor(n: Dictionary, thrust: float, plume: float, group: int, tint: Color) -> AircraftSpec.Motor:
	var e := AircraftSpec.Motor.new()
	e.pos = (n.pos as Vector3) - Vector3(0, 0, _cg) - _cxy
	e.dir = n.get("dir", Vector3.FORWARD)
	e.thrust = thrust
	e.kind = Power_ROCKET
	e.plume_w = float(n.r) * 2.0
	e.plume_len = plume
	e.group = group
	e.tint = tint
	if n.get("type", "") == "nuclear":
		e.tint = RocketBuilder.NUCLEAR
		e.plume_len *= 1.2
	return e


## 主エンジンが重心を囲んでいれば、出力差で釣り合わせられる。囲んでいなければ、いちばん近い所までの差が残る
func _off_axis() -> Vector3:
	if rs.cog.is_empty() or now().nozzles.is_empty():
		return Vector3.ZERO
	var bb := AABB(now().nozzles[0].pos, Vector3.ZERO)
	for n: Dictionary in now().nozzles:
		bb = bb.expand(n.pos)
	var g := RocketBuilder.vec(rs.cog)
	var p := g.clamp(bb.position, bb.end) - g
	return Vector3(p.x, p.y, 0.0)


const Power_ROCKET := AircraftSpec.Power.ROCKET


# ---------------------------------------------------------------- 置く

## 発射台に立てる。head: 機体の上 (背中) を向ける方位 [rad]
func place_on_pad(p: Vector3, y: float, head := PI * 0.5) -> void:
	_start()
	var f := Vector3(sin(head), 0.0, -cos(head))
	# 機首 (-Z) を真上、背中 (+Y) を f の反対へ。f の方へ倒れていくと、背中が上になる
	var b := Basis(f.cross(Vector3.UP), -f, Vector3.DOWN)
	global_transform = Transform3D(b, Vector3(p.x, y + rs.tail - _cg, p.z))
	clamped = true
	on_ground = true
	height_now = global_position.y
	_hold = b
	_holding = true
	reset_physics_interpolation()


## 円い軌道に置く。azimuth: 進む方位 [度]
func place_in_orbit(lat: float, lon: float, h: float, azimuth := 90.0) -> void:
	_start()
	orbit.ang = Solar.spin_angle(Solar.main)
	var a := deg_to_rad(azimuth)
	orbit.set_local(lat, lon, h, Vector3.ZERO)
	var d := Vector3(sin(a), 0.0, -cos(a)) * Orbit.circular(h)
	var f := orbit.frame() * d
	orbit.vx = f.x
	orbit.vy = f.y
	orbit.vz = f.z
	high = true
	met = 0.0
	height_now = h
	agl = 1.0e9
	_hold = Basis.looking_at(d.normalized(), Vector3.UP)
	_holding = true
	global_basis = _hold
	_from_orbit()
	reset_physics_interpolation()


## 今の中心の天体の、地面 (ガスの天体なら雲の上) に置く
func place_on_body(lat: float, lon: float, h: float) -> void:
	_start()
	orbit.ang = Solar.spin_angle(Solar.main)
	orbit.set_local(lat, lon, h, Vector3.ZERO)
	high = true
	met = 0.0
	height_now = h
	# 機首を上に、背中を西へ (発射台と同じ向き)
	global_basis = Basis(Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(0, -1, 0))
	_hold = global_basis
	_holding = true
	_from_orbit()
	reset_physics_interpolation()


## 覚えておいた状態から (FlightMemory)
func restore(d: Dictionary) -> void:
	_start()
	while stage < mini(int(d.get("stage", 0)), rs.stages.size() - 1):
		_drop(false)
	# 燃料の種類が変わっていたら (原子力になる前の 3 号など)、満タンから
	if is_equal_approx(float(d.get("isp", now().isp if now().isp < 1.0e5 else 0.0)), now().isp):
		prop = float(d.get("prop", prop))
	else:
		prop = now().prop
	if int(d.get("stage", 0)) > 0 or float(d.get("met", 0.0)) > 200.0:
		_shed_extras(true)
	met = float(d.get("met", 0.0))
	Solar.use(Solar.by.get(d.get("body", "earth"), Solar.body("earth")))
	var o: Array = d.orbit
	orbit.x = o[0]; orbit.y = o[1]; orbit.z = o[2]
	orbit.vx = o[3]; orbit.vy = o[4]; orbit.vz = o[5]
	orbit.ang = o[6]
	# 閉じている間に進んだ自転の分だけ回して、同じ所の上に
	var la := orbit.lat()
	var lo := orbit.lon()
	var gv := orbit.ground_velocity()
	orbit.ang = Solar.spin_angle(Solar.main)
	orbit.set_local(la, lo, orbit.alt(), gv)
	high = true
	global_basis = d.basis
	if global_basis.determinant() < 0.0:      # 月面などからの出発で、左右が裏返しのまま覚えていた飛行
		global_basis = Basis(-global_basis.x, global_basis.y, global_basis.z)
	_hold = global_basis
	_holding = true
	_from_orbit()
	reset_physics_interpolation()


func save_state() -> Dictionary:
	return {"stage": stage, "prop": prop, "isp": now().isp, "met": met, "basis": global_basis,
		"body": Solar.main.id, "orbit": [orbit.x, orbit.y, orbit.z, orbit.vx, orbit.vy, orbit.vz, orbit.ang]}


func _start() -> void:
	_reset()
	lit = false
	retro = false
	clamped = false
	high = false
	splashed = false
	_rest = []
	aim = Aim.MANUAL
	aim_up = Vector3.ZERO
	met = -1.0
	warp = 1.0
	flaps = 0.0
	flap_pos = 0.0


# ---------------------------------------------------------------- 操作

func ignite() -> void:
	if wrecked:
		return
	if now().thrust <= 0.0:
		message.emit("この段にはエンジンがありません")
		return
	if prop <= 0.0 and not rs.endless:
		message.emit("燃料がありません。次の段を切り離してください")
		return
	set_warp(1.0)
	retro = false
	lit = true
	stage_t = 0.0
	throttle = maxf(throttle, 1.0 if now().min_throttle >= 1.0 or throttle < 0.05 else throttle)
	if met < 0.0:
		message.emit("点火しました。推力が上がると発射台が放します")


func cutoff() -> void:
	lit = false
	retro = false


func toggle_engine() -> void:
	if lit or retro:
		cutoff()
	else:
		ignite()


func toggle_retro() -> void:
	if now().retro <= 0.0:
		message.emit("この機体には逆噴射がありません")
		return
	retro = not retro
	lit = false
	if retro:
		set_warp(1.0)
		throttle = maxf(throttle, 0.5)


## 今の段を切り離す
func separate() -> void:
	if next_stage() == null:
		message.emit("もう切り離す段はありません")
		return
	if clamped:
		message.emit("発射台の上では切り離せません")
		return
	_drop(true)


func set_aim(m: int) -> void:
	aim = m
	aim_up = Vector3.ZERO
	_hold = global_basis
	_holding = true


func next_warp(d: int) -> void:
	var i := WARPS.find(warp)
	_coast_auto = false
	set_warp(WARPS[clampi(maxi(i, 0) + d, 0, WARPS.size() - 1)], true)


func set_warp(w: float, tell := false) -> void:
	if w > 4.0 and not can_warp():
		if tell:
			message.emit("時間を 4 倍より速くできるのは、噴射を止めて高さ %s より上にいるときだけです" % RocketHud.dist(warp_floor()))
		w = 4.0
	if w > 1.0 and (clamped or landed()):
		w = 1.0
	warp = w


## 早送りできる高さの下限 [m]
func warp_floor() -> float:
	return maxf(Solar.main.top(), minf(Solar.main.r * 0.02, 20000.0)) if Solar.away() else 110000.0


func can_warp() -> bool:
	return high and height_now > warp_floor() and not lit and not retro and spool < 0.02


func landed() -> bool:
	return on_ground or splashed


func _drop(show: bool) -> void:
	var s := now()
	var vis := get_node_or_null("Visual") as Node3D
	var gone: Array[Node3D] = []
	if vis:
		for nm in s.nodes:
			var c := vis.find_child(nm, true, false) as Node3D
			if c:
				gone.append(c)
	if show and not gone.is_empty() and is_inside_tree():
		var o := orbit.copy()
		if not high:
			var ll := Geo.to_latlon(global_position)
			o.ang = Solar.spin_angle(Solar.main)
			o.set_local(ll.x, ll.y, height_now, linear_velocity)
		var mid := Vector3(0, 0, 0.5 * (s.z0 + s.z1) - _cg)
		var d := RocketDebris.new()
		d.start(self, o, gone, mid, s.z1 - s.z0, 3.0 if not s.capsule else 1.0)
		get_parent().add_child(d)
		debris.append(d)
	else:
		for c in gone:
			c.queue_free()
	stage += 1
	prop = now().prop
	lit = false
	retro = false
	spool = 0.0
	stage_t = 0.0
	if vis:
		for nm in now().nodes:
			var c := vis.find_child(nm, true, false) as Node3D
			if c:
				c.visible = true
	_recenter()
	staged.emit(s.name)
	if show:
		message.emit("%s を切り離しました" % s.name)


func _shed_extras(all := false) -> void:
	for e: Dictionary in _extras_left.duplicate():
		if not all and (stage < int(e.stage) or stage == int(e.stage) and stage_t < float(e.after)):
			continue
		_extras_left.erase(e)
		var vis := get_node_or_null("Visual") as Node3D
		var c: Node3D = vis.find_child(e.node, true, false) if vis else null
		if c and is_inside_tree() and not all:
			var d := RocketDebris.new()
			d.start(self, orbit.copy(), [c] as Array[Node3D], Vector3(0, 0, float(e.z) - _cg), 10.0, -45.0)
			get_parent().add_child(d)
			debris.append(d)
			message.emit("%s を切り離しました" % e.name)
		elif c:
			c.queue_free()


# ---------------------------------------------------------------- 進める

func step(dt: float) -> void:
	if spec == null or rs == null or is_queued_for_deletion():      # 入れ替えた前の船は、もう動かさない
		return
	if autopilot is TripPilot and autopilot.flying():
		autopilot.fly(self, dt)
		return
	if warp > 4.0 and not can_warp():
		warp = 1.0
	if warp > 4.0:
		var t := dt * warp
		if autopilot:
			t = minf(t, maxf(autopilot.until, dt))
		_coast(t)
		if autopilot:
			autopilot.step(self, t)
		return
	for i in maxi(int(warp), 1):
		if autopilot:
			autopilot.step(self, dt)
		_sub(dt)


## 噴射も空気も無い間を、大きな刻みで進める
func _coast(t: float) -> void:
	met += t
	elapsed += t
	Solar.t += t
	stage_t += t
	var la := deg_to_rad(orbit.lat())
	var az := deg_to_rad(orbit.lon()) + orbit.ang
	orbit.coast(t)
	_turn(la, az)
	_check_body()
	angular_velocity = Vector3.ZERO
	rcs_cmd = Vector3.ZERO
	if aim != Aim.MANUAL and not (autopilot is TripPilot and autopilot.flying()):
		global_basis = _target()
		_hold = global_basis
	_from_orbit()
	accel_g = 0.0
	q_dyn = 0.0
	spool = 0.0


## 宇宙で、機体の向きの計算を省いて t 秒噴射する (TripPilot)。acc: 噴射の加速 (世界の座標)
func burn(t: float, acc: Vector3) -> void:
	met = maxf(met, 0.0) + t
	elapsed += t
	Solar.t += t
	stage_t += t
	var s := now()
	var f := acc.length() * _mass
	if not rs.endless and s.isp > 0.0:
		prop = maxf(prop - f / (s.isp * RocketSpec.G0) * t, 0.0)
	lit = true
	retro = false
	spool = clampf(f / maxf(s.thrust, 1.0), 0.05, 1.0)
	throttle = spool
	accel_g = acc.length() / G
	angular_velocity = Vector3.ZERO
	rcs_cmd = Vector3.ZERO
	var la := deg_to_rad(orbit.lat())
	var az := deg_to_rad(orbit.lon()) + orbit.ang
	orbit.step(t, acc)
	pushed += acc * t
	_turn(la, az)
	_from_orbit()
	_check_body()
	_mass = mass()


func _sub(dt: float) -> void:
	stage_t += dt
	if met >= 0.0:
		met += dt
		elapsed += dt
	Solar.t += dt
	_auto_parts()
	_engine(dt)
	_mass = mass()
	_look()
	if clamped:
		_on_pad(dt)
		return
	var b := global_basis
	var thrust := _thrust_now()
	var f: Vector3 = b.z * (-thrust[0] + thrust[1])
	var air := _air(b)
	f += air[0]
	f += b * _slide(b) * _mass
	var sea := _swim(dt)
	f += sea[0]
	accel_g = f.length() / (_mass * G)
	load_factor = accel_g
	var turn: Vector3 = air[1] + b * _push.cross(Vector3(0, 0, -thrust[0]))
	var m: Vector3 = _control_torque(dt, b, thrust[0], turn) + turn + sea[1]
	var I := _inertia()
	if not high:
		var n := maxi(ceili(dt * HZ - 0.01), 1)
		for i in n:
			_low(f, m, I, dt / n)
		if height_now > HIGH_ON:
			var ll := Geo.to_latlon(global_position)
			orbit.ang = Solar.spin_angle(Solar.main)
			orbit.set_local(ll.x, ll.y, global_position.y, linear_velocity)
			high = true
	elif _resting(dt, thrust[0]):
		return
	else:
		if over_ground(40000.0) and (agl < 60.0 or linear_velocity.y * -0.2 > agl):
			var c := _touch(dt)
			f += c[0]
			m += c[1]
		var la := deg_to_rad(orbit.lat())
		var az := deg_to_rad(orbit.lon()) + orbit.ang
		orbit.step(dt, f / _mass)
		pushed += f / _mass * dt
		_spin(m, I, dt)
		_turn(la, az)
		_from_orbit()
		_check_body()
		if height_now < HIGH_OFF and not in_space:
			high = false
	if not global_position.is_finite() or not linear_velocity.is_finite():
		push_warning("ロケットの計算が壊れたので止めました")
		cutoff()
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1000, 0))
		high = false


## 地面に降りて止まったら、その場所に留める (力の計算の細かな揺れで動かないように)
func _resting(dt: float, thrust: float) -> bool:
	if not Solar.away():
		return false
	if _rest.is_empty():
		if on_ground and not lit and stage_t > 1.0 and linear_velocity.length() < 0.15 and angular_velocity.length() < 0.02:
			_rest = [orbit.lat(), orbit.lon(), orbit.alt()]
		else:
			return false
	if thrust > _mass * Orbit.gravity(0.0) * 0.5 or ghost:
		_rest = []
		return false
	orbit.ang += Orbit.OMEGA * dt
	orbit.set_local(_rest[0], _rest[1], _rest[2], Vector3.ZERO)
	angular_velocity = Vector3.ZERO
	_from_orbit()
	_check_body()
	accel_g = Orbit.gravity(0.0) / G
	return true


## 重力の中心にする天体を選び直す
func _check_body() -> void:
	if not in_space:
		return
	var b := Solar.dominant(Solar.ship(orbit))
	if b != Solar.main:
		_rebody(Solar.switch_to(orbit, b))
		_from_orbit()


## 世界の座標の向きが r だけ回った
func _rebody(r: Basis) -> void:
	global_basis = (r * global_basis).orthonormalized()
	_hold = (r * _hold).orthonormalized()
	angular_velocity = r * angular_velocity
	aim_dir = r * aim_dir
	aim_up = r * aim_up
	_rest = []
	for d in debris:
		if is_instance_valid(d):
			d.queue_free()
	debris.clear()
	body_changed.emit(r)
	reset_physics_interpolation()


## 世界の座標の向きは、進むと地球の丸みと自転のぶん回る。回らない機体はその逆に回って見える
func _turn(la: float, az: float) -> void:
	var t := -Orbit.turned(la, az, deg_to_rad(orbit.lat()), deg_to_rad(orbit.lon()) + orbit.ang)
	var a := t.length()
	if a < 1.0e-12:
		return
	var r := Basis(t / a, a)
	global_basis = (r * global_basis).orthonormalized()
	_hold = (r * _hold).orthonormalized()
	angular_velocity = r * angular_velocity


func _from_orbit() -> void:
	height_now = orbit.alt()
	linear_velocity = orbit.ground_velocity()
	var want := Solar.away() or height_now > (SPACE_OFF if in_space else SPACE_ON)
	if want != in_space:
		in_space = want
		space_changed.emit(want)
	var la := clampf(orbit.lat(), -89.8, 89.8)
	if in_space:
		Geo.origin_lat = la
		Geo.origin_lon = orbit.lon()
		global_position = Vector3.ZERO
	else:
		var p := Geo.to_world(la, orbit.lon())
		p.y = height_now
		global_position = p


func _spin(m: Vector3, I: Vector3, h: float) -> void:
	var b := global_basis
	var w := b.inverse() * angular_velocity
	w += (b.inverse() * m - w.cross(I * w)) / I * h
	angular_velocity = b * w.limit_length(3.0)
	var a := angular_velocity.length()
	if a > 1.0e-7:
		global_basis = (Basis(angular_velocity / a, a * h) * b).orthonormalized()


func _low(f: Vector3, m: Vector3, I: Vector3, h: float) -> void:
	var y := global_position.y
	var r := Orbit.R + y
	var v := linear_velocity
	var g := -Orbit.gravity(y)
	# 地球の丸み (進むと「下」の向きが変わる) と自転 (コリオリの力)
	var la := deg_to_rad(Geo.origin_lat)
	var o := Vector3(0.0, sin(la), -cos(la)) * Orbit.OMEGA
	var a := f / _mass + Vector3(-v.x * v.y / r, g + (v.x * v.x + v.z * v.z) / r, -v.z * v.y / r) - 2.0 * o.cross(v)
	var M := m
	if agl < 60.0 or v.y * -0.2 > agl:
		var c := _touch(h)
		a += c[0] / _mass
		M += c[1]
	linear_velocity += a * h
	global_position += linear_velocity * h
	_spin(M, I, h)
	height_now = global_position.y


func _inertia() -> Vector3:
	if rs.inertia > 0.0:
		var h := rs.hull.size * 0.5
		return (_mass * rs.inertia / 5.0 * Vector3(h.y * h.y + h.z * h.z, h.x * h.x + h.z * h.z, h.x * h.x + h.y * h.y)).max(Vector3.ONE)
	var L := active_length()
	var r := now().r
	var t := _mass * (L * L / 12.0 + r * r * 0.25) * 0.8
	return Vector3(t, t, _mass * r * r * 0.5)


## 姿勢スラスター (重力場機関の艦は場) で、機体の座標の向き d へ動ける加速度 [m/s²]
func slide_most(d: Vector3) -> float:
	if not rs.gravity.is_empty():
		return clampf(float(rs.gravity.accel) * 0.2, 0.5, 8.0)
	var s := now()
	var f := 0.0
	for n: Dictionary in s.rcs:
		f += float(n.get("t", 0.0)) * maxf((n.dir as Vector3).dot(-d), 0.0)
	if s.rcs_torque == Vector3.ZERO:
		f = maxf(f, _mass * s.rcs_accel * active_length() / 12.0)
	return clampf(f / _mass, 0.05, 5.0)


func _slide(b: Basis) -> Vector3:
	slid = Vector3.ZERO
	if height_now < 60000.0 or wrecked:
		return slid
	var a := b.inverse() * nudge
	for i in 3:
		var d := Vector3.ZERO
		d[i] = signf(slide[i] if slide[i] != 0.0 else a[i])
		if d[i] != 0.0:
			slid[i] = slide[i] * slide_most(d) if slide[i] != 0.0 else d[i] * minf(absf(a[i]), slide_most(d))
	return slid


## [前へ押す推力, 逆噴射] [N]
func _thrust_now() -> Array:
	var s := now()
	if retro:
		return [0.0, _capped(s.retro * spool)]
	var k := 1.0
	if not group_on[2] and not s.nozzles.is_empty():
		k = 1.0 - float(s.nozzles.filter(func(n): return int(n.get("group", 1)) == 2).size()) / s.nozzles.size()
	var p := minf(pow(density(height_now) / RHO0, 1.19), 1.0) if height_now < 90000.0 else 0.0
	return [_capped(lerpf(s.thrust, s.thrust_sl, p) * spool * k), 0.0]


## 設定した加速の上限と、手で操縦しているときの速さの上限 (低い所だけ。軌道では効かない) に収める
func _capped(t: float) -> float:
	t *= 0.4 + 0.6 * health
	if rs.acap > 0.0:
		t = minf(t, rs.acap * _mass)
	if rs.vcap > 0.0 and autopilot == null and height_now < 100000.0 and not (high and Solar.away()) and linear_velocity.length() > rs.vcap:
		var d := global_basis.z * (1.0 if retro else -1.0)
		if linear_velocity.dot(d) > 0.0:
			t = 0.0
	return t


func full_thrust() -> float:
	var s := now()
	var p := minf(pow(density(height_now) / RHO0, 1.19), 1.0) if height_now < 90000.0 else 0.0
	return lerpf(s.thrust, s.thrust_sl, p)


func _engine(dt: float) -> void:
	var s := now()
	var want := 0.0
	if (lit or retro) and not wrecked and not standing:
		want = (1.0 if throttle > 0.05 else 0.0) if s.min_throttle >= 1.0 else maxf(throttle, s.min_throttle if throttle > 0.02 else 0.0)
	group_on[1] = not retro
	group_on[2] = not retro and group_on[2]
	group_on[4] = retro
	spool = lerpf(spool, want, 1.0 - exp(-dt / (0.35 if want < spool else (0.7 if met < 0.0 else 0.4))))
	if spool < 0.002:
		spool = 0.0
	if not rs.endless and s.thrust > 0.0 and not retro and spool > 0.0:
		var k := 1.0
		if not group_on[2]:
			k = 1.0 - 1.0 / maxf(s.nozzles.size(), 1)
		prop -= s.flow() * spool * k * dt
		if prop <= 0.0:
			prop = 0.0
			if lit:
				lit = false
				_part_at = stage_t + 1.2
				message.emit("%s の燃料がなくなりました" % s.name)
	if s.cut_g > 0.0 and group_on[2] and accel_g > s.cut_g and lit and not retro:
		group_on[2] = false
		message.emit("中央のエンジンを止めました（加速を抑えるため）")


func _auto_parts() -> void:
	_shed_extras()
	if _part_at > 0.0 and stage_t > _part_at:
		_part_at = -1.0
		if auto_stage and next_stage() and next_stage().thrust > 0.0 and prop <= 0.0:
			_drop(true)
			_ignite_at = 1.6
	if _ignite_at > 0.0 and stage_t > _ignite_at:
		_ignite_at = -1.0
		ignite()
	if now().capsule and not wrecked and density(height_now) > PlaneFx.NO_AIR:
		var v := linear_velocity.length()
		if chute == 0 and height_now < 7300.0 and linear_velocity.y < -20.0 and v < 320.0:
			chute = 1
			chute_open = 0.0
			message.emit("減速用のパラシュートを開きました")
		elif chute == 1 and height_now - ground_h < 3200.0:
			chute = 2
			chute_open = 0.0
			message.emit("主パラシュートを開きました")
	chute_open = move_toward(chute_open, 1.0, 0.004)


func _on_pad(_dt: float) -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	accel_g = 1.0
	if pad.has("node") and is_instance_valid(pad.node):
		var y: float = pad.node.top() + rs.tail - _cg
		if absf(y - global_position.y) > 0.01:
			global_position.y = y
			reset_physics_interpolation()
	height_now = global_position.y
	if lit and spool > 0.93:
		if _thrust_now()[0] > _mass * G * 1.02:
			clamped = false
			on_ground = false
			met = 0.0
			_hold = global_basis
			_holding = true
			message.emit("発射！")
		elif stage_t > 6.0:
			cutoff()
			message.emit("推力が足りないので持ち上がりません")


## 高さ・速さなど、計器と案内に使う量
func _look() -> void:
	var va := linear_velocity - (Vector3.ZERO if height_now > 30000.0 else wind_at(global_position))
	airspeed = va.length()
	var rho := density(height_now)
	q_dyn = 0.5 * rho * airspeed * airspeed if height_now < 200000.0 else 0.0
	ias = sqrt(2.0 * q_dyn / RHO0)
	# よどみ点の加熱 (Sutton & Graves) と、放射で釣り合う温度
	var flux := 1.7415e-4 * sqrt(rho / maxf(now().r, 0.5)) * pow(airspeed, 3.0) if airspeed > 1000.0 and height_now < 200000.0 else 0.0
	var to := pow(flux / (0.85 * 5.67e-8) + pow(288.0, 4.0), 0.25) - 273.0
	heat = lerpf(heat, to, 0.02)
	if height_now > 30000.0 or Solar.away() and not over_ground(INF):
		ground_h = 0.0
		over_water = false
		agl = height_now if not Solar.away() else 1.0e9
		return
	var sf := _surface(global_position)
	ground_h = sf[0]
	over_water = sf[1] == 1
	agl = maxf(global_position.y - ground_h - (now().z1 - _cg) * maxf(-global_basis.z.y, 0.0), 0.0)
	if in_space:
		ground_h += height_now


func _surface(p: Vector3) -> Array:
	if Solar.away():
		# 世界の原点は宇宙船に付いているので、宇宙船の高さからの差で返す
		if not over_ground(INF) or ground == null or ground.body != Solar.main:
			return [-INF, 0, Vector3.UP, false]
		return [ground.under(orbit, p), 0, Vector3.UP, false]
	if pad.has("node") and is_instance_valid(pad.node):
		var o: Vector3 = pad.node.global_position
		if Vector2(p.x - o.x, p.z - o.z).length() < float(pad.r):
			return [pad.node.top(), 0, Vector3.ZERO, false]
	return super(p)


## 空気の力 [力, 重心まわりのモーメント] (世界の座標)
func _air(b: Basis) -> Array:
	if q_dyn < 0.01 and not (Solar.away() and density(height_now) > 1.0):
		return [Vector3.ZERO, Vector3.ZERO]
	var s := now()
	var va := linear_velocity - (Vector3.ZERO if height_now > 30000.0 else wind_at(global_position))
	var v := va.length()
	var vb := b.inverse() * va
	var rho := density(height_now)
	var A := PI * s.r * s.r
	var ma := v / sound(height_now)
	var k := 0.5 * rho
	var F := Vector3.ZERO
	var M := Vector3.ZERO
	var L := active_length()
	if s.capsule:
		F = -vb * v * k * A * 1.3
		# 少し傾いて飛び、機体の上の向きへ揚力が出る (揚抗比 0.3)
		var n := vb / maxf(v, 0.01)
		var up := (Vector3.UP - n * n.y)
		F += up * (q_dyn * A * 0.39) * clampf((ma - 1.0) * 2.0, 0.0, 1.0)
		if chute > 0:
			var area := (45.0 if chute == 1 else 1400.0) * (chute_open * chute_open if chute == 2 else chute_open) + (45.0 if chute == 2 else 0.0)
			F -= vb * v * k * area
	else:
		var cd := 0.26 + 0.24 * smoothstep(0.8, 1.05, ma) - 0.2 * smoothstep(1.2, 4.0, ma)
		if vb.z > 0.0:
			cd = 0.95
		var side := 2.0 * s.r * L
		var vl := Vector3(vb.x, vb.y, 0.0)
		F = Vector3(0, 0, -vb.z * v * k * A * cd)
		var fl := -vl * (v * k * A * 2.0 + vl.length() * k * side * 1.1)
		F += fl
		# 風圧の中心: 胴体は先端の側に、フィンや後ろの太い所があれば後ろに
		M = Vector3(0, 0, 0.04 * L).cross(fl)
		if rs.vertical_landing:
			# 立って降りる機体は、腹から大気に入る。そのときの釣り合いは取ってある (機体の中の燃料を動かす) とみなす
			M *= 1.0 - 0.9 * smoothstep(0.25, 0.6, vl.length() / maxf(v, 1.0))
	var w := b.inverse() * angular_velocity
	M -= w * (k * v * L * L * L * s.r * 0.15)
	var out := b * F
	if rho > 1.0 and Solar.away():
		out.y += minf(rho * A * L * Orbit.gravity(height_now), _mass * 20.0 * G)      # 濃いガスの中では浮く
	return [out.limit_length(_mass * 60.0 * G), b * M]


# ---------------------------------------------------------------- 姿勢

## 今のねらいの姿勢
func _target() -> Basis:
	var b := global_basis
	var d := -b.z
	var vi := orbit.inertial_velocity() if high else linear_velocity
	var v := linear_velocity if height_now < 100000.0 else vi
	match aim:
		Aim.PROGRADE: d = v
		Aim.RETROGRADE: d = -v
		Aim.UP: d = Vector3.UP
		Aim.DOWN: d = Vector3.DOWN
		Aim.NORMAL: d = Vector3.UP.cross(vi)
		Aim.ANTINORMAL: d = vi.cross(Vector3.UP)
		Aim.PILOT: d = aim_dir
		_: return _hold
	if d.length() < 1.0:
		if aim != Aim.PILOT and aim != Aim.UP and aim != Aim.DOWN or d.length() < 0.1:
			return _hold
	d = d.normalized()
	if aim_up != Vector3.ZERO and absf(aim_up.normalized().dot(d)) < 0.98:
		return Basis.looking_at(d, aim_up)
	# 機首だけ向け、ロールは今のまま
	var n := -b.z
	var c := n.cross(d)
	if c.length() < 1.0e-5:
		return b if n.dot(d) > 0.0 else Basis(b.x, PI) * b
	return Basis(c.normalized(), n.angle_to(d)) * b


func _control_torque(dt: float, b: Basis, thrust: float, air: Vector3) -> Vector3:
	rcs_cmd = Vector3.ZERO
	if wrecked or on_ground and not lit:
		return Vector3.ZERO
	if splashed and (standing or aim == Aim.MANUAL or not lit and not retro) and stick.length() < 0.03 and absf(pedal) < 0.03:
		_holding = false      # 波に任せる
		return Vector3.ZERO
	if chute > 0:
		# 傘にぶら下がる: 底を下に
		aim = Aim.PILOT
		aim_dir = -linear_velocity.normalized() if linear_velocity.length() > 1.0 else Vector3.UP
	var s := now()
	var I := _inertia()
	var bi := b.inverse()
	var w := bi * angular_velocity
	var arm := maxf(s.z1 - cg_z(), 1.0)
	var rot := s.nozzles.size() > 1
	var gim := thrust * sin(s.gimbal)
	var part := (s.rcs_torque if s.rcs_torque != Vector3.ZERO else I * s.rcs_accel) + Vector3.ONE * rs.gyro
	var most := Vector3(gim * arm, gim * arm, gim * s.r * 0.6 if rot else 0.0) + part * (6.0 if chute > 0 else 1.0)
	var amax := most / I
	var rmax := 0.05 if _mass > 1.0e6 else 0.1 if _mass > 2.0e5 else 0.22
	if rs.wmax > 0.0:
		rmax = rs.wmax
	var want := Vector3.ZERO
	var free := aim == Aim.MANUAL and (stick.length() > 0.03 or absf(pedal) > 0.03)
	if free:
		want = Vector3(stick.y, -stick.x, -pedal) * rmax * (1.6 if rs.wmax <= 0.0 else 1.0)
		if splashed and absf(b.z.y) < 0.7:
			# 寝かせて浮いているときは、機体がどちらへ転がっていても、左右は水面の上で曲がる
			want = bi * ((-b.z).cross(Vector3.UP).normalized() * stick.y - Vector3.UP * stick.x) * rmax * (1.6 if rs.wmax <= 0.0 else 1.0)
			want.z = -pedal * rmax
		_hold = b
		_holding = false
	else:
		if not _holding:
			_hold = Basis(angular_velocity.normalized(), angular_velocity.length() * 0.6) * b if angular_velocity.length() > 1.0e-4 else b
			_holding = true
		var q := Quaternion((_target() * bi).orthonormalized())
		if q.w < 0.0:
			q = -q
		var e := bi * (Vector3(q.x, q.y, q.z) * 2.0)
		for i in 3:
			var x := absf(e[i])
			want[i] = signf(e[i]) * minf(minf(x * 0.8, sqrt(amax[i] * x)), rmax)
	var acc := (want - w) * 2.5
	var ff := bi * air
	var t := I * acc - ff
	for i in 3:
		t[i] = clampf(t[i], -most[i], most[i])
	if thrust < 1.0 or not rot:
		for i in 3:
			if thrust < 1.0 or i == 2:
				# ジャイロで足りる分は、噴射しない
				rcs_cmd[i] = clampf((t[i] - clampf(t[i], -rs.gyro, rs.gyro)) / maxf(part[i], 1.0) * 1.6, -1.0, 1.0)
				if absf(rcs_cmd[i]) < 0.06:
					rcs_cmd[i] = 0.0
	return b * t


# ---------------------------------------------------------------- 接地

func _touch(h: float) -> Array:
	var b := global_basis
	var F := Vector3.ZERO
	var M := Vector3.ZERO
	var s := now()
	var r := rs.stand_r if stage == 0 else s.r
	var pts: Array[Vector3] = []
	for k in 6:
		pts.append(Vector3(cos(TAU * k / 6.0) * r, sin(TAU * k / 6.0) * r, s.z1 - _cg))
	var legs := pts.size()
	pts.append(Vector3(0, 0, (rs.stages[-1].z0 if stage > 0 else rs.nose) - _cg))
	var hit := false
	var kn := _mass * G / 0.12 / legs * 1.0
	var cn := 2.0 * sqrt(kn * _mass / legs) * 0.55
	for i in pts.size():
		var o := b * (pts[i] - _cxy)
		var p := global_position + o
		var sf := _surface(p)
		var pen: float = sf[0] - p.y
		if pen <= 0.0:
			continue
		var v := linear_velocity + angular_velocity.cross(o)
		if sf[1] == 1:
			continue      # 水の力は CraftHydro
		var down := -v.y
		if not hit and not on_ground and not splashed and _was_ground == false:
			if down > (12.0 if s.capsule else LEG_SPEED) or i >= legs and down > 5.0 or Vector2(v.x, v.z).length() > 12.0:
				_wreck(p, v.length(), "地面にぶつかって壊れました（毎秒 %d m）" % roundi(v.length()))
			elif met > 5.0:
				message.emit("着陸しました（毎秒 %.1f m）" % maxf(down, 0.0))
				chute = 0
		hit = true
		var n := maxf(kn * minf(pen, 0.6) - cn * v.y, 0.0)
		var side := Vector3(v.x, 0.0, v.z)
		var f := Vector3(0, n, 0) - side * minf(_mass / legs * 6.0, 0.8 * n / maxf(side.length(), 0.01))
		F += f
		M += o.cross(f)
	on_ground = hit and not splashed
	if hit:
		_was_ground = true
	elif agl > 3.0:
		_was_ground = false
	if hit and not lit and linear_velocity.length() < 0.05 and angular_velocity.length() < 0.01:
		angular_velocity *= 0.9
	return [F, M]


## 海: 船体の形から、浮力・波・抵抗を出す [力, モーメント]
func _swim(dt: float) -> Array:
	var none := [Vector3.ZERO, Vector3.ZERO]
	if high or Solar.away() or not over_water or global_position.y > 3000.0:
		_dry(dt)
		return none
	hydro.ask(self)
	var top := ocean.max_height() if ocean else 0.0
	if global_position.y - spec.length * 1.2 > top + 1.0:
		_dry(dt)
		return none
	if not hydro.ready():
		hydro.ask_now(self)
	var I := _inertia()
	# モデルの形から出る体積は、重さに足りないことがある。宇宙船は気密なので、沈まないだけの浮力はあるものとする
	var gain := maxf(1.3 * _mass / maxf(CraftHydro.RHO * hydro.volume, 1.0), 1.0)
	var out := hydro.force(ocean, global_transform, linear_velocity, angular_velocity, _mass, I, dt, gain)
	if hydro.share < (0.002 if on_water else 0.02):
		_dry(dt)
		return none
	_splash()
	if now().capsule:
		# カプセルは重心が低く、浮き袋もあるので、底を下にして浮く
		out[1] += (-global_basis.z).cross(Vector3.UP) * I.x * 1.5 - angular_velocity * I.x * 0.6
	elif wrecked:
		standing = false
	elif autopilot and autopilot.phase == RocketPilot.Phase.ASCENT:
		out[1] += _stand(out[1])
	else:
		standing = false
		if absf(global_basis.z.y) < 0.9:
			out[1] += _sea_trim(dt)
	return out


## 水に触れている。空から来たばかりなら、着水の知らせ (速すぎれば壊れる)
func _splash() -> void:
	if not on_water and _dry_t > 1.5:
		var v := linear_velocity
		if (-v.y > SPLASH_SPEED or v.length() > 150.0) and not wrecked:
			_wreck(global_position, v.length(), "海にぶつかって壊れました（毎秒 %d m）" % roundi(v.length()))
		elif met > 5.0 or met < 0.0 and stage_t > 1.0:
			message.emit("着水しました（毎秒 %.1f m）" % maxf(-v.y, 0.0))
		chute = 0
	_dry_t = 0.0
	on_water = true
	splashed = true


## 横になって浮いているとき: タンクの燃料を前後に動かして、機首が潜らないように少し上げておく
func _sea_trim(dt: float) -> Vector3:
	var f := -global_basis.z
	var side := f.cross(Vector3.UP).normalized()
	var up := asin(clampf(f.y, -1.0, 1.0))
	_trim = clampf(_trim + (clampf(0.05 + 0.4 * stick.y - up, -0.4, 0.4) * 0.6 - angular_velocity.dot(side) * 1.2) * dt, -1.0, 1.0)
	return side * (_trim * 0.12 * active_length() * _mass * G)


## 海に横たわった所からの打ち上げ: 尾部のタンクに海水を入れて機体を立ててから、点火する
## (海から打ち上げる計画だったシードラゴンと同じやり方)。sea: 水から受けているモーメント
func _stand(sea: Vector3) -> Vector3:
	var f := -global_basis.z
	if not standing and f.y < 0.8:
		standing = true
		message.emit("尾部のタンクに注水して、機体を立てます。立ったら点火します")
	elif standing and f.y > 0.985:
		standing = false
	var ax := f.cross(Vector3.UP)
	ax = ax.normalized() if ax.length() > 1.0e-3 else global_basis.x
	var want := ax * minf(f.angle_to(Vector3.UP) * 0.5, 0.1)
	var M := (want - angular_velocity) * _inertia().x - sea
	return M - f * M.dot(f)


func _dry(dt: float) -> void:
	_dry_t += dt
	if _dry_t > 0.4:
		_trim = 0.0
		standing = false
		on_water = false
		splashed = false


func _wreck(p: Vector3, speed: float, why: String) -> void:
	super(p, speed, why)
	cutoff()
	set_warp(1.0)
	autopilot = null


func geo_rebase(sh: Geo.Shift) -> void:
	if in_space:
		return
	super(sh)


# ---------------------------------------------------------------- 見た目

var _rfx: RocketFx


func show_fx(dt: float) -> void:
	var jets := get_node_or_null("Rcs") as RcsFx
	if jets:
		jets.update(rcs_cmd, slid / maxf(slide_most(Vector3.RIGHT), 0.01) if rs.gravity.is_empty() else Vector3.ZERO)
	if _rfx == null:
		_rfx = RocketFx.new()
		add_child(_rfx)
	_rfx.update(dt, self)
	if _wfx == null and on_water:
		_wfx = CraftWaterFx.new()
		add_child(_wfx)
	if _wfx:
		_wfx.update(dt, self)
