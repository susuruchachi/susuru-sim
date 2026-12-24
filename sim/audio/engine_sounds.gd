class_name EngineSounds
extends RefCounted
## 機関音の波形を合成して作る (録音した音は使わない)。形式の分け方・回転数・気筒数は shipsim (35-audio-engine.js) を引き継ぐ。
## - 「ガッシュン」「ドッドッ」のような 1 打ずつの音は、間隔のちがう繰り返しの波形を何段か作っておき (bank)、
##   回転に近い段を選んで残りを pitch_scale で合わせる。1 本を大きく伸び縮みさせると音色まで変わってしまうため
## - 唸り・蒸気・タービンの音は、続く音の繰り返しの波形 1 本 (loop) の音量と高さを変える
## 波形は輪のようにつながる形で作るので、繰り返しの継ぎ目は無い。

const RATE := 22050

## 機関の形式。max_rpm: 全速の回転数、idle: 停止中の回転 (全速 = 1)、cyl: 気筒数。
## direct = スクリューの軸に直結 (スクリューの実際の回転がそのまま機関の回転。停止なら機関も止まる)。
## beat: 1 打の音の種類、per_rev: 1 回転に何打か、layers: 重ねる続く音
const TYPES := {
	"steam_recip": {"label": "蒸気レシプロ (三段膨張)", "max_rpm": 80.0, "idle": 0.0, "direct": [50.0, 200.0], "beat": "recip", "per_rev": 2.0, "layers": ["body", "steam"]},
	"steam_turbine": {"label": "蒸気タービン", "max_rpm": 3000.0, "idle": 0.08, "layers": ["body", "steam", "roar", "turbine"]},
	"combined": {"label": "レシプロ + タービン (オリンピック級)", "max_rpm": 77.0, "idle": 0.0, "direct": [50.0, 200.0], "beat": "recip", "per_rev": 2.0, "layers": ["body", "steam", "roar", "turbine"]},
	"diesel_slow": {"label": "ディーゼル (低速・大型船)", "max_rpm": 100.0, "idle": 0.0, "direct": [70.0, 170.0], "beat": "slow", "per_rev": 7.0, "cyl": 7, "layers": ["body", "aux", "turbo"]},
	"diesel_medium": {"label": "ディーゼル (中速・フェリーなど)", "max_rpm": 750.0, "idle": 0.45, "beat": "medium", "per_rev": 4.0, "cyl": 8, "layers": ["body", "aux", "turbo"]},
	"diesel_high": {"label": "ディーゼル (高速・小型船)", "max_rpm": 1800.0, "idle": 0.35, "beat": "high", "per_rev": 3.0, "cyl": 6, "layers": ["body", "turbo"]},
	"gas_turbine": {"label": "ガスタービン", "max_rpm": 3600.0, "idle": 0.25, "layers": ["body", "aux", "blast", "jet"]},
	"electric": {"label": "電気推進 (モーター)", "max_rpm": 150.0, "idle": 0.0, "layers": ["aux", "motor"]},
	"none": {"label": "なし (無音)", "max_rpm": 1.0, "idle": 0.0, "layers": []},
}

## 1 打の音の段: rates = 1 秒の打数、n = 1 本に入れる打数 (気筒数の倍数)
const BEATS := {
	"recip": {"rates": [0.5, 0.7, 0.98, 1.37, 1.92, 2.69, 3.76, 5.27, 7.0], "n": 6},
	"slow": {"rates": [2.0, 2.8, 3.9, 5.5, 7.7, 10.8, 15.0, 20.0], "n": 14},
	"medium": {"rates": [24.0, 33.0, 46.0], "n": 48},
	"high": {"rates": [34.0, 48.0, 67.0, 86.0], "n": 72},
}

## 続く音の、pitch_scale = 1 のときの高さ [Hz]
const TURBINE_HZ := 900
const JET_HZ := 2000
const MOTOR_HZ := 400
const TURBO_HZ := 2400

static var _cache := {}     # 形式 -> {"bank": [AudioStreamWAV], "layers": {名前: AudioStreamWAV}}
static var _tasks := {}     # 形式 -> WorkerThreadPool の番号


## 船に合う形式を選ぶ (「自動」): 煙突の煙、長さ、速さから
static func auto_type(length: float, speed_ms: float, funnel_types: Array) -> String:
	for t in funnel_types:
		match String(t):
			"coal", "coal_light":
				return "steam_recip"
			"oil", "steam":
				return "steam_turbine"
	if length < 25.0 or (length < 60.0 and speed_ms > 15.0):
		return "diesel_high"
	return "diesel_medium" if length < 120.0 else "diesel_slow"


## 形式の波形。まだなら別の処理で作り始めて {} を返す (wait = true なら出来るまで待つ)
static func sounds(type: String, wait := false) -> Dictionary:
	if _cache.has(type):
		return _cache[type]
	if not _tasks.has(type):
		var out := {}
		_tasks[type] = [WorkerThreadPool.add_task(_build.bind(type, out)), out]
	var id: int = _tasks[type][0]
	if not wait and not WorkerThreadPool.is_task_completed(id):
		return {}
	WorkerThreadPool.wait_for_task_completion(id)
	_cache[type] = _tasks[type][1]
	_tasks.erase(type)
	return _cache[type]


