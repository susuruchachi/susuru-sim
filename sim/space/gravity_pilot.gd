class_name GravityPilot
extends RocketPilot
## 重力場機関の宇宙船の自動操縦。機首を行きたい向きへ向け、前へ進む速さだけで操る (手の操縦の舵とレバーと同じ動き)。
## まっすぐ上下する動き (▲▼ のボタン) は、地面・海を離れるときと、降りる最後だけ。
## 軌道へ: 上がりながら東へ加速し、軌道の速さになったら場を止める。帰還: 遠くからは内空航行で戻り、降りる所の真上から静かに降りる。

const CRUISE_H := 130000.0
const CLIMB := deg_to_rad(50.0)       # 昇るときの機首の角度
const DIVE := deg_to_rad(35.0)        # 降りるときの機首の角度。もっと急に降りるときは、回りながら高さを下げる
const LIFT_H := 150.0                 # この高さまでは、まっすぐ上がる [m]
const LAND_H := 120.0                 # この高さからは、まっすぐ降りる [m]
var _lifting := false
var _turn_to := 1.0                      # 回りながら降りるときの向き
var _dist := 0.0
var _way := Vector3.FORWARD


## ほかの天体への旅: 高く昇る → 内空航行で向かう → 着いたら円い軌道へ
var trip: Solar.Body
var touchdown := false                # 着いたら地面 (雲の上) まで降りる


static func travel(r: GravityShip, b: Solar.Body) -> GravityPilot:
	var p := GravityPilot.new()
	if not r.lit:
		r.ignite()
	r.retro = false
	r.ghost = false
	p.trip = b
	p.phase = Phase.GUIDE
	return p


static func fly(r: GravityShip, what: String, at := Vector2(NAN, NAN)) -> GravityPilot:
	var p := GravityPilot.new()
	if not r.lit:
		r.ignite()
	r.retro = false
	match what:
		"orbit":
			p.phase = Phase.ASCENT
			p.target_alt = r.rs.orbit_alt if not Solar.away() else Solar.main.orbit_h()
		"circle":
			p.phase = Phase.CIRCLE
			p.target_alt = r.height_now
			var v := r.orbit.inertial_velocity()
			v.y = 0.0
			p._way = v.normalized() if v.length() > 500.0 else Vector3.RIGHT
		_:
			if Solar.away():
				p.trip = Solar.body("earth")
				p.touchdown = true
				p.phase = Phase.GUIDE
			else:
				p.phase = Phase.COAST if r.height_now > 3.0e6 else Phase.ENTRY
			p.goal = at if at.is_finite() else Vector2(r.orbit.lat(), r.orbit.lon()) if r.high else Geo.to_latlon(r.global_position)
	return p


func status() -> String:
	match phase:
		Phase.GUIDE: return "%sへ: %s" % [trip.name, _say]
		Phase.ASCENT: return "軌道へ: 場に支えられて上がっています"
		Phase.CIRCLE: return "軌道を円くしています"
		Phase.COAST: return "帰還: 内空航行で地球へ"
		Phase.ENTRY: return "帰還: 降りる所まで %s" % RocketHud.dist(_dist)
		Phase.FINAL: return "着陸: 静かに降りています"
	return ""


func stop(r: GravityShip) -> void:
	r.release()


func step(ship: Rocket, _dt: float) -> void:
	var r := ship as GravityShip
	until = INF
	match phase:
		Phase.GUIDE: _travel(r)
		Phase.ASCENT, Phase.CIRCLE: _orbit(r)
		Phase.COAST: _back(r)
		Phase.ENTRY, Phase.FINAL: _home(r)


func _finish(r: GravityShip, ok: bool, t: String) -> void:
	stop(r)
	_end(r, ok, t)


## 機首を v の向きへ向けて、その速さで前へ進む。向き終わるまでは、向いている分だけ
func _nose(r: GravityShip, v: Vector3) -> void:
	r.steer_on = true
	r.guided = true
	r.guide_slip = Vector3.ZERO
	if v.length() > 2.0:
		r.steer_dir = v.normalized()
	r.guide_v = maxf(v.dot(-r.global_basis.z), 0.0)


## 向きを変えずに、まっすぐ動く (離れるとき・降りる最後)
func _slide(r: GravityShip, v: Vector3) -> void:
	r.steer_on = true
	r.guided = false
	r.steer_v = v
	r.steer_dir = _flat(r)


