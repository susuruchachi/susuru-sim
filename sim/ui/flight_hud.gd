class_name FlightHud
extends Control
## 飛行機の計器と操作。真ん中の下に計器 (速度・姿勢・高度・方位・着陸の案内)、左下に出力のレバーと
## フラップ・脚などのボタン、右下に操縦桿と方向舵。指でもマウスでも動かせる (キーは Flight)。

const LINE := Color(0.88, 0.97, 1.0)
const GREEN := Color(0.35, 1.0, 0.5)
const AMBER := Color(1.0, 0.8, 0.35)
const RED := Color(1.0, 0.4, 0.35)

var flight: Flight
var _stick: Pad
var _pedal: Pad
var _lever: Pad
var _dial: Control
var _btns := {}
var _box: GridContainer
var _again: Button
var _t := 0.0
var _app := {}
var _rows := 3
var _app_t := 0.0
var _scale := 1.0
## 下に空ける高さ (キーの説明の行)
var foot := 0.0


## 指で動かす板。値は -1〜1 (x は右、y は上)。spring なら離すと戻る
class Pad extends Control:
	signal moved(v: Vector2)
	var value := Vector2.ZERO
	var spring := true
	var paint: Callable
	var _finger := -9

	func _gui_input(event: InputEvent) -> void:
		var idx := -1
		var down := false
		var up := false
		if event is InputEventScreenTouch:
			idx = event.index
			down = event.pressed
			up = not event.pressed
		elif event is InputEventScreenDrag:
			idx = event.index
		elif event.device == InputEvent.DEVICE_ID_EMULATION:
			return
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			down = event.pressed
			up = not event.pressed
		elif not event is InputEventMouseMotion:
			return
		if down and _finger == -9:
			_finger = idx
		if idx != _finger:
			return
		accept_event()
		if up:
			release()
			return
		var h := size * 0.5
		var v: Vector2 = (event.position - h) / (h * 0.8)
		value = Vector2(v.x, -v.y).clamp(-Vector2.ONE, Vector2.ONE)
		moved.emit(value)
		queue_redraw()

	func release() -> void:
		_finger = -9
		if spring:
			value = Vector2.ZERO
			moved.emit(value)
		queue_redraw()

	func held() -> bool:
		return _finger != -9

	func _draw() -> void:
		paint.call(self)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false


func _ready() -> void:
	_stick = _pad(true, _paint_stick)
	_stick.moved.connect(func(v: Vector2):
		# 真ん中は鈍く、下へ引くと機首上げ (操縦桿と同じ)
		flight.touch_stick = Vector2(v.x * absf(v.x) * 0.5 + v.x * 0.5, -(v.y * absf(v.y) * 0.5 + v.y * 0.5)))
	_pedal = _pad(true, _paint_pedal)
	_pedal.moved.connect(func(v: Vector2): flight.touch_pedal = v.x)
	_lever = _pad(false, _paint_lever)
	_lever.moved.connect(func(v: Vector2):
		if flight.plane:
			flight.plane.throttle = clampf(v.y * 0.5 + 0.5, 0.0, 1.0))
	_dial = Control.new()
	_dial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dial.draw.connect(_paint_dial)
	add_child(_dial)
	_box = GridContainer.new()
	_box.columns = 2
	_box.add_theme_constant_override("h_separation", 6)
	_box.add_theme_constant_override("v_separation", 6)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)
	_button("flap_up", "フラップ −", func(): flight.set_flaps(flight.plane.flaps - 0.25))
	_button("flap_dn", "フラップ ＋", func(): flight.set_flaps(flight.plane.flaps + 0.25))
	_button("gear", "脚", func(): flight.toggle_gear())
	var br := _button("brake", "ブレーキ", func(): pass)
	br.button_down.connect(func(): flight.touch_brake = true)
	br.button_up.connect(func(): flight.touch_brake = false)
	_button("spoiler", "スポイラー", func(): flight.toggle_spoiler())
	_button("reverse", "逆噴射", func(): flight.toggle_reverse())
	for i in range(1, 5):
		_button("grp%d" % i, "エンジン %d" % i, func(): flight.toggle_group(i))
	_again = Button.new()
	_again.text = "もう一度"
	_again.focus_mode = Control.FOCUS_NONE
	_again.custom_minimum_size = Vector2(160, 52)
	_again.add_theme_font_size_override("font_size", 20)
	_again.pressed.connect(func(): flight.restart())
	_again.visible = false
	add_child(_again)
	visibility_changed.connect(func():
		if not visible:
			for p: Pad in [_stick, _pedal]:
				p.release()
			flight.touch_brake = false)


