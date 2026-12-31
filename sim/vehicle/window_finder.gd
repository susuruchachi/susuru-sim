class_name WindowFinder
## 名前の付いていない窓を、形から見つける。SketchUp のモデルなどでは、窓が「_0134_DimGray」のような灰色の小さな板で、
## 同じ材質がほかの部品にも使われている。そこで灰色・暗い色 (か青い色) の面のうち、窓の大きさの平らな板が立っている所だけを、
## 別の材質「もとの名前（窓）」の面に分ける。あとは WindowGlow が名前で見つけて光らせる。
## もとの面の番号は変えない (旗などの記録が番号を使うため)。

const META := "windows_split"
const SUFFIX := "（窓）"
## 窓の大きさ [m]
const MIN := 0.18
const MAX_W := 3.2
const MAX_H := 2.6
## 材質ごとに、窓の大きさの板がこれより少なければ、窓ではない別の物 (戸や金具) とみなす
const LEAST := 30
## 材質の三角形のうち、窓の大きさの板がこの割合より少なければ、ほかの物が主なのでやめる (外板の黒など。
## 実際のモデルでは、窓の材質は 45〜100%、ほかの材質は 5% 以下だった)
const SHARE := 0.3
## 調べる三角形の数の上限 (古い iPad で読み込みが止まらないように)
const MAX_TRIS := 400000
const NOT_NODE := "(?i)funnel|mast|vent|gun|turret|anchor|screw|propell|rudder|crane|boat|煙突|砲|錨|舵|通風"


## model を調べて分ける。xf = モデル → 船の座標 [m] (y 0 が水面)。1 度だけ。分けた窓の数を返す
static func split(model: Node3D, xf: Transform3D) -> int:
	if model.has_meta(META):
		return 0
	model.set_meta(META, true)
	# 作り手が明かりや窓の名前を付けてあるモデルは、そのまま
	var items := WindowGlow.list(model)
	for it in items:
		if (it.auto != "" and WindowGlow.is_named(it)) or it.lit:
			return 0
	var ok := {}
	for it in items:
		for m: BaseMaterial3D in it.mats:
			ok[m] = it.auto == "" and not it.glow and _dark(m)
	var plans := {}   # メッシュ → {面の番号: 三角形ごとの印}
	var left := MAX_TRIS
	var tally := {}   # 材質 → [窓の数, 窓の三角形, 全部の三角形]
	var users: Array = []
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := mi.mesh as ArrayMesh
		if mesh == null or mi.skin or mesh.get_blend_shape_count() > 0 or WindowGlow._has(NOT_NODE, mi.name):
			continue
		users.append(mi)
		if plans.has(mesh):
			continue
		plans[mesh] = {}
		var t := Transform3D.IDENTITY
		var n: Node = mi
		while n != model:
			if n is Node3D:
				t = (n as Node3D).transform * t
			n = n.get_parent()
		for s in mesh.get_surface_count():
			if mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES or not ok.get(mi.get_active_material(s), false):
				continue
			var c := maxi(mesh.surface_get_array_index_len(s), mesh.surface_get_array_len(s)) / 3
			if c > left:
				continue
			left -= c
			var r := _find(mesh.surface_get_arrays(s), xf * t)
			var e: Array = tally.get_or_add(mi.get_active_material(s), [0, 0, 0])
			e[0] += r[0]
			e[1] += (r[1] as PackedByteArray).count(1)
			e[2] += r[1].size()
			if r[0] > 0:
				plans[mesh][s] = [r[1], mi.get_active_material(s)]
	var found := 0
	var good := {}
	for m in tally:
		var e: Array = tally[m]
		if e[0] >= LEAST and e[1] > SHARE * e[2]:
			good[m] = true
			found += e[0]
	if found == 0:
		return 0
	for mesh in plans:
		for s in plans[mesh].keys():
			if good.has(plans[mesh][s][1]):
				plans[mesh][s] = plans[mesh][s][0]
			else:
				plans[mesh].erase(s)
	var made := {}
	var mats := {}
	for mi: MeshInstance3D in users:
		var plan: Dictionary = plans[mi.mesh]
		if plan.is_empty():
			continue
		var over := range(mi.mesh.get_surface_count()).map(func(i): return mi.get_surface_override_material(i))
		if not made.has(mi.mesh):
			made[mi.mesh] = _cut(mi.mesh, plan)
		var old := mi.mesh
		mi.mesh = made[old][0]
		for i in over.size():
			mi.set_surface_override_material(i, over[i])
		# 窓は、すぐ下に付けた別の部品にする (1 つのメッシュの面の数の上限を超えないように)
		var win := MeshInstance3D.new()
		win.name = "窓"
		win.mesh = made[old][1]
		win.visible = mi.visible
		mi.add_child(win)
		win.owner = mi.owner
		for k in made[old][2].size():
			var from: int = made[old][2][k]
			var src: BaseMaterial3D = over[from] if over[from] else old.surface_get_material(from)
			if not mats.has(src):
				mats[src] = src.duplicate()
				mats[src].resource_name = src.resource_name + SUFFIX
				mats[src].remove_meta(GlowMaterials.META)
			win.set_surface_override_material(k, mats[src])
	return found


