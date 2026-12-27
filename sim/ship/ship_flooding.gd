class_name ShipFlooding
extends RefCounted
## 船体の損傷と浸水。船内を横隔壁 (希望すれば舷側の区画も) で水密区画に分け、破孔ごとに
##   Q = C_d A √(2 g Δh)   (Δh = 穴の所での外の水面と中の水面の差。C_d = 0.6)
## で水を出し入れする (中の水面が高ければ外へ流れ出る)。入った水は、傾いた船の中でいつも水平になるように
## 各区画の水の形と重心を求め、その重さを船に掛ける (加重法)。これだけで、沈下・トリム・横傾斜・
## 自由水による復原力の減少・転覆・沈没が、浮力の計算 (HullHydrodynamics) との釣り合いから自然に出る。
## - 隔壁の上端を水が越えると隣の区画へ流れる (タイタニックの沈み方)。水密扉が開いていれば扉からも
## - 壊れた船の甲板が水につかると、ハッチ・通風筒から水が入る
## - 排水ポンプ: SOLAS のビルジ管の径 d = 25 + 1.68√(L(B+D)) [mm]、管内 2 m/s
## 無傷のあいだは何も計算しない。区画の形も、初めて壊れたときに作る。

signal breached(info: Dictionary)      ## 穴があいた {pos, normal, size, kind} (船の座標)
signal message(text: String)
signal sank
signal repaired

const G := 9.81
const RHO := 1025.0
const CD := 0.6
## 浸水率: 区画のうち水が入れる割合 (機械や積荷の分を除く。機関室 0.85・空の区画 0.95)
const PERMEABILITY := 0.88
const LEVELS := 8
const COLUMNS := 6
const MAX_HOLES := 40
## 水の出入りを計算する組の数 (1 ステップに 1 組)
const PHASES := 4


class Comp:
	var index := 0          ## 船首から数えた番号 (1〜)
	var upper := false      ## 蓋の上の階
	var sealed := false     ## 上に水密の蓋がある
	var side := 0           ## 0 = 中央または全幅、-1 = 左舷側、1 = 右舷側
	var z0 := 0.0
	var z1 := 0.0
	var top := 0.0          ## 甲板の高さ
	var bottom := 0.0
	var cap := 0.0          ## 入る水の量 [m³]
	var water := 0.0        ## 入っている水 [m³]
	var level := 0.0        ## 水面の高さ: 船の原点から鉛直上向きに測った高さ [m]
	var area := 1.0         ## 水面の広さ [m²]
	var center := Vector3.ZERO
	var holed := false
	var warned := false
	var p := PackedVector3Array()
	var half_x := PackedFloat32Array()
	var v := PackedFloat32Array()
	var hy := 0.1
	var hz := 0.1

	func label() -> String:
		return "第%d区画%s" % [index, "の蓋の上" if upper else ["左舷", "", "右舷"][side + 1]]

	func ratio() -> float:
		return water / cap if cap > 0.0 else 0.0

	## 水平な水面の高さと、水の重心を求める。up = 鉛直上向き (船の座標)
	func settle(up: Vector3) -> void:
		if water <= 1.0e-6:
			water = 0.0
			level = bottom * up.y - 1.0e3
			return
		var n := p.size()
		var q := PackedFloat32Array()
		var e := PackedFloat32Array()
		q.resize(n)
		e.resize(n)
		var base := absf(up.y) * hy + absf(up.z) * hz
		var ax := absf(up.x)
		var lo := INF
		var hi := -INF
		for i in n:
			var qi := p[i].dot(up)
			var ei := base + ax * half_x[i]
			q[i] = qi
			e[i] = ei
			lo = minf(lo, qi - ei)
			hi = maxf(hi, qi + ei)
		var h := clampf(level, lo, hi)
		var want := minf(water, cap)
		var m := Vector3.ZERO
		for it in 12:
			var vol := 0.0
			var dv := 0.0
			m = Vector3.ZERO
			for i in n:
				var f := (h - q[i] + e[i]) / (2.0 * e[i])
				if f <= 0.0:
					continue
				if f < 1.0:
					dv += v[i] / (2.0 * e[i])
				else:
					f = 1.0
				vol += v[i] * f
				m += p[i] * (v[i] * f)
			if vol > 0.0:
				center = m / vol
			area = maxf(dv, 0.02 * cap)
			var err := vol - want
			if absf(err) < 0.002 * want + 1.0e-6:
				break
			if err > 0.0:
				hi = h
			else:
				lo = h
			var nh := h - err / dv if dv > 0.0 else 0.5 * (lo + hi)
			h = nh if nh > lo and nh < hi else 0.5 * (lo + hi)
		level = h


