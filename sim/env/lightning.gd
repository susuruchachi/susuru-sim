class_name Lightning
extends Node3D
## 雷: 発達した積乱雲 (RainField のセル) の所で光り、距離に応じて遅れて雷鳴が届く。
## 重くしないため: 光っている 1 秒ほどの間だけ描き、空の映り込みの地図は作り直さない (空の光は加算の半球 1 枚)。
## 雷鳴は、曲がりくねった稲妻の各部分から届く衝撃波を足し合わせて別スレッドで作り、距離の段階ごとに使い回す。

const MODES: Array[String] = ["入", "光を弱く (点滅なし)", "切"]
## 音の速さ [m/s] と、雷鳴の聞こえる距離 [m]
const SOUND := 340.0
const HEAR := 20000.0
## 稲光の見える距離、稲妻の線を描く距離 [m]
const SEE := 60000.0
const BOLT_SEE := 25000.0
## 雷鳴を作り分ける距離 [m]
const CLASSES: Array[float] = [600.0, 1800.0, 4500.0, 10000.0]
const RATE := 11025

var weather: Weather
var mode := 0
## 今の光の強さ (雨粒を照らすのにも使う)
var flash := 0.0
## 鳴るのを待っている雷鳴: {t: あと何秒, dist, dir, key}
var pending: Array[Dictionary] = []
## 乗っている飛行機に落ちた
signal struck

var _rng := RandomNumberGenerator.new()
var _scan_t := 0.0
var _storms: Array = []
## 「雷雨」を手で選んだときは、待たせずに最初の 1 回を光らせる [s]
var _soon := 0.0
var _t := INF
var _pulses: Array = []     # [時刻, 強さ, 消える速さ (時定数)]
var _light := 0.0
var _glow := 0.0
var _dir := Vector3.UP
var _bolt_gain := 0.0
var _dome: MeshInstance3D
var _bolt: MeshInstance3D
var _dome_mat: ShaderMaterial
var _bolt_mat: ShaderMaterial

## 飛行機への落雷: 電気の通り道は機体に付いて動く (本物も、飛びながら機体の上を後ろへ流れる)
var _ride: Node3D
var _ride_from := Basis.IDENTITY
var _hit_gap := 0.0
## 落雷の音は 60 m の近さで聞く雷鳴
const HIT_R := 60.0
const HIT_KEY := "hit"

static var _bank := {}      # "段/番号" → AudioStreamWAV
static var _tasks := {}     # "段/番号" → 作っている処理の番号


func _ready() -> void:
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	mode = clampi(int(cfg.get_value("weather", "lightning", 0)), 0, MODES.size() - 1)
	_dome_mat = ShaderMaterial.new()
	_dome_mat.shader = preload("res://sim/env/lightning_sky.gdshader")
	_dome_mat.render_priority = -98
	_bolt_mat = ShaderMaterial.new()
	_bolt_mat.shader = preload("res://sim/env/lightning_bolt.gdshader")
	_bolt_mat.render_priority = -97
	var s := SphereMesh.new()
	s.radius = 1.0
	s.height = 2.0
	s.radial_segments = 24
	s.rings = 12
	weather.preset_chosen.connect(func():
		_soon = 5.0 if weather.preset == RainField.THUNDERSTORM else 0.0
		_scan_t = 0.0)
	_dome = _instance(s, _dome_mat)
	_bolt = _instance(null, _bolt_mat)
	_bolt.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _instance(m: Mesh, mat: Material) -> MeshInstance3D:
	var i := MeshInstance3D.new()
	i.mesh = m
	i.material_override = mat
	i.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	i.custom_aabb = AABB(Vector3.ONE * -1.0e6, Vector3.ONE * 2.0e6)
	i.top_level = true
	i.visible = false
	add_child(i)
	return i


func _exit_tree() -> void:
	for k in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[k])
	_tasks.clear()


func next_mode() -> void:
	mode = (mode + 1) % MODES.size()
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("weather", "lightning", mode)
	cfg.save(GraphicsQuality.SETTINGS_PATH)
	if mode == 2:
		pending.clear()


