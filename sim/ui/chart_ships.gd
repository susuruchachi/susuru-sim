class_name ChartShips
extends Control
## 海図の、ほかの船への指示の画面。
## - 選んだ地点に出す船を選ぶ一覧 (いろいろな種類の船と、保存した自分の船)
## - 押した船への指示 (ついて来る・横に並ぶ・止まる) と、自分がその船を追いかける・横に並ぶ

const ORDERS: Array = [["自由に航行", TrafficShip.Order.FREE], ["ついて来る", TrafficShip.Order.ASTERN],
	["右に並ぶ", TrafficShip.Order.RIGHT], ["左に並ぶ", TrafficShip.Order.LEFT], ["止まって待つ", TrafficShip.Order.STOP]]
const CHASES: Array = [["後ろを追う", Formation.Spot.ASTERN], ["右に並ぶ", Formation.Spot.RIGHT], ["左に並ぶ", Formation.Spot.LEFT]]
const ON := Color(1.0, 0.85, 0.3)

var chart: ChartPanel
var _bar: PanelContainer
var _box: VBoxContainer
var _order_b: Array[Button] = []
var _chase_b: Array[Button] = []
var _gap_b: Button
var _list: PanelContainer
var _list_box: VBoxContainer
var _at := Vector3.ZERO
var _first := 0        # 出したあとの動き (ORDERS の番号)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar = _panel()
	_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_bar.offset_bottom = -30
	add_child(_bar)
	_box = VBoxContainer.new()
	_bar.add_child(_box)
	var r1 := _row(_box, "この船が")
	for o in ORDERS:
		var b := _button(o[0], func(): _order(o[1]))
		_order_b.append(b)
		r1.add_child(b)
	var r2 := _row(_box, "自分が")
	for c in CHASES:
		var b := _button(c[0], func(): _chase(c[1]))
		_chase_b.append(b)
		r2.add_child(b)
	_gap_b = _button("", _next_gap)
	r2.add_child(_gap_b)
	r2.add_child(_button("船を片付ける", _remove))
	_bar.visible = false

	_list = _panel()
	_list.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_list.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_list.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(_list)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 8)
	_list.add_child(_list_box)
	_list.visible = false


static func _panel() -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.9)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(10)
	p.add_theme_stylebox_override("panel", sb)
	return p


static func _button(t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 42)
	b.add_theme_font_size_override("font_size", 17)
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


static func _row(parent: Control, title: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 6)
	var l := Label.new()
	l.text = title
	l.custom_minimum_size = Vector2(72, 0)
	l.add_theme_font_size_override("font_size", 17)
	r.add_child(l)
	parent.add_child(r)
	return r


## 押してある船 (指示できる船でなければ null)
func _ship() -> TrafficShip:
	if chart.traffic == null or not is_instance_valid(chart._boat) or not chart._boat is TrafficShip:
		return null
	return chart._boat if chart._boat in chart.traffic.ships else null


func _process(_delta: float) -> void:
	if not chart.visible:
		_list.visible = false
		return
	var s := _ship()
	_bar.visible = s != null and not _list.visible
	if not _bar.visible:
		return
	var can: bool = not chart.can_order.is_valid() or chart.can_order.call()
	for i in ORDERS.size():
		_order_b[i].disabled = not can and i in [1, 2, 3]
		_mark(_order_b[i], s.order == ORDERS[i][1])
	var ap := chart.autopilot
	for i in CHASES.size():
		_chase_b[i].disabled = not can
		_mark(_chase_b[i], ap != null and ap.mode == Autopilot.Mode.FOLLOW and ap.lead == s and ap.spot == CHASES[i][1])
	_gap_b.text = "間隔: " + Formation.SPACING[_gap()][0]


static func _mark(b: Button, on: bool) -> void:
	b.modulate = ON if on else Color.WHITE


func _gap() -> int:
	for i in Formation.SPACING.size():
		if is_equal_approx(Formation.SPACING[i][1], chart.traffic.spacing):
			return i
	return 1


