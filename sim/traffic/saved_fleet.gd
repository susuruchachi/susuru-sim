class_name SavedFleet
extends Node3D
## 保存した自分の乗り物を、乗っていない間も、まわりで自動で航行・飛行させる。
## - 船は Traffic に渡して、AI の船と同じ航路・航法・衝突の扱いにする
## - 飛行機・宇宙船は FleetFlyer が飛ばす。宇宙にいるときは、宇宙船が近くを通り過ぎる
## - モデルは軽い写し (FleetStand) を別スレッドで 1 台ずつ用意する。このデバイスにモデルがある乗り物だけ
## 今乗っている乗り物は出さない。ここで沈められても、保存した記録は変わらない (読むだけ)

signal message(text: String)
## 海図から頼まれた船を出した・出せなかった
signal placed(text: String)

## [名前, 船, 飛行機, 宇宙船 (空), 宇宙船 (宇宙)]
const MODES: Array = [["なし", 0, 0, 0, 0], ["少し", 2, 1, 1, 1], ["ふつう", 4, 2, 1, 2], ["多い", 8, 4, 2, 4]]
const STATE := "user://fleet.cfg"
const KINDS := ["ship", "plane", "spacecraft"]
const AIR_R := 9000.0
const DIRS := ["北", "北東", "東", "南東", "南", "南西", "西", "北西"]

var main: Node3D
var traffic: Traffic
var mode := 2
var flyers: Array[FleetFlyer] = []

## 海図から頼まれた船 [記録, 場所 (緯度経度), 指示]。原点が移っても変わらないよう緯度経度で持つ
var _asked: Array = []
var _asking := []            # いま用意しているもの

var _ready_q := {"ship": [], "plane": [], "spacecraft": []}
var _thread: Thread
var _job := ""               # 用意している種類
var _wait := 15.0            # 起動した直後は、地形などの読み込みに譲る
var _empty := {}             # 種類 → 出せる乗り物が無いと分かってから、次に調べるまでの時間
var _recent := {}            # 最近出した乗り物の id (同じものばかり出さない)
var _told := {}
var _tell_q: Array = []
var _tell_t := 0.0
var _tick := 0.0
var _space := false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	var cf := ConfigFile.new()
	if cf.load(Traffic.CFG) == OK:
		mode = clampi(int(cf.get_value("traffic", "own", mode)), 0, MODES.size() - 1)
	if not works():
		mode = 0
	traffic.take_own = func() -> FleetStand: return _take("ship")
	traffic.own_appeared.connect(func(s: TrafficShip): _tell(s, s.stand, "航行しています"))
	traffic.set_own_count(MODES[mode][1])


## 別スレッドが使えない Web では、モデルを読む間ずっと画面が止まるので出さない
static func works() -> bool:
	return OS.has_feature("threads") and not OS.has_feature("web")


func set_mode(i: int) -> void:
	mode = i
	var cf := ConfigFile.new()
	cf.load(Traffic.CFG)
	cf.set_value("traffic", "own", i)
	cf.save(Traffic.CFG)
	traffic.set_own_count(MODES[mode][1])
	for k in KINDS:
		while _count(k) > _want(k):
			for f in flyers:
				if f.stand.kind == k:
					_drop(f)
					break
	if mode > 0:
		_wait = minf(_wait, 1.0)


func _exit_tree() -> void:
	if _thread:
		# 別スレッドが描画の返事を待っていることがあるので、描画を進めながら終わるのを待つ
		while _thread.is_alive():
			RenderingServer.force_sync()
			OS.delay_msec(2)
		_thread.wait_to_finish()
		_thread = null


func _want(kind: String) -> int:
	if kind == "ship":
		return 0 if _space else MODES[mode][1]
	if kind == "plane":
		return 0 if _space else MODES[mode][2]
	return MODES[mode][4 if _space else 3]


