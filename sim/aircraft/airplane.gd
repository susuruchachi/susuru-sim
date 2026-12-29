class_name Airplane
extends Node3D
## 飛ばせる飛行機。翼を短冊に分けて、1 枚ずつその場所の気流から揚力と抗力を出す (AircraftSpec.Strip)。
## 尾翼の効き・回転の減衰・片翼の失速・上反角の働き・横滑りは、どれもこの足し算から出てくる。
## - 揚力: 失速までは直線、その先は平板の式へ。失速すると抗力が増える
## - エンジン: プロペラは馬力 ÷ 速さ (止まっているときは運動量理論)、ジェットはマッハ数と空気の薄さで変わる
## - 空気の薄さ・音速は国際標準大気。風は海面の風 (Ocean) を高さで強める
## - 脚はばね + タイヤの摩擦。地面は地形 (滑走路のまわりは平ら)、海、空母の飛行甲板
## Jolt は使わず、自分で 1 秒 240 刻みで積分する (脚のばねが硬いため)。

signal message(text: String)
signal crashed(pos: Vector3, speed: float)
signal touched_down(fpm: float, on_runway: bool)

const G := 9.80665
const RHO0 := 1.225
const ELE_MAX := 0.42     # 昇降舵の最大の角度 [rad]
const AIL_MAX := 0.38
const RUD_MAX := 0.45
const FLAP_SHIFT := 0.5
const STAB_MAX := 0.16
const HZ := 240.0
const TRIM_WATER := 0.09   # 水の上を滑走するときの機首の角度 [rad]

var spec: AircraftSpec
var ocean: Ocean
var terrain: Object        # height_at(p) を持つもの
## 空母: get_deck.call(p) → {} か {"y", "vel": その点の甲板の速さ, "wire": 着艦ワイヤーのあたりか}
var get_deck: Callable

# ---- 操縦 (-1〜1) ----
var stick := Vector2.ZERO  # x: 右へ傾ける、y: 機首上げ
var pedal := 0.0           # 正 = 右
var throttle := 0.0        # 0〜1
var flaps := 0.0           # レバー 0〜1
var gear_down := true
var brake := false
var spoiler := false
var reverse := false
var _reversed := false      # 逆噴射の板がまだ閉じている。力のある機体は、戻した瞬間に前へ押されるので、回転が落ちるまで開けない
## 操縦の補助: 手を離すと姿勢を保ち、失速の手前で止め、旋回をつり合わせる
var assist := true
## 操縦のしかた。COACH: スティックは向きの変わる速さ、DIRECT: レバーは舵の角度そのもの、
## RADIUS: レバーはどれだけきつく曲がるか (いっぱいで、その速さの最小半径)
enum Ctl { COACH, DIRECT, RADIUS }
var control := Ctl.COACH
## DIRECT: レバーを離したら、その瞬間の姿勢を保つ
var hold_attitude := true
## 高度を保つ。昇降舵を動かしている間は休み、離した所の高さが新しい目標になる
var alt_hold := false
var alt_target := 0.0
## 自動操縦 (PlanePilot) の指示: 上昇角 [rad] (か機首の角度 cmd_pitch) と傾き。cmd_yaw は機首を向ける方位 (NAN = つり合い)
var cmd_on := false
var cmd_path := 0.0
var cmd_pitch := NAN
var cmd_bank := 0.0
var cmd_yaw := NAN
## 着陸灯のスイッチ
var landing_light := true
var trim := 0.0
## 外から前へ押す加速 [m/s²] (カタパルト)
var push := 0.0

# ---- 状態 ----
var linear_velocity := Vector3.ZERO
var angular_velocity := Vector3.ZERO   # 世界の座標
var elevator := 0.0        # 実際の舵の位置 (-1〜1)
var aileron := 0.0
var rudder := 0.0
## 水平安定板の取り付け角 [rad] (大きな機体だけ。昇降舵が倒れ続けている分をゆっくり肩代わりする)
var stab := 0.0
var flap_pos := 0.0
var gear_pos := 1.0        # 1 = 出ている
var spoiler_pos := 0.0
var spool := 0.0           # エンジンの出力 0〜1
var on_ground := false
var on_deck := false
var in_water := false      # 浮く作りの無い機体が水に落ちた・壊れて浮いている
var over_water := false    # 真下が水面
var on_water := false      # フロートか艇体で水面に乗っている (on_ground も真)
## 錨を下ろした点 (NAN = 下ろしていない)
var anchor := Vector3(NAN, NAN, NAN)
var floats: PlaneFloats
var wrecked := false
var alpha := 0.0
var beta := 0.0
var load_factor := 1.0
var airspeed := 0.0        # 真対気速度 [m/s]
var ias := 0.0             # 指示対気速度 [m/s]
var agl := 0.0
var ground_h := 0.0
var stalled := 0.0         # 失速している翼の割合
var compress: PackedFloat32Array = []
var prop_angle := 0.0
var parts: PlaneParts
var lights: PlaneLights
var extras: PlaneExtras
var fx: PlaneFx
## 上へ押すエンジン・ホバリング (無ければ null)
var lift: PlaneLift
## 空気の乱れの強さ (風の速さに対する割合。Flight が天気から決める) と、今の乱れの風
var rough := 0.0
var gust := Vector3.ZERO
var _gust_x := 0.0
var aero_y := 0.0           # 上向きのエンジンのほかが、機体を持ち上げている力 [N]

var _runways: Array[Airports.Runway] = []
var _strips: Array = []
var _clw := 0.3
var _hold_pitch := 0.0
var _hold_bank := 0.0
var _hold_on := false
var _hold_path := NAN      # RADIUS: 保つ上昇角 [rad] (NAN = 高さを保つ)
var _hold_alt := NAN
var _int := 0.0
var _air_t := 0.0
var _last_vs := 0.0
var _acc := 0.0
var _water_t := 0.0
var _crash_speed := 0.0
var _loop := false         # 昇降舵を、姿勢や高さを保つ計算が動かしている
var _trim_base := NAN      # 速い機体: 手を離してまっすぐ飛ぶトリムの位置 (NAN = spec.trim0)
var _soft := 1.0           # 舵の効きが弱い (重い・遅い) ときは、上昇角をゆっくり合わせる
var _tail := 0.0           # 尾が地面に着く機首の角度 [rad]。0 = 見ない


static func density(h: float) -> float:
	if h < 11000.0:
		return RHO0 * pow(maxf(1.0 - 2.25577e-5 * h, 0.05), 4.2559)
	return 0.36391 * exp(-(h - 11000.0) / 6341.6)


static func sound(h: float) -> float:
	return 20.0468 * sqrt(maxf(288.15 - 0.0065 * minf(h, 11000.0), 200.0))


## 海面からの高さ [m] (宇宙船は世界の原点に付いて動くので、別に数える)
func alt() -> float:
	return global_position.y


func _init(s: AircraftSpec = null) -> void:
	spec = s
	add_to_group("radar_target")
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON


