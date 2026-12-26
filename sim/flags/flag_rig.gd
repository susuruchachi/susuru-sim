class_name FlagRig
extends Node3D
## 船の旗を描いて動かす: 旗のワイヤー (「配置」の "halyard")、信号旗、画像の旗、モデルに入っていた旗 (ModelFlags)。
## 船の見た目のノード (船の座標) の子。旗は見かけの風 (風 − 船の速さ) に流れ、弱い風では垂れる。
## ワイヤーの記録: {kind: "halyard", pos: 上端, pos2: 下端 (モデルの座標), size: 旗の大きさ [倍],
##   img: 画像 (FlagImage.pack の文字。無ければ信号旗用), up: 画像の旗を揚げているか, flip: 画像の左右を逆に}

const SPACE := 1.06      # 旗と旗の間 (高さの倍)
const GROUP_GAP := 0.8   # 組と組の間 (高さの倍)

var get_wind := func() -> Vector3: return Vector3.ZERO
var get_velocity := func() -> Vector3: return Vector3.ZERO
var get_hidden := func() -> bool: return false

## 揚げている (揚げようとしている) 信号
var code := ""
var length := 50.0
## ワイヤー: {top, bot, size, tex, aspect, up, r (揚がり具合 0〜1), flags: [{mi, at, asp}], code, want, line}
var lines: Array = []

var _signal_mat: ShaderMaterial
var _mats: Array = []   # [材質, …] 毎コマ波を進める
var _model_flags: Array = []
var _phase := 0.0
var _app := Vector3.ZERO
var _first := true
var _auto := Callable()

static var _meshes := {}
static var _rope: StandardMaterial3D


static func cloth(tex: Texture2D, cut := 0.5) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://sim/flags/cloth_flag.gdshader")
	m.set_shader_parameter("u_tex", tex)
	m.set_shader_parameter("u_cut", cut)
	return m


func _init() -> void:
	name = "FlagRig"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # 毎コマ動かす
	_signal_mat = cloth(FlagCode.texture())


## auto = 信号旗用のワイヤーを決めていないときに [上端, 下端] を返す関数 (信号を揚げるときに初めて呼ぶ)。model があれば、モデルに入っている旗も作る
func setup(items: Array, mt: Transform3D, loa: float, auto := Callable(), model: Node3D = null) -> void:
	length = loa
	_auto = auto
	set_lines(items, mt)
	for d in _model_flags:
		d.mi.queue_free()
	_model_flags.clear()
	if model:
		for d: Dictionary in ModelFlags.build(model, mt, items):
			var mi := MeshInstance3D.new()
			mi.mesh = d.mesh
			for i in d.mats.size():
				mi.set_surface_override_material(i, d.mats[i])
			_dress(mi)
			_model_flags.append({"mi": mi, "f": d.frame, "mats": d.mats})
	_collect()
	_update(0.0)


## ワイヤーを作り直す。揚げていた信号・画像の旗は、揚がり具合を引き継ぐ
func set_lines(items: Array, mt: Transform3D) -> void:
	var was := lines.filter(func(l): return not l.img.is_empty()).map(func(l): return [l.top, l.r])
	for l in lines:
		_free_line(l)
	lines.clear()
	for it: Dictionary in items:
		if it.get("kind") == "halyard" and it.get("pos2") is Array:
			var img := FlagImage.load_tex(it.img) if String(it.get("img", "")) != "" else {}
			lines.append({"top": mt * Fittings.v3(it.pos), "bot": mt * Fittings.v3(it.pos2), "size": float(it.get("size", 1.0)),
				"img": img, "up": bool(it.get("up", true)), "flip": bool(it.get("flip", false))})
	for l in lines:
		l["flags"] = []
		l["code"] = ""
		l["r"] = 0.0
		l["line"] = _rope_mesh(l.top, l.bot)
		if not l.img.is_empty():
			var m := cloth(l.img.tex)
			l["mat"] = m
			var mi := MeshInstance3D.new()
			mi.mesh = _grid(Rect2(1, 0, -1, 1) if l.flip else Rect2(0, 0, 1, 1), ModelFlags.phase_of(l.top))
			mi.material_override = m
			_dress(mi)
			l.flags.append({"mi": mi, "at": 0.0, "asp": l.img.aspect})
			l["n"] = 1.0
			l["r"] = 1.0 if l.up else 0.0
			for o in was:
				if (o[0] as Vector3).is_equal_approx(l.top):
					l.r = o[1]
	_assign()
	for l in lines:
		if l.img.is_empty():
			_hoist(l, l.want)
			l.r = 1.0
	_collect()
	_update(0.0)


## 信号を揚げる ("" = 降ろす)。now: すぐに揚がった所から
func set_code(c: String, now := false) -> void:
	code = c
	_assign()
	if now:
		for l in lines:
			if l.img.is_empty():
				_hoist(l, l.want)
				l.r = 1.0


