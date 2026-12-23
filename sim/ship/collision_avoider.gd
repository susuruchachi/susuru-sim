class_name CollisionAvoider
extends RefCounted
## 自動操船が他船を避ける判断。1 秒に 1 回 update() を呼ぶと、針路のずらし (turn) と速さの上限 (cap) が決まる。
## - このまま進んだときの自船の動き (道順どおりの針路、機関と抵抗から求めた速さの変化) を先まで計算し、どれかの船が
##   安全距離より近づくなら衝突のおそれあり。どちらが避けるかは NavRules で決め、出会いが終わるまで変えない
## - 避ける側: 横切りは減速・停止 (足りなければ右へ変針)、行会いは右へ変針、追越しは左右どちらかへ変針。
##   候補を小さい動作から順に同じ計算で試し、安全に離れて、相手の前を横切らない最初のものを選ぶ
## - 避けない側 (保持船): 針路と速力を保つ。相手が避けずに迫り、これ以上待つと避けきれなくなる前に、減速・停止か右への変針で避ける
## - 川や狭い水路では、岸までの幅から安全距離を縮め、行き合う船とは止まらずに右側へ寄ってすれ違う (NarrowWater)。
##   陸で隔てられた隣の川の船は数えない
## - 避ける動作は、元の針路と速さに戻しても安全と分かるまで続ける

## 針路をずらす角度 [度、右が正] と、テレグラフの段の上限
var turn := 0.0
var cap := 3
## 避ける動作をしている
var active := false
## 狭い水路で、道の線に沿ったまま右へ寄る量 [m] (左は負)。shifting のときだけ使う
var shift := 0.0
var shifting := false
## いま相手にしている船の説明 (無ければ空)
var note := ""

const FREE := [0.0, 3]
const CROSS := [[0.0, 2], [0.0, 1], [0.0, 0], [0.0, -2], [30.0, 3], [45.0, 3], [60.0, 3], [90.0, 3],
	[45.0, 1], [90.0, 1], [60.0, -2]]
const HEAD := [[20.0, 3], [30.0, 3], [45.0, 3], [60.0, 3], [90.0, 3], [30.0, 1], [60.0, 1], [60.0, 0], [0.0, 0], [0.0, -2]]
const PASS := [[20.0, 3], [-20.0, 3], [30.0, 3], [-30.0, 3], [45.0, 3], [-45.0, 3], [60.0, 3], [-60.0, 3],
	[0.0, 2], [0.0, 1], [0.0, 0], [0.0, -2]]
## 狭い水路 (3 つ目 = 横へ寄る): 行き合いは止まらない。前の船には、追い越せなければ続く
const MEET := [[0.0, 3, true], [0.0, 2, true], [0.0, 1, true]]
const FOLLOW := [[0.0, 3, true], [0.0, 2, true], [0.0, 2], [0.0, 1], [0.0, 0], [0.0, -2]]
const ROUND := [[0.0, 2, true], [0.0, 1, true]]
## 先を計算する刻みの数
const STEPS := 40

var _duty := {}          # 相手の id → NavRules.Duty (出会いが終わるまで同じ)
var _accel := {}         # 段 → 速さごとの加速度の表
var _accel_ship := 0
var _u_max := 1.0
var _said := 0

# 計算に使う今の状態
var _s: Ship
var _me: NavRules.Vessel
var _route: PackedVector2Array
var _prev := Vector2.INF
var _heading := 0.0
var _horizon := 300.0
var _water: NarrowWater
var _dir := Vector2.ZERO        # 道順の今の区間の向き
var _width := Vector2.INF       # 左右の岸までの距離
var _free := INF                # 水路の幅 (広い海なら INF)
var _sep := {}                  # 相手の id → [あと何回このまま使うか, 陸で隔てられているか]
var _pass_id := 0                # _pass_side を決めた相手
var _pass_side := 0             # 相手のどちら側を通るか (右 = 1、左 = -1)
var _stall := 0.0               # 互いに止まったまま動けないでいる時間 [s]


func reset() -> void:
	_release()
	_duty.clear()
	_sep.clear()
	_stall = 0.0
	_said = 0


## 避ける動作をやめる (誰が避けるかの記録は、すれ違うまで残す)
func _release() -> void:
	turn = 0.0
	cap = 3
	shifting = false
	_pass_side = 0
	active = false
	note = ""


