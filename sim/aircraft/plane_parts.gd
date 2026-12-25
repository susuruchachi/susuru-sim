class_name PlaneParts
extends RefCounted
## 飛行機のモデルの動く部品を名前で見つけて動かす: 補助翼・昇降舵・方向舵・フラップ・スポイラー・脚・プロペラ。
## 節 (Node3D) の名前とボーン (Skeleton3D) の名前のどちらでもよい。
## 蝶番は形から決める: 部品の前の縁に沿った線を軸に、後ろの縁を振る。脚は付け根のまわりに胴体の側へ畳んで隠す。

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
const NOT := ["gearbox", "pedal", "steering", "操縦", "cockpit", "コックピット", "ギアボックス"]
static var _prop_re: RegEx
static var _leg_re: RegEx

var parts: Array = []     # {kind, node か (sk, bone), base, m, minv, pivot, axis, side, w}
var _discs: Array = []
var _plane: Airplane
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
		if k != "" and _tri_count(c) < total * 0.5:
			out.append([c, k])
		else:
			_find(c, out, total)


func setup(plane: Airplane, visual: Node3D, spec: AircraftSpec) -> void:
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


func _bones(root: Node, plane: Node3D, spec: AircraftSpec) -> void:
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		var sk := mi.get_node_or_null(mi.skeleton) as Skeleton3D
		if sk == null or mi.skin == null or mi.mesh == null:
			continue
		var to_plane := ShipAppendages.rel_xf(sk, plane)
		var clouds := {}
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
						var b := bs[i * per + j]
						if not clouds.has(b):
							clouds[b] = PackedVector3Array()
						clouds[b].append(v[i])
						break
		for bind: int in clouds:
			var bone := mi.skin.get_bind_bone(bind)
			if bone < 0:
				bone = sk.find_bone(mi.skin.get_bind_name(bind))
			if bone < 0:
				continue
			var kind := ""
			# 親のボーンの名前でもよい (「エルロン」の下の「右」「左」など)
			var b := bone
			while b >= 0 and kind == "":
				kind = kind_of(sk.get_bone_name(b))
				b = sk.get_bone_parent(b)
			if kind == "" or kind == "engine" or kind == "rotor" and not spec.heli or clouds[bind].size() < 6:
				continue
			var g := sk.get_bone_global_pose(bone)
			var pts: PackedVector3Array = to_plane * g * mi.skin.get_bind_pose(bind) * clouds[bind]
			var n0 := parts.size()
			_add(kind, pts, {"sk": sk, "bone": bone, "base": g, "m": to_plane, "minv": to_plane.affine_inverse()}, spec)
			if parts.size() > n0:
				_override(parts[n0], sk.get_bone_name(bone), to_plane * g, spec)


## 設定でボーンの回る軸を決めてあれば、それに替える (向きは形から決めた軸にそろえる)
static func _override(d: Dictionary, bone: String, xf: Transform3D, spec: AircraftSpec) -> void:
	var set: Variant = null
	var src: Dictionary = spec.gear_bones if d.kind == "gear" else spec.bone_axes
	for k: String in src:
		if k == bone or k.validate_node_name() == bone or k.replace(".", "").replace(" ", "_") == bone.replace(".", "").replace(" ", "_"):
			set = src[k]
	if set == null or d.kind in ["prop", "rotor"]:
		return
	var ax := String(set.get("axis", "")) if set is Dictionary else String(set)
	if ax == "off":
		d["still"] = true
	if not ax in ["x", "y", "z"]:
		return
	var v := (xf.basis[["x", "y", "z"].find(ax)] as Vector3).normalized()
	if d.kind == "gear":
		d["axis"] = v
		d["pivot"] = xf.origin
		d["deg"] = PlaneConfig.num(set.get("deg"), 90.0) if set is Dictionary else 90.0
	else:
		d["axis"] = v if v.dot(d.axis) >= 0.0 else -v


func _add(kind: String, pts: PackedVector3Array, d: Dictionary, spec: AircraftSpec) -> void:
	if pts.size() < 3:
		return
	var bb := AABB(pts[0], Vector3.ZERO)
	for p in pts:
		bb = bb.expand(p)
	var c := bb.get_center()
	d["kind"] = kind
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
			d["pivot"] = Vector3(c.x, bb.end.y, c.z)
			# 主脚は内側へ、前脚・尾輪は前へ畳む
			d["axis"] = Vector3(0, 0, -d["side"]) if d["side"] != 0.0 else Vector3(1, 0, 0)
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
	var mi := MeshInstance3D.new()
	var m := QuadMesh.new()
	m.size = Vector2.ONE * 2.0 * r
	mi.mesh = m
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://sim/aircraft/prop_disc.gdshader")
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = Transform3D(Basis.looking_at(axis, Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT), p)
	_plane.add_child(mi)
	_discs.append(mi)


func update() -> void:
	var a := _plane
	var key := [snappedf(a.aileron, 0.01), snappedf(a.elevator, 0.01), snappedf(a.rudder, 0.01), snappedf(a.flap_pos, 0.01),
		snappedf(a.spoiler_pos, 0.02), snappedf(a.gear_pos, 0.01)]
	var same := key == _last
	_last = key
	for d in _discs:
		d.material_override.set_shader_parameter("amount", clampf(a.spool * 3.0, 0.0, 1.0) if not a.wrecked else 0.0)
	if not same:
		for m: Array in _morphs:
			if is_instance_valid(m[0]):
				m[0].set_blend_shape_value(m[1], 1.0 - a.gear_pos if m[2] == 1 else a.gear_pos)
	for p: Dictionary in parts:
		if p.has("still"):
			continue
		var ang := 0.0
		match p.kind:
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
