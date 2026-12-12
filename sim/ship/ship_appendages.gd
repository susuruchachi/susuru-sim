class_name ShipAppendages
extends RefCounted
## 読み込んだモデルの中から、名前で「舵」「スクリュー」の部品を見つけて動かす。
## - スクリュー: 船の前後の軸のまわりに、機関の回転に合わせて回す
## - 舵: 縦の軸 (舵の前縁から弦長の 20%) のまわりに、舵角だけ回す
## 舵の横から見た面積・高さ・位置は物理 (MMG の舵の力) にも使う (measure)。
## 毎フレームの仕事は部品ごとに Transform3D の掛け算数回だけなので軽い。

const _PROP_WORDS := ["propeller", "screw", "schraube", "helice", "hélice", "スクリュー", "プロペラ", "推進器", "螺旋"]
const _RUDDER_WORDS := ["rudder", "ruder", "gouvernail", "timone", "ラダー", "舵", "かじ"]
## 外輪船の外輪 (横の軸のまわりに回す)。覆い (外輪箱) や船そのもの (外輪船) は除く
const _PADDLE_WORDS := ["paddle", "sidewheel", "side wheel", "side_wheel", "外輪", "水車"]
const _PADDLE_NOT := ["box", "cover", "housing", "steamer", "カバー", "ボックス", "箱", "外輪船"]
## これを含む名前は、回らない部品 (軸・支え・覆い) や別の物 (舵輪・操舵室)
const _NOT_WORDS := ["shaft", "bracket", "strut", "guard", "tunnel", "thruster", "nozzle", "duct", "bossing",
	"wheel", "horn", "post", "trunk", "indicator", "gear", "room", "house", "stock", "pedal",
	"シャフト", "軸", "ブラケット", "舵輪", "操舵", "舵柄", "スラスタ", "ダクト"]
## 名前が短い "prop" だけ (prop_l, Prop.001 など) も拾う。property などは除く
static var _prop_re: RegEx

## 見た目を動かす部品: {node, kind ("prop"/"rudder"), base, m, minv, axis, pivot, dir}
var parts: Array = []
var _spin := 0.0
var _last_rudder := INF


static func classify(name: String) -> String:
	var s := name.to_lower()
	for w: String in _PADDLE_WORDS:
		if s.contains(w):
			for x: String in _PADDLE_NOT:
				if s.contains(x):
					return ""
			return "paddle"
	for w: String in _NOT_WORDS:
		if s.contains(w):
			return ""
	for w: String in _RUDDER_WORDS:
		if s.contains(w):
			return "rudder"
	for w: String in _PROP_WORDS:
		if s.contains(w):
			return "prop"
	if _prop_re == null:
		_prop_re = RegEx.create_from_string("(^|[^a-z])props?([^a-z]|$)")
	if _prop_re.search(s):
		return "prop"
	return ""


static func _node_kind(n: Node) -> String:
	var k := classify(String(n.name))
	if k == "" and n is MeshInstance3D and (n as MeshInstance3D).mesh:
		k = classify((n as MeshInstance3D).mesh.resource_name)
	return k


## 名前の合う部品 (いちばん上の節だけ。子は一緒に動く) を [node, kind] で集める
static func find_nodes(root: Node) -> Array:
	var out: Array = []
	_find(root, out)
	return out


static func _find(n: Node, out: Array) -> void:
	for c in n.get_children():
		var k := _node_kind(c) if c is Node3D else ""
		if k != "":
			out.append([c, k])
		else:
			_find(c, out)


