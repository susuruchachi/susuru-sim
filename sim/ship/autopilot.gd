class_name Autopilot
extends Node
## 自動操船。舵輪とテレグラフを自動で動かす (画面の舵輪・テレグラフがそのまま動く)。
##   HEADING: 決めた針路を保つ (オートパイロット)。舵角 = 針路のずれ × K − 回頭の速さ × D (PD 制御)
##   NAV: 海図で選んだ目的地へ向かう。実在の航路 (LaneRouter) に沿った道順で走り、先の海を扇形に調べて
##        陸・浅瀬をよけ、近づくと減速して止まる。目的地が岸壁のそばなら岸壁と平行に止まり、
##        タグボート (ShipTugs、60 m 以上の船) が押して着岸させる。係留中に出発するとタグが引き離してから走り出す
##   FOLLOW: 海図で選んだ船を追いかける・横に並んで走る (Formation)。機関の回転を細かく合わせて間隔を保つ
## どのときも、他船とぶつかりそうなら規則どおりに減速・停止・変針してよける (CollisionAvoider)
## 舵輪を手で回す (A/D キー・ドラッグ) と自動操船は切れる。

enum Mode { OFF, HEADING, NAV, FOLLOW }

signal changed
signal note(text: String)

var get_ship: Callable
var telegraph: Telegraph
var wheel: HelmWheel
## Terrain (height_at) か null
var terrain: Object
## 実在の航路 (Seamarks.all_marks) か null
var seamarks: Seamarks
## ほかの船 (Traffic) か null
var traffic: Traffic
## パナマ運河 (閘門を通る間は、こちらが船を引く)
var canal: PanamaCanal
## 日付 (北極海の海氷を見るのに使う)
var sky: SkyTime
## 大洋を渡る旅の大まかな道 (GlobalRoute、緯度経度)。先から順に区間の終わりにして細かい道を引く
var _via: Array[Vector2] = []
var _leg_k := -1
## 一度に細かく引く区間の長さ [m] と、区間の終わりにこれだけ近づいたら次の区間を引く [m]
const LEG := 2500000.0
const LEG_NEXT := 30000.0

var mode := Mode.OFF
## 保つ針路 [度、真方位]
var heading := 0.0
## 目的地 (世界の点)
var target := Vector3.ZERO
## 目的地へ向かうときの速さ (テレグラフの段 1〜3)
var cruise := 3
var status := ""

var _scan_t := 0.0
## 追いかける船と、その後ろ・右・左
var lead: TrafficShip
var spot := Formation.Spot.ASTERN
var _fo_t := 0.0
var _fo_course := 0.0
var _fo_speed := 0.0
var _fo_thr := 0.0
var _fo_trim := 0.0            # 波・風などで足りない分の加速度 [m/s²]
var _fo_behind := 0.0          # 全速でも離されている時間 [s]
var _fo_off := 0.0
var _bell_t := 0.0
var _avoid := 0.0       # 陸をよけるために針路をずらしている角度 [度]
var _slow := false
var _arrived := false
var _last_o := 99

enum Phase { SAIL, UNBERTH, BERTH }
var phase := Phase.SAIL
var router := LaneRouter.new()
var _land_t := 0.0
var _stuck := false
## 引っかかって進めないまま (前進の指令なのに止まっている、または前が塞がって止まっている) の時間 [s]
var _jam_t := 0.0
const JAM_S := 10.0
const JAM_KN := 0.5            # これより遅いと「行き足がほとんど無い」
## 切り返しの後進を続ける残り時間 [s]
var _back_t := 0.0
## 陸をよける道を探している途中 (無ければ null)、探し始めたときの次の点、見つからなかったときに次に探すまでの時間 [s]
var _detour: LaneRouter.Detour
var _detour_to := Vector2.ZERO
var _detour_wait := 0.0
var _detour_fails := 0
var _detour_frame := -1
## 道を探すのに 1 フレームで使ってよい時間 [マイクロ秒]
const DETOUR_USEC := 4000
## これから通る点 (世界の x,z)。最後は止まる点
var route: PackedVector2Array = []
var _wp := 0
var _routes_n := -1
var _replan_t := 0.0
## 何回目の道順探しか (探している間に次の探しが始まったら、古い結果は捨てる)
var _plan_id := 0
var _planning := false
var _pr: LaneRouter          # 探している途中の router
var _plan_t := 0.0           # 探し始めてからの時間 [s]
const PLAN_GIVE_UP := 90.0
## 目的地が岸壁のそば: 岸壁の向き (止まる点から岸壁への向き) と、止まるときの船首の向き
var _quay_n := Vector2.ZERO
var _berth_dir := Vector2.ZERO
var tugs: ShipTugs
var avoider := CollisionAvoider.new()
var _avoid_t := 0.0
## 他船をよけて道から離れたので、しばらくは通り過ぎた点へ戻らない [s]
var _off_track := 0.0
## 針路保持で他船をよける前のテレグラフの段と、よけるために入れた段 (99 = 入れていない)
var _base_order := 0
var _set_order := 99
var _on_lanes := false
var _replans := 0
var _spin := 0.0       # いまの点へ向かい始めてから回頭した角度 [rad]
var _r_meas := 0.0     # 実測の旋回半径 [m]
var _r_set := 1.0      # それを測ったときの旋回の設定 (Ship.turn_ratio)
## 途中で切れた自動航行の目的地 (再開できる)。着いたら消す。無ければ INF
var resume_target := Vector3.INF


func _ready() -> void:
	wheel.manual.connect(func():
		if mode != Mode.OFF:
			set_mode(Mode.OFF)
			status = "舵輪を回したので自動操船を切りました" + ("。「自動航行を再開」で目的地へ向かい直せます" if resume_target.is_finite() else ""))


func ship() -> Ship:
	return get_ship.call() if get_ship.is_valid() else null


func set_mode(m: Mode, msg := "") -> void:
	if mode == Mode.FOLLOW and m != Mode.FOLLOW:
		lead = null
		if traffic:
			traffic.chase(null)
		if ship():
			ship().throttle_cmd = Telegraph.THROTTLE[telegraph.answer]
	mode = m
	_detour = null
	avoider.reset()
	_avoid_t = 0.0
	_off_track = 0.0
	_set_order = 99
	if m != Mode.NAV:
		if seamarks:
			seamarks.trip = null
		route = PackedVector2Array()
		_plan_id += 1
		_planning = false
		if tugs and tugs.job != ShipTugs.Job.NONE:
			tugs.cancel()
		phase = Phase.SAIL
	_avoid = 0.0
	_arrived = false
	var s := ship()
	if (m == Mode.NAV or m == Mode.FOLLOW) and s:
		s.screws.follow_all()
	if m == Mode.HEADING and s:
		heading = roundf(s.info().heading_deg)
	if m == Mode.OFF:
		status = msg if msg != "" else "手動"
	changed.emit()


