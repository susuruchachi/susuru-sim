class_name Traffic
extends Node3D
## ほかの船 (AI 船) をまとめて動かす。
## - 自船のまわり (半径 SPAWN_R) に、自船の近くを通る航路を引いて船を出し、遠ざかったら新しい船に入れ替える
## - 1 秒ごとに航法を決める: 目的地への針路と、海上衝突予防法に沿った避航 (衝突のおそれ = 最接近距離 CPA が
##   安全距離より小さく、最接近までの時間 TCPA が近い)。
##   NavRules で避ける側になったら右へ変針 (必要なら減速)。
##   保持船でも、相手が避けずに近づきすぎたら右へ避ける (協力動作)。自船も他の船と同じく相手の 1 隻として扱う
## - 陸・浅瀬を避ける: 進む先を地形の高さで調べ、陸に当たるなら当たらない針路へずらす
## - 航路: 海図 (OpenSeaMap) の実在の航路 (推薦航路・分離通航帯・航路筋) があればその上を走らせる
## - 船同士・自船との衝突: 船体を 2D のカプセルとみなし、重なったら質量に応じた力積で押し合う

signal collided(name: String, speed_kn: float)

const SPAWN_R := 5000.0
## 隻数の選択肢
const COUNTS: Array[int] = [0, 3, 6, 10, 16]
const CFG := "user://traffic.cfg"

var ocean: Ocean
## Terrain (height_at) か null
var terrain: Object
var seamarks: Seamarks
## 今の自船を返す (読み込み直すと変わるので関数で)
var get_ship: Callable
var sky: SkyTime
var count := 6
## 流氷・氷山 (無ければ null)。氷山は動かない相手として避け、氷の厚い所には船を出さない
var ice: IceField
var ships: Array[TrafficShip] = []

## 保存した自分の船 (SavedFleet が渡す): 走らせる隻数と、次の 1 隻をもらう関数 (無ければ null を返す)
var own_count := 0
var take_own: Callable
signal own_appeared(s: TrafficShip)

## 人が海図から出せる隻数と、出せる・残しておく距離 [m]
const PLACE_MAX := 12
const PLACE_R := 15000.0
const KEEP_R := 25000.0
## ついて来る船の間隔 (Formation.SPACING の倍率)
var spacing := 1.0
## 自船の自動操船が追いかけている船 (無ければ null) と、その船・自船の通った跡
var chased: TrafficShip
var chased_trail := Formation.Trail.new()
var own_trail := Formation.Trail.new()
var _own_last := Vector2.INF
var _ranks := 0
var _own_cool := 0.0

var _rng := RandomNumberGenerator.new()
var _think_t := 0.0
var _frame := 0
var _hit_cool := {}
## 出し始め・隻数を増やしたときは、見える距離にも散らばせる
var _scatter := true
## 出せる場所が見つからなかったときに次に試すまでの時間
var _spawn_cool := 0.0
## 船を走らせる実在の航路の種類 (向きのある分離通航帯の通航路は向きどおり、ほかは両方向)
const LANE_TYPES: Array[String] = ["separation_lane", "recommended_track", "fairway", "navigation_line"]


func _ready() -> void:
	_rng.randomize()
	var cf := ConfigFile.new()
	if cf.load(CFG) == OK:
		count = cf.get_value("traffic", "count", count)


func set_count(n: int) -> void:
	count = n
	_scatter = true
	var cf := ConfigFile.new()
	cf.set_value("traffic", "count", n)
	cf.save(CFG)
	_trim(false, count)


func set_own_count(n: int) -> void:
	own_count = n
	_trim(true, n)


## 保存した船 (own) か AI の船の数
func _number(own: bool) -> int:
	var n := 0
	for s in ships:
		if (s.stand != null) == own and not s.kept:
			n += 1
	return n


# ---------------------------------------------------------------- 人が出した船・指示

func placed() -> int:
	var n := 0
	for s in ships:
		if s.kept:
			n += 1
	return n


## p に船を出せない理由 (出せるなら空)
func place_error(p: Vector2, length := 100.0, draft := 4.0) -> String:
	if paused:
		return "運河の中には船を出せません"
	if placed() >= PLACE_MAX:
		return "出せる船は %d 隻までです。いらない船を片付けてください" % PLACE_MAX
	if p.distance_to(_center()) > PLACE_R:
		return "遠すぎます。自分から %d km 以内の海を選んでください" % roundi(PLACE_R / 1000.0)
	if not _water(p, draft):
		return "そこは陸か、この船には浅すぎる所です"
	var pl := _player()
	if pl and p.distance_to(_p2(pl)) < 0.5 * (pl.hull_length + length) + 20.0:
		return "自分の船に近すぎます"
	for o in ships:
		if p.distance_to(o.pos) < 0.5 * (o.length + length) + 20.0:
			return "ほかの船に近すぎます"
	return ""


## 種類 type (TrafficBuilder.TYPES) の船を p に出す。出せなければ理由を返す
func place_type(type: String, p: Vector2, order: TrafficShip.Order) -> String:
	var s := TrafficShip.new()
	s.name = "Placed_%s" % type
	s.setup(type, _rng)
	return _put(s, p, order)


