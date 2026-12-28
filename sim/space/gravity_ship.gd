class_name GravityShip
extends Rocket
## 重力場機関の宇宙船。前の宇宙船シム (05-ship-controller.js GravityDrive・16-navigation.js の内空航法) の設計を移したもの。
## - 艦は重力場の「密度境界面」に、水に浮かぶ船のように支えられる。面が重さを支えるので、止まったまま浮いていられる
## - 旋回は面の向きを変えること。艦は面から 5° までしかずれず、離すと起き上がる。横滑りは竜骨のように消え、速さは旋回で変わらない
## - 回る中心は、境界面の高さの点
## - 内空航行: 船の速さ (IKn) は機関で上げ、通常空間の航路を圧縮して進む。実効の速さ = 船速 × 圧縮比
## 場を止めると、重力だけで動く (軌道を回る・落ちる)。そのときの動きは Rocket と同じ。

const IKN := 525000.0            # 1 IKn [m/s]
const RESTORE_RATE := 3.0        # 本来の姿勢へ戻る速さ [1/s]
const RESTORE_GRIP := 6.0
const ROLL_OMEGA := 3.2          # 横揺れの固有角振動数 [rad/s]
const ROLL_DAMPING := 0.45
const HEEL_GAIN := 0.004         # 旋回中の傾き = この値 × 旋回の速さ × 前進の速さ
const HEEL_MAX := 0.0698
const HEEL_SPEED_MAX := 300.0
const HEEL_TIME := 0.6
const MAX_TILT := 0.0873         # 艦と境界面のずれの上限 (5°)
const BUOY_OMEGA := 3.0
const BUOY_DAMPING := 0.7
const KEEL_TIME := 1.5
const Q_MAX := 150000.0          # 自動操縦は大気の中で、これより風圧が上がらない速さに抑える [Pa]
const MACH_MAX := 30.0           # 手の操縦で、大気の中で出せる速さ (音速の何倍か)
const IS_UP := 3.0               # 船速の上がり方・下がり方 [IKn/s]
const IS_DOWN := 8.0
const IS_FLOOR := 150000.0       # 内空へ入れる高さの下限
const IS_FAR := 1.6e13           # 太陽系の端。ここで止める [m]
const CLIMB_MAX := 400.0

var gd: Dictionary               # 機関の性能 (RocketSpec.gravity)
var field_basis := Basis.IDENTITY # 境界面の向き
var climb := 0.0                 # 上下の操作 (-1〜1)
var level := false               # 水平に戻している
var steer_on := false              # 自動操縦: 速度と向きを直に決める
var steer_v := Vector3.ZERO        # 目標の速度 (基準に対して、世界の座標)
var steer_dir := Vector3.FORWARD
var guided := false                # 自動操縦 (GravityPilot) と演習の自動操艦 (SpaceArms) が、舵で動かしている。手の操縦と同じ動き方で、船首 (steer_dir) を向け、前へ guide_v で進む
var guide_v := 0.0                 # 前へ進む速さ [m/s]。後進はしない
var guide_slip := Vector3.ZERO     # 弾をよける横・上下の滑り [m/s] (世界の座標)
var inner := false               # 内空航行中
var ship_v := 0.0                # 船速 [m/s]
var compress_ratio := 1.0
var speed_cap := INF             # 内空航行の速さの上限 (定期航路の足止め) [m/s]
var eff := 0.0                   # 実効の速さ [m/s]
var out_k := 0.0                 # 機関の出力 (炎の見た目)

## 海: 浮かんでいる間 (afloat) は、面が受け持つ残りの重さのほかは、船体が受ける水の力で波に揺られる。
## 水面でもう一度「下降」を押すと、面ごと水に潜る (dive)
var afloat := false
var dive := false
var bed_at := Callable()         # 海底の高さ [m] (世界の座標の点 → 高さ)
var jet := 0.0                   # いま噴射が押している力 [N] (海面の凹み用)
const DIVE_Q := 2.0e6            # 水の中の速さの上限を決める水圧 [Pa] (秒速 62 m ほど)
var _sink_ok := false            # 水面に浮いてから、下降のボタンを一度離した
var _sea_f := Vector3.ZERO       # 水の力による加速度
var _sea_m := Vector3.ZERO       # 水の力による角加速度 (艦の座標)
var _rest_for := NAN             # _rest_* を作ったときの体積
var _rest_f := 0.0
var _rest_m := Vector3.ZERO
var _stiff := Vector3.ZERO       # 水だけでは足りない復原力 (角加速度 / rad)
var _tip := 0.0                  # 波で面から 5° より傾いていた分を、浮き上がった後に戻す

var _cy := 0.0
var _half := 5.0
var _heel := 0.0
var _depth := 0.0                # 境界面の高さからのずれ [m]
var _sea := NAN
var _gfx: GravityFx


