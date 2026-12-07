class_name ModelPanel
extends PanelContainer
## 「船のモデル」画面: 3D モデルのファイルを選び、全長・向き・喫水・重さ・重心を決めて浮かべる。
## 形から計算した値 (排水量、方形係数、GM、横揺れの周期、機関の大きさ) をここに出す。
## PC はファイル選択の窓、Android は OS のファイル選択、iPad/iPhone はファイル App の選択画面、Web はブラウザのファイル選択。

## 計算が終わって船を作り直すとき (model は表示用のモデル、spec が null なら内蔵の船へ戻す)
signal ship_requested(spec: HullSpec, model: Node3D)
## 喫水線と物理の船体の表示を切り替えたとき
signal debug_toggled(on: bool)

const ACCENT := Color(0.55, 0.85, 1.0)

var model: Node3D
var analyzer: HullAnalyzer
var spec: HullSpec

var _status: Label
var _result: Label
var _len: SpinBox
var _draft: SpinBox
var _mass: SpinBox
var _kg: SpinBox
var _speed: SpinBox
var _apply: Button
var _debug: CheckBox
var _task := -1
var _pending: HullSpec
## 喫水と重さのどちらで決めるか ("" = 自動, "draft", "mass")
var _weight_mode := ""
var _file_name := ""
var _js_callback: JavaScriptObject


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.02, 0.06, 0.1, 0.88)
	sb.border_color = ACCENT * Color(1, 1, 1, 0.6)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(320, 0)
	add_child(scroll)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 6)
	scroll.add_child(vb)

	var title := Label.new()
	title.text = "船のモデル"
	title.add_theme_color_override("font_color", ACCENT)
	title.add_theme_font_size_override("font_size", 18)
	vb.add_child(title)

	var row := HBoxContainer.new()
	vb.add_child(row)
	var open := _button("ファイルを開く…")
	open.pressed.connect(_open_file)
	if OS.has_feature("web"):
		_setup_web_picker()
		open.button_down.connect(_open_file_web_armed)
	row.add_child(open)
	var back := _button("内蔵の船")
	back.pressed.connect(func():
		model = null
		spec = null
		_status.text = "内蔵の船に戻しました"
		_result.text = ""
		ship_requested.emit(null, null))
	row.add_child(back)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(290, 0)
	_status.add_theme_font_size_override("font_size", 13)
	_status.text = "glb / gltf / fbx / dae (SketchUp の書き出し) / obj / stl / ply と、それを画像ごとまとめた .zip を読めます。" + (
		"" if OS.has_feature("mobile") or OS.has_feature("web") else
		"blend / 3ds / usd / abc / x3d などは Blender が入っていれば自動で変換します。")
	vb.add_child(_status)

	var grid := GridContainer.new()
	grid.columns = 2
	vb.add_child(grid)
	_len = _spin(grid, "全長 [m]", 0.5, 500.0, 0.1)
	_len.value_changed.connect(func(_v): _set_dirty())
	_draft = _spin(grid, "喫水 [m]", 0.05, 30.0, 0.01)
	_draft.value_changed.connect(func(_v): _weight_mode = "draft"; _set_dirty())
	_mass = _spin(grid, "重さ [t]", 0.01, 500000.0, 0.1)
	_mass.value_changed.connect(func(_v): _weight_mode = "mass"; _set_dirty())
	_kg = _spin(grid, "重心の高さ KG [m]", 0.01, 50.0, 0.01)
	_kg.value_changed.connect(func(_v): _set_dirty())
	_kg.set_meta("user", false)
	_kg.value_changed.connect(func(_v): _kg.set_meta("user", true))
	_speed = _spin(grid, "最高速力 [ノット]", 0.5, 80.0, 0.1)
	_speed.value_changed.connect(func(_v): _set_dirty())
	_speed.set_meta("user", false)
	_speed.value_changed.connect(func(_v): _speed.set_meta("user", true))

	var rot := HBoxContainer.new()
	vb.add_child(rot)
	for item in [["上下を回す", Basis(Vector3.RIGHT, PI * 0.5)], ["横に90°", Basis(Vector3.UP, PI * 0.5)],
			["前後反転", Basis(Vector3.UP, PI)]]:
		var b := _button(item[0])
		var r: Basis = item[1]
		b.pressed.connect(func():
			if analyzer:
				analyzer.extra_rotation = r * analyzer.extra_rotation
				# 向きが変わると長さ・喫水の意味が変わるので自動に戻す
				analyzer.length_overall = 0.0
				analyzer.draft = 0.0
				analyzer.mass_t = 0.0
				analyzer.kg = 0.0
				analyzer.max_speed_kn = 0.0
				_weight_mode = ""
				_kg.set_meta("user", false)
				_speed.set_meta("user", false)
				_run())
		rot.add_child(b)

	_apply = _button("この設定で浮かべる")
	_apply.pressed.connect(_apply_settings)
	vb.add_child(_apply)

	_debug = CheckBox.new()
	_debug.text = "喫水線と物理の船体を表示"
	_debug.focus_mode = Control.FOCUS_NONE
	_debug.toggled.connect(func(on): debug_toggled.emit(on))
	vb.add_child(_debug)

	_result = Label.new()
	_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result.custom_minimum_size = Vector2(290, 0)
	_result.add_theme_font_size_override("font_size", 13)
	_result.add_theme_color_override("font_color", Color(0.85, 0.93, 1.0))
	vb.add_child(_result)
	_set_inputs_enabled(false)


