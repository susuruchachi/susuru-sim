class_name ColladaLoader
extends RefCounted
## COLLADA (.dae) を実行中に読み込む (PC・スマホ・iPad・Web のどれでも動く。Blender は要らない)。
## SketchUp が書き出す .dae を主な相手にしている:
## - 単位 (<unit meter>) と上向きの軸 (<up_axis>) を、メートル・Y 上 (Godot) に直す
## - 部品 (グループ・コンポーネント) を全部、材質ごとの 1 つの面にまとめる (描画が軽い)
## - 鏡に映した (反転した) 部品は、三角形の向き (表裏) を戻す。
##   SketchUp は面の表と裏を別の三角形で書き出すので、ここを戻さないと反転した側だけ
##   裏の色 (と裏向きの光) が見えて「半分だけ色がおかしい」ことになる
## - 船のまわりの大きな平らな板 (海面・地面) は部品ごと取り除く (remove_sea_plane)
## - 線 (<lines>) は読まない

const NS_SKIP := {"lines": true, "linestrips": true, "extra": true, "library_cameras": true,
		"library_lights": true, "library_animations": true, "library_controllers": true, "asset_contributor": true}

const NUMERIC := {"float_array": true, "p": true, "vcount": true, "matrix": true, "translate": true,
		"rotate": true, "scale": true, "color": true}

static var last_error := ""
## 読み込んだときの補足 (海面を取り除いた、など)
static var last_info := ""
## SketchUp の .skp から読んだ、縮小された部品の置き方 (SkpScale.read の結果)。
## 古い SketchUp の .dae 書き出しが捨てた縮尺を、同じ行列の <matrix> に掛け直す
static var scale_fix: Array = []
## 三角形 (表裏をまとめる前の数) がこれより多いときは、小さな部品から省いて軽くする。0 = 省かない。
## スマホ・iPad 250 万 (RMS Adriatic 2 の 180 万はそのまま)、Web 150 万、PC は省かない
static var max_triangles := 2500000 if OS.has_feature("mobile") else (1500000 if OS.has_feature("web") else 0)


