class_name PlaneConfig
extends RefCounted
## 飛行機の部品の設定 (翼・舵・エンジン・脚・灯り・操縦席・重心) ⇔ 飛行の数字 (AircraftSpec)。
## 形は、前に作ったフライトシム (susuru-airplane-sim) の設定ファイルと同じにしてある。だからそのまま読めて、直したものも同じ形で残る:
##   {parts: [{id, type, name, position, rotation [度], scale, props}], cg, modelWeightKg, modelMaxSpeedValue, modelMaxSpeedUnit ("kt" / "mach"),
##    modelTransform: {rotation [rad], scale}, modelMeshOffset, modelBoneAxisOverrides, modelGearBones}
## 部品の座標はモデルの根の座標 (modelTransform を掛ける前)。掛けたあとは機首 = -Z、上 = +Y。

const TYPES := {"wing": "翼", "control_surface": "舵", "engine": "エンジン", "landing_gear": "脚", "float": "フロート・艇体", "light": "灯り", "viewpoint": "操縦席の目"}
const ROLES := {"main": "主翼", "htail": "水平尾翼", "vtail": "垂直尾翼"}
const CONTROLS := {"aileron": "エルロン", "elevator": "エレベーター", "rudder": "ラダー", "flap": "フラップ", "spoiler": "スポイラー"}
const ENGINES := {"prop": "プロペラ", "jet": "ジェット", "jet_ab": "ジェット（AB付き）", "rocket": "ロケット", "rotor": "ヘリのローター"}
const LIGHTS := {"nav_red": ["左舷灯（赤）", "#ff3b3b", "steady"], "nav_green": ["右舷灯（緑）", "#3bff6a", "steady"], "nav_white_tail": ["尾灯（白）", "#ffffff", "steady"],
	"beacon": ["ビーコン（赤）", "#ff2020", "pulse"], "strobe": ["ストロボ（白）", "#ffffff", "strobe"], "landing": ["着陸灯（白）", "#fff6dd", "steady"]}
const GEARS := {"nose": "前脚", "main_left": "主脚（左）", "main_right": "主脚（右）", "other": "その他"}
const FLOATS := {"float": "フロート", "hull": "艇体（飛行艇の胴体の底）", "tip": "翼の下の補助フロート"}
const CORNERS := ["rootLeading", "rootTrailing", "tipLeading", "tipTrailing"]
## 舵の範囲の初めの値: 翼幅の始め・終わり・翼弦の割合・最大の角度
const SHAPES := {"aileron": [0.65, 0.95, 0.25], "elevator": [0.0, 1.0, 0.3], "rudder": [0.0, 1.0, 0.3], "flap": [0.05, 0.6, 0.3], "spoiler": [0.25, 0.65, 0.15]}
## 範囲を持っていない古い設定: 覆う割合と翼弦の割合
const LEGACY := {"aileron": [0.2, 0.25], "elevator": [1.0, 0.25], "rudder": [1.0, 0.25], "flap": [0.636, 0.25], "spoiler": [0.2, 0.15]}
const KGF := 9.80665
const GIMBAL := 0.12      # ノズルが向きを変えられる角度 [rad]


static func v3(d, def := Vector3.ZERO) -> Vector3:
	return Vector3(num(d.get("x"), def.x), num(d.get("y"), def.y), num(d.get("z"), def.z)) if d is Dictionary else def


static func num(v, def := 0.0) -> float:
	return float(v) if (v is float or v is int) and is_finite(float(v)) else def


static func d3(v: Vector3) -> Dictionary:
	return {"x": snappedf(v.x, 1.0e-5), "y": snappedf(v.y, 1.0e-5), "z": snappedf(v.z, 1.0e-5)}


static func is_config(d) -> bool:
	return d is Dictionary and d.get("parts") is Array and (d.has("modelWeightKg") or d.has("modelTransform") or d.get("kind") == "flight-sim-aircraft")


## 部品の座標 → 画面の座標 (機首 -Z、[m])
static func model_basis(c: Dictionary) -> Basis:
	var t: Dictionary = c.get("modelTransform") if c.get("modelTransform") is Dictionary else {}
	var s := v3(t.get("scale"), Vector3.ONE)
	for i in 3:
		if absf(s[i]) < 1.0e-9:
			s[i] = 1.0
	return Basis.from_euler(v3(t.get("rotation")), EULER_ORDER_XYZ) * Basis.from_scale(s)


static func part_rotation(p: Dictionary) -> Basis:
	return Basis.from_euler(v3(p.get("rotation")) * (PI / 180.0), EULER_ORDER_XYZ)


static func part_xf(p: Dictionary) -> Transform3D:
	return Transform3D(part_rotation(p) * Basis.from_scale(v3(p.get("scale"), Vector3.ONE)), v3(p.get("position")))


static func props(p: Dictionary) -> Dictionary:
	if not p.get("props") is Dictionary:
		p["props"] = {}
	return p["props"]


static func speed(c: Dictionary) -> float:
	return to_mps(num(c.get("modelMaxSpeedValue"), 200.0), String(c.get("modelMaxSpeedUnit", "kt")))


static func to_mps(v: float, unit: String) -> float:
	return maxf(v, 0.0) * (340.0 if unit == "mach" else 0.514444)


## 主翼の前の縁の向きから、機首を -Z に向ける回転 (上下はそのまま)
static func nose_fix(c: Dictionary) -> Basis:
	var mb := model_basis(c)
	for role in ["main", "htail", ""]:
		var sum := Vector3.ZERO
		for p: Dictionary in c.get("parts", []):
			if p.get("type") == "wing" and (role == "" or props(p).get("role", "main") == role):
				var w := _corners(p, mb)
				var ch: Vector3 = (w.rootTrailing + w.tipTrailing - w.rootLeading - w.tipLeading) * 0.5
				sum += ch * _quad(w.rootLeading, w.tipLeading, w.tipTrailing, w.rootTrailing)
		sum.y = 0.0
		if sum.length() > 1.0e-6:
			return Basis(Vector3.UP, -atan2(sum.x, sum.z))
	return Basis.IDENTITY


static func _corners(p: Dictionary, m: Basis) -> Dictionary:
	var xf := Transform3D(m, Vector3.ZERO) * part_xf(p)
	var src: Dictionary = props(p).get("corners") if props(p).get("corners") is Dictionary else {}
	var out := {}
	for k: String in CORNERS + ["kinkLeading", "kinkTrailing"]:
		if src.get(k) is Dictionary:
			out[k] = xf * v3(src[k])
		elif not k.begins_with("kink"):
			out[k] = xf.origin
	return out


static func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> float:
	return 0.5 * ((b - a).cross(c - a).length() + (c - a).cross(d - a).length())


