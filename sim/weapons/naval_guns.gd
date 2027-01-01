class_name NavalGuns
extends Node3D
## 軍艦の砲: 狙う・回す・撃つ・飛ぶ・当たる。砲塔は WeaponRig がモデルの名前から見つける。
## - 照準: 視点の真ん中 (海面の点) か、捉えた船を狙う。向けられる砲は全部そちらへ旋回・俯仰し、船が揺れても狙い続ける
## - 仰角は射表 (Ballistics) から。相手と自分の速さの分を先に見込む (未来位置)
## - 船体・艦橋に当たる向きには撃たない (DeckMap)
## - 命中: 相手の apply_shell / apply_blast (損傷・浸水の側) を呼ぶ。閃光・水柱・音は BlastFx

signal message(text: String)
## 弾・爆弾が当たった。text = 同じ船への命中をまとめた 1 行 (例「フェリーに命中 ×12」)
signal hit(target: Node3D, text: String)
signal changed

enum State { IDLE, MOVING, RELOAD, BLOCKED, NONE, READY }
const STATE_COLORS := [Color(0.5, 0.55, 0.6), Color(1.0, 0.85, 0.3), Color(1.0, 0.3, 0.23), Color(0.95, 0.96, 0.97), Color(0.25, 0.27, 0.3), Color(0.24, 1.0, 0.43)]
const STATE_NAMES := ["休み", "旋回中", "装填中", "船体が邪魔", "向けられない", "撃てる"]
const G := 9.81
## 散らばり (標準偏差): 距離に対する割合
const SPREAD_RANGE := 0.006
const SPREAD_SIDE := 0.0012

var ocean: Ocean
var terrain: Object
var traffic: Traffic
var fx: BlastFx
var cam: OrbitCamera
var ship: Ship
var rig := WeaponRig.new()
var deck := DeckMap.new()
var _building: DeckMap   # 別スレッドで作っている図
## 撃つ砲のまとまり (主砲・副砲…) の入・切
var groups := {}
var aiming := false
var auto_fire := false
## 狙っている点 (世界、海面)
var aim := Vector3.ZERO
var lock: Node3D
## 飛んでいる弾・爆弾: {p, v, k, cal, he, t, bomb}
var shells: Array[Dictionary] = []

var _queue: Array = []   # [あと何秒, 砲, 砲口の番号]
var _solve_t := 0.0
var _busy := false
var _task := -1
var _clear_task := -1
var _clear: GunClear
var _pending: DeckMap
var _auto_t := 0.0
var _dots: MultiMeshInstance3D
## 続けて当てている船ごとの命中数: {n, under (喫水線の下), at (最後の命中の時刻)}
var _tally := {}
var _clock := 0.0

const MAX_DOTS := 512        # 一度に描く弾の数
const TALLY_SEC := 6.0       # これだけ当たらなければ数え直す


# ----------------------------------------------------------------------
# 船
# ----------------------------------------------------------------------

func set_ship(s: Ship, cfg: Dictionary, model_xf: Transform3D) -> void:
	_wait_task()
	ship = s
	aiming = false
	lock = null
	_queue.clear()
	rig = WeaponRig.new()
	deck = DeckMap.new()
	if s.spec and s._visual:
		rig.setup(s, s._visual)
	configure(cfg, model_xf)
	if s.spec and s._visual:
		var skip := rig.turret_nodes()
		skip.merge(WeaponRig.wires(s._visual))
		var tris := DeckMap.triangles(s, s._visual, skip)
		var l := s.hull_length
		var b := s.hull_beam
		var d := DeckMap.new()
		_building = d
		_task = WorkerThreadPool.add_task(func():
			d.build(tris, l, b)
			_deck_done.call_deferred(d), false, "甲板の高さの図")
		if has_guns():
			GunClear.pair(rig.mounts)
			for i in rig.mounts.size():
				rig.mounts[i]["clear_i"] = i
			_clear = GunClear.new()
			_clear_task = _clear.start(tris, GunClear.shapes(rig.mounts), get_tree(), _clear_done)
	changed.emit()


