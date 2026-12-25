class_name ScrewPad
extends Control
## スクリューを 1 軸ずつ動かすレバー (テレグラフの右。スラスターのレバーがあればその右)。
## 前後に倒す縦のレバーが左舷から右舷の順に並び、段はテレグラフと同じ (全速・半速・微速・停止)。
## 水色の帯が実際の出力。上の「まとめる」をタップするか、テレグラフで指令すると全部の軸がまた一緒に動く。

signal touched
## レバーの出る・消える、数や位置が変わった (まわりの画面をよけさせるため)
signal width_changed

const HEIGHT := 178.0
const COL := 62.0
const HEAD := 0.17
const FOOT := 0.13

var ship: Ship
var _drag := {}
var _shown := ""
var _right := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func active() -> bool:
	return ship != null and is_instance_valid(ship) and ship.screws.split and ship.screws.units.size() > 1


func _process(_delta: float) -> void:
	visible = active()
	var right := box().end.x if visible else 0.0
	if right != _right:
		_right = right
		width_changed.emit()
	mouse_filter = Control.MOUSE_FILTER_STOP if visible else Control.MOUSE_FILTER_IGNORE
	if not visible:
		_drag.clear()
		return
	var state := "%s%.2f" % [ship.thrusters.units.is_empty(), ship.throttle_cmd]
	for u in ship.screws.units:
		state += "%.2f %.2f %s;" % [u.cmd, u.out, u.reverse]
	if state != _shown:
		_shown = state
		queue_redraw()


func _col_w() -> float:
	return size.y * COL / HEIGHT


## レバー全体の枠 (スラスターのレバーが出ていれば、その右へよける)
func box() -> Rect2:
	var x := 0.0 if ship.thrusters.units.is_empty() else size.y / HEIGHT * (ThrusterPad.SIZE.x + 10.0)
	return Rect2(x, 0, _col_w() * ship.screws.units.size(), size.y)


func _track(i: int) -> Rect2:
	var b := box()
	var w := _col_w()
	return Rect2(b.position.x + w * (i + 0.3), size.y * (HEAD + 0.13), w * 0.4, size.y * (1.0 - HEAD - FOOT - 0.17))


## 段 (-3〜3) の縦の位置
func _y(t: Rect2, v: float) -> float:
	return t.get_center().y - v / 3.0 * t.size.y * 0.5


## 出力 → 段 (小数)
static func notch(v: float) -> float:
	var s := signf(v)
	var a := absf(v)
	var prev := 0.0
	for k in range(1, 4):
		var th := absf(Telegraph.THROTTLE[k * int(s)]) if s != 0.0 else 0.0
		if a <= th:
			return s * (k - 1 + (a - prev) / maxf(th - prev, 1e-6))
		prev = th
	return 3.0 * s


func _has_point(p: Vector2) -> bool:
	return active() and box().has_point(p)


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
	if not active():
		return
	var p: Vector2 = event.position
	if pressed:
		if p.y < size.y * HEAD:
			ship.screws.follow_all()
			accept_event()
			return
		_drag[idx] = clampi(int((p.x - box().position.x) / _col_w()), 0, ship.screws.units.size() - 1)
	if not _drag.has(idx):
		return
	accept_event()
	if released:
		_drag.erase(idx)
		return
	var i: int = _drag[idx]
	if i >= ship.screws.units.size():
		return
	var t := _track(i)
	var v := clampi(roundi((t.get_center().y - p.y) / (t.size.y * 0.5) * 3.0), -3, 3)
	ship.screws.set_cmd(i, Telegraph.THROTTLE[v])
	touched.emit()


func _draw() -> void:
	if not active():
		return
	var font := get_theme_default_font()
	var units := ship.screws.units
	var b := box()
	var w := _col_w()
	var fs := int(size.y * 0.075)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.04, 0.1, 0.16, 0.78)
	back.set_corner_radius_all(6)
	draw_style_box(back, b)
	var on := ship.screws.is_split_now()
	var head := StyleBoxFlat.new()
	head.bg_color = Color(0.55, 0.38, 0.12, 0.9) if on else Color(0.2, 0.28, 0.34, 0.8)
	head.set_corner_radius_all(5)
	draw_style_box(head, Rect2(b.position + Vector2(4, 4), Vector2(b.size.x - 8, size.y * HEAD - 6)))
	draw_string(font, Vector2(b.position.x, size.y * HEAD * 0.7), "まとめる" if on else "スクリュー", HORIZONTAL_ALIGNMENT_CENTER, b.size.x, fs, Color(0.95, 0.97, 1.0))
	for i in units.size():
		var u := units[i]
		var t := _track(i)
		var cx := t.get_center().x
		var left := b.position.x + w * i
		draw_string(font, Vector2(left, t.position.y - size.y * 0.035), ShipScrews.name_of(i, units.size()),
			HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(0.88, 0.95, 1.0))
		draw_rect(t, Color(0.0, 0.0, 0.0, 0.5))
		var y0 := _y(t, 0.0)
		if not u.reverse:
			draw_rect(Rect2(t.position.x, y0, t.size.x, t.end.y - y0), Color(0.5, 0.15, 0.12, 0.55))
		var y := _y(t, notch(u.out))
		draw_rect(Rect2(t.position.x, minf(y, y0), t.size.x, absf(y - y0)), Color(0.2, 0.8, 1.0, 0.55))
		for k in range(-3, 4):
			var len := t.size.x * (1.0 if k == 0 else 0.4)
			draw_line(Vector2(t.position.x, _y(t, k)), Vector2(t.position.x + len, _y(t, k)), Color(1, 1, 1, 0.45), 1.5)
		var own := not is_nan(u.cmd)
		var want: float = u.cmd if own else ship.throttle_cmd
		if not u.reverse:
			want = maxf(want, 0.0)
		var h := size.y * 0.055
		draw_rect(Rect2(cx - t.size.x * 0.75, _y(t, notch(want)) - h * 0.5, t.size.x * 1.5, h),
			Color(1.0, 0.8, 0.45) if own else Color(0.6, 0.7, 0.75))
		draw_string(font, Vector2(left, size.y * (1.0 - FOOT * 0.3)), "%+d%%" % roundi(u.out * 100.0) if absf(u.out) > 0.005 else "停止",
			HORIZONTAL_ALIGNMENT_CENTER, w, fs, Color(1.0, 0.54, 0.45) if u.out < -0.005 else Color(0.88, 0.95, 1.0))
