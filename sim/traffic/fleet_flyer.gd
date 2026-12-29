class_name FleetFlyer
extends Node3D
## 保存した飛行機・宇宙船 1 機の自動飛行。空気の力は計算せず (重いので)、決まった飛び方をなぞる:
## - 空港が近ければ、離陸 → 上昇 → 巡航、または進入 → 着陸 → 滑走路の脇で休む → 離陸の位置まで地上を走る → 離陸
## - 近くに空港が無い・車輪が無い・重力場機関の宇宙船は、空を横切る
## - 宇宙では、見ている機体 (lead) から見た位置で動く。世界の原点は宇宙船に付いて動くため
## 向き psi は北 (-Z) = 0、時計回り [rad]

enum Phase { CRUISE, TAKEOFF, APPROACH, ROLL, TAXI, WAIT, SPACE }

const G := 9.80665
## 進入の角度 (3°) と、接地をねらう所 (滑走路の端から) [m]
const GLIDE := 0.0524
const AIM := 300.0

var stand: FleetStand
var phase: int = Phase.CRUISE
var pos := Vector3.ZERO
var psi := 0.0
var v := 0.0
var vy := 0.0
var pitch := 0.0
var bank := 0.0
var gone := false
## レーダー・海図 (radar_target) が読む
var radar_radius := 15.0
var linear_velocity := Vector3.ZERO

## 地面・海面の高さ (Vector3) -> float。地形がまだ無い所は NAN
var height := func(_p: Vector3) -> float: return 0.0
## 行き先と高さ
var goal := Vector2.ZERO
var alt := 500.0
## 滑走路: 入る端・向こうの端 (高さつき)、幅、番号
var rw_a := Vector3.ZERO
var rw_b := Vector3.ZERO
var rw_w := 45.0
var rw_id := -1
var path: PackedVector2Array = []
## 宇宙: lead から見た位置と速度
var lead: Node3D
var off := Vector3.ZERO
var rel := Vector3.ZERO
var _wait := 0.0
var _t := 0.0
var _floor := 0.0
var _ground := NAN
## 見た目: プロペラ・脚・炎。脚は 1 = 下りている
var rig: FleetRig
var gear := 0.0
var spool := 0.6
var flame := 0.0
var _burn := 0.0


func setup(f: FleetStand) -> void:
	stand = f
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	radar_radius = maxf(0.5 * f.length, 8.0)
	var mi := f.visual(250.0, 5000.0, 30000.0)
	add_child(mi)
	rig = FleetRig.new()
	add_child(rig)
	rig.setup(f, mi.visibility_range_end)
	# 航空灯: 右の翼端 緑、左 赤、尾 白
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := cos(deg_to_rad(55.0))
	var bb := mi.get_aabb()
	var mid := bb.get_center()
	for s in [1.0, -1.0]:
		TrafficLights._add(st, Vector3(mid.x + s * bb.size.x * 0.5, mid.y, mid.z), Vector3(s * sin(0.96), 0.0, -cos(0.96)), c, TrafficLights.GREEN if s > 0.0 else TrafficLights.RED)
	TrafficLights._add(st, Vector3(mid.x, mid.y, bb.end.z), Vector3(0, 0, 1), cos(deg_to_rad(70.0)), TrafficLights.WHITE)
	var l := MeshInstance3D.new()
	l.mesh = st.commit()
	l.material_override = TrafficLights.material()
	l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(l)


func fwd() -> Vector2:
	return Vector2(sin(psi), -cos(psi))


func on_ground() -> bool:
	return phase in [Phase.TAKEOFF, Phase.ROLL, Phase.TAXI, Phase.WAIT]


# ---------------------------------------------------------------- 飛び始め

## 空を横切る
func start_cruise(from: Vector2, to: Vector2, above: float) -> void:
	phase = Phase.CRUISE
	goal = to
	alt = above
	v = cruise_speed()
	psi = atan2(to.x - from.x, -(to.y - from.y))
	pos = Vector3(from.x, above, from.y)
	_look_ahead()
	pos.y = maxf(alt, _floor)
	_place()


func set_runway(a: Vector3, b: Vector3, width: float, id: int) -> void:
	rw_a = a
	rw_b = b
	rw_w = width
	rw_id = id


func _dir() -> Vector2:
	return Vector2(rw_b.x - rw_a.x, rw_b.z - rw_a.z).normalized()


func _len() -> float:
	return Vector2(rw_b.x - rw_a.x, rw_b.z - rw_a.z).length()


