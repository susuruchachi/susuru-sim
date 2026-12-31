class_name SailPanel
extends PanelContainer
## 帆の画面 (メニュー → 船 → 帆): 上から見た船と風・ヤードの向き、帆の量、向きの合わせ方、機関を使うか。
## 帆の量と機関は乗り物ごとに保存する。

const COL := Color(0.95, 0.92, 0.75)
const W := 540.0
var get_ship: Callable
## 設定を変えた (cfg)
var cfg_changed := Callable()

var _view: Control
var _info: Label
var _levels: Array[Button] = []
var _trims: Array[Button] = []
var _sliders: VBoxContainer
var _brace: HSlider
var _sheet: HSlider
var _engine: Button
var _t := 0.0


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.88)
	sb.border_color = COL
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	add_child(vb)
	var top := HBoxContainer.new()
	vb.add_child(top)
	_view = Control.new()
	_view.custom_minimum_size = Vector2(210, 190)
	_view.draw.connect(_draw_plan)
	top.add_child(_view)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 15)
	_info.custom_minimum_size = Vector2(W - 214, 190)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top.add_child(_info)
	_label(vb, "帆の量")
	var g := _grid(vb, 3)
	for i in range(-1, SailRig.LEVELS.size()):
		_levels.append(_button(g, "おまかせ" if i < 0 else SailRig.LEVELS[i], func(): _put({"level": i})))
	_label(vb, "帆の向き")
	g = _grid(vb, 3)
	for t: String in ["おまかせ", "手で合わせる", "裏帆で止まる"]:
		var k := _trims.size()
		_trims.append(_button(g, t, func(): _set_trim(k)))
	_sliders = VBoxContainer.new()
	vb.add_child(_sliders)
	_brace = _slider("ヤード", -SailRig.MAX_BRACE, SailRig.MAX_BRACE, func(v): _rig().man_brace = v)
	_sheet = _slider("縦帆の開き", 0.0, SailRig.MAX_SHEET, func(v): _rig().man_sheet = v)
	_engine = _button(vb, "", func(): _put({"engine": not _rig().engine}), W)
	_label(vb, "風上へは真っすぐ進めません（横帆の船で風から約 68°、縦帆の船で約 50° まで）。帆だけの船を自動操船にすると、風上へはジグザグに進みます。")


func _label(p: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(W, 0)
	p.add_child(l)


func _grid(p: Control, n: int) -> GridContainer:
	var g := GridContainer.new()
	g.columns = n
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	p.add_child(g)
	return g


func _button(p: Control, t: String, cb: Callable, w := 176.0) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(w, 44)
	b.add_theme_font_size_override("font_size", 16)
	b.clip_text = true
	b.pressed.connect(func():
		cb.call()
		refresh())
	p.add_child(b)
	return b


func _slider(t: String, lo: float, hi: float, cb: Callable) -> HSlider:
	var hb := HBoxContainer.new()
	_sliders.add_child(hb)
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 15)
	l.custom_minimum_size = Vector2(110, 40)
	hb.add_child(l)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1.0
	s.focus_mode = Control.FOCUS_NONE
	s.custom_minimum_size = Vector2(W - 120, 40)
	s.value_changed.connect(cb)
	hb.add_child(s)
	return s


func _rig() -> SailRig:
	return (get_ship.call() as Ship).sails


func _put(change: Dictionary) -> void:
	var r := _rig()
	var c := {"engine": r.engine, "level": r.level}
	c.merge(change, true)
	cfg_changed.call(c)


## 手で合わせ始めるときは、今の向きから
func _set_trim(k: int) -> void:
	var r := _rig()
	if k == SailRig.Trim.MANUAL and r.trim != k:
		for s: Dictionary in r.sails:
			if s.square:
				r.man_brace = s.ang
			else:
				r.man_sheet = absf(s.ang)
		_brace.set_value_no_signal(r.man_brace)
		_sheet.set_value_no_signal(r.man_sheet)
	r.trim = k as SailRig.Trim


func _process(delta: float) -> void:
	if not visible:
		return
	_t -= delta
	if _t <= 0.0:
		_t = 0.2
		refresh()


func refresh() -> void:
	var s: Ship = get_ship.call()
	if s == null or not s.sails.on:
		return
	var r := s.sails
	for i in _levels.size():
		_mark(_levels[i], r.level == i - 1)
	for i in _trims.size():
		_mark(_trims[i], r.trim == i)
	_sliders.visible = r.trim == SailRig.Trim.MANUAL
	_engine.text = "機関（テレグラフ）: 使う" if r.engine else "機関（テレグラフ）: 使わない（帆だけ）"
	var lv := r.auto_level if r.level < 0 else r.level
	_info.text = "速さ %.1f kn　傾き %.1f°\n真の風 %.0f kn（船首から %s）\n受ける風 %.0f kn（%s）\n帆 %s　%.0f / %.0f m²\n前へ押す力 %.0f kN　横 %.0f kN\n%s" % [
		s.speed_knots(), absf(float(s.info().roll_deg)), r.wind_speed * 1.943844, _side(wrapf(r.wind_from - float(s.info().heading_deg), -180.0, 180.0)),
		r.app_speed * 1.943844, _side(r.app_deg), SailRig.LEVELS[lv], r.area_set(), r.area_total, r.last.x / 1000.0, absf(r.last.y) / 1000.0, _advice(s)]
	_view.queue_redraw()


