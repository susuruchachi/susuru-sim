class_name SailRig
extends RefCounted
## 帆走: モデルの中の帆 (名前で見つける) が風を受けて船を押す力と、帆・ヤードの見た目の動き。
##
## 帆の種類は形で分ける。横帆 (左右に広い。ヤードごと縦の軸で回す) と、縦帆 (前後に広い。前の縁を軸に開く。
## 船首の三角帆、スパンカーやトライスルなど)。帆ごとに 面積・中心・軸 をモデルから測る。
##
## 力: 帆の場所での相対風 (高さによる風の強さ、船の速さ・回頭・横揺れの分を含む) と帆の面のなす角 α から
## 揚力係数 C_L と抗力係数 C_D を表で引く: F = ½ρV²S (C_D 風の向き + C_L 風に直角)。
## 表は古い布の帆の値の目安 (C_L は最大 1.1〜1.25)。船体・マスト・索具の風の抵抗 (WindLoad) を足した全体では、
## 揚抗比が 2 前後になる。横帆の船の風洞試験は 1.5〜1.75 (Palmer 2009 にあるゴーテボリ号・弁才船の値)。
## 風上の帆の陰に入った帆は弱くなる。帆を横から押す力は船を傾け、横流れは船体の力 (MMG) が受け止める。
## 横揺れすると帆が空気をかくので、揺れは自然に収まる。

const RHO := 1.225
const G := 9.81
## 0°, 10°, … 90° の C_L, C_D
const SQ_CL: PackedFloat32Array = [0.0, 0.45, 0.85, 1.08, 1.1, 0.98, 0.8, 0.55, 0.28, 0.0]
const SQ_CD: PackedFloat32Array = [0.12, 0.17, 0.30, 0.48, 0.70, 0.90, 1.05, 1.15, 1.20, 1.22]
const FA_CL: PackedFloat32Array = [0.0, 0.62, 1.05, 1.25, 1.2, 1.05, 0.85, 0.6, 0.3, 0.0]
const FA_CD: PackedFloat32Array = [0.07, 0.10, 0.20, 0.36, 0.60, 0.85, 1.0, 1.10, 1.17, 1.2]
## ヤードを回せる限り (横静索に当たる) と、縦帆を開ける限り [度]
const MAX_BRACE := 55.0
const MAX_SHEET := 75.0
## 帆の量の段: 0 = 全部たたむ 〜 4 = 全部張る
const LEVELS: PackedStringArray = ["全部たたむ", "嵐の帆だけ", "少なめ", "多め", "全部張る"]
## おまかせのとき、この風速 [ノット] (高さ 10 m、突風を均した値) を超えたら段 4, 3, 2, 1 の帆をしまう
const REEF_KN: PackedFloat32Array = [20.0, 27.0, 38.0, 56.0]

const WORDS := ["sail", "jib", "spanker", "genoa", "spinnaker", "voile", "segel", "帆", "セイル", "セール", "ジブ", "スパンカー"]
const NOT_WORDS := ["sailor", "cover", "locker", "mast", "帆柱", "帆船", "マスト", "カバー", "boom", "yard", "ヤード", "rope", "seam"]
const BASE_META := "sail_base"

enum Trim { AUTO, MANUAL, HEAVE_TO }

## 帆がある
var on := false
## 補助の機関を使う (スクリューのないモデルでは初めは使わない)
var engine := true
var trim := Trim.AUTO
## 係留中 / 自動操船の着岸・離岸中: 帆をたたむ。着岸の間は、帆だけの船も曳き船の代わりに機関で動かす
var moored := false
var berthing := false
## 帆の量 (LEVELS の段)。-1 = 風に合わせておまかせ
var level := -1
## 手で合わせる向き [度]。brace: ヤード (正 = 左舷の端が前へ、右舷から後ろへ)、sheet: 縦帆の開き (0 = 船の中心線)
var man_brace := 0.0
var man_sheet := 30.0

## 帆: {name, square, area, pos (中心), pivot, axis, belly, tier, group, furl (0 たたむ〜1 張る), ang, fill, nodes, quad}
var sails: Array = []
## マストごとのまとまり: {z, w (幅の平均), area, side (今どちらの舷で風を受けているか), k (陰の弱まり)}
var groups: Array = []
var area_total := 0.0

