class_name PlaneParts
extends RefCounted
## 飛行機のモデルの動く部品を名前で見つけて動かす: 補助翼・昇降舵・方向舵・フラップ・スポイラー・脚・プロペラ。
## 節 (Node3D) の名前とボーン (Skeleton3D) の名前のどちらでもよい。
## 節の蝶番は形から決める: 部品の前の縁に沿った線を軸に、後ろの縁を振る。脚は付け根のまわりに胴体の側へ畳んで隠す。
## ボーンの舵は前のフライトシム (09c-aircraft-bones.js) と同じ: ボーンの根元とローカル軸のまわりに試しに回し、
## 板が振れる向きと重心からの位置で、上下・傾き・左右のどれに効く舵かを決める。
## 名前は「右上」のように位置しか言わないことがあり、親の節の名前 (「エレベーター」の下に方向舵) も当てにならない。

const WORDS := {
	"aileron": ["aileron", "エルロン", "補助翼", "querruder", "elevon", "エレボン"],
	"elevator": ["elevator", "stabilator", "エレベータ", "昇降舵", "höhenruder"],
	"rudder": ["rudder", "ラダー", "方向舵", "seitenruder"],
	"flap": ["flap", "フラップ"],
	"spoiler": ["spoiler", "airbrake", "air brake", "speedbrake", "speed brake", "スポイラ", "エアブレーキ"],
	"gear": ["gear", "wheel", "tire", "tyre", "undercarriage", "ギア", "車輪", "タイヤ", "降着"],
	"rotor": ["rotor", "ローター", "回転翼"],
	"prop": ["propeller", "プロペラ", "airscrew"],
	"engine": ["engine", "nacelle", "turbine", "エンジン", "ナセル", "発動機", "ジェット"],
}
const STICK := ["elevator", "aileron", "rudder"]   # 操縦桿とペダルで動く舵。並びは効き (x 機首上げ, y 右へ傾ける, z 機首右) の成分
const MIXED := ["elevon", "エレボン", "ruddervator"]   # 2 つの軸に効く舵。名前では決めず、測って決める
const SKIP := ["可変翼", "sweep", "swing", "door", "ドア", "扉", "canopy", "キャノピー", "風防"]
const TEST_ANG := deg_to_rad(20.0)
const MAX_ANG := {"stick": deg_to_rad(28.0), "flap": deg_to_rad(30.0), "spoiler": deg_to_rad(55.0)}
const NOT := ["gearbox", "pedal", "steering", "操縦", "cockpit", "コックピット", "ギアボックス"]
static var _prop_re: RegEx
static var _leg_re: RegEx

var parts: Array = []     # {kind, node か (sk, bone), base, m, minv, pivot, axis, side, w}
var discs: Array = []
var _plane: Node3D
var _last := []
var _morphs: Array = []    # 脚の格納・展開のシェイプキー [MeshInstance3D, 番号, 1 = 格納 / 0 = 展開]


static func kind_of(name: String) -> String:
	var s := name.to_lower()
	for w: String in NOT:
		if s.contains(w):
			return ""
	for k: String in WORDS:
		for w: String in WORDS[k]:
			if s.contains(w):
				return k
	if _prop_re == null:
		_prop_re = RegEx.create_from_string("(^|[^a-z])props?([^a-z]|$)")
		_leg_re = RegEx.create_from_string("(^|[右左前後主尾首_ .0-9])脚")
	if _prop_re.search(s):
		return "prop"
	if _leg_re.search(s):
		return "gear"
	return ""


static func node_kind(n: Node) -> String:
	var k := kind_of(String(n.name))
	if k == "" and n is MeshInstance3D and (n as MeshInstance3D).mesh:
		k = kind_of((n as MeshInstance3D).mesh.resource_name)
	return k


## 名前の合う部品を [節, 種類] で集める (いちばん上の節だけ)。機体全体の名前 ("Jet engine plane" など) に
## 引っかからないよう、三角形の半分以上を持つ節は中を見る
static func find_nodes(root: Node) -> Array:
	var out: Array = []
	_find(root, out, _tri_count(root))
	return out


