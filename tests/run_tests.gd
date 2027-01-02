extends SceneTree
## ヘッドレスで物理を確認するテスト。
##   godot --headless --path . -s tests/run_tests.gd
##   1 組だけ: 後ろに -- --group=2 (1〜4)。試験を選ぶ: -- --test=test_guns,test_wind
## 失敗すると終了コード 1。

## 試験の組。CI では組ごとに別のマシンで同時に走らせる (.github/workflows/tests.yml)。
## 重い試験 (物理を長く進めるもの) は時間がそろうように分けてある。新しい試験もどれかの組に入れる
const GROUPS := [
	["test_fast_flight", "test_core", "test_main_compiles", "test_ios_pick_model_file", "test_top_shift", "test_telemetry_fold", "test_vehicle_library", "test_sister_ships", "test_model_swap", "test_vehicle_bundle", "test_model_bulb_and_appendages",
		"test_rudder_prop_parts", "test_gizmo", "test_fittings", "test_silos", "test_signal_flags", "test_flag_wires", "test_model_flags", "test_draco", "test_city_tile", "test_real_bridges", "test_city_style", "test_i3s", "test_srb", "test_landmarks", "test_museum_ships", "test_collada", "test_split_hull_import", "test_big_model_turn",
		"test_auto_normal_map", "test_model_images", "test_crash_note", "test_traffic", "test_formation", "test_saved_fleet", "test_bridge", "test_nav_rules",
		"test_collision_avoider", "test_river_traffic", "test_autopilot_turn_circle", "test_autopilot_resume", "test_autopilot_unjam", "test_autopilot_turn_room", "test_autopilot_berth_side", "test_global_route", "test_bridge_gear", "test_engine_sound",
		"test_views", "test_steady_views", "test_chart_world", "test_chart_contacts", "test_editor_pages", "test_weather_radar", "test_history_weather", "test_night_sky", "test_horn_signals", "test_horn_echo", "test_lightning", "test_lightning_hits_plane", "test_power_setting", "test_screenshot_file", "test_clip", "test_storage_care", "test_graphics_detail", "test_lane_router", "test_detour_slices", "test_sea_routes",
		"test_route_land", "test_route_river", "test_floating_origin", "test_route_water_map",
		"test_buoy_channels", "test_route_shoal", "test_route_tidal_flat", "test_route_breakwater", "test_route_river_to_river", "test_route_river_center", "test_route_narrow_gate", "test_sea_ice"],
	["test_ballistics", "test_weapon_rig", "test_named_gun_bones", "test_gun_clear", "test_guns", "test_air_group", "test_flooding", "test_flood_rooms", "test_flood_overtop", "test_traffic_sinking", "test_turn_setting", "test_side_thrusters", "test_prop_wash", "test_hull_wash", "test_water_blast", "test_tug_crew", "test_restricted_water", "test_mooring", "test_wind", "test_sails", "test_torpedo", "test_ice_ship", "test_autopilot_iceberg"],
	["test_model_import", "test_panama_canal", "test_seaplane", "test_seaplane_pilot", "test_float_fit"],
	["test_grounding", "test_autopilot_avoids", "test_follow_ship", "test_tugs", "test_bg_fire_frees_data", "test_ship_dozes_in_flight", "test_orbit", "test_saturn", "test_gravity_ship", "test_craft_sea", "test_solar", "test_trip", "test_space_sim_carry", "test_side_turrets", "test_entry_shell", "test_craft_tips", "test_airless_fx", "test_field_wake", "test_land_no_sea", "test_space_arms", "test_space_dock", "test_iss", "test_space_voyage", "test_thunderbird3", "test_stars_far", "test_star_map", "test_star_map_contacts"],
	["test_flight_memory", "test_airplane", "test_airplane_landing", "test_airplane_controls", "test_airplane_no_speed_cap", "test_plane_pilot", "test_plane_vtol", "test_plane_fx", "test_flight_hud_text", "test_aircraft_analyzer", "test_airports", "test_ice_shelf", "test_day_lights", "test_window_glow", "test_nav_lamps", "test_sync_guard", "test_sync_big_model", "test_flight_sim_pack", "test_gear_model", "test_plane_bones", "test_ship_sim_carry", "test_plane_config", "test_plane_thrust_line", "test_tail_bumper", "test_screws", "test_warp_ship", "test_warp_plane", "test_multi_touch", "test_sub_parts", "test_submarine", "test_underwater"],
]

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(name: String, ok: bool, detail := "") -> void:
	print(("PASS " if ok else "FAIL ") + name + ("  " + detail if detail != "" else ""))
	if not ok:
		failures += 1


func make_world(sea: int) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var ocean := Ocean.new()
	ocean.set_sea_state(sea)
	# 風の試験以外は無風 (凪でも弱い風が吹いている)
	ocean.wind_override = 0.0
	world.add_child(ocean)
	var ship := Ship.new()
	ship.ocean = ocean
	ship.position = Vector3(0, 1.5, 0)
	world.add_child(ship)
	return [world, ocean, ship]


func steps(n: int) -> void:
	for i in n:
		await physics_frame


## 旋回試験: 直進から舵いっぱい。縦距 (90°回頭時の前進距離)、旋回径 (180°回頭時の横距離)、
## 定常旋回での横流れ角・速力比・横傾斜を返す
func turning_test(ship: Ship) -> Dictionary:
	var hz := Engine.physics_ticks_per_second
	var p0 := ship.global_position
	var fwd0 := -ship.global_transform.basis.z
	var right0 := ship.global_transform.basis.x
	var u0 := ship.linear_velocity.length()
	var h_prev: float = ship.info().heading_deg
	var turned := 0.0
	var out := {"advance": 0.0, "tactical": 0.0, "turned": 0.0, "drift": 0.0, "speed_ratio": 0.0, "heel": 0.0, "u0": u0}
	ship.rudder_cmd = 1.0
	for i in hz * 120:
		await physics_frame
		var h: float = ship.info().heading_deg
		turned += wrapf(h - h_prev, -180.0, 180.0)
		h_prev = h
		var d := ship.global_position - p0
		if out.advance == 0.0 and turned >= 90.0:
			out.advance = d.dot(fwd0)
		if turned >= 180.0 and out.tactical == 0.0:
			out.tactical = d.dot(right0)
		if turned >= 540.0:
			break
	# 定常旋回 (1回転半したあと) の値を数秒平均する
	var n := 0
	for i in hz * 4:
		await physics_frame
		var inf := ship.info()
		out.drift += absf(inf.drift_deg)
		out.heel += inf.roll_deg  # 正 = 左舷へ傾く (右旋回の外側)
		out.speed_ratio += ship.linear_velocity.length() / u0
		n += 1
	out.drift /= n
	out.heel /= n
	out.speed_ratio /= n
	out.turned = turned
	ship.rudder_cmd = 0.0
	return out


## 乗り物の設定で決めた旋回径 (全長の倍数) のとおりに、本体の船が回る。船は離して同時に走らせる
func test_turn_setting() -> void:
	var w := make_world(0)
	var hz := Engine.physics_ticks_per_second
	var ships: Array[Ship] = [w[2]]
	for i in 2:
		var s := Ship.new()
		s.ocean = w[1]
		s.position = Vector3(2000.0 * (i + 1), 1.5, 0.0)
		w[0].add_child(s)
		ships.append(s)
	var want := [1.5, 4.0, 8.0]
	for i in 3:
		ships[i].turn_diameter = want[i]
		ships[i].throttle_cmd = 1.0
	await steps(hz * 40)
	var p0: Array = ships.map(func(s): return s.global_position)
	var right0: Array = ships.map(func(s): return s.global_transform.basis.x)
	var h_prev: Array = ships.map(func(s): return s.info().heading_deg)
	var turned := [0.0, 0.0, 0.0]
	var got := [0.0, 0.0, 0.0]
	for s in ships:
		s.rudder_cmd = 1.0
	for t in hz * 90:
		await physics_frame
		for i in 3:
			var h: float = ships[i].info().heading_deg
			turned[i] += wrapf(h - h_prev[i], -180.0, 180.0)
			h_prev[i] = h
			if turned[i] >= 180.0 and got[i] == 0.0:
				got[i] = (ships[i].global_position - p0[i]).dot(right0[i]) / ships[i].hull_length
		if got.min() > 0.0:
			break
	for i in 3:
		check("旋回径の設定 %.1f 倍のとおりに回る (±15%%)" % want[i], absf(got[i] - want[i]) / want[i] < 0.15,
			"実際 %.2f 倍 / 計算 %.2f 倍 / 自動 %.2f 倍" % [got[i], ships[i].turn_result.x, ships[i].turn_result.y])
	w[0].queue_free()
	await steps(2)


## 同じ係数で 3自由度の MMG 計算をして旋回試験の値を返す
func mmg_turn(m: ShipManeuvering, u0: float, n: float, gear_deg_s: float, max_deg: float) -> Dictionary:
	var st := PackedFloat64Array([u0, 0.0, 0.0, 0.0, 0.0, 0.0])
	var dt := 0.01
	var delta := 0.0
	var out := {"advance": 0.0, "tactical": 0.0}
	for i in 100000:
		delta = move_toward(delta, deg_to_rad(max_deg), deg_to_rad(gear_deg_s) * dt)
		st = m.step_3dof(st, delta, n, dt)
		if out.advance == 0.0 and st[5] >= PI * 0.5:
			out.advance = st[3]
		if st[5] >= PI:
			out.tactical = st[4]
			break
	return out


func _run() -> void:
	# どの組にも入っていない (走らない) 試験があれば失敗にする
	var listed: Array = []
	for g in GROUPS:
		listed.append_array(g)
	for m in get_method_list():
		if m.name.begins_with("test_") and listed.count(m.name) != 1:
			check("試験 %s がちょうど 1 つの組に入っている" % m.name, false)
	var only := 0
	var names := PackedStringArray()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--group="):
			only = int(a.trim_prefix("--group="))
			if only < 1 or only > GROUPS.size():
				check("組の番号が正しい", false, a)
		if a.begins_with("--test="):
			names = a.trim_prefix("--test=").split(",")
	for i in GROUPS.size():
		if only != 0 and only != i + 1:
			continue
		for t: String in GROUPS[i]:
			if not names.is_empty() and not t in names:
				continue
			var t0 := Time.get_ticks_msec()
			await call(t)
			print("---- %s: %.1f 秒" % [t, (Time.get_ticks_msec() - t0) / 1000.0])

	print("---- %d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## 荒れた海の両舷の砕け波: 荒れるほど大きく、凪・停船では出ない。塊は船首が通った時刻の順に残る
func test_hull_wash() -> void:
	var last := 0.0
	var ok := true
	for hs in [0.3, 0.9, 1.8, 3.0]:
		var h := HullWash.throw_height(hs, 0.4 * hs, 0.3 * hs, 12.0, 240.0, 10.0)
		ok = ok and h > last
		last = h
	check("荒れるほど砕け波が高い", ok and last > 1.0 and last < 5.0, "Hs 3 m で %.2f m" % last)
	check("凪・停船・後進では砕け波なし", HullWash.throw_height(0.0, 1.0, 1.0, 12.0, 240.0, 10.0) == 0.0
		and HullWash.throw_height(3.0, 1.0, 1.0, 0.0, 240.0, 10.0) == 0.0 and HullWash.throw_height(3.0, 1.0, 1.0, -5.0, 240.0, 10.0) == 0.0)
	var w := HullWash.new()
	w.setup(240.0, 10.0, 120.0, 32)
	for i in 1200:
		var t := i / 60.0
		w.push(t, 2.0 if t > 5.0 and t < 8.0 else 0.0, 0.0)
	check("左舷の塊が、押し出された時刻の所に残る", w.at(13.5).x > 1.8 and w.at(3.0).x < 0.1 and w.at(18.5).x < 0.2 and w.at(13.5).y == 0.0,
		"%.2f %.2f %.2f" % [w.at(13.5).x, w.at(3.0).x, w.at(18.5).x])
	# 荒れた海を走る船では砕け波が立ち、凪では立たない
	for sea in [0, 4]:
		var a := make_world(sea)
		var ship: Ship = a[2]
		var fx := HullWaterFx.new()
		fx.ocean = a[1]
		(a[0] as Node3D).add_child(fx)
		fx.set_ship(ship)
		var most := 0.0
		for i in 240:
			ship.linear_velocity = Vector3(0, ship.linear_velocity.y, -6.0)
			await physics_frame
			await process_frame
			most = maxf(most, fx._wash_h[0])
		check("海況 %d の砕け波" % sea, most == 0.0 if sea == 0 else most > 0.1, "%.2f m" % most)
		(a[0] as Node3D).queue_free()
	await process_frame


## 星空: 太陽・月・惑星の位置を、日付の分かっている天文現象と比べる
func test_night_sky() -> void:
	var jd := func(y: int, m: int, d: int, h: float) -> float:
		return Time.get_unix_time_from_datetime_dict({year = y, month = m, day = d}) / 86400.0 + 2440587.5 + h / 24.0
	var planet := func(j: float, n: String) -> Vector3:
		for p in Astro.planets(j):
			if p.name == n:
				return Astro.precession(j) * p.dir
		return Vector3.ZERO
	var j: float = jd.call(2020, 12, 21, 18.0)
	var sep := rad_to_deg(planet.call(j, "木星").angle_to(planet.call(j, "土星")))
	check("2020年12月21日の木星と土星の大接近 (0.1度)", sep < 0.4, "%.2f 度" % sep)
	j = jd.call(2012, 6, 6, 1.5)
	sep = rad_to_deg(planet.call(j, "金星").angle_to(Astro.ecliptic(Astro.sun_longitude(j), 0.0)))
	check("2012年6月6日の金星の太陽面通過", sep < 0.35, "%.2f 度" % sep)
	j = jd.call(2009, 7, 22, 2.6)
	var m := Astro.moon_ecliptic(j)
	sep = rad_to_deg(Astro.ecliptic(m.x, m.y).angle_to(Astro.ecliptic(Astro.sun_longitude(j), 0.0)))
	check("2009年7月22日の皆既日食で月と太陽が重なる", sep < 0.7, "%.2f 度" % sep)
	# 北極星 (赤経 2h31m49s、赤緯 +89.264) の高さは緯度とほぼ同じで、真北にある
	var star := func(ra_h: float, dec: float) -> Vector3:
		var a := deg_to_rad(ra_h * 15.0)
		var d := deg_to_rad(dec)
		return Vector3(cos(d) * cos(a), cos(d) * sin(a), sin(d))
	j = Astro.julian_day(2026, 1, 0.0, 139.76)
	var b := Astro.sky_basis(j, 35.0, 0.0) * Astro.precession(j)
	var p: Vector3 = b * star.call(2.5303, 89.264)
	check("北極星は北の空、高さ = 緯度", absf(rad_to_deg(asin(p.y)) - 35.0) < 1.0 and p.z < -0.8 and absf(p.x) < 0.02, str(p))
	# シリウスは元日の 0 時ごろに南中する。高さ 90 - 35 - 16.7 = 38.3 度
	p = b * star.call(6.7525, -16.716)
	check("元日の真夜中、シリウスは真南の近く", absf(rad_to_deg(asin(p.y)) - 38.3) < 0.7 and p.z > 0.7 and absf(p.x) < 0.1, str(p))
	check("回転で左右が裏返らない", absf(b.determinant() - 1.0) < 1e-4)
	check("星表が読める", NightSky.star_count() > 9000, "%d 個" % NightSky.star_count())
	var tokyo := NightSky.city_glow(35.68, 139.75)[0]
	var izu := NightSky.city_glow(34.0, 139.0)
	var ocean_ := NightSky.city_glow(20.0, -160.0)[0]
	check("都心は自然の夜空の 20〜80 倍、大洋は 0", tokyo > 20.0 and tokyo < 80.0 and ocean_ == 0.0 and izu[0] < 1.5, "%.1f / %.2f / %.2f" % [tokyo, izu[0], ocean_])
	check("伊豆諸島の沖では、街の光は北から", izu[1] > 3.0 * izu[5], str(izu))
	check("地磁気の緯度: 日本は低く、トロムソは高い", absf(Astro.magnetic_latitude(35.4, 139.76) - 27.0) < 3.0 and absf(Astro.magnetic_latitude(69.65, 18.95) - 67.0) < 3.0)
	var sky := SkyTime.new()
	root.add_child(sky)
	sky.date_mode = 0
	sky.apply_date()
	sky.moon_phase = 4
	sky.set_place(35.4, 139.76)
	check("5月の夕日・夜の時刻は今までと同じくらい", absf(sky.preset_hour(4) - 18.25) < 0.1 and absf(sky.preset_hour(6) - 20.5) < 0.1 and absf(sky.preset_hour(0) - 5.4) < 0.1)
	sky.set_hour(12.0)
	check("5月の昼の太陽は南に高い", absf(sky.sun_elevation_deg() - 69.4) < 1.0 and sky.sun_dir.z > 0.0, "%.1f" % sky.sun_elevation_deg())
	sky.set_hour(0.0)
	check("満月は太陽の反対側", sky.moon_dir.dot(-sky.sun_dir) > 0.9999)
	# 高度: 高いほど空が暗く青くなり、宇宙では黒い。水平線は下がり、雲の上では日が差す
	sky.set_hour(12.0)
	var ground := sky.zenith_color
	sky.set_viewer_altitude(20.0)
	check("船の上の高さでは空を作り直さない", sky.altitude == 0.0)
	sky.set_viewer_altitude(11000.0)
	var high := sky.zenith_color
	check("高度 11 km の空は暗く濃い青", high.b < 0.6 * ground.b and high.b / high.r > ground.b / ground.r, "%s / %s" % [high, ground])
	check("水平線の下がり: 11 km で約 3.4°", absf(rad_to_deg(SkyTime.horizon_dip(11000.0)) - 3.37) < 0.05)
	check("星が昼に見えるのは宇宙の近くだけ", SkyTime.space_dark(12000.0) == 0.0 and SkyTime.space_dark(100000.0) == 1.0)
	var clear_sun := sky.sun_color.g
	sky.set_weather(1.0, 0.3, 10000.0)
	check("雲の上では日が差す", sky.sun_color.g > 0.95 * clear_sun)
	sky._alt_ms = -1000
	sky.set_viewer_altitude(0.0)
	check("雲の下では日が弱い", sky.altitude == 0.0 and sky.sun_color.g < 0.2 * clear_sun)
	sky.queue_free()


## 乗り物の画面: 見出しは 1 つだけ選ばれ、種類に合うページだけが出る
func test_editor_pages() -> void:
	var p := ModelPanel.new()
	root.add_child(p)
	p.add_page("飛行機の試験", "plane", Control.new(), ["plane"])
	var shown := func(): return p._rail_buttons.filter(func(b): return b.visible).map(func(b): return b.text)
	var lit := func(): return p._rail_buttons.filter(func(b): return b.button_pressed).map(func(b): return b.text)
	check("乗り物の画面: 船では飛行機のページを出さない", "煙突" in shown.call() and not "飛行機の試験" in shown.call())
	for b: Button in p._rail_buttons:
		if b.text == "煙突":
			b.pressed.emit()
	check("乗り物の画面: 押した見出しだけが選ばれる", lit.call() == ["煙突"] and p.tabs.get_current_tab_control().name == "煙突")
	p._kind.select(VehicleLibrary.KINDS.keys().find("plane"))
	p._kind_changed()
	check("乗り物の画面: 飛行機では飛行機のページと共通のページだけ", shown.call() == ["モデル", "引き継ぎ", "保存・一覧", "飛行機の試験"])
	p.reset_kind("spacecraft")
	check("乗り物の画面: 宇宙船を選べて、飛行機・船のページは出ない", p.current_kind() == "spacecraft" and shown.call() == ["モデル", "引き継ぎ", "保存・一覧"] and not p._kind.is_item_disabled(p._kind.selected))
	check("乗り物の画面: 消えたページから先頭へ移る", lit.call() == ["モデル"])
	p.queue_free()


## 足した視点: 位置と向きがそのまま戻る、名前が重ならない、消せる
func test_views() -> void:
	var p := ModelPanel.new()
	root.add_child(p)
	p.model = Node3D.new()  # 最初の船の視点の保存ファイルに触らない
	p.spec = HullSpec.new()
	p.spec.model_transform = Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * 0.5), Vector3(0, -2, 1))
	p.views = []
	var eye := Vector3(3, 12, -20)
	var dir := Vector3(0.6, -0.2, 0.5).normalized()
	var a := p.add_view(eye, dir)
	var b := p.add_view(Vector3.ZERO, Vector3.BACK)
	check("視点: 位置と向きが戻る", p.view_eye(a).distance_to(eye) < 0.001 and p.view_dir(a).distance_to(dir) < 0.001)
	check("視点: 名前が重ならない", p.view_name(a) != p.view_name(b))
	var cam := OrbitCamera.new()
	cam.set_look_dir(dir)
	check("視点: カメラの向きにして戻しても同じ", cam.look_dir().distance_to(dir) < 0.001)
	p.remove_view(a)
	check("視点: 消すと残りが詰まる", p.views.size() == 1 and p.view_dir(1).distance_to(Vector3.BACK) < 0.001)
	while p.add_view(Vector3.ZERO, Vector3.FORWARD) > 0:
		pass
	check("視点: 上限で止まる", p.views.size() == ModelPanel.MAX_VIEWS)
	cam.free()
	p.model.free()
	p.model = null
	p.queue_free()
	await process_frame


## 上げ下げ (ピッチ) の大きい動きでも、追尾の視点が急に振り返らず、船の上の視点が揺れすぎない
func test_steady_views() -> void:
	var dt := 1.0 / 60.0
	# 宙返り (12 秒で 1 周)
	var c := OrbitCamera.chase_start(Vector3.FORWARD)
	var worst := 0.0
	var off := 0.0
	for i in 720:
		var b := Basis(Vector3.RIGHT, TAU * i / 720.0)
		var n := OrbitCamera.chase_step(c, b, 1.0, dt)
		worst = maxf(worst, rad_to_deg((n * c.inverse()).get_rotation_quaternion().get_angle()) / dt)
		off = maxf(off, rad_to_deg((-n.z).angle_to(-b.z)))
		c = n
	check("追尾: 宙返りで視点が急に回らない", worst < 80.0, "%.0f 度/秒" % worst)
	check("追尾: 宙返りの間も後ろから見ている", off < 15.0, "%.1f 度" % off)
	for i in 300:
		c = OrbitCamera.chase_step(c, Basis.IDENTITY, 1.0, dt)
	check("追尾: 終われば地平線が水平", c.y.y > 0.999, str(c.y))
	for i in 600:
		c = OrbitCamera.chase_step(c, Basis(Vector3.BACK, PI) * Basis(Vector3.RIGHT, 0.05), 1.0, dt)
	check("追尾: 背面飛行を続けても地平線は水平", c.y.y > 0.99, str(c.y))
	# 横転しても画面は傾かない
	for i in 240:
		c = OrbitCamera.chase_step(c, Basis(Vector3.BACK, TAU * i / 240.0), 1.0, dt)
	check("追尾: 横転では地平線が水平のまま", c.y.y > 0.999, str(c.y))
	# ロールにも付いていく設定: 傾けたまま・速い横転・宙返りで、画面の上がいつも機体の上
	var bank := Basis(Vector3.BACK, 1.0)
	for i in 120:
		c = OrbitCamera.chase_step(c, bank, 1.0, dt, 1.0)
	check("追尾: ロールに付いていく", c.y.distance_to(bank.y) < 0.01, str(c.y))
	off = 0.0
	for i in 240:
		var b := Basis(Vector3.BACK, 1.0 + TAU * i / 60.0)
		c = OrbitCamera.chase_step(c, b, 1.0, dt, 1.0)
		off = maxf(off, rad_to_deg(c.y.angle_to(b.y)))
	check("追尾: 1 秒 1 回転の横転にも遅れすぎない", off < 60.0, "%.0f 度" % off)
	c = Basis.IDENTITY
	off = 0.0
	for i in 720:
		var b := Basis(Vector3.RIGHT, TAU * i / 720.0)
		c = OrbitCamera.chase_step(c, b, 1.0, dt, 1.0)
		off = maxf(off, rad_to_deg(c.y.angle_to(b.y)))
	check("追尾: ロールに付いていく設定の宙返り", off < 15.0, "%.1f 度" % off)
	c = Basis.IDENTITY
	# 地面の近く (follow 0): 上げ下げに付いていかず、左右には付いていく
	var up := Basis(Vector3.UP, 1.0) * Basis(Vector3.RIGHT, 0.5)
	for i in 300:
		c = OrbitCamera.chase_step(c, up, 0.0, dt)
	check("追尾: 地面の近くでは水平に追う", absf(c.z.y) < 0.01 and absf(atan2(c.z.x, c.z.z) - 1.0) < 0.01, str(c.z))
	var cam := OrbitCamera.new()
	cam.chasing = true
	cam.chase = up
	cam.yaw = 0.3
	var was := up * cam._offset()
	cam.to_free()
	check("追尾から自由へ: 見ている所が変わらない", cam._offset().distance_to(was) < 0.001 and not cam.chasing)
	cam.free()
	# 姿勢が裏返しの機体でも、操縦席から外の視点へ戻れば機体が映る
	var craft := Node3D.new()
	root.add_child(craft)
	craft.global_transform = Transform3D(Basis(Vector3.LEFT, Vector3.UP, Vector3.BACK), Vector3(5, 6, 7))
	cam = OrbitCamera.new()
	root.add_child(cam)
	cam.target = craft
	cam.bridge = true
	cam._process(dt)
	check("操縦席: 裏返しの機体でもカメラは裏返らない", cam.global_basis.determinant() > 0.0 and (-cam.global_basis.z).dot(Vector3.FORWARD) > 0.99)
	# 前の版で裏返ったカメラからも戻る
	cam.global_basis = Basis(Vector3.LEFT, Vector3.UP, Vector3.BACK)
	cam.bridge = false
	for m in 3:
		cam.rigid = m == 1
		cam.chasing = m == 2
		cam._process(dt)
		var to := (craft.global_position - cam.global_position).normalized()
		check("操縦席のあと: 外の視点 %d で機体のほうを向く" % m, (-cam.global_basis.z).dot(to) > 0.999 and cam.global_basis.determinant() > 0.0)
	cam.free()
	craft.free()
	# 船橋: 5 度の縦揺れは 1.25 度に。向きは変わらない
	var s := Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, deg_to_rad(5.0))
	var st := OrbitCamera.steady_basis(s, 0.75, deg_to_rad(12.0))
	check("船上の視点: 縦揺れをやわらげる", absf(rad_to_deg(asin(-st.z.y)) - 1.25) < 0.05, str(rad_to_deg(asin(-st.z.y))))
	check("船上の視点: 向きは船のまま", absf(atan2(st.z.x, st.z.z) - 0.7) < 0.001)
	check("船上の視点: 「船と一緒」なら船の傾きのまま", OrbitCamera.steady_basis(s, 0.0, 1.0).is_equal_approx(s))
	var sink := Basis(Vector3.BACK, deg_to_rad(40.0))
	st = OrbitCamera.steady_basis(sink, 0.75, deg_to_rad(12.0))
	check("船上の視点: 大きな傾きは見える", absf(rad_to_deg(st.y.angle_to(Vector3.UP)) - 28.0) < 0.1)


## 保存データ: 地図は上限を超えたら古い順に消し、乗り物と記録が指す写しは残す
func test_storage_care() -> void:
	var u := "user://test_storage"
	ModelLoader._remove_dir(u)
	var put := func(p: String, n: int) -> void:
		var path := u.path_join(p)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var b := PackedByteArray()
		b.resize(n)
		TileFetcher._write(path, b)
	put.call("tiles/fonts1/a.woff2", 1000)
	put.call("tiles/h/1/old.png", 1000)
	put.call("tiles/sm3/1/old.json", 1000)
	# 更新時刻は秒単位なので、本当に 2 秒待つ (SceneTree のタイマーは、前の試験が長い 1 コマだとすぐ鳴る)
	OS.delay_msec(2100)
	for i in 5:
		put.call("tiles/h/2/%d.png" % i, 1000)
	var tiles := u + "/tiles"
	check("地図の量を数えるだけなら消さない", StorageCare.prune(tiles, 0) == 8000 and StorageCare.prune(tiles, 8000) == 8000)
	check("上限を超えたら減らす", StorageCare.prune(tiles, 7500) == 6000)
	check("古い地図から消える", not FileAccess.file_exists(tiles + "/h/1/old.png"))
	check("フォントと Overpass の控えは後回し", FileAccess.file_exists(tiles + "/fonts1/a.woff2") and FileAccess.file_exists(tiles + "/sm3/1/old.json"))
	check("全部消してもフォントは残る", StorageCare.prune(tiles, 1) == 1000)
	put.call("vehicles/models/x.glb", 500)
	put.call("imported/used/a.obj", 10)
	put.call("imported/unused/tex/a.png", 10)
	put.call("converted_1.glb", 10)
	put.call("my_model.glb", 10)
	put.call("tmp/picked-1/a.obj", 10)
	put.call("tmp/picked-2/a.glb", 10)
	put.call("tmp/other/a", 10)
	var f := FileAccess.open(u + "/vehicles/a.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({model = {path = "/x/tmp/picked-1/a.obj"}, b = "user://imported/used/a.obj"}))
	f.close()
	StorageCare.clean_leftovers(u, u + "/tmp")
	var left := func(p: String) -> bool: return FileAccess.file_exists(u.path_join(p))
	check("使い終わった写しを片付ける", not left.call("imported/unused/tex/a.png") and not left.call("converted_1.glb") and not left.call("tmp/picked-2/a.glb"))
	check("乗り物・記録が指す写し・ほかのファイルは残す", left.call("vehicles/models/x.glb") and left.call("vehicles/a.json")
		and left.call("imported/used/a.obj") and left.call("tmp/picked-1/a.obj") and left.call("my_model.glb") and left.call("tmp/other/a"))
	ModelLoader._remove_dir(u)


## 電池の設定: iPad (短い辺 1640) で、標準は画面そのままより粗く、長持ちは下限に固定。PC は変わらない
func test_power_setting() -> void:
	var gq := GraphicsQuality
	for q in 3:
		var n := gq.short_side_range(q, true, gq.Power.NORMAL)
		var s := gq.short_side_range(q, true, gq.Power.SAVER)
		var f := gq.short_side_range(q, true, gq.Power.FINE)
		check("電池 %s: 長持ち ≦ 標準 < 画質優先" % gq.NAMES[q], s.x == s.y and s.y <= n.y and n.y < f.y and n.y < 1640.0)
		check("電池 %s: PC は設定によらない" % gq.NAMES[q],
			gq.short_side_range(q, false, gq.Power.SAVER) == gq.short_side_range(q, false, gq.Power.FINE))


## 細かい画質: 項目を変えると「カスタム」、元に戻すか段階を選ぶと消える。保存して読み直しても同じ
func test_graphics_detail() -> void:
	var gq := GraphicsQuality
	var old_exists := FileAccess.file_exists(gq.SETTINGS_PATH)
	var old := FileAccess.get_file_as_bytes(gq.SETTINGS_PATH) if old_exists else PackedByteArray()
	gq.set_preset(1)
	check("段階どおり", gq.preset_name() == "中" and gq.value("ocean") == 1 and gq.value("shadow") == 2)
	gq.set_item("shadow", 0)
	gq.set_item("terrain", 2)
	gq.load_all()
	check("項目だけ変わり、保存される", gq.preset_name() == gq.CUSTOM_NAME and gq.value("shadow") == 0
		and gq.value("terrain") == 2 and gq.value("ocean") == 1)
	gq.set_item("shadow", 2)
	gq.set_item("terrain", 1)
	check("全部戻すと段階の名前に戻る", gq.preset_name() == "中")
	gq.set_item("spray", 0)
	gq.set_preset(2)
	gq.load_all()
	check("段階を選ぶと細かい変更は消える", gq.preset_name() == "高" and gq.value("spray") == 2)
	for it in gq.ITEMS:
		for q in 3:
			var v := gq.default_value(it[0], q)
			check("%s の値が範囲内" % it[1], v >= 0 and v < it[3].size())
	for it in GameSettings.ITEMS:
		check("%s の名前の数" % it[1], it[3].size() == it[4].size() and it[5] < it[3].size())
	if old_exists:
		var f := FileAccess.open(gq.SETTINGS_PATH, FileAccess.WRITE)
		f.store_buffer(old)
		f.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(gq.SETTINGS_PATH))
	gq.load_all()


func test_screenshot_file() -> void:
	var n := Screenshot.file_name({"year": 2026, "month": 1, "day": 2, "hour": 3, "minute": 4, "second": 5}, 6)
	check("スクショの名前に日時が入る", n == "SusuruSim_20260102_030405_006.jpg", n)
	var img := Image.create(32, 16, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	var path := Screenshot.write_to("user://test_shots", n, img.save_jpg_to_buffer(Screenshot.JPG_QUALITY))
	var back := Image.load_from_file(path)
	check("スクショを書いて読み戻せる", back != null and back.get_size() == Vector2i(32, 16))
	check("書けない場所では空を返す", Screenshot.write_to(path, n, PackedByteArray([1])) == "")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute("user://test_shots")


## 直前の動画: 古いコマの捨て方と、MP4 の中身
func test_clip() -> void:
	var ring := []
	for i in 100:
		ring.append({"key": i % 20 == 0, "ms": i * 50, "data": PackedByteArray([i])})
		ClipRecorder.trim(ring, 2000)
	check("動画は 2 秒以上 3 秒未満ぶん残り、鍵のコマで始まる", ring[0].key and ring[-1].ms - ring[0].ms >= 2000
		and ring[-1].ms - ring[0].ms < 3000, "%d ms" % (ring[-1].ms - ring[0].ms))
	check("動画の大きさは偶数", ClipRecorder.clip_size(Vector2(2360, 1640)) == Vector2i(960, 666)
		and ClipRecorder.clip_size(Vector2(641, 361)) == Vector2i(640, 360))
	var nals := Mp4Writer.split_nals(PackedByteArray([0, 0, 0, 1, 0x67, 1, 0, 0, 0, 1, 0x68, 2, 0, 0, 1, 0x65, 0, 0, 3, 1, 9]))
	check("NAL を切り分ける", nals == [PackedByteArray([0x67, 1]), PackedByteArray([0x68, 2]), PackedByteArray([0x65, 0, 0, 3, 1, 9])], str(nals))
	var mp4 := Mp4Writer.build(ring, Vector2i(64, 48), PackedByteArray([1, 2, 3]))
	var at := _find_bytes(mp4, "stco") + 12
	var off := mp4[at] << 24 | mp4[at + 1] << 16 | mp4[at + 2] << 8 | mp4[at + 3]
	check("MP4 の中身の位置が最初のコマを指す", off == mp4.size() - ring.size() and mp4[off] == ring[0].data[0], str(off))
	if not ClassDB.class_exists("ClipEncoder"):
		print("SKIP 録画の部品が無い (native/clip_encoder/build.sh linux で作る)")
		return
	var enc: RefCounted = ClassDB.instantiate("ClipEncoder")
	check("奇数の大きさは断る", not enc.call("open", 65, 48, 20, 500))
	check("録画の部品が開く", enc.call("open", 64, 48, 20, 500))
	var img := Image.create(64, 48, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var first := Mp4Writer.to_sample(enc.call("encode", img.get_data(), true, 0))
	var second := Mp4Writer.to_sample(enc.call("encode", img.get_data(), false, 50))
	check("最初は鍵のコマで SPS・PPS が付き、次は差分", first.key and first.has("sps") and first.has("pps") and not second.key and not second.data.is_empty())
	check("大きさの違う画像は断る", enc.call("encode", PackedByteArray([1, 2]), false, 100).is_empty())


func _find_bytes(b: PackedByteArray, tag: String) -> int:
	return b.hex_encode().find(tag.to_ascii_buffer().hex_encode()) / 2


func test_core() -> void:
	var hz := Engine.physics_ticks_per_second

	# 0) 波: 浮力に使う高さ (height_at) が、描画と同じゲルストナー波の面と一致すること
	var wo := Ocean.new()
	wo.set_sea_state(4)
	wo.time = 7.3
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst := 0.0
	for i in 300:
		var x0 := Vector2(rng.randf_range(-200, 200), rng.randf_range(-200, 200))
		var r := wo._eval(x0, wo.time)
		var surf: Vector2 = x0 + r[0]
		worst = maxf(worst, absf(wo.height_at(surf.x, surf.y) - r[1]))
	check("浮力の波の高さが描画の波の面と一致 (1 cm 以内)", worst < 0.01, "最大のずれ %.4f m" % worst)
	# 白波の面積の割合が、風速からの観測式 (Monahan) の値になっていること
	var under := 0
	var total := 0
	for i in 4000:
		var x0 := Vector2(rng.randf_range(-300, 300), rng.randf_range(-300, 300))
		var r := wo._eval(x0, wo.time + rng.randf_range(0.0, 60.0))
		total += 1
		if r[3] < wo._foam_j:
			under += 1
	var frac := float(under) / total
	check("白波の割合が風速の観測式に合う (±50%)", absf(frac - wo.whitecap_fraction) / wo.whitecap_fraction < 0.5,
		"%.2f%% / 観測式 %.2f%% (風速 %.1f m/s)" % [frac * 100.0, wo.whitecap_fraction * 100.0, wo.wind_speed])
	var t0 := Time.get_ticks_usec()
	for i in 10000:
		wo.height_at(float(i) * 0.37, float(i) * 0.11)
	var us := float(Time.get_ticks_usec() - t0) / 10000.0
	check("波の高さの計算が速い (1 回 40 μs 未満)", us < 40.0, "%.1f μs/回" % us)
	wo.free()

	# 0a) 航跡: 古い点は泡が消えきってから捨てる (まだ見えている泡の端が一区間ずつ消えない)
	for q in 3:
		var wo2 := Ocean.new()
		wo2.quality = q
		var body := RigidBody3D.new()
		body.freeze = true
		root.add_child(body)
		wo2.track_wake(body, 4.0, 12.0)
		var worst_age := 1e9
		var speed := 6.0
		for i in 120 * 30:
			wo2.time += 1.0 / 30.0
			body.linear_velocity = Vector3(speed, 0, 0)
			body.global_position = Vector3(speed * wo2.time, 0, 20.0 * sin(wo2.time * 0.05))
			var before: Vector4 = wo2._trail[wo2._trail.size() - 1] if wo2._trail.size() > 0 else Vector4.ZERO
			var n0 := wo2._trail.size()
			wo2._update_trail(1.0 / 30.0)
			if wo2._trail.size() < n0 + 1 and wo2._trail.size() > 0 and wo2._trail[wo2._trail.size() - 1] != before and n0 > 2:
				worst_age = minf(worst_age, wo2.time - before.z)
		check("航跡の点は泡が消えてから捨てる (画質 %d)" % q, worst_age >= 0.95 * Ocean.WAKE_LIFE,
			"捨てた点の最小の古さ %.1f 秒 / 泡が消えきる %.0f 秒" % [worst_age, Ocean.WAKE_LIFE])
		body.free()
		wo2.free()

	# 0a2) 衝突: 跳ね返って向きが逆になったら帯を切る (折り返した一本の線にしない)。
	# 終わった帯の速さは衝突前のまま残り、止まっている間は点を増やさない
	for q in 3:
		var wo3 := Ocean.new()
		wo3.quality = q
		var body := RigidBody3D.new()
		body.freeze = true
		root.add_child(body)
		wo3.track_wake(body, 4.0, 12.0)
		var x := 0.0
		var n_stop := 0
		for i in 120 * 50:
			var t := i / 120.0
			var v := 6.0 if t < 30.0 else (maxf(-1.2, 6.0 - 20.0 * (t - 30.0)) if t < 40.0 else 0.0)
			x += v / 120.0
			wo3.time += 1.0 / 120.0
			body.linear_velocity = Vector3(0, 0, -v)
			body.global_position = Vector3(0, 0, -x)
			wo3._update_trail(1.0 / 120.0)
			if i == 120 * 42:
				n_stop = wo3._trail.size()
		var folds := 0
		for i in wo3._trail.size() - 2:
			if wo3._trail_end[i] == 0 and wo3._trail_end[i + 1] == 0:
				var d1 := wo3._trail[i + 1].y - wo3._trail[i].y
				var d2 := wo3._trail[i + 2].y - wo3._trail[i + 1].y
				folds += int(d1 * d2 < -1e-4)
		var strands := wo3._trail_end.count(1)
		var old_head := wo3._trail[wo3._trail_end.find(1) + 1]
		check("衝突で跳ね返ると航跡の帯が切れる (画質 %d)" % q,
			strands == 2 and folds == 0 and old_head.w > 3.0 and not wo3._trail_live and wo3._trail.size() <= n_stop,
			"帯 %d 本、折り返し %d、前の帯の終わりの速さ %.1f m/s、点 %d 個" % [strands, folds, old_head.w, wo3._trail.size()])
		body.free()
		wo3.free()

	# 0b) 船体まわりの水: 本当の喫水線 (船体の形) に沿うこと、船首で水が盛り上がること、甲板に水が乗ること
	var fw := make_world(0)
	var fship: Ship = fw[2]
	var fx := HullWaterFx.new()
	fx.ocean = fw[1]
	fw[0].add_child(fx)
	fx.set_ship(fship)
	await steps(hz * 3)
	var calm_max := 0.0
	for v in fx._deck_d: calm_max = maxf(calm_max, v)
	check("静かな海で止まっていると甲板に水の膜が出ない", calm_max < 0.003, "最大 %.3f m" % calm_max)
	var low_deck := 0
	for b in fx._bins:
		if fx._deck_ok[b] and fx._deck_local[b].y < fship.design_waterline + 0.3: low_deck += 1
	check("甲板の縁を喫水線の近くに取らない", low_deck == 0, "%d 区画" % low_deck)
	fship.linear_velocity = -fship.global_transform.basis.z * 5.0
	fx._process(0.2)
	fx._process(0.2)
	var nb := fx._bins
	# 区間は左舷・右舷に分かれ、前後の位置で区切られる (0 = 左舷の船首、nb - 1 = 右舷の船首)
	var b_bow := fx._bin_of(Vector3(-0.01, 0.0, fx._zb))
	var b_side := fx._bin_of(Vector3(-0.5 * fship.hull_beam, 0.0, 0.5 * (fx._zb + fx._za)))
	var bow_local := fship.global_transform.affine_inverse() * fx._pos[b_bow]
	var side_local := fship.global_transform.affine_inverse() * fx._pos[b_side]
	check("船首の波の源が船首の細い所にある (箱の角ではない)", absf(bow_local.x) < 0.2 * fship.hull_beam and bow_local.z < -0.35 * fship.hull_length,
		"x %.2f m, z %.2f m" % [bow_local.x, bow_local.z])
	check("船側の波の源が船側の喫水線にある", absf(absf(side_local.x) - 0.5 * fship.hull_beam) < 0.3 * fship.hull_beam,
		"x %.2f m (幅の半分 %.2f m)" % [side_local.x, 0.5 * fship.hull_beam])
	check("進むと船首で水が盛り上がる", fx._eta[b_bow] > 0.05, "%.2f m" % fx._eta[b_bow])
	# 船首波の高さは喫水で頭打ち (速さを上げても水の壁にならない)、膜は船体の面より外を通って外へ開く
	fship.linear_velocity = -fship.global_transform.basis.z * 40.0
	for i in 6: fx._process(0.1)
	var eta_hi := 0.0
	for v in fx._eta: eta_hi = maxf(eta_hi, absf(v))
	check("とても速くても船首波・船側のくぼみが喫水の半分を超えない", eta_hi <= 0.5 * fx._draft, "%.2f m (喫水 %.2f m)" % [eta_hi, fx._draft])
	var inside := 0
	for i in range(0, 2 * BowSheet.ROWS * BowSheet.STEPS):
		var q := fx.sheet.point(i)
		if absf(q.x) < fx.sheet.half_breadth(q.z, q.y) - 0.01: inside += 1
	var top_x := absf(fx.sheet.point(fx.sheet.edge_index(1, 0.7)).x)
	check("船首の水の膜が出て、船体にめり込まず外へ開く", fx.sheet.visible and inside == 0 and top_x > 0.5, "めり込み %d 点、縁の横位置 %.2f m" % [inside, top_x])
	# 船首を下げて甲板の縁を水面より下へ
	fship.freeze = true
	fship.global_transform = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-25.0)), Vector3(0, -0.5, 0))
	fx._process(0.05)
	var deck_bow := maxf(maxf(fx._deck_d[0], fx._deck_d[1]), maxf(fx._deck_d[nb - 1], fx._deck_d[nb - 2]))
	check("船首が沈むと甲板に水が乗る", deck_bow > 0.05, "%.2f m" % deck_bow)
	fw[0].queue_free()
	await steps(2)

	# 1) 静かな水面: アルキメデスの釣り合い
	var w := make_world(0)
	var ship: Ship = w[2]
	await steps(hz * 25)
	# 表は別スレッドで作る。計算の軽い設定では 25 秒分のステップが実時間ではすぐ終わるので、実時間で最大 30 秒待つ
	var t_wait := Time.get_ticks_msec()
	while not ship.maneuver.resistance.is_ready and Time.get_ticks_msec() - t_wait < 30000:
		await physics_frame
	check("造波抵抗の表ができている", ship.maneuver.resistance.is_ready)
	var g := 9.81
	var buoy := ship.hydro.last_buoyancy.y
	var weight := ship.mass * g
	check("静水で浮力=重さ", absf(buoy - weight) / weight < 0.02, "浮力 %.0f N / 重さ %.0f N" % [buoy, weight])
	check("静水で上下に止まる", absf(ship.linear_velocity.y) < 0.02, "vy=%.4f" % ship.linear_velocity.y)
	var draft_err := ship.global_position.y + ship.design_waterline
	check("設計喫水で浮く", absf(draft_err) < 0.08, "誤差 %.3f m" % draft_err)
	check("静水で傾かない", absf(ship.info().roll_deg) < 1.0 and absf(ship.info().pitch_deg) < 1.5,
		"roll %.2f pitch %.2f" % [ship.info().roll_deg, ship.info().pitch_deg])
	var yaw_rate := absf(rad_to_deg(ship.angular_velocity.y))
	check("静水でひとりでに回らない", yaw_rate < 0.05, "%.3f°/秒" % yaw_rate)

	# 1b) 横揺れの固有周期 = 2π√(I / (W·GM))。GM は少し傾けたときの復原モーメントから求める
	var y0 := ship.global_position.y
	var heel := deg_to_rad(4.0)
	ship.global_transform = Transform3D(Basis(Vector3.BACK, heel), Vector3(0, y0, 0))
	ship.linear_velocity = Vector3.ZERO
	ship.angular_velocity = Vector3.ZERO
	ship.hydro.compute(ship, ship.ocean)
	var gm := -ship.hydro.last_torque.z / (weight * sin(heel))
	var t_theory := TAU * sqrt(ship.inertia.z / (weight * gm))
	var crossings: Array[float] = []
	var prev: float = ship.info().roll_deg
	for i in hz * 12:
		await physics_frame
		var rd: float = ship.info().roll_deg
		if prev > 0.0 and rd <= 0.0 or prev < 0.0 and rd >= 0.0:
			crossings.append(float(i) / hz)
		prev = rd
	var t_meas := 0.0
	if crossings.size() >= 3:
		t_meas = (crossings[crossings.size() - 1] - crossings[0]) / (crossings.size() - 1) * 2.0
	check("横揺れの周期が復原力と慣性モーメントに合う", t_meas > 0.0 and absf(t_meas - t_theory) / t_theory < 0.15,
		"計測 %.2f 秒 / 理論 %.2f 秒 (GM %.2f m)" % [t_meas, t_theory, gm])
	await steps(hz * 10)


	# 2) 前進
	ship.throttle_cmd = 1.0
	await steps(hz * 60)
	var kn := ship.speed_knots()
	check("全速で前に進む", kn > 4.0 and kn < 30.0, "%.1f kn" % kn)
	var fwd := -ship.global_transform.basis.z
	check("進む向きが船首方向", ship.linear_velocity.normalized().dot(fwd) > 0.95)

	ship.rudder_cmd = 0.5
	await steps(2)
	check("小さいボートは舵が舵輪に遅れない", is_equal_approx(ship.rudder, 0.5), "%.2f" % ship.rudder)
	ship.rudder_cmd = 0.0
	await steps(hz * 10)

	# 3) 旋回試験 (全速から舵 35°)。IMO 操縦性基準 (MSC.137(76)): 縦距 < 4.5L, 旋回径 < 5L。
	# 小型の肥えた船 (L/B ≈ 3) の実測は旋回径 2〜3L 程度 (Yoshimura & Ma 2003 の漁船など)。
	var res := await turning_test(ship)
	var L := ship.hull_length
	check("右舵で右旋回", res.turned > 170.0, "方位変化 %+.0f°" % res.turned)
	check("縦距が実物の範囲 (1.5〜4.5 L)", res.advance / L > 1.5 and res.advance / L < 4.5, "%.2f L" % (res.advance / L))
	check("旋回径が実物の範囲 (1.5〜5 L)", res.tactical / L > 1.5 and res.tactical / L < 5.0, "%.2f L" % (res.tactical / L))
	check("旋回中の横流れ角 (5〜30°)", res.drift > 5.0 and res.drift < 30.0, "%.1f°" % res.drift)
	check("旋回で速力が落ちる (元の 40〜90%)", res.speed_ratio > 0.4 and res.speed_ratio < 0.9, "%.0f%%" % (res.speed_ratio * 100.0))
	check("定常旋回で外側へ傾く (1〜15°)", res.heel > 1.0 and res.heel < 15.0, "%.1f°" % res.heel)
	# 同じ係数の 3自由度 MMG 計算と、浮力・横揺れまで含めた本体の計算が一致すること
	var pred := mmg_turn(ship.maneuver, res.u0, ship.max_rps, ship.steering_gear_deg_s, ship.max_rudder_deg)
	check("本体の旋回径が MMG の予測と一致 (±15%)", absf(res.tactical - pred.tactical) / pred.tactical < 0.15,
		"本体 %.2f L / MMG %.2f L" % [res.tactical / L, pred.tactical / L])
	w[0].queue_free()
	await steps(2)

	# 3b) MMG の計算そのものの検証: KVLCC2 模型 (Yasukawa & Yoshimura 2015 の係数) の 35° 旋回を
	# 自由航走模型試験と比べる (縦距 3.11L, 旋回径 3.08L: Kim et al. 2021, IJNAOE 13, 表8)。
	var kv := ShipManeuvering.kvlcc2_model()
	var u_app := 1.179  # 実船 15.5 kn 相当
	# プロペラ回転は、その速さで直進の釣り合う値 (自航点) にする
	var lo := 5.0
	var hi := 30.0
	for i in 40:
		var mid := 0.5 * (lo + hi)
		if kv.forces(u_app, 0.0, 0.0, 0.0, mid).x > 0.0:
			hi = mid
		else:
			lo = mid
	# 実船の舵取機 2.32°/秒 を模型の縮尺 1/45.7 でフルード相似にした速さ
	var kres := mmg_turn(kv, u_app, lo, 2.32 * sqrt(45.7), 35.0)
	check("KVLCC2 の縦距が水槽試験と合う (±10%)", absf(kres.advance / kv.L - 3.11) / 3.11 < 0.10, "%.2f L (試験 3.11 L)" % (kres.advance / kv.L))
	check("KVLCC2 の旋回径が水槽試験と合う (±10%)", absf(kres.tactical / kv.L - 3.08) / 3.08 < 0.10, "%.2f L (試験 3.08 L)" % (kres.tactical / kv.L))

	# 3c) 直進の抵抗: 排水量型の船らしく、船長で決まる速さ (Fn ≈ 0.4) を超えると急に増える
	w = make_world(0)
	ship = w[2]
	await steps(2)
	var rr := ship.maneuver.resistance
	while not rr.is_ready:
		await physics_frame
	var u30 := 0.30 * sqrt(g * ship.hull_length)
	var u45 := 0.45 * sqrt(g * ship.hull_length)
	var rw30 := rr.total(u30) / (ship.mass * g)
	check("Fn 0.3 での抵抗/重さが小型船の範囲 (0.5〜3%)", rw30 > 0.005 and rw30 < 0.03, "%.2f%%" % (rw30 * 100.0))
	check("Fn 0.45 で抵抗が急に増える (Fn 0.3 の3倍以上)", rr.total(u45) > 3.0 * rr.total(u30),
		"%.1f kN → %.1f kN" % [rr.total(u30) / 1000.0, rr.total(u45) / 1000.0])
	w[0].queue_free()
	await steps(2)

	# 4) 荒れた海で壊れない
	w = make_world(4)
	ship = w[2]
	ship.throttle_cmd = 0.6
	var max_roll := 0.0
	var finite := true
	for i in 30:
		await steps(hz)
		var p := ship.global_position
		finite = finite and is_finite(p.x) and is_finite(p.y) and is_finite(p.z)
		max_roll = maxf(max_roll, absf(ship.info().roll_deg))
	check("荒れた海で計算が壊れない", finite)
	check("荒れた海で転覆しない", max_roll < 60.0, "最大横揺れ %.1f°" % max_roll)
	check("荒れた海で沈まない", ship.global_position.y > -3.0, "y=%.2f" % ship.global_position.y)
	# 速くした計算 (頂点ごとに水面を求めて内挿) が、点ごとに素直に求めた計算と同じ力になること
	var worst_f := 0.0
	var worst_t := 0.0
	var t_fast := 0
	var t_ref := 0
	for i in 20:
		await physics_frame
		var t1 := Time.get_ticks_usec()
		ship.hydro.compute_reference(ship, ship.ocean)
		t_ref += Time.get_ticks_usec() - t1
		var fr := ship.hydro.last_force
		var tr := ship.hydro.last_torque
		t1 = Time.get_ticks_usec()
		ship.hydro.compute(ship, ship.ocean)
		t_fast += Time.get_ticks_usec() - t1
		worst_f = maxf(worst_f, (ship.hydro.last_force - fr).length() / (ship.mass * g))
		worst_t = maxf(worst_t, (ship.hydro.last_torque - tr).length() / (ship.mass * g * ship.hull_length))
	check("速い水の力の計算が素直な計算と一致 (重さの 1% 以内)", worst_f < 0.01 and worst_t < 0.002,
		"力 %.3f%% モーメント %.4f%% / 時間 %.2f ms (素直 %.2f ms)" % [worst_f * 100.0, worst_t * 100.0, t_fast / 20000.0, t_ref / 20000.0])


# ======================================================================
# 浅い水・岸壁
# ======================================================================

## まっすぐ全速で走らせて、釣り合った速さと平均の高さを返す
func _straight_run(depth_ratio: float, throttle := 1.0) -> Dictionary:
	var hz := Engine.physics_ticks_per_second
	var w := make_world(0)
	var ship: Ship = w[2]
	var ww := Waterway.new()
	w[0].add_child(ww)
	ship.waterway = ww
	await steps(2)
	var draft := ship.hull_depth + ship.design_waterline
	ww.set_depth(depth_ratio * draft if is_finite(depth_ratio) else INF)
	while not ship.maneuver.resistance.is_ready:
		await physics_frame
	ship.throttle_cmd = throttle
	ship.throttle = throttle
	await steps(hz * 50)
	var y := 0.0
	var sp := 0.0
	for i in hz * 4:
		await physics_frame
		y += ship.global_position.y
		sp += ship.linear_velocity.length()
	var out := {"y": y / (hz * 4), "u": sp / (hz * 4), "squat": ship._squat, "ship": ship, "world": w}
	return out


func test_restricted_water() -> void:
	var hz := Engine.physics_ticks_per_second
	# a) 浅水の補正の倍率: 深い水では 1、h/T 1.2 で横流れの抵抗が 2〜4 倍 (Clarke・Ankudinov の値の範囲)
	var f12 := RestrictedWater.shallow_factors(1.2, 3.1, 2.8, 15.4, 0.81)
	var f6 := RestrictedWater.shallow_factors(6.0, 3.1, 2.8, 15.4, 0.81)
	var f3 := RestrictedWater.shallow_factors(3.0, 3.1, 2.8, 15.4, 0.81)
	check("浅水の補正: 深い水 (h/T 6) では 1", is_equal_approx(f6.gv, 1.0) and is_equal_approx(f6.gnr, 1.0))
	check("浅水の補正: h/T 1.2 で Y'v が 2〜4 倍", f12.gv > 2.0 and f12.gv < 4.0, "%.2f 倍 (h/T 3 で %.2f 倍)" % [f12.gv, f3.gv])
	check("浅水の補正: 浅いほど大きい", f12.gv > f3.gv and f3.gv >= 1.0 and f12.gnr > f3.gnr)

	# b) KVLCC2 の 35° 旋回: 浅い水 (h/T 1.2) では旋回径が大きくなる。
	# SIMMAN 2014 の KVLCC2 浅水の自由航走試験 (7 ノット相当) では深い水の 1.5〜2 倍ほど。
	var kv := ShipManeuvering.kvlcc2_model()
	var u_app := 0.53  # 実船 7 kn
	var n_sp := _self_prop(kv, u_app)
	var deep := mmg_turn(kv, u_app, n_sp, 2.32 * sqrt(45.7), 35.0)
	kv.set_water_depth(1.2 * kv.d)
	var n_sh := _self_prop(kv, u_app)
	var shal := mmg_turn(kv, u_app, n_sh, 2.32 * sqrt(45.7), 35.0)
	var ratio: float = shal.tactical / deep.tactical
	check("浅い水 (h/T 1.2) では旋回径が大きい (深い水の 1.3〜3 倍)", ratio > 1.3 and ratio < 3.0,
		"深い %.2f L → 浅い %.2f L (%.2f 倍)" % [deep.tactical / kv.L, shal.tactical / kv.L, ratio])
	kv.set_water_depth(INF)
	check("深い水へ戻すと係数が元に戻る", is_equal_approx(kv.Y_v, -0.315) and is_equal_approx(kv.N_r, -0.049))

	# c) 浅い水では同じ機関出力で遅くなり (抵抗が増える)、船体が沈み込む (スクワット)
	# 半速・h/T 2 (水深の限界速度より十分遅い所。Lackenby の式の範囲)
	var hd := await _straight_run(INF, 0.5)
	var hs := await _straight_run(2.0, 0.5)
	check("浅い水 (h/T 2) では同じ出力で遅くなる (深い水の 80〜98%)", hs.u / hd.u > 0.8 and hs.u / hd.u < 0.98,
		"%.2f → %.2f m/s (%.0f%%)" % [hd.u, hs.u, 100.0 * hs.u / hd.u])
	hd.world[0].queue_free()
	hs.world[0].queue_free()
	await steps(2)
	var rd := await _straight_run(INF)
	var rs := await _straight_run(1.5)
	var ship: Ship = rs.ship
	var drop: float = rd.y - rs.y
	print("  全速 h/T 1.5: %.2f → %.2f m/s (水深の限界速度 √(gh) = %.2f m/s を超える速さ)" % [rd.u, rs.u, sqrt(9.81 * 1.5 * 1.2)])
	check("浅い水で速く走ると沈み込む (ICORELS の値の ±50%)", rs.squat > 0.01 and absf(drop - rs.squat) < 0.5 * rs.squat,
		"沈下 %.3f m / 式 %.3f m" % [drop, rs.squat])
	rd.world[0].queue_free()
	rs.world[0].queue_free()
	await steps(2)

	# d) 岸壁: 右舷側に岸壁があると船尾が吸い寄せられ、船首は岸壁から離れる (左へ回る)
	var bf := RestrictedWater.bank_force(1.0, 4.0, 4.0, 12.0, 4.0, 1.2, INF, 1.0)
	check("岸壁 (右舷) の力: 右舷へ吸い寄せ、船首は左へ", bf.x > 0.0 and bf.y < 0.0, "Y %.1f kN, N %.1f kN·m" % [bf.x / 1000.0, bf.y / 1000.0])
	var bf_sh := RestrictedWater.bank_force(1.0, 4.0, 4.0, 12.0, 4.0, 1.2, 1.2 * 1.2, 1.0)
	check("岸壁の力は浅いほど強い", bf_sh.x > 2.0 * bf.x, "%.1f → %.1f kN" % [bf.x / 1000.0, bf_sh.x / 1000.0])
	var w := make_world(0)
	ship = w[2]
	var ww := Waterway.new()
	w[0].add_child(ww)
	ship.waterway = ww
	await steps(2)
	ww.set_depth(1.5 * (ship.hull_depth + ship.design_waterline))
	ship.throttle_cmd = 1.0
	ship.throttle = 1.0
	await steps(hz * 20)
	var h0: float = ship.info().heading_deg
	ww.place_wall_beside(ship, ship.hull_beam, ship.hull_length, 1.0, ship.hull_beam)
	var max_bank := 0.0
	for i in hz * 6:
		await physics_frame
		max_bank = maxf(max_bank, ship.info().bank_kN)
	var dh := wrapf(ship.info().heading_deg - h0, -180.0, 180.0)
	# 舵の力と比べる (舵いっぱい・同じ速さの直圧力)
	var rud := ship.maneuver.rudder_forces(ship._u, 0.0, 0.0, deg_to_rad(ship.max_rudder_deg), ship._rps)
	check("岸壁に沿って走ると船首が岸壁から離れる (左へ回る)", dh < -1.0, "6 秒で %+.1f°" % dh)
	check("岸壁の吸い寄せの強さが舵いっぱいの力の 10〜80%", max_bank * 1000.0 > 0.1 * absf(rud.y) and max_bank * 1000.0 < 0.8 * absf(rud.y),
		"%.1f kN / 舵 %.1f kN" % [max_bank, absf(rud.y) / 1000.0])
	w[0].queue_free()
	await steps(2)

	# e) 浅すぎると水底に当たって止まる (座礁)
	w = make_world(0)
	ship = w[2]
	ww = Waterway.new()
	w[0].add_child(ww)
	ship.waterway = ww
	await steps(2)
	ww.set_depth(0.7 * (ship.hull_depth + ship.design_waterline))
	await steps(hz * 6)
	# 船体の原点から竜骨まで hull_depth
	var keel_y := ship.global_position.y - ship.hull_depth
	check("喫水より浅いと水底に乗って沈まない (竜骨が水底の上)", absf(keel_y + ww.depth) < 0.1 and absf(ship.linear_velocity.y) < 0.05,
		"竜骨 %.2f m / 水底 %.2f m" % [keel_y, -ww.depth])
	w[0].queue_free()
	await steps(2)


## その速さで直進の釣り合うプロペラ回転 (自航点)
func _self_prop(m: ShipManeuvering, u: float) -> float:
	var lo := 0.5
	var hi := 60.0
	for i in 50:
		var mid := 0.5 * (lo + hi)
		if m.forces(u, 0.0, 0.0, 0.0, mid).x > 0.0:
			hi = mid
		else:
			lo = mid
	return lo


# ======================================================================
# 風
# ======================================================================

func test_wind() -> void:
	var hz := Engine.physics_ticks_per_second
	# a) 面積: 水面より上が 長さ 10 × 高さ 2 × 幅 4 の箱 → 横 20 m², 正面 8 m², 中心の高さ 1 m
	var box := Ship._box_tris(Vector3(4.0, 3.0, 10.0), Vector3(0.0, 0.5, 2.0))
	var wl := WindLoad.from_triangles(box, 0.0, 0.0)
	check("風の面積: 横から見た面積", absf(wl.area_lateral - 20.0) < 1.0, "%.1f m² (正しくは 20)" % wl.area_lateral)
	check("風の面積: 正面から見た面積", absf(wl.area_front - 8.0) < 0.5, "%.1f m² (正しくは 8)" % wl.area_front)
	check("風の面積: 影の中心 (高さ 1 m、船体中央より 2 m 後ろ)", absf(wl.s_H - 1.0) < 0.1 and absf(wl.s_L + 2.0) < 0.2,
		"高さ %.2f m, 前後 %+.2f m" % [wl.s_H, wl.s_L])
	# b) 向き: 向かい風は後ろへ、右舷からの風は左舷へ押す。後ろの船室が押されると船首は風上へ
	var head := wl.forces(10.0, 0.0)
	var beam := wl.forces(0.0, 10.0)   # 風が右舷から (船から見て空気が左へ流れる → v_rw = v - v_w > 0)
	check("向かい風は船を後ろへ押す", head.x < 0.0 and absf(head.y) < 1.0e-6 * absf(head.x) + 1.0e-6)
	check("右舷からの風は左舷へ押し、船首を風上 (右) へ向ける (船室が後ろ)", beam.y < 0.0 and beam.z > 0.0,
		"Y %.0f N, N %.0f N·m" % [beam.y, beam.z])

	# c) 止まった船は真横からの風で風下へ流される。速さは風速の 2〜8% ほど (小型船の目安)
	var w := make_world(0)
	var ship: Ship = w[2]
	var ocean: Ocean = w[1]
	await steps(hz * 3)
	ocean.wind_override = 15.0
	# 船首は北 (-Z)。風は東から西へ (= 東の風): Ocean の角度で 180° (-X へ)
	ocean.wind_dir_deg = 180.0
	var p0 := ship.global_position
	var h0: float = ship.info().heading_deg
	await steps(hz * 60)
	var drift_v := ship.linear_velocity.x
	var ratio := -drift_v / 15.0
	check("横風で風下 (西) へ流される (風速の 2〜8%)", ratio > 0.02 and ratio < 0.08,
		"%.2f m/s (風速の %.1f%%)" % [-drift_v, ratio * 100.0])
	var heel: float = ship.info().roll_deg
	check("横風で風下へ傾く", heel > 0.05, "%.2f°" % heel)
	print("  風見: 60 秒で方位 %+.1f° (風上 = 東 = +)" % wrapf(ship.info().heading_deg - h0, -180, 180))
	w[0].queue_free()
	await steps(2)

	# d) 軽さ: 風・浅水・岸壁の計算を足しても 1 ステップの増えは 0.1 ms 未満
	w = make_world(0)
	ship = w[2]
	var ww := Waterway.new()
	w[0].add_child(ww)
	ship.waterway = ww
	await steps(2)
	ww.set_depth(2.0)
	ww.place_wall_beside(ship, ship.hull_beam, ship.hull_length, 1.0, 4.0)
	var xf := ship.global_transform
	var t0 := Time.get_ticks_usec()
	for i in 2000:
		ship._environment_forces(xf, xf.origin, 3.0, 0.2, ship.maneuver)
	var us := float(Time.get_ticks_usec() - t0) / 2000.0
	check("風・浅水・岸壁の計算が軽い (1 ステップ 100 μs 未満)", us < 100.0, "%.1f μs" % us)
	w[0].queue_free()
	await steps(2)


## 帆走: 横帆 1 枚・三角帆・スパンカーの小さな帆船。帆だけで走り、風上には向けず、傾き、間切って風上へ進む
func test_sails() -> void:
	check("帆の名前: 船員・帆船・帆柱は帆ではない", SailRig.is_sail_name("Sail_Main") and SailRig.is_sail_name("Outer_Jib") and SailRig.is_sail_name("大きな帆")
		and not SailRig.is_sail_name("Sailor") and not SailRig.is_sail_name("帆船") and not SailRig.is_sail_name("Sail_Cover"))
	var model := Node3D.new()
	model.set_meta("source_format", "gltf")
	var add := func(n: String, tris: PackedVector3Array):
		var mi := MeshInstance3D.new()
		mi.name = n
		mi.mesh = HullBuilder.to_mesh(tris, Color.WHITE)
		model.add_child(mi)
	add.call("Hull", HullBuilder.build(24.0, 6.0, 3.0, 1.8))
	add.call("Sail_Main", Ship._box_tris(Vector3(11.0, 9.0, 0.05), Vector3(0.0, 10.0, -1.5)))
	add.call("Yard_Main", Ship._box_tris(Vector3(12.0, 0.3, 0.3), Vector3(0.0, 14.6, -1.3)))
	add.call("Spanker", Ship._box_tris(Vector3(0.05, 6.0, 5.0), Vector3(0.0, 7.0, 6.5)))
	add.call("Sail_Jib", PackedVector3Array([Vector3(0, 3.5, -13), Vector3(0, 13, -4), Vector3(0, 4, -4)]))
	var an := HullAnalyzer.from_model(model)
	an.draft = 1.8
	var spec := an.analyze(false)
	check("帆を除いた船体の影だけを風の抵抗に使う", spec.wind.area_lateral < 90.0, "%.0f m²" % spec.wind.area_lateral)
	var world := Node3D.new()
	root.add_child(world)
	var ocean := Ocean.new()
	ocean.set_sea_state(0)
	ocean.wind_override = 0.0
	world.add_child(ocean)
	var ship := Ship.new()
	ship.ocean = ocean
	ship.spec = spec
	model.transform = spec.model_transform
	ship.set_visual(model)
	world.add_child(ship)
	var hz := Engine.physics_ticks_per_second
	await steps(hz)
	var rig := ship.sails
	var by := {}
	for s: Dictionary in rig.sails:
		by[s.name] = s
	check("帆を 3 枚見つけ、面積・種類・ヤードが合う", by.size() == 3 and by["Sail_Main"].square and not by["Spanker"].square and by["Spanker"].quad and not by["Sail_Jib"].quad
		and absf(by["Sail_Main"].area - 99.0) < 4.0 and absf(by["Sail_Jib"].area - 40.5) < 3.0 and by["Sail_Main"].nodes.size() == 2,
		str(rig.sails.map(func(s): return [s.name, s.square, snappedf(s.area, 0.1), s.nodes.size()])))
	check("スクリューの無い帆船は帆だけで走る", rig.sail_only())
	# 南風 (北へ吹く)。船首は東 = 右舷から真横の風
	ocean.wind_dir_deg = 270.0
	ocean.wind_override = 9.0
	ship.throttle_cmd = 1.0
	var place := func(hdg: float, v: float):
		ship.global_transform = Transform3D(Basis(Vector3.UP, -deg_to_rad(hdg)), Vector3(0, 0.0, 0))
		ship.linear_velocity = -ship.global_basis.z * v
		ship.angular_velocity = Vector3.ZERO
	var steer := func(want: float, n: int):
		for i in n:
			var h: float = ship.info().heading_deg
			ship.rudder_cmd = clampf((wrapf(want - h, -180.0, 180.0) + rad_to_deg(ship.angular_velocity.y) * 5.0) / 25.0, -1.0, 1.0)
			await physics_frame
	place.call(90.0, 1.0)
	await steer.call(90.0, hz * 40)
	var kn := ship.speed_knots()
	check("真横の風で帆だけで走る (機関は回らない)", kn > 4.0 and kn < 12.0 and ship.throttle == 0.0, "%.1f kn, 風 %.1f kn" % [kn, 9.0 * 1.944])
	check("真の風の向き", absf(wrapf(rig.wind_from - 180.0, -180.0, 180.0)) < 8.0, "%.0f°" % rig.wind_from)
	check("風下 (左) へ傾く", ship.info().roll_deg > 0.5 and ship.info().roll_deg < 25.0, "%.1f°" % ship.info().roll_deg)
	rig.draw(1.0)
	var yard := (model.get_node("Yard_Main") as Node3D)
	check("ヤードが風に合わせて回る", absf(by["Sail_Main"].ang) > 20.0 and not yard.transform.is_equal_approx(yard.get_meta(SailRig.BASE_META)), "%.0f°" % by["Sail_Main"].ang)
	# 裏帆で止まる
	rig.trim = SailRig.Trim.HEAVE_TO
	await steer.call(90.0, hz * 40)
	check("裏帆にすると行き足が落ちる", ship.speed_knots() < 0.6 * kn, "%.1f kn" % ship.speed_knots())
	rig.trim = SailRig.Trim.AUTO
	# 風上へ間切る (早送りの計算で 20 分)
	place.call(120.0, 3.0)
	var cr := ShipCruise.new()
	cr.begin(ship)
	var z0 := ship.global_position.z
	var sides := {}
	for i in 1200:
		var h := -rad_to_deg(cr.yaw)
		var want := rig.course_for(180.0, h, cr.vel.length(), 1.0)
		sides[rig._tack] = true
		ship.rudder_cmd = clampf((wrapf(want - h, -180.0, 180.0) - rad_to_deg(cr.rate) * 5.0) / 25.0, -1.0, 1.0)
		cr.advance(1.0)
	cr.end()
	check("真っ向かいの風でも、間切って風上へ進む", ship.global_position.z - z0 > 200.0 and sides.size() == 2, "%.0f m, %s" % [ship.global_position.z - z0, sides.keys()])
	# 強い風では帆を減らす・全部たたむ
	ocean.wind_override = 16.0
	await steps(hz * 25)
	check("おまかせは強い風で帆を減らす", rig.auto_level < 4 and rig.area_set() < 0.95 * rig.area_total, "段 %d, %.0f m²" % [rig.auto_level, rig.area_set()])
	ship.sail_cfg = {"engine": true, "level": 0}
	await steps(hz * 12)
	check("全部たたむと帆の力が無くなり、機関は使える", rig.last.length() < 1.0 and ship.throttle > 0.5)
	SailRig.restore(model)
	check("測り直す前に帆とヤードが元の向きへ戻る", yard.transform.is_equal_approx(Transform3D.IDENTITY))
	world.queue_free()
	await steps(2)


# ======================================================================
# 3D モデルから船を作る
# ======================================================================

func _node_of(tris: PackedVector3Array, fmt := "gltf") -> Node3D:
	var n := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = HullBuilder.to_mesh(tris, Color.RED)
	n.add_child(mi)
	n.set_meta("source_format", fmt)
	return n


func _analyze(tris: PackedVector3Array, draft: float, fmt := "gltf") -> HullSpec:
	var n := _node_of(tris, fmt)
	var an := HullAnalyzer.from_model(n)
	an.draft = draft
	n.free()
	return an.analyze()


func test_ios_pick_model_file() -> void:
	# iPad のファイル App で .obj と .mtl と画像をいっしょに選んだとき、本体を選ぶ
	var got := ModelPanel.pick_model_file(PackedStringArray(["/t/a.mtl", "/t/tex.png", "/t/ship.OBJ"]))
	check("iPad: いっしょに選んだファイルからモデル本体を選ぶ", got == "/t/ship.OBJ", got)
	check("iPad: glb を優先", ModelPanel.pick_model_file(PackedStringArray(["/t/a.obj", "/t/b.glb"])) == "/t/b.glb")
	check("iPad: モデルが無ければ空", ModelPanel.pick_model_file(PackedStringArray(["/t/a.png"])) == "")


func test_top_shift() -> void:
	# iPad の窓のボタン (高さ 40 pt、2 倍の画面、1 基準単位 = 1.6 px) の下に上の段が来る
	check("上の段: 隠すものが無ければ動かない", UiScale.top_shift(0.0, 1.6) == 0.0)
	var y := UiScale.TOP_MARGIN + UiScale.top_shift(80.0, 1.6)
	check("上の段: 窓のボタンの下に来る", y * 1.6 >= 80.0 and y * 1.6 < 100.0, "%.1f" % y)


func test_telemetry_fold() -> void:
	var hud := Hud.new()
	hud._root = Control.new()
	root.add_child(hud._root)
	hud._make_telemetry()
	hud._make_top_buttons()
	hud.nav = NavDisplay.new()
	await process_frame
	var tele := hud._telemetry
	var head := tele.get_child(0).get_child(0) as Button
	var open_h := tele.size.y
	UiScale.top = 30.0
	hud.fit_top()  # 開いたまま上の余白が変わっても、下端が固定されないこと
	await process_frame
	check("計器の枠: 上の余白の分だけ下がる", is_equal_approx(tele.position.y, 40.0) and is_equal_approx(tele.size.y, open_h))
	head.pressed.emit()
	await process_frame
	check("計器の枠: 畳むと縮む", tele.size.y < open_h * 0.5, "%.0f -> %.0f" % [open_h, tele.size.y])
	head.pressed.emit()
	await process_frame
	check("計器の枠: 開くと元の高さ", is_equal_approx(tele.size.y, open_h))
	UiScale.top = 0.0
	hud._root.queue_free()
	hud.nav.free()
	hud.free()


func test_vehicle_bundle() -> void:
	var a := "user://test_bundle_a"
	var b := "user://test_bundle_b"
	for d in [a, b]:
		ModelLoader._remove_dir(d)
		DirAccess.make_dir_recursive_absolute(d)
	var put := func(p: String, t: String):
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string(t)
		f.close()
	put.call(a + "/ship.obj", "mtllib ship.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl red\nf 1 2 3\n")
	put.call(a + "/ship.mtl", "newmtl red\nKd 1 0 0\n")
	VehicleLibrary.dir_override = a
	var stl := "solid x\nendsolid x\n".to_utf8_buffer()
	var recs := []
	for n in ["一号", "二号", "三号", "四号"]:
		var r := VehicleLibrary.new_record()
		r["name"] = n
		r["ship"] = {"length_m": 100.0}
		r["model"] = {"name": "x.glb", "ext": "glb", "sha256": "ab".repeat(32)} if n == "四号" else \
			(VehicleLibrary.store_model("ship.obj", a + "/ship.obj", PackedByteArray()) if n == "三号" else VehicleLibrary.store_model("a.stl", "", stl))
		VehicleLibrary.save_record(r)
		recs.append(r)
	var zip := "user://test_bundle.zip"
	var w := VehicleBundle.new()
	var ok := w.begin_write(zip, "me", 4)
	for r in recs:
		ok = w.write_vehicle(r) and ok
	check("まとめ書き出し: 4 台、モデルの無いものが分かる", w.end_write() and ok and Array(w.no_model) == ["四号"], str(w.no_model))
	var zr := ZIPReader.new()
	zr.open(zip)
	var models := Array(zr.get_files()).filter(func(f): return f.begins_with("models/"))
	var text := zr.read_file("vehicles/%s.json" % recs[2]["id"]).get_string_from_utf8()
	zr.close()
	check("まとめ書き出し: 同じモデルは 1 つ、端末の場所は入れない", models.size() == 2 and not text.contains("user://"), str(models))
	check("まとめ書き出し: 見分けられる", VehicleBundle.is_bundle(zip) and not VehicleBundle.is_bundle(a + "/ship.obj"))
	var load_zip := func(user: String) -> VehicleBundle:
		var x := VehicleBundle.new()
		for e in x.begin_read(zip, user):
			x.read_vehicle(e)
		x.end_read()
		return x
	VehicleLibrary.dir_override = b
	var x: VehicleBundle = load_zip.call("me")
	check("まとめ読み込み: 空のデバイスに 4 台", x.added == 4 and x.failed == 0 and Array(x.no_model) == ["四号"], x.summary())
	var got := VehicleLibrary.load_record(recs[2]["id"])
	var m := ModelLoader.load_model(VehicleLibrary.model_path(got.get("model", {})))
	var red: bool = m != null and (m.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh.surface_get_material(0).albedo_color.is_equal_approx(Color.RED)
	check("まとめ読み込み: OBJ は色 (.mtl) ごと戻る", red and got["name"] == "三号" and got["ship"]["length_m"] == 100.0)
	if m:
		m.free()
	# 新しい方を残す / 消したものは戻る / モデルだけ無ければ補う
	var one := VehicleLibrary.load_record(recs[0]["id"])
	one["name"] = "一号改"
	VehicleLibrary.save_record(one)
	VehicleLibrary.delete_record(recs[2]["id"])
	DirAccess.remove_absolute(VehicleLibrary.model_path(VehicleLibrary.load_record(recs[1]["id"])["model"]))
	x = load_zip.call("me")
	var back := VehicleLibrary.load_record(recs[2]["id"])
	check("まとめ読み込み: 新しい方は残し、消したものは戻す", x.added == 1 and x.kept == 3 and x.updated == 0
		and VehicleLibrary.load_record(recs[0]["id"])["name"] == "一号改" and not back.get("deleted", false)
		and int(back["rev"]) == 3, x.summary() + str(back.get("rev")))
	check("まとめ読み込み: 無くなったモデルを補う", VehicleLibrary.model_path(VehicleLibrary.load_record(recs[1]["id"])["model"]) != "")
	# 別の人が読む: id は新しく、2 度読んでも増えない
	ModelLoader._remove_dir(b)
	x = load_zip.call("other")
	var ids := VehicleLibrary.list().map(func(r): return r["id"])
	var x2: VehicleBundle = load_zip.call("other")
	check("まとめ読み込み: 別の人の乗り物は新しい id で、2 度目は増えない", x.added == 4 and not recs[0]["id"] in ids
		and x2.added == 0 and x2.kept == 4 and VehicleLibrary.list().size() == 4, x2.summary())
	VehicleLibrary.dir_override = ""
	for d in [a, b]:
		ModelLoader._remove_dir(d)
	DirAccess.remove_absolute(zip)


## 保存した船のモデルの差し替え: 設定と位置が残り、読めないときは元のまま、前のモデルに戻せる
func test_model_swap() -> void:
	VehicleLibrary.dir_override = "user://test_swap"
	ModelLoader._remove_dir("user://test_swap")
	ModelLoader._remove_dir("user://test_swap_src")
	DirAccess.make_dir_recursive_absolute("user://test_swap_src")
	# 船体 (12 m) を k 倍して d だけずらした .obj。bow = 船首に足す棒の長さ
	var obj := func(nm: String, k: float, d: Vector3, bow := 0.0) -> String:
		var tris := HullBuilder.build()
		var t := ""
		var z := 0.0
		for v in tris:
			z = minf(z, v.z)
		for q in [Vector3(-0.05, 0.5, z), Vector3(0.05, 0.5, z), Vector3(0, 0.5, z - bow)] if bow > 0.0 else []:
			tris.append(q)
		for v in tris:
			var w := v * k + d
			t += "v %f %f %f\n" % [w.x, w.y, w.z]
		for i in range(1, tris.size() + 1, 3):
			t += "f %d %d %d\n" % [i, i + 1, i + 2]
		var p := "user://test_swap_src/" + nm
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string(t)
		f.close()
		return p
	var p := ModelPanel.new()
	root.add_child(p)
	var ready := func():
		while p._task >= 0 or p._settling or (int(p._record.get("rev", 0)) > 0 and String(p._record["model"].get("sha256", "")) == ""):
			await process_frame
		await process_frame
	await p._load_path(obj.call("a.obj", 1.0, Vector3.ZERO))
	await ready.call()
	p._name.text = "改良する船"
	p.funnel_tab.set_funnels([{"base": [0.0, 2.0, 1.0], "height": 2.0, "diameter": 0.5, "type": "coal"}], p.funnel_tab.mt)
	p.views = [{"name": "甲板", "pos": [0.5, 2.0, -3.0], "dir": [0.0, 0.0, -1.0]}]
	p._turn.set_value_no_signal(7.0)
	await p._save(false)
	var id: String = p._record["id"]
	var first := VehicleLibrary.load_record(id)
	var at := func(r: Dictionary) -> Vector3:
		var b: Array = r["funnels"][0]["base"]
		return SisterShips.xf_of(r["frame"]) * Vector3(b[0], b[1], b[2])
	var swap := func(path: String) -> Dictionary:
		p._swap = VehicleLibrary.load_record(id)
		await p._load_path(path)
		await ready.call()
		return VehicleLibrary.load_record(id)
	# 同じ座標のまま船首を伸ばした: 縮尺と位置は変わらない
	var r: Dictionary = await swap.call(obj.call("b.obj", 1.0, Vector3.ZERO, 1.0))
	check("差し替え: 同じ記録のままモデルだけ替わる", r["model"]["sha256"] != first["model"]["sha256"] and r["name"] == "改良する船" and r["turn_diameter"] == 7.0
		and VehicleLibrary.list().size() == 1, "%s %s" % [r["turn_diameter"], VehicleLibrary.list().size()])
	check("差し替え: 伸ばしても縮尺は同じ、煙突・視点はモデルの同じ所", absf(r["frame"]["loa"] - first["frame"]["loa"] - 1.0) < 0.05
		and r["funnels"][0]["base"] == first["funnels"][0]["base"] and r["views"][0]["pos"] == first["views"][0]["pos"], "%.2f → %.2f m" % [first["frame"]["loa"], r["frame"]["loa"]])
	# 読めないファイル: 記録も、開いている船もそのまま
	var bad := FileAccess.open("user://test_swap_src/bad.glb", FileAccess.WRITE)
	bad.store_string("x")
	bad.close()
	var same: Dictionary = await swap.call("user://test_swap_src/bad.glb")
	check("差し替え: 読めないファイルなら元のまま", same == r and p._cfg_pending.is_empty() and p._file_name == "b.obj")
	await p.unswap(id)
	await ready.call()
	var back := VehicleLibrary.load_record(id)
	check("差し替え: 前のモデルに戻せる", back["model"]["sha256"] == first["model"]["sha256"] and back["funnels"] == first["funnels"]
		and back["before_swap"]["model"]["sha256"] == r["model"]["sha256"] and absf(p.spec.length_overall - first["frame"]["loa"]) < 0.01)
	# 単位と原点が違うモデル: 大きさを合わせ、煙突は船の同じ所へ動かす
	var c: Dictionary = await swap.call(obj.call("c.obj", 39.37, Vector3(0, 100, 900)))
	check("差し替え: 単位・原点が違っても、大きさと煙突の場所が合う", absf(c["frame"]["loa"] - first["frame"]["loa"]) < 0.02
		and (at.call(c) as Vector3).distance_to(at.call(first)) < 0.1 and absf(c["funnels"][0]["height"] - 2.0) < 0.05,
		"%s → %s  全長 %.2f  喫水 %.2f → %.2f" % [at.call(first), at.call(c), c["frame"]["loa"], first["frame"]["draft"], c["frame"]["draft"]])
	# 前後が逆に見分けられた船: 元の向きのまま
	p._want["flip"] = true
	p._run()
	await ready.call()
	var f0 := VehicleLibrary.load_record(id)
	f0["frame"] = c["frame"]  # 元の向きは flip なし、記録は flip あり = 見分けが逆になったのと同じ
	VehicleLibrary.write_raw(f0)
	var f1: Dictionary = await swap.call(obj.call("d.obj", 39.37, Vector3(0, 100, 900), 0.1))
	check("差し替え: 船首の見分けが変わっても元の向きのまま", ModelPanel._near(SisterShips.xf_of(f1["frame"]).basis.orthonormalized(), SisterShips.xf_of(c["frame"]).basis.orthonormalized()))
	p.queue_free()
	ModelLoader._remove_dir("user://test_swap")
	ModelLoader._remove_dir("user://test_swap_src")
	VehicleLibrary.dir_override = ""


## 姉妹船: 原点・向き・大きさの違うモデルでも、視点と煙突が船の同じ所に来る。変えた項目だけが写る
func test_sister_ships() -> void:
	VehicleLibrary.dir_override = "user://test_sisters"
	ModelLoader._remove_dir("user://test_sisters")
	var xa := Transform3D(Basis.IDENTITY, Vector3(0, -10, 3))
	var xb := Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * 0.5), Vector3(1, -4, -20))
	var a := VehicleLibrary.new_record()
	a.merge({"name": "A", "frame": SisterShips.make_frame(xa, 200.0, 10.0), "ship": {"length_m": 200.0, "flip_bow": true},
		"lights": {"area_w": 5}, "turn_diameter": 3.0}, true)
	var b := VehicleLibrary.new_record()
	b.merge({"name": "B", "frame": SisterShips.make_frame(xb, 220.0, 11.5), "ship": {"length_m": 220.0, "flip_bow": false}, "axes": {"x": 1}}, true)
	var put := func(r: Dictionary, x: Transform3D, eye: Vector3, dir: Vector3) -> void:
		var p := x.affine_inverse() * eye
		var d := (x.affine_inverse().basis * dir).normalized()
		r["bridge"] = [p.x, p.y, p.z]
		r["views"] = [{"name": "甲板", "pos": [p.x, p.y, p.z], "dir": [d.x, d.y, d.z]}]
		r["funnels"] = [{"base": [p.x, p.y, p.z], "height": 20.0, "diameter": 6.0, "type": "coal"}]
	put.call(a, xa, Vector3(4, 20, -50), Vector3(0.6, 0.0, -0.8))
	VehicleLibrary.save_record(a)
	VehicleLibrary.save_record(b)
	SisterShips.share(a, [b], ["views", "funnels", "lights"])
	VehicleLibrary.save_record(a)
	var got := VehicleLibrary.load_record(b["id"])
	var v3 := func(q: Array) -> Vector3: return Vector3(q[0], q[1], q[2])
	var want := Vector3(4.4, 30.0 * 1.1 - 11.5, -55.0)  # 前後・左右は長さの比、高さは船底から
	check("姉妹船: 視点が船の同じ所に来る", (xb * v3.call(got["views"][0]["pos"])).distance_to(want) < 0.01
		and (xb * v3.call(got["bridge"])).distance_to(want) < 0.01
		and (xb.basis * v3.call(got["views"][0]["dir"])).normalized().distance_to(Vector3(0.6, 0, -0.8)) < 0.001, str(xb * v3.call(got["bridge"])))
	check("姉妹船: 煙突の位置と大きさ", (xb * v3.call(got["funnels"][0]["base"])).distance_to(want) < 0.01 and absf(got["funnels"][0]["height"] - 22.0) < 0.01)
	check("姉妹船: 選ばない項目・向き・名前は写さない", not got.has("turn_diameter") and got["ship"]["length_m"] == 220.0 and got["name"] == "B" and got.has("axes"))
	check("姉妹船: 互いに相手が見える", SisterShips.others(a).size() == 1 and SisterShips.others(got).size() == 1)
	# 配置: 位置・向き・面の大きさは船に合わせて写し、モデルの中のランプを動かした記録は船ごとに残す
	var fa := {"kind": "panel", "a": 1.0, "b": 2.0, "w": 50.0}
	var pose := Transform3D(Basis(Vector3(1, 2, 3).normalized(), 0.7), Vector3(4, 20, -50))
	Fittings.set_pose(fa, pose, xa)
	var fr := {"id": "x", "frame": a["frame"], "fittings": [fa, {"kind": "empty", "nodes": {"a": []}}]}
	var to := {"id": "y", "frame": b["frame"], "fittings": [{"kind": "lamp", "pos": [0, 0, 0]}, {"kind": "empty", "nodes": {"b": []}}]}
	SisterShips.copy_parts(fr, to, ["fittings"])
	var fb: Dictionary = to["fittings"][0]
	var pb := Fittings.pose(fb, xb)
	check("姉妹船: 配置の位置・向き・大きさ", to["fittings"].size() == 2 and pb.origin.distance_to(want) < 0.01
		and pb.basis.is_equal_approx(pose.basis) and absf(fb["b"] - 2.2) < 0.001 and fb["w"] == 50.0, str(pb))
	check("姉妹船: モデルの中のランプの位置は船ごと", to["fittings"][1]["nodes"].has("b"))
	SisterShips.copy_parts({"frame": a["frame"]}, to, ["fittings"])
	check("姉妹船: 配置を全部消したときも、船ごとの分は残る", to["fittings"].size() == 1 and to["fittings"][0]["kind"] == "empty")
	# B で変えると A に戻る。変えていない項目は触らない
	var base := SisterShips.norm(got)
	got["lights"] = {"area_w": 9}
	VehicleLibrary.save_record(got)
	var before := VehicleLibrary.load_record(a["id"])
	check("姉妹船: 変えた項目だけ写す", SisterShips.changed(base, SisterShips.norm(got), SisterShips.parts_of(got)) == ["lights"] and SisterShips.push(base, got) == 1)
	var after := VehicleLibrary.load_record(a["id"])
	check("姉妹船: 相手に反映される", after["lights"]["area_w"] == 9.0 and after["views"] == before["views"] and int(after["rev"]) == int(before["rev"]) + 1)
	check("姉妹船: 変えていなければ相手を書かない", SisterShips.push(SisterShips.norm(got), got) == 0)
	SisterShips.copy_parts(a, got, ["size"])
	check("姉妹船: 寸法は写しても前後反転は写さない", got["ship"]["length_m"] == 200.0 and got["ship"]["flip_bow"] == false)
	got.erase("sister")
	VehicleLibrary.save_record(got)
	check("姉妹船: 外すと共有しない", SisterShips.others(after).is_empty())
	ModelLoader._remove_dir("user://test_sisters")
	await _sister_panel()
	ModelLoader._remove_dir("user://test_sisters")
	VehicleLibrary.dir_override = ""


## 姉妹船: 画面から。モデルを読んで保存した 2 隻を共有し、片方を直すと両方の記録が変わる
func _sister_panel() -> void:
	var p := ModelPanel.new()
	root.add_child(p)
	var last := ConfigFile.new()
	last.load(ModelPanel.SETTINGS)
	var ids := []
	for i in 2:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var box := BoxMesh.new()
		box.size = Vector3(4, 3, 24)
		# 2 隻目は大きさが 2 倍・原点が違うモデル
		st.append_from(box, 0, Transform3D(Basis.from_scale(Vector3.ONE * (1.0 + i)), Vector3(0, 5.0 * i, 7.0 * i)))
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		var holder := Node3D.new()
		holder.add_child(mi)
		mi.owner = holder
		var doc := GLTFDocument.new()
		var gs := GLTFState.new()
		doc.append_from_scene(holder, gs)
		p._load_bytes(doc.generate_buffer(gs), "box%d.glb" % i)
		holder.free()
		await _wait_panel(p)
		p._name.text = "箱%d" % i
		await p._save(false)
		ids.append(p._record["id"])
	var len1 := p.spec.length_overall
	p.set_bridge_eye(Vector3(0, 4, -0.25 * len1), true)
	p.sister_tab.refresh()
	check("姉妹船の画面: 相手の候補が出る", p.sister_tab._ids == [ids[0]] and p.sister_tab._pull.visible)
	# 位置の手がかりの無い古い記録でも、モデルを読んで合わせる
	var old := VehicleLibrary.load_record(ids[0])
	var f0: Dictionary = old["frame"]
	old.erase("frame")
	VehicleLibrary.write_raw(old)
	await p.sister_tab._do_push()
	var r0 := VehicleLibrary.load_record(ids[0])
	check("姉妹船の画面: 古い記録の形も調べられる", SisterShips.same_frame(r0.get("frame", {}), f0))
	var x: Array = r0["frame"]["xf"]
	var z0: float = float(x[2]) * r0["bridge"][0] + float(x[5]) * r0["bridge"][1] + float(x[8]) * r0["bridge"][2] + float(x[11])
	check("姉妹船の画面: 視点が相手に写る", absf(z0 / r0["frame"]["loa"] + 0.25) < 0.01, "%.3f" % (z0 / r0["frame"]["loa"]))
	p._light_w.value = 77.0
	await process_frame
	check("姉妹船の画面: あとから変えた明かりも相手に写る", VehicleLibrary.load_record(ids[0])["lights"]["area_w"] == 77.0)
	# 相手を開いて直すと、こちらに戻る
	await p.open_record(VehicleLibrary.load_record(ids[0]))
	await _wait_panel(p)
	p._light_w.value = 55.0
	await process_frame
	check("姉妹船の画面: 相手で変えても戻ってくる", VehicleLibrary.load_record(ids[1])["lights"]["area_w"] == 55.0)
	# 外して別の値にしてから、相手の設定を取り込む
	await p.sister_tab._do_leave()
	p._light_w.value = 11.0
	await process_frame
	check("姉妹船の画面: 外すと写らない", VehicleLibrary.load_record(ids[1])["lights"]["area_w"] == 55.0)
	p.sister_tab.refresh()
	await p.sister_tab._do_pull()
	await _wait_panel(p)
	check("姉妹船の画面: 相手の設定を取り込んで開き直す", p._light_w.value == 55.0 and SisterShips.others(p._record).size() == 1
		and VehicleLibrary.load_record(ids[0])["lights"]["area_w"] == 55.0)
	last.save(ModelPanel.SETTINGS)
	p.queue_free()
	await process_frame


func _wait_panel(p: ModelPanel) -> void:
	for i in 4000:
		await process_frame
		OS.delay_msec(5)  # 計算は別スレッド。本当の時間を待つ
		if not p._settling and p._task < 0 and p.spec != null:
			return


func test_vehicle_library() -> void:
	VehicleLibrary.dir_override = "user://test_vehicles"
	for f in DirAccess.get_files_at("user://test_vehicles"):
		DirAccess.remove_absolute("user://test_vehicles/" + f)
	var r := VehicleLibrary.new_record()
	r["name"] = "テスト船"
	r["model"] = VehicleLibrary.store_model("a.stl", "", "solid x\nendsolid x\n".to_utf8_buffer())
	var rot := Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, PI * 0.5)
	r["ship"] = {"rotation": ModelPanel._basis_to_array(rot), "length_m": 12.5, "mass_t": 3.0}
	check("乗り物: 保存できる", VehicleLibrary.save_record(r))
	VehicleLibrary.save_record(r)
	var back := VehicleLibrary.load_record(r["id"])
	var w := ModelPanel.want_from_record(back)
	check("乗り物: 名前・向き・寸法が戻る", back.get("name") == "テスト船" and int(back.get("rev")) == 2
		and (w["rot"] as Basis).is_equal_approx(rot) and is_equal_approx(w["length"], 12.5) and w["draft"] == 0.0, str(back))
	var flipped := ModelPanel._basis_to_array(Basis(Vector3.UP, PI))
	check("乗り物: 開いただけでは上書きしない (同じ設定)", ModelPanel._same_settings(back["ship"], JSON.parse_string(JSON.stringify(back["ship"])))
		and not ModelPanel._same_settings(back["ship"], {"rotation": flipped, "length_m": 12.5, "mass_t": 3.0}))
	check("乗り物: モデルのコピーから開ける", VehicleLibrary.model_path(back["model"]).ends_with(".stl"))
	check("乗り物: 一覧に出る", VehicleLibrary.list().size() == 1)
	VehicleLibrary.delete_record(r["id"])
	check("乗り物: 消すとモデルのコピーも消える", VehicleLibrary.list().is_empty()
		and DirAccess.get_files_at("user://test_vehicles/models").is_empty())
	VehicleLibrary.dir_override = ""
	var raw := PackedByteArray()
	for i in 100000:
		raw.append(i % 251 if i % 3 else 7)
	var packed := VehicleSync.pack(raw)
	check("同期: モデルを縮めて戻せる", packed.size() < raw.size() and VehicleSync.unpack(packed) == raw, "%d -> %d" % [raw.size(), packed.size()])


func _mesh_part(n: Node3D, tris: PackedVector3Array) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = HullBuilder.to_mesh(tris, Color.RED)
	n.add_child(mi)


func _box_tris(lo: Vector3, hi: Vector3) -> PackedVector3Array:
	var bm := BoxMesh.new()
	bm.size = hi - lo
	var arr := bm.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var out := PackedVector3Array()
	for i in idx:
		out.append(v[i] + (lo + hi) * 0.5)
	return out


## 球状船首・スクリュー・舵が別の部品になった 100 m の船:
## 物理の船体が球状船首の先まで届き (船首材の前の水は埋めない)、スクリューと舵は入らない
func test_model_bulb_and_appendages() -> void:
	var base := HullBuilder.build(100.0, 16.0, 6.0, 5.0, 40, 12)
	# 球状船首: 長さ 10 m・幅 3 m・高さ 3 m、中心は喫水線の 4 m 下、船首材より 5 m 前へ出る
	var bulb := PackedVector3Array()
	for p in HullBuilder.build(10.0, 3.0, 1.5, 1.5, 12, 8):
		bulb.append(p + Vector3(0.0, -4.0, -50.0))
	var parts := [base, bulb]
	var app: Array[PackedVector3Array] = []
	for sx in [-1.0, 1.0]:
		app.append(_box_tris(Vector3(4.0 * sx - 1.6, -5.6, 44.0), Vector3(4.0 * sx + 1.6, -2.4, 44.6)))  # スクリュー
	app.append(_box_tris(Vector3(-0.15, -5.0, 50.5), Vector3(0.15, -1.0, 53.5)))  # 舵 (船尾の後ろ)
	var run := func(with_bulb: bool, with_app: bool) -> HullSpec:
		var n := Node3D.new()
		_mesh_part(n, base)
		if with_bulb:
			_mesh_part(n, bulb)
		if with_app:
			for t in app:
				_mesh_part(n, t)
		var an := HullAnalyzer.from_model(n)
		n.free()
		an.draft = 6.0
		return an.analyze(false)
	var plain: HullSpec = run.call(false, false)
	var full: HullSpec = run.call(true, true)
	var nob: HullSpec = run.call(false, true)
	# 船首の喫水線の先と、喫水線の 4 m 下の先 (物理の船体の座標)
	var tip := func(sp: HullSpec, y: float) -> float:
		var zmin := 1.0e9
		var t := sp.tris
		for i in range(0, t.size(), 3):
			for e in 3:
				var p := t[i + e]
				var q := t[i + (e + 1) % 3]
				if (p.y - y) * (q.y - y) < 0.0:
					zmin = minf(zmin, lerpf(p.z, q.z, (y - p.y) / (q.y - p.y)))
		return zmin
	var wl_tip: float = tip.call(full, -0.05)
	var bulb_tip: float = tip.call(full, -4.0)
	check("球状船首: 物理の船体が球状船首の先まで届く (喫水線の船首より 5 m 前、±1 m)",
		absf((wl_tip - bulb_tip) - 5.0) < 1.0, "喫水線の先より %.2f m 前" % (wl_tip - bulb_tip))
	# 喫水線の 1.5 m 下 (球状船首の上、船首材の前は水) では前へ出ない
	var mid_tip: float = tip.call(full, -1.5)
	check("球状船首: 球状船首と船首材の間の水を埋めない", mid_tip > bulb_tip + 3.0,
		"喫水線 %.2f / 1.5 m 下 %.2f / 4 m 下 %.2f" % [wl_tip, mid_tip, bulb_tip])
	check("球状船首: 喫水線の長さ・幅は変わらない", absf(full.length - plain.length) < 1.0 and absf(full.beam - plain.beam) < 0.1,
		"L %.2f / %.2f m B %.2f / %.2f m" % [full.length, plain.length, full.beam, plain.beam])
	check("スクリュー・舵: 物理の船体に入らない (排水量・幅・水線長が同じ)",
		absf(nob.volume - plain.volume) / plain.volume < 0.005 and absf(nob.beam - plain.beam) < 0.05 and absf(nob.length - plain.length) < 0.5,
		"V %.1f / %.1f m³ B %.2f / %.2f m" % [nob.volume, plain.volume, nob.beam, plain.beam])


## 名前が「舵」「Propeller」の部品: 舵の面積を物理に使い、舵角・回転に合わせて動く
func test_rudder_prop_parts() -> void:
	check("舵・スクリュー: 名前の見分け", ShipAppendages.classify("Rudder.001") == "rudder" and ShipAppendages.classify("舵") == "rudder"
		and ShipAppendages.classify("スクリュー_左") == "prop" and ShipAppendages.classify("prop_L") == "prop"
		and ShipAppendages.classify("Propeller Shaft") == "" and ShipAppendages.classify("操舵室") == ""
		and ShipAppendages.classify("舵輪") == "" and ShipAppendages.classify("property") == ""
		and ShipAppendages.classify("外輪_001") == "paddle" and ShipAppendages.classify("Paddle Wheel L") == "paddle"
		and ShipAppendages.classify("外輪カバー") == "" and ShipAppendages.classify("paddle box") == "")
	var n := Node3D.new()
	_mesh_part(n, HullBuilder.build(100.0, 16.0, 6.0, 5.0, 40, 12))
	var bulb := PackedVector3Array()
	for p in HullBuilder.build(10.0, 3.0, 1.5, 1.5, 12, 8):
		bulb.append(p + Vector3(0.0, -4.0, -50.0))
	_mesh_part(n, bulb)
	for sx in [-1.0, 1.0]:
		_mesh_part(n, _box_tris(Vector3(4.0 * sx - 1.6, -5.6, 44.0), Vector3(4.0 * sx + 1.6, -2.4, 44.6)))
		n.get_child(n.get_child_count() - 1).name = "Propeller_%d" % int(sx)
	_mesh_part(n, _box_tris(Vector3(-0.15, -5.0, 50.5), Vector3(0.15, -1.0, 53.5)))
	n.get_child(n.get_child_count() - 1).name = "Rudder"
	var an := HullAnalyzer.from_model(n)
	an.draft = 6.0
	var sp := an.analyze(false)
	ShipAppendages.measure(n, sp)
	check("舵: モデルの舵の面積 (横から 4 m × 3 m = 12 m²) を使う", sp.rudder_from_model and absf(sp.rudder_area - 12.0) < 0.3,
		"%.2f m² span %.2f m" % [sp.rudder_area, sp.rudder_span])
	# 水面の上まで伸びた舵: 力の中心は水面下の部分の真ん中 (NiceBoat で舵が効かず、旋回から抜け出せなかった)
	var tall := Node3D.new()
	_mesh_part(tall, _box_tris(Vector3(-0.15, -4.0, 50.5), Vector3(0.15, 6.0, 53.5)))
	tall.get_child(0).name = "Rudder"
	var sp2 := HullSpec.new()
	sp2.length = 100.0
	sp2.draft = 6.0
	ShipAppendages.measure(tall, sp2)
	check("舵: 水面の上まで伸びていても、力の中心は水面下の真ん中", sp2.rudder_from_model
		and absf(sp2.rudder_center.y + 2.0) < 0.05 and absf(sp2.rudder_area - 12.0) < 0.3, "%s %.1f m²" % [sp2.rudder_center, sp2.rudder_area])
	tall.free()
	check("スクリュー: モデルから 2 個・直径 3.2 m・船尾の位置", sp.prop_from_model and sp.n_props == 2
		and absf(sp.propeller_diameter - 3.2) < 0.1 and sp.prop_center.z > 0.4 * sp.length and absf(sp.prop_center.y + 4.0) < 0.3,
		"%d 個 D %.2f m %s" % [sp.n_props, sp.propeller_diameter, sp.prop_center])
	# 機関は同じ設計速力で押せる大きさのまま (推力の合計は直径・数が変わっても同じ回転の式で一致)
	var mm := ShipManeuvering.new()
	mm.D_p = sp.propeller_diameter
	mm.n_props = sp.n_props
	var nmax := sqrt(sp.max_thrust / (mm.RHO * mm.k0 * pow(mm.D_p, 4.0) * mm.n_props))
	var u := sp.design_speed
	var xp := mm.propeller_force(u, 0.0, 0.0, nmax)
	check("スクリュー: 設計速力で抵抗×余裕を押せる", absf(xp / float(sp.get_meta("need_resist")) - 1.0) < 0.05, "%.0f / %.0f N" % [xp, sp.get_meta("need_resist")])
	var ship := Node3D.new()
	var vis := Node3D.new()
	ship.add_child(vis)
	vis.add_child(n)
	n.transform = sp.model_transform
	var ap := ShipAppendages.new()
	ap.setup(ship, vis, sp.length, sp.draft)
	var rud: MeshInstance3D = n.get_node("Rudder")
	var before := ShipAppendages.rel_xf(rud, ship) * rud.get_aabb()
	var prop: MeshInstance3D = n.get_node("Propeller_1")
	var pc0 := (ShipAppendages.rel_xf(prop, ship) * prop.get_aabb()).get_center()
	ap.update(0.05, 2.0, deg_to_rad(30.0))
	var after := ShipAppendages.rel_xf(rud, ship) * rud.get_aabb()
	var pc1 := (ShipAppendages.rel_xf(prop, ship) * prop.get_aabb()).get_center()
	check("舵・スクリュー: 3 個見つかる", ap.parts.size() == 3, str(ap.parts.size()))
	# 右へ曲がる舵角: 舵の後縁が右舷 (+X) へ振れ、高さは変わらない
	check("舵: 右舵で後縁が右舷へ振れる", after.end.x > before.end.x + 0.8 and absf(after.position.y - before.position.y) < 0.01,
		"x %.2f -> %.2f" % [before.end.x, after.end.x])
	check("スクリュー: 自分の中心のまわりに回る", pc0.distance_to(pc1) < 0.05 and absf(prop.transform.basis.x.y) > 0.1, str(pc1 - pc0))
	# ギズモで直した舵の軸 (10° 傾け、0.5 m 後ろへ): 船の座標で使われ、保存して読み直しても同じ
	var tilt_ax := Basis(Vector3(1, 0, 0), deg_to_rad(-10.0)) * Vector3.UP
	var piv := (ap.parts.filter(func(q): return q.kind == "rudder")[0].pivot as Vector3) + Vector3(0, 0, 0.5)
	ShipAppendages.set_override(rud, ship, piv, tilt_ax)
	var d := ShipAppendages.overrides_to_dict(n)
	ShipAppendages.clear_override(rud)
	ShipAppendages.overrides_from_dict(n, JSON.parse_string(JSON.stringify(d)))
	var ap2 := ShipAppendages.new()
	ap2.setup(ship, vis, sp.length, sp.draft)
	var rp: Dictionary = ap2.parts.filter(func(q): return q.kind == "rudder")[0]
	check("舵: ギズモで直した軸を保存・読み直して使う", d.size() == 1 and (rp.pivot as Vector3).distance_to(piv) < 1e-3
		and (rp.axis as Vector3).dot(tilt_ax) > 0.9999, "%s %s" % [rp.pivot, rp.axis])
	ship.free()
	# 3 枚羽根 (外形の箱の中心は軸からずれる) で、軸を 8° 傾けたスクリュー
	var blades := PackedVector3Array()
	for b in 3:
		var a0 := TAU * b / 3.0
		var dir := Vector3(cos(a0), sin(a0), 0.0)
		var side := Vector3(-sin(a0), cos(a0), 0.0)
		var tip := dir * 2.0
		blades.append_array([dir * 0.3 - side * 0.4, tip, dir * 0.3 + side * 0.4 + Vector3(0, 0, 0.2)])
		blades.append_array([dir * 0.3 + side * 0.4 + Vector3(0, 0, 0.2), tip, dir * 0.3 - side * 0.4])
	var tilt := Transform3D(Basis(Vector3(1, 0, 0), deg_to_rad(8.0)), Vector3(3.0, -4.0, 40.0))
	var hx := ShipAppendages.hub_axis(tilt * blades)
	var want_axis := tilt.basis * Vector3(0, 0, 1)
	check("スクリュー: 3 枚羽根・斜めの軸でも本当の軸で回す", ((hx[0] as Vector3) - tilt.origin).cross(want_axis).length() < 0.02
		and absf((hx[1] as Vector3).dot(want_axis)) > 0.999, "%s %s" % [hx[0], hx[1]])


## ギズモ: 矢印を掴んで動かすとその向きだけに動き、輪を掴んで回すとその軸のまわりに回る
## 「配置」: 置いた物の位置・向き・左右対称、明かり、船への付け方、重心、モデルの向き
func test_signal_flags() -> void:
	check("信号旗: 同じ文字は代表旗", FlagCode.hoist("AAB") == "A!B" and FlagCode.hoist("1100") == "1!0#" and FlagCode.hoist("L2330") == "L23@0", FlagCode.hoist("1100"))
	check("信号旗: 文字の直し", FlagCode.clean("ｕｗ１　jd!x") == "UW1 JDX", FlagCode.clean("ｕｗ１　jd!x"))
	var ok := true
	for g in FlagCode.MEANINGS:
		for m in g[1]:
			ok = ok and (m[0] == "=" or FlagCode.clean(m[0]) == m[0]) and Glyphs.can_show(m[1])
	check("信号旗: 一覧の信号と文字が使える", ok)
	check("信号旗: 自動 (出港前・水先人・浸水・夜)", FlagSignals.choose({"moored": true, "standby": true})[0] == "P"
		and FlagSignals.choose({"pilot": true, "moored": true})[0] == "H" and FlagSignals.choose({"leak": true, "pilot": true})[0] == "JW"
		and FlagSignals.choose({"doomed": true, "night": true})[0] == "" and FlagSignals.choose({})[0] == "")
	# 手で選んだ旗が自動より先。自動を切ると降りる
	var f := FlagSignals.new()
	f.auto = true
	f.auto_code = "H"
	check("信号旗: 自動の旗", f.now_code() == "H")
	f.manual = "UW"
	check("信号旗: 手で選んだ旗が先", f.now_code() == "UW")
	f.manual = ""
	f.auto = false
	check("信号旗: 自動を切る", f.now_code() == "")
	f.free()


func test_flag_wires() -> void:
	# 燕尾の旗 (透明な切り込みと、まわりの余白) を記録に入れて戻す
	var img := Image.create(900, 500, false, Image.FORMAT_RGBA8)
	img.fill_rect(Rect2i(100, 50, 700, 400), Color.RED)
	img.fill_rect(Rect2i(600, 200, 200, 100), Color(0, 0, 0, 0))
	var s := FlagImage.pack(FlagImage.decode(img.save_png_to_buffer()))
	var back := FlagImage.decode(Marshalls.base64_to_raw(s))
	check("画像の旗: 余白を切り、縮めて、透明を残す", back.get_width() == FlagImage.MAX_SIDE and absf(float(back.get_width()) / back.get_height() - 1.75) < 0.02
		and back.get_pixel(back.get_width() - 20, back.get_height() / 2).a < 0.1 and back.get_pixel(10, 10).a > 0.9, "%s %d 文字" % [back.get_size(), s.length()])
	check("画像の旗: 画像でないファイル・全部透明は断る", FlagImage.decode("hello world, hello".to_utf8_buffer()) == null
		and FlagImage.pack(Image.create(64, 64, false, Image.FORMAT_RGBA8)) == "")
	var mt := Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * 0.5), Vector3(0, -2, 1))
	var inv := mt.affine_inverse()
	var wire := {"kind": "halyard", "pos": Fittings.arr(inv * Vector3(1, 20, 0)), "pos2": Fittings.arr(inv * Vector3(3, 5, 2)), "size": 1.0}
	var house := {"kind": "halyard", "pos": Fittings.arr(inv * Vector3(-1, 20, 0)), "pos2": Fittings.arr(inv * Vector3(-3, 5, 2)), "size": 2.0, "img": s, "up": true}
	var items: Array = JSON.parse_string(JSON.stringify([wire, house]))
	var rig := FlagRig.new()
	root.add_child(rig)
	rig.get_wind = func() -> Vector3: return Vector3(12, 0, 0)
	rig.setup(items, mt, 100.0)
	rig.set_code("AAB NC", true)
	rig._update(0.1)
	var l: Dictionary = rig.lines[0]
	var top: MeshInstance3D = l.flags[0].mi
	var h := rig.flag_height(l)
	check("旗: いちばん上の旗がワイヤーの上端に付く", l.flags.size() == 5 and (top.transform * Vector3(0, 1, 0)).distance_to(Vector3(1, 20, 0)) < 0.01)
	check("旗: 風下へ流れる", top.transform.basis.x.normalized().x > 0.95 and absf(top.transform.basis.x.length() - 1.25 * h) < 0.01)
	check("旗: 下端からはみ出さない", (l.flags[4].mi.transform.origin as Vector3).y > 5.0)
	check("画像の旗: 揚がっていて、縦横の比が絵と同じ", rig.lines[1].r == 1.0 and absf(rig.lines[1].flags[0].mi.transform.basis.x.length() / rig.lines[1].flags[0].mi.transform.basis.y.length() - 1.75) < 0.02)
	rig.set_code("")
	for i in 100:
		rig._update(0.1)
	check("旗: 降ろすと消える", l.flags.is_empty())
	rig.get_wind = func() -> Vector3: return Vector3(0.5, 0, 0)
	for i in 60:
		rig._update(0.1)
	check("旗: 弱い風では垂れる", rig.lines[1].flags[0].mi.transform.basis.x.normalized().y < -0.9)
	# ワイヤーを決めていない船
	rig.setup([], mt, 100.0, func(): return [Vector3(0, 10, 0), Vector3(0, 2, 0)])
	check("旗: 揚げるまでは自動のワイヤーを作らない", rig.lines.is_empty())
	rig.set_code("H")
	check("旗: 自動のワイヤーに揚げる", rig.lines.size() == 1)
	rig.queue_free()
	var a := {"id": "a", "frame": SisterShips.make_frame(mt, 100.0, 5.0), "fittings": items + [{"kind": "mflag", "id": "x", "turn": 1}]}
	var b := {"id": "b", "frame": SisterShips.make_frame(Transform3D.IDENTITY, 200.0, 5.0), "fittings": []}
	SisterShips.copy_parts(a, b, ["fittings"])
	var got: Dictionary = b.fittings[1]
	check("姉妹船: ワイヤーの両端と画像を写す。モデルの旗は写さない", b.fittings.size() == 2 and got.img == s
		and Fittings.v3(got.pos2).distance_to(Vector3(-6, 15, 4)) < 0.01, str(got.pos2))


func test_model_flags() -> void:
	# 船体と、船尾の旗竿 (+Z 側が船尾)。旗は竿から船尾へ。名前のある旗と、船体と同じメッシュに入った名前の無い旗
	var m := Node3D.new()
	_mesh_part(m, _box_tris(Vector3(-5, 0, -40), Vector3(5, 8, 40)))
	_mesh_part(m, _box_tris(Vector3(-0.05, 8, 39.9), Vector3(0.05, 14, 40)))
	var quad := func(z0: float, z1: float, y0: float, y1: float, x: float) -> PackedVector3Array:
		return PackedVector3Array([Vector3(x, y0, z0), Vector3(x, y1, z0), Vector3(x, y1, z1), Vector3(x, y0, z0), Vector3(x, y1, z1), Vector3(x, y0, z1)])
	_mesh_part(m, quad.call(40.0, 43.0, 12.0, 14.0, 0.0))
	(m.get_child(2) as Node3D).name = "Ensign_旗"
	var both: PackedVector3Array = _box_tris(Vector3(-1, 8, -20), Vector3(1, 12, -16))
	both.append_array(_box_tris(Vector3(-0.05, 12, -16.1), Vector3(0.05, 20, -16.0)))
	both.append_array(quad.call(-19.0, -16.1, 17.5, 19.5, 0.01))
	_mesh_part(m, both)
	m.get_child(3).name = "house"
	var box_flag := _box_tris(Vector3(2, 8, 0), Vector3(3, 9, 1))
	_mesh_part(m, box_flag)
	m.get_child(4).name = "flag box"
	var mt := Transform3D.IDENTITY
	var found := ModelFlags.find(m, mt)
	check("モデルの旗: 名前で見つける (箱は除く)", found.size() == 1 and String(found[0].id).contains("Ensign"), str(found.map(func(f): return f.id)))
	var pk := ModelFlags.pick(m, mt, Vector3(30, 18.5, -17.5), Vector3.LEFT, 80.0)
	check("モデルの旗: 押して選ぶ", pk.has("item"), str(pk.get("error", "")))
	check("モデルの旗: 船体は選べない", ModelFlags.pick(m, mt, Vector3(30, 4, 0), Vector3.LEFT, 80.0).has("error"))
	var n0 := ModelLoader.collect_triangles(m).size()
	var items: Array = JSON.parse_string(JSON.stringify([pk.item]))
	var out := ModelFlags.build(m, mt, items)
	check("モデルの旗: 元の面を抜く", out.size() == 2 and ModelLoader.collect_triangles(m).size() == n0 - 12, "%d → %d" % [n0, ModelLoader.collect_triangles(m).size()])
	var f: Dictionary = out[0].frame
	check("モデルの旗: 竿は船首側の辺", (f.o as Vector3).distance_to(Vector3(0, 12, 40)) < 0.01 and f.x.z > 0.99 and absf(f.w - 3.0) < 0.01 and absf(f.h - 2.0) < 0.01, str(f))
	var g: Dictionary = out[1].frame
	check("モデルの旗: 近くの竿から、つながる辺を決める", (g.o + g.y * g.h * 0.5 as Vector3).distance_to(Vector3(0.01, 18.5, -16.1)) < 0.02, str(g))
	var bb: AABB = out[0].mesh.get_aabb()
	check("モデルの旗: 布は 0〜1 の座標で細かく割れている", bb.position.length() < 0.01 and absf(bb.size.x - 1.0) < 0.01 and absf(bb.size.y - 1.0) < 0.01 and ModelLoader.collect_triangles(_wrap(out[0].mesh)).size() > 150)
	items.append({"kind": "mflag", "id": found[0].id, "off": true})
	check("モデルの旗: 動かさない設定", ModelFlags.build(m, mt, items).size() == 1)
	ModelFlags.restore(m)
	check("モデルの旗: 元に戻る", ModelLoader.collect_triangles(m).size() == n0)
	# 上半分と下半分が別の部品の旗は 1 枚にまとめる。離れた旗はまとめない
	var h := Node3D.new()
	_mesh_part(h, quad.call(0.0, 3.0, 11.0, 12.0, 0.0))
	_mesh_part(h, quad.call(0.0, 3.0, 10.0, 11.0, 0.0))
	_mesh_part(h, quad.call(0.0, 3.0, 7.0, 9.0, 0.0))
	for i in 3:
		h.get_child(i).name = "flag%d" % i
	var hb := ModelFlags.build(h, mt, [])
	check("モデルの旗: 分かれた旗を 1 枚にまとめる", hb.size() == 2 and absf(hb[0].frame.h - 2.0) < 0.01 and hb[0].mesh.get_surface_count() == 2, str(hb.map(func(x): return x.frame)))
	h.free()
	# 傾いた旗竿 (20°)
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(20.0))
	var tf := ModelFlags.frame(Transform3D(tilt, Vector3.ZERO) * (quad.call(0.0, 3.0, 0.0, 2.0, 0.0) as PackedVector3Array))
	check("モデルの旗: 傾いた旗竿の辺に沿う", absf(tf.w - 3.0) < 0.1 and absf(tf.h - 2.0) < 0.1 and (tf.y as Vector3).dot(tilt.y) > 0.998, str(tf))
	m.free()


func _wrap(mesh: Mesh) -> Node3D:
	var n := MeshInstance3D.new()
	n.mesh = mesh
	return n


func test_silos() -> void:
	var ok := true
	for a in [[0, 90], [30, 60], [-120, 0], [45, -30]]:
		var b := Silos.aim(a[0], a[1])
		var t := Silos.angles(b.y)
		ok = ok and absf(t.x - a[0]) < 0.01 and absf(t.y - a[1]) < 0.01
	check("サイロ: 向きの角が戻る", ok)
	check("サイロ: 上下 0・左右 90 は右舷の真横へ開く", Silos.aim(90, 0).y.is_equal_approx(Vector3.RIGHT))
	var n: Dictionary = JSON.parse_string(JSON.stringify({"p": [1, 8, -30], "d": [0.5, 1.0, -0.5], "r": 0.5, "nx": 4, "ny": 2, "roll": 25.0}))
	var xf := Silos.pose(n)
	check("サイロ: 回した並びの角が戻る", absf(Silos.roll_of(xf.basis) - 25.0) < 0.01 and xf.basis.y.is_equal_approx(Vector3(0.5, 1, -0.5).normalized()))
	# 宇宙船: 設定から機体まで
	var m := _gun_ship_model()
	var c := Flight.cfg_from(SpaceSimPack.to_plane({"hull": {"hasModel": true, "scale": 1.0, "dims": {"x": 16, "y": 33, "z": 160}}, "mass": 1.0e7,
		"mains": [{"position": {"x": 0, "y": 0, "z": 80}, "thrust": 1.0e8, "diameter": 5}]}))
	c["rocket"]["silos"] = [n]
	var sp := RocketBuilder.from_model(AircraftAnalyzer.from_model(m)._tris, "サイロ艦", c)
	var r := Rocket.new(sp)
	root.add_child(r)
	r.set_physics_process(false)
	r.set_visual(m)
	var s := r.get_node_or_null("Silos") as Node3D
	check("サイロ: 宇宙船に付き、重心を原点にした位置になる", s != null and s.get_child_count() == 1 and (s.position + (s.get_child(0) as Node3D).position).is_equal_approx(Vector3(1, 8, -30) - Vector3(0, 0, r._cg) - r._cxy))
	r.free()
	# 船: 「配置」で足す
	var h := Node3D.new()
	_mesh_part(h, _box_tris(Vector3(-5, 0, -40), Vector3(5, 8, 40)))
	var p := ModelPanel.new()
	root.add_child(p)
	p.model = h
	p.analyzer = HullAnalyzer.from_model(h)
	p.analyzer.draft = 4.0
	p.spec = p.analyzer.analyze(false)
	var t := p.place_tab
	t.set_items([])
	t.set_transform(p.spec.model_transform, p.model_box())
	t.add("silo")
	var q := Fittings.pose(t.current(), t.mt)
	check("サイロ: 船では甲板に載り、真上へ開く", absf(q.origin.y - 4.0) < 0.05 and q.basis.y.is_equal_approx(Vector3.UP), str(q))
	t._f.pitch.value = 30.0
	t._f.yaw.value = 90.0
	t._f.nx.value = 6.0
	q = Fittings.pose(t.current(), t.mt)
	check("サイロ: 数字で向きと数を変えられる", q.basis.y.is_equal_approx(Vector3(cos(PI / 6.0), 0.5, 0)) and int(t.current().nx) == 6, str(q.basis.y))
	var f := Fittings.new()
	root.add_child(f)
	f.build(JSON.parse_string(JSON.stringify(t.items)), t.mt)
	check("サイロ: 船に形ができる", f.get_child_count() == 1)
	f.free()
	p.free()
	h.free()


func test_fittings() -> void:
	var mt := Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * 0.5), Vector3(0, -2, 1))
	var it := {"kind": "flood", "sym": true, "w": 500.0}
	var want := Transform3D(Basis(Vector3.UP, 0.6) * Basis(Vector3.RIGHT, 0.4), Vector3(3, 5, -20))
	Fittings.set_pose(it, want, mt)
	it = JSON.parse_string(JSON.stringify(it))
	var ps := Fittings.poses(it, mt)
	check("配置: 位置と向きが戻る", ps[0].origin.distance_to(want.origin) < 0.001 and ps[0].basis.is_equal_approx(want.basis))
	check("配置: 反対の舷は鏡に映した所", ps.size() == 2 and ps[1].origin.is_equal_approx(Vector3(-3, 5, -20))
		and (-ps[1].basis.z).is_equal_approx(-want.basis.z * Vector3(-1, 1, 1)) and ps[1].basis.determinant() > 0.0)
	# 箱の船のモデル (明かりの Empty が同じ場所に 2 つ) で、画面の欄から船まで通す
	var m := Node3D.new()
	_mesh_part(m, _box_tris(Vector3(-5, 0, -40), Vector3(5, 8, 40)))
	for n in ["エリア1", "AreaLight_エリア1"]:
		var e := Node3D.new()
		e.name = n
		e.position = Vector3(0, 12, 5)
		e.scale = Vector3(2, 0.01, 3)
		m.add_child(e)
	var p := ModelPanel.new()
	root.add_child(p)
	p.model = m
	p.analyzer = HullAnalyzer.from_model(m)
	p.analyzer.draft = 4.0
	p.spec = p.analyzer.analyze(false)
	var t := p.place_tab
	t.set_items([])
	t.set_transform(p.spec.model_transform, p.model_box())
	check("配置: 重なった Empty は 1 つにまとめる", t._empties.size() == 1 and t._empties[0].nodes.size() == 2)
	t.select("e:" + String(t._empties[0].path))
	var g := t.giz_target()
	var before: Vector3 = g.xf.origin
	t.giz_apply(Transform3D(g.xf.basis, before + Vector3(0, 1, 2)), Vector3(2, 1, 1), true)
	check("配置: モデルの明かりを動かす・広げる", t.giz_target().xf.origin.distance_to(before + Vector3(0, 1, 2)) < 0.01
		and absf((m.get_child(2) as Node3D).position.distance_to((m.get_child(1) as Node3D).position)) < 0.001
		and absf((m.get_child(1) as Node3D).scale.x - 4.0) < 0.01)
	var saved: Array = JSON.parse_string(JSON.stringify(t.items))
	t.remove()
	check("配置: モデルの明かりを元に戻す", (m.get_child(1) as Node3D).position.is_equal_approx(Vector3(0, 12, 5)) and t.items.is_empty())
	t.set_items(saved)
	check("配置: 記録から明かりの位置が戻る", t.giz_target().is_empty() == false and absf((m.get_child(1) as Node3D).scale.x - 4.0) < 0.01)
	t.set_items([])
	t.add("bitt")
	check("配置: 金物は甲板に載る", absf(Fittings.pose(t.current(), t.mt).origin.y - 4.0) < 0.05, str(Fittings.pose(t.current(), t.mt).origin))
	t.add("horn", Vector3(0, 15, -10))
	t.add("prop", Vector3(0, -2, 35))
	t.add("rudder", Vector3(0, -2, 38))
	t.add("thr_bow", Vector3(0, -3, -30))
	t.add("lamp")
	t.add("flood")
	t.add("panel")
	t.add_nav_set()
	t.add("cg")
	t.apply_to_spec(p.spec)
	var y0 := p.spec.center_of_mass.y
	t._cg_moved(Vector3(0.5, y0, p.spec.center_of_buoyancy.z), false)
	var c := t.current()
	Fittings.set_pose(c, Transform3D(Basis.IDENTITY, Vector3(0.4, y0, p.spec.center_of_buoyancy.z + 1.0)), t.mt)
	t.apply_to_spec(p.spec)
	var xf := p.spec.model_transform
	var s := Ship.new()
	s.spec = p.spec
	s.place = Fittings.places(t.items, xf)
	s.bitts = Fittings.moor_points(t.items, xf)
	s.thruster_cfg = {"bow": true}
	var vis := Node3D.new()
	var fv := Fittings.new()
	vis.add_child(fv)
	fv.build(t.items, xf)
	var vl := VehicleLights.attach(Node3D.new(), vis, 2, Fittings.lights(t.items, xf))
	s.set_visual(vis)
	root.add_child(s)
	check("配置: 重心がずれる", absf(s.center_of_mass.x - 0.4) < 0.01 and absf(s.center_of_mass.z - p.spec.center_of_buoyancy.z - 1.0) < 0.05, str(s.center_of_mass))
	check("配置: スクリュー・舵・スラスターの場所", s._prop_pos.distance_to(Vector3(0, -2, 35)) < 0.01 and s._rudder_pos.distance_to(Vector3(0, -2, 38)) < 0.01
		and (s.thrusters.get_unit("bow").pos as Vector3).distance_to(Vector3(0, -3, -30)) < 0.01)
	check("配置: 索はいちばん近い金物から", s.bitts.size() == 2 and s.bitt_near(Vector3(4, 4, -30), 1.0, 20.0).x > 0.0
		and s.bitt_near(Vector3(-4, 4, -30), -1.0, 20.0).x < 0.0 and s.bitt_near(Vector3(4, 4, 30), 1.0, 10.0) == Vector3(4, 4, 30))
	check("配置: 明かりが付く", vl != null and vl._bulbs.size() == 2 and vl._own.size() >= 3 and vl._lights.size() >= 3, "%d %d" % [vl._own.size(), vl._lights.size()])
	# 5°傾けても縮尺は変わらず、上に持ち上げると喫水が減る
	var a := p.analyzer
	var d := Basis(Vector3.RIGHT, deg_to_rad(5.0))
	var old_b := p.spec.model_transform.basis
	a.extra_rotation = a.turned_rotation(d, old_b)
	a.keep_scale = true
	var s2 := a.analyze(false)
	check("配置: モデルを 5°傾ける", s2 != null and s2.model_transform.basis.is_equal_approx(d * old_b), str(s2.model_transform.basis))
	# 傾けた船を保存して開き直しても同じ大きさ
	a.keep_scale = false
	a.length_overall = s2.length_overall
	var s3 := a.analyze(false)
	check("配置: 傾けた船の長さを入れ直しても同じ縮尺", s3.model_transform.basis.is_equal_approx(s2.model_transform.basis))
	s.queue_free()
	p.model = null
	m.free()
	p.queue_free()
	await process_frame


func test_gizmo() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(800, 600)
	root.add_child(vp)
	var cam := Camera3D.new()
	vp.add_child(cam)
	cam.look_at_from_position(Vector3(6, 4, 8), Vector3.ZERO)
	cam.current = true
	var g := Gizmo3D.new()
	vp.add_child(g)
	g._process(0.0)
	var s := g._scale
	g._build()
	var n_move := g._parts.size()
	Gizmo3D.edit_mode = "rotate"
	g._process(0.0)
	var only_rings := g._parts.all(func(q): return q[0] == "rot") and g._parts.size() == 3 and n_move == 3
	Gizmo3D.edit_mode = "move"
	g._process(0.0)
	check("ギズモ: 移動と回転は切り替えて片方だけ出す", only_rings and g._parts.all(func(q): return q[0] == "move"))
	var ix := -1
	var ir := -1
	for i in g._parts.size():
		if g._parts[i][1] == 0 and g._parts[i][0] == "move":
			ix = i
		if g._parts[i][1] == 1 and g._parts[i][0] == "rot":
			ir = i
	var p0 := cam.unproject_position(Vector3(0.6 * s, 0, 0))
	var picked := g.pick(cam, p0)
	g._start(picked, cam, p0)
	g._move(cam, cam.unproject_position(Vector3(0.6 * s + 2.0, 0, 0)))
	var moved := g.global_position
	g._drag = {}
	check("ギズモ: X の矢印で X にだけ 2 m 動く", picked == ix and moved.distance_to(Vector3(2, 0, 0)) < 0.05, "%d/%d %s" % [picked, ix, moved])
	g.global_transform = Transform3D.IDENTITY
	Gizmo3D.edit_mode = "rotate"  # 移動と回転は切り替え式
	g._process(0.0)
	for i in g._parts.size():
		if g._parts[i][1] == 1 and g._parts[i][0] == "rot":
			ir = i
	var r := g._RING_R * g._scale
	var q0 := cam.unproject_position(Vector3(r * cos(0.8), 0, r * sin(0.8)))
	var pr := g.pick(cam, q0)
	g._start(pr, cam, q0)
	g._move(cam, cam.unproject_position(Vector3(r * cos(0.3), 0, r * sin(0.3))))
	g._drag = {}
	Gizmo3D.dragging_any = false
	Gizmo3D.edit_mode = "move"
	var ang := g.global_transform.basis.x.signed_angle_to(Vector3.RIGHT, Vector3.UP)
	check("ギズモ: Y の輪で Y のまわりに 0.5 rad 回る", pr == ir and absf(absf(ang) - 0.5) < 0.02 and g.global_position.length() < 1e-4,
		"%d/%d %.3f" % [pr, ir, ang])
	vp.free()


## 40 万枚以上で左右の面が交互に並んだモデル (オリンピック) の向きと、横倒しにしたときの甲板の図が止まらないこと
func test_big_model_turn() -> void:
	var tris := PackedVector3Array()
	var hull := HullBuilder.build(100.0, 16.0, 6.0, 6.0, 40, 12)
	for i in range(0, hull.size(), 3):
		if hull[i].x + hull[i + 1].x + hull[i + 2].x > 0.0:
			for m in [1.0, -1.0]:
				for k in 3:
					var p := hull[i + (k if m > 0.0 else 2 - k)]
					tris.append(Vector3(-p.z, p.y, p.x * m))   # 船首が +X
	while tris.size() < 1200000:
		tris.append_array(tris)
	var an := HullAnalyzer.new(tris)
	var lo := Vector3(-50, -6, -8)
	var ext := Vector3(100, 12, 16)
	check("向き: 左右交互に並んだ細かいモデルでも左右が分かる", HullAnalyzer._symmetric_axis(tris, lo, ext) == 2
		and an.rule == HullAnalyzer.RULE and HullAnalyzer._symmetric_axis(tris, lo, ext, true) != 2)
	# 水線長 3 m・高さ 270 m の向きに置いた大きな面
	var d := DeckMap.new()
	var t0 := Time.get_ticks_msec()
	var big := PackedVector3Array()
	for i in 300:
		big.append_array([Vector3(-130, i * 0.1, -15), Vector3(130, i * 0.1, -15), Vector3(130, i * 0.1, 15)])
	d.build(big, 3.0, 200.0)
	check("甲板の図: 向きの違うモデルでも升目が細かくなりすぎない", d.cell > 0.6 and d.nx * d.nz < 400000, "%.2f m %d ms" % [d.cell, Time.get_ticks_msec() - t0])
	var e := DeckMap.new()
	e.stop = true
	e.build(big, 250.0, 28.0)
	check("甲板の図: 途中でやめられる", e.at(0, 0) < -1.0e8)


## 外板が何枚もの部品に分かれた船 (クイーン・メリー)、遠くに飛んだ部品のある .dae (テュートニック)、船首の規則の版
func test_split_hull_import() -> void:
	var hull := HullBuilder.build(100.0, 16.0, 6.0, 6.0, 40, 12)
	var parts := {}
	for i in range(0, hull.size(), 3):
		var c := (hull[i] + hull[i + 1] + hull[i + 2]) / 3.0
		var top := minf(hull[i].y, minf(hull[i + 1].y, hull[i + 2].y)) > 5.9
		# 水面より上の外板だけ、左右それぞれ 10 枚に分ける
		var k := "body" if c.y < 0.0 or top or absf(c.x) < 1.0 else "%d_%d" % [int(signf(c.x)), int((c.z + 50.0) / 10.0)]
		if not parts.has(k):
			parts[k] = PackedVector3Array()
		var q: PackedVector3Array = parts[k]
		q.append_array(hull.slice(i, i + 3))
		parts[k] = q
	var n := Node3D.new()
	for k: String in parts:
		_mesh_part(n, parts[k])
	_mesh_part(n, _box_tris(Vector3(-5, -3.1, -30), Vector3(5, -3.0, 40)))  # 船内の床 (外板の面積の割合を下げる)
	_mesh_part(n, _box_tris(Vector3(-5, -2.1, -30), Vector3(5, -2.0, 40)))
	var an := HullAnalyzer.from_model(n)
	an.draft = 6.0
	var sp := an.analyze(false)
	check("船体: 何枚にも分かれた外板も船体に入る", sp != null and sp.depth > 11.0 and parts.size() > 12, "深さ %.1f m" % (sp.depth if sp else 0.0))
	n.free()
	# 船首: 新しい船は今の規則、保存済みの船は保存したときの規則
	check("船首の規則の版", ModelPanel.want_from_record({})["rule"] == HullAnalyzer.RULE
		and ModelPanel.want_from_record({"rev": 3, "ship": {"rotation": [], "flip_bow": true}})["rule"] == 1
		and ModelPanel.want_from_record({"rev": 3, "ship": {"rotation": [], "rule": 2}})["rule"] == 2)
	var L := ColladaLoader._Lib.new()
	L.geom_cache = {"hull": {"prims": [], "aabb": AABB(Vector3(-50, -5, -8), Vector3(100, 15, 16)), "tris": 1000},
		"bit": {"prims": [], "aabb": AABB(Vector3.ZERO, Vector3.ONE), "tris": 5},
		"sea": {"prims": [], "aabb": AABB(Vector3(-200, 0, -150), Vector3(400, 0, 300)), "tris": 2}}
	var at := func(g: String, o: Vector3) -> Dictionary: return {"geom": g, "xf": Transform3D(Basis.IDENTITY, o)}
	var insts := [at.call("hull", Vector3.ZERO), at.call("bit", Vector3(900, 80, 40)), at.call("bit", Vector3(60, 0, 0)), at.call("sea", Vector3.ZERO)]
	check("COLLADA: 遠くに飛んだ部品だけ外し、海面の板も外れる", ColladaLoader._drop_strays(L, insts) == 1 and insts[1].get("drop", false)
		and ColladaLoader._drop_sea_planes(L, insts) == 1 and insts[3].get("drop", false) and not insts[2].get("drop", false))
	var pair := [at.call("hull", Vector3.ZERO), at.call("hull", Vector3(400, 0, 0))]
	check("COLLADA: 並べて置いた 2 隻は外さない", ColladaLoader._drop_strays(L, pair) == 0)


## SketchUp 風の .dae: inch・Z 上、反転したグループ (並びを書き出し側で逆にしてある) と
## 反転したコンポーネント (逆にしていない)、船を覆う大きな海面の板
func test_collada() -> void:
	var tri_geo := func(id: String, rev: bool) -> String:
		var p := "0 1 2" if not rev else "0 2 1"
		return """<geometry id="%s"><mesh>
<source id="%s-p"><float_array id="%s-pa" count="9">0 0 0 10 0 0 0 10 0</float_array>
<technique_common><accessor count="3" source="#%s-pa" stride="3"/></technique_common></source>
<source id="%s-n"><float_array id="%s-na" count="9">0 0 1 0 0 1 0 0 1</float_array>
<technique_common><accessor count="3" source="#%s-na" stride="3"/></technique_common></source>
<vertices id="%s-v"><input semantic="POSITION" source="#%s-p"/><input semantic="NORMAL" source="#%s-n"/></vertices>
<triangles count="1" material="M"><input offset="0" semantic="VERTEX" source="#%s-v"/><p>%s</p></triangles>
<lines count="1" material="M"><input offset="0" semantic="VERTEX" source="#%s-v"/><p>0 1</p></lines>
</mesh></geometry>""" % [id, id, id, id, id, id, id, id, id, id, id, p, id]
	var box_geo := """<geometry id="box"><mesh>
<source id="bp"><float_array id="bpa" count="24">-50 -20 -10 50 -20 -10 50 20 -10 -50 20 -10 -50 -20 30 50 -20 30 50 20 30 -50 20 30</float_array>
<technique_common><accessor count="8" source="#bpa" stride="3"/></technique_common></source>
<vertices id="bv"><input semantic="POSITION" source="#bp"/></vertices>
<triangles count="2" material="M"><input offset="0" semantic="VERTEX" source="#bv"/><p>0 2 1 0 3 2</p></triangles>
<polylist count="1" material="M"><input offset="0" semantic="VERTEX" source="#bv"/><vcount>4</vcount><p>4 5 6 7</p></polylist>
</mesh></geometry>"""
	var sea_geo := """<geometry id="sea"><mesh>
<source id="sp"><float_array id="spa" count="12">-500 -300 0 500 -300 0 500 300 0 -500 300 0</float_array>
<technique_common><accessor count="4" source="#spa" stride="3"/></technique_common></source>
<vertices id="sv"><input semantic="POSITION" source="#sp"/></vertices>
<triangles count="2" material="W"><input offset="0" semantic="VERTEX" source="#sv"/><p>0 1 2 0 2 3</p></triangles>
</mesh></geometry>"""
	var mat_lib := """<library_effects><effect id="e1"><profile_COMMON><technique sid="c"><lambert><diffuse><color>0.1 0.1 0.1 1</color></diffuse></lambert></technique></profile_COMMON></effect>
<effect id="e2"><profile_COMMON><technique sid="c"><lambert><diffuse><color>0 0.2 0.6 1</color></diffuse>
<transparent opaque="A_ONE"><color>1 1 1 0.5</color></transparent><transparency><float>1</float></transparency></lambert></technique></profile_COMMON></effect></library_effects>
<library_materials><material id="black" name="Black"><instance_effect url="#e1"/></material><material id="water" name="Water"><instance_effect url="#e2"/></material></library_materials>"""
	var bind := "<bind_material><technique_common><instance_material symbol=\"M\" target=\"#black\"/><instance_material symbol=\"W\" target=\"#water\"/></technique_common></bind_material>"
	var dae := """<?xml version="1.0"?><COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
<asset><unit meter="0.0254" name="inch"/><up_axis>Z_UP</up_axis></asset>%s
<library_geometries>%s%s%s%s%s</library_geometries>
<library_nodes><node id="comp"><instance_geometry url="#triA">%s</instance_geometry></node></library_nodes>
<library_visual_scenes><visual_scene id="s"><node name="SketchUp">
<instance_geometry url="#sea">%s</instance_geometry>
<node name="g0"><instance_geometry url="#box">%s</instance_geometry><instance_geometry url="#triA">%s</instance_geometry></node>
<node name="g1"><matrix>1 0 0 0 0 -1 0 0 0 0 1 0 0 0 0 1</matrix><instance_geometry url="#triB">%s</instance_geometry>
<node name="c1"><matrix>1 0 0 0 0 -1 0 0 0 0 1 0 0 0 0 1</matrix><instance_node url="#comp"/></node></node>
</node></visual_scene></library_visual_scenes><scene><instance_visual_scene url="#s"/></scene></COLLADA>""" % [
			mat_lib, tri_geo.call("triA", false), tri_geo.call("triB", true), "", box_geo, sea_geo,
			bind, bind, bind, bind, bind]
	var m := ModelLoader.load_from_buffer(dae.to_utf8_buffer(), "t.dae")
	check("COLLADA: 読める", m != null, ModelLoader.last_error)
	if m == null:
		return
	var mesh: ArrayMesh = (m.get_child(0) as MeshInstance3D).mesh
	var dae2 := dae.replace('<node name="g1">', '<node name="Rudder">')
	var m2 := ModelLoader.load_from_buffer(dae2.to_utf8_buffer(), "t2.dae")
	check("COLLADA: 「Rudder」の節は別の部品 (動かせる) になる", m2 != null and m2.get_child_count() == 2
		and ShipAppendages.find_nodes(m2).size() == 1, str(m2.get_children()) if m2 else "")
	if m2:
		m2.free()
	var bad := 0
	var n := 0
	var lo := Vector3.INF
	var hi := -Vector3.INF
	var has_water := false
	for s in mesh.get_surface_count():
		if mesh.surface_get_name(s).begins_with("Water"):
			has_water = true
		var arr := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nr: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		for i in range(0, v.size(), 3):
			n += 1
			# Godot の表 (時計回り) の向きと法線が同じ向き
			if (v[i + 2] - v[i]).cross(v[i + 1] - v[i]).dot(nr[i]) <= 0.0:
				bad += 1
			for j in 3:
				lo = lo.min(v[i + j]); hi = hi.max(v[i + j])
	# 箱 2 + 4 角形 2 + 三角形 3 (海面の 2 は取り除く)
	check("COLLADA: 海面の板を取り除き、線は読まない", n == 7 and not has_water, "三角形 %d" % n)
	check("COLLADA: 反転したグループ・コンポーネントも表が法線の向き", bad == 0, "裏向き %d / %d" % [bad, n])
	check("COLLADA: inch→m・Z 上→Y 上", absf(hi.y - 30 * 0.0254) < 1e-4 and absf(lo.y + 10 * 0.0254) < 1e-4 and absf(hi.x - 50 * 0.0254) < 1e-4,
		"%s .. %s" % [lo, hi])
	m.free()


func test_model_import() -> void:
	var hz := Engine.physics_ticks_per_second
	var g := 9.81
	# 内蔵の船体 (閉じた形、喫水 1.2 m) の排水量と比べる
	var tris := HullBuilder.build()
	var exact: Array = HullHydrodynamics.displacement(tris, -0.6)
	var sp := _analyze(tris, 1.2)
	check("モデル: 排水容積が元の形と合う (±2%)", absf(sp.volume - exact[0]) / exact[0] < 0.02,
		"%.2f m³ / 元 %.2f m³" % [sp.volume, exact[0]])
	check("モデル: 水線長・幅・喫水", absf(sp.length - 12.0) < 0.2 and absf(sp.beam - 4.0) < 0.15 and absf(sp.draft - 1.2) < 0.01,
		"L %.2f B %.2f d %.2f" % [sp.length, sp.beam, sp.draft])

	# 箱船 20×6×3 m、喫水 1.5 m: V = 180 m³, KB = 0.75 m, BM = B²/(12d) = 2.0 m
	var box := BoxMesh.new()
	box.size = Vector3(6, 3, 20)
	var bn := Node3D.new()
	var bmi := MeshInstance3D.new()
	bmi.mesh = box
	bn.add_child(bmi)
	var an := HullAnalyzer.from_model(bn)
	bn.free()
	an.draft = 1.5
	var bs := an.analyze()
	var kb := bs.center_of_buoyancy.y + bs.draft
	check("箱船: 排水容積・浮心・BM が式どおり", absf(bs.volume - 180.0) < 2.0 and absf(kb - 0.75) < 0.02 and absf(bs.bm - 2.0) < 0.06,
		"V %.1f m³ KB %.3f m BM %.3f m" % [bs.volume, kb, bs.bm])
	# 画面の「横に90°」で回した船でも、決めた全長になる (回す前の前後の長さで縮尺を決めると何倍にもなる)
	an.extra_rotation = Basis(Vector3.UP, PI * 0.5)
	an.length_overall = 12.0
	an.draft = 1.0
	var turned := an.analyze()
	check("90°回した船も、決めた全長になる", turned != null and absf(turned.length_overall - 12.0) < 0.01, "%.2f m" % (turned.length_overall if turned else 0.0))

	# 穴あき (甲板と船尾板が無い) + 船内の箱 + 船室 + マスト でも同じ船体になる
	var messy := PackedVector3Array()
	for i in range(0, tris.size(), 3):
		var c := (tris[i] + tris[i + 1] + tris[i + 2]) / 3.0
		if c.y > 1.15 or c.z > 5.99:
			continue
		messy.append(tris[i]); messy.append(tris[i + 1]); messy.append(tris[i + 2])
	for p in HullBuilder.build(3.0, 2.4, 0.1, 1.5, 6, 6):
		messy.append(p + Vector3(0, 2.6, 1.0))
	for p in HullBuilder.build(2.0, 1.0, 0.5, 0.5, 4, 4):
		messy.append(p + Vector3(0.3, -0.5, -2.0))
	for p in HullBuilder.build(0.2, 0.2, 0.0, 8.0, 2, 4):
		messy.append(p + Vector3(0, 1.2, -1.0))
	var ms := _analyze(messy, 1.2)
	check("穴あき・船室・マスト入りのモデルでも排水量が同じ (±2%)", absf(ms.volume - exact[0]) / exact[0] < 0.02 and absf(ms.depth - 3.0) < 0.1,
		"%.2f m³ 型深さ %.2f m" % [ms.volume, ms.depth])

	# STL の決まり (上 = +Z) で mm 単位、船首が +X 向き
	var xf := Transform3D(Basis(Vector3.RIGHT, PI / 2) * Basis(Vector3.UP, PI / 2), Vector3(5, 0.2, -0.3)).scaled(Vector3.ONE * 1000.0)
	var ss := _analyze(xf * tris, 1.2, "stl")
	var bow: Vector3 = ss.model_transform * (xf * Vector3(0, 0, -6))
	check("向き・単位の自動判定 (STL, mm, 船首 +X)", absf(ss.length_overall - 12.0) < 0.05 and bow.z < -5.5,
		"全長 %.2f m 船首 z %.2f" % [ss.length_overall, bow.z])
	# 上 = +Z で書かれた OBJ (決まりは +Y)。幅と高さがほぼ同じでも、左右対称の向きから上下を見分ける
	var zx := Transform3D(Basis(Vector3.RIGHT, PI / 2), Vector3.ZERO)
	var zs := _analyze(zx * messy, 1.2, "obj")
	check("向きの自動判定 (上が +Z の OBJ、船室・マスト入り)", absf(zs.depth - 3.0) < 0.1 and absf(zs.beam - 3.94) < 0.1,
		"型深さ %.2f m 幅 %.2f m" % [zs.depth, zs.beam])
	var rs := _analyze(Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO) * tris, 1.2)
	bow = rs.model_transform * Vector3(0, 0, 6)
	check("船首の向きを形から判定 (前後逆のモデル)", bow.z < -5.5, "船首 z %.2f" % bow.z)

	# OBJ・STL・GLB を書き出して読み戻す
	var obj := ""
	for p in tris:
		obj += "v %f %f %f\n" % [p.x, p.y, p.z]
	for i in range(0, tris.size(), 3):
		obj += "f %d %d %d\n" % [i + 1, i + 2, i + 3]
	var f := FileAccess.open("user://test_hull.obj", FileAccess.WRITE)
	f.store_string(obj)
	f.close()
	var stl := PackedByteArray()
	stl.resize(84 + tris.size() / 3 * 50)
	stl.encode_u32(80, tris.size() / 3)
	for i in tris.size() / 3:
		for k in 3:
			var p := tris[i * 3 + k]
			var o := 84 + i * 50 + 12 + k * 12
			stl.encode_float(o, p.x); stl.encode_float(o + 4, -p.z); stl.encode_float(o + 8, p.y)
	f = FileAccess.open("user://test_hull.stl", FileAccess.WRITE)
	f.store_buffer(stl)
	f.close()
	var gl := _node_of(tris)
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(gl, st)
	doc.write_to_filesystem(st, "user://test_hull.glb")
	gl.free()
	for path in ["user://test_hull.obj", "user://test_hull.stl", "user://test_hull.glb"]:
		var m := ModelLoader.load_model(path)
		var ok := m != null
		var detail := ModelLoader.last_error
		if ok:
			var a2 := HullAnalyzer.from_model(m)
			a2.draft = 1.2
			var s2 := a2.analyze()
			ok = s2 != null and absf(s2.volume - exact[0]) / exact[0] < 0.02
			detail = "%d 三角形, %.2f m³" % [a2.raw_tris.size() / 3, s2.volume if s2 else 0.0]
			m.free()
		check("読み込み " + path.get_extension().to_upper(), ok, detail)

	# 読み込んだ形の船 (30 m) を浮かべて走らせる
	var big := HullBuilder.build(30.0, 8.0, 3.0, 2.5)
	var spec := _analyze(big, 0.0)
	var world := Node3D.new()
	root.add_child(world)
	var ocean := Ocean.new()
	ocean.set_sea_state(0)
	world.add_child(ocean)
	var ship := Ship.new()
	ship.spec = spec
	ship.ocean = ocean
	ship.position = Vector3(0, 0.3, 0)
	world.add_child(ship)
	await steps(hz * 25)
	var inf := ship.info()
	check("モデルの船: 計算した喫水で浮く", absf(ship.global_position.y) < 0.08, "誤差 %.3f m (喫水 %.2f m)" % [ship.global_position.y, spec.draft])
	check("モデルの船: 傾かず、ひとりでに回らない",
		absf(inf.roll_deg) < 1.0 and absf(inf.pitch_deg) < 1.0 and absf(rad_to_deg(ship.angular_velocity.y)) < 0.05,
		"roll %.2f pitch %.2f" % [inf.roll_deg, inf.pitch_deg])
	# 横揺れ周期: 形から計算した GM と回転半径 0.4B から出した周期と、実際に揺らした周期
	ship.global_transform = Transform3D(Basis(Vector3.BACK, deg_to_rad(4.0)), Vector3(0, ship.global_position.y, 0))
	ship.linear_velocity = Vector3.ZERO
	ship.angular_velocity = Vector3.ZERO
	var crossings: Array[float] = []
	var prev: float = ship.info().roll_deg
	for i in hz * 25:
		await physics_frame
		var rd: float = ship.info().roll_deg
		if prev > 0.0 and rd <= 0.0 or prev < 0.0 and rd >= 0.0:
			crossings.append(float(i) / hz)
		prev = rd
	var t_meas := 0.0
	if crossings.size() >= 3:
		t_meas = (crossings[crossings.size() - 1] - crossings[0]) / (crossings.size() - 1) * 2.0
	check("モデルの船: 横揺れの周期が GM から計算した値に合う (±15%)",
		t_meas > 0.0 and absf(t_meas - spec.roll_period) / spec.roll_period < 0.15,
		"計測 %.1f 秒 / 計算 %.1f 秒 (GM %.2f m)" % [t_meas, spec.roll_period, spec.gm])
	await steps(hz * 10)
	ship.throttle_cmd = 1.0
	await steps(hz * 90)
	var u := ship.linear_velocity.length()
	check("モデルの船: 全速が機関を決めた速さに近い (0.9〜1.3 倍)", u > 0.9 * spec.design_speed and u < 1.3 * spec.design_speed,
		"%.1f kn / 設計 %.1f kn" % [u * 1.943844, spec.design_speed * 1.943844])
	var res := await turning_test(ship)
	var L := ship.hull_length
	check("モデルの船: 旋回径が実物の範囲 (1.5〜5 L)", res.tactical / L > 1.5 and res.tactical / L < 5.0,
		"縦距 %.2f L 旋回径 %.2f L" % [res.advance / L, res.tactical / L])
	# 最高速力を入れると、その速さで抵抗と推力が釣り合う機関になる
	for kn in [8.0, 14.0]:
		var n2 := _node_of(big)
		var a3 := HullAnalyzer.from_model(n2)
		n2.free()
		a3.max_speed_kn = kn
		var sp3 := a3.analyze()
		var s3 := Ship.new()
		s3.spec = sp3
		s3.ocean = ocean
		s3.position = Vector3(200, 0, 0)
		world.add_child(s3)
		while not s3.maneuver.resistance.is_ready:
			await physics_frame
		var lo := 0.1
		var hi := 30.0
		for it in 50:
			var mid := 0.5 * (lo + hi)
			if s3.maneuver.forces(mid, 0.0, 0.0, 0.0, s3.max_rps).x > 0.0:
				lo = mid
			else:
				hi = mid
		check("最高速力 %.0f ノットを入れると全速でその速さ (±5%%)" % kn, absf(lo * 1.943844 - kn) / kn < 0.05,
			"%.2f ノット (係留推力 %.0f kN)" % [lo * 1.943844, sp3.max_thrust / 1000.0])
		s3.queue_free()
	world.queue_free()
	await steps(2)


## 大きすぎる画像の入った glb は、読むときに縮めて縮小版も付ける (2 号で iPad が落ちた)
func test_model_images() -> void:
	var img := Image.create(6000, 1200, false, Image.FORMAT_RGB8)
	img.fill(Color(0.8, 0.2, 0.1))
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.material = mat
	mi.mesh = box
	var root3 := Node3D.new()
	root3.add_child(mi)
	mi.owner = root3
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(root3, st)
	var glb := doc.generate_buffer(st)
	root3.free()
	var m := ModelLoader.load_from_buffer(glb, "big.glb")
	var got: Image = null
	for n: MeshInstance3D in m.find_children("*", "MeshInstance3D", true, false):
		got = (n.mesh.surface_get_material(0) as BaseMaterial3D).albedo_texture.get_image()
	check("big glb image is shrunk", got != null and got.get_size() == Vector2i(4096, 819), str(got.get_size() if got else null))
	check("shrunk image has mipmaps and its colour", got.has_mipmaps() and absf(got.get_pixel(2000, 400).r - 0.8) < 0.02)
	m.free()
	var small := Image.create(300, 200, false, Image.FORMAT_RGBA8)
	check("small image is left alone", not ModelImages.fit(small) and small.get_size() == Vector2i(300, 200))
	var huge := Image.create(9000, 30, false, Image.FORMAT_RGBA8)
	check("very big image", ModelImages.fit(huge) and huge.get_width() == 4096 and huge.get_height() >= 13, str(huge.get_size()))


## 途中で落ちたときだけ、次の起動で様子が分かる
func test_crash_note() -> void:
	var p := "user://test_session.json"
	var n := CrashNote.new()
	n.path = p
	n.info = func(): return {"craft": "2号", "scene": "飛行中"}
	n._notification(Node.NOTIFICATION_OS_MEMORY_WARNING)
	var t := CrashNote.text(CrashNote.take(p))
	check("crash note is kept", t.contains("2号・飛行中") and t.contains("警告 1 回"), t)
	check("crash note is read once", CrashNote.take(p).is_empty() and CrashNote.text({}) == "")
	n.write()
	n._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	check("no note after a normal end", CrashNote.take(p).is_empty())
	n._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	n._process(6.0)
	check("notes again after coming back", not CrashNote.take(p).is_empty())
	n.free()


## 裏の計算が使ったデータは、終わったら解放される (解放し忘れて、飛び続けるとアプリが落ちていた)
func test_bg_fire_frees_data() -> void:
	var refs: Array[WeakRef] = []
	for i in 5:
		var img := Image.create(64, 64, false, Image.FORMAT_L8)
		refs.append(weakref(img))
		BgJobs.fire(func(): img.fill(Color.WHITE))
	for i in 200:
		await process_frame
		if BgJobs.reap() == 0:
			break
	await process_frame
	check("background job data is freed", refs.slice(0, 4).all(func(r): return r.get_ref() == null))
	# add_task を直に使うと wait_for_task_completion を忘れやすい
	for p in ["terrain/plateau", "terrain/plateau_bridges", "terrain/buildings", "terrain/skyline", "terrain/street_lights", "ocean/shelter"]:
		var src := FileAccess.get_file_as_string("res://sim/%s.gd" % p)
		check("%s uses BgJobs" % p, src.contains("BgJobs.fire(") and not src.contains("WorkerThreadPool.add_task"))


class DozeMain extends Node3D:
	var ship: Ship
	var water_fx := HullWaterFx.new()


## 飛行中、離れて止まっている自分の船は計算を休み、近づくか機関を動かすと元に戻る
func test_ship_dozes_in_flight() -> void:
	var m := DozeMain.new()
	m.ship = Ship.new()
	var f := Flight.new()
	f.main = m
	f._ease_ship(300.0)
	check("near ship keeps running", not m.ship.freeze and not m.ship.lite)
	m.ship.throttle_cmd = 0.5
	f._ease_ship(3000.0)
	check("moving ship keeps running, in thirds", not m.ship.freeze and m.ship.lite)
	m.ship.throttle_cmd = 0.0
	f._ease_ship(3000.0)
	check("far resting ship is paused", m.ship.freeze and m.water_fx.process_mode == Node.PROCESS_MODE_DISABLED and not m.ship.is_physics_processing())
	f._ease_ship(700.0)
	check("no flapping at the edge", m.ship.freeze)
	f._ease_ship(500.0)
	check("ship runs again when near", not m.ship.freeze and not m.ship.lite and m.ship.is_physics_processing() and m.water_fx.process_mode == Node.PROCESS_MODE_INHERIT)
	f._ease_ship(3000.0)
	m.ship.throttle_cmd = 0.3
	f._ease_ship(3000.0)
	check("engine order wakes the ship", not m.ship.freeze)
	m.water_fx.free()
	m.ship.free()
	f.free()
	m.free()


func test_auto_normal_map() -> void:
	# 模様のある色の画像 → 法線マップと接線が付く。法線マップのある材質には触らない
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			img.set_pixel(x, y, Color.WHITE if (x / 8 + y / 8) % 2 == 0 else Color.GRAY)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	var mat2 := StandardMaterial3D.new()
	mat2.albedo_texture = mat.albedo_texture
	mat2.normal_enabled = true
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)]:
		st.set_normal(Vector3.BACK)
		st.set_uv(Vector2(p.x, p.y))
		st.add_vertex(p)
	var mesh := st.commit()
	mesh.surface_set_material(0, mat)
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)
	var mi2 := MeshInstance3D.new()
	mi2.mesh = mesh
	mi2.set_surface_override_material(0, mat2)
	root.add_child(mi2)
	var n := ModelLoader.add_auto_normal_maps(root, 32)
	check("法線マップ: 1 個の材質に作る", n == 1, str(n))
	check("法線マップ: 画像が付く (32 以下に縮む)", mat.normal_enabled and mat.normal_texture != null and mat.normal_texture.get_width() == 32)
	check("法線マップ: 接線が付く", mi.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_TANGENT != 0)
	check("法線マップ: 元からある材質はそのまま", mat2.normal_texture == null)
	root.free()


## ほかの船: 2 隻を決まった位置・針路に置き、航法の判断と動きだけを回す
func _traffic_pair(tr: Traffic, a_pos: Vector2, a_psi: float, b_pos: Vector2, b_psi: float, sec: float) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var res := {"min": INF, "a_avoid": 0.0, "b_avoid": 0.0}
	var pair: Array[TrafficShip] = []
	for p in [[a_pos, a_psi], [b_pos, b_psi]]:
		var s := TrafficShip.new()
		s.setup("container", rng)
		s.length = 200.0
		s.service_speed = 8.0
		s.pos = p[0]
		s.psi = p[1]
		s.psi_cmd = p[1]
		s.u = 8.0
		s.u_cmd = 8.0
		s.route = PackedVector2Array([s.pos + s.forward() * 20000.0])
		pair.append(s)
	tr.ships = pair
	var pl: Ship = tr.get_ship.call()
	var t := 0.0
	var think := 0.0
	while t < sec:
		if think <= 0.0:
			think = 1.0
			for s in pair:
				tr._think(s, pl)
		for s in pair:
			s.step(0.1)
		tr._collide(pl, 0.1)
		res["min"] = minf(res["min"], pair[0].pos.distance_to(pair[1].pos))
		res["a_avoid"] = maxf(res["a_avoid"], pair[0].avoid)
		res["b_avoid"] = maxf(res["b_avoid"], pair[1].avoid)
		t += 0.1
		think -= 0.1
	for s in pair:
		s.free()
	tr.ships.clear()
	return res


## 保存した乗り物の自動航行: 写し (FleetStand) を作る・船が走る・飛行機が離陸、着陸して、また離陸する
## 自動で動く写しの、回る部品・脚・炎
func _fleet_parts() -> void:
	var m := Node3D.new()
	for it in [["hull", Vector3(10, 8, 100), Vector3(0, 4, 0)], ["propeller", Vector3(4, 4, 0.5), Vector3(0, -2, 48)], ["rudder", Vector3(0.4, 5, 3), Vector3(0, -2, 51)]]:
		var mi := MeshInstance3D.new()
		mi.name = it[0]
		var b := BoxMesh.new()
		b.size = it[1]
		mi.mesh = b
		mi.position = it[2]
		m.add_child(mi)
	var f := FleetStand.new()
	var at := Transform3D(Basis.IDENTITY, Vector3(0, 0, 5))
	f.model_xf = at
	var root0 := f._stage(m)
	var ap := ShipAppendages.new()
	ap.setup(root0, m, 100.0, 5.0)
	for p: Dictionary in ap.parts:
		f._part(p, p.dir)
	f._unstage(root0, m)
	f.mesh = FleetStand.pack(m, at, 1000, f.parts)
	m.free()
	var kinds := f.parts.map(func(p): return p.kind)
	check("写し: スクリューと舵は船体と別の網", kinds.size() == 2 and "prop" in kinds and "rudder" in kinds and absf(f.mesh.get_aabb().size.z - 100.0) < 0.1, str(kinds))
	f.jets = [{"pos": Vector3.ZERO, "dir": Vector3.FORWARD, "r": 0.5, "look": "burner", "twist": 1, "len": 1.0, "tint": Color(0, 0, 0, 0)},
		{"pos": Vector3.ZERO, "dir": Vector3.FORWARD, "r": 0.5, "look": "gwave", "twist": 1, "len": 1.0, "tint": Color(0, 0, 0, 0)}]
	f.parts.append({"kind": "gear", "pivot": Vector3(0, 0, 0), "axis": Vector3.RIGHT, "dir": 1.0, "radius": 1.0, "deg": 90.0, "hide": true, "mesh": f.parts[0].mesh})
	var file := "user://_rig.res"
	ResourceSaver.save(f, file, ResourceSaver.FLAG_COMPRESS)
	f = ResourceLoader.load(file, "", ResourceLoader.CACHE_MODE_IGNORE)
	DirAccess.remove_absolute(file)
	var rig := FleetRig.new()
	root.add_child(rig)
	rig.setup(f, 5000.0)
	var k := kinds.find("prop")
	var mi: MeshInstance3D = rig._parts[k][1]
	var c: Vector3 = mi.mesh.get_aabb().get_center()
	rig.sail(0.1, 6.0, 0.3, 4.0)
	check("スクリューは軸のまわりに回り、中心は動かない", mi.basis.get_euler().length() > 0.1 and (mi.transform * c).distance_to(c) < 0.05)
	var rud: MeshInstance3D = rig._parts[1 - k][1]
	check("舵は後ろの縁が右舷へ動く", (rud.transform * Vector3(0, -2, 57.5)).x > 0.3)
	rig.update(0.1, 1.0, 1.0, 1.0, true)
	var leg: MeshInstance3D = rig._parts[2][1]
	var a: bool = leg.visible and leg.transform.is_equal_approx(Transform3D.IDENTITY) and rig._jets[0][1].visible and rig._jets[1][1].visible
	rig.update(0.1, 0.5, 0.0, 0.0, false)
	check("脚と炎は、使うときだけ出る", a and not leg.visible and not rig._jets[0][1].visible and not rig._jets[1][1].visible)
	rig.free()
	# 宇宙のふつうのロケット: 25 秒噴いて少し速くなり、そのあとは惰性で飛ぶ
	var me := Node3D.new()
	root.add_child(me)
	var c1 := FleetFlyer.new()
	root.add_child(c1)
	f.kind = "spacecraft"
	c1.setup(f)
	c1.start_space(me, Vector3(1000, 0, 0), Vector3(0, 0, -60), Vector3.FORWARD)
	for i in 100:
		c1.step(0.1)
	var on: bool = c1.flame > 0.9
	for i in 300:
		c1.step(0.1)
	check("宇宙のロケットは、噴いたあと惰性で飛ぶ", on and c1.flame == 0.0 and c1.rel.z < -70.0 and c1.rel.z > -75.0, "%.1f m/s" % c1.rel.z)
	c1.free()
	me.free()


## 表が黒・裏が白の筒 (同じ所に逆向きの 2 枚) と、たくさんの小さな玉: 白が表に出ない・大きな筒に穴が開かない
func _fleet_backs() -> void:
	var model := Node3D.new()
	var tube := CylinderMesh.new()
	tube.radial_segments = 60
	tube.rings = 20
	tube.height = 100.0
	tube.top_radius = 10.0
	tube.bottom_radius = 10.0
	var arr := tube.get_mesh_arrays()
	for k in 2:
		var am := ArrayMesh.new()
		if k == 1:
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			idx.reverse()
			arr[Mesh.ARRAY_INDEX] = idx
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color.BLACK if k == 0 else Color.WHITE
		am.surface_set_material(0, mat)
		var mi := MeshInstance3D.new()
		mi.mesh = am
		model.add_child(mi)
	var ball := SphereMesh.new()
	ball.radius = 0.2
	ball.height = 0.4
	ball.radial_segments = 16
	ball.rings = 8
	var red := StandardMaterial3D.new()
	red.albedo_color = Color.RED
	ball.material = red
	for k in 100:
		var mi := MeshInstance3D.new()
		mi.mesh = ball
		mi.position = Vector3(12, k - 50, 0)
		model.add_child(mi)
	for budget: int in [1000000, 4000]:
		var mesh := FleetStand.pack(model, Transform3D.IDENTITY, budget)
		var black := 0.0
		var bad := 0
		for s in mesh.get_surface_count():
			var a := mesh.surface_get_arrays(s)
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var c: PackedColorArray = a[Mesh.ARRAY_COLOR]
			var i: PackedInt32Array = a[Mesh.ARRAY_INDEX]
			var both := (mesh.surface_get_material(s) as BaseMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED
			for k in range(0, i.size(), 3):
				var n := (v[i[k + 2]] - v[i[k]]).cross(v[i[k + 1]] - v[i[k]])
				if c[i[k]] == Color.BLACK:
					black += 0.5 * n.length()
				elif c[i[k]] == Color.WHITE and (both or n.dot(v[i[k]] + v[i[k + 1]] + v[i[k + 2]]) > 0.0):
					bad += 1
		check("写し: 裏の色が表に出ない (予算 %d 枚)" % budget, bad == 0, "%d 枚" % bad)
		check("写し: 大きな面に穴が開かない (予算 %d 枚)" % budget, absf(black / (TAU * 10.0 * 110.0) - 1.0) < 0.03, "%.0f m²" % black)
	model.free()


func test_saved_fleet() -> void:
	# 細かい格子の船形: 三角形を減らしても大きさは変わらない。色の違う 2 つの材質は 1 つの面にまとまる
	var model := Node3D.new()
	for k in 2:
		var mi := MeshInstance3D.new()
		var sp := SphereMesh.new()
		sp.radial_segments = 200
		sp.rings = 100
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color.RED if k == 0 else Color.BLUE
		sp.material = mat
		mi.mesh = sp
		mi.scale = Vector3(10, 10, 60)
		mi.position.y = k * 5.0
		model.add_child(mi)
	var mesh := FleetStand.pack(model, Transform3D(Basis.IDENTITY, Vector3(0, 2, 0)), 6000)
	var n := mesh.surface_get_array_index_len(0) / 3
	var bb := mesh.get_aabb()
	check("写し: 材質をまとめて三角形を減らす", mesh.get_surface_count() == 1 and n <= 9000 and n > 500, "%d 枚" % n)
	check("写し: 大きさと位置は元のまま", bb.size.distance_to(Vector3(10, 15, 60)) < 1.0 and absf(bb.position.y + 3.0) < 0.5, str(bb))
	var cols: PackedColorArray = mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	check("写し: 色は頂点に残る", Color.RED in cols and Color.BLUE in cols)
	model.free()
	_fleet_backs()
	_fleet_parts()

	# 船: AI の船と別に数え、船の種類の決まりも引き継ぐ
	var w := make_world(0)
	var tr := Traffic.new()
	tr.ocean = w[1]
	tr.get_ship = func(): return w[2]
	w[0].add_child(tr)
	tr.count = 0
	var f := FleetStand.new()
	f.mesh = mesh
	f.id = "a"
	f.title = "試験船"
	f.length = 60.0
	f.beam = 10.0
	f.draft = 3.0
	f.speed = 6.0
	f.ship_class = "sail"
	var give := [f]
	tr.take_own = func() -> FleetStand: return give.pop_back() if not give.is_empty() else null
	tr.set_own_count(1)
	for i in 200:
		await process_frame
		if not tr.ships.is_empty():
			break
	check("保存した船が走り出す", tr.ships.size() == 1 and tr.ships[0].stand == f and tr.ships[0].u > 5.0)
	check("保存した船の種類で航法を決める", not tr.ships.is_empty() and NavRules.of_traffic(tr.ships[0]).cls == "sail")
	tr.set_count(0)
	check("AI の船を 0 隻にしても残る", tr.ships.size() == 1)
	tr.set_own_count(0)
	check("自動航行を「なし」にすると消える", tr.ships.is_empty())
	w[0].queue_free()

	# 飛行機: 進入 → 接地 → 脇で休む → 離陸 → 上昇
	var p := FleetStand.new()
	p.kind = "plane"
	p.mesh = mesh
	p.length = 40.0
	p.beam = 35.0
	p.speed = 200.0
	p.v_rotate = 70.0
	p.v_approach = 68.0
	p.stand_h = 3.0
	p.wheels = true
	check("短い滑走路は使わない", FleetFlyer.fits(p, 2500.0) and not FleetFlyer.fits(p, 700.0))
	for sea: bool in [false, true]:
		var a := FleetFlyer.new()
		root.add_child(a)
		a.setup(p)
		a.height = func(q: Vector3) -> float: return 6.0 if not sea or absf(q.x) < 30.0 else 0.0
		a.set_runway(Vector3(0, 6, 0), Vector3(0, 8, -2500), 45.0, 1)
		a.set_exit(Vector2(9000, -30000), 1500.0)
		a.start_approach(5000.0)
		var seen := [a.phase]
		var low := INF
		var touch := NAN
		var off_axis := 0.0
		var sink := 0.0
		var end := 0.0
		var t := 0.0
		var legs := [1.0, 1.0]   # 接地の直前・離陸の滑走中の脚
		while t < 1500.0 and not (a.phase == FleetFlyer.Phase.CRUISE and a.pos.y > 1400.0):
			a.step(0.1)
			t += 0.1
			var s := a._along(a.pos)
			if a.phase != seen[-1]:
				seen.append(a.phase)
				if a.phase == FleetFlyer.Phase.ROLL:
					touch = s.x
			if a.phase == FleetFlyer.Phase.APPROACH:
				sink = a.vy
				legs[0] = a.gear
			if a.on_ground():
				legs[1] = minf(legs[1], a.gear)
				end = maxf(end, s.x)
				off_axis = maxf(off_axis, absf(s.y))
			low = minf(low, a.pos.y - 3.0 - (a.height.call(a.pos) if sea or absf(s.y) > 27.0 else lerpf(6.0, 8.0, clampf(s.x / 2500.0, 0.0, 1.0))))
		var P := FleetFlyer.Phase
		var tag := "（脇が海）" if sea else ""
		check("着陸して休み、また離陸する" + tag, seen == [P.APPROACH, P.ROLL, P.TAXI, P.WAIT, P.TAXI, P.TAKEOFF, P.CRUISE], "%s %.0f 秒" % [seen, t])
		check("接地は滑走路の手前寄り、そっと" + tag, touch > 100.0 and touch < 800.0 and sink > -1.2, "%.0f m, %.2f m/s" % [touch, sink])
		check("滑走路の中で止まり、地面にもぐらない" + tag, end < 2500.0 and low > -2.5 and off_axis < (30.0 if sea else 80.0), "%.0f m 低さ %.2f 横 %.0f" % [end, low, off_axis])
		check("脚は接地までに出て、離陸のあとしまう" + tag, legs == [1.0, 1.0] and a.gear == 0.0, "%s → %.2f" % [legs, a.gear])
		a.free()
	# 山を越える
	var c := FleetFlyer.new()
	root.add_child(c)
	c.setup(p)
	c.height = func(q: Vector3) -> float: return 1500.0 * exp(-pow((q.x - 12000.0) / 2500.0, 2.0))
	c.start_cruise(Vector2.ZERO, Vector2(24000, 0), 700.0)
	var gap := INF
	for i in 3000:
		if c.gone:
			break
		c.step(0.1)
		gap = minf(gap, c.pos.y - c.height.call(c.pos))
	check("山を避けて飛ぶ", c.gone and gap > 80.0, "すき間 %.0f m" % gap)
	c.free()

	# 出せる乗り物の選び方
	check("ふつうのロケットは空を横切らない", not SavedFleet.is_gravity({"plane": {"rocket": {}}}) and SavedFleet.is_gravity({"plane": {"rocket": {"drive": "gwave"}}}))
	check("モデルが無い乗り物は出さない", not SavedFleet.usable({"kind": "ship", "model": {}}, false))
	check("方角", SavedFleet.bearing(Vector3.ZERO, Vector3(100, 0, -100)) == "北東" and SavedFleet.distance(2340.0) == "2.3 km" and SavedFleet.distance(456.0) == "460 m")
	check("読んでいないスレッドは裏の読み込みではない", not ModelLoader.on_side())


func test_traffic() -> void:
	var w := make_world(0)
	var world: Node3D = w[0]
	var ship: Ship = w[2]
	var tr := Traffic.new()
	tr.count = 0
	tr.get_ship = func(): return ship
	# 自船は遠くに置いて (相手にならないよう) 2 隻だけで試す
	ship.position = Vector3(0, 0.5, 80000)
	await steps(2)
	# 行会い: 真向かいから近づく 2 隻は、両方とも右へ避けて左舷どうしで安全に行き違う
	var r := _traffic_pair(tr, Vector2(0, 0), 0.0, Vector2(40, -6000), PI, 900.0)
	check("ほかの船: 行会いで両方が右へ避けて安全に行き違う", r["min"] > 400.0 and r["a_avoid"] > 0.0 and r["b_avoid"] > 0.0,
		"最接近 %.0f m, 変針 %.0f° / %.0f°" % [r["min"], rad_to_deg(r["a_avoid"]), rad_to_deg(r["b_avoid"])])
	# 横切り: 右舷側から来る船を見た船 (A) が避け、相手 (B, 保持船) は針路を保つ
	r = _traffic_pair(tr, Vector2(0, 0), 0.0, Vector2(4000, -4000), -PI / 2.0, 900.0)
	check("ほかの船: 横切りで右舷に相手を見る船が避け、相手は針路を保つ", r["min"] > 400.0 and r["a_avoid"] > 0.0 and r["b_avoid"] == 0.0,
		"最接近 %.0f m, 変針 %.0f° / %.0f°" % [r["min"], rad_to_deg(r["a_avoid"]), rad_to_deg(r["b_avoid"])])
	# 混雑: 16 隻を 20 分動かしても、AI どうしは (重なるほど) 近づかない
	tr._rng.seed = 11
	for i in 16:
		tr._spawn(Vector2(0, 80000), true)
	var touch := 0
	var t := 0.0
	while t < 1200.0:
		if fmod(t, 1.0) < 0.1:
			for sh in tr.ships:
				tr._think(sh, ship)
		for sh in tr.ships:
			sh.step(0.2)
		for i in tr.ships.size():
			for j in range(i + 1, tr.ships.size()):
				if not Traffic._capsule_hit(tr.ships[i].capsule(), tr.ships[j].capsule()).is_empty():
					touch += 1
		tr._collide(ship, 0.2)
		t += 0.2
	check("ほかの船: 16 隻を 20 分動かしても AI どうしはぶつからない", touch == 0, "接触 %d コマ" % touch)
	for sh in tr.ships:
		sh.free()
	tr.ships.clear()
	# 旋回径: 舵いっぱいで全長の 2〜5 倍
	var rng := RandomNumberGenerator.new()
	var s := TrafficShip.new()
	s.setup("bulk", rng)
	s.u = s.service_speed
	s.u_cmd = s.service_speed
	s.psi_cmd = 0.0
	var minx := 0.0
	var maxx := 0.0
	for i in 6000:
		s.psi_cmd = wrapf(s.psi + 3.0, -PI, PI)
		s.step(0.1)
		minx = minf(minx, s.pos.x)
		maxx = maxf(maxx, s.pos.x)
	var td := (maxx - minx) / s.length
	check("ほかの船: 舵いっぱいの旋回径が全長の 2〜5 倍", td > 2.0 and td < 5.0, "%.1f L" % td)
	s.free()
	# 衝突: 止まっている漁船へ自船が 4 m/s でぶつかると、自船は押し返され、漁船は押しやられ、重ならない
	ship.position = Vector3(0, 0.5, 0)
	ship.rotation = Vector3.ZERO
	await steps(2)
	var fb := TrafficShip.new()
	fb.setup("fishing", rng)
	fb.pos = Vector2(0, -ship.hull_length * 0.5 - 0.5 * fb.beam - 3.0)
	fb.psi = PI / 2.0
	fb.u = 0.0
	fb.u_cmd = 0.0
	fb.route = PackedVector2Array([fb.pos])
	tr.ships = [fb]
	world.add_child(tr)
	tr.set_process(false)
	ship.linear_velocity = Vector3(0, 0, -4.0)
	var hits := [0]
	tr.collided.connect(func(_n, _k): hits[0] += 1)
	var v0 := 4.0
	for i in 180:
		await physics_frame
		fb.step(1.0 / Engine.physics_ticks_per_second)
		tr._collide(ship, 1.0 / Engine.physics_ticks_per_second)
	var cp := [Vector2(ship.global_position.x, ship.global_position.z) + Vector2(0, -1) * maxf(0.5 * ship.hull_length - 0.5 * ship.hull_beam, 0.0),
		Vector2(ship.global_position.x, ship.global_position.z) + Vector2(0, 1) * maxf(0.5 * ship.hull_length - 0.5 * ship.hull_beam, 0.0), 0.5 * ship.hull_beam]
	var overlap := Traffic._capsule_hit(cp, fb.capsule())
	var pen: float = 0.0 if overlap.is_empty() else overlap[1]
	check("ほかの船: ぶつかると押し合い、重なったままにならない", hits[0] == 1 and fb.drift.length() > 0.5 and -ship.linear_velocity.z < v0 * 0.8 and pen < 0.5,
		"報告 %d 回, 漁船 %.1f m/s, 自船 %.1f m/s, 重なり %.2f m" % [hits[0], fb.drift.length(), -ship.linear_velocity.z, pen])
	tr.ships.clear()
	fb.free()
	world.queue_free()
	await steps(2)


## 海図から船を出す、ついて来させる、追いかける
func test_formation() -> void:
	# 跡: 角を曲がった道のりで測る
	var tl := Formation.Trail.new()
	for i in 11:
		tl.add(Vector2(0, -100.0 * i))
	for i in range(1, 6):
		tl.add(Vector2(100.0 * i, -1000))
	var on := tl.locate(Vector2(10, -500), Vector2(520, -1000))
	check("跡: 曲がり角をたどって距離を測る", absf(on.x - 1020.0) < 1.0 and absf(on.y - 10.0) < 0.1 and tl.at(1020.0, Vector2(520, -1000)).distance_to(Vector2(0, -500)) < 1.0, str(on))

	# 自船 (針路北 → 右へ曲がる → 止まる) に、3 つの持ち場の船がつく
	var w := make_world(0)
	var me: Ship = w[2]
	me.freeze = true
	var tr := Traffic.new()
	tr.get_ship = func(): return me
	w[0].add_child(tr)
	tr.set_process(false)
	tr.count = 0
	tr._rng.seed = 3
	var O := TrafficShip.Order
	check("船を出す: 近すぎる・遠すぎる所は断る", tr.place_type("tug", Vector2(5, 5), O.FREE) != "" and tr.place_type("tug", Vector2(40000, 0), O.FREE) != "" and tr.ships.is_empty())
	var ok := true
	for q in [["container", Vector2(700, 900), O.ASTERN], ["tug", Vector2(-300, -600), O.ASTERN], ["coaster", Vector2(-500, 100), O.RIGHT], ["ferry", Vector2(200, 700), O.LEFT], ["warship", Vector2(600, -500), O.RIGHT]]:
		ok = ok and tr.place_type(q[0], q[1], q[2]) == ""
	check("船を出す: 5 隻を出せて、隻数の設定では数えない", ok and tr.ships.size() == 5 and tr._number(false) == 0)
	tr.set_count(0)
	check("船を出す: 隻数を 0 にしても残る", tr.ships.size() == 5)
	var p := Vector2.ZERO
	var psi := 0.0
	var v := 5.0
	var touch := 0
	var hist := {}
	var dt := 0.2
	for i in 10500:       # 35 分
		var t := i * dt
		if t > 900.0 and t < 1100.0:
			psi = minf(psi + 0.01 * dt, 1.5)
		v = 5.0 if t < 1700.0 else maxf(v - 0.02 * dt, 0.0)
		p += Vector2(sin(psi), -cos(psi)) * v * dt
		me.global_transform = Transform3D(Basis(Vector3.UP, -psi), Vector3(p.x, 0, p.y))
		me.linear_velocity = Vector3(sin(psi), 0, -cos(psi)) * v
		me.angular_velocity = Vector3(0, -0.01 if t > 900.0 and psi < 1.5 else 0.0, 0)
		tr._follow_trails(me)
		if i % 5 == 0:
			for s in tr.ships:
				tr._think(s, me)
		for s in tr.ships:
			s.step(dt)
		var cap := [p + Vector2(sin(psi), -cos(psi)) * 4.0, p - Vector2(sin(psi), -cos(psi)) * 4.0, 2.0]
		for a in tr.ships.size():
			if not Traffic._capsule_hit(cap, tr.ships[a].capsule()).is_empty():
				touch += 1
			for b in range(a + 1, tr.ships.size()):
				if not Traffic._capsule_hit(tr.ships[a].capsule(), tr.ships[b].capsule()).is_empty():
					touch += 1
		if i in [4400, 8400, 10499]:
			hist[i] = tr.ships.map(func(s): return [s.type, roundi(s.station_off), snappedf(s.u, 0.1)])
	check("ついて来る船: ぶつからない", touch == 0, "%d コマ" % touch)
	check("ついて来る船: 直進中は持ち場にいて同じ速さ", hist[4400].all(func(h): return h[1] < 60 and absf(h[2] - 5.0) < 0.6), str(hist[4400]))
	check("ついて来る船: 曲がったあとも持ち場へ戻る", hist[8400].all(func(h): return h[1] < 90), str(hist[8400]))
	check("ついて来る船: 自船が止まると止まる", hist[10499].all(func(h): return h[2] < 0.4 and h[1] < 250), str(hist[10499]))
	# 出発地点を変えると、いっしょに移る
	me.global_position = Vector3(50000, 0, 50000)
	tr._follow_trails(me)
	check("ついて来る船: 出発地点を変えてもいっしょ", tr.ships.all(func(s): return s.pos.distance_to(Vector2(50000, 50000)) < 2500.0))
	# 指示をやめる・待たせる・消さない
	var s0 := tr.ships[0]
	tr.command(s0, O.STOP)
	for i in 3000:
		if i % 5 == 0:
			tr._think(s0, me)
		s0.step(dt)
	check("止まって待つ", absf(s0.u) < 0.3)
	tr.command(s0, O.FREE)
	for i in 6000:
		if i % 5 == 0:
			tr._think(s0, me)
		s0.step(dt)
	check("自由に航行: 行き先に着いても消えずに走り続ける", not s0.arrived and s0.u > 4.0)
	w[0].queue_free()
	await steps(2)


## 自船が、ほかの船の後ろ・横につく (物理あり)
func test_follow_ship() -> void:
	var hz := Engine.physics_ticks_per_second
	var w := make_world(0)
	var ship: Ship = w[2]
	var tg := Telegraph.new()
	tg.ship = ship
	tg.visible = false
	var wh := HelmWheel.new()
	wh.ship = ship
	wh.visible = false
	var tr := Traffic.new()
	tr.get_ship = func(): return ship
	var ap := Autopilot.new()
	ap.get_ship = tr.get_ship
	ap.telegraph = tg
	ap.wheel = wh
	ap.traffic = tr
	for n in [tg, wh, tr, ap]:
		w[0].add_child(n)
	tr.count = 0
	tr.set_process(false)
	await steps(hz)
	check("追いかける: 出す", tr.place_type("tug", Vector2(60, -200), TrafficShip.Order.FREE) == "")
	var s := tr.ships[0]
	s.service_speed = 3.0
	s.u = 3.0
	ap.follow(s, Formation.Spot.ASTERN)
	var bells := [0]
	tg.order_changed.connect(func(_o): bells[0] += 1)
	var mn := [INF]
	var run := func(sec: int) -> void:
		for i in hz * sec:
			await physics_frame
			if i % hz == 0:
				tr._think(s, ship)
			s.step(1.0 / hz)
			tr._follow_trails(ship)
			mn[0] = minf(mn[0], s.pos.distance_to(Vector2(ship.global_position.x, ship.global_position.z)))
	await run.call(100)
	check("追いかける: 相手の後ろで同じ速さ", ap.mode == Autopilot.Mode.FOLLOW and ap._fo_off < 15.0 and absf(ship.linear_velocity.length() - s.u) < 0.4, "%.1f m, %.2f / %.2f m/s, 最接近 %.0f m, ベル %d" % [ap._fo_off, ship.linear_velocity.length(), s.u, mn[0], bells[0]])
	check("追いかける: 相手は避けない", s.avoid == 0.0 and tr.vessels().is_empty())
	ap.follow(s, Formation.Spot.RIGHT)
	await run.call(80)
	var rel := Vector2(ship.global_position.x, ship.global_position.z) - s.pos
	var side := rel.dot(Vector2(-s.forward().y, s.forward().x))
	check("並んで走る: 相手の右の真横", side > 15.0 and absf(rel.dot(s.forward())) < 15.0 and mn[0] > 10.0, "横 %.0f m 前後 %.0f m 最接近 %.0f m" % [side, rel.dot(s.forward()), mn[0]])
	tg.step(-1)
	await steps(3)
	check("追いかける: テレグラフを動かすとやめる", ap.mode == Autopilot.Mode.OFF and tr.chased == null and ap.lead == null)
	ap.follow(s, Formation.Spot.ASTERN)
	tr.remove_ship(s)
	await steps(3)
	check("追いかける: 相手が消えたら針路を保つ", ap.mode == Autopilot.Mode.HEADING)
	w[0].queue_free()
	await steps(2)


class FakeGround:
	var f: Callable
	func height_at(p: Vector3) -> float:
		return f.call(p)


## 地形への当たり: 海岸 (z < -80 が陸, 10 m 画素ほどのなだらかな坂) にぶつかって止まる、浅い海底に乗り上げる
func test_grounding() -> void:
	var w := make_world(0)
	var world: Node3D = w[0]
	var ship: Ship = w[2]
	var g := FakeGround.new()
	g.f = func(p: Vector3) -> float: return clampf((-80.0 - p.z) * 0.3, -0.0, 4.0) if p.z < -80.0 else 0.0
	ship.terrain = g
	await steps(60)
	ship.throttle_cmd = 1.0
	ship.throttle = 1.0
	var bow_max := 0.0
	var ashore := false
	for i in 120 * 40:
		await physics_frame
		ashore = ashore or ship.grounding.ashore
		bow_max = maxf(bow_max, -ship.global_position.z - 0.5 * ship.hull_length)
	var ok := ashore and bow_max < 84.0 and ship.linear_velocity.length() < 0.6 and absf(ship.global_rotation.z) < 0.2
	check("座礁: 全速で海岸にぶつかると止まり、陸へ入り込まない", ok,
		"船首の最大 %.1f m (岸 80 m), 速さ %.2f m/s, 横傾斜 %.1f°" % [bow_max, ship.linear_velocity.length(), rad_to_deg(ship.global_rotation.z)])
	world.queue_free()
	# 浅い海底 (水深 = 喫水の 70%): 乗り上げて止まる (力が暴れない)
	w = make_world(0)
	world = w[0]
	ship = w[2]
	var draft := ship.hull_depth + ship.design_waterline
	var g2 := FakeGround.new()
	g2.f = func(_p: Vector3) -> float: return -0.7 * draft
	ship.terrain = g2
	ship.throttle_cmd = 0.5
	ship.throttle = 0.5
	await steps(120 * 20)
	var y := ship.global_position.y
	check("座礁: 浅い海底に乗り上げ、持ち上がって落ち着く", ship.grounding.aground and ship.linear_velocity.length() < 1.0 and absf(ship.global_rotation.z) < 0.15,
		"速さ %.2f m/s, 高さ %.2f m, 地面からの力 %.0f kN" % [ship.linear_velocity.length(), y, ship.grounding.contact_force / 1000.0])
	world.queue_free()


## 係留: 右舷 15 m 先の岸壁 (x > 陸) に索を取り、ウインチで寄せて隙間 1 m ほどで止まる。離岸で索が外れる
func test_mooring() -> void:
	var w := make_world(0)
	var world: Node3D = w[0]
	var ship: Ship = w[2]
	var edge := ship.hull_beam * 0.5 + 15.0
	var g := FakeGround.new()
	g.f = func(p: Vector3) -> float: return clampf((p.x - edge) * 0.3, 0.0, 3.0) if p.x > edge else 0.0
	ship.terrain = g
	await steps(120)
	var err := ship.mooring.moor(ship, g)
	var gap0 := ship.mooring.gap
	await steps(120 * 120)
	var gap := ShipMooring.side_gap(ship, g, 1.0, 0.0)
	var ok := err == "" and ship.mooring.side > 0.0 and absf(gap0 - 15.0) < 1.5 and gap < 3.0 \
		and ship.linear_velocity.length() < 0.3 and absf(ship.global_rotation.y) < 0.2
	check("係留: 岸壁へ寄せて止まる", ok, "err '%s', 隙間 %.1f → %.1f m, 速さ %.2f m/s, 向き %.1f°" % [
		err, gap0, gap, ship.linear_velocity.length(), rad_to_deg(ship.global_rotation.y)])
	ship.mooring.release()
	check("係留: 離岸で索が外れる", not ship.mooring.moored and ship.mooring.lines.is_empty())
	# 岸が遠いと係留できない
	ship.position.x -= 100.0
	await steps(2)
	check("係留: 岸が遠いと断る", ship.mooring.moor(ship, g) != "")
	world.queue_free()


## PLATEAU の 3D Tiles の Draco 圧縮: 公式の解き方 (DracoPy) と同じ三角形になること
func test_draco() -> void:
	var cases := [
		["res://tests/data/draco_plain.drc", 49, Vector3(-305224.85, -198423.11, 109979.21), Vector2.ZERO],
		["res://tests/data/draco_uv.drc", 279, Vector3(-14196.61, -427.55, -4793.65), Vector2(395.645, 464.531)],
	]
	for c in cases:
		var r := Draco.decode(FileAccess.get_file_as_bytes(c[0]))
		if r.is_empty():
			check("Draco " + c[0].get_file(), false, "解けない")
			continue
		var idx: PackedInt32Array = r.indices
		var pos: PackedFloat32Array = r.attributes[0].values
		var sum := Vector3.ZERO
		var uvsum := Vector2.ZERO
		var uv := PackedFloat32Array()
		for u in r.attributes:
			if r.attributes[u].type == 3:
				uv = r.attributes[u].values
		for i in idx:
			sum += Vector3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2])
			if not uv.is_empty():
				uvsum += Vector2(uv[i * 2], uv[i * 2 + 1])
		check("Draco %s" % c[0].get_file(), idx.size() / 3 == c[1] and sum.distance_to(c[2]) < 0.5 and uvsum.distance_to(c[3]) < 0.01,
			"面 %d, 位置の和 %s, UV の和 %s" % [idx.size() / 3, sum, uvsum])


## 海外の街の 3D Tiles 1.1 (glb + Draco + KTX2、位置はタイルの transform)。見本: City of Helsinki (CC BY 4.0)
func test_city_tile() -> void:
	var a := Plateau.IDENTITY.duplicate()
	a[12] = 2884000.0
	var xf := Plateau.mul_xf(a, [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 1341000, 5510000, 1])
	var r := Plateau.parse_tile(FileAccess.get_file_as_bytes("res://tests/data/helsinki_tile.glb"), 256, false, xf)
	var ok: bool = not r.is_empty() and absf(r.lat - 60.1716) < 0.001 and absf(r.lon - 24.9374) < 0.001
	check("海外の街のタイル: 位置", ok, "%s %s" % [r.get("lat"), r.get("lon")])
	check("海外の街のタイル: 建物 3 つ・底の面なし・写真", ok and r.centers.size() == 3 and r.prims.size() == 1 \
			and r.images.size() == 1 and r.images.values()[0].get_width() == 256 and r.images.values()[0].has_mipmaps())


## 地域ごとの街並み: 地域の判定と、切妻屋根の面の向き (Godot は時計回りが表)
func test_city_style() -> void:
	var want := {"日本": [35.45, 139.64], "イギリス・アイルランド": [53.4, -2.98], "北欧": [60.17, 24.95], "オランダ・ベルギー・北ドイツ": [51.9, 4.46],
		"地中海": [43.3, 5.37], "北米": [33.75, -118.2], "南・東南アジア": [22.29, 114.17], "中国・韓国": [35.1, 129.04],
		"オーストラリア・ニュージーランド": [-33.86, 151.2], "中南米": [8.95, -79.55], "中東・北アフリカ": [25.2, 55.27]}
	var bad: Array = []
	for n in want:
		if CityStyle.region_at(want[n][0], want[n][1]).name != n:
			bad.append(n)
	check("街並み: 地域の判定", bad.is_empty(), str(bad))
	var wrong := 0
	for ang in [0.0, 0.7, 2.0]:
		var ring := PackedVector2Array()
		for q in [Vector2(-8, -4), Vector2(8, -4), Vector2(8, 4), Vector2(-8, 4)]:
			ring.append(q.rotated(ang) + Vector2(50, 30))
		var box := CityStyle.oriented_box(ring)
		var vs := PackedVector3Array()
		var ns := PackedVector3Array()
		var ix := PackedInt32Array()
		var uv := PackedVector2Array()
		var uv2 := PackedVector2Array()
		var cs := PackedColorArray()
		Buildings._gable(box, 1.0, 6.0, 9.0, 9.0, Color.WHITE, Color.RED, 0.0, vs, ns, uv, uv2, cs, ix)
		for t in ix.size() / 3:
			var a := vs[ix[t * 3]]
			if (vs[ix[t * 3 + 1]] - a).cross(vs[ix[t * 3 + 2]] - a).dot(ns[ix[t * 3]]) >= 0.0:
				wrong += 1
	check("街並み: 切妻屋根の面が外向き", wrong == 0, "逆 %d" % wrong)


## 英国の街の SRB1: 5 cm 刻み → 世界の m、面の向き、圧縮したまま読めること
func test_srb() -> void:
	var lat := 53.4
	var b := StreamPeerBuffer.new()
	b.put_data("SRB1".to_ascii_buffer())
	b.put_double(lat)
	b.put_double(-3.0)
	for x in [1, 3, 1, 3, 1]:
		b.put_u32(x)
	# 東へ 100 m, 北へ 100 m の屋根 (上から見て反時計回り)、高さ 20 m
	for x in [0, 400, 0, 2000, 400, 0, 0, 400, -2000]:
		b.put_16(x)
	for x in [0, 1, 2]:
		b.put_u16(x)
	var r := Plateau.parse_tile(b.data_array.compress(FileAccess.COMPRESSION_GZIP), 512, false)
	var ok: bool = not r.is_empty() and r.prims[0].idx.size() == 3
	check("測量の建物: 読める", ok)
	if ok:
		var want := Geo.to_world(lat, -3.0 + 0.1) - Geo.to_world(lat, -3.0)
		var m := 0.1 * PI / 180.0 * Geo.R * cos(deg_to_rad(lat))
		check("測量の建物: 位置", absf(r.prims[0].verts[1].x / 100.0 / (want.x / m) - 1.0) < 0.001 and is_equal_approx(r.prims[0].verts[1].y, 20.0), str(r.prims[0].verts[1]))
		check("測量の建物: 屋根が上向き", r.prims[0].norms[0].distance_to(Vector3.UP) < 0.001)


## 米国の街の I3S: 度の差 → 世界の m、建物ごとの範囲、底の面を捨てること
func test_i3s() -> void:
	var lat := 40.7
	var lon := -74.0
	var up := Vector3(cos(deg_to_rad(lat)) * cos(deg_to_rad(lon)), cos(deg_to_rad(lat)) * sin(deg_to_rad(lon)), sin(deg_to_rad(lat)))
	var b := StreamPeerBuffer.new()
	b.put_u32(6)
	b.put_u32(2)
	for p in [[0, 0, 5], [0.001, 0, 5], [0.001, 0.001, 5], [0, 0, -3], [0, 0.001, -3], [0.001, 0.001, -3]]:
		for x in p:
			b.put_float(x)
	for i in 6:
		var n := up if i < 3 else -up
		for x in [n.x, n.y, n.z]:
			b.put_float(x)
	b.put_data(_zeros(6 * 12 + 2 * 8))
	for x in [0, 0, 1, 1]:
		b.put_u32(x)
	var r := I3s.parse(b.data_array, [lon, lat, 10.0, 100.0])
	var ok := not r.is_empty()
	check("I3S: 底の面を捨てる", ok and r.prims[0].idx.size() == 3 and r.centers.size() == 2, str(r.get("centers")))
	if ok:
		var want := Geo.to_world(lat + 0.001, lon + 0.001) - Geo.to_world(lat, lon) + Vector3(0, 15, 0)
		# 原点 (東京湾) から遠い to_world は float32 で約 1 m に丸まる
		check("I3S: 位置", r.prims[0].verts[2].distance_to(want) < 1.0, "%s %s" % [r.prims[0].verts[2], want])
		check("I3S: 法線", r.prims[0].norms[0].distance_to(Vector3.UP) < 0.001)


## 作り込んだ名所: 形が読めて実物の高さがあり、足元の地図の建物が除かれる
func test_landmarks() -> void:
	var want := {liberty = 93.0, royal_liver = 103.7, cunard = 43.0, port_of_liverpool = 72.4, titanic_belfast = 38.5}
	for d in Landmarks.LIST:
		var bb := Landmarks._mesh(d.id).get_aabb()
		check("名所 %s: 高さ" % d.name, absf(bb.end.y - want[d.id]) < 1.0, "%.1f m" % bb.end.y)
	var l: Dictionary = Landmarks.LIST[1]
	var p := Geo.to_world(l.lat, l.lon)
	check("名所: 足元の建物を除く", Landmarks.covers(Vector2(p.x + 20.0, p.z)) and not Landmarks.covers(Vector2(p.x + 200.0, p.z)))
	var c := Landmarks.clears_in(Rect2(p.x - 1000.0, p.z - 1000.0, 990.0, 2000.0))
	check("名所: タイルの境をまたぐ時も除く", Landmarks.cleared(Vector2(985.0, 1000.0), c), str(c))


## 保存船: 氷川丸のモデルの向き・大きさ・水線と、地図の 3D の船 (外形の中の建物) を出さないこと
func test_museum_ships() -> void:
	for d: Dictionary in MuseumShips.SHIPS:
		if not d.has("model"):
			continue
		var m := MuseumShips.bundled_model(d, load(d.model))
		var g: Node3D = m.get_child(0)
		var bb := MuseumShips.model_box(g)
		# 空母は飛行甲板が船体より長く広い。model_mid の船は旗竿などが船体の外に出る
		var over := 20.0 if d.get("carrier", false) else 35.0 if d.has("bowsprit") else 6.0 if d.has("model_mid") else 3.0
		check("%s: 全長と真ん中" % d.name, absf(bb.size.z - d.L) < over and (d.has("model_mid") or absf(bb.get_center().z) < 0.1), str(bb))
		check("%s: 喫水" % d.name, absf(-bb.position.y - d.T) < 1.0, "%.2f" % -bb.position.y)
		var aft: Node3D = m.find_child("Rudder*", true, false)
		check("%s: 船尾が +Z" % d.name, (g.transform * aft.position).z > 0.35 * d.L)
		var auto := {}
		for it in WindowGlow.list(g):
			auto[it.key] = it.auto
		var bad: Array = auto.keys().filter(func(k: String): return (auto[k] != "") != (k in ["Interior", "Promenade_Wall", "Ceiling_Light", "Window", "Window_Port", "Skylight", "Nav_Red", "Nav_Green", "Nav_White"]))
		check("%s: 夜に光るのは窓・部屋・天井の明かりと航行灯だけ" % d.name, bad.is_empty(), str(auto.keys().filter(func(k): return auto[k] != "")) + str(bad))
		m.free()
	# 船は遠くに置いたまま飛行機で近づいても、モデルを読む
	var ms := MuseumShips.new()
	var eye := Node3D.new()
	root.add_child(eye)
	root.add_child(ms)
	ms.set_physics_process(false)
	var far: Dictionary = ms.placed[0]
	eye.position = Vector3(far.pos2.x + 2000.0, 500.0, far.pos2.y)
	ms.get_viewer = func(): return eye
	ms._physics_process(0.1)
	check("保存船: 飛行機で近づいてもモデルを読む", ms._user_tried.has(far.d.id))
	var until := Time.get_ticks_msec() + 30000
	while not far.has("user") and Time.get_ticks_msec() < until:
		await process_frame
		ms._physics_process(0.0)
	check("保存船: 読んだモデルに替わる", far.has("user") and far.node.visibility_range_begin >= 3000.0, "状態 %d 待ち %d" % [ResourceLoader.load_threaded_get_status(far.d.model), ms._bundled.size()])
	ms.free()
	eye.free()
	var d: Dictionary = MuseumShips.SHIPS[0]
	var p := Geo.to_world(d.lat, d.lon)
	var c := Vector2(p.x, p.z)
	var f := Vector2.UP.rotated(deg_to_rad(d.hdg))
	check("保存船: 外形の中の建物だけ除く", MuseumShips.covers(c + f * 75.0) and MuseumShips.covers(c - f.orthogonal() * 12.0) \
			and not MuseumShips.covers(c + f * 95.0) and not MuseumShips.covers(c + f.orthogonal() * 25.0))
	# 標高のタイル: 船の所だけ海 (値なし) になり、離れた陸はそのまま
	var tf := Geo.tile_at(14, p)
	var img := Image.create_empty(256, 256, false, Image.FORMAT_RGB8)
	img.fill(Color8(0, 1, 44))
	MuseumShips.float_free(img, Vector3i(int(tf.x), int(tf.y), 14))
	var px := func(w: Vector2) -> int:
		var t := (Geo.tile_at(14, Vector3(w.x, 0, w.y)) - tf.floor()) * 256.0
		return img.get_pixel(clampi(int(t.x), 0, 255), clampi(int(t.y), 0, 255)).r8
	check("保存船: 標高から船の山を消す", px.call(c) == 128 and px.call(c + f * 70.0) == 128 and px.call(c - f * 120.0) == 0 and px.call(c + f.orthogonal() * 40.0) == 0)
	# 2 棟のうち 1 棟だけ出さない (dy = NAN)
	var v := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(9, 0, 0), Vector3(8, 0, 0), Vector3(9, 1, 0)])
	var res := {centers = PackedVector3Array([Vector3.ZERO, Vector3(9, 0, 0)]), prims = [{verts = v, norms = PackedVector3Array(), uv = PackedFloat32Array(),
		batch = PackedInt32Array([0, 0, 0, 1, 1, 1]), idx = PackedInt32Array([0, 1, 2, 3, 4, 5]), img = -1}]}
	var arrs := Plateau.build_meshes(res, PackedFloat32Array([NAN, 2.0]))
	check("PLATEAU: 除く建物の三角形がない", arrs.size() == 1 and arrs[0].arr[Mesh.ARRAY_INDEX] == PackedInt32Array([3, 5, 4]))
	check("PLATEAU: 全部除くと網なし", Plateau.build_meshes(res, PackedFloat32Array([NAN, NAN])).is_empty())


func _zeros(n: int) -> PackedByteArray:
	var z := PackedByteArray()
	z.resize(n)
	return z


## 本物の橋 (PLATEAU): ます目の表と、推定の橋とのつなぎ
func test_real_bridges() -> void:
	var rb := PlateauBridges.new()
	# 横浜ベイブリッジの真ん中 (z14 のタイル) に本物の橋がある
	var gr := Bridges.Ground.new()
	var c := Vector2(35.45467, 139.67401)
	var f := gr.local(c.x, c.y, 1.0)
	gr.tile = Vector2i(f.floor())
	f = gr.local(c.x, c.y, 1.0)
	gr.real = rb.cells(gr.tile.x, gr.tile.y)
	var cell := Vector2i(f * PlateauBridges.N)
	var v: Vector2 = gr.real.get(cell.y * PlateauBridges.N + cell.x, Vector2.ZERO)
	check("本物の橋: ベイブリッジの床版の高さ", v.x > 0.0 and v.y > 50.0 and v.y < 80.0, "番号 %d, 標高 %.1f m" % [v.x, v.y])
	check("本物の橋: 無い所は空", rb.cells(0, 0).is_empty())
	rb.free()
	# 道の線: 200 m 本物 → その先は推定へなだらかに戻る。短い重なり (下をくぐる道) は無視
	gr = Bridges.Ground.new()
	var size := 2560.0
	for i in 20:
		gr.real[i] = Vector2(3, 30)
	gr.real[70] = Vector2(4, 30)
	var pts: Array[Vector2] = []
	var s := PackedFloat32Array()
	var y := PackedFloat32Array()
	for i in 100:
		pts.append(Vector2(i * 10.0 + 5.0, 5.0))
		s.append(i * 10.0)
		y.append(10.0)
	var id := Bridges._real(pts, s, y, size, gr)
	var step := 0.0
	for i in 99:
		step = maxf(step, absf(y[i + 1] - y[i]))
	check("本物の橋: 推定の橋へ段差なくつながる", id[19] == 3.0 and id[20] == 0.0 and y[0] == 30.0 and absf(y[60] - 10.0) < 0.01 and step < 1.0, "段差 %.2f m" % step)
	check("本物の橋: またぐだけの所は別の道のまま", id[70] == 0.0 and absf(y[70] - 10.0) < 0.01)


## 自動操船 (針路保持・目的地へ)、アジポッド、船橋の音
func test_bridge() -> void:
	var hz := Engine.physics_ticks_per_second
	var w := make_world(0)
	var ship: Ship = w[2]
	var tg := Telegraph.new()
	tg.ship = ship
	var wh := HelmWheel.new()
	wh.ship = ship
	w[0].add_child(tg)
	w[0].add_child(wh)
	wh.set_design("classic")
	var ap := Autopilot.new()
	ap.get_ship = func(): return ship
	ap.telegraph = tg
	ap.wheel = wh
	w[0].add_child(ap)
	await steps(hz * 5)
	tg.set_order(3)
	await steps(hz * 20)
	ap.set_mode(Autopilot.Mode.HEADING)
	var h0: float = ship.info().heading_deg
	ap.heading = fposmod(h0 + 60.0, 360.0)
	var over := 0.0
	for i in hz * 50:
		await physics_frame
		over = maxf(over, wrapf(ship.info().heading_deg - ap.heading, -180.0, 180.0))
	var err := absf(wrapf(ship.info().heading_deg - ap.heading, -180.0, 180.0))
	check("自動操船: 針路を 60° 変えて保つ (ずれ 2° 以内、行き過ぎ 10° 以内)", err < 2.0 and over < 10.0,
		"ずれ %.1f°, 行き過ぎ %.1f°" % [err, over])
	# 目的地へ: 250 m 先 (右 45°) へ向かい、近づくと止まる
	var p := ship.global_position
	var b := deg_to_rad(ship.info().heading_deg + 45.0)
	var dest := p + Vector3(sin(b), 0.0, -cos(b)) * 250.0
	# 途中で目的地を変える: 前の目的地への道は残らない
	ap.go_to(p + Vector3(-sin(b), 0.0, cos(b)) * 800.0)
	await steps(3)
	ap.go_to(dest)
	for i in 600:
		if not ap._planning:
			break
		await physics_frame
	var last: Vector2 = ap.route[-1] if not ap.route.is_empty() else Vector2.INF
	check("自動操船: 目的地を変えたら新しい目的地への道になる", last.distance_to(Vector2(ap.target.x, ap.target.z)) < 1.0, "道の終わり %s, 目的地 %s" % [last, ap.target])
	var t := 0.0
	while t < 200.0 and ap.mode == Autopilot.Mode.NAV:
		await physics_frame
		t += 1.0 / hz
	await steps(hz * 10)
	var d := Vector2(ship.global_position.x - dest.x, ship.global_position.z - dest.z).length()
	check("自動操船: 目的地へ行って止まる (船の長さの 3 倍以内、0.5 ノット未満)", d < 3.0 * ship.hull_length and absf(ship.speed_knots()) < 0.5,
		"%.0f 秒, 残り %.0f m, %.2f ノット" % [t, d, ship.speed_knots()])
	ap.set_mode(Autopilot.Mode.OFF)
	# アジポッド: ポッドを右へ 45° 向けると右へ回る
	wh.set_design("azipod")
	tg.set_order(3)
	wh.set_auto(0.0)
	await steps(hz * 10)
	var hs: float = ship.info().heading_deg
	var turned := 0.0
	var prev := hs
	wh.set_auto(45.0 / 180.0)
	for i in hz * 20:
		await physics_frame
		var h: float = ship.info().heading_deg
		turned += wrapf(h - prev, -180.0, 180.0)
		prev = h
	check("アジポッド: ポッドを右へ 45° 向けると右へ回頭する (20 秒で 90° 以上)", turned > 90.0, "%.0f°" % turned)
	w[0].queue_free()
	# 音: 汽笛・号鐘・テレグラフのベルが作れる
	var ok := true
	for k in ShipSounds.HORN_TYPES:
		var T: Dictionary = ShipSounds.HORN_TYPES[k]
		var a: AudioStreamWAV = ShipSounds.strike(k, 72) if T.get("strike", false) else ShipSounds.horn_loop(k)
		ok = ok and a != null and a.data.size() > 1000
	for k in ["phone", "gong", "classic", "electric"]:
		for ans in [false, true]:
			var bw := ShipSounds.bell(k, ans)
			ok = ok and bw != null and bw.data.size() > 1000
	check("船橋の音: 汽笛 12 種類とテレグラフのベル 4 種類が作れる", ok)
	# 蒸気汽笛は澄んだ音: 音量 (2 周期ごとの実効値) が細かく揺れると、バリバリと割れて聞こえる
	var rough := 0.0
	for k in ShipSounds.HORN_TYPES:
		if ShipSounds.HORN_TYPES[k].get("steam", false):
			rough = maxf(rough, _wobble(ShipSounds.horn_loop(k)))
	check("蒸気汽笛: 音量の細かい揺れが 6% 以内 (割れて聞こえない)", rough < 0.06, "%.1f%%" % (rough * 100.0))
	check("汽笛の音程: 200 m の船は 70〜200 Hz、50 m の船は 250〜700 Hz", 
		_horn_ok(250.0, 70.0, 200.0) and _horn_ok(50.0, 250.0, 700.0))


func _wobble(a: AudioStreamWAV) -> float:
	var win := ShipSounds.RATE / 105 * 2
	var rms: Array[float] = []
	for j in a.data.size() / 2 / win:
		var e := 0.0
		for i in win:
			e += pow(a.data.decode_s16((j * win + i) * 2) / 32768.0, 2.0)
		rms.append(sqrt(e / win))
	var mean: float = rms.reduce(func(x, y): return x + y) / rms.size()
	var dev: float = rms.reduce(func(x, y): return x + (y - mean) * (y - mean), 0.0) / rms.size()
	return sqrt(dev) / mean


func _horn_ok(L: float, lo: float, hi: float) -> bool:
	var saved := BridgeConfig.horn_shift
	BridgeConfig.horn_shift = BridgeConfig.AUTO_SHIFT
	var f := ShipSounds.midi_hz(BridgeConfig.horn_midi(L).min())
	BridgeConfig.horn_shift = saved
	return f >= lo and f <= hi


## 自動航行の道順: 実在の航路 (分離通航帯は線の向きだけ) を使う
func test_lane_router() -> void:
	var lane := {"type": "separation_lane", "pts": PackedVector2Array([Vector2(0, -1000), Vector2(0, -9000)])}
	var r := LaneRouter.new()
	var go := await r.plan([lane], Vector2(600, 0), Vector2(600, -10000))
	var on := 0
	for p in go:
		if absf(p.x) < 1.0:
			on += 1
	var back := await r.plan([lane], Vector2(600, -10000), Vector2(600, 0))
	check("自動航行の道順: 航路の向きに進むときは航路に乗り、逆向きでは使わない", on >= 2 and back.size() == 1,
		"行き %d 点 (航路の上 %d)、帰り %d 点" % [go.size(), on, back.size()])
	# 航路が 3 km 離れていても (港を出てから航路に乗る)、航路を通る
	var far := {"type": "separation_lane", "pts": PackedVector2Array([Vector2(0, 0), Vector2(0, -30000)])}
	var g2 := await r.plan([far], Vector2(3000, 0), Vector2(3000, -30000))
	var on2 := 0
	for p in g2:
		if absf(p.x) < 1.0:
			on2 += 1
	check("自動航行の道順: 3 km 離れた航路にも乗る", on2 >= 2, "%d 点 (航路の上 %d)" % [g2.size(), on2])
	var t0 := Time.get_ticks_usec()
	var many := []
	for k in 40:
		var pts := PackedVector2Array()
		for j in 30:
			pts.append(Vector2(k * 700.0, -j * 600.0))
		many.append({"type": "fairway", "pts": pts})
	await r.plan(many, Vector2(-500, 0), Vector2(27000, -17000))
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	check("自動航行の道順: 航路 40 本 (約 2000 点) でも 1 秒以内に決まる", ms < 1000.0, "%.0f ms" % ms)


## 出口の無い岸 (x > 0 は陸、奥の池が目的地) と、細い川だけでつながった所
class WallGround:
	var gap := false

	func height_at(p: Vector3) -> float:
		if p.x < 0.0 or p.x > 700.0 or (gap and absf(p.z - 900.0) < 60.0):
			return 0.0
		return 3.0


## 陸をよける道を少しずつ探しても、まとめて探したときと同じ道になり、1 回の時間が短いこと
## (岸に着いて道が無いとき、まとめて探すと 1 秒ほど画面が止まっていた)
func test_detour_slices() -> void:
	var r := LaneRouter.new()
	var wall := WallGround.new()
	r.terrain = wall
	var a := Vector2(-60, 0)
	var b := Vector2(1000, 0)
	for gap: bool in [false, true]:
		wall.gap = gap
		var whole := r.detour(a, b)
		var d := LaneRouter.Detour.new(r, a, b)
		var n := 1
		var worst := 0
		var t0 := Time.get_ticks_usec()
		while not d.step(4000):
			worst = maxi(worst, Time.get_ticks_usec() - t0)
			n += 1
			t0 = Time.get_ticks_usec()
		check("陸をよける道: 少しずつ探しても同じ道 (%s)" % ("抜け道あり" if gap else "出口なし"),
			d.path == whole and (whole.size() > 1) == gap and worst < 50000,
			"%d 点、%d 回に分けて 1 回 %.1f ms まで" % [whole.size(), n, worst / 1000.0])


## 組み込みの航路: 法律で決まった航路 (浦賀水道など) はあり、推定の「〇〇港」の線は使わない。遠く (シンガポール) へは世界の航路網を通る
func test_sea_routes() -> void:
	var r := LaneRouter.new()
	var from := Vector2.ZERO
	var dk := Geo.to_world(35.452, 139.688)
	var to := Vector2(dk.x, dk.z)
	var names := []
	for l in SeaRoutes.routes_for(from, to):
		if l.has("name"):
			names.append(l.name)
	var guess := names.filter(func(n): return "港" in String(n) and not "(港則法)" in String(n) and not "(海交法)" in String(n))
	check("組み込みの航路: 浦賀水道はあり、推定の港への線は使わない", "浦賀水道航路 (北航)" in names and guess.is_empty(), str(guess))
	var msil := names.filter(func(n): return "(港則法)" in String(n))
	check("組み込みの航路: 港の中は海しるの港則法航路 (横浜航路など)、遠くの港の線は入れない",
		"京浜 横浜航路 (港則法)" in names and msil.size() < 20, "%d 本" % msil.size())
	var t0 := 0
	var ms := 0.0
	var sg := Geo.to_world(1.25, 103.8)
	var to2 := Vector2(sg.x, sg.z)
	t0 = Time.get_ticks_usec()
	var far := await r.plan(SeaRoutes.routes_for(from, to2), from, to2)
	ms = (Time.get_ticks_usec() - t0) / 1000.0
	check("組み込みの航路: シンガポールへは世界の航路網を通り、3 秒以内に決まる", far.size() >= 6 and ms < 3000.0,
		"%d 点, %.0f ms" % [far.size(), ms])


class FakeLand:
	## x -3..3 km, z -6..-4 km が陸 (高さ 10 m)、ほかは深い海
	func height_at(p: Vector3) -> float:
		return 10.0 if absf(p.x) < 3000.0 and p.z < -4000.0 and p.z > -6000.0 else -50.0


## 道順は最初から陸をよける (航路が無くても、航路網の線が陸にかかっていても)
func test_route_land() -> void:
	var r := LaneRouter.new()
	r.terrain = FakeLand.new()
	var t0 := Time.get_ticks_usec()
	var go := await r.plan([], Vector2.ZERO, Vector2(0, -10000))
	var lane := {"type": "fairway", "pts": PackedVector2Array([Vector2(500, -1000), Vector2(500, -9000)])}
	var go2 := await r.plan([lane], Vector2.ZERO, Vector2(0, -10000))
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var ok := go.size() >= 2 and go2.size() >= 2
	for path in [go, go2]:
		var a := Vector2.ZERO
		for b in path:
			ok = ok and r.clear(a, b)
			a = b
	check("道順は最初から陸をよける", ok, "%d 点 / 航路あり %d 点, %.0f ms" % [go.size(), go2.size(), ms])


class FakeRiver:
	## z > 0 が海。陸の中に幅 50 m の曲がった川 (0,0)→(0,-3000)→(3000,-3000)→(3000,-6000)
	func height_at(p: Vector3) -> float:
		if p.z > 0.0:
			return -30.0
		var inr := (absf(p.x) < 25.0 and p.z > -3025.0) or (absf(p.z + 3000.0) < 25.0 and p.x > -25.0 and p.x < 3025.0) \
				or (absf(p.x - 3000.0) < 25.0 and p.z > -6000.0 and p.z < -2975.0)
		return 0.0 if inr else 5.0


## 細い川の奥から海へ出る道も、川筋に沿って引く
func test_route_river() -> void:
	var r := LaneRouter.new()
	r.terrain = FakeRiver.new()
	var from := Vector2(3000, -5900)
	var t0 := Time.get_ticks_usec()
	var ok := true
	var n := 0
	for pair in [[from, Vector2(500, 3000)], [Vector2(-800, 2000), Vector2(2990, -5800)]]:
		var go := await r.plan([], pair[0], pair[1])
		ok = ok and go.size() >= 3
		n += go.size()
		var a: Vector2 = pair[0]
		for b in go:
			ok = ok and r._clear(a, b, 5.0)
			a = b
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	check("細い川の奥から海へ出る道も川筋に沿って引く", ok and ms < 5000.0, "%d 点, %.0f ms" % [n, ms])


class FakeWater extends WaterMap:
	## z > 0 が海。幅 120 m の川が北へ 40 km、途中 (z = -20 km) から東へ 15 km の支流
	func water_at(q: Vector2) -> int:
		if q.y > 0.0:
			return 1
		var inr := (absf(q.x) < 60.0 and q.y > -40000.0) or (absf(q.y + 20000.0) < 60.0 and q.x > -60.0 and q.x < 15000.0)
		return 1 if inr else 0


## 水域の地図があれば、地形が読み込まれていない遠くの川の奥へも川をたどる。
## 支流から本流の上流へは、海へ出て航路を回らずに川を上る
func test_route_water_map() -> void:
	var r := LaneRouter.new()
	r.water = FakeWater.new()
	var lane := {"type": "fairway", "pts": PackedVector2Array([Vector2(-5000, 2000), Vector2(5000, 2000)])}
	var t0 := Time.get_ticks_usec()
	var up := await r.plan([lane], Vector2(14000, -20000), Vector2(0, -39000))
	var inland := await r.plan([lane], Vector2(4000, 3000), Vector2(14500, -20000))
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var ok := up.size() >= 2 and inland.size() >= 2
	var sea := false
	for pair in [[Vector2(14000, -20000), up], [Vector2(4000, 3000), inland]]:
		var a: Vector2 = pair[0]
		for b: Vector2 in pair[1]:
			ok = ok and r._clear(a, b, 10.0)
			a = b
	for b in up:
		sea = sea or b.y > -1000.0
	check("水域の地図で遠くの川の奥へも川をたどり、上流へは海へ出ずに上る", ok and not sea, "%d / %d 点, %.0f ms" % [up.size(), inland.size(), ms])


func _vessel(pos: Vector2, deg: float, u: float, length: float, cls := "power", gt := 20000.0) -> NavRules.Vessel:
	var v := NavRules.Vessel.new()
	v.pos = pos
	v.psi = deg_to_rad(deg)
	v.vel = Vector2(sin(v.psi), -cos(v.psi)) * u
	v.length = length
	v.cls = cls
	v.gt = gt
	return v


## 航法の規則: どちらが避けるか
func test_nav_rules() -> void:
	var lat := Geo.origin_lat
	var lon := Geo.origin_lon
	Geo.origin_lat = 30.0
	Geo.origin_lon = 150.0
	var me := _vessel(Vector2.ZERO, 0.0, 6.0, 100.0)
	var stb := Vector2(2000, -2000)
	var port := Vector2(-2000, -2000)
	var ok := NavRules.duty(me, _vessel(stb, -90.0, 6.0, 100.0)).give_way \
		and not NavRules.duty(me, _vessel(port, 90.0, 6.0, 300.0)).give_way \
		and NavRules.duty(me, _vessel(Vector2(0, -3000), 180.0, 6.0, 100.0)).geometry == NavRules.Geometry.HEAD_ON \
		and NavRules.duty(me, _vessel(Vector2(50, -1000), 5.0, 3.0, 100.0)).give_way \
		and not NavRules.duty(me, _vessel(Vector2(50, 1000), 0.0, 9.0, 100.0)).give_way
	check("航法: 横切りは右舷に相手を見る船、追越しは追い越す船が避け、航路の外では巨大船の優先は無い", ok)
	ok = NavRules.duty(me, _vessel(port, 90.0, 6.0, 150.0, "warship")).give_way \
		and not NavRules.duty(_vessel(Vector2.ZERO, 0.0, 6.0, 150.0, "warship"), _vessel(stb, -90.0, 6.0, 100.0)).give_way \
		and NavRules.duty(_vessel(Vector2.ZERO, 0.0, 6.0, 150.0, "warship"), _vessel(port, 90.0, 3.0, 20.0, "fishing")).give_way
	check("航法: 一般の船は軍艦に譲り、軍艦も操業中の漁船は避ける", ok)
	# 浦賀水道航路 (北航) の中ほど。航路に沿う船と、横切る船・漁船
	Geo.origin_lat = 35.235
	Geo.origin_lon = 139.7808
	var along := _vessel(Vector2.ZERO, 0.0, 6.0, 150.0)
	var huge := _vessel(Vector2.ZERO, 0.0, 6.0, 220.0)
	var fish := _vessel(stb, -90.0, 3.0, 20.0, "fishing")
	ok = not NavRules.duty(along, _vessel(stb, -90.0, 6.0, 100.0)).give_way and NavRules.duty(_vessel(stb, -90.0, 6.0, 100.0), along).give_way \
		and NavRules.duty(along, fish).give_way and not NavRules.duty(huge, fish).give_way and NavRules.duty(fish, huge).give_way
	check("航法: 浦賀水道航路では沿って走る船が優先、漁船も巨大船 (200 m 以上) は避ける", ok)
	# 横浜港: 小型船は大きい船を避ける
	Geo.origin_lat = 35.44
	Geo.origin_lon = 139.67
	ok = NavRules.duty(_vessel(Vector2.ZERO, 0.0, 6.0, 40.0, "power", 200.0), _vessel(port, 90.0, 6.0, 200.0)).give_way \
		and not NavRules.duty(_vessel(Vector2.ZERO, 0.0, 6.0, 200.0), _vessel(stb, -90.0, 6.0, 15.0, "power", 10.0)).give_way
	check("航法: 混み合う港の中では小さい船が避ける", ok)
	Geo.origin_lat = lat
	Geo.origin_lon = lon


## 自動操船の避航の判断。自船は簡単な式で動かし、12 m と 200 m の船で、いろいろな出会い方をさせる
func test_collision_avoider() -> void:
	var lat := Geo.origin_lat
	var lon := Geo.origin_lon
	Geo.origin_lat = 30.0
	Geo.origin_lon = 150.0
	for big in [false, true]:
		var world := Node3D.new()
		root.add_child(world)
		var ocean := Ocean.new()
		world.add_child(ocean)
		var ship := Ship.new()
		if big:
			ship.hull_length = 200.0
			ship.hull_beam = 30.0
			ship.hull_depth = 14.0
			ship.hull_freeboard = 9.0
			ship.design_waterline = -4.0
			ship.center_of_mass_y = -4.0
			ship.max_thrust = 1.8e6
			ship.propeller_diameter = 7.0
			ship.rudder_area = 40.0
			ship.rudder_span = 8.0
			ship.hull_tris = HullBuilder.build(200.0, 30.0, 14.0, 9.0)
		ship.ocean = ocean
		world.add_child(ship)
		ship.set_physics_process(false)
		ship.set_process(false)
		ship.freeze = true
		await create_timer(0.3).timeout
		var tag := "200 m" if big else "12 m"
		var fails := PackedStringArray()
		# [名前, 相手, 相手の針路 (左舷から来る = 正), 相手も規則どおり動くか, 自船が何もしないはずか]
		for c in [["右舷から", "container", -90.0, true, false], ["右舷から (相手は直進)", "tanker", -60.0, false, false],
				["左舷から", "container", 90.0, true, true], ["左舷から (相手が避けない)", "container", 90.0, false, false],
				["真向かい", "bulk", 181.0, true, false], ["真向かい (相手は直進)", "bulk", 181.0, false, false],
				["遅い漁船を追越し", "fishing", 0.0, false, false], ["左舷から軍艦", "warship", 80.0, false, false]]:
			var r := _encounter(ship, c[1], c[2], c[3])
			if r.min < 0.95 * r.safe or (c[4] and r.acted) or (not c[4] and not r.acted) or r.ahead or not r.back:
				fails.append("%s: 最接近 %.0f m (安全 %.0f m) %s" % [c[0], r.min, r.safe, r])
		check("自動操船 (%s): 8 通りの出会いで、規則どおりに避けて安全に離れ、元の速さに戻る" % tag, fails.is_empty(), "\n  ".join(fails))
		world.free()
	Geo.origin_lat = lat
	Geo.origin_lon = lon


func _encounter(ship: Ship, type: String, deg: float, obeys: bool) -> Dictionary:
	var tr := Traffic.new()
	tr.get_ship = func(): return ship
	var av := CollisionAvoider.new()
	av._s = ship
	av._build_accel()
	var u := 0.0
	for i in 4000:
		u += av._acc(3, u)
	var pos := Vector2.ZERO
	var psi := 0.0
	var r := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var s := TrafficShip.new()
	s.setup(type, rng)
	s.wander = false
	if type == "fishing":
		s.service_speed = 1.5
	s.u = s.service_speed
	s.u_cmd = s.u
	s.psi = deg_to_rad(deg)
	s.psi_cmd = s.psi
	var L := ship.hull_length
	var meet := 700.0 if L > 100.0 else 400.0
	s.pos = Vector2(0, -u * meet) - s.forward() * s.u * meet
	s.route = PackedVector2Array([s.pos + s.forward() * 40000.0])
	tr.ships = [s]
	var res := {"min": INF, "safe": Traffic.safe_dist(L, s.length) * (0.6 if type == "fishing" else 1.0), "acted": false, "ahead": false, "back": false}
	var dt := 0.25
	var look := maxf(2.5 * L, 100.0)
	var order := 3
	for k in int(2.4 * meet / dt):
		if k % 4 == 0:
			var f := Vector2(sin(psi), -cos(psi))
			ship.global_transform = Transform3D(Basis(Vector3.UP, -psi), Vector3(pos.x, 0.0, pos.y))
			ship.linear_velocity = Vector3(f.x * u, 0.0, f.y * u)
			ship.angular_velocity = Vector3(0.0, -r, 0.0)
			if obeys:
				tr._think(s, ship)
			av.update(ship, tr.vessels(), 0.0, PackedVector2Array([Vector2(0, -60000)]), Vector2.ZERO, 3, func(_b): return true)
			order = av.limit(3, u * 1.944)
			res.acted = res.acted or av.active
		var want := deg_to_rad(av.course(rad_to_deg(atan2(-pos.x, look if absf(pos.x) < 2.0 * look else 60000.0))))
		var tau := 1.6 * L / maxf(u, 1.0)
		var rm := 0.35 * u / L
		r += (clampf(wrapf(want - psi, -PI, PI) / tau - 0.5 * r, -rm, rm) - r) * dt / tau * 2.0
		psi += r * dt
		u = maxf(u + av._acc(order, u) * dt, 0.0)
		var was := (pos - s.pos).cross(s.forward())
		pos += Vector2(sin(psi), -cos(psi)) * u * dt
		s.step(dt)
		# 右舷から来る船の前を横切っていないか
		var rel := pos - s.pos
		if deg < 0.0 and signf(was) != signf(rel.cross(s.forward())) and rel.dot(s.forward()) > 0.0 and rel.length() < 2.0 * res.safe:
			res.ahead = true
		res.min = minf(res.min, rel.length())
	res.back = not av.active and order == 3
	tr.ships.clear()
	s.free()
	tr.free()
	return res


## 川でのすれ違い・並んだ川。自船は簡単な式、他船は Traffic の判断で動かす
func test_river_traffic() -> void:
	var lat := Geo.origin_lat
	var lon := Geo.origin_lon
	Geo.origin_lat = 30.0
	Geo.origin_lon = 150.0
	# [自船の長さ, 幅, 相手]。川の中心線は x = amp sin(z / 180)、幅 w。x = +w + 25 に平行な川がもう 1 本 (間は 25 m の堤防)
	for c in [[12.0, 4.0, "tug", 90.0, 0.0], [12.0, 4.0, "coaster", 110.0, 40.0], [80.0, 13.0, "coaster", 170.0, 40.0], [80.0, 13.0, "tug", 120.0, 0.0]]:
		var world := Node3D.new()
		root.add_child(world)
		var ocean := Ocean.new()
		world.add_child(ocean)
		var ship := Ship.new()
		if c[0] > 12.0:
			ship.hull_length = c[0]
			ship.hull_beam = c[1]
			ship.hull_depth = 6.0
			ship.hull_freeboard = 4.0
			ship.design_waterline = -2.0
			ship.center_of_mass_y = -2.5
			ship.max_thrust = 300000.0
			ship.propeller_diameter = 3.0
			ship.rudder_area = 10.0
			ship.rudder_span = 4.0
			ship.hull_tris = HullBuilder.build(c[0], c[1], 6.0, 4.0)
		ship.ocean = ocean
		world.add_child(ship)
		ship.set_physics_process(false)
		ship.set_process(false)
		ship.freeze = true
		await create_timer(0.3).timeout
		var tag := "%d m の船と%s, 幅 %d m%s" % [int(c[0]), TrafficBuilder.TYPES[c[2]]["name"], int(c[3]), " の曲がった川" if c[4] > 0.0 else ""]
		var bad := PackedStringArray()
		# 相手の始めのずれ (川の中心から) と向きを変えて、角度の付いた行き会いも
		for off in [-0.25, 0.0, 0.25]:
			for deg in [-15.0, 0.0, 15.0]:
				# 曲がった川で始めから岸へ向いている形は、相手がいなくても曲がりきれず岸に着くので除く
				if c[4] > 0.0 and off * deg > 0.0:
					continue
				var r := _river(ship, c[2], c[3], c[4], off * c[3], deg, 0.0, true)
				if r.hit or r.land or not r.passed or r.stop > 20.0:
					bad.append("ずれ %.2f 向き %.0f°: %s" % [off, deg, r])
		check("川のすれ違い (%s): 始めの位置と向きを変えても、ぶつからず止まり込まずに通る" % tag, bad.is_empty(), "\n  ".join(bad))
		var q := _river(ship, c[2], c[3], c[4], 0.0, 0.0, c[3] + 25.0, true)
		check("堤防の向こうの川の船には反応しない (%s)" % tag, not q.acted and q.passed and q.stop < 1.0, str(q))
		q = _river(ship, c[2], c[3], c[4], 0.0, 0.0, 0.0, false)
		check("川で止まっている船は、空いている側を通ってよける (%s)" % tag, not q.hit and not q.land and q.passed, str(q))
		world.free()
	Geo.origin_lat = lat
	Geo.origin_lon = lon


func _river(ship: Ship, type: String, w: float, amp: float, off: float, deg: float, other_river: float, moving: bool) -> Dictionary:
	var mid := func(z: float) -> float: return amp * sin(z / 180.0)
	var g := FakeGround.new()
	g.f = func(p: Vector3) -> float:
		var x: float = p.x - mid.call(p.z)
		return -15.0 if absf(x) < 0.5 * w or absf(x - w - 25.0) < 0.5 * w else 4.0
	var tr := Traffic.new()
	tr.get_ship = func(): return ship
	tr.terrain = g
	var s := TrafficShip.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	s.setup(type, rng)
	s.draft = 3.0
	var span := 900.0
	var mine := PackedVector2Array()
	var z := 0.0
	while z > -span * 1.6:
		z -= 60.0
		mine.append(Vector2(mid.call(z), z))
		s.route.insert(0, Vector2(mid.call(z) + other_river, z + 60.0))
	for k in 20:
		s.route.append(Vector2(mid.call(60.0 * (k + 1)) + other_river, 60.0 * (k + 1)))
	s.pos = Vector2(mid.call(-span) + other_river + off, -span)
	while s.route[0].y < s.pos.y + 30.0:
		s.route.remove_at(0)
	var to := s.route[0] - s.pos
	s.psi = atan2(to.x, -to.y) + deg_to_rad(deg)
	s.psi_cmd = s.psi
	s.service_speed = minf(s.service_speed, 4.0) if moving else 0.0
	s.u = s.service_speed
	tr.ships = [s]
	var av := CollisionAvoider.new()
	av._s = ship
	av._build_accel()
	var L := ship.hull_length
	var water := NarrowWater.new(g, 2.0)
	var pos := Vector2(mid.call(0.0), 0.0)
	var psi := atan2(mine[0].x - pos.x, -(mine[0].y - pos.y))
	var r := 0.0
	var u := 0.0
	for i in 300:
		u += av._acc(2, u)
	var res := {"hit": false, "land": false, "passed": false, "stop": 0.0, "acted": false, "gap": INF}
	var wp := 0
	var order := 2
	var dt := 0.25
	var still := 0.0
	for k in 2400:
		while wp < mine.size() - 1 and pos.distance_to(mine[wp]) < maxf(1.5 * L, 30.0):
			wp += 1
		if k % 4 == 0:
			var f := Vector2(sin(psi), -cos(psi))
			ship.global_transform = Transform3D(Basis(Vector3.UP, -psi), Vector3(pos.x, 0.0, pos.y))
			ship.linear_velocity = Vector3(f.x * u, 0.0, f.y * u)
			ship.angular_velocity = Vector3(0.0, -r, 0.0)
			if moving:
				tr._think(s, ship)
			av.update(ship, tr.vessels(), 0.0, mine.slice(wp), mine[wp - 1] if wp > 0 else Vector2(mid.call(0.0), 0.0), 2,
				func(b): return not water.land_between(pos, pos + Vector2(sin(deg_to_rad(b)), -cos(deg_to_rad(b))) * 600.0), water)
			order = av.limit(2, u * 1.944)
			res.acted = res.acted or av.active
		var a := mine[wp] - pos
		var want := deg_to_rad(av.course(rad_to_deg(atan2(a.x, -a.y))))
		var tau := 1.6 * L / maxf(u, 1.0)
		var rm := 0.35 * u / L
		r += (clampf(wrapf(want - psi, -PI, PI) / tau - 0.5 * r, -rm, rm) - r) * dt / tau * 2.0
		psi += r * dt
		u = maxf(u + av._acc(order, u) * dt, 0.0)
		pos += Vector2(sin(psi), -cos(psi)) * u * dt
		if moving:
			s.step(dt)
		var fw := Vector2(sin(psi), -cos(psi)) * 0.5 * (L - ship.hull_beam)
		res.gap = minf(res.gap, pos.distance_to(s.pos))
		if not Traffic._capsule_hit([pos + fw, pos - fw, 0.5 * ship.hull_beam], s.capsule()).is_empty():
			res.hit = true
		if not water.passable(pos) or not water.passable(s.pos):
			res.land = true
		still = still + dt if u < 0.3 or (moving and s.u < 0.3) else 0.0
		res.stop = maxf(res.stop, still)
		if pos.y < s.pos.y - L - s.length:
			res.passed = true
			break
	tr.ships.clear()
	s.free()
	tr.free()
	return res


## 実際の物理で動く内蔵の船の自動航行: 右舷から来る船の前で減速し、通り過ぎたら元の速さに戻す
func test_autopilot_avoids() -> void:
	var hz := Engine.physics_ticks_per_second
	var lat := Geo.origin_lat
	var lon := Geo.origin_lon
	Geo.origin_lat = 30.0
	Geo.origin_lon = 150.0
	var w := make_world(0)
	var ship: Ship = w[2]
	var tg := Telegraph.new()
	tg.ship = ship
	tg.visible = false
	var wh := HelmWheel.new()
	wh.ship = ship
	wh.visible = false
	var tr := Traffic.new()
	tr.count = 0
	tr.get_ship = func(): return ship
	tr.set_process(false)
	var ap := Autopilot.new()
	ap.get_ship = tr.get_ship
	ap.telegraph = tg
	ap.wheel = wh
	ap.traffic = tr
	for n in [tg, wh, tr, ap]:
		w[0].add_child(n)
	tr.set_process(false)
	await steps(hz)
	ap.set_mode(Autopilot.Mode.HEADING)
	tg.set_order(3)
	await steps(hz * 25)
	var f := -ship.global_transform.basis.z
	var fwd := Vector2(f.x, f.z).normalized()
	var u := ship.linear_velocity.length()
	var rng := RandomNumberGenerator.new()
	var s := TrafficShip.new()
	s.setup("tug", rng)
	s.psi = atan2(fwd.x, -fwd.y) - PI * 0.5
	s.psi_cmd = s.psi
	s.u = 6.0
	s.u_cmd = 6.0
	s.pos = Vector2(ship.global_position.x, ship.global_position.z) + fwd * u * 60.0 - s.forward() * 6.0 * 60.0
	w[0].add_child(s)
	tr.ships = [s]
	var mn := INF
	var slowest := 3
	for i in hz * 110:
		await physics_frame
		s.step(1.0 / hz)
		slowest = mini(slowest, tg.order)
		mn = minf(mn, s.pos.distance_to(Vector2(ship.global_position.x, ship.global_position.z)))
	check("自動操船: 右舷から来る船の前で減速して待ち、済んだら元の段へ戻す (物理あり)", mn > 0.8 * Traffic.safe_dist(ship.hull_length, s.length) and slowest < 3 and tg.order == 3,
		"最接近 %.0f m, 一番下げた段 %d, 今 %d" % [mn, slowest, tg.order])
	tr.ships.clear()
	w[0].queue_free()
	await steps(2)
	Geo.origin_lat = lat
	Geo.origin_lon = lon


## ブイの並んだ水路: 左舷・右舷標識の組の真ん中 (門) を順に通る
func test_buoy_channels() -> void:
	var centers := [Vector2(0, -1000), Vector2(0, -2000), Vector2(500, -3000), Vector2(1500, -3500), Vector2(2500, -3600)]
	var marks := []
	for i in centers.size():
		var c: Vector2 = centers[i]
		var dir: Vector2 = ((centers[mini(i + 1, centers.size() - 1)] - centers[maxi(i - 1, 0)])).normalized()
		var perp := Vector2(-dir.y, dir.x)
		for side in [["port", -1.0], ["starboard", 1.0]]:
			var q: Vector2 = c + perp * 100.0 * side[1]
			var ll := Geo.to_latlon(Vector3(q.x, 0.0, q.y))
			marks.append({"kind": "buoy", "type": "buoy_lateral", "category": side[0], "lat": ll.x, "lon": ll.y})
	var r := LaneRouter.new()
	var go := await r.plan(BuoyChannels.build(marks), Vector2(0, 0), Vector2(3500, -3600))
	var hit := 0
	for c in centers:
		for p in go:
			if p.distance_to(c) < 50.0:
				hit += 1
				break
	check("ブイの組の真ん中 (門) を順に通る", hit >= 4, "%d 点, 門 %d / %d" % [go.size(), hit, centers.size()])


class FakeShoal:
	## 深さ 20 m の海に、x -1..1 km, z -6..-4 km の浅瀬 (2 m)
	func height_at(p: Vector3) -> float:
		return -2.0 if absf(p.x) < 1000.0 and p.z < -4000.0 and p.z > -6000.0 else -20.0


class AllWater extends WaterMap:
	func water_at(_q: Vector2) -> int:
		return 1


## 浅瀬の上を通る航路の線があっても、道順は浅瀬をよける (水域の地図があっても水深を見る)
func test_route_shoal() -> void:
	var r := LaneRouter.new()
	r.terrain = FakeShoal.new()
	r.water = AllWater.new()
	r.draft = 8.0
	# 世界の航路網の線が浅瀬の上を通っている (航路網は粗く、浚渫した航路筋ではない)
	var lane := {"type": "net", "builtin": true, "net": true, "one_way": false, "step": 400.0,
		"pts": PackedVector2Array([Vector2(0, -500), Vector2(0, -9500)])}
	var go := await r.plan([lane], Vector2.ZERO, Vector2(0, -10000))
	var ok := go.size() >= 2
	var a := Vector2.ZERO
	r._no_corr = true
	for b in go:
		ok = ok and r._clear(a, b, 20.0)
		a = b
	r._no_corr = false
	check("浅瀬の上を通る航路網の線があっても、道順は浅瀬をよける", ok, "%d 点" % go.size())


class FakeFlat:
	## 深さ 20 m の海に、x -6..6 km, z -12..-8 km の干潟 (水深の格子は +1 m、地形は -0.9 m = 深さ不明と同じ値を返す)。
	## x 2.6〜3.4 km に水路
	func dries_at(p: Vector3) -> bool:
		return p.z < -8000.0 and p.z > -12000.0 and absf(p.x) < 6000.0 and absf(p.x - 3000.0) > 400.0
	func height_at(p: Vector3) -> float:
		return -0.9 if dries_at(p) else -20.0


## 世界の航路網の線が干潟をまっすぐ横切っていても (エルベ川の河口)、水路を通る。水路に別の線があればそちらを選ぶ
func test_route_tidal_flat() -> void:
	var t := FakeFlat.new()
	var net := func(p: Array) -> Dictionary:
		return {"type": "net", "builtin": true, "net": true, "one_way": false, "step": 5000.0, "pts": PackedVector2Array(p)}
	var straight: Dictionary = net.call([Vector2(0, -500), Vector2(0, -19500)])
	var way: Dictionary = net.call([Vector2(0, -500), Vector2(3000, -7000), Vector2(3000, -13000), Vector2(0, -19500)])
	for c in [["水路に線が無い", [straight]], ["水路に線がある", [straight, way]]]:
		var r := LaneRouter.new()
		r.terrain = t
		r.draft = 8.0
		var go := await r.plan(c[1], Vector2.ZERO, Vector2(0, -20000))
		var dry := 0
		var a := Vector2.ZERO
		for b in go:
			for i in 400:
				var q := a.lerp(b, i / 400.0)
				if t.dries_at(Vector3(q.x, 0.0, q.y)):
					dry += 1
			a = b
		check("干潟を横切る航路網の線があっても水路を通る (%s)" % c[0], go.size() > 1 and dry == 0, "%d 点, 干潟 %d" % [go.size(), dry])
	# 行って戻る枝 (島の裏の門まで入って引き返す) は省く。間に干潟があって近道できないときは残す
	var u := LaneRouter.new()
	u.terrain = t
	u.draft = 8.0
	var spur := await u._unloop(Vector2.ZERO, PackedVector2Array([Vector2(0, -1000), Vector2(900, -4000), Vector2(300, -1200), Vector2(0, -5000)]))
	var keep := await u._unloop(Vector2(0, -7500), PackedVector2Array([Vector2(3000, -7500), Vector2(3000, -12500), Vector2(0, -12500)]))
	check("行って戻る枝は省き、干潟を回る道は残す", LaneRouter._length(Vector2.ZERO, spur) < 5200.0 and keep.size() == 3, "%s / %s" % [spur, keep])
	# 入れてある航路網: 北海からハンブルクへの線は、ノイヴェルク島の南の干潟でなく北の水路 (53.96°N 8.5°E あたり) を通る
	var g := GlobalRoute.choose(Vector2(54.6, 5.0), Vector2(53.54, 9.93), 200.0, 30.0, 9.0, 180.0)
	var north := false
	for i in g.pts.size() - 1:
		for k in 50:
			var q: Vector2 = g.pts[i].lerp(g.pts[i + 1], k / 50.0)
			if absf(q.y - 8.45) < 0.03:
				north = q.x > 53.955
	check("北海 → ハンブルクの航路網の線はエルベ川の水路を通る", g.ok and north, "%d 点" % g.pts.size())


## 汽笛・テレグラフの設定: 和音を 1 音ずつ変えられ、乗り物の記録 (to_dict / from_dict) で戻る
func test_bridge_gear() -> void:
	var saved := BridgeConfig.to_dict()
	var tab := BridgeTab.new()
	tab.get_length = func(): return 120.0
	root.add_child(tab)
	BridgeConfig.horn_type = "steam_chime"
	BridgeConfig.horn_custom = []
	BridgeConfig.horn_shift = BridgeConfig.AUTO_SHIFT
	var base := BridgeConfig.horn_midi(120.0)
	tab._shift_note(0, 1)
	tab._add_note()
	var d := BridgeConfig.to_dict()
	BridgeConfig.horn_custom = []
	BridgeConfig.telegraph = "modern"
	BridgeConfig.from_dict(d)
	var now := BridgeConfig.horn_midi(120.0)
	tab.refresh()
	var ok: bool = now.size() == base.size() + 1 and now[0] == base[0] + 1 and BridgeConfig.telegraph == d.telegraph \
		and tab._notes.get_child_count() >= now.size()
	check("汽笛の和音を 1 音ずつ変えて足せ、乗り物の記録から戻る", ok, "%s → %s" % [base, now])
	tab._preview(false)
	tab.queue_free()
	BridgeConfig.from_dict(saved)


## 機関音: 形式ごとの波形が作れて継ぎ目がなく、打の間隔が回転に合い、船の状態で鳴り方が変わる
func test_engine_sound() -> void:
	var ok := true
	var bad := ""
	var worst := 0.0
	for type in EngineSounds.TYPES:
		var s := EngineSounds.sounds(type, true)
		var T: Dictionary = EngineSounds.TYPES[type]
		var all: Array = s["bank"] + s["layers"].values()
		for w: AudioStreamWAV in all:
			var n := w.data.size() / 2
			var step := 0.0
			for i in range(1, n):
				step = maxf(step, absf(w.data.decode_s16(i * 2) - w.data.decode_s16(i * 2 - 2)))
			worst = maxf(worst, absf(w.data.decode_s16(0) - w.data.decode_s16(n * 2 - 2)) / step)
		if T.has("beat"):
			var B: Dictionary = EngineSounds.BEATS[T["beat"]]
			if int(B["n"]) % int(T.get("cyl", 2)) != 0:
				ok = false
				bad += type + " "
			for i in s["bank"].size():
				if absf(EngineVoice._length(s["bank"][i]) * B["rates"][i] - B["n"]) > 0.05:
					ok = false
					bad += "%s/%d " % [type, i]
	check("機関音: 全部の形式の波形が作れ、打の数が合う", ok, bad)
	check("機関音: 繰り返しの継ぎ目で音が飛ばない", worst <= 1.0, "%.2f" % worst)
	# 雨・風や汽笛の波形: 繰り返しの終わりが戻り先につながる
	var ramp := PackedFloat32Array()
	for i in 22050:
		ramp.append(float(i) / 22050.0)
	var seam := 0.0
	for lw: AudioStreamWAV in [Weather._loop_wav(ramp), ShipSounds._wav(ramp, true)]:
		seam = maxf(seam, absf(lw.data.decode_s16((lw.loop_end - 1) * 2) - lw.data.decode_s16(lw.loop_begin * 2)) / 32767.0)
	check("雨・風・汽笛: 繰り返しの継ぎ目で音が飛ばない", seam < 0.01, "%.4f" % seam)
	var rates: Array = EngineSounds.BEATS["recip"]["rates"]
	var cur := -1
	var moves := 0
	var far := 0.0
	for i in 400:
		var hz := 0.5 + 6.5 * i / 400.0 + 0.02 * sin(i * 2.0)
		var k := EngineVoice.pick_step(rates, hz, cur)
		moves += 1 if k != cur else 0
		cur = k
		far = maxf(far, absf(log(hz / rates[k])))
	check("機関音: 回転を上げると段が 1 つずつ替わり、音色が崩れるほど伸び縮みさせない", moves == rates.size() and far < 0.26, "%d 回, 最大 %.0f%%" % [moves, (exp(far) - 1.0) * 100.0])
	check("機関音: 自動の形式 (石炭 = レシプロ、重油 = タービン、小型船 = 高速、大型船 = 低速ディーゼル)",
		EngineSounds.auto_type(200.0, 11.0, ["coal"]) == "steam_recip" and EngineSounds.auto_type(300.0, 15.0, ["oil"]) == "steam_turbine"
		and EngineSounds.auto_type(12.0, 8.0, []) == "diesel_high" and EngineSounds.auto_type(300.0, 8.0, ["diesel"]) == "diesel_slow")
	# 船につないで: 停止では直結の機関は打たず、前進で打ち、乗り物の記録で戻る
	var saved := BridgeConfig.to_dict()
	var w := make_world(0)
	var ship: Ship = w[2]
	var ea := EngineAudio.new()
	ea.get_ship = func(): return ship
	root.add_child(ea)
	BridgeConfig.engine_type = "steam_recip"
	BridgeConfig.engine_volume = 1.0
	for i in 5:
		await process_frame
	var still: bool = not ea.voice._beat[0].playing and not ea.voice._beat[1].playing and ea.voice._layers["steam"].playing
	ship.throttle_cmd = 1.0
	ship.throttle = 1.0
	for i in 5:
		await process_frame
	var beat: bool = ea.voice._beat[0].playing or ea.voice._beat[1].playing
	check("機関音: 停止中は蒸気の音だけ、前進で「ガッシュン」が鳴る", still and beat, "停止 %s, 前進 %s" % [still, beat])
	check("機関音: 走り始めは負荷が大きい", EngineAudio.load_of(ship) > 0.95, "%.2f" % EngineAudio.load_of(ship))
	var d := BridgeConfig.to_dict()
	BridgeConfig.engine_type = "electric"
	BridgeConfig.from_dict(d)
	var back := BridgeConfig.engine_type == "steam_recip"
	d.erase("engine_type")
	BridgeConfig.from_dict(d)
	check("機関音: 形式が乗り物の記録から戻り、前の記録は「自動」になる", back and BridgeConfig.engine_type == "auto")
	BridgeConfig.from_dict(saved)
	ea.queue_free()
	w[0].queue_free()


## 汽笛のこだま: 崖の向きと道のりどおりに遅れて返り、陸がなければ返らない
func test_horn_echo() -> void:
	var wt := Weather.new()
	var ec := wt.echo
	ec.weather = wt
	root.add_child(ec)
	ec.set_voice(ShipSounds.horn_loop(HornSignals.TRAFFIC_HORN), PackedFloat32Array([1.0]))
	# 東 1 km より先が高さ 100 m の崖、西 4 km より先は 5 m の低い陸
	ec.height = func(p: Vector3) -> float: return 100.0 if p.x > 1000.0 else (5.0 if p.x < -4000.0 else 0.0)
	var dt := 1.0 / 30.0
	var first := -1.0
	var last := -1.0
	for i in 600:
		ec.feed(1.0 if i < 60 else 0.0, 1.0, dt, Vector3.ZERO)
		if ec.taps.size() > 0 and ec.taps[0].vol > 0.001:
			if first < 0.0:
				first = i * dt
			last = i * dt
	var ok: bool = ec.taps.size() > 0 and ec.taps[0].on
	var x: float = ec.taps[0].point.x if ok else 0.0
	check("こだま: いちばん強いのは近い崖から返る", ok and x > 1000.0 and x < 1200.0, "%.0f m" % x)
	check("こだま: 往復の道のり ÷ 音速だけ遅れ、鳴らした長さだけ続く",
		absf(first - 2.0 * x / 340.0) < 0.4 and absf(last - first - 2.0) < 0.2, "%.2f〜%.2f 秒" % [first, last])
	check("こだま: 遠いほど、低いほど小さい", HornEcho.gain(1000.0, 0.5) > HornEcho.gain(4000.0, 0.5)
		and HornEcho.reflectivity(100.0) > HornEcho.reflectivity(5.0))
	for t in ec.taps:
		t.on = false
		t.vol = 0.0
	ec.height = func(_p: Vector3) -> float: return 0.0
	ec._clock += 100.0
	for i in 60:
		ec.feed(1.0, 1.0, dt, Vector3.ZERO)
	check("こだま: 沖では返らない", ec.taps.all(func(t): return not t.on))
	root.remove_child(ec)
	wt.free()
	ec.free()


## 雷: 強い積乱雲だけで起き、「雷雨」ではいつも近くにあり、雷鳴は遠いほど長く小さく低い
func test_lightning() -> void:
	var f := RainField.new(5)
	f.set_kind(3)
	f.update(1.0, Vector2.ZERO, Vector3(8, 0, 0))
	f.set_kind(RainField.THUNDERSTORM, true)
	var near := func() -> bool: return f.storms(Vector2.ZERO, 16000.0).any(func(s): return Lightning.per_minute(s[2]) > 0.5)
	var soon: bool = near.call()
	var held := 0
	for i in 360:
		f.update(20.0, Vector2.ZERO, Vector3(12, 0, 0))
		held += int(near.call())
	check("雷: 「雷雨」を選ぶとすぐ、その後 2 時間もほぼずっと近くに雷雲がある", soon and held > 300, "%d/360" % held)
	var calm := RainField.new(5)
	calm.set_kind(3)
	calm.update(1.0, Vector2.ZERO, Vector3(8, 0, 0))
	check("雷: 弱い雨では起きない", Lightning.per_minute(15.0) == 0.0 and calm.storms(Vector2.ZERO, 6e4).all(func(s): return Lightning.per_minute(s[2]) <= 2.0))
	var a := Lightning.thunder(600.0, 1)
	var b := Lightning.thunder(10000.0, 1)
	# 高い音の割合: 隣の値との差 ÷ 大きさ
	var rough := func(w: AudioStreamWAV) -> float:
		var hi := 0.0
		var al := 0.0
		var d := w.data   # 毎回 w.data と書くと、そのたびに全部を写す
		for i in range(2, d.size(), 2):
			hi += absf(d.decode_s16(i) - d.decode_s16(i - 2))
			al += absf(d.decode_s16(i))
		return hi / al
	check("雷鳴: 遠いほど低い音になる", rough.call(a) > 1.5 * rough.call(b), "%.3f / %.3f, %.1f 秒 / %.1f 秒" % [rough.call(a), rough.call(b), a.get_length(), b.get_length()])
	check("雷鳴: 遠いほど小さく、20 km で聞こえない", Lightning.loudness(500.0) > Lightning.loudness(5000.0) and Lightning.loudness(20000.0) == 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var bb := Lightning.bolt_mesh(rng).get_aabb()
	check("稲妻: 雲の底から地面まで届く", absf(bb.position.y) < 60.0 and bb.end.y > 850.0, str(bb))


## 飛行機への落雷: 雷雲の中だけで起き、通り道は機体につながり、飛びつづけられる
func test_lightning_hits_plane() -> void:
	var storm := [[Vector2.ZERO, 4000.0, 60.0]]
	var mid := Lightning.hits_per_minute(storm, Vector3(0, 3000, 0))
	check("落雷: 雷雲の真ん中ほど落ちやすい", mid > 0.8 and mid > Lightning.hits_per_minute(storm, Vector3(13000, 3000, 0)), "1 分に %.2f 回" % mid)
	check("落雷: 雲から離れた所、雲の頂より上、弱い雨では落ちない", Lightning.hits_per_minute(storm, Vector3(30000, 3000, 0)) == 0.0
		and Lightning.hits_per_minute(storm, Vector3(0, 15000, 0)) == 0.0 and Lightning.hits_per_minute([[Vector2.ZERO, 4000.0, 15.0]], Vector3.ZERO) == 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2
	var bb := Lightning.hit_mesh(Vector3(0, 0, -20), Vector3(0, 0, 20), rng).get_aabb()
	check("落雷: 通り道は上と下の両方へ長く伸びる", bb.end.y > 700.0 and bb.position.y < -700.0, str(bb))
	var r := AircraftBuilder.build("airliner")
	r[0].free()
	var a := Airplane.new(r[1])
	a.terrain = FlatLand.new()
	root.add_child(a)
	a.set_physics_process(false)
	a.place_in_air(Vector3(0, 3000, 0), Vector3(0, 0, -1), 180.0)
	a.throttle = 0.6
	var wt := Weather.new()
	wt.sky = SkyTime.new()
	wt.ocean = Ocean.new()
	var li := Lightning.new()
	li.weather = wt
	var n := [0]
	li.struck.connect(func(): n[0] += 1)
	root.add_child(li)
	li.set_process(false)
	li.hit(a)
	check("落雷: 知らせが 1 回出て、音がすぐ鳴る", n[0] == 1 and li.pending.size() == 1 and li.pending[0]["t"] == 0.0)
	var worst := 0.0
	for i in 600:
		a.step(1.0 / 60.0)
		worst = maxf(worst, absf(rad_to_deg(a.global_basis.get_euler().z)))
	check("落雷: 数度ゆれるだけで飛びつづける", worst > 0.3 and worst < 15.0 and not a.wrecked and a.global_position.y > 2500.0, "傾き 最大 %.1f 度、高さ %.0f m" % [worst, a.global_position.y])
	li.free()
	a.free()
	wt.sky.free()
	wt.ocean.free()
	wt.echo.free()
	wt.free()


## 汽笛信号: 並びの長さ、変針・後進・警告を自動で鳴らす、他船が挨拶・追越しに答える
func test_horn_signals() -> void:
	check("汽笛信号: 長音 5 秒・短音 1 秒の並びになる", HornSignals.sequence("LLS") == [5.0, 2.0, 5.0, 2.0, 1.0]
		and HornSignals.sequence("SS") == [1.0, 1.0, 1.0], str(HornSignals.sequence("LLS")))
	check("汽笛: 近くは元の大きさのまま、大型船なら 3 km 先でも聞こえる", ShipSounds.horn_gain(100.0, 200.0) == 1.0
		and ShipSounds.horn_gain(3000.0, 200.0) > 0.3 and ShipSounds.horn_gain(3000.0, 20.0) < 0.2)
	var w := make_world(0)
	var world: Node3D = w[0]
	var ship: Ship = w[2]
	ship.freeze = true
	await steps(2)
	var wt := Weather.new()
	wt.ocean = w[1]
	var tr := Traffic.new()
	tr.get_ship = func(): return ship
	var tg := Telegraph.new()
	var hs := HornSignals.new()
	hs.weather = wt
	hs.traffic = tr
	hs.telegraph = tg
	hs.get_ship = func(): return ship
	if HornSignals._loop == null:
		HornSignals._loop = ShipSounds.horn_loop(HornSignals.TRAFFIC_HORN)
	var said: Array[String] = []
	hs.message.connect(func(t): said.append(t))
	var me := HornSignals._of_ship(ship)
	var rng := RandomNumberGenerator.new()
	var add := func(at: Vector2, psi: float, u: float) -> TrafficShip:
		var s := TrafficShip.new()
		s.setup("coaster", rng)
		s.pos = me[0] + at
		s.psi = psi
		s.u = u
		world.add_child(s)
		tr.ships.append(s)
		return s
	# 遠くに 1 隻: 右へ回ると短音 1 回、左へ回ると短音 2 回、後進で短音 3 回
	ship.linear_velocity = Vector3(0, 0, -4)
	var far: TrafficShip = add.call(Vector2(1500, 0), PI / 2.0, 5.0)
	hs._psi = me[2]
	var got: Array = []
	for sgn in [-1.0, 1.0]:
		for i in 30:
			ship.rotate_y(sgn * deg_to_rad(1.0))
			ship.linear_velocity = -ship.global_transform.basis.z * 4.0
			hs._own(ship, 0.5)
		got.append(wt._horn_seq.duplicate())
		wt.horn_sequence([])
	tg.order = -1
	hs._own(ship, 0.5)
	got.append(wt._horn_seq.duplicate())
	wt.horn_sequence([])
	check("汽笛信号: 右へ変針で短音 1 回、左へで 2 回、後進で 3 回を自動で鳴らす",
		got == [HornSignals.sequence("S"), HornSignals.sequence("SS"), HornSignals.sequence("SSS")], str(got))
	# 左舷から横切る船がよけない: 短音 5 回。よけている船には鳴らさない
	tr.ships.erase(far)
	far.free()
	var c: TrafficShip = add.call(Vector2(-500, -500), PI / 2.0, 4.0)
	hs._own(ship, 0.5)
	var warned := wt._horn_seq == HornSignals.sequence("SSSSS")
	wt.horn_sequence([])
	hs._sigs.clear()
	c.avoid = 0.3
	hs._own(ship, 0.5)
	check("汽笛信号: よけない相手にだけ短音 5 回で警告する", warned and wt._horn_seq.is_empty())
	# その船が自船を避け始めた: 船は短音 1 回 (右へ変針)
	hs._avoid = {}
	hs._others(ship)
	check("汽笛信号: 他船は避け始めると短音 1 回を鳴らす", hs._voices.size() == 1 and hs._voices[0]["seq"] == HornSignals.sequence("S"))
	# 挨拶: 長音 3 回に、近い順に 3 隻まで長音 3 回で返す
	hs._voices.clear()
	hs._later.clear()
	for i in 4:
		add.call(Vector2(800 + 200 * i, 0), 0.0, 5.0)
	hs.play("LLL", true)
	var n := hs._later.size()
	hs._clock = 100.0
	hs._think_t = INF
	hs._process(0.01)
	check("汽笛信号: 挨拶 (長音 3 回) に近くの 3 隻が返す", n == 3 and hs._voices.size() == 3 and hs._voices[0]["seq"] == HornSignals.sequence("LLL"))
	for i in 400:
		hs._process(0.1)
	check("汽笛信号: 鳴り終わると他船の音は片付く", hs._voices.is_empty() and said.any(func(t): return t.contains("挨拶の返事")), str(said))
	# 手で長音 3 回 → 挨拶とみなす
	hs._sigs.clear()
	hs._later.clear()
	for i in 3:
		hs._on_pressed(true)
		hs._clock += 3.0
		hs._on_pressed(false)
		hs._clock += 1.0
	wt.horn_sequence([])
	hs._clock += 3.0
	hs._process(0.01)
	check("汽笛信号: 手で長く 3 回鳴らしても挨拶になる", hs._later.size() == 3)
	hs.free()
	wt.free()
	tg.free()
	tr.free()
	world.queue_free()
	await process_frame


## タグボート: 80 m の船を岸壁へ押して係留し、離岸では引き離す
func test_tugs() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var ocean := Ocean.new()
	ocean.set_sea_state(0)
	ocean.wind_override = 0.0
	world.add_child(ocean)
	var ship := Ship.new()
	ship.hull_length = 80.0
	ship.hull_beam = 14.0
	ship.hull_depth = 7.0
	ship.hull_freeboard = 4.0
	ship.design_waterline = -2.0
	ship.center_of_mass_y = -2.5
	ship.max_thrust = 400000.0
	ship.propeller_diameter = 3.0
	ship.rudder_area = 10.0
	ship.rudder_span = 4.0
	ship.hull_tris = HullBuilder.build(80.0, 14.0, 7.0, 4.0)
	ship.ocean = ocean
	ship.position = Vector3(0, 1.0, 0)
	world.add_child(ship)
	var edge := ship.hull_beam * 0.5 + 45.0
	var g := FakeGround.new()
	g.f = func(p: Vector3) -> float: return 3.0 if p.x > edge else -20.0
	ship.terrain = g
	var tugs := ShipTugs.new()
	tugs.ship = ship
	tugs.terrain = g
	world.add_child(tugs)
	await steps(120 * 5)
	var res := [null]
	tugs.finished.connect(func(ok): res[0] = ok)
	tugs.berth(1.0)
	var t := 0.0
	while res[0] == null and t < 400.0:
		await physics_frame
		t += 1.0 / 120.0
	var gap := ShipMooring.side_gap(ship, g, 1.0, 0.0, 100.0)
	check("タグボート: 岸壁へ押して係留する (隙間 45 m → 4 m 未満、向きはそのまま)", res[0] == true and ship.mooring.moored and gap < 4.0
		and absf(rad_to_deg(ship.global_rotation.y)) < 5.0,
		"%.0f 秒, 隙間 %.1f m, 向き %.1f°" % [t, gap, rad_to_deg(ship.global_rotation.y)])
	ship.mooring.release()
	res[0] = null
	tugs.unberth(1.0)
	t = 0.0
	while res[0] == null and t < 400.0:
		await physics_frame
		t += 1.0 / 120.0
	gap = ShipMooring.side_gap(ship, g, 1.0, 0.0, 200.0)
	check("タグボート: 離岸で岸壁から引き離す (船幅の 2 倍以上)", res[0] == true and gap > 2.0 * ship.hull_beam,
		"%.0f 秒, 隙間 %.1f m" % [t, gap])
	world.queue_free()


## 自分で呼ぶタグ: 押す・引く・船首を引く、岸のある側には入れない、速いと効かない、画面のタップ
func test_tug_crew() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var ocean := Ocean.new()
	ocean.set_sea_state(0)
	ocean.wind_override = 0.0
	world.add_child(ocean)
	var ship := Ship.new()
	ship.hull_length = 80.0
	ship.hull_beam = 14.0
	ship.hull_depth = 7.0
	ship.hull_freeboard = 4.0
	ship.design_waterline = -2.0
	ship.center_of_mass_y = -2.5
	ship.hull_tris = HullBuilder.build(80.0, 14.0, 7.0, 4.0)
	ship.ocean = ocean
	ship.position = Vector3(0, 1.0, 0)
	world.add_child(ship)
	var g := FakeGround.new()
	g.f = func(_p: Vector3) -> float: return -20.0
	var crew := TugCrew.new()
	crew.ship = ship
	crew.terrain = g
	world.add_child(crew)
	var pad := TugPad.new()
	pad.crew = crew
	root.add_child(pad)
	await steps(120 * 3)
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = pad.spot("pf")
	pad._view_input(e)
	pad.pick("pa")
	pad._pair.button_pressed = true
	pad._set_dir(1)
	pad._set_power(1.0)
	check("タグ: 画面で左舷の 2 隻を呼び、まとめて指示する", crew.count() == 2 and crew.get_tug("pf").power == 1.0 and crew.get_tug("pa").power == 1.0)
	var t := 0
	while t < 120 * 90 and not crew.tugs.all(func(x): return x.state == TugCrew.State.ON):
		await physics_frame
		t += 1
	var p0 := ship.global_position
	var h0: float = ship.info().heading_deg
	var right := ship.global_transform.basis.x
	await steps(120 * 40)
	var moved := (ship.global_position - p0).dot(right)
	var dh := wrapf(ship.info().heading_deg - h0, -180.0, 180.0)
	check("タグ: 左舷から 2 隻で押すと、右へほぼ平行に動く", moved > 3.0 and absf(dh) < 15.0 and absf(ship.info().roll_deg) < 5.0,
		"到着 %.0f 秒, 横 %.1f m, 向き %+.1f°, 傾き %.1f°" % [t / 120.0, moved, dh, ship.info().roll_deg])
	pad._set_dir(-1)
	var v0 := ship.linear_velocity.dot(right)
	await steps(120 * 60)
	check("タグ: 引くに変えると右への動きが止まって左へ", ship.linear_velocity.dot(right) < minf(v0 - 0.1, 0.0), "%.2f → %.2f m/s" % [v0, ship.linear_velocity.dot(right)])
	pad._each(func(k): crew.release(k))
	check("タグ: 放すと力が無くなる", crew.count() == 0 and pad.sel == "")
	check("タグ: 船首に呼べる", crew.call_tug("bow") == "")
	crew.order("bow", 1, 1.0)
	h0 = ship.info().heading_deg
	await steps(120 * 100)
	dh = wrapf(ship.info().heading_deg - h0, -180.0, 180.0)
	check("タグ: 船首を右へ引くと右へ回る", dh > 10.0, "%+.0f°, %s" % [dh, crew.status("bow")])
	# 右舷のすぐ横が岸壁
	var fwd := ship.global_transform
	g.f = func(p: Vector3) -> float: return 3.0 if (fwd.affine_inverse() * p).x > 12.0 else -20.0
	check("タグ: 岸壁のある側には入れない", crew.call_tug("sf") != "" and crew.call_tug("pf") == "")
	check("タグ: 走ると効かなくなる", TugCrew.speed_factor(2.0) == 1.0 and TugCrew.speed_factor(10.0) == 0.0)
	crew.busy = func(): return true
	await steps(2)
	check("タグ: 自動の離着岸が始まると放す", crew.count() == 0 and crew.call_tug("pa") != "")
	pad.queue_free()
	world.queue_free()


## 浮動原点: 原点を移しても緯度経度・波・速さが変わらず、パナマ (東京から 1.4 万 km) でも舵で進む向きが変わる
func test_floating_origin() -> void:
	var lat0 := Geo.origin_lat
	var lon0 := Geo.origin_lon
	var pn := Geo.to_world(9.4, -79.92)
	var ts := Geo.tile_size(12)
	var tn := Geo.tile_at(12, pn)
	var o := Geo.tile_origin(12, posmod(int(tn.x), 4096), int(tn.y))
	check("遠い海: 日付変更線の向こうのタイルも船のそばに置く", pn.x > o.x - 2.0 and pn.x < o.x + ts + 2.0,
		"点 %.0f, タイル %.0f + %.0f" % [pn.x, o.x, ts])
	var w := make_world(2)
	var world: Node3D = w[0]
	var ocean: Ocean = w[1]
	var ship: Ship = w[2]
	# 少し離れた点で原点を移す: 船のそばの波の高さ・緯度経度・速さが同じ
	await steps(10)
	ship.global_position = Vector3(5000.0, ship.global_position.y, -3000.0)
	ship.linear_velocity = Vector3(3, 0, -4)
	var a := ship.global_position
	var probe := a + Vector3(20, 0, 10)
	var ll := Geo.to_latlon(probe)
	var h := ocean.height_at(probe.x, probe.z)
	var sh := Geo.rebase(a)
	world.propagate_call("geo_rebase", [sh])
	var q := sh.v3(probe)
	var h2 := ocean.height_at(q.x, q.z)
	var ll2 := Geo.to_latlon(q)
	check("遠い海: 原点を移しても波・位置・速さが続く", absf(h - h2) < 0.02 and ll.distance_to(ll2) < 2e-5
		and Vector2(ship.global_position.x, ship.global_position.z).length() < 0.01 and ship.linear_velocity.distance_to(Vector3(3, 0, -4)) < 0.01,
		"波 %.3f → %.3f m, 緯度経度のずれ %.6f°" % [h, h2, ll.distance_to(ll2)])
	# パナマへ移って、走りながら舵を切る
	sh = Geo.rebase(Geo.to_world(9.4, -79.92))
	world.propagate_call("geo_rebase", [sh])
	ship.global_position = Vector3(0, 0.2, 0)
	ship.linear_velocity = Vector3(0, 0, -4)
	ship.throttle_cmd = 1.0
	ship.rudder_cmd = 0.6
	await steps(120 * 12)
	var v := ship.linear_velocity
	var course := rad_to_deg(atan2(v.x, -v.z))
	var hdg := rad_to_deg(atan2(-ship.global_transform.basis.z.x, ship.global_transform.basis.z.z))
	var p := ship.global_position
	check("遠い海: パナマでも舵を切ると進む向きが変わる", absf(p.x) > 5.0 and absf(course) > 15.0 and absf(Geo.origin_lon + 79.92) < 0.001,
		"位置 (%.1f, %.1f) m, 進む向き %.0f°, 船首 %.0f°" % [p.x, p.z, course, hdg])
	world.queue_free()
	Geo.origin_lat = lat0
	Geo.origin_lon = lon0
	await steps(2)


## パナマ運河: データ・道順と、閘門 1 つ (ペドロ・ミゲル、湖 26 m → 16.5 m) を船で通る
func test_panama_canal() -> void:
	var lat0 := Geo.origin_lat
	var lon0 := Geo.origin_lon
	var r := SeaRoutes
	Geo.origin_lat = 9.02
	Geo.origin_lon = -79.62
	PanamaCanal.sync()
	var pool := func(lat: float, lon: float) -> int: return PanamaCanal.pool_at(Geo.to_world(lat, lon))
	check("運河: 水面の地図 (湖・ミラフローレス湖・海)", pool.call(9.2, -79.9) == 1 and pool.call(9.005, -79.5995) == 2
		and pool.call(8.95, -79.57) == 0 and pool.call(9.36, -79.92) == 0)
	# 大西洋の入口から太平洋の出口まで
	var a := Geo.to_world(9.42, -79.919)
	var b := Geo.to_world(8.90, -79.53)
	var plan := func(l: float, w: float, t: float) -> Array:
		var lr := LaneRouter.new()
		lr.canal = true
		var from := Vector2(a.x, a.z)
		var to := Vector2(b.x, b.z)
		var p := await lr.plan(r.routes_for(from, to, PanamaCanal.paths_for(l, w, t)), from, to)
		var bad := 0
		var len := 0.0
		var q := from
		for e in p:
			var n := maxi(int(q.distance_to(e) / 50.0), 1)
			for i in n:
				var c := q.lerp(e, float(i) / n)
				if not PanamaCanal.on_channel(c) and PanamaCanal._is_near() and Geo.to_latlon(Vector3(c.x, 0, c.y)).x < 9.41 and Geo.to_latlon(Vector3(c.x, 0, c.y)).x > 8.92:
					bad += 1
					if OS.has_environment("DBG"):
						print(Geo.to_latlon(Vector3(c.x, 0, c.y)))
			len += q.distance_to(e)
			q = e
		return [p.size(), len, bad]
	var o: Array = plan.call(200.0, 25.0, 8.5)
	var nw: Array = plan.call(330.0, 48.0, 13.0)
	check("運河: 入口から出口まで運河の航路だけを通る道になる", o[1] > 70000.0 and o[1] < 100000.0 and o[2] == 0 and nw[1] < 100000.0 and nw[2] == 0,
		"旧閘門 %.1f km 外れ %d, 新閘門 %.1f km 外れ %d" % [o[1] / 1000.0, o[2], nw[1] / 1000.0, nw[2]])
	check("運河: 大きすぎる船は通れない", PanamaCanal.paths_for(420.0, 60.0, 16.0).is_empty())
	# 閘門を下る (待ち時間は短くして)
	PanamaCanal.FILL_TIME = 15.0
	PanamaCanal.GATE_TIME = 5.0
	var hz := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = 60
	var l: PanamaCanal.Lane
	for x in PanamaCanal.lanes:
		if x.id == "pm_w":
			l = x
	var w := make_world(2)
	var world: Node3D = w[0]
	var ship: Ship = w[2]
	var s0 := l.len + 40.0
	var p0 := l.p0 + l.dir * s0 + Vector2(-l.dir.y, l.dir.x) * 5.0
	ship.position = Vector3(p0.x, 0.1, p0.y)
	ship.rotation.y = atan2(l.dir.x, l.dir.y)
	var canal := PanamaCanal.new()
	canal.ocean = w[1]
	canal.get_ship = func(): return ship
	var ground := Node3D.new()
	world.add_child(ground)
	canal.roots = [ground]
	world.add_child(canal)
	await steps(5)
	var d0 := PanamaCanal.datum
	var ymax := 0.0
	var side := 0.0
	var sec := 0
	var crossed := false
	var skipped := false
	while sec < 400 and (sec < 5 or canal.cap != null):
		await steps(60)
		sec += 1
		var st := l.st(Vector2(ship.global_position.x, ship.global_position.z))
		if st.x > 0.0 and st.x < l.len:
			ymax = maxf(ymax, absf(ship.global_position.y))
			side = maxf(side, absf(st.y))
		# 閘室の長い直線は途中を飛ばす (試験の時間を短くするため)
		if not skipped and st.x < l.len - 60.0:
			skipped = true
			var d := l.dir * (l.gs[0] + 60.0 - st.x)
			ship.global_position += Vector3(d.x, 0.0, d.y)
			continue
		# 閉じた扉を通り抜けていないか
		for j in l.gs.size():
			if l.gate[j] < 0.5 and absf(st.x - l.gs[j]) < ship.hull_length * 0.5 - 1.0:
				crossed = true
	check("運河: 閘門を通って 26 m の湖から 16.5 m の湖へ下りる", d0 == 26.0 and PanamaCanal.datum == 16.5 and canal.pool == 2 and canal.cap == null
		and ground.position.y == -16.5, "%d 秒, 水面 %.1f → %.1f m" % [sec, d0, PanamaCanal.datum])
	check("運河: 閘室の中で壁・扉に当たらず、水に浮いたまま", ymax < 1.0 and side < 2.0 and not crossed, "上下 %.2f m, 横 %.2f m" % [ymax, side])
	world.queue_free()
	await steps(2)
	PanamaCanal.FILL_TIME = 150.0
	PanamaCanal.GATE_TIME = 25.0
	Engine.physics_ticks_per_second = hz
	check("運河: 離れると元の海面に戻る", PanamaCanal.datum == 0.0 and not PanamaCanal.near)
	Geo.origin_lat = lat0
	Geo.origin_lon = lon0


## 細い防波堤 (水域の地図にも格子にも入らない幅) を横切らずに、端を回る
func test_route_breakwater() -> void:
	var w := AllWater.new()
	var a3 := Vector3(-1500, 0, -2000)
	var b3 := Vector3(1000, 0, -2000)
	w.add_walls(PackedVector2Array([Geo.tile_at(14, a3), Geo.tile_at(14, b3)]))
	var r := LaneRouter.new()
	r.water = w
	var go := await r.plan([], Vector2(0, 0), Vector2(0, -4000))
	var prev := Vector2.ZERO
	var cross := 0
	for p in go:
		if w.wall_cross(prev, p):
			cross += 1
		prev = p
	check("細い防波堤を横切らずに端を回る", cross == 0 and go.size() > 1 and w.wall_near(Vector2(0, -2010)) and not w.wall_near(Vector2(0, -2100)), "%d 点, 横切り %d" % [go.size(), cross])


## 旋回円の内側にある曲がり角は届かないので通ったことにする (パナマでぐるぐる回った)
func test_autopilot_turn_circle() -> void:
	var a := Autopilot.new()
	var f := Vector3(0, 0, -1)
	var inside: bool = a._inside_turn(f, Vector3.ZERO, Vector3(60, 0, -20), 100.0)
	var ahead: bool = a._inside_turn(f, Vector3.ZERO, Vector3(60, 0, -600), 100.0)
	var wide: bool = a._inside_turn(f, Vector3.ZERO, Vector3(-300, 0, -50), 100.0)
	check("旋回円の内側の角は通ったことにし、外の角はそのまま", inside and not ahead and not wide, "%s %s %s" % [inside, ahead, wide])
	# 曲がり始める位置を決める半径は、乗り物の設定の旋回径に合わせて変わる
	var s := Ship.new()
	var rs: Array[float] = [a._turn_r(s, 100.0)]
	for d in [1.0, 4.0, 10.0]:
		s.turn_diameter = d
		s.turn_result = Vector2(d, 2.0)
		a._r_meas = 900.0  # 前の設定で測った値は捨てる
		rs.append(a._turn_r(s, 100.0))
	check("曲がり始める位置が旋回の設定に合わせて変わる", is_equal_approx(rs[0], 250.0) and rs[1] < 200.0
		and rs[2] > 300.0 and rs[2] < 400.0 and rs[3] >= 550.0 and rs[3] < 700.0, str(rs))
	s.free()
	a.free()


## サイドスラスター: 止まった船の船首を横へ押して回す。速いと効かない。設定で付け外しできる
## 浸水: 1 区画では浮いていて、釣り合いが重さと浮力に合い、修理で戻る。大きな破孔では沈む
func test_flooding() -> void:
	var w := make_world(0)
	var hz := Engine.physics_ticks_per_second
	var s: Ship = w[2]
	var f := s.flooding
	await steps(hz * 15)
	var y0 := s.global_position.y
	check("無傷では区画を作らない", not f.active and f.comps.is_empty())
	f.pumps_on = false
	f.build(s)
	s.apply_blast(s.to_global(f.on_hull(Vector3(2.5, -1.0, -4.6))[0]), 0.05)
	var n0 := f.holes.size()
	check("船首の小さな爆発で穴があく", n0 >= 1 and f.comps.size() == 4, "%d 個, 区画 %d" % [n0, f.comps.size()])
	await steps(hz * 90)
	var bow := s.info()
	var c := f.comps[0]
	check("船首の区画に水が入り、船首が下がって浮いている", f.water_total > 0.3 and bow.pitch_deg < -0.5 and not f.sunk,
		"%.2f m³ / 容量 %.2f, 縦傾斜 %.1f°" % [f.water_total, c.cap, bow.pitch_deg])
	var lift := s.hydro.last_buoyancy.y
	var load := (s.mass + f.water_total * 1025.0) * 9.81
	check("浮力 = 船 + 水の重さ", absf(lift - load) / load < 0.02, "%.0f / %.0f N" % [lift, load])
	check("中の水面が外の水面と同じ高さになる", c.water >= 0.98 * c.cap or absf(s.global_position.y + c.level) < 0.15,
		"%.2f m" % (s.global_position.y + c.level))
	f.pumps_on = true
	s.repair()
	await steps(hz * 12)
	check("修理すると元の喫水に戻る", absf(s.global_position.y - y0) < 0.03 and f.water_total == 0.0, "%.3f → %.3f m" % [y0, s.global_position.y])
	# 片舷に寄った水は船を傾ける (舷側の区画あり)
	f.cfg = {"n": 4, "wings": true}
	f.comps.clear()
	s.apply_shell(s.to_global(Vector3(3.0, -0.9, 0.5)), Vector3.LEFT, 0.1, 0.1)
	await steps(hz * 40)
	check("右舷の区画だけに入った水で右へ傾く", s.info().roll_deg < -1.0, "%.1f°" % s.info().roll_deg)
	s.repair()
	f.cfg = {}
	f.comps.clear()
	await steps(hz * 5)
	# 沈没
	var sank := [false]
	f.sank.connect(func(): sank[0] = true)
	s.throttle_cmd = 0.5
	s.apply_blast(s.to_global(Vector3(-2.0, -1.0, 0.0)), 200.0)
	check("沈むと分かる", f.doomed())
	await steps(hz * 90)
	check("大きな破孔で沈む", sank[0] and s.global_position.y < -3.0 and s.linear_velocity.is_finite(), "高さ %.1f m, 水 %.1f m³" % [s.global_position.y, f.water_total])
	check("機関が止まる", f.engine_dead and s.throttle == 0.0)
	s.throttle_cmd = 0.0
	s.repair()
	await steps(hz * 10)
	check("引き揚げると浮く", absf(s.global_position.y - y0) < 0.05 and absf(s.info().roll_deg) < 2.0)
	# 大きい船ほど軽い接触では破れない
	check("ゆっくり当たっても破れない", ShipFlooding.tear_energy(270.0) > 0.5 * 5.0e7 * 0.5 * 0.5)
	w[0].queue_free()


## 区画ごとの設定: 隔壁の高さ・蓋・長さ
func test_flood_rooms() -> void:
	var hz := Engine.physics_ticks_per_second
	var got: Array = []
	# 同じ穴を、蓋なし (低い隔壁)・高い隔壁・低い所に蓋、の 3 通りで
	for k in 3:
		var w := make_world(0)
		var s: Ship = w[2]
		var f := s.flooding
		var h := 0.95 if k == 1 else 0.3
		s.bulkhead_cfg = {"n": 5, "rooms": range(5).map(func(_i): return {"h": h, "lid": k == 2})}
		f.pumps_on = false
		await steps(hz * 6)
		f.build(s)
		s.apply_blast(s.to_global(f.on_hull(Vector3(2.0, -1.4, 0.0))[0]), 0.2)
		await steps(hz * 40)
		got.append([f.water_total, f.comps.filter(func(c): return c.water > 0.01).size(), f.reserve, f.comps.size(), f.sunk])
		w[0].queue_free()
	check("低い隔壁に蓋が無いと、隣へ次々にあふれる", got[0][1] >= 3 and got[0][0] > 1.5 * got[1][0], str(got[0]))
	check("高い隔壁なら 1 区画で止まる", got[1][1] == 1 and not got[1][4], str(got[1]))
	check("低くても蓋があれば止まり、入る水も少ない", got[2][1] == 1 and got[2][0] < got[1][0] and got[2][3] > 5, str(got[2]))
	check("区切り方を変えても沈むまでの余裕は同じ", absf(got[0][2] - got[2][2]) < 0.01 * got[0][2])
	var b := ShipFlooding.bounds({"cuts": [0.1, 0.5]}, 3, -10.0, 10.0)
	check("区画の長さを変えられる", b.size() == 4 and absf(b[1] + 8.0) < 0.01 and absf(b[2]) < 0.01)


## 8 区画の前の 4 つだけに穴をあける: 船首が沈み、水が隔壁を乗り越えて船尾の方へ順に広がる
func test_flood_overtop() -> void:
	var hz := Engine.physics_ticks_per_second
	var w := make_world(0)
	var s: Ship = w[2]
	var f := s.flooding
	s.bulkhead_cfg = {"n": 8}
	f.pumps_on = false
	await steps(hz * 4)
	f.build(s)
	var l := s.hull_length
	for z: float in [-0.44, -0.31, -0.19, -0.06]:
		f.breach(s, Vector3(0.5 * s.hull_beam, s.design_waterline - 0.3, z * l), 0.08, Vector2(0.05, 0.1), "gash")
	var holed: int = f.comps.filter(func(c): return c.holed).size()
	var first := {}
	var spill := 0.0
	for t in 240:
		await steps(hz)
		for i in f.comps.size():
			if f.comps[i].water > 0.05 and not f.comps[i].holed and not first.has(i):
				first[i] = t
		for k in f.spills():
			spill = maxf(spill, k.flow)
		if f.sunk or first.size() >= 2:
			break
	var order: Array = first.keys()
	order.sort_custom(func(a, b): return first[a] < first[b])
	var sorted := order.duplicate()
	sorted.sort()
	check("船首の浸水が隔壁を乗り越え、船尾へ順に広がる", first.size() >= 2 and order == sorted and spill > 0.0,
		"穴 %d / %d 区画, 広がった秒 %s, 最大 %.3f m³/s, 沈没 %s" % [holed, f.comps.size(), first, spill, f.sunk])
	w[0].queue_free()


func test_traffic_sinking() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var s := TrafficShip.new()
	root.add_child(s)
	s.setup("coaster", rng)
	s.u = 5.0
	s.u_cmd = 5.0
	s.place(null, 0.1, false)
	s.apply_shell(s.to_global(Vector3(0.5 * s.beam, 3.0, 0.0)), Vector3.LEFT, 0.127, 3.0)
	for i in 600:
		s.step(0.1)
		s.place(null, 0.1, false)
	check("他船: 水面より上の砲弾の穴では沈まない", s.damage.water_total() < 1.0 and not s.damage.sinking)
	s.apply_blast(s.to_global(Vector3(0.5 * s.beam, -2.0, -0.35 * s.length)), 300.0)
	var bow_down := false
	for i in 12000:
		s.step(0.1)
		s.place(null, 0.1, false)
		bow_down = bow_down or s.rotation.x < -0.02
		if s.arrived:
			break
	check("他船: 魚雷で船首から沈んで消える", s.arrived and bow_down and s.position.y < -10.0, "高さ %.0f m" % s.position.y)
	s.queue_free()


func test_side_thrusters() -> void:
	var w := make_world(0)
	var hz := Engine.physics_ticks_per_second
	var s: Ship = w[2]
	check("内蔵の船は船首だけに付いている", s.thrusters.units.size() == 1 and s.thrusters.get_unit("bow").size() > 0)
	await steps(hz * 5)
	var h0: float = s.info().heading_deg
	s.thrusters.get_unit("bow").cmd = 1.0
	await steps(hz * 20)
	var dh := wrapf(s.info().heading_deg - h0, -180.0, 180.0)
	check("バウスラスターを右へ: 止まった船が右へ回る", dh > 15.0 and dh < 150.0 and s.speed_knots() < 1.5, "20 秒で %.0f°, %.1f kn" % [dh, s.speed_knots()])
	s.thrusters.get_unit("bow").cmd = 0.0
	s.thruster_cfg = {"bow": true, "stern": true, "bow_kw": 8.0, "stern_kw": 8.0}
	await steps(hz * 30)
	var p0 := s.global_position
	h0 = s.info().heading_deg
	var right := s.global_transform.basis.x
	for u in s.thrusters.units:
		u.cmd = -1.0
	await steps(hz * 15)
	var moved := (s.global_position - p0).dot(right)
	dh = wrapf(s.info().heading_deg - h0, -180.0, 180.0)
	check("船首と船尾を同じ左へ: ほぼ真横に動く", moved < -1.0 and absf(dh) < 20.0, "横 %.1f m, 向き %+.0f°" % [moved, dh])
	check("走ると効かなくなる", SideThrusters.speed_factor(0.0) == 1.0 and SideThrusters.speed_factor(4.0) == 0.0
		and absf(SideThrusters.speed_factor(-1.75) - 0.5) < 0.01)
	s.thruster_cfg = {"bow": false, "stern": false}
	check("設定で外せる", s.thrusters.units.is_empty())
	# モデルの部品の名前から場所を見つける
	var vis := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.name = "Bow_Thruster"
	mi.mesh = BoxMesh.new()
	mi.position = Vector3(0, -0.9, -4.5)
	vis.add_child(mi)
	s.add_child(vis)
	var f := SideThrusters.find_parts(s, vis)
	check("モデルのスラスターの部品を見つける", f.size() == 1 and (f.get("bow", Vector3.ZERO) as Vector3).is_equal_approx(mi.position), str(f))
	# レバー: 右端をタップで全力、真ん中で停止
	s.thruster_cfg = {"bow": true}
	var pad := ThrusterPad.new()
	pad.ship = s
	pad.size = ThrusterPad.SIZE
	root.add_child(pad)
	var got: Array[float] = []
	for x: float in [0.9, 0.5, 0.3]:
		var e := InputEventScreenTouch.new()
		e.pressed = true
		e.position = Vector2(pad.size.x * x, pad.size.y * 0.8)
		pad._gui_input(e)
		got.append(s.thrusters.get_unit("bow").cmd)
	check("レバーの位置が指示になる", got == [1.0, 0.0, -0.5], str(got))
	pad.queue_free()
	w[0].queue_free()
	await process_frame


## レバーや舵輪を持ったまま、別の指でボタンやスライダーを動かせる (本物の入力の道を通す)
func test_multi_touch() -> void:
	check("同時操作の部品が動いている", root.has_node("MultiTouch"))
	var box := Control.new()
	box.size = Vector2(900, 500)
	root.add_child(box)
	var wheel := HelmWheel.new()
	box.add_child(wheel)
	wheel.position = Vector2(500, 150)
	wheel.size = Vector2(240, 300)
	var log: Array[String] = []
	var make := func(nm: String, x: float) -> Button:
		var b := Button.new()
		box.add_child(b)
		b.position = Vector2(x, 20)
		b.size = Vector2(80, 50)
		b.button_down.connect(func(): log.append(nm + "下"))
		b.pressed.connect(func(): log.append(nm + "押"))
		b.button_up.connect(func(): log.append(nm + "上"))
		return b
	var a: Button = make.call("A", 20.0)
	var b: Button = make.call("B", 120.0)
	var t: Button = make.call("T", 220.0)
	t.toggle_mode = true
	var sl := HSlider.new()
	sl.max_value = 100.0
	box.add_child(sl)
	sl.position = Vector2(20, 120)
	sl.size = Vector2(200, 30)
	await process_frame
	var mid := func(c: Control) -> Vector2: return c.position + c.size * 0.5
	var touch := func(i: int, p: Vector2, on: bool):
		var e := InputEventScreenTouch.new()
		e.index = i
		e.position = root.get_final_transform() * p
		e.pressed = on
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await process_frame
	var drag := func(i: int, p: Vector2):
		var e := InputEventScreenDrag.new()
		e.index = i
		e.position = root.get_final_transform() * p
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await process_frame
	# 1 本だけ: 二重に押したことにならない
	await touch.call(0, mid.call(a), true)
	await touch.call(0, mid.call(a), false)
	check("1 本の指では 1 回だけ押される", log == ["A下", "A押", "A上"], str(log))
	log.clear()
	# 舵輪を持ったまま A を押し続け、さらに B を押す。その間も舵輪は回る
	var c := wheel.position + wheel._wheel_center()
	var r := wheel._wheel_radius() * 0.7
	await touch.call(0, c + Vector2(0, -r), true)
	await touch.call(1, mid.call(a), true)
	await touch.call(2, mid.call(b), true)
	await drag.call(0, c + Vector2(r, 0))
	check("ボタンを 2 つ押したまま舵輪が回る", absf(wheel.wheel_deg - 90.0) < 1.0 and log == ["A下", "B下"], "%.0f° %s" % [wheel.wheel_deg, log])
	await touch.call(2, mid.call(b), false)
	await touch.call(1, mid.call(a), false)
	check("離した順に上がる", log == ["A下", "B下", "B押", "B上", "A押", "A上"], str(log))
	log.clear()
	await touch.call(1, mid.call(t), true)
	await touch.call(1, mid.call(t), false)
	check("切り替えのボタンも 2 本目の指で変わる", t.button_pressed and log == ["T下", "T押", "T上"], str(log))
	log.clear()
	await touch.call(1, mid.call(a), true)
	await drag.call(1, Vector2(400, 300))
	await touch.call(1, Vector2(400, 300), false)
	check("外へ滑らせて離すと取り消し", log == ["A下", "A上"], str(log))
	log.clear()
	await touch.call(1, mid.call(a), true)
	a.hide()
	await touch.call(1, mid.call(a), false)
	a.show()
	check("押している間に隠れても、離したことになる", log == ["A下", "A上"], str(log))
	await touch.call(1, mid.call(sl), true)
	var v0 := sl.value
	await drag.call(1, sl.position + Vector2(200, 15))
	await touch.call(1, sl.position + Vector2(200, 15), false)
	check("スライダーも 2 本目の指で動く", absf(v0 - 50.0) < 2.0 and sl.value == 100.0, "%.0f → %.0f" % [v0, sl.value])
	await touch.call(0, c + Vector2(r, 0), false)
	log.clear()
	# 逆の順: ボタンを押し続けたまま、舵輪と別のボタン
	await touch.call(0, mid.call(a), true)
	await touch.call(1, c + Vector2(r, 0), true)
	await drag.call(1, c + Vector2(0, r))
	await touch.call(2, mid.call(b), true)
	await touch.call(2, mid.call(b), false)
	check("ボタンが先でも、舵輪と別のボタンが動く", absf(wheel.wheel_deg - 180.0) < 1.0 and log == ["A下", "B下", "B押", "B上"], "%.0f° %s" % [wheel.wheel_deg, log])
	# 1 本目を離して押し直す間も、残りの指はそのまま
	await touch.call(0, mid.call(a), false)
	log.clear()
	await touch.call(0, mid.call(b), true)
	await touch.call(0, mid.call(b), false)
	check("押し直しても 1 回だけ", log == ["B下", "B押", "B上"], str(log))
	await touch.call(1, c + Vector2(0, r), false)
	box.queue_free()
	await process_frame


## スクリューを 1 軸ずつ: 左右逆でその場回頭、後進できない軸、数を変えても同じ速さ、テレグラフでまとめに戻る
func test_screws() -> void:
	var w := make_world(0)
	var hz := Engine.physics_ticks_per_second
	var s: Ship = w[2]
	await steps(hz * 3)
	check("内蔵の船は 1 軸", s.screws.units.size() == 1 and s.screws.can_astern())
	var v1 := s.maneuver.steady_speed(s.max_rps)
	s.screw_cfg = {"n": 2.0, "split": true}
	var v2 := s.maneuver.steady_speed(s.max_rps)
	check("2 軸にしても最高速力は同じ", s.screws.units.size() == 2 and absf(v2 / v1 - 1.0) < 0.02, "%.2f → %.2f m/s" % [v1, v2])
	var h0: float = s.info().heading_deg
	var p0 := s.global_position
	s.screws.set_cmd(0, 0.3)
	s.screws.set_cmd(1, -0.5)
	await steps(hz * 15)
	var dh := wrapf(s.info().heading_deg - h0, -180.0, 180.0)
	var d := s.global_position.distance_to(p0)
	check("左を前進・右を後進: ほぼその場で右へ回る", dh > 20.0 and d < 1.5 * s.hull_length, "15 秒で %.0f°, %.1f m 移動" % [dh, d])
	# テレグラフで指令すると、またまとめて動く
	var tg := Telegraph.new()
	tg.ship = s
	tg.size = Vector2(196, 216)
	root.add_child(tg)
	tg.set_order(2)
	await steps(hz * 6)
	check("テレグラフの指令で全部の軸が一緒に戻る", not s.screws.is_split_now()
		and absf(s.screws.units[0].out - 0.6) < 0.01 and absf(s.screws.units[1].out - 0.6) < 0.01, str(s.screws.units.map(func(u): return u.out)))
	# 後進できない軸
	s.screw_cfg = {"n": 3.0, "no_astern": [false, true, false]}
	tg.set_order(-3)
	await steps(hz * 9)
	check("後進できない軸は止まるだけ", s.screws.units.map(func(u): return snappedf(u.out, 0.01)) == [-0.5, 0.0, -0.5]
		and s.info().thrust_kN < 0.0)
	s.screw_cfg = {"no_astern": [true]}
	check("全部の軸が後進できない船", not s.screws.can_astern())
	tg.queue_free()
	# モデルの位置: 前後に並ぶ 2 個は 1 軸、左舷から並ぶ
	var sc := ShipScrews.new()
	sc.setup({}, PackedVector3Array([Vector3(3, -2, 40), Vector3(-3, -2, 40), Vector3(0, -2, 44), Vector3(0, -2, 45)]), Vector3.ZERO, 3.0, 20.0)
	check("モデルのスクリューを軸にまとめる", sc.units.map(func(u): return [u.pos.x, u.count]) == [[-3.0, 1], [0.0, 2], [3.0, 1]] and sc.total == 4)
	# レバー: 1 番上 = 全速前進、下 = 全速後進、見出し = まとめる
	s.screw_cfg = {"n": 2.0, "split": true, "no_astern": [true, false]}
	var pad := ScrewPad.new()
	pad.ship = s
	pad.size = Vector2(700, ScrewPad.HEIGHT)
	root.add_child(pad)
	var got: Array = []
	for q in [[0, 0.0], [0, 1.0], [1, 1.0], [1, 0.5]]:
		var t := pad._track(q[0])
		var e := InputEventScreenTouch.new()
		e.pressed = true
		e.position = Vector2(t.get_center().x, lerpf(t.position.y, t.end.y, q[1]))
		pad._gui_input(e)
		got.append(s.screws.units[q[0]].cmd)
	check("レバーの段が軸の指示になる", got == [1.0, 0.0, -0.5, 0.0], str(got))
	var e2 := InputEventScreenTouch.new()
	e2.pressed = true
	e2.position = pad.box().position + Vector2(20, 8)
	pad._gui_input(e2)
	check("「まとめる」で戻る", not s.screws.is_split_now())
	pad.queue_free()
	w[0].queue_free()
	await process_frame


## 途中で手動にした自動航行は、目的地を覚えていて再開でき、着いたら消える
func test_autopilot_resume() -> void:
	var a := Autopilot.new()
	check("初めは再開するものが無い", not a.can_resume())
	a.resume_target = Vector3(100, 0, -500)
	a.mode = Autopilot.Mode.OFF
	var ok := a.can_resume()
	a.mode = Autopilot.Mode.NAV
	check("手動にしたあと再開できる (航行中は出さない)", ok and not a.can_resume())
	Geo.save_last(0, {"lat": 35.1, "lon": 139.7, "yaw": 1.0, "dest_lat": 35.2, "dest_lon": 139.8})
	var cf := ConfigFile.new()
	cf.load(Geo.LAST_PATH)
	var back: float = cf.get_value("last", "dest_lon", 0.0)
	Geo.clear_last()
	check("閉じる直前の位置と目的地を覚える", is_equal_approx(back, 139.8) and not FileAccess.file_exists(Geo.LAST_PATH))


## 大きな船は回るのに場所が要る: 横に抜ける向きがまっすぐ見て空いていても、旋回半径で回る道が陸にかかればだめ
func test_autopilot_turn_room() -> void:
	var a := Autopilot.new()
	a.terrain = FakeLand.new()
	var small: bool = a._clear_turn(Vector3.ZERO, 0.0, 90.0, 100.0, 6000.0, 3.0, 10.0)
	var big: bool = a._clear_turn(Vector3.ZERO, 0.0, 90.0, 5000.0, 6000.0, 3.0, 40.0)
	var ray: bool = a._clear(Vector3.ZERO, 90.0, 6000.0, 3.0)
	check("大きな船は旋回半径で回る道で陸を見る (小さな船・まっすぐは抜けられる)", small and ray and not big, "%s %s %s" % [small, ray, big])


## 埠頭の上 (陸) を選ぶとその岸壁の前の水へ。右舷付け・左舷付けを選ぶと、その舷が岸壁を向く向きで着ける
func test_autopilot_berth_side() -> void:
	var a := Autopilot.new()
	a.terrain = FakeLand.new()
	var sh := Ship.new()
	root.add_child(sh)
	sh.global_position = Vector3(-2000.0, 0.0, -3000.0)
	var w := a._water_near(Vector3(0.0, 0.0, -4100.0))
	var got := []
	for side in [1, -1, 0]:
		a.berth_side = side
		a.target = w
		a._find_berth(sh)
		# 右舷の向き = 船首の向き (x, z) を右へ 90°
		var stbd := Vector2(-a._berth_dir.y, a._berth_dir.x)
		got.append(stbd.dot(a._quay_n))
	sh.queue_free()
	var ok: bool = w.z > -4000.0 and w.z < -3900.0 and got[0] > 0.99 and got[1] < -0.99 and absf(got[2]) > 0.99
	check("埠頭の上を選ぶと岸壁の前へ、右舷付け・左舷付けを選ぶとその舷を岸壁に向ける", ok, "%s %s" % [w, got])


## 大洋の道: 運河は船の大きさ、北極海は海氷で選ぶ。スエズ運河は地形に水路を描く
func test_global_route() -> void:
	var tokyo := Vector2(35.4, 139.8)
	var rot := Vector2(51.95, 4.0)
	var m0 := SeaIce.mode
	SeaIce.mode = 0
	var small := GlobalRoute.choose(tokyo, rot, 200.0, 30.0, 10.0, 30.0)
	var big := GlobalRoute.choose(tokyo, rot, 400.0, 80.0, 22.0, 30.0)
	var summer := GlobalRoute.choose(tokyo, rot, 200.0, 30.0, 10.0, 250.0)
	var ny := GlobalRoute.choose(tokyo, Vector2(40.6, -74.0), 200.0, 30.0, 10.0, 30.0)
	var ny_big := GlobalRoute.choose(tokyo, Vector2(40.6, -74.0), 400.0, 60.0, 16.0, 30.0)
	SeaIce.mode = m0
	check("大洋の道: 東京→ロッテルダムは冬はスエズ運河、大きすぎる船は喜望峰回り、夏は北極海",
		small.via == [GlobalRoute.Pass.SUEZ] and big.via == [GlobalRoute.Pass.CAPE] and summer.via == [GlobalRoute.Pass.ARCTIC]
		and small.reason.contains("海氷") and big.reason.contains("スエズ"), "%s / %s / %s" % [small.reason, big.reason, summer.reason])
	check("大洋の道: 東京→ニューヨークはパナマ運河、入れない船は別の道", ny.via == [GlobalRoute.Pass.PANAMA] and not GlobalRoute.Pass.PANAMA in ny_big.via,
		"%s / %s" % [ny.reason, ny_big.reason])
	# スエズ運河: イスマイリアの北の運河の上のタイル (z14) に水路の水、離れたタイルには無い
	var t := Vector2i(int((32.331 + 180.0) / 360.0 * 16384.0), int((1.0 - asinh(tan(deg_to_rad(30.75))) / PI) / 2.0 * 16384.0))
	var mk := SuezCanal.tile_mask(14, t.x, t.y)
	var n := 0
	for v in mk:
		n += v
	Geo.origin_lat = 30.75
	Geo.origin_lon = 32.3
	Geo.epoch += 1
	SuezCanal._load()
	var cm: Vector2 = SuezCanal._main[50]
	var c3 := Geo.to_world(cm.x, cm.y)
	var on := SuezCanal.on_channel(Vector2(c3.x, c3.z))
	var off := SuezCanal.on_channel(Vector2(c3.x - 5000.0, c3.z))
	Geo.origin_lat = 35.40
	Geo.origin_lon = 139.76
	Geo.epoch += 1
	check("スエズ運河: 中心線のまわりを水路にする", n > 500 and SuezCanal.tile_mask(14, t.x + 40, t.y).is_empty() and on and not off, "%d 画素, 上 %s, 5 km 西 %s" % [n, on, off])


## 前進なのに岸に引っかかって行き足が付かないと、後進で切り返し、終わったら道を引き直して前進に戻る。
## 他船を待って止まっているときは切り返さない
func test_autopilot_unjam() -> void:
	var a := Autopilot.new()
	var o := 2
	var t := 0.0
	while o > 0 and t < 30.0:
		o = a._unjam(2, 0.0, 100.0, 0.1)
		t += 0.1
	var back_at := t
	var n := 0
	while o < 0 and n < 400:
		o = a._unjam(2, -1.0, 100.0, 0.1)
		n += 1
	var replan := a._land_t <= 0.0 and o == 2
	var m := Autopilot.new()
	m._stuck = true
	var moving := 1
	for i in 300:
		moving = mini(moving, m._unjam(1, 3.0, 100.0, 0.1))
	check("前が塞がっていても行き足がある (3 ノット) うちは後進しない", moving == 1, str(moving))
	var b := Autopilot.new()
	b.avoider.active = true
	var held := 2
	for i in 300:
		held = b._unjam(2, 0.0, 100.0, 0.1)
	check("引っかかったら後進で切り返し、道を引き直して前進に戻る (他船待ちでは切り返さない)",
		back_at > 9.0 and back_at < 20.0 and n > 50 and replan and held == 2, "%.1f s で後進, %d 歩, 戻り %d, 他船待ち %d" % [back_at, n, o, held])


class FakeBend extends WaterMap:
	## 幅 200 m の川が直角に曲がる: x -100〜100 を南北に (z -3000〜500)、z -3000〜-2800 を東へ x 3000 まで
	func water_at(q: Vector2) -> int:
		if absf(q.x) < 100.0 and q.y > -3000.0 and q.y < 500.0:
			return 1
		if q.y > -3000.0 and q.y < -2800.0 and q.x > -100.0 and q.x < 3000.0:
			return 1
		return 0


## 曲がった川では、曲がり角の内側の岸に寄らず、川の真ん中あたりを通る
func test_route_river_center() -> void:
	var w := FakeBend.new()
	var r := LaneRouter.new()
	r.water = w
	var a := Vector2(-60, 0)
	var go := await r.plan([], a, Vector2(2500, -2900))
	var worst := INF
	var p := a
	for b in go:
		var n := ceili(p.distance_to(b) / 10.0)
		for i in n:
			var q := p.lerp(b, float(i) / n)
			if q.y < -300.0 and q.x < 2200.0:
				var bank := INF
				for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
					var k := 0.0
					while k < 200.0 and w.water_at(q + d * k) == 1:
						k += 5.0
					bank = minf(bank, k)
				worst = minf(worst, bank)
		p = b
	check("曲がった川では岸に寄らず真ん中あたりを通る", go.size() > 1 and worst >= 55.0, "%d 点, 岸まで最小 %.0f m" % [go.size(), worst])


class FakeGate extends FakeBend:
	## FakeBend の川の北の端の近くから、幅 12 m の斜めの水路 (水門) が東の別の川 (x 600〜900) へ抜ける
	func water_at(q: Vector2) -> int:
		if super.water_at(q) == 1 or (q.x > 600.0 and q.x < 900.0 and q.y > -3000.0 and q.y < 500.0):
			return 1
		var t := (q.x - 100.0) / 500.0
		return 1 if t > -0.1 and t < 1.1 and absf(q.y - (-200.0 - 300.0 * t)) < 8.0 else 0


## 近くの川へ細い水門で抜けられるなら、何 km も回らずそこを通る (小さな船だけ)
func test_route_narrow_gate() -> void:
	var r := LaneRouter.new()
	r.water = FakeGate.new()
	r.draft = 2.0
	var go := await r.plan([], Vector2(0, -100), Vector2(750, -600))
	var len := LaneRouter._length(Vector2(0, -100), go)
	r.draft = 9.0
	var big := await r.plan([], Vector2(0, -100), Vector2(750, -600))
	check("近くの川へ細い水門で抜ける (大きな船は回る)", go.size() > 1 and len < 2000.0 and LaneRouter._length(Vector2(0, -100), big) > 4000.0,
		"小さな船 %.0f m, 大きな船 %.0f m" % [len, LaneRouter._length(Vector2(0, -100), big)])


class FakeRivers extends WaterMap:
	## 南北の川 2 本 (x = -1000 と 1000、幅 200 m) が 7 km 南の海につながる。ほかは陸。
	## 加えて x 3000〜3400, z -400〜0 に、まわりを陸に囲まれた池
	func water_at(q: Vector2) -> int:
		if q.y > 7000.0:
			return 1
		if q.y >= -300.0 and (absf(q.x + 1000.0) < 100.0 or absf(q.x - 1000.0) < 100.0):
			return 1
		if q.x > 3000.0 and q.x < 3400.0 and q.y > -400.0 and q.y < 0.0:
			return 1
		return 0


## 川を下って海を回り、別の川を上る (荒川 → 江戸川)。区間のまわりだけでは道が無いので探す範囲を広げる。
## 囲まれた池の中へは、範囲全部を探す前に「行けない」と分かる
func test_route_river_to_river() -> void:
	var r := LaneRouter.new()
	r.water = FakeRivers.new()
	var go := await r.plan([], Vector2(-1000, 0), Vector2(1000, 0))
	var deep := 0.0
	var ok := go.size() > 2
	var a := Vector2(-1000, 0)
	for b in go:
		deep = maxf(deep, b.y)
		ok = ok and r._clear(a, b, 20.0)
		a = b
	var t0 := Time.get_ticks_msec()
	var pond := r.detour(Vector2(-1000, 0), Vector2(3200, -200))
	var ms := Time.get_ticks_msec() - t0
	check("川を下って海を回り別の川を上る、囲まれた池はすぐ諦める", ok and deep > 7000.0 and pond.size() == 1 and ms < 1500,
		"%d 点, 南へ %.0f m, 池 %d 点 %d ms" % [go.size(), deep, pond.size(), ms])


## 気象レーダー: 雨雲が正しい方位・距離に映り、強い雨の向こうは弱まり、雲の頂より上は映らない
func test_weather_radar() -> void:
	var f := RainField.new(5)
	f.update(0.0, Vector2.ZERO, Vector3.ZERO)
	check("晴れなら雨雲なし", f.rate_at(Vector2(9000, 0)) == 0.0 and f.minutes_to_rain(Vector2.ZERO, Vector2.ZERO) == -1)
	# 東 15 km に強い雨、その奥 30 km にも同じ強さの雨
	for x in [15000.0, 30000.0]:
		var c := f._spawn(Vector2(x, 0.0), false, 60.0, 60.0)
		c.ra = 3000.0
		c.rb = 3000.0
		c.top = 10000.0
		c.w = 1.0
		c.age = c.life * 0.5
		RainField._strength(c)
	f._noise.frequency = 0.0
	var r := WeatherRadar.new()
	r.field = f
	r.set_range(2)
	var gate := func(d: float) -> int: return int(d / r.range_m() * WeatherRadar.GATES)
	var east := WeatherRadar.RAYS / 4
	for i in 200:
		r.advance(0.03, Vector3.ZERO, 0.0)
	var near := r.dbz_at(east, gate.call(15000.0))
	var far := r.dbz_at(east, gate.call(30000.0))
	check("気象レーダー: 東の雨雲が東に映り、奥の雨雲は減衰で弱い", near > 40.0 and far > 5.0 and far < near - 5.0
		and r.dbz_at(east * 3, gate.call(15000.0)) == 0.0, "手前 %.0f, 奥 %.0f dBZ" % [near, far])
	r.scan_ray(east, Vector3(0, 12000, 0))
	var above := r.dbz_at(east, gate.call(15000.0))
	r.tilt_deg = -30.0
	r.scan_ray(east, Vector3(0, 12000, 0))
	check("飛行機: 雲の頂より上を水平に見ると映らず、下へ傾けると映る", above == 0.0 and r.dbz_at(east, gate.call(15000.0)) > 40.0)
	# 前方だけの走査: 北向き ±60° では南を調べない
	r.tilt_deg = 0.0
	r.sector_deg = 60.0
	r.refresh()
	var ok := true
	for i in 400:
		r.advance(0.03, Vector3(15000, 0, -8000), PI)
		ok = ok and absf(angle_difference(PI, r.sweep)) < deg_to_rad(61.0)
	check("飛行機: 前方 ±60° だけを往復する", ok and r.dbz_at(WeatherRadar.RAYS / 2, gate.call(8000.0)) > 40.0 and r.dbz_at(east, gate.call(15000.0)) == 0.0)
	f.motion = Vector2(-10.0, 0.0)
	var m := f.minutes_to_rain(Vector2.ZERO, Vector2.ZERO)
	check("近づく雨雲の到着が分かる", m >= 10 and m <= 20, "%d 分" % m)
	var before := f.rate_at(Vector2(16000, 500))
	var sh := Geo.Shift.new()
	sh.cx = 5000.0
	sh.cz = -3000.0
	f.geo_rebase(sh)
	check("原点が移っても雨雲は同じ所", absf(f.rate_at(sh.v2(Vector2(16000, 500))) - before) < 0.01 * before)
	var g := RainField.new(8)
	g.set_kind(3)
	g.update(0.0, Vector2.ZERO, Vector3(8, 0, 0))
	var t0 := Time.get_ticks_usec()
	for i in 60:
		g.sample_line(Vector2.ZERO, Vector2.from_angle(i), 1500.0, 100)
	check("雨を選ぶと自分の所で降る", g.rate_at(Vector2.ZERO) > 1.0, "%.1f mm/h, 1 方位 %d μs" % [g.rate_at(Vector2.ZERO), (Time.get_ticks_usec() - t0) / 60])
	g.set_kind(0)
	for i in 1200:
		g.update(0.5, Vector2.ZERO, Vector3(8, 0, 0))
	check("晴れに変えると雨雲が消える", g.cells.is_empty() and g.rate_at(Vector2.ZERO) < 0.1)
	# 雲の上では雨が見えず聞こえない。下りるとまた降る。積乱雲の中では降ったまま
	var w := Weather.new()
	w.sky = SkyTime.new()
	w.ocean = Ocean.new()
	root.add_child(w.sky)
	root.add_child(w.ocean)
	root.add_child(w)
	w.set_process(false)
	w.set_preset(3, false)
	var eye := Node3D.new()
	root.add_child(eye)
	w.get_viewer = func(): return eye
	var here := func(h: float, storm: float) -> float:
		eye.position.y = h
		w.sky.altitude = h
		w.sky.storm = storm
		for i in 40:
			w._update_local_rain(0.5)
		w._update_rain()
		return w.rain_here
	var low: float = here.call(500.0, 0.0)
	var low_seen := w._rain_mesh.visible
	var up: float = here.call(3000.0, 0.0)
	check("雲の上では雨が見えず、音もしない", low > 0.1 and low_seen and up == 0.0 and w.rain > 0.1 and not w._rain_mesh.visible, "%.2f / %.2f" % [low, up])
	check("積乱雲の中では降ったまま", here.call(3000.0, 1.0) > 0.1)
	check("雲の下へ戻ると、また降る", here.call(500.0, 0.0) > 0.1)
	for n: Node in [w, w.sky, w.ocean, eye]:
		n.queue_free()


## 過去の天気: 圧縮の復号、索引の検索、格子の補間、日付と月
func test_history_weather() -> void:
	# 「abcd」のあと 4 文字前から 12 文字くり返し、最後に「xyzzy」
	var z := PackedByteArray([0x48]) + "abcd".to_ascii_buffer() + PackedByteArray([4, 0, 0x50]) + "xyzzy".to_ascii_buffer()
	check("LZ4 を戻せる", WxCodec.lz4(z, 0, z.size(), 21).get_string_from_ascii() == "abcdabcdabcdabcdxyzzy")
	check("LZ4: 壊れたデータは空", WxCodec.lz4(z.slice(0, 9), 0, 9, 21).is_empty())
	# 索引: 区切り 3 つの節
	var n := "TREE".to_ascii_buffer()
	n.resize(24 + 48 * 3 + 40)
	n[4] = 1
	n.encode_u16(6, 3)
	for i in 3:
		n.encode_u32(24 + i * 48, 1000 + i)
		n.encode_u64(24 + i * 48 + 24, 64 * i)
		n.encode_u64(24 + i * 48 + 40, 5000 * (i + 1))
	var hit := WxCodec.hdf_node(n, Vector3i(0, 0, 64))
	check("HDF5 の索引から区切りを探せる", hit.get("addr") == 10000 and hit.get("size") == 1001 and WxCodec.hdf_node(n, Vector3i(0, 32, 0)).is_empty())
	var f := WxFrame.new()
	f.lat0 = 36.0
	f.lon0 = 179.5
	f.nlat = 3
	f.nlon = 4
	f.data[0] = PackedFloat32Array([0, 1, 2, 3, 10, 11, 12, 13, 20, 21, 22, 23])
	check("格子の補間 (日付変更線をまたぐ)", absf(f.at(0, 35.875, -179.875) - 7.5) < 1e-4, "%.3f" % f.at(0, 35.875, -179.875))
	var t := float(Time.get_unix_time_from_datetime_dict({year = 1912, month = 4, day = 15, hour = 3}))
	var d := Time.get_datetime_dict_from_unix_time(int(t))
	check("1970 年より前の日付", d.year == 1912 and d.month == 4 and d.day == 15 and d.hour == 3 and WxArchive.year_of(-4197000000.0) == 1837)
	var tj := t / 86400.0 + 2440587.5
	check("タイタニック号の夜は新月に近い", absf(wrapf(Astro.moon_ecliptic(tj).x - Astro.sun_longitude(tj), -180.0, 180.0)) < 40.0)
	var a := WxArchive.new()
	a.begin(t)
	check("1912 年は 20 世紀再解析、3 時間ごと", a.kind == WxArchive.Kind.CR20 and a.step() == 10800.0)
	a.begin(float(Time.get_unix_time_from_datetime_dict({year = 1750, month = 2, day = 3})))
	check("記録の無い年は同じ月日の別の年で補う", a.kind == WxArchive.Kind.STANDIN and a.standin_year >= 1940 and a.label().begins_with("推定"))
	a.free()
	var g := WxFrame.new()
	g.lat0 = Geo.origin_lat + 2.0
	g.lon0 = Geo.origin_lon - 2.0
	g.dlat = -2.0
	g.dlon = 2.0
	g.nlat = 3
	g.nlon = 3
	g.data[0] = PackedFloat32Array([0, 0, 0, 0, 0, 20, 0, 0, 20])
	var r := HistoryRain.new(3)
	r.a = g
	r.b = g
	r.update(0.0, Vector2.ZERO, Vector3.ZERO)
	var east := 0.0
	var west := 0.0
	for x in r.sample_line(Vector2.ZERO, Vector2.RIGHT, 1500.0, 100):
		east += x
	for x in r.sample_line(Vector2.ZERO, Vector2.LEFT, 1500.0, 100):
		west += x
	check("記録の雨が東にあれば東で降る", east > 100.0 and west == 0.0, "東の合計 %.0f" % east)


## 弾道: 実物の砲の射程に近いこと、射表どおりに撃つと狙った所に落ちること
func test_ballistics() -> void:
	for c in [[460.0, 780.0, 42.0], [356.0, 775.0, 36.0], [203.0, 835.0, 29.4], [155.0, 920.0, 27.4], [127.0, 725.0, 14.6]]:
		var r := Ballistics.max_range(Ballistics.table(c[0], c[1], 45.0)) / 1000.0
		check("%d mm 砲の射程" % int(c[0]), absf(r - c[2]) < 0.08 * c[2], "%.1f km (実物 約 %.1f km)" % [r, c[2]])
	var tb := Ballistics.table(203.0, 835.0)
	var k := Ballistics.drag_k(203.0)
	var worst := 0.0
	for r in [3000.0, 12000.0, 25000.0]:
		var s := Ballistics.solve(tb, r, -15.0)
		var p := Vector3(0, 15, 0)
		var v := Vector3(cos(s.x), sin(s.x), 0) * 835.0
		while p.y > 0.0:
			var n := Ballistics.step(p, v, k, 0.05)
			var q: Vector3 = n[0]
			if q.y <= 0.0:
				p = p.lerp(q, p.y / (p.y - q.y))
				break
			p = q
			v = n[1]
		worst = maxf(worst, absf(p.x - r) / r)
	check("射表で狙った距離に落ちる", worst < 0.006, "ずれ %.2f%%" % (worst * 100.0))


static func _box_node(nm: String, size: Vector3, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	var bm := BoxMesh.new()
	bm.size = size
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	mi.mesh = am
	mi.position = at
	return mi


## 砲塔の付いた船のモデル (船首 = -Z)。z に 1 番 (前向き)・2 番 (後ろ向き) の主砲
func _gun_ship_model() -> Node3D:
	var root3 := Node3D.new()
	root3.add_child(_box_node("船体", Vector3(16, 10, 160), Vector3(0, 0, 0)))
	root3.add_child(_box_node("艦橋", Vector3(8, 16, 14), Vector3(0, 13, 0)))
	for d in [["1番主砲", -45.0, 0.0], ["2番主砲", 45.0, PI]]:
		var g := Node3D.new()
		g.name = d[0]
		g.position = Vector3(0, 5, d[1])
		g.rotation.y = d[2]
		root3.add_child(g)
		var t := Node3D.new()
		t.name = "砲塔"
		g.add_child(t)
		t.add_child(_box_node("箱", Vector3(6, 3, 8), Vector3(0, 1.5, 0)))
		for i in 2:
			var b := Node3D.new()
			b.name = "%d番砲" % (i + 1)
			b.position = Vector3(-1.0 + 2.0 * i, 2.0, -4.0)
			b.rotation.x = -PI * 0.5   # Y 軸が前を向く
			t.add_child(b)
			b.add_child(_box_node("筒", Vector3(0.5, 9, 0.5), Vector3(0, 4.5, 0)))
	var tube := Node3D.new()
	tube.name = "魚雷発射管砲塔"
	root3.add_child(tube)
	var rf := Node3D.new()
	rf.name = "測距儀"
	rf.position = Vector3(0, 22, 0)
	root3.add_child(rf)
	return root3


## 舷側・艦底の砲塔 (「砲塔」の Y 軸が横・下向き) は、その軸で回る。砲身と平行な軸なら真上のまま
## 境界面の航跡: 止まると後ろから消え、後進へ移っても折り畳まれない
func test_field_wake() -> void:
	var b := RocketBuilder.build("cruiser")
	var a := GravityShip.new(b[1])
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(b[0])
	a.lit = true
	a.splashed = false
	a.height_now = 500.0
	var g := a._gfx
	# v [m/s] で t 秒。面が折り返していた (船尾から離れる向きに並んでいない) コマの数を返す
	var fly := func(v: float, t: float) -> int:
		var bad := 0
		a.linear_velocity = Vector3(0, 0, -v)
		for i in roundi(t * 60.0):
			a.global_position.z -= v / 60.0
			a.reset_physics_interpolation()
			g.update(1.0 / 60.0, a)
			var p = g._wmat.get_shader_parameter("u_path")
			if g._wake.visible and p:
				for j in g.PATH_N - 1:
					if (p[j + 1].z - p[j].z) * g._way < 0.0:
						bad += 1
						break
		return bad
	var w := func(i: int) -> float: return g._wmat.get_shader_parameter("u_path")[i].w
	var glow := func() -> float: return g._light._lamps.reduce(func(v, l): return v + (l[0].light_energy if l[0].visible else 0.0), 0.0)
	a.out_k = 1.0
	fly.call(0.0, 0.1)
	var full: float = glow.call()
	a.out_k = 0.0
	fly.call(0.0, 0.1)
	check("重力場機関の炎が船体を照らし、止めると消える", full > 1.0 and glow.call() == 0.0, "%.1f" % full)
	fly.call(120.0, 20.0)
	check("走ると航跡が端まで伸びる", w.call(1) > 0.9 and w.call(20) > 0.9, "%.2f %.2f" % [w.call(1), w.call(20)])
	fly.call(0.0, 0.3)
	check("止まっても、船体のまわりの波はぷつりと切れない", w.call(0) > 0.6 and w.call(0) < 0.95, "%.2f" % w.call(0))
	fly.call(0.0, 4.2)
	check("止まると、薄れながら後ろの方から消える", w.call(3) > 0.3 and w.call(3) < 0.6 and w.call(15) < 0.01, "%.2f %.2f" % [w.call(3), w.call(15)])
	fly.call(120.0, 0.5)
	check("また走り出しても、薄れた航跡は濃く戻らない", w.call(4) < 0.6, "%.2f" % w.call(4))
	fly.call(0.0, 10.0)
	check("止まって 10 秒で全部消える", not g._wake.visible)
	# 内空航行 (光より速い) から、いきなり止まったとき
	a.inner = true
	a.ship_v = 1.0e7
	fly.call(0.0, 2.0)
	check("内空航行の航跡", g._wake.visible and w.call(15) > 0.9)
	a.ship_v = 0.0
	fly.call(0.0, 10.0)
	check("内空航行で止まっても、10 秒で全部消える", not g._wake.visible)
	a.inner = false
	fly.call(120.0, 20.0)
	var bad := 0
	for v: float in [60.0, 20.0, 5.0, 0.0, -5.0, -20.0, -60.0]:
		bad += fly.call(v, 1.0)
	bad += fly.call(-60.0, 15.0)
	check("前進から後進へ移っても折り畳まれない", bad == 0, "%d コマ" % bad)
	check("後進の航跡は船首の先へ伸びる", g._way < 0.0 and g._wake.visible and w.call(4) > 0.9)
	# 上昇・下降: 航跡は境界面ごと上下し、船尾で折れない
	fly.call(0.0, 30.0)
	fly.call(60.0, 20.0)
	var most := 0.0
	for vy: float in [300.0, -300.0]:
		a.linear_velocity = Vector3(40.0, vy, -60.0)
		for i in 300:
			a.global_position += a.linear_velocity / 60.0
			a.reset_physics_interpolation()
			g.update(1.0 / 60.0, a)
			var p = g._wmat.get_shader_parameter("u_path")
			for j in g.PATH_N - 1:
				var d := Vector3(p[j + 1].x - p[j].x, p[j + 1].y - p[j].y, p[j + 1].z - p[j].z)
				most = maxf(most, d.angle_to(Vector3.BACK))
	check("上昇・下降や横滑りで、航跡が折れない", g._wake.visible and most < 0.35, "%.1f°" % rad_to_deg(most))
	a.free()


## 大気のない天体では、音速・雲・煙・風の音がない
func test_airless_fx() -> void:
	var b := RocketBuilder.build("cruiser")
	var a := GravityShip.new(b[1])
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(b[0])
	var booms := []
	a.fx.boom.connect(func(): booms.append(1))
	var e := AircraftSpec.Motor.new()
	e.dir = Vector3.UP
	a.fx._rockets = [[e, 1.0, false]]
	var fly := func(id: String) -> Array:
		Solar.use(Solar.body(id))
		booms.clear()
		var from := a.fx.puffs._at
		a.fx._ring_t = 9.0
		a.fx._mach = 0.0
		a.height_now = 2000.0
		a.agl = 2000.0
		a.load_factor = 6.0
		a.spool = 1.0
		a.fx._tips = []
		for v: float in [150.0, 240.0, 290.0, 330.0, 420.0, 700.0]:
			a.linear_velocity = Vector3(0, 0, -v)
			a.airspeed = v
			a.ias = v * sqrt(Rocket.density(2000.0) / 1.225)
			a.fx.update(0.016, a, 1.0, Transform3D.IDENTITY)
			if a.fx._cone.visible:
				booms.append("雲")
		return [booms.size(), a.fx.puffs._at - from]
	var moon: Array = fly.call("moon")
	var home: Array = fly.call("earth")
	check("月では衝撃波も雲も煙も出ない", moon == [0, 0], str(moon))
	check("地球では今までどおり出る", home[0] > 0 and home[1] > 0, str(home))
	Solar.use(Solar.body("moon"))
	a.agl = 5.0
	a.fx.update(0.05, a, 1.0, Transform3D.IDENTITY)
	check("月の地面の近くでは、砂が飛び散る", a.fx.puffs._at > moon[1] + home[1])
	check("月には風の音のもとがない", Rocket.density(10.0) == 0.0)
	Solar.use(Solar.body("earth"))
	a.free()


## 宇宙船の雲は、マストや翼の先からだけ出る
func test_craft_tips() -> void:
	var box := func(c: Vector3, s: Vector3) -> PackedVector3Array:
		return Transform3D(Basis.IDENTITY, c) * _box_node("x", s, Vector3.ZERO).mesh.get_faces()
	var hull: PackedVector3Array = box.call(Vector3.ZERO, Vector3(20, 14, 160))
	check("つるりとした船体からは出さない", ThinTips.find(hull, 8).is_empty(), str(ThinTips.find(hull, 8)))
	hull.append_array(box.call(Vector3(0, 22, -20), Vector3(0.6, 30, 0.6)))
	hull.append_array(box.call(Vector3(22, 0, 50), Vector3(26, 0.5, 12)))
	var t := ThinTips.find(hull, 8)
	var near := func(p: Vector3) -> bool: return t.any(func(x): return x[0].distance_to(p) < 3.0)
	check("マストの先と、翼の端の角を見つける", near.call(Vector3(0, 37, -20)) and (near.call(Vector3(35, 0, 44)) or near.call(Vector3(35, 0, 56))), str(t))
	check("ほかの所は選ばない", t.all(func(x): return x[0].y > 34.0 or x[0].x > 32.0), str(t))
	var b := RocketBuilder.build("cruiser")
	var a := GravityShip.new(b[1])
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(b[0])
	a.linear_velocity = Vector3(0, 0, -250)
	a.load_factor = 6.0
	a.ias = 250.0
	a.airspeed = 250.0
	for i in 400:
		a.fx.update(0.016, a, 0.8, Transform3D.IDENTITY)
		if not a.fx._tips.is_empty():
			break
		OS.delay_msec(5)
		await process_frame
	var tris := EntryShell.sample(DeckMap.join(RocketFx.hull(a)))
	tris.append_array(DeckMap.join(RocketFx.hull(a)))
	var off := 0.0
	for x: Array in a.fx._tips:
		var d := INF
		for p in tris:
			d = minf(d, p.distance_to(x[0]))
		off = maxf(off, d)
	check("雲の出どころは、どれも機体の上", a.fx._tips.size() >= 3 and off < 4.0, "%d か所 %.2f m" % [a.fx._tips.size(), off])
	a.free()


## 突入の光る膜が、機体の形に沿う
func test_entry_shell() -> void:
	var b := RocketBuilder.build("cruiser")
	var a := GravityShip.new(b[1])
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(b[0])
	a.heat = 1800.0
	var hull := DeckMap.triangles(a, b[0], {})
	var bb := AABB(hull[0], Vector3.ZERO)
	for p in hull:
		bb = bb.expand(p)
	# 進む向きを変えるたびに作り直されるまで待ち、膜の箱 (船の座標) を返す
	var wait := func(v: Vector3) -> AABB:
		a.linear_velocity = a.global_basis * v * 7000.0
		for i in 400:
			a.show_fx(0.016)
			if a._rfx._along.dot(v) > 0.999 and a._rfx._job.is_empty():
				break
			OS.delay_msec(5)
			await process_frame
		return a._rfx._shell.transform * (a._rfx._shell.mesh.get_aabb() if a._rfx._shell.mesh else AABB())
	var f: AABB = await wait.call(Vector3.FORWARD)
	var bow := bb.position.z - f.position.z
	check("膜は船首のすぐ前から始まる", bow > 0.0 and bow < 0.03 * bb.size.z, "%.2f m" % bow)
	check("膜の幅は船体とほぼ同じ", f.size.x > bb.size.x and f.size.x < bb.size.x * 1.25, "船 %.1f 膜 %.1f" % [bb.size.x, f.size.x])
	check("尾は船尾より後ろへ伸びる", f.end.z > bb.end.z + 0.2 * bb.size.z, "%.1f / %.1f" % [f.end.z, bb.end.z])
	f = await wait.call(Vector3.DOWN)
	check("腹から落ちると、膜は船底の前にでき、上へ流れる", bb.position.y - f.position.y < 0.2 * bb.size.y and f.end.y > bb.end.y + bb.size.y and absf(f.size.z / bb.size.z - 1.0) < 0.15, "%s / %s" % [f, bb])
	check("点のない機体では作らない", EntryShell.build(PackedVector3Array(), Vector3.FORWARD).is_empty())
	a.free()


func test_side_turrets() -> void:
	var ship := Node3D.new()
	root.add_child(ship)
	var v := Node3D.new()
	ship.add_child(v)
	for it in [["右舷10_2cm主砲", Vector3(8, 0, 0), Vector3.RIGHT], ["艦底主砲", Vector3(0, -5, 0), Vector3.DOWN], ["甲板主砲", Vector3(0, 5, 0), Vector3.UP], ["別の向き主砲", Vector3(0, 9, 0), Vector3.FORWARD]]:
		var g := Node3D.new()
		g.name = it[0]
		v.add_child(g)
		var t := Node3D.new()
		t.name = "砲塔"
		var y: Vector3 = it[2]
		var z := Vector3.BACK if absf(y.z) < 0.5 else Vector3.UP
		t.transform = Transform3D(Basis(y.cross(z), y, z), it[1])
		g.add_child(t)
		t.add_child(_box_node("箱", Vector3(6, 3, 6), Vector3(0, 1.5, 0)))
		var b := Node3D.new()
		b.name = "1番砲"
		t.add_child(b)
		b.transform = t.transform.affine_inverse() * Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), t.transform * Vector3(0, 2, -4) if absf(y.z) < 0.5 else t.position + Vector3(0, 1, -2))      # 砲身はどれも船首向き
		b.add_child(_box_node("筒", Vector3(0.5, 9, 0.5), Vector3(0, 4.5, 0)))
	var rig := WeaponRig.new()
	rig.setup(ship, v)
	var by := {}
	for m in rig.mounts:
		by[m.label] = m
	var axes := ["右舷10_2cm主砲", "艦底主砲", "甲板主砲", "別の向き主砲"].map(func(k): return by[k].axis.snappedf(0.01) if by.has(k) else null)
	check("砲塔の軸: 右・下・上・真上のまま", by.size() == 4 and axes == [Vector3.RIGHT, Vector3.DOWN, Vector3.UP, Vector3.UP], str(by.keys()) + str(axes))
	var s: Dictionary = by["右舷10_2cm主砲"]
	var to := Vector3(1.0, 0.6, 0.3).normalized()      # 右上のやや後ろ
	var a := WeaponRig.angles_to(s, to)
	rig.set_angles(s, a.x, a.y)
	var tube: Node3D = s.barrels[0].joint.node
	var box: Node3D = s.joint.node
	check("舷側の砲塔は舷側に付いたまま回り、砲身が目標を向く", tube.global_basis.y.normalized().angle_to(to) < 0.002 and box.global_basis.y.normalized().angle_to(Vector3.RIGHT) < 0.002 and box.global_position.distance_to(Vector3(8, 0, 0)) < 0.01, "%s %s" % [tube.global_basis.y, box.global_basis.y])
	check("名前の 10_2cm は 10.2 cm", is_equal_approx(s.cal, 102.0), str(s.cal))
	check("点の消えた名前の設定も結び付く", SpaceArms.mount_cfg({"mounts": {"右舷102cm主砲": {"kind": "laser", "yawMin": -180.0, "yawMax": 180.0}}}, s).kind == "laser")
	ship.free()


func test_weapon_rig() -> void:
	var s := Node3D.new()
	root.add_child(s)
	var m := _gun_ship_model()
	s.add_child(m)
	var rig := WeaponRig.new()
	rig.setup(s, m)
	check("名前から砲塔 2 基と測距儀を見つける (発射管は除く)", rig.mounts.size() == 2 and rig.directors.size() == 1,
		str(rig.mounts.map(func(x): return x.key)))
	if rig.mounts.size() != 2:
		s.queue_free()
		return
	var a := rig.mounts[0]
	check("砲塔の名前・砲身の数・まとまり", a.key == "1番主砲" and a.barrels.size() == 2 and a.group == "主砲" and absf(a.len - 9.0) < 0.05)
	check("2 番は後ろ向き", (rig.mounts[1].fwd as Vector3).z > 0.99)
	# 右 90°・仰角 30° に向ける: 砲口の向きが合うか、計算の砲口と本当の部品の位置が合うか
	var want := Vector3(cos(deg_to_rad(30.0)), sin(deg_to_rad(30.0)), 0)
	var ang := WeaponRig.angles_to(a, want)
	rig.set_angles(a, ang.x, ang.y)
	var barrel: Node3D = a.barrels[0].joint.node
	var d := barrel.global_basis.y.normalized()
	check("砲身が狙った向きを向く", d.distance_to(want) < 0.001, str(d))
	check("砲口の位置が部品と合う", rig.muzzles(a)[0].distance_to(barrel.to_global(Vector3(0, 9, 0))) < 0.01)
	var again := WeaponRig.new()
	again.setup(s, m)
	check("回したあとでも元の向きから見つけ直す", absf((again.mounts[0].fwd as Vector3).z + 1.0) < 0.001 and absf(again.mounts[0].barrels[0].elev0) < 0.001)
	s.queue_free()
	# ボーンの砲塔・砲身
	s = Node3D.new()
	root.add_child(s)
	var sk := Skeleton3D.new()
	s.add_child(sk)
	for x in [["3番主砲", -1, Vector3(0, 5, 0), Basis.IDENTITY], ["砲塔_1", 0, Vector3.ZERO, Basis.IDENTITY], ["1番砲", 1, Vector3(0, 2, -4), Basis(Vector3.RIGHT, -PI * 0.5)]]:
		var b := sk.add_bone(x[0])
		if x[1] >= 0:
			sk.set_bone_parent(b, x[1])
		sk.set_bone_rest(b, Transform3D(x[3], x[2]))
		sk.set_bone_pose(b, Transform3D(x[3], x[2]))
	for x in [["箱", 1, Vector3(6, 3, 8), Vector3(0, 1.5, 0)], ["筒", 2, Vector3(0.5, 9, 0.5), Vector3(0, 4.5, 0)]]:
		var at := BoneAttachment3D.new()
		at.bone_name = sk.get_bone_name(x[1])
		sk.add_child(at)
		at.bone_idx = x[1]
		at.add_child(_box_node(x[0], x[2], x[3]))
	rig = WeaponRig.new()
	rig.setup(s, s)
	check("ボーンの砲塔も見つける", rig.mounts.size() == 1 and rig.mounts[0].label == "3番主砲" and rig.mounts[0].barrels.size() == 1)
	if rig.mounts.size() == 1:
		a = rig.mounts[0]
		ang = WeaponRig.angles_to(a, want)
		rig.set_angles(a, ang.x, ang.y)
		d = sk.get_bone_global_pose(2).basis.y.normalized()
		check("ボーンの砲身が狙った向きを向く", d.distance_to(want) < 0.001, str(d))
	s.queue_free()
	# World of Warships 形式: 1 つのメッシュから砲身を切り離す
	s = Node3D.new()
	root.add_child(s)
	var t := Node3D.new()
	t.name = "JGM050_203mm50_Type_E_0102"
	t.position = Vector3(0, 6, -30)
	s.add_child(t)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for x in [[Vector3(6, 3, 8), Vector3(0, 1.5, 0)], [Vector3(0.5, 0.5, 10), Vector3(-1, 2, -8)], [Vector3(0.5, 0.5, 10), Vector3(1, 2, -8)]]:
		var bm := BoxMesh.new()
		bm.size = x[0]
		st.append_from(bm, 0, Transform3D(Basis.IDENTITY, x[1]))
	var mi := MeshInstance3D.new()
	mi.name = "TurretShape_0103"
	mi.mesh = st.commit()
	t.add_child(mi)
	rig = WeaponRig.new()
	rig.setup(s, s)
	var ok := rig.mounts.size() == 1
	check("英語の名前の砲塔: 口径と砲身 2 本", ok and rig.mounts[0].cal == 203.0 and rig.mounts[0].barrels.size() == 1 and rig.muzzles(rig.mounts[0]).size() == 2)
	s.queue_free()


## 砲身の名前に「砲塔」が入るボーン (砲塔1_406mm_砲1): 砲身の軸は X で砲口の目印があり、砲塔の軸は喫水線の高さ。目安の角度も使う
func test_named_gun_bones() -> void:
	var s := Node3D.new()
	root.add_child(s)
	var sk := Skeleton3D.new()
	s.add_child(sk)
	# 砲身は休めの姿勢で 40° 上を向いている
	var up40 := Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.BACK, deg_to_rad(40.0))
	for x in [["砲座1_406mm", -1, Vector3(0, 0, -60), Basis.IDENTITY], ["砲塔1_406mm", 0, Vector3.ZERO, Basis.IDENTITY],
			["砲塔1_406mm_砲1", 1, Vector3(-2, 9, -4), up40], ["砲塔1_406mm_砲1_砲口", 2, Vector3(16, 0, 0), Basis.IDENTITY],
			["砲塔1_406mm_砲2", 1, Vector3(2, 9, -4), up40], ["砲塔1_406mm_砲2_砲口", 4, Vector3(16, 0, 0), Basis.IDENTITY]]:
		var b := sk.add_bone(x[0])
		if x[1] >= 0:
			sk.set_bone_parent(b, x[1])
		sk.set_bone_rest(b, Transform3D(x[3], x[2]))
		sk.set_bone_pose(b, Transform3D(x[3], x[2]))
	sk.set_bone_meta(1, "extras", {"旋回の目安_度": [-145, 145], "仰角の目安_度": [-2, 45]})
	for x in [["箱", 1, Vector3(12, 3, 14), Vector3(0, 9, 3)], ["筒1", 2, Vector3(16, 0.6, 0.6), Vector3(8, 0, 0)], ["筒2", 4, Vector3(16, 0.6, 0.6), Vector3(8, 0, 0)]]:
		var at := BoneAttachment3D.new()
		sk.add_child(at)
		at.bone_idx = x[1]
		at.add_child(_box_node(x[0], x[2], x[3]))
	s.add_child(_box_node("Wire", Vector3(0.1, 0.1, 80), Vector3(0, 12, -40)))
	var rig := WeaponRig.new()
	rig.setup(s, s)
	var ok: bool = rig.mounts.size() == 1 and rig.mounts[0].barrels.size() == 2
	check("「砲塔1_406mm_砲1」を砲塔 1 の砲身と見る", ok, str(rig.mounts.map(func(m): return [m.key, m.barrels.size()])))
	if ok:
		var m := rig.mounts[0]
		check("旋回の中心はボーンの位置 (前後・左右)", Vector2(m.pivot.x, m.pivot.z).distance_to(Vector2(0, -60)) < 0.01 and m.pivot.y > 5.0, str(m.pivot))
		check("休めの仰角 40° が分かる", absf(rad_to_deg(m.barrels[0].elev0) - 40.0) < 0.5 and (m.fwd as Vector3).z < -0.99, "%.1f°" % rad_to_deg(m.barrels[0].elev0))
		var want := Vector3(cos(0.3), sin(0.3), 0)
		var a := WeaponRig.angles_to(m, want)
		rig.set_angles(m, a.x, a.y)
		check("砲身 (X 軸) が狙った向きを向く", sk.get_bone_global_pose(2).basis.x.normalized().distance_to(want) < 0.01, str(sk.get_bone_global_pose(2).basis.x))
		var lim := NavalGuns.default_limits(m)
		check("モデルに書いてある目安の角度を使う", lim.left == 145.0 and lim.right == 145.0 and lim.emin == -2.0 and lim.elev == 45.0, str(lim))
	check("張り線は砲身のじゃまに数えない", WeaponRig.wires(s).size() == 1)
	check("目安の無い高角砲は真上近くまで、主砲は 45° まで", NavalGuns.default_limits({"cal": 127.0}).elev == 85.0 and NavalGuns.default_limits({"cal": 356.0}).elev == 45.0)
	s.queue_free()


## 砲身が船体・ほかの砲塔にめり込まない: 低い台は砲身を上げて越え、高い塔の手前で止まり、隣の砲身とは重ならない
func test_gun_clear() -> void:
	var s := Node3D.new()
	root.add_child(s)
	var m := _gun_ship_model()
	s.add_child(m)
	m.add_child(_box_node("低い台", Vector3(3, 3, 6), Vector3(9, 7, -45)))
	m.add_child(_box_node("高い塔", Vector3(3, 16, 6), Vector3(-9, 12, -45)))
	var rig := WeaponRig.new()
	rig.setup(s, m)
	var tris := DeckMap.triangles(s, m, rig.turret_nodes())
	var gc := GunClear.new()
	gc.build(tris, GunClear.shapes(rig.mounts))
	# めり込みは、本当の箱の形で確かめる
	var boxes: Array[AABB] = [AABB(Vector3(7.5, 5.5, -48), Vector3(3, 3, 6)), AABB(Vector3(-10.5, 4, -48), Vector3(3, 16, 6)), AABB(Vector3(-8, -5, -80), Vector3(16, 10, 160)), AABB(Vector3(-4, 5, -7), Vector3(8, 16, 14))]
	GunClear.pair(rig.mounts)
	for i in 2:
		rig.mounts[i].merge({"lo": -PI, "hi": PI, "emin": -0.09, "emax": 0.8})
		GunClear.apply(rig.mounts[i], gc.gaps[i])
	var a := rig.mounts[0]
	check("高い塔の手前までしか回れない", a.hi > deg_to_rad(20.0) and a.hi < deg_to_rad(80.0), "左 %.0f°、右 %.0f°" % [rad_to_deg(a.hi), rad_to_deg(-a.lo)])
	check("低い台の向こうまで回れる", a.lo < deg_to_rad(-130.0))
	var top := 0.0
	var hits := 0
	for want: Vector2 in [Vector2(-2.3, 0.0), Vector2(0.4, 0.05), Vector2(-PI * 0.5, 0.0), Vector2(0.0, 0.0)]:
		for i in 500:
			var to := GunClear.step(a, want.x, want.y, 0.1, 0.12, 0.1)
			rig.set_angles(a, to.x, to.y)
			top = maxf(top, to.y)
			for q: Array in GunClear._segs(a, a.yaw, a.elev):
				for k in range(9, 21):
					var at := (q[0] as Vector3).lerp(q[1], k / 20.0)
					hits += 1 if boxes.any(func(b: AABB): return b.grow(0.2).has_point(at)) else 0
		if want.is_equal_approx(Vector2(-PI * 0.5, 0.0)):
			check("台の上では砲身を下げきらず、撃てないと分かる", a.elev > 0.05 and not GunClear.fits(a, want.x, want.y), "%.0f°" % rad_to_deg(a.elev))
		else:
			check("狙いの向き %.0f° まで回りきる" % rad_to_deg(want.x), absf(a.yaw - want.x) < 0.01 and absf(a.elev - want.y) < 0.01, "%.0f° 仰角 %.0f°" % [rad_to_deg(a.yaw), rad_to_deg(a.elev)])
	check("旋回中に砲身が船体へめり込まない", hits == 0 and top > 0.05, "めり込み %d、上げた仰角 %.0f°" % [hits, rad_to_deg(top)])
	s.free()
	# 横に並んだ 2 基が、互いの方を向こうとする
	s = Node3D.new()
	root.add_child(s)
	for i in 2:
		var g := Node3D.new()
		g.name = "%d番主砲" % (i + 1)
		g.position = Vector3(-9.0 + 18.0 * i, 5, 0)
		s.add_child(g)
		var t := Node3D.new()
		t.name = "砲塔"
		g.add_child(t)
		t.add_child(_box_node("箱", Vector3(6, 3, 8), Vector3(0, 1.5, 0)))
		var b := Node3D.new()
		b.name = "1番砲"
		b.position = Vector3(0, 2.0, -4.0)
		b.rotation.x = -PI * 0.5
		t.add_child(b)
		b.add_child(_box_node("筒", Vector3(0.5, 9, 0.5), Vector3(0, 4.5, 0)))
	rig = WeaponRig.new()
	rig.setup(s, s)
	GunClear.pair(rig.mounts)
	var least := INF
	for i in 600:
		for k in 2:
			var x := rig.mounts[k]
			x["emax"] = 0.8
			var to := GunClear.step(x, -1.2 if k == 0 else 1.2, 0.0, 0.1, 0.12, 0.1)
			rig.set_angles(x, to.x, to.y)
		least = minf(least, GunClear._gap_of(rig.mounts[0], rig.mounts[0].yaw, rig.mounts[0].elev, rig.mounts[1], rig.mounts[1].yaw, rig.mounts[1].elev))
	check("隣の砲塔と砲身が重ならない", least > 0.0 and absf(rig.mounts[0].yaw) > 0.3, "すき間 %.2f m、%.0f° と %.0f°" % [least, rad_to_deg(rig.mounts[0].yaw), rad_to_deg(rig.mounts[1].yaw)])
	s.queue_free()


func _guns_for(world: Node3D, ocean: Ocean, ship: Ship) -> NavalGuns:
	var fx := BlastFx.new()
	fx.ocean = ocean
	world.add_child(fx)
	var g := NavalGuns.new()
	g.ocean = ocean
	g.fx = fx
	g.traffic = Traffic.new()
	g.traffic.set_process(false)
	g.add_child(g.traffic)
	world.add_child(g)
	g.ship = ship
	return g


## 狙う・旋回・撃つ・当たる
func test_guns() -> void:
	seed(1)
	var w := make_world(0)
	var ship: Ship = w[2]
	var g := _guns_for(w[0], w[1], ship)
	g.traffic.set_count(0)
	ship.freeze = true
	var m := _gun_ship_model()
	ship.add_child(m)
	g.rig.setup(ship, m)
	g.configure({}, Transform3D.IDENTITY)
	g.deck.build(DeckMap.triangles(ship, m, g.rig.turret_nodes()), 160.0, 16.0)
	for x in g.rig.mounts:
		g._limits(x)
	var t := TrafficShip.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	t.setup("tanker", rng)
	g.traffic.add_child(t)
	g.traffic.ships.append(t)
	# 右真横 6 km を 7 m/s で走る船。1・2 番とも向けられる
	t.pos = Vector2(6000, 0)
	t.psi = 0.0
	t.u = 7.0
	t.psi_cmd = 0.0
	t.u_cmd = 7.0
	t.position = Vector3(t.pos.x, 0, t.pos.y)
	t.rotation.y = 0.0
	g.aiming = true
	g.lock = t
	g._process(0.05)
	check("初めは旋回中", g.count_state(NavalGuns.State.MOVING) == 2)
	var time := 0.0
	while g.count_state(NavalGuns.State.READY) < 2 and time < 60.0:
		g._process(0.1)
		time += 0.1
	check("大きい砲は 90° 回るのに 10 秒以上かかる", time > 10.0 and time < 60.0, "%.0f 秒 (%d mm)" % [time, int(g.rig.mounts[0].cal)])
	var hits := [0, 0]
	var last := [""]
	g.hit.connect(func(_n, x: String):
		hits[0] += 1
		last[0] = x)
	for salvo in 6:
		g.fire()
		for i in 1200:
			t.position.z -= 7.0 * 0.05
			g._process(0.05)
			hits[1] = maxi(hits[1], g.shells.size())
			if i > 20 and g.shells.is_empty() and g.count_state(NavalGuns.State.READY) == 2:
				break
	check("連装 2 基で 4 発撃つ", hits[1] == 4, str(hits[1]))
	check("走っている船の未来位置に撃って当たる (24 発)", hits[0] >= 4, "命中 %d 発" % hits[0])
	check("当たった船に穴があく", t.damage != null)
	g._tally.clear()
	for i in 12:
		g._strike({"cal": 25.0, "he": 0.0, "v": Vector3.LEFT, "bomb": false}, t, t.to_global(Vector3(0.5 * t.beam, 2.0, 0.0)))
	check("続けて当たっても 1 行にまとめて数える", String(last[0]).ends_with("に命中 ×12"), last[0])
	check("同じ所の穴はまとめる", t.damage.holes.size() < 30, str(t.damage.holes.size()))
	var hud := Hud.new()
	root.add_child(hud)
	for i in 40:
		hud.toast("船に命中 ×%d" % (i + 1), 4.0, "hit1")
	check("命中のお知らせは 1 行だけ", hud._toasts.size() == 1 and hud._toasts[0].text == "船に命中 ×40")
	for i in 20:
		hud.toast("別のお知らせ %d" % i)
	check("お知らせは 6 段まで", hud._toasts.size() == 6)
	hud.queue_free()
	var far := TrafficShip.new()
	far.setup("tanker", rng)
	g.add_child(far)
	NavalGuns._near_miss(far, Vector3(0.5 * far.beam + 30.0, -3, 0), 60.0)
	check("30 m 離れた至近弾では穴があかない", far.damage == null)
	NavalGuns._near_miss(far, Vector3(0.5 * far.beam + 2.0, -3, 0), 60.0)
	check("2 m の至近弾では穴があく", far.damage != null)
	# 真後ろの目標: 1 番は艦橋が邪魔で向けられない
	t.position = Vector3(0, 0, 8000)
	for i in 400:
		g._process(0.1)
	check("真後ろへは 1 番は撃てず 2 番だけ", g.rig.mounts[0].state != NavalGuns.State.READY and g.rig.mounts[1].state == NavalGuns.State.READY,
		NavalGuns.STATE_NAMES[g.rig.mounts[0].state])
	(w[0] as Node).queue_free()


## 空母: 飛行甲板を見つけ、発艦・爆撃・着艦する
func test_air_group() -> void:
	seed(2)
	var w := make_world(0)
	var ship: Ship = w[2]
	var g := _guns_for(w[0], w[1], ship)
	g.traffic.set_count(0)
	ship.freeze = true
	var hull := Node3D.new()
	hull.add_child(_box_node("船体", Vector3(28, 20, 250), Vector3(0, 5, 0)))
	hull.add_child(_box_node("艦橋", Vector3(5, 14, 24), Vector3(12, 22, -30)))
	ship.add_child(hull)
	g.deck.build(DeckMap.triangles(ship, hull, {}), 250.0, 28.0)
	var fd := g.deck.flight_deck
	check("平らな飛行甲板を見つける", not fd.is_empty() and absf(fd.y - 15.0) < 0.1 and fd.z1 - fd.z0 > 240.0, str(fd))
	var no := DeckMap.new()
	var m2 := _gun_ship_model()
	ship.add_child(m2)
	no.build(DeckMap.triangles(ship, m2, {}), 160.0, 16.0)
	check("艦橋のある船は空母とみなさない", no.flight_deck.is_empty())
	ship.remove_child(m2)
	m2.free()
	var air := AirGroup.new()
	air.ocean = w[1]
	air.guns = g
	air.fx = g.fx
	(w[0] as Node).add_child(air)
	air.set_process(false)
	g.set_process(false)
	ship.position = Vector3(0, 0, 0)
	ship.hull_length = 250.0
	air.ship = ship
	air.configure({"type": "val"}, fd)
	check("機数は甲板の長さから", air.total > 10)
	air.launch(1)
	var t := 0.0
	while t < 60.0 and (air.planes.is_empty() or air.planes[0].st == AirGroup.St.ROLL):
		air._process(0.05)
		t += 0.05
	var ran: float = air.planes[0].get_meta("ran") if not air.planes.is_empty() else 0.0
	check("無風で停止中でも甲板の中で飛び立つ", ran > 100.0 and ran < 215.0, "滑走 %.0f m" % ran)
	while t < 120.0:
		air._process(0.05)
		t += 0.05
	check("上空で待つ", air.planes.size() == 1 and air.planes[0].position.y > 200.0 and air.planes[0].position.length() < 3500.0)
	var ts := TrafficShip.new()
	var rng := RandomNumberGenerator.new()
	ts.setup("tanker", rng)
	g.traffic.add_child(ts)
	g.traffic.ships.append(ts)
	ts.position = Vector3(5000, 0, -2000)
	var hit := [0, 0]
	g.hit.connect(func(_n, _x): hit[0] += 1)
	air.message.connect(func(x: String): hit[1] += 1 if x.contains("着艦しました") else 0)
	var near := INF
	for k in 3:
		if air.planes.is_empty():
			break
		air.planes[0].bombs = 1
		air.attack(ts)
		t = 0.0
		while t < 400.0 and air.planes[0].bombs > 0:
			air._process(0.05)
			t += 0.05
		while not g.shells.is_empty():
			near = minf(near, Vector2(g.shells[0].p.x - 5000.0, g.shells[0].p.z + 2000.0).length())
			g._process(0.05)
			air._process(0.05)
	check("急降下爆撃: 3 回のうち 1 回は当たる", hit[0] >= 1, "命中 %d、最も近い所 %.0f m" % [hit[0], near])
	air.recall()
	t = 0.0
	while t < 600.0 and hit[1] == 0 and not air.planes.is_empty():
		air._process(0.05)
		t += 0.05
	var stop := 0.0
	while t < 700.0 and not air.planes.is_empty():
		stop = air.planes[0].deck.z
		air._process(0.05)
		t += 0.05
	check("後ろから降りて甲板で止まる", hit[1] == 1 and stop > -100.0 and stop < 90.0 and air.on_deck() == air.total, "止まった所 z=%.0f m、%.0f 秒" % [stop, t])
	(w[0] as Node).queue_free()


## 水中の見え方: 光の弱まり、スネルの窓、海底の網、出入りで空と光が元に戻るか
func test_underwater() -> void:
	var t := Underwater.transmission(Underwater.KD_CLEAR, 20.0)
	check("水深 20 m では赤が一番弱く、青が一番残る", t.x < 0.01 and t.x < t.y and t.y < t.z and t.z > 0.5, str(t))
	var s := Underwater.refracted_up(Vector3(1.0, 0.0, 0.0))
	check("水平線の太陽は水中では真上から 48.6 度に見える", absf(rad_to_deg(acos(s.y)) - 48.6) < 0.1 and absf(s.length() - 1.0) < 1e-5, str(s))
	check("自動の視程: 沖ほど澄み、大きな船は形が見える", Underwater.visibility_for(0, 1.0) > Underwater.visibility_for(0, 0.0)
		and Underwater.visibility_for(0, 0.0, 269.0) > 800.0 and Underwater.visibility_for(1, 1.0, 269.0) == 10.0)
	var h := PackedFloat32Array()
	for j in 3:
		for i in 3:
			h.append(-10.0 - i)
	var arr := Underwater.bed_mesh(h, 2, 10.0).surface_get_arrays(0)
	var n: Vector3 = arr[Mesh.ARRAY_NORMAL][4]
	check("海底の網の向き (東へ深くなる坂)", n.y > 0.9 and n.x > 0.05 and absf(n.z) < 1e-3, str(n))

	# main.tscn を丸ごと読むと、Godot が終了するときに落ちる (水中とは関係ない) ので、要る物だけ組む
	var w := make_world(0)
	var world: Node3D = w[0]
	var sky := SkyTime.new()
	world.add_child(sky)
	var cam := OrbitCamera.new()
	cam.target = w[2]
	world.add_child(cam)
	cam.make_current()
	cam.far = 60000.0
	var terrain := Terrain.new()
	terrain.camera = cam
	world.add_child(terrain)
	var weather := Weather.new()
	weather.ocean = w[1]
	weather.sky = sky
	weather.get_ship = func(): return w[2]
	world.add_child(weather)
	var u := Underwater.new()
	u.ocean = w[1]
	u.sky = sky
	u.terrain = terrain
	u.weather = weather
	u.cam = cam
	u.get_ship = func(): return w[2]
	world.add_child(u)
	await process_frame
	var env: Environment = sky.environment
	sky.set_hour(12.0)
	var fog := env.fog_density
	var expo := env.tonemap_exposure
	var sun := sky.sun.light_energy
	cam.pitch = 1.0
	cam.distance = 30.0
	for i in 5:
		await process_frame
	check("カメラが海面の下に入ると水中になる", u.active and u.depth > 5.0 and env.fog_density > 10.0 * fog and cam.far < 1000.0, "深さ %.1f m" % u.depth)
	cam.pitch = -0.4
	for i in 3:
		await process_frame
	check("水から出ると空と光が元に戻る", not u.active and env.ambient_light_source == Environment.AMBIENT_SOURCE_SKY
		and env.reflected_light_source == Environment.REFLECTION_SOURCE_SKY and is_equal_approx(env.fog_density, fog) and is_equal_approx(env.tonemap_exposure, expo)
		and is_equal_approx(sky.sun.light_energy, sun), "霧 %.6f 露出 %.2f" % [env.fog_density, env.tonemap_exposure])

	# 船に置いた視点。船を手で沈めて、目の高さだけを変える
	var ship: Ship = w[2]
	ship.freeze = true
	ship.set_physics_process(false)
	cam.bridge = true
	var look := func(ship_y: float, eye_y: float, sunk: bool) -> bool:
		ship.global_position.y = ship_y
		ship.flooding.sunk = sunk
		cam.bridge_eye = Vector3(0, eye_y, 0)
		for i in 4:
			await process_frame
		return u.active
	var deck := ship.hull_freeboard
	check("船橋の視点: 浮いていれば空気中、船ごと潜れば水中になる",
		not await look.call(0.0, deck + 2.0, false) and await look.call(-20.0, deck + 2.0, false))
	check("甲板より下の船内の視点: 潜っても水中にならず、沈没すると水中になる",
		not await look.call(-20.0, deck - 0.5, false) and await look.call(-20.0, deck - 0.5, true))


func _sub_world() -> Array:
	var w := make_world(1)
	var ship: Ship = w[2]
	(w[0] as Node3D).remove_child(ship)
	ship.free()
	ship = Ship.new()
	ship.ocean = w[1]
	w[2] = ship
	var model := SubBuilder.build()
	ship.spec = SubBuilder.analyze(model)
	model.transform = ship.spec.model_transform
	var vis := Node3D.new()
	vis.add_child(model)
	ship.set_visual(vis)
	ship.position = Vector3(0, 0.2, 0)
	(w[0] as Node3D).add_child(ship)
	return w


## 部品の名前で発射管・潜望鏡・潜舵を見分ける。エンプティとボーンは +Y が前、番号などの飾りは無視
## 噴射・ヘリの風で凹む水面
func test_water_blast() -> void:
	var it := WaterBlast.impact(10.0, 1.0, 2.0e5, 0.5)
	check("凹み: 押しのけた水の重さ = 噴流が押す力", absf(PI * it.b * it.b * it.h * 1025.0 * 9.81 / 2.0e5 - 1.0) < 0.05, "半径 %.2f m 深さ %.2f m" % [it.b, it.h])
	var far := WaterBlast.impact(60.0, 1.0, 2.0e5, 0.5)
	check("凹み: 高いほど広く浅く、風も弱い", far.b > it.b and far.h < 0.3 * it.h and far.u < it.u)
	var heli := WaterBlast.impact(6.0, 1.0, 2400.0 * 9.81, 0.75 * 5.5)
	check("ヘリの風: 凹みは数 cm、しぶきは飛ぶ", heli.h > 0.01 and heli.h < 0.15 and WaterBlast.strength(heli.u) > 0.1, "深さ %.3f m 風 %.0f m/s" % [heli.h, heli.u])
	var flat := WaterBlast.impact(2.0, 0.0, 5.0e3, 0.7)
	check("水面と平行なプロペラの風は、後ろで水面に触れる", flat.s > 4.0 and flat.u > 6.0 and flat.h < 0.1, "%.0f m 後ろ 風 %.0f m/s" % [flat.s, flat.u])

	var slant := WaterBlast.impact(10.0, sin(deg_to_rad(30.0)), 2.0e5, 0.5)
	# 丸い噴流が 30 度で当たる跡は、幾何だけでも 1 / sin 30° = 2 倍に伸びる
	check("斜めの噴流は細長い谷を掘る", slant.long >= 2.0 and slant.h > 0.3 and is_equal_approx(it.long, 1.0), "長さ/幅 %.1f 深さ %.2f m" % [slant.long, slant.h])
	var sk := WaterBlast.press(200.0, 30.0, 30.0, 10.0, 300.0)
	var sk2 := WaterBlast.press(200.0, 30.0, 30.0, 10.0, 3000.0)
	check("海面すれすれの気流: 速いほど深い谷、高いと弱い", sk.h > 0.15 and sk2.h > 2.0 * sk.h and WaterBlast.press(200.0, 30.0, 30.0, 100.0, 300.0).h < 0.3 * sk.h, "%.2f m / %.2f m" % [sk.h, sk2.h])

	var w := make_world(0)
	var world: Node3D = w[0]
	var o: Ocean = w[1]
	var bl := o.blast
	bl.set_process(false)
	var at := Vector3(200, 10, 0)
	for i in 600:
		bl.push("a", at, Vector3.DOWN, 2.0e5, 0.5)
		bl.step(1.0 / 60.0)
	var d: Dictionary = bl.dents["a"]
	check("吹き続けると、つり合いの深さに落ち着く", absf(d.h / it.h - 1.0) < 0.3 and bl.drops.visible, "%.2f / %.2f m" % [d.h, it.h])
	bl._show()
	var low := 0.0
	for i in 1200:
		bl.step(1.0 / 60.0)
		low = minf(low, d.h)
	check("止めると水が跳ね返り、やがて平らに戻る", low < -0.1 * it.h and bl.dents.is_empty() and bl._marks.is_empty(), "盛り上がり %.2f m" % -low)
	for i in 180:
		bl.push("b", Vector3(i * 3.0, 10, 0), Vector3.DOWN, 2.0e5, 0.5, Vector3(180, 0, 0))
		bl.step(1.0 / 60.0)
	check("速く通り過ぎると凹まず、泡の跡が残る", absf(bl.dents["b"].h) < 0.05 * it.h and bl._marks.size() > 2, "%.3f m, 跡 %d" % [bl.dents["b"].h, bl._marks.size()])
	bl.dents.clear()
	for i in 240:
		bl.skim("s", Vector3(200.0 * i / 60.0, 5.0, 0), Vector3(150, 25, 25), Vector3(200, 0, 0))
		bl.step(1.0 / 60.0)
	var g: Dictionary = bl.dents["s"]
	check("気流の谷は通った向きに長く、後ろへ伸びる", g.a > 60.0 and absf(g.ax.x) > 0.99 and g.x < 800.0 - 40.0 and WaterBlast.depth_at(g, g.x, 0.0) > 0.03 and WaterBlast.depth_at(g, g.x, 200.0) == 0.0, "半分の長さ %.0f m 深さ %.2f m" % [g.a, g.h])
	bl.dents.clear()
	bl.push("c", at, Vector3.DOWN, 2.0e5, 0.5, Vector3.ZERO, func(_p): return false)
	bl.push("d", Vector3(0, 400, 0), Vector3.DOWN, 2.0e5, 0.5)
	bl.push("e", at, Vector3.UP, 2.0e5, 0.5)
	bl.step(1.0 / 60.0)
	check("陸の上・高い空・上向きでは何も起きない", bl.dents.is_empty())
	world.queue_free()


func test_prop_wash() -> void:
	check("噴流の速さ: 直径 5 m で 1 MN なら約 10 m/s", absf(PropWash.jet_speed(1.0e6, 5.0) - 9.97) < 0.1)
	check("海底の流れ: 深いほど弱く、浅ければ泥が動く", PropWash.stir_of(PropWash.bed_speed(8.0, 5.0, 8.0)) > 0.9
		and PropWash.stir_of(PropWash.bed_speed(8.0, 5.0, 100.0)) < 0.01)
	check("泡: 速い羽根ほど、浅いほど出る", PropWash.cavitation(30.0, 5.0) > 0.8 and PropWash.cavitation(8.0, 5.0) == 0.0
		and PropWash.cavitation(30.0, 200.0) < PropWash.cavitation(30.0, 5.0))
	check("羽根が水面から出る割合", PropWash.exposed(3.0, 4.0) == 0.0 and PropWash.exposed(0.0, 4.0) == 0.5 and PropWash.exposed(-3.0, 4.0) == 1.0)

	var w := make_world(0)
	var world: Node3D = w[0]
	var ship: Ship = w[2]
	var ww := Waterway.new()
	ww.depth = 40.0
	world.add_child(ww)
	var pw := PropWash.new()
	pw.ocean = w[1]
	pw.waterway = ww
	world.add_child(pw)
	pw.set_ship(ship)
	await steps(60)
	check("止まっていれば何も出ない", pw._jets[0].s < 0.02 and pw._next == 0 and pw._mud.is_empty())
	ship.screws.units[0].cmd = 1.0
	await steps(240)
	check("深い海で回すと泡だけ出る", pw._jets[0].s > 0.3 and pw._next > 0 and pw._mud.is_empty(),
		"s=%.2f mud=%d" % [pw._jets[0].s, pw._mud.size()])
	ww.depth = 3.0
	await steps(360)
	check("浅いと海底を巻き上げ、水面まで濁る", pw.stir > 0.5 and pw._mud_top > 0.1 and pw._mud.size() >= 2, "stir=%.2f top=%.2f" % [pw.stir, pw._mud_top])
	ship.screws.units[0].pos.y = ship.design_waterline
	await steps(60)
	check("羽根が水面から出ると水面を叩く", pw._jets[0].vent > 0.5 and pw.slap.visible)
	world.queue_free()
	await process_frame


func test_sub_parts() -> void:
	check("潜水艦: 名前で種類が分かる", SubParts.kind_of("1番魚雷発射管") == "tube" and SubParts.kind_of("Torpedo_Tube.003") == "tube"
		and SubParts.kind_of("潜望鏡_2") == "scope" and SubParts.kind_of("潜舵") == "plane" and SubParts.kind_of("主砲") == "")
	check("潜水艦: 管の番号と、複製で付いた番号の扱い", SubParts.number_of("3番発射管") == 3 and SubParts.label("発射管.002") == "発射管")
	var root3 := Node3D.new()
	root.add_child(root3)
	var vis := Node3D.new()
	root3.add_child(vis)
	var e := Node3D.new()
	e.name = "1番魚雷発射管"
	e.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3(1, -2, -30))   # +Y が船首 (−Z) を向く
	vis.add_child(e)
	var sk := Skeleton3D.new()
	vis.add_child(sk)
	var b := sk.add_bone("2番魚雷発射管")
	sk.set_bone_rest(b, Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0, -2, 30)))   # 船尾向き
	sk.reset_bone_poses()
	var gun := Node3D.new()
	gun.name = "主砲"
	vis.add_child(gun)
	var sp := SubParts.new()
	sp.detect(root3, vis)
	var ok := sp.tubes.size() == 2
	if ok:
		ok = (sp.tubes[0].dir as Vector3).distance_to(Vector3.FORWARD) < 0.01 and (sp.tubes[0].pos as Vector3).distance_to(Vector3(1, -2, -30)) < 0.01 \
			and (sp.tubes[1].dir as Vector3).distance_to(Vector3.BACK) < 0.01
	check("潜水艦: エンプティとボーンの +Y を発射の向きにする", ok, str(sp.tubes))
	check("潜水艦: 発射管だけの船 (駆逐艦など) は潜水艦にしない", not sp.is_submarine())
	root3.queue_free()
	await process_frame


## 潜って深さを保ち、浮き上がる。ふつうの船は潜れない
func test_submarine() -> void:
	var plain := make_world(0)
	await steps(2)
	check("潜水艦: ふつうの船は潜れない", not (plain[2] as Ship).sub.on)
	(plain[0] as Node).queue_free()
	var w := _sub_world()
	var s: Ship = w[2]
	var hz := Engine.physics_ticks_per_second
	await steps(5 * hz)
	check("潜水艦: 部品を見つけ、浮いて静止する", s.sub.on and s.sub_parts.tubes.size() == 5 and absf(s.sub.depth) < 0.5,
		"発射管 %d, 深さ %.2f" % [s.sub_parts.tubes.size(), s.sub.depth])
	s.throttle_cmd = 0.5
	s.sub.set_order(30.0)
	await steps(110 * hz)
	var lo := INF
	var hi := -INF
	for i in 10:
		await steps(hz)
		lo = minf(lo, s.sub.depth)
		hi = maxf(hi, s.sub.depth)
	check("潜水艦: 30 m へ潜り、深さを保つ", lo > 27.5 and hi < 32.5, "%.1f〜%.1f m" % [lo, hi])
	check("潜水艦: 潜航中は船体が水平に近い", absf(rad_to_deg(s.sub.pitch)) < 6.0, "%.1f°" % rad_to_deg(s.sub.pitch))
	s.sub.emergency_blow()
	await steps(45 * hz)
	check("潜水艦: 緊急浮上で水面へ戻る", s.sub.depth < 2.0 and not s.sub.under(), "%.1f m" % s.sub.depth)
	(w[0] as Node).queue_free()
	await process_frame


## 魚雷の未来位置の計算、命中、ピンの反響
func test_torpedo() -> void:
	var sol := Torpedoes.solution(Vector2.ZERO, Vector2(0, -1000), Vector2(5, 0), 20.0)
	var hit_p := Vector2(0, -1000) + Vector2(5, 0) * float(sol[1])
	check("魚雷: 動く相手の未来位置へ向ける", absf(hit_p.length() - 20.0 * float(sol[1])) < 0.5
		and absf(wrapf(float(sol[0]) - atan2(hit_p.x, -hit_p.y), -PI, PI)) < 0.001, str(sol))
	check("魚雷: 追いつけない相手は狙えない", Torpedoes.solution(Vector2.ZERO, Vector2(0, -1000), Vector2(0, -30), 20.0).is_empty())
	var w := _sub_world()
	var world: Node3D = w[0]
	var s: Ship = w[2]
	var tr := Traffic.new()
	tr.count = 0
	tr.get_ship = func(): return s
	world.add_child(tr)
	var so := Sonar.new()
	so.get_ship = tr.get_ship
	so.traffic = tr
	world.add_child(so)
	var tp := Torpedoes.new()
	tp.get_ship = tr.get_ship
	tp.traffic = tr
	tp.ocean = w[1]
	tp.sonar = so
	world.add_child(tp)
	await steps(5)
	tp.fit(s, 0)
	# 右前を横切る船
	var t := TrafficShip.new()
	tr._rng.seed = 5
	t.setup("bulk", tr._rng)
	t.pos = Vector2(300, -900)
	t.psi = deg_to_rad(80.0)
	t.psi_cmd = t.psi
	t.route = PackedVector2Array([t.pos + Vector2(sin(t.psi), -cos(t.psi)) * 9000.0])
	t.u_cmd = t.service_speed
	t.u = t.u_cmd
	tr.add_child(t)
	t.place(w[1], 1.0, true)
	tr.ships.append(t)
	so.ping()
	await steps(2 * Engine.physics_ticks_per_second)
	check("ソナー: ピンが返って相手の位置が分かる", so.contacts.size() == 1 and not so.echoes.is_empty()
		and not so.estimate(t.get_instance_id()).is_empty(), "%d 隻, 反響 %d" % [so.contacts.size(), so.echoes.size()])
	so.target = t.get_instance_id()
	var hits: Array = []
	tp.exploded.connect(func(_p, _k, h): hits.append(h))
	check("魚雷: 撃てる", tp.fire())
	for i in 75 * Engine.physics_ticks_per_second:
		await physics_frame
		if not hits.is_empty():
			break
	check("魚雷: 狙った船に当たる", hits.size() == 1 and hits[0] == t, str(hits))
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- 飛行機

class FlatLand:
	func height_at(_p: Vector3) -> float:
		return 10.0


## 平らな地面 (高さ 10 m) の上の飛行機。step() を直接呼んで進める
func _plane_on(type: String) -> Airplane:
	var r := AircraftBuilder.build(type)
	var a := Airplane.new(r[1])
	a.terrain = FlatLand.new()
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(r[0])
	return a


## テストからは、ログインが残っていても本物の同期先に書き込めない
func test_sync_guard() -> void:
	var c := SupabaseClient.new()
	root.add_child(c)
	check("同期: スクリプトから動かすと読むだけ", SupabaseClient.read_only() and not c.logged_in())
	c.url = "https://127.0.0.1:9"
	c.key = "x"
	c.access_token = "x"
	c.refresh_token = "x"
	c._expires = Time.get_unix_time_from_system() + 3600.0
	for m in ["POST", "PATCH", "PUT", "DELETE"]:
		var r := await c.request(m, "/rest/v1/vehicles", "[]".to_utf8_buffer())
		check("同期: テストからの %s を断る" % m, r["code"] == 0 and c.last_error.contains("テスト中"))
	c.save_settings()
	var cf := ConfigFile.new()
	cf.load(SupabaseClient.SETTINGS)
	check("同期: テストのログインを覚えない", cf.get_value("sync", "refresh_token", "") != "x")
	c.queue_free()


## 1 ファイルの大きさに上限がある Storage のまね
class FakeStorage extends SupabaseClient:
	var files := {}
	## B2 のまね。b2_code が 200 以外なら受付 (Edge Function) がその番号を返す
	var b2 := {}
	var b2_code := 404
	var b2_busy := 0
	var cap := 0
	var posts := 0

	func ensure_session() -> bool:
		return true

	func _store(method: String, path: String) -> Dictionary:
		var out := {"code": b2_code, "body": PackedByteArray(), "json": {}}
		if path.contains("op=list"):
			out["json"] = {"files": b2.keys().map(func(k): return {"name": k})}
		elif path.contains("op=put") == (method == "POST"):
			out["json"] = {"url": "b2://" + path.get_slice("name=", 1)}
		return out

	func request_url(method: String, full: String, body := PackedByteArray()) -> Dictionary:
		var k := full.trim_prefix("b2://")
		if b2_busy > 0:
			b2_busy -= 1
			return {"code": 503, "body": PackedByteArray(), "json": null}
		if method == "PUT":
			posts += 1
			b2[k] = body
			return {"code": 200, "body": PackedByteArray(), "json": null}
		if not b2.has(k):
			return {"code": 404, "body": PackedByteArray(), "json": null}
		return {"code": 200, "body": b2[k], "json": JSON.parse_string(b2[k].get_string_from_utf8()) if k.ends_with(".parts") else null}

	func request(method: String, path: String, body := PackedByteArray(), _headers := {}, _auth := true) -> Dictionary:
		if path.begins_with("/functions/"):
			return _store(method, path)
		if path.ends_with("/list/models"):
			return {"code": 200, "body": PackedByteArray(), "json": files.keys().map(func(k): return {"name": String(k).get_file()})}
		var k := path.get_slice("/models/", 1)
		if method == "POST":
			posts += 1
			if body.size() > cap:
				return {"code": 413, "body": PackedByteArray(), "json": null}
			files[k] = body
			return {"code": 200, "body": PackedByteArray(), "json": null}
		if not files.has(k):
			return {"code": 400, "body": PackedByteArray(), "json": null}
		var b: PackedByteArray = files[k]
		return {"code": 200, "body": b, "json": JSON.parse_string(b.get_string_from_utf8()) if k.ends_with(".parts") else null}


## 縮めても 1 ファイルの上限を超えるモデルは、分けて送り、受け取ってつなぐと元に戻る
func test_sync_big_model() -> void:
	VehicleLibrary.dir_override = "user://test_sync_big"
	var sync := VehicleSync.new()
	root.add_child(sync)
	var c := FakeStorage.new()
	sync.add_child(c)
	c.user_id = "test%d" % Time.get_ticks_usec()
	c.cap = 100000
	sync.client = c
	sync._max_upload = c.cap
	sync._part = 60000
	var raw := Crypto.new().generate_random_bytes(250000)  # 縮まない中身
	var m := VehicleLibrary.store_model("big.glb", "", raw)
	var r := VehicleLibrary.new_record()
	r["name"] = "大きい船"
	r["model"] = m
	VehicleLibrary.save_record(r)
	await sync._upload_missing()  # 設定だけ同期済みで、モデルが送れていなかった船
	check("同期: 上限を超えるモデルを分けて送る", c.files.size() == 6 and sync._failed == "", "%d 個 %s" % [c.files.size(), sync._failed])
	var n := c.posts
	sync._tried.clear()
	await sync._upload_missing()
	check("同期: 送ったモデルは送り直さない", c.posts == n)
	DirAccess.remove_absolute(m["copy"])
	var got := await sync.download_model(m)
	check("同期: 分けたモデルを受け取ると元に戻る", got != "" and FileAccess.get_file_as_bytes(got) == raw)
	DirAccess.remove_absolute(got)
	c.files.erase(sync._model_object(m) + ".p2")
	check("同期: 一部が欠けていたら壊れたモデルを置かない", await sync.download_model(m) == "" and not FileAccess.file_exists(m["copy"]))
	# Android で選んだだけで、拡張子もコピーも無い記録: 元が読めるうちにコピーを作る
	var picked := "user://test_sync_big/msf%3A123"
	var glb := "glTF".to_ascii_buffer() + raw
	var pf := FileAccess.open(picked, FileAccess.WRITE)
	pf.store_buffer(glb)
	pf.close()
	var q := VehicleLibrary.new_record()
	q["model"] = {"name": "msf%3A123", "ext": "", "path": picked, "sha256": FileAccess.get_sha256(picked)}
	VehicleLibrary.save_record(q)
	await sync._adopt_picked()
	var qm: Dictionary = VehicleLibrary.load_record(q["id"])["model"]
	check("同期: 場所だけ覚えた記録にコピーと拡張子を付ける", qm.get("name") == "123.glb" and qm["ext"] == "glb"
		and FileAccess.get_file_as_bytes(String(qm.get("copy", ""))) == glb, str(qm))
	VehicleLibrary.save_record(q)  # 開いたままの画面が古い記録で保存しても戻らない
	check("同期: 直した記録を古い場所で上書きしない", VehicleLibrary.load_record(q["id"])["model"].get("ext") == "glb")
	check("同期: 分かる名前はそのまま使う", ModelPanel.picked_name("オリンピック.zip", picked, glb) == "オリンピック.zip"
		and ModelPanel.picked_name("", "content://a/document/primary%3ADownload%2FShip.glb", glb) == "Ship.glb"
		and ModelPanel.picked_name("No. 2 ship", picked, glb) == "No. 2 ship.glb")
	check("同期: 登録したデバイスにしか無いモデルは理由を出す", await sync.download_model({"sha256": "x", "ext": ""}) == "" and sync.why != "")
	VehicleLibrary.delete_record(q["id"])
	DirAccess.remove_absolute(VehicleLibrary._dir().path_join(q["id"] + ".json"))
	DirAccess.remove_absolute(String(qm.get("copy", "")))
	DirAccess.remove_absolute(picked)
	# B2 が使えるアカウント: B2 だけに置く。まだ引っ越していないものは Storage から読む
	c.files.clear()
	VehicleLibrary.store_model("big.glb", "", raw)
	for i in 2:
		sync._tried.clear()
		sync._b2 = -1
		c.b2_code = 503 if i == 0 else 200
		c.b2_busy = 1
		cf_erase(c.user_id)
		await sync._upload_missing()
		if i == 0:
			check("同期: B2 に繋がらないときは Storage に置かず次に回す", c.files.is_empty() and c.b2.is_empty())
	check("同期: B2 が使えるときは B2 だけに送る (混雑なら送り直す)", c.files.is_empty() and c.b2.size() == 6, "%d / %d" % [c.files.size(), c.b2.size()])
	DirAccess.remove_absolute(m["copy"])
	got = await sync.download_model(m)
	check("同期: B2 から受け取ると元に戻る", got != "" and FileAccess.get_file_as_bytes(got) == raw)
	DirAccess.remove_absolute(m["copy"])
	for k in c.b2:
		c.files[c.user_id + "/" + k] = c.b2[k]
	c.b2.clear()
	got = await sync.download_model(m)
	check("同期: B2 に無いモデルは Storage から受け取る", got != "" and FileAccess.get_file_as_bytes(got) == raw)
	DirAccess.remove_absolute(m["copy"])
	VehicleLibrary.delete_record(r["id"])
	DirAccess.remove_absolute(VehicleLibrary._dir().path_join(r["id"] + ".json"))
	VehicleLibrary.dir_override = ""
	cf_erase(c.user_id)
	sync.queue_free()


func cf_erase(uid: String) -> void:
	var cf := ConfigFile.new()
	cf.load(VehicleSync.UPLOADED)
	if cf.has_section(uid):
		cf.erase_section(uid)
		cf.save(VehicleSync.UPLOADED)


## 前のフライトシムの ZIP を読んで保存し、部品の設定から飛べる機体を作る
class WindyPlane extends Airplane:
	func wind_at(p: Vector3) -> Vector3:
		return Vector3(8, 0, 3) * pow(clampf(p.y, 5.0, 500.0) / 10.0, 0.143)


func _runway_at(x: float, z: float, hdg: float, l: float) -> Airports.Runway:
	var r := Airports.Runway.new()
	var a := Geo.to_latlon(Vector3(x, 0, z))
	var b := Geo.to_latlon(Vector3(x, 0, z) + Vector3(sin(hdg), 0, -cos(hdg)) * l)
	r.lat1 = a.x
	r.lon1 = a.y
	r.lat2 = b.x
	r.lon2 = b.y
	r.h1 = 10.0
	r.h2 = 10.0
	return r


## 自動操縦: 横風の中で離陸して、別の滑走路に降りて止まる
## 前回の飛行の続き: 書いて読んで別の機体に写すと、同じ所を同じ速さで飛び続ける
func test_flight_memory() -> void:
	var path := "user://test_last_flight.cfg"
	FlightMemory.clear(path)
	check("覚え書きが無ければ空", FlightMemory.read(path).is_empty())
	var make := func() -> Airplane:
		var r := AircraftBuilder.build("airliner")
		r[0].free()
		var a := Airplane.new(r[1])
		a.terrain = FlatSea.new()
		root.add_child(a)
		a.set_physics_process(false)
		return a
	var a: Airplane = make.call()
	a.place_in_air(Vector3(1200, 3000, -800), Vector3(1, 0, -1), 180.0)
	a.gear_down = true
	a.stick.x = 0.5
	for i in 120:
		a.step(1.0 / 60.0)
	a.stick.x = 0.0
	var d := FlightMemory.capture(a)
	FlightMemory.write(d, path)
	var e := FlightMemory.read(path)
	check("飛行の様子を書いて読める", e.get("where") == "air" and e.has("plane") and not FileAccess.file_exists(path + ".tmp"), str(e.get("where")))
	var b: Airplane = make.call()
	var p := Geo.to_world(e.lat, e.lon)
	p.y = e.alt
	FlightMemory.apply_air(b, e, p)
	check("同じ場所・速さ・脚", b.global_position.distance_to(a.global_position) < 3.0 and b.linear_velocity.distance_to(a.linear_velocity) < 0.01 and b.gear_down == a.gear_down and absf(b.throttle - a.throttle) < 0.001)
	for i in 600:
		a.step(1.0 / 60.0)
		b.step(1.0 / 60.0)
	check("そのあとも同じように飛ぶ", b.global_position.distance_to(a.global_position) < 60.0 and absf(b.load_factor - a.load_factor) < 0.1,
		"%.1f m ずれ、荷重 %.2f / %.2f" % [b.global_position.distance_to(a.global_position), a.load_factor, b.load_factor])
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("[flight]\nlat=35.0\nlon=")
	f.close()
	check("途中で切れた覚え書きは使わない", FlightMemory.read(path).is_empty())
	FlightMemory.clear(path)
	a.queue_free()
	b.queue_free()
	await process_frame


func test_plane_pilot() -> void:
	for t: String in ["light", "zero", "airliner"]:
		var r := AircraftBuilder.build(t)
		r[0].free()
		var a := WindyPlane.new(r[1])
		a.terrain = FlatLand.new()
		root.add_child(a)
		a.set_physics_process(false)
		a.set_runways([_runway_at(0, 0, 0, 3000)])
		a.place_on_ground(Vector3(0, 0, -60), Vector3.FORWARD, Vector3.ZERO)
		var p := PlanePilot.new()
		p.runways = [_runway_at(-6000, 14000, 2.6, 2500)]
		var ll := Geo.to_latlon(Vector3(-6000, 0, 14000))
		p.lat = ll.x
		p.lon = ll.y
		p.line_p = Vector3.ZERO
		var done: Array = []
		var fpm: Array = []
		p.finished.connect(func(ok): done.append(ok))
		a.touched_down.connect(func(f, _r): fpm.append(f))
		p.begin(a)
		var time := 0.0
		while done.is_empty() and time < 1200.0:
			p.step(a, 1.0 / 60.0)
			a.step(1.0 / 60.0)
			time += 1.0 / 60.0
		var side := 1.0e9
		if p.rw:
			var d := p.rw.dir(p.rw_end)
			var q := a.global_position - p.rw.end(p.rw_end)
			side = absf(q.x * -d.z + q.z * d.x)
		check("自動操縦 %s: 離陸して、滑走路に降りて止まる" % t, done == [true] and side < 8.0 and not fpm.is_empty() and fpm[-1] < 500.0,
			"%.0f 秒、接地 %s ft/分、中心線から %.1f m、やり直し %d 回" % [time, fpm, side, p.tries])
		a.queue_free()
	await process_frame


class FlatSea:
	func height_at(_p: Vector3) -> float:
		return NAN


func _plane_at_sea(s: AircraftSpec) -> Airplane:
	var a := Airplane.new(s)
	a.terrain = FlatSea.new()
	root.add_child(a)
	a.set_physics_process(false)
	return a


## 水上機・飛行艇: 浮いて止まる、水上舵で曲がる、滑走して離水する、着水して止まる
func test_seaplane() -> void:
	for t: String in ["light_float", "rufe", "us2", "emily"]:
		var r := AircraftBuilder.build(t)
		r[0].free()
		var s: AircraftSpec = r[1]
		check("水上機 %s: 予備の浮力がある" % t, s.float_ratio() > 1.8, "重さの %.2f 倍" % s.float_ratio())
		var a := _plane_at_sea(s)
		a.place_on_water(Vector3.ZERO, Vector3.FORWARD)
		var y0 := a.global_position.y
		for i in 480:
			a.step(1.0 / 60.0)
		check("水上機 %s: 浮いて静かに止まる" % t, a.on_water and not a.in_water and absf(a.global_position.y - y0) < 0.06 and a.linear_velocity.length() < 0.05
			and absf(a.info().bank_deg) < 3.0 and absf(a.floats.share - 1.0) < 0.02, "沈み %.2f m、傾き %.1f°" % [a.global_position.y - y0, a.info().bank_deg])
		a.throttle = 0.15
		a.pedal = 1.0
		for i in 900:
			a.step(1.0 / 60.0)
		var h: float = a.info().heading_deg
		check("水上機 %s: 水上舵で右へ曲がる" % t, h > 15.0 and h < 200.0 and a.on_water, "15 秒で %.0f°" % h)
		a.pedal = 0.0
		a.place_on_water(Vector3.ZERO, Vector3.FORWARD)
		a.throttle = 1.0
		var time := 0.0
		var top := 0.0
		while time < 70.0 and a.agl < 5.0 and not a.wrecked:
			a.stick.y = 0.5 if a.ias > s.v_rotate else 0.0
			a.step(1.0 / 60.0)
			time += 1.0 / 60.0
			top = maxf(top, a.info().pitch_deg if a.on_water else 0.0)
		check("水上機 %s: 滑走して離水する" % t, not a.wrecked and not a.on_water and a.agl >= 5.0 and time < 55.0 and top < 14.0,
			"%.0f 秒、%.0f m、水の上での最大の機首 %.1f°" % [time, -a.global_position.z, top])
		a.stick.y = 0.0
		var hit := _splash_down(a, 0.0)
		check("水上機 %s: 着水して止まる" % t, not a.wrecked and a.on_water and hit[0] < 700.0 and hit[1] < 1500.0, "接水 毎分 %.0f フィート、%.0f m" % hit.slice(0, 2))
		if s.retract:
			var bad := _splash_down(a, 1.0)
			check("水上機 %s: 脚を出したまま着水すると、つんのめるか急に止まる" % t, a.wrecked or bad[1] < 0.7 * hit[1], "%.0f m、機首 %.1f°、壊れた %s" % [bad[1], a.info().pitch_deg, a.wrecked])
			a.place_on_ground(Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO, 0.0)
			check("水上機 %s: 車輪もある" % t, s.wheels.size() == 3)
		a.queue_free()
	await process_frame


## 進入して降ろす。[接水の沈み (フィート / 分), 接水から止まるまで [m], 止まった所までの全体の距離]
func _splash_down(a: Airplane, gear: float) -> Array:
	a.place_in_air(Vector3(0, 20, 0), Vector3.FORWARD, a.spec.v_approach)
	a.flaps = 1.0
	a.flap_pos = 1.0
	a.gear_down = gear > 0.5
	a.gear_pos = gear
	a.cmd_on = true
	var fpm := 0.0
	var at := 0.0
	for i in 60 * 80:
		a.cmd_path = -0.05 if a.agl > 7.0 else -0.018
		a.cmd_pitch = Airplane.TRIM_WATER if a.on_water else NAN
		a.throttle = 0.2 if a.agl > 5.0 else 0.0
		var v := a.linear_velocity.y
		a.step(1.0 / 60.0)
		if a.on_water and at == 0.0:
			fpm = -v * 196.85
			at = -a.global_position.z
		if a.wrecked or at > 0.0 and a.linear_velocity.length() < 2.5:
			break
	a.cmd_on = false
	return [fpm, -a.global_position.z - at, -a.global_position.z]


## 自動操縦: 水面から離水して、地点のそばの水面に降りて止まる
func test_seaplane_pilot() -> void:
	for t: String in ["light_float", "us2"]:
		var r := AircraftBuilder.build(t)
		r[0].free()
		var a := WindyPlane.new(r[1])
		a.terrain = FlatSea.new()
		root.add_child(a)
		a.set_physics_process(false)
		a.place_on_water(Vector3.ZERO, Vector3.FORWARD)
		var p := PlanePilot.new()
		var ll := Geo.to_latlon(Vector3(-5000, 0, 16000))
		p.to_point(ll.x, ll.y)
		p.line_d = Vector3(-0.6, 0, -0.8)
		p.find_lane = func(_p):
			var l := _runway_at(-5000, 16000, 2.2, 2200)
			l.id = -1
			l.h1 = 0.0
			l.h2 = 0.0
			return l
		var done: Array = []
		p.finished.connect(func(ok): done.append(ok))
		p.begin(a)
		var time := 0.0
		while done.is_empty() and time < 1200.0:
			p.step(a, 1.0 / 60.0)
			a.step(1.0 / 60.0)
			time += 1.0 / 60.0
		check("自動操縦 %s: 離水して、別の水面に降りて止まる" % t, done == [true] and a.on_water and not a.wrecked and p.dist < 1500.0,
			"%.0f 秒、目的地から %.0f m、%s、やり直し %d 回" % [time, p.dist, p.status(), p.tries])
		a.queue_free()
	await process_frame


## 自分のモデル: 名前でフロート・飛行艇と分かる、部品の設定に直しても浮く、普通の飛行機にもフロートを付けられる
func test_float_fit() -> void:
	check("フロートの名前", FloatFit.is_float("Left_Float") and FloatFit.is_float("主フロート") and not FloatFit.is_float("floating_text") and not FloatFit.is_float("float32"))
	for it in [["light_float", "", 2], ["rufe", "", 3], ["emily", "二式大艇", 3], ["light", "", 2], ["zero", "hull", 3]]:
		var r := AircraftBuilder.build(it[0])
		var v: Node3D = r[0]
		for n in v.get_children():
			if String(n.name).contains("pontoon") or String(n.name).contains("main_float"):
				n.name = "フロート"
		v.name = it[1] if it[1] != "" and it[1] != "hull" else "Plane"
		var ana := AircraftAnalyzer.from_model(v)
		ana.cfg = AircraftAnalyzer.default_cfg()
		ana.cfg["mass_t"] = r[1].mass / 1000.0
		var s := ana.analyze()
		if s.floats.is_empty():
			var tris: PackedVector3Array = s.model_transform * ana._tris
			s.floats = FloatFit.hull(s, tris) if it[1] == "hull" else FloatFit.pontoons(s, tris)
		var c := PlaneConfig.from_spec(s, "x")
		var k := PlaneConfig.to_spec(c, ana)
		v.free()
		var f := k.floats[0]
		check("%s のモデルに浮く物を付ける" % it[0], k.floats.size() == it[2] and k.float_ratio() > 1.5 and absf(f.pos.y - s.floats[0].pos.y) < 0.05,
			"%d 個、浮力 %.1f 倍、段 %s、長さ %.1f+%.1f 幅 %.2f" % [k.floats.size(), k.float_ratio(), f.pos, f.bow, f.aft, f.beam])
		if it[0] in ["light_float", "emily"]:
			check("%s: 車輪の無い水上機になる" % it[0], k.wheels.is_empty())
		var a := _plane_at_sea(k)
		a.place_on_water(Vector3.ZERO, Vector3.FORWARD)
		a.throttle = 1.0
		var time := 0.0
		while time < 90.0 and a.agl < 5.0 and not a.wrecked:
			a.stick.y = 0.55 if a.ias > k.v_rotate else 0.0
			a.step(1.0 / 60.0)
			time += 1.0 / 60.0
		check("%s のモデル: 水面から飛び立つ" % it[0], a.agl >= 5.0 and not a.wrecked, "%.0f 秒、%.0f ノット" % [time, a.info().ias_kn])
		a.queue_free()
	await process_frame


## 上向きのエンジンとヘリ: その場で浮いて止まる、目的地へ飛んで垂直に降りる
func test_plane_vtol() -> void:
	for t in ["ヘリ", "垂直離着陸機", "失速の速い垂直離着陸機"]:
		var r := AircraftBuilder.build("heli" if t == "ヘリ" else "airliner")
		var sp: AircraftSpec = r[1]
		if t != "ヘリ":
			var c := PlaneConfig.from_spec(sp, "vtol")
			if t.begins_with("失速"):
				# 翼に対して重い機体。翼が効かない速さが広いので、その間は噴射で姿勢を保てないと落ちる
				c.modelWeightKg *= 5.0
				for e in c.parts:
					if e.type == "engine":
						e.props.thrustKgf *= 8.0
			c.parts.append({"id": "up", "type": "engine", "name": "上向き", "position": c.cg.duplicate(), "rotation": {"x": 0, "y": 0, "z": 0}, "scale": {"x": 1, "y": 1, "z": 1},
				"props": {"thrustKgf": c.modelWeightKg * 1.4, "spinAxis": "y", "engineKind": "rocket"}})
			sp = PlaneConfig.to_spec(c, AircraftAnalyzer.from_model(r[0]))
		r[0].free()
		var a := WindyPlane.new(sp)
		a.terrain = FlatLand.new()
		root.add_child(a)
		a.set_physics_process(false)
		a.place_on_ground(Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO)
		var h0 := a.global_position.y
		a.lift.start_hover(a)
		for i in 1500:
			a.step(1.0 / 60.0)
		var off := (a.global_position - a.lift.at).length()
		check("%s: 風の中でその場に浮く" % t, off < 1.5 and a.global_position.y > h0 + 3.0 and a.linear_velocity.length() < 0.6, "ずれ %.2f m、速さ %.2f m/s" % [off, a.linear_velocity.length()])
		a.place_on_ground(Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO)
		var p := PlanePilot.new()
		p.vertical = true
		p.vertical_up = true
		var ll := Geo.to_latlon(Vector3(-2500, 0, 9000))
		p.to_point(ll.x, ll.y)
		var done: Array = []
		var fpm: Array = []
		p.finished.connect(func(ok): done.append(ok))
		a.touched_down.connect(func(f, _r): fpm.append(f))
		p.begin(a)
		var time := 0.0
		while done.is_empty() and time < 900.0:
			p.step(a, 1.0 / 60.0)
			a.step(1.0 / 60.0)
			time += 1.0 / 60.0
		check("%s: 目的地へ飛んで、垂直に降りる" % t, done == [true] and p.dist < 4.0 and a.on_ground and not a.wrecked and not fpm.is_empty() and fpm[0] < 300.0,
			"%.0f 秒、目的地から %.1f m、接地 %s ft/分" % [time, p.dist, fpm])
		if t == "垂直離着陸機":
			# 離陸だけ滑走路 / 垂直を選ぶ
			for up in [false, true]:
				a.place_on_ground(Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO)
				p = PlanePilot.new()
				p.vertical = not up
				p.vertical_up = up
				p.to_point(ll.x, ll.y)
				p.begin(a)
				var ran := 0.0
				var seen := {}
				for i in 60 * 400:
					p.step(a, 1.0 / 60.0)
					a.step(1.0 / 60.0)
					seen[p.phase] = true
					if a.on_ground and not seen.has(PlanePilot.Phase.CLIMB):
						ran = Vector2(a.global_position.x, a.global_position.z).length()
					if p.phase == PlanePilot.Phase.HOLD or p.phase == PlanePilot.Phase.DOWN or a.wrecked:
						break
				check("離陸は%s、着陸は%s" % (["垂直", "滑走路式"] if up else ["滑走", "垂直"]), not a.wrecked and (ran < 5.0) == up and seen.has(PlanePilot.Phase.UP) == up and seen.has(PlanePilot.Phase.DOWN) != up, "滑走 %.0f m" % ran)
		a.queue_free()
	await process_frame


## 飛行機が空気に残すもの: 高い空の飛行機雲、音速を超えた瞬間、接地のタイヤの煙
func test_plane_fx() -> void:
	var r := AircraftBuilder.build("airliner")
	r[0].free()
	var a := Airplane.new(r[1])
	a.terrain = FlatLand.new()
	root.add_child(a)
	a.set_physics_process(false)
	var fx := PlaneFx.new()
	a.add_child(fx)
	fx.setup(a, 1)
	var booms := []
	fx.boom.connect(func(): booms.append(1))
	var fly := func(h: float, v: float, n: int) -> int:
		var from := fx.puffs._at
		a.spool = 0.8
		for i in n:
			a.global_position = Vector3(0, h, -v * i / 60.0)
			a.linear_velocity = Vector3(0, 0, -v)
			a.airspeed = v
			fx.update(1.0 / 60.0, a, 0.5, a.global_transform)
		return fx.puffs._at - from
	var low: int = fly.call(2000.0, 200.0, 60)
	var high: int = fly.call(10500.0, 230.0, 60)
	check("飛行機雲は高い空だけ", low == 0 and high > 5, "低い空 %d 粒、高い空 %d 粒" % [low, high])
	fly.call(3000.0, 320.0, 10)
	fly.call(3000.0, 340.0, 10)
	check("音速を超えた瞬間に 1 回", booms.size() == 1, "%d 回" % booms.size())
	# とても速いとき: 帯が前の帯とつながっていて、数も増えすぎない (丸い粒だと横から見えない)
	fly.call(10500.0, 6400.0, 1)
	var fast: int = fly.call(10500.0, 6400.0, 30)
	var ends := []
	for i in 3:
		fx._along("x", Vector3(0, 0, -100.0 * i), Vector3(0, 0, -6000), 100.0, 1.0 / 60.0, 8.0, 5.0, func(p, _age, seg): ends.append([p - seg * 0.5, p + seg * 0.5]))
	var joined: bool = ends.size() == 2 and (ends[0][1] as Vector3).distance_to(ends[1][0]) < 0.01
	check("速くても飛行機雲が途切れない", joined and fast >= 30 and fast <= 60, "%d 粒" % fast)
	a.on_ground = true
	var tyre: int = fly.call(10.0, 70.0, 20)
	check("接地でタイヤの煙", tyre > 5, "%d 粒" % tyre)
	# 音: 原点が移っても機体から離れず、近くでも上限まで大きくならず、出口で割れを抑える
	var snd := PlaneSound.new()
	root.add_child(snd)
	PlaneSound._build()
	a.airspeed = 300.0
	a.global_position = Vector3(0, 3000, -9000)
	a.reset_physics_interpolation()
	snd.update(a, true)
	var from_plane := snd.global_position.distance_to(a.global_position)
	var old := [Geo.origin_lat, Geo.origin_lon]
	var sh := Geo.rebase(a.global_position)
	a.geo_rebase(sh)
	snd.geo_rebase(sh)
	from_plane = maxf(from_plane, snd.global_position.distance_to(a.global_position))
	Geo.origin_lat = old[0]
	Geo.origin_lon = old[1]
	check("音の場所が機体から離れない", from_plane < 0.1, "%.2f m" % from_plane)
	var wind: AudioStreamPlayer3D = snd._loops["wind"]
	check("近くの音も元の大きさ + 3 dB まで", wind.playing and is_equal_approx(wind.max_db, wind.volume_db + EngineVoice.NEAR_DB))
	GameSettings._limit_master()
	GameSettings._limit_master()
	var lims := range(AudioServer.get_bus_effect_count(0)).filter(func(i): return AudioServer.get_bus_effect(0, i) is AudioEffectHardLimiter)
	check("音の割れを抑える仕掛けは 1 つだけ", lims.size() == 1)
	snd.queue_free()
	a.queue_free()
	await process_frame


## 飛行機の計器の文字: 長い空港名や大きな数字でも、最後まで見えること
func test_flight_hud_text() -> void:
	var f := ThemeDB.fallback_font
	var wide := func(t: String, n: int) -> float: return f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, n).x
	var n := FlightHud.fit_size(f, "-123450 ft/min", 95.0, 18)
	check("大きな数字は字を小さくして収める", n < 18 and n >= 6 and wide.call("-123450 ft/min", n) <= 95.0, "%d" % n)
	check("入るときは元の大きさ", FlightHud.fit_size(f, "+0", 95.0, 18) == 18)
	var nm := "Hartsfield Jackson Atlanta International Airport"
	var t := FlightHud.shorten(f, "AUTO %s 11234 km" % nm, nm, 300.0, 16)
	check("長い空港名は名前だけ縮めて、距離は残す", t.ends_with("… 11234 km") and wide.call(t, 16) <= 300.0, t)
	for sz: Vector2 in [Vector2(1260, 540), Vector2(960, 540), Vector2(700, 540), Vector2(540, 1100), Vector2(400, 800)]:
		var ail := FlightHud.ail_rect(1.0, sz)
		var grid := GridContainer.new()
		var bw := FlightHud.place_box(grid, 19, 102.0, 230.0, 1.0, sz)
		var rows := ceili(19.0 / grid.columns)
		check("右手のレバーは画面の右側 %s" % sz, ail.get_center().x > sz.x * 0.5 and ail.position.x >= 80.0 and ail.end.x <= sz.x - 80.0)
		check("旋回ボタンと重ならない %s" % sz, not ail.intersects(Rect2(90, sz.y - 70, 190, 54)))
		check("ボタンの表はレバーの上 %s" % sz, grid.position.y + rows * 46 - 6 <= ail.position.y and grid.position.x + bw <= sz.x and grid.position.y >= 0.0)
		grid.free()
	check("短い名前はそのまま", FlightHud.shorten(f, "Kobe 3 km", "Kobe", 300.0, 16) == "Kobe 3 km")


## 飛行機の設定の画面の計算: 重心の決め方、推力合わせ、仮の形と炎
func test_plane_config() -> void:
	var built := AircraftBuilder.build("airliner")
	var c := PlaneConfig.from_spec(built[1], "test")
	var ana := AircraftAnalyzer.from_model(built[0])
	c.cg.z = PlaneConfig.num(c.cg.z) + 3.0
	PlaneConfig.cg_from_wings(c)
	var s := PlaneConfig.to_spec(c, ana)
	check("cg from wings is stable", s.margin > 0.02 and s.margin < 0.5, "margin %.2f" % s.margin)
	for p: Dictionary in c.parts:
		p.props.proxyInFlight = true
		if p.type == "engine":
			p.props.engineKind = "rocket"
	s = PlaneConfig.to_spec(c, ana)
	check("proxy shapes for parts", s.proxies.size() > 8, str(s.proxies.size()))
	var a := Airplane.new(s)
	a.set_visual(Node3D.new())
	a.spool = 1.0
	a.extras.update(0.01, a)
	var lit: int = a.extras._flames.filter(func(f): return f[1].visible).size()
	check("rocket flames at full power", lit == s.engines.size())
	var lamps: Array = a.extras._light._lamps
	var sum := func(): return lamps.reduce(func(v, l): return v + (l[0].light_energy if l[0].visible else 0.0), 0.0)
	var full: float = sum.call()
	check("rocket flames light the airframe", full > 0.0 and lamps.size() <= FlameLight.MAX_LIGHTS[2], "%.1f / %d" % [full, lamps.size()])
	var pts := [{"pos": Vector3.ZERO, "color": Color.WHITE, "w": 1.0, "by": {0: 1.0}}, {"pos": Vector3(1, 0, 0), "color": Color.WHITE, "w": 3.0, "by": {1: 3.0}}, {"pos": Vector3(9, 0, 0), "color": Color.WHITE, "w": 2.0, "by": {0: 2.0}}]
	var mg := FlameLight.merge(pts, 2)
	check("flame lights merge by strength", mg.size() == 2 and mg[0].pos.is_equal_approx(Vector3(0.75, 0, 0)) and mg[0].w == 4.0)
	a.spool = 0.0
	a.extras.update(0.01, a)
	check("no flame when idle", not a.extras._flames[0][1].visible)
	check("no flame light when idle", sum.call() == 0.0)
	a.free()
	built[0].free()


## 推力がとても大きい機体 (サンダーバード 1 号): 輪に並ぶノズルの推力が自動でそろい、推力線が重心を通り、手を離しても速さで勝手に引き起こさない
func test_plane_thrust_line() -> void:
	var c := PlaneConfig.from_spec(AircraftBuilder.build("airliner")[1], "test")
	c.parts = c.parts.filter(func(p): return p.type != "engine")
	c["modelMaxSpeedValue"] = 10.0
	c["modelMaxSpeedUnit"] = "mach"
	var kg := PlaneConfig.num(c.modelWeightKg)
	var mi := PlaneConfig.model_basis(c).inverse()
	for q in [[0, 0, 1], [0, -2, 2], [0, 2, 2], [-2, 0, 2], [2, 0, 2]]:
		var p := PlaneConfig.new_part(c, "engine")
		p["position"] = PlaneConfig.d3(PlaneConfig.v3(c.cg) + mi * Vector3(q[0], q[1] + 0.4, 14.0))
		p["props"] = {"thrustKgf": kg, "spinAxis": "z", "engineKind": "rocket", "engineGroup": q[2]}
	# 本人の設定と同じ形: 1 発だけにグループの最高速があり、その 1 発だけ推力がけた違い
	var ring: Array = c.parts.slice(-4)
	ring[0].props.merge({"groupMaxSpeedValue": 5.0, "thrustKgf": kg * 4.0}, true)
	var gs := PlaneConfig.thrust_groups(c)
	check("group speed belongs to the whole group", gs.size() == 2 and gs[2].list.size() == 4 and is_equal_approx(gs[2].v, 1700.0) and is_equal_approx(gs[1].v, 3400.0))
	PlaneConfig.share_thrust(c, gs[2].list, 4000.0)
	check("ring of nozzles gets equal thrust", ring.all(func(p): return p.props.thrustKgf == 1000.0), str(ring.map(func(p): return p.props.thrustKgf)))
	for p in ring:
		p.props.thrustKgf = kg
	var s := PlaneConfig.to_spec(c, null)
	var m := Vector3.ZERO
	for e in s.engines:
		m += e.pos.cross(e.dir * e.thrust)
	check("strong engines push through the centre of gravity", absf(m.x / s.inertia.x) < 0.01, "%.3f rad/s2" % (m.x / s.inertia.x))
	for hold in [true, false]:
		var a := Airplane.new(s)
		root.add_child(a)
		a.set_physics_process(false)
		a.control = Airplane.Ctl.DIRECT
		a.assist = false
		a.hold_attitude = hold
		a.place_in_air(Vector3(0, 9000, 0), Vector3.FORWARD, 350.0)
		var v0 := a.airspeed
		var most := 0.0
		a.throttle = 1.0
		for i in 60 * 10:
			a.step(1.0 / 60.0)
			most = maxf(most, absf(a.load_factor - 1.0))
		check("no pull-up by itself while speeding up (hold %s)" % hold, a.airspeed > v0 * 1.8 and most < 1.0, "%.0f -> %.0f m/s, %.2f G off" % [v0, a.airspeed, most])
		a.free()


## 前輪式の機体の尾の下に補助の脚があっても (コンコルド)、尾輪式と間違えて尻もちをつかない。いっぱいに引いて離陸しても尾で壊れない
func test_tail_bumper() -> void:
	var built := AircraftBuilder.build("airliner")
	var c := PlaneConfig.from_spec(built[1], "test")
	var ana := AircraftAnalyzer.from_model(built[0])
	var s0 := PlaneConfig.to_spec(c, ana)
	var nose: Dictionary = c.parts.filter(func(p): return p.type == "landing_gear" and p.props.gearPosition == "nose")[0]
	var tail: Dictionary = nose.duplicate(true)
	tail.id = "bumper"
	tail.position.z = PlaneConfig.num(c.cg.z) + 0.36 * s0.length
	tail.position.y = PlaneConfig.num(nose.position.y) + 2.0
	c.parts.append(tail)
	var s := PlaneConfig.to_spec(c, ana)
	check("尾の補助の脚は尾輪と数えない", not s.tail_dragger and s.wheels.size() == s0.wheels.size() and s.hull.size() == s0.hull.size() + 1, "%d 輪" % s.wheels.size())
	var a := Airplane.new(s)
	a.terrain = FlatLand.new()
	root.add_child(a)
	a.set_physics_process(false)
	a.control = Airplane.Ctl.DIRECT
	a.place_on_ground(Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO)
	a.brake = true
	for i in 300:
		a.step(1.0 / 60.0)
	var rest: float = a.info().pitch_deg
	check("駐機中に水平", absf(rest) < 2.0, "%.1f°" % rest)
	a.brake = false
	a.throttle = 1.0
	for i in 60 * 60:
		a.stick.y = 1.0 if a.on_ground and a.airspeed > 0.7 * s.stall_flap else 0.0
		a.step(1.0 / 60.0)
		if a.agl > 40.0:
			break
	check("いっぱいに引いて離陸しても尾で壊れない", a.agl > 40.0 and not a.wrecked, "高さ %.0f m、機首 %.1f°、尾が着く角度 %.1f°" % [a.agl, a.info().pitch_deg, rad_to_deg(s.tail_angle())])
	a.queue_free()
	built[0].free()
	await process_frame


func test_flight_sim_pack() -> void:
	VehicleLibrary.dir_override = "user://test_vehicles"
	for t: String in ["light", "zero", "airliner"]:
		var r := AircraftBuilder.build(t)
		var real: AircraftSpec = r[1]
		var c := PlaneConfig.from_spec(real, t)
		c["name"] = "引き継ぎ " + t
		c["modelFile"] = "model.glb"
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		for n: Node in r[0].find_children("*", "", true, false):
			n.owner = r[0]
		doc.append_from_scene(r[0], st)
		var path := "user://test_pack.zip"
		var z := ZIPPacker.new()
		z.open(path)
		for f in [["pack.json", "{}".to_utf8_buffer()], ["aircraft/a/config.json", JSON.stringify(c).to_utf8_buffer()], ["aircraft/a/model.glb", doc.generate_buffer(st)]]:
			z.start_file(f[0])
			z.write_file(f[1])
			z.close_file()
		z.close()
		var got := FlightSimPack.import_zip(path) if FlightSimPack.is_pack(path) else {"records": [], "skipped": []}
		check("フライトシムの ZIP %s: 読んで保存する" % t, got.records.size() == 1 and got.records[0].name == "引き継ぎ " + t)
		if got.records.is_empty():
			continue
		var again := FlightSimPack.import_zip(path)
		check("フライトシムの ZIP %s: 読み直すと置き換わる" % t, again.records[0].id == got.records[0].id)
		var s := PlaneConfig.to_spec(got.records[0].plane.build, AircraftAnalyzer.from_model(r[0]))
		check("フライトシムの ZIP %s: 重さ・翼・舵が同じ" % t, s != null and absf(s.mass / real.mass - 1.0) < 0.01 and absf(s.wing_area() / real.wing_area() - 1.0) < 0.03
			and s.surfaces.size() == real.surfaces.size() and s.engines.size() == real.engines.size())
		if s:
			var a := Airplane.new(s)
			a.terrain = FlatLand.new()
			root.add_child(a)
			a.set_physics_process(false)
			a.place_on_ground(Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO)
			a.throttle = 1.0
			for i in 60 * 50:
				a.stick.y = clampf((8.0 - a.info().pitch_deg) * 0.15, -0.5, 0.6) if a.ias > a.spec.v_rotate else 0.0
				a.step(1.0 / 60.0)
				if a.agl > 30.0:
					break
			check("フライトシムの ZIP %s: 離陸できる" % t, a.agl > 30.0 and not a.wrecked and absf(a.info().bank_deg) < 5.0, "%.0f m 先で高さ %.0f m" % [-a.global_position.z, a.agl])
			a.queue_free()
		VehicleLibrary.delete_record(got.records[0].id)
		DirAccess.remove_absolute(path)
		r[0].free()
	VehicleLibrary.dir_override = ""
	await process_frame


## 前のお船シムの設定: まとめた .zip と 1 隻の .json から引き継ぐ。大きさ・喫水線・向き・位置が前の画面のとおりになる
func test_ship_sim_carry() -> void:
	VehicleLibrary.dir_override = "user://test_vehicles"
	# 船首が +X を向いた長さ 24 の船体 (前のシムでは -90 度回して +Z に向ける)。船首は細く、船尾は四角い
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var secs := []
	for i in 13:
		var h := 1.5 * clampf((12.0 - i) / 6.0, 0.02, 1.0)
		var x := -9.0 + 2.0 * i
		secs.append([Vector3(x, 3, -h), Vector3(x, -1, -h), Vector3(x, -1, h), Vector3(x, 3, h)])
	for i in 12:
		for k in 4:
			var q := [secs[i][k], secs[i + 1][k], secs[i + 1][(k + 1) % 4], secs[i][(k + 1) % 4]]
			for j in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(q[j])
	for sec: Array in [secs[0], secs[12]]:
		for j in [0, 1, 2, 0, 2, 3]:
			st.add_vertex(sec[j])
	var src := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	src.add_child(mi)
	mi.owner = src
	var doc := GLTFDocument.new()
	var gs := GLTFState.new()
	doc.append_from_scene(src, gs)
	var glb := doc.generate_buffer(gs)
	src.free()
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(glb)
	var id := hash.finish().hex_encode().left(32)
	# 数字は画面の入力欄から取った文字で入っている
	var cfg := {"version": 2, "shipName": "引き継ぎ丸", "modelRef": {"id": id, "name": "ship.glb"},
		"physics": {"scale": "240", "maxSpeed": "21.5", "turningRadiusFactor": "3.5", "waterlineOffsetY": "0.1", "draftOffset": "2"},
		"model": {"offx": "0", "offy": "0.3", "offz": "-1.5", "roty": "-90", "mscale": "1"}, "cg": {"x": "0", "y": "0.2", "z": "0"},
		"funnels": {"symmetry": true, "list": [{"x": 0.0, "y": 1.8, "z": 1.0, "rx": 0.2, "ry": 1.0}, {"x": 0.3, "y": 1.8, "z": -1.0, "rx": 0.2, "ry": 1.0}]},
		"smoke": {"color": "black", "density": "0.6", "speed": "1"},
		"viewpoints": {"fixed": {"bow": {"x": 0, "y": 3, "z": 10}, "sternBridge": {"x": 0, "y": 2, "z": -4}}, "lookouts": [{"x": 0.5, "y": 3.0, "z": 2.0, "name": "マスト"}]},
		"navlights": {"enabled": true, "sideX": "0.7", "sideY": "2.2", "sideZ": "2.5"},
		"mooring": {"items": [{"type": "bitt", "x": 0.5, "y": 1.8, "z": 4.0, "rot": 90, "size": 1.5, "color": "grey", "sym": true}]},
		"sound": {"horns": [{"type": "steam_single", "notes": ["Bb2"], "main": true, "x": 0, "y": 3, "z": 1.2}], "engines": [{"type": "combined", "volume": 0.8, "x": 0, "y": 0, "z": -1}]},
		"bridge": {"telegraph": "queenmary", "wheel": "buttons", "bell": "gong"},
		"maneuver": {"thrusters": [{"at": 0.9, "kW": 800}, {"at": 0.8, "kW": 700}]},
		"engines": {"split": true, "conf": {"a": {"astern": true}, "b": {"astern": false}, "c": {"astern": true}}},
		"watertight": {"tN": 3, "tz": [-0.6, 0.0, 0.5], "lN": 0}}
	var cfg2: Dictionary = cfg.duplicate(true)
	cfg2.shipName = "モデルなし丸"
	cfg2.modelRef = {"embedded": true, "name": "x.obj"}
	var path := "user://test_ships.zip"
	var z := ZIPPacker.new()
	z.open(path)
	var man := {"format": ShipSimPack.FORMAT, "ships": [{"name": "引き継ぎ丸", "file": "ships/a.json", "model": {"id": id, "file": "models/%s/ship.glb" % id}},
		{"name": "モデルなし丸", "file": "ships/b.json", "model": {"embedded": true}}]}
	for f in [["manifest.json", JSON.stringify(man).to_utf8_buffer()], ["ships/a.json", JSON.stringify(cfg).to_utf8_buffer()],
			["ships/b.json", JSON.stringify(cfg2).to_utf8_buffer()], ["models/%s/ship.glb" % id, glb]]:
		z.start_file(f[0])
		z.write_file(f[1])
		z.close_file()
	z.close()
	var p := ModelPanel.new()
	root.add_child(p)
	var t := p.carry_tab
	check("お船シム: .zip を見分ける", t.take(path, PackedByteArray(), "test_ships.zip") and t.entries.size() == 2)
	check("お船シム: モデルの無い船は選ばれていない", t.entries[0].on and not t.entries[1].on)
	check("お船シム: 引き継ぎのページが開く", p.tabs.get_current_tab_control().name == "引き継ぎ", p.tabs.get_current_tab_control().name)
	await t.run()
	var r := VehicleLibrary.load_record(t.entries[0].target)
	check("お船シム: 船ができる", r.get("name", "") == "引き継ぎ丸", t._status.text)
	if r.is_empty():
		p.queue_free()
		VehicleLibrary.dir_override = ""
		return
	# 保存した記録から船を作り直して、前の画面の寸法 (240 m ÷ 12 = 1 あたり 20 m) と比べる
	var node := ModelLoader.load_model(VehicleLibrary.model_path(r.model))
	var a := HullAnalyzer.from_model(node)
	ModelPanel._set_analyzer(a, ModelPanel.want_from_record(r))
	var s := a.analyze()
	node.free()
	var mt := s.model_transform
	check("お船シム: 全長と速力", absf(s.length_overall - 240.0) < 0.5 and absf(r.ship.max_speed_kn - 21.5) < 0.01, "%.2f m" % s.length_overall)
	# 船底は 0.3 - 1 × 0.5 = -0.2、喫水線は 0.1 + 2 m ÷ 20 = 0.2。差 0.4 × 20 = 8 m
	check("お船シム: 喫水線", absf(s.draft - 8.0) < 0.15, "%.2f m" % s.draft)
	var at := func(v) -> Vector3: return mt * Fittings.v3(v)
	var look: Dictionary = r.views.filter(func(v): return v.name == "マスト")[0]
	check("お船シム: 煙突 (左右対称の分も)", r.funnels.size() == 3 and absf(r.funnels[0].height - 20.0) < 0.1 and absf(r.funnels[0].diameter - 8.0) < 0.1 and r.funnels[0].type == "coal")
	# 前のシムは左舷が +X・船首が +Z、こちらは右舷が +X・船首が -Z
	check("お船シム: 位置の関係", (at.call(look.pos) - at.call(r.funnels[0].base)).distance_to(Vector3(-10, 24, -20)) < 0.1, str(at.call(look.pos) - at.call(r.funnels[0].base)))
	check("お船シム: 高さは喫水線から", absf(at.call(look.pos).y - 2.8 * 20.0) < 0.2 and absf(at.call(look.pos).x + 10.0) < 0.2)
	check("お船シム: 視点は船首を向く。動かしていない視点は入れない", (mt.basis * Fittings.v3(look.dir)).normalized().distance_to(Vector3.FORWARD) < 0.01 and r.views.size() == 2)
	check("お船シム: 船首の向き", at.call([15, 0, 0]).z < at.call([-9, 0, 0]).z)
	check("お船シム: 汽笛・機関・テレグラフ", r.gear.horn_type == "steam_single" and r.gear.horn_custom == [46.0] and r.gear.engine_type == "combined" and r.gear.telegraph == "queenmary" and r.gear.wheel == "classic" and r.gear.bell == "gong", str(r.gear))
	check("お船シム: スラスター・軸・旋回径", r.thrusters.bow and r.thrusters.bow_kw == 1500.0 and not r.thrusters.stern and r.screws.split and r.screws.no_astern == [false, true, false] and r.turn_diameter == 7.0)
	check("お船シム: 水密区画", r.bulkheads.n == 4 and is_equal_approx(r.bulkheads.cuts[0], 0.25) and is_equal_approx(r.bulkheads.cuts[2], 0.8))
	var kinds: Array = r.fittings.map(func(f): return f.kind)
	check("お船シム: 航海灯・ビット・汽笛の位置", kinds == ["nav_side", "bitt", "horn", "engine"], str(kinds))
	var bitt := Fittings.pose(r.fittings[1], mt)
	check("お船シム: ビットの向き", absf(bitt.basis.x.z) > 0.99 and bitt.basis.y.y > 0.99)
	# 1 隻の設定だけの .json: 同じ船に当てはまる。もうある項目は残り、上書きにすると変わる
	cfg.physics.maxSpeed = "30"
	cfg.funnels.list = [{"x": 0.0, "y": 1.8, "z": 0.0, "rx": 0.2, "ry": 1.0}]
	var one := JSON.stringify(cfg).to_utf8_buffer()
	check("お船シム: .json を見分ける", t.take("", one, "a.json") and t.entries.size() == 1 and t.entries[0].target == r.id and t.entries[0].on)
	await t.run()
	var r2 := VehicleLibrary.load_record(r.id)
	check("お船シム: もうある設定は残す", r2.funnels.size() == 3 and r2.ship.max_speed_kn == r.ship.max_speed_kn and r2.fittings.size() == r.fittings.size() and r2.views.size() == 2)
	t.take("", one, "a.json")
	t.keep.button_pressed = false
	await t.run()
	r2 = VehicleLibrary.load_record(r.id)
	check("お船シム: 上書き", r2.funnels.size() == 1 and absf(r2.ship.max_speed_kn - 30.0) < 0.01 and r2.fittings.size() == r.fittings.size() and absf(r2.ship.length_m - r.ship.length_m) < 0.5 and absf(r2.ship.draft_m - r.ship.draft_m) < 0.1 and r2.ship.flip_bow == r.ship.flip_bow)
	t.undo()
	r2 = VehicleLibrary.load_record(r.id)
	check("お船シム: 取り消す", r2.funnels.size() == 3 and absf(r2.ship.max_speed_kn - 21.5) < 0.01)
	check("お船シム: 関係ない .json や .zip は受け取らない", not t.take("", "{\"a\": 1}".to_utf8_buffer(), "b.json") and not t.take("", "PK00".to_utf8_buffer(), "b.zip"))
	# フライトシムの設定だけの .json も、保存した飛行機に当てはめられる
	var pl := VehicleLibrary.new_record("plane")
	pl.name = "試験機"
	VehicleLibrary.save_record(pl)
	t._waiting = true
	var pc := {"name": "試験機", "parts": [], "modelWeightKg": 1000}
	check("引き継ぎ: フライトシムの .json", t.take("", JSON.stringify(pc).to_utf8_buffer(), "p.json") and t.entries[0].target == pl.id)
	await t.run()
	check("引き継ぎ: 飛行機に入る", VehicleLibrary.load_record(pl.id).get("plane", {}).get("build", {}).get("modelWeightKg", 0) == 1000)
	VehicleLibrary.delete_record(pl.id)
	VehicleLibrary.delete_record(r.id)
	DirAccess.remove_absolute(path)
	p.queue_free()
	VehicleLibrary.dir_override = ""
	await process_frame


## 「右上」のように位置しか名前にないボーンの尾翼: 上下の左右 4 枚は昇降舵、左右の上下 4 枚は方向舵 (サンダーバード 1 号の形)。
## 骨組みの名前はどちらも「エレベーター」で、当てにならない
## 細かく分かれた脚のモデル (747): 256 面を超えても部品が消えない・部屋の内側は動かない・真ん中寄りの脚は前へ畳む
func test_gear_model() -> void:
	var im := ImporterMesh.new()
	var mats := [StandardMaterial3D.new(), StandardMaterial3D.new()]
	for i in 300:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(i, 0, 0), Vector3(i, 1, 0), Vector3(i, 0, 1)])
		a[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, a, [], {}, mats[i % 2])
	ModelLoader._join_surfaces(im)
	var tri: PackedVector3Array = im.get_mesh().get_faces()
	var last := false
	for p in tri:
		last = last or p.x == 299.0
	check("no part lost over 256 surfaces", im.get_surface_count() == 2 and tri.size() == 900 and last and im.get_surface_material(1) == mats[1],
		"%d surfaces, %d points" % [im.get_surface_count(), tri.size()])
	var vis := Node3D.new()
	for g: Array in [["gear_wing", Vector3(3.9, -2, 0), Vector3(1, 4.6, 2)], ["gear_body", Vector3(2.1, -2, 3), Vector3(1, 4.6, 2)], ["gear_well", Vector3(0, -0.5, 0), Vector3(6.8, 1, 3)],
			["hull", Vector3(0, 2, 0), Vector3(5, 5, 60)]]:
		var mi := MeshInstance3D.new()
		mi.name = g[0]
		var bx := BoxMesh.new()
		bx.size = g[2]
		if g[0] == "hull":
			bx.subdivide_depth = 20
		mi.mesh = ArrayMesh.new()
		mi.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bx.get_mesh_arrays())
		mi.position = g[1]
		vis.add_child(mi)
	var plane := Airplane.new()
	plane.add_child(vis)
	var spec := AircraftSpec.new()
	spec.span = 60.0
	var pp := PlaneParts.new()
	pp.setup(plane, vis, spec)
	var ax := {}
	for p: Dictionary in pp.parts:
		ax[String(p.node.name)] = p.axis
	check("gear folds clear of the other side, well stays", ax == {"gear_wing": Vector3(0, 0, -1), "gear_body": Vector3(1, 0, 0)}, str(ax))
	# 1 本の脚を何本もの骨が動かす: 名前が「ボーン.001」でも、同じ軸でひとかたまりに畳む
	var sk := Skeleton3D.new()
	vis.add_child(sk)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var skin := Skin.new()
	for b in 3:
		sk.add_bone(["ノーズギア", "ボーン", "ボーン.001"][b])
		sk.set_bone_rest(b, Transform3D(Basis(), Vector3(0, -b, -25 + b)))
		sk.set_bone_pose_position(b, Vector3(0, -b, -25 + b))
		skin.add_bind(b, sk.get_bone_global_rest(b).affine_inverse())
		for v in [Vector3(0.3, 0, 0), Vector3(-0.3, 0, 0), Vector3(0, -1.5, 0), Vector3(0.3, -1, 0), Vector3(-0.3, -1, 0), Vector3(0, 0, 0.4)]:
			st.set_bones(PackedInt32Array([b, 0, 0, 0]))
			st.set_weights(PackedFloat32Array([1, 0, 0, 0]))
			st.add_vertex(v + Vector3(0, -b, -25 + b))
	var leg := MeshInstance3D.new()
	leg.name = "GEAR_nose"
	leg.mesh = st.commit()
	leg.skin = skin
	sk.add_child(leg)
	leg.skeleton = NodePath("..")
	pp = PlaneParts.new()
	pp.setup(plane, vis, spec)
	var nose := pp.parts.filter(func(p): return p.has("sk"))
	check("bones of one leg fold together", nose.size() == 3 and nose.all(func(p): return p.kind == "gear" and p.pivot == nose[0].pivot and p.axis == Vector3(1, 0, 0)),
		str(nose.map(func(p): return [p.key, p.pivot, p.axis])))
	# フラップの骨は、部品が片寄っていても前後の軸のまわりに倒さない
	var slab := PackedVector3Array()
	for x in 8:
		for z in 8:
			slab.append(Vector3(1.0 + x * 0.6, 0, z * 0.2))
	var h := PlaneParts._swing(slab, Transform3D.IDENTITY, -1, true, true)
	check("flap hinge runs across", not h.is_empty() and absf(h.axis.x) > absf(h.axis.z), str(h))
	plane.free()


func test_plane_bones() -> void:
	var vis := Node3D.new()
	for side in [0, 1]:   # 0: 胴体の上と下に横向きの板、1: 胴体の右と左に縦向きの板
		var arm := Node3D.new()
		arm.name = "エレベーター_%d" % side
		vis.add_child(arm)
		var sk := Skeleton3D.new()
		arm.add_child(sk)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var skin := Skin.new()
		for nm: String in ["右上", "右下", "左上", "左下"]:
			var r := 1.0 if nm.contains("右") else -1.0
			var u := 1.0 if nm.contains("上") else -1.0
			var at := Vector3(0, 6.0 * u, 6) if side == 0 else Vector3(6.0 * r, 0, 6)
			var out := (Vector3(r, 0, 0.6) if side == 0 else Vector3(0, u, 0.6)).normalized()   # 後退した蝶番 = ボーンの Y
			var thin := Vector3.UP if side == 0 else Vector3.RIGHT
			var xf := Transform3D(Basis(out.cross(thin), out, thin), at)
			if xf.basis.determinant() < 0.0:
				xf.basis.x = -xf.basis.x
			var b := sk.add_bone(nm)
			sk.set_bone_rest(b, xf)
			skin.add_bind(b, xf.affine_inverse())
			var back := Vector3(0, 0, 1)
			for i in 6:
				for v: Vector2 in [Vector2(0, i), Vector2(1, i), Vector2(1, i + 1), Vector2(0, i), Vector2(1, i + 1), Vector2(0, i + 1)]:
					st.set_bones(PackedInt32Array([b, 0, 0, 0]))
					st.set_weights(PackedFloat32Array([1, 0, 0, 0]))
					st.set_normal(thin)
					st.add_vertex(at + out * v.y * 0.5 + back * v.x)
		sk.reset_bone_poses()
		var mi := MeshInstance3D.new()
		mi.name = "エレベーター"
		mi.mesh = st.commit()
		mi.skin = skin
		sk.add_child(mi)
		mi.skeleton = NodePath("..")
	var s := AircraftSpec.new()
	for k: String in ["右上", "右下", "左上", "左下"]:
		s.bone_axes[k] = "y"
		s.bone_axes[k + "_1"] = "y" if k != "左下" else "off"
	var a := Airplane.new(s)
	a.add_child(vis)
	root.add_child(a)
	a.process_mode = Node.PROCESS_MODE_DISABLED
	var pp := PlaneParts.new()
	pp.setup(a, vis, s)
	var kinds := {}
	for p: Dictionary in pp.parts:
		kinds[p.key] = p.kind
	check("位置だけの名前のボーンを、形と動きから昇降舵と方向舵に分ける", kinds == {"右上": "elevator", "右下": "elevator", "左上": "elevator", "左下": "elevator",
		"右上_1": "rudder", "右下_1": "rudder", "左上_1": "rudder", "左下_1": "rudder"}, str(kinds))
	for t in [["elevator", Vector3.UP, "機首上げで昇降舵の後ろの縁が 4 枚とも上がる"], ["rudder", Vector3.RIGHT, "右ペダルで方向舵の後ろの縁が右へ振れる"]]:
		a.elevator = 1.0 if t[0] == "elevator" else 0.0
		a.rudder = 1.0 if t[0] == "rudder" else 0.0
		pp.update()
		var ok := true
		var note := ""
		for p: Dictionary in pp.parts:
			var x: Transform3D = p.m * p.sk.get_bone_global_pose(p.bone) * (p.base as Transform3D).affine_inverse() * p.minv
			var d: Vector3 = x * p.center - p.center
			note += "%s %s  " % [p.key, d.snappedf(0.01)]
			if p.kind != t[0] or p.has("still"):
				ok = ok and d.length() < 0.001
			else:
				ok = ok and d.dot(t[1]) > 0.15 and (x * p.pivot).distance_to(p.pivot) < 0.001
		check(t[2], ok, note)
	a.queue_free()
	await process_frame


## 前のフライトシムと同じ操縦のしかた: 直接 (離すと姿勢を保つ)・旋回半径・高度維持
func test_airplane_controls() -> void:
	for t: String in ["light", "zero", "airliner"]:
		var a := _plane_on(t)
		var v := a.spec.vmax * 0.8
		a.assist = false
		a.set_control(Airplane.Ctl.DIRECT)
		a.place_in_air(Vector3(0, 1500, 0), Vector3.FORWARD, v)
		a.stick = Vector2(0.4, 0.25)
		for i in 60:
			a.step(1.0 / 60.0)
		var bent := Vector2(a.info().bank_deg, a.info().pitch_deg)
		a.stick = Vector2.ZERO
		for i in 60:
			a.step(1.0 / 60.0)
		var held := Vector2(a.info().bank_deg, a.info().pitch_deg)
		for i in 60 * 4:
			a.step(1.0 / 60.0)
		var last := Vector2(a.info().bank_deg, a.info().pitch_deg)
		check("操縦 %s: 直接。離すとその姿勢を保つ" % t, bent.x > 5.0 and bent.y > 1.0 and absf(last.x - bent.x) < 5.0 and absf(last.y - bent.y) < 4.0, "%s → %s → %s" % [bent, held, last])
		a.set_control(Airplane.Ctl.RADIUS)
		a.place_in_air(Vector3(0, 1500, 0), Vector3.FORWARD, v)
		a.throttle = 1.0
		a.stick = Vector2(0.5, 0.0)
		var low := 1500.0
		for i in 60 * 12:
			a.step(1.0 / 60.0)
			low = minf(low, a.global_position.y)
		check("操縦 %s: 旋回半径。高さを変えずに曲がる" % t, a.info().bank_deg > 20.0 and absf(a.global_position.y - 1500.0) < 60.0 and low > 1440.0, "傾き %.0f°、高さ %.0f m (最低 %.0f)" % [a.info().bank_deg, a.global_position.y, low])
		a.stick = Vector2.ZERO
		for i in 60 * 10:
			a.step(1.0 / 60.0)
		check("操縦 %s: 旋回半径。離すとまっすぐ飛ぶ" % t, absf(a.info().bank_deg) < 2.0 and absf(a.info().vs_fpm) < 400.0, "傾き %.1f°、%.0f ft/分" % [a.info().bank_deg, a.info().vs_fpm])
		a.set_control(Airplane.Ctl.DIRECT)
		a.place_in_air(Vector3(0, 1500, 0), Vector3.FORWARD, v)
		a.alt_target = 1700.0
		a.alt_hold = true
		a.throttle = 1.0
		for i in 60 * 70:
			a.step(1.0 / 60.0)
		check("操縦 %s: 高度維持" % t, absf(a.global_position.y - 1700.0) < 15.0, "%.0f m" % a.global_position.y)
		a.queue_free()
	await process_frame


## 最高速に上限が無い: 決めた速さまで、高さを保ったまま加速できる
func test_airplane_no_speed_cap() -> void:
	for kn: float in [2500.0, 8000.0, 40000.0]:
		var r := AircraftBuilder.build("zero")
		var an := AircraftAnalyzer.from_model(r[0])
		an.cfg = AircraftAnalyzer.default_cfg()
		an.cfg.power = "rocket"
		an.cfg.vmax_kn = kn
		var s: AircraftSpec = an.analyze()
		r[0].free()
		var a := Airplane.new(s)
		a.terrain = FlatLand.new()
		root.add_child(a)
		a.set_physics_process(false)
		a.place_in_air(Vector3(0, 3000, 0), Vector3.FORWARD, 250.0 if kn < 3000.0 else s.vmax * 0.96)
		a.alt_target = 3000.0
		a.alt_hold = true
		a.throttle = 1.0
		var top := 0.0
		var off := 0.0
		for i in 60 * 100:
			a.step(1.0 / 60.0)
			top = maxf(top, a.linear_velocity.length() * 1.943844)
			off = maxf(off, absf(a.global_position.y - 3000.0))
		check("飛行機: 最高速 %d kt まで出る" % kn, top > kn * (0.93 if kn < 3000.0 else 0.975) and off < 300.0 and absf(a.info().bank_deg) < 5.0, "%.0f kt、高さのずれ %.0f m、傾き %.0f°" % [top, off, a.info().bank_deg])
		a.queue_free()
	await process_frame


## 離陸・上昇・最高速・失速の速さが、実機に近いか
func test_airplane() -> void:
	# 種類: 離陸の滑走 [m]、水平最高速 (指示速度) [kt]、上昇 [ft/分] の範囲
	var want := {"light": [150.0, 400.0, 110.0, 135.0, 500.0], "zero": [100.0, 350.0, 220.0, 270.0, 1800.0], "airliner": [600.0, 1800.0, 480.0, 600.0, 1000.0]}
	for t: String in want:
		var w: Array = want[t]
		var a := _plane_on(t)
		a.place_on_ground(Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO)
		for i in 120:
			a.step(1.0 / 60.0)
		check("飛行機 %s: 地上で静かに止まっている" % t, a.linear_velocity.length() < 0.05 and a.on_ground and not a.wrecked)
		a.throttle = 1.0
		var run := 0.0
		for i in 60 * 60:
			a.stick.y = clampf((8.0 - a.info().pitch_deg) * 0.15, -0.5, 0.6) if a.ias > a.spec.v_rotate else 0.0
			a.step(1.0 / 60.0)
			if not a.on_ground and a.agl > 1.0:
				run = -a.global_position.z
				break
		check("飛行機 %s: 離陸できる" % t, run > w[0] and run < w[1] and absf(a.global_position.x) < 5.0, "%.0f m" % run)
		a.stick.y = 0.0
		a.gear_down = false
		a.flaps = 0.0
		for i in 60 * 15:
			a.step(1.0 / 60.0)
		check("飛行機 %s: 上昇する" % t, a.info().vs_fpm > w[4], "%.0f ft/分" % a.info().vs_fpm)
		a.place_in_air(Vector3(0, 300, 0), Vector3.FORWARD, a.spec.vmax * 0.9)
		for i in 120:
			a.step(1.0 / 60.0)
		check("飛行機 %s: 空中に置くと高さを保つ" % t, absf(a.info().vs_fpm) < 150.0, "%.0f ft/分" % a.info().vs_fpm)
		a.throttle = 1.0
		for i in 60 * 50:
			a.stick.y = clampf((300.0 - a.global_position.y) * 0.004 - a.linear_velocity.y * 0.03, -0.4, 0.4)
			a.step(1.0 / 60.0)
		check("飛行機 %s: 最高速" % t, a.info().ias_kn > w[2] and a.info().ias_kn < w[3], "%.0f kt" % a.info().ias_kn)
		# 補助あり: 出力 0 で引き続けても、失速して転がらない
		a.place_in_air(Vector3(0, 2000, 0), Vector3.FORWARD, a.spec.stall_clean * 1.5)
		a.throttle = 0.0
		var worst := 0.0
		for i in 60 * 25:
			a.stick.y = 1.0
			a.step(1.0 / 60.0)
			worst = maxf(worst, absf(a.info().bank_deg))
		check("飛行機 %s: 補助が失速を防ぐ" % t, worst < 20.0 and a.stalled < 0.4 and a.info().vs_fpm > -4000.0, "傾き %.0f°、%.0f ft/分" % [worst, a.info().vs_fpm])
		a.queue_free()
	await process_frame


## 3° の降下から引き起こして着陸し、止まるまで
func test_airplane_landing() -> void:
	for t: String in ["light", "zero", "airliner"]:
		var a := _plane_on(t)
		var fpm: Array = []
		a.touched_down.connect(func(f, _r): fpm.append(f))
		var v := a.spec.v_approach
		a.place_in_air(Vector3(0, 10.0 + 160.0, 3000.0), Vector3.FORWARD, v * 1.15)
		a.gear_down = true
		a.gear_pos = 1.0
		a.flaps = 1.0
		var down := 0.0
		for i in 60 * 150:
			if fpm.is_empty():
				var path := 10.0 + maxf(a.global_position.z + 100.0, 0.0) * 0.0524
				var sink := clampf((a.global_position.y - path) * 0.1, -2.0, 2.5) + v * 0.0524
				var flare := maxf(0.02 * v * v * 0.35, 6.0)
				if a.agl < flare:
					sink = lerpf(0.5, sink, a.agl / flare)
				a.stick.y = clampf((-sink - a.linear_velocity.y) * 0.12, -0.6, 0.8)
				a.throttle = clampf(a.throttle + (v * 1.08 - a.ias) * 0.0015, 0.0, 1.0) if a.agl > flare else 0.0
			else:
				a.stick.y = 0.0
				a.throttle = 0.0
				a.brake = true
				a.spoiler = true
				down += 1.0 / 60.0
			a.step(1.0 / 60.0)
			if down > 0.0 and a.linear_velocity.length() < 0.5:
				break
		check("飛行機 %s: 着陸して止まれる" % t, not fpm.is_empty() and not a.wrecked and a.linear_velocity.length() < 0.6 and fpm[0] < 600.0,
			"接地 %s ft/分、止まるまで %.0f 秒、横 %.1f m%s" % [fpm, down, a.global_position.x, "、壊れた" if a.wrecked else ""])
		a.queue_free()
	await process_frame


## 内蔵の機体の見た目だけから、翼・尾翼・重心を読み取って、飛べる数字が出るか
func test_aircraft_analyzer() -> void:
	for t: String in ["light", "zero", "airliner"]:
		var r := AircraftBuilder.build(t)
		var real: AircraftSpec = r[1]
		var m := Node3D.new()
		m.add_child(r[0])
		# 後ろ向き・原点ずれのモデルとして渡す
		r[0].transform = Transform3D(Basis(Vector3.UP, PI), Vector3(3, 2, 1))
		var an := AircraftAnalyzer.from_model(m)
		an.cfg = AircraftAnalyzer.default_cfg()
		var s := an.analyze()
		check("機体の形 %s: 翼と尾翼が見つかる" % t, s != null and s.wing() != null and s.tail() != null and s.surfaces.size() == real.surfaces.size())
		if s:
			check("機体の形 %s: 翼の面積・長さ" % t, absf(s.wing_area() / real.wing_area() - 1.0) < 0.15 and absf(s.length / real.length - 1.0) < 0.12,
				"%.1f / %.1f m²" % [s.wing_area(), real.wing_area()])
			var fins := s.surfaces.filter(func(f): return f.kind == "fin")
			check("機体の形 %s: 垂直尾翼は 1 枚" % t, fins.size() == 1)
			var a := Airplane.new(s)
			a.terrain = FlatLand.new()
			root.add_child(a)
			a.set_physics_process(false)
			a.place_in_air(Vector3(0, 1000, 0), Vector3.FORWARD, s.stall_clean * 1.7)
			for i in 60 * 20:
				a.step(1.0 / 60.0)
			check("機体の形 %s: まっすぐ飛ぶ" % t, absf(a.info().bank_deg) < 3.0 and absf(a.global_position.y - 1000.0) < 100.0, "高さ %.0f m" % a.global_position.y)
			a.queue_free()
		m.free()
	await process_frame


## モデルに作ってある航行灯 (Nav_Light_*、Nav_Red など) を、名前で見つけて点ける
func test_nav_lamps() -> void:
	var b := VehicleLights.brightness()
	VehicleLights._brightness = 1.0
	GlowMaterials.set_sun_elevation(-10.0)
	for d: Dictionary in MuseumShips.SHIPS:
		if not d.has("model"):
			continue
		var h := MuseumShips.bundled_model(d, load(d.model))
		var m := h.get_child(0) as Node3D
		var want := m.find_children("Nav_Light_*", "MeshInstance3D", true, false).size()
		var got := NavLamps.find(m, m.transform)
		var ok := got.size() == want and (want == 0) == (h.get_child_count() == 1)
		for l in got:
			var p: Vector3 = l.pos
			ok = ok and (l.kind != "green" or p.x > 1.0) and (l.kind != "red" or p.x < -1.0) and (l.kind != "stern" or p.z > 0.3 * d.L) and l.kind != "white"
		check("航行灯: %s の %d 個が決まりの側に点く" % [d.name, want], ok, str(got))
		h.free()
	var cr: Node3D = (load("res://assets/museum_ships/caroline.glb") as PackedScene).instantiate()
	var on := {}
	for it in WindowGlow.list(cr):
		if it.auto == "nav":
			on[it.key] = it.mats[0]
	var keys := on.keys()
	keys.sort()
	check("航行灯: 灯の面だけが光る (箱・板・羅針儀の球は光らない)", keys == ["Nav_Green", "Nav_Red", "Nav_White"], str(keys))
	WindowGlow.apply(cr, {})
	var red: BaseMaterial3D = on["Nav_Red"]
	check("航行灯: 夜は自分の色で光る", red.emission == NavLamps.RED and red.emission_energy_multiplier > 1.0)
	GlowMaterials.set_sun_elevation(40.0)
	check("航行灯: 昼は消える", red.emission_energy_multiplier == 0.0)
	WindowGlow.apply(cr, {"windows": {"Nav_Red": "off", "White": "off"}})
	check("航行灯: 選んで消せる", NavLamps.find(cr, Transform3D.IDENTITY).all(func(l): return l.kind != "red"))
	WindowGlow.restore(cr)
	check("航行灯: もとに戻せる", NavLamps.find(cr, Transform3D.IDENTITY).is_empty() and not red.has_meta(NavLamps.META))
	cr.free()
	VehicleLights._brightness = b
	await process_frame


## 光る材質になっていない窓 (暗い板・透けるガラス・画像に描いた窓) も、夜に光らせる
func test_window_glow() -> void:
	var b := VehicleLights.brightness()
	VehicleLights._brightness = 1.0
	GlowMaterials.set_sun_elevation(-10.0)
	var hk: Node3D = (load("res://assets/museum_ships/hikawa.glb") as PackedScene).instantiate()
	var by := func(n: Node, plane := false) -> Dictionary:
		var d := {}
		for it in WindowGlow.list(n, plane):
			d[it.key] = it
		return d
	var items: Dictionary = by.call(hk)
	check("窓: 氷川丸は窓・部屋・天井の明かりが光り、船橋の中とガラスは光らない", items.keys().filter(func(k): return items[k].auto == "window") == ["Window", "Interior", "Ceiling_Light"], str(items.keys()))
	WindowGlow.apply(hk, {})
	var w: BaseMaterial3D = items["Window"].mats[0]
	var dark := w.albedo_color
	check("窓: 夜は光る", w.emission_enabled and w.emission_energy_multiplier > 0.3 and w.emission.r > w.emission.b)
	GlowMaterials.set_sun_elevation(40.0)
	check("窓: 昼は消えて、もとの暗いガラスの色", w.emission_energy_multiplier == 0.0 and w.albedo_color == dark)
	GlowMaterials.set_sun_elevation(-10.0)
	WindowGlow.apply(hk, {"windows": {"Window": "off", "White": "window"}, "win_k": 2.0})
	var wh: BaseMaterial3D = items["White"].mats[0]
	check("窓: 自分で選んだ材質が光り、選んで消せる", not WindowGlow.glows_now(w) and wh.emission_enabled and is_equal_approx(wh.emission_energy_multiplier, 2.0 * WindowGlow.ENERGY))
	WindowGlow.restore(hk)
	check("窓: もとに戻せる", not WindowGlow.glows_now(w) and not WindowGlow.glows_now(wh) and not w.has_meta(GlowMaterials.META))
	hk.free()
	# 遊歩甲板の通路の壁は 0.7 の暖色で光り、手前のガラスは透けたまま
	var prom := Node3D.new()
	for nm: String in ["Promenade_Wall", "Promenade_Deck", "Glass"]:
		var pm := StandardMaterial3D.new()
		pm.resource_name = nm
		pm.albedo_color = Color(0.9, 0.9, 0.88)
		var box := BoxMesh.new()
		box.material = pm
		var pi := MeshInstance3D.new()
		pi.mesh = box
		prom.add_child(pi)
	WindowGlow.apply(prom, {})
	items = by.call(prom)
	var pwall: BaseMaterial3D = items["Promenade_Wall"].mats[0]
	check("窓: 遊歩甲板の通路の壁 (Promenade_Wall) が 0.7 の暖色で光り、床とガラスは光らない", items.keys().filter(func(k): return WindowGlow.glows_now(items[k].mats[0])) == ["Promenade_Wall"] and is_equal_approx(pwall.emission_energy_multiplier, 0.7) and pwall.emission.r > pwall.emission.b)
	prom.free()
	# 名前の無いガラス・網・枠、もとから明かりのあるモデル
	var model := Node3D.new()
	var add := func(nm: String, c: Color, clear := false) -> StandardMaterial3D:
		var mi := MeshInstance3D.new()
		mi.mesh = QuadMesh.new()
		mi.position.x = 3.0 * model.get_child_count()
		var m := StandardMaterial3D.new()
		m.resource_name = nm
		m.albedo_color = c
		if clear:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mi.mesh.surface_set_material(0, m)
		model.add_child(mi)
		return m
	add.call("マテリアル.001", Color(0.0, 0.0, 0.0, 0.1), true)
	add.call("Window_Frame", Color.WHITE)
	add.call("JM028_Deck_Winch", Color.WHITE)
	add.call("Translucent_Glass_Gray", Color(0.2, 0.2, 0.2))
	add.call("bridge_window", Color(0.1, 0.1, 0.1))
	var red: StandardMaterial3D = add.call("舷灯", Color.RED)
	red.emission_enabled = true
	red.emission = Color.RED
	items = by.call(model)
	check("窓: 名前の無いガラスと Glass は光らせ、枠・ウインチ・船橋は光らせない", items.keys().filter(func(k): return items[k].auto != "") == ["マテリアル.001", "Translucent_Glass_Gray"], str(items.keys()))
	items = by.call(model, true)
	check("窓: 飛行機の風防は光らせない", items.values().all(func(it): return it.auto == ""))
	WindowGlow.apply(model, {})
	check("窓: 透けるガラスは強めに光らせる", (model.get_child(0).mesh.surface_get_material(0) as BaseMaterial3D).emission_energy_multiplier > 1.5 * WindowGlow.ENERGY)
	WindowGlow.restore(model)
	var lamp: StandardMaterial3D = add.call("電球", Color.WHITE)
	lamp.emission_enabled = true
	lamp.emission = Color(1.0, 0.24, 0.0)
	items = by.call(model)
	check("窓: もとから明かりのあるモデルのガラスはそのまま", items.values().all(func(it): return it.auto == ""))
	# 白い壁に描いた窓と、黒い船体
	var img := Image.create_empty(256, 256, false, Image.FORMAT_RGB8)
	img.fill(Color(0.9, 0.9, 0.9))
	img.fill_rect(Rect2i(0, 128, 256, 128), Color(0.05, 0.05, 0.05))
	img.fill_rect(Rect2i(40, 60, 6, 6), Color(0.05, 0.05, 0.08))
	var wall: StandardMaterial3D = add.call("壁", Color.WHITE)
	wall.albedo_texture = ImageTexture.create_from_image(img)
	WindowGlow.apply(model, {"windows": {"壁": "dark"}})
	var mask := wall.emission_texture.get_image()
	check("窓: 画像の中の窓だけが光る", mask.get_pixel(43, 63).r > 0.9 and mask.get_pixel(100, 63).r == 0.0 and mask.get_pixel(100, 200).r == 0.0 and mask.get_pixel(100, 128).r == 0.0)
	var at := WindowGlow.pick(model, Transform3D.IDENTITY, Vector3(21.0, 0.0, 5.0), Vector3.FORWARD)
	check("窓: 押した所の材質が分かる", at == "壁", at)
	# 光る所を画像で決めた面も、まわりを照らす
	var vis := Node3D.new()
	root.add_child(vis)
	vis.add_child(model)
	lamp.emission_enabled = false
	red.emission_enabled = false
	WindowGlow.apply(model, {"windows": {"壁": "dark", "マテリアル.001": "off", "Translucent_Glass_Gray": "off", "舷灯": "off"}})
	wall.uv1_scale = Vector3(1, 1, 1)
	(model.get_child(7) as Node3D).scale = Vector3.ONE * 40.0
	var vl := VehicleLights.attach(model, vis, 0)
	var ok := vl != null and vl.has_emit()
	if ok:
		var p: Vector3 = vl._ep[0]
		ok = p.distance_to(Vector3(21.0 + (43.0 / 256.0 - 0.5) * 40.0, (0.5 - 63.0 / 256.0) * 40.0, 0.0)) < 1.5
	check("窓: 画像の窓の所からまわりを照らす", ok, str(vl._ep) if vl else "なし")
	# 名前で分からない窓: 灰色の材質のうち、窓の大きさの板が並ぶ物だけを分ける。黒い外板に付いた少しの板はそのまま
	var ship := Node3D.new()
	var sm := ArrayMesh.new()
	for q in 2:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in (40 if q == 0 else 10):
			var o := Vector3(5.0, 4.0 + 3.0 * q, 3.0 * i)
			for c: Vector3 in [Vector3.ZERO, Vector3(0, 1, 0), Vector3(0, 1, 0.8), Vector3.ZERO, Vector3(0, 1, 0.8), Vector3(0, 0, 0.8)]:
				st.add_vertex(o + c)
		for c: Vector3 in [Vector3.ZERO, Vector3(0, 9, 0), Vector3(0, 9, 90)]:
			st.add_vertex(Vector3(4.0, 0.5, 0.0) + c)
		var gm := StandardMaterial3D.new()
		gm.resource_name = ["灰色", "黒"][q]
		gm.albedo_color = Color.DIM_GRAY if q == 0 else Color.BLACK
		st.set_material(gm)
		st.generate_normals()
		st.commit(sm)
	var hull := MeshInstance3D.new()
	hull.mesh = sm
	ship.add_child(hull)
	check("窓: 灰色の板の並びを窓と見分ける", WindowFinder.split(ship, Transform3D.IDENTITY) == 40 and WindowFinder.split(ship, Transform3D.IDENTITY) == 0)
	items = by.call(ship)
	check("窓: 見分けた窓は別の材質になって光る", items.keys() == ["灰色", "黒", "灰色（窓）"] and items["灰色（窓）"].auto == "window" and items["灰色"].auto == "", str(items.keys()))
	check("窓: 三角形は増えも減りもしない", hull.mesh.get_faces().size() + (hull.get_child(0) as MeshInstance3D).mesh.get_faces().size() == sm.get_faces().size())
	ship.free()
	# 設定の欄: 選ぶと記録の形で残る
	var panel := ModelPanel.new()
	root.add_child(panel)
	panel.model = model
	panel._set_light_inputs({"lights": {"windows": {"壁": "dark"}, "win_k": 1.5, "win_tint": 1}})
	var got: Array = []
	panel.windows_changed.connect(func(): got.append(panel.light_settings()))
	for i in panel.window_card._items.size():
		if panel.window_card._items[i].key == "壁":
			panel.window_card._mat.select(i)
	panel.window_card._set_mode("off")
	check("窓: 乗り物の画面で選んだことが設定に残る", got.size() == 1 and got[0].windows == {"壁": "off"} and got[0].win_k == 1.5 and got[0].win_tint == 1 and not wall.emission_enabled, str(got))
	panel.model = null
	panel.queue_free()
	vis.queue_free()
	VehicleLights._brightness = b


## 窓や電球の光る材質: 昼は消え、夜に点く。消えている間に船を作り直しても、もとの強さを失わない
func test_day_lights() -> void:
	var model := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	var m := StandardMaterial3D.new()
	m.albedo_color = Color.BLACK
	m.emission_enabled = true
	m.emission = Color(1.0, 0.8, 0.5)
	m.emission_energy_multiplier = 5.0
	mi.mesh.material = m
	model.add_child(mi)
	var lamp := OmniLight3D.new()
	lamp.light_energy = 2.0
	model.add_child(lamp)
	var b := VehicleLights.brightness()
	VehicleLights._brightness = 1.0
	GlowMaterials.set_sun_elevation(40.0)
	for i in 2:
		var vis := Node3D.new()
		root.add_child(vis)
		if model.get_parent():
			model.get_parent().remove_child(model)
		vis.add_child(model)
		var vl := VehicleLights.attach(model, vis, 0)
		vl.set_sun_elevation(40.0)
		check("明かり: 昼は消える (%d 回目)" % (i + 1), m.emission_energy_multiplier == 0.0 and not lamp.visible and m.albedo_color.r > 0.2)
		GlowMaterials.set_sun_elevation(-10.0)
		vl.set_sun_elevation(-10.0)
		check("明かり: 夜は点く (%d 回目)" % (i + 1), is_equal_approx(m.emission_energy_multiplier, 5.0) and is_equal_approx(lamp.light_energy, 2.0) and lamp.visible and m.albedo_color == Color.BLACK)
		GlowMaterials.set_sun_elevation(40.0)
		vl.set_sun_elevation(40.0)
	var seen: Array[float] = []
	GlowMaterials.with_original(func(): seen.append(m.emission_energy_multiplier))
	check("明かり: 書き出しはもとの強さ", seen == [5.0] and m.emission_energy_multiplier == 0.0)
	VehicleLights._brightness = b
	GlowMaterials.set_sun_elevation(-10.0)
	model.get_parent().queue_free()
	# 宇宙では、日が当たっていても点ける。「陰影なし」の材質も、光を受ける
	var sky := SkyTime.new()
	sky.sun_dir = Vector3(0, 1, 0)
	sky.altitude = 5000.0
	check("明かり: 昼の空では消したまま", GlowMaterials.night_of(sky.lamp_elevation_deg()) == 0.0)
	sky.altitude = 400000.0
	check("明かり: 宇宙では日なたでも点く", GlowMaterials.night_of(sky.lamp_elevation_deg()) == 1.0)
	sky.altitude = 0.0
	sky.deep = true
	sky._deep_clear = 1.0
	check("明かり: 大気の無い天体でも点く", GlowMaterials.night_of(sky.lamp_elevation_deg()) == 1.0)
	sky._deep_clear = 0.0
	check("明かり: 空の明るい天体の昼は消える", GlowMaterials.night_of(sky.lamp_elevation_deg()) == 0.0)
	sky.free()
	var flat := StandardMaterial3D.new()
	flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays(), [], {}, flat)
	ModelLoader._light_unlit(im)
	check("モデル: 陰影なしの材質も光を受ける", flat.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL)
	var soya: Node3D = (load("res://assets/museum_ships/soya.glb") as PackedScene).instantiate()
	WindowGlow.apply(soya, {})
	var wires := {}
	for sm: MeshInstance3D in soya.find_children("*", "MeshInstance3D", true, false):
		for i in sm.mesh.get_surface_count():
			if ThinWires.is_wire(sm.get_active_material(i)):
				wires[sm.get_active_material(i)] = true
	check("ワイヤー: 宗谷の張り線だけ照り返しを外す", wires.size() == 1 and wires.keys()[0].resource_name == "Wire" and wires.keys()[0].specular_mode == BaseMaterial3D.SPECULAR_DISABLED, str(wires.keys().map(func(w): return w.resource_name)))
	var host := Node3D.new()
	root.add_child(host)
	host.add_child(soya)
	var wl := VehicleLights.attach(soya, host, 0)
	check("ワイヤー: 窓明かりの足し描きを受けない", not wl._mats.is_empty() and not wl._mats.any(func(w): return ThinWires.is_wire(w)))
	WindowGlow.restore(soya)
	check("ワイヤー: 書き出しではもとの材質に戻る", wires.keys().all(func(w): return not ThinWires.is_wire(w) and w.specular_mode == BaseMaterial3D.SPECULAR_SCHLICK_GGX))
	host.free()
	var lc := RocketBuilder.to_cfg(RocketBuilder.build("cruiser")[1].rocket)
	check("明かり: 宇宙船の強さの設定", lc.lamp_k == 1.0 and lc.lamp_w == 0.0)
	await process_frame


## 南極の棚氷: 段で高さの意味が変わる標高タイルでも、いつも船の入れない陸
func test_ice_shelf() -> void:
	var enc := func(h: float) -> Color:
		var v := int((h + 32768.0) * 256.0)
		return Color8((v >> 16) & 255, (v >> 8) & 255, v & 255)
	var bed := Image.create_empty(256, 256, false, Image.FORMAT_RGB8)
	bed.fill(enc.call(-407.0))
	var top := bed.duplicate() as Image
	top.fill(enc.call(68.0))
	LandMask.put_quarter(bed, top.save_png_to_buffer(), 3)
	check("棚氷: 細かい段の表面を 4 分の 1 に縮めて入れる", bed.get_pixel(200, 200) == enc.call(68.0) and bed.get_pixel(10, 10) == enc.call(-407.0))
	LandMask.from_coarse(bed, top, Vector2(32, 48), 16.0)
	check("棚氷: 粗い段も氷の表面の高さになる", absf(Terrain._hpix(bed, Vector2i(5, 250), false) - 68.0) < 0.01)
	check("棚氷: 南緯 60 度より南だけ", LandMask.antarctic(12, 3699) and not LandMask.antarctic(12, 2800))
	check("棚氷: ロス棚氷の中と外", IceShelf.inside(-80.927, -162.227) and not IceShelf.inside(-77.0, -175.0) and not IceShelf.inside(35.0, 139.0))
	var out := IceShelf.way_out(-80.927, -162.227)
	check("棚氷: 外の海へ出す", out > -79.0 and out < -76.0 and not IceShelf.inside(out, -162.227), "%.2f" % out)
	var bad := IceShelf.list().filter(func(e): return IceShelf.shape(e).mesh.get_surface_count() == 0)
	check("棚氷: 海図の形が全部作れる", IceShelf.list().size() > 100 and bad.is_empty(), "%d 個, 失敗 %d" % [IceShelf.list().size(), bad.size()])


func test_airports() -> void:
	check("空港: 世界の滑走路が読める", Airports.count() > 10000, "%d 本" % Airports.count())
	var l := Airports.search("RJTT")
	check("空港: 記号で探せる", not l.is_empty() and l[0]["iata"] == "HND" and String(l[0]["name"]).contains("羽田"))
	if l.is_empty():
		return
	var rws := Airports.runways_of(l[0]["id"])
	check("空港: 羽田の滑走路 4 本", rws.size() == 4 and rws[0].length() > 2800.0, "%d 本、%.0f m" % [rws.size(), rws[0].length()])
	# 末端から 5 km、3° の線の上 → ずれなし
	var rw := rws[0]
	var d := rw.dir(0)
	var aim := rw.end(0) + d * (rw.d1 + 300.0)
	var ap := Airports.approach(aim - d * 5000.0 + Vector3.UP * 5000.0 * tan(deg_to_rad(3.0)), d)
	check("空港: 着陸の案内", not ap.is_empty() and absf(ap.loc) < 0.2 and absf(ap.gs - 3.0) < 0.1, str(ap.get("name", "")))
	# 標高のタイルが滑走路の所で平らになる (地理院の形、z14)
	var n := 16384.0
	var lat := (rw.lat1 + rw.lat2) * 0.5
	var lon := (rw.lon1 + rw.lon2) * 0.5
	var tx := int((lon + 180.0) / 360.0 * n)
	var ty := int((1.0 - asinh(tan(deg_to_rad(lat))) / PI) * 0.5 * n)
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	img.fill(Color8(0, 7, 208))   # 20 m
	check("空港: 高さのタイルを直す", Airports.flatten(img, 14, tx, ty, true))
	var q := Airports._pix(lat, lon, n, tx, ty)
	var c := img.get_pixel(int(q.x), int(q.y))
	var h := (c.r8 * 65536 + c.g8 * 256 + c.b8) * 0.01
	check("空港: 滑走路の高さになる", absf(h - (rw.h1 + rw.h2) * 0.5) < 0.6, "%.2f m" % h)
	# 船から遠く離れて飛んでも、海面はカメラのまわりに残る (船の方へ寄せすぎると海が見えなくなった)
	var oc := Ocean.new()
	check("飛行機: 船が遠くても海面がついてくる", oc._shift_to_target(500.0) > 100.0 and oc._shift_to_target(9000.0) == 0.0 and oc._shift_to_target(1e6) == 0.0)
	oc.free()
	await process_frame


## 速い飛行機でつかえないための仕組み: 原点の移動をまとめる・タイルの距離・別スレッドの計算の受け取り
func test_fast_flight() -> void:
	check("遅いと原点は 4 km ごとに移す", Geo.rebase_dist(80.0) == Geo.REBASE_DIST)
	check("速いと原点を移す間があく", Geo.rebase_dist(2000.0) == Geo.REBASE_MAX)
	var lat := Geo.origin_lat
	var lon := Geo.origin_lon
	var r := Rect2(12000.0, -8000.0, 500.0, 300.0)
	var a := Geo.rebase(Vector3(9000.0, 0.0, -21000.0))
	var both := a.copy()
	var b := Geo.rebase(Vector3(-3000.0, 0.0, 26000.0))
	both.then(b)
	var one := b.rect(a.rect(r))
	var two := both.rect(r)
	check("原点の移動 2 回をまとめても同じ", one.position.distance_to(two.position) < 0.05 and one.size.distance_to(two.size) < 0.01, "%s %s" % [one, two])
	# タイルまでの距離: 速い計算が、角の座標から求めた距離と同じ
	var t := Terrain.new()
	var cam := Vector3(1234.0, 900.0, -5678.0)
	t._k0 = Geo.k0()
	t._cam_mx = Geo.merc_x(Geo.origin_lon) + cam.x / t._k0
	t._cam_my = Geo.merc_y(Geo.origin_lat) - cam.z / t._k0
	var at := Geo.tile_at(12, cam)
	var worst := 0.0
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var o := Geo.tile_origin(12, int(at.x) + dx, int(at.y) + dy)
			var s := Geo.tile_size(12)
			var want := Vector3(maxf(maxf(o.x - cam.x, cam.x - o.x - s), 0.0), cam.y, maxf(maxf(o.z - cam.z, cam.z - o.z - s), 0.0)).length()
			worst = maxf(worst, absf(t._dist(12, int(at.x) + dx, int(at.y) + dy, cam) - want))
	check("地形のタイルまでの距離", worst < 1.0, str(worst))
	t.free()
	Geo.origin_lat = lat
	Geo.origin_lon = lon
	# 重い受け取りは 1 コマに 1 つずつ
	var jobs := BgJobs.new()
	root.add_child(jobs)
	var got := []
	for i in 3:
		jobs.run(func(): return i * 10, func(v):
			got.append([v, Engine.get_process_frames()])
			OS.delay_msec(5))
	for i in 200:
		if got.size() == 3:
			break
		await process_frame
	var frames := {}
	for g in got:
		frames[g[1]] = true
	check("別スレッドの結果が全部届く", got.map(func(g): return g[0]).reduce(func(x, y): return x + y, 0) == 30, str(got))
	check("重い受け取りは別のコマに分かれる", frames.size() == 3, str(got))
	jobs.queue_free()


## 海図を世界全体まで縮小できる (世界地図が画面に収まり、点の変換が往復で合い、船も画面の中)
func test_chart_world() -> void:
	var lat0 := Geo.origin_lat
	var lon0 := Geo.origin_lon
	var c := ChartPanel.new()
	root.add_child(c)
	c.set_anchors_preset(Control.PRESET_TOP_LEFT)
	c.size = Vector2(1152, 648)
	for o: Vector2 in [Vector2(35.4, 139.76), Vector2(40.7, -74.0), Vector2(-45.0, 179.9)]:
		Geo.origin_lat = o.x
		Geo.origin_lon = o.y
		c.zoom = 13.0
		c.center = Vector3.ZERO
		c.follow = true
		for i in 60:
			c._zoom_at(Vector2(300, 200), -0.25)
		var w := 256.0 * pow(2.0, c.zoom)
		check("海図: 世界地図が画面に収まる", absf(w - 648.0) < 1.0, "%.1f px" % w)
		var inside := true
		var worst := 0.0
		for lat: float in [-80.0, -30.0, 0.0, 60.0, 80.0]:
			for lon: float in [-179.0, -90.0, 0.0, 100.0, 179.0]:
				var q := c._to_screen(Geo.to_world(lat, lon))
				inside = inside and Rect2(Vector2.ZERO, c.size).has_point(q) and c._on_map(q)
				var ll := Geo.to_latlon(c._to_world(q))
				worst = maxf(worst, maxf(absf(ll.x - lat), absf(wrapf(ll.y - lon, -180.0, 180.0))))
		check("海図: 世界中の点が画面の中", inside)
		check("海図: 画面の点 → 緯度経度が合う", worst < 0.05, "%.4f°" % worst)
		check("海図: 地図の外の余白は選べない", not c._on_map(Vector2(20, 300)))
		c._pan(Vector2(900, 900))
		var ll2 := Geo.to_latlon(c.center)
		check("海図: 動かしても南北は地図の端で止まる", absf(ll2.x) < 0.5, "%.2f°" % ll2.x)
	c.queue_free()
	Geo.origin_lat = lat0
	Geo.origin_lon = lon0


## 海図でほかの船を押すと説明が出て、船が消えたら説明も消える
func test_chart_contacts() -> void:
	var w := make_world(0)
	var me: Ship = w[2]
	me.linear_velocity = Vector3(0, 0, -5)
	var tr := Traffic.new()
	tr.ocean = w[1]
	tr.get_ship = func(): return me
	w[0].add_child(tr)
	tr.set_process(false)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var s := TrafficShip.new()
	s.setup("container", rng)
	tr.add_child(s)
	s.pos = Vector2(0, -2000)
	s.position = Vector3(0, 0, -2000)
	s.psi = PI
	s.u = 5.0
	var c := ChartPanel.new()
	root.add_child(c)
	c.set_anchors_preset(Control.PRESET_TOP_LEFT)
	c.size = Vector2(1152, 648)
	c.get_ship = func(): return me
	c.zoom = 14.0
	c.center = Vector3.ZERO
	var tap := func(p: Vector2) -> void:
		for down in [true, false]:
			var e := InputEventMouseButton.new()
			e.button_index = MOUSE_BUTTON_LEFT
			e.position = p
			e.pressed = down
			c._gui_input(e)
	var q := c._to_screen(s.global_position)
	tap.call(q + Vector2(12, 8))
	check("海図: 船を押すと選べる (地点は選ばない)", c._boat == s and c._pick == null)
	var t := "\n".join(ContactInfo.sea(s, me))
	check("海図: 船の説明", t.contains("コンテナ船") and t.contains("針路 180°") and t.contains("9.7 ノット") and t.contains("北（000°）") and t.contains("ぶつかるおそれ"), t.replace("\n", " / "))
	var near := Traffic.cpa(Vector2.ZERO, Vector2(0, -5), Vector2(0, -2000), s.velocity())
	check("海図: 正面から来る船は約 3 分後", absf(near.y - 200.0) < 5.0 and t.contains("3 分後"))
	tap.call(q + Vector2(150, 0))
	check("海図: 船の無い所を押すと地点を選ぶ", c._boat == null and c._pick != null)
	tap.call(q)
	s.free()
	check("海図: 消えた船は選んだままにしない", not is_instance_valid(c._boat) and c._others().is_empty())
	c.queue_free()
	w[0].queue_free()


## 海の氷の問い合わせ: 実際の海の季節の移り変わりと合うか
func test_sea_ice() -> void:
	check("流氷: イギリスの川や港には出ない", SeaIce.cover(51.507, -0.08, 45.0) == 0.0 and SeaIce.cover(53.4, -3.0, 45.0) == 0.0 and SeaIce.cover(60.1, 25.0, 45.0) > 0.0)
	var a := SeaIce.at(44.3, 144.6, 46)
	check("海氷: 2 月の網走沖に薄い流氷、8 月は無い", a.x > 0.3 and a.x < 0.8 and a.y < 0.5 and SeaIce.at(44.3, 144.6, 220).x == 0.0, str(a))
	var w := SeaIce.at(77.6, 104.0, 74)
	var s := SeaIce.at(77.6, 104.0, 258)
	check("海氷: 北極海航路は 3 月は閉じ、9 月は開く", SeaIce.rio(w.x, w.y, "none") < -20.0 and SeaIce.rio(s.x, s.y, "none") > 0.0, "%s %s" % [w, s])
	check("海氷: 砕氷船は冬も通れる", SeaIce.rio(w.x, w.y, "pc3") >= 0.0)
	check("海氷: 南極は 9 月に広い", SeaIce.cover(-62.0, -30.0, 258) > 0.7 and SeaIce.cover(-62.0, -30.0, 50) < 0.1)
	check("海氷: 日付変更線でつながっている", absf(SeaIce.cover(72.0, 179.99, 74) - SeaIce.cover(72.0, -179.99, 74)) < 0.01)
	check("氷山: イルリサットに多く、4 月はタイタニックの海域まで来て、10 月は来ない", SeaIce.bergs(69.2, -51.5, 200) > 30.0
		and SeaIce.bergs(41.73, -49.95, 105) > 0.05 and SeaIce.bergs(41.73, -49.95, 290) == 0.0 and SeaIce.bergs(35.0, 140.0, 105) == 0.0)


## 流氷・氷山と船
func test_ice_ship() -> void:
	var hz := Engine.physics_ticks_per_second
	# 抵抗: 27 m 幅の船が 1 m の氷を割る力は数 MN、砕氷船の船首ではずっと小さい。開いた氷では小さい
	var a := IceResistance.total(2.0, 1.0, 1.0, 200.0, 27.0, 9.0, 0.5, "none")
	var b := IceResistance.total(2.0, 1.0, 1.0, 200.0, 27.0, 9.0, 0.5, "pc3")
	var c := IceResistance.total(2.0, 1.0, 0.3, 200.0, 27.0, 9.0, 0.5, "none")
	check("氷の抵抗: 1 m の氷で数 MN、砕氷船は半分以下、まばらなら 1/10 以下", a > 1.0e6 and a < 1.2e7 and b < 0.5 * a and c < 0.1 * a, "%.1f / %.1f / %.2f MN" % [a / 1e6, b / 1e6, c / 1e6])
	var w := make_world(0)
	var ocean: Ocean = w[1]
	var s: Ship = w[2]
	var sky := SkyTime.new()
	w[0].add_child(sky)
	var ice := IceField.new()
	ice.ocean = ocean
	ice.sky = sky
	ice.get_ship = func(): return s
	ice.get_viewer = func(): return s
	w[0].add_child(ice)
	SeaIce.mode = 1
	SeaIce.own_class = "ia"
	s.throttle_cmd = 1.0
	await steps(hz * 20)
	var v0 := s.speed_knots()
	check("氷を切っておくと何も働かない", IceField.active == null and ice.floes.floes.is_empty())
	SeaIce.mode = 3
	ice._t = 0.0
	# 氷盤に当たるたびに止まりかけ、また加速する。ある瞬間の速さは運しだいなので、20 秒の平均で見る
	var mean := 0.0
	for i in 20:
		await steps(hz)
		mean += s.speed_knots() / 20.0
	var moved := ice.floes.floes.filter(func(f): return f.moved).size()
	check("密な流氷: 船が氷を押しのけ、遅くなる", moved > 0 and mean < 0.6 * v0, "%.1f → 平均 %.1f kn, 動いた氷盤 %d" % [v0, mean, moved])
	check("氷の下で波が弱まる", ocean._ice_calm.x < 0.2)
	var inside := 0
	var xf := IceFloes.pose2(s)
	var line := ice.floes.line_of(s)
	for f in ice.floes.floes:
		for p in xf.affine_inverse() * Transform2D(f.rot, f.pos) * f.pts:
			if p.y > line.z0 + 1.0 and p.y < line.z1 - 1.0 and absf(p.x) < line.at(p.y) - 1.2:
				inside += 1
	check("氷盤が船体の中へ入り込まない", inside <= 2, "%d 点" % inside)
	# 原点が移っても、模様と立体の氷の位置関係が変わらない
	var f0: IceFloes.Floe = ice.floes.floes[0]
	var q0 := Vector2(f0.pos.x + ice.floes._ox, f0.pos.y + ice.floes._oz)
	var sh := Geo.Shift.new()
	sh.cx = 500.0
	sh.cz = -300.0
	ice.propagate_call("geo_rebase", [sh])
	check("原点の移動で氷がずれない", q0.distance_to(Vector2(f0.pos.x + ice.floes._ox, f0.pos.y + ice.floes._oz)) < 0.01)
	SeaIce.mode = 1
	ice._t = 0.0
	await steps(hz * 3)
	check("切ると消える", ice.floes.floes.is_empty() and ocean._ice_calm == Vector2.ONE)
	# 氷山にぶつかる
	SeaIce.own_class = "none"
	Iceberg.build_shapes()
	var arr := Iceberg.shapes[5].mesh.surface_get_arrays(0)
	var out := 0
	for i in arr[Mesh.ARRAY_VERTEX].size():
		out += int(arr[Mesh.ARRAY_NORMAL][i].dot(arr[Mesh.ARRAY_VERTEX][i]) > 0.0)
	check("氷山の面が外を向いている", out > 0.95 * arr[Mesh.ARRAY_VERTEX].size())
	var fwd := -s.global_transform.basis.z
	var at := s.global_position + fwd * 120.0
	var berg := Iceberg.new()
	berg.setup(4, 80.0, 20.0, 55.0, Vector2(at.x, at.z), 0.3, 0.8)
	ice.bergs.add_child(berg)
	ice.bergs.bergs.append(berg)
	ice.bergs._day = sky.day_of_year + 1000.0
	berg.key = Vector3i(-1, -1, 0)
	check("氷山の重さは水の下の大きさに合う", absf(berg.mass / (1025.0 * Iceberg.shapes[4].volume * 0.5 * 55.0 * 1600.0 * 0.8) - 1.2) < 0.5, "%.0f t" % (berg.mass / 1000.0))
	var list := ice.vessels(Vector2(s.global_position.x, s.global_position.z))
	check("自動操船は氷山を必ず避ける相手とみなす", list.size() == 1 and NavRules.duty(NavRules.of_ship(s), list[0]).give_way)
	var msg := [""]
	ice.message.connect(func(t): msg[0] = t)
	ice.bergs._scan_t = 1000.0
	s.linear_velocity = fwd * 7.0
	for i in hz * 25:
		await physics_frame
		if msg[0] != "":
			break
	await steps(hz * 3)
	check("氷山に衝突して止まり、穴があく", msg[0].begins_with("氷山に衝突") and s.speed_knots() < 6.0 and s.flooding.holes.size() > 0, "%s %.1f kn 穴 %d" % [msg[0], s.speed_knots(), s.flooding.holes.size()])
	SeaIce.mode = 0
	w[0].queue_free()
	await steps(2)
	check("片付けると残らない", IceField.active == null)


## 自動操船が、行く手の氷山をよけて通る
func test_autopilot_iceberg() -> void:
	var hz := Engine.physics_ticks_per_second
	var lat := Geo.origin_lat
	var lon := Geo.origin_lon
	Geo.origin_lat = 30.0
	Geo.origin_lon = 150.0
	var w := make_world(0)
	var ship: Ship = w[2]
	var tg := Telegraph.new()
	tg.ship = ship
	tg.visible = false
	var wh := HelmWheel.new()
	wh.ship = ship
	wh.visible = false
	var sky := SkyTime.new()
	w[0].add_child(sky)
	var ice := IceField.new()
	ice.ocean = w[1]
	ice.sky = sky
	ice.get_ship = func(): return ship
	ice.get_viewer = ice.get_ship
	w[0].add_child(ice)
	SeaIce.mode = 0
	var tr := Traffic.new()
	tr.count = 0
	tr.get_ship = ice.get_ship
	tr.ice = ice
	var ap := Autopilot.new()
	ap.get_ship = ice.get_ship
	ap.telegraph = tg
	ap.wheel = wh
	ap.traffic = tr
	for n in [tg, wh, tr, ap]:
		w[0].add_child(n)
	tr.set_process(false)
	await steps(hz)
	ap.set_mode(Autopilot.Mode.HEADING)
	tg.set_order(3)
	await steps(hz * 15)
	var f := -ship.global_transform.basis.z
	var fwd := Vector2(f.x, f.z).normalized()
	Iceberg.build_shapes()
	var berg := Iceberg.new()
	berg.setup(3, 120.0, 25.0, 70.0, Vector2(ship.global_position.x, ship.global_position.z) + fwd * 550.0, 0.0, 0.8)
	ice.bergs.add_child(berg)
	ice.bergs.bergs.append(berg)
	ice.bergs._day = sky.day_of_year
	ice.bergs._scan_t = 1.0e6
	var mn := INF
	var note := ""
	for i in hz * 160:
		await physics_frame
		var d := Vector2(ship.global_position.x, ship.global_position.z) - berg.pos
		mn = minf(mn, d.length())
		if ap.avoider.active:
			note = ap.avoider.note
		if d.dot(fwd) > 150.0:
			break
	var past := (Vector2(ship.global_position.x, ship.global_position.z) - berg.pos).dot(fwd)
	check("自動操船が氷山をよけて通り過ぎる", mn > 100.0 and past > 100.0 and ship.flooding.holes.is_empty(), "最接近 %.0f m, %.0f m 先, %s" % [mn, past, note])
	Geo.origin_lat = lat
	Geo.origin_lon = lon
	w[0].queue_free()
	await steps(2)


# ---------------------------------------------------------------- 宇宙船

func test_orbit() -> void:
	var o := Orbit.new()
	o.set_local(20.0, 30.0, 400000.0, Vector3.ZERO)
	var f := o.frame() * Vector3(Orbit.circular(400000.0), 0.0, 0.0)
	o.vx = f.x
	o.vy = f.y
	o.vz = f.z
	var e := o.elements()
	check("400 km の円軌道の 1 周は 92.6 分", absf(float(e.period) / 60.0 - 92.6) < 0.3, "%.2f 分" % (float(e.period) / 60.0))
	check("傾き = 緯度 (真東へ進むとき)", absf(float(e.inc) - 20.0) < 0.05, "%.2f" % float(e.inc))
	var lo := INF
	var hi := -INF
	for i in 1100:
		o.step(10.0)
		lo = minf(lo, o.alt())
		hi = maxf(hi, o.alt())
	check("2 周しても高さが変わらない", hi - lo < 30.0, "%.1f〜%.1f m" % [lo, hi])


## 自動操縦で、終わる (until が真) まで進める。[最大の加速 G, 最高の温度]
func _fly_rocket(a: Rocket, lim: float, until: Callable) -> Array:
	var g := 0.0
	var hot := 0.0
	var from := a.elapsed
	while a.elapsed - from < lim and not a.wrecked and not until.call():
		a.step(1.0 / 60.0)
		g = maxf(g, a.accel_g)
		hot = maxf(hot, a.heat)
		var p := a.global_position
		if not a.in_space and Vector2(p.x, p.z).length() > 4000.0:
			a.geo_rebase(Geo.rebase(p))
		if a.elapsed == 0.0:
			from -= 1.0 / 60.0
	return [g, hot]


func _rocket_at(spec: AircraftSpec) -> Rocket:
	var a := Rocket.new(spec)
	a.terrain = FlatSea.new()
	root.add_child(a)
	a.set_physics_process(false)
	return a


func test_saturn() -> void:
	var was := Vector2(Geo.origin_lat, Geo.origin_lon)
	Geo.origin_lat = 28.6083
	Geo.origin_lon = -80.6041
	var r := RocketBuilder.build("saturn5")
	var a := _rocket_at(r[1])
	a.set_visual(r[0])
	a.place_on_pad(Vector3.ZERO, 12.0)
	for i in 120:
		a.step(1.0 / 60.0)
	check("発射台に立っている", a.clamped and absf(a.global_position.y - 12.0 - a.rs.tail + a._cg) < 0.1)
	var drops := []
	a.staged.connect(func(n): drops.append([n, a.met, a.height_now]))
	var pl := RocketPilot.launch(a)
	var ok := [false]
	pl.done.connect(func(k, _t): ok[0] = k)
	a.autopilot = pl
	var m := _fly_rocket(a, 900.0, func(): return a.autopilot == null)
	var e := a.orbit.elements()
	check("サターンVが高さ 185 km くらいの軌道に乗る", ok[0] and float(e.peri) > 170000.0 and float(e.apo) < 210000.0, "%.0f〜%.0f km、%.0f 秒" % [e.peri / 1000.0, e.apo / 1000.0, a.met])
	# 実物 (アポロ 11 号): 1 段目は 162 秒・66 km、2 段目は 549 秒・186 km で切り離し、3.9 G まで
	check("1 段目の切り離しが実物に近い", drops.size() >= 2 and absf(drops[0][1] - 162.0) < 15.0 and absf(drops[0][2] - 66000.0) < 10000.0, str(drops))
	check("2 段目の切り離しが実物に近い", drops.size() >= 2 and absf(drops[1][1] - 549.0) < 40.0 and absf(drops[1][2] - 186000.0) < 10000.0)
	check("加速は 4.5 G まで", m[0] < 4.5, "%.1f" % m[0])
	check("宇宙では、原点が機体の真下に付いてくる", a.in_space and a.global_position == Vector3.ZERO and absf(Geo.origin_lon - a.orbit.lon()) < 1.0e-6)
	# 覚えて、別の機体に戻す
	var r2 := RocketBuilder.build("saturn5")
	var b := _rocket_at(r2[1])
	b.set_visual(r2[0])
	b.restore(a.save_state())
	check("続きから: 段・燃料・軌道が同じ", b.stage == a.stage and absf(b.prop - a.prop) < 1.0 and b.orbit.offset_to(a.orbit).length() < 1.0 and b.in_space)
	b.free()
	a.autopilot = RocketPilot.land(a)
	m = _fly_rocket(a, 30000.0, func(): return a.landed())
	check("カプセルが 10 m/s より遅く着水する", a.splashed and not a.wrecked and a.rs.stages[a.stage].capsule, "%.1f, %.1f" % [Geo.origin_lat, Geo.origin_lon])
	check("帰還の加速は 6 G まで、熱くなる", m[0] < 6.0 and m[1] > 1200.0, "%.1f G %.0f 度" % m)
	a.free()
	Geo.origin_lat = was.x
	Geo.origin_lon = was.y


## 前の宇宙船シムのファイル: モデルの置き方・噴射口・重心・上限・視点が、前の画面と同じ関係で入る
func test_space_sim_carry() -> void:
	VehicleLibrary.dir_override = "user://test_vehicles"
	# 船首が +X の、長さ 10 × 高さ 2 × 幅 4 の船体。中心は原点からずれている
	var src := Node3D.new()
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(10, 2, 4)
	bm.subdivide_width = 12
	bm.subdivide_depth = 12
	mi.mesh = bm
	mi.position = Vector3(3, 1, 0)
	src.add_child(mi)
	mi.owner = src
	var doc := GLTFDocument.new()
	var gs := GLTFState.new()
	doc.append_from_scene(src, gs)
	var glb := doc.generate_buffer(gs)
	src.free()
	var xyz := func(x, y, z): return {"x": x, "y": y, "z": z}
	var d := {"id": "a", "name": "試験艦\"改\"", "baseClass": "cruiser", "hull": {"hasModel": true, "rotationDeg": xyz.call(0, 90, 0), "scale": 10.0, "offset": xyz.call(0, -10, 30),
			"dims": xyz.call(40, 20, 100)}, "mass": 1.0e6, "inertiaFactor": 0.5, "cog": xyz.call(0, 2, 5),
		"mains": [{"id": "m1", "position": xyz.call(-5, 2, 50), "thrust": 3.0e7, "diameter": 6, "engineType": "nuclear"}, {"id": "m2", "position": xyz.call(5, 2, 50), "thrust": 1.0e7, "diameter": null, "engineType": "rocket"}],
		"retro": {"thrust": 5.0e6, "nozzles": [{"position": xyz.call(6, 0, -50), "diameter": 2}], "engineType": "rocket"},
		"rcs": {"thrust": 1.0e5, "pods": [{"id": "p1", "position": xyz.call(0, 10, -40), "normal": xyz.call(0, 1, 0)}, {"id": "p2", "position": xyz.call(0, -10, 40), "normal": xyz.call(0, -1, 0), "thrust": 2.0e5}]},
		"gyro": {"torque": 4.0e7}, "maxSpeed": 500, "maxAccel": 25, "maxAngularSpeed": 0.2, "weapons": {"mounts": {"1番主砲": {"kind": "laser", "caliber": 460}}},
		"viewpoints": [{"kind": "lookout", "name": "", "position": xyz.call(0, 15, -10)}, {"kind": "bridge", "name": "第一艦橋", "position": xyz.call(0, 12, -20)}]}
	var g: Dictionary = d.duplicate(true)
	g.name = "重力艦"
	g.hull.hasModel = false
	g.mains[0].engineType = "gwave"
	g.mains[0]["twist"] = "left"
	g.boundary = {"height": -3}
	g.interspace = {"maxIKn": 40, "maxCompression": null}
	var o: Dictionary = d.duplicate(true)
	o.name = "OBJ艦"
	o.hull.rotationDeg = xyz.call(0, 0, 0)
	var obj := "mtllib x.mtl\no a\nusemtl m\n" + "# とても長い説明 \"引用\"\n".repeat(400)
	for v in [[-20, -10, -50], [20, -10, -50], [0, 10, -50], [-20, -10, 50], [20, -10, 50], [0, 10, 50]]:
		obj += "v %d %d %d\n" % v
	obj += "f 1 2 3\nf 4 6 5\nf 1 4 5 2\nf 2 5 6 3\nf 3 6 4 1\n"
	var pack := {"format": SpaceSimPack.FORMAT, "version": 1, "items": [
		{"design": d, "model": {"format": "glb", "fileName": "ship.glb", "glbDataUrl": "data:model/gltf-binary;base64," + Marshalls.raw_to_base64(glb)}},
		{"design": g, "model": null},
		{"design": o, "model": {"format": "obj", "fileName": "ship.obj", "objText": obj, "mtlText": "newmtl m\nKd 1 0 0\n", "textures": null}}]}
	var bytes := JSON.stringify(pack, "", false).to_utf8_buffer()
	var p := ModelPanel.new()
	root.add_child(p)
	var t := p.carry_tab
	check("宇宙船シム: ファイルを見分ける", t.take("", bytes, "space-ships-20261227.json") and t.entries.size() == 3 and t.entries[0].name == "試験艦\"改\"", str(t.entries.size()))
	check("宇宙船シム: 長いモデルは文字に直さない", String(t.entries[0].model.glbDataUrl).begins_with("@@"))
	await t.run()
	var ids: Array = t.entries.map(func(e): return e.target)
	var recs: Array = ids.map(func(i): return VehicleLibrary.load_record(i))
	check("宇宙船シム: 3 隻とも入る", recs.all(func(r): return not r.is_empty() and Flight.kind_of(r) == "spacecraft"), t._status.text)
	if recs.any(func(r): return r.is_empty()):
		p.queue_free()
		VehicleLibrary.dir_override = ""
		return
	check("宇宙船シム: モデルの中身が同じ", FileAccess.get_file_as_bytes(VehicleLibrary.model_path(recs[0].model)) == glb)
	var made := []
	for r: Dictionary in recs:
		var m := ModelLoader.load_model(VehicleLibrary.model_path(r.model))
		made.append(RocketBuilder.from_model(AircraftAnalyzer.from_model(m)._tris, r.name, Flight.cfg_from(r.plane)))
		m.free()
	var s: AircraftSpec = made[0]
	# モデルの船首 (8, 1, 0) は船首の面の真ん中、船尾 (-2, 1, 0) は原点へ
	check("宇宙船シム: モデルの向きと大きさ", (s.model_transform * Vector3(8, 1, 0)).distance_to(Vector3(0, 0, -100)) < 0.01 and (s.model_transform * Vector3(-2, 1, 0)).length() < 0.01
		and (s.model_transform * Vector3(-2, 2, 0)).distance_to(Vector3(0, 10, 0)) < 0.01, str(s.model_transform))
	var rs := s.rocket
	var st := rs.stages[0]
	check("宇宙船シム: エンジンごとの推力と種類", is_equal_approx(st.thrust, 4.0e7) and is_equal_approx(st.nozzles[0].share, 0.75) and st.nozzles[0].pos.distance_to(Vector3(-5, 2, 0)) < 0.01 and st.nozzles[0].r == 3.0
		and st.nozzles[0].type == "nuclear" and st.nozzles[1].type == "" and absf(st.nozzles[1].r - 0.5 * 0.9 * pow(12.5, 0.85) / sqrt(2.0)) < 0.01)
	check("宇宙船シム: 逆噴射と姿勢制御", is_equal_approx(st.retro, 5.0e6) and st.retros[0].dir.is_equal_approx(Vector3.BACK) and st.rcs.size() == 10 and st.rcs[0].dir.is_equal_approx(Vector3.UP))
	# 縦の回転: 外向きの 2 つはどちらも機首を下げる。上げるのは前後向きの口だけ (100 kN × 8 m + 200 kN × 12 m)
	check("宇宙船シム: 姿勢制御の力", absf(st.rcs_torque.x - 3.2e6) < 1.0e3 and st.rcs_torque.z > 0.0, str(st.rcs_torque))
	check("宇宙船シム: 視点", rs.views.size() == 2 and rs.views[0].name == "見張り台" and rs.views[1].name == "第一艦橋" and rs.views[1].pos.distance_to(Vector3(0, 12, -70)) < 0.01)
	check("宇宙船シム: 元の設計を残す", recs[0].plane.sim.weapons.mounts.has("1番主砲"))
	var gr: Dictionary = made[1].rocket.gravity
	check("宇宙船シム: 重力場機関と、箱の船体", gr.type == "gwave" and gr.boundary == -3.0 and gr.ikn == 40.0 and gr.compress == 100000.0 and is_equal_approx(gr.accel, 25.0) and gr.vmax == 500.0
		and absf(gr.turn - rad_to_deg(0.2)) < 0.01 and made[1].rocket.hull.size.distance_to(Vector3(40, 20, 100)) < 0.01 and made[1].rocket.stages[0].nozzles[0].twist == -1, str(gr))
	check("宇宙船シム: OBJ のモデル", made[2].rocket.hull.size.distance_to(Vector3(40, 20, 100)) < 0.01, str(made[2].rocket.hull))
	# 飛ばしてみる
	var a := Rocket.new(s)
	a.terrain = FlatSea.new()
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(Node3D.new())
	a.place_in_orbit(30.0, 140.0, 400000.0)
	var I := a._inertia()
	check("宇宙船シム: 慣性モーメント", absf(I.x / (1.0e6 * 0.5 * (100.0 + 2500.0) / 5.0) - 1.0) < 0.01, str(I))
	a.throttle = 1.0
	a.ignite()
	for i in 240:
		a.step(1.0 / 60.0)
	check("宇宙船シム: 加速の上限", absf(a.accel_g * 9.80665 - 25.0) < 0.3, "%.2f" % (a.accel_g * 9.80665))
	check("宇宙船シム: 重心がエンジンの間にあれば、まっすぐ進む", a.angular_velocity.length() < 0.001, str(a.angular_velocity))
	a.cutoff()
	a.stick.x = 1.0
	for i in 1200:
		a.step(1.0 / 60.0)
	check("宇宙船シム: 回る速さの上限", absf(a.angular_velocity.length() - 0.2) < 0.01, "%.3f" % a.angular_velocity.length())
	a.queue_free()
	# 重心がエンジンの線より下にあれば、機首が下がろうとする
	var low := RocketBuilder.with_cfg(rs, "x", (recs[0].plane.rocket as Dictionary).merged({"cog": [0.0, -8.0, -45.0]}, true))
	var b := Rocket.new(low)
	root.add_child(b)
	b.set_visual(Node3D.new())
	check("宇宙船シム: ずれた重心", b._push.is_equal_approx(Vector3(0, 10, 0)), str(b._push))
	b.queue_free()
	var h := GravityShip.new(made[1])
	h.terrain = FlatSea.new()
	root.add_child(h)
	h.set_visual(Node3D.new())
	check("宇宙船シム: 炎は種類ごと", h._gfx._jets.size() == 1 and h.spec.engines.size() == 2, "%d %d" % [h._gfx._jets.size(), h.spec.engines.size()])
	h.queue_free()
	t.undo()
	check("宇宙船シム: 取り消す", not VehicleLibrary.list().any(func(r): return r.id in ids))
	# 港と成績だけのファイル
	var pd := SpacePorts.dir
	SpacePorts.dir = "user://test_ports_carry"
	SpacePorts.set_data({"dir": SpacePorts.dir, "ports": [], "target": "", "voyage": {}})
	var only := JSON.stringify({"format": SpaceSimPack.FORMAT, "items": [], "extras": {"ports": [{"port": {"id": "p1", "name": "箱の港", "position": {"x": 1, "y": 2, "z": 3}, "quaternion": {"x": 0, "y": 0, "z": 0, "w": 1}}}], "voyage": {"count": 2, "income": 10, "best": {}}}}).to_utf8_buffer()
	check("宇宙船シム: 港だけのファイルも受け取る", t.take("", only, "x.json") and t.entries.is_empty() and t._extra.visible, t._extra.text)
	await t.run()
	check("宇宙船シム: 港と成績を引き継ぐ", SpacePorts.data().ports.size() == 1 and int(SpacePorts.data().voyage.get("count", 0)) == 2)
	t.undo()
	check("宇宙船シム: 港も取り消せる", SpacePorts.data().ports.is_empty())
	for q in DirAccess.get_files_at(SpacePorts.dir):
		DirAccess.remove_absolute(SpacePorts.dir + "/" + q)
	DirAccess.remove_absolute(SpacePorts.dir)
	SpacePorts.dir = pd
	SpacePorts._data = {}
	for i in ids:
		VehicleLibrary.delete_record(i)
	p.queue_free()
	VehicleLibrary.dir_override = ""
	await process_frame



## 宇宙船の武装: 設定の引き継ぎ → 照準 → 実弾とレーザーの命中 → 演習の被弾と修理
class SpyFx extends BlastFx:
	var log: Array = []
	func splash(p: Vector3, _cal: float, _scale := 1.0) -> void:
		log.append(["水柱", p])
	func explosion(p: Vector3, _he: float, _air := true) -> void:
		log.append(["爆発", p])
	func muzzle(_p: Vector3, _d: Vector3, _c: float, _v: Vector3) -> void:
		pass


## 陸の下にも海面が続いているが、陸の上では水柱も、レーダーの海面反射も出ない
func test_land_no_sea() -> void:
	var land := FakeGround.new()
	land.f = func(p: Vector3) -> float: return 40.0 if p.x > 0.0 else -50.0
	var fx := SpyFx.new()
	root.add_child(fx)
	# 宇宙船の砲
	var r := Rocket.new(RocketBuilder.from_model(AircraftAnalyzer.from_model(_gun_ship_model())._tris, "艦", {}))
	root.add_child(r)
	r.set_physics_process(false)
	r.terrain = land
	r.global_position = Vector3(0, 1500, 0)
	r.height_now = 1500.0
	var a := SpaceArms.new()
	root.add_child(a)
	a.set_process(false)
	a.r = r
	a.sea_fx = fx
	for v: Vector3 in [Vector3(3000, -3000, 0), Vector3(-3000, -3000, 0), Vector3(8000, -300, 0)]:
		fx.log.clear()
		a._shots.append({"p": Vector3(signf(v.x), 0, 0), "v": v, "left": 20.0, "dmg": 1.0, "cal": 200.0, "col": Color.WHITE, "foe": true})
		for i in 1200:
			if a._shots.is_empty():
				break
			a._fly(1.0 / 60.0)
		var want := "爆発" if v.x > 0.0 else "水柱"
		var y := 40.0 if v.x > 0.0 else 0.0
		check("宇宙船の弾は%sに当たると%s" % ["陸" if v.x > 0.0 else "海", want], fx.log.size() == 1 and fx.log[0][0] == want and absf(fx.log[0][1].y - y) < 2.0, str(fx.log))
	# 艦砲
	var g := NavalGuns.new()
	g.terrain = land
	g.fx = fx
	for x: float in [500.0, -500.0]:
		fx.log.clear()
		var s := {"p": Vector3(x, -1, 0), "v": Vector3(0, -300, 0), "cal": 200.0, "he": 5.0, "bomb": false, "land": 0, "t": 5.0}
		g._hit(s, Vector3(x, 14, 0), [] as Array[Node3D])
		check("艦砲の弾は%s" % ("陸で爆発" if x > 0.0 else "海で水柱"), fx.log.size() == 1 and fx.log[0][0] == ("爆発" if x > 0.0 else "水柱"), str(fx.log))
	# レーダー
	var nav := NavDisplay.new()
	root.add_child(nav)
	nav.set_process(false)
	nav.ship = r
	nav.terrain = land
	nav.sea_level = 5
	r.global_position.y = 20.0
	nav._sweep_echoes(0.0, TAU)
	var seen := Array(nav._clutter).filter(func(p): return p != Vector2.INF)
	check("海面反射は海の側だけに映る", seen.size() > 100 and seen.all(func(p): return p.x <= 0.0), str(seen.size()))
	r.global_position.y = 9000.0
	nav._sweep_echoes(0.0, TAU)
	check("高い空からは海面反射が映らない", Array(nav._clutter).all(func(p): return p == Vector2.INF))
	g.free()
	for n: Node in [nav, a, r, fx]:
		n.queue_free()


func test_space_arms() -> void:
	var m := _gun_ship_model()
	var d := {"hull": {"hasModel": true, "scale": 1.0, "dims": {"x": 16, "y": 33, "z": 160}}, "mass": 1.0e7,
		"mains": [{"position": {"x": 0, "y": 0, "z": 80}, "thrust": 1.0e8, "diameter": 5}],
		"weapons": {"mounts": {"1番主砲": {"kind": "kinetic", "type": "ap", "caliber": 460, "reload": 4, "group": "g1"}, "2番主砲": {"kind": "laser", "type": "pulse", "caliber": 300, "color": "#00ff00", "group": "g2"}},
			"groups": [{"id": "g1", "name": "主砲群", "autoFire": false, "autoPower": 50}, {"id": "g2", "name": "光線", "autoFire": true, "autoPower": 25}]},
		"vitals": [{"kind": "engine", "position": {"x": 0, "y": 0, "z": 60}, "radius": 8}, {"kind": "bridge", "position": {"x": 0, "y": 13, "z": 0}, "radius": 6}]}
	var c := Flight.cfg_from(SpaceSimPack.to_plane(d))
	var sp := RocketBuilder.from_model(AircraftAnalyzer.from_model(m)._tris, "武装艦", c)
	check("武装と重要区画が設定に残る", sp.rocket.vitals.size() == 2 and sp.rocket.weapons.mounts.size() == 2)
	var r := Rocket.new(sp)
	root.add_child(r)
	r.set_physics_process(false)
	r.set_visual(m)
	var a := SpaceArms.new()
	root.add_child(a)
	a.set_process(false)
	a.setup(r)
	var run := func(t: float):
		for i in roundi(t * 60.0):
			a._process(1.0 / 60.0)
	check("砲塔 2 基に設定が付く", a.rig.mounts.size() == 2 and a.has_guns(), str(a.rig.mounts.size()))
	if a.rig.mounts.size() != 2:
		return
	var k := a.rig.mounts[0]
	var l := a.rig.mounts[1]
	check("実弾砲とレーザーの設定", k.cal == 460.0 and k.reload_s == 4.0 and not k.laser and l.laser and (l.color as Color).is_equal_approx(Color.GREEN) and k.g.name == "主砲群" and k.g.mode == 0 and l.g.mode == 25)
	# 右前 4 km を横切る目標。両方の砲塔が向けられる
	var t := a._foe("bb", Vector3(4000, 300, -200), Vector3(0, 0, -60))
	var hp0: float = t.hp
	l.g.mode = 0
	a.start_aim()
	check("目標を捉える", is_same(a.lock, t))
	var ready := 0.0
	while ready < 60.0 and not (k.state == SpaceArms.State.READY and l.state == SpaceArms.State.READY):
		run.call(0.5)
		ready += 0.5
	check("砲塔が旋回して撃てるようになる", ready < 60.0, "%.1f 秒 状態 %d %d" % [ready, k.state, l.state])
	l.g.mode = 100
	run.call(0.1)
	var hp1: float = t.hp
	check("レーザーが船体を照らす", a._light._beam.any(func(x): return x.visible and x.light_energy > 0.1 and x.light_color.g > x.light_color.r))
	check("自動のレーザーがすぐ当たる", hp1 < hp0, "%.0f → %.0f" % [hp0, hp1])
	l.g.mode = 0
	t.hp = t.max
	var n := a.fire()
	run.call(0.02)
	check("砲口の炎が船体を照らす", a._light._fire.any(func(x): return x.visible and x.light_energy > 0.1))
	check("撃てと言うと実弾の 2 門が撃つ", n >= 2 and k.load[0] > 3.5, str(n))
	hp1 = t.hp
	t.p += Vector3.ZERO
	for i in 60 * 12:
		t.p += t.v / 60.0
		a._process(1.0 / 60.0)
	check("動く目標に実弾が当たる", t.hp < hp1, "%.0f → %.0f" % [hp1, t.hp])
	t.hp = 1.0
	a._strike(t, t.p, 10.0, Vector3.RIGHT, 100.0)
	check("撃破すると目標から外れる", a.lock.is_empty() and a.targets().is_empty())
	# 演習: 敵が来る、当たると区画が傷み、直る
	a.start_practice("easy")
	check("演習で敵が出る", a.foes.size() >= 3 and a.wave == 1, str(a.foes.size()))
	while a._task >= 0:
		run.call(0.1)
		OS.delay_msec(2)
	check("敵の弾が船体に当たる", a._own_hit(r.global_basis * Vector3(300, 0, 0), r.global_basis * Vector3(-300, 0, 0)) != Vector3.INF)
	for f in a.foes:       # 修理だけを見る
		f.load = 1.0e9
		f.ms_t = 1.0e9
		f.fly_t = 1.0e9
	var e: Dictionary = a.parts.filter(func(x): return x.kind == "engine")[0]
	a._hurt(r.global_basis * e.pos, e.max * 0.7)
	run.call(0.1)
	check("機関が傷むと推力が落ちる", r.health < 0.5 and a.hp < a.hp_max, "%.2f" % r.health)
	run.call(40.0)
	check("応急修理で元に戻る", is_equal_approx(r.health, 1.0), "%.2f" % r.health)
	var b: Dictionary = a.parts.filter(func(x): return x.kind == "bridge")[0]
	b.hp = 0.0
	check("艦橋が傷むと舵が遅れる", a.steer(Vector2.ZERO, Vector2.RIGHT, 0.1).x < 0.1)
	# 船体の穴と、折れる砲身
	b.hp = b.max
	var tris := func() -> int:
		var c1 := 0
		for mi: MeshInstance3D in k.barrels[0].joint.node.find_children("*", "MeshInstance3D", true, false):
			for v: Vector3 in mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
				c1 = maxi(c1, roundi(mi.position.y + v.y))
		return c1
	var long: int = tris.call()
	a._hurt(r.global_basis * Vector3(8, 0, 20), a.hp_max * 0.01, r.global_basis * Vector3.LEFT)
	check("同じ所に当たると船体に穴が開く", a._spots[-1].hole and r.get_children().any(func(x): return x.has_meta("damage_mark")))
	var foot: Vector3 = WeaponRig._about(k.pivot, k.axis, k.yaw) * (k.barrels[0].root as Vector3)
	var mid := foot + WeaponRig.dir_of(k, k.yaw, k.elev) * 4.5
	a._hurt(r.global_basis * mid, a.hp_max * 0.01, Vector3.DOWN)
	check("砲身に当たると途中で折れ、その砲身は撃てない", k.has("cut") and k.cut.has(0) and int(tris.call()) < long, "%d → %d" % [long, tris.call()])
	# 自動操艦: 遠い敵へ近づく
	var one: Dictionary = a.foes.filter(func(f): return not f.cls in ["ac", "ms"])[0]
	for f in a.foes:
		if f != one:
			f.hp = 0.0
	a.foes.assign([one])
	one.cls = "bb"
	one.p = Vector3(90000, 0, 0)
	one.o = Vector3.ZERO
	one.load = 1.0e9
	r.place_in_orbit(0.0, 140.0, 400000.0)
	a._seen = []
	a.set_maneuver("close")
	for i in 300:
		r.step(1.0 / 60.0)
		a._process(1.0 / 60.0)
	check("自動操艦で敵の方へ動き、砲を向ける向きへ回す", a._drift.x > 0.2 and r.nudge.x > 0.0 and r.aim == Rocket.Aim.PILOT, "%.2f m/s 敵 %.0f 押す力 %.2f 向き %d" % [a._drift.x, one.hp, r.nudge.x, r.aim])
	# 多くの砲が狙う敵を選び、大口径の砲を全部向けられる構えを選ぶ
	var two := a._foe("dd", Vector3(-4000, 0, 0))
	a.lock = {}
	k.target = one
	l.target = two
	check("主砲を向ける相手は、大きい砲が狙っている敵", is_same(a._pick_prey([two, one]), one))
	a.lock = two
	check("照準で捉えた敵を優先する", is_same(a._pick_prey([one, two]), two))
	a.lock = {}
	two.hp = 0.0
	a.foes.erase(two)
	two.node.queue_free()
	var most_guns := func(way: Vector3) -> int:
		for i in 60:
			a._best = a._best_basis(way)
		var v := a._best.inverse() * way
		return a.rig.mounts.filter(func(x):
			var q := a._angles_in(x, v)
			return not q.is_empty() and GunClear.fits(x, q[0], q[1]) and a._open_at(x, q[0], q[1])).size()
	for x in a.rig.mounts:
		x["lo0"] = [x.lo, x.hi]
		x.lo = deg_to_rad(-120.0)
		x.hi = deg_to_rad(120.0)
	var us0 := Time.get_ticks_usec()
	var bears := []
	for way: Vector3 in [Vector3.FORWARD, Vector3.BACK, Vector3.RIGHT, Vector3(1, 0.5, 1).normalized()]:
		a._pose = Vector2.INF
		bears.append(most_guns.call(way))
	var us := (Time.get_ticks_usec() - us0) / 240.0
	check("どの方向の敵にも、全部の主砲を向ける構えを選ぶ", bears == [2, 2, 2, 2], "%s 1 回 %.1f ms" % [bears, us / 1000.0])
	for x in a.rig.mounts:
		x.lo = x.lo0[0]
		x.hi = x.lo0[1]
	# 敵は、艦の加速に引っ張られない: 艦が動いた分だけ、敵との相対の位置が変わる
	a.set_maneuver("off")
	one.rel = 0.0
	one.far = 1.0e6
	one.turn = 0.0
	one.o = Vector3.ZERO
	one.p = Vector3(5000, 0, 0)
	a._drift = Vector3.ZERO
	a._shots = [{"p": Vector3(0, 9000, 0), "v": Vector3.UP * 100.0, "left": 60.0, "dmg": 1.0, "cal": 100.0, "col": Color.WHITE, "foe": true}]
	r.nudge = r.global_basis.y * 2.0
	var push := r.pushed
	for i in 300:
		r.step(1.0 / 60.0)
		a._process(1.0 / 60.0)
	push = r.pushed - push
	check("艦が加速しても、敵は付いてこない", push.length() > 1.0 and (one.v + push).length() < 0.2 and (one.p - Vector3(5000, 0, 0)).dot(push.normalized()) < -push.length() * 2.0, "艦 %s 敵 %s %s" % [push, one.v, one.p])
	check("飛んでいる弾も、艦の動きに引っ張られない", a._shots.size() == 1 and (a._shots[0].v - (Vector3.UP * 100.0 - push)).length() < 0.1)
	r.nudge = Vector3.ZERO
	# 艦が 5 IKn まで一気に加速すると置いていかれ、自分の機関で追いついて間合いの近くに来る
	one.rel = 600.0
	one.far = 20000.0
	one.p = Vector3(15000, 0, 0)
	a._own_motion()
	r.pushed.x -= 5.0 * GravityShip.IKN
	run.call(1.0)
	var left: float = one.p.length()
	run.call(60.0)
	check("離された敵は、自分の機関で追いついてくる", left > 1.0e6 and one.p.length() < 50000.0, "%.0f km → %.1f km" % [left / 1000.0, one.p.length() / 1000.0])
	check("IKn の表示", GravityShip.ikn(12000.0) == "0.023 IKn" and GravityShip.ikn(525000.0 * 22.0) == "22.0 IKn")
	a.stop_practice()
	check("やめると、砲身と船体が元に戻る", not k.has("cut") and int(tris.call()) == long and a.maneuver == "off" and r.nudge == Vector3.ZERO)
	check("演習をやめると元通り", a.foes.is_empty() and r.health == 1.0 and a.works("bridge") == 1.0)
	a.free()
	r.free()
	# 重力場機関の艦も自動操艦で動き、飛んでくる弾をよける
	sp.rocket.gravity = {"type": "gravity3", "accel": 60.0, "vmax": 12000.0, "turn": 22.0, "boundary": -1.5, "ikn": 22.0, "compress": 3000.0, "twist": 1}
	var hits := []
	for how in ["off", "keep"]:
		var g := GravityShip.new(sp)
		root.add_child(g)
		g.set_physics_process(false)
		g.set_visual(_gun_ship_model())
		var b2 := SpaceArms.new()
		root.add_child(b2)
		b2.set_process(false)
		b2.setup(g)
		g.place_in_orbit(0.0, 140.0, 400000.0)
		g.ignite()
		g.orbit.vx = 0.0      # 止まった所から
		g.orbit.vy = 0.0
		g.orbit.vz = 0.0
		b2.start_practice("easy")
		while b2._task >= 0:
			b2._process(0.01)
			OS.delay_msec(2)
		for f in b2.foes:
			f.node.queue_free()
		b2.foes.clear()
		b2._shots.clear()
		var foe := b2._foe("bb", Vector3(12000, 0, 0))
		foe.load = 1.0e9
		foe.rel = 0.0
		foe.turn = 0.0
		b2.set_maneuver(how)
		b2._t = 0.0
		var hp2 := b2.hp
		var back := 0.0
		var jerk := 0.0
		var v0 := g.rel_velocity().length()
		for i in 60 * 20:
			g.step(1.0 / 60.0)
			back = minf(back, g.rel_velocity().dot(-g.global_basis.z))
			jerk = maxf(jerk, absf(g.rel_velocity().length() - v0) * 60.0)
			v0 = g.rel_velocity().length()
			if i % 120 == 0 and i < 600:      # 今の動きを先読みした、まっすぐ当たる弾
				b2._shots.append({"p": foe.p, "v": foe.v + SpaceArms.lead(-foe.p, -foe.v, 1200.0)[0] * 1200.0, "left": 60.0, "dmg": 50.0, "cal": 400.0, "col": Color.RED, "foe": true})
			b2._process(1.0 / 60.0)
			if b2.hp < hp2:
				hits.append(how)
				b2.hp = hp2
		if how == "keep":
			check("重力場機関の艦が、自動操艦で動き続ける", g.steer_on and b2._drift.length() > 5.0, "%.1f m/s" % b2._drift.length())
			check("自動操艦で後進せず、決まった加速のうちで動く", back > -1.0 and jerk < 60.0 * 1.2, "後ろへ %.1f m/s 加減速 %.0f m/s²" % [back, jerk])
			b2.set_maneuver("off")
			g.step(1.0 / 60.0)
			check("自動操艦をやめると手の操縦に戻る", not g.steer_on and not g.guided)
		b2.free()
		g.free()
	check("自動操艦で、まっすぐ飛んでくる弾をよける", hits.count("off") >= 4 and hits.count("keep") == 0, str(hits))


## 宇宙の港: 前のシムの書き出しから取り込み → 自動の入港 → 出港、横から・奥からの進入、港の壁
func test_space_dock() -> void:
	var was := SpacePorts.dir
	SpacePorts.dir = "user://test_ports"
	SpacePorts.set_data({"dir": SpacePorts.dir, "ports": [], "target": "", "voyage": {}})
	var glb := (func():
		var n := _box_node("壁", Vector3(60, 60, 4), Vector3(0, 0, -100))
		var d := GLTFDocument.new()
		var g := GLTFState.new()
		var o := Node3D.new()
		o.add_child(n)
		n.owner = o
		d.append_from_scene(o, g)
		var out := d.generate_buffer(g)
		o.free()
		return out).call() as PackedByteArray
	var x := {"ports": [{"port": {"id": "p1", "name": "第一ドック", "position": {"x": 0, "y": 100, "z": -3000}, "quaternion": {"x": 0, "y": sin(PI / 4.0), "z": 0, "w": cos(PI / 4.0)}, "updatedAt": 5},
			"model": {"format": "glb", "fileName": "d.glb", "glbDataUrl": "data:x;base64," + Marshalls.raw_to_base64(glb), "adjust": {"rotationDeg": {"x": 0, "y": 0, "z": 0}, "scale": 1, "offset": {"x": 0, "y": 0, "z": 0}}}}],
		"dockingTarget": {"position": {"x": 0, "y": 100, "z": -3000}, "quaternion": {"x": 0, "y": sin(PI / 4.0), "z": 0, "w": cos(PI / 4.0)}},
		"voyage": {"income": 12345.0, "count": 3, "best": {"home>moon": {"score": 88, "rank": "A", "time": 125}}}}
	var bytes := JSON.stringify({"format": SpaceSimPack.FORMAT, "items": [], "extras": x}, "", false).to_utf8_buffer()
	SpaceSimPack.entries_in(bytes)
	check("書き出しの港と成績を見つける", SpacePorts.describe(SpaceSimPack.extras.x) == "宇宙の港 1 か所・定期航路の成績 3 回分", SpacePorts.describe(SpaceSimPack.extras.x))
	check("港を取り込み、目的地を選ぶ", SpacePorts.take(SpaceSimPack.extras.x, bytes, SpaceSimPack.extras.cuts) == 1 and SpacePorts.target().name == "第一ドック")
	SpacePorts._data = {}
	check("書いたものを読み直せる", SpacePorts.target().name == "第一ドック" and SpacePorts.voyage_text().contains("母港 → 月  A（88 点・2:05）") and SpacePorts.voyage_text().contains("12,345"), SpacePorts.voyage_text())
	check("同じファイルをもう一度読んでも増えない", SpacePorts.take(SpaceSimPack.extras.x, bytes, SpaceSimPack.extras.cuts) == 0 and SpacePorts.data().ports.size() == 1)
	var m := _gun_ship_model()
	var c := Flight.cfg_from(SpaceSimPack.to_plane({"hull": {"hasModel": true, "scale": 1.0, "dims": {"x": 16, "y": 33, "z": 160}}, "mass": 1.0e6, "inertiaFactor": 1.0,
		"mains": [{"position": {"x": 0, "y": 0, "z": 80}, "thrust": 1.0e7, "diameter": 5}], "gyro": {"torque": 1.0e8}, "dockingFace": {"axis": "px", "offsetU": 5, "offsetV": 0},
		"rcs": {"thrust": 5.0e5, "pods": [{"position": {"x": 8, "y": 0, "z": -60}, "normal": {"x": 1, "y": 0, "z": 0}}, {"position": {"x": -8, "y": 0, "z": 60}, "normal": {"x": -1, "y": 0, "z": 0}}]}}))
	var r := Rocket.new(RocketBuilder.from_model(AircraftAnalyzer.from_model(m)._tris, "入港艦", c))
	root.add_child(r)
	r.set_physics_process(false)
	r.set_visual(m)
	r.place_in_orbit(20.0, 140.0, 400000.0)
	var d := SpaceDock.new()
	root.add_child(d)
	d.set_physics_process(false)
	d.setup(r)
	var log := []
	d.message.connect(func(t): log.append(t))
	d.place(SpacePorts.target(), false)
	var run := func(t: float, stop: Callable) -> float:
		var k := 0.0
		while k < t and not stop.call():
			r.step(1.0 / 60.0)
			d._physics_process(1.0 / 60.0)
			k += 1.0 / 60.0
		return k
	run.call(30.0, func(): return false)
	check("何もしなければ、港に対してほとんど動かない (潮汐の力だけ)", d.vel.length() < 0.2, "%.4f m/s" % d.vel.length())
	var far := d.distance()
	d.start_auto()
	var t: float = run.call(900.0, func(): return d.phase == SpaceDock.Phase.DOCKED)
	check("自動で入港する", d.phase == SpaceDock.Phase.DOCKED, "%.0f m から %.0f 秒 残り %.2f m %s" % [far, t, d.distance(), str(log)])
	# 右舷の面 (前へ 5 m) が港の点に来て、右舷が港の奥を向く
	var x0 := Transform3D(d.to_world().inverse() * r.global_basis, d.at)
	var f := SpaceDock.face(r.rs, Vector3(0, 0, r._cg) + r._cxy)
	check("接舷する面が港の点に重なる", (x0 * f.origin).distance_to(Vector3(0, 100, -3000)) < 0.05 and (x0.basis.x).distance_to(-d.gate.basis.z) < 0.02, str(x0 * f.origin))
	run.call(60.0, func(): return false)
	check("入港中は港と一緒に回る", d.phase == SpaceDock.Phase.DOCKED and d.distance() < 0.01)
	d.leave_port()
	run.call(20.0, func(): return false)
	check("出港して離れる", d.phase == SpaceDock.Phase.FREE and d.distance() > 5.0, "%.1f m" % d.distance())
	# 港の奥の側から
	d.at = d.goal.origin - d.gate.basis.z * 500.0
	d.vel = Vector3.ZERO
	d._put()
	d._was = d.at
	d._touch = false
	d.start_auto()
	t = run.call(1500.0, func(): return d.phase in [SpaceDock.Phase.DOCKED, SpaceDock.Phase.FREE])
	check("奥の側からでも、回り込んで入港する", d.phase == SpaceDock.Phase.DOCKED, "%.0f 秒 %s" % [t, str(log.slice(-2))])
	# 壁へ向かって進む
	d.let_go()
	d.at = d.goal.origin - d.gate.basis.z * 200.0
	d.vel = d.gate.basis.z * 5.0
	d._put()
	d._was = d.at
	d._touch = false
	log.clear()
	run.call(40.0, func(): return not log.is_empty())
	check("港の壁を通り抜けない", log.size() > 0 and String(log[0]).begins_with("港にぶつかりました"), str(log))
	d.free()
	r.free()
	for q in DirAccess.get_files_at(SpacePorts.dir):
		DirAccess.remove_absolute(SpacePorts.dir + "/" + q)
	DirAccess.remove_absolute(SpacePorts.dir)
	SpacePorts.dir = was
	SpacePorts._data = {}


## 重力場機関の宇宙船: 水に浮き、面に支えられて飛び、軌道・内空航行・帰還ができる
## 3D の星図: 軌道の線の形、海図との境目、輪の間隔、恒星の位置
func test_star_map() -> void:
	Solar.setup()
	var earth := Solar.body("earth")
	Solar.use(earth)
	# 線の上の点は、どれも同じ楕円 (r = a(1 - e²) / (1 + e cos ν)) に乗り、今の位置を通る
	var worst := 0.0
	for id in ["mercury", "neptune", "moon"]:
		var b := Solar.body(id)
		var p := StarMap._vec(Solar.local(b, 0.0))
		var v := (StarMap._vec(Solar.local(b, 600.0)) - StarMap._vec(Solar.local(b, -600.0))) / 1200.0
		var c := StarMap.conic(p, v, b.up.gm + b.gm)
		var lo := INF
		var hi := 0.0
		for q: Vector3 in c.pts:
			var d: float = (p + q * c.a).length() / c.a
			lo = minf(lo, d)
			hi = maxf(hi, d)
		worst = maxf(worst, maxf(absf(lo - (1.0 - c.e)), absf(hi - (1.0 + c.e))))
		check("星図: 軌道は今の位置を通る (%s)" % id, c.pts[96].length() < 1.0e-6)
	check("星図: 軌道の近い所と遠い所", worst < 0.002, str(worst))
	# 双曲線 (脱出)
	var h := StarMap.conic(Vector3(7.0e6, 0, 0), Vector3(0, 1.3e4, 0), earth.gm, 9.0e8)
	var end: float = (Vector3(7.0e6, 0, 0) + (h.pts[-1] as Vector3) * h.a).length()
	check("星図: 離れていく道は、重力の届く端まで", h.period == INF and absf(end / 9.0e8 - 1.0) < 0.01, str(end))
	# 海図 ↔ 星図
	var made: Array = RocketBuilder.build("saturn5")
	var r := Rocket.new(made[1])
	r.high = true
	r.height_now = 3.6e7
	check("静止軌道は海図のまま", not StarMap.beyond(r))
	r.height_now = 3.9e7
	check("境目で行き来しない", StarMap.beyond(r, true) and not StarMap.beyond(r, false))
	r.height_now = 5.0e7
	check("その外は星図", StarMap.beyond(r))
	r.height_now = 1000.0
	Solar.use(Solar.body("mars"))
	check("ほかの天体では星図", StarMap.beyond(r))
	Solar.use(earth)
	r.free()
	made[0].free()
	var ok := true
	for d in [3.0e3, 7.0e6, 4.0e8, 2.0e11, 9.0e12, 3.0e17]:
		var k: float = StarMap.ring_step(d) / d
		ok = ok and k > 0.09 and k <= 0.42
	check("星図: 輪の間隔は、見る距離に合う", ok)
	var n := StarMap.near_stars()
	var s: int = n.names.find_key("シリウス")
	check("星図: シリウスは 8.6 光年", absf((n.pos[s] as Vector3).length() - 8.6) < 0.1 and absf(n.mag[s] - 1.45) < 0.15, str(n.pos[s]))
	# 計器の球: 機首の向きは真ん中 (手前)
	check("計器の球の真ん中は機首", SpaceConsole.spot(Vector3.FORWARD) == Vector3(0, 0, 1) and SpaceConsole.spot(Vector3.RIGHT) == Vector3.RIGHT)


## 星図のほかの船: 船から見た向きと、最接近の説明
func test_star_map_contacts() -> void:
	check("星図: 船から見た向き", ContactInfo.side(Vector3(0, 0, -1)) == "正面" and ContactInfo.side(Vector3(1, 1, 0)) == "右の上" and ContactInfo.side(Vector3(-1, -0.5, 1)) == "左後ろの下" and ContactInfo.side(Vector3(0, -1, 0.1)) == "真下")
	var t := "\n".join(ContactInfo.space({"id": "@a1", "name": "駆逐艦", "kind": "演習の相手", "p": Vector3(1000, 0, -8000), "v": Vector3(0, 0, 100), "len": 118.0, "hp": 0.5}, Basis.IDENTITY))
	check("星図: ほかの船の説明", t.contains("駆逐艦（演習の相手）") and t.contains("50 %") and t.contains("正面") and t.contains("100 m/s・近づいています") and t.contains("80 秒後・1000 m"), t.replace("\n", " / "))


## 定期航路: 見積もりどおりに着き、採点して、引き継いだ成績に足す
func test_space_voyage() -> void:
	var was := SpacePorts.dir
	SpacePorts.dir = "user://test_ports_voyage"
	SpacePorts.set_data({"dir": SpacePorts.dir, "ports": [], "target": "", "voyage": {"count": 3, "income": 1000.0, "best": {"home>moon": {"score": 20, "rank": "D", "time": 900}, "moon>mars": {"score": 100, "rank": "S", "time": 9}}}})
	Solar.setup()
	var e := Solar.body("earth")
	Solar.use(e)
	var r: Array = RocketBuilder.build("cruiser")
	var g := GravityShip.new(r[1])
	g.terrain = FlatSea.new()
	root.add_child(g)
	g.set_physics_process(false)
	g.set_visual(r[0])
	g.place_in_orbit(20.0, 140.0, 400000.0)
	var v := SpaceVoyage.new()
	root.add_child(v)
	v.set_physics_process(false)
	v.setup(g)
	check("行き先に今いる所は出ない", v.here() == "home" and v.destinations() == SpaceVoyage.DESTS)
	for key in ["moon", "mars", "titan", "pluto", "mercury", "home"]:
		var from := v.here()
		v.start(key)
		if key != "titan":
			v.trip.events.clear()
		else:
			v.trip.events = [{"ev": SpaceVoyage.EVENTS[2], "at": 25.0}, {"ev": SpaceVoyage.EVENTS[3], "at": 60.0}]
		var sched: float = v.trip.sched
		var est := v.estimate(key)
		g.autopilot = GravityPilot.travel(g, SpaceVoyage.body_of(key))
		var slow := INF
		var held := false
		var t := 0.0
		while t < 3000.0 and not v.trip.is_empty():
			g.step(1.0 / 60.0)
			v.step(1.0 / 60.0)
			if key == "titan" and not v.trip.is_empty():
				if v.trip.card.get("id", "") == "distress":
					v.choose(0)
				if v.trip.hold > 5.0 and v.trip.hold < 10.0 and g.inner:
					held = true
					slow = minf(slow, g.eff)
			t += 1.0 / 60.0
		var s := v.result
		check("%s → %s" % [SpaceVoyage.label(from), SpaceVoyage.label(key)], not s.is_empty() and v.here() == key and s.t < sched * (1.0 if key != "titan" else 1.5) and s.t > sched * 0.4 and s.score >= 85, "%.0f 秒 見積もり %.0f ダイヤ %.0f 秒 %s" % [s.get("t", t), est, sched, str([s.get("score"), s.get("rank"), s.get("fare")])])
		if key == "titan":
			check("足止めのあいだはゆっくり進み、時間切れなら安全な方を選ぶ", held and slow < 40000.0 and s.log == ["救難信号: 救助に向かう", "急病人: 船内で手当てを続ける"] and s.service == 18.0, "%.0f m/s %s" % [slow, str(s.log)])
	var w: Dictionary = SpacePorts.data().voyage
	check("引き継いだ成績に足し、良い方を残す", int(w.count) == 9 and float(w.income) > 1000.0 and int(w.best["home>moon"].score) >= 85 and int(w.best["moon>mars"].score) == 100 and w.best.has("mercury>home"), str(w.best.keys()))
	v.start("moon")
	g.autopilot = GravityPilot.travel(g, Solar.body("mars"))
	v.step(0.1)
	check("行き先を変えると航海は終わる", v.trip.is_empty() and int(SpacePorts.data().voyage.count) == 9)
	g.free()
	v.free()
	Solar.use(e)
	for q in DirAccess.get_files_at(SpacePorts.dir):
		DirAccess.remove_absolute(SpacePorts.dir + "/" + q)
	DirAccess.remove_absolute(SpacePorts.dir)
	SpacePorts.dir = was
	SpacePorts._data = {}


## 宇宙船と海: 浮く・波に揺られる・走る・潜る
func test_craft_sea() -> void:
	var was := Vector2(Geo.origin_lat, Geo.origin_lon)
	Geo.origin_lat = 34.0
	Geo.origin_lon = 140.0
	# 箱の浮力
	var bm := BoxMesh.new()
	bm.size = Vector3(10, 8, 40)
	var tris := PackedVector3Array(bm.get_faces())
	var hy := CraftHydro.new()
	hy._take(CraftHydro.shape(tris))
	check("箱の体積", absf(hy.volume / 3200.0 - 1.0) < 0.06, "%.0f m³" % hy.volume)
	check("半分沈んだ箱の浮力", absf(hy.rest(Basis.IDENTITY, 0.0)[0] / (1600.0 * 1025.0 * 9.80665) - 1.0) < 0.06)
	var w := make_world(0)
	var o: Ocean = w[1]
	var make := func(k: String) -> Rocket:
		var r := RocketBuilder.build(k)
		var a: Rocket = Rocket.new(r[1]) if r[1].rocket.gravity.is_empty() else GravityShip.new(r[1])
		a.terrain = FlatSea.new()
		a.ocean = o
		root.add_child(a)
		a.set_physics_process(false)
		a.set_visual(r[0])
		return a
	var run := func(a: Rocket, t: float, each := Callable()) -> void:
		for i in int(t * 60.0):
			o.time += 1.0 / 60.0
			a.step(1.0 / 60.0)
			if each.is_valid():
				each.call()
	# ---- 重力場機関の艦 ----
	var a := make.call("cruiser") as GravityShip
	a.place_hover(Vector3(0, 0, 0), 0.0)
	a.hydro.ask_now(a)
	run.call(a, 40.0)
	check("凪: 境界面の高さに水平に浮く", a.afloat and a.on_water and absf(a.global_position.y + a.boundary()) < 1.0 and a.global_basis.y.y > 0.998, "%.2f m %s" % [a.global_position.y, a.global_basis.y])
	a.throttle = a.lever_for(15.0)
	run.call(a, 40.0)
	check("海の上を走る", a.on_water and absf(-a.linear_velocity.z - 15.0) < 2.5, str(a.linear_velocity))
	a.stick.x = 1.0
	run.call(a, 3.0)
	a.stick.x = 0.0
	run.call(a, 5.0)
	check("海の上で右へ曲がる", -a.global_basis.z.x > 0.5 and a.linear_velocity.normalized().dot(-a.global_basis.z) > 0.97, str(-a.global_basis.z))
	o.set_sea_state(4)
	var m := [0.0, 0.0, 0.0, 0.0]
	run.call(a, 60.0, func():
		m[0] = minf(m[0], a.global_position.y + a.boundary())
		m[1] = maxf(m[1], a.global_position.y + a.boundary())
		m[2] = maxf(m[2], absf(a.global_basis.z.y))
		m[3] = maxf(m[3], absf(a.global_basis.x.y)))
	check("荒れた海では波に揺られるが、ひっくり返らない", m[1] - m[0] > 0.5 and m[1] - m[0] < 20.0 and m[2] > 0.005 and m[2] < 0.4 and m[3] < 0.5, "上下 %.1f m 縦揺れ %.1f° 横揺れ %.1f°" % [m[1] - m[0], rad_to_deg(asin(m[2])), rad_to_deg(asin(m[3]))])
	# 場を止めても、境界面がそのまま水面
	for sea in [4, 0]:
		o.set_sea_state(sea)
		a.throttle = 0.0
		run.call(a, 40.0)
		a.cutoff()
		var tip := [0.0, 0.0]
		run.call(a, 60.0, func():
			tip[0] = maxf(tip[0], absf(a.global_position.y + a.boundary()))
			tip[1] = maxf(tip[1], rad_to_deg(a.global_basis.y.angle_to(Vector3.UP))))
		check("海の上で場を止めても、同じ高さと姿勢で浮く (波 %d)" % sea, not a.lit and a.on_water and tip[0] < (4.0 if sea else 0.3) and tip[1] < (12.0 if sea else 0.5), "ずれ %.2f m 傾き %.1f°" % tip)
		a.ignite()
		run.call(a, 5.0)
	o.set_sea_state(4)
	a.throttle = a.lever_for(15.0)
	a.climb = -1.0
	run.call(a, 8.0)
	check("下降で潜る", a.dive and not a.on_water and a.global_position.y < -25.0, "%.0f m" % a.global_position.y)
	a.climb = 0.0
	run.call(a, 5.0)
	var y := a.global_position.y
	run.call(a, 10.0)
	check("水中で深さを保って進む", a.dive and absf(a.global_position.y - y) < 1.0 and a.linear_velocity.length() > 10.0 and a.linear_velocity.length() < 62.0, "%.1f m %.1f m/s" % [a.global_position.y - y, a.linear_velocity.length()])
	a.bed_at = func(_p: Vector3): return -150.0
	a.climb = -1.0
	run.call(a, 30.0)
	check("海底で止まる", absf(a.global_position.y - (-150.0 + a._half)) < 2.0 and not a.wrecked, "%.1f" % a.global_position.y)
	a.climb = 1.0
	run.call(a, 40.0)
	check("上昇で水から出て飛ぶ", not a.dive and not a.splashed and a.global_position.y > 20.0, "%.0f m" % a.global_position.y)
	a.free()
	# ---- ふつうのロケット ----
	o.set_sea_state(0)
	var s := make.call("saturn5") as Rocket
	for i in 4:
		s._drop(false)
	s._shed_extras(true)
	s.global_basis = Basis(Vector3.RIGHT, PI * 0.5)
	s.global_position = Vector3(0, 6, 0)
	s.linear_velocity = Vector3(0, -7, 0)
	s.met = 100.0
	run.call(s, 20.0)
	check("カプセルは底を下にして浮く", s.splashed and not s.wrecked and -s.global_basis.z.y > 0.95 and absf(s.global_position.y) < 3.0, "%.2f m %s" % [s.global_position.y, -s.global_basis.z])
	s.free()
	var t := make.call("saturn5") as Rocket
	for i in 2:
		t._drop(false)
	t._shed_extras(true)
	t.global_basis = Basis(Vector3.RIGHT, PI * 0.5 - 0.1)
	t.global_position = Vector3(0, 14, 0)
	t.met = 100.0
	run.call(t, 90.0)
	check("背の高いロケットは倒れて、横になって浮く", t.on_water and absf(t.global_basis.z.y) < 0.35 and absf(t.global_position.y) < 5.0, "%.2f m %s" % [t.global_position.y, t.global_basis.z])
	t.throttle = 1.0
	t.ignite()
	var top := [0.0]
	run.call(t, 12.0, func(): top[0] = maxf(top[0], t.linear_velocity.length()))
	check("噴射で水の上を走る", top[0] > 3.0 and t.global_position.is_finite(), "%.1f m/s" % top[0])
	t.cutoff()
	run.call(t, 40.0)
	t.now().thrust = 3.0 * t.mass() * 9.81      # この段だけでは持ち上がらないので、強くして試す
	t.now().thrust_sl = t.now().thrust
	t._recenter()
	t.autopilot = RocketPilot.launch(t)
	run.call(t, 75.0)
	check("海に横たわった所から、立ち上がって打ち上がる", not t.wrecked and not t.on_water and t.global_position.y > 500.0, "%.0f m %s" % [t.global_position.y, -t.global_basis.z])
	t.free()
	w[0].queue_free()
	Geo.origin_lat = was.x
	Geo.origin_lon = was.y
	# 水に沈んだ噴き出し口
	var bl := WaterBlast.new()
	var oc := Ocean.new()
	bl.ocean = oc
	bl.push("s", Vector3(0, -3, 0), Vector3(0, 0, 1), 1.0e6, 1.0)
	bl.push("d", Vector3(0, -30, 0), Vector3(0, 0, 1), 1.0e6, 1.0)
	check("浅く沈んだ噴射は水面を沸き立たせ、深ければ届かない", bl._pushed.has("s") and not bl._pushed.has("d"))
	bl.free()
	oc.free()


func test_gravity_ship() -> void:
	var was := Vector2(Geo.origin_lat, Geo.origin_lon)
	Geo.origin_lat = 34.0
	Geo.origin_lon = 140.0
	var r := RocketBuilder.build("cruiser")
	var a := GravityShip.new(r[1])
	a.terrain = FlatSea.new()
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(r[0])
	a.place_hover(Vector3.ZERO, PI * 0.5)
	var run := func(t: float): _fly_rocket(a, t, func(): return false)
	run.call(5.0)
	check("水に浮かび、境界面と水面が同じ高さ", a.splashed and absf(a.global_position.y + a.boundary()) < 0.6, "%.2f" % a.global_position.y)
	a.climb = 1.0
	run.call(20.0)
	a.climb = 0.0
	run.call(15.0)
	var y := a.global_position.y
	run.call(20.0)
	check("手を離すと、その高さに止まって浮く", y > 50.0 and absf(a.global_position.y - y) < 0.5 and a.linear_velocity.length() < 0.1, "%.1f m %.3f m/s" % [y, a.linear_velocity.length()])
	a.throttle = a.lever_for(250.0)
	run.call(30.0)
	var v0 := a.linear_velocity.length()
	check("レバーの速さで進む", absf(v0 - 250.0) < 2.0, "%.1f" % v0)
	a.stick.x = 1.0
	run.call(2.0)
	var heel := rad_to_deg(asin(a.global_basis.x.y))
	run.call(2.0)
	a.stick.x = 0.0
	run.call(6.0)
	var f := -a.global_basis.z
	check("旋回しても速さは落ちず、横滑りもしない", absf(a.linear_velocity.length() - v0) < 3.0 and a.linear_velocity.normalized().dot(f) > 0.999 and f.z > 0.9, "%.1f m/s %s" % [a.linear_velocity.length(), f])
	check("旋回中は外側へ少し傾き、戻る", heel > 1.0 and heel < 5.1 and absf(a.global_basis.x.y) < 0.005, "%.1f° → %.2f°" % [heel, rad_to_deg(asin(a.global_basis.x.y))])
	# 演習の敵: 波が来たときの速さのまま。艦が増速・旋回しても付いてこない
	var arms := SpaceArms.new()
	root.add_child(arms)
	arms.set_process(false)
	arms.setup(a)
	arms.practice = true
	var foe := arms._foe("dd", Vector3(0, 0, 9000))
	foe.merge({"rel": 0.0, "far": 1.0e6, "turn": 0.0, "load": 1.0e9, "ms_t": 1.0e9}, true)
	var from := a.linear_velocity
	arms._process(0.0)
	a.throttle = a.lever_for(400.0)
	a.stick.x = 1.0
	for i in 600:
		a.step(1.0 / 60.0)
		arms._process(1.0 / 60.0)
	check("重力場の艦が増速・旋回しても、敵は付いてこない", (a.linear_velocity - from).length() > 100.0 and (foe.v - (from - a.linear_velocity)).length() < 1.0 and absf(foe.p.length() - 9000.0) > 100.0, "艦 %s → %s 敵 %s" % [from, a.linear_velocity, foe.v])
	arms.free()
	a.stick.x = 0.0
	a.throttle = a.lever_for(250.0)
	run.call(30.0)
	a.stick.y = 1.0
	run.call(1.5)
	a.stick.y = 0.0
	a.level = true
	run.call(12.0)
	check("水平に戻る", absf(a.global_basis.z.y) < 0.01 and a.global_basis.y.y > 0.999, str(a.global_basis.z))
	a.level = false
	a.throttle = 1.0
	_fly_rocket(a, 240.0, func():      # 地球の丸みで上がらないよう、水平のまま
		a.level = true
		return a.linear_velocity.length() > 29.5 * Rocket.sound(a.height_now))
	a.level = false
	check("海面のそばでもマッハ 30 くらいで飛べる", a.height_now < 12000.0 and a.linear_velocity.length() > 29.0 * Rocket.sound(a.height_now) and not a.wrecked, "%.0f m マッハ %.1f" % [a.height_now, a.linear_velocity.length() / Rocket.sound(a.height_now)])
	a.throttle = a.lever_for(250.0)
	_fly_rocket(a, 240.0, func(): return a.linear_velocity.length() < 300.0)
	# 軌道へ
	a.pad = {"lat": 34.0, "lon": 140.0, "r": 0.0}
	a.autopilot = GravityPilot.fly(a, "orbit")
	_fly_rocket(a, 1500.0, func(): return a.autopilot == null)
	var e := a.orbit.elements()
	check("自動で円い軌道に乗り、場が止まる", not a.lit and absf(e.peri - 250000.0) < 8000.0 and absf(e.apo - 250000.0) < 8000.0, "%.0f〜%.0f km %.0f 秒" % [e.peri / 1000.0, e.apo / 1000.0, a.met])
	# 場を起こしても、そのままの速さと高さ
	a.ignite()
	var h := a.height_now
	run.call(60.0)
	check("場で支えても、高さが変わらない", absf(a.height_now - h) < 300.0 and absf(a.rel_velocity().length() - Orbit.circular(h)) < 300.0, "%.0f m %.0f" % [a.height_now - h, a.rel_velocity().length()])
	# 内空航行で離れる
	a.stick.y = 1.0
	_fly_rocket(a, 30.0, func(): return -a.global_basis.z.y > 0.9)
	a.stick.y = 0.0
	a.toggle_inner()
	a.throttle = 1.0
	_fly_rocket(a, 60.0, func(): return not a.inner or a.height_now > 4.9e9 or Solar.away())
	check("内空航行で地球の重力の外まで行き、光速を超える", a.eff > 3.0e8 and Solar.away(), "%d km" % roundi(a.height_now / 1000.0))
	a.autopilot = GravityPilot.fly(a, "home", Vector2(34.0, 140.0))
	var rec := [0.0, 0.0]     # 上下のボタンの動きを使った時間、舵で動いている間の横滑りの割合
	_fly_rocket(a, 6000.0, func():
		var u := a.rel_velocity()
		if a.steer_on and not a.guided:
			rec[0] += 1.0 / 60.0
		elif not a.inner and u.length() > 200.0:
			rec[1] = maxf(rec[1], u.cross(-a.global_basis.z).length() / u.length())
		return a.autopilot == null)
	check("自動操船は機首の向きへ進み、まっすぐ降りるのは最後だけ", rec[0] < 60.0 and rec[1] < 0.15, "%.0f 秒 %.2f" % rec)
	var ll := Geo.to_latlon(a.global_position)
	check("地球へ戻り、ねらいの所に静かに着水する", a.landed() and not a.wrecked and Orbit.surface_dist(ll, Vector2(34.0, 140.0)) < 80.0, "%s %.1f km" % [ll, Orbit.surface_dist(ll, Vector2(34.0, 140.0)) / 1000.0])
	a.free()
	# 設定 (「乗り物」のページ) との行き来
	var rs: RocketSpec = RocketBuilder.build("cruiser")[1].rocket
	var c := RocketBuilder.to_cfg(rs)
	rs.model_len = 210.0
	rs.model_box = rs.hull
	c["drive"] = "gwave"
	c["len"] = 420.0
	c.erase("g_ikn")
	var n := RocketBuilder.with_cfg(rs, "x", c).rocket
	check("設定から機関が決まり、船体の箱も大きさに付いてくる", n.gravity.type == "gwave" and n.gravity.ikn == 29.0 and n.hull.size.is_equal_approx(rs.hull.size * 2.0))
	c["drive"] = ""
	check("化学ロケットに戻せる", RocketBuilder.with_cfg(rs, "x", c).rocket.gravity.is_empty())
	Geo.origin_lat = was.x
	Geo.origin_lon = was.y


func test_thunderbird3() -> void:
	check("名前で分かる", RocketBuilder.is_tb3("Thunderbird3-1") and RocketBuilder.is_tb3("サンダーバード3号") and not RocketBuilder.is_tb3("Thunderbird2"))
	check("設定で飛行機にも戻せる", Flight.is_rocket({"name": "Thunderbird3"}) and not Flight.is_rocket({"name": "Thunderbird3", "plane": {"craft": "plane"}}) and Flight.is_rocket({"name": "X", "plane": {"craft": "rocket"}}))
	# 形の代わり: 胴体と、まわりの 3 個のロケット (長さ 80 m)
	var tris := PackedVector3Array()
	var tube := func(at: Vector2, z0: float, z1: float, r0: float, r1: float) -> void:
		for k in 24:
			var p := Vector2.from_angle(TAU * k / 24.0)
			var q := Vector2.from_angle(TAU * (k + 1) / 24.0)
			var c := [Vector3(at.x + p.x * r0, at.y + p.y * r0, z0), Vector3(at.x + q.x * r0, at.y + q.y * r0, z0),
				Vector3(at.x + q.x * r1, at.y + q.y * r1, z1), Vector3(at.x + p.x * r1, at.y + p.y * r1, z1)]
			for i in [0, 1, 2, 0, 2, 3]:
				tris.append(c[i])
	tube.call(Vector2.ZERO, -40.0, 20.0, 0.1, 5.0)
	tube.call(Vector2.ZERO, 20.0, 30.0, 5.0, 5.0)
	for k in 3:
		tube.call(Vector2.from_angle(PI * 0.5 + TAU * k / 3.0) * 11.4, 23.6, 40.0, 2.0, 1.75)
	var sp := RocketBuilder.from_model(tris, "Thunderbird3-1", AircraftAnalyzer.default_cfg())
	var s := sp.rocket.stages[0]
	var arms := s.nozzles.size() == 3
	for n in s.nozzles:
		arms = arms and absf(Vector2(n.pos.x, n.pos.y).length() - 11.4) < 1.0
	check("エンジンは腕の先の 3 個だけ (胴体には無い)", arms, str(s.nozzles.map(func(n): return n.pos)))
	check("姿勢制御は 先端 20・中ほど 12・後ろ 24 (と腕の先 6)", s.rcs.size() == 62, str(s.rcs.size()))
	# 「乗り物」の画面の設定: 書いて読んでも同じ、大きさ・燃料・噴射口を替えられる
	var c: Dictionary = JSON.parse_string(JSON.stringify(RocketBuilder.to_cfg(sp.rocket)))
	var t := RocketBuilder.with_cfg(sp.rocket, "x", c)
	var s2 := t.rocket.stages[0]
	check("設定に書いて戻しても同じ", s2.rcs.size() == 62 and s2.nozzles[1].pos.distance_to(s.nozzles[1].pos) < 0.001 and s2.retros[2].dir.distance_to(s.retros[2].dir) < 0.001
		and is_equal_approx(s2.thrust, s.thrust) and t.model_transform.is_equal_approx(sp.model_transform) and is_equal_approx(t.mass, sp.mass))
	c.merge({"len": 40.0, "endless": false, "prop": 2000000.0, "engines": [{"p": [0, 0, 0], "d": [0, 0, 1], "r": 2.0}]}, true)
	t = RocketBuilder.with_cfg(sp.rocket, "x", c)
	check("設定で大きさ・燃料・エンジンを替えられる", is_equal_approx(t.length, 40.0) and is_equal_approx(t.model_transform.basis.get_scale().x, 0.5) and t.rocket.stages[0].nozzles.size() == 1
		and t.rocket.stages[0].nozzles[0].dir.z < -0.99 and is_equal_approx(t.mass, 2562000.0) and not t.rocket.endless)
	check("前に飛行機として保存した 3 号も宇宙船に入る", Flight.kind_of({"kind": "plane", "name": "Thunderbird3"}) == "spacecraft" and Flight.kind_of({"kind": "plane", "name": "Zero"}) == "plane"
		and Flight.kind_of({"kind": "spacecraft", "name": "X"}) == "spacecraft" and Flight.kind_of({"name": "X"}) == "ship")
	check("逆噴射は前へ噴く", s.retros.size() == 6 and s.retros.all(func(n): return n.dir.z > 0.5 or n.dir.z < -0.5))
	var was := Vector2(Geo.origin_lat, Geo.origin_lon)
	Geo.origin_lat = 28.6083
	Geo.origin_lon = -80.6041
	var a := _rocket_at(sp)
	a.set_visual(Node3D.new())
	a.place_on_pad(Vector3.ZERO, 12.0)
	a.autopilot = RocketPilot.launch(a)
	_fly_rocket(a, 900.0, func(): return a.autopilot == null)
	check("軌道に乗る", a.high and float(a.orbit.elements().peri) > 150000.0, str(a.orbit.elements()))
	a.autopilot = RocketPilot.land(a, Vector2(28.6083, -80.6041))
	_fly_rocket(a, 190000.0, func(): return a.landed())
	var miss := Orbit.surface_dist(Geo.to_latlon(a.global_position), Vector2(28.6083, -80.6041))
	check("噴射で、ねらった所に立って降りる", not a.wrecked and a.landed() and miss < 15.0 and -a.global_basis.z.y > 0.98, "ずれ %.1f m" % miss)
	a.free()
	# 前の既定値の燃料で保存した 3 号も、原子力の燃料に。火星まで行ってもほとんど減らない
	var old := AircraftAnalyzer.default_cfg()
	old["rocket"] = RocketBuilder.to_cfg(sp.rocket).merged({"endless": false, "isp": 1000.0, "prop": 3372000.0, "thrust": 55076000.0}, true)
	var nu := RocketBuilder.from_model(tris, "Thunderbird3-1", old)
	var ns := nu.rocket.stages[0]
	check("3 号は全力で何十時間も噴射できる", not nu.rocket.endless and ns.prop / ns.flow() > 30.0 * 3600.0 and is_equal_approx(nu.mass, 843000.0), "%.0f 時間" % (ns.prop / ns.flow() / 3600.0))
	old.rocket.isp = 900.0
	check("自分で決めた比推力は変えない", RocketBuilder.from_model(tris, "Thunderbird3-1", old).rocket.stages[0].isp == 900.0)
	Solar.setup()
	Geo.origin_lat = 28.6083
	Geo.origin_lon = -80.6041
	a = _rocket_at(nu)
	a.set_visual(Node3D.new())
	a.place_in_orbit(28.5, -60.0, 300000.0, 90.0)
	for id in ["mars", "saturn", "earth"]:
		var got := [false]
		var tp := TripPilot.go(a, Solar.body(id))
		tp.done.connect(func(k, _t): got[0] = k)
		a.autopilot = tp
		for i in 60 * 1800:
			if a.autopilot == null:
				break
			a.step(1.0 / 60.0)
		check("燃料のある 3 号が%sへ着く" % Solar.body(id).name, got[0] and Solar.main.id == id and a.prop > 0.6 * ns.prop, "残り %.1f%%" % (100.0 * a.prop / ns.prop))
	var kept := a.save_state()
	kept.erase("isp")
	kept.prop = 0.0
	a.restore(kept)
	check("前の燃料で空になった飛行の続きは、満タンから", a.prop == ns.prop)
	a.free()
	Solar.use(Solar.body("earth"))
	# 燃料が減る 1 段の機体: 残りの少ない燃料で、止まりきって立って降りる
	c.merge({"len": 60.0, "dry": 100000.0, "prop": 2000000.0, "thrust": 2000000.0 * 1.6 * 9.8, "isp": 400.0, "r": 3.0, "stand_r": 4.0, "retros": [], "rcs": []}, true)
	Geo.origin_lat = 28.6083
	Geo.origin_lon = -80.6041
	a = _rocket_at(RocketBuilder.with_cfg(sp.rocket, "x", c))
	a.set_visual(Node3D.new())
	a.place_on_pad(Vector3.ZERO, 12.0)
	a.autopilot = RocketPilot.launch(a)
	_fly_rocket(a, 900.0, func(): return a.autopilot == null)
	var up := a.high
	var had := a.prop
	a.autopilot = RocketPilot.land(a)
	_fly_rocket(a, 30000.0, func(): return a.landed())
	check("燃料が減る機体も、軌道へ行って立って降りる", up and a.landed() and not a.wrecked and a.prop > 0.0, "軌道で %.1f t、地上で %.1f t" % [had / 1000.0, a.prop / 1000.0])
	a.free()
	Geo.origin_lat = was.x
	Geo.origin_lon = was.y


## 星は OpenGL でも一番遠くに描く (前は手前に出て、船や機体に重なって見えた)
func test_stars_far() -> void:
	check("星は一番遠く", (load("res://sim/env/stars.gdshader") as Shader).code.contains("CLIP_SPACE_FAR"))
	# 地球は船や敵より向こうに描く。空の大気の層は、地球と同じ毎コマの高さを使う
	check("宇宙から見た地球も一番遠く", (load("res://sim/space/globe.gdshader") as Shader).code.contains("CLIP_SPACE_FAR"))
	var g := Globe.new()
	root.add_child(g)
	var cam := Camera3D.new()
	root.add_child(cam)
	g.visible = true
	g.place(cam, 400000.0, true)
	var out := [g.mat.get_shader_parameter("h"), g.mat.get_shader_parameter("reach")]
	g.place(cam, 20000.0, false)
	check("地形のある高さでは、地面より手前で船より向こう", out == [400.0, 0.0] and g.mat.get_shader_parameter("reach") * 1.74 < 20000.0 and g.mat.get_shader_parameter("reach") > 5000.0)
	g.free()
	cam.free()


## ふつうのロケットの自動の旅: サターンVで発射台 → 月の軌道 → 地球の海。燃料が減らない機体で火星 → 木星
func test_trip() -> void:
	var was := Vector2(Geo.origin_lat, Geo.origin_lon)
	Solar.setup()
	Solar.use(Solar.body("earth"))
	Solar.set_jd(Solar.EPOCH + 0.3)
	var o := Orbit.new()
	o.set_local(28.5, -80.0, 185000.0, Vector3(9900.0, 0, 0))
	var q := o.copy()
	o.step(9000.0, Vector3.ZERO, 1.0)
	q.coast(9000.0)
	check("重力だけの飛行は、刻んで求めても一度に求めても同じ", absf(o.x - q.x) + absf(o.y - q.y) + absf(o.z - q.z) < 2.0, "%.4f m" % absf(o.x - q.x))
	Geo.origin_lat = 28.6083
	Geo.origin_lon = -80.6041
	var m := RocketBuilder.build("saturn5")
	var a := _rocket_at(m[1])
	a.set_visual(m[0])
	a.place_on_pad(Vector3.ZERO, 12.0)
	var say := []
	var fly := func(r: Rocket, id: String, down: bool) -> bool:
		var ok := [false]
		var p := TripPilot.go(r, Solar.body(id), down)
		p.done.connect(func(k, t):
			ok[0] = k
			say.append(t))
		r.autopilot = p
		for i in 60 * 1800:
			if r.autopilot == null:
				break
			r.step(1.0 / 60.0)
			var at := r.global_position
			if not r.in_space and Vector2(at.x, at.z).length() > 4000.0:
				r.geo_rebase(Geo.rebase(at))
		return ok[0]
	var ok: bool = fly.call(a, "moon", false)
	var e := a.orbit.elements()
	check("サターンVが、発射台から月の軌道まで自動で行く", ok and Solar.main.id == "moon" and float(e.peri) > 50000.0 and float(e.apo) < 2.0e6, "%s 残り %.0f m/s %s" % [Solar.main.name, TripPilot.have(a), str(say)])
	fly.call(a, "jupiter", false)
	check("燃料が足りない行き先は、出発せずに知らせる", Solar.main.id == "moon" and String(say[-1]).begins_with("燃料が足りません"), str(say[-1]))
	ok = fly.call(a, "earth", true)
	check("月から地球へ帰り、着水する", ok and a.splashed and not a.wrecked and a.rs.stages[a.stage].capsule and RocketPilot.new()._is_sea(Vector2(Geo.origin_lat, Geo.origin_lon)), "%s %.1f, %.1f" % [str(say[-1]), Geo.origin_lat, Geo.origin_lon])
	a.free()
	m = RocketBuilder.build("saturn5")
	(m[1] as AircraftSpec).rocket.endless = true
	a = _rocket_at(m[1])
	a.set_visual(m[0])
	while a.stage < 2:
		a._drop(false)
	a.place_in_orbit(28.5, -60.0, 190000.0, 90.0)
	for id in ["mars", "jupiter", "itokawa"]:
		var t0 := Solar.t
		ok = fly.call(a, id, false)
		e = a.orbit.elements()
		check("燃料が減らない機体で%sの軌道に着く" % Solar.body(id).name, ok and Solar.main.id == id and float(e.ecc) < 0.1 and float(e.peri) > 0.0, "%.1f 日 %s" % [(Solar.t - t0) / 86400.0, str(say[-1])])
	a.free()
	Solar.use(Solar.body("earth"))
	Geo.origin_lat = was.x
	Geo.origin_lon = was.y


## 太陽系: 天体の場所と向き、重力の中心の替わり方、月面への着陸と離陸、天体の間の自動の旅
func test_solar() -> void:
	Solar.use(Solar.body("earth"))
	# 空の太陽・月 (Astro) と同じ所にあるか
	Solar.set_jd(2461401.5)
	Solar.refresh(Solar.by.moon)
	Solar.refresh(Solar.by.mars)
	var e: Solar.Body = Solar.by.earth
	var m: Solar.Body = Solar.by.moon
	var d := Vector3(m.x - e.x, m.y - e.y, m.z - e.z)
	var s := Vector3(-e.x, -e.y, -e.z)
	var ast := Astro.moon_ecliptic(Solar.jd())
	var want := (Astro.precession(Solar.jd()).transposed() * Astro.ecliptic(ast.x, ast.y))
	check("月の向きが、空の月と合う", rad_to_deg(d.normalized().angle_to(want)) < 0.6 and absf(d.length() / 1000.0 - 384400.0) < 23000.0, "%.2f° %.0f km" % [rad_to_deg(d.normalized().angle_to(want)), d.length() / 1000.0])
	var sun := Astro.precession(Solar.jd()).transposed() * Astro.ecliptic(Astro.sun_longitude(Solar.jd()), 0.0)
	check("太陽の向きが、空の太陽と合う", rad_to_deg(s.normalized().angle_to(sun)) < 0.1, "%.3f°" % rad_to_deg(s.normalized().angle_to(sun)))
	for id in ["io", "titan", "triton", "charon"]:
		var b := Solar.body(id)
		Solar.refresh(b)
		var q := Solar.from_j2000(b, b.up.x - b.x, b.up.y - b.y, b.up.z - b.z)
		var lon := wrapf(atan2(q[1], q[0]) - Solar.spin_angle(b), -PI, PI)
		check("%sは親に同じ面を向ける" % b.name, absf(lon) < 0.12, "%.3f" % lon)
	# 中心を替えても、星から見た位置と速度は変わらない
	var o := Orbit.new()
	o.ang = Solar.spin_angle(e)
	o.set_local(10.0, 20.0, 3.4e8, Vector3(500, 200, -300))
	var p := Solar.ship(o)
	Solar.switch_to(o, m)
	var p2 := Solar.ship(o)
	check("中心を月に替えても、場所は同じ", absf(p[0] - p2[0]) + absf(p[1] - p2[1]) + absf(p[2] - p2[2]) < 2.0, "%.3f m" % absf(p[0] - p2[0]))
	Solar.switch_to(o, e)
	check("戻すと元の速さ", (o.ground_velocity() - Vector3(500, 200, -300)).length() < 0.05, str(o.ground_velocity()))
	# 地形
	var t := BodyTerrain.new()
	root.add_child(t)
	Solar.use(m)
	t.ensure(m)
	check("月のコペルニクスは周りより低い", t.height(9.6, -20.0) < t.height(9.6, -23.0) - 1000.0, "%.0f %.0f" % [t.height(9.6, -20.0), t.height(9.6, -23.0)])
	# ふつうのロケットで月面に立ち、重力で落ちて止まる
	var r := RocketBuilder.build("saturn5")
	var a := Rocket.new(r[1])
	a.terrain = FlatSea.new()
	root.add_child(a)
	a.set_physics_process(false)
	a.set_visual(r[0])
	a.ground = t
	while a.stage < a.rs.stages.size() - 2:
		a._drop(false)
	a._shed_extras(true)
	var h := t.height(0.7, 23.4)
	a.place_on_body(0.7, 23.4, h + a.now().z1 - a._cg + 2.0)
	var pose := a.global_basis
	var pad := Rocket.new(r[1])
	root.add_child(pad)
	pad.place_on_pad(Vector3.ZERO, 0.0)
	check("月面に立つ向きは、発射台と同じ (裏返しにならない)", pose.determinant() > 0.0 and pose.is_equal_approx(pad.global_basis), str(pose))
	pad.free()
	_fly_rocket(a, 12.0, func(): return false)
	check("月面に立つ", a.landed() and not a.wrecked and absf(a.height_now - h - a.now().z1 + a._cg) < 1.5 and a.linear_velocity.length() < 0.05, "%.2f m %.3f m/s" % [a.height_now - h, a.linear_velocity.length()])
	a.autopilot = RocketPilot.launch(a)
	_fly_rocket(a, 1500.0, func(): return a.autopilot == null)
	var el := a.orbit.elements()
	check("月から軌道に乗る", el.peri > 30000.0 and el.apo < 900000.0, "%.0f〜%.0f km" % [el.peri / 1000.0, el.apo / 1000.0])
	a.free()
	# 重力場機関で、月から火星へ行き、木星と太陽の中へ
	r = RocketBuilder.build("cruiser")
	var g := GravityShip.new(r[1])
	g.terrain = FlatSea.new()
	root.add_child(g)
	g.set_physics_process(false)
	g.set_visual(r[0])
	g.ground = t
	g.place_on_body(0.7, 23.4, h + 40.0)
	_fly_rocket(g, 5.0, func(): return false)
	check("月の上で浮いて止まる", g.linear_velocity.length() < 0.2 and g.height_now - h > 30.0, "%.2f" % g.linear_velocity.length())
	for id in ["mars", "jupiter", "io", "sun", "itokawa", "earth"]:
		var b := Solar.body(id)
		var t0 := g.elapsed
		g.autopilot = GravityPilot.travel(g, b) if id != "earth" else GravityPilot.fly(g, "home", Vector2(34.0, 140.0))
		var ph := [g.autopilot]
		_fly_rocket(g, 4000.0, func(): return g.autopilot == null or id == "earth" and Solar.main.id == "earth" and not g.inner)
		var far := Solar.dist(b, Solar.ship(g.orbit)) - b.r
		check("%sに着く" % b.name, Solar.main == b and far < maxf(b.r * 3.0, 3.0e9 if id == "sun" else 5.0e7) and far > 0.0 and not g.wrecked, "%s のそば %.0f km %.0f 秒 %s" % [Solar.main.name, far / 1000.0, g.elapsed - t0, ph[0].status()])
	g.free()
	t.free()
	Solar.use(e)


## 時間の早送り中の船 (ShipCruise) が、ふだんの物理と同じ速さ・同じ回り方をする
func test_warp_ship() -> void:
	var w := make_world(0)
	var ship: Ship = w[2]
	ship.throttle_cmd = 0.8
	await steps(120 * 40)
	var v0 := ship.linear_velocity.length()
	ship.rudder_cmd = 0.5
	await steps(120 * 20)
	var r0 := -ship.angular_velocity.y
	var v1 := ship.linear_velocity.length()
	ship.rudder_cmd = 0.0
	var c := ShipCruise.new()
	c.begin(ship)
	var y0 := ship.global_position.y
	for i in 100:
		c.advance(0.4)
		c.place(1.0 / 60.0, 0.0)
	var va := ship.linear_velocity.length()
	ship.rudder_cmd = 0.5
	var t0 := Time.get_ticks_usec()
	for i in 50:
		c.advance(0.4)
		c.place(1.0 / 60.0, 0.0)
	var us := (Time.get_ticks_usec() - t0) / 20.0
	var ra := -ship.angular_velocity.y
	var vb := ship.linear_velocity.length()
	check("早送り: 直進の速さが同じ", absf(va / v0 - 1.0) < 0.05, "%.2f → %.2f m/s" % [v0, va])
	check("早送り: 旋回の速さが同じ", absf(ra / r0 - 1.0) < 0.12 and absf(vb / v1 - 1.0) < 0.1, "%.4f → %.4f rad/s, %.2f → %.2f m/s、1 秒分 %.0f µs" % [r0, ra, v1, vb, us])
	var y1 := ship.global_position.y
	c.end()
	await steps(240)
	check("早送り: 戻しても跳ねない", not ship.freeze and absf(ship.global_position.y - y1) < 0.15 and absf(ship.linear_velocity.length() / vb - 1.0) < 0.1,
		"高さ %.2f → %.2f → %.2f、%.2f m/s" % [y0, y1, ship.global_position.y, ship.linear_velocity.length()])
	w[0].queue_free()
	await process_frame


## 時間の早送り中の飛行機 (PlaneCruise): 自動操縦で飛び、同じころに同じ所へ降りる
func test_warp_plane() -> void:
	for t: String in ["light", "airliner"]:
		var took := []
		var info := ""
		for fast in [false, true]:
			var r := AircraftBuilder.build(t)
			r[0].free()
			var a := WindyPlane.new(r[1])
			a.terrain = FlatLand.new()
			root.add_child(a)
			a.set_physics_process(false)
			a.place_in_air(Vector3(0, 1500, 0), Vector3.FORWARD, a.spec.vmax * 0.7)
			var p := PlanePilot.new()
			p.runways = [_runway_at(-6000, -70000, 2.6, 2500)]
			var ll := Geo.to_latlon(Vector3(-6000, 0, -70000))
			p.lat = ll.x
			p.lon = ll.y
			var done: Array = []
			p.finished.connect(func(ok): done.append(ok))
			p.begin(a)
			var c := PlaneCruise.new()
			var time := 0.0
			var by := 0.0
			var us := 0
			while done.is_empty() and time < 3000.0:
				var go: bool = fast and a.agl > 250.0 and p.phase in [PlanePilot.Phase.CLIMB, PlanePilot.Phase.CRUISE, PlanePilot.Phase.DESCENT]
				var h := 0.5 if go else 1.0 / 60.0
				if go and c.plane == null:
					c.begin(a)
				elif not go and c.plane:
					c.end()
				p.step(a, h)
				if go:
					var t0 := Time.get_ticks_usec()
					c.advance(h, true)
					us += Time.get_ticks_usec() - t0
					by += h
				else:
					a.step(h)
				time += h
			took.append(time if done == [true] else INF)
			if fast:
				info = "うち早送り %.0f 秒 (1 秒分 %.0f µs)、やり直し %d 回" % [by, us / maxf(by, 1.0), p.tries]
			a.queue_free()
		check("早送り: %s が自動操縦で同じころに着く" % t, took[0] < INF and took[1] < INF and absf(took[1] / took[0] - 1.0) < 0.08, "%s 秒、%s" % [took, info])
	await process_frame


## アプリ本体と、そこから使う全部のスクリプトが読める (1 つでも書き方の誤りがあると、アプリが始まらない)
func test_main_compiles() -> void:
	var s := load("res://sim/main.gd") as GDScript
	check("アプリ本体のスクリプトが読める", s != null and s.can_instantiate())


## 国際宇宙ステーション: 軌道要素から本当の位置に置く・近くでは宇宙船と同じ動き・回っていても入港できる
func test_iss() -> void:
	var tle := "\n".join(Iss.TLE)
	Iss.el = Iss.parse(JSON.stringify({"line1": Iss.TLE[0], "line2": Iss.TLE[1]}))
	check("ISS の軌道要素を読む", not Iss.el.is_empty() and Iss.el == Iss.parse(tle) and absf(Iss.el.jd - 2461404.13540893) < 1.0e-6 and Iss.parse("<html>") == {}, str(Iss.el))
	# くわしい式 (SGP4) の答え [km]
	var worst := 0.0
	for q: Array in [[0.0, 4121.2966, 5408.5967, -0.0057], [0.03, -4747.8275, -4719.4337, 1134.5499], [1.0, -4333.7840, -5215.2040, -379.0576], [5.0, -4956.6332, -4267.7422, -1832.5992]]:
		var jd: float = Iss.el.jd + q[0]
		var o := Iss.at(jd, Iss.spin(jd))
		worst = maxf(worst, Vector3(o.x / 1000.0 - q[1], o.y / 1000.0 - q[2], o.z / 1000.0 - q[3]).length())
	check("ISS の位置が、くわしい計算とほぼ同じ", worst < 25.0, "ずれ %.1f km まで" % worst)
	var w := Iss.wait_for_sun(Iss.el.jd)
	check("ISS に日が当たるまでの待ち時間は 1 周以内", w >= 0.0 and w < 5400.0, "%.0f 秒" % w)
	Solar.use(Solar.body("earth"))
	Solar.set_jd(Iss.el.jd + 1.0)
	var m := _gun_ship_model()
	var c := Flight.cfg_from(SpaceSimPack.to_plane({"hull": {"hasModel": true, "scale": 1.0, "dims": {"x": 16, "y": 33, "z": 160}}, "mass": 1.0e6, "inertiaFactor": 1.0,
		"mains": [{"position": {"x": 0, "y": 0, "z": 80}, "thrust": 1.0e7, "diameter": 5}], "gyro": {"torque": 1.0e8},
		"rcs": {"thrust": 5.0e5, "pods": [{"position": {"x": 8, "y": 0, "z": -60}, "normal": {"x": 1, "y": 0, "z": 0}}, {"position": {"x": -8, "y": 0, "z": 60}, "normal": {"x": -1, "y": 0, "z": 0}}]}}))
	var r := Rocket.new(RocketBuilder.from_model(AircraftAnalyzer.from_model(m)._tris, "ISS へ行く艦", c))
	root.add_child(r)
	r.set_physics_process(false)
	r.set_visual(m)
	r.place_in_orbit(20.0, 140.0, 400000.0)
	var s := Iss.new()
	s.offline = true
	root.add_child(s)
	s.set_physics_process(false)
	s.reset(r)
	r.orbit = s.orbit.copy()
	r._from_orbit()
	s.reset(r)
	check("ISS の高さと傾き", s.orbit.alt() > 4.0e5 and s.orbit.alt() < 4.4e5 and absf(s.orbit.elements().inc - 51.63) < 0.1 and absf(s.orbit.lat()) < 51.8, "%.0f km" % (s.orbit.alt() / 1000.0))
	var d := SpaceDock.new()
	root.add_child(d)
	d.set_physics_process(false)
	d.iss = s
	d.setup(r)
	var log := []
	d.message.connect(func(t): log.append(t))
	var run := func(t: float, stop: Callable) -> float:
		var k := 0.0
		while k < t and not stop.call():
			r.step(1.0 / 60.0)
			s.follow(r)
			d._physics_process(1.0 / 60.0)
			k += 1.0 / 60.0
		return k
	var t0 := Time.get_ticks_msec()
	d.place(Iss.PORT, false)
	print("ISS の港の用意 %d ms" % (Time.get_ticks_msec() - t0))
	check("船首が ISS の接舷口を向く", (-r.global_basis.z).dot(d.to_world() * Vector3.BACK) > 0.999)
	d.start_auto()
	var t: float = run.call(900.0, func(): return d.phase in [SpaceDock.Phase.DOCKED, SpaceDock.Phase.FREE])
	check("回っている ISS に自動で入港する", d.phase == SpaceDock.Phase.DOCKED, "%.0f 秒 残り %.2f m %s" % [t, d.distance(), str(log)])
	run.call(120.0, func(): return false)
	var bow := Transform3D(d.to_world().inverse() * r.global_basis, d.at) * (r.rs.hull.get_center() + Vector3.FORWARD * r.rs.hull.size.z * 0.5 - Vector3(0, 0, r._cg) - r._cxy)
	check("入港中は ISS と一緒に回り、船首が接舷口にある", d.phase == SpaceDock.Phase.DOCKED and bow.distance_to(Vector3(0, -0.1, -21.0)) < 0.1, str(bow))
	d.leave_port()
	run.call(20.0, func(): return false)
	check("ISS から出港して離れる", d.phase == SpaceDock.Phase.FREE and d.distance() > 5.0, "%.1f m" % d.distance())
	# 港から外しても、近くにいればまた港になる
	d.on = false
	d.port = {}
	run.call(0.1, func(): return false)
	check("ISS に近づくと、港として選ばれる", d.on and d.at_iss())
	for n: Node in [d, s, r]:
		n.queue_free()
	await process_frame
