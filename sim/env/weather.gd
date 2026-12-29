class_name Weather
extends Node3D
## 天気 (雲・雨・霧) と、その時間変化、雨・風・汽笛の音。
## 重くしないため: 雨粒は頂点シェーダーだけで動かし、音は起動時に一度だけ作った短い波形を繰り返し鳴らす
## (毎フレームの GDScript の仕事は数値をなめらかに近づけるだけ)。

signal message(text: String)
## 汽笛を手で押した / 離した (HornSignals が長さを見て、挨拶などの返事を決める)
signal horn_pressed(on: bool)

## 天気の種類を手で選んだ
signal preset_chosen
## 雨雲の分布を差し替えた
signal field_changed

var ocean: Ocean
var sky: SkyTime
## 今の船 (船を読み込み直すと変わるので関数で)
var get_ship: Callable
## 雨・視程を決める場所 (飛行機に乗っていれば飛行機。無ければ自船)
var get_viewer: Callable
var quality := 1

## 雨雲の分布。自分の所の雨は、ここから取る
var field := RainField.new()

## 過去の天気の再現中 (HistoryWeather が決める): [雲の量, 雲を通る光の割合, 視程, 突風の強さ]。空なら PRESETS
var past: Array = []
## 再現中の風向と、波を作った風向 (Ocean.wind_dir_deg) の差 [°]
var past_veer := 0.0

## 名前, 雲の量 (0〜1), 雲を通る光の割合, 雨の降っていない所の視程 [m], 突風の強さ (倍)。
## 雨の降り方は RainField.KINDS (同じ順)
const PRESETS := [
	["晴れ", 0.0, 1.0, 35000.0, 1.0],
	["薄曇り", 0.45, 0.7, 22000.0, 1.0],
	["曇り", 0.9, 0.38, 14000.0, 1.2],
	["雨", 1.0, 0.3, 10000.0, 1.5],
	["霧", 0.75, 0.45, 300.0, 0.6],
	["大雨", 1.0, 0.2, 5000.0, 2.0],
	["にわか雨", 0.4, 0.8, 25000.0, 1.3],
	["雷雨", 1.0, 0.18, 12000.0, 1.9],
]
## 自動で変わるときの次の天気の候補 (急に晴れ→大雨にはならない)
const NEXT := [[1, 4, 6], [0, 2, 6], [1, 3, 4], [2, 5, 7], [0, 1, 2], [3, 7], [0, 1, 2, 7], [3, 5, 6]]

## 雷
var lightning: Lightning
## 汽笛のこだま (「汽笛信号」の画面で切れる)
var echo := HornEcho.new()
var echo_on := true

var preset := 0
var auto_change := false
var sound_on := true

# 今の値 (目標の値へゆっくり近づく)
var cloud := 0.0
var trans := 1.0
var rain := 0.0
var visibility := 35000.0
var gust := 1.0
## 船の所の雨の強さ [mm/h]
var rate := 0.0
## 目の所で見えて聞こえる雨 (0〜1)。雲の上に出ると 0 (積乱雲の中では、頂を抜けるまで降る)
var rain_here := 0.0
var _rate_want := 0.0
var _local_t := 0.0
var _dry_vis := 35000.0

var _next_change := 0.0
var _sky_timer := 0.0
var _veer_target := 0.0
var _veer := 0.0
var _rain_mesh: MeshInstance3D
var _rain_mat: ShaderMaterial
var _time := 0.0

var _rain_snd: AudioStreamPlayer
var _wind_snd: AudioStreamPlayer
var _horns: Array[AudioStreamPlayer3D] = []
var _horn_strike: AudioStreamPlayer3D
## 汽笛の場所 (船に付いて動く) と、聞いている所までの距離による小ささ
var _horn_at := Node3D.new()
var _horn_gain := 1.0
## 蒸気の「シュー」と、その強さ (吹き始めと止めた直後に強く、鳴っている間はかすか)
var _horn_hiss: AudioStreamPlayer
var _hiss_vol := 0.0
var _hiss_want := 0.0
var _horn_key := ""
var _horn_pitch := 1.0
var _horn_strike_t := 0.0
var _horn_on := false
var _horn_vol := 0.0
var _horn_auto := 0.0     # 霧中信号の次まで [s]
var _horn_seq: Array = []   # 自動の吹鳴: [鳴らす長さ, 間, 鳴らす長さ...]
var _horn_seq_t := 0.0
## 霧中信号を自動で鳴らす (「汽笛信号」の画面で切れる)
var fog_signal := true
## 目が水中にある (Underwater が決める)。雨粒を描かない
var submerged := false


