extends Node3D
## シーンをコードで組み立てる。
## 起動オプション: -- --model=パス.glb  でそのモデルの形の船にする
## 画面左上の「船のモデル」からも読み込める。

var ocean: Ocean
var ship: Ship
var hud: Hud
var cam: OrbitCamera
var model_panel: ModelPanel


func _ready() -> void:
	_make_environment()

	ocean = Ocean.new()
	ocean.name = "Ocean"
	if is_mobile():
		# スマホ・タブレット・Web は海面の格子を粗くして軽くする
		ocean.mesh_subdivisions = 150
	add_child(ocean)

	ship = Ship.new()
	ship.name = "Ship"
	ship.ocean = ocean
	ship.position = Vector3(0, 0.5, 0)
	add_child(ship)

	cam = OrbitCamera.new()
	cam.target = ship
	add_child(cam)
	cam.make_current()
	ocean.follow(cam)

	hud = Hud.new()
	hud.ship = ship
	hud.ocean = ocean
	hud.sea_state_requested.connect(_set_sea_state)
	add_child(hud)

	_make_model_panel()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model_panel.visible = true
			model_panel._load_path(arg.substr(8))


func _make_model_panel() -> void:
	model_panel = ModelPanel.new()
	model_panel.visible = false
	model_panel.position = Vector2(10, 62)
	model_panel.size = Vector2(340, 0)
	hud.add_child(model_panel)
	var b := hud.add_top_button("船のモデル", Color(0.55, 0.85, 1.0))
	b.pressed.connect(func(): model_panel.visible = not model_panel.visible)
	model_panel.ship_requested.connect(replace_ship)
	model_panel.debug_toggled.connect(func(on): ship.show_hull_debug(on))
	get_viewport().size_changed.connect(_fit_model_panel)
	_fit_model_panel()


func _fit_model_panel() -> void:
	var h := get_viewport().get_visible_rect().size.y
	model_panel.custom_minimum_size = Vector2(340, 0)
	model_panel.size = Vector2(340, minf(h - 72.0, 640.0))


## 船を作り直す (spec が null なら内蔵の船)。位置・向き・機関と舵の指令は引き継ぐ。
func replace_ship(spec: HullSpec, model: Node3D) -> void:
	var old := ship
	var s := Ship.new()
	s.name = "Ship"
	s.ocean = ocean
	s.spec = spec
	if spec and model:
		if model.get_parent():
			model.get_parent().remove_child(model)
		model.transform = spec.model_transform
		var vis := Node3D.new()
		vis.add_child(model)
		s.set_visual(vis)
	var yaw := old.global_rotation.y
	s.position = Vector3(old.global_position.x, 0.2, old.global_position.z)
	s.rotation = Vector3(0.0, yaw, 0.0)
	s.throttle_cmd = old.throttle_cmd
	s.throttle = old.throttle
	s.rudder_cmd = old.rudder_cmd
	s.rudder = old.rudder
	old.name = "OldShip"
	remove_child(old)
	old.queue_free()
	add_child(s)
	ship = s
	cam.target = s
	cam.distance = maxf(32.0, 1.7 * (spec.length_overall if spec else s.hull_length))
	hud.set_ship(s)
	if model_panel and model_panel._debug.button_pressed:
		s.show_hull_debug(true)


## スマホ・タブレット・Web (描画の軽い設定を使う)
static func is_mobile() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web")


func _set_sea_state(level: int) -> void:
	ocean.set_sea_state(level)
	hud.set_sea_level(level)


func _make_environment() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -40, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 200.0
	if is_mobile():
		# 影は近くだけ・分割を減らして軽く
		sun.directional_shadow_max_distance = 90.0
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	add_child(sun)

	var sky_mat := PhysicalSkyMaterial.new()
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_density = 0.0006
	env.fog_light_color = Color(0.7, 0.78, 0.88)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
