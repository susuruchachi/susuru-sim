class_name AircraftBuilder
extends RefCounted
## 内蔵の飛行機: 見た目 (コードで組み立てる。補助翼・昇降舵・方向舵・フラップ・脚・プロペラは別の部品) と、実機の数字。
## 座標は胴体の真ん中が原点、機首 = -Z。

const TYPES := {
	"light": "軽飛行機 (セスナ 172 級)",
	"zero": "零戦 (二一型)",
	"airliner": "ジェット旅客機 (737-800 級)",
	"heli": "ヘリコプター (2.4 トン級)",
	"light_float": "水上機 (セスナ 172 級・フロート付き)",
	"rufe": "二式水上戦闘機",
	"us2": "飛行艇 (US-2 級・水陸両用)",
	"emily": "二式大型飛行艇",
}


## 水に浮ける機体か
static func floats(type: String) -> bool:
	return type in ["light_float", "rufe", "us2", "emily"]


## [見た目 (部品つき), AircraftSpec]
static func build(type: String) -> Array:
	match type:
		"zero": return _zero()
		"airliner": return _airliner()
		"heli": return _heli()
		"light_float": return _light(true)
		"rufe": return _zero(true)
		"us2": return _flying_boat(true)
		"emily": return _flying_boat(false)
	return _light()


static func _surface(kind: String, root: Vector3, half: float, c0: float, c1: float, sweep: float, dih: float) -> AircraftSpec.Surface:
	var s := AircraftSpec.Surface.new()
	s.kind = kind
	s.root = root
	s.half = half
	s.c0 = c0
	s.c1 = c1
	s.sweep = sweep
	s.dihedral = deg_to_rad(dih)
	s.cl_max = 1.2
	return s


static func _wheels(s: AircraftSpec, main: Vector3, third: Vector3, cg_z: float) -> void:
	var ft := absf(main.z - cg_z) / absf(main.z - third.z)
	for k in 3:
		var w := AircraftSpec.Wheel.new()
		w.pos = third if k == 2 else Vector3(main.x * (1.0 if k == 0 else -1.0), main.y, main.z)
		w.pos.y -= s.gear_sink
		w.share = ft if k == 2 else (1.0 - ft) * 0.5
		w.steer = k == 2
		w.brake = k != 2
		s.wheels.append(w)


static func _floater(s: AircraftSpec, p: Vector3, bow: float, aft: float, beam: float, depth: float, rise: float, rudder := true) -> AircraftSpec.Floater:
	var f := AircraftSpec.Floater.new()
	f.pos = p
	f.bow = bow
	f.aft = aft
	f.beam = beam
	f.depth = depth
	f.rise = rise
	f.step = 0.07 * beam
	f.rudder = rudder
	s.floats.append(f)
	return f


static func _engine(s: AircraftSpec, p: Vector3, r: float) -> void:
	var e := AircraftSpec.Motor.new()
	e.pos = p
	e.prop_r = r
	s.engines.append(e)


static func _finish(s: AircraftSpec, cg: Vector3, vis: Node3D) -> Array:
	s.shift(-cg)
	s.model_transform = Transform3D(Basis.IDENTITY, -cg)
	s.finish()
	vis.transform = s.model_transform
	return [vis, s]


static func _hull(s: AircraftSpec, nose: float, tail: float, belly: float, wing: AircraftSpec.Surface, fin_top: Vector3) -> void:
	var ty := wing.root.y + tan(wing.dihedral) * wing.half
	var tz := wing.root.z + wing.sweep
	s.hull = PackedVector3Array([Vector3(0, 0, nose), Vector3(0, 0.1, tail), Vector3(0, belly, nose * 0.5), Vector3(0, belly, 0.1 * s.length),
		Vector3(wing.half, ty, tz), Vector3(-wing.half, ty, tz), fin_top])


# ---------------------------------------------------------------- 機体