## 直近の結果: 船体中央まわりの [X, Y, N] と、水面からの高さを掛けた [Σ X·h, Σ Y·h]
var last := Vector3.ZERO
var last_h := Vector2.ZERO
## 真の風が吹いてくる方位 [度]、速さ [m/s]、見かけの風 (船首から右が正 [度]、[m/s])
var wind_from := 0.0
var wind_speed := 0.0
var app_deg := 0.0
var app_speed := 0.0
var auto_level := 4
## 今の舵 (-1〜1、正 = 右へ)。おまかせの帆の釣り合いに使う
var helm := 0.0
## 船尾寄りの帆を減らしている割合 (0〜1)
var ease := 0.0

var _len := 50.0
var _wl := 0.0
var _com := Vector3.ZERO
var _gm_moment := 0.0
var _avg := -1.0
var _weather := 0.0
var _t := 0.0
var _hold := 0
var _drawn := PackedFloat32Array()
static var _best := {}

# 間切り (風上へジグザグに進む) の状態
var _tack := 0.0
var _cross := 0.0
var _wear := false
var _turn_t := 0.0


# ---------------------------------------------------------------- 帆を見つける

static func is_sail_name(n: String) -> bool:
	var s := n.to_lower()
	for w: String in NOT_WORDS:
		if s.contains(w):
			return false
	for w: String in WORDS:
		if s.contains(w):
			return true
	return false


static func _is_sail(n: Node) -> bool:
	return n is MeshInstance3D and (n as MeshInstance3D).mesh != null and is_sail_name(String(n.name))


static func find_nodes(root: Node) -> Array:
	var out: Array = []
	_walk(root, func(n): return _is_sail(n), out)
	return out


static func _walk(n: Node, ok: Callable, out: Array) -> void:
	for c in n.get_children():
		if c is Node3D and ok.call(c):
			out.append(c)
		else:
			_walk(c, ok, out)


## 動かした帆・ヤードを、読み込んだときの向きへ戻す (形を測る前に)
static func restore(root: Node) -> void:
	if root == null:
		return
	for c in root.get_children():
		if c is Node3D and c.has_meta(BASE_META):
			(c as Node3D).transform = c.get_meta(BASE_META)
		restore(c)


func setup(ship: Node3D, visual: Node3D, length: float, waterline: float, has_prop: bool, cfg: Dictionary) -> void:
	sails.clear()
	groups.clear()
	on = false
	_len = length
	_wl = waterline
	restore(visual)
	for n: Node3D in find_nodes(visual):
		var s := _measure(ship, n)
		if not s.is_empty():
			sails.append(s)
	on = not sails.is_empty()
	engine = true
	if not on:
		return
	engine = bool(cfg.get("engine", has_prop))
	level = clampi(int(cfg.get("level", -1)), -1, 4)
	_match_yards(ship, visual)
	_make_groups()
	_make_tiers()
	area_total = 0.0
	for s: Dictionary in sails:
		area_total += s.area
	if _best.is_empty():
		_make_best()


