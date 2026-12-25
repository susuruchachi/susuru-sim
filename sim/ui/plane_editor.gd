class_name PlaneEditor
extends CanvasLayer
## 飛行機の部品の設定画面 (翼・舵・エンジン・脚・灯り・操縦席の目・重心)。前に作ったフライトシムの Builder に当たる。
## 開いている間はシミュレーターを止め、灰色の背景に機体と部品の形だけを出す。
## 部品は一覧か 3D の点を押して選び、矢印・輪 (Gizmo3D) か数字で直す。直すたびに性能を計算し直す (Flight.edit_build)。

signal closed

const COLORS := {"wing": Color("3fa9ff"), "control_surface": Color("4fd18b"), "engine": Color("ff9f40"), "landing_gear": Color("d8dce2"),
	"light": Color("e0e0ff"), "viewpoint": Color("ffd84f"), "cg": Color("ff5577")}
const POINTS := {"": "翼ごと動かす", "rootLeading": "付け根・前の角", "rootTrailing": "付け根・後ろの角", "tipLeading": "先・前の角", "tipTrailing": "先・後ろの角",
	"kinkLeading": "折れ目・前の角", "kinkTrailing": "折れ目・後ろの角"}

var flight: Flight
var panel: ModelPanel
var c := {}                 # 部品の設定 (PlaneConfig の形)
var sel := "cg"             # 選んでいる部品の id ("cg" = 重心)
var corner := ""            # 翼の角を動かすとき
var _bar: HFlowContainer
var _side: PanelContainer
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
var _name: LineEdit
var _add: OptionButton
var _busy := false          # 欄に値を入れている間
var _undo: Array[String] = []
var _redo: Array[String] = []
var _last := ""
var _wait := -1.0
var _press := Vector2.INF
var _dirty := false
var _edited := false       # 開いてから直したか


func _init(f: Flight, p: ModelPanel) -> void:
	flight = f
	panel = p
	layer = 21
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var bg := ColorRect.new()
	bg.color = Color(0.2, 0.2, 0.2)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	_svc = SubViewportContainer.new()
	_svc.stretch = true
	_svc.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(_svc)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.msaa_3d = Viewport.MSAA_2X
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_svc.add_child(_vp)
	_make_world()
	_bar = HFlowContainer.new()
	root.add_child(_bar)
	_btn(_bar, "◀ 戻る", close)
	for v in [["斜め", Vector2(0.6, -0.35)], ["横", Vector2(PI * 0.5, 0.0)], ["前", Vector2(PI, 0.0)], ["上", Vector2(0.0, -PI * 0.5)]]:
		_btn(_bar, v[0], func(): _cam.yaw = v[1].x; _cam.pitch = v[1].y; _cam.ortho = v[0] != "斜め")
	_btn(_bar, "← 元に戻す", undo)
	_btn(_bar, "→ やり直し", redo)
	var grp := ButtonGroup.new()
	for mv in [["移動", "move"], ["回転", "rotate"]]:
		var b := _btn(_bar, mv[0], func(): Gizmo3D.edit_mode = mv[1])
		b.toggle_mode = true
		b.button_group = grp
		b.button_pressed = mv[1] == "move"
	_side = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.02, 0.06, 0.1, 0.92)
	sb.border_color = Color(0.6, 0.85, 1.0, 0.6)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	_side.add_theme_stylebox_override("panel", sb)
	root.add_child(_side)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_side.add_child(sc)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 7)
	sc.add_child(vb)
	var nr := HBoxContainer.new()
	vb.add_child(nr)
	_name = LineEdit.new()
	_name.placeholder_text = "名前"
	_name.custom_minimum_size.y = 40
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nr.add_child(_name)
	if OS.has_feature("web"):
		panel._web_number_input(_name, "名前")
	_btn(nr, "保存", _save)
	var g := _grid(vb)
	_all["mass"] = panel._spin(g, "重さ kg", 50.0, 5000000.0, 1.0)
	_all["span"] = panel._spin(g, "翼幅 m", 0.5, 300.0, 0.01)
	_all["v"] = panel._spin(g, "最高速", 1.0, 100000.0, 0.01)
	_all["v"].allow_greater = true
	var u := OptionButton.new()
	u.focus_mode = Control.FOCUS_NONE
	u.custom_minimum_size.y = 36
	for t in ["ノット", "マッハ"]:
		u.add_item(t)
	var ul := Label.new()
	ul.text = "単位"
	g.add_child(ul)
	g.add_child(u)
	_all["unit"] = u
	_all.mass.value_changed.connect(func(v): _set_all("modelWeightKg", v))
	_all.v.value_changed.connect(func(v): _set_all("modelMaxSpeedValue", v))
	u.item_selected.connect(func(i):
		if not _busy:
			var mps := PlaneConfig.speed(c)
			c["modelMaxSpeedUnit"] = ["kt", "mach"][i]
			c["modelMaxSpeedValue"] = snappedf(mps / (340.0 if i == 1 else 0.514444), 0.01)
			_changed())
	_all.span.value_changed.connect(_set_span)
	_head(vb, "部品（押して選ぶ。3D の点を押しても選べます）")
	_list = HFlowContainer.new()
	vb.add_child(_list)
	var ar := HFlowContainer.new()
	vb.add_child(ar)
	_add = OptionButton.new()
	_add.focus_mode = Control.FOCUS_NONE
	_add.custom_minimum_size.y = 40
	for k: String in PlaneConfig.TYPES:
		_add.add_item(PlaneConfig.TYPES[k])
	ar.add_child(_add)
	_btn(ar, "足す", _add_part)
	_btn(ar, "左右反対に写す", _mirror)
	_btn(ar, "削除", _delete)
	_title = _head(vb, "")
	_fields = VBoxContainer.new()
	vb.add_child(_fields)
	_head(vb, "性能")
	_perf = Label.new()
	_perf.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_perf.add_theme_font_size_override("font_size", 13)
	vb.add_child(_perf)
	_btn(vb, "部品を、モデルの形から作り直す", func():
		c = await flight.auto_build()
		sel = "cg"
		_changed()
		_refresh())
	flight.changed.connect(func():
		if visible:
			_show_perf())
	get_viewport().size_changed.connect(_fit)
	add_to_group(UiScale.TOP_GROUP)
	_fit()


