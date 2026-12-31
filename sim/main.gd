extends Node3D
## シーンをコードで組み立てる。
## 起動オプション: -- --model=パス.glb  でそのモデルの形の船にする
## 「メニュー」の「乗り物」からも読み込める。

var ocean: Ocean
var ship: Ship
var hud: Hud
var cam: OrbitCamera
var model_panel: ModelPanel
var vehicle_editor: VehicleEditor
var plane_editor: PlaneEditor
var rocket_editor: RocketEditor
var sky: SkyTime
var clip: ClipRecorder
var settings_panel: SettingsPanel
var storage: StorageCare
var water_fx: HullWaterFx
var prop_wash: PropWash
var damage_fx: DamageFx
var waterway: Waterway
var env_panel: EnvPanel
## 読み込んだモデルの明かり (無ければ null)
var vehicle_lights: VehicleLights
var nav_lamps: MeshInstance3D
## 煙突の煙 (無ければ null)
var funnel_smoke: FunnelSmoke
var weather: Weather
## 高い空と宇宙の世界
var space: SpaceWorld
var rocket_panel: RocketPanel
## 飛行機 (乗っている間は flight.active)
var flight: Flight
var airports: Airports
var underwater: Underwater
var autopilot: Autopilot
var tug_crew: TugCrew
var bridge_panel: BridgePanel
var horn_signals: HornSignals
var horn_panel: HornPanel
var flags: FlagSignals
var flag_panel: FlagPanel
## 砲・艦載機
var guns: NavalGuns
var air: AirGroup
var blast_fx: BlastFx
var weapon_panel: WeaponPanel
var _weapon_btn: Button
var dock_panel: DockPanel      # 宇宙の港
var voyage_panel: VoyagePanel  # 宇宙の定期航路
var arms_panel: ArmsPanel      # 宇宙船の兵装・演習
var _helm_btn: Button
## ほかの船 (AI 船)
var traffic: Traffic
var fleet: SavedFleet
var ice: IceField
## 実在の地形 (地図タイル)
var terrain: Terrain
var shelter: Shelter
var seamarks: Seamarks
var canal: PanamaCanal
## 海図の画面 (M キー / 上の「海図」)
var chart: ChartPanel
var star_map: StarMap
## 建物 (OpenStreetMap)
var buildings: Buildings
var skyline: Skyline
var landmarks: Landmarks
## 初めて起動したとき、動きが重ければ画質を自動で下げる (選んだことがあれば何もしない)
var _auto_quality := false
var _fps_wait := 4.0
var _fps_time := 0.0
var _fps_frames := 0


func _enter_tree() -> void:
	# 文字は MSDF (大きさに関係なく 1 種類の字形画像) で描く。古い Intel のドライバー (HD 520, 2017) では
	# 画面の倍率が変わるたびに字形の画像を作り直すと、文字の画像が壊れて読めなくなることがある
	var f := load(ProjectSettings.get_setting("gui/theme/custom_font", "")) as FontFile
	# フォントに無い字があると Windows の字体 (MSDF でない) を探して混ぜ、その字形画像が同じように壊れる。
	# 混ぜずに、無い字は自前のフォントを取ってきて足す (Glyphs)
	if f:
		Glyphs.setup(f)
	var glyphs := Glyphs.new()
	glyphs.name = "Glyphs"
	add_child(glyphs)


func _ready() -> void:
	RenderGuard.start(self)
	# 物理補間: 自船 (RigidBody) だけ描画フレームの間を補間する。物理 120/60 Hz と描画 30-50 fps だと
	# 1 フレームに進む刻み数が 2・3 回と揺れ、旋回中の船橋視点で船がプルプル震えて見えたため。
	# _process で動かすもの (他船・カメラ・UI など) は補間しない
	get_tree().root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	get_tree().physics_interpolation = true
	Engine.physics_jitter_fix = 0.0
	# 物理の回数/秒は画質に合わせて GraphicsQuality.apply が決める (低・スマホ・Web は 60、ほかは 120)
	var place := Geo.load_place()
	_place = place
	sky = SkyTime.new()
	sky.latitude = Geo.origin_lat
	sky.longitude = Geo.origin_lon
	sky.name = "Sky"
	add_child(sky)

	ocean = Ocean.new()
	ocean.name = "Ocean"
	add_child(ocean)
	sky.changed.connect(func():
		ocean.set_lighting(sky.light_dir, sky.light_color)
		_update_lamps())
	ocean.set_lighting(sky.light_dir, sky.light_color)
	GraphicsQuality.dyn = DynamicResolution.new()
	GraphicsQuality.dyn.name = "DynamicResolution"
	add_child(GraphicsQuality.dyn)
	GraphicsQuality.load_power()
	GraphicsQuality.load_all()
	GameSettings.load_all()
	get_viewport().size_changed.connect(func(): GraphicsQuality.apply_resolution(get_viewport()))

	waterway = Waterway.new()
	waterway.name = "Waterway"
	add_child(waterway)

	ship = Ship.new()
	ship.name = "Ship"
	ship.ocean = ocean
	ship.waterway = waterway
	ship.position = Vector3(0, 0.5, 0)
	add_child(ship)
	ocean.track_wake(ship, ship.hull_beam, ship.hull_length)
	water_fx = HullWaterFx.new()
	water_fx.name = "HullWaterFx"
	water_fx.ocean = ocean
	add_child(water_fx)
	water_fx.set_ship(ship)

	cam = OrbitCamera.new()
	cam.target = ship
	add_child(cam)
	cam.make_current()
	# 海の地平線 (高さ 10 m で約 11 km、高い視点ではもっと遠い) まで見えるように
	cam.far = 60000.0
	ocean.follow(cam)

	terrain = Terrain.new()
	terrain.name = "Terrain"
	terrain.quality = GraphicsQuality.value("terrain")
	terrain.camera = cam
	terrain.view_range = cam.far
	add_child(terrain)
	ship.terrain = terrain
	shelter = Shelter.new()
	shelter.name = "Shelter"
	shelter.terrain = terrain
	shelter.ocean = ocean
	shelter.target = ship
	add_child(shelter)
	buildings = Buildings.new()
	buildings.name = "Buildings"
	buildings.terrain = terrain
	buildings.camera = cam
	add_child(buildings)
	skyline = Skyline.new()
	skyline.name = "Skyline"
	skyline.terrain = terrain
	skyline.camera = cam
	add_child(skyline)
	buildings.plateau.skyline = skyline
	airports = Airports.new()
	airports.name = "Airports"
	airports.terrain = terrain
	airports.camera = cam
	add_child(airports)
	seamarks = Seamarks.new()
	seamarks.name = "Seamarks"
	seamarks.terrain = terrain
	seamarks.ocean = ocean
	seamarks.camera = cam
	add_child(seamarks)
	sky.changed.connect(_update_building_night)
	# 宇宙では時刻が変わらなくても空の暗さが変わるので、ときどき見直す
	var lamp_t := Timer.new()
	lamp_t.wait_time = 0.5
	lamp_t.autostart = true
	lamp_t.timeout.connect(_update_lamps)
	add_child(lamp_t)
	_update_building_night()

	hud = Hud.new()
	hud.ship = ship
	hud.ocean = ocean
	hud.waterway = waterway
	hud.view_requested.connect(_toggle_view)
	hud.binoc_requested.connect(func(): cam.set_binoc(cam.bridge and not cam.binoc))
	cam.binoc_changed.connect(func(): hud.set_binoc(cam.binoc, cam.binoc_zoom, cam.scope))
	hud.sea_state_requested.connect(_set_sea_state)
	hud.time_requested.connect(_next_time)
	hud.quality_requested.connect(_next_quality)
	add_child(hud)
	hud.set_time_name(sky.preset_name())
	add_child(Updater.new())
	_auto_quality = not GraphicsQuality.has_saved() and not OS.has_feature("editor")

	weather = Weather.new()
	weather.name = "Weather"
	weather.ocean = ocean
	weather.sky = sky
	weather.get_ship = func(): return ship
	weather.get_viewer = vehicle
	weather.message.connect(func(t): hud.toast(t))
	seamarks.weather = weather
	add_child(weather)
	weather.echo.height = terrain.height_at
	weather.echo.structures = [[buildings, 25.0], [buildings.plateau, 60.0], [buildings.real_bridges, 25.0]]

	traffic = Traffic.new()
	traffic.name = "Traffic"
	traffic.ocean = ocean
	traffic.terrain = terrain
	traffic.seamarks = seamarks
	traffic.sky = sky
	traffic.get_ship = func(): return ship
	traffic.get_viewer = vehicle
	traffic.collided.connect(func(n, kn): hud.toast("%sと衝突しました（%.1f ノット）" % [n, kn]))
	add_child(traffic)

	ice = IceField.new()
	ice.name = "IceField"
	ice.ocean = ocean
	ice.terrain = terrain
	ice.sky = sky
	ice.weather = weather
	ice.traffic = traffic
	ice.get_ship = func(): return ship
	ice.get_viewer = vehicle
	ice.message.connect(func(t): hud.toast(t, 8.0))
	add_child(ice)
	traffic.ice = ice

	var museum := MuseumShips.new()
	museum.name = "MuseumShips"
	museum.terrain = terrain
	museum.get_ship = func(): return ship
	museum.get_viewer = vehicle
	museum.approached.connect(func(t): hud.toast(t, 8.0))
	add_child(museum)

	landmarks = Landmarks.new()
	landmarks.name = "Landmarks"
	landmarks.terrain = terrain
	landmarks.sky = sky
	landmarks.get_ship = vehicle
	landmarks.approached.connect(func(t): hud.toast(t, 8.0))
	add_child(landmarks)
	_update_building_night()

	canal = PanamaCanal.new()
	canal.name = "PanamaCanal"
	canal.ocean = ocean
	# 飛行機で遠くにいて船が眠っている間は、船のいる水面ではなく海 (海抜 0 m) を基準にする
	var afloat := func(): return null if flight and flight.sleeping_ship() != null else ship
	canal.get_ship = afloat
	canal.roots = [terrain, buildings, skyline, seamarks, museum]
	canal.traffic = traffic
	canal.message.connect(func(t): hud.toast(t))
	add_child(canal)

	# 川の水面の高さ (上流ほど高い)
	var rl := RiverLevel.new()
	rl.name = "RiverLevel"
	rl.terrain = terrain
	rl.canal = canal
	rl.get_ship = afloat
	add_child(rl)

	underwater = Underwater.new()
	underwater.name = "Underwater"
	underwater.ocean = ocean
	underwater.sky = sky
	underwater.terrain = terrain
	underwater.weather = weather
	underwater.waterway = waterway
	underwater.cam = cam
	underwater.get_ship = func(): return ship
	underwater.message.connect(func(t): hud.toast(t, 6.0))
	add_child(underwater)
	prop_wash = PropWash.new()
	prop_wash.name = "PropWash"
	prop_wash.ocean = ocean
	prop_wash.terrain = terrain
	prop_wash.waterway = waterway
	prop_wash.underwater = underwater
	add_child(prop_wash)
	prop_wash.set_ship(ship)

	_make_submarine()
	apply_graphics()
	_make_model_panel()
	_make_env_panel()
	_make_bridge_panel()
	_make_weapons()
	_make_damage_panel()
	_make_sail_panel()
	_make_settings_panel()
	_make_flight()
	_make_crash_note()
	var chart_layer := CanvasLayer.new()
	chart_layer.layer = 20
	add_child(chart_layer)
	chart = ChartPanel.new()
	chart.name = "Chart"
	chart.get_ship = vehicle
	chart.bathy = terrain.bathy
	chart.traffic = traffic
	chart.fleet = fleet
	chart.autopilot = autopilot
	chart.can_order = func(): return not flight.active and not ship.flooding.sunk
	fleet.placed.connect(chart.say)
	chart_layer.add_child(chart)
	var chart_btn := hud.add_top_button("海図", Color(0.95, 0.9, 0.6))
	chart_btn.pressed.connect(chart.toggle)
	star_map = StarMap.new(flight)
	star_map.name = "StarMap"
	star_map.chart = chart
	chart_layer.add_child(star_map)
	star_map.message.connect(func(t): hud.toast(t))
	star_map.changed.connect(func(far): chart_btn.text = "星図" if far else "海図")
	chart.divert = star_map.divert
	chart.star_btn.pressed.connect(func():
		chart.visible = false
		star_map.open())
	clip = ClipRecorder.new()
	add_child(clip)
	clip.seconds = GameSettings.value("clip")
	var shot := Screenshot.new()
	shot.recorder = clip
	add_child(shot)
	shot.taken.connect(hud.flash)
	shot.finished.connect(func(t): hud.toast(t))
	hud.shot_requested.connect(shot.shoot)
	hud.add_top_button("撮影", Color(1.0, 0.75, 0.8)).pressed.connect(shot.shoot)
	# 海図は画面全体を隠すので、開いている間は後ろの 3D を描かない (電池と熱の節約)
	get_viewport().disable_3d = false
	for c: Control in [chart, star_map]:
		c.visibility_changed.connect(func():
			chart.star_btn.visible = star_map.rocket() != null
			get_viewport().disable_3d = chart.visible or star_map.visible or vehicle_editor.visible)
	chart.get_route = func(): return flight.route() if flight and flight.active else autopilot.remaining_route()
	chart.start_requested.connect(start_at)
	chart.autopilot_requested.connect(func(p):
		if flight.active:
			flight.stop_auto()
			flight.set_dest_point(p)
			flight.start_auto()
			return
		autopilot.berth_side = chart.berth_side
		autopilot.go_to(p)
		hud.toast("自動航行を始めます: " + autopilot.status))
	hud.nav.chart = chart
	hud.nav.seamarks = seamarks
	hud.nav.weather = weather
	hud.nav.terrain = terrain
	chart.rain = weather.field
	weather.field_changed.connect(func(): chart.rain = weather.field)
	_make_history()
	chart.seamarks = seamarks
	_moor_btn = hud.add_menu_button("船", "係留", Color(0.85, 0.75, 0.5), true)
	_moor_btn.pressed.connect(toggle_mooring)
	_make_place_menu(place)
	_restore_last()
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_apply_debug_args()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model_panel._load_path(arg.substr(8))


