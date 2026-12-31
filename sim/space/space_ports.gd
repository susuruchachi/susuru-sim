class_name SpacePorts
extends RefCounted
## 宇宙の港 (ドッキングポート) と、定期航路の成績の覚え書き。前の宇宙船シムの書き出しファイルの "extras" から引き継ぐ。
## 港の位置と向きは「母港」の座標 [m]: 軌道を回る 1 点が原点で、向きは回らない。
## 港の座標では、船は +Z から来て、船首を -Z に向けて原点に収まる。

const DEFAULT := {"id": "standard", "name": "標準の宇宙港", "pos": [0.0, 0.0, 0.0], "quat": [0.0, 0.0, 0.0, 1.0]}

static var dir := "user://space_ports"
static var _data := {}


static func _file() -> String:
	return dir + "/ports.json"


## {ports: [{id, name, pos, quat, updated, model: {file, rot [°], scale, offset}}], target: id, voyage: {income, count, best}, settings}
static func data() -> Dictionary:
	if _data.get("dir", "") != dir:
		var d = JSON.parse_string(FileAccess.get_file_as_string(_file())) if FileAccess.file_exists(_file()) else null
		_data = d if d is Dictionary else {}
		_data["dir"] = dir
		for k in ["ports", "target", "voyage"]:
			_data.get_or_add(k, [] if k == "ports" else "" if k == "target" else {})
	return _data


static func set_data(d: Dictionary) -> void:
	_data = d
	save()


static func save() -> bool:
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(_file() + ".new", FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data()))
	f.close()
	return DirAccess.rename_absolute(_file() + ".new", _file()) == OK


## 選べる港。最後はいつも標準の港
static func all() -> Array:
	return data().ports + [DEFAULT, Iss.PORT]


static func target() -> Dictionary:
	for p: Dictionary in all():
		if p.id == data().target:
			return p
	return all()[0]


static func choose(id: String) -> void:
	data().target = id
	save()


static func remove(id: String) -> void:
	for p: Dictionary in data().ports:
		if p.id == id and p.get("model") is Dictionary:
			DirAccess.remove_absolute(dir + "/" + String(p.model.file))
	data().ports = data().ports.filter(func(p): return p.id != id)
	save()


## 今の場所などを、新しい港として足す
static func add(name: String, pos: Vector3, b: Basis) -> Dictionary:
	var q := b.get_rotation_quaternion()
	var p := {"id": "p%d%03d" % [int(Time.get_unix_time_from_system()), randi() % 1000], "name": name, "pos": [pos.x, pos.y, pos.z], "quat": [q.x, q.y, q.z, q.w], "updated": Time.get_unix_time_from_system() * 1000.0}
	data().ports.append(p)
	choose(p.id)
	return p


static func pose(p: Dictionary) -> Transform3D:
	var q: Array = p.quat
	var a: Array = p.pos
	return Transform3D(Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()), Vector3(a[0], a[1], a[2]))


## 港の見た目 (港の座標)。モデルが無い・読めないときは null
static func load_model(p: Dictionary) -> Node3D:
	if not p.get("model") is Dictionary:
		return null
	var m: Dictionary = p.model
	var n := ModelLoader.load_model(dir + "/" + String(m.file))
	if n == null:
		return null
	var out := Node3D.new()
	out.add_child(n)
	var r := Vector3(m.rot[0], m.rot[1], m.rot[2]) * PI / 180.0
	n.transform = Transform3D(Basis.from_euler(r, EULER_ORDER_XYZ).scaled(Vector3.ONE * float(m.scale)), Vector3(m.offset[0], m.offset[1], m.offset[2])) * n.transform
	return out


# ---------------------------------------------------------------- 引き継ぎ

## ファイルの extras に何が入っているか (画面に出す文)。何も無ければ ""
static func describe(x: Variant) -> String:
	var t := PackedStringArray()
	if x is Dictionary:
		var n := SpaceSimPack._list(x, "ports").size()
		if n > 0:
			t.append("宇宙の港 %d か所" % n)
		if int(SpaceSimPack.num(SpaceSimPack._sub(x, "voyage").get("count"))) > 0:
			t.append("定期航路の成績 %d 回分" % int(x.voyage.count))
		if x.get("dockingTarget") is Dictionary and n == 0:
			t.append("入港の目的地")
	return "・".join(t)