## 薄い翼の理論: 後ろの縁から弦の cf 倍の舵を 1 rad 切ると、迎角が何 rad 分変わるか
static func flap_tau(cf: float) -> float:
	var th := acos(2.0 * clampf(cf, 0.01, 0.99) - 1.0)
	return 1.0 - (th - sin(th)) / PI


## 舵の [翼幅の始め, 終わり, 弦の割合]
static func shape_of(pr: Dictionary) -> Array:
	var kind := String(pr.get("kind", "aileron"))
	if pr.has("spanFrom") and pr.has("spanTo") and pr.has("chordFrac"):
		var a := num(pr.spanFrom)
		var b := num(pr.spanTo, 1.0)
		return [clampf(minf(a, b), 0.0, 1.0), clampf(maxf(a, b), 0.0, 1.0), clampf(num(pr.chordFrac, 0.25), 0.05, 0.6)]
	var lg: Array = LEGACY.get(kind, LEGACY.aileron)
	var from := clampf(num(pr.get("spanS"), 0.5) - 0.5 * float(lg[0]), 0.0, 1.0 - float(lg[0]))
	return [from, from + float(lg[0]), lg[1]]


## 脚を出しきったときの車輪の位置 (脚の座標)。関節と伸び縮みする柱を交互につないだ鎖
static func gear_tip(pr: Dictionary, deployed := true) -> Vector3:
	var joints: Array = pr.get("joints") if pr.get("joints") is Array else []
	var struts: Array = pr.get("struts") if pr.get("struts") is Array else []
	var t := 1.0 if (pr.get("retractedAtZero", true) != false) == deployed else 0.0
	var m := Transform3D.IDENTITY
	for i in maxi(joints.size(), struts.size()):
		if i < joints.size():
			var ax: Vector3 = {"x": Vector3.RIGHT, "y": Vector3.UP}.get(joints[i].get("axis", "x"), Vector3.BACK)
			m = m * Transform3D(Basis(ax, deg_to_rad(lerpf(num(joints[i].get("minDeg")), num(joints[i].get("maxDeg")), t))), Vector3.ZERO)
		if i < struts.size():
			m = m.translated_local(Vector3(0.0, -maxf(lerpf(num(struts[i].get("minLength")), num(struts[i].get("maxLength")), t), 0.05), 0.0))
	return m.origin


# ---------------------------------------------------------------- 設定 → 飛行の数字

