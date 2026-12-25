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
	"plane", "潜舵", "横舵", "tiefenruder",
	"シャフト", "軸", "ブラケット", "舵輪", "操舵", "舵柄", "スラスタ", "ダクト"]
## 名前が短い "prop" だけ (prop_l, Prop.001 など) も拾う。property などは除く
static var _prop_re: RegEx

## 見た目を動かす部品: {node, kind ("prop"/"rudder"), base, m, minv, axis, pivot, dir}
var parts: Array = []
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
		# 力の中心は水面下の部分の真ん中。舵頭材や水面上まで伸びた舵の全体の真ん中を使うと、
		# 水面より上になって「舵が水から出ている」とみなされ、舵が効かなくなる
		var c := bb.get_center()
		c.y = 0.5 * (bb.position.y + minf(bb.end.y, 0.0))
		center += c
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
	spec.prop_positions = PackedVector3Array()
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
		spec.prop_positions.append(bb.get_center())
	if ds.is_empty():
		return
	ds.sort()
	spec.propeller_diameter = ds[ds.size() / 2]
	spec.n_props = ds.size()
	center /= float(ds.size())
	spec.prop_center = Vector3(0.0, minf(center.y, -0.3 * spec.propeller_diameter), center.z)
	for i in ds.size():
		spec.prop_positions[i].y = minf(spec.prop_positions[i].y, -0.3 * spec.propeller_diameter)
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
			var ax := hub_axis(info.tris)
			p["axis"] = ax[1]
			p["pivot"] = ax[0]
			p["ang"] = 0.0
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
		# 画面のギズモで直した軸 (部品自身の座標で持っている)
		var ov := get_override(node, ship)
		if not ov.is_empty():
			p["pivot"] = ov[0]
			var a: Vector3 = ov[1]
			# 回す向きの決まり (舵は上向き、スクリューは船尾向き、外輪は右舷向き) にそろえる
			var k := 1 if kind == "rudder" else (2 if kind == "prop" else 0)
			p["axis"] = -a if a[k] < 0.0 else a
		parts.append(p)


## 調整できる部品 (舵・スクリュー・外輪) の [node, kind, 中心, 軸の向き] を、root の座標で並べる。
## 中心・向きは直した軸があればそれ、無ければ自動で求めたもの。auto も付ける (「自動に戻す」用)
static func list_axes(root: Node3D, visual: Node3D, hull_length: float, draft: float) -> Array:
	var ap := ShipAppendages.new()
	ap.setup(root, visual, hull_length, draft)
	var out: Array = []
	for p: Dictionary in ap.parts:
		out.append({"node": p.node, "kind": p.kind, "pivot": p.pivot, "axis": p.axis})
	return out


const OVERRIDE_META := "axis_override"


## 部品 node の回す軸を直す (pivot・axis は root の座標)。部品自身の座標で持つので、
## 船の長さ・向きの設定を変えても部品に付いたまま
static func set_override(node: Node3D, root: Node, pivot: Vector3, axis: Vector3) -> void:
	var t := rel_xf(node, root).affine_inverse()
	node.set_meta(OVERRIDE_META, [t * pivot, (t.basis * axis).normalized()])


static func clear_override(node: Node3D) -> void:
	if node.has_meta(OVERRIDE_META):
		node.remove_meta(OVERRIDE_META)


## 直した軸 [中心, 向き] (root の座標)。直していなければ []
static func get_override(node: Node3D, root: Node) -> Array:
	if not node.has_meta(OVERRIDE_META):
		return []
	var ov: Array = node.get_meta(OVERRIDE_META)
	var t := rel_xf(node, root)
	return [t * (ov[0] as Vector3), (t.basis * (ov[1] as Vector3)).normalized()]


## モデルの中の直した軸を、保存できる形 {部品の道筋: [px,py,pz, ax,ay,az]} に
static func overrides_to_dict(model: Node) -> Dictionary:
	var d := {}
	for it: Array in find_nodes(model):
		var node: Node = it[0]
		if node.has_meta(OVERRIDE_META):
			var ov: Array = node.get_meta(OVERRIDE_META)
			var p: Vector3 = ov[0]
			var a: Vector3 = ov[1]
			d[String(model.get_path_to(node))] = [p.x, p.y, p.z, a.x, a.y, a.z]
	return d


