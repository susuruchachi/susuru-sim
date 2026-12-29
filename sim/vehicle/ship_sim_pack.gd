class_name ShipSimPack
extends RefCounted
## 前に作ったお船シミュレーター (-shipsim) が書き出した設定を読む。
## - ZIP (「ZIPで保存」): manifest.json + ships/<船名>.json + models/<ID>/<モデル>
## - 1 隻の設定だけの .json (「ファイルに保存」)
## 前のシムの座標: 船首 +Z・左舷 +X・上 +Y。モデルはいちばん長い辺が 12 になるように縮めて置き、
## 全体を「全長の設定 ÷ 12」倍したものが実物の大きさ [m]。煙突・視点などの位置は、縮めたあとの座標で書いてある。
## こちらの記録はモデルの座標で位置を持つので、縮める前の座標へ戻して入れる。

const FORMAT := "susuru-shipsim-archive"
const UNIT := 12.0

## 引き継げる項目: [画面の名前, 初めから選ぶか]
const PARTS := {
	"size": ["大きさ・向き・喫水・最高速力", true],
	"funnels": ["煙突と煙", true],
	"views": ["視点 (見張り台など)", true],
	"gear": ["汽笛・機関音・テレグラフ・舵輪", true],
	"drive": ["スクリュー・スラスター・旋回径", true],
	"fittings": ["航海灯・ビット・汽笛などの位置", true],
	"bulkheads": ["水密区画", true],
	"sub": ["潜水艦", true],
	"kg": ["重心の高さ", false],
}
const VIEW_NAMES := {"bow": "船首", "sternBridge": "船尾船橋", "lookoutBowPort": "船首見張り台(左)", "lookoutBowStbd": "船首見張り台(右)",
	"lookoutSternPort": "船尾見張り台(左)", "lookoutSternStbd": "船尾見張り台(右)"}
## 前のシムで初めから入っていた値。動かしていないものは、船に合わせて決めた位置ではないので引き継がない
const VIEW_DEFAULTS := {"bow": Vector3(0, 3, 10), "sternBridge": Vector3(0, 6, -8), "lookoutBowPort": Vector3(-2.5, 4, 8),
	"lookoutBowStbd": Vector3(2.5, 4, 8), "lookoutSternPort": Vector3(-2.5, 5, -8), "lookoutSternStbd": Vector3(2.5, 5, -8)}
const SMOKE := {"gray": "coal_light", "black": "coal", "white": "steam", "light": "diesel"}
const MOOR_COLORS := {"black": "1d1d1f", "grey": "6d7176", "white": "e6e5de", "red": "7a3a26", "green": "2f5a3c"}


## 入力欄の値は文字で保存されている
static func num(v, def := 0.0) -> float:
	if v is float or v is int:
		return float(v)
	return float(v) if v is String and (v as String).is_valid_float() else def


static func dict(v) -> Dictionary:
	return v if v is Dictionary else {}


static func arr(v) -> Array:
	return v if v is Array else []


## {x, y, z} -> Vector3
static func vec(d, def := Vector3.ZERO) -> Vector3:
	return Vector3(num(d.get("x"), def.x), num(d.get("y"), def.y), num(d.get("z"), def.z)) if d is Dictionary else def


static func is_config(d) -> bool:
	return d is Dictionary and num(d.get("version")) >= 2.0 and d.get("physics") is Dictionary and d.get("model") is Dictionary and d.has("cg")


# ---------------------------------------------------------------- 読む

## 1 隻 = {kind: "ship", name, cfg, id: モデルの中身の印 (sha256 の前半 32 文字)、model_name, file: .zip の中のモデル}
static func entry(cfg: Dictionary, name := "") -> Dictionary:
	var ref := dict(cfg.get("modelRef"))
	var mn := str(ref.get("name", "")) if ref.get("name") != null else ""
	if name == "":
		name = str(cfg.get("shipName", "")) if cfg.get("shipName") != null else ""
	if name == "":
		name = mn.get_basename() if mn != "" else "前のシムの船"
	return {"kind": "ship", "name": name, "cfg": cfg, "id": str(ref.get("id", "")), "model_name": mn, "file": ""}


