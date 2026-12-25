class_name SonarView
extends Control
## ソナーの画面。上の丸: 艦首が上。まわりに聞こえている音の方位 (S1, S2 …)、中にピンの反響と、
## 絞り込めた相手の位置と進む向き。下の帯: 音の強さを真方位 (左端・右端 = 北) ごとに並べた滝。新しい行が上。
## 相手の名前や印をタップすると、それを狙う。

const ROWS := 48
const GREEN := Color(0.45, 1.0, 0.7)
const AMBER := Color(1.0, 0.82, 0.4)

var sonar: Sonar
var torpedoes: Torpedoes

var _img: Image
var _tex: ImageTexture
var _y := 0
var _seen := -1
var _t := 0.0


func _init() -> void:
	_img = Image.create_empty(180, ROWS, false, Image.FORMAT_RGB8)
	_tex = ImageTexture.create_from_image(_img)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


func _process(delta: float) -> void:
	if not is_visible_in_tree() or sonar == null:
		return
	if sonar.rows != _seen:
		_seen = sonar.rows
		_y = (_y + ROWS - 1) % ROWS
		for i in 180:
			var v := sonar.row[i]
			_img.set_pixel(i, _y, Color(0.35 * v * v, 0.05 + 0.95 * v, 0.06 + 0.5 * v))
		_tex.update(_img)
	_t += delta
	if _t > 0.05:
		_t = 0.0
		queue_redraw()


func _radius() -> float:
	return 0.5 * size.x - 16.0


func _center() -> Vector2:
	return Vector2(0.5 * size.x, 0.5 * size.x)


func _pt(rel: Vector2, hd: float) -> Vector2:
	return _center() + rel.rotated(-hd) * (_radius() / Sonar.RANGE)


func _draw() -> void:
	var s: Ship = sonar.get_ship.call() if sonar else null
	if s == null:
		return
	var c := _center()
	var r := _radius()
	var hd := Sonar.heading_of(s)
	var me := Vector2(s.global_position.x, s.global_position.z)
	var font := get_theme_default_font()
	draw_circle(c, r + 14.0, Color(0.0, 0.09, 0.07, 0.95))
	for i in range(1, 5):
		draw_arc(c, r * i / 4.0, 0, TAU, 48, Color(GREEN, 0.22), 1.0)
	for i in 12:
		var a := Vector2.UP.rotated(i * TAU / 12.0)
		draw_line(c + a * r * (0.0 if i % 3 == 0 else 0.93), c + a * r, Color(GREEN, 0.18), 1.0)
	# 艦尾の聞こえない範囲
	var b0 := PI * 0.5 - Sonar.BAFFLE
	var fan := PackedVector2Array([c])
	for i in 9:
		fan.append(c + Vector2.from_angle(b0 + 2.0 * Sonar.BAFFLE * i / 8.0) * r)
	draw_colored_polygon(fan, Color(0, 0, 0, 0.35))
	draw_string(font, c + Vector2(4, -r + 12), "4 km", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(GREEN, 0.6))
	# ピンの輪と反響
	var pr := 0.5 * (sonar.time - sonar.ping_t) * Sonar.SOUND
	if pr < Sonar.RANGE:
		draw_arc(c, r * pr / Sonar.RANGE, 0, TAU, 64, Color(GREEN, 0.7), 2.0)
	for e in sonar.echoes:
		var q: Vector2 = e.pos - me
		if q.length() > Sonar.RANGE:
			continue
		var f := clampf(1.0 - (sonar.time - float(e.t)) / 14.0, 0.0, 1.0)
		draw_circle(_pt(q, hd), 2.6 if e.kind == "ship" else 2.0, Color(AMBER if e.kind == "ship" else GREEN, f * (1.0 if e.kind == "ship" else 0.6)))
	# 相手
	for id in sonar.contacts:
		var k: Dictionary = sonar.contacts[id]
		var col := Color(1.0, 0.45, 0.35) if id == sonar.target else AMBER
		var d := Vector2.UP.rotated(float(k.brg) - hd)
		if k.level > 0.0:
			draw_line(c + d * (r - 6.0), c + d * (r + 3.0 + 6.0 * k.level), col, 3.0)
		draw_string(font, c + d * (r - 14.0) + Vector2(-8, 4), k.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(col, 1.0 if k.level > 0.0 else 0.5))
		var est := sonar.estimate(id)
		if not est.is_empty() and (est[0] - me).length() < Sonar.RANGE:
			var p := _pt(est[0] - me, hd)
			draw_arc(p, 5.0, 0, TAU, 12, col, 1.5)
			draw_line(p, _pt(est[0] + est[1] * 120.0 - me, hd), Color(col, 0.7), 1.0)
	if torpedoes:
		for t in torpedoes.running:
			var q := Vector2(t.pos.x, t.pos.z) - me
			if q.length() < Sonar.RANGE:
				draw_circle(_pt(q, hd), 2.5, Color(1, 1, 1))
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -8), c + Vector2(4, 6), c + Vector2(-4, 6)]), GREEN)
	# 滝
	var w := _fall()
	var row_h := w.size.y / ROWS
	var n0 := ROWS - _y
	draw_texture_rect_region(_tex, Rect2(w.position, Vector2(w.size.x, n0 * row_h)), Rect2(0, _y, 180, n0))
	if _y > 0:
		draw_texture_rect_region(_tex, Rect2(w.position + Vector2(0, n0 * row_h), Vector2(w.size.x, _y * row_h)), Rect2(0, 0, 180, _y))
	draw_rect(w, Color(GREEN, 0.4), false, 1.0)
	var hx := w.position.x + w.size.x * fposmod(hd, TAU) / TAU
	draw_line(Vector2(hx, w.position.y), Vector2(hx, w.end.y), Color(1, 1, 1, 0.45), 1.0)
	for i in 4:
		draw_string(font, Vector2(w.position.x + w.size.x * i / 4.0 + 2, w.end.y + 12), ["北", "東", "南", "西"][i], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(GREEN, 0.7))


func _fall() -> Rect2:
	return Rect2(4, size.x + 6, size.x - 8, maxf(size.y - size.x - 22, 10))


func _gui_input(event: InputEvent) -> void:
	var p := Vector2.INF
	if event is InputEventScreenTouch and event.pressed:
		p = event.position
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and event.device != InputEvent.DEVICE_ID_EMULATION:
		p = event.position
	if not p.is_finite():
		return
	accept_event()
	var s: Ship = sonar.get_ship.call()
	var a := 0.0
	if _fall().has_point(p):
		a = (p.x - _fall().position.x) / _fall().size.x * TAU
	else:
		var d := p - _center()
		a = atan2(d.x, -d.y) + Sonar.heading_of(s)
	var best := deg_to_rad(20.0)
	for id in sonar.contacts:
		var off := absf(wrapf(float(sonar.contacts[id].brg) - a, -PI, PI))
		if off < best:
			best = off
			sonar.target = id
