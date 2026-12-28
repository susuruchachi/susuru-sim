class_name RocketBuilder
extends RefCounted
## ロケットの形と数字。内蔵のサターン V と、読み込んだモデル (サンダーバード 3 号・ふつうのロケット) から作るもの。
## サターン V の数字は NASA の Saturn V Flight Manual SA-507・Apollo by the Numbers の値を丸めたもの。

const TYPES := {"saturn5": "サターンVロケット（アポロ宇宙船つき）", "cruiser": "宇宙巡洋艦（重力場機関つき・全長 210 m）"}
## 機関の種類 (設定の drive)
const DRIVES := {"": "化学ロケット", "gravity3": "三段圧縮重力場機関", "gwave": "重力波共振機関"}
## 前の宇宙船シムの既定値: 内空の船速 [IKn] と圧縮比
const INNER := {"gravity3": [22.0, 3000.0], "gwave": [29.0, 100000.0]}
## 噴射口ごとの機関の種類
const ENGINES := {"": "化学ロケット", "nuclear": "原子力（熱核）ロケット", "gravity3": "三段圧縮重力場機関", "gwave": "重力波共振機関"}
const NUCLEAR := Color(0.5, 0.72, 1.0, 0.75)     # 淡い青白の、細い炎
## 艦内の視点の種類
const VIEWS := {"normal": "通常", "lookout": "見張り台", "bridge": "船橋"}
const WHITE := Color(0.9, 0.9, 0.88)
const BLACK := Color(0.05, 0.05, 0.055)
const SILVER := Color(0.6, 0.62, 0.64)

const SITES := [
	{"name": "ケネディ宇宙センター 39A", "lat": 28.6083, "lon": -80.6041, "y": 12.0},
	{"name": "種子島宇宙センター", "lat": 30.4009, "lon": 130.9776, "y": 40.0},
	{"name": "バイコヌール宇宙基地", "lat": 45.9203, "lon": 63.3422, "y": 90.0},
	{"name": "ギアナ宇宙センター", "lat": 5.2390, "lon": -52.7686, "y": 15.0},
]


static func build(type: String) -> Array:
	match type:
		"saturn5": return _saturn()
		"cruiser": return _cruiser()
	return []


## 飛行機と同じ入れ物に入れる
static func to_spec(rs: RocketSpec, name: String, width: float) -> AircraftSpec:
	var s := AircraftSpec.new()
	s.name = name
	s.rocket = rs
	s.mass = rs.mass_above(0)
	s.length = rs.tail - rs.nose
	s.span = width
	s.height = width
	s.body_width = width
	s.body_height = width
	s.power_kind = AircraftSpec.Power.ROCKET
	s.retract = false
	s.stall_clean = 1.0
	s.stall_flap = 1.0
	s.v_rotate = 1.0
	s.surfaces = [PlaneConfig._no_wing(s)]
	s.pilot = Vector3(0, 0, 0)
	return s


## 断面 [z, 半径] の胴体。col.call(z, 角度) が色
static func _tube(st: SurfaceTool, secs: Array, col: Callable, n := 32, at := Vector3.ZERO) -> void:
	for i in secs.size() - 1:
		var a: Array = secs[i]
		var b: Array = secs[i + 1]
		for k in n:
			var p := []
			for q in [[a, k], [a, k + 1], [b, k + 1], [b, k]]:
				var t := TAU * float(q[1]) / n
				p.append(at + Vector3(sin(t) * q[0][1], cos(t) * q[0][1], q[0][0]))
			AircraftBuilder._quad(st, p, col.call(0.5 * (float(a[0]) + float(b[0])), TAU * (k + 0.5) / n))


static func _bell(st: SurfaceTool, at: Vector3, r: float, L: float, col: Color) -> void:
	var secs := []
	for i in 6:
		var x := i / 5.0
		secs.append([-L + L * x, r * (0.32 + 0.68 * sqrt(x))])
	_tube(st, secs, func(_z, _a): return col, 16, at)


static func _nozzle(p: Vector3, r: float, group := 1) -> Dictionary:
	return {"pos": p, "dir": Vector3.FORWARD, "r": r, "group": group}


## 胴のまわりに並ぶ姿勢制御の噴射口。each: 1 か所あたりの向き ("out" 外向き / "quad" 前後左右)
static func rcs_ring(z: float, r: float, count: int, kind := "out", size := 0.12, turn := 0.0) -> Array:
	var out := []
	for k in count:
		var a := TAU * k / count + turn
		var n := Vector3(cos(a), sin(a), 0.0)
		var t := Vector3(-sin(a), cos(a), 0.0)
		var p := n * r + Vector3(0, 0, z)
		for d: Vector3 in ([n] if kind == "out" else [Vector3.BACK, Vector3.FORWARD, t, -t]):
			out.append({"pos": p, "dir": d, "r": size})
	return out


# ---------------------------------------------------------------- サターン V