## 保存した船の写しを p に出す
func place_stand(f: FleetStand, p: Vector2, order: TrafficShip.Order) -> String:
	var s := TrafficShip.new()
	s.name = "Placed_%s" % f.id
	s.setup_stand(f, ocean)
	return _put(s, p, order)


func _put(s: TrafficShip, p: Vector2, order: TrafficShip.Order) -> String:
	var err := place_error(p, s.length, s.draft)
	if err != "":
		s.free()
		return err
	s.pos = p
	# 自船と同じ向き。先が陸なら、開けている向き
	var pl := _player()
	var f := -pl.global_transform.basis.z if pl else Vector3.FORWARD
	var psi := atan2(f.x, -f.z)
	s.psi = psi
	for k in 12:
		var a := psi + ceili(k / 2.0) * deg_to_rad(30.0) * (1.0 if k % 2 == 1 else -1.0)
		if _clear(p, p + Vector2(sin(a), -cos(a)) * 2000.0, s.draft):
			s.psi = wrapf(a, -PI, PI)
			break
	s.psi_cmd = s.psi
	s.u = 0.0 if order == TrafficShip.Order.STOP else s.service_speed * 0.5
	add_child(s)
	s.place(ocean, 1.0, true)
	ships.append(s)
	command(s, order)
	return ""


## 船に指示する
func command(s: TrafficShip, order: TrafficShip.Order) -> void:
	s.kept = true
	s.order = order
	_ranks += 1
	s.rank = _ranks
	s.settled = false
	s.avoid = 0.0
	s.too_slow = false
	s.station_off = 0.0
	if order == TrafficShip.Order.FREE:
		s.route = PackedVector2Array([s.pos + s.forward() * (600.0 if s.wander else SPAWN_R)])
		s.route_i = 0


func remove_ship(s: TrafficShip) -> void:
	ships.erase(s)
	s.queue_free()


## 同じ持ち場では、自船に近い船から順に並ぶ (前の船を追い越して入ろうとしない)。一度着いたら入れ替えない (曲がるたびに替わってしまう)
func _line_up(s: TrafficShip, lead: Vector2) -> void:
	for o in ships:
		if o != s and o.order == s.order and o.rank < s.rank and not (s.settled and o.settled) and s.pos.distance_to(lead) + 0.5 * (s.length + o.length) < o.pos.distance_to(lead):
			var r := o.rank
			o.rank = s.rank
			s.rank = r


## 同じ持ち場で、s より自船に近い側に並ぶ船の分の距離
func _extra(s: TrafficShip) -> float:
	var x := 0.0
	for o in ships:
		if o != s and o.order == s.order and o.rank < s.rank:
			x += o.length + Formation.gap_back(o.length, s.length, spacing) if s.order == TrafficShip.Order.ASTERN \
				else o.beam + Formation.gap_side(o.length, s.length, spacing)
	return x


static func _spot(o: TrafficShip.Order) -> Formation.Spot:
	return {TrafficShip.Order.RIGHT: Formation.Spot.RIGHT, TrafficShip.Order.LEFT: Formation.Spot.LEFT}.get(o, Formation.Spot.ASTERN)


## 自船につく船の [針路, 速さ]
func _station(s: TrafficShip, pl: Ship) -> Array:
	var top := s.service_speed * 1.15
	var lead := NavRules.of_ship(pl)
	_line_up(s, lead.pos)
	var g := Formation.steer(NavRules.of_traffic(s), lead, own_trail, _spot(s.order), _extra(s), spacing,
		top, 0.4 * s.service_speed / s.speed_lag())
	s.station_off = g.off
	s.settled = s.settled or g.off < maxf(0.5 * s.length, 30.0)
	s.too_slow = lead.vel.length() > top
	var spd: float = g.speed
	# 前を走る仲間に近づきすぎたら待つ
	var f := s.forward()
	for o in ships:
		if o == s or not o.escorting():
			continue
		var d := o.pos - s.pos
		if d.dot(f) > 0.0 and d.dot(f) < 0.6 * (s.length + o.length) + 30.0 and absf(d.cross(f)) < 0.5 * (s.beam + o.beam) + 20.0:
			spd = minf(spd, 0.6 * o.u)
			continue
		# 持ち場へ向かう途中で仲間とぶつかりそう: 相手を前に見る船 (互いに前なら、後から並んだ船) が待つ
		var c := cpa(s.pos, s.velocity(), o.pos, o.velocity())
		if c.y > 0.0 and c.y < 120.0 and c.x < 0.4 * (s.length + o.length) + 20.0 and (o.velocity() - s.velocity()).length() > 0.7 \
				and d.dot(f) > 0.0 and (d.dot(o.forward()) > 0.0 or s.rank > o.rank):
			spd = minf(spd, 0.3 * s.service_speed)
	# 自船が曲がるときは、遅れないよう先に舵を切る
	var ahead := 0.0 if g.hold else clampf(-pl.angular_velocity.y * s.helm_lag(), -0.8, 0.8)
	return [wrapf(g.course + ahead, -PI, PI), spd]