func _ready() -> void:
	compress.resize(spec.wheels.size())
	trim = spec.trim0
	_tail = 0.0 if spec.heli else spec.tail_angle()
	if not spec.lifts.is_empty():
		lift = PlaneLift.new()
	if not spec.floats.is_empty():
		floats = PlaneFloats.new(spec)


## 見た目を付ける (モデルは spec.model_transform を掛けた形で渡す)
func set_visual(n: Node3D) -> void:
	add_child(n)
	parts = PlaneParts.new()
	parts.setup(self, n, spec)
	if not spec.lights.is_empty():
		lights = PlaneLights.new()
		add_child(lights)
		lights.setup(spec)
	if PlaneExtras.wanted(spec):
		extras = PlaneExtras.new()
		add_child(extras)
		extras.setup(spec)
	fx = PlaneFx.new()
	add_child(fx)
	fx.setup(self, GraphicsQuality.value("spray"))


# ---------------------------------------------------------------- 置く

## 滑走路の端 e に、進む向きで止めて置く
func place_on_runway(rw: Airports.Runway, e: int) -> void:
	var d := rw.dir(e)
	var p := rw.end(e) + d * (minf((rw.d1 if e == 0 else rw.d2), rw.length() * 0.3) + spec.length * 0.5 + 12.0)
	place_on_ground(p, d, Vector3.ZERO)


func place_on_ground(p: Vector3, dir: Vector3, vel: Vector3, y := NAN) -> void:
	_reset()
	var h: float = y if is_finite(y) else _surface(Vector3(p.x, 1.0e5, p.z))[0]
	var b := _rest_basis(dir)
	var low := 0.0
	for w in spec.wheels:
		low = minf(low, (b * w.pos).y)
	global_transform = Transform3D(b, Vector3(p.x, h - low - spec.gear_sink * 0.9, p.z))
	linear_velocity = vel
	on_ground = true
	_hold_on = false
	flaps = 0.4
	flap_pos = 0.4
	reset_physics_interpolation()


## 水面に、向き dir で浮かべて置く
func place_on_water(p: Vector3, dir: Vector3) -> void:
	_reset()
	var st := floats.rest()
	var h: float = _surface(Vector3(p.x, 50.0, p.z))[0]
	global_transform = Transform3D(Basis.looking_at(Vector3(dir.x, 0.0, dir.z).normalized(), Vector3.UP) * Basis(Vector3.RIGHT, st.y), Vector3(p.x, h + st.x, p.z))
	on_ground = true
	on_water = true
	gear_down = false
	gear_pos = 0.0 if spec.retract else 1.0
	flaps = 0.4
	flap_pos = 0.4
	floats.sample(self, 0.0)
	reset_physics_interpolation()


## 地面に置いたときの姿勢 (尾輪の機体は機首が上がる)
func _rest_basis(dir: Vector3) -> Basis:
	var b := Basis.looking_at(Vector3(dir.x, 0.0, dir.z).normalized(), Vector3.UP)
	var front := Vector2(0, 1e9)
	var back := Vector2(0, 1e9)
	for w in spec.wheels:
		if w.pos.z < (0.0 if not spec.tail_dragger else 0.25 * spec.length):
			if w.pos.y < front.y or front.y > 1e8:
				front = Vector2(w.pos.z, w.pos.y)
		elif w.pos.y < back.y:
			back = Vector2(w.pos.z, w.pos.y)
	if front.y > 1e8 or back.y > 1e8 or absf(back.x - front.x) < 0.5:
		return b
	return b * Basis(Vector3.RIGHT, atan2(back.y - front.y, back.x - front.x))


## 空中に、水平に飛んでいる状態で置く
func place_in_air(p: Vector3, dir: Vector3, v: float) -> void:
	_reset()
	var f := Vector3(dir.x, 0.0, dir.z).normalized()
	var a := clampf(_alpha_for(v, p.y), -0.05, 0.22)
	global_transform = Transform3D(Basis.looking_at(f, Vector3.UP) * Basis(Vector3.RIGHT, a), p)
	linear_velocity = f * v + wind_at(p)
	_sense(0.0)
	throttle = clampf(spec.drag_at(v, p.y) / maxf(max_thrust(v, p.y), 1.0), 0.05, 1.0)
	spool = throttle
	gear_down = not spec.retract
	gear_pos = 0.0 if spec.retract else 1.0
	trim = spec.trim_for(maxf(v * sqrt(density(p.y) / RHO0), spec.stall_clean * 1.1))
	elevator = trim
	# 高さと姿勢がつり合う機首の角度と昇降舵を探す
	var lo := -0.1
	var hi := 0.25
	for i in 14:
		a = 0.5 * (lo + hi)
		var b := Basis.looking_at(f, Vector3.UP) * Basis(Vector3.RIGHT, a)
		global_transform = Transform3D(b, p)
		var e0 := -1.0
		var e1 := 1.0
		for k in 10:
			elevator = 0.5 * (e0 + e1)
			if (b.inverse() * (_air_forces(b)[1] as Vector3)).x < 0.0:
				e0 = elevator
			else:
				e1 = elevator
		if (_air_forces(b)[0] as Vector3).y < spec.mass * G:
			lo = a
		else:
			hi = a
	trim = elevator
	_trim_base = trim
	_int = elevator
	_hold_on = true
	_hold_pitch = a
	_hold_bank = 0.0
	_hold_path = NAN
	_hold_alt = p.y
	_air_t = 10.0
	reset_physics_interpolation()


func _alpha_for(v: float, h: float) -> float:
	var w := spec.wing()
	var cl := 2.0 * spec.mass * G / (density(h) * v * v * spec.wing_area())
	return cl / w.slope() + w.alpha0 - w.incidence


func _reset() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	stick = Vector2.ZERO
	pedal = 0.0
	throttle = 0.0
	spool = 0.0
	brake = false
	spoiler = false
	reverse = false
	flaps = 0.0
	flap_pos = 0.0
	gear_down = true
	gear_pos = 1.0
	spoiler_pos = 0.0
	elevator = 0.0
	stab = 0.0
	aileron = 0.0
	rudder = 0.0
	wrecked = false
	in_water = false
	on_water = false
	anchor = Vector3(NAN, NAN, NAN)
	on_ground = false
	on_deck = false
	stalled = 0.0
	alt_hold = false
	cmd_on = false
	_hold_on = false
	_int = 0.0
	_clw = 0.3
	_air_t = 0.0
	_water_t = 0.0
	trim = spec.trim0
	_trim_base = NAN
	_loop = false
	if lift:
		lift.reset()
	compress.fill(0.0)
	visible = true


# ---------------------------------------------------------------- 進める

func _physics_process(delta: float) -> void:
	if not TimeWarp.plane_held or self is Rocket:
		step(delta)