func _wait_task() -> void:
	if _clear:
		_clear.stop = true
		_clear = null
	if _clear_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_clear_task)
		_clear_task = -1
	_wait_deck()


func _wait_deck() -> void:
	if _building:
		_building.stop = true   # できあがったあとに呼ばれたなら何も変わらない
		_building = null
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _exit_tree() -> void:
	_wait_task()


## 砲身が船体やほかの砲塔に当たらない範囲ができた
func _clear_done(c: GunClear) -> void:
	if c != _clear:
		return   # もう別の船
	_clear = null
	if _clear_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_clear_task)
		_clear_task = -1
	for m in rig.mounts:
		if m.has("clear_i"):
			m["gap"] = c.gaps[m.clear_i]
			_limits(m)


func _deck_done(d: DeckMap) -> void:
	if _task < 0:
		return   # もう別の船
	_wait_deck()
	deck = d
	for m in rig.mounts:
		_limits(m)
	changed.emit()


## 記録の設定 (weapons): mounts = 砲塔ごとの変更, extra = 足した砲塔
func configure(cfg: Dictionary, model_xf: Transform3D) -> void:
	rig.mounts = rig.mounts.filter(func(m): return not m.get("virtual", false))
	var i := 0
	for e: Dictionary in cfg.get("extra", []):
		i += 1
		var q: Array = e.get("pos", [0, 0, 0])
		rig.add_virtual("追加の砲 %d" % i, model_xf * Vector3(q[0], q[1], q[2]), float(e.get("yaw", 0.0)), float(e.get("cal", 127.0)), int(e.get("n", 2)))
	var own: Dictionary = cfg.get("mounts", {})
	for m in rig.mounts:
		var c: Dictionary = own.get(m.key, {})
		if not m.has("cal0"):
			m["cal0"] = m.cal
			m["group0"] = m.group
		m.cal = float(c.get("cal", 0.0)) if float(c.get("cal", 0.0)) > 0.0 else m.cal0
		m.group = String(c.get("group", m.group0))
		var g := Ballistics.gun(m.cal)
		m["reload_s"] = float(c.get("reload", 0.0)) if float(c.get("reload", 0.0)) > 0.0 else g.reload
		m["trav"] = deg_to_rad(g.traverse)
		m["erate"] = deg_to_rad(g.elevate)
		m["dflt"] = default_limits(m)
		m["yaw_l"] = deg_to_rad(clampf(float(c.get("left", m.dflt.left)), 0.0, 180.0))
		m["yaw_r"] = deg_to_rad(clampf(float(c.get("right", m.dflt.right)), 0.0, 180.0))
		m["own_yaw"] = absf(float(m.yaw_l) - deg_to_rad(m.dflt.left)) > 0.01 or absf(float(m.yaw_r) - deg_to_rad(m.dflt.right)) > 0.01
		m["emin"] = deg_to_rad(m.dflt.emin)
		m["emax"] = deg_to_rad(clampf(float(c.get("elev", m.dflt.elev)), 5.0, 90.0))
		m["v0"] = g.v0
		m["table"] = Ballistics.table(m.cal, g.v0, minf(rad_to_deg(m.emax), 50.0))
		m["load"] = 0.0
		m["kick"] = 0.0
		m["state"] = State.IDLE
		m["want"] = Vector3.ZERO
		_limits(m)
		if not groups.has(m.group):
			groups[m.group] = m.group != "機銃"
	changed.emit()


## 設定していないときの限界 [度]: モデルに書いてある目安、無ければ口径から (高角砲・機銃はぐるりと回り、真上近くまで上がる)
static func default_limits(m: Dictionary) -> Dictionary:
	var small: bool = m.cal <= 130.0 and not m.get("virtual", false)
	var out := {"left": 180.0, "right": 180.0, "emin": -10.0, "elev": 85.0} if small else {"left": 150.0, "right": 150.0, "emin": -5.0, "elev": 45.0}
	out.merge(m.get("guide", {}), true)
	return out


