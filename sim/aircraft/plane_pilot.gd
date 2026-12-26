class_name PlanePilot
extends RefCounted
## 飛行機の自動操縦: 離陸 → 上昇 → 巡航 → 降下 → 進入 → 着陸して止まるまで。
## 外側の輪 (どこへ・どの高さ・どの速さ) だけを決めて、舵は Airplane の内側の輪 (上昇角と傾きを追う) に任せる。
## 数字は失速速度・推力・抵抗から機体ごとに出すので、軽飛行機から音速の何倍もの機体まで同じ決まりで飛ぶ。

signal message(text: String)
## 終わった (ok = 目的地に着いて止まった)
signal finished(ok: bool)

enum Phase { TAKEOFF, CLIMB, CRUISE, DESCENT, APPROACH, FLARE, ROLLOUT, HOLD, UP, OUT, IN, DOWN }

const NAMES := ["離陸", "上昇", "巡航", "降下", "進入", "引き起こし", "着陸滑走", "上空で旋回", "垂直に上昇", "前へ加速", "減速して接近", "垂直に着陸"]
const G := 9.80665
const SLOPE := 0.0524          # 3° の降り道
const CLEAR := 300.0           # 地面からこれだけ上を通る [m]
const NEAR := 80000.0          # これより近ければ世界の座標で滑走路に合わせる [m]

var phase: Phase = Phase.CLIMB
## 目的地。滑走路が空なら、その地点の上で旋回して待つ
var lat := 0.0
var lon := 0.0
var name := ""
var runways: Array[Airports.Runway] = []
var rw: Airports.Runway
var rw_end := 0
## 巡航の高さ [m]。0 = 距離と機体から決める
var cruise := 0.0
var dist := 0.0                # 目的地まで [m]
var tries := 0
## 離陸で追う線 (点と向き)
var line_p := Vector3.ZERO
var line_d := Vector3.FORWARD
## 目的地に垂直に降りる・地上から垂直に上がる (上向きのエンジンがある機体。ヘリはいつも両方)
var vertical := false
var vertical_up := false

## 水面へ降りる: 目的地の点から、着水する線 (番号 -1 の Runway か null) を探す関数。近づくと呼ぶ
var find_lane := Callable()

var _lane_t := 0.0
var _captured := false
var _on_glide := false
var _h_cruise := 1000.0
var _floor := -1.0e9
var _blocked := false
var _scan := 0.0
var _stuck := 0.0
var _int := 0.0
var _slow_v := PackedFloat32Array()    # 止まれる距離の表: i 番目の速さから進入の速さまで落とすのに要る距離
var _slow_x := PackedFloat32Array()
var _total := 0.0
var _wait := 0.0


# ---------------------------------------------------------------- 始める

func to_airport(ap: int) -> void:
	runways = Airports.runways_of(ap)
	var a := Airports.airport(ap)
	name = String(a["name"])
	lat = (runways[0].lat1 + runways[0].lat2) * 0.5
	lon = (runways[0].lon1 + runways[0].lon2) * 0.5


func to_point(la: float, lo: float) -> void:
	runways = []
	lat = la
	lon = lo
	name = "選んだ地点"


## p の今いる所から始める。地上なら離陸から (line_p・line_d に沿って走る)
func begin(p: Airplane) -> void:
	_measure(p)
	_total = dist
	_plan_height(p)
	_make_slow_table(p)
	p.cmd_on = true
	p.alt_hold = false
	p.group_on = [true, true, true, true, true]
	vertical = p.lift != null and (vertical or p.spec.heli)
	vertical_up = p.lift != null and (vertical_up or p.spec.heli)
	phase = Phase.TAKEOFF if p.on_ground else Phase.CLIMB
	# 宙に浮いて遅いときは、走る所が無いので、選び方によらず上向きの推力で始める
	if vertical_up if p.on_ground else ((vertical or vertical_up) and (p.spec.heli or p.ias < p.spec.stall_clean * 1.2)):
		phase = Phase.UP
		_spot = p.global_position
		_yaw = PlaneLift.heading(p)
	if p.lift:
		p.lift.hover = false
	if not p.on_ground:
		p.throttle = maxf(p.throttle, 0.3)


func stop(p: Airplane) -> void:
	p.release_cmd()
	if p.lift:
		p.lift.cmd = false


func status() -> String:
	var t: String = NAMES[phase] if phase != Phase.IN or not _wingless or dist < 2500.0 else "巡航"
	if phase == Phase.HOLD:
		return "自動操縦　%s の%s" % [name, t]
	return "自動操縦　%s　%s まで残り %s" % [t, name, "%.1f km" % (dist / 1000.0) if dist < 20000.0 else "%d km" % roundi(dist / 1000.0)]


