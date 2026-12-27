class_name GunClear
extends RefCounted
## 砲身が船体・艦橋・ほかの砲塔にめり込まないようにする (軍艦と宇宙船で共通)。
## - 船体は、砲塔の届く所だけを細かい升目で覚える (Voxels)
## - 砲塔ごとに、旋回角 BIN° きざみで「砲身が当たらない仰角の範囲」を作り、回れる範囲もそこから決める
## - ほかの砲塔の砲室は、どちらを向いていてもよいように、回した形 (高さごとの半径) で見る
## - 砲身どうしは、動かすたびに距離を測る
## 計算 (build) は別スレッドで行う。スレッドの使えない Web 版では、tree を渡すと何コマにも分けて計算する。

const YAWS := 180
const BIN := TAU / YAWS
const E_STEP := deg_to_rad(2.0)
const E_LO := deg_to_rad(-20.0)
const E_N := 56                    # −20° 〜 +92°
const MAX_CELLS := 2.4e7

var cell := 0.25
var lo := Vector3.ZERO
var n := Vector3i.ZERO
var full := PackedByteArray()
## 結果: 砲塔ごと {lo, hi (旋回角ごとの仰角の範囲), left, right (回れる角)}。当たりを決められない砲塔は空
var gaps: Array[Dictionary] = []
## 船が替わったなどで、もう要らない
var stop := false
var tree: SceneTree
var _t0 := 0


## 別スレッド (無ければコマに分けて) で計算し、終わったら主スレッドで done(self) を呼ぶ。返り値は WorkerThreadPool の番号 (無ければ -1)
func start(tris: PackedVector3Array, guns: Array[Dictionary], st: SceneTree, done: Callable) -> int:
	if not OS.has_feature("threads"):
		tree = st
		_t0 = Time.get_ticks_msec()
		_run(tris, guns, done)
		return -1
	return WorkerThreadPool.add_task(_run.bind(tris, guns, done), false, "砲身の当たり")


func _run(tris: PackedVector3Array, guns: Array[Dictionary], done: Callable) -> void:
	await build(tris, guns)
	if not stop:
		done.call_deferred(self)


func _rest_frame() -> void:
	if tree and Time.get_ticks_msec() - _t0 > 6:
		await tree.process_frame
		_t0 = Time.get_ticks_msec()