## 旋回できる範囲 [lo, hi] (元の向きから、左回りが正)。砲身が船体に当たる手前まで
func _limits(m: Dictionary) -> void:
	m["lo"] = -float(m.yaw_r)
	m["hi"] = float(m.yaw_l)
	m["clear"] = deck.clearance(m) if deck.nx > 0 else [PackedFloat32Array(), PackedFloat32Array()]
	if not (m.get("gap", {}) as Dictionary).is_empty():
		GunClear.apply(m, m.gap)
		# 片側がすぐ艦橋などに当たる砲は、その分を開いた側へ回せる (前や後ろを向けて休ませてある舷側の砲)。
		# 舷窓の砲 (目安がもともと狭い) と、自分で角度を決めた砲はそのまま
		if not m.own_yaw and float(m.yaw_l) + float(m.yaw_r) > deg_to_rad(120.0):
			var no_l := float(m.yaw_l) - float(m.hi)
			var no_r := float(m.yaw_r) + float(m.lo)
			if no_r > no_l + 0.01:
				m.hi = minf(float(m.yaw_l) + no_r, PI)
			elif no_l > no_r + 0.01:
				m.lo = -minf(float(m.yaw_r) + no_l, PI)
			GunClear.apply(m, m.gap)
		return
	if deck.nx == 0 or (m.axis as Vector3).y < 0.7:      # 甲板の図で決められるのは、上を向いた砲塔だけ
		return
	var y0 := _rest_yaw(m)
	var body: PackedFloat32Array = m.clear[0]
	var need := deg_to_rad(4.0)
	if DeckMap.sample(body, y0) > need:
		return   # 元の向きでもう触れている (砲郭など): 図では決められない
	for sgn in [1.0, -1.0]:
		var a := 0.0
		var end := float(m.hi) if sgn > 0.0 else -float(m.lo)
		while a < end and DeckMap.sample(body, y0 + sgn * (a + deg_to_rad(5.0))) <= need:
			a += deg_to_rad(5.0)
		if sgn > 0.0:
			m.hi = minf(a, end)
		else:
			m.lo = -minf(a, end)


static func _rest_yaw(m: Dictionary) -> float:
	var f: Vector3 = m.fwd
	return atan2(-f.x, -f.z)


func has_guns() -> bool:
	return not rig.mounts.is_empty()


func active_mounts() -> Array[Dictionary]:
	return rig.mounts.filter(func(m): return groups.get(m.group, false))


func max_range() -> float:
	var r := 0.0
	for m in active_mounts():
		r = maxf(r, Ballistics.max_range(m.table))
	return r


## 照準の視点の位置 (船の座標): 一番高い測距儀・方位盤・射撃レーダーのすぐ上。
## 無いか、艦橋などに視線をふさがれるなら艦橋の一番上。それも分からなければ INF
func director_eye() -> Vector3:
	if ship and ship.place.has("rf"):
		return ship.place.rf
	var best := Vector3.INF
	for d in rig.directors:
		var p: Vector3 = d.pivot
		var y := p.y + 3.0
		if deck.nx > 0:
			# 装置の中や屋根の下に入らないよう、周り 2 m で一番高い所の上に出す (高いマストは除く)
			var top := p.y
			for ix in range(-2, 3):
				for iz in range(-2, 3):
					var h := deck.at(p.x + ix, p.z + iz)
					if h < p.y + 8.0:
						top = maxf(top, h)
			y = top + 1.0
		if best == Vector3.INF or y > best.y:
			best = Vector3(p.x, y, p.z)
	if deck.tower != Vector3.INF and (best == Vector3.INF or deck.blocked(best) > 0.2):
		return deck.tower + Vector3(0, 1.2, 0)
	return best


# ----------------------------------------------------------------------
# 狙う
# ----------------------------------------------------------------------

