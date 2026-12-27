class_name FlightPanel
extends PanelContainer
## 「飛行機」の画面: 機体を選ぶ (内蔵・保存したもの・3D モデルを開く) → 出発する所を選ぶ (近くの空港・世界の空港を探す・
## 空中・自分の船の飛行甲板)。機体の設定は「乗り物」の画面 (PlaneEditor) で直す。

var flight: Flight
var panel: ModelPanel
var _vb: VBoxContainer
var _scroll: ScrollContainer
var _types: HFlowContainer
var _info: Label
var _near: HFlowContainer
var _found: HFlowContainer
var _find: LineEdit
var _deck: Button
var _water: Button
var _back: Button
var _resume: Button
var _ctl: OptionButton
var _hold: CheckBox
var _alt: CheckBox
var _alt_m: SpinBox
var _touch: CheckBox
var _radius: Label
var _dest: Label
var _auto: Button
var _vertical: HFlowContainer
var _v_up: OptionButton
var _v_down: OptionButton
var _find2: LineEdit
var _to: HFlowContainer


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.92)
	sb.border_color = Color(0.6, 0.85, 1.0, 0.7)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(12)
	add_theme_stylebox_override("panel", sb)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_vb = VBoxContainer.new()
	_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vb.add_theme_constant_override("separation", 7)
	_scroll.add_child(_vb)
	_head("機体")
	_types = _flow(_vb)
	var row := _flow(_vb)
	var open := _btn("3Dモデルを開く…", Color(0.55, 0.85, 1.0))
	open.pressed.connect(func():
		flight.keep_settings = false
		panel.pick_plane())
	if OS.has_feature("web"):
		open.button_down.connect(panel._open_file_web_armed)
	row.add_child(open)
	_label("前のフライトシムの「設定をダウンロード」「まとめてZIP」のファイルも、ここから開けます")
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.add_theme_font_size_override("font_size", 13)
	_info.add_theme_color_override("font_color", Color(0.75, 0.86, 0.95))
	_vb.add_child(_info)
	var set := _btn("機体の設定（重さ・最高速・翼・舵・エンジン・脚・重心）", Color(1.0, 0.85, 0.5))
	set.pressed.connect(func(): flight.main.open_craft_editor("plane"))
	_vb.add_child(set)
	_resume = _btn("", Color(0.6, 1.0, 0.75))
	_resume.pressed.connect(func():
		flight.main.hud.close_panels()
		flight.resume_last())
	_vb.add_child(_resume)
	_head("出発（押すと、その場所から飛びます）")
	var r2 := _flow(_vb)
	var air := _btn("空中から", Color(0.7, 0.9, 1.0))
	air.pressed.connect(func():
		var v: Node3D = flight.main.vehicle()
		var f := -v.global_basis.z
		_start(flight.start_air.bind(v.global_position, 1000.0, Vector3(f.x, 0.0, f.z).normalized() if Vector2(f.x, f.z).length() > 0.1 else Vector3(0, 0, -1))))
	r2.add_child(air)
	_water = _btn("近くの水面", Color(0.5, 0.95, 1.0))
	_water.pressed.connect(func(): _start(flight.start_water.bind(flight.main.vehicle().global_position)))
	r2.add_child(_water)
	_deck = _btn("自分の船の飛行甲板", Color(0.7, 0.9, 1.0))
	_deck.pressed.connect(func(): _start(flight.start_deck))
	r2.add_child(_deck)
	_label("近くの空港")
	_near = _flow(_vb)
	_label("世界の空港を探す（名前か、HND・RJTT のような記号）")
	_find = LineEdit.new()
	_find.placeholder_text = "例: 羽田、Heathrow、JFK"
	_find.custom_minimum_size.y = 40
	_find.text_changed.connect(func(_t): _search())
	_vb.add_child(_find)
	if OS.has_feature("web"):
		panel._web_number_input(_find, "空港の名前か記号")
	_found = _flow(_vb)
	_make_auto()
	_make_control()
	_back = _btn("船に戻る", Color(1.0, 0.8, 0.45))
	_back.pressed.connect(func():
		flight.main.hud.close_panels()
		flight.leave())
	_vb.add_child(_back)
	flight.changed.connect(func():
		if visible:
			refresh())
	visibility_changed.connect(func():
		if visible:
			refresh())


