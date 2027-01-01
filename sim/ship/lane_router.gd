class_name LaneRouter
extends RefCounted
## 自動航行の道順を、実在の航路 (OpenSeaMap の分離通航帯・推薦航路・航路筋・導線) に沿って決める。
## 航路の線を 400 m ごとの点に分けてつなぎ (分離通航帯は線の向きだけ)、近い航路どうしと、出発点・目的地を
## 海の上だけを通る線でつないで、一番短い道を探す (A*)。航路の上は少し短く数えるので、航路が使える所は航路を通る。
## 航路の外を通る線は、まっすぐ行くより長くなるなら使わない (航路が無ければ、まっすぐ向かう)。

const LANE_TYPES: Array[String] = ["separation_lane", "recommended_track", "fairway", "navigation_line"]
const STEP := 400.0
## 航路へ乗る・降りる・乗り換える線の長さの上限 [m]
const LINK := 15000.0
const JOIN := 2500.0
## 出発点・目的地から航路へつなぐ線の数の上限 (近い順に、海の上だけを通るもの)
const MAX_LINKS := 48
const LINKS_PER_LINE := 2
## 航路の端からほかの線へつなぐ数
const END_LINKS := 6
const END_FAR := 60000.0
## 航路の上・外の距離の重み
const ON_LANE := 0.75
## 航路の外は 1.5 倍に数える (航路があれば少し遠回りでも航路を通る。本物の船も航路に乗る)
const OFF_LANE := 1.5
## 目安の線 (港への道の推定) の重み。航路の外 (OFF_LANE) よりは少し安い
const GUESS_LANE := 1.0
## 細い川・運河を探す格子の大きさ [m]
const FINE_CELL := 30.0
## 航路筋とみなす幅 (片側) [m]
const CORRIDOR := 150.0
## 出発点・目的地のそばで浅瀬を見ない範囲 [m]
const END_FREE := 1500.0

var terrain: Object
## スエズ運河の近くの道探し (水域の地図に無い運河の水路を水として扱う)
var suez := false
## 水域の地図 (WaterMap)。あれば陸・水はこちらで調べる (地形が読み込まれていない遠くの川も分かる)
var water: WaterMap
var draft := 5.0
## パナマ運河を通る道を使うか (道を引く前に PanamaCanal.sync() しておく)
var canal := false

var _pts: PackedVector2Array = []
var _adj: Array = []         # 点ごとの [[行き先, 重み付きの長さ], ...]
var _grid := {}              # Vector2i(1 km) → [点]
var _grid_far := {}          # Vector2i(50 km) → [点] (遠くまで探すとき)
var _line: PackedInt32Array = []   # 点ごとの航路の番号
var _no_corr := false
var _is_net := {}            # 世界の航路網の点
var _net_seen := {}          # 陸・浅瀬にかからないか調べた網の線 (点の組)
var _ends: Array = []        # [出発点, 目的地]
var _corr := {}              # Vector2i(500 m) → [[a, b], ...] 航路筋の線分
var _nojoin: PackedByteArray = []  # 1 = 乗り換え線を作らない点 (世界の航路網)。2 = 川の中心線の点 (RIVER_JOIN までだけつなぐ)
## 川の中心線の点は数が多いので、乗り換え線はすぐそば (合流点・タイルの端で切れた線の続き) だけ
const RIVER_JOIN := 250.0
## 正なら plan の中の陸よけ探しを 1 フレームにこの時間 [マイクロ秒] ずつに分ける (await router.plan(...) で使う)。
## 何秒も画面を止めない (iPad で自動航行中に落ちることがあった)
var slice_us := -1
## 細い水門・水路を抜ける道を探している間 (岸・防波堤に近くても通す)
var tight := false
const TIGHT_CELL := 10.0
## 出発点・目的地が陸に見えるとき、水の点を探す半径 [m]
const WET_R := 600.0


## routes: Seamarks.all_marks()[1] と SeaRoutes.routes_for() を足したもの。from → to の道 (世界の x,z の点の列。最後が to)。航路を使わないなら [to]
func plan(routes: Array, from: Vector2, to: Vector2) -> PackedVector2Array:
	# 出発点・目的地が水域の地図で陸 (岸壁に着いている船・埠頭のきわ。地図は数十 m 粗い) なら、
	# 近くの水の上の点から道を探す (陸の点からはどの航路へも海の上でつながらず、まっすぐの線になっていた)
	var f2 := _wet(from)
	var t2 := _wet(to)
	var got: PackedVector2Array = await _plan(routes, f2, t2)
	if f2 != from:
		got.insert(0, f2)
	if t2 != to:
		if got.is_empty() or got[-1] != t2:
			got.append(t2)
		got.append(to)
	return got


## 水域の地図で陸の点 → WET_R 以内の一番近い水の点 (水なら・地図が無ければそのまま)
func _wet(p: Vector2) -> Vector2:
	if water == null or water.water_at(p) != 0:
		return p
	for k in range(1, int(WET_R / 20.0) + 1):
		var r := k * 20.0
		var best := Vector2.INF
		for i in 32:
			var q := p + Vector2.from_angle(TAU * i / 32.0) * r
			if water.water_at(q) == 1 and water.water_at(p.lerp(q, 1.0 + 30.0 / r)) == 1:
				if best == Vector2.INF:
					best = q
		if best != Vector2.INF:
			return p.lerp(best, 1.0 + 15.0 / r)
	return p