static func _tri_count(n: Node) -> int:
	var c := 0
	if n is MeshInstance3D and (n as MeshInstance3D).mesh:
		var m := (n as MeshInstance3D).mesh
		for s in m.get_surface_count():
			if m is ArrayMesh:
				var i := (m as ArrayMesh).surface_get_array_index_len(s)
				c += i if i > 0 else (m as ArrayMesh).surface_get_array_len(s)
			else:
				c += 100
	for k in n.get_children():
		c += _tri_count(k)
	return c


static func _find(n: Node, out: Array, total: int) -> void:
	for c in n.get_children():
		var k := node_kind(c) if c is Node3D and not c is Skeleton3D else ""
		if k != "" and _tri_count(c) < total * 0.5 and not _bone_moves(c, k):
			out.append([c, k])
		else:
			_find(c, out, total)


## 骨で変形する部品は、節ごとではなく骨で動かす。節も回すと、離れた何枚もの板がひとかたまりで回ったり、二重に回ったりする
static func _bone_moves(n: Node, kind: String) -> bool:
	var ms := n.find_children("*", "MeshInstance3D", true, false)
	ms.append(n)
	for m in ms:
		if not m is MeshInstance3D or (m as MeshInstance3D).skin == null:
			continue
		var sk := (m as MeshInstance3D).get_node_or_null((m as MeshInstance3D).skeleton) as Skeleton3D
		if sk == null:
			continue
		if kind in STICK or kind in ["flap", "spoiler"]:
			return true
		for b in sk.get_bone_count():
			if kind_of(sk.get_bone_name(b)) == kind:
				return true
	return false


func setup(plane: Node3D, visual: Node3D, spec: AircraftSpec) -> void:
	_plane = plane
	parts.clear()
	for it: Array in find_nodes(visual):
		var n: Node3D = it[0]
		if it[1] == "engine" or it[1] == "rotor" and not spec.heli:
			continue
		var parent := ShipAppendages.rel_xf(n.get_parent(), plane)
		var pts := parent * n.transform * ModelLoader.collect_triangles(n)
		n.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # 毎コマ動かすので、間を補うと軸から外れて見える
		_add(it[1], pts, {"node": n, "base": n.transform, "m": parent, "minv": parent.affine_inverse()}, spec)
	_fix_wells()
	_bones(visual, plane, spec)
	for mi: MeshInstance3D in visual.find_children("*", "MeshInstance3D", true, false):
		if not mi.mesh is ArrayMesh:
			continue
		for i in (mi.mesh as ArrayMesh).get_blend_shape_count():
			var nm := String((mi.mesh as ArrayMesh).get_blend_shape_name(i)).to_lower()
			for w in ["格納", "収納", "retract"]:
				if nm.contains(w):
					_morphs.append([mi, i, 1])
			for w in ["展開", "extend", "deploy"]:
				if nm.contains(w):
					_morphs.append([mi, i, 0])


## 脚と名付けてあっても、左右にまたがる平たい物が車輪よりずっと上にあれば、脚をしまう部屋の内側。動かさない
func _fix_wells() -> void:
	var lo := INF
	var hi := -INF
	for p in parts:
		if p.kind == "gear":
			lo = minf(lo, p.box.position.y)
			hi = maxf(hi, p.box.end.y)
	parts = parts.filter(func(p: Dictionary) -> bool:
		return p.kind != "gear" or p.side != 0.0 or p.box.position.y < lerpf(lo, hi, 0.5) \
			or p.box.size.y > 0.3 * maxf(p.box.size.x, p.box.size.z))


