extends SceneTree
# 大きなモデルを読むときのメモリ (使い方: godot --script tests/mem_probe.gd -- <モデル> [三角形の上限])
func _rss() -> String:
	return "mem %d MB peak %d MB" % [OS.get_static_memory_usage() >> 20, OS.get_static_memory_peak_usage() >> 20]
func _init() -> void:
	var p: String = OS.get_cmdline_user_args()[0]
	if OS.get_cmdline_user_args().size() > 1:
		ColladaLoader.max_triangles = int(OS.get_cmdline_user_args()[1])
	var t := Time.get_ticks_msec()
	print("start ", _rss())
	var m := ModelLoader.load_model(p)
	print("loaded ", Time.get_ticks_msec() - t, " ms ", _rss(), " ", ModelLoader.last_error, " ", ModelLoader.last_info)
	root.add_child(m)
	ModelLoader.add_auto_normal_maps(m, 512)
	print("normals ", Time.get_ticks_msec() - t, " ms ", _rss())
	var a := HullAnalyzer.from_model(m)
	print("hull ", Time.get_ticks_msec() - t, " ms ", _rss())
	quit()