## dt 秒進める (テストは直接呼ぶ)
func step(dt: float) -> void:
	if spec == null:
		return
	# とても速いと気流の力が硬いばねになるので、速さに応じて細かく刻む
	var k := clampi(ceili(ias / 1100.0), 1, 16)
	for i in k:
		_step(dt / k)


func _step(dt: float) -> void:
	var v0 := linear_velocity
	var n := maxi(ceili(dt * HZ - 0.01), 1)
	var h := dt / n
	_turbulence(dt)
	if lift:
		lift.update(self, dt)
	_actuators(dt)
	_sense(dt)
	# 気流の力は 2 刻みに 1 回 (120 回/秒)、脚のばねは毎回
	var f := Vector3.ZERO
	var m := Vector3.ZERO
	var near := agl < spec.length + maxf(-linear_velocity.y, 0.0) * dt * 2.0 + 20.0
	if floats and near:
		floats.sample(self, dt)
	for i in n:
		if i % 2 == 0:
			var b := global_transform.basis
			var a := _air_forces(b)
			f = a[0]
			m = a[1]
			if floats:
				var w := _water(h * i) if near else [Vector3.ZERO, Vector3.ZERO]
				f += w[0]
				m += w[1]
				if not near:
					on_water = false
		_integrate(f, m, h, near)
	if not global_position.is_finite() or not linear_velocity.is_finite():
		push_warning("飛行機の計算が壊れたので止めました")
		_reset()
		global_position = Vector3(0, 500, 0)
		linear_velocity = Vector3(0, 0, -spec.stall_clean * 1.6)
	var acc := (linear_velocity - v0) / dt + Vector3(0, G, 0)
	load_factor = lerpf(load_factor, acc.dot(global_transform.basis.y) / G, minf(dt * 8.0, 1.0))
	prop_angle = fmod(prop_angle + dt * TAU * lerpf(4.0, 20.0, spool) * (0.0 if wrecked else 1.0), TAU)
	if wrecked and linear_velocity.length() < 0.5 and (on_ground or in_water):
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO


func _integrate(f: Vector3, m: Vector3, h: float, near: bool) -> void:
	var xf := global_transform
	var b := xf.basis
	var F := f + Vector3(0.0, -spec.mass * G, 0.0) - b.z * (push * spec.mass)
	var M := m
	if near:
		var c := _contacts(xf, h)
		F += c[0]
		M += c[1]
	linear_velocity += F / spec.mass * h
	# 回転は機体の座標で (オイラーの式)
	var w := b.inverse() * angular_velocity
	var mb := b.inverse() * M
	var I := spec.inertia
	w += (mb - w.cross(I * w)) / I * h
	w = w.limit_length(12.0)
	angular_velocity = b * w
	xf.origin += linear_velocity * h
	var a := angular_velocity.length()
	if a > 1.0e-6:
		xf.basis = (Basis(angular_velocity / a, a * h) * b).orthonormalized()
	global_transform = xf


## 空気の乱れ: 進んだ道のりに沿って変わる風。地面の近くと風の強い日・雲の中で強く、高い空では静か
func _turbulence(dt: float) -> void:
	if rough <= 0.0 or ocean == null:
		gust = Vector3.ZERO
		return
	_gust_x = fmod(_gust_x + (airspeed + 6.0) * dt, 1.0e6)
	var s := (ocean.wind_velocity().length() + 1.5) * rough * clampf(1.2 - agl / 4000.0, 0.15, 1.0) * clampf(agl / 15.0, 0.2, 1.0)
	var x := _gust_x / 100.0
	gust = Vector3(sin(x * 0.83) + 0.6 * sin(x * 2.3 + 1.0) + 0.3 * sin(x * 7.1), 0.7 * (sin(x * 1.13 + 2.0) + 0.6 * sin(x * 3.1) + 0.35 * sin(x * 8.7 + 0.5)),
		sin(x * 0.71 + 4.0) + 0.6 * sin(x * 2.7) + 0.3 * sin(x * 6.3 + 3.0)) * s


func wind_at(p: Vector3) -> Vector3:
	if ocean == null:
		return Vector3.ZERO
	# 地表の摩擦の層: 高さの 1/7 乗で 500 m まで強くなる
	return ocean.wind_velocity() * pow(clampf(p.y, 5.0, 500.0) / 10.0, 0.143) + gust


## 海面の近さで変わらない量 (計器・補助に使う)
func _sense(dt: float) -> void:
	var p := global_position
	var va := linear_velocity - wind_at(p)
	var b := global_transform.basis
	var vb := b.inverse() * va
	airspeed = va.length()
	ias = maxf(-vb.z, 0.0) * sqrt(density(p.y) / RHO0)
	alpha = atan2(-vb.y, -vb.z) if airspeed > 2.0 else 0.0
	beta = asin(clampf(vb.x / airspeed, -1.0, 1.0)) if airspeed > 2.0 else 0.0
	var sf := _surface(p)
	ground_h = sf[0]
	over_water = sf[1] == 1
	agl = p.y - ground_h
	for w in spec.wheels:
		agl = minf(agl, (b * w.pos).y * gear_pos + spec.gear_sink + p.y - ground_h)
	if floats:
		agl = minf(agl, floats.lowest(b) + p.y - ground_h)
	agl = maxf(agl, 0.0)
	if on_ground or in_water:
		_air_t = 0.0
	else:
		_air_t += dt


## 操縦の入力 → 舵・エンジン・脚・フラップ (動く速さに限りがある)
func _actuators(dt: float) -> void:
	var jet := spec.power_kind != AircraftSpec.Power.PROP
	var want := throttle
	if reverse:
		want = 0.7 if on_ground and (jet or spec.prop_reverse) and (on_water or -(global_transform.basis.inverse() * linear_velocity).z > 12.0) else 0.0
	elif _reversed:
		want = 0.0
	if wrecked:
		want = 0.0
	_reversed = on_ground and (reverse or _reversed and spool > 0.05)
	if not spec.heli:
		spool = lerpf(spool, want, 1.0 - exp(-dt / (1.8 if jet and spec.span > 14.0 else (0.9 if jet else 0.35))))
	flap_pos = move_toward(flap_pos, flaps, dt / 6.0)
	if not on_ground or on_water:
		gear_pos = move_toward(gear_pos, 1.0 if gear_down or not spec.retract else 0.0, dt / 5.0)
	spoiler_pos = move_toward(spoiler_pos, 1.0 if spoiler else 0.0, dt / (3.0 if cmd_on and not on_ground else 0.7))
	var e := stick.y
	var a := stick.x
	var r := pedal
	if wrecked:
		e = 0.0
		a = 0.0
		r = 0.0
	elif assist or cmd_on or lift or control != Ctl.COACH or alt_hold:
		var o := _assist(dt)
		e = o.x
		a = o.y
		r = o.z
	else:
		e += trim
	if on_ground and not on_water and not spec.tail_dragger and not wrecked and _tail > 0.0:
		# 引き起こしで尾を打たないように、尾が着く角度の手前で舵をゆるめる
		var b := global_transform.basis
		e = minf(e, maxf((_tail - 0.025 - asin(clampf(-b.z.y, -1.0, 1.0))) / 0.08 - b.x.dot(angular_velocity) * 2.5, -0.4))
	var rate := dt * (6.0 if spec.span < 20.0 else 3.5)
	elevator = move_toward(elevator, clampf(e, -1.0, 1.0), rate)
	aileron = move_toward(aileron, clampf(a, -1.0, 1.0), rate)
	rudder = move_toward(rudder, clampf(r, -1.0, 1.0), rate)
	if spec.span > 18.0:
		if on_ground:
			stab = move_toward(stab, 0.0, dt * 0.01)
		elif _loop:
			# 保つ計算が昇降舵を戻してくれるときだけ。トリムが固定のときに動かすと、機首が上がり続ける
			stab = clampf(stab + elevator * dt * 0.06, -STAB_MAX, STAB_MAX)