func _measure(ship: Node3D, n: Node3D) -> Dictionary:
	var m := ShipAppendages.rel_xf(n.get_parent(), ship)
	var tris := (m * n.transform) * ModelLoader.collect_triangles(n)
	if tris.size() < 3:
		return {}
	var bb := AABB(tris[0], Vector3.ZERO)
	var mx := 0.0
	for p in tris:
		bb = bb.expand(p)
		mx += p.x
	mx /= tris.size()
	# 船体まで 1 つになったモデルや、水面より下の物は帆ではない
	if bb.position.y < _wl or bb.size.z > 0.6 * _len or bb.size.y < 0.02 * _len:
		return {}
	var square := bb.size.x > bb.size.z
	var ax := 0 if square else 2
	var sh := WindLoad._shadow(tris, ax, bb.position[ax], bb.end[ax], 40, bb.position.y, bb.end.y, 40)
	if sh[0] <= 0.0:
		return {}
	var s := {"name": String(n.name), "square": square, "area": sh[0], "tier": 1, "group": 0, "furl": 1.0,
		"ang": 0.0, "fill": 1.0, "nodes": [], "quad": true, "axis": Vector3.UP, "belly": 1.0,
		"w": bb.size.x if square else bb.size.z}
	var c := bb.get_center()
	if square:
		s.pos = Vector3(sh[1], sh[2], c.z)
		# 上の縁 (ヤードに結んである所) を軸にする
		var z := 0.0
		var k := 0
		for p in tris:
			if p.y > bb.end.y - 0.04 * bb.size.y:
				z += p.z
				k += 1
		s.pivot = Vector3(c.x, bb.end.y, z / k)
		s.belly = -1.0 if c.z > s.pivot.z else 1.0
	else:
		s.pos = Vector3(0.0, sh[2], sh[1])
		s.belly = signf(mx) if absf(mx) > 1.0e-3 else 1.0
		s.quad = sh[0] > 0.54 * bb.size.y * bb.size.z
		# 前の縁: 前の端に沿って高さがあればマストに沿った縁、なければ支索に沿った斜めの縁 (いちばん前の点から上の点へ)
		var lo := Vector3(0, INF, 0)
		var hi := Vector3(0, -INF, 0)
		for p in tris:
			if p.z < bb.position.z + 0.14 * bb.size.z:
				if p.y < lo.y:
					lo = p
				if p.y > hi.y:
					hi = p
		if hi.y - lo.y < 0.35 * bb.size.y:
			for p in tris:
				if p.z <= bb.position.z + 1.0e-4:
					lo = p
				if p.y >= bb.end.y - 1.0e-4:
					hi = p
		lo.x = 0.0
		hi.x = 0.0
		s.pivot = lo
		s.axis = (hi - lo).normalized()
	_add_node(s, n, m)
	return s


func _add_node(s: Dictionary, n: Node3D, m: Transform3D, sail := true) -> void:
	n.set_meta(BASE_META, n.transform)
	s.nodes.append({"node": n, "m": m * n.transform, "minv": m.affine_inverse(), "sail": sail})


## 名前から種類の言葉を 1 つだけ除く (Sail_Main_Topsail → _main_topsail)
static func _key(n: String, word: String) -> String:
	var l := n.to_lower()
	var i := l.find(word)
	return l if i < 0 else l.erase(i, word.length())


## ヤードを、名前の合う横帆 (Yard_Main_Course と Sail_Main_Course) と一緒に回す。帆の無いヤードは近くのマストに合わせる
func _match_yards(ship: Node3D, visual: Node3D) -> void:
	var yards: Array = []
	_walk(visual, func(n):
		var l := String(n.name).to_lower()
		return l.contains("yard") or l.contains("ヤード") or l.contains("帆桁"), yards)
	for y: Node3D in yards:
		var m := ShipAppendages.rel_xf(y.get_parent(), ship)
		var tris := (m * y.transform) * ModelLoader.collect_triangles(y)
		if tris.is_empty():
			continue
		var bb := AABB(tris[0], Vector3.ZERO)
		for p in tris:
			bb = bb.expand(p)
		if bb.size.x < 2.0 * maxf(bb.size.z, bb.size.y):
			continue
		var c := bb.get_center()
		var best: Dictionary = {}
		var key := _key(String(y.name), "yard")
		var near := 0.1 * _len
		for s: Dictionary in sails:
			if not s.square or s.has("bare"):
				continue
			if _key(s.name, "sail") == key:
				best = s
				near = 0.0
				break
		if best.is_empty():
			# 帆の無いヤード: 面積 0 の帆として、同じマストの帆と同じ向きに回す
			for s: Dictionary in sails:
				if s.square and absf(s.pos.z - c.z) < near:
					near = absf(s.pos.z - c.z)
					best = s
			if best.is_empty():
				continue
			best = {"name": String(y.name), "square": true, "area": 0.0, "pos": c, "pivot": c, "axis": Vector3.UP, "belly": 1.0,
				"tier": 0, "group": 0, "furl": 1.0, "ang": 0.0, "fill": 1.0, "nodes": [], "quad": true, "w": 0.0, "bare": true}
			sails.append(best)
		else:
			best.pivot = Vector3(c.x, best.pivot.y, c.z)
		_add_node(best, y, m, false)


