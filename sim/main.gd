extends Node3D
## シーンをコードで組み立てる。
## 起動オプション: -- --model=パス.glb  で船の見た目を差し替え

var ocean: Ocean
var ship: Ship
var hud: Hud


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

	var cam := OrbitCamera.new()
	cam.target = ship
	add_child(cam)
	cam.make_current()
	ocean.follow(cam)

	hud = Hud.new()
	hud.ship = ship
	hud.ocean = ocean
	hud.sea_state_requested.connect(_set_sea_state)
	add_child(hud)

	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			_load_ship_model(arg.substr(8))


func _load_ship_model(path: String) -> void:
	var model := ModelLoader.load_model(path)
	if model == null:
		return
	ModelLoader.fit_to_length(model, ship.hull_length)
	ship.set_visual(model)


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
