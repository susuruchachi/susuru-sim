class_name SpaceVoyage
extends Node
## 宇宙の定期航路: 乗客を乗せて天体へ向かい、定時性 40・乗り心地 40・もてなし 20 で採点する。
## 点の付け方・出来事・運賃は前の宇宙船シム (32-voyage.js) と同じ。成績は SpacePorts の voyage に、引き継いだものと一緒に残す。

signal message(text: String)
signal changed

const DESTS := ["moon", "mercury", "venus", "mars", "ceres", "jupiter", "saturn", "titan", "uranus", "neptune", "pluto"]
const HOLD_SPEED := 30000.0      # 足止めのあいだの速さの上限 [m/s]
const TURN_OK := 0.12            # これより速く回ると、乗り心地が下がる [rad/s]
const CHOICE_TIME := 14.0        # 出来事を選ぶ時間 [s]

const EVENTS := [
	{"id": "meteor", "title": "流星群", "text": "進路の先に、流星群が広がっています。", "options": [
		{"label": "速度を落として通り抜ける", "note": "15秒の足止め・安全", "hold": 15, "safe": true, "done": "速度を落として、流星群を無事に通り抜けました。"},
		{"label": "このまま突っ切る", "note": "足止めなし。4割で船体に当たる", "done": "流星群を無傷で突っ切りました。", "risk": {"p": 0.4, "text": "流星が船体に当たりました。船内が大きく揺れました。", "comfort": -18, "hold": 6}},
	]},
	{"id": "engine", "title": "機関の不調", "text": "機関室から報告: 機関の出力が安定しません。", "options": [
		{"label": "止めて点検する", "note": "20秒の足止め・確実に直る", "hold": 20, "safe": true, "done": "点検が終わり、機関は元どおりになりました。"},
		{"label": "だましだまし進む", "note": "足止めなし。3割で止まってしまう", "done": "機関はなんとか持ちこたえました。", "risk": {"p": 0.3, "text": "機関が止まりました。船内が揺れ、復旧に時間がかかりました。", "comfort": -10, "hold": 28}},
	]},
	{"id": "distress", "title": "救難信号", "text": "近くの小型船から、救難信号を受け取りました。", "options": [
		{"label": "救助に向かう", "note": "25秒の足止め・もてなし +8", "hold": 25, "service": 8, "done": "乗員を救助しました。乗客から拍手が起きました。"},
		{"label": "近くの船に任せて先を急ぐ", "note": "足止めなし・もてなし −6", "service": -6, "safe": true, "done": "救助をほかの船に任せました。乗客は少し不安そうです。"},
	]},
	{"id": "medical", "title": "急病人", "text": "船医から報告: 乗客に急病人が出ました。早く港へ着きたいところです。", "options": [
		{"label": "全速で急ぐ", "note": "ダイヤが 15% 早まる。間に合えば もてなし +8、揺らすと響く", "rush": 0.85, "service": 8, "done": "全速で港を目指します。揺れに気をつけてください。"},
		{"label": "船内で手当てを続ける", "note": "ダイヤはそのまま・乗り心地 −5", "comfort": -5, "safe": true, "done": "船医が手当てを続けます。"},
	]},
	{"id": "flare", "title": "恒星フレア", "text": "恒星の表面で大きなフレアが起きました。強い放射が来ます。", "options": [
		{"label": "遮蔽して、通り過ぎるのを待つ", "note": "12秒の足止め・安全", "hold": 12, "safe": true, "done": "放射をやり過ごしました。"},
		{"label": "かまわず進む", "note": "足止めなし・乗り心地 −12（計器が乱れ、船内が不安に）", "comfort": -12, "done": "放射の中を進みました。船内の灯りがちらつき、乗客が不安がっています。"},
	]},
	{"id": "view", "title": "乗客の願い", "text": "乗客から: 「この先の眺めを、ゆっくり見たい」。", "options": [
		{"label": "速度を落として眺めを見せる", "note": "10秒の足止め・もてなし +6", "hold": 10, "service": 6, "done": "乗客は窓の外の眺めを楽しんでいます。"},
		{"label": "ダイヤを優先する", "note": "足止めなし", "safe": true, "done": "ダイヤどおりに進みます。"},
	]},
]

var r: GravityShip
var trip := {}      # 航海中: dest, from, key, sched, t, comfort, service, hold, rush, events, card, left, log, pax, dist
var result := {}    # いちばん近い到着の成績


func setup(ship: Rocket) -> void:
	r = ship as GravityShip


func passengers() -> int:
	return roundi(clampf(r.active_length() * r.active_length() * 0.02, 12.0, 6000.0))


## 今いる所: "home" (地球) か天体の番号
static func here() -> String:
	Solar.setup()
	return "home" if Solar.main == null or Solar.main.id == "earth" else Solar.main.id


