class_name FlagPanel
extends PanelContainer
## 旗の画面 (メニューの「旗…」): 意味を選んで信号旗を揚げる、文字を並べて揚げる、画像の旗を揚げる・降ろす。

const COL := Color(1.0, 0.9, 0.45)
const W := 640.0

var signals: FlagSignals
## 船の「配置」の欄 (画像の旗のワイヤーを変える)。モデルの船でなければ null
var get_tab := func(): return null

var _now: Control
var _auto: Button
var _tabs: Array[Button] = []
var _scroll: ScrollContainer
var _body: VBoxContainer
var _page := 0
var _typed := ""
var _note := ""


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.9)
	sb.border_color = COL
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	add_child(vb)
	_now = Control.new()
	_now.custom_minimum_size = Vector2(W, 58)
	_now.draw.connect(_draw_now)
	vb.add_child(_now)
	var row := HBoxContainer.new()
	vb.add_child(row)
	_auto = _button(row, "", func(): signals.set_auto(not signals.auto))
	_auto.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(row, "信号旗を降ろす", func(): signals.hoist("")).custom_minimum_size.x = 170
	var flow := HFlowContainer.new()
	flow.custom_minimum_size.x = W
	vb.add_child(flow)
	var names := FlagCode.MEANINGS.map(func(g): return g[0]) + ["文字を並べる", "画像の旗"]
	for i in names.size():
		var b := _button(flow, names[i], func():
			_page = i
			_note = ""
			_fill())
		b.toggle_mode = true
		b.custom_minimum_size = Vector2(0, 38)
		_tabs.append(b)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 4)
	_scroll.add_child(_body)
	signals.changed.connect(_refresh)
	visibility_changed.connect(func():
		if visible:
			_fit()
			_fill())
	get_viewport().size_changed.connect(_fit)
	_fit()
	_fill()


## 画面の高さに収まるように、一覧の高さを決める
func _fit() -> void:
	_scroll.custom_minimum_size = Vector2(W, clampf(get_viewport_rect().size.y - UiScale.top - 290.0, 120.0, 420.0))
	size = Vector2.ZERO


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 42)
	b.add_theme_font_size_override("font_size", 14)
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _label(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9))
	_body.add_child(l)


func _refresh() -> void:
	_auto.text = "状況に合わせて自動で揚げる: " + ("入" if signals.auto else "切")
	for i in _tabs.size():
		_tabs[i].set_pressed_no_signal(i == _page)
	_now.queue_redraw()


func _draw_now() -> void:
	var c := signals.now_code()
	var font := get_theme_font("font")
	if c == "":
		_now.draw_string(font, Vector2(4, 24), "信号旗は揚げていません", HORIZONTAL_ALIGNMENT_LEFT, W, 16, Color(0.95, 0.97, 1.0))
		_now.draw_string(font, Vector2(4, 46), "下から意味を選ぶと揚がります", HORIZONTAL_ALIGNMENT_LEFT, W, 13, Color(0.75, 0.85, 0.9))
		return
	var x := FlagCode.draw(_now, c, Vector2(4, 10), 38.0, W * 0.5) + 14.0
	var m := " / ".join(Array(c.split(" ")).map(func(g): return FlagCode.meaning(g)).filter(func(t): return t != ""))
	_now.draw_string(font, Vector2(x, 26), "%s  %s" % [c, m if m != "" else "(文字)"], HORIZONTAL_ALIGNMENT_LEFT, W - x, 15, Color(0.95, 0.97, 1.0))
	var by := "自分で選んだ旗" if signals.manual != "" else "自動: " + signals.auto_why
	_now.draw_string(font, Vector2(x, 47), by, HORIZONTAL_ALIGNMENT_LEFT, W - x, 13, COL)


func _fill() -> void:
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	_scroll.scroll_vertical = 0
	if _page < FlagCode.MEANINGS.size():
		for m in FlagCode.MEANINGS[_page][1]:
			_meaning(m[0], m[1])
	elif _page == FlagCode.MEANINGS.size():
		_letters()
	else:
		_images()
	_refresh()