## 計算に要る値だけの写し (主スレッドで)。別スレッドが読む間に砲塔が動いてもよいように
static func shapes(mounts: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m in mounts:
		out.append({"pivot": m.pivot, "axis": m.axis, "fwd": m.fwd, "lines": lines(m), "body": m.get("body", {}), "fixed": (m.barrels as Array).is_empty(),
			"reach": reach(m), "virtual": m.get("virtual", false)})
	return out


## 元の向きでの砲身 1 本ずつ [根もと, 砲口, 太さの半径, 俯仰の軸の点]
static func lines(m: Dictionary) -> Array:
	var out := []
	if (m.barrels as Array).is_empty():
		for p: Vector3 in m.muzzles:
			var up: Vector3 = m.axis
			var a: Vector3 = m.pivot + up * (p - (m.pivot as Vector3)).dot(up)
			var side := (p - a) - (m.fwd as Vector3) * (p - a).dot(m.fwd)
			out.append([a + side, p, clampf(float(m.get("cal", 100.0)) * 0.0008, 0.01, 1.0), a + side])
		return out
	for b: Dictionary in m.barrels:
		for p: Vector3 in b.tips:
			out.append([p - (b.dir as Vector3) * float(b.len), p, float(b.get("rad", 0.1)), b.root])
	return out


static func reach(m: Dictionary) -> float:
	var r := 0.0
	for p: Vector3 in m.muzzles:
		r = maxf(r, p.distance_to(m.pivot))
	return r * 1.05


# ---------------------------------------------------------------- 表を作る (別スレッド)

func build(tris: PackedVector3Array, guns: Array[Dictionary]) -> void:
	var real := guns.filter(func(g): return not g.virtual)
	if not real.is_empty():
		await _voxels(tris, real)
	for g in guns:
		if stop:
			return
		gaps.append({} if g.virtual or (g.lines as Array).is_empty() else await _gap(g, guns))
	full = PackedByteArray()


func _voxels(tris: PackedVector3Array, guns: Array) -> void:
	var bb := AABB()
	var small := INF
	for g: Dictionary in guns:
		var b := AABB(g.pivot, Vector3.ZERO).grow(g.reach)
		bb = b if bb.size == Vector3.ZERO else bb.merge(b)
		small = minf(small, g.reach)
	cell = maxf(maxf(small / 24.0, 0.06), pow(bb.get_volume() / MAX_CELLS, 1.0 / 3.0))
	lo = bb.position
	n = Vector3i((bb.size / cell).ceil()) + Vector3i.ONE
	full.resize(n.x * n.y * n.z)
	# 砲塔の届く所の、粗い目印
	var big := maxf(bb.size[bb.size.max_axis_index()] / 60.0, cell)
	var cn := Vector3i((bb.size / big).ceil()) + Vector3i.ONE
	var near := PackedByteArray()
	near.resize(cn.x * cn.y * cn.z)
	for g: Dictionary in guns:
		var c: Vector3 = (g.pivot - lo) / big
		var r: float = g.reach / big + 1.0
		for z in range(maxi(int(c.z - r), 0), mini(int(c.z + r) + 1, cn.z)):
			for y in range(maxi(int(c.y - r), 0), mini(int(c.y + r) + 1, cn.y)):
				for x in range(maxi(int(c.x - r), 0), mini(int(c.x + r) + 1, cn.x)):
					if Vector3(x + 0.5, y + 0.5, z + 0.5).distance_to(c) < r + 0.9:
						near[(z * cn.y + y) * cn.x + x] = 1
	var end := bb.end
	for i in range(0, tris.size() - 2, 3):
		if i % 192 == 0:
			if stop:
				return
			await _rest_frame()
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		var p0 := a.min(b).min(c)
		var p1 := a.max(b).max(c)
		if p0.x > end.x or p0.y > end.y or p0.z > end.z or p1.x < lo.x or p1.y < lo.y or p1.z < lo.z:
			continue
		var e := p1 - p0
		if maxf(e.x, maxf(e.y, e.z)) < big:
			var q := Vector3i(((p0 + p1) * 0.5 - lo) / big)
			if q.x >= 0 and q.y >= 0 and q.z >= 0 and q.x < cn.x and q.y < cn.y and q.z < cn.z and near[(q.z * cn.y + q.y) * cn.x + q.x] == 0:
				continue
		_fill(a, b, c, big, cn, near)


func _fill(a: Vector3, b: Vector3, c: Vector3, big: float, cn: Vector3i, near: PackedByteArray) -> void:
	var l := maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a)))
	# 大きな面は、届く所の外を細かく塗らないよう 4 つに分ける
	if l > 3.0 * big:
		var ab := (a + b) * 0.5
		var bc := (b + c) * 0.5
		var ca := (c + a) * 0.5
		for t: Array in [[a, ab, ca], [ab, b, bc], [ca, bc, c], [ab, bc, ca]]:
			_fill(t[0], t[1], t[2], big, cn, near)
		return
	var m := ((a + b + c) / 3.0 - lo) / big
	var hit := false
	var w := ceili(0.6 * l / big)
	for z in range(maxi(int(m.z) - w, 0), mini(int(m.z) + w + 1, cn.z)):
		for y in range(maxi(int(m.y) - w, 0), mini(int(m.y) + w + 1, cn.y)):
			for x in range(maxi(int(m.x) - w, 0), mini(int(m.x) + w + 1, cn.x)):
				if near[(z * cn.y + y) * cn.x + x] == 1:
					hit = true
					break
			if hit:
				break
		if hit:
			break
	if not hit:
		return
	var o := (a - lo) / cell
	var u := (b - a) / cell
	var v := (c - a) / cell
	var k := maxi(ceili(l / cell * 1.3), 1)
	for s in k + 1:
		for t in k + 1 - s:
			var q := o + u * (float(s) / k) + v * (float(t) / k)
			if q.x >= 0.0 and q.y >= 0.0 and q.z >= 0.0 and q.x < n.x and q.y < n.y and q.z < n.z:
				full[(int(q.z) * n.y + int(q.y)) * n.x + int(q.x)] = 1


