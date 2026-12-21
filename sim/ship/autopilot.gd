class_name Autopilot
extends Node
## 自動操船。舵輪とテレグラフを自動で動かす (画面の舵輪・テレグラフがそのまま動く)。
##   HEADING: 決めた針路を保つ (オートパイロット)。舵角 = 針路のずれ × K − 回頭の速さ × D (PD 制御)
##   NAV: 海図で選んだ目的地へ向かう。先の海を扇形に調べて陸・浅瀬をよけ、近づくと減速して止まる
## 舵輪を手で回す (A/D キー・ドラッグ) と自動操船は切れる。

enum Mode { OFF, HEADING, NAV }

signal changed

var get_ship: Callable
var telegraph: Telegraph
var wheel: HelmWheel
## Terrain (height_at) か null
var terrain: Object

var mode := Mode.OFF
## 保つ針路 [度、真方位]
var heading := 0.0
## 目的地 (世界の点)
var target := Vector3.ZERO
## 目的地へ向かうときの速さ (テレグラフの段 1〜3)
var cruise := 3
var status := ""

var _scan_t := 0.0
var _avoid := 0.0       # 陸をよけるために針路をずらしている角度 [度]
var _slow := false
var _arrived := false
var _last_o := 99


func _ready() -> void:
	wheel.manual.connect(func():
		if mode != Mode.OFF:
			set_mode(Mode.OFF)
			status = "舵輪を回したので自動操船を切りました")


func ship() -> Ship:
	return get_ship.call() if get_ship.is_valid() else null


func set_mode(m: Mode) -> void:
	mode = m
	_avoid = 0.0
	_arrived = false
	var s := ship()
	if m == Mode.HEADING and s:
		heading = roundf(s.info().heading_deg)
	if m == Mode.OFF:
		status = "手動"
	changed.emit()


## 針路を d 度変える (針路保持のとき)
func nudge(d: float) -> void:
	if mode != Mode.HEADING:
		set_mode(Mode.HEADING)
	heading = fposmod(heading + d, 360.0)
	changed.emit()


func go_to(p: Vector3) -> void:
	target = Vector3(p.x, 0.0, p.z)
	set_mode(Mode.NAV)
	_last_o = 99


static func bearing(from: Vector3, to: Vector3) -> float:
	# 北 = -Z、東 = +X
	return fposmod(rad_to_deg(atan2(to.x - from.x, -(to.z - from.z))), 360.0)


func _physics_process(delta: float) -> void:
	var s := ship()
	if s == null or mode == Mode.OFF:
		return
	var i := s.info()
	var hdg: float = i.heading_deg
	var want := heading
	if mode == Mode.NAV:
		want = _navigate(s, hdg, delta)
	_steer(s, want, hdg)


func _steer(s: Ship, want: float, hdg: float) -> void:
	var err := wrapf(want - hdg, -180.0, 180.0)
	var rate := -rad_to_deg(s.angular_velocity.y)      # 右回頭が正 [度/秒]
	var u := maxf(absf(s.speed_knots()) * 0.5144, 1.0)
	# 回頭の時定数はおよそ 船の長さ / 速さ。長い船ほど早めに当て舵を取る
	var td := clampf(0.8 * s.hull_length / u, 3.0, 40.0)
	var max_deg := minf(s.max_rudder_deg, 35.0)
	var deg := clampf(1.2 * err - 1.2 * td * rate, -max_deg, max_deg)
	# 後進中は舵の効きが逆
	if s.speed_knots() < -0.3:
		deg = -deg
	var lock := 180.0 if s.azipod else s.max_rudder_deg
	wheel.set_auto(deg / lock)


func _navigate(s: Ship, hdg: float, delta: float) -> float:
	var p := s.global_position
	var flat := Vector3(p.x, 0.0, p.z)
	var dist := flat.distance_to(target)
	var L := maxf(s.hull_length, 10.0)
	var brg := bearing(flat, target)
	var kn := s.speed_knots()
	# 速さ: 遠くは巡航、船の長さの 10 倍で半速、4 倍で微速、1.5 倍で止める (行き足が残っていれば微速後進で止める)
	var o := cruise
	if dist < 1.5 * L + 3.0 * maxf(kn, 0.0) or _arrived:
		if not _arrived:
			_arrived = true
			status = "目的地に着きました。行き足を止めています"
		o = (-2 if kn > 3.0 else -1) if kn > 0.45 else (1 if kn < -0.8 else 0)
		if absf(kn) < 0.5:
			if telegraph.order != 0:
				telegraph.set_order(0)
			status = "目的地に着きました (停止)"
			set_mode.call_deferred(Mode.HEADING)
		if o != _last_o:
			_last_o = o
			telegraph.set_order(o)
		return hdg
	elif dist < 4.0 * L + 6.0 * kn:
		o = 1
	elif dist < 10.0 * L:
		o = mini(cruise, 2)
	if _slow:
		o = mini(o, 1)
	# 段が変わったときだけ指令する (途中で人がテレグラフを動かしたら、次に段が変わるまでそれに従う)
	if o != _last_o:
		_last_o = o
		telegraph.set_order(o)
	# 先の海を調べる (1 秒に 2 回): 目的地の方向に近い順に、陸・浅瀬にかからない針路を探す
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 0.5
		_scan(s, flat, brg, minf(dist, maxf(6.0 * L, 600.0)))
	status = "目的地へ %s  針路 %03d°%s" % [_fmt(dist), roundi(fposmod(brg + _avoid, 360.0)), "  (陸・浅瀬をよけています)" if absf(_avoid) > 0.5 else ""]
	return fposmod(brg + _avoid, 360.0)


func _scan(s: Ship, p: Vector3, brg: float, look: float) -> void:
	_slow = false
	if terrain == null:
		_avoid = 0.0
		return
	var draft := s.hull_depth + s.design_waterline
	var best := 999.0
	var pref := -1.0 if _avoid < -0.5 else 1.0
	for k in 13:
		# 0, ±10, ±20 … ±60 の順 (今よけている側を先に)
		var off := ceili(k / 2.0) * 10.0 * (pref if k % 2 == 1 else -pref)
		if _clear(p, fposmod(brg + off, 360.0), look, draft):
			best = off
			break
	if best > 900.0:
		# どちらにも抜けられない: 微速にして今の向きの近くで一番遠くまで行ける方へ
		_slow = true
		status = "前方に陸・浅瀬があります"
		return
	_avoid = best


func _clear(p: Vector3, b: float, look: float, draft: float) -> bool:
	var dir := Vector3(sin(deg_to_rad(b)), 0.0, -cos(deg_to_rad(b)))
	var n := clampi(int(look / 40.0), 4, 30)
	for i in range(1, n + 1):
		var q := p + dir * look * float(i) / n
		var h: float = terrain.height_at(q)
		if is_nan(h):
			continue
		if h > 0.0:
			return false
		if h <= -1.0 and -h < draft * 1.3 + 1.0:
			return false
	return true


static func _fmt(m: float) -> String:
	return "%.0f m" % m if m < 2000.0 else "%.1f km (%.1f 海里)" % [m / 1000.0, m / 1852.0]


func mode_name() -> String:
	return ["切 (手動)", "針路保持 %03d°" % roundi(heading), "目的地へ自動航行"][mode]
