class_name TripPilot
extends RocketPilot
## ふつうのロケットの、ほかの天体への自動の旅。地上からなら、まず打ち上げて軌道に乗る。
## - 燃料が減る機体: 本物の探査機と同じ飛び方。出発に良い日まで軌道で待ち、一気に加速して、あとは重力だけで飛び、
##   途中で軌道を直し、着いた天体のいちばん近い所で減速して円い軌道に入る。燃料が足りなければ、出発せずに知らせる
## - 燃料が減らない機体: 行き先へ向かって加速し続け、途中で向きを変えて減速し続ける
## 噴射の間も時間を速められるように、機体の向きは計算で直に決める (Rocket.burn)。

enum S { START, PLAN, WAIT, RAISE, TURN, LEAVE, DRIFT, FIX, NEAR, LOWER, BRAKE, ESCAPE, DASH, DROP }
const TRIP := 100
const LONG := 1.0e6             # 燃料で出せる速さがこれより大きければ (原子力)、加速し続けて行く [m/s]
const TILT := 0.05               # 軌道の面が、出発の向きからこれだけずれていたら [rad]、高い所で面を直す
const ENTRY_LOW := 48000.0       # 月などから帰るときの、大気の中のねらいの高さ [m]

var trip: Solar.Body
var touchdown := false           # 地球に着いたら、そのまま降りる
var s: int = S.START
var arrive := 0.0                # 着く予定 (Solar.t)
var _legs := []
var _b: Solar.Body               # 次に向かう天体
var _home: Solar.Body            # 出発した天体
var _dash := false
var _at := 0.0                   # 次の噴射 (Solar.t)
var _go_t := 0.0
var _out := Vector3.ZERO         # 重力を抜けたあとの速度 (ZERO = 直に b を狙う)
var _nrm := Vector3.UP
var _ship_n := Vector3.UP        # 出発の前の軌道の面
var _jobs: Array[Vector2] = []
var _job := 0
var _top := [INF, 0.0, 0.0, 0.0, 0.0]      # [点数, 出発, 到着, 出発の噴射, 到着の噴射]
var _grid := Vector2.ONE
var _fine_n := 0
var _t0 := 0.0
var _left := 0                   # 残りの軌道の直し
var _lows := 0
var _small := false              # 円い軌道にする燃料は無い
var _cap := INF
var _in := 0.0                   # 地球へ落ちていく速さ (上向きが正)
var _side_v := 0.0               # 面を直す所での横向きの速さ [m/s]
var _rise := 0.0                 # 面を直すために上がる距離 [m]
var _hand := Vector3.ZERO
var _since := 0.0
var _aligned := false
var _say := ""
var _last := Vector3.INF
var _dt := 0.02


static func go(r: Rocket, b: Solar.Body, down := false, at := Vector2(NAN, NAN)) -> TripPilot:
	var p := TripPilot.new()
	p.trip = b
	p.touchdown = down
	p.goal = at
	p._dash = r.rs.endless or have(r) > LONG
	if not r.rs.endless and p._dash:
		p._cap = minf(p._cap, have(r) * 0.04)      # 1 回の旅で使うのは、残りの 1 割ほどまで
	r.ghost = false
	r.retro = false
	if not r.high or r.landed() or r.clamped or r.orbit.elements().peri < r.warp_floor() and Solar.main.up:
		var q := RocketPilot.launch(r)
		p.phase = q.phase
		p.target_alt = q.target_alt
	else:
		p.phase = TRIP
	return p


func flying() -> bool:
	return phase == TRIP


func status() -> String:
	return "%sへ: %s" % [trip.name, _say if flying() else super()]


## 打ち上げが終わったら旅へ
func _end(r: Rocket, ok: bool, t: String) -> void:
	if ok and not flying() and phase == Phase.GUIDE:
		_begin(r)
		return
	r.cutoff()
	r.spool = 0.0
	super(r, ok, t)


func _begin(r: Rocket) -> void:
	phase = TRIP
	r.cutoff()
	r.spool = 0.0
	r.aim_up = Vector3.ZERO
	_legs = Trip.route(Solar.main, trip)
	if _dash:
		_b = trip
		_legs = []
		s = S.ESCAPE
		_since = Solar.t
		return
	if _legs.is_empty():
		_end(r, true, "もう%sのそばにいます" % trip.name)
		return
	if _legs.size() > 1:      # 途中で燃料が尽きないように、先に全部の分を見積もる
		var v := guess(r.orbit.radius(), _legs)
		if have(r) < v * 0.95:
			_short(r, trip, v)
			return
	_next(r)


func _short(r: Rocket, b: Solar.Body, v: float) -> void:
	_end(r, false, "燃料が足りません。%sへは秒速 %.1f km ぶん要りますが、残りは %.1f km ぶんです。燃料の多い機体か、燃料が減らない機体なら行けます" % [b.name, v / 1000.0, have(r) / 1000.0])


