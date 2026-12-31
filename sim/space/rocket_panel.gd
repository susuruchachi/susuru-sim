class_name RocketPanel
extends PanelContainer
## 「宇宙船」の画面: ロケットを選ぶ (内蔵・自分のモデル) → 打ち上げる所を選ぶ (世界の発射場・今いる所・軌道の上)。

var flight: Flight
var panel: ModelPanel
var _vb: VBoxContainer
var _scroll: ScrollContainer
var _types: HFlowContainer
var _info: Label
var _craft: CheckBox
var _back: Button
var _groups: HFlowContainer
var _stars: HFlowContainer
var _body: Label
var _go: Array[Button] = []
var _group := 0
var _pick := "moon"
var _about := {}                 # 内蔵のロケットの説明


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
	_types = _flow()
	_craft = CheckBox.new()
	_craft.text = "この 3D モデルを宇宙船として飛ばす"
	_craft.focus_mode = Control.FOCUS_NONE
	_craft.toggled.connect(func(on): flight.set_craft(on))
	_vb.add_child(_craft)
	_info = _label("", Color(0.75, 0.86, 0.95))
	_btn(_vb, "自分の宇宙船を作る・直す", Color(0.6, 1.0, 0.75), func(): flight.main.open_craft_editor("spacecraft"))
	_head("打ち上げ（押すと、その場所の発射台に立ちます。重力場機関の船は水や地面から）")
	var f := _flow()
	for s: Dictionary in RocketBuilder.SITES:
		_btn(f, s.name, Color(0.88, 0.95, 1.0), func(): _start(flight.start_pad.bind(s.lat, s.lon, s.name, s.y)))
	_btn(f, "今いる所のそば", Color(0.6, 1.0, 0.75), func(): _start(flight.start_pad_here))
	_btn(f, "軌道の上から（高さ 400 km）", Color(0.75, 0.8, 1.0), func(): _start(flight.start_orbit))
	_btn(f, "ISS のそばから（本物が今いる所）", Color(0.75, 0.8, 1.0), func(): _start(flight.start_iss))
	_label("「自動で軌道へ」で打ち上げ、「自動で帰還」で地上へ戻ります。立って降りられる機体は発射台へ、カプセルは近くの海へ降ります。「飛行機」の画面で目的地を選んでおくと、立って降りる機体はそこへ降ります。", Color(0.65, 0.75, 0.82))
	_head("太陽系の天体へ")
	_groups = _flow()
	_stars = _flow()
	_body = _label("", Color(0.75, 0.86, 0.95))
	var g := _flow()
	_go.append(_btn(g, "軌道の上から", Color(0.75, 0.8, 1.0), func(): _start(flight.start_body.bind(_pick, Flight.At.ORBIT))))
	_go.append(_btn(g, "地面から", Color(0.75, 0.8, 1.0), func(): _start(flight.start_body.bind(_pick, Flight.At.GROUND))))
	_go.append(_btn(g, "自動で向かう", Color(0.6, 1.0, 0.75), func():
		flight.main.hud.close_panels()
		flight.travel_to(_pick)))
	_label("「自動で向かう」は、選んだ船で行き先まで飛びます（飛んでいなければ地球の軌道から）。燃料が減るロケットは、本物と同じように出発に良い日まで待ってから飛び、燃料が足りなければ出発せずに知らせます。帰りは「自動で帰還」です。", Color(0.65, 0.75, 0.82))
	_back = _btn(_vb, "船に戻る", Color(1.0, 0.8, 0.45), func():
		flight.main.hud.close_panels()
		flight.leave())
	_label("地球・惑星の画像: Solar System Scope (CC BY 4.0)、NASA / JPL / USGS / JAXA。地形: USGS。軌道: JPL Horizons。ISS の形: NASA、軌道: CelesTrak", Color(0.5, 0.6, 0.68))
	flight.changed.connect(func():
		if visible:
			refresh())
	visibility_changed.connect(func():
		if visible:
			refresh())