static func body_of(key: String) -> Solar.Body:
	return Solar.body("earth" if key == "home" else key)


static func label(key: String) -> String:
	return SpacePorts.PLACES[key] if SpacePorts.PLACES.has(key) else Solar.body(key).name


static func destinations() -> Array:
	return (["home"] + DESTS).filter(func(k): return k != here())


## 目的地の表面までの距離 [m]
func distance(key: String) -> float:
	var b := body_of(key)
	Solar.refresh(b)
	if r.high:
		return Solar.dist(b, Solar.ship(r.orbit)) - b.r
	Solar.refresh(Solar.main)
	return Solar.dist(b, PackedFloat64Array([Solar.main.x, Solar.main.y, Solar.main.z])) - b.r


## ふつうに着ける時間の見積もり [s]: 自動の旅 (GravityPilot) と同じ決まりで、高さと残りの距離だけを進める
func estimate(key: String) -> float:
	var b := body_of(key)
	var left := distance(key)
	var h := maxf(r.height_now, 0.0)
	var low := GravityShip.inner_floor(Solar.main)
	var goal := maxf(b.orbit_h(), GravityShip.inner_floor(b) * 1.3)
	var t := 0.0
	var v := 0.0
	var acc := float(r.gd.accel)
	while h < low * 1.3 and t < 3600.0:      # 昇る
		var air := sqrt(2.0 * GravityShip.Q_MAX / maxf(Airplane.density(h), 1.0e-12))
		v = minf(v + acc * 0.5, minf(minf(maxf(200.0, (h + 3000.0) * 0.1), minf(float(r.gd.vmax), 6000.0)), air))
		h += v * 0.5
		t += 0.5
	t += 8.0                                  # 機首を向ける
	var top := float(r.gd.ikn) * GravityShip.IKN
	var ratio := 1.0
	var gone := h - low
	left -= maxf(h - r.height_now, 0.0)
	v = 1000.0
	while left > goal and t < 7200.0:
		var lim := minf(gone * 0.75, maxf(left - GravityShip.inner_floor(b), 1000.0) * 0.5)
		var want := minf(top * float(r.gd.compress), lim)
		v = clampf(minf(want, top), v - GravityShip.IS_DOWN * GravityShip.IKN * 0.1, v + GravityShip.IS_UP * GravityShip.IKN * 0.1)
		ratio = pow(10.0, move_toward(log(ratio) / log(10.0), log(clampf(want / maxf(v, 1.0), 1.0, float(r.gd.compress))) / log(10.0), 0.15))
		var go := minf(v * ratio, lim) * 0.1
		gone += go
		left -= go
		t += 0.1
	return t + minf(minf(v, float(r.gd.vmax)), sqrt(0.4 * acc * goal)) / maxf(acc, 0.1) + 5.0      # 内空を出て止まる


## ダイヤ [s] (見積もりに余裕を足す)
static func schedule(est: float) -> float:
	return ceilf((est * 1.15 + 15.0) / 5.0) * 5.0


static func clock(s: float) -> String:
	var n := maxi(roundi(s), 0)
	return "%d:%02d" % [n / 60, n % 60] if n < 3600 else "%d:%02d:%02d" % [n / 3600, n / 60 % 60, n % 60]


## 航海を始める (自動の旅そのものは Flight.travel_to が始める)
func start(key: String) -> void:
	var est := estimate(key)
	var n := 1 if est < 50.0 else 2 if est < 110.0 else 3
	var pool := EVENTS.duplicate()
	pool.shuffle()
	var ev := []
	for i in n:
		ev.append({"ev": pool[i], "at": est * (0.15 + 0.5 * (i + randf() * 0.8) / n)})
	result = {}
	trip = {"dest": key, "from": here(), "key": "%s>%s" % [here(), key], "sched": schedule(est), "t": 0.0, "comfort": 100.0, "service": 10.0, "hold": 0.0,
		"rush": false, "gift": 0.0, "events": ev, "card": {}, "left": 0.0, "log": [], "pax": passengers(), "dist": distance(key)}
	message.emit("出港: %s → %s（乗客 %s 名・ダイヤ %s）" % [label(trip.from), label(key), SpacePorts._comma(trip.pax), clock(trip.sched)])
	changed.emit()


func abort(why := "航海を中止しました") -> void:
	if trip.is_empty():
		return
	trip = {}
	r.speed_cap = INF
	message.emit(why)
	changed.emit()


func _physics_process(dt: float) -> void:
	if not trip.is_empty() and is_instance_valid(r):
		step(dt)