func _bones(root: Node, plane: Node3D, spec: AircraftSpec) -> void:
	var clouds := {}   # [骨組み, ボーン] → 点 (機体の座標)
	var gear_mesh := {}   # 脚のメッシュの骨 (扉など) は舵ではない
	var leg_node := {}    # その骨が動かす、脚と名付けたメッシュ
	var skins := {}       # その骨が動かすメッシュ
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		var sk := mi.get_node_or_null(mi.skeleton) as Skeleton3D
		if sk == null or mi.skin == null or mi.mesh == null:
			continue
		var to_plane := ShipAppendages.rel_xf(sk, plane)
		var bones := PackedInt32Array()
		var own: Array[PackedVector3Array] = []
		for i in mi.skin.get_bind_count():
			var b := mi.skin.get_bind_bone(i)
			bones.append(b if b >= 0 else sk.find_bone(mi.skin.get_bind_name(i)))
			own.append(PackedVector3Array())
		for s in mi.mesh.get_surface_count():
			var a := mi.mesh.surface_get_arrays(s)
			if a[Mesh.ARRAY_BONES] == null or a[Mesh.ARRAY_WEIGHTS] == null:
				continue
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var bs: PackedInt32Array = a[Mesh.ARRAY_BONES]
			var ws: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
			var per := bs.size() / maxi(v.size(), 1)
			for i in v.size():
				for j in per:
					if ws[i * per + j] > 0.5:
						own[bs[i * per + j]].append(v[i])
						break
		var all := 0
		var gear := 0
		for i in own.size():
			all += own[i].size()
			if bones[i] >= 0 and _bone_kind(sk, bones[i]) == "gear":
				gear += own[i].size()
		for i in own.size():
			if bones[i] < 0 or own[i].is_empty():
				continue
			var id := [sk, bones[i]]
			if not clouds.has(id):
				clouds[id] = PackedVector3Array()
			clouds[id].append_array(to_plane * sk.get_bone_global_pose(bones[i]) * mi.skin.get_bind_pose(i) * own[i])
			if gear >= 0.25 * all:
				gear_mesh[id] = true
			if not skins.has(id):
				skins[id] = []
			skins[id].append(mi)
			if node_kind(mi) == "gear":
				leg_node[id] = mi
	var keys := bone_keys(root)
	var found: Array = []
	var legs := {}   # ひとつながりの脚 → {pts, list}。支柱・車輪・筋交いの骨は、ばらばらにならないよう同じ軸で畳む
	for id: Array in clouds:
		var sk: Skeleton3D = id[0]
		var bone: int = id[1]
		var pts: PackedVector3Array = clouds[id]
		var kind := _bone_kind(sk, bone)
		if kind == "" and leg_node.has(id) and not _skipped(sk.get_bone_name(bone)):
			kind = "gear"   # 骨の名前が「ボーン.001」のようでも、脚と名付けたメッシュを動かす骨
		if kind == "engine" or kind == "rotor" and not spec.heli or pts.size() < 6:
			continue
		var to_plane := ShipAppendages.rel_xf(sk, plane)
		var g := sk.get_bone_global_pose(bone)
		var d := {"sk": sk, "bone": bone, "key": keys[id], "base": g, "m": to_plane, "minv": to_plane.affine_inverse()}
		var xf := to_plane * g
		if kind == "gear":
			var leg: Variant = leg_node[id] if leg_node.has(id) else [sk, _leg_root(sk, bone)]
			if not legs.has(leg):
				legs[leg] = {"pts": PackedVector3Array(), "list": []}
			legs[leg].pts.append_array(pts)
			legs[leg].list.append([d, xf])
			continue
		if kind in ["prop", "rotor"]:
			_add(kind, pts, d, spec)
			continue
		if kind == "" and (gear_mesh.has(id) or _skipped(sk.get_bone_name(bone))):
			continue
		var ax := String(_setting(spec.bone_axes, d.key, ""))
		if ax == "off":
			d["still"] = true
			ax = ""
		var h := _swing(pts, xf, ["x", "y", "z"].find(ax), sk.get_bone_children(bone).is_empty(), kind in ["flap", "spoiler", "aileron", "elevator"])
		if h.is_empty():
			if kind != "":   # 名前は舵なのに板の形でない: 節と同じように、形だけから決める
				_add(kind, pts, d, spec)
			continue
		d.merge(h)
		d["kind"] = kind
		found.append(d)
		if kind in ["flap", "spoiler"]:
			for mi: MeshInstance3D in skins[id]:
				_both_sides(mi)
	for leg: Dictionary in legs.values():
		var all := {}
		_add("gear", leg.pts, all, spec)
		if all.is_empty():
			continue
		parts.erase(all)
		for it: Array in leg.list:
			var d: Dictionary = it[0]
			d.merge(all)
			_fold(d, it[1], spec.gear_bones)
		for it: Array in leg.list:   # 自分の設定が無い骨は、親の骨の設定に付いて動く
			var d: Dictionary = it[0]
			var b: int = d.sk.get_bone_parent(d.bone)
			while b >= 0 and not d.has("deg") and not d.has("still"):
				for o: Array in leg.list:
					if o[0].sk == d.sk and o[0].bone == b and o[0].has("deg"):
						for k in ["deg", "axis", "pivot"]:
							d[k] = o[0][k]
				b = d.sk.get_bone_parent(b)
			parts.append(d)
	_assign(found)


