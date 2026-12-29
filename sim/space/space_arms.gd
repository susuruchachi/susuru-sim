class_name SpaceArms
extends Node3D
## 宇宙船の武装・演習の敵・被弾と応急修理。前の宇宙船シム (29-weapons.js) の設計を移したもの。
## - 砲塔・砲身・射撃レーダーは、船の主砲と同じ WeaponRig がモデルの部品の名前から見つける
## - 砲ごとの設定 (RocketSpec.weapons.mounts) の項目は前のシムと同じ名前。0 か無しなら、口径と種類からの目安
## - 位置と速さは、どれも「艦に対する値」(向きは世界の座標) で持つ。敵と弾は「演習の場」(波が来たときの艦の速さで進み続ける座標) の中を自分で動き、
##   艦が加速・旋回した分 (_drift) は、艦だけの動きとして引く。弾はまっすぐ飛ぶ (重力と空気は入れていない)
## - 演習の敵のほか、海の近くでは航行中の船も目標にできる

signal message(text: String)
signal changed

enum State { IDLE, MOVING, RELOAD, BLOCKED, NONE, READY }
const COLORS := [Color(0.5, 0.55, 0.6), Color(1.0, 0.85, 0.3), Color(1.0, 0.3, 0.23), Color(0.95, 0.96, 0.97), Color(0.25, 0.27, 0.3), Color(0.24, 1.0, 0.43)]
const KINDS := {"kinetic": "実弾砲", "laser": "レーザー砲"}
## 砲の種類: 名前、初速 [m/s] か光線の長さ [s]、色、威力の倍率
const TYPES := {
	"ap": ["徹甲弾砲", 1200.0, Color("ffc070"), 1.0], "he": ["榴弾砲", 900.0, Color("ffa040"), 1.2], "rail": ["レールガン", 8000.0, Color("9fd8ff"), 1.5], "coil": ["コイルガン", 4000.0, Color("c8f0ff"), 1.1],
	"pulse": ["パルスレーザー", 0.25, Color.WHITE, 0.8], "cw": ["連続波レーザー", 1.5, Color.WHITE, 1.0], "xray": ["X線レーザー", 0.12, Color.WHITE, 1.2]}
const LASERS := ["pulse", "cw", "xray"]
const VITALS := {"bridge": "艦橋", "defense": "防御装置本体", "engine": "機関本体", "fcs": "火器統制装置"}
const MAX_TRACERS := 400
const MAX_SPARKS := 260
const JAM := 0.5             # 砲塔の働きがこれより下だと回らない
const NO_FIRE := 0.2         # これより下だと撃てない
const MANEUVERS := {"off": "手で操縦", "keep": "主砲の間合いで戦う", "close": "接近して戦う", "open": "離れる"}
const CREWS := 20            # 同時に修理できる数
const MIN_CHARGE := 0.05

var r: Rocket
var traffic: Traffic
var sea_fx: BlastFx
var cfg := {}
var rig := WeaponRig.new()
var grid := HullGrid.new()
var groups: Array = []       # {id, name, mode: 0 手で撃つ / 1〜100 自動 (レーザーの充電 %), parent}
var aiming := false
var aim := Vector3.FORWARD   # 狙う向き (世界の座標)
var lock: Dictionary = {}    # 目標。{} = 無し
var foes: Array[Dictionary] = []
var wave := 0
var level := "normal"
var hp := 0.0
var hp_max := 1.0
var parts: Array[Dictionary] = []     # 重要区画・射撃レーダー・砲塔 {key, kind, label, pos, r, max, hp, fix, group}
var auto_repair := true
var practice := false
var dock: SpaceDock          # 宇宙の港 (演習や自動操艦のときは離れる)
var maneuver := "off"        # 自動操艦 (MANEUVERS)

var _shots: Array[Dictionary] = []
var _sparks: Array[Dictionary] = []
var _beams: Array[Dictionary] = []
var _light: ArmsLight
var _tracers: MultiMeshInstance3D
var _glow: MultiMeshInstance3D
var _pool: Array[MeshInstance3D] = []
var _task := -1
var _clear_task := -1
var _clear: GunClear
var _tris := PackedVector3Array()
var _wait := 0.0             # 次の波まで
var _main_cal := 0.0
var _t := 0.0
var _fix_t := 0.0
var _drift := Vector3.ZERO   # 演習の場に対する艦の速さ (世界の座標)
var _seen := []              # 前のコマの艦の速さ [測り方, 値]
var _prey := {}              # 自動操艦が主砲を向ける相手 (いちばん多くの砲が狙っている敵)
var _prey_t := 0.0
var _pose := Vector2.INF     # 選んだ構え [敵を見る横の角, 船首の上げ下げ] (°)
var _dodge := Vector3.ZERO    # 敵の弾をよける向きと強さ (世界の座標、1 で全力)
var _dodge_t := 0.0
var _open := {}              # 船体に邪魔されずに撃てるか [砲塔, 横 15° ごと, 上下 10° ごと] → bool
var _best := Basis.IDENTITY
var _best_t := 0.0
var _hand_t := 0.0
var _spots: Array[Dictionary] = []    # 被弾の跡 {q (艦の座標), dmg, half, hole}
var _ember_t := 0.0
var _ships := {}             # 航行中の船 → 目標


# ---------------------------------------------------------------- 設定

static func num(c: Dictionary, k: String, def := 0.0) -> float:
	var v = c.get(k)
	return float(v) if v is float or v is int else def


static func reload_of(c: Dictionary) -> float:
	var v := num(c, "reload")
	if v > 0.0:
		return v
	var cal := num(c, "caliber", 381.0)
	if String(c.get("kind", "")) == "laser":
		return snappedf(1.5 + cal * 0.02, 0.1)
	return snappedf((3.0 + cal * 0.065) * float({"rail": 1.5, "coil": 1.2}.get(c.get("type", "ap"), 1.0)), 0.1)


static func range_of(c: Dictionary) -> float:
	var v := num(c, "range")
	return v if v > 0.0 else 2.0e6 if String(c.get("kind", "")) == "laser" else float(TYPES[c.get("type", "ap")][1]) * 30.0


static func traverse_of(c: Dictionary) -> float:
	var v := num(c, "traverseRate")
	return v if v > 0.0 else roundf(clampf(40.0 - num(c, "caliber", 381.0) * 0.06, 5.0, 45.0))


static func elev_rate_of(c: Dictionary) -> float:
	var v := num(c, "elevRate")
	return v if v > 0.0 else roundf(traverse_of(c) * 0.7)


static func damage(type: String, cal: float, power := 1.0) -> float:
	return 10.0 * pow(maxf(cal, 1.0) / 100.0, 1.6) * float(TYPES[type][3]) * power


static func group_name(label: String) -> String:
	var m := RegEx.create_from_string("主砲|副砲|高角砲|両用砲|機銃|機関砲|ミサイル|魚雷|レーザー砲").search(label)
	return m.get_string() if m else "その他"


## 名前の比べ方: 前のシムは部品の名前の「.」を消し、Godot は「_」に替えるので、どちらも除いて比べる
static func _plain(s: String) -> String:
	return s.replace(".", "").replace("_", "").replace(" ", "")


## 砲塔 m に決めてある項目 (無ければ空)
static func own_cfg(w: Dictionary, m: Dictionary) -> Dictionary:
	var all: Dictionary = w.get("mounts", {})
	for k: String in [m.key, m.label]:
		if all.has(k):
			return all[k]
		for q: String in all:
			if _plain(q) == _plain(k):
				return all[q]
	return {}


## 砲塔 m の設定。決めていない項目は既定値で埋める
static func mount_cfg(w: Dictionary, m: Dictionary) -> Dictionary:
	var c := {"kind": "kinetic", "type": "ap", "caliber": 0.0, "reload": 0.0, "color": "#ff3a2a", "yawMin": -150.0, "yawMax": 150.0, "elevMin": -5.0, "elevMax": 40.0,
		"traverseRate": 0.0, "elevRate": 0.0, "range": 0.0, "group": ""}
	var own := own_cfg(w, m)
	for k: String in own:
		if own[k] != null:
			c[k] = own[k]
	if not KINDS.has(c.kind):
		c.kind = "kinetic"
	if (c.type in LASERS) != (c.kind == "laser") or not TYPES.has(c.type):
		c.type = "pulse" if c.kind == "laser" else "ap"
	if num(c, "caliber") <= 0.0:
		c.caliber = float(m.cal)
	if c.yawMax < c.yawMin:
		c.merge({"yawMin": c.yawMax, "yawMax": c.yawMin}, true)
	if c.elevMax < c.elevMin:
		c.merge({"elevMin": c.elevMax, "elevMax": c.elevMin}, true)
	return c


