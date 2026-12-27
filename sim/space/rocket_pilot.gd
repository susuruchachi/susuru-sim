class_name RocketPilot
extends RefCounted
## ロケットの自動操縦。
## 打ち上げ: 真上 → 高さで決まる角度へゆっくり倒す (空気の濃い間は迎え角を付けない) → 空気が薄くなったら、
##   残りの噴射時間から「その時間でちょうどねらいの高さ・上下の速さ 0 になる」上向きの加速を求めて機首を決める。軌道の速さで停止。
## 帰還: 降りたい所の手前で逆向きに噴射して近地点を大気の中へ下げ、機体の傾きで揚力の向きを変えて距離を合わせる。
##   カプセルはパラシュートで着水、立って降りる機体は噴射で止まる。

enum Phase { ASCENT, GUIDE, CIRCLE, WAIT, DEORBIT, COAST, ENTRY, POWERED, FINAL, CHUTE, DONE }
const G := 9.80665
const ENTRY_H := 120000.0

signal done(ok: bool, text: String)

var phase: int = Phase.ASCENT
var target_alt := 185000.0
var name := ""
var until := INF              # ここまで [s] は何もしない (時間を速められる)
var goal := Vector2(NAN, NAN) # 降りる所 (緯度, 経度)
var pad_y := NAN
var quick := true             # 待つ間、時間を速める
var _n := Vector3.ZERO        # 軌道の面 (回らない座標)
var _tgo := 400.0
var _search: Orbit
var _search_t := 0.0
var _best := [INF, 0.0]
var _arc := 0.0
var _arc_t := 0.0
var _u := 0.5
var _side := 1.0
var _calc := 0.0
var _miss := 0.0
var _hit := Vector2(NAN, NAN)
var _burn := 0.0
var _T := 20.0
var _sea: Image


static func launch(r: Rocket) -> RocketPilot:
	var p := RocketPilot.new()
	p.phase = Phase.ASCENT
	p.target_alt = r.rs.orbit_alt if not Solar.away() else maxf(Solar.main.top() * 1.2, clampf(Solar.main.r * 0.06, 3000.0, 200000.0))
	if r.clamped or r.landed():
		r.ignite()
		if not r.clamped:
			r.met = maxf(r.met, 0.0)
	r.auto_stage = true
	return p


static func circularize(_r: Rocket) -> RocketPilot:
	var p := RocketPilot.new()
	p.phase = Phase.CIRCLE
	return p


## at が NAN なら、降りられる海を自分で探す
static func land(r: Rocket, at := Vector2(NAN, NAN)) -> RocketPilot:
	var p := RocketPilot.new()
	p.goal = at
	p.phase = Phase.WAIT
	var e := r.orbit.elements() if r.high else {}
	if not r.high or r.height_now < 90000.0:
		p.phase = Phase.ENTRY
	elif float(e.peri) < 60000.0:
		p.phase = Phase.COAST
	return p


func status() -> String:
	match phase:
		Phase.ASCENT: return "打ち上げ: 上昇中"
		Phase.GUIDE: return "軌道へ: あと約 %d 秒の噴射" % roundi(_tgo)
		Phase.CIRCLE: return "軌道を円くする" + ("（遠地点まで %s）" % clock(until) if is_finite(until) and until > 5.0 else "")
		Phase.WAIT: return "帰還: 降りる所を選んでいます" if _search or not is_finite(until) else "帰還: 逆噴射まで %s" % clock(until)
		Phase.DEORBIT: return "帰還: 逆向きに噴射して高さを下げています"
		Phase.COAST: return "帰還: 大気圏まで降りています"
		Phase.ENTRY: return "帰還: 大気圏に突入中" + ("（ねらいとのずれ %d km）" % roundi(_miss / 1000.0) if _miss > 500.0 else "")
		Phase.POWERED: return "着陸: 噴射で減速しています"
		Phase.FINAL: return "着陸: 真下へ降りています"
		Phase.CHUTE: return "パラシュートで降りています"
	return ""


static func clock(t: float) -> String:
	if not is_finite(t):
		return "—"
	var s := int(maxf(t, 0.0))
	return "%d:%02d:%02d" % [s / 3600, s / 60 % 60, s % 60] if s >= 3600 else "%d:%02d" % [s / 60, s % 60]