func _count(kind: String) -> int:
	if kind == "ship":
		return traffic._number(true)
	var n := 0
	for f in flyers:
		if f.stand.kind == kind and (f.phase == FleetFlyer.Phase.SPACE) == _space:
			n += 1
	return n


## 今乗っている・開いている乗り物
func _mine() -> Array:
	var out := []
	if main.model_panel:
		out.append(String(main.model_panel._record.get("id", "")))
	if main.flight:
		out.append(String(main.flight.record.get("id", "")))
	return out


# ---------------------------------------------------------------- 写しを用意する

func _take(kind: String) -> FleetStand:
	var q: Array = _ready_q[kind]
	return q.pop_front() if not q.is_empty() else null


func _busy_ids() -> Array:
	var ids := _mine()
	for s in traffic.ships:
		if s.stand:
			ids.append(s.stand.id)
	if traffic._own_next:
		ids.append(traffic._own_next.id)
	for f in flyers:
		ids.append(f.stand.id)
	for k in KINDS:
		for s: FleetStand in _ready_q[k]:
			ids.append(s.id)
	return ids


func _prepare(delta: float) -> void:
	if _thread:
		if _thread.is_alive():
			return
		var r: Array = _thread.wait_to_finish()
		_thread = null
		var s: FleetStand = r[0]
		if not _asking.is_empty():
			var q := _asking
			_asking = []
			_wait = maxf(_wait, 1.0)
			if s == null:
				placed.emit("「%s」のモデルを読み込めませんでした" % q[0].get("name", ""))
				return
			var w := Geo.to_world(q[1].x, q[1].y)
			var err := traffic.place_stand(s, Vector2(w.x, w.z), q[2])
			placed.emit("「%s」を出しました" % s.title if err == "" else "「%s」を出せません: %s" % [s.title, err])
			return
		if s:
			_recent[s.id] = true
			_ready_q[s.kind].append(s)
			_wait = 1.0 if not r[1] else 6.0
		elif r[2]:
			_empty[_job] = 60.0      # 出せるものが無い
		else:
			_wait = 3.0
		return
	for k in _empty.keys():
		_empty[k] -= delta
		if _empty[k] <= 0.0:
			_empty.erase(k)
	_wait -= delta
	if not _asked.is_empty() and not main.model_panel.settling() and not main.flight.busy:
		_asking = _asked.pop_front()
		var rec: Dictionary = _asking[0]
		_thread = Thread.new()
		_thread.start(func() -> Array: return [_fetch(rec), true, false], Thread.PRIORITY_LOW)
		return
	# 自分で開いている間は、読み込みを取り合わない
	if _wait > 0.0 or (Flight.rush and not _space) or main.model_panel.settling() or main.flight.busy:
		return
	for k: String in KINDS:
		if _empty.has(k) or not _ready_q[k].is_empty() or _count(k) >= _want(k) or (k == "ship" and traffic._own_next):
			continue
		_job = k
		_thread = Thread.new()
		var ids := _busy_ids()
		var recent := _recent.duplicate()
		var space := _space
		_thread.start(func() -> Array: return _make(k, ids, recent, space), Thread.PRIORITY_LOW)
		return


## (別スレッド) 種類 kind の乗り物を 1 台選んで写しを用意する。[写し か null, 新しく作ったか, 候補が無かったか]
static func _make(kind: String, skip: Array, recent: Dictionary, space: bool) -> Array:
	var cf := ConfigFile.new()
	cf.load(STATE)
	var list := []
	for r: Dictionary in VehicleLibrary.list():
		if Flight.kind_of(r) != kind or r.get("id", "") in skip or not usable(r, space):
			continue
		# 読んでいる途中で 2 回アプリが落ちたモデルは、もう読まない
		if int(cf.get_value("tries", FleetStand.key_of(r), 0)) < 2:
			list.append(r)
	if list.is_empty():
		return [null, false, true]
	var fresh := list.filter(func(r): return not recent.has(r["id"]))
	var rec: Dictionary = (fresh if not fresh.is_empty() else list).pick_random()
	var key := FleetStand.key_of(rec)
	var old := FileAccess.file_exists(FleetStand.DIR.path_join(key + ".res"))
	return [_fetch(rec), not old, false]