static func entries_in(zr: ZIPReader) -> Array:
	var out := []
	var files := zr.get_files()
	var by_file := {}   # 設定のファイル -> 目録の行
	for f in files:
		if f.get_file() == "manifest.json" and not f.begins_with("__MACOSX"):
			var man = JSON.parse_string(zr.read_file(f).get_string_from_utf8())
			if man is Dictionary and man.get("format") == FORMAT:
				var pre := f.trim_suffix("manifest.json")
				for s in arr(man.get("ships")):
					if s is Dictionary:
						var mf = dict(s.get("model")).get("file")
						by_file[pre + str(s.get("file", ""))] = [str(s.get("name", "")), pre + mf if mf is String else ""]
	for f in files:
		if f.get_extension().to_lower() != "json" or f.contains("__MACOSX/") or f.get_file() == "manifest.json":
			continue
		var d = JSON.parse_string(zr.read_file(f).get_string_from_utf8())
		if not is_config(d):
			continue
		var row: Array = by_file.get(f, ["", ""])
		var e := entry(d, row[0])
		if row[1] != "" and files.has(row[1]):
			e.file = row[1]
		elif e.id != "":
			for m in files:
				if m.contains("models/%s/" % e.id) and not m.contains("__MACOSX/") and not m.ends_with("/"):
					e.file = m
		out.append(e)
	return out


# ---------------------------------------------------------------- 直して入れる

## three.js の Box3.setFromObject と同じ測り方の、モデルのいちばん長い辺 (前のシムはこれを 12 に縮める)。
## 部品が 200 以上のモデルは、前のシムでは材質ごとにまとめてから測っていたので、頂点そのもので測る
static func longest_side(model: Node3D) -> float:
	var boxes: Array[AABB] = []
	_boxes(model, Transform3D.IDENTITY, true, boxes)
	if boxes.is_empty():
		return 0.0
	var b := boxes[0]
	for x in boxes:
		b = b.merge(x)
	if boxes.size() >= 200:
		var tris := ModelLoader.collect_triangles(model)
		if not tris.is_empty():
			b = AABB(tris[0], Vector3.ZERO)
			for p in tris:
				b = b.expand(p)
	return b.get_longest_axis_size()


static func _boxes(n: Node, xf: Transform3D, is_root: bool, out: Array[AABB]) -> void:
	if n is Node3D and not is_root:
		xf = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh:
		out.append(xf * (n as MeshInstance3D).mesh.get_aabb())
	for c in n.get_children():
		_boxes(c, xf, false, out)


## モデルの座標 → 前のシムの船の座標 (縮めたあと)
static func model_to_old(cfg: Dictionary, longest: float) -> Transform3D:
	var m := dict(cfg.get("model"))
	var s := UNIT / maxf(longest, 1.0e-6) * maxf(num(m.get("mscale"), 1.0), 1.0e-6)
	return Transform3D(Basis(Vector3.UP, deg_to_rad(num(m.get("roty")))).scaled(Vector3.ONE * s),
		Vector3(num(m.get("offx")), num(m.get("offy")), num(m.get("offz"))))