## 脚の骨をたどって、いちばん付け根の脚の骨
static func _leg_root(sk: Skeleton3D, bone: int) -> int:
	var out := bone
	var b := sk.get_bone_parent(bone)
	while b >= 0:
		if kind_of(sk.get_bone_name(b)) == "gear":
			out = b
		b = sk.get_bone_parent(b)
	return out


## フラップやスポイラーは薄い 1 枚の面のことがあり、起こすと裏から見えて消える。裏も描く
static func _both_sides(mi: MeshInstance3D) -> void:
	for s in mi.mesh.get_surface_count():
		var m := mi.get_active_material(s) as BaseMaterial3D
		if m and m.cull_mode == BaseMaterial3D.CULL_BACK:
			var two := m.duplicate() as BaseMaterial3D
			two.cull_mode = BaseMaterial3D.CULL_DISABLED
			mi.set_surface_override_material(s, two)


## その骨か、親の骨の名前で分かる種類 (「エルロン」の下の「右」「左」など)。分からなければ空
static func _bone_kind(sk: Skeleton3D, bone: int) -> String:
	var b := bone
	while b >= 0:
		var n := sk.get_bone_name(b)
		for w: String in MIXED:
			if n.to_lower().contains(w):
				return ""
		var k := kind_of(n)
		if k != "":
			return k
		b = sk.get_bone_parent(b)
	return ""


static func _skipped(n: String) -> bool:
	for w: String in SKIP:
		if n.to_lower().contains(w):
			return true
	return false


## 前のフライトシムでのボーンの名前: 空白は _、. : / [ ] は消える
static func _plain(n: String) -> String:
	var s := n.strip_edges().replace(" ", "_")
	for c in [".", ":", "/", "[", "]"]:
		s = s.replace(c, "")
	return s


## 設定で使うボーンの名前: [骨組み, ボーン] → 名前。骨組みが違えば同じ名前のボーンがあるので、
## 前のフライトシムと同じく 2 つめからは _1, _2 を付ける
static func bone_keys(root: Node) -> Dictionary:
	var out := {}
	var n := {}
	for sk: Skeleton3D in root.find_children("*", "Skeleton3D", true, false):
		for b in sk.get_bone_count():
			var s := _plain(sk.get_bone_name(b))
			var i: int = n.get(s, 0)
			n[s] = i + 1
			out[[sk, b]] = s if i == 0 else "%s_%d" % [s, i]
	return out


## 設定の中で、そのボーンを指している名前 (無ければ key のまま)
static func setting_key(set: Dictionary, key: String) -> String:
	for k: String in set:
		if _plain(k) == key:
			return k
	return key


static func _setting(set: Dictionary, key: String, def: Variant) -> Variant:
	return set.get(setting_key(set, key), def)


