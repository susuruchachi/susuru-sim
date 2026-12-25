class_name TugPad
extends PanelContainer
## タグボートを呼んで指示する画面 (操船しながら使うので、出したままにできる)。
## 船の絵のまわりの 6 つの丸が持ち場。空いている丸をタップすると呼び、いるタグをタップすると選ぶ。
## 右のボタンで、選んだタグの押す・引くの向きと力を決める。

const SIZE := Vector2(368, 284)
const POWERS := [["止め", 0.0], ["弱", 0.25], ["中", 0.5], ["強", 1.0]]
const GOLD := Color(1.0, 0.8, 0.45)

signal message(text: String)

var crew: TugCrew
var sel := ""

var _view: Control
var _title: Label
var _status: Label
var _dirs: Array[Button] = []
var _pows: Array[Button] = []
var _pair: Button
var _free: Button
var _shown := ""


func _init() -> void:
	custom_minimum_size = SIZE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.86)
	sb.border_color = GOLD
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(8)
	add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	add_child(hb)
	_view = Control.new()
	_view.custom_minimum_size = Vector2(124, 234)
	_view.draw.connect(_draw_view)
	_view.gui_input.connect(_view_input)
	hb.add_child(_view)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 5)
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(vb)
	var top := HBoxContainer.new()
	vb.add_child(top)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", GOLD)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	top.add_child(_title)
	var x := _button(top, "×", func(): visible = false)
	x.size_flags_horizontal = Control.SIZE_SHRINK_END
	x.custom_minimum_size.x = 40
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 13)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(196, 38)
	vb.add_child(_status)
	var row := HBoxContainer.new()
	vb.add_child(row)
	for i in 3:
		_dirs.append(_button(row, "", func(): _set_dir(i - 1)))
	row = HBoxContainer.new()
	vb.add_child(row)
	for p in POWERS:
		_pows.append(_button(row, p[0], func(): _set_power(p[1])))
	_pair = _button(vb, "", func(): refresh(true))
	_pair.toggle_mode = true
	row = HBoxContainer.new()
	vb.add_child(row)
	_free = _button(row, "放す", func(): _each(func(k): crew.release(k)))
	_button(row, "全部放す", func():
		crew.release_all()
		refresh(true))


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 38)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 14)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


## 選んだ持ち場 (「まとめて」なら同じ舷の前後とも) に cb(key) をする
func _each(cb: Callable) -> void:
	var ks: Array[String] = [sel]
	if _pair.button_pressed and not TugCrew.is_end(sel) and sel != "":
		ks = [sel[0] + "f", sel[0] + "a"]
	for k in ks:
		if not crew.get_tug(k).is_empty():
			cb.call(k)
	refresh(true)


func _set_dir(d: int) -> void:
	# 止めていたら弱から始める
	_each(func(k): crew.order(k, d, maxf(crew.get_tug(k).power, 0.25)))


func _set_power(p: float) -> void:
	_each(func(k): crew.order(k, crew.get_tug(k).dir, p))


## 持ち場をタップした: 空いていれば呼び、選ぶ
func pick(key: String) -> void:
	if crew.get_tug(key).is_empty():
		var err := crew.call_tug(key)
		if err != "":
			message.emit(err)
			return
	sel = key
	refresh(true)


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		refresh()


func refresh(force := false) -> void:
	if crew == null or crew.ship == null:
		return
	if sel == "" or crew.get_tug(sel).is_empty():
		sel = ""
		for k in TugCrew.KEYS:
			if not crew.get_tug(k).is_empty():
				sel = k
				break
	var state := sel + str(_pair.button_pressed)
	for t in crew.tugs:
		state += "%s%d%d%.2f%.2f%.0f" % [t.key, t.state, t.dir, t.power, t.out, t.ang]
	state += crew.status(sel) if sel != "" else ""
	if state == _shown and not force:
		return
	_shown = state
	_view.queue_redraw()
	var t := crew.get_tug(sel)
	var end := TugCrew.is_end(sel)
	_title.text = "タグボート" if sel == "" else TugCrew.LABELS[sel] + "のタグ"
	_status.text = "船のまわりの丸をタップすると、そこへタグを呼びます。" if sel == "" else crew.status(sel)
	var names := ["左へ", "まっすぐ", "右へ"] if end else ["引く", "", "押す"]
	for i in 3:
		_dirs[i].text = names[i]
		_dirs[i].visible = names[i] != ""
		_mark(_dirs[i], t.size() > 0 and t.power > 0.0 and t.dir == i - 1)
	for i in POWERS.size():
		_mark(_pows[i], t.size() > 0 and is_equal_approx(t.power, POWERS[i][1]))
	for b: Button in _dirs + _pows + [_free, _pair]:
		b.disabled = sel == ""
	_pair.disabled = sel == "" or end
	_pair.text = "同じ舷の 2 隻に同時: " + ("入" if _pair.button_pressed else "切")