func _plan_height(p: Airplane) -> void:
	_h_cruise = cruise
	if cruise <= 0.0:
		var top := 3000.0 if p.spec.power_kind == AircraftSpec.Power.PROP else (10500.0 if p.spec.power_kind == AircraftSpec.Power.JET else 15000.0)
		_h_cruise = clampf(dist * 0.035, 600.0, top)
	var g := p.ground_h
	if not runways.is_empty():
		g = maxf(g, runways[0].h1)
	if cruise <= 0.0:
		_h_cruise = maxf(_h_cruise, g + 500.0)


## 速さ v から進入の速さまで落とすのに要る距離。出力を絞ってスポイラーを立てたとして、抵抗から足し上げる
func _make_slow_table(p: Airplane) -> void:
	var sp := p.spec
	var h := minf(_h_cruise * 0.6, 4000.0)
	var v := v_entry(p)
	var x := 0.0
	_slow_v = [v]
	_slow_x = [0.0]
	while v < sp.vmax * 1.3 and _slow_v.size() < 500:
		var brake := 0.5 * 0.09 * sp.spoiler_k * sp.wing_area() * 0.5 * Airplane.density(h) * v * v
		var a := clampf((sp.drag_at(v, h) + brake) * 0.8 / sp.mass - 0.45, 0.12, 5.0)
		var dv := maxf(v * 0.02, 1.0)
		x += v * dv / a
		v += dv
		_slow_v.append(v)
		_slow_x.append(x)


## 残り x [m] で落としきれる、いちばん速い速さ (真対気速度)。ve = 落とした後の速さ
func _speed_for(x: float, ve: float) -> float:
	return maxf(_slow_lookup(x), ve)


func _slow_lookup(x: float) -> float:
	var i := _slow_x.bsearch(x)
	if i <= 0:
		return _slow_v[0]
	if i >= _slow_x.size():
		return INF
	return lerpf(_slow_v[i - 1], _slow_v[i], (x - _slow_x[i - 1]) / maxf(_slow_x[i] - _slow_x[i - 1], 0.001))


## 進入の前に落とす速さ (真対気速度、海面)
static func v_entry(p: Airplane) -> float:
	return maxf(p.spec.stall_clean * 1.5, p.spec.v_approach * 1.15)


## 空気の薄さ: 指示対気速度 → 真対気速度
static func _tas(p: Airplane, ias: float) -> float:
	return ias / sqrt(Airplane.density(p.global_position.y) / Airplane.RHO0)


func _measure(p: Airplane) -> void:
	var w := Geo.to_world(lat, lon) - p.global_position
	if Vector2(w.x, w.z).length() < NEAR:
		dist = Vector2(w.x, w.z).length()
		return
	var ll := Geo.to_latlon(p.global_position)
	dist = great_circle(ll, Vector2(lat, lon))[0]


## 大圏の [距離 m, 出発点での方位 rad]
static func great_circle(a: Vector2, b: Vector2) -> Array:
	var p1 := deg_to_rad(a.x)
	var p2 := deg_to_rad(b.x)
	var dl := deg_to_rad(b.y - a.y)
	var s := pow(sin((p2 - p1) * 0.5), 2.0) + cos(p1) * cos(p2) * pow(sin(dl * 0.5), 2.0)
	return [2.0 * 6371000.0 * asin(minf(sqrt(s), 1.0)), atan2(sin(dl) * cos(p2), cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl))]


## 目的地への方位 [rad] (北 = 0、東回り)
func _bearing(p: Airplane) -> float:
	if dist < NEAR:
		return _to(p, Geo.to_world(lat, lon))
	return great_circle(Geo.to_latlon(p.global_position), Vector2(lat, lon))[1]


static func _to(p: Airplane, w: Vector3) -> float:
	return atan2(w.x - p.global_position.x, -(w.z - p.global_position.z))


# ---------------------------------------------------------------- 毎刻み