func start_aim() -> void:
	if not has_guns():
		return
	aiming = true
	# 初めは船首の 5 km 先
	var f := -ship.global_basis.z
	aim = ship.global_position + Vector3(f.x, 0, f.z).normalized() * minf(5000.0, 0.7 * max_range())
	aim.y = 0.0
	changed.emit()


func stop_aim() -> void:
	aiming = false
	lock = null
	auto_fire = false
	_queue.clear()
	changed.emit()


func targets() -> Array[Node3D]:
	var out: Array[Node3D] = []
	if traffic:
		for s in traffic.ships:
			out.append(s)
	for n in get_tree().get_nodes_in_group("gun_target"):
		if n is Node3D and n != ship:
			out.append(n)
	return out


static func target_velocity(n: Node3D) -> Vector3:
	if n is TrafficShip:
		var v := (n as TrafficShip).velocity()
		return Vector3(v.x, 0, v.y)
	if n is RigidBody3D:
		return (n as RigidBody3D).linear_velocity
	return Vector3.ZERO


## 視点の真ん中に一番近い船を捉える。外からの視点では自船から一番近い船。もう一度押すと次の船
func lock_next() -> void:
	var list := targets()
	var o := ship.global_position
	var r := max_range() if has_guns() else 40000.0
	list = list.filter(func(n): return n.global_position.distance_to(o) < r)
	if list.is_empty():
		message.emit("届く範囲に船がいません")
		return
	var inside := cam != null and cam.bridge
	var f := -cam.global_basis.z if inside else Vector3.FORWARD
	var score := func(n: Node3D) -> float:
		return (n.global_position - cam.global_position).angle_to(f) if inside else n.global_position.distance_to(o)
	list.sort_custom(func(a, b): return score.call(a) < score.call(b))
	var i := list.find(lock)
	lock = list[(i + 1) % list.size()] if i >= 0 and not inside else list[0]
	if not aiming and has_guns():
		aiming = true
	message.emit("目標: %s  距離 %.1f km" % [target_name(lock), o.distance_to(lock.global_position) / 1000.0])
	changed.emit()


func unlock() -> void:
	lock = null
	changed.emit()


static func target_name(n: Node3D) -> String:
	if n is TrafficShip:
		return (n as TrafficShip).type_name
	return String(n.name)


## 視点の真ん中が指す海面の点
func _aim_from_camera() -> void:
	var o := cam.global_position
	var d := -cam.global_basis.z
	var far := 0.98 * max_range()
	var h := Vector3(d.x, 0, d.z).normalized()
	var r := far
	if d.y < -1.0e-4:
		r = minf(far, o.y / -d.y * Vector2(d.x, d.z).length())
	aim = Vector3(o.x, 0, o.z) + h * maxf(r, 100.0)


func _process(delta: float) -> void:
	_clock += delta
	_fly(minf(delta, 0.25))
	if ship == null or not is_instance_valid(ship) or rig.mounts.is_empty():
		return
	var dt := minf(delta, 0.1)
	if lock and not is_instance_valid(lock):
		lock = null
	if aiming and lock == null and cam and cam.bridge:
		_aim_from_camera()
	var goal := aim
	var gv := Vector3.ZERO
	if lock:
		goal = lock.global_position
		goal.y = 3.0
		gv = target_velocity(lock)
		aim = Vector3(goal.x, 0, goal.z)
	_solve_t -= dt
	var solve := _solve_t <= 0.0
	if solve:
		_solve_t = 0.1
	var xf := ship.get_global_transform_interpolated()
	if aiming:
		var d := xf.basis.inverse() * (goal - xf.origin)
		rig.aim_directors(atan2(-d.x, -d.z))
		_busy = true
	if not _busy:
		return
	var moving := false
	var inv := xf.basis.orthonormalized().inverse()
	for m in rig.mounts:
		moving = _turn(m, xf, inv, goal, gv, solve, dt) or moving
	if not aiming and not moving:
		_busy = false
		rig.aim_directors(0.0)
	_fire_queue(dt)
	if auto_fire and aiming and lock:
		_auto_t -= dt
		if _auto_t <= 0.0:
			_auto_t = 0.5
			fire(true)


