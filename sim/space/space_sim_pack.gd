class_name SpaceSimPack
extends RefCounted
## 前の宇宙船シミュレーター (susuru-space-ship-simulator) が書き出したファイルを、宇宙船の記録に直す。
## ファイル: {format: "susuru-space-ships", items: [{design, model, modelOmitted}]}。model は Base64 の GLB か、OBJ + MTL + 画像。
## 設計の座標は船体の箱の真ん中が原点 (前 -Z、上 +Y、右 +X、m)。こちらは船尾が Z = 0 なので、長さの半分だけずらす。
## 読み取った設計は record.plane.sim にそのまま残すので、まだ使っていない項目もなくならない。

const FORMAT := "susuru-space-ships"
## 前のシムのひな形の最高速度 [m/s]。これと同じなら、決めていないのと同じ
const AUTO_SPEED := {"rocket": 420.0, "cruiser": 260.0, "battleship": 140.0}
const INERTIA := {"rocket": [1200.0, Vector3(2, 2, 8)], "cruiser": [45000.0, Vector3(12, 8, 60)], "battleship": [320000.0, Vector3(24, 18, 140)]}
const PIECE := 4 << 20       # Base64 を一度にほどく大きさ (4 の倍数)


static func is_pack(bytes: PackedByteArray) -> bool:
	return bytes.slice(0, 300).get_string_from_ascii().contains(FORMAT)


## 数百 MB のファイルでも、長い文字列 (モデル) を文字に直さずに読む。
## 戻り値 {data: 中身 (長い文字列は "@@番号" に置き換わる), cuts: [[始まり, 長さ]]}
static func read(bytes: PackedByteArray) -> Dictionary:
	var out := PackedByteArray()
	var cuts := []
	var from := 0
	var i := bytes.find(0x22)
	while i >= 0:
		var e := bytes.find(0x22, i + 1)
		while e > 0:
			var k := e - 1
			while bytes[k] == 0x5C:
				k -= 1
			if (e - 1 - k) % 2 == 0:
				break
			e = bytes.find(0x22, e + 1)
		if e < 0:
			break
		if e - i > 4096:
			out.append_array(bytes.slice(from, i + 1))
			out.append_array(("@@%d" % cuts.size()).to_ascii_buffer())
			cuts.append([i + 1, e - i - 1])
			from = e
		i = bytes.find(0x22, e + 1)
	out.append_array(bytes.slice(from))
	var j := JSON.new()
	return {"data": j.data if j.parse(out.get_string_from_utf8()) == OK else null, "cuts": cuts}


## 直前に読んだファイルの、艦のほかのもの {x: 港・成績など, cuts}
static var extras := {}


## 引き継ぎの一覧の行
static func entries_in(bytes: PackedByteArray) -> Array:
	var r := read(bytes)
	var out := []
	if not r.data is Dictionary or r.data.get("format", "") != FORMAT or not r.data.get("items") is Array:
		return out
	extras = {"x": r.data.get("extras"), "cuts": r.cuts}
	for it in r.data.items:
		if it is Dictionary and it.get("design") is Dictionary:
			var d: Dictionary = it.design
			out.append({"kind": "spacecraft", "name": String(d.get("name", "")) if d.get("name") else "宇宙船", "cfg": d, "file": "",
				"model": it.get("model"), "cuts": r.cuts})
	return out


static func _text(v: Variant, bytes: PackedByteArray, cuts: Array) -> String:
	if not v is String:
		return ""
	if not v.begins_with("@@"):
		return v
	var c: Array = cuts[int(v.substr(2))]
	var s = JSON.parse_string("\"" + bytes.slice(c[0], c[0] + c[1]).get_string_from_utf8() + "\"")
	return s if s is String else ""


## data URL の中身
static func _raw(v: Variant, bytes: PackedByteArray, cuts: Array) -> PackedByteArray:
	if not v is String:
		return PackedByteArray()
	if not v.begins_with("@@"):
		return Marshalls.base64_to_raw(v.substr(v.find(",") + 1))
	var c: Array = cuts[int(v.substr(2))]
	var end: int = c[0] + c[1]
	var i := bytes.find(0x2C, c[0]) + 1
	if i <= 0 or i > end:
		i = c[0]
	var out := PackedByteArray()
	while i < end:
		out.append_array(Marshalls.base64_to_raw(bytes.slice(i, mini(i + PIECE, end)).get_string_from_ascii()))
		i += PIECE
	return out


