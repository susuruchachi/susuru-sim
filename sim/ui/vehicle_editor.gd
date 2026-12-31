class_name VehicleEditor
extends CanvasLayer
## 「乗り物」の設定画面 (シミュレーターとは別の画面)。
## 開いているあいだはシミュレーター (物理・海・空) を止めて描くのもやめ、Blender のような
## 方眼・明るさの一様な照明でモデルだけを見せる。左に設定 (ModelPanel)、3D の上に寸法と視点、下に軸の道具。
## 表示: 水線面 (喫水の位置)、重心、物理の船体 (切り替え)。視点ボタン: 斜め / 横 / 前 / 上。

signal closed

var panel: ModelPanel
## 種類が飛行機・宇宙船のときの 3D とページ (main が add_craft で足す)
var crafts := {}
var _vp: SubViewport
var _svc: SubViewportContainer
var _world: Node3D
var _pivot: Node3D
var _cam: OrbitCamera
var _shown: Node3D
var _hull_view: MeshInstance3D
var _show_hull := false
var _spec: HullSpec
var _model: Node3D
## 舵・スクリュー・外輪の回す軸をギズモで直す
var _axis_pick: OptionButton
var _axis_reset: Button
var _axis_play: CheckBox
var _axis_gizmo: Gizmo3D
var _axis_line: MeshInstance3D
var _axes: Array = []          # ShipAppendages.list_axes の結果 (表示中のモデルの部品)
var _axis_path := ""           # 選んでいる部品 (モデルの根からの道筋)
var _shown_model: Node3D
var _preview: ShipAppendages   # 「動かす」で舵を振り、スクリューを回す
var _play_t := 0.0
var _played := false           # 部品を動かしたまま (元の位置に戻す要あり)
var _funnels: Node3D
var _smoke: FunnelSmoke
var _gizmo: FunnelGizmo
## 船橋の目の位置 (「船橋」タブを開いているときだけ出す)
var _bridge_gizmo: Gizmo3D
var _bridge_mark: MeshInstance3D
var _bar: HBoxContainer
var _views: HFlowContainer
var _stats: HFlowContainer
var _tools: PanelContainer
var _tools_at := Vector2.ZERO
var _rooms: Node3D
## 「配置」「砲・艦載機」「水密区画」のページで選んでいる物の取っ手と、「配置」の目印
var _item: Gizmo3D
var _item_scale := Vector3.ONE
var _places: Node3D


func _init(p: ModelPanel) -> void:
	panel = p
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false