## 保存した軸をモデルの部品に付け直す。付けた数を返す
static func overrides_from_dict(model: Node, d: Dictionary) -> int:
	var n := 0
	for it: Array in find_nodes(model):
		var node: Node = it[0]
		clear_override(node)
		var k := String(model.get_path_to(node))
		var v = d.get(k)
		if v is Array and v.size() == 6:
			node.set_meta(OVERRIDE_META, [Vector3(v[0], v[1], v[2]), Vector3(v[3], v[4], v[5]).normalized()])
			n += 1
	return n


## スクリューの本当の軸 [中心, 向き (船尾向きを正)]。外形の箱の中心で回すと、羽根が奇数枚
## (3 枚など) のときは箱の中心が軸からずれてぶれる。重心もボスの覆いなどが片寄っているとずれる。
## そこで羽根の先 (軸から一番遠い所) を使う: 同じ羽根が軸のまわりに等しく並ぶなら、羽根の先は
## 軸を中心とする 1 つの円の上にある。
## - 中心 = 羽根の先を軸の向きに見たときの、全部を囲む一番小さい円の中心
## - 向き = 羽根の先が並ぶ面に垂直 (斜めの軸もそのまま使える)
static func hub_axis(tris: PackedVector3Array) -> Array:
	var bb := AABB(tris[0], Vector3.ZERO) if tris.size() > 0 else AABB()
	for p in tris:
		bb = bb.expand(p)
	var c := bb.get_center()
	var ax := Vector3(0, 0, 1)
	var step := maxi(1, tris.size() / 20000)
	var cands := []
	for it in 3:
		# 軸の向きに見て、全部を囲む一番小さい円の中心 (羽根の先がこの円の上に並ぶ)
		var u := ax.cross(Vector3.UP if absf(ax.y) < 0.9 else Vector3.RIGHT).normalized()
		var v := ax.cross(u)
		var pts := PackedVector2Array()
		for k in range(0, tris.size(), step):
			var d := tris[k] - c
			pts.append(Vector2(d.dot(u), d.dot(v)))
		# 並びを混ぜる (Welzl の方法が速いのは順番がでたらめなとき)
		var rng := RandomNumberGenerator.new()
		rng.seed = 1
		for k in range(pts.size() - 1, 0, -1):
			var j := rng.randi_range(0, k)
			var tmp := pts[k]
			pts[k] = pts[j]
			pts[j] = tmp
		var o := _min_circle(pts)
		c += u * o.x + v * o.y
		var R := 0.0
		for q in pts:
			R = maxf(R, q.distance_to(o))
		if it == 0:
			cands.append([c, ax])
		if it == 2:
			break
		# 羽根の先 (半径の 85% より外) が並ぶ面に垂直な向きを軸にする。30° 以上傾くなら読み違いとみなす
		var tips := PackedVector3Array()
		var mean := Vector3.ZERO
		for k in range(0, tris.size(), step):
			var d := tris[k] - c
			if (d - ax * d.dot(ax)).length() > 0.85 * R:
				tips.append(tris[k])
				mean += tris[k]
		if tips.size() < 6:
			break
		mean /= float(tips.size())
		var m := [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
		for t in tips:
			var d := t - mean
			for r in 3:
				for q in 3:
					m[r][q] += d[r] * d[q]
		var ev := _eigen(m)
		var kmin := 0
		for k in 3:
			if ev[0][k] < ev[0][kmin]:
				kmin = k
		var nrm: Vector3 = ev[1][kmin]
		if nrm.z < 0.0:
			nrm = -nrm
		if nrm.z < 0.87:
			break
		ax = nrm.normalized()
		# 軸の向きの位置は羽根の先の中心にそろえる
		c += ax * (mean - c).dot(ax)
	if ax.z > 0.9999:
		return cands[0]
	# 前後まっすぐの軸と、傾けた軸のうち、羽根の数 (3〜5 枚) だけ回して形が重なる方
	cands.append([c, ax])
	var sub := PackedVector3Array()
	for k in range(0, tris.size(), maxi(1, tris.size() / 5000)):
		sub.append(tris[k])
	var best: Array = cands[0]
	var bs := INF
	for cd: Array in cands:
		var cc: Vector3 = cd[0]
		for n in [3, 4, 5]:
			var t := Transform3D(Basis(cd[1], TAU / n), Vector3.ZERO)
			var rr := Transform3D(Basis.IDENTITY, cc) * t * Transform3D(Basis.IDENTITY, -cc)
			var b0 := AABB(sub[0], Vector3.ZERO)
			var b1 := AABB(rr * sub[0], Vector3.ZERO)
			for q in sub:
				b0 = b0.expand(q)
				b1 = b1.expand(rr * q)
			var sc := b0.get_center().distance_to(b1.get_center()) + (b0.size - b1.size).length()
			if sc < bs:
				bs = sc
				best = cd
	return best


## 2 次元の点を全部囲む一番小さい円の中心 (Welzl の方法を繰り返しで)
static func _min_circle(p: PackedVector2Array) -> Vector2:
	var o := p[0]
	var r2 := 0.0
	for i in range(1, p.size()):
		if p[i].distance_squared_to(o) <= r2 * (1.0 + 1e-9):
			continue
		o = p[i]
		r2 = 0.0
		for j in i:
			if p[j].distance_squared_to(o) <= r2 * (1.0 + 1e-9):
				continue
			o = (p[i] + p[j]) * 0.5
			r2 = p[i].distance_squared_to(o)
			for k in j:
				if p[k].distance_squared_to(o) <= r2 * (1.0 + 1e-9):
					continue
				# 3 点を通る円
				var a := p[i]
				var b := p[j]
				var cc := p[k]
				var d := 2.0 * (a.x * (b.y - cc.y) + b.x * (cc.y - a.y) + cc.x * (a.y - b.y))
				if absf(d) < 1e-12:
					continue
				var a2 := a.length_squared()
				var b2 := b.length_squared()
				var c2 := cc.length_squared()
				o = Vector2((a2 * (b.y - cc.y) + b2 * (cc.y - a.y) + c2 * (a.y - b.y)) / d,
					(a2 * (cc.x - b.x) + b2 * (a.x - cc.x) + c2 * (b.x - a.x)) / d)
				r2 = a.distance_squared_to(o)
	return o


## 3×3 対称行列の [固有値, 固有ベクトル] (ヤコビ法)
static func _eigen(a: Array) -> Array:
	var v := [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]  # v[列][成分]
	for sweep in 20:
		var off := absf(a[0][1]) + absf(a[0][2]) + absf(a[1][2])
		if off < 1e-12 * (absf(a[0][0]) + absf(a[1][1]) + absf(a[2][2]) + 1e-30):
			break
		for pq in [[0, 1], [0, 2], [1, 2]]:
			var p: int = pq[0]
			var q: int = pq[1]
			if absf(a[p][q]) < 1e-30:
				continue
			var th := 0.5 * atan2(2.0 * a[p][q], a[q][q] - a[p][p])
			var cs := cos(th)
			var sn := sin(th)
			for k in 3:
				var akp: float = a[k][p]
				var akq: float = a[k][q]
				a[k][p] = cs * akp - sn * akq
				a[k][q] = sn * akp + cs * akq
			for k in 3:
				var apk: float = a[p][k]
				var aqk: float = a[q][k]
				a[p][k] = cs * apk - sn * aqk
				a[q][k] = sn * apk + cs * aqk
			for k in 3:
				var vkp: float = v[p][k]
				var vkq: float = v[q][k]
				v[p][k] = cs * vkp - sn * vkq
				v[q][k] = sn * vkp + cs * vkq
	return [[a[0][0], a[1][1], a[2][2]], [Vector3(v[0][0], v[0][1], v[0][2]), Vector3(v[1][0], v[1][1], v[1][2]), Vector3(v[2][0], v[2][1], v[2][2])]]


## rps = スクリューの回転 [回/秒] (負 = 後進)、rudder_rad = 舵角 (正 = 右へ曲がる = 舵の後縁が右舷へ)、
## paddle_tip = 外輪の水かきの速さ [m/s] (負 = 後進)。
## shafts: 軸ごとの出力の、rps・paddle_tip に対する割合 (部品の "shaft" 番目を使う。空なら全部同じ)
func update(delta: float, rps: float, rudder_rad: float, paddle_tip := 0.0, shafts := PackedFloat32Array()) -> void:
	if parts.is_empty():
		return
	var rudder_changed := absf(rudder_rad - _last_rudder) > 1e-4
	_last_rudder = rudder_rad
	for p: Dictionary in parts:
		var ang: float
		var k := shafts[p.shaft] if int(p.get("shaft", 0)) < shafts.size() else 1.0
		if p.kind == "prop":
			# 画面のコマ数より速く回すと止まって・逆に回って見えるので、毎秒 4 回転まで
			p.ang = fmod(float(p.ang) + clampf(rps * k, -4.0, 4.0) * TAU * delta, TAU)
			ang = float(p.ang) * float(p.dir)
		elif p.kind == "paddle":
			p.w = paddle_tip * k / maxf(float(p.radius), 0.1)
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