static func _side(d: float) -> String:
	if absf(d) < 5.0:
		return "正面"
	if absf(d) > 175.0:
		return "真後ろ"
	return "%s %.0f°" % ["右" if d > 0.0 else "左", absf(d)]


func _advice(s: Ship) -> String:
	var r := s.sails
	if r.struck():
		return "係留中・着岸中なので帆をたたんでいます。"
	if r.wind_speed < 1.5:
		return "風がほとんどありません。"
	if r.trim == SailRig.Trim.HEAVE_TO:
		return "裏帆で行き足を止めています。"
	var d := absf(wrapf(r.wind_from - float(s.info().heading_deg), -180.0, 180.0))
	if d < r.no_go() - 15.0:
		return "風上に向きすぎです。右か左へ曲がってください。"
	return "風上へ切り上がらないよう、船尾寄りの帆を減らしています。" if r.ease > 0.3 else ""


static func _mark(b: Button, on: bool) -> void:
	b.add_theme_color_override("font_color", Color(1.0, 0.9, 0.4) if on else Color(0.85, 0.9, 0.95))


## 上から見た図 (船首が上)。灰色の扇 = 進めない向き、青 = 真の風、黄 = 船が受ける風、白 = 帆とヤード
func _draw_plan() -> void:
	var s: Ship = get_ship.call()
	if s == null or not s.sails.on:
		return
	var r := s.sails
	var c := Vector2(105, 95)
	var R := 88.0
	_view.draw_arc(c, R, 0.0, TAU, 48, Color(0.5, 0.65, 0.75, 0.6), 1.5)
	var w := deg_to_rad(wrapf(r.wind_from - float(s.info().heading_deg), -180.0, 180.0))
	var ng := deg_to_rad(r.no_go())
	var fan := PackedVector2Array([c])
	for i in 13:
		fan.append(c + R * Vector2.UP.rotated(w - ng + 2.0 * ng * i / 12.0))
	_view.draw_colored_polygon(fan, Color(0.7, 0.75, 0.8, 0.16))
	# 船体
	# 船首の三角帆の先まで円に入る縮尺
	var far := 0.5 * s.hull_length
	for x: Dictionary in r.sails:
		far = maxf(far, absf(x.pivot.z))
	var k := 80.0 / far
	var hb := maxf(0.5 * s.hull_beam * k, 5.0)
	var hl := 0.5 * s.hull_length * k / 66.0
	var hull := PackedVector2Array([Vector2(0, -66), Vector2(0.75 * hb, -44), Vector2(hb, -10), Vector2(hb, 40), Vector2(0.7 * hb, 62),
		Vector2(-0.7 * hb, 62), Vector2(-hb, 40), Vector2(-hb, -10), Vector2(-0.75 * hb, -44)])
	for i in hull.size():
		hull[i] = c + Vector2(hull[i].x, hull[i].y * hl)
	_view.draw_colored_polygon(hull, Color(0.45, 0.3, 0.18, 0.9))
	for x: Dictionary in r.sails:
		if x.has("bare"):
			continue
		var a := deg_to_rad(float(x.ang))
		var col := Color(1, 1, 1, 0.25 + 0.7 * float(x.furl))
		var p := c + Vector2(x.pivot.x, x.pivot.z) * k
		var l: float = x.w * k
		if x.square:
			# Basis(UP, a) で回した左右の軸
			var d := Vector2(cos(a), -sin(a)) * l * 0.5
			_view.draw_line(p - d, p + d, col, 2.5)
		else:
			_view.draw_line(p, p + Vector2(sin(a), cos(a)) * l, col, 1.8)
	_arrow(c, w, R, Color(0.4, 0.75, 1.0))
	_arrow(c, deg_to_rad(r.app_deg), R - 14.0, Color(1.0, 0.85, 0.3))


func _arrow(c: Vector2, a: float, r: float, col: Color) -> void:
	var d := Vector2.UP.rotated(a)
	var tip := c + d * (r - 26.0)
	_view.draw_line(c + d * r, tip, col, 3.0)
	_view.draw_colored_polygon(PackedVector2Array([tip - d * 9.0, tip + d.orthogonal() * 6.0, tip - d.orthogonal() * 6.0]), col)