func _ready() -> void:
	var root := Control.new()
	root.theme = EditorSkin.theme()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	# 3D の背景: 真ん中がほのかに明るい濃紺
	var grad := Gradient.new()
	grad.set_color(0, Color(0.17, 0.235, 0.3))
	grad.set_color(1, Color(0.045, 0.065, 0.095))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.width = 256
	gt.height = 256
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.62, 0.5)
	gt.fill_to = Vector2(1.3, 0.5)
	var bg := TextureRect.new()
	bg.texture = gt
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(svc)
	_svc = svc
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_2X
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	svc.add_child(_vp)
	_build_world()

	# 上の帯: 戻る・元に戻す・やり直し
	_bar = HBoxContainer.new()
	root.add_child(_bar)
	var back := _btn("シミュレーターへ戻る", "back")
	back.pressed.connect(close)
	_bar.add_child(back)
	# 元に戻す・やり直し (Ctrl+Z / Ctrl+Y・Ctrl+Shift+Z も)
	var undo := _btn("戻す", "undo")
	undo.tooltip_text = "元に戻す (Ctrl+Z)"
	undo.pressed.connect(func(): _history().undo())
	_bar.add_child(undo)
	var redo := _btn("やり直し", "redo")
	redo.tooltip_text = "やり直し (Ctrl+Y / Ctrl+Shift+Z)"
	redo.pressed.connect(func(): _history().redo())
	_bar.add_child(redo)
	_update_history = func(): undo.disabled = not _history().can_undo(); redo.disabled = not _history().can_redo()
	panel.history_changed.connect(_update_history)
	_update_history.call()

	# 3D の右上: 見る向き・物理の船体
	_views = HFlowContainer.new()
	_views.alignment = FlowContainer.ALIGNMENT_END
	_views.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_views)
	var seg := _strip(_views)
	for v in [["斜め", Vector2(0.6, -0.35)], ["横", Vector2(PI * 0.5, 0.0)], ["前", Vector2(PI, 0.0)], ["上", Vector2(PI * 0.5, -PI * 0.5)]]:
		var b := _btn(v[0])
		b.theme_type_variation = "FlatButton"
		b.custom_minimum_size.x = 44
		var yp: Vector2 = v[1]
		var orth: bool = v[0] != "斜め"  # 横・前・上は遠近なし (平行投影)
		b.pressed.connect(func(): _cam.yaw = yp.x; _cam.pitch = yp.y; _cam.ortho = orth)
		seg.add_child(b)
	var hull := CheckBox.new()
	hull.text = "物理の船体"
	hull.focus_mode = Control.FOCUS_NONE
	hull.toggled.connect(func(on): _show_hull = on; _refresh())
	seg.add_child(hull)
	# 寸法の読み (モデルを開いているときだけ)
	_stats = HFlowContainer.new()
	_stats.alignment = FlowContainer.ALIGNMENT_END
	_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_stats)

	# 3D の下: 舵・スクリューの回す軸
	_tools = PanelContainer.new()
	_tools.theme_type_variation = "BarPanel"
	root.add_child(_tools)
	_tools.resized.connect(_place_tools)
	var tb := HFlowContainer.new()
	_tools.add_child(tb)
	_axis_pick = OptionButton.new()
	_axis_pick.focus_mode = Control.FOCUS_NONE
	_axis_pick.custom_minimum_size = Vector2(0, 40)
	_axis_pick.tooltip_text = "舵・スクリュー・外輪の回す軸を、ギズモ (矢印で移動・輪で回転) で直します"
	_axis_pick.item_selected.connect(func(i): _select_axis(i - 1))
	tb.add_child(_axis_pick)
	# 移動と回転の取っ手は切り替え式 (同時に出すと押しにくい)。煙突のギズモも同じ
	var grp := ButtonGroup.new()
	for mv in [["移動", "move"], ["回転", "rotate"], ["大きさ", "scale"]]:
		var mb := _btn(mv[0])
		mb.theme_type_variation = "FlatButton"
		mb.toggle_mode = true
		mb.button_group = grp
		mb.button_pressed = Gizmo3D.edit_mode == mv[1]
		var mode: String = mv[1]
		mb.pressed.connect(func(): Gizmo3D.edit_mode = mode)
		tb.add_child(mb)
	_axis_reset = _btn("自動に戻す")
	_axis_reset.pressed.connect(_reset_axis)
	tb.add_child(_axis_reset)
	_axis_play = CheckBox.new()
	_axis_play.text = "動かす"
	_axis_play.focus_mode = Control.FOCUS_NONE
	_axis_play.toggled.connect(func(on): if not on: _stop_preview())
	tb.add_child(_axis_play)

	root.add_child(panel)
	panel.ship_requested.connect(func(s, m): _spec = s; _model = m; _refresh())
	panel.funnels_changed.connect(_refresh_funnels)
	panel.room_tab.shown.connect(func(): _refresh_rooms(); _refresh_item())
	panel.place_tab.shown.connect(_refresh_places)
	panel.weapon_tab.picked.connect(_refresh_item)
	panel.funnel_tab.selected.connect(func(_i): _refresh_funnels())
	get_viewport().size_changed.connect(_fit)
	add_to_group(UiScale.TOP_GROUP)
	_fit()


var _update_history: Callable


## 飛行機・宇宙船の 3D とページを足す
func add_craft(p: PlaneEditor) -> void:
	if crafts.is_empty():
		panel.kind_changed.connect(func(_k): _switch())
	crafts[p.kind] = p
	_svc.add_sibling(p)
	p.history_changed.connect(_update_history)
	_fit()