func _init(s: AircraftSpec = null) -> void:
	super(s)
	if rs:
		gd = rs.gravity
		_cy = rs.hull.get_center().y
		_half = rs.hull.size.y * 0.5


func cg_z() -> float:
	return rs.cog[2] if rs.cog.size() == 3 else rs.hull.get_center().z


func active_length() -> float:
	return rs.hull.size.z


func mass() -> float:
	return now().dry


## 境界面の高さ (艦の中心から) [m]
func boundary() -> float:
	return float(gd.boundary)


func _recenter(first := false) -> void:
	super(first)
	_push = Vector3.ZERO      # 場が支えている間も、エンジンのずれは場が受け持つ
	var vis := get_node_or_null("Visual") as Node3D
	if vis and first:      # 上下左右は、重心ではなく船体の真ん中を原点にする (境界面の高さの基準)
		vis.position = Vector3(0.0, -_cy, vis.position.z)
	get_node("Rcs").position = Vector3(0.0, -_cy, 0.0)
	_cxy = Vector3(0.0, _cy, 0.0)
	# 重力場機関の炎は GravityFx が描き、煙は出ない。一緒に積んだふつうのエンジンの炎だけを残す
	spec.engines.clear()
	var s := now()
	for it in [[s.nozzles, 1], [s.retros, 4]]:
		for n: Dictionary in it[0]:
			if n.get("type", gd.type) in ["", "nuclear"]:
				spec.engines.append(_motor(n, 1.0, s.plume, it[1], s.tint))
	fx.queue_free()
	fx = PlaneFx.new()
	add_child(fx)
	fx.setup(self, GraphicsQuality.value("spray"))
	if extras:
		extras.queue_free()
		extras = null
	if not spec.engines.is_empty():
		extras = PlaneExtras.new()
		add_child(extras)
		extras.setup(spec)
	if _gfx == null:
		_gfx = GravityFx.new()
		add_child(_gfx)
		_gfx.setup(self)


# ---------------------------------------------------------------- 置く

## 水面・地面のすぐ上に置く
func place_hover(p: Vector3, head: float) -> void:
	_start()
	global_basis = Basis(Vector3.UP, -head)
	field_basis = global_basis
	global_position = p
	var f := _floor_y()
	global_position.y = f[0]
	height_now = global_position.y
	lit = true
	throttle = 0.0
	splashed = f[1]
	on_ground = not f[1]
	met = 0.0
	_look()
	reset_physics_interpolation()


func _start() -> void:
	super()
	autopilot = null
	steer_on = false
	climb = 0.0
	level = false
	inner = false
	afloat = false
	dive = false
	_depth = 0.0
	_heel = 0.0
	_sea = NAN
	field_basis = global_basis


func place_in_orbit(lat: float, lon: float, h: float, azimuth := 90.0) -> void:
	super(lat, lon, h, azimuth)
	field_basis = global_basis


func place_on_body(lat: float, lon: float, h: float) -> void:
	super(lat, lon, h)
	global_basis = Basis(Vector3.UP, -PI * 0.5)
	field_basis = global_basis
	_hold = global_basis
	lit = true
	throttle = 0.0
	reset_physics_interpolation()


func restore(d: Dictionary) -> void:
	super(d)
	field_basis = global_basis
	if d.get("field", false):
		ignite()


func save_state() -> Dictionary:
	return super().merged({"field": lit})


# ---------------------------------------------------------------- 操作

## 場を起こす。今の速さのまま支えるように、レバーを合わせる
func ignite() -> void:
	if wrecked or lit:
		return
	set_warp(1.0)
	lit = true
	retro = false
	field_basis = global_basis
	_depth = 0.0
	throttle = lever_for(maxf(-global_basis.z.dot(rel_velocity()), 0.0))
	message.emit("重力場を起こしました。艦の重さを密度境界面が支えます")


func cutoff() -> void:
	if inner:
		leave_inner()
	lit = false
	retro = false
	steer_on = false
	guided = false
	_hold = global_basis
	_holding = true


## 自動操縦をやめる: 今の速さと向きのまま、手の操縦へ
func release() -> void:
	steer_on = false
	guided = false
	field_basis = global_basis
	throttle = lever_for(maxf(-global_basis.z.dot(rel_velocity()), 0.0))


func toggle_level() -> void:
	level = not level
	if level and not lit:
		ignite()


func toggle_engine() -> void:
	if not lit:
		ignite()
	elif dive:
		message.emit("水中では場を止められません")
	elif agl < 3000.0 and not splashed:
		message.emit("低い所では場を止められません（落ちてしまうため）")
	else:
		cutoff()
		message.emit("重力場を止めました。船体の浮力だけで浮かびます" if splashed else "重力場を止めました。重力だけで動きます")


## 後進
func toggle_retro() -> void:
	if not lit:
		ignite()
	retro = not retro
	throttle = 0.35 if retro else 0.0