func setup(rocket: Rocket) -> void:
	r = rocket
	cfg = r.rs.weapons
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var vis := r.get_node_or_null("Visual") as Node3D
	if vis:
		rig.setup(r, vis)
		if has_guns():
			_make_grid()
	for g: Dictionary in cfg.get("groups", []):
		groups.append({"id": String(g.get("id", "")), "name": String(g.get("name", "グループ")), "mode": int(num(g, "autoPower", 50.0)) if g.get("autoFire", false) else 0,
			"power": int(num(g, "autoPower", 50.0)), "parent": String(g.parent) if g.get("parent") else ""})
	var all := groups
	groups = groups.filter(func(g): return not all.any(func(x): return x.id == g.parent))      # 画面で扱うのは、いちばん上のグループだけ
	for m in rig.mounts:
		var c := mount_cfg(cfg, m)
		m["c"] = c
		m.cal = float(c.caliber)
		m["lo"] = deg_to_rad(c.yawMin)
		m["hi"] = deg_to_rad(c.yawMax)
		m["emin"] = deg_to_rad(c.elevMin)
		m["emax"] = deg_to_rad(c.elevMax)
		m["laser"] = c.kind == "laser"
		m["speed"] = float(TYPES[c.type][1])
		m["reach"] = range_of(c)
		m["reload_s"] = reload_of(c)
		var load := PackedFloat32Array()
		load.resize((m.muzzles as PackedVector3Array).size())
		m["load"] = load
		m["state"] = State.IDLE
		m["target"] = {}
		m["pick"] = randf() * 0.5
		m["block_t"] = 0.0
		m["shut"] = false
		m["bad"] = {}
		m["color"] = Color.from_string(String(c.color), Color.RED)
		# グループの中のグループは、親をたどる
		var chain := [String(c.group)]
		for i in 16:
			var up := all.filter(func(g): return g.id == chain[-1] and g.parent != "")
			if up.is_empty():
				break
			chain.append(up[0].parent)
		m["g"] = _group(chain[-1], m.label)
		m["chain"] = chain + [m.g.id]
		_main_cal = maxf(_main_cal, m.cal)
	_make_parts()


## 船体の升目を、別のスレッドで作る
func _make_grid() -> void:
	var vis := r.get_node_or_null("Visual") as Node3D
	if vis == null or grid.ready() or _task >= 0:
		return
	_tris = DeckMap.triangles(r, vis, rig.turret_nodes())
	_task = WorkerThreadPool.add_task(func(): grid.build(_tris), false, "船体の升目")
	if has_guns():
		GunClear.pair(rig.mounts)
		_clear = GunClear.new()
		_clear_task = _clear.start(_tris, GunClear.shapes(rig.mounts), get_tree(), _clear_done)


## 砲身が船体やほかの砲塔に当たらない範囲ができた
func _clear_done(c: GunClear) -> void:
	if _clear_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_clear_task)
		_clear_task = -1
	for i in mini(c.gaps.size(), rig.mounts.size()):
		GunClear.apply(rig.mounts[i], c.gaps[i])


func _exit_tree() -> void:
	if _clear:
		_clear.stop = true
	if _clear_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_clear_task)
		_clear_task = -1
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _group(id: String, label: String) -> Dictionary:
	for g in groups:
		if g.id == id and id != "":
			return g
	var nm := group_name(label)
	for g in groups:
		if g.name == nm:
			return g
	groups.append({"id": "auto:" + nm, "name": nm, "mode": 0, "power": 50, "parent": ""})
	return groups[-1]


func has_guns() -> bool:
	return not rig.mounts.is_empty()


func _size() -> float:
	return maxf(r.rs.hull.size.z, 1.0)


## モデルの座標 → 艦の座標
func _local(p: Vector3) -> Vector3:
	return p - Vector3(0, 0, r._cg) - r._cxy


func _make_parts() -> void:
	var s := _size()
	hp_max = maxf(200.0, 40.0 * s)
	hp = hp_max
	parts.clear()
	var seen := {}
	for v: Dictionary in r.rs.vitals:
		seen[v.kind] = int(seen.get(v.kind, 0)) + 1
		var many: bool = r.rs.vitals.filter(func(x): return x.kind == v.kind).size() > 1
		parts.append({"kind": v.kind, "label": VITALS[v.kind] + (str(seen[v.kind]) if many else ""), "pos": _local(v.pos), "r": v.r if v.r > 0.0 else maxf(1.0, s * 0.04), "max": hp_max * 0.05, "group": v.group})
	for d in rig.directors:
		parts.append({"kind": "director", "label": d.label, "pos": d.pivot, "r": maxf(2.0, s * 0.02), "max": hp_max * 0.02, "group": ""})
	for m in rig.mounts:
		var p := {"kind": "turret", "label": m.label, "pos": m.pivot, "r": maxf(maxf(float(m.len) * 0.5, m.cal * 0.015), 1.5), "max": hp_max * (0.03 if m.cal >= 200.0 else 0.012), "group": ""}
		parts.append(p)
		m["part"] = p
	for p in parts:
		p["hp"] = p.max
		p["fix"] = -1.0


## 種類 kind の区画の働き (0〜1)。いちばん傷んでいるもの
func works(kind: String, chain := []) -> float:
	var e := 1.0
	for p in parts:
		if p.kind == kind and (chain.is_empty() or p.group == "" or p.group in chain):
			e = minf(e, p.hp / p.max)
	return e


# ---------------------------------------------------------------- 狙う

func start_aim() -> void:
	if not has_guns():
		message.emit("この宇宙船には砲がありません（名前に「砲塔」の入った部品が砲になります）")
		return
	aiming = true
	aim = -r.global_basis.z
	if lock.is_empty():
		next_target()
	changed.emit()


func stop_aim() -> void:
	aiming = false
	lock = {}
	changed.emit()


## 照準の視点の位置 (艦の座標): いちばん高い射撃レーダー・測距儀の上。無ければ船体のいちばん上
func eye() -> Vector3:
	var best := Vector3.INF
	for d in rig.directors:
		if best == Vector3.INF or d.pivot.y > best.y:
			best = d.pivot
	var b := r.rs.hull
	if best == Vector3.INF:
		best = _local(Vector3(b.get_center().x, b.end.y, b.get_center().z))
	if grid.ready():
		for i in 60:      # 装置や屋根の中から出るまで上げる
			if not grid.has(best) and not grid.has(best + Vector3(0, 0, -grid.cell)):
				break
			best.y += grid.cell * 0.5
	return best + Vector3(0, 0.01 * _size(), 0)


func targets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in foes:
		if f.hp > 0.0:
			out.append(f)
	for s in _ships:
		out.append(_ships[s])
	return out


func alive(t: Dictionary) -> bool:
	return not t.is_empty() and t.hp > 0.0


## 見ている向きにいちばん近い目標。もう一度押すと次に近いもの
func next_target() -> void:
	var list := targets().filter(func(t): return t.cls != "ms")
	if list.is_empty():
		if aiming:
			message.emit("目標がいません。「演習」を始めると敵が出ます")
		lock = {}
		return
	list.sort_custom(func(a, b): return a.p.angle_to(aim) < b.p.angle_to(aim))
	lock = list[1] if list.size() > 1 and is_same(list[0], lock) else list[0]
	changed.emit()


## 相手が動く分を先取りした向き [向き, 距離, 時間]。届かなければ空
static func lead(p: Vector3, v: Vector3, speed: float) -> Array:
	var a := v.dot(v) - speed * speed
	var b := 2.0 * p.dot(v)
	var c := p.dot(p)
	var t := -1.0
	if absf(a) < 1.0e-9:
		t = -c / b if b != 0.0 else -1.0
	else:
		var d := b * b - 4.0 * a * c
		if d >= 0.0:
			for x: float in [(-b - sqrt(d)) / (2.0 * a), (-b + sqrt(d)) / (2.0 * a)]:
				if x > 0.0 and (t < 0.0 or x < t):
					t = x
	if t <= 0.0:
		return []
	var q := p + v * t
	return [q.normalized(), q.length(), t]


## 砲 m が目標 t を撃つときの向き (世界) と距離
func _solve(m: Dictionary, t: Dictionary) -> Array:
	var p: Vector3 = t.p - r.global_basis * (m.pivot as Vector3)
	return [p.normalized(), p.length(), 0.0] if m.laser else lead(p, t.v, m.speed)


## 向き d (世界) の [旋回角, 仰角]。範囲の外なら空
func _angles(m: Dictionary, d: Vector3) -> Array:
	return _angles_in(m, r.global_basis.inverse() * d)


