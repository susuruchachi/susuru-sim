class_name FleetStand
extends Resource
## 保存した乗り物 1 台の「写し」: まわりを自動で航行・飛行させるための、軽い見た目と、動きに要る数字だけ。
## 本物のモデルは三角形が何十万もあり、材質も何十もあるので、材質ごとに 1 つの網にまとめ、三角形と画像を減らす。
## 作るのに数秒〜数十秒かかるので、別スレッドで作って user://tiles/fleet/ に取っておく (地図の控えと同じく、消えてもまた作れる)。
## 座標は、船 = 水線の中央が原点、飛行機・宇宙船 = 重心が原点。前 = -Z

const DIR := "user://tiles/fleet"
## 作り方を変えたら増やす (古い写しは使われなくなり、StorageCare が片付ける)
const VERSION := 1
## 画像の大きさの合計 [画素] と、1 枚の長い辺の範囲
const TEX_TOTAL := 6.0e6
const TEX_MAX := 1024
const TEX_MIN := 128
## 画像を持つ材質の数の上限。超えた分は平均の色で塗る
const MAX_TEX := 24

@export var kind := "ship"
@export var mesh: ArrayMesh
@export var length := 100.0
@export var beam := 15.0
@export var draft := 5.0
@export var freeboard := 5.0
@export var mass := 1.0e6
## 走る・飛ぶ速さ [m/s]
@export var speed := 6.0
@export var model_xf := Transform3D.IDENTITY
## 飛行機: 浮き上がる速さ・着陸の速さ [m/s]、地上での重心の高さ [m] と機首上げ [rad]
@export var v_rotate := 0.0
@export var v_approach := 0.0
@export var stand_h := 0.0
@export var stand_pitch := 0.0
## 滑走路を使える (車輪がある)、ヘリコプターなど、重力場機関 (空中を進める宇宙船)
@export var wheels := false
@export var heli := false
@export var gravity := false

## 記録から (写しには入れない。名前などを変えても作り直さなくてよい)
var id := ""
var title := ""
var ship_class := "power"
var funnels: Array = []


static func tri_budget() -> int:
	return 60000 if OS.has_feature("mobile") else 100000


## 写しの名前: モデルの中身と、形・大きさに関わる設定が同じなら同じ
static func key_of(rec: Dictionary) -> String:
	var k := [VERSION, tri_budget(), rec.get("model", {}).get("sha256", ""), rec.get("kind", ""), rec.get("ship", {}), rec.get("plane", {}),
		rec.get("sub", {}).get("on", null), rec.get("dae_scale_fix", [])]
	return JSON.stringify(k).sha256_text().left(32)


## 写しを返す。無ければモデルを読んで作る (別スレッドで呼ぶ)。できなければ null
static func fetch(rec: Dictionary) -> FleetStand:
	var file := DIR.path_join(key_of(rec) + ".res")
	var s: FleetStand
	if FileAccess.file_exists(file):
		s = ResourceLoader.load(file, "", ResourceLoader.CACHE_MODE_IGNORE) as FleetStand
	if s == null or s.mesh == null:
		s = bake(rec)
		if s == null:
			return null
		DirAccess.make_dir_recursive_absolute(DIR)
		ResourceSaver.save(s, file, ResourceSaver.FLAG_COMPRESS)
	s.id = String(rec.get("id", ""))
	s.title = String(rec.get("name", ""))
	s.ship_class = String(rec.get("ship_class", "power"))
	s.funnels = rec.get("funnels", [])
	return s


static func bake(rec: Dictionary) -> FleetStand:
	var path := VehicleLibrary.model_path(rec.get("model", {}))
	if path == "":
		return null
	var knd := Flight.kind_of(rec)
	ModelLoader.begin_side(rec.get("dae_scale_fix", []) if knd == "ship" else [], TEX_MAX)
	var m := ModelLoader.load_model(path)
	ModelLoader.end_side()
	if m == null:
		return null
	var s := FleetStand.new()
	s.kind = knd
	var ok := s._fit_ship(m, rec) if knd == "ship" else s._fit_craft(m, rec)
	if ok:
		s.mesh = pack(m, s.model_xf, tri_budget())
	m.free()
	return s if ok and s.mesh and s.mesh.get_surface_count() > 0 else null