static func _saturn() -> Array:
	var rs := RocketSpec.new()
	rs.nose = -110.6
	rs.stand_r = 7.5
	rs.site = "ケネディ宇宙センター 39A"
	rs.orbit_alt = 187000.0
	# ---- 1 段目 S-IC: F-1 × 5 (灯油 + 液体酸素) ----
	var a := RocketSpec.Stage.new()
	a.name = "1 段目 (S-IC)"
	a.dry = 135000.0
	a.prop = 2145000.0
	a.thrust = 38850000.0
	a.thrust_sl = 33850000.0
	a.isp = 304.0
	a.gimbal = deg_to_rad(5.2)
	a.cut_g = 3.85
	a.z0 = -47.0
	a.z1 = 0.0
	a.r = 5.03
	a.plume = 5.0
	a.nodes = ["S-IC"]
	a.nozzles.append(_nozzle(Vector3(0, 0, 0.6), 1.78, 2))
	for k in 4:
		var t := TAU * (k + 0.5) / 4.0
		a.nozzles.append(_nozzle(Vector3(cos(t) * 4.62, sin(t) * 4.62, 0.6), 1.78))
	# ---- 2 段目 S-II: J-2 × 5 (液体水素 + 液体酸素) ----
	var b := RocketSpec.Stage.new()
	b.name = "2 段目 (S-II)"
	b.dry = 39600.0
	b.prop = 443000.0
	b.thrust = 5115000.0
	b.thrust_sl = 2200000.0
	b.isp = 421.0
	b.gimbal = deg_to_rad(7.0)
	b.z0 = -72.0
	b.z1 = -43.0
	b.r = 5.03
	b.plume = 1.6
	b.tint = Color(0.62, 0.78, 1.0, 0.4)
	b.nodes = ["S-II"]
	b.nozzles.append(_nozzle(Vector3(0, 0, -43.4), 1.0, 2))
	for k in 4:
		var t := TAU * (k + 0.5) / 4.0
		b.nozzles.append(_nozzle(Vector3(cos(t) * 2.66, sin(t) * 2.66, -43.4), 1.0))
	# ---- 3 段目 S-IVB: J-2 × 1 ----
	var c := RocketSpec.Stage.new()
	c.name = "3 段目 (S-IVB)"
	c.dry = 13500.0 + 2000.0 + 1800.0
	c.prop = 107000.0
	c.thrust = 1033000.0
	c.thrust_sl = 450000.0
	c.isp = 421.0
	c.gimbal = deg_to_rad(7.0)
	c.z0 = -94.0
	c.z1 = -68.5
	c.r = 3.3
	c.plume = 1.6
	c.tint = b.tint
	c.nodes = ["S-IVB"]
	c.nozzles.append(_nozzle(Vector3(0, 0, -68.6), 1.0))
	c.rcs = rcs_ring(-73.5, 3.45, 2, "quad", 0.15) + rcs_ring(-73.5, 3.45, 2, "out", 0.15)
	c.rcs_accel = 0.02
	# ---- 宇宙船の機械船 ----
	var d := RocketSpec.Stage.new()
	d.name = "機械船"
	d.dry = 6100.0
	d.prop = 18400.0
	d.thrust = 91200.0
	d.thrust_sl = 45000.0
	d.isp = 314.0
	d.gimbal = deg_to_rad(6.0)
	d.z0 = -101.5
	d.z1 = -90.6
	d.r = 1.95
	d.plume = 1.4
	d.tint = Color(1.0, 0.75, 0.5, 0.35)
	d.nodes = ["SM"]
	d.nozzles.append(_nozzle(Vector3(0, 0, -90.7), 1.2))
	d.rcs = rcs_ring(-98.6, 2.1, 4, "quad", 0.07, PI * 0.25)
	d.rcs_accel = 0.06
	# ---- 司令船 (帰還カプセル) ----
	var e := RocketSpec.Stage.new()
	e.name = "司令船"
	e.dry = 5600.0
	e.capsule = true
	e.heat = true
	e.z0 = -104.9
	e.z1 = -101.4
	e.r = 1.95
	e.nodes = ["CM"]
	e.rcs = rcs_ring(-102.4, 1.75, 4, "quad", 0.05)
	e.rcs_accel = 0.12
	rs.stages = [a, b, c, d, e]
	rs.extras = [{"name": "脱出用ロケット", "node": "LES", "mass": 4000.0, "stage": 1, "after": 35.0, "z": -107.5}]

	var v := Node3D.new()
	v.name = "SaturnV"
	var roll := func(z0: float, z1: float, quarters := 2):       # 白黒の塗り分け
		return func(z: float, t: float): return BLACK if z > z0 and z < z1 and int(t / (PI / 2.0) + 0.5) % 2 == (0 if quarters == 2 else 1) else WHITE
	var plain := func(col: Color): return func(_z, _t): return col
	AircraftBuilder._part(v, "S-IC", func(st):
		var secs := []
		for z in [-47.0, -44.0, -42.0, -36.0, -31.0, -26.0, -20.0, -14.0, -9.0, -4.0, -2.2]:
			secs.append([z, 5.03])
		_tube(st, secs, roll.call(-31.5, -19.0))
		_tube(st, [[-14.02, 5.06], [-13.6, 5.06], [-13.58, 5.03]], plain.call(BLACK))
		_tube(st, [[-4.0, 5.05], [-2.2, 5.05], [-2.0, 0.1]], plain.call(BLACK))
		_tube(st, [[-47.0, 5.03], [-46.9, 0.1]], plain.call(SILVER))
		_bell(st, Vector3(0, 0, 0.6), 1.78, 4.0, Color(0.25, 0.22, 0.2))
		for k in 4:
			var t := TAU * (k + 0.5) / 4.0
			var o := Vector3(cos(t) * 4.62, sin(t) * 4.62, 0)
			_bell(st, o + Vector3(0, 0, 0.6), 1.78, 4.0, Color(0.25, 0.22, 0.2))
			_tube(st, [[-9.5, 0.3], [-3.0, 2.5], [-1.2, 2.5]], plain.call(WHITE), 14, o * 0.98)
			# 安定板
			var n := o.normalized()
			var w := Vector3(-n.y, n.x, 0) * 0.16
			var q := [n * 6.6 + Vector3(0, 0, -5.2), n * 9.6 + Vector3(0, 0, -2.4), n * 9.6 + Vector3(0, 0, -1.0), n * 6.6 + Vector3(0, 0, -1.2)]
			for sg in [1.0, -1.0]:
				AircraftBuilder._quad(st, q.map(func(p): return p + w * sg), SILVER))
	AircraftBuilder._part(v, "S-II", func(st):
		var secs := []
		for z in [-66.7, -62.0, -56.0, -50.0, -47.0]:
			secs.append([z, 5.03])
		_tube(st, [[-72.5, 3.3], [-66.7, 5.03]], plain.call(WHITE))
		_tube(st, secs, plain.call(WHITE))
		_tube(st, [[-61.0, 5.05], [-60.6, 5.05]], plain.call(BLACK))
		_tube(st, [[-47.0, 5.03], [-46.8, 0.1]], plain.call(SILVER))
		for k in 5:
			var t := TAU * (k - 0.5) / 4.0
			var o := Vector3.ZERO if k == 0 else Vector3(cos(t) * 2.66, sin(t) * 2.66, 0)
			_bell(st, o + Vector3(0, 0, -43.4), 1.0, 3.2, SILVER))
	AircraftBuilder._part(v, "S-IVB", func(st):
		_tube(st, [[-93.9, 1.96], [-85.4, 3.3], [-84.5, 3.3], [-80.0, 3.3], [-75.5, 3.3], [-72.4, 3.3]], func(z: float, t: float): return BLACK if (z > -84.6 and z < -83.4 or z > -75.6 and int(t / (PI / 2.0) + 0.5) % 2 == 0) else WHITE)
		_tube(st, [[-72.4, 3.3], [-71.6, 0.1]], plain.call(SILVER))
		_bell(st, Vector3(0, 0, -68.6), 1.0, 3.2, SILVER)
		for sx in [-1.0, 1.0]:
			AircraftBuilder._slab(st, Vector3(sx * 3.4, 0, -73.9), Vector3(0.5, 1.0, 2.4), WHITE))
	AircraftBuilder._part(v, "SM", func(st):
		_tube(st, [[-101.4, 1.95], [-94.0, 1.95], [-93.8, 0.1]], func(z: float, t: float): return SILVER if int(t / TAU * 16.0) % 4 != 0 else WHITE)
		_bell(st, Vector3(0, 0, -90.7), 1.2, 3.2, Color(0.35, 0.33, 0.32))
		for k in 4:
			var t := TAU * (k + 0.5) / 4.0
			AircraftBuilder._slab(st, Vector3(cos(t) * 2.02, sin(t) * 2.02, -98.6), Vector3(0.22, 0.22, 0.5), BLACK)
		AircraftBuilder._rod(st, Vector3(1.6, 0, -93.9), Vector3(2.6, 0, -93.0), 0.06, SILVER)
		for k in 4:
			AircraftBuilder._slab(st, Vector3(2.6 + (0.4 if k < 2 else -0.4), 0.4 if k % 2 == 0 else -0.4, -93.0), Vector3(0.7, 0.7, 0.12), WHITE))
	AircraftBuilder._part(v, "CM", func(st):
		_tube(st, [[-104.9, 0.35], [-104.6, 0.65], [-101.75, 1.93], [-101.6, 1.95]], func(z: float, t: float): return Color(0.3, 0.32, 0.34) if z > -104.0 and z < -102.5 and absf(sin(t * 2.5)) < 0.12 else Color(0.66, 0.67, 0.69))
		_tube(st, [[-101.6, 1.95], [-101.38, 1.6], [-101.22, 0.9], [-101.18, 0.05]], plain.call(Color(0.28, 0.2, 0.15))))
	AircraftBuilder._part(v, "LES", func(st):
		_tube(st, [[-105.0, 0.45], [-104.6, 0.72], [-101.8, 1.99], [-101.6, 2.0]], plain.call(WHITE))
		for k in 4:
			var t := TAU * (k + 0.5) / 4.0
			var n := Vector3(cos(t), sin(t), 0)
			AircraftBuilder._rod(st, n * 0.6 + Vector3(0, 0, -104.7), n * 0.35 + Vector3(0, 0, -107.0), 0.05, WHITE)
		_tube(st, [[-110.6, 0.03], [-110.0, 0.2], [-109.6, 0.33], [-107.2, 0.33], [-107.0, 0.5]], plain.call(WHITE), 12))
	var s := to_spec(rs, TYPES["saturn5"], 10.1)
	return [v, s]


