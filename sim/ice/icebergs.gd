class_name Icebergs
extends Node3D
## 氷山を海に置く。地図のタイルごとに、海域と季節の数 (SeaIce.bergs) から乱数で決めるので、同じ所・同じ日なら同じ氷山がある。
## 大きさは観測の分布に近づけ (小さいものが多い)、喫水は長さから (3.8 L^0.63: カナダ東岸の観測の回帰式)。
## 大きな氷山のまわりには、レーダーに映りにくい小さな氷のかけらも漂う。

const ZOOM := 12
const RANGE := 14000.0
const MAX := 60
const CLASS_HULL := {"none": 0.35, "ia": 0.2, "pc3": 0.1}

var terrain: Object
var bergs: Array[Iceberg] = []
var _tiles := {}          # タイル → 出したか
var _day := -1.0
var _density_on := 0.0
var _t := 0.0
var _scan_t := 0.0
var _queue: Array[Vector2i] = []


func clear() -> void:
	for b in bergs:
		b.queue_free()
	bergs.clear()
	_tiles.clear()
	_queue.clear()


## density.call(lat, lon) -> 1000 km² あたりの数。at: 見ている所
func update(at: Vector3, day: float, density: Callable, dt: float) -> void:
	_t += dt
	for b in bergs:
		if b.vel != Vector2.ZERO:
			b.pos += b.vel * dt
			b.vel *= exp(-dt / 12.0)
			if b.vel.length_squared() < 1e-5:
				b.vel = Vector2.ZERO
		if b.small or b.vel != Vector2.ZERO:
			b.place(_t)
	if day != _day:
		_day = day
		clear()
	_scan_t -= dt
	if _scan_t <= 0.0:
		_scan_t = 2.0
		_scan(at)
	# 1 コマに 2 タイルずつ
	for i in mini(_queue.size(), 2):
		_fill(_queue.pop_front(), density, at)


func _scan(at: Vector3) -> void:
	var c := Geo.tile_at(ZOOM, at)
	var ts := Geo.tile_size(ZOOM)
	var n := ceili(RANGE / ts)
	var want := {}
	var fresh: Array = []
	for y in range(int(c.y) - n, int(c.y) + n + 1):
		for x in range(int(c.x) - n, int(c.x) + n + 1):
			var d := Vector2(x + 0.5 - c.x, y + 0.5 - c.y).length() * ts
			if d < RANGE:
				var k := Vector2i(posmod(x, 1 << ZOOM), y)
				want[k] = true
				if not _tiles.has(k) and not k in _queue:
					fresh.append([d, k])
	fresh.sort_custom(func(a, b): return a[0] < b[0])
	for f in fresh:
		_queue.append(f[1])
	for k in _tiles.keys():
		if not want.has(k):
			_tiles.erase(k)
	for b: Iceberg in bergs.duplicate():
		if not want.has(Vector2i(b.key.x, b.key.y)):
			_drop(b)
		elif terrain and not b.has_meta("ok"):
			# 地形があとから読み込まれて、陸の上だったと分かったもの
			var h: float = terrain.height_at(Vector3(b.pos.x, 0.0, b.pos.y))
			if h > -0.02 and absf(h) > 0.001:
				_drop(b)
			elif not is_nan(h):
				b.set_meta("ok", true)


func _drop(b: Iceberg) -> void:
	bergs.erase(b)
	b.queue_free()


func _fill(k: Vector2i, density: Callable, at: Vector3) -> void:
	_tiles[k] = true
	var o := Geo.tile_origin(ZOOM, k.x, k.y)
	var ts := Geo.tile_size(ZOOM)
	var mid := o + Vector3(0.5 * ts, 0.0, 0.5 * ts)
	var ll := Geo.to_latlon(mid)
	var dens: float = density.call(ll.x, ll.y)
	if dens <= 0.0:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(k.x, k.y, 77))
	var n := int(dens * ts * ts / 1.0e9 + rng.randf())
	for i in n:
		if bergs.size() >= MAX:
			return
		_spawn(k, i, Vector2(o.x + rng.randf() * ts, o.z + rng.randf() * ts), ll.x < 0.0, rng, at)