## 雨の強さ [mm/h] → 1 分あたりの落雷・雲放電の数
static func per_minute(mmh: float) -> float:
	return clampf((mmh - 20.0) / 10.0, 0.0, 8.0)


func _process(delta: float) -> void:
	_update_flash(delta)
	_update_thunder(delta)
	if mode == 2:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var here := Vector2(cam.global_position.x, cam.global_position.z)
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 2.0
		_storms = weather.field.storms(here, SEE)
		# 遠くの雷は見えにくいので、近い雲を優先して光らせる
		for s in _storms:
			s.append(per_minute(s[2]) / (1.0 + pow(here.distance_to(s[0]) / 15000.0, 2.0)))
	_hit_gap -= delta
	if _storms.is_empty():
		return
	var plane: Airplane = null
	if weather.get_viewer.is_valid():
		plane = weather.get_viewer.call() as Airplane
	if plane and not plane.on_ground and not plane.wrecked and not plane.in_water:
		var k := hits_per_minute(_storms, plane.global_position)
		if k > 0.0:
			_prepare(HIT_KEY, HIT_R)
			if _hit_gap <= 0.0 and _rng.randf() < k * delta / 60.0:
				hit(plane)
				return
	var total := 0.0
	for s in _storms:
		total += s[3]
	# 前の光が消えてから次へ
	if _t < INF:
		return
	if _soon > 0.0 and total > 0.0:
		_soon -= delta
		if _soon > 0.0:
			return
	elif _rng.randf() >= minf(total, 12.0) * delta / 60.0:
		return
	var pick := _rng.randf() * total
	for s in _storms:
		pick -= s[3]
		if pick <= 0.0:
			var a := _rng.randf() * TAU
			var p: Vector2 = s[0] + Vector2.from_angle(a) * s[1] * sqrt(_rng.randf())
			# 船のすぐそばには落とさない
			var d := p - here
			if d.length() < 350.0:
				p = here + (d.normalized() if d.length() > 1.0 else Vector2.RIGHT) * 350.0
			strike(p, _rng.randf() < 0.45)
			return


## 雷雲の中や近くを飛ぶ機体に、1 分あたり何回落ちるか。盛んな雲の真ん中で最大 1.5 回、端や雲の頂の上では 0 に近づく
static func hits_per_minute(storms: Array, p: Vector3) -> float:
	var k := 0.0
	for s in storms:
		var d: float = Vector2(p.x, p.z).distance_to(s[0]) / (1.3 * s[1] + 1500.0)
		k = maxf(k, 0.4 * per_minute(s[2]) * exp(-d * d))
	k = minf(k, 1.5) * (1.0 - smoothstep(11000.0, 14000.0, p.y))
	return k if k > 0.03 else 0.0


## 飛行機に落ちる。機体の端から入り、反対の端から抜けて下へ続く。本物の旅客機と同じく外板を流れて抜けるだけで、
## 被害は無い (軽く揺れて、計器がまたたく)
func hit(plane: Airplane) -> void:
	_hit_gap = 15.0
	var s := plane.spec
	var ends: Array[Vector3] = [Vector3(0, 0, -0.45 * s.length), Vector3(0, 0, 0.45 * s.length), Vector3(-0.48 * s.span, 0, 0), Vector3(0.48 * s.span, 0, 0)]
	var i := _rng.randi() % 4
	var xf := plane.global_transform.orthonormalized()
	_bolt.mesh = hit_mesh(xf.basis * ends[i], xf.basis * ends[i ^ 1], _rng)
	_ride = plane
	_ride_from = xf.basis
	_follow()
	_bolt_mat.set_shader_parameter("u_core", clampf(0.006 * maxf(s.length, s.span), 0.06, 0.3))
	_bolt_gain = 1.0
	_light = 1.0
	_glow = 1.0
	_dir = Vector3(_rng.randf_range(-0.5, 0.5), 1.0, _rng.randf_range(-0.5, 0.5)).normalized()
	_t = 0.0
	_pulses = pulses(true, _rng) if mode == 0 else []
	_set_dome(1.2)
	_prepare(HIT_KEY, HIT_R)
	pending.append({"t": 0.0, "dist": HIT_R, "dir": _dir, "key": HIT_KEY})
	# 衝撃: 数度ゆらぐだけ
	plane.angular_velocity += xf.basis * Vector3(_rng.randf_range(-0.03, 0.03), _rng.randf_range(-0.03, 0.03), 0.35 * (1.0 if _rng.randf() < 0.5 else -1.0))
	struck.emit()


