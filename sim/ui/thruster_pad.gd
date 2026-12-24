class_name ThrusterPad
extends Control
## サイドスラスターのレバー (テレグラフの右)。船首・船尾それぞれ横 1 本で、
## 右へ倒すと船のその端が右へ動く。離してもそのまま、真ん中をタップすると止まる。
## 水色の帯が実際の出力。J/L (船首)・U/O (船尾) キーは押している間だけ全力。

const SIZE := Vector2(230, 116)
const KEYS := {"bow": [KEY_J, KEY_L], "stern": [KEY_U, KEY_O]}
const NAMES := {"bow": "船首", "stern": "船尾"}
const STEP := 0.25

var ship: Ship
## 指の番号 (マウス = -1) → 動かしているレバー
var _drag := {}
var _shown := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	var units: Array[Dictionary] = []
	if ship and is_instance_valid(ship):
		units = ship.thrusters.units
	visible = not units.is_empty()
	mouse_filter = Control.MOUSE_FILTER_STOP if visible else Control.MOUSE_FILTER_IGNORE
	if not visible:
		_drag.clear()
		return
	var typing := get_viewport().gui_get_focus_owner() is LineEdit
	var state := ""
	for u in units:
		var k: Array = KEYS[u.key]
		var d := 0.0 if typing else float(Input.is_key_pressed(k[1])) - float(Input.is_key_pressed(k[0]))
		u.key_cmd = d if d != 0.0 else NAN
		state += "%s%.2f %.2f %.0f;" % [u.key, _want(u), u.out, u.force]
	if state != _shown:
		_shown = state
		queue_redraw()


func _want(u: Dictionary) -> float:
	return u.cmd if is_nan(u.key_cmd) else u.key_cmd


func _row_h() -> float:
	return size.y * 0.5


## i 番目のレバーの溝 (下から詰める)
func _track(i: int) -> Rect2:
	var h := _row_h()
	var y := size.y - h * (ship.thrusters.units.size() - i)
	return Rect2(size.x * 0.09, y + h * 0.42, size.x * 0.82, h * 0.46)


func _has_point(p: Vector2) -> bool:
	if ship == null or not is_instance_valid(ship):
		return false
	return Rect2(0, size.y - _row_h() * ship.thrusters.units.size(), size.x, size.y).has_point(p)


func _gui_input(event: InputEvent) -> void:
	var idx := -1
	var pressed := false
	var released := false
	if event is InputEventScreenTouch:
		idx = event.index
		pressed = event.pressed
		released = not event.pressed
	elif event is InputEventScreenDrag:
		idx = event.index
	elif event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		pressed = event.pressed
		released = not event.pressed
	elif not event is InputEventMouseMotion:
		return
	var units := ship.thrusters.units
	if pressed:
		var i := int((event.position.y - (size.y - _row_h() * units.size())) / _row_h())
		_drag[idx] = units[clampi(i, 0, units.size() - 1)].key
	if not _drag.has(idx):
		return
	accept_event()
	if released:
		_drag.erase(idx)
		return
	var u := ship.thrusters.get_unit(_drag[idx])
	if u:
		var t := _track(0)
		u.cmd = clampf(snappedf((event.position.x - t.get_center().x) / (t.size.x * 0.5) * 1.05, STEP), -1.0, 1.0)


func _draw() -> void:
	if ship == null or not is_instance_valid(ship):
		return
	var font := get_theme_default_font()
	var units := ship.thrusters.units
	var h := _row_h()
	var fs := int(h * 0.22)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.04, 0.1, 0.16, 0.78)
	back.set_corner_radius_all(6)
	draw_style_box(back, Rect2(0, size.y - h * units.size(), size.x, h * units.size()))
	for i in units.size():
		var u := units[i]
		var t := _track(i)
		var c := t.get_center()
		var half := t.size.x * 0.5
		var want := _want(u)
		var txt := "%sスラスター " % NAMES[u.key]
		if absf(want) < 0.01:
			txt += "停止"
		else:
			txt += "%s %d%% %.1f t" % ["右へ" if want > 0.0 else "左へ", roundi(absf(want) * 100.0), absf(u.force) / 9806.65]
		draw_string(font, Vector2(t.position.x, t.position.y - h * 0.12), txt, HORIZONTAL_ALIGNMENT_LEFT, size.x * 0.9, fs, Color(0.88, 0.95, 1.0))
		draw_rect(t, Color(0.0, 0.0, 0.0, 0.5))
		var x: float = c.x + half * u.out
		draw_rect(Rect2(minf(x, c.x), t.position.y, absf(x - c.x), t.size.y), Color(0.2, 0.8, 1.0, 0.55))
		for k in range(-4, 5):
			var tx := c.x + half * k * STEP
			var len := t.size.y * (1.0 if k == 0 else (0.5 if k % 2 == 0 else 0.28))
			draw_line(Vector2(tx, t.end.y - len), Vector2(tx, t.end.y), Color(1, 1, 1, 0.45), 1.5)
		# 両端の外の三角 = 押す向き
		var a := h * 0.12
		for s: float in [-1.0, 1.0]:
			var e := c.x + s * (half + size.x * 0.02)
			draw_colored_polygon(PackedVector2Array([Vector2(e, c.y - a), Vector2(e + s * a, c.y), Vector2(e, c.y + a)]),
				Color(1.0, 0.8, 0.45) if want * s > 0.0 else Color(0.6, 0.7, 0.75))
		var w := h * 0.2
		draw_rect(Rect2(c.x + half * want - w * 0.5, t.position.y - 2, w, t.size.y + 4), Color(1.0, 0.8, 0.45))
