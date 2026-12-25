class_name PlaneBuilder
## 艦載機の見た目をコードで組み立てる (機首 = -Z、右翼 = +X)。1 機 1 メッシュ、数百三角形。
## 胴体は断面を並べ、翼は先細りの薄い六角断面。大きさは実機の全長・全幅。

const NAVY := Color(0.2, 0.27, 0.2)
const GREY := Color(0.55, 0.58, 0.58)
const RED := Color(0.62, 0.08, 0.07)
const BLACK := Color(0.07, 0.07, 0.08)
const GLASS := Color(0.12, 0.17, 0.2)

static var _cache := {}


static func build(type: String) -> Mesh:
	if _cache.has(type):
		return _cache[type]
	var d: Dictionary = AirGroup.TYPES[type]
	var L: float = d.len
	var S: float = d.span
	var jet: bool = d.get("jet", false)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Color(0.5, 0.54, 0.57) if jet else NAVY
	var low := Color(0.62, 0.65, 0.67) if jet else GREY
	var r := L * (0.075 if jet else 0.066)
	if jet:
		_body(st, [[0.0, 0.05, 0.05, 0.0], [0.12, 0.5, 0.55, 0.0], [0.3, 0.95, 0.9, 0.0], [0.6, 1.5, 0.85, 0.0], [0.85, 1.35, 0.75, 0.05], [1.0, 1.1, 0.6, 0.05]], L, r, top, low)
		_wing(st, Vector3(0, 0.1 * r, -0.02 * L), S * 0.5, 0.3 * L, 0.1 * L, 0.09 * L, 0.0, top, low)
		_wing(st, Vector3(0, 0.1 * r, 0.40 * L), S * 0.27, 0.15 * L, 0.07 * L, 0.06 * L, 0.0, top, low)
		for sx in [-1.0, 1.0]:
			_fin(st, Vector3(sx * r * 1.1, 0.5 * r, 0.28 * L), 0.17 * L, 0.17 * L, 0.08 * L, sx * 0.35, top)
		_body(st, [[0.17, 0.02, 0.02, 1.0], [0.24, 0.45, 0.4, 0.95], [0.34, 0.45, 0.4, 0.95], [0.44, 0.02, 0.02, 0.8]], L, r, GLASS, GLASS)
	else:
		_body(st, [[0.0, 0.0, 0.0, 0.0], [0.015, 0.85, 0.85, 0.0], [0.12, 0.98, 0.98, 0.0], [0.17, 0.98, 1.0, 0.0], [0.4, 0.85, 1.05, 0.05], [0.7, 0.5, 0.65, 0.15], [1.0, 0.06, 0.12, 0.3]], L, r, top, low, 0.155, BLACK)
		_wing(st, Vector3(0, -0.55 * r, -0.17 * L), S * 0.5, 0.265 * L, 0.11 * L, 0.02 * L, 0.095, top, low, true)
		_wing(st, Vector3(0, 0.25 * r, 0.40 * L), S * 0.18, 0.12 * L, 0.06 * L, 0.02 * L, 0.0, top, low)
		_fin(st, Vector3(0, 0.4 * r, 0.385 * L), 0.15 * L, 0.13 * L, 0.07 * L, 0.0, top)
		var c: float = 0.52 if d.crew == 1 else 0.68
		_body(st, [[0.26, 0.05, 0.05, 0.95], [0.31, 0.45, 0.55, 1.15], [c - 0.07, 0.45, 0.5, 1.12], [c, 0.05, 0.05, 0.85]], L, r, GLASS, GLASS)
		if d.get("gear", false):   # 固定脚
			for sx in [-1.0, 1.0]:
				_body(st, [[0.24, 0.05, 0.05, -1.9], [0.27, 0.14, 0.75, -1.35], [0.33, 0.16, 0.4, -1.9], [0.4, 0.02, 0.05, -1.95]], L, r, top, low, -1.0, BLACK, sx * 0.16 * S)
		# プロペラの円 (回っているので薄い円に見える)
	st.generate_normals()
	var m := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.6
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.surface_set_material(0, mat)
	if not jet:
		var ps := SurfaceTool.new()
		ps.begin(Mesh.PRIMITIVE_TRIANGLES)
		var pr := 0.16 * L
		for i in 20:
			var a := TAU * i / 20.0
			var b := TAU * (i + 1) / 20.0
			ps.add_vertex(Vector3(0, 0, -0.505 * L))
			ps.add_vertex(Vector3(cos(a) * pr, sin(a) * pr, -0.505 * L))
			ps.add_vertex(Vector3(cos(b) * pr, sin(b) * pr, -0.505 * L))
		ps.generate_normals()
		ps.commit(m)
		var pm := StandardMaterial3D.new()
		pm.albedo_color = Color(0.1, 0.1, 0.1, 0.22)
		pm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		pm.cull_mode = BaseMaterial3D.CULL_DISABLED
		pm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.surface_set_material(1, pm)
	_cache[type] = m
	return m


