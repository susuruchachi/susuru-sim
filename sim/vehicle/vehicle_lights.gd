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

static var _brightness := -1.0

var _lights: Array[Light3D] = []
var _base_energy: Array[float] = []
var _emissive: Array = []  # [material, 元の emission_energy_multiplier]
var _night := 0.0
var _limit := 4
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
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i) as BaseMaterial3D
				if m and m.emission_enabled:
					if not _emissive.any(func(e): return e[0] == m):
						_emissive.append([m, m.emission_energy_multiplier])
					_collect_emit(mi.mesh, i, xf, m)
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


## 光る面の点を塊に分ける (重み付き k-means。色の違う光 (舷灯の赤と緑など) は別の塊になるよう、
## 色の差も距離に入れる)。k の 2 倍に分けてから、明るい順に k 個を使う。[[重心, 重みの合計, 色, 半径], ...]
func _cluster_emit(k: int) -> Array:
	var np := _ep.size()
	var kk := mini(maxi(2 * k, 3), np)
	if k <= 0 or np == 0:
		return []
	var aabb := AABB(_ep[0], Vector3.ZERO)
	for p in _ep:
		aabb = aabb.expand(p)
	var cw := aabb.size.length_squared()  # 色の差 1 = 模型全体の大きさほど離れている
	var dist := func(i: int, c: Vector3, col: Color) -> float:
		var dc := _ec[i] - col
		return _ep[i].distance_squared_to(c) + cw * (dc.r * dc.r + dc.g * dc.g + dc.b * dc.b)
	# 初めの中心: いちばん明るい点から、順に今の中心からいちばん遠い点 (重み付き)
	var centers: Array[Vector3] = []
	var ccol: Array[Color] = []
	var best := 0
	for i in np:
		if _ew[i] > _ew[best]:
			best = i
	centers.append(_ep[best])
	ccol.append(_ec[best])
	var dmin := PackedFloat32Array()
	dmin.resize(np)
	dmin.fill(INF)
	while centers.size() < kk:
		var far := 0
		var fv := -1.0
		for i in np:
			dmin[i] = minf(dmin[i], dist.call(i, centers[-1], ccol[-1]))
			var sc := dmin[i] * sqrt(_ew[i])
			if sc > fv:
				fv = sc
				far = i
		centers.append(_ep[far])
		ccol.append(_ec[far])
	var assign := PackedInt32Array()
	assign.resize(np)
	var w := PackedFloat32Array()
	for it in 8:
		var sum: Array[Vector3] = []
		var csum: Array[Color] = []
		sum.resize(kk)
		sum.fill(Vector3.ZERO)
		csum.resize(kk)
		csum.fill(Color(0, 0, 0, 0))
		w.resize(kk)
		w.fill(0.0)
		for i in np:
			var bj := 0
			var bd := INF
			for j in kk:
				var dd: float = dist.call(i, centers[j], ccol[j])
				if dd < bd:
					bd = dd
					bj = j
			assign[i] = bj
			sum[bj] += _ep[i] * _ew[i]
			csum[bj] += _ec[i] * _ew[i]
			w[bj] += _ew[i]
		for j in kk:
			if w[j] > 0.0:
				centers[j] = sum[j] / w[j]
				ccol[j] = csum[j] / w[j]
	var out: Array = []
	for j in kk:
		out.append([centers[j], w[j], ccol[j], 0.0])
	for i in np:
		var o: Array = out[assign[i]]
		o[3] += _ew[i] * _ep[i].distance_squared_to(o[0])
	out = out.filter(func(o): return o[1] > 0.0)
	for o in out:
		o[3] = sqrt(o[3] / o[1])
	out.sort_custom(func(a, b): return a[1] > b[1])
	return out.slice(0, k)


func _make_emit_lights(k: int) -> void:
	for c in _cluster_emit(k):
		var o := OmniLight3D.new()
		var r: float = c[3]
		# 放射輝度 L・面積 A の面は、離れると強さ L·A の点光源と同じ。Godot の拡散は 1/π を掛けないので π で割る
		var e := clampf(c[1] / PI, 0.05, 16.0)
		o.omni_range = maxf(2.0 * r + 4.0 * sqrt(e), 3.0)
		# 塊の広がりの分だけ光源を大きく (近くで 1 点だけ白く飛ばないように、柔らかい減衰)
		o.omni_attenuation = 0.8
		o.position = c[0]
		_add(o, e, maxf(r, 0.1))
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
			_make_panel(_panels[i][0], _panels[i][1], _panels[i][2], _panels[i][3], counts[i])
	if emit_k > 0:
		_make_emit_lights(emit_k)
	_lights.append_array(old_l)
	_base_energy.append_array(old_e)


func _make_panel(xf: Transform3D, lo: int, a: float, b: float, n: int) -> void:
	var s := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
	var size := sqrt(a * b)
	# 面ごとの明るさ (1 m² あたり同じくらい)。区画に分けたら等分
	var energy := clampf(0.35 * size, 0.5, 4.0)
	if s[lo] > 0.9 * a:
		# 3軸ともほぼ同じ大きさ → 電球
		var o := OmniLight3D.new()
		o.omni_range = maxf(4.0 * size, 3.0)
		o.position = xf.origin
		_add(o, energy, a)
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
		sp.transform = Transform3D(Basis.looking_at(dir, up), xf.origin + long_axis * off - dir * r)
		_add(sp, energy / n, sqrt(a * seg))


func _add(l: Light3D, energy: float, size: float) -> void:
	l.light_color = Color(1.0, 0.86, 0.66)  # 白熱電球のような暖かい色
	l.light_specular = 0.3
	l.light_size = size  # 照り返しの光沢を面の大きさに広げる (Forward+ / Mobile)
	l.shadow_enabled = false
	l.distance_fade_enabled = true
	l.distance_fade_begin = 250.0
	l.distance_fade_length = 80.0
	add_child(l)
	_lights.append(l)
	_base_energy.append(energy)
	_made.append(l)


## 夜の度合い: 太陽の高さ [度] から。日の入り前後で点く
func set_sun_elevation(deg: float) -> void:
	_night = 1.0 - smoothstep(-4.0, 3.0, deg)
	_apply()


func set_quality(q: int) -> void:
	_limit = MAX_LIGHTS[clampi(q, 0, 2)]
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