func step(r: Rocket, dt: float) -> void:
	until = INF
	match phase:
		Phase.ASCENT: _ascent(r)
		Phase.GUIDE: _guide(r, dt)
		Phase.CIRCLE: _circle(r, dt)
		Phase.WAIT: _wait(r, dt)
		Phase.DEORBIT: _deorbit(r)
		Phase.COAST: _coast(r)
		Phase.ENTRY: _entry(r, dt)
		Phase.POWERED, Phase.FINAL: _powered(r, dt)
		Phase.CHUTE:
			if r.landed():
				_end(r, true, "着水しました。おかえりなさい" if r.splashed else "着陸しました。おかえりなさい")


func _end(r: Rocket, ok: bool, t: String) -> void:
	phase = Phase.DONE
	r.autopilot = null
	r.set_warp(1.0)
	r.aim = Rocket.Aim.MANUAL
	r.aim_up = Vector3.ZERO
	r._hold = r.global_basis
	done.emit(ok, t)


func _point(r: Rocket, d: Vector3, up := Vector3.ZERO) -> void:
	r.aim = Rocket.Aim.PILOT
	r.aim_dir = d.normalized()
	r.aim_up = up


# ---------------------------------------------------------------- 打ち上げ

func _ascent(r: Rocket) -> void:
	if r.clamped:
		return
	var h := r.height_now
	if not r.lit and r._ignite_at < 0.0 and r.prop > 0.0 and r.stage_t > 3.0:
		r.ignite()
	# 東へ
	var f := Vector3.RIGHT
	var k := clampf((h - maxf(r.pad.get("y0", 0.0), 0.0) - 400.0) / 67000.0, 0.0, 1.0)
	if Solar.away():      # 空気の薄い所では、早めに倒す
		k = clampf((h - r.ground.under_h - 150.0) / maxf(Solar.main.top() * 0.6, target_alt * 0.08), 0.0, 1.0)
	var path := deg_to_rad(90.0 - 70.0 * sqrt(k))
	var v := r.linear_velocity
	var act := atan2(v.y, maxf(Vector2(v.x, v.z).length(), 0.01)) if v.length() > 40.0 else PI * 0.5
	var lim := deg_to_rad(6.0) if r.q_dyn < 3000.0 else deg_to_rad(3.0)
	var pit := path if k <= 0.0 else act + clampf((path - act) * 1.5, -lim, lim)
	_point(r, f * cos(pit) + Vector3.UP * sin(pit))
	_limit(r, 2.4 if h < 15000.0 else 3.0, 38000.0)
	if Solar.away():
		if h > maxf(Solar.main.top() * 0.6, target_alt * 0.1):
			phase = Phase.GUIDE
	elif h > 55000.0 and r.high and (r.stage > 0 or r.rs.stages.size() < 3 or h > 90000.0):
		phase = Phase.GUIDE


## 加速と風圧を抑える (推力を絞れる機体だけ)
func _limit(r: Rocket, g: float, q := INF) -> void:
	if r.now().min_throttle >= 1.0:
		r.throttle = 1.0
		return
	var k := g * G * r.mass() / maxf(r.full_thrust(), 1.0)
	if q < INF:
		k *= clampf((q - r.q_dyn) / (q * 0.3), 0.35, 1.0)
	r.throttle = clampf(k, r.now().min_throttle, 1.0)