## 自船が遠くへ移った (出発地点を変えた): ついて来ている船も持ち場へ移す
func _bring(pl: Ship) -> void:
	own_trail.pts.clear()
	var lead := NavRules.of_ship(pl)
	var f := Vector2(sin(lead.psi), -cos(lead.psi))
	var right := Vector2(-f.y, f.x)
	for s in ships:
		if not s.escorting():
			continue
		var x := _extra(s)
		var p := lead.pos - f * (0.5 * (s.length + lead.length) + Formation.gap_back(s.length, lead.length, spacing) + x)
		if s.order != TrafficShip.Order.ASTERN:
			p = lead.pos + right * (0.5 * (s.beam + lead.beam) + Formation.gap_side(s.length, lead.length, spacing) + x) * (1.0 if s.order == TrafficShip.Order.RIGHT else -1.0)
		if _water(p, s.draft):
			s.pos = p
			s.psi = lead.psi
			s.psi_cmd = lead.psi
			s.u = 0.0
			s.r = 0.0


func _follow_trails(pl: Ship) -> void:
	var p := _p2(pl)
	if _own_last != Vector2.INF and p.distance_to(_own_last) > 1000.0:
		_bring(pl)
	_own_last = p
	own_trail.add(p)
	if chased != null and (not is_instance_valid(chased) or not chased in ships):
		chased = null
	if chased:
		chased_trail.add(chased.pos)


## 自船が追いかける船を決める (null = やめる)
func chase(s: TrafficShip) -> void:
	if s != chased:
		chased_trail.pts.clear()
	chased = s
	if s:
		s.kept = true
		if s.escorting():
			command(s, TrafficShip.Order.FREE)


func _trim(own: bool, n: int) -> void:
	var over := _number(own) - n
	for i in range(ships.size() - 1, -1, -1):
		if over > 0 and (ships[i].stand != null) == own and not ships[i].kept:
			ships[i].queue_free()
			ships.remove_at(i)
			over -= 1


func _player() -> Ship:
	if get_ship.is_valid():
		return get_ship.call()
	return null


static func _p2(n: Node3D) -> Vector2:
	return Vector2(n.global_position.x, n.global_position.z)


## 見ている人 (飛行機に乗っていれば飛行機、ふだんは自船) の所。他船はこのまわりに出す
var get_viewer: Callable


func _center() -> Vector2:
	return _p2(get_viewer.call() if get_viewer.is_valid() else _player())


## 出さない (パナマ運河の中)
var paused := false


func _process(delta: float) -> void:
	var pl := _player()
	if pl == null:
		return
	if sky:
		TrafficLights.set_on(1.0 - smoothstep(-4.0, 2.0, sky.sun_elevation_deg()))
	# 運河の閘門・湖では他船を出さない (海の船は高さの違う水面に浮いている)
	if paused:
		for s in ships:
			s.queue_free()
		ships.clear()
		return
	delta = minf(delta, 0.1)
	var center := _center()
	_follow_trails(pl)
	# 足りない分を出す (1 コマに 1 隻まで)。最初は見えるところにも散らばせる
	_spawn_cool -= delta
	if _number(false) < count:
		if _spawn_cool <= 0.0 and not Flight.rush and TimeWarp.now < 8.0:
			_spawn(center, _scatter)
	else:
		_scatter = false
	_own_cool -= delta
	if _own_cool <= 0.0 and own_count > 0 and not Flight.rush and TimeWarp.now < 8.0:
		_own_cool = 1.0
		if _number(true) < own_count:
			_spawn_own(center)
	_frame += 1
	# 遠ざかった・着いた船は入れ替える
	for s in ships.duplicate():
		if s.arrived or s.pos.distance_to(center) > (KEEP_R if s.kept else SPAWN_R * 1.25) and s != chased:
			ships.erase(s)
			s.queue_free()
	var dt := delta * TimeWarp.now
	_think_t -= dt
	if _think_t <= 0.0:
		_think_t = 1.0
		for s in ships:
			_think(s, pl)
	var i := 0
	for s in ships:
		var n := clampi(ceili(dt / 0.5), 1, 20)
		for k in n:
			s.step(dt / n)
		# 海面の高さは 1 隻あたり 4 コマに 1 回 (遠い船は 12 コマに 1 回) だけ測る
		var every := 4 if s.pos.distance_squared_to(center) < 2000.0 * 2000.0 else 12
		s.place(ocean, delta, (_frame + i) % every == 0)
		i += 1
	_collide(pl, delta)
	for k in _hit_cool.keys():
		_hit_cool[k] -= delta
		if _hit_cool[k] <= 0.0:
			_hit_cool.erase(k)


var _own_next: FleetStand


## 保存した船を 1 隻出す。出せる場所が無ければ、同じ船で少し待ってからまた試す
func _spawn_own(center: Vector2) -> void:
	if _own_next == null and take_own.is_valid():
		_own_next = take_own.call()
	if _own_next == null:
		return
	var s := TrafficShip.new()
	s.name = "Own_%s" % _own_next.id
	s.setup_stand(_own_next, ocean)
	if _place_new(s, center, true):
		_own_next = null
		own_appeared.emit(s)
	else:
		_own_cool = 5.0