func _mark(b: Button, on: bool) -> void:
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		if on:
			b.add_theme_color_override(c, GOLD)
		else:
			b.remove_theme_color_override(c)


## 絵の中での持ち場の丸の中心
func spot(key: String) -> Vector2:
	var s: Vector2 = TugCrew.SPOT[key]
	var c := _view.size * 0.5
	if TugCrew.is_end(key):
		return c + Vector2(0, signf(s.y) * (_view.size.y * 0.5 - 19.0))
	return c + Vector2(s.x * (_view.size.x * 0.5 - 19.0), signf(s.y) * 38.0)


func _view_input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT):
		return
	var best := ""
	var bd := 34.0
	for k in TugCrew.KEYS:
		var d: float = e.position.distance_to(spot(k))
		if d < bd:
			bd = d
			best = k
	_view.accept_event()
	if best != "":
		pick(best)


func _draw_view() -> void:
	if crew == null:
		return
	var c := _view.size * 0.5
	# 船 (上が船首)
	_view.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -74), c + Vector2(13, -48), c + Vector2(16, -20), c + Vector2(16, 58),
		c + Vector2(11, 74), c + Vector2(-11, 74), c + Vector2(-16, 58), c + Vector2(-16, -20), c + Vector2(-13, -48)]), Color(0.45, 0.55, 0.62))
	var font := get_theme_default_font()
	for k in TugCrew.KEYS:
		var p := spot(k)
		var t := crew.get_tug(k)
		if t.is_empty():
			_view.draw_arc(p, 15.0, 0, TAU, 24, Color(0.6, 0.7, 0.75, 0.8), 1.5, true)
			_view.draw_string(font, p + Vector2(-10, 5), "呼ぶ", HORIZONTAL_ALIGNMENT_CENTER, 20, 10, Color(0.8, 0.88, 0.92))
			continue
		var on: bool = t.state == TugCrew.State.ON
		var s: Vector2 = TugCrew.SPOT[k]
		_view.draw_circle(p, 16.0, Color(0.2, 0.8, 1.0, 0.55) if on else Color(0.5, 0.5, 0.5, 0.5))
		if k == sel:
			_view.draw_arc(p, 18.0, 0, TAU, 28, GOLD, 2.0, true)
		if not on:
			_view.draw_string(font, p + Vector2(-15, 5), "移動中", HORIZONTAL_ALIGNMENT_CENTER, 30, 10, Color.WHITE)
			continue
		if t.power <= 0.0:
			_view.draw_rect(Rect2(p - Vector2(5, 5), Vector2(10, 10)), Color.WHITE)
			continue
		# 船を動かす向きの矢印。長さ = 指示、明るい所 = 今の力
		var d := Vector2(-s.x * t.dir, 0.0)
		if TugCrew.is_end(k):
			var a := deg_to_rad(t.dir * TugCrew.SWING)
			d = Vector2(sin(a), signf(s.y) * cos(a))
		var h: float = 6.0 + 8.0 * t.power
		var col := Color(1, 1, 1, 0.55).lerp(GOLD, minf(t.out / t.power, 1.0))
		_view.draw_line(p - d * h, p + d * (h - 5.0), col, 4.0, true)
		var n := d.orthogonal() * 7.0
		_view.draw_colored_polygon(PackedVector2Array([p + d * h, p + d * (h - 9.0) + n, p + d * (h - 9.0) - n]), col)
