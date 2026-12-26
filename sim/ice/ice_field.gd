class_name IceField
extends Node3D
## 流氷と氷山のまとめ役。自船 (飛行機に乗っていれば飛行機) のいる所と日付から SeaIce に問い合わせて、氷を出し、船に力を加える。

signal message(text: String)

## 船のまわりに氷があるときだけ、その IceField (Ship が毎ステップ見る)
static var active: IceField

var ocean: Ocean
var terrain: Object
var sky: SkyTime
var weather: Weather
var traffic: Traffic
var get_ship: Callable
var get_viewer: Callable
var floes := IceFloes.new()
var bergs := Icebergs.new()
## 今の所の (覆う割合, 厚さ, 氷山の数)
var now := Vector3.ZERO

var _t := 0.0
var _stuck := 0.0
var _said := {}
var _sound: AudioStreamPlayer
var _crack: AudioStreamPlayer
var _loud := 0.0


func _ready() -> void:
	floes.name = "Floes"
	floes.ocean = ocean
	floes.terrain = terrain
	add_child(floes)
	bergs.name = "Icebergs"
	bergs.terrain = terrain
	bergs.struck.connect(func(kn: float, small: bool):
		_loud = 1.0
		message.emit(("氷のかたまりに当たりました (%.1f ノット)" if small else "氷山に衝突しました (%.1f ノット)") % kn))
	add_child(bergs)
	load_mode()


func _exit_tree() -> void:
	if active == self:
		active = null


static func load_mode() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(GraphicsQuality.SETTINGS_PATH) == OK:
		SeaIce.mode = clampi(int(cfg.get_value("sky", "ice", 0)), 0, SeaIce.MODES.size() - 1)


func next_mode() -> void:
	SeaIce.mode = (SeaIce.mode + 1) % SeaIce.MODES.size()
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("sky", "ice", SeaIce.mode)
	cfg.save(GraphicsQuality.SETTINGS_PATH)
	bergs.clear()
	_t = 0.0


func _query(lat: float, lon: float) -> Vector3:
	match SeaIce.mode:
		1:
			return Vector3.ZERO
		2:
			return Vector3(0.35, 0.8, 8.0)
		3:
			return Vector3(0.9, 1.0, 4.0)
	return SeaIce.at(lat, lon, sky.day_of_year)


func _process(delta: float) -> void:
	var ship: Ship = get_ship.call()
	var viewer: Node3D = get_viewer.call()
	if ship == null or viewer == null:
		return
	delta = minf(delta, 0.1)
	var p := viewer.global_position
	_t -= delta
	if _t <= 0.0:
		_t = 1.5
		var ll := Geo.to_latlon(p)
		now = _query(ll.x, ll.y)
		if now.x < 0.02:
			now.x = 0.0
		floes.set_ice(now.x, now.y)
		_tell()
		if traffic and not bergs.bergs.is_empty():
			bergs.block(traffic.ships)
	# 船が見ている人から遠い (飛行機に乗っている) ときは、船のまわりの立体の氷は要らない
	var near := ship.global_position.distance_squared_to(p) < 9.0e6 and not ship.freeze
	if now.x > 0.0:
		var w := ocean.wind_velocity()
		floes.drift = Vector2(w.x, w.z) * 0.015
		floes.update(ship if near else null, delta)
	if now.z > 0.0 or not bergs.bergs.is_empty():
		bergs.update(p, sky.day_of_year + 1000.0 * SeaIce.mode, func(a, o): return _query(a, o).z, delta)
	active = self if near and (now.x > 0.0 or not bergs.bergs.is_empty()) else (null if active == self else active)
	_play(ship, delta, near)