## 設定 cfg を記録 rec に入れる (rec を書き換える)。a = rec のモデルの形、longest = longest_side。
## keep: もう決めてある項目は残す。船の形の計算があるので別スレッドで呼ぶ。
## 戻り値 = うまく入らなかったことの説明 (無ければ空)。null = 船の形が作れない
static func apply(cfg: Dictionary, rec: Dictionary, a: HullAnalyzer, longest: float, parts: Array, keep: bool, sub_model := false) -> Variant:
	var notes := PackedStringArray()
	if "sub" in parts:
		_sub(cfg, rec, keep)
	a.submarine = bool(dict(rec.get("sub")).get("on", sub_model))
	var w := ModelPanel.want_from_record(rec)
	ModelPanel._set_analyzer(a, w)
	var s := a.analyze()
	if s == null:
		return null
	var done := w.hash()   # この設定での計算は済んだ
	var old := model_to_old(cfg, longest)
	var inv := old.affine_inverse()
	var ship: Dictionary = dict(rec.get("ship"))
	var p := dict(cfg.get("physics"))
	var phys := maxf(num(p.get("scale"), UNIT), 0.01) / UNIT
	var sized := float(w["length"]) > 0.0 or float(w["draft"]) > 0.0 or float(w["mass_t"]) > 0.0
	if "size" in parts:
		var v := num(p.get("maxSpeed"))
		if v > 0.0 and not (keep and float(w["speed_kn"]) > 0.0):
			w["speed_kn"] = v
		if not (keep and sized):
			# 向き: 前のシムの船首 +Z を、こちらの船首 -Z に合わせる
			var want_rot := Basis(Vector3.UP, PI) * old.basis.orthonormalized()
			for i in 2:
				var d := (want_rot * s.model_transform.basis.orthonormalized().inverse()).orthonormalized()
				if (d * Vector3.UP).y > 0.9998 and (d * Vector3.BACK).z < -0.9998:
					w["flip"] = not w["flip"]
				elif d.get_rotation_quaternion().get_angle() > deg_to_rad(1.0):
					w["rot"] = a.turned_rotation(d, s.model_transform.basis)
				else:
					break
				ModelPanel._set_analyzer(a, w)
				s = a.analyze()
				if s == null:
					return null
			# 大きさと喫水線
			var mt := s.model_transform
			var k := old.basis.get_scale().x * phys / mt.basis.get_scale().x
			w["length"] = s.length_overall * k
			var wl := num(p.get("waterlineOffsetY"), -0.5) + num(p.get("draftOffset")) / phys
			var draft := ((mt * (inv * Vector3(0, wl, 0))).y + s.draft) * k
			w["mass_t"] = 0.0
			if draft > 0.02 * s.depth * k and draft < s.depth * k:
				w["draft"] = draft
				ship["weight_mode"] = "draft"
			else:
				w["draft"] = 0.0
				ship["weight_mode"] = ""
				notes.append("前の喫水線が船体から外れていたので、喫水は自動")
	if "kg" in parts and not (keep and float(w["kg"]) > 0.0):
		ModelPanel._set_analyzer(a, w)
		s = a.analyze()
		if s == null:
			return null
		var kg := (s.model_transform * (inv * vec(cfg.get("cg"), Vector3(0, -0.5, 0)))).y + s.draft
		if kg > 0.0:
			w["kg"] = kg
	if w.hash() != done:
		ModelPanel._set_analyzer(a, w)
		s = a.analyze()
	if s == null:
		return null
	ship.merge({"rotation": ModelPanel._basis_to_array(w["rot"]), "flip_bow": w["flip"], "rule": w["rule"], "length_m": w["length"], "draft_m": w["draft"],
		"mass_t": w["mass_t"], "kg_m": w["kg"], "max_speed_kn": w["speed_kn"]}, true)
	rec["ship"] = ship
	rec["frame"] = SisterShips.make_frame(s.model_transform, s.length_overall, s.draft)
	# 前のシムの長さ (縮めたあと) → この船の [m]
	var m_per := s.model_transform.basis.get_scale().x / old.basis.get_scale().x
	if "funnels" in parts and not (keep and not arr(rec.get("funnels")).is_empty()):
		var f := _funnels(cfg, inv, m_per)
		if not f.is_empty():
			rec["funnels"] = f
	if "views" in parts:
		_views(cfg, rec, inv, keep)
	if "gear" in parts:
		_gear(cfg, rec, keep)
	if "drive" in parts:
		_drive(cfg, rec, keep)
	if "bulkheads" in parts and not (keep and int(dict(rec.get("bulkheads")).get("n", 0)) > 0):
		var b := _bulkheads(cfg)
		if not b.is_empty():
			rec["bulkheads"] = b
	if "fittings" in parts:
		_fittings(cfg, rec, inv, s.model_transform, keep)
	return "、".join(notes)


