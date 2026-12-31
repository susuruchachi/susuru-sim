class_name PlaneEditor
extends Control
## 「乗り物」の画面で種類が飛行機のときの中身 (前のフライトシムの Builder に当たる)。
## 左のページ (モデル・重さと速さ・部品・動く所) を ModelPanel に足し、右に機体と部品の形を 3D で出す。
## 枠・戻る・元に戻すは VehicleEditor、名前・種類・保存の一覧は ModelPanel と共通。
## 部品は一覧か 3D の点を押して選び、矢印・輪 (Gizmo3D) か数字で直す。直すたびに性能を計算し直す (Flight.edit_build)。

signal history_changed
## 「この飛行機で飛ぶ」を押した。from: Flight.start_from の出発する所
signal fly_wanted(from: int)

const COLORS := {"wing": Color("3fa9ff"), "control_surface": Color("4fd18b"), "engine": Color("ff9f40"), "landing_gear": Color("d8dce2"), "float": Color("35d0d8"),
	"light": Color("e0e0ff"), "viewpoint": Color("ffd84f"), "cg": Color("ff5577")}
const POINTS := {"": "翼ごと動かす", "rootLeading": "付け根・前の角", "rootTrailing": "付け根・後ろの角", "tipLeading": "先・前の角", "tipTrailing": "先・後ろの角",
	"kinkLeading": "折れ目・前の角", "kinkTrailing": "折れ目・後ろの角"}

var kind := "plane"         # 受け持つ種類 (VehicleLibrary.KINDS)
var part_tab := "部品"      # 3D の点を押したときに開くページ
var views_list := [["斜め", Vector2(0.6, -0.35)], ["横", Vector2(PI * 0.5, 0.0)], ["前", Vector2(PI, 0.0)], ["上", Vector2(0.0, -PI * 0.5)]]
var flight: Flight
var panel: ModelPanel
var c := {}                 # 部品の設定 (PlaneConfig の形)
var sel := "cg"             # 選んでいる部品の id ("cg" = 重心)
var corner := ""            # 翼の角を動かすとき
var active := false
var _foot: HFlowContainer
var _from: OptionButton
var _views: HFlowContainer
var _svc: SubViewportContainer
var _vp: SubViewport
var _world: Node3D
var _cam: OrbitCamera
var _shown: Node3D
var _marks: MeshInstance3D
var _gizmo: Gizmo3D
var _all := {}
var _list: HFlowContainer
var _fields: VBoxContainer
var _title: Label
var _perf: Label
var _msg: Label
var _add: OptionButton
var _own: Array[Control] = []     # 自分のモデルのときだけ出す物
var _builtin: Label
var _uniform: CheckBox
var _axis: OptionButton
var _size_note: Label
var _len_key := []
var _len_unit := 0.0
var _speed_note: Label
var _fleet: VBoxContainer
var _bones: VBoxContainer
var _bone_page: Control
var _live: Airplane               # 「動く所」のページで動かして見せる機体
var _live_spec: AircraftSpec
var _sliders := {}
var _gear_up := false             # 脚の部品を、しまった形で描く
var _busy := false          # 欄に値を入れている間
var _undo: Array[String] = []
var _redo: Array[String] = []
var _last := ""
var _wait := -1.0
var _press := Vector2.INF
var _dirty := false
var _windows: WindowCard
var _edited := false       # 開いてから直したか
var _key := []             # 出している機体
var _loading := false


func _init(f: Flight, p: ModelPanel) -> void:
	flight = f
	panel = p
	name = "PlaneEditor"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false


func _ready() -> void:
	_svc = SubViewportContainer.new()
	_svc.stretch = true
	add_child(_svc)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_2X
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_svc.add_child(_vp)
	_make_world()
	_views = HFlowContainer.new()
	_views.alignment = FlowContainer.ALIGNMENT_END
	_views.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_views)
	var seg := _strip()
	for v in views_list:
		_flat(_btn(seg, v[0], func(): _cam.yaw = v[1].x; _cam.pitch = v[1].y; _cam.ortho = v[0] != "斜め"))
	seg = _strip()
	var grp := ButtonGroup.new()
	for mv in [["移動", "move"], ["回転", "rotate"]]:
		var b := _flat(_btn(seg, mv[0], func(): Gizmo3D.edit_mode = mv[1]))
		b.toggle_mode = true
		b.button_group = grp
		b.button_pressed = mv[1] == Gizmo3D.edit_mode
	_make_foot()
	_make_pages()
	flight.changed.connect(_flight_changed)
	flight.message.connect(func(t): _msg.text = t)
	panel.plane_renamed.connect(func(t):
		if active and flight.type == "" and not flight.record.is_empty():
			flight.record["name"] = t
			_dirty = true)
	panel.tabs.tab_changed.connect(func(_i): _show_live())


func _make_pages() -> void:
	_make_model_page()
	_make_speed_page()
	_make_parts_page()
	_make_bones_page()
	_make_window_page()


## 直した設定で計算し直す
func _apply() -> void:
	await flight.edit_build(c)


## 今の機体が、この画面で直す種類か
func _mine() -> bool:
	return flight.picked_kind() == kind


## 左の欄の下に、どのページでも出る「保存」と「この飛行機で飛ぶ」
func _make_foot() -> void:
	_foot = HFlowContainer.new()
	_foot.visible = false
	panel._foot.add_sibling(_foot)
	_btn(_foot, "保存", save)
	_from = OptionButton.new()
	_from.focus_mode = Control.FOCUS_NONE
	_from.tooltip_text = "飛び始める所"
	_from.item_selected.connect(func(i): flight.set_from(_from.get_item_id(i)))
	_foot.add_child(_from)
	var b := _btn(_foot, "この飛行機で飛ぶ", func(): fly_wanted.emit(_from.get_selected_id()))
	b.theme_type_variation = "PrimaryButton"
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _fill_from() -> void:
	_from.clear()
	_from.add_item("近くの空港から", Flight.From.AIRPORT)
	_from.add_item("空中から", Flight.From.AIR)
	_from.add_item("水面から（水上機・飛行艇）", Flight.From.WATER)
	if not flight.deck_info().is_empty():
		_from.add_item("船の甲板から", Flight.From.DECK)
	_from.select(maxi(_from.get_item_index(flight.from), 0))


func _strip() -> HBoxContainer:
	var pc := PanelContainer.new()
	pc.theme_type_variation = "BarPanel"
	_views.add_child(pc)
	var h := HBoxContainer.new()
	pc.add_child(h)
	return h


func _flat(b: Button) -> Button:
	b.theme_type_variation = "FlatButton"
	b.custom_minimum_size.x = 44
	return b


## 3D を描く所 (VehicleEditor が画面の形に合わせて決める)
func fit(view: Rect2, views_at: Vector2, w: float) -> void:
	_svc.position = view.position
	_svc.size = view.size
	_views.position = views_at
	_views.size = Vector2(w, 48)


# ---------------------------------------------------------------- ページ

## モデルを開くボタンと、内蔵の機体
func _make_open_card(vb: VBoxContainer, title: String, types: Dictionary, note: String) -> void:
	var card := panel._card(vb, title)
	var row := HFlowContainer.new()
	card.add_child(row)
	var open := _btn(row, "3Dモデルを開く…", func():
		flight.keep_settings = false
		panel.pick_plane())
	open.theme_type_variation = "PrimaryButton"
	if OS.has_feature("web"):
		open.button_down.connect(panel._open_file_web_armed)
	var other := _btn(row, "モデルだけ差し替える…", func():
		flight.keep_settings = true
		panel.pick_plane())
	other.tooltip_text = "部品・重さ・速さなどの設定は残して、3D モデルのファイルだけを替えます"
	if OS.has_feature("web"):
		other.button_down.connect(panel._open_file_web_armed)
	_own.append(other)
	panel.craft_use[kind] = _btn(row, "今開いているモデルを使う", func():
		flight.keep_settings = false
		panel.plane_picked.emit(panel._src_path, panel._src_bytes, panel._file_name))
	panel._note(card, note)
	row = HFlowContainer.new()
	card.add_child(row)
	for t: String in types:
		_btn(row, types[t], func():
			await flush()
			flight.choose(t))
	_msg = panel._note(vb, "")
	_msg.add_theme_color_override("font_color", EditorSkin.ACCENT)


## 窓の明かり (船の「明かり」と同じ欄)
func _make_window_page() -> void:
	var vb := panel._page("窓明かり", "light", [kind])
	_windows = WindowCard.new(panel, false)
	_card(vb, "窓の明かり").add_child(_windows)
	_windows.changed.connect(func():
		var l: Dictionary = flight.record.get("lights", {}) if flight.record.get("lights") is Dictionary else {}
		l.merge(_windows.cfg.duplicate(true), true)
		flight.record["lights"] = l
		_dirty = true)


func _show_windows() -> void:
	var own := flight.type == "" and is_instance_valid(flight._model)
	_windows.set_model(flight._model if own else null, kind == "plane")
	_windows.set_cfg(flight.record.get("lights", {}) if own and flight.record.get("lights") is Dictionary else {})