func _at(p: Vector3) -> int:
	var q := (p - lo) / cell
	if q.x < 0.0 or q.y < 0.0 or q.z < 0.0 or q.x >= n.x or q.y >= n.y or q.z >= n.z:
		return -1
	return (int(q.z) * n.y + int(q.y)) * n.x + int(q.x)


## 砲塔 j の砲室を回した形の中か
static func _in_body(p: Vector3, j: Dictionary, grow: float) -> bool:
	var b: Dictionary = j.body
	var d: Vector3 = p - (j.pivot as Vector3)
	var h := d.dot(j.axis)
	var k := int(floor((h - float(b.h0)) / float(b.dh)))
	var prof: PackedFloat32Array = b.prof
	if k < 0 or k >= prof.size():
		return false
	return (d - (j.axis as Vector3) * h).length() < prof[k] + grow and prof[k] > 0.0


func _gap(g: Dictionary, guns: Array[Dictionary]) -> Dictionary:
	var up: Vector3 = g.axis
	var fwd: Vector3 = g.fwd
	var piv: Vector3 = g.pivot
	var skip := minf(g.body.get("r", 0.0), 0.5 * float(g.reach))
	# 元の向きの砲身が触れている升目 (砲身受け・砲郭の口) は、初めからそう作ってあるので数えない
	var own := {}
	for l: Array in g.lines:
		var a: Vector3 = l[0]
		var b: Vector3 = l[1]
		var k := ceili(a.distance_to(b) / cell) + 1
		var w := ceili(float(l[2]) / cell)
		for i in k + 1:
			var p := a.lerp(b, float(i) / k)
			for x in range(-w, w + 1):
				for y in range(-w, w + 1):
					for z in range(-w, w + 1):
						var at := _at(p + Vector3(x, y, z) * cell)
						if at >= 0 and full[at] == 1:
							own[at] = true
	# 近くの砲塔。元の向きでもう重なるほど近い砲室は、作りのとおりとみなして見ない
	var others: Array[Dictionary] = []
	for j in guns:
		if is_same(j, g) or j.virtual or (j.body as Dictionary).is_empty() or (j.pivot as Vector3).distance_to(piv) > g.reach + float(j.body.r):
			continue
		var touch := false
		for l: Array in g.lines:
			var k := ceili((l[0] as Vector3).distance_to(l[1]) / cell) + 1
			for i in k + 1:
				touch = touch or _in_body((l[0] as Vector3).lerp(l[1], float(i) / k), j, float(l[2]))
		if not touch:
			others.append(j)
	var free: Array[PackedByteArray] = []
	for y in YAWS:
		if stop:
			return {}
		await _rest_frame()
		free.append(_mask(g, y * BIN, up, fwd, piv, skip, own, others))
	return _connect(g, free, fwd, up)