## 1 基を回す。まだ動いていれば true
func _turn(m: Dictionary, xf: Transform3D, inv: Basis, goal: Vector3, gv: Vector3, solve: bool, dt: float) -> bool:
	m.load = maxf(float(m.load) - dt, 0.0)
	m.kick = maxf(float(m.kick) - dt / 1.6, 0.0)
	var e_rest: float = m.barrels[0].elev0 if not m.barrels.is_empty() else 0.0
	var yaw := 0.0
	var elev := e_rest
	var st := State.IDLE
	var on: bool = aiming and groups.get(m.group, false)
	if on:
		if solve or m.want == Vector3.ZERO:
			m.want = _solution(m, xf * (m.pivot as Vector3), goal, gv)
		var w: Vector3 = m.want
		if w == Vector3.ZERO:
			st = State.NONE
		else:
			var a := WeaponRig.angles_to(m, inv * w)
			yaw = a.x
			elev = clampf(a.y, m.emin, m.emax)
			st = State.MOVING
			if absf(elev - a.y) > 0.004:
				st = State.NONE
			# 回れる範囲に入る表し方を選ぶ (180° を越えて回る砲もある)
			for alt in [yaw, yaw + TAU, yaw - TAU]:
				if alt >= m.lo and alt <= m.hi:
					yaw = alt
			if yaw < m.lo or yaw > m.hi:
				st = State.NONE
				yaw = m.lo if absf(wrapf(yaw - m.lo, -PI, PI)) < absf(wrapf(yaw - m.hi, -PI, PI)) else m.hi
	var y0 := _rest_yaw(m)
	var to := GunClear.step(m, yaw, elev, m.trav, m.erate, dt)
	var ny := to.x
	var ne := to.y
	var solid := not (m.get("gap", {}) as Dictionary).is_empty()
	if not solid:
		# 砲身が下の物に当たる所では上げておく
		ne = maxf(ne, minf(DeckMap.sample(m.clear[0], y0 + ny), m.emax) if (m.clear[0] as PackedFloat32Array).size() > 0 and DeckMap.sample(m.clear[0], y0) < deg_to_rad(4.0) else -PI)
	var err := maxf(absf(ny - yaw), absf(ne - elev))
	if st == State.MOVING and absf(ny - yaw) < 0.005 and not GunClear.fits(m, yaw, elev):
		st = State.BLOCKED     # この向きでは、狙う仰角にすると砲身が何かに当たる
	elif st == State.MOVING and err < 0.005:
		var need := DeckMap.sample(m.clear[1], y0 + ny)
		st = State.BLOCKED if need > ne and need < 1.2 else (State.RELOAD if m.load > 0.0 else State.READY)
	m.state = st
	var rec := float(m.kick)
	rec = rec * rec * minf(0.12 * float(m.len), float(m.cal) * 0.0028)
	if absf(ny - m.yaw) > 1.0e-5 or absf(ne - m.elev) > 1.0e-5 or absf(rec - m.recoil) > 1.0e-4:
		rig.set_angles(m, ny, ne, rec)
	return err > 0.001 or m.kick > 0.0


## 撃つ向き (世界)。届かなければ ZERO
func _solution(m: Dictionary, from: Vector3, goal: Vector3, gv: Vector3) -> Vector3:
	var tb: Dictionary = m.table
	var own := ship.linear_velocity
	own.y = 0.0
	var p := goal
	var s := Vector2.ZERO
	for i in 4:
		var h := Vector3(p.x - from.x, 0, p.z - from.z)
		var r := h.length()
		if r < 1.0:
			return Vector3.ZERO
		s = Ballistics.solve(tb, r, goal.y - from.y)
		if is_nan(s.x):
			return Vector3.ZERO
		# 相手が進む分を足し、自分の速さで弾が流される分 (横の速さは前の速さと同じ割合で落ちる) を引く
		p = goal + gv * s.y - own * (r / (float(m.v0) * cos(s.x)))
	var d := Vector3(p.x - from.x, 0, p.z - from.z).normalized()
	return d * cos(s.x) + Vector3.UP * sin(s.x)