static func _funnels(cfg: Dictionary, inv: Transform3D, m_per: float) -> Array:
	var src := dict(cfg.get("funnels"))
	var smoke := dict(cfg.get("smoke"))
	var list := arr(src.get("list")).filter(func(f): return f is Dictionary)
	if list.size() == 1 and vec(list[0]).is_equal_approx(Vector3(0, 3.5, 0.5)) and is_equal_approx(num(list[0].get("ry")), 1.2):
		return []   # 初めから付いている煙突のまま
	var out := []
	for f: Dictionary in list:
		var at := vec(f)
		var spots := [at]
		if src.get("symmetry") == true and absf(at.x) > 0.05:
			spots.append(Vector3(-at.x, at.y, at.z))
		for q: Vector3 in spots:
			var n := FunnelSmoke.new_funnel()
			n["base"] = Fittings.arr(inv * q)
			n["height"] = clampf(num(f.get("ry"), 1.2) * m_per, 0.1, 300.0)
			n["diameter"] = clampf(2.0 * num(f.get("rx"), 0.4) * m_per, 0.05, 50.0)
			n["type"] = SMOKE.get(smoke.get("color"), "coal")
			n["density"] = clampf(num(smoke.get("density"), 0.6) / 0.6, 0.0, 3.0)
			n["exit"] = clampf(4.0 * num(smoke.get("speed"), 1.0), 0.5, 20.0)
			out.append(n)
	return out


static func _views(cfg: Dictionary, rec: Dictionary, inv: Transform3D, keep: bool) -> void:
	var src := dict(cfg.get("viewpoints"))
	var got := []
	var fixed := dict(src.get("fixed"))
	for k: String in VIEW_NAMES:
		if fixed.get(k) is Dictionary and not vec(fixed[k]).is_equal_approx(VIEW_DEFAULTS[k]):
			got.append([VIEW_NAMES[k], vec(fixed[k])])
	for l in arr(src.get("lookouts")):
		if l is Dictionary:
			got.append([str(l.get("name", "見張り台")).left(20), vec(l)])
	var dir := (inv.basis * Vector3.BACK).normalized()   # 前のシムの船首 (+Z)
	var views: Array = arr(rec.get("views")).duplicate(true)
	for g: Array in got:
		var v := {"name": g[0], "pos": Fittings.arr(inv * (g[1] as Vector3)), "dir": Fittings.arr(dir)}
		var same := views.filter(func(x): return x.get("name") == g[0])
		if not same.is_empty():
			if not keep:
				same[0].merge(v, true)
		elif views.size() < ModelPanel.MAX_VIEWS:
			views.append(v)
	if not views.is_empty():
		rec["views"] = views


static func _gear(cfg: Dictionary, rec: Dictionary, keep: bool) -> void:
	var base := {"telegraph": "olympic", "wheel": "classic", "bell": "auto", "horn_type": "steam_chime",
		"horn_shift": BridgeConfig.AUTO_SHIFT, "horn_custom": [], "engine_type": "auto", "engine_volume": 1.0}
	var now := base.duplicate(true)
	now.merge(dict(rec.get("gear")), true)
	var got := {}
	var b := dict(cfg.get("bridge"))
	for it in [["telegraph", BridgeConfig.TELEGRAPHS], ["wheel", BridgeConfig.WHEELS], ["bell", ShipSounds.BELLS]]:
		if (it[1] as Dictionary).has(b.get(it[0])):
			got[it[0]] = b[it[0]]
	var snd := dict(cfg.get("sound"))
	var h := main_horn(cfg)
	if ShipSounds.HORN_TYPES.has(h.get("type")):
		var notes := []
		for n in arr(h.get("notes")):
			notes.append(midi(str(n)))
		if not notes.is_empty():
			got["horn"] = [h.type, notes]
	var engs := arr(snd.get("engines"))
	var e := dict(engs[0]) if not engs.is_empty() else dict(snd.get("engine"))
	if EngineSounds.TYPES.has(e.get("type")):
		got["engine"] = [e.type, clampf(num(e.get("volume"), 1.0), 0.0, 2.0)]
	for k: String in got:
		var keys: Array = {"horn": ["horn_type", "horn_custom"], "engine": ["engine_type", "engine_volume"]}.get(k, [k])
		if keep and keys.any(func(x): return str(now[x]) != str(base[x])):
			continue
		for i in keys.size():
			now[keys[i]] = got[k][i] if keys.size() > 1 else got[k]
	if not got.is_empty():
		rec["gear"] = now


