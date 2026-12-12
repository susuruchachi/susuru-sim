class_name VehicleLights
extends Node3D
## 読み込んだ3Dモデルの明かり。
## glTF はエリアライトを書き出せないので、Blender では代わりに Empty (名前に「エリア」「Area」「Light」
## 「ライト」「Lamp」を含むもの) を置いておく。Empty の大きさ (スケール) が光る面の縦横、
## いちばん小さい軸の向きが面の法線で、光はその逆向き (エリアライトと同じく -Z / 平面の Empty なら -Y) へ出る。
## 3軸とも同じ大きさの Empty は全方向に光る電球として扱う。
## 光る材質 (emission) の面も Cycles のように照明にする: 光る三角形を集め、明るさ (面積 × 放射の強さ) の
## 重み付きで近いものどうしを数個の塊に分け (k-means)、塊ごとに 1 つの点光源を置く。
##
## 面の光らしく見せる工夫 (本物の面光源は重いので点光源で近似する):
## 長方形の面光源の真下の明るさは、面から距離 d で E ∝ 1/(d² + r²) (r ≈ 面の半分の大きさ) に近い。
## これは「面の r だけ後ろに置いた点光源」と同じなので、光を面の後ろへ下げて、面のすぐ近くが
## 1 点だけ白く飛ばないようにする。細長い面は、光の数に余裕があれば長い方向に正方形に近い区画へ分け、
## 区画ごとに 1 つ置く (面全体から光が出ているように広がる)。
## モデルにもともと入っている光 (KHR_lights_punctual) と、光る材質 (emission) の明るさもまとめて変える。
##
## 古い PC (Intel HD 520, OpenGL) やスマホでは光 1 つごとに物体をもう一度描くので、
## 本物の光の数は画質ごとに上限を決め、大きい光から順に使う。影は付けない。昼は消す。

const LEVELS: Array[float] = [0.0, 0.25, 0.5, 1.0, 2.0, 4.0]
const NAME_KEYS: Array[String] = ["エリア", "area", "light", "ライト", "lamp", "ランプ"]
## 画質 低・中・高 での本物の光の上限
const MAX_LIGHTS: Array[int] = [2, 4, 12]
## そのうち影を付ける光の数 (影は光ごとに船をもう一度描くので、とても重い)
const MAX_SHADOWS: Array[int] = [0, 2, 4]
## エリアライトの強さ [W] の選択肢 (Blender のライトの「パワー」と同じ単位)。0 = 自動 (面の大きさから)
const AREA_W: Array[float] = [0.0, 5.0, 10.0, 25.0, 50.0, 100.0, 250.0, 500.0, 1000.0, 2500.0]
## 光る材質から作る照明の強さの倍率
const EMIT_SCALES: Array[float] = [0.1, 0.25, 0.5, 1.0, 2.0, 4.0, 10.0]

static var _brightness := -1.0

var _lights: Array[Light3D] = []
var _base_energy: Array[float] = []
var _emissive: Array = []  # [material, 元の emission_energy_multiplier]
var _night := 0.0
var _limit := 4
var _shadows := 0
var _shadow_left := 0
## モデルごとの設定の名前 (モデルの名前)、エリアライトの強さ [W] (0 = 自動)、光る材質の照明の倍率
var _key := ""
var area_w := 0.0
var emit_scale := 1.0
## 面光源の候補 [Transform3D, 法線の軸, 短辺, 長辺] (大きい順)
var _panels: Array = []
var _made: Array[Light3D] = []
## 光る面: 点 (三角形をまとめた小さな箱の重心)・重み (放射の強さ × 面積)・色
var _ep := PackedVector3Array()
var _ew := PackedFloat32Array()
var _ec := PackedColorArray()
## 光る面から作る光の最大数
const MAX_EMIT := 8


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


func _load_model_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	area_w = float(cfg.get_value("lights_model", _key + "/area_w", 0.0))
	emit_scale = float(cfg.get_value("lights_model", _key + "/emit_scale", 1.0))