## 操縦の補助。スティックは「向きの変わる速さ」を決め、離すとその時の姿勢を保つ。戻り値 (昇降舵, 補助翼, 方向舵)
func _assist(dt: float) -> Vector3:
	var b := global_transform.basis
	var w := b.inverse() * angular_velocity
	var q := 0.5 * density(global_position.y) * maxf(airspeed * airspeed, 25.0)
	var pitch := asin(clampf(-b.z.y, -1.0, 1.0))
	var bank := atan2(-b.x.y, b.y.y)
	var pow_e := 0.0
	var pow_a := 0.0
	var pow_r := 0.0
	for s in spec.strips:
		pow_e += absf(s.ele) * ELE_MAX * s.slope * s.area * maxf(absf(s.pos.z), 0.3 * s.chord if s.main else 0.0)
		pow_a += absf(s.ail) * AIL_MAX * s.slope * s.area * absf(s.pos.x)
		pow_r += absf(s.rud) * RUD_MAX * s.slope * s.area * absf(s.pos.z)
	# 舵いっぱいで出せる角加速度
	var ae := maxf(q * pow_e / spec.inertia.x, 0.05)
	_soft = clampf(ae * 2.0, 0.3, 1.0)
	var aa := maxf(q * pow_a / spec.inertia.z, 0.05)
	var ar := maxf(q * pow_r / spec.inertia.y, 0.05)
	var agile := clampf(14.0 / spec.span, 0.35, 1.6)
	if spec.heli:
		return Vector3(0.0, 0.0, pedal * 0.5 + w.y * 0.5)
	if lift and lift.on() and not on_ground:
		if ias < 0.6 * spec.stall_clean:
			_int = trim
			return Vector3(trim, 0.0, 0.0)
		var aim := lift.aims()
		cmd_pitch = aim.x
		cmd_bank = aim.y
		return _command(dt, ae, aa, ar, pitch, bank)
	if on_ground and airspeed < spec.stall_flap * 1.35 or in_water or on_water:
		_hold_on = false
		_int = lerpf(_int, 0.0, minf(dt, 1.0))
		if on_water:
			return _taxi_water(pitch, bank, w)
		# 地上: 方向舵で向きを保ち、機首上げはそのまま。引き起こしすぎて尾をこすらないように抑える
		var up := stick.y
		if up > 0.0 and not spec.tail_dragger:
			up *= clampf((0.21 - pitch) / 0.08 - w.x * 1.5, 0.0, 1.0)
		if spec.tail_dragger and brake:
			up = maxf(up, 0.8)   # 引いて尾輪を押さえる
		return Vector3(up + trim * 0.6, stick.x - bank * 1.5 - w.z * -0.3, clampf(pedal + w.y * 0.8, -1.0, 1.0))
	var v := maxf(airspeed, 15.0)
	if cmd_on:
		return _command(dt, ae, aa, ar, pitch, bank)
	if control == Ctl.RADIUS:
		return _radius(dt, ae, aa, ar, pitch, bank)
	# 機首
	var direct := control == Ctl.DIRECT
	var nmax := 3.5 if spec.span < 14.0 else 2.2
	var qmax := minf(G * (nmax - 1.0) / v, 0.45 * agile + 0.1)
	var qw := 0.0
	if absf(stick.y) > 0.03:
		qw = stick.y * qmax * (1.0 if stick.y > 0.0 else 0.75)
		_hold_pitch = clampf(pitch + w.x * 0.15, -1.45, 1.45)
		_hold_on = true
	else:
		if not _hold_on:
			_hold_pitch = pitch
			_hold_on = true
		qw = clampf((_hold_pitch - pitch) * 1.6, -qmax, qmax) * cos(bank)
	if alt_hold and absf(stick.y) > 0.03:
		alt_target = global_position.y + linear_velocity.y * 0.5
	# つり合った旋回のあいだ機首が回る分
	if absf(bank) < 1.3 and absf(pitch) < 1.2:
		qw += G / v * tan(bank) * sin(bank) * cos(pitch)
	if alt_hold and absf(stick.y) <= 0.03:
		qw = _path_q(_level_path(alt_target), v, bank)
		_hold_pitch = pitch
	# 音速を超える機体は、舵の角度を固定しておくと、速くなっただけで何十 G も引き起こす (動圧が何百倍にもなる)。
	# 姿勢を保たない設定でも、手を離したら曲がらずにまっすぐ飛ぶように合わせる。トリムを動かした分だけ上下に曲がる
	var free := direct and not hold_attitude and not alt_hold and absf(stick.y) <= 0.03
	var neutral := free and spec.vmax >= 340.0
	if neutral:
		var now := asin(clampf(linear_velocity.y / maxf(linear_velocity.length(), 1.0), -1.0, 1.0))
		var level := cos(now) * cos(bank)
		qw = _load_q(level + (trim - (spec.trim0 if is_nan(_trim_base) else _trim_base)) * 3.0, v, level)
	# 失速の手前で止める
	qw = minf(qw, (_alpha_max() - alpha) * 2.5)
	# 遅いときは、引き続けても機首を上げすぎない (上がっては落ちるのを繰り返さないように)
	var vs := lerpf(spec.stall_clean, spec.stall_flap, flap_pos)
	var slow := clampf((1.3 * vs - ias) / (0.25 * vs), 0.0, 1.0)
	if slow > 0.0 and absf(bank) < 1.2:
		qw = minf(qw, lerpf(qmax, (deg_to_rad(3.0) - pitch) * 1.2, slow))
	var e := 0.0
	if direct and absf(stick.y) > 0.03:
		e = stick.y + _int      # 離したときのつり合いの舵は覚えておく
	elif free and not neutral:
		if _loop:
			# 保つのをやめた所のつり合いを、トリムとして引き継ぐ
			_loop = false
			trim = clampf(_int, -1.0, 1.0)
		e = trim
		_int = trim
	else:
		e = _pitch_loop(qw - w.x, ae, dt, 2.5 if alt_hold or neutral else 2.5 * clampf(ias / 200.0 - 1.0, 0.0, 1.0))
	# 傾き
	var pmax := 1.3 * agile
	var pw := 0.0
	if absf(stick.x) > 0.03:
		pw = stick.x * pmax
		_hold_bank = bank
	else:
		if absf(_hold_bank) < deg_to_rad(6.0):
			_hold_bank = 0.0
		pw = clampf((_hold_bank - bank) * 1.8, -pmax, pmax)
	# 傾く速さ: 右へ傾く = 機体の -Z まわりに正
	var a := (pw + w.z) * 5.0 / aa + pw * 0.25 / agile * (spec.stall_clean / maxf(ias, 10.0))
	if direct and (absf(stick.x) > 0.03 or not hold_attitude):
		a = stick.x
	# 横滑りを消す
	var r := pedal * 0.8 + beta * minf(2.5, 60.0 / ar) + (w.y + G / v * sin(bank) * cos(pitch)) * 1.5 / ar
	return Vector3(e, a, clampf(r, -1.0, 1.0))


