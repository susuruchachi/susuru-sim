class_name WaterBlast
extends Node3D
## 噴射・プロペラの風が水面に当たって、水面を凹ませ、しぶきと霧を飛ばす。飛行機に限らず、毎コマ push() を呼べば何でも使える。
##
## - 凹み: 噴流は進むほど太く弱くなる (乱れた自由噴流)。凹みから押しのけた水の重さ = 噴流が水面を押す力。
##   深すぎる穴は壁が崩れて横へ広がる。水には慣性があるので、遅れて凹み、噴射が止まると跳ね返って水柱が立つ
## - 速く通り過ぎる噴流は、水が動く前に去るので凹まず、しぶきと泡の筋だけが残る
## 見た目だけで、船の浮力には効かない。形と泡は ocean.gdshader (dent_height, dent_foam)。

const RHO_W := 1025.0
const RHO_A := 1.225
const G := 9.81
const SPREAD := 0.076       # 噴流の圧力の広がり [m/m] (速さの半値幅 0.1 から)
const REACH := 250.0        # これより高い噴流は調べない [m]
const MARK_LIFE := 7.0      # 通った跡の泡が消えるまで [秒]
const DROPS: Array[int] = [120, 260, 450]
const MIST: Array[int] = [50, 100, 170]

var ocean: Ocean
## 画質の「しぶき」 0〜2
var quality := 1:
	set(v):
		if v != quality:
			quality = v
			_make_particles()
## key → {x, z, b = 半径, h = 凹みの深さ, hv = その速さ, want = 目標の深さ, u = 水面の風の速さ, p = 圧力, dir, live, ph = さざ波の位相, wob}
var dents := {}
var drops: Spray
var mist: PlanePuffs

var _pushed := {}
var _marks: Array[Vector4] = []     # (x, z, 半径, 強さ) 新しい順
var _head := Vector4.ZERO           # 速く進んでいる間の、跡の先頭 (今の場所)
var _mark_age := PackedFloat32Array()
var _shown := false
var _near_r := 0.0
var _t := 0.0
var _due_drop := 0.0
var _due_mist := 0.0


## 噴流が水面に当たる様子。H = 噴き出し口の水面からの高さ、down = 向きの下向きの成分 (1 = 真下)、
## force = 推力 [N]、r = 噴き出し口の半径 [m]
## → {s = 当たる所までの道のり, b = 広がり [m], h = 凹みの深さ [m], u = 水面の風 [m/s], p = 圧力 [Pa]}
static func impact(H: float, down: float, force: float, r: float) -> Dictionary:
	H = maxf(H, 0.0)
	var s := H / maxf(down, 0.01)
	var hit := 1.0
	if down < 0.25:
		# 水面とほぼ平行な噴流: 広がった縁がいちばん強く触れる所
		var best := -1.0
		s = H
		for i in 12:
			var si := maxf(H, r) * pow(1.35, i)
			var bi := _width(si, r)
			var off := maxf(H - down * si, 0.0) / bi
			var v := exp(-off * off) / (bi * bi)
			if v > best:
				best = v
				s = si
				hit = exp(-off * off)
	var b := _width(s, r)
	var p := force * hit / (PI * b * b)
	var push := force * hit * maxf(down, 0.08)
	var h := 0.0
	for i in 4:      # 穴の底までの分も広がる
		b = _width(s + h, r)
		h = lerpf(h, push / (RHO_W * G * PI * b * b), 0.6)
	h = push / (RHO_W * G * PI * b * b)
	if h > b:
		b = pow(push / (RHO_W * G * PI), 1.0 / 3.0)
		h = b
	return {"s": s, "b": b, "h": h, "p": p, "u": sqrt(2.0 * p / RHO_A)}


static func _width(s: float, r: float) -> float:
	return 0.9 * r + SPREAD * maxf(s - 4.0 * r, 0.0)


## 水面の風の速さ → しぶきと泡の強さ 0〜1 (10 m/s ほどから波頭がちぎれ始める)
static func strength(u: float) -> float:
	return smoothstep(7.0, 58.0, u)


