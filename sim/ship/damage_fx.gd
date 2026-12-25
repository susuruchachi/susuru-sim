class_name DamageFx
extends Node3D
## 船体の損傷の見た目と音: 破孔、火災の煙、水に入る甲板から噴き出す空気と泡、つぶれる音、沈むときのきしみ。

const MAX_MARKS := 24
const MAX_FIRES := 4

var ship: Ship
var spray: Spray

var _crash: AudioStreamPlayer
var _creak: AudioStreamPlayer
var _creak_t := 5.0
var _t := 0.0
var _acc := 0.0
static var _crash_wav: AudioStreamWAV


func _ready() -> void:
	_crash = AudioStreamPlayer.new()
	add_child(_crash)
	_creak = AudioStreamPlayer.new()
	add_child(_creak)


func set_ship(s: Ship) -> void:
	ship = s
	s.flooding.breached.connect(_on_breach)
	s.flooding.repaired.connect(func(): clear(s))


## 破孔の絵を船の子に足す (pos・normal は船の座標)
static func add_mark(body: Node3D, pos: Vector3, normal: Vector3, half: Vector2, kind: String) -> void:
	var old: Array[Node] = []
	for c in body.get_children():
		if c.has_meta("damage_mark"):
			old.append(c)
	if old.size() >= MAX_MARKS:
		old[0].queue_free()
	var z := normal.normalized()
	var x := Vector3.UP.cross(z)
	x = x.normalized() if x.length_squared() > 1.0e-4 else Vector3.BACK
	var reach := maxf(0.6 * maxf(half.x, half.y), 0.4)
	var at := Transform3D(Basis(x, z.cross(x), z), pos)
	if not GraphicsQuality.is_compat():
		# Mobile 描画 (iPad・Android) では、MSAA を使うと深度の画像が読めないので Decal を使う (OpenGL 版には Decal が無い)
		var dc := Decal.new()
		dc.set_meta("damage_mark", true)
		dc.texture_albedo = _mark_texture(kind == "gash", randi() % 3)
		dc.size = Vector3(half.x * 4.8, 2.0 * reach, half.y * 4.8)
		dc.normal_fade = 0.35
		dc.upper_fade = 0.05
		dc.lower_fade = 0.05
		# Decal は自分の Y 軸に沿って写す: Y = 外向き、X = 前後、Z = 下
		dc.transform = Transform3D(Basis(at.basis.x, z, at.basis.x.cross(z)), pos)
		body.add_child(dc)
		return
	var mi := MeshInstance3D.new()
	mi.set_meta("damage_mark", true)
	var bm := BoxMesh.new()
	bm.size = Vector3(half.x * 4.8, half.y * 4.8, 2.0 * reach)
	mi.mesh = bm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/ship/damage_mark.gdshader")
	m.set_shader_parameter("half_size", half)
	m.set_shader_parameter("reach", reach)
	m.set_shader_parameter("soot", 0.1 if kind == "gash" else 0.65)
	m.set_shader_parameter("seed", randf() * 10.0)
	mi.material_override = m
	mi.transform = at
	body.add_child(mi)


static var _marks := {}


## Decal 用の破孔の絵 (damage_mark.gdshader と同じ形)
static func _mark_texture(gash: bool, i: int) -> ImageTexture:
	var key := [gash, i]
	if _marks.has(key):
		return _marks[key]
	const N := 160
	var nz := FastNoiseLite.new()
	nz.seed = 31 * i + 5
	nz.frequency = 1.0
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	var soot := 0.1 if gash else 0.65
	for y in N:
		for x in N:
			var q := (Vector2(x, y) + Vector2(0.5, 0.5)) / N * 4.8 - Vector2(2.4, 2.4)
			var r := q.length()
			var c := q / maxf(r, 1.0e-4)
			var edge := 0.92 + 0.3 * nz.get_noise_2d(c.x * 1.2, c.y * 1.2) + 0.22 * nz.get_noise_2d(c.x * 6.0 + 50.0, c.y * 6.0)
			var t := r / edge
			var hole := 1.0 - smoothstep(0.93, 0.97, t)
			var rim := 1.0 - smoothstep(1.06, 1.12, t)
			var fade := 1.0 - smoothstep(1.0, 2.1, r + 0.35 * nz.get_noise_2d(q.x * 2.0, q.y * 2.0 + 90.0))
			var steel := Color(0.44, 0.3, 0.21).lerp(Color(0.68, 0.66, 0.65), clampf(0.5 + nz.get_noise_2d(q.x * 6.0, q.y * 6.0), 0.0, 1.0))
			var col := Color(0.12, 0.12, 0.12).lerp(steel, rim).lerp(Color(0.05, 0.045, 0.04), hole)
			col.a = maxf(maxf(hole, rim), soot * fade)
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	_marks[key] = ImageTexture.create_from_image(img)
	return _marks[key]


