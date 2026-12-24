class_name BridgeTab
extends VBoxContainer
## 乗り物の画面の「船橋・汽笛」の欄: テレグラフ・舵輪のデザイン、ベル、汽笛の種類と音 (和音は 1 音ずつ変えられる)。
## 値は BridgeConfig に入れ、BridgeConfig.changed() で乗り物の記録に保存される。

const ENGINE_VOLS := {"0": "切", "0.5": "50%", "1": "100%", "1.5": "150%", "2": "200%"}

## 船の長さ [m] (汽笛の音程を自動で決めるのに使う)
var get_length := Callable()

## 「自動」のときに選ばれる機関の形式
var get_auto_engine := Callable()

var _tg: OptionButton
var _bell: OptionButton
var _wheel: OptionButton
var _horn: OptionButton
var _auto: CheckBox
var _notes: VBoxContainer
var _info: Label
var _players: Array[AudioStreamPlayer] = []
var _engine: OptionButton
var _engine_vol: OptionButton
var _engine_now: Label
var _engine_try: EngineVoice
var _engine_on := false
var _engine_r := 0.0


func _ready() -> void:
	BridgeConfig.load_cfg()
	add_theme_constant_override("separation", 8)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 8)
	g.add_theme_constant_override("v_separation", 6)
	add_child(g)
	_tg = _option(g, "テレグラフ", BridgeConfig.TELEGRAPHS, func(k): BridgeConfig.telegraph = k)
	_bell = _option(g, "ベルの音", ShipSounds.BELLS, func(k): BridgeConfig.bell = k)
	_wheel = _option(g, "舵輪", BridgeConfig.WHEELS, func(k): BridgeConfig.wheel = k)
	var horns := {}
	for k in ShipSounds.HORN_TYPES:
		horns[k] = ShipSounds.HORN_TYPES[k]["label"]
	_horn = _option(g, "汽笛の種類", horns, func(k):
		BridgeConfig.horn_type = k
		BridgeConfig.horn_custom = [])

	var t := Label.new()
	t.text = "汽笛の音 (和音は 1 音ずつ)"
	t.add_theme_font_size_override("font_size", 16)
	add_child(t)
	_auto = CheckBox.new()
	_auto.text = "船の長さに合わせて自動 (長い船ほど低く)"
	_auto.focus_mode = Control.FOCUS_NONE
	_auto.toggled.connect(func(on: bool):
		if on:
			BridgeConfig.horn_custom = []
			BridgeConfig.horn_shift = BridgeConfig.AUTO_SHIFT
		else:
			_make_custom()
		BridgeConfig.changed())
	add_child(_auto)
	var all := HBoxContainer.new()
	all.add_theme_constant_override("separation", 4)
	var al := Label.new()
	al.text = "全部の音"
	al.custom_minimum_size = Vector2(110, 0)
	all.add_child(al)
	for d in [-12, -1, 1, 12]:
		_small(all, _arrow(d), func(): _shift_all(d))
	add_child(all)
	_notes = VBoxContainer.new()
	_notes.add_theme_constant_override("separation", 4)
	add_child(_notes)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_small(row, "音を足す", _add_note)
	_small(row, "種類の標準に戻す", func():
		BridgeConfig.horn_custom = []
		BridgeConfig.horn_shift = BridgeConfig.AUTO_SHIFT
		BridgeConfig.changed())
	var play := _small(row, "鳴らしてみる", func(): pass)
	play.button_down.connect(func(): _preview(true))
	play.button_up.connect(func(): _preview(false))
	add_child(row)
	_make_engine()
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(300, 0)
	_info.add_theme_font_size_override("font_size", 13)
	_info.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9))
	_info.text = "▼▲ = 半音、▼▼▲▲ = 1 オクターブ。音を 1 つ変えると自動は切れます。ここでの設定は乗り物ごとに保存され、その乗り物を開くと戻ります。音の高さは国際規則 (COLREG) の目安: 200 m 以上 70〜200 Hz、75〜200 m 130〜350 Hz、20〜75 m 250〜700 Hz。"
	add_child(_info)
	refresh()


## 機関音: 形式・大きさと試し聞き (押している間、停止から全速まで回していく)
func _make_engine() -> void:
	var t := Label.new()
	t.text = "機関音"
	t.add_theme_font_size_override("font_size", 16)
	add_child(t)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 8)
	g.add_theme_constant_override("v_separation", 6)
	add_child(g)
	_engine = _option(g, "機関の形式", BridgeConfig.engine_types(), func(k): BridgeConfig.engine_type = k)
	_engine_vol = _option(g, "機関音の大きさ", ENGINE_VOLS, func(k): BridgeConfig.engine_volume = float(k))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var b := _small(row, "機関を回してみる (押している間)", func(): pass)
	b.button_down.connect(func(): _engine_on = true)
	b.button_up.connect(func(): _engine_on = false)
	_engine_now = Label.new()
	_engine_now.add_theme_font_size_override("font_size", 13)
	add_child(row)
	add_child(_engine_now)
	_engine_try = EngineVoice.new()
	_engine_try.flat = true
	# 乗り物の画面ではシミュレーションが止まっているので、ここだけ動かす
	_engine_try.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_engine_try)
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		_engine_on = false
	if not _engine_on or ShipSounds.muted:
		_engine_r = 0.0
		_engine_try.stop()
		return
	_engine_r = move_toward(_engine_r, 1.0, delta / 6.0)
	var type := _engine_type()
	# 試し聞きのスクリューの回転: 小さな船ほど速い
	_engine_try.play(type, _engine_r, clampf(9000.0 / _length(), 75.0, 200.0), _engine_r, 1.0, BridgeConfig.engine_volume * 0.7, delta)


