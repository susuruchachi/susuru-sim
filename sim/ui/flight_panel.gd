class_name FlightPanel
extends PanelContainer
## 「飛行機」の画面: 機体を選ぶ (内蔵・保存したもの・3D モデルを開く) → 出発する所を選ぶ (近くの空港・世界の空港を探す・
## 空中・自分の船の飛行甲板)。自分のモデルなら、向き・翼幅・重さなどもここで直す。

var flight: Flight
var panel: ModelPanel
var _vb: VBoxContainer
var _scroll: ScrollContainer
var _types: HFlowContainer
var _own: VBoxContainer
var _info: Label
var _near: HFlowContainer
var _found: HFlowContainer
var _find: LineEdit
var _name: LineEdit
var _spin := {}
var _power: OptionButton
var _deck: Button
var _back: Button
var _ctl: OptionButton
var _hold: CheckBox
var _alt: CheckBox
var _alt_m: SpinBox
var _touch: CheckBox
var _radius: Label
var _loading := false
var _auto_only: Array[Control] = []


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
	open.pressed.connect(func(): panel.pick_plane())
	if OS.has_feature("web"):
		open.button_down.connect(panel._open_file_web_armed)
	row.add_child(open)
	_label("前のフライトシムの「設定をダウンロード」「まとめてZIP」のファイルも、ここから開けます")
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.add_theme_font_size_override("font_size", 13)
	_info.add_theme_color_override("font_color", Color(0.75, 0.86, 0.95))
	_vb.add_child(_info)
	_make_own()
	_head("出発（押すと、その場所から飛びます）")
	var r2 := _flow(_vb)
	var air := _btn("空中から", Color(0.7, 0.9, 1.0))
	air.pressed.connect(func():
		var v: Node3D = flight.main.vehicle()
		var f := -v.global_basis.z
		_start(flight.start_air.bind(v.global_position, 1000.0, Vector3(f.x, 0.0, f.z).normalized() if Vector2(f.x, f.z).length() > 0.1 else Vector3(0, 0, -1))))
	r2.add_child(air)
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


func _check(t: String, f: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = t
	c.focus_mode = Control.FOCUS_NONE
	c.toggled.connect(f)
	_vb.add_child(c)
	return c


## 自分のモデルのときだけ出す設定
func _make_own() -> void:
	_own = VBoxContainer.new()
	_own.add_theme_constant_override("separation", 6)
	_vb.add_child(_own)
	var parts := _btn("部品を直す（翼・舵・エンジン・脚・灯り・重心）", Color(1.0, 0.85, 0.5))
	parts.pressed.connect(func(): flight.main.open_plane_editor())
	_own.add_child(parts)
	var turn := _flow(_own)
	_auto_only.append(turn)
	for t in [["左へ90°", Basis(Vector3.UP, PI / 2)], ["前後を逆に", Basis(Vector3.UP, PI)], ["横へ90°", Basis(Vector3.BACK, PI / 2)], ["縦へ90°", Basis(Vector3.RIGHT, PI / 2)]]:
		var b := _btn(t[0], Color(0.85, 0.9, 0.95))
		b.pressed.connect(func(): flight.turn_model(t[1]))
		turn.add_child(b)
	var grid := GridContainer.new()
	grid.columns = 4
	_auto_only.append(grid)
	grid.add_theme_constant_override("h_separation", 8)
	_own.add_child(grid)
	for d in [["span_m", "翼幅 m", 0.5, 150.0, 0.1], ["mass_t", "重さ t", 0.05, 700.0, 0.01], ["vmax_kn", "最高速 kt", 20.0, 100000.0, 1.0]]:
		var s: SpinBox = panel._spin(grid, d[1], d[2], d[3], d[4])
		_spin[d[0]] = s
		s.value_changed.connect(func(v):
			if not _loading:
				flight.edit({d[0]: v}))
		s.allow_greater = d[0] == "vmax_kn"
	var l := Label.new()
	l.text = "動力"
	grid.add_child(l)
	_power = OptionButton.new()
	_power.focus_mode = Control.FOCUS_NONE
	for t in [["自動", "auto"], ["プロペラ", "prop"], ["ジェット", "jet"], ["ロケット", "rocket"]]:
		_power.add_item(t[0])
		_power.set_item_metadata(_power.item_count - 1, t[1])
	_power.item_selected.connect(func(i): flight.edit({"power": _power.get_item_metadata(i), "vmax_kn": 0.0}))
	grid.add_child(_power)
	var sr := HBoxContainer.new()
	_own.add_child(sr)
	_name = LineEdit.new()
	_name.placeholder_text = "名前"
	_name.custom_minimum_size = Vector2(180, 40)
	sr.add_child(_name)
	if OS.has_feature("web"):
		panel._web_number_input(_name, "名前")
	var auto := _btn("数字を自動に", Color(0.85, 0.9, 0.95))
	auto.pressed.connect(func(): flight.edit({"span_m": 0.0, "mass_t": 0.0, "vmax_kn": 0.0}))
	sr.add_child(auto)
	_auto_only.append(auto)
	var sv := _btn("保存", Color(0.6, 1.0, 0.75))
	sv.pressed.connect(func():
		var ok: bool = await flight.save_model(_name.text)
		flight.message.emit("「%s」を保存しました" % flight.record.get("name", "") if ok else "保存できませんでした")
		refresh())
	sr.add_child(sv)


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
		if r.get("kind", "") != "plane":
			continue
		var nm := String(r.get("name", "?"))
		Glyphs.can_show(nm)
		var b := _btn(nm, Color(0.6, 1.0, 0.75) if flight.type == "" and flight.record.get("id") == r["id"] else Color(0.88, 0.95, 1.0))
		b.pressed.connect(func(): flight.choose_record(r))
		_types.add_child(b)
	var own := flight.type == "" and is_instance_valid(flight._model)
	_own.visible = own
	# 部品で決めた機体は、部品の画面で直す
	for c in _auto_only:
		c.visible = not flight.has_build()
	var sp: AircraftSpec = flight._spec if flight.type == "" else (flight.plane.spec if flight.plane else null)
	_info.text = "モデルの形から翼・重心・脚・性能を計算しています…" if flight.busy else (sp.describe() if sp else "")
	_info.visible = _info.text != ""
	if own and sp:
		_loading = true
		_spin["span_m"].set_value_no_signal(sp.span)
		_spin["mass_t"].set_value_no_signal(sp.mass / 1000.0)
		_spin["vmax_kn"].set_value_no_signal(sp.vmax * 1.943844)
		for i in _power.item_count:
			if _power.get_item_metadata(i) == String(flight.record.get("plane", {}).get("power", "auto")):
				_power.select(i)
		if not _name.has_focus():
			_name.text = String(flight.record.get("name", ""))
		_loading = false
	_deck.visible = not flight.deck_info().is_empty()
	_back.visible = flight.active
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


func _search() -> void:
	_airports(_found, Airports.search(_find.text, 12))


func _airports(box: Control, l: Array) -> void:
	for c in box.get_children():
		c.queue_free()
	for a in l:
		var nm := String(a["name"])
		Glyphs.can_show(nm)
		var t := nm + (" %s" % a["iata"] if a["iata"] != "" else "")
		if a.has("dist"):
			t += "  %d km" % roundi(a["dist"] / 1000.0)
		var b := _btn(t, Color(0.88, 0.95, 1.0))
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