## extras を取り込む。港は新しい方、成績は良い方を残す。戻り値: 入れた港の数
static func take(x: Dictionary, bytes: PackedByteArray, cuts: Array) -> int:
	var d := data()
	var n := 0
	DirAccess.make_dir_recursive_absolute(dir)
	for it: Dictionary in SpaceSimPack._list(x, "ports"):
		var o := SpaceSimPack._sub(it, "port")
		var id := String(o.get("id", ""))
		if id == "" or not o.get("position") is Dictionary or not o.get("quaternion") is Dictionary:
			continue
		var old: Array = d.ports.filter(func(p): return p.id == id)
		var when := SpaceSimPack.num(o.get("updatedAt"))
		if not old.is_empty() and float(old[0].get("updated", 0.0)) >= when:
			continue
		var v := SpaceSimPack.v3(o.position)
		var q: Dictionary = o.quaternion
		var p := {"id": id, "name": String(o.get("name")) if o.get("name") else "宇宙の港", "pos": [v.x, v.y, v.z], "updated": when,
			"quat": [SpaceSimPack.num(q.get("x")), SpaceSimPack.num(q.get("y")), SpaceSimPack.num(q.get("z")), SpaceSimPack.num(q.get("w"), 1.0)]}
		if Vector4(p.quat[0], p.quat[1], p.quat[2], p.quat[3]).length() < 0.01:
			p.quat = [0.0, 0.0, 0.0, 1.0]
		var m := SpaceSimPack.model_bytes({"model": it.get("model"), "cuts": cuts}, bytes)
		if not m.is_empty():
			var file := id.md5_text().left(16) + "." + String(m.name).get_extension()
			var f := FileAccess.open(dir + "/" + file, FileAccess.WRITE)
			if f:
				f.store_buffer(m.bytes)
				f.close()
				var a := SpaceSimPack._sub(it.model, "adjust")
				var r := SpaceSimPack.v3(a.get("rotationDeg"))
				var off := SpaceSimPack.v3(a.get("offset"))
				p["model"] = {"file": file, "rot": [r.x, r.y, r.z], "scale": SpaceSimPack.num(a.get("scale"), 1.0), "offset": [off.x, off.y, off.z]}
		elif not old.is_empty() and old[0].has("model"):
			p["model"] = old[0].model
		if old.is_empty():
			d.ports.append(p)
		else:
			d.ports[d.ports.find(old[0])] = p
		n += 1
	# 入港の目的地: 同じ場所の港を選ぶ。港の一覧に無ければ、港として足す
	var t = x.get("dockingTarget")
	if t is Dictionary and t.get("position") is Dictionary and t.get("quaternion") is Dictionary:
		var v := SpaceSimPack.v3(t.position)
		var at := {}
		for p: Dictionary in d.ports:
			if pose(p).origin.distance_to(v) < 0.01:
				at = p
		if at.is_empty():
			var q: Dictionary = t.quaternion
			var b := Basis(Quaternion(SpaceSimPack.num(q.get("x")), SpaceSimPack.num(q.get("y")), SpaceSimPack.num(q.get("z")), SpaceSimPack.num(q.get("w"), 1.0)).normalized())
			add("入港の目的地", v, b)
			n += 1
		else:
			d.target = at.id
	var o := SpaceSimPack._sub(x, "voyage")
	if not o.is_empty():
		var w: Dictionary = d.voyage
		w["income"] = maxf(float(w.get("income", 0.0)), SpaceSimPack.num(o.get("income")))
		w["count"] = maxi(int(w.get("count", 0)), int(SpaceSimPack.num(o.get("count"))))
		var best: Dictionary = w.get_or_add("best", {})
		var from := SpaceSimPack._sub(o, "best")
		for k: String in from:
			if from[k] is Dictionary and SpaceSimPack.num(from[k].get("score")) > float((best.get(k, {}) as Dictionary).get("score", -1.0)):
				best[k] = {"score": SpaceSimPack.num(from[k].get("score")), "rank": String(from[k].get("rank", "")), "time": SpaceSimPack.num(from[k].get("time"))}
	for k in ["settings", "practice"]:      # まだ使わない項目も、なくさないように残す
		if x.get(k) is Dictionary:
			d[k] = x[k]
	save()
	return n


const PLACES := {"home": "母港", "moon": "月", "mercury": "水星", "venus": "金星", "mars": "火星", "ceres": "ケレス", "jupiter": "木星", "saturn": "土星", "titan": "タイタン",
	"uranus": "天王星", "neptune": "海王星", "pluto": "冥王星", "earth": "地球", "space": "宇宙", "proxima_b": "プロキシマ b", "trappist1_e": "トラピスト-1 e", "teegarden_b": "ティーガーデン星 b",
	"andromeda1": "アンドロメダ", "cradle346": "クレイドル宇宙ステーション", "tarantula": "タランチュラ港"}


## まだ無い、ほかの星系・銀河の行き先
const FAR := ["proxima_b", "trappist1_e", "teegarden_b", "andromeda1", "cradle346", "tarantula"]


static func voyage_text() -> String:
	var v: Dictionary = data().voyage
	if int(v.get("count", 0)) <= 0:
		return ""
	var t := PackedStringArray(["航海 %d 回  運賃の合計 %s" % [int(v.count), _comma(int(v.income))]])
	for k: String in v.get("best", {}):
		var b: Dictionary = v.best[k]
		var ab := k.split(">")
		var s := int(b.time)
		t.append("%s → %s  %s（%d 点・%s）" % [PLACES.get(ab[0], ab[0]), PLACES.get(ab[-1], ab[-1]), b.rank, int(b.score),
			"%d:%02d" % [s / 60, s % 60] if s < 3600 else "%d:%02d:%02d" % [s / 3600, s / 60 % 60, s % 60]])
	return "\n".join(t)


static func _comma(n: int) -> String:
	var s := str(n)
	var i := s.length() - 3
	while i > 0:
		s = s.insert(i, ",")
		i -= 3
	return s