func separate() -> void:
	toggle_inner()


func can_warp() -> bool:
	if not lit:
		return super()
	return high and height_now > warp_floor() and not inner and throttle_still()


func warp_floor() -> float:
	return maxf(super(), inner_floor(Solar.main)) if Solar.away() else super()


func throttle_still() -> bool:
	return stick.length() < 0.05 and absf(pedal) < 0.05 and absf(climb) < 0.05


func set_warp(w: float, tell := false) -> void:
	super(minf(w, 50.0) if lit else w, tell)


## 速さ [m/s] を IKn で
static func ikn(v: float) -> String:
	var n := v / IKN
	return ("%.3f IKn" if n < 0.1 else "%.2f IKn" if n < 10.0 else "%.1f IKn") % n


func top_speed() -> float:
	return float(gd.vmax)


## レバーの効き方。最高速がとても速い艦でも、レバーの下半分で大気の中の速さ (毎秒 10 km まで) を細かく決められる
func _lever_pow() -> float:
	return maxf(3.0, log(top_speed() / 1.0e4) / log(2.0))


func lever_for(v: float) -> float:
	return pow(clampf(v / top_speed(), 0.0, 1.0), 1.0 / _lever_pow())


## レバーの位置での速さ。低い所ほど細かく決められるように 3 乗か、それ以上
func lever_speed() -> float:
	return pow(throttle, _lever_pow()) * top_speed()


## 空気が濃いほど遅く
func safe_speed() -> float:
	if dive:
		return sqrt(2.0 * DIVE_Q / CraftHydro.RHO)
	if Solar.away():
		var rho := density(height_now)
		# 天体の中では、場が押しのけて進む
		return maxf(sqrt(2.0 * Q_MAX / maxf(rho, 1.0e-12)), 300.0 if rho < 100.0 else 1500.0)
	return sqrt(2.0 * Q_MAX / maxf(density(height_now), 1.0e-12)) if height_now < 150000.0 else INF


## 手の操縦で出せる速さ。場が空気を押しのけるので、海面のそばでもマッハ 30 まで
func hand_speed() -> float:
	var v := safe_speed()
	if dive or density(height_now) > 100.0:
		return v
	return maxf(v, MACH_MAX * sound(height_now))


# ---------------------------------------------------------------- 内空航行

func toggle_inner() -> void:
	if inner:
		leave_inner()
		message.emit("内空から出ました")
		return
	var low := inner_floor(Solar.main) * 1.2
	if height_now < low and not open_inside():
		message.emit("内空航行は、高さ %s より上で使えます" % RocketHud.dist(low))
		return
	enter_inner()
	message.emit("内空航行に入りました。航路を圧縮して進みます（レバーで速さ、操縦で向き）")


func enter_inner() -> void:
	if not lit:
		ignite()
	set_warp(1.0)
	inner = true
	retro = false
	ship_v = maxf(-global_basis.z.dot(orbit.inertial_velocity()), 0.0)
	compress_ratio = 1.0
	eff = ship_v
	throttle = maxf(throttle, 0.7)


## 圧縮が解けて、船速 (通常航行の最高速まで) で機首の向きへ進み続ける
func leave_inner() -> void:
	if not inner:
		return
	inner = false
	var v := minf(ship_v, top_speed())
	if Solar.away():      # 天体のそばに出たら、表面までに止まれる速さから
		v = minf(v, sqrt(0.4 * float(gd.accel) * maxf(absf(height_now), 1000.0)))
	_set_inertial(-global_basis.z * v)
	throttle = lever_for(v)
	_depth = 0.0
	eff = 0.0


func _set_inertial(v: Vector3) -> void:
	var f := orbit.frame() * v
	orbit.vx = f.x
	orbit.vy = f.y
	orbit.vz = f.z
	_from_orbit()