func _fit_ship(m: Node3D, rec: Dictionary) -> bool:
	ModelPanel.remove_sea_planes(m)
	var a := HullAnalyzer.from_model(m)
	ModelPanel._set_analyzer(a, ModelPanel.want_from_record(rec))
	a.submarine = bool(rec.get("sub", {}).get("on", SubParts.model_is_submarine(m)))
	var h := a.analyze(false)
	if h == null:
		return false
	length = h.length_overall
	beam = h.beam
	draft = h.draft
	freeboard = h.freeboard
	mass = h.mass
	speed = clampf(0.75 * h.design_speed, 1.5, 17.0)
	model_xf = h.model_transform
	return true


func _fit_craft(m: Node3D, rec: Dictionary) -> bool:
	var a := AircraftAnalyzer.from_model(m)
	a.cfg = Flight.cfg_from(rec.get("plane", {}))
	var build: Dictionary = (rec.get("plane", {}).get("build", {}) as Dictionary).duplicate(true)
	var p: AircraftSpec
	if kind == "spacecraft":
		var nm := String(rec.get("name", ""))
		if not RocketBuilder.is_tb3(nm) and RocketBuilder.is_tb3(String(rec.get("model", {}).get("name", ""))):
			nm = "Thunderbird3"
		p = RocketBuilder.from_model(a._tris, nm, a.cfg)
	else:
		p = a.analyze() if build.is_empty() else PlaneConfig.to_spec(build, a)
	if p == null:
		return false
	model_xf = p.model_transform
	length = p.length
	beam = p.span
	mass = p.mass
	gravity = p.rocket != null and not p.rocket.gravity.is_empty()
	if p.rocket:
		speed = 90.0
		return true
	heli = p.heli or p.surfaces.is_empty()
	var stall := maxf(p.stall_clean, 1.0)
	speed = clampf(0.65 * p.vmax, 12.0, 60.0) if heli else clampf(0.65 * p.vmax, 1.4 * stall, 240.0)
	v_rotate = maxf(p.v_rotate, 0.9 * stall)
	v_approach = maxf(p.v_approach, 0.9 * stall)
	wheels = not heli and p.wheels.size() >= 2 and v_rotate > 3.0
	if wheels:
		# 前後の車輪が両方着くときの傾き (尾輪式は機首が上がる) と、重心の高さ
		var f: Vector3 = p.wheels[0].pos
		var b := f
		for w in p.wheels:
			f = w.pos if w.pos.z < f.z else f
			b = w.pos if w.pos.z > b.z else b
		stand_pitch = clampf(atan2(b.y - f.y, maxf(b.z - f.z, 0.1)), -0.3, 0.3)
		stand_h = maxf(-(f.y * cos(stand_pitch) - f.z * sin(stand_pitch)) - 0.5 * p.gear_sink, 0.1)
	return true


# ---------------------------------------------------------------- 見た目をまとめる

## model の三角形を材質ごとにまとめて、budget 枚くらいに減らした 1 つの網にする
static func pack(model: Node3D, xf: Transform3D, budget: int) -> ArrayMesh:
	var groups := {}
	_gather(model, xf, groups, true)
	var total := 0
	var texs := []
	for g: Dictionary in groups.values():
		total += g.i.size() / 3
		if g.tex:
			texs.append(g)
	if total == 0:
		return null
	texs.sort_custom(func(a, b): return a.i.size() > b.i.size())
	var side := clampi(int(sqrt(TEX_TOTAL / maxi(mini(texs.size(), MAX_TEX), 1))), TEX_MIN, TEX_MAX)
	var made := {}
	for k in texs.size():
		var g: Dictionary = texs[k]
		if not made.has(g.tex):
			made[g.tex] = _small(g.tex, side if k < MAX_TEX else 1)
		g.small = made[g.tex]
	var out := ArrayMesh.new()
	for g: Dictionary in groups.values():
		if g.i.size() >= 3 and out.get_surface_count() < RenderingServer.MAX_MESH_SURFACES:
			_add_group(out, g, float(budget) / total)
	return out