## 元に戻す・やり直しの相手 (船は ModelPanel、ほかは PlaneEditor・RocketEditor)
func _history() -> Node:
	for p: PlaneEditor in crafts.values():
		if p.active:
			return p
	return panel


## 種類に合わせて、船の 3D と飛行機・宇宙船の 3D を入れ替える
func _switch() -> void:
	var k := panel.current_kind()
	var on := visible and crafts.has(k)
	for n: Control in [_svc, _views, _stats, _tools]:
		n.visible = not on
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if visible and not on else SubViewport.UPDATE_DISABLED
	# 前の画面の直しかけを片づけてから、次の画面を出す (どちらも Flight の同じ機体を使う)
	for p: PlaneEditor in crafts.values():
		if not on or p.kind != k:
			await p.deactivate()
	if on and visible and panel.current_kind() == k:
		crafts[k].activate()
	_update_history.call()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if not (event.ctrl_pressed or event.meta_pressed):
		return
	if event.keycode == KEY_Z and not event.shift_pressed:
		_history().undo()
	elif event.keycode == KEY_Y or (event.keycode == KEY_Z and event.shift_pressed):
		_history().redo()
	else:
		return
	get_viewport().set_input_as_handled()


## 3D の上に浮かぶ帯。ボタンを入れる箱を返す
func _strip(parent: Control) -> HBoxContainer:
	var pc := PanelContainer.new()
	pc.theme_type_variation = "BarPanel"
	parent.add_child(pc)
	var h := HBoxContainer.new()
	pc.add_child(h)
	return h


func _btn(t: String, icon := "") -> Button:
	var b := Button.new()
	b.text = t
	if icon != "":
		b.icon = EditorSkin.icon(icon)
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 40)
	return b


func fit_top() -> void:
	_fit()


func _fit() -> void:
	var r := get_viewport().get_visible_rect().size
	var y := 10.0 + UiScale.top
	_bar.position = Vector2(10, y)
	# 横長: 左に設定、右に 3D。縦長: 上半分に 3D、下半分に設定。3D は設定の陰に隠れない場所に描く
	var tall := r.y > r.x
	var view := Rect2(0, 0, r.x, floorf(r.y * 0.46))
	var pr := Rect2(10, view.end.y, r.x - 20.0, r.y - view.end.y - 10.0)
	if not tall:
		var w := clampf(r.x * 0.44, 440.0, 560.0)
		pr = Rect2(10, y + 48.0, w, r.y - y - 58.0)
		view = Rect2(w + 20.0, 0, r.x - w - 20.0, r.y)
	panel.custom_minimum_size = Vector2(pr.size.x, 0)
	panel.position = pr.position
	panel.size = pr.size
	_svc.offset_left = view.position.x
	_svc.offset_right = view.end.x - r.x
	_svc.offset_bottom = view.end.y - r.y
	var x := view.position.x + 10.0
	var vw := view.size.x - 20.0
	_views.position = Vector2(x, y + (48.0 if tall else 0.0))
	_views.size = Vector2(vw, 48)
	_stats.position = _views.position + Vector2(0, 54)
	_stats.size = Vector2(vw, 0)
	for p: PlaneEditor in crafts.values():
		p.fit(view, _views.position, vw)
	_tools_at = Vector2(x, view.end.y - 10.0)
	_tools.size = Vector2(vw, 0)
	_place_tools()


## 軸の道具は幅が足りないと折り返して高くなるので、高さが変わるたびに下端をそろえる
func _place_tools() -> void:
	_tools.position = _tools_at - Vector2(0, _tools.size.y)