func _inner_step(dt: float) -> void:
	var f := -global_basis.z
	var up := maxf(f.y, 0.0)
	# 天体の近くでは、表面までの距離に応じて圧縮を弱める
	var lim := minf(_inner_limit(f, up), speed_cap)
	var top := float(gd.ikn) * IKN
	var want := minf(pow(throttle, 2.0) * top * float(gd.compress), lim)
	ship_v = minf(ship_v + clampf(minf(want, top) - ship_v, -IS_DOWN * IKN * dt, IS_UP * IKN * dt), maxf(want, 0.0))
	var c := clampf(want / maxf(ship_v, 1.0), 1.0, float(gd.compress))
	compress_ratio = pow(10.0, move_toward(log(compress_ratio) / log(10.0), log(c) / log(10.0), 1.5 * dt))
	eff = minf(ship_v * compress_ratio, lim * 1.05)
	var la := deg_to_rad(orbit.lat())
	var az := deg_to_rad(orbit.lon()) + orbit.ang
	var d := orbit.frame() * f
	var go := eff * dt
	orbit.x += float(d.x) * go
	orbit.y += float(d.y) * go
	orbit.z += float(d.z) * go
	if _near and go / dt < 1.0e6:      # 近づいている天体の動きに付いていく
		var vn := Solar.velocity(_near)
		var vm := Solar.velocity(Solar.main)
		var w := Solar.from_j2000(Solar.main, vn[0] - vm[0], vn[1] - vm[1], vn[2] - vm[2])
		orbit.x += w[0] * dt
		orbit.y += w[1] * dt
		orbit.z += w[2] * dt
	orbit.ang += Orbit.OMEGA * dt
	_turn(la, az)
	_set_inertial(-global_basis.z * minf(ship_v, top_speed()))
	_check_body()
	f = -global_basis.z
	if not open_inside() and height_now < inner_floor(Solar.main) * 1.02 and f.y < 0.0:
		leave_inner()
		message.emit("%sのすぐ近くまで来たので、内空から出ました" % Solar.main.name)
	elif height_now > IS_FAR and f.y > 0.0:
		leave_inner()
		throttle = 0.0
		message.emit("太陽系の端まで来ました。この先の星々はまだ無いので、ここで内空から出ました")


## 内空へ入れる高さの下限 [m]
static func inner_floor(b: Solar.Body) -> float:
	if b.id == "earth":
		return IS_FLOOR
	return maxf(b.top(), minf(b.r * 0.08, IS_FLOOR))


## 今の天体の中へ、内空航行のまま入れるか (ガスの惑星・太陽はいつでも、岩の天体は「地中へ」のとき)
func open_inside() -> bool:
	return Solar.away() and (ghost or not Solar.main.solid())


var _near: Solar.Body            # 速さを決めている、中心でない天体


## いちばん近い天体までの距離で決まる、実効の速さの上限 [m/s]
func _inner_limit(f: Vector3, up: float) -> float:
	var m := Solar.main
	var lim: float
	_near = null
	if open_inside():
		# 表面のそばではゆっくり、中では中心まで 1 分ほどの速さで
		lim = maxf(absf(height_now) * 0.5, minf(m.r * 0.0008, 6000.0)) if height_now > 0.0 else minf(maxf(-height_now * 0.4, minf(m.r * 0.0008, 6000.0)), m.r * 0.03)
		if height_now > 0.0:
			lim *= 1.0 + 2.0 * up * up
	else:
		lim = maxf(height_now - inner_floor(m), 0.0) * 0.5 * (1.0 + 2.0 * up * up)
	var o := Solar.world_from_j2000(orbit)
	var p := Solar.ship(orbit)
	for b in Solar.bodies:
		if b == m:
			continue
		if b.up != m and b != m.up and b.up != m.up and b.r < 1.0e6:
			continue      # 遠い小さな天体は気にしない
		Solar.refresh(b)
		var d := Solar.dist(b, p) - b.r
		if d * 0.5 > lim:
			continue
		var c := (o * Vector3(b.x - p[0], b.y - p[1], b.z - p[2])).normalized().dot(f)
		_near = b
		lim = minf(lim, maxf(d - inner_floor(b), 1000.0) * 0.5 * (1.0 + 2.0 * pow(maxf(-c, 0.0), 2.0)))
	return lim


func _rebody(r: Basis) -> void:
	super(r)
	field_basis = (r * field_basis).orthonormalized()
	steer_v = r * steer_v
	steer_dir = r * steer_dir
	_depth = 0.0


## 回らない座標での向きを保つ。境界面も一緒に
func _turn(la: float, az: float) -> void:
	var was := global_basis
	super(la, az)
	field_basis = (global_basis * was.inverse() * field_basis).orthonormalized()


# ---------------------------------------------------------------- 進める

func step(dt: float) -> void:
	if spec == null or rs == null or is_queued_for_deletion():      # 入れ替えた前の船は、もう動かさない
		return
	if not lit:
		# 低い所まで落ちてきたら、面が受け止める
		if not wrecked and not landed() and not splashed and agl < 3000.0 + maxf(-linear_velocity.y, 0.0) * 6.0 and (height_now < 30000.0 or Solar.away()) and not _near_sea():
			ignite()
		else:
			super(dt)
			field_basis = global_basis
			return
	if warp > 4.0 and not can_warp():
		warp = 1.0
	var n := maxi(int(warp), 1) if warp <= 4.0 else ceili(warp / 5.0)
	var h := dt * warp / n
	for i in n:
		if autopilot:
			autopilot.step(self, h)
		elif steer_on and not guided:
			release()
		if lit:
			_field(h)


## 速度の基準。低い所では地面と一緒に回り、高い所では回らない座標
func _ref() -> Vector3:
	if not high:
		return Vector3.ZERO
	return Vector3(Orbit.OMEGA * orbit.radius() * cos(deg_to_rad(orbit.lat())) * (1.0 - _far()), 0.0, 0.0)