func _ready() -> void:
	add_child(_horn_at)
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	preset = clampi(int(cfg.get_value("weather", "preset", 0)), 0, PRESETS.size() - 1)
	auto_change = bool(cfg.get_value("weather", "auto", false))
	sound_on = bool(cfg.get_value("weather", "sound", true))
	ShipSounds.muted = not sound_on
	var p: Array = PRESETS[preset]
	cloud = p[1]; trans = p[2]; visibility = p[3]; gust = p[4]
	_dry_vis = visibility
	field.set_kind(preset)
	_build_rain()
	_build_sounds()
	echo.weather = self
	add_child(echo)
	lightning = Lightning.new()
	lightning.weather = self
	add_child(lightning)
	_next_change = randf_range(240.0, 480.0)
	_apply_sky()


func set_preset(i: int, save := true) -> void:
	preset = posmod(i, PRESETS.size())
	preset_chosen.emit()
	field.set_kind(preset, true)
	if save:
		_save()


func set_field(f: RainField) -> void:
	field = f
	_local_t = 0.0
	field_changed.emit()


func set_auto(on: bool) -> void:
	auto_change = on
	_next_change = randf_range(240.0, 480.0)
	_save()


func set_sound(on: bool) -> void:
	sound_on = on
	ShipSounds.muted = not on
	_save()


func preset_name() -> String:
	return PRESETS[preset][0]


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("weather", "preset", preset)
	cfg.set_value("weather", "auto", auto_change)
	cfg.set_value("weather", "sound", sound_on)
	cfg.save(GraphicsQuality.SETTINGS_PATH)


func _process(delta: float) -> void:
	_time += delta
	var real := delta
	delta *= minf(TimeWarp.now, 60.0)
	# 天気の移り変わり: 目標へ時定数 60 秒で近づく (視程は対数で)
	var p: Array = PRESETS[preset]
	var k := 1.0 - exp(-delta / 60.0)
	if not past.is_empty():
		p = [""] + past
		k = 1.0 - exp(-delta / 4.0)
	_dry_vis = exp(lerpf(log(_dry_vis), log(p[3]), k))
	gust = lerpf(gust, p[4], k)
	_update_local_rain(delta)
	# 雨雲の下では雲が厚く暗い
	cloud = lerpf(cloud, maxf(p[1], minf(rain * 3.0, 1.0)), k)
	trans = lerpf(trans, lerpf(p[2], 0.14, rain) if rain > 0.0 else p[2], k)
	if not past.is_empty():
		_veer = past_veer
	elif auto_change:
		_next_change -= delta
		if _next_change <= 0.0:
			_next_change = randf_range(240.0, 480.0)
			var cand: Array = NEXT[preset]
			preset = cand[randi() % cand.size()]
			field.set_kind(preset)
			message.emit("天気が「%s」に変わっていきます" % preset_name())
		# 風向は ±25° ほどの範囲をゆっくりふらつく (数分で向きが変わる)。波 (風浪) の向きはすぐには変わらない
		if randf() < delta / 90.0:
			_veer_target = randf_range(-25.0, 25.0)
		_veer = lerpf(_veer, _veer_target, 1.0 - exp(-delta / 40.0))
	else:
		_veer = lerpf(_veer, 0.0, 1.0 - exp(-delta / 20.0))
	ocean.wind_veer_deg = _veer
	ocean.gust_scale = gust
	_sky_timer -= real
	if _sky_timer <= 0.0:
		_sky_timer = 0.5
		_apply_sky()
	_update_rain()
	_update_sound(real)


## 船の真上の雨雲から、雨と視程を決める
func _update_local_rain(delta: float) -> void:
	var ship: Node3D = get_viewer.call() if get_viewer.is_valid() else get_ship.call() if get_ship.is_valid() else null
	var p := ship.global_position if ship != null and ship.is_inside_tree() else Vector3.ZERO
	field.update(delta, Vector2(p.x, p.z), ocean.wind_velocity())
	_local_t -= delta
	if _local_t <= 0.0:
		_local_t = 0.5
		_rate_want = field.rate_at(Vector2(p.x, p.z), maxf(p.y, 0.0))
	# 雲より高い所は速く通り過ぎるので、すぐに合わせる
	rate = lerpf(rate, _rate_want, 1.0 - exp(-delta / (6.0 if p.y < SkyTime.CLOUD_BASE else 1.0)))
	rain = rain_look(rate)
	rain_here = rain * (1.0 - sky.above_clouds())
	visibility = rain_visibility(_dry_vis, rate)


