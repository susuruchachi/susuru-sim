class_name FlightHud
extends Control
## 飛行機の計器と操作 (前のフライトシムと同じ組み合わせ)。真ん中の下に計器 (速度・姿勢・高度・方位・着陸の案内)、
## 左下に昇降舵と補助翼のレバー (離すと中央へ戻る) と旋回のボタン、右下に出力のレバー (離した所に残る) とボタン。
## 指でもマウスでも動かせる (キーは Flight)。

const LINE := Color(0.88, 0.97, 1.0)
const GREEN := Color(0.35, 1.0, 0.5)
const AMBER := Color(1.0, 0.8, 0.35)
const RED := Color(1.0, 0.4, 0.35)

var flight: Flight
var _ele: Pad
var _ail: Pad
var _yaw: Array[Button] = []
var _more := false
var _lever: Pad
var _dial: Control
var _btns := {}
var _rk: RocketHud
var _box: GridContainer
var _again: Button
var _t := 0.0
var _app := {}
var _shown := []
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
	# 昇降舵: 下へ引くと機首上げ。補助翼とは別のレバーなので、片方だけを細かく動かせる
	_ele = _pad(true, _paint_axis.bind(true))
	_ele.moved.connect(func(v: Vector2): flight.touch_stick.y = -v.y)
	_ail = _pad(true, _paint_axis.bind(false))
	_ail.moved.connect(func(v: Vector2): flight.touch_stick.x = v.x)
	for d in [-1.0, 1.0]:
		var b := _plain("◀ 旋回" if d < 0.0 else "旋回 ▶")
		b.button_down.connect(func(): flight.touch_pedal = d)
		b.button_up.connect(func(): flight.touch_pedal = 0.0)
		add_child(b)
		_yaw.append(b)
	_lever = _pad(false, _paint_lever)
	_lever.moved.connect(func(v: Vector2):
		if flight.plane and flight.pilot == null:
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
	var br := _button("brake", "ブレーキ", func(): pass)
	br.button_down.connect(func(): flight.touch_brake = true)
	br.button_up.connect(func(): flight.touch_brake = false)
	var rv := _button("reverse", "逆噴射", func(): flight.key(KEY_N))
	rv.button_down.connect(func(): flight.touch_reverse = true)
	rv.button_up.connect(func(): flight.touch_reverse = false)
	_button("spoiler", "スポイラー", func(): flight.toggle_spoiler())
	_button("gear", "脚", func(): flight.toggle_gear())
	_button("flap_dn", "フラップ▼", func(): flight.set_flaps(flight.plane.flaps + 0.5))
	_button("flap_up", "フラップ▲", func(): flight.set_flaps(flight.plane.flaps - 0.5))
	for i in range(1, 5):
		_button("grp%d" % i, "E%d" % i, func(): flight.toggle_group(i))
	_button("ctl", "操縦：直接", func(): flight.key(KEY_M))
	_button("alt", "高度維持", func(): flight.toggle_alt_hold())
	_button("auto", "自動操縦", func(): flight.toggle_auto())
	_button("hover", "ホバリング", func(): flight.toggle_hover())
	for it in [["up", "▲ 上昇", 1.0], ["down", "▼ 下降", -1.0]]:
		var b := _button(it[0], it[1], func(): pass)
		b.button_down.connect(func(): flight.touch_climb = it[2])
		b.button_up.connect(func(): flight.touch_climb = 0.0)
	_button("more", "ほか", func():
		_more = not _more
		fit(_scale))
	_button("trim", "トリム", func(): flight.auto_trim())
	_button("park", "駐機", func(): flight.toggle_park())
	_button("light", "着陸灯", func(): flight.toggle_light())
	_button("view", "視点", func(): flight.next_view())
	_button("att", "水平器", func(): flight.set_attitude(not flight.attitude))
	_button("again", "もう一度", func(): flight.restart())
	_rk = RocketHud.new()
	_rk.flight = flight
	_rk.make(_plain)
	_rk.visible = false
	add_child(_rk)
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
			for p: Pad in [_ele, _ail]:
				p.release()
			flight.touch_pedal = 0.0
			flight.touch_reverse = false
			flight.touch_climb = 0.0
			flight.touch_brake = false)