func count_state(st: int) -> int:
	return active_mounts().filter(func(m): return m.state == st).size()


# ----------------------------------------------------------------------
# 撃つ
# ----------------------------------------------------------------------

## 狙いの合った砲を全部撃つ。撃った門数を返す
func fire(quiet := false) -> int:
	if ship == null or not aiming:
		if not quiet:
			message.emit("先に「照準」で狙ってください")
		return 0
	var n := 0
	var g := 0
	for m in active_mounts():
		if m.state != State.READY:
			continue
		var k := rig.muzzles(m).size()
		for i in k:
			_queue.append([0.09 * g + 0.02 * i + randf() * 0.03, m, i])
		m.load = m.reload_s
		m.state = State.RELOAD
		g += 1
		n += k
	if n == 0 and not quiet:
		message.emit("撃てる砲がありません (%s)" % _why())
	return n


func _why() -> String:
	for st in [State.RELOAD, State.MOVING, State.BLOCKED]:
		if count_state(st) > 0:
			return STATE_NAMES[st]
	return "射程の外か、向けられない方向です"


func _fire_queue(dt: float) -> void:
	var i := 0
	while i < _queue.size():
		_queue[i][0] -= dt
		if _queue[i][0] > 0.0:
			i += 1
			continue
		_shoot(_queue[i][1], _queue[i][2])
		_queue.remove_at(i)


func _shoot(m: Dictionary, idx: int) -> void:
	var xf := ship.get_global_transform_interpolated()
	var tips := rig.muzzles(m)
	var p := xf * tips[mini(idx, tips.size() - 1)]
	var dir: Vector3 = m.want
	if dir == Vector3.ZERO:
		return
	var g := Ballistics.gun(m.cal)
	var v0: float = m.v0
	# 散らばり: 初速と左右の向き
	var side := dir.cross(Vector3.UP).normalized()
	var d := (dir + side * randfn(0.0, SPREAD_SIDE)).normalized()
	add_shell(p, d * v0 * (1.0 + randfn(0.0, SPREAD_RANGE)) + ship.linear_velocity, m.cal, float(g.mass) * float(g.he))
	if fx:
		fx.muzzle(p, dir, m.cal, ship.linear_velocity)
	m.kick = 1.0
	# 反動: 弾と発射薬のガス (弾の 3 割ほどの重さが初速の 1.5 倍で出る) の運動量
	var j := float(g.mass) * v0 * 1.45
	ship.apply_impulse(-dir * minf(j, ship.mass * 0.15), p - ship.global_position)


func add_shell(p: Vector3, v: Vector3, cal: float, he: float) -> Dictionary:
	var s := {"p": p, "v": v, "k": Ballistics.drag_k(cal), "cal": cal, "he": he, "t": 0.0, "bomb": false, "land": 0}
	shells.append(s)
	return s


## 飛んでいる弾の見た目。1 発ずつ部品にすると機銃まで撃ったとき 200 個を超えるので、まとめて描く
func _draw_shells(c: Vector3) -> void:
	if _dots == null:
		var mesh := SphereMesh.new()
		mesh.radius = 0.5
		mesh.height = 1.0
		mesh.radial_segments = 8
		mesh.rings = 4
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(1.0, 0.75, 0.4)
		mesh.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.custom_aabb = AABB(Vector3(-1e5, -200, -1e5), Vector3(2e5, 3e4, 2e5))
		mm.instance_count = MAX_DOTS
		_dots = MultiMeshInstance3D.new()
		_dots.top_level = true
		_dots.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		_dots.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_dots.multimesh = mm
		add_child(_dots)
	var n := mini(shells.size(), MAX_DOTS)
	_dots.visible = n > 0
	_dots.multimesh.visible_instance_count = n
	for i in n:
		var s := shells[i]
		var p: Vector3 = s.p
		# 遠くても点に見える大きさ
		var r := maxf(float(s.cal) * 0.0012, minf(c.distance_to(p) * 0.0016, 6.0))
		_dots.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(r, r, r)), p))