## 寸法の読みを作り直す
func _refresh_stats() -> void:
	for c in _stats.get_children():
		c.queue_free()
	if _spec == null or _model == null:
		return
	for it in [["全長", "%.1f" % _spec.length_overall, "m"], ["幅", "%.1f" % _spec.beam, "m"], ["喫水", "%.2f" % _spec.draft, "m"],
			["排水量", "%.0f" % (_spec.mass / 1000.0) if _spec.mass >= 1.0e5 else "%.2f" % (_spec.mass / 1000.0), "t"],
			["最高速力", "%.1f" % (_spec.design_speed * 1.943844), "kn"]]:
		var h := _strip(_stats)
		h.get_parent().mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for part in [[it[0], 12, EditorSkin.SUB], [it[1], 17, Color.WHITE], [it[2], 12, EditorSkin.ACCENT]]:
			var l := Label.new()
			l.text = part[0]
			l.add_theme_font_size_override("font_size", part[1])
			l.add_theme_color_override("font_color", part[2])
			h.add_child(l)


func _build_world() -> void:
	_world = Node3D.new()
	_vp.add_child(_world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)  # 透かして後ろの背景を見せる
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.75, 0.78)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)
	# 斜め上から 2 つ (影なし): どの向きから見ても暗くなりすぎない
	for d in [[Vector3(-0.9, -0.6, 0.0), 0.0, 1.0], [Vector3(0.7, -0.5, 0.0), 2.4, 0.45]]:
		var l := DirectionalLight3D.new()
		l.rotation = Vector3(d[0].y, d[1], 0.0)
		l.rotation_degrees = Vector3(-40.0, rad_to_deg(d[1]) + 30.0, 0.0)
		l.light_energy = d[2]
		_world.add_child(l)
	_pivot = Node3D.new()
	_world.add_child(_pivot)
	_cam = OrbitCamera.new()
	_cam.allow_pan = true
	_cam.target = _pivot
	_cam.process_mode = Node.PROCESS_MODE_ALWAYS
	_world.add_child(_cam)
	_cam.current = true
	# ギズモはカメラより後に足す (指・マウスを先に受け取る)
	_axis_gizmo = Gizmo3D.new()
	_axis_gizmo.visible = false
	_world.add_child(_axis_gizmo)
	_axis_gizmo.changed.connect(_gizmo_moved)
	_axis_gizmo.drag_ended.connect(func(_xf): panel.axes_edited())
	_axis_line = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 1.0
	cm.bottom_radius = 1.0
	cm.height = 1.0
	cm.radial_segments = 8
	cm.rings = 1
	_axis_line.mesh = cm
	var lm := _flat(Color(1.0, 0.9, 0.2, 0.85))
	lm.no_depth_test = true
	_axis_line.material_override = lm
	_axis_line.visible = false
	_world.add_child(_axis_line)
	# 煙突の目印・煙の見本 (風は船首から 3 m/s として船尾へ流す)・ギズモ
	_funnels = Node3D.new()
	_world.add_child(_funnels)
	_smoke = FunnelSmoke.new()
	_smoke.process_mode = Node.PROCESS_MODE_ALWAYS
	_smoke.get_wind = func() -> Vector3: return Vector3(0.0, 0.0, 3.0)
	_smoke.get_power = func() -> float: return 0.8
	_world.add_child(_smoke)
	_gizmo = FunnelGizmo.new()
	_gizmo.cam = _cam
	_world.add_child(_gizmo)
	_bridge_mark = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.5
	sm.height = 1.0
	sm.radial_segments = 16
	sm.rings = 8
	_bridge_mark.mesh = sm
	var bm := _flat(Color(0.35, 0.9, 1.0, 0.9))
	bm.no_depth_test = true
	_bridge_mark.material_override = bm
	# 見る向きの三角 (玉から前 = -Z へ)
	var tip := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.45
	cone.height = 3.2
	cone.radial_segments = 12
	cone.rings = 1
	tip.mesh = cone
	tip.material_override = bm
	tip.rotation.x = -PI / 2.0
	tip.position.z = -2.2
	_bridge_mark.add_child(tip)
	_world.add_child(_bridge_mark)
	_bridge_gizmo = Gizmo3D.new()
	_bridge_gizmo.allow_rotate = false
	_bridge_gizmo.local_space = false
	_world.add_child(_bridge_gizmo)
	_bridge_gizmo.changed.connect(func(xf): panel.set_sel_eye(xf.origin, false))
	_bridge_gizmo.drag_ended.connect(func(xf): panel.set_sel_eye(xf.origin, true))
	panel.bridge_changed.connect(_refresh_bridge)
	_item = Gizmo3D.new()
	_item.visible = false
	_world.add_child(_item)
	_item.scaled.connect(func(f): _item_scale = f)
	_item.changed.connect(func(xf): _item_moved(xf, false))
	_item.drag_ended.connect(func(xf):
		_item_moved(xf, true)
		_item_scale = Vector3.ONE
		_refresh_item())