## 船 t を追いかける (後ろ・右・左)
func follow(t: TrafficShip, where: Formation.Spot) -> void:
	var s := ship()
	if s == null or traffic == null:
		return
	if s.mooring.moored:
		s.mooring.release()
	set_mode(Mode.FOLLOW)
	lead = t
	spot = where
	_last_o = 99
	_scan_t = 0.0
	traffic.chase(t)
	_fo_t = 0.0
	_fo_thr = s.throttle_cmd
	_fo_trim = 0.0
	_fo_behind = 0.0
	_bell_t = 0.0
	_stuck = false
	_slow = false
	status = follow_text()
	changed.emit()


func follow_text() -> String:
	if lead == null or not is_instance_valid(lead):
		return ""
	return lead.type_name + ["を追いかけています", "の右に並んで走ります", "の左に並んで走ります"][spot]


## 追いかける: 針路を返し、機関の回転 (throttle_cmd) を相手の速さに細かく合わせる
func _follow(s: Ship, hdg: float, delta: float) -> float:
	if lead == null or not is_instance_valid(lead) or not lead in traffic.ships:
		note.emit("追いかけていた船がいなくなりました。針路を保ちます")
		set_mode(Mode.HEADING)
		return heading
	if _last_o != 99 and telegraph.order != _last_o:
		set_mode(Mode.OFF, "テレグラフを動かしたので、追いかけるのをやめました")
		return hdg
	var p := s.global_position
	var flat := Vector3(p.x, 0.0, p.z)
	_fo_t -= delta
	_bell_t -= delta
	if _fo_t <= 0.0:
		var dt := 0.25 - _fo_t
		_fo_t = 0.25
		var me := NavRules.of_ship(s)
		var him := NavRules.of_traffic(lead)
		var u := me.vel.dot(Vector2(sin(me.psi), -cos(me.psi)))
		var astern := _accel_at(s, u, -0.3 if s.screws.can_astern() else 0.0)
		var g := Formation.steer(me, him, traffic.chased_trail, spot, 0.0, traffic.spacing, 1000.0, maxf(-astern * 0.7, 0.01))
		_fo_course = fposmod(rad_to_deg(g.course + (0.0 if g.hold else clampf(lead.r * 0.8 * me.length / maxf(u, 1.0), -0.5, 0.5))), 360.0)
		_fo_speed = g.speed
		_fo_off = g.off
		var top := 1.0
		if avoider.active:
			top = Telegraph.THROTTLE[clampi(avoider.cap, -3, 3)]
		if _slow:
			top = minf(top, Telegraph.THROTTLE[1])
		if _stuck:
			top = minf(top, 0.0 if u < 0.5 else -0.3)
		# 速さのずれを 8 秒で詰める加速度になる機関の出力
		var err := _fo_speed - u
		if absf(err) < 1.0 and top == 1.0:
			_fo_trim = clampf(_fo_trim + err * dt * 0.004, -0.05, 0.05)
		_fo_thr = minf(_throttle_for(s, u, err / 8.0 + _fo_trim), top)
		if g.hold and absf(u) < 0.3:
			_fo_thr = 0.0
			_fo_trim = 0.0
		_fo_behind = _fo_behind + dt if _fo_thr > 0.99 and him.vel.length() > u + 0.2 and err > 0.0 else 0.0
		# テレグラフの針は近い段へ (ベルが鳴り続けないよう、大きく変わったときだけ)
		if _last_o == 99 or (_bell_t <= 0.0 and absf(_fo_thr - Telegraph.THROTTLE[_last_o]) > 0.25):
			_bell_t = 10.0
			_last_o = _near_order(_fo_thr)
			telegraph.set_order(_last_o)
	s.throttle_cmd = _fo_thr
	_avoid_ships(s, _fo_course, PackedVector2Array(), 3, delta)
	var brg := avoider.course(_fo_course)
	_scan_t -= delta / maxf(TimeWarp.now / 30.0, 1.0)
	if _scan_t <= 0.0:
		_scan_t = 1.0
		var L := maxf(s.hull_length, 10.0)
		if _fo_speed < 0.1:
			_avoid = 0.0
			_slow = false
			_stuck = false
		else:
			_scan(s, flat, brg, minf(maxf(6.0 * L, 150.0), maxf(Vector2(p.x, p.z).distance_to(lead.pos), 2.0 * L)), hdg, _turn_r(s, L))
	status = "%s  持ち場まで %s  相手 %.1f ノット" % [follow_text(), _fmt(_fo_off), lead.velocity().length() * 1.943844]
	if _fo_behind > 60.0:
		status += "\n全速でも相手のほうが速く、離されています"
	if absf(_avoid) > 0.5 or _stuck:
		status += "\n陸・浅瀬をよけています" if not _stuck else "\n前方に陸・浅瀬があるので止まっています"
	if avoider.note != "":
		status += "\n" + avoider.note
	return fposmod(brg + _avoid, 360.0)


static func _near_order(thr: float) -> int:
	var best := 0
	for o in range(-3, 4):
		if absf(Telegraph.THROTTLE[o] - thr) < absf(Telegraph.THROTTLE[best] - thr):
			best = o
	return best


## 速さ u [m/s] で機関の出力が thr のときの加速度 (Ship と同じ式。静かな水で)
func _accel_at(s: Ship, u: float, thr: float) -> float:
	var m := s.maneuver
	var keep := [m.last_thrust, m.last_X_P, m.last_crossflow_weight]
	var a: float = (m.hull_forces(u, 0.0, 0.0).x + m.propeller_force(u, 0.0, 0.0, thr * s.max_rps)) / (s.mass + m.m_x())
	m.last_thrust = keep[0]
	m.last_X_P = keep[1]
	m.last_crossflow_weight = keep[2]
	return a


## 加速度 a になる機関の出力 (二分して探す)
func _throttle_for(s: Ship, u: float, a: float) -> float:
	var lo := -0.5 if s.screws.can_astern() else 0.0
	var hi := 1.0
	for i in 8:
		var mid := 0.5 * (lo + hi)
		if _accel_at(s, u, mid) < a:
			lo = mid
		else:
			hi = mid
	return hi if hi > 0.995 else 0.5 * (lo + hi)