## 旋回角 yaw で、砲身が当たる仰角に 1 を付けた列
func _mask(g: Dictionary, yaw: float, up: Vector3, fwd: Vector3, piv: Vector3, skip: float, own: Dictionary, others: Array[Dictionary]) -> PackedByteArray:
	var bad := PackedByteArray()
	bad.resize(E_N)
	var rot := Basis(up, yaw)
	var f := rot * fwd
	for l: Array in g.lines:
		var a: Vector3 = l[0]
		var b: Vector3 = l[1]
		var rad: float = l[2]
		var side := (b - piv) - fwd * (b - piv).dot(fwd) - up * (b - piv).dot(up)
		var tr: Vector3 = l[3]                      # 俯仰の軸
		var hinge := piv + fwd * (tr - piv).dot(fwd) + up * (tr - piv).dot(up) + side
		var x0 := (tr - piv).dot(fwd)
		var ln := (b - hinge).length()
		var o := piv + rot * (hinge - piv)
		# 砲身が軸の真上・真下にずれている分
		var off := (b - hinge)
		var e0 := asin(clampf(off.dot(up) / maxf(ln, 1.0e-4), -1.0, 1.0)) - asin(clampf(((b - a).normalized()).dot(up), -1.0, 1.0))
		if g.fixed:
			var d := off.normalized()
			var fd := rot * d
			var r := maxf(skip, 0.0) + cell
			while r < ln:
				var ax := fd.cross(up).normalized() * (rad + 0.3 * cell)
				var ay := up * (rad + 0.3 * cell)
				for v: Vector3 in [Vector3.ZERO, ax, -ax, ay, -ay]:
					if _solid(o + fd * r + v, own, others, 0.0):
						bad.fill(1)
						return bad
				r += cell * 0.8
			continue
		var r2 := maxf(skip - x0, 0.0) + cell
		# 太い砲身は左右の縁で、細い砲身は真ん中だけで調べる
		var edge := (rot * fwd.cross(up)).normalized() * rad
		var rows: Array[Vector3] = [o]
		if rad > 0.6 * cell:
			rows = [o - edge, o + edge]
		while r2 < ln:
			# 同じ距離の弧に沿って調べる
			var w := asin(clampf((rad + 0.35 * cell) / r2, 0.0, 1.0))
			var de := maxf(cell * 0.8 / r2, E_STEP)
			var e := E_LO
			while e < E_LO + E_STEP * E_N:
				var arm := (f * cos(e) + up * sin(e)) * r2
				var touch := not others.is_empty() and _bodies(o + arm, others)
				for c in rows:
					var q := (c + arm - lo) / cell
					var at := (int(q.z) * n.y + int(q.y)) * n.x + int(q.x)
					touch = touch or at >= 0 and at < full.size() and full[at] == 1 and not own.has(at)
				if touch:
					for k in range(maxi(int((e - e0 - w - E_LO) / E_STEP), 0), mini(int((e - e0 + w - E_LO) / E_STEP) + 1, E_N)):
						bad[k] = 1
				e += de
			r2 += cell * 0.9
	return bad


func _solid(p: Vector3, own: Dictionary, others: Array[Dictionary], grow: float) -> bool:
	var i := _at(p)
	if i >= 0 and full[i] == 1 and not own.has(i):
		return true
	for j in others:
		if _in_body(p, j, grow):
			return true
	return false


static func _bodies(p: Vector3, others: Array[Dictionary]) -> bool:
	for j in others:
		if _in_body(p, j, 0.0):
			return true
	return false


## 元の向きからたどれる範囲をつなぐ
func _connect(g: Dictionary, bad: Array[PackedByteArray], fwd: Vector3, up: Vector3) -> Dictionary:
	var l: Array = g.lines[0]
	var rest := asin(clampf(((l[1] as Vector3) - (l[0] as Vector3)).normalized().dot(up), -1.0, 1.0))
	var glo := PackedFloat32Array()
	var ghi := PackedFloat32Array()
	glo.resize(YAWS)
	ghi.resize(YAWS)
	glo.fill(INF)
	ghi.fill(-INF)
	var s0 := _span(bad[0], rest, rest)
	if s0 == Vector2.INF:
		s0 = Vector2(rest, rest + E_STEP)
	glo[0] = minf(s0.x, rest)
	ghi[0] = maxf(s0.y, rest)
	var ends := [PI, PI]
	for q in 2:
		var s := s0
		for k in range(1, YAWS / 2 + 1):
			var i := posmod(k if q == 0 else -k, YAWS)
			var t := _span(bad[i], s.x, s.y)
			if t == Vector2.INF:
				ends[q] = (k - 1) * BIN
				break
			if k == YAWS / 2 and q == 1 and glo[i] != INF:
				break    # 真後ろは左回りで決めたまま
			glo[i] = t.x
			ghi[i] = t.y
			s = t
	return {"lo": glo, "hi": ghi, "left": ends[0], "right": ends[1]}