## 爆弾 (艦載機から)。tnt = 炸薬 [kg]
func add_bomb(p: Vector3, v: Vector3, mass: float, tnt: float) -> void:
	var s := add_shell(p, v, 100.0 * pow(mass / 60.0, 1.0 / 3.0) * 2.0, tnt)
	s.k = BOMB_K
	s.bomb = true


const BOMB_K := 2.5e-4   # 爆弾の抵抗 (終速 約 550 m/s)


# ----------------------------------------------------------------------
# 飛ぶ・当たる
# ----------------------------------------------------------------------

func _fly(delta: float) -> void:
	if shells.is_empty():
		return
	var list := targets()
	var c := cam.global_position if cam else Vector3.ZERO
	var i := 0
	while i < shells.size():
		var s := shells[i]
		var left := delta
		var done := false
		while left > 1.0e-6 and not done:
			var h := minf(left, 0.05)
			left -= h
			s.t += h
			var a: Vector3 = s.p
			var n := Ballistics.step(a, s.v, s.k, h)
			s.p = n[0]
			s.v = n[1]
			done = _hit(s, a, list)
		if done or s.t > 220.0:
			shells.remove_at(i)
			continue
		i += 1
	_draw_shells(c)


func _hit(s: Dictionary, a: Vector3, list: Array[Node3D]) -> bool:
	var b: Vector3 = s.p
	if b.y < 120.0:
		for n in list:
			if n.global_position.distance_squared_to(b) > 250000.0:
				continue
			var q := hit_ship(n, a, b)
			if q != Vector3.INF:
				_strike(s, n, q)
				return true
	# 陸の高さを調べるのは重いので、高い所では 4 回に 1 回 (50 m ほど進むごと)
	s.land += 1
	if terrain and b.y < 4000.0 and s.t > 0.3 and (b.y < 60.0 or s.land % 4 == 0):
		var gh: float = terrain.height_at(b)
		if not is_nan(gh) and gh > 0.0 and b.y < gh:
			var q := Vector3(b.x, gh, b.z)
			if terrain is Terrain and Terrain.wet(terrain, b):   # 湖や高い川
				fx.splash(q, s.cal, 1.7 if s.bomb else 1.0)
			else:
				fx.explosion(q, s.he)
			return true
	var w := 0.0
	if b.y < 8.0 and ocean:
		w = ocean.height_at(b.x, b.z)
	if b.y > w:
		return false
	var u := clampf((a.y - w) / maxf(a.y - b.y, 1.0e-4), 0.0, 1.0)
	var p := a.lerp(b, u)
	p.y = w
	if not Terrain.wet(terrain, p):   # 海面より低い陸
		fx.explosion(p, s.he)
		return true
	fx.splash(p, s.cal, 1.7 if s.bomb else 1.0)
	if s.bomb:
		# 至近弾: 水中の爆発の圧力
		for n in list:
			if n.has_method("apply_blast") and n.global_position.distance_to(p) < 0.6 * _len(n) + 40.0:
				_near_miss(n, p - Vector3(0, 3, 0), s.he)
		return true
	# 水中弾: 舷側のすぐ手前に落ちた弾は、浅い角度のまま水の中を少し進んで船体に当たる
	var e := p + (s.v as Vector3).normalized() * 60.0 * float(s.cal) * 0.001
	for n in list:
		if n.global_position.distance_squared_to(p) < 250000.0:
			var q := hit_ship(n, p, e)
			if q != Vector3.INF:
				_strike(s, n, q)
				break
	return true