## 窓らしい色か: 灰色〜黒か、青みのある色。画像はその平均
static func _dark(m: BaseMaterial3D) -> bool:
	var c := m.albedo_color
	if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return false
	if m.albedo_texture:
		var img := m.albedo_texture.get_image()
		if img == null:
			return false
		img = img.duplicate()
		if img.is_compressed():
			img.decompress()
		img.clear_mipmaps()
		img.convert(Image.FORMAT_RGB8)
		img.generate_mipmaps()
		img.resize(4, 4, Image.INTERPOLATE_TRILINEAR)
		# 色がまちまちな画像 (部品をまとめて描いた画像) は、暗い所が窓とは限らない
		var sum := Color(0, 0, 0)
		var lo := 1.0
		var hi := 0.0
		for i in 16:
			var x := img.get_pixel(i % 4, i / 4)
			sum += x / 16.0
			lo = minf(lo, x.get_luminance())
			hi = maxf(hi, x.get_luminance())
		if hi - lo > 0.12:
			return false
		c *= Color(sum.r, sum.g, sum.b)
	var top := maxf(c.r, maxf(c.g, c.b))
	return (top < 0.65 and top - minf(c.r, minf(c.g, c.b)) < 0.15) or (c.b > 1.15 * c.r and c.b >= c.g * 0.98 and top < 0.95 and c.r < 0.7)


## 窓らしい板を探す。[見つけた数, 三角形ごとの印 (1 = 窓)]
static func _find(a: Array, xf: Transform3D) -> Array:
	var v: PackedVector3Array = xf * (a[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(v.size()))
	var n := idx.size() / 3
	# 同じ位置の頂点を 1 つにして、つながった三角形をまとめる
	var ids := {}
	var at := PackedInt32Array()
	at.resize(v.size())
	var par := PackedInt32Array()
	for i in v.size():
		var k: Variant = ids.get(v[i])
		if k == null:
			k = par.size()
			ids[v[i]] = k
			par.append(k)
		at[i] = k
	for t in n:
		var x := at[idx[3 * t]]
		while par[x] != x:
			par[x] = par[par[x]]
			x = par[x]
		for q in 2:
			var y := at[idx[3 * t + q + 1]]
			while par[y] != y:
				par[y] = par[par[y]]
				y = par[y]
			if x != y:
				par[y] = x
	var parts := {}   # 根 → [向き, 面積, 小さい角, 大きい角, 平らで立っているか]
	var root := PackedInt32Array()
	root.resize(n)
	for t in n:
		var p := v[idx[3 * t]]
		var q := v[idx[3 * t + 1]]
		var r := v[idx[3 * t + 2]]
		var x := at[idx[3 * t]]
		while par[x] != x:
			x = par[x]
		root[t] = x
		var cr := (q - p).cross(r - p)
		var g: Variant = parts.get(x)
		if g == null:
			g = [Vector3.ZERO, 0.0, p, p, true]
			parts[x] = g
		elif not g[4]:
			continue
		var len := cr.length()
		if len > 1e-7:
			var nn := cr / len
			if g[0] == Vector3.ZERO:
				g[0] = nn
				g[4] = absf(nn.y) < 0.4
			elif absf(nn.dot(g[0])) < 0.97:
				g[4] = false
		g[1] += 0.5 * len
		g[2] = (g[2] as Vector3).min(p).min(q).min(r)
		g[3] = (g[3] as Vector3).max(p).max(q).max(r)
		var d: Vector3 = g[3] - g[2]
		if d.y > MAX_H or maxf(d.x, d.z) > MAX_W:
			g[4] = false
	var count := 0
	for g: Array in parts.values():
		if g[4]:
			var d: Vector3 = g[3] - g[2]
			var w := Vector2(d.x, d.z).length()
			g[4] = g[2].y > 0.2 and d.y > MIN and w > MIN and maxf(w, d.y) < 6.0 * minf(w, d.y) and g[1] > 0.45 * w * d.y
			count += int(g[4])
	var mark := PackedByteArray()
	mark.resize(n)
	if count > 0:
		for t in n:
			mark[t] = int(parts[root[t]][4])
	return [count, mark]


## 印の付いた三角形を別のメッシュに移す。[残りのメッシュ, 窓のメッシュ, 窓の面ごとのもとの面の番号]
static func _cut(src: ArrayMesh, plan: Dictionary) -> Array:
	var out := ArrayMesh.new()
	var win_mesh := ArrayMesh.new()
	var from: Array[int] = []
	for s in src.get_surface_count():
		var a := src.surface_get_arrays(s)
		var fl := src.surface_get_format(s) & ~(Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES | Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
		if plan.has(s):
			var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range((a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()))
			var mark: PackedByteArray = plan[s]
			var keep := PackedInt32Array()
			var win := PackedInt32Array()
			for t in mark.size():
				var to := win if mark[t] else keep
				to.append(idx[3 * t])
				to.append(idx[3 * t + 1])
				to.append(idx[3 * t + 2])
			win_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _compact(a, win), [], {}, fl)
			from.append(s)
			# 全部が窓でも、面の番号がずれないように小さな (見えない) 三角形を残す
			a[Mesh.ARRAY_INDEX] = keep if not keep.is_empty() else PackedInt32Array([idx[0], idx[0], idx[0]])
		out.add_surface_from_arrays(src.surface_get_primitive_type(s), a, [], {}, fl)
		out.surface_set_material(s, src.surface_get_material(s))
		out.surface_set_name(s, src.surface_get_name(s))
	return [out, win_mesh, from]


## idx が使う頂点だけの配列
static func _compact(a: Array, idx: PackedInt32Array) -> Array:
	var nv := (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var to := {}
	var order := PackedInt32Array()
	var ni := PackedInt32Array()
	for i in idx:
		if not to.has(i):
			to[i] = order.size()
			order.append(i)
		ni.append(to[i])
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for k in Mesh.ARRAY_MAX:
		if a[k] == null or k == Mesh.ARRAY_INDEX:
			continue
		var w: int = a[k].size() / nv
		var o = a[k].duplicate()
		o.resize(order.size() * w)
		for i in order.size():
			for q in w:
				o[i * w + q] = a[k][order[i] * w + q]
		out[k] = o
	out[Mesh.ARRAY_INDEX] = ni
	return out
