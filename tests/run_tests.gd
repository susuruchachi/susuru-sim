extends SceneTree
## ヘッドレスで物理を確認するテスト。
##   godot --headless --path . -s tests/run_tests.gd
## 失敗すると終了コード 1。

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
	world.add_child(ocean)
	var ship := Ship.new()
	ship.ocean = ocean
	ship.position = Vector3(0, 1.5, 0)
	world.add_child(ship)
	return [world, ocean, ship]


func steps(n: int) -> void:
	for i in n:
		await physics_frame


func _run() -> void:
	var hz := Engine.physics_ticks_per_second

	# 1) 静かな水面: アルキメデスの釣り合い
	var w := make_world(0)
	var ship: Ship = w[2]
	await steps(hz * 25)
	var g := 9.81
	var buoy := ship.hydro.last_buoyancy.y
	var weight := ship.mass * g
	check("静水で浮力=重さ", absf(buoy - weight) / weight < 0.02, "浮力 %.0f N / 重さ %.0f N" % [buoy, weight])
	check("静水で上下に止まる", absf(ship.linear_velocity.y) < 0.02, "vy=%.4f" % ship.linear_velocity.y)
	var draft_err := ship.global_position.y + ship.design_waterline
	check("設計喫水で浮く", absf(draft_err) < 0.08, "誤差 %.3f m" % draft_err)
	check("静水で傾かない", absf(ship.info().roll_deg) < 1.0 and absf(ship.info().pitch_deg) < 1.5,
		"roll %.2f pitch %.2f" % [ship.info().roll_deg, ship.info().pitch_deg])

	# 2) 前進
	ship.throttle_cmd = 1.0
	await steps(hz * 60)
	var kn := ship.speed_knots()
	check("全速で前に進む", kn > 4.0 and kn < 30.0, "%.1f kn" % kn)
	var fwd := -ship.global_transform.basis.z
	check("進む向きが船首方向", ship.linear_velocity.normalized().dot(fwd) > 0.95)

	# 3) 舵を右に切ると右へ曲がる (方位が増える)
	var h0: float = ship.info().heading_deg
	ship.rudder_cmd = 1.0
	# 舵取機が舵を切り終わるまで約1.8秒。1周して戻らないうちに見る
	await steps(hz * 3)
	var h1: float = ship.info().heading_deg
	var dh := wrapf(h1 - h0, -180.0, 180.0)
	check("右舵で右旋回", dh > 5.0, "方位変化 %+.1f°" % dh)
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

	print("---- %d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