func _save_model_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("lights_model", _key + "/area_w", area_w)
	cfg.set_value("lights_model", _key + "/emit_scale", emit_scale)
	cfg.save(GraphicsQuality.SETTINGS_PATH)


static func _next_of(list: Array[float], v: float) -> float:
	for x in list:
		if x > v + 1e-4:
			return x
	return list[0]


## エリアライトの強さを次の段階へ (このモデルだけ。保存する)
func next_area_w() -> void:
	area_w = _next_of(AREA_W, area_w)
	_save_model_settings()
	_build()
	_apply()


func next_emit_scale() -> void:
	emit_scale = _next_of(EMIT_SCALES, emit_scale)
	_save_model_settings()
	_build()
	_apply()


func has_panels() -> bool:
	return not _panels.is_empty()


func has_emit() -> bool:
	return not _ep.is_empty()


## 自動のときのエリアライト 1 つの強さ [W] (いちばん大きい面)
func auto_area_w() -> float:
	if _panels.is_empty():
		return 0.0
	return _auto_energy(_panels[0][2], _panels[0][3]) * PI * PI


static func _auto_energy(a: float, b: float) -> float:
	return clampf(0.35 * sqrt(a * b), 0.5, 4.0)


## Empty のカスタムプロパティ (glTF の extras) にパワー [W] があれば使う (Blender で power / watt / W を付けておく)
static func _extras_power(n: Node) -> float:
	var ex = n.get_meta("extras", {})
	if ex is Dictionary:
		for k in ["power", "Power", "watt", "W", "w", "energy"]:
			if ex.has(k):
				return float(ex[k])
	return 0.0


## model を parent (model の親) の中で調べて、光を作る。光が 1 つも無ければ null
static func attach(model: Node3D, parent: Node3D, quality: int) -> VehicleLights:
	var vl := VehicleLights.new()
	vl.name = "VehicleLights"
	vl._key = String(model.name).validate_node_name().replace("/", "_")
	vl._load_model_settings()
	var found: Array = []  # [Transform3D (parent 基準), Light3D or null, パワー W (0 = 不明)]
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
		cands.append([xf, lo, minf(a, b), maxf(a, b), f[2]])
	cands.sort_custom(func(p, q): return p[2] * p[3] > q[2] * q[3])
	vl._panels = cands
	for f in found:
		if f[1] != null:
			var l: Light3D = f[1]
			l.shadow_enabled = false
			vl._lights.append(l)
			vl._base_energy.append(l.light_energy)
	vl._merge_emit_points()
	if vl._lights.is_empty() and vl._panels.is_empty() and vl._emissive.is_empty():
		vl.free()
		return null
	parent.add_child(vl)
	vl.set_quality(quality)
	return vl


func _scan(n: Node, xf: Transform3D, out: Array, is_root: bool) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh:
			var n_emit := 0
			for i in mi.mesh.get_surface_count():
				var mm := mi.get_active_material(i) as BaseMaterial3D
				if mm and mm.emission_enabled:
					n_emit += 1
			# 電球そのもの (光る面だけの部品) は影を落とさない (光が電球の中にあるので、真っ暗になってしまう)
			if n_emit > 0 and n_emit == mi.mesh.get_surface_count():
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i) as BaseMaterial3D
				if m and m.emission_enabled:
					if not _emissive.any(func(e): return e[0] == m):
						_emissive.append([m, m.emission_energy_multiplier])
					_collect_emit(mi.mesh, i, xf, m)
	elif n is Light3D:
		out.append([xf, n, 0.0])
	elif n.get_class() == "Node3D" and not is_root and n.get_child_count() == 0:
		var nm := String(n.name).to_lower()
		for k in NAME_KEYS:
			if nm.contains(k):
				out.append([xf, null, _extras_power(n)])
				break
	for c in n.get_children():
		if c is Node3D:
			_scan(c, xf * (c as Node3D).transform, out, false)