func _pad(spring: bool, paint: Callable) -> Pad:
	var p := Pad.new()
	p.spring = spring
	p.paint = paint
	add_child(p)
	return p


func _button(key: String, text: String, f: Callable) -> Button:
	var b := _plain(text)
	b.pressed.connect(func():
		if flight.plane:
			f.call())
	_box.add_child(b)
	_btns[key] = b
	return b


func _plain(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	for s in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.04, 0.1, 0.16, 0.78) if s != "pressed" else Color(0.1, 0.25, 0.35, 0.9)
		sb.border_color = Color(0.7, 0.85, 1.0, 0.5)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(6)
		b.add_theme_stylebox_override(s, sb)
	return b


## c: 操作部の倍率 (UiScale の control)
func fit(c: float) -> void:
	_scale = c
	var s := size - Vector2(0.0, foot)
	var ui := flight == null or flight.touch_ui
	for n: Control in [_ele, _ail, _lever, _box, _yaw[0], _yaw[1]]:
		n.visible = ui
	for k in ["trim", "park", "light", "view", "att", "again"]:
		_btns[k].visible = _more
	_btns["more"].text = "閉じる" if _more else "ほか"
	var space := flight != null and flight.plane is Rocket
	_rk.visible = space
	_dial.visible = not space
	_yaw[0].text = "◀ 回転" if space else "◀ 旋回"
	_yaw[1].text = "回転 ▶" if space else "旋回 ▶"
	if space:
		_box.visible = false
		_rk.box.visible = ui
		_rk.fit(c, s)
	_put(_ele, Vector2(14 * c, s.y - 216 * c), Vector2(66, 200) * c)
	# 機首は左手、傾き (宇宙船は左右の向き) は右手: 両手の親指で別々に動かせるように左右へ分ける
	_put(_ail, ail_rect(c, s).position, ail_rect(c, s).size)
	for i in 2:
		_put(_yaw[i], Vector2((90 + 97 * i) * c, s.y - 70 * c), Vector2(93, 54) * c)
		_yaw[i].add_theme_font_size_override("font_size", int(15 * c))
	_put(_lever, Vector2(s.x - 80 * c, s.y - 216 * c), Vector2(66, 200) * c)
	for k in _btns:
		_btns[k].custom_minimum_size = Vector2(84, 40) * c
		_btns[k].add_theme_font_size_override("font_size", int(13 * c))
	var n := _btns.values().filter(func(b): return b.visible).size()
	var tall := is_tall(c, s)
	var bw := place_box(_box, n, 90.0, 190.0, c, s)
	var left := 290.0 * c if ui else 0.0
	var right := (s.x - 100.0 * c - bw) if ui else s.x
	var w := minf(right - left, 330.0 * c)
	if tall and ui or w < 190.0 * c:
		w = minf(s.x - 20.0, 330.0 * c)
		var top := s.y - _box.position.y + 6.0 * c if ui else 0.0
		_put(_dial, Vector2((s.x - w) * 0.5, s.y - maxf(top, 230.0 * c) - w * 0.47 - 8.0), Vector2(w, w * 0.47))
	else:
		_put(_dial, Vector2((left + right - w) * 0.5, s.y - w * 0.47 - 14.0 * c), Vector2(w, w * 0.47))
	_again.position = Vector2(s.x * 0.5 - 80, s.y * 0.42)


## 縦長の画面: ボタンはレバーの上に並べる
static func is_tall(c: float, s: Vector2) -> bool:
	return s.x < 640.0 * c