## 地面と一緒に回る高さ (0) から、回らない高さ (1) へ
func _far() -> float:
	if not Solar.away():
		return smoothstep(60000.0, 200000.0, height_now)
	var h := maxf(Solar.main.top(), minf(Solar.main.r * 0.03, 60000.0) if Solar.main.solid() else Solar.main.r * 0.1)
	return smoothstep(h, h * 3.0, minf(height_now, agl) if Solar.main.solid() else height_now)


func rel_velocity() -> Vector3:
	return orbit.inertial_velocity() - _ref() if high else linear_velocity


func _field(dt: float) -> void:
	stage_t += dt
	met = maxf(met, 0.0) + dt
	elapsed += dt
	Solar.t += dt
	_look()
	agl = maxf(agl - _half, 0.0)
	if wrecked:
		lit = false
		return
	var pivot := Vector3(0.0, boundary(), 0.0)
	var at := global_basis * pivot
	_float_step(dt)
	_attitude(dt)
	var shift := at - global_basis * pivot      # 境界面の上の点を中心に回る
	if inner:
		spool = move_toward(spool, 1.0, dt)
		out_k = spool
		_inner_step(dt)
		return
	var u := rel_velocity()
	var a := _want_accel(u, dt)
	if afloat:
		_depth = 0.0
		a = Vector3(a.x, 0.0, a.z) + _sea_f
	elif dive:
		a += _sea_f
	if not high:
		linear_velocity = u + a * dt
		_ground(dt)
		global_position += linear_velocity * dt + shift
		height_now = global_position.y
		if height_now > HIGH_ON:
			var ll := Geo.to_latlon(global_position)
			orbit.ang = Solar.spin_angle(Solar.main)
			orbit.set_local(ll.x, ll.y, global_position.y, linear_velocity)
			high = true
	else:
		# 場が、重力と地球の丸みの分も打ち消す
		var v := orbit.inertial_velocity()
		var r := orbit.radius()
		var t := tan(deg_to_rad(clampf(orbit.lat(), -85.0, 85.0)))
		var c := Vector3(-v.x * v.y - v.x * v.z * t, v.x * v.x + v.z * v.z, -v.z * v.y + v.x * v.x * t) / r
		c.y -= Orbit.MU / (r * r) * Solar.pull(Solar.main, r)
		orbit.step(dt, a - c)
		var d := orbit.frame() * shift
		orbit.x += float(d.x)
		orbit.y += float(d.y)
		orbit.z += float(d.z)
		_from_orbit()
		if over_ground(40000.0):
			var was := linear_velocity
			_ground(dt)
			if linear_velocity != was:
				orbit.set_local(orbit.lat(), orbit.lon(), orbit.alt(), linear_velocity)
		else:
			on_ground = false
			splashed = false
		_check_body()
		if height_now < HIGH_OFF and not in_space:
			high = false
	_mass = mass()


## 目標の速度へ向ける加速度 (世界の座標)
func _want_accel(u: Vector3, dt: float) -> Vector3:
	var most := float(gd.accel) * (0.4 + 0.6 * health)
	if steer_on and not guided:
		_depth = 0.0
		var a := ((steer_v.limit_length(safe_speed()) - u) * 1.2).limit_length(most)
		jet = mass() * a.length()
		_output(a.length() / most, dt)
		return a
	var b := global_basis
	var f := -b.z
	var n := field_basis.y
	var w := b * Vector3(angular_velocity.dot(b.x), angular_velocity.dot(b.y), 0.0)
	var a := w.cross(u)                          # 旋回: 速さは変えず、速度の向きだけを艦と一緒に回す
	var uf := u.dot(f)
	var want := minf(lever_speed() * (0.4 + 0.6 * health), hand_speed())
	var slip := Vector3.ZERO
	if steer_on:
		want = minf(maxf(guide_v, 0.0) * (0.4 + 0.6 * health), safe_speed())
		slip = guide_slip - f * guide_slip.dot(f)
	elif retro:
		want = -minf(want, 60.0)
	var af := clampf((want - uf) * 1.2, -most, most)
	a += f * af
	jet = mass() * maxf(absf(af), 0.01 * most * out_k)
	accel_g = absf(af) / G
	load_factor = accel_g
	# 竜骨: 横滑りを消す
	var side := u - f * uf - slip
	var un := side.dot(n)
	a -= (side - n * un) / KEEL_TIME
	if absf(climb) > 0.05:
		# 上下は、面ごと動く。地面の近くではゆっくり
		var vy := climb * (clampf(agl * 0.4, 6.0, CLIMB_MAX) if not dive else 12.0)
		a += n * clampf((vy - un) * 1.5, -most, most)
		_depth = 0.0
	elif _turning or _depth == 0.0 and absf(un) > 3.0:
		a -= n * clampf(un / (KEEL_TIME if _turning else 0.7), -most, most)
		_depth = 0.0
	else:
		# 浮力: 面の高さへ押し戻す
		_depth = clampf(_depth + un * dt, -50.0, 50.0)
		a -= n * clampf(BUOY_OMEGA * BUOY_OMEGA * _depth + 2.0 * BUOY_DAMPING * BUOY_OMEGA * un, -most, most)
	_output(absf(af) / most, dt)
	return a