## 画像の旗を揚げる・降ろす (n 本目のワイヤー)
func set_up(n: int, on: bool) -> void:
	if n < lines.size():
		lines[n].up = on


## 信号の組を、信号旗用のワイヤーに順に割り当てる (足りなければ同じワイヤーに間をあけて続ける)
func _assign() -> void:
	var sig := lines.filter(func(l): return l.img.is_empty())
	if sig.is_empty() and code != "" and _auto.is_valid():
		var a: Array = _auto.call()
		if a.size() == 2:
			sig = [{"top": a[0], "bot": a[1], "size": 1.0, "img": {}, "up": true, "flip": false, "flags": [], "code": "", "r": 0.0, "n": 1.0}]
			lines.append(sig[0])
	for l in sig:
		l["want"] = ""
	var i := 0
	for g in code.split(" ", false):
		if sig.is_empty():
			return
		var l: Dictionary = sig[i % sig.size()]
		l.want = g if l.want == "" else l.want + " " + g
		i += 1


func _hoist(l: Dictionary, c: String) -> void:
	for f in l.flags:
		f.mi.queue_free()
	l.flags = []
	l.code = c
	var at := 0.0
	for g in c.split(" ", false):
		if at > 0.0:
			at += GROUP_GAP
		for ch in FlagCode.hoist(g):
			var mi := MeshInstance3D.new()
			mi.mesh = _grid(FlagCode.uv(ch), fposmod(ModelFlags.phase_of(l.top) + at * 0.031, 1.0))
			mi.material_override = _signal_mat
			_dress(mi)
			l.flags.append({"mi": mi, "at": at, "asp": FlagCode.aspect(ch)})
			at += SPACE
	l["n"] = maxf(at - SPACE + 1.0, 1.0)


## 旗の高さ [m]: 船の大きさに合わせ、ワイヤーに入りきらなければ縮める
func flag_height(l: Dictionary) -> float:
	var h: float = clampf(0.011 * length, 0.3, 2.4) * l.size
	if not l.img.is_empty():
		h *= 1.3
	return minf(h, 0.96 * l.top.distance_to(l.bot) / l.n)


func _dress(mi: MeshInstance3D) -> void:
	mi.custom_aabb = AABB(Vector3(-0.3, -1.3, -1.5), Vector3(1.6, 2.6, 3.0))
	mi.visibility_range_end = maxf(length * 25.0, 1500.0)
	# 影を落とさせると、波打つ布が自分の影でまだらになる
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _free_line(l: Dictionary) -> void:
	for f in l.flags:
		f.mi.queue_free()
	if l.has("line"):
		l.line.queue_free()


func _collect() -> void:
	_mats = [_signal_mat]
	for l in lines:
		if l.has("mat"):
			_mats.append(l.mat)
	for d in _model_flags:
		_mats.append_array(d.mats)


func _process(delta: float) -> void:
	_update(delta)


func _update(delta: float) -> void:
	var inv := global_transform.basis.orthonormalized().inverse() if is_inside_tree() else Basis.IDENTITY
	# 見かけの風 (船の座標)
	var want: Vector3 = inv * ((get_wind.call() as Vector3) - (get_velocity.call() as Vector3))
	_app = want if _first else _app.lerp(want, 1.0 - exp(-delta / 0.8))
	_first = false
	var down := inv * Vector3.DOWN
	var flat := _app - down * _app.dot(down)
	var v := flat.length()
	var dir := flat / v if v > 0.05 else inv * Vector3(0, 0, 1)
	# 風の力 (∝ V²) と布の重さのつり合い: 4 m/s で 45°、8 m/s で 14° 垂れる
	var droop := minf(atan(pow(4.0 / maxf(v, 0.1), 2.0)), deg_to_rad(74.0))
	_phase = fposmod(_phase + delta * (1.2 + 1.1 * minf(v, 20.0)), TAU * 1000.0)
	var amp := lerpf(0.075, 0.05, smoothstep(6.0, 18.0, v))
	for m: ShaderMaterial in _mats:
		m.set_shader_parameter("u_phase", _phase)
		m.set_shader_parameter("u_amp", amp)
	# 風に合わせて少し左右に振れる
	var swing := 0.07 * sin(_phase * 0.31) + 0.04 * sin(_phase * 0.73 + 1.0)
	var hidden: bool = get_hidden.call()
	for l in lines:
		_step_line(l, delta, hidden)
		_place_line(l, dir, down, droop, swing)
	for d in _model_flags:
		var f: Dictionary = d.f
		_place(d.mi, f.o, f.y, f.w, f.h, dir, down, droop, swing)