# ---------------------------------------------------------------- 重力場機関の巡洋艦 (内蔵の見本)

## 船のような胴。secs: [z, 半幅, 上, 下]。面の高さ red より下は赤
static func _keel(st: SurfaceTool, secs: Array, red: float, col: Color) -> void:
	var n := 28
	for i in secs.size() - 1:
		for k in n:
			var p := []
			for q in [[secs[i], k], [secs[i], k + 1], [secs[i + 1], k + 1], [secs[i + 1], k]]:
				var a := TAU * float(q[1]) / n
				var s: Array = q[0]
				var x := signf(sin(a)) * pow(absf(sin(a)), 0.75) * float(s[1])
				var y := pow(absf(cos(a)), 0.75) * (float(s[2]) if cos(a) > 0.0 else float(s[3]))
				p.append(Vector3(x, y, s[0]))
			var c: Vector3 = (p[0] + p[2]) * 0.5
			AircraftBuilder._quad(st, p, Color(0.36, 0.09, 0.07) if c.y < red else col * (0.94 if (i + k / 3) % 2 else 1.0))


static func _cruiser() -> Array:
	var L := 210.0
	var grey := Color(0.33, 0.38, 0.43)
	var dark := Color(0.13, 0.15, 0.18)
	var vis := Node3D.new()
	AircraftBuilder._part(vis, "hull", func(st: SurfaceTool):
		_keel(st, [[-210.0, 0.4, 3.0, -1.0], [-205.0, 2.2, 5.4, -5.0], [-192.0, 5.2, 7.2, -8.5], [-165.0, 9.0, 8.2, -10.5], [-125.0, 12.0, 8.6, -11.5], [-80.0, 13.0, 8.8, -11.5],
			[-45.0, 12.0, 8.8, -10.5], [-20.0, 9.5, 8.2, -9.0], [-8.0, 8.0, 7.4, -7.6]], -1.5, grey)
		# 主機と補機のまわり
		_tube(st, [[-9.0, 7.5], [-3.0, 7.2], [0.0, 6.4]], func(_z, _a): return dark, 28)
		for sx in [-1.0, 1.0]:
			_tube(st, [[-62.0, 0.3], [-54.0, 3.0], [-30.0, 3.9], [-10.0, 3.6], [-6.0, 3.1]], func(z, _a): return grey if z < -14.0 else dark, 20, Vector3(sx * 13.5, -4.5, 0.0))
			# 翼
			for w in [[Vector3(sx * 15.0, -5.5, -50.0), Vector3(sx * 34.0, -11.0, -26.0), 24.0, 11.0], [Vector3(sx * 9.0, 4.0, -44.0), Vector3(sx * 20.0, 17.0, -18.0), 20.0, 9.0]]:
				var a: Vector3 = w[0]
				var b: Vector3 = w[1]
				var up := Vector3(0, 0.55, 0)
				for sg in [-1.0, 1.0]:
					AircraftBuilder._quad(st, [a + up * sg, b + up * sg * 0.4, b + Vector3(0, 0, w[3]) + up * sg * 0.4, a + Vector3(0, 0, w[2]) + up * sg], grey * 0.9))
	AircraftBuilder._part(vis, "tower", func(st: SurfaceTool):
		# 甲板と艦橋
		AircraftBuilder._slab(st, Vector3(0, 9.0, -92.0), Vector3(13.0, 2.4, 96.0), grey * 1.08)
		for b in [[-98.0, 12.0, 6.0, 9.5, 30.0], [-100.0, 17.5, 6.0, 7.5, 17.0], [-101.0, 23.0, 5.5, 6.0, 11.0], [-60.0, 12.5, 6.0, 8.0, 22.0]]:
			AircraftBuilder._slab(st, Vector3(0, b[1], b[0]), Vector3(b[3], b[2], b[4]), grey * 1.12)
		AircraftBuilder._slab(st, Vector3(0, 24.0, -106.2), Vector3(5.2, 1.3, 0.9), Color(0.75, 0.85, 0.6))
		AircraftBuilder._slab(st, Vector3(0, 18.6, -108.2), Vector3(6.4, 1.0, 0.9), Color(0.75, 0.85, 0.6))
		AircraftBuilder._slab(st, Vector3(0, 27.0, -100.0), Vector3(13.0, 0.8, 1.6), dark)
		AircraftBuilder._rod(st, Vector3(0, 25.0, -99.0), Vector3(0, 39.0, -96.0), 0.35, dark)
		AircraftBuilder._rod(st, Vector3(-4.0, 34.0, -97.0), Vector3(4.0, 34.0, -97.0), 0.2, dark)
		# 砲塔
		for t in [[-158.0, 8.6, -1.0], [-136.0, 10.6, -1.0], [-36.0, 9.4, 1.0]]:
			var o := Vector3(0, float(t[1]), float(t[0]))
			AircraftBuilder._slab(st, o + Vector3(0, 0.6, 0), Vector3(7.0, 1.6, 7.0), dark)
			AircraftBuilder._slab(st, o + Vector3(0, 2.6, 0), Vector3(8.6, 2.8, 10.0), grey)
			for x in [-2.4, 0.0, 2.4]:
				AircraftBuilder._rod(st, o + Vector3(x, 2.8, 4.5 * t[2]), o + Vector3(x, 3.4, 17.0 * t[2]), 0.45, grey * 0.8))
	AircraftBuilder._part(vis, "nozzles", func(st: SurfaceTool):
		_bell(st, Vector3(0, 0, 5.0), 5.2, 7.0, SILVER * 0.7)
		for sx in [-1.0, 1.0]:
			_bell(st, Vector3(sx * 13.5, -4.5, -3.0), 2.5, 4.0, SILVER * 0.7))
	var rs := RocketSpec.new()
	rs.nose = -L
	rs.endless = true
	rs.vertical_landing = true
	rs.orbit_alt = 250000.0
	rs.hull = AABB(Vector3(-20.0, -11.5, -L), Vector3(40.0, 23.0, L))
	rs.gravity = {"type": "gravity3", "accel": 60.0, "vmax": 12000.0, "turn": 22.0, "boundary": -1.5, "ikn": 22.0, "compress": 3000.0, "twist": 1}
	var s := RocketSpec.Stage.new()
	s.name = "宇宙巡洋艦"
	s.dry = 3.2e7
	s.z0 = -L
	s.z1 = 0.0
	s.r = 11.0
	s.heat = true
	s.nozzles = [_nozzle(Vector3(0, 0, 4.6), 4.6), _nozzle(Vector3(-13.5, -4.5, -3.4), 2.2), _nozzle(Vector3(13.5, -4.5, -3.4), 2.2)]
	s.rcs = rcs_ring(-L * 0.9, 6.0, 4, "quad", 0.3) + rcs_ring(-L * 0.12, 10.0, 4, "quad", 0.3)
	s.rcs_accel = 0.06
	rs.stages = [s]
	return [vis, to_spec(rs, "宇宙巡洋艦", 40.0)]