## ana: モデルの形 (胴体の太さ・端の点・足りない部品はここから)。主翼の部品が無ければ null
static func to_spec(c: Dictionary, ana: AircraftAnalyzer) -> AircraftSpec:
	var fix := nose_fix(c)
	var mb := fix * model_basis(c)
	var cg := mb * v3(c.get("cg"))
	var parts: Array = c.get("parts", [])
	# ---- 翼と舵 ----
	var by_role := {"main": [], "htail": [], "vtail": []}
	var by_id := {}
	for p: Dictionary in parts:
		if p.get("type") != "wing":
			continue
		var role := String(props(p).get("role", "main"))
		if not by_role.has(role):
			role = "main"
		var ps := _panels(p, mb, cg, role)
		by_role[role].append_array(ps)
		by_id[String(p.get("id", ""))] = ps
	var lifts := _lifts(c, mb, cg)
	var rotor := lifts.any(func(e): return e.prop_r > 0.0)
	var wingless: bool = by_role.main.is_empty()
	if wingless and lifts.is_empty():
		return null
	var place := Transform3D(mb, -cg) * Transform3D(Basis.IDENTITY, v3(c.get("modelMeshOffset")))
	var s: AircraftSpec = null
	if ana and not wingless:
		ana.cfg = AircraftAnalyzer.default_cfg()
		ana.cfg["placed"] = place
		s = ana.analyze()
	if s:
		s.shift(place.origin - s.model_transform.origin)
	else:
		s = _bare(by_role, place, ana)
	s.name = String(c.get("name", ""))
	s.notes = PackedStringArray()
	s.mass = maxf(num(c.get("modelWeightKg"), 1000.0), 50.0)
	s.lifts = lifts
	s.heli = rotor or wingless
	for e in lifts:
		s.rotor_r = maxf(s.rotor_r, e.prop_r)
	var controls := 0
	var has := {}
	for p: Dictionary in parts:
		if p.get("type") != "control_surface":
			continue
		controls += 1
		var pr := props(p)
		var kind := String(pr.get("kind", "aileron"))
		has[kind] = true
		var ps: Array = by_id.get(String(pr.get("parentWingId", "")), [])
		if ps.is_empty():
			ps = _nearest(by_id, mb * v3(p.get("position")) - cg)
		var sh := shape_of(pr)
		var deg := maxf(absf(num(pr.get("maxDeg"))), absf(num(pr.get("minDeg"))))
		if deg <= 0.0:
			deg = 28.0
		var eff := deg_to_rad(minf(deg, 35.0)) * 0.55 * flap_tau(sh[2]) / flap_tau(0.25)
		if kind == "flap":
			eff = clampf(deg / 30.0, 0.1, 1.3) * flap_tau(sh[2]) / flap_tau(0.25)
		var group: Array = by_role.main
		for r: String in by_role:
			if not ps.is_empty() and by_role[r].has(ps[0]):
				group = by_role[r]
		for w: Dictionary in ps:
			# 翼の範囲 0〜1 (付け根→先) を、この板の中の範囲に直す
			var a: float = (sh[0] - w.s0) / (w.s1 - w.s0)
			var b: float = (sh[1] - w.s0) / (w.s1 - w.s0)
			if w.flip:
				var t := a
				a = 1.0 - b
				b = 1.0 - t
			if b <= 0.0 or a >= 1.0:
				continue
			_add_dev(w, [kind, clampf(a, 0.0, 1.0), clampf(b, 0.0, 1.0), eff])
			# 左右はつながって動く: 反対側の翼に舵を置いていなくても、同じだけ効く
			for o: Dictionary in group:
				if o != w and (o.q0 as Vector3).distance_to((w.q0 as Vector3) * Vector3(-1, 1, 1)) < 0.12 * (w.q1 - w.q0).length():
					_add_dev(o, [kind, clampf(a, 0.0, 1.0), clampf(b, 0.0, 1.0), eff])
	# 補助翼・昇降舵を置いていなければ、ふつうの大きさのものを足す
	if controls > 0:
		if not has.has("aileron"):
			for w: Dictionary in by_role.main:
				w.dev.append(["aileron", 0.65, 0.95, 0.27])
		if not has.has("elevator"):
			for w: Dictionary in (by_role.htail if not by_role.htail.is_empty() else by_role.main):
				w.dev.append(["elevator", 0.0 if not by_role.htail.is_empty() else 0.3, 1.0, 0.24])
	var old := s.wing()
	s.surfaces.clear()
	var main := _no_wing(s) if wingless else _whole(by_role.main, "wing", controls > 0)
	s.span = 2.0 * main.half
	# 先の点は、部品の翼に合わせる
	for i in s.hull.size():
		if absf(s.hull[i].x) > 0.3 * s.span and old:
			s.hull[i] = Vector3(signf(s.hull[i].x) * main.half, main.root.y + tan(main.dihedral) * main.half, main.root.z + main.sweep)
	s.surfaces.append(main)
	if not by_role.htail.is_empty():
		s.surfaces.append(_whole(by_role.htail, "tail", controls > 0))
	var rud := 0.0
	for w: Dictionary in by_role.vtail:
		for dv: Array in w.dev:
			if dv[0] == "rudder":
				rud = maxf(rud, (float(dv[2]) - float(dv[1])) * float(dv[3]) / (0.5 * Airplane.RUD_MAX))
	for w: Dictionary in by_role.vtail:
		var f := AircraftSpec.Surface.new()
		f.kind = "fin"
		f.cl_max = 1.2
		f.half = maxf((w.q1 - w.q0).length(), 0.05)
		f.c0 = w.c0
		f.c1 = w.c1
		f.root = w.q0
		f.sweep = w.q1.z - w.q0.z
		f.rud_k = clampf(rud, 0.3, 1.6) if rud > 0.0 else 1.0
		s.surfaces.append(f)
	s.spoiler_k = 1.0 if controls == 0 or has.has("spoiler") else 0.0
	s.flap_ratio = 0.55
	if controls > 0:
		var fa := 0.0
		for w: Dictionary in by_role.main:
			for dv: Array in w.dev:
				if dv[0] == "flap":
					fa += (float(dv[2]) - float(dv[1])) * minf(dv[3], 1.3) * (w.c0 + w.c1) * 0.5 * (w.q1 - w.q0).length()
		s.flap_ratio = clampf(fa / s.wing_area(), 0.0, 0.9)
	_engines(c, s, fix, mb, cg)
	var jet := s.power_kind != AircraftSpec.Power.PROP
	main.alpha0 = deg_to_rad(-1.5 if jet else -2.5)
	main.cl_max = 1.35 if jet else 1.5
	main.twist = deg_to_rad(2.0)
	s.flap_cl = 1.25 if jet and s.span > 20.0 else 0.75
	_wheels(parts, s, mb, cg)
	s.floats.clear()
	for p: Dictionary in parts:
		if p.get("type") == "float":
			s.floats.append(FloatFit.from_props(props(p), mb * v3(p.get("position")) - cg))
	if not s.floats.is_empty():
		if not parts.any(func(p): return p.get("type") == "landing_gear"):
			AircraftAnalyzer.drop_wheels(s)
		var ratio := s.float_ratio()
		if ratio < 1.15:
			s.notes.append("フロートの浮力が重さの %.2f 倍しかないので%s。大きくするか、軽くしてください" % [ratio, "沈みます" if ratio < 1.0 else "、波で沈みます"])
	if not s.heli:
		s.set_approach()
	for p: Dictionary in parts:
		if p.get("type") == "viewpoint":
			s.pilot = mb * v3(p.get("position")) - cg
		elif p.get("type") == "light":
			var pr := props(p)
			var k := String(pr.get("kind", "nav_red"))
			var lk: Array = LIGHTS.get(k, LIGHTS.nav_red)
			s.lights.append({"pos": mb * v3(p.get("position")) - cg, "color": Color.from_string(String(pr.get("color", lk[1])), Color.WHITE), "blink": String(pr.get("blink", lk[2])),
				"landing": k == "landing", "basis": part_rotation(p), "down": num(pr.get("beamDownDeg"), 11.0),
				"spread": maxf(num(pr.get("beamSpreadDeg"), 9.0), 1.0), "range": maxf(num(pr.get("beamRangeM"), 600.0), 10.0)})
	s.bone_axes = c.get("modelBoneAxisOverrides") if c.get("modelBoneAxisOverrides") is Dictionary else {}
	s.gear_bones = c.get("modelGearBones") if c.get("modelGearBones") is Dictionary else {}
	s.proxies = PlaneExtras.proxies(c, mb, fix, cg, maxf(s.length, s.span))
	s.cd_body = 0.0
	s.cd_gear = 0.0
	s.vmax = speed(c)
	var want := s.vmax
	s.inertia = Vector3.ZERO
	s.finish()
	_lift_note(s)
	if s.heli:
		return s
	s.margin = s.neutral_z() / main.mac()
	s.notes.append("設定の最高速 %.0f ノット、エンジン %d 発" % [want * 1.943844, s.engines.size()])
	s.notes.append("重心は揚力の中心より平均の翼弦の %.0f%% %s" % [absf(s.margin) * 100.0, "前" if s.margin >= 0.0 else "後ろ"])
	if s.margin < 0.03:
		s.notes.append("重心が後ろ寄りで、機首がふらつきます。「重心を自動で」で直せます")
	return s


## 上へ押すエンジン
static func _lifts(c: Dictionary, mb: Basis, cg: Vector3) -> Array[AircraftSpec.Motor]:
	var out: Array[AircraftSpec.Motor] = []
	for p: Dictionary in c.get("parts", []):
		var pr := props(p)
		var kgf := num(pr.get("thrustKgf"), 2000.0)
		if p.get("type") != "engine" or pr.get("spinAxis", "z") != "y" or kgf <= 0.0:
			continue
		var e := AircraftSpec.Motor.new()
		var k := String(pr.get("engineKind", "prop"))
		e.pos = mb * v3(p.get("position")) - cg
		e.thrust = kgf * KGF
		e.dir = Vector3.UP
		e.fixed = true
		e.kind = AircraftSpec.Power.JET if k.begins_with("jet") else (AircraftSpec.Power.ROCKET if k == "rocket" else AircraftSpec.Power.PROP)
		e.group = clampi(roundi(num(pr.get("engineGroup"), 1.0)), 1, 4)
		e.prop_r = maxf(num(pr.get("rotorDiameter"), 0.0) * 0.5, 0.0) if k == "rotor" else 0.0
		if k == "rotor" and e.prop_r <= 0.0:
			e.prop_r = sqrt(e.thrust / (PI * 350.0))     # ふつうのヘリの円板荷重
		var sc := v3(p.get("scale"), Vector3.ONE)
		e.plume_scale = maxf((absf(sc.x) + absf(sc.y) + absf(sc.z)) / 3.0, 0.01)
		e.plume_w = maxf(num(pr.get("plumeWidth")), 0.0) * e.plume_scale
		e.plume_len = maxf(num(pr.get("plumeLength"), 1.0), 0.0)
		out.append(e)
	return out