## bytes: .dae の中身。read_file: 画像の相対パス (String) -> PackedByteArray。読めない場合は空を返す
static func load_dae(bytes: PackedByteArray, model_name: String, read_file: Callable, remove_sea_plane := true) -> Node3D:
	last_error = ""
	last_info = ""
	var t0 := Time.get_ticks_msec()
	var doc := _parse_xml(bytes)
	if doc.is_empty():
		last_error = "COLLADA (.dae) の中身を読めません"
		return null
	var L := _Lib.new()
	L.read_file = read_file
	L.set_scale_fix(ModelLoader.side_fix if ModelLoader.on_side() else scale_fix)
	L.index(doc)
	var scene := L.find_scene(doc)
	if scene.is_empty():
		last_error = ".dae に場面 (visual_scene) がありません"
		return null
	# 単位と上向きの軸
	var meter := 1.0
	var up := "Y_UP"
	var asset := _child(doc, "asset")
	if not asset.is_empty():
		var u := _child(asset, "unit")
		if not u.is_empty() and u.a.has("meter"):
			meter = float(u.a["meter"])
		var ua := _child(asset, "up_axis")
		if not ua.is_empty():
			up = String(ua.t).strip_edges()
	var conv := Basis.IDENTITY
	if up == "Z_UP":
		conv = Basis(Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0))  # (x, y, z) -> (x, z, -y)
	elif up == "X_UP":
		conv = Basis(Vector3(0, 1, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1))  # (x, y, z) -> (-y, x, z)
	var root_xf := Transform3D(conv.scaled(Vector3.ONE * meter), Vector3.ZERO)

	# 1) 場面をたどって、置かれている部品 (形 + 位置 + 材質の対応) を並べる
	var insts: Array = []
	for n in scene.c:
		if n.n == "node":
			L.walk(n, root_xf, insts, 0)
	if insts.is_empty():
		last_error = ".dae に形がありません"
		return null

	if L.fixed > 0:
		last_info = ".skp の縮尺で %d 個の部品の大きさを直しました" % L.fixed

	# 2) 船から遠く離れて散らばった部品を外す (これが混じると全長も海面の板の判定も狂う)
	var strays := _drop_strays(L, insts)
	if strays > 0:
		last_info += ("\n" if last_info != "" else "") + \
				"船から遠く離れた所に飛んでいた部品を %d 個取り除きました (古い SketchUp の書き出しで縮尺が失われたもの。元の .skp を「SketchUp の .skp で大きさを直す」で選ぶと正しい位置に戻せます)" % strays

	# 海面・地面の大きな平らな板を見つけて外す
	var removed := 0
	if remove_sea_plane:
		removed = _drop_sea_planes(L, insts)
		if removed > 0:
			last_info += ("\n" if last_info != "" else "") + "モデルに入っていた海面 (大きな平らな板) を %d 枚取り除きました" % removed

	# 3) 三角形が多すぎるときは、小さな部品から省いて軽くする (スマホ・iPad で落ちないように)
	if max_triangles > 0:
		_drop_small_parts(L, insts, max_triangles)

	# 4) 材質ごとに三角形をまとめる。最後に使った形は、展開した三角形をすぐ捨てる
	var uses := {}
	for it: Dictionary in insts:
		if not it.get("drop", false):
			uses[it.geom] = uses.get(it.geom, 0) + 1
	var acc := {}  # 材質 id -> {pos, nrm, uv, has_tex}
	var order: Array = []
	var ranges := PackedInt32Array()  # [部品番号, 面の番号 (order の位置), 始めの頂点, 頂点数] の並び
	for ii in insts.size():
		var it: Dictionary = insts[ii]
		if it.get("drop", false):
			continue
		var g: Dictionary = L.bound(it.geom, it.bind)
		var xf: Transform3D = it.xf
		var mirror := xf.basis.determinant() < 0.0
		var nb := xf.basis.inverse().transposed()
		var s := pow(absf(nb.determinant()), 1.0 / 3.0)
		var nxf := Transform3D(nb / s if s > 1e-12 else nb, Vector3.ZERO)
		var tag: String = it.get("tag", "")
		for prim: Dictionary in g.prims:
			var key: String = prim.key if tag == "" else tag + "\n" + prim.key
			if not acc.has(key):
				acc[key] = {"pos": PackedVector3Array(), "nrm": PackedVector3Array(), "uv": PackedVector2Array(),
						"mid": prim.mid, "double": prim.double, "tag": tag}
				order.append(key)
			var a: Dictionary = acc[key]
			if mirror and prim.pos_m.is_empty():
				_make_mirrored(prim)
			var p: PackedVector3Array = prim.pos_m if mirror else prim.pos
			var nn: PackedVector3Array = prim.nrm_m if mirror else prim.nrm
			var uv: PackedVector2Array = prim.uv_m if mirror else prim.uv
			var start: int = a.pos.size()
			a.pos.append_array(xf * p)
			a.nrm.append_array(nxf * nn)
			if uv.size() == p.size():
				a.uv.append_array(uv)
			else:
				var z := PackedVector2Array()
				z.resize(p.size())
				a.uv.append_array(z)
			ranges.append_array([ii, order.find(key), start, p.size()])
		uses[it.geom] -= 1
		if uses[it.geom] == 0:
			L.release(it.geom)

	# 舵・スクリュー (tag 付き) は部品ごとに別の面の集まりにする。tag "" が船の本体
	var meshes := {"": ArrayMesh.new()}
	var surf_of := {}
	for key: String in order:
		var a: Dictionary = acc[key]
		if a.pos.size() < 3:
			continue
		if not meshes.has(a.tag):
			meshes[a.tag] = ArrayMesh.new()
		var mesh: ArrayMesh = meshes[a.tag]
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = a.pos
		arr[Mesh.ARRAY_NORMAL] = a.nrm
		arr[Mesh.ARRAY_TEX_UV] = a.uv
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var si := mesh.get_surface_count() - 1
		mesh.surface_set_material(si, L.material(a.mid, a.double))
		mesh.surface_set_name(si, L.material_name(a.mid) + (" (両面)" if a.double else ""))
		surf_of[order.find(key)] = [a.tag, si]
		acc.erase(key)  # 写し終えた配列を空ける
	var total := 0
	for t: String in meshes:
		total += (meshes[t] as ArrayMesh).get_surface_count()
	if total == 0:
		last_error = ".dae に三角形がありません"
		return null
	# 部品ごとの範囲 (物理の船体を作るときに、スクリューなどの小さな部品を見分けるのに使う)
	var prs := {}
	for t: String in meshes:
		prs[t] = PackedInt32Array()
	for i in range(0, ranges.size(), 4):
		if surf_of.has(ranges[i + 1]):
			var ts: Array = surf_of[ranges[i + 1]]
			var pr: PackedInt32Array = prs[ts[0]]
			pr.append_array([ranges[i], ts[1], ranges[i + 2], ranges[i + 3]])
			prs[ts[0]] = pr

	var root := Node3D.new()
	root.name = model_name
	for t: String in meshes:
		var mesh: ArrayMesh = meshes[t]
		if mesh.get_surface_count() == 0:
			continue
		mesh.set_meta("part_ranges", prs[t])
		var mi := MeshInstance3D.new()
		mi.name = "Mesh" if t == "" else t.validate_node_name()
		mi.mesh = mesh
		root.add_child(mi)
	var mesh: ArrayMesh = meshes[""]
	root.set_meta("source_format", "dae")
	print("ColladaLoader: %s  部品 %d  三角形 %d  材質 %d  %d ms%s" % [model_name, insts.size(),
			_tri_count(mesh), mesh.get_surface_count(), Time.get_ticks_msec() - t0,
			("  " + last_info) if last_info != "" else ""])
	return root


## 三角形が budget を超えるとき、小さな部品 (鎖・手すり・リベットなど遠目に見えない物) から省く。
## 船の長さの 3% より大きい部品は省かない
static func _drop_small_parts(L: _Lib, insts: Array, budget: int) -> void:
	var total := 0
	var all := AABB()
	var have := false
	var cand: Array = []
	for ii in insts.size():
		var it: Dictionary = insts[ii]
		if it.get("drop", false):
			continue
		var g: Dictionary = L.geometry(it.geom)
		total += int(g.tris)
		var bb: AABB = (it.xf as Transform3D) * (g.aabb as AABB)
		all = bb if not have else all.merge(bb)
		have = true
		cand.append([bb.get_longest_axis_size(), ii, int(g.tris)])
	if total <= budget or not have:
		return
	cand.sort_custom(func(a, b): return a[0] < b[0])
	var limit := 0.03 * all.get_longest_axis_size()
	var n := 0
	var cut := 0
	for c: Array in cand:
		if total <= budget or c[0] > limit:
			break
		if c[2] == 0:
			continue
		insts[c[1]].drop = true
		total -= c[2]
		cut += c[2]
		n += 1
	if n > 0:
		last_info += ("\n" if last_info != "" else "") + \
				"重すぎるので、小さな部品 %d 個 (三角形 %d 万) を省いて軽くしました" % [n, cut / 10000]