## 隔壁の設定: {"n": 区画の数 (0 = 自動), "wings": 舷側の区画を分ける, "cuts": 隔壁の位置 (bounds), "rooms": 区画ごと (room_cfg)}
var cfg := {}
## 水密扉が開いているか・ポンプを動かすか
var doors_open := false
var pumps_on := true
## 甲板のハッチが水密 (潜水艦)。壊れても甲板からは水が入らない
var sealed_deck := false

var comps: Array[Comp] = []
## 破孔: {pos, area, r, comp (番号), flow [m³/s]}
var holes: Array[Dictionary] = []
## 横隔壁で区切った区画 (船首から): {z0, z1, h (隔壁の上端の高さ), lid, deck, main (side → comps の番号), up (蓋の上の階)}
var rooms: Array[Dictionary] = []
var deck_y := 0.0
var active := false
## 機関室が浸水して止まった
var engine_dead := false
var sunk := false
## 甲板より上まで沈まずに残っている浮力 [m³] (無傷のとき)
var reserve := 0.0
var water_total := 0.0
var inflow := 0.0        ## 外から入ってくる水 [m³/s] (ならした値)
var pump_capacity := 0.0 ## [m³/s]
## ハッチから入っている水 (見た目用): 区画番号 → m³/s
var hatch_flow := {}

var _links: Array[Dictionary] = []
var _len := 1.0
var _beam := 1.0
var _keel := 0.0
var _wl := 0.0
var _phase := 0
var _next := 0
var _in_acc := 0.0
var _engine: Array[int] = []
var _tris := PackedVector3Array()


## 全長からの自動の区画の数 (100 m で 8、270 m で 15。タイタニックは 16)
static func auto_count(length: float) -> int:
	return clampi(roundi(3.0 + length / 22.0), 3, 16)