# ---------------------------------------------------------------- 読み込んだモデル

## 名前か形から、ロケットとして飛ばすのが自然か
static func looks_like(name: String, tris: PackedVector3Array) -> bool:
	var n := name.to_lower().replace(" ", "").replace("_", "").replace("-", "")
	if is_tb3(n):
		return true
	for w in ["ロケット", "rocket", "saturn", "サターン", "falcon9", "starship", "soyuz", "ソユーズ", "sls", "h2a", "h3"]:
		if n.contains(w):
			return not tris.is_empty()
	return false


static func is_tb3(name: String) -> bool:
	var n := name.to_lower().replace(" ", "").replace("_", "").replace("-", "")
	return n.contains("thunderbird3") or n.contains("サンダーバード3") or n.contains("サンダーバード３") or n.begins_with("tb3") or n.begins_with("th3")


## モデルの三角形から。cfg: plane の設定 (mass_t, rotation)
static func from_model(tris: PackedVector3Array, name: String, cfg: Dictionary) -> AircraftSpec:
	if tris.size() < 12:
		return null
	var bb := AircraftAnalyzer._bounds(tris)
	var as_is: bool = cfg.get("as_is", false)      # 向きは rotation のとおり、軸は箱の真ん中 (前の宇宙船シムの置き方)
	# いちばん長い向きが機体の軸。両端のうち細い方が先端
	var ax := 0
	for i in 3:
		if bb.size[i] > bb.size[ax]:
			ax = i
	var c := bb.get_center()
	var w := [0.0, 0.0]
	var cnt := [0, 0]
	for p in tris:
		var t := (p[ax] - bb.position[ax]) / bb.size[ax]
		if t < 0.25 or t > 0.75:
			var k := 0 if t < 0.25 else 1
			var o := p - c
			o[ax] = 0.0
			w[k] += o.length()
			cnt[k] += 1
	var low_nose: bool = w[0] / maxi(cnt[0], 1) < w[1] / maxi(cnt[1], 1)
	var z := Vector3.ZERO
	z[ax] = 1.0 if low_nose else -1.0          # 噴射の側 (+Z) になるモデルの向き
	var up := Vector3.UP if ax != 1 else Vector3.BACK
	var b := Basis(up.cross(z), up, z).transposed()
	if as_is:
		b = Basis.IDENTITY
	b = (cfg.get("rotation", Basis.IDENTITY) as Basis) * b
	var q := PackedVector3Array()
	q.resize(tris.size())
	for i in tris.size():
		q[i] = b * tris[i]
	bb = AircraftAnalyzer._bounds(q)
	var L := bb.size.z
	# 軸: 先端の近くの点の真ん中 (サンダーバード 3 号は腕が 3 本なので、箱の真ん中は軸からずれる)
	var tip := Vector2.ZERO
	var tn := 0
	for p in q:
		if p.z < bb.position.z + L * 0.12:
			tip += Vector2(p.x, p.y)
			tn += 1
	tip /= maxi(tn, 1)
	if as_is:
		tip = Vector2(bb.get_center().x, bb.get_center().y)
	var off := Vector3(-tip.x, -tip.y, -bb.end.z)     # 軸を X = Y = 0、いちばん後ろを Z = 0 に
	var rs := RocketSpec.new()
	rs.nose = -L
	var s := RocketSpec.Stage.new()
	s.name = "機体"
	s.z0 = -L
	s.z1 = 0.0
	s.min_throttle = 0.02
	s.heat = true
	rs.stages = [s]
	rs.endless = true
	rs.vertical_landing = true
	rs.orbit_alt = 200000.0
	var width := maxf(bb.size.x, bb.size.y)
	var title := name
	if is_tb3(name):
		_tb3(rs, s, L)
	else:
		var radii := PackedFloat32Array()
		for i in range(0, q.size(), 3):
			var p := (q[i] + q[i + 1] + q[i + 2]) / 3.0 + off
			radii.append(Vector2(p.x, p.y).length())
		radii.sort()
		s.r = clampf(radii[int(radii.size() * 0.6)], L * 0.02, L * 0.2)
		s.dry = 90.0 * PI * s.r * s.r * L
		s.thrust = 2.2 * s.dry * RocketSpec.G0
		s.isp = 340.0
		s.nozzles = [_nozzle(Vector3(0, 0, 0), s.r * 0.6)]
		s.plume = 2.0
		s.rcs = rcs_ring(-L * 0.88, s.r * 0.7, 4, "quad", 0.012 * s.r + 0.05) + rcs_ring(-L * 0.08, s.r, 4, "quad", 0.012 * s.r + 0.05)
		s.rcs_accel = 0.12
		s.retro = 0.25 * s.thrust
		for k in 4:
			var t := TAU * (k + 0.5) / 4.0
			s.retros.append({"pos": Vector3(cos(t) * s.r, sin(t) * s.r, -L * 0.1), "dir": (Vector3.BACK - Vector3(cos(t), sin(t), 0) * 0.35).normalized(), "r": s.r * 0.12})
		rs.stand_r = s.r
	if float(cfg.get("mass_t", 0.0)) > 0.0:
		var m := float(cfg.mass_t) * 1000.0
		if not is_tb3(name):
			s.thrust *= m / s.dry
			s.retro *= m / s.dry
		s.dry = m
		if is_tb3(name):
			s.prop = m * NUCLEAR_FUEL
	s.thrust_sl = s.thrust * SEA
	rs.model_base = Transform3D(b, off)
	rs.model_len = L
	rs.model_width = width
	rs.model_box = AABB(bb.position + off, bb.size)
	var set := nuclear(cfg.get("rocket", {}), name)
	return with_cfg(rs, title, set if not set.is_empty() else to_cfg(rs))