## 脚をしまう軸と角度を設定で決めてあれば、それに替える
static func _fold(d: Dictionary, xf: Transform3D, src: Dictionary) -> void:
	var set: Variant = _setting(src, d.key, null)
	if set == null:
		return
	var ax := String(set.get("axis", "")) if set is Dictionary else String(set)
	if ax == "off":
		d["still"] = true
	if not ax in ["x", "y", "z"]:
		return
	d["axis"] = (xf.basis[["x", "y", "z"].find(ax)] as Vector3).normalized()
	d["pivot"] = xf.origin
	d["deg"] = PlaneConfig.num(set.get("deg"), 90.0) if set is Dictionary else 90.0


## ボーンを根元のまわりに試しに回し、いちばん蝶番らしいローカル軸を選ぶ (forced: 設定で決めた軸 0-2、-1 = 自動)。
## 返す dir は、軸のまわりに正の向きへ回したとき板が振れる向き。板でなければ空
## across: 名前で横向きの舵と分かっている。前後に近い軸は選ばない
static func _swing(pts: PackedVector3Array, xf: Transform3D, forced: int, leaf: bool, across := false) -> Dictionary:
	if pts.size() < 12 or not leaf:
		return {}
	var p := PackedVector3Array()
	var step := maxi(1, pts.size() / 400)
	var c := Vector3.ZERO
	for i in range(0, pts.size(), step):
		p.append(pts[i])
		c += pts[i]
	c /= p.size()
	var pa := _principal(p, c)
	var ln := _spread(p, pa[0])
	if ln < 1.0e-4 or _spread(p, pa[2]) > 0.45 * ln:
		return {}
	var best := {}
	var far := 0.0
	for i in 3:
		if forced >= 0 and i != forced:
			continue
		var ax := (xf.basis[i] as Vector3).normalized()
		if across and forced < 0 and absf(ax.x) < 0.5:   # 後退角 60° まで
			continue
		var r := Basis(ax, TEST_ANG)
		var sum := Vector3.ZERO
		var total := 0.0
		var perp := 0.0
		for q in p:
			var m := r * (q - xf.origin) - (q - xf.origin)
			sum += m
			total += m.length()
			perp += absf(m.dot(pa[2]))
		if total < 1.0e-6 or sum.length() < 1.0e-6:
			continue
		# 板ぜんぶが同じ向きへ、面から出るように振れるほど蝶番らしい。どちらも蝶番らしければ大きく振れるほう
		var score := sum.length() / total * perp / total
		if (score >= 0.5 or forced >= 0) and total > far:
			far = total
			best = {"axis": ax, "pivot": xf.origin, "dir": sum.normalized(), "center": c, "size": ln}
	return best


## 点の集まりの、いちばん長い向き・中くらい・いちばん薄い向き
static func _principal(p: PackedVector3Array, c: Vector3) -> Array[Vector3]:
	var m := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	for q in p:
		var d := q - c
		m.x += d * d.x
		m.y += d * d.y
		m.z += d * d.z
	var a := Vector3(1.0, 0.31, 0.17).normalized()
	for i in 120:
		a = (m * a).normalized()
	# 残りの 2 本は、それに垂直な面の中で決まる
	var u := a.cross(Vector3.UP if absf(a.y) < 0.8 else Vector3.RIGHT).normalized()
	var v := a.cross(u)
	var t := 0.5 * atan2(2.0 * u.dot(m * v), u.dot(m * u) - v.dot(m * v))
	var b := u * cos(t) + v * sin(t)
	return [a, b, a.cross(b)]


static func _spread(p: PackedVector3Array, ax: Vector3) -> float:
	var lo := INF
	var hi := -INF
	for q in p:
		lo = minf(lo, q.dot(ax))
		hi = maxf(hi, q.dot(ax))
	return hi - lo


