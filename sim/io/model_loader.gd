class_name ModelLoader
extends RefCounted
## 実行中に3Dモデルを読み込む。
## - .glb / .gltf : Godot 標準の GLTFDocument
## - .fbx         : Godot 4.3 以降の FBXDocument (ufbx)
## - .obj .stl .ply: ここにある小さな読み込み器 (スマホ・Web でも読める)
## - .dae (COLLADA, SketchUp の書き出しなど): collada_loader.gd (スマホ・Web でも読める)
## - .zip: 中身を user:// に展開して、中のモデル (.dae + 画像、.gltf + .bin など) を読む
## - .skp: SketchUp 独自の形式で、無料で読める部品がないので読めない (.dae で書き出してもらう)
## - それ以外 (.3ds .blend .usd .abc .x3d ...): PC に Blender があれば
##   tools/convert_with_blender.py で自動的に .glb に変換してから読み込む。
##   Blender の場所は環境変数 BLENDER か、よくあるインストール先から探す。

const NATIVE := ["glb", "gltf", "fbx", "dae", "obj", "stl", "ply", "zip"]
const VIA_BLENDER := ["blend", "3ds", "abc", "usd", "usda", "usdc", "usdz", "x3d", "wrl", "svg"]

## 最後のエラー (画面に出す用)
static var last_error := ""
## 読み込めたときの補足 (海面を取り除いた、など。画面に出す用)
static var last_info := ""
## 書き出した乗り物の .zip に入っていた設定 (vehicle.json)。無ければ空
static var last_vehicle := {}

## 裏のスレッドで読んでいる間の印 (begin_side〜end_side)。画面で開いているモデルの読み込みと、結果や展開先が混ざらないように分ける
static var _side := -1
static var side_fix: Array = []
static var side_tex := 0


static func begin_side(scale_fix: Array, tex_max: int) -> void:
	side_fix = scale_fix
	side_tex = tex_max
	_side = OS.get_thread_caller_id()


static func end_side() -> void:
	_side = -1


## 今のスレッドが裏の読み込みか
static func on_side() -> bool:
	return _side >= 0 and OS.get_thread_caller_id() == _side

const SKP_MESSAGE := "SketchUp (.skp) は SketchUp 独自の形式で、まだ直接は読めません。SketchUp の「ファイル › エクスポート › 3D モデル」で COLLADA (.dae) にして、画像のフォルダごと .zip にまとめて読み込んでください"


static func supported_extensions() -> PackedStringArray:
	var out := PackedStringArray()
	for e: String in NATIVE + VIA_BLENDER:
		out.append(e)
	return out


static func load_model(path: String) -> Node3D:
	last_error = ""
	last_info = ""
	var ext := path.get_extension().to_lower()
	match ext:
		"dae":
			var bytes := FileAccess.get_file_as_bytes(path)
			if bytes.is_empty():
				last_error = "ファイルを読めません: %s" % path
				return null
			return _dae(bytes, path.get_file(), path.get_base_dir())
		"zip":
			return _zip(path)
		"skp":
			last_error = SKP_MESSAGE
			return null
		"glb", "gltf":
			return _gltf(GLTFDocument.new(), GLTFState.new(), path, PackedByteArray())
		"fbx":
			return _gltf(FBXDocument.new(), FBXState.new(), path, PackedByteArray())
		"obj", "stl", "ply":
			var bytes := FileAccess.get_file_as_bytes(path)
			if bytes.is_empty():
				last_error = "ファイルを読めません: %s" % path
				return null
			return load_from_buffer(bytes, path.get_file(), path.get_base_dir())
	if ext in VIA_BLENDER:
		return _via_blender(path)
	last_error = "未対応の形式です: .%s" % ext
	return null