## 重さの原因を調べるための起動オプション (-- のあとに書く)
##   --no-ocean 海面を描かない  --no-shadow 影なし  --no-fx 船のまわりの波・しぶきを止める
##   --physics=60 物理の回数/秒
func _apply_debug_args() -> void:
	var args := OS.get_cmdline_user_args()
	if "--no-ocean" in args:
		for c in ocean.get_children():
			if c is MeshInstance3D:
				c.visible = false
		ocean.set_process(false)
	if "--no-shadow" in args:
		sky.set_shadows(false)
	if "--no-fx" in args:
		water_fx.process_mode = Node.PROCESS_MODE_DISABLED
		water_fx.visible = false
		prop_wash.process_mode = Node.PROCESS_MODE_DISABLED
		ocean.blast.process_mode = Node.PROCESS_MODE_DISABLED
	for a in args:
		if a.begins_with("--physics="):
			Engine.physics_ticks_per_second = int(a.substr(10))
		if a.begins_with("--hydro-every="):
			Ship.hydro_every = int(a.substr(14))


func _make_model_panel() -> void:
	model_panel = ModelPanel.new()
	vehicle_editor = VehicleEditor.new(model_panel)
	add_child(vehicle_editor)
	var b := hud.add_menu_button("船", "乗り物", Color(0.55, 0.85, 1.0), true)
	b.pressed.connect(func():
		hud.visible = false
		vehicle_editor.open()
		if model_panel.current_kind() == "ship":
			load_late_ship())
	vehicle_editor.closed.connect(func(): hud.visible = true)
	model_panel.ship_requested.connect(replace_ship)
	model_panel.place_tab.changed.connect(func(_save):
		# 走っている画面 (旗の画面) から旗を変えた: 船は作り直さず、旗だけ付け直す
		if not vehicle_editor.visible and is_instance_valid(ship) and ship.spec and flags and is_instance_valid(flags.rig):
			model_panel.places_dirty = false
			flags.rig.set_lines(model_panel.place_tab.items, ship.spec.model_transform))
	model_panel.lights_changed.connect(func(w, e):
		if is_instance_valid(vehicle_lights):
			vehicle_lights.set_strength(w, e))
	model_panel.windows_changed.connect(func():
		var md: Node3D = model_panel.model
		if is_instance_valid(ship) and ship.spec and is_instance_valid(md) and md.is_inside_tree() and md.get_parent() is Node3D:
			_make_vehicle_lights(md, md.get_parent(), ship.spec, model_panel.place_tab.items))
	model_panel.funnels_changed.connect(func():
		if is_instance_valid(funnel_smoke):
			funnel_smoke.setup(model_panel.funnel_tab.funnels, model_panel.funnel_tab.mt, GraphicsQuality.value("particles")))
	model_panel.bridge_changed.connect(func():
		_sync_view())
	_make_view_panel()
	model_panel.turn_changed.connect(func(d): ship.turn_diameter = d)
	model_panel.thrusters_changed.connect(func(c):
		ship.thruster_cfg = c
		model_panel.show_thrusters(ship))
	model_panel.show_thrusters(ship)
	model_panel.screws_changed.connect(func(c):
		ship.screw_cfg = c
		model_panel.show_screws(ship))
	model_panel.show_screws(ship)
	model_panel.room_tab.get_ship = func(): return ship
	model_panel.bulkheads_changed.connect(func(c): ship.bulkhead_cfg = c)
	model_panel.sub_changed.connect(func(c):
		ship.sub_cfg = c
		_fit_submarine())
	_fit_submarine()
	ship.turn_tuned.connect(func(): model_panel.show_turn(ship))
	if ship.turn_result.y > 0.0:
		model_panel.show_turn(ship)
	model_panel.debug_toggled.connect(func(on): ship.show_hull_debug(on))
	model_panel.get_ship_length = func(): return ship.hull_length if is_instance_valid(ship) else 50.0
	model_panel.gear_tab.get_auto_engine = func(): return EngineAudio.type_for(ship, model_panel.funnel_tab.funnels)
	BridgeConfig.on_changed = func():
		hud.telegraph.set_design(BridgeConfig.telegraph)
		hud.wheel.set_design(BridgeConfig.wheel)
		if bridge_panel:
			bridge_panel._refresh()
		model_panel.gear_changed()
	_open_last.call_deferred()


func _make_env_panel() -> void:
	env_panel = EnvPanel.new()
	env_panel.ocean = ocean
	env_panel.sky = sky
	env_panel.weather = weather
	env_panel.traffic = traffic
	env_panel.ice = ice
	env_panel.waterway = waterway
	env_panel.get_ship = func(): return ship
	env_panel.lights_changed.connect(func():
		GlowMaterials.refresh()
		if is_instance_valid(vehicle_lights):
			vehicle_lights.refresh()
		if flight and is_instance_valid(flight.lights):
			flight.lights.refresh())
	hud.add_panel(env_panel)
	hud.add_menu_button("環境", "天候・海…", Color(0.6, 0.95, 0.75)).pressed.connect(func(): hud.toggle_panel(env_panel))


