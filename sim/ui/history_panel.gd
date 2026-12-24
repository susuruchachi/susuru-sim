class_name HistoryPanel
extends PanelContainer
## 「過去の天気」の画面: 日付と時刻を選んで、今いる所の天気を再現する。

const EXAMPLES := [
	["日付の例…", 0, 0, 0, 0],
	["1912/4/14 タイタニック号の夜", 1912, 4, 14, 22],
	["1934/9/21 室戸台風", 1934, 9, 21, 8],
	["1954/9/26 洞爺丸台風", 1954, 9, 26, 22],
	["1959/9/26 伊勢湾台風", 1959, 9, 26, 21],
	["2019/10/12 台風 19 号", 2019, 10, 12, 19],
]

var history: HistoryWeather
var _spins: Array[SpinBox] = []
var _status: Label
var _go: Button
var _stop: Button
var _rate: Button
var _t := 0.0


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.9)
	sb.border_color = Color(0.7, 0.8, 1.0)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	add_child(vb)
	var row := HBoxContainer.new()
	vb.add_child(row)
	var now := Time.get_datetime_dict_from_system()
	for d in [["年", 1700, now.year, 1959], ["月", 1, 12, 9], ["日", 1, 31, 26], ["時", 0, 23, 12]]:
		var s := SpinBox.new()
		s.min_value = d[1]
		s.max_value = d[2]
		s.value = d[3]
		s.suffix = d[0]
		s.custom_minimum_size = Vector2(118, 44)
		row.add_child(s)
		_spins.append(s)
	var ex := OptionButton.new()
	ex.focus_mode = Control.FOCUS_NONE
	ex.custom_minimum_size = Vector2(0, 44)
	for e in EXAMPLES:
		ex.add_item(e[0])
	ex.item_selected.connect(func(i: int):
		if i > 0:
			for k in 4:
				_spins[k].value = EXAMPLES[i][k + 1])
	vb.add_child(ex)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	vb.add_child(bar)
	_go = _button(bar, "この日の天気にする", _start)
	_rate = _button(bar, "", func():
		history.rate_i = (history.rate_i + 1) % HistoryWeather.RATES.size()
		_refresh())
	_stop = _button(bar, "やめる", func(): history.stop())
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(480, 0)
	_status.add_theme_font_size_override("font_size", 14)
	vb.add_child(_status)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(480, 0)
	note.add_theme_font_size_override("font_size", 12)
	note.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9))
	note.text = "今いる場所の、その日の雨・雲・風・海況を再現します (時刻は現地)。雨雲の細かい形と霧は記録に無いので、形は作って補い、霧は出しません。1806 年より前や記録が取れないときは、同じ月日の別の年で補います (「推定」と出ます)。\n出典: ERA5 (Copernicus Climate Change Service, ARCO-ERA5)、NOAA-CIRES-DOE 20th Century Reanalysis v3 (NSF NCAR GDEX d131003, CC BY 4.0)。どちらも加工して使用"
	vb.add_child(note)
	history.changed.connect(_refresh)
	_refresh()


func _button(parent: Control, t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 44)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _start() -> void:
	for s in _spins:
		s.apply()
	var y := int(_spins[0].value)
	var m := int(_spins[1].value)
	# その月に無い日 (2/30 など) は月末に
	var last: int = [31, 29 if (y % 4 == 0 and y % 100 != 0) or y % 400 == 0 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
	_spins[2].value = mini(int(_spins[2].value), last)
	history.start(y, m, int(_spins[2].value), _spins[3].value)


func _process(delta: float) -> void:
	_t -= delta
	if visible and _t <= 0.0:
		_t = 1.0
		_refresh()


func _refresh() -> void:
	_rate.text = "時の進み: %d 倍" % int(HistoryWeather.RATES[history.rate_i])
	_go.disabled = history.loading
	_stop.disabled = not history.active and not history.loading
	if history.loading:
		_status.text = "記録を読み込んでいます…"
	elif history.active:
		var d := history.local_now()
		_status.text = "再現中: %d年%d月%d日 %02d:%02d (現地)\n%s\n風 %.0f m/s、雲 %d%%、雨 %.1f mm/h" % [d.year, d.month, d.day, d.hour, d.minute,
			history.archive.label(), history.ocean.wind_override, roundi(history.weather.past[0] * 100.0), history.weather.rate]
	elif OS.has_feature("web"):
		_status.text = "ブラウザ版では記録のサーバーに接続できないため、使えません。アプリ版 (Windows・Android・iPad) で使えます。"
		_go.disabled = true
	else:
		_status.text = "日付を選んでください。"