## 雨の強さ [mm/h] → 見た目・音の強さ (0〜1)。40 mm/h 以上で最大
static func rain_look(mmh: float) -> float:
	return clampf(pow(mmh / 40.0, 0.45), 0.0, 1.0) if mmh > 0.1 else 0.0


## 雨の中の視程 [m] (Atlas 1953: V ≈ 11.6 R^-0.63 km) を、もとの視程と合わせる
static func rain_visibility(dry: float, mmh: float) -> float:
	return 1.0 / (1.0 / dry + pow(maxf(mmh, 0.0), 0.63) / 11600.0)


func geo_rebase(sh: Geo.Shift) -> void:
	field.geo_rebase(sh)


func _apply_sky() -> void:
	sky.set_weather(cloud, trans, visibility, smoothstep(0.45, 0.8, rain))


# --- 雨 -------------------------------------------------------------------

const RAIN_DROPS := 5000

func _build_rain() -> void:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	verts.resize(RAIN_DROPS * 4)
	uvs.resize(RAIN_DROPS * 4)
	cols.resize(RAIN_DROPS * 4)
	idx.resize(RAIN_DROPS * 6)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var corner := [Vector2(-1, 0), Vector2(1, 0), Vector2(1, 1), Vector2(-1, 1)]
	for i in RAIN_DROPS:
		var v := Vector3(rng.randf(), rng.randf(), rng.randf())
		var c := Color(float(i) / RAIN_DROPS, 0, 0)
		for j in 4:
			verts[i * 4 + j] = v
			uvs[i * 4 + j] = corner[j]
			cols[i * 4 + j] = c
		var b := i * 4
		idx[i * 6] = b; idx[i * 6 + 1] = b + 1; idx[i * 6 + 2] = b + 2
		idx[i * 6 + 3] = b; idx[i * 6 + 4] = b + 2; idx[i * 6 + 5] = b + 3
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	_rain_mat = ShaderMaterial.new()
	_rain_mat.shader = preload("res://sim/env/rain.gdshader")
	_rain_mesh = MeshInstance3D.new()
	_rain_mesh.mesh = m
	_rain_mesh.material_override = _rain_mat
	_rain_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain_mesh.top_level = true
	add_child(_rain_mesh)


func _update_rain() -> void:
	var amount: float = rain_here * [0.35, 0.65, 1.0][clampi(quality, 0, 2)]
	_rain_mesh.visible = amount > 0.01 and not submerged
	if not _rain_mesh.visible:
		return
	_rain_mat.set_shader_parameter("u_amount", amount)
	_rain_mat.set_shader_parameter("u_time", fmod(_time, 1000.0))
	_rain_mat.set_shader_parameter("u_wind", ocean.wind_velocity())
	# 雨粒の明るさ = まわりの空の明るさ (露出に合わせて少し明るめに)
	var h := sky.horizon_color
	_rain_mat.set_shader_parameter("u_color", Color(h.r, h.g, h.b) * 1.3 + Color(0.05, 0.05, 0.06) + Color(0.5, 0.55, 0.65) * lightning.flash)


# --- 音 -------------------------------------------------------------------
# 雨と風は 4 秒のノイズを繰り返す (端をつないで継ぎ目なし)。汽笛は 1 周期ぶんの倍音の波形を
# 繰り返し、高さは pitch_scale で船の長さに合わせる (COLREGS 付属書 III: 長い船ほど低い音)。

const RATE := 22050

func _build_sounds() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var n := RATE * 4
	# 雨: 白色ノイズを軽く低域カットし、ところどころ雨粒の「パチ」を足す
	var rain_s := PackedFloat32Array()
	rain_s.resize(n)
	var lp := 0.0
	for i in n:
		var w := rng.randf_range(-1.0, 1.0)
		lp += 0.35 * (w - lp)
		var s := w - lp * 0.6
		if rng.randf() < 0.002:
			s += rng.randf_range(-2.0, 2.0)
		rain_s[i] = s * 0.35
	# 風: ブラウンノイズ (低い「ゴー」)
	var wind_s := PackedFloat32Array()
	wind_s.resize(n)
	var b := 0.0
	for i in n:
		b = b * 0.995 + rng.randf_range(-1.0, 1.0) * 0.06
		wind_s[i] = b
	_rain_snd = _player(_loop_wav(rain_s), "Master")
	_wind_snd = _player(_loop_wav(wind_s), "Master")