## 作りかけのものを待つ (終了時)
static func finish() -> void:
	for type in _tasks.keys():
		sounds(type, true)


static func _build(type: String, out: Dictionary) -> void:
	var T: Dictionary = TYPES[type]
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	var bank: Array[AudioStreamWAV] = []
	if T.has("beat"):
		var B: Dictionary = BEATS[T["beat"]]
		for r in B["rates"]:
			bank.append(_beat_loop(T["beat"], r, B["n"], int(T.get("cyl", 2)), rng))
	var layers := {}
	for l in T["layers"]:
		layers[l] = _layer(l, rng)
	out["bank"] = bank
	out["layers"] = layers


# ---- 1 打ずつの音 ----

static func _beat_loop(kind: String, rate: float, n: int, cyl: int, rng: RandomNumberGenerator) -> AudioStreamWAV:
	var period := RATE / rate
	var d := PackedFloat32Array()
	d.resize(roundi(period * n))
	# 同じ音の繰り返しに聞こえないように、少しずつちがう打を使い回す。強さは気筒ごとに決まっている
	var hits: Array[PackedFloat32Array] = []
	for k in 3:
		hits.append(_hit(kind, period, rng))
	var gain: Array[float] = []
	var late: Array[float] = []
	for k in cyl:
		gain.append(rng.randf_range(0.78, 1.0))
		late.append(rng.randf_range(-0.03, 0.03) * period)
	for k in n:
		var h := hits[rng.randi() % hits.size()]
		var at := int(k * period + late[k % cyl])
		var g := gain[k % cyl] * rng.randf_range(0.93, 1.0)
		for i in h.size():
			d[posmod(at + i, d.size())] += h[i] * g
	_center(d)
	return _loop(d, 0.8)


