class_name WeaponRig
extends RefCounted
## 読み込んだモデルの中から、名前で砲塔・砲身・射撃指揮装置を見つけて動かす。
## 見つけ方は宇宙船シミュレーター (29-weapons.js の WeaponRig) と同じ:
## - 「砲塔」を名前に含む部品 = 旋回する砲塔 (その部品の Y 軸まわり)
## - 砲塔の中 (無ければ砲塔の兄弟) の「〜砲」で終わる部品 = 仰角を変える砲身 (部品の Y 軸が砲身の向き)
## - 「射撃レーダー」「測距儀」「方位盤」「射撃指揮」= 照準の方向へ回る部品 (照準の視点の位置にもなる)
## - 砲塔の名前は親の名前 (「1番主砲」など)。名前に口径 (「14cm」「127mm」) があればそれを使う
## Blender のボーン (スキン) でも、ふつうの部品でもよい。
## 足したもの: 英語の名前 (turret、World of Warships 形式の「JGM049_356mm45_Type41」など)。砲身の部品が
## 分かれていないモデルでは、砲塔のメッシュのつながりを調べて、細長い所を砲身として切り離す。
## 「魚雷」「発射管」は砲ではない (潜水艦の SubParts が扱う)。

const REST_META := "weapon_rest"
const SPLIT_META := "weapon_barrel"

## 砲塔: {key, label, group, joint, m, minv, base, pivot, axis, fwd, barrels, muzzles, len, radius, cal, yaw, elev}
##  位置・向きは全部、船の座標 (船首 = -Z) で動かす前のもの
var mounts: Array[Dictionary] = []
## 射撃指揮装置: {label, joint, m, minv, base, pivot, yaw}
var directors: Array[Dictionary] = []

static var _re := {}


static func _rx(p: String) -> RegEx:
	if not _re.has(p):
		_re[p] = RegEx.create_from_string(p)
	return _re[p]


## 読み込みで付いた番号 (「_1」「.001」「2」) を落とした名前
static func label_of(n: String) -> String:
	return _rx("([_.# ]*\\d+)+$").sub(n, "").strip_edges()


static func is_other_weapon(n: String) -> bool:
	return _rx("(?i)魚雷|発射管|torpedo|[A-Z]GT\\d{3}").search(n) != null


static func is_turret_name(n: String) -> bool:
	if is_other_weapon(n):
		return false
	return n.contains("砲塔") or _rx("(?i)turret").search(n) != null or _rx("^[A-Z]G[MSA]\\d{3}_").search(n) != null


static func is_barrel_name(n: String) -> bool:
	if is_other_weapon(n):
		return false
	if n.contains("砲塔"):
		return _rx("砲塔.*[_ .・][^_ .・]*(砲|砲身)$").search(label_of(n)) != null   # 「砲塔1_406mm_砲1」= 砲塔1 の 1 番の砲身
	return label_of(n).ends_with("砲") or _rx("(?i)barrel|砲身").search(n) != null


## 砲口の目印 (「〜_砲口」): 砲身の先に置いた、形の無い部品やボーン
static func is_muzzle_name(n: String) -> bool:
	return label_of(n).ends_with("砲口") or _rx("(?i)muzzle").search(n) != null


static func is_director_name(n: String) -> bool:
	return _rx("(?i)射撃レーダー|測距儀|方位盤|射撃指揮|gun_?director|^[A-Z]D\\d{3}_").search(n) != null


## 名前に書いてある口径 [mm]。無ければ 0
static func caliber_from_name(n: String) -> float:
	# Godot は部品の名前の「.」を「_」に替える: 「10_2cm」は 10.2 cm
	n = _rx("(?i)(?<!\\d)(\\d{1,2})_(\\d)(?=\\s*(cm|センチ))").sub(n, "$1.$2")
	var m := _rx("(?i)(\\d+(?:\\.\\d+)?)\\s*(cm|mm|センチ|ミリ)").search(n)
	if m == null:
		return 0.0
	return m.get_string(1).to_float() * (10.0 if m.get_string(2).to_lower() in ["cm", "センチ"] else 1.0)


static func group_name(label: String, cal: float) -> String:
	var m := _rx("主砲|副砲|高角砲|両用砲|機銃|機関砲").search(label)
	if m:
		return m.get_string()
	if _rx("[A-Z]GM\\d{3}").search(label) or cal >= 180.0:
		return "主砲"
	return "機銃" if cal > 0.0 and cal < 57.0 else "副砲"


# ----------------------------------------------------------------------
# 部品の木 (ふつうのノードとボーンを同じに扱う)
# ----------------------------------------------------------------------