## 右手のレバー (補助翼・左右の向き)。出力レバーのすぐ左。縦長の画面では旋回ボタンとぶつからないよう 1 段上げる
static func ail_rect(c: float, s: Vector2) -> Rect2:
	var tall := is_tall(c, s)
	var w := minf(190.0 * c, s.x - 180.0 * c) if tall else 190.0 * c
	return Rect2(s.x - 90 * c - w, s.y - (146 if tall else 76) * c, w, (66 if tall else 60) * c)


## ボタンの表を右手のレバーの上に置き、幅を返す。cell: ボタン 1 列の幅、dial: 計器に最低限残す幅
static func place_box(box: GridContainer, n: int, cell: float, dial: float, c: float, s: Vector2) -> float:
	var tall := is_tall(c, s)
	box.columns = maxi(int((s.x - 20.0 * c) / (cell * c)), 1) if tall else 3
	# ボタンが多いときは、横に余裕があれば 4 列にして高く積まない
	if not tall and n > 12 and s.x >= (390.0 + cell * 4 + dial) * c:
		box.columns = 4
	var rows := ceili(float(n) / box.columns)
	var bw := (cell * box.columns - 6) * c
	box.position = Vector2((s.x - bw) * 0.5 if tall else s.x - 90 * c - bw, s.y - (46 * rows - 6 + (228 if tall else 84)) * c)
	box.size = Vector2.ZERO
	return bw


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
	if p is Rocket or _rk.visible:
		if _rk.visible != (p is Rocket):
			fit(_scale)
		if not _lever.held():
			_lever.value = Vector2(0.0, p.throttle * 2.0 - 1.0)
		if _t <= 0.0:
			_t = 1.0 / 30.0
			for c: Control in [_lever, _ele, _ail]:
				c.queue_redraw()
		_again.visible = p.wrecked
		return
	if _app_t <= 0.0:
		_app_t = 0.25
		_app = Airports.approach(p.global_position, -p.global_basis.z) if not p.on_ground and not p.spec.heli else {}
	if _t > 0.0:
		return
	_t = 1.0 / 30.0
	if not _lever.held():
		_lever.value = Vector2(0.0, p.throttle * 2.0 - 1.0)
	for c: Control in [_dial, _lever, _ele, _ail]:
		c.queue_redraw()
	_state("gear", ("脚 出" if p.gear_pos > 0.99 else "脚 入" if p.gear_pos < 0.01 else "脚 …"), p.gear_down)
	_state("flap_dn", "フラップ▼", p.flaps > 0.01)
	_state("flap_up", "▲ %d%%" % roundi(p.flaps * 100.0) if p.flaps > 0.01 else "フラップ▲", false)
	_state("spoiler", "スポイラー", p.spoiler)
	_state("reverse", "逆噴射", p.reverse)
	_state("brake", "ブレーキ", p.brake and not flight.park)
	_state("ctl", ["操縦：補助", "操縦：直接", "操縦：半径"][flight.control], flight.control == Airplane.Ctl.RADIUS)
	_state("alt", "高度維持", p.alt_hold)
	_state("auto", "自動操縦", flight.pilot != null)
	_state("hover", "ホバリング", p.lift != null and p.lift.hover)
	_state("park", "駐機", flight.park)
	_state("light", "着陸灯", p.landing_light)
	_state("att", "水平器", flight.attitude)
	var gs := p.spec.groups()
	var show := [p.spec.retract, p.spec.power_kind != AircraftSpec.Power.PROP or p.spec.prop_reverse]
	for i in range(1, 5):
		show.append(gs.size() > 1 and gs.has(i))
		_state("grp%d" % i, "E%d" % i, p.group_on[i])
	show.append(flight.touch_ui)
	show.append(p.lift != null)
	show.append(p.spec.heli)
	if show != _shown:
		_shown = show
		_btns["gear"].visible = show[0]
		_btns["reverse"].visible = show[1]
		for i in range(1, 5):
			_btns["grp%d" % i].visible = show[1 + i]
		for k in ["hover", "up", "down"]:
			_btns[k].visible = p.lift != null
		for k in ["spoiler", "flap_dn", "flap_up"]:
			_btns[k].visible = not p.spec.heli
		fit(_scale)
	_again.visible = p.wrecked or p.in_water


