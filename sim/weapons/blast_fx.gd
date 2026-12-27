class_name BlastFx
extends Node3D
## 発砲・着弾の見た目と音: 砲口の炎と煙、水柱、爆発、遅れて届く音 (音速 340 m/s)。

const CAPACITY := 420
const SOUND_SPEED := 340.0

var ocean: Ocean
var camera: Camera3D

var _mm: MultiMeshInstance3D
var _mat: ShaderMaterial
var _next := 0
var _time := 0.0
var _until := -1.0
var _water: Spray
var _flash: OmniLight3D
var _players: Array[AudioStreamPlayer] = []
var _sounds: Array = []   # [鳴らす時刻, 音, 音量 dB, 高さ]
static var _wavs := {}


func _ready() -> void:
	top_level = true
	_mm = MultiMeshInstance3D.new()
	_mm.top_level = true
	_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://sim/weapons/blast_fx.gdshader")
	quad.material = _mat
	var m := MultiMesh.new()
	m.transform_format = MultiMesh.TRANSFORM_3D
	m.mesh = quad
	m.custom_aabb = AABB(Vector3(-1e5, -200, -1e5), Vector3(2e5, 3000, 2e5))
	m.instance_count = CAPACITY
	for i in CAPACITY:
		m.set_instance_transform(i, Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3(-1e9, 0, 0)), Vector3.ZERO))
	_mm.multimesh = m
	_mm.visible = false
	add_child(_mm)
	_water = Spray.new()
	_water.set_capacity(CAPACITY)
	_water.visible = false
	add_child(_water)
	if ocean:
		_mat.set_shader_parameter("noise_tex", ocean.foam_texture())
		_water.set_foam(ocean.foam_texture())
	_flash = OmniLight3D.new()
	_flash.light_color = Color(1.0, 0.7, 0.35)
	_flash.light_energy = 0.0
	_flash.visible = false
	add_child(_flash)
	for i in 10:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


func puff(p: Vector3, v: Vector3, s0: float, s1: float, life: float, kind: int, rise := 0.0) -> void:
	_mm.multimesh.set_instance_transform(_next, Transform3D(Basis(v, Vector3(s0, s1, life), Vector3(_time, kind, rise)), p))
	_next = (_next + 1) % CAPACITY
	_until = maxf(_until, _time + life)
	_mm.visible = true


func _rnd() -> Vector3:
	return Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))


func _light(p: Vector3, size: float) -> void:
	_flash.global_position = p
	_flash.omni_range = size * 25.0
	_flash.light_energy = 12.0
	_flash.visible = true


## 砲口の炎と煙。炎の長さは口径の約 40 倍 (大和で 20 m ほど)
func muzzle(p: Vector3, dir: Vector3, cal: float, vel: Vector3) -> void:
	var c := cal * 0.001
	var n := 3 if c < 0.06 else 9
	for i in n:
		var f := float(i) / n
		puff(p + dir * c * 34.0 * f, vel * 2.2 + dir * c * 90.0 + _rnd() * c * 25.0, c * 9.0, c * (22.0 - 9.0 * f), 0.18 + 0.35 * c, 1)
	for i in n:
		var f := float(i) / n
		puff(p + dir * c * 30.0 * f, dir * c * (220.0 * (1.0 - f) + 40.0) + _rnd() * c * 45.0, c * 12.0, c * 75.0, 3.0 + 14.0 * c * randf_range(0.7, 1.3), 0, 0.6)
	_light(p + dir * c * 15.0, c * 60.0)
	sound("gun", p, cal)


## 水柱: 高さは口径の約 130 倍 (46 cm で 60 m)
func splash(p: Vector3, cal: float, scale := 1.0) -> void:
	var h := 0.13 * cal * scale
	var v := sqrt(2.0 * 9.81 * h) * 1.15
	var n := 6 if cal < 60.0 else 34
	for i in n:
		var f := randf()
		var a := randf() * TAU
		var out := Vector3(cos(a), 0, sin(a))
		_water.emit(p + out * h * 0.05 * randf(), Vector3(0, v * lerpf(0.35, 1.0, f), 0) + out * v * 0.13 * (1.2 - f), h * randf_range(0.10, 0.2),
			2.4 * v / 9.81 * randf_range(0.8, 1.2), p.y - 1.0)
	for i in n / 3:   # 根もとの白い輪
		var a := TAU * i / (n / 3.0)
		var out := Vector3(cos(a), 0, sin(a))
		_water.emit(p + out * h * 0.08, out * v * 0.35 + Vector3(0, v * 0.22, 0), h * 0.16, 1.6 * v / 9.81, p.y - 1.0)
	sound("splash", p, cal)