## 水の上の舵。手を離していると、滑走にちょうどよい機首の角度を保ち、縦揺れ (ポーポイズ) を抑える
func _taxi_water(pitch: float, bank: float, w: Vector3) -> Vector3:
	var e := stick.y
	if absf(stick.y) < 0.03:
		var go := clampf(floats.speed / (0.35 * spec.stall_flap), 0.0, 1.0)
		var want := cmd_pitch if cmd_on and not is_nan(cmd_pitch) else TRIM_WATER
		e = lerpf(0.5, clampf((want - pitch) * 12.0 - w.x * 4.0 + 0.2, -0.8, 1.0), go)      # 遅いうちは引いて、プロペラと機首を水から離す
	return Vector3(e, clampf(stick.x - bank * 1.5 + w.z * 0.5, -1.0, 1.0), clampf(pedal + w.y * 0.8, -1.0, 1.0))


## 自動操縦の指示 (上昇角・傾き) を追う
func _command(dt: float, ae: float, aa: float, ar: float, pitch: float, bank: float) -> Vector3:
	var w := global_transform.basis.inverse() * angular_velocity
	var v := maxf(airspeed, 15.0)
	var agile := clampf(14.0 / spec.span, 0.35, 1.6)
	var qw := 0.0
	if is_nan(cmd_pitch):
		qw = _path_q(cmd_path, v, bank)
	else:
		var qmax := minf(G * 1.2 / v, 0.45 * agile + 0.1)
		qw = clampf((cmd_pitch - pitch) * 1.6, -qmax, qmax)
	qw = minf(qw, (_alpha_max() - alpha) * 2.5)
	var pmax := 0.6 * agile
	var a := (clampf((cmd_bank - bank) * 1.8, -pmax, pmax) + w.z) * 5.0 / aa
	var r := pedal * 0.8 + beta * minf(2.5, 60.0 / ar) + (w.y + G / v * sin(bank) * cos(pitch)) * 1.5 / ar
	if not is_nan(cmd_yaw) and not on_ground:
		var b := global_transform.basis
		r = clampf(wrapf(cmd_yaw - atan2(-b.z.x, b.z.z), -PI, PI), -0.4, 0.4) * 2.0 / ar + w.y * 1.5 / ar + beta * 0.5
	return Vector3(_pitch_loop(qw - w.x, ae, dt, 2.5), a, clampf(r, -1.0, 1.0))


## 自動操縦をやめて、今の姿勢のまま手に返す
func release_cmd() -> void:
	if not cmd_on:
		return
	cmd_on = false
	cmd_yaw = NAN
	cmd_pitch = NAN
	_hold_on = false
	_hold_bank = atan2(-global_transform.basis.x.y, global_transform.basis.y.y)
	trim = clampf(elevator, -1.0, 1.0)
	_trim_base = trim


func set_control(m: Ctl) -> void:
	if m != control:
		control = m
		_hold_on = false


## quick: つり合いの舵を探す速さの下限 (経路を追うときと、とても速いときは早く合わせる)
func _pitch_loop(err: float, ae: float, dt: float, quick: float) -> float:
	_loop = true
	_int = clampf(_int + err * dt * clampf(4.0 / ae, quick, 6.0), -1.2, 1.2)
	return err * minf(5.0 / ae, 12.0) + _int


## 失速の手前の迎え角 [rad]
func _alpha_max() -> float:
	var wing := spec.wing()
	return (wing.cl_max + spec.flap_cl * flap_pos * 0.4) / wing.slope() + wing.alpha0 - wing.incidence + deg_to_rad(0.5)


## 今の速さで使える荷重倍数。翼が出せる力の 7 割まで、傾き 85° (11.5 G) で頭打ち
func load_limit() -> float:
	var k := ias / maxf(lerpf(spec.stall_clean, spec.stall_flap, flap_pos), 1.0)
	return clampf(0.7 * k * k, 1.02, 11.47)


## 今の速さで、高さを変えずに曲がれる最小の半径 [m]
func min_radius() -> float:
	var n := maxf(load_limit() * 0.9, 1.01)
	return airspeed * airspeed / (G * sqrt(n * n - 1.0))


## 高さ h へ向かう上昇角 [rad]。近づくほどゆるめる
func _level_path(h: float) -> float:
	var v := maxf(airspeed, 15.0)
	var top := minf(0.12 * v, 60.0)
	return asin(clampf((h - global_position.y) * 0.12, -top, top) / v)


## 上昇角 path を追うのに要る、機首の回る速さ [rad/s]。傾いている分の持ち上げも足す
func _path_q(path: float, v: float, bank: float) -> float:
	var now := asin(clampf(linear_velocity.y / maxf(linear_velocity.length(), 1.0), -1.0, 1.0))
	var c := cos(bank)
	if c < 0.05:
		return 0.0
	var lim := load_limit()
	var turn := clampf((path - now) * 0.8 * _soft, -0.5 * G / v, 1.5 * G / v)
	var n := clampf((cos(now) + v * turn / G) / c, -0.5 * lim, lim)
	return _load_q(n, v, cos(now) * c)


## 荷重倍数 n にするための機首の回る速さ。つり合ったときの速さに、迎え角のずれを直す分を足す
func _load_q(n: float, v: float, level: float) -> float:
	var q := maxf(0.5 * density(global_position.y) * v * v, 100.0)
	var per_g := minf(spec.mass * G / (q * spec.wing_area() * spec.wing().slope()), 0.12)
	return G / v * (n - level) + clampf((n - load_factor) * per_g * 2.0 * _soft, -0.6, 0.6)