func step(p: Airplane, dt: float) -> void:
	if p.wrecked or p.in_water:
		p.release_cmd()
		finished.emit(false)
		return
	_measure(p)
	p.cmd_on = true
	p.stick = Vector2.ZERO
	p.pedal = 0.0
	p.cmd_yaw = NAN
	p.cmd_pitch = NAN
	if p.lift:
		p.lift.cmd = phase >= Phase.UP
		p.lift.climb = 0.0
		if not p.lift.cmd:
			p.lift.lever = move_toward(p.lift.lever, 0.0, dt)
	match phase:
		Phase.UP: _up(p)
		Phase.OUT: _out(p)
		Phase.IN: _in(p, dt)
		Phase.DOWN: _down(p, dt)
		Phase.TAKEOFF: _takeoff(p, dt)
		Phase.FLARE: _flare(p, dt)
		Phase.ROLLOUT: _rollout(p, dt)
		_: _fly(p, dt)


static func _heading(p: Airplane) -> float:
	var b := p.global_transform.basis
	return atan2(-b.z.x, b.z.z)


## 地上で線 (点 a、向き d) に沿って走るペダル
func _steer(p: Airplane, a: Vector3, d: Vector3) -> void:
	var r := p.global_position - a
	var c := r.x * -d.z + r.z * d.x
	var want := atan2(d.x, -d.z) - clampf(c * 0.02, -0.14, 0.14)
	var err := wrapf(want - _heading(p), -PI, PI)
	p.pedal = clampf(err * 3.5 + p.angular_velocity.y * 1.2, -1.0, 1.0)


func _takeoff(p: Airplane, dt: float) -> void:
	var sp := p.spec
	var pitch := asin(clampf(-p.global_transform.basis.z.y, -1.0, 1.0))
	p.brake = false
	p.spoiler = false
	p.reverse = false
	p.flaps = 0.4
	# とても力のある機体は、0.7 G くらいまでで加速する
	var most := maxf(p.max_thrust(p.airspeed, p.global_position.y), 1.0)
	_lever(p, clampf((0.7 * sp.mass * G + sp.drag_at(maxf(p.airspeed, sp.stall_clean), 0.0)) / most, 0.0, 1.0), dt)
	_steer(p, line_p, line_d)
	var want := deg_to_rad(9.0) if p.ias > sp.v_rotate else (deg_to_rad(2.0) if sp.tail_dragger else 0.0)
	if p.on_water:
		p.gear_down = false
		if p.ias <= sp.v_rotate:
			want = Airplane.TRIM_WATER
			if absf(wrapf(atan2(line_d.x, -line_d.z) - _heading(p), -PI, PI)) > 0.35 and p.ias < sp.v_rotate * 0.5:
				p.throttle = minf(p.throttle, 0.18)     # 風上を向くまでは、ゆっくり回る
				line_p = p.global_position
	if p.ias > sp.v_rotate:
		p.stick.y = clampf((want - pitch) * 5.0, 0.0, 0.9)
	p.cmd_pitch = want
	p.cmd_bank = 0.0
	if not p.on_ground and p.agl > 3.0:
		p.stick = Vector2.ZERO
		if p.agl > maxf(12.0, sp.span * 0.4):
			p.gear_down = false
			phase = Phase.CLIMB