func _output(push: float, dt: float) -> void:
	var want := clampf(throttle * 0.8 + 0.6 * push, 0.0, 1.0) if not steer_on else clampf(0.35 + 0.65 * push, 0.0, 1.0)
	spool = lerpf(spool, want, 1.0 - exp(-dt * 2.0))
	out_k = spool


## 艦の中心がいられる、いちばん低い高さ [高さ, 水か]。水の上では、境界面と水面が一致する
func _floor_y() -> Array:
	if dive:
		var h: float = bed_at.call(global_position) if bed_at.is_valid() else -500.0
		return [h + _half, false]
	var sf := _surface(global_position)
	if sf[1] == 1:
		_sea = sf[0] if is_nan(_sea) else lerpf(_sea, sf[0], 0.01)
		return [_sea - boundary(), true]
	_sea = NAN
	return [sf[0] + _half, false]


func _ground(_dt: float) -> void:
	if afloat:
		on_ground = false
		splashed = true
		return
	if agl > 400.0 + maxf(-linear_velocity.y, 0.0) * 3.0:
		on_ground = false
		splashed = false
		return
	var f := _floor_y()
	var gap: float = global_position.y - f[0]
	var v := linear_velocity
	if gap < -_half and v.length() > 40.0:
		_wreck(global_position, v.length(), "地面にぶつかって壊れました（毎秒 %d m）" % roundi(v.length()))
		return
	# 近づくほど降りる速さを抑える
	var low := -maxf(gap, 0.0) * 0.8 if gap > 0.0 else -gap * 1.5
	if v.y < low:
		linear_velocity.y = low
		_depth = 0.0
	var rest := gap < 0.5 and v.y < 0.5 and climb < 0.05 and (not steer_on or guided or steer_v.y <= 0.0)
	splashed = rest and f[1]
	on_ground = rest and not f[1]
	if rest and gap > 0.0:
		linear_velocity.y = -gap
	if on_ground and lever_speed() < 0.5:
		linear_velocity *= 0.98


func landed() -> bool:
	return (on_ground or splashed) and linear_velocity.length() < 1.5


# ---------------------------------------------------------------- 海

func _float_step(dt: float) -> void:
	_sea_f = Vector3.ZERO
	_sea_m = Vector3.ZERO
	var was := afloat
	afloat = false
	on_water = false
	if high or inner or Solar.away() or not over_water and not dive:
		dive = false
		return
	if agl > 3000.0:
		return
	hydro.ask(self)
	if not hydro.ready():
		return
	var sea := ocean.height_at(global_position.x, global_position.z) if ocean else 0.0
	var gap := global_position.y + boundary() - (_sea if not is_nan(_sea) else sea)
	if dive and (gap > 0.3 * _half or gap > -1.0 and climb > -0.05):
		dive = false
		if gap < 3.0 and climb < 0.3 and stick.y < 0.3:
			message.emit("水面に出ました")
	_rest_at()
	if _rest_f <= 0.0:
		return            # 面が船体より下にあるので、水には触れない
	afloat = not dive and not steer_on and climb < 0.05 and stick.y <= 0.03 and (splashed or was) and gap < 3.0 * _half
	if afloat:
		if not was:
			_sink_ok = false
		elif climb > -0.05:
			_sink_ok = true
		elif _sink_ok and climb < -0.3:
			var bed: float = bed_at.call(global_position) if bed_at.is_valid() else -500.0
			_sink_ok = false
			if bed + _half > sea - boundary() - 0.5 * _half:
				message.emit("ここは浅くて潜れません（水深 %d m）" % roundi(sea - bed))
			else:
				dive = true
				afloat = false
				splashed = false
				message.emit("潜ります。「▲ 上昇」で浮き上がります")
	# 重い船も、押しのけた水ほどの重さは水と一緒に動く
	var m := maxf(mass(), _rest_f / G) + 0.3 * _rest_f / G
	var I := m * _gyr()
	var f := hydro.force(ocean, global_transform, linear_velocity, angular_velocity, m, I, dt)
	on_water = hydro.sunk > 0.0 and hydro.sunk < 0.97 * hydro.volume and (afloat or splashed or dive)
	if afloat:
		# 静かな水面で境界面に浮いたときのつり合いは、面が受け持つ。残りの差で上下・傾く
		_sea_f = (f[0] - Vector3(0.0, _rest_f, 0.0)) / m
		var yaw := _facing(Vector3(-global_basis.z.x, 0.0, -global_basis.z.z), Vector3.UP, global_basis)
		_sea_m = global_basis.inverse() * (f[1] - yaw * _rest_m) / I
	elif dive:
		_sea_f = (f[0] - hydro.lift[0]) / m