func _plan(routes: Array, from: Vector2, to: Vector2) -> PackedVector2Array:
	_ends = [from, to]
	await _build(routes)
	var n := _pts.size()
	var direct := from.distance_to(to)
	if n == 0 and water == null:
		return await avoid_land(from, PackedVector2Array([to]))
	var S := n
	var T := n + 1
	_pts.append(from)
	_pts.append(to)
	_line.append(-1)
	_line.append(-2)
	_nojoin.append(1)
	_nojoin.append(1)
	_adj.append([])
	_adj.append([])
	_link_end(S, from, true)
	_link_end(T, to, false)
	# まっすぐ。陸にかかるなら、水域の地図があれば川・水路をたどる道の長さで数える
	# (川の上流へ行くのに、わざわざ海へ出て航路を回らない)。地図が無ければ高く数え、選ばれたら後で陸をよける
	var water_path := PackedVector2Array()
	var dcost := direct * OFF_LANE
	if not _clear(from, to):
		dcost *= 2.0
		if water != null:
			# 比べるためだけなので軽く (見つからなければ航路を使う。区間ごとの陸よけは後で細かくやる)
			# 近くに航路が無い (川の奥どうしなど) ときだけ、見つかるまで探す。航路があれば 0.15 秒だけ探す
			var inland := _near(from, LINK).size() <= 0 or _near(to, LINK).size() <= 0
			water_path = await _detour_y(from, to, 300000, -1 if inland else 150000)
			if water_path.size() > 1:
				dcost = _length(from, water_path) * OFF_LANE
			else:
				dcost *= 4.0   # 水の上の道が見つからない: 陸を突っ切る線なので、川の線・航路を回る道を選ぶ
	_adj[S].append([T, dcost])
	var path := _astar(S, T)
	# 世界の航路網の線は河口や湾では大まかで、陸や干潟をまっすぐ横切ることがある (エルベ川・ヴェーザー川の河口)。
	# 選ばれた道の網の線だけを調べ、通れない線は高く数えて選び直す
	for _k in NET_TRIES:
		if not await _raise_net(path, from, to):
			break
		path = _astar(S, T)
	if path.size() == 2 and water_path.size() > 1:
		return water_path
	var out := PackedVector2Array()
	for i in path.slice(1):
		if out.is_empty() or out[-1].distance_to(_pts[i]) > 1.0:
			out.append(_pts[i])
	if out.is_empty():
		out.append(to)
	return await _unloop(from, await avoid_land(from, _simplify(out)))


## 行って戻る所 (川の中の島の裏の水路にある門まで入って引き返すなど) を、海の上をまっすぐ行けるなら省く。
## 鋭く折り返す点の前後で、まっすぐにすると一番短くなる 2 点を探す (LOOP_MAX より長い寄り道は触らない)
const LOOP_MAX := 12000.0
const LOOP_TRIES := 40
func _unloop(from: Vector2, path: PackedVector2Array) -> PackedVector2Array:
	var p := PackedVector2Array([from])
	p.append_array(path)
	var yt := Time.get_ticks_usec()
	var s := 1
	while s < p.size() - 1:
		if slice_us > 0 and Time.get_ticks_usec() - yt > slice_us:
			await (Engine.get_main_loop() as SceneTree).process_frame
			yt = Time.get_ticks_usec()
		if p[s].distance_to(from) > fix_within:
			break
		if (p[s] - p[s - 1]).normalized().dot((p[s + 1] - p[s]).normalized()) > -0.3:
			s += 1
			continue
		var cand := []       # [省ける長さ, i, j]
		var li := 0.0
		for i in range(s - 1, -1, -1):
			li += p[i].distance_to(p[i + 1])
			var l := li
			for j in range(s + 1, p.size()):
				l += p[j - 1].distance_to(p[j])
				if l > LOOP_MAX:
					break
				var save := l - p[i].distance_to(p[j])
				if save > 0.3 * l:
					cand.append([save, i, j])
			if li > LOOP_MAX:
				break
		cand.sort_custom(func(x, y): return x[0] > y[0])
		var cut := false
		cand.resize(mini(cand.size(), LOOP_TRIES))
		# 数十 m だけ後ろへ戻る小さなぎざぎざは、その点だけ省く
		cand.append([0.0, s - 1, s + 1])
		if s + 2 < p.size():
			cand.append([0.0, s - 1, s + 2])
		for c in cand:
			if _clear(p[c[1]], p[c[2]], 20.0):
				p = p.slice(0, c[1] + 1) + p.slice(c[2])
				s = maxi(1, c[1])
				cut = true
				break
		if not cut:
			s += 1
	return p.slice(1)


## 網の線を調べて選び直す回数の上限と、通れない線の重みの倍率
const NET_TRIES := 12
const NET_BAD := 6.0
## 遠い旅でも、目的地からこの距離 [m] までは網の線を調べる (大洋の途中は調べない)
const NET_NEAR_TO := 145000.0


## path の中の世界の航路網の線で、陸・浅瀬にかかるものを高くする。一つでもあれば true
func _raise_net(path: Array, from: Vector2, to: Vector2) -> bool:
	var bad := false
	var yt := Time.get_ticks_usec()
	for k in path.size() - 1:
		var a: int = path[k]
		var b: int = path[k + 1]
		if not _is_net.has(a) or not _is_net.has(b) or _net_seen.has(Vector2i(a, b)):
			continue
		var pa := _pts[a]
		var pb := _pts[b]
		var near := Geometry2D.get_closest_point_to_segment(from, pa, pb).distance_to(from) < fix_within \
			or Geometry2D.get_closest_point_to_segment(to, pa, pb).distance_to(to) < NET_NEAR_TO
		if not near:
			continue
		if slice_us > 0 and Time.get_ticks_usec() - yt > slice_us:
			await (Engine.get_main_loop() as SceneTree).process_frame
			yt = Time.get_ticks_usec()
		_net_seen[Vector2i(a, b)] = true
		_net_seen[Vector2i(b, a)] = true
		if _clear(pa, pb):
			continue
		bad = true
		for e in [[a, b], [b, a]]:
			for l in _adj[e[0]]:
				if l[0] == e[1]:
					l[1] *= NET_BAD
	return bad


## avoid_land で陸よけするのは出発点からこの距離 [m] までの区間だけ (遠洋の長い道は出港の所だけ先に直し、
## 先の区間は自動航行が近づいてから直す (_step_detour)。目的地の港の中は近づいてから引き直す)
var fix_within := INF


## 道の各区間が陸・浅瀬にかかっていたら、そこを海の上だけを通る道 (格子の A*) に置き換える
func avoid_land(from: Vector2, path: PackedVector2Array) -> PackedVector2Array:
	if (terrain == null and water == null) or path.is_empty():
		return path
	var out := PackedVector2Array()
	var a := from
	var prev := from      # a の一つ前の点
	var prev_n := 0       # prev まで来たときの out の長さ
	var a_n := 0          # a まで来たときの out の長さ
	for k in path.size():
		var b := path[k]
		if a.distance_to(from) > fix_within:
			out.append_array(path.slice(k))
			break
		if k < path.size() - 1 and _blocked(b):
			continue   # 陸の上の点 (航路の線が陸にかかっている所) は飛ばす
		if not _clear(a, b):
			var d: PackedVector2Array = await _detour_y(a, b)
			if d.size() <= 1 and a != from:
				# a から出られない (囲まれた池の中・堤防の上の航路の点だった)。a をやめて一つ前から行く
				var d2: PackedVector2Array = (await _detour_y(prev, b)) if not _clear(prev, b) else PackedVector2Array([b])
				if d2.size() > 1 or _clear(prev, b):
					out.resize(prev_n)
					a = prev
					d = d2
			if d.size() <= 1 and k < path.size() - 1:
				continue   # 行けない点は飛ばして次の点へ
			if d.size() > 1:
				out.append_array(d.slice(0, d.size() - 1))
		prev = a
		prev_n = a_n
		out.append(b)
		a = b
		a_n = out.size()
	return out


