class_name Underwater
extends Node3D
## 水中の見え方。カメラが海面の下に入っている間だけ働き、出れば元の空・光に戻す (水の上では何も描かず、負荷も無い)。
##
## - 水の色と霞み: 空のシェーダーを「水の中の明るさ」(上ほど明るく下ほど暗い) に切り替え、霧をその色にする。
##   画面全体の後処理を使わないので、OpenGL・Web・スマホでも同じように動く
## - 深さ: 光は深いほど弱まり、赤・緑・青の順に消える (ランベルト・ベールの式)
## - 水面の裏側: 真上の約 97° の円の中に空が見え (スネルの窓)、外は全反射で水の色 (ocean.gdshader)
## - 光の筋、船体と海底に映る光の網目、漂う粒、海底

signal message(text: String)

var ocean: Ocean
var sky: SkyTime
var terrain: Terrain
var weather: Weather
var waterway: Waterway
var cam: OrbitCamera
var get_ship: Callable
## 描く量 0〜2 (画質の「海面」)
var quality := 1
## 乗っている宇宙船の長さ [m] (0 = 乗っていない)
var craft_len := 0.0

## 水の澄み具合。視程 [m] (0 = 自動)。実際の海は港で数 m〜十数 m、沖の澄んだ海で 50〜80 m
const CLARITY_NAMES: Array[String] = ["自動 (場所と船の大きさ)", "濁っている (10 m)", "ふつう (30 m)", "澄んでいる (70 m)", "実物より澄んだ水 (500 m)"]
const CLARITY_VIS: Array[float] = [0.0, 10.0, 30.0, 70.0, 500.0]
static var clarity := 0

## 港や岸の近く (緑がかる) と、沖の澄んだ海 (青) の、散乱光の色と 1 m あたりの弱まり
const COL_COAST := Vector3(0.028, 0.115, 0.115)
const COL_CLEAR := Vector3(0.006, 0.095, 0.21)
const KD_COAST := Vector3(0.42, 0.1, 0.12)
const KD_CLEAR := Vector3(0.28, 0.045, 0.026)
const WATER_N := 1.333

var active := false
## 今の視程 [m] と目の深さ [m]
var visibility := 30.0
var depth := 0.0
var _clear := 0.5       # 0 = 岸近くの水, 1 = 沖の水
var _time := 0.0
var _hinted := false
var _built_q := -1
var _mats: Array[ShaderMaterial] = []
var _overlay: ShaderMaterial
var _snow: MeshInstance3D
var _shafts: MeshInstance3D
var _bed: MeshInstance3D
var _bed_mat: ShaderMaterial
var _overlaid: Array[GeometryInstance3D] = []
var _overlay_ship: Node
var _sky_sent := PackedFloat32Array()
var _lowpass: AudioEffectLowPassFilter

## 海底の網 (BED_N 四方の目)。height_at は 1 点ずつ調べるので、何コマかに分けて作る
const BED_N := 40
const BED_PER_FRAME := 170
var _bed_h := PackedFloat32Array()
var _bed_i := -1
var _bed_at := Vector3.INF
var _bed_half := 0.0
var _bed_wait := 0.0


func _ready() -> void:
	# カメラ・天気・時刻が動いた後に、その値へ上書きする
	process_priority = 100
	var cfg := ConfigFile.new()
	if cfg.load(GraphicsQuality.SETTINGS_PATH) == OK:
		clarity = clampi(int(cfg.get_value("sky", "water_clarity", 0)), 0, CLARITY_VIS.size() - 1)


static func next_clarity() -> void:
	clarity = (clarity + 1) % CLARITY_VIS.size()
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("sky", "water_clarity", clarity)
	cfg.save(GraphicsQuality.SETTINGS_PATH)


## 深さ d [m] まで届く光の割合 (赤, 緑, 青)
static func transmission(kd: Vector3, d: float) -> Vector3:
	d = maxf(d, 0.0)
	return Vector3(exp(-kd.x * d), exp(-kd.y * d), exp(-kd.z * d))