## 前後の位置が近い帆をマストごとにまとめる
func _make_groups() -> void:
	sails.sort_custom(func(a, b): return a.pos.z < b.pos.z)
	for sq in [true, false]:
		var z := -INF
		for s: Dictionary in sails:
			if s.square != sq:
				continue
			if s.pos.z - z > 0.06 * _len:
				groups.append({"z": s.pos.z, "w": 0.0, "area": 0.0, "square": sq, "side": 0.0, "k": 1.0})
				z = s.pos.z
			s.group = groups.size() - 1
			var g: Dictionary = groups[-1]
			g.w = maxf(g.w, s.w)
			g.area += s.area


## 風が強くなるとしまう順。横帆は 1 トップスル、2 コース、3 トゲルン、4 ロイヤル。縦帆は低いものほど最後まで残す
func _make_tiers() -> void:
	var top := 0.0
	for s: Dictionary in sails:
		top = maxf(top, s.pos.y - _wl)
	for g in groups.size():
		var list: Array = sails.filter(func(s): return s.square and s.group == g and not s.has("bare"))
		list.sort_custom(func(a, b): return a.pos.y < b.pos.y)
		for i in list.size():
			var n := String(list[i].name).to_lower()
			if n.contains("royal") or n.contains("skysail"):
				list[i].tier = 4
			elif n.contains("gallant"):
				list[i].tier = 3
			elif n.contains("topsail"):
				list[i].tier = 1
			elif n.contains("course"):
				list[i].tier = 2
			else:
				list[i].tier = 1 if list.size() == 1 else [2, 1, 3, 4][mini(i, 3)]
	# 縦帆は、減らしても前後の釣り合いが崩れない (風上へ切り上がらない) ように、船尾のものを早めに、
	# 船首の低い三角帆を最後までしまわない
	var fore := INF
	for g: Dictionary in groups:
		if g.square:
			fore = minf(fore, g.z)
	var heads: Array = []
	var aft := {}
	for s: Dictionary in sails:
		if s.square:
			continue
		var h: float = (s.pos.y - _wl) / top
		s.tier = 2 if h < 0.45 else (3 if h < 0.7 else 4)
		if s.pos.z < minf(fore, -0.2 * _len) and not s.quad:
			heads.append(s)
		if aft.is_empty() or s.pos.z > aft.pos.z:
			aft = s
	if not aft.is_empty() and aft.pos.z > 0.25 * _len and aft.tier < 3:
		aft.tier = 3
	heads.sort_custom(func(a, b): return a.pos.y < b.pos.y)
	for i in heads.size():
		heads[i].tier = 1 if i == 0 else (3 if i == heads.size() - 1 and i > 1 else 2)


# ---------------------------------------------------------------- 力

static func _look(t: PackedFloat32Array, a: float) -> float:
	var x := clampf(a / 10.0, 0.0, 9.0)
	var i := mini(int(x), 8)
	return lerpf(t[i], t[i + 1], x - i)


## 面の向き n (前後, 左右) の帆が、流れ (ax, ay) から受ける力の 1/(½ρS)
static func _push(square: bool, nx: float, ny: float, ax: float, ay: float) -> Vector2:
	var v := sqrt(ax * ax + ay * ay)
	if v < 1.0e-3:
		return Vector2.ZERO
	var hx := ax / v
	var hy := ay / v
	var an := nx * hx + ny * hy
	if an < 0.0:
		nx = -nx
		ny = -ny
		an = -an
	var al := rad_to_deg(asin(minf(an, 1.0)))
	var cl := _look(SQ_CL if square else FA_CL, al)
	var cd := _look(SQ_CD if square else FA_CD, al)
	# 風に直角で、帆の面が向いている側
	var lx := nx - hx * an
	var ly := ny - hy * an
	var ll := sqrt(lx * lx + ly * ly)
	if ll > 1.0e-6:
		cl /= ll
	return Vector2(cd * hx + cl * lx, cd * hy + cl * ly) * v * v


## 帆の面の向き。横帆は brace [度]、縦帆は右舷へ開いた角 [度]
static func _normal(square: bool, deg: float) -> Vector2:
	var a := deg_to_rad(deg)
	return Vector2(cos(a), -sin(a)) if square else Vector2(sin(a), cos(a))