func _make_history() -> void:
	var h := HistoryWeather.new()
	h.name = "HistoryWeather"
	h.weather = weather
	h.ocean = ocean
	h.sky = sky
	h.get_ship = vehicle
	h.message.connect(func(t): hud.toast(t))
	h.sea_wanted.connect(_set_sea_state)
	h.changed.connect(func(): env_panel.refresh())
	add_child(h)
	var p := HistoryPanel.new()
	p.history = h
	hud.add_panel(p)
	hud.add_menu_button("環境", "過去の天気", Color(0.7, 0.8, 1.0)).pressed.connect(func(): hud.toggle_panel(p))


func _make_bridge_panel() -> void:
	autopilot = Autopilot.new()
	autopilot.name = "Autopilot"
	autopilot.get_ship = func(): return ship
	autopilot.telegraph = hud.telegraph
	autopilot.wheel = hud.wheel
	autopilot.terrain = terrain
	autopilot.seamarks = seamarks
	autopilot.canal = canal
	autopilot.sky = sky
	autopilot.traffic = traffic
	autopilot.note.connect(func(t): hud.toast(t))
	add_child(autopilot)
	bridge_panel = BridgePanel.new()
	bridge_panel.autopilot = autopilot
	bridge_panel.telegraph = hud.telegraph
	bridge_panel.wheel = hud.wheel
	bridge_panel.weather = weather
	bridge_panel.get_ship = func(): return ship
	bridge_panel.set_thruster = func(k, on): model_panel.set_thruster(k, on)
	bridge_panel.set_split = func(on): model_panel.set_split(on)
	hud.screw_pad.touched.connect(func():
		if autopilot.mode == Autopilot.Mode.FOLLOW:
			autopilot.set_mode(Autopilot.Mode.OFF, "スクリューを動かしたので、追いかけるのをやめました")
		if autopilot.mode == Autopilot.Mode.NAV:
			autopilot.set_mode(Autopilot.Mode.OFF, "スクリューを動かしたので自動航行を切りました。「自動航行を再開」で目的地へ向かい直せます"))
	hud.add_panel(bridge_panel)
	_helm_btn = hud.add_top_button("操船", Color(1.0, 0.8, 0.45))
	_helm_btn.pressed.connect(func(): hud.toggle_panel(bridge_panel))
	hud.autopilot = autopilot
	tug_crew = TugCrew.new()
	tug_crew.name = "TugCrew"
	tug_crew.ship = ship
	tug_crew.terrain = terrain
	tug_crew.spray = water_fx.spray
	tug_crew.busy = func(): return autopilot.tugs != null and autopilot.tugs.job != ShipTugs.Job.NONE
	tug_crew.note.connect(func(t): hud.toast(t))
	add_child(tug_crew)
	hud.tug_pad.crew = tug_crew
	bridge_panel.tugs_requested.connect(_open_tug_pad)
	hud.add_menu_button("船", "タグボート", Color(1.0, 0.8, 0.45)).pressed.connect(_open_tug_pad)
	_make_horn_signals()


## 帆の画面。モデルに帆があるときだけボタンを出す
func _make_sail_panel() -> void:
	sail_panel = SailPanel.new()
	sail_panel.get_ship = func(): return ship
	sail_panel.cfg_changed = model_panel.set_sails
	hud.add_panel(sail_panel)
	_sail_btn = hud.add_menu_button("船", "帆", SailPanel.COL)
	_sail_btn.pressed.connect(func(): hud.toggle_panel(sail_panel))
	model_panel.sails_changed.connect(func(c): ship.sail_cfg = c)
	_fit_sails()


func _fit_sails(tell := false) -> void:
	_sail_btn.visible = ship.sails.on
	if not ship.sails.on:
		sail_panel.visible = false
	elif tell and ship.sails.sail_only():
		hud.toast("帆だけで走る船です。帆の操作と、機関を使うかどうかは「メニュー」→「帆」", 8.0)


## 損傷・浸水の画面と、破孔・煙・音
func _make_damage_panel() -> void:
	damage_fx = DamageFx.new()
	damage_fx.name = "DamageFx"
	damage_fx.spray = water_fx.spray
	add_child(damage_fx)
	_watch_damage(ship)
	var p := DamagePanel.new()
	p.get_ship = func(): return ship
	p.cfg_changed = model_panel.set_bulkheads
	hud.add_panel(p)
	hud.add_menu_button("船", "損傷・浸水", Color(1.0, 0.6, 0.5)).pressed.connect(func(): hud.toggle_panel(p))


func _watch_damage(s: Ship) -> void:
	damage_fx.set_ship(s)
	s.flooding.message.connect(func(t): hud.toast(t))
	s.flooding.sank.connect(func():
		autopilot.set_mode(Autopilot.Mode.OFF)
		if is_instance_valid(vehicle_lights):
			vehicle_lights.visible = false
		hud.toast("船は沈没しました。「メニュー」→「損傷・浸水」→「修理する」で引き揚げられます", 12.0))
	s.flooding.repaired.connect(func():
		if is_instance_valid(vehicle_lights):
			vehicle_lights.visible = true)


## 船の旗: ワイヤー・信号旗・画像の旗・モデルに入っている旗。parent = 船の座標の節
func _make_flags(s: Ship, parent: Node3D, items: Array, model: Node3D) -> void:
	var rig := FlagRig.new()
	rig.get_wind = func() -> Vector3: return ocean.wind_velocity()
	rig.get_velocity = func() -> Vector3: return s.linear_velocity
	rig.get_hidden = func() -> bool: return s.flooding.sunk or (s.sub.on and s.sub.under())
	parent.add_child(rig)
	var auto := func(): return model_panel.place_tab.auto_wire() if s.spec else [Vector3(0.5, 4.4, 0.6), Vector3(1.1, 1.5, 1.4)]   # 内蔵の船
	rig.setup(items, s.spec.model_transform if s.spec else Transform3D.IDENTITY, s.spec.length_overall if s.spec else s.hull_length, auto, model)
	flags.set_rig(rig)


## タグボートの画面を出す。操船の画面は閉じる (重なるので)
func _open_tug_pad() -> void:
	hud.close_panels()
	hud.tug_pad.visible = true


## 汽笛信号: 自動で鳴らす信号・他船の汽笛と、舵輪の左の「汽笛」「信号」ボタン
func _make_horn_signals() -> void:
	horn_signals = HornSignals.new()
	horn_signals.name = "HornSignals"
	horn_signals.weather = weather
	horn_signals.traffic = traffic
	horn_signals.autopilot = autopilot
	horn_signals.telegraph = hud.telegraph
	horn_signals.get_ship = func(): return ship
	horn_signals.message.connect(func(t): hud.toast(t))
	add_child(horn_signals)
	var eng := EngineAudio.new()
	eng.name = "EngineAudio"
	eng.get_ship = func(): return ship if is_instance_valid(ship) else null
	eng.get_funnels = func() -> Array: return model_panel.funnel_tab.funnels if model_panel else []
	eng.telegraph = hud.telegraph
	eng.camera = cam
	add_child(eng)
	horn_panel = HornPanel.new()
	horn_panel.signals = horn_signals
	hud.add_panel(horn_panel)
	var col := Color(1.0, 0.75, 0.6)
	var h := hud.add_side_button("汽笛", col)
	h.button_down.connect(func(): weather.horn(true))
	h.button_up.connect(func(): weather.horn(false))
	hud.add_side_button("信号", col).pressed.connect(func(): hud.toggle_panel(horn_panel))
	flags = FlagSignals.new()
	flags.name = "FlagSignals"
	flags.get_ship = func(): return ship if is_instance_valid(ship) else null
	flags.telegraph = hud.telegraph
	flags.autopilot = autopilot
	flags.traffic = traffic
	flags.sky = sky
	flags.get_tugs = func(): return tug_crew
	flags.get_guns = func(): return guns
	flags.message.connect(func(t): hud.toast(t))
	add_child(flags)
	flag_panel = FlagPanel.new()
	flag_panel.signals = flags
	flag_panel.get_tab = func(): return model_panel.place_tab if model_panel and model_panel.spec and model_panel.current_kind() == "ship" else null
	hud.add_panel(flag_panel)
	_make_flags(ship, ship, [], null)
	hud.add_menu_button("船", "旗…", Color(1.0, 0.9, 0.45)).pressed.connect(func(): hud.toggle_panel(flag_panel))


## 砲と艦載機: 舵輪の左の「兵装」ボタン (砲か飛行甲板のある船だけ) と、照準の画面
func _make_weapons() -> void:
	blast_fx = BlastFx.new()
	blast_fx.name = "BlastFx"
	blast_fx.ocean = ocean
	blast_fx.camera = cam
	add_child(blast_fx)
	guns = NavalGuns.new()
	guns.name = "NavalGuns"
	guns.ocean = ocean
	guns.terrain = terrain
	guns.traffic = traffic
	guns.fx = blast_fx
	guns.cam = cam
	add_child(guns)
	air = AirGroup.new()
	air.name = "AirGroup"
	air.ocean = ocean
	air.guns = guns
	air.fx = blast_fx
	add_child(air)
	for n in [guns, air]:
		n.message.connect(func(t): hud.toast(t, 4.0))
	guns.hit.connect(func(n, t): hud.toast(t, 4.0, "hit%d" % n.get_instance_id()))
	weapon_panel = WeaponPanel.new()
	weapon_panel.guns = guns
	weapon_panel.air = air
	weapon_panel.aim_toggled.connect(toggle_aim)
	weapon_panel.follow_pressed.connect(follow_plane)
	hud.add_panel(weapon_panel)
	_weapon_btn = hud.add_side_button("兵装", WeaponPanel.COL)
	_weapon_btn.pressed.connect(func(): hud.toggle_panel(weapon_panel))
	var av := AimView.new()
	av.guns = guns
	av.cam = cam
	hud._root.add_child(av)
	hud._root.move_child(av, 0)
	av.fire_pressed.connect(func(): guns.fire())
	av.lock_pressed.connect(guns.lock_next)
	av.unlock_pressed.connect(guns.unlock)
	av.stop_pressed.connect(toggle_aim)
	# 甲板の高さの図 (別スレッド) ができると飛行甲板が分かる
	guns.changed.connect(_weapons_ready)
	model_panel.weapons_changed.connect(func(c):
		guns.configure(c, _model_xf()))
	_weapons_for_ship()


