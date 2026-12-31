class_name VehicleLights
extends Node3D
## 読み込んだ3Dモデルの明かり。
## glTF はエリアライトを書き出せないので、Blender では代わりに Empty (名前に「エリア」「Area」「Light」
## 「ライト」「Lamp」を含むもの) を置いておく。Empty の大きさ (スケール) が光る面の縦横、
## いちばん小さい軸の向きが面の法線で、光はその逆向き (エリアライトと同じく -Z / 平面の Empty なら -Y) へ出る。
## 3軸とも同じ大きさの Empty は全方向に光る電球として扱う。
## 光る材質 (emission) の面も Cycles のように照明にする: 光る三角形を集めて最大 64 個の塊に分け、
## 本物の光ではなく、モデルの材質に足し描きするシェーダー (emit_light.gdshader) で全部の塊からの光をまとめて計算する
## (本物の光を数個に減らすと、電球が均一に並んだ列でも明るい所と暗い所がまだらになるため)。
##
## 面の光らしく見せる工夫 (本物の面光源は重いので点光源で近似する):
## 長方形の面光源の真下の明るさは、面から距離 d で E ∝ 1/(d² + r²) (r ≈ 面の半分の大きさ) に近い。
## これは「面の r だけ後ろに置いた点光源」と同じなので、光を面の後ろへ下げて、面のすぐ近くが
## 1 点だけ白く飛ばないようにする。細長い面は、光の数に余裕があれば長い方向に正方形に近い区画へ分け、
## 区画ごとに 1 つ置く (面全体から光が出ているように広がる)。
## モデルにもともと入っている光 (KHR_lights_punctual) と、光る材質 (emission) の明るさもまとめて変える。
##
## 古い PC (Intel HD 520, OpenGL) やスマホでは光 1 つごとに物体をもう一度描くので、
## 本物の光の数は画質ごとに上限を決め、大きい光から順に使う。影は付けない。昼は消す (光る材質そのものも)。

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
var _has_glow := false  # 光る材質がある (明るさは GlowMaterials が変える)
var _night := 0.0
var _limit := 4
var _shadows := 0
var _shadow_left := 0
## エリアライトの強さ [W] (0 = 自動)、光る材質の照明の倍率
var area_w := 0.0
var emit_scale := 1.0
## 面光源の候補 [Transform3D, 法線の軸, 短辺, 長辺] (大きい順)
var _panels: Array = []
var _made: Array[Light3D] = []
## 「配置」で足した明かり (Fittings.lights): エリアライト・投光器は本物の光、電球は光る面と同じ計算
var _own: Array = []
var _bulbs: Array = []   # [位置, 強さ (光度 / π), 色]
## 光る面: 点 (三角形をまとめた小さな箱の重心)・重み (放射の強さ × 面積)・色
var _ep := PackedVector3Array()
var _ew := PackedFloat32Array()
var _ec := PackedColorArray()
## 光る面の向き (外向きの法線)
var _en := PackedVector3Array()
## 光る面をまとめる塊の数 (画質 低・中・高)
const EMIT_POINTS: Array[int] = [24, 48, 64]
const EMIT_SHADER := preload("res://sim/vehicle/emit_light.gdshader")
## モデルの材質と、それに足し描きする材質
var _mats: Array[BaseMaterial3D] = []
var _overlays: Array[ShaderMaterial] = []
var _overlay_on := false
var _q := 1
## 光る面の影の焼き付け: 影を落とす形 [メッシュ, 変換]、焼き付けの世代 (作り直したら古い焼き付けは捨てる)
var _casters: Array = []
var _bake_gen := 0
## 影の画像 1 マスの画素数 (画質 低・中・高)。高はふちを 4 点でぼかす
const SHADOW_TILES: Array[int] = [64, 96, 128]
const SHADOW_FOV := 92.0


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