## 行 e のモデルを「乗り物」の置き場に入れて、記録の model を返す (無い・読めないときは {})
static func store_model(e: Dictionary, bytes: PackedByteArray) -> Dictionary:
	var m := model_bytes(e, bytes)
	return VehicleLibrary.store_model(m.name, "", m.bytes) if not m.is_empty() else {}


## 行 e のモデルのファイル {name, bytes} (無い・読めないときは {})
static func model_bytes(e: Dictionary, bytes: PackedByteArray) -> Dictionary:
	if not e.get("model") is Dictionary:
		return {}
	var m: Dictionary = e.model
	var file := String(m.get("fileName") if m.get("fileName") else "model")
	if m.get("glbDataUrl"):
		var glb := _raw(m.glbDataUrl, bytes, e.cuts)
		return {"name": file.get_file().get_basename() + ".glb", "bytes": glb} if glb.size() > 12 else {}
	var obj := _text(m.get("objText"), bytes, e.cuts)
	if obj == "":
		return {}
	# OBJ は、材質と画像をまとめた .zip にして 1 つのファイルにする
	var stem := file.get_file().get_basename()
	var mtl := _text(m.get("mtlText"), bytes, e.cuts)
	var lib := stem + ".mtl"
	for l in obj.left(20000).split("\n"):
		if l.begins_with("mtllib "):
			lib = l.substr(7).strip_edges().get_file()
			break
	var tmp := "user://carry_model.zip"
	var z := ZIPPacker.new()
	if z.open(tmp) != OK:
		return {}
	var put := func(n: String, b: PackedByteArray):
		z.start_file(n)
		z.write_file(b)
		z.close_file()
	if not obj.contains("mtllib ") and mtl != "":
		obj = "mtllib %s\n%s" % [lib, obj]
	put.call(stem + ".obj", obj.to_utf8_buffer())
	if mtl != "":
		# 画像は同じ所に置くので、フォルダの名前を外す
		var lines := mtl.split("\n")
		for i in lines.size():
			var l := lines[i].strip_edges()
			var p := l.replace("\\", "/").rfind("/")
			if p > 0 and (l.to_lower().begins_with("map_") or l.to_lower().begins_with("bump ")):
				lines[i] = l.get_slice(" ", 0) + " " + l.substr(p + 1)
		mtl = "\n".join(lines)
		put.call(lib, mtl.to_utf8_buffer())
	var tex = m.get("textures")
	if tex is Dictionary:
		for k: String in tex:
			put.call(k.get_file(), _raw(tex[k], bytes, e.cuts))
	z.close()
	var b := FileAccess.get_file_as_bytes(tmp)
	DirAccess.remove_absolute(tmp)
	return {"name": stem + ".zip", "bytes": b}


## モデルの無い設計は、前のシムと同じ箱の船体にする
static func store_box(d: Dictionary) -> Dictionary:
	var h := dims(d) * 0.5
	var t := "o hull\n"
	for z in [-1, 1]:
		for y in [-1, 1]:
			for x in [-1, 1]:
				t += "v %f %f %f\n" % [x * h.x, y * h.y, z * h.z]
	for f in ["1 3 4 2", "5 6 8 7", "1 2 6 5", "3 7 8 4", "1 5 7 3", "2 4 8 6"]:
		t += "f %s\n" % f
	return VehicleLibrary.store_model("箱の船体.obj", "", t.to_utf8_buffer())


static func num(v: Variant, def := 0.0) -> float:
	return float(v) if v is float or v is int or v is String and v.is_valid_float() else def


static func v3(v: Variant, def := Vector3.ZERO) -> Vector3:
	return Vector3(num(v.get("x")), num(v.get("y")), num(v.get("z"))) if v is Dictionary else def


static func _sub(d: Dictionary, k: String) -> Dictionary:
	return d[k] if d.get(k) is Dictionary else {}


static func _list(d: Dictionary, k: String) -> Array:
	return d[k].filter(func(x): return x is Dictionary) if d.get(k) is Array else []