func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 40)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b


func _spin(grid: GridContainer, label: String, lo: float, hi: float, step: float) -> SpinBox:
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 14)
	grid.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(120, 36)
	s.select_all_on_focus = true
	grid.add_child(s)
	if OS.has_feature("web"):
		_web_number_input(s, label)
	return s


## Web 版 (とくに iPad) では Godot の入力欄にキーボードが出ないので、数字の所を触ると
## ブラウザの入力窓 (prompt) を出す。ファイル選択と同じく、指を離した瞬間にブラウザ側で開く。
var _web_spins: Array[SpinBox] = []
var _js_prompt_cb: JavaScriptObject


func _web_number_input(s: SpinBox, label: String) -> void:
	if _js_prompt_cb == null:
		_js_prompt_cb = JavaScriptBridge.create_callback(func(args):
			var idx := int(args[0])
			var text = args[1]
			if text == null or idx < 0 or idx >= _web_spins.size():
				return
			var t := str(text).strip_edges().replace(",", ".").replace("，", ".")
			if t.is_valid_float():
				_web_spins[idx].value = t.to_float())  # value_changed が出るので手で入れたのと同じ
		JavaScriptBridge.get_interface("window").susuruPromptDone = _js_prompt_cb
		JavaScriptBridge.eval("""
			(function () {
				if (window.susuruPromptArm) return;
				var pending = null;
				var fire = function () {
					if (!pending) return;
					var p = pending;
					pending = null;
					var r = window.prompt(p.label, p.value);
					window.susuruPromptDone(p.idx, r);
				};
				var lastUp = -1e9;
				['pointerup', 'touchend', 'mouseup'].forEach(function (t) {
					window.addEventListener(t, function () { lastUp = performance.now(); setTimeout(fire, 0); }, true);
				});
				window.susuruPromptArm = function (idx, label, value) {
					pending = {idx: idx, label: label, value: value};
					// 短いタップで指がもう離れていたら、すぐ出す
					if (!window.susuruDown && performance.now() - lastUp < 1000) setTimeout(fire, 0);
				};
			})();
		""", true)
	var idx := _web_spins.size()
	_web_spins.append(s)
	var le := s.get_line_edit()
	le.editable = false
	le.mouse_filter = Control.MOUSE_FILTER_STOP
	le.gui_input.connect(func(ev: InputEvent):
		var down: bool = (ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT) \
			or (ev is InputEventScreenTouch and ev.pressed)
		if down and s.editable:
			JavaScriptBridge.eval("window.susuruPromptArm(%d, %s, %s);" % [idx, JSON.stringify(label), JSON.stringify(str(s.value))], true))


