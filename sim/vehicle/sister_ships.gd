class_name SisterShips
extends RefCounted
## 姉妹船: 何隻かで同じ設定 (視点・煙突など) を共有する。
## 記録の "sister" = {"id": 組の名前, "parts": [共有する項目]}。設定は 1 隻ずつの記録に全部入れたままにし、
## 1 隻を保存したときに、変わった項目だけを同じ組のほかの船の記録へ写す (だから同期や ZIP はそのまま使える)。
## 位置はモデルの座標で記録されていて、モデルごとに原点・向き・大きさが違う。記録の "frame" (モデル → 船の座標、
## 全長、喫水) で、船の中での割合の位置 (前後・左右・船底からの高さ ÷ 全長) に直してから写す。

## 共有できる項目: [画面の名前, 記録のキー, 初めから選ぶか]
const PARTS := {
	"views": ["視点", ["bridge", "views"], true],
	"funnels": ["煙突と煙", ["funnels"], true],
	"lights": ["明かり", ["lights"], true],
	"gear": ["汽笛・機関音・テレグラフ", ["gear"], true],
	"drive": ["推進・舵・スラスター・帆", ["turn_diameter", "thrusters", "screws", "ice_class", "sails"], true],
	"bulkheads": ["水密区画", ["bulkheads"], true],
	"weapons": ["砲・艦載機", ["weapons"], true],
	"fittings": ["配置 (灯火・ビットなど)", ["fittings"], true],
	"sub": ["潜水艦・魚雷", ["sub"], true],
	"size": ["重さ・寸法・速力", ["ship"], false],
}
## 大きさの設定のうち写すもの (向き・前後反転はモデルごとに違うので写さない)
const SIZE_KEYS := ["length_m", "draft_m", "mass_t", "kg_m", "max_speed_kn", "weight_mode"]


## "fittings" のうち、モデルごとに違うので写さない種類
const OWN := ["empty", "mflag"]


## JSON に書いて読み直した形 (比べるときに整数と小数の違いなどが出ないように)
static func norm(r: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(r))


static func make_frame(xf: Transform3D, loa: float, draft: float) -> Dictionary:
	var b := xf.basis
	return {"xf": [b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z, xf.origin.x, xf.origin.y, xf.origin.z],
		"loa": loa, "draft": draft}


static func has_frame(r: Dictionary) -> bool:
	var f = r.get("frame")
	return f is Dictionary and f.get("xf") is Array and f["xf"].size() == 12 and float(f.get("loa", 0.0)) > 0.0


static func same_frame(a: Dictionary, b: Dictionary) -> bool:
	if not has_frame({"frame": a}) or not has_frame({"frame": b}):
		return false
	return _frame_xf(a).is_equal_approx(_frame_xf(b)) and absf(a["loa"] - b["loa"]) < 0.01 and absf(a["draft"] - b["draft"]) < 0.01


## モデルの座標 → 船の座標
static func xf_of(f: Dictionary) -> Transform3D:
	var x: Array = f["xf"]
	return Transform3D(Basis(Vector3(x[0], x[1], x[2]), Vector3(x[3], x[4], x[5]), Vector3(x[6], x[7], x[8])), Vector3(x[9], x[10], x[11]))


## モデルの座標 → 船の中での割合の位置 (y は船底から)
static func _frame_xf(f: Dictionary) -> Transform3D:
	var t := xf_of(f)
	t.origin.y += float(f["draft"])
	return Transform3D(Basis.from_scale(Vector3.ONE / float(f["loa"])), Vector3.ZERO) * t


static func parts_of(r: Dictionary) -> Array:
	var s = r.get("sister")
	return (s.get("parts", []) as Array).filter(func(k): return PARTS.has(k)) if s is Dictionary else []


## 同じ組のほかの船
static func others(r: Dictionary) -> Array:
	var s = r.get("sister")
	var gid := String(s.get("id", "")) if s is Dictionary else ""
	if gid == "":
		return []
	return VehicleLibrary.list().filter(func(o):
		return o["id"] != r["id"] and o.get("sister") is Dictionary and String(o["sister"].get("id", "")) == gid)


