class_name HornSignals
extends Node
## 汽笛信号 (海上衝突予防法 第 34・35 条)。shipsim (36-horns.js / 59-traffic.js) と同じ考え方:
## - play("LLS") のように長音 L・短音 S の並びで自船の汽笛を鳴らす
## - 自動の信号: 出港 (スタンバイのあと初めて前進)、変針 (右 = 短音 1 回・左 = 短音 2 回)、後進 (短音 3 回)、
##   警告 (短音 5 回: 自船が保持船なのに相手がよけない)。変針・後進・警告は他船が見える近さにいるときだけ
## - 他船の汽笛: 避け始めたときの変針の信号、行会い・追越しの合図と返事、警告、霧中信号、挨拶 (長音 3 回) の返事
## 船の動き (針路の変化・Traffic の avoid) を外から見て決めるので、操船・避航の側から呼ぶ必要はない。

signal message(text: String)

const LONG := 5.0        # 長音 4〜6 秒
const SHORT := 1.0       # 短音 約 1 秒
const GAP_LONG := 2.0
const GAP_SHORT := 1.0
## 操船信号を鳴らす・返す距離 [m]
const NEAR := 3000.0
## 他船の汽笛が聞こえる距離 [m]
const HEAR := 7000.0
const GREET_MAX := 3
const CFG := "user://settings.cfg"
const DEPART := {"off": "鳴らさない", "L": "長音1回", "LLL": "長音3回"}
const NAMES := {"L": "長音1回", "S": "短音1回", "SS": "短音2回", "SSS": "短音3回", "SSSSS": "短音5回", "LLL": "長音3回",
	"LL": "長音2回", "LLS": "長音2回・短音1回", "LLSS": "長音2回・短音2回", "LSLS": "長音・短音・長音・短音"}
## 他船の汽笛の音の種類
const TRAFFIC_HORN := "tyfon"

var weather: Weather
var traffic: Traffic
var autopilot: Autopilot
var telegraph: Telegraph
var get_ship: Callable

## 自動の信号の入・切
var auto := {"fog": true, "turn": true, "astern": true, "warn": true, "traffic": true, "echo": true}
var depart := "L"

var _clock := 0.0
var _think_t := 0.0
var _sigs := {}            # 同じ相手に同じ信号をくり返さないための、最後に鳴らした時刻
var _later: Array = []     # [時刻, 関数]
var _voices: Array = []    # 鳴っている他船の汽笛
var _avoid := {}           # 他船の 1 つ前の避航の角度
var _fog_next := {}
var _psi := INF
var _turn := 0.0
var _calm := 0.0
var _turn_done := false
var _turn_quiet := 0.0
var _order := 0
var _depart_armed := false
var _press_at := 0.0
var _manual := ""
var _manual_end := 0.0

static var _loop: AudioStreamWAV
static var _loop_task := -1


func _ready() -> void:
	var cf := ConfigFile.new()
	if cf.load(CFG) == OK:
		for k in auto:
			auto[k] = bool(cf.get_value("horn", k, auto[k]))
		var d := str(cf.get_value("horn", "depart", depart))
		if DEPART.has(d):
			depart = d
	weather.fog_signal = auto["fog"]
	weather.echo_on = auto["echo"]
	weather.horn_pressed.connect(_on_pressed)
	if _loop == null and _loop_task < 0:
		_loop_task = WorkerThreadPool.add_task(func(): _loop = ShipSounds.horn_loop(TRAFFIC_HORN))


func _exit_tree() -> void:
	if _loop_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_loop_task)
		_loop_task = -1


func save() -> void:
	weather.fog_signal = auto["fog"]
	weather.echo_on = auto["echo"]
	var cf := ConfigFile.new()
	cf.load(CFG)
	for k in auto:
		cf.set_value("horn", k, auto[k])
	cf.set_value("horn", "depart", depart)
	cf.save(CFG)