## 船を 1 隻出す。scatter なら航路の途中 (自船から見える距離) に置く。
## 実在の航路が近くにあればその上に、無ければ海の上だけを通る直線の航路に出す
func _spawn(center: Vector2, scatter: bool) -> void:
	var types := ["container", "container", "tanker", "bulk", "bulk", "ferry", "coaster", "coaster", "fishing", "fishing", "tug", "warship"]
	var t: String = types[_rng.randi() % types.size()]
	var s := TrafficShip.new()
	s.name = "Traffic_%s" % t
	s.setup(t, _rng)
	_place_new(s, center, scatter)


## 作った船 s を航路に置く。置けなければ消して false
func _place_new(s: TrafficShip, center: Vector2, scatter: bool) -> bool:
	var ok := false
	if not s.wander and _rng.randf() < 0.85:
		ok = _spawn_on_lane(s, center, scatter)
	for attempt in 16:
		if ok:
			break
		var psi := _rng.randf() * TAU
		var fwd := Vector2(sin(psi), -cos(psi))
		var side := Vector2(-fwd.y, fwd.x)
		var off := _rng.randf_range(-1800.0, 1800.0)
		if s.wander:
			var c := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(800.0, 3000.0 if scatter else SPAWN_R * 0.9)
			s.pos = c
			s.route = PackedVector2Array([c + Vector2.from_angle(_rng.randf() * TAU) * 600.0])
			ok = _spot_ok(s, c) and _clear(c, s.route[0], s.draft)
		else:
			var a := center + side * off - fwd * SPAWN_R
			var b := center + side * off + fwd * SPAWN_R
			s.pos = a.lerp(b, _rng.randf_range(0.15, 0.85)) if scatter else a
			s.route = PackedVector2Array([b])
			# 航路の全部が海の上のときだけ
			ok = _spot_ok(s, s.pos) and _clear(s.pos, b, s.draft)
	if not ok:
		# 陸ばかりの所: 少し待ってからまた試す
		s.free()
		_spawn_cool = 1.0
		return false
	var to := s.route[0] - s.pos
	s.psi = atan2(to.x, -to.y)
	s.psi_cmd = s.psi
	s.u_cmd = s.service_speed * (0.5 if s.wander else 1.0)
	s.u = s.u_cmd
	add_child(s)
	s.place(ocean, 1.0, true)
	ships.append(s)
	return true


## 出してよい場所か: 自船・他の船から離れていて、地形が読めていて海 (十分深い)
func _spot_ok(s: TrafficShip, p: Vector2) -> bool:
	if ice and ice.now.x > 0.3:
		return false
	var near := maxf(700.0, 4.0 * s.length) if s.stand else 700.0
	if p.distance_to(_center()) < near or p.distance_to(_p2(_player())) < near:
		return false
	for o in ships:
		if p.distance_to(o.pos) < 3.0 * (s.length + o.length):
			return false
	if terrain != null and is_nan(terrain.height_at(Vector3(p.x, 0.0, p.y))):
		return false
	return _water(p, s.draft)


## 海の上で、船が通れる深さか。地形がまだ無い所は通れるとみなす。
## 地理院の海 (0 m) は深さがわからないので通れる、海底の深さがわかる所は喫水 + 余裕より深いこと
func _water(p: Vector2, draft: float) -> bool:
	if terrain == null:
		return true
	var h: float = terrain.height_at(Vector3(p.x, 0.0, p.y))
	if is_nan(h):
		return true
	if h > 0.0:
		return false
	return h > -1.0 or -h > draft * 1.2 + 1.0


## a から b まで海の上だけを通れるか (step m ごとに調べる)
func _clear(a: Vector2, b: Vector2, draft: float, step := 60.0) -> bool:
	var n := int(ceil(a.distance_to(b) / step))
	for i in range(1, n + 1):
		if not _water(a.lerp(b, float(i) / n), draft):
			return false
	return true


## 実在の航路の上に出す。近くに航路が無ければ false
func _spawn_on_lane(s: TrafficShip, center: Vector2, scatter: bool) -> bool:
	if seamarks == null:
		return false
	var lanes: Array = []
	for r in seamarks.all_marks()[1]:
		var pts: PackedVector2Array = r.pts
		# 閉じた線は航路の範囲 (面) なので走らせない
		if r.type in LANE_TYPES and pts[0].distance_to(pts[-1]) > 1.0:
			lanes.append(r)
	if lanes.is_empty():
		return false
	# 航路を 200 m ごとに区切り、自船からの距離が合う点を集める
	var cands: Array = []
	var r_in := 700.0 if scatter else SPAWN_R * 0.75
	for li in lanes.size():
		var pts: PackedVector2Array = lanes[li].pts
		for i in pts.size() - 1:
			var n := maxi(int(pts[i].distance_to(pts[i + 1]) / 200.0), 1)
			for k in n:
				var p := pts[i].lerp(pts[i + 1], float(k) / n)
				var d := p.distance_to(center)
				if d > r_in and d < SPAWN_R:
					cands.append([li, i, p])
	for attempt in 8:
		if cands.is_empty():
			return false
		var c: Array = cands[_rng.randi() % cands.size()]
		var lane: Dictionary = lanes[c[0]]
		var pts: PackedVector2Array = lane.pts
		var seg: int = c[1]
		var p: Vector2 = c[2]
		# 進む向き: 通航路は線の向き、ほかはどちらでも。端から出すときは自船の方へ向かう向き
		var fwd: bool = lane.type == "separation_lane" or _rng.randf() < 0.5
		if not scatter and lane.type != "separation_lane":
			var nxt := pts[seg + 1]
			fwd = nxt.distance_to(center) < p.distance_to(center)
		var route := PackedVector2Array()
		if fwd:
			route = pts.slice(seg + 1)
		else:
			route = pts.slice(0, seg + 1)
			route.reverse()
		# 両方向の航路は右側通行 (進む向きの右へずらす)。分離通航帯の中でも少しばらつかせる
		var off := _rng.randf_range(80.0, 300.0) if lane.type != "separation_lane" else _rng.randf_range(-250.0, 250.0)
		route = _offset(PackedVector2Array([p]) + route, off)
		var start := route[0]
		route = route.slice(1)
		# 航路の終わりの先も同じ向きにしばらく進む (急に消えないように)
		var last := route[-1]
		var prev := route[-2] if route.size() >= 2 else start
		route.append(last + (last - prev).normalized() * SPAWN_R * 1.5)
		if _spot_ok(s, start) and _clear(start, route[0], s.draft):
			s.pos = start
			s.route = route
			return true
	return false