## 空中: 行き先・高さ・速さを決めて、傾き・上昇角・出力にする
func _fly(p: Airplane, dt: float) -> void:
	var sp := p.spec
	var y := p.global_position.y
	var v := maxf(p.airspeed, 15.0)
	var vg := maxf(Vector2(p.linear_velocity.x, p.linear_velocity.z).length(), 10.0)
	var ve := _tas(p, v_entry(p))
	var bank_max := _bank_limit(p, v)
	var turn_r := maxf(ve * ve / (G * tan(deg_to_rad(25.0))), 250.0)
	var track := atan2(p.linear_velocity.x, -p.linear_velocity.z)
	var want := _bearing(p)
	var h := _h_cruise
	var slope := 0.0
	var speed := sp.vmax * 0.93
	var low := false          # 滑走路へ降りていく線の上にいるので、地形を見ない
	var gap := dist
	if vertical:
		# 真上で止まれる所まで来たら、上向きの推力で支えながら減速する
		var pad := _pad(p) if dist < NEAR else Vector3(0.0, _runway_h(), 0.0)
		var d0 := ve * ve / 1.6 + ve * 5.0 + 200.0
		speed = minf(speed, _speed_for(maxf(dist - d0, 0.0), ve))
		h = minf(h, pad.y + 150.0 + maxf(dist - d0, 0.0) * SLOPE)
		if dist < d0:
			phase = Phase.IN
			_in(p, dt)
			return
		if phase != Phase.CLIMB:
			phase = Phase.DESCENT if h < _h_cruise - 30.0 else Phase.CRUISE
	elif runways.is_empty():
		if find_lane.is_valid() and dist < 20000.0:
			_lane_t -= dt
			if _lane_t <= 0.0:
				_lane_t = 3.0
				var l: Airports.Runway = find_lane.call(Geo.to_world(lat, lon))
				if l:
					runways = [l]
					lat = (l.lat1 + l.lat2) * 0.5
					lon = (l.lon1 + l.lon2) * 0.5
					rw = null
		# 地点: 上空で旋回して待つ
		var ro := maxf(turn_r * 1.6, 1500.0)
		speed = minf(speed, _speed_for(maxf(dist - ro * 2.0, 0.0), ve))
		if dist < ro * 3.0:
			want = _around(want, dist, ro)
			phase = Phase.HOLD
			speed = ve
		elif phase == Phase.HOLD:
			phase = Phase.CRUISE
	elif dist < NEAR:
		if rw == null:
			_pick_runway(p)
		var d := rw.dir(rw_end)
		var aim := _aim()
		var r := p.global_position - aim
		var s := -(r.x * d.x + r.z * d.z)           # 接地点まで、滑走路の向きに測った残り
		var c := r.x * -d.z + r.z * d.x             # 右へのずれ
		var va := _tas(p, sp.v_approach)
		var fin := clampf(va * 80.0, 2500.0, 14000.0)
		var glide := aim.y + maxf(s, 0.0) * SLOPE
		var gate := aim - d * (fin + turn_r * 3.6)
		var dir := atan2(d.x, -d.z)
		if not _captured:
			var side := 1.0 if c >= 0.0 else -1.0
			var far := fin + turn_r * 3.6
			var to := gate
			if s < fin + turn_r * 2.0:
				to = aim - d * (far + turn_r) + Vector3(-d.z, 0.0, d.x) * side * turn_r * 2.3   # 横をすれ違って、外で折り返す
			var q := to - p.global_position
			gap = Vector2(q.x, q.z).length()
			var h_gate := aim.y + far * SLOPE
			want = _to(p, to)
			h = minf(h, maxf(h_gate + gap * SLOPE if phase == Phase.CLIMB or y < h_gate else minf(h_gate + gap * SLOPE, y), h_gate))      # 降り始めたら、遠回りになっても昇り直さない
			speed = minf(speed, minf(_speed_for(gap - v * 4.0, ve), maxf(sqrt(G * gap * 0.5), ve)))   # 入口へ回り込める速さまで
			var room := s > fin + turn_r * 1.5 and absf(c) < maxf(turn_r * 2.6, (s - fin) * 0.5)
			var high := y - glide > maxf(s - fin, 0.0) * 0.05 + 60.0 or v > ve * 1.35
			if room and not high and (y > aim.y + fin * SLOPE * 0.8 or y > _h_cruise - 50.0):
				_captured = true
				_on_glide = false
				_wait = 0.0
			elif high and gap < turn_r * 3.0:
				# 高すぎる・速すぎる: 入口の上を回りながら落とす
				want = _around(_to(p, gate), Vector2(gate.x - p.global_position.x, gate.z - p.global_position.z).length(), maxf(turn_r * 1.5, v * v / (G * tan(bank_max * 0.8))))
				h = h_gate
				speed = ve
			phase = Phase.DESCENT if h < _h_cruise - 30.0 else (Phase.CRUISE if phase != Phase.CLIMB else phase)
		if _captured:
			phase = Phase.APPROACH
			low = true
			# 遠いうちは大きく回り込み、線に近づいたら早めに寄せる (速い機体が、滑走路の端までにずれを消しきれるように)
			var wide := maxf(v * v / (G * 0.47) * 0.75, 220.0)
			wide = lerpf(minf(wide, maxf(v * 11.0, 220.0)), wide, smoothstep(0.03, 0.15, absf(c) / wide))
			want = dir - clampf(atan(c / wide), -0.8, 0.8)
			# 降り道に下から当たるまでは、今の高さで待つ
			if y > glide - 15.0 and not _on_glide:
				_on_glide = true
			elif not _on_glide and _wait <= 0.0:
				_wait = maxf(y, minf(aim.y + fin * SLOPE, _h_cruise))
			h = glide if _on_glide else _wait
			slope = -SLOPE if _on_glide else 0.0
			var k := clampf((s - fin) / (turn_r + 1000.0), 0.0, 1.0)
			speed = lerpf(_tas(p, sp.v_approach * 1.03), ve, k)
			p.flaps = 1.0 if k < 0.6 and p.ias < sp.v_approach * 1.35 else (0.5 if p.ias < sp.stall_clean * 1.8 else 0.0)
			if k < 1.0:
				p.gear_down = rw.id >= 0
			# 着陸をやめて、やり直すかどうか
			var over := p.agl
			if s < fin * 0.5 and over < 70.0 + sp.span and over > 15.0 and s > 0.0:
				if absf(c) > rw.width * 0.5 or y - glide > 40.0 or p.ias > sp.v_approach * 1.35:
					_go_around(p)
					return
			if s < -300.0 and over > 20.0:
				_go_around(p)
				return
			if s < fin * 0.4 and over < _flare_h(p) and absf(c) < rw.width:
				phase = Phase.FLARE
				_wait = 0.0
				_flare(p, dt)
				return
	else:
		rw = null
		_captured = false
		h = minf(h, _runway_h() + (dist - 20000.0) * SLOPE)
		speed = minf(speed, _speed_for(dist - 30000.0 - v * 4.0, ve))
		phase = phase if phase == Phase.CLIMB else (Phase.DESCENT if h < _h_cruise - 30.0 else Phase.CRUISE)
	# ---- 地形 ----
	_scan -= dt
	if _scan <= 0.0:
		_scan = 0.4
		_look(p, track, minf(gap, dist), vg)
	if not low and _floor > h:
		h = _floor
	if phase == Phase.CLIMB and (y > h - 40.0 or y > _h_cruise - 40.0):
		phase = Phase.CRUISE
		p.flaps = 0.0
	# ---- 傾き ----
	var err := wrapf(want - track, -PI, PI)
	if absf(err) > 3.0 and absf(p.cmd_bank) > 0.1:
		err = absf(err) * signf(p.cmd_bank)      # 真後ろへ折り返すとき、左右に迷わない
	if _blocked and not low:
		err = 1.0       # 前の山を越えられるだけ昇るまで、その場で回る
	var bank := atan(v * clampf(err / (3.0 if low else 4.0), -0.5, 0.5) / G)
	if phase == Phase.CLIMB:
		bank_max *= clampf((p.agl - 60.0) / 200.0, 0.0, 1.0)
	elif low and p.agl < 120.0:
		bank_max *= 0.5
	p.cmd_bank = move_toward(p.cmd_bank, clampf(bank, -bank_max, bank_max), dt * 0.35)
	# ---- 高さ ----
	var weight := sp.mass * G
	var drag := sp.drag_at(v, y) * (1.0 + 0.5 * p.gear_pos + 0.6 * p.flap_pos * p.flap_pos)
	var most := maxf(p.max_thrust(v, y), 1.0)
	var can := asin(clampf((most - drag / maxf(cos(p.cmd_bank), 0.3)) / weight, -0.05, 0.45)) * 0.85
	var vs0 := _tas(p, lerpf(sp.stall_clean, sp.stall_flap, p.flap_pos))
	var v_climb := _tas(p, sp.stall_clean * 1.5)
	can *= clampf((v - 1.2 * vs0) / maxf(v_climb - 1.2 * vs0, 1.0), 0.0, 1.0)
	can = maxf(can, 0.02 if v > 1.25 * vs0 else -0.03)
	var room_v := maxf(minf(0.12 * v, maxf(60.0, 0.07 * v)), 4.0)
	var path := asin(clampf((slope * vg + clampf((h - y) * 0.12, -room_v, room_v)) / v, -0.12, 0.35))
	# 急に変えると機首が大きく振れるので、少しずつ
	p.cmd_path = move_toward(p.cmd_path, minf(path, can), dt * 0.04)
	# 上昇限度: 昇れなくなったら、そこを巡航の高さにする
	if phase == Phase.CLIMB and p.linear_velocity.y < 0.5 and p.agl > 150.0:
		_stuck += dt
		if _stuck > 20.0:
			_h_cruise = y
			phase = Phase.CRUISE
			message.emit("これ以上は昇れないので、%d m で巡航します" % roundi(y))
	else:
		_stuck = 0.0
	# ---- 速さ ----
	if phase == Phase.CLIMB and p.cmd_path > can * 0.8 and h - y > 100.0:
		speed = minf(speed, maxf(v_climb * 1.15, sp.vmax * 0.6))
	_throttle(p, speed, v, drag, most, dt)
	if phase != Phase.APPROACH:
		p.flaps = 0.4 if p.ias < sp.stall_clean * 1.35 and phase == Phase.CLIMB else (0.0 if p.ias > sp.stall_clean * 1.4 else p.flaps)
		if p.agl > 60.0:
			p.gear_down = false
	var fast := v > speed * (1.06 if not p.spoiler else 1.02) or low and slope < 0.0 and y - h > 60.0
	p.spoiler = fast and p.throttle < 0.1 and p.ias > sp.stall_clean * 1.25 and p.agl > 100.0