func refresh() -> void:
	var win := get_viewport_rect().size
	_scroll.custom_minimum_size = Vector2(minf(520.0, win.x - 50.0), minf(win.y - 110.0 - UiScale.top, 560.0))
	for c in _types.get_children():
		c.queue_free()
	var on := Color(0.6, 1.0, 0.75)
	var off := Color(0.88, 0.95, 1.0)
	for t in RocketBuilder.TYPES:
		_btn(_types, RocketBuilder.TYPES[t], on if flight.type == t else off, func(): flight.choose(t))
	for r in VehicleLibrary.list():
		if Flight.kind_of(r) != "spacecraft":
			continue
		var nm := String(r.get("name", "?"))
		Glyphs.can_show(nm)
		_btn(_types, nm, on if flight.type == "" and flight.record.get("id") == r["id"] else off, func(): flight.choose_record(r))
	var own := flight.type == ""
	_craft.visible = own
	if own:
		var nm := String(flight.record.get("name", ""))
		Glyphs.can_show(nm)
		_craft.text = "「%s」を宇宙船として飛ばす" % nm
		_craft.set_pressed_no_signal(Flight.is_rocket(flight.record))
	var ok := flight.picked_rocket()
	if flight.busy:
		_info.text = "モデルの形から、噴射口や重さを決めています…"
	elif not ok:
		_info.text = "ロケットを選んでください。自分の 3D モデルは「自分の宇宙船を作る・直す」で開きます。"
	else:
		var sp: AircraftSpec = flight.plane.spec if flight.active and flight.plane and flight.plane.spec.rocket else flight._spec if flight.type == "" else null
		if sp == null and flight.type != "" and not _about.has(flight.type):
			var made := RocketBuilder.build(flight.type)
			_about[flight.type] = (made[1] as AircraftSpec).rocket.describe()
			made[0].free()
		_info.text = sp.rocket.describe() if sp else String(_about.get(flight.type, ""))
	_info.visible = _info.text != ""
	_bodies()
	_back.visible = flight.active
	_shrink()


const GROUPS := ["太陽と惑星", "月・衛星", "小惑星・準惑星・彗星"]


static func group_of(b: Solar.Body) -> int:
	return 1 if b.up and b.up.id != "sun" else 0 if b.id == "sun" or not b.std.is_empty() and b.id != "pluto" else 2


func _bodies() -> void:
	Solar.setup()
	for c in _groups.get_children() + _stars.get_children():
		c.queue_free()
	var on := Color(0.6, 1.0, 0.75)
	var off := Color(0.88, 0.95, 1.0)
	for i in GROUPS.size():
		_btn(_groups, GROUPS[i], on if i == _group else off, func():
			_group = i
			for b in Solar.bodies:
				if group_of(b) == i and b.id != "earth":
					_pick = b.id
					break
			refresh())
	for b in Solar.bodies:
		if group_of(b) != _group or b.id == "earth":
			continue
		_btn(_stars, b.name, on if b.id == _pick else off, func():
			_pick = b.id
			flight.main.space.view.target = b.id
			refresh())
	var b := Solar.body(_pick)
	_body.text = about(b)
	_go[1].text = "地面から" if b.solid() else "雲の上から（中へ入れます）" if b.up else "表面の上から（中へ入れます）"
	var r := flight.rocket()
	_go[2].visible = r == null or Solar.main != b


static func about(b: Solar.Body) -> String:
	var g := b.gm / (b.r * b.r)
	var day := absf(TAU / b.spin) / 3600.0 if b.spin != 0.0 else 0.0
	var t := "%s: 直径 %s・重力 地球の %s 倍" % [b.name, RocketHud.dist(b.r * 2.0), String.num(g / 9.81, 2 if g > 0.1 else 6)]
	if day > 0.0:
		t += "・自転 " + ("%.1f 時間" % day if day < 72.0 else "%.1f 日" % (day / 24.0))
	if b.solid() and not b.air.is_empty() and b.air.p0 > 0.0001:
		t += "・気圧 %s 気圧・気温 %d ℃" % [String.num(b.air.p0, 3), roundi(b.air.T - 273.0)]
	if b.note != "":
		t += "。" + b.note
	if b.guess:
		t += "\n（表面の全体の写真がないので、模様は似た天体から想像したものです）"
	return t


## 中身の高さに合わせる (画面より長ければ、なぞって送る)
func _shrink() -> void:
	await get_tree().process_frame
	_scroll.custom_minimum_size.y = minf(_vb.get_combined_minimum_size().y + 4.0, minf(get_viewport_rect().size.y - 110.0 - UiScale.top, 560.0))
	await get_tree().process_frame
	reset_size()


func _start(f: Callable) -> void:
	if flight.busy:
		flight.message.emit("機体を計算しています。少し待ってください")
		return
	if not flight.picked_rocket():
		flight.choose("saturn5")
	flight.main.hud.close_panels()
	f.call()


func _head(t: String) -> void:
	var l := _label(t, Color(0.55, 0.85, 1.0))
	l.add_theme_font_size_override("font_size", 16)


func _label(t: String, col: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", col)
	_vb.add_child(l)
	return l


func _flow() -> HFlowContainer:
	var h := HFlowContainer.new()
	h.add_theme_constant_override("h_separation", 6)
	h.add_theme_constant_override("v_separation", 6)
	_vb.add_child(h)
	return h


func _btn(to: Control, t: String, col: Color, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	b.custom_minimum_size.y = 40
	b.add_theme_font_size_override("font_size", 15)
	b.add_theme_color_override("font_color", col)
	b.pressed.connect(f)
	to.add_child(b)
	return b