## 100% のときの強さ (乗り物の画面で決めて、乗り物と一緒に保存する)。area_w: エリアライト 1 つの強さ [W] (0 = 自動)
func set_strength(w: float, scale: float) -> void:
	area_w = maxf(w, 0.0)
	emit_scale = maxf(scale, 0.0) if scale > 0.0 else 1.0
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
static func attach(model: Node3D, parent: Node3D, quality: int, own: Array = []) -> VehicleLights:
	var vl := VehicleLights.new()
	vl.name = "VehicleLights"
	var found: Array = []  # [Transform3D (parent 基準), Light3D or null, パワー W (0 = 不明)]
	GlowMaterials.register(model)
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
			vl._base_energy.append(GlowMaterials.light_energy_of(l))
	vl._merge_emit_points()
	if vl._lights.is_empty() and vl._panels.is_empty() and not vl._has_glow and own.is_empty():
		vl.free()
		return null
	for o: Dictionary in own:
		if o.kind == "lamp":
			# 電球 P [W] の光度は P/4π。Godot の拡散は 1/π を掛けないので、さらに π で割る
			vl._bulbs.append([(o.xf as Transform3D).origin, float(o.w) / (4.0 * PI * PI), o.color])
		else:
			vl._own.append(o)
	parent.add_child(vl)
	vl.set_quality(quality)
	return vl


## モデルの中の、明かりになる Empty と、もともと入っている光
static func find_lamps(model: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for c in model.get_children():
		if c is Light3D or (c.get_class() == "Node3D" and c.get_child_count() == 0
				and NAME_KEYS.any(func(k): return String(c.name).to_lower().contains(k))):
			out.append(c)
		out.append_array(find_lamps(c))
	return out


func _scan(n: Node, xf: Transform3D, out: Array, is_root: bool) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh:
			var n_emit := 0
			for i in mi.mesh.get_surface_count():
				var mm := mi.get_active_material(i) as BaseMaterial3D
				if WindowGlow.glows_now(mm):
					n_emit += 1
			# 電球そのもの (光る面だけの部品) は影を落とさない (光が電球の中にあるので、真っ暗になってしまう)
			if n_emit > 0 and n_emit == mi.mesh.get_surface_count():
				if not mi.has_meta("bulb_shadow"):
					mi.set_meta("bulb_shadow", mi.cast_shadow)
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			elif mi.visible:
				if n_emit == 0 and mi.has_meta("bulb_shadow"):
					mi.cast_shadow = mi.get_meta("bulb_shadow")
				# 光る面の影の焼き付けで、さえぎりにしない面: 光る面 (電球) と透ける面 (窓ガラス)
				var skip: Array[bool] = []
				for i in mi.mesh.get_surface_count():
					var mm := mi.get_active_material(i) as BaseMaterial3D
					skip.append(mm != null and (WindowGlow.glows_now(mm) or mm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
						or mm.albedo_color.a < 0.99))
				if skip.has(false):
					_casters.append([mi.mesh, xf, skip])
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i) as BaseMaterial3D
				# 同じモデルで船を作り直したとき、前の足し描きが残っていれば外す
				var np := m.next_pass as ShaderMaterial if m else null
				if np and np.shader == EMIT_SHADER:
					m.next_pass = null
				# 光らせた窓そのものは、照らされる側に入れない (透けるガラスに足し描きすると真っ白になる)
				if m and not _mats.has(m) and m.next_pass == null and not ThinWires.is_wire(m) and not (m.has_meta(WindowGlow.META) and WindowGlow.glows_now(m)):
					_mats.append(m)
				if WindowGlow.glows_now(m):
					_has_glow = true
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
	var c := m.emission * WindowGlow.light_of(m)
	var arr := mesh.surface_get_arrays(surf)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var n := idx.size() / 3 if idx.size() > 0 else v.size() / 3
	var img: Image
	if m.emission_texture and arr[Mesh.ARRAY_TEX_UV] != null:
		img = _small_image(m.emission_texture)
	if img:
		_collect_picture(arr, idx, n, xf, m, img)
		return
	var lum := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
	if lum <= 1e-4:
		return
	var col := c / maxf(c.r, maxf(c.g, c.b))
	var nr = arr[Mesh.ARRAY_NORMAL]
	var has_n: bool = nr != null and (nr as PackedVector3Array).size() == v.size()
	for t in n:
		var i0 := idx[3 * t] if idx.size() > 0 else 3 * t
		var i1 := idx[3 * t + 1] if idx.size() > 0 else 3 * t + 1
		var i2 := idx[3 * t + 2] if idx.size() > 0 else 3 * t + 2
		var a := xf * v[i0]
		var b := xf * v[i1]
		var d := xf * v[i2]
		var area := 0.5 * (b - a).cross(d - a).length()
		if area > 0.0:
			_ep.append((a + b + d) / 3.0)
			_ew.append(area * lum)
			_ec.append(col)
			_en.append((xf.basis * (nr[i0] + nr[i1] + nr[i2])).normalized() if has_n else Vector3.ZERO)


