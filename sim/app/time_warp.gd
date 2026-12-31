class_name TimeWarp
extends Node
## 船と飛行機の時間の早送り (宇宙船は Rocket.warp が別に持つ)。
## want = 選んだ倍率。now = 今の倍率で、陸や他船が近い・着陸中などのときは、安全に操れる所まで自動で下がり、
## 離れるとまた上がる。ほかの場所 (他船・天気など) は、自分の刻みに now を掛けて進む。

const SHIP_STEPS: Array[float] = [1.0, 2.0, 4.0, 10.0, 30.0, 100.0, 300.0, 1000.0]
const PLANE_STEPS: Array[float] = [1.0, 2.0, 4.0, 10.0, 30.0, 100.0]
## 飛行機をふだんと同じ計算で進める倍率の上限。これより上は PlaneCruise
const FULL := 4.0
## 景色が読み込める、画面の中で進む速さの上限 [m/s]
const FASTEST := 10000.0
const FAST_COAST := 400.0
## 早送りの計算に使ってよい時間 (実際の時間に対する割合)。遅い端末では、これを超えない倍率まで
const BUSY := 0.3

## 今の倍率 (1 = ふだん)
static var now := 1.0
## 船 (自動操船も) と飛行機 (自動操縦も) を、この部品が進めている
static var ship_held := false
static var plane_held := false

signal changed

var main: Node
var want := 1.0
## 下げている理由 (空なら下げていない)
var why := ""
var ship_run := ShipCruise.new()
var plane_run := PlaneCruise.new()
var _cap := 1.0
var _t := 0.0
var _plane: Airplane
var _shown := ""
var _cost := 0.0       # 1 秒ぶん進めるのにかかる計算の時間 [秒]


func _init() -> void:
	process_physics_priority = -10     # 船や飛行機より先に


func _exit_tree() -> void:
	reset()


func reset() -> void:
	want = 1.0
	why = ""
	_cost = 0.0
	_release()
	now = 1.0


func _release() -> void:
	ship_run.end()
	plane_run.end()
	ship_held = false
	plane_held = false


func flying() -> bool:
	return main.flight != null and main.flight.active and is_instance_valid(main.flight.plane)


func steps() -> Array[float]:
	return PLANE_STEPS if flying() else SHIP_STEPS


## 倍率を 1 段上げる・下げる
func next(d: int) -> void:
	var s := steps()
	set_want(s[clampi(maxi(s.find(want), 0) + d, 0, s.size() - 1)])


func set_want(w: float) -> void:
	want = w
	_t = 0.0
	if w <= 1.0:
		reset()
		main.hud.toast("時間をふだんの速さに戻しました", 3.0, "warp")
	else:
		_limit()
		main.hud.toast(("時間 ×%d" % int(w)) if _cap >= w else "時間 ×%d。今は%sので ×%d まで" % [int(w), why, int(_cap)], 4.0, "warp")
	changed.emit()


## ボタンの文字
func label() -> String:
	if want <= 1.0:
		return "時間 ×1"
	return "時間 ×%d" % int(want) if now >= want * 0.99 else "時間 ×%d (%d)" % [int(now), int(want)]


func _physics_process(delta: float) -> void:
	var p: Airplane = main.flight.plane if flying() else null
	if p != _plane:
		_plane = p
		if want > 1.0 or now > 1.0:
			reset()
		changed.emit()
	if want <= 1.0 or p is Rocket or main.ship == null:
		if now != 1.0 or ship_held or plane_held:
			reset()
		return
	_t -= delta
	if _t <= 0.0:
		_t = 0.25
		_limit()
		if want <= 1.0:
			return
	# 下げるのはすぐ、上げるのは少しずつ
	var to := minf(want, _cap)
	now = minf(to, now * pow(3.0, delta))
	var t0 := Time.get_ticks_usec()
	if p:
		_fly(p, delta)
	else:
		_sail(delta)
	if now > 1.0:
		_cost = lerpf(_cost, (Time.get_ticks_usec() - t0) * 1.0e-6 / (delta * now), 0.03)


# ---------------------------------------------------------------- 船