func _guide(r: Rocket, dt: float) -> void:
	var o := r.orbit
	var vi := o.inertial_velocity()
	var h := r.height_now
	if _n == Vector3.ZERO:
		_n = o.frame() * Vector3.UP.cross(Vector3(vi.x, 0.0, vi.z)).normalized()
	var n := o.frame().inverse() * _n
	n = (n - Vector3.UP * n.y).normalized()
	var fwd := n.cross(Vector3.UP).normalized()
	var rad := o.radius()
	var vh := vi.dot(fwd)
	var vc := Orbit.circular(target_alt)
	var need := vc - vh
	var a: float = r._thrust_now()[0] / r.mass()
	if not r.lit:
		if r.stage_t > 6.0 and r._ignite_at < 0.0 and r._part_at < 0.0:
			if r.prop > 0.0 and need > 2.0:
				r.ignite()
			elif r.next_stage() == null or r.next_stage().thrust <= 0.0:
				_end(r, false, "燃料が足りず、軌道に届きませんでした")
				return
		_point(r, r.aim_dir)
		return
	_limit(r, 2.2)
	var a_cmd := maxf(a, 1.0)
	_tgo = _time_to_go(r, need)
	var T := maxf(_tgo, 14.0)
	var av := 6.0 * (target_alt - h) / (T * T) - 4.0 * vi.y / T
	var up := av + Orbit.gravity(h) - vh * vh / rad
	var s := clampf(up / a_cmd, -0.55, 0.9)
	var side := -vi.dot(n) * 0.02
	_point(r, fwd * sqrt(1.0 - s * s) + Vector3.UP * s + n * clampf(side, -0.15, 0.15))
	if need - a * dt * 0.5 <= 0.0 or need < 60.0 and r.now().min_throttle < 1.0 and _fine(r, need, dt):
		r.cutoff()
		r.spool = 0.0
		var e := o.elements()
		_end(r, true, "軌道に乗りました（近地点 %d km・遠地点 %d km、1 周 %d 分）" % [roundi(e.peri / 1000.0), roundi(e.apo / 1000.0), roundi(e.period / 60.0)])


func _fine(r: Rocket, need: float, dt: float) -> bool:
	r.throttle = clampf(need / 2.0 * r.mass() / r.full_thrust(), r.now().min_throttle, 1.0)
	return need < maxf(r._thrust_now()[0] / r.mass() * dt, 0.3)


## 速さ need [m/s] を足すのにかかる時間。段を使い切ったら次の段で続ける
func _time_to_go(r: Rocket, need: float) -> float:
	if r.rs.endless:
		return need / maxf(r._thrust_now()[0] / r.mass(), 1.0)
	var t := 0.0
	var m := r.mass()
	for i in range(r.stage, r.rs.stages.size()):
		var s := r.rs.stages[i]
		if s.thrust <= 0.0:
			break
		var p := r.prop if i == r.stage else s.prop
		var ve := s.isp * RocketSpec.G0
		var full := ve * log(m / (m - p))
		if full >= need:
			return t + m * ve / s.thrust * (1.0 - exp(-need / ve))
		t += p / s.flow() + 3.0
		need -= full
		m -= p + s.dry
	return t + need / 5.0


# ---------------------------------------------------------------- 円い軌道に

func _circle(r: Rocket, dt: float) -> void:
	if not r.high:
		_end(r, false, "軌道に乗ってから使えます")
		return
	var e := r.orbit.elements()
	if not is_finite(float(e.apo)):
		_end(r, false, "地球から離れていく軌道なので、円くできません")
		return
	var vi := r.orbit.inertial_velocity()
	var a := maxf(r.full_thrust() / r.mass(), 0.01)
	# 遠地点で足りない速さ
	var ra := Orbit.R + float(e.apo)
	var at_apo := float(e.speed) * 0.0 + sqrt(maxf(2.0 * (0.5 * float(e.speed) * float(e.speed) - Orbit.MU / r.orbit.radius() + Orbit.MU / ra), 0.0))
	var dv := sqrt(Orbit.MU / ra) - at_apo
	if _burn == 0.0:
		if dv < 1.0:
			_end(r, true, "もう円い軌道です（高さ %d km）" % roundi(e.apo / 1000.0))
			return
		var wait := float(e.to_apo) - dv / a * 0.5
		if float(e.to_apo) > float(e.period) * 0.97:
			wait = 0.0
		_point(r, Vector3(vi.x, 0.0, vi.z))
		if wait > 0.5:
			until = wait - (12.0 if wait > 12.0 else 0.0)
			if wait <= 12.0:
				until = 0.0
			_hurry(r)
			return
		_burn = 1.0
		r.ignite()
	var hor := Vector3(vi.x, 0.0, vi.z).normalized()
	var d := hor * Orbit.circular(r.height_now) - vi
	_point(r, d)
	if d.length() > 3.0:
		_limit(r, 1.5)
	elif r.now().min_throttle < 1.0:
		r.throttle = clampf(d.length() * r.mass() / r.full_thrust(), r.now().min_throttle, 1.0)
	if d.length() < maxf(a * dt, 0.4) or d.normalized().dot(-r.global_basis.z) < 0.2 and d.length() < 30.0 or r.prop <= 0.0 and not r.rs.endless:
		r.cutoff()
		r.spool = 0.0
		e = r.orbit.elements()
		_end(r, true, "円い軌道になりました（近地点 %d km・遠地点 %d km）" % [roundi(e.peri / 1000.0), roundi(e.apo / 1000.0)])