## 1 打の波形。period: 次の打までの標本の数 (速く回るほど短く締まった音にする)
static func _hit(kind: String, period: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	match kind:
		"recip":
			# 「ガッ」: クランクの重い衝撃と弁の金属音。「シュン」: 少し遅れて吐き出される蒸気
			var len := int(minf(period * 1.1, RATE * 0.9))
			d.resize(len)
			var low := _band_noise(len, 130.0, 0.6, rng)
			var clank := _band_noise(len, 1300.0, 4.0, rng)
			var tau := minf(0.13, period / RATE * 0.3) * RATE
			for i in len:
				var e := exp(-i / tau) * minf(1.0, i / 60.0)
				var t := float(i) / RATE
				d[i] = tanh(2.6 * e * (sin(TAU * 41.0 * t) + 0.6 * sin(TAU * 62.0 * t) + 1.1 * low[i])) * 0.75 \
					+ clank[i] * 0.16 * exp(-i / (0.022 * RATE))
			var ex := _band_noise(len, 850.0, 0.6, rng)
			var ex2 := _band_noise(len, 320.0, 0.7, rng)
			var from := int(minf(0.2 * period, 0.16 * RATE))
			var up := minf(0.07 * period, 0.06 * RATE)
			var down := minf(0.2 * period, 0.17 * RATE)
			for i in range(from, len):
				var t2 := i - from
				var e2 := (1.0 - exp(-t2 / up)) * exp(-t2 / down)
				d[i] += (ex[i] * 0.42 + ex2[i] * 0.4) * e2
		"slow":
			# 大型の 2 ストローク: 重い「ドッ」と、こもった燃焼のたたき
			var len := int(RATE * 0.22)
			d.resize(len)
			var kn := _band_noise(len, 260.0, 0.7, rng)
			var hi := _band_noise(len, 900.0, 1.2, rng)
			for i in len:
				var t := float(i) / RATE
				var e := exp(-i / (0.05 * RATE)) * minf(1.0, i / 50.0)
				d[i] = tanh(2.4 * e * (sin(TAU * 38.0 * t) + 0.5 * sin(TAU * 57.0 * t) + 0.35 * sin(TAU * 114.0 * t))) * 0.8 \
					+ kn[i] * 0.55 * exp(-i / (0.035 * RATE)) + hi[i] * 0.13 * exp(-i / (0.012 * RATE))
		_:
			# 中・高速: 打がつながって「ブォー」「ガラガラ」になる
			var high := kind == "high"
			var len := int(RATE * (0.05 if high else 0.075))
			d.resize(len)
			var kn := _band_noise(len, 420.0 if high else 260.0, 0.8, rng)
			var ra := _band_noise(len, 1700.0 if high else 1200.0, 1.3, rng)
			var f := 105.0 if high else 72.0
			for i in len:
				var t := float(i) / RATE
				var e := exp(-i / ((0.011 if high else 0.017) * RATE)) * minf(1.0, i / 12.0)
				d[i] = tanh(2.0 * e * (sin(TAU * f * t) + 0.5 * sin(TAU * f * 2.1 * t))) * 0.8 \
					+ kn[i] * 0.5 * e + ra[i] * (0.3 if high else 0.2) * exp(-i / (0.004 * RATE))
	# 終わりを切り落とした音がしないように
	var tail := mini(400, d.size() / 4)
	for i in tail:
		d[d.size() - 1 - i] *= float(i) / tail
	return d


# ---- 続く音 ----

static func _layer(kind: String, rng: RandomNumberGenerator) -> AudioStreamWAV:
	var n := RATE * 3
	match kind:
		"body":
			# 船体を伝わる低い唸り。小さなスピーカーでも聞こえるように歪ませて倍音を足す
			var d := _band_noise(n, 70.0, 0.6, rng)
			for i in n:
				var t := float(i) / RATE
				d[i] = tanh(1.7 * (d[i] + 0.55 * sin(TAU * 34.0 * t) * (1.0 + 0.25 * sin(TAU * t / 1.5))))
			return _loop(d, 0.8)
		"steam":
			var d := _band_noise(n, 4200.0, 0.5, rng)
			return _loop(d, 0.5)
		"aux":
			# 発電機: 60 Hz の唸りと通風機
			var d := _band_noise(n, 500.0, 0.5, rng)
			for i in n:
				var t := float(i) / RATE
				d[i] = 0.4 * d[i] + 0.5 * sin(TAU * 60.0 * t) + 0.22 * sin(TAU * 120.0 * t) + 0.1 * sin(TAU * 180.0 * t)
			return _loop(d, 0.6)
		"roar":
			return _loop(_band_noise(n, 260.0, 0.45, rng), 0.7)
		"blast":
			return _loop(_band_noise(n, 650.0, 0.4, rng), 0.7)
		"turbine":
			return _tone(TURBINE_HZ, [1.0, 0.0, 0.11, 0.04], 0.45, rng)
		"jet":
			return _tone(JET_HZ, [1.0, 0.4], 0.45, rng)
		"motor":
			return _tone(MOTOR_HZ, [1.0, 0.12, 0.28, 0.0, 0.08], 0.6, rng)
		_:
			return _tone(TURBO_HZ, [1.0, 0.1], 0.6, rng)


## 回転する機械の高い音: 少しずれた 3 本を重ねて、うなりのある音にする (どれも 3 秒でちょうど整数回)
static func _tone(hz: int, harm: Array, peak: float, rng: RandomNumberGenerator) -> AudioStreamWAV:
	var d := PackedFloat32Array()
	d.resize(RATE * 3)
	for h in harm.size():
		if harm[h] <= 0.0 or hz * (h + 1) > RATE * 0.45:
			continue
		for v in [[0.0, 1.0], [1.0 / 3.0, 0.35], [-2.0 / 3.0, 0.3]]:
			var w: float = TAU * (hz + v[0]) * (h + 1) / RATE
			var a: float = harm[h] * v[1]
			var ph := rng.randf() * TAU
			for i in d.size():
				d[i] += a * sin(w * i + ph)
	return _loop(d, peak)


## 帯域の雑音 (実効値 1/3 ほど)。輪にした雑音を濾すので、終わりと初めがつながる
static func _band_noise(n: int, fc: float, q: float, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var x := PackedFloat32Array()
	x.resize(n)
	for i in n:
		x[i] = rng.randf_range(-1.0, 1.0)
	var w := TAU * fc / RATE
	var al := sin(w) / (2.0 * q)
	var b0 := al / (1.0 + al)
	var a1 := -2.0 * cos(w) / (1.0 + al)
	var a2 := (1.0 - al) / (1.0 + al)
	var y := PackedFloat32Array()
	y.resize(n)
	var x1 := 0.0
	var x2 := 0.0
	var y1 := 0.0
	var y2 := 0.0
	var warm := mini(n, RATE / 4)
	var e := 0.0
	for j in range(-warm, n):
		var s := x[j if j >= 0 else n + j]
		var o := b0 * (s - x2) - a1 * y1 - a2 * y2
		x2 = x1
		x1 = s
		y2 = y1
		y1 = o
		if j >= 0:
			y[j] = o
			e += o * o
	var g := 0.33 / maxf(sqrt(e / n), 1e-6)
	for i in n:
		y[i] *= g
	return y


static func _center(d: PackedFloat32Array) -> void:
	var m := 0.0
	for v in d:
		m += v
	m /= d.size()
	for i in d.size():
		d[i] -= m


static func _loop(d: PackedFloat32Array, peak: float) -> AudioStreamWAV:
	var top := 0.0001
	for v in d:
		top = maxf(top, absf(v))
	var g := peak / top * 32767.0
	var bytes := PackedByteArray()
	bytes.resize(d.size() * 2)
	for i in d.size():
		bytes.encode_s16(i * 2, int(d[i] * g))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = bytes
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = d.size()
	return w