## 途中で切れた (手動にした・アプリを閉じた) 自動航行を再開できるか
func can_resume() -> bool:
	return resume_target.is_finite() and mode != Mode.NAV


## 自動航行を再開する。手で操船したあとは道順が合わなくなっているので、今の位置から引き直す
func resume() -> void:
	if resume_target.is_finite():
		go_to(resume_target)


## 針路を d 度変える (針路保持のとき)
func nudge(d: float) -> void:
	if mode != Mode.HEADING:
		set_mode(Mode.HEADING)
	heading = fposmod(heading + d, 360.0)
	changed.emit()


## 岸壁に着ける側: 0 = おまかせ (来る向きに近い方)、1 = 右舷付け、-1 = 左舷付け
var berth_side := 0
## 陸 (埠頭の上) を選んだら、この距離 [m] までの一番近い水を行き先にする (その岸壁に着ける)
const QUAY_PICK := 400.0
## 航路・標識が届いたときに道順を決め直す回数の上限 (1 回の行き先あたり)
const REPLANS := 14


## 遠い旅は大洋の道を選ぶ (運河・喜望峰回り・北極海など)。選んだ理由を知らせる
func _choose_ocean(sh: Ship) -> void:
	_via = []
	_leg_k = -1
	var a := Geo.to_latlon(sh.global_position)
	var b := Geo.to_latlon(target)
	if GlobalRoute.dist(a, b) < GlobalRoute.FAR:
		return
	var draft := sh.hull_depth + sh.design_waterline
	var r := GlobalRoute.choose(a, b, sh.hull_length, sh.hull_beam, draft, float(sky.day_of_year) if sky else 120.0)
	if not r.ok:
		return
	_via = r.pts.slice(1, r.pts.size() - 1)
	note.emit(r.reason)


## 今の区間の終わり (世界の x,z): 大洋の道の点のうち、船から LEG までで一番先の点
func _leg_to(from: Vector2) -> Vector2:
	var here := Geo.to_latlon(Vector3(from.x, 0.0, from.y))
	var cum := 0.0
	var prev := here
	_leg_k = 0
	for k in _via.size():
		cum += GlobalRoute.dist(prev, _via[k])
		prev = _via[k]
		var w := Geo.to_world(_via[k].x, _via[k].y)
		# 平面の切れ目 (原点の経度 ±180°) の向こうの点は平面の上で遠くに出るので使わない
		if cum > LEG or Vector2(w.x, w.z).distance_to(from) > cum * 1.3 + 50000.0:
			break
		_leg_k = k
	var e := Geo.to_world(_via[_leg_k].x, _via[_leg_k].y)
	return Vector2(e.x, e.z)


## 航路の線と標識の数 (増えたら道順を決め直す)
func _marks_n() -> int:
	if seamarks == null:
		return 0
	var am := seamarks.all_marks()
	return am[0].size() * 100000 + am[1].size()


func go_to(p: Vector3) -> void:
	target = _water_near(Vector3(p.x, 0.0, p.z))
	resume_target = target
	set_mode(Mode.NAV)
	_last_o = 99
	_jam_t = 0.0
	_back_t = 0.0
	var sh := ship()
	if sh == null:
		return
	_find_berth(sh)
	_choose_ocean(sh)
	_replans = 0
	router.water = null
	# 目的地を変えたら前の道はすぐ捨てる (新しい道が見つかるまで今の針路のまま)
	route = PackedVector2Array()
	_plan(sh)
	_load_water(sh)
	phase = Phase.SAIL
	# 係留中なら索を放して岸壁から離れる (大きな船はタグボートで引き離す)
	if sh.mooring.moored:
		var side := sh.mooring.side
		sh.mooring.release()
		if ShipTugs.wanted(sh):
			phase = Phase.UNBERTH
			_ensure_tugs(sh)
			tugs.unberth(side)
			telegraph.set_order(Telegraph.STANDBY)


## これより遠い旅は、出港の所 (FAR_FIX) だけ陸よけして先に出し、目的地から FAR_FIX に入ったら水域の地図を取って引き直す [m]
const FAR_TRIP := 150000.0
const FAR_FIX := 40000.0
var _far_trip := false
## 遠い旅で、目的地からこの距離に入ったら引き直す [m]。40 km では、港が川を 100 km 上った所にあると (ハンブルク)
## 河口の干潟のあたりがまだ世界の航路網の大まかな線のままだった
const FAR_DEST := 145000.0


## 何回目の go_to か (地図を待つ間に目的地が変わったかを見る。座標は原点が移ると変わるので比べない)
var _trip := 0


## 出発点と目的地の周りの水域の地図を取り、届いたら川・水路をたどる道に引き直す
func _load_water(sh: Ship, scale := 1.0) -> void:
	if terrain == null or not ("fetcher" in terrain):
		return
	var from := Vector2(sh.global_position.x, sh.global_position.z)
	var to := Vector2(target.x, target.z)
	_trip += 1
	var trip := _trip
	var wm := WaterMap.new()
	wm.pad_scale = scale
	wm.ready.connect(func():
		if mode == Mode.NAV and trip == _trip and phase == Phase.SAIL and ship():
			router.water = wm
			_plan(ship()))
	wm.prepare(terrain.fetcher, terrain._of_template, from, to)


func _ensure_tugs(sh: Ship) -> void:
	if tugs == null:
		tugs = ShipTugs.new()
		tugs.name = "Tugs"
		add_child(tugs)
		tugs.finished.connect(_tugs_done)
	tugs.ship = sh
	tugs.terrain = terrain


func _tugs_done(ok: bool) -> void:
	status = tugs.status
	if phase == Phase.UNBERTH:
		phase = Phase.SAIL
		_last_o = 99
	elif phase == Phase.BERTH:
		phase = Phase.SAIL
		telegraph.set_order(Telegraph.FWE if ok else 0)
		set_mode(Mode.OFF, tugs.status)


## 目的地のまわり 200 m に岸 (陸) があれば、岸壁に着ける。止まる点は岸壁から船幅の 2.5 倍沖
## p が陸なら、QUAY_PICK までの一番近い水の点 (岸から 5 m 水の側)。無ければ p のまま
func _water_near(p: Vector3) -> Vector3:
	if terrain == null:
		return p
	var h: float = terrain.height_at(p)
	if is_nan(h) or h <= 0.0:
		return p
	var d := 10.0
	while d <= QUAY_PICK:
		var best := Vector3.INF
		for k in 48:
			var a := TAU * k / 48.0
			var q := p + Vector3(sin(a), 0.0, -cos(a)) * d
			var hq: float = terrain.height_at(q)
			if not is_nan(hq) and hq <= 0.0:
				best = q + (q - p).normalized() * 5.0
				break
		if best.is_finite():
			return best
		d += 10.0
	return p