func _set_inputs_enabled(on: bool) -> void:
	for c in [_len, _draft, _mass, _kg, _speed]:
		c.editable = on
	_apply.disabled = not on


func _set_dirty() -> void:
	_apply.text = "この設定で浮かべる ●"


# ======================================================================
# ファイル選択
# ======================================================================

func _open_file() -> void:
	if OS.has_feature("web"):
		_open_file_web()
		return
	if OS.get_name() == "iOS" and _open_file_ios():
		return
	var filters := PackedStringArray()
	var exts: Array = ModelLoader.NATIVE if OS.has_feature("mobile") else ModelLoader.supported_extensions()
	var pats := PackedStringArray()
	for e in exts:
		pats.append("*." + e)
	filters.append(", ".join(pats) + ";3D モデル")
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		DisplayServer.file_dialog_show("3D モデルを選ぶ", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
			filters if not OS.has_feature("mobile") else PackedStringArray(),
			func(ok: bool, paths: PackedStringArray, _f: int):
				if ok and paths.size() > 0:
					_load_path.call_deferred(paths[0]))
		return
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.filters = filters
	fd.use_native_dialog = false
	fd.title = "3D モデルを選ぶ"
	if OS.get_name() == "iOS":
		# アプリの中身のフォルダではなく、ファイル App の「このiPad内 › SusuruSim」から始める
		fd.current_dir = OS.get_user_data_dir()
		_status.text = "ファイル App の「このiPad内 › SusuruSim」に入れたモデルがここに出ます。"
	fd.file_selected.connect(func(p):
		fd.queue_free()
		_load_path(p))
	fd.canceled.connect(fd.queue_free)
	add_child(fd)
	fd.popup_centered_ratio(0.8)


## iPad / iPhone: ファイル App の選択画面 (iCloud Drive、このiPad内 など) を出す。
## CI が作る小さな部品 (native/ios_file_picker) が入っていないときは false を返し、アプリ内の画面を使う。
## OBJ は .mtl や画像も一緒に選べば同じフォルダに並ぶので、色も読める。
var _ios_picker: RefCounted


func _open_file_ios() -> bool:
	if _ios_picker == null:
		if not ClassDB.class_exists("IOSFilePicker"):
			return false
		_ios_picker = ClassDB.instantiate("IOSFilePicker")
		_ios_picker.connect("files_picked", _on_ios_files_picked)
	return _ios_picker.call("pick", true)


func _on_ios_files_picked(paths: PackedStringArray) -> void:
	var path := pick_model_file(paths)
	if path == "":
		_status.text = "3D モデルのファイルが選ばれていません (glb / gltf / fbx / dae / zip / obj / stl / ply)"
		return
	_load_path(path)


## いっしょに選ばれた .mtl や画像の中から、モデル本体を選ぶ (glb を一番に)。
var _info := ""


static func pick_model_file(paths: PackedStringArray) -> String:
	for e: String in ModelLoader.NATIVE:
		for p in paths:
			if p.get_extension().to_lower() == e:
				return p
	return ""