## 火災: he = 炸薬 [kg]。煙は煙突の煙と同じ仕組みで、水につかれば消える
static func add_fire(body: Node3D, pos: Vector3, he: float, velocity: Callable) -> void:
	if he < 0.2:
		return
	var n := 0
	for c in body.get_children():
		if c.has_meta("damage_fire"):
			n += 1
	if n >= MAX_FIRES:
		return
	var d := clampf(1.2 * pow(he, 1.0 / 3.0), 0.8, 7.0)
	var f := FunnelSmoke.new()
	f.set_meta("damage_fire", true)
	f.set_meta("pos", pos)
	f.set_meta("left", clampf(60.0 + 12.0 * he, 60.0, 900.0))
	f.get_velocity = velocity
	f.get_power = func() -> float: return 1.0
	body.add_child(f)
	f.setup([{"base": [pos.x, pos.y, pos.z], "height": 0.0, "diameter": d, "type": "coal", "exit": 2.0, "draw": false}], Transform3D.IDENTITY, 0)


static func clear(body: Node3D) -> void:
	for c in body.get_children():
		if c.has_meta("damage_mark") or c.has_meta("damage_fire"):
			c.queue_free()


func _on_breach(i: Dictionary) -> void:
	var s := ship
	add_mark(s, i.pos, i.normal, i.size, i.kind)
	var half: Vector2 = i.size
	if i.kind == "gash":
		if _crash_wav == null:
			_crash_wav = _make_crash()
		_crash.stream = _crash_wav
		_crash.volume_db = linear_to_db(clampf(0.25 + 0.15 * half.length(), 0.2, 0.9))
		_crash.pitch_scale = clampf(1.5 - 0.08 * sqrt(s.hull_length), 0.5, 1.3)
		_crash.play()
	elif i.pos.y > s.design_waterline - 0.3 * half.y:
		add_fire(s, i.pos, pow(half.x / 0.7, 3.0), func() -> Vector3: return s.linear_velocity)
	for f in s.get_children():
		if f.has_meta("damage_fire"):
			f.get_wind = func() -> Vector3: return s.ocean.wind_velocity()


func _process(delta: float) -> void:
	_t += delta
	if _t > 0.5:
		_burn(_t)
		_t = 0.0
	if ship == null or not is_instance_valid(ship) or not ship.flooding.active:
		return
	var f := ship.flooding
	_bubbles(f, minf(delta, 0.1))
	# 傾いた・沈んでいく船体のきしみ
	_creak_t -= delta
	var stress := clampf(f.water_total / maxf(f.reserve, 1.0e-3), 0.0, 1.0)
	if _creak_t <= 0.0 and stress > 0.25:
		_creak_t = randf_range(6.0, 22.0) * (1.3 - stress)
		if ship.global_position.y > -150.0:
			_creak.stream = ShipSounds.horn_loop("creak")
			var pitch := randf_range(0.35, 0.8)
			_creak.pitch_scale = pitch
			_creak.volume_db = -50.0
			_creak.play()
			var tw := create_tween()
			var top := linear_to_db(0.1 + 0.3 * stress)
			tw.tween_property(_creak, "volume_db", top, 0.4)
			tw.parallel().tween_property(_creak, "pitch_scale", pitch * randf_range(0.7, 1.2), 2.0)
			tw.tween_property(_creak, "volume_db", -50.0, 0.7)
			tw.tween_callback(_creak.stop)