## 線を右へ off [m] ずらす (各点で前後の向きの右)
static func _offset(pts: PackedVector2Array, off: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in pts.size():
		var d := pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]
		var n := Vector2(-d.y, d.x).normalized()
		out.append(pts[i] + n * off)
	return out


## me から見た相手の船 (自船も含む)
func _others(me: TrafficShip, pl: Ship) -> Array[NavRules.Vessel]:
	var out: Array[NavRules.Vessel] = []
	for o in ships:
		# 自船につく仲間どうしは、持ち場で間隔を取る
		if o != me and not (me.escorting() and o.escorting()):
			out.append(NavRules.of_traffic(o))
	# ついて行く相手・ついて来る相手とは、避け合わない
	if not pl.sub.under() and not me.escorting() and me != chased:
		out.append(NavRules.of_ship(pl))   # 潜っている潜水艦は見えない
	if ice:
		out.append_array(ice.vessels(me.pos))
	return out


## ほかの船 (自船の自動操船が見る)。自船につく船は向こうが間隔を取り、追いかけている船との間隔は Formation で決めるので除く
func vessels() -> Array[NavRules.Vessel]:
	var out: Array[NavRules.Vessel] = []
	for o in ships:
		if not o.escorting() and o != chased:
			out.append(NavRules.of_traffic(o))
	if ice:
		out.append_array(ice.vessels(_p2(_player())))
	return out


## 最接近: [CPA (m), TCPA (秒)]
static func cpa(p: Vector2, v: Vector2, q: Vector2, w: Vector2) -> Vector2:
	var d := q - p
	var rv := w - v
	var vv := rv.length_squared()
	var t := 0.0 if vv < 1e-6 else -d.dot(rv) / vv
	return Vector2((d + rv * maxf(t, 0.0)).length(), t)


## 安全に離す距離 [m]
static func safe_dist(la: float, lb: float) -> float:
	return clampf(2.5 * maxf(la, lb), 120.0, 900.0)


func _think(s: TrafficShip, pl: Ship) -> void:
	if s.arrived:
		return
	if s.order == TrafficShip.Order.STOP:
		s.psi_cmd = s.psi
		s.u_cmd = -0.3 * s.service_speed if s.u > 0.5 else 0.0
		return
	var base := 0.0
	var spd := 0.0
	if s.escorting():
		var g := _station(s, pl)
		base = g[0]
		spd = g[1]
	else:
		base = _to_goal(s)
		if s.arrived:
			return
		spd = s.service_speed * (0.5 if s.wander else 1.0)
	_steer_clear(s, pl, base, spd)
	if s.escorting():
		# 持ち場を保てるよう、速さのずれを 15 秒で詰めるだけの力を出す (止まりたいときは後進)
		s.u_cmd = clampf(s.u + s.speed_lag() * (s.u_cmd - s.u) / 15.0, -0.4 * s.service_speed, 1.15 * s.service_speed)


## 目的地 (航路の次の点) への針路。着いたら arrived
func _to_goal(s: TrafficShip) -> float:
	var goal := s.route[s.route_i]
	# 避けていて通り過ぎた点 (次の区間の向きで見て後ろ) は飛ばす
	var passed := false
	if not s.wander and s.route_i + 1 < s.route.size():
		passed = (s.pos - goal).dot(s.route[s.route_i + 1] - goal) > 0.0
	if passed or s.pos.distance_to(goal) < maxf(2.0 * s.length, 100.0):
		if s.wander:
			s.route[0] = s.pos + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(300.0, 900.0)
			goal = s.route[0]
		else:
			s.route_i += 1
			if s.route_i >= s.route.size():
				if not s.kept:
					s.arrived = true
					return 0.0
				# 人が出した船は消さずに、同じ向きへ走り続ける
				s.route.append(s.pos + s.forward() * SPAWN_R)
			goal = s.route[s.route_i]
	var to := goal - s.pos
	return atan2(to.x, -to.y)


