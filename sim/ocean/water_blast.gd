class_name WaterBlast
extends Node3D
## 噴射・プロペラの風が水面に当たって、水面を凹ませ、しぶきと霧を飛ばす。飛行機に限らず、毎コマ push() を呼べば何でも使える。
##
## - 凹み: 噴流は進むほど太く弱くなる (乱れた自由噴流)。凹みから押しのけた水の重さ = 噴流が水面を押す力。
##   深すぎる穴は壁が崩れて横へ広がる。水には慣性があるので、遅れて凹み、噴射が止まると跳ね返って水柱が立つ
## - 斜めに当たる噴流は、水面を細長い谷に掘る。海面すれすれを飛ぶ物のまわりの気流 (skim) も、下から後ろへ谷を引く
## - 速く通り過ぎる弱い噴流は、水が動く前に去るのでほとんど凹まず、しぶきと泡の筋だけが残る
## 見た目だけで、船の浮力には効かない。形と泡は ocean.gdshader (dent_height, dent_foam)。

const RHO_W := 1025.0
const RHO_A := 1.225
const G := 9.81
const SPREAD := 0.076       # 噴流の圧力の広がり [m/m] (速さの半値幅 0.1 から)
const REACH := 250.0        # これより高い噴流は調べない [m]
const LONG := 7.0           # 斜めの噴流の谷の長さは、幅の何倍までか
const TRAIL := 240.0        # 通り過ぎた後ろに残る谷の、いちばん長いとき [m]
const MARK_LIFE := 7.0      # 通った跡の泡が消えるまで [秒]
const DROPS: Array[int] = [120, 260, 450]
const MIST: Array[int] = [60, 130, 220]

var ocean: Ocean
## 画質の「しぶき」 0〜2
var quality := 1:
	set(v):
		if v != quality:
			quality = v
			_make_particles()
## key → {x, z, b = 半径, h = 凹みの深さ, hv = その速さ, want = 目標の深さ, u = 水面の風の速さ, p = 圧力, dir, live, ph = さざ波の位相, wob,
## ax = 谷の向き (水平)、a = 谷の長さの半分 [m] (0 = 丸い穴)、tail = 通り過ぎた跡の谷の割合 0〜1}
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
## → {s = 当たる所までの道のり, b = 広がり [m], long = 谷の長さ ÷ 幅 (真下なら 1), h = 凹みの深さ [m], u = 水面の風 [m/s], p = 圧力 [Pa]}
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
	# 斜めに当たると、当たる所が前後に伸び、当たった後も水面をなめて谷を掘り進む
	var long := minf(pow(maxf(down, 0.05), -1.2), LONG)
	var p := force * hit / (PI * pow(_width(s, r), 2.0))
	# 水面を押す力: 下向きの成分と、水面をこする力の分
	var push := force * hit * minf(down + 0.3 * sqrt(maxf(1.0 - down * down, 0.0)), 1.0)
	var b := 0.0
	var h := 0.0
	for i in 4:      # 穴の底までの分も広がる
		b = _width(s + h, r)
		h = lerpf(h, push / (RHO_W * G * PI * b * b * long), 0.6)
	h = push / (RHO_W * G * PI * b * b * long)
	if h > b:
		b = pow(push / (RHO_W * G * PI * long), 1.0 / 3.0)
		h = b
	return {"s": s, "b": b, "long": long, "h": h, "p": p, "u": sqrt(2.0 * p / RHO_A)}


## 海面すれすれを速く飛ぶ物のまわりの気流。L・W・T = 進む向きの長さ・幅・高さ [m]、H = いちばん低い所の海面からの高さ、
## go = 速さ [m/s]。動圧の一部が水面を押す (音より速いと、衝撃波が遠くまで弱まらずに届く)
static func press(L: float, W: float, T: float, H: float, go: float) -> Dictionary:
	var r := 0.5 * sqrt(maxf(W * T, 0.01))
	var fast := smoothstep(0.8, 1.2, go / 340.0)
	var c := 0.5 * pow(r / (r + maxf(H, 0.0)), lerpf(2.0, 0.9, fast))
	var p := 0.5 * RHO_A * go * go * c
	var b := 0.5 * W + 0.3 * maxf(H, 0.0)
	# 押されている時間は短いが、動き出した水はそのまま沈み続け、通り過ぎた後ろが谷になる
	var h := minf(p / (RHO_W * G) * hold(L, b, go), b)
	return {"b": b, "h": h, "p": minf(p, 3.0 * RHO_W * G * maxf(h, 0.4)), "u": go * sqrt(c)}