## 水面すれすれにいる。波の谷で船体が少し浮いても、場を起こさずに水へ下ろす
func _near_sea() -> bool:
	return over_water and not Solar.away() and linear_velocity.length() < 30.0 and global_position.y + boundary() < 12.0


## 場を止めて海に浮いているとき。もともと境界面を水面にして浮く艦なので、バラストで浮力と重心を整えてあるものとし、
## 境界面の高さで、止める前と同じ水平の姿勢で釣り合う。船体の下に並べた 12 個の浮きが、それぞれの所の波に押されるとみなして解く
func _swim(dt: float) -> Array:
	if wrecked:
		return super(dt)
	var none := [Vector3.ZERO, Vector3.ZERO]
	if high or Solar.away() or not over_water or global_position.y + boundary() > (ocean.max_height() if ocean else 0.0) + 30.0:
		_dry(dt)
		return none
	hydro.ask(self)
	if not hydro.ready():
		hydro.ask_now(self)
	var b := global_basis
	var size := rs.hull.size
	var deep := clampf(0.12 * size.x, 1.5, 6.0)      # 浮きの深さ。これだけ沈むと、浮力が 2 倍になる
	var w := angular_velocity
	var I := _inertia()
	var drag := hydro.force(ocean, global_transform, linear_velocity, w, _mass, I, dt)
	var F: Vector3 = drag[0] - hydro.lift[0]
	var M: Vector3 = drag[1] - hydro.lift[1]
	var share := 0.0
	for i in 6:
		for j in 2:
			var r := b * Vector3((j - 0.5) * 0.7 * size.x, boundary(), (i / 5.0 - 0.5) * 0.8 * size.z)
			var p := global_position + r
			var h := CraftHydro.level(ocean, p.x, p.z) - p.y
			var k := clampf(1.0 + h / deep, 0.0, 3.0) / 12.0
			if k <= 0.0:
				continue
			share += k
			# 上下に動くと波を作って逃げるので、揺れはだんだん収まる
			var f := Vector3(0.0, _mass * G * k * (1.0 - clampf((linear_velocity + w.cross(r)).y * 0.6 / sqrt(G * deep), -0.9, 0.9)), 0.0)
			F += f
			# 重心は境界面の真上にあるものとする (横に傾けるのは、浮きの浮力の差だけ)
			M += (r - b.y * boundary()).cross(f)
	hydro.share = share
	if share < (0.002 if on_water else 0.02):
		_dry(dt)
		return none
	_splash()
	var wet := minf(share, 1.0)
	F -= Vector3(linear_velocity.x, 0.0, linear_velocity.z) * _mass * 0.02 * wet
	M -= b * (b.inverse() * w * I * Vector3(0.15, 0.2, 0.15)) * wet
	return [F, M]


## 回りにくさ (1 kg あたり)
func _gyr() -> Vector3:
	var h := rs.hull.size
	return Vector3(h.y * h.y + h.z * h.z, h.x * h.x + h.z * h.z, h.x * h.x + h.y * h.y) / 16.0


## 静かな海に、境界面の高さまで浸かって水平に浮いたときの浮力とモーメント、足りない復原力
func _rest_at() -> void:
	if _rest_for == hydro.volume:
		return
	_rest_for = hydro.volume
	var y := boundary()
	var l := hydro.rest(Basis.IDENTITY, y)
	_rest_f = l[0]
	_rest_m = l[1]
	if _rest_f <= 0.0:
		return
	var I := (maxf(mass(), _rest_f / G) + 0.3 * _rest_f / G) * _gyr()
	for i in [0, 2]:
		var ax := Vector3.ZERO
		ax[i] = 1.0
		var b := Basis(ax, 0.05)
		var k: float = -(hydro.rest(b, y)[1] - l[1])[i] / 0.05 / I[i]
		_stiff[i] = maxf((0.25 if i == 2 else 0.4) - k, 0.0)


# ---------------------------------------------------------------- 姿勢

var _turning := false


## 前が f、上がなるべく up の向き。真上・真下を向いていて決まらないときは keep の上を使う
static func _facing(f: Vector3, up: Vector3, keep: Basis) -> Basis:
	return Basis.looking_at(f, up if absf(f.normalized().dot(up.normalized())) < 0.9995 else keep.y).orthonormalized()


## 艦から境界面への回転 (艦の座標の回転ベクトル)
func _error() -> Vector3:
	var q := Quaternion((global_basis.inverse() * field_basis).orthonormalized())
	if q.w < 0.0:
		q = -q
	var a := q.get_angle()
	return q.get_axis() * a if a > 1.0e-6 else Vector3.ZERO