## 今のコマの噴射を 1 本知らせる。key: 噴き出し口ごとの名前、dir: 風の出る向き、force: 推力 [N]、r: 半径 [m]、
## 噴き出し口が水に沈んでいてもよい (浅ければ、水面が沸き立つ)。
## vel: 噴き出し口の、空気に対する速さ、wet: 当たる点が水面なら真を返すもの (省けばいつも水面)、
## swept: 進む分だけ噴流が後ろへ流される (偽 = 翼の吹き下ろしのように、機体と一緒に進む)
func push(key: Variant, pos: Vector3, dir: Vector3, force: float, r: float, vel := Vector3.ZERO, wet := Callable(), swept := true) -> void:
	if pos.y > REACH or force < 200.0 or r <= 0.0:
		return
	# 進みながら吹くと、噴流は後ろへ流される
	var ue := 0.6 * sqrt(force / (RHO_A * PI * r * r))
	var d := (dir * ue - (vel if swept else Vector3.ZERO)).normalized()
	var H := pos.y - ocean.height_at(pos.x, pos.z)
	if H < -r:
		# 水の中の噴き出し口: 噴流は水に混じって弱まりながら、後ろの水面を沸き立たせる
		var deep := -H - r
		if deep > 12.0 * r:
			return
		force *= exp(-deep / (4.0 * r))
		pos += Vector3(d.x, 0.0, d.z) * 2.0 * deep
		pos.y -= H
		H = 0.0
		d.y = minf(d.y, 0.0)
	if d.y > 0.12:
		return
	var it := impact(H, maxf(-d.y, 0.0), force, r)
	if it.u < 6.0:
		return
	var at := pos + d * float(it.s)
	if wet.is_valid() and not wet.call(Vector3(at.x, 0.0, at.z)):
		return
	# 水が動き出すより早く通り過ぎると凹まない
	var go := Vector2(vel.x, vel.z).length()
	var stay := 2.0 * float(it.b) / maxf(go, 0.01) * sqrt(G / float(it.b))
	it.h *= 1.0 - exp(-stay * stay * 0.5)
	it.at = Vector2(at.x, at.z)
	it.dir = Vector2(d.x, d.z)
	it.go = go
	_pushed[key] = it


func _ready() -> void:
	_make_particles()


func _make_particles() -> void:
	if ocean == null:
		return
	if drops == null:
		drops = Spray.new()
		drops.name = "Drops"
		add_child(drops)
		drops.set_foam(ocean.foam_texture())
		drops.set_streak(1.0)
		drops.visible = false
	drops.set_capacity(DROPS[quality])
	if mist:
		mist.queue_free()
	mist = PlanePuffs.new()
	mist.name = "Mist"
	add_child(mist)
	mist.setup(MIST[quality])
	(mist.material_override as ShaderMaterial).set_shader_parameter("on_sea", true)


func geo_rebase(sh: Geo.Shift) -> void:
	for d: Dictionary in dents.values():
		var p: Vector2 = sh.v2(Vector2(d.x, d.z))
		d.x = p.x
		d.z = p.y
	for i in _marks.size():
		var p: Vector2 = sh.v2(Vector2(_marks[i].x, _marks[i].y))
		_marks[i].x = p.x
		_marks[i].y = p.y
	for it: Dictionary in _pushed.values():
		it.at = sh.v2(it.at)


func _process(delta: float) -> void:
	mist.advance(minf(delta, 0.1))
	if _pushed.is_empty() and dents.is_empty() and _marks.is_empty():
		if _shown:
			_shown = false
			_near_r = 0.0
			ocean.set_dents([], [], Vector4.ZERO, Vector3.ZERO)
		return
	_shown = true
	step(minf(delta, 0.1))
	_show()


