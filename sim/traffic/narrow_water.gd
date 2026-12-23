class_name NarrowWater
extends RefCounted
## 川・水路のような狭い所での避航に使う、岸の調べもの。自船 (CollisionAvoider) とほかの船 (Traffic) で共用。
## - 相手との間に陸があって、出会う所でも陸で隔てられているか (隣の川の船には反応しない)
## - 左右の岸までの幅と、右側へ寄る量 (海上衝突予防法 9 条: 狭い水道では右側端に寄る)

## これより広ければ、狭い水路として扱わない [m]
const WIDE := 600.0
const REACH := 400.0
const STEP := 10.0

## height_at を持つもの (Terrain) か null
var terrain: Object
## 防波堤の線 (WaterMap) か null
var walls: WaterMap
var draft := 1.0


func _init(t: Object, d: float, w: WaterMap = null) -> void:
	terrain = t
	draft = d
	walls = w


func _height(q: Vector2) -> float:
	if PanamaCanal.near and PanamaCanal.on_channel(q):
		return NAN
	return terrain.height_at(Vector3(q.x, 0.0, q.y))


## 船が通れる深さの水か (地形がまだ無い所は通れるとみなす)
func passable(q: Vector2) -> bool:
	var h := _height(q)
	return is_nan(h) or (h <= 0.0 and (h > -1.0 or -h > draft * 1.2 + 1.0))


## a と b の間に陸か防波堤があるか
func land_between(a: Vector2, b: Vector2) -> bool:
	if terrain == null:
		return false
	if walls and walls.wall_cross(a, b):
		return true
	# 2 本の川を分ける堤防 (幅 20〜30 m) を飛び越さない細かさで。遠いときは粗く
	var n := clampi(ceili(a.distance_to(b) / STEP), 1, 400)
	for i in range(1, n):
		var h := _height(a.lerp(b, float(i) / n))
		if not is_nan(h) and h > 0.0:
			return true
	return false


## 今も、一番近づくときも、陸で隔てられているか。
## p, o: 今の自分と相手、m, q: 一番近づくときの自分と相手
func separated(p: Vector2, o: Vector2, m: Vector2, q: Vector2) -> bool:
	return land_between(p, o) and (land_between(o, q) or land_between(m, q))


## dir へ進むときの左右の岸 (浅瀬) までの距離 (x = 左、y = 右)。今の所と少し先の狭い方
func width(p: Vector2, dir: Vector2, ahead: float) -> Vector2:
	if terrain == null:
		return Vector2(REACH, REACH)
	var right := Vector2(-dir.y, dir.x)
	var out := Vector2(REACH, REACH)
	for a: float in [0.0, ahead]:
		var c := p + dir * a
		# 先が曲がっていて陸なら、今の所だけで決める
		if a > 0.0 and (not passable(c) or land_between(p, c)):
			break
		out.x = minf(out.x, _reach(c, -right))
		out.y = minf(out.y, _reach(c, right))
	return out


func _reach(c: Vector2, side: Vector2) -> float:
	var wall: bool = walls != null and walls.wall_cross(c, c + side * REACH)
	var d := STEP
	while d < REACH:
		if not passable(c + side * d) or (wall and walls.wall_cross(c, c + side * d)):
			return d - STEP * (0.25 if passable(c + side * (d - STEP * 0.5)) else 0.75)
		d += STEP
	return REACH


## 2 隻が触れずに並べる、中心どうしの最小の間隔 [m]
static func touch_gap(a: NavRules.Vessel, b: NavRules.Vessel) -> float:
	return 0.65 * (a.beam + b.beam) + 4.0


## 狭い所で保つ間隔: 幅の 4 割 (両方が右寄りの 1/4 を通ると幅の半分だけ離れる)
static func safe_gap(a: NavRules.Vessel, b: NavRules.Vessel, free: float) -> float:
	return maxf(0.4 * free, touch_gap(a, b))


## 行き合う船とどちら側へ寄るか: 右 (左舷対左舷) = 1、左 = -1。
## ふつうは右側通行。もう右舷対右舷で並べるだけ横に離れているときは、相手の前を横切らずそのまま通る。
## 両方の船が同じ式で決めるので、答えも必ず同じになる
static func meet_side(me: NavRules.Vessel, o: NavRules.Vessel) -> int:
	var axis := (Vector2(sin(me.psi), -cos(me.psi)) - Vector2(sin(o.psi), -cos(o.psi))).normalized()
	var at := (o.pos - me.pos).dot(Vector2(-axis.y, axis.x))
	var gap := touch_gap(me, o)
	var far := me.pos.distance_to(o.pos) > 20.0 * (at + gap)
	return -1 if at > gap and not far else 1


## 今の位置から右へどれだけ寄るか [m] (左は負)。w: width() の結果
## prefer: いま通ろうとしている側 (右 = 1、左 = -1、まだ = 0)。途中で迷って行ったり来たりしない
## 行き合う相手とは水路の右寄り 1/4 へ。止まっている船・追い越す船は、すき間の広い側の真ん中へ
static func lateral(me: NavRules.Vessel, o: NavRules.Vessel, w: Vector2, dir: Vector2, meeting: bool, prefer := 0) -> float:
	# 船は急に曲がれないので、今の船首のまま少し進んだ所で測る (岸や相手へ向いているうちに早めに戻す)
	var lead := 0.8 * me.length * sin(dir.angle_to(Vector2(sin(me.psi), -cos(me.psi))))
	w += Vector2(lead, -lead)
	var keep := maxf(0.25 * (w.x + w.y), 0.8 * me.beam + 3.0)
	var to_right := _beside(w.y, keep)
	if meeting and o.vel.length() > 0.5:
		return to_right if prefer >= 0 else -_beside(w.x, keep)
	var at := (o.pos - me.pos).dot(Vector2(-dir.y, dir.x)) - lead
	var gap_r := w.y - at - 0.5 * o.beam
	var gap_l := w.x + at - 0.5 * o.beam
	var use_right := (meeting and gap_r > 1.6 * me.beam + 4.0) or gap_r >= gap_l
	if prefer != 0 and (gap_r if prefer > 0 else gap_l) > 1.6 * me.beam + 4.0:
		use_right = prefer > 0
	if use_right:
		return at + 0.5 * o.beam + 0.5 * gap_r
	return at - 0.5 * o.beam - 0.5 * gap_l


## 岸まで room のとき、岸から keep の所へ寄る量。もう寄っていればそのまま、寄りすぎなら少し離れる
static func _beside(room: float, keep: float) -> float:
	return room - keep if room > keep else minf(room - 0.6 * keep, 0.0)


## 横へ lat [m] 寄るための針路のずらし [rad]
static func lateral_angle(lat: float, length: float) -> float:
	return clampf(atan2(lat, maxf(1.8 * length, 60.0)), deg_to_rad(-35.0), deg_to_rad(35.0))


## 進む向き dir に対して、相手がどちらを向いているか: 向かってくる = -1、同じ向き = 1、横切る = 0
static func flow(dir: Vector2, o: NavRules.Vessel) -> int:
	var a := absf(dir.angle_to(Vector2(sin(o.psi), -cos(o.psi))))
	return -1 if a > deg_to_rad(110.0) else (1 if a < deg_to_rad(50.0) else 0)