## 針路 base・速さ spd から、ほかの船と陸・浅瀬をよけた指令を決める
func _steer_clear(s: TrafficShip, pl: Ship, base: float, spd: float) -> void:
	var horizon := clampf(12.0 * s.length / maxf(s.service_speed, 1.0), 300.0, 900.0)
	var risky: Array[NavRules.Vessel] = []
	var must_act := false
	var me := NavRules.of_traffic(s)
	var others := _others(s, pl)
	var water := NarrowWater.new(terrain, s.draft)
	for o in others:
		var c := cpa(s.pos, s.velocity(), o.pos, o.vel)
		# 避けている間は余裕を持って判断する (危険が去る前に戻り始めない)
		var safe := safe_dist(s.length, o.length) * (1.3 if s.avoid > 0.0 else 1.0)
		if c.y <= 0.0 or c.y > horizon or c.x >= safe or _separated(s, water, o, c.y):
			continue
		risky.append(o)
		var late := c.y < clampf(4.0 * s.length / maxf(s.u, 1.0), 60.0, 240.0) and c.x < 0.6 * safe
		if late or NavRules.duty(me, o).give_way:
			must_act = true
	var want := 0.0
	var narrow := _narrow(s, me, others, risky, water, base)
	if not narrow.is_empty():
		# 狭い水路: 大きく曲がらず、寄ってすれ違うか前の船に続く
		want = narrow[0]
		spd = minf(spd, narrow[1])
	elif must_act:
		# 右へ何度ずらせば、どの相手とも安全距離をとれるか (小さい順に試す)
		want = deg_to_rad(90.0)
		for deg in [10.0, 20.0, 30.0, 45.0, 60.0, 75.0, 90.0]:
			var a := deg_to_rad(deg)
			# 前より小さく戻すときは余裕を持たせる (行ったり来たりしない)
			# (舵が効くまでの遅れと、相手も動くぶんの余裕を足す)
			var margin := 1.5 if a < s.avoid else 1.3
			var v := Vector2(sin(base + a), -cos(base + a)) * maxf(s.u, 1.0)
			var good := true
			for o in risky:
				var c := cpa(s.pos, v, o.pos, o.vel)
				if c.y > 0.0 and c.x < safe_dist(s.length, o.length) * margin:
					good = false
					break
			if good:
				want = a
				break
		if want >= deg_to_rad(89.0):
			spd *= 0.4
	elif s.avoid > 0.0:
		# 少しずつ元の針路へ戻す。戻した針路でも相手と十分離れるときだけ (相手の前へ戻って行かない)
		want = s.avoid
		var a := maxf(s.avoid - deg_to_rad(2.0), 0.0)
		var v := Vector2(sin(base + a), -cos(base + a)) * maxf(s.u, 1.0)
		var good := true
		for o in others:
			var c := cpa(s.pos, v, o.pos, o.vel)
			if c.y > 0.0 and c.y < horizon and not _separated(s, water, o, c.y) and c.x < safe_dist(s.length, o.length) * 1.5:
				good = false
				break
		if good:
			want = a
	s.avoid = maxf(want, 0.0)
	var head := wrapf(base + want, -PI, PI)
	# 陸・浅瀬を避ける: 先が陸なら、陸に当たらない一番近い針路へ (同じなら右へ)
	var ahead := clampf(maxf(s.u, 2.0) * 150.0, maxf(6.0 * s.length, 400.0), 1500.0)
	if s.escorting():
		ahead = clampf(s.u * 40.0, 1.5 * s.length, 600.0)   # 自船の通れた所を行くので、近くだけ
	if not narrow.is_empty():
		ahead = maxf(2.0 * s.length, 60.0)   # 寄る動きを、遠くの岸のために打ち消さない
	if not _clear(s.pos, s.pos + Vector2(sin(head), -cos(head)) * ahead, s.draft, 20.0 if not narrow.is_empty() else 60.0):
		var found := false
		# 川の曲がり角などで遠くまで見通せる向きが無ければ、近くだけ見て前へ抜けられる向きを探す
		var near := maxf(3.0 * s.length, 80.0)
		for reach in [ahead, near]:
			for deg in [0.0, 15.0, 30.0, 45.0, 60.0, 80.0, 100.0, 125.0, 150.0, 180.0]:
				if found or (deg > 100.0 and reach == ahead and near < ahead):
					break
				for sgn in [1.0, -1.0]:
					var h2: float = head + sgn * deg_to_rad(deg)
					if _clear(s.pos, s.pos + Vector2(sin(h2), -cos(h2)) * reach, s.draft, 20.0):
						head = wrapf(h2, -PI, PI)
						found = true
						break
		# 曲がる間に陸へ近づくので減速。どこも陸ならほぼ止まって向きを変える
		spd *= 0.6 if found else 0.15
		if not found:
			head = wrapf(s.psi + PI * 0.5, -PI, PI)
		# 漁船は行き先を海の方へ選び直す
		if s.wander and not s.escorting():
			s.route[0] = s.pos + Vector2(sin(head), -cos(head)) * 600.0
	s.psi_cmd = head
	s.u_cmd = spd


