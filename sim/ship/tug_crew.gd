class_name TugCrew
extends Node3D
## 自分で呼んで指示するタグボート (最大 4 隻)。自動の離着岸のタグは ShipTugs。
## 持ち場は 6 つ: 船首・船尾 (曳索で引く。左・まっすぐ・右) と、左右の舷の前・後ろ (押す・引く)。
## 指示は離しても続く。押すときは船腹に船首を当て、引くときは後ろへ下がって索を張ってから力がかかる。
## 力は ShipTugs と同じボラードプルで頭打ち。船が速いほど効かず、10 ノットで 0 になる。

signal note(text: String)

enum State { COMING, ON, LEAVING }

const KEYS: Array[String] = ["bow", "pf", "sf", "pa", "sa", "stern"]
const LABELS := {"bow": "船首", "pf": "左舷・前", "sf": "右舷・前", "pa": "左舷・後ろ", "sa": "右舷・後ろ", "stern": "船尾"}
## 船の座標での持ち場 (x = 舷、z = 全長の割合。船首が -)
const SPOT := {"bow": Vector2(0, -0.5), "pf": Vector2(-1, -0.3), "sf": Vector2(1, -0.3),
	"pa": Vector2(-1, 0.3), "sa": Vector2(1, 0.3), "stern": Vector2(0, 0.5)}
const MAX_TUGS := 4
const COME_FROM := 250.0
const RUN_SPEED := 7.0
const LINE := 30.0           # 曳索の長さ [m] (大型船のとき)
const SHIFT_SPEED := 2.0     # 押す ⇔ 引くで場所を変える速さ [m/s]
const SWING := 60.0          # 船首・船尾のタグが斜めに引く角 [度]
const RAMP := 0.2            # 力の増え方 [1/秒]
const FADE_KN := Vector2(3.0, 10.0)
const NO_CALL_KN := 8.0

var ship: Ship
var terrain: Object
var spray: Spray
## 自動の離着岸のタグが働いているか (その間は呼べない)
var busy := Callable()

## {key, node, state, dir, power, out, force, dist, ang, half, t}
##   dir: 舷 = +1 押す / -1 引く、船首・船尾 = -1 左 / 0 まっすぐ / +1 右。power 0 = 止め
var tugs: Array[Dictionary] = []

var _im := ImmediateMesh.new()
var _land_t := 0.0


func _ready() -> void:
	top_level = true
	var l := MeshInstance3D.new()
	l.mesh = _im
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.85, 0.8, 0.65)
	l.material_override = mat
	add_child(l)


static func is_end(key: String) -> bool:
	return key == "bow" or key == "stern"


## 持ち場にいる (向かっている) タグ。いなければ空
func get_tug(key: String) -> Dictionary:
	for t in tugs:
		if t.key == key and t.state != State.LEAVING:
			return t
	return {}


func count() -> int:
	var n := 0
	for t in tugs:
		n += int(t.state != State.LEAVING)
	return n


## 1 隻の最大の力 [N]。小さな船には、重さに見合った小さなタグ
func max_force() -> float:
	return minf(ShipTugs.bollard(ship.mass), ship.mass * 0.05)


## 走る船への効き (1 = 止まっているとき)
static func speed_factor(kn: float) -> float:
	return clampf((FADE_KN.y - kn) / (FADE_KN.y - FADE_KN.x), 0.0, 1.0)


## タグを呼ぶ。来られなければ理由、来るなら ""
func call_tug(key: String) -> String:
	if not get_tug(key).is_empty():
		return ""
	if busy.is_valid() and busy.call():
		return "自動の離着岸のタグが働いています"
	if count() >= MAX_TUGS:
		return "呼べるタグは %d 隻までです" % MAX_TUGS
	if ship.speed_knots() > NO_CALL_KN:
		return "船が速すぎます (%d ノットまで落としてください)" % int(NO_CALL_KN)
	var t := {"key": key, "state": State.COMING, "dir": 0 if is_end(key) else 1, "power": 0.0, "out": 0.0, "force": 0.0,
		"dist": _hold_dist(key), "ang": 0.0, "t": 0.0, "emit": 0.0,
		"half": 0.0 if is_end(key) else SideThrusters.half_beam(ship, SPOT[key].y * ship.hull_length)}
	var at := _place(t)
	var out := _outward(t)
	if _blocked(t):
		return "%sは岸が近くてタグが入れません" % LABELS[key]
	# 持ち場の外側から、水の続く所を通って来る
	var d := 0.0
	while d < COME_FROM and not _is_land(at + out * (d + 10.0)):
		d += 10.0
	var node := Node3D.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5 + KEYS.find(key)
	node.add_child(TrafficBuilder.build("tug", rng))
	add_child(node)
	t["node"] = node
	_put(t, at + out * d, -out)
	tugs.append(t)
	return ""