## 出力: 抵抗と重さから要る推力を出し、足りない分をゆっくり足す
func _throttle(p: Airplane, speed: float, v: float, drag: float, most: float, dt: float) -> void:
	var m := p.spec.mass
	var e := speed - v
	_int = clampf(_int + clampf(e, -5.0, 5.0) * 0.01 * dt, -0.3, 0.3)
	var need := drag + m * clampf(e * 0.3, -8.0, 5.0) + m * G * sin(p.cmd_path)
	_lever(p, clampf(need / most + _int, 0.0, 1.0), dt)


func _lever(p: Airplane, want: float, dt: float) -> void:
	p.throttle = move_toward(p.throttle, want, dt * 0.6)


## 傾きの上限。遅いうちは 25°、速い機体は旋回が大きくなりすぎないよう深く傾ける
func _bank_limit(p: Airplane, v: float) -> float:
	var big := clampf(dist / 6.0, 3000.0, 40000.0)
	var b := clampf(atan(v * v / (G * big)), deg_to_rad(25.0), deg_to_rad(65.0))
	return minf(b, acos(clampf(1.0 / maxf(p.load_limit() * 0.85, 1.05), 0.0, 1.0)))


## 中心からの距離 d のとき、半径 ro の輪に右回りで乗る向き
static func _around(to_center: float, d: float, ro: float) -> float:
	return to_center - clampf(PI * 0.5 - (d - ro) / ro * 1.2, 0.0, PI * 0.75)