## 船体の三角形から区画を作る
func build(ship: Ship) -> void:
	_tris = ship.hull_tris
	_len = ship.hull_length
	_beam = ship.hull_beam
	_wl = ship.design_waterline
	comps.clear()
	_links.clear()
	_engine.clear()
	var z0 := INF
	var z1 := -INF
	var y1 := -INF
	_keel = INF
	for p in _tris:
		z0 = minf(z0, p.z)
		z1 = maxf(z1, p.z)
		_keel = minf(_keel, p.y)
		y1 = maxf(y1, p.y)
	var n := int(cfg.get("n", 0))
	n = clampi(n, 1, 24) if n > 0 else auto_count(_len)
	var wings := bool(cfg.get("wings", false))
	var dz := (z1 - z0) / n
	var total := 0.0
	# 隔壁の上端 (隔壁甲板): 喫水線の上、喫水の 6 割まで (甲板が低ければ甲板まで)
	var bh_top := _wl + 0.6 * (_wl - _keel)
	var zs := bounds(cfg, n, z0, z1)
	deck_y = y1
	rooms.clear()
	for i in n:
		var room := {"z0": zs[i], "z1": zs[i + 1], "lid": false, "h": bh_top, "deck": -INF, "main": {}, "up": -1}
		var rc: Dictionary = room_cfg(cfg, i)
		if float(rc.get("h", 0.0)) > 0.0:
			room.h = _keel + float(rc.h) * (y1 - _keel)
		room.lid = bool(rc.get("lid", false))
		dz = zs[i + 1] - zs[i]
		var cs := {}
		for sd: int in ([-1, 0, 1, 2] if wings else [0, 2]):
			var c := Comp.new()
			c.index = i + 1
			c.upper = sd == 2
			c.side = 0 if c.upper else sd
			c.sealed = room.lid and not c.upper
			c.z0 = zs[i]
			c.z1 = zs[i + 1]
			c.bottom = INF
			c.top = -INF
			c.hz = 0.25 * dz
			cs[sd] = c
		var segs: Array = []
		var lo := INF
		var hi := -INF
		for s in 2:
			var seg := _section(zs[i] + dz * (0.25 + 0.5 * s))
			segs.append(seg)
			for q in seg:
				lo = minf(lo, q.y)
				hi = maxf(hi, q.y)
		room.deck = hi
		room.h = minf(room.h, hi)
		# 高さの段: [段の真ん中, 厚み, 蓋の上か]。蓋が甲板より低ければ、蓋の上は別の (仕切りの無い) 階になる
		var rows: Array = []
		var split: bool = room.lid and room.h < hi - 0.04 * (hi - lo)
		if split:
			var h: float = maxf(room.h, lo)
			var k := clampi(roundi(LEVELS * (h - lo) / (hi - lo)), 2, LEVELS - 2) if h > lo else 0
			for l in k:
				rows.append([lerpf(lo, h, (l + 0.5) / k), (h - lo) / k, false])
			for l in LEVELS - k:
				rows.append([lerpf(h, hi, (l + 0.5) / (LEVELS - k)), (hi - h) / (LEVELS - k), true])
		elif hi > lo:
			for l in LEVELS:
				rows.append([lerpf(lo, hi, (l + 0.5) / LEVELS), (hi - lo) / LEVELS, false])
		for s in 2:
			var z: float = zs[i] + dz * (0.25 + 0.5 * s)
			for row: Array in rows:
				var y: float = row[0]
				var dy: float = row[1]
				var hb := _breadth(segs[s], y)
				if hb < 0.01:
					continue
				var dx := 2.0 * hb / COLUMNS
				for k in COLUMNS:
					var sd := 2 if row[2] else 0
					if wings and sd == 0 and (k == 0 or k == COLUMNS - 1):
						sd = -1 if k == 0 else 1
					var c: Comp = cs[sd]
					c.p.append(Vector3(-hb + dx * (k + 0.5), y, z))
					c.half_x.append(0.5 * dx)
					c.v.append(dx * dy * 0.5 * dz)
					c.hy = 0.5 * dy
					c.bottom = minf(c.bottom, y - 0.5 * dy)
					c.top = maxf(c.top, y + 0.5 * dy)
					total += dx * dy * 0.5 * dz
		for sd: int in cs:
			var c: Comp = cs[sd]
			if c.p.is_empty():
				continue
			comps.append(c)
			var id := comps.size() - 1
			if c.upper:
				room.up = id
				continue
			room.main[sd] = id
			# 機関室: 中央より少し後ろ
			if sd == 0 and c.z1 > 0.1 * _len and c.z0 < 0.22 * _len:
				_engine.append(id)
		rooms.append(room)
		if i > 0:
			_link_rooms(rooms[i - 1], room, wings)
	var vol := HullHydrodynamics.displaced_volume(_tris, y1 + 1.0)
	var k := PERMEABILITY * vol / maxf(total, 1.0e-6)
	for c in comps:
		for i in c.v.size():
			c.v[i] *= k
			c.cap += c.v[i]
	reserve = maxf(vol - HullHydrodynamics.displaced_volume(_tris, _wl), 0.0)
	var d := 0.001 * (25.0 + 1.68 * sqrt(_len * (_beam + y1 - _keel)))
	pump_capacity = 0.25 * PI * d * d * 2.0 * (3 if _len > 91.0 else 2)


## いま隔壁の上を越えている水: [{pos (隔壁の上端), flow [m³/s] (正 = 船尾の側へ)}]
func spills() -> Array[Dictionary]:
	return _links.filter(func(l): return not l.door and absf(l.flow) > 1.0e-4)


## 隣り合う区画 a・b の間の、水の通り道。隔壁の高さは高い方の区画に合わせる。
## 隔壁を越えた水は、蓋の無い区画には入り、蓋のある区画では蓋の上の階を流れていく
func _link_rooms(a: Dictionary, b: Dictionary, wings: bool) -> void:
	var y := minf(maxf(a.h, b.h), minf(a.deck, b.deck))
	for sd: int in ([-1, 0, 1] if wings else [0]):
		var ia: int = a.up if a.lid else a.main.get(sd, -1)
		var ib: int = b.up if b.lid else b.main.get(sd, -1)
		# 蓋の上の階どうしは、1 回だけつなぐ
		if ia < 0 or ib < 0 or (a.lid and b.lid and sd != 0):
			continue
		var side := 0.0 if sd == 0 else comps[ib if a.lid else ia].p[0].x
		var width := _beam * (0.2 if sd != 0 else 1.0)
		# 隔壁の上の通路・階段 (蓋の上どうしは広くあいている)
		_links.append({"a": ia, "b": ib, "pos": Vector3(side, y, b.z0), "half": 0.35 * width if sd == 0 else 0.0, "area": (0.15 if a.lid and b.lid else 0.04) * width, "door": false, "flow": 0.0})
	if a.main.has(0) and b.main.has(0):
		var h := _wl - _keel
		var dy := minf(_keel + 0.3 * h, minf(a.h, b.h))
		_links.append({"a": a.main[0], "b": b.main[0], "pos": Vector3(0.0, dy, b.z0), "half": 0.0, "area": minf(2.0, 0.012 * _beam * h), "door": true, "flow": 0.0})