func _angles_in(m: Dictionary, d: Vector3) -> Array:
	var a := WeaponRig.angles_to(m, d)
	if m.hi - m.lo > TAU - 0.002:      # ひと回りできる砲塔は、近い方へ回る
		return [m.yaw + wrapf(a.x - m.yaw, -PI, PI), a.y] if a.y >= m.emin - 1.0e-6 and a.y <= m.emax + 1.0e-6 else []
	for y: float in [a.x, a.x + TAU, a.x - TAU]:
		if y >= m.lo - 1.0e-6 and y <= m.hi + 1.0e-6:
			return [y, a.y] if a.y >= m.emin - 1.0e-6 and a.y <= m.emax + 1.0e-6 else []
	return []


func _can(m: Dictionary, t: Dictionary) -> bool:
	if not alive(t) or float(m.bad.get(t.id, 0.0)) > _t:
		return false
	var s := _solve(m, t)
	return not s.is_empty() and s[1] <= m.reach and not _angles(m, s[0]).is_empty()


## 砲ごとの目標: 手で撃つ砲は照準の目標。自動の砲は、小さい砲なら近い目標 (ミサイルも)、大きい砲なら照準の目標か大きい艦
func _choose(m: Dictionary, near: Array) -> Dictionary:
	var main := lock if alive(lock) else {}
	if m.g.mode == 0:
		return main
	var big: bool = m.cal >= maxf(200.0, _main_cal * 0.7)
	if big and not main.is_empty() and _can(m, main):
		return main
	var other := {}
	for t: Dictionary in near:
		if big and t.cls == "ms" or not _can(m, t):
			continue
		if big == (t.cls in ["bb", "ca", "cv", "sea"]):
			return t
		if other.is_empty():
			other = t
	return main if not main.is_empty() and _can(m, main) else other if not other.is_empty() else main


func _aim_guns(dt: float) -> void:
	var xf := r.global_basis
	var near: Array = []
	if aiming:
		near = targets()
		near.sort_custom(func(a, b): return a.p.length_squared() < b.p.length_squared())
		var d := xf.inverse() * aim
		_aim_directors(atan2(-d.x, -d.z), dt)
	else:
		_aim_directors(0.0, dt)
	var charge := 0.3 + 0.7 * works("engine")
	for m in rig.mounts:
		for i in m.load.size():
			m.load[i] = maxf(m.load[i] - dt * (charge if m.laser else 1.0), 0.0)
		m.recoil = maxf(m.recoil - dt * 0.4 * m.len * 0.1, 0.0)
		m.pick -= dt
		if m.pick <= 0.0:
			m.pick = 0.4 + randf() * 0.2
			m.target = _choose(m, near) if aiming else {}
		var yaw := 0.0
		var elev: float = m.barrels[0].elev0 if not m.barrels.is_empty() else 0.0
		var st := State.IDLE
		if aiming:
			var t: Dictionary = m.target
			var s := _solve(m, t) if alive(t) else [aim, 0.0, 0.0]
			var a := _angles(m, s[0]) if not s.is_empty() and s[1] <= m.reach else []
			if a.is_empty():
				st = State.NONE
			else:
				yaw = a[0]
				elev = a[1]
				st = State.MOVING
		var w: float = m.part.hp / m.part.max
		var k := 0.0 if w < JAM else 0.5 + 0.5 * w
		var to := GunClear.step(m, yaw, elev, deg_to_rad(traverse_of(m.c)) * k, deg_to_rad(elev_rate_of(m.c)) * k, dt)
		var ny := to.x
		var ne := to.y
		if st == State.MOVING and absf(ny - yaw) < 0.009 and absf(ne - elev) < 0.009:
			m.block_t -= dt
			if m.block_t <= 0.0 and grid.ready():
				m.block_t = 0.25
				m.shut = _shut(m)
				if m.shut and alive(m.target) and m.g.mode > 0:
					m.bad[m.target.id] = _t + 3.0
			st = State.BLOCKED if m.shut else State.READY if _ready_barrel(m) >= 0 else State.RELOAD
		elif st == State.MOVING and absf(ny - yaw) < 0.009 and not GunClear.fits(m, yaw, elev):
			st = State.BLOCKED      # この向きでは、狙う仰角にすると砲身が何かに当たる
			if alive(m.target) and m.g.mode > 0:
				m.bad[m.target.id] = _t + 3.0
		m.state = st
		if m.hi - m.lo > TAU - 0.002 and absf(ny) > PI:
			ny = wrapf(ny, -PI, PI)
		if absf(ny - m.yaw) > 1.0e-5 or absf(ne - m.elev) > 1.0e-5 or m.recoil > 0.0:
			rig.set_angles(m, ny, ne, m.recoil)


## 射撃レーダー・測距儀を、狙う方へ毎秒 30° で回す
func _aim_directors(yaw: float, dt: float) -> void:
	for d in rig.directors:
		var c: Dictionary = (cfg.get("directors", {}) as Dictionary).get(d.label, {})
		var lo := deg_to_rad(num(c, "yawMin", -180.0))
		var hi := deg_to_rad(num(c, "yawMax", 180.0))
		var full := hi - lo > 6.28
		var to: float = d.yaw + wrapf(yaw - d.yaw, -PI, PI) if full else clampf(yaw, lo, hi)
		var y := move_toward(d.yaw, to, deg_to_rad(30.0) * dt)
		if absf(y - d.yaw) > 1.0e-5:
			d.yaw = wrapf(y, -PI, PI) if full else y
			WeaponRig._put(d.joint, WeaponRig._about(d.pivot, Vector3.UP, d.yaw))


func _shut(m: Dictionary) -> bool:
	var d := WeaponRig.dir_of(m, m.yaw, m.elev)
	for p in rig.muzzles(m):
		if grid.blocked(p, d):
			return true
	return false


## 撃てる砲身の番号。無ければ -1
func _ready_barrel(m: Dictionary) -> int:
	if m.part.hp / m.part.max < NO_FIRE:
		return -1
	var need := maxf(m.g.mode / 100.0, MIN_CHARGE)
	for i in m.load.size():
		if m.has("cut") and m.cut.has(i):
			continue
		if (1.0 - m.load[i] / m.reload_s >= need - 1.0e-6) if m.laser else m.load[i] <= 0.0:
			return i
	return -1


# ---------------------------------------------------------------- 撃つ

## 狙いの合った砲を全部撃つ (一斉射撃)。撃った門数を返す
func fire() -> int:
	if not aiming:
		start_aim()
		return 0
	var n := 0
	for m in rig.mounts:
		if m.state == State.READY:
			n += _volley(m)
	if n == 0 and has_guns():
		message.emit("撃てる砲がありません（%s）" % ("装填中" if rig.mounts.any(func(m): return m.state == State.RELOAD) else "旋回中" if rig.mounts.any(func(m): return m.state == State.MOVING) else "向けられないか、射程の外です"))
	return n


func _volley(m: Dictionary) -> int:
	var n := 0
	var tips := rig.muzzles(m)
	while true:
		var i := _ready_barrel(m)
		if i < 0:
			break
		_shoot(m, tips[mini(i, tips.size() - 1)], i)
		n += 1
	return n


func _shoot(m: Dictionary, tip: Vector3, i: int) -> void:
	var power: float = clampf(1.0 - m.load[i] / m.reload_s, 0.0, 1.0) if m.laser else 1.0
	m.load[i] = m.reload_s
	var p := r.global_basis * tip
	var t: Dictionary = m.target
	var d := r.global_basis * WeaponRig.dir_of(m, m.yaw, m.elev)
	if alive(t):       # 砲口ごとに、目標へ合わせる
		var s: Array = [(t.p - p).normalized()] if m.laser else lead(t.p - p, t.v, m.speed)
		if not s.is_empty() and s[0].angle_to(d) < 0.05:
			d = s[0]
	# 火器統制装置・射撃レーダーが傷んでいると、狙いが散る
	var off := deg_to_rad((1.0 - works("fcs", m.chain)) * 1.5 + (1.0 - works("director")) * 0.8)
	d = _scatter(d, off + (0.0 if m.laser else 0.0004))
	var cal: float = m.cal
	if m.laser:
		var len := minf(m.reach, 1.0e5)
		var h := _first_hit(p, p + d * len, 0.0)
		if not h.is_empty():
			len = h.d
		_beam(p, d, len, maxf(cal * 0.0015 * power, 0.05), m.color, m.speed, tip)
		if not h.is_empty():
			_strike(h.t, p + d * len, damage(m.c.type, cal, power), d, cal)
	else:
		_shots.append({"p": p, "v": d * float(m.speed), "left": minf(m.reach / float(m.speed), 90.0), "dmg": damage(m.c.type, cal), "cal": cal, "col": TYPES[m.c.type][2], "foe": false})
		m.recoil = minf(0.1 * m.len, cal * 0.0028)
		_spark(p + d * cal * 0.012, d * cal * 0.1, cal * 0.02, cal * 0.05, 0.18, TYPES[m.c.type][2], cal * 0.012)
		if sea_fx and r.height_now < 20000.0:
			sea_fx.muzzle(r.global_position + p, d, cal, r.linear_velocity)


