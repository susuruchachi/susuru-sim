class_name FleetStand
extends Resource
## 保存した乗り物 1 台の「写し」: まわりを自動で航行・飛行させるための、軽い見た目と、動きに要る数字だけ。
## 本物のモデルは三角形が何十万もあり、材質も何十もあるので、材質ごとに 1 つの網にまとめ、三角形と画像を減らす。
## 作るのに数秒〜数十秒かかるので、別スレッドで作って user://tiles/fleet/ に取っておく (地図の控えと同じく、消えてもまた作れる)。
## 座標は、船 = 水線の中央が原点、飛行機・宇宙船 = 重心が原点。前 = -Z

const DIR := "user://tiles/fleet"
## 作り方を変えたら増やす (古い写しは使われなくなり、StorageCare が片付ける)
const VERSION := 3
## 画像の大きさの合計 [画素] と、1 枚の長い辺の範囲
const TEX_TOTAL := 6.0e6
const TEX_MAX := 1024
const TEX_MIN := 128
## 画像を持つ材質の数の上限。超えた分は平均の色で塗る
const MAX_TEX := 24
## 三角形が多すぎるとき、形のずれをどこまで許すか (乗り物の大きさに対する割合)。順に試す
const COARSE := [0.0, 0.0006, 0.0015]
## 遠くで使う粗い形のずれ [大きさに対する割合]。これより細い部品も、そこからは描かない
const FAR := [0.0006, 0.0015, 0.004, 0.01, 0.025]
## 表面積の合計に対してこれより広いつながりは、三角形が多くても捨てない (船体・上部構造・煙突など)
const WIDE := 0.0006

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
## 動く部品 (スクリュー・外輪・舵・プロペラ・ローター・脚): {kind, pivot, axis, dir, radius, deg, hide, mesh}
@export var parts: Array = []
## 回るプロペラの薄い円: {xf, size}
@export var discs: Array = []
## 炎の出る口: {pos, dir (推力の向き), r, look (rocket / burner / gravity3 / gwave), twist, len, tint}
@export var jets: Array = []
## モデルに作ってある航行灯 (NavLamps.find)
@export var nav: Array = []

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
		rec.get("sub", {}).get("on", null), rec.get("dae_scale_fix", []), rec.get("axes", {}),
		"win2", _windows(rec)]
	return JSON.stringify(k).sha256_text().left(32)


## 窓の光らせ方に関わる設定
static func _windows(rec: Dictionary) -> Dictionary:
	var l: Dictionary = rec.get("lights", {}) if rec.get("lights") is Dictionary else {}
	return {"windows": l.get("windows", {}), "win_k": l.get("win_k", 1.0), "win_tint": l.get("win_tint", 0)}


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
		if knd == "ship":
			WindowFinder.split(m, s.model_xf)
		WindowGlow.apply(m, _windows(rec), knd == "plane", false)
		if knd == "ship":
			s.nav = NavLamps.find(m, s.model_xf)
		s.mesh = pack(m, s.model_xf, tri_budget(), s.parts)
	m.free()
	s.parts = s.parts.filter(func(p: Dictionary) -> bool: return p.get("mesh") != null)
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
	ShipAppendages.overrides_from_dict(m, rec.get("axes", {}) if rec.get("axes") is Dictionary else {})
	var root := _stage(m)
	var ap := ShipAppendages.new()
	ap.setup(root, m, length, draft)
	for p: Dictionary in ap.parts:
		_part(p, float(p.get("dir", 1.0)))
	_unstage(root, m)
	return true


## 部品を調べるあいだだけ、モデルを船・機体の座標の節の下に置く
func _stage(m: Node3D) -> Node3D:
	var root := Node3D.new()
	m.transform = model_xf
	root.add_child(m)
	return root


func _unstage(root: Node3D, m: Node3D) -> void:
	root.remove_child(m)
	root.free()


## 同じ軸で同じだけ動くもの (脚の支柱と車輪など) は 1 つにまとめる。owners: 動かす節か [骨組み, 骨]
func _part(p: Dictionary, dir: float) -> void:
	var owner: Variant = p.node if p.has("node") else [p.sk, p.bone]
	var hide: bool = p.kind == "gear" and not (p.has("sk") and p.has("deg"))
	var deg := float(p.get("deg", rad_to_deg(1.5)))
	for q in parts:
		if q.kind == p.kind and q.dir == dir and q.deg == deg and q.hide == hide and q.pivot.is_equal_approx(p.pivot) and q.axis.is_equal_approx(p.axis.normalized()):
			q.owners.append(owner)
			return
	parts.append({"kind": p.kind, "pivot": p.pivot, "axis": (p.axis as Vector3).normalized(), "dir": dir, "radius": float(p.get("radius", 1.0)),
		"deg": deg, "hide": hide, "owners": [owner]})