static func _light(sea := false) -> Array:
	var s := AircraftSpec.new()
	s.name = TYPES["light"]
	s.mass = 1050.0
	s.length = 8.28
	s.span = 11.0
	s.height = 2.72
	s.body_width = 1.1
	s.body_height = 1.45
	s.power_kind = AircraftSpec.Power.PROP
	s.vmax = 64.0          # 126 ノット
	s.inertia = Vector3(1825.0, 2667.0, 1285.0)   # セスナ 172 の公表値
	s.cd_body = 0.34
	s.flap_cl = 0.75
	s.gear_sink = 0.12
	var w := _surface("wing", Vector3(0, 0.72, -0.55), 5.5, 1.63, 1.2, 0.0, 1.7)
	w.alpha0 = deg_to_rad(-2.5)
	w.cl_max = 1.6
	w.twist = deg_to_rad(3.0)
	var t := _surface("tail", Vector3(0, 0.05, 3.55), 1.7, 1.05, 0.72, 0.12, 0.0)
	var f := _surface("fin", Vector3(0, 0.35, 3.2), 1.5, 1.25, 0.65, 0.75, 0.0)
	s.surfaces = [w, t, f]
	var cg := Vector3(0, -0.05, -0.48)
	_engine(s, Vector3(0, 0.0, -3.05), 0.95)
	if sea:
		s.name = TYPES["light_float"]
		s.mass = 1160.0
		s.vmax = 56.0
		s.cd_body = 0.52
		s.inertia = Vector3(2500.0, 3500.0, 1900.0)
		cg.y = -0.3
		for x in [1.15, -1.15]:
			_floater(s, Vector3(x, -1.95, -0.22), 3.15, 2.55, 0.74, 0.66, 0.42)
	else:
		_wheels(s, Vector3(1.27, -1.25, 0.05), Vector3(0, -1.25, -1.62), cg.z)
	s.pilot = Vector3(-0.27, 0.42, -0.75)
	_hull(s, -3.1, 4.4, -0.72, w, Vector3(0, 1.75, 4.2))
	var white := Color(0.88, 0.89, 0.9)
	var blue := Color(0.1, 0.22, 0.5)
	var v := Node3D.new()
	v.name = "LightPlane"
	_part(v, "body", func(st):
		_loft(st, [[-3.0, 0.28, 0.32, -0.02], [-2.7, 0.46, 0.45, -0.03], [-1.75, 0.54, 0.5, -0.05], [-1.25, 0.56, 0.62, 0.03], [-0.7, 0.56, 0.72, 0.1], [0.75, 0.55, 0.7, 0.1], [1.7, 0.36, 0.44, 0.14], [3.6, 0.13, 0.2, 0.2], [4.3, 0.03, 0.1, 0.24]], white, blue, 0.35)
		_loft(st, [[-1.72, 0.3, 0.05, 0.45], [-1.2, 0.5, 0.18, 0.55], [-0.75, 0.53, 0.14, 0.66]], Color(0.1, 0.14, 0.17), Color(0.1, 0.14, 0.17), 0.0))
	for sx in [-1.0, 1.0]:
		_part(v, "window", func(st): _slab(st, Vector3(sx * 0.562, 0.42, -0.45), Vector3(0.02, 0.4, 0.95), Color(0.08, 0.11, 0.14)); _slab(st, Vector3(sx * 0.535, 0.42, 0.42), Vector3(0.02, 0.34, 0.55), Color(0.08, 0.11, 0.14)))
		_part(v, "wing_strut", func(st): _rod(st, Vector3(sx * 0.52, -0.55, -0.5), Vector3(sx * 2.7, 0.76, -0.6), 0.035, white))
		if sea:
			_part(v, "pontoon", func(st):
				PlaneFloats.draw(st, s.floats[0 if sx > 0 else 1], white, Color(0.62, 0.64, 0.66))
				for z in [-1.7, 0.35]:
					_rod(st, Vector3(sx * 0.48, -0.55, z), Vector3(sx * 1.15, -1.3, z), 0.045, white)
				_rod(st, Vector3(sx * 0.48, -0.55, -1.7), Vector3(sx * 1.15, -1.3, 0.35), 0.03, white)
				if sx > 0:
					for z in [-1.7, 0.35]:
						_rod(st, Vector3(-1.0, -1.45, z), Vector3(1.0, -1.45, z), 0.04, white))
			continue
		_part(v, "gear_fixed_%s" % ("R" if sx > 0 else "L"), func(st):
			_rod(st, Vector3(sx * 0.5, -0.62, 0.0), Vector3(sx * 1.25, -1.05, 0.05), 0.04, white)
			_wheel(st, Vector3(sx * 1.27, -1.05, 0.05), 0.2, 0.13)
			_loft(st, [[-0.28, 0.03, 0.03, -1.0], [-0.1, 0.1, 0.13, -0.98], [0.15, 0.09, 0.12, -0.98], [0.5, 0.01, 0.02, -0.98]], white, white, 0.0, sx * 1.27))
	if not sea:
		_part(v, "gear_nose", func(st): _rod(st, Vector3(0, -0.45, -1.75), Vector3(0, -1.0, -1.62), 0.04, white); _wheel(st, Vector3(0, -1.07, -1.62), 0.18, 0.12))
	_wing_parts(v, w, white, blue, 0.12, 0.55)
	_tail_parts(v, t, f, white, blue)
	_prop(v, Vector3(0, -0.02, -3.08), 0.95, 2, white)
	return _finish(s, cg, v)