## 滑走路の軸に沿った位置 (x = 入る端から先へ、y = 右へ) [m]
func _along(p: Vector3) -> Vector2:
	var d := _dir()
	var r := Vector2(p.x - rw_a.x, p.z - rw_a.z)
	return Vector2(r.dot(d), r.dot(Vector2(-d.y, d.x)))


func _at(s: float, side := 0.0) -> Vector2:
	var d := _dir()
	return Vector2(rw_a.x, rw_a.z) + d * s + Vector2(-d.y, d.x) * side


## 離陸を始める位置 (端から)
func _line_up() -> float:
	return 40.0 + 0.5 * stand.length


## この長さの滑走路で離着陸できるか
static func fits(f: FleetStand, runway: float) -> bool:
	return f.wheels and runway - f.length - 40.0 > pow(f.v_rotate, 2.0) / (2.0 * _accel_max()) * 1.25 \
		and runway - AIM > pow(f.v_approach, 2.0) / (2.0 * 3.0) * 1.2


static func _accel_max() -> float:
	return 4.0


func start_takeoff() -> void:
	phase = Phase.TAKEOFF
	var p := _at(_line_up())
	pos = Vector3(p.x, 0.0, p.y)
	psi = atan2(_dir().x, -_dir().y)
	v = 0.0
	pitch = stand.stand_pitch
	pos.y = _ground_y() + _stand_h()
	gear = 1.0
	_place()


## 滑走路の延長線の上、端から dist [m] 手前から進入する
func start_approach(dist: float) -> void:
	phase = Phase.APPROACH
	var p := _at(-dist)
	psi = atan2(_dir().x, -_dir().y)
	v = stand.v_approach * 1.05
	pos = Vector3(p.x, rw_a.y + (dist + AIM) * tan(GLIDE) + stand.stand_h, p.y)
	pitch = deg_to_rad(3.0)
	_place()


## 宇宙: lead のそばを、相対の速さ r で通り過ぎる
func start_space(l: Node3D, o: Vector3, r: Vector3, facing: Vector3) -> void:
	phase = Phase.SPACE
	lead = l
	off = o
	rel = r
	basis = Basis.looking_at(facing, Vector3.UP)
	position = l.global_position + off


# ---------------------------------------------------------------- 1 コマ

func step(dt: float) -> void:
	_move(dt)
	_animate(dt)


## プロペラの回転、脚の上げ下げ、噴射の強さを、飛び方に合わせる
func _animate(dt: float) -> void:
	# 脚: 地面から 60 m 上がったら 5 秒ほどでしまい、進入中は接地の 40 秒くらい前に出す
	var down := on_ground()
	if phase == Phase.APPROACH:
		down = -_along(pos).x < v * 40.0
	elif phase == Phase.CRUISE and gear > 0.0 and rw_id >= 0:
		down = pos.y - rw_b.y - stand.stand_h < 60.0
	gear = move_toward(gear, 1.0 if down else 0.0, dt / 5.0)
	var climbing := phase == Phase.CRUISE and vy > 3.0
	var want: float = {Phase.TAKEOFF: 1.0, Phase.APPROACH: 0.35, Phase.ROLL: 0.15, Phase.TAXI: 0.15, Phase.WAIT: 0.05, Phase.SPACE: 0.6}.get(phase, 0.85 if climbing else 0.65)
	spool = move_toward(spool, want, 0.25 * dt)
	flame = spool
	if phase == Phase.SPACE and not stand.gravity:
		# 宇宙ではふつうのロケットは惰性で飛ぶ。ときどき噴いて少しずつ速くなる
		_burn = fmod(_burn + dt, 60.0)
		flame = 1.0 if _burn < 25.0 else 0.0
		rel -= basis.z * 0.5 * flame * dt
	# 再燃焼装置は離陸から、高さ 300 m くらいまで
	var ab := phase == Phase.TAKEOFF or climbing and rw_id >= 0 and pos.y - rw_b.y < 300.0
	rig.update(dt, spool, gear, flame, ab)


func _move(dt: float) -> void:
	match phase:
		Phase.SPACE:
			if not is_instance_valid(lead):
				gone = true
				return
			off += rel * dt
			position = lead.get_global_transform_interpolated().origin + off
			return
		Phase.CRUISE:
			_cruise(dt)
		Phase.TAKEOFF:
			_takeoff(dt)
		Phase.APPROACH:
			_approach(dt)
		Phase.ROLL:
			_roll(dt)
		Phase.TAXI, Phase.WAIT:
			_taxi(dt)
	var f := fwd()
	linear_velocity = Vector3(f.x * v, vy, f.y * v)
	pos += linear_velocity * dt
	if on_ground():
		var y := _ground_y() + _stand_h()
		pos.y = lerpf(pos.y, y, 1.0 - exp(-4.0 * dt))
	_place()