## 操船信号に使う汽笛 (無ければ 1 つ目)
static func main_horn(cfg: Dictionary) -> Dictionary:
	var hs := arr(dict(cfg.get("sound")).get("horns")).filter(func(x): return x is Dictionary)
	for h: Dictionary in hs:
		if h.get("main") == true:
			return h
	return hs[0] if not hs.is_empty() else {}


## "Ab2" など -> MIDI の音の高さ
static func midi(n: String) -> int:
	n = n.strip_edges().replace("♯", "#").replace("♭", "b")
	var k: int = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}.get(n.left(1).to_upper(), 0)
	if n.contains("#"):
		k += 1
	elif n.substr(1).contains("b"):
		k -= 1
	return clampi((int(n.right(1)) + 1) * 12 + k, 24, 108)


## 前のシムで足したスクリュー (モデルのスクリューを使う船では空)。初めの値のままなら空
static func _screws(cfg: Dictionary) -> Array[Vector3]:
	var src := dict(cfg.get("propulsion"))
	var out: Array[Vector3] = []
	for q in arr(src.get("list")):
		var at := vec(q)
		out.append(at)
		if src.get("symmetry") == true and absf(at.x) > 0.05:
			out.append(Vector3(-at.x, at.y, at.z))
	if out.size() == 1 and out[0].is_equal_approx(Vector3(0, -1.2, -7)):
		out.clear()
	return out


static func _drive(cfg: Dictionary, rec: Dictionary, keep: bool) -> void:
	# 旋回: 前は半径 (全長の倍)、こちらは直径。5 は初めの値なので、自動のままにする
	var r := num(dict(cfg.get("physics")).get("turningRadiusFactor"), 5.0)
	if absf(r - 5.0) > 0.01 and r > 0.0 and not (keep and num(rec.get("turn_diameter")) > 0.0):
		rec["turn_diameter"] = 2.0 * r
	var t := {}
	for x in arr(dict(cfg.get("maneuver")).get("thrusters")):
		if x is Dictionary:
			var k := "bow" if num(x.get("at")) >= 0.0 else "stern"
			t[k] = true
			t[k + "_kw"] = minf(num(t.get(k + "_kw")) + num(x.get("kW")), SideThrusters.MAX_KW)
	var now := dict(rec.get("thrusters"))
	if not t.is_empty() and not (keep and (now.get("bow", false) or now.get("stern", false))):
		var c := {"bow": false, "stern": false, "bow_kw": 0.0, "stern_kw": 0.0}
		c.merge(t, true)
		rec["thrusters"] = c
	var s := dict(rec.get("screws"))
	if keep and (int(s.get("n", 0)) > 0 or s.get("split", false) or true in arr(s.get("no_astern"))):
		return
	var got := {}
	var n := _screws(cfg).size()
	if n > 0:
		got["n"] = mini(n, ShipScrews.MAX_N)
	var eng := dict(cfg.get("engines"))
	if eng.get("split") == true:
		got["split"] = true
	# 3 軸のうち 1 軸だけ後進できないのは、中央の軸 (オリンピック級のタービンなど)
	var conf := dict(eng.get("conf")).values()
	if conf.size() == 3 and conf.filter(func(x): return dict(x).get("astern") == false).size() == 1:
		got["no_astern"] = [false, true, false]
	if not got.is_empty():
		s = s.duplicate(true)
		s.merge(got, true)
		rec["screws"] = s