static func _scatter(d: Vector3, a: float) -> Vector3:
	if a <= 0.0:
		return d
	var s := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized()
	return d.rotated(s, randf_range(-a, a)).rotated(d, randf() * TAU).normalized()


## 自分の弾・光線の道筋 a→b に最初に当たる目標 {t, d}。grow: 弾と目標が動く分の余裕
func _first_hit(a: Vector3, b: Vector3, dt: float) -> Dictionary:
	var out := {}
	var L := a.distance_to(b)
	var d := (b - a) / maxf(L, 1.0e-6)
	for t in targets():
		if t.cls == "sea":
			if a.distance_squared_to(t.p) > pow(L + 600.0, 2.0) or not is_instance_valid(t.node):
				continue
			var q := NavalGuns.hit_ship(t.node, r.global_position + a, r.global_position + b)
			if q != Vector3.INF:
				var x := a.distance_to(q - r.global_position)
				if out.is_empty() or x < out.d:
					out = {"t": t, "d": x}
			continue
		# 目標が 1 コマで動く分は、相対の道筋で見る
		var o: Vector3 = t.p - a
		var u: Vector3 = (b - a) - t.v * dt
		var l := u.length()
		u /= maxf(l, 1.0e-6)
		var along := o.dot(u)
		if along < -t.size or along > l + t.size:
			continue
		if (o - u * along).length() < t.size:
			var x := clampf(o.dot(d) - t.size * 0.3, 0.0, L)
			if out.is_empty() or x < out.d:
				out = {"t": t, "d": x}
	return out


func _strike(t: Dictionary, p: Vector3, dmg: float, d: Vector3, cal: float) -> void:
	_burst(p, clampf(cal * 0.05, 2.0, 25.0), Color(1.0, 0.75, 0.4), t.v)
	if t.cls == "sea":
		var he := 2.5 * pow(cal / 100.0, 3.0)
		var q := r.global_position + p
		if sea_fx:
			sea_fx.explosion(q, he)
		if is_instance_valid(t.node):
			t.node.call("apply_shell", q, d, cal * 0.001, he)
		return
	t.hp -= dmg
	if t.hp <= 0.0:
		_destroy(t)


func _destroy(t: Dictionary) -> void:
	t.hp = 0.0
	var s: float = SpaceFoes.CLASSES[t.cls].size[0]
	for i in 5 if t.cls != "ms" else 1:
		_burst(t.p + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * s * 0.5, s * randf_range(0.25, 0.5), Color(1.0, 0.65, 0.3), t.v)
	if is_instance_valid(t.node):
		t.node.queue_free()
	if t.cls != "ms" and practice:
		var left := foes.filter(func(f): return f.hp > 0.0 and f.cls != "ms").size()
		message.emit("%s撃破（残り %d）" % [t.label, left])
		if left == 0:
			_wait = 8.0
			message.emit("第 %d 波を全滅させました。まもなく次の波が来ます" % wave)
	if is_same(lock, t):
		lock = {}
		if aiming:
			next_target()


# ---------------------------------------------------------------- 演習の敵

func start_practice(lv := level) -> void:
	stop_practice()
	if dock:
		dock.let_go()
	level = lv
	practice = true
	_drift = Vector3.ZERO
	_seen = []
	wave = 0
	_make_grid()
	_make_parts_again()
	_next_wave()


func _make_parts_again() -> void:
	hp = hp_max
	for p in parts:
		p.hp = p.max
		p.fix = -1.0
	if not _spots.is_empty():
		_spots.clear()
		DamageFx.clear(r)
	for m in rig.mounts:
		if m.has("cut"):
			for i: int in m.cut:
				BarrelCut.restore(m.barrels[i].joint.node)
			m.erase("cut")


func stop_practice() -> void:
	set_maneuver("off")
	for f in foes:
		if is_instance_valid(f.node):
			f.node.queue_free()
	foes.clear()
	_shots = _shots.filter(func(s): return not s.foe)
	practice = false
	_wait = 0.0
	lock = {}
	r.health = 1.0
	_make_parts_again()
	changed.emit()


func _next_wave() -> void:
	wave += 1
	_wait = 0.0
	# 前の波が残っていなければ、演習の場を今の艦の速さに合わせ直す
	if foes.is_empty():
		_drift = Vector3.ZERO
	var L: Dictionary = SpaceFoes.LEVELS[level]
	var reach := 0.0
	for m in rig.mounts:
		reach = maxf(reach, m.reach)
	reach = reach if reach > 0.0 else 30000.0
	var yb := Basis(Vector3.UP, atan2(r.global_basis.z.x, r.global_basis.z.z)) if absf(r.global_basis.z.y) < 0.9 else r.global_basis
	var count := {}
	for gi in 3:
		var yaw: float = [35.0, -70.0, 150.0][gi] + (wave - 1) * 47.0
		var d := yb * (Basis(Vector3.UP, deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad([5.0, 0.0, 10.0][gi])) * Vector3.FORWARD)
		var c := d * clampf(reach * [0.25, 0.5, 0.8][gi], 3000.0, 30000.0)
		for k in roundi(L.count / 3.0):
			var cls := SpaceFoes.pick(L.weights)
			_foe(cls, c + (Vector3(randf(), randf(), randf()) - Vector3.ONE * 0.5) * (2000.0 if cls == "ac" else 3000.0))
			count[cls] = int(count.get(cls, 0)) + 1
	var t := PackedStringArray()
	for k: String in SpaceFoes.CLASSES:
		if count.has(k):
			t.append("%s %d" % [SpaceFoes.CLASSES[k].label, count[k]])
	message.emit("演習 第 %d 波（%s）: %s" % [wave, L.label, "・".join(t)])
	if aiming:
		next_target()
	changed.emit()


var _ids := 0


func _foe(cls: String, p: Vector3, v := Vector3.ZERO) -> Dictionary:
	var c: Dictionary = SpaceFoes.CLASSES[cls]
	var n := MeshInstance3D.new()
	n.mesh = SpaceFoes.mesh(cls)
	n.position = p
	add_child(n)
	var rnd := func(a: Array) -> float: return randf_range(a[0], a[1])
	_ids += 1
	var type: String = c.types[randi() % c.types.size()]
	var f := {"id": _ids, "cls": cls, "label": c.label, "node": n, "p": p, "v": v, "o": v + _drift, "hp": c.hp, "max": c.hp, "size": 26.0 if cls == "ms" else c.size[0] * 0.45, "type": type, "cal": rnd.call(c.cal),
		"reload": rnd.call(c.reload), "far": rnd.call(c.standoff), "rel": c.rel * randf_range(0.8, 1.2), "turn": 1.0 if randf() < 0.5 else -1.0, "left": 60.0, "spd": 500.0, "top": rnd.call(c.ikn) * GravityShip.IKN, "out": 0}
	f["load"] = 2.0 + randf() * f.reload
	f["ms_t"] = 8.0 + randf() * (c.missile[1] if c.has("missile") else 0.0)
	f["fly_t"] = 4.0 + randf() * 6.0
	f["col"] = [Color("ff3a2a"), Color("3aff6a"), Color("c050ff"), Color("ffe23a")][randi() % 4]
	foes.append(f)
	return f


## 艦の速さが変わった分を _drift に足し、飛んでいる弾と火花から引く
func _own_motion() -> void:
	var g := r as GravityShip
	var now := []
	if g and g.lit:
		now = ["field", g.rel_velocity()]
	elif r.high and not r.over_ground(50000.0) and r.height_now > 50000.0:
		now = ["free", r.pushed]
	else:
		now = ["ground", r.linear_velocity]
	now.append(Solar.main)
	var was := _seen
	_seen = now
	if was.is_empty() or was[0] != now[0] or was[2] != now[2]:
		return
	var dv: Vector3 = now[1] - was[1]
	if dv == Vector3.ZERO:
		return
	_drift += dv
	for s in _shots:
		s.v -= dv
	for s in _sparks:
		s.v -= dv