func _attitude(dt: float) -> void:
	var b := global_basis
	var rate := deg_to_rad(float(gd.turn))
	var w := b.inverse() * angular_velocity
	var want := Vector3(stick.y, -stick.x, -pedal) * rate
	if stick.length() > 0.03 and not steer_on:
		# 左右は境界面の上で回る (艦が傾いていても、船首が上下にずれない)
		var t := b.inverse() * (field_basis.y * want.y + field_basis.x * want.x)
		want = Vector3(t.x, t.y, want.z)
	var hand := stick.length() > 0.03 or absf(pedal) > 0.03
	_turning = stick.length() > 0.03
	var rolling := absf(pedal) > 0.03
	if hand:
		level = false
	var near := (on_ground or splashed or dive and absf(climb) > 0.05) and not steer_on
	if steer_on or level or near:
		# 面を水平に起こしながら、機首を向ける
		var d := steer_dir if steer_on else -field_basis.z
		if not steer_on:
			d.y *= exp(-dt * 0.8)
			if Vector2(d.x, d.z).length() < 0.01:
				d -= field_basis.y * signf(d.y) * 0.01
		var up := field_basis.y
		if absf(b.z.y) < 0.95:      # 真上・真下を向いているときは「水平」が決まらない
			up = up.slerp(Vector3.UP, 1.0 - exp(-dt * 1.5)) if up.y > -0.99 else b.x
		if steer_on:
			var e := b.inverse() * d.normalized()
			want = Vector3(clampf(atan2(e.y, Vector2(e.x, e.z).length()) * 1.5, -rate, rate), clampf(atan2(-e.x, -e.z) * 1.5, -rate, rate), 0.0)
			_turning = true
			field_basis = _facing(-b.z, up, b)
		elif not _turning:
			field_basis = _facing(d, up, b)
		else:
			if want.x < 0.0 and b.z.y >= 0.0:
				want.x = 0.0        # 水面・地面の上では、下は向けない
			field_basis = _facing(-b.z, up, b)
	elif _turning:
		field_basis = _facing(-b.z, field_basis.y, b)
	if rolling and not steer_on:
		field_basis = _facing(-field_basis.z, b.y, b)
	if afloat:
		field_basis = _facing(Vector3(-b.z.x, 0.0, -b.z.z), Vector3.UP, b)
	var e := _error()
	var k := 1.0 - exp(-RESTORE_GRIP * dt)
	if not _turning:
		want.x = clampf(e.x * RESTORE_RATE, -rate, rate)
		want.y = clampf(e.y * RESTORE_RATE, -rate, rate)
	if afloat:
		w.x += (_sea_m.x + _stiff.x * e.x - 0.1 * w.x) * dt
		if not _turning:
			want.y = 0.0
	else:
		w.x += (want.x - w.x) * k
	w.y += (want.y - w.y) * k
	if afloat:
		# 旋回中は、水の中の船体が踏ん張って外側へ傾く
		var v := clampf(-b.z.dot(linear_velocity), -HEEL_SPEED_MAX, HEEL_SPEED_MAX)
		_heel += (clampf(-HEEL_GAIN * w.y * v * 4.0, -HEEL_MAX, HEEL_MAX) - _heel) * (1.0 - exp(-dt / HEEL_TIME))
		w.z += (_sea_m.z + _stiff.z * e.z + 0.5 * _heel - 0.1 * w.z) * dt
	elif rolling:
		w.z += (want.z - w.z) * k
	else:
		# 横揺れ: 起き上がろうとするばね。旋回中は外側へ傾く
		var v := clampf(-b.z.dot(rel_velocity()), -HEEL_SPEED_MAX, HEEL_SPEED_MAX)
		var to := clampf(-HEEL_GAIN * w.y * v, -HEEL_MAX, HEEL_MAX)
		_heel += (to - _heel) * (1.0 - exp(-dt / HEEL_TIME))
		w.z += (ROLL_OMEGA * ROLL_OMEGA * (_heel + e.z) - 2.0 * ROLL_DAMPING * ROLL_OMEGA * w.z) * dt
	var a := w.length()
	if a > 1.0e-7:
		b = (b * Basis(w / a, a * dt)).orthonormalized()
	global_basis = b
	# 面とのずれは 5° まで
	e = _error()
	a = e.length()
	_tip = a if afloat else maxf(_tip - 0.15 * dt, 0.0)
	var lim := maxf(MAX_TILT, _tip)
	if a > lim and not afloat:
		var ax := e / a
		global_basis = (field_basis * Basis(ax, lim).inverse()).orthonormalized()
		w -= ax * minf(w.dot(ax), 0.0)
	angular_velocity = global_basis * w
	_hold = global_basis


# ---------------------------------------------------------------- 見た目

func show_fx(dt: float) -> void:
	super(dt)
	_gfx.update(dt, self)