func _runway_h() -> float:
	return runways[0].h1 if not runways.is_empty() else 0.0


## 風に向かって降りる滑走路。風が弱ければ、今来た向きから入りやすい方
func _pick_runway(p: Airplane) -> void:
	var wind := p.wind_at(Vector3(0, 20, 0))
	var from := Geo.to_world(lat, lon) - p.global_position
	from.y = 0.0
	from = from.normalized()
	var best := -INF
	for r in runways:
		if r.length() < minf(runways[0].length() * 0.7, 2500.0):
			continue
		for e in 2:
			var d := r.dir(e)
			var score := -d.dot(wind) + d.dot(from) * 2.5 + r.length() * 0.0004 + (1.0 if r.paved else 0.0)
			if score > best:
				best = score
				rw = r
				rw_end = e
	if rw.id < 0:
		message.emit("%sに降ります" % name)
		return
	message.emit("%s の滑走路 %s へ降ります" % [name, Airports.runway_name(rw, rw_end)])


## 接地をねらう点
func _aim() -> Vector3:
	var d := rw.dir(rw_end)
	var a := rw.end(rw_end) + d * ((rw.d1 if rw_end == 0 else rw.d2) + minf(rw.length() * 0.08, 200.0))
	a.y = rw.h1 if rw_end == 0 else rw.h2
	return a


## 前の地形を見て、今いるべき高さの下限を出す
func _look(p: Airplane, track: float, far: float, vg: float) -> void:
	_floor = -1.0e9
	_blocked = false
	if p.terrain == null:
		return
	var reach := minf(clampf(vg * 120.0, 8000.0, 60000.0), maxf(far, 2000.0))
	var d := Vector3(sin(track), 0.0, -cos(track))
	var v := maxf(p.airspeed, 15.0)
	var y := p.global_position.y
	var can := maxf(asin(clampf((p.max_thrust(v, y) - p.spec.drag_at(v, y)) / (p.spec.mass * G), 0.0, 0.4)) * 0.6, 0.015)
	for i in 48:
		var x := reach * (i / 47.0) * (i / 47.0)
		var g: float = p.terrain.height_at(p.global_position + d * x)
		if is_nan(g):
			continue
		g = maxf(g, 0.0)
		var high := 150.0 if _wingless else CLEAR       # ヘリは低く飛んでよい
		var clear := high if phase != Phase.CLIMB or p.agl > high else minf(high, p.agl)
		_floor = maxf(_floor, g + clear - maxf(x - v * 30.0, 0.0) * can * 0.5)
		if y + x * can < g + 80.0 and x > 0.0 and phase != Phase.TAKEOFF and p.agl > 120.0:
			_blocked = true


func _go_around(p: Airplane) -> void:
	tries += 1
	_captured = false
	phase = Phase.CLIMB
	p.gear_down = false
	p.flaps = 0.4
	p.throttle = maxf(p.throttle, 0.7)
	_h_cruise = minf(_h_cruise, maxf(_aim().y + 700.0, p.global_position.y))
	message.emit("降りるのをやめて、やり直します（%d 回目）" % tries)


