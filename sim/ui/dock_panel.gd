class_name DockPanel
extends PanelContainer
## 宇宙船の「港」の画面: 港を選ぶ、そばの軌道や港の中から始める、自動の入港、平行移動のボタン、航海の成績。

const COL := Color(0.5, 0.9, 1.0)

var flight: Flight
var _pick: OptionButton
var _text: Label
var _auto: Button
var _out: Button
var _stop: Button
var _del: Button
var _here: Button
var _move: GridContainer
var _log: Label
var _log_head: Label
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
	vb.add_theme_constant_override("separation", 7)
	add_child(vb)
	_label(vb, "宇宙の港", COL)
	var row := HBoxContainer.new()
	vb.add_child(row)
	_pick = OptionButton.new()
	_pick.focus_mode = Control.FOCUS_NONE
	_pick.custom_minimum_size = Vector2(230, 42)
	_pick.item_selected.connect(func(i):
		SpacePorts.choose(SpacePorts.all()[i].id)
		refresh())
	row.add_child(_pick)
	_del = _button(row, "消す", func():
		SpacePorts.remove(SpacePorts.target().id)
		refresh())
	_del.custom_minimum_size.x = 60
	row = HBoxContainer.new()
	vb.add_child(row)
	_button(row, "港の近くから", func(): flight.start_dock())
	_button(row, "港の中から", func(): flight.start_dock(true))
	_text = _label(vb, "")
	row = HBoxContainer.new()
	vb.add_child(row)
	_auto = _button(row, "", func():
		var d := dock()
		if d.phase in [SpaceDock.Phase.FREE, SpaceDock.Phase.STOP]:
			d.start_auto()
		else:
			d.let_go("自動の入港をやめました"))
	_stop = _button(row, "港に対して止まる", func(): dock().stop())
	_out = _button(row, "出港", func(): dock().leave_port())
	_move = GridContainer.new()
	_move.columns = 3
	vb.add_child(_move)
	for it in [["◀ 左", Vector3.LEFT], ["▲ 上", Vector3.UP], ["右 ▶", Vector3.RIGHT], ["前へ", Vector3.FORWARD], ["▼ 下", Vector3.DOWN], ["後ろへ", Vector3.BACK]]:
		var b := _button(_move, it[0], func(): pass)
		b.custom_minimum_size.x = 104
		b.button_down.connect(func(): flight.touch_slide += it[1])
		b.button_up.connect(func(): flight.touch_slide = Vector3.ZERO)
	_here = _button(vb, "今いる所と向きを、新しい港にする", func():
		var d := dock()
		var n: int = SpacePorts.data().ports.size() + 1
		SpacePorts.add("港 %d" % n, d.at, d.to_world().inverse() * flight.plane.global_basis)
		refresh())
	_log_head = _label(vb, "定期航路の成績（前の宇宙船シムから）", COL)
	_log = _label(vb, "")
	visibility_changed.connect(func():
		flight.touch_slide = Vector3.ZERO
		refresh())


func dock() -> SpaceDock:
	return flight.dock if flight and is_instance_valid(flight.dock) else null


func _label(p: Control, t: String, col := Color(0.85, 0.92, 1.0)) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", col)
	p.add_child(l)
	return l


func _button(p: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(156, 42)
	b.add_theme_font_size_override("font_size", 14)
	b.pressed.connect(func():
		if dock():
			f.call()
			_texts())
	p.add_child(b)
	return b


func refresh() -> void:
	if not is_visible_in_tree():
		return
	_pick.clear()
	var now: String = SpacePorts.target().id
	for p: Dictionary in SpacePorts.all():
		_pick.add_item(p.name)
		if p.id == now:
			_pick.select(_pick.item_count - 1)
	_del.visible = now != SpacePorts.DEFAULT.id
	_log.text = SpacePorts.voyage_text()
	_log.visible = _log.text != ""
	_log_head.visible = _log.visible
	_texts()


func _process(dt: float) -> void:
	_t -= dt
	if _t <= 0.0 and is_visible_in_tree():
		_t = 0.2
		_texts()


func _texts() -> void:
	var d := dock()
	if d == null:
		visible = false
		return
	var docked := d.phase == SpaceDock.Phase.DOCKED
	_text.text = d.text()
	_text.visible = d.on
	_auto.visible = d.on and not docked
	_auto.text = "自動で入港" if d.phase in [SpaceDock.Phase.FREE, SpaceDock.Phase.STOP] else "自動をやめる"
	_stop.visible = _auto.visible
	_out.visible = d.on and docked
	_move.visible = d.on and not docked
	_here.visible = d.on and not docked
	reset_size()