func step(dt: float) -> void:
	if r.wrecked:
		abort("艦が壊れたので、航海を中止しました")
		return
	var pl := r.autopilot as GravityPilot
	var b := body_of(trip.dest)
	if pl and pl.trip and pl.trip != b:
		abort("目的地を変えたので、航海を中止しました")
		return
	trip.t += dt * r.warp
	# 足止め: 内空航行の速さを抑える。昇る・着く途中なら、その時間をそのまま遅れに足す
	if trip.hold > 0.0 and not r.inner:
		trip.t += trip.hold
		trip.hold = 0.0
	trip.hold = maxf(trip.hold - dt, 0.0)
	r.speed_cap = HOLD_SPEED if trip.hold > 0.0 else INF
	# 乗り心地: 手で操縦しているときの、急な回頭 (重力場機関は、加速を打ち消すので感じない)
	var w := r.angular_velocity.length()
	if pl == null and w > TURN_OK:
		trip.comfort = maxf(trip.comfort - (w - TURN_OK) * dt * 7.0 * (1.6 if trip.rush else 1.0), 0.0)
	if not trip.card.is_empty():
		trip.left -= dt
		if trip.left <= 0.0:
			for i in trip.card.options.size():
				if trip.card.options[i].get("safe", false):
					choose(i, true)
					break
	elif not trip.events.is_empty() and trip.t >= trip.events[0].at and trip.hold <= 0.0:
		trip.card = trip.events.pop_front().ev
		trip.left = CHOICE_TIME
		changed.emit()
	# 着いた: 目的地のそばで内空を出て、止まるか軌道に乗ったとき
	if Solar.main == b and not r.inner and pl == null and r.high and r.height_now < maxf(b.orbit_h(), GravityShip.inner_floor(b) * 1.3) * 1.2 + 1000.0 \
			and (r.rel_velocity().length() < 100.0 or r.orbit.elements().peri > b.top()):
		_arrive()


func choose(i: int, late := false) -> void:
	if trip.is_empty() or trip.card.is_empty():
		return
	var o: Dictionary = trip.card.options[i]
	var text: String = o.get("done", "")
	var comfort := float(o.get("comfort", 0.0))
	var service := float(o.get("service", 0.0))
	var hold := float(o.get("hold", 0.0))
	if o.has("risk") and randf() < float(o.risk.p):
		text = o.risk.text
		comfort += float(o.risk.get("comfort", 0.0))
		hold += float(o.risk.get("hold", 0.0))
	var eff := PackedStringArray()
	if hold > 0.0:
		eff.append("足止め %d 秒" % roundi(hold))
	if comfort != 0.0:
		eff.append("乗り心地 %+d" % roundi(comfort))
	if o.has("rush"):
		trip.rush = true
		trip.sched = maxf(trip.t + 15.0, roundf(trip.t + (trip.sched - trip.t) * float(o.rush)))
		trip.gift = service
		service = 0.0
		eff.append("ダイヤ %s に前倒し" % clock(trip.sched))
	if service != 0.0:
		eff.append("もてなし %+d" % roundi(service))
	trip.comfort = clampf(trip.comfort + comfort, 0.0, 100.0)
	trip.service = clampf(trip.service + service, 0.0, 20.0)
	trip.hold += hold
	trip.log.append("%s: %s" % [trip.card.title, o.label])
	trip.card = {}
	message.emit(("（時間切れ）" if late else "") + text + ("（%s）" % "・".join(eff) if not eff.is_empty() else ""))
	changed.emit()


func _arrive() -> void:
	var late: float = trip.t - trip.sched
	var punctual := 40.0 if late <= 0.0 else maxf(0.0, 40.0 * (1.0 - late / (trip.sched * 0.6)))
	if trip.rush and late <= 0.0:
		trip.service = clampf(trip.service + trip.gift, 0.0, 20.0)
	var comfort: float = trip.comfort * 0.4
	var score := roundi(punctual + comfort + trip.service)
	var rank := "S" if score >= 90 else "A" if score >= 78 else "B" if score >= 62 else "C" if score >= 45 else "D"
	var fare := roundi(trip.pax * (40.0 + 60.0 * log(1.0 + trip.dist / Solar.AU * 20.0) / log(10.0)) * (0.4 + 0.6 * score / 100.0))
	var v: Dictionary = SpacePorts.data().voyage
	var best: Dictionary = v.get_or_add("best", {})
	var prev: Dictionary = best.get(trip.key, {})
	var top := prev.is_empty() or score > int(prev.score)
	if top:
		best[trip.key] = {"score": score, "rank": rank, "time": roundi(trip.t)}
	v["income"] = float(v.get("income", 0.0)) + fare
	v["count"] = int(v.get("count", 0)) + 1
	SpacePorts.save()
	result = trip
	result.merge({"punctual": punctual, "comfort40": comfort, "score": score, "rank": rank, "fare": fare, "late": late, "best": top, "prev": prev})
	trip = {}
	r.speed_cap = INF
	message.emit("%sに到着しました。成績 %s（%d 点）" % [label(result.dest), rank, score])
	changed.emit()