static func dims(d: Dictionary) -> Vector3:
	var h := _sub(d, "hull")
	var t: Array = INERTIA.get(d.get("baseClass", "rocket"), INERTIA.rocket)
	var s := v3(h.get("dims"), t[1])
	return s if s.x > 0.0 and s.y > 0.0 and s.z > 0.0 else t[1]


static func _type(v: Variant) -> String:
	return v if v is String and v in ["nuclear", "gravity3", "gwave"] else ""


## 口の直径の自動の値 (前のシムの shipDesignAutoNozzleDiameter)
static func auto_d(size: Vector3, n: int, retro: bool) -> float:
	var fx := pow(maxf(1.0, maxf(size.x, maxf(size.y, size.z)) / 8.0), 0.85)
	return 0.45 * fx / sqrt(maxf(1.0, n / 2.0)) if retro else 0.9 * fx / sqrt(maxf(1.0, n))


## 姿勢スラスター 1 基 = 外向きと、面に沿った 4 方向の噴射口
static func pod_dirs(normal: Vector3) -> Array:
	var n := normal.normalized() if normal.length() > 0.001 else Vector3.UP
	var a := Vector3(-n.x * n.z, -n.y * n.z, 1.0 - n.z * n.z)
	if a.length() < 0.35:
		a = Vector3(1.0 - n.x * n.x, -n.y * n.x, -n.z * n.x)
	a = a.normalized()
	var b := n.cross(a).normalized()
	return [n, a, -a, b, -b]


## 武装の設定。項目の名前はそのままで、空欄 (null) だけを除く
static func weapons(w: Dictionary) -> Dictionary:
	var out := {"mounts": {}, "groups": [], "directors": _sub(w, "directors")}
	for k: String in _sub(w, "mounts"):
		var m: Dictionary = _sub(w.mounts, k).duplicate()
		for q in m.keys():
			if m[q] == null:
				m.erase(q)
		out.mounts[k] = m
	for g: Dictionary in _list(w, "groups"):
		if g.get("id"):
			out.groups.append({"id": String(g.id), "name": String(g.get("name", "グループ")), "autoFire": g.get("autoFire") == true, "autoPower": clampf(num(g.get("autoPower"), 50.0), 1.0, 100.0),
				"parent": g.get("parent") if g.get("parent") is String else ""})
	return out