func _horn_bus() -> String:
	# 遠くへ響く感じを出すリバーブ (汽笛だけ)
	var name := "Horn"
	if AudioServer.get_bus_index(name) >= 0:
		return name
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, name)
	AudioServer.set_bus_send(i, "Master")
	var rv := AudioEffectReverb.new()
	rv.room_size = 0.9
	rv.damping = 0.6
	rv.wet = 0.1  # 多いと、残響と音が打ち消し合って音量が大きく変わる
	rv.dry = 0.9
	AudioServer.add_bus_effect(i, rv)
	# 和音や他船の汽笛が重なっても音が割れないように、大きすぎる所だけ抑える
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -2.0
	AudioServer.add_bus_effect(i, lim)
	return name


static func _loop_wav(data: PackedFloat32Array, crossfade := true) -> AudioStreamWAV:
	var n := data.size()
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	var fade := mini(2000, n / 4) if crossfade else 0
	for i in n:
		var s := data[i]
		# 終わりの部分を初めの部分へなじませて、繰り返しの継ぎ目を消す
		if i >= n - fade:
			var a := float(i - (n - fade)) / fade
			s = lerpf(s, data[i - (n - fade)], a)
		bytes.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = fade   # 終わりは初めの fade 個ぶんになじませてあるので、その続きへ戻る
	w.loop_end = n
	return w