func _find_berth(sh: Ship) -> void:
	_quay_n = Vector2.ZERO
	if terrain == null:
		return
	var t := Vector2(target.x, target.z)
	var best := INF
	var hits := []
	for k in 36:
		var a := TAU * k / 36.0
		var dir := Vector2(sin(a), -cos(a))
		var d := 2.0
		while d < 200.0:
			var h: float = terrain.height_at(Vector3(t.x + dir.x * d, 0.0, t.y + dir.y * d))
			if not is_nan(h) and h > 0.0:
				hits.append([d, dir])
				best = minf(best, d)
				break
			d += 2.0 if d < 60.0 else 5.0
	# 一番近い岸の向き (同じくらい近い向きを平均して、岸の線に直角な向きにする)
	for hd in hits:
		if hd[0] <= best + 6.0:
			_quay_n += hd[1]
	_quay_n = _quay_n.normalized()
	if _quay_n == Vector2.ZERO:
		return
	var B := sh.hull_beam
	var off := B * 0.5 + (maxf(2.0 * B, 20.0) if ShipTugs.wanted(sh) else maxf(B, 6.0))
	var q := t + _quay_n * best
	var stop := q - _quay_n * off
	target = Vector3(stop.x, 0.0, stop.y)
	# 岸壁に沿う向きのうち、来る向きに近い方。右舷付け・左舷付けを選んでいれば、その舷が岸壁を向く向き
	# (右舷の向き = 船首の向き (x, z) を右へ 90°: (-z, x))
	var tan := Vector2(-_quay_n.y, _quay_n.x)
	var from := Vector2(sh.global_position.x, sh.global_position.z)
	if berth_side != 0:
		tan = Vector2(_quay_n.y, -_quay_n.x) * float(berth_side)
	elif tan.dot(stop - from) < 0.0:
		tan = -tan
	_berth_dir = tan


func _plan(sh: Ship) -> void:
	var from := Vector2(sh.global_position.x, sh.global_position.z)
	var to := _leg_to(from) if not _via.is_empty() else Vector2(target.x, target.z)
	# 探すのは毎回新しい LaneRouter で (探し物は何フレームにも分かれるので、前の探しが残っていても混ざらない)。
	# 見つかるまでは今の router (前の道の陸よけ・見通し) を使い続ける
	var pr := LaneRouter.new()
	pr.water = router.water
	pr.terrain = terrain
	pr.draft = sh.hull_depth + sh.design_waterline
	var cp := []
	pr.canal = PanamaCanal.crosses(from, to) or PanamaCanal.near
	pr.suez = SuezCanal.near(from, to)
	if pr.canal:
		PanamaCanal.sync()
		cp = PanamaCanal.paths_for(sh.hull_length, sh.hull_beam, pr.draft)
		if cp.is_empty():
			note.emit("この船は大きすぎてパナマ運河の閘門に入れません")
	var routes: Array = seamarks.all_marks()[1] if seamarks else []
	_routes_n = _marks_n()
	_bathy_n = _bathy_got()
	# ブイ・立標のルールどおりに通る門をつないだ道 (港の中の航路筋)
	var buoys: Array = BuoyChannels.routes(seamarks.all_marks()[0]) if seamarks else []
	# 陸よけ探しは 1 フレーム 4 ms ずつ (重い道順で画面が何秒も止まらないよう)。探している間は今の道のまま
	_plan_id += 1
	var id := _plan_id
	var epoch := Geo.epoch
	pr.slice_us = 4000
	# 遠洋の長い旅: 陸よけは出港の所だけ先に。目的地の港の中は近づいてから引き直す
	_far_trip = from.distance_to(to) > FAR_TRIP
	if _far_trip:
		pr.fix_within = FAR_FIX
	_pr = pr
	_plan_t = 0.0
	_planning = true
	# 川・運河の中心線 (川を下って別の川を上る道)
	var rivers: Array = pr.water.river_routes() if pr.water else []
	var got: PackedVector2Array = await pr.plan(routes + SeaRoutes.routes_for(from, to, cp) + buoys + rivers, from, to)
	if id != _plan_id:
		return
	_planning = false
	router = pr
	if mode != Mode.NAV or not is_instance_valid(sh):
		return
	if epoch != Geo.epoch:
		_plan(sh)   # 探している間に原点が移った: 座標がずれるので引き直す
		return
	route = got
	_on_lanes = route.size() > 1
	# 道がまだ陸を横切る (川を下って海を回る道が水域の地図の外に出た): 地図を 3 倍に広げて読み直す
	if pr.water != null and pr.water.pad_scale <= 1.0 and _crosses_land(pr, from, got):
		_load_water(sh, 3.0)
	# 岸壁に着けるときは、手前で岸壁と平行に入る点を足す
	if _quay_n != Vector2.ZERO and _via.is_empty():
		var pre := to - _berth_dir * maxf(3.0 * sh.hull_length, 150.0)
		var hp: float = terrain.height_at(Vector3(pre.x, 0.0, pre.y))
		if (is_nan(hp) or hp <= 0.0) and (route.size() == 1 or route[-2].distance_to(to) > pre.distance_to(to)):
			route.insert(route.size() - 1, pre)
	_wp = 0
	_spin = 0.0
	_replan_t = 30.0
	_detour = null
	_detour_wait = 0.0
	_detour_fails = 0


## 道の途中の航路標識を読む所: 船の先 FAR_FIX までと、目的地から FAR_DEST まで
func _ask_marks(here: Vector2) -> void:
	var out: Array[Vector2] = []
	var end := Vector2(target.x, target.z)
	var a := here
	for b in remaining_route():
		var n := clampi(ceili(a.distance_to(b) / 8000.0), 1, 200)
		for i in n:
			var q := a.lerp(b, float(i) / n)
			if q.distance_to(here) < FAR_FIX or q.distance_to(end) < FAR_DEST:
				var t := Geo.tile_at(Seamarks.Z, Vector3(q.x, 0.0, q.y)).floor()
				if not t in out:
					out.append(t)
		a = b
	seamarks.trip_tiles = out


var _bathy_n := 0            # 道順を決め始めたときに届いていた水深のタイルの数