static func _flat(r: GravityShip) -> Vector3:
	var f := -r.global_basis.z * Vector3(1, 0, 1)
	return f.normalized() if f.length() > 0.05 else Vector3.RIGHT


## 地面・海の近くなら、まず船体が離れる高さまで上がる。上がっている間 true
func _lift(r: GravityShip) -> bool:
	if r.agl < LIFT_H * 0.4 or r.landed():
		_lifting = true
	elif r.agl > LIFT_H or r.in_space and not Solar.away():
		_lifting = false
	if _lifting:
		_slide(r, Vector3.UP * clampf((LIFT_H * 1.2 - r.agl) * 0.5, 5.0, 40.0))
	return _lifting


static func _run(d: float, a: float) -> float:
	return signf(d) * minf(sqrt(2.0 * a * absf(d)), absf(d) * 0.4)


func _orbit(r: GravityShip) -> void:
	var a := float(r.gd.accel)
	var dh := target_alt - r.height_now
	var vc := Orbit.circular(target_alt)
	var way := Vector3.RIGHT if phase == Phase.ASCENT else _way
	var go := vc * smoothstep(minf(30000.0, target_alt * 0.2), 0.8 * target_alt, r.height_now) if phase == Phase.ASCENT else vc
	var v := way * go - r._ref() * (go / vc)      # 地面と一緒に回る速さから、軌道の速さへ
	v.y = clampf(_run(dh, a * 0.3), -3000.0, minf(3000.0, float(r.gd.vmax)))
	if phase == Phase.ASCENT and _lift(r):
		return
	# 機首が立ちすぎないよう、上がる速さに合わせて前へも進む
	var least := absf(v.y) / tan(CLIMB)
	if v.dot(way) < least:
		v += way * (least - v.dot(way))
	_nose(r, v)
	if r.high:
		var now := r.orbit.inertial_velocity()
		if absf(dh) < 300.0 and absf(now.y) < 1.5 and absf(Vector2(now.x, now.z).length() - vc) < 3.0:
			phase = Phase.DONE
			_finish(r, true, "高さ %d km の軌道に乗りました。場を止めて、重力だけで回ります" % roundi(r.height_now / 1000.0))
			r.cutoff()


var _say := ""


func _travel(r: GravityShip) -> void:
	var p := Solar.ship(r.orbit) if r.high else PackedFloat64Array()
	if not r.high or r.height_now < GravityShip.inner_floor(Solar.main) * 1.3 and Solar.main != trip and not r.inner:
		_say = "高く昇っています"
		if _lift(r):
			return
		var up := minf(maxf(200.0, (r.height_now + 3000.0) * 0.1), minf(float(r.gd.vmax), 6000.0))
		_nose(r, ((_flat(r) / tan(CLIMB) + Vector3.UP) * up).limit_length(float(r.gd.vmax)))
		return
	Solar.refresh(trip)
	var o := Solar.world_from_j2000(r.orbit)
	var to := o * Vector3(trip.x - p[0], trip.y - p[1], trip.z - p[2])
	var d := Solar.dist(trip, p)
	var stop := trip.r + maxf(trip.orbit_h(), GravityShip.inner_floor(trip) * 1.3)
	_say = "あと %s" % RocketHud.dist(d - trip.r)
	_nose(r, Vector3.ZERO)
	if d < stop * 1.02 + 200.0:
		var was := r.inner
		r.leave_inner()
		r._check_body()
		if was and trip.id == "earth" and not touchdown:      # 地球のそばで止まるときも、表面までに止まれる速さから
			r._set_inertial(-r.global_basis.z * minf(minf(r.ship_v, r.top_speed()), sqrt(0.4 * float(r.gd.accel) * maxf(r.height_now, 1000.0))))
		if Solar.main == trip or trip.r < 3.0e4:
			if touchdown and trip.id == "earth":
				phase = Phase.ENTRY
				if not goal.is_finite():
					goal = Vector2(r.orbit.lat(), r.orbit.lon())
				trip = null
				return
			_say = "着きました。止まるところです"
			if r.rel_velocity().length() < 30.0:
				phase = Phase.DONE
				_finish(r, true, "%sに着きました。場に支えられて止まっています。「▼ 下降」で近づけます" % trip.name if trip.r > 3.0e4 else "%sに着きました" % trip.name)
			return
	var f := to / maxf(to.length(), 1.0)
	# 途中の天体をよける
	for b: Solar.Body in [Solar.main, Solar.by.sun, Solar.main.up if Solar.main.up else trip.up]:
		if b == trip or b == null:
			continue
		Solar.refresh(b)
		var c := o * Vector3(b.x - p[0], b.y - p[1], b.z - p[2])
		var along := c.dot(f)
		if along <= 0.0 or along > to.length():
			continue
		var off := f * along - c
		var least := b.r * 1.35 + GravityShip.inner_floor(b)
		if off.length() < least:
			var side := off.normalized() if off.length() > b.r * 0.01 else f.cross(Vector3(0.3, 0.9, 0.2)).normalized()
			f = (c + side * (least * 1.25)).normalized() if c.length() > least * 1.05 else (side + f * 0.1 - c.normalized() * 0.4).normalized()
			_say += "（%sをよけています）" % b.name
			break
	r.steer_dir = f
	if not r.inner and -r.global_basis.z.dot(f) > 0.995 and d > stop * 1.05:
		r.enter_inner()
	if r.inner:
		r.throttle = 1.0