## 船や陸に当たった爆発。he = 炸薬 [kg]
## air: 空気のない天体では、煙が立ちのぼらず、音も伝わらない
func explosion(p: Vector3, he: float, air := true) -> void:
	var r := clampf(2.2 * pow(maxf(he, 0.05), 1.0 / 3.0), 0.8, 30.0)
	for i in 12:
		puff(p + _rnd() * r * 0.3, _rnd() * r * 5.0 + Vector3(0, r * 2.0, 0), r * 0.7, r * 2.0, randf_range(0.25, 0.6), 1)
	for i in 14 if air else 0:
		puff(p + _rnd() * r * 0.5, _rnd() * r * 4.0 + Vector3(0, r * 3.0, 0), r, r * 5.0, randf_range(3.0, 7.0), 2, 1.2)
	_light(p + Vector3(0, r, 0), r * 5.0)
	if air:
		sound("blast", p, 100.0 * pow(maxf(he, 0.1), 1.0 / 3.0))


func sound(kind: String, p: Vector3, cal: float) -> void:
	if ShipSounds.muted or DisplayServer.get_name() == "headless":
		return
	var d := camera.global_position.distance_to(p) if camera else 100.0
	var db := {"gun": 4.0, "blast": 2.0, "splash": -10.0}[kind] as float
	db += clampf(9.0 * log(maxf(cal, 20.0) / 200.0) / log(10.0) * 1.2, -12.0, 4.0) - 17.0 * maxf(log(maxf(d, 1.0) / 250.0) / log(10.0), 0.0)
	if db < -45.0 or _sounds.size() > 60:
		return
	var w := "splash" if kind == "splash" else ("far" if d > 2500.0 else "near")
	_sounds.append([_time + d / SOUND_SPEED, w, db, clampf(pow(200.0 / maxf(cal, 20.0), 0.35), 0.6, 2.2) * randf_range(0.94, 1.06)])


## 音: 雑音を低い音だけにして、すぐ減らしたもの。遠い発砲ほど鋭い音が消えて低く長く響く
static func _wav(kind: String) -> AudioStreamWAV:
	if _wavs.has(kind):
		return _wavs[kind]
	var sec: float = {"near": 2.4, "far": 3.2, "splash": 1.8}[kind]
	var d := PackedFloat32Array()
	d.resize(int(sec * ShipSounds.RATE))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var a := 0.0
	var b := 0.0
	for i in d.size():
		var t := float(i) / ShipSounds.RATE
		var x := rng.randf_range(-1.0, 1.0)
		match kind:
			"near":
				var fc := 0.35 * exp(-t * 9.0) + 0.018
				a += (x - a) * fc
				b += (a - b) * minf(fc * 2.0, 1.0)
				d[i] = b * (exp(-t * 14.0) * 1.6 + exp(-t * 2.2) * 2.4) + 0.7 * sin(TAU * 42.0 * t) * exp(-t * 5.0)
			"far":
				a += (x - a) * 0.014
				b += (a - b) * 0.03
				d[i] = b * minf(t * 20.0, 1.0) * exp(-t * 1.6)
			_:
				a += (x - a) * 0.12
				d[i] = a * minf(t * 6.0, 1.0) * exp(-t * 2.6)
	ShipSounds._normalize(d, 0.95)
	_wavs[kind] = ShipSounds._wav(d, false)
	return _wavs[kind]


func _process(delta: float) -> void:
	var dt := minf(delta, 0.1)
	_time += dt
	if _mm.visible:
		_mat.set_shader_parameter("u_time", _time)
		if ocean:
			_mat.set_shader_parameter("u_wind", ocean.wind_velocity())
		if _time > _until + 0.2:
			_mm.visible = false
	if _flash.visible:
		_flash.light_energy *= exp(-dt * 14.0)
		_flash.visible = _flash.light_energy > 0.05
	var i := 0
	while i < _sounds.size():
		if _sounds[i][0] > _time:
			i += 1
			continue
		for p in _players:
			if not p.playing:
				p.stream = _wav(_sounds[i][1])
				p.volume_db = _sounds[i][2]
				p.pitch_scale = _sounds[i][3]
				p.play()
				break
		_sounds.remove_at(i)


func geo_rebase(sh: Geo.Shift) -> void:
	if _mm.visible:
		sh.particles(_mm.multimesh, 12)
	_flash.position = sh.v3(_flash.position)