func open() -> void:
	visible = true
	get_tree().paused = true
	get_viewport().disable_3d = true  # シミュレーターの 3D は描かない
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if not panel.tabs.tab_changed.is_connected(_on_tab):
		panel.tabs.tab_changed.connect(_on_tab)
	_switch()
	_refresh()


func close() -> void:
	visible = false
	panel.apply_places()
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	get_viewport().disable_3d = false
	get_tree().paused = false
	_switch()
	closed.emit()


## 表示を作り直す (モデル・水線面・重心・方眼・物理の船体)
func _refresh() -> void:
	if _shown:
		_shown.queue_free()
		_shown = null
	_shown = Node3D.new()
	_world.add_child(_shown)
	var L := 12.0
	var B := 4.0
	var T := 1.0
	if _spec and _model:
		L = _spec.length_overall
		B = _spec.beam
		T = _spec.draft
		var m := _model.duplicate()  # メッシュは共有するので軽い (直した軸の印 (meta) も写る)
		m.transform = _spec.model_transform
		_shown.add_child(m)
		_shown_model = m
		ModelFlags.restore(m)   # 走っている船では旗の面が抜いてある
		m.remove_meta("flag_key")
		panel.place_tab.shown_model = m
		_shown.add_child(_marker(_spec.center_of_mass, maxf(0.012 * L, 0.05), Color(1.0, 0.85, 0.1)))
		if _show_hull:
			var h := MeshInstance3D.new()
			h.mesh = HullBuilder.to_mesh(_spec.tris, Color(1.0, 0.5, 0.1))
			h.material_override = _flat(Color(1.0, 0.55, 0.1, 0.4))
			_shown.add_child(h)
	# 水線面 (喫水の位置。y = 0)
	var wp := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(B * 2.2, L * 1.25)
	wp.mesh = pm
	wp.material_override = _flat(Color(0.25, 0.55, 1.0, 0.22))
	_shown.add_child(wp)
	_shown.add_child(_grid(L, -T))
	# 船首・船尾の目印 (前 = -Z)
	for e in [["▲ 船首", -0.62, Color(1.0, 0.45, 0.35)], ["船尾", 0.62, Color(0.75, 0.85, 1.0)]]:
		var lb := Label3D.new()
		lb.text = e[0]
		lb.position = Vector3(0.0, 0.05 * L + 0.2, e[1] * L)
		lb.pixel_size = maxf(L, 2.0) * 0.0012
		lb.font_size = 64
		lb.outline_size = 12
		lb.modulate = e[2]
		lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lb.no_depth_test = true
		_shown.add_child(lb)
	_refresh_stats()
	_refresh_funnels()
	_refresh_bridge()
	_refresh_places()
	_pivot.position = Vector3(0.0, 0.0, 0.0)
	if _cam.distance < 0.8 * L or _cam.distance > 4.0 * L:
		_cam.distance = 2.2 * L
	_refresh_axes()


func _on_tab(_i: int) -> void:
	_refresh_bridge()
	_refresh_rooms()
	_refresh_places()
	_refresh_funnels()


## 今のページで、取っ手で動かす物を持っている欄 (無ければ null)
func _item_tab() -> Control:
	if panel.tabs == null or _spec == null or _model == null:
		return null
	var page := panel.tabs.get_current_tab_control()
	if page == panel.place_page:
		return panel.place_tab
	if page == panel.weapon_page:
		return panel.weapon_tab
	return panel.room_tab if page == panel.room_page else null