## 隔壁の前後の位置 (n + 1 個)。cfg.cuts = 船首から見た隔壁の位置 (全長を 1 とした割合)。無ければ等分
static func bounds(c: Dictionary, n: int, z0: float, z1: float) -> PackedFloat32Array:
	var out := PackedFloat32Array([z0])
	var cuts: Array = c.get("cuts", [])
	for i in range(1, n):
		var t := float(cuts[i - 1]) if cuts.size() == n - 1 else float(i) / n
		out.append(clampf(lerpf(z0, z1, t), out[-1] + 0.005 * (z1 - z0), z1 - 0.005 * (n - i) * (z1 - z0)))
	out.append(z1)
	return out


## i 番目 (0〜) の区画の設定: {"h": 隔壁の高さ (船底から甲板までを 1 とした割合。0 = 自動), "lid": 上に蓋があるか}
static func room_cfg(c: Dictionary, i: int) -> Dictionary:
	var r: Array = c.get("rooms", [])
	return r[i] if i < r.size() and r[i] is Dictionary else {}


## 前後の位置 z での断面の線分 (x, y の組)
func _section(z: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, _tris.size() - 2, 3):
		var a := _tris[i]
		var b := _tris[i + 1]
		var c := _tris[i + 2]
		if (a.z < z) == (b.z < z) and (b.z < z) == (c.z < z):
			continue
		for e: Array in [[a, b], [b, c], [c, a]]:
			var p: Vector3 = e[0]
			var q: Vector3 = e[1]
			if (p.z < z) != (q.z < z):
				var m := p.lerp(q, (z - p.z) / (q.z - p.z))
				out.append(Vector2(m.x, m.y))
	return out


## 断面の高さ y での半幅
static func _breadth(seg: PackedVector2Array, y: float) -> float:
	var x := 0.0
	for i in range(0, seg.size() - 1, 2):
		var a := seg[i]
		var b := seg[i + 1]
		if (a.y < y) != (b.y < y):
			x = maxf(x, absf(lerpf(a.x, b.x, (y - a.y) / (b.y - a.y))))
	return x


## 船の座標の点を、船体の外板の上へ寄せる: [外板の点, 外向きの法線, 甲板より上か]
func on_hull(p: Vector3) -> Array:
	if comps.is_empty():
		return [p, Vector3.RIGHT, false]
	var z := clampf(p.z, comps[0].z0 + 0.01 * _len, comps[-1].z1 - 0.01 * _len)
	var seg := _section(z)
	var lo := INF
	var hi := -INF
	for q in seg:
		lo = minf(lo, q.y)
		hi = maxf(hi, q.y)
	if seg.is_empty():
		return [p, Vector3.RIGHT, false]
	if p.y > hi + 0.02 * (hi - lo):
		return [p, Vector3(signf(p.x), 0.0, 0.0) if p.x != 0.0 else Vector3.UP, true]
	var y := clampf(p.y, lo + 0.02 * (hi - lo), hi - 0.02 * (hi - lo))
	var hb := _breadth(seg, y)
	if absf(p.x) < 0.6 * hb and p.y < _wl - 0.5 * (_wl - lo):
		return [Vector3(p.x, lo, z), Vector3.DOWN, false]   # 船底
	var sd := -1.0 if p.x < 0.0 else 1.0
	var e := 0.02 * _len
	var slope := (_breadth(_section(z + e), y) - _breadth(_section(z - e), y)) / (2.0 * e)
	return [Vector3(sd * hb, y, z), Vector3(sd, 0.0, -clampf(slope, -2.0, 2.0)).normalized(), false]


