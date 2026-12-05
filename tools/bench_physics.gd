extends SceneTree
## 物理の重さを測る: godot --headless --fixed-fps 120 --path . -s tools/bench_physics.gd
## 船1隻、海況ごとに 水の力の計算 1 回の時間と、素直な計算 (compute_reference) との差を表示する。

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("hull tris: ", Ship.new().hull_tris.size() / 3)
	for sea in [0, 2, 3, 4]:
		var world := Node3D.new()
		root.add_child(world)
		var ocean := Ocean.new()
		ocean.set_sea_state(sea)
		world.add_child(ocean)
		var ship := Ship.new()
		ship.ocean = ocean
		world.add_child(ship)
		ship.throttle_cmd = 0.8
		for i in 240:
			await physics_frame
		var n := 300
		var t_new := 0
		var t_ref := 0
		var err_f := 0.0
		var err_t := 0.0
		var h := ship.hydro
		for i in n:
			await physics_frame
			# ship の _physics_process で compute は済んでいる (warm start の状態)
			var f := h.last_force
			var tq := h.last_torque
			var t0 := Time.get_ticks_usec()
			h.compute_reference(ship, ocean, Vector3.ZERO, 0.0)
			t_ref += Time.get_ticks_usec() - t0
			var fr := h.last_force
			var tr := h.last_torque
			t0 = Time.get_ticks_usec()
			ship._apply_water_forces()  # 同じ状態でもう一度 (warm start)
			t_new += Time.get_ticks_usec() - t0
			h.compute(ship, ocean, Vector3.ZERO, 0.0)
			err_f = maxf(err_f, (h.last_force - fr).length() / (ship.mass * 9.81))
			err_t = maxf(err_t, (h.last_torque - tr).length() / (ship.mass * 9.81 * ship.hull_length))
		var herr := 0.0
		for i in h._pv.size():
			if h._need[i] == 1:
				herr = maxf(herr, absf(h._eta[i] - ocean.height_at(h._wp[i].x, h._wp[i].z)))
		print("  水面の高さの差 (height_at と) 最大 %.2f mm" % (herr * 1000.0))
		print("sea %d: 水の力 (新) %.2f ms / 素直な計算 %.2f ms  差: 力 %.4f%% 重さ比, モーメント %.4f%%" % [sea, t_new / 1000.0 / n, t_ref / 1000.0 / n, err_f * 100, err_t * 100])
		world.queue_free()
		await physics_frame
	quit()