func _sail(delta: float) -> void:
	var s: Ship = main.ship
	if now <= 1.0:
		if ship_held:
			ship_run.end()
			ship_held = false
		return
	if not ship_held or ship_run.ship != s:
		ship_run.end()
		ship_run.begin(s)
		ship_held = true
	var ap: Autopilot = main.autopilot
	var t := delta * now
	var n := ceili(t / (0.5 if now <= 100.0 else 1.0) - 0.001)
	for i in n:
		var h := t / n
		if ap:
			ap.tick(h)
		if main.hud and main.hud.wheel:
			main.hud.telegraph.advance(h)
			s.rudder_cmd = main.hud.wheel.command()
		ship_run.advance(h)
	ship_run.place(delta, clampf(1.0 - (now - 2.0) / 6.0, 0.0, 1.0))


# ---------------------------------------------------------------- 飛行機

func _fly(p: Airplane, delta: float) -> void:
	var f: Flight = main.flight
	if now > FULL:
		if not plane_held or plane_run.plane != p:
			plane_run.begin(p)
			plane_held = true
		var t := delta * now
		var n := ceili(t / 0.5 - 0.001)
		for i in n:
			if f.pilot:
				f.pilot.step(p, t / n)
			plane_run.advance(t / n, f.pilot != null)
		return
	if plane_held:
		plane_run.end()
		plane_held = false
	# 残りの 1 回分は、いつもどおり Flight と Airplane が進める
	var t := delta * (now - 1.0)
	var n := ceili(t / delta - 0.001)
	for i in n:
		if f.pilot:
			f.pilot.step(p, t / n)
		if not f.active or f.plane != p:
			return
		p.step(t / n)


# ---------------------------------------------------------------- どこまで上げてよいか

func _limit() -> void:
	_cap = INF
	why = ""
	if flying():
		_limit_plane(main.flight.plane)
	else:
		_limit_ship(main.ship)
	if _cost > 0.0:
		_at_most(maxf(BUSY / _cost, 2.0), "この端末の計算が追いつかない")
	_cap = maxf(floorf(_cap), 1.0)
	var key := why if _cap <= 1.0 else ""
	if key != _shown:
		_shown = key
		if key != "" and now > 1.0:
			main.hud.toast("%sので、時間をふだんの速さにしています" % key, 5.0, "warp")
	changed.emit()


func _at_most(w: float, reason: String) -> void:
	if w < _cap:
		_cap = w
		why = reason


func _limit_ship(s: Ship) -> void:
	var ap: Autopilot = main.autopilot
	var v := maxf(s.linear_velocity.length(), 1.0)
	if s.flooding.sunk or s.flooding.active:
		_at_most(1.0, "浸水している")
	if s.freeze and not s.cruising:
		_at_most(1.0, "船が止めてある")
	if s.grounding.aground or s.grounding.ashore:
		_at_most(1.0, "底や岸に当たっている")
	if s.sub.on and s.sub.under() and (absf(s.sub.order - s.sub.depth) > 3.0 or absf(s.sub.sink_rate) > 0.3 or absf(s.sub.pitch) > 0.05):
		_at_most(1.0, "深さを変えている")
	if main.torpedoes and not main.torpedoes.running.is_empty() or main.guns and main.guns.aiming:
		_at_most(1.0, "兵装を使っている")
	if main.canal and main.canal.near:
		_at_most(1.0, "運河の閘門が近い")
	if main.ice and (main.ice.now.x > 0.02 or not main.ice.bergs.bergs.is_empty()):
		_at_most(1.0, "氷の海にいる")
	if ap and ap.tugs and ap.tugs.job != ShipTugs.Job.NONE:
		_at_most(1.0, "タグボートが付いている")
	if main.tug_crew and main.tug_crew.count() > 0:
		_at_most(1.0, "タグボートが付いている")
	# 刻みが細かい小さな船
	_at_most(ShipCruise.MAX_STEPS * ShipCruise.step_for(s.hull_length, v) * Engine.physics_ticks_per_second, "小さな船な")
	if s.mooring.moored:
		return
	var nav := ap != null and ap.mode == Autopilot.Mode.NAV
	if nav:
		if ap.phase != Autopilot.Phase.SAIL:
			_at_most(1.0, "離着岸している")
		if ap.searching():
			_at_most(1.0 if ap.route.is_empty() else 4.0, "道順を探している")
		elif ap.in_trouble():
			_at_most(4.0, "陸や浅瀬をよけている")
		var left := Vector2(s.global_position.x - ap.target.x, s.global_position.z - ap.target.z).length() - 10.0 * s.hull_length
		_at_most(maxf(left / (v * 3.0), 4.0), "目的地が近い")
	else:
		var far := minf(v * want * 3.0, 20000.0) + 2.0 * s.hull_length
		var d := _shallow(s, far)
		if d < INF:
			var w := (d - 1.5 * s.hull_length) / (v * 3.0)
			_at_most(maxf(w, 1.0), "前に陸や浅瀬がある")
	if ap and ap.avoider.active:
		_at_most(10.0, "他船をよけている")
	var pp := Vector2(s.global_position.x, s.global_position.z)
	for o: TrafficShip in main.traffic.ships:
		if o.escorting() or o == main.traffic.chased:
			_at_most(10.0, "ほかの船と並んで走っている")
			continue
		var gap := o.pos.distance_to(pp) - 0.5 * (o.length + s.hull_length)
		_at_most(maxf(gap / ((v + absf(o.u)) * 3.0), 2.0), "他船が近い")
	_at_most((FAST_COAST if _near_land(s.global_position) else FASTEST) / v, "陸が近い")