## 断面 [前からの割合, 幅, 高さ, 中心の高さ] (r の倍数) を並べた胴体。前の nose までは別の色
static func _body(st: SurfaceTool, secs: Array, L: float, r: float, top: Color, low: Color, nose := -1.0, nose_col := BLACK, x := 0.0) -> void:
	var n := 10
	for i in secs.size() - 1:
		var a: Array = secs[i]
		var b: Array = secs[i + 1]
		for k in n:
			var p: Array[Vector3] = []
			for q in [[a, k], [b, k], [b, k + 1], [a, k + 1]]:
				var s: Array = q[0]
				var t := TAU * float(q[1]) / n
				p.append(Vector3(x + sin(t) * s[1] * r, (cos(t) * s[2] + s[3]) * r, (s[0] - 0.5) * L))
			var c := nose_col if b[0] <= nose else (top if cos(TAU * (k + 0.5) / n) > -0.3 else low)
			_quad(st, p, c)


## 左右の翼: 付け根の前後の真ん中 o、半幅、付け根と先の弦長、先の後退量、上反角 [rad]。mark = 日の丸
static func _wing(st: SurfaceTool, o: Vector3, half: float, c0: float, c1: float, sweep: float, dih: float, top: Color, low: Color, mark := false) -> void:
	for sx in [-1.0, 1.0]:
		var n := 5
		for i in n:
			var p0 := _wing_sec(o, float(i) / n, half, c0, c1, sweep, dih, sx)
			var p1 := _wing_sec(o, float(i + 1) / n, half, c0, c1, sweep, dih, sx)
			for k in 6:
				_quad(st, [p0[k], p1[k], p1[(k + 1) % 6], p0[(k + 1) % 6]], top if k < 3 else low)
		if mark:
			var f := 0.68
			var c := lerpf(c0, c1, f)
			var m := o + Vector3(sx * f * half, f * half * tan(dih), sweep * f)
			for up in [1.0, -1.0]:
				for i in 14:
					var a := TAU * i / 14.0
					var b := TAU * (i + 1) / 14.0
					st.set_color(RED)
					var h := Vector3(0, up * 0.07 * c, 0)
					st.add_vertex(m + h)
					st.add_vertex(m + h + Vector3(cos(a), 0, sin(a)) * 0.3 * c)
					st.add_vertex(m + h + Vector3(cos(b), 0, sin(b)) * 0.3 * c)


static func _wing_sec(o: Vector3, f: float, half: float, c0: float, c1: float, sweep: float, dih: float, sx: float) -> Array[Vector3]:
	var c := lerpf(c0, c1, f) * (1.0 if f < 0.99 else 0.55)
	var m := o + Vector3(sx * f * half, f * half * tan(dih), sweep * f)
	var t := 0.055 * c
	return [m + Vector3(0, 0, -0.5 * c), m + Vector3(0, t, -0.2 * c), m + Vector3(0, t * 0.6, 0.2 * c), m + Vector3(0, 0, 0.5 * c),
		m + Vector3(0, -t * 0.4, 0.2 * c), m + Vector3(0, -t * 0.6, -0.2 * c)]


static func _fin(st: SurfaceTool, o: Vector3, h: float, c0: float, c1: float, lean: float, col: Color) -> void:
	var w := 0.03 * c0
	var up := Vector3(sin(lean), cos(lean), 0)
	for sx in [-1.0, 1.0]:
		var s := Vector3(sx * w, 0, 0)
		var a := o + Vector3(0, 0, -0.5 * c0)
		var b := o + Vector3(0, 0, 0.5 * c0)
		var c := o + up * h + Vector3(0, 0, 0.5 * c0)
		var d := o + up * h + Vector3(0, 0, 0.5 * c0 - c1)
		_quad(st, [a, b + s, c, d], col)


static func _quad(st: SurfaceTool, p: Array, c: Color) -> void:
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_color(c)
		st.add_vertex(p[i])
