class_name SubPanel
extends PanelContainer
## 潜水艦の画面 (上の「潜水艦」): 左 = 深さの指示と舵、右 = ソナー、下 = 魚雷。
## 発射管だけがある水上の船では、魚雷だけを出す。

const COL := Color(0.45, 0.9, 0.85)
const W := 262.0

var get_ship: Callable
var sonar: Sonar
var torpedoes: Torpedoes
var scope: Periscope
var toggle_scope := Callable()
## 潜望鏡で見ている真方位 (見ていなければ NAN)
var get_look := Callable()

var _left: VBoxContainer
var _right: VBoxContainer
var _state: Label
var _scope_b: Button
var _manual_b: Button
var _plane: HSlider
var _target_l: Label
var _tubes: GridContainer
var _tube_b: Array[Button] = []
var _depth_b: Button
var _homing_b: Button
var _ping_b: Button
var _t := 0.0


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.88)
	sb.border_color = COL
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var all := HBoxContainer.new()
	all.add_theme_constant_override("separation", 12)
	add_child(all)
	_left = _column(all)
	_state = _label(_left, 15, Color(0.88, 0.97, 1.0))
	_state.custom_minimum_size = Vector2(W, 92)
	var g := _grid(_left, 4)
	for d in [-20, -5, 5, 20]:
		var b := _button(g, "%s %d m" % ["浅く" if d < 0 else "深く", absi(d)], func(): nudge(d))
		b.custom_minimum_size.x = (W - 18) / 4.0
		b.add_theme_font_size_override("font_size", 12)
	g = _grid(_left, 2)
	_button(g, "潜望鏡深度", func(): _sub().set_order(scope.periscope_depth()))
	_button(g, "100 m へ", func(): _sub().set_order(100.0))
	_button(g, "浮上", func(): _sub().surface())
	_button(g, "緊急浮上", func(): _sub().emergency_blow()).add_theme_color_override("font_color", Color(1.0, 0.5, 0.4))
	_scope_b = _button(g, "", func(): toggle_scope.call())
	_manual_b = _button(g, "", func():
		_sub().manual = not _sub().manual
		_sub().manual_plane = 0.0
		_plane.set_value_no_signal(0.0)
		_refresh())
	_plane = HSlider.new()
	_plane.min_value = -1.0
	_plane.max_value = 1.0
	_plane.step = 0.05
	_plane.custom_minimum_size = Vector2(W, 34)
	_plane.focus_mode = Control.FOCUS_NONE
	_plane.value_changed.connect(func(v): _sub().manual_plane = v)
	_left.add_child(_plane)

	_right = _column(all)
	var view := SonarView.new()
	view.sonar = sonar
	view.torpedoes = torpedoes
	view.custom_minimum_size = Vector2(W, W + 76)
	_right.add_child(view)
	_ping_b = _button(_right, "ピンを打つ（アクティブ）", func(): sonar.ping())

	var c3 := _column(all)
	_target_l = _label(c3, 13, Color(1.0, 0.85, 0.6))
	_target_l.custom_minimum_size = Vector2(W, 58)
	g = _grid(c3, 2)
	_button(g, "目標を替える", func():
		if _sub().on:
			sonar.next_target()
		else:
			next_visible()
		_refresh())
	_button(g, "目標を外す", func():
		sonar.target = 0
		_refresh())
	_depth_b = _button(g, "", func():
		var opts := [0.0, 2.0, 4.0, 8.0, 12.0]
		torpedoes.run_depth = opts[(opts.find(torpedoes.run_depth) + 1) % opts.size()]
		_refresh())
	_homing_b = _button(g, "", func():
		torpedoes.homing = not torpedoes.homing
		_refresh())
	_label(c3, 13, COL).text = "発射管（押すと撃ちます）"
	_tubes = _grid(c3, 2)
	fit()


func _sub() -> Submarine:
	return (get_ship.call() as Ship).sub


func nudge(d: float) -> void:
	var s := _sub()
	var from := s.order if s.mode == Submarine.Mode.DIVE else maxf(s.depth, 0.0)
	s.set_order(snappedf(from + d, 1.0))


## 水上の船: 見えている近くの船 (10 km まで) を順に狙う
func next_visible() -> void:
	var s: Ship = get_ship.call()
	var me := Vector2(s.global_position.x, s.global_position.z)
	var l := sonar.traffic.ships.filter(func(t): return t.pos.distance_to(me) < 10000.0)
	if l.is_empty():
		sonar.target = 0
		return
	l.sort_custom(func(a, b): return a.pos.distance_squared_to(me) < b.pos.distance_squared_to(me))
	sonar.sight(l[(l.find(sonar.target_ship()) + 1) % l.size()])


