class_name Torpedoes
extends Node3D
## 魚雷と発射管。
## 発射管は、モデルの部品の名前で見つけたもの (SubParts) を使い、1 本ずつ向き・位置・装填を持つ。
## 部品の無い潜水艦では、艦首に設定の数だけ付いているとみなす。
## 魚雷は圧縮空気で押し出され (約 12 m/s)、機関で 45 ノットまで速くなり、管から 40 m 進んでから
## 決めた針路へ曲がる (ジャイロ)。深さは設定の深度を保つ。300 m 進むまで信管は働かない。
## 相手の船底か船腹に届くと爆発する。壊れ方は相手の apply_blast(場所, 火薬の量) に任せる。

const SPEED := 23.1          ## 45 ノット [m/s]
const EJECT := 12.0
const LENGTH := 7.0
const RUN_RANGE := 9000.0
const ARM_DIST := 300.0
const TURN_RATE := deg_to_rad(12.0)
const WARHEAD := 280.0       ## 火薬 [kg]
const RELOAD := 90.0         ## 次の装填 [s]
const SEEK_RANGE := 1200.0
const SEEK_CONE := deg_to_rad(45.0)

signal message(text: String)
signal exploded(pos: Vector3, tnt_kg: float, hit: Object)

var get_ship: Callable
var traffic: Traffic
var terrain: Object
var ocean: Ocean
var sonar: Sonar
## 走る深さ [m] (0 = 自動: 狙いの船の喫水の 7 割、狙いが無ければ 3 m)
var run_depth := 0.0
## 音響誘導: 近くの船の音へ向かう
var homing := false

## {label, num, pos, dir, reload (残り秒)}
var tubes: Array[Dictionary] = []
## {node, v, course, turn_from, run, depth, homing, bubble}
var running: Array[Dictionary] = []

var _owner_id := 0
var _spray: Spray
var _mesh: Mesh
var _mat: StandardMaterial3D


func _ready() -> void:
	_spray = Spray.new()
	_spray.set_capacity(500)
	add_child(_spray)
	if ocean:
		_spray.set_foam(ocean.foam_texture())
	var cm := CapsuleMesh.new()
	cm.radius = 0.27
	cm.height = LENGTH
	cm.radial_segments = 12
	cm.rings = 4
	_mesh = cm
	_mat = StandardMaterial3D.new()
	_mat.albedo_color = Color(0.25, 0.27, 0.29)
	_mat.metallic = 0.5
	_mat.roughness = 0.45


## 船の発射管の一覧を作り直す
func fit(s: Ship, default_count: int) -> void:
	_owner_id = s.get_instance_id()
	tubes.clear()
	for t in s.sub_parts.tubes:
		tubes.append(t.duplicate())
	if tubes.is_empty() and s.sub.on:
		var n := default_count if default_count > 0 else 4
		var loa := s.spec.length_overall if s.spec else s.hull_length
		var draft := s.hull_depth + s.design_waterline
		for i in n:
			var side := -1.0 if i % 2 == 0 else 1.0
			tubes.append({"label": "%d番発射管" % (i + 1), "num": i + 1, "dir": Vector3.FORWARD,
				"pos": Vector3(side * 0.12 * s.hull_beam, s.design_waterline - draft * (0.35 + 0.18 * (i / 2 % 3)), -0.47 * loa)})
	for t in tubes:
		t["reload"] = 0.0


## 船から見た未来位置へ当てる針路 [rad] と時間 [s]。届かなければ空
static func solution(from: Vector2, target: Vector2, vel: Vector2, speed: float) -> Array:
	var d := target - from
	var a := vel.length_squared() - speed * speed
	var b := 2.0 * d.dot(vel)
	var c := d.length_squared()
	var t := -1.0
	if absf(a) < 1.0e-6:
		t = -c / b if b < 0.0 else -1.0
	else:
		var disc := b * b - 4.0 * a * c
		if disc < 0.0:
			return []
		var q := sqrt(disc)
		for r: float in [(-b - q) / (2.0 * a), (-b + q) / (2.0 * a)]:
			if r > 0.0 and (t < 0.0 or r < t):
				t = r
	if t <= 0.0:
		return []
	return [Sonar.bearing(from, target + vel * t), t]


## 今の狙い: [真方位 rad, 当たるまでの秒 (無ければ 0), 相手の名前]。look: 潜望鏡で見ている真方位 (無ければ NAN)
func aim(look := NAN) -> Array:
	var s: Ship = get_ship.call()
	if sonar and sonar.target != 0:
		var e := sonar.estimate(sonar.target)
		if not e.is_empty():
			var p := Vector2(s.global_position.x, s.global_position.z)
			var sol := solution(p, e[0], e[1], SPEED)
			if not sol.is_empty() and float(sol[1]) * SPEED < RUN_RANGE:
				return [sol[0], sol[1], sonar.contacts[sonar.target].name]
	if not is_nan(look):
		return [fposmod(look, TAU), 0.0, ""]
	return [NAN, 0.0, ""]