## 見つけた舵の受け持ちを、機体ぜんぶを見比べて決める
func _assign(found: Array) -> void:
	var sizes := found.map(func(d): return d.size)
	sizes.sort()
	var peak := Vector3.ZERO
	var sticks: Array = []
	for d: Dictionary in found:
		if d.kind == "flap" or d.kind == "spoiler":
			var up := signf(d.dir.y) if d.dir.y != 0.0 else 1.0
			d["gain"] = -up if d.kind == "flap" else up
			parts.append(d)
			continue
		if d.kind == "" and sizes.size() >= 3 and d.size > 3.0 * sizes[sizes.size() / 2]:
			continue   # 1 本の骨が離れた何枚もの板を持つ
		# 空気は板が振れたのと逆へ機体を押す。その力が重心 (原点) のまわりに回す向き
		var t: Vector3 = (d.center as Vector3).cross(-d.dir)
		var e := Vector3(t.x, -t.z, -t.y)
		if d.kind != "":   # 名前で分かる舵は、効く向きだけを測る
			var own := Vector3.ZERO
			var i := STICK.find(d.kind)
			own[i] = e[i]
			e = own
		d["effect"] = e
		peak = peak.max(e.abs())
		sticks.append(d)
	for d: Dictionary in sticks:
		var e: Vector3 = d.effect
		var rank := e.abs() / peak.max(Vector3.ONE * 1.0e-9)
		var top := rank[rank.max_axis_index()]
		# その軸にもっと効く舵がほかにあれば、受け持たない。V 字尾翼のように 2 軸に効く舵は両方に動く
		if d.kind == "" and top < 0.35 or e.length() < 1.0e-6:
			continue
		for i in 3:
			if rank[i] < 0.7 * top:
				e[i] = 0.0
		d["gain"] = e.normalized()
		if d.kind == "":
			d["kind"] = STICK[e.abs().max_axis_index()]
		parts.append(d)


func _add(kind: String, pts: PackedVector3Array, d: Dictionary, spec: AircraftSpec) -> void:
	if pts.size() < 3:
		return
	var bb := AABB(pts[0], Vector3.ZERO)
	for p in pts:
		bb = bb.expand(p)
	var c := bb.get_center()
	d["kind"] = kind
	d["box"] = bb
	d["side"] = signf(c.x) if absf(c.x) > 0.03 * spec.span else 0.0
	match kind:
		"prop":
			var h := ShipAppendages.hub_axis(pts)
			d["pivot"] = h[0]
			d["axis"] = h[1]
			_disc(h[0], h[1], 0.5 * maxf(bb.size.x, bb.size.y))
		"rotor":
			# いちばん薄い向きが軸。上を向いていればメイン、横を向いていれば尾のローター
			var s := bb.size
			var main := s.y < maxf(s.x, s.z) * 0.6 and s.x > s.y
			d["axis"] = Vector3.UP if main else Vector3.RIGHT
			d["pivot"] = c
			_disc(c, d["axis"], 0.5 * maxf(s.z, s.x if main else s.y))
		"gear":
			var top := Vector3.ZERO   # 支柱の付け根 = いちばん上のあたりの真ん中
			var n := 0
			for p in pts:
				if p.y > bb.end.y - 0.08 * bb.size.y:
					top += p
					n += 1
			d["pivot"] = Vector3(top.x / n, bb.end.y, top.z / n)
			# 主脚は内側へ、前脚・尾輪は前へ畳む。747 の胴体の脚のように、内側へ倒すと反対側の脚に
			# ぶつかる (真ん中を大きく越える) 脚も前へ
			var inward: bool = d["side"] != 0.0 and bb.size.y < 1.6 * absf(c.x)
			d["axis"] = Vector3(0, 0, -d["side"]) if inward else Vector3(1, 0, 0)
		_:
			var up := kind == "rudder" or bb.size.y > 1.6 * bb.size.x
			if up and kind == "elevator":
				up = false
			var h := _hinge(pts, bb, up)
			d["pivot"] = h[0]
			d["axis"] = h[1]
	parts.append(d)