func _next_gap() -> void:
	chart.traffic.spacing = Formation.SPACING[(_gap() + 1) % Formation.SPACING.size()][1]


func _order(o: TrafficShip.Order) -> void:
	var s := _ship()
	if s == null:
		return
	if chart.traffic.chased == s and o != TrafficShip.Order.FREE and o != TrafficShip.Order.STOP:
		chart.autopilot.set_mode(Autopilot.Mode.HEADING)     # 互いに追いかけ合わない
	chart.traffic.command(s, o)


## もう一度押すとやめる
func _chase(where: Formation.Spot) -> void:
	var s := _ship()
	var ap := chart.autopilot
	if s == null or ap == null:
		return
	if ap.mode == Autopilot.Mode.FOLLOW and ap.lead == s and ap.spot == where:
		ap.set_mode(Autopilot.Mode.HEADING)
		chart.say("追いかけるのをやめて、今の針路を保ちます")
		return
	ap.follow(s, where)
	chart.say(ap.follow_text())


func _remove() -> void:
	var s := _ship()
	if s:
		chart.traffic.remove_ship(s)
		chart._boat = null


# ---------------------------------------------------------------- 船を出す

## p に出す船の一覧を開く
func open(p: Vector3) -> void:
	var err := chart.traffic.place_error(Vector2(p.x, p.z), 20.0, 2.0)
	if err != "":
		chart.say(err)
		return
	_at = p
	for c in _list_box.get_children():
		_list_box.remove_child(c)
		c.queue_free()
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	var t := Label.new()
	t.text = "ここに出す船"
	t.add_theme_font_size_override("font_size", 20)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	var act := _button("", Callable())
	act.text = "出したら: " + ORDERS[_first][0]
	act.pressed.connect(func():
		_first = (_first + 1) % ORDERS.size()
		act.text = "出したら: " + ORDERS[_first][0])
	head.add_child(act)
	head.add_child(_button("閉じる", func(): _list.visible = false))
	_list_box.add_child(head)
	var own := SavedFleet.ships_to_place() if chart.fleet else []
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.custom_minimum_size = Vector2(minf(660.0, chart.size.x - 60.0), minf(215.0 if own.is_empty() else 440.0, chart.size.y - 130.0))
	_list_box.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	var g := _grid(v)
	for k: String in TrafficBuilder.TYPES:
		var d: Dictionary = TrafficBuilder.TYPES[k]
		g.add_child(_item("%s（約 %d m・%d ノット）" % [d["name"], d["L"], roundi(d["kn"])], func(): _put_type(k)))
	if not own.is_empty():
		var l := Label.new()
		l.text = "保存した自分の船（初めて出す船は用意に時間がかかります）"
		l.add_theme_font_size_override("font_size", 16)
		v.add_child(l)
		g = _grid(v)
		for r: Dictionary in own:
			g.add_child(_item(String(r.get("name", "")), func(): _put_own(r)))
	_list.visible = true
	_list.reset_size()


static func _grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 8)
	g.add_theme_constant_override("v_separation", 8)
	parent.add_child(g)
	return g


static func _item(t: String, cb: Callable) -> Button:
	var b := _button(t, cb)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_text = true
	b.mouse_filter = Control.MOUSE_FILTER_PASS       # 指で一覧を送れるように
	return b


func _start() -> TrafficShip.Order:
	_list.visible = false
	chart._set_pick(null)
	return ORDERS[_first][1]


func _put_type(k: String) -> void:
	var err := chart.traffic.place_type(k, Vector2(_at.x, _at.z), _start())
	if err != "":
		chart.say(err)
		return
	chart._boat = chart.traffic.ships[-1]      # 続けて指示できるように選んでおく
	chart.say("%sを出しました" % TrafficBuilder.TYPES[k]["name"])


func _put_own(r: Dictionary) -> void:
	chart.fleet.place(r, _at, _start())
	chart.say("「%s」を用意しています…" % r.get("name", ""), 60.0)


## 原点が移った
func geo_rebase(sh: Geo.Shift) -> void:
	_at = sh.v3(_at)
