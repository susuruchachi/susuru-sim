class_name Telegraph
extends Control
## 機関指令のテレグラフ (オリンピック級のような真鍮の丸型)。shipsim と同じ見た目・操作。
## ハンドルを指でドラッグするか、文字の所をタップして指令する。
## 指令すると、少しして機関室が応答し (赤い応答の針が追いつく)、それから機関が回転を変える。
## STAND BY (機関用意) と FINISHED WITH ENGINES (機関終了) も出せる。
## 機関終了のあとに速度を指令すると、機関を起こすのに時間がかかるので応答が遅れる。

signal order_changed(order: int)

const STEP_DEG := 30.0
const STANDBY := 4
const FWE := -4
## 応答までの時間 [秒]。機関終了のあとはこの倍数だけ遅れる
const ANSWER_DELAY := 1.3
const FWE_WAKE := 4.0
## 指令ごとの機関出力 (前進 1〜3, 後進 -1〜-3)
const THROTTLE := {3: 1.0, 2: 0.6, 1: 0.3, 0: 0.0, -1: -0.15, -2: -0.3, -3: -0.5, 4: 0.0, -4: 0.0}
const LABEL := {3: "FULL", 2: "HALF", 1: "SLOW", 0: "STOP", -1: "SLOW", -2: "HALF", -3: "FULL",
	4: "STAND BY", -4: "FINISHED"}
const JP := {3: "全速前進", 2: "半速前進", 1: "微速前進", 0: "停止", -1: "微速後進", -2: "半速後進",
	-3: "全速後進", 4: "スタンバイ", -4: "機関終了"}

const BRASS := Color(0.78, 0.6, 0.24)
const BRASS_LIGHT := Color(0.93, 0.78, 0.4)
const BRASS_DARK := Color(0.5, 0.36, 0.1)
const FACE := Color(0.97, 0.95, 0.88)
const INK := Color(0.12, 0.1, 0.08)
const RED := Color(0.75, 0.1, 0.08)
const NAVY := Color(0.15, 0.25, 0.55)

var ship: Ship
## 船橋の指令と、機関室の応答
var order := 0
var answer := 0
var _answer_at := -1.0
var _was_fwe := false
var _handle_deg := 0.0     # ハンドルの見た目の角度 (ドラッグ中は指に付いてくる)
var _drag := -2            # ドラッグ中の指 (-1 = マウス, -2 = なし)
var _answer_deg := 0.0
var _time := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(190, 210)


func set_order(o: int) -> void:
	o = clampi(o, FWE, STANDBY)
	_handle_deg = _deg_of(o)
	if o == order:
		queue_redraw()
		return
	order = o
	var delay := ANSWER_DELAY * (FWE_WAKE if _was_fwe and o != FWE else 1.0)
	_answer_at = _time + delay
	order_changed.emit(o)
	queue_redraw()


## 一段ずつ (キーボードの W/S)
func step(d: int) -> void:
	var o := order
	if o == STANDBY or o == FWE:
		o = 0
	set_order(clampi(o + d, -3, 3))


func _process(delta: float) -> void:
	_time += delta
	if _answer_at >= 0.0 and _time >= _answer_at:
		_answer_at = -1.0
		answer = order
		_was_fwe = answer == FWE
		if ship:
			ship.throttle_cmd = THROTTLE[answer]
	var target := _deg_of(answer)
	if not is_equal_approx(_answer_deg, target):
		_answer_deg = move_toward(_answer_deg, target, 240.0 * delta)
		queue_redraw()


func _deg_of(o: int) -> float:
	return -float(o) * STEP_DEG


func _center() -> Vector2:
	return Vector2(size.x * 0.5, size.y * 0.55)


func _radius() -> float:
	return minf(size.x * 0.5, size.y * 0.45) * 0.92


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
	if pressed:
		if pos.distance_to(_center()) > _radius() * 1.25:
			return
		_drag = idx
		_follow_pointer(pos)
		accept_event()
	elif idx == _drag:
		if released:
			_drag = -2
			# 一番近い位置に入れる
			set_order(roundi(-_handle_deg / STEP_DEG))
		else:
			_follow_pointer(pos)
		accept_event()


func _follow_pointer(pos: Vector2) -> void:
	var d := pos - _center()
	if d.length() < 4.0:
		return
	# 真上 = 0 度、時計回りが正
	var a := rad_to_deg(atan2(d.x, -d.y))
	_handle_deg = clampf(a, -STEP_DEG * 4.0, STEP_DEG * 4.0)
	queue_redraw()