## 飛行機のプロペラ・ローター・引き込む脚
func _craft_parts(m: Node3D, p: AircraftSpec) -> void:
	var root := _stage(m)
	var pp := PlaneParts.new()
	pp.setup(root, m, p)
	for q: Dictionary in pp.parts:
		if not q.has("still") and (q.kind in ["prop", "rotor"] or q.kind == "gear" and p.retract):
			_part(q, 1.0 if q.kind != "rotor" or q.axis == Vector3.UP else 3.0)
	for d: MeshInstance3D in pp.discs:
		discs.append({"xf": d.transform, "size": (d.mesh as QuadMesh).size.x})
	_unstage(root, m)


func _craft_jets(p: AircraftSpec) -> void:
	if p.rocket:
		var st: Variant = p.rocket.stages[0]
		for n: Dictionary in st.nozzles:
			var type := String(n.get("type", p.rocket.gravity.get("type", "")))
			var grav := GravityFx.LEN.has(type)
			var tw := int(n.get("twist", 0))
			jets.append({"pos": n.pos, "dir": n.get("dir", Vector3.FORWARD), "r": float(n.r), "look": type if grav else "rocket",
				"twist": tw if tw != 0 else int(p.rocket.gravity.get("twist", 1)) * (-1 if n.pos.x < -0.01 else 1),
				"len": st.plume * (1.2 if type == "nuclear" else 1.0), "tint": RocketBuilder.NUCLEAR if type == "nuclear" else st.tint})
		return
	var size := maxf(maxf(p.length, p.span), 2.0)
	for e: AircraftSpec.Motor in p.engines:
		var k := e.kind if e.kind >= 0 else int(p.power_kind)
		if k == AircraftSpec.Power.ROCKET or e.ab > 0.0:
			jets.append({"pos": e.pos, "dir": e.dir, "r": PlaneExtras.nozzle(e.plume_w, e.thrust, size) * (e.plume_scale if e.plume_w <= 0.0 else 1.0),
				"look": "rocket" if k == AircraftSpec.Power.ROCKET else "burner", "twist": 1, "len": e.plume_len, "tint": e.tint})
	# 同じ口にいくつもエンジンを重ねた機体 (段階ごとの出力など) は、炎を 1 本にする。ロケット・長い炎を残す
	jets.sort_custom(func(a, b): return a.look > b.look if a.look != b.look else a.len > b.len)
	var one := []
	for j: Dictionary in jets:
		if not one.any(func(o): return o.pos.distance_to(j.pos) < 0.5 * j.r and o.dir.dot(j.dir) > 0.9):
			one.append(j)
	jets = one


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
	_craft_jets(p)
	if p.rocket:
		speed = 90.0
		return true
	_craft_parts(m, p)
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

## model の三角形を材質ごとにまとめて、budget 枚くらいに減らした 1 つの網にする。
## moving: 動く部品。その三角形は別の網にして、部品の "mesh" に入れる ("owners" は消す)
static func pack(model: Node3D, xf: Transform3D, budget: int, moving: Array = []) -> ArrayMesh:
	# sets[0] = 動かない所、sets[k + 1] = moving[k]。それぞれ 材質 → 三角形
	var ctx := {"model": model, "xf": xf, "slot": {}, "sets": [{}]}
	for p: Dictionary in moving:
		for o in p.owners:
			ctx.slot[o] = ctx.sets.size()
		p.erase("owners")
		ctx.sets.append({})
	_gather(model, xf, ctx, 0)
	var raw := 0
	for groups: Dictionary in ctx.sets:
		for g: Dictionary in groups.values():
			for b: Dictionary in g.subs.values():
				raw += b.i.size() / 3
	if raw > budget:
		for groups: Dictionary in ctx.sets:
			_join_backs(groups)
	var total := 0
	var texs := []
	for groups: Dictionary in ctx.sets:
		for g: Dictionary in groups.values():
			g["n_tri"] = 0
			for b: Dictionary in g.subs.values():
				g.n_tri += b.i.size() / 3
			total += g.n_tri
			if g.tex:
				texs.append(g)
	if total == 0:
		return null
	texs.sort_custom(func(a, b): return a.n_tri > b.n_tri)
	var uses := {}
	for g: Dictionary in texs:
		uses[g.tex] = true
	var side := clampi(int(sqrt(TEX_TOTAL / maxi(mini(uses.size(), MAX_TEX), 1))), TEX_MIN, TEX_MAX)
	var made := {}
	for g: Dictionary in texs:
		if not made.has(g.tex):
			made[g.tex] = _small(g.tex, side if made.size() < MAX_TEX else 1)
		g.small = made[g.tex]
	var keep := float(budget) / total
	for k in moving.size():
		# 小さな部品は欠けないように、三角形 400 枚までは減らさない
		moving[k]["mesh"] = _build(ctx.sets[k + 1], keep, 400)
	return _build(ctx.sets[0], keep, 0)