## (別スレッド) 写しを用意する。途中でアプリが落ちた回数を覚えておく
static func _fetch(rec: Dictionary) -> FleetStand:
	var cf := ConfigFile.new()
	cf.load(STATE)
	var key := FleetStand.key_of(rec)
	cf.set_value("tries", key, int(cf.get_value("tries", key, 0)) + 1)
	cf.save(STATE)
	var s := FleetStand.fetch(rec)
	cf.set_value("tries", key, null if s else 9)     # 形が読めなかったものも、設定を変えるまで試さない
	cf.save(STATE)
	return s


## 海図から出せる、保存した船の記録
static func ships_to_place() -> Array:
	if not works():
		return []
	var cf := ConfigFile.new()
	cf.load(STATE)
	return VehicleLibrary.list().filter(func(r):
		return Flight.kind_of(r) == "ship" and usable(r, false) and int(cf.get_value("tries", FleetStand.key_of(r), 0)) < 2)


## 保存した船 rec を、海図の p に出す (モデルの用意ができたら placed で知らせる)
func place(rec: Dictionary, p: Vector3, order: TrafficShip.Order) -> void:
	_asked.append([rec, Geo.to_latlon(p), order])


## 出せる乗り物か: 名前をつけて保存してあり、このデバイスにモデルがある。
## 空では、重力場機関の宇宙船だけ (ふつうのロケットは空を水平に進めない)
static func usable(r: Dictionary, space: bool) -> bool:
	var p := VehicleLibrary.model_path(r.get("model", {}))
	if p == "" or not p.get_extension().to_lower() in ModelLoader.NATIVE:
		return false
	return space or Flight.kind_of(r) != "spacecraft" or is_gravity(r)


static func is_gravity(r: Dictionary) -> bool:
	return RocketBuilder.INNER.has(String(r.get("plane", {}).get("rocket", {}).get("drive", "")))


# ---------------------------------------------------------------- 1 コマ

func _process(delta: float) -> void:
	delta = minf(delta, 0.1)
	var sp: bool = main.space != null and main.space.active
	if sp != _space:
		_space = sp
		for f in flyers.duplicate():
			if f.phase == FleetFlyer.Phase.SPACE and not sp:
				_drop(f)
			else:
				f.visible = f.phase == FleetFlyer.Phase.SPACE or not sp
	if mode > 0 or _thread or not _asked.is_empty():
		_prepare(delta)
	var me: Node3D = main.vehicle()
	if me == null:
		return
	_tick -= delta
	if _tick <= 0.0:
		_tick = 1.0
		_manage(me)
	for f in flyers:
		if (f.phase == FleetFlyer.Phase.SPACE) == _space:
			for k in ceili(minf(TimeWarp.now, 10.0)):
				f.step(delta)
	_tell_t -= delta
	if _tell_t <= 0.0 and not _tell_q.is_empty():
		_tell_now(me)


func _drop(f: FleetFlyer) -> void:
	flyers.erase(f)
	f.queue_free()