func _spawn(k: Vector2i, i: int, p: Vector2, south: bool, rng: RandomNumberGenerator, at: Vector3) -> void:
	var q := rng.randf()
	var tab := rng.randf() < (0.55 if south else 0.12)
	var l := rng.randf_range(15.0, 60.0)
	if q > 0.45:
		l = rng.randf_range(60.0, 120.0)
	if q > 0.8:
		l = rng.randf_range(120.0, 220.0)
	if q > 0.97:
		l = rng.randf_range(220.0, 400.0)
	if tab and south:
		l = exp(rng.randf_range(log(150.0), log(1500.0)))
	# 船のすぐそばには出さない
	if p.distance_to(Vector2(at.x, at.z)) < 0.5 * l + 500.0:
		return
	var h := clampf(l * 0.12, 5.0, 38.0) if tab else minf(0.5 * pow(l, 0.9) * rng.randf_range(0.7, 1.15), 75.0)
	var d := minf(3.78 * pow(l, 0.63), 5.0 * h) if tab else 3.78 * pow(l, 0.63)
	var b := _add(k, rng.randi_range(0, 2) if tab else rng.randi_range(3, 9), l, h, minf(d, 300.0), p, rng, i)
	if b == null:
		return
	# まわりに散った小さなかけら
	for j in rng.randi_range(1, 3):
		var s := rng.randf_range(4.0, 14.0)
		var a := rng.randf() * TAU
		_add(k, rng.randi_range(3, 9), s, s * 0.22, s * 0.8, p + Vector2.from_angle(a) * (0.6 * l + rng.randf_range(20.0, 350.0)), rng, i)


func _add(k: Vector2i, shape: int, l: float, h: float, d: float, p: Vector2, rng: RandomNumberGenerator, i: int) -> Iceberg:
	var head := rng.randf() * TAU
	var wide := rng.randf_range(0.55, 0.95)
	if bergs.size() >= MAX:
		return null
	if terrain:
		var g: float = terrain.height_at(Vector3(p.x, 0.0, p.y))
		if g > -0.02 and absf(g) > 0.001:
			return null
	Iceberg.build_shapes()
	var b := Iceberg.new()
	b.key = Vector3i(k.x, k.y, i)
	b.setup(shape, l, h, d, p, head, wide)
	b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if l > 15.0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(b)
	# 数 m のかけらは波にまぎれてレーダーに映らない
	if l > 8.0:
		b.add_to_group("radar_target")
	bergs.append(b)
	return b


## 自動操船・ほかの船が避ける相手として。近いものから 8 つまで
func vessels(at: Vector2, reach := 7000.0) -> Array[NavRules.Vessel]:
	var list: Array = []
	for b in bergs:
		var d := b.pos.distance_to(at)
		if b.length > 8.0 and d < reach:
			list.append([d, b])
	list.sort_custom(func(a, b): return a[0] < b[0])
	var out: Array[NavRules.Vessel] = []
	for q in list.slice(0, 8):
		var b: Iceberg = q[1]
		var v := NavRules.Vessel.new()
		v.id = b.get_instance_id()
		v.name = "氷山"
		v.pos = b.pos
		v.length = 1.3 * b.length      # 水の下の張り出しの分も
		v.beam = 1.3 * b.length
		v.cls = "ice"
		out.append(v)
	return out


signal struck(knots: float, small: bool)

## 物理の刻みごと: 船との当たり
func apply(ship: Ship, line: HullLine, dt: float) -> void:
	var at := Vector2(ship.global_position.x, ship.global_position.z)
	var half := 0.5 * (line.z1 - line.z0)
	for b in bergs:
		b.hit_t -= dt
		if b.pos.distance_squared_to(at) > pow(half * 1.2 + 0.9 * b.length + 5.0, 2.0):
			continue
		if b.small:
			_bump(ship, line, b)
		else:
			_crash(ship, line, b, dt)