## Ship の物理の刻みから
func apply(ship: Ship, dt: float) -> void:
	if ship != get_ship.call():
		return
	if ship.terrain == null:
		ship.grounding.worst = -1
	floes.apply(ship, dt)
	if not bergs.bergs.is_empty() and not ship.flooding.sunk:
		bergs.apply(ship, floes.line_of(ship), dt)
	_loud = maxf(_loud, floes.bump)
	# 閉じ込められたとき
	if floes.resistance > 0.0 and absf(ship.throttle) > 0.3 and ship.speed_knots() < 0.3:
		_stuck += dt
		if _stuck > 15.0:
			_stuck = -90.0
			message.emit("氷に閉じ込められています。後進で下がってから、勢いをつけて進み直してください")
	elif _stuck > 0.0:
		_stuck = 0.0


func _tell() -> void:
	var words := {}
	if now.x > 0.1:
		var r := SeaIce.rio(now.x, now.y)
		words["ice"] = "流氷域です。海面の %d%%、厚さ %.1f m" % [roundi(now.x * 100.0), now.y] + ("" if r >= 0.0 else "。この船の氷への強さでは危険です")
	if now.z > 0.2:
		words["berg"] = "氷山のある海域です。小さなかけらはレーダーに映りません"
	for k in words:
		if not _said.has(k):
			message.emit(words[k])
	_said = words


## 自動操船・ほかの船から見た氷山
func vessels(at: Vector2) -> Array[NavRules.Vessel]:
	return bergs.vessels(at)


# ------------------------------------------------------------------ 音

func _play(ship: Ship, dt: float, near: bool) -> void:
	var on := near and (weather == null or weather.sound_on)
	var want := 0.0
	if on and floes.resistance > 0.0:
		want = clampf(absf(ship.speed_knots()) / 8.0, 0.0, 1.0) * clampf(floes.ahead * 1.4, 0.0, 1.0)
	if _sound == null:
		if want <= 0.0 and _loud <= 0.0:
			return
		_sound = _player(_make_sound(2.5, true))
		_crack = _player(_make_sound(1.2, false))
	var v := lerpf(db_to_linear(_sound.volume_db), want * 0.5, 1.0 - exp(-dt * 2.0))
	_sound.volume_db = linear_to_db(maxf(v, 0.0001))
	if v > 0.004 and not _sound.playing:
		_sound.play()
	elif v <= 0.002 and _sound.playing:
		_sound.stop()
	if on and _loud > 0.25 and not _crack.playing:
		_crack.volume_db = linear_to_db(_loud * 0.7)
		_crack.pitch_scale = randf_range(0.7, 1.2)
		_crack.play()
	_loud = 0.0


func _player(s: AudioStream) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.volume_db = -80.0
	add_child(p)
	return p


## 氷の音: 低くとどろく雑音に、割れる音を散らす。loop = こすりながら進む音、でなければ 1 回のぶつかり
static func _make_sound(sec: float, loop: bool) -> AudioStreamWAV:
	const RATE := 22050
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var n := int(sec * RATE)
	var a := PackedFloat32Array()
	a.resize(n)
	var lo := 0.0
	var mid := 0.0
	var pop := 0.0
	var tone := 0.0
	var ph := 0.0
	for i in n:
		var t := float(i) / n
		var w := rng.randf_range(-1.0, 1.0)
		lo += (w - lo) * 0.02
		mid += (w - mid) * 0.25
		if rng.randf() < (14.0 if loop else 30.0 * (1.0 - t)) / RATE:
			pop = rng.randf_range(0.3, 1.0)
			tone = rng.randf_range(90.0, 420.0)
		pop *= 0.9985
		ph += TAU * tone / RATE
		var x := lo * 3.0 + pop * (mid * 0.8 + 0.25 * sin(ph))
		a[i] = x if loop else (x + mid * exp(-t * 9.0)) * exp(-t * 3.0)
	if loop:
		# 継ぎ目をなめらかに
		var m := RATE / 5
		for i in m:
			a[i] = lerpf(a[n - m + i], a[i], float(i) / m)
		n -= m
	var out := PackedByteArray()
	out.resize(n * 2)
	for i in n:
		out.encode_s16(i * 2, int(clampf(a[i], -1.0, 1.0) * 30000.0))
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = RATE
	s.data = out
	if loop:
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_end = n
	return s
