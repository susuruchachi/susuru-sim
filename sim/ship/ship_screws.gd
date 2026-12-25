class_name ShipScrews
extends RefCounted
## スクリューの軸ごとの出力。ふだんは全部の軸がテレグラフの指令に従い、
## レバー (ScrewPad) で動かした軸だけがその指示に従う。次にテレグラフで指令すると、またまとめて動く。
## 左右の軸の推力が違うと、中心線からの距離ぶんだけ船を回す (右舷を前進・左舷を後進で、その場で左へ回る)。
## 後進できない軸 (タービン直結など、逆転できない機関) は、後進の指令では止まるだけになる。

const MAX_N := 6
## 数を画面で決めたときの、中心線からの距離 (船幅の倍)
const _SPREAD := {1: [0.0], 2: [-0.22, 0.22], 3: [-0.27, 0.0, 0.27], 4: [-0.3, -0.12, 0.12, 0.3],
	5: [-0.32, -0.16, 0.0, 0.16, 0.32], 6: [-0.34, -0.21, -0.08, 0.08, 0.21, 0.34]}
const _NAMES := {1: ["中央"], 2: ["左", "右"], 3: ["左", "中", "右"], 4: ["左外", "左内", "右内", "右外"]}

## 左舷から右舷の順: {pos (船の座標), count (同じ軸のスクリューの数), reverse (後進できる),
##   cmd (この軸だけの指示 -0.5〜1。NAN = テレグラフに従う), out (実際の出力), synced (テレグラフの出力に追いついた), thrust [N]}
var units: Array[Dictionary] = []
## スクリューの総数
var total := 1
## レバーで 1 軸ずつ操作するか
var split := false


static func name_of(i: int, n: int) -> String:
	return _NAMES[n][i] if _NAMES.has(n) and i < n else "%d番" % (i + 1)


## cfg: {n: 数 (0 = 自動), split: bool, no_astern: [bool, …] (左舷から)}。
## model_pos: モデルのスクリューの位置 (無ければ空)、center: 推力の中心、dia: スクリューの直径、
## paddles: 外輪の左右の位置 x (2 軸にしたとき、左右の外輪をそれぞれの軸で回す)
func setup(cfg: Dictionary, model_pos: PackedVector3Array, center: Vector3, dia: float, beam: float,
		paddles := PackedFloat32Array()) -> void:
	var old := units
	units = []
	split = bool(cfg.get("split", false))
	var n := clampi(int(cfg.get("n", 0)), 0, MAX_N)
	var pts := Array(model_pos)
	pts.sort_custom(func(a, b): return a.x < b.x)
	for p: Vector3 in pts:
		# 前後に並ぶスクリュー (二重反転など) は 1 本の軸とみなす
		if not units.is_empty() and p.x - units[-1].pos.x < 0.3 * dia:
			units[-1].count += 1
		else:
			_add(p, 1)
	if units.is_empty() or (n > 0 and n != units.size()):
		units = []
		n = maxi(n, 1)
		for k: float in _SPREAD[n]:
			_add(Vector3(k * beam, center.y, center.z), 1)
		if n == 2 and not paddles.is_empty():
			var lo := paddles[0]
			var hi := paddles[0]
			for x in paddles:
				lo = minf(lo, x)
				hi = maxf(hi, x)
			if lo < 0.0 and hi > 0.0:
				units[0].pos.x = lo
				units[1].pos.x = hi
	total = 0
	var na: Array = cfg.get("no_astern", [])
	for i in units.size():
		var u := units[i]
		total += u.count
		u.reverse = not (i < na.size() and bool(na[i]))
		if old.size() == units.size():
			for k in ["cmd", "out", "synced"]:
				u[k] = old[i][k]
	if not split:
		follow_all()


func _add(p: Vector3, count: int) -> void:
	units.append({"pos": p, "count": count, "reverse": true, "cmd": NAN, "out": 0.0, "synced": true, "thrust": 0.0})


## 全部の軸をテレグラフに従わせる
func follow_all() -> void:
	for u in units:
		u.cmd = NAN


## 位置ごと止める (出発地点を変えたときなど)
func reset() -> void:
	for u in units:
		u.cmd = NAN
		u.out = 0.0
		u.synced = true


## 1 軸だけの指示が残っているか
func is_split_now() -> bool:
	return units.any(func(u): return not is_nan(u.cmd))


func set_cmd(i: int, v: float) -> void:
	units[i].cmd = _limit(units[i], v)


func can_astern() -> bool:
	return units.is_empty() or units.any(func(u): return u.reverse)


static func _limit(u: Dictionary, v: float) -> float:
	return clampf(v, -0.5 if u.reverse else 0.0, 1.0)


## throttle = テレグラフに従う機関の今の出力、step = この刻みで変えられる量
func follow(throttle: float, step: float) -> void:
	for u in units:
		if is_nan(u.cmd):
			var t := _limit(u, throttle)
			u.out = t if u.synced else move_toward(u.out, t, step)
			u.synced = u.synced or is_equal_approx(u.out, t)
		else:
			u.synced = false
			u.out = move_toward(u.out, _limit(u, u.cmd), step)


## 全部の軸の平均の出力 (-0.5〜1)
func mean() -> float:
	var s := 0.0
	for u in units:
		s += u.out * u.count
	return s / total


## 機関の働き具合 (0〜1): 前進・後進が混ざっていても打ち消さない
func power() -> float:
	var s := 0.0
	for u in units:
		s += absf(u.out) * u.count
	return s / total


func nearest(x: float) -> int:
	var b := 0
	for i in units.size():
		if absf(units[i].pos.x - x) < absf(units[b].pos.x - x):
			b = i
	return b


## スクリューと舵の力。xp: 前後力の合計 [N]、mx: Σ -y·X (船体中央まわりの回頭モーメント [N·m]、右回頭が正)、
## thrust: 推力の合計 [N]、rudder: 舵の力 [X, Y, N] (各軸の後流を受けた舵の平均)
func forces(m: ShipManeuvering, xf: Transform3D, ocean: Ocean, max_rps: float, u: float, v: float, r: float, delta: float) -> Dictionary:
	var out := {"xp": 0.0, "mx": 0.0, "thrust": 0.0, "rudder": Vector3.ZERO}
	var last := NAN
	var x := 0.0
	var t := 0.0
	var rud := Vector3.ZERO
	for s in units:
		var n: float = s.out * max_rps if ocean.signed_height(xf * (s.pos as Vector3)) < 0.0 else 0.0
		# 同じ回転なら同じ力なので計算し直さない (ふだんは 1 回で済む)
		if n != last:
			last = n
			x = m.propeller_force(u, v, r, n)
			t = m.last_thrust
			rud = m.rudder_forces(u, v, r, delta, n)
		var k := float(s.count) / total
		s.thrust = t * k
		out.xp += x * k
		out.mx -= s.pos.x * x * k
		out.thrust += t * k
		out.rudder += rud * k
	return out
