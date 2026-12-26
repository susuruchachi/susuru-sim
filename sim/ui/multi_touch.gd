extends Node
## 2 本目からの指でも、ボタンとスライダーを動かせるようにする (自動で読み込む。project.godot の MultiTouch)。
##
## Godot のボタンはマウスの入力にしか反応せず、指からマウスの入力が作られるのは 1 本目の指だけなので、
## レバーや舵輪を持ったまま別の指でボタンを押しても何も起きない。そこで、マウスにならなかった指が
## ボタンに触れたら、ここで同じ合図 (button_down・pressed・button_up など) を出す。
## 1 本目の指とマウスは Godot に任せる。自分で指を見ている部品 (舵輪・テレグラフなど) には関わらない。

## スクロールする一覧の中では、これより動いたら押したことにしない [px]
const SCROLL_PX := 12.0

var _down := {}             ## 触れている指の番号
var _from_mouse := false    ## 今来る指は、直前にマウスの入力にもなった
var _second := {}           ## マウスになっていない指の番号
var _held := {}             ## 指の番号 → Hold


class Hold:
	var c: Control
	var at: Vector2
	var inside := true
	var scrolls := false
	var look: StyleBox      ## 押している間だけ重ねた見た目
	var before: StyleBox    ## その前に上書きされていた見た目 (無ければ null)


func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().node_added.connect(_watch)


func _exit_tree() -> void:
	get_tree().node_added.disconnect(_watch)
	_end_all()


func _watch(n: Node) -> void:
	if (n is BaseButton or n is Slider) and not n.gui_input.is_connected(_on_gui.bind(n)):
		n.gui_input.connect(_on_gui.bind(n))


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_end_all()
		_down.clear()
		_second.clear()


## マウスの入力は、元になった指の入力のすぐ前に届く
func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.device == InputEvent.DEVICE_ID_EMULATION and event.pressed:
			_from_mouse = true
	elif event is InputEventScreenTouch:
		var i: int = event.index
		if event.pressed:
			if _from_mouse or _down.is_empty():
				_second.erase(i)
			else:
				_second[i] = true
			_down[i] = true
			_from_mouse = false
		else:
			_down.erase(i)
			# 押している間に部品が消えた時など、離した入力が届かなかった分
			_end.call_deferred(i, false)


func _on_gui(event: InputEvent, c: Control) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			if _second.has(event.index):
				_begin(event.index, c, event.position)
		elif _held.has(event.index) and _held[event.index].c == c:
			_end(event.index, not event.canceled)
	elif event is InputEventScreenDrag and _held.has(event.index) and _held[event.index].c == c:
		var h: Hold = _held[event.index]
		if c is Slider:
			_slide(c, event.position)
		elif h.scrolls and event.position.distance_to(h.at) > SCROLL_PX:
			_end(event.index, false)
		else:
			h.inside = Rect2(Vector2.ZERO, c.size).has_point(event.position)


func _begin(i: int, c: Control, pos: Vector2) -> void:
	_end(i, false)
	for k in _held:
		if _held[k].c == c:
			return
	if c is BaseButton and c.disabled or c is Slider and not c.editable:
		return
	var h := Hold.new()
	h.c = c
	h.at = pos
	_held[i] = h
	if c is Slider:
		c.drag_started.emit()
		_slide(c, pos)
		return
	var p := c.get_parent()
	while p and not h.scrolls:
		h.scrolls = p is ScrollContainer
		p = p.get_parent()
	if c is Button:
		h.before = c.get_theme_stylebox("normal") if c.has_theme_stylebox_override("normal") else null
		h.look = c.get_theme_stylebox("pressed")
		c.add_theme_stylebox_override("normal", h.look)
	c.button_down.emit()
	if _held.get(i) == h and c.action_mode == BaseButton.ACTION_MODE_BUTTON_PRESS and not h.scrolls:
		_press(c)


## click: 離した所がボタンの中なら押したことにする
func _end(i: int, click: bool) -> void:
	var h: Hold = _held.get(i)
	if h == null:
		return
	_held.erase(i)
	if not is_instance_valid(h.c):
		return
	if h.c is Slider:
		h.c.drag_ended.emit(true)
		return
	var b := h.c as BaseButton
	if h.look and b.has_theme_stylebox_override("normal") and b.get_theme_stylebox("normal") == h.look:
		if h.before:
			b.add_theme_stylebox_override("normal", h.before)
		else:
			b.remove_theme_stylebox_override("normal")
	if click and h.inside and b.is_visible_in_tree() and not b.disabled and (h.scrolls or b.action_mode == BaseButton.ACTION_MODE_BUTTON_RELEASE):
		_press(b)
	if is_instance_valid(b):
		b.button_up.emit()


func _end_all() -> void:
	for i in _held.keys():
		_end(i, false)


func _press(b: BaseButton) -> void:
	if b is OptionButton or b is MenuButton:
		b.show_popup()
		return
	if b.toggle_mode:
		var g := b.button_group
		if not (b.button_pressed and g and not g.allow_unpress):
			b.button_pressed = not b.button_pressed
	if is_instance_valid(b):
		b.pressed.emit()
		if is_instance_valid(b) and b.button_group:
			b.button_group.pressed.emit(b)


func _slide(s: Slider, pos: Vector2) -> void:
	var g := s.get_theme_icon("grabber").get_size()
	if s is VSlider:
		s.ratio = 1.0 - clampf((pos.y - g.y * 0.5) / maxf(s.size.y - g.y, 1.0), 0.0, 1.0)
	else:
		var r := clampf((pos.x - g.x * 0.5) / maxf(s.size.x - g.x, 1.0), 0.0, 1.0)
		s.ratio = 1.0 - r if s.is_layout_rtl() else r
