class_name HelmWheel
extends Control
## 古典的な木の舵輪と、その上の舵角計。shipsim と同じ見た目・操作。
## 指で回した角度のまま止まる (本物の舵輪と同じ。手を離しても戻らない)。
## 舵は舵取機の速さで舵輪の指示へ追いつき、舵角計に実際の舵角が出る。
## 舵輪のどこでもダブルタップすると舵中央 (ミジップ, 0°) に戻る。

## 片側いっぱいまで回す角度 [度]。1周半で舵いっぱい (shipsim の「軽く」と同じ)
const LOCK_DEG := 540.0
const CENTER_RATE := 1080.0
## ダブルタップの判定: 2回のタップの間隔 [秒]、1回のタップの長さ [秒]・動いてよい距離 [px]
const DOUBLE_TAP_SEC := 0.45
const TAP_SEC := 0.35
const TAP_MOVE_PX := 18.0
const TEXT := "BROWN'S PATENT TELEMOTOR ROSEBANK IRONWORKS EDINBURGH"

const WOOD := Color(0.45, 0.24, 0.1)
const WOOD_DARK := Color(0.28, 0.13, 0.05)
const WOOD_LIGHT := Color(0.62, 0.36, 0.16)
const BRASS := Color(0.78, 0.6, 0.24)
const BRASS_LIGHT := Color(0.93, 0.78, 0.4)
const BRASS_DARK := Color(0.5, 0.36, 0.1)

var ship: Ship
var wheel_deg := 0.0
var _drag := -2
var _last_angle := 0.0
var _last_tap := -10.0
var _last_tap_pos := Vector2.ZERO
var _press_time := 0.0
var _press_pos := Vector2.ZERO
var _press_wheel := 0.0
var _centering := false
var _time := 0.0
var _shown_rudder := 999.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(200, 250)


## 舵輪の指示 (-1 〜 1)
func command() -> float:
	return clampf(wheel_deg / LOCK_DEG, -1.0, 1.0)


## キーボードで回す (dir: -1 左 / +1 右)
func turn_by_key(dir: float, delta: float) -> void:
	_centering = false
	wheel_deg = clampf(wheel_deg + dir * LOCK_DEG * 1.2 * delta, -LOCK_DEG, LOCK_DEG)
	queue_redraw()


func midships() -> void:
	_centering = true


func _process(delta: float) -> void:
	_time += delta
	if _centering:
		wheel_deg = move_toward(wheel_deg, 0.0, CENTER_RATE * delta)
		if is_zero_approx(wheel_deg):
			_centering = false
		queue_redraw()
	if ship:
		ship.rudder_cmd = command()
		if absf(ship.rudder - _shown_rudder) > 0.001:
			_shown_rudder = ship.rudder
			queue_redraw()


func _wheel_center() -> Vector2:
	return Vector2(size.x * 0.5, size.y - _wheel_radius() * 1.02)


func _wheel_radius() -> float:
	return minf(size.x * 0.5, size.y * 0.4) * 0.96


func _gui_input(event: InputEvent) -> void:
	var pos := Vector2.INF
	var pressed := false
	var released := false
	var idx := -2
	if event is InputEventScreenTouch:
		idx = event.index
		pos = event.position
		pressed = event.pressed
		released = not event.pressed
	elif event is InputEventScreenDrag:
		idx = event.index
		pos = event.position
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT \
			and event.device != InputEvent.DEVICE_ID_EMULATION:
		idx = -1
		pos = event.position
		pressed = event.pressed
		released = not event.pressed
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		idx = -1
		pos = event.position
	else:
		return
	var c := _wheel_center()
	if pressed:
		var dist := pos.distance_to(c)
		if dist > _wheel_radius() * 1.1:
			return
		accept_event()
		# 舵輪のどこでも、ダブルタップで舵中央 (0°) に戻す
		if _time - _last_tap < DOUBLE_TAP_SEC and pos.distance_to(_last_tap_pos) < _wheel_radius() * 0.6:
			_last_tap = -10.0
			_drag = -2
			midships()
			return
		_drag = idx
		_centering = false
		_press_time = _time
		_press_pos = pos
		_press_wheel = wheel_deg
		_last_angle = _angle_at(pos)
	elif idx == _drag:
		if released:
			_drag = -2
			# 短く軽く触れただけなら「タップ」。回った分は戻す (ダブルタップの1回目で舵が動かないように)
			if _time - _press_time < TAP_SEC and pos.distance_to(_press_pos) < TAP_MOVE_PX:
				wheel_deg = _press_wheel
				_last_tap = _time
				_last_tap_pos = pos
				queue_redraw()
			else:
				_last_tap = -10.0
		else:
			var a := _angle_at(pos)
			var d := wrapf(a - _last_angle, -180.0, 180.0)
			_last_angle = a
			# 中心のすぐ近くは角度が暴れるので回さない
			if pos.distance_to(c) > _wheel_radius() * 0.15:
				wheel_deg = clampf(wheel_deg + d, -LOCK_DEG, LOCK_DEG)
				queue_redraw()
		accept_event()


func _angle_at(pos: Vector2) -> float:
	var d := pos - _wheel_center()
	return rad_to_deg(atan2(d.x, -d.y))


