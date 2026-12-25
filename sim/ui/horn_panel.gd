class_name HornPanel
extends PanelContainer
## 汽笛信号の画面 (舵輪の左の「信号」ボタンで開く): 信号の並びのボタンと、自動で鳴らす信号の入・切。

## 並び, 名前, 意味
const SIGNALS := [
	["L", "長音1回", "出港・注意"],
	["S", "短音1回", "右へ転じる"],
	["SS", "短音2回", "左へ転じる"],
	["SSS", "短音3回", "後進中"],
	["SSSSS", "短音5回", "警告・疑問"],
	["LLL", "長音3回", "挨拶"],
	["LL", "長音2回", "霧中・停止中"],
	["LLS", "長長短", "右舷側を追い越す"],
	["LLSS", "長長短短", "左舷側を追い越す"],
	["LSLS", "長短長短", "追越しに同意"],
]
const AUTO := {"turn": "変針 (他船の近く)", "astern": "後進 (他船の近く)", "warn": "警告 (よけない相手)", "fog": "霧中信号 (2分ごと)",
	"traffic": "他船の汽笛・返事", "echo": "汽笛のこだま"}
const COL := Color(1.0, 0.75, 0.6)

var signals: HornSignals
var _auto := {}
var _depart: Button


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
	var g := _grid(vb)
	for x in SIGNALS:
		var pattern: String = x[0]
		var b := _button(g, func(): signals.play(pattern, true))
		b.custom_minimum_size.y = 52
		b.tooltip_text = "%s: %s" % [x[1], x[2]]
		b.draw.connect(_draw_signal.bind(b, pattern, x[1], x[2]))
	var stop := _button(g, func(): signals.stop())
	stop.text = "止める"
	stop.alignment = HORIZONTAL_ALIGNMENT_CENTER
	var head := Label.new()
	head.text = "自動で鳴らす信号"
	head.add_theme_font_size_override("font_size", 14)
	head.add_theme_color_override("font_color", COL)
	vb.add_child(head)
	g = _grid(vb)
	_depart = _button(g, func():
		var ks := HornSignals.DEPART.keys()
		signals.depart = ks[(ks.find(signals.depart) + 1) % ks.size()]
		signals.save()
		_refresh())
	for k in AUTO:
		_auto[k] = _button(g, func():
			signals.auto[k] = not signals.auto[k]
			signals.save()
			_refresh())
	_refresh()


func _grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 3
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	parent.add_child(g)
	return g


func _button(parent: Control, cb: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(216, 40)
	b.add_theme_font_size_override("font_size", 14)
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


## 左に長音 = 長い棒・短音 = 点、右に名前と意味
func _draw_signal(b: Button, pattern: String, title: String, meaning: String) -> void:
	var x := 10.0
	var y := b.size.y * 0.5
	for ch in pattern:
		var w := 20.0 if ch == "L" else 6.0
		b.draw_rect(Rect2(x, y - 3.0, w, 6.0), COL)
		x += w + 5.0
	var font := b.get_theme_font("font")
	b.draw_string(font, Vector2(88, y - 4.0), title, HORIZONTAL_ALIGNMENT_LEFT, b.size.x - 92, 15, Color(0.95, 0.97, 1.0))
	b.draw_string(font, Vector2(88, y + 15.0), meaning, HORIZONTAL_ALIGNMENT_LEFT, b.size.x - 92, 13, Color(0.75, 0.85, 0.9))


func _refresh() -> void:
	_depart.text = "出港: " + HornSignals.DEPART[signals.depart]
	for k in _auto:
		_auto[k].text = "%s: %s" % [AUTO[k], "入" if signals.auto[k] else "切"]