func _engine_type() -> String:
	if BridgeConfig.engine_type != "auto":
		return BridgeConfig.engine_type
	return String(get_auto_engine.call()) if get_auto_engine.is_valid() else EngineSounds.auto_type(_length(), 0.0, [])


func _length() -> float:
	return float(get_length.call()) if get_length.is_valid() else 50.0


## BridgeConfig の今の値を画面に出す (乗り物を開いたときなど)
func refresh() -> void:
	if _tg == null:
		return
	_select(_tg, BridgeConfig.TELEGRAPHS, BridgeConfig.telegraph)
	_select(_bell, ShipSounds.BELLS, BridgeConfig.bell)
	_select(_wheel, BridgeConfig.WHEELS, BridgeConfig.wheel)
	_select(_horn, ShipSounds.HORN_TYPES, BridgeConfig.horn_type)
	_select(_engine, BridgeConfig.engine_types(), BridgeConfig.engine_type)
	var vol := ENGINE_VOLS.keys()
	vol.sort_custom(func(a, b): return absf(float(a) - BridgeConfig.engine_volume) < absf(float(b) - BridgeConfig.engine_volume))
	_select(_engine_vol, ENGINE_VOLS, vol[0])
	_engine_now.text = "今: %s" % EngineSounds.TYPES[_engine_type()]["label"] if BridgeConfig.engine_type == "auto" else ""
	_auto.set_block_signals(true)
	_auto.button_pressed = BridgeConfig.horn_custom.is_empty() and BridgeConfig.horn_shift == BridgeConfig.AUTO_SHIFT
	_auto.set_block_signals(false)
	for c in _notes.get_children():
		c.queue_free()
	var notes := BridgeConfig.horn_midi(_length())
	for i in notes.size():
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 4)
		var l := Label.new()
		l.custom_minimum_size = Vector2(110, 0)
		l.text = "音 %d: %s\n%.0f Hz" % [i + 1, ShipSounds.midi_name(notes[i]), ShipSounds.midi_hz(notes[i])]
		hb.add_child(l)
		for d in [-12, -1, 1, 12]:
			_small(hb, _arrow(d), func(): _shift_note(i, d))
		if notes.size() > 1:
			_small(hb, "消す", func(): _remove_note(i))
		_notes.add_child(hb)


## 今の音を自分の音として持つ (1 音ずつ変える前に)
func _make_custom() -> void:
	if BridgeConfig.horn_custom.is_empty():
		BridgeConfig.horn_custom = BridgeConfig.horn_midi(_length())


func _shift_note(i: int, d: int) -> void:
	_make_custom()
	BridgeConfig.horn_custom[i] = clampi(BridgeConfig.horn_custom[i] + d, 24, 108)
	BridgeConfig.changed()
	_beep()


func _shift_all(d: int) -> void:
	_make_custom()
	for i in BridgeConfig.horn_custom.size():
		BridgeConfig.horn_custom[i] = clampi(BridgeConfig.horn_custom[i] + d, 24, 108)
	BridgeConfig.changed()
	_beep()


func _add_note() -> void:
	_make_custom()
	if BridgeConfig.horn_custom.size() >= 6:
		return
	BridgeConfig.horn_custom.append(clampi(BridgeConfig.horn_custom.max() + 4, 24, 108))
	BridgeConfig.changed()
	_beep()


func _remove_note(i: int) -> void:
	_make_custom()
	BridgeConfig.horn_custom.remove_at(i)
	BridgeConfig.changed()


## ベルを鳴らしてみる
func _ring() -> void:
	if ShipSounds.muted:
		return
	var p := AudioStreamPlayer.new()
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	p.stream = ShipSounds.bell(BridgeConfig.bell_kind(), false)
	add_child(p)
	p.play()
	p.finished.connect(p.queue_free)


func _beep() -> void:
	_preview(true)
	get_tree().create_timer(0.6, true, false, true).timeout.connect(func(): _preview(false))


## 鳴らしてみる (乗り物の画面ではシミュレーションが止まっているので、自分の再生機で鳴らす)
func _preview(on: bool) -> void:
	for p in _players:
		p.queue_free()
	_players.clear()
	if not on or ShipSounds.muted:
		return
	var type := BridgeConfig.horn_type
	var strike: bool = ShipSounds.HORN_TYPES[type].has("period")
	var notes := BridgeConfig.horn_midi(_length())
	for m in notes:
		var p := AudioStreamPlayer.new()
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		if strike:
			p.stream = ShipSounds.strike(type, m)
		else:
			p.stream = ShipSounds.horn_loop(type)
			p.pitch_scale = ShipSounds.midi_hz(m) / ShipSounds.HORN_BASE
		p.volume_db = -6.0 - 3.0 * (notes.size() - 1)
		add_child(p)
		p.play()
		_players.append(p)


static func _arrow(d: int) -> String:
	return {-12: "▼▼", -1: "▼", 1: "▲", 12: "▲▲"}[d]


func _option(g: GridContainer, label: String, items: Dictionary, set_value: Callable) -> OptionButton:
	var l := Label.new()
	l.text = label
	g.add_child(l)
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.fit_to_longest_item = false
	o.custom_minimum_size = Vector2(240, 40)
	o.clip_text = true
	for k in items:
		o.add_item(String(items[k]))
		o.set_item_metadata(o.item_count - 1, k)
	o.item_selected.connect(func(i: int):
		set_value.call(String(o.get_item_metadata(i)))
		BridgeConfig.changed()
		if o == _bell or o == _tg:
			_ring())
	g.add_child(o)
	return o


func _select(o: OptionButton, items: Dictionary, key: String) -> void:
	o.select(maxi(items.keys().find(key), 0))


func _small(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(44, 38)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b
