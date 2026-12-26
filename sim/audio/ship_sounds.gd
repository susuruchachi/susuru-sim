class_name ShipSounds
extends RefCounted
## 船橋の音を合成して作る (録音した音は使わない)。shipsim (36-horns.js / 37-bridge-controls.js) と同じ作り方:
## - 汽笛: 種類ごとの倍音・息の雑音を 2 秒の繰り返しの波形にする。吹き始めのせり上がり・止めたときの下がり方は
##   Weather が pitch_scale と音量で付ける (HORN_TYPES の attack / release / rise / fall)
## - 号鐘・ゴング: 1 打ぶんの音。押している間くり返し打つ
## - テレグラフのベル: 指令・応答の 1 回ぶん (何打か) を丸ごと 1 つの音にしておく
## どれも最初に 1 回だけ作り、別の処理 (WorkerThreadPool) で作れるものはそうする。

const RATE := 22050

## 汽笛の種類。notes: 標準の音 (複数なら和音)、harm: 倍音の強さ、breath: 息の雑音、
## attack/release: 鳴り始め・鳴り終わりの時間 [秒]、rise/fall: 鳴り始め・鳴り終わりの音程 (倍)
const HORN_TYPES := {
	"steam_single": {"label": "蒸気汽笛 (単音)", "notes": ["C3"], "harm": [1.0, 0.22, 0.1, 0.05, 0.025], "steam": true, "attack": 0.12, "release": 0.25, "rise": 0.94, "fall": 0.97},
	"steam_chime": {"label": "蒸気汽笛 (チャイム・和音/客船)", "notes": ["Ab2", "C3", "Eb3"], "harm": [1.0, 0.2, 0.09, 0.04, 0.02], "steam": true, "attack": 0.12, "release": 0.25, "rise": 0.94, "fall": 0.97},
	"steam_organ": {"label": "蒸気汽笛 (オルガン管・太く低い)", "notes": ["F2"], "harm": [1.0, 0.16, 0.07, 0.03], "steam": true, "attack": 0.18, "release": 0.3, "rise": 0.94, "fall": 0.97},
	"steam_bell": {"label": "蒸気汽笛 (ベル型・明るく高め)", "notes": ["A3"], "harm": [1.0, 0.3, 0.16, 0.08, 0.04], "steam": true, "attack": 0.1, "release": 0.22, "rise": 0.94, "fall": 0.97},
	"steam_loco": {"label": "蒸気機関車の汽笛 (ポーッ・高め)", "notes": ["D4", "F#4"], "harm": [1.0, 0.25, 0.1, 0.04], "steam": true, "attack": 0.08, "release": 0.2, "rise": 0.95, "fall": 0.97},
	"tyfon": {"label": "タイフォン (空気式ホーン)", "notes": ["D3"], "harm": [1.0, 0.5, 0.33, 0.25, 0.2, 0.16, 0.12], "breath": 0.03, "attack": 0.03, "release": 0.06, "rise": 0.95, "fall": 0.96},
	"airhorn": {"label": "エアホーン (トランペット・和音/現代船)", "notes": ["A3", "C#4", "E4"], "harm": [1.0, 0.7, 0.55, 0.45, 0.35, 0.28, 0.2, 0.15], "breath": 0.03, "attack": 0.03, "release": 0.06, "rise": 0.95, "fall": 0.96},
	"diaphone": {"label": "ダイアフォン (霧笛・うなり付き)", "notes": ["E2"], "harm": [1.0, 0.3, 0.33, 0.15, 0.2, 0.1, 0.14, 0.06], "breath": 0.12, "attack": 0.12, "release": 0.5, "rise": 0.78, "fall": 0.6},
	"nautophone": {"label": "ノートフォン (電磁式霧笛)", "notes": ["G3"], "harm": [1.0, 0.3, 0.33, 0.15, 0.2], "breath": 0.1, "attack": 0.05, "release": 0.05, "rise": 0.95, "fall": 1.0},
	"electric": {"label": "電気ホーン (振動板式)", "notes": ["G4"], "harm": [0.6, 0.2, 0.9, 0.15, 0.5, 0.1, 0.3], "breath": 0.0, "attack": 0.015, "release": 0.03, "rise": 1.0, "fall": 1.0},
	"siren": {"label": "サイレン (モーター式)", "notes": ["C5"], "harm": [1.0, 0.5, 0.33, 0.25, 0.2], "breath": 0.0, "attack": 0.9, "release": 1.5, "rise": 0.12, "fall": 0.08},
	"bell": {"label": "号鐘 (船鐘)", "notes": ["C6"], "strike": true, "period": 0.3},
	"gong": {"label": "ゴング (霧中号鐘・船尾)", "notes": ["C3"], "strike": true, "period": 1.2},
	# 前の蒸気汽笛の作り方の音。汽笛というより船体がきしむ・うめくような音なので、座礁・沈没の音に使うため取っておく
	"creak": {"label": "きしみ音 (船体のうめき・座礁/沈没用)", "notes": ["C3"], "harm": [1.0, 0.35, 0.18, 0.07], "breath": 0.25, "attack": 0.07, "release": 0.08, "rise": 0.84, "fall": 0.972},
}