static func _zero(sea := false) -> Array:
	var s := AircraftSpec.new()
	s.name = TYPES["zero"]
	s.mass = 2410.0
	s.length = 9.06
	s.span = 12.0
	s.height = 3.05
	s.body_width = 1.1
	s.body_height = 1.3
	s.power_kind = AircraftSpec.Power.PROP
	s.vmax = 128.0         # 海面で約 250 ノット
	s.inertia = Vector3(6400.0, 9800.0, 4300.0)
	s.cd_body = 0.29
	s.retract = true
	s.flap_cl = 0.65
	s.flap_ratio = 0.45
	s.gear_sink = 0.16
	s.tail_dragger = true
	var w := _surface("wing", Vector3(0, -0.42, -1.25), 6.0, 2.5, 1.2, 0.05, 5.7)
	w.alpha0 = deg_to_rad(-2.0)
	w.cl_max = 1.55
	w.twist = deg_to_rad(2.5)
	var t := _surface("tail", Vector3(0, 0.2, 3.35), 2.25, 1.25, 0.65, 0.15, 0.0)
	var f := _surface("fin", Vector3(0, 0.45, 3.45), 1.35, 1.5, 0.7, 0.4, 0.0)
	s.surfaces = [w, t, f]
	var cg := Vector3(0, -0.1, -1.2)
	_engine(s, Vector3(0, 0, -4.2), 1.45)
	if sea:
		# 二式水戦: 真ん中の大きいフロート 1 本と、翼の下の補助フロート
		s.name = TYPES["rufe"]
		s.mass = 2460.0
		s.vmax = 116.0
		s.cd_body = 0.42
		s.retract = false
		s.tail_dragger = false
		s.inertia = Vector3(8200.0, 11800.0, 5200.0)
		cg.y = -0.35
		_floater(s, Vector3(0, -2.35, -0.95), 4.7, 3.9, 0.98, 0.92, 0.6)
		for x in [4.35, -4.35]:
			_floater(s, Vector3(x, -1.72, -0.95), 1.25, 1.05, 0.44, 0.42, 0.2, false).small = true
	else:
		_wheels(s, Vector3(1.75, -1.95, -1.85), Vector3(0, -0.85, 3.85), cg.z)
	s.pilot = Vector3(0, 0.95, -0.35)
	_hull(s, -4.3, 4.5, -0.7, w, Vector3(0, 1.75, 4.1))
	var gray := Color(0.62, 0.64, 0.58)
	var red := Color(0.65, 0.07, 0.07)
	var black := Color(0.06, 0.06, 0.07)
	var v := Node3D.new()
	v.name = "ZeroFighter"
	_part(v, "body", func(st):
		_loft(st, [[-4.15, 0.36, 0.36, 0.0], [-4.05, 0.52, 0.52, 0.0], [-3.7, 0.58, 0.58, 0.0], [-2.95, 0.58, 0.6, 0.0]], black, black, 0.0)
		_loft(st, [[-2.95, 0.55, 0.58, 0.0], [-1.8, 0.55, 0.62, 0.0], [-0.3, 0.52, 0.66, 0.05], [1.2, 0.4, 0.52, 0.12], [2.8, 0.22, 0.32, 0.2], [4.3, 0.04, 0.1, 0.28], [4.55, 0.01, 0.02, 0.3]], gray, gray, 0.0))
	_part(v, "canopy", func(st):
		_loft(st, [[-1.55, 0.2, 0.05, 0.62], [-1.1, 0.33, 0.34, 0.68], [-0.4, 0.34, 0.42, 0.7], [0.4, 0.31, 0.38, 0.67], [1.2, 0.05, 0.08, 0.62]], Color(0.12, 0.17, 0.2), Color(0.12, 0.17, 0.2), 0.0))
	for sx in [-1.0, 1.0]:
		var d := "R" if sx > 0 else "L"
		if sea:
			_part(v, "tip_float", func(st):
				PlaneFloats.draw(st, s.floats[1 if sx > 0 else 2], gray, gray)
				_slab(st, Vector3(sx * 4.35, -0.65, -0.95), Vector3(0.07, 1.35, 0.4), gray))
		else: _part(v, "gear_%s" % d, func(st):
			_rod(st, Vector3(sx * 1.75, -0.5, -1.7), Vector3(sx * 1.75, -1.65, -1.85), 0.06, gray)
			_wheel(st, Vector3(sx * 1.75, -1.65, -1.85), 0.3, 0.16)
			_slab(st, Vector3(sx * 1.87, -1.05, -1.78), Vector3(0.03, 0.95, 0.45), gray))
		_part(v, "hinomaru", func(st):
			var y := w.root.y + tan(w.dihedral) * 4.1
			for up in [1.0, -1.0]:
				_circle(st, Vector3(sx * 4.1, y + up * 0.115, w.root.z + 0.35), Basis(Vector3(cos(w.dihedral), sx * sin(w.dihedral), 0), Vector3.BACK, Vector3.UP), 0.5, red)
			_circle(st, Vector3(sx * 0.325, 0.18, 2.1), Basis(Vector3(-sx * 0.13, 0, 1.0).normalized(), Vector3.UP, Vector3.RIGHT), 0.3, red))
	if sea:
		_part(v, "main_float", func(st):
			PlaneFloats.draw(st, s.floats[0], gray, gray)
			_slab(st, Vector3(0, -1.0, -2.1), Vector3(0.16, 1.0, 0.9), gray)
			for x in [-1.0, 1.0]:
				_rod(st, Vector3(x * 0.4, -0.5, -0.1), Vector3(x * 0.1, -1.5, 0.2), 0.05, gray))
	else: _part(v, "gear_tail", func(st): _rod(st, Vector3(0, -0.05, 3.7), Vector3(0, -0.7, 3.85), 0.04, gray); _wheel(st, Vector3(0, -0.72, 3.85), 0.13, 0.08))
	_wing_parts(v, w, gray, gray, 0.125, 0.45)
	_tail_parts(v, t, f, gray, gray)
	_prop(v, Vector3(0, 0, -4.25), 1.45, 3, Color(0.45, 0.46, 0.47))
	return _finish(s, cg, v)