## 凹みの動き (dt 秒ぶん)
func step(dt: float) -> void:
	_t += dt
	for key: Variant in _pushed:
		var it: Dictionary = _pushed[key]
		if not dents.has(key):
			dents[key] = {"x": it.at.x, "z": it.at.y, "b": it.b, "h": 0.0, "hv": 0.0, "u": 0.0, "ph": 0.0, "wob": randf() * TAU, "live": true}
		var d: Dictionary = dents[key]
		d.x = it.at.x
		d.z = it.at.y
		d.b = lerpf(d.b, it.b, 1.0 - exp(-dt / 0.25))
		d.want = it.h
		d.p = it.p
		d.dir = it.dir
		d.go = it.go
		d.u = lerpf(d.u, it.u, 1.0 - exp(-dt / 0.2))
		d.live = true
	for key: Variant in dents.keys():
		var d: Dictionary = dents[key]
		if not _pushed.has(key):
			if d.live:
				d.live = false
				d["splash"] = d.h > 0.25
			d.want = 0.0
			d.u = lerpf(d.u, 0.0, 1.0 - exp(-dt / 0.5))
		# 水面の揺れ (広がり b の凹みの固有の周期)。噴流の乱れで底が踊る
		var w := sqrt(G / maxf(d.b, 0.2))
		var goal: float = d.want * (1.0 + 0.1 * sin(_t * w * 2.3 + d.wob) + 0.07 * sin(_t * w * 3.7 + 2.0 * d.wob))
		var n := ceili(dt * w / 0.2)
		var h := dt / n
		for i in n:
			d.hv += (w * w * (goal - d.h) - 2.0 * 0.32 * w * d.hv) * h
			d.h += d.hv * h
		d.ph = fposmod(d.ph + sqrt(G * ripple_k(d)) * dt, TAU)
		if not d.live:
			if d.get("splash", false) and d.h < 0.0:
				d["splash"] = false
				_column(d)
			if absf(d.h) < 0.02 and absf(d.hv) < 0.03 and d.u < 3.0:
				dents.erase(key)
	_overlap()
	_emit(dt)
	_mark(dt)
	_pushed.clear()


## 近くに並んだ噴流の凹みが重なって深くなりすぎたら、押しのける水の量はそのままで横へ広げる
func _overlap() -> void:
	var l := dents.values()
	for d: Dictionary in l:
		var sum := 0.0
		for o: Dictionary in l:
			var q := Vector2(o.x - d.x, o.z - d.z).length() / maxf(o.b, 0.1)
			sum += maxf(o.h, 0.0) * exp(-q * q)
		d["wide"] = maxf(pow(sum / maxf(d.b, 0.1), 1.0 / 3.0), 1.0)


static func ripple_k(d: Dictionary) -> float:
	return TAU / clampf(0.6 + 2.0 * absf(d.h) + 0.05 * d.u, 0.8, maxf(1.3 * d.b, 0.8))


func _emit(dt: float) -> void:
	var total := 0.0
	var live: Array[Dictionary] = []
	for d: Dictionary in dents.values():
		if d.live and strength(d.u) > 0.01:
			live.append(d)
			total += strength(d.u)
	if live.is_empty():
		return
	var amount := minf(total, 1.0)
	_due_drop = minf(_due_drop + DROPS[quality] / 1.6 * amount * dt, 40.0)
	_due_mist = minf(_due_mist + MIST[quality] / 2.6 * amount * dt, 20.0)
	while _due_drop >= 1.0:
		_due_drop -= 1.0
		_drop(_pick(live, total), dt)
	while _due_mist >= 1.0:
		_due_mist -= 1.0
		_puff(_pick(live, total), dt)


func _pick(l: Array[Dictionary], total: float) -> Dictionary:
	var k := randf() * total
	for d in l:
		k -= strength(d.u)
		if k <= 0.0:
			return d
	return l[-1]