func _make_model_page() -> void:
	var vb: VBoxContainer = panel.craft_box[kind]
	_make_open_card(vb, "飛行機のモデル", AircraftBuilder.TYPES, "前のフライトシムの ZIP と設定 (.json) も開けます。保存した飛行機は「保存・一覧」から開けます")
	_builtin = panel._note(vb, "内蔵の機体の設定は決まっています。自分の 3D モデルを開くと、向き・大きさ・重さ・部品をここで決められます")
	var card := _card(vb, "向き")
	_note(card, "機首が右奥、背中が上を向くのが正しい向きです。下のボタンは、向きを変えて翼などの部品を形から作り直します")
	var row := HFlowContainer.new()
	card.add_child(row)
	for t in [["左へ90°", Basis(Vector3.UP, PI / 2)], ["前後を逆に", Basis(Vector3.UP, PI)], ["横へ90°", Basis(Vector3.BACK, PI / 2)], ["縦へ90°", Basis(Vector3.RIGHT, PI / 2)]]:
		_btn(row, t[0], _turn.bind(t[1]))
	_note(card, "細かい角度（度）。部品はモデルと一緒に回ります")
	var g := _grid(card)
	for i in 3:
		_all["rot%d" % i] = _all_spin(g, ["X", "Y", "Z"][i], -360.0, 360.0, 0.1, func(v):
			var t := _xform()
			var r := PlaneConfig.v3(t.get("rotation"))
			r[i] = deg_to_rad(v)
			t["rotation"] = PlaneConfig.d3(r))
	card = _card(vb, "大きさと原点")
	g = _grid(card)
	_all["len0"] = panel._spin(g, "全長 m", 0.1, 3000.0, 0.01)
	_all.len0.value_changed.connect(_set_length)
	_note(card, "縦横の比はそのままで大きさを変えます。翼・エンジン・脚などの部品と重心も一緒に付いてきます。重さと推力は変わりません")
	_uniform = CheckBox.new()
	_uniform.text = "XYZ を同じ割合で変える"
	_uniform.button_pressed = true
	_uniform.focus_mode = Control.FOCUS_NONE
	card.add_child(_uniform)
	g = _grid(card)
	for i in 3:
		_all["scl%d" % i] = _all_spin(g, ["倍率 X", "倍率 Y", "倍率 Z"][i], 0.00001, 100000.0, 0.00001, func(v):
			var t := _xform()
			var sc := PlaneConfig.v3(t.get("scale"), Vector3.ONE)
			if _uniform.button_pressed:
				sc *= v / maxf(sc[i], 1.0e-9)
			else:
				sc[i] = v
			t["scale"] = {"x": sc.x, "y": sc.y, "z": sc.z})
	_size_note = _note(card, "")
	row = HFlowContainer.new()
	card.add_child(row)
	_axis = OptionButton.new()
	_axis.focus_mode = Control.FOCUS_NONE
	_axis.custom_minimum_size.y = 40
	for t in ["X 軸", "Y 軸", "Z 軸"]:
		_axis.add_item(t)
	row.add_child(_axis)
	_btn(row, "原点をこの軸の真ん中へ", _center)
	_note(card, "モデルだけが動き、部品はその場に残ります。左右の軸を選ぶと、機体がまっすぐ中央に来ます")
	card = _card(vb, "部品")
	_btn(card, "部品を、モデルの形から作り直す", func(): _turn(Basis.IDENTITY))
	card = _card(vb, "種類")
	_btn(card, "宇宙船（ロケット）として飛ばす", _change_kind.bind("spacecraft"))


## 同じモデルを、飛行機 / 宇宙船として扱う
func _change_kind(k: String) -> void:
	if flight.busy or flight.type != "":
		return
	await flush()
	await flight.set_craft(k == "spacecraft")
	if int(flight.record.get("rev", 0)) > 0:
		await flight.save_model(String(flight.record.get("name", "")))
		panel._refresh_list()
	panel.reset_kind(k)


func _make_speed_page() -> void:
	var vb := panel._page("重さ・速さ", "size", ["plane"])
	var card := _card(vb, "重さ・大きさ・最高速")
	var g := _grid(card)
	_all["mass"] = _all_spin(g, "重さ kg", 1.0, 100000000.0, 1.0, func(v): c["modelWeightKg"] = v)
	_all["len1"] = panel._spin(g, "全長 m", 0.1, 3000.0, 0.01)
	_all.len1.value_changed.connect(_set_length)
	_all["span"] = panel._spin(g, "翼幅 m", 0.1, 3000.0, 0.01)
	_all.span.value_changed.connect(_set_span)
	_all["v"] = _all_spin(g, "最高速", 1.0, 100000.0, 0.01, func(v): c["modelMaxSpeedValue"] = v)
	_all.v.allow_greater = true
	var ul := Label.new()
	ul.text = "単位"
	g.add_child(ul)
	var u := OptionButton.new()
	u.focus_mode = Control.FOCUS_NONE
	u.custom_minimum_size.y = 36
	for t in ["ノット", "マッハ"]:
		u.add_item(t)
	g.add_child(u)
	_all["unit"] = u
	u.item_selected.connect(func(i):
		if not _busy:
			var mps := PlaneConfig.speed(c)
			c["modelMaxSpeedUnit"] = ["kt", "mach"][i]
			c["modelMaxSpeedValue"] = snappedf(mps / (340.0 if i == 1 else 0.514444), 0.01)
			_changed()
			_refresh_all())
	_speed_note = _note(card, "")
	card = _card(vb, "エンジンをまとめて")
	_fleet = VBoxContainer.new()
	card.add_child(_fleet)
	card = panel._card(vb, "性能")
	_perf = panel._note(card, "")


func _make_parts_page() -> void:
	var vb := panel._page("部品", "wing", ["plane"])
	var card := _card(vb, "部品（押して選ぶ。3D の点を押しても選べます）")
	_list = HFlowContainer.new()
	card.add_child(_list)
	var ar := HFlowContainer.new()
	card.add_child(ar)
	_add = OptionButton.new()
	_add.focus_mode = Control.FOCUS_NONE
	_add.custom_minimum_size.y = 40
	for k: String in PlaneConfig.TYPES:
		_add.add_item(PlaneConfig.TYPES[k])
	ar.add_child(_add)
	_btn(ar, "足す", _add_part)
	_btn(ar, "左右反対に写す", _mirror)
	_btn(ar, "削除", _delete)
	card = _card(vb, "水に浮かべる")
	_note(card, "艇体やフロートを付けると、海や湖から飛んで、水面に降りられます。車輪も残せば水陸両用です")
	ar = HFlowContainer.new()
	card.add_child(ar)
	_btn(ar, "飛行艇にする（胴体で浮く）", _make_float.bind(true))
	_btn(ar, "水上機にする（フロート）", _make_float.bind(false))
	_btn(ar, "フロート・艇体を外す", _drop_parts.bind("float", "フロート・艇体"))
	_btn(ar, "車輪を外す", _drop_parts.bind("landing_gear", "車輪"))
	card = _card(vb, "選んだ部品")
	_title = card.get_child(0)
	_fields = VBoxContainer.new()
	card.add_child(_fields)


func _make_bones_page() -> void:
	var vb := panel._page("動く所", "gear", ["plane"])
	_bone_page = vb.get_parent()
	var card := _card(vb, "動かして見る")
	for it in [["aileron", "補助翼", -1.0, 0.0], ["elevator", "昇降舵", -1.0, 0.0], ["rudder", "方向舵", -1.0, 0.0], ["flap_pos", "フラップ", 0.0, 0.0],
			["spoiler_pos", "スポイラー", 0.0, 0.0], ["gear_pos", "脚（右で出す）", 0.0, 1.0], ["spool", "エンジンの出力", 0.0, 0.0]]:
		var row := HBoxContainer.new()
		card.add_child(row)
		var l := Label.new()
		l.text = it[1]
		l.custom_minimum_size.x = 130
		row.add_child(l)
		var s := HSlider.new()
		s.min_value = it[2]
		s.max_value = 1.0
		s.step = 0.01
		s.value = it[3]
		s.focus_mode = Control.FOCUS_NONE
		s.custom_minimum_size.y = 34
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(s)
		_sliders[it[0]] = s
	_sliders.gear_pos.value_changed.connect(func(v):
		_gear_up = v < 0.5
		_draw_marks())
	card = _card(vb, "ボーンの回る軸")
	_bones = VBoxContainer.new()
	card.add_child(_bones)


## 自分のモデルのときだけ出す囲み
func _card(vb: Control, t: String) -> VBoxContainer:
	var v := panel._card(vb, t)
	_own.append(v.get_parent())
	return v


func _note(vb: Control, t: String) -> Label:
	return panel._note(vb, t)