## a → b を海の上だけで行く道 (a は含まず b で終わる)。見つからなければ [b]。
## まず粗い格子で探し、見つからなければ (細い川・運河) 25 m の格子で探す
func detour(a: Vector2, b: Vector2, cap := 300000, budget_us := -1) -> PackedVector2Array:
	var d := Detour.new(self, a, b)
	d.fine_cap = cap
	if not d.step(budget_us):
		return PackedVector2Array([b])   # 時間内に見つからなかった
	return d.path


## detour と同じ。slice_us が正なら 1 フレームに slice_us ずつ探す (total_us を使い切ったら諦める)
func _detour_y(a: Vector2, b: Vector2, cap := 300000, total_us := -1) -> PackedVector2Array:
	if slice_us <= 0:
		return detour(a, b, cap, total_us)
	var d := Detour.new(self, a, b)
	d.fine_cap = cap
	var used := 0
	while not d.step(slice_us):
		used += slice_us
		if total_us >= 0 and used >= total_us:
			return PackedVector2Array([b])
		await (Engine.get_main_loop() as SceneTree).process_frame
	return d.path


## detour を少しずつ進める探し物 (1 回で終わらせると、出口の無い入り江や岸に着いた所では何秒も画面が止まる)。
## step(使ってよい時間 [マイクロ秒]) を true が返るまで呼ぶ。負なら最後まで。結果は path
class Detour:
	enum { SEARCH, SMOOTH, CHECK, DONE }
	const ENCLOSE_N := 3000
	## 川・細い水路の真ん中を通るよう、岸に近い升ほど高く数える (隣が陸 3 倍、2 升 2 倍 … 5 升より遠ければ 1 倍)
	const CLR_K := 4
	const CLR_W: Array[float] = [3.0, 2.0, 1.5, 1.2, 1.0]
	const NBS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	var path := PackedVector2Array()
	## 始めたときの原点 (Geo.epoch)。途中で原点が移ったらやり直す
	var epoch := Geo.epoch
	var _r: LaneRouter
	var _a: Vector2
	var _b: Vector2
	var _fine := false
	## 探す範囲の広さ (区間の長さの倍数)。範囲の縁に着いて見つからなければ広げて探し直す
	## (川を下って海を回り別の川を上る道は、区間のまわりの狭い範囲には収まらない)
	var _grow := 0.5
	var _edge := false
	var _found := false            # 粗い格子で道が見つかった
	var _tight := false            # 細い水門を抜ける道を探している
	var _mid := false              # 60 m の格子で探した
	const MID_CELL := 60.0
	var _long := PackedVector2Array()  # そのとき見つかっていた遠回りの道
	const TIGHT_D := 3000.0
	const TIGHT_CAP := 60000
	const TIGHT_DRAFT := 3.5      # 細い水門を抜けるのは小さな船だけ
	var _corr := {}                # 細かく探してよい粗い升 (空なら全部)
	var _ccs := 0.0
	var _corg := Vector2.ZERO
	var _stage := SEARCH
	# 区間の周りを _cs [m] の格子に分けた A*。升の番号 = y * _w + x。陸に近い升は高く数えて岸から離れた所を通る
	var _cs := 0.0
	var _hw := 1.0
	var _cap := 0
	## 細かい格子で探す升の数の上限
	var fine_cap := 300000
	var _w := 0
	var _h := 0
	var _org := Vector2.ZERO
	var _ca := Vector2i.ZERO
	var _cb := Vector2i.ZERO
	var _land := {}   # 升 → 陸か
	var _near := {}   # 升 → 隣に陸があるか
	var _cl := {}     # 升 → 陸までの升の数 (1 = 隣が陸 … CLR_K + 1 = 遠い)
	## 升が GRID_MAX 以下なら辞書の代わりに配列で覚える (速い)。_lg: 0 未調査 1 水 2 陸、_cg: 0 未調査 / _clr
	var _lg := PackedByteArray()
	var _cg := PackedByteArray()
	const GRID_MAX := 3000000
	## 近道を探す先は 60 升まで (長い道で全部の組を試すと何秒もかかった)
	const SMOOTH_WIN := 60
	var _g := {}
	var _came := {}
	var _open := []
	var _done := {}
	# 見通せる所まで飛ばして点を減らす / 道が陸を切っていないか調べる 途中
	var _pts := PackedVector2Array()
	var _i := 0
	var _j := 0

	func _init(r: LaneRouter, a: Vector2, b: Vector2) -> void:
		_r = r
		_a = a
		_b = b
		# 目的地 (または出発点) が囲まれた水 (堤防の内側の池など) なら、探す前にやめる (何十万升も調べて十秒以上かかった)
		if r.water != null:
			_start(FINE_CELL, 1.0, 0)
			if _closed_in(_cb, _ca) or _closed_in(_ca, _cb):
				path = PackedVector2Array([b])
				_stage = DONE
				return
		_start(clampf(a.distance_to(b) / 100.0, 60.0, 600.0), 1.5, 30000)

	func _start(cs: float, hw: float, cap: int) -> void:
		_cs = cs
		_hw = hw
		_cap = cap
		_edge = false
		var box := Rect2(_a, Vector2.ZERO).expand(_b).grow(maxf(2000.0, _a.distance_to(_b)) * _grow * 2.0)
		_w = ceili(box.size.x / cs) + 1
		_h = ceili(box.size.y / cs) + 1
		_org = box.position
		_ca = _cell(_a)
		_cb = _cell(_b)
		for d: Dictionary in [_land, _near, _cl, _came, _done]:
			d.clear()
		_lg = PackedByteArray()
		_cg = PackedByteArray()
		if _w * _h <= GRID_MAX:
			_lg.resize(_w * _h)
			_cg.resize(_w * _h)
		_g = {_ca.y * _w + _ca.x: 0.0}
		_open = [[Vector2(_ca).distance_to(_cb) * hw, _ca]]
		_stage = SEARCH

	## 升の代表点 (出発・目的の升は、その点そのもの。升の真ん中は堤防の向こうのことがある)
	func _at(c: Vector2i) -> Vector2:
		return _a if c == _ca else (_b if c == _cb else _org + Vector2(c) * _cs)

	func _cell(p: Vector2) -> Vector2i:
		return Vector2i(clampi(roundi((p.x - _org.x) / _cs), 0, _w - 1), clampi(roundi((p.y - _org.y) / _cs), 0, _h - 1))

	func _is_land(x: int, y: int) -> bool:
		var k := y * _w + x
		if not _lg.is_empty() and _lg[k] != 0:
			return _lg[k] == 2
		var v = null if not _lg.is_empty() else _land.get(k)
		if v == null:
			var c := Vector2i(x, y)
			var q := _org + Vector2(c) * _cs
			# 出発点・目的地のそば (100 m) は陸に見えても通す (岸壁に着けた船、水域の地図の粗さ)
			var free := maxf(1.5, 100.0 / _cs)
			v = c.distance_to(_ca) > free and c.distance_to(_cb) > free and \
				((not _corr.is_empty() and not _corr.has(Vector2i(((q - _corg) / _ccs).floor()))) \
				or (_r.water != null and _r.water.outside(q)) or _blocked_cell(q))
			if _lg.is_empty():
				_land[k] = v
			else:
				_lg[k] = 2 if v else 1
		return v

	## 升が通れないか。升の中の 5 点のどれかが水なら通れるとみなす (升より細い川が途切れないように。
	## 角を切った道は CHECK で見つかり、細かい格子でその道のまわりだけ探し直す)。細かい格子 (30 m) でも同じ
	## (山あいの細い川 (荒川の上流) が途切れ、区間ごとの陸よけが何十秒も探して諦めていた)。10 m の格子だけは厳しく
	func _blocked_cell(q: Vector2) -> bool:
		if not _r._blocked(q):
			return false
		if _tight:
			return true
		var h := _cs * 0.35
		for o: Vector2 in [Vector2(h, 0), Vector2(-h, 0), Vector2(0, h), Vector2(0, -h)]:
			if not _r._blocked(q + o):
				return false
		return true

	## 上下左右のどれかが陸か (格子の外は陸でないとみなす)
	func _is_near(x: int, y: int) -> bool:
		var k := y * _w + x
		var v = _near.get(k)
		if v == null:
			v = (x + 1 < _w and _is_land(x + 1, y)) or (x > 0 and _is_land(x - 1, y)) \
				or (y + 1 < _h and _is_land(x, y + 1)) or (y > 0 and _is_land(x, y - 1))
			_near[k] = v
		return v

	## 陸までの升の数 (1〜CLR_K + 1)。四角い輪を内側から調べる
	func _clr(x: int, y: int) -> int:
		var k := y * _w + x
		if not _cg.is_empty():
			if _cg[k] != 0:
				return _cg[k]
		else:
			var v = _cl.get(k)
			if v != null:
				return v
		# 8 方向にまっすぐ CLR_K 升まで見る (四角い輪を全部見るより速い。川の岸ならこれで十分)
		var d := CLR_K + 1
		for o in NBS:
			var cx := x
			var cy := y
			for r in range(1, d):
				cx += o.x
				cy += o.y
				if cx < 0 or cy < 0 or cx >= _w or cy >= _h:
					break
				if _is_land(cx, cy):
					d = r
					break
			if d == 1:
				break
		if _cg.is_empty():
			_cl[k] = d
		else:
			_cg[k] = d
		return d

	func step(budget: int) -> bool:
		var until := Time.get_ticks_usec() + budget
		while _stage != DONE:
			match _stage:
				SEARCH: _search()
				SMOOTH: _smooth()
				CHECK: _check()
			if budget >= 0 and Time.get_ticks_usec() > until:
				break
		return _stage == DONE

	## 升を一つ調べる
	func _search() -> void:
		if _open.is_empty() or _done.size() >= _cap:
			if _fine and not _corr.is_empty():
				_corr.clear()   # 粗い道のまわりに無ければ、範囲全部を探し直す
				_start(_cs, _hw, _cap)
				return
			if _open.is_empty() and _edge and _grow < 4.0 and not _tight:
				_grow *= 3.0
				_start(_cs, _hw, _cap)
				return
			_end_grid(PackedVector2Array([_b]))
			return
		var cur: Vector2i = LaneRouter._pop(_open)[1]
		var ck := cur.y * _w + cur.x
		if cur == _cb:
			var pts := PackedVector2Array([_b])
			var k: int = _came.get(ck, -1)
			while k >= 0 and _came.has(k):
				pts.append(_org + Vector2(k % _w, k / _w) * _cs)
				k = _came[k]
			pts.append(_a)
			pts.reverse()
			_pts = pts
			_found = true
			path = PackedVector2Array()
			_i = 0
			_j = mini(pts.size() - 1, SMOOTH_WIN)
			_stage = SMOOTH
			return
		if _done.has(ck):
			return
		_done[ck] = true
		var g0: float = _g[ck]
		for o in NBS:
			var x := cur.x + o.x
			var y := cur.y + o.y
			if x < 0 or y < 0 or x >= _w or y >= _h:
				_edge = true
				continue
			var nk := y * _w + x
			if _done.has(nk) or _is_land(x, y):
				continue
			# 斜めに進むときは角を切らない (両脇のどちらかが陸なら通れない)
			var diag := o.x != 0 and o.y != 0
			if diag and not _tight and (_is_land(x, cur.y) or _is_land(cur.x, y)):
				continue
			# 升の間に細い防波堤・堤防がある (升の真ん中だけ見ると飛び越してしまう)
			if _r.water != null and _r.water.wall_cross(_at(cur), _at(Vector2i(x, y))):
				continue
			# 陸の隣の升は 3 倍に数える (岸から一升は離す)
			var ng := g0 + (1.41421356 if diag else 1.0) * CLR_W[_clr(x, y) - 1]
			if ng < _g.get(nk, INF):
				_g[nk] = ng
				_came[nk] = ck
				var n := Vector2i(x, y)
				LaneRouter._push(_open, [ng + Vector2(n).distance_to(_cb) * _hw, n])

	## 見通せる所まで飛ばして点を減らす (1 組ずつ)
	func _smooth() -> void:
		if _j > _i + 1 and not (_keeps_off(_pts[_i], _pts[_j]) and _r._clear(_pts[_i], _pts[_j], minf(_cs * 0.4, 10.0))):
			_j -= 1
			return
		path.append(_pts[_j])
		_i = _j
		_j = mini(_pts.size() - 1, _i + SMOOTH_WIN)
		if _i >= _j:
			_end_grid(path)

	## a → b の近道が、両端より岸に寄らないか (曲がり角の内側の岸へ寄って、川の真ん中を外れないように)
	func _keeps_off(a: Vector2, b: Vector2) -> bool:
		var ca := _cell(a)
		var cb := _cell(b)
		var need := mini(_clr(ca.x, ca.y), _clr(cb.x, cb.y))
		var n := maxi(1, ceili(a.distance_to(b) / (_cs * 0.5)))
		for i in range(1, n):
			var c := _cell(a.lerp(b, float(i) / n))
			if _clr(c.x, c.y) < need:
				return false
		return true

	func _end_grid(d: PackedVector2Array) -> void:
		path = d
		if _tight:
			_r.tight = false
			# 細い水門を抜ける道が、遠回りより短ければそれを使う
			if d.size() > 1 and LaneRouter._length(_a, d) < LaneRouter._length(_a, _long):
				path = d
			else:
				path = _long
			_stage = DONE
		elif _fine or _cs <= FINE_CELL:
			_finish(d)
		elif d.size() > 1:
			_i = 0
			_stage = CHECK
		elif not _mid and _cs > MID_CELL * 1.5:
			# 粗い格子では川が途切れる: 60 m の格子で探す (30 m で範囲全部を探すと何万升も調べて何秒もかかった)
			_mid = true
			_start(MID_CELL, 2.0, fine_cap)
		else:
			_go_fine()

	## 見つかった道を川の真ん中へ寄せて終わる
	func _finish(d: PackedVector2Array) -> void:
		path = _r.center(_a, d) if d.size() > 1 else d
		# 近いのに大回り (または道が無い): 幅 10 m ほどの水門・水路を抜けられないか、細かい格子で近くだけ探す
		var direct := _a.distance_to(_b)
		if direct < TIGHT_D and _r.draft <= TIGHT_DRAFT and (d.size() <= 1 or LaneRouter._length(_a, path) > 2.5 * direct + 500.0):
			_tight = true
			_long = path
			_r.tight = true
			_corr.clear()
			_grow = 0.25
			_start(LaneRouter.TIGHT_CELL, 1.5, TIGHT_CAP)
			return
		_stage = DONE

	## 粗い格子の道が細い川の角を切っていないか (10 m ごと、1 区間ずつ)
	func _check() -> void:
		if _i >= path.size():
			_finish(path)
		elif _r._clear(_a if _i == 0 else path[_i - 1], path[_i], 10.0):
			_i += 1
		else:
			_go_fine()

	## 細かい格子は広い海で升が増えすぎないよう、目的地へ強く引っ張る (重み 2 の A*)
	func _go_fine() -> void:
		_fine = true
		# 粗い格子で道が見つかっていれば、その道のまわりだけを細かく探す (広い港では升を数十万も調べて何秒もかかった)
		_corr.clear()
		if _found and _pts.size() > 1:
			var r := maxi(2, ceili(300.0 / _cs))
			_ccs = _cs
			_corg = _org
			for i in _pts.size() - 1:
				var n := maxi(1, ceili(_pts[i].distance_to(_pts[i + 1]) / (_cs * 0.5)))
				for t in n + 1:
					var c := Vector2i(((_pts[i].lerp(_pts[i + 1], float(t) / n) - _org) / _cs).floor())
					for dx in range(-r, r + 1):
						for dy in range(-r, r + 1):
							_corr[Vector2i(c.x + dx, c.y + dy)] = true
		_start(FINE_CELL, 2.0, fine_cap)

	## c から水の升をたどって ENCLOSE_N 升より先へ広がらず、範囲の縁にも着かないか
	func _closed_in(c: Vector2i, other: Vector2i) -> bool:
		var seen := {c: true}
		var q: Array[Vector2i] = [c]
		var i := 0
		while i < q.size():
			if q.size() > ENCLOSE_N:
				return false
			var cur := q[i]
			i += 1
			for o in NBS:
				var n := cur + o
				if n.x < 0 or n.y < 0 or n.x >= _w or n.y >= _h:
					return false
				if seen.has(n) or _is_land(n.x, n.y):
					continue
				if _r.water != null and _r.water.wall_cross(_at(cur), _at(n)):
					continue
				if n == other:
					return false   # 両端が同じ水 (湖・川) の中
				seen[n] = true
				q.append(n)
		return true