func _place() -> void:
	position = pos
	basis = Basis(Vector3.UP, -psi) * Basis(Vector3.RIGHT, pitch) * Basis(Vector3.BACK, -bank)


## 向きを want [rad] へ (飛んでいるとき)。飛行機は傾けて曲がり、ヘリ・重力場機関はゆっくり向きを変える
func _steer(want: float, dt: float) -> void:
	var err := wrapf(want - psi, -PI, PI)
	var top := deg_to_rad(8.0 if stand.gravity else (15.0 if stand.heli else 25.0))
	var b := clampf(err * 1.2, -top, top)
	bank = lerpf(bank, b, 1.0 - exp(-dt / (3.0 if stand.length > 40.0 else 1.5)))
	psi = wrapf(psi + G * tan(bank) / maxf(v, 12.0) * dt, -PI, PI)


## 山にぶつからない高さ (60 秒先まで)
func _look_ahead() -> void:
	var f := fwd()
	var top := 0.0
	for t in [0.0, 8.0, 16.0, 25.0, 35.0, 47.0, 60.0]:
		var h: float = height.call(pos + Vector3(f.x, 0.0, f.y) * v * t)
		if not is_nan(h):
			top = maxf(top, h)
	_floor = top + (120.0 if stand.heli else 200.0) + 0.5 * stand.length


## 低い空 (3000 m より下) では 250 ノットまで (航空法・ICAO の決まり)。遅く飛べない機体は、その機体の安全な速さ
func cruise_speed() -> float:
	return stand.speed if alt > 3000.0 or stand.gravity else minf(stand.speed, maxf(128.6, 1.5 * stand.v_approach))


func _cruise(dt: float) -> void:
	var to := goal - Vector2(pos.x, pos.z)
	if to.length() < maxf(400.0, v * 4.0):
		gone = true
		return
	_steer(atan2(to.x, -to.y), dt)
	v = move_toward(v, cruise_speed(), 1.2 * dt)
	_t -= dt
	if _t <= 0.0:
		_t = 2.0
		_look_ahead()
	var climb := 6.0 if stand.heli else clampf(v * 0.11, 3.0, 22.0)
	var want := clampf((maxf(alt, _floor) - pos.y) * 0.12, -0.6 * climb, climb)
	vy = move_toward(vy, want, (0.8 if stand.length > 40.0 else 2.0) * dt)
	# 遅いほど迎角が大きい
	var aoa := 0.0 if stand.heli or stand.gravity else deg_to_rad(7.0) * pow(clampf(stand.v_approach / maxf(v, 1.0), 0.0, 1.0), 2.0)
	pitch = lerpf(pitch, atan2(vy, v) + aoa, 1.0 - exp(-dt / 1.5))


## 地面の高さ。滑走路の上は両端の高さから、外は地形から
func _ground_y() -> float:
	var a := _along(pos)
	var rwy := lerpf(rw_a.y, rw_b.y, clampf(a.x / maxf(_len(), 1.0), 0.0, 1.0))
	if absf(a.y) < 0.5 * rw_w + 5.0:
		return rwy
	_t -= get_process_delta_time()
	if _t <= 0.0 or is_nan(_ground):
		_t = 0.2
		_ground = height.call(pos)
	return rwy if is_nan(_ground) else _ground


## 地上での重心の高さ (機首を上げると後ろの車輪を軸に回るが、差は小さいので同じとみなす)
func _stand_h() -> float:
	return stand.stand_h


## 滑走路の中心線の上を先へ向ける
func _keep_centre(dt: float) -> void:
	var a := _along(pos)
	var d := atan2(_dir().x, -_dir().y)
	var err := wrapf(d - atan2(a.y, 80.0) - psi, -PI, PI)
	psi = wrapf(psi + clampf(err, -0.15, 0.15) * minf(v / 10.0, 1.0) * dt * 2.0, -PI, PI)


func _takeoff(dt: float) -> void:
	bank = move_toward(bank, 0.0, dt * 0.3)
	vy = 0.0
	_keep_centre(dt)
	var room := _len() - _line_up()
	var a := clampf(pow(stand.v_rotate, 2.0) / (2.0 * room * 0.6), 1.7, _accel_max())
	v += a * dt * clampf(0.2 + v / 8.0, 0.0, 1.0)
	if v < stand.v_rotate:
		pitch = move_toward(pitch, 0.0 if v > 0.6 * stand.v_rotate else stand.stand_pitch, 0.05 * dt)
		return
	pitch = move_toward(pitch, deg_to_rad(9.0), deg_to_rad(3.0) * dt)
	if pitch > deg_to_rad(6.0):
		# 浮いた。まっすぐ少し上がってから、行き先へ向く
		phase = Phase.CRUISE
		vy = 0.5
		_t = 0.0


