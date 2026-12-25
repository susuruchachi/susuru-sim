class_name HornEcho
extends Node
## 汽笛のこだま。船のまわり 32 の向きの陸・建物を調べ、よく返ってきそうな所 (近くて高い所) を最大 4 つ選んで、
## 汽笛 → 崖 → 聞く所 の道のり ÷ 音速だけ遅らせて、同じ汽笛をもう一度小さく鳴らす。
## 汽笛の音は短い波形の繰り返しなので、音そのものではなく「大きさと高さの変化」を覚えておいて遅らせて使う。

const TAPS := 4
const DIRS := 32
const MAX_R := 6000.0
const SOUND := 340.0
## 1 コマに調べる向きの数
const PER_FRAME := 4
## 建物の高さを塗る格子: 1 マス [m] と一辺の数
const CELL := 200.0
const GRID := 64

class Tap:
	var on := false
	var point := Vector3.ZERO     # 返す所
	var refl := 0.0
	var bus := 0
	var lp: AudioEffectLowPassFilter
	var pan: AudioEffectPanner
	var players: Array[AudioStreamPlayer] = []
	var vol := 0.0

var weather: Weather
## 高さを調べる関数 (Vector3 → m, 分からなければ NAN)
var height: Callable
## 建物の網を子に持つノード: [ノード, 高さの上限 [m]] (網 1 枚にたくさんの建物が入っていて、一番高い建物の高さしか分からないため)
var structures: Array = []
var taps: Array[Tap] = []

var _loop: AudioStream
var _freqs := PackedFloat32Array()
var _clock := 0.0
var _ts := PackedFloat64Array()
var _vs := PackedFloat32Array()
var _ps := PackedFloat32Array()
var _quiet := true
var _scan_i := -1
var _scan_at := -100.0
var _from := Vector3.ZERO
var _hits: Array = []
var _tops := PackedFloat32Array()


## 汽笛の種類・高さが変わった
func set_voice(loop: AudioStream, freqs: PackedFloat32Array) -> void:
	_loop = loop
	_freqs = freqs
	_ts.clear()
	_vs.clear()
	_ps.clear()
	_quiet = true
	for t in taps:
		for p in t.players:
			p.queue_free()
		t.players.clear()


## 毎コマ、今の汽笛の大きさと高さを受け取る
func feed(vol: float, pitch: float, delta: float, ship: Vector3) -> void:
	_clock += delta
	if vol > 0.003:
		if _quiet:
			_quiet = false
			_push(_clock - delta, 0.0, pitch)
			if _clock - _scan_at > 3.0 and _scan_i < 0:
				_start_scan(ship)
		_push(_clock, vol, pitch)
	elif not _quiet:
		_quiet = true
		_push(_clock, 0.0, pitch)
	if _scan_i >= 0:
		_scan()
	if _ts.is_empty():
		return
	# いちばん遠いこだまも鳴り終わったら忘れる
	if _quiet and _clock - _ts[_ts.size() - 1] > 3.0 * MAX_R / SOUND:
		_ts.clear()
		_vs.clear()
		_ps.clear()
	_play(ship)


func _push(t: float, v: float, p: float) -> void:
	_ts.append(t)
	_vs.append(v)
	_ps.append(p)


## 時刻 t の汽笛の [大きさ, 高さ]
func at(t: float) -> Vector2:
	var n := _ts.size()
	var i := _ts.bsearch(t)
	if i <= 0 or i >= n:
		return Vector2(0.0, 1.0)
	var f := inverse_lerp(_ts[i - 1], _ts[i], t)
	return Vector2(lerpf(_vs[i - 1], _vs[i], f), lerpf(_ps[i - 1], _ps[i], f))


## 道のり l [m]、返しやすさ refl のこだまの大きさ
static func gain(l: float, refl: float) -> float:
	return minf(0.5, 7.0 * refl * 60.0 / maxf(l, 60.0) * exp(-l / 9000.0))


## 高さ h [m] の崖・建物の返しやすさ
static func reflectivity(h: float) -> float:
	return 0.5 * clampf((h + 8.0) / 50.0, 0.0, 1.0)


func _play(ship: Vector3) -> void:
	var cam := get_viewport().get_camera_3d()
	for t in taps:
		if not t.on:
			continue
		var ear := cam.global_position if cam else ship
		var l := ship.distance_to(t.point) + ear.distance_to(t.point)
		var s := at(_clock - l / SOUND)
		t.vol = s.x * gain(l, t.refl) if weather.echo_on and weather.sound_on else 0.0
		if t.vol > 0.0005 and t.players.is_empty():
			for f in _freqs:
				var p := AudioStreamPlayer.new()
				p.stream = _loop
				p.bus = AudioServer.get_bus_name(t.bus)
				add_child(p)
				t.players.append(p)
		if t.vol > 0.0005 and cam:
			var d := (t.point - ear).normalized()
			t.pan.pan = clampf(d.dot(cam.global_basis.x), -1.0, 1.0) * 0.8
			# 長く進むほど高い音が抜けてこもる
			t.lp.cutoff_hz = 600.0 + 3400.0 * exp(-l / 5000.0)
		for i in t.players.size():
			var p := t.players[i]
			if t.vol <= 0.0005:
				if p.playing:
					p.stop()
				continue
			p.volume_db = linear_to_db(t.vol / sqrt(float(_freqs.size())))
			p.pitch_scale = maxf(_freqs[i] * s.y, 0.05)
			if not p.playing:
				p.play()