## 今の天体の半径 r0 の軌道から legs を順に回るのに要る速さの見積もり (円い軌道の間の Hohmann 遷移)
func guess(r0: float, legs: Array) -> float:
	var sum := 0.0
	var a := Solar.main
	for b: Solar.Body in legs:
		_b = b
		var end: bool = touchdown and b.id == "earth" and b == legs[-1]
		var hub := a.up if a.up == b or a.up == b.up else a
		var ra := r0 if hub == a else Trip.pos(a, Solar.t).length()
		var rb := _stay(b) if hub == b else Trip.pos(b, Solar.t).length()
		var va := absf(sqrt(2.0 * hub.gm * rb / (ra * (ra + rb))) - sqrt(hub.gm / ra))
		var vb := absf(sqrt(2.0 * hub.gm * ra / (rb * (ra + rb))) - sqrt(hub.gm / rb))
		sum += va if hub == a else Trip.swing(va, r0, a.gm)
		if not end:
			sum += vb if hub == b else _into(vb, _stay(b))
		r0 = _stay(b)
		a = b
	return sum


func _next(r: Rocket) -> void:
	_home = Solar.main
	_b = _legs.pop_front()
	s = S.PLAN
	_jobs.clear()
	_job = 0
	_fine_n = 0
	_top = [INF, 0.0, 0.0, 0.0, 0.0]
	_t0 = Solar.t
	_say = "出発の日を計算しています"
	r.set_warp(1.0)


# ---------------------------------------------------------------- 動かす

## 1 コマ。Rocket.step が、ふつうの計算の代わりに呼ぶ
func fly(r: Rocket, dt: float) -> void:
	_dt = dt
	until = INF
	if r.warp > 1000.0:
		for d in r.debris:
			if is_instance_valid(d):
				d.queue_free()
		r.debris.clear()
	var t := dt * r.warp
	for i in 60:
		if t <= 1.0e-6 or r.autopilot != self or not flying():
			return
		t -= _act(r, t)


## 次にすることをして、進めた時間を返す
func _act(r: Rocket, t: float) -> float:
	match s:
		S.START:
			_begin(r)
			return 0.0
		S.PLAN:
			_plan(r)
			r.warp = 1.0
			return _drift(r, t)
		S.WAIT:
			_say = "出発を待っています（%s、あと %s）" % [Trip.date(_go_t), Trip.span(_go_t - Solar.t)]
			if Solar.t < _at - 0.01:
				return _drift(r, minf(t, _at - Solar.t), _at - Solar.t)
			_line_up(r)
			return 0.0
		S.RAISE, S.TURN, S.LEAVE: return _leave(r, t)
		S.DRIFT: return _cruise(r, t)
		S.FIX:
			_say = "軌道を直しています"
			return _push_to(r, _want(r), t, S.DRIFT)
		S.NEAR: return _near(r, t)
		S.LOWER:
			_say = "近づく高さを直しています"
			var p := _p(r)
			var v := _v(r)
			if not _is_entry():
				return _push_to(r, Trip.aim_low(p, v, _low(), Orbit.MU), t, S.NEAR)
			return _push_to(r, Trip.aim_low(p, p.normalized() * _in if _lows == 1 else v, _low(), Orbit.MU, _hand), t, S.NEAR)
		S.BRAKE: return _brake(r, t)
		S.ESCAPE: return _escape(r, t)
		S.DASH: return _run(r, t)
		S.DROP: return _drop(r, t)
	return t


static func _p(r: Rocket) -> Vector3:
	var o := r.orbit
	var q := Solar.to_j2000(Solar.main, o.x, o.y, o.z)
	return Vector3(q[0], q[1], q[2])


static func _v(r: Rocket) -> Vector3:
	var o := r.orbit
	var q := Solar.to_j2000(Solar.main, o.vx, o.vy, o.vz)
	return Vector3(q[0], q[1], q[2])


## 早送りの速さを、次にすることまでの時間から決める (1・2・5 の刻み)
func _pace(r: Rocket, left: float, most := 5.0e7) -> void:
	if not quick:
		return
	var w := clampf(left / 1.6, 1.0, most)
	var d := pow(10.0, floorf(log(w) / log(10.0) + 1.0e-9))
	r.warp = d * (5.0 if w >= d * 5.0 else 2.0 if w >= d * 2.0 else 1.0)


func _drift(r: Rocket, t: float, left := 0.0) -> float:
	r.cutoff()
	if left > 0.0:
		_pace(r, left)
		t = minf(t, maxf(_dt * r.warp, _dt))
	r._coast(t)
	return t


func _acc(r: Rocket) -> float:
	var n := r.now()
	var a := n.thrust * maxf(r.health, 0.05) / r.mass()
	if r.rs.max_g > 0.0:
		a = minf(a, r.rs.max_g * G)
	return minf(a, r.rs.acap) if r.rs.acap > 0.0 else a


## 残りの燃料で足せる速さ [m/s]
static func have(r: Rocket) -> float:
	if r.rs.endless:
		return INF
	var v := 0.0
	var m := r.mass()
	for i in range(r.stage, r.rs.stages.size()):
		var n := r.rs.stages[i]
		if n.thrust <= 0.0:
			break
		var p := r.prop if i == r.stage else n.prop
		v += n.isp * RocketSpec.G0 * log(m / (m - p))
		m -= p + n.dry
	return v


## 機首を d (世界の座標) へ回す。向いたら true
func _face(r: Rocket, d: Vector3, near := 0.03) -> bool:
	r.aim = Rocket.Aim.PILOT
	r.aim_dir = d
	var f := -r.global_basis.z
	var a := f.angle_to(d)
	if a > 1.0e-4:
		var x := f.cross(d)
		x = x.normalized() if x.length() > 1.0e-5 else r.global_basis.x
		r.global_basis = (Basis(x, minf(a, 0.7 * _dt)) * r.global_basis).orthonormalized()
	r._hold = r.global_basis
	return a < near + 0.7 * _dt