## 指示する。dir と power の意味は tugs の説明のとおり
func order(key: String, dir: int, power: float) -> void:
	var t := get_tug(key)
	if t:
		t.dir = clampi(dir, -1, 1) if is_end(key) else (1 if dir >= 0 else -1)
		t.power = clampf(power, 0.0, 1.0)


func release(key: String) -> void:
	var t := get_tug(key)
	if t:
		t.state = State.LEAVING
		t.t = 0.0
		t.out = 0.0
		t.force = 0.0


func release_all() -> void:
	for k in KEYS:
		release(k)


## 船を入れ替えたとき: 持ち場が変わるので、いったん全部いなくなる
func set_ship(s: Ship) -> void:
	for t in tugs:
		t.node.queue_free()
	tugs.clear()
	_im.clear_surfaces()
	ship = s


func status(key: String) -> String:
	var t := get_tug(key)
	if t.is_empty():
		return "タグはいません"
	if t.state == State.COMING:
		return "向かっています (あと %d m)" % int(_flat(t.node.global_position).distance_to(_place(t)))
	var ton := "%.0f t" % (t.force / 9806.65) if t.force >= 98066.5 else "%.1f t" % (t.force / 9806.65)
	if t.power <= 0.0:
		return "待っています" if t.force < 100.0 else "力を抜いています"
	if speed_factor(ship.speed_knots()) <= 0.0:
		return "船が速すぎて力が出ません"
	if not _in_place(t):
		return "索を張っています" if is_end(key) or t.dir < 0 else "船腹に付けています"
	if is_end(key):
		return "%s引いています  %s" % [["左へ", "まっすぐ", "右へ"][t.dir + 1], ton]
	return ("押しています  " if t.dir > 0 else "引いています  ") + ton


func _scale() -> float:
	var L := ship.hull_length
	return clampf(L / 200.0, clampf(L / 60.0, 0.2, 0.45), 1.0)


func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


## 船から見た外向き (船首・船尾は引く角も入る)
func _outward(t: Dictionary) -> Vector3:
	var b := ship.global_transform.basis
	var s: Vector2 = SPOT[t.key]
	if is_end(t.key):
		var ahead := _flat(b.z).normalized() * signf(s.y)
		var right := _flat(b.x).normalized()
		var a := deg_to_rad(t.ang)
		return ahead * cos(a) + right * sin(a)
	return _flat(b.x).normalized() * s.x


## 索・船首が付く船の点 (船の座標)
func _fair(t: Dictionary) -> Vector3:
	var s: Vector2 = SPOT[t.key]
	var pushing: bool = not is_end(t.key) and t.dir > 0
	var p := Vector3(s.x * t.half, ship.design_waterline + 1.5 * _scale() if pushing else ship.hull_freeboard, s.y * ship.hull_length)
	return p if pushing else ship.bitt_near(p, s.x if not is_end(t.key) else 0.0, 0.15 * ship.hull_length)


## 船の点からタグの中心までの距離
func _hold_dist(key: String) -> float:
	return (16.0 + (LINE if is_end(key) else 0.0)) * _scale()


func _want_dist(t: Dictionary) -> float:
	return (16.0 + (LINE if is_end(t.key) or (t.dir < 0 and t.power > 0.0) else 0.0)) * _scale()


func _want_ang(t: Dictionary) -> float:
	return t.dir * SWING if is_end(t.key) else 0.0


func _in_place(t: Dictionary) -> bool:
	return absf(t.dist - _want_dist(t)) < 0.5 and absf(t.ang - _want_ang(t)) < 5.0


func _place(t: Dictionary) -> Vector3:
	return _flat(ship.global_transform * _fair(t)) + _outward(t) * t.dist


func _is_land(p: Vector3) -> bool:
	if terrain == null:
		return false
	var h: float = terrain.height_at(p)
	return not is_nan(h) and h > -1.0


## 持ち場のタグの外側の端が岸にかかるか
func _blocked(t: Dictionary) -> bool:
	var p := _place(t)
	return _is_land(p) or _is_land(p + _outward(t) * 14.0 * _scale())


func _put(t: Dictionary, p: Vector3, face: Vector3) -> void:
	p.y = ship.ocean.height_at(p.x, p.z) * 0.7 if ship.ocean else 0.0
	t.node.global_transform = Transform3D(Basis.looking_at(face, Vector3.UP).scaled(Vector3.ONE * _scale()), p)