## "LS" → [5, 2, 1] (鳴らす秒, 間, 鳴らす秒...)
static func sequence(pattern: String) -> Array:
	var out := []
	for i in pattern.length():
		if i > 0:
			out.append(GAP_LONG if pattern[i - 1] == "L" else GAP_SHORT)
		out.append(LONG if pattern[i] == "L" else SHORT)
	return out


static func duration(pattern: String) -> float:
	var t := 0.0
	for x in sequence(pattern):
		t += x
	return t


## 自船の汽笛で信号を鳴らす。鳴っている途中なら何もせず false (force なら前のを切って鳴らし直す)
func play(pattern: String, force := false) -> bool:
	if weather.horn_busy() and not force:
		return false
	weather.horn_sequence(sequence(pattern))
	_answer(pattern, duration(pattern))
	return true


func stop() -> void:
	weather.horn_sequence([])


# ---- 手で鳴らした汽笛 ----

func _on_pressed(on: bool) -> void:
	if on:
		_press_at = _clock
		return
	_manual += "L" if _clock - _press_at >= 1.8 else "S"
	_manual_end = _clock


# ---- 船の情報 ----

## [位置, 速度, 船首の向き, 全長]
static func _of_ship(s: Ship) -> Array:
	var f := -s.global_transform.basis.z
	return [Vector2(s.global_position.x, s.global_position.z), Vector2(s.linear_velocity.x, s.linear_velocity.z), atan2(f.x, -f.z), s.hull_length]


static func _of_traffic(s: TrafficShip) -> Array:
	return [s.pos, s.velocity(), s.psi, s.length]


## a から見た b との出会い方: head_on 行会い / overtaking 追越し / overtaken 追い越される /
## give 横切り (右舷に相手を見る避航船) / stand 横切り (保持船)。cpa・tcpa と、相手が最接近のとき左右どちらか (side: 右 +)
static func encounter(a: Array, b: Array) -> Dictionary:
	var d: Vector2 = b[0] - a[0]
	var bearing := wrapf(atan2(d.x, -d.y) - a[2], -PI, PI)
	var back := wrapf(atan2(-d.x, d.y) - b[2], -PI, PI)
	var va: Vector2 = a[1]
	var vb: Vector2 = b[1]
	var c := Traffic.cpa(a[0], va, b[0], vb)
	var kind := "stand"
	if absf(back) > deg_to_rad(112.5) and va.length() > vb.length():
		kind = "overtaking"
	elif absf(bearing) > deg_to_rad(112.5) and vb.length() > va.length():
		kind = "overtaken"
	elif absf(bearing) < deg_to_rad(12.0) and absf(wrapf(b[2] - a[2] - PI, -PI, PI)) < deg_to_rad(25.0):
		kind = "head_on"
	elif bearing > 0.0:
		kind = "give"
	var at := d + (vb - va) * maxf(c.y, 0.0)
	return {"kind": kind, "cpa": c.x, "tcpa": c.y, "dist": d.length(), "bearing": bearing,
		"side": signf(at.dot(Vector2(cos(a[2]), sin(a[2])))),
		"risk": c.y > 0.0 and c.x < Traffic.safe_dist(a[3], b[3])}


## 操船信号を使う距離: 互いに見えるときだけ (霧で見えなければ霧中信号だけ)
func _sight() -> float:
	return minf(NEAR, weather.visibility)


func _recent(key: String, sec: float) -> bool:
	return _clock - float(_sigs.get(key, -INF)) < sec


static func _pair(kind: String, a: Object, b: Object) -> String:
	var i := a.get_instance_id()
	var j := b.get_instance_id()
	return "%s%d-%d" % [kind, mini(i, j), maxi(i, j)]


func _do_later(sec: float, f: Callable) -> void:
	_later.append([_clock + sec, f])


# ---- 毎コマ ----

