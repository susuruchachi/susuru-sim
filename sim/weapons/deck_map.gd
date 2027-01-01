class_name DeckMap
extends RefCounted
## 船を上から見た「一番高い所」の図 (船の座標、升目ごとの高さ)。
## - 砲が船体・艦橋に当たらずに撃てる仰角と、砲身が当たらずに回れる範囲を求める
## - 空母の飛行甲板 (中心線に沿って平らに続く所) を見つける
## 手すり・索など細い面は見ない。三角形が多いので別スレッドで作る。

const YAWS := 72

var cell := 1.0
var nx := 0
var nz := 0
var lo := Vector2.ZERO
var top := PackedFloat32Array()
## 飛行甲板: {y, z0 (前端), z1 (後端), half (使える半幅)}。空母でなければ空
var flight_deck := {}
## 艦橋の一番上 (細いマスト・煙突は除く)。見つからなければ INF
var tower := Vector3.INF
## true にすると build を途中でやめる (別の船に替わったとき、主スレッドを待たせない)
var stop := false


## 砲塔 (skip) を除いた三角形を集める (主スレッドで)
static func triangles(ship: Node3D, visual: Node3D, skip: Dictionary) -> PackedVector3Array:
	return join(pieces(ship, visual, skip))


## 三角形のもと [[置き方, 点, 番号]…] だけを集める (主スレッドで)。大きなモデルでは、join を別スレッドで呼ぶと画面が止まらない
static func pieces(ship: Node3D, visual: Node3D, skip: Dictionary) -> Array:
	var out := []
	_collect(visual, ShipAppendages.rel_xf(visual, ship), skip, out)
	return out


