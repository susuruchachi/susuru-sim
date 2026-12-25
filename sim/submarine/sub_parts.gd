class_name SubParts
extends RefCounted
## 潜水艦の部品を、モデルの中の名前で見つけて動かす: 魚雷発射管・潜望鏡・潜舵・横舵。
## 名前の決まりは宇宙船シミュレーターの砲 (WeaponRig) と同じ:
## - 「1番魚雷発射管.001」「…_1」のような後ろの番号は落として見る。先頭の数字が何番かになる
## - ボーンと Empty は、ボーンの向き (Blender の +Y) が発射の向き。位置が管の口
## - メッシュだけの部品は、細長い向きのうち船体の外へ向く方を発射の向き、その端を管の口とする

const _TUBE := ["魚雷発射管", "発射管", "torpedo tube", "torpedo_tube", "torpedotube", "torpedo-tube", "torpedorohr"]
const _SCOPE := ["潜望鏡", "periscope", "periskop"]
const _PLANE := ["潜舵", "横舵", "diveplane", "dive plane", "dive_plane", "bowplane", "bow plane", "bow_plane",
	"sternplane", "stern plane", "stern_plane", "hydroplane", "tiefenruder"]
const _NOT := ["発射管室", "発射管扉", "発射管蓋", "tube door", "tube_door", "room", "guard", "ガード"]
const _SUB := ["潜水艦", "submarine", "u-boat", "uboat", "u-boot"]

## {label, num, pos, dir} (船の座標)
var tubes: Array[Dictionary] = []
## 潜望鏡: 動かす部品 (無ければ空) と、頭の位置 (下げているとき。船の座標)
var scopes: Array[Dictionary] = []
var planes: Array[Dictionary] = []
var _sub_name := false


## 後ろの番号 (「_1」「.001」「001」) を落とした名前
static func label(n: String) -> String:
	var s := RegEx.create_from_string("(_\\d+)+$").sub(n, "")
	s = RegEx.create_from_string("[._ ]\\d+$").sub(s, "")
	return RegEx.create_from_string("(\\D)\\d{3}$").sub(s, "$1")


static func kind_of(n: String) -> String:
	var s := label(n).to_lower()
	for w: String in _NOT:
		if s.contains(w):
			return ""
	for w: String in _TUBE:
		if s.contains(w):
			return "tube"
	for w: String in _SCOPE:
		if s.contains(w):
			return "scope"
	for w: String in _PLANE:
		if s.contains(w):
			return "plane"
	return ""


## 先頭の「1番」などの番号。後ろの「…1」も見る。無ければ 0
static func number_of(n: String) -> int:
	var m := RegEx.create_from_string("^\\D{0,2}(\\d+)").search(n)
	if m == null:
		m = RegEx.create_from_string("(\\d+)$").search(n)
	return int(m.get_string(1)) if m else 0


func is_submarine() -> bool:
	return _sub_name or not scopes.is_empty() or not planes.is_empty()


static func model_is_submarine(model: Node3D) -> bool:
	if model == null:
		return false
	var p := SubParts.new()
	p.detect(model, model)
	return p.is_submarine()


## visual: 船の見た目 (ship の子)
func detect(ship: Node3D, visual: Node3D) -> void:
	tubes.clear()
	scopes.clear()
	planes.clear()
	_sub_name = false
	if visual == null:
		return
	var found: Array[Dictionary] = []
	_scan(visual, ship, "", found)
	for e in found:
		var bb: AABB = e.aabb
		match e.kind:
			"tube":
				tubes.append(_tube(e, bb))
			"scope":
				var top: Vector3 = e.xf.origin
				if e.has_mesh:
					top = Vector3(bb.get_center().x, bb.end.y, bb.get_center().z)
				e["head"] = top
				scopes.append(e)
			"plane":
				e["pivot"] = bb.get_center() if e.has_mesh else (e.xf as Transform3D).origin
				e["bow"] = (e.pivot as Vector3).z < 0.0
				planes.append(e)
	tubes.sort_custom(func(a, b): return a.num < b.num if a.num != b.num else a.pos.z < b.pos.z)
	for i in tubes.size():
		if tubes[i].num == 0:
			tubes[i].num = i + 1