func _manage(me: Node3D) -> void:
	var mine := _mine()
	for s in traffic.ships:
		if s.stand and s.stand.id in mine and not s.kept:
			s.arrived = true        # その船に乗り換えた
	var c := Vector2(me.global_position.x, me.global_position.z)
	for f: FleetFlyer in flyers.duplicate():
		if f.phase == FleetFlyer.Phase.SPACE:
			if _space and (f.gone or f.off.length() > 15000.0 or f.lead != me or f.stand.id in mine or _landed(me)):
				_drop(f)
			continue
		if _space:
			continue
		var d := Vector2(f.pos.x, f.pos.z).distance_to(c)
		if f.gone or f.stand.id in mine or d > (25000.0 if f.on_ground() or f.phase == FleetFlyer.Phase.APPROACH else 1.8 * AIR_R):
			_drop(f)
		elif f.phase == FleetFlyer.Phase.APPROACH and f.pos.y - f.rw_a.y > 40.0 and _on_runway(me.global_position, f.rw_a, f.rw_b):
			_send_off(f, c)
			f.go_around()
	for k: String in ["plane", "spacecraft"]:
		if _count(k) < _want(k) and not _ready_q[k].is_empty():
			if _space:
				_launch_space(me)
			else:
				_launch(k, me.global_position)


## 天体の近くに降りているか (地面をすり抜けないよう、出さない)
static func _landed(me: Node3D) -> bool:
	return me is Rocket and (me as Rocket).height_now < 40000.0


func _launch(kind: String, eye: Vector3) -> void:
	var s := _take(kind)
	if s == null or (kind == "spacecraft" and not s.gravity):
		return
	var f := FleetFlyer.new()
	f.name = "Own_" + s.id
	f.setup(s)
	f.height = func(p: Vector3) -> float: return main.terrain.height_at(p)
	f.add_to_group("radar_target")
	add_child(f)
	flyers.append(f)
	var c := Vector2(eye.x, eye.z)
	var how := "飛んでいます"
	var rw := _pick_runway(s, eye) if s.wheels and _rng.randf() < 0.85 else []
	if not rw.is_empty():
		f.set_runway(rw[0], rw[1], rw[2], rw[3])
		_send_off(f, c)
		if _rng.randf() < 0.5 or not _clear_path(f):
			f.start_takeoff()
			how = "離陸します"
		else:
			f.start_approach(_rng.randf_range(5000.0, 11000.0))
			how = "着陸しようとしています"
	else:
		# 近くを横切る: 自分の横 0.5〜3 km を通る
		var a := _rng.randf() * TAU
		var d := Vector2.from_angle(a)
		var side := Vector2(-d.y, d.x) * (_rng.randf_range(500.0, 3000.0) + 0.7 * s.length) * (1.0 if _rng.randf() < 0.5 else -1.0)
		f.start_cruise(c + side - d * AIR_R * _rng.randf_range(0.45, 0.9), c + side + d * AIR_R * 1.7, _height_for(s, eye.y))
	_tell(f, s, how)


## 飛び立ったあとの行き先
func _send_off(f: FleetFlyer, c: Vector2) -> void:
	var d := f._dir().rotated(_rng.randf_range(-1.2, 1.2))
	f.set_exit(c + d * AIR_R * 3.0, _height_for(f.stand, 0.0))


## 飛ぶ高さ。自分が飛んでいれば、その近くの高さ
func _height_for(s: FleetStand, eye: float) -> float:
	var h := _rng.randf_range(150.0, 400.0) if s.heli else (_rng.randf_range(350.0, 1200.0) if s.gravity else _rng.randf_range(400.0, 900.0) + 4.0 * s.speed)
	return clampf(eye + _rng.randf_range(-300.0, 500.0), h, 10000.0) if eye > 600.0 and not s.heli else h


static func _on_runway(p: Vector3, a: Vector3, b: Vector3) -> bool:
	if p.y > maxf(a.y, b.y) + 300.0:
		return false
	var q := Geometry2D.get_closest_point_to_segment(Vector2(p.x, p.z), Vector2(a.x, a.z), Vector2(b.x, b.z))
	return q.distance_to(Vector2(p.x, p.z)) < 150.0