func _model_xf() -> Transform3D:
	return ship.spec.model_transform if ship.spec else Transform3D.IDENTITY


func _weapons_for_ship() -> void:
	stop_follow()
	air.set_ship(ship)
	guns.set_ship(ship, model_panel.weapon_tab.cfg, _model_xf())


var _air_key := ""


func _weapons_ready() -> void:
	var c: Dictionary = model_panel.weapon_tab.cfg.get("air", {})
	var key := var_to_str([c, guns.deck.flight_deck, ship.get_instance_id()])
	if key != _air_key:
		_air_key = key
		air.configure(c, guns.deck.flight_deck)
	_weapon_btn.visible = guns.has_guns() or air.total > 0
	model_panel.weapon_tab.show_ship(guns, air, _model_xf())
	if not guns.aiming:
		_aim_view = false


var _aim_view := false


## N キー・「照準」: 測距儀 (無ければ船橋) の目から狙う。もう一度でやめる
func toggle_aim() -> void:
	if guns.aiming:
		guns.stop_aim()
		_place_eye()
		cam.set_binoc(false)
		return
	if not guns.has_guns():
		hud.toast("この船には砲がありません。「乗り物」の「砲・艦載機」で足せます")
		return
	stop_follow()
	hud.close_panels()
	guns.start_aim()
	_aim_view = true
	if view_index < 0:
		set_view(0)
	_place_eye()
	hud.toast("視点の真ん中の海面を狙います。「捉える」で船を狙い、「撃て」で撃ちます。「双眼鏡」で拡大", 5.0)


var _followed: Node3D


## 飛んでいる艦載機を順に追う。最後の機の次は船に戻る
func follow_plane() -> void:
	var i := air.planes.find(_followed) + 1
	if i >= air.planes.size():
		stop_follow()
		return
	if view_index >= 0:
		set_view(-1)
	if _followed == null:
		_follow_dist = cam.distance
	_followed = air.planes[i]
	cam.target = _followed
	cam.distance = 45.0


var _follow_dist := 60.0


func stop_follow() -> void:
	if _followed != null or cam.target != vehicle():
		cam.distance = _follow_dist
	_followed = null
	cam.target = vehicle()


## 画質・画面・音・操作の設定
func _make_settings_panel() -> void:
	storage = StorageCare.new()
	add_child(storage)
	settings_panel = SettingsPanel.new()
	settings_panel.storage = storage
	settings_panel.graphics_changed.connect(func():
		_auto_quality = false
		apply_graphics())
	settings_panel.settings_changed.connect(_apply_settings)
	hud.add_panel(settings_panel)
	hud.add_menu_button("画面", "設定…", Color(1.0, 1.0, 1.0)).pressed.connect(func(): hud.toggle_panel(settings_panel))
	_apply_settings()


## 画面の大きさ・視野・音量などを今の設定に合わせる
func _apply_settings() -> void:
	GameSettings.apply()
	storage.set_limit(GameSettings.cache_limit())
	if clip:
		clip.seconds = GameSettings.value("clip")
	cam.set_base_fov(GameSettings.fov())
	hud._apply_ui_scale()
	GraphicsQuality.apply_resolution(get_viewport())


## 画質の項目ごとに、最後に渡した値
var _applied := {}


## 今の画質の設定を、変わった所だけに渡す (海や地形は作り直しに時間がかかる)
func apply_graphics() -> void:
	GraphicsQuality.apply(get_viewport(), sky)
	for it in GraphicsQuality.ITEMS:
		var key: String = it[0]
		var v := GraphicsQuality.value(key)
		if _applied.get(key, -1) == v:
			continue
		_applied[key] = v
		match key:
			"ocean":
				# 海面の格子 (600 m 四方を何分割するか)。波長の短い成分波 (海況「やや波」で約 2 m) を表せる細かさ
				ocean.set_quality(v, [128, 192, 256][v])
				underwater.quality = v
			"spray":
				water_fx.fx_quality = v
				prop_wash.quality = v
				ocean.blast.quality = v
			"terrain":
				if terrain.quality != v:
					terrain.set_quality(v)
			"city":
				buildings.quality = v
				skyline.quality = v
			"marks":
				seamarks.quality = v
			"particles":
				weather.quality = v
				if is_instance_valid(funnel_smoke):
					funnel_smoke.setup(funnel_smoke.funnels, funnel_smoke.model_xf, v)
			"lights":
				if is_instance_valid(vehicle_lights):
					vehicle_lights.set_quality(v)
				if flight and is_instance_valid(flight.lights):
					flight.lights.set_quality(v)


## 船を作り直す (spec が null なら内蔵の船)。位置・向き・機関と舵の指令は引き継ぐ。
func replace_ship(spec: HullSpec, model: Node3D) -> void:
	var fly := _late_loading and flight.active   # 後回しにしていた船が届いただけ: 飛び続ける
	_late_ship = false
	_late_loading = false
	var dist := cam.distance
	if flight and flight.active and not fly:
		flight.leave()   # 乗り物の画面で船を選んだ・直した
	var old := ship
	vehicle_lights = null
	funnel_smoke = null
	var s := Ship.new()
	s.name = "Ship"
	s.ocean = ocean
	s.spec = spec
	s.turn_diameter = model_panel.turn_diameter()
	s.thruster_cfg = model_panel.thruster_cfg
	s.screw_cfg = model_panel.screw_cfg
	s.bulkhead_cfg = model_panel.bulkhead_cfg
	s.sub_cfg = model_panel.sub_cfg
	s.sail_cfg = model_panel.sail_cfg
	var fit := model_panel.place_tab.items
	if spec:
		s.place = Fittings.places(fit, spec.model_transform)
		s.bitts = Fittings.moor_points(fit, spec.model_transform)
	s.turn_tuned.connect(func(): model_panel.show_turn(s))
	s.waterway = waterway
	s.terrain = terrain
	if spec and model:
		if model.get_parent():
			model.get_parent().remove_child(model)
		model.transform = spec.model_transform
		var vis := Node3D.new()
		vis.add_child(model)
		if not model.has_meta(WindowFinder.META):
			ModelFlags.restore(model)
			WindowFinder.split(model, spec.model_transform)
			model_panel.window_card.refresh()
		_make_flags(s, vis, fit, model)
		WindowGlow.apply(model, model_panel.light_settings())
		_make_vehicle_lights(model, vis, spec, fit)
		var fv := Fittings.new()
		vis.add_child(fv)
		fv.build(fit, spec.model_transform)
		funnel_smoke = FunnelSmoke.new()
		vis.add_child(funnel_smoke)
		funnel_smoke.setup(model_panel.funnel_tab.funnels, spec.model_transform, GraphicsQuality.value("particles"))
		funnel_smoke.get_wind = func() -> Vector3: return ocean.wind_velocity()
		funnel_smoke.get_velocity = func() -> Vector3: return s.linear_velocity
		funnel_smoke.get_power = func() -> float: return 0.0 if s.sub.under() else s.screws.power()
		s.set_visual(vis)
	else:
		_make_flags(s, s, [], null)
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
	for k in SideThrusters.KEYS:
		var a := old.thrusters.get_unit(k)
		var b := s.thrusters.get_unit(k)
		if a and b:
			b.cmd = a.cmd
	ship = s
	model_panel.show_thrusters(s)
	model_panel.show_screws(s)
	_fit_submarine()
	_fit_sails(true)
	shelter.target = s
	# 航跡の幅・長さを新しい船体に合わせる (_ready で寸法が決まったあと)
	ocean.track_wake(s, s.hull_beam, s.hull_length)
	water_fx.set_ship(s)
	prop_wash.set_ship(s)
	if damage_fx:
		_watch_damage(s)
	cam.target = s
	_followed = null
	cam.distance = maxf(32.0, 1.7 * (spec.length_overall if spec else s.hull_length))
	hud.set_ship(s)
	_weapons_for_ship()
	tug_crew.set_ship(s)
	if view_panel:
		_sync_view()
	# 水深は喫水の何倍かで決めているので、新しい船の喫水に合わせ直す
	env_panel.apply_depth()
	env_panel.refresh()
	if model_panel and model_panel._debug.button_pressed:
		s.show_hull_debug(true)
	if fly:
		flight.ship_replaced()
		enter_flight(false)
		_ship_dist = cam.distance
		cam.distance = dist


# ---- 潜水艦 ----