## 自動操縦: 目的地と高さを選んで、離陸から着陸まで任せる
func _make_auto() -> void:
	_head("自動操縦（離陸から着陸まで）")
	_dest = Label.new()
	_dest.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dest.add_theme_font_size_override("font_size", 14)
	_vb.add_child(_dest)
	var row := _flow(_vb)
	_auto = _btn("自動操縦を始める", Color(0.6, 1.0, 0.75))
	_auto.pressed.connect(func():
		_find2.release_focus()
		flight.main.hud.close_panels()
		flight.toggle_auto())
	row.add_child(_auto)
	var map := _btn("地図で目的地を選ぶ", Color(0.7, 0.9, 1.0))
	map.pressed.connect(func():
		flight.main.hud.close_panels()
		flight.main.chart.toggle())
	row.add_child(map)
	var l := Label.new()
	l.text = "巡航の高さ"
	row.add_child(l)
	var h := SpinBox.new()
	h.min_value = 0.0
	h.max_value = 30000.0
	h.step = 100.0
	h.suffix = "m（0 = 自動）"
	h.custom_minimum_size = Vector2(190, 40)
	h.value = flight.cruise
	h.value_changed.connect(func(v): flight.cruise = v)
	row.add_child(h)
	_label("地図では、地点を軽く押してから「ここへ自動航行」を押します。空港でない所を選ぶと、その上空で旋回します（垂直に降りられる機体はそこへ、水上機・飛行艇はそばの水面へ降ります）")
	_vertical = _flow(_vb)
	_v_up = _pick(_vertical, "離陸", ["滑走路を走る", "垂直に上がる"], func(i): flight.set_vertical(true, i == 1))
	_v_down = _pick(_vertical, "着陸", ["滑走路に降りる", "垂直に降りる"], func(i): flight.set_vertical(false, i == 1))
	_label("目的地の空港（近くの空港か、名前・記号で探す）")
	_find2 = LineEdit.new()
	_find2.placeholder_text = "例: 羽田、Heathrow、JFK"
	_find2.custom_minimum_size.y = 40
	_find2.text_changed.connect(func(_t): _dests())
	_vb.add_child(_find2)
	if OS.has_feature("web"):
		panel._web_number_input(_find2, "目的地の空港の名前か記号")
	_to = _flow(_vb)


func _dests() -> void:
	var l := Airports.search(_find2.text, 12) if _find2.text.strip_edges() != "" else Airports.nearest_airports(flight.main.vehicle().global_position, 300000.0, 14).slice(1)
	_airports(_to, l, func(a): flight.set_dest_airport(int(a["id"])))


## 操縦のしかた
func _make_control() -> void:
	_head("操縦")
	_ctl = OptionButton.new()
	_ctl.focus_mode = Control.FOCUS_NONE
	_ctl.custom_minimum_size.y = 40
	_ctl.add_item("直接（レバーは舵の角度そのもの）", Airplane.Ctl.DIRECT)
	_ctl.add_item("旋回半径（100% で最小の半径、水平に曲がる）", Airplane.Ctl.RADIUS)
	_ctl.add_item("補助つき（失速を防ぐ）", Airplane.Ctl.COACH)
	_ctl.item_selected.connect(func(i):
		flight.set_control(_ctl.get_item_id(i))
		refresh())
	_vb.add_child(_ctl)
	_hold = _check("レバーを離したら、その瞬間の姿勢を保つ", func(on): flight.set_hold(on))
	_radius = Label.new()
	_radius.add_theme_font_size_override("font_size", 13)
	_vb.add_child(_radius)
	var row := _flow(_vb)
	_alt = _check("高度を保つ", func(_on): flight.toggle_alt_hold())
	_alt.reparent(row, false)
	_alt_m = SpinBox.new()
	_alt_m.min_value = 0.0
	_alt_m.max_value = 30000.0
	_alt_m.step = 50.0
	_alt_m.allow_greater = true
	_alt_m.suffix = "m"
	_alt_m.custom_minimum_size = Vector2(130, 40)
	_alt_m.value_changed.connect(func(v):
		if flight.active and flight.plane and not flight.plane.on_ground:
			flight.toggle_alt_hold(v))
	row.add_child(_alt_m)
	_touch = _check("画面にレバーとボタンを出す", func(on): flight.set_touch_ui(on))


func _pick(to: Control, t: String, items: Array, f: Callable) -> OptionButton:
	var l := Label.new()
	l.text = t
	to.add_child(l)
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size.y = 40
	for i in items:
		o.add_item(i)
	o.item_selected.connect(f)
	to.add_child(o)
	return o