## テレグラフのベル (auto = デザインに合わせる)
const BELLS := {"auto": "デザインに合わせる", "phone": "電話のようなベル (ジリリン)", "gong": "真鍮のゴング (コーン)",
	"classic": "小さなベル (チリリン)", "electric": "電子音 (ピピッ)"}

## 音を止める (天候の画面の「音」を切ったとき)
static var muted := false

const _NOTE := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
const _NOTE_EN: Array[String] = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
const _NOTE_JP: Array[String] = ["ド", "ド♯", "レ", "レ♯", "ミ", "ファ", "ファ♯", "ソ", "ソ♯", "ラ", "ラ♯", "シ"]

static var _bells := {}
static var _bell_task := -1


## "C#3" → MIDI 番号
static func note_midi(n: String) -> int:
	var b: int = _NOTE.get(n.substr(0, 1).to_upper(), 9)
	var i := 1
	while i < n.length() and (n[i] == "#" or n[i] == "b"):
		b += 1 if n[i] == "#" else -1
		i += 1
	return b + (int(n.substr(i)) + 1) * 12


static func midi_hz(m: float) -> float:
	return 440.0 * pow(2.0, (m - 69.0) / 12.0)


static func midi_name(m: int) -> String:
	return "%s%d (%s)" % [_NOTE_EN[posmod(m, 12)], floori(m / 12.0) - 1, _NOTE_JP[posmod(m, 12)]]


## 汽笛の種類の標準の音 (MIDI)
static func horn_notes(type: String) -> Array[int]:
	var out: Array[int] = []
	for n in HORN_TYPES.get(type, HORN_TYPES["steam_chime"])["notes"]:
		out.append(note_midi(n))
	return out


## 船の長さに合った汽笛の高さ (COLREGS 付属書 III: 200 m 以上 70〜200 Hz、75〜200 m 130〜350 Hz、短い船 250〜700 Hz)
## に一番低い音が入るよう、半音いくつずらすか
static func auto_shift(type: String, length_m: float) -> int:
	var lo := horn_notes(type).min() as int
	var f := 110.0 if length_m >= 200.0 else (185.0 if length_m >= 75.0 else 330.0)
	return roundi(12.0 * log(f / midi_hz(lo)) / log(2.0))


## 汽笛の繰り返しの音の基本の高さ [Hz] (1 秒 = ちょうど 105 周期)。1 音ずつ pitch_scale で高さを変えて鳴らす
const HORN_BASE := 105.0


## 汽笛の繰り返しの音 (HORN_BASE の高さ。継ぎ目なし)。一度作ったものは取っておく (別の処理からも呼ばれる)
static var _loops := {}
static var _loops_lock := Mutex.new()


static func horn_loop(type: String) -> AudioStreamWAV:
	_loops_lock.lock()
	if not _loops.has(type):
		var steam: bool = HORN_TYPES.get(type, HORN_TYPES["steam_chime"]).get("steam", false)
		_loops[type] = _steam_loop(type) if steam else _make_horn_loop(type)
	var w: AudioStreamWAV = _loops[type]
	_loops_lock.unlock()
	return w