static func _lift_note(s: AircraftSpec) -> void:
	if s.lifts.is_empty():
		return
	var at := Vector3.ZERO
	for e in s.lifts:
		at += e.pos * e.thrust / s.lift_thrust()
	if Vector2(at.x, at.z).length() > 0.05 * s.length:
		s.notes.append("上向きの力の中心が重心から %.1f m ずれています（姿勢の制御で打ち消して飛びます）" % Vector2(at.x, at.z).length())
	if s.lift_thrust() < 1.05 * s.mass * AircraftSpec.G:
		s.notes.append("上向きの推力が重さより小さいので、浮き上がれません")


## 翼の無い機体の、計算の上だけの主翼 (力はほとんど出さない)
static func _no_wing(s: AircraftSpec) -> AircraftSpec.Surface:
	var w := AircraftSpec.Surface.new()
	w.half = maxf(s.rotor_r, 0.25 * s.length)
	w.c0 = 0.004
	w.c1 = 0.004
	w.cl_max = 0.1
	s.hull = PackedVector3Array(Array(s.hull).filter(func(p): return absf(p.x) < 0.3 * maxf(s.span, 1.0)))
	return w


static func _add_dev(w: Dictionary, d: Array) -> void:
	for o: Array in w.dev:
		if o[0] == d[0] and absf(o[1] - d[1]) < 0.02 and absf(o[2] - d[2]) < 0.02:
			o[3] = maxf(o[3], d[3])
			return
	w.dev.append(d)


## 翼の部品 → 板 (折れ目があれば 2 枚)。座標は機体の座標。付け根・先、前・後ろが入れ替わっていれば直す
static func _panels(p: Dictionary, mb: Basis, cg: Vector3, role: String) -> Array:
	var w := _corners(p, mb)
	var ax := 1 if role == "vtail" else 0
	var span: Vector3 = (w.tipLeading + w.tipTrailing - w.rootLeading - w.rootTrailing) * 0.5
	var chord: Vector3 = (w.rootTrailing + w.tipTrailing - w.rootLeading - w.tipLeading) * 0.5
	var rows := []
	if absf(span[ax]) < absf(chord[ax]):
		rows = [[w.rootLeading, w.tipLeading], [w.rootTrailing, w.tipTrailing]]
	else:
		rows = [[w.rootLeading, w.rootTrailing]]
		if w.has("kinkLeading") and w.has("kinkTrailing"):
			rows.append([w.kinkLeading, w.kinkTrailing])
		rows.append([w.tipLeading, w.tipTrailing])
	for r: Array in rows:
		if r[0].z > r[1].z:
			r.reverse()
	var total := 0.0
	var ds := [0.0]
	for i in rows.size() - 1:
		total += ((rows[i + 1][0] + rows[i + 1][1] - rows[i][0] - rows[i][1]) * 0.5).length()
		ds.append(total)
	var out := []
	for i in rows.size() - 1:
		var a: Array = rows[i]
		var b: Array = rows[i + 1]
		var qa: Vector3 = a[0].lerp(a[1], 0.25) - cg
		var qb: Vector3 = b[0].lerp(b[1], 0.25) - cg
		var ln := Vector2(qb.x - qa.x, qb.y - qa.y).length()
		if ln < 1.0e-3 or total < 1.0e-6:
			continue
		var flip: bool = (qa.y > qb.y) if role == "vtail" else absf(qa.x) > absf(qb.x) + 1.0e-4
		var d := {"q0": qa, "q1": qb, "c0": maxf((a[1] - a[0]).length(), 0.02), "c1": maxf((b[1] - b[0]).length(), 0.02),
			"s0": ds[i] / total, "s1": maxf(ds[i + 1] / total, ds[i] / total + 1.0e-4), "flip": flip, "dev": []}
		if flip:
			d.q0 = qb
			d.q1 = qa
			var t: float = d.c0
			d.c0 = d.c1
			d.c1 = t
		out.append(d)
	return out


static func _nearest(by_id: Dictionary, p: Vector3) -> Array:
	var best := []
	var bd := INF
	for id in by_id:
		for w: Dictionary in by_id[id]:
			var d := p.distance_to((w.q0 + w.q1) * 0.5)
			if d < bd:
				bd = d
				best = by_id[id]
	return best


## 板の集まりを、面積・翼幅・揚力の中心が同じ台形 1 組で表す (縦横比・平均翼弦・重心の計算用)。力は板ごとに出す
static func _whole(ps: Array, kind: String, custom: bool) -> AircraftSpec.Surface:
	var side := 0.0
	var reach := 0.0
	var all := 0.0
	for w: Dictionary in ps:
		side += (w.q0.x + w.q1.x) * 0.5
		all += absf((w.q0.x + w.q1.x) * 0.5)
		reach = maxf(reach, maxf(absf(w.q0.x), absf(w.q1.x)))
	if all > 0.1 * reach and absf(side) > 0.98 * all:
		# 片側だけ置いてある: 反対側にも同じものがあるとみなす
		for w: Dictionary in ps.duplicate():
			var o := w.duplicate(true)
			o.q0.x = -o.q0.x
			o.q1.x = -o.q1.x
			ps.append(o)
	var s := AircraftSpec.Surface.new()
	s.kind = kind
	s.custom = custom
	s.panels = ps
	s.half = maxf(reach, 0.1)
	var A := 0.0
	var az := 0.0
	var ay := 0.0
	var inner: Dictionary = ps[0]
	var outer: Dictionary = ps[0]
	for w: Dictionary in ps:
		var ln := Vector2(w.q1.x - w.q0.x, w.q1.y - w.q0.y).length()
		var a: float = (w.c0 + w.c1) * 0.5 * ln
		var t: float = w.c1 / w.c0
		A += a
		az += a * lerpf(w.q0.z, w.q1.z, (1.0 + 2.0 * t) / (3.0 * (1.0 + t)))
		ay += a * w.q0.y
		if absf(w.q0.x) < absf(inner.q0.x):
			inner = w
		if absf(w.q1.x) > absf(outer.q1.x):
			outer = w
	var mean := A / (2.0 * s.half)
	var t := clampf(float(outer.c1) / maxf(inner.c0, 0.01), 0.05, 1.5)
	s.c0 = 2.0 * mean / (1.0 + t)
	s.c1 = s.c0 * t
	var dx := maxf(absf(outer.q1.x) - absf(inner.q0.x), 0.05)
	s.sweep = (outer.q1.z - inner.q0.z) / dx * s.half
	s.dihedral = clampf(atan((outer.q1.y - inner.q0.y) / dx), -0.6, 0.6)
	s.root = Vector3(0.0, ay / A, 0.0)
	s.root.z = az / A - s.ac_z()
	return s


