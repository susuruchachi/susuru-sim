class_name WindowCard
extends VBoxContainer
## 窓の明かりの欄 (船の「明かり」、飛行機・宇宙船の「窓明かり」)。モデルの材質ごとに、夜に光らせるかを決める。
## 決めたことは cfg (記録の "lights" に入れる windows・win_k・win_tint) に入れて、changed を出す。

signal changed

const MODE_NAMES := ["自動で決める", "光らせない", "窓として面ごと光らせる", "画像の暗い所 (描かれた窓) だけ光らせる", "航行灯として光らせる"]
const TINT_NAMES := ["電球の色", "白", "青白い色"]

var picking := false
var cfg := {}

var _model: Node3D
var _plane := false
var _items: Array[Dictionary] = []
var _mat: OptionButton
var _mode: OptionButton
var _tint: OptionButton
var _k: SpinBox
var _tap: Button
var _info: Label
var _flash_gen := 0
var _loading := false


## can_tap: 3D を押して選べる画面か
func _init(p: ModelPanel, can_tap: bool) -> void:
	add_theme_constant_override("separation", 6)
	_info = p._note(self, "")
	if can_tap:
		_tap = p._button("3D の窓を押して選ぶ")
		_tap.toggle_mode = true
		_tap.toggled.connect(func(on): picking = on)
		add_child(_tap)
	_mat = _choice([])
	_mat.clip_text = true
	_mat.item_selected.connect(func(_i):
		_show_mode()
		flash())
	_mode = _choice(MODE_NAMES)
	_mode.item_selected.connect(func(i): _set_mode(WindowGlow.MODES[i]))
	var g := p._grid(self)
	_k = p._spin(g, "窓の明るさ [倍]", 0.05, 20.0, 0.05)
	_k.value = 1.0
	_k.value_changed.connect(func(_v): _edited())
	var l := Label.new()
	l.text = "窓の光の色"
	l.add_theme_font_size_override("font_size", 14)
	g.add_child(l)
	_tint = _choice(TINT_NAMES, g)
	_tint.item_selected.connect(func(_i): _edited())
	p._note(self, "窓の材質を選ぶと、3D でその面が少しのあいだ水色に光ります。名前が「Window」「窓」などの材質と、透けるガラスは自動で光らせます。「Nav_Red」「Nav_Green」「Nav_White」や「舷灯」などの航行灯も自動で点けます。"
		+ "壁の画像に窓が描いてあるときは、その壁を選んで「画像の暗い所だけ」にしてください。光るのは夜 (宇宙ではいつも) です。")


func _choice(names: Array, to: Control = self) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size.y = 40
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for n: String in names:
		o.add_item(n)
	to.add_child(o)
	return o


## 記録の "lights" から
func set_cfg(lights: Dictionary) -> void:
	cfg = from_lights(lights)
	_loading = true
	_k.value = cfg.win_k
	_tint.select(cfg.win_tint)
	_loading = false
	_fill()


## 記録に入れる分だけを取り出す (JSON を通っても同じになるように、数の型をそろえる)
static func from_lights(l: Dictionary) -> Dictionary:
	var w = l.get("windows", {})
	return {"windows": (w as Dictionary).duplicate() if w is Dictionary else {}, "win_k": float(l.get("win_k", 1.0)), "win_tint": clampi(int(l.get("win_tint", 0)), 0, TINT_NAMES.size() - 1)}


func set_model(m: Node3D, plane := false) -> void:
	if m == _model and is_instance_valid(m) and plane == _plane:
		return
	_model = m
	_plane = plane
	_flash_gen += 1
	_fill()


## 材質が増えた (窓を形で見つけて分けた) とき
func refresh() -> void:
	_flash_gen += 1
	_fill()


func _fill() -> void:
	var old := _key()
	_items = WindowGlow.list(_model, _plane) if is_instance_valid(_model) else [] as Array[Dictionary]
	_mat.clear()
	var lit := PackedStringArray()
	var nav := PackedStringArray()
	for i in _items.size():
		var it := _items[i]
		Glyphs.can_show(it.key)
		var img := Image.create_empty(18, 18, false, Image.FORMAT_RGB8)
		img.fill(Color((it.mats[0] as BaseMaterial3D).albedo_color, 1.0))
		_mat.add_icon_item(ImageTexture.create_from_image(img), it.key + _mark(it))
		if it.key == old:
			_mat.select(i)
		if _on(it) and not it.glow:
			(nav if _mode_of(it) == "nav" else lit).append(it.key)
	if old == "":
		for i in _items.size():
			if _on(_items[i]):
				_mat.select(i)
				break
	_info.text = "モデルを開くと、材質が選べます。" if _items.is_empty() else (
		"窓として光らせる材質: " + "、".join(lit) if not lit.is_empty() else (
		"もとから光る材質を使っています。" if _items.any(func(it): return it.glow) else "窓だと分かる材質が見つかりませんでした。下で選ぶと光らせられます。"))
	if not nav.is_empty():
		_info.text += "\n航行灯として光らせる材質: " + "、".join(nav)
	_show_mode()


func _mode_of(it: Dictionary) -> String:
	var m := String(cfg.get("windows", {}).get(it.key, ""))
	return m if m != "" else String(it.auto)


func _on(it: Dictionary) -> bool:
	var m := _mode_of(it)
	return m != "off" and (m != "" or it.glow)


func _mark(it: Dictionary) -> String:
	return "  ● 光る" if _on(it) else ""


func _key() -> String:
	return _items[_mat.selected].key if _mat.selected >= 0 and _mat.selected < _items.size() else ""


func _show_mode() -> void:
	_mode.disabled = _key() == ""
	_mode.select(maxi(WindowGlow.MODES.find(String(cfg.get("windows", {}).get(_key(), ""))), 0))


func _set_mode(m: String) -> void:
	if _key() == "":
		return
	if m == "":
		cfg.windows.erase(_key())
	else:
		cfg.windows[_key()] = m
	_edited()


func _edited() -> void:
	if _loading or cfg.is_empty():
		return
	_flash_gen += 1
	cfg.win_k = _k.value
	cfg.win_tint = _tint.selected
	if is_instance_valid(_model):
		WindowGlow.apply(_model, cfg, _plane)
	_fill()
	changed.emit()


## 選んでいる面を少しのあいだ光らせて見せる
func flash() -> void:
	if _key() == "" or not is_instance_valid(_model) or not is_inside_tree():
		return
	_flash_gen += 1
	var gen := _flash_gen
	var m := _model
	WindowGlow.apply(m, cfg, _plane)
	WindowGlow.flash(_items[_mat.selected])
	await get_tree().create_timer(1.5, true).timeout
	if gen == _flash_gen and is_instance_valid(m):
		WindowGlow.apply(m, cfg, _plane)


## 3D を押した: xf = モデルの変換、o・d = 視線
func tap(xf: Transform3D, o: Vector3, d: Vector3) -> void:
	_tap.button_pressed = false
	if not is_instance_valid(_model):
		return
	var k := WindowGlow.pick(_model, xf, o, d)
	for i in _items.size():
		if _items[i].key == k:
			_mat.select(i)
			_show_mode()
			flash()
			return