func _bathy_got() -> int:
	return terrain.bathy.got_n if terrain != null and "bathy" in terrain and terrain.bathy != null else 0


## 道順を決めた後に水深のタイルが届いて、道が浅瀬・干潟を横切ると分かったか
## (水深は道を調べたときに取り始めるので、初めて行く所では、決めるときにはまだ無い)
func _bathy_late(here: Vector2) -> bool:
	var n := _bathy_got()
	if n == _bathy_n or terrain.bathy.fetcher.busy() > 0:
		return false
	_bathy_n = n
	var end := Vector2(target.x, target.z)
	var a := here
	for b in route.slice(_wp):
		if (not _far_trip or minf(a.distance_to(here), b.distance_to(here)) < FAR_FIX
				or minf(a.distance_to(end), b.distance_to(end)) < FAR_DEST) and not router.clear(a, b):
			return true
		a = b
	return false


## 道の区間のどれかが陸にかかるか
static func _crosses_land(r: LaneRouter, from: Vector2, path: PackedVector2Array) -> bool:
	var a := from
	for b in path:
		if not r._clear(a, b):
			return true
		a = b
	return false


static func bearing(from: Vector3, to: Vector3) -> float:
	# 北 = -Z、東 = +X
	return fposmod(rad_to_deg(atan2(to.x - from.x, -(to.z - from.z))), 360.0)


func _physics_process(delta: float) -> void:
	if not TimeWarp.ship_held:
		tick(delta)


## 道順を探している途中か
func searching() -> bool:
	return _planning


## 陸をよける道を探している、引っかかっている
func in_trouble() -> bool:
	return _detour != null or _stuck or _slow or _back_t > 0.0


## delta 秒進める (時間の早送り中は TimeWarp が何度も呼ぶ)
func tick(delta: float) -> void:
	var s := ship()
	if s == null:
		return
	s.sails.berthing = mode == Mode.NAV and phase != Phase.SAIL
	if mode == Mode.OFF:
		return
	var i := s.info()
	var hdg: float = i.heading_deg
	var want := heading
	if mode == Mode.NAV:
		want = _navigate(s, hdg, delta)
	elif mode == Mode.FOLLOW:
		want = _follow(s, hdg, delta)
		if mode == Mode.OFF:
			return
	else:
		want = _hold(s, delta)
	if s.sails.sail_only():
		var before := s.sails.tacking()
		want = s.sails.course_for(want, hdg, s.speed_knots() * 0.5144, delta)
		if s.sails.tacking() and not before:
			note.emit("風上なので、ジグザグに進みます（間切り）")
	_steer(s, want, hdg)


## 針路保持: 決めた針路。他船をよける間は針路をずらし、テレグラフを下げ、済んだら元の段へ戻す
func _hold(s: Ship, delta: float) -> float:
	var o := telegraph.order if absi(telegraph.order) < 4 else 0
	# よけている途中で人がテレグラフを動かしたら、それに従う
	var by_hand := _set_order != 99 and telegraph.order != _set_order
	if _set_order == 99 or by_hand:
		_base_order = o
	_avoid_ships(s, heading, PackedVector2Array(), _base_order, delta)
	if not avoider.active:
		if _set_order != 99:
			if not by_hand:
				telegraph.set_order(_base_order)
			_set_order = 99
	elif not by_hand:
		var c := avoider.limit(_base_order, s.speed_knots())
		if c != telegraph.order and (c != _base_order or _set_order != 99):
			telegraph.set_order(c)
			_set_order = c
	status = avoider.note
	return avoider.course(heading)


## 他船との衝突のおそれを調べる (1 秒に 1 回)
func _avoid_ships(s: Ship, hdg: float, path: PackedVector2Array, order: int, delta: float) -> void:
	_off_track = maxf(_off_track - delta, 0.0)
	if absf(avoider.turn) > 0.0:
		_off_track = 120.0
	_avoid_t -= delta / maxf(TimeWarp.now / 30.0, 1.0)      # 早送り中は、調べる回数が増えすぎないように
	if _avoid_t > 0.0:
		return
	_avoid_t = 1.0
	# 止まっている・後進している間は、相手に避けてもらう
	if traffic == null or traffic.vessels().is_empty() or (order <= 0 and s.speed_knots() < 1.0):
		avoider.reset()
		return
	var p := s.global_position
	var look := maxf(6.0 * s.hull_length, 600.0)
	var draft := s.hull_depth + s.design_waterline
	var msg := avoider.update(s, traffic.vessels(), hdg, path,
		route[_wp - 1] if not path.is_empty() and _wp > 0 else Vector2.INF, order,
		func(b: float) -> bool: return terrain == null or _clear(Vector3(p.x, 0.0, p.z), b, look, draft),
		NarrowWater.new(terrain, draft, router.water))
	if msg != "":
		note.emit(msg)


func _steer(s: Ship, want: float, hdg: float) -> void:
	var err := wrapf(want - hdg, -180.0, 180.0)
	var rate := -rad_to_deg(s.angular_velocity.y)      # 右回頭が正 [度/秒]
	var u := maxf(absf(s.speed_knots()) * 0.5144, 1.0)
	# 回頭の時定数はおよそ 船の長さ / 速さ。長い船ほど早めに当て舵を取る
	var td := clampf(0.8 * s.hull_length / u, 3.0, 40.0)
	var max_deg := minf(s.max_rudder_deg, 35.0)
	# 小さく回る設定の船は舵がよく効くので控えめに、大きく回る船は多めに切る
	var gain := 1.2 * clampf(s.turn_ratio(), 0.4, 2.0)
	var deg := clampf(gain * (err - td * rate), -max_deg, max_deg)
	# 後進中は舵の効きが逆
	if s.speed_knots() < -0.3:
		deg = -deg
	var lock := 180.0 if s.azipod else s.max_rudder_deg
	wheel.set_auto(deg / lock)