func _draw() -> void:
	var font := get_theme_default_font()
	var c := _wheel_center()
	var r := _wheel_radius()
	_draw_gauge(font, Vector2(c.x, c.y - r * 1.2), r * 0.5)

	var rot := deg_to_rad(wheel_deg)
	# 8本のスポーク (縁の外に握り)
	for i in 8:
		var a := rot + TAU * i / 8.0
		var dir := Vector2(sin(a), -cos(a))
		var side := Vector2(-dir.y, dir.x)
		draw_line(c + dir * r * 0.12, c + dir * r * 0.66, WOOD, r * 0.06, true)
		# 握り: 少しふくらんだ木の棒と真鍮の口金
		var p0 := c + dir * r * 0.8
		draw_line(p0, c + dir * r * 0.84, BRASS, r * 0.075, true)
		draw_colored_polygon(PackedVector2Array([
			c + dir * r * 0.84 + side * r * 0.035, c + dir * r * 0.92 + side * r * 0.055,
			c + dir * r * 0.99 + side * r * 0.03, c + dir * r * 1.0 - side * r * 0.03,
			c + dir * r * 0.92 - side * r * 0.055, c + dir * r * 0.84 - side * r * 0.035]),
			BRASS_LIGHT if i == 0 else WOOD_LIGHT)
		draw_circle(c + dir * r * 1.0, r * 0.03, WOOD_DARK if i != 0 else BRASS)
	# 木の輪と、刻印のある真鍮の帯
	draw_arc(c, r * 0.72, 0.0, TAU, 72, WOOD_DARK, r * 0.2, true)
	draw_arc(c, r * 0.72, 0.0, TAU, 72, WOOD, r * 0.16, true)
	draw_arc(c, r * 0.72, 0.0, TAU, 72, BRASS, r * 0.11, true)
	draw_arc(c, r * 0.665, 0.0, TAU, 72, BRASS_DARK, maxf(1.0, r * 0.008), true)
	draw_arc(c, r * 0.775, 0.0, TAU, 72, BRASS_DARK, maxf(1.0, r * 0.008), true)
	_ring_text(font, TEXT + "  ◆  ", c, r * 0.72, rot, int(r * 0.075), WOOD_DARK)
	# 真ん中のハブ
	draw_circle(c, r * 0.17, BRASS_DARK)
	draw_circle(c, r * 0.15, BRASS)
	draw_circle(c, r * 0.08, BRASS_DARK)
	draw_circle(c + Vector2(-0.04, -0.04) * r, r * 0.04, BRASS_LIGHT)


## 舵角計: 左 PORT (赤)、右 STBD (緑)、針は実際の舵角
func _draw_gauge(font: Font, c: Vector2, r: float) -> void:
	var pts := PackedVector2Array()
	for i in 25:
		var a := PI + PI * i / 24.0
		pts.append(c + Vector2(cos(a), sin(a)) * r * 1.08)
	pts.append(c + Vector2(r * 1.08, r * 0.4))
	pts.append(c + Vector2(-r * 1.08, r * 0.4))
	draw_colored_polygon(pts, Color(0.05, 0.08, 0.12, 0.85))
	draw_arc(c, r * 0.9, PI, PI * 1.5, 24, Color(0.85, 0.15, 0.12), r * 0.1, true)
	draw_arc(c, r * 0.9, PI * 1.5, TAU, 24, Color(0.15, 0.7, 0.25), r * 0.1, true)
	for k in range(-7, 8):
		var a := PI * 1.5 + k * PI / 14.0
		var dir := Vector2(cos(a), sin(a))
		draw_line(c + dir * r * (0.7 if k % 7 == 0 else 0.78), c + dir * r * 0.84, Color(0.85, 0.88, 0.9), 1.0, true)
	var fs := int(r * 0.22)
	draw_string(font, c + Vector2(-r * 0.98, r * 0.3), "PORT", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	var w := font.get_string_size("STBD", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(font, c + Vector2(r * 0.98 - w, r * 0.3), "STBD", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	var deg := 0.0
	var max_deg := 35.0
	if ship:
		max_deg = ship.max_rudder_deg
		deg = ship.rudder * max_deg
	var txt := "%d°" % roundi(absf(deg))
	var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(font, c + Vector2(-tw * 0.5, -r * 0.3), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	var na := PI * 1.5 + deg / max_deg * PI * 0.5
	var nd := Vector2(cos(na), sin(na))
	draw_line(c, c + nd * r * 0.92, Color.WHITE, maxf(2.0, r * 0.05), true)
	draw_circle(c, r * 0.07, Color.WHITE)


func _ring_text(font: Font, text: String, c: Vector2, radius: float, rot: float, fs: int, col: Color) -> void:
	# 文字を輪に沿って並べる (文字の幅で間隔を決め、1周に収まるよう詰める)
	var widths: Array[float] = []
	var total := 0.0
	for ch in text:
		var w := font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		widths.append(w)
		total += w
	var circ := TAU * radius
	var k := circ / maxf(total, 1.0)
	var a := rot
	for i in text.length():
		var w := widths[i] * k
		var mid := a + (w * 0.5) / radius
		draw_set_transform(c + Vector2(sin(mid), -cos(mid)) * radius, mid)
		draw_string(font, Vector2(-widths[i] * 0.5, fs * 0.35), text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
		a += w / radius
	draw_set_transform(Vector2.ZERO)