## 見かけの風の角 (船首から 0〜180°、左舷から) ごとに、いちばん前へ進める向きを一度だけ調べておく。
## "back" = いちばん後ろへ押す向き (裏帆)
static func _make_best() -> void:
	for key: String in ["square", "fore", "back"]:
		var out := PackedFloat32Array()
		for i in 37:
			var th := deg_to_rad(5.0 * i)
			# 左舷から吹く風: 空気は後ろ・右へ流れる
			var ax := -cos(th)
			var ay := sin(th)
			var best := -INF
			var pick := 0.0
			var hi := MAX_SHEET if key == "fore" else MAX_BRACE
			var d := 3.0 if key == "fore" else -hi
			while d <= hi + 0.01:
				var n := _normal(key != "fore", d)
				var f := _push(key != "fore", n.x, n.y, ax, ay)
				var e := (-f.x if key == "back" else f.x) - 0.08 * absf(f.y)
				if e > best:
					best = e
					pick = d
				d += 2.5
			out.append(pick)
		_best[key] = out


static func best_angle(key: String, deg: float) -> float:
	var t: PackedFloat32Array = _best[key]
	var x := clampf(absf(deg) / 5.0, 0.0, 36.0)
	var i := mini(int(x), 35)
	return lerpf(t[i], t[i + 1], x - i)


## 帆とヤードを人が動かす。見かけの風は前の刻みの値
func _handle(dt: float) -> void:
	var kn := wind_speed * 1.943844
	_avg = kn if _avg < 0.0 else lerpf(_avg, kn, 1.0 - exp(-dt / 20.0))
	var want := 4
	for i in 4:
		# しまった帆は、風が 15% 弱まるまで張り直さない
		if _avg > REEF_KN[i] * (0.85 if auto_level < 4 - i else 1.0):
			want = 3 - i
	auto_level = want
	var lv := 0 if struck() else (auto_level if level < 0 else level)
	var ang := app_deg
	# 風が右舷から = +1, 左舷から = -1
	var now := 1.0 if ang >= 0.0 else -1.0
	var first := -1
	var mid := -1
	var nsq := 0
	for g in groups.size():
		if groups[g].square:
			nsq += 1
			if first < 0:
				first = g
	if nsq > 1:
		mid = first + nsq / 2
	for g in groups.size():
		var d: Dictionary = groups[g]
		if d.side == 0.0:
			d.side = now
		elif d.side != now:
			# 前のマストの横帆は、船首が風を越えてもしばらく裏帆のままにして、船首を押し回す
			if absf(ang) > (28.0 if g == first and nsq > 1 and trim == Trim.AUTO else 4.0) and absf(ang) < 176.0:
				d.side = now
	# 船首が風上へ切り上がるのを舵で押さえ続けているなら、船尾寄りの帆を減らして釣り合わせる
	_weather = lerpf(_weather, -helm * now, 1.0 - exp(-dt / 8.0))
	if trim == Trim.AUTO and level < 0:
		ease = clampf(ease + (dt / 40.0 if _weather > 0.25 else (-dt / 90.0 if _weather < 0.08 else 0.0)), 0.0, 1.0)
	else:
		ease = 0.0
	# 大きな船ほどゆっくり [度/秒]
	var rate := clampf(36.0 / sqrt(_len), 3.0, 30.0)
	for s: Dictionary in sails:
		var side: float = groups[s.group].side
		var a: float
		if s.square:
			a = man_brace if trim == Trim.MANUAL \
				else best_angle("back" if trim == Trim.HEAVE_TO and (s.group == mid or nsq == 1) else "square", ang) * -side
		else:
			a = (man_sheet if trim == Trim.MANUAL else best_angle("fore", ang)) * -side
		s.ang = move_toward(s.ang, a, rate * dt * (1.0 if s.square else 2.5))
		if not s.has("bare"):
			var full := 1.0 - ease * clampf((s.pos.z / _len + 0.05) / 0.3, 0.0, 1.0)
			s.furl = move_toward(s.furl, full if s.tier <= lv else 0.0, dt / 10.0)