func _all_spin(g: GridContainer, t: String, lo: float, hi: float, step: float, f: Callable) -> SpinBox:
	var s := panel._spin(g, t, lo, hi, step)
	s.value_changed.connect(func(v):
		if not _busy and not c.is_empty():
			f.call(v)
			_changed()
			_refresh_all())
	return s


func _btn(parent: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	b.custom_minimum_size.y = 40
	b.pressed.connect(f)
	parent.add_child(b)
	return b


func _grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 4 if panel.size.x >= 640.0 else 2
	g.add_theme_constant_override("h_separation", 8)
	parent.add_child(g)
	return g


func _make_world() -> void:
	_world = Node3D.new()
	_vp.add_child(_world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.75, 0.78)
	env.ambient_light_energy = 0.55
	var we := WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)
	for d in [[30.0, 1.0], [167.0, 0.45]]:
		var l := DirectionalLight3D.new()
		l.rotation_degrees = Vector3(-40.0, d[0], 0.0)
		l.light_energy = d[1]
		_world.add_child(l)
	var piv := Node3D.new()
	_world.add_child(piv)
	_cam = OrbitCamera.new()
	_cam.allow_pan = true
	_cam.target = piv
	_cam.process_mode = Node.PROCESS_MODE_ALWAYS
	_world.add_child(_cam)
	_cam.current = true
	_marks = MeshInstance3D.new()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = true
	_marks.material_override = m
	_world.add_child(_marks)
	_gizmo = Gizmo3D.new()
	_gizmo.local_space = false
	_world.add_child(_gizmo)
	_gizmo.changed.connect(_moved)
	_gizmo.drag_ended.connect(func(_x):
		_changed()
		_show_fields())


# ---------------------------------------------------------------- 開く・閉じる

func activate() -> void:
	if active:
		return
	active = true
	visible = true
	_foot.visible = true
	_fill_from()
	flight.hold = true
	flight.holder = self
	if not _mine():
		flight.peek(_sample())
	_dirty = false
	_edited = false
	_key = []
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_flight_changed()


## 種類だけを選んだときに、仮に見せる内蔵の機体
func _sample() -> String:
	return "light"


func deactivate() -> void:
	if not active:
		return
	active = false
	visible = false
	_foot.visible = false
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_drop_live()
	await flush()
	if active or flight.holder != self:
		return
	flight.hold = false
	flight.unpeek()
	# 保存だけして閉じたときも、飛ばしている機体を新しい設定にする
	if _edited:
		_edited = false
		flight.swap()


## 直しかけを計算し、保存してある機体ならそのまま残す (ほかの機体に替える前・閉じるとき)
func flush() -> void:
	if _wait >= 0.0:
		_wait = -1.0
		await _apply()
	if _dirty and flight.type == "" and _mine() and int(flight.record.get("rev", 0)) > 0:
		_dirty = false
		await flight.save_model(String(flight.record.get("name", "")))


func save() -> void:
	if flight.type != "":
		_msg.text = "内蔵の機体は保存できません。自分の 3D モデルを開いてください"
		return
	if _wait >= 0.0:
		_wait = -1.0
		await _apply()
	var ok: bool = await flight.save_model(panel._name.text)
	_dirty = _dirty and not ok
	_msg.text = "「%s」を保存しました" % flight.record.get("name", "") if ok else "保存できませんでした"
	panel._save_status.text = _msg.text
	panel._refresh_list()


## 飛ばす機体が替わった・計算が終わった
func _flight_changed() -> void:
	if not active or _loading or not _mine():
		return
	var own := flight.type == "" and is_instance_valid(flight._model)
	var key := [flight.type, flight._model.get_instance_id() if own else 0, flight.record.get("id", "")]
	if key == _key:
		_show_perf()
		return
	if flight.type == "" and (not own or flight.busy):
		_msg.text = "モデルを読み込んでいます…"
		if not own and not flight.busy and not flight.record.is_empty():
			flight.choose_record(flight.record)
		return
	_key = key
	_show_windows()
	_loading = true
	_msg.text = ""
	for n in _own:
		n.visible = own
	_builtin.visible = not own
	c = {}
	if own:
		c = flight.record.get("plane", {}).get("build", {})
		if c.is_empty():
			c = await _derive()
	_loading = false
	if not active:
		return
	_undo.clear()
	_redo.clear()
	_last = JSON.stringify(c)
	history_changed.emit()
	sel = "cg"
	corner = ""
	panel._name.text = flight.craft_name()
	panel._name.editable = own
	_refresh()
	_cam.distance = 1.6 * maxf(_size(), 3.0)
	_cam.yaw = 0.6
	_cam.pitch = -0.35


## モデルの形から部品を決める。翼が見つからなくても、空の設定で始められる
func _derive() -> Dictionary:
	var d := await flight.auto_build()
	if d.is_empty() and flight._ana:
		var m: Transform3D = flight._ana.guess
		d = PlaneConfig.blank(m, String(flight.record.get("name", "")), AircraftAnalyzer._bounds(flight._ana._tris).get_center())
		_msg.text = "モデルの形から翼が見つかりませんでした。向きを直すか、「部品」のページで「翼」を足してください"
	return d


## モデルの向きを変えて、部品を形から作り直す。重さと最高速は残す
func _turn(r: Basis) -> void:
	if flight.busy or flight.type != "":
		return
	var keep := {}
	for k in ["modelWeightKg", "modelMaxSpeedValue", "modelMaxSpeedUnit"]:
		keep[k] = c.get(k)
	var d: Dictionary = flight.record.get("plane", {})
	d["rotation"] = ModelPanel._basis_to_array(r * (Flight.cfg_from(d)["rotation"] as Basis))
	flight.record["plane"] = d
	_loading = true
	c = await _derive()
	_loading = false
	if r == Basis.IDENTITY or not c.parts.is_empty():
		for k in keep:
			if keep[k] != null:
				c[k] = keep[k]
	sel = "cg"
	_changed()
	_refresh()


func _xform() -> Dictionary:
	if not c.get("modelTransform") is Dictionary:
		c["modelTransform"] = {}
	return c["modelTransform"]


## 選んだ軸の真ん中へモデルを動かす (部品は動かさない)
func _center() -> void:
	if c.is_empty() or flight._ana == null:
		return
	var i := _axis.selected
	var o := PlaneConfig.v3(c.get("modelMeshOffset"))
	o[i] = -AircraftAnalyzer._bounds(flight._ana._tris).get_center()[i]
	c["modelMeshOffset"] = PlaneConfig.d3(o)
	_changed()
	_refresh()


func _size() -> float:
	if flight.type != "" and flight.plane == null:
		return 12.0 if flight.type != "airliner" else 40.0
	var sp: AircraftSpec = flight._spec if flight.type == "" else flight.plane.spec
	if sp:
		return maxf(sp.length, sp.span)
	var bb := AircraftAnalyzer._bounds(flight._ana._tris) if flight._ana else AABB(Vector3.ZERO, Vector3.ONE * 12.0)
	return maxf((bb.size * _mb().get_scale()).length() * 0.7, 0.5)


# ---------------------------------------------------------------- 座標

func _mb() -> Basis:
	return PlaneConfig.nose_fix(c) * PlaneConfig.model_basis(c)


## 画面の 3D: 重心の初めの位置によらず、機体の設定の原点をそのまま使う
func _pos(p: Dictionary) -> Vector3:
	return _mb() * PlaneConfig.v3(p.get("position"))


func _part() -> Dictionary:
	for p: Dictionary in c.get("parts", []):
		if p.get("id") == sel:
			return p
	return {}


## エンジン・灯り・操縦席の目の向きは「画面で見える向き」で決めてあり、モデルの向きは掛けない
static func _own_dir(p: Dictionary) -> bool:
	return p.get("type") in ["engine", "light", "viewpoint"]


func _rot(p: Dictionary) -> Basis:
	var r := PlaneConfig.part_rotation(p)
	return (PlaneConfig.nose_fix(c) if _own_dir(p) else _mb().orthonormalized()) * r


func _moved(xf: Transform3D) -> void:
	var inv := _mb().inverse()
	if sel == "cg":
		c["cg"] = PlaneConfig.d3(inv * xf.origin)
	else:
		var p := _part()
		if p.is_empty():
			return
		if corner != "" and p.type == "wing":
			p.props.corners[corner] = PlaneConfig.d3(PlaneConfig.part_xf(p).affine_inverse() * (inv * xf.origin))
		else:
			p["position"] = PlaneConfig.d3(inv * xf.origin)
			if Gizmo3D.edit_mode == "rotate":
				var b := (PlaneConfig.nose_fix(c) if _own_dir(p) else _mb().orthonormalized()).inverse() * xf.basis.orthonormalized()
				p["rotation"] = PlaneConfig.d3(b.get_euler(EULER_ORDER_XYZ) * (180.0 / PI))
	_draw_marks()