func _pad(spring: bool, paint: Callable) -> Pad:
	var p := Pad.new()
	p.spring = spring
	p.paint = paint
	add_child(p)
	return p


func _button(key: String, text: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func():
		if flight.plane:
			f.call())
	for s in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.04, 0.1, 0.16, 0.78) if s != "pressed" else Color(0.1, 0.25, 0.35, 0.9)
		sb.border_color = Color(0.7, 0.85, 1.0, 0.5)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(6)
		b.add_theme_stylebox_override(s, sb)
	_box.add_child(b)
	_btns[key] = b
	return b


## c: 操作部の倍率 (UiScale の control)
func fit(c: float) -> void:
	_scale = c
	var s := size - Vector2(0.0, foot)
	_put(_lever, Vector2(20 * c, s.y - 222 * c), Vector2(66, 200) * c)
	_box.position = Vector2(96 * c, s.y - (22 + 46 * _rows) * c)
	for k in _btns:
		_btns[k].custom_minimum_size = Vector2(84, 40) * c
		_btns[k].add_theme_font_size_override("font_size", int(14 * c))
	_box.size = Vector2.ZERO
	_put(_stick, Vector2(s.x - 190 * c, s.y - 236 * c), Vector2(170, 170) * c)
	_put(_pedal, Vector2(s.x - 190 * c, s.y - 58 * c), Vector2(170, 44) * c)
	var left := 290.0 * c
	var right := s.x - 204.0 * c
	var w := minf(right - left, 330.0 * c)
	if w >= 200.0 * c:
		_put(_dial, Vector2((left + right - w) * 0.5, s.y - w * 0.47 - 14.0 * c), Vector2(w, w * 0.47))
	else:
		# 縦長の画面: 操作の上に置く
		w = minf(s.x - 20.0, 330.0 * c)
		_put(_dial, Vector2((s.x - w) * 0.5, s.y - 250.0 * c - w * 0.47), Vector2(w, w * 0.47))
	_again.position = Vector2(s.x * 0.5 - 80, s.y * 0.42)


func _put(c: Control, p: Vector2, sz: Vector2) -> void:
	c.position = p
	c.size = sz
	c.queue_redraw()


func _process(delta: float) -> void:
	if not visible or flight == null or flight.plane == null:
		return
	_t -= delta
	_app_t -= delta
	var p := flight.plane
	if _app_t <= 0.0:
		_app_t = 0.25
		_app = Airports.approach(p.global_position, -p.global_basis.z) if not p.on_ground else {}
	if _t > 0.0:
		return
	_t = 1.0 / 30.0
	if not _lever.held():
		_lever.value = Vector2(0.0, p.throttle * 2.0 - 1.0)
	for c: Control in [_dial, _lever, _stick, _pedal]:
		c.queue_redraw()
	_state("gear", ("脚 出" if p.gear_pos > 0.99 else "脚 入" if p.gear_pos < 0.01 else "脚 …"), p.gear_down)
	_state("flap_dn", "フラップ ＋", p.flaps > 0.01)
	_state("flap_up", "フラップ %d" % roundi(p.flaps * 100.0) if p.flaps > 0.01 else "フラップ −", false)
	_state("spoiler", "スポイラー", p.spoiler)
	_state("reverse", "逆噴射", p.reverse)
	_state("brake", "ブレーキ", p.brake)
	_btns["gear"].visible = p.spec.retract
	var gs := p.spec.groups()
	var rows := 3
	for i in range(1, 5):
		_btns["grp%d" % i].visible = gs.size() > 1 and gs.has(i)
		_state("grp%d" % i, "エンジン %d" % i, p.group_on[i])
	if gs.size() > 1:
		rows += ceili(gs.size() * 0.5)
	if rows != _rows:
		_rows = rows
		fit(_scale)
	_again.visible = p.wrecked or p.in_water