## 船体から離れて爆発した分だけ弱めて、一番近い外板に当てる
static func _near_miss(n: Node3D, p: Vector3, he: float) -> void:
	var t := n as TrafficShip
	if t == null:
		n.call("apply_blast", p, he)   # 自船は船体までの距離を自分で測る
		return
	var q := t.to_local(p)
	var c := q.clamp(Vector3(-0.5 * t.beam, -t.draft, -0.5 * t.length), Vector3(0.5 * t.beam, 0.0, 0.5 * t.length))
	var r := ShipFlooding.blast_radius(he, c.distance_to(q))
	if r > 0.05:
		t.apply_blast(t.to_global(c), pow(r / 0.7, 3.0))


static func _len(n: Node3D) -> float:
	return (n as TrafficShip).length if n is TrafficShip else ((n as Ship).hull_length if n is Ship else 50.0)


func _strike(s: Dictionary, n: Node3D, q: Vector3) -> void:
	if q.y > 0.0:
		fx.explosion(q, s.he)
	else:
		fx.splash(Vector3(q.x, 0, q.z), s.cal)
	if s.bomb and n.has_method("apply_blast"):
		n.call("apply_blast", q, s.he)
	elif n.has_method("apply_shell"):
		n.call("apply_shell", q, (s.v as Vector3).normalized(), float(s.cal) * 0.001, float(s.he))
	hit.emit(n, _count_hit(n, q.y < 0.0))


## 同じ船への続けての命中を数えて 1 行にする
func _count_hit(n: Node3D, under: bool) -> String:
	var id := n.get_instance_id()
	for k in _tally.keys():
		if _clock - float(_tally[k].at) > TALLY_SEC:
			_tally.erase(k)
	var c: Dictionary = _tally.get(id, {"n": 0, "under": 0, "at": 0.0})
	c.n += 1
	c.under += 1 if under else 0
	c.at = _clock
	_tally[id] = c
	var t := "%sに命中" % target_name(n) + ("！" if c.n == 1 else " ×%d" % c.n)
	if c.under > 0:
		t += "（喫水線の下）" if c.n == 1 else "（喫水線の下 %d）" % c.under
	return t


## 線分 a→b が船に当たる点 (世界)。当たらなければ INF。船体と上の建物を箱とみなす
static func hit_ship(n: Node3D, a: Vector3, b: Vector3) -> Vector3:
	var l := 0.0
	var w := 0.0
	var d := 0.0
	var f := 0.0
	var up := AABB()
	if n is TrafficShip:
		var t := n as TrafficShip
		l = t.length
		w = t.beam
		d = t.draft
		var ty: Dictionary = TrafficBuilder.TYPES[t.type]
		f = float(ty["F"]) * l / float(ty["L"])
		var mid: bool = t.type in ["warship", "ferry", "fishing", "tug"]
		up = AABB(Vector3(-0.4 * w, f, (-0.25 if mid else 0.22) * l), Vector3(0.8 * w, 0.08 * l, (0.5 if mid else 0.2) * l))
	elif n is Ship:
		var t := n as Ship
		l = t.hull_length
		w = t.hull_beam
		d = t.hull_depth
		f = t.hull_freeboard
	else:
		return Vector3.INF
	var inv := n.global_transform.affine_inverse()
	var p := inv * a
	var q := inv * b
	var best := Vector3.INF
	for box in [AABB(Vector3(-0.5 * w, -d, -0.5 * l), Vector3(w, d + f, l)), up]:
		if box.size.x <= 0.0:
			continue
		var h = box.intersects_segment(p, q)
		if h != null and (best == Vector3.INF or (h as Vector3).distance_squared_to(p) < best.distance_squared_to(p)):
			best = h
	return n.global_transform * best if best != Vector3.INF else best


func geo_rebase(sh: Geo.Shift) -> void:
	aim = sh.v3(aim)
	for s in shells:
		s.p = sh.v3(s.p)
