class_name SubSounds
extends RefCounted
## 潜水艦の音をその場で合成する: ソナーのピン、魚雷の発射、水中の爆発、注水・排水の空気の音。

const RATE := ShipSounds.RATE
static var _cache := {}


static func get_sound(kind: String) -> AudioStreamWAV:
	if not _cache.has(kind):
		_cache[kind] = _make(kind)
	return _cache[kind]


static func _make(kind: String) -> AudioStreamWAV:
	var sec: float = {"ping": 1.6, "echo": 1.0, "launch": 1.2, "boom": 3.5, "air": 4.0}[kind]
	var n := int(sec * RATE)
	var d := PackedFloat32Array()
	d.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / RATE
		var w := rng.randf_range(-1.0, 1.0)
		match kind:
			"ping":
				d[i] = sin(TAU * 1500.0 * t) * minf(t / 0.01, 1.0) * exp(-3.2 * t) * 0.6
			"echo":
				d[i] = sin(TAU * 1480.0 * t) * minf(t / 0.04, 1.0) * exp(-6.0 * t) * 0.5
			"launch":
				lp += (w - lp) * 0.10
				d[i] = lp * minf(t / 0.02, 1.0) * exp(-3.5 * t) * 2.2
			"boom":
				lp += (w - lp) * 0.035
				lp2 += (lp - lp2) * 0.06
				d[i] = (lp2 * 9.0 + sin(TAU * 38.0 * t) * 0.35) * minf(t / 0.008, 1.0) * exp(-1.5 * t)
			"air":
				lp += (w - lp) * 0.35
				d[i] = (w - lp) * 0.35 * minf(t / 0.3, 1.0) * minf((sec - t) / 1.5, 1.0)
	return ShipSounds._wav(d, false)


## 1 回だけ鳴らして消える。db: 音量、delay: 何秒あとに鳴らすか
static func play(parent: Node, kind: String, db := 0.0, delay := 0.0, pitch := 1.0) -> void:
	var p := AudioStreamPlayer.new()
	p.stream = get_sound(kind)
	p.volume_db = db
	p.pitch_scale = pitch
	parent.add_child(p)
	p.finished.connect(p.queue_free)
	if delay <= 0.0:
		p.play()
		return
	var tw := p.create_tween()
	tw.tween_interval(delay)
	tw.tween_callback(p.play)