## 穴をあける。pos: 船の座標、area: 開口の合計 [m²]、half: 穴の広がり (前後・上下の半分) [m]。
## 広がりが隔壁をまたげば、両側の区画に穴があく
func breach(ship: Ship, pos: Vector3, area: float, half: Vector2, kind := "blast") -> void:
	if comps.is_empty():
		build(ship)
	var s := on_hull(pos)
	var at: Vector3 = s[0]
	half = half.max(Vector2(0.03, 0.03))
	breached.emit({"pos": at, "normal": s[1], "size": half, "kind": kind})
	if s[2] or area <= 0.0:
		return
	active = true
	var hits: Array = []
	var sum := 0.0
	for i in comps.size():
		var c := comps[i]
		var ov := minf(at.z + half.x, c.z1) - maxf(at.z - half.x, c.z0)
		if ov <= 0.0:
			continue
		var w := ov / (2.0 * half.x)
		if rooms[c.index - 1].up >= 0:
			# 蓋で上下に分かれた区画: 穴の高さの範囲にかかる方だけ
			w *= maxf(minf(at.y + half.y, c.top) - maxf(at.y - half.y, c.bottom), 0.0) / (2.0 * half.y)
			if w <= 0.0:
				continue
		if c.side != 0:
			if signf(at.x) != c.side or (s[1] as Vector3).y < -0.5:
				continue
		elif cfg.get("wings", false) and not c.upper and (s[1] as Vector3).y > -0.5:
			# 舷側の区画の奥: 深い破孔 (船幅の 1/6 より大きい) だけが中央まで届く
			if minf(half.x, half.y) < _beam / 6.0:
				continue
			w *= 0.4
		hits.append([i, w])
		sum += w
	for h in hits:
		var c := comps[h[0]]
		var z := clampf(at.z, c.z0, c.z1)
		var y := clampf(at.y, c.bottom, c.top) if rooms[c.index - 1].up >= 0 else at.y
		_add_hole(h[0], Vector3(at.x, y, z), area * h[1] / sum, half.y)
		c.holed = true


func _add_hole(comp: int, pos: Vector3, area: float, r: float) -> void:
	var near := -1
	var best := INF
	for i in holes.size():
		if holes[i].comp == comp:
			var d := (holes[i].pos as Vector3).distance_to(pos)
			if d < best:
				best = d
				near = i
	if near >= 0 and (best < 1.5 * maxf(r, holes[near].r) or holes.size() >= MAX_HOLES):
		var o := holes[near]
		var t: float = area / (area + o.area)
		o.pos = (o.pos as Vector3).lerp(pos, t)
		o.r = maxf(o.r, r)
		o.area += area
		return
	holes.append({"pos": pos, "area": area, "r": r, "comp": comp, "flow": 0.0})


## 水面下の爆発。接触した TNT W [kg] の破孔の半径は約 0.7 W^(1/3) [m]
## (300 kg で 4.7 m。第二次大戦の魚雷で商船にあいた穴は 長さ 9 m × 高さ 7 m ほど)。離れると小さくなる
static func blast_radius(tnt_kg: float, standoff := 0.0) -> float:
	var r := 0.7 * pow(maxf(tnt_kg, 0.0), 1.0 / 3.0)
	return r * clampf(1.0 - standoff / maxf(3.0 * r, 0.01), 0.0, 1.0)


func blast(ship: Ship, pos: Vector3, tnt_kg: float) -> void:
	if comps.is_empty():
		build(ship)
	var s := on_hull(pos)
	var r := blast_radius(tnt_kg, 0.0 if s[2] else (s[0] as Vector3).distance_to(pos))
	if r > 0.05:
		breach(ship, pos, 0.5 * PI * r * r, Vector2(r, 0.8 * r), "blast")


## 砲弾: 弾の太さの穴と、中で炸裂したときに外板がめくれる穴
func shell(ship: Ship, pos: Vector3, calibre: float, he_kg: float) -> void:
	var r := maxf(0.6 * calibre, 0.35 * pow(maxf(he_kg, 0.0), 1.0 / 3.0))
	breach(ship, pos, PI * pow(0.6 * calibre, 2.0) + 0.25 * PI * r * r, Vector2(r, r), "shell")