func _place_gizmo() -> void:
	if sel == "cg":
		_gizmo.allow_rotate = false
		_gizmo.global_transform = Transform3D(Basis.IDENTITY, _mb() * PlaneConfig.v3(c.get("cg")))
		return
	var p := _part()
	_gizmo.visible = _live == null and not p.is_empty() and p.get("type") != "control_surface"
	if p.is_empty():
		return
	_gizmo.allow_rotate = corner == "" and p.type != "float"
	if corner != "" and p.type == "wing" and p.props.get("corners", {}).has(corner):
		_gizmo.global_transform = Transform3D(Basis.IDENTITY, _mb() * (PlaneConfig.part_xf(p) * PlaneConfig.v3(p.props.corners[corner])))
	else:
		_gizmo.global_transform = Transform3D(_rot(p).orthonormalized(), _pos(p))


# ---------------------------------------------------------------- 変える

func _changed() -> void:
	_dirty = true
	_edited = true
	_undo.append(_last)
	if _undo.size() > 60:
		_undo.pop_front()
	_redo.clear()
	_last = JSON.stringify(c)
	_after()
	history_changed.emit()


func _after() -> void:
	_wait = 0.35
	_draw_marks()
	_place_gizmo()


func undo() -> void:
	_step(_undo, _redo)


func redo() -> void:
	_step(_redo, _undo)


func _step(from: Array[String], to: Array[String]) -> void:
	if from.is_empty():
		return
	to.append(_last)
	_last = from.pop_back()
	c = JSON.parse_string(_last)
	_dirty = true
	_edited = true
	_refresh()
	_after()
	history_changed.emit()


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func _process(dt: float) -> void:
	if not active:
		return
	if _live:
		for k: String in _sliders:
			_live.set(k, _sliders[k].value)
		_live.prop_angle = fmod(_live.prop_angle + dt * TAU * 3.0 * _live.spool, TAU)
		if _live.parts:
			_live.parts.update()
		if _live.lights:
			_live.lights.update(dt, _live)
		if _live.extras:
			_live.extras.update(dt, _live)
	if _wait < 0.0:
		return
	_wait -= dt
	if _wait < 0.0:
		_wait = -1.0
		_apply()


func _set_span(v: float) -> void:
	if not _busy and not c.is_empty() and _reach() > 0.001:
		_resize(v / _reach())


func _set_length(v: float) -> void:
	if not _busy and not c.is_empty() and _length() > 0.001:
		_resize(v / _length())


## モデルを機体の向きに置いたときの、機首から尾まで [m]
func _length() -> float:
	if flight._ana == null or flight._ana._tris.is_empty():
		return 0.0
	var m := _mb()
	var k := maxf(m.x.length(), 1.0e-9)
	var key := [flight._ana.get_instance_id(), (m * (1.0 / k)).x.snappedf(1.0e-5), (m * (1.0 / k)).y.snappedf(1.0e-5), (m * (1.0 / k)).z.snappedf(1.0e-5)]
	if key != _len_key:   # 三角形が多いので、向きか縦横の比が変わったときだけ測る
		_len_key = key
		_len_unit = AircraftAnalyzer._bounds(Transform3D(m * (1.0 / k), Vector3.ZERO) * flight._ana._tris).size.z
	return _len_unit * k


## 縦横の比はそのままで k 倍にする。部品と重心はモデルの座標で決めてあるので、一緒に付いてくる
func _resize(k: float) -> void:
	for p: Dictionary in c.get("parts", []):   # ノズルの直径だけは m で決めてある
		var pr := PlaneConfig.props(p)
		if PlaneConfig.num(pr.get("plumeWidth")) > 0.0:
			pr["plumeWidth"] = PlaneConfig.num(pr.plumeWidth) * k
	var t := _xform()
	t["scale"] = PlaneConfig.v3(t.get("scale"), Vector3.ONE) * k
	t["scale"] = {"x": t.scale.x, "y": t.scale.y, "z": t.scale.z}
	_changed()
	_refresh()
	_cam.distance *= k


## 主翼の部品の端から端まで
func _reach() -> float:
	var w := 0.0
	for p: Dictionary in c.parts:
		if p.get("type") == "wing" and PlaneConfig.props(p).get("role", "main") == "main":
			var k := PlaneConfig._corners(p, _mb())
			for q in k.values():
				w = maxf(w, 2.0 * absf(q.x - (_mb() * PlaneConfig.v3(c.get("cg"))).x))
	return w


func _add_part() -> void:
	var type: String = PlaneConfig.TYPES.keys()[_add.selected]
	var p := PlaneConfig.new_part(c, type)
	var inv := _mb().inverse()
	match type:
		"wing":
			var u := 0.1 * _size()
			p["props"] = {"role": "main", "side": "right", "corners": {"rootLeading": PlaneConfig.d3(inv * Vector3(0, 0, -0.5 * u)), "rootTrailing": PlaneConfig.d3(inv * Vector3(0, 0, 0.5 * u)),
				"tipLeading": PlaneConfig.d3(inv * Vector3(3.0 * u, 0, -0.4 * u)), "tipTrailing": PlaneConfig.d3(inv * Vector3(3.0 * u, 0, 0.4 * u))}}
		"control_surface":
			PlaneConfig.set_shape(p, "aileron")
			for w: Dictionary in c.parts:
				if w.type == "wing" and (sel == w.id or not p.props.has("parentWingId")):
					p.props["parentWingId"] = w.id
		"engine":
			p["props"] = {"thrustKgf": 2000, "spinAxis": "z", "noReverse": false, "engineKind": "jet", "engineGroup": 1, "groupMaxSpeedValue": 0, "groupMaxSpeedUnit": "mach"}
		"float":
			var u := 0.1 * _size()
			var f := AircraftSpec.Floater.new()
			f.bow = 3.5 * u
			f.aft = 3.0 * u
			f.beam = 0.9 * u
			f.depth = 0.8 * u
			f.rise = 0.4 * u
			f.rudder = true
			p["props"] = FloatFit.to_props(f)
			p["props"]["proxyInFlight"] = true
			p["position"] = PlaneConfig.d3(PlaneConfig.v3(c.cg) + inv * Vector3(0, -1.5 * u, 0.02 * _size()))
		"landing_gear":
			p["props"] = {"gearPosition": "other", "deployState": 1, "retractedAtZero": true, "joints": [], "struts": []}
			var low := (_mb().inverse() * Vector3(0, -0.1 * _size(), 0))
			p["position"] = PlaneConfig.d3(PlaneConfig.v3(c.cg) + low)
		"light":
			p["props"] = PlaneConfig.light_props("nav_red")
	sel = p.id
	corner = ""
	_changed()
	_refresh()


## モデルの形に合わせて、艇体かフロートを付け直す
func _make_float(boat: bool) -> void:
	var s: AircraftSpec = flight._spec
	if c.is_empty() or s == null or flight.busy or flight._ana == null or s.heli:
		panel._save_status.text = "機体の計算が終わってから押してください" if s == null or flight.busy else "この機体には付けられません"
		return
	c["parts"] = (c.parts as Array).filter(func(p): return p.get("type") != "float")
	var tris: PackedVector3Array = s.model_transform * flight._ana._tris
	var fs := FloatFit.hull(s, tris) if boat else FloatFit.pontoons(s, tris)
	var mi := Transform3D(_mb(), -(_mb() * PlaneConfig.v3(c.get("cg")))).affine_inverse()
	var seen := not boat and not FloatFit._found(s, tris).is_empty()
	for f in fs:
		var p := PlaneConfig.add_float(c, f, mi)
		# モデルに無いフロートは、飛んでいる画面でも形を出す
		p.props["proxyInFlight"] = not seen and not f.hull
		sel = p.id
	if not fs.is_empty():
		sel = c.parts[-fs.size()].id
	corner = ""
	_changed()
	_refresh()
	panel._save_status.text = "胴体の底の形に合わせて艇体を付けました" if boat else ("モデルのフロートに合わせました" if seen else "フロートを 2 本付けました")


func _drop_parts(type: String, name: String) -> void:
	var n: int = c.get("parts", []).size()
	if n == 0:
		return
	if type == "landing_gear" and not c.parts.any(func(p): return p.get("type") == "float"):
		panel._save_status.text = "先に、艇体かフロートを付けてください"
		return
	c["parts"] = (c.parts as Array).filter(func(p): return p.get("type") != type)
	if c.parts.size() == n:
		panel._save_status.text = "%sは付いていません" % name
		return
	sel = "cg"
	_changed()
	_refresh()


