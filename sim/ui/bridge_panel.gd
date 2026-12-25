class_name BridgePanel
extends PanelContainer
## 操船の画面 (上の「操船」ボタンで開く): 自動操船と、テレグラフ・舵輪のデザイン、ベル、汽笛の種類と音程。
## 汽笛・テレグラフ・舵輪の設定は乗り物ごとに保存するので、「乗り物」画面の「汽笛・機関音・テレグラフ」の欄にある。

signal tugs_requested

var autopilot: Autopilot
var _resume_b: Button
var telegraph: Telegraph
var wheel: HelmWheel
var weather: Weather
var get_ship: Callable

## スラスターを付ける・外す (key, on)。設定は乗り物に保存される
var set_thruster := Callable()

## スクリューを 1 軸ずつ操作するか (on)。設定は乗り物に保存される
var set_split := Callable()

var _thr_b := {}
var _split_b: Button
var _ap_b: Button
var _cruise_b: Button
var _status: Label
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
	_resume_b = _button(g, func(): autopilot.resume())
	_resume_b.text = "自動航行を再開 (道順を引き直す)"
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

	for k: String in SideThrusters.KEYS:
		_thr_b[k] = _button(g, func():
			var s: Ship = get_ship.call()
			set_thruster.call(k, s.thrusters.get_unit(k).is_empty())
			_refresh())
	_split_b = _button(g, func():
		var s: Ship = get_ship.call()
		if s.screws.units.size() > 1:
			set_split.call(not s.screws.split)
		_refresh())
	_button(g, func(): tugs_requested.emit()).text = "タグボートを呼ぶ…"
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
	note.text = "目的地へ自動航行するには、海図 (M) で地点をタップして「ここへ自動航行」。実在の航路 (分離通航帯・推薦航路など、海図の紫の線) があればそれに沿って走り、陸や浅瀬は先を調べてよけ、近づくと減速して止まります。目的地を岸壁のそばにすると岸壁と平行に止まり、60 m 以上の船はタグボートが押して着岸させます (係留中に出発するとタグが引き離します)。P キーで針路保持の入・切、, と . で針路を 1° ずつ。舵輪を手で回すと自動操船は切れます。スラスターを付けると、テレグラフの右に出るレバー (J/L・U/O キー) で船首・船尾を横へ押せます。止まっているときに一番よく効きます。「タグボートを呼ぶ」では、船のまわりの 6 か所へ 4 隻まで呼んで、押す・引くと力を指示できます (船が速いと効かず、10 ノットで 0)。スクリューが 2 軸以上の船は「1 軸ずつ」にすると軸ごとのレバーが出て、左右を前進・後進に分けるとその場で回れます (テレグラフを動かすと、またまとめて動きます)。アジポッド用のレバーではポッドごと推進器の向きが変わります (±180°)。"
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


func _refresh() -> void:
	_ap_b.text = "自動操船: " + autopilot.mode_name()
	_resume_b.visible = autopilot.can_resume()
	_cruise_b.text = "自動航行の速さ: " + ["", "微速", "半速", "全速"][autopilot.cruise]
	var s: Ship = get_ship.call()
	for k: String in SideThrusters.KEYS:
		_thr_b[k].text = "%s: %s" % [SideThrusters.LABELS[k], "あり" if s and s.thrusters.get_unit(k) else "なし"]
	var nu := s.screws.units.size() if s else 1
	_split_b.disabled = nu < 2
	_split_b.text = "スクリュー: 1 軸だけ" if nu < 2 else "スクリュー (%d 軸): %s" % [nu, "1 軸ずつ" if s.screws.split else "まとめて"]
	var notes := BridgeConfig.horn_midi(s.hull_length if s else 50.0)
	var names: Array[String] = []
	for m in notes:
		names.append("%s %.0f Hz" % [ShipSounds.midi_name(m), ShipSounds.midi_hz(m)])
	_pitch_l.text = "汽笛: %s  %s\n(汽笛・テレグラフ・舵輪は「乗り物」画面の「汽笛・機関音・テレグラフ」で変えられます。乗り物ごとに保存)" % [ShipSounds.HORN_TYPES[BridgeConfig.horn_type]["label"], "  ".join(names)]
	_status.text = autopilot.status


func _process(delta: float) -> void:
	if not visible:
		return
	_t -= delta
	if _t <= 0.0:
		_t = 0.25
		_status.text = autopilot.status
		_ap_b.text = "自動操船: " + autopilot.mode_name()