## 外板が破れ始めるエネルギー [J]。大きな船ほど外板が厚い (12 m で 10 kJ、100 m で 2 MJ、270 m で 24 MJ)
static func tear_energy(length: float) -> float:
	return 1.0e4 * pow(length / 12.0, 2.5)


## 衝突: つぶれて失われるエネルギー E [J] から (Minorsky の「つぶれた鋼材の量はエネルギーに比例」)
func collide(ship: Ship, pos: Vector3, energy: float) -> void:
	var over := energy - tear_energy(ship.hull_length)
	if over <= 0.0:
		return
	if comps.is_empty():
		build(ship)
	var depth := _wl - _keel
	var a := minf(0.25e-6 * over, 0.5 * depth * depth)
	# 船首は細く頑丈で、つぶれても穴は小さい
	if pos.z < -0.44 * _len:
		a *= 0.3
	var h := clampf(sqrt(a), 0.1, 0.5 * depth)
	breach(ship, Vector3(pos.x, _wl - 0.25 * depth, pos.z), a, Vector2(maxf(0.5 * a / h, 0.1), h), "gash")


## 座礁・岸壁: こすって失ったエネルギーから裂け目
func scrape(ship: Ship, pos: Vector3, energy: float) -> void:
	var a := minf(0.03e-6 * energy, 3.0)
	breach(ship, pos, a, Vector2(clampf(3.0 * sqrt(a), 0.1, 0.06 * ship.hull_length), 0.3 * sqrt(a)), "gash")


func repair() -> void:
	var was := active
	holes.clear()
	for c in comps:
		c.water = 0.0
		c.holed = false
		c.warned = false
	hatch_flow.clear()
	active = false
	engine_dead = false
	sunk = false
	water_total = 0.0
	inflow = 0.0
	if was:
		repaired.emit()


## 今の穴をふさがなければ沈むか (穴のあいた区画が全部水でいっぱいになるとして)
func doomed() -> bool:
	var v := 0.0
	for c in comps:
		v += c.cap if c.holed else c.water
	return v > reserve


## 流量 [m³/s] (a → b が正)。la・lb: 両側の水面の高さ、y: 口の高さ、r: 口の半分の高さ
static func orifice(la: float, lb: float, y: float, r: float, area: float) -> float:
	var top := maxf(la, lb)
	var wet := clampf(0.5 + (top - y) / (2.0 * r), 0.0, 1.0)
	if wet <= 0.0:
		return 0.0
	var ha := maxf(la - y, r * (wet if la >= lb else 0.0))
	var hb := maxf(lb - y, r * (wet if lb > la else 0.0))
	var dh := maxf(ha, 0.0) - maxf(hb, 0.0)
	return signf(dh) * CD * area * wet * sqrt(2.0 * G * absf(dh))