func _process(delta: float) -> void:
	_clock += delta
	_update_voices(delta)
	for i in range(_later.size() - 1, -1, -1):
		if _clock >= _later[i][0]:
			var f: Callable = _later[i][1]
			_later.remove_at(i)
			f.call()
	if _manual != "" and not weather.horn_busy() and _clock - _manual_end > 3.0:
		var m := _manual
		_manual = ""
		_answer(m, 0.0)
	_think_t -= delta
	if _think_t > 0.0:
		return
	_think_t += 0.5
	if _think_t < 0.0:
		_think_t = 0.5
	var ship: Ship = get_ship.call() if get_ship.is_valid() else null
	if ship == null or not is_instance_valid(ship):
		return
	_own(ship, 0.5)
	if traffic and auto["traffic"]:
		_others(ship)
	if _sigs.size() > 300:
		for k in _sigs.keys():
			if not _recent(k, 600.0):
				_sigs.erase(k)


# ---- 自船の自動の信号 ----

func _own(ship: Ship, dt: float) -> void:
	var me := _of_ship(ship)
	var fwd := (me[1] as Vector2).dot(Vector2(sin(me[2]), -cos(me[2])))
	# 近くで動いている他船
	var near := []
	if traffic:
		for s in traffic.ships:
			if s.u > 0.3 and s.pos.distance_to(me[0]) < _sight():
				near.append(s)
	# 出港・後進
	var o := telegraph.order if telegraph else 0
	if o != _order:
		if o == Telegraph.STANDBY:
			_depart_armed = true
		elif o == Telegraph.FWE:
			_depart_armed = false
		elif o > 0 and _depart_armed:
			_depart_armed = false
			if depart != "off":
				_say(depart, "出港")
		elif o < 0 and _order >= 0 and auto["astern"] and not near.is_empty() and fwd > 0.3 and not _recent("astern", 60.0):
			if _say("SSS", "後進中"):
				_sigs["astern"] = _clock
		_order = o
	# 変針: 同じ向きに 12° 以上回ったら 1 回。逆へ回るか、4 秒止まれば数え直す
	var d := 0.0 if _psi == INF else rad_to_deg(wrapf(me[2] - _psi, -PI, PI))
	_psi = me[2]
	if absf(d) > 15.0 * dt:   # 場所を移した・船を入れ替えた
		d = 0.0
	if absf(d) > 0.3 * dt:
		if signf(d) != signf(_turn):
			_turn = 0.0
			_turn_done = false
		_turn += d
		_calm = 0.0
	else:
		_calm += dt
		if _calm > 4.0:
			_turn = 0.0
			_turn_done = false
	if auto["turn"] and not _turn_done and absf(_turn) >= 12.0 and fwd > 0.75 and _clock >= _turn_quiet and not near.is_empty():
		if _say("S" if _turn > 0.0 else "SS", "右へ変針" if _turn > 0.0 else "左へ変針"):
			_turn_done = true
	for s: TrafficShip in near:
		var e := encounter(me, _of_traffic(s))
		if not e["risk"]:
			continue
		# 追越し (自動操船中): 相手の右舷側を通るなら長長短、左舷側なら長長短短
		if e["kind"] == "overtaking":
			var k := _pair("m", ship, s)
			if _autopilot_on() and e["dist"] < 1500.0 and not _recent(k, 600.0) and not weather.horn_busy():
				_say("LLS" if e["side"] < 0.0 else "LLSS", "%sを追い越します" % s.type_name)
				_sigs[k] = _clock
			continue
		# 警告: 自船が保持船 (行会いは双方) なのに、相手がよけずに近づく
		if auto["warn"] and e["kind"] != "give" and s.avoid <= 0.0 and e["tcpa"] < 180.0 \
				and e["cpa"] < 0.6 * Traffic.safe_dist(me[3], s.length):
			var k := _pair("w", ship, s)
			if not _recent(k, 120.0) and _say("SSSSS", "%sに警告" % s.type_name):
				_sigs[k] = _clock


func _autopilot_on() -> bool:
	return autopilot != null and autopilot.mode != Autopilot.Mode.OFF


func _say(pattern: String, why: String) -> bool:
	if not play(pattern):
		return false
	message.emit("汽笛: %s（%s）" % [NAMES[pattern], why])
	return true