## 空いた仰角のかたまりのうち、[a, b] と一番長く重なるもの。無ければ INF
static func _span(bad: PackedByteArray, a: float, b: float) -> Vector2:
	var best := Vector2.INF
	var most := -1.0
	var s := -1
	for i in E_N + 1:
		if i < E_N and bad[i] == 0:
			if s < 0:
				s = i
			continue
		if s >= 0:
			var x := E_LO + s * E_STEP
			var y := E_LO + i * E_STEP
			var o := minf(y, b) - maxf(x, a)
			if o >= 0.0 and o > most:
				most = o
				best = Vector2(x, y)
			s = -1
	return best


# ---------------------------------------------------------------- 動かす

## 砲塔に結果を付け、回れる範囲 (lo・hi) を狭める
static func apply(m: Dictionary, gap: Dictionary) -> void:
	m["gap"] = gap
	if gap.is_empty():
		return
	# 砲身を上げきっても (下げきっても) 越えられない所まで
	var turn := [float(gap.left), float(gap.right)]
	if not (m.barrels as Array).is_empty():
		for q in 2:
			var k := 1
			while k * BIN < turn[q]:
				var i := posmod(k if q == 0 else -k, YAWS)
				if gap.lo[i] > float(m.emax) or gap.hi[i] < float(m.emin):
					turn[q] = (k - 1) * BIN
				k += 1
	m.lo = maxf(m.lo, -turn[1])
	m.hi = minf(m.hi, turn[0])


## 旋回角 yaw で砲身が当たらない仰角の範囲
static func span(gap: Dictionary, yaw: float) -> Vector2:
	var t := fposmod(yaw, TAU) / BIN
	var i := int(t) % YAWS
	var f := t - floorf(t)
	var l: PackedFloat32Array = gap.lo
	var h: PackedFloat32Array = gap.hi
	if f < 0.05:
		return Vector2(l[i], h[i])
	var j := (i + 1) % YAWS
	if f > 0.95:
		return Vector2(l[j], h[j])
	return Vector2(maxf(l[i], l[j]), minf(h[i], h[j]))


## 仰角 elev で止まれる所か
static func fits(m: Dictionary, yaw: float, elev: float) -> bool:
	var g: Dictionary = m.get("gap", {})
	if g.is_empty() or (m.barrels as Array).is_empty():
		return true
	var s := span(g, yaw)
	return elev >= s.x - 0.01 and elev <= s.y + 0.01


## 砲塔を [旋回角, 仰角] へ dt だけ動かした先。当たる物の手前で砲身を上げ下げし、よけきれなければ待つ。
## vy・ve = 旋回・俯仰の速さ [rad/s]
static func step(m: Dictionary, yaw: float, elev: float, vy: float, ve: float, dt: float) -> Vector2:
	var y0: float = m.yaw
	var e0: float = m.elev
	var ny := move_toward(y0, yaw, vy * dt)
	var g: Dictionary = m.get("gap", {})
	var want := elev
	var solid: bool = not g.is_empty() and not (m.barrels as Array).is_empty()
	# 表ができる前に動いていて、もう当たっている所にいるなら、まず出る
	var stuck := solid and not fits(m, y0, e0)
	if solid:
		var here := span(g, y0)
		want = clampf(elev, here.x, here.y) if here.x <= here.y else elev
		# 行く手の範囲に間に合うように、早めに上げ下げする
		var dist := absf(yaw - y0)
		var sg := signf(yaw - y0)
		var k := 0
		while k < 90 and k * BIN < dist + BIN:
			var a := minf(k * BIN, dist)
			var s := span(g, y0 + sg * a)
			var late := maxf(s.x - e0, e0 - s.y)
			if s.x <= s.y and (late > 0.0 and a <= late / maxf(ve, 1.0e-4) * vy + 1.5 * BIN or a <= 1.5 * BIN):
				want = clampf(want, s.x, s.y)
			k += 1
	var ne := move_toward(e0, want, ve * dt)
	if solid and ny != y0 and not stuck:
		var s := span(g, ny)
		if ne < s.x - 0.002 or ne > s.y + 0.002:
			ny = y0      # 砲身が上がりきる (下がりきる) まで待つ
	var near: Array = m.get("near", [])
	if near.is_empty() or (ny == y0 and ne == e0):
		return Vector2(ny, ne)
	if not _cross(m, ny, ne, near):
		return Vector2(ny, ne)
	# 砲身どうしが当たる: 上にある方の砲が砲身を上げてよける
	var top := e0 + ve * dt
	if top <= m.emax and fits(m, y0, top):
		for t: Vector2 in [Vector2(ny, top), Vector2(y0, top)]:
			if fits(m, t.x, t.y) and not _cross(m, t.x, t.y, near) and _higher(m, near):
				return t
	for t: Vector2 in [Vector2(y0, ne), Vector2(ny, e0)]:
		if fits(m, t.x, t.y) and not _cross(m, t.x, t.y, near):
			return t
	return Vector2(y0, e0)


