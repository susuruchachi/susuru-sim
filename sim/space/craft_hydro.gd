class_name CraftHydro
extends RefCounted
## 宇宙船・ロケットが地球の海から受ける力。どんな形・どんな姿勢 (立ったまま、寝かせて、逆さ) でも同じ式で出す。
## モデルの形を升目に分けて中を埋め、10 × 4 × 4 ほどの区画にまとめて、区画ごとに出す:
## - 浮力: 沈んだ体積ぶん。波の上下・傾きは、区画ごとの水面の高さの違いから出てくる
## - 抵抗: 面が水を押す力、摩擦、波を作る抵抗。船首の丸みに当たる水は、船首を持ち上げる
## - 滑走: 底が水を斜めに押す力。速くなると浮き上がる
## - 噴射で凹んだ水面 (WaterBlast) の上では、凹んだぶんだけ浮力が減る

const RHO := 1025.0
const G := 9.80665
const GRID := 80.0
const CF := 0.0025
const SPAN := 6                    # 水面を調べる点: 長い向きに 6 × 横に 2
const POINTS := 2400

var box := AABB()                  # 船体の箱 (機体の座標、重心が原点)
var volume := 0.0
## 水が支えている重さの割合と、沈んでいる体積 [m³]
var share := 0.0
var sunk := 0.0
var lift := [Vector3.ZERO, Vector3.ZERO]    # force() のうち浮力だけ [力, モーメント]
## 船体の表面の点と、その外向きの面積 (CraftWaterFx が水ぎわを探す)
var skin := PackedVector3Array()
var skin_n := PackedVector3Array()
var cell := 1.0
## 水面を調べた向き (水平) と、その半分の長さ
var e1 := Vector3.FORWARD
var e2 := Vector3.RIGHT
var half1 := 1.0
var half2 := 1.0

var _c := PackedVector3Array()
var _v := PackedFloat32Array()
var _ap := PackedVector3Array()    # 区画の、軸の + の側を向く面積
var _an := PackedVector3Array()
var _size := Vector3.ONE           # 区画の大きさ
var _h := PackedFloat32Array()
var _vw: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _mid := Vector3.ZERO
var _job := []
var _key := -1


func ready() -> bool:
	return volume > 0.0


## 今の機体 (段・付属品) の形を、別スレッドで調べ始める
func ask(r: Rocket) -> void:
	if not _job.is_empty() and _job[0] != null:
		_take(_job[0])
		_job = []
	var k := r.stage * 100 + r._extras_left.size()
	if k == _key or not _job.is_empty():
		return
	_key = k
	var out := [null]
	_job = out
	var hold := RocketFx.hull(r)
	var plain := _plain(r)
	BgJobs.fire(func():
		var d := shape(DeckMap.join(hold))
		out[0] = d if not d.is_empty() else shape(plain))


## 待てないとき: その場で調べる
func ask_now(r: Rocket) -> void:
	_key = r.stage * 100 + r._extras_left.size()
	_job = []
	var d := shape(DeckMap.join(RocketFx.hull(r)))
	_take(d if not d.is_empty() else shape(_plain(r)))


## 形の無いモデルのときの代わり: 今の段の太さと長さの角柱
static func _plain(r: Rocket) -> PackedVector3Array:
	var m := BoxMesh.new()
	m.size = Vector3(1.8 * r.now().r, 1.8 * r.now().r, r.active_length())
	return Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, r.now().z1 - r._cg - 0.5 * r.active_length())) * m.get_faces()


func _take(d: Dictionary) -> void:
	if d.is_empty():
		return
	for k: String in d:
		set(k, d[k])


