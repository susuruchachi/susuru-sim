class_name VehicleLights
extends Node3D
## 読み込んだ3Dモデルの明かり。
## glTF はエリアライトを書き出せないので、Blender では代わりに Empty (名前に「エリア」「Area」「Light」
## 「ライト」「Lamp」を含むもの) を置いておく。Empty の大きさ (スケール) が光る面の縦横、
## いちばん小さい軸の向きが面の法線で、光はその逆向き (エリアライトと同じく -Z / 平面の Empty なら -Y) へ出る。
## 3軸とも同じ大きさの Empty は全方向に光る電球として扱う。
## モデルにもともと入っている光 (KHR_lights_punctual) と、光る材質 (emission) の明るさもまとめて変える。
##
## 古い PC (Intel HD 520, OpenGL) やスマホでは光 1 つごとに物体をもう一度描くので、
## 本物の光の数は画質ごとに上限を決め、大きい光から順に使う。影は付けない。昼は消す。

const LEVELS: Array[float] = [0.0, 0.25, 0.5, 1.0, 2.0, 4.0]
const NAME_KEYS: Array[String] = ["エリア", "area", "light", "ライト", "lamp", "ランプ"]
## 画質 低・中・高 での本物の光の上限
const MAX_LIGHTS: Array[int] = [2, 4, 8]

static var _brightness := -1.0

var _lights: Array[Light3D] = []
var _base_energy: Array[float] = []
var _emissive: Array = []  # [material, 元の emission_energy_multiplier]
var _night := 0.0
var _limit := 4


## ライトの明るさ (1 = モデルどおり)。user://settings.cfg に保存する
static func brightness() -> float:
	if _brightness < 0.0:
		var cfg := ConfigFile.new()
		cfg.load(GraphicsQuality.SETTINGS_PATH)
		_brightness = float(cfg.get_value("lights", "brightness", 1.0))
	return _brightness


static func set_brightness(v: float) -> void:
	_brightness = v
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("lights", "brightness", v)
	cfg.save(GraphicsQuality.SETTINGS_PATH)


## 次の明るさの段階へ
static func next_brightness() -> float:
	var b := brightness()
	var i := 0
	while i < LEVELS.size() and LEVELS[i] <= b + 1e-3:
		i += 1
	set_brightness(LEVELS[i % LEVELS.size()])
	return _brightness


## model を parent (model の親) の中で調べて、光を作る。光が 1 つも無ければ null
static func attach(model: Node3D, parent: Node3D, quality: int) -> VehicleLights:
	var vl := VehicleLights.new()
	vl.name = "VehicleLights"
	var found: Array = []  # [Transform3D (parent 基準), Light3D or null]
	vl._scan(model, model.transform, found, true)
	# 同じ場所に重なった Empty (エリアライトと、その代わりの Empty の両方がある場合など) は 1 つにまとめる
	var cands: Array = []
	for f in found:
		if f[1] != null:
			continue
		var xf: Transform3D = f[0]
		var dup := false
		for c in cands:
			if (c[0] as Transform3D).origin.distance_to(xf.origin) < 0.1 * maxf(c[2], 0.05):
				dup = true
				break
		if dup:
			continue
		var s := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
		var lo := 0 if s.x <= s.y and s.x <= s.z else (1 if s.y <= s.z else 2)
		var a := s[(lo + 1) % 3]
		var b := s[(lo + 2) % 3]
		cands.append([xf, lo, minf(a, b), maxf(a, b)])
	cands.sort_custom(func(p, q): return p[2] * p[3] > q[2] * q[3])
	for c in cands:
		vl._make_light(c[0], c[1], c[2], c[3])
	for f in found:
		if f[1] != null:
			var l: Light3D = f[1]
			l.shadow_enabled = false
			vl._lights.append(l)
			vl._base_energy.append(l.light_energy)
	if vl._lights.is_empty() and vl._emissive.is_empty():
		vl.free()
		return null
	parent.add_child(vl)
	vl._limit = MAX_LIGHTS[clampi(quality, 0, 2)]
	vl._apply()
	return vl


func _scan(n: Node, xf: Transform3D, out: Array, is_root: bool) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh:
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i) as BaseMaterial3D
				if m and m.emission_enabled and not _emissive.any(func(e): return e[0] == m):
					_emissive.append([m, m.emission_energy_multiplier])
	elif n is Light3D:
		out.append([xf, n])
	elif n.get_class() == "Node3D" and not is_root and n.get_child_count() == 0:
		var nm := String(n.name).to_lower()
		for k in NAME_KEYS:
			if nm.contains(k):
				out.append([xf, null])
				break
	for c in n.get_children():
		if c is Node3D:
			_scan(c, xf * (c as Node3D).transform, out, false)


func _make_light(xf: Transform3D, lo: int, a: float, b: float) -> void:
	var s := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
	var l: Light3D
	var size := sqrt(a * b)
	if s[lo] > 0.9 * a:
		# 3軸ともほぼ同じ大きさ → 電球
		var o := OmniLight3D.new()
		o.omni_range = maxf(4.0 * size, 3.0)
		l = o
		l.position = xf.origin
	else:
		var sp := SpotLight3D.new()
		sp.spot_angle = 80.0
		sp.spot_angle_attenuation = 0.6
		sp.spot_range = maxf(2.5 * b, 3.0)
		l = sp
		var dir := -(xf.basis[lo] as Vector3).normalized()
		var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.FORWARD
		l.transform = Transform3D(Basis.looking_at(dir, up), xf.origin)
	l.light_color = Color(1.0, 0.86, 0.66)  # 白熱電球のような暖かい色
	l.light_specular = 0.3
	l.shadow_enabled = false
	l.distance_fade_enabled = true
	l.distance_fade_begin = 250.0
	l.distance_fade_length = 80.0
	add_child(l)
	_lights.append(l)
	# 面が大きいほど明るい (1 m² あたり同じ明るさ)。光の届く距離で割って見た目をそろえる
	_base_energy.append(clampf(0.35 * size, 0.5, 4.0))


## 夜の度合い: 太陽の高さ [度] から。日の入り前後で点く
func set_sun_elevation(deg: float) -> void:
	_night = 1.0 - smoothstep(-4.0, 3.0, deg)
	_apply()


func set_quality(q: int) -> void:
	_limit = MAX_LIGHTS[clampi(q, 0, 2)]
	_apply()


func refresh() -> void:
	_apply()


func _apply() -> void:
	var b := brightness()
	for i in _lights.size():
		var l := _lights[i]
		if not is_instance_valid(l):
			continue
		var e := _base_energy[i] * b * _night
		l.light_energy = e
		l.visible = e > 0.01 and i < _limit
	for e in _emissive:
		(e[0] as BaseMaterial3D).emission_energy_multiplier = e[1] * b