## 表と裏で色が違う面は、同じ所に逆向きの 2 枚が重なっている (SketchUp など)。遠くの船には多すぎるので、
## 外を向いた方だけを残し、両面から見えるようにする。どちらが外か分からない平らな板は 2 枚のまま
static func _join_backs(groups: Dictionary) -> void:
	var subs := []
	for key: Array in groups:
		if not groups[key].both and groups[key].clear == 0:
			for b: Dictionary in groups[key].subs.values():
				_split(b)
				b["key"] = key
				b["state"] = PackedByteArray()   # 三角形ごと: 0 = そのまま、1 = 捨てる、2 = 両面にする
				b.state.resize(b.i.size() / 3)
				subs.append(b)
	var size := 0.0
	for b: Dictionary in subs:
		for x: AABB in b.boxes:
			size = maxf(size, x.get_longest_axis_size())
	var ids := {}
	var seen := {}
	for q in subs.size():
		var b: Dictionary = subs[q]
		var v: PackedVector3Array = b.v
		var idx: PackedInt32Array = b.i
		var at := PackedInt32Array()
		at.resize(v.size())
		for k in v.size():
			at[k] = ids.get_or_add(v[k], ids.size())
		for k in range(0, idx.size() - 2, 3):
			var x := at[idx[k]]
			var y := at[idx[k + 1]]
			var z := at[idx[k + 2]]
			# 一番小さい番号から始まるように回す。逆向きの三角形は y と z が入れ替わる
			var t := Vector3i(x, y, z) if x < y and x < z else (Vector3i(y, z, x) if y < z else Vector3i(z, x, y))
			var o: Variant = seen.get(Vector3i(t.x, t.z, t.y))
			if o == null:
				seen[t] = Vector2i(q, k)
				continue
			var c: Dictionary = subs[o.x]
			if b.state[k / 3] != 0 or c.state[o.y / 3] != 0:
				continue
			var d := _outward(b, k, size)
			var e := _outward(c, o.y, size)
			if absf(d) > 0.05 and absf(e) > 0.05 and d * e < 0.0:   # 両方の見立てが合うときだけ
				b.state[k / 3] = 2 if d > 0.0 else 1
				c.state[o.y / 3] = 1 if d > 0.0 else 2
	for b: Dictionary in subs:
		var one := PackedInt32Array()
		var two := PackedInt32Array()
		for k in b.state.size():
			if b.state[k] == 0:
				one.append_array(b.i.slice(k * 3, k * 3 + 3))
			elif b.state[k] == 2:
				two.append_array(b.i.slice(k * 3, k * 3 + 3))
		b.i = one
		if two.is_empty():
			continue
		var key: Array = b.key.duplicate()
		key[-1] = true
		if not groups.has(key):
			groups[key] = groups[b.key].duplicate()
			groups[key].both = true
			groups[key].subs = {}
		groups[key].subs[["pair", groups[key].subs.size()]] = {"v": b.v, "n": b.n, "u": b.u, "c": b.c, "i": two}


## 三角形 k が、属する部品の外を向いている度合い (-1 = 内向き 〜 1 = 外向き)
static func _outward(b: Dictionary, k: int, size: float) -> float:
	var p: Vector3 = b.v[b.i[k]]
	var q: Vector3 = b.v[b.i[k + 1]]
	var w: Vector3 = b.v[b.i[k + 2]]
	var box: AABB = b.boxes[b.part[b.i[k]]]
	var h := (box.size * 0.5).max(Vector3.ONE * 1e-4)
	var mid := box.get_center()
	if box.get_longest_axis_size() > 0.2 * size:   # 左舷だけの外板など: 船の中心線から見る
		h.x += absf(mid.x)
		mid.x = 0.0
	return (w - p).cross(q - p).normalized().dot(((p + q + w) / 3.0 - mid) / h)