## 蒸気汽笛 2 秒ぶん。shipsim の _voiceSteam と同じで、澄んだ正弦波の倍音が主。
## 息は基音だけを通す細い帯域 (約 7 Hz) の雑音をごく小さく (-32 dB)。帯域が広かったり大きかったりすると、
## 音量が細かく揺れてバリバリと割れた音に聞こえる。「シュー」は音程を変えずに別に鳴らす (steam_hiss)
static func _steam_loop(type: String) -> AudioStreamWAV:
	var harm: Array = HORN_TYPES[type]["harm"]
	var n := RATE * 2
	var d := PackedFloat32Array()
	d.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(type)
	var w0 := TAU * HORN_BASE / RATE
	var power := 0.0
	for h in harm.size():
		var w := w0 * (h + 1)
		var ph := rng.randf() * TAU
		var a: float = harm[h]
		power += a * a * 0.5
		for i in n:
			d[i] += a * sin(w * i + ph)
	# 0.5 Hz だけずれた弱い基音: ゆっくりした自然なゆらぎ
	var w1 := TAU * (HORN_BASE + 0.5) / RATE
	for i in n:
		d[i] += 0.06 * sin(w1 * i)
	var noise := PackedFloat32Array()
	noise.resize(n)
	for i in n:
		noise[i] = rng.randf_range(-1.0, 1.0)
	var r := 1.0 - PI * 7.0 / RATE
	var c := 2.0 * r * cos(w0)
	var y1 := 0.0
	var y2 := 0.0
	var breath := PackedFloat32Array()
	breath.resize(n)
	var e := 0.0
	for i in 2 * n:
		var y := noise[i % n] + c * y1 - r * r * y2
		y2 = y1
		y1 = y
		if i >= n:
			breath[i - n] = y
			e += y * y
	var g := sqrt(power / (e / n)) * db_to_linear(-32.0)
	for i in n:
		d[i] += breath[i] * g
	_normalize(d, 0.5)
	return _wav(d, true, false)


## 吹き口から噴き出す蒸気の「シュー」(3.5 kHz より上の雑音)。音程によらないので汽笛 1 つにつき 1 つだけ鳴らす
static func steam_hiss() -> AudioStreamWAV:
	var n := RATE
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var noise := PackedFloat32Array()
	noise.resize(n)
	for i in n:
		noise[i] = rng.randf_range(-1.0, 1.0)
	var al := 1.0 - exp(-TAU * 3500.0 / RATE)
	var lo := 0.0
	var lo2 := 0.0
	var d := PackedFloat32Array()
	d.resize(n)
	for i in 2 * n:
		var x := noise[i % n]
		lo += al * (x - lo)
		var h := x - lo
		lo2 += al * (h - lo2)
		if i >= n:
			d[i - n] = h - lo2
	_normalize(d, 0.6)
	return _wav(d, true, false)


## 蒸気以外の汽笛 1 秒ぶん
static func _make_horn_loop(type: String) -> AudioStreamWAV:
	var T: Dictionary = HORN_TYPES.get(type, HORN_TYPES["steam_chime"])
	var n := RATE
	var d := PackedFloat32Array()
	d.resize(n)
	var harm: Array = T["harm"]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(type)
	for h in harm.size():
		var w := TAU * HORN_BASE * (h + 1) / RATE
		var ph := rng.randf() * TAU
		var a: float = harm[h]
		for i in n:
			d[i] += a * sin(w * i + ph)
	# 管の中を通る息 (音程のある雑音): 基音で共振する 2 次の帯域通過。2 周回して端の状態をそろえる
	var br: float = T["breath"]
	if br > 0.0:
		var noise := PackedFloat32Array()
		noise.resize(n)
		for i in n:
			noise[i] = rng.randf_range(-1.0, 1.0)
		var r := 0.99
		var c := 2.0 * r * cos(TAU * HORN_BASE / RATE)
		var y1 := 0.0
		var y2 := 0.0
		for i in 2 * n:
			var y := noise[i % n] * (1.0 - r) * 8.0 + c * y1 - r * r * y2
			y2 = y1
			y1 = y
			if i >= n:
				d[i - n] += y * br
	# 少しひずませて太くする
	var peak := 0.001
	for i in n:
		peak = maxf(peak, absf(d[i]))
	for i in n:
		d[i] = tanh(1.6 * d[i] / peak) * 0.45
	return _wav(d, true, false)


## 号鐘・ゴングの 1 打
static func strike(type: String, m: int) -> AudioStreamWAV:
	var f := midi_hz(m)
	var gong := type == "gong"
	var r: Array = [1.0, 1.47, 1.92, 2.41, 2.9, 3.63, 4.4] if gong else [0.5, 1.0, 1.183, 1.506, 2.0, 2.514, 2.662, 3.011]
	var a: Array = [1.0, 0.6, 0.5, 0.35, 0.3, 0.2, 0.12] if gong else [0.3, 1.0, 0.55, 0.4, 0.35, 0.18, 0.15, 0.1]
	var dec: Array = [6.0, 4.5, 3.5, 2.8, 2.2, 1.6, 1.2] if gong else [5.0, 3.2, 2.4, 1.8, 1.4, 0.9, 0.8, 0.55]
	var d := PackedFloat32Array()
	d.resize(int(RATE * (4.0 if gong else 2.5)))
	for p in r.size():
		_partial(d, 0, f * r[p], a[p], dec[p] / 8.0, 0.4)
	_click(d, 0, 0.4, 1.0)
	_normalize(d, 0.8)
	return _wav(d, false)


