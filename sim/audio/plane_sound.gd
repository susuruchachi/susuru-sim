class_name PlaneSound
extends Node3D
## 飛行機の音のうち、機関 (EngineVoice) のほか: 風切り音、ロケットとアフターバーナーの轟音、ヘリの羽根の音、
## 接地のタイヤ、音速を超えたときの衝撃音。

const NAMES := ["wind", "rumble", "blade"]
static var _snd := {}
static var _task := -1

var _loops := {}
var _hit: AudioStreamPlayer3D
var _tyre: AudioStreamPlayer3D


func _ready() -> void:
	if _snd.is_empty() and _task < 0:
		_task = WorkerThreadPool.add_task(_build)
	for k in NAMES:
		_loops[k] = _player()
	_hit = _player()
	_tyre = _player()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _player() -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.attenuation_filter_cutoff_hz = 7000.0
	p.panning_strength = 0.5
	add_child(p)
	return p


static func _build() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var R := EngineSounds.RATE
	var out := {
		"wind": EngineSounds._loop(EngineSounds._band_noise(R * 3, 900.0, 0.5, rng), 0.7),
		"rumble": EngineSounds._loop(EngineSounds._band_noise(R * 3, 110.0, 0.35, rng), 0.95),
	}
	# 羽根 1 枚ごとの「バタッ」。1 秒に 20 回
	var d := EngineSounds._band_noise(R, 180.0, 0.5, rng)
	for i in R:
		var t := fmod(float(i) / R * 20.0, 1.0)
		d[i] = (d[i] * 0.8 + sin(TAU * 62.0 * t / 20.0)) * exp(-t * 5.0) * minf(t * 30.0, 1.0)
	out["blade"] = EngineSounds._loop(d, 0.9)
	# 衝撃音: 機首と尾の 2 発
	var n := int(R * 1.6)
	d = EngineSounds._band_noise(n, 70.0, 0.4, rng)
	for i in n:
		var t := float(i) / R
		var e := exp(-t * 9.0) + (exp(-(t - 0.13) * 6.0) if t > 0.13 else 0.0)
		d[i] = tanh(2.5 * d[i] * e + (1.4 * exp(-t * 60.0) if t < 0.13 else -1.4 * exp(-(t - 0.13) * 60.0)))
	var w := EngineSounds._loop(d, 0.95)
	w.loop_mode = AudioStreamWAV.LOOP_DISABLED
	out["boom"] = w
	n = int(R * 0.7)
	d = EngineSounds._band_noise(n, 1500.0, 2.5, rng)
	for i in n:
		var t := float(i) / R
		d[i] *= exp(-t * 6.0) * minf(t * 80.0, 1.0)
	w = EngineSounds._loop(d, 0.8)
	w.loop_mode = AudioStreamWAV.LOOP_DISABLED
	out["tyre"] = w
	_snd = out


func update(a: Airplane, inside: bool) -> void:
	if _snd.is_empty():
		return
	# カメラと同じ「間を補った位置」に置く。物理の刻みの位置だと、速いときカメラとの距離が毎コマ変わって音が震える
	global_position = a.get_global_transform_interpolated().origin
	var live := 0.0 if a.wrecked else 1.0
	# 風: 動圧に応じて大きく・高く
	var q := 0.5 * (Rocket.density(a.alt()) if a is Rocket else Airplane.density(a.alt())) * a.airspeed * a.airspeed / 17700.0
	var dirty := 1.0 + 0.5 * a.gear_pos * (1.0 if a.spec.retract else 0.0) + 0.5 * a.flap_pos + 0.8 * a.spoiler_pos
	_level("wind", minf(0.35 * pow(q, 0.62) * dirty, 1.0) * (0.8 if inside else 0.6), clampf(0.55 + 0.75 * sqrt(q), 0.5, 2.6), 30.0)
	# 轟音
	var roar := 0.0
	for e: AircraftSpec.Motor in a.spec.engines + a.spec.lifts:
		var kind := e.kind if e.kind >= 0 else int(a.spec.power_kind)
		var up := e in a.spec.lifts
		var k := (sqrt(a.lift.spool) if up and a.lift else a.spool) * (1.0 if a.group_on[e.group] else 0.0)
		if kind == AircraftSpec.Power.ROCKET:
			roar = maxf(roar, k)
		elif e.ab > 0.0:
			roar = maxf(roar, clampf((k - 0.9) * 10.0, 0.0, 1.0) * 0.8)
		elif up and not a.spec.heli:
			roar = maxf(roar, k * 0.5)
	_level("rumble", roar * live * (0.7 if inside else 1.0), 0.8 + 0.35 * roar, 120.0)
	_level("blade", (0.25 + 0.6 * a.lift.lever) * a.spool * 1.3 * live if a.spec.heli and a.spool > 0.02 else 0.0, clampf(0.3 + a.spool, 0.3, 1.0), 45.0)


func _level(k: String, vol: float, pitch: float, size: float) -> void:
	var p: AudioStreamPlayer3D = _loops[k]
	if vol < 0.005:
		p.stop()
		return
	if p.stream == null:
		p.stream = _snd[k]
	p.unit_size = size
	p.pitch_scale = pitch
	p.volume_db = linear_to_db(minf(vol, 1.0) * EngineVoice.MIX)
	p.max_db = p.volume_db + EngineVoice.NEAR_DB
	if not p.playing:
		p.play(randf() * 0.9)


## 原点が移ったら一緒に移す (EngineVoice.geo_rebase と同じ理由)
func geo_rebase(sh: Geo.Shift) -> void:
	global_position = sh.v3(global_position)


func boom() -> void:
	_once(_hit, "boom", 1.0, 200.0)


func touch(v: float) -> void:
	_once(_tyre, "tyre", clampf(v / 70.0, 0.1, 1.0), 25.0)


func _once(p: AudioStreamPlayer3D, k: String, vol: float, size: float) -> void:
	if _snd.is_empty() or ShipSounds.muted:
		return
	p.stream = _snd[k]
	p.unit_size = size
	p.volume_db = linear_to_db(vol)
	p.max_db = p.volume_db
	p.play()


func stop() -> void:
	for p: AudioStreamPlayer3D in _loops.values():
		p.stop()