## 組ごとに網の面を作る。keep: 残す三角形の割合、least: これより減らさない枚数。
## 減らし方: まず形がほとんど変わらない範囲で三角形をつなぎ、まだ多ければ、つながった部品ごとに、
## 目立たないもの (狭いのに三角形の多い、手すり・金具など) から丸ごと捨てる。大きな面に穴は開けない
static func _build(groups: Dictionary, keep: float, least: int) -> ArrayMesh:
	var out := ArrayMesh.new()
	var subs := []
	var total := 0
	var box := AABB()
	for g: Dictionary in groups.values():
		for b: Dictionary in g.subs.values():
			if b.i.size() < 3:
				continue
			var bb := AABB(b.v[0], Vector3.ZERO)
			for p: Vector3 in b.v:
				bb = bb.expand(p)
			box = bb if subs.is_empty() else box.merge(bb)
			total += b.i.size() / 3
			subs.append(b)
	if subs.is_empty():
		return null
	var size := maxf(box.get_longest_axis_size(), 0.01)
	var budget := maxi(int(total * keep), least)
	var all_area := 0.0
	for b: Dictionary in subs:
		_simplify(b)
		_split(b)
		for x in b.area:
			all_area += x
	var err := 0.0
	if total > budget:
		var wide := all_area * WIDE
		var pick := []
		for e: float in COARSE:
			err = e * size
			pick = []
			var n := 0
			var must := 0
			for b: Dictionary in subs:
				var tris := PackedInt32Array()
				tris.resize(b.area.size())
				var l := _level(b, err)
				for k in range(0, l.size(), 3):
					tris[b.part[l[k]]] += 1
				for k in tris.size():
					if tris[k] > 0:
						var big: bool = b.area[k] > wide
						pick.append([INF if big else b.area[k] / sqrt(tris[k]), tris[k], b, k])
						n += tris[k]
						must += tris[k] if big else 0
			if n <= budget or (e > 0.0 and must <= budget * 0.8):
				break
		pick.sort_custom(func(x, y): return x[0] > y[0])
		var left := budget
		var small := budget / 4   # 大きな面だけで予算を使い切っても、マストなどの分は残す
		for x: Array in pick:
			if x[0] < INF and x[1] > maxi(left, small):
				x[2].width[x[3]] = -1.0   # 捨てる
			else:
				left -= x[1]
				small -= x[1] if x[0] < INF else 0
		if left < -1.5 * budget:   # 大きな面だけで多すぎる: 最後の手段として、小さな三角形から捨てる
			for b: Dictionary in subs:
				b["cut"] = 2.5 * budget / (budget - left)
	for g: Dictionary in groups.values():
		if out.get_surface_count() < RenderingServer.MAX_MESH_SURFACES:
			_add_group(out, g, err, size)
	return out if out.get_surface_count() > 0 else null


## 粗い形を細かい順に作る: b.lod = [[ずれ [m], 三角形], ...]
static func _simplify(b: Dictionary) -> void:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = b.v
	a[Mesh.ARRAY_NORMAL] = b.n
	a[Mesh.ARRAY_TEX_UV] = b.u
	a[Mesh.ARRAY_INDEX] = b.i
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, a)
	im.generate_lods(25.0, 60.0, [])
	b["lod"] = [[0.0, b.i]]
	for k in im.get_surface_lod_count(0):
		b.lod.append([im.get_surface_lod_size(0, k), im.get_surface_lod_indices(0, k)])


## ずれが err [m] 以内で一番粗い形
static func _level(b: Dictionary, err: float) -> PackedInt32Array:
	var l: PackedInt32Array = b.i
	for x: Array in b.lod:
		if x[0] <= err:
			l = x[1]
	return l