static func _tri_count(mesh: ArrayMesh) -> int:
	var n := 0
	for s in mesh.get_surface_count():
		n += mesh.surface_get_array_len(s) / 3
	return n


## 反転した部品用に、三角形の頂点の順番を入れ替えたものを作る
static func _make_mirrored(prim: Dictionary) -> void:
	var p: PackedVector3Array = prim.pos
	var n: PackedVector3Array = prim.nrm
	var uv: PackedVector2Array = prim.uv
	var pm := p.duplicate()
	var nm := n.duplicate()
	var uvm := uv.duplicate()
	var has_uv := uv.size() == p.size()
	for i in range(0, p.size() - 2, 3):
		pm[i + 1] = p[i + 2]; pm[i + 2] = p[i + 1]
		nm[i + 1] = n[i + 2]; nm[i + 2] = n[i + 1]
		if has_uv:
			uvm[i + 1] = uv[i + 2]; uvm[i + 2] = uv[i + 1]
	prim.pos_m = pm
	prim.nrm_m = nm
	prim.uv_m = uvm


## 本体 (いちばん三角形の多いまとまり) から、本体の長さの半分より遠く離れた部品を外す。
## 水平な板 (海面など) はまとまりを決めるのには使わない。離れた部品が多い (三角形の 5% 以上) ときは
## 並べて作った別の物かもしれないので何もしない
static func _drop_strays(L: _Lib, insts: Array) -> int:
	var boxes: Array = []
	var total := 0
	for ii in insts.size():
		var it: Dictionary = insts[ii]
		var g: Dictionary = L.geometry(it.geom)
		if int(g.tris) == 0:
			continue
		var bb: AABB = (it.xf as Transform3D) * (g.aabb as AABB)
		total += int(g.tris)
		if bb.size.y >= 0.002 * maxf(bb.size.x, bb.size.z):
			boxes.append([bb, int(g.tris), ii])
	var main: Array = boxes
	for ax in [0, 2, 1, 0, 2]:
		main.sort_custom(func(a, b): return a[0].position[ax] < b[0].position[ax])
		# 重なりながら続く区間にまとめ、いちばん三角形の多い区間を芯にする
		var runs: Array = []  # [始め, 終わり, 三角形, 部品]
		for b: Array in main:
			var p: float = b[0].position[ax]
			var e: float = b[0].end[ax]
			if runs.is_empty() or p > runs.back()[1]:
				runs.append([p, e, 0, []])
			var r: Array = runs.back()
			r[1] = maxf(r[1], e)
			r[2] += b[1]
			r[3].append(b)
		if runs.size() < 2:
			continue
		var k := 0
		for i in runs.size():
			if runs[i][2] > runs[k][2]:
				k = i
		var size := AABB(runs[k][3][0][0])
		for b: Array in runs[k][3]:
			size = size.merge(b[0])
		var gap := 0.5 * size.get_longest_axis_size()
		var i0 := k
		while i0 > 0 and runs[i0][0] - runs[i0 - 1][1] <= gap:
			i0 -= 1
		var i1 := k
		while i1 < runs.size() - 1 and runs[i1 + 1][0] - runs[i1][1] <= gap:
			i1 += 1
		main = []
		for i in range(i0, i1 + 1):
			main.append_array(runs[i][3])
	if main.size() == boxes.size() or main.is_empty():
		return 0
	var core: AABB = main[0][0]
	for b: Array in main:
		core = core.merge(b[0])
	core = core.grow(0.5 * core.get_longest_axis_size())
	var far: Array = []
	var far_tris := 0
	for ii in insts.size():
		var it: Dictionary = insts[ii]
		var g: Dictionary = L.geometry(it.geom)
		if int(g.tris) > 0 and not core.intersects((it.xf as Transform3D) * (g.aabb as AABB)):
			far.append(ii)
			far_tris += int(g.tris)
	if far_tris > 0.05 * total:
		return 0
	for ii: int in far:
		insts[ii].drop = true
	return far.size()


## 海面・地面: 厚みがほとんど無い水平な板で、ほかの部品全部を合わせた範囲より横にずっと広いもの
static func _drop_sea_planes(L: _Lib, insts: Array) -> int:
	var cands: Array = []
	var others := AABB()
	var have := false
	for ii in insts.size():
		var it: Dictionary = insts[ii]
		if it.get("drop", false):
			continue
		var g: Dictionary = L.geometry(it.geom)
		var bb: AABB = (it.xf as Transform3D) * (g.aabb as AABB)
		it.aabb = bb
		var horiz := maxf(bb.size.x, bb.size.z)
		if bb.size.y < 0.002 * horiz and horiz > 0.0:
			cands.append(ii)
		else:
			others = bb if not have else others.merge(bb)
			have = true
	if not have:
		return 0
	var n := 0
	for ii: int in cands:
		var bb: AABB = insts[ii].aabb
		var wide := bb.size.x > 1.3 * others.size.x or bb.size.z > 1.3 * others.size.z
		# 船の水線のあたりの高さにあり、船を下から覆っている
		var covers := bb.position.x <= others.position.x and bb.end.x >= others.end.x \
				and bb.position.z <= others.position.z and bb.end.z >= others.end.z
		if wide and covers:
			insts[ii].drop = true
			n += 1
	return n