## ファイルの中身から読み込む (Web やスマホのファイル選択で使う)。
## .gltf で外部ファイル (.bin, 画像) を参照しているものは読めないので .glb を使う。
static func load_from_buffer(bytes: PackedByteArray, file_name: String, base_dir := "") -> Node3D:
	last_error = ""
	last_info = ""
	var ext := file_name.get_extension().to_lower()
	var mesh: ArrayMesh
	match ext:
		"dae":
			return _dae(bytes, file_name, base_dir)
		"zip":
			# 一度 user:// に書いてから開く (ZIPReader はファイルからしか読めない)
			var tmp := "user://import_tmp.zip"
			var f := FileAccess.open(tmp, FileAccess.WRITE)
			if f == null:
				last_error = "一時ファイルを書けません"
				return null
			f.store_buffer(bytes)
			f.close()
			var m := _zip(tmp, file_name.get_basename())
			DirAccess.remove_absolute(tmp)
			return m
		"skp":
			last_error = SKP_MESSAGE
			return null
		"glb", "gltf":
			return _gltf(GLTFDocument.new(), GLTFState.new(), "", bytes, base_dir)
		"fbx":
			return _gltf(FBXDocument.new(), FBXState.new(), "", bytes, base_dir)
		"obj":
			mesh = parse_obj(bytes.get_string_from_utf8(), base_dir)
		"stl":
			mesh = parse_stl(bytes)
		"ply":
			mesh = parse_ply(bytes)
		_:
			last_error = "この画面では .%s は読めません (.glb / .dae / .zip / .obj / .stl / .ply / .fbx にしてください)" % ext
			return null
	if mesh == null or mesh.get_surface_count() == 0:
		if last_error == "":
			last_error = "三角形が見つかりません: %s" % file_name
		return null
	var root := Node3D.new()
	root.name = file_name.get_basename()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)
	root.set_meta("source_format", ext)
	return root


static func _dae(bytes: PackedByteArray, file_name: String, base_dir: String) -> Node3D:
	var read := func(rel: String) -> PackedByteArray:
		if base_dir == "" or rel.is_absolute_path() and not FileAccess.file_exists(rel):
			return PackedByteArray()
		var p := rel if rel.is_absolute_path() else base_dir.path_join(rel)
		return FileAccess.get_file_as_bytes(p) if FileAccess.file_exists(p) else PackedByteArray()
	var m := ColladaLoader.load_dae(bytes, file_name.get_basename(), read)
	last_error = ColladaLoader.last_error
	last_info = ColladaLoader.last_info
	return m


## .zip: 中身を user://imported/<名前>/ に展開して、中のモデルを読む。
## 中のモデルは glb > gltf > fbx > dae > obj > stl > ply の順に、いちばん浅い所のものを選ぶ
static func _zip(path: String, name := "") -> Node3D:
	var zr := ZIPReader.new()
	if zr.open(path) != OK:
		last_error = ".zip を開けません"
		return null
	var files := zr.get_files()
	if name == "":
		name = path.get_file().get_basename()
	var safe := ""
	for ch in name:
		safe += ch if ch.is_valid_identifier() or ch in "-_" or ch.unicode_at(0) > 127 else "_"
	if not on_side():
		last_vehicle = {}
	var dest := ("user://imported/_side" if on_side() else "user://imported").path_join(safe if safe != "" else "model")
	_remove_dir(dest)
	DirAccess.make_dir_recursive_absolute(dest)
	var total := 0
	var best := ""
	var best_rank := 999
	for f in files:
		if f.ends_with("/") or f.contains("..") or f.begins_with("/") or f.contains(":") or f.begins_with("__MACOSX"):
			continue
		var data := zr.read_file(f)
		total += data.size()
		if total > 2_000_000_000:
			last_error = ".zip の中身が大きすぎます"
			zr.close()
			return null
		var out := dest.path_join(f)
		DirAccess.make_dir_recursive_absolute(out.get_base_dir())
		var fa := FileAccess.open(out, FileAccess.WRITE)
		if fa == null:
			continue
		fa.store_buffer(data)
		fa.close()
		var ext := f.get_extension().to_lower()
		if f.get_file() == "vehicle.json":
			var v = JSON.parse_string(data.get_string_from_utf8())
			if v is Dictionary and not on_side():
				last_vehicle = v
		var r := ["glb", "gltf", "fbx", "dae", "obj", "stl", "ply"].find(ext)
		if r >= 0:
			r = r * 100 + f.count("/")
			if r < best_rank:
				best_rank = r
				best = out
		elif ext == "skp" and best == "":
			best = out
	zr.close()
	if best == "":
		last_error = ".zip の中に 3D モデル (glb / gltf / fbx / dae / obj / stl / ply) がありません"
		return null
	var m := load_model(best)
	# 中身はもう読み終えたので、展開した写しは残さない (元の .zip は別に保存してある)
	_remove_dir(dest)
	return m