func _btn(parent: Control, t: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	b.custom_minimum_size.y = 40
	b.pressed.connect(f)
	parent.add_child(b)
	return b


func _head(parent: Control, t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", Color(0.55, 0.85, 1.0))
	parent.add_child(l)
	return l


func _grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 4 if _side_width() >= 530.0 else 2
	g.add_theme_constant_override("h_separation", 8)
	parent.add_child(g)
	return g


func fit_top() -> void:
	_fit()


func _side_width() -> float:
	var r := get_viewport().get_visible_rect().size
	return clampf(r.x * 0.46, 380.0, 540.0) if _wide() else r.x - 20.0


## 横長の画面なら欄は左、縦長なら下半分
func _wide() -> bool:
	var r := get_viewport().get_visible_rect().size
	return r.x > 700.0 and r.x > r.y


func _fit() -> void:
	var r := get_viewport().get_visible_rect().size
	var wide := _wide()
	_bar.position = Vector2(10, 10 + UiScale.top)
	_bar.size = Vector2(r.x - 20.0, 0)
	var w := _side_width()
	_side.position = Vector2(10, 62 + UiScale.top) if wide else Vector2(10, r.y * 0.5)
	_side.custom_minimum_size = Vector2(w, 0)
	_side.size = Vector2(w, r.y - 72.0 - UiScale.top if wide else r.y * 0.5 - 10.0)
	_svc.offset_left = w + 20.0 if wide else 0.0
	_svc.offset_bottom = 0.0 if wide else -r.y * 0.5


func _make_world() -> void:
	_world = Node3D.new()
	_vp.add_child(_world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.235, 0.235, 0.235)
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

func open() -> void:
	c = flight.record.get("plane", {}).get("build", {})
	if c.is_empty():
		c = await flight.auto_build()
	if c.is_empty():
		return
	visible = true
	flight.hold = true
	_dirty = false
	_edited = false
	get_tree().paused = true
	get_viewport().disable_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_undo.clear()
	_redo.clear()
	_last = JSON.stringify(c)
	sel = "cg"
	corner = ""
	_name.text = String(flight.record.get("name", ""))
	_refresh()
	_cam.distance = 1.6 * maxf(_size(), 3.0)
	_cam.yaw = 0.6
	_cam.pitch = -0.35


func close() -> void:
	visible = false
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	get_viewport().disable_3d = false
	get_tree().paused = false
	closed.emit()
	if _wait >= 0.0:
		_wait = -1.0
		await flight.edit_build(c)
	flight.hold = false
	# 保存してある機体なら、直したものをそのまま残す
	if _dirty and int(flight.record.get("rev", 0)) > 0:
		flight.save_model(_name.text)
	# 保存だけして閉じたときも、飛ばしている機体を新しい設定にする
	if _edited:
		flight.swap()


func _save() -> void:
	if _wait >= 0.0:
		_wait = -1.0
		await flight.edit_build(c)
	var ok: bool = await flight.save_model(_name.text)
	_dirty = _dirty and not ok
	_perf.text = ("「%s」を保存しました\n" % flight.record.get("name", "") if ok else "保存できませんでした\n") + _perf.text


func _size() -> float:
	return maxf(flight._spec.length, flight._spec.span) if flight._spec else 12.0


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
	_gizmo.visible = not p.is_empty() and p.get("type") != "control_surface"
	if p.is_empty():
		return
	_gizmo.allow_rotate = corner == ""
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


func _process(dt: float) -> void:
	if not visible or _wait < 0.0:
		return
	_wait -= dt
	if _wait < 0.0:
		_wait = -1.0
		flight.edit_build(c)


func _set_all(k: String, v: float) -> void:
	if _busy:
		return
	c[k] = v
	_changed()


func _set_span(v: float) -> void:
	if _busy or flight._spec == null:
		return
	var k := v / maxf(_reach(), 0.01)
	var t: Dictionary = c.get("modelTransform") if c.get("modelTransform") is Dictionary else {}
	t["scale"] = PlaneConfig.v3(t.get("scale"), Vector3.ONE) * k
	t["scale"] = {"x": t.scale.x, "y": t.scale.y, "z": t.scale.z}
	c["modelTransform"] = t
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

func _refresh() -> void:
	_busy = true
	_all.mass.value = PlaneConfig.num(c.get("modelWeightKg"), 1000.0)
	_all.v.value = PlaneConfig.num(c.get("modelMaxSpeedValue"), 200.0)
	_all.unit.select(1 if c.get("modelMaxSpeedUnit") == "mach" else 0)
	_all.span.value = _reach()
	_busy = false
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
	if _shown:
		_shown.queue_free()
		_shown = null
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
	_gizmo.visible = true
	_place_gizmo()
	_draw_marks()
	_show_fields()


func _show_perf() -> void:
	_perf.text = "計算しています…" if flight.busy else (flight._spec.describe() if flight._spec else "主翼がないので飛べません。「翼」を足してください")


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
		_btn(_fields, "重心を自動で（揚力の中心の少し前）", func():
			if flight._spec and not flight.busy:
				PlaneConfig.auto_cg(c, flight._spec)
				_changed()
				_show_fields())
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
	match String(p.type):
		"wing":
			_pick(g, "役目", PlaneConfig.ROLES, String(pr.get("role", "main")), func(k): pr["role"] = k)
			var pts := {}
			for k: String in POINTS:
				if k == "" or pr.get("corners", {}).has(k):
					pts[k] = POINTS[k]
			_pick(g, "動かす所", pts, corner, func(k): corner = k)
			var has: bool = pr.get("corners", {}).has("kinkLeading")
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
		"engine":
			_pick(g, "種類", PlaneConfig.ENGINES, String(pr.get("engineKind", "prop")), func(k): pr["engineKind"] = k)
			_num_field(g, "推力 kgf", PlaneConfig.num(pr.get("thrustKgf"), 2000.0), 0.0, 50000000.0, 1.0, func(x): pr["thrustKgf"] = x)
			_pick(g, "推す向き", {"z": "前へ", "y": "上へ", "x": "横へ"}, String(pr.get("spinAxis", "z")), func(k): pr["spinAxis"] = k)
			_pick(g, "グループ", {"1": "1", "2": "2", "3": "3", "4": "4"}, str(int(PlaneConfig.num(pr.get("engineGroup"), 1.0))), func(k): pr["engineGroup"] = k.to_int())
			_num_field(g, "グループの最高速", PlaneConfig.num(pr.get("groupMaxSpeedValue")), 0.0, 100000.0, 0.01, func(x): pr["groupMaxSpeedValue"] = x)
			_pick(g, "その単位", {"mach": "マッハ", "kt": "ノット"}, String(pr.get("groupMaxSpeedUnit", "mach")), func(k): pr["groupMaxSpeedUnit"] = k)
			_check("逆噴射できる", pr.get("noReverse", false) != true, func(on): pr["noReverse"] = not on)
			_rot_fields(g, p)
		"landing_gear":
			_pick(g, "場所", PlaneConfig.GEARS, String(pr.get("gearPosition", "other")), func(k): pr["gearPosition"] = k)
			_gear_fields(pr)
		"light":
			var ls := {}
			for k: String in PlaneConfig.LIGHTS:
				ls[k] = PlaneConfig.LIGHTS[k][0]
			_pick(g, "種類", ls, String(pr.get("kind", "nav_red")), func(k): p["props"] = PlaneConfig.light_props(k))
			_pick(g, "光り方", {"steady": "つきっぱなし", "pulse": "ゆっくり点滅", "strobe": "ぱっと光る"}, String(pr.get("blink", "steady")), func(k): pr["blink"] = k)
			if pr.get("kind") == "landing":
				for it in [["下向き °", "beamDownDeg", 11.0, 90.0], ["広がり °", "beamSpreadDeg", 9.0, 60.0], ["届く距離 m", "beamRangeM", 600.0, 5000.0]]:
					_num_field(g, it[0], PlaneConfig.num(pr.get(it[1]), it[2]), 0.0, it[3], 1.0, func(x): pr[it[1]] = x)


func _rot_fields(g: GridContainer, p: Dictionary) -> void:
	var r := PlaneConfig.v3(p.get("rotation"))
	for i in 3:
		_num_field(g, ["上向き °", "左右の向き °", "ひねり °"][i], r[i], -180.0, 180.0, 0.1, func(x):
			var q := PlaneConfig.v3(p.get("rotation"))
			q[i] = x
			p["rotation"] = PlaneConfig.d3(q))


func _check(t: String, on: bool, f: Callable) -> void:
	var b := CheckBox.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.button_pressed = on
	b.toggled.connect(func(v):
		f.call(v)
		_changed())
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
		var q := _panel_quad(p)
		return (q[0] + q[1] + q[2] + q[3]) * 0.25 if not q.is_empty() else _pos(p)
	if p.type == "wing":
		var w := PlaneConfig._corners(p, _mb())
		return (w.rootLeading + w.rootTrailing + w.tipLeading + w.tipTrailing) * 0.25
	return _pos(p)


## 舵の板の 4 つの角 (付いている翼の後ろの縁から切り取る)
func _panel_quad(p: Dictionary) -> Array:
	for w: Dictionary in c.parts:
		if w.type == "wing" and w.id == PlaneConfig.props(p).get("parentWingId", ""):
			var k := PlaneConfig._corners(w, _mb())
			var s := PlaneConfig.shape_of(p.props)
			var at := func(f: float, t: float) -> Vector3:
				if k.has("kinkLeading") and k.has("kinkTrailing"):
					var d0: float = ((k.kinkLeading + k.kinkTrailing - k.rootLeading - k.rootTrailing) * 0.5).length()
					var d1: float = ((k.tipLeading + k.tipTrailing - k.kinkLeading - k.kinkTrailing) * 0.5).length()
					var m := d0 / maxf(d0 + d1, 1.0e-6)
					if f < m:
						return k.rootLeading.lerp(k.kinkLeading, f / m).lerp(k.rootTrailing.lerp(k.kinkTrailing, f / m), t)
					var u := (f - m) / maxf(1.0 - m, 1.0e-6)
					return k.kinkLeading.lerp(k.tipLeading, u).lerp(k.kinkTrailing.lerp(k.tipTrailing, u), t)
				return k.rootLeading.lerp(k.tipLeading, f).lerp(k.rootTrailing.lerp(k.tipTrailing, f), t)
			return [at.call(s[0], 1.0 - s[2]), at.call(s[1], 1.0 - s[2]), at.call(s[1], 1.0), at.call(s[0], 1.0)]
	return []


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
				var q := _panel_quad(p)
				if not q.is_empty():
					quad.call(q, col)
			"engine":
				var d: Vector3 = {"y": Vector3.UP, "x": Vector3.RIGHT}.get(p.props.get("spinAxis", "z"), Vector3.FORWARD)
				d = _rot(p) * d
				bar.call(o - d * r * 3.0, o + d * r * 6.0, r * 0.7, col)
				ball.call(o + d * r * 6.0, r * 1.2, col)
			"landing_gear":
				var tip: Vector3 = Transform3D(_mb(), Vector3.ZERO) * PlaneConfig.part_xf(p) * PlaneConfig.gear_tip(p.props)
				bar.call(o, tip, r * 0.5, col)
				ball.call(tip, r * 1.6, col)
			"viewpoint":
				var d := _rot(p) * Vector3.FORWARD
				ball.call(o, r, col)
				bar.call(o, o + d * r * 6.0, r * 0.4, col)
			_:
				ball.call(o, r, Color(Color.from_string(String(p.props.get("color", "#ffffff")), Color.WHITE), 0.95 if on else 0.6))
	ball.call(_mb() * PlaneConfig.v3(c.get("cg")), r * 1.8, Color(COLORS.cg, 0.95 if sel == "cg" else 0.6))
	_marks.mesh = st.commit()


## 3D の部品を押して選ぶ (動かさずに離したとき)
func _input(e: InputEvent) -> void:
	if not visible:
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
	if moved > 9.0 or not r.has_point(e.position) or e.position.y < _bar.position.y + 50.0 or Gizmo3D.dragging_any:
		return
	var q: Vector2 = (e.position - r.position) * Vector2(_vp.size) / r.size
	if _gizmo.visible and _gizmo.pick(_cam, q) >= 0:
		return
	var best := 46.0
	var id := ""
	var rows := [["cg", _mb() * PlaneConfig.v3(c.get("cg"))]]
	for p: Dictionary in c.parts:
		rows.append([p.id, _at(p)])
	for it in rows:
		if _cam.is_position_behind(it[1]):
			continue
		var d := _cam.unproject_position(it[1]).distance_to(q)
		if d < best:
			best = d
			id = it[0]
	if id != "":
		select(id)