## 自船の信号に他船が答える。after: 鳴り終わるまでの秒
func _answer(pattern: String, after: float) -> void:
	var ship: Ship = get_ship.call() if get_ship.is_valid() else null
	if ship == null or traffic == null or not auto["traffic"]:
		return
	var me := _of_ship(ship)
	var list: Array = traffic.ships.filter(func(s): return s.pos.distance_to(me[0]) < NEAR)
	list.sort_custom(func(a, b): return a.pos.distance_squared_to(me[0]) < b.pos.distance_squared_to(me[0]))
	if pattern == "LLL":
		var t := after + randf_range(2.0, 4.0)
		var n := 0
		for s: TrafficShip in list:
			var k := _pair("g", ship, s)
			if _recent(k, 60.0) or n >= GREET_MAX:
				continue
			_sigs[k] = _clock
			_reply_later(t, s, "LLL", "挨拶の返事")
			t += randf_range(5.0, 11.0)
			n += 1
		return
	for s: TrafficShip in list:
		if s.u < 0.3 or s.pos.distance_to(me[0]) > _sight():
			continue
		var e := encounter(me, _of_traffic(s))
		var k := _pair("m", ship, s)
		if pattern == "S" and e["kind"] == "head_on" and e["risk"] and not _recent(k, 600.0):
			_sigs[k] = _clock
			_reply_later(after + 3.0, s, "S", "こちらも右へ変針")
			return
		if pattern in ["LLS", "LLSS"] and e["kind"] == "overtaking" and absf(e["bearing"]) < deg_to_rad(60.0):
			_sigs[k] = _clock
			_reply_later(after + 6.0, s, "LSLS", "追越しに同意")
			return


## 船が入れ替わって消えていることがあるので、番号で覚えておいて鳴らす
func _reply_later(sec: float, s: TrafficShip, pattern: String, why: String) -> void:
	var id := s.get_instance_id()
	_do_later(sec, func():
		var o := instance_from_id(id) as TrafficShip
		if o:
			blow(o, pattern, why))


# ---- 他船の信号 ----

func _others(ship: Ship) -> void:
	var me := _of_ship(ship)
	var seen := {}
	for s in traffic.ships:
		var id := s.get_instance_id()
		var prev: float = _avoid.get(id, 0.0)
		seen[id] = s.avoid
		var dist := s.pos.distance_to(me[0])
		if dist > HEAR:
			continue
		if weather.visibility < 2000.0:
			# 霧中信号: 2 分ごとに長音 1 回 (止まっていれば 2 回)
			if not _fog_next.has(id):
				_fog_next[id] = _clock + randf() * 120.0
			elif _clock >= _fog_next[id]:
				_fog_next[id] = _clock + 120.0
				blow(s, "L" if s.u > 0.3 else "LL")
		if prev <= 0.0 and s.avoid > 0.05:
			_started_avoiding(s, ship, me)
	_avoid = seen
	if _fog_next.size() > 64:
		_fog_next.clear()


## 他船が避け始めた: いちばん早く近づく相手との出会い方で信号を決める
func _started_avoiding(s: TrafficShip, ship: Ship, me: Array) -> void:
	var a := _of_traffic(s)
	var best: Object = ship
	var be := encounter(a, me)
	for o in traffic.ships:
		if o != s:
			var e := encounter(a, _of_traffic(o))
			if e["risk"] and (not be["risk"] or e["tcpa"] < be["tcpa"]):
				best = o
				be = e
	if not be["risk"] or be["dist"] > _sight():
		return
	var k := _pair("m", s, best)
	if _recent(k, 600.0):
		return
	_sigs[k] = _clock
	match be["kind"]:
		"head_on":
			blow(s, "S", "右へ変針")
			_reply_to(best, "S", duration("S") + 3.0, "こちらも右へ変針")
		"overtaking":
			# 他船はいつも右へ避けるので、相手の右舷側を追い越す
			blow(s, "LLS", "右舷側を追い越します")
			_reply_to(best, "LSLS", duration("LLS") + 6.0, "追越しに同意")
		"give":
			blow(s, "S", "右へ変針")
		_:
			# 保持船なのに相手がよけない
			blow(s, "SSSSS", "警告")