# ---------------------------------------------------------------- 着陸

## 引き起こしを始める高さ。進入の速い機体は、滑走路の上で浮いたまま進みすぎないよう、低い所から短く起こす
func _flare_h(p: Airplane) -> float:
	var v := p.spec.v_approach
	return maxf(minf(0.0085 * v * v, 0.3 * SLOPE * (rw.length() if rw else 3000.0)), 7.0)


func _flare(p: Airplane, dt: float) -> void:
	var sp := p.spec
	var v := maxf(p.airspeed, 15.0)
	var d := rw.dir(rw_end)
	var r := p.global_position - _aim()
	var c := r.x * -d.z + r.z * d.x
	var high := _flare_h(p)
	# 舵が効くまでの遅れの分、少し先の高さで決める。浮いたまま進まないよう、時間がたつと沈みを足す
	_wait += dt
	var ahead := p.agl + p.linear_velocity.y * 1.0
	var sink := maxf(lerpf(0.35, v * SLOPE, clampf((ahead - 1.0) / high, 0.0, 1.0)), 0.05 * _wait)
	p.cmd_path = -asin(clampf(sink / v, 0.0, 0.2))
	p.gear_down = rw.id >= 0
	p.flaps = 1.0
	# 接地まで少しずつ絞る。足りない速さは残しておく
	var keep := clampf((sp.v_approach * 0.97 - p.ias) * 0.04, 0.0, 0.35) * clampf(p.agl / 3.0, 0.3, 1.0)
	_lever(p, minf(p.throttle, keep) if p.throttle > keep else keep, dt)
	var dir := atan2(d.x, -d.z)
	var track := atan2(p.linear_velocity.x, -p.linear_velocity.z)
	var want := dir - clampf(c * 0.01, -0.08, 0.08)
	p.cmd_bank = move_toward(p.cmd_bank, clampf(atan(v * wrapf(want - track, -PI, PI) / 3.0 / G), -0.09, 0.09), dt * 0.4)
	if p.agl < maxf(4.0, sp.span * 0.12):
		p.cmd_yaw = dir       # 横風: 接地の前に機首を滑走路へ向ける
	if p.on_ground:
		phase = Phase.ROLLOUT
		_wait = 0.0
	elif p.global_position.y > _aim().y + high * 2.5 or -(r.x * d.x + r.z * d.z) < -rw.length() * 0.6:
		_go_around(p)


func _rollout(p: Airplane, dt: float) -> void:
	var d := rw.dir(rw_end)
	var vg := Vector2(p.linear_velocity.x, p.linear_velocity.z).length()
	_lever(p, 0.0, dt * 3.0)
	p.gear_down = rw.id >= 0
	p.spoiler = vg > 5.0
	p.brake = p.on_ground
	p.reverse = p.on_ground and vg > 30.0
	p.cmd_bank = 0.0
	p.cmd_pitch = deg_to_rad(4.0) if p.spec.tail_dragger else 0.0
	if not p.on_ground:
		p.cmd_pitch = NAN
		p.cmd_path = -asin(clampf(0.7 / maxf(p.airspeed, 15.0), 0.0, 0.2))
	else:
		_steer(p, _aim(), d)
	if p.on_water:
		p.cmd_pitch = Airplane.TRIM_WATER
	_wait = _wait + dt if vg < (2.5 if p.on_water else 0.6) else 0.0
	if _wait > 1.0:
		p.reverse = false
		p.spoiler = false
		p.flaps = 0.0
		p.release_cmd()
		message.emit("%s に着きました" % name)
		finished.emit(true)


# ---------------------------------------------------------------- 垂直の離着陸・ヘリ

var _spot := Vector3.ZERO
var _yaw := 0.0
var _wingless := false


## 降りる所: 空港ならいちばん長い滑走路の真ん中、地点ならその地面
func _pad(p: Airplane) -> Vector3:
	var w := Geo.to_world(lat, lon)
	w.y = (runways[0].h1 + runways[0].h2) * 0.5 if not runways.is_empty() else maxf(p._surface(Vector3(w.x, 1.0e5, w.z))[0], 0.0)
	return w