func _collect_emit(mesh: Mesh, surf: int, xf: Transform3D, m: BaseMaterial3D) -> void:
	var c := m.emission * m.emission_energy_multiplier
	if m.emission_texture:
		c *= 0.5  # テクスチャの平均の明るさは分からないので半分とみなす
	var lum := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
	if lum <= 1e-4:
		return
	var arr := mesh.surface_get_arrays(surf)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var n := idx.size() / 3 if idx.size() > 0 else v.size() / 3
	var col := c / maxf(c.r, maxf(c.g, c.b))
	for t in n:
		var a := xf * v[idx[3 * t] if idx.size() > 0 else 3 * t]
		var b := xf * v[idx[3 * t + 1] if idx.size() > 0 else 3 * t + 1]
		var d := xf * v[idx[3 * t + 2] if idx.size() > 0 else 3 * t + 2]
		var area := 0.5 * (b - a).cross(d - a).length()
		if area > 0.0:
			_ep.append((a + b + d) / 3.0)
			_ew.append(area * lum)
			_ec.append(col)


## 三角形がとても多いとき (窓の並びなど) は、小さな箱ごとにまとめて点を減らす
func _merge_emit_points() -> void:
	if _ep.size() <= 3000:
		return
	var aabb := AABB(_ep[0], Vector3.ZERO)
	for p in _ep:
		aabb = aabb.expand(p)
	var cell := maxf(aabb.get_longest_axis_size() / 60.0, 1e-3)
	var acc := {}
	for i in _ep.size():
		var k := Vector3i((_ep[i] / cell).floor())
		var e: Array = acc.get(k, [Vector3.ZERO, 0.0, Color(0, 0, 0, 0)])
		e[0] += _ep[i] * _ew[i]
		e[1] += _ew[i]
		e[2] += _ec[i] * _ew[i]
		acc[k] = e
	_ep.clear()
	_ew.clear()
	_ec.clear()
	for e in acc.values():
		_ep.append(e[0] / e[1])
		_ew.append(e[1])
		_ec.append(e[2] / e[1])


## 光る面の点を k 個の塊に分ける。[[重心, 重みの合計, 色, 広がり (重心からいちばん遠い点まで)], ...]
## 1. 色ごとの組に分ける (舷灯の赤と緑などが混ざらないように)。光の数は組の明るさに比例して配る (どの組にも 1 つ)。
## 2. 組の中は、いちばん長い向きに、明るさが等しくなる所で 2 つに切ることを繰り返す (k-d 分割)。
##    電球が均一に並んだ列なら、同じ長さの区間に分かれて、光が等間隔に並ぶ。
func _cluster_emit(k: int) -> Array:
	var np := _ep.size()
	if k <= 0 or np == 0:
		return []
	var groups := {}
	for i in np:
		var c := _ec[i]
		var key := Vector3i(roundi(c.r * 4.0), roundi(c.g * 4.0), roundi(c.b * 4.0))
		if not groups.has(key):
			groups[key] = [PackedInt32Array(), 0.0]
		groups[key][0].append(i)
		groups[key][1] += _ew[i]
	var gl: Array = groups.values()
	gl.sort_custom(func(a, b): return a[1] > b[1])
	gl = gl.slice(0, k)
	var total := 0.0
	for g in gl:
		total += g[1]
	var counts: Array[int] = []
	var left := k - gl.size()
	for g in gl:
		counts.append(1)
	# 残りを明るい組から順に (比例配分)
	var want: Array[float] = []
	for g in gl:
		want.append((k * g[1] / total) - 1.0)
	while left > 0:
		var bi := 0
		for gi in gl.size():
			if want[gi] > want[bi]:
				bi = gi
		counts[bi] += 1
		want[bi] -= 1.0
		left -= 1
	var out: Array = []
	for gi in gl.size():
		_split(gl[gi][0], counts[gi], out)
	return out