## 三角形 (機体の座標) から区画を作る
static func shape(tris: PackedVector3Array) -> Dictionary:
	var g := HullGrid.new()
	g.build(tris, GRID)
	if not g.ready():
		return {}
	var n := g.n
	var s := g.cell
	var full := g.full
	var step := [1, n.x, n.x * n.y]
	# 6 つの向きのうち 5 つ以上が船体にふさがれている所は中 (穴のあいたモデルでも埋まる)
	var seen := PackedByteArray()
	seen.resize(full.size())
	for ax in 3:
		var u := (ax + 1) % 3
		var w := (ax + 2) % 3
		for i in n[u]:
			for j in n[w]:
				var at: int = i * step[u] + j * step[w]
				var a := -1
				var b := -1
				for k in n[ax]:
					if full[at + k * step[ax]] == 1:
						if a < 0:
							a = k
						b = k
				if a < 0:
					continue
				for k in n[ax]:
					seen[at + k * step[ax]] += int(k > a) + int(k < b)
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for p in tris:
		lo = lo.min(p)
		hi = hi.max(p)
	var size := (hi - lo).max(Vector3.ONE * 0.05)
	var big := size[size.max_axis_index()]
	var m := Vector3i.ZERO
	for i in 3:
		m[i] = 10 if i == size.max_axis_index() else clampi(ceili(size[i] / big * 10.0), 3, 5)
	var part := {}
	var skin := PackedVector3Array()
	var skin_n := PackedVector3Array()
	for z in n.z:
		for y in n.y:
			for x in n.x:
				var i := (z * n.y + y) * n.x + x
				var wall := full[i] == 1
				if not wall and seen[i] < 5:
					continue
				var p := g.lo + (Vector3(x, y, z) + Vector3.ONE * 0.5) * s
				var q := Vector3i(((p - lo) / size * Vector3(m)).floor()).clamp(Vector3i.ZERO, m - Vector3i.ONE)
				var at := (q.z * m.y + q.y) * m.x + q.x
				if not part.has(at):
					part[at] = [Vector3.ZERO, 0.0, Vector3.ZERO, Vector3.ZERO]
				var it: Array = part[at]
				var vol := 1.0
				if wall:
					# 表面の升は、半分だけ船体 (薄い板だけの升は、ほとんど浮かない)
					var c := Vector3i(x, y, z)
					var thin := true
					var o := Vector3.ZERO
					for ax in 3:
						for d in [-1, 1]:
							var e: int = c[ax] + d
							var open := e < 0 or e >= n[ax]
							if not open:
								var j: int = i + d * step[ax]
								open = full[j] == 0 and seen[j] < 5
								thin = thin and (full[j] == 1 or open)
							if open:
								o[ax] += d
								it[3 if d < 0 else 2][ax] += s * s
					vol = 0.15 if thin else 0.5
					if o != Vector3.ZERO:
						skin.append(p)
						skin_n.append(o)
				it[0] += p * vol
				it[1] += vol
	var out := {"box": AABB(lo, size), "cell": s, "_size": size / Vector3(m), "volume": 0.0,
		"_c": PackedVector3Array(), "_v": PackedFloat32Array(), "_ap": PackedVector3Array(), "_an": PackedVector3Array()}
	for it: Array in part.values():
		out._c.append(it[0] / it[1])
		out._v.append(it[1] * s * s * s)
		out._ap.append(it[2])
		out._an.append(it[3])
		out.volume += it[1] * s * s * s
	var every := maxi(ceili(skin.size() / float(POINTS)), 1)
	if every > 1:
		# 並びの順に偏らないように、ばらけた順で間引く
		var a := PackedVector3Array()
		var b := PackedVector3Array()
		for i in range(0, skin.size(), every):
			var j := mini(i + (i / every * 7) % every, skin.size() - 1)
			a.append(skin[j])
			b.append(skin_n[j])
		skin = a
		skin_n = b
	out["skin"] = skin
	out["skin_n"] = skin_n
	return out


## 船体のいちばん低い所の、重心からの高さ
func lowest(b: Basis) -> float:
	var h := box.size * 0.5
	return (b * box.get_center()).y - absf(b.x.y) * h.x - absf(b.y.y) * h.y - absf(b.z.y) * h.z


## 水面の高さ (噴射の凹みも入れる)
static func level(o: Ocean, x: float, z: float) -> float:
	if o == null:
		return 0.0
	var h := o.height_at(x, z)
	if o.blast:
		for d: Dictionary in o.blast.dents.values():
			var wide: float = d.get("wide", 1.0)
			var q := Vector2(x - d.x, z - d.z).length() / maxf(d.b * wide, 0.1)
			if q < 3.0:
				h -= d.h / (wide * wide) * exp(-q * q)
	return h


## 水平な長い向きと横の向きを決め、水面を調べる
func _sample(o: Ocean, xf: Transform3D) -> void:
	var b := xf.basis
	var best := -1.0
	for i in 3:
		var a := Vector3(b[i].x, 0.0, b[i].z)
		var l := a.length() * box.size[i]
		if l > best:
			best = l
			e1 = a.normalized() if a.length() > 1.0e-4 else Vector3.FORWARD
	e2 = Vector3(-e1.z, 0.0, e1.x)
	half1 = 0.1
	half2 = 0.1
	for i in 3:
		half1 += absf(b[i].dot(e1)) * box.size[i] * 0.5
		half2 += absf(b[i].dot(e2)) * box.size[i] * 0.5
	_mid = xf * box.get_center()
	_h.resize(SPAN * 2)
	for i in SPAN:
		for j in 2:
			var p := _mid + e1 * half1 * (2.0 * i / (SPAN - 1.0) - 1.0) + e2 * half2 * (j - 0.5) * 1.4
			_h[i * 2 + j] = level(o, p.x, p.z)
	for i in 3:
		var p := _mid + e1 * half1 * 0.7 * (i - 1.0)
		_vw[i] = o.water_velocity_at(Vector3(p.x, minf(_mid.y, 0.0), p.z)) if o else Vector3.ZERO


func height(p: Vector3) -> float:
	var d := p - _mid
	var a := clampf((d.dot(e1) / half1 + 1.0) * 0.5, 0.0, 1.0) * (SPAN - 1.0)
	var i := mini(int(a), SPAN - 2)
	var t := a - i
	var s := clampf(d.dot(e2) / (half2 * 1.4) + 0.5, -0.2, 1.2)
	return lerpf(lerpf(_h[i * 2], _h[i * 2 + 1], s), lerpf(_h[i * 2 + 2], _h[i * 2 + 3], s), t)