func _hurry(r: Rocket) -> void:
	if not quick or not r.can_warp():
		return
	var w := 1.0
	for x in Rocket.WARPS:
		if x <= 10000.0 and until > x * (0.6 if x <= 100.0 else 2.0) and until > 8.0:
			w = x
	if w != r.warp:
		r.set_warp(w)


# ---------------------------------------------------------------- 帰還

## 突入の姿勢での [質量 ÷ 抗力面積, 揚抗比]
func _glide(r: Rocket) -> Vector2:
	var i := r.rs.stages.size() - 1
	var s := r.rs.stages[i]
	if s.capsule:
		return Vector2(s.dry / (1.3 * PI * s.r * s.r), 0.3)
	var L := s.z1 - s.z0
	return Vector2(r.mass() / (1.1 * 2.0 * s.r * L * pow(sin(BELLY), 3.0)), 1.0 / tan(BELLY))


const BELLY := deg_to_rad(62.0)      # 腹から入る機体の迎え角
const PERI := 35000.0


static func _fast_u(down: float, v: float) -> float:
	return clampf((down - 60.0) / 200.0, -1.0, 1.0) if v > 5000.0 else 0.5


## 逆噴射のあと、地面に届くまでの [角度 (地球の中心から), 時間, 着く所 (緯度, 経度)]。u: 揚力の上向きの割合 (NAN = 速く帰ってきたときの決まりで)
func _predict(o0: Orbit, g: Vector2, u: float) -> Array:
	var o := o0.copy()
	var a := Vector3(o.x, o.y, o.z).normalized()
	var t := 0.0
	var arc := 0.0
	var h := o.alt()
	for i in 900:
		h = o.alt()
		if h < 12000.0:
			break
		var dt := 20.0 if h > 160000.0 else 8.0 if h > ENTRY_H else 3.0
		var acc := Vector3.ZERO
		if h < ENTRY_H:
			var v := o.ground_velocity()
			var q := 0.5 * Airplane.density(h) * v.length_squared() / g.x
			var n := v.normalized()
			acc = -n * q + (Vector3.UP - n * n.y) * (q * g.y * (u if is_finite(u) else _fast_u(-v.y, v.length())))
		o.step(dt, acc, 20.0)
		t += dt
		var b := Vector3(o.x, o.y, o.z).normalized()
		arc += a.angle_to(b)
		a = b
		if t > 7000.0:
			break
	return [arc, t, Vector2(o.lat(), o.lon())]


func _is_sea(p: Vector2, wide := 1.0) -> bool:
	if _sea == null:
		_sea = (load("res://assets/space/earth_ocean.jpg") as Texture2D).get_image()
		if _sea.is_compressed():
			_sea.decompress()
	for d in [Vector2.ZERO, Vector2(1.5, 0), Vector2(-1.5, 0), Vector2(0, 2), Vector2(0, -2)]:
		var q: Vector2 = p + d * wide
		var x := clampi(int(fposmod(q.y + 180.0, 360.0) / 360.0 * _sea.get_width()), 0, _sea.get_width() - 1)
		var y := clampi(int((90.0 - q.x) / 180.0 * _sea.get_height()), 0, _sea.get_height() - 1)
		if _sea.get_pixel(x, y).r < 0.7:
			return false
	return absf(p.x) < 60.0


## 今の軌道から逆噴射した直後の軌道
func _after_burn(o: Orbit) -> Orbit:
	var q := o.copy()
	var v := q.inertial_velocity()
	var ra := q.radius()
	var rp := Orbit.R + PERI
	var want := sqrt(2.0 * Orbit.MU * rp / (ra * (ra + rp)))
	q.push(v.normalized() * (want - v.length()))
	return q