## 速度が want (J2000) になるまで噴射する。なったら次へ
func _push_to(r: Rocket, want: Vector3, t: float, then: int) -> float:
	if want.is_finite():
		_last = want
	elif then == S.DRIFT and _last.is_finite():      # 半周先では解けないことがあるので、少しの間は前の値で
		want = _last
	var g := want - _v(r)
	var need := g.length()
	if not want.is_finite() or need < minf(0.02, want.length() * 0.01 + 0.0005):
		_last = Vector3.INF
		r.cutoff()
		r.spool = 0.0
		s = then
		return 0.0
	if not _fuel(r):
		return t
	var a := _acc(r)
	_pace(r, need / a / 4.0, 50.0)
	var d := Solar.world_from_j2000(r.orbit) * (g / need)
	if not _face(r, d):
		r.warp = 1.0
		return _drift(r, minf(t, _dt))
	var h := minf(minf(t, 1.0), need / a)
	r.burn(h, d * a)
	return maxf(h, 1.0e-5)


## 使い切った段を捨てる。もう燃料が無ければ終わる
func _fuel(r: Rocket) -> bool:
	if r.rs.endless and r.now().thrust > 0.0 or r.prop > 0.0 and r.now().thrust > 0.0:
		return true
	if r.next_stage() and r.next_stage().thrust > 0.0:
		r.warp = 1.0
		r.separate()
		r._mass = r.mass()
		return true
	_end(r, false, "燃料がなくなりました。今の軌道のまま飛んでいます")
	return false


# ---------------------------------------------------------------- 出発の日を決める

func _low() -> float:
	if touchdown and _b.id == "earth" and _legs.is_empty():
		return Orbit.R + ENTRY_LOW
	return _stay(_b)


## 着いたときに回る半径 [m]
static func _stay(b: Solar.Body) -> float:
	return b.r + b.orbit_h() if b.up else 2.7e9


## 重力がとても弱く、回るより「そばで止まる」天体
static func _tiny(b: Solar.Body) -> bool:
	return b.gm / _stay(b) < 80.0 * 80.0


func _plan(r: Rocket) -> void:
	var o := r.orbit
	var pr := Trip.period(o.radius(), Orbit.MU)
	if _jobs.is_empty():
		_nrm = _p(r).cross(_v(r)).normalized()
		_ship_n = _nrm
		if _home.up == _b:
			var pc := Trip.period(Trip.pos(_home, Solar.t).length(), _b.gm)
			_grid = Vector2(minf(pc, 6.3e7) / 240.0, 0.0)
			for i in 240:
				_jobs.append(Vector2(Solar.t - _t0 + pr + _grid.x * i, 0.0))
		else:
			var up := _b.up
			var rb := Trip.pos(_b, Solar.t).length()
			var ra := o.radius() if up == _home else Trip.pos(_home, Solar.t).length()
			var pb := Trip.period(rb, up.gm)
			var hoh := Trip.period((ra + rb) * 0.5, up.gm) * 0.5
			if up == _home:
				var n := 72
				_grid = Vector2(pr / 20.0, minf(pb, 1.26e8) / n)
				for i in n:
					for k in [0.6, 0.75, 0.88, 1.0, 1.15]:
						for j in 20:
							var t := Solar.t - _t0 + 600.0 + _grid.y * i + _grid.x * j
							_jobs.append(Vector2(t, Solar.t - _t0 + 600.0 + _grid.y * i + hoh * k))
			else:
				var pa := Trip.period(ra, up.gm)
				var syn := minf(1.0 / maxf(absf(1.0 / pa - 1.0 / pb), 1.0e-12), 6.5e7) * 2.05
				_nrm = Trip.pos(_home, Solar.t).cross(Trip.vel(_home, Solar.t)).normalized()
				_grid = Vector2(syn / 150.0, hoh * 0.09)
				for i in 150:
					for k in 16:
						_jobs.append(Vector2(Solar.t - _t0 + pr * 2.0 + _grid.x * i, Solar.t - _t0 + pr * 2.0 + _grid.x * i + hoh * (0.45 + 0.09 * k)))
	if _job < _jobs.size():
		for i in 220:
			if _job >= _jobs.size():
				break
			_try(r, _t0 + _jobs[_job].x, _t0 + _jobs[_job].y)
			_job += 1
		return
	if _top[0] < INF and _fine_n < 16 and _home.up != _b:
		var c: Array = _top.duplicate()
		var was: float = _top[0]
		for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1), Vector2(1, 1), Vector2(-1, -1)]:
			_try(r, c[1] + d.x * _grid.x, c[2] + d.y * _grid.y)
		if float(_top[0]) >= was:
			_grid *= 0.5
			_fine_n += 1
		return
	_decide(r)