## i 番目の管から撃つ。i < 0: 狙いの向きに近い、装填済みの管を選ぶ。撃てたら true
func fire(i := -1, look := NAN) -> bool:
	var s: Ship = get_ship.call()
	if s == null or tubes.is_empty():
		return false
	var a := aim(look)
	var course: float = a[0]
	var hd := Sonar.heading_of(s)
	if i < 0:
		var best := INF
		for k in tubes.size():
			if tubes[k].reload > 0.0:
				continue
			var off := 0.0 if is_nan(course) else absf(wrapf(course - hd - _dir_angle(tubes[k].dir), -PI, PI))
			if is_nan(course):
				off = absf(_dir_angle(tubes[k].dir))
			if off < best - 0.01:
				best = off
				i = k
		if i < 0:
			message.emit("装填の終わった発射管がありません")
			return false
	var t: Dictionary = tubes[i]
	if t.reload > 0.0:
		message.emit("%s は装填中です (あと %.0f 秒)" % [t.label, t.reload])
		return false
	var xf := s.global_transform
	var dir := (xf.basis * (t.dir as Vector3)).normalized()
	if is_nan(course):
		course = atan2(dir.x, -dir.z)
	t.reload = RELOAD
	var node := MeshInstance3D.new()
	node.mesh = _mesh
	node.material_override = _mat
	node.top_level = true
	add_child(node)
	var pos: Vector3 = xf * (t.pos as Vector3) + dir * (0.5 * LENGTH + 0.5)
	var dep := run_depth
	if dep <= 0.0:
		var ts := sonar.target_ship() if sonar else null
		dep = clampf(0.7 * ts.draft, 1.5, 12.0) if ts and a[2] != "" else 3.0
	var tp := {"node": node, "pos": pos, "v": s.linear_velocity + dir * EJECT, "course": course, "run": 0.0,
		"depth": dep, "homing": homing, "bubble": 0.0, "age": 0.0}
	running.append(tp)
	_place(tp)
	SubSounds.play(self, "launch", -3.0)
	var deg := int(round(rad_to_deg(fposmod(course, TAU)))) % 360
	message.emit("%s 発射！ 針路 %03d°%s" % [t.label, deg, "（%s へ、約 %.0f 秒）" % [a[2], a[1]] if a[2] != "" else ""])
	return true


## 管の向き (船首から、右回り [rad])
static func _dir_angle(d: Vector3) -> float:
	return atan2(d.x, -d.z)


func _physics_process(delta: float) -> void:
	for t in tubes:
		if t.reload > 0.0:
			t.reload = maxf(t.reload - delta, 0.0)
	for i in range(running.size() - 1, -1, -1):
		if not _step(running[i], delta):
			(running[i].node as Node3D).queue_free()
			running.remove_at(i)


func _step(t: Dictionary, dt: float) -> bool:
	t.age += dt
	var pos: Vector3 = t.pos
	var v: Vector3 = t.v
	var in_air := pos.y > (ocean.height_at(pos.x, pos.z) if ocean else 0.0) + 0.3
	if in_air:
		# 甲板の発射管から飛び出して、水に落ちるまで
		v.y -= 9.81 * dt
	else:
		var sp := v.length()
		sp = move_toward(sp, SPEED, 4.0 * dt) if t.run < RUN_RANGE else move_toward(sp, 0.0, 2.0 * dt)
		var h := atan2(v.x, -v.z)
		var want: float = t.course
		if t.homing and t.run > ARM_DIST:
			var hb := _seek(pos, h)
			if not is_nan(hb):
				want = hb
				t.course = hb
		if t.run > 40.0:
			h += clampf(wrapf(want - h, -PI, PI), -TURN_RATE * dt, TURN_RATE * dt)
		# 深さ: 設定の深度へ、最大 15° の傾きで
		var dive := clampf((-float(t.depth) - pos.y) * 0.06, -0.26, 0.26)
		var cur := asin(clampf(v.y / maxf(sp, 0.1), -1.0, 1.0))
		var el := move_toward(cur, dive, 0.35 * dt)
		if t.run >= RUN_RANGE:
			el = -0.6
		v = Vector3(sin(h) * cos(el), sin(el), -cos(h) * cos(el)) * sp
	t.v = v
	var to := pos + v * dt
	t.run += v.length() * dt
	t.pos = to
	if t.age > 900.0 or to.y < -1500.0 or (t.run >= RUN_RANGE and to.y < -100.0):
		return false
	_place(t)
	_bubbles(t, dt)
	if t.run > ARM_DIST:
		var hit := _hit_ship(to)
		if hit:
			_explode(to, hit)
			return false
	if terrain:
		var g: float = terrain.height_at(to)
		if not is_nan(g) and absf(g) > 0.02 and g > to.y:
			if t.run > ARM_DIST:
				_explode(to, null)
			else:
				message.emit("魚雷が海底に刺さりました (信管が働く前)")
			return false
	return true