func _reply_to(o: Object, pattern: String, after: float, why: String) -> void:
	if o is TrafficShip:
		_reply_later(after, o, pattern, why)
	elif _autopilot_on():
		_do_later(after, func():
			if _say(pattern, why):
				_turn_quiet = _clock + 60.0)


## 他船の汽笛を鳴らす。why があればお知らせも出す
func blow(s: TrafficShip, pattern: String, why := "") -> bool:
	if _loop == null:
		return false
	for v in _voices:
		if v["id"] == s.get_instance_id():
			return false
	var ship: Ship = get_ship.call()
	var dist := s.pos.distance_to(_of_ship(ship)[0])
	var players: Array[AudioStreamPlayer3D] = []
	var shift := ShipSounds.auto_shift(TRAFFIC_HORN, s.length)
	for m in ShipSounds.horn_notes(TRAFFIC_HORN):
		var p := AudioStreamPlayer3D.new()
		p.stream = _loop
		p.bus = "Horn" if AudioServer.get_bus_index("Horn") >= 0 else "Master"
		# 大きな船の汽笛ほど遠くまで聞こえる (付属書 III: 200 m 以上 2 海里、20 m 未満 0.5 海里)
		# 弱まり方は _update_voices で決める (自分の船の汽笛と同じ)
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		p.attenuation_filter_cutoff_hz = 20500.0
		p.position = Vector3(0, 0.12 * s.length, 0)
		# 船ごとに少し音程を変える
		var f := ShipSounds.midi_hz(m + shift) / ShipSounds.HORN_BASE * (1.0 + 0.06 * sin(float(s.get_instance_id() % 1000)))
		p.set_meta("f", f)
		s.add_child(p)
		players.append(p)
	# 音は 340 m/s で届く
	_voices.append({"id": s.get_instance_id(), "players": players, "len": s.length, "seq": sequence(pattern), "t": -dist / 340.0, "vol": 0.0})
	if why != "":
		_do_later(dist / 340.0, func(): message.emit("%s: %s（%s）" % [s.type_name if is_instance_valid(s) else "他船", NAMES[pattern], why]))
	return true


func _update_voices(delta: float) -> void:
	var T: Dictionary = ShipSounds.HORN_TYPES[TRAFFIC_HORN]
	for i in range(_voices.size() - 1, -1, -1):
		var v: Dictionary = _voices[i]
		if instance_from_id(v["id"]) == null:
			_voices.remove_at(i)
			continue
		v["t"] += delta
		var t: float = v["t"]
		var on := false
		var left := t
		for j in v["seq"].size():
			if left < 0.0:
				break
			if left < v["seq"][j]:
				on = j % 2 == 0
				break
			left -= v["seq"][j]
			if j == v["seq"].size() - 1:
				left = INF
		var want := 1.0 if on and weather.sound_on else 0.0
		v["vol"] = lerpf(v["vol"], want, 1.0 - exp(-delta / (T["attack"] if on else T["release"])))
		var far := 1.0
		var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
		if cam and not v["players"].is_empty() and v["players"][0].is_inside_tree():
			var d := cam.global_position.distance_to(v["players"][0].global_position)
			far = ShipSounds.horn_gain(d, v["len"]) * (1.0 - smoothstep(0.8 * HEAR, HEAR, d))
		var done: bool = left == INF and v["vol"] < 0.003
		for p: AudioStreamPlayer3D in v["players"]:
			if done:
				p.queue_free()
				continue
			# + 3 dB: 近くで聞いたときの大きさを、弱まり方を変える前とそろえる
			p.volume_db = linear_to_db(maxf(v["vol"] * far, 0.0001)) + 3.0
			p.pitch_scale = p.get_meta("f") * lerpf(T["rise"], 1.0, v["vol"])
			if t >= 0.0 and not p.playing and p.is_inside_tree():
				p.play()
		if done:
			_voices.remove_at(i)