## node の座標を root の座標へ移す変換 (root 自身の変換は含めない)
static func rel_xf(node: Node, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n := node
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## 部品の三角形 (船の座標)
static func _tris(node: Node3D, to_ship: Transform3D) -> PackedVector3Array:
	return to_ship * ModelLoader.collect_triangles(node)  # node 自身の変換は含まない (to_ship に入れる)


## 船の座標での部品の大きさ。水面下の船尾側にない物 (甲板の飾りなど) は null
static func _part_info(node: Node3D, kind: String, to_ship: Transform3D, spec_len: float, draft: float) -> Dictionary:
	var tris := _tris(node, to_ship)
	if tris.size() < 3:
		return {}
	var bb := AABB(tris[0], Vector3.ZERO)
	for p in tris:
		bb = bb.expand(p)
	var c := bb.get_center()
	# 船尾側 (前 = -Z) の、水面より下にかかる部品だけ
	# (軸や舵頭材が一緒の部品もあるので、長さ・高さは緩めに見る)
	if c.z < -0.1 * spec_len or bb.position.y > 0.3 * draft or bb.size.y > 3.0 * draft + 1.0 or bb.size.z > 0.4 * spec_len:
		return {}
	var info := {"aabb": bb, "tris": tris}
	if kind == "rudder":
		# 横から見た面積 = 三角形の面積 × |法線の左右成分|、表裏で 2 回数えるので半分
		var a := 0.0
		for i in range(0, tris.size() - 2, 3):
			a += absf((tris[i + 1] - tris[i]).cross(tris[i + 2] - tris[i]).x) * 0.5
		info["area"] = a * 0.5
	return info


## モデルの舵の大きさを物理に使う。spec.model_transform が決まったあとに呼ぶ。
## 舵が見つからない・大きさがおかしいときは、推定値 (L·d/26) のまま。
static func measure(model: Node3D, spec: HullSpec) -> void:
	spec.rudder_from_model = false
	if model == null or spec == null:
		return
	_measure_props(model, spec)
	var area := 0.0
	var span := 0.0
	var center := Vector3.ZERO
	var n := 0
	for it: Array in find_nodes(model):
		if it[1] != "rudder":
			continue
		var node: Node3D = it[0]
		var info := _part_info(node, "rudder", spec.model_transform * rel_xf(node, model), spec.length, spec.draft)
		if info.is_empty():
			continue
		var bb: AABB = info.aabb
		var below := clampf(-bb.position.y / maxf(bb.size.y, 1e-6), 0.0, 1.0)  # 水面下の割合
		area += float(info.area) * below
		span = maxf(span, minf(bb.size.y, -bb.position.y))
		center += bb.get_center()
		n += 1
	if n == 0:
		return
	var ld := spec.length * spec.draft
	# 実船の舵面積は L·d の 1/80〜1/20 ほど。桁違いなら名前の付け間違いとみなす
	if area < ld / 200.0 or area > ld / 6.0:
		spec.notes.append("「舵」の部品の面積 %.2f m² が船の大きさに合わないので、推定値を使います" % area)
		return
	spec.rudder_area = area
	spec.rudder_span = clampf(span, 0.2 * spec.draft, 1.2 * spec.draft)
	center /= float(n)
	spec.rudder_center = Vector3(0.0, center.y, center.z)
	spec.rudder_from_model = true


## モデルのスクリューの数・直径 (前後軸に垂直な面の大きさ)・位置を物理に使い、機関の大きさを決め直す。
## 直径が喫水の 15〜130% でない部品は数えない
static func _measure_props(model: Node3D, spec: HullSpec) -> void:
	spec.prop_from_model = false
	var ds := PackedFloat32Array()
	var center := Vector3.ZERO
	for it: Array in find_nodes(model):
		if it[1] != "prop":
			continue
		var node: Node3D = it[0]
		var info := _part_info(node, "prop", spec.model_transform * rel_xf(node, model), spec.length, spec.draft)
		if info.is_empty():
			continue
		var bb: AABB = info.aabb
		var d := maxf(bb.size.x, bb.size.y)
		if d < 0.15 * spec.draft or d > 1.3 * spec.draft:
			continue
		ds.append(d)
		center += bb.get_center()
	if ds.is_empty():
		return
	ds.sort()
	spec.propeller_diameter = ds[ds.size() / 2]
	spec.n_props = ds.size()
	center /= float(ds.size())
	spec.prop_center = Vector3(0.0, minf(center.y, -0.3 * spec.propeller_diameter), center.z)
	spec.prop_from_model = true
	if spec.has_meta("need_resist"):
		HullAnalyzer.size_engine(spec, spec.get_meta("need_resist"))


## 船 (ship) の見た目の中の舵・スクリューを動かせるように準備する。見つからなければ parts は空
func setup(ship: Node3D, visual: Node3D, hull_length: float, draft: float) -> void:
	parts.clear()
	for it: Array in find_nodes(visual):
		var node: Node3D = it[0]
		var kind: String = it[1]
		var m := rel_xf(node.get_parent(), ship)
		var info := _part_info(node, kind, m * node.transform, hull_length, draft)
		if info.is_empty():
			continue
		var bb: AABB = info.aabb
		var c := bb.get_center()
		var p := {"node": node, "kind": kind, "base": node.transform, "m": m, "minv": m.affine_inverse()}
		if kind == "prop":
			p["axis"] = Vector3(0, 0, 1)
			p["pivot"] = c
			# 船尾から見て、右舷 (と中央) は時計回り、左舷は反時計回り (外回り)
			p["dir"] = 1.0 if c.x < -0.01 * hull_length else -1.0
		elif kind == "paddle":
			p["axis"] = Vector3(1, 0, 0)
			p["pivot"] = c
			p["radius"] = 0.5 * maxf(bb.size.y, bb.size.z)
			p["half_width"] = 0.5 * bb.size.x
			p["ang"] = 0.0
			p["w"] = 0.0   # 回る速さ [rad/s] (正 = 前進: 下の水かきが後ろへ)
		else:
			p["axis"] = Vector3(0, 1, 0)
			p["pivot"] = Vector3(c.x, c.y, bb.position.z + 0.2 * bb.size.z)
			p["dir"] = 1.0
		parts.append(p)


## rps = スクリューの回転 [回/秒] (負 = 後進)、rudder_rad = 舵角 (正 = 右へ曲がる = 舵の後縁が右舷へ)、
## paddle_tip = 外輪の水かきの速さ [m/s] (負 = 後進)
func update(delta: float, rps: float, rudder_rad: float, paddle_tip := 0.0) -> void:
	if parts.is_empty():
		return
	# 画面のコマ数より速く回すと止まって・逆に回って見えるので、毎秒 4 回転まで
	_spin = fmod(_spin + clampf(rps, -4.0, 4.0) * TAU * delta, TAU)
	var rudder_changed := absf(rudder_rad - _last_rudder) > 1e-4
	_last_rudder = rudder_rad
	for p: Dictionary in parts:
		var ang: float
		if p.kind == "prop":
			ang = _spin * float(p.dir)
		elif p.kind == "paddle":
			p.w = paddle_tip / maxf(float(p.radius), 0.1)
			p.ang = fmod(float(p.ang) + float(p.w) * delta, TAU)
			ang = -float(p.ang)  # 横の軸 (+X) まわりに負 = 下が後ろ (+Z) へ動く
		elif rudder_changed:
			ang = rudder_rad
		else:
			continue
		var pv: Vector3 = p.pivot
		var r := Transform3D(Basis(p.axis, ang), Vector3.ZERO)
		var rot := Transform3D(Basis.IDENTITY, pv) * r * Transform3D(Basis.IDENTITY, -pv)
		(p.node as Node3D).transform = (p.minv as Transform3D) * rot * (p.m as Transform3D) * (p.base as Transform3D)