## 長さ L の物が go [m/s] で通り過ぎる間に、幅 b の凹みがつり合いの深さのどれだけまで沈むか 0〜1
static func hold(L: float, b: float, go: float) -> float:
	return 1.0 - exp(-L / maxf(go, 0.01) * sqrt(G / maxf(b, 0.1)))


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
	var b: float = it.b
	var v2 := Vector2(vel.x, vel.z)
	it.h *= hold(2.0 * b * float(it.long), b, v2.length())
	var flat := Vector2(d.x, d.z)
	var jet := (flat.normalized() if flat.length() > 0.01 else Vector2.ZERO) * 2.0 * b * (float(it.long) - 1.0)
	_put(key, it, Vector2(at.x, at.z) - 0.15 * jet, jet, v2 if swept else Vector2.ZERO, flat, v2.length())


## 海面すれすれを飛ぶ物のまわりの気流を、毎コマ知らせる。pos: いちばん低い所の世界の座標 (x, z は真ん中)、
## size: (進む向きに見た長さ, 幅, 高さ) [m]、vel: 空気に対する速さ、wet: push と同じ
func skim(key: Variant, pos: Vector3, size: Vector3, vel: Vector3, wet := Callable()) -> void:
	var v := Vector2(vel.x, vel.z)
	var go := v.length()
	var H := pos.y - ocean.height_at(pos.x, pos.z)
	if go < 15.0 or H > REACH or H > 6.0 * maxf(size.y, size.z):
		return
	var it := press(size.x, size.y, size.z, H, go)
	if it.u < 7.0 or (wet.is_valid() and not wet.call(Vector3(pos.x, 0.0, pos.z))):
		return
	var back := -v / go
	# 頭の少し後ろから尾まで
	_put(key, it, Vector2(pos.x, pos.z) - back * 0.35 * size.x, back * 0.8 * size.x, v, back, go)


## from: 谷の始まり、line: 谷の向きと長さ、v: 通り過ぎる速さ (後ろへ、水が戻るまでの谷を継ぎ足す)
func _put(key: Variant, it: Dictionary, from: Vector2, line: Vector2, v: Vector2, dir: Vector2, go: float) -> void:
	var trail := (-v * 1.6 * sqrt(float(it.b) / G)).limit_length(TRAIL)
	var all := line + trail
	it.at = from + 0.5 * all
	it.a = 0.5 * all.length()
	it.ax = all.normalized() if it.a > 0.01 else Vector2.RIGHT
	it.tail = trail.length() / maxf(trail.length() + line.length() + float(it.b), 0.01)
	it.dir = dir
	it.go = go
	_pushed[key] = it


## 谷の深さの、始まり (u = 0) から終わり (u = 1) までの変わり方。ocean.gdshader の dent_along と同じ式。
## 吹き続けている谷は先ほど浅い。通り過ぎた跡の谷は、少し後ろがいちばん深く、終わりでは水が戻って盛り上がる
static func along(u: float, tail: float) -> float:
	return lerpf(lerpf(1.0, 0.3, smoothstep(0.1, 1.0, u)), smoothstep(-0.15, 0.3, u) * lerpf(1.0, -0.3, smoothstep(0.35, 0.95, u)), tail)


## (x, z) が凹み d でどれだけ下がるか [m] (縁の盛り上がりとさざ波は入れない)
static func depth_at(d: Dictionary, x: float, z: float) -> float:
	var wide: float = d.get("wide", 1.0)
	var p := Vector2(x - d.x, z - d.z)
	var a: float = d.a
	var t := clampf(p.dot(d.ax), -a, a)
	var q := (p - (d.ax as Vector2) * t).length() / maxf(d.b * wide, 0.1)
	if q > 3.0:
		return 0.0
	var k := along(t / a * 0.5 + 0.5, d.tail) if a > 0.01 else 1.0
	return d.h / (wide * wide) * lerpf(1.0, k, clampf(a / d.b, 0.0, 1.0)) * exp(-q * q)