## {name, node, bone (-1 = ノード), up (親の番号), mesh, rel (船の座標への変換)}
static func _tree(root: Node3D, xf: Transform3D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_walk(root, xf, -1, out)
	return out


static func _walk(n: Node, xf: Transform3D, up: int, out: Array[Dictionary]) -> void:
	for c in n.get_children():
		if not c is Node3D:
			continue
		_reset(c)
		var nd := c as Node3D
		var t := xf * nd.transform
		out.append({"name": String(c.name), "node": nd, "bone": -1, "up": up, "mesh": c is MeshInstance3D, "rel": t,
			"split": c.has_meta(SPLIT_META)})
		var me := out.size() - 1
		if c is Skeleton3D:
			var sk := c as Skeleton3D
			var first := out.size()
			for b in sk.get_bone_count():
				var pb := sk.get_bone_parent(b)
				out.append({"name": sk.get_bone_name(b), "node": sk, "bone": b, "up": me if pb < 0 else first + pb, "mesh": false,
					"rel": t * sk.get_bone_global_pose(b), "split": false})
			for a in c.get_children():
				if a is BoneAttachment3D and (a as BoneAttachment3D).bone_idx >= 0:
					var bi: int = (a as BoneAttachment3D).bone_idx
					_walk(a, t * sk.get_bone_global_pose(bi), first + bi, out)
			_walk_plain(c, t, me, out)
		else:
			_walk(c, t, me, out)


static func _walk_plain(sk: Node, t: Transform3D, me: int, out: Array[Dictionary]) -> void:
	for a in sk.get_children():
		if a is Node3D and not a is BoneAttachment3D:
			_reset(a)
			var x := t * (a as Node3D).transform
			out.append({"name": String(a.name), "node": a, "bone": -1, "up": me, "mesh": a is MeshInstance3D, "rel": x, "split": false})
			_walk(a, x, out.size() - 1, out)


## 前に動かしていたら元の向きに戻す (同じモデルを別の船で使い直すとき)
static func _reset(n: Node) -> void:
	if n.has_meta(REST_META):
		var r = n.get_meta(REST_META)
		if r is Transform3D:
			(n as Node3D).transform = r
		elif n is Skeleton3D:
			for b in r:
				(n as Skeleton3D).set_bone_pose(b, r[b])


## モデルに書いてある砲塔の目安 (glTF の extras。Blender の「カスタムプロパティ」): {left, right, emin, elev [度], cal [mm]}。
## 「旋回の目安_度」 [右 (マイナス), 左]、「仰角の目安_度」 [下, 上]、「砲径mm」
static func guide_of(it: Dictionary) -> Dictionary:
	var ex: Variant = null
	if it.bone >= 0:
		var sk := it.node as Skeleton3D
		if sk.has_bone_meta(it.bone, "extras"):
			ex = sk.get_bone_meta(it.bone, "extras")
	elif (it.node as Node).has_meta("extras"):
		ex = (it.node as Node).get_meta("extras")
	var out := {}
	if not ex is Dictionary:
		return out
	var yaw := _pair(ex.get("旋回の目安_度"))
	if yaw != Vector2.INF and yaw.x <= 0.0 and yaw.y >= 0.0:
		out["right"] = -yaw.x
		out["left"] = yaw.y
	var el := _pair(ex.get("仰角の目安_度"))
	if el != Vector2.INF and el.y > 0.0:
		out["emin"] = clampf(el.x, -20.0, 0.0)
		out["elev"] = el.y
	var cal: Variant = ex.get("砲径mm")
	if (cal is float or cal is int) and cal > 0:
		out["cal"] = float(cal)
	return out


static func _pair(v: Variant) -> Vector2:
	if (v is Array or v is PackedFloat32Array or v is PackedFloat64Array) and v.size() == 2 and (v[0] is float or v[0] is int) and (v[1] is float or v[1] is int):
		return Vector2(minf(v[0], v[1]), maxf(v[0], v[1]))
	return Vector2.INF


static func _under(t: Array[Dictionary], i: int, anc: int) -> bool:
	var p: int = t[i].up
	while p >= 0:
		if p == anc:
			return true
		p = t[p].up
	return false


## 動かす部品 (親の座標 → 船の座標 m と、元の姿勢 base) を用意する
static func _joint(t: Array[Dictionary], i: int) -> Dictionary:
	var it := t[i]
	var nd: Node3D = it.node
	var base: Transform3D
	if it.bone >= 0:
		var sk := nd as Skeleton3D
		base = sk.get_bone_pose(it.bone)
		var r: Dictionary = sk.get_meta(REST_META) if sk.has_meta(REST_META) else {}
		r[it.bone] = base
		sk.set_meta(REST_META, r)
	else:
		base = nd.transform
		nd.set_meta(REST_META, base)
	var m: Transform3D = (it.rel as Transform3D) * base.affine_inverse()
	return {"node": nd, "bone": it.bone, "base": base, "m": m, "minv": m.affine_inverse()}


static func _put(j: Dictionary, moved: Transform3D) -> void:
	var nd = j.node
	if not is_instance_valid(nd):
		return
	var x: Transform3D = (j.minv as Transform3D) * moved * (j.m as Transform3D) * (j.base as Transform3D)
	if j.bone >= 0:
		(nd as Skeleton3D).set_bone_pose(j.bone, x)
	else:
		(nd as Node3D).transform = x


# ----------------------------------------------------------------------
# 見つける
# ----------------------------------------------------------------------

func setup(ship: Node3D, visual: Node3D) -> void:
	mounts.clear()
	directors.clear()
	if visual == null:
		return
	var t := _tree(visual, ShipAppendages.rel_xf(visual, ship))
	var turrets: Array[int] = []
	for i in t.size():
		if is_turret_name(t[i].name) and not turrets.any(func(a): return _under(t, i, a)):
			turrets.append(i)
	if turrets.is_empty() and not t.any(func(it): return is_director_name(it.name)):
		return
	# 木は親が先に並ぶとは限らない (ボーン) ので、入れ子の砲塔をもう一度除く
	turrets = turrets.filter(func(i): return not turrets.any(func(a): return a != i and _under(t, i, a)))
	var skins := _skin_points(t)
	var used := {}
	for i in turrets:
		var m := _make_mount(t, i, turrets, skins)
		if m.is_empty():
			continue
		var label := _mount_label(t, i)
		if label == "":
			label = "砲塔%d" % (mounts.size() + 1)
		used[label] = int(used.get(label, 0)) + 1
		m["label"] = label
		m["key"] = label if used[label] == 1 else "%s#%d" % [label, used[label]]
		var cal := caliber_from_name(label)
		if cal <= 0.0:
			cal = caliber_from_name(t[i].name)
		m["guide"] = guide_of(t[i])
		if cal <= 0.0:
			cal = float(m.guide.get("cal", 0.0))
		# 名前に口径が無ければ砲身の長さから (見えている砲身は口径の 40 倍ほど)
		m["cal"] = cal if cal > 0.0 else Ballistics.nearest_caliber(1000.0 * float(m.len) / 40.0)
		m["group"] = group_name(label + " " + String(t[i].name), m.cal)
		mounts.append(m)
	mounts.sort_custom(func(a, b): return [_order(a.label), a.key] < [_order(b.label), b.key])
	for i in t.size():
		if is_director_name(t[i].name) and not turrets.any(func(a): return _under(t, i, a)) and not _dir_parent(t, i):
			_make_director(t, i)


static func _order(l: String) -> int:
	var m := _rx("^(\\d+)").search(l)
	return m.get_string().to_int() if m else 1000000


## 砲塔の見出し: 口径入りの名前ならそれ自身、でなければ砲塔でない親の名前
static func _mount_label(t: Array[Dictionary], i: int) -> String:
	var own := String(t[i].name)
	var w := _rx("^[A-Z]G[MSA]\\d{3}_(.*)$").search(own)
	if w:
		return label_of(w.get_string(1)).replace("_", " ")
	var p: int = t[i].up
	while p >= 0:
		var n: String = t[p].name
		if not is_turret_name(n) and not n.begins_with("Skeleton3D") and not n.begins_with("@") and _rx("(?i)砲|gun|主|副").search(n):
			return label_of(n)
		p = t[p].up
	var l := label_of(own).replace("砲塔", "").strip_edges()
	return l if caliber_from_name(l) > 0.0 or l.contains("砲") else (own if own.contains("砲塔") else "")


static func _dir_parent(t: Array[Dictionary], i: int) -> bool:
	var p: int = t[i].up
	while p >= 0:
		if is_director_name(t[p].name):
			return true
		p = t[p].up
	return false


## 部品 i から下の全部のメッシュの点 (船の座標)。skip に入る枝は除く
static func _points(t: Array[Dictionary], i: int, skins: Dictionary, skip: Array = []) -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in t.size():
		if k != i and not _under(t, k, i):
			continue
		if skip.any(func(s): return k == s or _under(t, k, s)):
			continue
		if t[k].bone >= 0:
			var key := "%d:%d" % [(t[k].node as Node).get_instance_id(), t[k].bone]
			if skins.has(key):
				out.append_array(skins[key])
		elif t[k].mesh:
			var mi := t[k].node as MeshInstance3D
			if mi.mesh and mi.skin == null:
				out.append_array(_mesh_points(mi.mesh, t[k].rel))
	return out


## 使っている頂点だけ (切り離した砲身は頂点の並びを砲塔と共用しているので、番号の表から集める)
static func _mesh_points(mesh: Mesh, xf: Transform3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if arr[Mesh.ARRAY_INDEX] == null or (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
			out.append_array(xf * v)
			continue
		var seen := PackedByteArray()
		seen.resize(v.size())
		for q: int in arr[Mesh.ARRAY_INDEX]:
			if seen[q] == 0:
				seen[q] = 1
				out.append(xf * v[q])
	return out


## スキンのメッシュ: 一番重みの大きいボーンごとに頂点を分ける {"骨組みの id:ボーン": 点 (船の座標)}
static func _skin_points(t: Array[Dictionary]) -> Dictionary:
	var out := {}
	var skel_rel := {}
	for it in t:
		if it.node is Skeleton3D and it.bone < 0:
			skel_rel[it.node] = it.rel
	for it in t:
		var mi := it.node as MeshInstance3D
		if mi == null or mi.mesh == null or mi.skin == null:
			continue
		var sk := mi.get_node_or_null(mi.skeleton) as Skeleton3D
		if sk == null or not skel_rel.has(sk):
			continue
		var skin := mi.skin
		var xfs: Array[Transform3D] = []
		var keys: PackedStringArray = []
		for b in skin.get_bind_count():
			var bi := skin.get_bind_bone(b)
			if bi < 0:
				bi = sk.find_bone(skin.get_bind_name(b))
			xfs.append((skel_rel[sk] as Transform3D) * sk.get_bone_global_pose(maxi(bi, 0)) * skin.get_bind_pose(b))
			keys.append("%d:%d" % [sk.get_instance_id(), bi])
		var parts := {}
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if arr[Mesh.ARRAY_BONES] == null or v.is_empty():
				continue
			var bs: PackedInt32Array = arr[Mesh.ARRAY_BONES]
			var ws: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
			var per := bs.size() / v.size()
			for k in v.size():
				var o := k * per
				var best := o
				for j in range(o + 1, o + per):
					if ws[j] > ws[best]:
						best = j
				var b := bs[best]
				if b < 0 or b >= xfs.size():
					continue
				if not parts.has(b):
					parts[b] = PackedVector3Array()
				parts[b].append(xfs[b] * v[k])
		for b: int in parts:
			if not out.has(keys[b]):
				out[keys[b]] = PackedVector3Array()
			out[keys[b]].append_array(parts[b])
	return out


static func _flat(v: Vector3, up: Vector3) -> Vector3:
	return v - up * v.dot(up)


func _make_mount(t: Array[Dictionary], i: int, turrets: Array[int], skins: Dictionary) -> Dictionary:
	var rel: Transform3D = t[i].rel
	var up := rel.basis.y.normalized()
	var up_named := up.dot(Vector3.UP) > 0.7   # 部品の Y 軸が船の上を向いているか
	if not up_named:
		up = Vector3.UP
	var bi: Array[int] = []
	var plain: Array[int] = []
	for k in t.size():
		var in_t := _under(t, k, i)
		if t[k].split and in_t:
			bi.append(k)
		elif in_t and is_barrel_name(t[k].name):
			(plain if t[k].mesh else bi).append(k)
	if bi.is_empty():
		bi = plain
	if bi.is_empty():
		# 砲身が砲塔の子ではなく、同じ親の下 (兄弟) にあるモデルもある
		for k in t.size():
			if k != i and t[k].up == t[i].up and is_barrel_name(t[k].name) and not t[k].mesh and not turrets.has(k):
				bi.append(k)
	# 砲身の中の砲身 (「1番砲」の下のメッシュ「1番砲.001」など) は一番上だけ
	bi = bi.filter(func(k): return not bi.any(func(a): return a != k and _under(t, k, a)))
	# 舷側や艦底の砲塔: 「砲塔」の Y 軸が横や下を向き、砲身のボーンの向き (Y 軸) がそれと直角なら、その軸で回る (宇宙船シムと同じ決まり)。
	# 砲身と平行なら、向きの付け方が違うモデルなので真上のまま
	if not up_named and t[i].name.contains("砲塔") and not bi.is_empty() and bi.all(func(k):
			return not t[k].mesh and not t[k].split and absf((t[k].rel as Transform3D).basis.y.normalized().dot(rel.basis.y.normalized())) < 0.5):
		up = rel.basis.y.normalized()
	var pts := _points(t, i, skins)
	if pts.size() < 3:
		return {}
	var bb := AABB(pts[0], Vector3.ZERO)
	for p in pts:
		bb = bb.expand(p)
	var pivot := rel.origin
	var room := bb.grow(0.15 * bb.size.length())
	if not room.has_point(pivot):
		# 旋回の軸は上下どこにあっても同じ: 軸が喫水線の高さなどに置いてあれば、砲塔の高さまで軸に沿ってずらす
		var h0 := INF
		for p in pts:
			h0 = minf(h0, (p - pivot).dot(up))
		var on_axis := pivot + up * h0
		# 何基もの砲塔の原点が同じ所なら、それはモデル全体の原点で、軸ではない
		var shared := turrets.any(func(k): return k != i and (t[k].rel as Transform3D).origin.distance_to(rel.origin) < 0.01 * bb.size.length())
		pivot = on_axis if room.has_point(on_axis) and not shared else bb.get_center()   # 軸が分からなければ部品の真ん中で回す
	# 機銃は小さくて数が多いので切り離さない (砲塔ごと回るだけ)
	var small := caliber_from_name(String(t[i].name))
	if bi.is_empty() and (small <= 0.0 or small >= 57.0):
		bi = _split_barrels(t, i, pivot, up)
	var m := {"joint": _joint(t, i), "axis": up, "pivot": pivot, "yaw": 0.0, "elev": 0.0, "recoil": 0.0, "node_id": i}
	var barrels: Array[Dictionary] = []
	var fwd := Vector3.ZERO
	for k in bi:
		var brel: Transform3D = t[k].rel
		var bp := _points(t, k, skins)
		var d := brel.basis.y.normalized()
		if t[k].split:
			d = _far_dir(bp, pivot, up).normalized()   # 何本もの砲身が 1 つのメッシュになっている
		else:
			var mz := _muzzle_dir(t, k)
			if mz != Vector3.ZERO:
				d = mz      # 砲口の目印がある: ボーンの軸の決め方によらず、根もとから砲口へ
			elif t[k].mesh or absf(d.dot(up)) > 0.94:
				d = _long_dir(bp, brel.origin, d)
		var h := _flat(d, up)
		if h.length() < 0.05:
			continue
		h = h.normalized()
		var root := brel.origin
		if t[k].split or not bb.grow(0.2 * bb.size.length()).has_point(root):
			root = _back_end(bp, d)
		var info := _measure_barrel(bp, root, d)
		var ax := h.cross(up).normalized()   # 正で砲口が上がる
		var j := _joint(t, k)
		barrels.append({"joint": j, "root": root, "dir": info.dir, "axis": ax, "elev0": asin(clampf(info.dir.dot(up), -1.0, 1.0)),
			"len": info.len, "tips": info.tips, "rad": _barrel_radius(bp, info), "sibling": not _under(t, k, i)})
		fwd += h
	var ln := 0.0
	var tips := PackedVector3Array()
	for b in barrels:
		ln = maxf(ln, b.len)
		tips.append_array(b.tips)
	if barrels.is_empty():
		# 砲身が分かれていない: 砲塔の軸から一番遠い所が砲口
		var ff := _far_dir(pts, pivot, up)
		var far := ff.length()
		if far <= 0.0:
			return {}
		fwd = ff / far
		var info := _measure_barrel(pts, pivot, fwd)
		tips = info.tips
		ln = 0.65 * far
	m["fwd"] = _flat(fwd, up).normalized()
	m["barrels"] = barrels
	m["muzzles"] = tips
	m["len"] = ln
	var rad := 0.0
	for p in tips:
		rad = maxf(rad, _flat(p - pivot, up).length())
	m["radius"] = rad
	m["body"] = _body(_points(t, i, skins, bi), pivot, up, m.fwd, barrels.is_empty())
	return m


## 砲身の根もとから砲口の目印への向き。目印が無ければ ZERO
static func _muzzle_dir(t: Array[Dictionary], k: int) -> Vector3:
	var from := (t[k].rel as Transform3D).origin
	var sum := Vector3.ZERO
	for q in t.size():
		if is_muzzle_name(t[q].name) and _under(t, q, k):
			sum += (t[q].rel as Transform3D).origin - from
	return sum.normalized() if sum.length() > 1.0e-4 else Vector3.ZERO


## 砲身の太さの半径: 中ほどから先の点の、砲身の中心線からの距離 (多い方から 1 割は手すりなどとみなして除く)
static func _barrel_radius(pts: PackedVector3Array, info: Dictionary) -> float:
	var ds: Array[float] = []
	var ln: float = info.len
	var d: Vector3 = info.dir
	for p in pts:
		var best := INF
		for t: Vector3 in info.tips:
			var x := (t - p).dot(d)
			if x < 0.6 * ln:
				best = minf(best, (t - d * x).distance_to(p))
		if best < INF:
			ds.append(best)
	if ds.is_empty():
		return 0.02 * ln
	ds.sort()
	return clampf(ds[int(0.9 * (ds.size() - 1))], 0.004 * ln, 0.06 * ln)


## 砲室の、軸のまわりに回した形: {r (一番広い半径), h0, dh, prof (高さごとの半径)}。
## 砲身が分かれていない砲 (whole) は、後ろ半分の広さで見る
static func _body(pts: PackedVector3Array, pivot: Vector3, up: Vector3, fwd: Vector3, whole: bool) -> Dictionary:
	const N := 12
	var lo := INF
	var hi := -INF
	for p in pts:
		var h := (p - pivot).dot(up)
		lo = minf(lo, h)
		hi = maxf(hi, h)
	if lo >= hi:
		return {}
	var dh := (hi - lo) / N * 1.0001
	var prof := PackedFloat32Array()
	prof.resize(N)
	var big := 0.0
	for p in pts:
		var d := p - pivot
		if whole and d.dot(fwd) > 0.0:
			continue
		var h := d.dot(up)
		var q := (d - up * h).length()
		var k := clampi(int((h - lo) / dh), 0, N - 1)
		prof[k] = maxf(prof[k], q)
		big = maxf(big, q)
	# 平らな壁は上下の端にしか点が無いので、間の段は上下の小さい方で埋める
	for k in N:
		var a := 0.0
		var b := 0.0
		for i in k + 1:
			a = maxf(a, prof[i])
		for i in range(k, N):
			b = maxf(b, prof[i])
		prof[k] = maxf(prof[k], minf(a, b))
	return {"r": big, "h0": lo, "dh": dh, "prof": prof}


## 点の集まりの一番長い向き (root から見て遠い側を正)
static func _long_dir(pts: PackedVector3Array, root: Vector3, fallback: Vector3) -> Vector3:
	if pts.size() < 3:
		return fallback
	var a := pts[0]
	for it in 2:   # 一番離れた 2 点を近似で求める
		var far := a
		var best := 0.0
		for p in pts:
			var q := p.distance_squared_to(a)
			if q > best:
				best = q
				far = p
		if it == 0:
			a = far
		else:
			var d := far - a
			if far.distance_squared_to(root) < a.distance_squared_to(root):
				d = -d
			return d.normalized() if d.length() > 1.0e-5 else fallback
	return fallback


static func _back_end(pts: PackedVector3Array, d: Vector3) -> Vector3:
	var lo := INF
	for p in pts:
		lo = minf(lo, p.dot(d))
	var c := Vector3.ZERO
	var n := 0
	var hi := -INF
	for p in pts:
		hi = maxf(hi, p.dot(d))
	for p in pts:
		if p.dot(d) < lo + 0.1 * (hi - lo):
			c += p
			n += 1
	return c / float(maxi(n, 1))


## 砲身の長さ・実際の向き・砲口の位置。砲口 = 先のほうの頂点の中心 (ボーンの軸が砲身の中心を通っていなくてもずれない)。
## 1 つの部品に何本もの砲身があれば、砲口の左右のすき間で分ける
static func _measure_barrel(pts: PackedVector3Array, root: Vector3, d: Vector3) -> Dictionary:
	var ln := 0.0
	for p in pts:
		ln = maxf(ln, (p - root).dot(d))
	if ln <= 0.0:
		return {"len": 0.0, "dir": d, "tips": PackedVector3Array([root])}
	var side := d.cross(Vector3.UP)
	side = side.normalized() if side.length() > 0.1 else Vector3.RIGHT
	var up := side.cross(d)
	var tip: Array[Vector2] = []
	var lo := INF
	var hi := -INF
	for p in pts:
		var q := p - root
		if q.dot(d) > 0.97 * ln:
			tip.append(Vector2(q.dot(side), q.dot(up)))
			lo = minf(lo, q.dot(up))
			hi = maxf(hi, q.dot(up))
	tip.sort_custom(func(a, b): return a.x < b.x)
	var gap := maxf(1.1 * (hi - lo), 0.01 * ln)
	var tips := PackedVector3Array()
	var s := 0
	for i in tip.size() + 1:
		if i == tip.size() or (i > s and tip[i].x - tip[i - 1].x > gap):
			var c := Vector2((tip[s].x + tip[i - 1].x) * 0.5, 0.0)
			for k in range(s, i):
				c.y += tip[k].y / float(i - s)
			tips.append(root + d * ln + side * c.x + up * c.y)
			s = i
			if i == tip.size():
				break
	return {"len": ln, "dir": d, "tips": tips}


## 砲塔のメッシュを、つながっている面のかたまりに分け、細長くて前へ伸びるものを砲身として別のメッシュにする
func _split_barrels(t: Array[Dictionary], i: int, pivot: Vector3, up: Vector3) -> Array[int]:
	var out: Array[int] = []
	for k in t.size():
		if not t[k].mesh or (k != i and not _under(t, k, i)):
			continue
		var mi := t[k].node as MeshInstance3D
		if mi.mesh == null or mi.skin or not mi.mesh is ArrayMesh or mi.has_meta("weapon_no_split"):
			continue
		var got := _split_mesh(mi, t[k].rel, pivot, up)
		if got == null:
			mi.set_meta("weapon_no_split", true)
			continue
		mi.add_child(got)
		t.append({"name": String(got.name), "node": got, "bone": -1, "up": k, "mesh": true, "rel": t[k].rel, "split": true})
		out.append(t.size() - 1)
	return out


static func _split_mesh(mi: MeshInstance3D, xf: Transform3D, pivot: Vector3, up: Vector3) -> MeshInstance3D:
	var mesh := mi.mesh as ArrayMesh
	var surf: Array = []
	var pts := PackedVector3Array()   # 全部の面の頂点 (船の座標)
	for s in mesh.get_surface_count():
		if mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			return null
		var arr := mesh.surface_get_arrays(s)
		for c in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
			arr[c] = null   # 形式の指定が要る。砲塔の見た目には使わない
		if arr[Mesh.ARRAY_INDEX] == null or (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
			var all := PackedInt32Array()
			all.resize((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
			for q in all.size():
				all[q] = q
			arr[Mesh.ARRAY_INDEX] = all
		surf.append([arr, pts.size()])
		pts.append_array(xf * (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array))
	if pts.size() > 60000 or pts.is_empty():
		return null
	# 同じ位置の頂点をまとめて、面のつながりを求める (union-find)
	var bb := AABB(pts[0], Vector3.ZERO)
	for p in pts:
		bb = bb.expand(p)
	var eps := maxf(bb.size.length() * 1.0e-5, 1.0e-6)
	var at := {}
	var par := PackedInt32Array()
	par.resize(pts.size())
	for q in pts.size():
		var key := Vector3i((pts[q] / eps).round())
		if at.has(key):
			par[q] = at[key]
		else:
			at[key] = q
			par[q] = q
	for sf: Array in surf:
		var idx: PackedInt32Array = sf[0][Mesh.ARRAY_INDEX]
		var o: int = sf[1]
		for q in range(0, idx.size() - 2, 3):
			var a := _find(par, idx[q] + o)
			var b := _find(par, idx[q + 1] + o)
			par[b] = a
			var c := _find(par, idx[q + 2] + o)
			par[c] = a
	var fdir := _far_dir(pts, pivot, up)
	var far := fdir.length()
	if far <= 0.0:
		return null
	fdir /= far
	var side := fdir.cross(up).normalized()
	# 砲身: 前へ伸び、幅の 4 倍より長く、砲塔の軸から砲口までの 4 割より長い
	var lim := {}
	for q in pts.size():
		var r := _find(par, q)
		var d := pts[q] - pivot
		var v := Vector3(d.dot(fdir), d.dot(side), d.dot(up))
		if lim.has(r):
			lim[r] = [(lim[r][0] as Vector3).min(v), (lim[r][1] as Vector3).max(v)]
		else:
			lim[r] = [v, v]
	var pick := {}
	for r: int in lim:
		var sz: Vector3 = lim[r][1] - lim[r][0]
		if sz.x > 0.4 * far and sz.x > 4.0 * maxf(sz.y, sz.z) and lim[r][1].x > 0.8 * far:
			pick[r] = true
	if pick.is_empty() or pick.size() == lim.size():
		return null
	# 砲身に付いた小さい部品 (砲口の輪・駐退機) も一緒に動かす: 砲身の太さの中に収まっているもの
	for r: int in lim:
		if pick.has(r):
			continue
		for p: int in pick.keys():
			var a: Vector3 = lim[p][0]
			var b: Vector3 = lim[p][1]
			var g := 0.4 * maxf(b.y - a.y, b.z - a.z)
			if lim[r][0].x > lerpf(a.x, b.x, 0.3) and lim[r][0].y > a.y - g and lim[r][1].y < b.y + g and lim[r][0].z > a.z - g and lim[r][1].z < b.z + g:
				pick[r] = true
				break
	var body := ArrayMesh.new()
	var guns := ArrayMesh.new()
	for s in surf.size():
		var arr: Array = surf[s][0]
		var o: int = surf[s][1]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var ia := PackedInt32Array()
		var ib := PackedInt32Array()
		for q in range(0, idx.size() - 2, 3):
			var tri := PackedInt32Array([idx[q], idx[q + 1], idx[q + 2]])
			if pick.has(_find(par, idx[q] + o)):
				ib.append_array(tri)
			else:
				ia.append_array(tri)
		var mat := mi.get_active_material(s)
		for pair in [[body, ia], [guns, ib]]:
			if (pair[1] as PackedInt32Array).is_empty():
				continue
			var arr2 := arr.duplicate()
			arr2[Mesh.ARRAY_INDEX] = pair[1]
			(pair[0] as ArrayMesh).add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr2)
			(pair[0] as ArrayMesh).surface_set_material((pair[0] as ArrayMesh).get_surface_count() - 1, mat)
	if body.get_surface_count() == 0 or guns.get_surface_count() == 0:
		return null
	for s in mi.get_surface_override_material_count():
		mi.set_surface_override_material(s, null)
	mi.mesh = body
	var g := MeshInstance3D.new()
	g.name = "砲身"
	g.mesh = guns
	g.set_meta(SPLIT_META, true)
	return g


static func _find(par: PackedInt32Array, q: int) -> int:
	while par[q] != q:
		par[q] = par[par[q]]
		q = par[q]
	return q


## 砲塔の軸から水平に一番遠い所 (砲口) の向き × 距離。連装・三連装では左右の砲口の真ん中
static func _far_dir(pts: PackedVector3Array, pivot: Vector3, up: Vector3) -> Vector3:
	var far := 0.0
	var f := Vector3.ZERO
	for p in pts:
		var h := _flat(p - pivot, up)
		if h.length() > far:
			far = h.length()
			f = h / far
	var lo := 0.0
	var hi := 0.0
	for p in pts:
		var h := _flat(p - pivot, up)
		if h.length() > 0.92 * far:
			var a := atan2(up.dot(f.cross(h)), f.dot(h))
			if absf(a) < 0.9:
				lo = minf(lo, a)
				hi = maxf(hi, a)
	return f.rotated(up, 0.5 * (lo + hi)) * far


func _make_director(t: Array[Dictionary], i: int) -> void:
	# 名前が入れ物 (アーマチュア) に付いていて中のボーンが別の名前なら、中のボーンを回す
	if t[i].bone < 0 and not t[i].mesh:
		for k in t.size():
			if t[k].bone >= 0 and _under(t, k, i) and not String(t[k].name).contains("neutral_bone"):
				i = k
				break
	directors.append({"label": label_of(t[i].name), "joint": _joint(t, i), "pivot": (t[i].rel as Transform3D).origin, "yaw": 0.0})


# ----------------------------------------------------------------------
# 動かす
# ----------------------------------------------------------------------

static func _about(p: Vector3, axis: Vector3, ang: float) -> Transform3D:
	var b := Basis(axis, ang)
	return Transform3D(b, p - b * p)


## 旋回角 yaw (元の向きから、上から見て左回りが正)・仰角 elev [rad]、recoil = 砲身の後退 [m]
func set_angles(m: Dictionary, yaw: float, elev: float, recoil := 0.0) -> void:
	m.yaw = yaw
	m.elev = elev
	m.recoil = recoil
	if m.joint.is_empty():
		return
	var ry := _about(m.pivot, m.axis, yaw)
	_put(m.joint, ry)
	for b: Dictionary in m.barrels:
		var re := _about(b.root, b.axis, elev - b.elev0) * Transform3D(Basis.IDENTITY, -(b.dir as Vector3) * recoil)
		_put(b.joint, ry * re if b.sibling else re)


## 射撃指揮装置を船の座標の向き yaw (船首 = 0、左回りが正) へ
func aim_directors(yaw: float) -> void:
	for d in directors:
		if absf(wrapf(d.yaw - yaw, -PI, PI)) > 0.002:
			d.yaw = yaw
			_put(d.joint, _about(d.pivot, Vector3.UP, yaw))


## 船の座標の向き dir を狙うときの [旋回角, 仰角]
static func angles_to(m: Dictionary, dir: Vector3) -> Vector2:
	var up: Vector3 = m.axis
	var h := _flat(dir, up)
	var f: Vector3 = m.fwd
	return Vector2(atan2(up.dot(f.cross(h)), f.dot(h)), atan2(dir.dot(up), h.length()))


static func dir_of(m: Dictionary, yaw: float, elev: float) -> Vector3:
	var f := (m.fwd as Vector3).rotated(m.axis, yaw)
	return f * cos(elev) + (m.axis as Vector3) * sin(elev)


## 今の砲口の位置 (船の座標)
func muzzles(m: Dictionary) -> PackedVector3Array:
	var ry := _about(m.pivot, m.axis, m.yaw)
	if m.barrels.is_empty():
		return ry * (m.muzzles as PackedVector3Array)
	var out := PackedVector3Array()
	for b: Dictionary in m.barrels:
		out.append_array(ry * _about(b.root, b.axis, m.elev - b.elev0) * (b.tips as PackedVector3Array))
	return out


## 砲塔の下のメッシュの節 (甲板の高さの図から除く)
func turret_nodes() -> Dictionary:
	var out := {}
	for m in mounts:
		if not m.joint.is_empty() and m.joint.bone < 0:
			out[m.joint.node] = true
	return out


## 張り線 (空中線・索・満艦飾) の部品。砲身の行く手をふさぐ物に数えない: 撃つときは外すもので、艦尾まで張ってあると後ろの砲が回れなくなる
static func wires(visual: Node) -> Dictionary:
	var out := {}
	for n in visual.find_children("*", "MeshInstance3D", true, false):
		if _rx("(?i)(^|[^a-z])(wires?|rigging|ropes?|antenna_?wires?)([^a-z]|$)|張り線|空中線|ワイヤ|ロープ").search(String(n.name)) != null:
			out[n] = true
	return out


## 記録で足した砲塔 (モデルに名前の付いた砲塔が無いとき)。pos は船の座標、yaw0 = 元の向き [度] (0 = 船首、+ = 右)
func add_virtual(key: String, pos: Vector3, yaw0: float, cal: float, n: int) -> void:
	var f := Vector3.FORWARD.rotated(Vector3.UP, -deg_to_rad(yaw0))
	var side := f.cross(Vector3.UP)
	var ln := cal * 0.04
	var tips := PackedVector3Array()
	for i in n:
		tips.append(pos + f * ln + side * (float(i) - 0.5 * float(n - 1)) * cal * 0.0065)
	mounts.append({"key": key, "label": key, "group": group_name("", cal), "joint": {}, "axis": Vector3.UP, "pivot": pos, "fwd": f, "barrels": [],
		"muzzles": tips, "len": ln, "radius": ln, "cal": cal, "yaw": 0.0, "elev": 0.0, "recoil": 0.0, "virtual": true})