func _follow() -> void:
	if not is_instance_valid(_ride):
		_ride = null
		_bolt_gain = 0.0
		return
	var xf := _ride.get_global_transform_interpolated()
	_bolt.global_transform = Transform3D(xf.basis.orthonormalized() * _ride_from.inverse(), xf.origin)


func _set_dome(size: float) -> void:
	_dome_mat.set_shader_parameter("u_dir", _dir)
	_dome_mat.set_shader_parameter("u_size", size)
	_dome_mat.set_shader_parameter("u_seed", _rng.randf() * 100.0)
	_dome_mat.set_shader_parameter("u_cloud", weather.cloud if _ride == null else 1.0)
	# 雲の高さより上では、下の雲も光る
	_dome_mat.set_shader_parameter("u_below", _ride != null or weather.sky.altitude > SkyTime.CLOUD_BASE)


## 点 p (x, z) で光らせる。ground = 地面・海へ落ちる (false なら雲の中だけが光る)
func strike(p: Vector2, ground: bool) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var o := cam.global_position
	var d := p.distance_to(Vector2(o.x, o.z))
	# 雨や霧の中では、光は何度も散らばりながら届く (拡散透過 1/(1 + 0.75(1-g)τ)、τ = 3.9 d/視程、g = 0.85)。
	# 稲妻の線そのものは見えなくても、まわり全体が明るくなる
	var clear := 1.0 / (1.0 + 0.44 * d / maxf(weather.visibility, 100.0))
	_light = clear / (1.0 + pow(d / 3000.0, 2.0)) * (1.0 if ground else 0.6)
	_glow = clear / (1.0 + pow(d / 12000.0, 1.5))
	_dir = Vector3(p.x - o.x, (1500.0 if ground else 4000.0) - o.y, p.y - o.z).normalized()
	_ride = null
	_t = 0.0
	_pulses = pulses(ground, _rng) if mode == 0 else []
	# 雲の層の上からは、雲の下へ落ちる稲妻は見えない
	var show_bolt := ground and d < BOLT_SEE and not (weather.cloud > 0.6 and o.y > SkyTime.CLOUD_BASE)
	_bolt_gain = exp(-2.0 * d / maxf(weather.visibility, 100.0)) if show_bolt else 0.0
	if show_bolt:
		_bolt.mesh = bolt_mesh(_rng)
		_bolt.global_transform = Transform3D(Basis.IDENTITY, Vector3(p.x, 0.0, p.y))
		_bolt_mat.set_shader_parameter("u_core", 1.6)
	# 遠い雷ほど、光る雲は小さく見える
	_set_dome(clampf(5000.0 / maxf(d, 1.0), 0.12, 1.2))
	# 雷鳴 (放電路の高さは、落雷なら地面〜1.5 km、雲の中なら 4 km ほど)
	var r := Vector2(d, maxf(o.y - 1500.0, 0.0) if ground else 4000.0 - o.y).length()
	r = maxf(r, 350.0)
	if r < HEAR and weather.sound_on:
		var c := distance_class(r)
		var key := "%d/%d" % [c, _rng.randi() % (1 if OS.has_feature("web") else 3)]
		_prepare(key, CLASSES[c])
		pending.append({"t": r / SOUND, "dist": r, "dir": _dir, "key": key})