# ---- 返ってくる所を探す ----

func _start_scan(ship: Vector3) -> void:
	_scan_at = _clock
	if not weather.echo_on or not height.is_valid():
		return
	_from = ship
	_hits = []
	_scan_i = 0
	_paint_structures()


func _paint_structures() -> void:
	_tops.resize(GRID * GRID)
	_tops.fill(0.0)
	var o := Vector2(_from.x, _from.z) - Vector2.ONE * GRID * CELL * 0.5
	for s in structures:
		if not is_instance_valid(s[0]):
			continue
		for c in s[0].get_children():
			if not (c is MeshInstance3D) or c.mesh == null or not c.visible:
				continue
			var bb: AABB = c.mesh.get_aabb()
			var a := (Vector2(c.position.x + bb.position.x, c.position.z + bb.position.z) - o) / CELL
			var b := a + Vector2(bb.size.x, bb.size.z) / CELL
			var top := minf(c.position.y + bb.end.y, s[1])
			for y in range(maxi(floori(a.y), 0), mini(ceili(b.y), GRID)):
				for x in range(maxi(floori(a.x), 0), mini(ceili(b.x), GRID)):
					_tops[y * GRID + x] = maxf(_tops[y * GRID + x], top)


func _scan() -> void:
	for k in PER_FRAME:
		var a := TAU * _scan_i / DIRS
		var d := Vector3(sin(a), 0.0, -cos(a))
		var best := 0.0
		var hit := {}
		var r := 60.0
		while r < MAX_R:
			var p := _from + d * r
			var h: float = height.call(p)
			if not is_nan(h) and h > 1.5:
				# 建物は陸の上だけ
				var gx := int((p.x - _from.x) / CELL + GRID * 0.5)
				var gy := int((p.z - _from.z) / CELL + GRID * 0.5)
				if gx >= 0 and gy >= 0 and gx < GRID and gy < GRID:
					h = maxf(h, _tops[gy * GRID + gx])
				var g := gain(2.0 * r, reflectivity(h))
				if g > best:
					best = g
					hit = {"a": a, "p": Vector3(p.x, 0.0, p.z), "refl": reflectivity(h), "g": g}
			r += maxf(30.0, r * 0.06)
		if best > 0.002:
			_hits.append(hit)
		_scan_i += 1
		if _scan_i >= DIRS:
			_scan_i = -1
			_apply(choose(_hits))
			return


## 強いものから、向きが近すぎないように選ぶ
static func choose(hits: Array) -> Array:
	hits.sort_custom(func(x, y): return x["g"] > y["g"])
	var out := []
	for h in hits:
		if out.size() >= TAPS:
			break
		if out.all(func(p): return absf(angle_difference(p["a"], h["a"])) >= 0.7):
			out.append(h)
	return out


func _apply(picks: Array) -> void:
	if taps.is_empty():
		if picks.is_empty():
			return
		_build_taps()
	for i in TAPS:
		var t := taps[i]
		# 前の汽笛のこだまがまだ鳴っている所は、そのまま (遅れを急に変えると音が飛ぶ)
		if t.on and t.vol > 0.003:
			continue
		t.on = i < picks.size()
		if t.on:
			t.point = picks[i]["p"]
			t.refl = picks[i]["refl"]


func _build_taps() -> void:
	var send := weather._horn_bus()
	for i in TAPS:
		var t := Tap.new()
		var name := "HornEcho%d" % i
		t.bus = AudioServer.get_bus_index(name)
		if t.bus < 0:
			AudioServer.add_bus()
			t.bus = AudioServer.bus_count - 1
			AudioServer.set_bus_name(t.bus, name)
			AudioServer.set_bus_send(t.bus, send)
			AudioServer.add_bus_effect(t.bus, AudioEffectLowPassFilter.new())
			# 崖や建物の凸凹で、ばらけて返る
			var rv := AudioEffectReverb.new()
			rv.room_size = 0.7
			rv.damping = 0.7
			rv.wet = 0.3
			rv.dry = 0.8
			AudioServer.add_bus_effect(t.bus, rv)
			AudioServer.add_bus_effect(t.bus, AudioEffectPanner.new())
		t.lp = AudioServer.get_bus_effect(t.bus, 0)
		t.pan = AudioServer.get_bus_effect(t.bus, 2)
		taps.append(t)


func geo_rebase(sh: Geo.Shift) -> void:
	for t in taps:
		t.point = sh.v3(t.point)
	_from = sh.v3(_from)
	for h in _hits:
		h["p"] = sh.v3(h["p"])