func _split(idx: PackedInt32Array, k: int, out: Array) -> void:
	if k <= 1 or idx.size() <= 1:
		var c := Vector3.ZERO
		var w := 0.0
		var col := Color(0, 0, 0)
		for i in idx:
			c += _ep[i] * _ew[i]
			w += _ew[i]
			col += _ec[i] * _ew[i]
		if w <= 0.0:
			return
		c /= w
		var ext := 0.0
		for i in idx:
			ext = maxf(ext, _ep[i].distance_to(c))
		out.append([c, w, col / w, ext])
		return
	var aabb := AABB(_ep[idx[0]], Vector3.ZERO)
	for i in idx:
		aabb = aabb.expand(_ep[i])
	var ax := aabb.get_longest_axis_index()
	var arr := Array(idx)
	arr.sort_custom(func(a, b): return _ep[a][ax] < _ep[b][ax])
	var kl := k / 2
	var total := 0.0
	for i in arr:
		total += _ew[i]
	var target := total * kl / k
	var acc := 0.0
	var cut := 1
	for n in arr.size() - 1:
		acc += _ew[arr[n]]
		cut = n + 1
		if acc >= target:
			break
	_split(PackedInt32Array(arr.slice(0, cut)), kl, out)
	_split(PackedInt32Array(arr.slice(cut)), k - kl, out)


func _make_emit_lights(k: int) -> void:
	for c in _cluster_emit(k):
		var o := OmniLight3D.new()
		var ext: float = c[3]
		# 放射輝度 L・面積 A の面の光度は L·A。Godot の拡散は 1/π を掛けないので π で割る。
		# 距離で弱まる光を少数の点に置き換えると、光のすぐ近くだけ明るくまだらになるので、
		# 減衰をほとんど無くし (範囲の端でなめらかに消える)、範囲の中の平均の明るさにする:
		# 塊の広がり ext の範囲に、照らされる面までの距離 d0 (約 2 m) で並んだ光源の平均の照度 ≈ L·A/π / (d0·(ext + d0))
		var d0 := 2.0
		var e := clampf(c[1] / PI / (d0 * (ext + d0)) * emit_scale, 0.005, 20.0)
		o.omni_range = 1.25 * ext + 3.0
		o.omni_attenuation = 0.15
		o.position = c[0]
		_add(o, e, maxf(ext * 0.5, 0.1))
		o.light_color = (c[2] as Color).clamp()


## 光の数の上限に合わせて面光源を点光源に置き換え直す。まず面ごとに 1 つ、余れば大きい面から区画に分ける
func _build() -> void:
	for l in _made:
		var k := _lights.find(l)
		if k >= 0:
			_lights.remove_at(k)
			_base_energy.remove_at(k)
		l.queue_free()
	_made.clear()
	var budget := maxi(_limit - _lights.size(), 0)
	_shadow_left = _shadows
	if _shadows > 0 and is_inside_tree():
		get_viewport().positional_shadow_atlas_size = 2048
	# 光る面があれば、上限の半分までをエリアライトの 1 灯ずつに、残りを光る面に回す
	var has_emit := not _ep.is_empty()
	var panel_first := mini(_panels.size(), ceili(budget / 2.0) if has_emit else budget)
	var emit_k := mini(MAX_EMIT, budget - panel_first) if has_emit else 0
	var counts: Array[int] = []
	for p in _panels:
		counts.append(1 if panel_first > counts.size() else 0)
	var left := budget - panel_first - emit_k
	for i in _panels.size():
		if counts[i] == 0:
			break
		var n := clampi(roundi(_panels[i][3] / maxf(_panels[i][2], 1e-3)), 1, 4)
		var add := mini(n - 1, left)
		counts[i] += add
		left -= add
	# 本物の光は先頭から使うので、面の光を前に並べる (モデルにもともとある光は後ろ)
	var old_l := _lights.duplicate()
	var old_e := _base_energy.duplicate()
	_lights.clear()
	_base_energy.clear()
	for i in _panels.size():
		if counts[i] > 0:
			_make_panel(_panels[i][0], _panels[i][1], _panels[i][2], _panels[i][3], counts[i], _panels[i][4])
	if emit_k > 0:
		_make_emit_lights(emit_k)
	_lights.append_array(old_l)
	_base_energy.append_array(old_e)


