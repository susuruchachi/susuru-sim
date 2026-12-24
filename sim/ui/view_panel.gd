class_name ViewPanel
extends PanelContainer
## 視点の画面 (上の「視点」の右の「▼」で開く): 視点を選ぶ・今見えているままを足す・足した視点の名前・位置・向きを直す。
## 視点そのものは乗り物ごとに ModelPanel.views にある。

signal view_picked(i: int)
signal add_pressed
signal remove_pressed
## 押している間、毎フレーム。d = 見ている向きを前 (-Z) とした向き
signal moved(d: Vector3, dt: float)
signal move_ended
signal look_saved

var panel: ModelPanel
var get_view: Callable

const COL := Color(0.85, 0.75, 1.0)
var _list: GridContainer
var _edit: VBoxContainer
var _name: LineEdit
var _del: Button
var _del_armed := false
var _move := Vector3.ZERO


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.86)
	sb.border_color = COL
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	add_child(vb)
	_list = _grid(vb)
	var add := _button(vb, "＋ 今見えているままを視点に追加")
	add.add_theme_color_override("font_color", COL)
	add.pressed.connect(func(): add_pressed.emit())
	_edit = VBoxContainer.new()
	_edit.add_theme_constant_override("separation", 6)
	vb.add_child(_edit)
	_name = LineEdit.new()
	_name.placeholder_text = "視点の名前"
	_name.max_length = 20
	_name.custom_minimum_size = Vector2(0, 40)
	_name.text_changed.connect(func(t): panel.rename_view(get_view.call(), t))
	_name.text_submitted.connect(func(_t): _name.release_focus())
	_edit.add_child(_name)
	if OS.has_feature("web"):
		panel._web_number_input(_name, "視点の名前")
	var g := _grid(_edit)
	for d in [["左へ", Vector3.LEFT], ["前へ", Vector3.FORWARD], ["右へ", Vector3.RIGHT],
			["下へ", Vector3.DOWN], ["後ろへ", Vector3.BACK], ["上へ", Vector3.UP]]:
		var b := _button(g, d[0])
		b.button_down.connect(func(): _move = d[1])
		b.button_up.connect(_stop)
	var g2 := _grid(_edit, 2)
	_button(g2, "今の向きを覚える").pressed.connect(func(): look_saved.emit())
	_del = _button(g2, "")
	_del.pressed.connect(func():
		if _del_armed:
			_del_armed = false
			remove_pressed.emit()
		else:
			_del_armed = true
			_del.text = "もう一度押すと削除")
	visibility_changed.connect(func():
		if visible:
			refresh()
		else:
			_name.release_focus()
			_stop())
	refresh()


func _process(delta: float) -> void:
	if _move != Vector3.ZERO:
		moved.emit(_move, delta)


func _stop() -> void:
	if _move != Vector3.ZERO:
		_move = Vector3.ZERO
		move_ended.emit()


func refresh() -> void:
	if not visible or _list == null:
		return
	var cur: int = get_view.call()
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	for i in range(-1, panel.views.size() + 1):
		var b := _button(_list, "外から" if i < 0 else panel.view_name(i))
		b.toggle_mode = true
		b.set_pressed_no_signal(i == cur)
		if i == cur:
			b.add_theme_color_override("font_pressed_color", COL)
		b.pressed.connect(func(): view_picked.emit(i))
	_edit.visible = cur > 0
	if cur > 0:
		var n := String(panel.views[cur - 1].get("name", ""))
		if _name.text != n:
			_name.text = n
	_del_armed = false
	_del.text = "この視点を削除"
	reset_size.call_deferred()


func _grid(parent: Control, cols := 3) -> GridContainer:
	var g := GridContainer.new()
	g.columns = cols
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	parent.add_child(g)
	return g


func _button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(112, 44)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_text = true
	b.add_theme_font_size_override("font_size", 16)
	parent.add_child(b)
	return b
