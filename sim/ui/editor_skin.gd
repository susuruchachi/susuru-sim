class_name EditorSkin
extends RefCounted
## 「乗り物」の設定画面の見た目 (濃紺のガラスに水色の光)。theme() を画面の根に付けると、中の部品すべてに効く。
## アイコンは SVG を文字で持ち、画面の倍率に合わせてくっきり描かれる (DPITexture)。

const ACCENT := Color(0.36, 0.84, 1.0)
const TEXT := Color(0.88, 0.94, 0.98)
const SUB := Color(0.6, 0.71, 0.79)
const LINE := Color(0.36, 0.7, 0.9, 0.22)
const GLASS := Color(0.035, 0.065, 0.1, 0.96)
const CARD := Color(0.3, 0.6, 0.85, 0.07)
const FIELD := Color(0.01, 0.025, 0.045, 0.85)

## 24×24 の線画
const ICONS := {
	"model": "<path d='M12 3l8 4.5v9L12 21l-8-4.5v-9z M4 7.5l8 4.5 8-4.5 M12 12v9'/>",
	"size": "<path d='M3 16L16 3l5 5L8 21z M7 12l2.5 2.5 M10 9l2.5 2.5 M13 6l2.5 2.5'/>",
	"prop": "<circle cx='12' cy='12' r='2'/><path d='M12 10c-4-2-3-7.5 0-7.5s4 5.5 0 7.5z M13.73 13c3.73-2.46 8 1.12 6.5 3.75s-6.76.7-6.5-3.75z M10.27 13c.26 4.46-5 6.35-6.5 3.75s2.77-6.21 6.5-3.75z'/>",
	"sub": "<path d='M7 11h11a4 4 0 0 1 0 8H7a4 4 0 0 1 0-8z M10 11V7h5v4 M12 7V3.5h3.5'/><circle cx='8' cy='15' r='.6'/><circle cx='12' cy='15' r='.6'/>",
	"rooms": "<path d='M2.5 6h19l-3 12H5.5z M9 6v12 M15 6v12'/>",
	"light": "<path d='M9.5 18h5 M10.5 21h3 M9 15v-1.2C7.2 12.700 6 11 6 9a6 6 0 0 1 12 0c0 2-1.200 3.700-3 4.800V15z'/>",
	"funnel": "<path d='M7 21L8.500 10h6L17 21z M8 14h7.500 M12 7c-.5-2.500 3.500-1.500 3-4 M16.500 7.500c0-2 2.500-1.200 2.500-3'/>",
	"gun": "<path d='M4 19h13 M5.500 19v-3a4 4 0 0 1 4-4H14v7 M14 14.500L21.500 8 M13 12l6.500-6'/>",
	"place": "<path d='M12 3v18 M3 12h18 M12 3l-2.500 2.500 M12 3l2.500 2.500 M21 12l-2.500-2.500 M21 12l-2.500 2.500 M12 21l-2.500-2.500 M12 21l2.500-2.500 M3 12l2.500-2.500 M3 12l2.500 2.500'/>",
	"horn": "<path d='M4 9v6h4l6 5V4L8 9z M17 9a4 4 0 0 1 0 6 M19.500 6.500a8 8 0 0 1 0 11'/>",
	"view": "<path d='M2 12s3.800-6.500 10-6.500S22 12 22 12s-3.800 6.500-10 6.500S2 12 2 12z'/><circle cx='12' cy='12' r='3'/>",
	"sister": "<path d='M3 6h15l-2 4.500H5z M7 6V3h5v3 M6 15.500h15l-2 4.500H8z M10 15.500v-3h5v3'/>",
	"carry": "<path d='M3.500 5h7v14h-7z M14 12h7 M17.500 8.500L21 12l-3.500 3.500 M10.500 12H14'/>",
	"save": "<path d='M4 3.500h12.500l3.500 3.500v13.500H4z M8 3.500v5h7v-5 M7.500 20.500v-7h9v7'/>",
	"plane": "<path d='M12 2.500c1 0 1.500 1.500 1.500 3V9l8 5v2l-8-2.500V18l2.500 2v1.500L12 20.500l-4 1V20l2.500-2v-4.500L2.500 16v-2l8-5V5.500c0-1.500.5-3 1.500-3z'/>",
	"wing": "<path d='M2 15.500L19 8c2-.8 3 .5 2 2l-4 5.500z M8 13l2 2.500 M13 10.800l2.500 4.700'/>",
	"gear": "<circle cx='12' cy='12' r='3.200'/><path d='M12 2.500v4 M12 17.500v4 M2.500 12h4 M17.500 12h4 M5.300 5.300l2.800 2.800 M15.900 15.900l2.800 2.800 M18.700 5.300l-2.800 2.800 M8.100 15.900l-2.800 2.800'/>",
	"silo": "<path d='M4 11h16v9H4z M12 11v9 M4 11l3-7h4l-1 7 M20 11l-3-7h-4l1 7'/>",
	"nozzle": "<path d='M9 3.500h6v4.500l3 5H6l3-5z M8 15.500c0 2.500 1.500 3 4 5.500 2.500-2.500 4-3 4-5.500'/>",
	"field": "<path d='M3 9c3-2 6 2 9 0s6 2 9 0 M3 15c3-2 6 2 9 0s6 2 9 0'/><circle cx='12' cy='12' r='9.500'/>",
	"orbit": "<circle cx='12' cy='12' r='4'/><path d='M4.300 16.500c-2-1.500-2.200-3.300-.5-5 1.800-1.800 5-3.300 8.700-4 4-.8 7.500-.5 8.500 1 1.200 1.800-1.200 4.500-5 6.500'/><circle cx='15.500' cy='15.500' r='1.200'/>",
	"back": "<path d='M14.500 5l-7 7 7 7'/>",
	"undo": "<path d='M8.500 5L4 9.500 8.500 14 M4 9.500h10a5 5 0 0 1 0 10H9'/>",
	"redo": "<path d='M15.500 5L20 9.500 15.500 14 M20 9.500H10a5 5 0 0 0 0 10h5'/>",
}