func _make_submarine() -> void:
	sonar = Sonar.new()
	sonar.name = "Sonar"
	sonar.get_ship = func(): return ship
	sonar.traffic = traffic
	sonar.terrain = terrain
	add_child(sonar)
	torpedoes = Torpedoes.new()
	torpedoes.name = "Torpedoes"
	torpedoes.get_ship = func(): return ship
	torpedoes.traffic = traffic
	torpedoes.terrain = terrain
	torpedoes.ocean = ocean
	torpedoes.sonar = sonar
	torpedoes.message.connect(func(t): hud.toast(t))
	add_child(torpedoes)
	periscope = Periscope.new()
	periscope.name = "Periscope"
	periscope.get_ship = func(): return ship
	add_child(periscope)
	sub_panel = SubPanel.new()
	sub_panel.get_ship = func(): return ship
	sub_panel.sonar = sonar
	sub_panel.torpedoes = torpedoes
	sub_panel.scope = periscope
	sub_panel.toggle_scope = toggle_periscope
	sub_panel.get_look = _scope_bearing
	hud.add_panel(sub_panel)
	_sub_btn = hud.add_top_button("潜水艦", SubPanel.COL)
	_sub_btn.pressed.connect(func(): hud.toggle_panel(sub_panel))
	hud.add_scope_button("目標を捉える", Color(1.0, 0.85, 0.6)).pressed.connect(_scope_lock)
	hud.add_scope_button("魚雷 発射", Color(1.0, 0.5, 0.4)).pressed.connect(func(): torpedoes.fire(-1, _scope_bearing()))
	hud.add_scope_button("下ろす", SubPanel.COL).pressed.connect(toggle_periscope)


## 船のモデルの明かりを作る (窓の光らせ方を変えたときは作り直す)
func _make_vehicle_lights(model: Node3D, vis: Node3D, spec: HullSpec, fit: Array) -> void:
	if is_instance_valid(vehicle_lights):
		vehicle_lights.queue_free()
	if is_instance_valid(nav_lamps):
		nav_lamps.queue_free()
	# 「配置」で航海灯を置いてあれば、そちらを使う (二重に光らせない)
	nav_lamps = null if fit.any(func(it): return String(it.get("kind", "")).begins_with("nav_")) else NavLamps.make(NavLamps.find(model, spec.model_transform))
	if nav_lamps:
		vis.add_child(nav_lamps)
	vehicle_lights = VehicleLights.attach(model, vis, GraphicsQuality.value("lights"), Fittings.lights(fit, spec.model_transform))
	if vehicle_lights:
		var ls: Dictionary = model_panel.light_settings()
		vehicle_lights.set_strength(ls["area_w"], ls["emit_scale"])
		vehicle_lights.set_sun_elevation(sky.lamp_elevation_deg())


## 船が替わった・潜水艦の設定が変わった
func _fit_submarine() -> void:
	if cam.scope:
		set_view(-1)
	var c: Dictionary = model_panel.sub_cfg
	torpedoes.fit(ship, int(c.get("tubes", 0)))
	periscope.fit(ship, float(c.get("scope_len", 0.0)))
	if not ship.sub.message.is_connected(_sub_message):
		ship.sub.message.connect(_sub_message)
	_sub_btn.text = "潜水艦" if ship.sub.on else "魚雷"
	_sub_btn.visible = ship.sub.on or not torpedoes.tubes.is_empty()
	if not _sub_btn.visible and sub_panel.visible:
		hud.close_panels()
	sub_panel.fit()
	model_panel.show_sub(ship)


func _sub_message(t: String) -> void:
	hud.toast(t)
	if t.contains("ベント") or t.contains("ブロー"):
		SubSounds.play(self, "air", -8.0)


func _sub_key(k: int, echo: bool) -> bool:
	if ship.sub.on:
		match k:
			KEY_PAGEUP:
				sub_panel.nudge(-5.0)
				return true
			KEY_PAGEDOWN:
				sub_panel.nudge(5.0)
				return true
			KEY_N:
				if not echo:
					toggle_periscope()
				return true
	# 砲で照準しているあいだのスペースは砲 (魚雷も砲もある船)
	if k == KEY_SPACE and not torpedoes.tubes.is_empty() and not guns.aiming:
		if not echo:
			torpedoes.fire(-1, _scope_bearing())
		return true
	return false


## 潜望鏡を上げて覗く ⇔ 下ろして外の視点へ
func toggle_periscope() -> void:
	if periscope.raised:
		set_view(-1)
		return
	if not ship.sub.on:
		return
	var limit := periscope.head.y - ship.design_waterline + periscope.length
	if ship.sub.depth > limit:
		hud.toast("深すぎて潜望鏡が水面に出ません。「潜望鏡深度」(%.0f m) まで上がってください" % periscope.periscope_depth())
		return
	set_view(-1)
	hud.close_panels()
	periscope.raised = true
	cam.bridge_eye = periscope.eye()
	cam.set_scope()
	hud.set_view_name("潜望鏡", false)


## 覗いている真方位 [rad] (覗いていなければ NAN)
func _scope_bearing() -> float:
	if not cam.scope:
		return NAN
	var f := -cam.global_basis.z
	return fposmod(atan2(f.x, -f.z), TAU)


func _update_scope() -> void:
	cam.bridge_eye = periscope.eye()
	var p := cam.global_position
	var wet := p.y < ocean.height_at(p.x, p.z)
	var t := "方位 %03d°  %.1f×  深さ %.1f m" % [int(rad_to_deg(_scope_bearing())) % 360, cam.binoc_zoom, maxf(ship.sub.depth, 0.0)]
	if periscope.height < periscope.length - 0.01:
		t += "  上げています…"
	elif wet:
		t += "  (頭が水の中)"
	if sonar.target != 0:
		t += "\n" + sub_panel.target_text().replace("\n", "  ")
	hud.set_scope_text(t)


## 潜望鏡の十字にいちばん近い船を捉えて、距離・針路・速力を測る
func _scope_lock() -> void:
	var b := _scope_bearing()
	var me := Vector2(cam.global_position.x, cam.global_position.z)
	var best := deg_to_rad(5.0)
	var hit: TrafficShip = null
	for t in traffic.ships:
		var off := absf(wrapf(Sonar.bearing(me, t.pos) - b, -PI, PI))
		if off < best and t.pos.distance_to(me) < 12000.0:
			best = off
			hit = t
	if hit == null:
		hud.toast("十字の近くに船がいません")
		return
	sonar.sight(hit)
	hud.toast("%s を捉えました（%s）" % [sonar.contacts[sonar.target].name, hit.type_name])


const BRIDGE_CFG := "user://bridge_view.cfg"


## 今の視点 (-1 = 外から、0 = 船橋、1〜 = 乗り物に足した視点 ModelPanel.views)
var view_index := -1
var view_panel: ViewPanel
## 潜水艦: ソナー・魚雷・潜望鏡と、その画面
var sonar: Sonar
var torpedoes: Torpedoes
var periscope: Periscope
var sub_panel: SubPanel
var sail_panel: SailPanel
var _sail_btn: Button
var _sub_btn: Button


## 外から → 船橋 → 足した視点 … → 外から
func _toggle_view() -> void:
	if flight.active:
		flight.next_view()
		return
	set_view(view_index + 1 if view_index < model_panel.views.size() else -1)


func set_view(i: int) -> void:
	if flight and flight.active:
		return
	if periscope.raised:
		periscope.raised = false
	view_index = clampi(i, -1, model_panel.views.size())
	if view_index >= 0 and _followed != null:
		stop_follow()
	cam.bridge = view_index >= 0
	cam.set_binoc(false)
	if cam.bridge:
		_place_eye()
		cam.set_look_dir(model_panel.view_dir(view_index) if view_index > 0 else Vector3(0.0, sin(-0.05), -cos(0.05)))
		if not cam.bridge_eye_changed.is_connected(_save_eye):
			cam.bridge_eye_changed.connect(_save_eye)
		if view_index == 0:
			hud.toast("船橋からの視点です。ドラッグで見回し、ホイール・2 本指で目の高さを変えます。「視点」の右の「▼」で、好きな視点を足せます", 5.0)
	_view_changed()


func view_label() -> String:
	return "外" if view_index < 0 else model_panel.view_name(view_index)


func _view_changed() -> void:
	hud.set_view_name(view_label(), cam.bridge)
	view_panel.refresh()


## 今の視点の目の位置をカメラに入れる (向きはそのまま)
func _place_eye() -> void:
	var own := view_index > 0
	cam.eye_min = -30.0 if own else 0.5
	cam.eye_max = 500.0 if own else 80.0
	cam.bridge_eye = model_panel.view_eye(view_index) if own else _bridge_eye(ship)
	if view_index == 0 and _aim_view and guns.director_eye() != Vector3.INF:
		cam.bridge_eye = guns.director_eye()
	cam.eye_level = own and _is_off_ship(cam.bridge_eye)


## 船から離れた所か (マストの上や、舷側から少し張り出した所は船の上とみなす)
func _is_off_ship(e: Vector3) -> bool:
	var l := ship.spec.length_overall if ship.spec else ship.hull_length
	return absf(e.x) > 0.5 * ship.hull_beam + 3.0 or absf(e.z) > 0.55 * l + 3.0 or e.y > maxf(0.4 * l, 15.0)


## 視点が足された・消された・動いた、船が替わった
func _sync_view() -> void:
	if flight and flight.active:
		return
	if view_index > model_panel.views.size():
		set_view(0)
		return
	if cam.bridge and not Gizmo3D.dragging_any:
		_place_eye()
	_view_changed()


## 今見えているままを、新しい視点として足す
func add_current_view() -> void:
	var xf := ship.get_global_transform_interpolated()
	var eye := xf.affine_inverse() * cam.global_position
	# 遠くからの視点は揺れに付いていかないので、傾きを除いた姿勢を基準に覚える
	cam.eye_level = _is_off_ship(eye)
	var fr := cam.eye_frame(xf)
	eye = fr.affine_inverse() * cam.global_position
	var n := model_panel.add_view(eye, fr.basis.orthonormalized().inverse() * -cam.global_basis.z)
	if n == 0:
		hud.toast("視点は %d 個までです。使わないものを消してください" % ModelPanel.MAX_VIEWS)
		_sync_view()
		return
	set_view(n)
	var keep := "" if model_panel.views_kept() else "。次からも使うには「乗り物」画面で乗り物を保存してください"
	hud.toast("「%s」を足しました%s" % [view_label(), keep], 5.0)