## 今の段 order に上限をかけたもの (止まったら後進はやめる)
func limit(order: int, kn: float) -> int:
	var o := mini(order, cap)
	return 0 if o < 0 and order >= 0 and kn < 1.0 else o


## heading: 道順が無いときに保つ針路 [度]。route: これから通る点。prev: 一つ前の点 (無ければ INF)。order: 避けないときのテレグラフの段。
## clear.call(方位 [度]) -> bool: その向きに陸・浅瀬が無いか
## water: 岸の調べもの (無ければ広い海とみなす)
## 避け始めたときだけ、知らせる文を返す
func update(s: Ship, others: Array, heading: float, route: PackedVector2Array, prev: Vector2, order: int, clear: Callable,
		water: NarrowWater = null) -> String:
	_s = s
	_me = NavRules.of_ship(s)
	_route = route
	_prev = prev
	_heading = heading
	_water = water
	_build_accel()
	var u := _me.vel.length()
	_horizon = clampf(20.0 * _me.length / maxf(u, 1.0), 300.0, 900.0)
	var near: Array[NavRules.Vessel] = []
	for o in others:
		# その時間のうちに近づける船だけ
		if o.pos.distance_to(_me.pos) < (maxf(u, 1.0) + o.vel.length()) * _horizon + 1500.0:
			if not _separated(o):
				near.append(o)
	_measure(near)
	if _free < INF:
		_horizon = clampf(8.0 * _me.length / maxf(u, 1.0), 90.0, 400.0)
	# 避けないで進むと、どの船に近づくか
	var margin := 1.25 if active else 1.0
	var risky: Array[NavRules.Vessel] = []
	var alive := {}
	for o in near:
		# すれ違って離れていくまでは、同じ出会いのうち
		if Traffic.cpa(_me.pos, _me.vel, o.pos, o.vel).y > 0.0 or o.pos.distance_to(_me.pos) < maxf(_safe(o), _me.length + o.length):
			alive[o.id] = true
		var r := _try(FREE, order, [o], 0.0)
		# 寄ってすれ違う間は、船尾が替わるまで元の線へ戻らない
		var passing: bool = shifting and _duty.has(o.id) and _duty[o.id].give_way and _duty[o.id].geometry != NavRules.Geometry.CROSSING \
			and (o.pos - _me.pos).dot(_dir) > -0.6 * (_me.length + o.length)
		if r.ratio < margin or passing:
			risky.append(o)
			alive[o.id] = true
			if not _duty.has(o.id):
				_duty[o.id] = _narrow_duty(o) if _free < INF else NavRules.duty(_me, o)
	for id in _duty.keys():
		if not alive.has(id):
			_duty.erase(id)
	# 互いに止まってしまったら、間隔を少しずつ詰めて抜け出す
	var stuck := active and u < 0.5
	for o in risky:
		if o.vel.length() > 0.7 and not (_free < INF and _duty[o.id].geometry == NavRules.Geometry.HEAD_ON):
			stuck = false
	_stall = minf(_stall + 1.0, 60.0) if stuck else maxf(_stall - 0.2, 0.0)
	if risky.is_empty():
		_release()
		return ""
	# 避ける側か。保持船のときは、待てなくなったら避ける
	var give: NavRules.Vessel = null
	var late: NavRules.Vessel = null
	for o in risky:
		if _duty[o.id].give_way:
			if give == null or _me.pos.distance_to(o.pos) < _me.pos.distance_to(give.pos):
				give = o
		elif late == null and (active or _must_act(o, order)):
			late = o
	var main := give if give else (late if late else risky[0])
	var d: NavRules.Duty = _duty[main.id]
	var where := _side(main)
	if give == null and late == null:
		turn = 0.0
		cap = 3
		shifting = false
		note = "%s%sが避ける番 (%s)。針路と速力を保っています" % [where, main.name, d.reason]
		return ""
	var list: Array = CROSS
	if _free < INF and d.geometry != NavRules.Geometry.CROSSING:
		if main.id != _pass_id:
			_pass_side = 0
			_pass_id = main.id
		var meeting := d.geometry == NavRules.Geometry.HEAD_ON
		if meeting and _pass_side == 0:
			_pass_side = NarrowWater.meet_side(_me, main)
		shift = NarrowWater.lateral(_me, main, _width, _dir, meeting, _pass_side)
		if not meeting:
			_pass_side = 1 if (main.pos - _me.pos).dot(Vector2(-_dir.y, _dir.x)) < shift else -1
		list = MEET
		if main.vel.length() < 0.7:
			list = ROUND
		elif d.geometry == NavRules.Geometry.OVERTAKING:
			list = FOLLOW
	elif give:
		if d.geometry == NavRules.Geometry.HEAD_ON:
			list = HEAD
		elif d.geometry == NavRules.Geometry.OVERTAKING or main.vel.length() < 2.0:
			list = PASS
	_choose(list, order, near, clear)
	active = true
	var act := "右へ %d° 変針" % roundi(turn) if turn > 0.0 else ("左へ %d° 変針" % roundi(-turn) if turn < 0.0 else "")
	if shifting:
		act = "右へ寄って通過" if shift >= 0.0 else "左へ寄って通過"
	if cap < order:
		act += ("、" if act != "" else "") + ("停止" if cap <= 0 else "減速")
	note = "%s%sを避けています: %s (%s)" % [where, main.name, act, d.reason if give else "相手が避けないため"]
	if _said == main.id:
		return ""
	_said = main.id
	return note