## 前の縁に沿った線: [通る点, 向き]。up: 縦の板 (方向舵)
static func _hinge(pts: PackedVector3Array, bb: AABB, up: bool) -> Array:
	var ax := 1 if up else 0
	var lo := bb.position[ax]
	var ln := maxf(bb.size[ax], 1.0e-4)
	var zf := [INF, INF]
	var at := [Vector3.ZERO, Vector3.ZERO]
	for p in pts:
		var f := (p[ax] - lo) / ln
		var k := 0 if f < 0.3 else (1 if f > 0.7 else -1)
		if k >= 0 and p.z < zf[k]:
			zf[k] = p.z
			at[k] = p
	var dir := Vector3.UP if up else Vector3.RIGHT
	if zf[0] < INF and zf[1] < INF:
		var v: Vector3 = at[1] - at[0]
		if absf(v[ax]) > 0.3 * ln:
			dir = v.normalized()
	var c: Vector3 = (at[0] + at[1]) * 0.5 if zf[0] < INF and zf[1] < INF else bb.get_center()
	return [c, dir]


## 回るプロペラの薄い円
func _disc(p: Vector3, axis: Vector3, r: float) -> void:
	var mi := disc(2.0 * r)
	mi.transform = Transform3D(Basis.looking_at(axis, Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT), p)
	_plane.add_child(mi)
	discs.append(mi)


static func disc(size: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := QuadMesh.new()
	m.size = Vector2.ONE * size
	mi.mesh = m
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://sim/aircraft/prop_disc.gdshader")
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func update() -> void:
	var a := _plane as Airplane
	var key := [snappedf(a.aileron, 0.01), snappedf(a.elevator, 0.01), snappedf(a.rudder, 0.01), snappedf(a.flap_pos, 0.01),
		snappedf(a.spoiler_pos, 0.02), snappedf(a.gear_pos, 0.01)]
	var same := key == _last
	_last = key
	for d in discs:
		d.material_override.set_shader_parameter("amount", clampf(a.spool * 3.0, 0.0, 1.0) if not a.wrecked else 0.0)
	if not same:
		for m: Array in _morphs:
			if is_instance_valid(m[0]):
				m[0].set_blend_shape_value(m[1], 1.0 - a.gear_pos if m[2] == 1 else a.gear_pos)
	for p: Dictionary in parts:
		if p.has("still"):
			continue
		var ang := 0.0
		match "" if p.has("gain") else p.kind:
			"prop":
				ang = a.prop_angle
			"rotor":
				ang = a.prop_angle * (1.0 if p.axis == Vector3.UP else 3.0)
			"aileron":
				# 右へ傾ける: 右の後ろの縁が上、左が下
				ang = -p.side * a.aileron * 0.38
			"elevator":
				ang = -a.elevator * 0.42
			"rudder":
				ang = a.rudder * 0.45
			"flap":
				ang = a.flap_pos * 0.6
			"spoiler":
				ang = -a.spoiler_pos * 0.8
			"gear":
				ang = (1.0 - a.gear_pos) * (deg_to_rad(p.deg) if p.has("deg") else 1.5)
		if p.has("gain"):
			if p.gain is Vector3:
				ang = clampf((p.gain as Vector3).dot(Vector3(a.elevator, a.aileron, a.rudder)), -1.0, 1.0) * MAX_ANG.stick
			else:
				ang = p.gain * (a.flap_pos if p.kind == "flap" else a.spoiler_pos) * MAX_ANG[p.kind]
		if same and not p.kind in ["prop", "rotor"]:
			continue
		var piv: Vector3 = p.pivot
		var r := Basis((p.axis as Vector3).normalized(), ang)
		var x := Transform3D(r, piv - r * piv)
		var t: Transform3D = p.minv * x * p.m * p.base
		if p.has("sk"):
			if is_instance_valid(p.sk):
				if p.kind == "gear" and a.gear_pos < 0.02 and not p.has("deg"):
					t = t.scaled_local(Vector3.ONE * 0.001)
				p.sk.set_bone_global_pose(p.bone, t)
		elif is_instance_valid(p.node):
			p.node.transform = t
			if p.kind == "gear":
				p.node.visible = a.gear_pos > 0.02 or not a.spec.retract