## 使える滑走路 [入る端, 向こうの端, 幅, 番号]。自分や、ほかの機がいる滑走路は使わない。風上へ向かう端から入る
func _pick_runway(s: FleetStand, eye: Vector3) -> Array:
	var list := []
	for r: Airports.Runway in Airports.near(eye, 12000.0):
		if not FleetFlyer.fits(s, r.length()) or (not r.paved and s.mass > 15000.0) or r.width < 0.35 * s.beam:
			continue
		if _on_runway(eye, r.end(0), r.end(1)) or flyers.any(func(f): return f.rw_id == r.id):
			continue
		if is_nan(main.terrain.height_at(r.end(0))):
			continue
		list.append(r)
	if list.is_empty():
		return []
	var r: Airports.Runway = list[_rng.randi() % list.size()]
	var e := 0 if r.dir(0).dot(main.ocean.wind_velocity()) <= 0.0 else 1
	return [r.end(e), r.end(1 - e), r.width, r.id]


## 進入する道の下に山が無いか
func _clear_path(f: FleetFlyer) -> bool:
	for k in range(1, 12):
		var d := k * 1000.0
		var p := f._at(-d)
		var h: float = main.terrain.height_at(Vector3(p.x, 0.0, p.y))
		if not is_nan(h) and h > f.rw_a.y + d * tan(FleetFlyer.GLIDE) - 60.0 and h > f.rw_a.y + 10.0:
			return false
	return true


## 宇宙: 同じ向きか逆向きに、横 1〜5 km を通り過ぎる
func _launch_space(me: Node3D) -> void:
	if not me is Rocket or _landed(me):
		return
	var s := _take("spacecraft")
	if s == null:
		return
	var f := FleetFlyer.new()
	f.name = "Own_" + s.id
	f.setup(s)
	add_child(f)
	flyers.append(f)
	var d := -me.global_basis.z
	d = Vector3(d.x, 0.0, d.z)
	d = d.normalized() if d.length() > 0.1 else Vector3.FORWARD
	d = d.rotated(Vector3.UP, _rng.randf_range(-0.4, 0.4))
	var side := d.cross(Vector3.UP) * (_rng.randf_range(1000.0, 5000.0) + 2.0 * s.length) * (1.0 if _rng.randf() < 0.5 else -1.0)
	var ahead := 1.0 if _rng.randf() < 0.6 else -1.0
	var rel := -d * ahead * _rng.randf_range(50.0, 140.0)
	# 前から来るものは、すれ違うか、追い越されるか
	var facing := d if ahead < 0.0 or _rng.randf() < 0.5 else -d
	f.start_space(me, d * ahead * _rng.randf_range(5000.0, 9000.0) + side + Vector3.UP * _rng.randf_range(-900.0, 900.0), rel, facing)
	_tell(f, s, "通り過ぎます")


# ---------------------------------------------------------------- 知らせる

## 初めて出た乗り物だけ、どこにいるか知らせる (続けて出たときは間を空ける)
func _tell(n: Node3D, s: FleetStand, how: String) -> void:
	if _told.has(s.id):
		return
	_told[s.id] = true
	_tell_q.append([n, s.title, how])


func _tell_now(me: Node3D) -> void:
	var t: Array = _tell_q.pop_front()
	if not is_instance_valid(t[0]):
		return
	_tell_t = 12.0
	message.emit("保存した「%s」が、%s %s を%s" % [t[1], bearing(me.global_position, t[0].global_position), distance(me.global_position.distance_to(t[0].global_position)), t[2]]
		if t[2].begins_with("飛") or t[2].begins_with("航") or t[2].begins_with("通")
		else "保存した「%s」が、%s %s の滑走路で%s" % [t[1], bearing(me.global_position, t[0].global_position), distance(me.global_position.distance_to(t[0].global_position)), t[2]])


static func bearing(a: Vector3, b: Vector3) -> String:
	return DIRS[wrapi(roundi(atan2(b.x - a.x, -(b.z - a.z)) / (PI / 4.0)), 0, 8)]


static func distance(m: float) -> String:
	return "%.1f km" % (m / 1000.0) if m >= 1000.0 else "%d m" % (roundi(m / 10.0) * 10)