func _navigate(s: Ship, hdg: float, delta: float) -> float:
	if phase != Phase.SAIL:
		# タグボートが動かしている間は機関を止め、舵は中央
		status = tugs.status if tugs else ""
		if _last_o != 0 and phase == Phase.BERTH:
			_last_o = 0
			telegraph.set_order(0)
		return hdg
	var p := s.global_position
	var flat := Vector3(p.x, 0.0, p.z)
	var dist := flat.distance_to(target)
	if _far_trip and not _planning and dist < FAR_DEST:
		# 遠洋から目的地の近くへ来た: 港の中の細かい道を引き直す (水域の地図が届いたらもう一度)
		_far_trip = false
		router.water = null
		_plan(s)
		_load_water(s)
	# 大洋の道の区間の終わりに近づいた: 次の区間を引く
	if not _via.is_empty() and not _planning and not route.is_empty() and Vector2(flat.x, flat.z).distance_to(route[-1]) < LEG_NEXT:
		_via = _via.slice(_leg_k + 1)
		_plan(s)
	var L := maxf(s.hull_length, 10.0)
	var kn := s.speed_knots()
	# 行き先のまわりの航路標識も読む (海図を閉じると、行き先の港のブイが読まれず、ブイを無視した道になっていた)
	if seamarks:
		seamarks.trip = target
	# 航路・ブイが後から読み込まれたら、道順を決め直す (Overpass は 1 タイルずつなので、行き先の港のブイは出港の後に届く)
	_replan_t -= delta / TimeWarp.now      # 航路の読み込みを待つ実際の時間
	if _replan_t <= 0.0:
		_replan_t = 20.0
		# 決め直しは重いので、航路か標識が増えたときだけ、多くて REPLANS 回
		if seamarks:
			_ask_marks(Vector2(flat.x, flat.z))
		if not _planning and seamarks and _replans < REPLANS and dist > 3000.0 and _marks_n() != _routes_n:
			_replans += 1
			_plan(s)
		elif not _planning and _replans < REPLANS and dist > 3000.0 and _bathy_late(Vector2(flat.x, flat.z)):
			_replans += 1
			_plan(s)
	if _planning:
		# 道が無くて待っている間は 1 フレームに多めに計算する (iPad では 4 ms ずつだと何十秒もかかった)
		_plan_t += delta / TimeWarp.now
		_pr.slice_us = 12000 if route.is_empty() else 4000
		if _plan_t > PLAN_GIVE_UP:
			# 見つからない: 探すのをやめて目的地へまっすぐ (陸は先の海を調べてよける)
			_plan_id += 1
			_planning = false
			route = PackedVector2Array([Vector2(target.x, target.z)])
			_wp = 0
			note.emit("道順が見つからないので、目的地へまっすぐ向かいます")
		elif route.is_empty():
			status = "道順を探しています… %d 秒" % roundi(_plan_t)
			return hdg
	# 次の点へ: 近づいた (船の長さの 2 倍か 150 m) か、通り過ぎたら次へ
	var wp := Vector3(route[_wp].x, 0.0, route[_wp].y) if _wp < route.size() else target
	# 回りきれない角 (旋回円の内側) や、ぐるぐる回って届かない角は通ったことにする
	var R := _turn_r(s, L)
	_spin += absf(s.angular_velocity.y) * delta
	# 通った判定は旋回半径の 3 割 (15〜120 m) と狭く、しかも次の次の点までまっすぐ行けるときだけ
	# (広いと岸の角の点を早めに通ったことにして、角を回りきれずに陸へ寄る)
	var reach := clampf(0.3 * R, 15.0, 120.0)
	while _wp < route.size() - 1 and _passed(s, flat, wp, R, reach):
		_wp += 1
		_spin = 0.0
		wp = Vector3(route[_wp].x, 0.0, route[_wp].y)
	# 閘門の中と手前では、閘門の側が船を引く。機関を止め、舵は中央
	if canal and canal.cap:
		status = canal.status
		_avoid = 0.0
		if _last_o != 0:
			_last_o = 0
			telegraph.set_order(0)
		return hdg
	# 次の点までが陸にかかっていたら (地形が後から読み込まれた所など)、よける道を差し込む (3 秒に 1 回)
	_land_t -= delta / maxf(TimeWarp.now / 10.0, 1.0)
	_detour_wait -= delta / TimeWarp.now
	if _detour == null and _land_t <= 0.0 and _detour_wait <= 0.0 and _wp < route.size():
		_land_t = 3.0
		var here := Vector2(flat.x, flat.z)
		if here.distance_to(route[_wp]) > 2.0 * L and not router.clear(here, route[_wp]):
			_detour = LaneRouter.Detour.new(router, here, route[_wp])
			_detour_to = route[_wp]
	if _detour and _step_detour(Vector2(flat.x, flat.z)):
		wp = Vector3(route[_wp].x, 0.0, route[_wp].y)
	var aim := _aim(flat, wp, L)
	var brg := bearing(flat, aim)
	if canal:
		canal.assist(s, brg)
	# 速さ: 遠くは巡航、船の長さの 10 倍で半速、4 倍で微速、1.5 倍で止める (行き足が残っていれば後進で止める)
	var o := cruise
	if dist < 1.5 * L + 3.0 * maxf(kn, 0.0) or _arrived:
		if not _arrived:
			_arrived = true
			resume_target = Vector3.INF
			status = "目的地に着きました。行き足を止めています"
		o = (-2 if kn > 3.0 else -1) if kn > 0.45 else (1 if kn < -0.8 else 0)
		if absf(kn) < 0.5:
			o = 0
			if _quay_n != Vector2.ZERO:
				_start_berth(s)
			else:
				status = "目的地に着きました (停止)"
				set_mode.call_deferred(Mode.HEADING)
		if o != _last_o:
			_last_o = o
			telegraph.set_order(o)
		# 岸壁に着けるときは岸壁と平行に
		return _dir_deg(_berth_dir) if _quay_n != Vector2.ZERO else hdg
	elif dist < 4.0 * L + 6.0 * kn:
		o = 1
	elif dist < 10.0 * L:
		o = mini(cruise, 2)
		# 後進で止まれない船は、早めに機関を止めて惰性で近づく
	if not s.screws.can_astern() and dist < 10.0 * L and kn > 3.0:
		o = 0
	if canal:
		o = mini(o, canal.speed_cap(s))
	if _slow:
		o = mini(o, 1)
	# 他船: 規則どおりに避ける
	_avoid_ships(s, brg, route.slice(_wp), o, delta)
	o = avoider.limit(o, kn)
	brg = avoider.course(brg)
	if _stuck:
		# 前が塞がっても、行き足があるうちは後進で止めず微速で舵を取り続ける (座礁・岸に当たっても進めているなら
		# そのまま抜ける)。行き足がほとんど無くなったら _unjam が後進で切り返す
		o = mini(o, 1)
	o = _unjam(o, kn, L, delta)
	# 段が変わったときだけ指令する (途中で人がテレグラフを動かしたら、次に段が変わるまでそれに従う)
	if o != _last_o:
		_last_o = o
		telegraph.set_order(o)
	# 先の海を調べる (1 秒に 1 回): 次の点の方向に近い順に、陸・浅瀬にかからない針路を探す
	var leg := flat.distance_to(aim)
	_scan_t -= delta / maxf(TimeWarp.now / 30.0, 1.0)
	if _scan_t <= 0.0:
		_scan_t = 1.0
		_scan(s, flat, brg, minf(leg, maxf(6.0 * L, 600.0)), hdg, R)
	var lane := "航路に沿って " if _on_lanes and _wp < route.size() - 1 else ""
	status = "%s目的地へ %s  針路 %03d°%s" % [lane, _fmt(dist), roundi(fposmod(brg + _avoid, 360.0)), "  (陸・浅瀬をよけています)" if absf(_avoid) > 0.5 else ""]
	if avoider.note != "":
		status += "\n" + avoider.note
	if _back_t > 0.0:
		status = "引っかかったので後進で切り返しています"
	return fposmod(brg + _avoid, 360.0)