## 選んでいる部品を、左右反対の所にもう 1 つ置く
func _mirror() -> void:
	var p := _part()
	if p.is_empty():
		return
	var kids := [p]
	if p.type == "wing":
		for q: Dictionary in c.parts:
			if q.type == "control_surface" and q.props.get("parentWingId", "") == p.id:
				kids.append(q)
	var mb := _mb()
	var x0 := (mb * PlaneConfig.v3(c.get("cg"))).x
	var flip := Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3(2.0 * x0, 0, 0))
	var full := mb.inverse()
	var wid := ""
	for q: Dictionary in kids:
		var nm := String(q.name)
		nm = nm.replace("左", "\u0001").replace("右", "左").replace("\u0001", "右") if nm.contains("左") or nm.contains("右") else nm + "（反対）"
		var n := PlaneConfig.new_part(c, q.type, nm)
		n["props"] = q.props.duplicate(true)
		n["scale"] = q.scale.duplicate()
		n["position"] = PlaneConfig.d3(full * (flip * _pos(q)))
		if q.type == "wing":
			wid = n.id
			n["scale"] = PlaneConfig.d3(Vector3.ONE)
			for k: String in q.props.corners:
				var at := mb * (PlaneConfig.part_xf(q) * PlaneConfig.v3(q.props.corners[k]))
				n.props.corners[k] = PlaneConfig.d3(full * (flip * at) - PlaneConfig.v3(n.position))
			n.props["side"] = {"left": "right", "right": "left"}.get(q.props.get("side", ""), "center")
		else:
			var r := PlaneConfig.v3(q.rotation)
			n["rotation"] = PlaneConfig.d3(Vector3(r.x, -r.y, -r.z))
		if q.type == "control_surface" and wid != "":
			n.props["parentWingId"] = wid
		if q.props.get("gearPosition", "").begins_with("main"):
			n.props["gearPosition"] = "main_left" if q.props.gearPosition == "main_right" else "main_right"
		if q.props.get("kind", "") in ["nav_red", "nav_green"]:
			n["props"] = PlaneConfig.light_props("nav_green" if q.props.kind == "nav_red" else "nav_red")
	_changed()
	_refresh()


func _delete() -> void:
	var p := _part()
	if p.is_empty():
		return
	c.parts.erase(p)
	sel = "cg"
	corner = ""
	_changed()
	_refresh()


# ---------------------------------------------------------------- 欄

func _refresh_all() -> void:
	_busy = true
	_all.mass.value = PlaneConfig.num(c.get("modelWeightKg"), 1000.0)
	_all.v.value = PlaneConfig.num(c.get("modelMaxSpeedValue"), 200.0)
	_all.unit.select(1 if c.get("modelMaxSpeedUnit") == "mach" else 0)
	_all.span.value = _reach()
	_all.len0.value = _length()
	_all.len1.value = _length()
	var t := _xform()
	var r := PlaneConfig.v3(t.get("rotation")) * (180.0 / PI)
	var sc := PlaneConfig.v3(t.get("scale"), Vector3.ONE)
	for i in 3:
		_all["rot%d" % i].value = r[i]
		_all["scl%d" % i].value = sc[i]
	_busy = false
	var mps := PlaneConfig.speed(c)
	_speed_note.text = "約 マッハ %.2f、%s ノット、時速 %s km（海面の音速で換算）。上限はありません" % [mps / 340.0, roundi(mps / 0.514444), roundi(mps * 3.6)]
	if flight._ana:
		var bb := AircraftAnalyzer._bounds(flight._ana._tris)
		var lat := 0
		var mb := _mb()
		for i in 3:
			if absf((mb.orthonormalized() * Vector3.RIGHT)[i]) > 0.0 and absf((mb.orthonormalized().inverse() * Vector3.RIGHT)[i]) > absf((mb.orthonormalized().inverse() * Vector3.RIGHT)[lat]):
				lat = i
		var z := bb.size * sc.abs()
		_size_note.text = "モデルの寸法 X %.2f / Y %.2f / Z %.2f m（左右は %s 軸）" % [z.x, z.y, z.z, "XYZ"[lat]]
	_refresh_fleet()


## エンジンのグループごとの合計
func _refresh_fleet() -> void:
	for k in _fleet.get_children():
		k.queue_free()
	var kg := maxf(PlaneConfig.num(c.get("modelWeightKg"), 1000.0), 1.0)
	var sum := {}
	for p: Dictionary in _engines(""):
		var k: Variant = "上向き" if p.props.get("spinAxis", "z") == "y" else int(PlaneConfig.num(p.props.get("engineGroup"), 1.0))
		sum[k] = sum.get(k, 0.0) + PlaneConfig.num(p.props.get("thrustKgf"))
	if sum.is_empty():
		_note(_fleet, "エンジンの部品がありません。形から見つけたエンジンで飛びます")
		return
	for k in sum:
		_note(_fleet, "%s: 推力 %s kgf（重さの %.2f 倍）" % ["グループ %d" % k if k is int else "上向きのエンジン", roundi(sum[k]), sum[k] / kg])
	_btn(_fleet, "設定の最高速に合う推力にする", _fit_thrust)
	for it in [["前向きの推力を", "z"], ["上向きの推力を", "y"]]:
		if _engines(it[1]).is_empty():
			continue
		var row := HFlowContainer.new()
		_fleet.add_child(row)
		var l := Label.new()
		l.text = it[0]
		row.add_child(l)
		for m in [0.5, 0.9, 1.1, 2.0]:
			_btn(row, "×%s" % m, func():
				for p: Dictionary in _engines(it[1]):
					p.props["thrustKgf"] = maxf(roundf(PlaneConfig.num(p.props.get("thrustKgf")) * m), 1.0)
				_changed()
				_refresh_all()
				_show_fields())


## グループの最高速は、同じグループの前向きのエンジン全部に入れる
func _set_group(pr: Dictionary, key: String, v: Variant) -> void:
	pr[key] = v
	if pr.get("spinAxis", "z") != "z":
		return
	for p: Dictionary in PlaneConfig.thrust_groups(c).get(clampi(roundi(PlaneConfig.num(pr.get("engineGroup"), 1.0)), 1, 4), {"list": []}).list:
		for k in ["groupMaxSpeedValue", "groupMaxSpeedUnit"]:
			p.props[k] = pr.get(k, 0 if k == "groupMaxSpeedValue" else "mach")


func _engines(axis: String) -> Array:
	return (c.get("parts", []) as Array).filter(func(p): return p.get("type") == "engine" and (axis == "" or PlaneConfig.props(p).get("spinAxis", "z") == axis))


## 形と重さから自動で決めたときの推力に、グループごとに合わせる。対になるエンジンは同じ推力になる
func _fit_thrust() -> void:
	if flight.busy or flight._ana == null or flight._spec == null:
		return
	var by := PlaneConfig.thrust_groups(c)
	var bare: Dictionary = c.duplicate(true)
	bare["parts"] = bare.parts.filter(func(p): return p.type != "engine")
	var ana := flight._ana
	var out := {}
	flight.busy = true
	_show_perf()
	var id := WorkerThreadPool.add_task(func():
		for g: int in by:
			var b := bare.duplicate(true)
			b["modelMaxSpeedValue"] = by[g].v / 0.514444
			b["modelMaxSpeedUnit"] = "kt"
			out[g] = PlaneConfig.auto_thrust(b, ana, by[g].kind))
	while not WorkerThreadPool.is_task_completed(id):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	flight.busy = false
	for g: int in out:
		if out[g] > 0.0:
			PlaneConfig.share_thrust(c, by[g].list, out[g])
	_changed()
	_refresh_all()
	_show_fields()


func _refresh() -> void:
	if _shown:
		_shown.queue_free()
		_shown = null
	_marks.visible = not c.is_empty()
	if c.is_empty():
		_gizmo.visible = false
		var r := AircraftBuilder.build(flight.type if flight.type != "" else "light")
		_shown = r[0]
		_world.add_child(_shown)
		_cam.target.position = Vector3.ZERO
		_perf.text = r[1].describe()
		_drop_live()
		return
	_refresh_all()
	for k in _list.get_children():
		k.queue_free()
	var rows := [["cg", "重心", "cg"]]
	for t: String in PlaneConfig.TYPES:
		for p: Dictionary in c.parts:
			if p.get("type") == t:
				rows.append([p.get("id", ""), String(p.get("name", PlaneConfig.TYPES[t])), t])
	for r in rows:
		Glyphs.can_show(r[1])
		var b := _btn(_list, r[1], select.bind(r[0]))
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_color", (COLORS[r[2]] as Color).lightened(0.25))
		b.custom_minimum_size.y = 34
		b.set_meta("id", r[0])
	if is_instance_valid(flight._model):
		_shown = flight._model.duplicate()
		_shown.transform = Transform3D(_mb(), Vector3.ZERO) * Transform3D(Basis.IDENTITY, PlaneConfig.v3(c.get("modelMeshOffset")))
		_world.add_child(_shown)
		_cam.target.position = _mb() * PlaneConfig.v3(c.get("cg"))
	select(sel)
	_show_perf()


func select(id: String) -> void:
	if id != sel:
		corner = ""
	sel = id
	for b in _list.get_children():
		b.modulate = Color(1, 1, 1) if b.get_meta("id", "") == sel else Color(0.75, 0.75, 0.75)
		b.flat = b.get_meta("id", "") != sel
	_gizmo.visible = _live == null
	_place_gizmo()
	_draw_marks()
	_show_fields()