## 設計 d → record.plane
static func to_plane(d: Dictionary) -> Dictionary:
	var size := dims(d)
	var hull := _sub(d, "hull")
	var turn := v3(hull.get("rotationDeg")) * PI / 180.0
	var base := Basis.from_euler(turn, EULER_ORDER_XYZ) if hull.get("hasModel", false) else Basis.IDENTITY
	var mass := maxf(num(d.get("mass"), 1000.0), 1.0)
	var at := func(v) -> Array: return RocketBuilder._arr(v3(v) - Vector3(0, 0, size.z * 0.5))
	var c := {"len": size.z, "roll": 0.0, "shift": [0.0, 0.0, 0.0], "dry": mass, "endless": true, "r": 0.25 * (size.x + size.y), "stand_r": 0.4 * maxf(size.x, size.y)}
	# 主エンジン
	var mains := _list(d, "mains")
	if mains.is_empty() and d.get("main") is Dictionary:
		mains = [d.main]
	var engines := []
	var thrust := 0.0
	var drive := ""
	for e: Dictionary in mains:
		var t := _type(e.get("engineType"))
		var dia := num(e.get("diameter"))
		var n := {"p": at.call(e.get("position")), "d": [0.0, 0.0, 1.0], "r": 0.5 * (dia if dia > 0.0 else auto_d(size, mains.size(), false)), "t": maxf(num(e.get("thrust")), 0.0), "type": t}
		if t == "gwave":
			n["twist"] = -1 if e.get("twist") == "left" else 1
		if t == "gwave" or t == "gravity3" and drive == "":
			drive = t
		thrust += n.t
		engines.append(n)
	c["engines"] = engines
	c["thrust"] = thrust
	c["drive"] = drive
	# 逆噴射 (推力は等分)
	var retro := _sub(d, "retro")
	var rn := _list(retro, "nozzles")
	if rn.is_empty() and not retro.get("nozzles") is Array:
		var g := v3(d.get("cog"))
		for sx in [-1.0, 1.0]:
			rn.append({"position": {"x": g.x + sx * size.x * 0.15, "y": g.y, "z": -size.z * 0.5}})
	c["retros"] = rn.map(func(n): return {"p": at.call(n.get("position")), "d": [0.0, 0.0, -1.0],
		"r": 0.5 * (num(n.get("diameter")) if num(n.get("diameter")) > 0.0 else auto_d(size, rn.size(), true)), "type": _type(retro.get("engineType"))})
	c["retro"] = maxf(num(retro.get("thrust")), 0.0)
	# 姿勢スラスター
	var rcs := []
	var all := num(_sub(d, "rcs").get("thrust"))
	for p: Dictionary in _list(_sub(d, "rcs"), "pods"):
		var t := num(p.get("thrust")) if num(p.get("thrust")) > 0.0 else all
		for n: Vector3 in pod_dirs(v3(p.get("normal"))):
			rcs.append({"p": at.call(p.get("position")), "d": RocketBuilder._arr(n), "r": clampf(0.004 * size.z, 0.03, 0.6), "t": t})
	c["rcs"] = rcs
	# 重さの配り方・姿勢制御・上限
	c["cog"] = at.call(d.get("cog"))
	c["inertia"] = clampf(num(d.get("inertiaFactor"), 1.0), 0.001, 2.0)
	c["gyro"] = maxf(num(_sub(d, "gyro").get("torque")), 0.0)
	var v := num(d.get("maxSpeed"))
	c["vcap"] = 0.0 if v <= 0.0 or absf(v - AUTO_SPEED.get(d.get("baseClass", ""), -1.0)) < 0.01 else v
	c["acap"] = maxf(num(d.get("maxAccel")), 0.0)
	c["wmax"] = rad_to_deg(maxf(num(d.get("maxAngularSpeed")), 0.0))
	if drive != "":
		c["g_boundary"] = num(_sub(d, "boundary").get("height"))
		var a := thrust / mass
		c["g_accel"] = maxf(minf(a, c.acap) if c.acap > 0.0 else a, 3.0)      # 境界面を傾けるだけでも 3 m/s²
		if c.vcap > 0.0:
			c["g_vmax"] = c.vcap
		if c.wmax > 0.0:
			c["g_turn"] = clampf(c.wmax, 0.5, 45.0)      # 90° をおよそ 4 秒で
		var inner := _sub(d, "interspace")
		c["g_ikn"] = num(inner.get("maxIKn")) if num(inner.get("maxIKn")) > 0.0 else float(RocketBuilder.INNER[drive][0])
		c["g_comp"] = num(inner.get("maxCompression")) if num(inner.get("maxCompression")) >= 1.0 else float(RocketBuilder.INNER[drive][1])
		c["g_twist"] = 1
		var u := _sub(d, "speedUnits")
		c["units"] = {"g_vmax": {"ikn": "ikn", "c": "c"}.get(u.get("maxSpeed"), "km"), "g_ikn": {"ms": "km", "c": "c"}.get(u.get("interspace"), "ikn")}
	c["views"] = _list(d, "viewpoints").map(func(w): return {"p": at.call(w.get("position")), "d": [0.0, 0.0, -1.0], "r": 0.004 * size.z,
		"kind": w.get("kind") if w.get("kind") in RocketBuilder.VIEWS else "normal", "name": String(w.get("name")) if w.get("name") else ""})
	c["vitals"] = _list(d, "vitals").filter(func(w): return SpaceArms.VITALS.has(w.get("kind", ""))).map(func(w): return {"p": at.call(w.get("position")), "d": [0.0, 1.0, 0.0],
		"r": num(w.get("radius")) if num(w.get("radius")) > 0.0 else maxf(1.0, 0.04 * size[size.max_axis_index()]), "kind": w.kind, "group": w.get("group") if w.get("group") is String else ""})
	c["weapons"] = weapons(_sub(d, "weapons"))
	var f := _sub(d, "dockingFace")
	if SpaceDock.FACES.has(f.get("axis", "")):
		c["dock"] = {"axis": f.axis, "u": num(f.get("offsetU")), "v": num(f.get("offsetV")), "tilt_u": num(_sub(f, "tiltDeg").get("u")), "tilt_v": num(_sub(f, "tiltDeg").get("v"))}
	return {"craft": "rocket", "as_is": true, "rotation": ModelPanel._basis_to_array(base), "rocket": c, "sim": d}
