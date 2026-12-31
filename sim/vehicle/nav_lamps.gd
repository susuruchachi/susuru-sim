class_name NavLamps
## モデルに作ってある航行灯を、名前で見つけて夜に点ける。
## 部品の名前: Nav_Light_Starboard・Nav_Light_Port・Nav_Light_Mast_Fore・Nav_Light_Mast_Main・Nav_Light_Stern、「右舷灯」「マスト灯」など。
## 材質の名前: Nav_Red・Nav_Green・Nav_White (箱の Nav_Housing と板の Nav_Board_* は光らせない)。
## 灯の面そのものは WindowGlow が "nav" として光らせ、ここでは遠くからも見える光の点 (TrafficLights) を、
## 決まりどおりの見える向きで付ける。羅針儀の両わきの赤と緑の球 (Nav_Ball_R・Nav_Ball_G) は灯ではない。

const META := "nav_lamp"   # 航行灯として光らせている材質の印
const PART := "(?i)nav(igation)?[ ._-]*(light|lamp)|(mast[ ._-]*head|side|stern)[ ._-]*(light|lamp)|航海灯|航行灯|舷灯|マスト灯|檣灯|船尾灯"
const LENS := "(?i)^nav(igation)?[ ._-]*(red|green|white|light|lamp|lens|glass)|(mast[ ._-]*head|stern)[ ._-]*(light|lamp)|航海灯|航行灯|舷灯|マスト灯|檣灯|船尾灯"
const BODY := "(?i)(?<!star)board|housing|screen|box|frame|bracket|case|mount|枠|箱|台|板"
const STARBOARD := "(?i)starboard|右舷"
const PORT := "(?i)port|左舷"
const MAST := "(?i)mast|マスト|檣"
const STERN := "(?i)stern|船尾"
const ENERGY := 1.3
## 近くで見ても白く飛ばないように、TrafficLights より濃い色にする
const RED := Color(1.0, 0.03, 0.02)
const GREEN := Color(0.02, 1.0, 0.22)
## この距離 [m] より離れた光る面は、別の灯とみなす
const GAP := 1.5
const MAX_LAMPS := 16
const MAX_VERTS := 6000


static func is_part(nm: String) -> bool:
	return WindowGlow._has(PART, nm)


## 灯の光る面の材質か。only_nav = 航行灯の部品だけに使われている
static func is_lens(nm: String, c: Color, only_nav: bool) -> bool:
	if WindowGlow._has(BODY, nm):
		return false
	return WindowGlow._has(LENS, nm) or (only_nav and maxf(c.r, maxf(c.g, c.b)) > 0.4)


## 灯の色: 材質の色が赤か緑ならその色、ほかは白
static func hue(c: Color) -> Color:
	if c.r > 1.5 * maxf(c.g, c.b):
		return RED
	if c.g > 1.3 * maxf(c.r, c.b):
		return GREEN
	return TrafficLights.WHITE


## 光っている航行灯。xf = model の変換 (船首 -Z へ向けたもの)。[{kind: green / red / mast / stern / white, pos}]
static func find(model: Node3D, xf: Transform3D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_scan(model, xf, out)
	return out


static func _scan(n: Node, xf: Transform3D, out: Array[Dictionary]) -> void:
	if n is MeshInstance3D and n.mesh and n.visible:
		var part := is_part(n.name)
		for i in n.mesh.get_surface_count():
			var m := n.get_active_material(i) as BaseMaterial3D
			if m == null or not WindowGlow.glows_now(m):
				continue
			var nm := m.resource_name
			if m.has_meta(META) or (not WindowGlow._has(BODY, nm) and (part or WindowGlow._has(LENS, nm))):
				var kind := _kind(String(n.name) if part else nm, hue(m.emission))
				for p in _spots(n.mesh, i, xf):
					if out.size() < MAX_LAMPS:
						out.append({"kind": kind, "pos": p})
	for c in n.get_children():
		if c is Node3D:
			_scan(c, xf * (c as Node3D).transform, out)


static func _kind(nm: String, c: Color) -> String:
	for k in [[STARBOARD, "green"], [PORT, "red"], [MAST, "mast"], [STERN, "stern"]]:
		if WindowGlow._has(k[0], nm):
			return k[1]
	return "red" if c == RED else ("green" if c == GREEN else "white")


## 面の中の灯の位置。1 つの部品に何個もまとめてあれば分ける
static func _spots(mesh: Mesh, surf: int, xf: Transform3D) -> Array[Vector3]:
	var v: PackedVector3Array = mesh.surface_get_arrays(surf)[Mesh.ARRAY_VERTEX]
	var boxes: Array[AABB] = []
	if v.size() <= MAX_VERTS:
		for q in v:
			var p := xf * q
			var hit := false
			for i in boxes.size():
				if boxes[i].grow(GAP).has_point(p):
					boxes[i] = boxes[i].expand(p)
					hit = true
					break
			if not hit:
				if boxes.size() >= MAX_LAMPS:
					break
				boxes.append(AABB(p, Vector3.ZERO))
	var out: Array[Vector3] = []
	for b in boxes:
		out.append(b.get_center())
	return out


## 光の点を作る。灯が無ければ null
static func make(lamps: Array) -> MeshInstance3D:
	if lamps.is_empty():
		return null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := deg_to_rad(Fittings.SIDE_HALF)
	for l: Dictionary in lamps:
		match l.kind:
			"green": TrafficLights._add(st, l.pos, Vector3(sin(a), 0, -cos(a)), cos(a), GREEN)
			"red": TrafficLights._add(st, l.pos, Vector3(-sin(a), 0, -cos(a)), cos(a), RED)
			"mast": TrafficLights._add(st, l.pos, Vector3.FORWARD, cos(deg_to_rad(112.5)), TrafficLights.WHITE)
			"stern": TrafficLights._add(st, l.pos, Vector3.BACK, cos(deg_to_rad(67.5)), TrafficLights.WHITE)
			_: TrafficLights._add(st, l.pos, Vector3.UP, -2.0, TrafficLights.WHITE)
	var mi := MeshInstance3D.new()
	mi.name = "NavLamps"
	mi.mesh = st.commit()
	mi.material_override = TrafficLights.material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16.0
	return mi