## 川・細い水路では道を両岸の真ん中へ寄せる。道を 40 m ごとに区切り、道に直角に左右の岸までの距離を測って
## (CENTER_R 以内に両岸があれば川の中)、真ん中へずらす。そのあと川幅に応じた許しで点を減らす。広い海はそのまま
const CENTER_R := 300.0
func center(a: Vector2, path: PackedVector2Array) -> PackedVector2Array:
	if (terrain == null and water == null) or path.is_empty():
		return path
	var pts := PackedVector2Array([a])
	pts.append_array(path)
	var dense := PackedVector2Array()
	for i in pts.size() - 1:
		var n := maxi(1, ceili(pts[i].distance_to(pts[i + 1]) / 40.0))
		for t in n:
			dense.append(pts[i].lerp(pts[i + 1], float(t) / n))
	dense.append(pts[-1])
	if dense.size() > 3000:
		return path   # 長すぎる道 (大洋) は寄せない
	var m := dense.size()
	var off := PackedFloat32Array()
	off.resize(m)
	var tol := PackedFloat32Array()
	tol.resize(m)
	var nrm := PackedVector2Array()
	nrm.resize(m)
	for i in m:
		tol[i] = 40.0
		if i == 0 or i == m - 1:
			continue
		var dir := (dense[i + 1] - dense[i - 1]).normalized()
		nrm[i] = Vector2(-dir.y, dir.x)
		var dl := _bank(dense[i], nrm[i])
		var dr := _bank(dense[i], -nrm[i])
		if dl < CENTER_R and dr < CENTER_R and dl > 0.0 and dr > 0.0:
			off[i] = (dl - dr) * 0.5
			tol[i] = clampf((dl + dr) * 0.12, 6.0, 40.0)
	# ずらす量をならす (岸の小さな凸凹でじぐざぐにならないよう)
	var cen := dense.duplicate()
	for i in range(1, m - 1):
		var o := (off[maxi(i - 1, 1)] + 2.0 * off[i] + off[mini(i + 1, m - 2)]) * 0.25
		var q := dense[i] + nrm[i] * o
		if not _blocked(q):
			cen[i] = q
	# 点を減らす: i から先へ、間の点が許し (川幅の 12%) 以内に収まり、陸にかからない所まで飛ぶ
	var out := PackedVector2Array()
	var i := 0
	while i < m - 1:
		var j := mini(i + 60, m - 1)
		while j > i + 1:
			var ok := true
			for k in range(i + 1, j):
				var c := Geometry2D.get_closest_point_to_segment(cen[k], cen[i], cen[j])
				if c.distance_to(cen[k]) > tol[k]:
					ok = false
					break
			if ok and _clear(cen[i], cen[j], 10.0):
				break
			j -= 1
		out.append(cen[j])
		i = j
	out[-1] = pts[-1]
	return out


