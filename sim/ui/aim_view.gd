class_name AimView
extends Control
## 照準中の画面: 真ん中の十字と距離、砲の状態 (1 門 1 マス)、捉えた船の枠と、下の「捉える」「撃て」ボタン。

signal fire_pressed
signal lock_pressed
signal unlock_pressed
signal stop_pressed

const COL := Color(0.55, 1.0, 0.75)

var guns: NavalGuns
var cam: OrbitCamera
var _bar: HBoxContainer
var _unlock: Button


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_bar = HBoxContainer.new()
	_bar.add_theme_constant_override("separation", 10)
	_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bar)
	_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_bar.offset_bottom = -44
	for d in [["捉える", COL, lock_pressed], ["放す", Color(0.8, 0.85, 0.9), unlock_pressed], ["撃て", Color(1.0, 0.45, 0.35), fire_pressed],
			["照準やめ", Color(0.8, 0.85, 0.9), stop_pressed]]:
		var b := Button.new()
		b.text = d[0]
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(96, 52)
		b.add_theme_font_size_override("font_size", 18)
		b.add_theme_color_override("font_color", d[1])
		var sig: Signal = d[2]
		b.pressed.connect(func(): sig.emit())
		_bar.add_child(b)
		if d[0] == "放す":
			_unlock = b


func _process(_d: float) -> void:
	visible = guns != null and guns.aiming
	if visible:
		_unlock.visible = guns.lock != null
		queue_redraw()


func _draw() -> void:
	var f := get_theme_default_font()
	var c := size * 0.5
	var o := guns.ship.global_position if is_instance_valid(guns.ship) else Vector3.ZERO
	var dist := Vector2(guns.aim.x - o.x, guns.aim.z - o.z).length()
	var brg := fposmod(rad_to_deg(atan2(guns.aim.x - o.x, -(guns.aim.z - o.z))), 360.0)
	if cam and cam.bridge and guns.lock == null:
		for s in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			draw_line(c + s * 10.0, c + s * 42.0, COL, 1.5, true)
		draw_circle(c, 1.5, COL)
	var at := _screen(guns.lock.global_position + Vector3(0, 8, 0) if guns.lock else guns.aim)
	if at.x > -1.0e8 and (guns.lock or not (cam and cam.bridge)):
		for s in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			var p: Vector2 = at + s * 26.0
			draw_line(p, p - Vector2(s.x * 12.0, 0), Color(1.0, 0.45, 0.35), 2.0)
			draw_line(p, p - Vector2(0, s.y * 12.0), Color(1.0, 0.45, 0.35), 2.0)
	var name := NavalGuns.target_name(guns.lock) + "  " if guns.lock else ""
	var text := "%s方位 %03d°  距離 %.1f km" % [name, int(brg), dist / 1000.0]
	var y := size.y - 118.0
	_text(f, Vector2(c.x, y - 22.0), text, 17, COL)
	# 砲の状態
	var ms := guns.active_mounts()
	var n := mini(ms.size(), 24)
	var w := 18.0
	for i in n:
		var r := Rect2(c.x + (i - n * 0.5) * (w + 4.0), y - 8.0, w, 12.0)
		var col: Color = NavalGuns.STATE_COLORS[ms[i].state]
		draw_rect(r, col)
		if ms[i].state == NavalGuns.State.RELOAD:
			draw_rect(Rect2(r.position, Vector2(w * (1.0 - float(ms[i].load) / float(ms[i].reload_s)), 12.0)), col.lerp(Color.WHITE, 0.35))
	var ready := guns.count_state(NavalGuns.State.READY)
	var st := "撃てる砲塔 %d / %d" % [ready, ms.size()]
	if ready == 0 and not ms.is_empty():
		st += "（%s）" % guns._why()
	_text(f, Vector2(c.x, y + 24.0), st, 14, Color(0.9, 0.95, 1.0))


func _text(f: Font, p: Vector2, t: String, sz: int, col: Color) -> void:
	var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
	draw_string_outline(f, p - Vector2(w * 0.5, 0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, 5, Color(0, 0, 0, 0.7))
	draw_string(f, p - Vector2(w * 0.5, 0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)


func _screen(p: Vector3) -> Vector2:
	if cam == null or cam.is_position_behind(p):
		return Vector2(-1.0e9, 0)
	return cam.unproject_position(p)