## 静かな水面 (高さ y) に浮いているときの [浮力, モーメント] (b の座標のまま、重心まわり)
func rest(b: Basis, y: float) -> Array:
	var tall := _tall(b)
	var F := 0.0
	var M := Vector3.ZERO
	for i in _c.size():
		var r := b * _c[i]
		var k := clampf((y - r.y) / tall + 0.5, 0.0, 1.0)
		if k > 0.0:
			var f := RHO * G * _v[i] * k
			F += f
			M += r.cross(Vector3(0.0, f, 0.0))
	return [F, M]


func _tall(b: Basis) -> float:
	return maxf(absf(b.x.y) * _size.x + absf(b.y.y) * _size.y + absf(b.z.y) * _size.z, 0.02)


## 水の力とモーメント (世界の座標、重心まわり)。gain: 浮力の倍率、I: 機体の軸の慣性モーメント
func force(o: Ocean, xf: Transform3D, v: Vector3, w: Vector3, mass: float, I: Vector3, dt: float, gain := 1.0) -> Array:
	share = 0.0
	sunk = 0.0
	lift = [Vector3.ZERO, Vector3.ZERO]
	if not ready() or lowest(xf.basis) + xf.origin.y > (o.max_height() if o else 0.0) + 0.5:
		return [Vector3.ZERO, Vector3.ZERO]
	_sample(o, xf)
	var b := xf.basis
	var bi := b.inverse()
	var tall := _tall(b)
	var B := Vector3.ZERO
	var MB := Vector3.ZERO
	var F := Vector3.ZERO
	var M := Vector3.ZERO
	var damp := 0.5 * sqrt(G / maxf(box.size[box.size.min_axis_index()] * 0.5, 0.3))
	# 水の上へ向いた面は、流れが空気を引き込んで離れるので、斜めに押す力は弱い
	var kx := Vector2(0.25 if b.x.y > 0.3 else 0.9, 0.25 if b.x.y < -0.3 else 0.9)      # + の面、- の面
	var ky := Vector2(0.25 if b.y.y > 0.3 else 0.9, 0.25 if b.y.y < -0.3 else 0.9)
	for i in _c.size():
		var r := b * _c[i]
		var p := xf.origin + r
		var k := clampf((height(p) - p.y) / tall + 0.5, 0.0, 1.0)
		if k <= 0.0:
			continue
		var vol := _v[i] * k
		sunk += vol
		var buoy := Vector3(0.0, RHO * G * vol * gain, 0.0)
		B += buoy
		MB += r.cross(buoy)
		var s := clampf((p - _mid).dot(e1) / (half1 * 0.7), -1.0, 1.0)
		var vr := v + w.cross(r) - (_vw[1].lerp(_vw[2], s) if s > 0.0 else _vw[1].lerp(_vw[0], -s))
		var u := bi * vr
		var ap := _ap[i]
		var an := _an[i]
		var q := 0.5 * RHO * k
		# 横・底の面が水を押す力。前へ進みながら押すと、流れを曲げるぶん強い (滑走)
		var f := Vector3(-q * (ap.x if u.x > 0.0 else an.x) * u.x * (absf(u.x) + (kx.x if u.x > 0.0 else kx.y) * absf(u.z)),
			-q * (ap.y if u.y > 0.0 else an.y) * u.y * (absf(u.y) + (ky.x if u.y > 0.0 else ky.y) * absf(u.z)), 0.0)
		# 船首・船尾の丸みに、前後の流れが当たる力
		var net := ap - an
		var area := net.length()
		if area > 0.0:
			var nn := net / area
			var vn := u.z * nn.z
			if vn > 0.0:
				f -= nn * (q * area * vn * vn)
			else:
				f.z -= q * absf(net.z) * u.z * absf(u.z) * 0.08
		f.z -= q * CF * 0.7 * (ap.x + an.x + ap.y + an.y) * u.z * absf(u.z)
		f = b * f
		f.y -= RHO * vol * damp * vr.y        # 上下に動くと、波を作って逃げる
		F += f
		M += r.cross(f)
	if sunk <= 0.0:
		return [Vector3.ZERO, Vector3.ZERO]
	share = B.y / (mass * G)
	# 波を作る抵抗: 船の長さで決まる速さ (フルード数 0.5) の前後でいちばん大きい
	var vh := v - _vw[1]
	vh.y = 0.0
	var go := vh.length()
	var fr := go / sqrt(G * 2.0 * half1)
	F -= vh / maxf(go, 0.01) * (minf(B.y, mass * G * 1.5) * 0.06 * smoothstep(0.15, 0.5, fr) / (1.0 + 2.0 * maxf(fr - 0.5, 0.0)))
	# 1 刻みで動きが逆転するほど強くはならない
	var lim := mass * ((v - _vw[1]).length() + w.length() * half1) * 0.4 / dt
	var over := F.length() / maxf(lim, 1.0)
	if over > 1.0:
		F /= over
		M /= over
	var turn := bi * M
	var spin := (w.length() + (v - _vw[1]).length() / half1) * 0.4 / dt
	M = b * turn.clamp(-I * spin, I * spin)
	lift = [B, MB]
	return [B + F, MB + M]