func _place(t: Dictionary) -> void:
	var v: Vector3 = t.v
	var y := v.normalized() if v.length() > 0.1 else Vector3.FORWARD
	var x := y.cross(Vector3.UP if absf(y.y) < 0.99 else Vector3.RIGHT).normalized()
	(t.node as Node3D).global_transform = Transform3D(Basis(x, y, x.cross(y)), t.pos)


## 前の円すいの中でいちばん近い、音を出している船の方位
func _seek(pos: Vector3, h: float) -> float:
	var p := Vector2(pos.x, pos.z)
	var best := SEEK_RANGE
	var out := NAN
	if traffic:
		for s in traffic.ships:
			var d := s.pos.distance_to(p)
			var b := Sonar.bearing(p, s.pos)
			if d < best and absf(wrapf(b - h, -PI, PI)) < SEEK_CONE:
				best = d
				out = b
	return out


## 当たった船 (Ship か TrafficShip)。磁気信管: 船底の 1.5 m 下までなら働く
func _hit_ship(p: Vector3) -> Object:
	var q := Vector2(p.x, p.z)
	if traffic:
		for s in traffic.ships:
			if -p.y > s.draft + 1.5:
				continue
			var c := s.capsule()
			if Geometry2D.get_closest_point_to_segment(q, c[0], c[1]).distance_to(q) < float(c[2]) + 0.3:
				return s
	var own: Ship = get_ship.call()
	if own:
		var l := own.global_transform.affine_inverse() * p
		if absf(l.x) < 0.5 * own.hull_beam and absf(l.z) < 0.5 * own.hull_length \
				and l.y > own.design_waterline - own.hull_depth - 1.5 and l.y < own.hull_freeboard:
			return own
	return null


## 航跡の泡 (浅い所を走るとき)
func _bubbles(t: Dictionary, dt: float) -> void:
	t.bubble += dt
	var p: Vector3 = t.pos
	if t.bubble < 0.12 or p.y < -8.0 or ocean == null:
		return
	t.bubble = 0.0
	var y := ocean.height_at(p.x, p.z)
	_spray.emit(Vector3(p.x + randf_range(-0.4, 0.4), y + 0.05, p.z + randf_range(-0.4, 0.4)), Vector3(0, 0.5, 0), 1.0, 5.0, y - 0.3)


func _explode(p: Vector3, hit: Object) -> void:
	var y := ocean.height_at(p.x, p.z) if ocean else 0.0
	var deep := maxf(y - p.y, 0.0)
	var k := clampf(1.0 - deep / 45.0, 0.0, 1.0)
	# 水柱: 真ん中は高く細く、まわりは低く広く
	if k > 0.05:
		for i in 90:
			var a := randf() * TAU
			var r := randf()
			var up := lerpf(34.0, 12.0, r) * k * randf_range(0.6, 1.1)
			_spray.emit(Vector3(p.x + cos(a) * r * 4.0, y + 0.3, p.z + sin(a) * r * 4.0),
				Vector3(cos(a) * r * 7.0, up, sin(a) * r * 7.0), randf_range(3.0, 8.0), randf_range(3.5, 7.0), y - 1.0)
	var cam := get_viewport().get_camera_3d()
	var own: Ship = get_ship.call()
	var d := p.distance_to(cam.global_position) if cam else 0.0
	# 水の中では 1500 m/s、空気の中では 340 m/s で届く
	var c := 1500.0 if own and own.sub.under() else 340.0
	SubSounds.play(self, "boom", clampf(4.0 - 14.0 * d / 3000.0, -26.0, 4.0), minf(d / c, 20.0))
	if hit and hit.has_method("apply_blast"):
		hit.call("apply_blast", p, WARHEAD)
	elif hit is TrafficShip:
		(hit as TrafficShip).stopped = 1.0e9
	exploded.emit(p, WARHEAD, hit)
	if hit is TrafficShip:
		message.emit("命中！ %s" % (hit as TrafficShip).type_name)
	elif hit:
		message.emit("自分の魚雷が当たりました！")
	else:
		message.emit("魚雷が爆発しました (船には当たっていません)")


func geo_rebase(sh: Geo.Shift) -> void:
	for t in running:
		t.pos = sh.v3(t.pos)
		_place(t)