func _make_view_panel() -> void:
	view_panel = ViewPanel.new()
	view_panel.panel = model_panel
	view_panel.get_view = func(): return view_index
	view_panel.view_picked.connect(set_view)
	view_panel.add_pressed.connect(add_current_view)
	view_panel.remove_pressed.connect(func():
		var i := view_index
		set_view(-1)
		model_panel.remove_view(i))
	view_panel.moved.connect(func(d: Vector3, dt: float):
		cam.walk(d * dt * clampf(0.04 * ship.hull_length, 1.5, 8.0)))
	view_panel.move_ended.connect(func(): _save_eye())
	view_panel.look_saved.connect(func():
		model_panel.set_view(view_index, cam.bridge_eye, cam.look_dir(), true)
		hud.toast("今の向きを「%s」の向きにしました" % view_label()))
	hud.add_panel(view_panel)
	hud.view_list_requested.connect(func(): hud.toggle_panel(view_panel))


## 船ごとの鍵 (全長で見分ける)
func _bridge_key(s: Ship) -> String:
	return "L%.1f" % (s.spec.length_overall if s.spec else s.hull_length)


## 船橋の目の位置。設定画面の「船橋」タブで決めてあればそれ、無ければ自動
## (ModelPanel.auto_bridge。ホイールで変えた高さは船ごとに覚える)
func _bridge_eye(s: Ship) -> Vector3:
	if _bridge_from_panel(s):
		return model_panel.bridge_eye()
	var loa := s.spec.length_overall if s.spec else s.hull_length
	var fb := s.spec.freeboard if s.spec else s.hull_freeboard
	var e := ModelPanel.auto_bridge(loa, fb)
	var cf := ConfigFile.new()
	if cf.load(BRIDGE_CFG) == OK:
		e.y = cf.get_value("eye", _bridge_key(s), e.y)
	return e


func _bridge_from_panel(s: Ship) -> bool:
	return model_panel != null and s.spec != null and model_panel.spec == s.spec and not model_panel.is_bridge_auto()


func _save_eye() -> void:
	if _aim_view and view_index == 0:
		return   # 測距儀の目は船橋の目として覚えない
	if view_index > 0:
		model_panel.set_view(view_index, cam.bridge_eye, model_panel.view_dir(view_index), true)
		return
	if _bridge_from_panel(ship):
		model_panel.set_bridge_eye(cam.bridge_eye, true)
		return
	var cf := ConfigFile.new()
	cf.load(BRIDGE_CFG)
	cf.set_value("eye", _bridge_key(ship), cam.bridge_eye.y)
	cf.save(BRIDGE_CFG)


## スマホ・タブレット・Web (描画の軽い設定を使う)
static func is_mobile() -> bool:
	return GraphicsQuality.is_mobile()


func _set_sea_state(level: int) -> void:
	ocean.set_sea_state(level)
	hud.set_sea_level(level)
	env_panel.refresh()


func _next_time() -> void:
	sky.next_preset()
	hud.set_time_name(sky.preset_name())


# 太陽の影を、カメラから見た船の範囲にぴったり合わせる。遠くから見ると、影の届く距離の端で薄れたり (fade)、
# 1 枚の影の画像が手前の何も無い海まで含んで粗くなったりして、甲板やプロムナードの影が消えていたため。
# 影の画像の区切り (split) を、船の手前端・中央・奥側に置き、船にだけ細かさを使う。
func _fit_sun_shadow() -> void:
	var sun := sky.sun
	var base := GraphicsQuality.shadow_base
	var l := ship.hull_length if not flight.active else maxf(flight.plane.spec.length, flight.plane.spec.span)
	var d := cam.distance
	var mx := clampf(d + 0.7 * l, base, 3000.0)
	var near := d - 0.5 * l < 0.25 * base
	# 画質「中」(区切り 2 つ) で境目をつなぐ設定にすると、Godot の Mobile 描画は、影の届く端の 1 割で、
	# 存在しない 3 つ目の影の画像と混ぜてしまい、海を横切る暗い帯が出る (OpenGL では起きない)。
	# 遠くから見る時は境目が船の手前の海にあるので、つながない。近い時は、端までに影を薄め切って帯を見えなくする。
	var two_split_bug := GraphicsQuality.shadow_blend and not GraphicsQuality.is_compat() \
			and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_blend_splits = GraphicsQuality.shadow_blend and (near or not two_split_bug)
	if near and two_split_bug:
		mx *= 1.15
	sun.directional_shadow_max_distance = mx
	if near:
		# 近い: 対数寄りの区切り (手前ほど細かく)。等間隔寄りだと 2 段目以降で窓枠などの細かい影が急に消え、船の途中で途切れて見える
		var sp: Array[float] = []
		for i in [1, 2, 3]:
			var u: float = 2.0 + (mx - 2.0) * i / 4.0
			var lg: float = 2.0 * pow(mx / 2.0, i / 4.0)
			sp.append(lerpf(u, lg, 0.85) / mx)
		sun.directional_shadow_split_1 = sp[0]
		sun.directional_shadow_split_2 = sp[1]
		sun.directional_shadow_split_3 = sp[2]
		sun.directional_shadow_fade_start = 0.7 if two_split_bug else 0.8
		return
	var s1 := clampf((d - 0.5 * l) / mx, 0.02, 0.9)
	var s2 := clampf(d / mx, s1 + 0.01, 0.95)
	sun.directional_shadow_split_1 = s1
	sun.directional_shadow_split_2 = s2
	sun.directional_shadow_split_3 = clampf((d + 0.35 * l) / mx, s2 + 0.01, 0.98)
	sun.directional_shadow_fade_start = 0.97


## F キー: 押している間、汽笛を鳴らす
var _moor_btn: Button
var warp: TimeWarp
## 出発地点へ移したあと、陸の上でないかを調べる残り時間 [s]
var _start_check := 0.0
var _place := 0
var _last_t := 5.0


## 係留 ⇔ 離岸 (K キー / 係留ボタン)
func toggle_mooring() -> void:
	if ship.sub.under():
		hud.toast("潜航中は係留できません")
		return
	if ship.mooring.moored:
		ship.mooring.release()
		hud.toast("索を放しました (離岸)。機関と舵で岸壁から離れてください")
	else:
		var err := ship.mooring.moor(ship, terrain)
		if err != "":
			hud.toast(err)
		else:
			hud.toast("%s舷を岸壁に係留しました。ウインチで巻いて寄せます (隙間 %.0f m)" % [
				"右" if ship.mooring.side > 0 else "左", ship.mooring.gap])
	_moor_btn.text = "離岸" if ship.mooring.moored else "係留"


