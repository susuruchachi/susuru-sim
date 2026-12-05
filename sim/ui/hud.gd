class_name Hud
extends CanvasLayer
## 計器表示と、スマホ・タブレット用の簡単なタッチ操作ボタン。

var ship: Ship
var ocean: Ocean
var _label: Label
var _held := {}


func _ready() -> void:
	_label = Label.new()
	_label.position = Vector2(12, 10)
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	add_child(_label)
	if DisplayServer.is_touchscreen_available():
		_make_touch_buttons()


func _make_touch_buttons() -> void:
	var defs := [["▲", "up", Vector2(-170, -230)], ["▼", "down", Vector2(-170, -110)],
		["◀", "left", Vector2(30, -140)], ["▶", "right", Vector2(150, -140)]]
	for d in defs:
		var b := Button.new()
		b.text = d[0]
		b.custom_minimum_size = Vector2(100, 100)
		b.add_theme_font_size_override("font_size", 40)
		var right: bool = d[1] in ["up", "down"]
		b.anchor_left = 1.0 if right else 0.0
		b.anchor_right = b.anchor_left
		b.anchor_top = 1.0
		b.anchor_bottom = 1.0
		b.offset_left = d[2].x
		b.offset_top = d[2].y
		var key: String = d[1]
		b.button_down.connect(func(): _held[key] = true)
		b.button_up.connect(func(): _held.erase(key))
		add_child(b)


func _process(delta: float) -> void:
	if ship == null:
		return
	if _held.has("up"):
		ship.throttle = minf(ship.throttle + 0.4 * delta, 1.0)
	if _held.has("down"):
		ship.throttle = maxf(ship.throttle - 0.4 * delta, -0.5)
	if _held.has("left"):
		ship.rudder = move_toward(ship.rudder, -1.0, 2.4 * delta)
	elif _held.has("right"):
		ship.rudder = move_toward(ship.rudder, 1.0, 2.4 * delta)
	var i := ship.info()
	_label.text = "速度 %5.1f kn   方位 %05.1f°\n出力 %+4d%%  推力 %5.1f kN   舵 %+4d%%\n横揺れ %+5.1f°  縦揺れ %+5.1f°   排水量 %.1f t\n海況 %s  (1〜5で変更)   FPS %d\nW/S: 出力  A/D: 舵  X: 停止  右ドラッグ: 視点" % [
		i.speed_kn, i.heading_deg, int(i.throttle * 100.0), i.thrust_kN, int(i.rudder * 100.0),
		i.roll_deg, i.pitch_deg, i.mass_t, _sea_name(), Engine.get_frames_per_second()]


var sea_level := 2
func _sea_name() -> String:
	return ["凪", "穏やか", "やや波", "波高い", "荒れ"][clampi(sea_level, 0, 4)]