## 候補を順に試して turn と cap を決める。今の動作で足りているうちは変えない
func _choose(list: Array, order: int, near: Array[NavRules.Vessel], clear: Callable) -> void:
	var base := _leg_deg(_me.pos, 0)
	var best := -INF
	var pick: Array = [0.0, -2]
	if active and (turn == 0.0 or clear.call(base + turn)):
		var r := _try([turn, cap, shifting], order, near, 0.0)
		if r.ratio >= 1.0 and not r.ahead:
			return
		# ずっと良い動作があるときだけ変える
		best = minf(r.ratio, 1.1) - (0.5 if r.ahead else 0.0) + 0.1
		pick = [turn, cap, shifting]
	for c in list:
		if c[0] != 0.0 and not clear.call(base + c[0]):
			continue
		var r := _try(c, order, near, 0.0)
		var score: float = minf(r.ratio, 1.1) - (0.5 if r.ahead else 0.0)
		if score > best + 0.02:
			best = score
			pick = c
			if score >= 1.1:
				break
	turn = pick[0]
	cap = pick[1]
	shifting = pick.size() > 2 and pick[2]


## 相手と陸で隔てられているか (3 回に 1 回だけ調べ直す)
func _separated(o: NavRules.Vessel) -> bool:
	if _water == null:
		return false
	var c: Array = _sep.get(o.id, [0, false])
	if c[0] <= 0:
		var t := maxf(Traffic.cpa(_me.pos, _me.vel, o.pos, o.vel).y, 0.0)
		c = [3, _water.separated(_me.pos, o.pos, _along(_me.vel.length() * t), o.pos + o.vel * t)]
	c[0] -= 1
	_sep[o.id] = c
	return c[1]


## 道順に沿って s [m] 進んだ所
func _along(s: float) -> Vector2:
	if _route.is_empty():
		return _me.pos + _me.vel.normalized() * s
	var p := _me.pos
	for q in _route:
		var d := p.distance_to(q)
		if d >= s:
			return p.move_toward(q, s)
		s -= d
		p = q
	return p


## 近くに船がいるとき、水路の幅を測る
func _measure(near: Array[NavRules.Vessel]) -> void:
	_free = INF
	var a := deg_to_rad(_leg_deg(_me.pos, 0))
	_dir = Vector2(sin(a), -cos(a))
	if _water == null:
		return
	for o in near:
		if o.pos.distance_to(_me.pos) < 2500.0:
			_width = _water.width(_me.pos, _dir, 1.5 * _me.length + 30.0)
			if _width.x + _width.y < NarrowWater.WIDE:
				_free = _width.x + _width.y
			return