## 旋回半径の操縦。昇降舵 = 上下に曲がる、補助翼 = 高さを変えずに左右へ曲がる。離すと、まっすぐ飛ぶ
func _radius(dt: float, ae: float, aa: float, ar: float, pitch: float, bank: float) -> Vector3:
	var w := global_transform.basis.inverse() * angular_velocity
	var v := maxf(airspeed, 15.0)
	var lim := load_limit()
	var now := asin(clampf(linear_velocity.y / maxf(linear_velocity.length(), 1.0), -1.0, 1.0))
	var qw := 0.0
	if absf(stick.y) > 0.03:
		var lift := 1.0 / maxf(cos(bank), 0.1) - 1.0 if absf(bank) < 1.5 and absf(pitch) < 1.2 else 0.0
		var n := clampf(1.0 + lift + stick.y * (lim - 1.0 if stick.y > 0.0 else 0.5 * lim + 1.0), -0.5 * lim, lim)
		qw = _load_q(n, v, cos(now) * cos(bank))
		_hold_on = false
	else:
		if not _hold_on:
			_hold_on = true
			_hold_path = now if absf(now) > deg_to_rad(2.0) else NAN
			_hold_alt = global_position.y
			if alt_hold:
				alt_target = global_position.y
		if alt_hold:
			_hold_alt = alt_target
		qw = _path_q(_level_path(_hold_alt) if alt_hold or is_nan(_hold_path) else _hold_path, v, bank)
	qw = minf(qw, (_alpha_max() - alpha) * 2.5)
	_hold_pitch = pitch
	var pmax := 1.3 * clampf(14.0 / spec.span, 0.35, 1.6)
	var pw := 0.0
	# 真上・真下を向いているときと、宙返りの間は、傾きを直さない (回るのを止めるだけ)
	if absf(pitch) < 1.2 and not (absf(stick.y) > 0.03 and absf(bank) > 1.5 and absf(stick.x) <= 0.03):
		var want := 0.0
		if absf(stick.x) > 0.03:
			var n := maxf(lim * 0.9, 1.01)
			want = atan(stick.x * sqrt(n * n - 1.0))
		pw = clampf((want - bank) * 2.5, -pmax, pmax)
	_hold_bank = 0.0
	var a := (pw + w.z) * 5.0 / aa
	var r := pedal * 0.8 + beta * minf(2.5, 60.0 / ar) + (w.y + G / v * sin(bank) * cos(pitch)) * 1.5 / ar
	return Vector3(_pitch_loop(qw - w.x, ae, dt, 2.5), a, clampf(r, -1.0, 1.0))


## トリム: 機首を上げる (正)・下げる。姿勢を保っている間は、保つ角度を動かす
func nudge_trim(d: float) -> void:
	trim = clampf(trim + d, -1.0, 1.0)
	_hold_pitch = clampf(_hold_pitch + d * 0.4, -1.45, 1.45)
	if not is_nan(_hold_path):
		_hold_path += d * 0.4
	elif not alt_hold:
		_hold_alt += d * 100.0
	if alt_hold:
		alt_target += d * 100.0


## 今の速さと姿勢で、手を離してもつり合うようにトリムを合わせる
func auto_trim() -> void:
	trim = clampf(elevator, -1.0, 1.0)
	_trim_base = trim
	_int = trim
	_hold_pitch = asin(clampf(-global_transform.basis.z.y, -1.0, 1.0))
	_hold_bank = 0.0


## エンジンのグループ (1〜4) を使っているか。[0] は使わない
var group_on := [true, true, true, true, true]


func max_thrust(v: float, h: float) -> float:
	var t := 0.0
	for e in spec.engines:
		t += _thrust(e, v, h) * maxf(-e.dir.z, 0.0) * (1.0 if group_on[clampi(e.group, 0, 4)] else 0.0)
	return t


func _thrust(e: AircraftSpec.Motor, v: float, h: float) -> float:
	return spec.motor_thrust(e, v, h, spool)


## 気流とエンジンの力とモーメント (世界の座標、重心まわり)
func _air_forces(b: Basis) -> Array:
	var p := global_position
	var rho := density(p.y)
	var bi := b.inverse()
	var vb := bi * (linear_velocity - wind_at(p))   # 機体の座標での対気速度
	var w := bi * angular_velocity
	var F := Vector3.ZERO
	var M := Vector3.ZERO
	var speed := vb.length()
	var fwdv := maxf(-vb.z, 0.0)
	# ---- エンジン ----
	var slip := 0.0
	for e in spec.engines:
		var t := _thrust(e, fwdv, p.y) * spool
		if _reversed and on_ground:
			t *= -0.45 if e.reverse else 0.0
		if not group_on[clampi(e.group, 0, 4)]:
			continue
		var f := e.dir * t
		F += f
		M += e.pos.cross(f)
		if spec.power_kind == AircraftSpec.Power.PROP and absf(e.pos.x) < 0.2 * spec.span and t > 0.0:
			var A := PI * e.prop_r * e.prop_r
			slip = maxf(slip, (sqrt(fwdv * fwdv + 2.0 * t / (rho * A)) - fwdv) * (0.85 if absf(e.pos.x) < 0.5 else 0.3))
	# ---- 翼 ----
	var wing := spec.wing()
	var eps := 2.0 * _clw / (PI * maxf(wing.aspect(), 1.0)) * 0.9
	# 地面効果: 翼幅より低いと誘導抗力と吹き下ろしが減る
	var hb := maxf(agl + 0.1 * spec.height, 0.05) / spec.span * 16.0
	var ge := hb * hb / (1.0 + hb * hb)
	var cd_wave := spec.wave_drag(speed / sound(p.y)) if speed > 150.0 else 0.0
	var sum_cl := 0.0
	var sum_a := 0.0
	var sum_s := 0.0
	for s in spec.strips:
		var v := vb + w.cross(s.pos)
		if s.tail and slip > 0.0:
			v.z -= slip
		var u := v.dot(s.fwd)
		var n := v.dot(s.nrm)
		var v2 := u * u + n * n
		if v2 < 0.5:
			continue
		var al := atan2(-n, u) - s.wash * eps * ge
		var de := s.ele * elevator * ELE_MAX + s.ail * aileron * AIL_MAX + s.rud * rudder * RUD_MAX + (signf(s.ele) * stab if s.tail else 0.0)
			# 下げた角で上がる揚力は、最大揚力が増える分の一部 (残りは、失速するまでの迎角が増える分。スラットなど)
		var dcl := s.flap * flap_pos * spec.flap_cl * FLAP_SHIFT - (0.55 * spoiler_pos * spec.spoiler_k if s.main else 0.0)
		var a0 := al - s.alpha0
		var lin := s.slope * (a0 + de) + dcl
		var top := s.cl_max + maxf(s.flap * flap_pos * spec.flap_cl, 0.0)
		# 失速: 迎角が cl_max に届いた所から、平板の式へなめらかに移る
		var ast := (top - dcl) / s.slope
		var over := clampf((absf(a0 + de) - ast) / 0.16, 0.0, 1.0)
		over = over * over * (3.0 - 2.0 * over)
		var cl := lerpf(clampf(lin, -top * 1.04, top * 1.04), 1.05 * sin(2.0 * al), over)
		var cd := s.cd0 + s.k * cl * cl * (ge if s.main else 1.0) + over * 1.7 * sin(al) * sin(al) + absf(de) * 0.05 \
			+ s.flap * flap_pos * flap_pos * 0.09 + (0.09 * spoiler_pos * spec.spoiler_k + cd_wave if s.main else 0.0)
		var q := 0.5 * rho * v2 * s.area
		var inv := 1.0 / sqrt(v2)
		# 気流の向き (短冊の断面の中) と、それに垂直な揚力の向き
		var dv := (s.fwd * u + s.nrm * n) * inv
		var lift := (s.nrm * u - s.fwd * n) * inv
		var f := lift * (cl * q) - dv * (cd * q)
		F += f
		M += s.pos.cross(f)
		if s.main:
			sum_cl += cl * s.area
			sum_s += s.area
			sum_a += over * s.area
			# 翼弦の方向の減衰 (Cmq = -π/4) と、エレボンの揚力が後ろにかかる分
			M.x -= PI / 16.0 * rho * sqrt(v2) * s.area * s.chord * s.chord * w.x
			if s.ele != 0.0:
				M.x -= s.slope * s.ele * elevator * ELE_MAX * q * 0.3 * s.chord
	_clw = lerpf(_clw, sum_cl / maxf(sum_s, 0.01), 0.35)
	stalled = sum_a / maxf(sum_s, 0.01)
	# ---- 胴体と脚 ----
	var q0 := 0.5 * rho * speed
	F -= vb * (q0 * (spec.cd_body + spec.cd_gear * gear_pos))
	var side := spec.length * spec.body_height * 0.65
	F.x -= 0.5 * rho * vb.x * (absf(vb.x) * 0.8 + speed * 0.12) * side
	F.y -= 0.5 * rho * vb.y * absf(vb.y) * 0.6 * spec.length * spec.body_width * 0.65
	# 胴体が回るときの空気の抵抗
	var L3 := pow(spec.length, 3.0)
	M.y -= 0.5 * rho * speed * w.y * side * spec.length * 0.02 * spec.length + 0.004 * rho * L3 * spec.length * spec.body_height * w.y * absf(w.y)
	F = b * F
	aero_y = F.y
	if lift:
		var up := lift.force(self)
		F += b.y * up
		M += lift.torque(self, b, w, up)
	return [F, b * M]