## 光る所を画像で決めている面 (窓だけが光る壁など): 面の上に点を散らして、その点の画像の色で光らせる
func _collect_picture(arr: Array, idx: PackedInt32Array, n: int, xf: Transform3D, m: BaseMaterial3D, img: Image) -> void:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var e := WindowGlow.light_of(m)
	var add := m.emission_operator == BaseMaterial3D.EMISSION_OP_ADD
	var su := Vector2(m.uv1_scale.x, m.uv1_scale.y)
	var ou := Vector2(m.uv1_offset.x, m.uv1_offset.y)
	var w := img.get_width()
	var h := img.get_height()
	for t in n:
		var i0 := idx[3 * t] if idx.size() > 0 else 3 * t
		var i1 := idx[3 * t + 1] if idx.size() > 0 else 3 * t + 1
		var i2 := idx[3 * t + 2] if idx.size() > 0 else 3 * t + 2
		var a := xf * v[i0]
		var b := xf * v[i1]
		var d := xf * v[i2]
		var cr := (b - a).cross(d - a)
		var area := 0.5 * cr.length()
		if area <= 0.0:
			continue
		var k := clampi(ceili(area / 0.5), 1, 4096)
		for q in k:
			# 三角形の上にむらなく散らす (乱数ではないので、いつも同じ所)
			var r := sqrt((q + 0.5) / k)
			var s := fposmod((q + 0.5) * 0.618034, 1.0)
			if k == 1:
				r = 2.0 / 3.0
				s = 0.5
			var w0 := 1.0 - r
			var w1 := r * (1.0 - s)
			var w2 := r * s
			var p := (uv[i0] * w0 + uv[i1] * w1 + uv[i2] * w2) * su + ou
			var x := img.get_pixel(mini(int(fposmod(p.x, 1.0) * w), w - 1), mini(int(fposmod(p.y, 1.0) * h), h - 1))
			var c := (m.emission + x if add else m.emission * x) * e
			var lum := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			if lum <= 0.02 * e:
				continue
			_ep.append(a * w0 + b * w1 + d * w2)
			_ew.append(area / k * lum)
			_ec.append(c / maxf(c.r, maxf(c.g, c.b)))
			_en.append(-cr.normalized())   # Godot の表は時計回り


static func _small_image(t: Texture2D) -> Image:
	var img := t.get_image()
	if img == null:
		return null
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	var side := maxi(img.get_width(), img.get_height())
	if side > 1024:
		img.resize(maxi(img.get_width() * 1024 / side, 1), maxi(img.get_height() * 1024 / side, 1), Image.INTERPOLATE_BILINEAR)
	return img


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
		var e: Array = acc.get(k, [Vector3.ZERO, 0.0, Color(0, 0, 0, 0), Vector3.ZERO])
		e[0] += _ep[i] * _ew[i]
		e[1] += _ew[i]
		e[2] += _ec[i] * _ew[i]
		e[3] += _en[i] * _ew[i]
		acc[k] = e
	_ep.clear()
	_ew.clear()
	_ec.clear()
	_en.clear()
	for e in acc.values():
		_ep.append(e[0] / e[1])
		_ew.append(e[1])
		_ec.append(e[2] / e[1])
		_en.append((e[3] as Vector3).normalized())