## つながった部品に分ける: b.part = 頂点 → 部品の番号、b.area = 面積 [m²]、b.width = 見た目の細さ [m]
static func _split(b: Dictionary) -> void:
	var v: PackedVector3Array = b.v
	var idx: PackedInt32Array = b.i
	var up := PackedInt32Array()
	up.resize(v.size())
	var at := {}   # 同じ位置の頂点はつながっている
	for k in v.size():
		up[k] = at.get_or_add(v[k], k)
	at.clear()
	for k in range(0, idx.size() - 2, 3):
		var r := idx[k]
		while up[r] != r:
			up[r] = up[up[r]]
			r = up[r]
		for j in 2:
			var q := idx[k + 1 + j]
			while up[q] != q:
				up[q] = up[up[q]]
				q = up[q]
			if q != r:
				up[q] = r
	var part := PackedInt32Array()
	part.resize(v.size())
	var id := {}
	var lo := PackedVector3Array()
	var hi := PackedVector3Array()
	for k in v.size():
		var r := k
		while up[r] != r:
			r = up[r]
		up[k] = r
		var c: int = id.get_or_add(r, id.size())
		part[k] = c
		if c == lo.size():
			lo.append(v[k])
			hi.append(v[k])
		else:
			lo[c] = lo[c].min(v[k])
			hi[c] = hi[c].max(v[k])
	var area := PackedFloat32Array()
	area.resize(lo.size())
	for k in range(0, idx.size() - 2, 3):
		var o := v[idx[k]]
		area[part[idx[k]]] += 0.5 * (v[idx[k + 1]] - o).cross(v[idx[k + 2]] - o).length()
	var width := PackedFloat32Array()
	for c in lo.size():
		width.append(area[c] / maxf(lo[c].distance_to(hi[c]), 1e-6))
	var boxes: Array[AABB] = []
	for c in lo.size():
		boxes.append(AABB(lo[c], hi[c] - lo[c]))
	b["boxes"] = boxes
	b["part"] = part
	b["area"] = area
	b["width"] = width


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


static func _gather(n: Node, xf: Transform3D, ctx: Dictionary, slot: int) -> void:
	var t := xf
	if n is Node3D and n != ctx.model:
		if not (n as Node3D).visible:
			return
		t = xf * (n as Node3D).transform
	if slot == 0:
		slot = ctx.slot.get(n, 0)
	var mi := n as MeshInstance3D
	if mi and mi.mesh:
		var sk := mi.get_node_or_null(mi.skeleton) as Skeleton3D if mi.skin else null
		for s in mi.mesh.get_surface_count():
			if mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var a := mi.mesh.surface_get_arrays(s)
			var m := mi.get_active_material(s) as BaseMaterial3D
			if sk and a[Mesh.ARRAY_BONES] != null and a[Mesh.ARRAY_WEIGHTS] != null:
				_add_skinned(a, m, mi, sk, ctx)
			else:
				_add_surface(a, m, t, ctx.sets[slot])
	for c in n.get_children():
		_gather(c, t, ctx, slot)