## 空気中で dir の向きにある太陽が、水中から見える向き (スネルの法則。水平に近い太陽も 48.6° までしか傾かない)
static func refracted_up(dir: Vector3) -> Vector3:
	var h := Vector2(dir.x, dir.z) / WATER_N
	return Vector3(h.x, sqrt(maxf(1.0 - h.length_squared(), 0.0)), h.y)


## 視程 [m]: 水の澄み具合の設定と、岸近く (0) 〜沖 (1) から。
## 自動では、大きな船も外から見て形が分かるよう、視程を船の長さの 3 倍以上にする (実物より澄んだ水になる)
static func visibility_for(setting: int, clear: float, ship_len := 0.0) -> float:
	var v := CLARITY_VIS[setting]
	return v if v > 0.0 else maxf(lerpf(40.0, 75.0, clear), 3.0 * ship_len)


func _process(delta: float) -> void:
	var c := get_viewport().get_camera_3d()
	if c == null or c.projection == Camera3D.PROJECTION_ORTHOGONAL or get_viewport().disable_3d:
		_set_active(false)
		return
	if c == cam:
		_keep_above_bed()
	var p := c.global_position
	var under := false
	if p.y < ocean.max_height() + 1.0:
		var h := ocean.signed_height(p)
		# 波が目の前を上下しても細かく切り替わらないよう、わずかに幅を持たせる
		under = h < (0.03 if active else -0.03) and not _inside_ship(p)
		depth = maxf(-h, 0.0)
	_set_active(under)
	if active:
		_time += delta
		_update(c, delta)


## 船の中 (甲板より下の、船倉や発令所などに置いた視点) は、水面より低くても水の中ではない。
## 船橋や甲板の上の視点は、船が潜ったり沈んだりして水面より下へ来れば水の中。沈んだ船は中も水浸し
func _inside_ship(p: Vector3) -> bool:
	var s: Ship = get_ship.call()
	if s == null or not cam.bridge or cam.eye_level or cam.scope or s.flooding.sunk:
		return false
	var q := s.to_local(p)
	return absf(q.x) < 0.5 * s.hull_beam and absf(q.z) < 0.5 * s.hull_length \
		and q.y > -s.hull_depth and q.y < s.hull_freeboard


## 外からの視点を、海底より下へ潜らせない
func _keep_above_bed() -> void:
	if cam.bridge or cam.target == null or cam.global_position.y > 0.0:
		return
	var f := _floor_at(cam.global_position)
	if f > -1.5 or cam.global_position.y > f + 0.8:
		return
	cam.global_position.y = f + 0.8
	var to := cam.target.get_global_transform_interpolated().origin + cam.pan
	if to.distance_squared_to(cam.global_position) > 0.01 and absf((to - cam.global_position).normalized().y) < 0.999:
		cam.look_at(to, Vector3.UP)


## 海底の高さ [m]。陸は水面の少し上まで、分からない所は深い海とみなす
func _floor_at(p: Vector3) -> float:
	var h := terrain.height_at(p)
	if not is_nan(h) and h > 0.0:
		return minf(h, 3.0)
	if waterway != null and is_finite(waterway.depth):
		return -waterway.depth
	if is_nan(h):
		return -500.0
	if h > -1.0:
		return -500.0 if is_nan(terrain.bathy.elevation_at(p)) else -1.5
	return h


func _set_active(on: bool) -> void:
	if on == active:
		return
	active = on
	weather.submerged = on
	sky.night_view.visible = not on   # 星とオーロラは水面の向こう
	_mute(on)
	if on:
		_sky_sent.clear()
		_ensure_nodes()
		_bed_at = Vector3.INF
		_bed_i = -1  # 作りかけで水から出たとき、次に潜ってから続きを作らない
		_clear = _clear_target()
		if not _hinted:
			_hinted = true
			message.emit("水中です。水の澄み具合は「メニュー」の「天候・海…」で変えられます")
	else:
		_set_overlay(null)
		sky.sky_material.set_shader_parameter("uw_on", false)
		sky.environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		sky.environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
		sky.set_hour(sky.hour)
		ocean.set_underwater({})
	for n: MeshInstance3D in [_snow, _shafts, _bed]:
		if n:
			n.visible = on


