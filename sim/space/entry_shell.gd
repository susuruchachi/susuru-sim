class_name EntryShell
extends RefCounted
## 大気圏突入の光る膜の形を、機体の形から作る。
## 機体を風に沿って輪切りにし、それぞれの輪郭のすぐ外を囲む。風下では、上流の輪郭が細りながら流れていく。
## 輪は、風上から見た向きごとの半径なので、マストや翼のところだけ膜が張り出す。

const ANG := 40            # 1 つの輪の点の数
const BODY := 30           # 機体の部分の輪の数
const CAP := 3             # 先端を閉じる輪の数
const TAIL := 9            # 後ろへ流れる部分の輪の数
const CELLS := 90.0        # いちばん長い辺を分ける数 (形を覚える細かさ)
const NARROW := 0.22       # 上流の輪郭が、流れるにつれて細る割合

const THIN := 21           # まわりの升 (5×5×5) がこれより少なければ、細い物とみなす

## 三角形の集まり → 表面が通る升 {升: その中の点の合計と数 (升の単位)}。at に [升の数/m, 箱の隅] を入れる
static func cells(tris: PackedVector3Array, at: Array) -> Dictionary:
	if tris.size() < 3:
		return {}
	var bb := AABB(tris[0], Vector3.ZERO)
	for p in tris:
		bb = bb.expand(p)
	# ずんぐりした物は表面が広いので、点が増えすぎないよう粗くする
	var e := bb.size
	var inv := 1.0 / maxf(maxf(e[e.max_axis_index()] / CELLS, sqrt((e.x * e.y + e.y * e.z + e.z * e.x) / 6000.0)), 0.02)
	var sum := {}
	for i in range(0, tris.size() - 2, 3):
		var a := (tris[i] - bb.position) * inv
		var u := (tris[i + 1] - bb.position) * inv - a
		var v := (tris[i + 2] - bb.position) * inv - a
		var k := clampi(ceili(maxf(u.length(), v.length()) * 1.3), 1, 150)
		for s in k + 1:
			for t in k + 1 - s:
				var q := a + u * (float(s) / k) + v * (float(t) / k)
				var c := Vector3i(q)
				var w: Vector4 = sum.get(c, Vector4.ZERO)
				sum[c] = w + Vector4(q.x, q.y, q.z, 1.0)
	at.assign([inv, bb.position])
	return sum


## c のまわり 5×5×5 の升のうち、表面が通る数
static func around(sum: Dictionary, c: Vector3i) -> int:
	var near := 0
	for j in 125:
		if sum.has(c + Vector3i(j % 5 - 2, j / 5 % 5 - 2, j / 25 - 2)):
			near += 1
	return near