## 飛行艇。us2: 救難飛行艇 US-2 (ターボプロップ 4 発、T 字尾翼、車輪つき)、そうでなければ二式大艇 (車輪なし)
static func _flying_boat(us2: bool) -> Array:
	var s := AircraftSpec.new()
	s.name = TYPES["us2" if us2 else "emily"]
	s.mass = 41000.0 if us2 else 24500.0
	s.length = 33.3 if us2 else 28.1
	s.span = 33.2 if us2 else 38.0
	s.height = 9.8 if us2 else 9.15
	s.body_width = 3.2 if us2 else 3.05
	s.body_height = 4.0 if us2 else 4.3
	s.power_kind = AircraftSpec.Power.PROP
	s.vmax = 146.0 if us2 else 118.0
	s.flap_cl = 2.5 if us2 else 1.2      # US-2 は境界層制御で、とても遅く飛べる
	s.flap_ratio = 0.7 if us2 else 0.6
	s.prop_reverse = us2
	s.inertia = Vector3.ZERO          # 大きさと重さから
	s.retract = us2
	s.gear_sink = 0.25
	var hl := s.length * 0.5
	var keel := -2.15
	var ph := 1.95                        # 胴体の半分の高さ (二式大艇は背が高い)
	var up := 0.2 if us2 else 0.35
	var w := _surface("wing", Vector3(0, 2.3 if us2 else 2.15, -0.9 if us2 else -1.1), s.span * 0.5, 5.3 if us2 else 6.2, 2.85 if us2 else 2.2, 0.0 if us2 else 0.2, 1.0 if us2 else 3.0)
	w.alpha0 = deg_to_rad(-3.0)
	w.cl_max = 1.6
	w.twist = deg_to_rad(2.5)
	var t := _surface("tail", Vector3(0, 7.0, hl - 2.6), 6.2, 3.6, 2.2, 0.8, 0.0) if us2 else _surface("tail", Vector3(0, 2.3, hl - 3.4), 6.4, 3.6, 1.9, 0.5, 4.0)
	var f := _surface("fin", Vector3(0, 1.7, hl - 5.3), 5.5, 5.8, 3.7, 2.6, 0.0) if us2 else _surface("fin", Vector3(0, 1.6, hl - 4.5), 5.0, 5.0, 2.4, 1.9, 0.0)
	s.surfaces = [w, t, f]
	var cg := Vector3(0, 0.5, 0.0)
	cg.z = s.neutral_z() - 0.16 * w.mac()
	var ex := [4.6, 9.4] if us2 else [4.7, 9.6]
	for x: float in ex:
		for sx in [-1.0, 1.0]:
			_engine(s, Vector3(sx * x, w.root.y + 0.15 + tan(w.dihedral) * x, w.root.z - 3.4), 2.05 if us2 else 1.95)
	var step := cg.z + 0.035 * s.length
	var h := _floater(s, Vector3(0, keel, step), step + hl - 0.7, hl - (4.6 if us2 else 4.2) - step, s.body_width * 0.98, 3.0, 1.9)
	h.hull = true
	h.step = 0.2
	h.deadrise = deg_to_rad(23.0)
	h.after = deg_to_rad(8.0)
	var tx := 13.4 if us2 else 14.6
	var tip_y := keel + (1.35 if us2 else 1.15)
	for x in [tx, -tx]:
		_floater(s, Vector3(x, tip_y, w.root.z + 0.5), 2.3, 1.9, 0.95, 0.85, 0.4, false).small = true
	if us2:
		_wheels(s, Vector3(2.0, keel - 0.95, cg.z + 1.3), Vector3(0, keel - 0.95, -hl + 5.6), cg.z)
	s.pilot = Vector3(-0.6, 1.75 if us2 else 1.95, -hl + (4.6 if us2 else 4.4))
	_hull(s, -hl, hl, keel + 0.1, w, Vector3(0, f.root.y + f.half, hl - 1.0))
	s.hull[1].y = 1.4
	var top := Color(0.16, 0.27, 0.42) if us2 else Color(0.2, 0.26, 0.17)
	var low := Color(0.78, 0.8, 0.82) if us2 else Color(0.62, 0.65, 0.62)
	var dark := Color(0.06, 0.08, 0.1)
	var v := Node3D.new()
	v.name = "FlyingBoat"
	_part(v, "body", func(st):
		_loft(st, [[-hl, 0.05, 0.1, 0.1], [-hl + 0.6, 0.6, 0.7, 0.05], [-hl + 2.0, 1.15, 1.25, 0.1], [-hl + 4.2, 1.5, ph * 0.93, up * 0.7], [-hl + 7.0, s.body_width * 0.5, ph, up], [2.5, s.body_width * 0.5, ph, up],
			[hl - 9.0, s.body_width * 0.42, ph * 0.86, up + 0.3], [hl - 4.0, 0.75, 1.0, up + 1.05], [hl - 1.0, 0.3, 0.45, up + 1.4], [hl, 0.08, 0.12, up + 1.5]], top, low, -0.1, 0.0, 20)
		PlaneFloats.draw(st, h, low, low))
	_part(v, "window", func(st):
		_loft(st, [[-hl + 2.9, 0.5, 0.1, 1.45], [-hl + 3.6, 1.05, 0.5, 1.45], [-hl + 4.7, 1.2, 0.72, 1.42], [-hl + 5.6, 1.15, 0.6, 1.4]], dark, top, -0.2)
		for sx in [-1.0, 1.0]:
			for i in (7 if us2 else 5):
				_circle(st, Vector3(sx * (s.body_width * 0.5 + 0.015), 0.75, -4.5 + i * 1.7), Basis(Vector3.BACK, Vector3.UP, Vector3.RIGHT), 0.22, dark))
	for sx in [-1.0, 1.0]:
		var d := "R" if sx > 0 else "L"
		_part(v, "tip_float_%s" % d, func(st):
			PlaneFloats.draw(st, s.floats[1 if sx > 0 else 2], low, low)
			var wy := w.root.y + tan(w.dihedral) * tx
			for z in [-0.4, 0.9]:
				_rod(st, Vector3(sx * tx, tip_y + 0.75, w.root.z + z), Vector3(sx * tx, wy, w.root.z + z), 0.07, low)
			_rod(st, Vector3(sx * tx, tip_y + 0.75, w.root.z + 0.2), Vector3(sx * (tx - 1.8), wy, w.root.z + 0.2), 0.05, low))
		for x: float in ex:
			var ey := w.root.y + 0.15 + tan(w.dihedral) * x
			_part(v, "nacelle_%s" % d, func(st):
				if us2:
					_loft(st, [[w.root.z - 3.3, 0.36, 0.4, ey], [w.root.z - 2.8, 0.52, 0.62, ey - 0.05], [w.root.z - 1.0, 0.56, 0.68, ey - 0.08], [w.root.z + 1.6, 0.2, 0.25, ey]], top, low, -0.3, sx * x, 14)
				else:
					_loft(st, [[w.root.z - 3.2, 0.5, 0.5, ey], [w.root.z - 3.0, 0.72, 0.72, ey], [w.root.z - 1.8, 0.74, 0.74, ey], [w.root.z + 1.2, 0.3, 0.3, ey]], top, low, -0.3, sx * x, 16))
			_prop_at(v, Vector3(sx * x, ey, w.root.z - 3.4), 2.05 if us2 else 1.95, 6 if us2 else 4)
		if us2:
			_part(v, "gear_%s" % d, func(st):
				_rod(st, Vector3(sx * 1.6, -0.6, cg.z + 1.2), Vector3(sx * 2.0, keel - 0.45, cg.z + 1.3), 0.12, low)
				for o in [-0.25, 0.25]:
					_wheel(st, Vector3(sx * 2.0 + o, keel - 0.4, cg.z + 1.3), 0.55, 0.3))
		if not us2:
			_part(v, "hinomaru", func(st):
				_circle(st, Vector3(sx * (s.body_width * 0.42 - 0.02), up + 0.4, hl - 8.2), Basis(Vector3.BACK, Vector3.UP, Vector3.RIGHT), 0.75, Color(0.65, 0.07, 0.07)))
	if us2:
		_part(v, "gear_nose", func(st):
			_rod(st, Vector3(0, -0.8, -hl + 5.6), Vector3(0, keel - 0.5, -hl + 5.6), 0.1, low)
			for o in [-0.2, 0.2]:
				_wheel(st, Vector3(o, keel - 0.5, -hl + 5.6), 0.45, 0.22))
	_wing_parts(v, w, top, top, 0.14, 0.62, 1.4)
	_tail_parts(v, t, f, top, top)
	return _finish(s, cg, v)