## まっすぐ上へ
func _up(p: Airplane) -> void:
	var l := p.lift
	_wingless = p.spec.heli or p.spec.engines.is_empty()
	l.vel = PlaneLift.toward(p, _spot, 0.8, 5.0)
	l.vel.y = clampf(1.0 + p.agl * 0.25, 1.0, 6.0)
	l.yaw = _yaw if p.agl < 15.0 else _bearing(p)
	if l.lever > 0.99 and p.on_ground:
		_stuck += 1.0 / 60.0
		if _stuck > 8.0:
			p.release_cmd()
			l.cmd = false
			message.emit("上向きの推力が足りなくて、浮き上がれません")
			finished.emit(false)
	if p.agl > maxf(40.0, p.spec.length * 1.5):
		_stuck = 0.0
		phase = Phase.IN if _wingless or vertical and dist < 1500.0 else Phase.OUT


## 前へ加速して、翼に重さを渡す
func _out(p: Airplane) -> void:
	var l := p.lift
	var want := _bearing(p)
	l.yaw = want
	var off := absf(wrapf(want - PlaneLift.heading(p), -PI, PI))
	l.vel = Vector3(sin(want), 0.0, -cos(want)) * (_tas(p, p.spec.stall_clean) * 2.0 if off < 0.35 or p.ias > 25.0 else 0.0)
	l.vel.y = 3.0 if p.agl < 300.0 else 0.0
	if p.ias > p.spec.stall_clean * 1.3 and (l.spool < 0.02 or l.share < 0.15) or p.ias > p.spec.stall_clean * 1.6:
		p.gear_down = false
		p.cmd_path = asin(clampf(p.linear_velocity.y / maxf(p.airspeed, 15.0), -0.1, 0.3))
		p.cmd_bank = 0.0
		phase = Phase.CLIMB


## 目的地の真上まで。ヘリは、ずっとこれで飛ぶ
func _in(p: Airplane, dt: float) -> void:
	var l := p.lift
	var pad := _pad(p) if dist < NEAR else Vector3.ZERO
	var y := p.global_position.y
	var head := _bearing(p)
	var dir := Vector3(sin(head), 0.0, -cos(head))
	var top := maxf(minf(p.spec.vmax * 0.85, 70.0), 15.0) if _wingless else INF
	if dist < NEAR:
		l.vel = PlaneLift.toward(p, pad, 1.0 if _wingless else 0.8, top)
	else:
		l.vel = dir * top
	if dist > 40.0:
		l.yaw = head
	var h := pad.y + (clampf(dist * 0.15, 50.0, 150.0) if not _wingless else 50.0 + maxf(dist - 600.0, 0.0) * 0.1)
	if _wingless:
		h = minf(h, maxf(minf(_h_cruise, 600.0 if cruise <= 0.0 else INF), 100.0) + (p.ground_h if cruise <= 0.0 else 0.0))
	_scan -= dt
	if _scan <= 0.0:
		_scan = 0.4
		_look(p, head, dist, maxf(l.vel.length(), 10.0))
	h = maxf(h, minf(_floor, pad.y + 50.0 + maxf(dist - 600.0, 0.0) * 0.1))
	l.vel.y = clampf((h - y) * 0.3, -5.0, 7.0)
	if _wingless and y < h - 30.0 and _blocked:
		l.vel.x *= 0.3
		l.vel.z *= 0.3
	if dist < 1500.0:
		p.gear_down = true
	var vh := Vector2(p.linear_velocity.x, p.linear_velocity.z).length()
	if dist < 3.0 and vh < 1.5:
		phase = Phase.DOWN
		_yaw = PlaneLift.heading(p)
		_wait = 0.0
		p.spoiler = false


func _down(p: Airplane, dt: float) -> void:
	var l := p.lift
	var pad := _pad(p)
	l.vel = PlaneLift.toward(p, pad, 0.8, 3.0)
	l.yaw = _yaw
	l.vel.y = -clampf(p.agl * 0.25, 0.5, 5.0)
	var sea: bool = p._surface(Vector3(pad.x, p.global_position.y, pad.z))[1] == 1
	if sea and p.agl < 30.0:
		p.release_cmd()
		l.cmd = false
		l.start_hover(p)
		message.emit("下が海なので、30 m の高さでホバリングします")
		finished.emit(true)
		return
	_wait = _wait + dt if p.on_ground else 0.0
	if _wait > 0.3:
		l.vel = Vector3.ZERO
		p.brake = true
	if _wait > 2.5:
		p.release_cmd()
		l.cmd = false
		l.lever = 0.0
		p.throttle = 0.0
		message.emit("%s に着きました" % name)
		finished.emit(true)


func geo_rebase(sh: Geo.Shift) -> void:
	_spot = sh.v3(_spot)
	line_p = sh.v3(line_p)