func _wait(r: Rocket, dt: float) -> void:
	r.auto_stage = false
	if _search == null and _best[0] == INF:
		var e := r.orbit.elements()
		if not is_finite(float(e.apo)):
			_end(r, false, "地球から離れていく軌道なので、そのままでは帰れません")
			return
		# エンジンのある段で帰る: いらない段を先に捨てる
		if r.next_stage() and r.next_stage().thrust > 0.0 and r.now().thrust > 0.0:
			r.separate()
			return
		var pr := _predict(_after_burn(r.orbit), _glide(r), 0.5)
		_arc = pr[0]
		_arc_t = pr[1]
		_search = r.orbit.copy()
		_search_t = 0.0
	if _search:
		r.set_warp(1.0)
		for i in 24:
			_search.step(30.0, Vector3.ZERO, 15.0)
			_search_t += 30.0
			if _search_t < 150.0:
				continue
			var p := Vector3(_search.x, _search.y, _search.z).normalized()
			var v := Vector3(_search.vx, _search.vy, _search.vz)
			v = (v - p * p.dot(v)).normalized()
			var q := p * cos(_arc) + v * sin(_arc)
			var at := Vector2(rad_to_deg(asin(clampf(q.z, -1.0, 1.0))), wrapf(rad_to_deg(atan2(q.y, q.x) - _search.ang - Orbit.OMEGA * _arc_t), -180.0, 180.0))
			var miss := 0.0
			if goal.is_finite():
				miss = Orbit.surface_dist(at, goal)
			elif not _is_sea(at):
				miss = 1.0e9
			if miss < float(_best[0]) - 20000.0 or _best[0] == INF:
				_best = [miss, _search_t]
				_hit = at
			if miss < 25000.0 or _search_t > 26.0 * 3600.0 or not goal.is_finite() and miss < 1.0 or miss > float(_best[0]) + 50000.0 and float(_best[0]) < 200000.0:
				_search = null
				if not goal.is_finite():
					goal = _hit
				_burn = float(_best[1])
				break
		if _search == null and float(_best[0]) > 1500000.0:
			_end(r, false, "今の軌道は、降りる所の近くを通りません")
		return
	_burn -= dt
	until = _burn - 25.0
	r.aim = Rocket.Aim.RETROGRADE
	if until > 1.0:
		_hurry(r)
		return
	r.set_warp(1.0)
	until = maxf(_burn, 0.0)
	if _burn <= 0.0:
		phase = Phase.DEORBIT
		if r.now().retro > 0.0 and r.now().thrust <= 0.0:
			r.toggle_retro()
		else:
			r.ignite()


func _deorbit(r: Rocket) -> void:
	r.aim = Rocket.Aim.RETROGRADE
	var e := r.orbit.elements()
	_limit(r, 0.6)
	if float(e.peri) <= PERI or r.prop <= 0.0 and not r.rs.endless:
		r.cutoff()
		r.spool = 0.0
		if float(e.peri) > 90000.0:
			_end(r, false, "燃料が足りず、大気圏まで下げられませんでした")
			return
		phase = Phase.COAST


func _coast(r: Rocket) -> void:
	r.auto_stage = false
	# 帰還カプセルだけにする
	while r.next_stage() and r.next_stage().capsule and r.height_now < 200000.0 or r.next_stage() and not r.now().capsule and r.height_now < 150000.0:
		r.separate()
		return
	_entry_aim(r)
	if r.height_now > ENTRY_H + 4000.0:
		var vy := r.linear_velocity.y
		until = (r.height_now - ENTRY_H - 3000.0) / maxf(-vy, 20.0) * 0.7
		if vy > -20.0:
			until = 60.0
		_hurry(r)
	else:
		r.set_warp(1.0)
		phase = Phase.ENTRY


func _entry_aim(r: Rocket) -> void:
	var v := r.linear_velocity.normalized()
	if v.length() < 0.5:
		return
	var bank := acos(clampf(_u, -1.0, 1.0)) * _side
	# 揚力の向き: 速度に垂直な上を、速度のまわりに傾ける
	var up := (Vector3.UP - v * v.y).normalized()
	var L := Basis(v, bank) * up
	if r.rs.stages[-1].capsule:
		_point(r, -v, L)
		return
	# 腹 (-Y) を風上に、機首を上げて。機体の軸は速度から BELLY だけ起こす
	_point(r, v * cos(BELLY) + L * sin(BELLY), L * cos(BELLY) - v * sin(BELLY))