## 海図で選んだ地点 (世界の点) から出発する。向きはそのまま、止まった状態から
func start_at(p: Vector3) -> void:
	if flight.active:
		var fw := -flight.plane.global_basis.z
		flight.start_air(p, 1000.0, Vector3(fw.x, 0.0, fw.z).normalized() if Vector2(fw.x, fw.z).length() > 0.1 else Vector3.FORWARD)
		return
	var h := terrain.height_at(p)
	var at := Geo.to_latlon(p)
	if IceShelf.inside(at.x, at.y):
		hud.toast("そこは棚氷 (船が入れない氷) です。海の上を選んでください")
		return
	if not is_nan(h) and h > 0.0:
		hud.toast("そこは陸です。海の上を選んでください")
		return
	ship.mooring.release()
	if ship.flooding.sunk:
		ship.repair()
	_moor_btn.text = "係留"
	ship.sub.reset()
	var xf := ship.global_transform
	xf.origin = Vector3(p.x, 0.2, p.z)
	xf.basis = Basis(Vector3.UP, ship.global_rotation.y)
	ship.global_transform = xf
	PhysicsServer3D.body_set_state(ship.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	ship.linear_velocity = Vector3.ZERO
	ship.angular_velocity = Vector3.ZERO
	ship.reset_physics_interpolation()
	ship.throttle_cmd = 0.0
	ship.throttle = 0.0
	ship.screws.reset()
	ocean.track_wake(ship, ship.hull_beam, ship.hull_length)
	chart.clear_track()
	hud.nav.clear_track()
	if Vector2(p.x, p.z).length() > Geo.REBASE_DIST:
		rebase_world(p)
		p = ship.global_position
	_start_check = 20.0
	var ll := Geo.to_latlon(p)
	hud.toast("%s %.4f° %s %.4f° から出発します" % ["北緯" if ll.x >= 0.0 else "南緯", absf(ll.x), "東経" if ll.y >= 0.0 else "西経", absf(ll.y)])


## 自船が原点から離れたら、原点を自船の所へ移す (Geo の「浮動原点」)。
## 世界の座標を覚えているノード (geo_rebase を持つもの) を、物理の刻みの始めに一度に全部直す
func _physics_process(_delta: float) -> void:
	if ship == null or space and space.active:
		return   # 宇宙では、原点は宇宙船が動かす
	var v := vehicle()
	var p: Vector3 = v.global_position
	if p.is_finite() and Vector2(p.x, p.z).length() > Geo.rebase_dist(v.linear_velocity.length() * TimeWarp.now if flight.active or TimeWarp.now > 1.0 else 0.0):
		rebase_world(p)


## 時間の早送り: ふだんのボタンは「時間 ×1」だけ。押すたびに速くなり、早送り中は遅くするボタンも出る
func _make_warp() -> void:
	warp = TimeWarp.new()
	warp.name = "TimeWarp"
	warp.main = self
	add_child(warp)
	var col := Color(0.7, 1.0, 0.95)
	# ◀ は右に出す (左に出すと、続けて押したときに「時間」のボタンの場所へずれてきて、押し間違える)
	var b := hud.add_top_button("時間 ×1", col)
	b.pressed.connect(func(): warp.next(1))
	var slow := hud.add_top_button("◀", col)
	slow.visible = false
	slow.pressed.connect(func(): warp.next(-1))
	warp.changed.connect(func():
		# 宇宙船は自分の「時間」のボタンを持つ
		var space_craft := flight.active and flight.plane is Rocket
		b.visible = not space_craft
		slow.visible = warp.want > 1.0 and not space_craft
		if b.text != warp.label():
			b.text = warp.label())


## 今乗っているもの (飛んでいれば飛行機、ふだんは船)
func vehicle() -> Node3D:
	return flight.plane if flight and flight.active and is_instance_valid(flight.plane) else ship


## 前回が途中で落ちていたら知らせ、今回の様子を書き始める
func _make_crash_note() -> void:
	var t := CrashNote.text(CrashNote.take())
	if t != "":
		hud.toast(t, 15.0)
	var n := CrashNote.new()
	n.info = func() -> Dictionary:
		var plane := flight.active or vehicle_editor.visible and (plane_editor.active or rocket_editor.active)
		return {"craft": flight.craft_name() if plane else model_panel._name.text,
			"scene": "乗り物の画面" if vehicle_editor.visible else ("飛行中" if flight.active else "航行中")}
	add_child(n)


## 飛行機: 「メニュー」→「飛行機」の画面、計器、ほかの画面とのつなぎ
func _make_flight() -> void:
	flight = Flight.new()
	flight.name = "Flight"
	flight.main = self
	add_child(flight)
	flight.message.connect(func(t): hud.toast(t))
	var fh := FlightHud.new()
	fh.name = "FlightHud"
	fh.flight = flight
	hud._root.add_child(fh)
	hud._root.move_child(fh, 0)
	flight.hud = fh
	weather.lightning.struck.connect(func():
		hud.toast("機体に雷が落ちました。電気は外板を流れて抜けたので、そのまま飛べます", 5.0)
		if weather.lightning.mode == 0:
			var tw := create_tween()   # 計器が一瞬またたく
			for a in [0.3, 1.0, 0.45, 1.0]:
				tw.tween_property(fh, "modulate:a", a, 0.09))
	hud.flight = flight
	var p := FlightPanel.new()
	p.flight = flight
	p.panel = model_panel
	hud.add_panel(p)
	plane_editor = PlaneEditor.new(flight, model_panel)
	vehicle_editor.add_craft(plane_editor)
	rocket_editor = RocketEditor.new(flight, model_panel)
	vehicle_editor.add_craft(rocket_editor)
	space = SpaceWorld.new()
	space.name = "Space"
	space.main = self
	add_child(space)
	fleet = SavedFleet.new()
	fleet.name = "SavedFleet"
	fleet.main = self
	fleet.traffic = traffic
	fleet.message.connect(func(t): hud.toast(t, 6.0))
	add_child(fleet)
	env_panel.fleet = fleet
	env_panel.refresh()
	arms_panel = ArmsPanel.new()
	arms_panel.flight = flight
	hud.add_panel(arms_panel)
	dock_panel = DockPanel.new()
	dock_panel.flight = flight
	hud.add_panel(dock_panel)
	voyage_panel = VoyagePanel.new()
	voyage_panel.flight = flight
	hud.add_panel(voyage_panel)
	var rp := RocketPanel.new()
	rocket_panel = rp
	rp.flight = flight
	rp.panel = model_panel
	hud.add_panel(rp)
	hud.add_menu_button("船", "宇宙船", Color(0.75, 0.8, 1.0)).pressed.connect(func(): hud.toggle_panel(rp))
	hud.add_menu_button("船", "飛行機", Color(0.6, 1.0, 0.75)).pressed.connect(func(): hud.toggle_panel(p))
	# 「乗り物」の画面で開いた飛行機は、その画面のまま直す。「この飛行機で飛ぶ」でそのまま飛び始める
	for e: PlaneEditor in [plane_editor, rocket_editor]:
		e.fly_wanted.connect(func(w):
			flight.keep_peek()
			vehicle_editor.close()
			hud.close_panels()
			flight.start_from(w))
	model_panel.plane_picked.connect(func(path, bytes, fname):
		var k := "spacecraft" if model_panel.current_kind() == "spacecraft" or RocketBuilder.is_tb3(fname) else "plane"
		if vehicle_editor.visible:
			if flight.keep_settings:
				k = model_panel.current_kind()
			await _open_craft_page(k)
		await flight.open_model(path, bytes, fname, {}, k)
		# 前のフライトシムのファイルは、読むまで種類が分からない
		if vehicle_editor.visible and flight.type == "" and model_panel.current_kind() in ModelPanel.CRAFT:
			model_panel.reset_kind(flight.picked_kind()))
	model_panel.plane_opened.connect(func(r):
		if vehicle_editor.visible:
			await _open_craft_page(Flight.kind_of(r))
		flight.choose_record(r))
	model_panel.plane_deleted.connect(func(id):
		if flight.record.get("id") == id:
			flight.record["rev"] = 0)  # 消した飛行機を、次の自動保存で戻さない
	model_panel.plane_updated.connect(func(r):
		if flight.type == "" and flight.record.get("id") == r.id:
			flight.choose_record(r))
	_make_warp()


## 「乗り物」の画面を、飛行機・宇宙船 (kind) の設定で開く
func open_craft_editor(kind: String) -> void:
	hud.close_panels()
	hud.visible = false
	model_panel.reset_kind(kind)
	vehicle_editor.open()


## 直しかけを残してから、飛行機・宇宙船のページに替える
func _open_craft_page(kind: String) -> void:
	await plane_editor.flush()
	await rocket_editor.flush()
	model_panel.reset_kind(kind)


## 飛行機に乗った (first: 船から乗り換えた)
func enter_flight(first: bool) -> void:
	if first:
		if periscope.raised:
			periscope.raised = false
		if guns.aiming:
			guns.stop_aim()
		autopilot.set_mode(Autopilot.Mode.OFF)
		if view_index >= 0:
			view_index = -1
			cam.bridge = false
		_ship_dist = cam.distance
	_followed = null
	cam.target = flight.plane
	hud.nav.set_ship(flight.plane)
	hud.nav.clear_track()
	chart.clear_track()
	hud.set_flying(true)
	_helm_btn.visible = false
	_sub_btn.visible = false


var _ship_dist := 60.0


## 船に戻った
func leave_flight() -> void:
	hud.set_flying(false)
	_helm_btn.visible = true
	_sub_btn.visible = ship.sub.on or not torpedoes.tubes.is_empty()
	hud.nav.set_ship(ship)
	hud.nav.clear_track()
	chart.clear_track()
	cam.target = ship
	cam.distance = _ship_dist
	cam.bridge = false
	cam.to_free()
	cam.look_top = 0.9
	view_index = -1
	_view_changed()


func rebase_world(p: Vector3) -> void:
	var sh := Geo.rebase(p)
	SeaRoutes.rebase(sh)
	propagate_call("geo_rebase", [sh])
	# 太陽・月・星の高さと街明かりは今いる所で決まる
	sky.set_place(Geo.origin_lat, Geo.origin_lon)


## 地形が読めたら、船が陸の上にいないか調べて、いれば近くの海へ移す
func _check_start(delta: float) -> void:
	if _start_check <= 0.0 or flight.active:
		return
	_start_check -= delta
	var o := ship.global_position
	# 棚氷の奥 (前は海として走れた): 真北の、棚氷の外の海へ
	var ll := Geo.to_latlon(o)
	if IceShelf.inside(ll.x, ll.y):
		start_at(Geo.to_world(IceShelf.way_out(ll.x, ll.y), ll.y))
		_start_check = 60.0
		hud.toast("棚氷 (船が入れない氷) の上だったので、外の海へ移しました")
		return
	# 粗いタイル (海外の Terrarium は海岸線が粗い) では決めない
	if not terrain.has_fine_height(o, Terrain.MASK_MIN_Z):
		return
	var h := terrain.height_at(o)
	if is_nan(h) or h <= 0.0:
		return
	var r := ship.hull_length * 0.6 + 10.0
	while r < 3000.0:
		for i in 16:
			var a := TAU * i / 16.0
			var q := o + Vector3(cos(a), 0.0, sin(a)) * r
			var hq := terrain.height_at(q)
			if not is_nan(hq) and hq <= 0.0:
				_start_check = 0.0
				start_at(q)
				hud.toast("陸の上だったので近くの海へ移しました")
				return
		r *= 1.4


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and warp and not (flight.active and flight.plane is Rocket):
		# 日本語キーボードでは「-」の右が「^」
		var d := -1 if event.keycode in [KEY_MINUS, KEY_KP_SUBTRACT] else 1 if event.keycode in [KEY_EQUAL, KEY_ASCIICIRCUM, KEY_PLUS, KEY_KP_ADD] else 0
		if d != 0:
			warp.next(d)
			get_viewport().set_input_as_handled()
			return
	if flight and flight.active:
		return   # 飛行機のキーは Hud から Flight へ
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_K:
		toggle_mooring()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and _sub_key(event.keycode, event.echo):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and autopilot:
		match event.keycode:
			KEY_P:
				autopilot.set_mode(Autopilot.Mode.OFF if autopilot.mode != Autopilot.Mode.OFF else Autopilot.Mode.HEADING)
				hud.toast("自動操船: " + autopilot.mode_name())
			KEY_COMMA:
				autopilot.nudge(-1.0)
			KEY_PERIOD:
				autopilot.nudge(1.0)
			_:
				pass
		if event.keycode in [KEY_P, KEY_COMMA, KEY_PERIOD]:
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_N, KEY_I, KEY_SPACE]:
		match event.keycode:
			KEY_N: toggle_aim()
			KEY_I: guns.lock_next()
			_: guns.fire()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.keycode == KEY_F and not event.echo:
		weather.horn(event.pressed)
		get_viewport().set_input_as_handled()


