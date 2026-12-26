class_name EngineVoice
extends Node3D
## 機関 1 つぶんの音。形式ごとの波形 (EngineSounds) を重ね、回転と負荷に合わせて音量・高さを変える。
## 船の中の機関の位置に置く (3D の音)。flat = true なら場所のない音 (設定の画面での試し聞き)。

const FADE := 0.15
## 全体の大きさ (汽笛より前に出ず、全速でも音が割れないように)
const MIX := 0.6
## 近づいたときに元の大きさより大きくなってよい量 [dB]。決めておかないと、操縦席のようなすぐ近くでは
## どの音も上限まで大きくなり、足し合わせると割れる
const NEAR_DB := 3.0

var flat := false
## 音が届く目安の距離 [m] (この距離までは元の大きさ、その先は距離に反比例)
var unit_size := 10.0

var _type := ""
var _snd := {}
var _layers := {}
var _beat: Array = []       # 1 打ずつの音の再生機 2 つ (段を替えるときに片方ずつ使う)
var _gain := [0.0, 0.0]
var _step := [-1, -1]
var _cur := 0


func _ready() -> void:
	for i in 2:
		_beat.append(_player())


func _player() -> Node:
	var p: Node
	if flat:
		p = AudioStreamPlayer.new()
	else:
		p = AudioStreamPlayer3D.new()
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.attenuation_filter_cutoff_hz = 7000.0
		p.panning_strength = 0.6
	add_child(p)
	return p


## 音を出す。r: スクリューの回転 (全速 = 1)、shaft_rpm: 全速のときのスクリューの回転数、
## load: 負荷 (0..1)、live: 機関が起きている度合い (機関終了 = 0)、vol: 音量
func play(type: String, r: float, shaft_rpm: float, load: float, live: float, vol: float, delta: float) -> void:
	if type != _type:
		_set_type(type)
	if _type == "none" or vol < 0.003:
		stop()
		return
	if _snd.is_empty():
		_snd = EngineSounds.sounds(_type)
		if _snd.is_empty():
			return
	vol *= MIX
	var T: Dictionary = EngineSounds.TYPES[_type]
	var idle: float = T["idle"]
	var run := idle * live + (1.0 - idle) * r
	var rpm: float = T["max_rpm"] * run
	if T.has("direct"):
		rpm = clampf(shaft_rpm, T["direct"][0], T["direct"][1]) * r
	# 続く音: [音量, 高さ]
	var a := {
		"body": [(0.05 + 0.22 * run + 0.12 * load) * (0.3 + 0.7 * live), 0.8 + 0.45 * run],
		"steam": [(0.03 + 0.05 * r) * (0.25 + 0.75 * live), 0.95 + 0.1 * r],
		"aux": [(0.06 + 0.03 * r) * (0.4 + 0.6 * live), 1.0],
	}
	# 混合式のタービンは、低速ではほぼ回らない
	var tr := r * r * 0.8 if _type == "combined" else run
	a["roar"] = [0.3 * (0.08 * live + tr), 0.8 + 0.7 * tr]
	a["turbine"] = [0.09 * tr, (180.0 + 1500.0 * tr) / EngineSounds.TURBINE_HZ]
	a["blast"] = [0.4 * (0.05 * live + tr), 0.7 + 0.8 * tr]
	a["jet"] = [0.08 * tr, (900.0 + 3200.0 * tr) / EngineSounds.JET_HZ]
	a["motor"] = [0.12 * r, (90.0 + 700.0 * r) / EngineSounds.MOTOR_HZ]
	a["turbo"] = [0.035 * maxf(run - 0.2, 0.0), (900.0 + 2600.0 * load + 600.0 * run) / EngineSounds.TURBO_HZ]
	for k in _snd["layers"]:
		if not _layers.has(k):
			_layers[k] = _player()
			_layers[k].stream = _snd["layers"][k]
		_set_loop(_layers[k], a[k][0] * vol, a[k][1])
	if T.has("beat"):
		var amp := 0.0
		match String(T["beat"]):
			"recip":
				amp = 0.4 + 0.4 * load
			"slow":
				amp = 0.35 + 0.35 * load
			_:
				amp = (0.22 + 0.4 * load) * live
		_play_beat(rpm / 60.0 * float(T["per_rev"]), amp * vol, delta)


func stop() -> void:
	for p in _beat:
		p.stop()
	for k in _layers:
		_layers[k].stop()
	_gain = [0.0, 0.0]
	_step = [-1, -1]


func _set_type(type: String) -> void:
	stop()
	for k in _layers:
		_layers[k].queue_free()
	_layers.clear()
	_type = type if EngineSounds.TYPES.has(type) else "none"
	_snd = {}


## 原点が移ったら一緒に移す。遅れると、次に置き直すまで何 km も離れた音になって途切れる
func geo_rebase(sh: Geo.Shift) -> void:
	global_position = sh.v3(global_position)


## 1 秒に hz 打。近い段を選び、段が替わるときは打のそろう位置から始めて短く重ねる
func _play_beat(hz: float, vol: float, delta: float) -> void:
	var bank: Array = _snd["bank"]
	var rates: Array = EngineSounds.BEATS[EngineSounds.TYPES[_type]["beat"]]["rates"]
	# とても遅い回転 (止まる間際) は打の間隔が伸びて消える
	var on: bool = hz > rates[0] * 0.25
	if on:
		var want := pick_step(rates, hz, _step[_cur])
		if want != _step[_cur]:
			var old: Node = _beat[_cur]
			var phase := 0.0
			if _step[_cur] >= 0 and old.playing:
				phase = fmod(old.get_playback_position() / _length(bank[_step[_cur]]), 1.0)
				_cur = 1 - _cur
			_step[_cur] = want
			_beat[_cur].stream = bank[want]
			_gain[_cur] = 0.0
			_beat[_cur].volume_db = -80.0
			_beat[_cur].play(phase * _length(bank[want]))
	for i in 2:
		var to := 1.0 if on and i == _cur else 0.0
		_gain[i] = move_toward(_gain[i], to, delta / FADE)
		if _step[i] < 0:
			continue
		if _gain[i] <= 0.0 and to <= 0.0:
			_beat[i].stop()
			_step[i] = -1
			continue
		_level(_beat[i], sin(_gain[i] * PI * 0.5) * vol)
		_beat[i].pitch_scale = clampf(hz / rates[_step[i]], 0.25, 2.0)


## 打数 hz に合う段。今の段 (cur) でほぼ足りるうちは替えない (境目で行き来しないように)
static func pick_step(rates: Array, hz: float, cur: int) -> int:
	var best := 0
	for i in rates.size():
		if absf(log(hz / rates[i])) < absf(log(hz / rates[best])):
			best = i
	if cur >= 0 and absf(log(hz / rates[cur])) < absf(log(hz / rates[best])) + 0.08:
		return cur
	return best


static func _length(w: AudioStreamWAV) -> float:
	return w.data.size() / 2.0 / w.mix_rate


func _level(p: Node, vol: float) -> void:
	p.volume_db = linear_to_db(maxf(vol, 0.0001))
	if not flat:
		p.unit_size = unit_size
		p.max_db = p.volume_db + NEAR_DB


func _set_loop(p: Node, vol: float, pitch: float) -> void:
	if vol < 0.0005:
		p.stop()
		return
	_level(p, vol)
	p.pitch_scale = maxf(pitch, 0.05)
	if not p.playing:
		p.play()