static var _theme: Theme
static var _icons := {}


static func icon(name: String) -> Texture2D:
	if not _icons.has(name):
		_icons[name] = _svg("<g fill='none' stroke='#fff' stroke-width='1.6' stroke-linecap='round' stroke-linejoin='round'>%s</g>"
			% ICONS.get(name, ICONS["model"]), 24, 24, 0.84)
	return _icons[name]


static func _svg(body: String, w: int, h: int, scale := 1.0) -> Texture2D:
	return DPITexture.create_from_string("<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d' viewBox='0 0 %d %d'>%s</svg>" % [w, h, w, h, body], scale)


static func box(bg: Color, border := Color.TRANSPARENT, radius := 7, mx := 10.0, my := 5.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	if border.a > 0.0:
		s.border_color = border
		s.set_border_width_all(1)
	s.content_margin_left = mx
	s.content_margin_right = mx
	s.content_margin_top = my
	s.content_margin_bottom = my
	return s


static func theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	_theme = t
	t.default_font_size = 15
	t.set_color("font_color", "Label", TEXT)
	t.set_constant("line_spacing", "Label", 3)
	for c in ["Button", "OptionButton"]:
		t.set_stylebox("normal", c, box(Color(0.3, 0.62, 0.88, 0.14), Color(0.4, 0.75, 0.95, 0.28)))
		t.set_stylebox("hover", c, box(Color(0.3, 0.68, 0.95, 0.26), Color(0.45, 0.82, 1.0, 0.6)))
		for st in ["pressed", "hover_pressed"]:
			t.set_stylebox(st, c, box(Color(0.2, 0.66, 0.92, 0.42), ACCENT))
		t.set_stylebox("disabled", c, box(Color(0.3, 0.5, 0.7, 0.05), Color(0.4, 0.6, 0.8, 0.1)))
		t.set_stylebox("focus", c, StyleBoxEmpty.new())
		t.set_color("font_color", c, TEXT)
		t.set_color("font_hover_color", c, Color.WHITE)
		t.set_color("font_pressed_color", c, Color.WHITE)
		t.set_color("font_hover_pressed_color", c, Color.WHITE)
		t.set_color("font_disabled_color", c, Color(SUB, 0.4))
		t.set_color("icon_disabled_color", c, Color(1, 1, 1, 0.25))
	t.set_icon("arrow", "OptionButton", _svg("<path d='M2 4l5 5 5-5' fill='none' stroke='#8fdcff' stroke-width='2' stroke-linecap='round'/>", 14, 14))
	t.set_constant("arrow_margin", "OptionButton", 10)
	# いちばん大事なボタン・帯の中のボタン・左の見出し
	_variant(t, "PrimaryButton", box(Color(0.08, 0.5, 0.75, 0.95), Color(0.45, 0.88, 1.0, 0.9)),
		box(Color(0.12, 0.6, 0.86), Color(0.7, 0.95, 1.0)), box(Color(0.05, 0.4, 0.62), ACCENT))
	_variant(t, "FlatButton", box(Color.TRANSPARENT), box(Color(0.4, 0.75, 1.0, 0.14)), box(Color(0.2, 0.66, 0.92, 0.38), Color(ACCENT, 0.7)))
	var on := box(Color(0.2, 0.66, 0.92, 0.24), Color.TRANSPARENT, 5, 9.0, 0.0)
	on.border_width_left = 3
	on.border_color = ACCENT
	_variant(t, "NavButton", box(Color.TRANSPARENT, Color.TRANSPARENT, 5, 9.0, 0.0), box(Color(0.4, 0.75, 1.0, 0.1), Color.TRANSPARENT, 5, 9.0, 0.0), on)
	t.set_color("font_color", "NavButton", SUB)
	t.set_color("icon_normal_color", "NavButton", SUB)
	for k in ["icon_pressed_color", "icon_hover_pressed_color"]:
		t.set_color(k, "NavButton", ACCENT)
	t.set_constant("h_separation", "NavButton", 7)
	t.set_font_size("font_size", "NavButton", 13)
	# 入力欄
	t.set_stylebox("normal", "LineEdit", box(FIELD, Color(0.4, 0.7, 0.9, 0.3), 6, 9.0, 4.0))
	t.set_stylebox("read_only", "LineEdit", box(Color(FIELD, 0.5), Color(0.4, 0.7, 0.9, 0.14), 6, 9.0, 4.0))
	var fo := box(Color.TRANSPARENT, ACCENT, 6, 9.0, 4.0)
	fo.draw_center = false
	t.set_stylebox("focus", "LineEdit", fo)
	t.set_color("font_color", "LineEdit", Color.WHITE)
	t.set_color("font_uneditable_color", "LineEdit", Color(TEXT, 0.55))
	t.set_color("font_placeholder_color", "LineEdit", Color(SUB, 0.6))
	t.set_color("caret_color", "LineEdit", ACCENT)
	t.set_color("selection_color", "LineEdit", Color(ACCENT, 0.35))
	# 数字の欄の上下ボタンは指で押せる幅に
	t.set_constant("buttons_width", "SpinBox", 30)
	t.set_constant("field_and_buttons_separation", "SpinBox", 3)
	t.set_constant("set_min_buttons_width_from_icons", "SpinBox", 0)
	for d in [["up", "M2 8l4-4 4 4"], ["down", "M2 4l4 4 4-4"]]:
		var tex := _svg("<path d='%s' fill='none' stroke='#fff' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'/>" % d[1], 12, 12)
		for st in ["", "_hover", "_pressed", "_disabled"]:
			t.set_icon(d[0] + st, "SpinBox", tex)
		t.set_stylebox(d[0] + "_background", "SpinBox", box(Color(0.3, 0.62, 0.88, 0.16), Color.TRANSPARENT, 4))
		t.set_stylebox(d[0] + "_background_hovered", "SpinBox", box(Color(0.3, 0.7, 0.95, 0.4), Color.TRANSPARENT, 4))
		t.set_stylebox(d[0] + "_background_pressed", "SpinBox", box(Color(0.2, 0.7, 1.0, 0.7), Color.TRANSPARENT, 4))
		# 値を set_value_no_signal で入れると、押せるのに「押せない」見た目のまま残るので、どちらも同じにする
		t.set_stylebox(d[0] + "_background_disabled", "SpinBox", box(Color(0.3, 0.62, 0.88, 0.16), Color.TRANSPARENT, 4))
		t.set_color(d[0] + "_icon_modulate", "SpinBox", ACCENT)
		t.set_color(d[0] + "_disabled_icon_modulate", "SpinBox", ACCENT)
	# チェックは横に滑るスイッチの形
	for s in [["checked", "#1c9fd0", "#5cd6ff", 24, "#ffffff"], ["unchecked", "#122536", "#4a6a80", 10, "#8fa9ba"]]:
		var sw := "<rect x='1' y='1' width='32' height='18' rx='9' fill='%s' stroke='%s' stroke-width='1.300'/><circle cx='%d' cy='10' r='6' fill='%s'/>" % [s[1], s[2], s[3], s[4]]
		t.set_icon(s[0], "CheckBox", _svg(sw, 34, 20))
		t.set_icon(s[0] + "_disabled", "CheckBox", _svg("<g opacity='.35'>%s</g>" % sw, 34, 20))
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		t.set_stylebox(st, "CheckBox", box(Color.TRANSPARENT, Color.TRANSPARENT, 5, 4.0, 7.0))
	t.set_constant("h_separation", "CheckBox", 9)
	for k in ["font_color", "font_pressed_color", "font_hover_color", "font_hover_pressed_color"]:
		t.set_color(k, "CheckBox", TEXT)
	# スクロール・つまみ
	t.set_stylebox("scroll", "VScrollBar", box(Color(0.3, 0.6, 0.85, 0.06), Color.TRANSPARENT, 5, 7.0, 0.0))
	t.set_stylebox("grabber", "VScrollBar", box(Color(0.4, 0.75, 0.95, 0.35), Color.TRANSPARENT, 5))
	t.set_stylebox("grabber_highlight", "VScrollBar", box(Color(0.4, 0.8, 1.0, 0.6), Color.TRANSPARENT, 5))
	t.set_stylebox("grabber_pressed", "VScrollBar", box(ACCENT, Color.TRANSPARENT, 5))
	t.set_stylebox("slider", "HSlider", box(Color(0.3, 0.6, 0.85, 0.25), Color.TRANSPARENT, 3, 0.0, 3.0))
	t.set_stylebox("grabber_area", "HSlider", box(Color(ACCENT, 0.75), Color.TRANSPARENT, 3, 0.0, 3.0))
	t.set_stylebox("grabber_area_highlight", "HSlider", box(ACCENT, Color.TRANSPARENT, 3, 0.0, 3.0))
	var knob := _svg("<circle cx='11' cy='11' r='9' fill='#0d3850' stroke='#5cd6ff' stroke-width='2.500'/>", 22, 22)
	for k in ["grabber", "grabber_highlight", "grabber_disabled"]:
		t.set_icon(k, "HSlider", knob)
	var sep := StyleBoxLine.new()
	sep.color = LINE
	sep.vertical = true
	t.set_stylebox("separator", "VSeparator", sep)
	var hsep := StyleBoxLine.new()
	hsep.color = LINE
	t.set_stylebox("separator", "HSeparator", hsep)
	# 選択肢の一覧
	t.set_stylebox("panel", "PopupMenu", box(Color(0.03, 0.07, 0.11, 0.98), Color(ACCENT, 0.5), 7, 8.0, 8.0))
	t.set_stylebox("hover", "PopupMenu", box(Color(0.2, 0.66, 0.92, 0.35), Color.TRANSPARENT, 5))
	t.set_constant("v_separation", "PopupMenu", 12)
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_stylebox("panel", "TabContainer", StyleBoxEmpty.new())
	# 囲み: 大枠・まとまり・3D の上に浮く帯
	var glass := box(GLASS, Color(ACCENT, 0.38), 10, 8.0, 8.0)
	glass.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	glass.shadow_size = 10
	t.set_stylebox("panel", "PanelContainer", glass)
	for v in [["CardPanel", box(CARD, LINE, 8, 10.0, 8.0)], ["BarPanel", box(Color(GLASS, 0.82), Color(ACCENT, 0.25), 9, 4.0, 4.0)]]:
		t.set_type_variation(v[0], "PanelContainer")
		t.set_stylebox("panel", v[0], v[1])
	return t


static func _variant(t: Theme, name: String, normal: StyleBox, hover: StyleBox, pressed: StyleBox) -> void:
	t.set_type_variation(name, "Button")
	t.set_stylebox("normal", name, normal)
	t.set_stylebox("hover", name, hover)
	t.set_stylebox("pressed", name, pressed)
	t.set_stylebox("hover_pressed", name, pressed)
