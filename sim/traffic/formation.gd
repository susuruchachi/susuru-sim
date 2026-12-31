class_name Formation
## 船が別の船について行く・並んで走るための計算。ほかの船が自船に従うとき (Traffic) も、
## 自船が相手を追うとき (Autopilot) も同じものを使う。
## - 後ろ: 相手が通った跡 (Trail) をたどる。川や水路の曲がり角でも、相手の通れた所を通る
## - 横: 相手の真横。反対側にいるときは、相手の後ろを回って移る (前は横切らない)

enum Spot { ASTERN, RIGHT, LEFT }

## 間隔の広さ (画面で選ぶ)
const SPACING: Array = [["近い", 0.5], ["ふつう", 1.0], ["広い", 2.0]]


## 相手が通った跡
class Trail:
	const STEP := 20.0
	const KEEP := 300
	var pts: PackedVector2Array = []


	func add(p: Vector2) -> void:
		if not pts.is_empty():
			var d := pts[-1].distance_to(p)
			if d < STEP:
				return
			if d > 500.0:
				pts.clear()      # 出発地点を変えた
		pts.append(p)
		if pts.size() > KEEP + 50:
			pts = pts.slice(50)


	## 点 p にいちばん近い所: [相手 (head) から跡に沿って戻った距離, 跡からの離れ]
	func locate(p: Vector2, head: Vector2) -> Vector2:
		var best := Vector2(0.0, INF)
		var s := 0.0
		var a := head
		for i in range(pts.size() - 1, -1, -1):
			var b := pts[i]
			var q := Geometry2D.get_closest_point_to_segment(p, a, b)
			var d := q.distance_to(p)
			if d < best.y:
				best = Vector2(s + a.distance_to(q), d)
			s += a.distance_to(b)
			a = b
		return best


	## 相手から跡に沿って s [m] 戻った点。跡が短ければその端
	func at(s: float, head: Vector2) -> Vector2:
		var a := head
		for i in range(pts.size() - 1, -1, -1):
			var l := a.distance_to(pts[i])
			if l >= s:
				return a.move_toward(pts[i], s)
			s -= l
			a = pts[i]
		return a


## 前後に並ぶときの、船首と船尾の間の距離
static func gap_back(la: float, lb: float, spacing: float) -> float:
	return clampf(1.2 * maxf(la, lb), 40.0, 400.0) * spacing


## 横に並ぶときの、舷と舷の間の距離
static func gap_side(la: float, lb: float, spacing: float) -> float:
	return clampf(0.8 * maxf(la, lb), 30.0, 260.0) * spacing


## どの向きへ、どの速さで走れば持ち場に着くか。
## me: 自分、lead: 相手、extra: 間に入る船の分 [m]、vmax: 出せる速さ、brake: 減速できる強さ [m/s²]
## 返り値: course [rad]、speed [m/s]、off = 持ち場までの距離 [m]、hold = 相手が止まっていて、もう着いている
static func steer(me: NavRules.Vessel, lead: NavRules.Vessel, trail: Trail, spot: Spot, extra: float,
		spacing: float, vmax: float, brake: float) -> Dictionary:
	var u := me.vel.length()
	var v := lead.vel.length()
	var f := lead.vel / v if v > 1.0 else Vector2(sin(lead.psi), -cos(lead.psi))
	var right := Vector2(-f.y, f.x)
	var rel := me.pos - lead.pos
	var ahead := rel.dot(f)
	var side := rel.dot(right)
	var half := 0.5 * (me.length + lead.length)
	var wide := 0.5 * (me.beam + lead.beam) + gap_side(me.length, lead.length, spacing)
	var behind := -(half + gap_back(me.length, lead.length, 0.4 * minf(spacing, 1.0)))
	var out_side := (1.0 if side >= 0.0 else -1.0) * maxf(absf(side), wide)
	var slot := Vector2(-(half + gap_back(me.length, lead.length, spacing) + extra), 0.0)
	if spot != Spot.ASTERN:
		slot = Vector2(0.0, (wide + extra) * (1.0 if spot == Spot.RIGHT else -1.0))
	var aim := slot          # (前へ, 右へ)
	var flow := lead.vel
	var goal := Vector2.INF
	var hurry := 1.0
	if spot == Spot.ASTERN:
		if ahead > behind:
			aim = Vector2(slot.x, out_side)       # 横を下がってから後ろへ入る
		elif trail != null and trail.pts.size() > 1:
			var on := trail.locate(me.pos, lead.pos)
			var back := -slot.x
			if on.y < 200.0 + 2.0 * me.length and on.x > half:
				# 跡の上の少し先へ向かい、相手までの道のりで速さを決める
				var look := maxf(2.5 * me.length, 60.0)
				var e := on.x + on.y - back
				if v < 0.5 and e < maxf(0.5 * me.length, 20.0):
					return {"course": me.psi, "speed": 0.0, "off": maxf(e, 0.0), "hold": true}
				var to := trail.at(maxf(on.x - look, 0.0), lead.pos) - me.pos
				var c := _close(absf(e), u, me.length, brake) * signf(e)
				return {"course": atan2(to.x, -to.y), "speed": clampf(v + c, 0.2 * v, vmax), "off": absf(e), "hold": false}
			goal = trail.at(back, lead.pos)
	else:
		var s := signf(slot.y)
		if side * s < 0.6 * wide:
			if ahead <= behind:
				aim = Vector2(minf(ahead, behind), slot.y)   # 後ろを横切る
			elif side * s < 0.0:
				aim = Vector2(behind - 0.5 * me.length, out_side)
			else:
				aim = Vector2(ahead, slot.y)                 # 近すぎる: まず急いで横へ離れる
				hurry = 3.0
	if goal == Vector2.INF:
		goal = lead.pos + f * aim.x + right * aim.y
	var off := me.pos.distance_to(lead.pos + f * slot.x + right * slot.y)
	var e := goal - me.pos
	var d := e.length()
	# 相手が止まっている: 持ち場のそばにいれば止まる (少し行きすぎても、相手との間が残っていれば回り直さない)
	var near := gap_back(me.length, lead.length, spacing) if spot == Spot.ASTERN else gap_side(me.length, lead.length, spacing)
	if v < 0.5 and off < maxf(0.95 * near, minf(0.7 * me.length, 1.5 * near)):
		return {"course": me.psi, "speed": 0.0, "off": off, "hold": true}
	var want := flow + (e / d * _close(d, u, me.length / hurry, brake) if d > 0.01 else Vector2.ZERO)
	# 相手が走っている間は、引き返さずに速さを落として待つ
	if v > 1.0 and want.dot(f) < 0.3 * v:
		want += f * (0.3 * v - want.dot(f))
	var course := atan2(want.x, -want.y)
	var turn := clampf(cos(wrapf(course - me.psi, -PI, PI)), 0.3, 1.0)
	return {"course": course, "speed": minf(want.length(), vmax) * turn, "off": off, "hold": false}


## 距離 d を詰める速さ: 近くでは船の大きさに合わせてゆっくり、遠くでも止まりきれる速さまで
static func _close(d: float, u: float, length: float, brake: float) -> float:
	return minf(d / maxf(6.0 * length / maxf(u, 2.0), 12.0), 0.7 * sqrt(2.0 * brake * d))