## 向きのおおまかな分類 (6 方向。法線が無ければ 6)
static func _axis_of(n: Vector3) -> int:
	if n == Vector3.ZERO:
		return 6
	var a := n.abs()
	var ax := 0 if a.x >= a.y and a.x >= a.z else (1 if a.y >= a.z else 2)
	return ax * 2 + (0 if n[ax] > 0.0 else 1)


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
		var nn := Vector3.ZERO
		var near := idx[0]
		for i in idx:
			ext = maxf(ext, _ep[i].distance_to(c))
			nn += _en[i] * _ew[i]
			if _ep[i].distance_squared_to(c) < _ep[near].distance_squared_to(c):
				near = i
		# 光の位置は、重心にいちばん近い本当の光る点 (重心のままだと、両側の窓などの真ん中 = 船の中になり、
		# 影の焼き付けで全部さえぎられる)。面の法線が内向きのモデルもあるので、外へずらさない
		# (すぐそばの枠などは焼き付けで無視するので、両側へ光が出る)
		var pos := _ep[near]
		out.append([pos, w, col / w, ext])
		return
	# 切る向き: 広がりの大きさ (重み付きの分散) がいちばん大きい向き。長さで選ぶと、両舷に並んだ電球の列を
	# 切る前に船の長さ方向ばかり切ってしまい、両舷を 1 つにまとめた光 (重心は船の中) ができる
	var m := Vector3.ZERO
	var m2 := Vector3.ZERO
	var ws := 0.0
	for i in idx:
		m += _ep[i] * _ew[i]
		m2 += _ep[i] * _ep[i] * _ew[i]
		ws += _ew[i]
	var var3 := m2 / maxf(ws, 1e-9) - (m / maxf(ws, 1e-9)) * (m / maxf(ws, 1e-9))
	var ax := 0 if var3.x >= var3.y and var3.x >= var3.z else (1 if var3.y >= var3.z else 2)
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


## 足した電球を k 個までにまとめる。強さはワット数で決まるので、光る面の自動調整 (norm と倍率) を打ち消しておく
func _cluster_bulbs(k: int, norm: float) -> Array:
	if k <= 0:
		return []
	var keep := [_ep, _ew, _ec, _en]
	_ep = PackedVector3Array()
	_ew = PackedFloat32Array()
	_ec = PackedColorArray()
	_en = PackedVector3Array()
	for b in _bulbs:
		_ep.append(b[0])
		_ew.append(maxf(float(b[1]) * PI / (norm * emit_scale), 1.0e-9))
		_ec.append(b[2])
		_en.append(Vector3.ZERO)
	var out := _cluster_emit(k)
	_ep = keep[0]
	_ew = keep[1]
	_ec = keep[2]
	_en = keep[3]
	return out


## 光る面の塊を作り直し、足し描きの材質に送る
func _build_emit() -> void:
	if _ep.is_empty() and _bulbs.is_empty():
		return
	var cap := EMIT_POINTS[clampi(_q, 0, 2)]
	var n_bulb := mini(_bulbs.size(), cap if _ep.is_empty() else cap / 2)
	var cl := _cluster_emit(cap - n_bulb)
	var pts := PackedVector4Array()
	var cols := PackedVector4Array()
	pts.resize(64)
	cols.resize(64)
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	# 明るさの自動調整: 光る面の放射の強さは、見た目の光り (ブルーム) のために大きくしてあることが多く、
	# そのまま照明にすると強すぎる。いちばん強い塊が、そばの面 (塊の広がり + 2 m) を照度 1 で照らすように
	# そろえ、そこから乗り物の画面の倍率を掛ける。弱い塊との比はそのまま
	var norm := INF
	for c in cl:
		var sp0 := maxf(0.6 * float(c[3]), 0.15)
		norm = minf(norm, 1.0 * (4.0 + sp0 * sp0) / maxf(c[1] / PI, 1e-6))
	norm = minf(norm, 1.0)
	cl.append_array(_cluster_bulbs(n_bulb, norm))
	for k in cl.size():
		var c: Array = cl[k]
		var p: Vector3 = c[0]
		# 放射輝度 L・面積 A の面の光度は L·A。Godot の拡散は 1/π を掛けないので π で割る
		var pw: float = c[1] / PI * norm * emit_scale
		var sp := maxf(0.6 * float(c[3]), 0.15)
		var col: Color = (c[2] as Color).clamp()
		pts[k] = Vector4(p.x, p.y, p.z, pw)
		cols[k] = Vector4(col.r, col.g, col.b, sp)
		var r := minf(sqrt(pw / 0.002 + sp * sp), 25.0 + sp)
		lo = lo.min(p - Vector3.ONE * r)
		hi = hi.max(p + Vector3.ONE * r)
	if _overlays.is_empty():
		for m in _mats:
			var o := ShaderMaterial.new()
			o.shader = EMIT_SHADER
			o.set_shader_parameter("albedo_col", GlowMaterials.albedo_of(m))
			o.set_shader_parameter("has_tex", m.albedo_texture != null)
			if m.albedo_texture:
				o.set_shader_parameter("albedo_tex", m.albedo_texture)
			o.set_shader_parameter("uv1_scale", m.uv1_scale)
			o.set_shader_parameter("uv1_offset", m.uv1_offset)
			o.render_priority = 1
			_overlays.append(o)
	_bake_shadows(cl)
	for o in _overlays:
		o.set_shader_parameter("pts", pts)
		o.set_shader_parameter("cols", cols)
		o.set_shader_parameter("n_pts", cl.size())
		o.set_shader_parameter("box_min", lo)
		o.set_shader_parameter("box_max", hi)