## 「動く所」のページを開いている間だけ、動かせる機体を代わりに出す
func _show_live() -> void:
	var on := active and not c.is_empty() and flight._spec != null and panel.tabs.get_current_tab_control() == _bone_page
	if not on:
		_drop_live()
		return
	if _live and _live_spec == flight._spec:
		return
	_drop_live()
	_live_spec = flight._spec
	var r := flight._build()
	if r.is_empty():
		return
	_live = Airplane.new(r[1])
	_live.remove_from_group("radar_target")
	_live.process_mode = Node.PROCESS_MODE_DISABLED
	_live.position = _mb() * PlaneConfig.v3(c.get("cg"))
	_world.add_child(_live)
	_live.set_visual(r[0])
	if _shown:
		_shown.visible = false
	_gizmo.visible = false
	_marks.visible = false
	_show_bones()


func _drop_live() -> void:
	if _live:
		_live.queue_free()
		_live = null
	_live_spec = null
	if _shown:
		_shown.visible = true
	_marks.visible = not c.is_empty()
	_gizmo.visible = _marks.visible


## モデルのボーンのうち、舵や脚だと分かったもの
func _show_bones() -> void:
	for k in _bones.get_children():
		k.queue_free()
	var seen := {}
	for p: Dictionary in _live.parts.parts:
		if p.has("sk") and p.kind != "prop":
			seen[p.key] = p.kind
	if seen.is_empty():
		_note(_bones, "このモデルには、舵や脚だと分かるボーンがありません。補助翼・昇降舵・方向舵・フラップ・脚（aileron, elevator, rudder, flap, gear）と名付けると動きます")
		return
	_note(_bones, "ふだんは形から決めます。変な向きに動くときだけ軸を選んでください。脚は回す角度も決められます")
	var g := _grid(_bones)
	for id: String in seen:
		Glyphs.can_show(id)
		var gear: bool = seen[id] == "gear"
		var key := "modelGearBones" if gear else "modelBoneAxisOverrides"
		if not c.get(key) is Dictionary:
			c[key] = {}
		var set: Dictionary = c[key]
		var b := PlaneParts.setting_key(set, id)
		var cur := ""
		if set.has(b):
			cur = String(set[b].get("axis", "")) if set[b] is Dictionary else String(set[b])
		var items := {"": "自動", "x": "X 軸", "y": "Y 軸", "z": "Z 軸", "off": "回さない"}
		var deg := PlaneConfig.num(set[b].get("deg"), 90.0) if gear and set.get(b) is Dictionary else 90.0
		_pick(g, id if gear else "%s（%s）" % [id, {"elevator": "昇降舵", "aileron": "補助翼", "rudder": "方向舵", "flap": "フラップ", "spoiler": "スポイラー"}.get(seen[id], "")], items, cur, func(k):
			if k == "":
				set.erase(b)
			else:
				set[b] = {"axis": k, "deg": deg} if gear else k)
		if gear and cur in ["x", "y", "z"]:
			_num_field(g, "　しまう角度 °", deg, -360.0, 360.0, 1.0, func(x): set[b]["deg"] = x)


func _show_perf() -> void:
	if flight.type != "":
		return
	if not flight.busy:
		_show_live()
	_perf.text = "計算しています…" if flight.busy else (flight._spec.describe() if flight._spec else "主翼がないので飛べません。「部品」のページで「翼」を足してください")


func _num_field(g: GridContainer, label: String, v: float, lo: float, hi: float, step: float, f: Callable) -> void:
	var s := panel._spin(g, label, lo, hi, step)
	s.set_value_no_signal(v)
	s.value_changed.connect(func(x):
		if not _busy:
			f.call(x)
			_changed())


func _pick(g: GridContainer, label: String, items: Dictionary, cur: String, f: Callable) -> void:
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 14)
	g.add_child(l)
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.custom_minimum_size = Vector2(120, 36)
	o.clip_text = true
	for k: String in items:
		o.add_item(items[k])
		if k == cur:
			o.select(o.item_count - 1)
	o.item_selected.connect(func(i):
		f.call(items.keys()[i])
		_changed()
		_refresh())
	g.add_child(o)


