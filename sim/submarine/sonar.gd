class_name Sonar
extends Node
## ソナー。
## - パッシブ: ほかの船のスクリュー・機関の音を、方位だけ聞く。速い船・大きい船ほど遠くから聞こえ、自分が速いほど
##   自分の音で聞こえなくなる。真後ろ (自分のスクリューの向き) は聞こえない。同じ音を聞き続けると、
##   方位の変わり方から距離・針路・速力が少しずつ分かってくる (fix 0 → 1)
## - アクティブ: ピンを打ち、音が往復する時間 (水中 1500 m/s) のあとに反響が返る。船は距離まですぐ分かる。
##   海底・岸は、音の輪が広がるのに合わせて地形を調べる (1 コマの仕事が少しで済む)

const SOUND := 1500.0
## ピンで見える距離 [m]
const RANGE := 4000.0
const BEARINGS := 72
const RINGS := 80
## 水平から見て艦尾の聞こえない範囲 (片側) [rad]
const BAFFLE := deg_to_rad(28.0)
const EVERY := 0.5

signal message(text: String)

var get_ship: Callable
var traffic: Traffic
var terrain: Object

## 船の id → {name, ship, brg (真方位 rad), level (0〜1), fix (0〜1), t (最後に聞いた時刻)}
var contacts := {}
## 狙っている相手の id (0 = なし)
var target := 0
## 反響: {pos: Vector2 (世界), t: 返ってきた時刻, kind: "ship"/"land"}
var echoes: Array[Dictionary] = []
var time := 0.0
var ping_t := -1.0e9
## パッシブの滝表示の 1 行分 (真方位 2° ごとの音の強さ 0〜1)。増えるたびに rows が進む
var row := PackedFloat32Array()
var rows := 0

var _acc := 0.0
var _count := 0
var _ring := 0
var _ping_from := Vector3.ZERO
var _hit := PackedByteArray()
var _ships_heard := {}
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	row.resize(180)


func usable() -> bool:
	var s: Ship = get_ship.call() if get_ship.is_valid() else null
	return s != null and s.sub.on


## p から見た q の真方位 [rad] (北 = 0、時計回り)
static func bearing(p: Vector2, q: Vector2) -> float:
	return fposmod(atan2(q.x - p.x, -(q.y - p.y)), TAU)


static func heading_of(s: Ship) -> float:
	var f := -s.global_transform.basis.z
	return atan2(f.x, -f.z)


## その船の音が聞こえる距離 [m]
static func hearing_range(target_kn: float, target_len: float, own_kn: float) -> float:
	var src := 1500.0 + 700.0 * target_kn + 12.0 * target_len
	return src * (1.0 - 0.85 * smoothstep(4.0, 16.0, own_kn))


func ping() -> void:
	var s: Ship = get_ship.call()
	if s == null or time - ping_t < 2.0 * RANGE / SOUND:
		return
	ping_t = time
	_ping_from = s.global_position
	_ring = 0
	_hit.resize(BEARINGS)
	_hit.fill(0)
	_ships_heard.clear()
	SubSounds.play(self, "ping", -6.0)


func _physics_process(delta: float) -> void:
	if not usable():
		if not contacts.is_empty():
			contacts.clear()
			echoes.clear()
			target = 0
		return
	time += delta
	var s: Ship = get_ship.call()
	_expand_ping(s)
	_acc += delta
	if _acc >= EVERY:
		_acc -= EVERY
		_listen(s, EVERY)


func _listen(s: Ship, dt: float) -> void:
	var me := Vector2(s.global_position.x, s.global_position.z)
	var hd := heading_of(s)
	var own_kn := s.speed_knots()
	var noise := 0.08 + 0.25 * smoothstep(4.0, 16.0, own_kn)
	for i in row.size():
		row[i] = noise * _rng.randf()
	var alive := {}
	if traffic:
		for t in traffic.ships:
			var id := t.get_instance_id()
			alive[id] = true
			var d := t.pos.distance_to(me)
			var reach := hearing_range(absf(t.u) * 1.944, t.length, own_kn)
			var b := bearing(me, t.pos)
			var rel := wrapf(b - hd, -PI, PI)
			if d > reach or absf(rel) > PI - BAFFLE or (d > 600.0 and _blocked(s.global_position, t.pos)):
				continue
			var lv := clampf(1.2 - d / reach, 0.15, 1.0)
			_add_row(b, lv, 1.0 + 3.0 * (1.0 - lv))
			var c := _contact(t)
			c.brg = b + _rng.randfn(0.0, 0.006)
			c.level = lv
			c.t = time
			# 聞き続けて 2 分半ほどで、撃てるくらいまで絞り込める
			c.fix = minf(c.fix + dt / 240.0 * (0.4 + lv), 0.85)
	for id in contacts.keys():
		if not alive.has(id) or time - float(contacts[id].t) > 180.0:
			contacts.erase(id)
			if target == id:
				target = 0
		elif time - float(contacts[id].t) > 5.0:
			contacts[id].level = 0.0
			contacts[id].fix = maxf(contacts[id].fix - dt / 200.0, 0.0)
	rows += 1