## p から dir の向きに岸 (陸・浅瀬) までの距離。CENTER_R より遠ければ CENTER_R
func _bank(p: Vector2, dir: Vector2) -> float:
	var d := 10.0
	while d < CENTER_R:
		if _blocked(p + dir * d):
			return d
		d += 10.0 if d < 60.0 else 20.0
	return CENTER_R


static func _length(a: Vector2, path: PackedVector2Array) -> float:
	var l := 0.0
	for b in path:
		l += a.distance_to(b)
		a = b
	return l


func _blocked(q: Vector2) -> bool:
	if canal and PanamaCanal.on_channel(q):
		return false   # 運河の航路・閘室
	if suez and SuezCanal.on_channel(q):
		return false   # スエズ運河 (地図の水域に運河の面が無い)
	# 細い防波堤 (水域の地図にも地形の格子にも入らない) のそばは通らない
	if water != null and water.wall_near(q, 0.3 if tight else 1.0):
		var far := true
		for e in _ends:
			far = far and q.distance_to(e) > 60.0
		if far:
			return true
	var shallow := false
	var wa := water.water_at(q) if water != null else -1
	if wa >= 0:
		if wa == 0:
			return true
		# 水域でも浅瀬 (海底の深さが喫水に足りない所) は通らない。陸の高さは見ない (川は標高が水面の高さのことがある)
		if terrain == null:
			return false
		if _flat(q):
			return _no_corr or not _in_corridor(q)
		var hb: float = terrain.height_at(Vector3(q.x, 0.0, q.y))
		shallow = not is_nan(hb) and hb <= -1.0 and -hb < draft * 1.2 + 1.0
	else:
		if terrain == null:
			return false
		var h: float = terrain.height_at(Vector3(q.x, 0.0, q.y))
		if is_nan(h):
			return false
		if h > 0.0:
			return true
		if _flat(q):
			return _no_corr or not _in_corridor(q)
		shallow = h <= -1.0 and -h < draft * 1.2 + 1.0
	# 航路筋 (ブイの門・航路の線のすぐそば) は浚渫して深さを保っている。水深のデータは粗く (100 m 前後の格子)
	# 幅 200 m ほどの浚渫した航路は浅く見えるので、そこは浅瀬とみなさない
	# 出発点・目的地のそば (END_FREE 以内) は浅く見えても通る (船は今そこに浮かんでいる / 岸壁の前は浚渫してある)
	if shallow:
		for e in _ends:
			if q.distance_to(e) < END_FREE:
				return false
	return shallow and (_no_corr or not _in_corridor(q))