## 真ん中に無いプロペラ
static func _prop_at(v: Node3D, p: Vector3, r: float, blades: int) -> void:
	_part(v, "propeller", func(st):
		_loft(st, [[p.z - 0.5, 0.02, 0.02, p.y], [p.z - 0.25, 0.22, 0.22, p.y], [p.z + 0.1, 0.32, 0.32, p.y]], Color(0.3, 0.31, 0.33), Color(0.3, 0.31, 0.33), 0.0, p.x)
		for k in blades:
			var b := Basis(Vector3.BACK, TAU * k / blades)
			_quad(st, [p + b * Vector3(-0.13, 0.25, 0.05), p + b * Vector3(-0.16, r * 0.75, 0.03), p + b * Vector3(0.16, r * 0.75, -0.03), p + b * Vector3(0.13, 0.25, -0.05)], Color(0.09, 0.09, 0.1))
			_quad(st, [p + b * Vector3(-0.16, r * 0.75, 0.03), p + b * Vector3(-0.11, r, 0.02), p + b * Vector3(0.11, r, -0.02), p + b * Vector3(0.16, r * 0.75, -0.03)], Color(0.09, 0.09, 0.1)))


static func _airliner() -> Array:
	var s := AircraftSpec.new()
	s.name = TYPES["airliner"]
	s.mass = 62000.0
	s.length = 39.5
	s.span = 34.3
	s.height = 12.5
	s.body_width = 3.76
	s.body_height = 4.0
	s.power_kind = AircraftSpec.Power.JET
	s.power_ratio = 0.355   # 最大離陸 78 t で 2 × 121 kN。62 t なら 0.39、低めに
	s.inertia = Vector3(3.3e6, 4.2e6, 1.35e6)
	s.cd_body = 1.35
	s.cd_gear = 2.0
	s.retract = true
	s.flap_cl = 1.75
	s.flap_ratio = 0.7
	s.gear_sink = 0.3
	var w := _surface("wing", Vector3(0, -1.2, -2.6), 17.15, 6.2, 1.45, 7.6, 6.0)
	w.alpha0 = deg_to_rad(-2.0)
	w.cl_max = 1.5
	w.twist = deg_to_rad(3.0)
	var t := _surface("tail", Vector3(0, 0.9, 15.0), 7.15, 4.2, 1.5, 3.9, 6.0)
	var f := _surface("fin", Vector3(0, 1.8, 13.2), 6.9, 6.6, 2.2, 4.6, 0.0)
	s.surfaces = [w, t, f]
	var cg := Vector3(0, -0.5, 0.0)
	for sx in [-1.0, 1.0]:
		_engine(s, Vector3(sx * 4.85, -2.0, -3.6), 0.8)
	s.margin = 0.2
	s.surfaces = [w, t, f]
	cg.z = s.neutral_z() - 0.2 * w.mac()
	_wheels(s, Vector3(2.86, -4.0, cg.z + 1.45), Vector3(0, -4.0, cg.z - 14.1), cg.z)
	s.pilot = Vector3(-0.5, 0.95, -16.7)
	_hull(s, -19.5, 19.5, -2.0, w, Vector3(0, 8.6, 18.0))
	s.hull.append(Vector3(4.85, -3.05, -3.0))
	s.hull.append(Vector3(-4.85, -3.05, -3.0))
	s.hull.append(Vector3(0, -0.6, 14.5))
	var white := Color(0.9, 0.91, 0.92)
	var gray := Color(0.6, 0.62, 0.65)
	var teal := Color(0.04, 0.3, 0.4)
	var dark := Color(0.07, 0.09, 0.11)
	var v := Node3D.new()
	v.name = "Airliner"
	_part(v, "body", func(st):
		_loft(st, [[-19.75, 0.05, 0.05, -0.55], [-19.4, 0.55, 0.5, -0.5], [-18.6, 1.05, 1.05, -0.35], [-17.3, 1.5, 1.6, -0.12], [-15.5, 1.8, 1.95, 0.0], [-13.0, 1.88, 2.0, 0.0], [8.0, 1.88, 2.0, 0.0], [12.0, 1.6, 1.65, 0.3], [16.0, 0.95, 1.0, 0.75], [19.0, 0.35, 0.4, 1.1], [19.75, 0.12, 0.15, 1.2]], white, teal, -0.45, 0.0, 20))
	for sx in [-1.0, 1.0]:
		var d := "R" if sx > 0 else "L"
		_part(v, "windows", func(st):
			for i in 46:
				if i == 22 or i == 24:
					continue
				_slab(st, Vector3(sx * 1.845, 0.5, -13.5 + i * 0.52), Vector3(0.03, 0.36, 0.25), dark)
			for i in 3:
				var x: float = [0.38, 1.0, 1.36][i]
				_quad(st, [Vector3(sx * (x - 0.34), 0.72, [-18.42, -18.0, -17.35][i]), Vector3(sx * (x + 0.2), 0.68, [-18.12, -17.45, -16.7][i]),
					Vector3(sx * (x + 0.05), 1.22, [-17.6, -17.05, -16.75][i]), Vector3(sx * (x - 0.36), 1.27, [-17.75, -17.4, -17.05][i])], dark))
		_part(v, "nacelle_%s" % d, func(st):
			_loft(st, [[-5.35, 0.88, 0.9, -2.0], [-5.1, 1.03, 1.05, -2.0], [-4.0, 1.08, 1.05, -1.98], [-2.4, 0.85, 0.85, -1.95], [-1.9, 0.72, 0.72, -1.95]], teal, teal, 0.0, sx * 4.85, 18)
			_loft(st, [[-1.9, 0.5, 0.5, -1.95], [-0.7, 0.22, 0.22, -1.95]], gray, gray, 0.0, sx * 4.85, 14)
			_circle(st, Vector3(sx * 4.85, -2.0, -5.0), Basis(Vector3.RIGHT, Vector3.UP, Vector3.BACK), 0.95, dark)
			_quad(st, [Vector3(sx * 4.85, -1.0, -4.6), Vector3(sx * 4.85, -1.0, -1.6), Vector3(sx * 4.85, -0.65, 0.6), Vector3(sx * 4.85, -0.65, -2.4)], gray))
		_part(v, "gear_%s" % d, func(st):
			_rod(st, Vector3(sx * 2.86, -1.5, cg.z + 1.3), Vector3(sx * 2.86, -3.43, cg.z + 1.45), 0.13, gray)
			for o in [-0.42, 0.42]:
				_wheel(st, Vector3(sx * 2.86 + o, -3.43, cg.z + 1.45), 0.57, 0.38))
		_part(v, "winglet", func(st):
			var y := w.root.y + tan(w.dihedral) * w.half
			var z := w.root.z + w.sweep
			_quad(st, [Vector3(sx * w.half, y, z - 0.36), Vector3(sx * w.half, y, z + 1.08), Vector3(sx * (w.half + 0.55), y + 2.4, z + 2.3), Vector3(sx * (w.half + 0.55), y + 2.4, z + 1.6)], teal))
	_part(v, "gear_nose", func(st):
		_rod(st, Vector3(0, -1.8, cg.z - 14.1), Vector3(0, -3.66, cg.z - 14.1), 0.1, gray)
		for o in [-0.2, 0.2]:
			_wheel(st, Vector3(o, -3.66, cg.z - 14.1), 0.34, 0.2))
	_wing_parts(v, w, gray, gray, 0.11, 0.7, 1.7)
	_tail_parts(v, t, f, white, teal)
	return _finish(s, cg, v)