## 船首の先 far [m] までで、最初に浅くなる所までの距離
func _shallow(s: Ship, far: float) -> float:
	if main.terrain == null or s.sub.on and s.sub.under():
		return INF
	var d := s.linear_velocity
	d.y = 0.0
	if d.length() < 0.3:
		return INF
	d = d.normalized()
	var draft := s.hull_depth + s.design_waterline
	for i in range(1, 61):
		var x := far * i / 60.0
		var h: float = main.terrain.height_at(s.global_position + d * x)
		if not is_nan(h) and (h > 0.0 or h <= -1.0 and -h < draft * 1.3 + 1.0):
			return x
	return INF


func _near_land(p: Vector3) -> bool:
	for r in [1000.0, 3000.0, 6000.0]:
		for i in 8:
			var a := TAU * i / 8.0
			var h: float = main.terrain.height_at(p + Vector3(cos(a), 0.0, sin(a)) * r)
			if not is_nan(h) and h > 0.0:
				return true
	return false


func _limit_plane(p: Airplane) -> void:
	var f: Flight = main.flight
	var v := maxf(p.linear_velocity.length(), 1.0)
	if p.wrecked or p.in_water:
		want = 1.0
		reset()
		return
	if p.on_deck or f._launch:
		_at_most(1.0, "飛行甲板の上な")
	var s: Ship = main.ship
	if not f._asleep and s.linear_velocity.length() > 1.0 and s.global_position.distance_to(p.global_position) < 4000.0:
		_at_most(1.0, "自分の船が近くを走っている")
	if f.pilot:
		if not f.pilot.phase in [PlanePilot.Phase.CLIMB, PlanePilot.Phase.CRUISE, PlanePilot.Phase.DESCENT, PlanePilot.Phase.HOLD]:
			_at_most(FULL, "離着陸の途中な")
	elif absf(PlaneCruise.bank_of(p)) > 0.2 or absf(p.linear_velocity.y) > 0.06 * v or p.stick.length() > 0.1 \
			or p.ias < p.spec.stall_clean * 1.2:
		_at_most(FULL, "手で操縦していて、まっすぐ水平に飛んでいない")
	if p.lift and (p.lift.on() or p.lift.cmd):
		_at_most(FULL, "上向きの推力で浮いている")
	if p.agl < 250.0:
		_at_most(FULL, "地面や海面が近い")
	_at_most(maxf((1500.0 if p.agl < 1500.0 else FASTEST) / v, FULL), "速すぎて景色の読み込みが間に合わない")
	if f.pilot and f.pilot.dist < PlanePilot.NEAR and not f.pilot.runways.is_empty():
		_at_most(maxf(f.pilot.dist / (v * 4.0), FULL), "空港が近い")