## 大きな氷山: 船体の横腹 (水線・その下・船底の近く) の点を調べ、座礁と同じ力で押し返す。こすった所は裂ける
func _crash(ship: Ship, line: HullLine, b: Iceberg, dt: float) -> void:
	var xf := ship.global_transform
	var com := xf * ship.center_of_mass
	var g := ship.grounding
	var m := ship.mass
	var k := m * pow(TAU * ShipGrounding.FREQ, 2.0) / ShipGrounding.N_SHARE
	var c := 2.0 * ShipGrounding.ZETA * sqrt(k * m / ShipGrounding.N_SHARE)
	var keel := -ship.hull_depth
	var before := ship.linear_velocity
	var total := Vector3.ZERO
	var hit := false
	for i in HullLine.N + 1:
		var z := lerpf(line.z0, line.z1, float(i) / HullLine.N)
		var w := line.at(z)
		for lv: Vector2 in [Vector2(0.0, 1.0), Vector2(0.45, 0.97), Vector2(0.85, 0.75)]:
			var y := lerpf(ship.design_waterline, keel, lv.x)
			for side in ([1.0] if w < 0.3 else [1.0, -1.0]):
				var l := Vector3(side * w * lv.y, y, z)
				var p := xf * l
				if p.y > b.height:
					continue
				var t := b.contact(p)
				if t.is_empty():
					continue
				hit = true
				total += g.push(_nearest(g.points, l), ship, p, t[0], minf(t[1], ShipGrounding.MAX_PEN), com, k, c, dt)
	if not hit:
		return
	b.vel -= Vector2(total.x, total.z) * dt / b.mass
	if b.hit_t <= 0.0:
		struck.emit(before.length() * 1.943844, false)
	b.hit_t = 8.0


static func _nearest(pts: PackedVector3Array, l: Vector3) -> int:
	var best := 0
	var d := INF
	for i in pts.size():
		var q := pts[i].distance_squared_to(l)
		if q < d:
			d = q
			best = i
	return best


## 小さな氷のかたまり: 船体の線との 2 次元の衝突。押しのけるが、硬いので当たった所は傷む
func _bump(ship: Ship, line: HullLine, b: Iceberg) -> void:
	if ship.sub.on and ship.sub.depth > b.draft + ship.hull_freeboard:
		return
	var xf := IceFloes.pose2(ship)
	var p := xf.affine_inverse() * b.pos
	var r := 0.5 * b.length
	if p.y < line.z0 - r or p.y > line.z1 + r:
		return
	var z := clampf(p.y, line.z0, line.z1)
	var side := 1.0 if p.x >= 0.0 else -1.0
	var pen := line.at(z) + r - absf(p.x)
	if p.y < line.z0:
		pen = r - p.distance_to(Vector2(0.0, line.z0))
	if pen <= 0.0:
		return
	var n := xf.basis_xform(line.normal(z, side))
	var at := xf * Vector2(side * line.at(z), z)
	var rs := at - xf.origin
	var yaw := -ship.angular_velocity.y
	var v := Vector2(ship.linear_velocity.x, ship.linear_velocity.z) + yaw * Vector2(-rs.y, rs.x) - b.vel
	b.pos += n * minf(pen, 0.3)
	b.place(_t)
	var vn := v.dot(n)
	if vn <= 0.0:
		return
	var cs := rs.cross(n)
	var j := vn / (1.0 / ship.mass + cs * cs / ship.inertia.y + 1.0 / b.mass)
	b.vel += n * j / b.mass
	ship.apply_impulse(Vector3(-n.x, 0.0, -n.y) * j, Vector3(rs.x, 0.0, rs.y))
	if b.hit_t <= 0.0 and vn > 0.3:
		ship.apply_collision(Vector3(at.x, ship.global_position.y + ship.design_waterline, at.y),
			0.5 * j * vn * float(CLASS_HULL.get(SeaIce.own_class, 0.35)))
		struck.emit(v.length() * 1.943844, true)
		b.hit_t = 5.0


## ほかの船が避けきれずに当たったら、止めて押し戻す
func block(ships: Array[TrafficShip]) -> void:
	for s in ships:
		for b in bergs:
			var r := 0.5 * b.length
			if b.length < 15.0 or s.pos.distance_squared_to(b.pos) > pow(r + 0.6 * s.length, 2.0):
				continue
			var cap := s.capsule()
			var q := Geometry2D.get_closest_point_to_segment(b.pos, cap[0], cap[1])
			var pen: float = r * 0.9 + cap[2] - q.distance_to(b.pos)
			if pen <= 0.0:
				continue
			if s.u > 0.5:
				s.apply_collision(Vector3(q.x, 0.0, q.y), 0.25 * s.mass * s.u * s.u)
			s.pos += (q - b.pos).normalized() * pen
			s.u = 0.0
			s.stopped = 60.0


func geo_rebase(sh: Geo.Shift) -> void:
	for b in bergs:
		b.pos = sh.v2(b.pos)
		b.place(_t)