func _state(k: String, text: String, on: bool) -> void:
	var b: Button = _btns[k]
	if b.text != text:
		b.text = text
	b.modulate = Color(0.6, 1.0, 0.7) if on else Color.WHITE


# ---------------------------------------------------------------- 描く

func _back(c: Control, r: Rect2, rad := 8.0) -> void:
	if flight and flight.plane is Rocket:
		c.draw_style_box(SpaceConsole.glass(0.62), r)
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.62)
	sb.set_corner_radius_all(int(rad))
	c.draw_style_box(sb, r)


## レバーのつまみ。宇宙船では、丸みのある金属の取っ手にする
func _knob(c: Control, r: Rect2, col: Color) -> void:
	if not flight.plane is Rocket:
		c.draw_rect(r, col)
		return
	var wide := r.size.x > r.size.y
	var solid := Color(col, minf(col.a + 0.25, 1.0))
	c.draw_rect(r.grow(2.0), Color(0.0, 0.02, 0.04, 0.8))
	const N := 7
	for i in N:
		var k := sin(PI * (i + 0.5) / N)
		var q := Rect2(r.position + Vector2(0, r.size.y * i / N), Vector2(r.size.x, r.size.y / N + 0.5)) if wide else Rect2(r.position + Vector2(r.size.x * i / N, 0), Vector2(r.size.x / N + 0.5, r.size.y))
		c.draw_rect(q, Color((solid * lerpf(0.35, 1.12, k)), solid.a))
	c.draw_rect(r.grow(1.0), Color(0.45, 0.9, 1.0, 0.7), false, 1.0)