# ---------------------------------------------------------------- 形

## 重さ・推力・ローターの直径は、前のフライトシムの内蔵ヘリと同じ
static func _heli() -> Array:
	var s := AircraftSpec.new()
	s.name = TYPES["heli"]
	s.heli = true
	s.mass = 2400.0
	s.length = 11.4
	s.span = 11.0
	s.height = 3.3
	s.body_width = 1.7
	s.body_height = 1.7
	s.vmax = 77.0          # 150 ノット
	s.gear_sink = 0.06
	s.rotor_r = 5.5
	var r := AircraftSpec.Motor.new()
	r.pos = Vector3(0, 1.75, 0)
	r.thrust = 3300.0 * AircraftSpec.G
	r.dir = Vector3.UP
	r.kind = AircraftSpec.Power.PROP
	r.prop_r = 5.5
	s.lifts = [r]
	var w := PlaneConfig._no_wing(s)
	var t := _surface("tail", Vector3(0, 0.25, 5.2), 1.05, 0.6, 0.6, 0.0, 0.0)
	var f := _surface("fin", Vector3(0, 0.3, 6.2), 1.3, 1.0, 0.6, 0.6, 0.0)
	s.surfaces = [w, t, f]
	for x in [1.1, -1.1]:
		for z in [-1.3, 1.2]:
			var q := AircraftSpec.Wheel.new()
			q.pos = Vector3(x, -1.42 - s.gear_sink, z)
			q.share = 0.25
			s.wheels.append(q)
	s.pilot = Vector3(0.4, 0.35, -1.6)
	s.hull = PackedVector3Array([Vector3(0, -0.2, -2.7), Vector3(0, -0.5, 6.9), Vector3(0, -0.9, -1.2), Vector3(0, -0.9, 1.0), Vector3(0, 1.8, 0)])
	var red := Color(0.62, 0.08, 0.07)
	var white := Color(0.88, 0.89, 0.9)
	var glass := Color(0.08, 0.12, 0.15)
	var v := Node3D.new()
	v.name = "Helicopter"
	_part(v, "body", func(st):
		_loft(st, [[-2.7, 0.1, 0.12, -0.25], [-2.45, 0.42, 0.38, -0.22], [-1.9, 0.72, 0.68, -0.08], [-1.1, 0.84, 0.84, 0.02], [0.6, 0.85, 0.86, 0.02], [1.5, 0.62, 0.62, 0.15], [2.3, 0.26, 0.28, 0.38], [6.4, 0.11, 0.13, 0.42], [6.7, 0.03, 0.05, 0.42]], white, red, 0.1)
		_loft(st, [[-0.9, 0.2, 0.1, 0.9], [-0.5, 0.42, 0.28, 1.0], [0.8, 0.42, 0.3, 1.0], [1.7, 0.15, 0.1, 0.85]], red, red, 0.0))
	_part(v, "window", func(st):
		_loft(st, [[-2.5, 0.3, 0.12, 0.0], [-2.0, 0.66, 0.36, 0.2], [-1.35, 0.8, 0.44, 0.28], [-1.2, 0.8, 0.44, 0.28]], glass, glass, 0.0))
	for sx in [-1.0, 1.0]:
		_part(v, "door_window", func(st): _slab(st, Vector3(sx * 0.845, 0.3, -0.35), Vector3(0.03, 0.55, 0.9), glass); _slab(st, Vector3(sx * 0.83, 0.3, 0.55), Vector3(0.03, 0.5, 0.6), glass))
		_part(v, "skid", func(st):
			_rod(st, Vector3(sx * 1.1, -1.38, -2.1), Vector3(sx * 1.1, -1.38, 1.7), 0.05, Color(0.2, 0.2, 0.22))
			_rod(st, Vector3(sx * 1.1, -1.38, -2.1), Vector3(sx * 1.1, -1.2, -2.4), 0.05, Color(0.2, 0.2, 0.22))
			for z in [-1.0, 0.9]:
				_rod(st, Vector3(sx * 0.5, -0.7, z), Vector3(sx * 1.1, -1.38, z), 0.04, Color(0.2, 0.2, 0.22)))
	_part(v, "stabilizer", func(st):
		for sx in [-1.0, 1.0]:
			_panel(st, t, sx, 0.0, 1.0, 0.0, 1.0, 0.1, red))
	_part(v, "fin", func(st):
		_panel(st, f, 1.0, 0.0, 1.0, 0.0, 1.0, 0.1, red)
		_rod(st, Vector3(0, 0.3, 6.2), Vector3(0, -0.45, 6.75), 0.05, red))
	_part(v, "mast", func(st): _rod(st, Vector3(0, 1.1, 0), Vector3(0, 1.72, 0), 0.07, Color(0.3, 0.3, 0.32)))
	_part(v, "rotor_main", func(st):
		_slab(st, Vector3(0, 1.75, 0), Vector3(0.5, 0.12, 0.5), Color(0.3, 0.3, 0.32))
		for k in 4:
			var b := Basis(Vector3.UP, TAU * k / 4.0)
			var p := []
			for q in [Vector3(-0.13, 0.02, -0.2), Vector3(-0.13, 0.1, -5.5), Vector3(0.15, 0.06, -5.5), Vector3(0.15, -0.02, -0.2)]:
				p.append(Vector3(0, 1.75, 0) + b * q)
			_quad(st, p, Color(0.12, 0.12, 0.13))
			p.reverse()
			_quad(st, p, Color(0.12, 0.12, 0.13)))
	_part(v, "rotor_tail", func(st):
		for k in 2:
			_slab(st, Vector3(0.24, 0.45, 6.35), Vector3(0.02, 1.7, 0.16) if k == 0 else Vector3(0.02, 0.16, 1.7), Color(0.12, 0.12, 0.13)))
	return _finish(s, Vector3(0, -0.1, 0), v)