## 沖の干潟・砂州 (潮が引くと干上がる所) か。岸から FLAT_SHORE 以内は、水深の粗い格子に陸が混ざって高く見えるだけの
## ことがあるので干潟とみなさない (港・川の中は岸の線に任せる)。出発点・目的地のそばも通す
const FLAT_SHORE := 300.0
func _flat(q: Vector2) -> bool:
	if not terrain.has_method("dries_at") or not terrain.dries_at(Vector3(q.x, 0.0, q.y)):
		return false
	for e in _ends:
		if q.distance_to(e) < END_FREE:
			return false
	for i in 8:
		var s := q + Vector2.from_angle(TAU * i / 8.0) * FLAT_SHORE
		var wa := water.water_at(s) if water != null else -1
		if wa == 0:
			return false
		if wa < 0:
			var h: float = terrain.height_at(Vector3(s.x, 0.0, s.y))
			if not is_nan(h) and h > 0.0:
				return false
	return true


## 航路筋 (航路の線・ブイの門をつなぐ線) から CORRIDOR [m] 以内か
func _in_corridor(q: Vector2) -> bool:
	var c := Vector2i(floori(q.x / 500.0), floori(q.y / 500.0))
	for x in range(c.x - 1, c.x + 2):
		for y in range(c.y - 1, c.y + 2):
			for sg in _corr.get(Vector2i(x, y), []):
				if Geometry2D.get_closest_point_to_segment(q, sg[0], sg[1]).distance_to(q) < CORRIDOR:
					return true
	return false


func _add_corridor(a: Vector2, b: Vector2) -> void:
	var l := a.distance_to(b)
	if l > 20000.0:
		return
	var seen := {}
	for i in ceili(l / 250.0) + 1:
		var q := a.lerp(b, minf(1.0, i * 250.0 / maxf(l, 1.0)))
		var c := Vector2i(floori(q.x / 500.0), floori(q.y / 500.0))
		if seen.has(c):
			continue
		seen[c] = true
		if not _corr.has(c):
			_corr[c] = []
		_corr[c].append([a, b])