## 中央へ戻るレバー。触っていない間は、キーや姿勢の保持が当てている舵を映す
func _paint_axis(c: Control, vert: bool) -> void:
	if flight == null or flight.plane == null:
		return
	var p := flight.plane
	var rad := flight.control == Airplane.Ctl.RADIUS
	var v := (p.stick.y if vert else p.stick.x)
	if absf(v) < 0.01 and not rad:
		v = p.elevator if vert else p.aileron
	_back(c, Rect2(Vector2.ZERO, c.size))
	var h := c.size * 0.5
	var held: bool = c.held()
	var col := Color(0.35, 0.75, 1.0, 0.75 if held or absf(p.stick.y if vert else p.stick.x) > 0.01 else 0.4)
	if vert:
		c.draw_rect(Rect2(h.x * 0.3, minf(h.y, h.y * (1.0 + 0.8 * v)), h.x * 1.4, absf(v) * h.y * 0.8), Color(col, col.a * 0.5))
		c.draw_line(Vector2(h.x * 0.2, h.y), Vector2(h.x * 1.8, h.y), Color(1, 1, 1, 0.5), 2.0)
		_knob(c, Rect2(h.x * 0.2, h.y * (1.0 + 0.8 * v) - h.y * 0.07, h.x * 1.6, h.y * 0.14), col)
	else:
		c.draw_rect(Rect2(minf(h.x, h.x * (1.0 + 0.8 * v)), h.y * 0.3, absf(v) * h.x * 0.8, h.y * 1.4), Color(col, col.a * 0.5))
		c.draw_line(Vector2(h.x, h.y * 0.2), Vector2(h.x, h.y * 1.8), Color(1, 1, 1, 0.5), 2.0)
		_knob(c, Rect2(h.x * (1.0 + 0.8 * v) - h.x * 0.07, h.y * 0.2, h.x * 0.14, h.y * 1.6), col)
	var f := get_theme_default_font()
	var fs := int(minf(h.x, h.y) * 0.4)
	var nm := ("上下旋回" if vert else "水平旋回") if rad else ("昇降舵" if vert else "補助翼")
	if p is Rocket:
		nm = "機首" if vert else "左右の向き"
	var at := HORIZONTAL_ALIGNMENT_CENTER if vert else HORIZONTAL_ALIGNMENT_LEFT
	c.draw_string(f, Vector2(0.0 if vert else fs * 0.4, fs * 1.2), nm, at, c.size.x, fs, Color(1, 1, 1, 0.8))
	c.draw_string(f, Vector2(0.0 if vert else fs * 0.4, c.size.y - fs * 0.45), "%d%%" % roundi(v * 100.0), at, c.size.x, fs, Color(1, 1, 1, 0.8))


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
	_knob(c, Rect2(s.x * 0.14, y - s.y * 0.05, s.x * 0.72, s.y * 0.1), Color(0.85, 0.9, 0.95))
	var fs := int(s.x * 0.21)
	c.draw_string(get_theme_default_font(), Vector2(0, y + fs * 0.35), "%d%%" % roundi(p.throttle * 100.0), HORIZONTAL_ALIGNMENT_CENTER, s.x, fs, Color.BLACK)
	# 100% のつまみに隠れないように、板の上に書く
	c.draw_string_outline(get_theme_default_font(), Vector2(0, -fs * 0.35), "出力", HORIZONTAL_ALIGNMENT_CENTER, s.x, fs, 4, Color.BLACK)
	c.draw_string(get_theme_default_font(), Vector2(0, -fs * 0.35), "出力", HORIZONTAL_ALIGNMENT_CENTER, s.x, fs, Color(1, 1, 1, 0.9))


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
	if flight.attitude:
		_paint_ball(c, o, r, float(i.bank_deg), float(i.pitch_deg))
	# ---- 速度・高度 ----
	var slow := not p.on_ground and (p.lift == null or p.lift.share < 0.5) and p.ias < lerpf(p.spec.stall_clean, p.spec.stall_flap, p.flap_pos) * 1.12
	_num(c, f, s.x * 0.01, "速度 kt", "%d" % roundi(i.ias_kn), "対地 %d" % roundi(i.gs_kn), big, fs, RED if slow else LINE)
	_num(c, f, s.x * 0.7, "高度 ft", "%d" % roundi(i.alt_ft), "地上 %d" % roundi(i.agl_ft), big, fs, LINE)
	var vs := roundi(float(i.vs_fpm) / 10.0) * 10
	_fit_text(c, f, Vector2(s.x * 0.7, s.y * 0.92), "%+d ft/分" % vs, s.x * 0.29, fs, GREEN if absi(vs) < 1000 else AMBER)
	_fit_text(c, f, Vector2(s.x * 0.01, s.y * 0.92), "%.1f G  M%s" % [i.g, "%.2f" % i.mach if i.mach < 10.0 else "%.1f" % i.mach], s.x * 0.29, fs, LINE)
	c.draw_string(f, Vector2(0, s.y * 0.13), "方位 %03d°" % (roundi(i.heading_deg) % 360), HORIZONTAL_ALIGNMENT_CENTER, s.x, fs, LINE)
	if flight.pilot:
		var line := flight.pilot.status()
		Glyphs.can_show(line)
		_line(c, f, -fs * 1.7, line, fs, GREEN, flight.pilot.name)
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
		_line(c, f, -fs * 0.4, _app_text(), fs, Color(1.0, 0.75, 1.0), String(_app.airport.name))
	elif not p.on_ground:
		var st := []
		if p.lift and p.lift.hover:
			st.append("ホバリング %d m" % roundi(p.lift.at.y))
		if p.lift and not p.spec.heli and p.lift.lever > 0.005:
			st.append("垂直の出力 %d%%（重さの %d%%）" % [roundi(p.lift.lever * 100.0), roundi(p.lift.share * 100.0)])
		if p.alt_hold:
			st.append("高度維持 %d m" % roundi(p.alt_target))
		if flight.control == Airplane.Ctl.RADIUS:
			st.append("最小の旋回半径 %.2f km" % (p.min_radius() / 1000.0))
		if not st.is_empty():
			_line(c, f, -fs * 0.4, "   ".join(st), fs, GREEN)
	elif flight.park:
		_line(c, f, -fs * 0.4, "錨を下ろしています（出力を上げると上がります）" if p.on_water else "駐機ブレーキ（出力を上げると外れます）", fs, AMBER)
	var warn := ""
	if p.wrecked:
		warn = "機体が壊れました"
	elif p.stalled > 0.35 and not p.on_ground and not p.spec.heli and (p.lift == null or p.lift.share < 0.5):
		warn = "失速 機首を下げて出力を上げる"
	elif slow:
		warn = "速度が足りません"
	elif p.floats and p.over_water and p.spec.retract and p.gear_pos > 0.05 and p.agl < 120.0 and (p.on_water or p.linear_velocity.y < -0.5) and p.linear_velocity.length() > 5.0:
		warn = "水の上です 脚を上げてください"
	elif flight.pilot == null and not p.gear_down and not (p.floats and p.over_water) and not p.on_water and p.agl < 250.0 and p.linear_velocity.y < -1.0 and p.throttle < 0.6:
		warn = "脚が出ていません"
	if warn != "":
		_line(c, f, -fs * 3.0, warn, int(fs * 1.4), RED)