## 目指す点: 次の点そのものではなく、道の線の上の少し先 (船の長さの 2.5 倍)。線から外れても線へ戻って沿っていく
func _aim(p: Vector3, wp: Vector3, L: float) -> Vector3:
	if _wp < 1 or _wp >= route.size():
		return wp
	var a := route[_wp - 1]
	var b := route[_wp]
	var l := a.distance_to(b)
	if l < 1.0:
		return wp
	var d := (b - a) / l
	var q := Vector2(p.x, p.z)
	var s := (q - a).dot(d)
	var off := absf((q - a).dot(Vector2(-d.y, d.x)))
	var look := maxf(2.5 * L, 100.0)
	if off > 2.0 * look or s + look >= l or s < 0.0:
		return wp
	var t := a + d * (s + look)
	return Vector3(t.x, 0.0, t.y) if router.clear(q, t) else wp


## 旋回の半径: いま舵を切って回っていればその実測 (速さ / 回頭の速さ)、でなければ船の長さの 2.5 倍
## (旋回の大きさを設定した船は、それに合わせて増減する。大きく回る船でも設定の半径 + 2 割は取る)
func _turn_r(s: Ship, L: float) -> float:
	var r := absf(s.angular_velocity.y)
	var u := absf(s.speed_knots()) * 0.5144
	var est := 2.5 * L
	if s.turn_diameter > 0.0:
		est = maxf(2.5 * sqrt(s.turn_ratio()), 0.6 * s.turn_result.x) * L
	if not is_equal_approx(_r_set, s.turn_ratio()):
		_r_set = s.turn_ratio()
		_r_meas = 0.0   # 設定が変わった: 前の大きさで測った半径は使わない
	if r > deg_to_rad(1.0) and u > 1.0:
		_r_meas = lerpf(_r_meas if _r_meas > 0.0 else u / r, u / r, 0.05)
	return maxf(est, _r_meas) if _r_meas > 0.0 else est


## 点が左右どちらかの旋回円の内側にあると、いくら舵を切っても届かずに回り続ける
## 次の点を通ったことにするか
func _passed(s: Ship, flat: Vector3, wp: Vector3, R: float, reach: float) -> bool:
	var d := flat.distance_to(wp)
	if d < 0.4 * reach or _turn_now(flat, R) or _spin > 1.5 * PI:
		return true
	return (d < reach or _inside_turn(-s.global_transform.basis.z, flat, wp, R)) \
		and router.clear(Vector2(flat.x, flat.z), route[_wp + 1])


func _inside_turn(f: Vector3, p: Vector3, wp: Vector3, R: float) -> bool:
	f.y = 0.0
	if f.length() < 0.01:
		return false
	f = f.normalized()
	var right := Vector3(-f.z, 0.0, f.x)
	var d := wp - p
	var side := signf(d.dot(right))
	var c := p + right * side * R * 0.9
	return wp.distance_to(c) < R * 0.9 and d.dot(f) < R


## 大きな船は急に曲がれないので、旋回半径 R の円が角に内接する距離の手前で次の点へ向かい始める。
## それより手前で角を通り過ぎていても次へ。次の点までまっすぐ行けるときだけ
func _turn_now(p: Vector3, R: float) -> bool:
	var a := Vector2(p.x, p.z)
	var w := route[_wp]
	var out := (route[_wp + 1] - w).normalized()
	var d := a.distance_to(w)
	if d > (maxf(1.6 * R, 2000.0) if _off_track > 0.0 else 1.6 * R) or d < 1.0:
		return false
	var from := route[_wp - 1] if _wp > 0 else a
	var inn := (w - from).normalized() if from.distance_to(w) > 1.0 else (w - a).normalized()
	var th := absf(inn.angle_to(out))
	var lead := R * tan(minf(th, 2.0) * 0.5)
	var passed := (a - w).dot(inn + out) > 0.0
	return (d < lead or passed) and router.clear(a, route[_wp + 1])


## 陸をよける道を少しだけ探し進める。見つかって道順に差し込んだら true。
## 岸に着いて出口が無い所では、見つからないと分かるまで何秒もかかる。まとめて計算すると画面が止まり、
## それを数秒ごとに繰り返していたので、フレームごとに分け、見つからなければ間をあけて探し直す
func _step_detour(here: Vector2) -> bool:
	if _wp >= route.size() or route[_wp] != _detour_to or _detour.epoch != Geo.epoch:
		_detour = null   # 次の点や原点が変わった
		return false
	var frame := Engine.get_process_frames()
	if frame == _detour_frame:
		return false     # 1 フレームに物理が何回か進むときも、使う時間は 1 回分
	_detour_frame = frame
	if not _detour.step(DETOUR_USEC):
		return false
	var d := _detour.path
	_detour = null
	_land_t = 3.0
	if d.size() < 2:
		_detour_fails += 1
		_detour_wait = minf(5.0 * pow(2.0, _detour_fails - 1), 60.0)
		return false
	_detour_fails = 0
	# 探している間に船が進んでいたら、もう直接見通せる点までは飛ばす
	while d.size() > 1 and router.clear(here, d[1]):
		d.remove_at(0)
	for k in d.size() - 1:
		route.insert(_wp + k, d[k])
	return true


## 海図に描く、これから通る道 (自船の位置から)
func remaining_route() -> PackedVector2Array:
	var s := ship()
	if mode != Mode.NAV or s == null or route.is_empty():
		return PackedVector2Array()
	var out := PackedVector2Array([Vector2(s.global_position.x, s.global_position.z)])
	out.append_array(route.slice(_wp))
	return out