func _back(r: GravityShip) -> void:
	_nose(r, Vector3.ZERO)
	r.steer_dir = Vector3(0.02, -1.0, 0.0)
	if not r.inner and -r.global_basis.z.y < -0.995:
		r.enter_inner()
	if r.inner:
		r.throttle = 1.0
	if r.height_now < 1.0e6:
		r.leave_inner()
		phase = Phase.ENTRY


func _home(r: GravityShip) -> void:
	var o := r.orbit
	if not r.high:
		o = Orbit.new()
		var ll := Geo.to_latlon(r.global_position)
		o.set_local(ll.x, ll.y, r.global_position.y, Vector3.ZERO)
	# 降りる所の向き (世界の座標) と、地面に沿った距離
	var la := deg_to_rad(goal.x)
	var lo := deg_to_rad(goal.y) + o.ang
	var g := o.frame().inverse() * Vector3(cos(la) * cos(lo), cos(la) * sin(lo), sin(la))
	_dist = Orbit.surface_dist(Vector2(o.lat(), o.lon()), goal)
	var flat := Vector3(g.x, 0.0, g.z)
	flat = flat.normalized() if flat.length() > 1.0e-7 else Vector3.ZERO
	var a := float(r.gd.accel)
	var cruise := minf(float(r.gd.vmax), 12000.0)
	var v := flat * minf(absf(_run(_dist, a * 0.35)), cruise)
	if _dist < 80.0 and r.agl < LAND_H * 1.5:
		phase = Phase.FINAL
	if phase == Phase.FINAL:
		v = flat * minf(_dist * 0.3, 20.0)
		v.y = -clampf(r.agl * 0.25, 1.2, 150.0)
		_slide(r, v)
	elif not _lift(r):
		# 下の地面から測った高さで、降りる所へ近づくほど低く
		var land := maxf(r.height_now - r.agl, 0.0) if r.agl < 20000.0 else 0.0
		var ht := clampf(_dist * 0.4, land + LAND_H, maxf(CRUISE_H, minf(r.height_now, 300000.0)))
		v.y = clampf(_run(ht - r.height_now, a * 0.3), -3000.0, 3000.0)
		# 近づく速さに比べて急に上下するときは、横へ回りながら。機首の角度を抑えたまま、高さだけを変えられる
		var least := absf(v.y) / tan(DIVE if v.y < 0.0 else CLIMB)
		var near := Vector2(v.x, v.z).length()
		if near < least:
			var f := _flat(r)
			var to := flat if flat != Vector3.ZERO else f
			var side := Vector3(-to.z, 0.0, to.x)
			if absf(f.dot(side)) > 0.3:
				_turn_to = signf(f.dot(side))
			v += side * _turn_to * sqrt(least * least - near * near)
		_nose(r, v)
	if quick:
		var w := 50.0 if _dist > 1.0e6 else 10.0 if _dist > 2.0e5 else 1.0
		if r.can_warp() and w > 1.0 and r.warp < w or r.warp > maxf(w, 4.0):
			r.set_warp(w)
	if phase == Phase.FINAL and r.landed():
		_finish(r, not r.wrecked, "着水しました。おかえりなさい" if r.splashed else "着陸しました。おかえりなさい")
		r.throttle = 0.0