func _tube(e: Dictionary, bb: AABB) -> Dictionary:
	var xf: Transform3D = e.xf
	var pos := xf.origin
	var dir := xf.basis.y.normalized()
	if e.is_mesh:
		var ax := bb.size.max_axis_index()
		if ax == 1:
			ax = 2
		dir = Vector3.ZERO
		var c := bb.get_center()
		dir[ax] = -1.0 if c[ax] < 0.0 else 1.0
		pos = c + dir * 0.5 * bb.size[ax]
	return {"label": label(e.name), "num": number_of(e.name), "pos": pos, "dir": dir}


func _scan(n: Node, ship: Node3D, parent_label: String, out: Array[Dictionary]) -> void:
	for c in n.get_children():
		var nm := String(c.name)
		for w: String in _SUB:
			if nm.to_lower().contains(w):
				_sub_name = true
		var k := kind_of(nm) if c is Node3D else ""
		var here := parent_label
		if k != "" and label(nm) != parent_label:
			here = label(nm)
			# 「魚雷発射管」という入れ物の中に「1番…」「2番…」が入っているときは中のものを使う
			var inner: Array[Dictionary] = []
			_scan(c, ship, here, inner)
			if inner.is_empty():
				out.append(_entry(c, k, ship))
			else:
				out.append_array(inner)
			continue
		if c is Skeleton3D:
			_bones(c, ship, out)
		_scan(c, ship, here, out)


func _entry(c: Node3D, k: String, ship: Node3D) -> Dictionary:
	var xf := ShipAppendages.rel_xf(c, ship)
	var tris := xf * ModelLoader.collect_triangles(c)
	var bb := AABB(xf.origin, Vector3.ZERO)
	if not tris.is_empty():
		bb = AABB(tris[0], Vector3.ZERO)
		for p in tris:
			bb = bb.expand(p)
	return {"name": String(c.name), "kind": k, "xf": xf, "aabb": bb, "has_mesh": not tris.is_empty(),
		"is_mesh": c is MeshInstance3D, "node": c, "base": c.transform, "m": ShipAppendages.rel_xf(c.get_parent(), ship)}


func _bones(sk: Skeleton3D, ship: Node3D, out: Array[Dictionary]) -> void:
	var m := ShipAppendages.rel_xf(sk, ship)
	for i in sk.get_bone_count():
		var k := kind_of(sk.get_bone_name(i))
		if k == "":
			continue
		var p := sk.get_bone_parent(i)
		if p >= 0 and kind_of(sk.get_bone_name(p)) == k:
			continue
		var g := sk.get_bone_global_rest(i)
		out.append({"name": sk.get_bone_name(i), "kind": k, "xf": m * g, "aabb": AABB((m * g).origin, Vector3.ZERO),
			"has_mesh": false, "is_mesh": false, "node": sk, "bone": i, "base": g, "m": m,
			"parent": sk.get_bone_global_rest(p) if p >= 0 else Transform3D.IDENTITY})


## 部品を、船の座標で d だけ動かす (元の位置から)
static func move(e: Dictionary, d: Transform3D) -> void:
	var m: Transform3D = e.m
	var local := m.affine_inverse() * d * m * (e.base as Transform3D)
	if not is_instance_valid(e.node):
		return
	if e.has("bone"):
		(e.node as Skeleton3D).set_bone_pose(e.bone, (e.parent as Transform3D).affine_inverse() * local)
	else:
		(e.node as Node3D).transform = local


## 潜舵・横舵を角度に合わせて回す [rad] (正 = 浮き上がる向き)
func move_planes(bow: float, stern: float) -> void:
	for e in planes:
		# 潜舵は前縁を上げると上へ、艦尾の舵は前縁を下げる (後ろを上げる) と艦尾が下がって艦首が上がる
		var a := bow if e.bow else -stern
		var pv: Vector3 = e.pivot
		move(e, Transform3D(Basis.IDENTITY, pv) * Transform3D(Basis(Vector3.RIGHT, a), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -pv))


func raise_scopes(h: float) -> void:
	for e in scopes:
		move(e, Transform3D(Basis.IDENTITY, Vector3(0, h, 0)))