## 横隔壁の位置: 前は船の中央から船首 (+1)・船尾 (-1)、こちらは船首からの割合
static func _bulkheads(cfg: Dictionary) -> Dictionary:
	var wt := dict(cfg.get("watertight"))
	var tz := arr(wt.get("tz")).map(func(v): return clampf(0.5 * (1.0 - num(v)), 0.0, 1.0))
	if wt.get("tN") == null or tz.is_empty() or tz.size() != int(num(wt.get("tN"))):
		return {}
	tz.sort()
	return {"n": tz.size() + 1, "wings": num(wt.get("lN")) >= 2.0, "cuts": tz}


static func _sub(cfg: Dictionary, rec: Dictionary, keep: bool) -> void:
	var s := dict(cfg.get("submarine"))
	if s.get("type") != "submarine" or (keep and dict(rec.get("sub")).get("on", false)):
		return
	rec["sub"] = {"on": true, "max_depth": clampf(num(s.get("maxDepth"), 300.0), 0.0, 1000.0),
		"scope_len": clampf(num(s.get("scopeLen"), 8.0), 0.0, 20.0), "tubes": clampf(num(s.get("tubes"), 6.0), 0.0, 12.0)}


## mt = モデルの座標 → こちらの船の座標
static func _fittings(cfg: Dictionary, rec: Dictionary, inv: Transform3D, mt: Transform3D, keep: bool) -> void:
	var got := []
	var put := func(kind: String, at: Vector3, more := {}, rot := 0.0):
		var it := {"kind": kind}
		it.merge(more)
		Fittings.set_pose(it, Transform3D(Basis(Vector3.UP, PI + rot), mt * (inv * at)), mt)
		got.append(it)
	var nl := dict(cfg.get("navlights"))
	if nl.get("enabled") != false and not nl.is_empty():
		for l in [["nav_side", "side", Vector3(1.8, 2.5, 3.0)], ["nav_mast", "mastFore", Vector3(0, 8, 3.5)],
				["nav_mast", "mastAft", Vector3(0, 6.5, -3)], ["nav_stern", "stern", Vector3(0, 2, -7.5)]]:
			var at := Vector3(num(nl.get(l[1] + "X"), l[2].x), num(nl.get(l[1] + "Y"), l[2].y), num(nl.get(l[1] + "Z"), l[2].z))
			if not at.is_equal_approx(l[2]):
				put.call(l[0], at)
	for m in arr(dict(cfg.get("mooring")).get("items")):
		if m is Dictionary and m.get("type") in Fittings.MOOR:
			put.call(m.type, vec(m), {"size": clampf(num(m.get("size"), 1.0), 0.1, 10.0), "sym": m.get("sym") == true,
				"color": MOOR_COLORS.get(m.get("color"), MOOR_COLORS.black)}, deg_to_rad(num(m.get("rot"))))
	var h := main_horn(cfg)
	if h.has("x"):
		put.call("horn", vec(h))
	var engs := arr(dict(cfg.get("sound")).get("engines"))
	if not engs.is_empty() and vec(engs[0]) != Vector3.ZERO:
		put.call("engine", vec(engs[0]) * (Vector3(0, 1, 1) if engs.size() > 1 or dict(engs[0]).get("sym") == true else Vector3.ONE))
	var sc := _screws(cfg)
	if not sc.is_empty():
		put.call("prop", Vector3(0.0, sc[0].y, sc[0].z))
	var ru := vec(cfg.get("rudder"), Vector3(0, -1, -7))
	if not ru.is_equal_approx(Vector3(0, -1, -7)):
		put.call("rudder", ru)
	var su := dict(cfg.get("submarine"))
	for it in [["scope", "scope"], ["rf", "rf"]]:
		if su.get(it[1]) is Dictionary:
			put.call(it[0], vec(su[it[1]]))
	if got.is_empty():
		return
	# 同じ種類の物は入れ替える (keep なら今ある種類は残す)
	var now := arr(rec.get("fittings"))
	var has := {}
	for it: Dictionary in now if keep else got:
		has[it.get("kind")] = true
	if keep:
		got = got.filter(func(it): return not has.has(it.kind))
	else:
		now = now.filter(func(it): return not has.has(it.get("kind")))
	rec["fittings"] = (now + got).slice(0, PlaceTab.MAX_ITEMS)