## 相手と陸で隔てられているか (隣の川の船など)。t: 一番近づくまでの時間。3 回に 1 回だけ調べ直す
func _separated(s: TrafficShip, water: NarrowWater, o: NavRules.Vessel, t: float) -> bool:
	if terrain == null:
		return false
	var c: Array = s.sep.get(o.id, [0, false])
	if c[0] <= 0:
		if s.sep.size() > 40:
			s.sep.clear()
		c = [3, water.separated(s.pos, o.pos, s.pos + s.velocity() * t, o.pos + o.vel * t)]
	c[0] -= 1
	s.sep[o.id] = c
	return c[1]


## 狭い水路での動き [針路のずらし (rad), 速さの上限]。広い所か、相手がいなければ空。
## 行き合う船とは、危険になる前から右側へ寄っておき、止まらずにすれ違う
func _narrow(s: TrafficShip, me: NavRules.Vessel, others: Array[NavRules.Vessel], risky: Array[NavRules.Vessel],
		water: NarrowWater, base: float) -> Array:
	if terrain == null:
		return []
	var dir := Vector2(sin(base), -cos(base))
	var main: NavRules.Vessel = null
	for o in others:
		var d := o.pos - s.pos
		# 前にいて 2 分以内に出会う船のうち、一番近いもの
		if d.dot(dir) < -0.5 * (s.length + o.length) or d.length() > 1.5 * (s.length + o.length) + 120.0 * maxf((me.vel - o.vel).length(), 1.0):
			continue
		if (main == null or d.length() < main.pos.distance_to(s.pos)) and not _separated(s, water, o, maxf(cpa(s.pos, me.vel, o.pos, o.vel).y, 0.0)):
			main = o
	if main == null:
		s.pass_side = 0
		return []
	# 寄っている間は次の点へ戻ろうとせず、道の区間の向きに沿う
	if s.route_i > 0 and not s.wander:
		var leg := s.route[s.route_i] - s.route[s.route_i - 1]
		if leg.length() > 1.0 and absf(leg.angle_to(dir)) < deg_to_rad(60.0):
			dir = leg.normalized()
	var w := water.width(s.pos, dir, 1.5 * s.length + 30.0)
	if w.x + w.y >= NarrowWater.WIDE:
		return []
	var spd := s.service_speed
	var stopped_o := main.vel.length() < 0.7
	var flow := NarrowWater.flow(dir, main)
	if flow == 0 and not stopped_o:
		# 横切る船: 避ける側なら減速して先に通す
		return [0.0, spd * 0.25] if main in risky and NavRules.duty(me, main).give_way else []
	if flow == 1 and not stopped_o:
		# 前の船に続く
		return [0.0, maxf(main.vel.length(), 0.25 * spd) if main.pos.distance_to(s.pos) < 3.0 * s.length + main.length else spd]
	var meeting := flow == -1 and not stopped_o
	if meeting and s.pass_side == 0:
		s.pass_side = NarrowWater.meet_side(me, main)
	var lat := NarrowWater.lateral(me, main, w, dir, flow == -1, s.pass_side)
	if not meeting:
		s.pass_side = 1 if (main.pos - s.pos).dot(Vector2(-dir.y, dir.x)) < lat else -1
	return [wrapf(atan2(dir.x, -dir.y) - base + NarrowWater.lateral_angle(lat, s.length), -PI, PI), spd * 0.6]


## 船同士・自船との衝突
func _collide(pl: Ship, dt: float) -> void:
	var n := ships.size()
	for i in n:
		var a := ships[i]
		for j in range(i + 1, n):
			var b := ships[j]
			if _under(a) or _under(b):
				continue
			if a.pos.distance_to(b.pos) > 0.5 * (a.length + b.length):
				continue
			var ca := a.capsule()
			var cb := b.capsule()
			var hit := _capsule_hit(ca, cb)
			if hit.is_empty():
				continue
			var nrm: Vector2 = hit[0]
			var pen: float = hit[1]
			var vn := (b.velocity() - a.velocity()).dot(nrm)
			var ma := a.mass
			var mb := b.mass
			if vn < 0.0:
				var j_imp := -1.1 * vn / (1.0 / ma + 1.0 / mb)
				a.drift -= nrm * j_imp / ma
				b.drift += nrm * j_imp / mb
				_report(a, b, -vn)
				_crush(a, b, hit[2], vn, ma, mb)
			a.pos -= nrm * pen * mb / (ma + mb)
			b.pos += nrm * pen * ma / (ma + mb)
	# 自船 (深く潜っていればほかの船の下を通る)
	var deck := pl.sub.depth - pl.hull_freeboard if pl.sub.on else -INF
	var pp := _p2(pl)
	var pf3 := -pl.global_transform.basis.z
	var pf := Vector2(pf3.x, pf3.z).normalized()
	var pl_len := pl.spec.length_overall if pl.spec else pl.hull_length
	var hh := pf * maxf(0.5 * pl_len - 0.5 * pl.hull_beam, 0.0)
	var cp := [pp + hh, pp - hh, 0.5 * pl.hull_beam]
	if pl.flooding.sunk:
		return
	for s in ships:
		if _under(s):
			continue
		if s.pos.distance_to(pp) > 0.5 * (s.length + pl_len) + 5.0 or deck > s.draft:
			continue
		var hit := _capsule_hit(cp, s.capsule())
		if hit.is_empty():
			continue
		var nrm: Vector2 = hit[0]
		var pen: float = hit[1]
		var contact: Vector2 = hit[2]
		var lv := pl.linear_velocity
		# 当たった点での自船の速度 (回頭の分も)
		var rel3 := Vector3(contact.x, pl.global_position.y, contact.y) - pl.global_position
		var pv3 := lv + pl.angular_velocity.cross(rel3)
		var vn := (s.velocity() - Vector2(pv3.x, pv3.z)).dot(nrm)
		var mp := pl.mass
		var ms := s.mass
		var j_imp := 0.0
		if vn < 0.0:
			j_imp = -1.1 * vn / (1.0 / mp + 1.0 / ms)
			s.drift += nrm * j_imp / ms
			s.stopped = 90.0
			_report(null, s, -vn)
			_crush(pl, s, contact, vn, mp, ms)
		# 重なりを解く: 相手の船はずらし、自船は離れる向きへ押す (急に位置を変えると物理が乱れるので)
		s.pos += nrm * pen * mp / (mp + ms)
		j_imp += mp * ms / (mp + ms) * minf(pen * 0.2 / maxf(dt, 0.01), 0.5)
		pl.apply_impulse(Vector3(-nrm.x, 0.0, -nrm.y) * j_imp, rel3)