## 水につかったハッチから水が入り、押し出された空気が泡としぶきになって噴き出す
func _bubbles(f: ShipFlooding, dt: float) -> void:
	if spray == null or f.sunk and ship.global_position.y < -1.5 * ship.hull_length:
		return
	var xf := ship.get_global_transform_interpolated()
	var spots: Array[Vector3] = []
	var pw := 0.0
	for i: int in f.hatch_flow:
		if i < f.comps.size():
			var c := f.comps[i]
			spots.append(Vector3(0.0, c.top, 0.5 * (c.z0 + c.z1)))
			pw += f.hatch_flow[i]
	for h in f.holes:
		var q := xf * (h.pos as Vector3)
		if absf(h.flow) > 0.05 and absf(q.y) < 2.0 * float(h.r) + 0.5:
			spots.append(h.pos)
			pw += absf(h.flow)
	if spots.is_empty():
		return
	_acc += dt * clampf(12.0 * sqrt(pw), 2.0, 60.0)
	var sz := clampf(0.012 * ship.hull_length, 0.25, 2.5)
	while _acc >= 1.0:
		_acc -= 1.0
		var l: Vector3 = spots[randi() % spots.size()]
		var p := xf * (l + Vector3(randf_range(-0.4, 0.4) * ship.hull_beam if l.x == 0.0 else 0.0, 0.0, randf_range(-1.0, 1.0) * sz * 2.0))
		p.y = ship.ocean.height_at(p.x, p.z)
		spray.emit(p, Vector3(randf_range(-1.0, 1.0), randf_range(1.5, 4.5) * sqrt(sz), randf_range(-1.0, 1.0)), sz * randf_range(0.6, 1.5), randf_range(0.6, 1.4), p.y - 0.5)


## 火災の残り時間を進め、水につかった・燃え尽きた火を消す
func _burn(dt: float) -> void:
	var bodies: Array = get_tree().get_nodes_in_group("radar_target")
	if ship and is_instance_valid(ship):
		bodies.append(ship)
	for b: Node3D in bodies:
		for c in b.get_children():
			if not c.has_meta("damage_fire") or c.funnels.is_empty():
				continue
			var left: float = c.get_meta("left") - dt
			c.set_meta("left", left)
			var pos: Vector3 = b.global_transform * (c.get_meta("pos") as Vector3)
			if left <= 0.0 or pos.y < 0.0:
				# 出た煙が流れ去ってから消す
				c.funnels = []
				get_tree().create_timer(45.0).timeout.connect(func():
					if is_instance_valid(c):
						c.queue_free())
			elif left < 60.0:
				c.funnels[0]["density"] = left / 60.0


## 鋼板がつぶれて裂ける音 (雑音と、調子の合わない金属の響き)
static func _make_crash() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var n := int(ShipSounds.RATE * 2.6)
	var d := PackedFloat32Array()
	d.resize(n)
	var low := 0.0
	var f := [47.0, 83.0, 131.0, 212.0, 347.0, 561.0]
	var peak := 0.001
	for i in n:
		var t := float(i) / ShipSounds.RATE
		low += (rng.randf_range(-1.0, 1.0) - low) * 0.12
		var grind := 0.5 + 0.5 * sin(TAU * 11.0 * t + 3.0 * sin(TAU * 2.3 * t))
		var s := low * 3.0 * exp(-t * 2.2) * (0.4 + 0.6 * grind)
		for k in 6:
			s += 0.35 * sin(TAU * f[k] * t * (1.0 + 0.02 * sin(TAU * 5.0 * t + k))) * exp(-t * (1.2 + 0.7 * k)) / (1.0 + 0.3 * k)
		d[i] = s * minf(t * 200.0, 1.0)
		peak = maxf(peak, absf(d[i]))
	for i in n:
		d[i] *= 0.85 / peak
	return ShipSounds._wav(d, false)