func _move_foes(dt: float) -> void:
	var low := -r.height_now + 300.0
	var many := foes.size() > 110
	# 艦が戦いの速さを大きく変えたままなら (軌道の速さから減速したときなど)、敵の隊形も、自分の機関でゆっくりその速さに合わせる。
	# 短い加減速や旋回には付いてこない
	var off := _drift.length()
	if off > 800.0:
		var k := _drift / off * minf((off - 800.0) * 0.1, 150.0) * dt
		_drift -= k
		for t in foes:
			t.o -= k
	for t: Dictionary in foes.duplicate():
		if t.hp <= 0.0:
			continue
		var c: Dictionary = SpaceFoes.CLASSES[t.cls]
		var p: Vector3 = t.p
		var dist := p.length()
		var to := -p / maxf(dist, 1.0)
		var want: Vector3
		if t.cls == "ms":
			t.left -= dt
			t.spd = minf(t.rel, t.spd + 250.0 * dt)
			want = to * t.spd
		elif dist > t.far * 3.0:
			want = to * maxf(t.rel * 3.0, (dist - t.far * 2.0) / 3.0)
		elif dist > t.far * 1.15:
			want = to * t.rel
		else:
			var side := to.cross(Vector3.UP)
			side = side.normalized() if side.length() > 0.001 else Vector3.RIGHT
			want = side * t.turn * minf(t.rel * 0.7, t.far * 0.15) + to * clampf((dist - t.far) * 0.05, -t.rel, t.rel)
		# 間合いの中では自分の速さで動き、離されると、艦の速さに向けて自分の機関で追う。
		# 間に合うまで遅れるので、艦の加速に引っ張られては見えない
		want += _drift * (1.0 if t.cls == "ms" else smoothstep(t.far, t.far * 2.0, dist))
		want = want.limit_length(t.top)
		t.o = (t.o as Vector3).lerp(want, 1.0 - exp(-dt / c.tau))
		t.v = t.o - _drift
		t.p = p + t.v * dt
		if t.p.y < low and t.cls != "ms":
			t.p.y = low
		var n: MeshInstance3D = t.node
		n.position = t.p
		if t.o.length() > 1.0 and absf(t.o.normalized().y) < 0.999:      # 船首は、自分の進む向き
			n.basis = Basis.looking_at(t.o)
		if t.cls == "ms":
			_spark(t.p, -_drift, 5.0 + dist * 0.0015, 1.0, 0.1, Color(1.0, 0.7, 0.35))
			var h := _own_hit(p, t.p)
			if h != Vector3.INF:
				_hurt(h, 60.0 * SpaceFoes.LEVELS[level].dmg, (t.p - p).normalized())
				_destroy(t)
			elif t.left <= 0.0:
				_destroy(t)
			continue
		t.load -= dt
		if t.load <= 0.0 and dist < c.range:
			t.load = t.reload * randf_range(0.85, 1.15)
			for g in c.guns:
				_foe_fire(t, c.range)
		if c.has("missile"):
			t.ms_t -= dt
			if t.ms_t <= 0.0:
				t.ms_t = randf_range(c.missile[0], c.missile[1])
				if dist < c.missile[3] and not many:
					for i in int(c.missile[2]):
						_foe("ms", t.p + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * t.size, t.v)
		if c.has("planes"):
			t.fly_t -= dt
			if t.fly_t <= 0.0 and t.out < c.planes and not many:
				t.fly_t = randf_range(7.0, 12.0)
				t.out += 1
				_foe("ac", t.p + Vector3(randf() - 0.5, 0.5, randf() - 0.5) * 120.0, t.v)
	foes = foes.filter(func(f): return f.hp > 0.0)


func _foe_fire(t: Dictionary, reach: float) -> void:
	var laser: bool = t.type in LASERS
	var speed: float = TYPES[t.type][1]
	var s: Array = [-(t.p as Vector3).normalized()] if laser else lead(-t.p, -t.v, speed)
	if s.is_empty():
		return
	# 遠いほど外れやすい
	var d := _scatter(s[0], deg_to_rad(0.15 + minf(1.2, t.p.length() / 20000.0)))
	var dmg := damage(t.type, t.cal) * float(SpaceFoes.LEVELS[level].dmg)
	if laser:
		var h := _own_hit(t.p, t.p + d * reach)
		_beam(t.p, d, t.p.distance_to(h) if h != Vector3.INF else minf(reach, t.p.length() * 1.5), maxf(0.3, t.cal * 0.0015), t.col, 0.25, null, h != Vector3.INF)
		if h != Vector3.INF:
			_hurt(h, dmg, d)
	else:
		_shots.append({"p": t.p, "v": t.v + d * speed, "left": minf(60.0, reach / speed), "dmg": dmg, "cal": t.cal, "col": Color(1.0, 0.32, 0.32), "foe": true})


## 道筋 a→b が自分の船体に当たる点
func _own_hit(a: Vector3, b: Vector3) -> Vector3:
	if not grid.ready() or a.length() > a.distance_to(b) + _size():
		return Vector3.INF
	var inv := r.global_basis.inverse()
	var h := grid.hit(inv * a, inv * b)
	return r.global_basis * h if h != Vector3.INF else h


# ---------------------------------------------------------------- 被弾と応急修理

func _hurt(p: Vector3, dmg: float, dir := Vector3.ZERO) -> void:
	if hp <= 0.0 or not practice:
		return
	dmg *= 2.0 - works("defense")
	hp = maxf(hp - dmg, 0.0)
	_burst(p, clampf(sqrt(dmg) * 0.8, 2.0, 20.0), Color(1.0, 0.5, 0.3))
	var q := r.global_basis.inverse() * p
	_scar(q, dmg, r.global_basis.inverse() * dir)
	for x in parts:
		var d: float = q.distance_to(x.pos)
		if d > x.r * 2.0:
			continue
		var was: float = x.hp / x.max
		x.hp = maxf(x.hp - dmg * (1.0 if d <= x.r else 2.0 - d / x.r) * 0.9, 0.0)
		if x.fix >= 0.0:
			x.fix = 0.0      # 修理中に当たると、やり直し
		var e: float = x.hp / x.max
		if x.kind != "turret" and ceili(was * 4.0) != ceili(e * 4.0):
			message.emit("%sに被弾（働き %d%%）" % [x.label, floori(e * 100.0)])
	if hp <= 0.0:
		message.emit("大破しました。演習を終えます（第 %d 波）" % wave)
		stop_practice.call_deferred()


## 被弾の跡: 同じ所に当たり続けると穴が開く。砲身をかすめた弾は、砲身を折る
func _scar(q: Vector3, dmg: float, dir: Vector3) -> void:
	var s := _size()
	var half := maxf(grid.cell * 1.3, s * 0.009)
	var spot := {}
	for x in _spots:
		if q.distance_to(x.q) < half * 1.6:
			spot = x
			break
	if spot.is_empty():
		if _spots.size() >= 60:
			_spots.remove_at(0)
		spot = {"q": q, "dmg": 0.0, "hole": false, "t": 25.0}
		_spots.append(spot)
	spot.dmg += dmg
	if not spot.hole and spot.dmg > hp_max * 0.006:
		spot.hole = true
		var n := Vector3.ZERO      # 外の向き: 空いている升目の側
		for x in range(-2, 3):
			for y in range(-2, 3):
				for z in range(-2, 3):
					var o := Vector3(x, y, z)
					if not grid.has(q + o * grid.cell):
						n += o
		if n.length() < 1.0 or dir != Vector3.ZERO and n.dot(dir) > 0.0:
			n = -dir if dir != Vector3.ZERO else Vector3.UP
		var k := half * clampf(sqrt(spot.dmg / (hp_max * 0.006)), 1.0, 2.0)
		DamageFx.add_mark(r, q, n.normalized(), Vector2(k, k * randf_range(0.75, 1.0)), "hole")
	if dir == Vector3.ZERO or dmg < hp_max * 0.002:
		return
	for m in rig.mounts:
		if m.joint.is_empty() or m.joint.bone >= 0 or q.distance_to(m.pivot) > m.len * 1.6 + half:
			continue
		var ry := WeaponRig._about(m.pivot, m.axis, m.yaw)
		var d := WeaponRig.dir_of(m, m.yaw, m.elev)
		for i in m.barrels.size():
			var b: Dictionary = m.barrels[i]
			if b.joint.bone >= 0 or m.has("cut") and m.cut.has(i) or (b.tips as PackedVector3Array).is_empty():
				continue
			var root: Vector3 = ry * (b.root as Vector3)
			var L := (b.tips[0] as Vector3).distance_to(b.root)
			var c := Geometry3D.get_closest_points_between_segments(q - dir * L * 2.0, q, root, root + d * L)
			var t := (c[1] - root).dot(d) / maxf(L, 0.01)
			if c[0].distance_to(c[1]) < m.cal * 0.002 + half * 0.35 and t > 0.08 and t < 0.97:
				if not m.has("cut"):
					m["cut"] = {}
				m.cut[i] = t
				BarrelCut.cut(b.joint.node, r.global_transform, root, d, L * t)
				message.emit("%s: 砲身が折れました" % m.label)
				if m.cut.size() >= m.barrels.size():
					message.emit("%s: 撃てる砲身がなくなりました" % m.label)
				return