# ---------------------------------------------------------------- 地面・海・甲板

## 点 p の下の面: [高さ, 種類 (0 陸 1 海 2 甲板), その面の速さ, 着艦ワイヤーのあたりか]
func _surface(p: Vector3) -> Array:
	if get_deck.is_valid():
		var d: Dictionary = get_deck.call(p)
		if not d.is_empty() and p.y > d["y"] - 3.0:
			return [d["y"], 2, d["vel"], d["wire"]]
	var h := _runway_height(p)
	if not is_nan(h):
		return [h, 0, Vector3.ZERO, false]
	if terrain:
		h = terrain.height_at(p)
	if not is_nan(h) and h > 0.0:
		if floats and terrain is Terrain:
			# 湖・ダム・高い川の水面にも降りられる
			var lake: float = terrain.water_level_at(p)
			if lake > 0.3 and absf(lake - h) < 3.0:
				return [h, 1, Vector3.ZERO, false]
		return [h, 0, Vector3.ZERO, false]
	var sea := 0.0
	if ocean and p.y < 60.0:
		sea = ocean.height_at(p.x, p.z)
	return [sea, 1, Vector3.ZERO, false]


## まわりの滑走路。地形のタイルがまだ読めていなくても、海面より低い空港でも、滑走路の上に立てるように
func set_runways(l: Array[Airports.Runway]) -> void:
	_runways = l
	_strips.clear()
	for rw in l:
		var a := rw.end(0)
		var d := rw.dir(0)
		_strips.append([Vector2(a.x, a.z), Vector2(d.x, d.z), maxf(rw.length(), 1.0), rw.width * 0.5 + Airports.CORE, rw.h1, rw.h2])


## p が滑走路 (と、まわりの平らな所) の上ならその高さ。違えば NAN
func _runway_height(p: Vector3) -> float:
	var best := INF
	var h := NAN
	for s in _strips:
		var q := Vector2(p.x, p.z) - (s[0] as Vector2)
		var d: Vector2 = s[1]
		var x := q.dot(d)
		var side := absf(q.cross(d))
		if x > -Airports.CORE and x < s[2] + Airports.CORE and side < s[3] and side < best:
			best = side
			h = lerpf(s[4], s[5], clampf(x / s[2], 0.0, 1.0))
	return h


## フロート・艇体と、水に浸かった車輪・錨の力
func _water(ahead: float) -> Array:
	var xf := global_transform
	var r := floats.force(self, xf, ahead)
	var F: Vector3 = r[0]
	var M: Vector3 = r[1]
	var b := xf.basis
	on_water = floats.share > (0.004 if on_water else 0.02)
	if not on_water:
		anchor.x = NAN
		return r
	var why := ""
	var at := xf.origin + b * spec.floats[0].pos
	if floats.shock > 7.0:
		why = "着水が激しすぎて壊れました"
	elif floats.dive > 1.05 and floats.speed > maxf(0.75 * spec.stall_flap, 14.0):
		why = "前のめりに水へ突っ込みました"
	if why != "":
		_wreck(at, linear_velocity.length(), why)
	if gear_pos > 0.3 and spec.retract:
		# 脚を出したまま水に触れると、車輪が水をつかんで前へつんのめる
		for w in spec.wheels:
			var q := b * w.pos
			var pen := ground_h - xf.origin.y - q.y
			if pen > 0.0:
				var v := linear_velocity + angular_velocity.cross(q)
				var f := -v * (0.5 * PlaneFloats.RHO * 0.0009 * pow(spec.mass, 0.55) * minf(pen / 0.4, 1.0) * gear_pos * v.length())
				F += f
				M += q.cross(f)
	if is_finite(anchor.x):
		# 錨: 船首から綱で引く。だから風上を向いて止まる
		var fl := spec.floats[0]
		var q := b * (fl.pos + Vector3(0.0, fl.rise, -fl.bow))
		var d := xf.origin + q - anchor
		d.y = 0.0
		var slack := maxf(d.length() - 0.3 * spec.length, 0.0)
		var v := linear_velocity + angular_velocity.cross(q)
		v.y = 0.0
		if slack > 0.0:
			var f := -d.normalized() * minf(spec.mass * 0.15 * slack, spec.mass * 1.5) - v * spec.mass * 0.4
			F += f
			M += q.cross(f)
	return [F, M]


func drop_anchor(on: bool) -> void:
	var fl := spec.floats[0]
	anchor = global_transform * (fl.pos + Vector3(0.0, fl.rise, -fl.bow)) if on else Vector3(NAN, NAN, NAN)