## 船が替わった・設定が変わった
func fit() -> void:
	if _tubes == null:
		return
	var s: Ship = get_ship.call()
	_left.visible = s.sub.on
	_right.visible = s.sub.on
	for c in _tubes.get_children():
		_tubes.remove_child(c)
		c.queue_free()
	_tube_b.clear()
	for i in torpedoes.tubes.size():
		_tube_b.append(_button(_tubes, "", func(): torpedoes.fire(i, get_look.call())))
	_refresh()
	reset_size()


func _process(delta: float) -> void:
	if not visible:
		return
	_t -= delta
	if _t <= 0.0:
		_t = 0.2
		_refresh()


func _refresh() -> void:
	var ship: Ship = get_ship.call()
	if _state == null or ship == null:
		return
	var s := ship.sub
	if s.on:
		var st := "水上"
		if s.mode == Submarine.Mode.DIVE:
			st = "潜航（指示 %.0f m）" % s.order
		elif s.mode == Submarine.Mode.BLOW:
			st = "緊急浮上中"
		elif s.under():
			st = "浮上中"
		_state.text = "深さ %.1f m　%s\n%s %.1f m/分　傾き %+.1f°\nタンク %d%%　潜舵 %+.0f°　横舵 %+.0f°\n海底まで %s" % [
			maxf(s.depth, 0.0), st, "沈む" if s.sink_rate >= 0.0 else "浮く", absf(s.sink_rate) * 60.0, rad_to_deg(s.pitch),
			int(s.ballast * 100.0), rad_to_deg(s.bow_plane), rad_to_deg(s.stern_plane),
			"%.0f m" % maxf(s.bottom - s.depth - ship.hull_depth, 0.0) if is_finite(s.bottom) else "不明（深い）"]
		_scope_b.text = "潜望鏡を下ろす" if scope.raised else "潜望鏡を覗く"
		_manual_b.text = "舵: " + ("手動" if s.manual else "自動")
		_plane.visible = s.manual
		_ping_b.disabled = sonar.time - sonar.ping_t < 2.0 * Sonar.RANGE / Sonar.SOUND
	_target_l.text = target_text()
	_depth_b.text = "走る深さ: " + ("自動" if torpedoes.run_depth <= 0.0 else "%.0f m" % torpedoes.run_depth)
	_homing_b.text = "誘導: " + ("音を追う" if torpedoes.homing else "まっすぐ")
	for i in mini(_tube_b.size(), torpedoes.tubes.size()):
		var t := torpedoes.tubes[i]
		_tube_b[i].text = str(t.label) if t.reload <= 0.0 else "装填中 %.0f 秒" % t.reload
		_tube_b[i].disabled = t.reload > 0.0


func target_text() -> String:
	if not sonar.contacts.has(sonar.target):
		return "目標: なし\n（撃つと、潜望鏡の向き、覗いていなければ管の向きへ走ります）"
	var c: Dictionary = sonar.contacts[sonar.target]
	var s: Ship = get_ship.call()
	var txt := "目標: %s　方位 %03d°" % [c.name, int(round(rad_to_deg(float(c.brg)))) % 360]
	var e := sonar.estimate(sonar.target)
	if e.is_empty():
		return txt + "\n距離はまだ分かりません（聞き続けるか、ピン・潜望鏡で測ると分かります）"
	var d := (e[0] as Vector2).distance_to(Vector2(s.global_position.x, s.global_position.z))
	txt += "\n距離 %.1f km　%.0f ノット" % [d / 1000.0, (e[1] as Vector2).length() * 1.944]
	var a := torpedoes.aim()
	return txt + ("\n未来位置 %03d° へ、約 %.0f 秒" % [int(round(rad_to_deg(a[0]))) % 360, a[1]] if a[2] != "" else "\n魚雷は届きません")


func _column(p: Control) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	p.add_child(v)
	return v


func _grid(p: Control, n: int) -> GridContainer:
	var g := GridContainer.new()
	g.columns = n
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	p.add_child(g)
	return g


func _label(p: Control, fs: int, col: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = W
	p.add_child(l)
	return l


func _button(p: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2((W - 6) * 0.5, 42)
	b.add_theme_font_size_override("font_size", 14)
	b.clip_text = true
	b.pressed.connect(cb)
	p.add_child(b)
	return b