## 開いたばかりの穴からは、火の粉と熱い煙が出る
func _embers(dt: float) -> void:
	_ember_t -= dt
	if _ember_t > 0.0:
		return
	_ember_t = 0.08
	var hot := _spots.filter(func(x): return x.hole and x.t > 0.0)
	for x in hot:
		x.t -= 0.08
	for i in mini(hot.size(), 3):
		var x: Dictionary = hot[randi() % hot.size()]
		var s := maxf(grid.cell, 0.3)
		var v := Vector3(randfn(0, 1), randfn(0, 1), randfn(0, 1)) * s * 1.5 + r.global_basis * ((x.q as Vector3) * Vector3(1, 1, 0)).normalized() * s * 3.0
		_spark(r.global_basis * x.q, v, s * 0.9, s * 0.2, randf_range(0.4, 1.2), Color(1.0, 0.45, 0.15) * (0.3 + 0.7 * x.t / 25.0))


# ---------------------------------------------------------------- 自動操艦

## 演習中、多くの砲が狙っている敵へ大口径の砲をいちばん多く向けられるように艦を回し、間合いを合わせ、敵の弾をよける
func set_maneuver(k: String) -> void:
	if k == maneuver:
		return
	if k != "off" and not practice:
		message.emit("自動操艦は、演習を始めると使えます")
		return
	if k != "off" and dock:
		dock.let_go()
	maneuver = k
	_best_t = 0.0
	_prey = {}
	_prey_t = 0.0
	_pose = Vector2.INF
	_dodge = Vector3.ZERO
	if k == "off":
		r.nudge = Vector3.ZERO
		if r is GravityShip:
			(r as GravityShip).guided = false
			if r.lit:
				(r as GravityShip).release()
		if r.aim == Rocket.Aim.PILOT:
			r.aim = Rocket.Aim.MANUAL
			r.aim_up = Vector3.ZERO
			r._holding = false
	else:
		r.autopilot = null
	changed.emit()


func maneuver_range() -> float:
	var most := 0.0
	var least := INF
	var big := INF
	for m in rig.mounts:
		most = maxf(most, m.reach)
		least = minf(least, m.reach)
		if _is_main(m):
			big = minf(big, m.reach)
	match maneuver:
		"close": return clampf(least * 0.5, 1500.0, 10000.0)
		"open": return maxf(minf(most, 60000.0) * 0.9, 5000.0)
	return minf(clampf(big * 0.45, 3000.0, 15000.0), big * 0.9)


## 自動操艦で、優先して敵に向ける大口径の砲
func _is_main(m: Dictionary) -> bool:
	return m.cal >= _main_cal * 0.7


## 主砲を向ける相手: 照準で捉えた敵、無ければ、いちばん多くの砲 (大きい砲ほど重く数える) が狙っている敵。
## 少しの差では変えない
func _pick_prey(list: Array) -> Dictionary:
	var votes := {}
	for m in rig.mounts:
		if alive(m.target):
			votes[m.target.id] = float(votes.get(m.target.id, 0.0)) + m.cal * m.load.size()
	var best := {}
	var top := -1.0
	for t: Dictionary in list:
		if is_same(t, lock):
			return t
		# どの砲もまだ狙っていなければ、大きくて近い敵
		var s: float = float(votes.get(t.id, 0.0)) + 1.0e-3 * t.max / maxf((t.p as Vector3).length(), 1000.0)
		if is_same(t, _prey):
			s *= 1.4
		if s > top:
			top = s
			best = t
	return best


func _maneuver(dt: float) -> void:
	if maneuver == "off":
		return
	if r.autopilot or r.warp > 4.0:
		set_maneuver("off")
		return
	_hand_t = 2.0 if r.stick.length() > 0.05 or absf(r.pedal) > 0.05 else _hand_t - dt
	# 艦だけを相手にする (攻撃機とミサイルに引っぱられない)
	var list := foes.filter(func(t): return t.hp > 0.0 and not t.cls in ["ms", "ac"])
	if list.is_empty():
		list = foes.filter(func(t): return t.hp > 0.0 and t.cls != "ms")
	var acc := Vector3.ZERO
	var g := r as GravityShip
	var most: float = minf(float(g.gd.accel), 150.0) if g and g.lit else minf(r.slide_most(Vector3.RIGHT), minf(r.slide_most(Vector3.UP), minf(r.slide_most(Vector3.FORWARD), r.slide_most(Vector3.BACK))))
	var field := g != null and g.lit
	var now := _drift
	var speed := 0.0
	var weave := Vector3.ZERO
	if list.is_empty():
		acc = (-now).limit_length(most)
	else:
		_prey_t -= dt
		if _prey_t <= 0.0 or not alive(_prey):
			_prey_t = 1.0
			var was := _prey
			_prey = _pick_prey(list)
			if not is_same(was, _prey):
				_best_t = 0.0
		var d := (_prey.p as Vector3).normalized()
		# 近づく相手は主砲の相手。離れるときは、いちばん近い敵から
		var to: Vector3 = _prey.p
		if maneuver == "open":
			for t in list:
				if (t.p as Vector3).length() < to.length():
					to = t.p
		var want := maneuver_range()
		var gap := to.length() - want
		var top := 3000.0
		if r.rs.vcap > 0.0:
			top = minf(top, r.rs.vcap)
		# 間合いの手前で止まれる速さまで
		var v := minf(minf(absf(gap) * 0.2, sqrt(absf(gap) * most)), top) * signf(gap)
		acc = (to.normalized() * v - now).limit_length(most)
		# 重力場機関の艦は、船首の向きへ進む。近すぎるときも後進はせず、向きを変えて回り込みながら離れる
		speed = clampf(absf(v), minf(clampf(most * 3.0, 60.0, 250.0), top), top)
		_dodge_t -= dt
		if _dodge_t <= 0.0:
			_dodge_t = 0.1
			_dodge = _find_dodge()
		if _dodge != Vector3.ZERO:
			acc = (acc * (1.0 - 0.8 * _dodge.length()) + _dodge * most).limit_length(most)
		elif list.any(func(t): return (t.p as Vector3).length() < SpaceFoes.CLASSES[t.cls].range * 1.2):
			# 撃たれていなくても、ゆっくり蛇行して先読みを外す
			var side := d.cross(r.global_basis.y)
			side = side.normalized() if side.length() > 0.1 else r.global_basis.x
			weave = side * cos(_t * 0.9) + d.cross(side) * sin(_t * 0.61)
			acc = (acc + weave * most * 0.35).limit_length(most)
		_best_t -= dt
		if _best_t <= 0.0:
			_best_t = 0.5
			_best = _best_basis(d, to.normalized(), clampf(gap / (want * 0.3), -0.8, 0.95), 0.35 if gap < want else 1.5)
		if _hand_t <= 0.0:
			if field:
				g.steer_dir = -_best.z
			else:
				r.aim = Rocket.Aim.PILOT
				r.aim_dir = -_best.z
				r.aim_up = _best.y
	if field:
		g.guided = true
		if _hand_t > 0.0 and g.steer_on:
			g.release()
		g.steer_on = _hand_t <= 0.0
		g.guide_v = speed
		# よける滑りも、艦の加速の上限の中で少しずつ
		var slip := _dodge * minf(most * 3.0, 200.0) if _dodge != Vector3.ZERO else weave * minf(most * 0.4, 40.0)
		g.guide_slip = g.guide_slip.move_toward(slip, most * dt) if g.steer_on else Vector3.ZERO
	else:
		r.nudge = acc