func _entry(r: Rocket, dt: float) -> void:
	var s := r.now()
	if s.capsule:
		if r.chute > 0:
			phase = Phase.CHUTE
			return
	elif r.rs.vertical_landing and _time_to_burn(r):
		phase = Phase.POWERED
		_T = 60.0
		return
	elif not r.rs.vertical_landing and r.landed():
		_end(r, not r.wrecked, "地上に戻りました")
		return
	if not goal.is_finite():
		# 月などから速く帰ってきたとき: 沈みすぎれば揚力を上へ、はね上がりそうなら下へ
		_u = _fast_u(-r.linear_velocity.y, r.airspeed)
		_side = 1.0 if fmod(r.stage_t, 50.0) < 25.0 else -1.0      # 左右を入れ替えて、横へずれないように
	_calc -= dt
	if _calc <= 0.0 and r.high and r.airspeed > 1200.0 and goal.is_finite():
		_calc = 2.5
		var g := _glide(r)
		var p := _predict(r.orbit, g, _u)
		var p2 := _predict(r.orbit, g, _u + 0.12)
		var me := Vector2(r.orbit.lat(), r.orbit.lon())
		var to := Orbit.surface_dist(me, goal)
		var d := Orbit.surface_dist(me, p[2])
		var slope := (Orbit.surface_dist(me, p2[2]) - d) / 0.12
		_miss = Orbit.surface_dist(p[2], goal)
		_hit = p[2]
		if absf(slope) > 1000.0:
			_u = clampf(_u + clampf((to - d) / slope, -0.3, 0.3), -0.4, 0.98)
		# 左右: ねらいが進む向きのどちら側にあるか
		var w := Geo.to_world(goal.x, goal.y) - Geo.to_world(me.x, me.y)
		var v := r.linear_velocity
		var x := v.x * w.z - v.z * w.x      # 正 = 右 (南を z とした外積の y)
		var off := absf(x) / maxf(Vector2(v.x, v.z).length(), 1.0)
		if off > 8000.0 + 0.01 * to:
			_side = 1.0 if x > 0.0 else -1.0
	_entry_aim(r)


# ---------------------------------------------------------------- 噴射で降りる

## 噴射を始める高さまで来たか。燃料が減る機体は、止まりきれるぎりぎり近くまで空気の抵抗で落ちて燃料を残し、
## ねらいまで遠ければ、そこまで飛ばずに真下の近くへ降りる
func _time_to_burn(r: Rocket) -> bool:
	if r.rs.endless:
		return r.height_now < 16000.0 or r.airspeed < 700.0 and r.height_now < 30000.0
	var a := r.full_thrust() / r.mass()
	if r.rs.max_g > 0.0:
		a = minf(a, r.rs.max_g * G)
	var v := r.linear_velocity
	if v.length() > 500.0 and r.height_now > 6000.0 or r.height_now > 5000.0 + v.length_squared() * 0.5 / maxf(a * 0.6 - G, 2.0):
		return false
	var p := r.global_position
	var to := Geo.to_world(goal.x, goal.y) if goal.is_finite() else p
	if Vector2(p.x - to.x, p.z - to.z).length() > 2000.0:
		goal = Geo.to_latlon(p + Vector3(v.x, 0.0, v.z) * 8.0)
	return true


## 燃料を残す降り方: 立ってから、止まりきれる速さの線まで落ちて、線に沿って減速する。横の速さは傾けて消す
func _burn_down(r: Rocket, over: float, amax: float) -> void:
	var v := r.linear_velocity
	var brake := clampf(amax * 0.6 - G, 1.5, 15.0)
	# エンジンが応えるまでの遅れの分、少し先の高さで決める
	var left := maxf(over - 8.0 + v.y * 0.5, 0.0)
	var want := sqrt(2.0 * brake * left) + 2.5
	var need := G + brake * clampf(left / 10.0, 0.0, 1.0) + (-want - v.y) * 0.8
	var side := (Vector3(-v.x, 0.0, -v.z) * 0.5).limit_length(G * 0.35)
	_point(r, Vector3(side.x, G, side.z))
	var face := -r.global_basis.z
	var t := r.mass() * need / maxf(face.y, 0.5) / maxf(r.full_thrust(), 1.0)
	var least := maxf(r.now().min_throttle, 0.03)
	if face.y < 0.8 or t < least * 0.6 or not r.lit and -v.y < want * 0.92:
		r.cutoff()
		return
	if not r.lit:
		r.ignite()
	r.throttle = clampf(t, least, 1.0)