static func _engines(c: Dictionary, s: AircraftSpec, fix: Basis, mb: Basis, cg: Vector3) -> void:
	var found := s.engines
	var list: Array[AircraftSpec.Motor] = []
	var best := {}
	for p: Dictionary in c.get("parts", []):
		if p.get("type") != "engine":
			continue
		var pr := props(p)
		var kgf := maxf(num(pr.get("thrustKgf"), 2000.0), 0.0)
		var spin := String(pr.get("spinAxis", "z"))
		if kgf <= 0.0 or spin == "x":
			continue
		if spin == "y":
			continue
		var e := AircraftSpec.Motor.new()
		e.pos = mb * v3(p.get("position")) - cg
		if absf(e.pos.x) < 0.005 * s.span:
			e.pos.x = 0.0
		e.thrust = kgf * KGF
		e.fixed = true
		e.dir = (fix * part_rotation(p) * Vector3.FORWARD).normalized()
		if e.dir.z > -0.5:
			e.dir = Vector3.FORWARD
		var k := String(pr.get("engineKind", "prop"))
		e.kind = AircraftSpec.Power.JET if k.begins_with("jet") else (AircraftSpec.Power.ROCKET if k == "rocket" else AircraftSpec.Power.PROP)
		e.ab = 0.5 if k == "jet_ab" else 0.0
		e.reverse = pr.get("noReverse", false) != true
		e.group = clampi(roundi(num(pr.get("engineGroup"), 1.0)), 1, 4)
		e.group_v = to_mps(num(pr.get("groupMaxSpeedValue")), String(pr.get("groupMaxSpeedUnit", "mach")))
		var sc := v3(p.get("scale"), Vector3.ONE)
		e.plume_scale = maxf((absf(sc.x) + absf(sc.y) + absf(sc.z)) / 3.0, 0.01)
		e.plume_w = maxf(num(pr.get("plumeWidth")), 0.0) * e.plume_scale
		e.plume_len = maxf(num(pr.get("plumeLength"), 1.0), 0.0)
		e.prop_r = clampf(0.05 * sqrt(kgf), 0.3, 3.5)
		if e.kind == AircraftSpec.Power.PROP:
			s.prop_reverse = s.prop_reverse or e.reverse
			for f in found:
				if f.prop_r > 0.3 and f.pos.distance_to(e.pos) < 2.0:
					e.prop_r = f.prop_r
		best[e.kind] = best.get(e.kind, 0.0) + e.thrust
		list.append(e)
	# グループの最高速は、1 発にだけ入れてあっても、そのグループ全部のもの
	for e in list:
		for o in list:
			if o.group == e.group:
				e.group_v = maxf(e.group_v, o.group_v)
	# 取付角で推力のずれがかえって増える (壊れた角度) なら、まっすぐ前へ
	var with := 0.0
	var without := 0.0
	for e in list:
		with += e.pos.cross(e.dir * e.thrust).x
		without += e.pos.cross(Vector3.FORWARD * e.thrust).x
	if absf(with) > absf(without) + 1.0:
		for e in list:
			e.dir = Vector3.FORWARD
	if list.is_empty() and s.heli:
		s.engines.clear()
		return
	if list.is_empty():
		for e in found:
			e.fixed = false
		return
	s.engines = list
	if not list.any(func(e): return e.dir.distance_to(Vector3.FORWARD) > 1.0e-4):
		_gimbal(s)
	var top := 0.0
	for k: int in best:
		if best[k] > top:
			top = best[k]
			s.power_kind = k as AircraftSpec.Power


## 推力が重さより大きい機体 (サンダーバード 1 号など) は、推力線が重心から少しずれただけで、舵で押さえきれないほど機首を振る。
## 本物のロケットのように、ノズルをわずかに上下へ向けて、グループごとに推力が重心を通るようにする。取付角を自分で決めてある機体はそのまま
static func _gimbal(s: AircraftSpec) -> void:
	var total := 0.0
	for e in s.engines:
		total += e.thrust * (1.0 + e.ab)
		if e.kind == AircraftSpec.Power.PROP:
			return
	if total < s.mass * AircraftSpec.G:
		return
	for g in s.groups():
		var y := 0.0
		var z := 0.0
		for e in s.engines:
			if e.group == g:
				y += e.pos.y * e.thrust * (1.0 + e.ab)
				z += e.pos.z * e.thrust * (1.0 + e.ab)
		if absf(z) < 1.0:
			continue
		var t := clampf(atan(-y / z), -GIMBAL, GIMBAL)
		for e in s.engines:
			if e.group == g:
				e.dir = Vector3(0.0, sin(t), -cos(t))


static func _wheels(parts: Array, s: AircraftSpec, mb: Basis, cg: Vector3) -> void:
	var pts: Array[Vector3] = []
	var moves := false
	for p: Dictionary in parts:
		if p.get("type") != "landing_gear":
			continue
		var pr := props(p)
		pts.append(Transform3D(mb, -cg) * part_xf(p) * gear_tip(pr))
		moves = moves or gear_tip(pr).distance_to(gear_tip(pr, false)) > 0.02
	if pts.size() < 3:
		return
	if s.heli:
		# そり・車輪: 置いた所のまま、重さを等しく分ける
		s.retract = moves
		s.wheels.clear()
		for q in pts:
			var w := AircraftSpec.Wheel.new()
			w.pos = q - Vector3(0.0, s.gear_sink, 0.0)
			w.share = 1.0 / pts.size()
			s.wheels.append(w)
		return
	s.retract = moves
	var spread := 0.0
	for q in pts:
		spread = maxf(spread, absf(q.x))
	var mains: Array[Vector3] = []
	var singles: Array[Vector3] = []
	for q in pts:
		(mains if absf(q.x) > maxf(spread * 0.35, 0.2) else singles).append(q)
	if mains.size() < 2 or singles.is_empty():
		return
	var mz := 0.0
	for q in mains:
		mz += q.z / mains.size()
	# 前輪があれば前輪式。そのとき後ろの 1 本は、尾をこすらないための補助の脚 (コンコルドの尾輪など) で、ふだんは地面に着かない。
	# 尾輪と数えると、主脚を重心の前に寄せてしまい、尻もちをつく
	if singles.any(func(q: Vector3): return q.z < mz - 0.05 * s.length):
		for q: Vector3 in singles.duplicate():
			if q.z < mz - 0.05 * s.length:
				continue
			singles.erase(q)
			if q.z < mz + 0.1 * s.length and q.y < mains[0].y + 0.02 * s.length:
				mains.append(q)          # 胴体の真ん中の主脚
			else:
				s.hull.append(q)         # こすったときに当たる点
	var sz := 0.0
	for q in singles:
		sz += q.z / singles.size()
	s.tail_dragger = sz > mz
	# 重心が車輪の間に無いと尻もち・前のめりになる: 主脚を重心の少し後ろ (尾輪式は前) へ寄せて考える
	var lim := 0.02 * s.length
	var move := 0.0
	if not s.tail_dragger and mz < lim:
		move = lim - mz
	elif s.tail_dragger and mz > -lim:
		move = -lim - mz
	if move != 0.0:
		s.notes.append("主脚が重心から外れているので、%.1f m ずらして計算します" % absf(move))
	mz += move
	var share := clampf(absf(mz) / maxf(absf(mz - sz), 0.1), 0.04, 0.45)
	s.wheels.clear()
	for q in mains + singles:
		var w := AircraftSpec.Wheel.new()
		var is_main := mains.has(q)
		w.pos = q + Vector3(0.0, -s.gear_sink, move if is_main else 0.0)
		w.share = (1.0 - share) / mains.size() if is_main else share / singles.size()
		w.steer = not is_main
		w.brake = is_main
		s.wheels.append(w)


