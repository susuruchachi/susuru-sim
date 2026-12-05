extends SceneTree
## 1 フレームの時間を測る (画面あり): godot --path . --resolution 2360x1640 --fixed-fps 60 -s tools/bench_frame.gd -- --q=1 --sea=3 [--mobile]
## --mobile でスマホ・Web と同じ設定 (物理 60 回/秒、3D の解像度を下げる)。結果と画面写真 /tmp/bench/
func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var q := 1
	var sea := 3
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--q="): q = int(a.substr(4))
		if a.begins_with("--sea="): sea = int(a.substr(6))
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	while main.quality != q:
		main._next_quality()
	main._set_sea_state(sea)
	main.ship.throttle_cmd = 0.8
	root.get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	for i in 20:
		await process_frame
	var n := 40
	var t0 := Time.get_ticks_usec()
	for i in n:
		await process_frame
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / n
	print("RESULT q=%d window=%s scale=%.2f physics_hz=%d frame=%.1f ms (%.1f fps)" % [q, DisplayServer.window_get_size(), root.get_viewport().scaling_3d_scale, Engine.physics_ticks_per_second, ms, 1000.0 / ms])
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("/tmp/bench_shot_%s_q%d.png" % ["m" if "--mobile" in OS.get_cmdline_user_args() else "d", q])
	quit()