## 出発 go_・到着 end のときに要る噴射を調べ、いちばん良いものを残す (早い方を少し優先する)
func _try(r: Rocket, go_: float, end: float) -> void:
	if go_ < Solar.t + 60.0:
		return
	var a := 0.0
	var b := 0.0
	var mu := _b.up.gm if _b.up else 0.0
	var stay := _stay(_b)
	if _home.up == _b:
		var out := _drop_out(go_)
		a = _depart(r, out)
		var rp := _low()
		var ra := Trip.pos(_home, go_).length()
		b = 0.0 if touchdown and _legs.is_empty() and _b.id == "earth" else sqrt(2.0 * _b.gm * ra / (rp * (ra + rp))) - sqrt(_b.gm / rp)
	else:
		if end < go_ + 600.0:
			return
		var to := Trip.pos(_b, end)
		if _b.up == _home:
			mu = Orbit.MU
			var o := r.orbit.copy()
			o.coast(go_ - Solar.t)
			var p := Solar.to_j2000(_home, o.x, o.y, o.z)
			var v := Solar.to_j2000(_home, o.vx, o.vy, o.vz)
			var p1 := Vector3(p[0], p[1], p[2])
			var l := Trip.lambert(p1, _flat(to, _nrm), end - go_, mu, _nrm)
			if l.is_empty():
				return
			var e := l[0].length_squared() * 0.5 - mu / p1.length()
			var h := p1.cross(l[0]).length()
			if h * h / mu / (1.0 + sqrt(maxf(1.0 + 2.0 * e * h * h / (mu * mu), 0.0))) < Orbit.R + _home.top() + 20000.0:
				return      # 天体の中を通る
			a = (l[0] - Vector3(v[0], v[1], v[2])).length()
			var w := Trip.vel(_b, end)
			b = _into((l[1] - w).length(), stay) + asin(clampf(absf(to.normalized().dot(_nrm)), 0.0, 1.0)) * w.length() * 1.2
		else:
			var l := Trip.lambert(Trip.pos(_home, go_), to, end - go_, mu, _nrm)
			if l.is_empty():
				return
			a = _depart(r, l[0] - Trip.vel(_home, go_))
			b = _into((l[1] - Trip.vel(_b, end)).length(), stay)
	var score := a + b + 120.0 * ((end if _home.up != _b else go_) - _t0) / Trip.period(Trip.pos(_b if _b.up and _home.up != _b else _home, _t0).length(), mu if mu > 0.0 else _b.gm)
	if _b.up == null:
		score = a + b
	if score < float(_top[0]):
		_top = [score, go_, end, a, b]


## 今の円い軌道から、重力を抜けたあとの速度が out になるように出るのに要る速さ。面がずれていれば、細長い軌道に上がって直す分も
func _depart(r: Rocket, out: Vector3) -> float:
	var rp := r.orbit.radius()
	var a := Trip.swing(out.length(), rp, Orbit.MU)
	var tilt := asin(clampf(absf(out.normalized().dot(_ship_n)), 0.0, 1.0))
	if tilt < TILT:
		return a + sin(tilt) * 1.3 * sqrt(2.0 * Orbit.MU / rp)
	var th := acos(clampf(-1.0 / (1.0 + rp * out.length_squared() / Orbit.MU), -1.0, 1.0))
	th = minf(th, PI - tilt)
	var ra := _high(r)
	var vp := sqrt(2.0 * Orbit.MU * ra / (rp * (rp + ra)))
	var d := out.normalized()
	var at := Vector3.RIGHT if absf(d.x) < 0.8 else Vector3.UP
	var w := (at - d * at.dot(d)).normalized()
	var p := d * cos(th) - w * sin(th)            # 出発の向きの手前、角度 th の所
	var way := (d - p * d.dot(p)).normalized()
	return vp - sqrt(Orbit.MU / rp) + 2.0 * vp * rp / ra * sin(asin(clampf(sin(tilt) / sin(th), 0.0, 1.0)) * 0.5) \
		+ (Trip.leave(p * rp, out, Orbit.MU) - way * vp).length()


func _into(v: float, stay: float) -> float:
	return v if _tiny(_b) else Trip.swing(v, stay, _b.gm)


## 親の天体へ落ちていくための、今の天体から出たときの速度
func _drop_out(t: float) -> Vector3:
	var p := Trip.pos(_home, t)
	var v := Trip.vel(_home, t)
	var ra := p.length()
	var rp := _low() if _b.id != "earth" or not touchdown else Geo.R + ENTRY_LOW
	var u := p / ra
	return (v - u * v.dot(u)).normalized() * sqrt(2.0 * _b.gm * rp / (ra * (ra + rp))) - v