## 姿勢 (空と地面)
func _paint_ball(c: Control, o: Vector2, r: float, bank_deg: float, pit: float) -> void:
	var bank := deg_to_rad(bank_deg)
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


func _app_text() -> String:
	var nm := String(_app.airport.name)
	Glyphs.can_show(nm)
	return "%s 滑走路 %s まで %.1f km  進入 %d kt" % [nm, _app.name, _app.dist / 1000.0, roundi(flight.plane.spec.v_approach * 1.943844)]


func _num(c: Control, f: Font, x: float, head: String, v: String, sub: String, big: int, fs: int, col: Color) -> void:
	var w := _dial.size.x * 0.29
	var h := _dial.size.y
	_fit_text(c, f, Vector2(x, h * 0.2), head, w, fs, Color(0.7, 0.8, 0.88))
	_fit_text(c, f, Vector2(x, h * 0.48), v, w, big, col)
	_fit_text(c, f, Vector2(x, h * 0.67), sub, w, fs, Color(0.7, 0.8, 0.88))


## 幅 w に入るまで字を小さくして、真ん中にそろえて描く (draw_string は、入らない字を黙って切る)
func _fit_text(c: Control, f: Font, at: Vector2, t: String, w: float, fs: int, col: Color) -> void:
	var n := fit_size(f, t, w, fs)
	var tw := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, n).x
	c.draw_string(f, at + Vector2((w - tw) * 0.5, 0.0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, n, col)


static func fit_size(f: Font, t: String, w: float, fs: int, least := 6) -> int:
	while fs > least and f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > w:
		fs -= 1
	return fs


## 計器の上の 1 行。左のレバーと右のボタンの間に収める: 字を少し小さくし、まだ長ければ nm (空港の名前) だけを縮める
func _line(c: Control, f: Font, y: float, t: String, fs: int, col: Color, nm := "") -> void:
	var lo := 8.0
	var hi := size.x - 8.0
	if _lever.visible and c.position.y + c.size.y > _box.position.y:
		lo = _ele.position.x + _ele.size.x + 8.0
		hi = _box.position.x - 8.0
	var n := fit_size(f, t, hi - lo, fs, int(fs * 0.75))
	t = shorten(f, t, nm, hi - lo, n)
	n = fit_size(f, t, hi - lo, n)
	var tw := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, n).x
	var x := clampf(c.position.x + (c.size.x - tw) * 0.5, lo, maxf(hi - tw, lo)) - c.position.x
	c.draw_string_outline(f, Vector2(x, y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, n, 4, Color.BLACK)
	c.draw_string(f, Vector2(x, y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, n, col)


static func shorten(f: Font, t: String, nm: String, w: float, fs: int) -> String:
	var k := nm.length()
	var out := t
	while k > 4 and f.get_string_size(out, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > w:
		k -= 1
		out = t.replace(nm, nm.left(k).strip_edges() + "…")
	return out