## u, v, r: 船体中央の前後・横の速さと右回頭 [m/s, rad/s]、p: 横揺れの速さ (右へ傾く向きが正)、heel: 右への傾き [rad]。
## wind = 風の速度 (世界)。結果は last, last_h。戻り値は last
func step(dt: float, wind: Vector3, fwd: Vector3, right: Vector3, u: float, v: float, r: float, p: float, heel: float) -> Vector3:
	var wx := wind.dot(fwd)
	var wy := wind.dot(right)
	_t += dt
	wind_speed = Vector2(wind.x, wind.z).length()
	wind_from = fposmod(rad_to_deg(atan2(-wind.x, wind.z)), 360.0)
	var gx := wx - u
	var gy := wy - v
	app_speed = sqrt(gx * gx + gy * gy)
	app_deg = rad_to_deg(atan2(-gy, -gx))
	_handle(dt)
	# 力は 1 秒に 30 回ほどで足りる
	_hold -= 1
	if _hold > 0:
		return last
	_hold = maxi(int(1.0 / (30.0 * maxf(dt, 1.0e-4))), 1)
	_shade(gx, gy)
	var ch := cos(heel)
	var sh := sin(heel)
	var X := 0.0
	var Y := 0.0
	var N := 0.0
	var hx := 0.0
	var hy := 0.0
	for s: Dictionary in sails:
		if s.area <= 0.0 or s.furl <= 0.01:
			continue
		var pos: Vector3 = s.pos
		var h: float = pos.y - _wl
		var x := -pos.z
		var e := pow(clampf(h, 2.0, 80.0) * 0.1, 0.13)   # 高いほど風が強い
		var ax := wx * e - u
		var ay := (wy * e - v - r * x - p * h) * ch
		var a: float = s.ang
		var ar := deg_to_rad(a)
		var nx := cos(ar) if s.square else sin(ar)
		var ny := -sin(ar) if s.square else cos(ar)
		# 帆のふくらみ (見た目): 面の表から吹けば +1、裏からなら -1、風に沿うとしぼんではためく
		var q := (nx * ax + ny * ay) / maxf(sqrt(ax * ax + ay * ay), 0.5)
		s.want = clampf(q * 5.0, -1.0, 1.0)
		var f: Vector2 = _push(s.square, nx, ny, ax, ay) * (0.5 * RHO * s.area * s.furl * groups[s.group].k)
		f.y *= ch
		X += f.x
		Y += f.y
		# 傾くと帆の中心が風下へ出て、前へ押す力が船首を風上へ向ける
		N += x * f.y - f.x * (h * sh)
		hx += f.x * h * ch
		hy += f.y * h * ch
	last = Vector3(X, Y, N)
	last_h = Vector2(hx, hy)
	return last


## 風上のマストの帆の陰に入る割合
func _shade(ax: float, ay: float) -> void:
	var v := sqrt(ax * ax + ay * ay)
	if v < 0.1:
		return
	var set_a := PackedFloat32Array()
	set_a.resize(groups.size())
	for s: Dictionary in sails:
		set_a[s.group] += s.area * s.furl
	for i in groups.size():
		var g: Dictionary = groups[i]
		var k := 1.0
		for j in groups.size():
			if j == i or set_a[j] <= 0.0:
				continue
			var o: Dictionary = groups[j]
			var d: float = o.z - g.z   # 相手から自分へ: 前向きの距離
			if d * ax / v <= 0.01 * _len:
				continue
			var off := absf(d * ay / v)
			k *= 1.0 - 0.4 * maxf(1.0 - off / maxf(0.9 * 0.5 * (o.w + g.w), 0.1), 0.0) * minf(set_a[j] / maxf(g.area, 1.0), 1.0)
		g.k = k


## 重さと復原力から、帆が船を傾ける角 [rad] (時間の早送り中の見た目用。右が正)
func heel_for(mass: float, gm: float) -> float:
	return clampf(last_h.y / maxf(mass * G * maxf(gm, 0.1), 1.0), -0.5, 0.5)


## 張っている帆の面積 [m²]
func area_set() -> float:
	var a := 0.0
	for s: Dictionary in sails:
		a += s.area * s.furl
	return a


func sail_only() -> bool:
	return on and not engine and not berthing


func struck() -> bool:
	return moored or berthing