## 水中では高い音が届かず、こもって聞こえる
func _mute(on: bool) -> void:
	if _lowpass == null:
		if not on:
			return
		_lowpass = AudioEffectLowPassFilter.new()
		_lowpass.cutoff_hz = 550.0
		AudioServer.add_bus_effect(0, _lowpass)
	for i in AudioServer.get_bus_effect_count(0):
		if AudioServer.get_bus_effect(0, i) == _lowpass:
			AudioServer.set_bus_effect_enabled(0, i, on)


func _exit_tree() -> void:
	_mute(false)


func _clear_target() -> float:
	if clarity == 1:
		return 0.0
	if clarity >= 3:
		return 1.0
	# 海底が深い所ほど沖の澄んだ水とみなす。深さが分からなければ中間
	var f := _floor_at(get_viewport().get_camera_3d().global_position)
	return 0.5 if f <= -499.0 else smoothstep(15.0, 250.0, -f)


func _update(c: Camera3D, delta: float) -> void:
	_clear = move_toward(_clear, _clear_target(), delta * 0.3)
	var own: Ship = get_ship.call()
	visibility = visibility_for(clarity, _clear, maxf(own.hull_length if own else 0.0, craft_len))
	# 実物より澄ませた分は、深さ方向の弱まりも緩める
	var real := lerpf(40.0, 75.0, _clear)
	var kd := KD_COAST.lerp(KD_CLEAR, _clear) * clampf(real / visibility, 0.35, 1.0)
	var t := transmission(kd, depth)
	# 水面を通って入る光 (太陽・月 + 空)
	var l := sky.light_color
	var ld := sky.light_dir
	var up := maxf(ld.y, 0.0)
	var direct := Vector3(l.r, l.g, l.b) * (1.0 - pow(1.0 - up, 5.0))
	var zen := Vector3(sky.zenith_color.r, sky.zenith_color.g, sky.zenith_color.b)
	var hor := Vector3(sky.horizon_color.r, sky.horizon_color.g, sky.horizon_color.b)
	var e := direct * up + (zen + hor) * 0.5
	var side := COL_COAST.lerp(COL_CLEAR, _clear) * e * t
	var sun_c := direct * t
	var sun := refracted_up(ld)
	var beam := 3.912 / visibility
	# 深い所ほど暗くなるが、目が慣れる分だけ露出を上げる
	var expo := sky.exposure * minf(lerpf(1.25, 0.9, sky.night) / sqrt(maxf(t.z, t.y)), 3.0)
	var pr := {
		"uw_side": side,
		"uw_up": side * 2.6 + e * t * 0.03,
		"uw_down": side * transmission(kd, 9.0) * 0.45,
		"uw_sun": sun,
		"uw_sun_c": sun_c,
		"uw_kd": kd,
		"uw_beam": beam,
		"uw_gl": expo if GraphicsQuality.is_compat() else 0.0,
	}
	for m in _mats:
		for k: String in pr:
			m.set_shader_parameter(k, pr[k])
		m.set_shader_parameter("uw_time", _time)
	_send_sky(pr)
	var o := pr.duplicate()
	o["u_air_zenith"] = zen
	o["u_air_horizon"] = hor
	ocean.set_underwater(o)

	var env := sky.environment
	env.fog_density = beam
	env.fog_sky_affect = 0.0
	env.fog_light_color = Color(side.x, side.y, side.z).linear_to_srgb()  # Godot は sRGB とみなして直す
	# 水平に見た水の色でそろえる (空の地図の色を使うと、作り直しが遅れる間、水平線に色の段が見える)
	env.fog_aerial_perspective = 0.0
	env.tonemap_exposure = expo
	var m3 := maxf(sun_c.x, maxf(sun_c.y, sun_c.z))
	sky.sun.light_energy = m3 * 1.2
	if m3 > 1e-5:
		sky.sun.light_color = (Color(sun_c.x, sun_c.y, sun_c.z) / m3).linear_to_srgb()
		sky.sun.look_at_from_position(Vector3.ZERO, -sun, Vector3.UP if absf(sun.y) < 0.99 else Vector3.FORWARD)
	# まわりから船を照らす光は空の地図ではなく水の色にする (出入りした瞬間に切り替わる)
	var amb := (pr["uw_up"] + side * 4.0 + pr["uw_down"]) / 6.0 as Vector3
	var ma := maxf(amb.x, maxf(amb.y, amb.z))
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.ambient_light_energy = ma
	if ma > 1e-6:
		env.ambient_light_color = (Color(amb.x, amb.y, amb.z) / ma).linear_to_srgb()
	# 見えない遠くは描かない
	c.near = minf(c.near, 0.2)
	c.far = maxf(visibility * 2.2, 60.0)
	_shafts.visible = m3 > 0.12
	(_shafts.material_override as ShaderMaterial).set_shader_parameter("u_reach", minf(visibility, 90.0))
	if quality > 0 and m3 > 0.12 and depth < 60.0:
		_set_overlay(own)
	else:
		_set_overlay(null)
	_update_bed(c.global_position, delta)