static func _small(tex: Texture2D, side: int) -> Texture2D:
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	img = img.duplicate()
	if img.is_compressed() and img.decompress() != OK:
		return tex
	ModelImages.fit(img, side)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _gather(n: Node, xf: Transform3D, groups: Dictionary, is_root := false) -> void:
	var t := xf
	if n is Node3D and not is_root:
		if not (n as Node3D).visible:
			return
		t = xf * (n as Node3D).transform
	var mi := n as MeshInstance3D
	if mi and mi.mesh:
		for s in mi.mesh.get_surface_count():
			if mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			_add_surface(mi.mesh.surface_get_arrays(s), mi.get_active_material(s) as BaseMaterial3D, t, groups)
	for c in n.get_children():
		_gather(c, t, groups)


static func _add_surface(a: Array, m: BaseMaterial3D, t: Transform3D, groups: Dictionary) -> void:
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	if v.is_empty():
		return
	var col := Color(0.8, 0.8, 0.8)
	var tex: Texture2D
	var clear := 0          # 1 = 半透明、2 = 画像の透明な所を抜く
	var glow := Color.BLACK
	var glow_tex: Texture2D
	var metal := false
	var rough := 0.7
	if m:
		col = GlowMaterials.albedo_of(m)
		tex = m.albedo_texture
		if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			clear = 2 if tex else (1 if col.a < 0.95 else 0)
		if m.emission_enabled:
			glow = m.emission * GlowMaterials.energy_of(m)
			glow_tex = m.emission_texture
		metal = m.metallic > 0.5
		rough = snappedf(m.roughness, 0.25)
	if clear != 1:
		col.a = 1.0
	var key := [tex, clear, glow, glow_tex, metal, rough]
	if not groups.has(key):
		groups[key] = {"tex": tex, "small": null, "clear": clear, "glow": glow, "glow_tex": glow_tex, "metal": metal, "rough": rough,
			"v": PackedVector3Array(), "n": PackedVector3Array(), "u": PackedVector2Array(), "c": PackedColorArray(), "i": PackedInt32Array()}
	var g: Dictionary = groups[key]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(v.size() - v.size() % 3))
	idx = idx.duplicate()
	var w := t * v
	if t.basis.determinant() < 0.0:
		for k in range(0, idx.size() - 2, 3):
			var q := idx[k]
			idx[k] = idx[k + 1]
			idx[k + 1] = q
	var nr := PackedVector3Array()
	if a[Mesh.ARRAY_NORMAL] != null:
		nr = Transform3D(t.basis.inverse().transposed(), Vector3.ZERO) * (a[Mesh.ARRAY_NORMAL] as PackedVector3Array)
		for k in nr.size():
			nr[k] = nr[k].normalized()
	else:
		nr.resize(w.size())
		for k in range(0, idx.size() - 2, 3):
			var f := (w[idx[k + 2]] - w[idx[k]]).cross(w[idx[k + 1]] - w[idx[k]])
			for j in 3:
				nr[idx[k + j]] += f
		for k in nr.size():
			nr[k] = nr[k].normalized()
	var uv := PackedVector2Array()
	if a[Mesh.ARRAY_TEX_UV] != null:
		uv = a[Mesh.ARRAY_TEX_UV]
		if m and (m.uv1_scale != Vector3.ONE or m.uv1_offset != Vector3.ZERO):
			uv = Transform2D(Vector2(m.uv1_scale.x, 0), Vector2(0, m.uv1_scale.y), Vector2(m.uv1_offset.x, m.uv1_offset.y)) * uv
	uv.resize(w.size())
	var cs := PackedColorArray()
	cs.resize(w.size())
	cs.fill(col)
	if m and m.vertex_color_use_as_albedo and a[Mesh.ARRAY_COLOR] != null:
		var vc: PackedColorArray = a[Mesh.ARRAY_COLOR]
		for k in cs.size():
			cs[k] = col * (vc[k] if m.vertex_color_is_srgb else vc[k].linear_to_srgb())
	var base: int = g.v.size()
	if base > 0:
		for k in idx.size():
			idx[k] += base
	g.v.append_array(w)
	g.n.append_array(nr)
	g.u.append_array(uv)
	g.c.append_array(cs)
	g.i.append_array(idx)