## 前回閉じる直前の位置・向きに船を置き、途中だった自動航行の目的地を戻す (_ready の終わりに 1 回)
func _restore_last() -> void:
	var l := Geo.last
	if l.is_empty():
		return
	var xf := ship.global_transform
	xf.basis = Basis(Vector3.UP, float(l.get("yaw", 0.0)))
	ship.global_transform = xf
	ship.reset_physics_interpolation()
	_start_check = 20.0   # 陸の上 (地形が変わった・岸壁に乗り上げていた) なら近くの海へ
	var dl: float = l.get("dest_lat", NAN)
	var dn: float = l.get("dest_lon", NAN)
	if is_finite(dl) and is_finite(dn):
		autopilot.resume_target = Geo.to_world(dl, dn)
		autopilot.changed.emit()
		if FlightMemory.read().is_empty():
			hud.toast("前回の続きから。「操船」の「自動航行を再開」で目的地へ向かえます")


## 後回しにした船 (前回の飛行の続きから始めて、船が遠いとき)。近づくか船に戻るときに読む。
## 船と飛行機のモデルを両方読むとメモリが足りなくなる端末があるため
var _late_ship := false
var _late_loading := false


## 起動したとき: 前回の乗り物を開く。飛行機に乗っていたなら、その続きから
func _open_last() -> void:
	var d := flight.take_last() if DisplayServer.get_name() != "headless" else {}
	if d.is_empty():
		model_panel.autoload_last()
		return
	var p := Geo.to_world(d.lat, d.lon)
	if d.get("where") == "deck" or Vector2(p.x, p.z).distance_to(Vector2(ship.global_position.x, ship.global_position.z)) < Flight.WAKE_R:
		# 船のそばにいた: 船が先 (甲板に置くには船の形が要る)
		await model_panel.autoload_last()
		while model_panel.settling() and model_panel._task >= 0:
			await get_tree().process_frame
		await get_tree().process_frame
	else:
		_late_ship = true
	await flight.resume_last()
	if not flight.active:
		load_late_ship()


func load_late_ship() -> void:
	if not _late_ship or _late_loading:
		return
	_late_loading = true
	await model_panel.autoload_last()
	if not model_panel.settling():   # 保存した船が無い・読めなかった
		_late_ship = false
		_late_loading = false


## 位置・向き・自動航行の目的地を覚える。スマホは閉じる処理なしで落とされることがあるので 5 秒ごとにも
func _save_last(ending := false) -> void:
	# テストや画面なしの実行では覚えない (次の実行の始まりが変わってしまう)
	# (終了の途中で船が先に外れたあとは、位置が原点に見えるので覚えない)
	if ship == null or not ship.is_inside_tree() or autopilot == null or DisplayServer.get_name() == "headless":
		return
	if flight:
		flight.remember_now(ending)
	var p := ship.global_position
	if not p.is_finite():
		return
	var ll := Geo.to_latlon(p)
	var v := {"lat": ll.x, "lon": ll.y, "yaw": ship.global_rotation.y}
	var far = flight.sleeping_ship() if flight else null
	if far != null:   # 飛行機で遠くにいる: 眠っている船の場所
		v = {"lat": far.x, "lon": far.y, "yaw": far.z}
	if autopilot.resume_target.is_finite():
		var d := Geo.to_latlon(autopilot.resume_target)
		v["dest_lat"] = d.x
		v["dest_lon"] = d.y
	Geo.save_last(_place, v)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_EXIT_TREE:
		_save_last(true)


func _process(delta: float) -> void:
	_check_start(delta)
	if cam and cam.scope:
		_update_scope()
	_last_t -= delta
	if _last_t <= 0.0:
		_last_t = 5.0
		_save_last()
	_perf_log(delta)
	if _followed != null and (not is_instance_valid(_followed) or not _followed in air.planes):
		stop_follow()
	if cam:
		var alt := space.eye_alt() if space else cam.global_position.y
		sky.set_viewer_altitude(alt)
		# 見える所の遠さ: 海面近くは 60 km (遠くの山が見える)、高い所からは水平線 (√(2Rh)) の先まで
		cam.far = clampf(sqrt(2.0 * 6371000.0 * maxf(alt, 0.0)) + 30000.0, 60000.0, 1500000.0) if not (space and space.active) else 200000.0 if Solar.away() else 100000.0
		terrain.view_range = minf(cam.far, 250000.0)
	# 遠くから見ても船の上の影 (甲板・プロムナード) が消えないよう、影の届く距離をカメラから船の向こう端までに広げる
	if ship and cam:
		_fit_sun_shadow()
	if not _auto_quality:
		return
	# 読み込み直後のもたつきは数えない。5 秒の平均が 1 秒 28 コマ未満なら 1 段下げる
	if _fps_wait > 0.0:
		_fps_wait -= delta
		return
	_fps_time += delta
	_fps_frames += 1
	if _fps_time < 5.0:
		return
	var fps := _fps_frames / _fps_time
	_fps_time = 0.0
	_fps_frames = 0
	_fps_wait = 2.0
	if fps >= (28.0 if Engine.max_fps <= 0 else minf(28.0, Engine.max_fps * 0.8)) or GraphicsQuality.preset == 0:
		_auto_quality = false
		return
	GraphicsQuality.set_preset(GraphicsQuality.preset - 1)
	apply_graphics()
	settings_panel.refresh()
	hud.toast("動きが重いので画質を「%s」にしました（%d コマ/秒）。「メニュー」の「設定」で変えられます" % [GraphicsQuality.preset_name(), int(fps)])


## G キー: 低 → 中 → 高
func _next_quality() -> void:
	_auto_quality = false
	GraphicsQuality.set_preset((GraphicsQuality.preset + 1) % GraphicsQuality.NAMES.size())
	apply_graphics()
	settings_panel.refresh()
	hud.toast("画質: " + GraphicsQuality.preset_name(), 2.0)


# 重さの記録: Web は URL に ?perf、PC は -- --perf で、3 秒ごとにコンソールへ出す
var _perf_on := -1
var _perf_t := 0.0
var _perf_n := 0
var _perf_proc := 0.0
var _perf_phys := 0.0
var _perf_rcpu := 0.0
var _perf_gpu := 0.0


func _perf_log(delta: float) -> void:
	if _perf_on < 0:
		_perf_on = 1 if "--perf" in OS.get_cmdline_user_args() else 0
		if OS.has_feature("web"):
			var q = JavaScriptBridge.eval("location.search", true)
			if q is String and "perf" in q:
				_perf_on = 1
	if _perf_on == 0:
		return
	var vp := get_viewport().get_viewport_rid()
	_perf_t += delta
	_perf_n += 1
	_perf_proc += Performance.get_monitor(Performance.TIME_PROCESS)
	_perf_phys += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
	_perf_rcpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
	_perf_gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
	if _perf_t < 3.0:
		return
	var n := float(_perf_n)
	print("PERF fps %.1f  process %.2f ms  physics %.2f ms  render_cpu %.2f ms  gpu %.2f ms  q %d  3D %s" % [
		n / _perf_t, _perf_proc / n * 1000.0, _perf_phys / n * 1000.0, _perf_rcpu / n, _perf_gpu / n,
		GraphicsQuality.preset, GraphicsQuality.render_size(get_viewport())])
	_perf_t = 0.0
	_perf_n = 0
	_perf_proc = 0.0
	_perf_phys = 0.0
	_perf_rcpu = 0.0
	_perf_gpu = 0.0


## 船・飛行機・宇宙船の明かりを、空の暗さに合わせて点ける
func _update_lamps() -> void:
	var deg := sky.lamp_elevation_deg()
	GlowMaterials.set_sun_elevation(deg)
	if is_instance_valid(vehicle_lights):
		vehicle_lights.set_sun_elevation(deg)
	if flight and is_instance_valid(flight.lights):
		flight.lights.set_sun_elevation(deg)


## 夜は建物の窓に明かりを点ける (日の入りから薄明の間に少しずつ)
func _update_building_night() -> void:
	var night := 1.0 - smoothstep(-6.0, 2.0, sky.sun_elevation_deg())
	buildings.set_night(night)
	skyline.set_night(night)
	if airports:
		airports.set_night(night)
	if landmarks:
		landmarks.set_night(night)
	RenderingServer.global_shader_parameter_set("town_night", night)
	# 灯台・灯浮標は日没から日の出まで点く (昼は見えない)
	Seamarks.set_on(night)


## 「場所」: 船を出す海を選ぶ (選ぶと世界を作り直す)
func _make_place_menu(current: int) -> void:
	var b := hud.add_menu_button("船", "場所…", Color(0.7, 0.95, 0.85))
	b.tooltip_text = Geo.PLACES[current].name
	var pm := PopupMenu.new()
	for i in Geo.PLACES.size():
		pm.add_radio_check_item(Geo.PLACES[i].name, i)
		pm.set_item_checked(i, i == current)
	pm.add_theme_font_size_override("font_size", 20)
	b.add_child(pm)
	b.pressed.connect(func():
		pm.position = Vector2i(b.get_screen_position() + Vector2(0, b.size.y))
		pm.popup())
	pm.id_pressed.connect(func(i: int):
		if i == current:
			return
		Geo.save_place(i)
		get_tree().reload_current_scene.call_deferred())