# ---------------------------------------------------------------- 見た目

func draw(dt: float) -> void:
	if not on:
		return
	if _drawn.size() != sails.size():
		_drawn.resize(sails.size())
		_drawn.fill(INF)
	for i in sails.size():
		var s: Dictionary = sails[i]
		var fill: float = lerpf(s.fill, s.get("want", 0.0), 1.0 - exp(-dt / 0.5))
		s.fill = fill
		var f: float = fill
		if absf(fill) < 0.5 and app_speed > 1.5 and s.furl > 0.5:
			f += (0.5 - absf(fill)) * 0.5 * sin(_t * 7.0 + i * 1.7)   # はためき
		if absf(f) < 0.04:
			f = 0.04 if f >= 0.0 else -0.04
		var key: float = s.ang + 200.0 * f + 5000.0 * s.furl
		if absf(key - _drawn[i]) < 0.15:
			continue
		_drawn[i] = key
		var pv: Vector3 = s.pivot
		var rot := Basis(s.axis, deg_to_rad(s.ang))
		var k := maxf(s.furl, 0.05)
		var b: Basis
		if s.square:
			b = Basis.from_scale(Vector3(1.0, k, f * s.belly * maxf(s.furl, 0.15)))
		else:
			# 四角い縦帆はマストへ絞り、三角帆は前の縁に沿って下ろす
			var d := Vector3.BACK if s.quad else s.axis as Vector3
			var c := (k - 1.0) * d
			b = Basis(Vector3.RIGHT + c * d.x, Vector3.UP + c * d.y, Vector3.BACK + c * d.z)
			b = Basis.from_scale(Vector3(signf(s.ang) * absf(f) * s.belly * maxf(s.furl, 0.15), 1.0, 1.0)) * b
		var tb := Transform3D(rot * b, pv) * Transform3D(Basis.IDENTITY, -pv)
		var ty := Transform3D(rot, pv) * Transform3D(Basis.IDENTITY, -pv)
		for n: Dictionary in s.nodes:
			if is_instance_valid(n.node):
				(n.node as Node3D).transform = (n.minv as Transform3D) * (tb if n.sail else ty) * (n.m as Transform3D)


# ---------------------------------------------------------------- 風上へ間切る

## 風上へ向けて進めるいちばん小さい角 [度] (横帆の船は約 6 点 = 67°、縦帆の船は 50°)
func no_go() -> float:
	var sq := 0.0
	for s: Dictionary in sails:
		if s.square:
			sq += s.area
	return lerpf(50.0, 68.0, clampf(sq / maxf(area_total, 1.0) * 1.6, 0.0, 1.0))


## 自動操船の針路 want を、帆で進める針路に直す。風上ならジグザグに進む。
## 船首を風上に通して回れない (遅い) ときは、風下へ大きく回る
func course_for(want: float, hdg: float, speed: float, dt: float) -> float:
	var ng := no_go()
	var rel := wrapf(want - wind_from, -180.0, 180.0)
	if wind_speed < 0.5 or absf(rel) >= ng:
		_tack = 0.0
		_wear = false
		return want
	var h := wrapf(hdg - wind_from, -180.0, 180.0)
	if _tack == 0.0:
		_tack = 1.0 if (h if absf(h) < 120.0 else rel) >= 0.0 else -1.0
		_cross = 0.0
		_turn_t = 0.0
	var on_leg := h * _tack > ng - 12.0
	if on_leg:
		_wear = false
		_turn_t = 0.0
		# 本来の針路から横へ離れた距離
		_cross += speed * sin(deg_to_rad(wrapf(hdg - want, -180.0, 180.0))) * dt
		if _cross * _tack > maxf(12.0 * _len, 600.0):
			_tack = -_tack
			_wear = speed < 2.0
	elif h * _tack < 0.0:
		_turn_t += dt
		if _turn_t > 20.0 and speed < 0.6:
			_wear = true
	if _wear:
		# 風下側へ回る: 船首を風から遠ざける向きへ回し続け、真後ろの風を越えたら次の開きへ
		if h * _tack < 0.0:
			return hdg + 80.0 * signf(h)
	return wind_from + _tack * ng


func tacking() -> bool:
	return _tack != 0.0