# ---------------------------------------------------------------- 「乗り物」の画面の設定 (record.plane.rocket)

const SEA := 0.88     # 海面での推力 (真空に対する割合)


## 噴射口は {p: 位置 [m], d: 噴く向き, r: 口の半径 [m]}。座標は先端が -Z、いちばん後ろが Z = 0
static func to_cfg(rs: RocketSpec) -> Dictionary:
	var s := rs.stages[0]
	var c := {"len": -rs.nose, "roll": 0.0, "shift": [0.0, 0.0, 0.0], "dry": s.dry, "prop": s.prop if s.prop > 0.0 else s.dry * (NUCLEAR_FUEL if s.isp >= 1.0e5 else 6.0), "endless": rs.endless,
		"thrust": s.thrust, "isp": s.isp, "retro": s.retro, "gimbal": rad_to_deg(s.gimbal), "plume": s.plume, "rcs_accel": s.rcs_accel,
		"r": s.r, "stand_r": rs.stand_r, "orbit_km": rs.orbit_alt / 1000.0, "max_g": rs.max_g,
		"cog": [], "inertia": 0.0, "gyro": 0.0, "vcap": 0.0, "acap": 0.0, "wmax": 0.0, "lamp_w": 0.0, "lamp_k": 1.0, "views": [], "vitals": [], "silos": [], "weapons": {}, "dock": {}}
	c.merge(drive_cfg(rs))
	for it in [["engines", s.nozzles, -1.0], ["retros", s.retros, -1.0], ["rcs", s.rcs, 1.0]]:
		c[it[0]] = it[1].map(func(n): return {"p": _arr(n.pos), "d": _arr(n.dir * it[2]), "r": float(n.r)})
	return c