# ======================================================================
# XML を小さな木にする (Godot の XMLParser は C++ なので速い)
# 要素 = {n: 名前, a: 属性, c: 子, t: 文字}
# ======================================================================

static func _parse_xml(bytes: PackedByteArray) -> Dictionary:
	var xp := XMLParser.new()
	if xp.open_buffer(bytes) != OK:
		return {}
	var root := {}
	var stack: Array = []
	var skip_depth := 0
	while xp.read() == OK:
		match xp.get_node_type():
			XMLParser.NODE_ELEMENT:
				var name := xp.get_node_name()
				var empty := xp.is_empty()
				if skip_depth > 0:
					if not empty:
						skip_depth += 1
					continue
				if NS_SKIP.has(name):
					if not empty:
						skip_depth = 1
					continue
				var a := {}
				for i in xp.get_attribute_count():
					a[xp.get_attribute_name(i)] = xp.get_attribute_value(i)
				var e := {"n": name, "a": a, "c": [], "t": ""}
				if stack.is_empty():
					root = e
				else:
					stack.back().c.append(e)
				if not empty:
					stack.append(e)
			XMLParser.NODE_ELEMENT_END:
				if skip_depth > 0:
					skip_depth -= 1
					continue
				if not stack.is_empty():
					var e: Dictionary = stack.pop_back()
					# 数の並びはすぐ数の配列にする。文字のまま持つと 1 文字 4 バイトで、
					# 大きな .dae ではメモリが元のファイルの何倍にもなって iPad などで落ちる
					if NUMERIC.has(e.n):
						e.f = String(e.t).split_floats(" ", false)
						e.t = ""
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				if skip_depth == 0 and not stack.is_empty():
					stack.back().t += xp.get_node_data()
	return root


static func _child(e: Dictionary, name: String) -> Dictionary:
	for c: Dictionary in e.c:
		if c.n == name:
			return c
	return {}


static func _children(e: Dictionary, name: String) -> Array:
	var out: Array = []
	for c: Dictionary in e.c:
		if c.n == name:
			out.append(c)
	return out


static func _find(e: Dictionary, name: String) -> Dictionary:
	if e.n == name:
		return e
	for c: Dictionary in e.c:
		var f := _find(c, name)
		if not f.is_empty():
			return f
	return {}


static func _ref(url: String) -> String:
	return url.substr(1) if url.begins_with("#") else url


static func _nums(e: Dictionary) -> PackedFloat64Array:
	return e.f if e.has("f") else String(e.t).split_floats(" ", false)


static func _matrix(e: Dictionary) -> Transform3D:
	var t := Transform3D.IDENTITY
	for c: Dictionary in e.c:
		match c.n:
			"matrix":
				var f := _nums(c)
				if f.size() >= 12:
					var m := Transform3D(Basis(Vector3(f[0], f[4], f[8]), Vector3(f[1], f[5], f[9]), Vector3(f[2], f[6], f[10])),
							Vector3(f[3], f[7], f[11]))
					t = t * m
			"translate":
				var f := _nums(c)
				if f.size() >= 3:
					t = t * Transform3D(Basis.IDENTITY, Vector3(f[0], f[1], f[2]))
			"rotate":
				var f := _nums(c)
				if f.size() >= 4 and Vector3(f[0], f[1], f[2]).length() > 0.0:
					t = t * Transform3D(Basis(Vector3(f[0], f[1], f[2]).normalized(), deg_to_rad(f[3])), Vector3.ZERO)
			"scale":
				var f := _nums(c)
				if f.size() >= 3:
					t = t * Transform3D(Basis.from_scale(Vector3(f[0], f[1], f[2])), Vector3.ZERO)
	return t


# ======================================================================
# ライブラリ (形・材質・画像・部品の型) の索引と、形の展開
# ======================================================================