## 狭い水路での役目。曲がった水路では向きが斜めにずれるので、横切りとみなすのは本当に横を向いた船だけ
func _narrow_duty(o: NavRules.Vessel) -> NavRules.Duty:
	var ahead := (o.pos - _me.pos).dot(_dir) > 0.0
	if o.vel.length() < 0.5 and ahead:
		return NavRules.Duty.new(true, "止まっている船", NavRules.Geometry.OVERTAKING)
	match NarrowWater.flow(_dir, o):
		-1:
			return NavRules.Duty.new(true, "狭い水路では右側を通る", NavRules.Geometry.HEAD_ON)
		1:
			return NavRules.Duty.new(ahead, "追い越す船が避ける", NavRules.Geometry.OVERTAKING)
	return NavRules.duty(_me, o)


## 保持船が動くとき: 最接近が近い、または 30 秒待ってから避けたのでは十分に離れられない
func _must_act(o: NavRules.Vessel, order: int) -> bool:
	var c := Traffic.cpa(_me.pos, _me.vel, o.pos, o.vel)
	# かすめる程度なら、相手が避け終わるのを待つ
	if c.x >= 0.6 * _safe(o):
		return false
	if c.y < clampf(4.0 * _me.length / maxf(_me.vel.length(), 1.0), 60.0, 240.0):
		return true
	for p in [[0.0, 0], [0.0, -2], [60.0, 3], [90.0, 1]]:
		if _try(p, order, [o], 30.0).ratio >= 0.9:
			return false
	return true


## 変針して避けている間の針路 [度]。道の区間の向きからずらす (道の線へは戻ろうとしない)。変針していなければ brg のまま
func course(brg: float) -> float:
	if shifting:
		return fposmod(_leg_deg(_me.pos, 0) + rad_to_deg(NarrowWater.lateral_angle(shift, _me.length)), 360.0)
	return brg if turn == 0.0 else fposmod(_leg_deg(_me.pos, 0) + turn, 360.0)


## 道順の wp 番目の点へ向かう区間の向き [度]
func _leg_deg(p: Vector2, wp: int) -> float:
	if _route.is_empty():
		return _heading
	var a := _route[wp - 1] if wp > 0 else _prev
	var d := _route[wp] - (a if a != Vector2.INF else p)
	return rad_to_deg(atan2(d.x, -d.y))


func _side(o: NavRules.Vessel) -> String:
	var b := rad_to_deg(NavRules.bearing_from(_me, o))
	if absf(b) < 12.0:
		return "正面の"
	if absf(b) > 112.5:
		return "後ろの"
	return "右舷の" if b > 0.0 else "左舷の"