## テレグラフのベル (kind: BELLS のどれか、answer: 機関室の応答)。最初に呼ばれる前に作り始めておく
static func prepare_bells() -> void:
	if _bell_task < 0 and _bells.is_empty():
		_bell_task = WorkerThreadPool.add_task(_build_bells, false, "telegraph bells")


static func bell(kind: String, answer: bool) -> AudioStreamWAV:
	if _bell_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_bell_task)
		_bell_task = -1
	if _bells.is_empty():
		_build_bells()
	return _bells.get(kind + ("_a" if answer else ""))


static func _build_bells() -> void:
	var out := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for ans in [false, true]:
		var sfx := "_a" if ans else ""
		# 電話のようなベル: 打ち子が 2 つの小さな椀を 1 秒に 20 回ほど交互に叩く (1 回の「ジリン」は 5 打)
		var fa := 980.0 if ans else 1250.0
		var fb := 1090.0 if ans else 1400.0
		var d := PackedFloat32Array()
		d.resize(int(RATE * 1.4))
		var vel := [1.0, 0.8, 0.7, 0.55, 0.4]
		for k in 5:
			var at := int((0.03 + k / 20.0) * RATE)
			_bell_strike(d, at, fb if k & 1 else fa, vel[k] * rng.randf_range(0.85, 1.0), 0.28, 0.6 if ans else 1.0, rng)
		if not ans:
			_click(d, 0, 0.25, 0.4)
		_normalize(d, 0.3 if ans else 0.42)
		out["phone" + sfx] = _wav(d, false)
		# 真鍮のゴング: 1 秒に 8.5 回ほど (ラチェットなので少し不規則)。応答は低めでこもる
		d = PackedFloat32Array()
		var nst := 5 if ans else 9
		d.resize(int(RATE * (nst / 8.5 + 2.2)))
		var t := 0.03
		for k in nst:
			_bell_strike(d, int(t * RATE), 930.0 if ans else 1175.0, (0.72 + 0.28 * rng.randf()) * (1.0 - 0.35 * k / nst), 0.85, 0.0, rng)
			t += (1.0 / 8.5) * rng.randf_range(0.85, 1.15)
		if ans:
			_lowpass(d, 2600.0)
		_normalize(d, 0.32 if ans else 0.55)
		out["gong" + sfx] = _wav(d, false)
		# 小さなベル: 速い連打
		var f := 1650.0 if ans else 2100.0
		var dur := 0.55 if ans else 0.8
		d = PackedFloat32Array()
		d.resize(int(RATE * (dur + 0.4)))
		var nk := roundi(dur * 15.0)
		for k in nk:
			var at2 := int((k / 15.0 + rng.randf_range(-0.002, 0.002) + 0.01) * RATE)
			var am := (0.6 + 0.4 * rng.randf()) * (1.0 - 0.4 * k / nk)
			var ratios := [1.0, 1.51, 2.02, 2.74, 3.4]
			var amps := [1.0, 0.5, 0.35, 0.2, 0.12]
			for i in ratios.size():
				_partial(d, maxi(at2, 0), f * ratios[i], amps[i] * am, 0.25 / (1.0 + i * 0.5) / 6.0, 0.0)
		if ans:
			_lowpass(d, 3000.0)
		_normalize(d, 0.35 if ans else 0.6)
		out["classic" + sfx] = _wav(d, false)
		# 電子音: ピピッ・ピピッ (矩形波)
		d = PackedFloat32Array()
		var nb := 2 if ans else 4
		d.resize(int(RATE * (nb * 0.14 + 0.1)))
		var fe := 1760.0 if ans else 2350.0
		for b in nb:
			var s0 := int(b * 0.14 * RATE)
			for i in int(0.08 * RATE):
				var env := minf(1.0, i / (0.005 * RATE)) * (1.0 if i < 0.07 * RATE else 1.0 - (i - 0.07 * RATE) / (0.01 * RATE))
				d[s0 + i] += env * (1.0 if fmod(i * fe / RATE, 1.0) < 0.5 else -1.0)
		_lowpass(d, 5000.0)
		_normalize(d, 0.12)
		out["electric" + sfx] = _wav(d, false)
	_bells = out


