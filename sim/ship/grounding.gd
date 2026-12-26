class_name ShipGrounding
extends RefCounted
## 地形への当たり: 海岸・岸壁にぶつかる、海底に乗り上げる (座礁)。
## 船体の上の数十点 (キール・ビルジ・水線の左右・船首尾) で地面の高さ height_at(p) を調べ、
## めり込んだ点にばね・ダンパーの押し返しと摩擦 (クーロン) を加える。
## - 陸 (高さ > 0): 海岸線 (高さ 0 の線) を縦の壁として扱う。高さの画素は 10 m ほどで、
##   そのまま斜面にすると岸壁が浜のようななだらかな坂になり船が乗り上げてしまうため。
## - 海底 (高さ < 0, 水深が分かるところ): 斜面の向きに押し返す。
## - 地理院の標高は海が「値なし」(= 0 m) なので、0 m は水深不明として当たりなし。
## 軽くするため、陸や浅い海が近いかを 0.25 秒ごとに 5x5 点で調べ、近いときだけ毎ステップ点を調べる。

## 摩擦係数 (鋼と砂・泥でおよそ 0.3〜0.5)
const FRICTION := 0.4
## 押し返しの固有振動数 [Hz] と減衰比。点 N_SHARE 個で船の重さを受けるとして点のばねを決める。
## 船の重さはふつう浮力が受けているので、地面は浮力が減った分だけ受ければよい。
## 以前は 4 点で全重量 (キールの 10 点が 1 m めり込むと重さの 10 倍) になっていて、
## 座礁すると船が大きく跳ねた。12 点で分け、臨界減衰より少し強めに止める
const FREQ := 1.0
const ZETA := 1.2
const N_SHARE := 12.0
## 勾配を調べる距離 [m] と、陸へのめり込みの上限 [m] (平らな陸の奥で力が大きくなりすぎないように)
const GRAD_STEP := 5.0
const MAX_PEN := 3.0
const SCAN_EVERY := 0.25

## 船体の上の点 (船の座標)
var points := PackedVector3Array()
## 海底に乗っているか / 陸 (海岸・岸壁) に当たっているか / 地面からの力の大きさ [N]
var aground := false
var ashore := false
var contact_force := 0.0

## 点ごとに、当たって・こすって失ったエネルギー [J] (時間とともに薄れる) と、一番大きい点 (-1 = なし)
var strain := PackedFloat32Array()
var worst := -1

var _near := false
var _dt := 0.0
var _scan_t := 0.0
var _radius := 0.0
var _keel_depth := 0.0
var _touch := PackedByteArray()   # 点ごとに、前のステップで当たっていたか
var _odd := 0


## 船体の三角形から当たりを調べる点を選ぶ。waterline: 設計水線の高さ (船の座標)
func setup(tris: PackedVector3Array, waterline: float) -> void:
	points.clear()
	if tris.is_empty():
		return
	var lo := tris[0]
	var hi := tris[0]
	for p in tris:
		lo = lo.min(p)
		hi = hi.max(p)
	_radius = 0.5 * Vector2(hi.x - lo.x, hi.z - lo.z).length()
	_keel_depth = waterline - lo.y
	# 長さを 10 区画に分け、区画ごとに一番低い点と、水線のあたりで一番外側の左右の点
	const N := 10
	var band_lo := waterline - 0.5 * (waterline - lo.y)
	var band_hi := waterline + 0.3 * (hi.y - waterline)
	var keel: Array = []
	var port: Array = []
	var stbd: Array = []
	keel.resize(N)
	port.resize(N)
	stbd.resize(N)
	var bow := Vector3(0.0, 0.0, INF)
	var stern := Vector3(0.0, 0.0, -INF)
	for p in tris:
		var i := clampi(int((p.z - lo.z) / maxf(hi.z - lo.z, 0.01) * N), 0, N - 1)
		if keel[i] == null or p.y < keel[i].y:
			keel[i] = p
		if p.y >= band_lo and p.y <= band_hi:
			if port[i] == null or p.x < port[i].x:
				port[i] = p
			if stbd[i] == null or p.x > stbd[i].x:
				stbd[i] = p
			if p.z < bow.z:
				bow = p
			if p.z > stern.z:
				stern = p
	for a in [keel, port, stbd]:
		for p in a:
			if p != null:
				points.append(p)
	for p in [bow, stern]:
		if is_finite(p.z):
			points.append(p)