## 空の地図の作り直し (中身は同じでも GPU を使う) が毎コマ起きないよう、見て分かるほど変わったときだけ送る
func _send_sky(pr: Dictionary) -> void:
	var v := PackedFloat32Array()
	for k: String in ["uw_up", "uw_side", "uw_down", "uw_sun"]:
		var x: Vector3 = pr[k]
		v.append_array([x.x, x.y, x.z])
	var same := _sky_sent.size() == v.size()
	if same:
		for i in v.size():
			if absf(v[i] - _sky_sent[i]) > 0.03 * absf(_sky_sent[i]) + 1e-5:
				same = false
				break
	if same:
		return
	_sky_sent = v
	for k: String in ["uw_up", "uw_side", "uw_down", "uw_sun"]:
		sky.sky_material.set_shader_parameter(k, pr[k])
	sky.sky_material.set_shader_parameter("uw_gl", pr["uw_gl"])
	sky.sky_material.set_shader_parameter("uw_on", true)


## 水中の光の値 (uw_*) を使うほかの材質 (スクリューの泡など) にも、毎コマ同じ値を入れる
func add_material(m: ShaderMaterial) -> void:
	_mats.append(m)


func _mat(path: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(path)
	_mats.append(m)
	return m


func _ensure_nodes() -> void:
	if _overlay == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_CELLULAR
		n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
		n.frequency = 0.03
		n.fractal_type = FastNoiseLite.FRACTAL_NONE
		n.domain_warp_enabled = true
		n.domain_warp_amplitude = 18.0
		n.domain_warp_frequency = 0.02
		var ramp := Gradient.new()
		ramp.offsets = PackedFloat32Array([0.0, 0.12, 0.4, 1.0])
		ramp.colors = PackedColorArray([Color.WHITE, Color(0.55, 0.55, 0.55), Color(0.18, 0.18, 0.18), Color.BLACK])
		var tex := NoiseTexture2D.new()
		tex.width = 256
		tex.height = 256
		tex.seamless = true
		tex.color_ramp = ramp
		tex.noise = n
		_overlay = _mat("res://sim/env/caustic_overlay.gdshader")
		_bed_mat = _mat("res://sim/env/seabed.gdshader")
		_bed_mat.set_shader_parameter("foam_tex", ocean.foam_texture())
		_snow = _add(_mat("res://sim/env/marine_snow.gdshader"))
		_shafts = _add(_mat("res://sim/env/light_shafts.gdshader"))
		_bed = _add(_bed_mat)
		_bed.custom_aabb = AABB()
		for m in _mats:
			m.set_shader_parameter("caustic_tex", tex)
	if _built_q != quality:
		_built_q = quality
		_snow.mesh = _snow_mesh([350, 800, 1400][quality])
		var layers: int = [3, 5, 8][quality]
		_shafts.mesh = _layer_mesh(layers)
		(_shafts.material_override as ShaderMaterial).set_shader_parameter("u_layers", float(layers))


func _add(m: ShaderMaterial) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.top_level = true
	# 頂点はシェーダーがカメラのまわりへ動かすので、箱を大きくしていつも描く
	mi.custom_aabb = AABB(Vector3.ONE * -1.0e5, Vector3.ONE * 2.0e5)
	add_child(mi)
	return mi


static func _quads(at: Callable, n: int) -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in n:
		for c: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			v.append(at.call(i, c))
			uv.append(c)
		for k in [0, 1, 2, 0, 2, 3]:
			idx.append(i * 4 + k)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


static func _snow_mesh(n: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var ps := PackedVector3Array()
	for i in n:
		ps.append(Vector3(rng.randf(), rng.randf(), rng.randf()))
	return _quads(func(i: int, _c: Vector2) -> Vector3: return ps[i], n)


static func _layer_mesh(n: int) -> ArrayMesh:
	return _quads(func(i: int, c: Vector2) -> Vector3: return Vector3(c.x, c.y, i), n)


## 船の材質の上に光の網目を重ねる (null = 外す)。ほかの重ね描きを使っている部品には触らない
func _set_overlay(ship: Node) -> void:
	if ship == _overlay_ship and (ship == null or is_instance_valid(ship)):
		return
	for g in _overlaid:
		if is_instance_valid(g) and g.material_overlay == _overlay:
			g.material_overlay = null
	_overlaid.clear()
	_overlay_ship = ship
	if ship == null:
		return
	for g: GeometryInstance3D in ship.find_children("*", "MeshInstance3D", true, false):
		if g.material_overlay == null and g.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			g.material_overlay = _overlay
			_overlaid.append(g)


func _update_bed(p: Vector3, delta: float) -> void:
	if _bed_i < 0:
		_bed_wait -= delta
		var half := clampf(visibility * 1.7, 40.0, 700.0)
		var moved := Vector2(p.x - _bed_at.x, p.z - _bed_at.z).length()
		# 水深のデータは後から届くので、止まっていても時々作り直す
		if _bed_wait > 0.0 and moved < 0.15 * half and absf(half - _bed_half) < 0.1 * half:
			return
		var cell := 2.0 * half / BED_N
		_bed_at = Vector3(snappedf(p.x, cell), 0.0, snappedf(p.z, cell))
		_bed_half = half
		_bed_h.resize((BED_N + 1) * (BED_N + 1))
		_bed_i = 0
	var step := 2.0 * _bed_half / BED_N
	var end := mini(_bed_i + BED_PER_FRAME, _bed_h.size())
	while _bed_i < end:
		@warning_ignore("integer_division")
		var j := _bed_i / (BED_N + 1)
		var i := _bed_i % (BED_N + 1)
		_bed_h[_bed_i] = _floor_at(_bed_at + Vector3(i * step - _bed_half, 0.0, j * step - _bed_half))
		_bed_i += 1
	if _bed_i >= _bed_h.size():
		_bed_i = -1
		_bed_wait = 4.0
		_bed.mesh = bed_mesh(_bed_h, BED_N, _bed_half)
		_bed.global_position = _bed_at


## 高さの格子 ((n+1)²) から網を作る
static func bed_mesh(h: PackedFloat32Array, n: int, half: float) -> ArrayMesh:
	var w := n + 1
	var step := 2.0 * half / n
	var v := PackedVector3Array()
	var nm := PackedVector3Array()
	var idx := PackedInt32Array()
	for j in w:
		for i in w:
			v.append(Vector3(i * step - half, h[j * w + i], j * step - half))
			var i0 := maxi(i - 1, 0)
			var i1 := mini(i + 1, n)
			var j0 := maxi(j - 1, 0)
			var j1 := mini(j + 1, n)
			nm.append(Vector3((h[j * w + i0] - h[j * w + i1]) / ((i1 - i0) * step), 1.0,
				(h[j0 * w + i] - h[j1 * w + i]) / ((j1 - j0) * step)).normalized())
	for j in n:
		for i in n:
			var a := j * w + i
			idx.append_array([a, a + 1, a + w + 1, a, a + w + 1, a + w])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nm
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## 原点が移った: 海底は作り直す
func geo_rebase(_sh: Geo.Shift) -> void:
	_bed_i = -1
	_bed_at = Vector3.INF
	_bed_wait = 0.0
	if _bed:
		_bed.mesh = null