func _draw() -> void:
	var c := _center()
	var r := _radius()
	var font := get_theme_default_font()

	# 真鍮の縁
	draw_circle(c, r * 1.02, BRASS_DARK)
	draw_circle(c, r, BRASS)
	draw_arc(c, r * 0.95, PI * 1.1, PI * 1.75, 32, BRASS_LIGHT, r * 0.05, true)
	draw_circle(c, r * 0.89, BRASS_DARK)
	draw_circle(c, r * 0.87, FACE)
	for i in 8:
		var a := TAU * (i + 0.5) / 8.0
		draw_circle(c + Vector2(cos(a), sin(a)) * r * 0.935, r * 0.022, BRASS_DARK)

	# 今の指令の区画を淡く塗る
	_wedge(c, r * 0.86, _deg_of(order) - STEP_DEG * 0.5, _deg_of(order) + STEP_DEG * 0.5, Color(1.0, 0.88, 0.55, 0.65))

	# 区切り線
	for k in range(-4, 5):
		var a := deg_to_rad((k + 0.5) * STEP_DEG)
		if absf(k + 0.5) > 4.0:
			continue
		var dir := Vector2(sin(a), -cos(a))
		draw_line(c + dir * r * 0.5, c + dir * r * 0.86, Color(0.45, 0.42, 0.38), maxf(1.0, r * 0.012), true)

	# 文字盤の文字 (円に沿って)
	for o in [3, 2, 1, 0, -1, -2, -3]:
		var col := INK if o >= 0 else RED
		_arc_text(font, LABEL[o], c, r * 0.73, _deg_of(o), int(r * 0.12), col)
	_arc_text(font, "STAND BY", c, r * 0.74, _deg_of(STANDBY), int(r * 0.085), NAVY)
	_arc_text(font, "FINISHED", c, r * 0.74, _deg_of(FWE), int(r * 0.085), NAVY)
	var fs := int(r * 0.11)
	_text_centered(font, "AHEAD", c + Vector2(-r * 0.36, -r * 0.18), fs, INK)
	_text_centered(font, "ASTERN", c + Vector2(r * 0.36, -r * 0.18), fs, RED)
	_text_centered(font, "ENGINE ROOM", c + Vector2(0, r * 0.5), int(r * 0.1), Color(0.3, 0.26, 0.2))
	_text_centered(font, JP[order], c + Vector2(0, r * 0.68), int(r * 0.1), Color(0.3, 0.26, 0.2))

	# 機関室の応答の針 (赤)
	var ad := deg_to_rad(_answer_deg)
	var adir := Vector2(sin(ad), -cos(ad))
	draw_line(c, c + adir * r * 0.5, RED, maxf(2.0, r * 0.03), true)

	# ハンドル (黒い針) と、縁の外の握り
	var hd := deg_to_rad(_handle_deg)
	var dir := Vector2(sin(hd), -cos(hd))
	var side := Vector2(-dir.y, dir.x)
	draw_colored_polygon(PackedVector2Array([
		c + side * r * 0.07, c + dir * r * 0.62 + side * r * 0.02,
		c + dir * r * 0.62 - side * r * 0.02, c - side * r * 0.07]), INK)
	draw_line(c + dir * r * 0.98, c + dir * r * 1.12, BRASS, r * 0.07, true)
	draw_circle(c + dir * r * 1.16, r * 0.1, Color(0.35, 0.13, 0.06))
	draw_circle(c + dir * r * 1.16 + Vector2(-0.3, -0.3) * r * 0.1, r * 0.035, Color(0.6, 0.3, 0.18))
	draw_circle(c, r * 0.12, BRASS_DARK)
	draw_circle(c, r * 0.1, BRASS)
	draw_circle(c + Vector2(-0.03, -0.03) * r, r * 0.04, BRASS_LIGHT)


func _wedge(c: Vector2, r: float, a0: float, a1: float, col: Color) -> void:
	var pts := PackedVector2Array([c])
	for i in 13:
		var a := deg_to_rad(lerpf(a0, a1, i / 12.0))
		pts.append(c + Vector2(sin(a), -cos(a)) * r)
	draw_colored_polygon(pts, col)


func _arc_text(font: Font, text: String, c: Vector2, radius: float, deg: float, fs: int, col: Color) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_set_transform(c, deg_to_rad(deg))
	draw_string(font, Vector2(-w * 0.5, -radius + fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	draw_set_transform(Vector2.ZERO)


func _text_centered(font: Font, text: String, p: Vector2, fs: int, col: Color) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(font, p + Vector2(-w * 0.5, fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