## モデルの形から翼が読めないとき: 大きさだけ箱から
static func _bare(by_role: Dictionary, place: Transform3D, ana: AircraftAnalyzer) -> AircraftSpec:
	var s := AircraftSpec.new()
	s.model_transform = place
	var bb := AABB()
	if ana and ana._tris.size() >= 3:
		bb = AircraftAnalyzer._bounds(place * ana._tris)
	else:
		for r: String in by_role:
			for w: Dictionary in by_role[r]:
				bb = bb.expand(w.q0).expand(w.q1 + Vector3(0, 0, w.c1))
		bb = bb.expand(Vector3(0, -1.2, -3.0))
	s.span = bb.size.x
	s.length = maxf(bb.size.z, 1.0)
	s.height = maxf(bb.size.y, 0.5)
	s.body_width = 0.11 * s.length
	s.body_height = 0.12 * s.length
	s.gear_sink = clampf(0.012 * s.length, 0.06, 0.35)
	var y := bb.position.y
	s.hull = PackedVector3Array([Vector3(0, 0, bb.position.z), Vector3(0, 0, bb.end.z), Vector3(0, 0.6 * y, 0), Vector3(0.5 * s.span, 0, 0), Vector3(-0.5 * s.span, 0, 0), Vector3(0, bb.end.y, bb.end.z)])
	s.pilot = Vector3(0, 0.5 * s.body_height, bb.position.z + 0.3 * s.length)
	for q in [[Vector3(0.1 * s.span, y, 0.06 * s.length), 0.42, false], [Vector3(-0.1 * s.span, y, 0.06 * s.length), 0.42, false], [Vector3(0, y, -0.33 * s.length), 0.16, true]]:
		var w := AircraftSpec.Wheel.new()
		w.pos = q[0]
		w.share = q[1]
		w.steer = q[2]
		w.brake = not q[2]
		s.wheels.append(w)
	return s


## 舵の板の 4 つの角 (付いている翼の後ろの縁から切り取る)
static func control_quad(c: Dictionary, p: Dictionary, mb: Basis) -> Array:
	for w: Dictionary in c.parts:
		if w.type == "wing" and w.id == props(p).get("parentWingId", ""):
			var k := _corners(w, mb)
			var s := shape_of(p.props)
			var at := func(f: float, t: float) -> Vector3:
				if k.has("kinkLeading") and k.has("kinkTrailing"):
					var d0: float = ((k.kinkLeading + k.kinkTrailing - k.rootLeading - k.rootTrailing) * 0.5).length()
					var d1: float = ((k.tipLeading + k.tipTrailing - k.kinkLeading - k.kinkTrailing) * 0.5).length()
					var m := d0 / maxf(d0 + d1, 1.0e-6)
					if f < m:
						return k.rootLeading.lerp(k.kinkLeading, f / m).lerp(k.rootTrailing.lerp(k.kinkTrailing, f / m), t)
					var u := (f - m) / maxf(1.0 - m, 1.0e-6)
					return k.kinkLeading.lerp(k.tipLeading, u).lerp(k.kinkTrailing.lerp(k.tipTrailing, u), t)
				return k.rootLeading.lerp(k.tipLeading, f).lerp(k.rootTrailing.lerp(k.tipTrailing, f), t)
			return [at.call(s[0], 1.0 - s[2]), at.call(s[1], 1.0 - s[2]), at.call(s[1], 1.0), at.call(s[0], 1.0)]
	return []


## 重心を、揚力の中心より平均翼弦の 12 % 前へ (高さはそのまま)。画面の座標で動かした分を返す
static func auto_cg(c: Dictionary, s: AircraftSpec, ahead := 0.12) -> void:
	var z := s.neutral_z() - ahead * s.wing().mac()
	var mb := nose_fix(c) * model_basis(c)
	c["cg"] = d3(v3(c.get("cg")) + mb.inverse() * Vector3(0.0, 0.0, z))


## 揚力のかかる点 (平均空力翼弦の前縁から 1/4)
static func lift_point(p: Dictionary, mb: Basis) -> Array:
	var w := _corners(p, mb)
	var c0: float = (w.rootTrailing - w.rootLeading).length()
	var c1: float = (w.tipTrailing - w.tipLeading).length()
	var f := (c0 + 2.0 * c1) / maxf(3.0 * (c0 + c1), 1.0e-6)
	var a: Vector3 = w.rootLeading.lerp(w.tipLeading, f)
	return [a.lerp(w.rootTrailing.lerp(w.tipTrailing, f), 0.25), _quad(w.rootLeading, w.tipLeading, w.tipTrailing, w.rootTrailing)]


## 重心を主翼の揚力の中心へ (左右は真ん中、高さは主翼の面)。thrust: 高さは前へ押すエンジンの推力線に合わせる
static func cg_from_wings(c: Dictionary, thrust := false) -> bool:
	var mb := nose_fix(c) * model_basis(c)
	var sum := Vector3.ZERO
	var area := 0.0
	var lo := INF
	var hi := -INF
	var ty := 0.0
	var tk := 0.0
	for p: Dictionary in c.get("parts", []):
		if p.get("type") == "wing" and props(p).get("role", "main") == "main":
			var l := lift_point(p, mb)
			sum += l[0] * l[1]
			area += l[1]
			for v in _corners(p, mb).values():
				lo = minf(lo, v.x)
				hi = maxf(hi, v.x)
		elif p.get("type") == "engine" and props(p).get("spinAxis", "z") == "z":
			var k := num(props(p).get("thrustKgf"))
			ty += (mb * v3(p.get("position"))).y * k
			tk += k
	if area <= 0.0:
		return false
	var at := sum / area
	at.x = (lo + hi) * 0.5
	if thrust:
		if tk <= 0.0:
			return false
		at.y = ty / tk
	c["cg"] = d3(mb.inverse() * at)
	return true