func _show_fields() -> void:
	for k in _fields.get_children():
		k.queue_free()
	var g := _grid(_fields)
	var mb := _mb()
	var inv := mb.inverse()
	var p := _part()
	if sel == "cg" or p.is_empty():
		_title.text = "重心"
		var at := mb * PlaneConfig.v3(c.get("cg"))
		for i in 3:
			_num_field(g, ["左右 m（右＋）", "上下 m（上＋）", "前後 m（後ろ＋）"][i], at[i], -500.0, 500.0, 0.01, func(x):
				var q := mb * PlaneConfig.v3(c.get("cg"))
				q[i] = x
				c["cg"] = PlaneConfig.d3(inv * q))
		var done := func(ok: bool, why: String):
			if not ok:
				_msg.text = why
				panel._save_status.text = why
				return
			_changed()
			_refresh_all()
			_show_fields()
		_btn(_fields, "重心を自動で（揚力の中心の少し前）", func():
			if flight._spec and not flight.busy:
				PlaneConfig.auto_cg(c, flight._spec)
				done.call(true, ""))
		_btn(_fields, "主翼から決める", func(): done.call(PlaneConfig.cg_from_wings(c), "主翼の部品がありません"))
		_btn(_fields, "主翼と推力線から決める", func(): done.call(PlaneConfig.cg_from_wings(c, true), "主翼か、前向きのエンジンの部品がありません"))
		_btn(_fields, "空力のつり合いを整える（重心とエンジンの傾き）", func():
			if flight._spec and not flight.busy:
				PlaneConfig.balance(c, flight._spec)
				done.call(true, ""))
		if not _engines("y").is_empty():
			_btn(_fields, "ローター・上向きのエンジンの真下へ", func(): done.call(PlaneConfig.cg_from_lift(c), ""))
		if flight._spec and not flight.busy:
			_note(_fields, "今の重心は、つり合いの中心より平均の翼弦の %.0f%% %s（前へ 5〜20%% がふつう）" % [absf(flight._spec.margin) * 100.0, "前" if flight._spec.margin >= 0.0 else "後ろ"])
		return
	var pr := PlaneConfig.props(p)
	_title.text = PlaneConfig.TYPES.get(p.type, "部品")
	var nm := LineEdit.new()
	nm.text = String(p.get("name", ""))
	nm.custom_minimum_size.y = 36
	nm.text_changed.connect(func(t):
		p["name"] = t
		for b in _list.get_children():
			if b.get_meta("id", "") == sel:
				b.text = t
		_dirty = true)
	if OS.has_feature("web"):
		panel._web_number_input(nm, "名前")
	_fields.add_child(nm)
	_fields.move_child(nm, 0)
	if p.type != "control_surface":
		var cg := mb * PlaneConfig.v3(c.get("cg"))
		var at := _pos(p) - cg
		for i in 3:
			_num_field(g, ["重心から右 m", "重心から上 m", "重心から後ろ m"][i], at[i], -500.0, 500.0, 0.01, func(x):
				var q := _pos(p)
				q[i] = x + cg[i]
				p["position"] = PlaneConfig.d3(inv * q))
		if p.type != "float":
			_rot_fields(g, p)
		for i in (3 if p.type != "float" else 0):
			_num_field(g, ["大きさ X 倍", "大きさ Y 倍", "大きさ Z 倍"][i], PlaneConfig.v3(p.get("scale"), Vector3.ONE)[i], 0.001, 1000.0, 0.001, func(x):
				var q := PlaneConfig.v3(p.get("scale"), Vector3.ONE)
				q[i] = x
				p["scale"] = PlaneConfig.d3(q))
	match String(p.type):
		"wing":
			_pick(g, "左右", {"left": "左", "right": "右", "center": "中央"}, String(pr.get("side", "center")), func(k): pr["side"] = k)
			_pick(g, "役目", PlaneConfig.ROLES, String(pr.get("role", "main")), func(k): pr["role"] = k)
			var pts := {}
			for k: String in POINTS:
				if k == "" or pr.get("corners", {}).has(k):
					pts[k] = POINTS[k]
			_pick(g, "動かす所", pts, corner, func(k): corner = k)
			var has: bool = pr.get("corners", {}).has("kinkLeading")
			var lp := PlaneConfig.lift_point(p, mb)
			var at: Vector3 = lp[0] - mb * PlaneConfig.v3(c.get("cg"))
			_note(_fields, "面積 %.1f m²。揚力のかかる点は、重心から右 %.2f・上 %.2f・後ろ %.2f m" % [lp[1], at.x, at.y, at.z])
			_btn(_fields, "この翼に舵を足す", func():
				var kind: String = {"vtail": "rudder", "htail": "elevator"}.get(pr.get("role", "main"), "aileron")
				var q := PlaneConfig.new_part(c, "control_surface", "%s %s" % [PlaneConfig.CONTROLS[kind], p.name])
				PlaneConfig.set_shape(q, kind)
				q.props["parentWingId"] = p.id
				q["position"] = p.position.duplicate()
				sel = q.id
				_changed()
				_refresh())
			_btn(_fields, "翼の途中の折れ目をなくす" if has else "翼の途中に折れ目を付ける", func():
				if has:
					pr.corners.erase("kinkLeading")
					pr.corners.erase("kinkTrailing")
				else:
					for e in ["Leading", "Trailing"]:
						pr.corners["kink" + e] = PlaneConfig.d3(PlaneConfig.v3(pr.corners["root" + e]).lerp(PlaneConfig.v3(pr.corners["tip" + e]), 0.4))
				corner = ""
				_changed()
				_refresh())
		"control_surface":
			_pick(g, "種類", PlaneConfig.CONTROLS, String(pr.get("kind", "aileron")), func(k): PlaneConfig.set_shape(p, k))
			var ws := {}
			for w: Dictionary in c.parts:
				if w.type == "wing":
					ws[w.id] = String(w.get("name", w.id))
			_pick(g, "付ける翼", ws, String(pr.get("parentWingId", "")) if pr.get("parentWingId") else "", func(k): pr["parentWingId"] = k)
			var sh := PlaneConfig.shape_of(pr)
			for i in 3:
				_num_field(g, ["始まり %（付け根 0）", "終わり %（先 100）", "翼弦の %"][i], sh[i] * 100.0, 0.0, 100.0, 1.0, func(x):
					var a := PlaneConfig.shape_of(pr)
					a[i] = x / 100.0
					pr["spanFrom"] = a[0]
					pr["spanTo"] = a[1]
					pr["chordFrac"] = a[2])
			_num_field(g, "上へ °", PlaneConfig.num(pr.get("minDeg"), -20.0), -90.0, 0.0, 1.0, func(x): pr["minDeg"] = x)
			_num_field(g, "下へ °", PlaneConfig.num(pr.get("maxDeg"), 20.0), 0.0, 90.0, 1.0, func(x): pr["maxDeg"] = x)
			_btn(_fields, "この種類の標準の大きさにする", func():
				PlaneConfig.set_shape(p, String(pr.get("kind", "aileron")))
				_changed()
				_show_fields())
		"engine":
			_pick(g, "種類", PlaneConfig.ENGINES, String(pr.get("engineKind", "prop")), func(k):
				pr["engineKind"] = k
				if k == "rotor":
					pr["spinAxis"] = "y")
			if pr.get("engineKind") == "rotor":
				_num_field(g, "ローターの直径 m", PlaneConfig.num(pr.get("rotorDiameter")), 0.0, 200.0, 0.1, func(x): pr["rotorDiameter"] = x)
			_num_field(g, "ノズルの直径 m（0 で自動）", PlaneConfig.num(pr.get("plumeWidth")), 0.0, 100.0, 0.01, func(x): pr["plumeWidth"] = x)
			if pr.get("engineKind", "prop") in ["rocket", "jet_ab"]:
				_num_field(g, "炎の長さ 倍", PlaneConfig.num(pr.get("plumeLength"), 1.0), 0.0, 100.0, 0.1, func(x): pr["plumeLength"] = x)
			_num_field(g, "推力 kgf", PlaneConfig.num(pr.get("thrustKgf"), 2000.0), 0.0, 50000000.0, 1.0, func(x): pr["thrustKgf"] = x)
			_pick(g, "推す向き", {"z": "前へ", "y": "上へ", "x": "横へ"}, String(pr.get("spinAxis", "z")), func(k): pr["spinAxis"] = k)
			_pick(g, "グループ", {"1": "1", "2": "2", "3": "3", "4": "4"}, str(int(PlaneConfig.num(pr.get("engineGroup"), 1.0))), func(k): pr["engineGroup"] = k.to_int())
			_num_field(g, "グループの最高速", PlaneConfig.num(pr.get("groupMaxSpeedValue")), 0.0, 100000.0, 0.01, func(x): _set_group(pr, "groupMaxSpeedValue", x))
			_pick(g, "その単位", {"mach": "マッハ", "kt": "ノット"}, String(pr.get("groupMaxSpeedUnit", "mach")), func(k): _set_group(pr, "groupMaxSpeedUnit", k))
			_check("逆噴射できる", pr.get("noReverse", false) != true, func(on): pr["noReverse"] = not on)
			if pr.get("spinAxis", "z") == "y":
				_note(_fields, "上向きのエンジンは、推力の合計が重さより大きければ垂直に離着陸できます（X/Z で出力、J でホバリング）")
				_btn(_fields, "推力を、浮き上がれる大きさにする（合計で重さの 1.4 倍）", func():
					var ups := (c.parts as Array).filter(func(o): return o.type == "engine" and o.props.get("spinAxis", "z") == "y")
					for o: Dictionary in ups:
						o.props["thrustKgf"] = ceilf(PlaneConfig.num(c.get("modelWeightKg"), 1000.0) * 1.4 / ups.size())
					_changed()
					_show_fields())
		"landing_gear":
			_pick(g, "場所", PlaneConfig.GEARS, String(pr.get("gearPosition", "other")), func(k): pr["gearPosition"] = k)
			_gear_fields(pr)
			_btn(_fields, "地面へ届く長さにする", _reach_ground.bind(p))
			_check("しまった形で見る", _gear_up, func(on):
				_gear_up = on
				_sliders.gear_pos.set_value_no_signal(0.0 if on else 1.0), false)
		"float":
			_pick(g, "種類", PlaneConfig.FLOATS, String(pr.get("kind", "float")), func(k): pr["kind"] = k)
			for it in [["段から前の長さ m", "bow", 0.1, 100.0], ["段から後ろの長さ m", "aft", 0.1, 100.0], ["幅 m", "beam", 0.1, 20.0], ["高さ m", "depth", 0.1, 20.0], ["船首の反り上がり m", "rise", 0.0, 20.0],
					["底の V の角度 °", "deadriseDeg", 3.0, 45.0], ["段の後ろの上がり °", "afterDeg", 2.0, 15.0]]:
				_num_field(g, it[0], PlaneConfig.num(pr.get(it[1])), it[2], it[3], 0.01, func(x): pr[it[1]] = x)
			_check("水上舵（ペダルで水の上を曲がる）", pr.get("rudder", true) != false, func(on): pr["rudder"] = on)
			_note(_fields, "丸い点が段（底のいちばん低い所）です。重心のすぐ後ろ、真下あたりに置くと、滑走が安定して水から離れやすくなります")
			if flight._spec and not flight._spec.floats.is_empty() and not flight.busy:
				_note(_fields, "全部沈めたときの浮力は、重さの %.1f 倍です（1.8 倍くらいあると安心）" % flight._spec.float_ratio())
		"light":
			var ls := {}
			for k: String in PlaneConfig.LIGHTS:
				ls[k] = PlaneConfig.LIGHTS[k][0]
			_pick(g, "種類", ls, String(pr.get("kind", "nav_red")), func(k): p["props"] = PlaneConfig.light_props(k))
			_pick(g, "光り方", {"steady": "つきっぱなし", "pulse": "ゆっくり点滅", "strobe": "ぱっと光る"}, String(pr.get("blink", "steady")), func(k): pr["blink"] = k)
			if pr.get("kind") == "landing":
				for it in [["下向き °", "beamDownDeg", 11.0, 90.0], ["広がり °", "beamSpreadDeg", 9.0, 60.0], ["届く距離 m", "beamRangeM", 600.0, 5000.0]]:
					_num_field(g, it[0], PlaneConfig.num(pr.get(it[1]), it[2]), 0.0, it[3], 1.0, func(x): pr[it[1]] = x)


	if p.type in ["wing", "control_surface", "engine", "landing_gear", "float"]:
		_check("飛んでいる画面でも仮の形を出す", pr.get("proxyInFlight", false) == true, func(on): pr["proxyInFlight"] = on)


## 脚を、モデルのいちばん低い所 (ふつうはタイヤの下) まで届かせる
func _reach_ground(p: Dictionary) -> void:
	if flight._ana == null:
		return
	var mb := _mb()
	var low := INF
	var off := PlaneConfig.v3(c.get("modelMeshOffset"))
	for v in flight._ana._tris:
		low = minf(low, (mb * (v + off)).y)
	var pr := PlaneConfig.props(p)
	var tip := func() -> float: return (Transform3D(mb, Vector3.ZERO) * PlaneConfig.part_xf(p) * PlaneConfig.gear_tip(pr)).y
	if pr.get("struts", []).is_empty():
		var q := _pos(p)
		q.y += low - float(tip.call())
		p["position"] = PlaneConfig.d3(mb.inverse() * q)
	else:
		var s: Dictionary = pr.struts[-1]
		var full: bool = pr.get("retractedAtZero", true) != false
		var key := "maxLength" if full else "minLength"
		var was: Variant = s.get(key)
		var top := 4.0 * _size() / maxf(mb.get_scale().y, 1.0e-6)
		var a := 0.0
		var b := top
		for i in 40:
			s[key] = (a + b) * 0.5
			if float(tip.call()) > low:
				a = s[key]
			else:
				b = s[key]
		if b >= top * 0.999 or a <= top * 1.0e-6:
			s[key] = was
			panel._save_status.text = "この脚は下を向いていないので、長さでは地面に届きません"
			return
		s[key] = snappedf(s[key], 0.001)
		if PlaneConfig.num(s.get("minLength")) > PlaneConfig.num(s.get("maxLength")):
			s["minLength"] = s["maxLength"]
	_changed()
	_show_fields()


