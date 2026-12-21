class_name BridgePanel
extends PanelContainer
## 操船の画面 (上の「操船」ボタンで開く): 自動操船と、テレグラフ・舵輪のデザイン、ベル、汽笛の種類と音程。
## 押すたびに次の値へ切り替わるボタンを並べる (スマホでも押しやすいように)。選んだものは settings.cfg に保存。

var autopilot: Autopilot
var telegraph: Telegraph
var wheel: HelmWheel
var weather: Weather
var get_ship: Callable

var _ap_b: Button
var _cruise_b: Button
var _status: Label
var _tg_b: Button
var _bell_b: Button
var _wheel_b: Button
var _horn_b: Button
var _pitch_l: Label
var _t := 0.0


func _ready() -> void:
	BridgeConfig.load_cfg()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.86)
	sb.border_color = Color(1.0, 0.8, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	add_child(outer)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	outer.add_child(g)

	_ap_b = _button(g, func():
		autopilot.set_mode(Autopilot.Mode.OFF if autopilot.mode != Autopilot.Mode.OFF else Autopilot.Mode.HEADING))
	_cruise_b = _button(g, func():
		autopilot.cruise = 3 if autopilot.cruise == 1 else autopilot.cruise - 1
		_refresh())
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 4)
	for d in [-10, -1, 1, 10]:
		var b := _button(hb, func(): autopilot.nudge(d))
		b.text = "針路 %+d°" % d
		b.custom_minimum_size = Vector2(132, 44)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	outer.add_child(hb)
	g = GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 14)
	_status.add_theme_color_override("font_color", Color(0.0, 1.0, 0.8))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(540, 0)
	outer.add_child(_status)
	outer.add_child(g)

	_tg_b = _button(g, func():
		BridgeConfig.telegraph = BridgeConfig.next_key(BridgeConfig.TELEGRAPHS, BridgeConfig.telegraph)
		telegraph.set_design(BridgeConfig.telegraph)
		_changed())
	_bell_b = _button(g, func():
		BridgeConfig.bell = BridgeConfig.next_key(ShipSounds.BELLS, BridgeConfig.bell)
		telegraph._ring(false)
		_changed())
	_wheel_b = _button(g, func():
		BridgeConfig.wheel = BridgeConfig.next_key(BridgeConfig.WHEELS, BridgeConfig.wheel)
		wheel.set_design(BridgeConfig.wheel)
		_changed())
	_horn_b = _button(g, func():
		BridgeConfig.horn_type = BridgeConfig.next_key(ShipSounds.HORN_TYPES, BridgeConfig.horn_type)
		_changed())
	var ph := HBoxContainer.new()
	ph.add_theme_constant_override("separation", 4)
	for item in [["音程 ▼", -1], ["音程 ▲", 1], ["音程: 自動", 0]]:
		var d: int = item[1]
		var b := _button(ph, func(): _shift(d))
		b.text = item[0]
		b.custom_minimum_size = Vector2(88, 44)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	g.add_child(ph)
	var horn := _button(g, func(): pass)
	horn.text = "汽笛を鳴らす (押している間・F キー)"
	horn.button_down.connect(func(): weather.horn(true))
	horn.button_up.connect(func(): weather.horn(false))
	_pitch_l = Label.new()
	_pitch_l.add_theme_font_size_override("font_size", 14)
	_pitch_l.add_theme_color_override("font_color", Color(1.0, 0.9, 0.65))
	outer.add_child(_pitch_l)
	var note := Label.new()
	note.add_theme_font_size_override("font_size", 13)
	note.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9))
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(540, 0)
	note.text = "目的地へ自動航行するには、海図 (M) で地点をタップして「ここへ自動航行」。実在の航路 (分離通航帯・推薦航路など、海図の紫の線) があればそれに沿って走り、陸や浅瀬は先を調べてよけ、近づくと減速して止まります。目的地を岸壁のそばにすると岸壁と平行に止まり、60 m 以上の船はタグボートが押して着岸させます (係留中に出発するとタグが引き離します)。P キーで針路保持の入・切、, と . で針路を 1° ずつ。舵輪を手で回すと自動操船は切れます。アジポッド用のレバーではポッドごと推進器の向きが変わります (±180°)。"
	outer.add_child(note)
	autopilot.changed.connect(_refresh)
	_refresh()


func _button(parent: Control, cb: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(270, 44)
	b.add_theme_font_size_override("font_size", 16)
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _shift(d: int) -> void:
	if d == 0:
		BridgeConfig.horn_shift = BridgeConfig.AUTO_SHIFT
	else:
		var s: Ship = get_ship.call()
		var cur := BridgeConfig.horn_shift
		if cur == BridgeConfig.AUTO_SHIFT:
			cur = ShipSounds.auto_shift(BridgeConfig.horn_type, s.hull_length if s else 50.0)
		BridgeConfig.horn_shift = clampi(cur + d, -24, 24)
	_changed()
	# 試しに短く鳴らす
	weather.horn(true)
	get_tree().create_timer(0.6).timeout.connect(func(): weather.horn(false))


func _changed() -> void:
	BridgeConfig.save_cfg()
	_refresh()


func _refresh() -> void:
	_ap_b.text = "自動操船: " + autopilot.mode_name()
	_cruise_b.text = "自動航行の速さ: " + ["", "微速", "半速", "全速"][autopilot.cruise]
	_tg_b.text = "テレグラフ: " + BridgeConfig.TELEGRAPHS[BridgeConfig.telegraph]
	_bell_b.text = "ベル: " + ShipSounds.BELLS[BridgeConfig.bell]
	_wheel_b.text = "舵輪: " + BridgeConfig.WHEELS[BridgeConfig.wheel]
	_horn_b.text = "汽笛: " + ShipSounds.HORN_TYPES[BridgeConfig.horn_type]["label"]
	var s: Ship = get_ship.call()
	var notes := BridgeConfig.horn_midi(s.hull_length if s else 50.0)
	var names: Array[String] = []
	for m in notes:
		names.append("%s %.0f Hz" % [ShipSounds.midi_name(m), ShipSounds.midi_hz(m)])
	_pitch_l.text = "汽笛の音程%s: %s" % [" (自動・船の長さに合わせる)" if BridgeConfig.horn_shift == BridgeConfig.AUTO_SHIFT else "", "  ".join(names)]
	_status.text = autopilot.status


func _process(delta: float) -> void:
	if not visible:
		return
	_t -= delta
	if _t <= 0.0:
		_t = 0.25
		_status.text = autopilot.status
		_ap_b.text = "自動操船: " + autopilot.mode_name()