## 重心を、上へ押すエンジン (ローター) の真下へ。高さはそのまま
static func cg_from_lift(c: Dictionary) -> bool:
	var mb := nose_fix(c) * model_basis(c)
	var sum := Vector3.ZERO
	var tk := 0.0
	for p: Dictionary in c.get("parts", []):
		if p.get("type") == "engine" and props(p).get("spinAxis", "z") == "y":
			var k := num(props(p).get("thrustKgf"))
			sum += mb * v3(p.get("position")) * k
			tk += k
	if tk <= 0.0:
		return false
	var at := mb * v3(c.get("cg"))
	c["cg"] = d3(mb.inverse() * Vector3(sum.x / tk, at.y, sum.z / tk))
	return true


## 空力のつり合い: 重心を中立点より平均翼弦の 10 % 前へ置き、推力が機首を振る分は、エンジンを少し傾けて打ち消す
static func balance(c: Dictionary, s: AircraftSpec) -> void:
	auto_cg(c, s, 0.1)
	var fix := nose_fix(c)
	var mb := fix * model_basis(c)
	var cg := mb * v3(c.get("cg"))
	var list := (c.get("parts", []) as Array).filter(func(p): return p.get("type") == "engine" and props(p).get("spinAxis", "z") == "z" and num(props(p).get("thrustKgf")) > 0.0)
	var moment := func(tilt: float) -> float:
		var m := 0.0
		for p: Dictionary in list:
			var r := v3(p.get("rotation"))
			var d := fix * Basis.from_euler(Vector3(r.x + tilt, r.y, r.z) * (PI / 180.0), EULER_ORDER_XYZ) * Vector3.FORWARD
			m += (mb * v3(p.get("position")) - cg).cross(d * num(props(p).get("thrustKgf"))).x
		return m
	if list.is_empty():
		return
	var lo := -15.0
	var hi := 15.0
	var a: float = moment.call(lo)
	var b: float = moment.call(hi)
	var t := lo if absf(a) < absf(b) else hi
	if a * b < 0.0:
		for i in 30:
			t = (lo + hi) * 0.5
			if float(moment.call(t)) * a > 0.0:
				lo = t
			else:
				hi = t
	if absf(moment.call(t)) >= absf(moment.call(0.0)):
		return
	for p: Dictionary in list:
		var r := v3(p.get("rotation"))
		p["rotation"] = d3(Vector3(snappedf(r.x + t, 0.01), r.y, r.z))


## エンジンの部品を除いた設定 c で、最高速に見合う推力の合計 [kgf] (形と重さから自動で決めるときと同じ計算)
static func auto_thrust(c: Dictionary, ana: AircraftAnalyzer, kind: AircraftSpec.Power) -> float:
	var s := to_spec(c, ana)
	if s == null or s.engines.is_empty():
		return 0.0
	s.power_kind = kind
	s.power_ratio = 0.0
	s.vmax = speed(c)
	for e in s.engines:
		e.kind = -1
		e.fixed = false
	s.finish()
	var t := 0.0
	for e in s.engines:
		t += e.thrust
	return t / KGF


## 前向きのエンジンをグループに分ける: {番号: {"list": 部品, "v": グループの最高速 [m/s] (決めていなければ機体の最高速), "kind": 種類}}。
## 最高速が 1 発にだけ入れてあっても、グループ全体のもの (別々に数えると、その 1 発だけ推力がけた違いになる)
static func thrust_groups(c: Dictionary) -> Dictionary:
	var by := {}
	for p: Dictionary in c.get("parts", []):
		if p.get("type") != "engine" or props(p).get("spinAxis", "z") != "z":
			continue
		var pr := props(p)
		var g := clampi(roundi(num(pr.get("engineGroup"), 1.0)), 1, 4)
		if not by.has(g):
			var k := String(pr.get("engineKind", "prop"))
			by[g] = {"list": [], "v": 0.0, "kind": AircraftSpec.Power.JET if k.begins_with("jet") else (AircraftSpec.Power.ROCKET if k == "rocket" else AircraftSpec.Power.PROP)}
		by[g].list.append(p)
		by[g].v = maxf(by[g].v, to_mps(num(pr.get("groupMaxSpeedValue")), String(pr.get("groupMaxSpeedUnit", "mach"))))
	for g: int in by:
		if by[g].v <= 0.0:
			by[g].v = speed(c)
	return by


## 推力の合計 total [kgf] を list のエンジンに分ける。中心から同じ距離に並ぶ同じ種類のエンジン (左右の組、輪に並ぶノズル) は同じ推力にする。
## 中央と外側のような、組どうしの割合は今のまま
static func share_thrust(c: Dictionary, list: Array, total: float) -> void:
	var mb := nose_fix(c) * model_basis(c)
	var mid := 0.0
	var now := 0.0
	for p: Dictionary in list:
		mid += (mb * v3(p.get("position"))).y / list.size()
		now += maxf(num(props(p).get("thrustKgf")), 0.0)
	var x0 := (mb * v3(c.get("cg"))).x
	var far := 0.0
	var rs := []
	for p: Dictionary in list:
		var q := mb * v3(p.get("position"))
		rs.append(Vector2(q.x - x0, q.y - mid).length())
		far = maxf(far, rs[-1])
	var near := maxf(0.05 * far, 0.02)
	var out := []
	for i in list.size():
		var sum := 0.0
		var n := 0
		for j in list.size():
			if absf(rs[i] - rs[j]) <= near and props(list[i]).get("engineKind", "prop") == props(list[j]).get("engineKind", "prop"):
				sum += maxf(num(props(list[j]).get("thrustKgf")), 0.0)
				n += 1
		out.append(total * (sum / n / now if now > 0.0 else 1.0 / list.size()))
	for i in list.size():
		props(list[i])["thrustKgf"] = maxf(roundf(out[i]), 1.0)


## 飛べる翼が見つからないモデルの、何も部品の無い設定
static func blank(m: Transform3D, name: String, center: Vector3) -> Dictionary:
	var sc := m.basis.get_scale()
	return {"name": name, "parts": [], "cg": d3(center), "modelWeightKg": 5000, "modelMaxSpeedValue": 300, "modelMaxSpeedUnit": "kt",
		"modelTransform": {"rotation": d3(m.basis.orthonormalized().get_euler(EULER_ORDER_XYZ)), "scale": {"x": sc.x, "y": sc.y, "z": sc.z}},
		"modelMeshOffset": d3(Vector3.ZERO), "modelBoneAxisOverrides": {}, "modelGearBones": {}}


# ---------------------------------------------------------------- 飛行の数字 → 設定 (形から決めた機体を、部品で直せるように)