## 骨で動く面: 今の骨の姿勢に合わせて頂点を置き、動く骨に付いた三角形は、その部品へ分ける
static func _add_skinned(a: Array, m: BaseMaterial3D, mi: MeshInstance3D, sk: Skeleton3D, ctx: Dictionary) -> void:
	var to: Transform3D = ctx.xf * ShipAppendages.rel_xf(sk, ctx.model)
	var mats: Array[Transform3D] = []
	var slots := PackedInt32Array()
	for i in mi.skin.get_bind_count():
		var b := mi.skin.get_bind_bone(i)
		if b < 0:
			b = sk.find_bone(mi.skin.get_bind_name(i))
		mats.append(to * sk.get_bone_global_pose(b) * mi.skin.get_bind_pose(i) if b >= 0 else to)
		var at := 0
		while b >= 0 and at == 0:   # 骨は親に付いて動く
			at = ctx.slot.get([sk, b], 0)
			b = sk.get_bone_parent(b)
		slots.append(at)
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	if v.is_empty() or mats.is_empty():
		return
	v = v.duplicate()
	var has_n: bool = a[Mesh.ARRAY_NORMAL] != null
	var nr: PackedVector3Array = (a[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate() if has_n else PackedVector3Array()
	var nb: Array[Basis] = []
	for x in mats:
		nb.append(x.basis.inverse().transposed() if absf(x.basis.determinant()) > 1e-12 else Basis.IDENTITY)
	var bs: PackedInt32Array = a[Mesh.ARRAY_BONES]
	var ws: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
	var per := bs.size() / v.size()
	var own := PackedInt32Array()
	own.resize(v.size())
	for i in v.size():
		var p := Vector3.ZERO
		var all := 0.0
		var top := 0.0
		var best := 0
		for j in per:
			var w := ws[i * per + j]
			if w > 0.0:
				var k := mini(bs[i * per + j], mats.size() - 1)
				p += mats[k] * v[i] * w
				all += w
				if w > top:
					top = w
					best = k
		v[i] = p / all if all > 0.0 else mats[0] * v[i]
		own[i] = slots[best]
		if has_n:
			nr[i] = nb[best] * nr[i]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(v.size() - v.size() % 3))
	var flip := mats[0].basis.determinant() < 0.0
	var by := {}
	for k in range(0, idx.size() - 2, 3):
		var s := own[idx[k]]
		if not by.has(s):
			by[s] = []
		by[s].append(idx[k + 1] if flip else idx[k])
		by[s].append(idx[k] if flip else idx[k + 1])
		by[s].append(idx[k + 2])
	a = a.duplicate()
	a[Mesh.ARRAY_VERTEX] = v
	if has_n:
		a[Mesh.ARRAY_NORMAL] = nr
	for s: int in by:
		a[Mesh.ARRAY_INDEX] = PackedInt32Array(by[s])
		_add_surface(a, m, Transform3D.IDENTITY, ctx.sets[s])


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
	# 裏を描かない面はそのまま守る: 表が黒・裏が白のように、同じ所に向きの違う 2 枚が重なったモデルがある
	var both := m == null or m.cull_mode == BaseMaterial3D.CULL_DISABLED
	var key := [tex, clear, glow, glow_tex, metal, rough, both]
	if not groups.has(key):
		groups[key] = {"tex": tex, "small": null, "clear": clear, "glow": glow, "glow_tex": glow_tex, "metal": metal, "rough": rough, "both": both, "subs": {}}
	# 三角形をつなぐときに色が混ざらないように、色ごとに分けておく (描くときは 1 つの面にまとめる)
	var painted: bool = m != null and m.vertex_color_use_as_albedo and a[Mesh.ARRAY_COLOR] != null
	var sub: Variant = null if painted else col
	if not groups[key].subs.has(sub):
		groups[key].subs[sub] = {"v": PackedVector3Array(), "n": PackedVector3Array(), "u": PackedVector2Array(), "c": PackedColorArray(), "i": PackedInt32Array()}
	var g: Dictionary = groups[key].subs[sub]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(v.size() - v.size() % 3))
	idx = idx.duplicate()
	var w := t * v
	if (t.basis.determinant() < 0.0) != (m != null and m.cull_mode == BaseMaterial3D.CULL_FRONT):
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
	if painted:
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


## まとめた 1 組を面にする。err: 近くの形のずれ [m]。遠くで使う粗い形 (LOD) も付ける
static func _add_group(out: ArrayMesh, g: Dictionary, err: float, size: float) -> void:
	var dst := [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray()]
	var errs := [err]
	for f: float in FAR:
		if f * size > err:
			errs.append(f * size)
	var lists := []
	for e in errs:
		lists.append(PackedInt32Array())
	for b: Dictionary in g.subs.values():
		if b.i.size() < 3:
			continue
		var map := PackedInt32Array()   # 使う頂点だけを移す
		map.resize(b.v.size())
		map.fill(-1)
		for q in errs.size():
			var l := _level(b, errs[q])
			if b.has("cut"):
				l = _biggest(b.v, l, maxi(int(l.size() / 3 * b.cut), 50))
			var thin: float = errs[q] if q > 0 else 0.0
			var to: PackedInt32Array = lists[q]
			for k in range(0, l.size() - 2, 3):
				if b.width[b.part[l[k]]] < thin:
					continue
				for j in 3:
					var o := l[k + j]
					if map[o] < 0:
						map[o] = dst[0].size()
						dst[0].append(b.v[o])
						dst[1].append(b.n[o])
						dst[2].append(b.u[o])
						dst[3].append(b.c[o])
					to.append(map[o])
			lists[q] = to
	if lists[0].is_empty():
		return
	var lods := {}
	var last: int = lists[0].size()
	for q in range(1, errs.size()):
		if lists[q].size() >= 3 and lists[q].size() < 0.8 * last:
			lods[errs[q]] = lists[q]
			last = lists[q].size()
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = dst[0]
	a[Mesh.ARRAY_NORMAL] = dst[1]
	if g.tex or g.glow_tex:
		a[Mesh.ARRAY_TEX_UV] = dst[2]
	a[Mesh.ARRAY_COLOR] = dst[3]
	a[Mesh.ARRAY_INDEX] = lists[0]
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], lods)
	out.surface_set_material(out.get_surface_count() - 1, _material(g))


## 面積の大きい順に n 枚だけ残す (大きな面だけで三角形が多すぎるときの最後の手段)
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
	m.cull_mode = BaseMaterial3D.CULL_DISABLED if g.both else BaseMaterial3D.CULL_BACK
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