## 重力場機関の設定 (前の宇宙船シムの既定値)。大きい艦ほど、ゆっくり回る
static func drive_cfg(rs: RocketSpec, type := "") -> Dictionary:
	var g := rs.gravity
	var L := maxf(-rs.nose, 1.0)
	var t := String(g.get("type", type))
	var n: Array = INNER.get(t, INNER.gravity3)
	return {"drive": t, "g_accel": float(g.get("accel", 60.0)), "g_vmax": float(g.get("vmax", 12000.0)),
		"g_turn": float(g.get("turn", snappedf(clampf(22.5 * sqrt(200.0 / L), 6.0, 60.0), 0.5))),
		"g_boundary": float(g.get("boundary", 0.0)), "g_ikn": float(g.get("ikn", n[0])), "g_comp": float(g.get("compress", n[1])), "g_twist": int(g.get("twist", 1))}


static func _arr(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func vec(a: Variant, def := Vector3.ZERO) -> Vector3:
	return Vector3(a[0], a[1], a[2]) if a is Array and a.size() == 3 else def


## 設定 c のときの、モデルの置き方
static func placed(rs: RocketSpec, c: Dictionary) -> Transform3D:
	var k := float(c.get("len", rs.model_len)) / maxf(rs.model_len, 0.001)
	return Transform3D(Basis(Vector3.BACK, deg_to_rad(float(c.get("roll", 0.0)))) * Basis.from_scale(Vector3.ONE * k), vec(c.get("shift"))) * rs.model_base


## 設定 c のときの、船体の箱
static func hull_of(rs: RocketSpec, c: Dictionary) -> AABB:
	var k := maxf(float(c.get("len", rs.model_len)), 0.5) / maxf(rs.model_len, 0.001)
	return Transform3D(Basis(Vector3.BACK, deg_to_rad(float(c.get("roll", 0.0)))) * Basis.from_scale(Vector3.ONE * k), vec(c.get("shift"))) * rs.model_box


## 1 段のロケット from (モデルから作ったもの) を、設定 c に替えたもの
static func with_cfg(from: RocketSpec, title: String, c: Dictionary) -> AircraftSpec:
	var o := from.stages[0]
	var num := func(k: String, def: float) -> float: return float(c.get(k, def))
	var rs := RocketSpec.new()
	rs.model_base = from.model_base
	rs.model_len = from.model_len
	rs.model_width = from.model_width
	var L: float = maxf(num.call("len", from.model_len), 0.5)
	rs.nose = -L
	rs.endless = bool(c.get("endless", true))
	rs.vertical_landing = true
	rs.orbit_alt = clampf(num.call("orbit_km", 200.0), 120.0, 2000.0) * 1000.0
	rs.max_g = maxf(num.call("max_g", 4.0), 1.3)
	rs.stand_r = maxf(num.call("stand_r", o.r), 0.2)
	var s := RocketSpec.Stage.new()
	s.name = o.name
	s.z0 = -L
	s.z1 = 0.0
	s.min_throttle = o.min_throttle
	s.heat = o.heat
	s.tint = o.tint
	s.dry = maxf(num.call("dry", o.dry), 1.0)
	s.prop = 0.0 if rs.endless else maxf(num.call("prop", 0.0), 0.0)
	s.thrust = maxf(num.call("thrust", o.thrust), 0.0)
	s.isp = maxf(num.call("isp", o.isp), 1.0)
	s.retro = maxf(num.call("retro", o.retro), 0.0)
	s.gimbal = deg_to_rad(num.call("gimbal", 5.0))
	s.plume = num.call("plume", o.plume)
	s.rcs_accel = num.call("rcs_accel", 0.12)
	s.r = maxf(num.call("r", o.r), 0.1)
	for it in [["engines", s.nozzles, -1.0], ["retros", s.retros, -1.0], ["rcs", s.rcs, 1.0]]:
		for n: Dictionary in c.get(it[0], []):
			it[1].append({"pos": vec(n.get("p")), "dir": vec(n.get("d"), Vector3.BACK).normalized() * it[2], "r": float(n.get("r", 0.1)), "group": 1, "t": float(n.get("t", 0.0)),
				"type": String(n.get("type", c.get("drive", ""))), "twist": int(n.get("twist", 0))})
	# 主エンジンの推力は、1 基ごとの t の比で分ける (決めていない口は平均)
	var share := shares(c.get("engines", []))
	for i in s.nozzles.size():
		s.nozzles[i]["share"] = share[i]
	rs.model_box = from.model_box
	rs.hull = hull_of(from, c)
	rs.cog = c.get("cog", [])
	rs.inertia = maxf(num.call("inertia", 0.0), 0.0)
	rs.gyro = maxf(num.call("gyro", 0.0), 0.0)
	rs.vcap = maxf(num.call("vcap", 0.0), 0.0)
	rs.acap = maxf(num.call("acap", 0.0), 0.0)
	rs.wmax = deg_to_rad(maxf(num.call("wmax", 0.0), 0.0))
	rs.lamp_w = maxf(num.call("lamp_w", 0.0), 0.0)
	rs.lamp_k = maxf(num.call("lamp_k", 1.0), 0.05)
	for v: Dictionary in c.get("views", []):
		rs.views.append({"kind": String(v.get("kind", "normal")), "name": view_name(c.views, v), "pos": vec(v.get("p")), "dir": vec(v.get("d"), Vector3.FORWARD)})
	for v: Dictionary in c.get("vitals", []):
		if SpaceArms.VITALS.has(v.get("kind", "")):
			rs.vitals.append({"kind": v.kind, "pos": vec(v.get("p")), "r": float(v.get("r", 0.0)), "group": String(v.get("group", ""))})
	rs.silos = (c.get("silos", []) as Array).duplicate(true)
	rs.weapons = (c.get("weapons", {}) as Dictionary).duplicate(true)
	rs.dock = (c.get("dock", {}) as Dictionary).duplicate()
	s.rcs_torque = rcs_torque(c, vec(rs.cog, Vector3(0, 0, -0.5 * L)))
	var t := String(c.get("drive", ""))
	if INNER.has(t):
		var d := drive_cfg(rs, t)
		d.merge(c, true)
		rs.gravity = {"type": t, "accel": maxf(float(d.g_accel), 0.1), "vmax": maxf(float(d.g_vmax), 10.0), "turn": clampf(float(d.g_turn), 0.1, 180.0),
			"boundary": float(d.g_boundary), "ikn": maxf(float(d.g_ikn), 0.1), "compress": maxf(float(d.g_comp), 1.0), "twist": -1 if int(d.g_twist) < 0 else 1}
	if s.nozzles.is_empty():
		s.thrust = 0.0
	if s.retros.is_empty():
		s.retro = 0.0
	s.thrust_sl = s.thrust * SEA
	rs.stages = [s]
	var out := to_spec(rs, title, from.model_width * L / maxf(from.model_len, 0.001))
	out.model_transform = placed(rs, c)
	return out


## 主エンジン 1 基ごとの、推力の割合 (合計 1)
static func shares(engines: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var sum := 0.0
	var n := 0
	for e: Dictionary in engines:
		if e.has("t"):
			sum += float(e.t)
			n += 1
	var mean := sum / n if n > 0 and sum > 0.0 else 1.0
	var all := 0.0
	for e: Dictionary in engines:
		out.append(float(e.t) if e.has("t") and sum > 0.0 else mean)
		all += out[-1]
	for i in out.size():
		out[i] /= all
	return out


## 姿勢制御の噴射口に 1 つずつの推力 t があるとき、軸ごとに出せるモーメント
static func rcs_torque(c: Dictionary, cog: Vector3) -> Vector3:
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	for n: Dictionary in c.get("rcs", []):
		var m := (vec(n.get("p")) - cog).cross(-vec(n.get("d"), Vector3.BACK).normalized() * float(n.get("t", 0.0)))
		a += m.max(Vector3.ZERO)
		b -= m.min(Vector3.ZERO)
	return a.min(b)


static func view_name(list: Array, v: Dictionary) -> String:
	if String(v.get("name", "")) != "":
		return v.name
	var k := String(v.get("kind", "normal"))
	var same := list.filter(func(x): return x.get("kind", "normal") == k)
	return VIEWS.get(k, "視点") + (str(same.find(v) + 1) if same.size() > 1 else "")


## 原子力 (核融合) のロケット: 噴射の速さは光速の約 8 % で、核融合で届く上限の近く。重さの半分の燃料で、全力でも何十時間も噴射できる
const NUCLEAR_ISP := 2.5e6
const NUCLEAR_FUEL := 0.5


## 3 号の設定の燃料を、原子力のものに。前の既定値 (比推力 1000 秒・重さの 6 倍の燃料) のまま保存してあるものだけを直す
static func nuclear(c: Dictionary, name: String) -> Dictionary:
	if not is_tb3(name) or c.is_empty():
		return c
	var out := c.duplicate()
	if float(c.get("isp", 1000.0)) in [340.0, 1000.0]:
		out["isp"] = NUCLEAR_ISP
		if not c.has("prop") or float(c.prop) > float(c.get("dry", 562000.0)) * NUCLEAR_FUEL:
			out["prop"] = float(c.get("dry", 562000.0)) * NUCLEAR_FUEL
	return out


## サンダーバード 3 号。長さ 287 ft・562 トン・打ち上げ推力 450 万ポンド (設定資料 Agents' Technical Manual)。
## 主エンジンは腕の先の 3 基だけ。姿勢制御は先端に 20・中央の輪に 12・後ろに 24、逆噴射は後ろ。位置はモデルの寸法に合わせた割合
static func _tb3(rs: RocketSpec, s: RocketSpec.Stage, L: float) -> void:
	var u := L / 80.0
	s.name = "サンダーバード3号"
	s.r = 5.5 * u
	s.dry = 562000.0
	s.thrust = 20017000.0 / SEA     # 450 万ポンドは打ち上げ (海面) の値
	s.isp = NUCLEAR_ISP
	s.prop = s.dry * NUCLEAR_FUEL
	s.gimbal = deg_to_rad(6.0)
	s.plume = 3.2
	rs.max_g = 4.0
	rs.orbit_alt = 200000.0
	rs.stand_r = 11.4 * u
	for k in 3:
		var a := PI * 0.5 + TAU * k / 3.0
		s.nozzles.append(_nozzle(Vector3(cos(a), sin(a), 0.0) * 11.4 * u + Vector3(0, 0, 0.05 * u), 1.75 * u))
	s.rcs = rcs_ring(-72.0 * u, 2.1 * u, 20, "out", 0.09 * u) \
		+ rcs_ring(-23.5 * u, 7.0 * u, 12, "out", 0.16 * u) \
		+ rcs_ring(-6.5 * u, 6.5 * u, 24, "out", 0.12 * u, TAU / 48.0)
	# ロールは、腕の先の横向きの噴射口で
	for k in 3:
		var a := PI * 0.5 + TAU * k / 3.0
		var n := Vector3(cos(a), sin(a), 0.0)
		var t := Vector3(-n.y, n.x, 0.0)
		for sg in [-1.0, 1.0]:
			s.rcs.append({"pos": n * 11.4 * u + t * sg * 2.9 * u + Vector3(0, 0, -6.0 * u), "dir": t * sg, "r": 0.12 * u})
	s.rcs_accel = 0.12
	# 逆噴射: 後ろの胴の肩 (太くなる所) から、腕の間を通して前へ
	s.retro = s.thrust / 3.0
	for k in 6:
		var a := TAU * k / 6.0
		var n := Vector3(cos(a), sin(a), 0.0)
		s.retros.append({"pos": n * 5.9 * u + Vector3(0, 0, -18.2 * u), "dir": (Vector3.BACK - n * 0.3).normalized(), "r": 0.5 * u})