## 出発点 (out) / 目的地を近くの航路の点とつなぐ。15 km 以内に無ければ (大洋の真ん中など)、もっと遠くまで探す
func _link_end(e: int, p: Vector2, out: bool) -> void:
	var n := _pts.size() - 2
	for r in [LINK, 100000.0, 400000.0]:
		var cnt := 0
		# 同じ線へは LINKS_PER_LINE 本まで (近くの 1 本の線の点ばかりにつながり、その先の航路 (浦賀水道の北航) へ
		# つながらず、航路を使わない直線が選ばれていた)
		var per := {}
		for i in _near(p, r, r > LINK).slice(0, 2000):
			if i >= n or cnt >= MAX_LINKS:
				continue
			if per.get(_line[i], 0) >= LINKS_PER_LINE:
				continue
			per[_line[i]] = per.get(_line[i], 0) + 1
			var clear := _clear(p, _pts[i])
			if r > LINK or clear:
				# 遠くの航路へ陸越しにつなぐ線は高く数える (川の奥から湾の航路の端へ陸越しに寄り道しない)
				var d := p.distance_to(_pts[i]) * OFF_LANE * (1.0 if clear else 2.0)
				if out:
					_adj[e].append([i, d])
				else:
					_adj[i].append([e, d])
				cnt += 1
		if cnt > 0:
			return


func _build(routes: Array) -> void:
	_pts = PackedVector2Array()
	_adj = []
	_grid = {}
	_grid_far = {}
	_line = PackedInt32Array()
	_nojoin = PackedByteArray()
	_corr = {}
	_is_net = {}
	_net_seen = {}
	var joints := {}
	var ends := PackedInt32Array()   # 航路・ブイの門の線の端の点
	var lane_ends := PackedInt32Array()   # そのうち航路 (ブイの門でない) の端
	var li := 0
	var yt := Time.get_ticks_usec()
	for r in routes:
		if slice_us > 0 and Time.get_ticks_usec() - yt > slice_us:
			await (Engine.get_main_loop() as SceneTree).process_frame
			yt = Time.get_ticks_usec()
		# builtin: SeaRoutes の航路 (端は同じ点どうしでつながる)。net: 世界の航路網 (どの点もつながり、乗り換え線は作らない)
		var builtin: bool = r.get("builtin", false)
		if not builtin and not (r.type in LANE_TYPES):
			continue
		var pts: PackedVector2Array = r.pts
		if pts.size() < 2 or (not builtin and pts[0].distance_to(pts[-1]) < 1.0):
			continue   # 閉じた線は航路の範囲 (面)
		var one_way: bool = r.get("one_way", r.type == "separation_lane")
		var net: bool = r.get("net", false)
		if r.type == "buoy_channel":
			# ブイの門どうしの線が陸・浅瀬 (航路筋の外) を横切るなら使わない (浅瀬の両側の門をつないでしまった線)
			_no_corr = true
			var ok := _clear(pts[0], pts[-1], 50.0)
			_no_corr = false
			if not ok:
				continue
		# 目安の線 (港への道の推定) は浚渫した航路筋でもなく、安くもしない (ブイの門や実在の航路を優先する)
		var guess: bool = r.get("guess", false)
		if (r.type in LANE_TYPES or r.type == "buoy_channel") and not guess:
			for k in pts.size() - 1:
				_add_corridor(pts[k], pts[k + 1])
		var step: float = r.get("step", STEP)
		var lw: float = r.get("w", ON_LANE)
		li += 1
		var first := _pts.size()
		var prev := -1
		for k in pts.size() - 1:
			var m := maxi(1, ceili(pts[k].distance_to(pts[k + 1]) / step))
			for j in m:
				var id: int
				if j == 0 and (net or (builtin and k == 0)):
					id = _joint(pts[k], li, joints, net)
				else:
					id = _add(pts[k].lerp(pts[k + 1], float(j) / m), li, net)
				if prev >= 0:
					_link(prev, id, one_way, GUESS_LANE if guess else lw)
				prev = id
		_link(prev, _joint(pts[-1], li, joints, net) if builtin else _add(pts[-1], li), one_way, GUESS_LANE if guess else lw)
		if r.type == "net":
			for k in range(first, _pts.size()):
				_is_net[k] = true
			for q: Vector2 in pts:
				_is_net[_joint(q, li, joints, net)] = true
		if r.type != "river" and not net and _pts.size() > first:
			ends.append(first)
			ends.append(_pts.size() - 1)
			if r.type != "buoy_channel":
				lane_ends.append(first)
				lane_ends.append(_pts.size() - 1)
		if r.type == "river":
			for k in range(first, _pts.size()):
				_nojoin[k] = 2
			for k in [_joint(pts[0], li, joints, net), _joint(pts[-1], li, joints, net)]:
				_nojoin[k] = 2
	# 近い航路どうしをつなぐ (乗り換え)
	var n := _pts.size()
	for i in n:
		if _nojoin[i] == 1:
			continue
		if slice_us > 0 and Time.get_ticks_usec() - yt > slice_us:
			await (Engine.get_main_loop() as SceneTree).process_frame
			yt = Time.get_ticks_usec()
		var cnt := 0
		for j in _near(_pts[i], RIVER_JOIN if _nojoin[i] == 2 else JOIN):
			if (_nojoin[i] == 2 or _nojoin[j] == 2) and _pts[i].distance_to(_pts[j]) > RIVER_JOIN:
				if _nojoin[i] == 2:
					break   # 近い順なので、この先はみな遠い
				continue
			if _nojoin[j] == 1 or _line[j] == _line[i] or _has_edge(i, j):
				continue
			if cnt >= 4:
				break
			if _clear(_pts[i], _pts[j], 60.0):
				_adj[i].append([j, _pts[i].distance_to(_pts[j]) * OFF_LANE * 1.02])
				cnt += 1

	# 航路の端から、ほかの航路・ブイの門へ、海の上を LINK まで (浦賀水道の北の端 → 横浜の港の航路のように、
	# 乗り換え (JOIN) より離れた線どうしがつながらず、航路を使わない直線が選ばれていた)
	for i in ends:
		if slice_us > 0 and Time.get_ticks_usec() - yt > slice_us:
			await (Engine.get_main_loop() as SceneTree).process_frame
			yt = Time.get_ticks_usec()
		var per := {}
		var cnt := 0
		for j in _near(_pts[i], LINK).slice(0, 96):
			if cnt >= END_LINKS:
				break
			if _nojoin[j] == 2 or _line[j] == _line[i] or per.has(_line[j]) or _has_edge(i, j):
				continue
			per[_line[j]] = true
			if _clear(_pts[i], _pts[j]):
				var d := _pts[i].distance_to(_pts[j]) * OFF_LANE * 1.02
				_adj[i].append([j, d])
				_adj[j].append([i, d])
				cnt += 1

	# 航路の端どうしは遠くても (END_FAR まで) 海の上でつなぐ (湾の真ん中のように航路の無い所をはさむ航路どうし)
	for i in lane_ends:
		if slice_us > 0 and Time.get_ticks_usec() - yt > slice_us:
			await (Engine.get_main_loop() as SceneTree).process_frame
			yt = Time.get_ticks_usec()
		var cand := []
		for j in lane_ends:
			var dj := _pts[i].distance_to(_pts[j])
			if _line[j] != _line[i] and dj > LINK and dj < END_FAR:
				cand.append([dj, j])
		cand.sort_custom(func(x, y): return x[0] < y[0])
		var cnt := 0
		for c in cand:
			if cnt >= 4:
				break
			var j: int = c[1]
			if not _has_edge(i, j) and _clear(_pts[i], _pts[j]):
				var d: float = c[0] * OFF_LANE * 1.02
				_adj[i].append([j, d])
				_adj[j].append([i, d])
				cnt += 1