## Web 版のファイル選択の準備。
## iPad (Safari も Chrome も中身は WebKit) では、ファイル選択は指を離したその瞬間の処理の中で
## 開かないと黙って無視される。Godot のボタンは次の描画のときに処理されるので間に合わない。
## そこで、ボタンを押し下げた時点で「開きたい」印を付け、ブラウザ側で指を離した瞬間に開く。
## また iPad は accept に知らない拡張子 (.glb など) があるとファイルを選べなくなるので付けない。
func _setup_web_picker() -> void:
	_js_callback = JavaScriptBridge.create_callback(func(args):
		var name: String = args[0]
		var buf = args[1]
		var bytes: PackedByteArray = JavaScriptBridge.js_buffer_to_packed_byte_array(buf) if buf else PackedByteArray()
		_load_bytes.call_deferred(bytes, name))
	var win := JavaScriptBridge.get_interface("window")
	win.susuruModelPicked = _js_callback
	JavaScriptBridge.eval("""
		(function () {
			if (window.susuruPicker) return;
			var input = document.createElement('input');
			input.type = 'file';
			input.style.position = 'fixed';
			input.style.left = '-1000px';
			input.style.opacity = '0';
			document.body.appendChild(input);
			input.addEventListener('change', function () {
				var f = input.files && input.files[0];
				if (!f) return;
				f.arrayBuffer().then(function (buf) { window.susuruModelPicked(f.name, buf); });
			});
			window.susuruPicker = input;
			window.susuruWantFile = false;
			var open = function () {
				if (!window.susuruWantFile) return;
				window.susuruWantFile = false;
				input.value = '';
				input.click();
			};
			['pointerup', 'touchend', 'mouseup'].forEach(function (t) {
				window.addEventListener(t, function () { window.susuruLastUp = performance.now(); window.susuruDown = false; open(); }, true);
			});
			['pointerdown', 'touchstart', 'mousedown'].forEach(function (t) {
				window.addEventListener(t, function () { window.susuruDown = true; }, true);
			});
			window.susuruOpenPicker = function () { window.susuruWantFile = true; open(); };
			// とても短いタップで、Godot が押し下げを処理する前に指が離れていたら、すぐ開く
			// (指を離してから 1 秒以内ならブラウザはまだ操作の続きとみなす)
			window.susuruArmPicker = function () {
				window.susuruWantFile = true;
				if (!window.susuruDown && performance.now() - (window.susuruLastUp || -1e9) < 1000) open();
			};
		})();
	""", true)


func _open_file_web_armed() -> void:
	# ボタンを押し下げた: 指を離した瞬間にブラウザ側で開く
	JavaScriptBridge.eval("window.susuruArmPicker();", true)


func _open_file_web() -> void:
	# 指を離した瞬間に開けなかったとき (PC のブラウザなど) はここで開く
	JavaScriptBridge.eval("if (window.susuruWantFile) window.susuruOpenPicker();", true)


func _load_path(path: String) -> void:
	_file_name = path.get_file()
	_status.text = "読み込み中… " + _file_name
	await get_tree().process_frame
	await get_tree().process_frame
	var m := ModelLoader.load_model(path)
	if m == null and not ModelLoader.last_error.contains("Blender"):
		# スマホの content:// などはパスでは開けないことがあるので、中身を読んで試す
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			var name := path.get_file()
			if name.get_extension() == "":
				name += "." + _guess_ext(bytes)
			m = ModelLoader.load_from_buffer(bytes, name, path.get_base_dir())
	_model_loaded(m)


func _load_bytes(bytes: PackedByteArray, name: String) -> void:
	_file_name = name
	_status.text = "読み込み中… " + name
	await get_tree().process_frame
	_model_loaded(ModelLoader.load_from_buffer(bytes, name))


static func _guess_ext(bytes: PackedByteArray) -> String:
	if bytes.size() >= 4 and bytes.slice(0, 4).get_string_from_ascii() == "glTF":
		return "glb"
	if bytes.size() >= 3 and bytes.slice(0, 3).get_string_from_ascii() == "ply":
		return "ply"
	if bytes.size() >= 18 and bytes.slice(0, 18).get_string_from_ascii() == "Kaydara FBX Binary":
		return "fbx"
	if bytes.size() >= 4 and bytes[0] == 0x50 and bytes[1] == 0x4B and bytes[2] == 3 and bytes[3] == 4:
		return "zip"
	if bytes.size() >= 4 and bytes[0] == 0xFF and bytes[1] == 0xFE and bytes[2] == 0xFF:
		return "skp"
	var head0 := bytes.slice(0, mini(bytes.size(), 2048)).get_string_from_ascii()
	if head0.contains("<COLLADA"):
		return "dae"
	var head := bytes.slice(0, mini(bytes.size(), 512)).get_string_from_ascii()
	if head.begins_with("solid") or bytes.size() >= 84 and 84 + bytes.decode_u32(80) * 50 == bytes.size():
		return "stl"
	return "obj"