## 落雷は 1〜4 回つづけて流れてちらつき、雲の中の放電はぼんやり何度か光る。[時刻, 強さ, 時定数]
static func pulses(ground: bool, rng: RandomNumberGenerator) -> Array:
	var out := []
	var t := 0.0
	for i in rng.randi_range(1, 4) if ground else rng.randi_range(2, 5):
		out.append([t, (1.0 if i == 0 else rng.randf_range(0.4, 0.9)) if ground else rng.randf_range(0.4, 1.0), 0.05 if ground else 0.09])
		t += rng.randf_range(0.05, 0.12) if ground else rng.randf_range(0.08, 0.2)
	out.append([0.0, 0.25, 0.25])   # 流れつづける弱い電流
	return out


static func pulse_at(list: Array, t: float) -> float:
	var f := 0.0
	for p in list:
		if t >= p[0]:
			f = maxf(f, p[1] * exp(-(t - p[0]) / p[2]))
	return f


func _update_flash(delta: float) -> void:
	if _t == INF:
		return
	var f := pulse_at(_pulses, _t)
	if _pulses.is_empty():
		# 弱い光: ちらつかせず、ゆっくり 1 回だけ
		f = 0.25 * smoothstep(0.0, 0.25, _t) * exp(-maxf(_t - 0.25, 0.0) / 0.3)
	_t += delta
	if _t > 0.3 and f < 0.01 or _t > 2.5 or mode == 2:
		_t = INF
		flash = 0.0
		_ride = null
		_dome.visible = false
		_bolt.visible = false
		weather.sky.end_flash()
		weather.ocean.set_lighting(weather.sky.light_dir, weather.sky.light_color)
		return
	var cam := get_viewport().get_camera_3d()
	var under := cam != null and cam.global_position.y < -0.5
	if _ride:
		_follow()
	flash = f * _light
	_dome.visible = not under
	_bolt.visible = _bolt_gain > 0.01 and not under
	_dome_mat.set_shader_parameter("u_glow", f * _glow)
	_dome_mat.set_shader_parameter("u_wide", flash)
	_bolt_mat.set_shader_parameter("u_gain", f * _bolt_gain)
	weather.sky.flash(_dir, flash)
	if weather.sky.flash_lit:
		var c := SkyTime.FLASH_COLOR * weather.sky.sun.light_energy
		weather.ocean.set_lighting(_dir, c)


## 稲妻の形: 雲の底から地面まで、折れ曲がりを細かく足していく (中点をずらす方法)。枝分かれは下向き
static func bolt_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var top := rng.randf_range(900.0, 1500.0)
	var lean := Vector3(rng.randf_range(-500.0, 500.0), top, rng.randf_range(-500.0, 500.0))
	var main := _zigzag(lean, Vector3.ZERO, 0.13, 6, rng)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	var add := func(pts: PackedVector3Array, w: float, taper: bool) -> void:
		for i in pts.size():
			var tan := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
			var b := w * ((1.0 - float(i) / pts.size()) if taper else 1.0)
			# 雲の底へ入る所はぼかす
			b *= 1.0 - smoothstep(top * 0.7, top, pts[i].y)
			for sd in [-1.0, 1.0]:
				v.append(pts[i])
				n.append(tan)
				uv.append(Vector2(sd, 0.0))
				col.append(Color(b, 0, 0))
			if i > 0:
				var k := v.size()
				idx.append_array(PackedInt32Array([k - 4, k - 3, k - 2, k - 3, k - 1, k - 2]))
	add.call(main, 1.0, false)
	for i in rng.randi_range(4, 9):
		var at := rng.randi_range(4, main.size() * 3 / 4)
		var p := main[at]
		var len := p.y * rng.randf_range(0.2, 0.6)
		var a := rng.randf() * TAU
		var q := p + Vector3(cos(a) * 0.7, -rng.randf_range(0.5, 1.0), sin(a) * 0.7) * len
		q.y = maxf(q.y, 20.0)
		add.call(_zigzag(p, q, 0.13, 4, rng), rng.randf_range(0.2, 0.45), true)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## 飛行機を通り抜ける稲妻。a = 入る所、b = 抜ける所 (機体の中心から [m]、向きは世界)