func _contact(t: TrafficShip) -> Dictionary:
	var id := t.get_instance_id()
	if not contacts.has(id):
		_count += 1
		contacts[id] = {"id": id, "name": "S%d" % _count, "ship": t, "brg": 0.0, "level": 0.0, "fix": 0.0, "t": time}
	return contacts[id]


## 雑音の列に、方位 b の音を足す
func add_noise(b: float, lv: float) -> void:
	_add_row(b, lv, 1.5)


func _add_row(b: float, lv: float, wid: float) -> void:
	var c := fposmod(rad_to_deg(b), 360.0) * 0.5
	for k in range(-6, 7):
		var i := int(floor(c)) + k
		var x := (i + 0.5 - c) / wid
		var j := posmod(i, 180)
		row[j] = minf(row[j] + lv * exp(-x * x), 1.0)


## 間に陸があるか (粗く 8 点)
func _blocked(p: Vector3, q: Vector2) -> bool:
	if terrain == null:
		return false
	for i in range(1, 9):
		var f := i / 9.0
		var h: float = terrain.height_at(Vector3(lerpf(p.x, q.x, f), 0.0, lerpf(p.z, q.y, f)))
		if not is_nan(h) and h > 0.5:
			return true
	return false


## 音の輪が r まで広がった (反響が戻る時刻 = 2r / 1500)
func _expand_ping(s: Ship) -> void:
	for i in range(echoes.size() - 1, -1, -1):
		if time - float(echoes[i].t) > 14.0:
			echoes.remove_at(i)
	var r := 0.5 * (time - ping_t) * SOUND
	if r > RANGE + 200.0:
		return
	var from := Vector2(_ping_from.x, _ping_from.z)
	if traffic:
		for t in traffic.ships:
			var id := t.get_instance_id()
			var d := t.pos.distance_to(from)
			if _ships_heard.has(id) or d > r or d > RANGE:
				continue
			_ships_heard[id] = true
			if _hit.size() == BEARINGS and _hit[int(bearing(from, t.pos) / TAU * BEARINGS) % BEARINGS] == 1:
				continue   # 岸の向こう
			var ends := t.capsule()
			for k in 5:
				echoes.append({"pos": (ends[0] as Vector2).lerp(ends[1], k / 4.0), "t": time, "kind": "ship"})
			var c := _contact(t)
			c.brg = bearing(from, t.pos)
			c.fix = 1.0
			c.t = time
			SubSounds.play(self, "echo", lerpf(-8.0, -26.0, d / RANGE))
	if terrain == null:
		return
	var level := s.global_position.y - 3.0
	while _ring < RINGS and (_ring + 1) * RANGE / RINGS <= r:
		_ring += 1
		var d := _ring * RANGE / RINGS
		for i in BEARINGS:
			if _hit[i] == 1:
				continue
			var a := (i + 0.5) * TAU / BEARINGS
			var q := _ping_from + Vector3(sin(a) * d, 0.0, -cos(a) * d)
			var h: float = terrain.height_at(q)
			if not is_nan(h) and absf(h) > 0.02 and h > level:
				_hit[i] = 1
				echoes.append({"pos": Vector2(q.x, q.z), "t": time, "kind": "land"})


## 狙いの相手を順に切り替える
func next_target() -> void:
	var ids := contacts.keys()
	if ids.is_empty():
		target = 0
		return
	target = ids[(ids.find(target) + 1) % ids.size()]


func target_ship() -> TrafficShip:
	if contacts.has(target) and is_instance_valid(contacts[target].ship):
		return contacts[target].ship
	return null


## 潜望鏡で見て測った (距離・針路が分かる)
func sight(t: TrafficShip) -> void:
	var s: Ship = get_ship.call()
	var c := _contact(t)
	c.brg = bearing(Vector2(s.global_position.x, s.global_position.z), t.pos)
	c.fix = 1.0
	c.t = time
	target = c.id


## 相手の [位置, 速度] の見積もり。まだ絞り込めていなければ空
func estimate(id: int) -> Array:
	if not contacts.has(id) or not is_instance_valid(contacts[id].ship) or float(contacts[id].fix) < 0.4:
		return []
	var c: Dictionary = contacts[id]
	var t: TrafficShip = c.ship
	var s: Ship = get_ship.call()
	var me := Vector2(s.global_position.x, s.global_position.z)
	# 見積もりのずれは、絞り込むほど小さくなる (相手ごとに決まった向き)
	var err := (1.0 - float(c.fix)) * 0.5 * sin(float(id % 1000))
	return [me + (t.pos - me) * (1.0 + err), t.velocity() * (1.0 + 0.6 * err)]


func geo_rebase(sh: Geo.Shift) -> void:
	_ping_from = sh.v3(_ping_from)
	for e in echoes:
		var p := sh.v3(Vector3(e.pos.x, 0.0, e.pos.y))
		e.pos = Vector2(p.x, p.z)