func _model_loaded(m: Node3D) -> void:
	if m == null:
		_status.text = "読み込めませんでした: " + ModelLoader.last_error
		return
	model = m
	_info = ModelLoader.last_info
	analyzer = HullAnalyzer.from_model(m)
	_weight_mode = ""
	_kg.set_meta("user", false)
	_speed.set_meta("user", false)
	_status.text = "%s (%d 三角形) の形を計算中…" % [_file_name, analyzer.raw_tris.size() / 3]
	_run()


# ======================================================================
# 計算 (別スレッド)
# ======================================================================

func _apply_settings() -> void:
	if analyzer == null:
		return
	analyzer.length_overall = _len.value
	analyzer.draft = 0.0
	analyzer.mass_t = 0.0
	if _weight_mode == "draft":
		analyzer.draft = _draft.value
	elif _weight_mode == "mass":
		analyzer.mass_t = _mass.value
	elif spec:
		analyzer.draft = spec.draft  # 自動で決めた喫水のまま、長さだけ変える
		if absf(_len.value - spec.length_overall) > 1.0e-3:
			analyzer.draft = spec.draft * _len.value / spec.length_overall
	analyzer.kg = _kg.value if _kg.get_meta("user") else 0.0
	analyzer.max_speed_kn = _speed.value if _speed.get_meta("user") else 0.0
	_run()


func _run() -> void:
	if _task >= 0:
		return
	_set_inputs_enabled(false)
	_status.text = "%s の形を計算中…" % _file_name
	var a := analyzer
	_task = WorkerThreadPool.add_task(func():
		_pending = a.analyze()
		_finished.call_deferred(), false, "船体の形の計算")


func _finished() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_set_inputs_enabled(true)
	_apply.text = "この設定で浮かべる"
	var s := _pending
	_pending = null
	if s == null:
		_status.text = "船体の形が作れませんでした (水に浮く部分が見つかりません)"
		return
	spec = s
	_len.set_value_no_signal(s.length_overall)
	_draft.set_value_no_signal(s.draft)
	_mass.set_value_no_signal(s.mass / 1000.0)
	_kg.set_value_no_signal(s.kg)
	_speed.set_value_no_signal(s.design_speed * 1.943844)
	_status.text = _file_name + (("\n" + _info) if _info != "" else "")
	_result.text = describe(s)
	ship_requested.emit(s, model)


static func describe(s: HullSpec) -> String:
	var g := 9.81
	var lines := PackedStringArray([
		"全長 %.2f m　水線長 %.2f m　幅 %.2f m" % [s.length_overall, s.length, s.beam],
		"喫水 %.2f m　型深さ %.2f m　乾舷 %.2f m" % [s.draft, s.depth, s.freeboard],
		"排水量 %.1f t（容積 %.1f m³）　方形係数 Cb %.2f" % [s.mass / 1000.0, s.volume, s.block_coefficient],
		"甲板まで沈めたときの浮力 %.1f t（予備浮力 %d%%）" % [s.max_volume * 1.025, int(100.0 * (s.max_volume / maxf(s.volume, 1.0e-6) - 1.0))],
		"浮心 KB %.2f m　BM %.2f m　重心 KG %.2f m" % [s.center_of_buoyancy.y + s.draft, s.bm, s.kg],
		"GM %.2f m　横揺れの周期 %.1f 秒" % [s.gm, s.roll_period],
		("機関: 係留推力 %.1f kN（静かな海で全速 %.1f ノットになる大きさ）" if s.speed_from_user else
			"機関: 係留推力 %.1f kN（%.1f ノットで走れる大きさ。最高速力を入れると変えられます）") % [s.max_thrust / 1000.0, s.design_speed * 1.943844],
		"プロペラ直径 %.2f m　舵面積 %.2f m²" % [s.propeller_diameter, s.rudder_area],
	])
	for n in s.notes:
		lines.append("・" + n)
	return "\n".join(lines)