func _decide(r: Rocket) -> void:
	if _top[0] == INF:
		_end(r, false, "%sへの飛び方が見つかりませんでした" % _b.name)
		return
	var o := have(r)
	var a: float = _top[3]
	var b: float = _top[4]
	_go_t = _top[1]
	arrive = _top[2] if _home.up != _b else 0.0
	_small = false
	_out = Vector3.ZERO
	if _home.up == _b:
		_out = _drop_out(_go_t)
	elif _b.up != _home:
		_out = Trip.lambert(Trip.pos(_home, _go_t), Trip.pos(_b, arrive), arrive - _go_t, _b.up.gm, _nrm)[0] - Trip.vel(_home, _go_t)
	var pr := Trip.period(r.orbit.radius(), Orbit.MU)
	_at = _go_t
	if _out != Vector3.ZERO:
		# 重力の届く端で、この速さになるように
		_out = _out.normalized() * sqrt(maxf(_out.length_squared() - 2.0 * Orbit.MU / _home.soi, 100.0))
		_at -= pr
		if _tilt(r) > TILT:
			_rise = _high(r)
			_at -= pr + Trip.period((r.orbit.radius() + _high(r)) * 0.5, Orbit.MU)
	else:
		_at -= pr * 0.2
	if o < a + b + 40.0:
		var stay := _stay(_b)
		var least := b - (sqrt(2.0 * _b.gm / stay) - sqrt(_b.gm / stay)) * 0.93 if b > 0.0 and not _tiny(_b) else b
		if o < a + least + 40.0:
			_short(r, _b, a + b)
			return
		_small = true
	s = S.WAIT
	var when := "%s に出発" % Trip.date(_go_t)
	if arrive > 0.0:
		when += "、%s に到着の予定です（%s の旅）" % [Trip.date(arrive), Trip.span(arrive - _go_t)]
	r.message.emit("%sへ: %s。使う速さ %.1f km/s、残り %.1f km/s" % [_b.name, when, (a + b) / 1000.0, o / 1000.0])


func _tilt(r: Rocket) -> float:
	return asin(clampf(absf(_out.normalized().dot(_p(r).cross(_v(r)).normalized())), 0.0, 1.0))


## 軌道の面を直すときに上がる距離
func _high(r: Rocket) -> float:
	return minf(r.orbit.radius() * 45.0, _home.soi * 0.33)


# ---------------------------------------------------------------- 出発

## 出発の前の軌道で、次の噴射の種類と時刻を決める
func _line_up(r: Rocket) -> void:
	if _out == Vector3.ZERO:
		_set_burn(r, S.LEAVE, _go_t)
		return
	var per := Trip.period(r.orbit.radius(), Orbit.MU)
	var e := r.orbit.elements()
	if _tilt(r) > TILT and float(e.ecc) < 0.3:
		# 出発の向きが軌道の面から外れている: 細長い軌道へ → 遠い所で面を直す → 近づいた所で出発
		var n := _p(r).cross(_v(r)).normalized()
		var d := _out.normalized()
		var ecc := 1.0 + r.orbit.radius() * _out.length_squared() / Orbit.MU
		var c := (-1.0 / ecc) / maxf((d - n * d.dot(n)).length(), 0.01)
		var at := (d - n * d.dot(n)).normalized().rotated(n, -acos(clampf(c, -1.0, 1.0)))
		_set_burn(r, S.RAISE, Solar.t + _find(r, per * 0.05, per * 1.05, 240, func(p, _v1): return -p.normalized().dot(at)))
		return
	var mid := per * 0.55
	var w := per * 0.5
	if float(e.ecc) >= 0.3:
		per = Trip.period(Orbit.R + float(e.peri), Orbit.MU)
		mid = float(e.to_peri)
		w = minf(per * 0.35, mid)
	_set_burn(r, S.LEAVE, Solar.t + _find(r, mid - w, mid + w, 240, func(p, v): return (Trip.leave(p, _out, Orbit.MU) - v).length()))


## 今から t0〜t1 秒後で、f(位置, 速度) がいちばん小さい時
func _find(r: Rocket, t0: float, t1: float, n: int, f: Callable) -> float:
	var best := INF
	var at := t0
	for i in n + 1:
		var t := lerpf(t0, t1, float(i) / n)
		var o := r.orbit.copy()
		o.coast(t)
		var p := Solar.to_j2000(Solar.main, o.x, o.y, o.z)
		var v := Solar.to_j2000(Solar.main, o.vx, o.vy, o.vz)
		var x: float = f.call(Vector3(p[0], p[1], p[2]), Vector3(v[0], v[1], v[2]))
		if x < best:
			best = x
			at = t
	return at


## 噴射の真ん中が at に来るように始める
func _set_burn(r: Rocket, what: int, at: float) -> void:
	s = what
	var o := r.orbit.copy()
	o.coast(maxf(at - Solar.t, 0.0))
	var p := Solar.to_j2000(Solar.main, o.x, o.y, o.z)
	var v := Solar.to_j2000(Solar.main, o.vx, o.vy, o.vz)
	var u := Vector3(p[0], p[1], p[2]).normalized()
	_side_v = u.cross(Vector3(v[0], v[1], v[2])).length()
	var dv := (_goal_v(Vector3(p[0], p[1], p[2]), Vector3(v[0], v[1], v[2]), at) - Vector3(v[0], v[1], v[2])).length()
	_at = at - _time(r, dv) * 0.5


func _time(r: Rocket, dv: float) -> float:
	return maxf(_time_to_go(r, dv) if is_finite(dv) else 0.0, dv / _acc(r) if r.now().thrust > 0.0 and r.rs.endless else 0.0)


## 今の段階で、位置 p・速度 v の所で要る速度
func _goal_v(p: Vector3, v: Vector3, t: float) -> Vector3:
	var u := p.normalized()
	match s:
		S.RAISE:
			var a := (_rise + _home.r) * 0.5
			return v.normalized() * sqrt(maxf(Orbit.MU * (2.0 / p.length() - 1.0 / a), 0.0))
		S.TURN:
			var n := u.cross(_out).normalized()
			if n.dot(p.cross(v)) < 0.0:
				n = -n
			return n.cross(u) * _side_v + u * v.dot(u)
		_:
			if _out != Vector3.ZERO and Solar.main == _home:
				return Trip.leave(p, _out, Orbit.MU)
			var to := Trip.pos(_b, arrive)
			if s == S.LEAVE:
				to = _flat(to, p.cross(v).normalized())
			var l := Trip.lambert(p, to, arrive - t, Orbit.MU, _nrm)
			return l[0] if not l.is_empty() else Vector3.INF