static func _higher(m: Dictionary, near: Array) -> bool:
	for o: Dictionary in near:
		if (o.pivot as Vector3).dot(m.axis) > (m.pivot as Vector3).dot(m.axis) + 0.05:
			return false
	return true


## 砲身が届き合う砲塔どうしを、互いの near に入れる
static func pair(mounts: Array[Dictionary]) -> void:
	for m in mounts:
		m["near"] = []
		m["seg"] = lines(m)
	for i in mounts.size():
		for j in range(i + 1, mounts.size()):
			var a := mounts[i]
			var b := mounts[j]
			if a.get("virtual", false) or b.get("virtual", false) or (a.pivot as Vector3).distance_to(b.pivot) > reach(a) + reach(b):
				continue
			if _gap_of(a, 0.0, _rest(a), b, 0.0, _rest(b)) < 0.0:
				continue    # 元の向きでもう重なっている
			a.near.append(b)
			b.near.append(a)


static func _rest(m: Dictionary) -> float:
	return m.barrels[0].elev0 if not (m.barrels as Array).is_empty() else 0.0


## 姿勢 (yaw, elev) での砲身の線分
static func _segs(m: Dictionary, yaw: float, elev: float) -> Array:
	var ry := WeaponRig._about(m.pivot, m.axis, yaw)
	var out := []
	var i := 0
	var bs: Array = m.barrels
	if bs.is_empty():
		for l: Array in m.seg:
			out.append([ry * (l[0] as Vector3), ry * (l[1] as Vector3), l[2]])
		return out
	for b: Dictionary in bs:
		var x := ry * WeaponRig._about(b.root, b.axis, elev - float(b.elev0))
		for q in (b.tips as PackedVector3Array).size():
			var l: Array = m.seg[i]
			out.append([x * (l[0] as Vector3), x * (l[1] as Vector3), l[2]])
			i += 1
	return out


## 砲身どうしのすき間 [m] (負 = めり込み)
static func _gap_of(a: Dictionary, ya: float, ea: float, b: Dictionary, yb: float, eb: float) -> float:
	var best := INF
	var sb := _segs(b, yb, eb)
	for p: Array in _segs(a, ya, ea):
		for q: Array in sb:
			var c := Geometry3D.get_closest_points_between_segments(p[0], p[1], q[0], q[1])
			best = minf(best, c[0].distance_to(c[1]) - float(p[2]) - float(q[2]))
	return best


## その姿勢へ動くと、ほかの砲身にめり込むか (離れていく動きはよい)
static func _cross(m: Dictionary, yaw: float, elev: float, near: Array) -> bool:
	for o: Dictionary in near:
		var room := 0.01 * float(m.len)
		var d := _gap_of(m, yaw, elev, o, o.yaw, o.elev)
		if d < room and d < _gap_of(m, m.yaw, m.elev, o, o.yaw, o.elev):
			return true
	return false