func _make_panel(xf: Transform3D, lo: int, a: float, b: float, n: int, watt: float) -> void:
	var s := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
	var size := sqrt(a * b)
	# 明るさ: パワー P [W] の面光源は、正面への光度が P/π。Godot の拡散は 1/π を掛けないので、さらに π で割る。
	# パワーが分からなければ面の大きさから (1 m² あたり同じくらい)。区画に分けたら等分
	var w := area_w if area_w > 0.0 else watt
	var energy := w / (PI * PI) if w > 0.0 else _auto_energy(a, b)
	if s[lo] > 0.9 * a:
		# 3軸ともほぼ同じ大きさ → 電球
		var o := OmniLight3D.new()
		o.omni_range = maxf(4.0 * size, 3.0)
		o.position = xf.origin
		# 点光源のパワー P [W] の光度は P/4π
		_add(o, energy * 0.25 if w > 0.0 else energy, a)
		return
	var dir := -(xf.basis[lo] as Vector3).normalized()
	# 長辺の向き (区画を並べる向き)
	var ia := (lo + 1) % 3
	var ib := (lo + 2) % 3
	var long_axis: Vector3 = xf.basis[ib] if s[ib] >= s[ia] else xf.basis[ia]
	long_axis = long_axis.normalized()
	var seg := b / n
	# 区画 (短辺 a × 長辺 seg) の半分の大きさだけ後ろに下げる
	var r := 0.5 * sqrt(a * seg)
	var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.FORWARD
	for k in n:
		var off := (float(k) + 0.5 - 0.5 * n) * seg
		var sp := SpotLight3D.new()
		# 面の後ろの点から見て、面の縁 (r の外) までを明るく、その外へなめらかに暗く (ランバート面のように)
		sp.spot_angle = 85.0
		sp.spot_angle_attenuation = 1.2
		sp.spot_attenuation = 1.0
		sp.spot_range = maxf(2.5 * b / sqrt(float(n)), 3.0) + r
		# 影を付ける光は面の後ろへ下げない (後ろの天井や甲板の影に入ってしまうので)。代わりに距離の減衰を緩く
		var back := r
		if _shadow_left > 0:
			back = -0.02 * size
			sp.spot_attenuation = 0.6
		sp.transform = Transform3D(Basis.looking_at(dir, up), xf.origin + long_axis * off - dir * back)
		_add(sp, energy / n, sqrt(a * seg))


func _add(l: Light3D, energy: float, size: float) -> void:
	l.light_color = Color(1.0, 0.86, 0.66)  # 白熱電球のような暖かい色
	l.light_specular = 0.3
	l.light_size = size  # 照り返しの光沢を面の大きさに広げる (Forward+ / Mobile)
	l.shadow_enabled = _shadow_left > 0
	if l.shadow_enabled:
		_shadow_left -= 1
		l.shadow_blur = 1.5
		l.shadow_normal_bias = 1.0
	l.distance_fade_enabled = true
	l.distance_fade_begin = 250.0
	l.distance_fade_length = 80.0
	add_child(l)
	_lights.append(l)
	_base_energy.append(energy)
	_made.append(l)


func _ready() -> void:
	if _shadows > 0:
		get_viewport().positional_shadow_atlas_size = 2048


## 夜の度合い: 太陽の高さ [度] から。日の入り前後で点く
func set_sun_elevation(deg: float) -> void:
	_night = 1.0 - smoothstep(-4.0, 3.0, deg)
	_apply()


func set_quality(q: int) -> void:
	_limit = MAX_LIGHTS[clampi(q, 0, 2)]
	_shadows = MAX_SHADOWS[clampi(q, 0, 2)]
	_build()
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