## 飛び立ったあとの行き先と高さを決めておく
func set_exit(to: Vector2, above: float) -> void:
	goal = to
	alt = above


func _approach(dt: float) -> void:
	var a := _along(pos)
	var d := atan2(_dir().x, -_dir().y)
	_steer(d - atan2(a.y, 400.0), dt)
	v = move_toward(v, stand.v_approach, 0.5 * dt)
	var agl := pos.y - _stand_h() - lerpf(rw_a.y, rw_b.y, clampf(a.x / maxf(_len(), 1.0), 0.0, 1.0))
	var line := (AIM - a.x) * tan(GLIDE)
	var sink := v * tan(GLIDE) + clampf((agl - line) * 0.15, -2.0, 2.0)
	var flare := clampf(agl / clampf(v * 0.2, 4.0, 14.0), 0.0, 1.0)
	vy = -lerpf(0.6, sink, flare)
	pitch = lerpf(pitch, deg_to_rad(lerpf(5.0, 2.5, flare)), 1.0 - exp(-dt))
	if agl <= 0.05:
		phase = Phase.ROLL
		vy = 0.0


## 着陸をやめて上がる (滑走路に人がいるとき)
func go_around() -> void:
	phase = Phase.CRUISE
	_t = 0.0


func _roll(dt: float) -> void:
	vy = 0.0
	bank = move_toward(bank, 0.0, dt * 0.2)
	pitch = move_toward(pitch, stand.stand_pitch, deg_to_rad(2.0) * dt)
	_keep_centre(dt)
	var left := maxf(_len() - _along(pos).x - 60.0, 10.0)
	v -= clampf(v * v / (2.0 * left), 1.6, 5.0) * dt
	if v <= 8.0:
		_park()


## 滑走路の脇へ出て休み、離陸の位置へ戻る道を決める。脇が海なら滑走路の上を戻る
func _park() -> void:
	phase = Phase.TAXI
	_wait = randf_range(30.0, 70.0)
	var s := clampf(_along(pos).x + 60.0, 100.0, _len() - 30.0)
	var w := 0.5 * rw_w + 0.5 * stand.beam + 12.0
	for side: float in [w, -w]:
		var ok := true
		for k in 6:
			var p := _at(lerpf(_line_up() * 0.5, s, k / 5.0), side)
			var h: float = height.call(Vector3(p.x, 0.0, p.y))
			if is_nan(h) or absf(h - lerpf(rw_a.y, rw_b.y, lerpf(0.0, s, k / 5.0) / _len())) > 2.5 or h < 0.5:
				ok = false
				break
		if ok:
			path = PackedVector2Array([_at(s, side), _at(maxf(s - 120.0, 50.0), side), _at(_line_up() * 0.5, side), _at(_line_up() * 0.5 + 5.0), _at(_line_up() + 25.0)])
			return
	_wait = minf(_wait, 5.0)
	path = PackedVector2Array([_at(s), _at(maxf(s - 120.0, 50.0), 10.0), _at(_line_up() * 0.5, 10.0), _at(_line_up() + 25.0)])


func _taxi(dt: float) -> void:
	vy = 0.0
	pitch = move_toward(pitch, stand.stand_pitch, 0.05 * dt)
	bank = 0.0
	if phase == Phase.WAIT:
		v = move_toward(v, 0.0, 1.0 * dt)
		_wait -= dt
		if _wait <= 0.0:
			phase = Phase.TAXI
		return
	if path.is_empty():
		phase = Phase.TAKEOFF
		return
	var to := path[0] - Vector2(pos.x, pos.z)
	var err := wrapf(atan2(to.x, -to.y) - psi, -PI, PI)
	# 曲がるときはゆっくり
	v = move_toward(v, 9.0 if absf(err) < 0.2 and to.length() > 60.0 else 3.0, 1.0 * dt)
	psi = wrapf(psi + clampf(err, -0.25, 0.25) * clampf(v / 3.0, 0.0, 1.0) * dt, -PI, PI)
	if to.length() < 15.0:
		# 滑走路の脇に出て向きを変え終わった所で休む
		var was := path.size()
		path = path.slice(1)
		if _wait > 0.0 and was <= 4:
			phase = Phase.WAIT


func geo_rebase(sh: Geo.Shift) -> void:
	if phase == Phase.SPACE:
		return
	pos = sh.v3(pos)
	goal = sh.v2(goal)
	rw_a = sh.v3(rw_a)
	rw_b = sh.v3(rw_b)
	path = sh.arr(path)
	sh.move(self)
