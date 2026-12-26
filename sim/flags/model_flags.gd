class_name ModelFlags
extends RefCounted
## 読み込んだモデルの中にもともと入っている旗を見つけて、なびく旗 (FlagRig が動かす) に作り替える。
## - 部品・親・材質の名前に「flag / 旗 / ensign …」があり、立った薄い板の形をしているものは自動で
## - 名前で分からないものは、設定の画面で 3D をタップして選ぶ (pick)
## 元の面はモデルのメッシュから抜き、元のメッシュは節の meta (ORIG) に残す (restore で戻る)。
## 記録 (fittings): {kind: "mflag", id: 自動で見つけた旗の番号, off, turn} か
##   {kind: "mflag", box: [モデルの座標の箱 6 個], parts: [[道筋, 面の番号], …], turn}。
##   turn = 竿側の辺を、自動で決めた所から 90° ずつ回す数

const ORIG := "flag_orig"
const FOUND := "flag_found"
const WORDS := ["flag", "ensign", "pennant", "pennon", "burgee", "banner", "union jack", "union_jack", "unionjack", "drapeau",
	"bandiera", "bandera", "旗", "フラッグ", "フラグ"]
const NOT_WORDS := ["flagship", "flagdeck", "flag deck", "flag_deck", "旗艦", "旗甲板", "locker", "plotter"]
## これより細かいモデルの部品は、旗とみなさない (調べるのに時間がかかる)
const MAX_TRIS := 40000
const MAX_FLAGS := 40


static func is_flag_name(n: String) -> bool:
	var s := n.to_lower()
	return not NOT_WORDS.any(func(w): return s.contains(w)) and WORDS.any(func(w): return s.contains(w))


## 元のメッシュ (旗を抜く前)
static func mesh_of(mi: MeshInstance3D) -> Mesh:
	return mi.get_meta(ORIG) if mi.has_meta(ORIG) else mi.mesh


static func restore(model: Node) -> void:
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false) + ([model] if model is MeshInstance3D else []):
		if mi.has_meta(ORIG):
			mi.mesh = mi.get_meta(ORIG)
			mi.remove_meta(ORIG)
			var over: Array = mi.get_meta("flag_over", [])
			for i in over.size():
				mi.set_surface_override_material(i, over[i])


static func _meshes(model: Node) -> Array:
	var out := model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		out.push_front(model)
	return out.filter(func(m): return m.mesh != null)


static func _named(mi: Node, model: Node) -> bool:
	var n := mi
	while n != null and n != model:
		if is_flag_name(n.name):
			return true
		n = n.get_parent()
	return false


## 名前で見つけた旗: [{id, name, parts: [[道筋, 面]], tris: [[parts の番号, 三角形の番号], …]}]。結果はモデルに覚えておく
static func find(model: Node3D, mt: Transform3D) -> Array:
	if model.has_meta(FOUND) and model.get_meta(FOUND)[0] == mt:   # 大きさを変えたら調べ直す
		return model.get_meta(FOUND)[1]
	var out := []
	for mi: MeshInstance3D in _meshes(model):
		var mesh := mesh_of(mi)
		var whole := _named(mi, model)
		var srcs := []   # まとめて調べる面の組
		var all := []
		for s in mesh.get_surface_count():
			if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var mat := mi.get_active_material(s) if mi.mesh == mesh else mesh.surface_get_material(s)
			if whole:
				all.append([String(model.get_path_to(mi)), s])
			elif mat and is_flag_name(mat.resource_name):
				srcs.append([[String(model.get_path_to(mi)), s]])
		if not all.is_empty():
			srcs.append(all)
		for parts: Array in srcs:
			var t := _load_parts(model, parts, mt)
			if t.p.size() / 3 > MAX_TRIS:
				continue
			for isl: PackedInt32Array in _islands(t.p):
				var q := _pick_tris(t.p, isl)
				var f := frame(q)
				if f.is_empty():
					continue
				var id := "%s|%d|%d" % [parts[0][0], parts[0][1] if not whole else -1, isl[0]]
				out.append({"id": id, "name": String(mi.name) if whole else String(mesh.surface_get_material(parts[0][1]).resource_name), "parts": parts, "tris": isl, "p": q, "f": f, "n": t.p.size() / 3})
				if out.size() >= MAX_FLAGS * 4:
					break
	out = _join(out).slice(0, MAX_FLAGS)
	model.set_meta(FOUND, [mt, out])
	return out