## 動作 plan = [針路のずらし, 段の上限] を wait 秒後に始めたときの、自船の先の動きと相手 (等速で直進とみなす) の近づき方。
## ratio: 距離 ÷ 安全距離 の一番小さい値。もう離れていくだけの近さは数えない。ahead: 避ける相手の船首の前を横切る
func _try(plan: Array, order: int, others: Array, wait: float) -> Dictionary:
	var L := _me.length
	var p := _me.pos
	var psi := _me.psi
	var r := -_s.angular_velocity.y
	var u := maxf(_me.vel.dot(Vector2(sin(psi), -cos(psi))), 0.0)
	var dt := _horizon / STEPS
	var side: bool = plan.size() > 2 and plan[2]
	var right := Vector2(-_dir.y, _dir.x)
	var wp := 0
	var ratio := INF
	var ahead := false
	var n := others.size()
	var rel := PackedVector2Array()
	var safe := PackedFloat32Array()
	for o in others:
		rel.append(p - o.pos)
		safe.append(_safe(o))
	for i in STEPS:
		var t := dt * i
		var on := t >= wait
		var o_now := mini(order, plan[1]) if on else order
		var want := deg_to_rad(_heading)
		if not _route.is_empty():
			while wp < _route.size() - 1 and p.distance_to(_route[wp]) < maxf(2.0 * L, u * dt):
				wp += 1
			var to := _route[wp] - p
			if wp == _route.size() - 1 and to.length() < maxf(2.0 * L, u * dt):
				break     # 目的地に着く
			# Autopilot._aim と同じく、道の線の少し先を目指す (避けたあと線へ戻る動きも入る)
			var a := _route[wp - 1] if wp > 0 else _prev
			if a != Vector2.INF:
				var l := a.distance_to(_route[wp])
				var d := (_route[wp] - a) / maxf(l, 0.1)
				var s := (p - a).dot(d)
				var look := maxf(2.5 * L, 100.0)
				if s >= 0.0 and s + look < l and absf((p - a).cross(d)) <= 2.0 * look:
					to = a + d * (s + look) - p
			want = atan2(to.x, -to.y)
		if on and side and wp == 0:
			want = atan2(_dir.x, -_dir.y) + NarrowWater.lateral_angle(shift - (p - _me.pos).dot(right), L)
		elif on and plan[0] != 0.0:
			want = deg_to_rad(_leg_deg(p, wp) + plan[0])
		# 2 つに分けて進める (曲がり始めの遅れが粗くならないように)
		var h := dt * 0.5
		for k in 2:
			var rmax := 0.4 * maxf(u, 0.3) / L
			var tau := 1.5 * L / maxf(u, 1.0)
			var goal := clampf(wrapf(want - psi, -PI, PI) / maxf(2.0 * tau, h), -rmax, rmax)
			r += (goal - r) * (1.0 - exp(-h / tau))
			psi += r * h
			u = clampf(u + _acc(o_now, u) * h, 0.0, _u_max)
			p += Vector2(sin(psi), -cos(psi)) * u * h
		for j in n:
			var o: NavRules.Vessel = others[j]
			var a := rel[j]
			var b := p - (o.pos + o.vel * (t + dt))
			rel[j] = b
			var q := Geometry2D.get_closest_point_to_segment(Vector2.ZERO, a, b).length()
			if b.length_squared() < a.length_squared():
				ratio = minf(ratio, q / safe[j])
			elif q < a.length() - 0.01:
				ratio = minf(ratio, q / safe[j])
			var f := Vector2(sin(o.psi), -cos(o.psi))
			if not ahead and _duty.has(o.id) and _duty[o.id].give_way and _duty[o.id].geometry == NavRules.Geometry.CROSSING \
					and o.vel.length() > 1.0 and signf(f.cross(a)) != signf(f.cross(b)):
				var x := f.dot(a.lerp(b, 0.5))
				ahead = x > 0.0 and x < 2.0 * safe[j]
	return {"ratio": ratio, "ahead": ahead}


## 安全に離す距離。追越しは近くを通ってよい
func _safe(o: NavRules.Vessel) -> float:
	var geo: NavRules.Geometry = _duty[o.id].geometry if _duty.has(o.id) else NavRules.geometry(_me, o)
	var d := Traffic.safe_dist(_me.length, o.length)
	if _free < INF:
		d = minf(d, NarrowWater.safe_gap(_me, o, _free))
	d *= 0.6 if geo == NavRules.Geometry.OVERTAKING else 1.0
	return maxf(d * clampf(1.0 - (_stall - 15.0) / 30.0, 0.2, 1.0), NarrowWater.touch_gap(_me, o))


## 段 o、速さ u [m/s] での前後の加速度 (表から)
func _acc(o: int, u: float) -> float:
	var tab: PackedFloat32Array = _accel[clampi(o, -3, 3)]
	var x := clampf(u / _u_max, 0.0, 1.0) * (tab.size() - 1)
	var i := mini(int(x), tab.size() - 2)
	return lerpf(tab[i], tab[i + 1], x - i)


## 抵抗とプロペラの力 (Ship と同じ計算) から、段と速さごとの加速度の表を作る。船が変わったときだけ
func _build_accel() -> void:
	if _accel_ship == _s.get_instance_id():
		return
	_accel_ship = _s.get_instance_id()
	var m := _s.maneuver
	var keep := [m.last_thrust, m.last_X_P, m.last_crossflow_weight]
	var f := func(o: int, u: float) -> float:
		return (m.hull_forces(u, 0.0, 0.0).x + m.propeller_force(u, 0.0, 0.0, Telegraph.THROTTLE[o] * _s.max_rps)) / (_s.mass + m.m_x())
	# 全速で釣り合う速さ
	_u_max = 1.0
	while _u_max < 60.0 and f.call(3, _u_max) > 0.0:
		_u_max *= 1.1
	for o in range(-3, 4):
		var tab := PackedFloat32Array()
		for i in 25:
			tab.append(f.call(o, _u_max * i / 24.0))
		_accel[o] = tab
	m.last_thrust = keep[0]
	m.last_X_P = keep[1]
	m.last_crossflow_weight = keep[2]