func _player(stream: AudioStream, bus: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = bus
	p.volume_db = -80.0
	add_child(p)
	return p


## 汽笛の音: 場所から聞こえる向きだけを付ける (大きさは _place_horn が決める)
func _horn_player(stream: AudioStream, bus: String) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.bus = bus
	p.volume_db = -80.0
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	p.attenuation_filter_cutoff_hz = 20500.0
	p.panning_strength = 0.6
	_horn_at.add_child(p)
	return p


## 汽笛の場所を船に合わせ、カメラまでの距離で大きさを決める (鐘は汽笛ほど響かないので、距離に反比例)
func _place_horn(ship: Ship) -> void:
	_horn_at.global_position = ship.global_transform * (ship.place.get("horn", Vector3(0.0, 0.12 * ship.hull_length, 0.0)) as Vector3)
	var cam := get_viewport().get_camera_3d()
	_horn_gain = ShipSounds.horn_gain(cam.global_position.distance_to(_horn_at.global_position), ship.hull_length) if cam else 1.0


## 汽笛を鳴らす / 止める (押している間だけ鳴る)
func horn(on: bool) -> void:
	if on:
		_horn_seq = []
	if on != _horn_on:
		horn_pressed.emit(on)
	_horn_on = on


## 決まった長さの並び [鳴らす秒, 間, 鳴らす秒...] で鳴らす。空なら止める
func horn_sequence(seq: Array) -> void:
	_horn_seq = seq
	_horn_seq_t = 0.0


## 汽笛が鳴っている (手で押している、または信号の途中)
func horn_busy() -> bool:
	return _horn_on or not _horn_seq.is_empty()


func _update_sound(delta: float) -> void:
	var u := ocean.wind_velocity().length()
	_set_loop(_rain_snd, rain_here * 0.9 if sound_on else 0.0, 1.0)
	_set_loop(_wind_snd, clampf(u / 25.0, 0.0, 1.0) * 0.8 if sound_on else 0.0, 0.7 + u * 0.015)
	# 霧中信号 (COLREGS 第 35 条): 視程が悪いとき、2 分ごとに長音 1 回 (止まっていれば長音 2 回)
	var ship: Ship = get_ship.call() if get_ship.is_valid() else null
	if fog_signal and visibility < 2000.0 and ship != null:
		_horn_auto -= delta
		if _horn_auto <= 0.0 and not horn_busy():
			_horn_auto = 120.0
			var moving := ship.linear_velocity.length() > 0.3
			_horn_seq = [5.0] if moving else [5.0, 2.0, 5.0]
			_horn_seq_t = 0.0
	else:
		_horn_auto = minf(_horn_auto, 8.0)
	var seq_on := false
	if not _horn_seq.is_empty():
		_horn_seq_t += delta
		var t := _horn_seq_t
		for i in _horn_seq.size():
			if t < _horn_seq[i]:
				seq_on = i % 2 == 0
				break
			t -= _horn_seq[i]
		if _horn_seq_t >= _sum(_horn_seq):
			_horn_seq = []
	var want := 1.0 if (_horn_on or seq_on) and sound_on else 0.0
	if ship != null:
		_place_horn(ship)
		_update_horn(ship, want, delta)


var _hk_type := ""
var _hk_shift := 0
var _hk_len := -1.0
var _hk_ver := -1


func _horn_key_dirty(ship: Ship) -> bool:
	if _hk_type == BridgeConfig.horn_type and _hk_shift == BridgeConfig.horn_shift and _hk_len == ship.hull_length \
			and _hk_ver == BridgeConfig.version:
		return false
	_hk_ver = BridgeConfig.version
	_hk_type = BridgeConfig.horn_type
	_hk_shift = BridgeConfig.horn_shift
	_hk_len = ship.hull_length
	return true


## 汽笛の音 (種類・音程は BridgeConfig)。種類ごとに鳴り始めのせり上がり・鳴り終わりの下がり方を付ける
func _update_horn(ship: Ship, want: float, delta: float) -> void:
	var T: Dictionary = ShipSounds.HORN_TYPES[BridgeConfig.horn_type]
	# 種類・音程・船の長さが変わったときだけ音を作り直す (毎フレーム文字列を作らない)
	var key := "%s/%d/%d/%d" % [BridgeConfig.horn_type, BridgeConfig.horn_shift, int(ship.hull_length), BridgeConfig.version] if _horn_key_dirty(ship) else _horn_key
	if key != _horn_key:
		_horn_key = key
		var notes := BridgeConfig.horn_midi(ship.hull_length)
		for p in _horns:
			p.queue_free()
		_horns.clear()
		if _horn_strike:
			_horn_strike.queue_free()
			_horn_strike = null
		if T.get("strike", false):
			_horn_strike = _horn_player(ShipSounds.strike(BridgeConfig.horn_type, notes[0]), _horn_bus())
			_horn_strike.max_polyphony = 4
			_horn_strike.volume_db = 0.0
		else:
			var loop := ShipSounds.horn_loop(BridgeConfig.horn_type)
			for m in notes:
				var p := _horn_player(loop, _horn_bus())
				p.set_meta("f", ShipSounds.midi_hz(m) / ShipSounds.HORN_BASE)
				_horns.append(p)
			var fs := PackedFloat32Array()
			for p in _horns:
				fs.append(p.get_meta("f"))
			echo.set_voice(loop, fs)
	if _horn_strike:
		# 号鐘・ゴング: 押している間くり返し打つ
		_horn_strike_t -= delta
		if want > 0.5 and _horn_strike_t <= 0.0:
			_horn_strike_t = T["period"]
			_horn_strike.volume_db = linear_to_db(_horn_gain * _horn_gain)
			_horn_strike.play()
		elif want < 0.5:
			_horn_strike_t = minf(_horn_strike_t, 0.0)
		return
	if want > 0.5 and _horn_vol < 0.003:
		_horn_pitch = T["rise"]
	_update_hiss(want, delta, T.get("steam", false))
	var tau: float = T["attack"] if want > _horn_vol else T["release"]
	_horn_vol = lerpf(_horn_vol, want, 1.0 - exp(-delta / tau))
	if want > 0.5:
		_horn_pitch = lerpf(_horn_pitch, 1.0, 1.0 - exp(-delta / maxf(T["attack"] * 1.6, 0.04)))
	else:
		_horn_pitch = lerpf(_horn_pitch, T["fall"], 1.0 - exp(-delta / maxf(T["release"], 0.05)))
	var vol := _horn_vol / sqrt(float(_horns.size())) * _horn_gain
	for i in _horns.size():
		var p := _horns[i]
		var f: float = p.get_meta("f")
		# 蒸気・空気の圧のむら (5 Hz・0.2%)。ゆっくり大きく揺らすと、残響と干渉して音量がうねる
		_set_loop(p, vol, f * _horn_pitch * (1.0 + 0.002 * sin(_time * TAU * (5.0 + 0.3 * i))))
	echo.feed(_horn_vol, _horn_pitch, delta, _horn_at.global_position)


func _update_hiss(want: float, delta: float, steam: bool) -> void:
	if not steam:
		if _horn_hiss:
			_set_loop(_horn_hiss, 0.0, 1.0)
		_hiss_vol = 0.0
		_hiss_want = 0.0
		return
	if want != _hiss_want:
		_hiss_want = want
		_hiss_vol = 0.2 if want > 0.5 else 0.12
		if _horn_hiss == null:
			_horn_hiss = _player(ShipSounds.steam_hiss(), _horn_bus())
	_hiss_vol = lerpf(_hiss_vol, 0.03 * want, 1.0 - exp(-delta / 0.2))
	if _horn_hiss:
		_set_loop(_horn_hiss, _hiss_vol * _horn_gain * _horn_gain, 1.0)   # 高い音は遠くへ届かない


static func _sum(a: Array) -> float:
	var s := 0.0
	for x in a:
		s += x
	return s


static func _set_loop(p: Node, vol: float, pitch: float) -> void:
	if vol < 0.003:
		if p.playing:
			p.stop()
		return
	p.volume_db = linear_to_db(vol)
	p.pitch_scale = maxf(pitch, 0.05)
	if not p.playing:
		p.play()