static func from_spec(s: AircraftSpec, name := "") -> Dictionary:
	var m := s.model_transform
	var mi := m.affine_inverse()
	var sc := m.basis.get_scale()
	var c := {"name": name, "parts": [], "cg": d3(mi.origin), "modelWeightKg": roundf(s.mass), "modelMaxSpeedValue": roundf(s.vmax * 1.943844), "modelMaxSpeedUnit": "kt",
		"modelTransform": {"rotation": d3(m.basis.orthonormalized().get_euler(EULER_ORDER_XYZ)), "scale": {"x": sc.x, "y": sc.y, "z": sc.z}},
		"modelMeshOffset": d3(Vector3.ZERO), "modelBoneAxisOverrides": {}, "modelGearBones": {}}
	var wing := func(nm: String, role: String, side: String, q0: Vector3, q1: Vector3, c0: float, c1: float) -> Dictionary:
		var p := new_part(c, "wing", nm)
		p["position"] = d3(mi * q0)
		var b := mi.basis
		p["props"] = {"role": role, "side": side, "span": absf(q1.x - q0.x), "corners": {
			"rootLeading": d3(b * Vector3(0, 0, -0.25 * c0)), "rootTrailing": d3(b * Vector3(0, 0, 0.75 * c0)),
			"tipLeading": d3(b * (q1 - q0 + Vector3(0, 0, -0.25 * c1))), "tipTrailing": d3(b * (q1 - q0 + Vector3(0, 0, 0.75 * c1)))}}
		return p
	var dev := func(kind: String, w: Dictionary) -> void:
		var p := new_part(c, "control_surface", "%s %s" % [CONTROLS[kind], w.name])
		p["props"]["kind"] = kind
		set_shape(p, kind)
		p["props"]["parentWingId"] = w.id
		p["position"] = w.position
	for sf in s.surfaces:
		if sf.kind == "fin":
			var f: Dictionary = wing.call("垂直尾翼", "vtail", "center", sf.root, sf.root + Vector3(0, sf.half, sf.sweep), sf.c0, sf.c1)
			dev.call("rudder", f)
			continue
		for sd in [-1.0, 1.0]:
			var q0 := sf.root * Vector3(sd, 1, 1)
			var q1 := q0 + Vector3(sd * sf.half * cos(sf.dihedral), sf.half * sin(sf.dihedral), sf.sweep)
			var w: Dictionary = wing.call(("主翼 " if sf.kind == "wing" else "水平尾翼 ") + ("左" if sd < 0.0 else "右"), "main" if sf.kind == "wing" else "htail", "left" if sd < 0.0 else "right", q0, q1, sf.c0, sf.c1)
			if sf.kind == "wing":
				dev.call("aileron", w)
				dev.call("flap" if s.tail() else "elevator", w)
				if s.power_kind != AircraftSpec.Power.PROP:
					dev.call("spoiler", w)
			else:
				dev.call("elevator", w)
	for e in s.lifts:
		var u := new_part(c, "engine", "上向きのエンジン")
		u["position"] = d3(mi * e.pos)
		u["props"] = {"thrustKgf": roundf(e.thrust / KGF), "spinAxis": "y", "engineKind": "rotor" if e.prop_r > 0.0 else "rocket", "rotorDiameter": e.prop_r * 2.0, "engineGroup": 1}
	for i in s.engines.size():
		var e := s.engines[i]
		var p := new_part(c, "engine", "エンジン %d" % (i + 1))
		p["position"] = d3(mi * e.pos)
		p["props"] = {"thrustKgf": roundf(e.thrust / KGF), "spinAxis": "z", "noReverse": s.power_kind == AircraftSpec.Power.PROP, "engineKind": ["prop", "jet", "rocket"][s.power_kind],
			"engineGroup": 1, "groupMaxSpeedValue": 0, "groupMaxSpeedUnit": "mach"}
	for w in s.wheels:
		var k := "nose" if w.steer else ("main_left" if w.pos.x < 0.0 else "main_right")
		var p := new_part(c, "landing_gear", GEARS[k] if not (w.steer and s.tail_dragger) else "尾輪")
		p["position"] = d3(mi * (w.pos + Vector3(0, s.gear_sink, 0)))
		p["props"] = {"gearPosition": k, "deployState": 1, "retractedAtZero": true, "struts": [],
			"joints": [{"axis": "x", "minDeg": -90, "maxDeg": 0}] if s.retract else []}
		if s.retract:
			# 関節を車輪の上に置く
			var leg := maxf(0.12 * s.height, 0.2)
			p["position"] = d3(mi * (w.pos + Vector3(0, s.gear_sink + leg, 0)))
			p["rotation"] = d3(m.basis.orthonormalized().inverse().get_euler(EULER_ORDER_XYZ) * (180.0 / PI))
			p["props"]["struts"] = [{"axis": "y", "minLength": leg / sc.x, "maxLength": leg / sc.x}]
	for f in s.floats:
		add_float(c, f, mi)
	var tip := s.wing()
	for l in [["nav_red", Vector3(-1, 1, 1)], ["nav_green", Vector3(1, 1, 1)]]:
		var p := new_part(c, "light", LIGHTS[l[0]][0])
		p["props"] = light_props(l[0])
		p["position"] = d3(mi * ((tip.root + Vector3(tip.half * cos(tip.dihedral), tip.half * sin(tip.dihedral), tip.sweep)) * l[1]))
	var v := new_part(c, "viewpoint", "操縦席の目")
	v["position"] = d3(mi * s.pilot)
	return c


## 水に浮くための部品を足す。mi: 機体の座標 → 部品の座標
static func add_float(c: Dictionary, f: AircraftSpec.Floater, mi: Transform3D) -> Dictionary:
	var side := "" if absf(f.pos.x) < 0.01 else ("（右）" if f.pos.x > 0.0 else "（左）")
	var p := new_part(c, "float", ("艇体" if f.hull else "補助フロート" if f.small else "フロート") + side)
	p["position"] = d3(mi * f.pos)
	p["props"] = FloatFit.to_props(f)
	return p


static func light_props(kind: String) -> Dictionary:
	return {"kind": kind, "color": LIGHTS[kind][1], "blink": LIGHTS[kind][2], "beamDownDeg": 11, "beamSpreadDeg": 9, "beamRangeM": 600}


static func set_shape(p: Dictionary, kind: String) -> void:
	var pr := props(p)
	pr["kind"] = kind
	pr["spanFrom"] = SHAPES[kind][0]
	pr["spanTo"] = SHAPES[kind][1]
	pr["chordFrac"] = SHAPES[kind][2]
	pr["minDeg"] = -20
	pr["maxDeg"] = 45 if kind == "spoiler" else (30 if kind == "flap" else 25)


static func new_part(c: Dictionary, type: String, name := "") -> Dictionary:
	var n := 1
	for p: Dictionary in c["parts"]:
		n = maxi(n, String(p.get("id", "")).get_slice("_", 1).to_int() + 1)
	var p := {"id": "part_%d" % n, "type": type, "name": name if name != "" else "%s %d" % [TYPES[type], n], "position": c.get("cg", d3(Vector3.ZERO)).duplicate(),
		"rotation": d3(Vector3.ZERO), "scale": d3(Vector3.ONE), "props": {}}
	c["parts"].append(p)
	return p