## 1 枚の旗が何枚かの部品に分かれているとき (上半分と下半分など)、合わせて 1 枚にする。
## 同じ面の上で触れ合っていて、合わせた形も板で、囲みに空きがほとんど無いもの
static func _join(list: Array) -> Array:
	var i := 0
	while i < list.size():
		var a: Dictionary = list[i]
		var j := i + 1
		while j < list.size():
			var b: Dictionary = list[j]
			var na: Vector3 = (a.f.x as Vector3).cross(a.f.y)
			var nb: Vector3 = (b.f.x as Vector3).cross(b.f.y)
			var f := {}
			if absf(na.dot(nb)) > 0.9 and _bounds(a.p).grow(0.015 * a.f.w).intersects(_bounds(b.p)):
				f = frame(a.p + b.p)
			if not f.is_empty() and f.w * f.h < 1.3 * (a.f.w * a.f.h + b.f.w * b.f.h):
				var tris: PackedInt32Array = a.tris.duplicate()
				for t: int in b.tris:
					tris.append(t + a.n)
				a.merge({"parts": a.parts + b.parts, "tris": tris, "p": a.p + b.p, "f": f, "n": a.n + b.n}, true)
				list.remove_at(j)
				j = i + 1
			else:
				j += 1
		i += 1
	for d: Dictionary in list:
		d.erase("p")
		d.erase("f")
	return list


static func _bounds(p: PackedVector3Array) -> AABB:
	var b := AABB(p[0], Vector3.ZERO)
	for q in p:
		b = b.expand(q)
	return b