## 半周近く先をねらうと、面のわずかなずれで解が大きく傾く。出発のときは今の軌道の面の中だけで決め、面のずれは途中で直す
static func _flat(to: Vector3, n: Vector3) -> Vector3:
	return (to - n * to.dot(n)).normalized() * to.length()


func _want(r: Rocket) -> Vector3:
	return _goal_v(_p(r), _v(r), Solar.t)


func _leave(r: Rocket, t: float) -> float:
	var left := _at - Solar.t
	_say = {S.RAISE: "細長い軌道へ", S.TURN: "軌道の面を直す", S.LEAVE: "出発の噴射"}[s]
	if left > 0.01 and not r.lit:
		_say += "まで %s" % clock(left)
		if left < 200.0:
			var g := _want(r) - _v(r)
			if g.is_finite():
				_face(r, (Solar.world_from_j2000(r.orbit) * g).normalized())
		return _drift(r, minf(t, left), left)
	_say += "をしています"
	var was := s
	var used := _push_to(r, _want(r), t, S.DRIFT)
	if s == was or not flying():
		return used
	match was:
		S.RAISE: _set_burn(r, S.TURN, Solar.t + float(r.orbit.elements().to_apo))
		S.TURN: _line_up(r)
		S.LEAVE:
			r.message.emit("%sを出発しました" % _home.name)
			_left = 3
			_at = Solar.t + (arrive - Solar.t) * 0.08 if _out == Vector3.ZERO else 0.0
			_lows = 2
	return used


# ---------------------------------------------------------------- 重力だけで飛ぶ

func _cruise(r: Rocket, t: float) -> float:
	var o := Solar.main
	if o == _b:
		s = S.NEAR
		return 0.0
	var p := _p(r)
	var v := _v(r)
	if o != _b.up:      # まだ出発した天体の重力の中
		_say = "%sから離れています" % o.name
		var left := maxf(o.soi * 1.02 - p.length(), 0.0) / maxf(v.length(), 1.0) + 1.0
		return _drift(r, minf(t, left), left)
	Solar.refresh(_b)
	var to := Trip.pos(_b, Solar.t) - p
	var w := v - Trip.vel(_b, Solar.t)
	var d := to.length()
	_say = "あと %s（%s に到着の予定）" % [RocketHud.dist(d - _b.r), Trip.date(arrive)]
	if Solar.t > arrive + (arrive - _go_t) * 0.05 and w.dot(to) < 0.0:
		_end(r, false, "%sのそばを通り過ぎました" % _b.name)
		return t
	if _tiny(_b) and w.dot(to) > 0.0:
		var near := w.length_squared() / (1.1 * _acc(r)) + w.length() * 40.0 + _stay(_b) * 4.0
		if d < near * 1.02:
			_cap = w.length() + 1.0
			_hand = Vector3.ZERO
			s = S.DASH
			return 0.0
		return _fixes(r, t, (d - near) / maxf(w.length(), 1.0) + 0.5)
	return _fixes(r, t, maxf((d - _b.soi) / maxf(w.length(), 1.0), _b.soi * 0.01 / maxf(w.length(), 1.0)))


## 途中の軌道の直し (3 回まで)。left: 次の出来事まで [s]
func _fixes(r: Rocket, t: float, left: float) -> float:
	if _left > 0:
		if Solar.t >= _at - 0.01:
			_left -= 1
			_at = Solar.t + (arrive - Solar.t) * (0.55 if _left > 1 else 0.8)
			var g := (_want(r) - _v(r)).length()
			# 半周近く先では、わずかなずれが大きな面の傾きになるので、進んでから直す
			var half := _p(r).angle_to(Trip.pos(_b, arrive)) > 2.8
			if is_finite(g) and g > 0.05 and not (half and g > 60.0 and _left > 0):
				s = S.FIX
			return 0.0
		left = minf(left, _at - Solar.t)
	return _drift(r, minf(t, left), left)


# ---------------------------------------------------------------- 着く