class _Lib:
	var read_file: Callable
	var geoms := {}      # id -> 要素
	var geom_cache := {}  # id -> 展開した形
	var nodes := {}      # id -> 要素 (library_nodes と場面の中の id 付き node)
	var mats := {}       # id -> 要素
	var effects := {}    # id -> 要素
	var images := {}     # id -> 要素
	var scenes := {}     # id -> 要素
	var mat_cache := {}
	var tex_cache := {}
	var walk_count := 0
	var tag_count := 0
	var fix := {}  # 移動 x (インチ、丸め) -> [[13 個の値], ...]
	var fixed := 0

	func set_scale_fix(list: Array) -> void:
		for m in list:
			if m is Array and m.size() >= 13:
				var k := roundi(float(m[9]))
				if not fix.has(k):
					fix[k] = []
				fix[k].append(m)

	## .skp で縮小されていた置き方なら、その縮尺を掛ける (.dae の行列は縮尺なしの値で書かれている)
	func apply_fix(n: Dictionary, local: Transform3D) -> Transform3D:
		if fix.is_empty() or ColladaLoader._child(n, "matrix").is_empty():
			return local
		var b := local.basis
		var o := local.origin
		var v := [b.x.x, b.y.x, b.z.x, b.x.y, b.y.y, b.z.y, b.x.z, b.y.z, b.z.z, o.x, o.y, o.z]
		var k := roundi(o.x)
		for kk in [k, k - 1, k + 1]:
			for m: Array in fix.get(kk, []):
				var same := true
				for i in 12:
					if absf(float(m[i]) - v[i]) > 1.0e-4 + 1.0e-6 * absf(v[i]):
						same = false
						break
				if same:
					var sc := float(m[12])
					fixed += 1
					return Transform3D(b * sc, o * sc)
		return local

	func index(e: Dictionary) -> void:
		var id: String = e.a.get("id", "")
		if id != "":
			match e.n:
				"geometry": geoms[id] = e
				"node": nodes[id] = e
				"material": mats[id] = e
				"effect": effects[id] = e
				"image": images[id] = e
				"visual_scene": scenes[id] = e
		if e.n == "geometry":
			return  # 形の中は索引しない (速さのため)
		for c: Dictionary in e.c:
			index(c)

	func find_scene(doc: Dictionary) -> Dictionary:
		var sc := ColladaLoader._child(doc, "scene")
		if not sc.is_empty():
			var ivs := ColladaLoader._child(sc, "instance_visual_scene")
			if not ivs.is_empty():
				var id := ColladaLoader._ref(ivs.a.get("url", ""))
				if scenes.has(id):
					return scenes[id]
		for k in scenes:
			return scenes[k]
		return {}

	## 部品の木をたどる (コンポーネントの使い回し instance_node も展開する)
	## tag: 舵・スクリュー・砲塔・旗の名前の節の下なら、その部品の名前 (別の MeshInstance3D にして動かせるように)
	func walk(n: Dictionary, parent: Transform3D, out: Array, depth: int, tag := "") -> void:
		if tag == "":
			var nm: String = n.a.get("name", n.a.get("id", ""))
			if nm != "" and (ShipAppendages.classify(nm) != "" or WeaponRig.is_turret_name(nm) or ModelFlags.is_flag_name(nm)):
				tag_count += 1
				tag = "%s#%d" % [nm, tag_count]
		if depth > 64:
			return
		walk_count += 1
		if walk_count > 2000000:
			return
		var xf := parent * apply_fix(n, ColladaLoader._matrix(n))
		for c: Dictionary in n.c:
			match c.n:
				"instance_geometry":
					var gid := ColladaLoader._ref(c.a.get("url", ""))
					if not geoms.has(gid):
						continue
					var bind := {}
					var bm := ColladaLoader._child(c, "bind_material")
					if not bm.is_empty():
						var tc := ColladaLoader._child(bm, "technique_common")
						if not tc.is_empty():
							for im: Dictionary in ColladaLoader._children(tc, "instance_material"):
								bind[im.a.get("symbol", "")] = ColladaLoader._ref(im.a.get("target", ""))
					out.append({"geom": gid, "xf": xf, "bind": bind, "tag": tag})
				"node":
					walk(c, xf, out, depth + 1, tag)
				"instance_node":
					var nid := ColladaLoader._ref(c.a.get("url", ""))
					if nodes.has(nid):
						walk(nodes[nid], xf, out, depth + 1, tag)

	## 形を三角形の並び (Godot の表向き = 時計回り) に展開する。材質の記号 (symbol) ごと
	func geometry(id: String) -> Dictionary:
		if geom_cache.has(id):
			return geom_cache[id]
		var g := {"prims": [], "aabb": AABB(), "tris": 0}
		geom_cache[id] = g
		var mesh := ColladaLoader._child(geoms[id], "mesh")
		if mesh.is_empty():
			return g
		var sources := {}
		for s: Dictionary in ColladaLoader._children(mesh, "source"):
			var fa := ColladaLoader._child(s, "float_array")
			if fa.is_empty():
				continue
			var stride := 1
			var tc := ColladaLoader._child(s, "technique_common")
			if not tc.is_empty():
				var acc := ColladaLoader._child(tc, "accessor")
				if not acc.is_empty():
					stride = int(acc.a.get("stride", "1"))
			sources[s.a.get("id", "")] = {"f": ColladaLoader._nums(fa), "stride": maxi(stride, 1)}
		var vpos := ""
		var vnrm := ""
		var verts := ColladaLoader._child(mesh, "vertices")
		var verts_id: String = verts.a.get("id", "") if not verts.is_empty() else ""
		if not verts.is_empty():
			for inp: Dictionary in ColladaLoader._children(verts, "input"):
				match inp.a.get("semantic", ""):
					"POSITION": vpos = ColladaLoader._ref(inp.a.get("source", ""))
					"NORMAL": vnrm = ColladaLoader._ref(inp.a.get("source", ""))
		var have_box := false
		var lo := Vector3.ZERO
		var hi := Vector3.ZERO
		for prim: Dictionary in mesh.c:
			if not prim.n in ["triangles", "polylist", "polygons", "trifans", "tristrips"]:
				continue
			if prim.n in ["trifans", "tristrips"]:
				continue  # SketchUp などは使わない。まれなので読まない
			var inputs := ColladaLoader._children(prim, "input")
			var stride := 0
			var o_v := -1
			var o_n := -1
			var o_t := -1
			var src_n := vnrm
			var src_t := ""
			var src_p := vpos
			for inp: Dictionary in inputs:
				var off := int(inp.a.get("offset", "0"))
				stride = maxi(stride, off + 1)
				var src := ColladaLoader._ref(inp.a.get("source", ""))
				match inp.a.get("semantic", ""):
					"VERTEX":
						o_v = off
						if src != verts_id and sources.has(src):
							src_p = src
					"NORMAL":
						o_n = off; src_n = src
					"TEXCOORD":
						if o_t < 0 or inp.a.get("set", "0") == "0":
							o_t = off; src_t = src
			if o_v < 0 or not sources.has(src_p):
				continue
			if o_n < 0 and src_n != "":
				o_n = o_v  # 法線は頂点に付いている
			# 多角形の頂点の数
			var vcount := PackedInt32Array()
			var idx := PackedFloat64Array()
			if prim.n == "polygons":
				for pe: Dictionary in ColladaLoader._children(prim, "p"):
					var f := ColladaLoader._nums(pe)
					vcount.append(f.size() / stride)
					idx.append_array(f)
			else:
				var pe := ColladaLoader._child(prim, "p")
				if pe.is_empty():
					continue
				idx = ColladaLoader._nums(pe)
				if prim.n == "polylist":
					var vc := ColladaLoader._child(prim, "vcount")
					for x in ColladaLoader._nums(vc):
						vcount.append(int(x))
			var P: PackedFloat64Array = sources[src_p].f
			var ps: int = sources[src_p].stride
			var N := PackedFloat64Array()
			var ns := 3
			if o_n >= 0 and sources.has(src_n):
				N = sources[src_n].f
				ns = sources[src_n].stride
			var T := PackedFloat64Array()
			var ts := 2
			if o_t >= 0 and sources.has(src_t):
				T = sources[src_t].f
				ts = sources[src_t].stride
			# 三角形の角 (idx の中の位置) の並び。Godot の表向きにするため 2 番目と 3 番目を入れ替える
			var corners := PackedInt32Array()
			if vcount.is_empty():
				var nt := idx.size() / (stride * 3)
				corners.resize(nt * 3)
				for t in nt:
					var b := t * 3 * stride
					corners[t * 3] = b
					corners[t * 3 + 1] = b + 2 * stride
					corners[t * 3 + 2] = b + stride
			else:
				var b := 0
				for k in vcount:
					for j in range(1, k - 1):
						corners.append(b)
						corners.append(b + (j + 1) * stride)
						corners.append(b + j * stride)
					b += k * stride
			var nc := corners.size()
			var pos := PackedVector3Array()
			pos.resize(nc)
			var nrm := PackedVector3Array()
			nrm.resize(nc)
			var uv := PackedVector2Array()
			if not T.is_empty():
				uv.resize(nc)
			var np := P.size() / ps
			var nn := N.size() / maxi(ns, 1)
			var nt2 := T.size() / maxi(ts, 1)
			for k in nc:
				var c := corners[k]
				var vi := int(idx[c + o_v])
				if vi < 0 or vi >= np:
					vi = 0
				var v := Vector3(P[vi * ps], P[vi * ps + 1], P[vi * ps + 2])
				pos[k] = v
				if not have_box:
					lo = v; hi = v; have_box = true
				else:
					lo = lo.min(v); hi = hi.max(v)
				if not N.is_empty():
					var ni := int(idx[c + o_n])
					if ni >= 0 and ni < nn:
						nrm[k] = Vector3(N[ni * ns], N[ni * ns + 1], N[ni * ns + 2])
				if not T.is_empty():
					var ti := int(idx[c + o_t])
					if ti >= 0 and ti < nt2:
						uv[k] = Vector2(T[ti * ts], 1.0 - T[ti * ts + 1])
			# 法線が無いときは面の向きから作る (Godot の並びは時計回りなので向きに注意)
			if N.is_empty():
				for t in range(0, nc - 2, 3):
					var fnrm := (pos[t + 2] - pos[t]).cross(pos[t + 1] - pos[t]).normalized()
					nrm[t] = fnrm; nrm[t + 1] = fnrm; nrm[t + 2] = fnrm
			else:
				# 表向き (三角形の並び) を書き出された法線に合わせる。
				# SketchUp は反転したグループの形を、反転した後で表になるように並びを逆にして書き出す
				# (そのグループの中だけで見ると法線と並びが逆)。並びを法線に合わせておけば、
				# あとは置き方が反転している (行列式が負) ときだけ並びを入れ替えればどちらも正しくなる
				var has_uv := not uv.is_empty()
				for t in range(0, nc - 2, 3):
					var gn := (pos[t + 2] - pos[t]).cross(pos[t + 1] - pos[t])
					if gn.dot(nrm[t] + nrm[t + 1] + nrm[t + 2]) < 0.0:
						var tp := pos[t + 1]; pos[t + 1] = pos[t + 2]; pos[t + 2] = tp
						var tn := nrm[t + 1]; nrm[t + 1] = nrm[t + 2]; nrm[t + 2] = tn
						if has_uv:
							var tu := uv[t + 1]; uv[t + 1] = uv[t + 2]; uv[t + 2] = tu
			g.prims.append({"symbol": prim.a.get("material", ""), "pos": pos, "nrm": nrm, "uv": uv,
					"pos_m": PackedVector3Array(), "nrm_m": PackedVector3Array(), "uv_m": PackedVector2Array()})
		g.aabb = AABB(lo, hi - lo)
		g.tris = 0
		for pr: Dictionary in g.prims:
			g.tris += pr.pos.size() / 3
		mesh.c = []  # 元の数の並びはもう要らない (メモリを空ける)
		return g

	var bound_cache := {}

	## 部品に材質を当てはめた形。SketchUp は面の表と裏を別々の三角形で書き出すので、
	## 表と裏が同じ材質の三角形は 1 枚だけ残して両面で描く (三角形の数が 3 分の 2 くらいになる)
	func bound(id: String, bind: Dictionary) -> Dictionary:
		var g := geometry(id)
		var ck := id
		for prim: Dictionary in g.prims:
			ck += "|" + String(bind.get(prim.symbol, prim.symbol))
		if bound_cache.has(ck):
			return bound_cache[ck]
		# 材質ごとに集める
		var by_mid := {}
		var mids: Array = []
		for prim: Dictionary in g.prims:
			var mid: String = bind.get(prim.symbol, prim.symbol)
			if not by_mid.has(mid):
				by_mid[mid] = []
				mids.append(mid)
			by_mid[mid].append(prim)
		var out := {"prims": []}
		for mid: String in mids:
			var pos := PackedVector3Array()
			var nrm := PackedVector3Array()
			var uv := PackedVector2Array()
			for prim: Dictionary in by_mid[mid]:
				pos.append_array(prim.pos)
				nrm.append_array(prim.nrm)
				if prim.uv.size() == prim.pos.size():
					uv.append_array(prim.uv)
				else:
					var z := PackedVector2Array()
					z.resize(prim.pos.size())
					uv.append_array(z)
			var nt := pos.size() / 3
			var dup := PackedByteArray()
			dup.resize(nt)  # 0: 片面, 1: 両面にする, 2: 捨てる (裏の写し)
			var ndup := 0
			if by_mid[mid].size() > 1 or nt > 1:
				var seen := {}
				for t in nt:
					var a := pos[t * 3]
					var b := pos[t * 3 + 1]
					var c := pos[t * 3 + 2]
					var k := Vector3i(((a + b + c) * 333.333).round())
					if seen.has(k):
						var u: int = seen[k]
						if dup[u] == 0 and ColladaLoader._same_tri(pos, u, t) \
								and (nrm[u * 3] + nrm[t * 3]).length_squared() < 0.04:
							dup[u] = 1
							dup[t] = 2
							ndup += 1
					else:
						seen[k] = t
			if ndup == 0:
				out.prims.append({"key": mid, "mid": mid, "double": false, "pos": pos, "nrm": nrm, "uv": uv,
						"pos_m": PackedVector3Array(), "nrm_m": PackedVector3Array(), "uv_m": PackedVector2Array()})
				continue
			var parts := [[PackedVector3Array(), PackedVector3Array(), PackedVector2Array()],
					[PackedVector3Array(), PackedVector3Array(), PackedVector2Array()]]
			for t in nt:
				var d := dup[t]
				if d == 2:
					continue
				var q: Array = parts[d]
				for j in 3:
					q[0].append(pos[t * 3 + j])
					q[1].append(nrm[t * 3 + j])
					q[2].append(uv[t * 3 + j])
			for d in 2:
				if parts[d][0].is_empty():
					continue
				out.prims.append({"key": mid + ("#2" if d == 1 else ""), "mid": mid, "double": d == 1,
						"pos": parts[d][0], "nrm": parts[d][1], "uv": parts[d][2],
						"pos_m": PackedVector3Array(), "nrm_m": PackedVector3Array(), "uv_m": PackedVector2Array()})
		bound_cache[ck] = out
		if not bound_keys.has(id):
			bound_keys[id] = []
		bound_keys[id].append(ck)
		return out

	var bound_keys := {}  # 形 id -> bound_cache の鍵

	## この形をもう使わないので、展開した三角形を捨ててメモリを空ける
	func release(id: String) -> void:
		geom_cache[id] = {"prims": [], "aabb": AABB(), "tris": 0}
		for ck: String in bound_keys.get(id, []):
			bound_cache.erase(ck)
		bound_keys.erase(id)

	func material_name(id: String) -> String:
		if mats.has(id):
			return mats[id].a.get("name", id)
		return id

	func material(id: String, double_sided := false) -> Material:
		if double_sided:
			if mat_cache.has(id + "#2"):
				return mat_cache[id + "#2"]
			var m2 := (material(id) as StandardMaterial3D).duplicate() as StandardMaterial3D
			m2.cull_mode = BaseMaterial3D.CULL_DISABLED
			mat_cache[id + "#2"] = m2
			return m2
		if mat_cache.has(id):
			return mat_cache[id]
		var m := StandardMaterial3D.new()
		m.roughness = 0.75
		m.albedo_color = Color(0.8, 0.8, 0.8)
		mat_cache[id] = m
		m.resource_name = id
		if not mats.has(id):
			return m
		m.resource_name = String(mats[id].a.get("name", id))
		var ie := ColladaLoader._child(mats[id], "instance_effect")
		var eff_id := ColladaLoader._ref(ie.a.get("url", "")) if not ie.is_empty() else ""
		if not effects.has(eff_id):
			return m
		var eff: Dictionary = effects[eff_id]
		var prof := ColladaLoader._child(eff, "profile_COMMON")
		if prof.is_empty():
			return m
		# sampler -> surface -> image の対応
		var newparams := {}
		for np: Dictionary in ColladaLoader._children(prof, "newparam"):
			newparams[np.a.get("sid", "")] = np
		var tech := ColladaLoader._child(prof, "technique")
		var shading := {}
		for c: Dictionary in tech.c:
			if c.n in ["lambert", "phong", "blinn", "constant"]:
				shading = c
				break
		if shading.is_empty():
			return m
		var diffuse := ColladaLoader._child(shading, "diffuse")
		if diffuse.is_empty():
			diffuse = ColladaLoader._child(shading, "emission")
		if not diffuse.is_empty():
			var col := ColladaLoader._child(diffuse, "color")
			var tex := ColladaLoader._child(diffuse, "texture")
			if not col.is_empty():
				var f := ColladaLoader._nums(col)
				if f.size() >= 3:
					m.albedo_color = Color(f[0], f[1], f[2], f[3] if f.size() >= 4 else 1.0)
			if not tex.is_empty():
				var t := _texture_for(String(tex.a.get("texture", "")), newparams)
				if t:
					m.albedo_texture = t
					m.albedo_color = Color(1, 1, 1, 1)
					m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		# 透明: SketchUp は <transparent opaque="A_ONE"><color>.. a</color> と <transparency>
		var alpha := 1.0
		var tr := ColladaLoader._child(shading, "transparent")
		if not tr.is_empty():
			var col := ColladaLoader._child(tr, "color")
			if not col.is_empty():
				var f := ColladaLoader._nums(col)
				var opaque: String = tr.a.get("opaque", "A_ONE")
				if f.size() >= 4:
					if opaque == "RGB_ZERO":
						alpha = 1.0 - (f[0] + f[1] + f[2]) / 3.0
					else:
						alpha = f[3]
			var tp := ColladaLoader._child(shading, "transparency")
			if not tp.is_empty():
				var fl := ColladaLoader._child(tp, "float")
				if not fl.is_empty():
					alpha *= float(fl.t)
		alpha *= m.albedo_color.a
		if alpha < 0.99:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.albedo_color.a = clampf(alpha, 0.05, 1.0)
		else:
			m.albedo_color.a = 1.0
		return m

	func _texture_for(sampler: String, newparams: Dictionary) -> Texture2D:
		var image_id := sampler
		if newparams.has(sampler):
			var s2 := ColladaLoader._find(newparams[sampler], "source")
			if not s2.is_empty() and newparams.has(String(s2.t).strip_edges()):
				var surf := ColladaLoader._find(newparams[String(s2.t).strip_edges()], "init_from")
				if not surf.is_empty():
					image_id = String(surf.t).strip_edges()
		if not images.has(image_id):
			return null
		if tex_cache.has(image_id):
			return tex_cache[image_id]
		tex_cache[image_id] = null
		var init := ColladaLoader._find(images[image_id], "init_from")
		if init.is_empty() or not read_file.is_valid():
			return null
		var rel := String(init.t).strip_edges().uri_decode()
		if rel.begins_with("file://"):
			rel = rel.substr(7)
		var bytes: PackedByteArray = read_file.call(rel)
		if bytes.is_empty():
			bytes = read_file.call(rel.get_file())
		if bytes.is_empty():
			return null
		var img := ColladaLoader.image_from_bytes(bytes)
		if img == null:
			return null
		ModelImages.fit(img)
		img.generate_mipmaps()
		var t := ImageTexture.create_from_image(img)
		tex_cache[image_id] = t
		return t


## 三角形 u と t が同じ 3 点でできているか (順番は問わない)
static func _same_tri(pos: PackedVector3Array, u: int, t: int) -> bool:
	for i in 3:
		var p := pos[u * 3 + i]
		var hit := false
		for j in 3:
			if p.distance_squared_to(pos[t * 3 + j]) < 1.0e-6:
				hit = true
				break
		if not hit:
			return false
	return true


## 画像ファイルの中身から Image を作る (png / jpg / bmp / tga / webp)
static func image_from_bytes(b: PackedByteArray) -> Image:
	if b.size() < 4:
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if b[0] == 0x89 and b[1] == 0x50:
		err = img.load_png_from_buffer(b)
	elif b[0] == 0xFF and b[1] == 0xD8:
		err = img.load_jpg_from_buffer(b)
	elif b[0] == 0x42 and b[1] == 0x4D:
		err = img.load_bmp_from_buffer(b)
	elif b[0] == 0x52 and b[1] == 0x49 and b.size() > 12 and b[8] == 0x57:
		err = img.load_webp_from_buffer(b)
	else:
		err = img.load_tga_from_buffer(b)
	if err != OK or img.is_empty():
		return null
	if img.get_format() != Image.FORMAT_RGBA8 and img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGBA8)
	return img