## 縁のどこか: [場所, 外への向き]。速く通るときは、このコマで進んだ道の上に散らす
func _rim(d: Dictionary, dt: float) -> Array:
	var o := Vector2.from_angle(randf() * TAU)
	var b: float = d.b * d.wide
	var p: Vector2 = Vector2(d.x, d.z) + o * b * randf_range(0.9, 1.7)
	var along: Vector2 = d.dir
	p += along.normalized() * d.go * dt * randf() if along.length() > 0.1 else Vector2.ZERO
	var out := (o + along * 1.2).normalized()
	return [Vector3(p.x, ocean.height_at(p.x, p.y) + 0.15 * maxf(d.h, 0.0), p.y), Vector3(out.x, 0.0, out.y)]


func _drop(d: Dictionary, _dt: float) -> void:
	var it := _rim(d, _dt)
	# 大半は縁から低くめくれ上がる水の幕、残りは高く飛ぶ細かい粒
	var curtain := randf() < 0.65
	var v: float = (1.3 * sqrt(2.0 * d.p / RHO_W) + 0.04 * d.u) * (randf_range(0.25, 0.55) if curtain else randf_range(0.5, 1.05))
	var a := randf_range(0.7, 1.25)
	var size := clampf(0.3 * d.b * d.wide, 0.12, 2.2) * lerpf(0.25, 1.0, strength(d.u)) * (randf_range(0.8, 1.7) if curtain else randf_range(0.25, 0.6))
	var up := v * sin(a)
	drops.emit(it[0], it[1] * v * cos(a) * 1.3 + Vector3.UP * up, size, clampf(2.4 * up / G, 0.5, 3.5), it[0].y - 0.3)


func _puff(d: Dictionary, dt: float) -> void:
	var it := _rim(d, dt)
	var k := strength(d.u)
	var b: float = d.b * d.wide
	mist.puff(it[0] + Vector3.UP * 0.25 * b, it[1] * minf(d.u * 0.35, 24.0) * randf_range(0.6, 1.2) + ocean.wind_velocity() * 0.5,
		clampf(b * 0.6, 0.5, 5.0), clampf(b * 1.5 + 0.03 * d.u, 1.5, 14.0), randf_range(1.4, 2.8), Color(1.25, 1.3, 1.35, 0.07 + 0.3 * k), 1.3, 0.4 + 1.6 * k)


## 噴射が止まった穴に水が戻って、真ん中から立ち上がる水柱
func _column(d: Dictionary) -> void:
	var top := sqrt(2.0 * G * maxf(absf(d.hv) * sqrt(d.b / G), 0.2) * 2.0)
	for i in mini(int(8 + 14 * d.b), DROPS[quality] / 3):
		var o := Vector2.from_angle(randf() * TAU) * randf()
		var up := top * randf_range(0.4, 1.0)
		var p: Vector2 = Vector2(d.x, d.z) + o * d.b * 0.4
		drops.emit(Vector3(p.x, ocean.height_at(p.x, p.y), p.y), Vector3(o.x * 0.25 * top, up, o.y * 0.25 * top),
			clampf(0.3 * d.b, 0.15, 1.8) * randf_range(0.6, 1.2), 2.2 * up / G + 0.2, -2.0)


