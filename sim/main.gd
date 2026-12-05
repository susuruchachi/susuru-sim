extends Node3D
## シーンをコードで組み立てる。
## 起動オプション: -- --model=パス.glb  で船の見た目を差し替え

var ocean: Ocean
var ship: Ship
var hud: Hud
var sky: SkyTime
var quality := 1


func _ready() -> void:
	sky = SkyTime.new()
	sky.name = "Sky"
	add_child(sky)

	ocean = Ocean.new()
	ocean.name = "Ocean"
	add_child(ocean)
	sky.changed.connect(func(): ocean.set_lighting(sky.sun_dir, sky.sun_color))
	ocean.set_lighting(sky.sun_dir, sky.sun_color)
	quality = GraphicsQuality.initial()
	GraphicsQuality.apply(quality, get_viewport(), ocean, sky)

	ship = Ship.new()
	ship.name = "Ship"
	ship.ocean = ocean
	ship.position = Vector3(0, 0.5, 0)
	add_child(ship)
	ocean.track_wake(ship, ship.hull_beam, ship.hull_length)

	var cam := OrbitCamera.new()
	cam.target = ship
	add_child(cam)
	cam.make_current()
	# 海の地平線 (高さ 10 m で約 11 km、高い視点ではもっと遠い) まで見えるように
	cam.far = 60000.0
	ocean.follow(cam)

	hud = Hud.new()
	hud.ship = ship
	hud.ocean = ocean
	hud.sea_state_requested.connect(_set_sea_state)
	hud.time_requested.connect(_next_time)
	hud.quality_requested.connect(_next_quality)
	add_child(hud)
	hud.set_time_name(sky.preset_name())
	hud.set_quality_name(GraphicsQuality.NAMES[quality])
	add_child(Updater.new())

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


func _next_time() -> void:
	sky.next_preset()
	hud.set_time_name(sky.preset_name())


func _next_quality() -> void:
	quality = (quality + 1) % GraphicsQuality.NAMES.size()
	GraphicsQuality.apply(quality, get_viewport(), ocean, sky)
	GraphicsQuality.save(quality)
	hud.set_quality_name(GraphicsQuality.NAMES[quality])