static func _part(parent: Node3D, name: String, draw: Callable) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	draw.call(st)
	st.index()
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = st.commit()
	mi.material_override = _mat()
	parent.add_child(mi, true)


static var _m: StandardMaterial3D


static func _mat() -> StandardMaterial3D:
	if _m == null:
		_m = StandardMaterial3D.new()
		_m.vertex_color_use_as_albedo = true
		_m.vertex_color_is_srgb = true
		_m.roughness = 0.35
		_m.metallic_specular = 0.5
		_m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _m


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	for p in [a, b, c]:
		st.set_color(col)
		st.add_vertex(p)


## 外から見て時計回り (Godot の表) になるように呼ぶ
static func _quad(st: SurfaceTool, p: Array, col: Color) -> void:
	_tri(st, p[0], p[1], p[2], col)
	_tri(st, p[0], p[2], p[3], col)


## 断面 [z, 半幅, 半分の高さ, 中心の高さ] を並べた胴体。line より下 (高さの割合) は low の色
static func _loft(st: SurfaceTool, secs: Array, top: Color, low: Color, line: float, x := 0.0, n := 14) -> void:
	for i in secs.size() - 1:
		var a: Array = secs[i]
		var b: Array = secs[i + 1]
		for k in n:
			var p := []
			for q in [[a, k], [a, k + 1], [b, k + 1], [b, k]]:
				var t := TAU * float(q[1]) / n
				p.append(Vector3(x + sin(t) * q[0][1], cos(t) * q[0][2] + q[0][3], q[0][0]))
			_quad(st, p, top if cos(TAU * (k + 0.5) / n) > line else low)


static func _slab(st: SurfaceTool, c: Vector3, sz: Vector3, col: Color) -> void:
	var h := sz * 0.5
	for ax in 3:
		for sg in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[ax] = sg
			var u := Vector3.ZERO
			u[(ax + 1) % 3] = 1.0
			var v := n.cross(u)
			var q := []
			for e in [[-1, -1], [-1, 1], [1, 1], [1, -1]]:
				q.append(c + (n + u * e[0] + v * e[1]) * h)
			_quad(st, q, col)


static func _rod(st: SurfaceTool, a: Vector3, b: Vector3, r: float, col: Color) -> void:
	var d := (b - a).normalized()
	var u := d.cross(Vector3.RIGHT if absf(d.x) < 0.9 else Vector3.UP).normalized()
	var v := d.cross(u)
	for k in 6:
		var o0 := (u * cos(TAU * k / 6.0) + v * sin(TAU * k / 6.0)) * r
		var o1 := (u * cos(TAU * (k + 1) / 6.0) + v * sin(TAU * (k + 1) / 6.0)) * r
		_quad(st, [a + o0, b + o0, b + o1, a + o1], col)


static func _wheel(st: SurfaceTool, c: Vector3, r: float, w: float) -> void:
	var tire := Color(0.05, 0.05, 0.055)
	var n := 16
	for k in n:
		var a := TAU * k / n
		var b := TAU * (k + 1) / n
		var p := Vector3(0, cos(a), sin(a))
		var q := Vector3(0, cos(b), sin(b))
		var h := Vector3(w * 0.5, 0, 0)
		_quad(st, [c + p * r - h, c + q * r - h, c + q * r + h, c + p * r + h], tire)
		for s in [-1.0, 1.0]:
			_tri(st, c + h * s, c + p * r * 0.55 + h * s, c + q * r * 0.55 + h * s, Color(0.55, 0.56, 0.58))
			_quad(st, [c + p * r * 0.55 + h * s, c + p * r + h * s * 0.8, c + q * r + h * s * 0.8, c + q * r * 0.55 + h * s], tire)