## 毎ステップ呼ぶ。ground: height_at(Vector3) -> float (NAN = 分からない) を持つもの (Terrain)
func apply(body: RigidBody3D, ground: Object, delta: float) -> void:
	var xf := body.global_transform
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = SCAN_EVERY
		_near = _scan(ground, xf)
	aground = false
	ashore = false
	contact_force = 0.0
	worst = -1
	if not _near:
		return
	_dt = delta
	if strain.size() != points.size():
		strain.resize(points.size())
		strain.fill(0.0)
	var has_coast := ground.has_method("coast_at")
	var m := body.mass
	var k := m * pow(TAU * FREQ, 2.0) / N_SHARE
	var c := 2.0 * ZETA * sqrt(k * m / N_SHARE)
	var com := xf * body.center_of_mass
	var total := Vector3.ZERO
	_odd = 1 - _odd
	_touch.resize(points.size())
	for i in points.size():
		# 前のステップで当たっていない点は 2 回に 1 回だけ調べる (1/60 秒で進むのは十数 cm なので当たり方は変わらない)
		if _touch[i] == 0 and (i & 1) == _odd:
			continue
		_touch[i] = 0
		var p := xf * points[i]
		if PanamaCanal.near:
			var ct = PanamaCanal.contact(p, com)
			if ct != null:
				# 閘門の中: 高さの格子 (約 10 m) では粗いので、壁・扉・底の面で調べる
				if not ct.is_empty():
					total += _push(i, body, p, ct[0], ct[1], com, k, c)
					ashore = true
					_touch[i] = 1
				continue
		var h: float = ground.height_at(p)
		if is_nan(h):
			continue
		# 岸の壁: 描画と同じ滑らかな海岸線 (Terrain.coast_at) で。高さの補間の海岸線は画素の階段で波打ち、引っかかる
		var cs: Vector3 = ground.coast_at(p) if has_coast else Vector3(-1.0, 0.0, 0.0)
		if cs.x >= 0.0:
			if cs.x > 0.5:
				if p.y >= maxf(h, 0.5):
					continue
				_touch[i] = 1
				var gs := Vector2(cs.y, cs.z).length()
				var nw := Vector3.UP if gs < 1e-4 else Vector3(-cs.y, 0.0, -cs.z) / gs
				var pw := MAX_PEN if gs < 1e-4 else minf((cs.x - 0.5) / gs, MAX_PEN)
				ashore = true
				total += _push(i, body, p, nw, pw, com, k, c)
				continue
			if h > 0.0:
				continue
		if h <= p.y or absf(h) < 0.02:
			continue
		_touch[i] = 1
		var gx: float = (ground.height_at(p + Vector3(GRAD_STEP, 0, 0)) - h) / GRAD_STEP
		var gz: float = (ground.height_at(p + Vector3(0, 0, GRAD_STEP)) - h) / GRAD_STEP
		if is_nan(gx):
			gx = 0.0
		if is_nan(gz):
			gz = 0.0
		var n: Vector3
		var pen: float
		if h > 0.0:
			# 陸: 海岸線を縦の壁に。めり込み = 海岸線から陸側へ入った距離 ≈ 高さ / 勾配
			var g := Vector2(gx, gz).length()
			if g < 0.02:
				n = Vector3.UP
				pen = minf(h - p.y, MAX_PEN)
			else:
				n = Vector3(-gx, 0.0, -gz) / g
				pen = minf(h / g, MAX_PEN)
			ashore = true
		else:
			n = Vector3(-gx, 1.0, -gz).normalized()
			# 水深のタイルが後から読み込まれると海底が急に上がることがある。
			# めり込みをそのまま力にすると船が吹き飛ぶ (値が発散して落ちる) ので上限を
			pen = minf((h - p.y) * n.y, MAX_PEN)
			aground = true
		total += _push(i, body, p, n, pen, com, k, c)
	contact_force = total.length()

## 氷山 (Icebergs) など、地面以外の動かない物から。strain に傷みがたまる
func push(i: int, body: RigidBody3D, p: Vector3, n: Vector3, pen: float, com: Vector3, k: float, c: float, dt: float) -> Vector3:
	_dt = dt
	if strain.size() != points.size():
		strain.resize(points.size())
		strain.fill(0.0)
	return _push(i, body, p, n, pen, com, k, c)


## 点 p を向き n へ押し返す力 (ばね・ダンパーと摩擦) を加える
func _push(i: int, body: RigidBody3D, p: Vector3, n: Vector3, pen: float, com: Vector3, k: float, c: float) -> Vector3:
	var r := p - com
	var vel := body.linear_velocity + body.angular_velocity.cross(r)
	var vn := vel.dot(n)
	var fn := maxf(k * pen - c * vn, 0.0)
	var vt := vel - n * vn
	var vts := vt.length()
	var f := n * fn
	if vts > 1e-4:
		f -= vt / vts * (FRICTION * fn * minf(vts / 0.2, 1.0))
	body.apply_force(f, p - body.global_position)
	# ゆっくりした接岸 (0.5 m/s まで) では外板は傷まない
	if vel.length_squared() > 0.25:
		strain[i] = strain[i] * (1.0 - _dt / 20.0) + (FRICTION * fn * vts + fn * maxf(-vn, 0.0)) * _dt
		if worst < 0 or strain[i] > strain[worst]:
			worst = i
	return f


## 船のまわり (5x5 点) に陸か、キールが届きそうな浅い海があるか
func _scan(ground: Object, xf: Transform3D) -> bool:
	if aground or ashore:
		return true
	var o := xf.origin
	var r := _radius + 25.0
	# 船体の一番深い所 (沈んでいく船は、沈んだ分と縦の傾きの分だけ深い)
	var deep := _keel_depth + 6.0 - minf(o.y, 0.0) + _radius * maxf(absf(xf.basis.z.y) - 0.1, 0.0)
	for i in 5:
		for j in 5:
			var p := o + Vector3((i - 2) * 0.5 * r, 0.0, (j - 2) * 0.5 * r)
			var h: float = ground.height_at(p)
			if is_nan(h):
				continue
			if h > 0.02 or (h < -0.02 and h > -deep):
				return true
	return false