static func hit_mesh(a: Vector3, b: Vector3, rng: RandomNumberGenerator) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	# w = 明るさ、end = 終わりへ向けて消す
	var add := func(pts: PackedVector3Array, w: float, end: bool) -> void:
		for i in pts.size():
			var tan := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
			var f := w * (1.0 - smoothstep(0.5, 1.0, float(i) / (pts.size() - 1)) if end else 1.0)
			for sd in [-1.0, 1.0]:
				v.append(pts[i])
				n.append(tan)
				uv.append(Vector2(sd, 0.0))
				col.append(Color(f, 0, 0))
			if i > 0:
				var k := v.size()
				idx.append_array(PackedInt32Array([k - 4, k - 3, k - 2, k - 3, k - 1, k - 2]))
	var size := a.distance_to(b)
	for e in [[a, 1.0], [b, -1.0]]:
		var p: Vector3 = e[0]
		var out := p.normalized()
		# 機体を離れる所は外へ、その先は上下へ長く伸びる
		var q := p + out * size * 0.5 + Vector3(0, e[1] * size * 0.5, 0)
		var far := q + Vector3(rng.randf_range(-400.0, 400.0), e[1] * rng.randf_range(900.0, 1300.0), rng.randf_range(-400.0, 400.0)) + out * 200.0
		var path := _zigzag(p, q, 0.13, 4, rng)
		path.append_array(_zigzag(q, far, 0.13, 8, rng).slice(1))
		add.call(path, 1.0, true)
		for i in rng.randi_range(2, 4):
			var at := path[rng.randi_range(8, 60)]
			var dir := Vector3(rng.randfn(), e[1] * rng.randf_range(0.3, 1.5), rng.randfn()).normalized()
			add.call(_zigzag(at, at + dir * rng.randf_range(2.0, 8.0) * size, 0.14, 5, rng), rng.randf_range(0.15, 0.4), true)
	# 機体の表面を走る細い放電
	for i in 3:
		var off := Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * size * 0.05
		var mid := (a + b) * 0.5 + off + Vector3(0, size * 0.06, 0)
		var arc := _zigzag(a, mid, 0.1, 3, rng)
		arc.append_array(_zigzag(mid, b, 0.1, 3, rng).slice(1))
		add.call(arc, 0.3, false)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


static func _zigzag(a: Vector3, b: Vector3, amp: float, levels: int, rng: RandomNumberGenerator) -> PackedVector3Array:
	var pts := PackedVector3Array([a, b])
	for l in levels:
		var out := PackedVector3Array()
		for i in pts.size() - 1:
			var d := pts[i].distance_to(pts[i + 1]) * amp
			out.append(pts[i])
			out.append((pts[i] + pts[i + 1]) * 0.5 + Vector3(rng.randfn(), rng.randfn() * 0.4, rng.randfn()) * d)
		out.append(pts[pts.size() - 1])
		pts = out
	return pts


# --- 雷鳴 -----------------------------------------------------------------

static func distance_class(r: float) -> int:
	var best := 0
	for i in CLASSES.size():
		if absf(log(r / CLASSES[i])) < absf(log(r / CLASSES[best])):
			best = i
	return best


## 距離による大きさ (900 m より近ければ最大。20 km で聞こえなくなる)
static func loudness(r: float) -> float:
	return 0.85 * minf(1.0, pow(900.0 / maxf(r, 1.0), 0.75)) * (1.0 - smoothstep(0.7 * HEAR, HEAR, r))


func _prepare(key: String, r: float) -> void:
	if _bank.has(key) or _tasks.has(key):
		return
	var sd := hash(key)
	_tasks[key] = WorkerThreadPool.add_task(func():
		var w := thunder(r, sd)
		(func(): _bank[key] = w).call_deferred(), false, "thunder")