func _ready() -> void:
	process_priority = 50      # 乗り物が push() し終わってから (速い物の谷が 1 コマ遅れて離れないように)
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
			dents[key] = {"x": it.at.x, "z": it.at.y, "b": it.b, "h": 0.0, "hv": 0.0, "u": 0.0, "ph": 0.0, "wob": randf() * TAU, "live": true, "a": it.a, "ax": it.ax, "tail": it.tail}
		var d: Dictionary = dents[key]
		d.x = it.at.x
		d.z = it.at.y
		d.b = lerpf(d.b, it.b, 1.0 - exp(-dt / 0.25))
		var soft := 1.0 - exp(-dt / 0.25)
		d.a = lerpf(d.a, it.a, soft)
		d.tail = lerpf(d.tail, it.tail, soft)
		var ax: Vector2 = (d.ax as Vector2).lerp(it.ax, soft)
		d.ax = ax.normalized() if ax.length() > 0.05 else it.ax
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
			var p := Vector2(d.x - o.x, d.z - o.z)
			var q := (p - (o.ax as Vector2) * clampf(p.dot(o.ax), -o.a, o.a)).length() / maxf(o.b, 0.1)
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
	for d in live:
		if _wall(d):
			_curtain(d, dt)
	while _due_mist >= 1.0:
		_due_mist -= 1.0
		var d := _pick(live, total)
		if not _wall(d):
			_puff(d, dt)


## 谷を引きながら進んでいるか (霧は、谷の両側に立つ壁になる)
static func _wall(d: Dictionary) -> bool:
	return d.go > 25.0 and d.tail > 0.2 and d.a > d.b


## 進む谷の両側に立ち上がる水煙の壁。進んだ道のりごとに帯を継ぎ足すので、速くても途切れない
func _curtain(d: Dictionary, dt: float) -> void:
	var b: float = d.b * d.wide
	var way: Vector2 = d.ax
	var run: float = d.get("run", 0.0) + d.go * dt
	if run >= 1.2 * b:
		var k := strength(d.u) * (0.35 + 0.65 * smoothstep(0.05, 1.0, d.h))
		var up := clampf(1.5 * sqrt(2.0 * G * maxf(d.h, 0.5)), 2.0, 32.0)
		var life := clampf(MIST[quality] * run / (2.6 * d.go), 0.4, 2.8)
		var from: Vector2 = Vector2(d.x, d.z) - way * d.a * 0.8 + way * run * 0.5
		for sx in [-1.0, 1.0]:
			var side := Vector2(-way.y, way.x) * float(sx)
			var p: Vector2 = from + side * b * randf_range(1.0, 1.4)
			mist.puff(Vector3(p.x, ocean.height_at(p.x, p.y) + 0.3 * b, p.y), Vector3(side.x, 0.0, side.y) * up * randf_range(0.5, 0.9),
				clampf(b * 0.7, 0.5, 16.0), clampf(b * 1.1 + 1.2 * up, 1.5, 60.0), life, Color(1.25, 1.3, 1.35, 0.2 + 0.6 * k), 1.0, up * randf_range(0.35, 0.6), dt * 0.5,
				Vector3(way.x, 0.0, way.y) * run)
		run = 0.0
	d["run"] = run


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
	var way: Vector2 = d.dir
	if d.a > 0.3 * b:
		# 谷: 両側の縁から。吹き始めの側ほど激しい
		var ax: Vector2 = d.ax
		var side := Vector2(-ax.y, ax.x) * (1.0 if randf() < 0.5 else -1.0)
		if randf() < d.a / (d.a + b):
			o = (side + ax * randf_range(-0.3, 0.3)).normalized()
		p = Vector2(d.x, d.z) + ax * d.a * (1.4 * pow(randf(), 2.0) - 1.0) + o * b * randf_range(0.8, 1.6)
	p += way.normalized() * minf(d.go * dt, 200.0) * randf() if way.length() > 0.1 else Vector2.ZERO
	var out := (o + way * 1.2 * (1.0 - 0.6 * minf(d.a / b, 1.0))).normalized()
	return [Vector3(p.x, ocean.height_at(p.x, p.y) + 0.15 * maxf(d.h, 0.0), p.y), Vector3(out.x, 0.0, out.y)]