func _near(r: Rocket, t: float) -> float:
	if Solar.main != _b:
		if _b.up == null or Solar.main.up == _b.up or Solar.main == _b.up:
			_end(r, false, "%sのそばを通り過ぎました" % _b.name)
		return _drift(r, t, 60.0) if flying() else t
	var p := _p(r)
	var v := _v(r)
	_say = "%sへ近づいています（あと %s）" % [_b.name, RocketHud.dist(p.length() - _b.r)]
	var left := Trip.to_peri(r.orbit)
	if _tiny(_b):
		_cap = v.length() + 1.0
		s = S.DASH
		return 0.0
	var e := r.orbit.elements()
	if _lows > 0 and (_lows == 2 or left < _t0 * 0.3) and v.dot(p) < 0.0:
		if _lows == 2:
			_t0 = left
		_lows -= 1
		if _is_entry() and _lows == 1:
			_to_sea(r)
			s = S.LOWER
			return 0.0
		if absf(Orbit.R + float(e.peri) - _low()) > (1000.0 if _is_entry() else _low() * 0.01):
			s = S.LOWER
			return 0.0
	if _is_entry():
		if r.height_now < 1.5e6:
			_land(r)
			return t
		var far := (r.height_now - 1.4e6) / maxf(v.length() * 1.4, 1.0)
		return _drift(r, minf(t, maxf(far, _dt)), far)
	var half := _time(r, _brake_v(r, p, v)) * 0.5
	var go := left - half
	if _lows > 0:
		go = minf(go, left - _t0 * 0.29)
	if left < half or v.dot(p) > 0.0 and p.length() < _low() * 3.0:
		s = S.BRAKE
		return 0.0
	if go < 200.0 and _lows == 0:
		_face(r, r.orbit.inertial_velocity().normalized() * -1.0)
	return _drift(r, minf(t, maxf(go, _dt)), go)


## 海に降りられるように、大気に入る向き (_hand) と、地球へ落ちていく速さ (_in) を選ぶ。
## 速く落ちれば早く着き、そのぶん地球が回る前の、東の所に降りる
func _to_sea(r: Rocket) -> void:
	var p := _p(r)
	var v := _v(r)
	var u := p.normalized()
	var side := (v - u * v.dot(u)).normalized()
	var g := _glide(r)
	_hand = side
	_in = v.dot(u)
	for k in 12:
		for a in [0.0, 25.0, -25.0, 60.0, -60.0]:
			var d := side.rotated(u, deg_to_rad(a))
			var fall := v.dot(u) - (v.length() * 0.03 + 10.0) * k
			var w := Trip.aim_low(p, u * fall, _low(), Orbit.MU, d)
			if (w - v).length() > have(r) * 0.8:
				continue
			var o := r.orbit.copy()
			var q := Solar.from_j2000(Solar.main, w.x, w.y, w.z)
			o.vx = q[0]; o.vy = q[1]; o.vz = q[2]
			o.coast(maxf(Trip.to_peri(o) - 400.0, 0.0))
			if _is_sea(_predict(o, g, NAN)[2], 2.5):
				_hand = d
				_in = fall
				return


func _is_entry() -> bool:
	return touchdown and _b.id == "earth" and _legs.is_empty()


func _brake_v(r: Rocket, _q: Vector3, _w: Vector3) -> float:
	var rp := Orbit.R + float(r.orbit.elements().peri)
	return absf(sqrt(maxf(r.orbit.inertial_velocity().length_squared() - 2.0 * Orbit.MU / r.orbit.radius() + 2.0 * Orbit.MU / rp, 0.0)) - sqrt(Orbit.MU / rp))


func _brake(r: Rocket, t: float) -> float:
	_say = "減速して、%sの軌道に入っています" % _b.name
	var p := _p(r)
	var v := _v(r)
	var u := p.normalized()
	var hor := (v - u * v.dot(u)).normalized()
	if hor == Vector3.ZERO:
		hor = u.cross(Vector3(0.1, 0.2, 1.0)).normalized()
	var c := sqrt(Orbit.MU / p.length())
	if not r.rs.endless and have(r) < (hor * c - v).length() * 1.03 + 30.0:
		_small = true      # 円くする燃料は無い。細長い軌道で止める
	if _small:
		c = sqrt(2.0 * Orbit.MU * (1.0 / p.length() - 1.0 / (p.length() + _b.soi * 0.3)))
		if v.length() <= c * 1.001:
			s = S.DROP
			return 0.0
	var used := _push_to(r, hor * c, t, S.DROP)
	return used


## 着いた。次の行き先があれば続ける
func _drop(r: Rocket, _t: float) -> float:
	if not _legs.is_empty():
		_next(r)
		return 0.0
	if touchdown and _b.id == "earth":
		_land(r)
		return 0.0
	var e := r.orbit.elements()
	var shape := "（近い所 %s・遠い所 %s）" % [RocketHud.dist(float(e.peri)), RocketHud.dist(float(e.apo))] if is_finite(float(e.apo)) else ""
	_end(r, true, "%sに着きました。%s軌道に乗っています%s" % [_b.name, "燃料を残して、細長い" if _small else "", shape])
	return 0.0


## 地球の帰還の自動操縦へ渡す
func _land(r: Rocket) -> void:
	r.cutoff()
	r.set_warp(1.0)
	var q := RocketPilot.land(r, goal if not _is_entry() or _dash else Vector2(NAN, NAN))
	q.done.connect(func(ok, x): done.emit(ok, x))
	r.autopilot = q


# ---------------------------------------------------------------- 燃料が減らない機体: 加速し続けて、途中から減速し続ける

func _escape(r: Rocket, t: float) -> float:
	_say = "%sから離れています" % Solar.main.name
	var v := _v(r)
	if Solar.main.up == null or v.length_squared() > 2.3 * Orbit.MU / r.orbit.radius() and r.height_now > Orbit.R * 0.4 or Solar.main == _b:
		s = S.DASH if Solar.main != _b else S.BRAKE
		return 0.0
	var a := _acc(r)
	if a <= 0.0:
		_end(r, false, "この段にはエンジンがありません")
		return t
	_pace(r, minf((Solar.t - _since) * 0.5 + 6.0, r.orbit.radius() / v.length() * 0.2), 200.0)
	if not _face(r, r.orbit.inertial_velocity().normalized()):
		r.warp = 1.0
		return _drift(r, minf(t, _dt))
	var h := minf(t, 2.0)
	r.burn(h, r.orbit.inertial_velocity().normalized() * a)
	return h