## 通った跡の泡
func _mark(dt: float) -> void:
	_head = Vector4.ZERO
	for i in range(_marks.size() - 1, -1, -1):
		_mark_age[i] += dt
		if _mark_age[i] > MARK_LIFE:
			_marks.remove_at(i)
			_mark_age.remove_at(i)
	var c := Vector2.ZERO
	var sum := 0.0
	var go := 0.0
	var top := 0.0
	for d: Dictionary in dents.values():
		if d.live:
			var k := strength(d.u)
			top = maxf(top, k)
			c += Vector2(d.x, d.z) * k
			sum += k
			go = maxf(go, d.go)
	if sum < 0.02:
		return
	c /= sum
	# 速く通り過ぎた所は、吹かれた時間が短いぶん薄く、細い
	var brief := smoothstep(8.0, 40.0, go)
	var amount := top * lerpf(0.75, 0.5, brief)
	var r := 0.0
	for d: Dictionary in dents.values():
		if d.live:
			r = maxf(r, Vector2(d.x, d.z).distance_to(c) + lerpf(1.6, 1.0, brief) * d.b * d.wide)
	if go > 8.0:
		_head = Vector4(c.x, c.y, r, amount * smoothstep(8.0, 16.0, go))
	var gap := maxf(r, go * MARK_LIFE / float(ocean.dent_marks() - 2))
	if _marks.is_empty() or Vector2(_marks[0].x, _marks[0].y).distance_to(c) > gap:
		_marks.push_front(Vector4(c.x, c.y, r, amount))
		_mark_age.insert(0, 0.0)
		if _marks.size() > ocean.dent_marks() - 1:
			_marks.pop_back()
			_mark_age.resize(_marks.size())
	elif Vector2(_marks[0].x, _marks[0].y).distance_to(c) < 0.5 * r:
		# 同じ所に吹き続けている間は、泡が古くならない
		_mark_age[0] = 0.0
		_marks[0].z = maxf(_marks[0].z, r)
		_marks[0].w = maxf(_marks[0].w, amount)


func _show() -> void:
	var l := dents.values()
	if l.size() > Ocean.DENTS:
		l.sort_custom(func(p, q): return absf(p.h) * p.b + p.u * 0.02 > absf(q.h) * q.b + q.u * 0.02)
		l.resize(Ocean.DENTS)
	var a: Array[Vector4] = []
	var m: Array[Vector4] = []
	var lo := Vector2(1e9, 1e9)
	var hi := -lo
	var near := Vector3.ZERO
	var big := 0.0
	for d: Dictionary in l:
		var b: float = d.b * d.wide
		var h: float = d.h / (d.wide * d.wide)
		a.append(Vector4(d.x, d.z, b, h))
		# 輪の波と放射状の泡は、その場に留まって吹くときだけ。進むと後ろの筋 (跡) になる
		var still := exp(-pow(d.get("go", 0.0) / 14.0, 2.0))
		a.append(Vector4(strength(d.u) * still, still * minf(0.1 * absf(h) + 0.004 * minf(d.u, 50.0), 0.26 / ripple_k(d)), ripple_k(d), d.ph))
		var r := b * 7.0 + 3.0
		lo = lo.min(Vector2(d.x - r, d.z - r))
		hi = hi.max(Vector2(d.x + r, d.z + r))
		if absf(h) * b > big:
			big = absf(h) * b
			near = Vector3(d.x, 0.0, d.z)
		if absf(h) > 0.08:
			_near_r = maxf(_near_r, b * 4.0)
	if _head.w > 0.0:
		m.append(_head)
		lo = lo.min(Vector2(_head.x - 1.5 * _head.z, _head.y - 1.5 * _head.z))
		hi = hi.max(Vector2(_head.x + 1.5 * _head.z, _head.y + 1.5 * _head.z))
	for i in _marks.size():
		var k := _marks[i]
		var t := _mark_age[i] / MARK_LIFE
		var r := k.z * (1.0 + 0.6 * t)
		m.append(Vector4(k.x, k.y, r, k.w * (1.0 - t) * (1.0 - t) * (1.0 if _head.w > 0.0 else smoothstep(0.0, 0.1, t))))
		lo = lo.min(Vector2(k.x - 1.5 * r, k.y - 1.5 * r))
		hi = hi.max(Vector2(k.x + 1.5 * r, k.y + 1.5 * r))
	# 凹みのまわりだけ海面を細かくする (大きさは段階で変え、格子を作り直しすぎない)
	var ext := 0.0
	if big > 0.0 and _near_r > 0.0:
		ext = 12.0 if _near_r < 12.0 else (24.0 if _near_r < 24.0 else 48.0)
		for d: Dictionary in l:
			near = near.lerp(Vector3(d.x, 0.0, d.z), 1.0 / (l.find(d) + 1.0))
	ocean.set_dents(a, m, Vector4(lo.x, lo.y, hi.x, hi.y), Vector3(near.x, ext, near.z))