func _rot_fields(g: GridContainer, p: Dictionary) -> void:
	var r := PlaneConfig.v3(p.get("rotation"))
	for i in 3:
		_num_field(g, ["上向き °", "左右の向き °", "ひねり °"][i], r[i], -180.0, 180.0, 0.1, func(x):
			var q := PlaneConfig.v3(p.get("rotation"))
			q[i] = x
			p["rotation"] = PlaneConfig.d3(q))


func _check(t: String, on: bool, f: Callable, edit := true) -> void:
	var b := CheckBox.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.button_pressed = on
	b.toggled.connect(func(v):
		f.call(v)
		if edit:
			_changed()
		else:
			_draw_marks())
	_fields.add_child(b)


## 脚の関節 (角度) と、伸び縮みする柱
func _gear_fields(pr: Dictionary) -> void:
	for k in ["joints", "struts"]:
		if not pr.get(k) is Array:
			pr[k] = []
	_check("レバーで入れたとき、関節は小さい方の角度", pr.get("retractedAtZero", true) != false, func(on): pr["retractedAtZero"] = on)
	var g := _grid(_fields)
	for i in pr.joints.size():
		var j: Dictionary = pr.joints[i]
		_pick(g, "関節 %d の軸" % (i + 1), {"x": "左右の軸", "y": "上下の軸", "z": "前後の軸"}, String(j.get("axis", "x")), func(k): j["axis"] = k)
		_num_field(g, "小さい方 °", PlaneConfig.num(j.get("minDeg")), -180.0, 180.0, 1.0, func(x): j["minDeg"] = x)
		_num_field(g, "大きい方 °", PlaneConfig.num(j.get("maxDeg")), -180.0, 180.0, 1.0, func(x): j["maxDeg"] = x)
	for i in pr.struts.size():
		var j: Dictionary = pr.struts[i]
		_num_field(g, "柱 %d 最短" % (i + 1), PlaneConfig.num(j.get("minLength")), 0.0, 1000.0, 0.01, func(x): j["minLength"] = x)
		_num_field(g, "柱 %d 最長" % (i + 1), PlaneConfig.num(j.get("maxLength")), 0.0, 1000.0, 0.01, func(x): j["maxLength"] = x)
	var row := HFlowContainer.new()
	_fields.add_child(row)
	var redo_fields := func():
		_changed()
		_show_fields()
	_btn(row, "関節を足す", func():
		pr.joints.append({"axis": "x", "minDeg": -90, "maxDeg": 0})
		redo_fields.call())
	_btn(row, "柱を足す", func():
		var ln := snappedf(0.05 * _size() / maxf(_mb().get_scale().y, 1.0e-6), 0.001)
		pr.struts.append({"axis": "y", "minLength": ln, "maxLength": ln})
		redo_fields.call())
	if not pr.joints.is_empty() or not pr.struts.is_empty():
		_btn(row, "最後の節を消す", func():
			if pr.struts.size() >= pr.joints.size():
				pr.struts.pop_back()
			else:
				pr.joints.pop_back()
			redo_fields.call())


# ---------------------------------------------------------------- 3D の印

func _at(p: Dictionary) -> Vector3:
	if p.type == "control_surface":
		var q := PlaneConfig.control_quad(c, p, _mb())
		return (q[0] + q[1] + q[2] + q[3]) * 0.25 if not q.is_empty() else _pos(p)
	if p.type == "wing":
		var w := PlaneConfig._corners(p, _mb())
		return (w.rootLeading + w.rootTrailing + w.tipLeading + w.tipTrailing) * 0.25
	return _pos(p)


func _draw_marks() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := 0.009 * _size()
	var quad := func(q: Array, col: Color) -> void:
		for i in [0, 1, 2, 0, 2, 3]:
			st.set_color(col)
			st.add_vertex(q[i])
	var bar := func(a: Vector3, b: Vector3, w: float, col: Color) -> void:
		var d := (b - a).normalized()
		var x := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized() * w
		var y := d.cross(x).normalized() * w
		quad.call([a - x, a + x, b + x, b - x], col)
		quad.call([a - y, a + y, b + y, b - y], col)
	var ball := func(o: Vector3, w: float, col: Color) -> void:
		for ax in [[Vector3.RIGHT, Vector3.UP], [Vector3.UP, Vector3.BACK], [Vector3.BACK, Vector3.RIGHT]]:
			for i in 12:
				for t in [Vector2.ZERO, Vector2.from_angle(TAU * i / 12.0), Vector2.from_angle(TAU * (i + 1) / 12.0)]:
					st.set_color(col)
					st.add_vertex(o + (ax[0] * t.x + ax[1] * t.y) * w)
	for p: Dictionary in c.get("parts", []):
		var on: bool = p.id == sel
		var col: Color = COLORS.get(p.type, Color.WHITE)
		col.a = 0.75 if on else 0.32
		var o := _pos(p)
		match String(p.type):
			"wing":
				var w := PlaneConfig._corners(p, _mb())
				if w.has("kinkLeading") and w.has("kinkTrailing"):
					quad.call([w.rootLeading, w.kinkLeading, w.kinkTrailing, w.rootTrailing], col)
					quad.call([w.kinkLeading, w.tipLeading, w.tipTrailing, w.kinkTrailing], col)
				else:
					quad.call([w.rootLeading, w.tipLeading, w.tipTrailing, w.rootTrailing], col)
				if on:
					for k: String in w:
						ball.call(w[k], r * (1.3 if k == corner else 0.7), Color(1.0, 0.7, 0.0, 0.95))
			"control_surface":
				var q := PlaneConfig.control_quad(c, p, _mb())
				if not q.is_empty():
					quad.call(q, col)
			"engine":
				var d: Vector3 = {"y": Vector3.UP, "x": Vector3.RIGHT}.get(p.props.get("spinAxis", "z"), Vector3.FORWARD)
				d = _rot(p) * d
				bar.call(o - d * r * 3.0, o + d * r * 6.0, r * 0.7, col)
				ball.call(o + d * r * 6.0, r * 1.2, col)
			"landing_gear":
				var tip: Vector3 = Transform3D(_mb(), Vector3.ZERO) * PlaneConfig.part_xf(p) * PlaneConfig.gear_tip(p.props, not _gear_up)
				bar.call(o, tip, r * 0.5, col)
				ball.call(tip, r * 1.6, col)
			"float":
				PlaneFloats.draw(st, FloatFit.from_props(p.props, o), col, col)
				ball.call(o, r * 1.2, Color(col, 0.95))
			"viewpoint":
				var d := _rot(p) * Vector3.FORWARD
				ball.call(o, r, col)
				bar.call(o, o + d * r * 6.0, r * 0.4, col)
			_:
				ball.call(o, r, Color(Color.from_string(String(p.props.get("color", "#ffffff")), Color.WHITE), 0.95 if on else 0.6))
	ball.call(_mb() * PlaneConfig.v3(c.get("cg")), r * 1.8, Color(COLORS.cg, 0.95 if sel == "cg" else 0.6))
	_marks.mesh = st.commit()


## 3D で押して選べる点 [id, 位置]
func _spots() -> Array:
	var rows := [["cg", _mb() * PlaneConfig.v3(c.get("cg"))]]
	for p: Dictionary in c.parts:
		rows.append([p.id, _at(p)])
	return rows


## その点を調整するページ
func _tab_of(_id: String) -> String:
	return part_tab


## 3D の部品を押して選ぶ (動かさずに離したとき)
func _input(e: InputEvent) -> void:
	if not active or c.is_empty():
		return
	var down := false
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.device != InputEvent.DEVICE_ID_EMULATION:
		down = e.pressed
	elif e is InputEventScreenTouch and e.index == 0:
		down = e.pressed
	else:
		return
	if down:
		_press = e.position
		return
	var moved := _press.distance_to(e.position)
	_press = Vector2.INF
	var r := _svc.get_global_rect()
	if moved > 9.0 or not r.has_point(e.position) or _views.get_global_rect().has_point(e.position) and e.position.y < _views.global_position.y + 50.0 or Gizmo3D.dragging_any:
		return
	var q: Vector2 = (e.position - r.position) * Vector2(_vp.size) / r.size
	if _gizmo.visible and _gizmo.pick(_cam, q) >= 0:
		return
	var best := 46.0
	var id := ""
	for it in _spots():
		if _cam.is_position_behind(it[1]):
			continue
		var d := _cam.unproject_position(it[1]).distance_to(q)
		if d < best:
			best = d
			id = it[0]
	if id != "":
		select(id)
		for i in panel.tabs.get_tab_count():
			if panel.tabs.get_tab_title(i) == _tab_of(id):
				panel.tabs.current_tab = i