func _state(k: String, text: String, on: bool) -> void:
	var b: Button = _btns[k]
	if b.text != text:
		b.text = text
	b.modulate = Color(0.6, 1.0, 0.7) if on else Color.WHITE


# ---------------------------------------------------------------- 描く

func _back(c: Control, r: Rect2, rad := 8.0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.62)
	sb.set_corner_radius_all(int(rad))
	c.draw_style_box(sb, r)


func _paint_stick(c: Control) -> void:
	if flight == null or flight.plane == null:
		return
	var h := c.size * 0.5
	c.draw_circle(h, h.x, Color(0.04, 0.1, 0.16, 0.5))
	c.draw_arc(h, h.x - 1.0, 0.0, TAU, 48, Color(0.7, 0.85, 1.0, 0.5), 1.5, true)
	c.draw_line(Vector2(h.x, h.y * 0.2), Vector2(h.x, h.y * 1.8), Color(1, 1, 1, 0.15))
	c.draw_line(Vector2(h.x * 0.2, h.y), Vector2(h.x * 1.8, h.y), Color(1, 1, 1, 0.15))
	var s := flight.plane.stick
	c.draw_circle(h + Vector2(s.x, s.y) * h * 0.7, h.x * 0.24, Color(0.35, 0.75, 1.0, 0.75))
	var f := get_theme_default_font()
	var fs := int(h.x * 0.15)
	c.draw_string(f, Vector2(0, h.y * 1.9), "引く＝機首上げ", HORIZONTAL_ALIGNMENT_CENTER, c.size.x, fs, Color(1, 1, 1, 0.55))


func _paint_pedal(c: Control) -> void:
	if flight == null or flight.plane == null:
		return
	_back(c, Rect2(Vector2.ZERO, c.size))
	var h := c.size * 0.5
	c.draw_line(Vector2(h.x * 0.2, h.y), Vector2(h.x * 1.8, h.y), Color(1, 1, 1, 0.3), 2.0)
	c.draw_line(Vector2(h.x, h.y * 0.5), Vector2(h.x, h.y * 1.5), Color(1, 1, 1, 0.3), 2.0)
	c.draw_circle(Vector2(h.x * (1.0 + 0.8 * flight.plane.pedal), h.y), h.y * 0.55, Color(0.35, 0.75, 1.0, 0.75))
	c.draw_string(get_theme_default_font(), Vector2(6, h.y * 0.75), "方向舵", HORIZONTAL_ALIGNMENT_LEFT, -1, int(h.y * 0.5), Color(1, 1, 1, 0.55))


func _paint_lever(c: Control) -> void:
	if flight == null or flight.plane == null:
		return
	var p := flight.plane
	_back(c, Rect2(Vector2.ZERO, c.size))
	var s := c.size
	var y0 := s.y * 0.9
	var y1 := s.y * 0.1
	var x := s.x * 0.5
	c.draw_rect(Rect2(x - 4, y1, 8, y0 - y1), Color(0, 0, 0, 0.5))
	c.draw_rect(Rect2(x - 4, lerpf(y0, y1, p.spool), 8, (y0 - y1) * p.spool), AMBER if p.reverse else GREEN)
	var y := lerpf(y0, y1, p.throttle)
	c.draw_rect(Rect2(s.x * 0.14, y - s.y * 0.05, s.x * 0.72, s.y * 0.1), Color(0.85, 0.9, 0.95))
	var fs := int(s.x * 0.21)
	c.draw_string(get_theme_default_font(), Vector2(0, y + fs * 0.35), "%d%%" % roundi(p.throttle * 100.0), HORIZONTAL_ALIGNMENT_CENTER, s.x, fs, Color.BLACK)
	c.draw_string(get_theme_default_font(), Vector2(0, s.y * 0.07), "出力", HORIZONTAL_ALIGNMENT_CENTER, s.x, fs, Color(1, 1, 1, 0.7))