static func _remove_dir(p: String) -> void:
	var d := DirAccess.open(p)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		_remove_dir(p.path_join(sub))
	DirAccess.remove_absolute(p)


static func _gltf(doc: GLTFDocument, state: GLTFState, path: String, bytes: PackedByteArray, base_dir := "") -> Node3D:
	ModelImages.use()
	var err: Error
	if path != "":
		err = doc.append_from_file(path, state)
	else:
		err = doc.append_from_buffer(bytes, base_dir, state)
	if err != OK:
		last_error = "読み込み失敗 (%s)" % error_string(err)
		var ext_req := _gltf_required_extensions(bytes if path == "" else FileAccess.get_file_as_bytes(path))
		for e in ["KHR_draco_mesh_compression", "EXT_meshopt_compression", "KHR_mesh_quantization"]:
			if e in ext_req:
				last_error = "このファイルは圧縮 (%s) されていて読めません。Blender で開いて、圧縮なしの .glb で書き出し直してください" % e
		return null
	for m: GLTFMesh in state.meshes:
		_join_surfaces(m.mesh)
		_light_unlit(m.mesh)
	var scene := doc.generate_scene(state) as Node3D
	if scene:
		scene.set_meta("source_format", "gltf")
		_ensure_mipmaps(scene)
	return scene


## 「陰影なし」(KHR_materials_unlit) の材質も、光を受けるようにする。Blender で画像を材質の出力に直接つなぐと
## こう書き出され、日陰でも夜でもその面だけ明るく見えてしまう
static func _light_unlit(im: ImporterMesh) -> void:
	if im == null:
		return
	for s in im.get_surface_count():
		var m := im.get_surface_material(s) as BaseMaterial3D
		if m and m.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and im.get_surface_arrays(s)[Mesh.ARRAY_NORMAL] != null:
			m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			m.metallic = 0.0
			m.roughness = 0.9


