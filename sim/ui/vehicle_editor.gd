class_name VehicleEditor
extends CanvasLayer
## 「乗り物」の設定画面 (シミュレーターとは別の画面)。
## 開いているあいだはシミュレーター (物理・海・空) を止めて描くのもやめ、Blender のような
## 灰色の背景・方眼・明るさの一様な照明でモデルだけを見せる。左に設定 (ModelPanel)。
## 表示: 水線面 (喫水の位置)、重心、物理の船体 (切り替え)。視点ボタン: 斜め / 横 / 前 / 上。

signal closed

var panel: ModelPanel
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
var _funnels: Node3D
var _smoke: FunnelSmoke
var _gizmo: FunnelGizmo


func _init(p: ModelPanel) -> void:
	panel = p
	layer = 20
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
	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(svc)
	_svc = svc
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.msaa_3d = Viewport.MSAA_2X
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	svc.add_child(_vp)
	_build_world()

	# 上の帯: 戻る・視点・表示
	var bar := HBoxContainer.new()
	bar.position = Vector2(10, 10)
	root.add_child(bar)
	var back := _btn("◀ シミュレーターへ戻る")
	back.pressed.connect(close)
	bar.add_child(back)
	for v in [["斜め", Vector2(0.6, -0.35)], ["横", Vector2(PI * 0.5, 0.0)], ["前", Vector2(PI, 0.0)], ["上", Vector2(PI * 0.5, -1.45)]]:
		var b := _btn(v[0])
		var yp: Vector2 = v[1]
		b.pressed.connect(func(): _cam.yaw = yp.x; _cam.pitch = yp.y)
		bar.add_child(b)
	var hull := CheckBox.new()
	hull.text = "物理の船体"
	hull.focus_mode = Control.FOCUS_NONE
	hull.toggled.connect(func(on): _show_hull = on; _refresh())
	bar.add_child(hull)

	panel.position = Vector2(10, 62)
	root.add_child(panel)
	panel.ship_requested.connect(func(s, m): _spec = s; _model = m; _refresh())
	panel.funnels_changed.connect(_refresh_funnels)
	panel.funnel_tab.selected.connect(func(_i): _refresh_funnels())
	get_viewport().size_changed.connect(_fit)
	_fit()


func _btn(t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 40)
	return b


func _fit() -> void:
	var r := get_viewport().get_visible_rect().size
	var w := clampf(r.x * 0.4, 320.0, 440.0) if r.x > 700.0 else r.x - 20.0
	panel.custom_minimum_size = Vector2(w, 0)
	panel.size = Vector2(w, r.y - 72.0 if r.x > 700.0 else r.y * 0.5)
	panel.position = Vector2(10, 62) if r.x > 700.0 else Vector2(10, r.y * 0.5 - 10.0)
	# モデルが設定の陰に隠れないよう、3D は設定の横 (縦長の画面では上半分) に描く
	_svc.offset_left = w + 20.0 if r.x > 700.0 else 0.0
	_svc.offset_bottom = 0.0 if r.x > 700.0 else -r.y * 0.5


func _build_world() -> void:
	_world = Node3D.new()
	_vp.add_child(_world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.235, 0.235, 0.235)  # Blender の 3D ビューの灰色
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
	_cam.target = _pivot
	_cam.process_mode = Node.PROCESS_MODE_ALWAYS
	_world.add_child(_cam)
	_cam.current = true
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


func open() -> void:
	visible = true
	get_tree().paused = true
	get_viewport().disable_3d = true  # シミュレーターの 3D は描かない
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_refresh()


func close() -> void:
	visible = false
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	get_viewport().disable_3d = false
	get_tree().paused = false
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
		var m := _model.duplicate()  # メッシュは共有するので軽い
		m.transform = _spec.model_transform
		_shown.add_child(m)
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
	_refresh_funnels()
	_pivot.position = Vector3(0.0, 0.0, 0.0)
	if _cam.distance < 0.8 * L or _cam.distance > 4.0 * L:
		_cam.distance = 2.2 * L


## 煙突の目印 (筒を描かない煙突は半透明のオレンジ) と煙の見本を作り直す
func _refresh_funnels() -> void:
	if _funnels == null:
		return
	for c in _funnels.get_children():
		c.queue_free()
	var t := panel.funnel_tab
	_gizmo.tab = t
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
		var c := Color(a, a, a)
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