## 同じ場所の点は一つにまとめる (航路どうしが端でつながる)
func _joint(p: Vector2, line: int, joints: Dictionary, nojoin: bool) -> int:
	var key := Vector2i(roundi(p.x), roundi(p.y))
	if joints.has(key):
		return joints[key]
	var id := _add(p, line, nojoin)
	joints[key] = id
	return id


func _add(p: Vector2, line := 0, nojoin := false) -> int:
	_pts.append(p)
	_line.append(line)
	_nojoin.append(1 if nojoin else 0)
	_adj.append([])
	var id := _pts.size() - 1
	var c := Vector2i(floori(p.x / 1000.0), floori(p.y / 1000.0))
	if not _grid.has(c):
		_grid[c] = []
	_grid[c].append(id)
	var cf := Vector2i(floori(p.x / 50000.0), floori(p.y / 50000.0))
	if not _grid_far.has(cf):
		_grid_far[cf] = []
	_grid_far[cf].append(id)
	return id


func _link(a: int, b: int, one_way: bool, w := ON_LANE) -> void:
	var d := _pts[a].distance_to(_pts[b]) * w
	_adj[a].append([b, d])
	if not one_way:
		_adj[b].append([a, d])


func _has_edge(a: int, b: int) -> bool:
	for e in _adj[a]:
		if e[0] == b:
			return true
	return false


func _near(p: Vector2, r: float, far := false) -> Array:
	var out := []
	var cs := 50000.0 if far else 1000.0
	var gr: Dictionary = _grid_far if far else _grid
	var c0 := Vector2i(floori((p.x - r) / cs), floori((p.y - r) / cs))
	var c1 := Vector2i(floori((p.x + r) / cs), floori((p.y + r) / cs))
	for x in range(c0.x, c1.x + 1):
		for y in range(c0.y, c1.y + 1):
			for i in gr.get(Vector2i(x, y), []):
				if _pts[i].distance_to(p) <= r:
					out.append(i)
	out.sort_custom(func(a, b): return _pts[a].distance_squared_to(p) < _pts[b].distance_squared_to(p))
	return out


## a から b まで陸・浅瀬にかからないか (20 m ごと、長い区間は粗く、多くて 400 点。高さの分からない所は海とみなす)
func _clear(a: Vector2, b: Vector2, step := 0.0) -> bool:
	if terrain == null and water == null:
		return true
	var l := a.distance_to(b)
	if step <= 0.0:
		step = clampf(l / 400.0, 20.0, 100.0)
	if water != null and water.wall_cross(a, b):
		return false
	var n := clampi(ceili(l / step), 1, 400)
	for i in range(1, n):
		if _blocked(a.lerp(b, float(i) / n)):
			return false
	return true


## 外から使う: a → b が陸・浅瀬にかからないか
func clear(a: Vector2, b: Vector2) -> bool:
	return _clear(a, b)


func _astar(s: int, t: int) -> Array:
	var goal := _pts[t]
	var g := {s: 0.0}
	var came := {}
	var open := [[_pts[s].distance_to(goal) * ON_LANE, s]]
	var done := {}
	while not open.is_empty():
		var cur: int = _pop(open)[1]
		if cur == t:
			break
		if done.has(cur):
			continue
		done[cur] = true
		for e in _adj[cur]:
			var nb: int = e[0]
			var ng: float = g[cur] + e[1]
			if ng < g.get(nb, INF):
				g[nb] = ng
				came[nb] = cur
				_push(open, [ng + _pts[nb].distance_to(goal) * ON_LANE, nb])
	if not came.has(t):
		return [s, t]
	var path := [t]
	while path[0] != s:
		path.push_front(came[path[0]])
	return path


## 二分ヒープ (値の小さい順)
static func _push(h: Array, e: Array) -> void:
	h.append(e)
	var i := h.size() - 1
	while i > 0:
		var p := (i - 1) / 2
		if h[p][0] <= h[i][0]:
			break
		var tmp = h[p]
		h[p] = h[i]
		h[i] = tmp
		i = p


static func _pop(h: Array) -> Array:
	var top: Array = h[0]
	var last: Array = h.pop_back()
	if h.is_empty():
		return top
	h[0] = last
	var i := 0
	while true:
		var l := 2 * i + 1
		var r := l + 1
		var m := i
		if l < h.size() and h[l][0] < h[m][0]:
			m = l
		if r < h.size() and h[r][0] < h[m][0]:
			m = r
		if m == i:
			break
		var tmp = h[m]
		h[m] = h[i]
		h[i] = tmp
		i = m
	return top


## ほぼ一直線に並ぶ点を間引く
static func _simplify(p: PackedVector2Array) -> PackedVector2Array:
	if p.size() < 3:
		return p
	var out := PackedVector2Array([p[0]])
	var last := 0
	for i in range(1, p.size() - 1):
		var a := out[-1]
		var d1 := (p[i] - a).normalized()
		var d2 := (p[i + 1] - p[i]).normalized()
		var keep := d1.dot(d2) < 0.995 or a.distance_to(p[i]) > 3000.0
		# 少しずつ曲がる線で、省いた点から外れていかないように (閘門の細い水路など)
		for k in range(last + 1, i + 1):
			if keep:
				break
			keep = Geometry2D.get_closest_point_to_segment(p[k], a, p[i + 1]).distance_to(p[k]) > 8.0
		if keep:
			out.append(p[i])
			last = i
	out.append(p[-1])
	return out