func _update_thunder(delta: float) -> void:
	for k in _tasks.keys():
		if WorkerThreadPool.is_task_completed(_tasks[k]):
			WorkerThreadPool.wait_for_task_completion(_tasks[k])
			_tasks.erase(k)
	for i in range(pending.size() - 1, -1, -1):
		var p := pending[i]
		p["t"] -= delta
		if p["t"] > 0.0 or not _bank.has(p["key"]):
			continue
		pending.remove_at(i)
		if not weather.sound_on:
			continue
		var cam := get_viewport().get_camera_3d()
		var s := AudioStreamPlayer3D.new()
		s.stream = _bank[p["key"]]
		s.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		s.attenuation_filter_cutoff_hz = 20500.0
		# 遠い雷鳴は四方の空から響くので、向きは弱く
		s.panning_strength = lerpf(0.8, 0.3, clampf(p["dist"] / 8000.0, 0.0, 1.0))
		s.volume_db = linear_to_db(loudness(p["dist"]))
		s.pitch_scale = _rng.randf_range(0.9, 1.08)
		s.finished.connect(s.queue_free)
		if cam:
			cam.add_child(s)
			s.position = cam.global_basis.inverse() * (p["dir"] as Vector3) * 50.0
		else:
			add_child(s)
		s.play()


## 距離 r [m] で聞く雷鳴。長さ数 km の放電路を約 600 の短い部分に分け、それぞれの衝撃波 (N 字形の波) が
## 距離 ÷ 音速 だけ遅れて届くのを足し合わせる。近いと「バリバリ、ドーン」、遠いと高い音が空気に吸われて「ゴロゴロ」になる
static func thunder(r: float, sd: int) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = sd
	# 地面から雲の中 (約 4 km) へ昇り、そこから雲の中を横へ数 km 伸びる
	var path := PackedVector3Array()
	path.append_array(_zigzag(Vector3(r, 0, 0), Vector3(r + rng.randf_range(-0.3, 0.6) * 1500.0, 3800.0, rng.randf_range(-900.0, 900.0)), 0.17, 8, rng))
	var e := path[path.size() - 1]
	var a := rng.randf_range(-1.2, 1.2)
	path.append_array(_zigzag(e, e + Vector3(cos(a), 0.1, sin(a)) * rng.randf_range(2000.0, 3500.0), 0.17, 8, rng))
	var near := INF
	var far := 0.0
	for p in path:
		near = minf(near, p.length())
		far = maxf(far, p.length())
	var n := int(RATE * ((far - near) / SOUND + 2.5))
	var d := PackedFloat32Array()
	d.resize(n)
	for i in path.size() - 1:
		var m := (path[i] + path[i + 1]) * 0.5
		var seg := path[i + 1] - path[i]
		var l := m.length()
		# 衝撃波は放電路に直角な向きへ強く出る
		var side := 1.0 - absf(seg.normalized().dot(m / l))
		var amp := seg.length() * (0.15 + side) * near / l * rng.randf_range(0.3, 1.0)
		var w := int(RATE * rng.randf_range(0.004, 0.016))
		var at := int((l - near) / SOUND * RATE) + 40
		for j in w:
			d[at + j] += amp * (1.0 - 2.0 * j / w)
	# 空気に吸われる高い音 (2 段の低域通過)
	var al := 1.0 - exp(-TAU * clampf(2.2e6 / r, 160.0, 4000.0) / RATE)
	var y1 := 0.0
	var y2 := 0.0
	var peak := 0.0001
	# 雲や海面で散らばって遅れて届く分
	var d1 := int(0.19 * RATE)
	var d2 := int(0.43 * RATE)
	for i in n:
		y1 += al * (d[i] - y1)
		y2 += al * (y1 - y2)
		var s := y2
		if i >= d1:
			s += 0.42 * d[i - d1]
		if i >= d2:
			s += 0.3 * d[i - d2]
		d[i] = s
		peak = maxf(peak, absf(s))
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	var tail := int(1.2 * RATE)
	# 少しひずませて倍音を足す (小さなスピーカーでは低い音だけだと聞こえない)
	var g := 2.6 / peak
	for i in n:
		var s := tanh(d[i] * g) * minf(1.0, float(n - i) / tail)
		bytes.encode_s16(i * 2, int(s * 31000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = bytes
	return w


func geo_rebase(sh: Geo.Shift) -> void:
	_storms.clear()
	_scan_t = 0.0
	if _bolt.visible:
		_bolt.global_position = sh.v3(_bolt.global_position)