## 6 方向 (+X, -X, +Y, -Y, +Z, -Z) のカメラの向き
static func _faces() -> Array[Basis]:
	var dirs := [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
	var out: Array[Basis] = []
	for d in dirs:
		out.append(Basis.looking_at(d, Vector3.FORWARD if absf(d.y) > 0.5 else Vector3.UP))
	return out


## 光の塊ごとに、6 方向から見た「いちばん近い物までの距離」の画像を描いて 1 枚にまとめる。
## 光る面は船と一緒に動くので、読み込んだときに 1 度だけ描けばよい (走っている間は重くならない)。
## 6 方向を同時に描くので、塊 1 つにつき 1 コマ。
func _bake_shadows(cl: Array) -> void:
	_bake_gen += 1
	var gen := _bake_gen
	for o in _overlays:
		o.set_shader_parameter("has_shadow", false)
	if cl.is_empty() or _casters.is_empty() or not is_inside_tree() or OS.get_environment("SUSURU_NO_EMIT_SHADOW") != "" or DisplayServer.get_name() == "headless":
		return
	var faces := _faces()
	var ts := SHADOW_TILES[clampi(_q, 0, 2)]
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://sim/vehicle/emit_shadow_bake.gdshader")
	var root := Node.new()
	add_child(root)
	var vps: Array[SubViewport] = []
	var cams: Array[Camera3D] = []
	var world := World3D.new()
	# 何も無い向きは「遠い」(白) にする。霧・トーンマップ無し
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.WHITE
	world.environment = env
	for f in 6:
		var vp := SubViewport.new()
		vp.size = Vector2i(ts, ts)
		vp.world_3d = world
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		vp.positional_shadow_atlas_size = 0
		root.add_child(vp)
		var cam := Camera3D.new()
		cam.fov = SHADOW_FOV
		cam.near = 0.03
		vp.add_child(cam)
		vps.append(vp)
		cams.append(cam)
	# 影を落とす形を、焼き付け用の世界に並べる (メッシュは同じものを使い回す)
	var none := ShaderMaterial.new()
	none.shader = Shader.new()
	none.shader.code = "shader_type spatial;\nrender_mode unshaded;\nvoid vertex() { POSITION = vec4(2.0, 2.0, 2.0, 1.0); }\nvoid fragment() { discard; }"
	for c in _casters:
		var mi := MeshInstance3D.new()
		mi.mesh = c[0]
		var skip: Array[bool] = c[2]
		for k in skip.size():
			mi.set_surface_override_material(k, none if skip[k] else mat)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		vps[0].add_child(mi)
		mi.transform = c[1]
	# 書いた色の値と読み戻した値の対応表 (OpenGL では暗い値が少しずれて戻る。描き方で変わるので実際に測る)
	var lut := await _calibrate(world)
	if gen != _bake_gen or not is_inside_tree():
		root.queue_free()
		return
	var cols := 24
	var rows := ceili(cl.size() * 6.0 / cols)
	var atlas := Image.create_empty(cols * ts, rows * ts, false, Image.FORMAT_RGBA8)
	for i in cl.size():
		var p: Vector3 = cl[i][0]
		var far := 25.0 + maxf(0.6 * float(cl[i][3]), 0.15)
		mat.set_shader_parameter("eye", p)
		mat.set_shader_parameter("far", far)
		# 電球のまわりの笠・枠は影にしない (近くの小さな部品の影は、床に輪や三日月の黒い線になって目立つ)
		mat.set_shader_parameter("ignore", clampf(0.6 + 0.5 * float(cl[i][3]), 0.6, 1.5))
		for f in 6:
			cams[f].transform = Transform3D(faces[f], p)
			cams[f].far = far * 1.05
			vps[f].render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		if gen != _bake_gen or not is_inside_tree():
			root.queue_free()
			return
		for f in 6:
			var img := vps[f].get_texture().get_image()
			img.convert(Image.FORMAT_RGBA8)
			var px := img.get_data()
			for q in range(0, px.size(), 4):
				px[q] = lut[px[q]]
				px[q + 1] = lut[px[q + 1]]
			img = Image.create_from_data(ts, ts, false, Image.FORMAT_RGBA8, px)
			var t := i * 6 + f
			atlas.blit_rect(img, Rect2i(0, 0, ts, ts), Vector2i((t % cols) * ts, (t / cols) * ts))
	root.queue_free()
	if OS.get_environment("SUSURU_ATLAS") != "":
		atlas.save_png(OS.get_environment("SUSURU_ATLAS"))
	var tex := ImageTexture.create_from_image(atlas)
	var fw := PackedVector3Array()
	var fr := PackedVector3Array()
	var fu := PackedVector3Array()
	for b in faces:
		fw.append(-b.z)
		fr.append(b.x)
		fu.append(b.y)
	for o in _overlays:
		o.set_shader_parameter("shadow_atlas", tex)
		o.set_shader_parameter("atlas_tiles", Vector2(cols, rows))
		o.set_shader_parameter("tile_px", float(ts))
		o.set_shader_parameter("proj_scale", 1.0 / tan(deg_to_rad(SHADOW_FOV * 0.5)))
		o.set_shader_parameter("face_fwd", fw)
		o.set_shader_parameter("face_right", fr)
		o.set_shader_parameter("face_up", fu)
		o.set_shader_parameter("pcf", _q >= 2)
		o.set_shader_parameter("has_shadow", true)


## 0..255 を書いて読み戻し、読んだ値 → 書いた値 の表を作る
func _calibrate(world: World3D) -> PackedByteArray:
	var vp := SubViewport.new()
	vp.size = Vector2i(256, 4)
	vp.world_3d = World3D.new()
	vp.world_3d.environment = world.environment
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 4.0
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.position = Vector3(0, 0, 1)
	vp.add_child(cam)
	var q := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(256.0 * 4.0 / 4.0, 4.0)
	q.mesh = qm
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://sim/vehicle/emit_shadow_bake.gdshader")
	sm.set_shader_parameter("calib", true)
	q.material_override = sm
	vp.add_child(q)
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	vp.queue_free()
	var out := PackedInt32Array()
	out.resize(256)
	for i in 256:
		out[i] = img.get_pixel(i, 2).r8
	# 読んだ値 o → 書いた値: いちばん近い o を持つ書いた値
	var lut := PackedByteArray()
	lut.resize(256)
	for o in 256:
		var best := 0
		for i in 256:
			if absi(out[i] - o) < absi(out[best] - o):
				best = i
		lut[o] = best
	return lut


func _process(_d: float) -> void:
	if _overlay_on and is_inside_tree():
		# 描かれる船と同じ、コマの間をならした位置で (速く動く宇宙船で、照らす所がずれないように)
		var t := Projection(get_global_transform_interpolated().affine_inverse())
		for o in _overlays:
			o.set_shader_parameter("to_local", t)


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
	_shadow_left = 0
	if _shadows > 0 and is_inside_tree():
		get_viewport().positional_shadow_atlas_size = 2048
	# 光る面があれば、上限の半分までをエリアライトの 1 灯ずつに、残りを光る面に回す
	# 自分で置いた明かりを先に (影は付けない)
	var old_l := _lights.duplicate()
	var old_e := _base_energy.duplicate()
	_lights.clear()
	_base_energy.clear()
	for o: Dictionary in _own:
		if budget <= 0:
			break
		budget -= 1
		_make_own(o)
	_shadow_left = _shadows
	var panel_first := mini(_panels.size(), budget)
	var counts: Array[int] = []
	for p in _panels:
		counts.append(1 if panel_first > counts.size() else 0)
	var left := budget - panel_first
	for i in _panels.size():
		if counts[i] == 0:
			break
		var n := clampi(roundi(_panels[i][3] / maxf(_panels[i][2], 1e-3)), 1, 4)
		var add := mini(n - 1, left)
		counts[i] += add
		left -= add
	# 本物の光は先頭から使うので、面の光を前に並べる (モデルにもともとある光は後ろ)
	for i in _panels.size():
		if counts[i] > 0:
			_make_panel(_panels[i][0], _panels[i][1], _panels[i][2], _panels[i][3], counts[i], _panels[i][4])
	_build_emit()
	_lights.append_array(old_l)
	_base_energy.append_array(old_e)


## 「配置」のエリアライト (-Y へ) と投光器 (-Z へ)
func _make_own(o: Dictionary) -> void:
	var xf: Transform3D = o.xf
	var energy := float(o.w) / (PI * PI)
	var n0 := _lights.size()
	if o.kind == "panel":
		_make_panel(Transform3D(xf.basis * Basis.from_scale(Vector3(o.a, 0.001, o.b)), xf.origin), 1, minf(o.a, o.b), maxf(o.a, o.b), 1, float(o.w), false)
	else:
		var s := SpotLight3D.new()
		s.spot_angle = float(o.angle)
		s.spot_angle_attenuation = 0.6
		s.spot_range = clampf(4.0 * sqrt(float(o.w)), 5.0, 120.0)
		s.transform = xf
		_add(s, energy, 0.3)
	for i in range(n0, _lights.size()):
		_lights[i].light_color = o.color


func _make_panel(xf: Transform3D, lo: int, a: float, b: float, n: int, watt: float, use_all := true) -> void:
	var s := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
	var size := sqrt(a * b)
	# 明るさ: パワー P [W] の面光源は、正面への光度が P/π。Godot の拡散は 1/π を掛けないので、さらに π で割る。
	# パワーが分からなければ面の大きさから (1 m² あたり同じくらい)。区画に分けたら等分
	var w := area_w if area_w > 0.0 and use_all else watt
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
	if not _overlays.is_empty():
		_build_emit.call_deferred()  # 影の焼き付けは画面に出てから
	if _shadows > 0:
		get_viewport().positional_shadow_atlas_size = 2048


## 夜の度合い: 太陽の高さ [度] から。日の入り前後で点く
func set_sun_elevation(deg: float) -> void:
	_night = GlowMaterials.night_of(deg)
	_apply()


func set_quality(q: int) -> void:
	_limit = MAX_LIGHTS[clampi(q, 0, 2)]
	_shadows = MAX_SHADOWS[clampi(q, 0, 2)]
	_q = q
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
	# 光る面の照明: 夜だけ足し描きする (昼は材質から外して、描く手間を無くす)
	var st := b * _night
	var on := st > 0.005 and not _overlays.is_empty()
	if on != _overlay_on:
		_overlay_on = on
		for k in _mats.size():
			_mats[k].next_pass = _overlays[k] if on else null
		set_process(on)
	for o in _overlays:
		o.set_shader_parameter("strength", st)
	if on:
		_process(0.0)