func _meaning(code: String, text: String) -> void:
	var b := _button(_body, "", func(): signals.hoist(code))
	b.draw.connect(func():
		FlagCode.draw(b, code, Vector2(8, 8), 26.0, 118.0)
		var f := b.get_theme_font("font")
		b.draw_string(f, Vector2(132, 27), code if code != "=" else "", HORIZONTAL_ALIGNMENT_LEFT, 50, 15, COL)
		b.draw_string(f, Vector2(182, 27), text, HORIZONTAL_ALIGNMENT_LEFT, b.size.x - 188, 15, Color(0.95, 0.97, 1.0)))


## 船名符字など、好きな文字の旗を並べる
func _letters() -> void:
	_label("旗を順に押して並べます (船名符字など)。同じ文字の 2 枚目は、決まりどおり代表旗に変わります。")
	var show := Control.new()
	show.custom_minimum_size = Vector2(W, 44)
	show.draw.connect(func():
		if _typed.strip_edges() == "":
			show.draw_string(get_theme_font("font"), Vector2(6, 28), "(まだありません)", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.6, 0.7, 0.75))
		else:
			FlagCode.draw(show, _typed, Vector2(6, 4), 34.0, W - 20.0))
	_body.add_child(show)
	var row := HBoxContainer.new()
	_body.add_child(row)
	for d in [["揚げる", func(): signals.hoist(_typed)], ["1 つ消す", func(): _typed = _typed.left(-1)], ["全部消す", func(): _typed = ""],
			["組を分ける", func(): _typed += " " if _typed != "" and not _typed.ends_with(" ") else ""]]:
		var b := _button(row, d[0], d[1])
		b.pressed.connect(show.queue_redraw)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var g := GridContainer.new()
	g.columns = 9
	_body.add_child(g)
	for i in 36:
		var ch := FlagCode.ORDER[i]
		var b := _button(g, "", func():
			var t := FlagCode.clean(_typed + ch)
			_typed = t if not (_typed.ends_with(" ") and t == _typed.strip_edges()) else _typed
			show.queue_redraw())
		b.custom_minimum_size = Vector2(66, 56)
		b.draw.connect(func():
			FlagCode.draw(b, ch, Vector2(8, 6), 26.0, 56.0)
			b.draw_string(b.get_theme_font("font"), Vector2(0, 50), ch, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, 13, Color(0.9, 0.95, 1.0)))


## 画像の旗: ワイヤーごとに揚げる・降ろす・画像を選ぶ
func _images() -> void:
	var tab: PlaceTab = get_tab.call()
	if tab == null:
		_label("画像の旗は、3D モデルの船で使えます。メニューの「乗り物」で船を選んでください。")
		return
	var n := 0
	for i in tab.items.size():
		var it: Dictionary = tab.items[i]
		if it.get("kind") != "halyard":
			continue
		n += 1
		var row := HBoxContainer.new()
		_body.add_child(row)
		var pic := Control.new()
		pic.custom_minimum_size = Vector2(76, 42)
		row.add_child(pic)
		var l := Label.new()
		l.text = "ワイヤー %d: %s" % [n, it.get("name", "画像") if it.has("img") else "信号旗用"]
		l.clip_text = true
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", 14)
		row.add_child(l)
		if it.has("img"):
			var im := FlagImage.load_tex(it.img)
			pic.draw.connect(func():
				if not im.is_empty():
					var s := Vector2(im.aspect, 1.0) * minf(38.0, 72.0 / im.aspect)
					pic.draw_texture_rect(im.tex, Rect2((Vector2(76, 42) - s) * 0.5, s), false))
			_button(row, "降ろす" if it.get("up", true) else "揚げる", func():
				it["up"] = not it.get("up", true)
				tab.changed.emit(true)
				_fill())
		_picker(row, tab, "画像を選び直す" if it.has("img") else "画像の旗にする", i)
	_picker(_body, tab, "＋ 画像を選んで、新しいワイヤーに揚げる", -1)
	_label(_note if _note != "" else "透明な所は旗の形として抜けます (燕尾旗など)。画像の左端がワイヤーに付きます。"
		+ "ワイヤーの場所・旗の大きさは「乗り物」→「配置」で動かせます。")


func _picker(parent: Control, tab: PlaceTab, text: String, i: int) -> void:
	var b := _button(parent, text, func():
		tab.pick_flag_image(i, func(t: String):
			_note = t
			_fill()))
	if OS.has_feature("web"):
		b.button_down.connect(tab.panel._open_file_web_armed)