## 三角形の集まり → 表面にまんべんなく置いた点 (別スレッドで)
static func sample(tris: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	var at := []
	var sum := cells(tris, at)
	if sum.is_empty():
		return out
	# マストや索のような細い物は、薄い膜しか作らないので数えない。太い物のそば (船首の先など) は残す
	var thin := {}
	if sum.size() > 400:
		for c: Vector3i in sum:
			if around(sum, c) < THIN:
				thin[c] = true
	for c: Vector3i in sum:
		# 中に埋まった升は要らない
		if sum.has(c + Vector3i.RIGHT) and sum.has(c + Vector3i.LEFT) and sum.has(c + Vector3i.UP) \
				and sum.has(c + Vector3i.DOWN) and sum.has(c + Vector3i.BACK) and sum.has(c + Vector3i.FORWARD):
			continue
		if thin.has(c):
			var by := false
			for j in 27:
				var o := c + Vector3i(j % 3 - 1, j / 3 % 3 - 1, j / 9 - 1) * 2
				if sum.has(o) and not thin.has(o):
					by = true
					break
			if not by:
				continue
		var w: Vector4 = sum[c]
		out.append(Vector3(w.x, w.y, w.z) / w.w / float(at[0]) + (at[1] as Vector3))
	return out


## 進む向き v (点と同じ座標) に合わせた軸。z が風下、y が機体の長い向き
static func frame(v: Vector3) -> Basis:
	var z := -v.normalized()
	var y := Vector3.BACK - z * z.z
	if y.length() < 0.2:
		y = Vector3.UP - z * z.y
	y = y.normalized()
	return Basis(y.cross(z), y, z)


## 膜の網を作る (別スレッドで)。座標は frame(v) の軸。
## 返り値 {arrays: 網, nose: 先端 (点と同じ座標), size: 膜の太さ}。点がなければ空
static func build(pts: PackedVector3Array, v: Vector3) -> Dictionary:
	if pts.size() < 8:
		return {}
	var fr := frame(v)
	var inv := fr.inverse()
	var q := PackedVector3Array()
	q.resize(pts.size())
	var bb := AABB(inv * pts[0], Vector3.ZERO)
	for i in pts.size():
		q[i] = inv * pts[i]
		bb = bb.expand(q[i])
	var z0 := bb.position.z
	var depth := maxf(bb.size.z, 0.1)
	var half := Vector2(maxf(bb.size.x, 0.1), maxf(bb.size.y, 0.1)) * 0.5
	var thin := minf(half.x, half.y)
	var gap := maxf(thin * 0.1, 0.12)

	# 輪切りごとの点と中心
	var parts := []
	var mid := PackedVector2Array()
	for i in BODY:
		parts.append(PackedVector2Array())
		mid.append(Vector2.ZERO)
	for p in q:
		var i := clampi(int(pow((p.z - z0) / depth, 1.0 / 1.25) * BODY), 0, BODY - 1)
		parts[i].append(Vector2(p.x, p.y))
	for i in BODY:
		var c := Vector2.ZERO
		for p: Vector2 in parts[i]:
			c += p
		mid[i] = c / parts[i].size() if not parts[i].is_empty() else mid[maxi(i - 1, 0)]
	for k in 2:
		var was := mid.duplicate()
		for i in BODY:
			mid[i] = (was[maxi(i - 1, 0)] + was[i] * 2.0 + was[mini(i + 1, BODY - 1)]) * 0.25

	# 輪: この輪切りの輪郭と、細りながら流れてきた上流の輪郭をくらべて、外側を取る
	var asp := Vector2(1.0 / half.x, 1.0 / half.y)
	var dirs := PackedVector2Array()
	for a in ANG:
		dirs.append((Vector2.from_angle(TAU * a / ANG) * half).normalized())
	# 輪切りごとの輪郭 (向きごとに、いちばん外の点)
	var edge := []
	for i in BODY:
		var r := PackedFloat32Array()
		r.resize(ANG)
		r.fill(-1.0)
		var o := PackedVector2Array()
		o.resize(ANG)
		for p: Vector2 in parts[i]:
			var a := _way(p - mid[i], asp)
			var l := p.distance_to(mid[i])
			if l > r[a]:
				r[a] = l
				o[a] = p
		var e := PackedVector2Array()
		for a in ANG:
			if r[a] >= 0.0:
				e.append(o[a])
		edge.append(e)
	var rings: Array[PackedFloat32Array] = []
	var zs := PackedFloat32Array()
	for i in BODY:
		var z := z0 + depth * pow((i + 1.0) / BODY, 1.25)
		zs.append(z)
		var r := PackedFloat32Array()
		r.resize(ANG)
		r.fill(-1.0)
		for j in i + 1:
			var less := NARROW * (z - zs[j])
			for p: Vector2 in edge[j]:
				var d := p - mid[j]
				var e := mid[j] + d * maxf(1.0 - less / maxf(d.length(), 0.01), 0.0) - mid[i]
				# 両隣の向きに入れる (片方だけだと、輪ごとに向きが飛んで、ぎざぎざになる)
				var at := (e * asp).angle() / TAU * ANG
				var l := e.length()
				var a := posmod(floori(at), ANG)
				var b := posmod(ceili(at), ANG)
				r[a] = maxf(r[a], l)
				r[b] = maxf(r[b], l)
		_fill(r)
		# へこんだ所をならす (機体が膜から出ないよう、細らせはしない)
		for k in (4 if i == 0 else 1):
			var s := r.duplicate()
			for a in ANG:
				s[a] = maxf(r[a], (r[a - 1 if a > 0 else ANG - 1] + r[a] * 2.0 + r[(a + 1) % ANG]) * 0.25)
			r = s
		rings.append(r)

	# 網の点。UV.x = 機体に沿った割合、UV.y = 後ろへ流れた割合
	var vs := PackedVector3Array()
	var uv := PackedVector2Array()
	var small := INF
	for a in ANG:
		small = minf(small, rings[0][a])
	var bulge := gap + 0.12 * maxf(small, 0.0)
	for k in CAP + 1:
		var b := PI * 0.5 * k / (CAP + 1.0)
		for a in ANG:
			var e := dirs[a] * (rings[0][a] + gap) * maxf(sin(b), 0.01)
			vs.append(Vector3(mid[0].x + e.x, mid[0].y + e.y, lerpf(z0, zs[0], 0.4 * (1.0 - cos(b))) - bulge * cos(b)))
			uv.append(Vector2.ZERO)
	for i in BODY:
		var far := gap * (1.0 + 1.5 * (zs[i] - z0) / depth)
		for a in ANG:
			var e := mid[i] + dirs[a] * (rings[i][a] + far)
			vs.append(Vector3(e.x, e.y, zs[i]))
			uv.append(Vector2((zs[i] - z0) / depth, 0.0))
	var trail := 0.35 * depth + 4.0 * sqrt(half.x * half.y)
	var core := Vector2.ZERO
	for a in ANG:
		core += (mid[-1] + dirs[a] * rings[-1][a]) / ANG
	for k in range(1, TAIL + 1):
		var t := float(k) / TAIL
		for a in ANG:
			var e := core + (mid[-1] + dirs[a] * (rings[-1][a] + gap * 2.5) - core) * (1.0 - 0.6 * t)
			vs.append(Vector3(e.x, e.y, zs[-1] + trail * t * (0.4 + 0.6 * t)))
			uv.append(Vector2(1.0, t))
	var rows := vs.size() / ANG
	var idx := PackedInt32Array()
	var ns := PackedVector3Array()
	ns.resize(vs.size())
	for j in rows - 1:
		for a in ANG:
			var b := (a + 1) % ANG
			var o := [j * ANG + a, j * ANG + b, (j + 1) * ANG + a, (j + 1) * ANG + b]
			idx.append_array([o[0], o[1], o[2], o[1], o[3], o[2]])
			# 輪に沿う向き × 風下 = 外向き
			var f := (vs[o[1]] - vs[o[0]] + vs[o[3]] - vs[o[2]]).cross(vs[o[2]] - vs[o[0]] + vs[o[3]] - vs[o[1]])
			for x: int in o:
				ns[x] += f
	for i in ns.size():
		ns[i] = ns[i].normalized() if ns[i].length_squared() > 1e-12 else Vector3.FORWARD
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = ns
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	return {"arrays": arr, "nose": fr * Vector3(mid[0].x, mid[0].y, z0), "size": thin}


## 中心から見た点 p が、輪の何番目の向きか
static func _way(p: Vector2, asp: Vector2) -> int:
	return posmod(roundi((p * asp).angle() / TAU * ANG), ANG)


## 点が来なかった向きを、両隣からつなぐ
static func _fill(r: PackedFloat32Array) -> void:
	var first := -1
	for a in ANG:
		if r[a] >= 0.0:
			first = a
			break
	if first < 0:
		r.fill(0.0)
		return
	var last := first
	for k in range(1, ANG + 1):
		var a := (first + k) % ANG
		if r[a] < 0.0:
			continue
		var n := first + k - last
		for j in range(1, n):
			r[(last + j) % ANG] = lerpf(r[last % ANG], r[a], float(j) / n)
		last = first + k