func _paint_dial() -> void:
	if flight == null or flight.plane == null:
		return
	var c := _dial
	var p := flight.plane
	var i := p.info()
	var s := c.size
	var f := get_theme_default_font()
	_back(c, Rect2(Vector2.ZERO, s))
	var fs := int(s.y * 0.115)
	var big := int(s.y * 0.2)
	var o := Vector2(s.x * 0.5, s.y * 0.54)
	var r := s.y * 0.36
	# ---- 姿勢 (空と地面) ----
	var bank := deg_to_rad(float(i.bank_deg))
	var pit: float = i.pitch_deg
	var k := r / 28.0       # 1 度の画素
	var up := Vector2(sin(-bank), -cos(bank))
	var rt := Vector2(cos(bank), sin(-bank))
	c.draw_circle(o, r, Color(0.2, 0.5, 0.85))
	var off := clampf(-pit * k, -r * 0.98, r * 0.98)     # 地平線の、真ん中からのずれ (上が正)
	var hw := sqrt(maxf(r * r - off * off, 0.0))
	var m := o + up * off
	var pts := PackedVector2Array()
	var a0 := (rt * hw + up * off).angle()
	var sweep := PI + 2.0 * asin(clampf(off / r, -1.0, 1.0))
	for n in 25:
		pts.append(o + Vector2.from_angle(a0 + sweep * n / 24.0) * r)
	if hw > 1.0:
		c.draw_colored_polygon(pts, Color(0.45, 0.3, 0.16))
		c.draw_line(m - rt * hw, m + rt * hw, Color.WHITE, 1.5, true)
	for d in range(-60, 61, 10):
		var y := (d - pit) * k
		if d == 0 or absf(y) > r * 0.8:
			continue
		var w := r * (0.3 if d % 20 == 0 else 0.18)
		c.draw_line(o + up * y - rt * w, o + up * y + rt * w, Color(1, 1, 1, 0.8), 1.0, true)
	c.draw_arc(o, r, 0.0, TAU, 40, Color(0.7, 0.85, 1.0, 0.8), 1.5, true)
	c.draw_line(o - Vector2(r * 0.55, 0), o - Vector2(r * 0.18, 0), AMBER, 3.0)
	c.draw_line(o + Vector2(r * 0.18, 0), o + Vector2(r * 0.55, 0), AMBER, 3.0)
	c.draw_circle(o, 2.0, AMBER)
	# 傾きの三角
	c.draw_colored_polygon(PackedVector2Array([o + up * r, o + up * (r * 0.86) + rt * r * 0.07, o + up * (r * 0.86) - rt * r * 0.07]), Color.WHITE)
	# ---- 速度・高度 ----
	var slow := not p.on_ground and p.ias < lerpf(p.spec.stall_clean, p.spec.stall_flap, p.flap_pos) * 1.12
	var over: bool = p.ias > p.spec.vmax * 1.12
	_num(c, f, 0.0, "速度 kt", "%d" % roundi(i.ias_kn), "対地 %d" % roundi(i.gs_kn), big, fs, RED if slow or over else LINE)
	_num(c, f, s.x * 0.72, "高度 ft", "%d" % roundi(i.alt_ft), "地上 %d" % roundi(i.agl_ft), big, fs, LINE)
	var vs := roundi(float(i.vs_fpm) / 10.0) * 10
	c.draw_string(f, Vector2(s.x * 0.72, s.y * 0.92), "%+d ft/分" % vs, HORIZONTAL_ALIGNMENT_CENTER, s.x * 0.28, fs, GREEN if absi(vs) < 1000 else AMBER)
	c.draw_string(f, Vector2(0, s.y * 0.92), "%.1f G  M%.2f" % [i.g, i.mach], HORIZONTAL_ALIGNMENT_CENTER, s.x * 0.28, fs, LINE)
	c.draw_string(f, Vector2(0, s.y * 0.13), "方位 %03d°" % (roundi(i.heading_deg) % 360), HORIZONTAL_ALIGNMENT_CENTER, s.x, fs, LINE)
	# ---- 着陸の案内: 横 (下の点) と降りる角 (右の点) ----
	if not _app.is_empty() and _app.dist > 0.0:
		var x := clampf(-float(_app.loc) / 2.5, -1.0, 1.0)
		var y := clampf((3.0 - float(_app.gs)) / 0.7, -1.0, 1.0)     # 上にあれば「上へ」
		var by := o.y + r * 1.13
		c.draw_line(Vector2(o.x - r, by), Vector2(o.x + r, by), Color(1, 1, 1, 0.4), 1.0)
		c.draw_circle(Vector2(o.x + x * r, by), 4.0, Color(1.0, 0.4, 1.0))
		var bx := o.x + r * 1.13
		c.draw_line(Vector2(bx, o.y - r), Vector2(bx, o.y + r), Color(1, 1, 1, 0.4), 1.0)
		c.draw_circle(Vector2(bx, o.y - y * r), 4.0, Color(1.0, 0.4, 1.0))
		c.draw_string_outline(f, Vector2(-s.x * 0.2, -fs * 0.4), _app_text(), HORIZONTAL_ALIGNMENT_CENTER, s.x * 1.4, fs, 4, Color.BLACK)
		c.draw_string(f, Vector2(-s.x * 0.2, -fs * 0.4), _app_text(), HORIZONTAL_ALIGNMENT_CENTER, s.x * 1.4, fs, Color(1.0, 0.75, 1.0))
	var warn := ""
	if p.wrecked:
		warn = "機体が壊れました"
	elif p.stalled > 0.35 and not p.on_ground:
		warn = "失速 機首を下げて出力を上げる"
	elif slow:
		warn = "速度が足りません"
	elif not p.gear_down and p.agl < 250.0 and p.linear_velocity.y < -1.0 and p.throttle < 0.6:
		warn = "脚が出ていません"
	elif over:
		warn = "速すぎます"
	if warn != "":
		c.draw_string_outline(f, Vector2(-s.x * 0.2, -fs * 1.8), warn, HORIZONTAL_ALIGNMENT_CENTER, s.x * 1.4, int(fs * 1.4), 5, Color.BLACK)
		c.draw_string(f, Vector2(-s.x * 0.2, -fs * 1.8), warn, HORIZONTAL_ALIGNMENT_CENTER, s.x * 1.4, int(fs * 1.4), RED)


func _app_text() -> String:
	var nm := String(_app.airport.name)
	Glyphs.can_show(nm)
	return "%s 滑走路 %s まで %.1f km  進入 %d kt" % [nm, _app.name, _app.dist / 1000.0, roundi(flight.plane.spec.v_approach * 1.943844)]


func _num(c: Control, f: Font, x: float, head: String, v: String, sub: String, big: int, fs: int, col: Color) -> void:
	var w := _dial.size.x * 0.28
	var h := _dial.size.y
	c.draw_string(f, Vector2(x, h * 0.2), head, HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(0.7, 0.8, 0.88))
	c.draw_string(f, Vector2(x, h * 0.48), v, HORIZONTAL_ALIGNMENT_CENTER, w, big, col)
	c.draw_string(f, Vector2(x, h * 0.67), sub, HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(0.7, 0.8, 0.88))