## 水の上では、フロートの中にある胴体の点は見ない (浮力は PlaneFloats が出している)
func _in_float(p: Vector3) -> bool:
	for f in spec.floats:
		if absf(p.x - f.pos.x) < 0.75 * f.beam and p.z > f.pos.z - f.bow * 1.1 and p.z < f.pos.z + f.aft * 1.4 and p.y < f.pos.y + maxf(f.depth, f.rise) + 0.1:
			return true
	return false


func _contacts(xf: Transform3D, dt: float) -> Array:
	var F := Vector3.ZERO
	var M := Vector3.ZERO
	var b := xf.basis
	var touch := false
	var deck := false
	var W := spec.mass * G
	var was := on_ground
	if gear_pos > 0.5:
		for i in spec.wheels.size():
			var wh := spec.wheels[i]
			var r := b * wh.pos
			var p := xf.origin + r
			var sf := _surface(p + b.y * spec.gear_sink)
			var pen: float = sf[0] - p.y
			if pen <= 0.0 or sf[1] == 1:
				compress[i] = 0.0
				continue
			compress[i] = minf(pen, spec.gear_sink * 3.0)
			var v: Vector3 = linear_velocity + angular_velocity.cross(r) - sf[2]
			# 重さの割合に合わせたばね。底づきからは硬くなる
			var k := W * wh.share / spec.gear_sink
			var bump := maxf(pen - spec.gear_sink * 2.2, 0.0)
			var N := k * pen + k * 5.0 * bump - 2.0 * 0.55 * sqrt(k * spec.mass * wh.share) * v.y
			N = clampf(N, 0.0, W * 6.0)
			if -v.y > 7.5 and not was:
				_wreck(p, -v.y, "着地が激しすぎて壊れました")
			touch = true
			deck = deck or sf[1] == 2
			# 車輪の向き
			var fw := Vector3(-b.z.x, 0.0, -b.z.z).normalized()
			if wh.steer:
				var sp := maxf(absf(v.dot(fw)), 1.0)
				var ang := clampf(pedal + (rudder * 0.3 if assist or cmd_on else 0.0), -1.0, 1.0) * clampf(9.0 / sp, 0.05, 1.0) * 0.9 * (1.0 if wh.pos.z < 0.0 else -1.0)   # 尾輪は前輪と逆へ切る
				fw = fw.rotated(Vector3.UP, -ang)
			var rt := Vector3(-fw.z, 0.0, fw.x)
			var vf := v.dot(fw)
			var vs := v.dot(rt)
			var mu := 0.02
			if wh.brake and brake:
				mu = 0.45
				if spec.tail_dragger and (assist or cmd_on):
					# 前のめりにならないよう、尾が浮いたら緩める
					mu *= clampf((asin(clampf(-b.z.y, -1.0, 1.0)) - 0.02) / 0.12, 0.05, 1.0)
			if sf[1] == 2 and sf[3] and not wh.steer and throttle < 0.5 and vf > 2.0 and spec.span < 25.0:
				# 着艦ワイヤー
				mu = 2.6
			var ff := -mu * N * clampf(vf / 0.4, -1.0, 1.0)
			var slip := atan2(vs, maxf(absf(vf), 2.0))
			var fs := -0.8 * N * clampf(slip / 0.12, -1.0, 1.0)
			var f := Vector3(0, N, 0) + fw * ff + rt * fs
			F += f
			M += r.cross(f)
	# 機体そのもの
	var wet := false
	for i in spec.hull.size():
		var r := b * spec.hull[i]
		var p := xf.origin + r
		var sf := _surface(p + Vector3(0.0, 0.5, 0.0))
		var pen: float = sf[0] - p.y
		if pen <= 0.0:
			continue
		var v: Vector3 = linear_velocity + angular_velocity.cross(r) - sf[2]
		if sf[1] == 1:
			if floats and not wrecked and _in_float(spec.hull[i]):
				continue
			# 水: 浮力と抵抗。速く突っ込むと壊れる
			wet = true
			if v.length() > maxf(1.05 * spec.stall_clean, 28.0) or -v.y > 5.0:
				_wreck(p, v.length(), "海に墜落しました")
			var share := W * 1.7 / spec.hull.size()
			var f := Vector3(0, share * minf(pen / (0.25 * spec.body_height + 0.2), 1.5), 0)
			f -= v * (spec.mass / spec.hull.size()) * minf(0.5 + 0.09 * v.length(), 6.0) * minf(pen * 2.0, 1.0)
			F += f
			M += r.cross(f)
			continue
		var hit := -v.y
		# 走っていて尾をこすっただけなら壊れない
		if hit > (7.0 if was and _air_t < 0.5 and linear_velocity.y > -3.5 else 3.5) or (v.length() > 25.0 and pen > 1.2):
			_wreck(p, v.length(), "墜落しました")
		var k := W * 0.6 / 0.12
		var N := clampf(k * pen - 0.9 * sqrt(k * spec.mass) * v.y, 0.0, W * 5.0)
		var h := Vector3(v.x, 0.0, v.z)
		var f := Vector3(0, N, 0) - h / maxf(h.length(), 0.6) * N * (0.75 if wrecked else 0.45)
		F += f
		M += r.cross(f)
		touch = true
	if wet:
		# 水に浸かると揺れが収まる
		M -= angular_velocity * spec.inertia.x * 1.5
		if not in_water and not wrecked and floats == null:
			message.emit("着水しました。浮いているあいだは「出発」からやり直せます")
	in_water = wet and (floats == null or wrecked)
	touch = touch or on_water
	if touch and not was and _air_t > 1.0 and not wrecked:
		touched_down.emit(-linear_velocity.y * 196.85, not deck)
	on_ground = touch
	on_deck = deck
	return [F, M]


func _wreck(p: Vector3, speed: float, why: String) -> void:
	if wrecked:
		return
	wrecked = true
	throttle = 0.0
	message.emit(why)
	crashed.emit(p, speed)


func info() -> Dictionary:
	var b := global_transform.basis
	return {
		"ias_kn": ias * 1.943844,
		"tas_kn": airspeed * 1.943844,
		"gs_kn": Vector2(linear_velocity.x, linear_velocity.z).length() * 1.943844,
		"mach": airspeed / sound(global_position.y),
		"alt_ft": global_position.y * 3.28084,
		"agl_ft": agl * 3.28084,
		"vs_fpm": linear_velocity.y * 196.85,
		"heading_deg": fposmod(rad_to_deg(atan2(-b.z.x, b.z.z)), 360.0),
		"pitch_deg": rad_to_deg(asin(clampf(-b.z.y, -1.0, 1.0))),
		"bank_deg": rad_to_deg(atan2(-b.x.y, b.y.y)),
		"alpha_deg": rad_to_deg(alpha),
		"beta_deg": rad_to_deg(beta),
		"g": load_factor,
	}


func geo_rebase(sh: Geo.Shift) -> void:
	global_position = sh.v3(global_position)
	set_runways(_runways)
	if lift:
		lift.at = sh.v3(lift.at)
	anchor = sh.v3(anchor)
	reset_physics_interpolation()