static func _under(s: TrafficShip) -> bool:
	return s.damage != null and s.damage.sinkage > s.freeboard + s.draft


## 衝突で船体がつぶれる: 失われる運動エネルギーを半分ずつ
func _crush(a: Node3D, b: Node3D, at: Vector2, vn: float, ma: float, mb: float) -> void:
	var e := 0.25 * vn * vn * ma * mb / (ma + mb)
	var p := Vector3(at.x, 0.0, at.y)
	a.apply_collision(p, e)
	b.apply_collision(p, e)


func _report(a: TrafficShip, b: TrafficShip, speed: float) -> void:
	if a != null or speed < 0.2:
		return
	if _hit_cool.has(b):
		return
	_hit_cool[b] = 10.0
	collided.emit(b.type_name, speed * 1.943844)


## 2 つのカプセル [a, b, 半径] が重なっていれば [法線 (1 → 2), 重なりの深さ, 当たった点]、無ければ []
static func _capsule_hit(c1: Array, c2: Array) -> Array:
	var cl := _closest(c1[0], c1[1], c2[0], c2[1])
	var p: Vector2 = cl[0]
	var q: Vector2 = cl[1]
	var d := p.distance_to(q)
	var rr: float = c1[2] + c2[2]
	if d >= rr:
		return []
	var nrm := (q - p) / d if d > 1e-4 else Vector2.RIGHT
	return [nrm, rr - d, p + nrm * float(c1[2])]


## 線分 p1-q1 と p2-q2 の最も近い点の組
static func _closest(p1: Vector2, q1: Vector2, p2: Vector2, q2: Vector2) -> Array:
	var d1 := q1 - p1
	var d2 := q2 - p2
	var r := p1 - p2
	var a := d1.dot(d1)
	var e := d2.dot(d2)
	var f := d2.dot(r)
	var s := 0.0
	var t := 0.0
	if a <= 1e-6 and e <= 1e-6:
		return [p1, p2]
	if a <= 1e-6:
		t = clampf(f / e, 0.0, 1.0)
	else:
		var c := d1.dot(r)
		if e <= 1e-6:
			s = clampf(-c / a, 0.0, 1.0)
		else:
			var b := d1.dot(d2)
			var den := a * e - b * b
			s = clampf((b * f - c * e) / den, 0.0, 1.0) if den > 1e-6 else 0.0
			t = (b * s + f) / e
			if t < 0.0:
				t = 0.0
				s = clampf(-c / a, 0.0, 1.0)
			elif t > 1.0:
				t = 1.0
				s = clampf((b - c) / a, 0.0, 1.0)
	return [p1 + d1 * s, p2 + d2 * t]


## 自船にいちばん近い船と、その距離・最接近 (HUD 用)
func nearest_info() -> Dictionary:
	var pl := _player()
	if pl == null or ships.is_empty():
		return {}
	var pp := _p2(pl)
	var best: TrafficShip = null
	for s in ships:
		if best == null or s.pos.distance_squared_to(pp) < best.pos.distance_squared_to(pp):
			best = s
	var lv := pl.linear_velocity
	var c := cpa(pp, Vector2(lv.x, lv.z), best.pos, best.velocity())
	return {"name": best.type_name, "dist": best.pos.distance_to(pp), "cpa": c.x, "tcpa": c.y}


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	own_trail.pts = sh.arr(own_trail.pts)
	chased_trail.pts = sh.arr(chased_trail.pts)
	if _own_last != Vector2.INF:
		_own_last = sh.v2(_own_last)
	for s in ships:
		s.pos = sh.v2(s.pos)
		s.route = sh.arr(s.route)
		sh.move(s)