## src の設定を dst へ写す (dst を書き換える)。写せなかった項目 (位置を直す手がかりが無い) を返す
static func copy_parts(src: Dictionary, dst: Dictionary, parts: Array) -> Array:
	var s := norm(src)
	var missed := []
	var framed := has_frame(src) and has_frame(dst)
	var xf := Transform3D.IDENTITY
	var k := 1.0
	if framed:
		xf = _frame_xf(dst["frame"]).affine_inverse() * _frame_xf(src["frame"])
		k = float(dst["frame"]["loa"]) / float(src["frame"]["loa"])
	for p: String in parts:
		if not PARTS.has(p):
			continue
		if p == "size":
			var from: Dictionary = s.get("ship", {})
			var to: Dictionary = dst.get("ship", {})
			for key: String in SIZE_KEYS:
				if from.has(key) and not (key == "length_m" and float(from[key]) <= 0.0):
					to[key] = from[key]
			dst["ship"] = to
			continue
		if p == "fittings":
			# "empty" = モデルの中のランプを動かした記録、"mflag" = モデルの中の旗。モデルごとの部品名なので写さず、相手の分を残す
			s["fittings"] = (s.get("fittings", []) as Array).filter(func(f): return not f.get("kind") in OWN)
		var has_pos: bool = (p == "views" and (not (s.get("bridge", []) as Array).is_empty() or not (s.get("views", []) as Array).is_empty())) \
			or (p == "funnels" and not (s.get("funnels", []) as Array).is_empty()) \
			or (p == "weapons" and not (s.get("weapons", {}).get("extra", []) as Array).is_empty()) \
			or (p == "fittings" and not (s["fittings"] as Array).is_empty())
		if has_pos and not framed:
			missed.append(p)
			continue
		match p:
			"views":
				if s.has("bridge"):
					s["bridge"] = _move(s["bridge"], xf)
				for v: Dictionary in s.get("views", []):
					v["pos"] = _move(v.get("pos", []), xf)
					v["dir"] = _turn(v.get("dir", []), xf)
			"funnels":
				for f: Dictionary in s.get("funnels", []):
					f["base"] = _move(f.get("base", []), xf)
					for key in ["height", "diameter"]:
						if f.has(key):
							f[key] = float(f[key]) * k
			"weapons":
				for e: Dictionary in s.get("weapons", {}).get("extra", []):
					e["pos"] = _move(e.get("pos", []), xf)
			"fittings":
				var turn := xf.basis.orthonormalized().get_rotation_quaternion()
				for f: Dictionary in s["fittings"]:
					f["pos"] = _move(f.get("pos", []), xf)
					if f.has("pos2"):
						f["pos2"] = _move(f["pos2"], xf)
					var q = f.get("quat")
					if q is Array and q.size() == 4:
						var r := turn * Quaternion(q[0], q[1], q[2], q[3]).normalized()
						f["quat"] = [r.x, r.y, r.z, r.w]
					for key in ["a", "b"]:
						if f.has(key):
							f[key] = float(f[key]) * k
				s["fittings"] += (dst.get("fittings", []) as Array).filter(func(f): return f.get("kind") in OWN)
				if s["fittings"].is_empty():
					s.erase("fittings")
		for key: String in PARTS[p][1]:
			if s.has(key):
				dst[key] = s[key]
			else:
				dst.erase(key)
	return missed


static func _move(a: Array, xf: Transform3D) -> Array:
	if a.size() != 3:
		return a
	var p := xf * Vector3(a[0], a[1], a[2])
	return [p.x, p.y, p.z]


static func _turn(a: Array, xf: Transform3D) -> Array:
	if a.size() != 3:
		return a
	var d := (xf.basis * Vector3(a[0], a[1], a[2])).normalized()
	return [d.x, d.y, d.z]


## old から now で変わった項目 (どちらも norm した記録)
static func changed(old: Dictionary, now: Dictionary, parts: Array) -> Array:
	return parts.filter(func(p):
		if p == "size":
			return SIZE_KEYS.any(func(k): return old.get("ship", {}).get(k) != now.get("ship", {}).get(k))
		return PARTS[p][1].any(func(k): return old.get(k) != now.get(k)))


## 保存した船 (now) で変わった項目を、同じ組の船へ写して保存する。写した隻数
static func push(old: Dictionary, now: Dictionary) -> int:
	var parts := changed(old, norm(now), parts_of(now))
	if parts.is_empty():
		return 0
	var n := 0
	for o: Dictionary in others(now):
		if copy_parts(now, o, parts).size() < parts.size() and VehicleLibrary.save_record(o):
			n += 1
	return n


## src の設定を targets へ写し、全部を 1 つの組にする。targets は保存する (src は呼んだ側が保存する)
static func share(src: Dictionary, targets: Array, parts: Array) -> void:
	var s = src.get("sister")
	var gid := String(s.get("id", "")) if s is Dictionary else ""
	if gid == "":
		gid = VehicleLibrary.new_id()
	src["sister"] = {"id": gid, "parts": parts.duplicate()}
	for t: Dictionary in targets:
		copy_parts(src, t, parts)
		t["sister"] = {"id": gid, "parts": parts.duplicate()}
		VehicleLibrary.save_record(t)