func _check(t: String, f: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = t
	c.focus_mode = Control.FOCUS_NONE
	c.toggled.connect(f)
	_vb.add_child(c)
	return c


func refresh() -> void:
	var win := get_viewport_rect().size
	_scroll.custom_minimum_size = Vector2(minf(520.0, win.x - 50.0), minf(win.y - 110.0 - UiScale.top, 640.0))
	reset_size()
	for c in _types.get_children():
		c.queue_free()
	for t in AircraftBuilder.TYPES:
		var b := _btn(AircraftBuilder.TYPES[t], Color(0.6, 1.0, 0.75) if flight.type == t else Color(0.88, 0.95, 1.0))
		b.pressed.connect(func(): flight.choose(t))
		_types.add_child(b)
	for r in VehicleLibrary.list():
		if Flight.kind_of(r) != "plane":
			continue
		var nm := String(r.get("name", "?"))
		Glyphs.can_show(nm)
		var b := _btn(nm, Color(0.6, 1.0, 0.75) if flight.type == "" and flight.record.get("id") == r["id"] else Color(0.88, 0.95, 1.0))
		b.pressed.connect(func(): flight.choose_record(r))
		_types.add_child(b)
	var sp: AircraftSpec = flight._spec if flight.type == "" else (flight.plane.spec if flight.plane else null)
	_info.text = "モデルの形から翼・重心・脚・性能を計算しています…" if flight.busy else (sp.describe() if sp else "")
	_info.visible = _info.text != ""
	_water.visible = AircraftBuilder.floats(flight.type) if flight.type != "" else sp != null and not sp.floats.is_empty()
	_deck.visible = not flight.deck_info().is_empty()
	_back.visible = flight.active
	_resume.visible = not flight.active and not flight.resuming and not flight.kept.is_empty()
	_resume.text = "前回の続きから飛ぶ（%s）" % flight.kept.get("name", "")
	_ctl.select(_ctl.get_item_index(flight.control))
	_hold.set_pressed_no_signal(flight.hold_attitude)
	_hold.visible = flight.control == Airplane.Ctl.DIRECT
	_touch.set_pressed_no_signal(flight.touch_ui)
	var p := flight.plane if flight.active else null
	_alt.disabled = p == null or p.on_ground
	_alt.set_pressed_no_signal(p != null and p.alt_hold)
	_alt_m.set_value_no_signal(p.alt_target if p and p.alt_hold else p.global_position.y if p else 1500.0)
	_radius.text = "今の速さでの最小の旋回半径 %.2f km" % (p.min_radius() / 1000.0) if p and not p.on_ground else ""
	_radius.visible = _radius.text != ""
	_airports(_near, Airports.nearest_airports(flight.main.vehicle().global_position, 120000.0, 10))
	_search()
	_dests()
	var nm := String(flight.dest.get("name", ""))
	Glyphs.can_show(nm)
	_dest.text = "目的地: " + (nm if nm != "" else "選んでいません（始めると、近くの空港へ飛びます）")
	_auto.text = "自動操縦をやめる" if flight.pilot else "自動操縦を始める"
	_auto.disabled = not flight.active
	_vertical.visible = sp != null and not sp.lifts.is_empty() and not sp.heli
	_v_up.select(int(flight.vertical_up))
	_v_down.select(int(flight.vertical))


func _search() -> void:
	_airports(_found, Airports.search(_find.text, 12))


func _airports(box: Control, l: Array, f := Callable()) -> void:
	for c in box.get_children():
		c.queue_free()
	for a in l:
		var nm := String(a["name"])
		Glyphs.can_show(nm)
		var t := nm + (" %s" % a["iata"] if a["iata"] != "" else "")
		if a.has("dist"):
			t += "  %d km" % roundi(a["dist"] / 1000.0)
		var b := _btn(t, Color(0.88, 0.95, 1.0))
		if f.is_valid():
			if flight.dest.get("ap", -1) == int(a["id"]):
				b.add_theme_color_override("font_color", Color(0.6, 1.0, 0.75))
			b.pressed.connect(f.bind(a))
		else:
			b.pressed.connect(func(): _start(flight.start_airport.bind(int(a["id"]))))
		box.add_child(b)


func _start(f: Callable) -> void:
	if flight.busy:
		flight.message.emit("機体を計算しています。少し待ってください")
		return
	_find.release_focus()
	flight.main.hud.close_panels()
	f.call()


func _head(t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 16)
	l.add_theme_color_override("font_color", Color(0.55, 0.85, 1.0))
	_vb.add_child(l)


func _label(t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(0.65, 0.75, 0.82))
	_vb.add_child(l)


func _flow(parent: Control) -> HFlowContainer:
	var h := HFlowContainer.new()
	h.add_theme_constant_override("h_separation", 6)
	h.add_theme_constant_override("v_separation", 6)
	parent.add_child(h)
	return h


func _btn(t: String, col: Color) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_PASS   # 指でなぞって送れるように
	b.custom_minimum_size.y = 40
	b.add_theme_font_size_override("font_size", 15)
	b.add_theme_color_override("font_color", col)
	return b