## Godot のメッシュは 256 面 (サーフェス) までで、それより後ろは黙って捨てられる。細かく分かれたモデルでは
## 車輪や支柱が消えるので、超えるときは同じ材質の面どうしを 1 つにまとめる
static func _join_surfaces(im: ImporterMesh) -> void:
	if im == null or im.get_surface_count() <= RenderingServer.MAX_MESH_SURFACES or im.get_blend_shape_count() > 0:
		return
	var groups := {}   # [材質, 三角形か線か, 頂点の持ち物] → {arrays: [...], ...}
	for s in im.get_surface_count():
		var a := im.get_surface_arrays(s)
		var nv := (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		var prim := im.get_surface_primitive_type(s)
		if nv == 0:
			continue
		if a[Mesh.ARRAY_INDEX] == null and prim == Mesh.PRIMITIVE_TRIANGLES:
			a[Mesh.ARRAY_INDEX] = PackedInt32Array(range(nv))
		var key := [im.get_surface_material(s), prim, im.get_surface_format(s)]
		for i in Mesh.ARRAY_MAX:
			key.append(-1 if a[i] == null else (0 if i == Mesh.ARRAY_INDEX else a[i].size() / nv))
		if not prim in [Mesh.PRIMITIVE_TRIANGLES, Mesh.PRIMITIVE_LINES, Mesh.PRIMITIVE_POINTS]:
			key.append(s)   # 帯のようにつながった面は、つなげると形が変わる
		if not groups.has(key):
			groups[key] = {"mat": key[0], "prim": prim, "flags": key[2], "name": im.get_surface_name(s), "list": []}
		groups[key].list.append(a)
	im.clear()
	for g: Dictionary in groups.values():
		var out: Array = g.list[0]
		var base: int = (out[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		for k in range(1, g.list.size()):
			var a: Array = g.list[k]
			for i in Mesh.ARRAY_MAX:
				if a[i] == null:
					continue
				if i == Mesh.ARRAY_INDEX:
					var idx: PackedInt32Array = a[i]
					for q in idx.size():
						idx[q] += base
					out[i].append_array(idx)
				else:
					out[i].append_array(a[i])
			base += (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		im.add_surface(g.prim, out, [], {}, g.mat, g.name, g.flags)


## 実行中に読んだ glb の画像には縮小版 (ミップマップ) が無く、遠くの甲板の板目などがザラザラにちらつく。
## 縮小版を作って、なめらかに縮む読み方にする
static func _ensure_mipmaps(scene: Node) -> void:
	var done := {}
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.get_surface_override_material(s)
			if m == null:
				m = mi.mesh.surface_get_material(s)
			if not m is BaseMaterial3D or done.has(m):
				continue
			done[m] = true
			var bm := m as BaseMaterial3D
			var any := false
			for slot in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_NORMAL, BaseMaterial3D.TEXTURE_ORM,
					BaseMaterial3D.TEXTURE_ROUGHNESS, BaseMaterial3D.TEXTURE_METALLIC, BaseMaterial3D.TEXTURE_EMISSION]:
				var t := bm.get_texture(slot)
				if t is ImageTexture and not done.has(t):
					done[t] = true
					var img := (t as ImageTexture).get_image()
					if img and not img.is_compressed() and (ModelImages.fit(img) or not img.has_mipmaps()):
						img.generate_mipmaps()
						(t as ImageTexture).set_image(img)
				if t:
					any = true
			if any:
				bm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC


## .glb / .gltf の extensionsRequired (読むのに必須の拡張) を返す
static func _gltf_required_extensions(bytes: PackedByteArray) -> PackedStringArray:
	var text := ""
	if bytes.size() >= 20 and bytes.slice(0, 4).get_string_from_ascii() == "glTF":
		var n := bytes.decode_u32(12)
		text = bytes.slice(20, 20 + n).get_string_from_utf8()
	else:
		text = bytes.get_string_from_utf8()
	var data = JSON.parse_string(text)
	var out := PackedStringArray()
	if data is Dictionary and data.has("extensionsRequired"):
		for e in data["extensionsRequired"]:
			out.append(str(e))
	return out


# ======================================================================
# Blender で変換 (PC のみ)
# ======================================================================

static func find_blender() -> String:
	var env := OS.get_environment("BLENDER")
	if env != "" and FileAccess.file_exists(env):
		return env
	var cands: PackedStringArray = []
	match OS.get_name():
		"Windows":
			for root in ["C:/Program Files/Blender Foundation", "C:/Program Files (x86)/Steam/steamapps/common"]:
				var d := DirAccess.open(root)
				if d == null:
					continue
				var names := d.get_directories()
				names.reverse()  # 新しい版を先に
				for n in names:
					if n.begins_with("Blender"):
						cands.append(root + "/" + n + "/blender.exe")
		"macOS":
			cands.append("/Applications/Blender.app/Contents/MacOS/Blender")
		"Linux", "FreeBSD":
			cands.append_array(["/usr/bin/blender", "/usr/local/bin/blender", "/snap/bin/blender",
				OS.get_environment("HOME") + "/blender/blender"])
	for c in cands:
		if FileAccess.file_exists(c):
			return c
	return ""


static func _via_blender(path: String) -> Node3D:
	if OS.has_feature("mobile") or OS.has_feature("web"):
		last_error = "この形式は PC の Blender で .glb に変換してから読み込んでください"
		return null
	var blender := find_blender()
	if blender == "":
		last_error = "Blender が見つかりません。Blender を入れるか、環境変数 BLENDER に blender の場所を入れてください"
		return null
	var script := ProjectSettings.globalize_path("res://tools/convert_with_blender.py")
	if not FileAccess.file_exists(script):
		# 書き出したアプリでは res:// の中身を一時ファイルへ書き出して使う
		script = ProjectSettings.globalize_path("user://convert_with_blender.py")
		var src := FileAccess.get_file_as_string("res://tools/convert_with_blender.py")
		if src == "":
			last_error = "変換スクリプトがありません"
			return null
		var f := FileAccess.open(script, FileAccess.WRITE)
		f.store_string(src)
		f.close()
	var out := ProjectSettings.globalize_path("user://converted_%d.glb" % (hash(path) & 0x7fffffff))
	var log: Array = []
	var code := OS.execute(blender, ["-b", "--factory-startup", "-P", script, "--", path, out], log, true)
	if code != 0 or not FileAccess.file_exists(out):
		last_error = "Blender での変換に失敗しました (終了コード %d)" % code
		if not log.is_empty():
			push_warning(str(log[0]).right(2000))
		return null
	return _gltf(GLTFDocument.new(), GLTFState.new(), out, PackedByteArray())


# ======================================================================
# 小さな読み込み器
# ======================================================================

## Wavefront OBJ。v と f (多角形は扇形に分割、負の番号も可)。mtl の Kd (色) だけ使う。
static func parse_obj(text: String, base_dir := "") -> ArrayMesh:
	var verts := PackedVector3Array()
	var colors := {}
	var groups := {}   # 材質名 -> PackedVector3Array
	var cur := ""
	groups[cur] = PackedVector3Array()
	for raw in text.split("\n", false):
		var line := raw.strip_edges()
		if line.begins_with("v "):
			var p := line.substr(2).split_floats(" ", false)
			if p.size() >= 3:
				verts.append(Vector3(p[0], p[1], p[2]))
		elif line.begins_with("f "):
			var idx := PackedInt32Array()
			for tok in line.substr(2).split(" ", false):
				var i := tok.get_slice("/", 0).to_int()
				idx.append(i - 1 if i > 0 else verts.size() + i)
			var arr: PackedVector3Array = groups[cur]
			for k in range(1, idx.size() - 1):
				var a := idx[0]
				var b := idx[k]
				var c := idx[k + 1]
				if a < 0 or b < 0 or c < 0 or a >= verts.size() or b >= verts.size() or c >= verts.size():
					continue
				arr.append(verts[a]); arr.append(verts[b]); arr.append(verts[c])
			groups[cur] = arr
		elif line.begins_with("usemtl "):
			cur = line.substr(7).strip_edges()
			if not groups.has(cur):
				groups[cur] = PackedVector3Array()
		elif line.begins_with("mtllib ") and base_dir != "":
			_read_mtl(base_dir.path_join(line.substr(7).strip_edges()), colors)
	var mesh := ArrayMesh.new()
	for name in groups:
		var col: Color = colors.get(name, Color(0.8, 0.8, 0.8))
		_add_surface(mesh, groups[name], col, name)
	return mesh


static func _read_mtl(path: String, colors: Dictionary) -> void:
	var text := FileAccess.get_file_as_string(path)
	var cur := ""
	for raw in text.split("\n", false):
		var line := raw.strip_edges()
		if line.begins_with("newmtl "):
			cur = line.substr(7).strip_edges()
		elif line.begins_with("Kd ") and cur != "":
			var c := line.substr(3).split_floats(" ", false)
			if c.size() >= 3:
				colors[cur] = Color(c[0], c[1], c[2])


## STL (バイナリと文字の両方)
static func parse_stl(bytes: PackedByteArray) -> ArrayMesh:
	var tris := PackedVector3Array()
	var binary := bytes.size() >= 84
	if binary:
		var n := bytes.decode_u32(80)
		binary = 84 + n * 50 == bytes.size()
	if binary:
		var n := bytes.decode_u32(80)
		tris.resize(n * 3)
		for i in n:
			var o := 84 + i * 50 + 12
			for k in 3:
				var q := o + k * 12
				tris[i * 3 + k] = Vector3(bytes.decode_float(q), bytes.decode_float(q + 4), bytes.decode_float(q + 8))
	else:
		for raw in bytes.get_string_from_utf8().split("\n", false):
			var line := raw.strip_edges()
			if line.begins_with("vertex"):
				var p := line.substr(6).split_floats(" ", false)
				if p.size() >= 3:
					tris.append(Vector3(p[0], p[1], p[2]))
		tris.resize(tris.size() / 3 * 3)
	var mesh := ArrayMesh.new()
	_add_surface(mesh, tris, Color(0.8, 0.8, 0.82))
	return mesh


## PLY (ascii / binary_little_endian)。頂点の x y z と面の頂点番号の並びだけ読む。
static func parse_ply(bytes: PackedByteArray) -> ArrayMesh:
	var head_end := -1
	for i in mini(bytes.size() - 10, 65536):
		if bytes[i] == 0x65 and bytes.slice(i, i + 10).get_string_from_ascii() == "end_header":
			head_end = i
			break
	if head_end < 0:
		last_error = "PLY のヘッダーが読めません"
		return null
	var body := head_end + 10
	while body < bytes.size() and bytes[body] != 0x0a:
		body += 1
	body += 1
	var header := bytes.slice(0, head_end).get_string_from_ascii().split("\n", false)
	var fmt := "ascii"
	var elements: Array = []   # [名前, 数, [[型, 名前, list の数の型]...]]
	for raw in header:
		var t := raw.strip_edges().split(" ", false)
		if t.size() == 0:
			continue
		if t[0] == "format":
			fmt = t[1]
		elif t[0] == "element":
			elements.append([t[1], t[2].to_int(), []])
		elif t[0] == "property" and not elements.is_empty():
			if t[1] == "list":
				elements[-1][2].append([t[3], t[4], t[2]])
			else:
				elements[-1][2].append([t[1], t[2], ""])
	if fmt != "ascii" and fmt != "binary_little_endian":
		last_error = "PLY の %s 形式には未対応です" % fmt
		return null
	var verts := PackedVector3Array()
	var tris := PackedVector3Array()
	var tokens := PackedStringArray()
	var ti := 0
	if fmt == "ascii":
		tokens = bytes.slice(body).get_string_from_ascii().replace("\n", " ").replace("\r", " ").split(" ", false)
	var pos := body
	for el in elements:
		for i in el[1]:
			var xyz := Vector3.ZERO
			var face := PackedInt32Array()
			for prop in el[2]:
				if prop[2] != "":
					var cnt: int
					if fmt == "ascii":
						cnt = tokens[ti].to_int(); ti += 1
					else:
						var r := _ply_read(bytes, pos, prop[2]); cnt = int(r[0]); pos = r[1]
					for k in cnt:
						var v: float
						if fmt == "ascii":
							v = tokens[ti].to_float(); ti += 1
						else:
							var r2 := _ply_read(bytes, pos, prop[0]); v = r2[0]; pos = r2[1]
						face.append(int(v))
				else:
					var v: float
					if fmt == "ascii":
						v = tokens[ti].to_float(); ti += 1
					else:
						var r := _ply_read(bytes, pos, prop[0]); v = r[0]; pos = r[1]
					match prop[1]:
						"x": xyz.x = v
						"y": xyz.y = v
						"z": xyz.z = v
			if el[0] == "vertex":
				verts.append(xyz)
			elif el[0] == "face":
				for k in range(1, face.size() - 1):
					if face[0] < verts.size() and face[k] < verts.size() and face[k + 1] < verts.size():
						tris.append(verts[face[0]]); tris.append(verts[face[k]]); tris.append(verts[face[k + 1]])
	var mesh := ArrayMesh.new()
	_add_surface(mesh, tris, Color(0.8, 0.8, 0.82))
	return mesh


static func _ply_read(b: PackedByteArray, pos: int, type: String) -> Array:
	match type:
		"char", "int8": return [b.decode_s8(pos), pos + 1]
		"uchar", "uint8": return [b.decode_u8(pos), pos + 1]
		"short", "int16": return [b.decode_s16(pos), pos + 2]
		"ushort", "uint16": return [b.decode_u16(pos), pos + 2]
		"int", "int32": return [b.decode_s32(pos), pos + 4]
		"uint", "uint32": return [b.decode_u32(pos), pos + 4]
		"float", "float32": return [b.decode_float(pos), pos + 4]
		"double", "float64": return [b.decode_double(pos), pos + 8]
	return [0.0, pos]


## 反時計回り (OBJ/STL/PLY の表) の三角形を Godot の表 (時計回り) にして面を足す
static func _add_surface(mesh: ArrayMesh, tris: PackedVector3Array, col: Color, mat_name := "") -> void:
	if tris.size() < 3:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, tris.size() - 2, 3):
		st.add_vertex(tris[i])
		st.add_vertex(tris[i + 2])
		st.add_vertex(tris[i + 1])
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.resource_name = mat_name
	mat.albedo_color = col
	mat.roughness = 0.6
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED  # 片面だけのモデルも見えるように
	st.set_material(mat)
	st.commit(mesh)


## モデルの中の三角形を全部、モデルの根の座標で集める (物理の形を作るため)。
## part_starts を渡すと、部品 (メッシュの面のまとまり) ごとの最初の頂点の番号を足していく
## part_names には、部品ごとに節の名前を足す
static func collect_triangles(model: Node, part_starts: Array = [], part_names: Array = []) -> PackedVector3Array:
	var out := PackedVector3Array()
	_collect(model, Transform3D.IDENTITY, out, true, part_starts, part_names)
	return out


static func _collect(node: Node, xf: Transform3D, out: PackedVector3Array, is_root: bool, part_starts: Array, part_names: Array) -> void:
	var t := xf
	if node is Node3D and not is_root:
		t = xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh and (node as MeshInstance3D).mesh.has_meta("part_ranges"):
		# .dae から作った面: 材質ごとの面の中に部品が並んでいるので、部品ごとに集め直す
		var mesh := (node as MeshInstance3D).mesh
		var pr: PackedInt32Array = mesh.get_meta("part_ranges")
		var verts: Array = []
		for s in mesh.get_surface_count():
			verts.append(t * (mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array))
		var order := range(pr.size() / 4)
		order.sort_custom(func(a, b): return pr[a * 4] < pr[b * 4])
		var last := -1
		for k: int in order:
			if pr[k * 4] != last:
				last = pr[k * 4]
				part_starts.append(out.size())
			var v: PackedVector3Array = verts[pr[k * 4 + 1]]
			out.append_array(v.slice(pr[k * 4 + 2], pr[k * 4 + 2] + pr[k * 4 + 3]))
	elif node is MeshInstance3D and (node as MeshInstance3D).mesh:
		var mesh := (node as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			part_starts.append(out.size())
			var arr := mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			if idx.is_empty():
				for i in range(0, v.size() - 2, 3):
					out.append(t * v[i]); out.append(t * v[i + 1]); out.append(t * v[i + 2])
			else:
				for i in range(0, idx.size() - 2, 3):
					out.append(t * v[idx[i]]); out.append(t * v[idx[i + 1]]); out.append(t * v[idx[i + 2]])
	while part_names.size() < part_starts.size():
		part_names.append(String(node.name))
	for c in node.get_children():
		_collect(c, t, out, false, part_starts, part_names)


# ======================================================================
# 色の画像から法線マップを自動で作る
# ======================================================================

## 法線マップの無い材質に、色の画像 (アルベド) の明るさを高さとみなした法線マップを作って付ける。
## 板目・リベット・窓枠などが光の向きで浮き出て見える。
## 重くしないため画像は max_size 以下に縮め、同じ画像・同じ材質は一度だけ作る。
## 法線マップには接線 (tangent) が要るので、無いメッシュは作り足す。付けた材質の数を返す
static func add_auto_normal_maps(scene: Node, max_size := 1024, strength := 24.0) -> int:
	var cache := {}  # アルベド画像 -> 法線マップ
	var mats := {}  # 付けた材質
	var meshes := {}  # 作り直したメッシュ (共有メッシュは一度だけ)
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		var mesh := mi.mesh as ArrayMesh
		if mesh == null:
			continue
		var need := false
		for s in mesh.get_surface_count():
			var m := mi.get_surface_override_material(s)
			if m == null:
				m = mesh.surface_get_material(s)
			if not m is BaseMaterial3D:
				continue
			var bm := m as BaseMaterial3D
			if not mats.has(bm):
				if bm.normal_enabled or bm.get_texture(BaseMaterial3D.TEXTURE_NORMAL) != null:
					continue
				var alb := bm.get_texture(BaseMaterial3D.TEXTURE_ALBEDO)
				if alb == null:
					continue
				if not cache.has(alb):
					cache[alb] = _normal_from_albedo(alb, max_size, strength)
				if cache[alb] == null:
					continue
				bm.normal_enabled = true
				bm.normal_texture = cache[alb]
				mats[bm] = true
			if mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_TANGENT == 0:
				need = true
		if need:
			if not meshes.has(mesh):
				meshes[mesh] = _with_tangents(mesh)
			mi.mesh = meshes[mesh]
	return mats.size()


static func _normal_from_albedo(tex: Texture2D, max_size: int, strength: float) -> ImageTexture:
	var src := tex.get_image()
	if src == null or src.is_empty():
		return null
	var img := src.duplicate() as Image
	if img.is_compressed() and img.decompress() != OK:
		return null
	img.clear_mipmaps()
	var w := img.get_width()
	var h := img.get_height()
	if w < 8 or h < 8:
		return null  # 1 色だけの小さな画像は模様が無い
	var k := minf(1.0, float(max_size) / maxi(w, h))
	if k < 1.0:
		img.resize(maxi(8, int(w * k)), maxi(8, int(h * k)), Image.INTERPOLATE_BILINEAR)
	img.convert(Image.FORMAT_L8)  # 明るさ = 高さ
	img.bump_map_to_normal_map(strength)
	img.generate_mipmaps(true)
	return ImageTexture.create_from_image(img)


## 接線の無い面に接線を作り足したメッシュを返す (UV と法線のある三角形の面だけ)
static func _with_tangents(mesh: ArrayMesh) -> ArrayMesh:
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var fmt := mesh.surface_get_format(s)
		if fmt & Mesh.ARRAY_FORMAT_TANGENT == 0 and fmt & Mesh.ARRAY_FORMAT_TEX_UV and fmt & Mesh.ARRAY_FORMAT_NORMAL \
				and mesh.surface_get_primitive_type(s) == Mesh.PRIMITIVE_TRIANGLES:
			var st := SurfaceTool.new()
			st.create_from_arrays(arrays)
			st.generate_tangents()
			arrays = st.commit_to_arrays()
		out.add_surface_from_arrays(mesh.surface_get_primitive_type(s), arrays)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
		out.surface_set_name(out.get_surface_count() - 1, mesh.surface_get_name(s))
	return out