func _run(r: Rocket, t: float) -> float:
	if not _fuel(r):
		return t
	var a := _acc(r)
	var p := Solar.ship(r.orbit)
	Solar.refresh(_b)
	var to := Vector3(_b.x - p[0], _b.y - p[1], _b.z - p[2])
	var m := Solar.velocity(Solar.main)
	var n := Solar.velocity(_b)
	var w := _v(r) + Vector3(m[0] - n[0], m[1] - n[1], m[2] - n[2])      # 行き先から見た速度
	# 弱い機関では、重力が推力の半分になる所より下へは行かない
	var stay := maxf(_stay(_b), minf(sqrt(2.0 * _b.gm / a), _b.soi * 0.2))
	var f := to.normalized()
	# 中心ではなく、横を通って回り始める所をねらう
	if _hand == Vector3.ZERO:
		_hand = w - f * w.dot(f)
		if touchdown and goal.is_finite():      # 降りる所の真上も通るように、北極と南極を通る軌道に入る
			_hand = Vector3(0.0, 0.0, 1.0) - f * f.z
		if _hand.length() < (0.1 if touchdown and goal.is_finite() else 1.0):
			_hand = f.cross(Vector3(0.1, 0.2, 1.0))
	if to.length() > stay * 5.0 or absf(_hand.length() - 1.0) > 0.01:      # 近くでは、ねらう点を動かさない
		_hand = (_hand - f * _hand.dot(f)).normalized()
	var aim := to + _hand * stay
	var d := aim.length()
	f = aim / d
	var name_ := ""
	var turn := _dodge(p, to, f)
	if turn[1] != "":
		f = turn[0]
		name_ = "（%sをよけています）" % turn[1]
	var vc := sqrt(_b.gm / stay)
	var g := _b.gm / (stay * stay)
	var ab := maxf(0.3 * a, 0.75 * a - g)
	var most := sqrt(vc * vc + 2.0 * ab * d)
	var want := minf(most, _cap)
	var close := w.dot(f)
	var slow := close > want * 0.97 and want == most
	_say = "%s あと %s%s" % ["減速しています" if slow else "加速しています" if want == most else "近づいています", RocketHud.dist(to.length() - _b.r), name_]
	if d < stay * 0.3 and close < vc * 1.15 + 5.0 or d < stay * 0.03 or Solar.main == _b and to.length() < stay * 1.4 and close < 0.0:
		if Solar.main == _b or _b.up == null:
			s = S.BRAKE
			return 0.0
	# 早送り: 向きを変える所・着く所・噴射を始めた所のそばでは、ゆっくり
	var ease_ := minf(d / maxf(absf(close), 1.0) * 0.6, (Solar.t - _since) * 0.8 + 6.0)
	if not slow and want == most:
		ease_ = minf(ease_, (most - close) / (2.0 * a) + 6.0)
	_pace(r, ease_, 1.0e6)
	var h := minf(t, maxf(_dt * r.warp / 4.0, _dt))
	h = minf(h, maxf(d / maxf(w.length(), 1.0) * 0.1, 0.02))
	var cmd := (f * want - w) / maxf(2.0 * h, clampf(d / maxf(close, 1.0) * 0.02, 2.0, 60.0))
	if slow:
		cmd -= f * ab
	var q := _p(r)
	cmd += q * (Orbit.MU / pow(q.length(), 3.0)) if Orbit.MU / q.length_squared() > a * 0.002 else Vector3.ZERO
	if cmd.length() < a * 0.01:
		return _drift(r, h)
	var dir := Solar.world_from_j2000(r.orbit) * cmd.normalized()
	if not _face(r, dir, 0.3):
		_aligned = false
		r.warp = minf(r.warp, 20.0)
		return _drift(r, minf(t, _dt * r.warp))
	if not _aligned:
		_aligned = true
		_since = Solar.t
	r.burn(h, dir * minf(cmd.length(), a))
	return h


## まっすぐ行くと途中の天体に当たるなら、横を通る向き。[向き, よけている天体の名前]
func _dodge(p: PackedFloat64Array, to: Vector3, f: Vector3) -> Array:
	for b: Solar.Body in [Solar.main, Solar.by.sun, Solar.main.up if Solar.main.up else _b.up, _b.up]:
		if b == _b or b == null:
			continue
		Solar.refresh(b)
		var c := Vector3(b.x - p[0], b.y - p[1], b.z - p[2])
		var along := c.dot(f)
		if along <= 0.0 or along > to.length():
			continue
		var off := f * along - c
		var least := b.r * (1.3 if b.up else 4.0) + b.top()
		if off.length() < least:
			var side := off.normalized() if off.length() > b.r * 0.01 else f.cross(Vector3(0.3, 0.9, 0.2)).normalized()
			return [(c + side * (least * 1.25)).normalized() if c.length() > least * 1.05 else (side + f * 0.1 - c.normalized() * 0.4).normalized(), b.name]
	return [f, ""]