func _physics_process(delta: float) -> void:
	if tugs.is_empty() or ship == null or not is_instance_valid(ship) or not ship.is_inside_tree():
		return
	if count() > 0 and busy.is_valid() and busy.call():
		release_all()
		note.emit("自動の離着岸を始めるので、呼んだタグを放しました")
	_land_t -= delta
	var look := _land_t <= 0.0
	if look:
		_land_t = 0.5
	for t: Dictionary in tugs.duplicate():
		t.t += delta
		match t.state:
			State.COMING:
				_come(t, delta)
			State.ON:
				_work(t, delta)
			State.LEAVING:
				var out := _flat(t.node.global_position - ship.global_position).normalized()
				var p: Vector3 = t.node.global_position + (out * RUN_SPEED) * delta
				if t.t > 60.0 or (look and _is_land(p + out * 15.0)):
					t.node.queue_free()
					tugs.erase(t)
				else:
					_put(t, p, out)
		if look and t.state == State.ON and _blocked(t):
			release(t.key)
			note.emit("%sのタグは岸に近づきすぎたので離れました" % LABELS[t.key])


func _come(t: Dictionary, delta: float) -> void:
	var p := _flat(t.node.global_position) + _flat(ship.linear_velocity) * delta
	var to := _place(t) - p
	var left := to.length()
	# 近づいたらゆっくり
	var v := minf(RUN_SPEED, 1.0 + left * 0.15)
	if left <= v * delta + 0.3:
		t.state = State.ON
		note.emit("%sにタグが付きました" % LABELS[t.key])
		return
	var end := is_end(t.key)
	var face := to / left
	if left < 25.0 * _scale() or t.t > 120.0:
		face = _outward(t) * (1.0 if end else -1.0)
		var now: Vector3 = -t.node.global_transform.basis.z.normalized()
		face = _flat(now).normalized().slerp(face, minf(delta * 1.5, 1.0)) if now.dot(face) > -0.99 else face.rotated(Vector3.UP, 2.9)
	_put(t, p + to / left * v * delta, face)


func _work(t: Dictionary, delta: float) -> void:
	var end := is_end(t.key)
	t.dist = move_toward(t.dist, _want_dist(t), SHIFT_SPEED * _scale() * delta)
	t.ang = move_toward(t.ang, _want_ang(t), 8.0 * delta)
	var k := speed_factor(ship.speed_knots())
	if _in_place(t):
		t.out = move_toward(t.out, t.power, RAMP * delta)
	else:
		t.out = move_toward(t.out, 0.0, RAMP * 5.0 * delta)
	t.force = t.out * k * max_force()
	var out := _outward(t)
	_put(t, _place(t), out if end else -out)
	if t.force > 0.0:
		var push: bool = not end and t.dir > 0
		ship.apply_force(out * (-t.force if push else t.force), ship.global_transform * _fair(t) - ship.global_position)


func _process(delta: float) -> void:
	_im.clear_surfaces()
	if ship == null or not is_instance_valid(ship) or not ship.is_inside_tree():
		return
	var pts := PackedVector3Array()
	for t in tugs:
		if t.state != State.ON:
			continue
		var end := is_end(t.key)
		var nx: Transform3D = t.node.global_transform
		if end or t.dist > 17.0 * _scale():
			# 張っていない索はたるむ
			var a := ship.global_transform * _fair(t)
			var b := nx * Vector3(0, 3.0, 12.0 if end else -13.0)
			var sag := a.distance_to(b) * 0.12 * (1.0 - minf(t.out * 4.0, 1.0))
			for i in 8:
				for j in 2:
					var s := (i + j) / 8.0
					pts.append(a.lerp(b, s) + Vector3.DOWN * sag * 4.0 * s * (1.0 - s))
		if spray and t.out > 0.05:
			_wash(t, nx, delta)
	if pts.is_empty():
		return
	_im.surface_begin(Mesh.PRIMITIVE_LINES)
	for p in pts:
		_im.surface_add_vertex(p)
	_im.surface_end()


## 推進器の噴流: 引く・押す向きと反対へ白く泡立つ
func _wash(t: Dictionary, nx: Transform3D, delta: float) -> void:
	var sc := _scale()
	var out := _outward(t)
	var dir := out if not is_end(t.key) and t.dir > 0 else -out
	t.emit += delta * t.out * 30.0
	var n := int(t.emit)
	t.emit -= n
	var o := nx * Vector3(0, 0, 14.0)
	for i in n:
		var d := randf_range(0.0, 14.0) * sc
		var p := o + dir * d + dir.cross(Vector3.UP) * randf_range(-0.35, 0.35) * (8.0 * sc + d)
		var y := ship.ocean.height_at(p.x, p.z) if ship.ocean else 0.0
		p.y = y + 0.05
		spray.emit(p, dir * randf_range(1.0, 3.0) * t.out + Vector3.UP * randf_range(0.4, 1.2) * t.out, randf_range(0.8, 1.8) * sc, randf_range(0.7, 1.4), y - 0.3)


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	for t in tugs:
		sh.move(t.node)