func _refresh_item() -> void:
	if Gizmo3D.dragging_any and not _item._drag.is_empty():
		return
	var t := _item_tab()
	var g: Dictionary = t.giz_target() if t else {}
	_item.visible = not g.is_empty()
	if g.is_empty():
		return
	_item.move_axes = g.move
	_item.rotate_axes = g.rotate
	_item.scale_axes = g.scale
	_item.allow_rotate = g.rotate != Vector3i.ZERO
	_item.local_space = g.local
	_item.global_transform = g.xf
	_item._build()


func _item_moved(xf: Transform3D, save: bool) -> void:
	var t := _item_tab()
	if t:
		t.giz_apply(xf, _item_scale, save)


var _press := Vector2.INF


## 「配置」でモデルの旗を、「明かり」で窓を選んでいるとき: 3D を押した (動かさずに離した) 所を渡す
func _input(e: InputEvent) -> void:
	if not visible:
		return
	var windows: bool = panel.window_card.picking and panel.tabs.get_current_tab_control() == panel.light_page and _spec != null and _model != null
	if not windows and (not panel.place_tab.picking or _item_tab() != panel.place_tab):
		return
	if not (e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.device != InputEvent.DEVICE_ID_EMULATION) \
			and not (e is InputEventScreenTouch and e.index == 0):
		return
	if e.pressed:
		_press = e.position
		return
	var r := _svc.get_global_rect()
	var moved := _press.distance_to(e.position)
	_press = Vector2.INF
	if moved > 9.0 or not r.has_point(e.position):
		return
	var q: Vector2 = (e.position - r.position) * Vector2(_vp.size) / r.size
	if windows:
		panel.window_card.tap(_spec.model_transform, _cam.project_ray_origin(q), _cam.project_ray_normal(q))
		return
	panel.place_tab.tap(_cam.project_ray_origin(q), _cam.project_ray_normal(q))


## 「配置」で置いた物の目印 (そのページのときだけ)
func _refresh_places() -> void:
	if _places:
		_places.queue_free()
		_places = null
	var on := visible and _item_tab() == panel.place_tab
	panel.place_tab.show_model_flags(on)
	if on:
		_places = panel.place_tab.build_view()
		_world.add_child(_places)
	if _shown_model and is_instance_valid(_shown_model) and _spec:
		_shown_model.transform = (panel.place_tab.model_drag() if on else Transform3D.IDENTITY) * _spec.model_transform
	_refresh_item()


## 隔壁と蓋 (「水密区画」タブのときだけ)
func _refresh_rooms() -> void:
	if _rooms:
		_rooms.queue_free()
		_rooms = null
	if visible and panel.tabs.get_current_tab_control() == panel.room_page:
		_rooms = panel.room_tab.build_view()
		_world.add_child(_rooms)


## 選んでいる視点の目の位置の玉とギズモ (「視点」タブのときだけ)
func _refresh_bridge() -> void:
	if _bridge_gizmo == null:
		return
	var e := panel.sel_eye()
	var on := _spec != null and _model != null and e.is_finite() and panel.tabs != null \
		and panel.tabs.get_current_tab_control() == panel.bridge_tab
	_bridge_gizmo.visible = on
	_bridge_mark.visible = on
	if not on:
		return
	var r := maxf(0.006 * _spec.length_overall, 0.15)
	var d := panel.sel_dir()
	var look := Basis(Vector3.UP, atan2(-d.x, -d.z)) * Basis(Vector3.RIGHT, asin(clampf(d.y, -1.0, 1.0)))
	_bridge_mark.transform = Transform3D(look.scaled(Vector3.ONE * 2.0 * r), e)
	if not Gizmo3D.dragging_any:
		_bridge_gizmo.global_transform = Transform3D(Basis.IDENTITY, e)