## 物理の 1 ステップ
func step(ship: Ship, dt: float) -> void:
	var xf := ship.global_transform
	var up := Vector3(xf.basis.x.y, xf.basis.y.y, xf.basis.z.y)
	if not active:
		# 無傷でも、転覆すればハッチから水が入る
		if up.y > 0.2 or sealed_deck or not GameSettings.damage_on():
			return
		if comps.is_empty():
			build(ship)
		active = true
	var oy := xf.origin.y
	var ocean := ship.ocean
	_phase = (_phase + 1) % PHASES
	var h := dt * PHASES
	# 外との出入り
	for i in range(_phase, holes.size(), PHASES):
		var o := holes[i]
		var w := xf * (o.pos as Vector3)
		o.flow = _exchange(comps[o.comp], ocean.height_at(w.x, w.z), w.y, o.r, o.area, oy, h)
	if not sealed_deck:
		for i in range(_phase, comps.size(), PHASES):
			var c := comps[i]
			hatch_flow.erase(i)
			if c.side != 0 or c.sealed or c.water >= c.cap:
				continue
			var w := xf * Vector3(0.0, c.top, 0.5 * (c.z0 + c.z1))
			var eta := ocean.height_at(w.x, w.z)
			if eta > w.y:
				var q := _exchange(c, eta, w.y, 0.1, 0.0015 * (c.z1 - c.z0) * _beam, oy, h)
				if q > 0.0:
					hatch_flow[i] = q
	# 区画どうし
	for i in range(_phase, _links.size(), PHASES):
		var l := _links[i]
		l.flow = 0.0
		if l.door and not doors_open:
			continue
		var a := comps[l.a]
		var b := comps[l.b]
		if a.water <= 0.0 and b.water <= 0.0:
			continue
		# 傾いていれば、隔壁の上端の低い側から越える
		var y := oy + (l.pos as Vector3).dot(up) - absf(up.x) * float(l.half)
		# 空の区画の水面は、ずっと下にあるとみなす
		var la := oy + a.level if a.water > 0.0 else -1.0e6
		var lb := oy + b.level if b.water > 0.0 else -1.0e6
		var q := orifice(la, lb, y, 0.5 * sqrt(l.area), l.area) * h
		if q == 0.0:
			continue
		var lim := 0.3 * absf(la - maxf(lb, y) if q > 0.0 else lb - maxf(la, y)) * (minf(a.area, b.area) if a.water > 0.0 and b.water > 0.0 else (a.area if a.water > 0.0 else b.area))
		q = clampf(q, -lim, lim)
		q = clampf(q, -minf(b.water, a.cap - a.water), minf(a.water, b.cap - b.water))
		_put(a, -q)
		_put(b, q)
		l.flow = q / h
	# ポンプ (機関が止まると非常用の 1/3)
	if pumps_on and not sunk:
		var p := pump_capacity * dt * (0.33 if engine_dead else 1.0)
		for c in comps:
			if c.water > 0.0 and p > 0.0:
				var d := minf(c.water, p)
				c.water -= d
				p -= d
	# 水の形は 1 ステップに 1 区画ずつ
	water_total = 0.0
	for k in comps.size():
		_next = (_next + 1) % comps.size()
		if comps[_next].water > 0.0:
			comps[_next].settle(up)
			break
	var com := ship.center_of_mass
	var m := Vector3.ZERO
	for c in comps:
		water_total += c.water
		m += (c.center - com) * c.water
	inflow = lerpf(inflow, _in_acc / dt, minf(dt / 1.5, 1.0))
	_in_acc = 0.0
	var f := Vector3(0.0, -RHO * G, 0.0)
	ship.apply_central_force(f * water_total)
	ship.apply_torque((xf.basis * m).cross(f))
	_watch(ship, xf)


## 外の水面 eta と区画の間の出入り。流量 (入る向きが正) を返す
func _exchange(c: Comp, eta: float, y: float, r: float, area: float, oy: float, h: float) -> float:
	var lc := oy + c.level if c.water > 0.0 else -1.0e6
	var q := orifice(eta, lc, y, r, area)
	if q == 0.0:
		return 0.0
	var v := q * h
	if v > 0.0:
		v = minf(v, c.cap - c.water)
		# 水面の高さの差を 1 回で追い越さない
		if c.water > 0.0:
			v = minf(v, 0.5 * maxf(eta - maxf(lc, y - r), 0.0) * c.area)
	else:
		v = maxf(v, -minf(c.water, 0.5 * maxf(lc - maxf(eta, y - r), 0.0) * c.area))
	_put(c, v)
	_in_acc += v
	return v / h


func _put(c: Comp, v: float) -> void:
	if c.water <= 0.0 and v > 0.0:
		c.center = Vector3(0.0 if c.side == 0 else c.p[0].x, c.bottom, 0.5 * (c.z0 + c.z1))
		c.level = c.bottom
		c.area = c.cap / maxf(c.top - c.bottom, 0.1)
	c.water = clampf(c.water + v, 0.0, c.cap)


func _watch(ship: Ship, xf: Transform3D) -> void:
	if _phase != 0:
		return
	for c in comps:
		if not c.warned and c.ratio() > 0.05:
			c.warned = true
			message.emit("%sに浸水しています" % c.label())
	if not engine_dead:
		for i in _engine:
			if comps[i].ratio() > 0.35:
				engine_dead = true
				message.emit("機関室が水につかり、機関が止まりました")
				break
	if not sunk and water_total > 0.5 * reserve:
		# 甲板の一番高い所まで水の下に入ったら沈没
		var hi := -INF
		for c in comps:
			for z: float in [c.z0, c.z1]:
				for y: float in [c.top, c.bottom]:
					hi = maxf(hi, (xf * Vector3(0.0, y, z)).y)
		if hi < ship.ocean.height_at(xf.origin.x, xf.origin.z) - 1.0:
			sunk = true
			engine_dead = true
			sank.emit()