## 椀形のベルの 1 打 (倍音は整数倍でなく、それぞれ 2 本のわずかにずれた音でうなる)
static func _bell_strike(d: PackedFloat32Array, at: int, f0: float, vel: float, decay: float, bright: float, rng: RandomNumberGenerator) -> void:
	var parts := [[0.5, 0.1, 1.6], [1.0, 1.0, 2.1], [2.32, 0.55, 1.25], [3.97, 0.34, 0.7], [5.91, 0.2, 0.42], [8.13, 0.1, 0.22], [10.6, 0.05, 0.12]]
	if bright > 0.0:
		for p in parts:
			if p[0] >= 3.9:
				p[1] *= 1.0 + 1.6 * bright
				p[2] *= 1.0 + 0.8 * bright
		parts.append([13.4, 0.12 * bright, 0.09])
		parts.append([16.9, 0.07 * bright, 0.06])
		parts[0][1] *= 0.3
	for p in parts:
		_partial(d, at, f0 * p[0], p[1] * vel, p[2] * decay, 0.6 + p[0] * 0.35, rng.randf() * TAU)
	_click(d, at, (0.5 + 1.1 * bright) * vel * 0.5, 1.0)


## 減衰する正弦波 (tau: 1/e になる時間 [秒]。beat > 0 なら 2 本に分けてうならせる) を at から足す
static func _partial(d: PackedFloat32Array, at: int, f: float, a: float, tau: float, beat: float, ph := 0.0) -> void:
	if f > RATE * 0.45 or a <= 0.0:
		return
	var k := 1.0 / (tau * RATE)
	var n := mini(d.size() - at, int(9.2 * tau * RATE))
	var w1 := TAU * (f - beat * 0.5) / RATE
	var w2 := TAU * (f + beat * 0.5) / RATE
	var att := maxi(1, int(0.001 * RATE))
	for i in n:
		var env := a * exp(-i * k) * minf(1.0, float(i) / att)
		d[at + i] += env * 0.5 * (sin(w1 * i + ph) + sin(w2 * i + ph * 1.7))


## 打ち子が当たる「カッ」(ごく短い金属的な雑音)
static func _click(d: PackedFloat32Array, at: int, a: float, hp: float) -> void:
	var lp := 0.0
	var n := mini(d.size() - at, int(RATE * 0.012))
	for i in n:
		var x := randf_range(-1.0, 1.0)
		lp += (x - lp) * 0.55
		d[at + i] += (x - lp * hp) * a * exp(-i / (RATE * 0.0025))


static func _lowpass(d: PackedFloat32Array, fc: float) -> void:
	var al := 1.0 - exp(-TAU * fc / RATE)
	var y := 0.0
	for i in d.size():
		y += al * (d[i] - y)
		d[i] = y


static func _normalize(d: PackedFloat32Array, to: float) -> void:
	var peak := 0.0001
	for i in d.size():
		peak = maxf(peak, absf(d[i]))
	var g := to / peak
	for i in d.size():
		d[i] *= g


## 全長 length [m] の船の汽笛を d [m] 離れて聞く大きさ (0..1)。全長の 1.5 倍 (60 m 以上) までは元の大きさ。
## 実際の音圧は距離に反比例するが、耳は 10 dB の差を半分の大きさに感じるうえ、スピーカーでは何 km も先まで届く
## 本物の汽笛の音量差を出せない。そのまま使うと遠くで消えてしまうので、距離の平方根に反比例させる (2 倍で -3 dB)
static func horn_gain(d: float, length: float) -> float:
	return minf(1.0, sqrt(maxf(1.5 * length, 60.0) / maxf(d, 1.0)))


static func _wav(d: PackedFloat32Array, loop: bool, crossfade := true) -> AudioStreamWAV:
	var n := d.size()
	var fade := mini(2000, n / 4) if loop and crossfade else 0
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		var s := d[i]
		if i >= n - fade:
			s = lerpf(s, d[i - (n - fade)], float(i - (n - fade)) / fade)
		bytes.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = fade   # 終わりは初めの fade 個ぶんになじませてあるので、その続きへ戻る
		w.loop_end = n
	return w