## 当たりそうな弾とミサイルをよける向き。近い弾ほど、船体の真ん中を通る弾ほど強い (レーザーはすぐ届くのでよけられない)
func _find_dodge() -> Vector3:
	var b := r.global_basis
	var inv := b.inverse()
	var e := r.rs.hull.size * 0.5 * 1.2 + Vector3.ONE * 15.0
	var sum := Vector3.ZERO
	var most := 0.0
	var coming: Array = _shots.filter(func(s): return s.foe) + foes.filter(func(t): return t.cls == "ms" and t.hp > 0.0)
	for s: Dictionary in coming:
		var v: Vector3 = s.v
		var vv := v.length_squared()
		var t: float = -(s.p as Vector3).dot(v) / maxf(vv, 1.0)
		if t <= 0.0 or t > 8.0:
			continue
		var q: Vector3 = inv * ((s.p as Vector3) + v * t)         # 艦にいちばん近づく所
		var k := (q / e).length()
		if k > 1.7:
			continue
		# 船体の外へ早く出られる向き。真ん中に来る弾は、今よけている方へ
		var way := b * (-q / (e * e))
		way -= v * way.dot(v) / vv
		if k < 0.25 or way.length_squared() < 1.0e-12:
			way = _dodge if _dodge != Vector3.ZERO else b.y if absf(b.y.dot(v)) < 0.8 * sqrt(vv) else b.x
			way -= v * way.dot(v) / vv
		var w := (1.7 - k) / (t + 0.3)
		sum += way.normalized() * w
		most = maxf(most, w)
	# 両側から挟まれて打ち消し合うときも、どちらかへ動く
	return sum.normalized() * minf(most * 1.5, 1.0) if sum.length() > 1.0e-3 else Vector3.ZERO if most == 0.0 else b.y


## 敵の向き d に、大口径の砲をいちばん多く向けられる艦の向き。同じくらいなら、回す量の少ない方。
## 旋回・俯仰の範囲のほか、船体や艦橋の陰で撃てない向きも避ける
## toward・closing: 近づきたい相手の向きと、船首をそちらへ向けたい度合い (1 = まっすぐ、0 = 真横、-1 = 背を向ける)、pull: その重み
func _best_basis(d: Vector3, toward := Vector3.ZERO, closing := 0.0, pull := 0.0) -> Basis:
	var b := r.global_basis
	var up := Vector3.UP if r is GravityShip or absf(d.y) < 0.77 else b.y
	var flat := d - up * d.dot(up)
	flat = flat.normalized() if flat.length() > 0.01 else -b.z
	var able := []
	var all := 0.0
	for i in rig.mounts.size():
		var m := rig.mounts[i]
		if m.part.hp / m.part.max < JAM or m.load.is_empty():
			continue
		var w: float = damage(m.c.type, m.cal) * m.load.size() * (1.0 if _is_main(m) else 0.1)
		able.append([i, w])
		all += w
	if all <= 0.0:
		return b
	var best := b
	var top := -INF
	var pose := _pose
	var left := 60           # 1 回に調べる射線の数 (残りは次の回)
	for az in range(-180, 180, 15):
		for pitch in [0, -20, 20, -40, 40]:
			var c := Basis.looking_at(flat.rotated(up, deg_to_rad(-az)), up) * Basis(Vector3.RIGHT, deg_to_rad(pitch))
			var s := -0.12 * (-b.z).angle_to(-c.z) / PI - 0.03 * absf(pitch) / 20.0
			if pull > 0.0:
				s -= pull * absf((-c.z).dot(toward) - closing)
			if Vector2(az, pitch) == _pose:
				s += 0.05
			var l := c.inverse() * d
			var bin := Vector2i(roundi(rad_to_deg(atan2(-l.x, -l.z)) / 15.0), roundi(rad_to_deg(asin(clampf(l.y, -1.0, 1.0))) / 10.0))
			for x: Array in able:
				var m := rig.mounts[x[0]]
				var a := _angles_in(m, l)
				if a.is_empty() or not GunClear.fits(m, a[0], a[1]):
					continue
				var key := Vector3i(x[0], posmod(bin.x, 24), bin.y)
				if not _open.has(key) and left > 0 and grid.ready():
					left -= 1
					_open[key] = _open_at(m, a[0], a[1])
				if _open.get(key, true):
					s += x[1] / all
			if s > top:
				top = s
				best = c
				pose = Vector2(az, pitch)
	_pose = pose
	return best.orthonormalized()


## 砲塔 m を [旋回角, 仰角] に向けたとき、砲口の先に船体が無いか
func _open_at(m: Dictionary, yaw: float, elev: float) -> bool:
	var p := WeaponRig._about(m.pivot, m.axis, yaw)
	if m.barrels.is_empty():
		p.origin = p * (m.muzzles as PackedVector3Array)[0]
	else:
		var b: Dictionary = m.barrels[m.barrels.size() / 2]
		p.origin = p * (WeaponRig._about(b.root, b.axis, elev - b.elev0) * (b.tips as PackedVector3Array)[0])
	return not grid.blocked(p.origin, WeaponRig.dir_of(m, yaw, elev))


func repair_all() -> int:
	var list := parts.filter(func(p): return p.hp < p.max - 1.0e-6 and p.fix < 0.0)
	list.sort_custom(func(a, b): return _need(a) < _need(b))
	var n := parts.filter(func(p): return p.fix >= 0.0).size()
	var add := 0
	for p: Dictionary in list:
		if n + add >= CREWS:
			break
		p.fix = 0.0
		add += 1
	return add


static func _need(p: Dictionary) -> float:
	return p.hp / p.max + 0.01 * ["bridge", "engine", "defense", "fcs", "director", "turret"].find(p.kind)


func _repair(dt: float) -> void:
	_fix_t -= dt
	if auto_repair and _fix_t <= 0.0:
		_fix_t = 0.5
		repair_all()
	var now := parts.filter(func(p): return p.fix >= 0.0)
	# 直す所が少ないほど、人手が集まって速い
	var speed := minf(4.0, 1.0 + (float(CREWS) / maxf(now.size(), 1.0) - 1.0) * 0.25)
	for p: Dictionary in now:
		p.fix += dt * speed
		if p.fix >= fix_time(p):
			p.fix = -1.0
			p.hp = p.max
			if p.kind != "turret":
				message.emit("%sの応急修理が終わりました" % p.label)
	r.health = works("engine")


static func fix_time(p: Dictionary) -> float:
	return 5.0 + 35.0 * clampf(1.0 - p.hp / p.max, 0.0, 1.0)


## 艦橋が傷むと、操作が遅れて弱くなる
func steer(was: Vector2, want: Vector2, dt: float) -> Vector2:
	var k := works("bridge") if practice else 1.0
	return want if k > 0.999 else was.lerp(want * (0.4 + 0.6 * k), 1.0 - exp(-dt / maxf((1.0 - k) * 0.9, 0.01)))


# ---------------------------------------------------------------- 進める

func _process(delta: float) -> void:
	if not is_instance_valid(r):
		return
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_tris = PackedVector3Array()
	var dt := minf(delta, 0.1)
	_t += dt
	global_transform = Transform3D(Basis.IDENTITY, r.get_global_transform_interpolated().origin if r.is_inside_tree() else Vector3.ZERO)
	if r.wrecked and (aiming or practice):
		stop_aim()
		stop_practice()
	_watch_ships()
	if practice and (r is GravityShip and (r as GravityShip).inner or r.warp > 1.0 and r.autopilot):
		stop_practice()
		message.emit("遠くへ移動するので、演習を終わりました")
	if practice:
		if r.warp > 1.0:
			r.set_warp(1.0)
			message.emit("演習中は、時間を早送りできません")
		_own_motion()
		_maneuver(dt)
		_move_foes(dt)
		_embers(dt)
		_repair(dt)
		if _wait > 0.0:
			_wait -= dt
			if _wait <= 0.0:
				_next_wave()
	if alive(lock):
		aim = (lock.p as Vector3).normalized()
	elif not lock.is_empty():
		lock = {}
	_aim_guns(dt)
	if aiming:
		for m in rig.mounts:
			if m.g.mode > 0 and m.state == State.READY and alive(m.target):
				_volley(m)
	_fly(dt)
	_draw()


## 海の近くでは、航行中の船も目標にできる
func _watch_ships() -> void:
	if traffic == null or not aiming or r.height_now > 30000.0:
		_ships.clear()
		return
	for k in _ships.keys():
		if not is_instance_valid(k) or not k in traffic.ships:
			_ships[k].hp = 0.0
			_ships.erase(k)
	for s in traffic.ships:
		var p: Vector3 = s.global_position - r.global_position
		if p.length() > 40000.0:
			if _ships.has(s):
				_ships[s].hp = 0.0
				_ships.erase(s)
			continue
		if not _ships.has(s):
			_ids += 1
			_ships[s] = {"id": _ids, "cls": "sea", "label": s.type_name, "node": s, "hp": 1.0, "max": 1.0, "size": s.length * 0.5}
		_ships[s].p = p + Vector3(0, 4, 0)
		_ships[s].v = NavalGuns.target_velocity(s) - r.linear_velocity