static func _dir_deg(d: Vector2) -> float:
	return fposmod(rad_to_deg(atan2(d.x, -d.y)), 360.0)


## 引っかかったら後進で切り返す: 前進なのに行き足が付かない、または前が塞がって止まったままなら
## しばらく下がって (舵は次の点の方へ。後進中は逆に効くので _steer が裏返す)、道を引き直す。返り値は指令する段
func _unjam(o: int, kn: float, L: float, delta: float) -> int:
	var astern := -1 if L > 60.0 else -2
	if _back_t > 0.0:
		_back_t -= delta
		if _back_t <= 0.0:
			_back_t = 0.0
			_stuck = false
			_land_t = 0.0
			_detour_wait = 0.0
		return astern
	# 他船のために止まっているときは切り返さない
	var s := ship()
	if absf(kn) < JAM_KN and (s == null or s.screws.can_astern()) and (_stuck or o > 0) and not avoider.active:
		_jam_t += delta
	else:
		_jam_t = maxf(_jam_t - 2.0 * delta, 0.0)
	if _jam_t > (4.0 if _stuck else JAM_S + L / 20.0):
		_jam_t = 0.0
		_back_t = clampf(6.0 + L / 10.0, 8.0, 25.0)
		return astern
	return o


## 止まったら岸壁へ寄せる: 大きな船はタグボート、小さな船は自分で索を取ってウインチで寄せる
func _start_berth(s: Ship) -> void:
	var r := s.global_transform.basis.x
	var side := signf(Vector2(r.x, r.z).dot(_quay_n))
	if ShipTugs.wanted(s):
		phase = Phase.BERTH
		_ensure_tugs(s)
		tugs.berth(side)
		return
	var err := s.mooring.moor(s, terrain)
	set_mode.call_deferred(Mode.OFF, "着岸しました (係留索を取りました)" if err == "" else "目的地に着きました (停止)。" + err)


func _scan(s: Ship, p: Vector3, brg: float, look: float, hdg := INF, R := 0.0) -> void:
	_slow = false
	if terrain == null:
		_avoid = 0.0
		return
	var draft := s.hull_depth + s.design_waterline
	var best := 999.0
	var pref := -1.0 if _avoid < -0.5 else 1.0
	for k in 13:
		# 0, ±10, ±20 … ±60 の順 (今よけている側を先に)
		var off := ceili(k / 2.0) * 10.0 * (pref if k % 2 == 1 else -pref)
		if _clear_turn(p, hdg, fposmod(brg + off, 360.0), R, look, draft, s.hull_beam):
			best = off
			break
	if best > 900.0:
		# どちらにも抜けられない: 近くだけ見て抜けられる向きを探す (細い川の曲がり角など)
		var near := maxf(2.0 * s.hull_length, 80.0)
		for k in 25:
			var off := ceili(k / 2.0) * 10.0 * (pref if k % 2 == 1 else -pref)
			if near < look and _clear(p, fposmod(brg + off, 360.0), near, draft):
				best = off
				break
		_slow = true
		if best > 900.0:
			# それでもだめなら止まって、道を引き直す
			_stuck = true
			_land_t = 0.0
			status = "前方に陸・浅瀬があります (止まって道を探しています)"
			return
	_stuck = false
	_avoid = best


## 今の針路 h0 から旋回半径 R で針路 b へ回り、そのまま look [m] 進む道に、船幅ぶん (左右) 陸・浅瀬がかからないか。
## 大きな船は回るのに場所が要るので、まっすぐの線だけ見ると避けるのが間に合わない
func _clear_turn(p: Vector3, h0: float, b: float, R: float, look: float, draft: float, beam: float) -> bool:
	if not is_finite(h0) or R < 1.0:
		return _clear(p, b, look, draft)
	var step := maxf(15.0, look / 160.0)
	var h := h0
	var q := p
	var prev := p
	var hw := beam * 0.5 + 5.0
	var turn := rad_to_deg(step / R)
	var n := maxi(int(look / step), 4)
	for i in range(1, n + 1):
		var e := wrapf(b - h, -180.0, 180.0)
		h += clampf(e, -turn, turn)
		var dir := Vector3(sin(deg_to_rad(h)), 0.0, -cos(deg_to_rad(h)))
		q += dir * step
		var side := Vector3(-dir.z, 0.0, dir.x) * hw
		for o: Vector3 in [Vector3.ZERO, side, -side]:
			if _bad(q + o, draft):
				return false
		if i % 4 == 0 or i == n:
			if router.water and router.water.wall_cross(Vector2(prev.x, prev.z), Vector2(q.x, q.z)):
				return false
			prev = q
	return true


## そこは陸・浅瀬か
func _bad(q: Vector3, draft: float) -> bool:
	if PanamaCanal.near and PanamaCanal.on_channel(Vector2(q.x, q.z)):
		return false
	var h: float = terrain.height_at(q)
	if is_nan(h):
		return false
	return h > 0.0 or (h <= -1.0 and -h < draft * 1.3 + 1.0)


func _clear(p: Vector3, b: float, look: float, draft: float) -> bool:
	var dir := Vector3(sin(deg_to_rad(b)), 0.0, -cos(deg_to_rad(b)))
	# 細い防波堤 (幅 20 m ほど) を飛び越さないよう細かく調べ、防波堤の線とも交わりを見る
	if router.water and router.water.wall_cross(Vector2(p.x, p.z), Vector2(p.x + dir.x * look, p.z + dir.z * look)):
		return false
	var n := clampi(int(look / 15.0), 4, 100)
	for i in range(1, n + 1):
		var q := p + dir * look * float(i) / n
		if PanamaCanal.near and PanamaCanal.on_channel(Vector2(q.x, q.z)):
			continue
		var h: float = terrain.height_at(q)
		if is_nan(h):
			continue
		if h > 0.0:
			return false
		if h <= -1.0 and -h < draft * 1.3 + 1.0:
			return false
	return true


static func _fmt(m: float) -> String:
	return "%.0f m" % m if m < 2000.0 else "%.1f km (%.1f 海里)" % [m / 1000.0, m / 1852.0]


func mode_name() -> String:
	return ["切 (手動)", "針路保持 %03d°" % roundi(heading), "目的地へ自動航行", follow_text()][mode]


## 原点が移った: 目的地と道順の点を直す
func geo_rebase(sh: Geo.Shift) -> void:
	target = sh.v3(target)
	if resume_target.is_finite():
		resume_target = sh.v3(resume_target)
	route = sh.arr(route)
