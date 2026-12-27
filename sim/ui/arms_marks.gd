class_name ArmsMarks
extends Control
## 照準中の画面に重ねる印: 目標の枠 (種類・距離・耐久)、偏差をつけた狙う点、砲塔ごとの状態。

var flight: Flight
var low := 0.0                      # その下の端
var left := 0.0                     # 左上の小さい星図の分だけ、右へ寄せる


func _init(f: Flight) -> void:
	flight = f
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _process(_dt: float) -> void:
	var a := flight.arms
	visible = is_instance_valid(a) and (a.aiming or a.practice)
	if visible:
		queue_redraw()


func _draw() -> void:
	var a := flight.arms
	var cam := get_viewport().get_camera_3d()
	if a == null or cam == null:
		return
	var f := get_theme_default_font()
	var o := a.global_position
	var center := size * 0.5
	for t in a.targets():
		var p: Vector3 = o + t.p
		var on := is_same(t, a.lock)
		if cam.is_position_behind(p):
			if on:
				_arrow(center, cam, p)
			continue
		var s := cam.unproject_position(p)
		if not Rect2(Vector2.ZERO, size).has_point(s):
			if on:
				_arrow(center, cam, p)
			continue
		var c: Color = Color(1.0, 0.7, 0.3) if t.cls == "ms" else Color(0.5, 0.85, 1.0) if t.cls == "sea" else Color(1.0, 0.45, 0.4)
		var w := 5.0 if t.cls == "ms" else 9.0
		if on:
			c = Color(1.0, 0.95, 0.4)
			w = 16.0
		_corners(s, w, c, 2.0 if on else 1.2)
		if on:
			draw_string(f, s + Vector2(w + 6.0, -2.0), "%s  %s" % [t.label, RocketHud.dist(t.p.length())], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, c)
			if t.cls != "sea":
				draw_rect(Rect2(s + Vector2(w + 6.0, 5.0), Vector2(60, 4)), Color(0, 0, 0, 0.5))
				draw_rect(Rect2(s + Vector2(w + 6.0, 5.0), Vector2(60.0 * t.hp / t.max, 4)), c)
			for m in a.rig.mounts:      # 狙う点 (いちばん大きい砲)
				if not m.laser and m.cal >= a._main_cal:
					var l := SpaceArms.lead(t.p, t.v, m.speed)
					if not l.is_empty() and not cam.is_position_behind(o + l[0] * l[1]):
						draw_arc(cam.unproject_position(o + l[0] * l[1]), 5.0, 0, TAU, 14, c, 1.5)
					break
	if a.aiming:
		draw_line(center - Vector2(14, 0), center - Vector2(5, 0), Color(1, 1, 1, 0.7), 1.5)
		draw_line(center + Vector2(14, 0), center + Vector2(5, 0), Color(1, 1, 1, 0.7), 1.5)
		draw_line(center + Vector2(0, 14), center + Vector2(0, 5), Color(1, 1, 1, 0.7), 1.5)
		_guns(a, f)
	if a.practice:
		var n := a.foes.filter(func(x): return x.hp > 0.0 and x.cls != "ms").size()
		var at := Vector2(maxf(16.0, left), maxf(84.0 + UiScale.top, low))
		draw_string(f, at, "第 %d 波  残り %d   船体 %d%%" % [a.wave, n, ceili(100.0 * a.hp / a.hp_max)], HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1.0, 0.85, 0.7))


func _corners(s: Vector2, w: float, c: Color, th: float) -> void:
	for x: float in [-1.0, 1.0]:
		for y: float in [-1.0, 1.0]:
			var q := s + Vector2(x, y) * w
			draw_line(q, q - Vector2(x * w * 0.5, 0), c, th)
			draw_line(q, q - Vector2(0, y * w * 0.5), c, th)


## 画面の外にいる目標の方向
func _arrow(o: Vector2, cam: Camera3D, p: Vector3) -> void:
	var v := cam.global_transform.affine_inverse() * p
	var d := Vector2(v.x, -v.y).normalized()
	var s := o + d * minf(size.x, size.y) * 0.36
	draw_colored_polygon(PackedVector2Array([s + d * 14.0, s + d.orthogonal() * 7.0, s - d.orthogonal() * 7.0]), Color(1.0, 0.95, 0.4))


## 砲塔ごとの四角 (色 = 状態、下の棒 = 装填)
func _guns(a: SpaceArms, f: Font) -> void:
	var n := a.rig.mounts.size()
	var per := maxi(int(size.x * 0.2 / 20.0), 8)
	for i in mini(n, per * 3):
		var m := a.rig.mounts[i]
		var p := Vector2(maxf(16.0, left) + (i % per) * 20.0, 96.0 + UiScale.top + (i / per) * 26.0)
		var c: Color = SpaceArms.COLORS[m.state]
		draw_rect(Rect2(p, Vector2(17, 17)), Color(0, 0, 0, 0.45))
		draw_rect(Rect2(p, Vector2(17, 17)), c, false, 1.5)
		draw_string(f, p + Vector2(0, 13), str(i + 1), HORIZONTAL_ALIGNMENT_CENTER, 17, 10, c)
		var load := 0.0
		for x: float in m.load:
			load = maxf(load, x)
		draw_rect(Rect2(p + Vector2(0, 19), Vector2(17.0 * (1.0 - load / m.reload_s), 3)), c)