func _step_line(l: Dictionary, delta: float, hidden: bool) -> void:
	var len: float = l.top.distance_to(l.bot)
	var rate := delta / clampf(len / 3.0, 2.0, 7.0)
	if not l.img.is_empty():
		l.r = move_toward(l.r, 1.0 if l.up and not hidden else 0.0, rate)
		return
	var w: String = "" if hidden else l.want
	if l.code != w:
		l.r = move_toward(l.r, 0.0, rate * 1.8)
		if l.r <= 0.0 or l.flags.is_empty():
			_hoist(l, w)
			l.r = 0.0
	else:
		l.r = move_toward(l.r, 1.0, rate)


func _place_line(l: Dictionary, dir: Vector3, down: Vector3, droop: float, swing: float) -> void:
	if l.flags.is_empty():
		return
	var h := flag_height(l)
	var y: Vector3 = (l.top - l.bot).normalized()
	var low: float = (1.0 - smoothstep(0.0, 1.0, l.r)) * maxf(l.top.distance_to(l.bot) - h * l.n, 0.0)
	for f in l.flags:
		f.mi.visible = l.r > 0.0
		_place(f.mi, l.top - y * (low + (f.at + 1.0) * h), y, h * f.asp, h, dir, down, droop, swing)


## 旗 1 枚を置く: o = 竿側の下の角、y = 竿の向き
func _place(mi: MeshInstance3D, o: Vector3, y: Vector3, w: float, h: float, dir: Vector3, down: Vector3, droop: float, swing: float) -> void:
	var x := (dir.rotated(-down, swing) * cos(droop) + down * sin(droop)).normalized()
	var n := x.cross(y)
	if n.length_squared() < 0.02:   # 竿と風が同じ向き
		x = (x + down.cross(dir) * 0.4).normalized()
		n = x.cross(y)
	mi.transform = Transform3D(Basis(x * w, y * h, n.normalized()), o)


## 旗の布 (x・y とも 0〜1 の格子)。r = 絵の範囲。頂点色の a に波のずれを入れる
static func _grid(r: Rect2, phase: float) -> ArrayMesh:
	var key := [r, snappedf(phase, 0.004)]
	if _meshes.has(key):
		return _meshes[key]
	const NX := 14
	const NY := 4
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3(0, 0, 1))
	st.set_color(Color(1, 1, 1, phase))
	for j in NY + 1:
		for i in NX + 1:
			var p := Vector2(float(i) / NX, float(j) / NY)
			st.set_uv(r.position + r.size * Vector2(p.x, 1.0 - p.y))
			st.add_vertex(Vector3(p.x, p.y, 0.0))
	for j in NY:
		for i in NX:
			var a := j * (NX + 1) + i
			for k in [a, a + NX + 1, a + 1, a + 1, a + NX + 1, a + NX + 2]:
				st.add_index(k)
	if _meshes.size() > 400:
		_meshes.clear()
	_meshes[key] = st.commit()
	return _meshes[key]


func _rope_mesh(a: Vector3, b: Vector3) -> MeshInstance3D:
	if _rope == null:
		_rope = StandardMaterial3D.new()
		_rope.albedo_color = Color(0.32, 0.3, 0.27)
		_rope.roughness = 0.9
	var m := CylinderMesh.new()
	m.top_radius = clampf(length * 0.00012, 0.008, 0.03)
	m.bottom_radius = m.top_radius
	m.height = maxf(a.distance_to(b), 0.01)
	m.radial_segments = 5
	m.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = _rope
	mi.visibility_range_end = 600.0
	var y := (a - b).normalized() if a.distance_to(b) > 0.01 else Vector3.UP
	var x := y.cross(Vector3.BACK if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	mi.transform = Transform3D(Basis(x, y, x.cross(y)), (a + b) * 0.5)
	add_child(mi)
	return mi


## ワイヤーを決めていないときの場所: いちばん高い所 (マストの先) の少し下から、右舷の甲板の上へ。
## deck = 甲板の高さ
static func auto_line(model: Node3D, mt: Transform3D, beam: float, deck: float) -> Array:
	var top := Vector3(0, deck + 3.0, 0)
	# 箱の上端がいちばん高い部品の頂点だけを見る
	var best: MeshInstance3D = null
	var hi := -INF
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh and mi.visible:
			var y := (mt * ShipAppendages.rel_xf(mi, model) * mi.mesh.get_aabb()).end.y
			if y > hi:
				hi = y
				best = mi
	if best:
		var xf := mt * ShipAppendages.rel_xf(best, model)
		for s in best.mesh.get_surface_count():
			var v: PackedVector3Array = best.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			for i in range(0, v.size(), maxi(v.size() / 100000, 1)):
				var q := xf * v[i]
				if q.y > top.y:
					top = q
	var h := top.y - deck
	return [Vector3(top.x + minf(0.12 * beam, 0.1 * h), deck + 0.9 * h, top.z), Vector3(top.x + minf(0.36 * beam, 0.4 * h), deck + minf(0.18 * h, 3.0), top.z + 0.06 * h)]