func _fly(dt: float) -> void:
	var i := 0
	var low := r.height_now < 30000.0 and (not Solar.away() or r.over_ground(INF))
	while i < _shots.size():
		var s := _shots[i]
		var a: Vector3 = s.p
		var b: Vector3 = a + s.v * dt
		s.p = b
		s.left -= dt
		var done: bool = s.left <= 0.0
		if s.foe:
			var h := _own_hit(a, b)
			if h != Vector3.INF:
				_hurt(h, s.dmg, s.v.normalized())
				done = true
		else:
			var h := _first_hit(a, b, dt)
			if not h.is_empty():
				_strike(h.t, a.lerp(b, h.d / maxf(a.distance_to(b), 1.0e-6)), s.dmg, s.v.normalized(), s.cal)
				done = true
		if not done and low:
			done = _hit_ground(s, a, b, dt)
		if done:
			_shots.remove_at(i)
		else:
			i += 1
	i = 0
	while i < _sparks.size():
		var s := _sparks[i]
		s.t += dt
		s.p += s.v * dt
		if s.t >= s.life:
			_sparks.remove_at(i)
		else:
			i += 1


## 弾の道筋 a→b が地面か水面に当たったら、爆発か水柱を出して true。
## s.clear: 地面までの余裕から決めた、調べなくてよい残りの道のり [m] (高い所の弾は、ほとんど調べずに済む)
func _hit_ground(s: Dictionary, a: Vector3, b: Vector3, dt: float) -> bool:
	var o := r.global_position
	var L := a.distance_to(b)
	var x: float = s.get("clear", 0.0)
	while x <= L:
		var q := o + a.lerp(b, x / maxf(L, 1.0e-6))
		var sf: Array = r._surface(q)
		var gap: float = q.y - sf[0]
		if gap <= 0.0:
			_land_shot(Vector3(q.x, sf[0], q.z), sf[1] == 1, s.cal)
			return true
		x += maxf(gap * 0.4, 10.0)
	# 次のコマまでに宇宙船 (座標の原点) も動く
	s.clear = maxf(x - L - r.linear_velocity.length() * dt, 0.0)
	return false


func _land_shot(q: Vector3, sea: bool, cal: float) -> void:
	if sea_fx == null:
		return
	var wet := false
	if not Solar.away():
		if sea:
			wet = Terrain.wet(r.terrain, q)
		elif r.terrain is Terrain:      # 湖や高い川
			var lake: float = r.terrain.water_level_at(q)
			wet = lake > 0.3 and absf(lake - q.y) < 3.0
	if wet:
		sea_fx.splash(q, cal)
	else:
		sea_fx.explosion(q, 2.5 * pow(cal / 100.0, 3.0), not Solar.away() or Rocket.density(r.height_now) > PlaneFx.NO_AIR)


# ---------------------------------------------------------------- 見た目

## lit: 船体を照らす火の玉の大きさ [m] (0 = 照らさない)、glow: その光の色
func _spark(p: Vector3, v: Vector3, s0: float, s1: float, life: float, col: Color, lit := 0.0, glow := col) -> void:
	if _sparks.size() < MAX_SPARKS:
		_sparks.append({"p": p, "v": v, "s0": s0, "s1": s1, "t": 0.0, "life": life, "col": col, "lit": lit, "glow": glow})


func _burst(p: Vector3, size: float, col: Color, v := Vector3.ZERO) -> void:
	_spark(p, v, size * 1.2, size * 2.2, 0.12, Color(1.0, 0.95, 0.85), size, col)
	for i in 5:
		var d := Vector3(randfn(0, 1), randfn(0, 1), randfn(0, 1)).normalized()
		_spark(p + d * size * 0.2, v + d * size * randf_range(0.5, 1.6), size * 0.5, size * randf_range(0.8, 1.5), randf_range(0.4, 1.1), col)


func _beam(p: Vector3, d: Vector3, len: float, w: float, col: Color, life: float, tip: Variant, hit := false) -> void:
	var n: MeshInstance3D = null
	for q in _pool:
		if not q.visible:
			n = q
	if n == null:
		if _pool.size() >= 60:
			return
		n = MeshInstance3D.new()
		n.mesh = _beam_mesh()
		n.material_override = ShaderMaterial.new()
		n.material_override.shader = preload("res://sim/space/arms_glow.gdshader")
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(n)
		_pool.append(n)
	n.visible = true
	n.material_override.set_shader_parameter("beam", 1.0)
	n.material_override.set_shader_parameter("tint", col)
	_beams.append({"n": n, "p": p, "d": d, "len": len, "w": w, "t": 0.0, "life": life, "tip": tip, "hit": hit, "col": col})


static var _bm: ArrayMesh


## 長さ 1 (-Z)・半径 1 の筒
static func _beam_mesh() -> ArrayMesh:
	if _bm == null:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for k in 8:
			var a := Vector3(cos(TAU * k / 8.0), sin(TAU * k / 8.0), 0)
			var b := Vector3(cos(TAU * (k + 1) / 8.0), sin(TAU * (k + 1) / 8.0), 0)
			var e := Vector3(0, 0, -1)
			for v in [[a, a], [b, b], [b + e, b], [a, a], [b + e, b], [a + e, a]]:
				st.set_normal(v[1])
				st.set_color(Color.WHITE)
				st.add_vertex(v[0])
		_bm = st.commit()
	return _bm


func _many(mesh: Mesh, n: int, beam: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = n
	mm.custom_aabb = AABB(Vector3.ONE * -6.0e4, Vector3.ONE * 1.2e5)
	var out := MultiMeshInstance3D.new()
	out.multimesh = mm
	out.material_override = ShaderMaterial.new()
	out.material_override.shader = preload("res://sim/space/arms_glow.gdshader")
	out.material_override.set_shader_parameter("beam", beam)
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(out)
	return out


static func _along(d: Vector3) -> Basis:
	return Basis.looking_at(d, Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT)


func _draw() -> void:
	var cam := get_viewport().get_camera_3d()
	var eye_p := cam.global_position - global_position if cam else Vector3.ZERO
	if _tracers == null:
		if _shots.is_empty() and _sparks.is_empty() and _beams.is_empty():
			return
		_tracers = _many(_beam_mesh(), MAX_TRACERS, 1.0)
		var q := QuadMesh.new()
		q.size = Vector2.ONE * 2.0
		_glow = _many(q, MAX_SPARKS, 0.0)
		_light = ArmsLight.new(GraphicsQuality.value("lights"))
		add_child(_light)
	var n := mini(_shots.size(), MAX_TRACERS)
	_tracers.multimesh.visible_instance_count = n
	_tracers.visible = n > 0
	for i in n:
		var s := _shots[i]
		var d: Vector3 = s.v.normalized()
		var w := maxf(s.cal * 0.0012, eye_p.distance_to(s.p) * 0.0011)
		var L := minf(s.v.length() * 0.02, 160.0) + w * 6.0
		_tracers.multimesh.set_instance_transform(i, Transform3D(_along(d) * Basis.from_scale(Vector3(w, w, L)), s.p))
		_tracers.multimesh.set_instance_color(i, s.col)
	n = _sparks.size()
	_glow.multimesh.visible_instance_count = n
	_glow.visible = n > 0
	var cb := cam.global_basis.orthonormalized() if cam else Basis.IDENTITY
	for i in n:
		var s := _sparks[i]
		var k: float = s.t / s.life
		var w := lerpf(s.s0, s.s1, sqrt(k))
		_glow.multimesh.set_instance_transform(i, Transform3D(cb * Basis.from_scale(Vector3.ONE * maxf(w, 0.001)), s.p))
		_glow.multimesh.set_instance_color(i, Color(s.col, (1.0 - k) * (1.0 - k)))
	var i := 0
	while i < _beams.size():
		var b := _beams[i]
		b.t += get_process_delta_time()
		if b.t >= b.life:
			b.n.visible = false
			_beams.remove_at(i)
			continue
		if b.tip != null:
			b.p = r.global_basis * (b.tip as Vector3)
		var w := maxf(b.w, minf(eye_p.distance_to(b.p), 4000.0) * 0.0012)
		b.n.transform = Transform3D(_along(b.d) * Basis.from_scale(Vector3(w, w, b.len)), b.p)
		b.n.material_override.set_shader_parameter("power", 1.0 - pow(b.t / b.life, 2.0))
		i += 1
	_light.update(_beams, _sparks, _size(), FlameLight.eye(self))