## 面の組の三角形を集める: p = 船の座標の頂点 (3 つずつ)、src = 三角形ごとの [parts の番号, 面の中の三角形の番号]
static func _load_parts(model: Node3D, parts: Array, mt: Transform3D) -> Dictionary:
	var p := PackedVector3Array()
	var src := PackedInt32Array()
	for k in parts.size():
		var mi := model.get_node_or_null(NodePath(parts[k][0])) as MeshInstance3D
		if mi == null or mesh_of(mi) == null or int(parts[k][1]) >= mesh_of(mi).get_surface_count():
			continue
		var a := mesh_of(mi).surface_get_arrays(int(parts[k][1]))
		var v: PackedVector3Array = mt * ShipAppendages.rel_xf(mi, model) * (a[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		var idx := _index(a)
		for i in range(0, idx.size() - 2, 3):
			p.append(v[idx[i]]); p.append(v[idx[i + 1]]); p.append(v[idx[i + 2]])
			src.append(k); src.append(i / 3)
	return {"p": p, "src": src}


static func _index(a: Array) -> PackedInt32Array:
	if a[Mesh.ARRAY_INDEX] != null and not (a[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
		return a[Mesh.ARRAY_INDEX]
	return PackedInt32Array(range((a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()))


static func _pick_tris(p: PackedVector3Array, tris: PackedInt32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for t in tris:
		out.append(p[t * 3]); out.append(p[t * 3 + 1]); out.append(p[t * 3 + 2])
	return out


static func _root(par: PackedInt32Array, i: int) -> int:
	while par[i] != i:
		par[i] = par[par[i]]
		i = par[i]
	return i


## つながっている三角形ごとに分ける (同じ場所の頂点はつながっているとみなす)
static func _islands(p: PackedVector3Array) -> Array:
	var key := {}
	var n := p.size() / 3
	var par := PackedInt32Array(range(n))
	for i in n * 3:
		var q := Vector3i((p[i] * 500.0).round())   # 2 mm
		if key.has(q):
			var a := _root(par, key[q])
			var b := _root(par, i / 3)
			par[maxi(a, b)] = mini(a, b)
		else:
			key[q] = i / 3
	var groups := {}
	for t in n:
		var r := _root(par, t)
		if not groups.has(r):
			groups[r] = PackedInt32Array()
		groups[r].append(t)
	return groups.values()


## 旗の形か調べて、置き方を決める。p = 三角形 (船の座標)。旗でなければ空。
## {o: 竿の下の角, x: 流れる向き, y: 竿の向き (上へ), w: 幅, h: 高さ, two: 裏にも面がある}
static func frame(p: PackedVector3Array) -> Dictionary:
	if p.size() < 6:
		return {}
	var ref := Vector3.ZERO
	var big := 0.0
	for i in range(0, p.size(), 3):
		var c := (p[i + 1] - p[i]).cross(p[i + 2] - p[i])
		if c.length_squared() > big:
			big = c.length_squared()
			ref = c
	if big <= 0.0:
		return {}
	var sum := Vector3.ZERO
	var area := 0.0
	var back := 0.0
	for i in range(0, p.size(), 3):
		var c := (p[i + 1] - p[i]).cross(p[i + 2] - p[i])
		var s := 1.0 if c.dot(ref) >= 0.0 else -1.0
		sum += c * s
		area += c.length()
		if s < 0.0:
			back += c.length()
	var n := sum.normalized()
	# 平らでない (箱・筒など) か、寝ている (甲板の絵など)
	if sum.length() < 0.6 * area or absf(n.y) > 0.6:
		return {}
	var up := (Vector3.UP - n * n.y).normalized()
	var side := up.cross(n).normalized()
	# 面の中で、いちばん小さく囲める傾き。傾いた旗竿に付いた旗のため。はっきり小さくならなければまっすぐのまま
	var step := maxi(p.size() / 1500, 1)
	var best := 0.0
	var best_a := INF
	var upright := INF
	for k in range(-17, 18):
		var r := _extent(p, step, side.rotated(n, k * deg_to_rad(2.5)), up.rotated(n, k * deg_to_rad(2.5)))
		var a := r.size.x * r.size.y
		if k == 0:
			upright = a
		if a < best_a:
			best_a = a
			best = k * deg_to_rad(2.5)
	if best_a > 0.86 * upright:
		best = 0.0
	var x := side.rotated(n, best)
	var y := up.rotated(n, best)
	var r := _extent(p, 1, x, y)
	var long := maxf(r.size.x, r.size.y)
	if minf(r.size.x, r.size.y) < 0.1 * long or long < 0.05 or long > 60.0:
		return {}
	var lo := INF
	var hi := -INF
	for q in p:
		lo = minf(lo, q.dot(n))
		hi = maxf(hi, q.dot(n))
	if hi - lo > 0.45 * long:
		return {}
	return {"o": x * r.position.x + y * r.position.y + n * 0.5 * (lo + hi), "x": x, "y": y, "w": r.size.x, "h": r.size.y, "two": back > 0.2 * area}


static func _extent(p: PackedVector3Array, step: int, x: Vector3, y: Vector3) -> Rect2:
	var lo := Vector2(INF, INF)
	var hi := -lo
	for i in range(0, p.size(), step):
		var q := Vector2(p[i].dot(x), p[i].dot(y))
		lo = lo.min(q)
		hi = hi.max(q)
	return Rect2(lo, hi - lo)


## 竿側の辺を k × 90° 回した置き方
static func turned(f: Dictionary, k: int) -> Dictionary:
	var g := f.duplicate()
	for i in posmod(k, 4):
		# いまの上の辺が、つぎの竿側になる (鏡にはならない)
		g = {"o": g.o + g.y * g.h, "x": -g.y, "y": g.x, "w": g.h, "h": g.w, "two": g.two}
	return g


## 竿がどちらの辺にあるか: 近くにほかの部品 (竿・マスト) がある辺。分からなければ船首側。返り値は turn (0 か 2)
static func _pole_turn(model: Node3D, mt: Transform3D, f: Dictionary, skip: Dictionary) -> int:
	var near := [0.0, 0.0]
	var r: float = 0.12 * f.w + 0.05
	var c0: Vector3 = f.o + f.y * f.h * 0.5
	var ends := [c0, c0 + f.x * f.w]
	var zone := AABB(c0 - Vector3.ONE * (0.5 * f.h + r), Vector3.ONE * (f.h + 2.0 * r)).merge(
		AABB(ends[1] - Vector3.ONE * (0.5 * f.h + r), Vector3.ONE * (f.h + 2.0 * r)))
	for mi: MeshInstance3D in _meshes(model):
		var xf := mt * ShipAppendages.rel_xf(mi, model)
		var mesh := mesh_of(mi)
		if not (xf * mesh.get_aabb()).grow(0.01).intersects(zone):
			continue
		var lz := (xf.affine_inverse() * zone).grow(0.001)
		var key := String(model.get_path_to(mi))
		for s in mesh.get_surface_count():
			if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var a := mesh.surface_get_arrays(s)
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var idx := _index(a)
			var mine: Dictionary = skip.get([key, s], {})
			for i in range(0, idx.size() - 2, 3):
				var b := AABB(v[idx[i]], Vector3.ZERO).expand(v[idx[i + 1]]).expand(v[idx[i + 2]])
				if not lz.intersects(b.grow(0.0001)) or mine.has(i / 3):
					continue
				var p0 := xf * v[idx[i]]
				var p1 := xf * v[idx[i + 1]]
				var p2 := xf * v[idx[i + 2]]
				for e in 2:
					# 辺のまん中あたり (上下の 1/4 を除く) の近くを通るか
					var h: float = f.h * 0.25
					for ed in [[p0, p1], [p1, p2], [p2, p0]]:
						var q := Geometry3D.get_closest_points_between_segments(ends[e] - f.y * h, ends[e] + f.y * h, ed[0], ed[1])
						if q[0].distance_to(q[1]) < r:
							near[e] += 1.0
							break
	if near[0] == near[1]:
		return 0 if f.x.z >= 0.0 else 2   # 船首側 (-Z) が竿: 旗は船尾へ流れる
	return 0 if near[0] > near[1] else 2


## 旗を全部作る。モデルから元の面を抜き、[{id, frame, mesh, mats}] を返す。list_only: 抜かずに一覧だけ
static func build(model: Node3D, mt: Transform3D, items: Array) -> Array:
	restore(model)
	var rec := {}
	var jobs := []
	for it: Dictionary in items:
		if it.get("kind") == "mflag" and it.has("id"):
			rec[it.id] = it
	for d: Dictionary in find(model, mt):
		var it: Dictionary = rec.get(d.id, {})
		if not it.get("off", false):
			jobs.append({"id": d.id, "parts": d.parts, "tris": d.tris, "turn": int(it.get("turn", 0))})
	var box_n := 0
	for it: Dictionary in items:
		if it.get("kind") == "mflag" and it.has("box"):
			jobs.append({"id": "box%d" % box_n, "parts": it.parts, "box": it.box, "turn": int(it.get("turn", 0))})
			box_n += 1
	var out := []
	var cut := {}   # [道筋, 面] → {三角形の番号}
	for j: Dictionary in jobs:
		var t := _load_parts(model, j.parts, mt)
		var tris: PackedInt32Array = j.tris if j.has("tris") else _in_box(t.p, j.box, mt)
		var f := frame(_pick_tris(t.p, tris))
		if f.is_empty():
			continue
		var mine := {}
		for k in tris:
			var key: Array = [String(j.parts[t.src[k * 2]][0]), int(j.parts[t.src[k * 2]][1])]
			if not mine.has(key):
				mine[key] = {}
			mine[key][t.src[k * 2 + 1]] = true
		var auto := "%s@%s" % [j.id, str(f.o.snappedf(0.1))]
		var cache: Dictionary = model.get_meta("flag_pole", {})
		if not cache.has(auto):
			cache[auto] = _pole_turn(model, mt, f, mine)
			model.set_meta("flag_pole", cache)
		f = turned(f, cache[auto] + int(j.turn))
		var m := _cloth(model, mt, mine, f)
		out.append({"id": j.id, "frame": f, "mesh": m.mesh, "mats": m.mats})
		for key: Array in mine:
			if not cut.has(key):
				cut[key] = {}
			cut[key].merge(mine[key])
	_cut_out(model, cut)
	return out


static func _in_box(p: PackedVector3Array, a: Array, mt: Transform3D) -> PackedInt32Array:
	var b := AABB(Vector3(a[0], a[1], a[2]), Vector3(a[3], a[4], a[5]))
	b = b.grow(maxf(b.size.length() * 0.001, 1.0e-5))
	var inv := mt.affine_inverse()
	var out := PackedInt32Array()
	for t in p.size() / 3:
		if b.has_point(inv * p[t * 3]) and b.has_point(inv * p[t * 3 + 1]) and b.has_point(inv * p[t * 3 + 2]):
			out.append(t)
	return out


## 元の面を、旗の座標 (x・y とも 0〜1) の布に作り直す。曲げられるように細かく割る
static func _cloth(model: Node3D, mt: Transform3D, mine: Dictionary, f: Dictionary) -> Dictionary:
	var mesh := ArrayMesh.new()
	var mats := []
	var n: Vector3 = (f.x as Vector3).cross(f.y)
	var lim := maxf(f.w, f.h) / 10.0
	var gap: float = 0.004 * f.w if f.two else 0.0
	for key: Array in mine:
		var mi := model.get_node(NodePath(key[0])) as MeshInstance3D
		var src := mesh_of(mi)
		var a := src.surface_get_arrays(key[1])
		var xf := mt * ShipAppendages.rel_xf(mi, model)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var uv = a[Mesh.ARRAY_TEX_UV]
		var col = a[Mesh.ARRAY_COLOR]
		var bm := src.surface_get_material(key[1])
		if mi.get_surface_override_material(key[1]):
			bm = mi.get_surface_override_material(key[1])
		var tint: bool = col != null and bm is BaseMaterial3D and (bm as BaseMaterial3D).vertex_color_use_as_albedo
		var idx := _index(a)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var flip := xf.basis.determinant() < 0.0
		var budget := 6000
		for t: int in mine[key]:
			var tri := []
			for k in 3:
				var i := idx[t * 3 + ([0, 2, 1][k] if flip else k)]
				var q: Vector3 = xf * v[i] - f.o
				tri.append([Vector2(q.dot(f.x), q.dot(f.y)), (uv[i] if uv != null else Vector2.ZERO), (col[i] if tint else Color.WHITE)])
			# Godot は時計回りが表
			var s := -1.0 if (tri[1][0] - tri[0][0]).cross(tri[2][0] - tri[0][0]) > 0.0 else 1.0
			var stack := [tri]
			while not stack.is_empty():
				var c: Array = stack.pop_back()
				var far := -1
				var d := lim
				for k in 3:
					var l: float = (c[k][0] as Vector2).distance_to(c[(k + 1) % 3][0])
					if l > d:
						d = l
						far = k
				if far >= 0 and budget > 0:
					budget -= 1
					var p: Array = c[far]
					var q: Array = c[(far + 1) % 3]
					var o: Array = c[(far + 2) % 3]
					var m := [(p[0] + q[0]) * 0.5, (p[1] + q[1]) * 0.5, (p[2] as Color).lerp(q[2], 0.5)]
					stack.append([p, m, o])
					stack.append([m, q, o])
					continue
				for p: Array in c:
					st.set_normal(Vector3(0, 0, s))
					st.set_uv(p[1])
					st.set_color(Color(p[2], phase_of(f.o)))
					st.add_vertex(Vector3(p[0].x / f.w, p[0].y / f.h, gap * s))
		st.commit(mesh)
		mats.append(_material(bm))
	return {"mesh": mesh, "mats": mats}


## 旗ごとの波のずれ (0〜1)。近い旗 (表と裏に分かれた旗など) は近い値になる
static func phase_of(o: Vector3) -> float:
	return fposmod(o.x * 0.011 + o.y * 0.017 + o.z * 0.013, 1.0)


static func _material(m: Material) -> ShaderMaterial:
	var sm := FlagRig.cloth(null)
	if m is BaseMaterial3D:
		var bm := m as BaseMaterial3D
		sm.set_shader_parameter("u_tex", bm.albedo_texture)
		sm.set_shader_parameter("u_color", Color(bm.albedo_color, 1.0 if bm.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED else bm.albedo_color.a))
		sm.set_shader_parameter("u_cut", 0.5 if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED else 0.0)
	return sm


## モデルのメッシュから、旗になった三角形を抜く
static func _cut_out(model: Node3D, cut: Dictionary) -> void:
	var nodes := {}
	for key: Array in cut:
		if not nodes.has(key[0]):
			nodes[key[0]] = {}
		nodes[key[0]][key[1]] = cut[key]
	for path: String in nodes:
		var mi := model.get_node(NodePath(path)) as MeshInstance3D
		var src := mi.mesh
		var out := ArrayMesh.new()
		var over := []
		for s in src.get_surface_count():
			var a := src.surface_get_arrays(s)
			var fl := 0
			var prim := Mesh.PRIMITIVE_TRIANGLES
			if src is ArrayMesh:
				prim = (src as ArrayMesh).surface_get_primitive_type(s)
				fl = (src as ArrayMesh).surface_get_format(s) & ~(Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES | Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
				fl &= ~((1 << Mesh.ARRAY_MAX) - 1)
			if nodes[path].has(s):
				var idx := _index(a)
				var gone: Dictionary = nodes[path][s]
				var keep := PackedInt32Array()
				for t in idx.size() / 3:
					if not gone.has(t):
						keep.append(idx[t * 3]); keep.append(idx[t * 3 + 1]); keep.append(idx[t * 3 + 2])
				if keep.is_empty():
					continue
				a[Mesh.ARRAY_INDEX] = keep
			out.add_surface_from_arrays(prim, a, [], {}, fl)
			out.surface_set_material(out.get_surface_count() - 1, src.surface_get_material(s))
			over.append(mi.get_surface_override_material(s))
		for m in src.get_meta_list():
			if m != "part_ranges":
				out.set_meta(m, src.get_meta(m))
		mi.set_meta(ORIG, src)
		mi.set_meta("flag_over", range(src.get_surface_count()).map(func(i): return mi.get_surface_override_material(i)))
		mi.mesh = out
		for i in over.size():
			mi.set_surface_override_material(i, over[i])


## 3D で押した所の旗を選ぶ。o・d = 船の座標の線。{item} (記録に足す物) か {error}
static func pick(model: Node3D, mt: Transform3D, o: Vector3, d: Vector3, loa: float) -> Dictionary:
	var best := INF
	var hit := []
	var meshes := _meshes(model)
	for mi: MeshInstance3D in meshes:
		var xf := mt * ShipAppendages.rel_xf(mi, model)
		var inv := xf.affine_inverse()
		var lo := inv * o
		var ld := (inv.basis * d).normalized()
		var mesh := mesh_of(mi)
		if not mi.visible or mesh.get_aabb().grow(0.001).intersects_ray(lo, ld) == null:
			continue
		for s in mesh.get_surface_count():
			if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var a := mesh.surface_get_arrays(s)
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var idx := _index(a)
			for i in range(0, idx.size() - 2, 3):
				var h = Geometry3D.ray_intersects_triangle(lo, ld, v[idx[i]], v[idx[i + 1]], v[idx[i + 2]])
				if h != null:
					var dist := o.distance_squared_to(xf * h)
					if dist < best:
						best = dist
						hit = [String(model.get_path_to(mi)), s, i / 3, xf * h]
	if hit.is_empty():
		return {"error": "モデルに当たりませんでした。旗の上を押してください。"}
	# 押した所のまわりだけを集める。まず全部の材質でつながりを調べ (しま模様が別の材質の旗)、
	# 竿やマストまでつながっていたら、同じ材質の面だけで調べ直す
	var reach := maxf(0.12 * loa, 3.0)
	var near := AABB(hit[3] - Vector3.ONE * reach, Vector3.ONE * reach * 2.0)
	for same in [false, true]:
		var p := PackedVector3Array()
		var src := []
		var start := -1
		for mi: MeshInstance3D in meshes:
			var path := String(model.get_path_to(mi))
			var xf := mt * ShipAppendages.rel_xf(mi, model)
			var mesh := mesh_of(mi)
			if (same and path != hit[0]) or not (xf * mesh.get_aabb()).grow(0.01).intersects(near):
				continue
			for s in mesh.get_surface_count():
				if (same and s != hit[1]) or (mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES):
					continue
				var a := mesh.surface_get_arrays(s)
				var v: PackedVector3Array = xf * (a[Mesh.ARRAY_VERTEX] as PackedVector3Array)
				var idx := _index(a)
				for i in range(0, idx.size() - 2, 3):
					if near.has_point(v[idx[i]]) and near.has_point(v[idx[i + 1]]) and near.has_point(v[idx[i + 2]]):
						if path == hit[0] and s == hit[1] and i / 3 == hit[2]:
							start = src.size()
						p.append(v[idx[i]]); p.append(v[idx[i + 1]]); p.append(v[idx[i + 2]])
						src.append([path, s])
		if start < 0:
			break
		for isl: PackedInt32Array in _islands(p):
			if not isl.has(start):
				continue
			var q := _pick_tris(p, isl)
			if frame(q).is_empty():
				break
			var inv := mt.affine_inverse()
			var b := AABB(inv * q[0], Vector3.ZERO)
			for x in q:
				b = b.expand(inv * x)
			var parts := []
			for t in isl:
				if not parts.has(src[t]):
					parts.append(src[t])
			return {"item": {"kind": "mflag", "box": Fittings.arr(b.position) + Fittings.arr(b.size), "parts": parts, "turn": 0}}
	return {"error": "押した所は、立った薄い板の形ではないので、旗にできません。"}