func _powered(r: Rocket, dt: float) -> void:
	if r.landed():
		r.cutoff()
		_end(r, not r.wrecked, "着水しました。おかえりなさい" if r.splashed else "着陸しました。おかえりなさい")
		return
	r.aim_up = Vector3.ZERO
	var at := Geo.to_world(goal.x, goal.y) if goal.is_finite() else Vector3(r.global_position.x, 0.0, r.global_position.z)
	if not goal.is_finite():
		goal = Geo.to_latlon(at)
	var ground: float = r._surface(Vector3(at.x, 500.0, at.z))[0] if r.height_now < 30000.0 else 0.0
	if is_nan(ground):
		ground = 0.0
	var foot := r.now().z1 - r._cg
	at.y = ground + foot
	var p := r.global_position
	var v := r.linear_velocity
	var gv := Vector3(0, -Orbit.gravity(r.height_now), 0)
	var amax := r.full_thrust() / r.mass()
	if r.rs.max_g > 0.0:
		amax = minf(amax, r.rs.max_g * G)
	var away := Vector2(p.x - at.x, p.z - at.z).length()
	var over := p.y - at.y
	if not r.rs.endless:
		_burn_down(r, over, amax)
		return
	var acc: Vector3
	if phase == Phase.POWERED:
		var goal_p := at + Vector3(0, 60.0, 0)
		var vt := Vector3(0, -6.0, 0)
		if over < 110.0 and away < 25.0 and v.length() < 25.0:
			phase = Phase.FINAL
			return
		# 残り時間 T の 3 次式の道。必要な加速がエンジンの 7 割に収まり、地面をくぐらない、いちばん短い T
		_T = maxf(_T - dt, 4.0)
		var best := NAN
		var T := maxf(_T * 0.75, 4.0)
		for i in 40:
			var c := (goal_p - p) * (6.0 / (T * T)) - (v * 4.0 + vt * 2.0) / T
			var e := (goal_p - p) * (-6.0 / (T * T)) + (v * 2.0 + vt * 4.0) / T
			var low := false
			for k in [0.3, 0.5, 0.7, 0.85]:
				var t: float = T * k
				var jj := (e - c) / T
				if p.y + v.y * t + c.y * t * t * 0.5 + jj.y * t * t * t / 6.0 < goal_p.y - 25.0:
					low = true
			if not low and (c - gv).length() < amax * 0.7 and (e - gv).length() < amax * 0.8 and (c - gv).y > 0.0:
				best = T
				acc = c - gv
				break
			T *= 1.08
		if is_nan(best):
			acc = (-v / 6.0 - gv)
			if acc.y < 1.0:
				acc.y = 1.0
		else:
			_T = best
	else:
		var w := Vector3(at.x - p.x, 0.0, at.z - p.z) * 0.25
		w = w.limit_length(4.0)
		w.y = -clampf(over * 0.22, 1.2, 12.0)
		acc = (w - v) * Vector3(0.6, 1.2, 0.6) - gv
		var tilt := Vector2(acc.x, acc.z)
		if tilt.length() > acc.y * 0.2:
			tilt = tilt.normalized() * acc.y * 0.2
			acc = Vector3(tilt.x, acc.y, tilt.y)
	_point(r, acc)
	var face := -r.global_basis.z
	if face.dot(acc.normalized()) < 0.75:
		r.cutoff()        # 向きが合うまで吹かさない
		return
	if not r.lit:
		r.ignite()
	r.throttle = clampf(r.mass() * acc.dot(face) / maxf(r.full_thrust(), 1.0), maxf(r.now().min_throttle, 0.03), 1.0)