func _drop(d: Dictionary, _dt: float) -> void:
	var it := _rim(d, _dt)
	# 大半は縁から低くめくれ上がる水の幕、残りは高く飛ぶ細かい粒
	var curtain := randf() < 0.65
	var v: float = (1.3 * sqrt(2.0 * d.p / RHO_W) + 0.04 * minf(d.u, 300.0)) * (randf_range(0.25, 0.55) if curtain else randf_range(0.5, 1.05))
	var a := randf_range(0.7, 1.25)
	var size := clampf(0.3 * d.b * d.wide, 0.12, 5.0) * lerpf(0.25, 1.0, strength(d.u)) * (randf_range(0.8, 1.7) if curtain else randf_range(0.25, 0.6))
	var up := v * sin(a)
	drops.emit(it[0], it[1] * v * cos(a) * 1.3 + Vector3.UP * up, size, clampf(2.4 * up / G, 0.5, 6.0), it[0].y - 0.3)


func _puff(d: Dictionary, dt: float) -> void:
	var it := _rim(d, dt)
	var k := strength(d.u)
	var b: float = d.b * d.wide
	mist.puff(it[0] + Vector3.UP * 0.25 * b, it[1] * minf(d.u * 0.35, 24.0) * randf_range(0.6, 1.2) + ocean.wind_velocity() * 0.5,
		clampf(b * 0.6, 0.5, 12.0), clampf(b * 1.5 + 0.03 * minf(d.u, 300.0), 1.5, 34.0), randf_range(1.4, 2.8), Color(1.25, 1.3, 1.35, 0.07 + 0.3 * k), 1.3, 0.4 + 1.6 * k)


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
	# 進みながら谷を引いているときは、谷がふさがった後ろの端から、谷の幅の泡を残す
	var main := {}
	for d: Dictionary in dents.values():
		if d.live and _wall(d) and (main.is_empty() or d.h * d.b > main.h * main.b):
			main = d
	if not main.is_empty():
		c = Vector2(main.x, main.z) + (main.ax as Vector2) * main.a
	# 速く通り過ぎた所は、吹かれた時間が短いぶん薄く、細い
	var brief := smoothstep(8.0, 40.0, go)
	var amount := top * lerpf(0.75, 0.5, brief)
	var r := 0.0
	for d: Dictionary in dents.values():
		if d.live and not main.is_empty():
			r = main.b * main.wide
		elif d.live:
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
		l.sort_custom(func(p, q): return absf(p.h) * (p.b + p.a) + p.u * 0.02 > absf(q.h) * (q.b + q.a) + q.u * 0.02)
		l.resize(Ocean.DENTS)
	var a: Array[Vector4] = []
	var m: Array[Vector4] = []
	var lo := Vector2(1e9, 1e9)
	var hi := -lo
	var near := Vector3.ZERO
	var main := {}
	var big := 0.0
	for d: Dictionary in l:
		var b: float = d.b * d.wide
		var h: float = d.h / (d.wide * d.wide)
		a.append(Vector4(d.x, d.z, b, h))
		# 輪の波と放射状の泡は、その場に留まって吹くときだけ。進むと後ろの筋 (跡) になる
		var still := exp(-pow(d.get("go", 0.0) / 14.0, 2.0))
		# (谷の壁は、進みながらでも白い)
		var valley := clampf(d.a / b, 0.0, 1.0) * (0.5 + 0.5 * smoothstep(0.1, 0.8, absf(h)))
		a.append(Vector4(strength(d.u) * maxf(still, valley), still * minf(0.1 * absf(h) + 0.004 * minf(d.u, 50.0), 0.26 / ripple_k(d)), ripple_k(d), d.ph))
		a.append(Vector4(d.ax.x, d.ax.y, d.a, d.tail))
		var r: float = b * 7.0 + 3.0 + d.a
		lo = lo.min(Vector2(d.x - r, d.z - r))
		hi = hi.max(Vector2(d.x + r, d.z + r))
		if absf(h) * b > big:
			big = absf(h) * b
			main = d
		if absf(h) > 0.08:
			_near_r = maxf(_near_r, b * 4.0 + d.a)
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
		ext = 12.0
		while ext < minf(_near_r, 150.0):
			ext *= 2.0
		# 長い谷は、始まりの側を細かく
		var c: Vector2 = Vector2(main.x, main.z) - (main.ax as Vector2) * maxf(main.a - 0.65 * ext, 0.0)
		near = Vector3(c.x, 0.0, c.y)
	ocean.set_dents(a, m, Vector4(lo.x, lo.y, hi.x, hi.y), Vector3(near.x, ext, near.z))