static func join(list: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for it: Array in list:
		var v: PackedVector3Array = (it[0] as Transform3D) * (it[1] as PackedVector3Array)
		if it[2] == null or (it[2] as PackedInt32Array).is_empty():
			out.append_array(v)
		else:
			for i: int in it[2]:
				out.append(v[i])
	return out


static func _collect(n: Node, xf: Transform3D, skip: Dictionary, out: Array) -> void:
	if skip.has(n):
		return
	var mi := n as MeshInstance3D
	if mi and mi.mesh and mi.skin == null:
		for s in mi.mesh.get_surface_count():
			if mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arr := mi.mesh.surface_get_arrays(s)
			out.append([xf, arr[Mesh.ARRAY_VERTEX], arr[Mesh.ARRAY_INDEX]])
	for c in n.get_children():
		if c is Node3D:
			_collect(c, xf * (c as Node3D).transform, skip, out)


func build(tris: PackedVector3Array, length: float, beam: float) -> void:
	# length は水線長なので、横倒しなど向きの違うモデルでは船体よりずっと短いことがある。升目を船全体の大きさより
	# 細かくしすぎると、大きな面 1 枚ごとに何万点も打って何分も終わらない
	var box := Rect2()
	if tris.size() > 0:
		var p := Vector2(tris[0].x, tris[0].z)
		var q := p
		for v in tris:
			p = p.min(Vector2(v.x, v.z))
			q = q.max(Vector2(v.x, v.z))
		box = Rect2(p, q - p)
	cell = maxf(maxf(length / 260.0, 0.05), maxf(beam, maxf(box.size.x, box.size.y)) / 400.0)
	lo = Vector2(-0.75 * beam - 3.0 * cell, -0.6 * length)
	nx = int(ceil(-2.0 * lo.x / cell))
	nz = int(ceil(1.2 * length / cell))
	top.resize(nx * nz)
	top.fill(-1.0e9)
	var inv := 1.0 / cell
	var thin := 0.12 * cell
	for i in range(0, tris.size() - 2, 3):
		if stop:
			return
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		var ax := (a.x - lo.x) * inv
		var az := (a.z - lo.y) * inv
		var bx := (b.x - lo.x) * inv
		var bz := (b.z - lo.y) * inv
		var cx := (c.x - lo.x) * inv
		var cz := (c.z - lo.y) * inv
		var ext := maxf(maxf(absf(bx - ax), absf(cx - ax)), maxf(absf(bz - az), absf(cz - az)))
		if ext < 1.0:
			_put(int(ax), int(az), maxf(a.y, maxf(b.y, c.y)))
			continue
		# 細長い面 (索・手すり) は除く
		var e := maxf(maxf(a.distance_to(b), b.distance_to(c)), c.distance_to(a))
		if (b - a).cross(c - a).length() < e * thin:
			continue
		var n := mini(int(ceil(ext * 1.5)), 200)
		for u in n + 1:
			for w in n + 1 - u:
				var fu := float(u) / n
				var fw := float(w) / n
				var fv := 1.0 - fu - fw
				_put(int(ax * fv + bx * fu + cx * fw), int(az * fv + bz * fu + cz * fw), a.y * fv + b.y * fu + c.y * fw)
	_find_deck(length, beam)
	_find_tower(length)


## 船首から船尾寄り 5% までで、周りの升目もそろって高い所の一番上。煙突は艦橋より後ろなので除ける
func _find_tower(length: float) -> void:
	var best := 0.0
	for k in range(1, nz - 1):
		var z := lo.y + (k + 0.5) * cell
		if z > 0.05 * length:
			break
		for i in range(1, nx - 1):
			if top[k * nx + i] <= best:
				continue
			var h := INF
			var hi := -INF
			for dk in range(-1, 2):
				for di in range(-1, 2):
					var t := top[(k + dk) * nx + i + di]
					h = minf(h, t)
					hi = maxf(hi, t)
			if h > best:
				best = h
				# 目の周りの、少し高い部品の上まで
				tower = Vector3(lo.x + (i + 0.5) * cell, minf(hi, h + 2.0), z)


## 船の座標の eye から見て、上部構造に水平の視線をふさがれる向きの割合
func blocked(eye: Vector3) -> float:
	var n := 0
	for i in YAWS:
		var d := Vector3.FORWARD.rotated(Vector3.UP, TAU * i / YAWS)
		var r := cell
		while r < 60.0:
			if at(eye.x + d.x * r, eye.z + d.z * r) > eye.y:
				n += 1
				break
			r += cell
	return float(n) / YAWS


func _put(x: int, z: int, y: float) -> void:
	if x < 0 or z < 0 or x >= nx or z >= nz:
		return
	var i := z * nx + x
	if y > top[i]:
		top[i] = y


func at(x: float, z: float) -> float:
	var i := int(floor((x - lo.x) / cell))
	var k := int(floor((z - lo.y) / cell))
	return -1.0e9 if i < 0 or k < 0 or i >= nx or k >= nz else top[k * nx + i]


## 砲 1 基の、向きごと (船首から左回り 5° ずつ) の [砲身が当たらない一番低い仰角, 弾が当たらない一番低い仰角] [rad]
func clearance(m: Dictionary) -> Array:
	var body := PackedFloat32Array()
	var line := PackedFloat32Array()
	var p: Vector3 = m.pivot
	var tips: PackedVector3Array = m.muzzles
	var y0 := tips[0].y if tips.size() > 0 else p.y
	var rad := maxf(float(m.radius), cell)
	for i in YAWS:
		var a := TAU * i / YAWS
		var d := Vector3.FORWARD.rotated(Vector3.UP, a)
		var hb := -PI * 0.5
		var hl := -PI * 0.5
		var r := 0.45 * rad
		while r < 1.3 * (nz + nx) * cell:
			var x := p.x + d.x * r
			var z := p.z + d.z * r
			if x < lo.x or z < lo.y or x > lo.x + nx * cell or z > lo.y + nz * cell:
				break
			var h := at(x, z)
			if h > -1.0e8:
				# 砲身の半径と、図の升目の粗さの分だけ余裕
				var e := atan2(h - y0 + 0.004 * r, r)
				if r <= rad:
					hb = maxf(hb, e)
				hl = maxf(hl, e)
			r += 0.7 * cell
		body.append(hb)
		line.append(hl)
	return [body, line]


static func sample(a: PackedFloat32Array, yaw: float) -> float:
	var i := fposmod(yaw, TAU) / TAU * YAWS
	return maxf(a[int(i) % YAWS], a[(int(i) + 1) % YAWS]) if a.size() == YAWS else -PI * 0.5


## 中心線の近くが、船の長さの 7 割以上にわたって平らなら飛行甲板
func _find_deck(length: float, beam: float) -> void:
	var ys: Array[float] = []
	var zs: Array[float] = []
	var hs := PackedFloat32Array()
	for k in nz:
		var z := lo.y + (k + 0.5) * cell
		var h := PackedFloat32Array()
		for x in [-0.12 * beam, -0.06 * beam, 0.0, 0.06 * beam, 0.12 * beam]:
			h.append(at(x, z))
		h.sort()
		if h[2] > 0.0:
			ys.append(h[2])
			zs.append(z)
			hs.append(h[2])
	if ys.size() < 20:
		return
	hs.sort()
	var y := hs[hs.size() / 2]
	var tol := maxf(0.012 * length, 0.6)
	var z0 := INF
	var z1 := -INF
	var run := [INF, -INF]
	var last := -INF
	for i in ys.size():
		if absf(ys[i] - y) > tol:
			continue
		if zs[i] - last > 0.04 * length:   # 途切れた
			run = [zs[i], zs[i]]
		run[1] = zs[i]
		last = zs[i]
		if run[1] - run[0] > z1 - z0 or z0 == INF:
			z0 = run[0]
			z1 = run[1]
	if z1 - z0 < 0.62 * length or y < 0.02 * length:
		return
	# 甲板の半幅: 平らな所が中心線から左右どこまで続くか (長さ方向の中ほどの値)
	var ws := PackedFloat32Array()
	for k in 24:
		var z := lerpf(z0, z1, (k + 0.5) / 24.0)
		var w := 0.0
		while w < 0.7 * beam and absf(at(w, z) - y) < tol and absf(at(-w, z) - y) < tol:
			w += 0.5 * cell
		ws.append(w)
	ws.sort()
	if ws[8] < 0.2 * beam:
		return
	flight_deck = {"y": y, "z0": z0, "z1": z1, "half": ws[8]}
