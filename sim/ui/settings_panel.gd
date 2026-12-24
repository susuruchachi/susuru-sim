class_name SettingsPanel
extends PanelContainer
## 設定の画面 (「メニュー」の「設定」で開く)。変えるとすぐ後ろの景色に効くので、見比べながら選べる。
## 選べる値を横に並べ、選んでいるものを明るくする。

signal graphics_changed
signal settings_changed

const W := 625.0
const ON := Color(0.0, 1.0, 0.8)
const DIM := Color(0.72, 0.8, 0.86)

## 保存データの量を出し、地図を消す
var storage: StorageCare
var _box: VBoxContainer
var _store_label: Label
var _store_btn: Button
var _status: Label
var _scroll: ScrollContainer
## 表示を直す関数の一覧 (行ごと)
var _refreshers: Array[Callable] = []
var _t := 0.0


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.94)
	sb.border_color = Color(0.8, 0.88, 0.95)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 6)
	add_child(outer)
	_status = _label("", 14, ON)
	outer.add_child(_status)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.scroll_deadzone = 8
	_scroll.get_v_scroll_bar().custom_minimum_size.x = 22  # 指でつかめる太さ
	outer.add_child(_scroll)
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_theme_constant_override("separation", 8)
	# つまみの分を右に空ける
	var mc := MarginContainer.new()
	mc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mc.add_theme_constant_override("margin_right", 28)
	_scroll.add_child(mc)
	mc.add_child(_box)

	var gq := GraphicsQuality
	_head("画質")
	_row("まとめて選ぶ", "下の項目を全部その段階にそろえる", gq.NAMES,
		func(): return gq.preset if gq.detail.is_empty() else -1,
		func(i):
			gq.set_preset(i)
			graphics_changed.emit())
	if gq.is_mobile():
		_row("電池", "長持ち = 30 コマ/秒で解像度も低め", ["標準", "長持ち", "画質優先"],
			func(): return gq.power,
			func(i): gq.set_power(i, get_viewport()))
	for it in gq.ITEMS:
		var key: String = it[0]
		if gq.has_item(key):
			_row(it[1], it[2], it[3], func(): return gq.value(key),
				func(i):
					gq.set_item(key, i)
					graphics_changed.emit())
	_head("画面・音・操作")
	for it in GameSettings.ITEMS:
		var key: String = it[0]
		if GameSettings.has_item(key):
			_row(it[1], it[2], it[4], func(): return GameSettings.index(key),
				func(i):
					GameSettings.set_index(key, i)
					settings_changed.emit())
	if storage:
		_storage_row()
	visibility_changed.connect(_fit)
	get_viewport().size_changed.connect(_fit)
	add_to_group(UiScale.TOP_GROUP)
	refresh()


func _label(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l


func _head(text: String) -> void:
	_box.add_child(_label(text, 17, Color(1.0, 0.92, 0.6)))


func _row(title: String, hint: String, names: Array, get_i: Callable, set_i: Callable) -> void:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 6)
	_box.add_child(hb)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 250
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 0)
	hb.add_child(left)
	left.add_child(_label(title, 16, Color.WHITE))
	var h := _label(hint, 12, DIM)
	h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(h)
	var bs: Array[Button] = []
	for i in names.size():
		var b := Button.new()
		b.text = names[i]
		b.focus_mode = Control.FOCUS_NONE
		# 押したまま上下に動かすと一覧が動く
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		b.custom_minimum_size = Vector2(300.0 / names.size() - 6.0, 42)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.add_theme_font_size_override("font_size", 15)
		b.pressed.connect(func():
			set_i.call(i)
			refresh())
		hb.add_child(b)
		bs.append(b)
	_refreshers.append(func():
		var cur: int = get_i.call()
		for i in bs.size():
			_paint(bs[i], i == cur))


## 今の保存データの量と「地図を消す」
func _storage_row() -> void:
	var hb := HBoxContainer.new()
	_box.add_child(hb)
	_store_label = _label("", 14, DIM)
	_store_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_store_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hb.add_child(_store_label)
	_store_btn = Button.new()
	_store_btn.text = "地図を消す"
	_store_btn.focus_mode = Control.FOCUS_NONE
	_store_btn.mouse_filter = Control.MOUSE_FILTER_PASS
	_store_btn.custom_minimum_size = Vector2(140, 42)
	_store_btn.add_theme_font_size_override("font_size", 15)
	_paint(_store_btn, false)
	_store_btn.pressed.connect(func():
		storage.clear_maps()
		_show_status())
	hb.add_child(_store_btn)


func _paint(b: Button, on: bool) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.0, 0.42, 0.38, 0.95) if on else Color(0.12, 0.19, 0.26, 0.9)
	sb.border_color = ON if on else Color(0.3, 0.4, 0.48)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(5)
	for s in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(s, sb)
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, Color.WHITE if on else DIM)


func refresh() -> void:
	for r in _refreshers:
		r.call()
	_show_status()


func fit_top() -> void:
	_fit.call_deferred()  # hud が位置を決めたあとで


## 画面の高さに合わせる (下まで使い、入らない分は動かして見る)
func _fit() -> void:
	if not visible:
		return
	var h := get_viewport().get_visible_rect().size.y
	_scroll.custom_minimum_size = Vector2(W, maxf(h - position.y - 60.0, 120.0))
	reset_size()
	refresh()


func _show_status() -> void:
	var r := GraphicsQuality.render_size(get_viewport())
	_status.text = "今: %d コマ/秒   3D %d×%d   画質 %s" % [Engine.get_frames_per_second(), r.x, r.y, GraphicsQuality.preset_name()]
	if _store_label:
		_store_btn.disabled = storage.busy()
		if storage.busy() or storage.map_bytes < 0:
			_store_label.text = "保存データ: 数えています…"
		else:
			_store_label.text = "保存データ: 地図 %s  乗り物 %s\n「地図を消す」で乗り物と設定は消えません" % [
				_size_text(storage.total()), _size_text(storage.vehicle_bytes)]


static func _size_text(b: int) -> String:
	return "%.1f GB" % (b / 1e9) if b >= 1e9 else "%.0f MB" % (b / 1e6)


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_t += delta
	if _t > 0.5:
		_t = 0.0
		_show_status()