static func _circle(st: SurfaceTool, c: Vector3, b: Basis, r: float, col: Color) -> void:
	for k in 20:
		_tri(st, c, c + b * Vector3(cos(TAU * k / 20.0), sin(TAU * k / 20.0), 0) * r, c + b * Vector3(cos(TAU * (k + 1) / 20.0), sin(TAU * (k + 1) / 20.0), 0) * r, col)


## 翼の断面の厚み (弦の割合 x での、上面・下面。NACA 4 桁の式)
static func _foil(x: float, t: float) -> float:
	return 5.0 * t * (0.2969 * sqrt(x) - 0.126 * x - 0.3516 * x * x + 0.2843 * x * x * x - 0.1036 * x * x * x * x)


## 翼の一部 (翼幅の割合 f0〜f1、弦の割合 x0〜x1)
static func _panel(st: SurfaceTool, s: AircraftSpec.Surface, side: float, f0: float, f1: float, x0: float, x1: float, t: float, col: Color, skin := Color(-1, 0, 0)) -> void:
	var fin := s.kind == "fin"
	var pt := func(f: float, x: float, up: float) -> Vector3:
		var c := lerpf(s.c0, s.c1, f)
		var z := s.root.z + s.sweep * f + (x - 0.25) * c
		var th := _foil(clampf(x, 0.0, 1.0), t) * c * up
		if fin:
			return Vector3(s.root.x + th, s.root.y + s.half * f, z)
		return Vector3(side * (s.root.x + s.half * f), s.root.y + s.half * f * tan(s.dihedral) + th, z)
	var xs := []
	var n := 7 if x0 < 0.05 else 2
	for i in n + 1:
		var u := float(i) / n
		xs.append(lerpf(x0, x1, u * u if x0 < 0.05 else u))
	var steps := maxi(int(absf(f1 - f0) * 4.0), 1)
	for j in steps:
		var a := lerpf(f0, f1, float(j) / steps)
		var b := lerpf(f0, f1, float(j + 1) / steps)
		for i in n:
			for up in [1.0, -1.0]:
				var q := [pt.call(a, xs[i], up), pt.call(b, xs[i], up), pt.call(b, xs[i + 1], up), pt.call(a, xs[i + 1], up)]
				if (up > 0.0) != (side > 0.0 or fin):
					q.reverse()
				_quad(st, q, col if up > 0.0 or skin.r < 0.0 else skin)
	# 前後と両端のふた
	for x in [x0, x1]:
		if x > 0.02 and x < 0.99:
			_quad(st, [pt.call(f0, x, 1.0), pt.call(f1, x, 1.0), pt.call(f1, x, -1.0), pt.call(f0, x, -1.0)], col.darkened(0.3))
	for f in [f0, f1]:
		for i in n:
			_quad(st, [pt.call(f, xs[i], 1.0), pt.call(f, xs[i + 1], 1.0), pt.call(f, xs[i + 1], -1.0), pt.call(f, xs[i], -1.0)], col)


static func _wing_parts(v: Node3D, w: AircraftSpec.Surface, col: Color, tip: Color, t: float, flap_to: float, body := 0.5) -> void:
	var fb := body / w.half
	for sx in [-1.0, 1.0]:
		var d := "R" if sx > 0 else "L"
		_part(v, "wing_%s" % d, func(st):
			_panel(st, w, sx, 0.0, 0.94, 0.0, 0.74, t, col)
			_panel(st, w, sx, 0.94, 1.0, 0.0, 1.0, t, tip)
			_panel(st, w, sx, 0.0, fb, 0.74, 1.0, t, col))
		_part(v, "flap_%s" % d, func(st): _panel(st, w, sx, fb, flap_to, 0.75, 1.0, t, col.darkened(0.06)))
		_part(v, "aileron_%s" % d, func(st): _panel(st, w, sx, flap_to + 0.01, 0.935, 0.76, 1.0, t, col.darkened(0.1)))


static func _tail_parts(v: Node3D, t: AircraftSpec.Surface, f: AircraftSpec.Surface, col: Color, fin_col: Color) -> void:
	for sx in [-1.0, 1.0]:
		var d := "R" if sx > 0 else "L"
		_part(v, "stabilizer_%s" % d, func(st): _panel(st, t, sx, 0.0, 1.0, 0.0, 0.62, 0.09, col))
		_part(v, "elevator_%s" % d, func(st): _panel(st, t, sx, 0.04, 0.98, 0.63, 1.0, 0.09, col.darkened(0.08)))
	_part(v, "fin", func(st): _panel(st, f, 1.0, 0.0, 1.0, 0.0, 0.64, 0.09, fin_col))
	_part(v, "rudder", func(st): _panel(st, f, 1.0, 0.03, 0.97, 0.65, 1.0, 0.09, fin_col.darkened(0.08)))


static func _prop(v: Node3D, p: Vector3, r: float, blades: int, spin: Color) -> void:
	_part(v, "propeller", func(st):
		_loft(st, [[p.z - 0.32, 0.01, 0.01, p.y], [p.z - 0.2, 0.12, 0.12, p.y], [p.z + 0.06, 0.19, 0.19, p.y]], spin, spin, 0.0)
		for k in blades:
			var b := Basis(Vector3.BACK, TAU * k / blades)
			var last := []
			for i in 6:
				var u := lerpf(0.12, 1.0, i / 5.0)
				var c := 0.075 * r * (0.7 + 1.6 * u * (1.15 - u) * 2.0)
				var a := atan2(0.32, u) + 0.15
				var o := Vector3(cos(a) * c, 0, sin(a) * c)
				var e := [p + b * (Vector3(0, u * r, 0) - o), p + b * (Vector3(0, u * r, 0) + o)]
				if i > 0:
					_quad(st, [last[0], e[0], e[1], last[1]], Color(0.09, 0.09, 0.1) if i < 5 else Color(0.8, 0.6, 0.1))
				last = e)