## まとめた 1 組を面にする。keep: 残す三角形の割合 (1 以上ならそのまま)。遠くで使う粗い形 (LOD) も付ける
static func _add_group(out: ArrayMesh, g: Dictionary, keep: float) -> void:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = g.v
	a[Mesh.ARRAY_NORMAL] = g.n
	if g.tex or g.glow_tex:
		a[Mesh.ARRAY_TEX_UV] = g.u
	a[Mesh.ARRAY_COLOR] = g.c
	a[Mesh.ARRAY_INDEX] = g.i
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, a)
	im.generate_lods(25.0, 60.0, [])
	var want := int(g.i.size() / 3 * keep)
	var idx: PackedInt32Array = g.i
	var from := 0
	while keep < 1.0 and idx.size() / 3 > want and from < im.get_surface_lod_count(0):
		idx = im.get_surface_lod_indices(0, from)
		from += 1
	if keep < 1.0 and idx.size() / 3 > want * 1.5:
		idx = _biggest(g.v, idx, maxi(int(want * 1.5), 50))
		from = im.get_surface_lod_count(0)
	var lods := {}
	for k in range(from, im.get_surface_lod_count(0)):
		lods[im.get_surface_lod_size(0, k)] = im.get_surface_lod_indices(0, k)
	# 使わなくなった頂点を捨てる
	var map := PackedInt32Array()
	map.resize(g.v.size())
	map.fill(-1)
	var b := [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray()]
	var lists: Array = [idx] + lods.values()
	for q in lists.size():
		var l: PackedInt32Array = lists[q]
		for k in l.size():
			var o := l[k]
			if map[o] < 0:
				map[o] = b[0].size()
				b[0].append(g.v[o])
				b[1].append(g.n[o])
				b[2].append(g.u[o])
				b[3].append(g.c[o])
			l[k] = map[o]
		lists[q] = l
	var ks := lods.keys()
	for q in ks.size():
		lods[ks[q]] = lists[q + 1]
	a[Mesh.ARRAY_VERTEX] = b[0]
	a[Mesh.ARRAY_NORMAL] = b[1]
	if a[Mesh.ARRAY_TEX_UV] != null:
		a[Mesh.ARRAY_TEX_UV] = b[2]
	a[Mesh.ARRAY_COLOR] = b[3]
	a[Mesh.ARRAY_INDEX] = lists[0]
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], lods)
	out.surface_set_material(out.get_surface_count() - 1, _material(g))


## 面積の大きい順に n 枚だけ残す (部品がばらばらで、つなげて減らせない形のとき。細かい手すりなどから消える)
static func _biggest(v: PackedVector3Array, idx: PackedInt32Array, n: int) -> PackedInt32Array:
	var area := PackedFloat32Array()
	for k in range(0, idx.size() - 2, 3):
		area.append((v[idx[k + 1]] - v[idx[k]]).cross(v[idx[k + 2]] - v[idx[k]]).length_squared())
	if area.size() <= n:
		return idx
	var s := area.duplicate()
	s.sort()
	var lim := s[s.size() - n]
	var out := PackedInt32Array()
	for k in area.size():
		if area[k] >= lim:
			out.append_array(idx.slice(k * 3, k * 3 + 3))
	return out


static func _material(g: Dictionary) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.albedo_texture = g.small
	m.roughness = g.rough
	m.metallic = 0.6 if g.metal else 0.0
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if g.clear == 1:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	elif g.clear == 2:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	if g.glow != Color.BLACK or g.glow_tex:
		m.emission_enabled = true
		m.emission = g.glow
		if g.glow_tex:
			m.emission_texture = g.small if g.glow_tex == g.tex else _small(g.glow_tex, 256)
	return m


## 見た目の節。range_k: 全長の何倍まで描くか
func visual(range_k: float, near: float, far: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.visibility_range_end = clampf(length * range_k, near, far)
	GlowMaterials.register(mi)
	return mi