## 煙突の目印 (筒を描かない煙突は半透明のオレンジ) と煙の見本を作り直す
func _refresh_funnels() -> void:
	if _funnels == null:
		return
	for c in _funnels.get_children():
		c.queue_free()
	var t := panel.funnel_tab
	_gizmo.tab = t if _item_tab() == null else null  # ほかの取っ手と重ならないように
	var on := _spec != null and _model != null
	_gizmo.visible = on
	_gizmo.process_mode = Node.PROCESS_MODE_ALWAYS if on else Node.PROCESS_MODE_DISABLED
	_smoke.setup(t.funnels if on else [], t.mt, GraphicsQuality.initial())
	if not on:
		return
	for f in t.funnels:
		if not f.get("draw", false):  # 描く筒は煙の見本 (FunnelSmoke) が作る
			_funnels.add_child(FunnelSmoke.make_stack(f, t.mt, true))


func _flat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return m


func _marker(p: Vector3, r: float, c: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = r
	s.height = 2.0 * r
	mi.mesh = s
	var m := _flat(c)
	m.no_depth_test = true  # 船体の中でも見える
	mi.material_override = m
	mi.position = p
	return mi


## 床の方眼 (船底の高さ)。1 本の間隔は全長に合わせて 1 / 10 / 100 m、5 本ごとに濃く
func _grid(L: float, y: float) -> MeshInstance3D:
	var step := pow(10.0, floorf(log(maxf(L, 1.0) / 2.0) / log(10.0)))
	var n := int(ceil(L * 1.5 / step))
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(-n, n + 1):
		var a := 0.5 if i % 5 == 0 else 0.3
		if i == 0:
			a = 0.0
		var c := Color(0.45, 0.72, 0.9) * a
		c.a = 1.0
		for k in 2:
			im.surface_set_color(c)
			im.surface_add_vertex(Vector3(i * step, y, -n * step) if k == 0 else Vector3(i * step, y, n * step))
		for k in 2:
			im.surface_set_color(c)
			im.surface_add_vertex(Vector3(-n * step, y, i * step) if k == 0 else Vector3(n * step, y, i * step))
	# 前後 (緑) と左右 (赤) の軸。Blender と同じ色
	for ax in [[Vector3(n * step, y, 0), Vector3(-n * step, y, 0), Color(0.75, 0.25, 0.25)],
			[Vector3(0, y, n * step), Vector3(0, y, -n * step), Color(0.4, 0.7, 0.2)]]:
		im.surface_set_color(ax[2])
		im.surface_add_vertex(ax[0])
		im.surface_set_color(ax[2])
		im.surface_add_vertex(ax[1])
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	mi.material_override = m
	return mi


# ======================================================================
# 舵・スクリュー・外輪の回す軸 (ギズモで直す)
# ======================================================================

const _KIND_NAMES := {"rudder": "舵", "prop": "スクリュー", "paddle": "外輪"}


## 部品の一覧を作り直し、前に選んでいた部品を選び直す
func _refresh_axes() -> void:
	_axes.clear()
	_preview = null
	if _spec and _shown_model and is_instance_valid(_shown_model):
		_axes = ShipAppendages.list_axes(_shown, _shown_model, _spec.length, _spec.draft)
		_preview = ShipAppendages.new()
		_preview.setup(_shown, _shown_model, _spec.length, _spec.draft)
	_axis_pick.clear()
	_axis_pick.add_item("舵・スクリューの軸…" if not _axes.is_empty() else "舵・スクリューなし")
	var sel := -1
	var count := {}
	for i in _axes.size():
		var a: Dictionary = _axes[i]
		count[a.kind] = count.get(a.kind, 0) + 1
		var path := String(_shown_model.get_path_to(a.node))
		var edited := (a.node as Node).has_meta(ShipAppendages.OVERRIDE_META)
		_axis_pick.add_item("%s %d%s" % [_KIND_NAMES.get(a.kind, a.kind), count[a.kind], " (直した)" if edited else ""])
		if path == _axis_path:
			sel = i
	_axis_pick.disabled = _axes.is_empty()
	_axis_play.disabled = _axes.is_empty()
	_axis_pick.select(sel + 1)
	_select_axis(sel)


func _select_axis(i: int) -> void:
	_stop_preview()
	if i < 0 or i >= _axes.size():
		_axis_path = ""
		_axis_gizmo.visible = false
		_axis_line.visible = false
		_axis_reset.disabled = true
		return
	var a: Dictionary = _axes[i]
	_axis_path = String(_shown_model.get_path_to(a.node))
	_axis_reset.disabled = not (a.node as Node).has_meta(ShipAppendages.OVERRIDE_META)
	_axis_gizmo.global_transform = Transform3D(axis_basis(a.kind, a.axis), a.pivot)
	_axis_gizmo.visible = true
	_show_axis_line(a.pivot, a.axis)


## 部品の軸をギズモの向きに: 舵は Y (縦)、スクリューは Z (前後)、外輪は X (横) を軸に合わせる
static func axis_basis(kind: String, axis: Vector3) -> Basis:
	var ax := axis.normalized()
	if kind == "rudder":
		var z := (Vector3.BACK - ax * ax.dot(Vector3.BACK)).normalized()
		return Basis(ax.cross(z), ax, z)
	if kind == "prop":
		var y := (Vector3.UP - ax * ax.dot(Vector3.UP)).normalized()
		return Basis(y.cross(ax), y, ax)
	var y2 := (Vector3.UP - ax * ax.dot(Vector3.UP)).normalized()
	return Basis(ax, y2, ax.cross(y2))


static func axis_of_basis(kind: String, b: Basis) -> Vector3:
	return (b.y if kind == "rudder" else (b.z if kind == "prop" else b.x)).normalized()


func _show_axis_line(pivot: Vector3, axis: Vector3) -> void:
	var L := _spec.length if _spec else 12.0
	var len := maxf(_spec.draft * 1.6 if _spec else 2.0, 0.5)
	_axis_line.global_transform = Transform3D(Gizmo3D._basis_for(axis.normalized()).scaled(Vector3(0.0015 * L, len, 0.0015 * L)), pivot)
	_axis_line.visible = true


func _selected() -> Dictionary:
	for a: Dictionary in _axes:
		if String(_shown_model.get_path_to(a.node)) == _axis_path:
			return a
	return {}


## ギズモを動かした: 表示中の部品と、元のモデル (シミュレーターで使う) の部品の両方の軸を直す
func _gizmo_moved(xf: Transform3D) -> void:
	var a := _selected()
	if a.is_empty():
		return
	_stop_preview()
	var axis := axis_of_basis(a.kind, xf.basis)
	a.pivot = xf.origin
	a.axis = axis
	ShipAppendages.set_override(a.node, _shown, xf.origin, axis)
	var orig := _model.get_node_or_null(_axis_path) if _model else null
	if orig:
		orig.set_meta(ShipAppendages.OVERRIDE_META, (a.node as Node).get_meta(ShipAppendages.OVERRIDE_META))
	_axis_reset.disabled = false
	_show_axis_line(xf.origin, axis)


func _reset_axis() -> void:
	var a := _selected()
	if a.is_empty():
		return
	ShipAppendages.clear_override(a.node)
	var orig := _model.get_node_or_null(_axis_path) if _model else null
	if orig:
		ShipAppendages.clear_override(orig)
	panel.axes_edited()  # 船を作り直す。表示も作り直されて、自動の軸が出る


## 「動かす」: 舵を左右に振り、スクリュー・外輪をゆっくり回して、軸が合っているか見る
func _process(delta: float) -> void:
	if not visible or _preview == null or not _axis_play.button_pressed or Gizmo3D.dragging_any:
		return
	_play_t += delta
	_played = true
	_preview.update(delta, 0.5, deg_to_rad(35.0) * sin(_play_t * 1.2), 2.0)


## 動かした部品を元の位置に戻す (軸の計算は動かしていない形で行う)
func _stop_preview() -> void:
	if _preview == null or not _played:
		return
	_played = false
	for p: Dictionary in _preview.parts:
		if is_instance_valid(p.node):
			(p.node as Node3D).transform = p.base
	_preview._last_rudder = INF
